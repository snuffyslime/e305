import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../downloads/background_download_notifier.dart';
import '../security/network_security.dart';
import 'ai_tagger_models.dart';

/// A single label entry parsed from a HuggingFace tagger CSV or JSON file.
class HfTagLabel {
  const HfTagLabel({required this.name, this.category});

  final String name;

  /// Optional booru category code (`0` general, `1` artist, `3` copyright,
  /// `4` character, `5` species, `9` rating).
  final int? category;
}

/// Auto-discovered or preset file plan for a HuggingFace ONNX tagger repository.
class HuggingFaceModelSpec {
  const HuggingFaceModelSpec({
    required this.repoId,
    required this.displayName,
    required this.modelFile,
    this.externalDataFile,
    required this.tagsFile,
    this.preprocessFile,
    this.infoFile,
    required this.preprocess,
  });

  final String repoId;
  final String displayName;
  final String modelFile;
  final String? externalDataFile;
  final String tagsFile;
  final String? preprocessFile;
  final String? infoFile;
  final OnnxPreprocessConfig preprocess;

  Map<String, dynamic> toJson() => {
    'repoId': repoId,
    'displayName': displayName,
    'modelFile': modelFile,
    'externalDataFile': externalDataFile,
    'tagsFile': tagsFile,
    'preprocessFile': preprocessFile,
    'infoFile': infoFile,
    'preprocess': {
      'inputSize': preprocess.inputSize,
      'layout': preprocess.layout,
      'colorOrder': preprocess.colorOrder,
      'normalization': preprocess.normalization,
      'mean': preprocess.mean,
      'std': preprocess.std,
      'padColor': preprocess.padColor,
      'applySigmoid': preprocess.applySigmoid,
    },
  };

  static HuggingFaceModelSpec? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final repoId = raw['repoId'] as String?;
    final displayName = raw['displayName'] as String?;
    final modelFile = raw['modelFile'] as String?;
    final tagsFile = raw['tagsFile'] as String?;
    if (repoId == null ||
        repoId.isEmpty ||
        modelFile == null ||
        modelFile.isEmpty ||
        tagsFile == null ||
        tagsFile.isEmpty) {
      return null;
    }

    OnnxPreprocessConfig preprocess = const OnnxPreprocessConfig();
    final rawPreprocess = raw['preprocess'];
    if (rawPreprocess is Map) {
      final rawMean = rawPreprocess['mean'];
      final rawStd = rawPreprocess['std'];
      preprocess = OnnxPreprocessConfig(
        inputSize: (rawPreprocess['inputSize'] as num?)?.toInt() ?? 448,
        layout: (rawPreprocess['layout'] as String?) ?? 'auto',
        colorOrder: (rawPreprocess['colorOrder'] as String?) ?? 'BGR',
        normalization:
            (rawPreprocess['normalization'] as String?) ?? 'range_0_255',
        mean: rawMean is List
            ? [for (final v in rawMean) (v as num).toDouble()]
            : null,
        std: rawStd is List
            ? [for (final v in rawStd) (v as num).toDouble()]
            : null,
        padColor: (rawPreprocess['padColor'] as String?) ?? 'white',
        applySigmoid: rawPreprocess['applySigmoid'] == true,
      );
    }

    return HuggingFaceModelSpec(
      repoId: repoId,
      displayName: (displayName != null && displayName.isNotEmpty)
          ? displayName
          : repoId,
      modelFile: modelFile,
      externalDataFile: raw['externalDataFile'] as String?,
      tagsFile: tagsFile,
      preprocessFile: raw['preprocessFile'] as String?,
      infoFile: raw['infoFile'] as String?,
      preprocess: preprocess,
    );
  }
}

/// On-disk installation state of a downloaded HuggingFace ONNX model.
class DownloadedHfModelInfo {
  const DownloadedHfModelInfo({
    required this.repoId,
    required this.directoryPath,
    required this.modelPath,
    required this.tagsPath,
    this.preprocessPath,
    this.infoPath,
    required this.totalBytes,
  });

  final String repoId;
  final String directoryPath;
  final String modelPath;
  final String tagsPath;
  final String? preprocessPath;
  final String? infoPath;
  final int totalBytes;
}

/// Progress update emitted while downloading a HuggingFace ONNX tagger model.
class HfDownloadProgress {
  const HfDownloadProgress({
    required this.currentFile,
    required this.fileIndex,
    required this.totalFiles,
    required this.receivedBytes,
    required this.totalBytes,
    this.attempt = 1,
    this.maxAttempts = 4,
    this.statusNote,
  });

  final String currentFile;
  final int fileIndex;
  final int totalFiles;
  final int receivedBytes;
  final int totalBytes;
  final int attempt;
  final int maxAttempts;
  final String? statusNote;

  double? get fraction =>
      totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : null;
}

/// Live state for a HuggingFace model download running at the manager level so
/// it continues uninterrupted even when the Settings UI is closed/reopened.
class HfActiveDownloadState {
  const HfActiveDownloadState({
    required this.repoId,
    required this.displayName,
    required this.jobId,
    this.progress,
    this.statusNote,
    this.attempt = 1,
    this.maxAttempts = 4,
    this.isRetrying = false,
  });

  final String repoId;
  final String displayName;
  final String jobId;
  final HfDownloadProgress? progress;
  final String? statusNote;
  final int attempt;
  final int maxAttempts;
  final bool isRetrying;

  HfActiveDownloadState copyWith({
    HfDownloadProgress? progress,
    String? statusNote,
    bool clearStatusNote = false,
    int? attempt,
    int? maxAttempts,
    bool? isRetrying,
  }) {
    return HfActiveDownloadState(
      repoId: repoId,
      displayName: displayName,
      jobId: jobId,
      progress: progress ?? this.progress,
      statusNote: clearStatusNote ? null : (statusNote ?? this.statusNote),
      attempt: attempt ?? this.attempt,
      maxAttempts: maxAttempts ?? this.maxAttempts,
      isRetrying: isRetrying ?? this.isRetrying,
    );
  }
}

/// Terminal outcome of the most recent background model download.
enum HfDownloadOutcomeStatus { completed, cancelled, failed }

/// Summary of the most recently finished background model download.
class HfDownloadOutcome {
  const HfDownloadOutcome({
    required this.repoId,
    required this.displayName,
    required this.status,
    required this.message,
    this.downloadedInfo,
  });

  final String repoId;
  final String displayName;
  final HfDownloadOutcomeStatus status;
  final String message;
  final DownloadedHfModelInfo? downloadedInfo;
}

/// Information about an interrupted/incomplete HuggingFace model download on
/// disk that can be resumed from its saved `.part` files.
class HfInterruptedDownloadInfo {
  const HfInterruptedDownloadInfo({
    required this.repoId,
    required this.displayName,
    required this.savedBytes,
    required this.status,
    this.updatedAt,
    this.spec,
  });

  final String repoId;
  final String displayName;
  final int savedBytes;
  final String status;
  final DateTime? updatedAt;
  final HuggingFaceModelSpec? spec;
}

class _IncompleteDownloadException implements Exception {
  const _IncompleteDownloadException(this.message);
  final String message;

  @override
  String toString() => message;
}

class _ParsedContentRange {
  const _ParsedContentRange({this.start, this.end, this.total});

  final int? start;
  final int? end;
  final int? total;

  static final RegExp _rangeRe = RegExp(
    r'^bytes\s+(\d+)-(\d+)/(\d+|\*)$',
    caseSensitive: false,
  );
  static final RegExp _unsatisfiedRangeRe = RegExp(
    r'^bytes\s+\*/(\d+)$',
    caseSensitive: false,
  );

  static _ParsedContentRange? parse(String? header) {
    if (header == null) return null;
    final trimmed = header.trim();
    final rangeMatch = _rangeRe.firstMatch(trimmed);
    if (rangeMatch != null) {
      final start = int.tryParse(rangeMatch.group(1)!);
      final end = int.tryParse(rangeMatch.group(2)!);
      final totalRaw = rangeMatch.group(3)!;
      final total = totalRaw == '*' ? null : int.tryParse(totalRaw);
      return _ParsedContentRange(start: start, end: end, total: total);
    }
    final unsatisfiedMatch = _unsatisfiedRangeRe.firstMatch(trimmed);
    if (unsatisfiedMatch != null) {
      return _ParsedContentRange(
        total: int.tryParse(unsatisfiedMatch.group(1)!),
      );
    }
    return null;
  }
}

