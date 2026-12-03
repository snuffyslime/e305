import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/accounts/user_permissions.dart';
import '../../data/ai_tagger/ai_tagger_service.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/backup/backup_service.dart';
import '../../data/blacklist/blacklist_engine.dart';
import '../../data/blacklist/blacklist_repository.dart';
import '../../data/cache/image_cache_service.dart';
import '../../data/community/forum_models.dart';
import '../../data/community/sets_and_pools_api.dart';
import '../../data/discovery/discovery_api.dart';
import '../../data/discovery/trends_and_popular_api.dart';
import '../../data/feed/feed_engine.dart';
import '../../data/feed/feed_models.dart';
import '../../data/feed/user_signal_store.dart';
import '../../data/followed_tags/followed_tags_repository.dart';
import '../../data/followed_tags/followed_tags_sync_scheduler.dart';
import '../../data/history/view_history_repository.dart';
import '../../data/listings/site_listings_api.dart';
import '../../data/listings/site_listings_models.dart';
import '../../data/navigation/app_sections.dart';
import '../../data/navigation/e621_url_router.dart';
import '../../data/network/network_status_service.dart';
import '../../data/posts/download_metadata_updater.dart';
import '../../data/posts/post_download_queue.dart';
import '../../data/posts/post_downloader.dart';
import '../../data/posts/post_summary.dart';
import '../../data/posts/post_view_cache.dart';
import '../../data/posts/search_filters.dart';
import '../../data/posts/search_fork_sessions.dart';
import '../../data/settings/app_settings.dart';
import '../../data/share/incoming_share.dart';
import '../../data/social/community_interactions_api.dart';
import '../../data/social/post_comments_api.dart';
import '../../data/social/tickets_news_mascots_api.dart';
import '../../data/storage/app_storage_service.dart';
import '../../data/supporter/supporter_models.dart';
import '../../data/tags/semantic_tag_search.dart';
import '../../data/tags/tag_database_repository.dart';
import '../../data/wiki/wiki_help_artist_api.dart';
import '../accounts/account_switcher_sheet.dart';
import '../accounts/site_settings_screen.dart';
import '../artists/artist_profile_and_editor_sheets.dart';
import '../community/forums_screen.dart';
import '../community/pools_screen.dart';
import '../community/save_to_set_sheet.dart';
import '../discovery/popular_archive_screen.dart';
import '../discovery/reverse_image_search_screen.dart';
import '../discovery/search_trends_screen.dart';
import '../followed_tags/followed_tags_settings_sheet.dart';
import '../keyboard/app_keyboard_shortcuts.dart';
import '../keyboard/command_palette_sheet.dart';
import '../keyboard/hardware_keyboard_detector.dart';
import '../listings/activity_listings_screens.dart';
import '../listings/community_transparency_screens.dart';
import '../listings/discovery_listings_screens.dart';
import '../listings/social_listings_screens.dart';
import '../onboarding/gestures_guide_sheet.dart';
import '../onboarding/keyboard_shortcuts_guide_sheet.dart';
import '../onboarding/search_cheatsheet_guide_sheet.dart';
import '../post_viewer/post_versions_sheet.dart';
import '../post_viewer/post_video_player.dart';
import '../post_viewer/post_viewer_screen.dart';
import '../post_viewer/tag_category_colors.dart';
import '../sections/section_placeholder_screen.dart';
import '../settings/settings_sheet.dart';
import '../social/blip_thread_sheet.dart';
import '../social/news_and_mascots_screens.dart';
import '../social/tickets_screen.dart';
import '../social/user_profile_screen.dart';
import '../staff/janitor_workbench_screens.dart';
import '../staff/moderator_and_admin_screens.dart';
import '../supporter/support_e305_screen.dart';
import '../system/server_status_and_exports_sheets.dart';
import '../system/site_stats_screen.dart';
import '../tags/semantic_tag_search_sheet.dart';
import '../tags/tag_autocomplete.dart';
import '../tags/tag_proposals_screen.dart';
import '../uploads/my_uploads_and_karma_sheets.dart';
import '../uploads/upload_post_screen.dart';
import '../widgets/bottom_chrome.dart';
import '../widgets/cached_post_image.dart';
import '../widgets/desktop_navigation_rail.dart';
import '../widgets/expressive_ui.dart';
import '../widgets/glow_shimmer.dart';
import '../widgets/horizontal_swipe_scope.dart';
import '../widgets/page_transition_switcher.dart';
import '../widgets/scroll_to_top_scope.dart';
import '../wiki/help_pages_screen.dart';
import 'batch_edit_posts_sheet.dart';
import 'blacklist_bar.dart';
import 'filters_sheet.dart';
import 'justified_post_grid.dart';
import 'post_grid_tile.dart';
import 'search_controller.dart';
import 'search_fork_sessions_sheet.dart';
import 'search_forks_screen.dart';
import 'section_quick_jump_panel.dart';

/// Main search shell with full-bleed masonry grid, left-to-right drawer swipe,
/// floating bottom SearchBar with upward autocomplete, and a swipeable
/// `[ ‹ Page N › ]` pill.
class SearchScreen extends StatefulWidget {
  const SearchScreen({
    super.key,
    required this.accountRepository,
    required this.settingsRepository,
    required this.apiClient,
    this.autocompleteDebounce = const Duration(milliseconds: 300),
    this.permissionsController,
    this.tagDatabaseRepository,
    this.tagAutocompleteService,
    this.followedTagsRepository,
    this.viewHistoryRepository,
    this.networkStatusService,
    this.imageCacheService,
    this.enableFeedPreloading = false,
    this.enableOnboardingGuides = false,
    this.onTagDbWifiOnlyChanged,
    this.onFollowedTagsSyncIntervalChanged,
    this.onRequestNotificationPermission,
    this.storageService,
    this.downloadService,
    this.postDownloadQueue,
    this.downloadMetadataUpdater,
    this.backupService,
    this.aiTaggerService,
    this.blacklistRepository,
    this.forkSessions,
    this.userSignalStore,
    this.feedEngine,
    this.videoPlayerBuilder,
  });

  final AccountRepository accountRepository;
  final SettingsRepository settingsRepository;
  final E621ApiClient apiClient;
  final Duration autocompleteDebounce;
  final UserPermissionsController? permissionsController;
  final TagDatabaseRepository? tagDatabaseRepository;
  final TagAutocompleteService? tagAutocompleteService;
  final FollowedTagsRepository? followedTagsRepository;
  final ViewHistoryRepository? viewHistoryRepository;
  final NetworkStatusService? networkStatusService;
  final ImageCacheService? imageCacheService;
  final bool enableFeedPreloading;
  final bool enableOnboardingGuides;
  final Future<void> Function(bool wifiOnly)? onTagDbWifiOnlyChanged;
  final Future<void> Function(int? intervalMinutes)?
  onFollowedTagsSyncIntervalChanged;
  final Future<bool> Function()? onRequestNotificationPermission;
  final AppStorageService? storageService;
  final PostDownloadService? downloadService;
  final PostDownloadQueue? postDownloadQueue;
  final DownloadMetadataUpdater? downloadMetadataUpdater;
  final BackupService? backupService;
  final AiTaggerService? aiTaggerService;
  final BlacklistRepository? blacklistRepository;
  final SearchForkSessionRepository? forkSessions;
  final UserSignalStore? userSignalStore;
  final FeedEngine? feedEngine;
  final PostVideoPlayerBuilder? videoPlayerBuilder;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  late final String _heroPrefix = 'search_${identityHashCode(this)}';
  final _searchTextController = TextEditingController();
  late final FocusNode _searchFocusNode;
  final _scrollController = ScrollController();
  final AppHorizontalSwipeController _swipeController =
      AppHorizontalSwipeController();
  final _drawerScrollController = _PersistentScrollController();
  final FocusScopeNode _rootDrawerFocusScopeNode = FocusScopeNode(
    debugLabel: 'root_nav_drawer',
  );
  final ValueNotifier<bool> _drawerFocusSuppressed = ValueNotifier<bool>(false);
  int _mountedDrawerCount = 0;

  late final NetworkStatusService _networkStatus;
  late final PostSearchController _controller;
  late ImageResolution _lastEffectiveGridResolution;
  late ImageResolution _lastEffectiveViewerResolution;
  late bool _lastShouldPreload;
  late bool _lastShouldPreloadViewer;
  late bool _lastLowDataMode;
  late bool _lastIsOffline;
  late bool _lastInfiniteViewMode;
  int? _lastGridColumns;
  int _lastResolvedGridColumns = 2;
  int _currentVisiblePostIndex = 0;
  bool _infiniteLayoutCheckScheduled = false;
  final Map<SearchSection, double> _sectionScrollOffsets = {};
  SearchSection _lastObservedSection = SearchSection.search;
  String? _lastObservedAccountId;

  final Set<int> _selectedPostIds = <int>{};
  int? _focusedPostIndex;
  int? _keyboardSelectAnchorIndex;
  Set<int> _keyboardSelectBaseIds = const <int>{};
  final GlobalKey _gridGestureKey = GlobalKey();
  final GlobalKey _gridSliverKey = GlobalKey();
  int? _dragAnchorIndex;
  int? _dragLastIndex;
  bool _dragSelectAdding = true;
  Set<int> _dragBaseSelectedIds = const <int>{};
  Offset? _dragLastGlobalPosition;
  Timer? _dragAutoScrollTimer;
  double _dragAutoScrollSpeed = 0;
  final Set<int> _gridActionBusyIds = <int>{};
  bool _quickJumpDismissed = false;
  bool _gesturesGuideScheduled = false;
  bool _keyboardShortcutsGuideAutoShown = false;
  bool _cheatsheetPromptDismissed = false;
  bool _semanticPreviewDismissed = false;
  int? _suggestionHighlightIndex;
  KeyEvent? _lastConsumedSearchFocusEvent;
  bool _isCommandPaletteOpen = false;
  bool _isShortcutsGuideOpen = false;
  bool _isSettingsSheetOpen = false;
  bool _sectionJumpPendingThisTick = false;
  bool _postViewerPushPendingThisTick = false;
  final ValueNotifier<int> _searchOverlayRevision = ValueNotifier<int>(0);
  late final SemanticTagSearchService _semanticSearchService;
  Timer? _semanticDebounceTimer;
  String _cachedSemanticQuery = '';
  SemanticQueryTranslation? _cachedSemanticTranslation;
  bool _isBatchRunning = false;
  final ValueNotifier<_BatchProgressState> _batchProgressNotifier =
      ValueNotifier<_BatchProgressState>(const _BatchProgressState());
  final ValueNotifier<String?> _topFeedbackNotifier = ValueNotifier<String?>(
    null,
  );
  final ValueNotifier<double> _desktopRailScrollOffset = ValueNotifier<double>(
    0.0,
  );
  Timer? _topFeedbackTimer;
  CancelToken? _batchCancelToken;
  CancelToken? _commentsPrefetchCancelToken;
  String? _lastPrefetchedCommentsKey;
  bool _batchCancelled = false;
  PostDownloadService? _fallbackDownloadService;
  PostDownloadQueue? _fallbackDownloadQueue;
  AppStorageService? _fallbackStorageService;
  AiTaggerService? _fallbackAiTaggerService;
  NewsUpdateItem? _latestNewsUpdate;
  Set<int> _viewedPostIds = const <int>{};
  final Set<int> _gridMarkedViewedIds = <int>{};
  bool _isMarkingAllFollowedViewed = false;
  Timer? _gridViewedFlushTimer;
  JustifiedGridLayout? _lastGridLayout;
  bool _viewportViewedCheckScheduled = false;
  String _lastGridPageSignature = '';
  bool _shareInChannelRegistered = false;
  int _feedFilterRevision = 0;
  int _cachedFeedDisplayRevision = -1;
  _FeedDisplayState? _cachedFeedDisplayState;
  static const MethodChannel _shareInChannel = MethodChannel(
    'org.snuffyslime.e305/share_in',
  );

  AppStorageService get _storageService =>
      widget.storageService ??
      (_fallbackStorageService ??= DefaultAppStorageService());

  AiTaggerService get _aiTaggerService =>
      widget.aiTaggerService ??
      (_fallbackAiTaggerService ??= AiTaggerService(
        settingsRepository: widget.settingsRepository,
        tagDatabaseRepository: widget.tagDatabaseRepository,
      ));

  PostDownloadService get _downloadService =>
      widget.downloadService ??
      (_fallbackDownloadService ??= DefaultPostDownloadService(
        settingsRepository: widget.settingsRepository,
        accountRepository: widget.accountRepository,
        storageService: _storageService,
      ));

  PostDownloadQueue get _downloadQueue =>
      widget.postDownloadQueue ??
      (_fallbackDownloadQueue ??= PostDownloadQueue(
        downloadService: _downloadService,
      ));

  bool get _isSelectionMode => _selectedPostIds.isNotEmpty;
  bool get _isDragSelecting => _dragAnchorIndex != null;
  bool get _isDrawerOpen =>
      (_scaffoldKey.currentState?.isDrawerOpen ?? false) ||
      (_scaffoldKey.currentState?.isEndDrawerOpen ?? false);

  bool get _shouldMarkViewedFromGrid =>
      widget.settingsRepository.settings.markViewedFromGrid &&
      !_controller.isHistorySection &&
      !_controller.isStaffSection &&
      widget.viewHistoryRepository != null;

  bool get _shouldTrackGridVisibility =>
      _shouldMarkViewedFromGrid ||
      (widget.feedEngine != null && _controller.isDisplayingFeed);

  bool get _canLoadMoreEmptyFeed =>
      _controller.isDisplayingFeed &&
      _controller.isInfiniteViewMode &&
      _controller.hasMore;

  void _invalidateFeedDisplayCache() {
    _feedFilterRevision++;
  }

  void _notifySearchOverlay() {
    if (mounted) {
      _searchOverlayRevision.value++;
    }
  }

  /// Computes visible grid posts and selectable/swipeable posts for [rawPosts],
  /// enforcing image availability, pending-post filtering, blacklist Hide/Blur
  /// rules (Option A: blurred posts remain in [visibleDisplayPosts] for the
  /// grid but are excluded from [selectableAndSwipeablePosts]), and
  /// `hideViewedPosts`.
  _FeedDisplayState _computeFeedDisplayStateFor(
    List<PostSummary> rawPosts, {
    PostSearchController? search,
  }) {
    final controller = search ?? _controller;
    final List<PostSummary> available;
    if (controller.isStaffSection) {
      available = rawPosts;
    } else {
      final hidePending = controller.excludesPendingPosts;
      available = rawPosts
          .where(
            (post) =>
                post.hasAvailableImage && (!hidePending || !post.isPending),
          )
          .toList(growable: false);
    }

    final blacklistRepo = widget.blacklistRepository;
    final blacklistEval = blacklistRepo?.evaluate(available);
    final blacklistFilteredPosts = blacklistEval != null
        ? blacklistEval.visiblePosts
        : available;

    final hideViewed =
        widget.settingsRepository.settings.hideViewedPosts &&
        !controller.isHistorySection &&
        !controller.isStaffSection;

    final visibleDisplayPosts = hideViewed
        ? blacklistFilteredPosts
              .where(
                (post) =>
                    !_viewedPostIds.contains(post.id) ||
                    _gridMarkedViewedIds.contains(post.id),
              )
              .toList(growable: false)
        : blacklistFilteredPosts;

    final blurredPostIds =
        blacklistRepo != null &&
            blacklistRepo.displayMode == BlacklistDisplayMode.blur &&
            blacklistEval != null
        ? blacklistEval.hiddenPostIds
        : const <int>{};

    final selectableAndSwipeablePosts = blurredPostIds.isEmpty
        ? visibleDisplayPosts
        : visibleDisplayPosts
              .where((post) => !blurredPostIds.contains(post.id))
              .toList(growable: false);

    return _FeedDisplayState(
      availablePosts: available,
      blacklistEvaluation: blacklistEval,
      visibleDisplayPosts: visibleDisplayPosts,
      blurredPostIds: blurredPostIds,
      selectableAndSwipeablePosts: selectableAndSwipeablePosts,
    );
  }

  _FeedDisplayState get _currentFeedDisplayState {
    final cached = _cachedFeedDisplayState;
    if (cached != null && _cachedFeedDisplayRevision == _feedFilterRevision) {
      return cached;
    }
    final computed = _computeFeedDisplayStateFor(_controller.posts);
    _cachedFeedDisplayState = computed;
    _cachedFeedDisplayRevision = _feedFilterRevision;
    return computed;
  }

  List<PostSummary> _computeSelectableAndSwipeablePosts([
    List<PostSummary>? rawPosts,
  ]) {
    if (rawPosts != null) {
      return _computeFeedDisplayStateFor(rawPosts).selectableAndSwipeablePosts;
    }
    return _currentFeedDisplayState.selectableAndSwipeablePosts;
  }

  List<PostSummary> get _selectedPosts => _computeSelectableAndSwipeablePosts()
      .where((post) => _selectedPostIds.contains(post.id))
      .toList(growable: false);

  ImageResolution get _effectiveGridResolution => widget
      .settingsRepository
      .settings
      .effectiveGridResolution(isMobileData: _networkStatus.isMobileData);

  ImageResolution get _effectiveViewerResolution => widget
      .settingsRepository
      .settings
      .effectiveViewerResolution(isMobileData: _networkStatus.isMobileData);

  bool get _shouldPreloadNow =>
      widget.enableFeedPreloading &&
      !_networkStatus.isOffline &&
      widget.settingsRepository.settings.shouldPreloadImages(
        isMobileData: _networkStatus.isMobileData,
      );

  bool get _shouldPreloadViewerNow =>
      widget.enableFeedPreloading &&
      !_networkStatus.isOffline &&
      widget.settingsRepository.settings.shouldPreloadViewerImages(
        isMobileData: _networkStatus.isMobileData,
      );

  bool get _effectiveLowDataMode => _networkStatus.isMobileData
      ? widget.settingsRepository.settings.lowDataMobileGrid
      : widget.settingsRepository.settings.lowDataWifiGrid;

  int? _currentGridDecodeWidth({double? viewportWidthOverride}) {
    if (!mounted) return null;
    final mediaQuery = context
        .getInheritedWidgetOfExactType<MediaQuery>()
        ?.data;
    final viewportWidth = viewportWidthOverride ?? mediaQuery?.size.width ?? 0;
    final dpr = mediaQuery?.devicePixelRatio ?? 1.0;
    final columns = widget.settingsRepository.settings.resolveColumns(
      viewportWidth,
    );
    return computeGridDecodeWidth(
      resolution: _effectiveGridResolution,
      viewportWidth: viewportWidth,
      columns: columns,
      devicePixelRatio: dpr,
    );
  }

  Future<void> _warmCurrentPageMemoryCache(
    List<String> urls,
    bool Function() isCancelled,
  ) async {
    if (!mounted || urls.isEmpty || isCancelled()) return;
    final decodeWidth = _currentGridDecodeWidth();
    final unique = urls.toSet().toList(growable: false);
    const maxConcurrency = 4;
    var nextIndex = 0;

    Future<void> worker() async {
      while (mounted && !isCancelled()) {
        final index = nextIndex++;
        if (index >= unique.length) return;
        final provider = CachedPostImage.providerFor(
          unique[index],
          cacheService: widget.imageCacheService,
          cacheWidth: decodeWidth,
          priority: ImageFetchPriority.low,
        );
        try {
          if (!mounted || isCancelled()) return;
          await precacheImage(provider, context, onError: (_, _) {});
        } catch (_) {
          // Ignore transient decode or lifecycle errors during background warm-up.
        }
      }
    }

    final workerCount = unique.length < maxConcurrency
        ? unique.length
        : maxConcurrency;
    await Future.wait(List.generate(workerCount, (_) => worker()));
  }

  @override
  void initState() {
    super.initState();
    _searchFocusNode = FocusNode(onKeyEvent: _handleSearchFocusKeyEvent);
    _searchFocusNode.addListener(_onSearchFocusChanged);
    _networkStatus =
        widget.networkStatusService ?? NetworkStatusService.instance;
    _semanticSearchService = SemanticTagSearchService(
      apiClient: widget.apiClient,
      tagDatabaseRepository: widget.tagDatabaseRepository,
    );
    _lastEffectiveGridResolution = _effectiveGridResolution;
    _lastEffectiveViewerResolution = _effectiveViewerResolution;
    _lastShouldPreload = _shouldPreloadNow;
    _lastShouldPreloadViewer = _shouldPreloadViewerNow;
    _lastLowDataMode = _effectiveLowDataMode;
    _lastIsOffline = _networkStatus.isOffline;
    _lastInfiniteViewMode = widget.settingsRepository.settings.isInfiniteView;
    _lastGridColumns = widget.settingsRepository.settings.gridColumns;
    _lastObservedAccountId = widget.accountRepository.activeAccount?.id;
    _controller = PostSearchController(
      accountRepository: widget.accountRepository,
      apiClient: widget.apiClient,
      followedTagsRepository: widget.followedTagsRepository,
      viewHistoryRepository: widget.viewHistoryRepository,
      feedEngine: widget.feedEngine,
      userSignalStore: widget.userSignalStore,
      tagAutocompleteService: widget.tagAutocompleteService,
      imageCacheService: widget.imageCacheService,
      resolveGridResolution: () => _effectiveGridResolution,
      resolveViewerResolution: () => _effectiveViewerResolution,
      shouldPreload: () => _shouldPreloadNow,
      shouldPreloadViewerImages: () => _shouldPreloadViewerNow,
      shouldUseLowDataThumbnailMode: () => _effectiveLowDataMode,
      warmMemoryCache: widget.enableFeedPreloading
          ? _warmCurrentPageMemoryCache
          : null,
      prefetchPageCount: widget.enableFeedPreloading
          ? PostSearchController.defaultPrefetchPageCount
          : 0,
      infiniteViewMode: _lastInfiniteViewMode,
      pageSize: widget.settingsRepository.settings.postsPerPage,
      autocompleteDebounce: widget.autocompleteDebounce,
    );
    _viewedPostIds =
        widget.viewHistoryRepository?.cachedViewedPostIds ?? const <int>{};
    _scrollController.addListener(_onGridScrollForViewedTracking);
    _scrollController.addListener(_onGridScrollForInfinitePreload);
    _controller.addListener(_onControllerChanged);
    _controller.suggestionsNotifier.addListener(_onSuggestionsListChanged);
    widget.settingsRepository.addListener(_onSettingsChanged);
    widget.blacklistRepository?.addListener(_onBlacklistChanged);
    widget.viewHistoryRepository?.addListener(_onViewHistoryChanged);
    widget.permissionsController?.addListener(_onPermissionsChanged);
    _networkStatus.addListener(_onNetworkStatusChanged);
    _controller.loadInitial();
    _initNotificationDeepLink();
    _initShareInChannel();
    _syncBlacklistForActiveAccount();
    unawaited(_loadViewedIdsFromRepository());
    if (widget.enableOnboardingGuides) {
      unawaited(_loadLatestSiteNews());
    }
    _scheduleFirstRunGuideIfNeeded();
    AppRootDrawerOpener.register(_openRootDrawer);
  }

  void _toggleDesktopRail() {
    if (!mounted) return;
    final nextExpanded =
        !widget.settingsRepository.settings.desktopRailExpanded;
    unawaited(widget.settingsRepository.setDesktopRailExpanded(nextExpanded));
  }

  void _openRootDrawer() {
    if (!mounted) return;
    _dismissSearchFocus();
    _controller.clearSuggestions();
    if (shouldShowDesktopNavigationRail(context)) {
      _toggleDesktopRail();
      return;
    }
    if (widget.settingsRepository.settings.leftHandedMode) {
      _scaffoldKey.currentState?.openEndDrawer();
    } else {
      _scaffoldKey.currentState?.openDrawer();
    }
  }

  void _closeRootDrawer() {
    if (!mounted) return;
    final state = _scaffoldKey.currentState;
    if (state == null) return;
    if (state.isEndDrawerOpen) {
      state.closeEndDrawer();
    } else if (state.isDrawerOpen) {
      state.closeDrawer();
    }
  }

  void _toggleRootDrawer() {
    if (!mounted) return;
    if (shouldShowDesktopNavigationRail(context)) {
      _dismissSearchFocus();
      _controller.clearSuggestions();
      _toggleDesktopRail();
      return;
    }
    if (_isDrawerOpen) {
      _closeRootDrawer();
    } else {
      _openRootDrawer();
    }
  }

  void _onBlacklistChanged() {
    _invalidateFeedDisplayCache();
    _pruneSelectionToSelectable();
    if (mounted) setState(() {});
  }

  void _syncBlacklistForActiveAccount() {
    final repo = widget.blacklistRepository;
    final account = widget.accountRepository.activeAccount;
    if (repo == null || account == null) return;
    unawaited(repo.syncFromAccount(account, widget.apiClient));
  }

  static bool _sameIntSet(Set<int> a, Set<int> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    return a.containsAll(b);
  }

  bool _isNewPostPillsEnabled(AppSettings settings) =>
      settings.showNewPostPills;

  void _clearViewedNewPostFlags(Iterable<int> viewedIds) {
    final followedRepo = widget.followedTagsRepository;
    if (followedRepo == null) return;
    final currentNew = followedRepo.newPostIds;
    if (currentNew.isEmpty) return;
    final overlap = <int>[];
    for (final id in viewedIds) {
      if (currentNew.contains(id)) {
        overlap.add(id);
      }
    }
    if (overlap.isNotEmpty) {
      unawaited(followedRepo.clearNewFlags(overlap));
    }
  }

