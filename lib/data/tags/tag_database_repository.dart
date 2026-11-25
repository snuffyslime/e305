import 'dart:io';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/e621_api_client.dart';
import '../posts/post_summary.dart';
import '../security/network_security.dart';
import 'tag_database.dart';

export 'tag_database.dart' show AvoidPostingMatch, AvoidPostingStatus;

/// Lifecycle states of the local nightly tag database sync.
enum TagSyncStatus { idle, checking, downloading, indexing, ready, error }

/// Immutable snapshot describing the local SQLite tag database status.
class TagDatabaseState {
  const TagDatabaseState({
    this.status = TagSyncStatus.idle,
    this.tagCount = 0,
    this.aliasCount = 0,
    this.avoidPostingCount = 0,
    this.lastSyncedAt,
    this.progress,
    this.errorMessage,
    this.hasLocalDatabase = false,
  });

  final TagSyncStatus status;
  final int tagCount;
  final int aliasCount;
  final int avoidPostingCount;
  final DateTime? lastSyncedAt;

  /// Download progress (`0.0..1.0`), or `null` when indeterminate / idle.
  final double? progress;
  final String? errorMessage;
  final bool hasLocalDatabase;

  bool get isSyncing =>
      status == TagSyncStatus.checking ||
      status == TagSyncStatus.downloading ||
      status == TagSyncStatus.indexing;

  TagDatabaseState copyWith({
    TagSyncStatus? status,
    int? tagCount,
    int? aliasCount,
    int? avoidPostingCount,
    DateTime? lastSyncedAt,
    double? progress,
    bool clearProgress = false,
    String? errorMessage,
    bool clearError = false,
    bool? hasLocalDatabase,
  }) {
    return TagDatabaseState(
      status: status ?? this.status,
      tagCount: tagCount ?? this.tagCount,
      aliasCount: aliasCount ?? this.aliasCount,
      avoidPostingCount: avoidPostingCount ?? this.avoidPostingCount,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      progress: clearProgress ? null : (progress ?? this.progress),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      hasLocalDatabase: hasLocalDatabase ?? this.hasLocalDatabase,
    );
  }
}

typedef DbExportsFetcher = Future<List<DbExportEntry>> Function(String host);
typedef BaseDirectoryProvider = Future<Directory> Function();
typedef TagFileDownloader =
    Future<void> Function(
      String url,
      String savePath,
      void Function(int received, int total) onProgress,
    );
typedef TagDbBuilder =
    Future<TagBuildSummary> Function({
      required String tagsGzPath,
      String? aliasesGzPath,
      String? implicationsGzPath,
      required String outputDbPath,
    });

/// Manages the local SQLite tag & alias database: opening on startup, checking
/// daily export checksums, downloading `.csv.gz` streams, indexing in a
/// background isolate, and swapping atomically without breaking autocomplete.
class TagDatabaseRepository extends ChangeNotifier {
  TagDatabaseRepository({
    required this.prefs,
    required this.fetchExports,
    BaseDirectoryProvider? baseDirectoryProvider,
    TagFileDownloader? downloadFile,
    TagDbBuilder? buildDatabase,
    Dio? downloadDio,
  }) : _baseDirectoryProvider =
           baseDirectoryProvider ?? getApplicationSupportDirectory,
       _ownedDio = (downloadFile == null && downloadDio == null)
           ? _createDefaultDio()
           : null,
       _downloadDio = downloadDio,
       _customDownloadFile = downloadFile,
       _buildDatabase = buildDatabase ?? _defaultBuildInIsolate;

