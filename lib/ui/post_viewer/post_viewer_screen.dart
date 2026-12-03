import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/accounts/site_account.dart';
import '../../data/accounts/user_permissions.dart';
import '../../data/ai_tagger/ai_tagger_service.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/cache/image_cache_service.dart';
import '../../data/community/sets_and_pools_api.dart';
import '../../data/feed/feed_engine.dart';
import '../../data/feed/user_signal_store.dart';
import '../../data/followed_tags/followed_tag.dart';
import '../../data/followed_tags/followed_tags_repository.dart';
import '../../data/history/view_history_repository.dart';
import '../../data/network/network_status_service.dart';
import '../../data/notes/post_notes_api.dart';
import '../../data/posts/post_detail.dart';
import '../../data/posts/post_download_queue.dart';
import '../../data/posts/post_downloader.dart';
import '../../data/posts/post_summary.dart';
import '../../data/posts/post_view_cache.dart';
import '../../data/security/network_security.dart';
import '../../data/settings/app_settings.dart';
import '../../data/share/native_share_service.dart';
import '../../data/share/post_media_share_service.dart';
import '../../data/storage/app_storage_service.dart';
import '../../data/tags/tag_database_repository.dart';
import '../../data/uploads/post_upload_models.dart';
import '../accounts/account_switcher_sheet.dart';
import '../artists/artist_profile_and_editor_sheets.dart';
import '../community/pool_and_set_editors.dart';
import '../community/pools_screen.dart';
import '../community/save_to_set_sheet.dart';
import '../discovery/reverse_image_search_screen.dart';
import '../discovery/tag_trend_chart_sheet.dart';
import '../keyboard/app_keyboard_shortcuts.dart';
import '../listings/discovery_listings_screens.dart';
import '../onboarding/keyboard_shortcuts_guide_sheet.dart';
import '../social/avatar_cropper_sheet.dart';
import '../social/user_profile_screen.dart';
import '../staff/janitor_workbench_screens.dart';
import '../tags/tag_autocomplete.dart';
import '../widgets/cached_post_image.dart';
import '../widgets/dialog_controller_scope.dart';
import '../widgets/expressive_ui.dart';
import 'fullscreen_image_viewer.dart';
import 'pinch_zoom_surface.dart';
import 'post_comments_section.dart';
import 'post_details_panel.dart';
import 'post_editor_sheet.dart';
import 'post_favoriters_sheet.dart';
import 'post_flag_and_appeals_sheets.dart';
import 'post_media_view.dart';
import 'post_notes_overlay.dart';
import 'post_replacements_sheet.dart';
import 'post_share_sheet.dart';
import 'post_suggestions_strip.dart';
import 'post_versions_sheet.dart';
import 'post_video_player.dart';
import 'post_viewer_controller.dart';
import 'tag_actions_sheet.dart';
import 'tag_category_editor_sheet.dart';

/// Feature flag controlling the bottom `"Suggested for you"` strip in
/// [PostViewerScreen]. Kept strictly lazy-on-scroll (never prefetched during
/// horizontal swipes) so post switching remains 120fps smooth.
const bool kEnablePostSuggestionsStrip = true;

/// Adaptive scrollable post viewer supporting horizontal swiping between feed
/// posts, desktop two-pane layout, fullscreen zoom, YouTube-style video
/// playback, interactive notes, voting/favoriting, sets/pools, parent/child
/// posts, e621-colored tags, comments, similar posts, edit history,
/// replacements, flags, metadata, sources, share/copy link, and original-file
/// downloads.
class PostViewerScreen extends StatefulWidget {
  const PostViewerScreen({
    super.key,
    required this.posts,
    required this.initialIndex,
    required this.accountRepository,
    required this.settingsRepository,
    required this.apiClient,
    this.downloadService,
    this.postDownloadQueue,
    this.storageService,
    this.aiTaggerService,
    this.videoPlayerBuilder,
    this.urlLauncher,
    this.permissionsController,
    this.tagDatabaseRepository,
    this.tagAutocompleteService,
    this.followedTagsRepository,
    this.viewHistoryRepository,
    this.userSignalStore,
    this.feedEngine,
    this.networkStatusService,
    this.currentSearchQuery = '',
    this.heroTagPrefix,
    this.onLoadMorePosts,
    this.onPostUpdated,
    this.onActivePostChanged,
    this.onTagSelected,
    this.onSearchQueryChanged,
    this.feedReasonTagsForPost,
    this.onDismissFromFeed,
    this.scrollSwitchCooldown = kPostScrollSwitchCooldown,
    this.scrollSwitchClock,
    this.shareService,
    this.mediaShareService,
    this.enableSuggestionsStrip = kEnablePostSuggestionsStrip,
  });

  /// Builds a smooth fade+hero route transition when opening [PostViewerScreen].
  static Route<void> buildRoute({required WidgetBuilder builder}) {
    return PageRouteBuilder<void>(
      transitionDuration: const Duration(milliseconds: 300),
      reverseTransitionDuration: const Duration(milliseconds: 260),
      pageBuilder: (context, _, _) => builder(context),
      transitionsBuilder: (context, animation, _, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(opacity: curved, child: child);
      },
    );
  }

  final List<PostSummary> posts;
  final int initialIndex;
  final AccountRepository accountRepository;
  final SettingsRepository settingsRepository;
  final E621ApiClient apiClient;
  final PostDownloadService? downloadService;
  final PostDownloadQueue? postDownloadQueue;
  final AppStorageService? storageService;
  final AiTaggerService? aiTaggerService;
  final PostVideoPlayerBuilder? videoPlayerBuilder;
  final Future<bool> Function(Uri uri)? urlLauncher;
  final UserPermissionsController? permissionsController;
  final TagDatabaseRepository? tagDatabaseRepository;
  final TagAutocompleteService? tagAutocompleteService;
  final FollowedTagsRepository? followedTagsRepository;
  final ViewHistoryRepository? viewHistoryRepository;
  final UserSignalStore? userSignalStore;
  final FeedEngine? feedEngine;
  final NetworkStatusService? networkStatusService;
  final String currentSearchQuery;
  final String? heroTagPrefix;
  final Future<List<PostSummary>> Function()? onLoadMorePosts;
  final void Function(PostSummary updated)? onPostUpdated;
  final ValueChanged<PostSummary>? onActivePostChanged;
  final void Function(String tag)? onTagSelected;
  final void Function(String updatedQuery)? onSearchQueryChanged;
  final List<String> Function(int postId)? feedReasonTagsForPost;
  final void Function(PostSummary post)? onDismissFromFeed;
  final Duration scrollSwitchCooldown;
  final DateTime Function()? scrollSwitchClock;
  final NativeShareService? shareService;
  final PostMediaShareService? mediaShareService;
  final bool enableSuggestionsStrip;

  @override
  State<PostViewerScreen> createState() => _PostViewerScreenState();
}

class _PostViewerScreenState extends State<PostViewerScreen> {
  static const double _wideBreakpoint = 760.0;
  static const int _maxPrecachedUrls = 120;
  static const int _maxCachedNotesPosts = 80;
  static const Duration _pageSettleDelay = Duration(milliseconds: 200);

  late final PostViewerController _controller;
  late final PageController _pageController;
  late PostScrollSwitchCooldown _scrollSwitchCooldown;
  final FocusNode _viewerFocusNode = FocusNode(debugLabel: 'post_viewer_root');
  late final ValueNotifier<int> _postCountNotifier;
  late final ValueNotifier<int> _activePageIndexNotifier;
  late final ValueNotifier<int> _settledPageIndexNotifier;
  final ValueNotifier<bool> _isMediaZoomedNotifier = ValueNotifier<bool>(false);
  final _ViewerNotesUiNotifier _notesUiNotifier = _ViewerNotesUiNotifier();
  late Listenable _pageListenable;
  late Listenable _pageViewListenable;
  final Map<int, _PostPageKeyboardHandle> _pageKeyboardHandles = {};
  final Map<int, PostVideoResumePosition> _videoPositions = {};
  late String _activeSearchQuery;
  String? _lastAccountId;

  // Swipe-settle deferral state so rapid horizontal swipes never trigger
  // SQLite writes or heavy DB work mid-animation.
  static const Duration _staggerImageDelay = Duration(milliseconds: 32);

  Timer? _pageSettleTimer;
  Timer? _staggerImageTimer;
  Completer<void>? _staggerImageCompleter;
  bool _isPageViewScrolling = false;
  bool _commitPendingAfterScroll = false;
  Completer<void>? _scrollIdleCompleter;
  int _programmaticNavGeneration = 0;
  int _preloadGeneration = 0;

  // Seamless pagination state for `onLoadMorePosts`.
  bool _isLoadingMorePosts = false;
  bool _hasMorePosts = true;

  // Adjacent window preloading state (right 3 posts + left 2 posts).
  final Set<String> _precachedUrls = {};
  final PostSuggestionsCache _suggestionsCache = PostSuggestionsCache();
  final Map<int, CancelToken> _windowPrefetchTokens = {};
  final Set<int> _prefetchedWindowPostIds = {};
  int? _lastPreloadedWindowIndex;

  // Interactive post notes state.
  final Map<int, List<PostNoteItem>> _notesByPostId = {};
  final Set<int> _fetchedNotesPostIds = {};
  final Set<int> _loadingNotesPostIds = {};
  final Map<int, CancelToken> _notesCancelTokens = {};
  bool _showNotes = false;
  bool _comicReadingMode = false;
  bool _isEditingNotes = false;
  int? _selectedNoteId;
  bool _isMediaZoomed = false;

  List<PostSummary> get _allPosts => _controller.posts;
  int get _currentPageIndex => _activePageIndexNotifier.value;
  PostSummary get _currentPost {
    final posts = _controller.posts;
    return posts[_currentPageIndex.clamp(0, posts.length - 1)];
  }

  AppStorageService get _storageService =>
      widget.storageService ?? DefaultAppStorageService();

  Listenable _buildPageListenable() {
    return Listenable.merge([
      _controller,
      _activePageIndexNotifier,
      _settledPageIndexNotifier,
      widget.settingsRepository,
      widget.networkStatusService ?? NetworkStatusService.instance,
      ?widget.permissionsController,
      _notesUiNotifier,
    ]);
  }