  void _onViewHistoryChanged() {
    final history = widget.viewHistoryRepository;
    if (history == null) return;
    final nextIds = history.cachedViewedPostIds;
    _clearViewedNewPostFlags(nextIds);
    if (!_sameIntSet(_viewedPostIds, nextIds)) {
      _viewedPostIds = nextIds;
      _invalidateFeedDisplayCache();
      _pruneSelectionToSelectable();
      if (!mounted) return;
      if (SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            setState(() {});
          }
        });
      } else {
        setState(() {});
      }
    }
  }

  Future<void> _loadViewedIdsFromRepository() async {
    final history = widget.viewHistoryRepository;
    final settings = widget.settingsRepository.settings;
    final needsViewedForNewPills =
        widget.followedTagsRepository != null &&
        _isNewPostPillsEnabled(settings);
    if (history == null ||
        (!settings.dimViewedPosts &&
            !settings.hideViewedPosts &&
            !settings.markViewedFromGrid &&
            !needsViewedForNewPills)) {
      return;
    }
    try {
      final loaded = await history.loadViewedPostIds();
      if (!mounted) return;
      _clearViewedNewPostFlags(loaded);
      if (!_sameIntSet(_viewedPostIds, loaded)) {
        _viewedPostIds = loaded;
        _invalidateFeedDisplayCache();
        _pruneSelectionToSelectable();
        setState(() {});
      }
    } catch (_) {
      // Non-fatal if history DB is still initializing.
    }
  }

  void _onGridScrollForViewedTracking() {
    if (!_shouldTrackGridVisibility) return;
    _gridViewedFlushTimer?.cancel();
    _gridViewedFlushTimer = Timer(
      const Duration(milliseconds: 150),
      _recordCurrentlyVisibleGridPosts,
    );
  }

  Timer? _infiniteScrollPreloadTimer;
  double _lastInfiniteCheckScrollOffset = -1;

  void _onGridScrollForInfinitePreload() {
    if (!mounted || !widget.settingsRepository.settings.isInfiniteView) return;
    if (_scrollController.hasClients) {
      final pos = _scrollController.position;
      final nearBottom =
          pos.hasContentDimensions &&
          pos.maxScrollExtent > 0 &&
          pos.pixels >= pos.maxScrollExtent - 320;
      if (nearBottom ||
          _lastInfiniteCheckScrollOffset < 0 ||
          (pos.pixels - _lastInfiniteCheckScrollOffset).abs() >= 240) {
        _lastInfiniteCheckScrollOffset = pos.pixels;
        _infiniteScrollPreloadTimer?.cancel();
        _infiniteScrollPreloadTimer = null;
        _checkInfiniteScrollPreload();
        return;
      }
    }
    _infiniteScrollPreloadTimer ??= Timer(
      const Duration(milliseconds: 140),
      () {
        _infiniteScrollPreloadTimer = null;
        if (!mounted) return;
        if (_scrollController.hasClients) {
          _lastInfiniteCheckScrollOffset = _scrollController.offset;
        }
        _checkInfiniteScrollPreload();
      },
    );
  }

  void _scheduleInfiniteLayoutCheck() {
    if (!mounted ||
        !widget.settingsRepository.settings.isInfiniteView ||
        _infiniteLayoutCheckScheduled) {
      return;
    }
    _infiniteLayoutCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _infiniteLayoutCheckScheduled = false;
      if (!mounted) return;
      _checkInfiniteScrollPreload();
    });
  }

  int _computeCurrentVisiblePostIndex() {
    final totalControllerPosts = _controller.postCount;
    if (totalControllerPosts == 0) return 0;

    if (_scrollController.hasClients) {
      final pos = _scrollController.position;
      if (pos.hasContentDimensions &&
          pos.maxScrollExtent > 0 &&
          pos.pixels >= pos.maxScrollExtent - 200) {
        return totalControllerPosts - 1;
      }
    }

    final layout = _lastGridLayout;
    if (layout == null || layout.items.isEmpty) return 0;

    final double visibleStart;
    final double visibleEnd;
    final renderObj = _gridSliverKey.currentContext?.findRenderObject();
    if (renderObj is RenderSliver && renderObj.attached) {
      visibleStart = renderObj.constraints.scrollOffset;
      visibleEnd = visibleStart + renderObj.constraints.remainingPaintExtent;
    } else if (_scrollController.hasClients &&
        _scrollController.position.hasViewportDimension) {
      visibleStart = _scrollController.offset;
      visibleEnd = visibleStart + _scrollController.position.viewportDimension;
    } else {
      return 0;
    }
    if (visibleEnd <= visibleStart) return 0;

    int? lastVisibleLayoutIndex;
    for (final i in layout.visibleTileIndices(visibleStart, visibleEnd)) {
      lastVisibleLayoutIndex = i;
    }
    if (lastVisibleLayoutIndex == null) {
      // If scrolled past the last item, treat as end of list.
      if (layout.items.last.geometry.trailingScrollOffset <= visibleStart) {
        return totalControllerPosts - 1;
      }
      return 0;
    }

    final visiblePostId = layout.items[lastVisibleLayoutIndex].post.id;
    final mapped = _controller.indexOfPost(
      visiblePostId,
      preferredIndex: lastVisibleLayoutIndex,
    );
    return mapped >= 0
        ? mapped
        : lastVisibleLayoutIndex.clamp(0, totalControllerPosts - 1);
  }

  void _checkInfiniteScrollPreload() {
    if (!mounted ||
        !widget.settingsRepository.settings.isInfiniteView ||
        _controller.isLoading ||
        _controller.postCount == 0) {
      return;
    }
    _currentVisiblePostIndex = _computeCurrentVisiblePostIndex();
    unawaited(
      _controller.loadMoreInfinite(
        currentVisibleIndex: _currentVisiblePostIndex,
      ),
    );
  }

  void _scheduleInitialViewportViewedCheck() {
    if (!_shouldTrackGridVisibility || _viewportViewedCheckScheduled) return;
    _viewportViewedCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _viewportViewedCheckScheduled = false;
      if (!mounted) return;
      _recordCurrentlyVisibleGridPosts();
    });
  }

  void _recordCurrentlyVisibleGridPosts() {
    if (!mounted || !_shouldTrackGridVisibility) return;
    final layout = _lastGridLayout;
    if (layout == null || layout.items.isEmpty) return;

    final double visibleStart;
    final double visibleEnd;
    final renderObj = _gridSliverKey.currentContext?.findRenderObject();
    if (renderObj is RenderSliver && renderObj.attached) {
      visibleStart = renderObj.constraints.scrollOffset;
      visibleEnd = visibleStart + renderObj.constraints.remainingPaintExtent;
    } else if (_scrollController.hasClients) {
      visibleStart = _scrollController.offset;
      visibleEnd = visibleStart + _scrollController.position.viewportDimension;
    } else {
      return;
    }
    if (visibleEnd <= visibleStart) return;

    final display = _currentFeedDisplayState;
    final displayPosts = display.visibleDisplayPosts;
    final markHistory = _shouldMarkViewedFromGrid;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    final account =
        _controller.isDisplayingFeed &&
            !_isDrawerOpen &&
            !_isSelectionMode &&
            (ModalRoute.of(context)?.isCurrent ?? true) &&
            (lifecycle == null || lifecycle == AppLifecycleState.resumed)
        ? widget.accountRepository.activeAccount
        : null;
    // The floating search bar covers the lower edge of the grid viewport.
    final feedVisibleEnd = visibleEnd - kBottomChromeSearchBarHeight - 10;
    final toRecord = <PostSummary>[];
    final feedImpressions = <int>[];
    for (final index in layout.visibleTileIndices(visibleStart, visibleEnd)) {
      final item = layout.items[index];
      if (index >= displayPosts.length) break;
      final post = displayPosts[index];
      // Layout reuse preserves geometry but can keep earlier vote/favorite data.
      if (post.id != item.post.id || display.blurredPostIds.contains(post.id)) {
        continue;
      }
      if (markHistory &&
          !_viewedPostIds.contains(post.id) &&
          _gridMarkedViewedIds.add(post.id)) {
        toRecord.add(post);
      }
      if (account != null) {
        final geometry = item.geometry;
        final exposedHeight =
            math.min(geometry.trailingScrollOffset, feedVisibleEnd) -
            math.max(geometry.scrollOffset, visibleStart);
        if (exposedHeight >= geometry.mainAxisExtent / 2) {
          feedImpressions.add(post.id);
        }
      }
    }
    if (toRecord.isNotEmpty) {
      _clearViewedNewPostFlags(toRecord.map((p) => p.id));
      unawaited(widget.viewHistoryRepository!.recordViewsBatch(toRecord));
    }
    final engine = widget.feedEngine;
    if (engine != null && account != null && feedImpressions.isNotEmpty) {
      unawaited(engine.recordDisplayedPosts(account, feedImpressions));
    }
  }

  void _scheduleSemanticTranslation(String rawText) {
    final trimmed = rawText.trim();
    _semanticDebounceTimer?.cancel();
    if (trimmed.isEmpty) {
      if (_cachedSemanticQuery.isNotEmpty ||
          _cachedSemanticTranslation != null) {
        _cachedSemanticQuery = '';
        _cachedSemanticTranslation = null;
        _notifySearchOverlay();
      }
      return;
    }
    if (trimmed == _cachedSemanticQuery && _cachedSemanticTranslation != null) {
      return;
    }
    final delay = widget.autocompleteDebounce == Duration.zero
        ? Duration.zero
        : const Duration(milliseconds: 220);
    if (delay == Duration.zero) {
      final result = _semanticSearchService.translatePhraseToQuery(trimmed);
      _cachedSemanticQuery = trimmed;
      _cachedSemanticTranslation = result;
      _notifySearchOverlay();
      return;
    }
    _semanticDebounceTimer = Timer(delay, () {
      if (!mounted) return;
      final currentTrimmed = _searchTextController.text.trim();
      if (currentTrimmed.isEmpty) {
        _cachedSemanticQuery = '';
        _cachedSemanticTranslation = null;
        _notifySearchOverlay();
        return;
      }
      final result = _semanticSearchService.translatePhraseToQuery(
        currentTrimmed,
      );
      _cachedSemanticQuery = currentTrimmed;
      _cachedSemanticTranslation = result;
      _notifySearchOverlay();
    });
  }

  Future<void> _loadLatestSiteNews() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) return;
    try {
      final items = await TicketsNewsMascotsApi(widget.apiClient)
          .fetchNewsUpdates(account: account, limit: 1);
      if (!mounted || items.isEmpty) return;
      setState(() => _latestNewsUpdate = items.first);
    } catch (_) {
      // Optional banner; silently ignore transient errors.
    }
  }

  void _initShareInChannel() {
    if (!widget.enableOnboardingGuides) return;
    _shareInChannelRegistered = true;
    _shareInChannel.setMethodCallHandler((call) async {
      if (call.arguments is! String) return;
      final value = (call.arguments as String).trim();
      if (value.isEmpty || !mounted) return;
      if (call.method == 'onSharedImage') {
        _handleIncomingShare(IncomingSharedImageFile(value));
      } else if (call.method == 'onSharedUrl') {
        final target = IncomingShareParser.parseUrl(value);
        if (target != null) _handleIncomingShare(target);
      }
    });
    IncomingShareService.instance.attach(_handleIncomingShare);
    unawaited(() async {
      try {
        final pending = await _shareInChannel.invokeMethod<String>(
          'consumePendingSharedImage',
        );
        if (pending != null && pending.trim().isNotEmpty && mounted) {
          _handleIncomingShare(IncomingSharedImageFile(pending.trim()));
        }
      } catch (_) {
        // Platforms / tests without a share-in handler.
      }
      try {
        final pendingUrl = await _shareInChannel.invokeMethod<String>(
          'consumePendingSharedUrl',
        );
        final target = pendingUrl == null
            ? null
            : IncomingShareParser.parseUrl(pendingUrl);
        if (target != null && mounted) {
          _handleIncomingShare(target);
        }
      } catch (_) {
        // Android (images only) / tests without a share-in URL handler.
      }
    }());
  }

  /// Routes an incoming share (Android `ACTION_SEND`, iOS/macOS
  /// `application(_:open:)`, or desktop CLI arguments) into Reverse Image
  /// Search or the native e621 URL router.
  void _handleIncomingShare(IncomingShareTarget target) {
    if (!mounted) return;
    switch (target) {
      case IncomingSharedImageFile(:final path):
        _openReverseImageSearchScreen(initialFilePath: path);
      case IncomingSharedImageUrl(:final url):
        _openReverseImageSearchScreen(initialUrl: url);
      case IncomingSharedE621Link(target: final urlTarget):
        unawaited(_openParsedE621Url(urlTarget));
    }
  }

  void _scheduleFirstRunGuideIfNeeded() {
    if (!widget.enableOnboardingGuides || _gesturesGuideScheduled) {
      return;
    }
    _gesturesGuideScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final platform = Theme.of(context).platform;
      final settings = widget.settingsRepository.settings;
      if (isDesktopPlatform(platform)) {
        if (settings.hasSeenKeyboardShortcutsGuide ||
            _keyboardShortcutsGuideAutoShown) {
          return;
        }
        _keyboardShortcutsGuideAutoShown = true;
        try {
          await showKeyboardShortcutsGuideSheet(
            context: context,
            detectedExternalKeyboard: false,
            platform: platform,
          );
        } finally {
          if (mounted) {
            await widget.settingsRepository.setHasSeenKeyboardShortcutsGuide(
              true,
            );
          }
        }
        return;
      }
      if (settings.hasSeenGesturesGuide) {
        return;
      }
      await showGesturesGuideSheet(
        context: context,
        leftHandedMode: settings.leftHandedMode,
      );
      if (mounted) {
        await widget.settingsRepository.setHasSeenGesturesGuide(true);
      }
    });
  }

  void _onMobileHardwareKeyboardDetected({BuildContext? hostContext}) {
    if (!mounted || !widget.enableOnboardingGuides) return;
    final targetContext = hostContext ?? context;
    if (!targetContext.mounted) return;
    final platform = Theme.of(targetContext).platform;
    if (isDesktopPlatform(platform)) return;
    if (_keyboardShortcutsGuideAutoShown ||
        widget.settingsRepository.settings.hasSeenKeyboardShortcutsGuide) {
      return;
    }
    _keyboardShortcutsGuideAutoShown = true;
    unawaited(widget.settingsRepository.setHasSeenKeyboardShortcutsGuide(true));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !targetContext.mounted) return;
      unawaited(
        showKeyboardShortcutsGuideSheet(
          context: targetContext,
          detectedExternalKeyboard: true,
          platform: platform,
        ),
      );
    });
  }

  void _openShortcutsGuide(BuildContext hostContext) {
    if (!mounted || !hostContext.mounted || _isShortcutsGuideOpen) return;
    _isShortcutsGuideOpen = true;
    _dismissSearchFocus();
    _controller.clearSuggestions();
    final platform = Theme.of(hostContext).platform;
    unawaited(
      showKeyboardShortcutsGuideSheet(
        context: hostContext,
        platform: platform,
      ).whenComplete(() {
        _isShortcutsGuideOpen = false;
        _dismissSearchFocusOnReturn();
      }),
    );
  }

  void _openCommandPalette(
    BuildContext hostContext, {
    bool fromPushedRoute = false,
    AppSectionId? currentStandaloneSection,
    VoidCallback? onToggleDrawer,
  }) {
    if (!mounted || !hostContext.mounted || _isCommandPaletteOpen) return;
    _isCommandPaletteOpen = true;
    _dismissSearchFocus();
    _controller.clearSuggestions();
    final platform = Theme.of(hostContext).platform;
    final mod = primaryModLabel(platform);
    final canModerate =
        widget.permissionsController?.permissions.canModerateQueue == true;
    final isAnonymous =
        widget.accountRepository.activeAccount?.isAnonymous != false;
    final sections = AppSectionRegistry.all
        .where(
          (s) => AppSectionRegistry.isSectionAvailable(
            s,
            canModerateQueue: canModerate,
          ),
        )
        .toList(growable: false);
    final commands = <CommandPaletteAction>[
      CommandPaletteAction(
        id: 'open_settings',
        title: 'Open Settings',
        subtitle: 'App appearance, cache, browsing & drawer menu',
        icon: Icons.settings_outlined,
        shortcutLabel: '$mod+,',
        onExecute: () => _openSettingsSheet(hostContext: hostContext),
      ),
      CommandPaletteAction(
        id: 'open_filters',
        title: 'Open Filters',
        subtitle: 'Rating, sort order, score, media type & dimensions',
        icon: Icons.tune_rounded,
        shortcutLabel: '$mod+F',
        onExecute: () {
          if (fromPushedRoute) {
            Navigator.of(context).popUntil((route) => route.isFirst);
          }
          unawaited(_openFilters());
        },
      ),
      CommandPaletteAction(
        id: 'save_search',
        title: 'Save Current Search',
        subtitle: 'Bookmark active tags & filters to your account',
        icon: Icons.bookmark_add_outlined,
        shortcutLabel: '$mod+S',
        onExecute: () => unawaited(_bookmarkCurrentSearch()),
      ),
      CommandPaletteAction(
        id: 'toggle_drawer',
        title: 'Toggle Navigation Menu',
        subtitle: 'Open or close the section drawer',
        icon: Icons.menu_rounded,
        shortcutLabel: '$mod+B',
        onExecute: onToggleDrawer ?? _toggleRootDrawer,
      ),
      CommandPaletteAction(
        id: 'shortcuts_guide',
        title: 'Keyboard Shortcuts Guide',
        subtitle: 'View all keyboard navigation & viewer hotkeys',
        icon: Icons.keyboard_rounded,
        shortcutLabel: 'F1',
        onExecute: () => _openShortcutsGuide(hostContext),
      ),
      CommandPaletteAction(
        id: 'search_cheatsheet',
        title: 'Search Cheatsheet',
        subtitle: 'Learn -exclude, ~or, score:, and metatag syntax',
        icon: Icons.menu_book_rounded,
        onExecute: () {
          unawaited(
            showSearchCheatsheetGuideSheet(
              context: hostContext,
              onInsertExample: (example) {
                if (fromPushedRoute) {
                  Navigator.of(context).popUntil((route) => route.isFirst);
                }
                _searchTextController.value = TextEditingValue(
                  text: example,
                  selection: TextSelection.collapsed(offset: example.length),
                );
                _clearSelection();
                if (_scrollController.hasClients) {
                  _scrollController.jumpTo(0);
                }
                _controller.submitQuery(example);
              },
            ),
          );
        },
      ),
      CommandPaletteAction(
        id: 'refresh',
        title: 'Refresh',
        subtitle: 'Reload posts on the current feed',
        icon: Icons.refresh_rounded,
        shortcutLabel: '$mod+R',
        onExecute: () => unawaited(_handleRefresh()),
      ),
      CommandPaletteAction(
        id: 'toggle_search_mode',
        title: 'Toggle Tag / Semantic Search Mode',
        subtitle: 'Switch between tag syntax and plain English search',
        icon: Icons.auto_awesome_outlined,
        shortcutLabel: '$mod+Shift+M',
        onExecute: () => unawaited(_toggleSearchBarMode()),
      ),
      if (widget.blacklistRepository != null)
        CommandPaletteAction(
          id: 'blacklist_editor',
          title: 'Blacklist Editor',
          subtitle: 'Edit hidden or blurred tag rules',
          icon: Icons.visibility_off_outlined,
          shortcutLabel: '$mod+Shift+B',
          onExecute: () => unawaited(_openBlacklistEditor()),
        ),
      CommandPaletteAction(
        id: 'switch_account',
        title: 'Switch Account',
        subtitle: 'Sign in or switch between e926 / e621 accounts',
        icon: Icons.swap_horiz_rounded,
        onExecute: () {
          showAccountSwitcherSheet(
            context: hostContext,
            accountRepository: widget.accountRepository,
            apiClient: widget.apiClient,
          );
        },
      ),
      CommandPaletteAction(
        id: 'toggle_theme_mode',
        title: 'Toggle Theme Mode',
        subtitle: 'Cycle System, Light, and Dark appearance',
        icon: Icons.brightness_6_outlined,
        onExecute: () {
          final current = widget.settingsRepository.settings.themeMode;
          final next = switch (current) {
            AppThemeMode.system => AppThemeMode.light,
            AppThemeMode.light => AppThemeMode.dark,
            AppThemeMode.dark => AppThemeMode.system,
          };
          unawaited(widget.settingsRepository.setThemeMode(next));
          _showSnackBar('Theme: ${next.name}');
        },
      ),
    ];

    unawaited(
      showCommandPaletteSheet(
        context: hostContext,
        sections: sections,
        isAnonymous: isAnonymous,
        sectionShortcuts: AppShortcutCatalog.sectionShortcutsFor(
          platform: platform,
        ),
        onSelectSection: (section) {
          if (section.id == AppSectionId.settings) {
            _openSettingsSheet(hostContext: hostContext);
            return;
          }
          if (fromPushedRoute) {
            if (currentStandaloneSection != null &&
                section.id == currentStandaloneSection) {
              AppScrollToTopScope.scrollToTop(hostContext);
              return;
            }
            final feed = _feedSectionFor(section.id);
            if (feed != null) {
              unawaited(_switchSection(feed, scrollToTopIfSame: false));
              Navigator.of(context).popUntil((route) => route.isFirst);
              return;
            }
            _openAppSection(
              section,
              scrollToTopIfSame: false,
              replaceExistingStandalone: true,
            );
            return;
          }
          _openAppSection(section, scrollToTopIfSame: true);
        },
        commands: commands,
      ).whenComplete(() {
        _isCommandPaletteOpen = false;
        _dismissSearchFocusOnReturn();
      }),
    );
  }

  void _jumpToSectionById(
    AppSectionId sectionId, {
    BuildContext? hostContext,
    AppSectionId? currentStandaloneSection,
  }) {
    if (!mounted || _sectionJumpPendingThisTick) return;
    _sectionJumpPendingThisTick = true;
    scheduleMicrotask(() => _sectionJumpPendingThisTick = false);
    if (sectionId == AppSectionId.settings) {
      _openSettingsSheet(hostContext: hostContext);
      return;
    }
    final canModerate =
        widget.permissionsController?.permissions.canModerateQueue == true;
    final section = AppSectionRegistry.byId(sectionId);
    if (!AppSectionRegistry.isSectionAvailable(
      section,
      canModerateQueue: canModerate,
    )) {
      return;
    }
    if (hostContext != null) {
      if (currentStandaloneSection == sectionId) {
        AppScrollToTopScope.scrollToTop(hostContext);
        return;
      }
      final feed = _feedSectionFor(section.id);
      if (feed != null) {
        unawaited(_switchSection(feed, scrollToTopIfSame: false));
        Navigator.of(context).popUntil((route) => route.isFirst);
        return;
      }
      _openAppSection(
        section,
        scrollToTopIfSame: false,
        replaceExistingStandalone: true,
      );
      return;
    }
    _openAppSection(section, scrollToTopIfSame: true);
  }

  AppSectionId _appSectionIdFor(SearchSection section) => switch (section) {
    SearchSection.search => AppSectionId.search,
    SearchSection.feed => AppSectionId.feed,
    SearchSection.hot => AppSectionId.hot,
    SearchSection.favorites => AppSectionId.favorites,
    SearchSection.followedTags => AppSectionId.followedTags,
    SearchSection.history => AppSectionId.history,
    SearchSection.pending => AppSectionId.pending,
    SearchSection.modqueue => AppSectionId.modqueue,
  };

  List<AppSectionInfo> _orderedNavigableMenuSections() {
    final settings = widget.settingsRepository.settings;
    final showStaffSection =
        widget.permissionsController?.permissions.canModerateQueue == true;

    bool isNavigable(AppSectionInfo s) =>
        s.id != AppSectionId.settings &&
        AppSectionRegistry.isSectionAvailable(
          s,
          canModerateQueue: showStaffSection,
        );

    final eligible = AppSectionRegistry.all
        .where(isNavigable)
        .toList(growable: false);
    if (settings.drawerSectionOrder.isNotEmpty) {
      final ordered = settings
          .orderDrawerSections(eligible)
          .where(settings.isSectionVisibleInDrawer)
          .toList(growable: false);
      if (ordered.isNotEmpty) return ordered;
    }

    final defaultOrdered = <AppSectionInfo>[
      ...AppSectionRegistry.byGroup(AppSectionGroup.feeds)
          .where(isNavigable)
          .where(settings.isSectionVisibleInDrawer),
      ...AppSectionRegistry.byGroup(AppSectionGroup.listings)
          .where(isNavigable)
          .where(settings.isSectionVisibleInDrawer),
      ...AppSectionRegistry.byGroup(AppSectionGroup.tools)
          .where(isNavigable)
          .where(settings.isSectionVisibleInDrawer),
      if (showStaffSection)
        ...AppSectionRegistry.byGroup(AppSectionGroup.staff)
            .where(isNavigable)
            .where(settings.isSectionVisibleInDrawer),
    ];
    return defaultOrdered.isNotEmpty ? defaultOrdered : eligible;
  }

  void _stepMenuSection(
    int delta, {
    BuildContext? hostContext,
    AppSectionId? currentStandaloneSection,
  }) {
    if (!mounted || delta == 0) return;
    final sections = _orderedNavigableMenuSections();
    if (sections.isEmpty) return;
    final currentId =
        currentStandaloneSection ?? _appSectionIdFor(_controller.section);
    final currentIdx = sections.indexWhere((s) => s.id == currentId);
    final baseIdx = currentIdx >= 0 ? currentIdx : 0;
    final nextIdx = (baseIdx + delta) % sections.length < 0
        ? ((baseIdx + delta) % sections.length) + sections.length
        : (baseIdx + delta) % sections.length;
    _jumpToSectionById(
      sections[nextIdx].id,
      hostContext: hostContext,
      currentStandaloneSection: currentStandaloneSection,
    );
  }

  static int? _digitFromLogicalKey(LogicalKeyboardKey key) {
    if (key == LogicalKeyboardKey.digit1) return 1;
    if (key == LogicalKeyboardKey.digit2) return 2;
    if (key == LogicalKeyboardKey.digit3) return 3;
    if (key == LogicalKeyboardKey.digit4) return 4;
    if (key == LogicalKeyboardKey.digit5) return 5;
    if (key == LogicalKeyboardKey.digit6) return 6;
    if (key == LogicalKeyboardKey.digit7) return 7;
    if (key == LogicalKeyboardKey.digit8) return 8;
    if (key == LogicalKeyboardKey.digit9) return 9;
    return null;
  }

  void _onSearchFocusChanged() {
    if (!_searchFocusNode.hasFocus && _suggestionHighlightIndex != null) {
      _suggestionHighlightIndex = null;
      _notifySearchOverlay();
    }
  }

  void _onSuggestionsListChanged() {
    if (_suggestionHighlightIndex != null) {
      _suggestionHighlightIndex = null;
      _notifySearchOverlay();
    }
  }

  void _handleSearchQueryTextChanged(
    String value, {
    required bool isSemanticMode,
  }) {
    var shouldNotify = false;
    if (_suggestionHighlightIndex != null) {
      _suggestionHighlightIndex = null;
      shouldNotify = true;
    }
    if (_quickJumpDismissed || _semanticPreviewDismissed) {
      _quickJumpDismissed = false;
      _semanticPreviewDismissed = false;
      shouldNotify = true;
    }
    if (shouldNotify) {
      _notifySearchOverlay();
    }
    if (E621UrlRouter.parse(value) != null) {
      _semanticDebounceTimer?.cancel();
      _controller.clearSuggestions();
      _notifySearchOverlay();
      return;
    }
    if (isSemanticMode) {
      _controller.clearSuggestions();
      _scheduleSemanticTranslation(value);
      return;
    }
    final cursor = _searchTextController.selection.baseOffset;
    _controller.onQueryInputChanged(value, cursor);
  }

  ({
    E621UrlTarget? parsedUrlTarget,
    List<AppSectionInfo> quickJumpSections,
    List<TagSuggestion> tagSuggestions,
    SemanticQueryTranslation? semanticTranslation,
  })
  _computeSearchOverlayItems({
    required bool isSemanticMode,
    required bool canModerate,
  }) {
    final hasFocus = _searchFocusNode.hasFocus;
    final text = _searchTextController.text;
    final parsedUrlTarget = (!hasFocus || _quickJumpDismissed)
        ? null
        : E621UrlRouter.parse(text);
    final quickJumpSections =
        (!hasFocus || _quickJumpDismissed || parsedUrlTarget != null)
        ? const <AppSectionInfo>[]
        : AppSectionRegistry.matchQuery(text, canModerateQueue: canModerate);
    final tagSuggestions = (isSemanticMode || !hasFocus)
        ? const <TagSuggestion>[]
        : _controller.suggestions;
    final semanticTranslation =
        (isSemanticMode &&
            hasFocus &&
            !_semanticPreviewDismissed &&
            parsedUrlTarget == null &&
            text.trim().isNotEmpty)
        ? _cachedSemanticTranslation
        : null;
    return (
      parsedUrlTarget: parsedUrlTarget,
      quickJumpSections: quickJumpSections,
      tagSuggestions: tagSuggestions,
      semanticTranslation: semanticTranslation,
    );
  }

  bool _hasVisibleSearchOverlay() {
    final isSemanticMode =
        widget.settingsRepository.settings.searchBarMode ==
        SearchBarMode.semantic;
    final canModerate =
        widget.permissionsController?.permissions.canModerateQueue == true;
    final overlay = _computeSearchOverlayItems(
      isSemanticMode: isSemanticMode,
      canModerate: canModerate,
    );
    return overlay.parsedUrlTarget != null ||
        overlay.quickJumpSections.isNotEmpty ||
        overlay.tagSuggestions.isNotEmpty ||
        (overlay.semanticTranslation != null &&
            (overlay.semanticTranslation!.tags.isNotEmpty ||
                overlay.semanticTranslation!.suggestions.isNotEmpty));
  }

  void _dismissSearchOverlays() {
    _controller.clearSuggestions();
    _quickJumpDismissed = true;
    _semanticPreviewDismissed = true;
    _suggestionHighlightIndex = null;
    _notifySearchOverlay();
  }

  void _acceptHighlightedOverlayItem(
    int index, {
    required List<AppSectionInfo> quickJump,
    required List<TagSuggestion> tags,
  }) {
    _suggestionHighlightIndex = null;
    if (index < quickJump.length) {
      _onQuickJumpSelected(quickJump[index]);
    } else {
      final tagIndex = index - quickJump.length;
      if (tagIndex >= 0 && tagIndex < tags.length) {
        _onSuggestionSelected(tags[tagIndex].name);
      }
    }
    _notifySearchOverlay();
  }

  KeyEventResult _handleSearchFocusKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    final hasModifier =
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isAltPressed;
    final key = event.logicalKey;

    if (key == LogicalKeyboardKey.escape && !hasModifier) {
      _lastConsumedSearchFocusEvent = event;
      if (event is KeyDownEvent) {
        if (_hasVisibleSearchOverlay()) {
          _dismissSearchOverlays();
        } else {
          _dismissSearchFocus();
        }
      }
      return KeyEventResult.handled;
    }

    if (hasModifier) return KeyEventResult.ignored;

    final isSemanticMode =
        widget.settingsRepository.settings.searchBarMode ==
        SearchBarMode.semantic;
    final canModerate =
        widget.permissionsController?.permissions.canModerateQueue == true;
    final overlay = _computeSearchOverlayItems(
      isSemanticMode: isSemanticMode,
      canModerate: canModerate,
    );
    final quickJump = overlay.quickJumpSections;
    final tags = overlay.tagSuggestions;
    final total = quickJump.length + tags.length;
    if (total == 0) return KeyEventResult.ignored;

    if (key == LogicalKeyboardKey.arrowDown) {
      _lastConsumedSearchFocusEvent = event;
      final current = _suggestionHighlightIndex;
      _suggestionHighlightIndex = current == null ? 0 : (current + 1) % total;
      _notifySearchOverlay();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _lastConsumedSearchFocusEvent = event;
      final current = _suggestionHighlightIndex;
      _suggestionHighlightIndex = current == null
          ? total - 1
          : (current - 1 + total) % total;
      _notifySearchOverlay();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.tab && !keyboard.isShiftPressed) {
      _lastConsumedSearchFocusEvent = event;
      if (event is KeyDownEvent) {
        final target = (_suggestionHighlightIndex ?? 0).clamp(0, total - 1);
        _acceptHighlightedOverlayItem(target, quickJump: quickJump, tags: tags);
      }
      return KeyEventResult.handled;
    }
    if ((key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter) &&
        _suggestionHighlightIndex != null) {
      _lastConsumedSearchFocusEvent = event;
      if (event is KeyDownEvent) {
        final target = _suggestionHighlightIndex!.clamp(0, total - 1);
        _acceptHighlightedOverlayItem(target, quickJump: quickJump, tags: tags);
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _focusAndSelectAllSearch() {
    final wasSelecting = _isSelectionMode;
    if (wasSelecting) {
      _clearSelection();
    }
    if (_focusedPostIndex != null) {
      setState(() {
        _focusedPostIndex = null;
        _keyboardSelectAnchorIndex = null;
        _keyboardSelectBaseIds = const <int>{};
      });
    }
    if (_quickJumpDismissed || _semanticPreviewDismissed) {
      _quickJumpDismissed = false;
      _semanticPreviewDismissed = false;
      _notifySearchOverlay();
    }
    void applyFocusAndSelect() {
      if (!mounted) return;
      _searchFocusNode.requestFocus();
      final len = _searchTextController.text.length;
      _searchTextController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: len,
      );
    }

    if (wasSelecting) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => applyFocusAndSelect(),
      );
    } else {
      applyFocusAndSelect();
    }
  }

  int _findVerticalGridNeighbor(
    int currentIndex, {
    required int deltaRow,
    required List<PostSummary> displayPosts,
  }) {
    final layout = _lastGridLayout;
    if (layout != null && layout.items.length == displayPosts.length) {
      final items = layout.items;
      final currentTile = items[currentIndex];
      final targetRow = currentTile.rowIndex + deltaRow;
      final currentCenterX =
          currentTile.geometry.crossAxisOffset +
          currentTile.geometry.crossAxisExtent / 2.0;

      int? bestIndex;
      var bestDistance = double.infinity;
      for (var i = 0; i < items.length; i++) {
        if (items[i].rowIndex != targetRow) continue;
        final geom = items[i].geometry;
        final centerX = geom.crossAxisOffset + geom.crossAxisExtent / 2.0;
        final dist = (centerX - currentCenterX).abs();
        if (dist < bestDistance) {
          bestDistance = dist;
          bestIndex = i;
        }
      }
      return bestIndex ?? currentIndex;
    }
    final cols = math.max(1, _lastResolvedGridColumns);
    return (currentIndex + deltaRow * cols).clamp(0, displayPosts.length - 1);
  }

  void _moveGridFocus(
    TraversalDirection direction, {
    required bool extendSelection,
  }) {
    final state = _currentFeedDisplayState;
    final displayPosts = state.visibleDisplayPosts;
    if (displayPosts.isEmpty) return;

    // Clear any stray control focus so Enter/Space strictly target the active
    // 2D grid cursor without double-activating an unrelated button or InkWell.
    final primary = FocusManager.instance.primaryFocus;
    if (primary != null && primary is! FocusScopeNode) {
      primary.unfocus();
    }

    final int current;
    final int nextIndex;
    if (_focusedPostIndex == null) {
      current = 0;
      nextIndex = 0;
    } else {
      current = _focusedPostIndex!.clamp(0, displayPosts.length - 1);
      nextIndex = switch (direction) {
        TraversalDirection.left => (current - 1).clamp(
          0,
          displayPosts.length - 1,
        ),
        TraversalDirection.right => (current + 1).clamp(
          0,
          displayPosts.length - 1,
        ),
        TraversalDirection.up => _findVerticalGridNeighbor(
          current,
          deltaRow: -1,
          displayPosts: displayPosts,
        ),
        TraversalDirection.down => _findVerticalGridNeighbor(
          current,
          deltaRow: 1,
          displayPosts: displayPosts,
        ),
      };
    }

    if (extendSelection && !_isBatchRunning) {
      if (_keyboardSelectAnchorIndex == null) {
        _keyboardSelectAnchorIndex = current;
        _keyboardSelectBaseIds = Set<int>.of(_selectedPostIds);
      }
      final anchor = _keyboardSelectAnchorIndex!.clamp(
        0,
        displayPosts.length - 1,
      );
      final start = math.min(anchor, nextIndex);
      final end = math.max(anchor, nextIndex);
      final updated = Set<int>.of(_keyboardSelectBaseIds);
      for (var i = start; i <= end; i++) {
        final post = displayPosts[i];
        if (!state.blurredPostIds.contains(post.id)) {
          updated.add(post.id);
        }
      }
      setState(() {
        _focusedPostIndex = nextIndex;
        _selectedPostIds
          ..clear()
          ..addAll(updated);
      });
    } else {
      _keyboardSelectAnchorIndex = null;
      _keyboardSelectBaseIds = const <int>{};
      setState(() {
        _focusedPostIndex = nextIndex;
      });
    }
    _scrollFocusedGridTileIntoView(nextIndex);
  }

  void _scrollFocusedGridTileIntoView(int index) {
    if (!mounted || !_scrollController.hasClients) return;
    final layout = _lastGridLayout;
    if (layout == null || index < 0 || index >= layout.items.length) return;

    var precedingExtent = 0.0;
    final renderObj = _gridSliverKey.currentContext?.findRenderObject();
    if (renderObj is RenderSliver && renderObj.attached) {
      precedingExtent = renderObj.constraints.precedingScrollExtent;
    }

    final geom = layout.items[index].geometry;
    final tileTop = precedingExtent + geom.scrollOffset;
    final tileBottom = precedingExtent + geom.trailingScrollOffset;
    final pos = _scrollController.position;
    final safePadding = MediaQuery.paddingOf(context);
    final topInset = safePadding.top + 12.0;
    final bottomInset = safePadding.bottom + 148.0;
    final visibleTop = pos.pixels + topInset;
    final visibleBottom = pos.pixels + pos.viewportDimension - bottomInset;

    if (tileTop < visibleTop) {
      final target = (tileTop - topInset).clamp(
        pos.minScrollExtent,
        pos.maxScrollExtent,
      );
      if ((target - pos.pixels).abs() > 0.5) {
        unawaited(
          _scrollController.animateTo(
            target,
            duration: const Duration(milliseconds: 120),
            curve: Curves.easeOutCubic,
          ),
        );
      }
    } else if (tileBottom > visibleBottom) {
      final target = (tileBottom - pos.viewportDimension + bottomInset).clamp(
        pos.minScrollExtent,
        pos.maxScrollExtent,
      );
      if ((target - pos.pixels).abs() > 0.5) {
        unawaited(
          _scrollController.animateTo(
            target,
            duration: const Duration(milliseconds: 120),
            curve: Curves.easeOutCubic,
          ),
        );
      }
    }
  }

  bool _handleSearchScreenKeyEvent(KeyEvent event) {
    if (identical(event, _lastConsumedSearchFocusEvent)) return false;
    final isKeyDown = event is KeyDownEvent;
    final isKeyDownOrRepeat = isKeyDown || event is KeyRepeatEvent;
    if (!isKeyDownOrRepeat) return false;

    final platform = Theme.of(context).platform;
    final keyboard = HardwareKeyboard.instance;
    final primaryMod = isPrimaryModifierPressed(platform);
    final shift = keyboard.isShiftPressed;
    final alt = keyboard.isAltPressed;
    final anyMod = keyboard.isControlPressed || keyboard.isMetaPressed || alt;
    final key = event.logicalKey;

    // Ctrl+B toggles Navigation Drawer (open or closed).
    if (isKeyDown &&
        primaryMod &&
        !shift &&
        !alt &&
        key == LogicalKeyboardKey.keyB) {
      _toggleRootDrawer();
      return true;
    }

    // Layer 1: When the Navigation Drawer is open, handle Esc and global
    // shortcuts while letting arrows/Enter/Tab navigate the drawer itself.
    if (_isDrawerOpen) {
      if (isKeyDown && !anyMod && !shift && key == LogicalKeyboardKey.escape) {
        _closeRootDrawer();
        return true;
      }
      if (isKeyDown && primaryMod && !shift && !alt) {
        if (key == LogicalKeyboardKey.keyK) {
          _closeRootDrawer();
          _openCommandPalette(context);
          return true;
        }
        if (key == LogicalKeyboardKey.comma) {
          _closeRootDrawer();
          _openSettingsSheet();
          return true;
        }
        if (key == LogicalKeyboardKey.slash) {
          _closeRootDrawer();
          _openShortcutsGuide(context);
          return true;
        }
        if (key == LogicalKeyboardKey.arrowUp) {
          _closeRootDrawer();
          _stepMenuSection(-1);
          return true;
        }
        if (key == LogicalKeyboardKey.arrowDown) {
          _closeRootDrawer();
          _stepMenuSection(1);
          return true;
        }
        final digit = _digitFromLogicalKey(key);
        if (digit != null) {
          final sectionId = AppShortcutCatalog.quickJumpDigitSections[digit];
          if (sectionId != null) {
            _closeRootDrawer();
            _jumpToSectionById(sectionId);
            return true;
          }
        }
      }
      if (isKeyDown && !anyMod && !shift && key == LogicalKeyboardKey.f1) {
        _closeRootDrawer();
        _openShortcutsGuide(context);
        return true;
      }
      return false;
    }

    // Global & Search-bar modifier shortcuts (work whether search bar is
    // focused or unfocused).
    if (isKeyDown && primaryMod && !shift && !alt) {
      if (key == LogicalKeyboardKey.keyK) {
        _openCommandPalette(context);
        return true;
      }
      if (key == LogicalKeyboardKey.comma) {
        _openSettingsSheet();
        return true;
      }
      if (key == LogicalKeyboardKey.slash) {
        _openShortcutsGuide(context);
        return true;
      }
      if (key == LogicalKeyboardKey.keyL) {
        _focusAndSelectAllSearch();
        return true;
      }
      if (key == LogicalKeyboardKey.keyF) {
        unawaited(_openFilters());
        return true;
      }
      if (key == LogicalKeyboardKey.keyS) {
        unawaited(_bookmarkCurrentSearch());
        return true;
      }
      if (key == LogicalKeyboardKey.keyR) {
        unawaited(_handleRefresh());
        return true;
      }
      if (key == LogicalKeyboardKey.keyG) {
        if (!widget.settingsRepository.settings.isInfiniteView) {
          unawaited(_openJumpToPageDialog());
        }
        return true;
      }
      if (key == LogicalKeyboardKey.arrowUp) {
        _stepMenuSection(-1);
        return true;
      }
      if (key == LogicalKeyboardKey.arrowDown) {
        _stepMenuSection(1);
        return true;
      }
      if (!isEditableTextFocused() &&
          !widget.settingsRepository.settings.isInfiniteView) {
        if (key == LogicalKeyboardKey.arrowLeft) {
          if (_controller.canGoPrevious) {
            unawaited(_changePage(_controller.previousPage));
          }
          return true;
        }
        if (key == LogicalKeyboardKey.arrowRight) {
          if (_controller.canGoNext) {
            unawaited(_changePage(_controller.nextPage));
          }
          return true;
        }
      }
      final digit = _digitFromLogicalKey(key);
      if (digit != null) {
        final sectionId = AppShortcutCatalog.quickJumpDigitSections[digit];
        if (sectionId != null) {
          _jumpToSectionById(sectionId);
          return true;
        }
      }
    }

    if (isKeyDown && primaryMod && shift && !alt) {
      if (key == LogicalKeyboardKey.keyX) {
        unawaited(_clearSearch());
        return true;
      }
      if (key == LogicalKeyboardKey.keyM) {
        unawaited(_toggleSearchBarMode());
        return true;
      }
      if (key == LogicalKeyboardKey.keyB &&
          widget.blacklistRepository != null) {
        unawaited(_openBlacklistEditor());
        return true;
      }
    }

    if (isKeyDown && !anyMod && !shift) {
      if (key == LogicalKeyboardKey.f1) {
        _openShortcutsGuide(context);
        return true;
      }
      if (key == LogicalKeyboardKey.f5) {
        unawaited(_handleRefresh());
        return true;
      }
      if (key == LogicalKeyboardKey.pageUp) {
        if (widget.settingsRepository.settings.isInfiniteView) {
          if (_scrollController.hasClients) {
            final step = _scrollController.position.viewportDimension * 0.85;
            final target = (_scrollController.offset - step).clamp(
              0.0,
              _scrollController.position.maxScrollExtent,
            );
            unawaited(
              _scrollController.animateTo(
                target,
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
              ),
            );
          }
        } else if (_controller.canGoPrevious) {
          unawaited(_changePage(_controller.previousPage));
        }
        return true;
      }
      if (key == LogicalKeyboardKey.pageDown) {
        if (widget.settingsRepository.settings.isInfiniteView) {
          if (_scrollController.hasClients) {
            final step = _scrollController.position.viewportDimension * 0.85;
            final target = (_scrollController.offset + step).clamp(
              0.0,
              _scrollController.position.maxScrollExtent,
            );
            unawaited(
              _scrollController.animateTo(
                target,
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
              ),
            );
          }
        } else if (_controller.canGoNext) {
          unawaited(_changePage(_controller.nextPage));
        }
        return true;
      }
    }

    // All remaining bindings require that no editable text field is focused
    // (search-bar Escape/Up/Down/Tab/Enter are handled in _handleSearchFocusKeyEvent).
    if (isEditableTextFocused()) return false;

    // Alt+Left / Alt+Right page stepping (outside text inputs so macOS
    // Option+Left/Right word navigation stays intact).
    if (isKeyDown &&
        alt &&
        !keyboard.isControlPressed &&
        !keyboard.isMetaPressed &&
        !shift &&
        !widget.settingsRepository.settings.isInfiniteView) {
      if (key == LogicalKeyboardKey.arrowLeft) {
        if (_controller.canGoPrevious) {
          unawaited(_changePage(_controller.previousPage));
        }
        return true;
      }
      if (key == LogicalKeyboardKey.arrowRight) {
        if (_controller.canGoNext) {
          unawaited(_changePage(_controller.nextPage));
        }
        return true;
      }
    }

    // Unmodified `?` opens Keyboard Shortcuts Guide outside text inputs.
    if (isKeyDown &&
        !keyboard.isControlPressed &&
        !keyboard.isMetaPressed &&
        !alt &&
        (key == LogicalKeyboardKey.question ||
            (key == LogicalKeyboardKey.slash && shift) ||
            event.character == '?')) {
      _openShortcutsGuide(context);
      return true;
    }

    // Ctrl+A selects all loaded posts on current page when outside text inputs.
    if (isKeyDown &&
        primaryMod &&
        !shift &&
        !alt &&
        key == LogicalKeyboardKey.keyA) {
      _selectAllVisible();
      return true;
    }

    // Escape priority unwinding when search bar is not focused:
    // Layer 2: dismiss leftover overlays -> Layer 3: unfocus search ->
    // Layer 4: exit multi-select -> Layer 5: clear grid focus cursor.
    if (isKeyDown && !anyMod && !shift && key == LogicalKeyboardKey.escape) {
      if (_hasVisibleSearchOverlay()) {
        _dismissSearchOverlays();
        return true;
      }
      if (_searchFocusNode.hasFocus) {
        _dismissSearchFocus();
        return true;
      }
      if (_isSelectionMode) {
        if (_isBatchRunning) {
          _cancelBatchAction();
        } else {
          _clearSelection();
        }
        return true;
      }
      if (_focusedPostIndex != null) {
        setState(() {
          _focusedPostIndex = null;
          _keyboardSelectAnchorIndex = null;
          _keyboardSelectBaseIds = const <int>{};
        });
        return true;
      }
      return false;
    }

    // 2D Post Grid navigation & Shift+Arrow range selection.
    if (!keyboard.isControlPressed && !keyboard.isMetaPressed && !alt) {
      if (key == LogicalKeyboardKey.arrowUp) {
        _moveGridFocus(TraversalDirection.up, extendSelection: shift);
        return true;
      }
      if (key == LogicalKeyboardKey.arrowDown) {
        _moveGridFocus(TraversalDirection.down, extendSelection: shift);
        return true;
      }
      if (key == LogicalKeyboardKey.arrowLeft) {
        _moveGridFocus(TraversalDirection.left, extendSelection: shift);
        return true;
      }
      if (key == LogicalKeyboardKey.arrowRight) {
        _moveGridFocus(TraversalDirection.right, extendSelection: shift);
        return true;
      }
    }

    if (isKeyDown && !anyMod && !shift) {
      if (key == LogicalKeyboardKey.space) {
        final primary = FocusManager.instance.primaryFocus;
        final hasFocusedControl = primary != null && primary is! FocusScopeNode;
        if (_focusedPostIndex == null && hasFocusedControl) {
          return false;
        }
        final state = _currentFeedDisplayState;
        final posts = state.visibleDisplayPosts;
        if (posts.isEmpty) return false;
        final targetIndex = (_focusedPostIndex ?? 0).clamp(0, posts.length - 1);
        final post = posts[targetIndex];
        setState(() {
          _focusedPostIndex = targetIndex;
          if (!_isBatchRunning && !state.blurredPostIds.contains(post.id)) {
            if (_selectedPostIds.contains(post.id)) {
              _selectedPostIds.remove(post.id);
            } else {
              _selectedPostIds.add(post.id);
            }
            _keyboardSelectAnchorIndex = targetIndex;
            _keyboardSelectBaseIds = Set<int>.of(_selectedPostIds);
          }
        });
        _scrollFocusedGridTileIntoView(targetIndex);
        return true;
      }
      if (key == LogicalKeyboardKey.enter ||
          key == LogicalKeyboardKey.numpadEnter) {
        final focused = _focusedPostIndex;
        if (focused == null) return false;
        final posts = _currentFeedDisplayState.visibleDisplayPosts;
        if (focused >= 0 && focused < posts.length) {
          _openPostViewer(posts[focused]);
          return true;
        }
      }
    }

    return false;
  }

  Future<void> _openSearchCheatsheetFromPrompt() async {
    _cheatsheetPromptDismissed = true;
    _notifySearchOverlay();
    await widget.settingsRepository.setHasSeenSearchCheatsheetGuide(true);
    if (!mounted) return;
    await showSearchCheatsheetGuideSheet(
      context: context,
      onInsertExample: (example) {
        _searchTextController.value = TextEditingValue(
          text: example,
          selection: TextSelection.collapsed(offset: example.length),
        );
        _clearSelection();
        if (_scrollController.hasClients) {
          _scrollController.jumpTo(0);
        }
        _controller.submitQuery(example);
      },
    );
  }

  Future<void> _dismissSearchCheatsheetPrompt() async {
    _cheatsheetPromptDismissed = true;
    _notifySearchOverlay();
    await widget.settingsRepository.setHasSeenSearchCheatsheetGuide(true);
  }

  Future<void> _toggleSearchBarMode() async {
    final current = widget.settingsRepository.settings.searchBarMode;
    final next = current == SearchBarMode.tags
        ? SearchBarMode.semantic
        : SearchBarMode.tags;
    _controller.clearSuggestions();
    _semanticPreviewDismissed = false;
    _notifySearchOverlay();
    if (next == SearchBarMode.semantic) {
      _scheduleSemanticTranslation(_searchTextController.text);
    } else {
      _semanticDebounceTimer?.cancel();
    }
    await widget.settingsRepository.setSearchBarMode(next);
  }

  void _dismissSearchFocus() {
    _searchFocusNode.unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
    _searchFocusNode.enclosingScope?.unfocus();
  }

  void _dismissSearchFocusOnReturn() {
    if (!mounted) return;
    _dismissSearchFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _dismissSearchFocus();
    });
  }

  void _onRootDrawerMounted() {
    _mountedDrawerCount++;
    _dismissSearchFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _mountedDrawerCount > 0) {
        _drawerFocusSuppressed.value = true;
      }
    });
  }

  void _onRootDrawerDisposed() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _mountedDrawerCount = math.max(0, _mountedDrawerCount - 1);
      if (mounted && _mountedDrawerCount == 0) {
        _drawerFocusSuppressed.value = false;
      }
    });
  }

  void _submitSearchInput(String value, {required bool isSemanticMode}) {
    _dismissSearchFocus();
    _clearSelection();
    _semanticDebounceTimer?.cancel();
    if (!_quickJumpDismissed || !_semanticPreviewDismissed) {
      _quickJumpDismissed = true;
      _semanticPreviewDismissed = true;
      _notifySearchOverlay();
    }
    final urlTarget = E621UrlRouter.parse(value);
    if (urlTarget != null) {
      _controller.clearSuggestions();
      if (urlTarget is! E621PostSearchTarget) {
        final restored = _controller.rawQuery;
        _searchTextController.value = TextEditingValue(
          text: restored,
          selection: TextSelection.collapsed(offset: restored.length),
        );
      }
      unawaited(_openParsedE621Url(urlTarget));
      return;
    }
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
    if (!isSemanticMode) {
      _controller.submitQuery(value);
      return;
    }
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      _controller.submitQuery('');
      return;
    }
    final translation =
        (trimmed == _cachedSemanticQuery && _cachedSemanticTranslation != null)
        ? _cachedSemanticTranslation!
        : _semanticSearchService.translatePhraseToQuery(trimmed);
    _cachedSemanticQuery = trimmed;
    _cachedSemanticTranslation = translation;
    final compiled = translation.compiledQuery.isNotEmpty
        ? translation.compiledQuery
        : trimmed;
    _controller.submitQuery(compiled);
    if (compiled != trimmed) {
      _showSnackBar('Searching tags: $compiled');
    }
  }

  Future<void> _initNotificationDeepLink() async {
    FollowedTagsSyncScheduler.setOnOpenSection(_handleNotificationSection);
    final initial = await FollowedTagsSyncScheduler.consumeInitialSection();
    if (initial != null && mounted) {
      _handleNotificationSection(initial);
    }
  }

  void _handleNotificationSection(String section) {
    if (!mounted) return;
    if (section == 'followed_tags') {
      final followedRepo = widget.followedTagsRepository;
      if (followedRepo != null) {
        unawaited(followedRepo.refreshNewPostIds());
      }
      if (_controller.isFollowedTagsSection) {
        unawaited(_controller.refresh());
      } else {
        unawaited(_switchSection(SearchSection.followedTags));
      }
    }
  }

  @override
  void dispose() {
    AppRootDrawerOpener.unregister(_openRootDrawer);
    _dragAutoScrollTimer?.cancel();
    _gridViewedFlushTimer?.cancel();
    _infiniteScrollPreloadTimer?.cancel();
    _semanticDebounceTimer?.cancel();
    _batchCancelToken?.cancel('Screen disposed');
    _commentsPrefetchCancelToken?.cancel('Screen disposed');
    FollowedTagsSyncScheduler.setOnOpenSection(null);
    if (_shareInChannelRegistered) {
      IncomingShareService.instance.detach(_handleIncomingShare);
      _shareInChannel.setMethodCallHandler(null);
    }
    _scrollController.removeListener(_onGridScrollForViewedTracking);
    _scrollController.removeListener(_onGridScrollForInfinitePreload);
    _searchFocusNode.removeListener(_onSearchFocusChanged);
    _controller.suggestionsNotifier.removeListener(_onSuggestionsListChanged);
    _searchTextController.dispose();
    _searchFocusNode.dispose();
    _drawerScrollController.dispose();
    _rootDrawerFocusScopeNode.dispose();
    _drawerFocusSuppressed.dispose();
    _searchOverlayRevision.dispose();
    _batchProgressNotifier.dispose();
    _topFeedbackTimer?.cancel();
    _topFeedbackNotifier.dispose();
    _desktopRailScrollOffset.dispose();
    _controller.removeListener(_onControllerChanged);
    widget.settingsRepository.removeListener(_onSettingsChanged);
    widget.blacklistRepository?.removeListener(_onBlacklistChanged);
    widget.viewHistoryRepository?.removeListener(_onViewHistoryChanged);
    widget.permissionsController?.removeListener(_onPermissionsChanged);
    _networkStatus.removeListener(_onNetworkStatusChanged);
    _fallbackDownloadQueue?.dispose();
    _scrollController.dispose();
    _controller.dispose();
    super.dispose();
  }

  bool _pruneSelectionToSelectable() {
    if (_isBatchRunning || _selectedPostIds.isEmpty) return false;
    final selectableIds = _computeSelectableAndSwipeablePosts()
        .map((p) => p.id)
        .toSet();
    final previousCount = _selectedPostIds.length;
    _selectedPostIds.removeWhere((id) => !selectableIds.contains(id));
    return _selectedPostIds.length != previousCount;
  }

  void _onControllerChanged() {
    _invalidateFeedDisplayCache();
    final activeAccountId = widget.accountRepository.activeAccount?.id;
    if (activeAccountId != _lastObservedAccountId) {
      _lastObservedAccountId = activeAccountId;
      _sectionScrollOffsets.clear();
      _gridMarkedViewedIds.clear();
      _syncBlacklistForActiveAccount();
      _viewedPostIds =
          widget.viewHistoryRepository?.cachedViewedPostIds ?? const <int>{};
      unawaited(_loadViewedIdsFromRepository());
    }
    if (_controller.section != _lastObservedSection) {
      _lastObservedSection = _controller.section;
      final restoredQuery = _controller.rawQuery;
      if (_searchTextController.text != restoredQuery) {
        _searchTextController.value = TextEditingValue(
          text: restoredQuery,
          selection: TextSelection.collapsed(offset: restoredQuery.length),
        );
      }
    }
    final pageSignature =
        '${_controller.section.name}|${_controller.currentPage}|${_controller.rawQuery}';
    if (pageSignature != _lastGridPageSignature) {
      _lastGridPageSignature = pageSignature;
      _gridMarkedViewedIds.clear();
      _focusedPostIndex = null;
      _keyboardSelectAnchorIndex = null;
      _keyboardSelectBaseIds = const <int>{};
      _invalidateFeedDisplayCache();
    } else if (_focusedPostIndex != null) {
      final visibleCount = _currentFeedDisplayState.visibleDisplayPosts.length;
      if (visibleCount == 0) {
        _focusedPostIndex = null;
        _keyboardSelectAnchorIndex = null;
        _keyboardSelectBaseIds = const <int>{};
      } else if (_focusedPostIndex! >= visibleCount) {
        _focusedPostIndex = visibleCount - 1;
      }
    }
    _maybePrefetchVisiblePostsData();
    if (_pruneSelectionToSelectable() && mounted) {
      setState(() {});
    }
  }

  void _onPermissionsChanged() {
    _maybePrefetchVisiblePostsData();
  }

  void _maybePrefetchVisiblePostsData() {
    if (!widget.enableFeedPreloading || _controller.isLoading) return;
    if (_networkStatus.isOffline) {
      _commentsPrefetchCancelToken?.cancel('Offline');
      _commentsPrefetchCancelToken = null;
      _lastPrefetchedCommentsKey = null;
      return;
    }
    final account = widget.accountRepository.activeAccount;
    if (account == null) return;
    final visible = _computeSelectableAndSwipeablePosts();
    if (visible.isEmpty) return;
    final canApprovePosts =
        widget.permissionsController?.permissions.canApprovePosts == true;
    final lowDataMode = _effectiveLowDataMode;
    final batchKey =
        '${account.host}|${account.username ?? ''}|$canApprovePosts|$lowDataMode|'
        '${visible.map((p) => p.id).join(',')}';
    if (batchKey == _lastPrefetchedCommentsKey) return;
    _lastPrefetchedCommentsKey = batchKey;

    _commentsPrefetchCancelToken?.cancel(
      lowDataMode ? 'LowDataMode' : 'NewPage',
    );
    if (lowDataMode) {
      _commentsPrefetchCancelToken = null;
      PostViewCache.instance.putPostSummaries(account, visible);
      return;
    }

    final token = CancelToken();
    _commentsPrefetchCancelToken = token;
    unawaited(
      PostViewPrefetcher(widget.apiClient).prefetchForPosts(
        account: account,
        posts: visible,
        canApprovePosts: canApprovePosts,
        includeComments: true,
        lowDataMode: false,
        cancelToken: token,
      ),
    );
  }

  void _onNetworkStatusChanged() {
    _syncPreloadPolicy();
    _maybePrefetchVisiblePostsData();
  }

  void _onSettingsChanged() {
    _invalidateFeedDisplayCache();
    final settings = widget.settingsRepository.settings;
    final nextInfiniteViewMode = settings.isInfiniteView;
    if (nextInfiniteViewMode != _lastInfiniteViewMode) {
      _lastInfiniteViewMode = nextInfiniteViewMode;
      _currentVisiblePostIndex = 0;
      _sectionScrollOffsets.clear();
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
      unawaited(_controller.setInfiniteViewMode(nextInfiniteViewMode));
    }
    final configuredPageSize = settings.postsPerPage;
    if (configuredPageSize != _controller.pageSize) {
      _currentVisiblePostIndex = 0;
      _sectionScrollOffsets.clear();
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
      _controller.setPageSize(configuredPageSize);
    }
    unawaited(_loadViewedIdsFromRepository());
    _scheduleInitialViewportViewedCheck();
    _pruneSelectionToSelectable();
    _syncPreloadPolicy();
    _maybePrefetchVisiblePostsData();
  }

  void _syncPreloadPolicy() {
    final nextRes = _effectiveGridResolution;
    final nextViewerRes = _effectiveViewerResolution;
    final nextShouldPreload = _shouldPreloadNow;
    final nextShouldPreloadViewer = _shouldPreloadViewerNow;
    final nextColumns = widget.settingsRepository.settings.gridColumns;
    final nextLowDataMode = _effectiveLowDataMode;
    final nextIsOffline = _networkStatus.isOffline;
    if (nextRes != _lastEffectiveGridResolution ||
        nextViewerRes != _lastEffectiveViewerResolution ||
        nextShouldPreload != _lastShouldPreload ||
        nextShouldPreloadViewer != _lastShouldPreloadViewer ||
        nextColumns != _lastGridColumns ||
        nextLowDataMode != _lastLowDataMode ||
        nextIsOffline != _lastIsOffline) {
      _lastEffectiveGridResolution = nextRes;
      _lastEffectiveViewerResolution = nextViewerRes;
      _lastShouldPreload = nextShouldPreload;
      _lastShouldPreloadViewer = nextShouldPreloadViewer;
      _lastGridColumns = nextColumns;
      _lastLowDataMode = nextLowDataMode;
      _lastIsOffline = nextIsOffline;
      _controller.onPreloadPolicyChanged();
    }
  }

  Future<void> _changePage(Future<void> Function() action) async {
    _clearSelection();
    final beforePage = _controller.currentPage;
    await action();
    if (mounted &&
        _controller.currentPage != beforePage &&
        _scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
  }

  Future<void> _openJumpToPageDialog() async {
    _dismissSearchFocus();
    _controller.clearSuggestions();
    final result = await showDialog<_JumpTarget>(
      context: context,
      builder: (_) => _JumpToPageDialog(
        currentPage: _controller.currentPage,
        allowKeyset: !_controller.isHistorySection,
        onCountPosts: _controller.isHistorySection
            ? null
            : () async {
                final account = widget.accountRepository.activeAccount;
                if (account == null) return null;
                return DiscoveryApi(widget.apiClient).fetchPostCount(
                  account: account,
                  tags: _controller.effectiveRemoteTagsParam,
                );
              },
      ),
    );
    _dismissSearchFocusOnReturn();
    if (result == null || !mounted) return;
    if (result.keysetCursor != null) {
      await _changePage(() => _controller.jumpToKeyset(result.keysetCursor!));
    } else if (result.pageNumber != null) {
      await _changePage(() => _controller.goToPage(result.pageNumber!));
    }
  }

  Future<void> _openBlacklistEditor() async {
    _dismissSearchFocus();
    final repo = widget.blacklistRepository;
    final account = widget.accountRepository.activeAccount;
    if (repo == null || account == null) return;
    await showBlacklistEditorSheet(
      context: context,
      repository: repo,
      account: account,
      apiClient: widget.apiClient,
      tagDatabaseRepository: widget.tagDatabaseRepository,
    );
    _dismissSearchFocusOnReturn();
  }

  void _openReverseImageSearchScreen({
    String? initialFilePath,
    String? initialUrl,
  }) {
    _dismissSearchFocus();
    _controller.clearSuggestions();
    Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => ReverseImageSearchScreen(
              accountRepository: widget.accountRepository,
              apiClient: widget.apiClient,
              storageService: _storageService,
              imageCache: widget.imageCacheService,
              initialFilePath: initialFilePath,
              initialUrl: initialUrl,
              autoSearchInitial: initialFilePath != null || initialUrl != null,
              onOpenPost: (post, allMatches) =>
                  _openPostListInViewer(post, allMatches),
            ),
          ),
        )
        .whenComplete(_dismissSearchFocusOnReturn);
  }

  Future<void> _bookmarkCurrentSearch() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) {
      _showSnackBar('Sign in to save searches to your account.');
      return;
    }
    final query = _controller.effectiveRemoteTagsParam.trim();
    if (query.isEmpty) {
      _showSnackBar('Enter tags or apply filters before saving a search.');
      return;
    }
    try {
      await SiteListingsApi(widget.apiClient)
          .createSavedSearch(account: account, query: query, isTracked: true);
      if (mounted) {
        _showSnackBar('Saved search "$query"');
      }
    } on ApiException catch (error) {
      if (mounted) _showSnackBar(error.message);
    } catch (_) {
      if (mounted) _showSnackBar('Could not save this search.');
    }
  }

  Future<void> _runBatchSaveToSet() async {
    if (_isBatchRunning || _selectedPostIds.isEmpty) return;
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) {
      _showSnackBar('Sign in to add posts to sets.');
      return;
    }
    final ids = _selectedPosts.map((p) => p.id).toList(growable: false);
    if (ids.isEmpty) return;
    final result = await showSaveToSetSheet(
      context: context,
      apiClient: widget.apiClient,
      account: account,
      postIds: ids,
      detectMembership: ids.length == 1,
    );
    if (!mounted || result == null) return;
    final count = result.addedSetIds.length + result.removedSetIds.length;
    if (count > 0) {
      _showSnackBar(
        'Updated ${count == 1 ? '1 set' : '$count sets'} for ${ids.length} ${ids.length == 1 ? 'post' : 'posts'}.',
      );
    }
  }

  Future<void> _openSavedSearchForks() async {
    final repository = widget.forkSessions;
    if (repository == null) return;
    _dismissSearchFocus();
    _controller.clearSuggestions();
    final id = await showSavedSearchForksSheet(context, repository);
    if (!mounted) return;
    _dismissSearchFocusOnReturn();
    if (id == null) return;
    final session = repository.get(id);
    if (session == null) {
      _showSnackBar('This fork session is no longer available.');
      return;
    }
    _openSearchForks(saved: session);
  }

  void _openSearchForks({SavedSearchForkSession? saved}) {
    if (saved == null && !_controller.canForkSearch) return;
    if (widget.accountRepository.activeAccount == null) return;
    _dismissSearchFocus();
    _controller.clearSuggestions();
    final sourceScrollOffset = saved == null && _scrollController.hasClients
        ? _scrollController.offset
        : 0.0;
    Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => SearchForksScreen(
              source: _controller,
              accounts: widget.accountRepository,
              settings: widget.settingsRepository,
              sourceScrollOffset: sourceScrollOffset,
              sessionRepository: widget.forkSessions,
              savedSession: saved,
              visibilityChanges: Listenable.merge([
                widget.blacklistRepository,
                widget.viewHistoryRepository,
                _networkStatus,
              ]),
              resolveVisibility: (branch, posts) {
                final visible = _computeFeedDisplayStateFor(
                  posts,
                  search: branch,
                );
                return (
                  posts: visible.visibleDisplayPosts,
                  blurredIds: visible.blurredPostIds,
                );
              },
              resolveGridResolution: () => _effectiveGridResolution,
              openPost: (post, posts, branch, submitQuery) =>
                  _openPostListInViewer(
                    post,
                    posts,
                    search: branch,
                    onSearch: submitQuery,
                  ),
            ),
          ),
        )
        .whenComplete(_dismissSearchFocusOnReturn);
  }

  void _openPostListInViewer(
    PostSummary tappedPost,
    List<PostSummary> posts, {
    PostSearchController? search,
    ValueChanged<String>? onSearch,
  }) {
    _dismissSearchFocus();
    final controller = search ?? _controller;
    final list = posts.isEmpty ? [tappedPost] : posts;
    final index = list.indexWhere((p) => p.id == tappedPost.id);
    Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => PostViewerScreen(
              posts: list,
              initialIndex: index >= 0 ? index : 0,
              accountRepository: widget.accountRepository,
              settingsRepository: widget.settingsRepository,
              apiClient: widget.apiClient,
              permissionsController: widget.permissionsController,
              tagDatabaseRepository: widget.tagDatabaseRepository,
              tagAutocompleteService: widget.tagAutocompleteService,
              followedTagsRepository: widget.followedTagsRepository,
              viewHistoryRepository: widget.viewHistoryRepository,
              userSignalStore: widget.userSignalStore,
              feedEngine: widget.feedEngine,
              networkStatusService: _networkStatus,
              currentSearchQuery: controller.rawQuery,
              downloadService: _downloadService,
              postDownloadQueue: _downloadQueue,
              storageService: _storageService,
              aiTaggerService: _aiTaggerService,
              videoPlayerBuilder: widget.videoPlayerBuilder,
              onPostUpdated: controller.updatePost,
              onTagSelected: onSearch == null
                  ? _searchTagFromViewer
                  : (tag) {
                      Navigator.of(context).pop();
                      onSearch(tag);
                    },
              onSearchQueryChanged: onSearch ?? _updateSearchQueryFromViewer,
              onLoadMorePosts: null,
            ),
          ),
        )
        .whenComplete(_dismissSearchFocusOnReturn);
  }

  void _openUserProfile(String usernameOrId) {
    final clean = usernameOrId.trim();
    if (clean.isEmpty) return;
    _dismissSearchFocus();
    final account = widget.accountRepository.activeAccount;
    if (account == null) {
      _showSnackBar('No active account available.');
      return;
    }
    final permissions =
        widget.permissionsController?.permissions ??
        const UserPermissions.anonymous();
    Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (routeContext) => UserProfileScreen(
              idOrName: clean,
              account: account,
              apiClient: widget.apiClient,
              onSearchTagQuery: _searchQueryFromExternalScreen,
              onOpenPost: (postId) => _openPostFromUpload(postId, null),
              onOpenPool: _openPoolById,
              onOpenWiki: _openWikiByTitle,
              onOpenUser: _openUserProfile,
              onOpenStaffTools: permissions.isModeratorPlus
                  ? (profile) => showUserStaffToolsSheet(
                      context: routeContext,
                      account: account,
                      apiClient: widget.apiClient,
                      permissions: permissions,
                      userId: profile.id,
                      userName: profile.name,
                      profile: profile,
                    )
                  : null,
            ),
          ),
        )
        .whenComplete(_dismissSearchFocusOnReturn);
  }

  Future<void> _openFilters() async {
    _dismissSearchFocus();
    _controller.clearSuggestions();
    final updated = await showFiltersSheet(
      context: context,
      initialFilters: _controller.filters,
      showSortOrder: !_controller.isHotSection && !_controller.isFeedSection,
    );
    _dismissSearchFocusOnReturn();
    if (updated != null && mounted) {
      _clearSelection();
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
      await _controller.applyFilters(updated);
    }
  }

  void _scrollFeedToTop() {
    _sectionScrollOffsets[_controller.section] = 0.0;
    jumpScrollControllerToTop(_scrollController);
  }

  Future<void> _switchSection(
    SearchSection nextSection, {
    bool scrollToTopIfSame = false,
  }) async {
    _dismissSearchFocus();
    _controller.clearSuggestions();
    if (nextSection == _controller.section) {
      if (scrollToTopIfSame) {
        _scrollFeedToTop();
      }
      return;
    }
    _clearSelection();
    if (_scrollController.hasClients) {
      _sectionScrollOffsets[_controller.section] = _scrollController.offset;
    }
    final targetOffset = nextSection == SearchSection.history
        ? 0.0
        : (_sectionScrollOffsets[nextSection] ?? 0.0);
    final refreshFuture = _controller.setSection(nextSection);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final maxExtent = _scrollController.position.maxScrollExtent;
      _scrollController.jumpTo(targetOffset.clamp(0.0, maxExtent));
    });
    await refreshFuture;
  }

  Future<void> _clearSearch() async {
    _clearSelection();
    _searchTextController.clear();
    _controller.clearSuggestions();
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
    await _controller.submitQuery('');
  }

  void _onSuggestionSelected(String tagName) {
    _controller.clearSuggestions();
    _searchTextController.value = replaceCursorToken(
      _searchTextController.value,
      tagName,
    );
    _searchFocusNode.requestFocus();
  }

  Future<void> _handleRefresh() async {
    if (_isBatchRunning) return;
    _currentVisiblePostIndex = 0;
    if (widget.settingsRepository.settings.isInfiniteView &&
        _scrollController.hasClients &&
        _scrollController.offset > 0) {
      _scrollController.jumpTo(0);
    }
    _gridMarkedViewedIds.clear();
    _invalidateFeedDisplayCache();
    unawaited(_loadViewedIdsFromRepository());
    if (_controller.isFollowedTagsSection &&
        widget.followedTagsRepository != null) {
      final result = await _controller.syncAndRefreshFollowedTags();
      if (!mounted || result == null) return;
      _clearViewedNewPostFlags(_viewedPostIds);
      final messenger = ScaffoldMessenger.maybeOf(context);
      if (messenger == null) return;
      if (result.errorMessage != null) {
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(result.errorMessage!)));
      } else if (result.newPostCount > 0) {
        final summary = result.formatArtistSummary();
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                summary.isEmpty
                    ? '${result.newPostCount} new posts found'
                    : '${result.newPostCount} new: $summary',
              ),
            ),
          );
      }
      return;
    }
    await _controller.refresh();
  }

  Future<void> _markAllFollowedTagsAsViewed() async {
    if (_isMarkingAllFollowedViewed || !_controller.isFollowedTagsSection) {
      return;
    }
    final followedRepo = widget.followedTagsRepository;
    if (followedRepo == null) return;

    _isMarkingAllFollowedViewed = true;
    try {
      final hadNewCount = followedRepo.newPostIds.length;
      final postsById = <int, PostSummary>{};
      for (final post in _controller.posts) {
        postsById[post.id] = post;
      }
      final cachedPosts = await followedRepo.loadAllCachedPosts();
      for (final post in cachedPosts) {
        postsById.putIfAbsent(post.id, () => post);
      }

      final unviewedPosts = <PostSummary>[
        for (final post in postsById.values)
          if (!_viewedPostIds.contains(post.id)) post,
      ];

      final history = widget.viewHistoryRepository;
      if (history != null && unviewedPosts.isNotEmpty) {
        await history.recordViewsBatch(unviewedPosts);
      }
      await followedRepo.markAllNewAsViewed();
      if (!mounted) return;

      _gridMarkedViewedIds.clear();
      _invalidateFeedDisplayCache();
      setState(() {});

      if (unviewedPosts.isNotEmpty) {
        final count = unviewedPosts.length;
        _showSnackBar(
          'Marked $count followed ${count == 1 ? 'post' : 'posts'} as viewed.',
        );
      } else if (hadNewCount > 0) {
        _showSnackBar(
          'Marked $hadNewCount new ${hadNewCount == 1 ? 'post' : 'posts'} as viewed.',
        );
      } else {
        _showSnackBar('All followed posts are already viewed.');
      }
    } finally {
      _isMarkingAllFollowedViewed = false;
    }
  }

  void _showTopFeedback(String message) {
    _topFeedbackTimer?.cancel();
    _topFeedbackNotifier.value = message;
    _topFeedbackTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) {
        _topFeedbackNotifier.value = null;
      }
    });
  }

  void _handleDismissFromFeed(PostSummary post, {bool showFeedback = true}) {
    _selectedPostIds.remove(post.id);
    _invalidateFeedDisplayCache();
    unawaited(_controller.dismissFeedPost(post));
    if (showFeedback) {
      _showTopFeedback('Got it — we\'ll show fewer posts like this');
    }
  }

  Future<void> _confirmAndResetFeedTuning() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => ExpressiveDialog(
        key: const ValueKey('reset_feed_tuning_dialog'),
        icon: Icons.restart_alt_rounded,
        isDestructive: true,
        title: 'Reset Feed tuning?',
        content: const Text(
          'Clear your local Feed signals and dismissed posts for this account, then refresh your Feed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Reset'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _controller.resetFeedTuning();
    _invalidateFeedDisplayCache();
    if (mounted) {
      _showSnackBar('Feed tuning reset');
    }
  }

  Future<void> _openFollowedTagsSettings() async {
    _dismissSearchFocus();
    final repo = widget.followedTagsRepository;
    if (repo == null) return;
    _controller.clearSuggestions();
    await showFollowedTagsSettingsSheet(
      context: context,
      settingsRepository: widget.settingsRepository,
      followedTagsRepository: repo,
      tagAutocompleteService: widget.tagAutocompleteService,
      onBackgroundSyncIntervalChanged: widget.onFollowedTagsSyncIntervalChanged,
      onRequestNotificationPermission: widget.onRequestNotificationPermission,
    );
    _dismissSearchFocusOnReturn();
    if (mounted && _controller.isFollowedTagsSection) {
      await _controller.refresh();
    }
  }

  Future<void> _openSemanticTagSearch() async {
    _dismissSearchFocus();
    _controller.clearSuggestions();
    final autocomplete =
        widget.tagAutocompleteService ??
        TagAutocompleteService(
          apiClient: widget.apiClient,
          tagDatabaseRepository: widget.tagDatabaseRepository,
        );
    final existing = _searchTextController.text
        .trim()
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .map((t) => t.startsWith('-') ? t.substring(1) : t)
        .toSet();
    final selected = await showSemanticTagSearchSheet(
      context: context,
      tagAutocompleteService: autocomplete,
      account: widget.accountRepository.activeAccount,
      existingTags: existing,
      allowNegation: true,
      title: 'Semantic Tag Search',
      actionLabel: 'Add to search',
    );
    _dismissSearchFocusOnReturn();
    if (!mounted || selected == null || selected.isEmpty) return;
    appendTagsToController(_searchTextController, selected);
    _clearSelection();
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
    _controller.submitQuery(_searchTextController.text);
  }

  Future<void> _removeSelectedFromHistory() async {
    final repo = widget.viewHistoryRepository;
    if (repo == null || _isBatchRunning || _selectedPostIds.isEmpty) return;
    final ids = List<int>.of(_selectedPostIds);
    await repo.removePosts(ids);
    if (!mounted) return;
    _clearSelection();
    await _controller.refresh();
    if (mounted) {
      final noun = ids.length == 1 ? 'post' : 'posts';
      _showSnackBar('Removed ${ids.length} $noun from history');
    }
  }

  Future<List<PostSummary>> _loadMoreSelectablePostsForViewer() async {
    final rawMore = await _controller.loadNextPageForViewer();
    if (rawMore.isEmpty) return const [];
    return _computeSelectableAndSwipeablePosts(rawMore);
  }

  void _openPostViewer(PostSummary tappedPost) {
    if (_postViewerPushPendingThisTick) return;
    _postViewerPushPendingThisTick = true;
    scheduleMicrotask(() => _postViewerPushPendingThisTick = false);
    _dismissSearchFocus();
    final state = _currentFeedDisplayState;
    final isBlurred = state.blurredPostIds.contains(tappedPost.id);
    _controller.clearSuggestions();

    if (isBlurred) {
      // Option A blur-mode isolation: tapping a blurred tile opens it alone so
      // swiping never leaks blurred posts into or out of normal browsing.
      Navigator.of(context)
          .push(
            MaterialPageRoute<void>(
              builder: (_) => PostViewerScreen(
                posts: [tappedPost],
                initialIndex: 0,
                accountRepository: widget.accountRepository,
                settingsRepository: widget.settingsRepository,
                apiClient: widget.apiClient,
                permissionsController: widget.permissionsController,
                tagDatabaseRepository: widget.tagDatabaseRepository,
                tagAutocompleteService: widget.tagAutocompleteService,
                followedTagsRepository: widget.followedTagsRepository,
                viewHistoryRepository: widget.viewHistoryRepository,
                userSignalStore: widget.userSignalStore,
                feedEngine: widget.feedEngine,
                networkStatusService: _networkStatus,
                currentSearchQuery: _controller.rawQuery,
                downloadService: _downloadService,
                postDownloadQueue: _downloadQueue,
                storageService: _storageService,
                aiTaggerService: _aiTaggerService,
                videoPlayerBuilder: widget.videoPlayerBuilder,
                onPostUpdated: _controller.updatePost,
                onTagSelected: _searchTagFromViewer,
                onSearchQueryChanged: _updateSearchQueryFromViewer,
                onLoadMorePosts: null,
              ),
            ),
          )
          .whenComplete(() {
            if (mounted) _dismissSearchFocus();
          });
      return;
    }

    final posts = state.selectableAndSwipeablePosts;
    final index = posts.indexWhere((post) => post.id == tappedPost.id);
    if (index < 0) return;

    var lastViewedPostId = tappedPost.id;
    final openedWithKeyboardCursor = _focusedPostIndex != null;
    Navigator.of(context)
        .push(
          PostViewerScreen.buildRoute(
            builder: (_) => PostViewerScreen(
              posts: posts,
              initialIndex: index,
              accountRepository: widget.accountRepository,
              settingsRepository: widget.settingsRepository,
              apiClient: widget.apiClient,
              permissionsController: widget.permissionsController,
              tagDatabaseRepository: widget.tagDatabaseRepository,
              tagAutocompleteService: widget.tagAutocompleteService,
              followedTagsRepository: widget.followedTagsRepository,
              viewHistoryRepository: widget.viewHistoryRepository,
              userSignalStore: widget.userSignalStore,
              feedEngine: widget.feedEngine,
              networkStatusService: _networkStatus,
              currentSearchQuery: _controller.rawQuery,
              heroTagPrefix: _heroPrefix,
              downloadService: _downloadService,
              postDownloadQueue: _downloadQueue,
              storageService: _storageService,
              aiTaggerService: _aiTaggerService,
              videoPlayerBuilder: widget.videoPlayerBuilder,
              onPostUpdated: _controller.updatePost,
              onActivePostChanged: (post) {
                lastViewedPostId = post.id;
              },
              onTagSelected: _searchTagFromViewer,
              onSearchQueryChanged: _updateSearchQueryFromViewer,
              onLoadMorePosts: _loadMoreSelectablePostsForViewer,
              feedReasonTagsForPost: _controller.isFeedSection
                  ? _controller.feedReasonTagsForPost
                  : null,
              onDismissFromFeed: _controller.isFeedSection
                  ? (post) => _handleDismissFromFeed(post, showFeedback: false)
                  : null,
            ),
          ),
        )
        .whenComplete(() {
          _dismissSearchFocusOnReturn();
          if (!mounted || !openedWithKeyboardCursor) return;
          final visible = _currentFeedDisplayState.visibleDisplayPosts;
          final syncedIndex = visible.indexWhere(
            (post) => post.id == lastViewedPostId,
          );
          if (syncedIndex >= 0 && syncedIndex != _focusedPostIndex) {
            setState(() {
              _focusedPostIndex = syncedIndex;
            });
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _scrollFocusedGridTileIntoView(syncedIndex);
            });
          }
        });
  }

  void _openUploadPostScreen({bool replaceExistingStandalone = false}) {
    _controller.clearSuggestions();
    _pushWithDrawer(
      activeSectionId: AppSectionId.uploadPost,
      replaceExistingStandalone: replaceExistingStandalone,
      builder: (_) => UploadPostScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        storageService: _storageService,
        settingsRepository: widget.settingsRepository,
        permissionsController: widget.permissionsController,
        tagDatabaseRepository: widget.tagDatabaseRepository,
        tagAutocompleteService: widget.tagAutocompleteService,
        aiTaggerService: _aiTaggerService,
        onOpenPost: _openPostFromUpload,
      ),
    );
  }

  Future<void> _openPostFromUpload(int postId, PostSummary? summary) async {
    if (!mounted) return;
    PostSummary? target = summary;
    if (target == null) {
      final account = widget.accountRepository.activeAccount;
      if (account == null) {
        _showSnackBar('No active account available.');
        return;
      }
      try {
        final detail = await widget.apiClient.fetchPostDetail(
          account: account,
          postId: postId,
        );
        target = detail.toSummary();
      } on ApiException catch (error) {
        if (mounted) {
          _showSnackBar(error.message);
        }
        return;
      } catch (_) {
        if (mounted) {
          _showSnackBar('Could not load post #$postId.');
        }
        return;
      }
    }
    if (!mounted) return;
    _dismissSearchFocus();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PostViewerScreen(
          posts: [target!],
          initialIndex: 0,
          accountRepository: widget.accountRepository,
          settingsRepository: widget.settingsRepository,
          apiClient: widget.apiClient,
          permissionsController: widget.permissionsController,
          tagDatabaseRepository: widget.tagDatabaseRepository,
          tagAutocompleteService: widget.tagAutocompleteService,
          followedTagsRepository: widget.followedTagsRepository,
          viewHistoryRepository: widget.viewHistoryRepository,
          userSignalStore: widget.userSignalStore,
          feedEngine: widget.feedEngine,
          networkStatusService: _networkStatus,
          currentSearchQuery: _controller.rawQuery,
          downloadService: _downloadService,
          postDownloadQueue: _downloadQueue,
          storageService: _storageService,
          aiTaggerService: _aiTaggerService,
          videoPlayerBuilder: widget.videoPlayerBuilder,
          onPostUpdated: _controller.updatePost,
          onTagSelected: _searchTagFromViewer,
          onSearchQueryChanged: _updateSearchQueryFromViewer,
          onLoadMorePosts: null,
        ),
      ),
    );
    _dismissSearchFocusOnReturn();
  }

  void _updateSearchQueryFromViewer(String updatedQuery) {
    if (!mounted) return;
    _searchTextController.value = TextEditingValue(
      text: updatedQuery,
      selection: TextSelection.collapsed(offset: updatedQuery.length),
    );
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
    unawaited(_controller.updateQueryFromViewer(updatedQuery));
  }

  void _searchTagFromViewer(String tag) {
    Navigator.of(context).popUntil((route) => route.isFirst);
    if (!mounted) return;
    _clearSelection();
    _searchTextController.value = TextEditingValue(
      text: tag,
      selection: TextSelection.collapsed(offset: tag.length),
    );
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
    _controller.searchTagFromViewer(tag);
  }

  void _clearSelection() {
    _stopDragSelection();
    if (_selectedPostIds.isEmpty) return;
    if (mounted) {
      setState(() => _selectedPostIds.clear());
    } else {
      _selectedPostIds.clear();
    }
  }

  void _togglePostSelection(int postId) {
    if (_isBatchRunning) return;
    setState(() {
      if (_selectedPostIds.contains(postId)) {
        _selectedPostIds.remove(postId);
      } else {
        _selectedPostIds.add(postId);
      }
    });
  }

  _GridPostHitTarget? _hitTestGridPost(Offset globalPosition) {
    final renderObj = _gridGestureKey.currentContext?.findRenderObject();
    if (renderObj is! RenderBox || !renderObj.hasSize) return null;
    final size = renderObj.size;
    final rawLocal = renderObj.globalToLocal(globalPosition);
    final maxX = math.max(4.0, size.width - 4.0);
    final maxY = math.max(4.0, size.height - 4.0);
    final clampedX = rawLocal.dx.clamp(4.0, maxX).toDouble();
    final clampedY = rawLocal.dy.clamp(4.0, maxY).toDouble();

    final probes = <Offset>[
      Offset(clampedX, clampedY),
      Offset((clampedX + 5).clamp(4.0, maxX).toDouble(), clampedY),
      Offset((clampedX - 5).clamp(4.0, maxX).toDouble(), clampedY),
      Offset(clampedX, (clampedY + 5).clamp(4.0, maxY).toDouble()),
      Offset(clampedX, (clampedY - 5).clamp(4.0, maxY).toDouble()),
    ];

    for (final probe in probes) {
      final result = BoxHitTestResult();
      renderObj.hitTest(result, position: probe);
      for (final entry in result.path) {
        final target = entry.target;
        if (target is RenderMetaData && target.metaData is _GridPostHitTarget) {
          return target.metaData as _GridPostHitTarget;
        }
      }
    }
    return null;
  }

  int? _resolvePostIndex(_GridPostHitTarget hit) {
    final posts = _computeSelectableAndSwipeablePosts();
    if (posts.isEmpty) return null;
    if (hit.index >= 0 &&
        hit.index < posts.length &&
        posts[hit.index].id == hit.postId) {
      return hit.index;
    }
    final found = posts.indexWhere((p) => p.id == hit.postId);
    return found >= 0 ? found : null;
  }

  void _handleGridLongPressStart(LongPressStartDetails details) {
    if (_isBatchRunning) return;
    final hit = _hitTestGridPost(details.globalPosition);
    if (hit == null) return;
    final index = _resolvePostIndex(hit);
    if (index == null) return;

    _controller.clearSuggestions();
    if (_selectedPostIds.isEmpty) {
      ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    }
    _dragBaseSelectedIds = Set<int>.of(_selectedPostIds);
    _dragSelectAdding = !_selectedPostIds.contains(hit.postId);
    _dragAnchorIndex = index;
    _dragLastIndex = index;
    _dragLastGlobalPosition = details.globalPosition;

    HapticFeedback.mediumImpact();
    _applyDragSelectionRange(index);
  }

  void _handleGridLongPressMoveUpdate(LongPressMoveUpdateDetails details) {
    if (!_isDragSelecting || _isBatchRunning) return;
    _dragLastGlobalPosition = details.globalPosition;
    _updateDragSelectionAt(details.globalPosition);
    _updateDragAutoScroll(details.globalPosition);
  }

  void _updateDragSelectionAt(Offset globalPosition) {
    final anchor = _dragAnchorIndex;
    if (anchor == null) return;
    final hit = _hitTestGridPost(globalPosition);
    if (hit == null) return;
    final targetIndex = _resolvePostIndex(hit);
    if (targetIndex == null || targetIndex == _dragLastIndex) return;

    _dragLastIndex = targetIndex;
    HapticFeedback.selectionClick();
    _applyDragSelectionRange(targetIndex);
  }

  void _applyDragSelectionRange(int targetIndex) {
    final anchor = _dragAnchorIndex;
    final posts = _computeSelectableAndSwipeablePosts();
    if (anchor == null || posts.isEmpty) return;

    final start = math.min(anchor, targetIndex).clamp(0, posts.length - 1);
    final end = math.max(anchor, targetIndex).clamp(0, posts.length - 1);
    final updated = Set<int>.of(_dragBaseSelectedIds);
    for (var i = start; i <= end; i++) {
      final id = posts[i].id;
      if (_dragSelectAdding) {
        updated.add(id);
      } else {
        updated.remove(id);
      }
    }

    if (mounted) {
      setState(() {
        _selectedPostIds
          ..clear()
          ..addAll(updated);
      });
    }
  }

  void _updateDragAutoScroll(Offset globalPosition) {
    final renderObj = _gridGestureKey.currentContext?.findRenderObject();
    if (renderObj is! RenderBox || !renderObj.hasSize) {
      _stopDragAutoScroll();
      return;
    }
    final local = renderObj.globalToLocal(globalPosition);
    final height = renderObj.size.height;
    const topZone = 72.0;
    const bottomZoneHeight = 72.0;
    // Account for the floating bottom batch bar (~112px) so users can trigger
    // downward auto-scroll just above it.
    final bottomZoneStart = math.max(topZone + 24.0, height - 152.0);
    const maxStep = 14.0;

    if (local.dy < topZone) {
      final intensity = ((topZone - local.dy) / topZone).clamp(0.15, 1.0);
      _dragAutoScrollSpeed = -maxStep * intensity;
    } else if (local.dy > bottomZoneStart) {
      final intensity = ((local.dy - bottomZoneStart) / bottomZoneHeight).clamp(
        0.15,
        1.0,
      );
      _dragAutoScrollSpeed = maxStep * intensity;
    } else {
      _stopDragAutoScroll();
      return;
    }

    _dragAutoScrollTimer ??= Timer.periodic(
      const Duration(milliseconds: 16),
      _onDragAutoScrollTick,
    );
  }

  void _onDragAutoScrollTick(Timer timer) {
    if (!mounted ||
        !_isDragSelecting ||
        _dragAutoScrollSpeed == 0 ||
        !_scrollController.hasClients) {
      _stopDragAutoScroll();
      return;
    }
    final pos = _scrollController.position;
    final nextOffset = (_scrollController.offset + _dragAutoScrollSpeed).clamp(
      pos.minScrollExtent,
      pos.maxScrollExtent,
    );
    if ((nextOffset - _scrollController.offset).abs() < 0.1) return;

    _scrollController.jumpTo(nextOffset);
    final pointer = _dragLastGlobalPosition;
    if (pointer != null) {
      _updateDragSelectionAt(pointer);
    }
  }

  void _stopDragAutoScroll() {
    _dragAutoScrollTimer?.cancel();
    _dragAutoScrollTimer = null;
    _dragAutoScrollSpeed = 0;
  }

  void _stopDragSelection() {
    _stopDragAutoScroll();
    _dragAnchorIndex = null;
    _dragLastIndex = null;
    _dragLastGlobalPosition = null;
    _dragBaseSelectedIds = const <int>{};
  }

  void _selectAllVisible() {
    if (_isBatchRunning) return;
    final posts = _computeSelectableAndSwipeablePosts();
    if (posts.isEmpty) return;
    setState(() {
      _selectedPostIds
        ..clear()
        ..addAll(posts.map((p) => p.id));
    });
  }

  void _cancelBatchAction() {
    if (!_isBatchRunning) return;
    _batchCancelled = true;
    _batchCancelToken?.cancel('Batch action cancelled by user');
    if (_downloadQueue.isRunning) {
      _downloadQueue.cancelCurrent();
    }
  }

  void _showSnackBar(String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _showSignInRequiredSnackBar(String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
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
  }

  PostSummary _updatedPostSummary(
    PostSummary post, {
    int? score,
    int? favCount,
    bool? isFavorited,
    int? scoreUp,
    int? scoreDown,
    int? ourScore,
  }) {
    final updatedDetail = post.preloadedDetail?.copyWith(
      scoreTotal: score,
      scoreUp: scoreUp,
      scoreDown: scoreDown,
      ourScore: ourScore,
      favCount: favCount,
      isFavorited: isFavorited,
    );
    return post.copyWith(
      score: score,
      favCount: favCount,
      isFavorited: isFavorited,
      preloadedDetail: updatedDetail,
    );
  }

  void _recordPostSignal(UserSignalType type, PostSummary post) {
    final store = widget.userSignalStore;
    final account = widget.accountRepository.activeAccount;
    if (store == null || account == null) return;
    final detail =
        post.preloadedDetail ??
        PostViewCache.instance.getDetail(account, post.id);
    final tags = <String>[
      if (detail != null)
        for (final list in detail.tagsByCategory.values) ...list,
    ];
    unawaited(
      store.recordSignal(
        accountId: account.id,
        type: type,
        postId: post.id,
        tags: tags,
      ),
    );
  }

  Future<void> _handleGridDoubleTap(PostSummary post) async {
    final settings = widget.settingsRepository.settings;
    final action = settings.doubleTapAction;
    if (action == DoubleTapAction.none || _isSelectionMode || _isBatchRunning) {
      return;
    }
    if (_gridActionBusyIds.contains(post.id)) return;

    HapticFeedback.lightImpact();

    if (action == DoubleTapAction.download) {
      _gridActionBusyIds.add(post.id);
      try {
        final result = await _downloadQueue.enqueueSingle(
          summary: post,
          detail: post.preloadedDetail,
        );
        if (result != null) {
          _recordPostSignal(UserSignalType.download, post);
        }
        if (mounted) {
          if (result != null) {
            _showSnackBar(result.destinationDescription);
          } else if (!_downloadQueue.wasCancelled &&
              _downloadQueue.lastError != null) {
            _showSnackBar(_downloadQueue.lastError!);
          }
        }
      } on ApiException catch (error) {
        if (mounted) {
          _showSnackBar(error.message);
        }
      } finally {
        _gridActionBusyIds.remove(post.id);
      }
      return;
    }

    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) {
      final prompt = switch (action) {
        DoubleTapAction.favorite => 'Sign in to favorite posts.',
        DoubleTapAction.upvote ||
        DoubleTapAction.downvote => 'Sign in to vote on posts.',
        DoubleTapAction.download ||
        DoubleTapAction.none => 'Sign in to do that.',
      };
      _showSignInRequiredSnackBar(prompt);
      return;
    }

    _gridActionBusyIds.add(post.id);
    try {
      switch (action) {
        case DoubleTapAction.favorite:
          if (post.isFavorited) {
            await widget.apiClient.removeFavorite(
              account: account,
              postId: post.id,
            );
            if (!mounted) return;
            final knownOurScore =
                post.preloadedDetail?.ourScore ??
                PostViewCache.instance.getDetail(account, post.id)?.ourScore;
            int? nextScore;
            int? nextUp;
            int? nextDown;
            int? nextOurScore;
            var unvoted = false;
            if (settings.upvoteOnFavorite && knownOurScore == 1) {
              try {
                final voteResult = await widget.apiClient.votePost(
                  account: account,
                  postId: post.id,
                  score: 1,
                  noUnvote: false,
                );
                if (!mounted) return;
                nextScore = voteResult.score;
                nextUp = voteResult.up;
                nextDown = voteResult.down;
                nextOurScore = voteResult.ourScore;
                unvoted = voteResult.ourScore == 0;
              } on ApiException {
                // Keep unfavorite state even if secondary unvote fails.
              }
            }
            final updatedSummary = _updatedPostSummary(
              post,
              score: nextScore,
              scoreUp: nextUp,
              scoreDown: nextDown,
              ourScore: nextOurScore,
              isFavorited: false,
              favCount: math.max(0, post.favCount - 1),
            );
            _controller.updatePost(updatedSummary);
            if (updatedSummary.preloadedDetail != null) {
              PostViewCache.instance.putDetail(
                account,
                updatedSummary.preloadedDetail!,
              );
            }
            _recordPostSignal(UserSignalType.unfavorite, post);
            _showSnackBar(
              unvoted
                  ? 'Removed #${post.id} from favorites & removed upvote'
                  : 'Removed #${post.id} from favorites',
            );
          } else {
            final updatedDetail = await widget.apiClient.addFavorite(
              account: account,
              postId: post.id,
            );
            if (!mounted) return;
            final serverFavCount = updatedDetail?.favCount;
            final nextFavCount = (serverFavCount != null && serverFavCount > 0)
                ? serverFavCount
                : (post.favCount + 1);
            int? nextScore;
            int? nextUp;
            int? nextDown;
            int? nextOurScore;
            var upvoted = false;
            if (settings.upvoteOnFavorite) {
              try {
                final voteResult = await widget.apiClient.votePost(
                  account: account,
                  postId: post.id,
                  score: 1,
                  noUnvote: true,
                );
                if (!mounted) return;
                nextScore = voteResult.score;
                nextUp = voteResult.up;
                nextDown = voteResult.down;
                nextOurScore = voteResult.ourScore;
                upvoted = voteResult.ourScore == 1;
              } on ApiException {
                // Keep favorite state even if secondary upvote fails.
              }
            }
            final updatedSummary = _updatedPostSummary(
              post,
              score: nextScore,
              scoreUp: nextUp,
              scoreDown: nextDown,
              ourScore: nextOurScore,
              isFavorited: true,
              favCount: nextFavCount,
            );
            _controller.updatePost(updatedSummary);
            _recordPostSignal(UserSignalType.favorite, post);
            if (upvoted) {
              _recordPostSignal(UserSignalType.upvote, post);
            }
            final shouldDownload =
                settings.downloadOnFavorite &&
                !_downloadQueue.isPostActive(post.id);
            if (shouldDownload) {
              unawaited(
                _downloadQueue
                    .enqueueSingle(
                      summary: updatedSummary,
                      detail: updatedDetail ?? updatedSummary.preloadedDetail,
                    )
                    .then((result) {
                      if (result != null && mounted) {
                        _recordPostSignal(
                          UserSignalType.download,
                          updatedSummary,
                        );
                      }
                    }),
              );
            }
            _showSnackBar(switch ((upvoted, shouldDownload)) {
              (true, true) => 'Favorited, upvoted & downloading #${post.id}',
              (true, false) => 'Favorited & upvoted #${post.id}',
              (false, true) => 'Favorited & downloading #${post.id}',
              (false, false) => 'Added #${post.id} to favorites',
            });
          }
        case DoubleTapAction.upvote:
        case DoubleTapAction.downvote:
          final direction = action == DoubleTapAction.upvote ? 1 : -1;
          final result = await widget.apiClient.votePost(
            account: account,
            postId: post.id,
            score: direction,
            noUnvote: false,
          );
          if (!mounted) return;
          _controller.updatePost(
            _updatedPostSummary(
              post,
              score: result.score,
              scoreUp: result.up,
              scoreDown: result.down,
              ourScore: result.ourScore,
            ),
          );
          _recordPostSignal(
            result.ourScore == 1
                ? UserSignalType.upvote
                : result.ourScore == -1
                ? UserSignalType.downvote
                : UserSignalType.clearVote,
            post,
          );
          final label = result.ourScore == 1
              ? 'Upvoted #${post.id}'
              : result.ourScore == -1
              ? 'Downvoted #${post.id}'
              : 'Vote removed on #${post.id}';
          _showSnackBar(label);
        case DoubleTapAction.download:
        case DoubleTapAction.none:
          break;
      }
    } on ApiException catch (error) {
      if (mounted) {
        _showSnackBar(error.message);
      }
    } finally {
      _gridActionBusyIds.remove(post.id);
    }
  }

  Future<void> _runBatchVote(int direction) async {
    if (_isBatchRunning) return;
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) {
      _showSignInRequiredSnackBar('Sign in to vote on posts.');
      return;
    }
    final targets = _selectedPosts;
    if (targets.isEmpty) return;

    final isUpvote = direction >= 0;
    final verb = isUpvote ? 'Upvoting' : 'Downvoting';
    final pastVerb = isUpvote ? 'Upvoted' : 'Downvoted';

    final cancelToken = CancelToken();
    _batchProgressNotifier.value = _BatchProgressState(
      completed: 0,
      total: targets.length,
      statusLabel: '$verb 0 / ${targets.length}…',
    );
    setState(() {
      _isBatchRunning = true;
      _batchCancelled = false;
      _batchCancelToken = cancelToken;
    });

    var succeeded = 0;
    var failed = 0;
    final failedIds = <int>{};

    try {
      for (final post in targets) {
        if (!mounted || _batchCancelled || cancelToken.isCancelled) break;
        try {
          final result = await widget.apiClient.votePost(
            account: account,
            postId: post.id,
            score: isUpvote ? 1 : -1,
            noUnvote: true,
            cancelToken: cancelToken,
          );
          if (!mounted) return;
          _controller.updatePost(
            _updatedPostSummary(
              post,
              score: result.score,
              scoreUp: result.up,
              scoreDown: result.down,
              ourScore: result.ourScore,
            ),
          );
          _recordPostSignal(
            result.ourScore == 1
                ? UserSignalType.upvote
                : result.ourScore == -1
                ? UserSignalType.downvote
                : UserSignalType.clearVote,
            post,
          );
          succeeded++;
        } on ApiException catch (error) {
          if (error.isCancelled) break;
          failed++;
          failedIds.add(post.id);
        }
        if (mounted) {
          final done = succeeded + failed;
          _batchProgressNotifier.value = _BatchProgressState(
            completed: done,
            total: targets.length,
            statusLabel: '$verb $done / ${targets.length}…',
          );
        }
      }
    } finally {
      if (mounted) {
        final wasCancelled = _batchCancelled;
        _batchProgressNotifier.value = const _BatchProgressState();
        setState(() {
          _isBatchRunning = false;
          _batchCancelToken = null;
          if (!wasCancelled && failedIds.isEmpty) {
            _selectedPostIds.clear();
          } else if (!wasCancelled && failedIds.isNotEmpty) {
            _selectedPostIds
              ..clear()
              ..addAll(failedIds);
          }
        });
        _showSnackBar(
          _formatBatchSummary(
            pastVerb: pastVerb,
            succeeded: succeeded,
            failed: failed,
            total: targets.length,
            cancelled: wasCancelled,
          ),
        );
      }
    }
  }

  Future<void> _runBatchFavorite() async {
    if (_isBatchRunning) return;
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) {
      _showSignInRequiredSnackBar('Sign in to favorite posts.');
      return;
    }
    final targets = _selectedPosts;
    if (targets.isEmpty) return;

    final removeAll = targets.every((post) => post.isFavorited);
    final upvoteOnFavorite =
        !removeAll && widget.settingsRepository.settings.upvoteOnFavorite;
    final downloadOnFavorite =
        !removeAll && widget.settingsRepository.settings.downloadOnFavorite;
    final verb = removeAll ? 'Unfavoriting' : 'Favoriting';
    final pastVerb = removeAll
        ? 'Unfavorited'
        : (upvoteOnFavorite ? 'Favorited & upvoted' : 'Favorited');

    final cancelToken = CancelToken();
    _batchProgressNotifier.value = _BatchProgressState(
      completed: 0,
      total: targets.length,
      statusLabel: '$verb 0 / ${targets.length}…',
    );
    setState(() {
      _isBatchRunning = true;
      _batchCancelled = false;
      _batchCancelToken = cancelToken;
    });

    var succeeded = 0;
    var failed = 0;
    final failedIds = <int>{};
    final postsToDownload = <PostSummary>[];
    final queuedDownloadIds = <int>{};

    try {
      for (final post in targets) {
        if (!mounted || _batchCancelled || cancelToken.isCancelled) break;
        try {
          if (removeAll) {
            await widget.apiClient.removeFavorite(
              account: account,
              postId: post.id,
              cancelToken: cancelToken,
            );
            if (!mounted) return;
            final knownOurScore =
                post.preloadedDetail?.ourScore ??
                PostViewCache.instance.getDetail(account, post.id)?.ourScore;
            int? nextScore;
            int? nextUp;
            int? nextDown;
            int? nextOurScore;
            if (widget.settingsRepository.settings.upvoteOnFavorite &&
                knownOurScore == 1 &&
                !_batchCancelled) {
              try {
                final voteResult = await widget.apiClient.votePost(
                  account: account,
                  postId: post.id,
                  score: 1,
                  noUnvote: false,
                  cancelToken: cancelToken,
                );
                if (!mounted) return;
                nextScore = voteResult.score;
                nextUp = voteResult.up;
                nextDown = voteResult.down;
                nextOurScore = voteResult.ourScore;
              } on ApiException catch (error) {
                if (error.isCancelled) rethrow;
              }
            }
            final updatedSummary = _updatedPostSummary(
              post,
              score: nextScore,
              scoreUp: nextUp,
              scoreDown: nextDown,
              ourScore: nextOurScore,
              isFavorited: false,
              favCount: math.max(0, post.favCount - 1),
            );
            _controller.updatePost(updatedSummary);
            if (updatedSummary.preloadedDetail != null) {
              PostViewCache.instance.putDetail(
                account,
                updatedSummary.preloadedDetail!,
              );
            }
            _recordPostSignal(UserSignalType.unfavorite, post);
          } else {
            var nextFavCount = post.favCount;
            final wasNewlyFavorited = !post.isFavorited;
            var favoritedDetail = post.preloadedDetail;
            if (wasNewlyFavorited) {
              final addedDetail = await widget.apiClient.addFavorite(
                account: account,
                postId: post.id,
                cancelToken: cancelToken,
              );
              if (!mounted) return;
              if (addedDetail != null) {
                favoritedDetail = addedDetail;
              }
              final serverFavCount = addedDetail?.favCount;
              nextFavCount = (serverFavCount != null && serverFavCount > 0)
                  ? serverFavCount
                  : (post.favCount + 1);
            }
            int? nextScore;
            int? nextUp;
            int? nextDown;
            int? nextOurScore;
            if (upvoteOnFavorite && !_batchCancelled) {
              try {
                final voteResult = await widget.apiClient.votePost(
                  account: account,
                  postId: post.id,
                  score: 1,
                  noUnvote: true,
                  cancelToken: cancelToken,
                );
                if (!mounted) return;
                nextScore = voteResult.score;
                nextUp = voteResult.up;
                nextDown = voteResult.down;
                nextOurScore = voteResult.ourScore;
              } on ApiException catch (error) {
                if (error.isCancelled) rethrow;
              }
            }
            final updatedSummary = _updatedPostSummary(
              post,
              score: nextScore,
              scoreUp: nextUp,
              scoreDown: nextDown,
              ourScore: nextOurScore,
              isFavorited: true,
              favCount: nextFavCount,
            );
            _controller.updatePost(updatedSummary);
            _recordPostSignal(UserSignalType.favorite, post);
            if (nextOurScore == 1) {
              _recordPostSignal(UserSignalType.upvote, post);
            }
            if (downloadOnFavorite &&
                wasNewlyFavorited &&
                !_downloadQueue.isPostActive(post.id) &&
                queuedDownloadIds.add(post.id)) {
              postsToDownload.add(
                favoritedDetail != null
                    ? updatedSummary.copyWith(preloadedDetail: favoritedDetail)
                    : updatedSummary,
              );
            }
          }
          succeeded++;
        } on ApiException catch (error) {
          if (error.isCancelled) break;
          failed++;
          failedIds.add(post.id);
        }
        if (mounted) {
          final done = succeeded + failed;
          _batchProgressNotifier.value = _BatchProgressState(
            completed: done,
            total: targets.length,
            statusLabel: '$verb $done / ${targets.length}…',
          );
        }
      }
    } finally {
      if (postsToDownload.isNotEmpty) {
        final batchSnapshot = List<PostSummary>.unmodifiable(postsToDownload);
        unawaited(
          _downloadQueue.enqueueBatch(batchSnapshot).then((batchResult) {
            if (!mounted || batchResult.completed <= 0) return;
            final failedSet = batchResult.failedPostIds.toSet();
            for (final post in batchSnapshot) {
              if (!failedSet.contains(post.id)) {
                _recordPostSignal(UserSignalType.download, post);
              }
            }
          }),
        );
      }
      if (mounted) {
        final wasCancelled = _batchCancelled;
        _batchProgressNotifier.value = const _BatchProgressState();
        setState(() {
          _isBatchRunning = false;
          _batchCancelToken = null;
          if (!wasCancelled && failedIds.isEmpty) {
            _selectedPostIds.clear();
          } else if (!wasCancelled && failedIds.isNotEmpty) {
            _selectedPostIds
              ..clear()
              ..addAll(failedIds);
          }
        });
        final summaryPastVerb = (!removeAll && postsToDownload.isNotEmpty)
            ? (upvoteOnFavorite
                  ? 'Favorited, upvoted & downloading'
                  : 'Favorited & downloading')
            : pastVerb;
        _showSnackBar(
          _formatBatchSummary(
            pastVerb: summaryPastVerb,
            succeeded: succeeded,
            failed: failed,
            total: targets.length,
            cancelled: wasCancelled,
          ),
        );
      }
    }
  }

  Future<void> _runBatchDownload() async {
    if (_isBatchRunning) return;
    final targets = _selectedPosts;
    if (targets.isEmpty) return;

    final queue = _downloadQueue;
    _batchProgressNotifier.value = _BatchProgressState(
      completed: 0,
      total: targets.length,
      statusLabel: 'Downloading 0 / ${targets.length}…',
    );
    setState(() {
      _isBatchRunning = true;
      _batchCancelled = false;
      _batchCancelToken = null;
    });

    void syncFromQueue() {
      if (!mounted) return;
      final done = queue.completed + queue.failed;
      final total = queue.total > 0 ? queue.total : targets.length;
      _batchProgressNotifier.value = _BatchProgressState(
        completed: done,
        total: total,
        statusLabel: queue.statusLabel.isNotEmpty
            ? queue.statusLabel
            : 'Downloading $done / $total…',
      );
    }

    queue.addListener(syncFromQueue);
    PostDownloadBatchResult? batchResult;
    try {
      batchResult = await queue.enqueueBatch(targets);
    } finally {
      queue.removeListener(syncFromQueue);
      if (mounted) {
        final wasCancelled =
            _batchCancelled || (batchResult?.cancelled ?? queue.wasCancelled);
        final failedIds = batchResult?.failedPostIds ?? const <int>[];
        final succeeded = batchResult?.completed ?? 0;
        final failed = batchResult?.failed ?? 0;
        final total = batchResult?.total ?? targets.length;
        if (!wasCancelled && succeeded > 0) {
          final failedSet = failedIds.toSet();
          for (final post in targets) {
            if (!failedSet.contains(post.id)) {
              _recordPostSignal(UserSignalType.download, post);
            }
          }
        }
        _batchProgressNotifier.value = const _BatchProgressState();
        setState(() {
          _isBatchRunning = false;
          _batchCancelToken = null;
          if (!wasCancelled && failedIds.isEmpty) {
            _selectedPostIds.clear();
          } else if (!wasCancelled && failedIds.isNotEmpty) {
            _selectedPostIds
              ..clear()
              ..addAll(failedIds);
          }
        });
        _showSnackBar(
          _formatBatchSummary(
            pastVerb: 'Downloaded',
            succeeded: succeeded,
            failed: failed,
            total: total,
            cancelled: wasCancelled,
          ),
        );
      }
    }
  }

  Future<void> _runBatchEdit() async {
    if (_isBatchRunning) return;
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) {
      _showSignInRequiredSnackBar('Sign in to edit posts.');
      return;
    }
    final targets = _selectedPosts;
    if (targets.isEmpty) return;

    final plan = await showBatchEditPostsSheet(
      context: context,
      selectedCount: targets.length,
      account: account,
      apiClient: widget.apiClient,
      tagAutocompleteService: widget.tagAutocompleteService,
      settingsRepository: widget.settingsRepository,
    );
    if (plan == null || !plan.hasAnyAction || !mounted) return;

    final updateRequest = plan.toPostUpdateRequest();
    final totalSteps =
        (updateRequest != null ? targets.length : 0) +
        (plan.poolAction == BatchEditPoolAction.addToExisting
            ? targets.length
            : (plan.poolAction == BatchEditPoolAction.createNew ? 1 : 0));
    final effectiveTotal = totalSteps > 0 ? totalSteps : targets.length;

    final cancelToken = CancelToken();
    var completedSteps = 0;
    _batchProgressNotifier.value = _BatchProgressState(
      completed: 0,
      total: effectiveTotal,
      statusLabel: updateRequest != null
          ? 'Editing 0 / ${targets.length}…'
          : 'Updating pool…',
    );
    setState(() {
      _isBatchRunning = true;
      _batchCancelled = false;
      _batchCancelToken = cancelToken;
    });

    var editedOk = 0;
    var editedFailed = 0;
    final failedIds = <int>{};
    String? poolSummaryMessage;
    String? poolErrorMessage;

    try {
      if (updateRequest != null) {
        for (final post in targets) {
          if (!mounted || _batchCancelled || cancelToken.isCancelled) break;
          try {
            final updated = await widget.apiClient.updatePost(
              account: account,
              postId: post.id,
              request: updateRequest,
              cancelToken: cancelToken,
            );
            if (!mounted) return;
            if (updated != null) {
              _controller.updatePost(updated.toSummary());
            }
            editedOk++;
          } on ApiException catch (error) {
            if (error.isCancelled) break;
            editedFailed++;
            failedIds.add(post.id);
          } catch (_) {
            editedFailed++;
            failedIds.add(post.id);
          }
          if (mounted) {
            completedSteps++;
            _batchProgressNotifier.value = _BatchProgressState(
              completed: completedSteps,
              total: effectiveTotal,
              statusLabel:
                  'Editing ${editedOk + editedFailed} / ${targets.length}…',
            );
          }
        }
      }

      if (mounted &&
          !_batchCancelled &&
          !cancelToken.isCancelled &&
          plan.hasPoolAction) {
        final targetIds = targets.map((p) => p.id).toList(growable: false);
        try {
          if (plan.poolAction == BatchEditPoolAction.createNew) {
            _batchProgressNotifier.value = _BatchProgressState(
              completed: completedSteps,
              total: effectiveTotal,
              statusLabel: 'Creating pool…',
            );
            final created = await widget.apiClient.createPool(
              account: account,
              name: plan.newPoolName,
              description: plan.newPoolDescription,
              category: plan.newPoolCategory,
              postIds: targetIds,
              cancelToken: cancelToken,
            );
            if (mounted) {
              completedSteps++;
              _batchProgressNotifier.value = _BatchProgressState(
                completed: completedSteps,
                total: effectiveTotal,
                statusLabel: 'Creating pool…',
              );
              poolSummaryMessage =
                  'Created Pool #${created.id}: ${created.displayName} (${targetIds.length} posts)';
            }
          } else if (plan.poolAction == BatchEditPoolAction.addToExisting &&
              plan.existingPoolId != null) {
            var addedCount = 0;
            for (final postId in targetIds) {
              if (!mounted || _batchCancelled || cancelToken.isCancelled) break;
              _batchProgressNotifier.value = _BatchProgressState(
                completed: completedSteps,
                total: effectiveTotal,
                statusLabel:
                    'Adding to Pool #${plan.existingPoolId} ($addedCount / ${targetIds.length})…',
              );
              await widget.apiClient.addPostToPool(
                account: account,
                poolId: plan.existingPoolId!,
                postId: postId,
                cancelToken: cancelToken,
              );
              addedCount++;
              if (mounted) {
                completedSteps++;
                _batchProgressNotifier.value = _BatchProgressState(
                  completed: completedSteps,
                  total: effectiveTotal,
                  statusLabel:
                      'Adding to Pool #${plan.existingPoolId} ($addedCount / ${targetIds.length})…',
                );
              }
            }
            final poolLabel = plan.existingPoolName != null
                ? 'Pool #${plan.existingPoolId} (${plan.existingPoolName})'
                : 'Pool #${plan.existingPoolId}';
            poolSummaryMessage =
                'Added $addedCount post${addedCount == 1 ? '' : 's'} to $poolLabel';
          }
        } on ApiException catch (error) {
          if (!error.isCancelled) {
            poolErrorMessage = error.message;
          }
        } catch (error) {
          poolErrorMessage = 'Pool update failed: $error';
        }
      }
    } finally {
      if (mounted) {
        final wasCancelled = _batchCancelled;
        _batchProgressNotifier.value = const _BatchProgressState();
        setState(() {
          _isBatchRunning = false;
          _batchCancelToken = null;
          if (!wasCancelled && failedIds.isEmpty && poolErrorMessage == null) {
            _selectedPostIds.clear();
          } else if (!wasCancelled && failedIds.isNotEmpty) {
            _selectedPostIds
              ..clear()
              ..addAll(failedIds);
          }
        });

        final parts = <String>[];
        if (updateRequest != null) {
          parts.add(
            _formatBatchSummary(
              pastVerb: 'Edited',
              succeeded: editedOk,
              failed: editedFailed,
              total: targets.length,
              cancelled: wasCancelled,
            ),
          );
        }
        if (poolSummaryMessage != null) {
          parts.add(poolSummaryMessage);
        }
        if (poolErrorMessage != null) {
          parts.add('Pool error: $poolErrorMessage');
        }
        if (parts.isNotEmpty) {
          _showSnackBar(parts.join(' • '));
        }
      }
    }
  }

  String _formatBatchSummary({
    required String pastVerb,
    required int succeeded,
    required int failed,
    required int total,
    required bool cancelled,
  }) {
    final noun = succeeded == 1 ? 'post' : 'posts';
    if (cancelled) {
      return 'Cancelled ($succeeded of $total completed)';
    }
    if (failed == 0) {
      return '$pastVerb $succeeded $noun';
    }
    return '$pastVerb $succeeded of $total posts ($failed failed)';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return ListenableBuilder(
      listenable: widget.settingsRepository,
      builder: (context, _) {
        final settings = widget.settingsRepository.settings;
        final leftHandedMode = settings.leftHandedMode;
        final isBigScreen = shouldShowDesktopNavigationRail(context);
        final safePadding = MediaQuery.paddingOf(context);
        final viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;
        final screenSize = MediaQuery.sizeOf(context);
        final hinge = verticalHingeBounds(context);
        final contentSafeLeft = (isBigScreen && !leftHandedMode)
            ? 0.0
            : safePadding.left;
        final contentSafeRight = (isBigScreen && leftHandedMode)
            ? 0.0
            : safePadding.right;
        var dockLeft = contentSafeLeft;
        var dockRight = contentSafeRight;
        if (hinge != null) {
          final railOuterPadding = leftHandedMode
              ? safePadding.right
              : safePadding.left;
          final railWidth = isBigScreen
              ? (settings.desktopRailExpanded
                        ? kDesktopRailExpandedWidth
                        : kDesktopRailCollapsedWidth) +
                    railOuterPadding
              : 0.0;
          final leftHalfWidth = hinge.left - safePadding.left;
          final rightHalfWidth =
              (screenSize.width - hinge.right) - safePadding.right;
          if (leftHalfWidth >= 320 && rightHalfWidth >= 320) {
            if (leftHandedMode) {
              dockRight = math.max(
                0.0,
                (screenSize.width - hinge.left) - railWidth,
              );
            } else {
              dockLeft = math.max(0.0, hinge.right - railWidth);
            }
          }
        }
        return HardwareKeyboardDetectorScope(
          enabled:
              widget.enableOnboardingGuides &&
              !isDesktopPlatform(theme.platform) &&
              !settings.hasSeenKeyboardShortcutsGuide,
          onHardwareKeyboardDetected: _onMobileHardwareKeyboardDetected,
          child: AppCommandPaletteScope(
            onOpenCommandPalette: () => _openCommandPalette(context),
            onOpenShortcutsGuide: () => _openShortcutsGuide(context),
            onJumpToSection: _jumpToSectionById,
            onStepSection: _stepMenuSection,
            onOpenSettings: _openSettingsSheet,
            child: AppRouteShortcutListener(
              onKeyEvent: _handleSearchScreenKeyEvent,
              child: PopScope(
                canPop: !_isSelectionMode,
                onPopInvokedWithResult: (didPop, _) {
                  if (!didPop && _isSelectionMode) {
                    if (_isBatchRunning) {
                      _cancelBatchAction();
                    } else {
                      _clearSelection();
                    }
                  }
                },
                child: Scaffold(
                  key: _scaffoldKey,
                  drawerEdgeDragWidth: isBigScreen
                      ? 0
                      : hamburgerMenuSwipeZoneWidth(screenSize.width),
                  onDrawerChanged: (open) {
                    if (!open) _scheduleInitialViewportViewedCheck();
                  },
                  onEndDrawerChanged: (open) {
                    if (!open) _scheduleInitialViewportViewedCheck();
                  },
                  drawer: (isBigScreen || leftHandedMode)
                      ? null
                      : _buildNavigationDrawer(theme, colors),
                  endDrawer: (isBigScreen || !leftHandedMode)
                      ? null
                      : _buildNavigationDrawer(theme, colors),
                  body: AppDrawerHostScope(
                    wrapChild: _wrapWithDrawerHost,
                    child: AppSearchFocusSuppressionScope(
                      suppressed: _drawerFocusSuppressed,
                      child: AppTypeToSearchScope(
                        controller: _searchTextController,
                        focusNode: _searchFocusNode,
                        enabled: !_isSelectionMode,
                        onChanged: (value) => _handleSearchQueryTextChanged(
                          value,
                          isSemanticMode:
                              widget
                                  .settingsRepository
                                  .settings
                                  .searchBarMode ==
                              SearchBarMode.semantic,
                        ),
                        child: Builder(
                          builder: (bodyContext) {
                            final mainContent = AppHorizontalSwipeScope(
                              controller: _swipeController,
                              child: LayoutBuilder(
                                builder: (stackContext, stackConstraints) {
                                  final availableStackHeight =
                                      stackConstraints.maxHeight.isFinite
                                      ? stackConstraints.maxHeight
                                      : math.max(
                                          0.0,
                                          screenSize.height - viewInsetsBottom,
                                        );
                                  return AppHorizontalSwipeDetector(
                                    controller: _swipeController,
                                    enabled:
                                        !_isDragSelecting &&
                                        (!settings.isInfiniteView ||
                                            !isBigScreen),
                                    excludeScreenEdges: !isBigScreen,
                                    drawerOnRight: leftHandedMode,
                                    onOpenDrawer: isBigScreen
                                        ? null
                                        : _openRootDrawer,
                                    onStep: (delta) {
                                      if (widget
                                          .settingsRepository
                                          .settings
                                          .isInfiniteView) {
                                        return;
                                      }
                                      if (delta > 0 && _controller.canGoNext) {
                                        final targetPage =
                                            _controller.currentPage + 1;
                                        HapticFeedback.selectionClick();
                                        if (!shouldShowPageSwitcher(context)) {
                                          showTransientPageIndicator(
                                            context,
                                            targetPage,
                                          );
                                        }
                                        unawaited(
                                          _changePage(_controller.nextPage),
                                        );
                                      } else if (delta < 0 &&
                                          _controller.canGoPrevious) {
                                        final targetPage = math.max(
                                          1,
                                          _controller.currentPage - 1,
                                        );
                                        HapticFeedback.selectionClick();
                                        if (!shouldShowPageSwitcher(context)) {
                                          showTransientPageIndicator(
                                            context,
                                            targetPage,
                                          );
                                        }
                                        unawaited(
                                          _changePage(_controller.previousPage),
                                        );
                                      }
                                    },
                                    child: Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        ListenableBuilder(
                                          listenable: Listenable.merge([
                                            _controller,
                                            widget.settingsRepository,
                                            _networkStatus,
                                            ?widget.followedTagsRepository,
                                          ]),
                                          builder: (context, _) => _buildBody(
                                            context,
                                            theme,
                                            colors,
                                          ),
                                        ),
                                        Positioned(
                                          top: safePadding.top,
                                          left: contentSafeLeft,
                                          right: contentSafeRight,
                                          child: ListenableBuilder(
                                            listenable: Listenable.merge([
                                              _controller,
                                              ?widget.followedTagsRepository,
                                            ]),
                                            builder: (context, _) {
                                              final followedSyncProgress =
                                                  widget
                                                      .followedTagsRepository
                                                      ?.syncProgress;
                                              final showFollowedSyncButton =
                                                  _controller
                                                      .isFollowedTagsSection &&
                                                  followedSyncProgress !=
                                                      null &&
                                                  followedSyncProgress
                                                      .isSyncing;
                                              if (showFollowedSyncButton) {
                                                return Padding(
                                                  padding:
                                                      const EdgeInsets.fromLTRB(
                                                        16,
                                                        12,
                                                        16,
                                                        0,
                                                      ),
                                                  child: Center(
                                                    child: FilledButton.tonalIcon(
                                                      key: const ValueKey(
                                                        'followed_sync_progress_button',
                                                      ),
                                                      onPressed: widget
                                                          .followedTagsRepository!
                                                          .cancelSync,
                                                      icon: SizedBox(
                                                        width: 16,
                                                        height: 16,
                                                        child: CircularProgressIndicator(
                                                          strokeWidth: 2.2,
                                                          value:
                                                              followedSyncProgress
                                                                  .fraction,
                                                        ),
                                                      ),
                                                      label: Text(
                                                        followedSyncProgress
                                                                .statusLabel
                                                                .isEmpty
                                                            ? 'Syncing followed tags…'
                                                            : followedSyncProgress
                                                                  .statusLabel,
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                      ),
                                                    ),
                                                  ),
                                                );
                                              }
                                              if (_controller.isLoading &&
                                                  _controller
                                                      .posts
                                                      .isNotEmpty) {
                                                return const LinearProgressIndicator(
                                                  minHeight: 3,
                                                );
                                              }
                                              return const SizedBox.shrink();
                                            },
                                          ),
                                        ),
                                        Positioned(
                                          top: safePadding.top + 12,
                                          left: contentSafeLeft + 16,
                                          right: contentSafeRight + 16,
                                          child: IgnorePointer(
                                            child: ValueListenableBuilder<String?>(
                                              valueListenable:
                                                  _topFeedbackNotifier,
                                              builder: (context, message, _) {
                                                if (message == null) {
                                                  return const SizedBox.shrink();
                                                }
                                                return Center(
                                                  child: ConstrainedBox(
                                                    constraints:
                                                        const BoxConstraints(
                                                          maxWidth: 480,
                                                        ),
                                                    child: Material(
                                                      key: const ValueKey(
                                                        'feed_top_toast',
                                                      ),
                                                      color:
                                                          colors.inverseSurface,
                                                      elevation: 4,
                                                      shape: RoundedRectangleBorder(
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              16,
                                                            ),
                                                        side:
                                                            isAmoledDarkTheme(
                                                              context,
                                                            )
                                                            ? amoledHairlineBorderSide(
                                                                context,
                                                              )
                                                            : BorderSide.none,
                                                      ),
                                                      child: Padding(
                                                        padding:
                                                            const EdgeInsets.symmetric(
                                                              horizontal: 16,
                                                              vertical: 12,
                                                            ),
                                                        child: Text(
                                                          message,
                                                          textAlign:
                                                              TextAlign.center,
                                                          style: theme
                                                              .textTheme
                                                              .bodyMedium
                                                              ?.copyWith(
                                                                color: colors
                                                                    .onInverseSurface,
                                                              ),
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                );
                                              },
                                            ),
                                          ),
                                        ),
                                        Positioned(
                                          left: dockLeft,
                                          right: dockRight,
                                          bottom: safePadding.bottom,
                                          child: Padding(
                                            padding: const EdgeInsets.fromLTRB(
                                              12,
                                              0,
                                              12,
                                              10,
                                            ),
                                            child: Center(
                                              child: ConstrainedBox(
                                                constraints:
                                                    const BoxConstraints(
                                                      maxWidth: 720,
                                                    ),
                                                child: _isSelectionMode
                                                    ? ListenableBuilder(
                                                        listenable:
                                                            Listenable.merge([
                                                              _controller,
                                                              _batchProgressNotifier,
                                                            ]),
                                                        builder: (context, _) {
                                                          final selectablePosts =
                                                              _computeSelectableAndSwipeablePosts();
                                                          final selectedPosts =
                                                              _selectedPosts;
                                                          final batchProgress =
                                                              _batchProgressNotifier
                                                                  .value;
                                                          return _BatchActionBar(
                                                            selectedCount:
                                                                selectedPosts
                                                                    .length,
                                                            allSelected:
                                                                selectablePosts
                                                                    .isNotEmpty &&
                                                                selectablePosts.every(
                                                                  (
                                                                    p,
                                                                  ) => _selectedPostIds
                                                                      .contains(
                                                                        p.id,
                                                                      ),
                                                                ),
                                                            allFavorited:
                                                                selectedPosts
                                                                    .isNotEmpty &&
                                                                selectedPosts.every(
                                                                  (p) => p
                                                                      .isFavorited,
                                                                ),
                                                            isRunning:
                                                                _isBatchRunning,
                                                            statusLabel:
                                                                batchProgress
                                                                    .statusLabel,
                                                            progress:
                                                                batchProgress
                                                                        .total >
                                                                    0
                                                                ? batchProgress
                                                                          .completed /
                                                                      batchProgress
                                                                          .total
                                                                : null,
                                                            onClearSelection:
                                                                _clearSelection,
                                                            onSelectAll:
                                                                _selectAllVisible,
                                                            onCancelBatch:
                                                                _cancelBatchAction,
                                                            onUpvote: () =>
                                                                _runBatchVote(
                                                                  1,
                                                                ),
                                                            onDownvote: () =>
                                                                _runBatchVote(
                                                                  -1,
                                                                ),
                                                            onFavorite:
                                                                _runBatchFavorite,
                                                            onSaveToSet:
                                                                _runBatchSaveToSet,
                                                            onEdit:
                                                                _runBatchEdit,
                                                            onDownload:
                                                                _runBatchDownload,
                                                            onRemoveFromHistory:
                                                                _controller
                                                                        .isHistorySection &&
                                                                    widget.viewHistoryRepository !=
                                                                        null
                                                                ? _removeSelectedFromHistory
                                                                : null,
                                                            leftHandedMode:
                                                                leftHandedMode,
                                                          );
                                                        },
                                                      )
                                                    : TapRegion(
                                                        onTapOutside: (_) {
                                                          _controller
                                                              .clearSuggestions();
                                                          if (!_quickJumpDismissed ||
                                                              !_semanticPreviewDismissed) {
                                                            _quickJumpDismissed =
                                                                true;
                                                            _semanticPreviewDismissed =
                                                                true;
                                                            _notifySearchOverlay();
                                                          }
                                                        },
                                                        child: ListenableBuilder(
                                                          listenable: Listenable.merge([
                                                            _controller,
                                                            _downloadQueue,
                                                            widget
                                                                .settingsRepository,
                                                            if (widget
                                                                    .permissionsController !=
                                                                null)
                                                              widget
                                                                  .permissionsController!,
                                                          ]),
                                                          builder: (context, _) {
                                                            final theme =
                                                                Theme.of(
                                                                  context,
                                                                );
                                                            final colors = theme
                                                                .colorScheme;
                                                            final activeFilterCount =
                                                                _controller
                                                                    .filters
                                                                    .activeCount;
                                                            final currentSettings =
                                                                widget
                                                                    .settingsRepository
                                                                    .settings;
                                                            final isSemanticMode =
                                                                currentSettings
                                                                    .searchBarMode ==
                                                                SearchBarMode
                                                                    .semantic;
                                                            final canModerate =
                                                                widget
                                                                    .permissionsController
                                                                    ?.permissions
                                                                    .canModerateQueue ==
                                                                true;
                                                            final isAnonymous =
                                                                widget
                                                                    .accountRepository
                                                                    .activeAccount
                                                                    ?.isAnonymous !=
                                                                false;
                                                            final textHeight =
                                                                MediaQuery.textScalerOf(
                                                                  context,
                                                                ).scale(16.0);
                                                            final estimatedSearchBarHeight =
                                                                math.max(
                                                                  kBottomChromeSearchBarHeight,
                                                                  textHeight *
                                                                          1.5 +
                                                                      24.0,
                                                                );
                                                            final activeBannerCount =
                                                                (_downloadQueue
                                                                        .hasInterruptedDownloads
                                                                    ? 1
                                                                    : 0) +
                                                                (_controller.warningMessage !=
                                                                        null
                                                                    ? 1
                                                                    : 0);
                                                            final bannerReserve =
                                                                activeBannerCount *
                                                                (math.max(
                                                                      64.0,
                                                                      textHeight *
                                                                              2.5 +
                                                                          24.0,
                                                                    ) +
                                                                    kBottomChromeGap);
                                                            final availableOverlayHeight = math.max(
                                                              0.0,
                                                              availableStackHeight -
                                                                  safePadding
                                                                      .top -
                                                                  kBottomChromeGap -
                                                                  safePadding
                                                                      .bottom -
                                                                  10.0 -
                                                                  estimatedSearchBarHeight -
                                                                  kBottomChromeGap -
                                                                  bannerReserve,
                                                            );
                                                            final maxOverlayHeight =
                                                                math.min(
                                                                  340.0,
                                                                  availableOverlayHeight,
                                                                );

                                                            final hasUnreadMail =
                                                                widget
                                                                    .permissionsController
                                                                    ?.permissions
                                                                    .hasMail ==
                                                                true;
                                                            final menuButton = IconButton(
                                                              key:
                                                                  const ValueKey(
                                                                    'drawer_menu_button',
                                                                  ),
                                                              tooltip: AppShortcutCatalog.tooltipWithShortcut(
                                                                'Menu',
                                                                'Ctrl+B',
                                                                platform: theme
                                                                    .platform,
                                                              ),
                                                              onPressed: () {
                                                                _dismissSearchFocus();
                                                                _controller
                                                                    .clearSuggestions();
                                                                if (shouldShowDesktopNavigationRail(
                                                                  context,
                                                                )) {
                                                                  _toggleDesktopRail();
                                                                  return;
                                                                }
                                                                if (leftHandedMode) {
                                                                  _scaffoldKey
                                                                      .currentState
                                                                      ?.openEndDrawer();
                                                                } else {
                                                                  _scaffoldKey
                                                                      .currentState
                                                                      ?.openDrawer();
                                                                }
                                                              },
                                                              icon: Badge(
                                                                isLabelVisible:
                                                                    hasUnreadMail,
                                                                child:
                                                                    const Icon(
                                                                      Icons
                                                                          .menu,
                                                                    ),
                                                              ),
                                                            );
                                                            final searchModeButton =
                                                                isSemanticMode
                                                                ? IconButton.filledTonal(
                                                                    key:
                                                                        const ValueKey(
                                                                          'search_mode_toggle_button',
                                                                        ),
                                                                    tooltip: AppShortcutCatalog.tooltipWithShortcut(
                                                                      'Semantic Search active — tap to switch to Tag Search',
                                                                      'Ctrl+Shift+M',
                                                                      platform:
                                                                          theme
                                                                              .platform,
                                                                    ),
                                                                    style: IconButton.styleFrom(
                                                                      backgroundColor:
                                                                          colors
                                                                              .tertiaryContainer,
                                                                      foregroundColor:
                                                                          colors
                                                                              .onTertiaryContainer,
                                                                    ),
                                                                    onPressed:
                                                                        _toggleSearchBarMode,
                                                                    icon: AnimatedSwitcher(
                                                                      duration: const Duration(
                                                                        milliseconds:
                                                                            180,
                                                                      ),
                                                                      child: const Icon(
                                                                        Icons
                                                                            .auto_awesome_rounded,
                                                                        key:
                                                                            ValueKey(
                                                                              'semantic_on',
                                                                            ),
                                                                      ),
                                                                    ),
                                                                  )
                                                                : IconButton(
                                                                    key:
                                                                        const ValueKey(
                                                                          'search_mode_toggle_button',
                                                                        ),
                                                                    tooltip: AppShortcutCatalog.tooltipWithShortcut(
                                                                      'Switch to Semantic Search (plain English)',
                                                                      'Ctrl+Shift+M',
                                                                      platform:
                                                                          theme
                                                                              .platform,
                                                                    ),
                                                                    onPressed:
                                                                        _toggleSearchBarMode,
                                                                    icon: AnimatedSwitcher(
                                                                      duration: const Duration(
                                                                        milliseconds:
                                                                            180,
                                                                      ),
                                                                      child: const Icon(
                                                                        Icons
                                                                            .auto_awesome_outlined,
                                                                        key:
                                                                            ValueKey(
                                                                              'semantic_off',
                                                                            ),
                                                                      ),
                                                                    ),
                                                                  );
                                                            final filtersButton =
                                                                activeFilterCount >
                                                                    0
                                                                ? IconButton.filledTonal(
                                                                    key:
                                                                        const ValueKey(
                                                                          'filters_button',
                                                                        ),
                                                                    tooltip: AppShortcutCatalog.tooltipWithShortcut(
                                                                      'Filters',
                                                                      'Ctrl+F',
                                                                      platform:
                                                                          theme
                                                                              .platform,
                                                                    ),
                                                                    style: IconButton.styleFrom(
                                                                      backgroundColor:
                                                                          colors
                                                                              .secondaryContainer,
                                                                      foregroundColor:
                                                                          colors
                                                                              .onSecondaryContainer,
                                                                    ),
                                                                    onPressed:
                                                                        _openFilters,
                                                                    icon: Badge.count(
                                                                      count:
                                                                          activeFilterCount,
                                                                      isLabelVisible:
                                                                          true,
                                                                      child: const Icon(
                                                                        Icons
                                                                            .tune,
                                                                      ),
                                                                    ),
                                                                  )
                                                                : IconButton(
                                                                    key:
                                                                        const ValueKey(
                                                                          'filters_button',
                                                                        ),
                                                                    tooltip: AppShortcutCatalog.tooltipWithShortcut(
                                                                      'Filters',
                                                                      'Ctrl+F',
                                                                      platform:
                                                                          theme
                                                                              .platform,
                                                                    ),
                                                                    onPressed:
                                                                        _openFilters,
                                                                    icon: Badge.count(
                                                                      count: 0,
                                                                      isLabelVisible:
                                                                          false,
                                                                      child: const Icon(
                                                                        Icons
                                                                            .tune,
                                                                      ),
                                                                    ),
                                                                  );
                                                            final utilityActions = <Widget>[
                                                              if (currentSettings
                                                                  .isSearchBarButtonVisible(
                                                                    SearchBarButton
                                                                        .searchMode,
                                                                  ))
                                                                searchModeButton,
                                                              if (_controller
                                                                      .isFollowedTagsSection &&
                                                                  widget.followedTagsRepository !=
                                                                      null &&
                                                                  currentSettings
                                                                      .isSearchBarButtonVisible(
                                                                        SearchBarButton
                                                                            .sectionActions,
                                                                      ))
                                                                IconButton(
                                                                  key:
                                                                      const ValueKey(
                                                                        'followed_tags_settings_button',
                                                                      ),
                                                                  tooltip: 'Followed tags settings',
                                                                  onPressed:
                                                                      _openFollowedTagsSettings,
                                                                  icon: const Icon(
                                                                    Icons
                                                                        .bookmarks_outlined,
                                                                  ),
                                                                ),
                                                              if (_controller
                                                                      .isFeedSection &&
                                                                  currentSettings
                                                                      .isSearchBarButtonVisible(
                                                                        SearchBarButton
                                                                            .sectionActions,
                                                                      ))
                                                                PopupMenuButton<
                                                                  String
                                                                >(
                                                                  key:
                                                                      const ValueKey(
                                                                        'feed_actions_button',
                                                                      ),
                                                                  tooltip: 'Feed options',
                                                                  padding:
                                                                      EdgeInsets
                                                                          .zero,
                                                                  icon: const Icon(
                                                                    Icons
                                                                        .auto_awesome_outlined,
                                                                  ),
                                                                  onSelected: (value) {
                                                                    if (value ==
                                                                        'refresh') {
                                                                      unawaited(
                                                                        _handleRefresh(),
                                                                      );
                                                                    } else if (value ==
                                                                        'reset') {
                                                                      unawaited(
                                                                        _confirmAndResetFeedTuning(),
                                                                      );
                                                                    }
                                                                  },
                                                                  itemBuilder: (_) => const [
                                                                    PopupMenuItem<
                                                                      String
                                                                    >(
                                                                      value: 'refresh',
                                                                      child:
                                                                          Text(
                                                                            'Refresh Feed',
                                                                          ),
                                                                    ),
                                                                    PopupMenuItem<
                                                                      String
                                                                    >(
                                                                      key:
                                                                          ValueKey(
                                                                            'feed_bar_reset_tuning_item',
                                                                          ),
                                                                      value: 'reset',
                                                                      child:
                                                                          Text(
                                                                            'Reset Feed tuning',
                                                                          ),
                                                                    ),
                                                                  ],
                                                                ),
                                                              if (currentSettings
                                                                  .isSearchBarButtonVisible(
                                                                    SearchBarButton
                                                                        .filters,
                                                                  ))
                                                                filtersButton,

                                                              if (currentSettings
                                                                  .isSearchBarButtonVisible(
                                                                    SearchBarButton
                                                                        .saveSearch,
                                                                  ))
                                                                IconButton(
                                                                  key:
                                                                      const ValueKey(
                                                                        'save_search_button',
                                                                      ),
                                                                  tooltip: AppShortcutCatalog.tooltipWithShortcut(
                                                                    'Save this search',
                                                                    'Ctrl+S',
                                                                    platform: theme
                                                                        .platform,
                                                                  ),
                                                                  onPressed: () =>
                                                                      unawaited(
                                                                        _bookmarkCurrentSearch(),
                                                                      ),
                                                                  icon: const Icon(
                                                                    Icons
                                                                        .bookmark_add_outlined,
                                                                  ),
                                                                ),
                                                            ];
                                                            if (widget.forkSessions !=
                                                                    null &&
                                                                _controller
                                                                        .section ==
                                                                    SearchSection
                                                                        .search &&
                                                                currentSettings
                                                                    .isSearchBarButtonVisible(
                                                                      SearchBarButton
                                                                          .forkSearch,
                                                                    )) {
                                                              utilityActions.add(
                                                                IconButton(
                                                                  key:
                                                                      const ValueKey(
                                                                        'saved_search_fork_sessions',
                                                                      ),
                                                                  tooltip: 'Saved search forks',
                                                                  onPressed:
                                                                      _openSavedSearchForks,
                                                                  icon: const Icon(
                                                                    Icons
                                                                        .bookmarks_outlined,
                                                                  ),
                                                                ),
                                                              );
                                                            }
                                                            if (_controller
                                                                    .canForkSearch &&
                                                                currentSettings
                                                                    .isSearchBarButtonVisible(
                                                                      SearchBarButton
                                                                          .forkSearch,
                                                                    )) {
                                                              utilityActions.add(
                                                                IconButton(
                                                                  key:
                                                                      const ValueKey(
                                                                        'fork_search_button',
                                                                      ),
                                                                  tooltip: 'Fork this search',
                                                                  onPressed:
                                                                      _openSearchForks,
                                                                  icon: const Icon(
                                                                    Icons
                                                                        .call_split,
                                                                  ),
                                                                ),
                                                              );
                                                            }
                                                            final Widget?
                                                            refreshButton =
                                                                currentSettings
                                                                    .isSearchBarButtonVisible(
                                                                      SearchBarButton
                                                                          .refresh,
                                                                    )
                                                                ? IconButton(
                                                                    key:
                                                                        const ValueKey(
                                                                          'refresh_posts_button',
                                                                        ),
                                                                    tooltip: AppShortcutCatalog.tooltipWithShortcut(
                                                                      'Refresh posts',
                                                                      'Ctrl+R',
                                                                      platform:
                                                                          theme
                                                                              .platform,
                                                                    ),
                                                                    onPressed:
                                                                        _controller
                                                                            .isLoading
                                                                        ? null
                                                                        : _handleRefresh,
                                                                    icon: const Icon(
                                                                      Icons
                                                                          .refresh_rounded,
                                                                    ),
                                                                  )
                                                                : null;
                                                            final Widget?
                                                            pageControlPill =
                                                                (currentSettings
                                                                        .isInfiniteView ||
                                                                    !shouldShowPageSwitcher(
                                                                      context,
                                                                    ))
                                                                ? null
                                                                : AppPagerPill(
                                                                    key:
                                                                        const ValueKey(
                                                                          'page_control_pill',
                                                                        ),
                                                                    prevKey:
                                                                        const ValueKey(
                                                                          'page_prev_button',
                                                                        ),
                                                                    nextKey:
                                                                        const ValueKey(
                                                                          'page_next_button',
                                                                        ),
                                                                    indicatorKey:
                                                                        const ValueKey(
                                                                          'page_indicator_button',
                                                                        ),
                                                                    page: _controller
                                                                        .currentPage,
                                                                    canGoPrevious:
                                                                        _controller
                                                                            .canGoPrevious,
                                                                    canGoNext:
                                                                        _controller
                                                                            .canGoNext,
                                                                    onPrevious: () =>
                                                                        _changePage(
                                                                          _controller
                                                                              .previousPage,
                                                                        ),
                                                                    onNext: () =>
                                                                        _changePage(
                                                                          _controller
                                                                              .nextPage,
                                                                        ),
                                                                    onTapPage:
                                                                        _controller
                                                                            .isLoading
                                                                        ? null
                                                                        : _openJumpToPageDialog,
                                                                  );

                                                            return Column(
                                                              mainAxisSize:
                                                                  MainAxisSize
                                                                      .min,
                                                              crossAxisAlignment:
                                                                  CrossAxisAlignment
                                                                      .stretch,
                                                              children: [
                                                                if (_downloadQueue
                                                                    .hasInterruptedDownloads)
                                                                  Padding(
                                                                    padding:
                                                                        const EdgeInsets.only(
                                                                          bottom:
                                                                              8,
                                                                        ),
                                                                    child: ExpressiveBannerCard(
                                                                      key:
                                                                          const ValueKey(
                                                                            'interrupted_downloads_banner',
                                                                          ),
                                                                      tone: ExpressiveBannerTone
                                                                          .secondary,
                                                                      icon: Icons
                                                                          .download_for_offline_outlined,
                                                                      elevation:
                                                                          2,
                                                                      message:
                                                                          '${_downloadQueue.interruptedCount} interrupted ${_downloadQueue.interruptedCount == 1 ? 'download' : 'downloads'} ready to resume',
                                                                      action: TextButton(
                                                                        key:
                                                                            const ValueKey(
                                                                              'resume_interrupted_downloads_button',
                                                                            ),
                                                                        style: TextButton.styleFrom(
                                                                          foregroundColor:
                                                                              colors.onSecondaryContainer,
                                                                        ),
                                                                        onPressed: () {
                                                                          unawaited(() async {
                                                                            final res =
                                                                                await _downloadQueue.resumeInterrupted();
                                                                            if (!mounted) {
                                                                              return;
                                                                            }
                                                                            _showSnackBar(
                                                                              _formatBatchSummary(
                                                                                pastVerb: 'Downloaded',
                                                                                succeeded: res.completed,
                                                                                failed: res.failed,
                                                                                total: res.total,
                                                                                cancelled: res.cancelled,
                                                                              ),
                                                                            );
                                                                          }());
                                                                        },
                                                                        child:
                                                                            const Text(
                                                                              'Resume',
                                                                            ),
                                                                      ),
                                                                      dismissKey:
                                                                          const ValueKey(
                                                                            'dismiss_interrupted_downloads_button',
                                                                          ),
                                                                      onDismiss: () => unawaited(
                                                                        _downloadQueue
                                                                            .dismissInterrupted(),
                                                                      ),
                                                                    ),
                                                                  ),
                                                                if (_controller
                                                                        .warningMessage !=
                                                                    null)
                                                                  Padding(
                                                                    padding:
                                                                        const EdgeInsets.only(
                                                                          bottom:
                                                                              8,
                                                                        ),
                                                                    child: ExpressiveBannerCard(
                                                                      tone: ExpressiveBannerTone
                                                                          .warning,
                                                                      elevation:
                                                                          2,
                                                                      message:
                                                                          _controller
                                                                              .warningMessage!,
                                                                    ),
                                                                  ),
                                                                LayoutBuilder(
                                                                  builder: (context, dockConstraints) {
                                                                    return ListenableBuilder(
                                                                      listenable: Listenable.merge([
                                                                        _controller
                                                                            .suggestionsNotifier,
                                                                        _searchTextController,
                                                                        _searchFocusNode,
                                                                        _searchOverlayRevision,
                                                                      ]),
                                                                      child:
                                                                          pageControlPill,
                                                                      builder: (context, pagePillChild) {
                                                                        final suggestions =
                                                                            _controller.suggestions;
                                                                        final parsedUrlTarget =
                                                                            (!_searchFocusNode.hasFocus ||
                                                                                _quickJumpDismissed)
                                                                            ? null
                                                                            : E621UrlRouter.parse(
                                                                                _searchTextController.text,
                                                                              );
                                                                        final quickJumpSections =
                                                                            (!_searchFocusNode.hasFocus ||
                                                                                _quickJumpDismissed ||
                                                                                parsedUrlTarget != null)
                                                                            ? const <
                                                                                AppSectionInfo
                                                                              >[]
                                                                            : AppSectionRegistry.matchQuery(_searchTextController.text, canModerateQueue: canModerate);
                                                                        final semanticTranslation =
                                                                            (isSemanticMode &&
                                                                                _searchFocusNode.hasFocus &&
                                                                                !_semanticPreviewDismissed &&
                                                                                parsedUrlTarget == null &&
                                                                                _searchTextController.text.trim().isNotEmpty)
                                                                            ? _cachedSemanticTranslation
                                                                            : null;
                                                                        final showCheatsheetPrompt =
                                                                            widget.enableOnboardingGuides &&
                                                                            !isSemanticMode &&
                                                                            !_cheatsheetPromptDismissed &&
                                                                            !currentSettings.hasSeenSearchCheatsheetGuide &&
                                                                            (isDesktopPlatform(theme.platform)
                                                                                ? currentSettings.hasSeenKeyboardShortcutsGuide
                                                                                : currentSettings.hasSeenGesturesGuide) &&
                                                                            _searchFocusNode.hasFocus;
                                                                        final quickJumpHighlight =
                                                                            (_suggestionHighlightIndex != null &&
                                                                                _suggestionHighlightIndex! >= 0 &&
                                                                                _suggestionHighlightIndex! < quickJumpSections.length)
                                                                            ? _suggestionHighlightIndex
                                                                            : null;
                                                                        final tagSuggestionHighlight =
                                                                            (_suggestionHighlightIndex != null &&
                                                                                _suggestionHighlightIndex! >= quickJumpSections.length &&
                                                                                _suggestionHighlightIndex! - quickJumpSections.length < suggestions.length)
                                                                            ? _suggestionHighlightIndex! - quickJumpSections.length
                                                                            : null;
                                                                        final showSemanticTranslation =
                                                                            semanticTranslation !=
                                                                                null &&
                                                                            (semanticTranslation.tags.isNotEmpty ||
                                                                                semanticTranslation.suggestions.isNotEmpty);
                                                                        final showTagSuggestions =
                                                                            !isSemanticMode &&
                                                                            _searchFocusNode.hasFocus &&
                                                                            suggestions.isNotEmpty;
                                                                        final overlayCards = <Widget>[
                                                                          if (showCheatsheetPrompt)
                                                                            _SearchCheatsheetPromptCard(
                                                                              onOpenGuide: _openSearchCheatsheetFromPrompt,
                                                                              onDismiss: _dismissSearchCheatsheetPrompt,
                                                                            ),
                                                                          if (parsedUrlTarget !=
                                                                              null)
                                                                            _E621UrlQuickOpenCard(
                                                                              target: parsedUrlTarget,
                                                                              onTap: () => _submitSearchInput(
                                                                                _searchTextController.text,
                                                                                isSemanticMode: isSemanticMode,
                                                                              ),
                                                                            ),
                                                                          if (quickJumpSections
                                                                              .isNotEmpty)
                                                                            SectionQuickJumpPanel(
                                                                              sections: quickJumpSections,
                                                                              isAnonymous: isAnonymous,
                                                                              highlightedIndex: quickJumpHighlight,
                                                                              onSelected: _onQuickJumpSelected,
                                                                            ),
                                                                          if (showSemanticTranslation)
                                                                            _SemanticTranslationPanel(
                                                                              translation: semanticTranslation,
                                                                              onSearchCompiled: () => _submitSearchInput(
                                                                                _searchTextController.text,
                                                                                isSemanticMode: true,
                                                                              ),
                                                                              onAddSuggestion: (tag) {
                                                                                appendTagsToController(_searchTextController, [tag]);
                                                                              },
                                                                              onOpenFullPicker: _openSemanticTagSearch,
                                                                            ),
                                                                          if (showTagSuggestions)
                                                                            TagSuggestionsPanel(
                                                                              suggestions: suggestions,
                                                                              maxHeight: math.min(
                                                                                240.0,
                                                                                maxOverlayHeight,
                                                                              ),
                                                                              highlightedIndex: tagSuggestionHighlight,
                                                                              onSelected: _onSuggestionSelected,
                                                                            ),
                                                                        ];
                                                                        final showSuggestionsArea =
                                                                            overlayCards.isNotEmpty;
                                                                        final showClear =
                                                                            _searchTextController.text.isNotEmpty &&
                                                                            currentSettings.isSearchBarButtonVisible(
                                                                              SearchBarButton.clearSearch,
                                                                            );
                                                                        final clearButton =
                                                                            showClear
                                                                            ? AppSearchBarClearButton(
                                                                                key: const ValueKey(
                                                                                  'clear_search_button',
                                                                                ),
                                                                                onPressed: _clearSearch,
                                                                              )
                                                                            : null;

                                                                        final Widget?
                                                                        followedTagsMarkAllViewedButton =
                                                                            (_controller.isFollowedTagsSection &&
                                                                                widget.followedTagsRepository != null &&
                                                                                currentSettings.isSearchBarButtonVisible(SearchBarButton.sectionActions))
                                                                            ? IconButton(
                                                                                key: const ValueKey(
                                                                                  'followed_tags_mark_all_viewed_button',
                                                                                ),
                                                                                tooltip: 'Mark all as viewed',
                                                                                onPressed: _markAllFollowedTagsAsViewed,
                                                                                icon: const Icon(Icons.done_all_rounded),
                                                                              )
                                                                            : null;

                                                                        // Top-right horizontal pill: every action except
                                                                        // Hamburger Menu and Send, with Refresh at the very right.
                                                                        final pillActions = <Widget>[
                                                                          ...utilityActions,
                                                                          ?clearButton,
                                                                          ?followedTagsMarkAllViewedButton,
                                                                          ?refreshButton,
                                                                        ];
                                                                        final dockPill =
                                                                            pillActions.isNotEmpty
                                                                            ? AppActionPill(
                                                                                key: const ValueKey(
                                                                                  'search_action_dock_pill',
                                                                                ),
                                                                                actions: pillActions,
                                                                              )
                                                                            : null;

                                                                        // Inside the bar: Hamburger Menu + Send button only.
                                                                        final submitButton = AppSearchBarSubmitButton(
                                                                          key:
                                                                              const ValueKey(
                                                                                'search_submit_button',
                                                                              ),
                                                                          onPressed: () => _submitSearchInput(
                                                                            _searchTextController.text,
                                                                            isSemanticMode:
                                                                                isSemanticMode,
                                                                          ),
                                                                        );
                                                                        final insideActions =
                                                                            <
                                                                              Widget
                                                                            >[
                                                                              submitButton,
                                                                            ];

                                                                        final Widget?
                                                                        searchLeading =
                                                                            leftHandedMode
                                                                            ? (insideActions.isEmpty
                                                                                  ? null
                                                                                  : Row(
                                                                                      mainAxisSize: MainAxisSize.min,
                                                                                      children: insideActions.reversed.toList(growable: false),
                                                                                    ))
                                                                            : menuButton;
                                                                        final searchTrailing =
                                                                            leftHandedMode
                                                                            ? <
                                                                                Widget
                                                                              >[menuButton]
                                                                            : insideActions;

                                                                        return Column(
                                                                          mainAxisSize:
                                                                              MainAxisSize.min,
                                                                          crossAxisAlignment:
                                                                              CrossAxisAlignment.stretch,
                                                                          children: [
                                                                            if (showSuggestionsArea)
                                                                              TextFieldTapRegion(
                                                                                child: Padding(
                                                                                  padding: const EdgeInsets.only(bottom: kBottomChromeGap),
                                                                                  child: overlayCards.length == 1 && showTagSuggestions
                                                                                      ? overlayCards.first
                                                                                      : ConstrainedBox(
                                                                                          constraints: BoxConstraints(maxHeight: maxOverlayHeight),
                                                                                          child: SingleChildScrollView(
                                                                                            child: Column(
                                                                                              mainAxisSize: MainAxisSize.min,
                                                                                              crossAxisAlignment: CrossAxisAlignment.stretch,
                                                                                              children: [
                                                                                                for (var i = 0; i < overlayCards.length; i++) ...[if (i > 0) const SizedBox(height: kBottomChromeGap), overlayCards[i]],
                                                                                              ],
                                                                                            ),
                                                                                          ),
                                                                                        ),
                                                                                ),
                                                                              )
                                                                            else if (pagePillChild != null ||
                                                                                dockPill != null)
                                                                              Padding(
                                                                                padding: const EdgeInsets.only(bottom: kBottomChromeGap),
                                                                                child: AppBottomUtilityRow(pager: pagePillChild, trailing: dockPill, mirrored: leftHandedMode),
                                                                              ),
                                                                            AppBottomSearchBar(
                                                                              searchBarKey: const ValueKey(
                                                                                'search_bar_input',
                                                                              ),
                                                                              controller: _searchTextController,
                                                                              focusNode: _searchFocusNode,
                                                                              hintText: _hintForSection(
                                                                                _controller.section,
                                                                                isSemanticMode: isSemanticMode,
                                                                              ),
                                                                              onTap: () {
                                                                                if (_quickJumpDismissed || _semanticPreviewDismissed) {
                                                                                  _quickJumpDismissed = false;
                                                                                  _semanticPreviewDismissed = false;
                                                                                  _notifySearchOverlay();
                                                                                }
                                                                                if (isSemanticMode) {
                                                                                  _scheduleSemanticTranslation(_searchTextController.text);
                                                                                }
                                                                              },
                                                                              onChanged: (value) => _handleSearchQueryTextChanged(
                                                                                value,
                                                                                isSemanticMode: isSemanticMode,
                                                                              ),
                                                                              onSubmitted: (value) => _submitSearchInput(
                                                                                value,
                                                                                isSemanticMode: isSemanticMode,
                                                                              ),
                                                                              leading: searchLeading,
                                                                              trailing: searchTrailing,
                                                                            ),
                                                                          ],
                                                                        );
                                                                      },
                                                                    );
                                                                  },
                                                                ),
                                                              ],
                                                            );
                                                          },
                                                        ),
                                                      ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            );
                            if (!isBigScreen) return mainContent;
                            final rail = _buildDesktopNavigationRail();
                            final contentPane = Expanded(
                              child: MediaQuery.removePadding(
                                context: bodyContext,
                                removeLeft: !leftHandedMode,
                                removeRight: leftHandedMode,
                                child: mainContent,
                              ),
                            );
                            return Row(
                              children: leftHandedMode
                                  ? <Widget>[contentPane, rail]
                                  : <Widget>[rail, contentPane],
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildBody(
    BuildContext bodyContext,
    ThemeData theme,
    ColorScheme colors,
  ) {
    final feedState = _currentFeedDisplayState;
    final posts = feedState.availablePosts;
    final safePadding = MediaQuery.paddingOf(bodyContext);

    if (posts.isEmpty &&
        (_controller.isLoading || _controller.isInitialSectionLoading)) {
      final settings = widget.settingsRepository.settings;
      return LayoutBuilder(
        builder: (skeletonContext, constraints) {
          final skeletonSafePadding = MediaQuery.paddingOf(skeletonContext);
          final effectiveWidth = math.max(
            1.0,
            constraints.maxWidth -
                skeletonSafePadding.left -
                skeletonSafePadding.right,
          );
          final columns = settings.resolveColumns(effectiveWidth);
          final tileBorderRadius = columns >= 4 ? 4.0 : 6.0;
          return ExpressiveGridSkeleton(
            columns: columns,
            forceSquare: settings.squareGridTiles,
            tileBorderRadius: tileBorderRadius,
          );
        },
      );
    }

    if (posts.isEmpty && _controller.errorMessage != null) {
      return LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          controller: _scrollController,
          padding: EdgeInsets.fromLTRB(
            24 + safePadding.left,
            24 + safePadding.top,
            24 + safePadding.right,
            152 + safePadding.bottom,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: math.max(
                0.0,
                constraints.maxHeight -
                    (24 + safePadding.top) -
                    (152 + safePadding.bottom),
              ),
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: ExpressiveErrorCard(
                  message: _controller.errorMessage!,
                  onRetry: _controller.refresh,
                ),
              ),
            ),
          ),
        ),
      );
    }

    if (posts.isEmpty && _controller.currentPage > 1) {
      return LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          controller: _scrollController,
          padding: EdgeInsets.fromLTRB(
            24 + safePadding.left,
            24 + safePadding.top,
            24 + safePadding.right,
            152 + safePadding.bottom,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: math.max(
                0.0,
                constraints.maxHeight -
                    (24 + safePadding.top) -
                    (152 + safePadding.bottom),
              ),
            ),
            child: Center(
              child: ExpressiveEmptyState(
                icon: Icons.last_page,
                title: 'No more posts on page ${_controller.currentPage}.',
                action: FilledButton.tonalIcon(
                  key: const ValueKey('back_to_previous_page_button'),
                  onPressed: () => _changePage(_controller.previousPage),
                  icon: const Icon(Icons.arrow_back),
                  label: Text('Back to page ${_controller.currentPage - 1}'),
                ),
              ),
            ),
          ),
        ),
      );
    }

    if (posts.isEmpty) {
      if (_controller.isFeedSection) {
        final hasFeedFilter =
            _controller.rawQuery.trim().isNotEmpty ||
            _controller.filters.activeCount > 0;
        if (hasFeedFilter) {
          return RefreshIndicator(
            edgeOffset: safePadding.top,
            onRefresh: _handleRefresh,
            child: ListView(
              controller: _scrollController,
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                24 + safePadding.left,
                safePadding.top,
                24 + safePadding.right,
                152 + safePadding.bottom,
              ),
              children: [
                const SizedBox(height: 120),
                Icon(
                  Icons.filter_alt_off_outlined,
                  size: 48,
                  color: colors.onSurfaceVariant,
                ),
                const SizedBox(height: 12),
                Center(
                  child: Text(
                    'No Feed posts matched this filter.',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                const SizedBox(height: 12),
                Center(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      if (_canLoadMoreEmptyFeed)
                        _buildLoadMoreEmptyFeedButton(),
                      if (_controller.rawQuery.trim().isNotEmpty)
                        OutlinedButton(
                          onPressed: _clearSearch,
                          child: const Text('Clear filter'),
                        ),
                      if (_controller.filters.activeCount > 0)
                        OutlinedButton(
                          onPressed: () =>
                              _controller.applyFilters(const SearchFilters()),
                          child: const Text('Reset filters'),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          );
        }
        return RefreshIndicator(
          edgeOffset: safePadding.top,
          onRefresh: _handleRefresh,
          child: ListView(
            controller: _scrollController,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              16 + safePadding.left,
              96 + safePadding.top,
              16 + safePadding.right,
              152 + safePadding.bottom,
            ),
            children: [_buildFeedEmptyRecoveryCard(context)],
          ),
        );
      }

      final isFollowedEmpty =
          _controller.isFollowedTagsSection &&
          widget.followedTagsRepository != null &&
          widget.followedTagsRepository!.tagCount == 0;
      final isHistoryFreshEmpty =
          _controller.isHistorySection &&
          _controller.rawQuery.trim().isEmpty &&
          _controller.filters.activeCount == 0;

      return RefreshIndicator(
        edgeOffset: safePadding.top,
        onRefresh: _handleRefresh,
        child: ListView(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            24 + safePadding.left,
            safePadding.top,
            24 + safePadding.right,
            152 + safePadding.bottom,
          ),
          children: [
            const SizedBox(height: 112),
            ExpressiveEmptyState(
              icon: isFollowedEmpty
                  ? Icons.bookmarks_outlined
                  : isHistoryFreshEmpty
                  ? Icons.history
                  : Icons.search_off_outlined,
              title: isFollowedEmpty
                  ? 'No followed tags yet.'
                  : isHistoryFreshEmpty
                  ? 'No viewed posts yet.'
                  : _controller.isHistorySection
                  ? 'No viewed posts matched this search.'
                  : 'No posts matched this search.',
              subtitle: isHistoryFreshEmpty
                  ? 'Posts you open will appear here.'
                  : null,
              action: isFollowedEmpty
                  ? FilledButton.icon(
                      key: const ValueKey('followed_empty_manage_button'),
                      onPressed: _openFollowedTagsSettings,
                      icon: const Icon(Icons.add),
                      label: const Text('Add followed tags'),
                    )
                  : (_controller.filters.activeCount > 0
                        ? OutlinedButton(
                            onPressed: () =>
                                _controller.applyFilters(const SearchFilters()),
                            child: const Text('Reset filters'),
                          )
                        : null),
            ),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (layoutContext, constraints) {
        final settings = widget.settingsRepository.settings;
        final bodySafePadding = MediaQuery.paddingOf(layoutContext);
        final effectiveGridWidth = math.max(
          1.0,
          constraints.maxWidth - bodySafePadding.left - bodySafePadding.right,
        );
        final hinge = verticalHingeBounds(layoutContext);
        final isBigScreen = shouldShowDesktopNavigationRail(layoutContext);
        final screenWidth = MediaQuery.sizeOf(layoutContext).width;
        final leftPaneOriginX = (isBigScreen && !settings.leftHandedMode)
            ? math.max(0.0, screenWidth - constraints.maxWidth)
            : 0.0;
        var columns = settings.resolveColumns(effectiveGridWidth);
        if (settings.gridColumns == null && hinge != null && columns.isOdd) {
          columns = (columns + 1).clamp(2, 6);
        }
        _lastResolvedGridColumns = columns;
        final sliverCrossAxisExtent = math.max(1.0, effectiveGridWidth - 8);
        double? hingeGapStart;
        double? hingeGapEnd;
        if (hinge != null && columns >= 2) {
          final gridLeftGlobalX = leftPaneOriginX + 4 + bodySafePadding.left;
          final rawLeft = hinge.left - gridLeftGlobalX;
          final rawRight = hinge.right - gridLeftGlobalX;
          final minGap = math.max(hinge.width, 4.0);
          final extra = (minGap - hinge.width) / 2.0;
          final candidateStart = rawLeft - extra;
          final candidateEnd = rawRight + extra;
          if (candidateStart >= 64.0 &&
              sliverCrossAxisExtent - candidateEnd >= 64.0) {
            hingeGapStart = candidateStart;
            hingeGapEnd = candidateEnd;
          }
        }
        final estimatedTileWidth = effectiveGridWidth / columns;
        final badgeDensity = estimatedTileWidth >= 135
            ? TileBadgeDensity.standard
            : (estimatedTileWidth >= 90
                  ? TileBadgeDensity.compact
                  : TileBadgeDensity.minimal);
        final tileBorderRadius = columns >= 4 ? 4.0 : 6.0;
        final decodeWidth = _currentGridDecodeWidth(
          viewportWidthOverride: effectiveGridWidth,
        );

        final blacklistRepo = widget.blacklistRepository;
        final blacklistEval = feedState.blacklistEvaluation;
        final displayPosts = feedState.visibleDisplayPosts;
        final blurredIds = feedState.blurredPostIds;
        final selectablePosts = feedState.selectableAndSwipeablePosts;
        final latestNews = _latestNewsUpdate;
        final showNewsBanner =
            latestNews != null && settings.lastDismissedNewsId != latestNews.id;
        final showBlacklistBar =
            blacklistRepo != null &&
            blacklistEval != null &&
            blacklistEval.hasAnyMatches;
        final followedSyncProgress =
            widget.followedTagsRepository?.syncProgress;
        final showFollowedSyncButton =
            _controller.isFollowedTagsSection &&
            followedSyncProgress != null &&
            followedSyncProgress.isSyncing;
        final syncTopOffset = showFollowedSyncButton
            ? math.max(68.0, MediaQuery.textScalerOf(context).scale(20) + 48.0)
            : 0.0;
        final dimViewed =
            settings.dimViewedPosts && !_controller.isHistorySection;

        final selectableIndexById = <int, int>{
          for (var i = 0; i < selectablePosts.length; i++)
            selectablePosts[i].id: i,
        };
        final displayIndexById = <int, int>{
          for (var i = 0; i < displayPosts.length; i++) displayPosts[i].id: i,
        };

        return DirectionalPageTransitionSwitcher(
          key: const ValueKey('search_page_transition_switcher'),
          pageIndex: _controller.currentPage,
          scopeKey: Object.hash(
            _controller.section,
            _controller.rawQuery,
            _controller.filters,
          ),
          enabled: !settings.isInfiniteView,
          child: RefreshIndicator(
            edgeOffset: safePadding.top + syncTopOffset,
            onRefresh: _handleRefresh,
            child: GestureDetector(
              key: _gridGestureKey,
              onLongPressStart: _handleGridLongPressStart,
              onLongPressMoveUpdate: _handleGridLongPressMoveUpdate,
              onLongPressEnd: (_) => _stopDragSelection(),
              onLongPressCancel: _stopDragSelection,
              child: CustomScrollView(
                controller: _scrollController,
                scrollCacheExtent: const ScrollCacheExtent.pixels(600),
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  if (showNewsBanner)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          8 + safePadding.left,
                          8 + safePadding.top + syncTopOffset,
                          8 + safePadding.right,
                          2,
                        ),
                        child: SiteNewsBanner(
                          newsUpdate: latestNews,
                          baseHost:
                              widget.accountRepository.activeAccount?.host ??
                              'https://e926.net',
                          onDismiss: () {
                            unawaited(
                              widget.settingsRepository.setLastDismissedNewsId(
                                latestNews.id,
                              ),
                            );
                          },
                          onOpenAllNews: () => _openAppSection(
                            AppSectionRegistry.byId(AppSectionId.newsUpdates),
                          ),
                          onOpenTagSearch: _searchQueryFromExternalScreen,
                          onOpenPostId: (id) => _openPostFromUpload(id, null),
                        ),
                      ),
                    ),
                  if (showBlacklistBar)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.only(
                          top: showNewsBanner
                              ? 0
                              : safePadding.top + syncTopOffset,
                          left: safePadding.left,
                          right: safePadding.right,
                        ),
                        child: BlacklistBar(
                          evaluation: blacklistEval,
                          displayMode: blacklistRepo.displayMode,
                          disabledRuleLines: blacklistRepo.disabledRuleLines,
                          onToggleRule: blacklistRepo.toggleRuleTemporarily,
                          onShowAll: blacklistRepo.disableAllRulesTemporarily,
                          onRehideAll: blacklistRepo.enableAllRules,
                          onEditBlacklist: _openBlacklistEditor,
                        ),
                      ),
                    ),
                  if (_controller.isFeedSection && _controller.isFeedColdStart)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          8 + safePadding.left,
                          (showNewsBanner || showBlacklistBar)
                              ? 8
                              : 8 + safePadding.top + syncTopOffset,
                          8 + safePadding.right,
                          4,
                        ),
                        child: Card(
                          key: const ValueKey('feed_cold_start_banner'),
                          color: colors.secondaryContainer,
                          margin: EdgeInsets.zero,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.auto_awesome_outlined,
                                  size: 20,
                                  color: colors.onSecondaryContainer,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Favorite posts or follow tags to personalize your Feed.',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colors.onSecondaryContainer,
                                    ),
                                  ),
                                ),
                                PopupMenuButton<String>(
                                  key: const ValueKey(
                                    'feed_banner_menu_button',
                                  ),
                                  tooltip: 'Feed options',
                                  icon: Icon(
                                    Icons.more_vert,
                                    size: 20,
                                    color: colors.onSecondaryContainer,
                                  ),
                                  onSelected: (value) {
                                    if (value == 'reset') {
                                      unawaited(_confirmAndResetFeedTuning());
                                    }
                                  },
                                  itemBuilder: (_) => const [
                                    PopupMenuItem<String>(
                                      key: ValueKey(
                                        'feed_reset_tuning_menu_item',
                                      ),
                                      value: 'reset',
                                      child: Text('Reset Feed tuning'),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (_controller.isFeedSection && displayPosts.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          16 + safePadding.left,
                          (showNewsBanner ||
                                  showBlacklistBar ||
                                  (_controller.isFeedSection &&
                                      _controller.isFeedColdStart))
                              ? 24
                              : 24 + safePadding.top + syncTopOffset,
                          16 + safePadding.right,
                          152 + safePadding.bottom,
                        ),
                        child: Center(
                          child: _buildFeedEmptyRecoveryCard(context),
                        ),
                      ),
                    )
                  else ...[
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        4 + safePadding.left,
                        (showNewsBanner ||
                                showBlacklistBar ||
                                (_controller.isFeedSection &&
                                    _controller.isFeedColdStart))
                            ? 4
                            : 4 + safePadding.top + syncTopOffset,
                        4 + safePadding.right,
                        (settings.isInfiniteView &&
                                _controller.isLoadingMore &&
                                displayPosts.isNotEmpty)
                            ? 12
                            : 152 + safePadding.bottom,
                      ),
                      sliver: SliverJustifiedPostGrid(
                        key: _gridSliverKey,
                        posts: displayPosts,
                        crossAxisCount: columns,
                        crossAxisExtent: effectiveGridWidth,
                        mainAxisSpacing: 4,
                        crossAxisSpacing: 4,
                        forceSquare:
                            widget.settingsRepository.settings.squareGridTiles,
                        hingeGapStart: hingeGapStart,
                        hingeGapEnd: hingeGapEnd,
                        onLayoutComputed: (layout) {
                          _lastGridLayout = layout;
                          _scheduleInitialViewportViewedCheck();
                          if (widget
                              .settingsRepository
                              .settings
                              .isInfiniteView) {
                            _scheduleInfiniteLayoutCheck();
                          }
                        },
                        itemBuilder: (context, post) {
                          final settings = widget.settingsRepository.settings;
                          final showNewPills =
                              _isNewPostPillsEnabled(settings) &&
                              widget.followedTagsRepository != null;
                          final newPostIds = showNewPills
                              ? widget.followedTagsRepository!.newPostIds
                              : const <int>{};
                          final doubleTapAction = settings.doubleTapAction;
                          final isBlurred = blurredIds.contains(post.id);
                          final tileIndex = selectableIndexById[post.id] ?? -1;
                          final displayIndex = displayIndexById[post.id] ?? -1;
                          final isKeyboardFocused =
                              _focusedPostIndex != null &&
                              displayIndex == _focusedPostIndex;
                          Widget tile = PostGridTile(
                            post: post,
                            resolution: _effectiveGridResolution,
                            cacheWidth: decodeWidth,
                            forceSquare: settings.squareGridTiles,
                            animateVideo: settings.animateGridVideos,
                            borderRadius: tileBorderRadius,
                            badgeDensity: badgeDensity,
                            heroTag: (isBlurred || post.isVideo || post.isSwf)
                                ? null
                                : '${_heroPrefix}_post_${post.id}',
                            isBlurredByBlacklist: isBlurred,
                            isDimmedViewed:
                                dimViewed && _viewedPostIds.contains(post.id),
                            showNewBadge:
                                showNewPills &&
                                !isBlurred &&
                                !_controller.isHistorySection &&
                                newPostIds.contains(post.id) &&
                                !_viewedPostIds.contains(post.id),
                            isSelectionMode: _isSelectionMode && !isBlurred,
                            isSelected:
                                !isBlurred &&
                                _selectedPostIds.contains(post.id),
                            feedReasonTags: _controller.isFeedSection
                                ? _controller.feedReasonTagsForPost(post.id)
                                : const [],
                            onDismissFromFeed: _controller.isFeedSection
                                ? () => _handleDismissFromFeed(post)
                                : null,
                            onTap: () {
                              if (_isSelectionMode) {
                                if (!isBlurred) {
                                  _togglePostSelection(post.id);
                                }
                              } else {
                                _openPostViewer(post);
                              }
                            },
                            onDoubleTap:
                                (doubleTapAction == DoubleTapAction.none ||
                                    isBlurred)
                                ? null
                                : () => _handleGridDoubleTap(post),
                          );
                          if (isKeyboardFocused) {
                            tile = DecoratedBox(
                              key: ValueKey('grid_focus_ring_${post.id}'),
                              position: DecorationPosition.foreground,
                              decoration: BoxDecoration(
                                color: colors.primary.withValues(alpha: 0.10),
                                borderRadius: BorderRadius.circular(
                                  tileBorderRadius,
                                ),
                                border: Border.all(
                                  color: colors.primary,
                                  width: 3,
                                ),
                              ),
                              child: tile,
                            );
                          }
                          return ExcludeFocus(
                            child: MetaData(
                              metaData: _GridPostHitTarget(
                                index: tileIndex,
                                postId: post.id,
                              ),
                              behavior: HitTestBehavior.translucent,
                              child: tile,
                            ),
                          );
                        },
                      ),
                    ),
                    if (settings.isInfiniteView &&
                        _controller.isLoadingMore &&
                        displayPosts.isNotEmpty)
                      SliverToBoxAdapter(
                        key: const ValueKey('infinite_view_loading_footer'),
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            16,
                            16,
                            16,
                            152 + safePadding.bottom,
                          ),
                          child: Center(
                            child: SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: colors.primary,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildFeedEmptyRecoveryCard(BuildContext context) {
    return Card(
      key: const ValueKey('feed_empty_recovery_card'),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ExpressiveEmptyState(
          icon: Icons.dynamic_feed_outlined,
          title: 'All posts filtered or dismissed',
          subtitle: _canLoadMoreEmptyFeed
              ? 'More pages may have matching posts.'
              : 'Refresh for new picks or reset your Feed tuning.',
          action: Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              if (_canLoadMoreEmptyFeed) _buildLoadMoreEmptyFeedButton(),
              FilledButton.icon(
                key: const ValueKey('feed_empty_refresh_button'),
                onPressed: _handleRefresh,
                icon: const Icon(Icons.refresh),
                label: const Text('Refresh'),
              ),
              OutlinedButton.icon(
                key: const ValueKey('feed_empty_reset_button'),
                onPressed: _confirmAndResetFeedTuning,
                icon: const Icon(Icons.restart_alt),
                label: const Text('Reset Feed tuning'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLoadMoreEmptyFeedButton() {
    final loading = _controller.isLoadingMore;
    return FilledButton.tonalIcon(
      key: const ValueKey('feed_load_more_empty_button'),
      onPressed: loading
          ? null
          : () =>
                unawaited(_controller.loadMoreInfinite(currentVisibleIndex: 0)),
      icon: const Icon(Icons.expand_more),
      label: Text(loading ? 'Loading…' : 'Load more'),
    );
  }

  String _hintForSection(SearchSection section, {bool isSemanticMode = false}) {
    if (isSemanticMode) {
      return 'Describe in plain English (e.g. fluffy fox in woods)';
    }
    return switch (section) {
      SearchSection.search => 'Search tags',
      SearchSection.feed => 'Filter Feed',
      SearchSection.hot => 'Search hot posts',
      SearchSection.favorites => 'Search favorites',
      SearchSection.followedTags => 'Filter followed tags',
      SearchSection.history => 'Search history',
      SearchSection.pending => 'Search pending posts',
      SearchSection.modqueue => 'Search modqueue',
    };
  }

  SearchSection? _feedSectionFor(AppSectionId id) => switch (id) {
    AppSectionId.search => SearchSection.search,
    AppSectionId.feed => SearchSection.feed,
    AppSectionId.hot => SearchSection.hot,
    AppSectionId.favorites => SearchSection.favorites,
    AppSectionId.followedTags => SearchSection.followedTags,
    AppSectionId.history => SearchSection.history,
    AppSectionId.pending => SearchSection.pending,
    AppSectionId.modqueue => SearchSection.modqueue,
    _ => null,
  };

  void _onQuickJumpSelected(AppSectionInfo section) {
    _dismissSearchFocus();
    _controller.clearSuggestions();
    final activeQuery = _controller.rawQuery;
    _searchTextController.value = TextEditingValue(
      text: activeQuery,
      selection: TextSelection.collapsed(offset: activeQuery.length),
    );
    _quickJumpDismissed = true;
    _notifySearchOverlay();
    _openAppSection(section, scrollToTopIfSame: true);
  }

  void _openSettingsSheet({BuildContext? hostContext}) {
    if (_isSettingsSheetOpen) return;
    _dismissSearchFocus();
    final sheetContext = hostContext ?? context;
    if (!sheetContext.mounted) return;
    _isSettingsSheetOpen = true;
    unawaited(
      showSettingsSheet(
        context: sheetContext,
        settingsRepository: widget.settingsRepository,
        tagDatabaseRepository: widget.tagDatabaseRepository,
        followedTagsRepository: widget.followedTagsRepository,
        tagAutocompleteService: widget.tagAutocompleteService,
        imageCacheService: widget.imageCacheService,
        networkStatusService: _networkStatus,
        permissionsController: widget.permissionsController,
        storageService: widget.storageService,
        downloadMetadataUpdater: widget.downloadMetadataUpdater,
        backupService: widget.backupService,
        aiTaggerService: _aiTaggerService,
        onOpenBlacklist: widget.blacklistRepository != null
            ? _openBlacklistEditor
            : null,
        onResetFeedTuning: widget.userSignalStore != null
            ? () async {
                await _controller.resetFeedTuning();
                _invalidateFeedDisplayCache();
                if (mounted) _showSnackBar('Feed tuning reset');
              }
            : null,
        onOpenSiteSettings: _openSiteSettingsScreen,
        onOpenSupport: _openSupportScreen,
        onOpenHelpPages: () =>
            _openAppSection(AppSectionRegistry.byId(AppSectionId.helpPages)),
        onOpenServerDiagnostics: () {
          final account = widget.accountRepository.activeAccount;
          if (account == null) return;
          showServerDiagnosticsSheet(
            context: context,
            account: account,
            apiClient: widget.apiClient,
          );
        },
        onOpenDbExports: () =>
            _openAppSection(AppSectionRegistry.byId(AppSectionId.dbExports)),
        onOpenApiKeys: () {
          final account = widget.accountRepository.activeAccount;
          if (account == null) return;
          showApiKeysSheet(
            context: context,
            account: account,
            apiClient: widget.apiClient,
          );
        },
        onOpenSiteStats: () =>
            _openAppSection(AppSectionRegistry.byId(AppSectionId.siteStats)),
        onBackupRestored: () {
          unawaited(_controller.refresh());
        },
        onWifiOnlyChanged: widget.onTagDbWifiOnlyChanged,
        onFollowedTagsSyncIntervalChanged:
            widget.onFollowedTagsSyncIntervalChanged,
        onRequestNotificationPermission: widget.onRequestNotificationPermission,
      ).whenComplete(() {
        _isSettingsSheetOpen = false;
        _dismissSearchFocusOnReturn();
      }),
    );
  }

  AppSectionId _sectionIdForFeed(SearchSection section) => switch (section) {
    SearchSection.search => AppSectionId.search,
    SearchSection.feed => AppSectionId.feed,
    SearchSection.hot => AppSectionId.hot,
    SearchSection.favorites => AppSectionId.favorites,
    SearchSection.followedTags => AppSectionId.followedTags,
    SearchSection.history => AppSectionId.history,
    SearchSection.pending => AppSectionId.pending,
    SearchSection.modqueue => AppSectionId.modqueue,
  };

  Widget _buildDesktopNavigationRail({
    BuildContext? hostContext,
    AppSectionId? activeStandaloneSection,
    bool isNestedDetail = false,
  }) {
    final listenables = <Listenable>[
      _controller,
      widget.accountRepository,
      widget.settingsRepository,
      if (widget.permissionsController != null) widget.permissionsController!,
    ];
    return ListenableBuilder(
      listenable: Listenable.merge(listenables),
      builder: (context, _) {
        final settings = widget.settingsRepository.settings;
        final account = widget.accountRepository.activeAccount;
        final permissions =
            widget.permissionsController?.permissions ??
            const UserPermissions.anonymous();
        final activeSectionId =
            activeStandaloneSection ?? _sectionIdForFeed(_controller.section);
        return DesktopNavigationRail(
          expanded: settings.desktopRailExpanded,
          onExpandedChanged: (expanded) {
            unawaited(
              widget.settingsRepository.setDesktopRailExpanded(expanded),
            );
          },
          settings: settings,
          activeSectionId: activeSectionId,
          account: account,
          permissions: permissions,
          isRightEdge: settings.leftHandedMode,
          sharedScrollOffset: _desktopRailScrollOffset,
          onSelectSection: (section) {
            _dismissSearchFocus();
            _controller.clearSuggestions();
            if (hostContext != null) {
              if (!isNestedDetail &&
                  activeStandaloneSection != null &&
                  section.id == activeStandaloneSection) {
                AppScrollToTopScope.scrollToTop(hostContext);
                return;
              }
              if (section.id == AppSectionId.settings) {
                _openSettingsSheet(hostContext: hostContext);
                return;
              }
              final feed = _feedSectionFor(section.id);
              if (feed != null) {
                unawaited(_switchSection(feed, scrollToTopIfSame: false));
                Navigator.of(this.context).popUntil((route) => route.isFirst);
                return;
              }
              _openAppSection(section, replaceExistingStandalone: true);
              return;
            }
            final feed = _feedSectionFor(section.id);
            if (feed != null) {
              _switchSection(feed, scrollToTopIfSame: true);
            } else {
              _openAppSection(section);
            }
          },
          onOpenAccountSwitcher: () {
            _dismissSearchFocus();
            showAccountSwitcherSheet(
              context: hostContext ?? context,
              accountRepository: widget.accountRepository,
              apiClient: widget.apiClient,
            );
          },
          onOpenSettings: () => _openSettingsSheet(hostContext: hostContext),
        );
      },
    );
  }

  Widget _wrapWithDrawerHost(Widget child) {
    return _DrawerSwipeHost(
      settingsRepository: widget.settingsRepository,
      enableHardwareKeyboardDetection: widget.enableOnboardingGuides,
      onHardwareKeyboardDetected: (hostContext) =>
          _onMobileHardwareKeyboardDetected(hostContext: hostContext),
      onOpenCommandPalette: (hostContext, toggleDrawer) => _openCommandPalette(
        hostContext,
        fromPushedRoute: true,
        onToggleDrawer: toggleDrawer,
      ),
      onOpenShortcutsGuide: _openShortcutsGuide,
      onJumpToSection: (hostContext, sectionId) =>
          _jumpToSectionById(sectionId, hostContext: hostContext),
      onStepSection: (hostContext, delta) =>
          _stepMenuSection(delta, hostContext: hostContext),
      onOpenSettings: (hostContext) =>
          _openSettingsSheet(hostContext: hostContext),
      drawerBuilder: (drawerHostContext, focusScopeNode) {
        final theme = Theme.of(drawerHostContext);
        return _buildNavigationDrawer(
          theme,
          theme.colorScheme,
          hostContext: drawerHostContext,
          drawerFocusScopeNode: focusScopeNode,
        );
      },
      railBuilder: (railHostContext, {bool isNested = false}) =>
          _buildDesktopNavigationRail(
            hostContext: railHostContext,
            isNestedDetail: true,
          ),
      child: child,
    );
  }

  void _pushWithDrawer({
    required WidgetBuilder builder,
    AppSectionId? activeSectionId,
    bool replaceExistingStandalone = false,
  }) {
    _dismissSearchFocus();
    final route = _SectionHostPageRoute<void>(
      builder: (routeContext, contentTransition) => _DrawerSwipeHost(
        settingsRepository: widget.settingsRepository,
        contentTransition: contentTransition,
        enableHardwareKeyboardDetection: widget.enableOnboardingGuides,
        onHardwareKeyboardDetected: (hostContext) =>
            _onMobileHardwareKeyboardDetected(hostContext: hostContext),
        onOpenCommandPalette: (hostContext, toggleDrawer) =>
            _openCommandPalette(
              hostContext,
              fromPushedRoute: true,
              currentStandaloneSection: activeSectionId,
              onToggleDrawer: toggleDrawer,
            ),
        onOpenShortcutsGuide: _openShortcutsGuide,
        onJumpToSection: (hostContext, sectionId) => _jumpToSectionById(
          sectionId,
          hostContext: hostContext,
          currentStandaloneSection: activeSectionId,
        ),
        onStepSection: (hostContext, delta) => _stepMenuSection(
          delta,
          hostContext: hostContext,
          currentStandaloneSection: activeSectionId,
        ),
        onOpenSettings: (hostContext) =>
            _openSettingsSheet(hostContext: hostContext),
        drawerBuilder: (drawerHostContext, focusScopeNode) {
          final theme = Theme.of(drawerHostContext);
          return _buildNavigationDrawer(
            theme,
            theme.colorScheme,
            hostContext: drawerHostContext,
            activeStandaloneSection: activeSectionId,
            drawerFocusScopeNode: focusScopeNode,
          );
        },
        railBuilder: (railHostContext, {bool isNested = false}) =>
            _buildDesktopNavigationRail(
              hostContext: railHostContext,
              activeStandaloneSection: activeSectionId,
              isNestedDetail: isNested,
            ),
        child: builder(routeContext),
      ),
    );
    final navigator = Navigator.of(context);
    final pushFuture = replaceExistingStandalone
        ? navigator.pushAndRemoveUntil<void>(route, (r) => r.isFirst)
        : navigator.push<void>(route);
    pushFuture.whenComplete(_dismissSearchFocusOnReturn);
  }

  void _openSiteSettingsScreen({bool replaceExistingStandalone = false}) {
    _pushWithDrawer(
      activeSectionId: AppSectionId.siteSettings,
      replaceExistingStandalone: replaceExistingStandalone,
      builder: (_) => SiteSettingsScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        tagDatabaseRepository: widget.tagDatabaseRepository,
      ),
    );
  }

  void _openSupportScreen({bool replaceExistingStandalone = false}) {
    _pushWithDrawer(
      activeSectionId: AppSectionId.support,
      replaceExistingStandalone: replaceExistingStandalone,
      builder: (_) =>
          SupportE305Screen(settingsRepository: widget.settingsRepository),
    );
  }

  void _openPoolsScreen({bool replaceExistingStandalone = false}) {
    _pushWithDrawer(
      activeSectionId: AppSectionId.pools,
      replaceExistingStandalone: replaceExistingStandalone,
      builder: (_) => PoolsScreen(
        accountRepository: widget.accountRepository,
        settingsRepository: widget.settingsRepository,
        apiClient: widget.apiClient,
        imageCacheService: widget.imageCacheService,
        permissions: widget.permissionsController?.permissions,
        onSearchTagQuery: _searchQueryFromExternalScreen,
        onOpenUserName: _openUserProfile,
        onOpenPostId: (id) => _openPostFromUpload(id, null),
        onOpenWiki: _openWikiByTitle,
      ),
    );
  }

  void _openForumsScreen({bool replaceExistingStandalone = false}) {
    _pushWithDrawer(
      activeSectionId: AppSectionId.forums,
      replaceExistingStandalone: replaceExistingStandalone,
      builder: (_) => ForumsScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        onSearchTagQuery: _searchQueryFromExternalScreen,
      ),
    );
  }

  void _searchQueryFromExternalScreen(String query) {
    final clean = query.trim();
    if (clean.isEmpty || !mounted) return;
    _dismissSearchFocus();
    Navigator.of(context).popUntil((route) => route.isFirst);
    if (!mounted) return;
    _clearSelection();
    _searchTextController.value = TextEditingValue(
      text: clean,
      selection: TextSelection.collapsed(offset: clean.length),
    );
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
    unawaited(_controller.searchTagFromViewer(clean));
    _dismissSearchFocusOnReturn();
  }

  void _openWikiByTitle(String title) {
    final clean = title.trim();
    if (clean.isEmpty || !mounted) return;
    _pushWithDrawer(
      activeSectionId: AppSectionId.wiki,
      builder: (_) => WikiArticleDetailScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        title: clean,
        permissions: widget.permissionsController?.permissions,
        onSearchTagQuery: _searchQueryFromExternalScreen,
        onOpenPostId: (id) => _openPostFromUpload(id, null),
        onOpenUserName: _openUserProfile,
        onOpenWiki: _openWikiByTitle,
      ),
    );
  }

  Future<void> _openWikiById(int wikiId) async {
    if (!mounted) return;
    final account = widget.accountRepository.activeAccount;
    if (account == null) {
      _showSnackBar('No active account available.');
      return;
    }
    try {
      final detail = await WikiHelpArtistApi(widget.apiClient)
          .fetchWikiPage(account: account, idOrTitle: wikiId);
      if (!mounted) return;
      final article = WikiArticle(
        id: detail.id,
        title: detail.title,
        body: detail.body,
        otherNames: detail.otherNames,
        isLocked: detail.isLocked,
        isDeleted: detail.isDeleted,
        parent: detail.parent,
        updatedAt: detail.updatedAt,
      );
      _pushWithDrawer(
        activeSectionId: AppSectionId.wiki,
        builder: (_) => WikiArticleDetailScreen(
          accountRepository: widget.accountRepository,
          apiClient: widget.apiClient,
          article: article,
          permissions: widget.permissionsController?.permissions,
          onSearchTagQuery: _searchQueryFromExternalScreen,
          onOpenPostId: (id) => _openPostFromUpload(id, null),
          onOpenUserName: _openUserProfile,
          onOpenWiki: _openWikiByTitle,
        ),
      );
    } on ApiException catch (error) {
      if (mounted) _showSnackBar(error.message);
    } catch (_) {
      if (mounted) _showSnackBar('Could not load wiki page #$wikiId.');
    }
  }

  Future<void> _openPoolById(int poolId) async {
    if (!mounted) return;
    final account = widget.accountRepository.activeAccount;
    if (account == null) {
      _showSnackBar('No active account available.');
      return;
    }
    try {
      final pool = await widget.apiClient.fetchPool(
        account: account,
        poolId: poolId,
      );
      if (!mounted) return;
      _pushWithDrawer(
        activeSectionId: AppSectionId.pools,
        builder: (_) => PoolDetailScreen(
          initialPool: pool,
          accountRepository: widget.accountRepository,
          settingsRepository: widget.settingsRepository,
          apiClient: widget.apiClient,
          imageCacheService: widget.imageCacheService,
          permissions: widget.permissionsController?.permissions,
          onSearchTagQuery: _searchQueryFromExternalScreen,
          onOpenUserName: _openUserProfile,
          onOpenPostId: (id) => _openPostFromUpload(id, null),
          onOpenWiki: _openWikiByTitle,
        ),
      );
    } on ApiException catch (error) {
      if (mounted) _showSnackBar(error.message);
    } catch (_) {
      if (mounted) _showSnackBar('Could not load pool #$poolId.');
    }
  }

  Future<void> _openSetById(int setId) async {
    if (!mounted) return;
    final account = widget.accountRepository.activeAccount;
    if (account == null) {
      _showSnackBar('No active account available.');
      return;
    }
    try {
      final detail = await SetsAndPoolsApi(widget.apiClient)
          .fetchSetById(account: account, setId: setId);
      if (!mounted) return;
      final postSet = PostSetItem(
        id: detail.id,
        name: detail.name,
        shortname: detail.shortname,
        description: detail.description,
        isPublic: detail.isPublic,
        postCount: detail.postCount,
        postIds: detail.postIds,
        creatorId: detail.creatorId > 0 ? detail.creatorId : null,
        updatedAt: detail.updatedAt,
      );
      _pushWithDrawer(
        activeSectionId: AppSectionId.sets,
        builder: (_) => SetDetailScreen(
          postSet: postSet,
          accountRepository: widget.accountRepository,
          apiClient: widget.apiClient,
          onSearchTagQuery: _searchQueryFromExternalScreen,
          onOpenPostId: (id) => _openPostFromUpload(id, null),
          onOpenUserName: _openUserProfile,
          onOpenWiki: _openWikiByTitle,
        ),
      );
    } on ApiException catch (error) {
      if (mounted) _showSnackBar(error.message);
    } catch (_) {
      if (mounted) _showSnackBar('Could not load post set #$setId.');
    }
  }

  Future<void> _openForumTopicById(int topicId) async {
    if (!mounted) return;
    final account = widget.accountRepository.activeAccount;
    if (account == null) {
      _showSnackBar('No active account available.');
      return;
    }
    try {
      final data = await widget.apiClient.getEndpointJson(
        account: account,
        path: '/forum_topics/$topicId.json',
      );
      if (!mounted) return;
      final map = data is Map<String, dynamic>
          ? data
          : (data is Map ? Map<String, dynamic>.from(data) : null);
      if (map == null) {
        _showSnackBar('Could not load forum topic #$topicId.');
        return;
      }
      final topic = ForumTopic.fromJson(map);
      _pushWithDrawer(
        activeSectionId: AppSectionId.forums,
        builder: (_) => ForumTopicDetailScreen(
          topic: topic,
          accountRepository: widget.accountRepository,
          apiClient: widget.apiClient,
          onSearchTagQuery: _searchQueryFromExternalScreen,
        ),
      );
    } on ApiException catch (error) {
      if (mounted) _showSnackBar(error.message);
    } catch (_) {
      if (mounted) _showSnackBar('Could not load forum topic #$topicId.');
    }
  }

  Future<void> _openForumPostById(int forumPostId) async {
    if (!mounted) return;
    final account = widget.accountRepository.activeAccount;
    if (account == null) {
      _showSnackBar('No active account available.');
      return;
    }
    try {
      final data = await widget.apiClient.getEndpointJson(
        account: account,
        path: '/forum_posts/$forumPostId.json',
      );
      if (!mounted) return;
      final map = data is Map ? Map<String, dynamic>.from(data) : null;
      final rawTopicId = map?['topic_id'];
      final topicId = rawTopicId is int
          ? rawTopicId
          : (rawTopicId is num
                ? rawTopicId.toInt()
                : int.tryParse('$rawTopicId'));
      if (topicId != null && topicId > 0) {
        await _openForumTopicById(topicId);
        return;
      }
      _showSnackBar('Could not load forum post #$forumPostId.');
    } on ApiException catch (error) {
      if (mounted) _showSnackBar(error.message);
    } catch (_) {
      if (mounted) _showSnackBar('Could not load forum post #$forumPostId.');
    }
  }

  Future<void> _openCommentById(int commentId) async {
    if (!mounted) return;
    final account = widget.accountRepository.activeAccount;
    if (account == null) {
      _showSnackBar('No active account available.');
      return;
    }
    try {
      final comment = await PostCommentsApi(widget.apiClient)
          .fetchCommentById(account: account, commentId: commentId);
      if (!mounted) return;
      if (comment.postId > 0) {
        await _openPostFromUpload(comment.postId, null);
        return;
      }
      _openAppSection(AppSectionRegistry.byId(AppSectionId.comments));
    } on ApiException catch (error) {
      if (mounted) _showSnackBar(error.message);
    } catch (_) {
      if (mounted) _showSnackBar('Could not load comment #$commentId.');
    }
  }

  Future<void> _openBlipById(int blipId) async {
    if (!mounted) return;
    final account = widget.accountRepository.activeAccount;
    if (account == null) {
      _showSnackBar('No active account available.');
      return;
    }
    try {
      final blip = await CommunityInteractionsApi(widget.apiClient)
          .fetchBlipById(account: account, blipId: blipId);
      if (!mounted) return;
      await showBlipThreadSheet(
        context: context,
        account: account,
        apiClient: widget.apiClient,
        blip: blip,
        onSearchTagQuery: _searchQueryFromExternalScreen,
      );
      _dismissSearchFocusOnReturn();
    } on ApiException catch (error) {
      if (mounted) _showSnackBar(error.message);
    } catch (_) {
      if (mounted) _showSnackBar('Could not load blip #$blipId.');
    }
  }

  Future<void> _openDMailById(int dmailId) async {
    if (!mounted) return;
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) {
      _showSignInRequiredSnackBar('Sign in to view DMails.');
      return;
    }
    try {
      final data = await widget.apiClient.getEndpointJson(
        account: account,
        path: '/dmails/$dmailId.json',
      );
      if (!mounted) return;
      final map = data is Map<String, dynamic>
          ? data
          : (data is Map ? Map<String, dynamic>.from(data) : null);
      if (map == null) {
        _showSnackBar('Could not load DMail #$dmailId.');
        return;
      }
      final dmail = DMailItem.fromJson(map);
      _pushWithDrawer(
        activeSectionId: AppSectionId.dmails,
        builder: (_) => DMailDetailScreen(
          dmail: dmail,
          accountRepository: widget.accountRepository,
          apiClient: widget.apiClient,
          onSearchTagQuery: _searchQueryFromExternalScreen,
          onOpenPostId: (id) => _openPostFromUpload(id, null),
          onOpenUserName: _openUserProfile,
        ),
      );
    } on ApiException catch (error) {
      if (mounted) _showSnackBar(error.message);
    } catch (_) {
      if (mounted) _showSnackBar('Could not load DMail #$dmailId.');
    }
  }

  Future<void> _openArtistTarget({int? id, String? name}) async {
    if (!mounted) return;
    final account = widget.accountRepository.activeAccount;
    if (account == null) {
      _showSnackBar('No active account available.');
      return;
    }
    final target = id ?? name?.trim();
    if (target == null || (target is String && target.isEmpty)) {
      _openAppSection(AppSectionRegistry.byId(AppSectionId.artists));
      return;
    }
    final permissions =
        widget.permissionsController?.permissions ??
        const UserPermissions.anonymous();
    await showArtistProfileSheet(
      context: context,
      apiClient: widget.apiClient,
      account: account,
      idOrName: target,
      isStaff: permissions.isStaff,
      isAdmin: permissions.isAdmin,
      onSearchPosts: _searchQueryFromExternalScreen,
      onOpenWiki: _openWikiByTitle,
      onOpenPostId: (postId) => _openPostFromUpload(postId, null),
      onOpenUserProfile: (userId) => _openUserProfile('$userId'),
      onOpenUserName: _openUserProfile,
      onOpenExternalUrl: _openExternalUrl,
    );
    _dismissSearchFocusOnReturn();
  }

  Future<void> _openHelpPageByName(String name) async {
    if (!mounted) return;
    final clean = name.trim();
    if (clean.isEmpty) {
      _openAppSection(AppSectionRegistry.byId(AppSectionId.helpPages));
      return;
    }
    final account = widget.accountRepository.activeAccount;
    if (account == null) {
      _openAppSection(AppSectionRegistry.byId(AppSectionId.helpPages));
      return;
    }
    try {
      final helpPage = await WikiHelpArtistApi(widget.apiClient)
          .fetchHelpPage(account: account, idOrName: clean);
      if (!mounted) return;
      if (helpPage.wikiPage.trim().isNotEmpty) {
        _openWikiByTitle(helpPage.wikiPage);
        return;
      }
      _openAppSection(AppSectionRegistry.byId(AppSectionId.helpPages));
    } on ApiException catch (error) {
      if (mounted) _showSnackBar(error.message);
    } catch (_) {
      if (mounted) _showSnackBar('Could not load help page "$clean".');
    }
  }

  void _openPopularTarget(E621PopularTarget target) {
    final scale = switch (target.scale) {
      'week' => PopularScale.week,
      'month' => PopularScale.month,
      _ => PopularScale.day,
    };
    _pushWithDrawer(
      activeSectionId: AppSectionId.popularArchive,
      builder: (_) => PopularArchiveScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        settingsRepository: widget.settingsRepository,
        initialDate: target.date,
        initialScale: scale,
        onOpenPost: (post, allPosts) => _openPostListInViewer(post, allPosts),
      ),
    );
  }

  void _openIqdbTarget(E621IqdbTarget target) {
    _pushWithDrawer(
      activeSectionId: AppSectionId.reverseSearch,
      builder: (_) => ReverseImageSearchScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        storageService: _storageService,
        imageCache: widget.imageCacheService,
        initialPostId: target.postId,
        initialUrl: target.url,
        initialHash: target.hash,
        initialMd5: target.hash,
        onOpenPost: (post, allMatches) =>
            _openPostListInViewer(post, allMatches),
      ),
    );
  }

  Future<void> _openParsedE621Url(E621UrlTarget target) async {
    if (!mounted) return;
    switch (target) {
      case E621PostTarget(:final postId):
        await _openPostFromUpload(postId, null);
      case E621PostSearchTarget(:final tags):
        final clean = tags.trim();
        Navigator.of(context).popUntil((route) => route.isFirst);
        if (!mounted) return;
        _clearSelection();
        _searchTextController.value = TextEditingValue(
          text: clean,
          selection: TextSelection.collapsed(offset: clean.length),
        );
        if (_scrollController.hasClients) {
          _scrollController.jumpTo(0);
        }
        await _controller.searchTagFromViewer(clean);
      case E621PopularTarget():
        _openPopularTarget(target);
      case E621PoolTarget(:final poolId):
        await _openPoolById(poolId);
      case E621PostSetTarget(:final setId):
        await _openSetById(setId);
      case E621UserTarget(:final idOrName):
        if (idOrName == 'me') {
          final active = widget.accountRepository.activeAccount;
          if (active == null || active.isAnonymous) {
            _showSignInRequiredSnackBar('Sign in to view your profile.');
            return;
          }
          _openUserProfile(active.username ?? 'me');
        } else {
          _openUserProfile(idOrName);
        }
      case E621ArtistTarget(:final id, :final name):
        await _openArtistTarget(id: id, name: name);
      case E621WikiTarget(:final id, :final title):
        if (id != null) {
          await _openWikiById(id);
        } else if (title != null) {
          _openWikiByTitle(title);
        }
      case E621ForumTopicTarget(:final topicId):
        await _openForumTopicById(topicId);
      case E621ForumPostTarget(:final postId):
        await _openForumPostById(postId);
      case E621CommentTarget(:final commentId):
        await _openCommentById(commentId);
      case E621BlipTarget(:final blipId):
        await _openBlipById(blipId);
      case E621DMailTarget(:final dmailId):
        await _openDMailById(dmailId);
      case E621HelpPageTarget(:final name):
        await _openHelpPageByName(name);
      case E621IqdbTarget():
        _openIqdbTarget(target);
      case E621SectionTarget(:final sectionId):
        _openAppSection(AppSectionRegistry.byId(sectionId));
    }
  }

  Future<bool> _openExternalUrl(Uri uri) async {
    final target = E621UrlRouter.parseUri(uri);
    if (target == null) return false;
    await _openParsedE621Url(target);
    return true;
  }

  void _openAppSection(
    AppSectionInfo section, {
    bool scrollToTopIfSame = false,
    bool replaceExistingStandalone = false,
  }) {
    final feed = _feedSectionFor(section.id);
    if (feed != null) {
      _switchSection(feed, scrollToTopIfSame: scrollToTopIfSame);
      return;
    }
    if (section.id == AppSectionId.pools) {
      _openPoolsScreen(replaceExistingStandalone: replaceExistingStandalone);
      return;
    }
    if (section.id == AppSectionId.forums) {
      _openForumsScreen(replaceExistingStandalone: replaceExistingStandalone);
      return;
    }
    if (section.id == AppSectionId.uploadPost) {
      _openUploadPostScreen(
        replaceExistingStandalone: replaceExistingStandalone,
      );
      return;
    }
    if (section.id == AppSectionId.settings) {
      _openSettingsSheet();
      return;
    }
    if (section.id == AppSectionId.siteSettings) {
      _openSiteSettingsScreen(
        replaceExistingStandalone: replaceExistingStandalone,
      );
      return;
    }
    if (section.id == AppSectionId.support) {
      _openSupportScreen(replaceExistingStandalone: replaceExistingStandalone);
      return;
    }

    final permissions =
        widget.permissionsController?.permissions ??
        const UserPermissions.anonymous();
    final activeAccount = widget.accountRepository.activeAccount;

    Widget? listingScreen(BuildContext routeContext) => switch (section.id) {
      AppSectionId.popularArchive => PopularArchiveScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        settingsRepository: widget.settingsRepository,
        onOpenPost: (post, allPosts) => _openPostListInViewer(post, allPosts),
      ),
      AppSectionId.searchTrends => SearchTrendsScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        onSearchTag: _searchQueryFromExternalScreen,
        onFollowTag: widget.followedTagsRepository != null
            ? (tag) async {
                final repo = widget.followedTagsRepository!;
                if (repo.isFollowing(tag)) {
                  await repo.unfollowTag(tag);
                  if (mounted) {
                    _showSnackBar('Unfollowed $tag');
                  }
                  return;
                }
                final feedback = await repo.followTag(tag);
                if (mounted) {
                  _showSnackBar(feedback.message);
                }
              }
            : null,
        onUnfollowTag: widget.followedTagsRepository != null
            ? (tag) async {
                await widget.followedTagsRepository!.unfollowTag(tag);
                if (mounted) {
                  _showSnackBar('Unfollowed $tag');
                }
              }
            : null,
        isTagFollowed: widget.followedTagsRepository != null
            ? (tag) => widget.followedTagsRepository!.isFollowing(tag)
            : null,
      ),
      AppSectionId.reverseSearch => ReverseImageSearchScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        storageService: _storageService,
        imageCache: widget.imageCacheService,
        onOpenPost: (post, allMatches) =>
            _openPostListInViewer(post, allMatches),
      ),
      AppSectionId.helpPages => HelpPagesScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        cacheService: widget.imageCacheService,
        onSearchTagQuery: _searchQueryFromExternalScreen,
        onOpenWiki: _openWikiByTitle,
        onOpenPostId: (id) => _openPostFromUpload(id, null),
        onOpenPoolId: _openPoolById,
        onOpenTopicId: _openForumTopicById,
      ),
      AppSectionId.myUploads => MyUploadsHistoryScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        onOpenPostId: (id) => _openPostFromUpload(id, null),
        onOpenAccountSwitcher: () => showAccountSwitcherSheet(
          context: routeContext,
          accountRepository: widget.accountRepository,
          apiClient: widget.apiClient,
        ),
      ),
      AppSectionId.siteStats => SiteStatsScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
      ),
      AppSectionId.dbExports => DbExportsBrowserScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        settingsRepository: widget.settingsRepository,
        storageService: _storageService,
      ),
      AppSectionId.staffWorkbench => StaffWorkbenchHubScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        permissionsController: widget.permissionsController,
        permissions: permissions,
        storageService: _storageService,
        imageCacheService: widget.imageCacheService,
        settingsRepository: widget.settingsRepository,
        onOpenAccountSwitcher: () => showAccountSwitcherSheet(
          context: routeContext,
          accountRepository: widget.accountRepository,
          apiClient: widget.apiClient,
        ),
        onOpenPostId: (id) => _openPostFromUpload(id, null),
        onOpenUser: _openUserProfile,
        onOpenTagSearch: _searchQueryFromExternalScreen,
        onOpenWiki: _openWikiByTitle,
        onOpenUrl: _openExternalUrl,
      ),
      AppSectionId.replacementsQueue => PostReplacementsQueueScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        permissions: permissions,
        permissionsController: widget.permissionsController,
        imageCacheService: widget.imageCacheService,
        onOpenAccountSwitcher: () => showAccountSwitcherSheet(
          context: routeContext,
          accountRepository: widget.accountRepository,
          apiClient: widget.apiClient,
        ),
        onOpenPostId: (id) => _openPostFromUpload(id, null),
        onOpenUserName: _openUserProfile,
        onOpenUrl: _openExternalUrl,
      ),
      AppSectionId.appealsDesk => AppealsModerationScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        permissions: permissions,
        permissionsController: widget.permissionsController,
        onOpenAccountSwitcher: () => showAccountSwitcherSheet(
          context: routeContext,
          accountRepository: widget.accountRepository,
          apiClient: widget.apiClient,
        ),
        onOpenPostId: (id) => _openPostFromUpload(id, null),
        onOpenUserName: _openUserProfile,
        onOpenTagSearch: _searchQueryFromExternalScreen,
        onOpenWiki: _openWikiByTitle,
        onOpenUrl: _openExternalUrl,
      ),
      AppSectionId.postVersions =>
        activeAccount == null
            ? null
            : PostVersionsScreen(
                apiClient: widget.apiClient,
                account: activeAccount,
                isAdmin: permissions.isAdmin,
                onTapTag: _searchQueryFromExternalScreen,
                onOpenPostId: (id) => _openPostFromUpload(id, null),
                onOpenUser: _openUserProfile,
              ),
      AppSectionId.tickets => TicketsScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        isStaff: permissions.isStaff,
        onOpenAccountSwitcher: () => showAccountSwitcherSheet(
          context: routeContext,
          accountRepository: widget.accountRepository,
          apiClient: widget.apiClient,
        ),
        onOpenPostId: (id) => _openPostFromUpload(id, null),
        onOpenPoolId: _openPoolById,
        onOpenTopicId: _openForumTopicById,
        onOpenSetId: _openSetById,
        onOpenUserName: _openUserProfile,
        onOpenTagSearch: _searchQueryFromExternalScreen,
        onOpenWiki: _openWikiByTitle,
        onOpenUrl: _openExternalUrl,
      ),
      AppSectionId.avoidPostings => AvoidPostingsScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        onOpenTagSearch: _searchQueryFromExternalScreen,
        onOpenPostId: (id) => _openPostFromUpload(id, null),
        onOpenWiki: _openWikiByTitle,
        onOpenUserName: _openUserProfile,
        onOpenUrl: _openExternalUrl,
      ),
      AppSectionId.modActions => ModActionsScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        onOpenPostId: (id) => _openPostFromUpload(id, null),
        onOpenUserName: _openUserProfile,
        onOpenTagSearch: _searchQueryFromExternalScreen,
        onOpenWiki: _openWikiByTitle,
        onOpenPoolId: _openPoolById,
        onOpenForumTopicId: _openForumTopicById,
        onOpenSetId: _openSetById,
        onOpenArtistName: _searchQueryFromExternalScreen,
      ),
      AppSectionId.takedowns => TakedownsScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        onOpenPostId: (id) => _openPostFromUpload(id, null),
        onOpenTagSearch: _searchQueryFromExternalScreen,
        onOpenUserName: _openUserProfile,
        onOpenWiki: _openWikiByTitle,
        onOpenUrl: _openExternalUrl,
      ),
      AppSectionId.uploadWhitelists => UploadWhitelistsBrowserScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
      ),
      AppSectionId.newsUpdates => NewsUpdatesScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        onOpenTagSearch: _searchQueryFromExternalScreen,
        onOpenPostId: (id) => _openPostFromUpload(id, null),
        onOpenWiki: _openWikiByTitle,
        onOpenPoolId: _openPoolById,
        onOpenTopicId: _openForumTopicById,
        onOpenUserName: _openUserProfile,
        onOpenUrl: _openExternalUrl,
      ),
      AppSectionId.mascots => MascotsScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        imageCacheService: widget.imageCacheService,
        onOpenUrl: _openExternalUrl,
        onOpenTagSearch: _searchQueryFromExternalScreen,
      ),
      AppSectionId.tagProposals => TagProposalsScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        permissions: permissions,
        onSearchTagQuery: _searchQueryFromExternalScreen,
        onOpenPostId: (id) => _openPostFromUpload(id, null),
        onOpenWiki: _openWikiByTitle,
        onOpenAccountSwitcher: () => showAccountSwitcherSheet(
          context: routeContext,
          accountRepository: widget.accountRepository,
          apiClient: widget.apiClient,
        ),
      ),
      AppSectionId.savedSearches => SavedSearchesScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        onSearchTagQuery: _searchQueryFromExternalScreen,
        onOpenFollowedTags: () {
          unawaited(_switchSection(SearchSection.followedTags));
          unawaited(_openFollowedTagsSettings());
        },
        onOpenAccountSwitcher: () => showAccountSwitcherSheet(
          context: routeContext,
          accountRepository: widget.accountRepository,
          apiClient: widget.apiClient,
        ),
      ),
      AppSectionId.postEvents => PostEventsScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        onSearchTagQuery: _searchQueryFromExternalScreen,
        onOpenPostId: (id) => _openPostFromUpload(id, null),
        onOpenUserName: _openUserProfile,
      ),
      AppSectionId.artists => ArtistsScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        permissions: permissions,
        onSearchTagQuery: _searchQueryFromExternalScreen,
        onOpenPostId: (id) => _openPostFromUpload(id, null),
        onOpenUserName: _openUserProfile,
        onOpenWiki: _openWikiByTitle,
      ),
      AppSectionId.tags => TagsScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        onSearchTagQuery: _searchQueryFromExternalScreen,
        onOpenPostId: (id) => _openPostFromUpload(id, null),
        onOpenUserName: _openUserProfile,
        onOpenWiki: _openWikiByTitle,
      ),
      AppSectionId.notes => NotesScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        onSearchTagQuery: _searchQueryFromExternalScreen,
        onOpenPostId: (id) => _openPostFromUpload(id, null),
        onOpenUserName: _openUserProfile,
      ),
      AppSectionId.sets => SetsScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        onSearchTagQuery: _searchQueryFromExternalScreen,
        onOpenPostId: (id) => _openPostFromUpload(id, null),
        onOpenUserName: _openUserProfile,
        onOpenWiki: _openWikiByTitle,
      ),
      AppSectionId.comments => CommentsScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        onSearchTagQuery: _searchQueryFromExternalScreen,
        onOpenPostId: (id) => _openPostFromUpload(id, null),
        onOpenUserName: _openUserProfile,
      ),
      AppSectionId.blips => BlipsScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        onSearchTagQuery: _searchQueryFromExternalScreen,
        onOpenPostId: (id) => _openPostFromUpload(id, null),
        onOpenUserName: _openUserProfile,
      ),
      AppSectionId.users => UsersScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        permissions: permissions,
        onSearchTagQuery: _searchQueryFromExternalScreen,
      ),
      AppSectionId.bans => BansScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        onSearchTagQuery: _searchQueryFromExternalScreen,
        onOpenPostId: (id) => _openPostFromUpload(id, null),
        onOpenUserName: _openUserProfile,
      ),
      AppSectionId.wiki => WikiScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        permissions: permissions,
        onSearchTagQuery: _searchQueryFromExternalScreen,
        onOpenPostId: (id) => _openPostFromUpload(id, null),
        onOpenUserName: _openUserProfile,
        onOpenWiki: _openWikiByTitle,
      ),
      AppSectionId.dmails => DMailsScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        onSearchTagQuery: _searchQueryFromExternalScreen,
        onOpenPostId: (id) => _openPostFromUpload(id, null),
        onOpenUserName: _openUserProfile,
        onOpenAccountSwitcher: () => showAccountSwitcherSheet(
          context: routeContext,
          accountRepository: widget.accountRepository,
          apiClient: widget.apiClient,
        ),
      ),
      _ => null,
    };

    _pushWithDrawer(
      activeSectionId: section.id,
      replaceExistingStandalone: replaceExistingStandalone,
      builder: (routeContext) =>
          listingScreen(routeContext) ??
          SectionPlaceholderScreen(
            section: section,
            isAnonymous:
                widget.accountRepository.activeAccount?.isAnonymous != false,
            accountRepository: widget.accountRepository,
            onOpenAccountSwitcher: () {
              showAccountSwitcherSheet(
                context: routeContext,
                accountRepository: widget.accountRepository,
                apiClient: widget.apiClient,
              );
            },
          ),
    );
  }

  Widget _buildDrawerTile(
    AppSectionInfo section,
    ThemeData theme,
    ColorScheme colors, {
    BuildContext? hostContext,
    AppSectionId? activeStandaloneSection,
  }) {
    final key = section.id == AppSectionId.uploadPost
        ? const ValueKey('drawer_upload_post_tile')
        : ValueKey('drawer_section_${section.storageKey}');
    final isActive =
        activeStandaloneSection != null &&
        section.id == activeStandaloneSection;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: ListTile(
        key: key,
        autofocus: isActive,
        minTileHeight: 56,
        shape: const StadiumBorder(),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        horizontalTitleGap: 12,
        selected: isActive,
        selectedTileColor: colors.secondaryContainer,
        selectedColor: colors.onSecondaryContainer,
        iconColor: colors.onSurface,
        textColor: colors.onSurface,
        titleTextStyle: theme.textTheme.bodyLarge?.copyWith(
          color: isActive ? colors.onSecondaryContainer : colors.onSurface,
          fontWeight: isActive ? FontWeight.w600 : FontWeight.w400,
        ),
        leading: Icon(isActive ? section.selectedIcon : section.icon, size: 24),
        title: Text(
          section.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        onTap: () {
          _dismissSearchFocus();
          final navContext = hostContext ?? context;
          Navigator.of(navContext).pop();
          if (hostContext != null) {
            if (isActive) {
              AppScrollToTopScope.scrollToTop(hostContext);
              return;
            }
            if (section.id == AppSectionId.settings) {
              _openSettingsSheet();
              return;
            }
            final feed = _feedSectionFor(section.id);
            if (feed != null) {
              unawaited(_switchSection(feed, scrollToTopIfSame: false));
              Navigator.of(context).popUntil((route) => route.isFirst);
              return;
            }
            _openAppSection(section, replaceExistingStandalone: true);
            return;
          }
          _openAppSection(section);
        },
      ),
    );
  }

  Widget _buildNavigationDrawer(
    ThemeData theme,
    ColorScheme colors, {
    BuildContext? hostContext,
    AppSectionId? activeStandaloneSection,
    FocusScopeNode? drawerFocusScopeNode,
  }) {
    final listenables = <Listenable>[
      _controller,
      widget.accountRepository,
      widget.settingsRepository,
      if (widget.permissionsController != null) widget.permissionsController!,
    ];

    return ListenableBuilder(
      listenable: Listenable.merge(listenables),
      builder: (context, _) {
        final account = widget.accountRepository.activeAccount;
        final settings = widget.settingsRepository.settings;
        final safePadding = MediaQuery.paddingOf(context);
        final drawerEdgeInset = settings.leftHandedMode
            ? safePadding.right
            : safePadding.left;
        final maxDestinationLabelWidth = math.max(
          96.0,
          math.min(304.0, MediaQuery.sizeOf(context).width) -
              drawerEdgeInset -
              24.0 -
              52.0,
        );
        Widget buildDestinationLabel(String title) => ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxDestinationLabelWidth),
          child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        );
        final permissions =
            widget.permissionsController?.permissions ??
            const UserPermissions.anonymous();
        final showStaffSection = permissions.canModerateQueue;

        final useCustomOrder = settings.drawerSectionOrder.isNotEmpty;

        bool isEligible(AppSectionInfo s) =>
            AppSectionRegistry.isSectionAvailable(
              s,
              canModerateQueue: showStaffSection,
            );

        final eligibleSections = AppSectionRegistry.all
            .where(isEligible)
            .toList(growable: false);
        final customOrderedVisible = useCustomOrder
            ? settings
                  .orderDrawerSections(eligibleSections)
                  .where(settings.isSectionVisibleInDrawer)
                  .toList(growable: false)
            : const <AppSectionInfo>[];

        final visibleFeeds = AppSectionRegistry.byGroup(AppSectionGroup.feeds)
            .where(isEligible)
            .where(settings.isSectionVisibleInDrawer)
            .toList(growable: false);
        final visibleFeedDestinations = visibleFeeds
            .where((s) => _feedSectionFor(s.id) != null)
            .toList(growable: false);

        final visibleListings =
            AppSectionRegistry.byGroup(AppSectionGroup.listings)
                .where(isEligible)
                .where(settings.isSectionVisibleInDrawer)
                .toList(growable: false);

        final visibleTools = AppSectionRegistry.byGroup(AppSectionGroup.tools)
            .where(isEligible)
            .where(settings.isSectionVisibleInDrawer)
            .toList(growable: false);

        final visibleStaff = showStaffSection
            ? AppSectionRegistry.byGroup(AppSectionGroup.staff)
                  .where(isEligible)
                  .where(settings.isSectionVisibleInDrawer)
                  .toList(growable: false)
            : const <AppSectionInfo>[];

        final visibleStaffDestinations = visibleStaff
            .where((s) => _feedSectionFor(s.id) != null)
            .toList(growable: false);
        final visibleStandaloneStaff = visibleStaff
            .where((s) => _feedSectionFor(s.id) == null)
            .toList(growable: false);

        final destinations = useCustomOrder
            ? <SearchSection>[
                for (final s in customOrderedVisible)
                  if (_feedSectionFor(s.id) != null) _feedSectionFor(s.id)!,
              ]
            : <SearchSection>[
                for (final s in visibleFeedDestinations) _feedSectionFor(s.id)!,
                for (final s in visibleStaffDestinations)
                  _feedSectionFor(s.id)!,
              ];
        final rawSelectedIndex = activeStandaloneSection != null
            ? -1
            : destinations.indexOf(_controller.section);
        final selectedIndex = rawSelectedIndex >= 0 ? rawSelectedIndex : null;

        // Compute the 0-based focusable item offset inside the drawer's
        // FocusScope (index 0 is the account switcher card) so opening the
        // drawer via keyboard immediately focuses the active section.
        final orderedDrawerSections = useCustomOrder
            ? customOrderedVisible
            : <AppSectionInfo>[
                ...visibleFeeds,
                ...visibleListings,
                ...visibleTools,
                ...visibleStaffDestinations,
                ...visibleStandaloneStaff,
              ];
        int? activeDrawerFocusOffset;
        for (var i = 0; i < orderedDrawerSections.length; i++) {
          final section = orderedDrawerSections[i];
          final matchesStandalone =
              activeStandaloneSection != null &&
              section.id == activeStandaloneSection;
          final matchesFeed =
              activeStandaloneSection == null &&
              _feedSectionFor(section.id) == _controller.section;
          if (matchesStandalone || matchesFeed) {
            activeDrawerFocusOffset = i + 1; // +1 for drawer_account_tile
            break;
          }
        }

        final isSignedIn = account?.isAnonymous == false;
        final statusLabel = permissions.canModerateQueue
            ? permissions.levelString
            : (isSignedIn ? 'Signed in' : 'Anonymous');
        final hostLabel = account == null
            ? null
            : (Uri.tryParse(account.host)?.host ?? account.host).replaceFirst(
                RegExp(r'^www\.'),
                '',
              );
        final showSupporterHeart =
            settings.isSupporter && isMonetizationEnabledForPlatform();
        final accountCardColor = Color.alphaBlend(
          colors.primaryContainer.withValues(alpha: 0.28),
          colors.surfaceContainerHigh,
        );
        final sectionDivider = Divider(
          height: 16,
          indent: 20,
          endIndent: 20,
          color: colors.outlineVariant.withValues(alpha: 0.45),
        );

        Widget drawer = NavigationDrawer(
          selectedIndex: selectedIndex,
          onDestinationSelected: (index) {
            _dismissSearchFocus();
            final navContext = hostContext ?? context;
            Navigator.of(navContext).pop();
            if (index >= 0 && index < destinations.length) {
              unawaited(
                _switchSection(
                  destinations[index],
                  scrollToTopIfSame: hostContext == null,
                ),
              );
            }
            if (hostContext != null) {
              Navigator.of(this.context).popUntil((route) => route.isFirst);
            }
          },
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
              child: Material(
                color: accountCardColor,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                  side: isAmoledDarkTheme(context)
                      ? amoledHairlineBorderSide(context)
                      : BorderSide(
                          color: colors.outlineVariant.withValues(alpha: 0.45),
                        ),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: const ValueKey('drawer_account_tile'),
                  onTap: () {
                    _dismissSearchFocus();
                    final navContext = hostContext ?? context;
                    Navigator.of(navContext).pop();
                    showAccountSwitcherSheet(
                      context: navContext,
                      accountRepository: widget.accountRepository,
                      apiClient: widget.apiClient,
                    );
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        Container(
                          padding: isSignedIn
                              ? const EdgeInsets.all(2)
                              : EdgeInsets.zero,
                          decoration: isSignedIn
                              ? BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: colors.primary,
                                    width: 2,
                                  ),
                                )
                              : null,
                          child: CircleAvatar(
                            radius: 20,
                            backgroundColor: colors.primaryContainer,
                            child:
                                (isSignedIn &&
                                    account?.avatarUrl != null &&
                                    account!.avatarUrl!.isNotEmpty)
                                ? ClipOval(
                                    child: SizedBox.square(
                                      dimension: 40,
                                      child: CachedPostImage(
                                        key: const ValueKey(
                                          'drawer_account_avatar_image',
                                        ),
                                        url: account.avatarUrl!,
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, _, _) => Icon(
                                          Icons.person_rounded,
                                          color: colors.onPrimaryContainer,
                                        ),
                                      ),
                                    ),
                                  )
                                : Icon(
                                    isSignedIn
                                        ? Icons.person_rounded
                                        : Icons.visibility_outlined,
                                    color: colors.onPrimaryContainer,
                                  ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      account == null
                                          ? 'No account'
                                          : (account.isAnonymous
                                                ? 'Anonymous'
                                                : account.username!),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.titleMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                  ),
                                  if (showSupporterHeart) ...[
                                    const SizedBox(width: 4),
                                    Icon(
                                      Icons.favorite_rounded,
                                      size: 16,
                                      color: colors.primary,
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 4),
                              Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                children: [
                                  AppStatusPill(
                                    label: statusLabel,
                                    tone: isSignedIn
                                        ? AppStatusTone.primary
                                        : AppStatusTone.neutral,
                                  ),
                                  if (hostLabel != null && hostLabel.isNotEmpty)
                                    AppStatusPill(
                                      label: hostLabel,
                                      tone: AppStatusTone.neutral,
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: colors.secondaryContainer,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.swap_horiz_rounded,
                            size: 20,
                            color: colors.onSecondaryContainer,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (useCustomOrder) ...[
              if (customOrderedVisible.isNotEmpty) ...[
                sectionDivider,
                for (final section in customOrderedVisible)
                  if (_feedSectionFor(section.id) != null)
                    NavigationDrawerDestination(
                      icon: Icon(section.icon),
                      selectedIcon: Icon(section.selectedIcon),
                      label: buildDestinationLabel(section.title),
                    )
                  else
                    _buildDrawerTile(
                      section,
                      theme,
                      colors,
                      hostContext: hostContext,
                      activeStandaloneSection: activeStandaloneSection,
                    ),
              ],
            ] else ...[
              if (visibleFeeds.isNotEmpty) ...[
                sectionDivider,
                AppSectionHeader(
                  title: 'Browse',
                  variant: AppSectionHeaderVariant.groupLabel,
                  accentColor: colors.onSurfaceVariant,
                  padding: const EdgeInsets.fromLTRB(28, 12, 16, 4),
                ),
                for (final section in visibleFeeds)
                  if (_feedSectionFor(section.id) != null)
                    NavigationDrawerDestination(
                      icon: Icon(section.icon),
                      selectedIcon: Icon(section.selectedIcon),
                      label: buildDestinationLabel(section.title),
                    )
                  else
                    _buildDrawerTile(
                      section,
                      theme,
                      colors,
                      hostContext: hostContext,
                      activeStandaloneSection: activeStandaloneSection,
                    ),
              ],
              if (visibleListings.isNotEmpty) ...[
                sectionDivider,
                AppSectionHeader(
                  title: 'Listings',
                  variant: AppSectionHeaderVariant.groupLabel,
                  accentColor: colors.onSurfaceVariant,
                  padding: const EdgeInsets.fromLTRB(28, 12, 16, 4),
                ),
                for (final section in visibleListings)
                  _buildDrawerTile(
                    section,
                    theme,
                    colors,
                    hostContext: hostContext,
                    activeStandaloneSection: activeStandaloneSection,
                  ),
              ],
              if (visibleTools.isNotEmpty) ...[
                sectionDivider,
                AppSectionHeader(
                  title: 'Tools',
                  variant: AppSectionHeaderVariant.groupLabel,
                  accentColor: colors.onSurfaceVariant,
                  padding: const EdgeInsets.fromLTRB(28, 12, 16, 4),
                ),
                for (final section in visibleTools)
                  _buildDrawerTile(
                    section,
                    theme,
                    colors,
                    hostContext: hostContext,
                    activeStandaloneSection: activeStandaloneSection,
                  ),
              ],
              if (visibleStaff.isNotEmpty) ...[
                sectionDivider,
                AppSectionHeader(
                  title: 'Staff',
                  variant: AppSectionHeaderVariant.groupLabel,
                  accentColor: colors.primary,
                  padding: const EdgeInsets.fromLTRB(28, 12, 16, 4),
                ),
                for (final section in visibleStaffDestinations)
                  NavigationDrawerDestination(
                    icon: Icon(section.icon),
                    selectedIcon: Icon(section.selectedIcon),
                    label: buildDestinationLabel(section.title),
                  ),
                for (final section in visibleStandaloneStaff)
                  _buildDrawerTile(
                    section,
                    theme,
                    colors,
                    hostContext: hostContext,
                    activeStandaloneSection: activeStandaloneSection,
                  ),
              ],
            ],
          ],
        );
        if (theme.navigationDrawerTheme.labelTextStyle == null ||
            theme.navigationDrawerTheme.tileHeight != 56) {
          drawer = NavigationDrawerTheme(
            data: theme.navigationDrawerTheme.copyWith(
              tileHeight: 56,
              indicatorShape: const StadiumBorder(),
              labelTextStyle: WidgetStateProperty.resolveWith((states) {
                final selected = states.contains(WidgetState.selected);
                return theme.textTheme.bodyLarge?.copyWith(
                  color: selected
                      ? colors.onSecondaryContainer
                      : colors.onSurface,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                );
              }),
            ),
            child: drawer,
          );
        }
        drawer = PrimaryScrollController(
          controller: _drawerScrollController,
          automaticallyInheritForPlatforms: TargetPlatform.values.toSet(),
          scrollDirection: Axis.vertical,
          child: drawer,
        );
        final effectiveDrawerFocusScope =
            drawerFocusScopeNode ?? _rootDrawerFocusScopeNode;
        drawer = FocusScope(
          node: effectiveDrawerFocusScope,
          autofocus: true,
          child: FocusTraversalGroup(
            policy: ReadingOrderTraversalPolicy(),
            child: Shortcuts(
              shortcuts: const <ShortcutActivator, Intent>{
                SingleActivator(LogicalKeyboardKey.arrowDown):
                    NextFocusIntent(),
                SingleActivator(LogicalKeyboardKey.arrowUp):
                    PreviousFocusIntent(),
              },
              child: drawer,
            ),
          ),
        );
        if (hostContext == null) {
          drawer = _DrawerFocusGuard(
            onMounted: _onRootDrawerMounted,
            onDisposed: _onRootDrawerDisposed,
            focusScopeNode: effectiveDrawerFocusScope,
            activeItemIndex: activeDrawerFocusOffset,
            child: drawer,
          );
        } else {
          drawer = _DrawerActiveItemFocusRequest(
            focusScopeNode: effectiveDrawerFocusScope,
            activeItemIndex: activeDrawerFocusOffset,
            child: drawer,
          );
        }
        return drawer;
      },
    );
  }
}

