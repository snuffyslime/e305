import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/cache/image_cache_service.dart';
import '../../data/feed/feed_engine.dart';
import '../../data/feed/feed_models.dart';
import '../../data/feed/user_signal_store.dart';
import '../../data/followed_tags/followed_tag.dart';
import '../../data/followed_tags/followed_tags_repository.dart';
import '../../data/history/view_history_repository.dart';
import '../../data/posts/post_detail.dart';
import '../../data/posts/post_summary.dart';
import '../../data/posts/search_filters.dart';
import '../../data/posts/search_fork_sessions.dart';
import '../../data/settings/app_settings.dart';
import '../tags/tag_autocomplete.dart';

/// Active feed section selected in the navigation drawer.
enum SearchSection {
  search,
  feed,
  hot,
  favorites,
  followedTags,
  history,
  pending,
  modqueue,
}

/// Manages search state, invisible filters, tag autocomplete, followed tags
/// browsing, personalized Feed retrieval, and paged navigation.
class PostSearchController extends ChangeNotifier {
  PostSearchController({
    required this._accountRepository,
    required this._apiClient,
    this.followedTagsRepository,
    this.viewHistoryRepository,
    this.feedEngine,
    this.userSignalStore,
    TagAutocompleteService? tagAutocompleteService,
    ImageCacheService? imageCacheService,
    ImageResolution Function()? resolveGridResolution,
    ImageResolution Function()? resolveViewerResolution,
    bool Function()? shouldPreload,
    bool Function()? shouldPreloadViewerImages,
    bool Function()? shouldUseLowDataThumbnailMode,
    this.warmMemoryCache,
    this.prefetchPageCount = 0,
    bool infiniteViewMode = false,
    int pageSize = AppSettings.defaultPostsPerPage,
    this.autocompleteDebounce = const Duration(milliseconds: 300),
  }) : _isInfiniteViewMode = infiniteViewMode,
       _pageSize = pageSize.clamp(
         AppSettings.minPostsPerPage,
         AppSettings.maxPostsPerPage,
       ),
       _autocompleteService =
           tagAutocompleteService ??
           TagAutocompleteService(apiClient: _apiClient),
       _imageCacheService = imageCacheService ?? ImageCacheService.instance,
       _resolveGridResolution =
           resolveGridResolution ?? (() => ImageResolution.preview),
       _resolveViewerResolution =
           resolveViewerResolution ?? (() => ImageResolution.sample),
       _shouldPreload = shouldPreload ?? (() => false),
       _shouldPreloadViewerImages = shouldPreloadViewerImages ?? (() => false),
       _shouldUseLowDataThumbnailMode =
           shouldUseLowDataThumbnailMode ?? (() => false) {
    _lastAccountSnapshot = _snapshotFor(_accountRepository.activeAccount);
    _accountRepository.addListener(_onAccountRepositoryChanged);
  }

  static const int maxNumericPage = SearchForkBranchSnapshot.maxNumericPage;
  static const int defaultPrefetchPageCount = 3;
  static const int maxCachedPages = 12;
  static const int _maxChainedInfiniteFetches = 2;
  static const int _maxTrackedPreloadedUrls = 2000;

  /// Number of top-to-bottom grid images preloaded & decoded per wave on the
  /// active page so visible top images always finish before lower ones start.
  static const int preloadWaveSize = 12;

  final AccountRepository _accountRepository;
  final E621ApiClient _apiClient;
  final FollowedTagsRepository? followedTagsRepository;
  final ViewHistoryRepository? viewHistoryRepository;
  final FeedEngine? feedEngine;
  final UserSignalStore? userSignalStore;
  final TagAutocompleteService _autocompleteService;
  final ImageCacheService _imageCacheService;
  final ImageResolution Function() _resolveGridResolution;
  final ImageResolution Function() _resolveViewerResolution;
  final bool Function() _shouldPreload;
  final bool Function() _shouldPreloadViewerImages;
  final bool Function() _shouldUseLowDataThumbnailMode;
  int? _activeRandomSeed;
  final Future<void> Function(List<String> urls, bool Function() isCancelled)?
  warmMemoryCache;
  final int prefetchPageCount;
  final Duration autocompleteDebounce;

  final List<PostSummary> _posts = [];
  final Map<int, List<PostSummary>> _pageCache = {};
  final Map<int, String> _pageRequestParams = {};
  final Map<SearchSection, _SectionFeedState> _sectionStates = {};
  final Set<int> _feedSeenPostIds = <int>{};
  final Map<int, List<String>> _feedReasonTagsByPostId = {};
  bool _feedHasMore = true;
  bool _feedIsColdStart = false;
  List<FeedTopTag> _feedActiveTasteTags = const [];

  /// Dedicated notifier for tag autocomplete suggestions so typing and
  /// receiving suggestions never rebuild the post grid.
  final ValueNotifier<List<TagSuggestion>> suggestionsNotifier =
      ValueNotifier<List<TagSuggestion>>(const []);

  SearchSection _section = SearchSection.search;
  SearchFilters _filters = const SearchFilters();
  String _rawQuery = '';
  bool _isInfiniteViewMode;
  int _pageSize;
  int _currentPage = 1;
  bool _isLoading = false;
  bool _isLoadingMore = false;
  bool _infiniteHasMore = true;
  int _infiniteLoadedPage = 1;
  final Set<int> _infiniteSeenPostIds = <int>{};
  int? _infiniteKeysetLowestId;
  int _infiniteStreamGeneration = 0;
  int _lastTrackedVisibleIndex = 0;
  final Set<String> _infinitePreloadedUrls = <String>{};
  CancelToken? _loadMoreCancelToken;
  Future<List<PostSummary>>? _inFlightLoadMoreFuture;
  bool _isSilentInitialSectionLoad = false;
  bool _isSearchFork = false;
  String? _errorMessage;
  String? _warningMessage;

  _SearchAccountIdentity? _lastAccountSnapshot;
  _ForkPostRequests? _forkPostRequests;
  CancelToken? _feedCancelToken;
  CancelToken? _preloadCancelToken;
  CancelToken? _autocompleteCancelToken;
  Timer? _debounceTimer;
  int _autocompleteGeneration = 0;
  int _preloadGeneration = 0;
  bool _disposed = false;

  List<PostSummary> get posts => List.unmodifiable(_posts);
  int get postCount => _posts.length;

  bool get canForkSearch =>
      _section == SearchSection.search &&
      !_isLoading &&
      _errorMessage == null &&
      _posts.isNotEmpty;

  /// Starts an independent browsing branch from the current search results.
  /// The branch retains only its own visited pages and makes no search signals.
  PostSearchController forkSearch() {
    assert(canForkSearch);
    final fork = _newSearchFork()
      .._rawQuery = _rawQuery
      .._filters = _filters
      .._activeRandomSeed = _activeRandomSeed
      .._currentPage = _currentPage
      .._posts.addAll(_posts);
    if (_isInfiniteViewMode) {
      fork._seedInfiniteStateFromPosts(
        _posts,
        page: _infiniteLoadedPage,
        hasMoreOverride: _infiniteHasMore,
      );
      fork._infiniteKeysetLowestId = _infiniteKeysetLowestId;
      for (final entry in _pageCache.entries) {
        fork._cachePage(
          entry.key,
          List<PostSummary>.of(entry.value),
          _pageRequestParams[entry.key] ?? '${entry.key}',
        );
      }
    } else {
      fork._cachePage(
        _currentPage,
        List<PostSummary>.of(_posts),
        _pageRequestParams[_currentPage] ?? '$_currentPage',
      );
    }
    return fork;
  }

  PostSearchController _newSearchFork() =>
      PostSearchController(
          accountRepository: _accountRepository,
          apiClient: _apiClient,
          shouldUseLowDataThumbnailMode: _shouldUseLowDataThumbnailMode,
          infiniteViewMode: _isInfiniteViewMode,
          pageSize: _pageSize,
        )
        .._isSearchFork = true
        .._forkPostRequests = _forkPostRequests ??= _ForkPostRequests(
          _apiClient,
        );

  /// Starts with the saved query but lets the active account load fresh posts.
  PostSearchController prepareSavedSearchFork(
    SearchForkBranchSnapshot snapshot,
  ) => _newSearchFork()
    .._rawQuery = snapshot.query
    .._filters = snapshot.filters
    .._activeRandomSeed = snapshot.randomSeed;

  Future<void> loadSavedForkPage(SearchForkBranchSnapshot snapshot) async {
    assert(_isSearchFork);
    final load = _fetchFirstPage(
      targetPage: snapshot.page,
      pageParam: snapshot.pageParam,
    );
    final request = _feedCancelToken;
    await load;
    if (snapshot.pageParam != '1' &&
        request != null &&
        identical(request, _feedCancelToken) &&
        !request.isCancelled &&
        !_disposed &&
        _errorMessage == null &&
        _posts.isEmpty) {
      await _fetchFirstPage();
    }
  }

  SearchForkBranchSnapshot snapshotSearchFork({int? anchorPostId}) {
    assert(_isSearchFork);
    var page = _errorMessage == null ? _currentPage : 1;
    final anchor = _errorMessage == null ? anchorPostId : null;
    if (_isInfiniteViewMode && anchor != null) {
      for (final entry in _pageCache.entries) {
        if (entry.value.any((post) => post.id == anchor)) {
          page = entry.key;
          break;
        }
      }
    }
    return SearchForkBranchSnapshot(
      query: _rawQuery,
      filters: _filters,
      page: page,
      pageParam: _errorMessage == null
          ? (_pageRequestParams[page] ?? '$page')
          : '1',
      anchorPostId: anchor,
      randomSeed: isRandomOrderActive ? _activeRandomSeed : null,
    );
  }

  /// Results retained in this fork's current stream or visited page cache.
  List<PostSummary> get loadedForkPosts {
    assert(_isSearchFork);
    if (_isInfiniteViewMode) return posts;
    return {
      for (final page in _pageCache.values)
        for (final post in page) post.id: post,
    }.values.toList(growable: false);
  }

