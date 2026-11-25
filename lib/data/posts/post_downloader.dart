import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';

import '../accounts/account_repository.dart';
import '../api/e621_api_client.dart';
import '../security/network_security.dart';
import '../settings/app_settings.dart';
import '../storage/app_storage_service.dart';
import 'download_filename_template.dart';
import 'download_record_store.dart';
import 'post_detail.dart';
import 'post_summary.dart';

/// Result describing where a downloaded post file was stored.
class PostDownloadResult {
  const PostDownloadResult({
    required this.fileName,
    required this.destinationDescription,
    this.filePath,
  });

  final String fileName;
  final String destinationDescription;
  final String? filePath;
}

/// Abstract service for downloading a post's original file.
abstract class PostDownloadService {
  Future<PostDownloadResult> downloadPost({
    required PostSummary summary,
    PostDetail? detail,
    void Function(double? progress)? onProgress,
    CancelToken? cancelToken,
  });
}

final RegExp _nonAlphaNumRe = RegExp(r'[^a-z0-9]');
final RegExp _illegalFilenameCharsRe = RegExp(r'[\\/:*?"<>|\s]+');
final RegExp _multiUnderscoreRe = RegExp(r'_+');
final RegExp _trimUnderscoresRe = RegExp(r'^_+|_+$');
final RegExp _contentRangeRe = RegExp(
  r'^bytes\s+(\d+)-(\d+)/(\d+|\*)$',
  caseSensitive: false,
);
final RegExp _unsatisfiedContentRangeRe = RegExp(
  r'^bytes\s+\*/(\d+)$',
  caseSensitive: false,
);

/// Builds a sanitized cross-platform filename such as `e305_4005902_artist.png`.
///
/// Retained for backwards compatibility; customizable templates use
/// [formatPostDownloadFileName].
String buildPostDownloadFileName({
  required int postId,
  required String fileExt,
  List<String> artists = const [],
}) {
  final cleanExt = fileExt
      .trim()
      .toLowerCase()
      .replaceAll(_nonAlphaNumRe, '');
  final ext = cleanExt.isEmpty ? 'bin' : cleanExt;

  final rawArtist = artists.isNotEmpty ? artists.first : '';
  final sanitizedArtist = rawArtist
      .trim()
      .replaceAll(_illegalFilenameCharsRe, '_')
      .replaceAll(_multiUnderscoreRe, '_')
      .replaceAll(_trimUnderscoresRe, '');

  if (sanitizedArtist.isEmpty) {
    return 'e305_$postId.$ext';
  }
  final clipped = sanitizedArtist.length > 48
      ? sanitizedArtist.substring(0, 48)
      : sanitizedArtist;
  return 'e305_${postId}_$clipped.$ext';
}

typedef DirectoryResolver = Future<Directory?> Function();
typedef GallerySaver =
    Future<void> Function(
      String path, {
      required bool isVideo,
      required String album,
    });