  static Dio _createDefaultDio() => Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 30),
      sendTimeout: const Duration(seconds: 30),
      receiveTimeout: const Duration(minutes: 5),
    ),
  );

  static const Duration _progressNotifyInterval = Duration(milliseconds: 120);

  static const String tagsChecksumKey = 'e305.tag_db.tags_checksum.v1';
  static const String aliasesChecksumKey = 'e305.tag_db.aliases_checksum.v1';
  static const String implicationsChecksumKey =
      'e305.tag_db.implications_checksum.v1';
  static const String lastSyncedAtKey = 'e305.tag_db.last_synced_at.v1';
  static const String tagCountKey = 'e305.tag_db.tag_count.v1';
  static const String aliasCountKey = 'e305.tag_db.alias_count.v1';
  static const String avoidPostingCountKey =
      'e305.tag_db.avoid_posting_count.v1';

  final SharedPreferences prefs;
  final DbExportsFetcher fetchExports;
  final BaseDirectoryProvider _baseDirectoryProvider;
  final Dio? _ownedDio;
  final Dio? _downloadDio;
  final TagFileDownloader? _customDownloadFile;
  final TagDbBuilder _buildDatabase;

  final TagDatabase _database = TagDatabase();
  TagDatabaseState _state = const TagDatabaseState();
  bool _syncInProgress = false;
  bool _disposed = false;
  String? _dbFilePath;
  DateTime? _lastProgressNotifyAt;

  Future<void> _downloadFile(
    String url,
    String savePath,
    void Function(int received, int total) onProgress,
  ) {
    final custom = _customDownloadFile;
    if (custom != null) {
      return custom(url, savePath, onProgress);
    }
    return _defaultDownloadFile(
      _downloadDio ?? _ownedDio!,
      url,
      savePath,
      onProgress,
    );
  }

  TagDatabaseState get state => _state;

  /// Loads persisted metadata and opens `tags_v1.sqlite` if already downloaded.
  Future<void> initialize() async {
    final dir = await _dbDirectory();
    final dbPath = '${dir.path}/tags_v1.sqlite';
    _dbFilePath = dbPath;

    final tagCount = prefs.getInt(tagCountKey) ?? 0;
    final aliasCount = prefs.getInt(aliasCountKey) ?? 0;
    final avoidPostingCount = prefs.getInt(avoidPostingCountKey) ?? 0;
    final rawLastSync = prefs.getString(lastSyncedAtKey);
    final lastSyncedAt = rawLastSync != null
        ? DateTime.tryParse(rawLastSync)
        : null;

    var hasDb = false;
    final file = File(dbPath);
    if (file.existsSync() && file.lengthSync() > 0) {
      try {
        _database.openReadOnly(dbPath);
        hasDb = _database.isOpen;
      } catch (_) {
        _database.close();
        hasDb = false;
      }
    }

    _updateState(
      TagDatabaseState(
        status: hasDb ? TagSyncStatus.ready : TagSyncStatus.idle,
        tagCount: hasDb ? tagCount : 0,
        aliasCount: hasDb ? aliasCount : 0,
        avoidPostingCount: hasDb && _database.hasAvoidPostingsTable
            ? avoidPostingCount
            : 0,
        lastSyncedAt: lastSyncedAt,
        hasLocalDatabase: hasDb,
      ),
    );
  }

  /// Queries the local SQLite database for prefix & alias tag suggestions.
  List<TagSuggestion> searchLocal(String prefix, {int limit = 15}) {
    if (!_database.isOpen) return const [];
    return _database.searchPrefix(prefix, limit: limit);
  }

  /// Queries the local SQLite database for compound/word-boundary matches
  /// containing [word] (used by semantic tag search).
  List<TagSuggestion> searchWordMatchesLocal(
    String word, {
    int? category,
    int limit = 15,
  }) {
    if (!_database.isOpen) return const [];
    return _database.searchWordMatches(word, category: category, limit: limit);
  }

  /// Offloads batch word-boundary/substring tag lookups onto a background
  /// isolate when backed by a local file database, falling back synchronously
  /// if no file path exists.
  Future<Map<String, List<TagSuggestion>>> searchWordMatchesBatchAsync(
    List<String> words, {
    int? category,
    int limit = 15,
  }) async {
    if (!_database.isOpen || limit <= 0 || words.isEmpty) return const {};
    final path = _database.dbPath;
    if (path != null &&
        path.isNotEmpty &&
        path != ':memory:' &&
        File(path).existsSync()) {
      return TagDatabase.searchWordMatchesBatchInIsolate(
        dbPath: path,
        words: words,
        category: category,
        limit: limit,
      );
    }
    return {
      for (final w in words)
        w: _database.searchWordMatches(w, category: category, limit: limit),
    };
  }

  /// Resolves an exact tag or active alias against the local SQLite database.
  TagSuggestion? resolveLocalTag(String rawTag) {
    if (!_database.isOpen) return null;
    return _database.resolveTag(rawTag);
  }

  /// Looks up a single tag against the locally cached Avoid Posting /
  /// Conditional DNP table (resolving active aliases automatically).
  AvoidPostingMatch? lookupAvoidPostingLocal(String rawTag) {
    if (!_database.isOpen) return null;
    return _database.lookupAvoidPosting(rawTag);
  }

  /// Silently checks a list of upload tags against the locally cached Avoid
  /// Posting / Conditional DNP table.
  List<AvoidPostingMatch> checkAvoidPostingsLocal(Iterable<String> rawTags) {
    if (!_database.isOpen) return const [];
    return _database.checkAvoidPostings(rawTags);
  }

  /// Whether the open local database includes the cached `avoid_postings` table.
  bool get hasAvoidPostingsTable => _database.hasAvoidPostingsTable;

  /// Whether the local SQLite tag & alias database is currently open and ready.
  bool get hasOpenLocalDatabase => _database.isOpen;

  /// Updates a single tag's category in the local SQLite DB immediately after
  /// a successful `PATCH /tags/{id}.json`.
  Future<void> updateLocalTagCategory(String tagName, int category) async {
    if (!_database.isOpen) return;
    try {
      _database.updateTagCategoryLocal(tagName, category);
    } catch (_) {
      // Non-fatal; next nightly sync will also carry the canonical category.
    }
  }

  /// Returns `true` if no local database exists or if [lastSyncedAt] is older
  /// than the latest daily `04:30 UTC` e621 export window.
  bool isSyncDue({DateTime? now}) {
    if (!_state.hasLocalDatabase) return true;
    return isTimestampStale(
      lastSyncedAt: _state.lastSyncedAt,
      now: now ?? DateTime.now().toUtc(),
    );
  }

  /// Pure freshness helper comparing [lastSyncedAt] against the latest
  /// `04:30 UTC` publish window prior to [now].
  static bool isTimestampStale({
    required DateTime? lastSyncedAt,
    required DateTime now,
  }) {
    if (lastSyncedAt == null) return true;
    final utcNow = now.toUtc();
    var latestWindow = DateTime.utc(utcNow.year, utcNow.month, utcNow.day, 4, 30);
    if (utcNow.isBefore(latestWindow)) {
      latestWindow = latestWindow.subtract(const Duration(days: 1));
    }
    return lastSyncedAt.toUtc().isBefore(latestWindow);
  }

  /// Checks `db_exports.json`, downloads updated gzipped CSVs, indexes in a
  /// background isolate, and atomically swaps `tags_v1.sqlite`.
  ///
  /// Returns `true` when the local database is up to date after this call.
  Future<bool> syncNow({
    String host = 'https://e926.net',
    bool force = false,
  }) async {
    if (_syncInProgress) return false;
    _syncInProgress = true;

    Directory? stagingDir;
    try {
      _updateState(
        _state.copyWith(
          status: TagSyncStatus.checking,
          clearError: true,
          clearProgress: true,
        ),
      );

      final dbDir = await _dbDirectory();
      final liveDbPath = _dbFilePath ?? '${dbDir.path}/tags_v1.sqlite';
      _dbFilePath = liveDbPath;

      final exports = await fetchExports(host);
      DbExportEntry? tagsExport;
      DbExportEntry? aliasesExport;
      DbExportEntry? implicationsExport;
      for (final entry in exports) {
        if (entry.name == 'tags') {
          tagsExport = entry;
        } else if (entry.name == 'tag_aliases') {
          aliasesExport = entry;
        } else if (entry.name == 'tag_implications') {
          implicationsExport = entry;
        }
      }

      if (tagsExport == null || tagsExport.url.isEmpty) {
        throw const FormatException('Daily tags export was not found on server.');
      }

      final savedTagsChecksum = prefs.getString(tagsChecksumKey);
      final savedAliasesChecksum = prefs.getString(aliasesChecksumKey);
      final savedImplicationsChecksum = prefs.getString(
        implicationsChecksumKey,
      );
      final liveExists =
          File(liveDbPath).existsSync() && File(liveDbPath).lengthSync() > 0;
      if (liveExists && !_database.isOpen) {
        try {
          _database.openReadOnly(liveDbPath);
        } catch (_) {
          _database.close();
        }
      }

      final checksumsMatch =
          !force &&
          liveExists &&
          tagsExport.checksum.isNotEmpty &&
          tagsExport.checksum == savedTagsChecksum &&
          (aliasesExport == null ||
              aliasesExport.checksum == savedAliasesChecksum) &&
          (implicationsExport == null ||
              (implicationsExport.checksum == savedImplicationsChecksum &&
                  _database.hasAvoidPostingsTable));

      if (checksumsMatch) {
        if (!_database.isOpen) {
          _database.openReadOnly(liveDbPath);
        }
        final syncedAt = DateTime.now().toUtc();
        await prefs.setString(lastSyncedAtKey, syncedAt.toIso8601String());
        _updateState(
          _state.copyWith(
            status: TagSyncStatus.ready,
            lastSyncedAt: syncedAt,
            hasLocalDatabase: _database.isOpen,
            clearProgress: true,
            clearError: true,
          ),
        );
        return true;
      }

      stagingDir = Directory('${dbDir.path}/staging');
      if (stagingDir.existsSync()) {
        stagingDir.deleteSync(recursive: true);
      }
      stagingDir.createSync(recursive: true);

      final tagsGzPath = '${stagingDir.path}/tags.csv.gz';
      final aliasesGzPath =
          (aliasesExport != null && aliasesExport.url.isNotEmpty)
          ? '${stagingDir.path}/tag_aliases.csv.gz'
          : null;
      final implicationsGzPath =
          (implicationsExport != null && implicationsExport.url.isNotEmpty)
          ? '${stagingDir.path}/tag_implications.csv.gz'
          : null;
      final stagingDbPath = '${stagingDir.path}/tags_staging.sqlite';

      _updateState(
        _state.copyWith(status: TagSyncStatus.downloading, progress: 0),
      );

      _validateExportUrl(tagsExport.url);
      if (aliasesExport != null) _validateExportUrl(aliasesExport.url);
      if (implicationsExport != null) _validateExportUrl(implicationsExport.url);

      await _downloadFile(tagsExport.url, tagsGzPath, (received, total) {
        final effectiveTotal = total > 0 ? total : tagsExport!.fileSize;
        if (effectiveTotal > 0) {
          final frac = (received / effectiveTotal).clamp(0.0, 1.0) * 0.80;
          _updateProgressThrottled(frac);
        }
      });
      await _verifyChecksumIfSha256(tagsGzPath, tagsExport.checksum, 'tags');

      if (aliasesExport != null && aliasesGzPath != null) {
        await _downloadFile(aliasesExport.url, aliasesGzPath, (received, total) {
          final effectiveTotal = total > 0 ? total : aliasesExport!.fileSize;
          if (effectiveTotal > 0) {
            final frac =
                0.80 + (received / effectiveTotal).clamp(0.0, 1.0) * 0.10;
            _updateProgressThrottled(frac);
          }
        });
        await _verifyChecksumIfSha256(
          aliasesGzPath,
          aliasesExport.checksum,
          'tag_aliases',
        );
      }

      if (implicationsExport != null && implicationsGzPath != null) {
        await _downloadFile(implicationsExport.url, implicationsGzPath, (
          received,
          total,
        ) {
          final effectiveTotal = total > 0
              ? total
              : implicationsExport!.fileSize;
          if (effectiveTotal > 0) {
            final frac =
                0.90 + (received / effectiveTotal).clamp(0.0, 1.0) * 0.10;
            _updateProgressThrottled(frac);
          }
        });
        await _verifyChecksumIfSha256(
          implicationsGzPath,
          implicationsExport.checksum,
          'tag_implications',
        );
      }

      _updateState(
        _state.copyWith(status: TagSyncStatus.indexing, clearProgress: true),
      );

      final summary = await _buildDatabase(
        tagsGzPath: tagsGzPath,
        aliasesGzPath: aliasesGzPath,
        implicationsGzPath: implicationsGzPath,
        outputDbPath: stagingDbPath,
      );

      // Atomically swap staged SQLite file into live path without leaving a
      // missing-file window on POSIX platforms.
      _database.close();
      final liveFile = File(liveDbPath);
      final stagedFile = File(stagingDbPath);
      try {
        stagedFile.renameSync(liveDbPath);
      } on FileSystemException {
        if (Platform.isWindows && liveFile.existsSync()) {
          liveFile.deleteSync();
          stagedFile.renameSync(liveDbPath);
        } else {
          rethrow;
        }
      }
      _database.openReadOnly(liveDbPath);

      final syncedAt = DateTime.now().toUtc();
      await prefs.setString(tagsChecksumKey, tagsExport.checksum);
      if (aliasesExport != null) {
        await prefs.setString(aliasesChecksumKey, aliasesExport.checksum);
      }
      if (implicationsExport != null) {
        await prefs.setString(
          implicationsChecksumKey,
          implicationsExport.checksum,
        );
      }
      await prefs.setString(lastSyncedAtKey, syncedAt.toIso8601String());
      await prefs.setInt(tagCountKey, summary.tagCount);
      await prefs.setInt(aliasCountKey, summary.aliasCount);
      await prefs.setInt(avoidPostingCountKey, summary.avoidPostingCount);

      _cleanupStaging(stagingDir);

      _updateState(
        TagDatabaseState(
          status: TagSyncStatus.ready,
          tagCount: summary.tagCount,
          aliasCount: summary.aliasCount,
          avoidPostingCount: summary.avoidPostingCount,
          lastSyncedAt: syncedAt,
          hasLocalDatabase: _database.isOpen,
        ),
      );
      return true;
    } catch (error) {
      _cleanupStaging(stagingDir);
      // Re-open the previous working DB if it was closed or still exists.
      if (!_database.isOpen &&
          _dbFilePath != null &&
          File(_dbFilePath!).existsSync() &&
          File(_dbFilePath!).lengthSync() > 0) {
        try {
          _database.openReadOnly(_dbFilePath!);
        } catch (_) {}
      }
      _updateState(
        _state.copyWith(
          status: TagSyncStatus.error,
          errorMessage: NetworkSecurity.sanitizeErrorMessage(error),
          clearProgress: true,
          hasLocalDatabase: _database.isOpen,
        ),
      );
      return false;
    } finally {
      _syncInProgress = false;
    }
  }

  Future<Directory> _dbDirectory() async {
    final base = await _baseDirectoryProvider();
    final dir = Directory('${base.path}/tag_db');
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return dir;
  }

  void _cleanupStaging(Directory? dir) {
    if (dir == null) return;
    try {
      if (dir.existsSync()) {
        dir.deleteSync(recursive: true);
      }
    } catch (_) {}
  }

  void _updateProgressThrottled(double fraction) {
    _state = _state.copyWith(progress: fraction);
    if (_disposed) return;
    final now = DateTime.now();
    final last = _lastProgressNotifyAt;
    if (last == null ||
        fraction >= 1.0 ||
        now.difference(last) >= _progressNotifyInterval) {
      _lastProgressNotifyAt = now;
      notifyListeners();
    }
  }

  void _updateState(TagDatabaseState next) {
    _state = next;
    _lastProgressNotifyAt = null;
    if (!_disposed) {
      notifyListeners();
    }
  }

  static final RegExp _sha256HexRe = RegExp(r'^[0-9a-fA-F]{64}$');

  static void _validateExportUrl(String url) {
    NetworkSecurity.validateEndpointUri(
      url,
      allowLocalHttp: true,
      allowRemoteHttp: false,
    );
  }

  static Future<void> _verifyChecksumIfSha256(
    String filePath,
    String expectedChecksum,
    String label,
  ) async {
    final clean = expectedChecksum.trim().toLowerCase();
    if (!_sha256HexRe.hasMatch(clean)) return;
    final actual = await NetworkSecurity.sha256FileHex(File(filePath));
    if (actual != clean) {
      throw StateError('SHA-256 checksum mismatch for $label export.');
    }
  }

  static Future<void> _defaultDownloadFile(
    Dio dio,
    String url,
    String savePath,
    void Function(int received, int total) onProgress,
  ) async {
    _validateExportUrl(url);
    await dio.download(
      url,
      savePath,
      onReceiveProgress: onProgress,
      options: Options(
        headers: const {'User-Agent': E621ApiClient.userAgent},
        receiveTimeout: const Duration(minutes: 5),
      ),
    );
  }

  static Future<TagBuildSummary> _defaultBuildInIsolate({
    required String tagsGzPath,
    String? aliasesGzPath,
    String? implicationsGzPath,
    required String outputDbPath,
  }) {
    return Isolate.run(
      () => TagDatabase.buildFromGzipFiles(
        tagsGzPath: tagsGzPath,
        aliasesGzPath: aliasesGzPath,
        implicationsGzPath: implicationsGzPath,
        outputDbPath: outputDbPath,
      ),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _ownedDio?.close(force: true);
    _database.close();
    super.dispose();
  }
}
