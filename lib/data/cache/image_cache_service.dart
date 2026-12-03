import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import '../api/e621_api_client.dart';
import '../security/network_security.dart';

/// Scheduling priority for [ImageCacheService] network downloads.
///
/// [high] is reserved for images currently visible on screen (grid tiles,
/// active Post Viewer media, avatars, previews). [low] is used for speculative
/// background preloading (`preloadUrls`, adjacent-page and adjacent-post
/// prefetches).
enum ImageFetchPriority {
  /// Currently visible on-screen image; jumps ahead of queued [low] work and
  /// pauses dispatching new [low] downloads until active [high] work finishes.
  high,

  /// Speculative background preload; yields concurrency slots and bandwidth to
  /// any queued or active [high] request.
  low,
}

/// Progress callback reporting bytes received and optional total bytes (`-1`
/// when the server omits `Content-Length`).
typedef ImageDownloadProgressCallback = void Function(int received, int total);

/// Function signature for fetching raw image bytes from the network.
typedef ImageBytesFetcher =
    Future<Uint8List> Function(
      String url,
      Map<String, String> headers,
      ImageDownloadProgressCallback? onProgress,
    );

/// Persistent, byte-bounded LRU disk cache for post images shared across
/// searches, pages, the post viewer, and app restarts.
///
/// Uses a local SQLite index for O(1) total-size tracking and deterministic
/// least-recently-used eviction, plus a priority-aware download scheduler and
/// in-flight request deduplication so visible on-screen images always preempt
/// background preloads and concurrent requests for the same URL perform only
/// one HTTP download.
class ImageCacheService extends ChangeNotifier {
  ImageCacheService({
    ImageBytesFetcher? fetcher,
    int maxSizeBytes = defaultMaxSizeBytes,
    int maxHighPriorityConcurrency = defaultMaxHighPriorityConcurrency,
    int maxLowPriorityConcurrency = defaultMaxLowPriorityConcurrency,
  }) : _fetcher = fetcher ?? _defaultHttpFetch,
       _limitBytes = maxSizeBytes,
       _maxHighPriorityConcurrency = maxHighPriorityConcurrency < 1
           ? 1
           : maxHighPriorityConcurrency,
       _maxLowPriorityConcurrency = maxLowPriorityConcurrency < 1
           ? 1
           : maxLowPriorityConcurrency;

  static const int bytesPerMb = 1024 * 1024;
  static const int defaultMaxSizeBytes = 1024 * bytesPerMb; // 1 GB
  static const int defaultMaxHighPriorityConcurrency = 6;
  static const int defaultMaxLowPriorityConcurrency = 4;

  /// Shared singleton used by default across the app.
  static final ImageCacheService instance = ImageCacheService();

  static final HttpClient _sharedHttpClient = HttpClient()
    ..connectionTimeout = const Duration(seconds: 20)
    ..autoUncompress = false;

  final ImageBytesFetcher _fetcher;
  final int _maxHighPriorityConcurrency;
  final int _maxLowPriorityConcurrency;
  int _limitBytes;
  int _currentSizeBytes = 0;
  int _cachedFileCount = 0;
  Directory? _cacheDir;
  Database? _db;
  bool _initialized = false;
  Future<void>? _initFuture;
  int _cacheEpoch = 0;
  int _tempFileSeq = 0;
  int _activeClearCount = 0;
  bool get _isClearing => _activeClearCount > 0;
  Future<void>? _mutationChain;
  bool _disposed = false;

  final Map<String, _CacheMeta> _index = {};
  final Map<String, int> _pendingAccessUpdates = {};
  Timer? _accessFlushTimer;

  static const Duration _accessFlushDelay = Duration(seconds: 2);
  static const Duration _notifyThrottleWindow = Duration(milliseconds: 150);
  DateTime? _lastNotifyAt;
  Timer? _notifyThrottleTimer;

  final Map<String, _InFlightDownload> _inFlight = {};
  final ListQueue<_InFlightDownload> _highQueue =
      ListQueue<_InFlightDownload>();
  final ListQueue<_InFlightDownload> _lowQueue = ListQueue<_InFlightDownload>();
  int _activeHighCount = 0;
  int _activeLowCount = 0;

  bool get isInitialized => _initialized;
  int get maxSizeBytes => _limitBytes;
  int get currentSizeBytes => _currentSizeBytes;
  int get cachedFileCount => _cachedFileCount;

  @visibleForTesting
  int get debugActiveHighCount => _activeHighCount;

  @visibleForTesting
  int get debugActiveLowCount => _activeLowCount;

  @visibleForTesting
  int get debugQueuedHighCount => _highQueue.length;

  @visibleForTesting
  int get debugQueuedLowCount => _lowQueue.length;

  Future<T> _runSerialized<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    final prev = _mutationChain;
    late final Future<void> next;
    Future<void> run() async {
      try {
        final result = await action();
        if (!completer.isCompleted) {
          completer.complete(result);
        }
      } catch (error, stackTrace) {
        if (!completer.isCompleted) {
          completer.completeError(error, stackTrace);
        }
      } finally {
        if (identical(_mutationChain, next)) {
          _mutationChain = null;
        }
      }
    }