  int indexOfPost(int postId, {required int preferredIndex}) {
    if (preferredIndex >= 0 &&
        preferredIndex < _posts.length &&
        _posts[preferredIndex].id == postId) {
      return preferredIndex;
    }
    return _posts.indexWhere((post) => post.id == postId);
  }

  List<TagSuggestion> get suggestions =>
      List.unmodifiable(suggestionsNotifier.value);
  SearchSection get section => _section;
  bool get isFeedSection => _section == SearchSection.feed;
  bool get isDisplayingFeed => isFeedSection && !_isSilentInitialSectionLoad;
  bool get isFeedColdStart => _feedIsColdStart;
  bool get feedHasMore => _feedHasMore;
  List<FeedTopTag> get feedActiveTasteTags =>
      List.unmodifiable(_feedActiveTasteTags);
  List<String> feedReasonTagsForPost(int postId) =>
      _feedReasonTagsByPostId[postId] ?? const [];
  bool get isHotSection => _section == SearchSection.hot;
  bool get isFavoritesSection => _section == SearchSection.favorites;
  bool get isFollowedTagsSection => _section == SearchSection.followedTags;
  bool get isHistorySection => _section == SearchSection.history;
  bool get isPendingSection => _section == SearchSection.pending;
  bool get isModqueueSection => _section == SearchSection.modqueue;
  bool get isStaffSection => isPendingSection || isModqueueSection;
  bool get isRandomOrderActive =>
      _filters.order == 'random' || _hasRandomOrderTokenInQuery(_rawQuery);
  String get effectiveRemoteTagsParam =>
      _buildQuery(_rawQuery, _filters).buildTagsParam();
  SearchFilters get filters => _filters;
  String get rawQuery => _rawQuery;
  int get pageSize => _pageSize;
  int get currentPage => _currentPage;
  bool get isInfiniteViewMode => _isInfiniteViewMode;
  bool get isLoading => _isLoading;
  bool get isInitialSectionLoading => _isSilentInitialSectionLoad;
  bool get isLoadingMore => _isLoadingMore;
  bool get hasMore => _isInfiniteViewMode ? _infiniteHasMore : canGoNext;
  int get infiniteLoadedPage => _infiniteLoadedPage;
  bool get usesNumericPaging => _usesNumericPaging;
  bool get canGoPrevious => !_isLoading && _currentPage > 1;
  bool get canGoNext {
    if (_isLoading || _isSilentInitialSectionLoad) {
      return false;
    }
    if (_posts.isEmpty && (!isFeedSection || _errorMessage != null)) {
      return false;
    }
    if (_isLocalFeed && _posts.length < _pageSize) return false;
    if (_usesNumericPaging && _currentPage >= maxNumericPage) return false;
    final cachedNext = _pageCache[_currentPage + 1];
    if (cachedNext != null) return isFeedSection || cachedNext.isNotEmpty;
    if (isFeedSection && !_feedHasMore) return false;
    return true;
  }

  /// Exposed for tests verifying bounded LRU cache eviction.
  @visibleForTesting
  int get debugCachedPageCount => _pageCache.length;

  void _cachePage(int page, List<PostSummary> posts, String pageParam) {
    _pageCache.remove(page);
    _pageCache[page] = posts;
    _pageRequestParams.remove(page);
    _pageRequestParams[page] = pageParam;
    _evictOldCachedPages();
  }

  void _evictOldCachedPages() {
    while (_pageCache.length > maxCachedPages) {
      int? victim;
      for (final key in _pageCache.keys) {
        if (key != _currentPage && (key - _currentPage).abs() > 1) {
          victim = key;
          break;
        }
      }
      if (victim == null) {
        for (final key in _pageCache.keys) {
          if (key != _currentPage) {
            victim = key;
            break;
          }
        }
      }
      if (victim == null) break;
      _pageCache.remove(victim);
      _pageRequestParams.remove(victim);
    }
  }

  String? get errorMessage => _errorMessage;
  String? get warningMessage => _warningMessage;

  /// Re-evaluates preloading when network transport (Wi-Fi vs mobile data) or
  /// image loading settings change.
  void onPreloadPolicyChanged() {
    _cancelBackgroundPreload();
    _infinitePreloadedUrls.clear();
    if (_shouldPreload() && !_isLoading && _posts.isNotEmpty) {
      if (_isInfiniteViewMode) {
        _preloadInfiniteAheadThumbnails(_lastTrackedVisibleIndex);
      } else {
        _scheduleBackgroundPreload();
      }
    }
  }

  bool get _isLocalFollowedFeed =>
      isFollowedTagsSection &&
      followedTagsRepository != null &&
      !followedTagsRepository!.isUsingServerSync;

  bool get _isLocalFeed => _isLocalFollowedFeed || isHistorySection;

  _SearchAccountIdentity? _snapshotFor(SiteAccount? account) =>
      account == null ? null : _searchAccountIdentity(account);

  void _onAccountRepositoryChanged() {
    final nextSnapshot = _snapshotFor(_accountRepository.activeAccount);
    if (nextSnapshot == _lastAccountSnapshot) return;
    _lastAccountSnapshot = nextSnapshot;

    _cancelInFlight();
    _resetInfiniteStreamState(cancelInFlight: false);
    if (_section == SearchSection.pending ||
        _section == SearchSection.modqueue) {
      _section = SearchSection.search;
    }
    _isLoading = false;
    _isSilentInitialSectionLoad = false;
    _posts.clear();
    _pageCache.clear();
    _pageRequestParams.clear();
    _sectionStates.clear();
    _feedSeenPostIds.clear();
    _feedReasonTagsByPostId.clear();
    _feedHasMore = true;
    _feedIsColdStart = false;
    _feedActiveTasteTags = const [];
    feedEngine?.invalidateProfileCache();
    if (!_disposed && suggestionsNotifier.value.isNotEmpty) {
      suggestionsNotifier.value = const [];
    }
    _currentPage = 1;
    _errorMessage = null;
    _warningMessage = null;
    notifyListeners();

    if (nextSnapshot != null && !_isSearchFork) {
      unawaited(loadInitial());
    }
  }

  /// Loads page 1 for the current query and active account.
  Future<void> loadInitial() => _fetchFirstPage();

  /// Reloads page 1 from scratch (used by pull-to-refresh and refresh button).
  Future<void> refresh() => _fetchFirstPage();

  /// Pull-to-refresh for the Followed Tags section: runs an incremental sync
  /// (updating live progress) and reloads page 1.
  Future<FollowedTagsSyncResult?> syncAndRefreshFollowedTags() async {
    final repo = followedTagsRepository;
    if (!isFollowedTagsSection || repo == null) {
      await _fetchFirstPage();
      return null;
    }
    final result = await repo.syncNewPosts();
    if (!_disposed &&
        !result.cancelled &&
        _section == SearchSection.followedTags) {
      await _fetchFirstPage();
    }
    return result;
  }

  /// Updates posts-per-page, invalidates cached pages, and reloads page 1.
  Future<void> setPageSize(int nextSize) async {
    final clamped = nextSize.clamp(
      AppSettings.minPostsPerPage,
      AppSettings.maxPostsPerPage,
    );
    if (clamped == _pageSize) return;
    _pageSize = clamped;
    _sectionStates.clear();
    await _fetchFirstPage();
  }

  /// Switches between paged (`1:1 Square`) and continuous (`Infinite View`)
  /// feed loading without losing Page 1 posts when already loaded.
  Future<void> setInfiniteViewMode(bool enabled) async {
    if (_isInfiniteViewMode == enabled) return;
    _isInfiniteViewMode = enabled;
    _sectionStates.clear();
    _cancelBackgroundPreload();
    _loadMoreCancelToken?.cancel('Grid view mode switched');
    _loadMoreCancelToken = null;
    _inFlightLoadMoreFuture = null;
    _isLoadingMore = false;
    _infiniteStreamGeneration++;
    _infinitePreloadedUrls.clear();
    _lastTrackedVisibleIndex = 0;

    if (enabled) {
      if (_currentPage == 1 && _posts.isNotEmpty && !_isLoading) {
        _seedInfiniteStateFromPosts(_posts, page: 1);
        notifyListeners();
        _preloadInfiniteAheadThumbnails(0);
        if (_infiniteHasMore &&
            _posts.length <= _pageSize &&
            !_shouldUseLowDataThumbnailMode()) {
          unawaited(loadMoreInfinite(currentVisibleIndex: 0));
        }
      } else {
        _resetInfiniteStreamState(cancelInFlight: false);
        notifyListeners();
        if (!_isLoading && _accountRepository.activeAccount != null) {
          await _fetchFirstPage();
        }
      }
      return;
    }

    final page1 = _pageCache[1];
    if (page1 != null && !_isLoading) {
      _currentPage = 1;
      _posts
        ..clear()
        ..addAll(page1);
      _errorMessage = null;
      _warningMessage = null;
      notifyListeners();
      _scheduleBackgroundPreload();
    } else {
      notifyListeners();
      if (!_isLoading && _accountRepository.activeAccount != null) {
        await _fetchFirstPage();
      }
    }
  }