/// Page route for standalone hamburger-menu sections.
///
/// On wide / desktop viewports (`>= 840 dp`), delegates visual transitions to
/// [_DrawerSwipeHost] so the permanent [DesktopNavigationRail] stays completely
/// stationary while only the content pane softly crossfades — preventing the
/// full-window zoom / reopen-like effect of `MaterialPageRoute`.
///
/// On narrow phone viewports, falls back to the platform's standard
/// `PageTransitionsTheme`.
class _SectionHostPageRoute<T> extends PageRoute<T> {
  _SectionHostPageRoute({required this.builder});

  final Widget Function(BuildContext context, Animation<double> animation)
  builder;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 160);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 160);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return Semantics(
      scopesRoute: true,
      explicitChildNodes: true,
      child: builder(context, animation),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (shouldShowDesktopNavigationRail(context)) {
      return child;
    }
    return Theme.of(context).pageTransitionsTheme.buildTransitions<T>(
      this,
      context,
      animation,
      secondaryAnimation,
      child,
    );
  }
}

/// Wraps every standalone hamburger-menu screen with:
/// - Permanent collapsible [DesktopNavigationRail] on big screens (`>= 840 dp`),
///   or modal slide-out `NavigationDrawer` (with edge swipe) on phones.
/// - [AppHorizontalSwipeScope] + [AppHorizontalSwipeDetector] so deliberate
///   content-area horizontal swipes switch tabs, filter chips, or pages.
class _DrawerSwipeHost extends StatefulWidget {
  const _DrawerSwipeHost({
    required this.settingsRepository,
    required this.drawerBuilder,
    required this.child,
    this.railBuilder,
    this.contentTransition,
    this.isNestedDetail = false,
    this.enableHardwareKeyboardDetection = false,
    this.onHardwareKeyboardDetected,
    this.onOpenCommandPalette,
    this.onOpenShortcutsGuide,
    this.onJumpToSection,
    this.onStepSection,
    this.onOpenSettings,
  });

