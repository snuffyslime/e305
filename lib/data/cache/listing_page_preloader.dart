import 'dart:async';
import 'dart:collection';

import 'package:dio/dio.dart';

import '../network/network_status_service.dart';
import '../settings/app_settings.dart';
import 'image_cache_service.dart';

/// Result returned by a single prefetched page loader callback.
class PrefetchedPageResult<T> {
  const PrefetchedPageResult({
    required this.data,
    required this.hasNextPage,
    this.imageUrls = const <String>[],
    this.viewerImageUrls = const <String>[],
  });

  final T data;
  final bool hasNextPage;
  final List<String> imageUrls;
  final List<String> viewerImageUrls;
}

/// Reusable page-and-image preloader shared across all paginated menus
/// (`Pools`, `PoolDetail`, `Popular Archive`, `Sets`, `Artists`, `Tags`,
/// `Wiki`, `Comments`, `Blips`, `Users`, `DMails`, `Forums`, `Notes`, `Bans`,
/// `Post Events`, etc.) honoring the user's Wi-Fi / Mobile Data preloading
/// settings from [SettingsRepository].
class ListingPagePreloader<T> {
  ListingPagePreloader({
    this.settingsRepository,
    NetworkStatusService? networkStatusService,
    ImageCacheService? imageCacheService,
    this.prefetchPageCount = defaultPrefetchPageCount,
    this.maxCachedPages = 12,
    bool? enabled,
  }) : _networkStatus =
           networkStatusService ??
           globalNetworkStatusService ??
           NetworkStatusService.instance,
       _imageCache = imageCacheService ?? ImageCacheService.instance,
       _enabledOverride = enabled;

  /// Matches `PostSearchController.defaultPrefetchPageCount` (3 pages ahead).
  static const int defaultPrefetchPageCount = 3;

  /// App-wide configuration set once at startup in `main.dart` so every
  /// paginated listing screen automatically obeys the user's Wi-Fi / Mobile
  /// Data preloading preferences from Settings without threading extra props
  /// through dozens of constructors.
  static SettingsRepository? globalSettingsRepository;
  static NetworkStatusService? globalNetworkStatusService;
  static bool globalEnabled = false;

  static void configure({
    required SettingsRepository settingsRepository,
    NetworkStatusService? networkStatusService,
    required bool enabled,
  }) {
    globalSettingsRepository = settingsRepository;
    globalNetworkStatusService = networkStatusService;
    globalEnabled = enabled;
  }

  final SettingsRepository? settingsRepository;
  final NetworkStatusService _networkStatus;
  final ImageCacheService _imageCache;
  final int prefetchPageCount;
  final int maxCachedPages;
  final bool? _enabledOverride;

  final LinkedHashMap<int, PrefetchedPageResult<T>> _cache =
      LinkedHashMap<int, PrefetchedPageResult<T>>();
  String _scopeKey = '';
  CancelToken? _cancelToken;
  int _generation = 0;
  bool _disposed = false;

  SettingsRepository? get _effectiveSettingsRepository =>
      settingsRepository ?? globalSettingsRepository;

  bool get isEnabled => _enabledOverride ?? globalEnabled;

  /// Active grid thumbnail resolution under the current network transport.
  ImageResolution get effectiveGridResolution {
    final settings = _effectiveSettingsRepository?.settings;
    if (settings == null) return ImageResolution.preview;
    return settings.effectiveGridResolution(
      isMobileData: _networkStatus.isMobileData,
    );
  }

  /// Active viewer image resolution under the current network transport.
  ImageResolution get effectiveViewerResolution {
    final settings = _effectiveSettingsRepository?.settings;
    if (settings == null) return ImageResolution.sample;
    return settings.effectiveViewerResolution(
      isMobileData: _networkStatus.isMobileData,
    );
  }

  /// Whether background preloading is allowed right now under the user's
  /// Wi-Fi / Mobile Data settings.
  bool get shouldPreloadNow {
    if (!isEnabled || _disposed || _networkStatus.isOffline) return false;
    final settings = _effectiveSettingsRepository?.settings;
    if (settings == null) {
      return !_networkStatus.isMobileData;
    }
    return settings.shouldPreloadImages(
      isMobileData: _networkStatus.isMobileData,
    );
  }

  bool get shouldPreloadViewerNow {
    if (!shouldPreloadNow) return false;
    final settings = _effectiveSettingsRepository?.settings;
    if (settings == null) return false;
    return settings.shouldPreloadViewerImages(
      isMobileData: _networkStatus.isMobileData,
    );
  }

  /// Ensures cache belongs to [scopeKey] (e.g. account + query + sort + filter).
  /// When the scope changes, clears stale cached pages and cancels prefetch.
  void ensureScope(String scopeKey) {
    if (_scopeKey == scopeKey) return;
    _scopeKey = scopeKey;
    clear();
  }

  /// Returns a cached page result if available for [scopeKey], refreshing LRU.
  PrefetchedPageResult<T>? getCached(int page, {required String scopeKey}) {
    if (_scopeKey != scopeKey) return null;
    final hit = _cache.remove(page);
    if (hit != null) {
      _cache[page] = hit;
    }
    return hit;
  }

  /// Stores [result] for [page] under [scopeKey], evicting oldest entries past
  /// [maxCachedPages].
  void put(
    int page,
    PrefetchedPageResult<T> result, {
    required String scopeKey,
  }) {
    if (_scopeKey != scopeKey) {
      _scopeKey = scopeKey;
      _cache.clear();
    }
    _cache.remove(page);
    _cache[page] = result;
    while (_cache.length > maxCachedPages) {
      _cache.remove(_cache.keys.first);
    }
  }