  @override
  void initState() {
    super.initState();
    _activeSearchQuery = widget.currentSearchQuery;
    _lastAccountId = widget.accountRepository.activeAccount?.id;
    _controller = PostViewerController(
      initialPosts: widget.posts,
      initialIndex: widget.initialIndex,
      accountRepository: widget.accountRepository,
      apiClient: widget.apiClient,
      downloadService: widget.downloadService,
      postDownloadQueue: widget.postDownloadQueue,
      viewHistoryRepository: widget.viewHistoryRepository,
      userSignalStore: widget.userSignalStore,
      shouldRecordView: () =>
          widget.settingsRepository.settings.markViewedOnOpen,
      onPostUpdated: widget.onPostUpdated,
    );
    _postCountNotifier = ValueNotifier<int>(_controller.posts.length);
    _activePageIndexNotifier = ValueNotifier<int>(_controller.currentIndex);
    _settledPageIndexNotifier = ValueNotifier<int>(_controller.currentIndex);
    _pageListenable = _buildPageListenable();
    _pageViewListenable = Listenable.merge([
      _postCountNotifier,
      _isMediaZoomedNotifier,
    ]);
    _pageController = PageController(initialPage: _controller.currentIndex);
    _scrollSwitchCooldown = PostScrollSwitchCooldown(
      cooldown: widget.scrollSwitchCooldown,
      clock: widget.scrollSwitchClock,
    );
    _controller.addListener(_onControllerUpdated);
    _hydrateWindowFromCache(_controller.currentIndex, notify: false);
    _controller.loadPost(_controller.currentPost.id);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _maybeLoadMorePosts(_currentPageIndex);
      _maybeFetchNotesForPost(_currentPost.id);
      _preloadAdjacentImages(_currentPageIndex);
    });
  }

  /// Synchronously hydrates cached PostDetail, uploader names, related posts,
  /// and notes from [PostViewCache] for [centerIndex] plus its right-3 and
  /// left-2 neighbors so info already cached on main menus is used directly on
  /// Frame 0 with zero loading wait.
  void _hydrateWindowFromCache(int centerIndex, {required bool notify}) {
    final posts = _controller.posts;
    if (posts.isEmpty) return;
    final indices = <int>[
      centerIndex,
      centerIndex + 1,
      centerIndex - 1,
      centerIndex + 2,
      centerIndex - 2,
      centerIndex + 3,
    ];
    final ids = <int>[
      for (final i in indices)
        if (i >= 0 && i < posts.length) posts[i].id,
    ];
    if (ids.isEmpty) return;
    _controller.hydrateCachedPosts(ids, notify: notify);
    var anyNotes = false;
    for (final id in ids) {
      if (!_fetchedNotesPostIds.contains(id)) {
        final before = _fetchedNotesPostIds.length;
        _hydrateCachedNotesForPost(id);
        if (_fetchedNotesPostIds.length != before) {
          anyNotes = true;
        }
      }
    }
    if (anyNotes && notify && mounted) {
      _notesUiNotifier.notify();
    }
  }

  void _storeNotes(int postId, List<PostNoteItem> notes) {
    _notesByPostId.remove(postId);
    _notesByPostId[postId] = notes;
    _fetchedNotesPostIds.add(postId);
    final protectedId = _controller.posts.isNotEmpty
        ? _controller.currentPost.id
        : null;
    while (_notesByPostId.length > _maxCachedNotesPosts) {
      final oldestId = _notesByPostId.keys.first;
      if (oldestId == protectedId && _notesByPostId.length > 1) {
        final kept = _notesByPostId.remove(oldestId);
        if (kept != null) {
          _notesByPostId[oldestId] = kept;
        }
        continue;
      }
      _notesByPostId.remove(oldestId);
      _fetchedNotesPostIds.remove(oldestId);
      if (oldestId == protectedId) break;
    }
  }

  void _touchNotesIfPresent(int postId) {
    final existing = _notesByPostId.remove(postId);
    if (existing != null) {
      _notesByPostId[postId] = existing;
    }
  }

  void _hydrateCachedNotesForPost(int postId) {
    if (_fetchedNotesPostIds.contains(postId)) {
      _touchNotesIfPresent(postId);
      return;
    }
    final account = widget.accountRepository.activeAccount;
    if (account == null) return;
    final cached = PostViewCache.instance.getNotes(account, postId);
    if (cached != null) {
      _storeNotes(postId, cached);
    }
  }

  @override
  void didUpdateWidget(covariant PostViewerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scrollSwitchCooldown != widget.scrollSwitchCooldown ||
        oldWidget.scrollSwitchClock != widget.scrollSwitchClock) {
      _scrollSwitchCooldown.dispose();
      _scrollSwitchCooldown = PostScrollSwitchCooldown(
        cooldown: widget.scrollSwitchCooldown,
        clock: widget.scrollSwitchClock,
      );
    }
    if (oldWidget.settingsRepository != widget.settingsRepository ||
        oldWidget.networkStatusService != widget.networkStatusService ||
        oldWidget.permissionsController != widget.permissionsController) {
      _pageListenable = _buildPageListenable();
    }
  }

  @override
  void dispose() {
    _preloadGeneration++;
    _pageSettleTimer?.cancel();
    _pageSettleTimer = null;
    _cancelStaggerImageWait();
    _completeScrollIdleWaiters();
    _scrollSwitchCooldown.dispose();
    _controller.removeListener(_onControllerUpdated);
    _cancelAllWindowPrefetches('Disposed');
    for (final token in _notesCancelTokens.values) {
      token.cancel('Disposed');
    }
    _notesCancelTokens.clear();
    _precachedUrls.clear();
    _prefetchedWindowPostIds.clear();
    _notesByPostId.clear();
    _fetchedNotesPostIds.clear();
    _loadingNotesPostIds.clear();
    _postCountNotifier.dispose();
    _activePageIndexNotifier.dispose();
    _settledPageIndexNotifier.dispose();
    _isMediaZoomedNotifier.dispose();
    _notesUiNotifier.dispose();
    _pageKeyboardHandles.clear();
    _viewerFocusNode.dispose();
    _pageController.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _cancelStaggerImageWait() {
    _staggerImageTimer?.cancel();
    _staggerImageTimer = null;
    final completer = _staggerImageCompleter;
    _staggerImageCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
  }

  Future<void> _waitStaggerImageDelay() async {
    _cancelStaggerImageWait();
    final completer = Completer<void>();
    _staggerImageCompleter = completer;
    _staggerImageTimer = Timer(_staggerImageDelay, () {
      _staggerImageTimer = null;
      if (identical(_staggerImageCompleter, completer)) {
        _staggerImageCompleter = null;
      }
      if (!completer.isCompleted) {
        completer.complete();
      }
    });
    await completer.future;
  }

  void _completeScrollIdleWaiters() {
    final completer = _scrollIdleCompleter;
    _scrollIdleCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
  }

  Future<void> _waitUntilScrollIdle() async {
    if (!_isPageViewScrolling) return;
    final completer = _scrollIdleCompleter ??= Completer<void>();
    await completer.future;
  }

  void _cancelAllWindowPrefetches(String reason) {
    for (final token in _windowPrefetchTokens.values) {
      token.cancel(reason);
    }
    _windowPrefetchTokens.clear();
  }

  void _onControllerUpdated() {
    if (!mounted) return;
    final currentAccountId = widget.accountRepository.activeAccount?.id;
    if (_lastAccountId != currentAccountId) {
      _lastAccountId = currentAccountId;
      _preloadGeneration++;
      _cancelAllWindowPrefetches('AccountSwitched');
      _prefetchedWindowPostIds.clear();
      _lastPreloadedWindowIndex = null;
      _notesByPostId.clear();
      _fetchedNotesPostIds.clear();
      _suggestionsCache.clear();
      _notesUiNotifier.notify();
    }
    if (_postCountNotifier.value != _controller.posts.length) {
      _postCountNotifier.value = _controller.posts.length;
    }
    if (_settledPageIndexNotifier.value == _activePageIndexNotifier.value) {
      _maybeFetchNotesForPost(_currentPost.id);
    }
  }

  bool _handlePageScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is ScrollStartNotification) {
      _isPageViewScrolling = true;
      _pageSettleTimer?.cancel();
      _pageSettleTimer = null;
      _commitPendingAfterScroll = false;
    } else if (notification is ScrollEndNotification) {
      _isPageViewScrolling = false;
      _completeScrollIdleWaiters();
      final activeIndex = _activePageIndexNotifier.value;
      if (_lastPreloadedWindowIndex != activeIndex) {
        _preloadAdjacentImages(activeIndex);
      }
      if (_commitPendingAfterScroll) {
        _commitPendingAfterScroll = false;
        _commitSettledPage(activeIndex);
      } else if (_settledPageIndexNotifier.value != activeIndex &&
          _pageSettleTimer == null) {
        _schedulePageSettle(activeIndex);
      }
    }
    return false;
  }

  void _schedulePageSettle(int index) {
    _pageSettleTimer?.cancel();
    _commitPendingAfterScroll = false;
    _pageSettleTimer = Timer(_pageSettleDelay, () {
      _pageSettleTimer = null;
      if (!mounted) return;
      if (_activePageIndexNotifier.value != index) return;
      if (_isPageViewScrolling) {
        _commitPendingAfterScroll = true;
        return;
      }
      _commitSettledPage(index);
    });
  }

  void _commitSettledPage(int index) {
    if (!mounted) return;
    final posts = _controller.posts;
    if (index < 0 || index >= posts.length) return;
    _pageSettleTimer?.cancel();
    _pageSettleTimer = null;
    _commitPendingAfterScroll = false;
    final wasAlreadySettled =
        _settledPageIndexNotifier.value == index &&
        _controller.currentIndex == index;
    if (_settledPageIndexNotifier.value != index) {
      _settledPageIndexNotifier.value = index;
    }
    if (_controller.currentIndex != index) {
      _controller.setCurrentIndex(index);
    }
    if (wasAlreadySettled) return;
    _touchNotesIfPresent(posts[index].id);
    if (_lastPreloadedWindowIndex != index) {
      _preloadAdjacentImages(index);
    }
    _maybeLoadMorePosts(index);
    _maybeFetchNotesForPost(posts[index].id);
  }

  void _handlePageChanged(int index) {
    final posts = _controller.posts;
    if (index < 0 || index >= posts.length) return;
    final hadNotesTransientState =
        _showNotes || _isEditingNotes || _selectedNoteId != null;
    _showNotes = false;
    _isEditingNotes = false;
    _selectedNoteId = null;
    if (_isMediaZoomed) {
      _isMediaZoomed = false;
      _isMediaZoomedNotifier.value = false;
    }
    if (hadNotesTransientState) {
      _notesUiNotifier.notify();
    }
    if (_activePageIndexNotifier.value != index) {
      _activePageIndexNotifier.value = index;
    }
    if (isDesktopPlatform(Theme.of(context).platform) &&
        _viewerFocusNode.canRequestFocus &&
        !_viewerFocusNode.hasPrimaryFocus) {
      _viewerFocusNode.requestFocus();
    }
    widget.onActivePostChanged?.call(posts[index]);
    // Synchronously hydrate any already-cached detail/related/notes for the
    // new page and its right-3 + left-2 neighbors directly from cache.
    _hydrateWindowFromCache(index, notify: false);
    _schedulePageSettle(index);
  }

  Future<void> _maybeLoadMorePosts(int index) async {
    final loader = widget.onLoadMorePosts;
    if (loader == null || _isLoadingMorePosts || !_hasMorePosts) return;
    final network =
        widget.networkStatusService ?? NetworkStatusService.instance;
    if (network.isOffline) return;
    final isDataSaver = widget.settingsRepository.settings.isDataSaverActive(
      isMobileData: network.isMobileData,
    );
    // In Data Saver mode, avoid pre-fetching the next feed page 3 posts ahead;
    // only load more when reaching the very last post.
    final triggerIndex = isDataSaver
        ? _controller.posts.length - 1
        : _controller.posts.length - 3;
    if (index < triggerIndex) return;

    _isLoadingMorePosts = true;
    try {
      final fetched = await loader();
      if (!mounted) return;
      final added = _controller.appendPosts(fetched);
      if (added.isEmpty) {
        _hasMorePosts = false;
      } else {
        _lastPreloadedWindowIndex = null;
        _preloadAdjacentImages(_currentPageIndex);
      }
    } catch (_) {
      // Keep current feed intact if loading the next page fails transiently.
    } finally {
      _isLoadingMorePosts = false;
    }
  }

  void _preloadAdjacentImages(int index) {
    if (!mounted) return;
    final posts = _allPosts;
    final network =
        widget.networkStatusService ?? NetworkStatusService.instance;
    final isMobileData = network.isMobileData;
    final settings = widget.settingsRepository.settings;
    if (network.isOffline ||
        !settings.shouldPreloadAdjacentViewerPosts(
          isMobileData: isMobileData,
        )) {
      _preloadGeneration++;
      _cancelAllWindowPrefetches('DataSaverEnabled');
      return;
    }

    final resolution = settings.effectiveViewerResolution(
      isMobileData: isMobileData,
    );
    final viewportSize = MediaQuery.sizeOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    // Preload right 3 posts and left 2 posts in priority order: +1 first (most
    // likely next swipe), then -1, +2, -2, and +3.
    final targetIndices = <int>[
      index + 1,
      index - 1,
      index + 2,
      index - 2,
      index + 3,
    ];
    final adjacentPosts = <PostSummary>[
      for (final targetIndex in targetIndices)
        if (targetIndex >= 0 && targetIndex < posts.length) posts[targetIndex],
    ];
    _lastPreloadedWindowIndex = index;
    if (adjacentPosts.isEmpty) return;

    final windowIds = {for (final p in adjacentPosts) p.id};
    // Cancel ONLY prefetches for posts that have fallen outside [index-2..index+3],
    // keeping in-flight prefetches for posts still inside the window!
    final outOfWindowIds = _windowPrefetchTokens.keys
        .where((id) => !windowIds.contains(id))
        .toList(growable: false);
    for (final staleId in outOfWindowIds) {
      _windowPrefetchTokens.remove(staleId)?.cancel('LeftPreloadWindow');
    }

    final generation = ++_preloadGeneration;

    // 1. Staggered sequential image precaching (1 image at a time, yielding
    //    between frames and pausing whenever the user starts swiping) so
    //    Android's raster/codec thread never stalls on a 4-image decode burst.
    unawaited(
      _runStaggeredImagePrecache(
        generation: generation,
        adjacentPosts: adjacentPosts,
        resolution: resolution,
        viewportSize: viewportSize,
        dpr: dpr,
      ),
    );

    // 2. Preload ALL Post View info for right 3 + left 1 (PostDetail, uploader
    //    names, related parent/child posts, pools, flags, staff disapprovals,
    //    active notes, comments, AND algorithm suggestions) and silently
    //    hydrate controller + notes caches once ready.
    final account = widget.accountRepository.activeAccount;
    if (account != null) {
      unawaited(
        _runAdjacentInfoPreload(
          generation: generation,
          account: account,
          adjacentPosts: adjacentPosts,
        ),
      );
    }
  }

  Future<void> _runStaggeredImagePrecache({
    required int generation,
    required List<PostSummary> adjacentPosts,
    required ImageResolution resolution,
    required Size viewportSize,
    required double dpr,
  }) async {
    for (final post in adjacentPosts) {
      if (!mounted || generation != _preloadGeneration) return;
      await _waitUntilScrollIdle();
      if (!mounted || generation != _preloadGeneration) return;
      if (post.isVideo || post.isSwf) continue;

      final detail = _controller.detailFor(post.id);
      final url = detail != null
          ? detail.toSummary().viewerUrlFor(resolution)
          : post.viewerUrlFor(resolution);
      if (url == null || url.isEmpty) continue;

      final cacheWidth = computeViewerDecodeWidth(
        fileExt: detail?.fileExt ?? post.fileExt,
        naturalWidth: detail?.width ?? post.width,
        viewportSize: viewportSize,
        devicePixelRatio: dpr,
        zoomed: false,
      );
      final cacheKey = '$url|${cacheWidth ?? 'full'}';
      if (_precachedUrls.remove(cacheKey)) {
        _precachedUrls.add(cacheKey);
        continue;
      }
      _precachedUrls.add(cacheKey);
      while (_precachedUrls.length > _maxPrecachedUrls) {
        _precachedUrls.remove(_precachedUrls.first);
      }

      try {
        await precacheImage(
          CachedPostImage.providerFor(
            url,
            cacheWidth: cacheWidth,
            priority: ImageFetchPriority.low,
          ),
          context,
          onError: (_, _) {
            _precachedUrls.remove(cacheKey);
          },
        );
      } catch (_) {
        _precachedUrls.remove(cacheKey);
      }

      if (!mounted || generation != _preloadGeneration) return;
      // Yield a frame + short cancellable breather before decoding the next
      // adjacent image so touch input & swipe animations stay uncontested.
      await SchedulerBinding.instance.endOfFrame;
      if (!mounted || generation != _preloadGeneration) return;
      await _waitStaggerImageDelay();
    }
  }

  Future<void> _runAdjacentInfoPreload({
    required int generation,
    required SiteAccount account,
    required List<PostSummary> adjacentPosts,
  }) async {
    // Synchronously hydrate anything already in PostViewCache first.
    final windowIds = [for (final p in adjacentPosts) p.id];
    _controller.hydrateCachedPosts(windowIds, notify: !_isPageViewScrolling);
    var notesHydrated = false;
    for (final post in adjacentPosts) {
      if (!_fetchedNotesPostIds.contains(post.id) &&
          PostViewCache.instance.containsNotes(account, post.id)) {
        _hydrateCachedNotesForPost(post.id);
        notesHydrated = true;
      }
    }
    if (notesHydrated && !_isPageViewScrolling && mounted) {
      _notesUiNotifier.notify();
    }

    // Fetch ONLY missing metadata & comments for posts in [index-2..index+3].
    // Posts whose info was already cached on main menus are used directly with
    // zero extra network requests.
    final canApprovePosts = _currentPermissions.canApprovePosts;
    final toPrefetch = <PostSummary>[];
    for (final post in adjacentPosts) {
      if (_windowPrefetchTokens.containsKey(post.id)) continue;
      if (PostViewPrefetcher.isPostInfoCached(
        account: account,
        post: post,
        canApprovePosts: canApprovePosts,
        includeComments: true,
      )) {
        _prefetchedWindowPostIds.add(post.id);
        continue;
      }
      if (!_prefetchedWindowPostIds.contains(post.id)) {
        toPrefetch.add(post);
      }
    }

    if (toPrefetch.isNotEmpty) {
      final token = CancelToken();
      for (final post in toPrefetch) {
        _windowPrefetchTokens[post.id] = token;
      }
      try {
        await PostViewPrefetcher(widget.apiClient).prefetchForPosts(
          account: account,
          posts: toPrefetch,
          canApprovePosts: _currentPermissions.canApprovePosts,
          includeComments: true,
          cancelToken: token,
        );
        if (!token.isCancelled) {
          for (final post in toPrefetch) {
            _prefetchedWindowPostIds.add(post.id);
          }
        }
      } catch (_) {
        // Non-fatal background prefetch error.
      } finally {
        for (final post in toPrefetch) {
          if (identical(_windowPrefetchTokens[post.id], token)) {
            _windowPrefetchTokens.remove(post.id);
          }
        }
      }

      if (!mounted || token.isCancelled) return;
      await _waitUntilScrollIdle();
      if (!mounted) return;

      // Hydrate newly prefetched details, uploader names, related posts, and
      // notes into controller & state so swiping shows all info on Frame 0!
      _controller.hydrateCachedPosts([
        for (final p in toPrefetch) p.id,
      ], notify: !_isPageViewScrolling);
      var anyNewNotes = false;
      for (final post in toPrefetch) {
        if (!_fetchedNotesPostIds.contains(post.id) &&
            PostViewCache.instance.containsNotes(account, post.id)) {
          _hydrateCachedNotesForPost(post.id);
          anyNewNotes = true;
        }
      }
      if (anyNewNotes && !_isPageViewScrolling && mounted) {
        _notesUiNotifier.notify();
      }
    }
    // Intentionally do NOT prefetch FeedEngine.fetchPostSuggestions for
    // adjacent posts here: building the taste profile + parsing & MMR-ranking
    // suggestion batches on the UI isolate causes swipe jank, while the
    // "Suggested for you" strip sits at the bottom of the lazy scroll view and
    // loads cleanly on demand only when the user actually scrolls down to it.
  }

  bool _postHasNoteIndicators(PostDetail detail) =>
      PostViewPrefetcher.postHasNoteIndicators(detail);

  void _maybeFetchNotesForPost(int postId) {
    _hydrateCachedNotesForPost(postId);
    if (_fetchedNotesPostIds.contains(postId) ||
        _loadingNotesPostIds.contains(postId)) {
      return;
    }
    final detail = _controller.detailFor(postId);
    if (detail == null || detail.isVideo || detail.isSwf) return;
    if (!_postHasNoteIndicators(detail)) return;
    unawaited(_fetchNotesForPost(postId));
  }

  Future<List<PostNoteItem>> _fetchNotesForPost(
    int postId, {
    bool force = false,
  }) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) return _notesByPostId[postId] ?? const [];
    if (!force && _fetchedNotesPostIds.contains(postId)) {
      return _notesByPostId[postId] ?? const [];
    }
    if (_loadingNotesPostIds.contains(postId)) {
      return _notesByPostId[postId] ?? const [];
    }

    _notesCancelTokens[postId]?.cancel('Reload notes');
    final token = CancelToken();
    _notesCancelTokens[postId] = token;
    _loadingNotesPostIds.add(postId);

    try {
      final fetched = await PostNotesApi(widget.apiClient).fetchPostNotes(
        account: account,
        postId: postId,
        activeOnly: true,
        cancelToken: token,
      );
      PostViewCache.instance.putNotes(account, postId, fetched);
      if (!mounted || token.isCancelled) return const [];
      _storeNotes(postId, fetched);
      _notesUiNotifier.notify();
      return fetched;
    } catch (_) {
      return _notesByPostId[postId] ?? const [];
    } finally {
      _loadingNotesPostIds.remove(postId);
      if (identical(_notesCancelTokens[postId], token)) {
        _notesCancelTokens.remove(postId);
      }
    }
  }

  Future<void> _handleNoteMovedOrResized(
    PostNoteItem note,
    int x,
    int y,
    int width,
    int height,
  ) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) {
      _handleActionOutcome(
        const PostActionOutcome(
          PostActionStatus.requiresAuth,
          message: 'Sign in to move or resize notes.',
        ),
      );
      return;
    }
    final previous = List<PostNoteItem>.of(
      _notesByPostId[note.postId] ?? const [],
    );
    final updated = [
      for (final item in previous)
        if (item.id == note.id)
          item.copyWith(x: x, y: y, width: width, height: height)
        else
          item,
    ];
    _storeNotes(note.postId, updated);
    _notesUiNotifier.notify();
    PostViewCache.instance.putNotes(account, note.postId, updated);
    try {
      await PostNotesApi(widget.apiClient).updateNote(
        account: account,
        noteId: note.id,
        x: x,
        y: y,
        width: width,
        height: height,
      );
    } on ApiException catch (error) {
      PostViewCache.instance.putNotes(account, note.postId, previous);
      if (!mounted) return;
      _storeNotes(note.postId, previous);
      _notesUiNotifier.notify();
      _showSnackBar(error.message);
    }
  }

  void _goToIndex(int targetIndex) {
    if (targetIndex < 0 || targetIndex >= _allPosts.length) return;
    if (!_viewerFocusNode.hasPrimaryFocus) {
      _viewerFocusNode.requestFocus();
    }
    final generation = ++_programmaticNavGeneration;
    _pageSettleTimer?.cancel();
    _pageSettleTimer = null;
    _commitPendingAfterScroll = false;
    unawaited(
      _pageController
          .animateToPage(
            targetIndex,
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
          )
          .whenComplete(() {
            if (!mounted) return;
            if (generation != _programmaticNavGeneration) return;
            if (_isPageViewScrolling) {
              _commitPendingAfterScroll = true;
              return;
            }
            if (_activePageIndexNotifier.value == targetIndex) {
              _commitSettledPage(targetIndex);
            }
          }),
    );
  }

  void _handleMediaScrollSwitch(int delta) {
    if (!mounted || _isMediaZoomed || _isMediaZoomedNotifier.value) return;
    final target = _currentPageIndex + delta;
    if (target < 0 || target >= _allPosts.length) return;
    if (!_scrollSwitchCooldown.tryAcquire()) return;
    _goToIndex(target);
  }

  List<FullscreenMediaItem> _buildFullscreenMediaItems() {
    final settings = widget.settingsRepository.settings;
    final isMobileData =
        (widget.networkStatusService ?? NetworkStatusService.instance)
            .isMobileData;
    final resolution = settings.effectiveViewerResolution(
      isMobileData: isMobileData,
    );
    final gridResolution = settings.effectiveGridResolution(
      isMobileData: isMobileData,
    );

    return [
      for (final post in _controller.posts)
        _buildFullscreenMediaItem(
          post: post,
          detail: _controller.detailFor(post.id),
          resolution: resolution,
          gridResolution: gridResolution,
        ),
    ];
  }

  FullscreenMediaItem _buildFullscreenMediaItem({
    required PostSummary post,
    required PostDetail? detail,
    required ImageResolution resolution,
    required ImageResolution gridResolution,
  }) {
    final w = detail?.width ?? post.width;
    final h = detail?.height ?? post.height;
    final aspectRatio = (w > 0 && h > 0)
        ? (w / h).clamp(0.45, 2.6).toDouble()
        : 16 / 9;
    final canDownload = (detail?.fileUrl ?? post.fileUrl) != null;
    final isSwf = detail?.isSwf ?? post.isSwf;
    final isVideo = detail?.isVideo ?? post.isVideo;
    final thumbUrl =
        post.thumbnailUrlFor(gridResolution) ??
        post.thumbnailUrlFor(ImageResolution.sample);

    Widget buildThumb(BuildContext _) => CachedPostImage(
      url: thumbUrl!,
      fit: BoxFit.contain,
      showProgressIndicator: false,
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    );

    if (isSwf) {
      return FullscreenMediaItem(
        id: post.id,
        title: '#${post.id}',
        kind: FullscreenMediaKind.swf,
        thumbnailBuilder: thumbUrl != null ? buildThumb : null,
        aspectRatio: aspectRatio,
        canDownload: canDownload,
      );
    }

    if (isVideo) {
      return FullscreenMediaItem(
        id: post.id,
        title: '#${post.id}',
        kind: FullscreenMediaKind.video,
        thumbnailBuilder: thumbUrl != null ? buildThumb : null,
        aspectRatio: aspectRatio,
        canDownload: canDownload,
        duration: detail?.duration ?? post.duration,
      );
    }

    final imageUrl = detail != null
        ? detail.toSummary().viewerUrlFor(resolution)
        : post.viewerUrlFor(resolution);
    if (imageUrl == null) {
      return FullscreenMediaItem(
        id: post.id,
        title: '#${post.id}',
        kind: FullscreenMediaKind.unavailable,
        aspectRatio: aspectRatio,
        canDownload: canDownload,
      );
    }

    final gridPlaceholderUrl = post.thumbnailUrlFor(gridResolution);
    final effectivePlaceholderUrl =
        (gridResolution == resolution || gridPlaceholderUrl == imageUrl)
        ? null
        : gridPlaceholderUrl;

    return FullscreenMediaItem(
      id: post.id,
      title: '#${post.id}',
      kind: FullscreenMediaKind.image,
      aspectRatio: aspectRatio,
      canDownload: canDownload,
      imageBuilder: (_) => CachedPostImage(
        url: imageUrl,
        placeholderUrl: effectivePlaceholderUrl,
        fit: BoxFit.contain,
        showProgressIndicator: true,
        errorBuilder: (_, _, _) => const Center(
          child: Icon(
            Icons.broken_image_outlined,
            size: 42,
            color: Colors.white54,
          ),
        ),
      ),
    );
  }

  Future<void> _openFullscreenGalleryForPost(
    int postId, {
    required bool autoRotateIfWidescreen,
  }) async {
    final items = _buildFullscreenMediaItems();
    if (items.isEmpty) return;
    final idx = _controller.posts.indexWhere((p) => p.id == postId);
    final startIndex = (idx >= 0 ? idx : _currentPageIndex).clamp(
      0,
      items.length - 1,
    );
    var lastViewedIndex = startIndex;

    final returnedIndex = await Navigator.of(context).push<int>(
      PageRouteBuilder<int>(
        opaque: autoRotateIfWidescreen,
        transitionDuration: const Duration(milliseconds: 180),
        reverseTransitionDuration: Duration(
          milliseconds: autoRotateIfWidescreen ? 100 : 180,
        ),
        pageBuilder: (_, _, _) => FullscreenImageViewer.gallery(
          items: items,
          initialIndex: startIndex,
          itemsListenable: _controller,
          itemsBuilder: _buildFullscreenMediaItems,
          aspectRatio: items[startIndex].aspectRatio,
          autoRotateIfWidescreen: autoRotateIfWidescreen,
          scrollSwitchCooldown: widget.scrollSwitchCooldown,
          scrollSwitchClock: widget.scrollSwitchClock,
          onDownloadItem: (_, item) => unawaited(_handleDownload(item.id)),
          onPageChanged: (newIndex) {
            lastViewedIndex = newIndex;
            unawaited(_maybeLoadMorePosts(newIndex));
          },
        ),
        transitionsBuilder: (_, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );

    if (!mounted) return;
    final finalIndex = returnedIndex ?? lastViewedIndex;
    if (finalIndex >= 0 && finalIndex < _controller.posts.length) {
      if (finalIndex != _currentPageIndex) {
        if (_pageController.hasClients) {
          _pageController.jumpToPage(finalIndex);
        }
        if (_activePageIndexNotifier.value != finalIndex) {
          _handlePageChanged(finalIndex);
        }
        _commitSettledPage(finalIndex);
      }
      unawaited(_maybeLoadMorePosts(finalIndex));
    }
  }

  Future<void> _copyToClipboard(String label, String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    _showSnackBar('$label copied');
  }

  Future<void> _handleSharePost(int postId) async {
    final idx = _controller.posts.indexWhere((p) => p.id == postId);
    final summary = idx >= 0 ? _controller.posts[idx] : _controller.currentPost;
    final detail = _controller.detailFor(postId) ?? summary.preloadedDetail;
    final url = _controller.postUrlFor(postId);

    final result = await showPostShareSheet(
      context: context,
      summary: summary,
      detail: detail,
      postUrl: url,
      shareService: widget.shareService,
      mediaShareService: widget.mediaShareService,
    );
    if (!mounted || result == null) return;
    _showSnackBar(result.message);
  }

  void _handleTagSearchNavigation(String query) {
    if (widget.onTagSelected != null) {
      widget.onTagSelected!(query);
    } else {
      _applySearchQueryMutation(query, 'Searching "$query"');
    }
  }

  void _openWikiArticle(String title) {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => WikiArticleDetailScreen(
          accountRepository: widget.accountRepository,
          apiClient: widget.apiClient,
          title: trimmed,
          permissions: _currentPermissions,
          onSearchTagQuery: _handleTagSearchNavigation,
          onOpenPostId: _openPostById,
          onOpenUserName: (name) => _openUserProfile(name, null),
          onOpenWiki: _openWikiArticle,
        ),
      ),
    );
  }

  Future<void> _openArtistProfile(String artistName) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) return;
    await showArtistProfileSheet(
      context: context,
      apiClient: widget.apiClient,
      account: account,
      idOrName: artistName,
      isStaff: _currentPermissions.isStaff,
      isAdmin: _currentPermissions.isAdmin,
      onSearchPosts: _handleTagSearchNavigation,
      onOpenWiki: _openWikiArticle,
      onOpenPostId: _openPostById,
      onOpenUserProfile: (userId) => _openUserProfile('$userId', userId),
      onOpenUserName: (name) => _openUserProfile(name, null),
      onOpenExternalUrl: widget.urlLauncher,
    );
  }

  void _openUserProfile(String idOrName, int? userId) {
    final account = widget.accountRepository.activeAccount;
    if (account == null) return;
    final target = idOrName.trim().isNotEmpty
        ? idOrName.trim()
        : (userId != null ? '$userId' : '');
    if (target.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => UserProfileScreen(
          idOrName: target,
          account: account,
          apiClient: widget.apiClient,
          onSearchTagQuery: _handleTagSearchNavigation,
          onOpenPost: _openPostById,
          onOpenPool: _openPoolById,
          onOpenWiki: _openWikiArticle,
          onOpenUser: (next) => _openUserProfile(next, null),
        ),
      ),
    );
  }

  void _openPool(PoolDetailItem pool) {
    final summary = PoolSummary(
      id: pool.id,
      name: pool.name,
      description: pool.description,
      category: pool.category,
      isActive: pool.isActive,
      postIds: pool.postIds,
      postCount: pool.postCount,
      creatorName: pool.creatorName,
      createdAt: pool.createdAt,
      updatedAt: pool.updatedAt,
    );
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PoolDetailScreen(
          initialPool: summary,
          accountRepository: widget.accountRepository,
          settingsRepository: widget.settingsRepository,
          apiClient: widget.apiClient,
          onSearchTagQuery: _handleTagSearchNavigation,
        ),
      ),
    );
  }

  void _openPoolById(int poolId) {
    if (poolId <= 0) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PoolDetailScreen(
          initialPool: PoolSummary(id: poolId, name: 'Pool #$poolId'),
          accountRepository: widget.accountRepository,
          settingsRepository: widget.settingsRepository,
          apiClient: widget.apiClient,
          onSearchTagQuery: _handleTagSearchNavigation,
        ),
      ),
    );
  }

  Future<void> _openPostById(int postId) async {
    if (postId <= 0) return;
    final existingIdx = _allPosts.indexWhere((post) => post.id == postId);
    if (existingIdx >= 0) {
      _goToIndex(existingIdx);
      return;
    }
    final account = widget.accountRepository.activeAccount;
    if (account == null) return;
    try {
      final detail = await widget.apiClient.fetchPostDetail(
        account: account,
        postId: postId,
      );
      if (!mounted) return;
      _openRelatedPost(detail.toSummary());
    } on ApiException catch (error) {
      if (!mounted) return;
      _showSnackBar(error.message);
    }
  }

  void _openSuggestedPost(List<PostSummary> suggestions, int index) {
    if (suggestions.isEmpty) return;
    final safeIndex = index.clamp(0, suggestions.length - 1);
    Navigator.of(context).push(
      PostViewerScreen.buildRoute(
        builder: (_) => PostViewerScreen(
          posts: suggestions,
          initialIndex: safeIndex,
          accountRepository: widget.accountRepository,
          settingsRepository: widget.settingsRepository,
          apiClient: widget.apiClient,
          downloadService: widget.downloadService,
          postDownloadQueue: widget.postDownloadQueue,
          storageService: widget.storageService,
          aiTaggerService: widget.aiTaggerService,
          videoPlayerBuilder: widget.videoPlayerBuilder,
          urlLauncher: widget.urlLauncher,
          permissionsController: widget.permissionsController,
          tagDatabaseRepository: widget.tagDatabaseRepository,
          tagAutocompleteService: widget.tagAutocompleteService,
          followedTagsRepository: widget.followedTagsRepository,
          viewHistoryRepository: widget.viewHistoryRepository,
          userSignalStore: widget.userSignalStore,
          feedEngine: widget.feedEngine,
          networkStatusService: widget.networkStatusService,
          currentSearchQuery: _activeSearchQuery,
          onPostUpdated: widget.onPostUpdated,
          onTagSelected: widget.onTagSelected,
          onSearchQueryChanged: widget.onSearchQueryChanged,
        ),
      ),
    );
  }

  void _openSimilarPost(PostSummary post, List<PostSummary> allMatches) {
    final list = allMatches.isNotEmpty ? allMatches : [post];
    final idx = list.indexWhere((p) => p.id == post.id);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PostViewerScreen(
          posts: list,
          initialIndex: idx >= 0 ? idx : 0,
          accountRepository: widget.accountRepository,
          settingsRepository: widget.settingsRepository,
          apiClient: widget.apiClient,
          downloadService: widget.downloadService,
          postDownloadQueue: widget.postDownloadQueue,
          storageService: widget.storageService,
          aiTaggerService: widget.aiTaggerService,
          videoPlayerBuilder: widget.videoPlayerBuilder,
          urlLauncher: widget.urlLauncher,
          permissionsController: widget.permissionsController,
          tagDatabaseRepository: widget.tagDatabaseRepository,
          tagAutocompleteService: widget.tagAutocompleteService,
          followedTagsRepository: widget.followedTagsRepository,
          viewHistoryRepository: widget.viewHistoryRepository,
          userSignalStore: widget.userSignalStore,
          feedEngine: widget.feedEngine,
          networkStatusService: widget.networkStatusService,
          currentSearchQuery: _activeSearchQuery,
          onPostUpdated: widget.onPostUpdated,
          onTagSelected: widget.onTagSelected,
          onSearchQueryChanged: widget.onSearchQueryChanged,
        ),
      ),
    );
  }

  Future<void> _handleReverseSearch(int postId) async {
    final detail = _controller.detailFor(postId);
    final summary = _allPosts.firstWhere(
      (p) => p.id == postId,
      orElse: () => _currentPost,
    );
    final previewUrl =
        summary.preferredThumbnailUrl ??
        detail?.previewWebp ??
        detail?.previewUrl ??
        detail?.sampleUrl ??
        summary.sampleUrl;
    final md5 = detail?.md5;
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReverseImageSearchScreen(
          accountRepository: widget.accountRepository,
          apiClient: widget.apiClient,
          storageService: _storageService,
          initialPostId: postId,
          initialHash: md5,
          initialPreviewUrl: previewUrl,
          autoSearchInitial: true,
          onOpenPost: _openSimilarPost,
        ),
      ),
    );
  }

  void _handleTagDoubleTap(String tag) {
    final trimmed = tag.trim();
    if (trimmed.isEmpty) return;
    HapticFeedback.lightImpact();
    if (SearchQueryTagEditor.containsTag(_activeSearchQuery, trimmed)) {
      _showSnackBar('"$trimmed" is already in your search');
      return;
    }
    final next = SearchQueryTagEditor.addTag(_activeSearchQuery, trimmed);
    _applySearchQueryMutation(next, 'Added "$trimmed" to search');
  }

  Future<void> _handleSaveToSet(int postId) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) {
      _handleActionOutcome(
        const PostActionOutcome(
          PostActionStatus.requiresAuth,
          message: 'Sign in to save posts to sets.',
        ),
      );
      return;
    }
    await showSaveToSetSheet(
      context: context,
      apiClient: widget.apiClient,
      account: account,
      postIds: [postId],
    );
  }

  Future<void> _handleAddToPool(int postId) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) {
      _handleActionOutcome(
        const PostActionOutcome(
          PostActionStatus.requiresAuth,
          message: 'Sign in to add posts to pools.',
        ),
      );
      return;
    }
    final detail = _controller.detailFor(postId);
    final added = await showAddToPoolSheet(
      context: context,
      apiClient: widget.apiClient,
      account: account,
      postId: postId,
      existingPoolIds: detail?.poolIds.toSet() ?? const {},
    );
    if (added != null && mounted) {
      _showSnackBar('Added Post #$postId to "${added.displayName}".');
      await _controller.loadPost(postId, forceRefresh: true);
    }
  }

  Future<void> _handleOpenNotesManager(int postId) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) return;
    final detail = _controller.detailFor(postId);
    final summary = _allPosts.firstWhere(
      (p) => p.id == postId,
      orElse: () => _currentPost,
    );
    final notes = _fetchedNotesPostIds.contains(postId)
        ? (_notesByPostId[postId] ?? const <PostNoteItem>[])
        : await _fetchNotesForPost(postId, force: true);
    if (!mounted) return;
    final allTags = <String>{
      if (detail != null)
        for (final list in detail.tagsByCategory.values) ...list,
    };
    await showPostNotesManagerSheet(
      context: context,
      api: PostNotesApi(widget.apiClient),
      account: account,
      postId: postId,
      imageWidth: detail?.width ?? summary.width,
      imageHeight: detail?.height ?? summary.height,
      notes: notes,
      parentPostId: detail?.parentId,
      isNoteLocked: detail?.isNoteLocked ?? false,
      showNotes: _showNotes,
      comicReadingMode: _comicReadingMode,
      isEditing: _isEditingNotes,
      initialTranslationCheck: allTags.contains('check_translation'),
      initialPartiallyTranslated: allTags.contains('partially_translated'),
      onToggleShowNotes: (value) {
        if (!mounted) return;
        _showNotes = value;
        _notesUiNotifier.notify();
      },
      onToggleComicReadingMode: (value) {
        if (!mounted) return;
        _comicReadingMode = value;
        _notesUiNotifier.notify();
      },
      onToggleEditing: (value) {
        if (!mounted) return;
        _isEditingNotes = value;
        if (value) _showNotes = true;
        _notesUiNotifier.notify();
      },
      onNotesChanged: (nextNotes) {
        if (!mounted) return;
        _storeNotes(postId, nextNotes);
        _notesUiNotifier.notify();
      },
      onSelectNote: (note) {
        if (!mounted) return;
        _selectedNoteId = note?.id;
        _notesUiNotifier.notify();
      },
      onTranslationStatusSaved: (_, _) {
        unawaited(_controller.loadPost(postId, forceRefresh: true));
      },
    );
  }

  Future<void> _handleOpenVersions(int postId) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) return;
    await showPostVersionsSheet(
      context: context,
      apiClient: widget.apiClient,
      account: account,
      postId: postId,
      isAdmin: _currentPermissions.isAdmin,
      onTapTag: _handleTagSearchNavigation,
      onOpenPostId: _openPostById,
      onOpenUser: (username) => _openUserProfile(username, null),
      onPostMutated: () {
        unawaited(_controller.loadPost(postId, forceRefresh: true));
      },
    );
  }

  Future<void> _handleOpenReplacements(int postId) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) return;
    final detail = _controller.detailFor(postId);
    final summary = _allPosts.firstWhere(
      (p) => p.id == postId,
      orElse: () => _currentPost,
    );
    await showPostReplacementsSheet(
      context: context,
      apiClient: widget.apiClient,
      account: account,
      postId: postId,
      storageService: _storageService,
      currentPostImageUrl:
          detail?.sampleUrl ??
          detail?.fileUrl ??
          summary.sampleUrl ??
          summary.fileUrl,
      currentPostWidth: detail?.width ?? summary.width,
      currentPostHeight: detail?.height ?? summary.height,
      currentPostFileSize: detail?.fileSize,
      currentPostFileExt: detail?.fileExt ?? summary.fileExt,
      onReplacementSubmitted: () {
        unawaited(_controller.loadPost(postId, forceRefresh: true));
      },
    );
  }

  Future<void> _handleFlagPost(int postId) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) {
      _handleActionOutcome(
        const PostActionOutcome(
          PostActionStatus.requiresAuth,
          message: 'Sign in to flag posts.',
        ),
      );
      return;
    }
    final detail = _controller.detailFor(postId);
    final created = await showFlagPostSheet(
      context: context,
      apiClient: widget.apiClient,
      account: account,
      postId: postId,
      initialParentId: detail?.parentId,
    );
    if (created != null && mounted) {
      _showSnackBar('Post #$postId flagged for review.');
      await _controller.loadPost(postId, forceRefresh: true);
    }
  }

  void _handleOpenAppeals() {
    final account = widget.accountRepository.activeAccount;
    if (account == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AppealsScreen(
          apiClient: widget.apiClient,
          account: account,
          isJanitorPlus: _currentPermissions.isJanitorPlus,
          onOpenPostId: _openPostById,
          onOpenUser: (username) => _openUserProfile(username, null),
        ),
      ),
    );
  }

  Future<void> _handleOpenFavoriters(int postId) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) return;
    final detail = _controller.detailFor(postId);
    final summary = _allPosts.firstWhere(
      (p) => p.id == postId,
      orElse: () => _currentPost,
    );
    await showPostFavoritersSheet(
      context: context,
      apiClient: widget.apiClient,
      account: account,
      postId: postId,
      totalFavCount: detail?.favCount ?? summary.favCount,
      onOpenUser: (user) => _openUserProfile(user.name, user.id),
      onSearchFavorites: _handleTagSearchNavigation,
    );
  }

  Future<void> _handleSetAsAvatar(int postId) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) {
      _handleActionOutcome(
        const PostActionOutcome(
          PostActionStatus.requiresAuth,
          message: 'Sign in to set your profile avatar.',
        ),
      );
      return;
    }
    final detail = _controller.detailFor(postId);
    final summary = _allPosts.firstWhere(
      (p) => p.id == postId,
      orElse: () => _currentPost,
    );
    final imageUrl =
        detail?.sampleUrl ??
        detail?.fileUrl ??
        summary.sampleUrl ??
        summary.fileUrl ??
        summary.previewUrl;
    if (imageUrl == null || imageUrl.isEmpty) {
      _showSnackBar('No image available to crop for avatar.');
      return;
    }
    final result = await showAvatarCropperSheet(
      context: context,
      account: account,
      apiClient: widget.apiClient,
      postId: postId,
      imageUrl: imageUrl,
      imageWidth: detail?.width ?? summary.width,
      imageHeight: detail?.height ?? summary.height,
      userId: _currentPermissions.userId,
      userIdOrName: account.username,
    );
    if (result != null && mounted) {
      _showSnackBar('Profile avatar updated.');
    }
  }

  Future<void> _handleOpenMoreStaffActions(int postId) async {
    final account = widget.accountRepository.activeAccount;
    final detail = _controller.detailFor(postId);
    if (account == null || detail == null) return;
    await showAdvancedPostStaffActionsSheet(
      context,
      post: detail,
      account: account,
      apiClient: widget.apiClient,
      permissions: _currentPermissions,
      onPostMutated: () {
        unawaited(_controller.loadPost(postId, forceRefresh: true));
      },
    );
  }

  PostTagCategory _categoryForTag(PostDetail? detail, String tag) {
    if (detail != null) {
      for (final entry in detail.tagsByCategory.entries) {
        if (entry.value.contains(tag)) return entry.key;
      }
    }
    return PostTagCategory.general;
  }

  Future<void> _handleTagLongPress(int postId, String tag) async {
    final detail = _controller.detailFor(postId);
    final category = _categoryForTag(detail, tag);
    final followedRepo = widget.followedTagsRepository;
    final isFollowing = followedRepo?.isFollowing(tag) ?? false;
    final followSubtitle = followedRepo == null
        ? null
        : (followedRepo.isUsingServerSync ? 'Server-synced' : 'Local');
    final isQuickEditTag = widget.settingsRepository.settings.quickEditTags
        .contains(tag.trim().toLowerCase());

    final action = await showPostTagActionsSheet(
      context: context,
      tag: tag,
      category: category,
      currentSearchQuery: _activeSearchQuery,
      isFollowing: isFollowing,
      canFollow: followedRepo != null,
      followSubtitle: followSubtitle,
      isQuickEditTag: isQuickEditTag,
    );
    if (action == null || !mounted) return;

    switch (action) {
      case PostTagAction.addToSearch:
        final next = SearchQueryTagEditor.addTag(_activeSearchQuery, tag);
        _applySearchQueryMutation(next, 'Added "$tag" to search');
      case PostTagAction.removeFromSearch:
        final next = SearchQueryTagEditor.removeTag(_activeSearchQuery, tag);
        _applySearchQueryMutation(next, 'Removed "$tag" from search');
      case PostTagAction.excludeFromSearch:
        final next = SearchQueryTagEditor.excludeTag(_activeSearchQuery, tag);
        _applySearchQueryMutation(next, 'Excluded "-$tag" from search');
      case PostTagAction.removeExclusionFromSearch:
        final next = SearchQueryTagEditor.removeExcludedTag(
          _activeSearchQuery,
          tag,
        );
        _applySearchQueryMutation(next, 'Removed "-$tag" exclusion');
      case PostTagAction.searchOnlyThisTag:
        _handleTagSearchNavigation(tag);
      case PostTagAction.followTag:
        if (followedRepo != null) {
          final feedback = await followedRepo.followTag(
            tag,
            category: category.apiId,
          );
          if (mounted) _showSnackBar(feedback.message);
        }
      case PostTagAction.unfollowTag:
        if (followedRepo != null) {
          final feedback = await followedRepo.unfollowTag(tag);
          if (mounted) _showSnackBar(feedback.message);
        }
      case PostTagAction.addToQuickEditTags:
      case PostTagAction.removeFromQuickEditTags:
        final added = await widget.settingsRepository.toggleQuickEditTag(tag);
        if (mounted) {
          _showSnackBar(
            added
                ? 'Added "$tag" to Edit Tags quick-add'
                : 'Removed "$tag" from Edit Tags quick-add',
          );
        }
      case PostTagAction.copyTag:
        await _copyToClipboard('Tag', tag);
      case PostTagAction.openWiki:
        _openWikiArticle(tag);
      case PostTagAction.searchTrend:
        final account = widget.accountRepository.activeAccount;
        if (account != null) {
          await showTagTrendChartSheet(
            context: context,
            apiClient: widget.apiClient,
            account: account,
            tag: tag,
            category: category,
            onSearchTag: _handleTagSearchNavigation,
            onFollowTag: followedRepo == null
                ? null
                : (t) async {
                    final feedback = await followedRepo.followTag(
                      t,
                      category: category.apiId,
                    );
                    if (mounted) _showSnackBar(feedback.message);
                  },
          );
        }
      case PostTagAction.editCategory:
        await _handleEditTagCategories(postId);
      case PostTagAction.artistProfile:
        await _openArtistProfile(tag);
    }
  }

  void _applySearchQueryMutation(String nextQuery, String message) {
    _activeSearchQuery = nextQuery;
    widget.onSearchQueryChanged?.call(nextQuery);
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          action: widget.onSearchQueryChanged != null
              ? SnackBarAction(
                  label: 'View',
                  onPressed: () {
                    if (mounted) {
                      Navigator.of(context).popUntil((route) => route.isFirst);
                    }
                  },
                )
              : null,
        ),
      );
  }

  Future<void> _openExternalUrl(String rawUrl) async {
    final uri = NetworkSecurity.parseLaunchableHttpUrl(rawUrl);
    if (uri == null) return;
    final launcher =
        widget.urlLauncher ??
        (target) => launchUrl(target, mode: LaunchMode.externalApplication);
    final launched = await launcher(uri);
    if (!launched && mounted) {
      _showSnackBar('Could not open link');
    }
  }

  Future<void> _handleVote(int postId, int direction) async {
    final outcome = await _controller.vote(postId, direction);
    if (!mounted) return;
    _handleActionOutcome(outcome);
  }

  Future<void> _handleToggleFavorite(int postId) async {
    final settings = widget.settingsRepository.settings;
    final outcome = await _controller.toggleFavorite(
      postId,
      upvoteOnFavorite: settings.upvoteOnFavorite,
      downloadOnFavorite: settings.downloadOnFavorite,
    );
    if (!mounted) return;
    _handleActionOutcome(outcome);
  }

  Future<void> _handleDownload(int postId) async {
    final outcome = await _controller.downloadPost(postId);
    if (!mounted) return;
    if (outcome.message != null) {
      _showSnackBar(outcome.message!);
    }
  }

  Future<void> _handleDoubleTap(int postId) async {
    final settings = widget.settingsRepository.settings;
    final action = settings.doubleTapAction;
    if (action == DoubleTapAction.none) return;
    HapticFeedback.lightImpact();

    switch (action) {
      case DoubleTapAction.favorite:
        final outcome = await _controller.toggleFavorite(
          postId,
          upvoteOnFavorite: settings.upvoteOnFavorite,
          downloadOnFavorite: settings.downloadOnFavorite,
        );
        if (!mounted) return;
        if (outcome.status == PostActionStatus.ok && outcome.message != null) {
          _showSnackBar(outcome.message!);
        } else {
          _handleActionOutcome(outcome);
        }
      case DoubleTapAction.upvote:
        final outcome = await _controller.vote(postId, 1);
        if (!mounted) return;
        if (outcome.status == PostActionStatus.ok) {
          final ourVote = _controller.ourVoteFor(postId);
          _showSnackBar(ourVote == 1 ? 'Upvoted' : 'Upvote removed');
        } else {
          _handleActionOutcome(outcome);
        }
      case DoubleTapAction.downvote:
        final outcome = await _controller.vote(postId, -1);
        if (!mounted) return;
        if (outcome.status == PostActionStatus.ok) {
          final ourVote = _controller.ourVoteFor(postId);
          _showSnackBar(ourVote == -1 ? 'Downvoted' : 'Downvote removed');
        } else {
          _handleActionOutcome(outcome);
        }
      case DoubleTapAction.download:
        await _handleDownload(postId);
      case DoubleTapAction.none:
        break;
    }
  }

  UserPermissions get _currentPermissions =>
      widget.permissionsController?.permissions ??
      const UserPermissions.anonymous();

  TagAutocompleteService get _autocompleteService =>
      widget.tagAutocompleteService ??
      TagAutocompleteService(
        apiClient: widget.apiClient,
        tagDatabaseRepository: widget.tagDatabaseRepository,
      );

  Future<void> _handleEditPost(int postId) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) {
      _handleActionOutcome(
        const PostActionOutcome(
          PostActionStatus.requiresAuth,
          message: 'Sign in to edit posts.',
        ),
      );
      return;
    }

    var detail = _controller.detailFor(postId);
    if (detail == null) {
      await _controller.loadPost(postId);
      if (!mounted) return;
      detail = _controller.detailFor(postId);
      if (detail == null) {
        _showSnackBar('Post details are still loading. Please try again.');
        return;
      }
    }

    final postNotes = _notesByPostId[postId] ?? const <PostNoteItem>[];
    final isSignedIn = !account.isAnonymous;
    final saved = await showPostEditorSheet(
      context: context,
      detail: detail,
      account: account,
      permissions: _currentPermissions,
      autocompleteService: _autocompleteService,
      apiClient: widget.apiClient,
      aiTaggerService: widget.aiTaggerService,
      settingsRepository: widget.settingsRepository,
      tagDatabaseRepository: widget.tagDatabaseRepository,
      onOpenNotesManager: () => _handleOpenNotesManager(postId),
      notesCount: postNotes.isNotEmpty ? postNotes.length : null,
      onOpenVersions: () => _handleOpenVersions(postId),
      onOpenReplacements: () => _handleOpenReplacements(postId),
      onAddToPool: isSignedIn ? () => _handleAddToPool(postId) : null,
      onFlagPost: isSignedIn ? () => _handleFlagPost(postId) : null,
      onSave: (request) async {
        final outcome = await _controller.updatePost(postId, request);
        if (outcome.status == PostActionStatus.ok) return null;
        return outcome.message ?? 'Could not save changes.';
      },
    );
    if (saved == true && mounted) {
      _showSnackBar('Post updated');
    }
  }

  Future<void> _handleEditTagCategories(int postId) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) {
      _handleActionOutcome(
        const PostActionOutcome(
          PostActionStatus.requiresAuth,
          message: 'Sign in to edit tag categories.',
        ),
      );
      return;
    }

    final detail = _controller.detailFor(postId);
    if (detail == null) return;

    final saved = await showTagCategoryEditorSheet(
      context: context,
      detail: detail,
      permissions: _currentPermissions,
      onLookupTag: (tagName) =>
          widget.apiClient.fetchTagByName(account: account, name: tagName),
      onSaveTagCategory: (tag, newCategory, isLocked) async {
        try {
          await widget.apiClient.updateTagCategory(
            account: account,
            tagId: tag.id,
            category: newCategory,
            isLocked: isLocked,
          );
          await widget.tagDatabaseRepository?.updateLocalTagCategory(
            tag.name,
            newCategory,
          );
          await _controller.loadPost(postId, forceRefresh: true);
          return null;
        } on ApiException catch (error) {
          return error.message;
        }
      },
    );
    if (saved == true && mounted) {
      _showSnackBar('Tag category updated');
    }
  }

  Future<void> _handleApprovePost(int postId) async {
    final outcome = await _controller.approvePost(postId);
    if (!mounted) return;
    if (outcome.status == PostActionStatus.ok && outcome.message != null) {
      _showSnackBar(outcome.message!);
    } else {
      _handleActionOutcome(outcome);
    }
  }

  Future<void> _handleUnapprovePost(int postId) async {
    final outcome = await _controller.unapprovePost(postId);
    if (!mounted) return;
    if (outcome.status == PostActionStatus.ok && outcome.message != null) {
      _showSnackBar(outcome.message!);
    } else {
      _handleActionOutcome(outcome);
    }
  }

  Future<void> _handleDisapprovePost(int postId) async {
    var selectedReason = 'borderline_quality';

    final result = await showDialog<({String reason, String note})>(
      context: context,
      builder: (dialogContext) => DialogControllerScope(
        initialTexts: const [''],
        builder: (ctx, controllers, setDialogState) {
          final messageController = controllers[0];
          return ExpressiveDialog(
            icon: Icons.thumb_down_outlined,
            title: 'Disapprove Post #$postId',
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final option in const [
                        ('borderline_quality', 'Borderline quality'),
                        ('borderline_relevancy', 'Borderline relevancy'),
                        ('other', 'Other'),
                      ])
                        ChoiceChip(
                          label: Text(option.$2),
                          selected: selectedReason == option.$1,
                          onSelected: (selected) {
                            if (selected) {
                              setDialogState(() => selectedReason = option.$1);
                            }
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: messageController,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      labelText: 'Optional note',
                    ),
                    maxLines: 3,
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(
                  dialogContext,
                ).pop((reason: selectedReason, note: messageController.text)),
                child: const Text('Disapprove'),
              ),
            ],
          );
        },
      ),
    );

    if (result == null || !mounted) return;
    final outcome = await _controller.disapprovePost(
      postId,
      result.reason,
      message: result.note,
    );
    if (!mounted) return;
    if (outcome.status == PostActionStatus.ok && outcome.message != null) {
      _showSnackBar(outcome.message!);
    } else {
      _handleActionOutcome(outcome);
    }
  }

  Future<void> _handleDeletePost(int postId) async {
    var moveFavorites = false;
    var copySources = false;
    var copyTags = false;
    String? reasonError;

    final result =
        await showDialog<
          ({String reason, bool moveFavorites, bool copySources, bool copyTags})
        >(
          context: context,
          builder: (dialogContext) => DialogControllerScope(
            initialTexts: const [''],
            builder: (ctx, controllers, setDialogState) {
              final reasonController = controllers[0];
              return ExpressiveDialog(
                icon: Icons.delete_outline_rounded,
                isDestructive: true,
                title: 'Delete Post #$postId?',
                content: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        controller: reasonController,
                        decoration: InputDecoration(
                          border: const OutlineInputBorder(),
                          labelText: 'Deletion reason (required)',
                          errorText: reasonError,
                        ),
                        maxLines: 2,
                      ),
                      const SizedBox(height: 8),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: moveFavorites,
                        onChanged: (v) =>
                            setDialogState(() => moveFavorites = v ?? false),
                        title: const Text('Move favorites to parent'),
                      ),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: copySources,
                        onChanged: (v) =>
                            setDialogState(() => copySources = v ?? false),
                        title: const Text('Copy sources to parent'),
                      ),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: copyTags,
                        onChanged: (v) =>
                            setDialogState(() => copyTags = v ?? false),
                        title: const Text('Copy tags to parent'),
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: Theme.of(ctx).colorScheme.error,
                      foregroundColor: Theme.of(ctx).colorScheme.onError,
                    ),
                    onPressed: () {
                      final trimmed = reasonController.text.trim();
                      if (trimmed.isEmpty) {
                        setDialogState(
                          () => reasonError = 'Please enter a deletion reason.',
                        );
                        return;
                      }
                      Navigator.of(dialogContext).pop((
                        reason: trimmed,
                        moveFavorites: moveFavorites,
                        copySources: copySources,
                        copyTags: copyTags,
                      ));
                    },
                    child: const Text('Delete'),
                  ),
                ],
              );
            },
          ),
        );

    if (result == null || !mounted) return;
    final outcome = await _controller.deletePost(
      postId,
      result.reason,
      moveFavorites: result.moveFavorites,
      copySources: result.copySources,
      copyTags: result.copyTags,
    );
    if (!mounted) return;
    if (outcome.status == PostActionStatus.ok && outcome.message != null) {
      _showSnackBar(outcome.message!);
    } else {
      _handleActionOutcome(outcome);
    }
  }

  Future<void> _handleUndeletePost(int postId) async {
    final outcome = await _controller.undeletePost(postId);
    if (!mounted) return;
    if (outcome.status == PostActionStatus.ok && outcome.message != null) {
      _showSnackBar(outcome.message!);
    } else {
      _handleActionOutcome(outcome);
    }
  }

  void _handleActionOutcome(PostActionOutcome outcome) {
    switch (outcome.status) {
      case PostActionStatus.requiresAuth:
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(
            SnackBar(
              content: Text(outcome.message ?? 'Sign in to do that.'),
              action: SnackBarAction(
                label: 'Sign in',
                onPressed: () {
                  if (!mounted) return;
                  showAccountSwitcherSheet(
                    context: context,
                    accountRepository: widget.accountRepository,
                    apiClient: widget.apiClient,
                  );
                },
              ),
            ),
          );
      case PostActionStatus.error:
        if (outcome.message != null) {
          _showSnackBar(outcome.message!);
        }
      case PostActionStatus.ok:
      case PostActionStatus.busy:
        break;
    }
  }

  void _openRelatedPost(PostSummary post) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PostViewerScreen(
          posts: [post],
          initialIndex: 0,
          accountRepository: widget.accountRepository,
          settingsRepository: widget.settingsRepository,
          apiClient: widget.apiClient,
          downloadService: widget.downloadService,
          postDownloadQueue: widget.postDownloadQueue,
          storageService: widget.storageService,
          aiTaggerService: widget.aiTaggerService,
          videoPlayerBuilder: widget.videoPlayerBuilder,
          urlLauncher: widget.urlLauncher,
          permissionsController: widget.permissionsController,
          tagDatabaseRepository: widget.tagDatabaseRepository,
          tagAutocompleteService: widget.tagAutocompleteService,
          followedTagsRepository: widget.followedTagsRepository,
          viewHistoryRepository: widget.viewHistoryRepository,
          userSignalStore: widget.userSignalStore,
          feedEngine: widget.feedEngine,
          networkStatusService: widget.networkStatusService,
          currentSearchQuery: _activeSearchQuery,
          onPostUpdated: widget.onPostUpdated,
          onTagSelected: widget.onTagSelected,
          onSearchQueryChanged: widget.onSearchQueryChanged,
        ),
      ),
    );
  }

  void _handleNotInterested(int postId) {
    final dismiss = widget.onDismissFromFeed;
    if (dismiss == null) return;
    final idx = _controller.posts.indexWhere((p) => p.id == postId);
    if (idx < 0) return;
    final post = _controller.posts[idx];
    dismiss(post);
    final hasRemaining = _controller.removePost(postId);
    if (!mounted) return;
    if (!hasRemaining) {
      Navigator.of(context).maybePop();
      return;
    }
    _postCountNotifier.value = _controller.posts.length;
    final nextIndex = _controller.currentIndex;
    _pageSettleTimer?.cancel();
    _pageSettleTimer = null;
    _commitPendingAfterScroll = false;
    _activePageIndexNotifier.value = nextIndex;
    _settledPageIndexNotifier.value = nextIndex;
    if (_pageController.hasClients) {
      _pageController.jumpToPage(nextIndex);
    }
    widget.onActivePostChanged?.call(_controller.currentPost);
    unawaited(_controller.loadPost(_controller.currentPost.id));
    _showSnackBar('Got it — we\'ll show fewer posts like this');
  }

  void _showSnackBar(String message) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  _PostPageSnapshot? _buildPageSnapshot(int index, bool isWide) {
    final allPosts = _controller.posts;
    if (index < 0 || index >= allPosts.length) return null;
    final post = allPosts[index];
    final settings = widget.settingsRepository.settings;
    final isMobileData =
        (widget.networkStatusService ?? NetworkStatusService.instance)
            .isMobileData;
    final activeAccount = widget.accountRepository.activeAccount;
    final isSignedIn = activeAccount?.isAnonymous == false;
    final canApprovePosts = _currentPermissions.canApprovePosts;
    final canOpenMoreStaffActions =
        canApprovePosts ||
        _currentPermissions.isJanitorPlus ||
        _currentPermissions.isAdmin;
    final detail = _controller.detailFor(post.id);
    final isVideo = detail?.isVideo ?? post.isVideo;
    final isActivePage = index == _activePageIndexNotifier.value;
    final isSettled = index == _settledPageIndexNotifier.value;
    // Still-image pages keep their active state aligned with settle so neither
    // the outgoing nor incoming page triggers a mid-swipe widget rebuild; video
    // pages flip immediately on page change so playback pauses without delay.
    final isActive = isVideo ? isActivePage : isSettled;

    return _PostPageSnapshot(
      postId: post.id,
      summary: post,
      detail: detail,
      isLoadingDetail: _controller.isLoadingDetail(post.id),
      detailError: _controller.detailErrorFor(post.id),
      relatedState: _controller.relatedFor(post.id),
      uploaderName: _controller.uploaderNameFor(post.id),
      ourVote: _controller.ourVoteFor(post.id),
      isVoting: _controller.isVoting(post.id),
      isTogglingFavorite: _controller.isTogglingFavorite(post.id),
      isModerating: _controller.isModerating(post.id),
      isWide: isWide,
      isActive: isActive,
      isSettled: isSettled,
      deferSuggestionsFetch: true,
      heroTag: (widget.heroTagPrefix != null && isActive)
          ? '${widget.heroTagPrefix}_post_${post.id}'
          : null,
      canDownload: (detail?.fileUrl ?? post.fileUrl) != null,
      hasPrevious: index > 0,
      hasNext: index < allPosts.length - 1,
      leftHandedMode: settings.leftHandedMode,
      autoRotateWidescreenVideos: settings.autoRotateWidescreenVideos,
      autoRotateWidescreenImages: settings.autoRotateWidescreenImages,
      videoLongPressSpeed: settings.videoLongPressSpeed,
      confirmRemoveFromPool: settings.confirmRemoveFromPool,
      resolution: settings.effectiveViewerResolution(
        isMobileData: isMobileData,
      ),
      gridResolution: settings.effectiveGridResolution(
        isMobileData: isMobileData,
      ),
      hasDoubleTapAction: settings.doubleTapAction != DoubleTapAction.none,
      isSignedIn: isSignedIn,
      canEditTagCategories: isSignedIn,
      canModeratePost: canApprovePosts,
      canOpenMoreStaffActions: canOpenMoreStaffActions,
      account: activeAccount,
      notes: _notesByPostId[post.id] ?? const <PostNoteItem>[],
      showNotes: _showNotes,
      comicReadingMode: _comicReadingMode,
      isEditingNotes: _isEditingNotes && isActive,
      selectedNoteId: isActive ? _selectedNoteId : null,
      feedReasonTags:
          widget.feedReasonTagsForPost?.call(post.id) ?? const <String>[],
    );
  }

  void _handleToggleNotesShortcut() {
    final post = _currentPost;
    final detail = _controller.detailFor(post.id);
    final isVideo = detail?.isVideo ?? post.isVideo;
    final isSwf = detail?.isSwf ?? post.isSwf;
    if (isVideo || isSwf) return;
    _showNotes = !_showNotes;
    _notesUiNotifier.notify();
    if (_showNotes && !_fetchedNotesPostIds.contains(post.id)) {
      unawaited(_fetchNotesForPost(post.id));
    }
  }

  void _handleFocusCommentsShortcut() {
    final postId = _currentPost.id;
    final handle = _pageKeyboardHandles[postId];
    if (handle == null) return;
    final handled = handle.commentsController.expandAndFocus(postId: postId);
    if (!handled) {
      handle.scrollBy(320.0);
    }
  }

  bool _handlePostViewerKeyEvent(BuildContext context, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return false;
    final isKeyDown = event is KeyDownEvent;
    final keyboard = HardwareKeyboard.instance;
    final hasModifier =
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isAltPressed;
    final key = event.logicalKey;

    if (isKeyDown && key == LogicalKeyboardKey.escape && !hasModifier) {
      if (isEditableTextFocused()) {
        FocusManager.instance.primaryFocus?.unfocus();
        return true;
      }
      unawaited(Navigator.of(context).maybePop());
      return true;
    }

    if (isKeyDown &&
        key == LogicalKeyboardKey.f1 &&
        !hasModifier &&
        !keyboard.isShiftPressed) {
      unawaited(showKeyboardShortcutsGuideSheet(context: context));
      return true;
    }

    if (isKeyDown &&
        key == LogicalKeyboardKey.slash &&
        isPrimaryModifierPressed(Theme.of(context).platform) &&
        !keyboard.isAltPressed &&
        !keyboard.isShiftPressed) {
      unawaited(showKeyboardShortcutsGuideSheet(context: context));
      return true;
    }

    if (isEditableTextFocused() || hasModifier) return false;

    if (isKeyDown &&
        (key == LogicalKeyboardKey.question ||
            (key == LogicalKeyboardKey.slash && keyboard.isShiftPressed) ||
            event.character == '?')) {
      unawaited(showKeyboardShortcutsGuideSheet(context: context));
      return true;
    }

    if (keyboard.isShiftPressed) return false;

    final post = _currentPost;
    final detail = _controller.detailFor(post.id);
    final isVideo = detail?.isVideo ?? post.isVideo;
    final isSwf = detail?.isSwf ?? post.isSwf;
    final handle = _pageKeyboardHandles[post.id];

    if (key == LogicalKeyboardKey.arrowLeft) {
      _goToIndex(_currentPageIndex - 1);
      return true;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _goToIndex(_currentPageIndex + 1);
      return true;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      handle?.scrollBy(-240.0);
      return true;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      handle?.scrollBy(240.0);
      return true;
    }
    if (key == LogicalKeyboardKey.keyJ) {
      if (isVideo &&
          handle != null &&
          handle.videoController.hasAttachedPlayer) {
        unawaited(
          handle.videoController.seekRelative(const Duration(seconds: -5)),
        );
        return true;
      }
      return false;
    }
    if (key == LogicalKeyboardKey.keyL) {
      if (isVideo &&
          handle != null &&
          handle.videoController.hasAttachedPlayer) {
        unawaited(
          handle.videoController.seekRelative(const Duration(seconds: 5)),
        );
        return true;
      }
      return false;
    }

    if (!isKeyDown) return false;

    if (key == LogicalKeyboardKey.keyF) {
      unawaited(_handleToggleFavorite(post.id));
      return true;
    }
    if (key == LogicalKeyboardKey.keyU) {
      unawaited(_handleVote(post.id, 1));
      return true;
    }
    if (key == LogicalKeyboardKey.keyD) {
      unawaited(_handleVote(post.id, -1));
      return true;
    }
    if (key == LogicalKeyboardKey.space || key == LogicalKeyboardKey.keyK) {
      if (isVideo &&
          handle != null &&
          handle.videoController.hasAttachedPlayer) {
        unawaited(handle.videoController.togglePlayPause());
        return true;
      }
      return false;
    }
    if (key == LogicalKeyboardKey.keyM) {
      if (isVideo &&
          handle != null &&
          handle.videoController.hasAttachedPlayer) {
        unawaited(handle.videoController.toggleMute());
        return true;
      }
      return false;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.keyV) {
      if (isVideo) {
        if (handle != null && handle.videoController.hasAttachedPlayer) {
          handle.videoController.openFullscreen();
          return true;
        }
        return false;
      }
      if (!isSwf) {
        unawaited(
          _openFullscreenGalleryForPost(
            post.id,
            autoRotateIfWidescreen:
                widget.settingsRepository.settings.autoRotateWidescreenImages,
          ),
        );
        return true;
      }
      return false;
    }
    if (key == LogicalKeyboardKey.keyN) {
      _handleToggleNotesShortcut();
      return true;
    }
    if (key == LogicalKeyboardKey.keyC) {
      _handleFocusCommentsShortcut();
      return true;
    }
    if (key == LogicalKeyboardKey.keyE) {
      unawaited(_handleEditPost(post.id));
      return true;
    }
    if (key == LogicalKeyboardKey.keyS) {
      final canDownload = (detail?.fileUrl ?? post.fileUrl) != null;
      final downloadState = _controller.downloadStatesListenable.value[post.id];
      final isDownloading =
          downloadState?.status == PostDownloadStatus.downloading;
      if (canDownload && !isDownloading) {
        unawaited(_handleDownload(post.id));
      }
      return true;
    }
    if (key == LogicalKeyboardKey.keyY) {
      unawaited(_copyToClipboard('Post link', _controller.postUrlFor(post.id)));
      return true;
    }
    if (key == LogicalKeyboardKey.keyA) {
      unawaited(_handleSaveToSet(post.id));
      return true;
    }

    return false;
  }

  @override
  Widget build(BuildContext context) {
    return AppRouteShortcutListener(
      onKeyEvent: (event) => _handlePostViewerKeyEvent(context, event),
      child: Focus(
        focusNode: _viewerFocusNode,
        autofocus: true,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isWide =
                constraints.maxWidth >= _wideBreakpoint ||
                verticalHingeBounds(context) != null;
            return Scaffold(
              extendBody: !isWide,
              appBar: isWide
                  ? _PostViewerAppBar(
                      controller: _controller,
                      activeIndexListenable: _activePageIndexNotifier,
                      onShare: _handleSharePost,
                      onCopyLink: (postId) => _copyToClipboard(
                        'Post link',
                        _controller.postUrlFor(postId),
                      ),
                      onEdit: _handleEditPost,
                      onDownload: _handleDownload,
                      onNotInterested: widget.onDismissFromFeed != null
                          ? _handleNotInterested
                          : null,
                    )
                  : null,
              bottomNavigationBar: isWide
                  ? null
                  : _PostViewerBottomDock(
                      controller: _controller,
                      activeIndexListenable: _activePageIndexNotifier,
                      accountRepository: widget.accountRepository,
                      settingsRepository: widget.settingsRepository,
                      onUpvote: (id) => _handleVote(id, 1),
                      onDownvote: (id) => _handleVote(id, -1),
                      onToggleFavorite: _handleToggleFavorite,
                      onReverseSearch: _handleReverseSearch,
                      onSaveToSet: _handleSaveToSet,
                      onOpenFavoriters: _handleOpenFavoriters,
                      onSetAsAvatar: _handleSetAsAvatar,
                    ),
              body: NotificationListener<ScrollNotification>(
                onNotification: _handlePageScrollNotification,
                child: ListenableBuilder(
                  listenable: _pageViewListenable,
                  builder: (context, _) {
                    final postCount = _postCountNotifier.value;
                    return PageView.builder(
                      controller: _pageController,
                      allowImplicitScrolling: true,
                      physics: _isMediaZoomedNotifier.value
                          ? const NeverScrollableScrollPhysics()
                          : null,
                      itemCount: postCount,
                      onPageChanged: _handlePageChanged,
                      itemBuilder: (context, index) {
                        final post = _controller.posts[index];
                        return RepaintBoundary(
                          key: ValueKey(
                            'post_page_repaint_boundary_${post.id}',
                          ),
                          child: _PostViewerPageScope(
                            key: ValueKey('post_page_scope_${post.id}'),
                            listenable: _pageListenable,
                            snapshotBuilder: () =>
                                _buildPageSnapshot(index, isWide),
                            pageBuilder: (context, snapshot) {
                              return ExcludeFocus(
                                excluding: !snapshot.isActive,
                                child: _PostViewerPage(
                                  key: ValueKey('post_page_${snapshot.postId}'),
                                  isWide: snapshot.isWide,
                                  leftHandedMode: snapshot.leftHandedMode,
                                  autoRotateWidescreenVideos:
                                      snapshot.autoRotateWidescreenVideos,
                                  autoRotateWidescreenImages:
                                      snapshot.autoRotateWidescreenImages,
                                  videoLongPressSpeed:
                                      snapshot.videoLongPressSpeed,
                                  confirmRemoveFromPool:
                                      snapshot.confirmRemoveFromPool,
                                  onNeverAskRemoveFromPoolAgain: () =>
                                      unawaited(
                                        widget.settingsRepository
                                            .setConfirmRemoveFromPool(false),
                                      ),
                                  isActive: snapshot.isActive,
                                  isSettled: snapshot.isSettled,
                                  deferSuggestionsFetch:
                                      snapshot.deferSuggestionsFetch,
                                  heroTag: snapshot.heroTag,
                                  onMediaZoomChanged: (zoomed) {
                                    if (_isMediaZoomed != zoomed && mounted) {
                                      _isMediaZoomed = zoomed;
                                      _isMediaZoomedNotifier.value = zoomed;
                                    }
                                  },
                                  hasPrevious: snapshot.hasPrevious,
                                  hasNext: snapshot.hasNext,
                                  onPrevious: () => _goToIndex(index - 1),
                                  onNext: () => _goToIndex(index + 1),
                                  onScrollSwitchPost:
                                      (snapshot.hasPrevious || snapshot.hasNext)
                                      ? _handleMediaScrollSwitch
                                      : null,
                                  summary: snapshot.summary,
                                  detail: snapshot.detail,
                                  isLoadingDetail: snapshot.isLoadingDetail,
                                  detailError: snapshot.detailError,
                                  onRetryDetail: () => _controller.loadPost(
                                    snapshot.postId,
                                    forceRefresh: true,
                                  ),
                                  relatedState: snapshot.relatedState,
                                  uploaderName: snapshot.uploaderName,
                                  ourVote: snapshot.ourVote,
                                  isVoting: snapshot.isVoting,
                                  isTogglingFavorite:
                                      snapshot.isTogglingFavorite,
                                  resolution: snapshot.resolution,
                                  gridResolution: snapshot.gridResolution,
                                  videoPlayerBuilder: widget.videoPlayerBuilder,
                                  videoResumePosition:
                                      (snapshot.detail?.isVideo ??
                                          snapshot.summary.isVideo)
                                      ? _videoPositions.putIfAbsent(
                                          snapshot.postId,
                                          PostVideoResumePosition.new,
                                        )
                                      : null,
                                  downloadStatesListenable:
                                      _controller.downloadStatesListenable,
                                  canDownload: snapshot.canDownload,
                                  onShare: () =>
                                      _handleSharePost(snapshot.postId),
                                  onCopyLink: () => _copyToClipboard(
                                    'Post link',
                                    _controller.postUrlFor(snapshot.postId),
                                  ),
                                  onEdit: () =>
                                      _handleEditPost(snapshot.postId),
                                  onNotInterested:
                                      widget.onDismissFromFeed != null
                                      ? () => _handleNotInterested(
                                          snapshot.postId,
                                        )
                                      : null,
                                  onDismissViewer: () =>
                                      Navigator.of(context).maybePop(),
                                  onUpvote: () =>
                                      _handleVote(snapshot.postId, 1),
                                  onDownvote: () =>
                                      _handleVote(snapshot.postId, -1),
                                  onToggleFavorite: () =>
                                      _handleToggleFavorite(snapshot.postId),
                                  onDownload: () =>
                                      _handleDownload(snapshot.postId),
                                  onDoubleTapMedia: snapshot.hasDoubleTapAction
                                      ? () => _handleDoubleTap(snapshot.postId)
                                      : null,
                                  onOpenFullscreen:
                                      ({required autoRotateIfWidescreen}) =>
                                          unawaited(
                                            _openFullscreenGalleryForPost(
                                              snapshot.postId,
                                              autoRotateIfWidescreen:
                                                  autoRotateIfWidescreen,
                                            ),
                                          ),
                                  onEditTagCategories:
                                      snapshot.canEditTagCategories
                                      ? () => _handleEditTagCategories(
                                          snapshot.postId,
                                        )
                                      : null,
                                  canModeratePost: snapshot.canModeratePost,
                                  isModerating: snapshot.isModerating,
                                  onApprovePost: () =>
                                      _handleApprovePost(snapshot.postId),
                                  onUnapprovePost: () =>
                                      _handleUnapprovePost(snapshot.postId),
                                  onDisapprovePost: () =>
                                      _handleDisapprovePost(snapshot.postId),
                                  onDeletePost: () =>
                                      _handleDeletePost(snapshot.postId),
                                  onUndeletePost: () =>
                                      _handleUndeletePost(snapshot.postId),
                                  onOpenInBrowser: () => _openExternalUrl(
                                    _controller.postUrlFor(snapshot.postId),
                                  ),
                                  onTagTap: (tag) {
                                    if (widget.onTagSelected != null) {
                                      widget.onTagSelected!(tag);
                                    } else {
                                      _copyToClipboard('Tag', tag);
                                    }
                                  },
                                  onTagDoubleTap: _handleTagDoubleTap,
                                  onTagLongPress: (tag) =>
                                      _handleTagLongPress(snapshot.postId, tag),
                                  onOpenRelatedPost: _openRelatedPost,
                                  onOpenSuggestedPost: _openSuggestedPost,
                                  feedEngine: widget.enableSuggestionsStrip
                                      ? widget.feedEngine
                                      : null,
                                  suggestionsCache: _suggestionsCache,
                                  onOpenSourceUrl: _openExternalUrl,
                                  onCopyText: _copyToClipboard,
                                  // Wave 1–6 wiring
                                  account: snapshot.account,
                                  apiClient: widget.apiClient,
                                  storageService: _storageService,
                                  notes: snapshot.notes,
                                  showNotes: snapshot.showNotes,
                                  comicReadingMode: snapshot.comicReadingMode,
                                  isEditingNotes: snapshot.isEditingNotes,
                                  selectedNoteId: snapshot.selectedNoteId,
                                  feedReasonTags: snapshot.feedReasonTags,
                                  onSelectNote: (note) {
                                    if (!mounted) return;
                                    _selectedNoteId = note?.id;
                                    _notesUiNotifier.notify();
                                  },
                                  onNoteMovedOrResized:
                                      _handleNoteMovedOrResized,
                                  onNotesChanged: (nextNotes) {
                                    if (!mounted) return;
                                    _storeNotes(snapshot.postId, nextNotes);
                                    _notesUiNotifier.notify();
                                  },
                                  onToggleShowNotes: (value) {
                                    if (!mounted) return;
                                    _showNotes = value;
                                    _notesUiNotifier.notify();
                                  },
                                  onToggleComicReadingMode: (value) {
                                    if (!mounted) return;
                                    _comicReadingMode = value;
                                    _notesUiNotifier.notify();
                                  },
                                  onOpenUrl: widget.urlLauncher,
                                  onOpenPool: _openPool,
                                  onOpenPoolId: _openPoolById,
                                  onOpenPostId: _openPostById,
                                  onOpenUser: _openUserProfile,
                                  onOpenArtistProfile: _openArtistProfile,
                                  onOpenWiki: _openWikiArticle,
                                  onSaveToSet: () =>
                                      _handleSaveToSet(snapshot.postId),
                                  onReverseSearch: () =>
                                      _handleReverseSearch(snapshot.postId),
                                  onOpenAppeals: _handleOpenAppeals,
                                  onSetAsAvatar: () =>
                                      _handleSetAsAvatar(snapshot.postId),
                                  onOpenFavoriters: () =>
                                      _handleOpenFavoriters(snapshot.postId),
                                  onOpenMoreStaffActions:
                                      snapshot.canOpenMoreStaffActions
                                      ? () => _handleOpenMoreStaffActions(
                                          snapshot.postId,
                                        )
                                      : null,
                                  onPostMutated: () {
                                    unawaited(
                                      _controller.loadPost(
                                        snapshot.postId,
                                        forceRefresh: true,
                                      ),
                                    );
                                  },
                                  onRegisterKeyboardHandle: (postId, handle) {
                                    _pageKeyboardHandles[postId] = handle;
                                  },
                                  onUnregisterKeyboardHandle: (postId, handle) {
                                    if (identical(
                                      _pageKeyboardHandles[postId],
                                      handle,
                                    )) {
                                      _pageKeyboardHandles.remove(postId);
                                    }
                                  },
                                ),
                              );
                            },
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

Widget _buildPostAppBarTitle({required int postId, required String rating}) {
  return Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Flexible(
        child: Text('#$postId', maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      const SizedBox(width: 4),
      AppRatingBadge(rating: rating, compact: true),
    ],
  );
}

List<Widget> _buildPostAppBarActions({
  required int postId,
  required bool canDownload,
  required ValueListenable<Map<int, PostDownloadState>>
  downloadStatesListenable,
  required VoidCallback onShare,
  required VoidCallback onCopyLink,
  required VoidCallback onEdit,
  required VoidCallback onDownload,
  VoidCallback? onNotInterested,
  required bool attachKeys,
}) {
  final actionButtonStyle = IconButton.styleFrom(
    minimumSize: const Size.square(44),
    fixedSize: const Size.square(44),
    padding: EdgeInsets.zero,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );
  return [
    if (onNotInterested != null)
      IconButton(
        key: attachKeys ? const ValueKey('appbar_not_interested_button') : null,
        tooltip: 'Not interested',
        style: actionButtonStyle,
        onPressed: onNotInterested,
        icon: const Icon(Icons.visibility_off_outlined),
      ),
    IconButton(
      key: attachKeys ? const ValueKey('appbar_share_button') : null,
      tooltip: 'Share post',
      style: actionButtonStyle,
      onPressed: onShare,
      icon: const Icon(Icons.share_outlined),
    ),
    IconButton(
      key: attachKeys ? const ValueKey('appbar_copy_link_button') : null,
      tooltip: 'Copy post link',
      style: actionButtonStyle,
      onPressed: onCopyLink,
      icon: const Icon(Icons.link_rounded),
    ),
    IconButton(
      key: attachKeys ? const ValueKey('appbar_edit_button') : null,
      tooltip: 'Edit post',
      style: actionButtonStyle,
      onPressed: onEdit,
      icon: const Icon(Icons.edit_outlined),
    ),
    ValueListenableBuilder<Map<int, PostDownloadState>>(
      valueListenable: downloadStatesListenable,
      builder: (context, downloadStates, _) {
        final downloadState =
            downloadStates[postId] ?? const PostDownloadState();
        final isDownloading =
            downloadState.status == PostDownloadStatus.downloading;
        final isDownloaded =
            downloadState.status == PostDownloadStatus.completed;
        return IconButton(
          key: attachKeys ? const ValueKey('appbar_download_button') : null,
          tooltip: canDownload ? 'Download original file' : 'File unavailable',
          style: actionButtonStyle,
          onPressed: (!canDownload || isDownloading) ? null : onDownload,
          icon: isDownloading
              ? SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    value: downloadState.progress,
                  ),
                )
              : Icon(
                  isDownloaded
                      ? Icons.download_done_rounded
                      : Icons.download_rounded,
                ),
        );
      },
    ),
  ];
}

class _ViewerNotesUiNotifier extends ChangeNotifier {
  void notify() => notifyListeners();
}

class _PostViewerAppBar extends StatefulWidget implements PreferredSizeWidget {
  const _PostViewerAppBar({
    required this.controller,
    required this.activeIndexListenable,
    required this.onShare,
    required this.onCopyLink,
    required this.onEdit,
    required this.onDownload,
    this.onNotInterested,
  });

  final PostViewerController controller;
  final ValueListenable<int> activeIndexListenable;
  final ValueChanged<int> onShare;
  final ValueChanged<int> onCopyLink;
  final ValueChanged<int> onEdit;
  final ValueChanged<int> onDownload;
  final ValueChanged<int>? onNotInterested;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  State<_PostViewerAppBar> createState() => _PostViewerAppBarState();
}

class _PostViewerAppBarState extends State<_PostViewerAppBar> {
  late int _postId;
  late String _rating;
  late bool _canDownload;

  ({int postId, String rating, bool canDownload}) _readState() {
    final posts = widget.controller.posts;
    final index = widget.activeIndexListenable.value.clamp(0, posts.length - 1);
    final current = posts[index];
    final detail = widget.controller.detailFor(current.id);
    return (
      postId: current.id,
      rating: detail?.rating ?? current.rating,
      canDownload: (detail?.fileUrl ?? current.fileUrl) != null,
    );
  }

  @override
  void initState() {
    super.initState();
    final initial = _readState();
    _postId = initial.postId;
    _rating = initial.rating;
    _canDownload = initial.canDownload;
    widget.controller.addListener(_onControllerChanged);
    widget.activeIndexListenable.addListener(_onControllerChanged);
  }

  @override
  void didUpdateWidget(covariant _PostViewerAppBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
    }
    if (oldWidget.activeIndexListenable != widget.activeIndexListenable) {
      oldWidget.activeIndexListenable.removeListener(_onControllerChanged);
      widget.activeIndexListenable.addListener(_onControllerChanged);
    }
    final next = _readState();
    _postId = next.postId;
    _rating = next.rating;
    _canDownload = next.canDownload;
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    widget.activeIndexListenable.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final next = _readState();
    if (next.postId != _postId ||
        next.rating != _rating ||
        next.canDownload != _canDownload) {
      setState(() {
        _postId = next.postId;
        _rating = next.rating;
        _canDownload = next.canDownload;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppBar(
      leadingWidth: 48,
      titleSpacing: 4,
      title: _buildPostAppBarTitle(postId: _postId, rating: _rating),
      actions: _buildPostAppBarActions(
        postId: _postId,
        canDownload: _canDownload,
        downloadStatesListenable: widget.controller.downloadStatesListenable,
        onShare: () => widget.onShare(_postId),
        onCopyLink: () => widget.onCopyLink(_postId),
        onEdit: () => widget.onEdit(_postId),
        onDownload: () => widget.onDownload(_postId),
        onNotInterested: widget.onNotInterested != null
            ? () => widget.onNotInterested!(_postId)
            : null,
        attachKeys: true,
      ),
    );
  }
}

class _PostViewerBottomDock extends StatefulWidget {
  const _PostViewerBottomDock({
    required this.controller,
    required this.activeIndexListenable,
    required this.accountRepository,
    required this.settingsRepository,
    required this.onUpvote,
    required this.onDownvote,
    required this.onToggleFavorite,
    required this.onReverseSearch,
    required this.onSaveToSet,
    required this.onOpenFavoriters,
    required this.onSetAsAvatar,
  });

  final PostViewerController controller;
  final ValueListenable<int> activeIndexListenable;
  final AccountRepository accountRepository;
  final SettingsRepository settingsRepository;
  final ValueChanged<int> onUpvote;
  final ValueChanged<int> onDownvote;
  final ValueChanged<int> onToggleFavorite;
  final ValueChanged<int> onReverseSearch;
  final ValueChanged<int> onSaveToSet;
  final ValueChanged<int> onOpenFavoriters;
  final ValueChanged<int> onSetAsAvatar;

  @override
  State<_PostViewerBottomDock> createState() => _PostViewerBottomDockState();
}

typedef _BottomDockState = ({
  int postId,
  int ourVote,
  bool isVoting,
  bool isTogglingFavorite,
  int upCount,
  int downCount,
  int favCount,
  bool isFavorited,
  bool isSignedIn,
  bool isStaticImage,
  bool hideFavs,
  bool leftHandedMode,
});

class _PostViewerBottomDockState extends State<_PostViewerBottomDock> {
  late Listenable _listenable;
  late _BottomDockState _state;

  Listenable _buildListenable() {
    return Listenable.merge([
      widget.controller,
      widget.activeIndexListenable,
      widget.accountRepository,
      widget.settingsRepository,
    ]);
  }

  _BottomDockState _readState() {
    final posts = widget.controller.posts;
    final index = widget.activeIndexListenable.value.clamp(0, posts.length - 1);
    final current = posts[index];
    final currentDetail = widget.controller.detailFor(current.id);
    final activeAccount = widget.accountRepository.activeAccount;
    return (
      postId: current.id,
      ourVote: widget.controller.ourVoteFor(current.id),
      isVoting: widget.controller.isVoting(current.id),
      isTogglingFavorite: widget.controller.isTogglingFavorite(current.id),
      upCount:
          currentDetail?.scoreUp ?? (current.score > 0 ? current.score : 0),
      downCount:
          currentDetail?.scoreDown.abs() ??
          (current.score < 0 ? current.score.abs() : 0),
      favCount: currentDetail?.favCount ?? current.favCount,
      isFavorited: currentDetail?.isFavorited ?? current.isFavorited,
      isSignedIn: activeAccount?.isAnonymous == false,
      isStaticImage:
          !(currentDetail?.isVideo ?? current.isVideo) &&
          !(currentDetail?.isSwf ?? current.isSwf),
      hideFavs: currentDetail?.hideFavoritesList ?? false,
      leftHandedMode: widget.settingsRepository.settings.leftHandedMode,
    );
  }

  @override
  void initState() {
    super.initState();
    _state = _readState();
    _listenable = _buildListenable();
    _listenable.addListener(_onChanged);
  }

  @override
  void didUpdateWidget(covariant _PostViewerBottomDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller ||
        oldWidget.activeIndexListenable != widget.activeIndexListenable ||
        oldWidget.accountRepository != widget.accountRepository ||
        oldWidget.settingsRepository != widget.settingsRepository) {
      _listenable.removeListener(_onChanged);
      _listenable = _buildListenable();
      _listenable.addListener(_onChanged);
    }
    _state = _readState();
  }

  @override
  void dispose() {
    _listenable.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (!mounted) return;
    final next = _readState();
    if (next != _state) {
      setState(() => _state = next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _state;
    return RepaintBoundary(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        child: SafeArea(
          top: false,
          child: PostFloatingActionDock(
            ourVote: s.ourVote,
            isVoting: s.isVoting,
            isTogglingFavorite: s.isTogglingFavorite,
            upCount: s.upCount,
            downCount: s.downCount,
            favCount: s.favCount,
            isFavorited: s.isFavorited,
            onUpvote: () => widget.onUpvote(s.postId),
            onDownvote: () => widget.onDownvote(s.postId),
            onToggleFavorite: () => widget.onToggleFavorite(s.postId),
            leftHandedMode: s.leftHandedMode,
            onReverseSearch: () => widget.onReverseSearch(s.postId),
            onSaveToSet: s.isSignedIn
                ? () => widget.onSaveToSet(s.postId)
                : null,
            onOpenFavoriters: !s.hideFavs
                ? () => widget.onOpenFavoriters(s.postId)
                : null,
            onSetAsAvatar: (s.isSignedIn && s.isStaticImage)
                ? () => widget.onSetAsAvatar(s.postId)
                : null,
            attachKeys: true,
          ),
        ),
      ),
    );
  }
}

class _PostPageSnapshot {
  const _PostPageSnapshot({
    required this.postId,
    required this.summary,
    required this.detail,
    required this.isLoadingDetail,
    required this.detailError,
    required this.relatedState,
    required this.uploaderName,
    required this.ourVote,
    required this.isVoting,
    required this.isTogglingFavorite,
    required this.isModerating,
    required this.isWide,
    required this.isActive,
    required this.isSettled,
    required this.deferSuggestionsFetch,
    required this.heroTag,
    required this.canDownload,
    required this.hasPrevious,
    required this.hasNext,
    required this.leftHandedMode,
    required this.autoRotateWidescreenVideos,
    required this.autoRotateWidescreenImages,
    required this.videoLongPressSpeed,
    required this.confirmRemoveFromPool,
    required this.resolution,
    required this.gridResolution,
    required this.hasDoubleTapAction,
    required this.isSignedIn,
    required this.canEditTagCategories,
    required this.canModeratePost,
    required this.canOpenMoreStaffActions,
    required this.account,
    required this.notes,
    required this.showNotes,
    required this.comicReadingMode,
    required this.isEditingNotes,
    required this.selectedNoteId,
    this.feedReasonTags = const <String>[],
  });

  final int postId;
  final PostSummary summary;
  final PostDetail? detail;
  final bool isLoadingDetail;
  final String? detailError;
  final RelatedPostsState relatedState;
  final String? uploaderName;
  final int ourVote;
  final bool isVoting;
  final bool isTogglingFavorite;
  final bool isModerating;
  final bool isWide;
  final bool isActive;
  final bool isSettled;
  final bool deferSuggestionsFetch;
  final Object? heroTag;
  final bool canDownload;
  final bool hasPrevious;
  final bool hasNext;
  final bool leftHandedMode;
  final bool autoRotateWidescreenVideos;
  final bool autoRotateWidescreenImages;
  final double videoLongPressSpeed;
  final bool confirmRemoveFromPool;
  final ImageResolution resolution;
  final ImageResolution gridResolution;
  final bool hasDoubleTapAction;
  final bool isSignedIn;
  final bool canEditTagCategories;
  final bool canModeratePost;
  final bool canOpenMoreStaffActions;
  final SiteAccount? account;
  final List<PostNoteItem> notes;
  final bool showNotes;
  final bool comicReadingMode;
  final bool isEditingNotes;
  final int? selectedNoteId;
  final List<String> feedReasonTags;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is _PostPageSnapshot &&
        other.postId == postId &&
        identical(other.summary, summary) &&
        identical(other.detail, detail) &&
        other.isLoadingDetail == isLoadingDetail &&
        other.detailError == detailError &&
        identical(other.relatedState, relatedState) &&
        other.uploaderName == uploaderName &&
        other.ourVote == ourVote &&
        other.isVoting == isVoting &&
        other.isTogglingFavorite == isTogglingFavorite &&
        other.isModerating == isModerating &&
        other.isWide == isWide &&
        other.isActive == isActive &&
        other.isSettled == isSettled &&
        other.deferSuggestionsFetch == deferSuggestionsFetch &&
        other.heroTag == heroTag &&
        other.canDownload == canDownload &&
        other.hasPrevious == hasPrevious &&
        other.hasNext == hasNext &&
        other.leftHandedMode == leftHandedMode &&
        other.autoRotateWidescreenVideos == autoRotateWidescreenVideos &&
        other.autoRotateWidescreenImages == autoRotateWidescreenImages &&
        other.videoLongPressSpeed == videoLongPressSpeed &&
        other.confirmRemoveFromPool == confirmRemoveFromPool &&
        other.resolution == resolution &&
        other.gridResolution == gridResolution &&
        other.hasDoubleTapAction == hasDoubleTapAction &&
        other.isSignedIn == isSignedIn &&
        other.canEditTagCategories == canEditTagCategories &&
        other.canModeratePost == canModeratePost &&
        other.canOpenMoreStaffActions == canOpenMoreStaffActions &&
        other.account?.id == account?.id &&
        other.account?.isAnonymous == account?.isAnonymous &&
        other.account?.host == account?.host &&
        identical(other.notes, notes) &&
        other.showNotes == showNotes &&
        other.comicReadingMode == comicReadingMode &&
        other.isEditingNotes == isEditingNotes &&
        other.selectedNoteId == selectedNoteId &&
        listEquals(other.feedReasonTags, feedReasonTags);
  }

  @override
  int get hashCode => postId.hashCode;
}

class _PostViewerPageScope extends StatefulWidget {
  const _PostViewerPageScope({
    super.key,
    required this.listenable,
    required this.snapshotBuilder,
    required this.pageBuilder,
  });

  final Listenable listenable;
  final _PostPageSnapshot? Function() snapshotBuilder;
  final Widget Function(BuildContext context, _PostPageSnapshot snapshot)
  pageBuilder;

  @override
  State<_PostViewerPageScope> createState() => _PostViewerPageScopeState();
}

class _PostViewerPageScopeState extends State<_PostViewerPageScope> {
  _PostPageSnapshot? _snapshot;

  @override
  void initState() {
    super.initState();
    _snapshot = widget.snapshotBuilder();
    widget.listenable.addListener(_onListenableChanged);
  }

  @override
  void didUpdateWidget(covariant _PostViewerPageScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.listenable != widget.listenable) {
      oldWidget.listenable.removeListener(_onListenableChanged);
      widget.listenable.addListener(_onListenableChanged);
    }
    _snapshot = widget.snapshotBuilder();
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_onListenableChanged);
    super.dispose();
  }

  void _onListenableChanged() {
    if (!mounted) return;
    final next = widget.snapshotBuilder();
    if (next != null && next != _snapshot) {
      setState(() => _snapshot = next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = _snapshot ?? widget.snapshotBuilder();
    if (snapshot == null) {
      return const SizedBox.shrink();
    }
    return widget.pageBuilder(context, snapshot);
  }
}

class _PostPageKeyboardHandle {
  const _PostPageKeyboardHandle({
    required this.scrollBy,
    required this.videoController,
    required this.commentsController,
  });

  final void Function(double delta) scrollBy;
  final PostVideoKeyboardController videoController;
  final PostCommentsKeyboardController commentsController;
}

class _PostViewerPage extends StatefulWidget {
  const _PostViewerPage({
    super.key,
    required this.isWide,
    required this.leftHandedMode,
    required this.autoRotateWidescreenVideos,
    required this.autoRotateWidescreenImages,
    required this.videoLongPressSpeed,
    required this.confirmRemoveFromPool,
    required this.onNeverAskRemoveFromPoolAgain,
    required this.isActive,
    required this.isSettled,
    required this.deferSuggestionsFetch,
    this.heroTag,
    required this.hasPrevious,
    required this.hasNext,
    required this.onPrevious,
    required this.onNext,
    this.onScrollSwitchPost,
    required this.summary,
    required this.detail,
    required this.isLoadingDetail,
    required this.detailError,
    required this.onRetryDetail,
    required this.relatedState,
    required this.uploaderName,
    required this.ourVote,
    required this.isVoting,
    required this.isTogglingFavorite,
    required this.resolution,
    required this.gridResolution,
    required this.videoPlayerBuilder,
    this.videoResumePosition,
    required this.downloadStatesListenable,
    required this.canDownload,
    required this.onShare,
    required this.onCopyLink,
    required this.onEdit,
    this.onNotInterested,
    required this.onDismissViewer,
    required this.onUpvote,
    required this.onDownvote,
    required this.onToggleFavorite,
    required this.onDownload,
    required this.onDoubleTapMedia,
    this.onOpenFullscreen,
    required this.onEditTagCategories,
    required this.canModeratePost,
    required this.isModerating,
    required this.onApprovePost,
    required this.onUnapprovePost,
    required this.onDisapprovePost,
    required this.onDeletePost,
    required this.onUndeletePost,
    required this.onOpenInBrowser,
    required this.onTagTap,
    required this.onTagDoubleTap,
    required this.onTagLongPress,
    required this.onOpenRelatedPost,
    required this.onOpenSuggestedPost,
    this.feedEngine,
    required this.suggestionsCache,
    required this.onOpenSourceUrl,
    required this.onCopyText,
    this.account,
    required this.apiClient,
    required this.storageService,
    required this.notes,
    required this.showNotes,
    required this.comicReadingMode,
    required this.isEditingNotes,
    required this.selectedNoteId,
    this.feedReasonTags = const <String>[],
    required this.onSelectNote,
    required this.onNoteMovedOrResized,
    required this.onNotesChanged,
    required this.onToggleShowNotes,
    required this.onToggleComicReadingMode,
    this.onOpenUrl,
    required this.onOpenPool,
    required this.onOpenPoolId,
    required this.onOpenPostId,
    required this.onOpenUser,
    required this.onOpenArtistProfile,
    required this.onOpenWiki,
    required this.onSaveToSet,
    required this.onReverseSearch,
    required this.onOpenAppeals,
    required this.onSetAsAvatar,
    required this.onOpenFavoriters,
    this.onOpenMoreStaffActions,
    required this.onPostMutated,
    this.onMediaZoomChanged,
    this.onRegisterKeyboardHandle,
    this.onUnregisterKeyboardHandle,
  });

  final bool isWide;
  final bool leftHandedMode;
  final bool autoRotateWidescreenVideos;
  final bool autoRotateWidescreenImages;
  final double videoLongPressSpeed;
  final bool confirmRemoveFromPool;
  final VoidCallback onNeverAskRemoveFromPoolAgain;
  final bool isActive;
  final bool isSettled;
  final bool deferSuggestionsFetch;
  final Object? heroTag;
  final bool hasPrevious;
  final bool hasNext;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final ValueChanged<int>? onScrollSwitchPost;
  final PostSummary summary;
  final PostDetail? detail;
  final bool isLoadingDetail;
  final String? detailError;
  final VoidCallback onRetryDetail;
  final RelatedPostsState relatedState;
  final String? uploaderName;
  final int ourVote;
  final bool isVoting;
  final bool isTogglingFavorite;
  final ImageResolution resolution;
  final ImageResolution gridResolution;
  final PostVideoPlayerBuilder? videoPlayerBuilder;
  final PostVideoResumePosition? videoResumePosition;
  final ValueListenable<Map<int, PostDownloadState>> downloadStatesListenable;
  final bool canDownload;
  final VoidCallback onShare;
  final VoidCallback onCopyLink;
  final VoidCallback onEdit;
  final VoidCallback? onNotInterested;
  final VoidCallback onDismissViewer;
  final VoidCallback onUpvote;
  final VoidCallback onDownvote;
  final VoidCallback onToggleFavorite;
  final VoidCallback onDownload;
  final VoidCallback? onDoubleTapMedia;
  final void Function({required bool autoRotateIfWidescreen})? onOpenFullscreen;
  final VoidCallback? onEditTagCategories;
  final bool canModeratePost;
  final bool isModerating;
  final VoidCallback onApprovePost;
  final VoidCallback onUnapprovePost;
  final VoidCallback onDisapprovePost;
  final VoidCallback onDeletePost;
  final VoidCallback onUndeletePost;
  final VoidCallback onOpenInBrowser;
  final void Function(String tag) onTagTap;
  final void Function(String tag) onTagDoubleTap;
  final void Function(String tag) onTagLongPress;
  final void Function(PostSummary post) onOpenRelatedPost;
  final void Function(List<PostSummary> suggestions, int index)
  onOpenSuggestedPost;
  final FeedEngine? feedEngine;
  final PostSuggestionsCache suggestionsCache;
  final void Function(String url) onOpenSourceUrl;
  final void Function(String label, String text) onCopyText;

  // Wave 1–6 wiring
  final SiteAccount? account;
  final E621ApiClient apiClient;
  final AppStorageService storageService;
  final List<PostNoteItem> notes;
  final bool showNotes;
  final bool comicReadingMode;
  final bool isEditingNotes;
  final int? selectedNoteId;
  final List<String> feedReasonTags;
  final ValueChanged<PostNoteItem?> onSelectNote;
  final void Function(PostNoteItem note, int x, int y, int width, int height)
  onNoteMovedOrResized;
  final ValueChanged<List<PostNoteItem>> onNotesChanged;
  final ValueChanged<bool> onToggleShowNotes;
  final ValueChanged<bool> onToggleComicReadingMode;
  final Future<bool> Function(Uri uri)? onOpenUrl;
  final void Function(PoolDetailItem pool) onOpenPool;
  final void Function(int poolId) onOpenPoolId;
  final void Function(int postId) onOpenPostId;
  final void Function(String username, int? userId) onOpenUser;
  final void Function(String artistName) onOpenArtistProfile;
  final void Function(String title) onOpenWiki;
  final VoidCallback onSaveToSet;
  final VoidCallback onReverseSearch;
  final VoidCallback onOpenAppeals;
  final VoidCallback onSetAsAvatar;
  final VoidCallback onOpenFavoriters;
  final VoidCallback? onOpenMoreStaffActions;
  final VoidCallback onPostMutated;
  final ValueChanged<bool>? onMediaZoomChanged;
  final void Function(int postId, _PostPageKeyboardHandle handle)?
  onRegisterKeyboardHandle;
  final void Function(int postId, _PostPageKeyboardHandle handle)?
  onUnregisterKeyboardHandle;

  @override
  State<_PostViewerPage> createState() => _PostViewerPageState();
}

class _PostViewerPageState extends State<_PostViewerPage> {
  final GlobalKey _mediaViewKey = GlobalKey();
  final _scrollController = ScrollController();
  final _videoKeyboardController = PostVideoKeyboardController();
  final _commentsKeyboardController = PostCommentsKeyboardController();
  late final _PostPageKeyboardHandle _keyboardHandle;
  int? _registeredPostId;
  bool _isMediaZoomed = false;
  bool _hasScrolledDetails = false;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onDetailsScroll);
    _keyboardHandle = _PostPageKeyboardHandle(
      scrollBy: _scrollDetailsBy,
      videoController: _videoKeyboardController,
      commentsController: _commentsKeyboardController,
    );
    _registerKeyboardHandle();
  }

  void _onDetailsScroll() {
    if (_hasScrolledDetails || !_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.pixels > 40.0 ||
        (pos.pixels > 4.0 &&
            pos.hasContentDimensions &&
            pos.pixels >= pos.maxScrollExtent - 8.0)) {
      setState(() => _hasScrolledDetails = true);
    }
  }

  void _registerKeyboardHandle() {
    final prevId = _registeredPostId;
    if (prevId != null && prevId != widget.summary.id) {
      widget.onUnregisterKeyboardHandle?.call(prevId, _keyboardHandle);
    }
    _registeredPostId = widget.summary.id;
    widget.onRegisterKeyboardHandle?.call(widget.summary.id, _keyboardHandle);
  }

  @override
  void didUpdateWidget(covariant _PostViewerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.summary.id != widget.summary.id) {
      _hasScrolledDetails = false;
    }
    if (oldWidget.summary.id != widget.summary.id ||
        oldWidget.onRegisterKeyboardHandle != widget.onRegisterKeyboardHandle) {
      _registerKeyboardHandle();
    }
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onDetailsScroll);
    final prevId = _registeredPostId;
    if (prevId != null) {
      widget.onUnregisterKeyboardHandle?.call(prevId, _keyboardHandle);
      _registeredPostId = null;
    }
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollDetailsBy(double delta) {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    final target = (position.pixels + delta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if ((target - position.pixels).abs() < 0.5) return;
    unawaited(
      _scrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  bool _canStartMinimizeDismiss() {
    if (_isMediaZoomed) return false;
    if (widget.isWide) return true;
    return !_scrollController.hasClients || _scrollController.offset <= 2.0;
  }

  void _handleMediaZoomChanged(bool zoomed) {
    if (_isMediaZoomed != zoomed && mounted) {
      setState(() => _isMediaZoomed = zoomed);
    }
    widget.onMediaZoomChanged?.call(zoomed);
  }

  @override
  Widget build(BuildContext context) {
    final textScale = math.max(
      1.0,
      MediaQuery.textScalerOf(context).scale(14.0) / 14.0,
    );
    final dockPillHeight = math.max(44.0, 16.0 + 20.0 * textScale);
    final dockChromeClearance = 8.0 + 16.0 + dockPillHeight + 32.0;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    final mediaView = PostMediaView(
      key: _mediaViewKey,
      summary: widget.summary,
      detail: widget.detail,
      resolution: widget.resolution,
      gridResolution: widget.gridResolution,
      isActive: widget.isActive,
      heroTag: widget.heroTag,
      canStartMinimizeDismiss: _canStartMinimizeDismiss,
      onMinimizeDismiss: widget.onDismissViewer,
      onDownload: widget.onDownload,
      onOpenInBrowser: widget.onOpenInBrowser,
      onDoubleTap: widget.onDoubleTapMedia,
      onZoomChanged: _handleMediaZoomChanged,
      onScrollSwitchPost: widget.onScrollSwitchPost,
      onOpenFullscreen: widget.onOpenFullscreen,
      videoPlayerBuilder: widget.videoPlayerBuilder,
      videoResumePosition: widget.videoResumePosition,
      fillHeight: widget.isWide,
      bottomOverlayClearance: widget.isWide
          ? 0.0
          : (dockChromeClearance + bottomInset),
      autoRotateWidescreenVideos: widget.autoRotateWidescreenVideos,
      autoRotateWidescreenImages: widget.autoRotateWidescreenImages,
      videoLongPressSpeed: widget.videoLongPressSpeed,
      notes: widget.notes,
      showNotes: widget.showNotes,
      comicReadingMode: widget.comicReadingMode,
      isEditingNotes: widget.isEditingNotes,
      selectedNoteId: widget.selectedNoteId,
      onSelectNote: widget.onSelectNote,
      onNoteMovedOrResized: widget.onNoteMovedOrResized,
      onNotesChanged: widget.onNotesChanged,
      onToggleShowNotes: widget.onToggleShowNotes,
      onToggleComicReadingMode: widget.onToggleComicReadingMode,
      account: widget.account,
      apiClient: widget.apiClient,
      onOpenPost: widget.onOpenPostId,
      onOpenPool: widget.onOpenPoolId,
      onOpenTagSearch: widget.onTagTap,
      onOpenWiki: widget.onOpenWiki,
      onOpenUrl: widget.onOpenUrl,
    );

    Widget buildDetailsPanel({
      Key? scrollKey,
      ScrollPhysics? scrollPhysics,
      Widget? headerSliver,
      Widget? leadingSliver,
      bool showActionBar = true,
      double bottomScrollPadding = 32.0,
    }) {
      return PostDetailsPanel(
        summary: widget.summary,
        detail: widget.detail,
        isLoadingDetail: widget.isLoadingDetail,
        detailError: widget.detailError,
        onRetryDetail: widget.onRetryDetail,
        relatedState: widget.relatedState,
        uploaderName: widget.uploaderName,
        ourVote: widget.ourVote,
        isVoting: widget.isVoting,
        isTogglingFavorite: widget.isTogglingFavorite,
        onUpvote: widget.onUpvote,
        onDownvote: widget.onDownvote,
        onToggleFavorite: widget.onToggleFavorite,
        onEditTagCategories: widget.onEditTagCategories,
        canModeratePost: widget.canModeratePost,
        isModerating: widget.isModerating,
        onApprovePost: widget.onApprovePost,
        onUnapprovePost: widget.onUnapprovePost,
        onDisapprovePost: widget.onDisapprovePost,
        onDeletePost: widget.onDeletePost,
        onUndeletePost: widget.onUndeletePost,
        onTagTap: widget.onTagTap,
        onTagDoubleTap: widget.onTagDoubleTap,
        onTagLongPress: widget.onTagLongPress,
        onOpenRelatedPost: widget.onOpenRelatedPost,
        onOpenSourceUrl: widget.onOpenSourceUrl,
        onCopyText: widget.onCopyText,
        leftHandedMode: widget.leftHandedMode,
        account: widget.account,
        apiClient: widget.apiClient,
        storageService: widget.storageService,
        onOpenPool: widget.onOpenPool,
        onOpenPoolId: widget.onOpenPoolId,
        onOpenPostId: widget.onOpenPostId,
        onOpenUser: widget.onOpenUser,
        onOpenArtistProfile: widget.onOpenArtistProfile,
        onOpenWiki: widget.onOpenWiki,
        onSaveToSet: widget.onSaveToSet,
        onReverseSearch: widget.onReverseSearch,
        onOpenAppeals: widget.onOpenAppeals,
        onSetAsAvatar: widget.onSetAsAvatar,
        onOpenFavoriters: widget.onOpenFavoriters,
        onOpenMoreStaffActions: widget.onOpenMoreStaffActions,
        onPostMutated: widget.onPostMutated,
        confirmRemoveFromPool: widget.confirmRemoveFromPool,
        onNeverAskRemoveFromPoolAgain: widget.onNeverAskRemoveFromPoolAgain,
        isActive: widget.isSettled,
        autoLoadComments: widget.isSettled,
        showActionBar: showActionBar,
        scrollable: true,
        scrollKey: scrollKey,
        scrollController: _scrollController,
        scrollPhysics: scrollPhysics,
        headerSliver: headerSliver,
        leadingSliver: leadingSliver,
        footerSliver:
            (widget.feedEngine != null &&
                widget.account != null &&
                widget.detail != null &&
                widget.isSettled &&
                (_hasScrolledDetails || widget.isWide))
            ? SliverList.builder(
                itemCount: 1,
                itemBuilder: (context, _) => PostSuggestionsStrip(
                  seedPost: widget.summary,
                  seedDetail: widget.detail,
                  account: widget.account,
                  feedEngine: widget.feedEngine,
                  isActive: widget.isSettled,
                  deferInitialFetch: widget.isWide,
                  activationDelay: const Duration(milliseconds: 350),
                  cache: widget.suggestionsCache,
                  gridResolution: widget.gridResolution,
                  onOpenSuggestion: widget.onOpenSuggestedPost,
                ),
              )
            : null,
        bottomScrollPadding: bottomScrollPadding,
      );
    }

    if (widget.isWide) {
      final mediaPane = Stack(
        fit: StackFit.expand,
        children: [
          mediaView,
          if (widget.hasPrevious)
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(left: 12),
                child: Material(
                  color: Colors.black.withValues(alpha: 0.45),
                  shape: const CircleBorder(),
                  child: IconButton(
                    key: const ValueKey('viewer_prev_post_button'),
                    tooltip: 'Previous post',
                    color: Colors.white,
                    onPressed: widget.onPrevious,
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                ),
              ),
            ),
          if (widget.hasNext)
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Material(
                  color: Colors.black.withValues(alpha: 0.45),
                  shape: const CircleBorder(),
                  child: IconButton(
                    key: const ValueKey('viewer_next_post_button'),
                    tooltip: 'Next post',
                    color: Colors.white,
                    onPressed: widget.onNext,
                    icon: const Icon(Icons.chevron_right_rounded),
                  ),
                ),
              ),
            ),
        ],
      );
      final viewportWidth = MediaQuery.sizeOf(context).width;
      final detailsWidth = viewportWidth < 1000
          ? math.min(400.0, viewportWidth * 0.42)
          : 400.0;
      final detailsPane = buildDetailsPanel();
      return PostVideoKeyboardScope(
        controller: _videoKeyboardController,
        child: PostCommentsKeyboardScope(
          controller: _commentsKeyboardController,
          child: HingeAwareTwoPane(
            key: const ValueKey('post_viewer_wide_layout'),
            left: widget.leftHandedMode ? detailsPane : mediaPane,
            right: widget.leftHandedMode ? mediaPane : detailsPane,
            fallbackLeftWidth: widget.leftHandedMode ? detailsWidth : null,
            fallbackRightWidth: widget.leftHandedMode ? null : detailsWidth,
          ),
        ),
      );
    }

    final colors = Theme.of(context).colorScheme;
    final isAmoled = isAmoledDarkTheme(context);
    final detail = widget.detail;
    final rating = detail?.rating ?? widget.summary.rating;
    final statusBarColor = colors.surface;
    final topPadding = MediaQuery.paddingOf(context).top;

    final phoneBody = buildDetailsPanel(
      scrollKey: const ValueKey('post_viewer_phone_layout'),
      scrollPhysics: _isMediaZoomed
          ? const NeverScrollableScrollPhysics()
          : null,
      showActionBar: false,
      bottomScrollPadding: dockChromeClearance,
      headerSliver: SliverAppBar(
        key: widget.isActive
            ? const ValueKey('post_viewer_sliver_appbar')
            : null,
        floating: true,
        snap: true,
        pinned: false,
        primary: true,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: isAmoled ? 0 : 2,
        backgroundColor: statusBarColor,
        shape: isAmoled
            ? Border(
                bottom: BorderSide(
                  color: colors.outlineVariant.withValues(alpha: 0.42),
                ),
              )
            : null,
        leadingWidth: 48,
        titleSpacing: 4,
        title: _buildPostAppBarTitle(postId: widget.summary.id, rating: rating),
        actions: _buildPostAppBarActions(
          postId: widget.summary.id,
          canDownload: widget.canDownload,
          downloadStatesListenable: widget.downloadStatesListenable,
          onShare: widget.onShare,
          onCopyLink: widget.onCopyLink,
          onEdit: widget.onEdit,
          onDownload: widget.onDownload,
          onNotInterested: widget.onNotInterested,
          attachKeys: widget.isActive,
        ),
      ),
      leadingSliver: SliverToBoxAdapter(child: mediaView),
    );

    final Widget phoneContent = topPadding <= 0
        ? phoneBody
        : Stack(
            children: [
              phoneBody,
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: topPadding,
                child: IgnorePointer(
                  child: ColoredBox(
                    key: widget.isActive
                        ? const ValueKey('post_viewer_status_bar_scrim')
                        : null,
                    color: statusBarColor,
                  ),
                ),
              ),
            ],
          );

    return PostVideoKeyboardScope(
      controller: _videoKeyboardController,
      child: PostCommentsKeyboardScope(
        controller: _commentsKeyboardController,
        child: phoneContent,
      ),
    );
  }
}