  final SettingsRepository settingsRepository;
  final Widget Function(
    BuildContext drawerHostContext,
    FocusScopeNode focusScopeNode,
  )
  drawerBuilder;
  final Widget Function(BuildContext railHostContext, {bool isNested})?
  railBuilder;
  final Animation<double>? contentTransition;
  final bool isNestedDetail;
  final Widget child;
  final bool enableHardwareKeyboardDetection;
  final ValueChanged<BuildContext>? onHardwareKeyboardDetected;
  final void Function(BuildContext hostContext, VoidCallback toggleDrawer)?
  onOpenCommandPalette;
  final ValueChanged<BuildContext>? onOpenShortcutsGuide;
  final void Function(BuildContext hostContext, AppSectionId sectionId)?
  onJumpToSection;
  final void Function(BuildContext hostContext, int delta)? onStepSection;
  final ValueChanged<BuildContext>? onOpenSettings;

  @override
  State<_DrawerSwipeHost> createState() => _DrawerSwipeHostState();
}

class _DrawerSwipeHostState extends State<_DrawerSwipeHost> {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final FocusScopeNode _drawerFocusScopeNode = FocusScopeNode(
    debugLabel: 'host_nav_drawer',
  );
  final ValueNotifier<bool> _drawerFocusSuppressed = ValueNotifier<bool>(false);
  final AppHorizontalSwipeController _swipeController =
      AppHorizontalSwipeController();
  final AppScrollToTopController _scrollToTopController =
      AppScrollToTopController();
  CurvedAnimation? _contentFadeAnimation;
  int _mountedDrawerCount = 0;
  bool _drawerTogglePendingThisTick = false;

