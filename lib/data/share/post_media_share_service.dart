import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../api/e621_api_client.dart';
import '../cache/image_cache_service.dart';
import '../posts/post_detail.dart';
import '../posts/post_downloader.dart';
import '../posts/post_summary.dart';
import '../security/network_security.dart';
import '../storage/app_storage_service.dart';
import 'native_share_service.dart';

/// Resolved media descriptor for directly sharing a post's image, GIF, or video.
class PostShareMediaInfo {
  const PostShareMediaInfo({
    required this.postId,
    required this.mediaUrl,
    required this.fileExt,
    required this.mimeType,
    required this.fileName,
    this.fileSize,
    this.isSampleFallback = false,
  });

  final int postId;
  final String mediaUrl;
  final String fileExt;
  final String mimeType;
  final String fileName;
  final int? fileSize;
  final bool isSampleFallback;

  String get _normalizedExt => fileExt.trim().toLowerCase();

  bool get isVideo => _normalizedExt == 'mp4' || _normalizedExt == 'webm';

  bool get isGif => _normalizedExt == 'gif';

  bool get isImage =>
      _normalizedExt == 'jpg' ||
      _normalizedExt == 'jpeg' ||
      _normalizedExt == 'png' ||
      _normalizedExt == 'webp';

  /// Short lowercase noun for snackbars and progress labels.
  String get mediaKindLabel => isVideo
      ? 'video'
      : isGif
      ? 'GIF'
      : isImage
      ? 'image'
      : 'file';

  /// Capitalized noun for desktop clipboard confirmation messages.
  String get mediaKindCapitalized => isVideo
      ? 'Video'
      : isGif
      ? 'GIF'
      : isImage
      ? 'Image'
      : 'File';

  /// Title shown on the direct-share option in the share sheet.
  String get directShareTitle => isVideo
      ? 'Share video directly'
      : isGif
      ? 'Share GIF directly'
      : isImage
      ? 'Share image directly'
      : 'Share post file directly';

  /// Concise subtitle describing the file format and size (when known).
  String get directShareSubtitle {
    final extUpper = _normalizedExt.isEmpty
        ? 'FILE'
        : _normalizedExt.toUpperCase();
    final prefix = isSampleFallback ? 'Sample $extUpper' : extUpper;
    final size = fileSize;
    if (!isSampleFallback && size != null && size > 0) {
      return '$prefix · ${formatFileSize(size)} · Send the file itself';
    }
    return '$prefix · Send the file itself';
  }

  /// Resolves the best shareable media file for [summary] / [detail], or
  /// returns `null` when the post has no available media URL (e.g. deleted).
  static PostShareMediaInfo? resolve({
    required PostSummary summary,
    PostDetail? detail,
  }) {
    final effectiveDetail = detail ?? summary.preloadedDetail;
    final originalUrl = _firstNonEmpty([
      effectiveDetail?.fileUrl,
      summary.fileUrl,
    ]);
    final sampleUrl = _firstNonEmpty([
      effectiveDetail?.sampleUrl,
      summary.sampleUrl,
    ]);

    final String? chosenUrl;
    final bool isSampleFallback;
    if (originalUrl != null) {
      chosenUrl = originalUrl;
      isSampleFallback = false;
    } else if (sampleUrl != null) {
      chosenUrl = sampleUrl;
      isSampleFallback = true;
    } else {
      return null;
    }

    final rawExt = isSampleFallback
        ? (_extractUrlExtension(chosenUrl) ?? 'jpg')
        : (_firstNonEmpty([
                effectiveDetail?.fileExt,
                summary.fileExt,
                _extractUrlExtension(chosenUrl),
              ]) ??
              'bin');
    final normalizedExt = rawExt
        .trim()
        .toLowerCase()
        .replaceFirst('.', '');
    final ext = normalizedExt.isEmpty ? 'bin' : normalizedExt;

    final artists = effectiveDetail?.artists ?? const <String>[];
    final fileName = buildPostDownloadFileName(
      postId: summary.id,
      fileExt: ext,
      artists: artists,
    );
    final mimeType = DefaultAppStorageService.mimeTypeForExtension(ext);
    final size = effectiveDetail?.fileSize;

    return PostShareMediaInfo(
      postId: summary.id,
      mediaUrl: chosenUrl,
      fileExt: ext,
      mimeType: mimeType,
      fileName: fileName,
      fileSize: (size != null && size > 0) ? size : null,
      isSampleFallback: isSampleFallback,
    );
  }

  static String? _firstNonEmpty(List<String?> values) {
    for (final raw in values) {
      final trimmed = raw?.trim();
      if (trimmed != null && trimmed.isNotEmpty) {
        return trimmed;
      }
    }
    return null;
  }