/// Discovers, downloads, stores, and parses HuggingFace ONNX e621/booru tagger
/// repositories (both curated presets and arbitrary custom `owner/repo` repos).
///
/// Extends [ChangeNotifier] so downloads live at the manager level and continue
/// seamlessly in the background when UI screens are closed or backgrounded.
class HuggingFaceModelManager extends ChangeNotifier {
  HuggingFaceModelManager({
    Dio? dio,
    Future<Directory> Function()? baseDirectoryProvider,
    BackgroundDownloadNotifier? backgroundNotifier,
    this.maxDownloadAttempts = 4,
    this.retryBaseDelay = const Duration(seconds: 2),
  }) : _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 30),
               sendTimeout: const Duration(seconds: 30),
               receiveTimeout: const Duration(minutes: 5),
             ),
           ),
       _ownsDio = dio == null,
       _baseDirectoryProvider =
           baseDirectoryProvider ?? getApplicationSupportDirectory,
       _backgroundNotifierOverride = backgroundNotifier;

  static const String _downloadStateFileName = 'download_state.json';
  static const int _flushChunkThresholdBytes = 2 * 1024 * 1024;
  static const Duration _progressNotifyInterval = Duration(milliseconds: 120);
  static const int _maxRedirects = 5;

  static final RegExp _hfUrlPrefixRe = RegExp(
    r'^https?://(www\.)?huggingface\.co/',
    caseSensitive: false,
  );
  static final RegExp _hfSubpathRe = RegExp(r'/(tree|blob|resolve)/.*$');
  static final RegExp _trimSlashesRe = RegExp(r'^/+|/+$');
  static final RegExp _unsafeRepoCharRe = RegExp(r'[^a-zA-Z0-9._-]');
  static final RegExp _validRepoIdRe = RegExp(
    r'^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$',
  );
  static final RegExp _windowsDrivePrefixRe = RegExp(r'^[A-Za-z]:');

  final Dio _dio;
  final bool _ownsDio;
  final Future<Directory> Function() _baseDirectoryProvider;
  final BackgroundDownloadNotifier? _backgroundNotifierOverride;

  /// Maximum number of attempts per file on transient errors.
  final int maxDownloadAttempts;

  /// Base delay for exponential backoff (`retryBaseDelay * 2^(attempt - 1)`).
  final Duration retryBaseDelay;

  HfActiveDownloadState? _activeDownload;
  CancelToken? _activeCancelToken;
  Future<DownloadedHfModelInfo>? _activeDownloadFuture;
  HfDownloadOutcome? _lastOutcome;
  DateTime? _lastProgressNotifyAt;
  bool _disposed = false;

  final Map<
    String,
    ({int modifiedMs, int sizeBytes, List<HfTagLabel> labels})
  >
  _tagLabelsCache = {};

  BackgroundDownloadNotifier get _notifier =>
      _backgroundNotifierOverride ?? BackgroundDownloadNotifier.instance;

  /// Active background download state, or `null` when idle.
  HfActiveDownloadState? get activeDownload => _activeDownload;

  /// Whether a HuggingFace model download is currently running.
  bool get isDownloading => _activeDownload != null;

  /// Most recent completed/cancelled/failed download outcome.
  HfDownloadOutcome? get lastOutcome => _lastOutcome;

  /// Clears [lastOutcome].
  void clearLastOutcome() {
    if (_lastOutcome == null) return;
    _lastOutcome = null;
    notifyListeners();
  }

  /// Normalizes a user-entered HuggingFace repo string (supports full URLs like
  /// `https://huggingface.co/toynya/Z3D-E621-Convnext` or bare `owner/repo`).
  ///
  /// Returns `''` when the normalized value is not a safe `owner/repo` ID.
  static String normalizeRepoId(String raw) {
    var text = raw.trim();
    if (text.isEmpty) return '';
    text = text.replaceFirst(_hfUrlPrefixRe, '');
    text = text.replaceFirst(_hfSubpathRe, '');
    text = text.replaceAll(_trimSlashesRe, '');
    if (!_isValidRepoId(text)) return '';
    return text;
  }

  static bool _isValidRepoId(String repoId) {
    if (!_validRepoIdRe.hasMatch(repoId)) return false;
    final parts = repoId.split('/');
    if (parts.length != 2) return false;
    for (final seg in parts) {
      if (seg.isEmpty || seg == '.' || seg == '..' || seg.contains('..')) {
        return false;
      }
    }
    return true;
  }

  static String? _sanitizeRepoRelativePath(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty ||
        trimmed.contains('\x00') ||
        trimmed.contains('\\') ||
        trimmed.startsWith('/') ||
        _windowsDrivePrefixRe.hasMatch(trimmed)) {
      return null;
    }
    final segments = trimmed.split('/');
    for (final seg in segments) {
      if (seg.isEmpty || seg == '.' || seg == '..') {
        return null;
      }
    }
    return segments.join('/');
  }

  static File? _safeFileInModelDir(Directory dir, String? rawRelPath) {
    final rel = _sanitizeRepoRelativePath(rawRelPath);
    if (rel == null) return null;
    final baseAbs = dir.absolute.path.replaceAll(_trimSlashesRe, '');
    final file = File('${dir.path}/$rel');
    final fileAbs = file.absolute.path;
    final expectedPrefix = dir.absolute.path.endsWith(Platform.pathSeparator)
        ? dir.absolute.path
        : '${dir.absolute.path}${Platform.pathSeparator}';
    if (baseAbs.isNotEmpty && !fileAbs.startsWith(expectedPrefix)) {
      return null;
    }
    return file;
  }

  /// Queries HuggingFace Hub API (`GET /api/models/{repoId}`) to discover ONNX
  /// model files, optional `.onnx.data` shards, tag label files, and optional
  /// `preprocess.json` / `info.json` configs for any custom repository.
  Future<HuggingFaceModelSpec> inspectRepository(
    String rawRepoId, {
    String? preferredModelFile,
    String? preferredTagsFile,
    HuggingFacePreprocessMode preprocessMode = HuggingFacePreprocessMode.auto,
    String? accessToken,
  }) async {
    final repoId = normalizeRepoId(rawRepoId);
    if (repoId.isEmpty) {
      throw const AiTaggerException(
        'Enter a valid HuggingFace repository ID in the form "owner/repo".',
        code: 'INVALID_HF_REPO',
        needsConfiguration: true,
      );
    }

    final cleanPreferredModel = preferredModelFile?.trim();
    if (cleanPreferredModel != null &&
        cleanPreferredModel.isNotEmpty &&
        _sanitizeRepoRelativePath(cleanPreferredModel) == null) {
      throw const AiTaggerException(
        'Invalid preferred model file path.',
        code: 'INVALID_HF_PATH',
        needsConfiguration: true,
      );
    }
    final cleanPreferredTags = preferredTagsFile?.trim();
    if (cleanPreferredTags != null &&
        cleanPreferredTags.isNotEmpty &&
        _sanitizeRepoRelativePath(cleanPreferredTags) == null) {
      throw const AiTaggerException(
        'Invalid preferred tags file path.',
        code: 'INVALID_HF_PATH',
        needsConfiguration: true,
      );
    }

    final response = await _dio.get<dynamic>(
      'https://huggingface.co/api/models/$repoId',
      options: Options(
        headers: _authHeaders(accessToken),
        followRedirects: false,
      ),
    );
    final data = response.data;
    if (data is! Map) {
      throw const AiTaggerException(
        'Unexpected response while inspecting the HuggingFace repository.',
        code: 'HF_API_ERROR',
      );
    }

    final siblings = <String>[];
    final rawSiblings = data['siblings'];
    if (rawSiblings is List) {
      for (final entry in rawSiblings) {
        if (entry is Map && entry['rfilename'] is String) {
          final safeRel = _sanitizeRepoRelativePath(
            entry['rfilename'] as String,
          );
          if (safeRel != null) {
            siblings.add(safeRel);
          }
        }
      }
    }

    final modelFile = _selectModelFile(
      siblings,
      preferred: cleanPreferredModel,
    );
    if (modelFile == null) {
      throw AiTaggerException(
        'No .onnx model file was found in "$repoId". Pick a repository containing an ONNX tagger export.',
        code: 'HF_NO_ONNX',
        needsConfiguration: true,
      );
    }

    final expectedDataFile = '$modelFile.data';
    final externalDataFile = siblings.contains(expectedDataFile)
        ? expectedDataFile
        : null;

    final tagsFile = _selectTagsFile(
      siblings,
      preferred: cleanPreferredTags,
    );
    if (tagsFile == null) {
      throw AiTaggerException(
        'No tag label file (such as tags-selected.csv, selected_tags.csv, model-labels.csv, or tags.json) was found in "$repoId".',
        code: 'HF_NO_TAGS_FILE',
        needsConfiguration: true,
      );
    }

    final preprocessFile = siblings.contains('preprocess.json')
        ? 'preprocess.json'
        : null;
    final infoFile = siblings.contains('info.json') ? 'info.json' : null;

    return HuggingFaceModelSpec(
      repoId: repoId,
      displayName: repoId,
      modelFile: modelFile,
      externalDataFile: externalDataFile,
      tagsFile: tagsFile,
      preprocessFile: preprocessFile,
      infoFile: infoFile,
      preprocess: preprocessForMode(preprocessMode),
    );
  }

  /// Resolves the [HuggingFaceModelSpec] for either a built-in preset or custom repo.
  Future<HuggingFaceModelSpec> resolveSpec({
    required String presetId,
    String? customRepo,
    String? customModelFile,
    String? customTagsFile,
    HuggingFacePreprocessMode customPreprocessMode =
        HuggingFacePreprocessMode.auto,
    String? accessToken,
  }) async {
    if (presetId != HuggingFaceTaggerPreset.customPresetId) {
      final preset = HuggingFaceTaggerPreset.byId(presetId);
      if (preset != null) {
        return HuggingFaceModelSpec(
          repoId: preset.repoId,
          displayName: preset.name,
          modelFile: preset.modelFile,
          externalDataFile: preset.externalDataFile,
          tagsFile: preset.tagsFile,
          preprocessFile: preset.preprocessFile,
          infoFile: preset.infoFile,
          preprocess: preset.preprocess,
        );
      }
    }
    return inspectRepository(
      customRepo ?? '',
      preferredModelFile: customModelFile,
      preferredTagsFile: customTagsFile,
      preprocessMode: customPreprocessMode,
      accessToken: accessToken,
    );
  }

  /// Returns on-disk info if the given [rawRepoId] (and its model + tags files)
  /// are already downloaded locally, or `null` if not installed yet.
  Future<DownloadedHfModelInfo?> getDownloadedModel(String rawRepoId) async {
    final repoId = normalizeRepoId(rawRepoId);
    if (repoId.isEmpty) return null;

    final dir = await _modelDirectory(repoId);
    if (!dir.existsSync()) return null;

    final manifestFile = File('${dir.path}/manifest.json');
    if (!manifestFile.existsSync()) return null;

    try {
      final json = jsonDecode(await manifestFile.readAsString());
      if (json is! Map) return null;
      final modelName = json['modelFile'] as String?;
      final tagsName = json['tagsFile'] as String?;
      final dataName = json['externalDataFile'] as String?;
      final preprocessName = json['preprocessFile'] as String?;
      final infoName = json['infoFile'] as String?;
      if (modelName == null || tagsName == null) return null;

      final modelFile = _safeFileInModelDir(dir, modelName);
      final tagsFile = _safeFileInModelDir(dir, tagsName);
      if (modelFile == null ||
          tagsFile == null ||
          !modelFile.existsSync() ||
          !tagsFile.existsSync()) {
        return null;
      }
      if (dataName != null) {
        final dataFile = _safeFileInModelDir(dir, dataName);
        if (dataFile == null || !dataFile.existsSync()) {
          return null;
        }
      }

      var totalBytes = 0;
      for (final entity in dir.listSync(recursive: true)) {
        if (entity is File &&
            !entity.path.endsWith('.part') &&
            !entity.path.endsWith(_downloadStateFileName)) {
          totalBytes += entity.lengthSync();
        }
      }

      final preprocessFile = preprocessName != null
          ? _safeFileInModelDir(dir, preprocessName)
          : null;
      final infoFile = infoName != null
          ? _safeFileInModelDir(dir, infoName)
          : null;

      return DownloadedHfModelInfo(
        repoId: repoId,
        directoryPath: dir.path,
        modelPath: modelFile.path,
        tagsPath: tagsFile.path,
        preprocessPath: (preprocessFile != null && preprocessFile.existsSync())
            ? preprocessFile.path
            : null,
        infoPath: (infoFile != null && infoFile.existsSync())
            ? infoFile.path
            : null,
        totalBytes: totalBytes,
      );
    } catch (_) {
      return null;
    }
  }

  /// Checks whether [rawRepoId] has an interrupted/incomplete download on disk
  /// (either `download_state.json` or leftover `.part` files).
  Future<HfInterruptedDownloadInfo?> getInterruptedDownload(
    String rawRepoId,
  ) async {
    final repoId = normalizeRepoId(rawRepoId);
    if (repoId.isEmpty) return null;

    final dir = await _modelDirectory(repoId);
    if (!dir.existsSync()) return null;

    final stateFile = File('${dir.path}/$_downloadStateFileName');
    final hasState = stateFile.existsSync();

    var partBytes = 0;
    var completedBytes = 0;
    final completedFiles = <String>{};
    String displayName = repoId;
    String status = 'interrupted';
    DateTime? updatedAt;
    HuggingFaceModelSpec? spec;

    if (hasState) {
      try {
        final raw = jsonDecode(await stateFile.readAsString());
        if (raw is Map) {
          displayName = (raw['displayName'] as String?) ?? repoId;
          status = (raw['status'] as String?) ?? 'interrupted';
          final updatedRaw = raw['updatedAt'] as String?;
          if (updatedRaw != null) {
            updatedAt = DateTime.tryParse(updatedRaw);
          }
          spec = HuggingFaceModelSpec.fromJson(raw['spec']);
          final rawCompleted = raw['completedFiles'];
          if (rawCompleted is List) {
            for (final item in rawCompleted) {
              if (item is String) {
                final safeRel = _sanitizeRepoRelativePath(item);
                if (safeRel != null) {
                  completedFiles.add(safeRel);
                }
              }
            }
          }
        }
      } catch (_) {
        // Ignore corrupt checkpoint JSON; fall back to scanning .part files.
      }
    }

    for (final entity in dir.listSync(recursive: true)) {
      if (entity is! File) continue;
      if (entity.path.endsWith('.part')) {
        partBytes += entity.lengthSync();
      }
    }
    for (final rel in completedFiles) {
      final f = _safeFileInModelDir(dir, rel);
      if (f != null && f.existsSync()) {
        completedBytes += f.lengthSync();
      }
    }

    if (!hasState && partBytes == 0) {
      return null;
    }

    return HfInterruptedDownloadInfo(
      repoId: repoId,
      displayName: displayName,
      savedBytes: partBytes + completedBytes,
      status: status,
      updatedAt: updatedAt,
      spec: spec,
    );
  }

  /// Removes partial `.part` files and `download_state.json` for [rawRepoId].
  /// If no completed `manifest.json` exists, deletes the entire model folder.
  Future<void> discardInterruptedDownload(String rawRepoId) async {
    final repoId = normalizeRepoId(rawRepoId);
    if (repoId.isEmpty) return;

    await _cancelAndAwaitActiveDownload(repoId);

    final dir = await _modelDirectory(repoId);
    if (!dir.existsSync()) return;

    final manifestFile = File('${dir.path}/manifest.json');
    if (!manifestFile.existsSync()) {
      await dir.delete(recursive: true);
    } else {
      final stateFile = File('${dir.path}/$_downloadStateFileName');
      if (stateFile.existsSync()) {
        await stateFile.delete();
      }
      for (final entity in dir.listSync(recursive: true)) {
        if (entity is File && entity.path.endsWith('.part')) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    }
    _notifyNow();
  }

  Future<void> _cancelAndAwaitActiveDownload(String repoId) async {
    if (_activeDownload?.repoId != repoId) return;
    final pendingFuture = _activeDownloadFuture;
    cancelActiveDownload();
    if (pendingFuture != null) {
      try {
        await pendingFuture;
      } catch (_) {}
    }
  }

  /// Starts (or joins) a manager-owned background download for [spec] that
  /// survives Settings UI disposal and displays Android foreground progress.
  Future<DownloadedHfModelInfo> startBackgroundDownload(
    HuggingFaceModelSpec spec, {
    String? accessToken,
  }) {
    final existing = _activeDownload;
    if (existing != null) {
      if (existing.repoId == spec.repoId && _activeDownloadFuture != null) {
        return _activeDownloadFuture!;
      }
      return Future<DownloadedHfModelInfo>.error(
        AiTaggerException(
          'Already downloading ${existing.displayName}. Cancel it before starting another model download.',
          code: 'HF_DOWNLOAD_IN_PROGRESS',
        ),
      );
    }

    final future = downloadModel(spec, accessToken: accessToken);
    _activeDownloadFuture = future;
    unawaited(
      future.then<void>(
        (_) {
          if (identical(_activeDownloadFuture, future)) {
            _activeDownloadFuture = null;
          }
        },
        onError: (_, _) {
          if (identical(_activeDownloadFuture, future)) {
            _activeDownloadFuture = null;
          }
        },
      ),
    );
    return future;
  }

  /// Cancels the currently running model download, if any.
  void cancelActiveDownload() {
    final token = _activeCancelToken;
    if (token != null && !token.isCancelled) {
      token.cancel('User cancelled');
    }
  }

  /// Downloads all required files for [spec] from HuggingFace Hub into local
  /// app support storage with resumable HTTP Range support, automatic retries,
  /// integrity verification, checkpoint persistence, and background notifications.
  Future<DownloadedHfModelInfo> downloadModel(
    HuggingFaceModelSpec spec, {
    String? accessToken,
    CancelToken? cancelToken,
    void Function(HfDownloadProgress progress)? onProgress,
  }) {
    final effectiveCancelToken = cancelToken ?? CancelToken();
    final jobId = 'hf_model:${spec.repoId}';

    // Set active state synchronously BEFORE the first `await` so overlapping
    // calls to startBackgroundDownload() or deleteModel() observe it immediately.
    _activeCancelToken = effectiveCancelToken;
    _lastOutcome = null;
    _activeDownload = HfActiveDownloadState(
      repoId: spec.repoId,
      displayName: spec.displayName,
      jobId: jobId,
      maxAttempts: maxDownloadAttempts,
    );
    _notifyNow();

    final future = _runDownloadModel(
      spec,
      jobId: jobId,
      effectiveCancelToken: effectiveCancelToken,
      accessToken: accessToken,
      onProgress: onProgress,
    );
    _activeDownloadFuture = future;
    unawaited(
      future.then<void>(
        (_) {
          if (identical(_activeDownloadFuture, future)) {
            _activeDownloadFuture = null;
          }
        },
        onError: (_, _) {
          if (identical(_activeDownloadFuture, future)) {
            _activeDownloadFuture = null;
          }
        },
      ),
    );
    return future;
  }

  Future<DownloadedHfModelInfo> _runDownloadModel(
    HuggingFaceModelSpec spec, {
    required String jobId,
    required CancelToken effectiveCancelToken,
    String? accessToken,
    void Function(HfDownloadProgress progress)? onProgress,
  }) async {
    final normalizedRepoId = normalizeRepoId(spec.repoId);
    if (normalizedRepoId.isEmpty) {
      throw const AiTaggerException(
        'Invalid HuggingFace repository ID.',
        code: 'INVALID_HF_REPO',
        needsConfiguration: true,
      );
    }
    final dir = await _modelDirectory(normalizedRepoId);
    await dir.create(recursive: true);

    final filesToDownload = <String>[
      spec.tagsFile,
      if (spec.preprocessFile != null) spec.preprocessFile!,
      if (spec.infoFile != null) spec.infoFile!,
      spec.modelFile,
      if (spec.externalDataFile != null) spec.externalDataFile!,
    ];

    final completedFiles = await _readCompletedFilesCheckpoint(dir, spec);

    await _writeDownloadState(
      dir,
      spec: spec,
      status: 'downloading',
      completedFiles: completedFiles,
    );

    _notifier.registerCancelHandler(jobId, () {
      if (!effectiveCancelToken.isCancelled) {
        effectiveCancelToken.cancel('Cancelled from notification');
      }
    });
    await _notifier.startJob(
      jobId: jobId,
      kind: 'model',
      title: 'Downloading ${spec.displayName}',
      subtitle: 'Preparing download…',
      progress: 0,
      indeterminate: true,
    );

    final headers = _authHeaders(accessToken);
    try {
      for (var i = 0; i < filesToDownload.length; i++) {
        final rawRelPath = filesToDownload[i];
        final relPath = _sanitizeRepoRelativePath(rawRelPath);
        final targetFile = relPath == null
            ? null
            : _safeFileInModelDir(dir, relPath);
        if (relPath == null || targetFile == null) {
          throw const AiTaggerException(
            'Blocked unsafe file path in HuggingFace model spec.',
            code: 'INVALID_HF_PATH',
          );
        }
        final tmpFile = File('${targetFile.path}.part');
        await targetFile.parent.create(recursive: true);

        // Skip files already verified during an earlier interrupted attempt.
        if (completedFiles.contains(relPath) &&
            targetFile.existsSync() &&
            targetFile.lengthSync() > 0 &&
            !tmpFile.existsSync()) {
          final size = targetFile.lengthSync();
          final progress = HfDownloadProgress(
            currentFile: relPath,
            fileIndex: i,
            totalFiles: filesToDownload.length,
            receivedBytes: size,
            totalBytes: size,
            attempt: 1,
            maxAttempts: maxDownloadAttempts,
          );
          _emitProgress(
            spec: spec,
            jobId: jobId,
            progress: progress,
            onProgress: onProgress,
            forceNotification: true,
          );
          continue;
        }

        final encodedPath = relPath
            .split('/')
            .map(Uri.encodeComponent)
            .join('/');
        final url =
            'https://huggingface.co/${spec.repoId}/resolve/main/$encodedPath';

        await _downloadSingleFileWithFailsafe(
          url: url,
          relPath: relPath,
          fileIndex: i,
          totalFiles: filesToDownload.length,
          targetFile: targetFile,
          tmpFile: tmpFile,
          headers: headers,
          cancelToken: effectiveCancelToken,
          spec: spec,
          jobId: jobId,
          onProgress: onProgress,
        );

        completedFiles.add(relPath);
        await _writeDownloadState(
          dir,
          spec: spec,
          status: 'downloading',
          completedFiles: completedFiles,
        );
      }

      final manifestFile = File('${dir.path}/manifest.json');
      await manifestFile.writeAsString(
        jsonEncode({
          'repoId': spec.repoId,
          'displayName': spec.displayName,
          'modelFile': spec.modelFile,
          'externalDataFile': spec.externalDataFile,
          'tagsFile': spec.tagsFile,
          'preprocessFile': spec.preprocessFile,
          'infoFile': spec.infoFile,
        }),
      );

      final stateFile = File('${dir.path}/$_downloadStateFileName');
      if (stateFile.existsSync()) {
        await stateFile.delete();
      }

      final info = await getDownloadedModel(spec.repoId);
      if (info == null) {
        throw const AiTaggerException(
          'Model files finished downloading but could not be verified on disk.',
          code: 'HF_VERIFY_FAILED',
        );
      }

      final completionMsg =
          'Downloaded ${spec.repoId} (${_formatBytes(info.totalBytes)}).';
      _lastOutcome = HfDownloadOutcome(
        repoId: spec.repoId,
        displayName: spec.displayName,
        status: HfDownloadOutcomeStatus.completed,
        message: completionMsg,
        downloadedInfo: info,
      );
      await _notifier.finishJob(
        jobId: jobId,
        kind: 'model',
        title: 'AI model ready: ${spec.displayName}',
        subtitle: '${_formatBytes(info.totalBytes)} downloaded',
        success: true,
      );
      return info;
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) {
        await _writeDownloadState(
          dir,
          spec: spec,
          status: 'cancelled',
          completedFiles: completedFiles,
        );
        _lastOutcome = HfDownloadOutcome(
          repoId: spec.repoId,
          displayName: spec.displayName,
          status: HfDownloadOutcomeStatus.cancelled,
          message: 'Download cancelled. Partial progress was saved.',
        );
        await _notifier.cancelJob(jobId);
      } else {
        await _writeDownloadState(
          dir,
          spec: spec,
          status: 'interrupted',
          completedFiles: completedFiles,
        );
        final msg =
            'Download failed: ${NetworkSecurity.sanitizeErrorMessage(error)}';
        _lastOutcome = HfDownloadOutcome(
          repoId: spec.repoId,
          displayName: spec.displayName,
          status: HfDownloadOutcomeStatus.failed,
          message: msg,
        );
        await _notifier.finishJob(
          jobId: jobId,
          kind: 'model',
          title: 'Model download failed',
          subtitle: '${spec.displayName} — tap to resume',
          success: false,
        );
      }
      rethrow;
    } catch (error) {
      await _writeDownloadState(
        dir,
        spec: spec,
        status: 'interrupted',
        completedFiles: completedFiles,
      );
      final msg = error is AiTaggerException
          ? NetworkSecurity.redactSensitiveText(error.message)
          : 'Download failed: ${NetworkSecurity.sanitizeErrorMessage(error)}';
      _lastOutcome = HfDownloadOutcome(
        repoId: spec.repoId,
        displayName: spec.displayName,
        status: HfDownloadOutcomeStatus.failed,
        message: msg,
      );
      await _notifier.finishJob(
        jobId: jobId,
        kind: 'model',
        title: 'Model download failed',
        subtitle: '${spec.displayName} — tap to resume',
        success: false,
      );
      rethrow;
    } finally {
      _notifier.unregisterCancelHandler(jobId);
      if (identical(_activeCancelToken, effectiveCancelToken)) {
        _activeCancelToken = null;
      }
      if (_activeDownload?.jobId == jobId) {
        _activeDownload = null;
      }
      _notifyNow();
    }
  }

  Future<void> _downloadSingleFileWithFailsafe({
    required String url,
    required String relPath,
    required int fileIndex,
    required int totalFiles,
    required File targetFile,
    required File tmpFile,
    required Map<String, String> headers,
    required CancelToken cancelToken,
    required HuggingFaceModelSpec spec,
    required String jobId,
    void Function(HfDownloadProgress progress)? onProgress,
  }) async {
    final attempts = maxDownloadAttempts.clamp(1, 10);
    var resetFrom416Count = 0;

    for (var attempt = 1; attempt <= attempts; attempt++) {
      if (cancelToken.isCancelled) {
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(path: url),
          reason: cancelToken.cancelError?.error ?? 'Cancelled',
        );
      }

      try {
        final existingBytes = tmpFile.existsSync() ? tmpFile.lengthSync() : 0;
        final initialUri = Uri.parse(url);
        if (initialUri.scheme.toLowerCase() != 'https' ||
            initialUri.host.isEmpty) {
          throw const AiTaggerException(
            'HuggingFace download URL must use https://.',
            code: 'INSECURE_URL',
          );
        }
        var currentUri = initialUri;
        final hopHeaders = <String, String>{...headers};
        if (existingBytes > 0) {
          hopHeaders['Range'] = 'bytes=$existingBytes-';
        }

        late final Response<ResponseBody> response;
        var resolved = false;
        for (var hop = 0; hop <= _maxRedirects; hop++) {
          final candidate = await _dio.get<ResponseBody>(
            currentUri.toString(),
            cancelToken: cancelToken,
            options: Options(
              responseType: ResponseType.stream,
              headers: Map<String, String>.from(hopHeaders),
              followRedirects: false,
              validateStatus: (status) =>
                  status != null &&
                  ((status >= 200 && status < 300) ||
                      (status >= 300 && status < 400) ||
                      status == 416),
            ),
          );
          final code = candidate.statusCode ?? 200;
          if (code >= 300 && code < 400) {
            try {
              await candidate.data?.stream.drain<void>();
            } catch (_) {}
            if (hop >= _maxRedirects) {
              throw const AiTaggerException(
                'Too many redirects during model download.',
                code: 'HF_TOO_MANY_REDIRECTS',
              );
            }
            final location = candidate.headers.value('location')?.trim();
            if (location == null || location.isEmpty) {
              throw const AiTaggerException(
                'Redirect response missing Location header.',
                code: 'HF_INVALID_REDIRECT',
              );
            }
            final nextUri = currentUri.resolve(location);
            if (nextUri.scheme.toLowerCase() != 'https' ||
                nextUri.host.isEmpty ||
                nextUri.userInfo.isNotEmpty) {
              throw const AiTaggerException(
                'Blocked insecure redirect during model download.',
                code: 'INSECURE_REDIRECT',
              );
            }
            if (!NetworkSecurity.isSameOrigin(currentUri, nextUri)) {
              hopHeaders.remove('Authorization');
              hopHeaders.remove('authorization');
            }
            currentUri = nextUri;
            continue;
          }
          response = candidate;
          resolved = true;
          break;
        }
        if (!resolved) {
          throw const AiTaggerException(
            'Could not resolve model download.',
            code: 'HF_TOO_MANY_REDIRECTS',
          );
        }

        final statusCode = response.statusCode ?? 200;
        final contentRange = _ParsedContentRange.parse(
          response.headers.value('content-range'),
        );
        final contentLength = int.tryParse(
          response.headers.value(Headers.contentLengthHeader) ?? '',
        );

        if (statusCode == 416) {
          // Close unused stream cleanly.
          try {
            await response.data?.stream.drain<void>();
          } catch (_) {}

          final rangeTotal = contentRange?.total;
          if (rangeTotal != null &&
              rangeTotal > 0 &&
              existingBytes == rangeTotal) {
            await _finalizePartFile(
              tmpFile: tmpFile,
              targetFile: targetFile,
              expectedTotalBytes: rangeTotal,
            );
            _emitProgress(
              spec: spec,
              jobId: jobId,
              progress: HfDownloadProgress(
                currentFile: relPath,
                fileIndex: fileIndex,
                totalFiles: totalFiles,
                receivedBytes: rangeTotal,
                totalBytes: rangeTotal,
                attempt: attempt,
                maxAttempts: attempts,
              ),
              onProgress: onProgress,
              forceNotification: true,
            );
            return;
          }

          if (tmpFile.existsSync()) {
            await tmpFile.delete();
          }
          if (resetFrom416Count < 1) {
            resetFrom416Count++;
            attempt--;
            continue;
          }
          throw const _IncompleteDownloadException(
            'Server rejected resume range (HTTP 416).',
          );
        }

        final body = response.data;
        if (body == null) {
          throw const _IncompleteDownloadException(
            'Empty response body while downloading model file.',
          );
        }

        var append = false;
        var baseOffset = 0;
        int? expectedTotal;

        if (statusCode == 206 && existingBytes > 0) {
          if (contentRange?.start != null &&
              contentRange!.start != existingBytes) {
            // Range start mismatch: restart cleanly from byte 0.
            try {
              await body.stream.drain<void>();
            } catch (_) {}
            if (tmpFile.existsSync()) {
              await tmpFile.delete();
            }
            if (resetFrom416Count < 1) {
              resetFrom416Count++;
              attempt--;
              continue;
            }
            throw const _IncompleteDownloadException(
              'Server returned unexpected byte range offset.',
            );
          }
          append = true;
          baseOffset = existingBytes;
          if (contentRange?.total != null && contentRange!.total! > 0) {
            expectedTotal = contentRange.total;
          } else if (contentLength != null && contentLength > 0) {
            expectedTotal = existingBytes + contentLength;
          }
        } else {
          // HTTP 200 OK (or fresh download): overwrite from byte 0.
          append = false;
          baseOffset = 0;
          if (contentLength != null && contentLength > 0) {
            expectedTotal = contentLength;
          }
        }

        await _writeResponseStreamToPart(
          stream: body.stream,
          tmpFile: tmpFile,
          append: append,
          baseOffset: baseOffset,
          expectedTotalBytes: expectedTotal,
          cancelToken: cancelToken,
          url: url,
          onBytesWritten: (receivedBytes) {
            _emitProgress(
              spec: spec,
              jobId: jobId,
              progress: HfDownloadProgress(
                currentFile: relPath,
                fileIndex: fileIndex,
                totalFiles: totalFiles,
                receivedBytes: receivedBytes,
                totalBytes: expectedTotal ?? -1,
                attempt: attempt,
                maxAttempts: attempts,
              ),
              onProgress: onProgress,
              forceNotification:
                  expectedTotal != null && receivedBytes >= expectedTotal,
            );
          },
        );

        await _finalizePartFile(
          tmpFile: tmpFile,
          targetFile: targetFile,
          expectedTotalBytes: expectedTotal,
        );
        return;
      } catch (error) {
        if (error is DioException && CancelToken.isCancel(error)) {
          rethrow;
        }

        final isIncomplete = error is _IncompleteDownloadException;
        if (isIncomplete && tmpFile.existsSync()) {
          // Integrity mismatch: discard corrupt/incomplete .part before retry.
          try {
            await tmpFile.delete();
          } catch (_) {}
        }

        final canRetry =
            attempt < attempts && _isRetryableDownloadError(error);
        if (!canRetry) {
          if (isIncomplete) {
            throw AiTaggerException(
              error.message,
              code: 'HF_INCOMPLETE_DOWNLOAD',
            );
          }
          rethrow;
        }

        final nextAttempt = attempt + 1;
        final delay = retryBaseDelay * (1 << (attempt - 1));
        final retryNote = 'Retrying $relPath (attempt $nextAttempt/$attempts)…';
        final currentPartSize = tmpFile.existsSync() ? tmpFile.lengthSync() : 0;
        final retryProgress = HfDownloadProgress(
          currentFile: relPath,
          fileIndex: fileIndex,
          totalFiles: totalFiles,
          receivedBytes: currentPartSize,
          totalBytes: _activeDownload?.progress?.totalBytes ?? -1,
          attempt: nextAttempt,
          maxAttempts: attempts,
          statusNote: retryNote,
        );
        _emitProgress(
          spec: spec,
          jobId: jobId,
          progress: retryProgress,
          onProgress: onProgress,
          isRetrying: true,
          forceNotification: true,
        );
        await _delayWithCancel(delay, cancelToken, url);
      }
    }
  }

  Future<void> _writeResponseStreamToPart({
    required Stream<Uint8List> stream,
    required File tmpFile,
    required bool append,
    required int baseOffset,
    required int? expectedTotalBytes,
    required CancelToken cancelToken,
    required String url,
    required void Function(int receivedBytes) onBytesWritten,
  }) async {
    final sink = tmpFile.openWrite(
      mode: append ? FileMode.append : FileMode.write,
    );
    var writtenThisAttempt = 0;
    var sinceLastFlush = 0;
    var finished = false;
    final completer = Completer<void>();
    StreamSubscription<Uint8List>? subscription;

    void finishWithError(Object error, StackTrace stackTrace) {
      if (finished) return;
      finished = true;
      if (!completer.isCompleted) {
        completer.completeError(error, stackTrace);
      }
    }

    void finishSuccess() {
      if (finished) return;
      finished = true;
      if (!completer.isCompleted) {
        completer.complete();
      }
    }

    unawaited(
      cancelToken.whenCancel.then((cancelError) {
        if (finished) return;
        unawaited(subscription?.cancel());
        finishWithError(cancelError, StackTrace.current);
      }),
    );

    if (cancelToken.isCancelled) {
      await sink.close();
      throw DioException.requestCancelled(
        requestOptions: RequestOptions(path: url),
        reason: cancelToken.cancelError?.error ?? 'Cancelled',
      );
    }

    subscription = stream.listen(
      (chunk) {
        if (finished) return;
        if (cancelToken.isCancelled) {
          unawaited(subscription?.cancel());
          finishWithError(
            DioException.requestCancelled(
              requestOptions: RequestOptions(path: url),
              reason: cancelToken.cancelError?.error ?? 'Cancelled',
            ),
            StackTrace.current,
          );
          return;
        }
        if (chunk.isEmpty) return;
        sink.add(chunk);
        writtenThisAttempt += chunk.length;
        sinceLastFlush += chunk.length;
        onBytesWritten(baseOffset + writtenThisAttempt);

        if (sinceLastFlush >= _flushChunkThresholdBytes) {
          sinceLastFlush = 0;
          subscription?.pause(
            sink.flush().catchError((Object e, StackTrace st) {
              finishWithError(e, st);
            }),
          );
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        finishWithError(error, stackTrace);
      },
      onDone: finishSuccess,
      cancelOnError: true,
    );

    try {
      await completer.future;
    } finally {
      try {
        await subscription.cancel();
      } catch (_) {}
      try {
        await sink.flush();
      } catch (_) {}
      try {
        await sink.close();
      } catch (_) {}
    }
  }

  Future<void> _finalizePartFile({
    required File tmpFile,
    required File targetFile,
    required int? expectedTotalBytes,
  }) async {
    if (!tmpFile.existsSync()) {
      throw const _IncompleteDownloadException(
        'Temporary download file disappeared before verification.',
      );
    }
    final actualSize = tmpFile.lengthSync();
    if (actualSize <= 0) {
      throw const _IncompleteDownloadException(
        'Downloaded model file was empty (0 bytes).',
      );
    }
    if (expectedTotalBytes != null &&
        expectedTotalBytes > 0 &&
        actualSize != expectedTotalBytes) {
      throw _IncompleteDownloadException(
        'Downloaded file size ($actualSize B) did not match expected size ($expectedTotalBytes B).',
      );
    }

    if (targetFile.existsSync()) {
      await targetFile.delete();
    }
    await tmpFile.rename(targetFile.path);
  }

  void _emitProgress({
    required HuggingFaceModelSpec spec,
    required String jobId,
    required HfDownloadProgress progress,
    void Function(HfDownloadProgress progress)? onProgress,
    bool isRetrying = false,
    bool forceNotification = false,
  }) {
    _activeDownload = HfActiveDownloadState(
      repoId: spec.repoId,
      displayName: spec.displayName,
      jobId: jobId,
      progress: progress,
      statusNote: progress.statusNote,
      attempt: progress.attempt,
      maxAttempts: progress.maxAttempts,
      isRetrying: isRetrying,
    );
    _notifyProgressThrottled(force: forceNotification || isRetrying);
    onProgress?.call(progress);

    final fraction = progress.fraction;
    final pct = fraction != null ? (fraction * 100).round().clamp(0, 100) : null;
    final bytesPart = progress.totalBytes > 0
        ? '${_formatBytes(progress.receivedBytes)} / ${_formatBytes(progress.totalBytes)}'
        : _formatBytes(progress.receivedBytes);
    final filePart =
        'File ${progress.fileIndex + 1}/${progress.totalFiles} · ${progress.currentFile}';
    final subtitle = progress.statusNote ?? '$filePart · $bytesPart';

    unawaited(
      _notifier.updateJob(
        jobId: jobId,
        kind: 'model',
        title: 'Downloading ${spec.displayName}',
        subtitle: subtitle,
        progress: pct,
        indeterminate: pct == null || isRetrying,
        force: forceNotification,
      ),
    );
  }

  static bool _isRetryableDownloadError(Object error) {
    if (error is _IncompleteDownloadException) return true;
    if (error is SocketException ||
        error is HttpException ||
        error is HandshakeException ||
        error is TimeoutException) {
      return true;
    }
    if (error is DioException) {
      if (CancelToken.isCancel(error)) return false;
      switch (error.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
        case DioExceptionType.connectionError:
        case DioExceptionType.unknown:
          return true;
        case DioExceptionType.badResponse:
          final code = error.response?.statusCode ?? 0;
          return code == 408 || code == 429 || (code >= 500 && code < 600);
        case DioExceptionType.cancel:
        case DioExceptionType.badCertificate:
        default:
          return false;
      }
    }
    return false;
  }

  static Future<void> _delayWithCancel(
    Duration delay,
    CancelToken cancelToken,
    String url,
  ) async {
    if (delay <= Duration.zero) {
      if (cancelToken.isCancelled) {
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(path: url),
          reason: cancelToken.cancelError?.error ?? 'Cancelled',
        );
      }
      return;
    }
    final completer = Completer<void>();
    final timer = Timer(delay, () {
      if (!completer.isCompleted) completer.complete();
    });
    unawaited(
      cancelToken.whenCancel.then((err) {
        timer.cancel();
        if (!completer.isCompleted) completer.completeError(err);
      }),
    );
    await completer.future;
  }

  Future<Set<String>> _readCompletedFilesCheckpoint(
    Directory dir,
    HuggingFaceModelSpec spec,
  ) async {
    final stateFile = File('${dir.path}/$_downloadStateFileName');
    if (!stateFile.existsSync()) return <String>{};
    try {
      final decoded = jsonDecode(await stateFile.readAsString());
      if (decoded is! Map) return <String>{};
      if (decoded['repoId'] != spec.repoId) return <String>{};
      final rawList = decoded['completedFiles'];
      if (rawList is! List) return <String>{};
      return {
        for (final item in rawList)
          if (item is String) ?_sanitizeRepoRelativePath(item),
      };
    } catch (_) {
      return <String>{};
    }
  }

  Future<void> _writeDownloadState(
    Directory dir, {
    required HuggingFaceModelSpec spec,
    required String status,
    required Set<String> completedFiles,
  }) async {
    try {
      await dir.create(recursive: true);
      final stateFile = File('${dir.path}/$_downloadStateFileName');
      await stateFile.writeAsString(
        jsonEncode({
          'repoId': spec.repoId,
          'displayName': spec.displayName,
          'status': status,
          'updatedAt': DateTime.now().toUtc().toIso8601String(),
          'completedFiles': completedFiles.toList(growable: false),
          'spec': spec.toJson(),
        }),
      );
    } catch (_) {
      // Non-fatal: .part files still support resuming even if state file fails.
    }
  }

  /// Deletes all downloaded files for [rawRepoId].
  Future<void> deleteModel(String rawRepoId) async {
    final repoId = normalizeRepoId(rawRepoId);
    if (repoId.isEmpty) return;
    await _cancelAndAwaitActiveDownload(repoId);
    final dir = await _modelDirectory(repoId);
    _tagLabelsCache.removeWhere((path, _) => path.startsWith(dir.path));
    if (dir.existsSync()) {
      await dir.delete(recursive: true);
    }
    _notifyNow();
  }

  /// Reads and resolves the effective [OnnxPreprocessConfig] for a downloaded
  /// model, honoring local `preprocess.json` / `info.json` when using `auto`.
  Future<OnnxPreprocessConfig> resolveEffectivePreprocess({
    required DownloadedHfModelInfo downloaded,
    required OnnxPreprocessConfig fallback,
    required HuggingFacePreprocessMode mode,
  }) async {
    if (mode != HuggingFacePreprocessMode.auto) {
      return preprocessForMode(mode);
    }

    if (downloaded.preprocessPath != null) {
      try {
        final raw = jsonDecode(
          await File(downloaded.preprocessPath!).readAsString(),
        );
        final parsed = parsePreprocessJson(raw);
        if (parsed != null) return parsed;
      } catch (_) {}
    }

    if (downloaded.infoPath != null) {
      try {
        final raw = jsonDecode(await File(downloaded.infoPath!).readAsString());
        final parsed = parseInfoJson(raw, fallback: fallback);
        if (parsed != null) return parsed;
      } catch (_) {}
    }

    return fallback;
  }

  /// Loads and parses tag labels from a downloaded CSV or JSON tags file,
  /// caching the parsed label list in memory keyed by `(path, mtime, size)`.
  Future<List<HfTagLabel>> loadTagLabels(String tagsPath) async {
    final file = File(tagsPath);
    final stat = await file.stat();
    final modifiedMs = stat.modified.millisecondsSinceEpoch;
    final sizeBytes = stat.size;
    final cached = _tagLabelsCache[tagsPath];
    if (cached != null &&
        cached.modifiedMs == modifiedMs &&
        cached.sizeBytes == sizeBytes) {
      return cached.labels;
    }

    final content = await file.readAsString();
    final parsed = List<HfTagLabel>.unmodifiable(
      tagsPath.toLowerCase().endsWith('.json')
          ? parseTagLabelsJson(content)
          : parseTagLabelsCsv(content),
    );
    _tagLabelsCache[tagsPath] = (
      modifiedMs: modifiedMs,
      sizeBytes: sizeBytes,
      labels: parsed,
    );
    return parsed;
  }

  /// Parses WD14 / Z3D / JTP-3 tag CSV files into ordered [HfTagLabel] entries.
  ///
  /// Supports headers such as:
  /// - `tag_id,name,category,count`
  /// - `id,name,category,post_count`
  /// - `name` (single-column label list)
  static List<HfTagLabel> parseTagLabelsCsv(String content) {
    final lines = const LineSplitter().convert(content);
    if (lines.isEmpty) return const [];

    var startIndex = 0;
    var nameCol = 1;
    var categoryCol = 2;

    final firstCols = _splitCsvLine(lines.first)
        .map((c) => c.trim().toLowerCase())
        .toList(growable: false);
    if (firstCols.contains('name') ||
        firstCols.contains('tag') ||
        firstCols.contains('tag_id') ||
        firstCols.contains('id')) {
      startIndex = 1;
      final nIdx = firstCols.indexWhere((c) => c == 'name' || c == 'tag');
      if (nIdx >= 0) {
        nameCol = nIdx;
      } else if (firstCols.length == 1) {
        nameCol = 0;
      }
      categoryCol = firstCols.indexOf('category');
    } else if (firstCols.length == 1) {
      nameCol = 0;
      categoryCol = -1;
    }

    final labels = <HfTagLabel>[];
    for (var i = startIndex; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty) continue;
      final cols = _splitCsvLine(line);
      if (nameCol >= cols.length) continue;
      final name = cols[nameCol].trim();
      if (name.isEmpty) continue;
      int? category;
      if (categoryCol >= 0 && categoryCol < cols.length) {
        category = int.tryParse(cols[categoryCol].trim());
      }
      labels.add(HfTagLabel(name: name, category: category));
    }
    return labels;
  }

  /// Parses JSON tag index maps (e.g. RedRocket `tags.json`, Camie metadata
  /// `idx_to_tag`, or a plain string array) into ordered [HfTagLabel] entries.
  static List<HfTagLabel> parseTagLabelsJson(String content) {
    final decoded = jsonDecode(content);
    if (decoded is List) {
      return [
        for (final item in decoded)
          if (item is String && item.trim().isNotEmpty)
            HfTagLabel(name: item.trim()),
      ];
    }
    if (decoded is! Map) return const [];

    // Camie-tagger metadata structure: { "dataset_info": { "tag_mapping": { "idx_to_tag": { "0": "..." } } } }
    Map<dynamic, dynamic>? idxToTag;
    if (decoded['idx_to_tag'] is Map) {
      idxToTag = decoded['idx_to_tag'] as Map;
    } else if (decoded['dataset_info'] is Map) {
      final ds = decoded['dataset_info'] as Map;
      if (ds['tag_mapping'] is Map &&
          (ds['tag_mapping'] as Map)['idx_to_tag'] is Map) {
        idxToTag = (ds['tag_mapping'] as Map)['idx_to_tag'] as Map;
      }
    }

    if (idxToTag != null) {
      final entries = <(int, String)>[];
      idxToTag.forEach((key, value) {
        final idx = int.tryParse('$key');
        if (idx != null && value is String) {
          entries.add((idx, value));
        }
      });
      entries.sort((a, b) => a.$1.compareTo(b.$1));
      return [for (final e in entries) HfTagLabel(name: e.$2)];
    }

    // Either {"tag_name": 0} (JTP_PILOT2 tags.json) or {"0": "tag_name"}.
    final entries = <(int, String)>[];
    decoded.forEach((key, value) {
      if (key is String && value is num) {
        entries.add((value.toInt(), key));
      } else if (value is String) {
        final idx = int.tryParse('$key');
        if (idx != null) entries.add((idx, value));
      }
    });
    entries.sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final e in entries) HfTagLabel(name: e.$2)];
  }

  /// Parses HuggingFace timm `preprocess.json` (like `nzs234/eva02_large_E621_FULL_V1`).
  static OnnxPreprocessConfig? parsePreprocessJson(dynamic raw) {
    if (raw is! Map) return null;
    final steps = raw['test'] ?? raw['eval'] ?? raw['transforms'];
    if (steps is! List) return null;

    var inputSize = 448;
    var padColor = 'white';
    List<double>? mean;
    List<double>? std;
    var hasToTensor = false;

    for (final step in steps) {
      if (step is! Map) continue;
      final type = (step['type'] as String? ?? '').toLowerCase();
      if (type == 'resize' || type == 'centercrop') {
        final size = step['size'];
        if (size is List && size.isNotEmpty && size.first is num) {
          inputSize = (size.first as num).toInt();
        } else if (size is num) {
          inputSize = size.toInt();
        }
      } else if (type == 'padtosize') {
        final bg = (step['background_color'] as String? ?? '').toLowerCase();
        if (bg.contains('gray') || bg.contains('grey')) {
          padColor = 'gray';
        }
      } else if (type == 'totensor') {
        hasToTensor = true;
      } else if (type == 'normalize') {
        final rawMean = step['mean'];
        final rawStd = step['std'];
        if (rawMean is List &&
            rawStd is List &&
            rawMean.length == 3 &&
            rawStd.length == 3) {
          mean = [for (final v in rawMean) (v as num).toDouble()];
          std = [for (final v in rawStd) (v as num).toDouble()];
        }
      }
    }

    return OnnxPreprocessConfig(
      inputSize: inputSize,
      layout: 'nchw',
      colorOrder: 'RGB',
      normalization: (mean != null && std != null)
          ? 'mean_std'
          : (hasToTensor ? 'range_0_1' : 'range_0_255'),
      mean: mean,
      std: std,
      padColor: padColor,
      applySigmoid: false,
    );
  }

  /// Parses Hydrus/JTP `info.json` (like `0xk1ru/jtp-3-onnx`).
  static OnnxPreprocessConfig? parseInfoJson(
    dynamic raw, {
    OnnxPreprocessConfig? fallback,
  }) {
    if (raw is! Map) return null;
    final norm = (raw['normalization'] as String?) ?? fallback?.normalization;
    final color = (raw['color_order'] as String?) ?? fallback?.colorOrder;
    final activation = (raw['score_activation'] as String? ?? '').toLowerCase();
    return OnnxPreprocessConfig(
      inputSize: fallback?.inputSize ?? 384,
      layout: 'auto',
      colorOrder: (color ?? 'RGB').toUpperCase(),
      normalization: norm ?? 'range_-1_1',
      padColor: norm == 'range_-1_1' ? 'gray' : 'white',
      applySigmoid: activation == 'sigmoid',
    );
  }

  static OnnxPreprocessConfig preprocessForMode(
    HuggingFacePreprocessMode mode,
  ) {
    return switch (mode) {
      HuggingFacePreprocessMode.auto => const OnnxPreprocessConfig(
        inputSize: 448,
        layout: 'auto',
        colorOrder: 'BGR',
        normalization: 'range_0_255',
        padColor: 'white',
      ),
      HuggingFacePreprocessMode.wd14NhwcBgr255 => const OnnxPreprocessConfig(
        inputSize: 448,
        layout: 'nhwc',
        colorOrder: 'BGR',
        normalization: 'range_0_255',
        padColor: 'white',
      ),
      HuggingFacePreprocessMode.nchwRgb01 => const OnnxPreprocessConfig(
        inputSize: 448,
        layout: 'nchw',
        colorOrder: 'RGB',
        normalization: 'range_0_1',
        padColor: 'white',
      ),
      HuggingFacePreprocessMode.nchwRgbNeg1To1 => const OnnxPreprocessConfig(
        inputSize: 384,
        layout: 'nchw',
        colorOrder: 'RGB',
        normalization: 'range_-1_1',
        padColor: 'gray',
        applySigmoid: true,
      ),
    };
  }

  Future<Directory> _modelDirectory(String repoId) async {
    final base = await _baseDirectoryProvider();
    final safeName = repoId.replaceAll(_unsafeRepoCharRe, '__');
    return Directory('${base.path}/ai_models/$safeName');
  }

  void _notifyProgressThrottled({required bool force}) {
    if (_disposed) return;
    final now = DateTime.now();
    final last = _lastProgressNotifyAt;
    if (force ||
        last == null ||
        now.difference(last) >= _progressNotifyInterval) {
      _lastProgressNotifyAt = now;
      notifyListeners();
    }
  }

  void _notifyNow() {
    if (_disposed) return;
    _lastProgressNotifyAt = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    cancelActiveDownload();
    if (_ownsDio) {
      _dio.close(force: true);
    }
    super.dispose();
  }

  Map<String, String> _authHeaders(String? token) {
    final clean = token?.trim();
    if (clean == null || clean.isEmpty) return const {};
    return {'Authorization': 'Bearer $clean'};
  }

  String? _selectModelFile(List<String> files, {String? preferred}) {
    if (preferred != null && preferred.isNotEmpty) {
      if (files.contains(preferred)) return preferred;
      return preferred;
    }
    const priority = ['model.onnx', 'camie-tagger-v2.onnx', 'model_fp16.onnx'];
    for (final candidate in priority) {
      if (files.contains(candidate)) return candidate;
    }
    final onnxFiles = files
        .where((f) => f.toLowerCase().endsWith('.onnx'))
        .toList();
    if (onnxFiles.isEmpty) return null;
    // Prefer root-level files over nested directories.
    onnxFiles.sort((a, b) {
      final aDepth = '/'.allMatches(a).length;
      final bDepth = '/'.allMatches(b).length;
      if (aDepth != bDepth) return aDepth.compareTo(bDepth);
      return a.compareTo(b);
    });
    return onnxFiles.first;
  }

  String? _selectTagsFile(List<String> files, {String? preferred}) {
    if (preferred != null && preferred.isNotEmpty) {
      if (files.contains(preferred)) return preferred;
      return preferred;
    }
    const priority = [
      'tags-selected.csv',
      'selected_tags.csv',
      'model-labels.csv',
      'tags.csv',
      'e621Tags.csv',
      'tags.json',
      'camie-tagger-v2-metadata.json',
    ];
    for (final candidate in priority) {
      if (files.contains(candidate)) return candidate;
    }
    for (final f in files) {
      final lower = f.toLowerCase();
      if (lower.endsWith('.csv') &&
          (lower.contains('tag') || lower.contains('label'))) {
        return f;
      }
    }
    for (final f in files) {
      final lower = f.toLowerCase();
      if (lower.endsWith('.json') &&
          (lower.contains('tag') || lower.contains('vocab'))) {
        return f;
      }
    }
    return null;
  }

  static String _formatBytes(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
    }
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) {
      return '${(bytes / 1024).toStringAsFixed(0)} KB';
    }
    return '$bytes B';
  }

  static List<String> _splitCsvLine(String line) {
    final result = <String>[];
    final current = StringBuffer();
    var inQuotes = false;
    for (var i = 0; i < line.length; i++) {
      final ch = line[i];
      if (ch == '"') {
        if (inQuotes && i + 1 < line.length && line[i + 1] == '"') {
          current.write('"');
          i++;
        } else {
          inQuotes = !inQuotes;
        }
      } else if (ch == ',' && !inQuotes) {
        result.add(current.toString());
        current.clear();
      } else {
        current.write(ch);
      }
    }
    result.add(current.toString());
    return result;
  }
}