  /// Maintains the sliding `postsPerPage` preload window in Infinite View.
  ///
  /// Whenever `posts.length - currentVisibleIndex <= pageSize`, fetches the
  /// next page (deduplicating by post ID and appending smoothly without
  /// resetting scroll) and preloads thumbnails for the next `pageSize` posts
  /// ahead of [currentVisibleIndex].
  Future<List<PostSummary>> loadMoreInfinite({
    required int currentVisibleIndex,
  }) async {
    if (_disposed ||
        !_isInfiniteViewMode ||
        (_posts.isEmpty && !isFeedSection)) {
      return const [];
    }
    final clampedIndex = currentVisibleIndex.clamp(0, _posts.length);
    _lastTrackedVisibleIndex = clampedIndex;
    _preloadInfiniteAheadThumbnails(clampedIndex);

    if (_isLoading ||
        _isLoadingMore ||
        _isSilentInitialSectionLoad ||
        !_infiniteHasMore) {
      return const [];
    }
    // In Data Saver mode, only fetch the next page when the user nears the
    // very bottom instead of pre-fetching an entire `postsPerPage` page ahead.
    final triggerBuffer = _shouldUseLowDataThumbnailMode() ? 8 : _pageSize;
    if (_posts.length - clampedIndex > triggerBuffer) {
      return const [];
    }

    return _executeLoadMoreInfinite(chainDepth: 0);
  }

  Future<List<PostSummary>> _executeLoadMoreInfinite({
    required int chainDepth,
  }) async {
    final account = _accountRepository.activeAccount;
    if (account == null ||
        _disposed ||
        !_isInfiniteViewMode ||
        !_infiniteHasMore) {
      return const [];
    }
    final query = _buildQuery(_rawQuery, _filters);
    if (!_isLocalFeed && query.exceedsTagLimit) {
      return const [];
    }

    final targetPage = _infiniteLoadedPage + 1;
    final String pageParam;
    if (_isLocalFeed || _usesNumericPaging) {
      if (!_isLocalFeed && targetPage > maxNumericPage) {
        _infiniteHasMore = false;
        notifyListeners();
        return const [];
      }
      pageParam = '$targetPage';
    } else {
      final lowestId = _infiniteKeysetLowestId ?? _minPostIdOf(_posts);
      if (lowestId == null || lowestId <= 1) {
        _infiniteHasMore = false;
        notifyListeners();
        return const [];
      }
      pageParam = 'b$lowestId';
    }

    final streamGen = _infiniteStreamGeneration;
    final cancelToken = CancelToken();
    _loadMoreCancelToken = cancelToken;
    _isLoadingMore = true;
    notifyListeners();

    final completer = Completer<List<PostSummary>>();
    _inFlightLoadMoreFuture = completer.future;

    var newlyAdded = <PostSummary>[];
    try {
      final fetched = await _loadPostsForPage(
        account: account,
        targetPage: targetPage,
        pageParam: pageParam,
        cancelToken: cancelToken,
      );
      if (_disposed ||
          cancelToken.isCancelled ||
          streamGen != _infiniteStreamGeneration) {
        if (!completer.isCompleted) completer.complete(const []);
        return const [];
      }

      final batchLowest = _minPostIdOf(fetched);
      if (batchLowest != null &&
          (_infiniteKeysetLowestId == null ||
              batchLowest < _infiniteKeysetLowestId!)) {
        _infiniteKeysetLowestId = batchLowest;
      }

      for (final post in fetched) {
        if (_infiniteSeenPostIds.add(post.id)) {
          newlyAdded.add(post);
        }
      }

      if (newlyAdded.isEmpty && !isFeedSection) {
        _infiniteHasMore = false;
      } else {
        _infiniteLoadedPage = targetPage;
        _posts.addAll(newlyAdded);
        _cachePage(targetPage, List<PostSummary>.from(newlyAdded), pageParam);
        _infiniteHasMore = _computeHasMoreAfterBatch(
          rawBatchCount: fetched.length,
          addedCount: newlyAdded.length,
          page: targetPage,
        );
      }
      if (!completer.isCompleted) {
        completer.complete(List<PostSummary>.unmodifiable(newlyAdded));
      }
      return newlyAdded;
    } on ApiException catch (error) {
      if (error.isCancelled ||
          cancelToken.isCancelled ||
          _disposed ||
          streamGen != _infiniteStreamGeneration) {
        if (!completer.isCompleted) completer.complete(const []);
        return const [];
      }
      _warningMessage = error.message;
      if (!completer.isCompleted) completer.complete(const []);
      return const [];
    } finally {
      if (!completer.isCompleted) {
        completer.complete(const []);
      }
      if (!_disposed && streamGen == _infiniteStreamGeneration) {
        _isLoadingMore = false;
        if (identical(_loadMoreCancelToken, cancelToken)) {
          _loadMoreCancelToken = null;
        }
        if (identical(_inFlightLoadMoreFuture, completer.future)) {
          _inFlightLoadMoreFuture = null;
        }
        notifyListeners();
        if (newlyAdded.isNotEmpty) {
          _preloadInfiniteAheadThumbnails(_lastTrackedVisibleIndex);
        }
        final advanced = _infiniteLoadedPage == targetPage;
        if (advanced &&
            !_isSearchFork &&
            _isInfiniteViewMode &&
            _infiniteHasMore &&
            !_isLoading &&
            !_isLoadingMore &&
            (newlyAdded.isNotEmpty || !_shouldUseLowDataThumbnailMode()) &&
            chainDepth < _maxChainedInfiniteFetches &&
            (_posts.length - _lastTrackedVisibleIndex <= _pageSize)) {
          unawaited(_executeLoadMoreInfinite(chainDepth: chainDepth + 1));
        }
      }
    }
  }

  void _resetInfiniteStreamState({bool cancelInFlight = true}) {
    _infiniteStreamGeneration++;
    if (cancelInFlight) {
      _loadMoreCancelToken?.cancel('Infinite stream reset');
      _loadMoreCancelToken = null;
      _inFlightLoadMoreFuture = null;
    }
    _isLoadingMore = false;
    _infiniteLoadedPage = 1;
    _infiniteHasMore = true;
    _infiniteSeenPostIds.clear();
    _infiniteKeysetLowestId = null;
    _lastTrackedVisibleIndex = 0;
    _infinitePreloadedUrls.clear();
  }

  void _seedInfiniteStateFromPosts(
    List<PostSummary> posts, {
    required int page,
    bool? hasMoreOverride,
  }) {
    _infiniteLoadedPage = page;
    _infiniteSeenPostIds
      ..clear()
      ..addAll(posts.map((p) => p.id));
    _infiniteKeysetLowestId = _minPostIdOf(posts);
    _infinitePreloadedUrls.clear();
    _infiniteHasMore =
        hasMoreOverride ??
        _computeHasMoreAfterBatch(
          rawBatchCount: posts.length,
          addedCount: posts.length,
          page: page,
        );
  }

  static int? _minPostIdOf(List<PostSummary> posts) {
    if (posts.isEmpty) return null;
    var lowest = posts.first.id;
    for (final post in posts) {
      if (post.id < lowest) lowest = post.id;
    }
    return lowest;
  }

  bool _computeHasMoreAfterBatch({
    required int rawBatchCount,
    required int addedCount,
    required int page,
  }) {
    if (isFeedSection) return _feedHasMore;
    if (rawBatchCount <= 0 || addedCount <= 0) return false;
    if (_isLocalFeed && rawBatchCount < _pageSize) return false;
    if (!_isLocalFeed && _usesNumericPaging && page >= maxNumericPage) {
      return false;
    }
    final minContinuationBatch = math.max(1, _pageSize ~/ 2);
    if (rawBatchCount < minContinuationBatch) return false;
    return true;
  }

  void _preloadInfiniteAheadThumbnails(int currentVisibleIndex) {
    if (_disposed ||
        !_isInfiniteViewMode ||
        !_shouldPreload() ||
        _posts.isEmpty) {
      return;
    }
    final start = currentVisibleIndex.clamp(0, _posts.length);
    final end = math.min(_posts.length, start + _pageSize + preloadWaveSize);
    if (start >= end) return;

    final windowPosts = _posts.sublist(start, end);
    final gridUrls = _thumbnailUrlsFor(windowPosts);
    final newGridUrls = <String>[];
    for (final url in gridUrls) {
      if (_infinitePreloadedUrls.add(url)) {
        newGridUrls.add(url);
      }
    }

    final newViewerUrls = <String>[];
    if (_shouldPreloadViewerImages()) {
      for (final url in _viewerImageUrlsFor(windowPosts)) {
        if (_infinitePreloadedUrls.add(url)) {
          newViewerUrls.add(url);
        }
      }
    }

    if (_infinitePreloadedUrls.length > _maxTrackedPreloadedUrls) {
      final excess = _infinitePreloadedUrls.length - _maxTrackedPreloadedUrls;
      final toRemove = _infinitePreloadedUrls
          .take(excess)
          .toList(growable: false);
      _infinitePreloadedUrls.removeAll(toRemove);
    }

    if (newGridUrls.isEmpty && newViewerUrls.isEmpty) return;

    final generation = _preloadGeneration;
    bool isCancelled() =>
        _disposed || generation != _preloadGeneration || !_shouldPreload();

    unawaited(() async {
      if (newGridUrls.isNotEmpty) {
        await _imageCacheService.preloadUrls(
          newGridUrls,
          priority: ImageFetchPriority.low,
          isCancelled: isCancelled,
        );
        if (isCancelled()) return;
        if (warmMemoryCache != null) {
          final immediateCount = math.min(newGridUrls.length, preloadWaveSize);
          await warmMemoryCache!(
            newGridUrls.sublist(0, immediateCount),
            isCancelled,
          );
          if (isCancelled()) return;
        }
      }
      if (newViewerUrls.isNotEmpty && _shouldPreloadViewerImages()) {
        await _imageCacheService.preloadUrls(
          newViewerUrls,
          maxConcurrency: 4,
          priority: ImageFetchPriority.low,
          isCancelled: () => isCancelled() || !_shouldPreloadViewerImages(),
        );
      }
    }());
  }