  bool get _isHostDrawerOpen =>
      (_scaffoldKey.currentState?.isDrawerOpen ?? false) ||
      (_scaffoldKey.currentState?.isEndDrawerOpen ?? false);

  @override
  void initState() {
    super.initState();
    _syncContentFadeAnimation();
  }

  @override
  void didUpdateWidget(covariant _DrawerSwipeHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.contentTransition != widget.contentTransition) {
      _syncContentFadeAnimation();
    }
  }

  void _syncContentFadeAnimation() {
    _contentFadeAnimation?.dispose();
    final parent = widget.contentTransition;
    _contentFadeAnimation = parent == null
        ? null
        : CurvedAnimation(parent: parent, curve: Curves.easeOutCubic);
  }

  @override
  void dispose() {
    _contentFadeAnimation?.dispose();
    _drawerFocusScopeNode.dispose();
    _drawerFocusSuppressed.dispose();
    super.dispose();
  }

  void _onDrawerMounted() {
    _mountedDrawerCount++;
    FocusManager.instance.primaryFocus?.unfocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _mountedDrawerCount > 0) {
        _drawerFocusSuppressed.value = true;
      }
    });
  }

  void _onDrawerDisposed() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _mountedDrawerCount = math.max(0, _mountedDrawerCount - 1);
      if (mounted && _mountedDrawerCount == 0) {
        _drawerFocusSuppressed.value = false;
      }
    });
  }

  bool get _usesDesktopRail =>
      mounted &&
      widget.railBuilder != null &&
      shouldShowDesktopNavigationRail(context);

  void _toggleHostDesktopRail() {
    FocusManager.instance.primaryFocus?.unfocus();
    final nextExpanded =
        !widget.settingsRepository.settings.desktopRailExpanded;
    unawaited(widget.settingsRepository.setDesktopRailExpanded(nextExpanded));
  }

  void _openHostDrawer() {
    if (_drawerTogglePendingThisTick) return;
    _drawerTogglePendingThisTick = true;
    scheduleMicrotask(() => _drawerTogglePendingThisTick = false);
    if (_usesDesktopRail) {
      _toggleHostDesktopRail();
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    if (widget.settingsRepository.settings.leftHandedMode) {
      _scaffoldKey.currentState?.openEndDrawer();
    } else {
      _scaffoldKey.currentState?.openDrawer();
    }
  }

  void _closeHostDrawer() {
    final state = _scaffoldKey.currentState;
    if (state == null) return;
    if (state.isEndDrawerOpen) {
      state.closeEndDrawer();
    } else if (state.isDrawerOpen) {
      state.closeDrawer();
    }
  }

  void _toggleHostDrawer() {
    if (_drawerTogglePendingThisTick) return;
    if (_usesDesktopRail) {
      _drawerTogglePendingThisTick = true;
      scheduleMicrotask(() => _drawerTogglePendingThisTick = false);
      _toggleHostDesktopRail();
      return;
    }
    if (_isHostDrawerOpen) {
      _drawerTogglePendingThisTick = true;
      scheduleMicrotask(() => _drawerTogglePendingThisTick = false);
      _closeHostDrawer();
    } else {
      _openHostDrawer();
    }
  }

  Widget _wrapNestedChild(Widget child) {
    return _DrawerSwipeHost(
      settingsRepository: widget.settingsRepository,
      drawerBuilder: widget.drawerBuilder,
      railBuilder: widget.railBuilder,
      isNestedDetail: true,
      enableHardwareKeyboardDetection: widget.enableHardwareKeyboardDetection,
      onHardwareKeyboardDetected: widget.onHardwareKeyboardDetected,
      onOpenCommandPalette: widget.onOpenCommandPalette,
      onOpenShortcutsGuide: widget.onOpenShortcutsGuide,
      onJumpToSection: widget.onJumpToSection,
      onStepSection: widget.onStepSection,
      onOpenSettings: widget.onOpenSettings,
      child: child,
    );
  }

  Widget _buildGuardedDrawer(BuildContext context) {
    return _DrawerFocusGuard(
      onMounted: _onDrawerMounted,
      onDisposed: _onDrawerDisposed,
      child: widget.drawerBuilder(context, _drawerFocusScopeNode),
    );
  }

  bool _handleHostKeyEvent(BuildContext hostContext, KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final platform = Theme.of(hostContext).platform;
    final keyboard = HardwareKeyboard.instance;
    final primaryMod = isPrimaryModifierPressed(platform);
    final shift = keyboard.isShiftPressed;
    final alt = keyboard.isAltPressed;
    final anyMod = keyboard.isControlPressed || keyboard.isMetaPressed || alt;
    final key = event.logicalKey;

    if (primaryMod && !shift && !alt && key == LogicalKeyboardKey.keyB) {
      _toggleHostDrawer();
      return true;
    }

    if (_isHostDrawerOpen) {
      if (!anyMod && !shift && key == LogicalKeyboardKey.escape) {
        _closeHostDrawer();
        return true;
      }
      if (primaryMod && !shift && !alt) {
        if (key == LogicalKeyboardKey.keyK) {
          _closeHostDrawer();
          widget.onOpenCommandPalette?.call(hostContext, _toggleHostDrawer);
          return true;
        }
        if (key == LogicalKeyboardKey.comma) {
          _closeHostDrawer();
          widget.onOpenSettings?.call(hostContext);
          return true;
        }
        if (key == LogicalKeyboardKey.slash) {
          _closeHostDrawer();
          widget.onOpenShortcutsGuide?.call(hostContext);
          return true;
        }
        if (key == LogicalKeyboardKey.arrowUp) {
          _closeHostDrawer();
          widget.onStepSection?.call(hostContext, -1);
          return true;
        }
        if (key == LogicalKeyboardKey.arrowDown) {
          _closeHostDrawer();
          widget.onStepSection?.call(hostContext, 1);
          return true;
        }
        final digit = _SearchScreenState._digitFromLogicalKey(key);
        if (digit != null) {
          final sectionId = AppShortcutCatalog.quickJumpDigitSections[digit];
          if (sectionId != null) {
            _closeHostDrawer();
            widget.onJumpToSection?.call(hostContext, sectionId);
            return true;
          }
        }
      }
      if (!anyMod && !shift && key == LogicalKeyboardKey.f1) {
        _closeHostDrawer();
        widget.onOpenShortcutsGuide?.call(hostContext);
        return true;
      }
      return false;
    }

    if (primaryMod && !shift && !alt) {
      if (key == LogicalKeyboardKey.keyK) {
        widget.onOpenCommandPalette?.call(hostContext, _toggleHostDrawer);
        return true;
      }
      if (key == LogicalKeyboardKey.comma) {
        widget.onOpenSettings?.call(hostContext);
        return true;
      }
      if (key == LogicalKeyboardKey.slash) {
        widget.onOpenShortcutsGuide?.call(hostContext);
        return true;
      }
      if (key == LogicalKeyboardKey.arrowUp) {
        widget.onStepSection?.call(hostContext, -1);
        return true;
      }
      if (key == LogicalKeyboardKey.arrowDown) {
        widget.onStepSection?.call(hostContext, 1);
        return true;
      }
      final digit = _SearchScreenState._digitFromLogicalKey(key);
      if (digit != null) {
        final sectionId = AppShortcutCatalog.quickJumpDigitSections[digit];
        if (sectionId != null) {
          widget.onJumpToSection?.call(hostContext, sectionId);
          return true;
        }
      }
    }

    if (!anyMod && !shift && key == LogicalKeyboardKey.f1) {
      widget.onOpenShortcutsGuide?.call(hostContext);
      return true;
    }

    if (!isEditableTextFocused() &&
        !keyboard.isControlPressed &&
        !keyboard.isMetaPressed &&
        !alt &&
        (key == LogicalKeyboardKey.question ||
            (key == LogicalKeyboardKey.slash && shift) ||
            event.character == '?')) {
      widget.onOpenShortcutsGuide?.call(hostContext);
      return true;
    }

    return false;
  }

  @override
  Widget build(BuildContext context) {
    final platform = Theme.of(context).platform;
    return AppScrollToTopScope(
      controller: _scrollToTopController,
      child: ListenableBuilder(
        listenable: widget.settingsRepository,
        builder: (context, _) {
          final settings = widget.settingsRepository.settings;
          final leftHandedMode = settings.leftHandedMode;
          final isBigScreen =
              widget.railBuilder != null &&
              shouldShowDesktopNavigationRail(context);

          final screenWidth = MediaQuery.sizeOf(context).width;
          final contentArea = AppHorizontalSwipeScope(
            controller: _swipeController,
            child: AppHorizontalSwipeDetector(
              controller: _swipeController,
              excludeScreenEdges: !isBigScreen,
              drawerOnRight: leftHandedMode,
              onOpenDrawer: isBigScreen ? null : _openHostDrawer,
              onStep: (delta) {
                _swipeController.handleSwipeStep(delta);
              },
              child: widget.child,
            ),
          );

          final contentTransition = widget.contentTransition;
          final contentFadeAnimation = _contentFadeAnimation;
          final useDesktopContentTransition =
              isBigScreen &&
              contentTransition != null &&
              contentFadeAnimation != null;
          final disableAnimations = MediaQuery.disableAnimationsOf(context);

          final Widget railPane = isBigScreen
              ? () {
                  final rawRail = widget.railBuilder!(
                    context,
                    isNested: widget.isNestedDetail,
                  );
                  if (!useDesktopContentTransition) return rawRail;
                  return AnimatedBuilder(
                    animation: contentTransition,
                    child: rawRail,
                    builder: (context, child) {
                      final isReversing =
                          contentTransition.status == AnimationStatus.reverse ||
                          contentTransition.status == AnimationStatus.dismissed;
                      return IgnorePointer(
                        ignoring: isReversing,
                        child: Opacity(
                          opacity: isReversing ? 0.0 : 1.0,
                          child: child,
                        ),
                      );
                    },
                  );
                }()
              : const SizedBox.shrink();

          final Widget effectiveContentArea = useDesktopContentTransition
              ? () {
                  final backed = ColoredBox(
                    color: Theme.of(context).scaffoldBackgroundColor,
                    child: contentArea,
                  );
                  if (disableAnimations) return backed;
                  return FadeTransition(
                    opacity: contentFadeAnimation,
                    child: backed,
                  );
                }()
              : contentArea;

          final hostBody = isBigScreen
              ? Row(
                  children: leftHandedMode
                      ? <Widget>[
                          Expanded(
                            child: MediaQuery.removePadding(
                              context: context,
                              removeRight: true,
                              child: effectiveContentArea,
                            ),
                          ),
                          railPane,
                        ]
                      : <Widget>[
                          railPane,
                          Expanded(
                            child: MediaQuery.removePadding(
                              context: context,
                              removeLeft: true,
                              child: effectiveContentArea,
                            ),
                          ),
                        ],
                )
              : contentArea;

          return HardwareKeyboardDetectorScope(
            enabled:
                widget.enableHardwareKeyboardDetection &&
                !isDesktopPlatform(platform) &&
                !settings.hasSeenKeyboardShortcutsGuide,
            onHardwareKeyboardDetected: () =>
                widget.onHardwareKeyboardDetected?.call(context),
            child: AppCommandPaletteScope(
              onOpenCommandPalette: () =>
                  widget.onOpenCommandPalette?.call(context, _toggleHostDrawer),
              onOpenShortcutsGuide: () =>
                  widget.onOpenShortcutsGuide?.call(context),
              onJumpToSection: (sectionId) =>
                  widget.onJumpToSection?.call(context, sectionId),
              onStepSection: (delta) =>
                  widget.onStepSection?.call(context, delta),
              onOpenSettings: () => widget.onOpenSettings?.call(context),
              child: AppRouteShortcutListener(
                onKeyEvent: (event) => _handleHostKeyEvent(context, event),
                child: Scaffold(
                  key: _scaffoldKey,
                  backgroundColor: useDesktopContentTransition
                      ? Colors.transparent
                      : null,
                  resizeToAvoidBottomInset: false,
                  drawerEdgeDragWidth: isBigScreen
                      ? 0
                      : hamburgerMenuSwipeZoneWidth(screenWidth),
                  drawer: (isBigScreen || leftHandedMode)
                      ? null
                      : _buildGuardedDrawer(context),
                  endDrawer: (isBigScreen || !leftHandedMode)
                      ? null
                      : _buildGuardedDrawer(context),
                  body: AppDrawerHostScope(
                    wrapChild: _wrapNestedChild,
                    child: AppDrawerOpenerScope(
                      onOpenDrawer: _openHostDrawer,
                      child: AppSearchFocusSuppressionScope(
                        suppressed: _drawerFocusSuppressed,
                        child: hostBody,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// [ScrollController] that persists its exact scroll offset across detach and
/// re-attach cycles (e.g. closing and reopening `NavigationDrawer`, whose
/// internal `ListView` unmounts on close and remounts on reopen).
class _PersistentScrollController extends ScrollController {
  _PersistentScrollController() : super(keepScrollOffset: false);

  double _savedOffset = 0.0;
  final Map<ScrollPosition, VoidCallback> _positionListeners =
      <ScrollPosition, VoidCallback>{};

  @override
  double get initialScrollOffset => _savedOffset;

  void _recordPosition(ScrollPosition position) {
    if (!position.hasPixels) return;
    final pixels = position.pixels;
    if (pixels.isFinite) {
      _savedOffset = pixels < 0.0 ? 0.0 : pixels;
    }
  }

  @override
  void attach(ScrollPosition position) {
    super.attach(position);
    void listener() => _recordPosition(position);
    _positionListeners[position] = listener;
    position.addListener(listener);
  }

  @override
  void detach(ScrollPosition position) {
    _recordPosition(position);
    final listener = _positionListeners.remove(position);
    if (listener != null) {
      position.removeListener(listener);
    }
    super.detach(position);
  }

  @override
  void dispose() {
    for (final entry in _positionListeners.entries) {
      entry.key.removeListener(entry.value);
    }
    _positionListeners.clear();
    super.dispose();
  }
}

/// Notifies an enclosing scaffold when a mounted drawer subtree enters and
/// exits the widget tree so descendant search bars keep focus suppressed until
/// the drawer's `FocusScope` finishes detaching, and auto-focuses the active
/// drawer destination for keyboard navigation.
class _DrawerFocusGuard extends StatefulWidget {
  const _DrawerFocusGuard({
    required this.onMounted,
    required this.onDisposed,
    required this.child,
    this.focusScopeNode,
    this.activeItemIndex,
  });

  final VoidCallback onMounted;
  final VoidCallback onDisposed;
  final Widget child;
  final FocusScopeNode? focusScopeNode;
  final int? activeItemIndex;

  @override
  State<_DrawerFocusGuard> createState() => _DrawerFocusGuardState();
}

class _DrawerFocusGuardState extends State<_DrawerFocusGuard> {
  @override
  void initState() {
    super.initState();
    widget.onMounted();
    _scheduleActiveDrawerItemFocus(
      focusScopeNode: widget.focusScopeNode,
      activeItemIndex: widget.activeItemIndex,
      isMounted: () => mounted,
    );
  }

  @override
  void dispose() {
    widget.onDisposed();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _DrawerActiveItemFocusRequest extends StatefulWidget {
  const _DrawerActiveItemFocusRequest({
    required this.focusScopeNode,
    required this.activeItemIndex,
    required this.child,
  });

  final FocusScopeNode focusScopeNode;
  final int? activeItemIndex;
  final Widget child;

  @override
  State<_DrawerActiveItemFocusRequest> createState() =>
      _DrawerActiveItemFocusRequestState();
}

class _DrawerActiveItemFocusRequestState
    extends State<_DrawerActiveItemFocusRequest> {
  @override
  void initState() {
    super.initState();
    _scheduleActiveDrawerItemFocus(
      focusScopeNode: widget.focusScopeNode,
      activeItemIndex: widget.activeItemIndex,
      isMounted: () => mounted,
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

void _scheduleActiveDrawerItemFocus({
  required FocusScopeNode? focusScopeNode,
  required int? activeItemIndex,
  required bool Function() isMounted,
}) {
  if (focusScopeNode == null) return;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!isMounted()) return;
    final focusable = focusScopeNode.traversalDescendants
        .where((node) => node.canRequestFocus)
        .toList(growable: false);
    if (focusable.isEmpty) return;
    final targetIndex =
        (activeItemIndex != null &&
            activeItemIndex >= 0 &&
            activeItemIndex < focusable.length)
        ? activeItemIndex
        : 0;
    focusable[targetIndex].requestFocus();
  });
}

class _JumpTarget {
  const _JumpTarget({this.pageNumber, this.keysetCursor});

  final int? pageNumber;
  final String? keysetCursor;
}

class _JumpToPageDialog extends StatefulWidget {
  const _JumpToPageDialog({
    required this.currentPage,
    this.allowKeyset = true,
    this.onCountPosts,
  });

  final int currentPage;
  final bool allowKeyset;
  final Future<PostCountResult?> Function()? onCountPosts;

  @override
  State<_JumpToPageDialog> createState() => _JumpToPageDialogState();
}

class _JumpToPageDialogState extends State<_JumpToPageDialog> {
  late final TextEditingController _controller;
  String? _errorText;
  bool _useKeysetMode = false;
  bool _loadingCount = false;
  String? _countText;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: '${widget.currentPage}');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _fetchCount() async {
    final fn = widget.onCountPosts;
    if (fn == null || _loadingCount) return;
    setState(() => _loadingCount = true);
    try {
      final result = await fn();
      if (!mounted) return;
      setState(() {
        _countText = result?.compactLabel ?? 'Unavailable';
      });
    } catch (_) {
      if (mounted) setState(() => _countText = 'Unavailable');
    } finally {
      if (mounted) setState(() => _loadingCount = false);
    }
  }

  void _submit() {
    final raw = _controller.text.trim();
    if (_useKeysetMode) {
      final normalized = raw.toLowerCase();
      final cursor = RegExp(r'^[1-9]\d*$').hasMatch(normalized)
          ? 'b$normalized'
          : normalized;
      if (!RegExp(r'^[ab][1-9]\d*$').hasMatch(cursor)) {
        setState(() {
          _errorText =
              'Enter a Post ID (e.g. 5000000) or cursor (b5000000 / a5000000).';
        });
        return;
      }
      Navigator.of(context).pop(_JumpTarget(keysetCursor: cursor));
      return;
    }

    final parsed = int.tryParse(raw);
    if (parsed == null ||
        parsed < 1 ||
        parsed > PostSearchController.maxNumericPage) {
      setState(() {
        _errorText =
            'Enter a page between 1 and ${PostSearchController.maxNumericPage}.';
      });
      return;
    }
    Navigator.of(context).pop(_JumpTarget(pageNumber: parsed));
  }

  @override
  Widget build(BuildContext context) {
    return ExpressiveDialog(
      icon: Icons.find_in_page_rounded,
      title: 'Jump to page',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.allowKeyset) ...[
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment<bool>(
                  value: false,
                  label: Text(
                    'Page #',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                ButtonSegment<bool>(
                  value: true,
                  label: Text(
                    'Post ID',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
              selected: {_useKeysetMode},
              onSelectionChanged: (sel) {
                setState(() {
                  _useKeysetMode = sel.first;
                  _errorText = null;
                  _controller.text = _useKeysetMode
                      ? ''
                      : '${widget.currentPage}';
                });
              },
            ),
            const SizedBox(height: 12),
          ],
          TextField(
            key: const ValueKey('jump_to_page_input'),
            controller: _controller,
            autofocus: true,
            keyboardType: _useKeysetMode
                ? TextInputType.text
                : TextInputType.number,
            textInputAction: TextInputAction.go,
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: _useKeysetMode
                  ? 'Before/after Post ID (e.g. b5000000)'
                  : 'Page number (1–${PostSearchController.maxNumericPage})',
              errorText: _errorText,
              border: const OutlineInputBorder(),
            ),
          ),
          if (widget.onCountPosts != null) ...[
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _loadingCount ? null : _fetchCount,
                icon: _loadingCount
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.numbers_rounded, size: 18),
                label: Text(
                  _countText == null
                      ? 'Count total matching posts'
                      : 'Matching posts: $_countText',
                ),
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('jump_to_page_submit'),
          onPressed: _submit,
          child: const Text('Go'),
        ),
      ],
    );
  }
}

class _BatchActionBar extends StatelessWidget {
  const _BatchActionBar({
    required this.selectedCount,
    required this.allSelected,
    required this.allFavorited,
    required this.isRunning,
    required this.statusLabel,
    required this.progress,
    required this.onClearSelection,
    required this.onSelectAll,
    required this.onCancelBatch,
    required this.onUpvote,
    required this.onDownvote,
    required this.onFavorite,
    this.onSaveToSet,
    required this.onEdit,
    required this.onDownload,
    this.onRemoveFromHistory,
    this.leftHandedMode = false,
  });

  final int selectedCount;
  final bool allSelected;
  final bool allFavorited;
  final bool isRunning;
  final String statusLabel;
  final double? progress;
  final VoidCallback onClearSelection;
  final VoidCallback onSelectAll;
  final VoidCallback onCancelBatch;
  final VoidCallback onUpvote;
  final VoidCallback onDownvote;
  final VoidCallback onFavorite;
  final VoidCallback? onSaveToSet;
  final VoidCallback onEdit;
  final VoidCallback onDownload;
  final VoidCallback? onRemoveFromHistory;
  final bool leftHandedMode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final closeButton = IconButton(
      key: const ValueKey('batch_clear_selection_button'),
      tooltip: 'Clear selection',
      onPressed: isRunning ? null : onClearSelection,
      icon: const Icon(Icons.close),
    );
    final countText = Text(
      '$selectedCount selected',
      key: const ValueKey('batch_selected_count_text'),
      style: theme.textTheme.titleSmall,
    );
    final selectAllButton = IconButton(
      key: const ValueKey('batch_select_all_button'),
      tooltip: 'Select all',
      onPressed: isRunning || allSelected ? null : onSelectAll,
      icon: const Icon(Icons.select_all_rounded),
    );
    final deselectAllButton = IconButton(
      key: const ValueKey('batch_deselect_all_button'),
      tooltip: 'Deselect all',
      onPressed: isRunning ? null : onClearSelection,
      icon: const Icon(Icons.deselect_rounded),
    );
    final removeHistoryButton = onRemoveFromHistory != null
        ? IconButton(
            key: const ValueKey('batch_remove_from_history_button'),
            tooltip: 'Remove from history',
            onPressed: isRunning ? null : onRemoveFromHistory,
            icon: const Icon(Icons.delete_outline),
          )
        : null;

    final actionButtons = <Widget>[
      Expanded(
        child: _BatchActionButton(
          key: const ValueKey('batch_upvote_button'),
          icon: Icons.arrow_upward_rounded,
          label: 'Upvote',
          onPressed: onUpvote,
        ),
      ),
      Expanded(
        child: _BatchActionButton(
          key: const ValueKey('batch_downvote_button'),
          icon: Icons.arrow_downward_rounded,
          label: 'Downvote',
          onPressed: onDownvote,
        ),
      ),
      Expanded(
        child: _BatchActionButton(
          key: const ValueKey('batch_favorite_button'),
          icon: allFavorited ? Icons.favorite : Icons.favorite_border,
          iconColor: allFavorited ? favoriteHeartColor(theme.brightness) : null,
          label: allFavorited ? 'Unfav' : 'Favorite',
          onPressed: onFavorite,
        ),
      ),
      if (onSaveToSet != null)
        Expanded(
          child: _BatchActionButton(
            key: const ValueKey('batch_save_to_set_button'),
            icon: Icons.collections_bookmark_outlined,
            label: 'Set',
            onPressed: onSaveToSet!,
          ),
        ),
      Expanded(
        child: _BatchActionButton(
          key: const ValueKey('batch_edit_button'),
          icon: Icons.edit_note_rounded,
          label: 'Edit',
          onPressed: onEdit,
        ),
      ),
      Expanded(
        child: _BatchActionButton(
          key: const ValueKey('batch_download_button'),
          icon: Icons.download_rounded,
          label: 'Download',
          isPrimary: true,
          onPressed: onDownload,
        ),
      ),
    ];
    final orderedActions = leftHandedMode
        ? actionButtons.reversed.toList(growable: false)
        : actionButtons;

    final isAmoled = isAmoledDarkTheme(context);
    return Material(
      key: const ValueKey('batch_action_bar'),
      color: colors.surfaceContainerHigh,
      elevation: 6,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(
          color: colors.outlineVariant.withValues(
            alpha: isAmoled ? 0.42 : 0.35,
          ),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: leftHandedMode
                  ? [
                      selectAllButton,
                      deselectAllButton,
                      ?removeHistoryButton,
                      const Spacer(),
                      countText,
                      closeButton,
                    ]
                  : [
                      closeButton,
                      countText,
                      const Spacer(),
                      ?removeHistoryButton,
                      selectAllButton,
                      deselectAllButton,
                    ],
            ),
            if (isRunning) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            statusLabel,
                            key: const ValueKey('batch_progress_label'),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                        TextButton(
                          key: const ValueKey('batch_cancel_button'),
                          onPressed: onCancelBatch,
                          child: const Text('Cancel'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    LinearProgressIndicator(value: progress),
                  ],
                ),
              ),
            ] else ...[
              const SizedBox(height: 4),
              Row(
                children: [
                  for (var i = 0; i < orderedActions.length; i++) ...[
                    if (i > 0) const SizedBox(width: 4),
                    orderedActions[i],
                  ],
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _BatchActionButton extends StatelessWidget {
  const _BatchActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.isPrimary = false,
    this.iconColor,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final bool isPrimary;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final bg = isPrimary ? colors.primaryContainer : colors.secondaryContainer;
    final fg = isPrimary
        ? colors.onPrimaryContainer
        : colors.onSecondaryContainer;

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20, color: iconColor ?? fg),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: fg,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SearchCheatsheetPromptCard extends StatelessWidget {
  const _SearchCheatsheetPromptCard({
    required this.onOpenGuide,
    required this.onDismiss,
  });

  final VoidCallback onOpenGuide;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return ExpressiveBannerCard(
      key: const ValueKey('search_cheatsheet_prompt_card'),
      tone: ExpressiveBannerTone.secondary,
      icon: Icons.menu_book_rounded,
      elevation: 3,
      message:
          'New to tag search? Learn -exclude, ~or, and score: in 30 seconds.',
      action: TextButton(
        key: const ValueKey('search_cheatsheet_open_button'),
        style: TextButton.styleFrom(
          foregroundColor: colors.onSecondaryContainer,
        ),
        onPressed: onOpenGuide,
        child: const Text('Guide'),
      ),
      dismissKey: const ValueKey('search_cheatsheet_dismiss_button'),
      onDismiss: onDismiss,
    );
  }
}

class _SemanticTranslationPanel extends StatelessWidget {
  const _SemanticTranslationPanel({
    required this.translation,
    required this.onSearchCompiled,
    required this.onAddSuggestion,
    required this.onOpenFullPicker,
  });

  final SemanticQueryTranslation translation;
  final VoidCallback onSearchCompiled;
  final void Function(String tag) onAddSuggestion;
  final VoidCallback onOpenFullPicker;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Material(
      key: const ValueKey('semantic_translation_panel'),
      color: colors.surfaceContainerHigh,
      elevation: 4,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: isAmoledDarkTheme(context)
            ? amoledHairlineBorderSide(context)
            : BorderSide(color: colors.outlineVariant.withValues(alpha: 0.45)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppSectionHeader(
              icon: Icons.auto_awesome_rounded,
              title: 'Semantic search tags',
              accentColor: colors.primary,
              trailing: Wrap(
                spacing: 4,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TextButton(
                    key: const ValueKey('semantic_full_picker_button'),
                    onPressed: onOpenFullPicker,
                    child: const Text('Wiki picker'),
                  ),
                  FilledButton.tonal(
                    key: const ValueKey('semantic_search_submit_button'),
                    onPressed: translation.tags.isEmpty
                        ? null
                        : onSearchCompiled,
                    child: const Text('Search'),
                  ),
                ],
              ),
            ),
            if (translation.tags.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final tag in translation.tags)
                    AppStatusPill(
                      label: tag,
                      tone: AppStatusTone.primary,
                      useMediumLabel: true,
                    ),
                ],
              ),
            ],
            if (translation.suggestions.isNotEmpty) ...[
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final match in translation.suggestions.take(8))
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ActionChip(
                          avatar: const Icon(Icons.add, size: 16),
                          label: Text(match.tag.name),
                          onPressed: () => onAddSuggestion(match.tag.name),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _E621UrlQuickOpenCard extends StatelessWidget {
  const _E621UrlQuickOpenCard({required this.target, required this.onTap});

  final E621UrlTarget target;
  final VoidCallback onTap;

  (IconData, String, String) _describeTarget() {
    return switch (target) {
      E621PostTarget(:final postId) => (
        Icons.image_outlined,
        'Open Post #$postId',
        'Open natively in Post Viewer',
      ),
      E621PostSearchTarget(:final tags) => (
        Icons.search_rounded,
        tags.isEmpty ? 'Browse Posts' : 'Search: $tags',
        'Run tag search natively',
      ),
      E621PopularTarget() => (
        Icons.local_fire_department_outlined,
        'Open Popular Archive',
        'Browse popular posts natively',
      ),
      E621PoolTarget(:final poolId) => (
        Icons.collections_outlined,
        'Open Pool #$poolId',
        'View pool posts natively',
      ),
      E621PostSetTarget(:final setId) => (
        Icons.bookmarks_outlined,
        'Open Post Set #$setId',
        'View set details natively',
      ),
      E621UserTarget(:final idOrName) => (
        Icons.person_outline_rounded,
        idOrName == 'me' ? 'Open Your Profile' : 'Open User $idOrName',
        'View native user profile',
      ),
      E621ArtistTarget(:final id, :final name) => (
        Icons.brush_outlined,
        name != null ? 'Open Artist: $name' : 'Open Artist #$id',
        'View native artist profile',
      ),
      E621WikiTarget(:final id, :final title) => (
        Icons.menu_book_outlined,
        title != null
            ? 'Open Wiki: ${title.replaceAll('_', ' ')}'
            : 'Open Wiki Page #$id',
        'Read wiki article natively',
      ),
      E621ForumTopicTarget(:final topicId) => (
        Icons.forum_outlined,
        'Open Forum Topic #$topicId',
        'Read discussion thread natively',
      ),
      E621ForumPostTarget(:final postId) => (
        Icons.forum_outlined,
        'Open Forum Post #$postId',
        'Jump to parent forum topic natively',
      ),
      E621CommentTarget(:final commentId) => (
        Icons.comment_outlined,
        'Open Comment #$commentId',
        'Jump to commented post natively',
      ),
      E621BlipTarget(:final blipId) => (
        Icons.chat_bubble_outline_rounded,
        'Open Blip #$blipId',
        'Read blip thread natively',
      ),
      E621DMailTarget(:final dmailId) => (
        Icons.mail_outline_rounded,
        'Open DMail #$dmailId',
        'Read message natively',
      ),
      E621HelpPageTarget(:final name) => (
        Icons.help_outline_rounded,
        'Open Help: ${name.replaceAll('_', ' ')}',
        'Read help guide natively',
      ),
      E621IqdbTarget() => (
        Icons.image_search_rounded,
        'Open Reverse Image Search',
        'Search visually similar posts natively',
      ),
      E621SectionTarget(:final sectionId) => (
        AppSectionRegistry.byId(sectionId).icon,
        'Open ${AppSectionRegistry.byId(sectionId).title}',
        AppSectionRegistry.byId(sectionId).subtitle,
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final (icon, title, subtitle) = _describeTarget();

    return Material(
      key: const ValueKey('e621_url_quick_open_card'),
      elevation: 3,
      color: colors.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: isAmoledDarkTheme(context)
            ? amoledHairlineBorderSide(context)
            : BorderSide(color: colors.outlineVariant.withValues(alpha: 0.45)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Text(
                'Open link natively',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: InkWell(
                key: const ValueKey('e621_url_quick_open_button'),
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: colors.primaryContainer.withValues(alpha: 0.7),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(
                          icon,
                          size: 20,
                          color: colors.onPrimaryContainer,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              title,
                              style: theme.textTheme.bodyLarge?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              subtitle,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Icon(
                        Icons.arrow_forward_rounded,
                        size: 20,
                        color: colors.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GridPostHitTarget {
  const _GridPostHitTarget({required this.index, required this.postId});

  final int index;
  final int postId;
}

class _FeedDisplayState {
  const _FeedDisplayState({
    required this.availablePosts,
    required this.blacklistEvaluation,
    required this.visibleDisplayPosts,
    required this.blurredPostIds,
    required this.selectableAndSwipeablePosts,
  });

  final List<PostSummary> availablePosts;
  final BlacklistEvaluation? blacklistEvaluation;
  final List<PostSummary> visibleDisplayPosts;
  final Set<int> blurredPostIds;
  final List<PostSummary> selectableAndSwipeablePosts;
}

class _BatchProgressState {
  const _BatchProgressState({
    this.completed = 0,
    this.total = 0,
    this.statusLabel = '',
  });

  final int completed;
  final int total;
  final String statusLabel;
}