/// Cross-platform post downloader saving to a user-chosen custom directory
/// (filesystem or Android SAF `content://` tree URI) when configured, or
/// falling back to Gallery (`e305` album) on mobile and `<Downloads>/e305/` on
/// desktop.
class DefaultPostDownloadService implements PostDownloadService {
  DefaultPostDownloadService({
    Dio? dio,
    this.platformOverride,
    DirectoryResolver? downloadsDirResolver,
    DirectoryResolver? documentsDirResolver,
    DirectoryResolver? tempDirResolver,
    GallerySaver? gallerySaver,
    this.settingsRepository,
    this.accountRepository,
    AppStorageService? storageService,
    this.downloadRecordStore,
    this.maxAttempts = 3,
    this.retryDelay = const Duration(seconds: 1),
  }) : _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 20),
               receiveTimeout: const Duration(minutes: 5),
             ),
           ),
       _downloadsDirResolver = downloadsDirResolver ?? getDownloadsDirectory,
       _documentsDirResolver =
           documentsDirResolver ?? getApplicationDocumentsDirectory,
       _tempDirResolver = tempDirResolver ?? getTemporaryDirectory,
       _gallerySaver = gallerySaver ?? _defaultGallerySave,
       _storageService = storageService ?? DefaultAppStorageService();

  static const String galleryAlbumName = 'e305';
  static const String timeoutPauseCancelReason =
      'Paused by Android service timeout';
  static const int _flushChunkThresholdBytes = 1024 * 1024; // 1 MB backpressure
  static const int _maxRedirects = 5;
  static const Set<String> _galleryImageExts = {
    'jpg',
    'jpeg',
    'png',
    'gif',
    'webp',
  };
  static const Set<String> _galleryVideoExts = {'mp4', 'webm'};

  final Dio _dio;
  final TargetPlatform? platformOverride;
  final DirectoryResolver _downloadsDirResolver;
  final DirectoryResolver _documentsDirResolver;
  final DirectoryResolver _tempDirResolver;
  final GallerySaver _gallerySaver;
  final SettingsRepository? settingsRepository;
  final AccountRepository? accountRepository;
  final AppStorageService _storageService;
  final DownloadRecordStore? downloadRecordStore;

  /// Maximum number of download attempts per post on transient errors.
  final int maxAttempts;

  /// Base exponential backoff delay between retries (`retryDelay * 2^(attempt-1)`).
  final Duration retryDelay;

  TargetPlatform get _platform => platformOverride ?? defaultTargetPlatform;

  bool get _isMobile =>
      _platform == TargetPlatform.android || _platform == TargetPlatform.iOS;

  @override
  Future<PostDownloadResult> downloadPost({
    required PostSummary summary,
    PostDetail? detail,
    void Function(double? progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final effectiveDetail = detail ?? summary.preloadedDetail;
    final downloadUrl = _firstNonEmpty([
      effectiveDetail?.fileUrl,
      summary.fileUrl,
    ]);
    if (downloadUrl == null) {
      throw const ApiException('This post has no downloadable file URL.');
    }
    try {
      NetworkSecurity.validateEndpointUri(
        downloadUrl,
        allowLocalHttp: true,
        allowRemoteHttp: false,
      );
    } on FormatException {
      throw const ApiException(
        'Post file URL uses an insecure or unsupported scheme.',
      );
    }

    final ext =
        _firstNonEmpty([effectiveDetail?.fileExt, summary.fileExt]) ?? 'bin';
    final normalizedExt = ext.toLowerCase();

    final settings = settingsRepository?.settings;
    final template =
        settings?.downloadFilenameTemplate ?? defaultDownloadFilenameTemplate;
    final activeHost = accountRepository?.activeAccount?.host;
    final fileName = formatPostDownloadFileName(
      template: template,
      summary: summary,
      detail: effectiveDetail,
      siteName: activeHost,
    );

    final customDir = settings?.downloadDirectory?.trim();
    if (customDir != null && customDir.isNotEmpty) {
      return _downloadToCustomDirectory(
        url: downloadUrl,
        customDirectory: customDir,
        customDirectoryLabel: settings?.downloadDirectoryLabel,
        fileName: fileName,
        normalizedExt: normalizedExt,
        postId: summary.id,
        siteHost: activeHost,
        onProgress: onProgress,
        cancelToken: cancelToken,
      );
    }

    if (_isMobile) {
      return _downloadMobile(
        url: downloadUrl,
        fileName: fileName,
        normalizedExt: normalizedExt,
        postId: summary.id,
        siteHost: activeHost,
        onProgress: onProgress,
        cancelToken: cancelToken,
      );
    }

    return _downloadDesktop(
      url: downloadUrl,
      fileName: fileName,
      postId: summary.id,
      siteHost: activeHost,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
  }

  Future<PostDownloadResult> _downloadToCustomDirectory({
    required String url,
    required String customDirectory,
    String? customDirectoryLabel,
    required String fileName,
    required String normalizedExt,
    required int postId,
    String? siteHost,
    void Function(double? progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final pathParts = splitDownloadRelativePath(fileName);
    final normalizedName = _formatRelativeName(pathParts);
    final mimeType = DefaultAppStorageService.mimeTypeForExtension(
      normalizedExt,
    );
    final displayFolder = _storageService.describeDirectory(
      customDirectory,
      label: customDirectoryLabel,
      defaultDescription: customDirectory,
    );

    if (DefaultAppStorageService.isContentUri(customDirectory)) {
      final tempDir = await _tempDirResolver() ?? Directory.systemTemp;
      final tempPath =
          '${tempDir.path}${Platform.pathSeparator}e305_saf_${postId}_${_stableDirKey(customDirectory)}_${pathParts.fileName}';
      try {
        await _streamToPath(
          url: url,
          savePath: tempPath,
          onProgress: onProgress,
          cancelToken: cancelToken,
        );
        final saved = await _storageService.saveLocalFileToDirectory(
          directory: customDirectory,
          sourcePath: tempPath,
          fileName: normalizedName,
          mimeType: mimeType,
        );
        await _recordDownloadQuietly(
          directory: customDirectory,
          fileLocation: saved.location,
          fileName: saved.name,
          postId: postId,
          siteHost: siteHost,
        );
        return PostDownloadResult(
          fileName: saved.name,
          filePath: saved.location,
          destinationDescription: 'Saved to $displayFolder/${saved.name}',
        );
      } finally {
        await _deleteQuietly(tempPath);
      }
    }

    final targetDir = Directory(customDirectory);
    final savePath = _resolveSavePath(targetDir.path, pathParts);
    await File(savePath).parent.create(recursive: true);
    await _streamToPath(
      url: url,
      savePath: savePath,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
    await _recordDownloadQuietly(
      directory: targetDir.path,
      fileLocation: savePath,
      fileName: normalizedName,
      postId: postId,
      siteHost: siteHost,
    );
    return PostDownloadResult(
      fileName: normalizedName,
      filePath: savePath,
      destinationDescription: 'Saved to $savePath',
    );
  }

  Future<PostDownloadResult> _downloadMobile({
    required String url,
    required String fileName,
    required String normalizedExt,
    required int postId,
    String? siteHost,
    void Function(double? progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final pathParts = splitDownloadRelativePath(fileName);
    final normalizedName = _formatRelativeName(pathParts);
    final targetAlbum = _buildGalleryAlbumName(pathParts.directories);
    final isGalleryImage = _galleryImageExts.contains(normalizedExt);
    final isGalleryVideo = _galleryVideoExts.contains(normalizedExt);

    if (isGalleryImage || isGalleryVideo) {
      final tempDir = await _tempDirResolver();
      if (tempDir != null) {
        final tempPath =
            '${tempDir.path}${Platform.pathSeparator}e305_mobile_${postId}_${pathParts.fileName}';
        try {
          await _streamToPath(
            url: url,
            savePath: tempPath,
            onProgress: onProgress,
            cancelToken: cancelToken,
          );
          try {
            await _gallerySaver(
              tempPath,
              isVideo: isGalleryVideo,
              album: targetAlbum,
            );
            return PostDownloadResult(
              fileName: normalizedName,
              destinationDescription: 'Saved to Photos ($targetAlbum)',
            );
          } catch (_) {
            // If the OS gallery rejects a format (e.g. .webm on iOS), preserve the
            // downloaded file in app documents instead of failing the download.
            final moved = await _moveToAppFolder(tempPath, pathParts);
            await _recordDownloadQuietly(
              directory: moved.rootDir,
              fileLocation: moved.filePath,
              fileName: normalizedName,
              postId: postId,
              siteHost: siteHost,
            );
            return PostDownloadResult(
              fileName: normalizedName,
              filePath: moved.filePath,
              destinationDescription: 'Saved to ${moved.filePath}',
            );
          }
        } finally {
          await _deleteQuietly(tempPath);
        }
      }
    }

    final baseDir =
        await _documentsDirResolver() ?? await _downloadsDirResolver();
    if (baseDir == null) {
      throw const ApiException('Could not access storage folder for download.');
    }
    final targetDir = Directory(
      '${baseDir.path}${Platform.pathSeparator}$galleryAlbumName',
    );
    final savePath = _resolveSavePath(targetDir.path, pathParts);
    await File(savePath).parent.create(recursive: true);
    await _streamToPath(
      url: url,
      savePath: savePath,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
    await _recordDownloadQuietly(
      directory: targetDir.path,
      fileLocation: savePath,
      fileName: normalizedName,
      postId: postId,
      siteHost: siteHost,
    );
    return PostDownloadResult(
      fileName: normalizedName,
      filePath: savePath,
      destinationDescription: 'Saved to $savePath',
    );
  }

  Future<PostDownloadResult> _downloadDesktop({
    required String url,
    required String fileName,
    required int postId,
    String? siteHost,
    void Function(double? progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final pathParts = splitDownloadRelativePath(fileName);
    final normalizedName = _formatRelativeName(pathParts);
    final baseDir =
        await _downloadsDirResolver() ?? await _documentsDirResolver();
    if (baseDir == null) {
      throw const ApiException('Could not locate a Downloads folder.');
    }
    final targetDir = Directory(
      '${baseDir.path}${Platform.pathSeparator}$galleryAlbumName',
    );
    final savePath = _resolveSavePath(targetDir.path, pathParts);
    await File(savePath).parent.create(recursive: true);

    await _streamToPath(
      url: url,
      savePath: savePath,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
    await _recordDownloadQuietly(
      directory: targetDir.path,
      fileLocation: savePath,
      fileName: normalizedName,
      postId: postId,
      siteHost: siteHost,
    );
    return PostDownloadResult(
      fileName: normalizedName,
      filePath: savePath,
      destinationDescription: 'Saved to $savePath',
    );
  }

  Future<void> _recordDownloadQuietly({
    required String directory,
    required String fileLocation,
    required String fileName,
    required int postId,
    String? siteHost,
  }) async {
    final store = downloadRecordStore;
    if (store == null) return;
    try {
      await store.recordDownload(
        directory: directory,
        fileLocation: fileLocation,
        fileName: fileName,
        postId: postId,
        siteHost: siteHost,
      );
    } catch (_) {
      // Non-fatal: filename updater can still parse post IDs from filenames.
    }
  }

  Future<void> _streamToPath({
    required String url,
    required String savePath,
    void Function(double? progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final partPath = '$savePath.part';
    final partFile = File(partPath);
    final attempts = maxAttempts.clamp(1, 10);
    var resetFrom416Count = 0;

    for (var attempt = 1; attempt <= attempts; attempt++) {
      if (cancelToken?.isCancelled == true) {
        final preservePart =
            cancelToken?.cancelError?.error == timeoutPauseCancelReason;
        if (!preservePart) {
          await _deleteQuietly(partPath);
        }
        throw const ApiException('Download cancelled.', isCancelled: true);
      }

      try {
        final existingBytes = partFile.existsSync() ? partFile.lengthSync() : 0;
        final headers = <String, String>{'User-Agent': E621ApiClient.userAgent};
        if (existingBytes > 0) {
          headers['Range'] = 'bytes=$existingBytes-';
        }

        var currentUri = NetworkSecurity.validateEndpointUri(
          url,
          allowLocalHttp: true,
          allowRemoteHttp: false,
        );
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
                      (status >= 300 && status < 400) ||
                      status == 416),
            ),
          );
          final hopCode = candidate.statusCode ?? 200;
          if (hopCode >= 300 && hopCode < 400) {
            try {
              await candidate.data?.stream.drain<void>();
            } catch (_) {}
            if (hop >= _maxRedirects) {
              throw const ApiException('Too many redirects while downloading.');
            }
            final location = candidate.headers.value('location')?.trim();
            if (location == null || location.isEmpty) {
              throw const ApiException('Redirect missing destination.');
            }
            final resolved = currentUri.resolve(location);
            final Uri nextUri;
            try {
              nextUri = NetworkSecurity.validateEndpointUri(
                resolved.toString(),
                allowLocalHttp: currentUri.scheme.toLowerCase() == 'http',
                allowRemoteHttp: false,
              );
            } on FormatException {
              throw const ApiException(
                'Blocked insecure redirect while downloading post.',
              );
            }
            if (currentUri.scheme.toLowerCase() == 'https' &&
                nextUri.scheme.toLowerCase() != 'https') {
              throw const ApiException(
                'Blocked HTTPS to HTTP downgrade redirect.',
              );
            }
            currentUri = nextUri;
            continue;
          }
          response = candidate;
          break;
        }

        final statusCode = response.statusCode ?? 200;
        final contentRange = _parseContentRange(
          response.headers.value('content-range'),
        );
        final contentLength = int.tryParse(
          response.headers.value(Headers.contentLengthHeader) ?? '',
        );

        if (statusCode == 416) {
          try {
            await response.data?.stream.drain<void>();
          } catch (_) {}

          final rangeTotal = contentRange?.total;
          if (rangeTotal != null &&
              rangeTotal > 0 &&
              existingBytes == rangeTotal) {
            await _verifyAndPromotePart(
              partFile: partFile,
              savePath: savePath,
              expectedTotal: rangeTotal,
            );
            onProgress?.call(1.0);
            return;
          }

          await _deleteQuietly(partPath);
          if (resetFrom416Count < 1) {
            resetFrom416Count++;
            attempt--;
            continue;
          }
          throw const _PostIncompleteException(
            'Server rejected resume range (HTTP 416).',
          );
        }

        final body = response.data;
        if (body == null) {
          throw const _PostIncompleteException(
            'Empty response body while downloading file.',
          );
        }

        var append = false;
        var baseOffset = 0;
        int? expectedTotal;

        if (statusCode == 206 && existingBytes > 0) {
          if (contentRange?.start != null &&
              contentRange!.start != existingBytes) {
            try {
              await body.stream.drain<void>();
            } catch (_) {}
            await _deleteQuietly(partPath);
            if (resetFrom416Count < 1) {
              resetFrom416Count++;
              attempt--;
              continue;
            }
            throw const _PostIncompleteException(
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
          append = false;
          baseOffset = 0;
          if (contentLength != null && contentLength > 0) {
            expectedTotal = contentLength;
          }
        }

        await _writeStreamToPart(
          stream: body.stream,
          partFile: partFile,
          append: append,
          baseOffset: baseOffset,
          expectedTotal: expectedTotal,
          cancelToken: cancelToken,
          onProgress: onProgress,
        );

        await _verifyAndPromotePart(
          partFile: partFile,
          savePath: savePath,
          expectedTotal: expectedTotal,
        );
        return;
      } catch (error) {
        final preservePart =
            cancelToken?.cancelError?.error == timeoutPauseCancelReason;
        if (error is ApiException && error.isCancelled) {
          if (!preservePart) {
            await _deleteQuietly(partPath);
          }
          rethrow;
        }
        if (error is DioException && CancelToken.isCancel(error)) {
          if (!preservePart) {
            await _deleteQuietly(partPath);
          }
          throw const ApiException('Download cancelled.', isCancelled: true);
        }

        final isIncomplete = error is _PostIncompleteException;
        if (isIncomplete) {
          await _deleteQuietly(partPath);
        }

        final canRetry = attempt < attempts && _isRetryableError(error);
        if (!canRetry) {
          await _deleteQuietly(partPath);
          if (error is ApiException) rethrow;
          if (error is DioException) {
            throw ApiException(
              NetworkSecurity.sanitizeErrorMessage(
                error,
                fallback: 'Download failed. Please try again.',
              ),
              statusCode: error.response?.statusCode,
            );
          }
          throw ApiException(
            isIncomplete
                ? error.message
                : 'Download failed. Please try again.',
          );
        }

        final delay = retryDelay * (1 << (attempt - 1));
        await _delayWithCancel(delay, cancelToken);
      }
    }
  }

  Future<void> _writeStreamToPart({
    required Stream<Uint8List> stream,
    required File partFile,
    required bool append,
    required int baseOffset,
    required int? expectedTotal,
    required CancelToken? cancelToken,
    void Function(double? progress)? onProgress,
  }) async {
    final sink = partFile.openWrite(
      mode: append ? FileMode.append : FileMode.write,
    );
    var writtenThisAttempt = 0;
    var sinceLastFlush = 0;
    var finished = false;
    final completer = Completer<void>();
    StreamSubscription<Uint8List>? subscription;

    void finishError(Object err, StackTrace st) {
      if (finished) return;
      finished = true;
      if (!completer.isCompleted) {
        completer.completeError(err, st);
      }
    }

    void finishOk() {
      if (finished) return;
      finished = true;
      if (!completer.isCompleted) {
        completer.complete();
      }
    }

    if (cancelToken != null) {
      if (cancelToken.isCancelled) {
        await sink.close();
        throw const ApiException('Download cancelled.', isCancelled: true);
      }
      unawaited(
        cancelToken.whenCancel.then((_) {
          if (finished) return;
          unawaited(subscription?.cancel());
          finishError(
            const ApiException('Download cancelled.', isCancelled: true),
            StackTrace.current,
          );
        }),
      );
    }

    subscription = stream.listen(
      (chunk) {
        if (finished) return;
        if (cancelToken?.isCancelled == true) {
          unawaited(subscription?.cancel());
          finishError(
            const ApiException('Download cancelled.', isCancelled: true),
            StackTrace.current,
          );
          return;
        }
        if (chunk.isEmpty) return;
        sink.add(chunk);
        writtenThisAttempt += chunk.length;
        sinceLastFlush += chunk.length;
        if (onProgress != null) {
          if (expectedTotal != null && expectedTotal > 0) {
            onProgress(
              ((baseOffset + writtenThisAttempt) / expectedTotal).clamp(
                0.0,
                1.0,
              ),
            );
          } else {
            onProgress(null);
          }
        }
        if (sinceLastFlush >= _flushChunkThresholdBytes) {
          sinceLastFlush = 0;
          subscription?.pause(
            sink.flush().catchError((Object e, StackTrace st) {
              finishError(e, st);
            }),
          );
        }
      },
      onError: finishError,
      onDone: finishOk,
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

  Future<void> _verifyAndPromotePart({
    required File partFile,
    required String savePath,
    required int? expectedTotal,
  }) async {
    if (!partFile.existsSync()) {
      throw const _PostIncompleteException(
        'Downloaded temporary file is missing.',
      );
    }
    final actualLength = partFile.lengthSync();
    if (actualLength <= 0) {
      throw const _PostIncompleteException(
        'Downloaded file was empty (0 bytes).',
      );
    }
    if (expectedTotal != null &&
        expectedTotal > 0 &&
        actualLength != expectedTotal) {
      throw _PostIncompleteException(
        'Downloaded file size ($actualLength B) did not match expected length ($expectedTotal B).',
      );
    }

    final targetFile = File(savePath);
    if (targetFile.existsSync()) {
      await targetFile.delete();
    }
    await partFile.rename(savePath);
  }

  static ({int? start, int? total})? _parseContentRange(String? header) {
    if (header == null) return null;
    final trimmed = header.trim();
    final rangeMatch = _contentRangeRe.firstMatch(trimmed);
    if (rangeMatch != null) {
      final start = int.tryParse(rangeMatch.group(1)!);
      final totalRaw = rangeMatch.group(3)!;
      final total = totalRaw == '*' ? null : int.tryParse(totalRaw);
      return (start: start, total: total);
    }
    final unsatisfiedMatch = _unsatisfiedContentRangeRe.firstMatch(trimmed);
    if (unsatisfiedMatch != null) {
      return (start: null, total: int.tryParse(unsatisfiedMatch.group(1)!));
    }
    return null;
  }

  static bool _isRetryableError(Object error) {
    if (error is _PostIncompleteException) return true;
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
    CancelToken? cancelToken,
  ) async {
    if (delay <= Duration.zero) {
      if (cancelToken?.isCancelled == true) {
        throw const ApiException('Download cancelled.', isCancelled: true);
      }
      return;
    }
    final completer = Completer<void>();
    final timer = Timer(delay, () {
      if (!completer.isCompleted) completer.complete();
    });
    if (cancelToken != null) {
      unawaited(
        cancelToken.whenCancel.then((_) {
          timer.cancel();
          if (!completer.isCompleted) {
            completer.completeError(
              const ApiException('Download cancelled.', isCancelled: true),
            );
          }
        }),
      );
    }
    await completer.future;
  }

  Future<({String rootDir, String filePath})> _moveToAppFolder(
    String tempPath,
    ({List<String> directories, String fileName}) pathParts,
  ) async {
    final baseDir = await _documentsDirResolver() ?? Directory.systemTemp;
    final targetDir = Directory(
      '${baseDir.path}${Platform.pathSeparator}$galleryAlbumName',
    );
    final destination = _resolveSavePath(targetDir.path, pathParts);
    await File(destination).parent.create(recursive: true);
    final tempFile = File(tempPath);
    try {
      await tempFile.rename(destination);
    } catch (_) {
      await tempFile.copy(destination);
      await _deleteQuietly(tempPath);
    }
    return (rootDir: targetDir.path, filePath: destination);
  }

  static String _formatRelativeName(
    ({List<String> directories, String fileName}) parts,
  ) {
    if (parts.directories.isEmpty) return parts.fileName;
    return '${parts.directories.join('/')}/${parts.fileName}';
  }

  static String _buildGalleryAlbumName(List<String> directories) {
    if (directories.isEmpty) return galleryAlbumName;
    return '$galleryAlbumName/${directories.join('/')}';
  }

  static String _resolveSavePath(
    String rootDir,
    ({List<String> directories, String fileName}) parts,
  ) {
    var base = rootDir;
    while (base.length > 1 &&
        (base.endsWith(Platform.pathSeparator) || base.endsWith('/'))) {
      base = base.substring(0, base.length - 1);
    }
    final resolved = <String>[base, ...parts.directories, parts.fileName]
        .join(Platform.pathSeparator);
    if (!NetworkSecurity.isPathWithinDirectory(resolved, base)) {
      throw const ApiException('Blocked unsafe download destination path.');
    }
    return resolved;
  }

  Future<void> _deleteQuietly(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // Ignore temp cleanup errors.
    }
  }

  static Future<void> _defaultGallerySave(
    String path, {
    required bool isVideo,
    required String album,
  }) async {
    if (isVideo) {
      await Gal.putVideo(path, album: album);
    } else {
      await Gal.putImage(path, album: album);
    }
  }

  static String _stableDirKey(String directory) {
    final bytes = utf8.encode(directory);
    var hash = 0x811c9dc5;
    for (final b in bytes) {
      final x = (hash ^ b) & 0xffffffff;
      hash = (((x & 0xff) << 24) + (x * 0x0193)) & 0xffffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  static String? _firstNonEmpty(List<String?> candidates) {
    for (final value in candidates) {
      if (value != null && value.trim().isNotEmpty) return value.trim();
    }
    return null;
  }
}

class _PostIncompleteException implements Exception {
  const _PostIncompleteException(this.message);
  final String message;

  @override
  String toString() => message;
}