  void _saveCurrentSectionState() {
    if (_pageCache.isEmpty) return;
    final keepPages = <int>{_currentPage - 1, _currentPage, _currentPage + 1};
    final trimmedCache = <int, List<PostSummary>>{};
    final trimmedParams = <int, String>{};
    for (final page in keepPages) {
      final cached = _pageCache[page];
      if (cached != null) {
        trimmedCache[page] = List<PostSummary>.from(cached);
      }
      final param = _pageRequestParams[page];
      if (param != null) {
        trimmedParams[page] = param;
      }
    }
    if (trimmedCache.isEmpty) return;
    _sectionStates[_section] = _SectionFeedState(
      posts: List<PostSummary>.from(_posts),
      pageCache: trimmedCache,
      pageRequestParams: trimmedParams,
      rawQuery: _rawQuery,
      filters: _filters,
      currentPage: _currentPage,
      errorMessage: _errorMessage,
      warningMessage: _warningMessage,
      feedSeenPostIds: _section == SearchSection.feed
          ? Set<int>.from(_feedSeenPostIds)
          : const {},
      feedReasonTagsByPostId: _section == SearchSection.feed
          ? {
              for (final entry in _feedReasonTagsByPostId.entries)
                entry.key: List<String>.from(entry.value),
            }
          : const {},
      feedHasMore: _feedHasMore,
      feedIsColdStart: _feedIsColdStart,
      feedActiveTasteTags: List<FeedTopTag>.from(_feedActiveTasteTags),
      infiniteLoadedPage: _infiniteLoadedPage,
      infiniteHasMore: _infiniteHasMore,
      infiniteKeysetLowestId: _infiniteKeysetLowestId,
    );
  }

  /// Switches between Search, Feed, Hot, Followed Tags, History, and Staff queues.
  ///
  /// Restores any previously loaded posts immediately (or keeps the current
  /// posts visible on first visit) without showing a loading screen, then
  /// silently refreshes the active section in the background.
  Future<void> setSection(SearchSection nextSection) async {
    if (nextSection == _section) return;

    _saveCurrentSectionState();
    _cancelInFlight();
    clearSuggestions();
    _isLoading = false;
    _section = nextSection;

    final saved = _sectionStates[nextSection];
    final hasSavedPosts = saved != null && saved.pageCache.isNotEmpty;

    if (hasSavedPosts) {
      _isSilentInitialSectionLoad = false;
      _posts
        ..clear()
        ..addAll(saved.posts);
      _pageCache
        ..clear()
        ..addAll({
          for (final entry in saved.pageCache.entries)
            entry.key: List<PostSummary>.from(entry.value),
        });
      _pageRequestParams
        ..clear()
        ..addAll(saved.pageRequestParams);
      _rawQuery = saved.rawQuery;
      _filters = saved.filters;
      _currentPage = saved.currentPage;
      _errorMessage = saved.errorMessage;
      _warningMessage = saved.warningMessage;
      _resetInfiniteStreamState(cancelInFlight: false);
      _seedInfiniteStateFromPosts(
        _posts,
        page: saved.infiniteLoadedPage,
        hasMoreOverride: saved.infiniteHasMore,
      );
      if (saved.infiniteKeysetLowestId != null) {
        _infiniteKeysetLowestId = saved.infiniteKeysetLowestId;
      }
      if (nextSection == SearchSection.feed) {
        _feedSeenPostIds
          ..clear()
          ..addAll(saved.feedSeenPostIds);
        _feedReasonTagsByPostId
          ..clear()
          ..addAll({
            for (final entry in saved.feedReasonTagsByPostId.entries)
              entry.key: List<String>.from(entry.value),
          });
        _feedHasMore = saved.feedHasMore;
        _feedIsColdStart = saved.feedIsColdStart;
        _feedActiveTasteTags = List<FeedTopTag>.from(saved.feedActiveTasteTags);
      }
    } else {
      // Clear stale posts from the previous section and enter loading state
      // immediately so the UI paints static loading placeholders on the very
      // first frame of switching menus (zero delay before async init/fetch).
      _posts.clear();
      _isLoading = true;
      _isSilentInitialSectionLoad = true;
      _resetInfiniteStreamState(cancelInFlight: false);
      _pageCache.clear();
      _pageRequestParams.clear();
      _rawQuery = '';
      _filters = const SearchFilters();
      _currentPage = 1;
      _errorMessage = null;
      _warningMessage = null;
      if (nextSection == SearchSection.feed) {
        _feedSeenPostIds.clear();
        _feedReasonTagsByPostId.clear();
        _feedHasMore = true;
        _feedIsColdStart = false;
        _feedActiveTasteTags = const [];
      }
    }

    notifyListeners();
    if (hasSavedPosts) {
      if (_isInfiniteViewMode) {
        _preloadInfiniteAheadThumbnails(0);
      } else {
        _scheduleBackgroundPreload();
      }
    }

    if (nextSection == SearchSection.followedTags &&
        followedTagsRepository != null) {
      await followedTagsRepository!.loadTags();
      if (_disposed || _section != nextSection) return;
    }

    await _refreshActivePageSilently(hasExistingSectionPosts: hasSavedPosts);
  }

  /// Replaces an existing post entry in place so live vote/favorite edits in
  /// the Post Viewer reflect immediately in the grid and in cached pages.
  void updatePost(PostSummary updated) {
    var changed = false;
    final index = _posts.indexWhere((post) => post.id == updated.id);
    if (index >= 0) {
      _posts[index] = updated;
      changed = true;
    }
    for (final cached in _pageCache.values) {
      final cachedIndex = cached.indexWhere((post) => post.id == updated.id);
      if (cachedIndex >= 0) {
        cached[cachedIndex] = updated;
        changed = true;
      }
    }
    for (final state in _sectionStates.values) {
      final savedIndex = state.posts.indexWhere(
        (post) => post.id == updated.id,
      );
      if (savedIndex >= 0) {
        state.posts[savedIndex] = updated;
      }
      for (final cached in state.pageCache.values) {
        final cachedIndex = cached.indexWhere((post) => post.id == updated.id);
        if (cachedIndex >= 0) {
          cached[cachedIndex] = updated;
        }
      }
    }
    followedTagsRepository?.updateCachedPost(updated);
    viewHistoryRepository?.updatePost(updated);
    if (changed) {
      notifyListeners();
    }
  }

  /// Records a `feedDismiss` signal for [post] and removes it immediately from
  /// the Feed grid, cached pages, and saved Feed section snapshot.
  Future<void> dismissFeedPost(PostSummary post) async {
    final activeAccount = _accountRepository.activeAccount;
    final detail = post.preloadedDetail;
    final tags = <String>[
      if (detail != null)
        for (final entry in detail.tagsByCategory.entries)
          if (entry.key != PostTagCategory.meta &&
              entry.key != PostTagCategory.invalid)
            ...entry.value
          else
            ...feedReasonTagsForPost(post.id),
    ];

    _feedSeenPostIds.add(post.id);
    _feedReasonTagsByPostId.remove(post.id);

    var changed = false;
    if (isFeedSection) {
      final beforeCount = _posts.length;
      _posts.removeWhere((item) => item.id == post.id);
      if (_posts.length != beforeCount) changed = true;
      for (final cached in _pageCache.values) {
        final cachedBefore = cached.length;
        cached.removeWhere((item) => item.id == post.id);
        if (cached.length != cachedBefore) changed = true;
      }
    }

    final savedFeed = _sectionStates[SearchSection.feed];
    if (savedFeed != null) {
      savedFeed.posts.removeWhere((item) => item.id == post.id);
      for (final cached in savedFeed.pageCache.values) {
        cached.removeWhere((item) => item.id == post.id);
      }
      savedFeed.feedReasonTagsByPostId.remove(post.id);
      savedFeed.feedSeenPostIds.add(post.id);
    }

    if (changed && !_disposed) {
      notifyListeners();
    }

    if (activeAccount != null && userSignalStore != null) {
      await userSignalStore!.recordSignal(
        accountId: activeAccount.id,
        type: UserSignalType.feedDismiss,
        postId: post.id,
        tags: tags,
      );
    }
    feedEngine?.invalidateProfileCache(activeAccount?.id);
  }

  /// Clears all local Feed signals/impressions/dismissals for the active
  /// account and reloads the Feed from scratch when currently viewing Feed.
  Future<void> resetFeedTuning() async {
    final activeAccount = _accountRepository.activeAccount;
    if (activeAccount != null && userSignalStore != null) {
      await userSignalStore!.clearAccountSignals(activeAccount.id);
    }
    feedEngine?.invalidateProfileCache(activeAccount?.id);
    _feedSeenPostIds.clear();
    _feedReasonTagsByPostId.clear();
    _feedHasMore = true;
    _feedIsColdStart = false;
    _feedActiveTasteTags = const [];
    _sectionStates.remove(SearchSection.feed);

    if (isFeedSection) {
      await _fetchFirstPage();
    } else if (!_disposed) {
      notifyListeners();
    }
  }

  /// Searches [tag] triggered from inside the Post Viewer, switching back to
  /// Search from Hot, Followed Tags, History, or Staff moderation queues so
  /// all matching posts are shown.
  Future<void> searchTagFromViewer(String tag) async {
    clearSuggestions();
    if (_section != SearchSection.search) {
      _saveCurrentSectionState();
      _section = SearchSection.search;
      _filters = const SearchFilters();
    }
    _sectionStates.remove(SearchSection.search);
    _rawQuery = tag;
    _warningMessage = null;
    await _fetchFirstPage();
  }

  /// Updates the active query from the Post Viewer long-press menu (Add/Remove/
  /// Exclude tag), switching to Search if invoked from Hot or Staff queues.
  Future<void> updateQueryFromViewer(String nextQuery) async {
    clearSuggestions();
    if (_section != SearchSection.search &&
        _section != SearchSection.followedTags &&
        _section != SearchSection.history) {
      _saveCurrentSectionState();
      _section = SearchSection.search;
      _filters = const SearchFilters();
      _sectionStates.remove(SearchSection.search);
    }
    await submitQuery(nextQuery);
  }