  /// Cancels in-flight background prefetching without wiping already-cached
  /// pages (e.g. while a user-initiated page fetch is in progress).
  void cancelPrefetch() {
    _generation++;
    _cancelToken?.cancel('Superseded');
    _cancelToken = null;
  }

  /// Clears all cached pages and cancels any in-flight prefetch.
  void clear() {
    cancelPrefetch();
    _cache.clear();
  }

  /// Schedules background preloading of [currentImageUrls] (and optional
  /// [currentViewerImageUrls]) plus up to [prefetchPageCount] upcoming pages
  /// (`currentPage + 1 .. currentPage + prefetchPageCount`).
  void schedulePrefetch({
    required int currentPage,
    required String scopeKey,
    required bool hasNextPage,
    required Future<PrefetchedPageResult<T>?> Function(
      int targetPage,
      CancelToken cancelToken,
    )
    fetchPage,
    List<String> currentImageUrls = const <String>[],
    List<String> currentViewerImageUrls = const <String>[],
    int maxPage = 750,
  }) {
    if (!shouldPreloadNow || prefetchPageCount <= 0) return;
    ensureScope(scopeKey);
    cancelPrefetch();

    final generation = ++_generation;
    final token = CancelToken();
    _cancelToken = token;

    unawaited(
      _runPrefetch(
        currentPage: currentPage,
        scopeKey: scopeKey,
        hasNextPage: hasNextPage,
        fetchPage: fetchPage,
        currentImageUrls: currentImageUrls,
        currentViewerImageUrls: currentViewerImageUrls,
        maxPage: maxPage,
        generation: generation,
        cancelToken: token,
      ),
    );
  }

  Future<void> _runPrefetch({
    required int currentPage,
    required String scopeKey,
    required bool hasNextPage,
    required Future<PrefetchedPageResult<T>?> Function(
      int targetPage,
      CancelToken cancelToken,
    )
    fetchPage,
    required List<String> currentImageUrls,
    required List<String> currentViewerImageUrls,
    required int maxPage,
    required int generation,
    required CancelToken cancelToken,
  }) async {
    bool isCancelled() =>
        _disposed ||
        generation != _generation ||
        _scopeKey != scopeKey ||
        cancelToken.isCancelled ||
        !shouldPreloadNow;

    // 1. Kick off next-page metadata prefetch immediately in parallel with
    //    current-page image warming so fast page flips hit the cache right away.
    final nextPagesFuture = hasNextPage
        ? _prefetchUpcomingPages(
            startPage: currentPage,
            scopeKey: scopeKey,
            fetchPage: fetchPage,
            maxPage: maxPage,
            cancelToken: cancelToken,
            isCancelled: isCancelled,
          )
        : Future<List<PrefetchedPageResult<T>>>.value(
            <PrefetchedPageResult<T>>[],
          );

    if (currentImageUrls.isNotEmpty) {
      await _imageCache.preloadUrls(
        currentImageUrls,
        priority: ImageFetchPriority.low,
        isCancelled: isCancelled,
      );
      if (isCancelled()) return;
    }

    if (shouldPreloadViewerNow && currentViewerImageUrls.isNotEmpty) {
      await _imageCache.preloadUrls(
        currentViewerImageUrls,
        maxConcurrency: 4,
        priority: ImageFetchPriority.low,
        isCancelled: () => isCancelled() || !shouldPreloadViewerNow,
      );
      if (isCancelled()) return;
    }

    final prefetched = await nextPagesFuture;
    if (isCancelled() || prefetched.isEmpty) return;

    for (final page in prefetched) {
      if (isCancelled()) return;
      if (page.imageUrls.isNotEmpty) {
        await _imageCache.preloadUrls(
          page.imageUrls,
          priority: ImageFetchPriority.low,
          isCancelled: isCancelled,
        );
        if (isCancelled()) return;
      }
      if (shouldPreloadViewerNow && page.viewerImageUrls.isNotEmpty) {
        await _imageCache.preloadUrls(
          page.viewerImageUrls,
          maxConcurrency: 4,
          priority: ImageFetchPriority.low,
          isCancelled: () => isCancelled() || !shouldPreloadViewerNow,
        );
      }
    }
  }

  Future<List<PrefetchedPageResult<T>>> _prefetchUpcomingPages({
    required int startPage,
    required String scopeKey,
    required Future<PrefetchedPageResult<T>?> Function(
      int targetPage,
      CancelToken cancelToken,
    )
    fetchPage,
    required int maxPage,
    required CancelToken cancelToken,
    required bool Function() isCancelled,
  }) async {
    final results = <PrefetchedPageResult<T>>[];
    for (var offset = 1; offset <= prefetchPageCount; offset++) {
      if (isCancelled()) break;
      final targetPage = startPage + offset;
      if (targetPage > maxPage) break;

      final existing = getCached(targetPage, scopeKey: scopeKey);
      if (existing != null) {
        results.add(existing);
        if (!existing.hasNextPage) break;
        continue;
      }

      PrefetchedPageResult<T>? fetched;
      try {
        fetched = await fetchPage(targetPage, cancelToken);
      } catch (_) {
        // Background lookahead errors must never disrupt foreground UI.
        break;
      }
      if (isCancelled() || fetched == null) break;

      put(targetPage, fetched, scopeKey: scopeKey);
      results.add(fetched);
      if (!fetched.hasNextPage) break;
    }
    return results;
  }

  void dispose() {
    _disposed = true;
    clear();
  }
}