    next = prev == null ? run() : prev.then((_) => run());
    _mutationChain = next;
    return completer.future;
  }

  static Future<void> _deleteFileQuietly(File file) async {
    try {
      await file.delete();
    } catch (_) {
      // Ignore missing or already-removed files.
    }
  }

  /// Initializes the persistent disk directory and SQLite LRU index.
  ///
  /// Safe to call multiple times; subsequent calls await the same setup.
  /// If platform directories are unavailable (for example in widget tests),
  /// fails softly and leaves the service in pass-through mode.
  Future<void> initialize({
    Directory? directoryOverride,
    int? maxSizeBytes,
  }) {
    if (_disposed) return Future<void>.value();
    if (maxSizeBytes != null && maxSizeBytes >= 0) {
      _limitBytes = maxSizeBytes;
    }
    if (_initialized) {
      return _evictIfNeeded();
    }
    return _initFuture ??= _doInitialize(directoryOverride: directoryOverride);
  }

  Future<void> _doInitialize({Directory? directoryOverride}) async {
    final initEpoch = _cacheEpoch;
    try {
      final baseDir = directoryOverride ?? await getTemporaryDirectory();
      if (_disposed || initEpoch != _cacheEpoch) return;
      final cacheDir = Directory('${baseDir.path}/e305_image_cache');
      await cacheDir.create(recursive: true);

      // Remove any leftover temporary files from interrupted writes.
      final leftoverTemps = <File>[];
      await for (final entity in cacheDir.list(followLinks: false)) {
        if (entity is File && entity.path.endsWith('.tmp')) {
          leftoverTemps.add(entity);
        }
      }
      if (leftoverTemps.isNotEmpty) {
        await Future.wait(leftoverTemps.map(_deleteFileQuietly));
      }
      if (_disposed || initEpoch != _cacheEpoch) return;

      final db = sqlite3.open('${cacheDir.path}/cache_index.db');
      if (_disposed || initEpoch != _cacheEpoch) {
        db.dispose();
        return;
      }
      db.execute('PRAGMA journal_mode = WAL;');
      db.execute('PRAGMA synchronous = NORMAL;');
      db.execute('PRAGMA busy_timeout = 5000;');
      db.execute('''
        CREATE TABLE IF NOT EXISTS cached_images (
          cache_key TEXT PRIMARY KEY,
          url TEXT NOT NULL,
          file_name TEXT NOT NULL,
          size_bytes INTEGER NOT NULL,
          last_accessed_ms INTEGER NOT NULL
        );
      ''');
      db.execute('''
        CREATE INDEX IF NOT EXISTS idx_cached_images_lru
          ON cached_images(last_accessed_ms ASC);
      ''');

      if (_disposed || initEpoch != _cacheEpoch) {
        db.dispose();
        return;
      }
      _cacheDir = cacheDir;
      _db = db;
      if (!kIsWeb) {
        final dbPath = '${cacheDir.path}/cache_index.db';
        try {
          final entries = await _runLoadIndexIsolate(dbPath);
          if (_disposed || initEpoch != _cacheEpoch || !identical(_db, db)) {
            return;
          }
          _applyLoadedIndexEntries(entries);
        } on UnsupportedError {
          _loadIndexFromDb();
        } on SqliteException {
          _loadIndexFromDb();
        } on FileSystemException {
          _loadIndexFromDb();
        }
      } else {
        _loadIndexFromDb();
      }
      _initialized = true;
      await _evictIfNeeded();
      if (!_disposed && initEpoch == _cacheEpoch) {
        _notifyNow();
      }
    } catch (_) {
      // Allow graceful pass-through when storage/FFI is unavailable in tests.
      if (!_disposed) {
        _initFuture = null;
      }
    }
  }

  /// Updates the maximum disk cache limit in bytes and immediately evicts
  /// least-recently-used entries if current usage exceeds the new cap.
  Future<void> setMaxSizeBytes(int maxBytes) async {
    if (_disposed) return;
    final sanitized = maxBytes < 0 ? 0 : maxBytes;
    if (_limitBytes == sanitized) return;
    _limitBytes = sanitized;
    if (_initialized) {
      await _evictIfNeeded();
    }
    _notifyNow();
  }

  /// Returns whether [url] is currently stored on disk.
  bool hasDiskEntry(String url) {
    if (_disposed || !_initialized || _isClearing) return false;
    return _index.containsKey(cacheKeyForUrl(url));
  }

  /// Promotes an already-queued or in-flight [url] from [ImageFetchPriority.low]
  /// to [ImageFetchPriority.high] so visible on-screen images jump ahead of
  /// background preloads immediately.
  void promoteToHighPriority(String url) {
    if (_disposed || url.isEmpty) return;
    final existing = _inFlight[url];
    if (existing == null || existing.priority == ImageFetchPriority.high) {
      return;
    }
    _promoteEntryToHigh(existing);
  }

  void _promoteEntryToHigh(_InFlightDownload entry) {
    entry.priority = ImageFetchPriority.high;
    entry.hasUncancellableCaller = true;
    if (entry.started) {
      if (_activeLowCount > 0) _activeLowCount--;
      _activeHighCount++;
    } else {
      _lowQueue.remove(entry);
      _highQueue.addLast(entry);
      _pumpDownloadQueue();
    }
  }

  /// Fetches image bytes for [url], serving from disk cache whenever present,
  /// deduplicating concurrent in-flight requests, scheduling network downloads
  /// by [priority] ([ImageFetchPriority.high] visible images always jump ahead
  /// of [ImageFetchPriority.low] background preloads), and persisting newly
  /// fetched images to disk under the configured LRU size limit.
  Future<Uint8List> getImageBytes(
    String url, {
    Map<String, String>? headers,
    ImageDownloadProgressCallback? onProgress,
    ImageFetchPriority priority = ImageFetchPriority.high,
  }) => _getImageBytesInternal(
    url,
    headers: headers,
    onProgress: onProgress,
    priority: priority,
  );

  Future<Uint8List> _getImageBytesInternal(
    String url, {
    Map<String, String>? headers,
    ImageDownloadProgressCallback? onProgress,
    required ImageFetchPriority priority,
    bool Function()? isCancelled,
  }) async {
    final cached = await _readFromDisk(url);
    if (cached != null) {
      return cached;
    }
    if (_disposed) {
      throw StateError('ImageCacheService disposed');
    }
    if (priority == ImageFetchPriority.low && (isCancelled?.call() ?? false)) {
      throw const _PreloadCancelledException();
    }

    final existing = _inFlight[url];
    if (existing != null) {
      if (onProgress != null) {
        existing.listeners.add(onProgress);
      }
      if (isCancelled != null) {
        existing.cancelPredicates.add(isCancelled);
      } else {
        existing.hasUncancellableCaller = true;
      }
      if (priority == ImageFetchPriority.high &&
          existing.priority == ImageFetchPriority.low) {
        _promoteEntryToHigh(existing);
      }
      return existing.completer.future;
    }

    final listeners = <ImageDownloadProgressCallback>[?onProgress];
    final completer = Completer<Uint8List>();
    final entry = _InFlightDownload(
      url: url,
      completer: completer,
      listeners: listeners,
      headers: headers,
      priority: priority,
      hasUncancellableCaller:
          priority == ImageFetchPriority.high || isCancelled == null,
      cancelPredicates: <bool Function()>[?isCancelled],
    );
    _inFlight[url] = entry;
    if (priority == ImageFetchPriority.high) {
      _highQueue.addLast(entry);
    } else {
      _lowQueue.addLast(entry);
    }
    _pumpDownloadQueue();

    return completer.future;
  }

  void _pumpDownloadQueue() {
    if (_disposed) {
      _failQueuedOnDispose();
      return;
    }

    // 1. Dispatch visible (high-priority) downloads first, reserving dedicated
    //    concurrency slots ahead of any background preloads.
    while (_highQueue.isNotEmpty &&
        _activeHighCount < _maxHighPriorityConcurrency) {
      final entry = _highQueue.removeFirst();
      if (!identical(_inFlight[entry.url], entry)) continue;
      _startDownloadEntry(entry);
    }

    // 2. While any high-priority image is actively downloading or queued,
    //    pause dispatching new low-priority preloads so on-screen images get
    //    full bandwidth immediately.
    if (_activeHighCount > 0 || _highQueue.isNotEmpty) {
      return;
    }

    // 3. No high-priority work active or queued: dispatch low-priority
    //    background preloads up to _maxLowPriorityConcurrency.
    while (_lowQueue.isNotEmpty &&
        _activeLowCount < _maxLowPriorityConcurrency) {
      final entry = _lowQueue.removeFirst();
      if (!identical(_inFlight[entry.url], entry)) continue;
      if (!entry.hasUncancellableCaller &&
          entry.cancelPredicates.isNotEmpty &&
          entry.cancelPredicates.every((pred) => pred())) {
        _inFlight.remove(entry.url);
        if (!entry.completer.isCompleted) {
          entry.completer.completeError(const _PreloadCancelledException());
        }
        continue;
      }
      _startDownloadEntry(entry);
    }
  }

  void _startDownloadEntry(_InFlightDownload entry) {
    entry.started = true;
    if (entry.priority == ImageFetchPriority.high) {
      _activeHighCount++;
    } else {
      _activeLowCount++;
    }

    unawaited(
      _downloadAndStore(
        entry.url,
        headers: entry.headers,
        listeners: entry.listeners,
      ).then(
        (bytes) {
          _finishDownloadEntry(entry);
          if (!entry.completer.isCompleted) {
            entry.completer.complete(bytes);
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          _finishDownloadEntry(entry);
          if (!entry.completer.isCompleted) {
            entry.completer.completeError(error, stackTrace);
          }
        },
      ),
    );
  }

  void _finishDownloadEntry(_InFlightDownload entry) {
    if (identical(_inFlight[entry.url], entry)) {
      _inFlight.remove(entry.url);
    }
    if (entry.priority == ImageFetchPriority.high) {
      if (_activeHighCount > 0) _activeHighCount--;
    } else {
      if (_activeLowCount > 0) _activeLowCount--;
    }
    _pumpDownloadQueue();
  }

  void _failQueuedOnDispose() {
    while (_highQueue.isNotEmpty) {
      final entry = _highQueue.removeFirst();
      if (identical(_inFlight[entry.url], entry)) {
        _inFlight.remove(entry.url);
      }
      if (!entry.completer.isCompleted) {
        entry.completer.completeError(StateError('ImageCacheService disposed'));
      }
    }
    while (_lowQueue.isNotEmpty) {
      final entry = _lowQueue.removeFirst();
      if (identical(_inFlight[entry.url], entry)) {
        _inFlight.remove(entry.url);
      }
      if (!entry.completer.isCompleted) {
        entry.completer.completeError(StateError('ImageCacheService disposed'));
      }
    }
  }

  /// Preloads [urls] into the persistent disk cache in order using a bounded
  /// worker pool at [priority] (defaults to [ImageFetchPriority.low]) so
  /// scrolling and subsequent pages render without network wait while yielding
  /// bandwidth immediately to visible on-screen images.
  ///
  /// URLs already cached on disk are counted as immediately completed without
  /// re-downloading. Stops launching new work as soon as [isCancelled] returns
  /// `true`. Individual fetch failures are swallowed so one broken post never
  /// halts the batch.
  Future<void> preloadUrls(
    Iterable<String> urls, {
    int maxConcurrency = 6,
    ImageFetchPriority priority = ImageFetchPriority.low,
    bool Function()? isCancelled,
    void Function(int completed, int total)? onProgress,
  }) async {
    final unique = <String>[];
    final seen = <String>{};
    for (final raw in urls) {
      if (raw.isNotEmpty && seen.add(raw)) {
        unique.add(raw);
      }
    }
    final total = unique.length;
    if (total == 0) {
      onProgress?.call(0, 0);
      return;
    }

    var completed = 0;
    final pending = <String>[];
    for (final url in unique) {
      if (hasDiskEntry(url)) {
        completed++;
      } else {
        pending.add(url);
      }
    }
    onProgress?.call(completed, total);
    if (pending.isEmpty || (isCancelled?.call() ?? false)) return;

    var cursor = 0;
    final workerCount = maxConcurrency < 1
        ? 1
        : (pending.length < maxConcurrency ? pending.length : maxConcurrency);

    Future<void> runWorker() async {
      while (true) {
        if (_disposed || (isCancelled?.call() ?? false)) return;
        if (cursor >= pending.length) return;
        final url = pending[cursor++];
        try {
          await _getImageBytesInternal(
            url,
            priority: priority,
            isCancelled: isCancelled,
          );
        } catch (_) {
          // Ignore individual image failures during background preloading.
        } finally {
          completed++;
          if (!_disposed && !(isCancelled?.call() ?? false)) {
            onProgress?.call(completed, total);
          }
        }
      }
    }

    await Future.wait(List.generate(workerCount, (_) => runWorker()));
  }

  Future<Uint8List?> _readFromDisk(String url) async {
    final db = _db;
    final dir = _cacheDir;
    final epoch = _cacheEpoch;
    if (_disposed || !_initialized || _isClearing || db == null || dir == null) {
      return null;
    }

    final key = cacheKeyForUrl(url);
    final meta = _index[key];
    if (meta == null) return null;

    final fileName = meta.fileName;
    final file = File('${dir.path}/$fileName');

    try {
      final bytes = await file.readAsBytes();
      if (_disposed ||
          !_initialized ||
          _isClearing ||
          !identical(_db, db) ||
          epoch != _cacheEpoch) {
        return null;
      }
      if (bytes.isEmpty) {
        await _deleteEntryIfMatches(
          key,
          fileName,
          expectedMeta: meta,
          expectedEpoch: epoch,
          expectedDb: db,
        );
        return null;
      }
      if (identical(_index[key], meta)) {
        final now = DateTime.now().millisecondsSinceEpoch;
        meta.lastAccessedMs = now;
        _pendingAccessUpdates[key] = now;
        _scheduleAccessFlush();
      }
      return bytes;
    } catch (_) {
      if (!_disposed &&
          _initialized &&
          !_isClearing &&
          identical(_db, db) &&
          epoch == _cacheEpoch &&
          identical(_index[key], meta)) {
        await _deleteEntryIfMatches(
          key,
          fileName,
          expectedMeta: meta,
          expectedEpoch: epoch,
          expectedDb: db,
        );
      }
      return null;
    }
  }

  Future<Uint8List> _downloadAndStore(
    String url, {
    Map<String, String>? headers,
    required List<ImageDownloadProgressCallback> listeners,
  }) async {
    final startEpoch = _cacheEpoch;
    final mergedHeaders = <String, String>{
      'User-Agent': E621ApiClient.userAgent,
      ...?headers,
    };

    final bytes = await _fetcher(url, mergedHeaders, (received, total) {
      for (final listener in List<ImageDownloadProgressCallback>.of(
        listeners,
      )) {
        listener(received, total);
      }
    });

    if (bytes.isEmpty) {
      throw StateError('Empty image response from $url');
    }
    await _writeToDisk(url, bytes, expectedEpoch: startEpoch);
    return bytes;
  }

  static const int maxFetchBytes = 128 * 1024 * 1024;
  static const int _maxRedirects = 5;

  static Future<Uint8List> _defaultHttpFetch(
    String url,
    Map<String, String> headers,
    ImageDownloadProgressCallback? onProgress,
  ) async {
    var currentUri = NetworkSecurity.validateEndpointUri(
      url,
      allowLocalHttp: true,
      allowRemoteHttp: false,
    );
    var hopHeaders = <String, String>{...headers};
    late HttpClientResponse response;

    for (var hop = 0; hop <= _maxRedirects; hop++) {
      final request = await _sharedHttpClient.getUrl(currentUri);
      request.followRedirects = false;
      hopHeaders.forEach((name, value) {
        request.headers.set(name, value);
      });
      final candidate = await request.close();
      final status = candidate.statusCode;
      if (status >= 300 && status < 400) {
        await candidate.drain<void>();
        if (hop >= _maxRedirects) {
          throw HttpException('Too many redirects while fetching image', uri: currentUri);
        }
        final location = candidate.headers.value(HttpHeaders.locationHeader)?.trim();
        if (location == null || location.isEmpty) {
          throw HttpException('Redirect missing Location header', uri: currentUri);
        }
        final nextRaw = currentUri.resolve(location);
        final nextUri = NetworkSecurity.validateEndpointUri(
          nextRaw.toString(),
          allowLocalHttp: currentUri.scheme.toLowerCase() == 'http',
          allowRemoteHttp: false,
        );
        if (currentUri.scheme.toLowerCase() == 'https' &&
            nextUri.scheme.toLowerCase() != 'https') {
          throw HttpException('Blocked HTTPS to HTTP downgrade redirect', uri: nextUri);
        }
        if (!NetworkSecurity.isSameOrigin(currentUri, nextUri)) {
          hopHeaders = Map<String, String>.from(hopHeaders)
            ..removeWhere((k, _) => k.toLowerCase() == 'authorization');
        }
        currentUri = nextUri;
        continue;
      }
      response = candidate;
      break;
    }

    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>();
      throw HttpException(
        'HTTP ${response.statusCode} while fetching image',
        uri: currentUri,
      );
    }

    final expectedBytes = response.contentLength;
    if (expectedBytes > maxFetchBytes) {
      await response.drain<void>();
      throw HttpException('Image exceeds 128 MB cache limit', uri: currentUri);
    }
    final builder = BytesBuilder(copy: false);
    var received = 0;

    await for (final chunk in response) {
      if (received + chunk.length > maxFetchBytes) {
        throw HttpException('Image exceeds 128 MB cache limit', uri: currentUri);
      }
      builder.add(chunk);
      received += chunk.length;
      onProgress?.call(received, expectedBytes);
    }

    return builder.takeBytes();
  }

  Future<void> _writeToDisk(
    String url,
    Uint8List bytes, {
    int? expectedEpoch,
  }) async {
    final dir = _cacheDir;
    if (_disposed ||
        !_initialized ||
        _isClearing ||
        _db == null ||
        dir == null) {
      return;
    }
    if (expectedEpoch != null && expectedEpoch != _cacheEpoch) return;
    if (_limitBytes <= 0 || bytes.length > _limitBytes) return;

    final key = cacheKeyForUrl(url);
    final fileName = '$key.img';
    final targetFile = File('${dir.path}/$fileName');
    final tempFile = File(
      '${dir.path}/$key.${DateTime.now().microsecondsSinceEpoch}.${_tempFileSeq++}.tmp',
    );

    try {
      await tempFile.writeAsBytes(bytes, flush: false);
    } catch (_) {
      await _deleteFileQuietly(tempFile);
      return;
    }

    await _runSerialized(() async {
      final db = _db;
      final currentDir = _cacheDir;
      if (_disposed ||
          !_initialized ||
          _isClearing ||
          db == null ||
          currentDir == null ||
          !identical(currentDir, dir) ||
          (expectedEpoch != null && expectedEpoch != _cacheEpoch) ||
          _limitBytes <= 0 ||
          bytes.length > _limitBytes) {
        await _deleteFileQuietly(tempFile);
        return;
      }

      var renamed = false;
      try {
        await tempFile.rename(targetFile.path);
        renamed = true;

        final now = DateTime.now().millisecondsSinceEpoch;
        db.execute(
          '''
          INSERT INTO cached_images(cache_key, url, file_name, size_bytes, last_accessed_ms)
          VALUES (?, ?, ?, ?, ?)
          ON CONFLICT(cache_key) DO UPDATE SET
            url = excluded.url,
            file_name = excluded.file_name,
            size_bytes = excluded.size_bytes,
            last_accessed_ms = excluded.last_accessed_ms
          ''',
          [key, url, fileName, bytes.length, now],
        );
        _putInIndex(
          key,
          _CacheMeta(
            fileName: fileName,
            sizeBytes: bytes.length,
            lastAccessedMs: now,
          ),
        );
        _pendingAccessUpdates.remove(key);
        await _evictIfNeededLocked();
        _scheduleNotify();
      } catch (_) {
        await _deleteFileQuietly(tempFile);
        if (renamed) {
          await _deleteFileQuietly(targetFile);
          if (identical(_db, db)) {
            try {
              db.execute('DELETE FROM cached_images WHERE cache_key = ?', [key]);
            } catch (_) {}
          }
          _removeFromIndex(key);
        }
      }
    });
  }

  Future<void> _deleteEntryIfMatches(
    String key,
    String fileName, {
    required _CacheMeta expectedMeta,
    required int expectedEpoch,
    required Database expectedDb,
  }) {
    return _runSerialized(() async {
      if (_disposed ||
          !_initialized ||
          _isClearing ||
          !identical(_db, expectedDb) ||
          expectedEpoch != _cacheEpoch ||
          !identical(_index[key], expectedMeta)) {
        return;
      }
      await _deleteEntryLocked(key, fileName);
    });
  }

  Future<void> _deleteEntryLocked(String key, String fileName) async {
    final db = _db;
    final dir = _cacheDir;
    if (db != null && !_disposed && _initialized && !_isClearing) {
      db.execute('DELETE FROM cached_images WHERE cache_key = ?', [key]);
      _removeFromIndex(key);
      _scheduleNotify();
    }
    if (dir != null) {
      await _deleteFileQuietly(File('${dir.path}/$fileName'));
    }
  }

  Future<void> _evictIfNeeded() {
    return _runSerialized(_evictIfNeededLocked);
  }

  Future<void> _evictIfNeededLocked() async {
    final db = _db;
    final dir = _cacheDir;
    if (_disposed || !_initialized || _isClearing || db == null || dir == null) {
      return;
    }
    if (_currentSizeBytes <= _limitBytes) return;

    _flushAccessUpdatesSync();
    while (_currentSizeBytes > _limitBytes &&
        !_disposed &&
        _initialized &&
        !_isClearing &&
        identical(_db, db)) {
      final victims = db.select(
        '''
        SELECT cache_key, file_name, size_bytes
        FROM cached_images
        ORDER BY last_accessed_ms ASC
        LIMIT 128
        ''',
      );
      if (victims.isEmpty) {
        _index.clear();
        _pendingAccessUpdates.clear();
        _currentSizeBytes = 0;
        _cachedFileCount = 0;
        break;
      }

      var freed = 0;
      final keysToDelete = <String>[];
      final filesToDelete = <File>[];
      for (final row in victims) {
        if (_currentSizeBytes - freed <= _limitBytes) break;
        final key = row['cache_key'] as String;
        final fileName = row['file_name'] as String;
        final size = (row['size_bytes'] as num).toInt();
        keysToDelete.add(key);
        filesToDelete.add(File('${dir.path}/$fileName'));
        freed += size;
      }

      if (keysToDelete.isEmpty) break;
      final placeholders = List.filled(keysToDelete.length, '?').join(',');
      db.execute(
        'DELETE FROM cached_images WHERE cache_key IN ($placeholders)',
        keysToDelete,
      );
      for (final key in keysToDelete) {
        _removeFromIndex(key);
      }

      const deleteBatchSize = 16;
      for (var i = 0; i < filesToDelete.length; i += deleteBatchSize) {
        final batch = filesToDelete.sublist(
          i,
          (i + deleteBatchSize).clamp(0, filesToDelete.length),
        );
        await Future.wait(batch.map(_deleteFileQuietly));
      }
    }
  }

  /// Removes every cached image from disk and resets cache statistics.
  Future<void> clearCache() async {
    if (_disposed) return;
    if (!_initialized && _initFuture != null) {
      await _initFuture;
    }
    if (_disposed) return;

    _cacheEpoch++;
    _activeClearCount++;
    try {
      await _runSerialized(() async {
        if (_disposed) return;
        _accessFlushTimer?.cancel();
        _accessFlushTimer = null;
        _pendingAccessUpdates.clear();

        final db = _db;
        final dir = _cacheDir;
        if (db != null) {
          db.execute('DELETE FROM cached_images');
        }
        _index.clear();
        _currentSizeBytes = 0;
        _cachedFileCount = 0;
        _notifyNow();

        if (dir != null) {
          try {
            final toDelete = <File>[];
            await for (final entity in dir.list(followLinks: false)) {
              if (entity is File &&
                  (entity.path.endsWith('.img') ||
                      entity.path.endsWith('.tmp'))) {
                toDelete.add(entity);
              }
            }
            const batchSize = 32;
            for (var i = 0; i < toDelete.length; i += batchSize) {
              final batch = toDelete.sublist(
                i,
                (i + batchSize).clamp(0, toDelete.length),
              );
              await Future.wait(batch.map(_deleteFileQuietly));
            }
          } on FileSystemException {
            // Directory may not exist yet or was removed externally.
          }
        }
      });
    } finally {
      _activeClearCount--;
    }
  }

  void _applyLoadedIndexEntries(
    List<
      ({String cacheKey, String fileName, int sizeBytes, int lastAccessedMs})
    >
    entries,
  ) {
    _index.clear();
    var totalBytes = 0;
    for (final entry in entries) {
      _index[entry.cacheKey] = _CacheMeta(
        fileName: entry.fileName,
        sizeBytes: entry.sizeBytes,
        lastAccessedMs: entry.lastAccessedMs,
      );
      totalBytes += entry.sizeBytes;
    }
    _currentSizeBytes = totalBytes;
    _cachedFileCount = _index.length;
  }

  static Future<
    List<
      ({String cacheKey, String fileName, int sizeBytes, int lastAccessedMs})
    >
  >
  _runLoadIndexIsolate(String dbPath) {
    return Isolate.run(() => _loadIndexEntriesFromFile(dbPath));
  }

  static List<
    ({String cacheKey, String fileName, int sizeBytes, int lastAccessedMs})
  >
  _loadIndexEntriesFromFile(String dbPath) {
    final db = sqlite3.open(dbPath, mode: OpenMode.readOnly);
    try {
      db.execute('PRAGMA busy_timeout = 5000;');
      final rows = db.select(
        'SELECT cache_key, file_name, size_bytes, last_accessed_ms FROM cached_images',
      );
      return [
        for (final row in rows)
          (
            cacheKey: row['cache_key'] as String,
            fileName: row['file_name'] as String,
            sizeBytes: (row['size_bytes'] as num).toInt(),
            lastAccessedMs: (row['last_accessed_ms'] as num).toInt(),
          ),
      ];
    } finally {
      db.dispose();
    }
  }

  void _loadIndexFromDb() {
    final db = _db;
    if (db == null) return;
    _index.clear();
    var totalBytes = 0;
    final rows = db.select(
      'SELECT cache_key, file_name, size_bytes, last_accessed_ms FROM cached_images',
    );
    for (final row in rows) {
      final key = row['cache_key'] as String;
      final fileName = row['file_name'] as String;
      final sizeBytes = (row['size_bytes'] as num).toInt();
      final lastAccessedMs = (row['last_accessed_ms'] as num).toInt();
      _index[key] = _CacheMeta(
        fileName: fileName,
        sizeBytes: sizeBytes,
        lastAccessedMs: lastAccessedMs,
      );
      totalBytes += sizeBytes;
    }
    _currentSizeBytes = totalBytes;
    _cachedFileCount = _index.length;
  }

  void _putInIndex(String key, _CacheMeta meta) {
    final existing = _index[key];
    if (existing != null) {
      _currentSizeBytes -= existing.sizeBytes;
    } else {
      _cachedFileCount++;
    }
    _index[key] = meta;
    _currentSizeBytes += meta.sizeBytes;
    if (_currentSizeBytes < 0) _currentSizeBytes = 0;
  }

  void _removeFromIndex(String key) {
    _pendingAccessUpdates.remove(key);
    final removed = _index.remove(key);
    if (removed != null) {
      _currentSizeBytes -= removed.sizeBytes;
      if (_currentSizeBytes < 0) _currentSizeBytes = 0;
      _cachedFileCount = _index.length;
    }
  }

  void _scheduleAccessFlush() {
    if (_accessFlushTimer != null) return;
    _accessFlushTimer = Zone.root.createTimer(_accessFlushDelay, () {
      unawaited(_flushAccessUpdatesAsync());
    });
  }

  @visibleForTesting
  Future<void> flushAccessUpdatesForTesting() => _flushAccessUpdatesAsync();

  Future<void> _flushAccessUpdatesAsync() {
    _accessFlushTimer?.cancel();
    _accessFlushTimer = null;
    return _runSerialized(() async {
      final db = _db;
      final dir = _cacheDir;
      if (_disposed ||
          !_initialized ||
          _isClearing ||
          db == null ||
          _pendingAccessUpdates.isEmpty) {
        return;
      }
      if (kIsWeb || dir == null) {
        _flushAccessUpdatesSync();
        return;
      }

      final entries = Map<String, int>.of(_pendingAccessUpdates);
      _pendingAccessUpdates.clear();
      final dbPath = '${dir.path}/cache_index.db';

      try {
        await _runFlushAccessUpdatesIsolate(dbPath, entries);
      } on UnsupportedError {
        if (!_disposed && identical(_db, db)) {
          _writeAccessUpdatesToDb(db, entries);
        }
      } on SqliteException {
        if (!_disposed && identical(_db, db)) {
          _writeAccessUpdatesToDb(db, entries);
        }
      } on FileSystemException {
        if (!_disposed && identical(_db, db)) {
          _writeAccessUpdatesToDb(db, entries);
        }
      }
    });
  }

  static Future<void> _runFlushAccessUpdatesIsolate(
    String dbPath,
    Map<String, int> entries,
  ) {
    return Isolate.run(() => _flushAccessUpdatesToFile(dbPath, entries));
  }

  static void _flushAccessUpdatesToFile(
    String dbPath,
    Map<String, int> entries,
  ) {
    final db = sqlite3.open(dbPath);
    try {
      db.execute('PRAGMA busy_timeout = 5000;');
      _writeAccessUpdatesToDb(db, entries);
    } finally {
      db.dispose();
    }
  }

  void _flushAccessUpdatesSync() {
    _accessFlushTimer?.cancel();
    _accessFlushTimer = null;
    final db = _db;
    if (_disposed ||
        !_initialized ||
        db == null ||
        _pendingAccessUpdates.isEmpty) {
      return;
    }

    final entries = Map<String, int>.of(_pendingAccessUpdates);
    _pendingAccessUpdates.clear();
    _writeAccessUpdatesToDb(db, entries);
  }

  static void _writeAccessUpdatesToDb(Database db, Map<String, int> entries) {
    var beganTx = false;
    try {
      final stmt = db.prepare(
        'UPDATE cached_images SET last_accessed_ms = ? WHERE cache_key = ?',
      );
      try {
        db.execute('BEGIN TRANSACTION');
        beganTx = true;
        for (final entry in entries.entries) {
          stmt.execute([entry.value, entry.key]);
        }
        db.execute('COMMIT');
        beganTx = false;
      } finally {
        stmt.dispose();
      }
    } catch (_) {
      if (beganTx) {
        try {
          db.execute('ROLLBACK');
        } catch (_) {}
      }
    }
  }

  void _notifyNow() {
    _notifyThrottleTimer?.cancel();
    _notifyThrottleTimer = null;
    if (_disposed) return;
    _lastNotifyAt = DateTime.now();
    notifyListeners();
  }

  void _scheduleNotify() {
    if (_disposed || !hasListeners) return;
    final now = DateTime.now();
    final last = _lastNotifyAt;
    if (last == null || now.difference(last) >= _notifyThrottleWindow) {
      _notifyNow();
      return;
    }
    if (_notifyThrottleTimer != null) return;
    final remaining = _notifyThrottleWindow - now.difference(last);
    _notifyThrottleTimer = Timer(remaining, () {
      _notifyThrottleTimer = null;
      if (!_disposed && hasListeners) {
        _lastNotifyAt = DateTime.now();
        notifyListeners();
      }
    });
  }

  /// Closes the underlying SQLite database (mainly for isolated tests).
  void close() {
    _cacheEpoch++;
    _notifyThrottleTimer?.cancel();
    _notifyThrottleTimer = null;
    _flushAccessUpdatesSync();
    _accessFlushTimer?.cancel();
    _accessFlushTimer = null;
    _db?.dispose();
    _db = null;
    _index.clear();
    _pendingAccessUpdates.clear();
    _currentSizeBytes = 0;
    _cachedFileCount = 0;
    _initialized = false;
    _initFuture = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _failQueuedOnDispose();
    close();
    super.dispose();
  }

  /// Deterministic 128-bit hex hash key for [url] using fast JS-safe 32-bit
  /// FNV-1a passes (no `BigInt` or external crypto dependency).
  static String cacheKeyForUrl(String url) {
    final bytes = utf8.encode(url);
    final len = bytes.length;
    var h1 = 0x811c9dc5;
    var h2 = 0x84222325;
    var h3 = 0xcbf29ce4;
    var h4 = 0x1a2b3c4d;

    for (var i = 0; i < len; i++) {
      final fwd = bytes[i];
      final rev = bytes[len - 1 - i];
      h1 = _fnv1a32Step(h1, fwd);
      h2 = _fnv1a32Step(h2, rev);
      h3 = _fnv1a32Step(h3, fwd ^ (i & 0xff));
      h4 = _fnv1a32Step(h4, rev ^ ((len - i) & 0xff));
    }

    return '${h1.toRadixString(16).padLeft(8, '0')}'
        '${h2.toRadixString(16).padLeft(8, '0')}'
        '${h3.toRadixString(16).padLeft(8, '0')}'
        '${h4.toRadixString(16).padLeft(8, '0')}';
  }

  /// Single 32-bit FNV-1a round (`(h ^ b) * 0x01000193 mod 2^32`) written so
  /// all intermediate values stay well below 2^53 on JavaScript/web.
  static int _fnv1a32Step(int hash, int byte) {
    final x = (hash ^ byte) & 0xffffffff;
    return (((x & 0xff) << 24) + (x * 0x0193)) & 0xffffffff;
  }

  /// Human-readable byte size string (e.g. `0 MB`, `128.4 MB`, `1.5 GB`).
  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 MB';
    const kb = 1024.0;
    const mb = kb * 1024.0;
    const gb = mb * 1024.0;
    if (bytes >= gb) {
      final value = bytes / gb;
      return '${value >= 10 ? value.toStringAsFixed(1) : value.toStringAsFixed(2)} GB';
    }
    if (bytes >= mb) {
      return '${(bytes / mb).toStringAsFixed(1)} MB';
    }
    return '${(bytes / kb).toStringAsFixed(0)} KB';
  }

  /// Human-readable cache limit label from megabytes (e.g. `512 MB`, `1 GB`, `5 GB`).
  static String formatLimitMb(int megabytes) {
    if (megabytes >= 1024 && megabytes % 1024 == 0) {
      return '${megabytes ~/ 1024} GB';
    }
    if (megabytes >= 1024) {
      return '${(megabytes / 1024).toStringAsFixed(1)} GB';
    }
    return '$megabytes MB';
  }
}

class _PreloadCancelledException implements Exception {
  const _PreloadCancelledException();
}

class _InFlightDownload {
  _InFlightDownload({
    required this.url,
    required this.completer,
    required this.listeners,
    required this.headers,
    required this.priority,
    required this.hasUncancellableCaller,
    required this.cancelPredicates,
  });

  final String url;
  final Completer<Uint8List> completer;
  final List<ImageDownloadProgressCallback> listeners;
  final Map<String, String>? headers;
  ImageFetchPriority priority;
  bool hasUncancellableCaller;
  final List<bool Function()> cancelPredicates;
  bool started = false;
}

class _CacheMeta {
  _CacheMeta({
    required this.fileName,
    required this.sizeBytes,
    required this.lastAccessedMs,
  });

  final String fileName;
  final int sizeBytes;
  int lastAccessedMs;
}