  /// Submits visible search text from the Search Bar and loads page 1.
  Future<void> submitQuery(String rawText) async {
    clearSuggestions();
    final nextQuery = _buildQuery(rawText, _filters);
    if (!_isLocalFeed && nextQuery.exceedsTagLimit) {
      _warningMessage =
          'Too many tags (${nextQuery.totalTagCount}/${SearchQuery.maxTags} max, including active filters).';
      notifyListeners();
      return;
    }
    _rawQuery = rawText;
    _warningMessage = null;
    final trimmed = rawText.trim();
    final activeAccount = _accountRepository.activeAccount;
    if (trimmed.isNotEmpty &&
        activeAccount != null &&
        !isStaffSection &&
        userSignalStore != null) {
      unawaited(
        userSignalStore!.recordSignal(
          accountId: activeAccount.id,
          type: UserSignalType.searchQuery,
          queryText: trimmed,
        ),
      );
    }
    await _fetchFirstPage();
  }

  /// Applies updated invisible filters and runs one fresh search if changed.
  Future<void> applyFilters(SearchFilters nextFilters) async {
    if (nextFilters == _filters) return;
    final nextQuery = _buildQuery(_rawQuery, nextFilters);
    if (!_isLocalFeed && nextQuery.exceedsTagLimit) {
      _warningMessage =
          'Too many tags (${nextQuery.totalTagCount}/${SearchQuery.maxTags} max, including active filters).';
      notifyListeners();
      return;
    }
    _filters = nextFilters;
    _warningMessage = null;
    await _fetchFirstPage();
  }

  /// Advances to the next page (served from cache when previously visited,
  /// otherwise fetched via keyset `b<id>` on default feeds or numeric page on
  /// sorted/local feeds).
  Future<void> nextPage() async {
    if (!canGoNext) return;

    final targetPage = _currentPage + 1;
    if (_restoreCachedPage(targetPage)) return;

    final String pageParam;
    if (_isLocalFeed || _usesNumericPaging) {
      if (!_isLocalFeed && targetPage > maxNumericPage) {
        _warningMessage = 'Reached page $maxNumericPage limit.';
        notifyListeners();
        return;
      }
      pageParam = '$targetPage';
    } else {
      var lowestId = _posts.first.id;
      for (final post in _posts) {
        if (post.id < lowestId) lowestId = post.id;
      }
      pageParam = 'b$lowestId';
    }

    await _fetchPage(targetPage: targetPage, pageParam: pageParam);
  }

  /// Steps back to the previous page (instant from cache, `a<highestId>`
  /// keyset cursor when above page 750, or numeric page).
  Future<void> previousPage() async {
    if (!canGoPrevious) return;

    final targetPage = _currentPage - 1;
    if (_restoreCachedPage(targetPage)) return;

    if (!_isLocalFeed &&
        !_usesNumericPaging &&
        targetPage > maxNumericPage &&
        _posts.isNotEmpty) {
      var highestId = _posts.first.id;
      for (final post in _posts) {
        if (post.id > highestId) highestId = post.id;
      }
      await _fetchPage(targetPage: targetPage, pageParam: 'a$highestId');
      return;
    }

    if (targetPage <= maxNumericPage) {
      await _fetchPage(targetPage: targetPage, pageParam: '$targetPage');
    }
  }

  /// Jumps directly to numeric page [targetPage] (`1..750`).
  Future<void> goToPage(int targetPage) async {
    if (targetPage < 1 || targetPage > maxNumericPage) {
      _warningMessage = 'Page must be between 1 and $maxNumericPage.';
      notifyListeners();
      return;
    }
    if (_isLoading) return;
    if (targetPage == _currentPage && _pageCache.containsKey(targetPage)) {
      return;
    }
    if (_restoreCachedPage(targetPage)) return;

    await _fetchPage(targetPage: targetPage, pageParam: '$targetPage');
  }

  /// Jumps directly to a keyset cursor (`b<postId>` or `a<postId>`), bypassing
  /// e621's 750-page numeric pagination ceiling.
  Future<void> jumpToKeyset(String cursor) async {
    final normalized = cursor.trim().toLowerCase();
    if (!RegExp(r'^[ab][1-9]\d*$').hasMatch(normalized)) {
      _warningMessage = 'Enter a valid cursor like b5000000 or a5000000.';
      notifyListeners();
      return;
    }
    if (_isLoading || _isLocalFeed || isFeedSection) return;
    _pageCache.clear();
    _pageRequestParams.clear();
    await _fetchPage(targetPage: 1, pageParam: normalized);
  }

  /// Rolls a new `randseed:` when `order:random` is active and reloads page 1.
  Future<void> reshuffleRandom() async {
    _activeRandomSeed = 100000 + math.Random().nextInt(899999);
    await _fetchFirstPage();
  }

  /// Loads the next feed page and returns the newly fetched posts (used by
  /// `PostViewerScreen` when swiping past the last post on a page).
  Future<List<PostSummary>> loadNextPageForViewer() async {
    if (_isInfiniteViewMode) {
      final inFlight = _inFlightLoadMoreFuture;
      if (inFlight != null) {
        return List<PostSummary>.unmodifiable(await inFlight);
      }
      if (!_infiniteHasMore) return const [];
      final added = await loadMoreInfinite(currentVisibleIndex: _posts.length);
      return List<PostSummary>.unmodifiable(added);
    }
    if (!canGoNext) return const [];
    final previousPage = _currentPage;
    await nextPage();
    if (_currentPage == previousPage) return const [];
    if (_posts.isEmpty) {
      _restoreCachedPage(previousPage);
      return const [];
    }
    return List<PostSummary>.unmodifiable(_posts);
  }

  bool _restoreCachedPage(int targetPage) {
    final cached = _pageCache[targetPage];
    if (cached == null) return false;

    _feedCancelToken?.cancel('Restored cached page $targetPage');
    _isSilentInitialSectionLoad = false;
    _currentPage = targetPage;
    // Touch LRU position.
    final cachedParam = _pageRequestParams[targetPage];
    _pageCache.remove(targetPage);
    _pageCache[targetPage] = cached;
    if (cachedParam != null) {
      _pageRequestParams.remove(targetPage);
      _pageRequestParams[targetPage] = cachedParam;
    }
    _posts
      ..clear()
      ..addAll(cached);
    _errorMessage = null;
    _warningMessage = null;
    notifyListeners();
    _scheduleBackgroundPreload();
    return true;
  }

  bool _isSafeOnlyHost(SiteAccount account) {
    final host = account.displayHost.toLowerCase();
    return host == 'e926.net' || host.endsWith('.e926.net');
  }

  SearchQuery _buildQuery(String rawText, SearchFilters filters) {
    final account = _accountRepository.activeAccount;
    var effectiveRaw = rawText.trim();
    if (isFollowedTagsSection &&
        followedTagsRepository != null &&
        followedTagsRepository!.isUsingServerSync) {
      effectiveRaw = effectiveRaw.isEmpty
          ? 'search:subscriptions'
          : 'search:subscriptions $effectiveRaw';
    } else if (isFavoritesSection &&
        account != null &&
        !account.isAnonymous &&
        (account.username?.trim().isNotEmpty ?? false) &&
        (effectiveRaw.isNotEmpty ||
            filters.activeCount > 0 ||
            _isSafeOnlyHost(account))) {
      effectiveRaw = effectiveRaw.isEmpty
          ? 'fav:${account.username!.trim()}'
          : 'fav:${account.username!.trim()} $effectiveRaw';
    }

    final wantsRandom =
        filters.order == 'random' || _hasRandomOrderTokenInQuery(effectiveRaw);
    if (wantsRandom && !_hasRandseedTokenInQuery(effectiveRaw)) {
      _activeRandomSeed ??= 100000 + math.Random().nextInt(899999);
      effectiveRaw = effectiveRaw.isEmpty
          ? 'randseed:$_activeRandomSeed'
          : '$effectiveRaw randseed:$_activeRandomSeed';
    }

    final effectiveFilters = switch (_section) {
      SearchSection.search => filters,
      SearchSection.feed => filters,
      SearchSection.hot => filters.copyWith(order: 'hot'),
      SearchSection.favorites => filters,
      SearchSection.followedTags => filters,
      SearchSection.history => filters,
      SearchSection.pending => filters.copyWith(statuses: const {'pending'}),
      SearchSection.modqueue => filters.copyWith(statuses: const {'modqueue'}),
    };
    return SearchQuery(rawText: effectiveRaw, filters: effectiveFilters);
  }

  bool get _usesNumericPaging =>
      isFeedSection ||
      isHotSection ||
      isFavoritesSection ||
      _filters.hasCustomOrder ||
      _hasOrderTokenInQuery(_rawQuery);

  bool _hasRandomOrderTokenInQuery(String rawText) {
    for (final token in rawText.trim().split(RegExp(r'\s+'))) {
      final normalized = token
          .replaceFirst(RegExp(r'^[~-]+'), '')
          .toLowerCase();
      if (normalized == 'order:random') return true;
    }
    return false;
  }

  bool _hasRandseedTokenInQuery(String rawText) {
    for (final token in rawText.trim().split(RegExp(r'\s+'))) {
      final normalized = token
          .replaceFirst(RegExp(r'^[~-]+'), '')
          .toLowerCase();
      if (normalized.startsWith('randseed:')) return true;
    }
    return false;
  }

  bool _hasOrderTokenInQuery(String rawText) {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return false;
    for (final token in trimmed.split(RegExp(r'\s+'))) {
      final normalized = token
          .replaceFirst(RegExp(r'^[~-]+'), '')
          .toLowerCase();
      if (normalized.startsWith('order:')) {
        return true;
      }
    }
    return false;
  }

  bool _hasStatusTokenInQuery(String rawText) {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return false;
    for (final token in trimmed.split(RegExp(r'\s+'))) {
      final normalized = token
          .replaceFirst(RegExp(r'^[~-]+'), '')
          .toLowerCase();
      if (normalized.startsWith('status:')) {
        return true;
      }
    }
    return false;
  }