  static String? _extractUrlExtension(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.pathSegments.isEmpty) return null;
    final last = uri.pathSegments.last;
    final dot = last.lastIndexOf('.');
    if (dot <= 0 || dot >= last.length - 1) return null;
    final ext = last.substring(dot + 1).toLowerCase();
    if (ext.length > 6) return null;
    return ext;
  }
}

/// Stages a post's image, GIF, or video into `<tempDir>/shared_media/` (reusing
/// the disk image cache whenever available) and hands it off to
/// [NativeShareService.shareFile].
class PostMediaShareService {
  PostMediaShareService({
    Dio? dio,
    NativeShareService? shareService,
    ImageCacheService? imageCacheService,
    Future<Directory> Function()? tempDirResolver,
    this.platformOverride,
  }) : _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 20),
               receiveTimeout: const Duration(minutes: 5),
             ),
           ),
       _shareService = shareService ?? NativeShareService.instance,
       _imageCacheService = imageCacheService ?? ImageCacheService.instance,
       _tempDirResolver = tempDirResolver ?? getTemporaryDirectory;

  static final PostMediaShareService instance = PostMediaShareService();

  static const int _maxRedirects = 5;
  static const Duration _staleCleanupAge = Duration(hours: 24);

  final Dio _dio;
  final NativeShareService _shareService;
  final ImageCacheService _imageCacheService;
  final Future<Directory> Function() _tempDirResolver;
  final TargetPlatform? platformOverride;

  TargetPlatform get _platform => platformOverride ?? defaultTargetPlatform;

  bool get _isDesktop =>
      !kIsWeb &&
      (_platform == TargetPlatform.linux ||
          _platform == TargetPlatform.windows ||
          _platform == TargetPlatform.macOS);

  /// Ensures the media file for [info] exists on disk under
  /// `<tempDir>/shared_media/<fileName>` and returns the ready [File].
  Future<File> stagePostMediaFile(
    PostShareMediaInfo info, {
    void Function(double? progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final validatedUri = _validateMediaUri(info.mediaUrl);
    if (cancelToken?.isCancelled == true) {
      throw const ApiException('Share cancelled.', isCancelled: true);
    }

    final baseDir = await _tempDirResolver();
    final sharedDir = Directory(
      '${baseDir.path}${Platform.pathSeparator}shared_media',
    );
    await sharedDir.create(recursive: true);
    unawaited(_cleanupStaleFiles(sharedDir));

    final safeFileName = _sanitizeSingleSegment(info.fileName);
    final targetPath =
        '${sharedDir.path}${Platform.pathSeparator}$safeFileName';
    final targetFile = File(targetPath);

    // Reuse an already-staged copy if non-empty.
    if (await targetFile.exists()) {
      final length = await targetFile.length();
      if (length > 0) {
        onProgress?.call(1.0);
        return targetFile;
      }
    }

    // Fast path: reuse bytes already stored in the persistent disk image cache
    // so viewed images/GIFs share instantly without re-downloading.
    if (!info.isVideo && _imageCacheService.hasDiskEntry(info.mediaUrl)) {
      try {
        final bytes = await _imageCacheService.getImageBytes(info.mediaUrl);
        if (cancelToken?.isCancelled == true) {
          throw const ApiException('Share cancelled.', isCancelled: true);
        }
        if (bytes.isNotEmpty) {
          final staged = await _writeBytesAtomically(targetPath, bytes);
          onProgress?.call(1.0);
          return staged;
        }
      } on ApiException {
        rethrow;
      } catch (_) {
        // Fall through to streaming network fetch if cache read fails.
      }
    }

    await _streamToPath(
      initialUri: validatedUri,
      targetPath: targetPath,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
    return targetFile;
  }

  /// Stages [info]'s media file and opens the platform share handler for it.
  Future<ShareOutcome> sharePostMedia(
    PostShareMediaInfo info, {
    void Function(double? progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final file = await stagePostMediaFile(
      info,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
    if (cancelToken?.isCancelled == true) {
      throw const ApiException('Share cancelled.', isCancelled: true);
    }
    return _shareService.shareFile(
      filePath: file.path,
      mimeType: info.mimeType,
      subject: 'Post #${info.postId}',
      fallbackCopyText: info.mediaUrl,
    );
  }

  /// Builds a concise, platform-appropriate confirmation message for a direct
  /// media share [outcome].
  String confirmationMessage(ShareOutcome outcome, PostShareMediaInfo info) {
    return switch (outcome) {
      ShareOutcome.sharedNatively =>
        _isDesktop
            ? '${info.mediaKindCapitalized} copied — paste into any app'
            : 'Share sheet opened',
      ShareOutcome.copiedToClipboard => 'Direct file link copied',
    };
  }

  Uri _validateMediaUri(String rawUrl) {
    try {
      return NetworkSecurity.validateEndpointUri(
        rawUrl,
        allowLocalHttp: true,
        allowRemoteHttp: false,
      );
    } on FormatException {
      throw const ApiException(
        'Post file URL uses an insecure or unsupported scheme.',
      );
    }
  }

  Future<File> _writeBytesAtomically(String targetPath, Uint8List bytes) async {
    final partPath = '$targetPath.part';
    final partFile = File(partPath);
    try {
      await partFile.writeAsBytes(bytes, flush: true);
      final target = File(targetPath);
      if (await target.exists()) {
        await target.delete();
      }
      return await partFile.rename(targetPath);
    } catch (_) {
      await _deleteQuietly(partPath);
      rethrow;
    }
  }

  Future<void> _streamToPath({
    required Uri initialUri,
    required String targetPath,
    void Function(double? progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final partPath = '$targetPath.part';
    final partFile = File(partPath);
    var currentUri = initialUri;
    final headers = <String, String>{'User-Agent': E621ApiClient.userAgent};

    try {
      late Response<ResponseBody> response;
      for (var hop = 0; hop <= _maxRedirects; hop++) {
        final candidate = await _dio.get<ResponseBody>(
          currentUri.toString(),
          cancelToken: cancelToken,
          options: Options(
            responseType: ResponseType.stream,
            headers: headers,
            followRedirects: false,
            validateStatus: (status) =>
                status != null &&
                ((status >= 200 && status < 300) ||
                    (status >= 300 && status < 400)),
          ),
        );
        final status = candidate.statusCode ?? 0;
        if (status >= 300 && status < 400) {
          await candidate.data?.stream.drain<void>();
          if (hop >= _maxRedirects) {
            throw const ApiException(
              'Too many redirects while preparing media to share.',
            );
          }
          final location = candidate.headers.value(HttpHeaders.locationHeader);
          if (location == null || location.trim().isEmpty) {
            throw const ApiException(
              'Redirect response was missing a Location header.',
            );
          }
          final resolved = currentUri.resolve(location.trim());
          final nextUri = _validateMediaUri(resolved.toString());
          if (currentUri.scheme.toLowerCase() == 'https' &&
              nextUri.scheme.toLowerCase() != 'https') {
            throw const ApiException(
              'Blocked insecure downgrade while preparing media to share.',
            );
          }
          currentUri = nextUri;
          continue;
        }
        response = candidate;
        break;
      }

      final body = response.data;
      if (body == null) {
        throw const ApiException('Empty response while preparing media.');
      }

      final totalHeader = response.headers.value(HttpHeaders.contentLengthHeader);
      final totalBytes = totalHeader == null ? null : int.tryParse(totalHeader);
      var receivedBytes = 0;

      final sink = partFile.openWrite(mode: FileMode.writeOnly);
      try {
        await for (final chunk in body.stream) {
          if (cancelToken?.isCancelled == true) {
            throw const ApiException('Share cancelled.', isCancelled: true);
          }
          if (chunk.isEmpty) continue;
          sink.add(chunk);
          receivedBytes += chunk.length;
          if (totalBytes != null && totalBytes > 0) {
            onProgress?.call((receivedBytes / totalBytes).clamp(0.0, 1.0));
          } else {
            onProgress?.call(null);
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      if (receivedBytes <= 0) {
        throw const ApiException('Downloaded file was empty.');
      }

      final target = File(targetPath);
      if (await target.exists()) {
        await target.delete();
      }
      await partFile.rename(targetPath);
      onProgress?.call(1.0);
    } on DioException catch (error) {
      await _deleteQuietly(partPath);
      if (CancelToken.isCancel(error)) {
        throw const ApiException('Share cancelled.', isCancelled: true);
      }
      throw ApiException(
        error.message ?? 'Could not download media to share.',
      );
    } on ApiException {
      await _deleteQuietly(partPath);
      rethrow;
    } catch (_) {
      await _deleteQuietly(partPath);
      throw const ApiException('Could not prepare media to share.');
    }
  }

  Future<void> _cleanupStaleFiles(Directory sharedDir) async {
    try {
      final cutoff = DateTime.now().subtract(_staleCleanupAge);
      await for (final entity in sharedDir.list(followLinks: false)) {
        if (entity is! File) continue;
        final stat = await entity.stat();
        if (stat.modified.isBefore(cutoff)) {
          await _deleteQuietly(entity.path);
        }
      }
    } catch (_) {
      // Best-effort cleanup only.
    }
  }

  String _sanitizeSingleSegment(String rawName) {
    final cleaned = rawName
        .replaceAll(RegExp(r'[\\/:*?"<>|]+'), '_')
        .replaceAll(RegExp(r'\.{2,}'), '.')
        .trim();
    if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') {
      return 'e305_share_item.bin';
    }
    return cleaned;
  }

  Future<void> _deleteQuietly(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // Ignore cleanup errors.
    }
  }
}