  /// Non-staff feeds hide unapproved (`pending`) posts by default unless the
  /// user explicitly typed a `status:` token or picked a status in Filters.
  bool get excludesPendingPosts =>
      !isStaffSection &&
      _filters.statuses.isEmpty &&
      !_hasStatusTokenInQuery(_rawQuery);

  String _remoteTagsForQuery(SearchQuery query) {
    final base = query.buildTagsParam().trim();
    if (!excludesPendingPosts || query.totalTagCount >= SearchQuery.maxTags) {
      return base;
    }
    return base.isEmpty ? 'status:active' : '$base status:active';
  }

  List<PostSummary> _filterApprovedIfNeeded(List<PostSummary> posts) {
    if (!excludesPendingPosts) return posts;
    return posts.where((p) => !p.isPending).toList(growable: false);
  }

  Future<List<PostSummary>> _loadPostsForPage({
    required SiteAccount account,
    required int targetPage,
    required String pageParam,
    required CancelToken cancelToken,
    Set<int>? seenPostIdsOverride,
  }) async {
    if (isFeedSection) {
      final engine = feedEngine;
      if (engine == null) {
        _feedHasMore = false;
        return const [];
      }
      final Set<int> seenIds;
      if (seenPostIdsOverride != null) {
        seenIds = seenPostIdsOverride;
      } else if (targetPage <= 1) {
        seenIds = const {};
      } else {
        seenIds = Set<int>.unmodifiable(_feedSeenPostIds);
      }
      final result = await engine.fetchFeedPage(
        account: account,
        page: targetPage,
        limit: _pageSize,
        filters: _filters.activeCount > 0 ? _filters : null,
        seenPostIds: seenIds,
        queryFilter: _rawQuery.trim().isNotEmpty ? _rawQuery.trim() : null,
        randSeed: _activeRandomSeed,
        cancelToken: cancelToken,
      );
      if (cancelToken.isCancelled || _disposed) return const [];
      if (targetPage <= 1) {
        _feedSeenPostIds.clear();
        _feedReasonTagsByPostId.clear();
      }
      for (final post in result.posts) {
        _feedSeenPostIds.add(post.id);
      }
      _feedReasonTagsByPostId.addAll(result.reasonTagsByPostId);
      _feedHasMore = result.hasMore;
      _feedIsColdStart = result.isColdStart;
      _feedActiveTasteTags = result.activeTasteTags;
      return _filterApprovedIfNeeded(result.posts);
    }

    if (isHistorySection) {
      final repo = viewHistoryRepository;
      if (repo == null) return const [];
      final historyPosts = await repo.fetchHistoryPage(
        page: targetPage,
        limit: _pageSize,
        extraQuery: _rawQuery,
        filters: _filters,
      );
      return _filterApprovedIfNeeded(historyPosts);
    }

    if (isFollowedTagsSection && followedTagsRepository != null) {
      final followedPosts = await followedTagsRepository!.fetchFeedPage(
        page: targetPage,
        limit: _pageSize,
        extraQuery: _rawQuery,
        filters: _filters,
        pageParam: pageParam,
        approvedOnly: excludesPendingPosts,
        cancelToken: cancelToken,
      );
      return _filterApprovedIfNeeded(followedPosts);
    }

    if (isFavoritesSection &&
        _rawQuery.trim().isEmpty &&
        _filters.activeCount == 0) {
      final hasUsername =
          !account.isAnonymous &&
          (account.username?.trim().isNotEmpty ?? false);
      // On e926.net (SFW-only host), `GET /favorites.json` still returns the
      // user's questionable/explicit favorites with stripped `null` media URLs,
      // leaving only a handful of safe posts per page after unavailable posts
      // are hidden. Querying `GET /posts.json?tags=fav:<username>` filters to
      // safe posts server-side and returns full pages.
      if (_isSafeOnlyHost(account) && hasUsername) {
        final query = _buildQuery(_rawQuery, _filters);
        final posts = await _apiClient.fetchPosts(
          account: account,
          tags: _remoteTagsForQuery(query),
          page: pageParam,
          limit: _pageSize,
          lowDataThumbnailMode: _shouldUseLowDataThumbnailMode(),
          cancelToken: cancelToken,
        );
        return _filterApprovedIfNeeded(
          posts
              .map((p) => p.isFavorited ? p : p.copyWith(isFavorited: true))
              .toList(growable: false),
        );
      }

      final favPosts = await _apiClient.fetchFavorites(
        account: account,
        page: pageParam,
        limit: _pageSize,
        lowDataThumbnailMode: _shouldUseLowDataThumbnailMode(),
        cancelToken: cancelToken,
      );
      final availableCount = favPosts.where((p) => p.hasAvailableImage).length;
      if (favPosts.length >= _pageSize &&
          availableCount < favPosts.length ~/ 2 &&
          hasUsername) {
        final posts = await _apiClient.fetchPosts(
          account: account,
          tags: excludesPendingPosts
              ? 'fav:${account.username!.trim()} status:active'
              : 'fav:${account.username!.trim()}',
          page: pageParam,
          limit: _pageSize,
          lowDataThumbnailMode: _shouldUseLowDataThumbnailMode(),
          cancelToken: cancelToken,
        );
        return _filterApprovedIfNeeded(
          posts
              .map((p) => p.isFavorited ? p : p.copyWith(isFavorited: true))
              .toList(growable: false),
        );
      }
      return _filterApprovedIfNeeded(favPosts);
    }

    final query = _buildQuery(_rawQuery, _filters);
    final tags = _remoteTagsForQuery(query);
    final thumbnail = _shouldUseLowDataThumbnailMode();
    final forkRequests = _isSearchFork ? _forkPostRequests : null;
    final fetchPosts = forkRequests?.fetchPosts ?? _apiClient.fetchPosts;
    final posts = await fetchPosts(
      account: account,
      tags: tags,
      page: pageParam,
      limit: _pageSize,
      lowDataThumbnailMode: thumbnail,
      cancelToken: cancelToken,
    );
    return _filterApprovedIfNeeded(posts);
  }

  Future<void> _fetchFirstPage({
    int targetPage = 1,
    String pageParam = '1',
  }) async {
    final account = _accountRepository.activeAccount;
    if (account == null) return;

    final query = _buildQuery(_rawQuery, _filters);
    if (!_isLocalFeed && query.exceedsTagLimit) {
      _warningMessage =
          'Too many tags (${query.totalTagCount}/${SearchQuery.maxTags} max, including active filters).';
      notifyListeners();
      return;
    }

    _cancelBackgroundPreload();
    _feedCancelToken?.cancel('Superseded by new search');
    final cancelToken = CancelToken();
    _feedCancelToken = cancelToken;

    final previousPage = _currentPage;
    final previousPageCache = Map<int, List<PostSummary>>.of(_pageCache);
    final previousPageRequestParams = Map<int, String>.of(_pageRequestParams);
    final previousInfiniteLoadedPage = _infiniteLoadedPage;
    final previousInfiniteHasMore = _infiniteHasMore;
    final previousInfiniteLowestId = _infiniteKeysetLowestId;

    _resetInfiniteStreamState();
    _isLoading = true;
    _isSilentInitialSectionLoad = false;
    _errorMessage = null;
    _warningMessage = null;
    _currentPage = targetPage;
    _pageCache.clear();
    _pageRequestParams.clear();
    notifyListeners();

    var succeeded = false;
    try {
      final fetched = await _loadPostsForPage(
        account: account,
        targetPage: targetPage,
        pageParam: pageParam,
        cancelToken: cancelToken,
      );
      if (cancelToken.isCancelled || _disposed) return;

      _posts
        ..clear()
        ..addAll(fetched);
      _cachePage(targetPage, List<PostSummary>.from(fetched), pageParam);
      _seedInfiniteStateFromPosts(fetched, page: targetPage);
      succeeded = true;
    } on ApiException catch (error) {
      if (error.isCancelled || cancelToken.isCancelled || _disposed) return;
      _errorMessage = error.message;
      if (_posts.isNotEmpty) {
        _currentPage = previousPage;
        _pageCache
          ..clear()
          ..addAll(previousPageCache);
        _pageRequestParams
          ..clear()
          ..addAll(previousPageRequestParams);
        _seedInfiniteStateFromPosts(
          _posts,
          page: previousInfiniteLoadedPage,
          hasMoreOverride: previousInfiniteHasMore,
        );
        if (previousInfiniteLowestId != null) {
          _infiniteKeysetLowestId = previousInfiniteLowestId;
        }
        _warningMessage = error.message;
      }
    } finally {
      if (!cancelToken.isCancelled && !_disposed) {
        _isLoading = false;
        notifyListeners();
        if (succeeded) {
          if (_isInfiniteViewMode) {
            _preloadInfiniteAheadThumbnails(0);
            if (!_isSearchFork &&
                _infiniteHasMore &&
                _posts.length <= _pageSize &&
                !_shouldUseLowDataThumbnailMode()) {
              unawaited(loadMoreInfinite(currentVisibleIndex: 0));
            }
          } else {
            _scheduleBackgroundPreload();
          }
        }
      }
    }
  }

  Future<void> _fetchPage({
    required int targetPage,
    required String pageParam,
  }) async {
    final account = _accountRepository.activeAccount;
    if (account == null) return;

    final query = _buildQuery(_rawQuery, _filters);
    if (!_isLocalFeed && query.exceedsTagLimit) return;

    _cancelBackgroundPreload();
    _feedCancelToken?.cancel('Superseded by page $targetPage request');
    final cancelToken = CancelToken();
    _feedCancelToken = cancelToken;

    _isLoading = true;
    _isSilentInitialSectionLoad = false;
    _warningMessage = null;
    _errorMessage = null;
    notifyListeners();

    var succeeded = false;
    try {
      final fetched = await _loadPostsForPage(
        account: account,
        targetPage: targetPage,
        pageParam: pageParam,
        cancelToken: cancelToken,
      );
      if (cancelToken.isCancelled || _disposed) return;

      _currentPage = targetPage;
      _posts
        ..clear()
        ..addAll(fetched);
      _cachePage(targetPage, List<PostSummary>.from(fetched), pageParam);
      succeeded = true;
    } on ApiException catch (error) {
      if (error.isCancelled || cancelToken.isCancelled || _disposed) return;
      _warningMessage = error.message;
    } finally {
      if (!cancelToken.isCancelled && !_disposed) {
        _isLoading = false;
        notifyListeners();
        if (succeeded) {
          _scheduleBackgroundPreload();
        }
      }
    }
  }

  Future<void> _refreshActivePageSilently({
    required bool hasExistingSectionPosts,
  }) async {
    if (_isInfiniteViewMode &&
        hasExistingSectionPosts &&
        _infiniteLoadedPage > 1) {
      _preloadInfiniteAheadThumbnails(_lastTrackedVisibleIndex);
      return;
    }

    final account = _accountRepository.activeAccount;
    if (account == null) {
      if (!hasExistingSectionPosts &&
          (_isLoading || _isSilentInitialSectionLoad)) {
        _isLoading = false;
        _isSilentInitialSectionLoad = false;
        notifyListeners();
      }
      return;
    }

    final query = _buildQuery(_rawQuery, _filters);
    if (!_isLocalFeed && query.exceedsTagLimit) {
      if (!hasExistingSectionPosts &&
          (_isLoading || _isSilentInitialSectionLoad)) {
        _isLoading = false;
        _isSilentInitialSectionLoad = false;
        notifyListeners();
      }
      return;
    }

    _cancelBackgroundPreload();
    _feedCancelToken?.cancel('Superseded by silent section refresh');
    final cancelToken = CancelToken();
    _feedCancelToken = cancelToken;

    final targetPage = _currentPage;
    final pageParam = _pageRequestParams[targetPage] ?? '$targetPage';
    Set<int>? seenPostIdsOverride;
    if (isFeedSection && targetPage > 1) {
      final currentIds = {
        for (final p in _pageCache[targetPage] ?? const <PostSummary>[]) p.id,
      };
      seenPostIdsOverride = _feedSeenPostIds.difference(currentIds);
    }

    try {
      final fetched = await _loadPostsForPage(
        account: account,
        targetPage: targetPage,
        pageParam: pageParam,
        cancelToken: cancelToken,
        seenPostIdsOverride: seenPostIdsOverride,
      );
      if (cancelToken.isCancelled || _disposed) return;

      final previousCached = _pageCache[targetPage];
      final idsChanged =
          previousCached == null ||
          previousCached.length != fetched.length ||
          !_samePostIds(previousCached, fetched);

      _isLoading = false;
      _isSilentInitialSectionLoad = false;
      _posts
        ..clear()
        ..addAll(fetched);
      if (idsChanged) {
        _pageCache.removeWhere((page, _) => page > targetPage);
        _pageRequestParams.removeWhere((page, _) => page > targetPage);
      }
      _cachePage(targetPage, List<PostSummary>.from(fetched), pageParam);
      if (_isInfiniteViewMode) {
        _resetInfiniteStreamState(cancelInFlight: true);
        _seedInfiniteStateFromPosts(fetched, page: targetPage);
      }
      _errorMessage = null;
      notifyListeners();
      if (_isInfiniteViewMode) {
        _preloadInfiniteAheadThumbnails(0);
        if (_infiniteHasMore &&
            _posts.length <= _pageSize &&
            !_shouldUseLowDataThumbnailMode()) {
          unawaited(loadMoreInfinite(currentVisibleIndex: 0));
        }
      } else {
        _scheduleBackgroundPreload();
      }
    } on ApiException catch (error) {
      if (error.isCancelled || cancelToken.isCancelled || _disposed) return;
      _isLoading = false;
      _isSilentInitialSectionLoad = false;
      if (!hasExistingSectionPosts) {
        _posts.clear();
        _errorMessage = error.message;
        notifyListeners();
      }
    } finally {
      if (!cancelToken.isCancelled &&
          !_disposed &&
          (_isSilentInitialSectionLoad ||
              (!hasExistingSectionPosts && _isLoading))) {
        _isLoading = false;
        _isSilentInitialSectionLoad = false;
        notifyListeners();
      }
    }
  }

  static bool _samePostIds(List<PostSummary> a, List<PostSummary> b) {
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id) return false;
    }
    return true;
  }

  List<String> _thumbnailUrlsFor(List<PostSummary> posts) {
    final resolution = _resolveGridResolution();
    return [
      for (final post in posts)
        if (post.thumbnailUrlFor(resolution) != null)
          post.thumbnailUrlFor(resolution)!,
    ];
  }

  List<String> _viewerImageUrlsFor(List<PostSummary> posts) {
    final viewerResolution = _resolveViewerResolution();
    final gridResolution = _resolveGridResolution();
    if (viewerResolution == gridResolution) return const [];
    return [
      for (final post in posts)
        if (!post.isVideo && !post.isSwf)
          if (post.viewerUrlFor(viewerResolution) != null &&
              post.viewerUrlFor(viewerResolution) !=
                  post.thumbnailUrlFor(gridResolution))
            post.viewerUrlFor(viewerResolution)!,
    ];
  }

  void _scheduleBackgroundPreload() {
    if (_disposed || _isInfiniteViewMode || !_shouldPreload()) return;
    if (_posts.isEmpty) return;
    if (prefetchPageCount <= 0 &&
        warmMemoryCache == null &&
        !_shouldPreloadViewerImages()) {
      return;
    }

    final account = _accountRepository.activeAccount;
    if (account == null) return;

    _cancelBackgroundPreload();
    final generation = ++_preloadGeneration;
    final cancelToken = CancelToken();
    _preloadCancelToken = cancelToken;

    unawaited(
      _runBackgroundPreload(
        account: account,
        startPage: _currentPage,
        generation: generation,
        cancelToken: cancelToken,
      ),
    );
  }

  Future<void> _runBackgroundPreload({
    required SiteAccount account,
    required int startPage,
    required int generation,
    required CancelToken cancelToken,
  }) async {
    bool isCancelled() =>
        _disposed ||
        generation != _preloadGeneration ||
        cancelToken.isCancelled ||
        !_shouldPreload();

    final currentPagePosts =
        _pageCache[startPage] ?? List<PostSummary>.of(_posts);

    // 1. Kick off upcoming page JSON prefetching immediately on millisecond 0
    //    in parallel with current-page image warming (JSON comes from e621/e926
    //    API while images come from static1 CDN), so flipping pages in Search,
    //    Hot, Favorites, Followed Tags, or History is instant right away.
    final Future<List<List<PostSummary>>> prefetchedPagesFuture =
        prefetchPageCount > 0 && !isFeedSection
        ? _prefetchNextPagesMetadata(
            account: account,
            startPage: startPage,
            initialPrevPosts: currentPagePosts,
            cancelToken: cancelToken,
            isCancelled: isCancelled,
          )
        : Future<List<List<PostSummary>>>.value(const <List<PostSummary>>[]);

    // 2. Stream the currently viewed page in top-to-bottom waves so visible
    //    top images always finish before lower ones start.
    final currentGridUrls = _thumbnailUrlsFor(currentPagePosts);
    for (
      var start = 0;
      start < currentGridUrls.length;
      start += preloadWaveSize
    ) {
      if (isCancelled()) return;
      final end = (start + preloadWaveSize < currentGridUrls.length)
          ? start + preloadWaveSize
          : currentGridUrls.length;
      final wave = currentGridUrls.sublist(start, end);
      await _imageCacheService.preloadUrls(
        wave,
        priority: ImageFetchPriority.low,
        isCancelled: isCancelled,
      );
      if (isCancelled()) return;

      if (warmMemoryCache != null) {
        await warmMemoryCache!(wave, isCancelled);
        if (isCancelled()) return;
      }
    }

    // 4. Optionally preload higher-resolution post-viewer images for the
    //    current page to disk so opening any post is instant.
    if (_shouldPreloadViewerImages()) {
      final viewerUrls = _viewerImageUrlsFor(currentPagePosts);
      if (viewerUrls.isNotEmpty) {
        await _imageCacheService.preloadUrls(
          viewerUrls,
          maxConcurrency: 4,
          priority: ImageFetchPriority.low,
          isCancelled: () => isCancelled() || !_shouldPreloadViewerImages(),
        );
        if (isCancelled()) return;
      }
    }

    final prefetchedPages = await prefetchedPagesFuture;
    if (isCancelled() || prefetchedPages.isEmpty) return;

    // 5. Preload grid images (and optional viewer images) for the prefetched
    //    upcoming pages into disk cache only so RAM stays bounded.
    for (final pagePosts in prefetchedPages) {
      if (isCancelled()) return;
      if (pagePosts.isEmpty) continue;
      await _imageCacheService.preloadUrls(
        _thumbnailUrlsFor(pagePosts),
        priority: ImageFetchPriority.low,
        isCancelled: isCancelled,
      );
      if (isCancelled()) return;

      if (_shouldPreloadViewerImages()) {
        final viewerUrls = _viewerImageUrlsFor(pagePosts);
        if (viewerUrls.isNotEmpty) {
          await _imageCacheService.preloadUrls(
            viewerUrls,
            maxConcurrency: 4,
            priority: ImageFetchPriority.low,
            isCancelled: () => isCancelled() || !_shouldPreloadViewerImages(),
          );
        }
      }
    }
  }

  Future<List<List<PostSummary>>> _prefetchNextPagesMetadata({
    required SiteAccount account,
    required int startPage,
    required List<PostSummary> initialPrevPosts,
    required CancelToken cancelToken,
    required bool Function() isCancelled,
  }) async {
    final collected = <List<PostSummary>>[];
    var prevPosts = initialPrevPosts;
    for (var offset = 1; offset <= prefetchPageCount; offset++) {
      if (isCancelled()) break;
      final targetPage = startPage + offset;

      if (prevPosts.isEmpty) break;
      if (_isLocalFeed && prevPosts.length < _pageSize) break;
      if (!_isLocalFeed && _usesNumericPaging && targetPage > maxNumericPage) {
        break;
      }

      List<PostSummary> pagePosts;
      final alreadyCached = _pageCache[targetPage];
      if (alreadyCached != null) {
        pagePosts = alreadyCached;
      } else {
        final String pageParam;
        if (_isLocalFeed || _usesNumericPaging) {
          pageParam = '$targetPage';
        } else {
          var lowestId = prevPosts.first.id;
          for (final post in prevPosts) {
            if (post.id < lowestId) lowestId = post.id;
          }
          pageParam = 'b$lowestId';
        }

        try {
          pagePosts = await _loadPostsForPage(
            account: account,
            targetPage: targetPage,
            pageParam: pageParam,
            cancelToken: cancelToken,
          );
        } on ApiException {
          // Transient error in background lookahead should never disrupt UI.
          break;
        }
        if (isCancelled()) break;

        final prevCanGoNext = canGoNext;
        _cachePage(targetPage, List<PostSummary>.from(pagePosts), pageParam);
        if (!_disposed && canGoNext != prevCanGoNext) {
          notifyListeners();
        }
      }

      if (pagePosts.isEmpty) break;
      collected.add(pagePosts);
      prevPosts = pagePosts;
    }
    return collected;
  }

  void _cancelBackgroundPreload() {
    _preloadGeneration++;
    _preloadCancelToken?.cancel('Preload superseded');
    _preloadCancelToken = null;
  }

  /// Triggers tag & search cheatsheet autocomplete for the token at [cursorOffset].
  void onQueryInputChanged(String text, int cursorOffset) {
    _debounceTimer?.cancel();
    _autocompleteCancelToken?.cancel();

    final token = extractCursorToken(text, cursorOffset);
    if (token == null || token.cleanWord.isEmpty) {
      clearSuggestions();
      return;
    }

    // Explicit metatag tokens (`order:`, `order:fav`, `-rating:e`, `ratng:s`,
    // `order:favcout`, etc.) resolve offline-instantly with zero debounce and
    // zero network calls.
    if (SearchCheatsheetSuggestions.isMetatagToken(token.word)) {
      _autocompleteGeneration++;
      final hits = _autocompleteService.suggestCheatsheetSync(token.word);
      if (!_disposed) {
        suggestionsNotifier.value = List<TagSuggestion>.unmodifiable(hits);
      }
      return;
    }

    final usingLocal = _autocompleteService.isUsingLocalDatabase;
    if (!usingLocal && token.cleanWord.length < 3) {
      final instantCheatsheet = _autocompleteService.suggestCheatsheetSync(
        token.word,
      );
      if (instantCheatsheet.isEmpty) {
        clearSuggestions();
      } else {
        _autocompleteGeneration++;
        if (!_disposed) {
          suggestionsNotifier.value = List<TagSuggestion>.unmodifiable(
            instantCheatsheet,
          );
        }
      }
      return;
    }

    final generation = ++_autocompleteGeneration;
    final effectiveDebounce = usingLocal
        ? (autocompleteDebounce < const Duration(milliseconds: 50)
              ? autocompleteDebounce
              : const Duration(milliseconds: 50))
        : autocompleteDebounce;

    if (effectiveDebounce == Duration.zero) {
      unawaited(_fetchSuggestions(token.word, generation));
      return;
    }
    _debounceTimer = Timer(effectiveDebounce, () {
      unawaited(_fetchSuggestions(token.word, generation));
    });
  }

  Future<void> _fetchSuggestions(String rawToken, int generation) async {
    final account = _accountRepository.activeAccount;
    if (account == null) return;

    final cancelToken = CancelToken();
    _autocompleteCancelToken = cancelToken;

    try {
      final results = await _autocompleteService.suggest(
        account: account,
        rawToken: rawToken,
        cancelToken: cancelToken,
      );
      if (_disposed ||
          cancelToken.isCancelled ||
          generation != _autocompleteGeneration) {
        return;
      }
      suggestionsNotifier.value = List<TagSuggestion>.unmodifiable(results);
    } on ApiException {
      if (_disposed ||
          cancelToken.isCancelled ||
          generation != _autocompleteGeneration) {
        return;
      }
      if (suggestionsNotifier.value.isNotEmpty) {
        suggestionsNotifier.value = const [];
      }
    }
  }

  /// Replaces the active token with [suggestionName], preserving any `-`/`~` prefix.
  String applySuggestion(
    String suggestionName,
    String currentText,
    int cursorOffset,
  ) {
    final token = extractCursorToken(currentText, cursorOffset);
    clearSuggestions();
    final needsTrailingSpace = !suggestionName.endsWith(':');
    if (token == null) {
      final trimmed = currentText.trimRight();
      final suffix = needsTrailingSpace ? ' ' : '';
      return trimmed.isEmpty
          ? '$suggestionName$suffix'
          : '$trimmed $suggestionName$suffix';
    }

    final replacement = '${token.prefix}$suggestionName';
    final before = currentText.substring(0, token.start);
    final after = currentText.substring(token.end);
    final suffix = !needsTrailingSpace || after.startsWith(' ') ? '' : ' ';
    return '$before$replacement$suffix$after';
  }

  void clearSuggestions() {
    _debounceTimer?.cancel();
    _autocompleteCancelToken?.cancel();
    _autocompleteGeneration++;
    if (!_disposed && suggestionsNotifier.value.isNotEmpty) {
      suggestionsNotifier.value = const [];
    }
  }

  void _cancelInFlight() {
    _debounceTimer?.cancel();
    _feedCancelToken?.cancel();
    _loadMoreCancelToken?.cancel();
    _loadMoreCancelToken = null;
    _inFlightLoadMoreFuture = null;
    _isLoadingMore = false;
    _cancelBackgroundPreload();
    _autocompleteCancelToken?.cancel();
  }

  @override
  void dispose() {
    _disposed = true;
    _accountRepository.removeListener(_onAccountRepositoryChanged);
    _cancelInFlight();
    suggestionsNotifier.dispose();
    super.dispose();
  }
}

typedef _SearchAccountIdentity = (
  String id,
  String host,
  String? username,
  String? apiKey,
);

_SearchAccountIdentity _searchAccountIdentity(SiteAccount account) =>
    (account.id, account.host, account.username, account.apiKey);

typedef _ForkPostsKey = (
  _SearchAccountIdentity,
  String tags,
  String page,
  int limit,
  bool thumbnail,
);

/// Shares transport only. Each controller still owns cancellation and results.
class _ForkPostRequests {
  _ForkPostRequests(this._apiClient);

  static const _cancelled = ApiException(
    'Search request cancelled.',
    isCancelled: true,
  );

  final E621ApiClient _apiClient;
  final _inFlight = <_ForkPostsKey, _ForkPostRequest>{};

  Future<List<PostSummary>> fetchPosts({
    required SiteAccount account,
    required String tags,
    required String page,
    required int limit,
    required bool lowDataThumbnailMode,
    required CancelToken cancelToken,
  }) async {
    if (cancelToken.isCancelled) throw _cancelled;
    final key = (
      _searchAccountIdentity(account),
      tags,
      page,
      limit,
      lowDataThumbnailMode,
    );
    var request = _inFlight[key];
    if (request != null && !request.hasLiveReader) {
      _release(key, request);
      request = null;
    }
    if (request == null) {
      final pending = _ForkPostRequest();
      _inFlight[key] = pending;
      pending.result = _apiClient
          .fetchPosts(
            account: account,
            tags: tags,
            page: page,
            limit: limit,
            lowDataThumbnailMode: lowDataThumbnailMode,
            cancelToken: pending.token,
          )
          .whenComplete(() {
            if (identical(_inFlight[key], pending)) _inFlight.remove(key);
          });
      request = pending;
    }
    request.readers.add(cancelToken);
    try {
      return await Future.any([
        request.result,
        cancelToken.whenCancel.then<List<PostSummary>>((_) => throw _cancelled),
      ]);
    } finally {
      request.readers.remove(cancelToken);
      if (!request.hasLiveReader) _release(key, request);
    }
  }

  void _release(_ForkPostsKey key, _ForkPostRequest request) {
    if (!identical(_inFlight[key], request)) return;
    _inFlight.remove(key);
    request.token.cancel();
  }
}

class _ForkPostRequest {
  final token = CancelToken();
  final readers = <CancelToken>{};
  late final Future<List<PostSummary>> result;

  bool get hasLiveReader => readers.any((reader) => !reader.isCancelled);
}

class _SectionFeedState {
  const _SectionFeedState({
    required this.posts,
    required this.pageCache,
    required this.pageRequestParams,
    required this.rawQuery,
    required this.filters,
    required this.currentPage,
    required this.errorMessage,
    required this.warningMessage,
    this.feedSeenPostIds = const {},
    this.feedReasonTagsByPostId = const {},
    this.feedHasMore = true,
    this.feedIsColdStart = false,
    this.feedActiveTasteTags = const [],
    this.infiniteLoadedPage = 1,
    this.infiniteHasMore = true,
    this.infiniteKeysetLowestId,
  });

  final List<PostSummary> posts;
  final Map<int, List<PostSummary>> pageCache;
  final Map<int, String> pageRequestParams;
  final String rawQuery;
  final SearchFilters filters;
  final int currentPage;
  final String? errorMessage;
  final String? warningMessage;
  final Set<int> feedSeenPostIds;
  final Map<int, List<String>> feedReasonTagsByPostId;
  final bool feedHasMore;
  final bool feedIsColdStart;
  final List<FeedTopTag> feedActiveTasteTags;
  final int infiniteLoadedPage;
  final bool infiniteHasMore;
  final int? infiniteKeysetLowestId;
}
