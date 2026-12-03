import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/accounts/site_account.dart';
import '../../data/accounts/user_permissions.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/cache/image_cache_service.dart';
import '../../data/cache/listing_page_preloader.dart';
import '../../data/community/sets_and_pools_api.dart';
import '../../data/posts/post_summary.dart';
import '../../data/posts/post_view_cache.dart';
import '../../data/settings/app_settings.dart';
import '../../data/uploads/post_upload_models.dart';
import '../listings/listing_scaffold_widgets.dart';
import '../post_viewer/post_viewer_screen.dart';
import '../widgets/bottom_chrome.dart';
import '../widgets/cached_post_image.dart';
import '../widgets/dtext_view.dart';
import '../widgets/expressive_ui.dart';
import '../widgets/glow_shimmer.dart';
import 'collection_preview_strip.dart';
import 'pool_and_set_editors.dart';

/// Native e621/e926 Pools browser (`GET /pools.json`) with name search,
/// category chips (`All`, `Series`, `Collection`), sort order, cover previews,
/// and pagination.
class PoolsScreen extends StatefulWidget {
  const PoolsScreen({
    super.key,
    required this.accountRepository,
    required this.settingsRepository,
    required this.apiClient,
    this.imageCacheService,
    this.onSearchTagQuery,
    this.onOpenUserName,
    this.onOpenPostId,
    this.onOpenWiki,
    this.permissions,
  });

  final AccountRepository accountRepository;
  final SettingsRepository settingsRepository;
  final E621ApiClient apiClient;
  final ImageCacheService? imageCacheService;
  final void Function(String query)? onSearchTagQuery;
  final void Function(String userName)? onOpenUserName;
  final void Function(int postId)? onOpenPostId;
  final void Function(String title)? onOpenWiki;
  final UserPermissions? permissions;

  @override
  State<PoolsScreen> createState() => _PoolsScreenState();
}

class _PoolsScreenState extends State<PoolsScreen>
    with AppScrollToTopStateMixin {
  final _searchController = TextEditingController();
  final _previewCache = CollectionPreviewPostCache();
  CancelToken? _cancelToken;
  late final ListingPagePreloader<
    ({List<PoolSummary> pools, Map<int, List<PostSummary>> previews})
  >
  _preloader = ListingPagePreloader(
    settingsRepository: widget.settingsRepository,
    imageCacheService: widget.imageCacheService,
  );

  List<PoolSummary> _pools = const [];
  Map<int, List<PostSummary>> _previewPostsByPoolId = const {};
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  String? _categoryFilter; // null = All, 'series', 'collection'
  String _order = 'updated_at';
  bool _hasNextPage = false;
  String? _lastAccountKey;

  static const int _pageSize = 24;

  String? _accountSignature(AccountRepository repo) {
    final account = repo.activeAccount;
    if (account == null) return null;
    return '${account.id}|${account.host}|${account.isAnonymous}|${account.username ?? ''}';
  }

  String _scopeKeyFor(SiteAccount account) =>
      '${account.id}|${_searchController.text.trim()}|${_categoryFilter ?? ''}|$_order';

  @override
  void initState() {
    super.initState();
    _lastAccountKey = _accountSignature(widget.accountRepository);
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadPage(1);
  }

  @override
  void didUpdateWidget(covariant PoolsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accountRepository != widget.accountRepository) {
      oldWidget.accountRepository.removeListener(_handleAccountChanged);
      widget.accountRepository.addListener(_handleAccountChanged);
      _handleAccountChanged();
    }
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_handleAccountChanged);
    _cancelToken?.cancel('Disposed');
    _preloader.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _handleAccountChanged() {
    final nextKey = _accountSignature(widget.accountRepository);
    if (nextKey == _lastAccountKey) return;
    _lastAccountKey = nextKey;
    _previewCache.clear();
    _preloader.clear();
    _loadPage(1, forceRefresh: true);
  }

  Future<
    PrefetchedPageResult<
      ({List<PoolSummary> pools, Map<int, List<PostSummary>> previews})
    >
  >
  _fetchPoolsPage({
    required SiteAccount account,
    required int page,
    required CancelToken token,
  }) async {
    const maxAutoSkipPages = 4;
    var apiPage = page;
    final visiblePools = <PoolSummary>[];
    final previewsByPoolId = <int, List<PostSummary>>{};
    var hasMoreFromServer = false;

    for (var attempt = 0; attempt < maxAutoSkipPages; attempt++) {
      final pools = await widget.apiClient.fetchPools(
        account: account,
        nameMatches: _searchController.text,
        category: _categoryFilter,
        order: _order,
        page: apiPage,
        limit: _pageSize,
        cancelToken: token,
      );
      if (token.isCancelled) {
        return const PrefetchedPageResult(
          data: (pools: <PoolSummary>[], previews: <int, List<PostSummary>>{}),
          hasNextPage: false,
        );
      }
      hasMoreFromServer = pools.length >= _pageSize;

      // Batch-fetch up to kCollectionPreviewMaxPosts preview posts per pool via
      // the in-memory preview cache (fetchPostsByIds) so scrolling stays fast
      // and pools with zero visible posts on this host stay hidden.
      final samplesByPoolId = <int, List<int>>{
        for (final p in pools)
          p.id: CollectionPreviewPostCache.samplePreviewIds(p.postIds),
      };
      final sampleIds = <int>{for (final ids in samplesByPoolId.values) ...ids}
          .toList(growable: false);

      if (sampleIds.isNotEmpty) {
        try {
          final availableById = await _previewCache.fetchAndCachePosts(
            apiClient: widget.apiClient,
            account: account,
            ids: sampleIds,
            cancelToken: token,
          );
          if (token.isCancelled) {
            return const PrefetchedPageResult(
              data: (
                pools: <PoolSummary>[],
                previews: <int, List<PostSummary>>{},
              ),
              hasNextPage: false,
            );
          }
          for (final pool in pools) {
            final previews = <PostSummary>[
              for (final postId in samplesByPoolId[pool.id] ?? const <int>[])
                if (availableById[postId] != null) availableById[postId]!,
            ];
            if (previews.isNotEmpty) {
              visiblePools.add(pool);
              previewsByPoolId[pool.id] = previews;
            }
          }
        } catch (_) {
          // On transient preview-fetch failure, keep pools visible rather than
          // hiding everything unexpectedly.
          visiblePools.addAll(pools);
        }
      }

      if (visiblePools.isNotEmpty || !hasMoreFromServer) {
        break;
      }
      apiPage++;
    }

    final previewUrls = <String>[
      for (final previews in previewsByPoolId.values)
        for (final post in previews.take(4))
          if (post.preferredThumbnailUrl != null) post.preferredThumbnailUrl!,
    ];

    return PrefetchedPageResult(
      data: (pools: visiblePools, previews: previewsByPoolId),
      hasNextPage: hasMoreFromServer,
      imageUrls: previewUrls,
    );
  }

  void _schedulePoolPrefetch({
    required SiteAccount account,
    required int page,
    required String scopeKey,
    required bool hasNextPage,
    required List<String> currentCoverUrls,
  }) {
    _preloader.schedulePrefetch(
      currentPage: page,
      scopeKey: scopeKey,
      hasNextPage: hasNextPage,
      currentImageUrls: currentCoverUrls,
      fetchPage: (targetPage, token) =>
          _fetchPoolsPage(account: account, page: targetPage, token: token),
    );
  }

  Future<void> _loadPage(int page, {bool forceRefresh = false}) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) return;
    final scopeKey = _scopeKeyFor(account);
    _preloader.ensureScope(scopeKey);
    if (forceRefresh) {
      _previewCache.clear();
      _preloader.clear();
    } else {
      final cached = _preloader.getCached(page, scopeKey: scopeKey);
      if (cached != null) {
        _cancelToken?.cancel('Restored cached pool page $page');
        setState(() {
          _page = page;
          _pools = cached.data.pools;
          _previewPostsByPoolId = cached.data.previews;
          _hasNextPage = cached.hasNextPage;
          _error = null;
          _isLoading = false;
        });
        _schedulePoolPrefetch(
          account: account,
          page: page,
          scopeKey: scopeKey,
          hasNextPage: cached.hasNextPage,
          currentCoverUrls: cached.imageUrls,
        );
        return;
      }
    }

    _preloader.cancelPrefetch();
    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isLoading = true;
      _error = null;
      _page = page;
    });

    try {
      final result = await _fetchPoolsPage(
        account: account,
        page: page,
        token: token,
      );
      if (!mounted || token.isCancelled) return;
      _preloader.put(page, result, scopeKey: scopeKey);
      setState(() {
        _pools = result.data.pools;
        _previewPostsByPoolId = result.data.previews;
        _hasNextPage = result.hasNextPage;
        _isLoading = false;
      });
      _schedulePoolPrefetch(
        account: account,
        page: page,
        scopeKey: scopeKey,
        hasNextPage: result.hasNextPage,
        currentCoverUrls: result.imageUrls,
      );
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = error.message;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = '$error';
        _isLoading = false;
      });
    }
  }

  bool get _isSignedIn =>
      widget.accountRepository.activeAccount?.isAnonymous == false;

  Future<void> _openCreatePoolSheet() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;

    final result = await showPoolEditorSheet(
      context: context,
      apiClient: widget.apiClient,
      account: account,
      isStaff: widget.permissions?.isStaff == true,
    );
    if (!mounted || result?.pool == null) return;
    final created = result!.pool!;
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(
        SnackBar(content: Text('Created pool "${created.displayName}".')),
      );
    await _loadPage(1, forceRefresh: true);
  }

  void _openPreviewPost(PoolSummary pool, List<PostSummary> posts, int index) {
    if (posts.isEmpty || index < 0 || index >= posts.length) return;
    Navigator.of(context).push(
      PostViewerScreen.buildRoute(
        builder: (_) => PostViewerScreen(
          posts: posts,
          initialIndex: index,
          accountRepository: widget.accountRepository,
          settingsRepository: widget.settingsRepository,
          apiClient: widget.apiClient,
          heroTagPrefix: 'pools_list_${pool.id}',
          onTagSelected: widget.onSearchTagQuery == null
              ? null
              : (tag) {
                  Navigator.of(context).popUntil((r) => r.isFirst);
                  widget.onSearchTagQuery!(tag);
                },
        ),
      ),
    );
  }

  Future<void> _openPool(PoolSummary pool) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => AppDrawerHostScope.wrap(
          context,
          PoolDetailScreen(
            initialPool: pool,
            accountRepository: widget.accountRepository,
            settingsRepository: widget.settingsRepository,
            apiClient: widget.apiClient,
            imageCacheService: widget.imageCacheService,
            onSearchTagQuery: widget.onSearchTagQuery,
            onOpenUserName: widget.onOpenUserName,
            onOpenPostId: widget.onOpenPostId,
            onOpenWiki: widget.onOpenWiki,
            permissions: widget.permissions,
          ),
        ),
      ),
    );
    if (changed == true && mounted) {
      await _loadPage(_page, forceRefresh: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: true,
      hasTopRow: true,
    );

    return Scaffold(
      key: const ValueKey('pools_screen'),
      appBar: AppBar(title: const Text('Pools')),
      body: Column(
        children: [
          ListingTopFilterBar(
            child: ListingFilterChipStrip<String?>(
              selectedValue: _categoryFilter,
              options: const [
                ListingFilterOption(
                  value: null,
                  label: 'All',
                  chipKey: ValueKey('pools_cat_all'),
                ),
                ListingFilterOption(
                  value: 'series',
                  label: 'Series',
                  chipKey: ValueKey('pools_cat_series'),
                ),
                ListingFilterOption(
                  value: 'collection',
                  label: 'Collection',
                  chipKey: ValueKey('pools_cat_collection'),
                ),
              ],
              onSelected: (value) {
                setState(() => _categoryFilter = value);
                _loadPage(1);
              },
              onReselected: (_) => scrollToTop(),
            ),
          ),
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: ListingStateBody(
                    isLoading: _isLoading,
                    isEmpty: _pools.isEmpty,
                    error: _error,
                    emptyLabel: 'No pools matched your search.',
                    onRetry: () => _loadPage(_page),
                    skeletonVariant: ListingSkeletonVariant.mediaCards,
                    page: _page,
                    pageScopeKey: _categoryFilter,
                    child: RefreshIndicator(
                      onRefresh: () => _loadPage(_page),
                      child: ListView.separated(
                        controller: primaryScrollController,
                        padding: EdgeInsets.fromLTRB(
                          12,
                          8,
                          12,
                          bottomClearance,
                        ),
                        itemCount: _pools.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final pool = _pools[index];
                          final previews =
                              _previewPostsByPoolId[pool.id] ??
                              const <PostSummary>[];
                          return Card(
                            key: ValueKey('pool_card_${pool.id}'),
                            elevation: 0,
                            margin: EdgeInsets.zero,
                            color: colors.surfaceContainerLow,
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () => _openPool(pool),
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Expanded(
                                          child: Text(
                                            pool.displayName,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.titleMedium
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w700,
                                                ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Icon(
                                          Icons.chevron_right_rounded,
                                          color: colors.onSurfaceVariant,
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 4,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        AppStatusPill(
                                          label: pool.category == 'collection'
                                              ? 'Collection'
                                              : 'Series',
                                          tone: AppStatusTone.primary,
                                        ),
                                        AppStatusPill(
                                          label:
                                              '${pool.effectivePostCount} posts',
                                          tone: AppStatusTone.neutral,
                                        ),
                                        if (!pool.isActive)
                                          const AppStatusPill(
                                            label: 'Inactive',
                                            tone: AppStatusTone.error,
                                          ),
                                      ],
                                    ),
                                    if (pool.creatorName != null &&
                                        pool.creatorName!
                                            .trim()
                                            .isNotEmpty) ...[
                                      const SizedBox(height: 4),
                                      if (widget.onOpenUserName != null)
                                        InkWell(
                                          key: ValueKey(
                                            'pool_creator_${pool.id}',
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                          onTap: () => widget.onOpenUserName!(
                                            pool.creatorName!.trim(),
                                          ),
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 2,
                                            ),
                                            child: Text(
                                              'by ${pool.creatorName} • #${pool.id}',
                                              style: theme.textTheme.bodySmall
                                                  ?.copyWith(
                                                    color: colors.primary,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                            ),
                                          ),
                                        )
                                      else
                                        Text(
                                          'by ${pool.creatorName} • #${pool.id}',
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: colors.onSurfaceVariant,
                                              ),
                                        ),
                                    ],
                                    const SizedBox(height: 12),
                                    CollectionPreviewStrip(
                                      stripKey: ValueKey(
                                        'pool_preview_strip_${pool.id}',
                                      ),
                                      itemKeyPrefix: 'pool_${pool.id}_preview',
                                      posts: previews,
                                      expectedCount: pool.postIds.length.clamp(
                                        0,
                                        kCollectionPreviewMaxPosts,
                                      ),
                                      emptyLabel: 'Tap to browse pool posts',
                                      heroTagPrefix: 'pools_list_${pool.id}',
                                      imageCacheService:
                                          widget.imageCacheService,
                                      onTapPost: (post, postIndex) =>
                                          _openPreviewPost(
                                            pool,
                                            previews,
                                            postIndex,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
                if (_isLoading && _pools.isNotEmpty)
                  const Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: LinearProgressIndicator(minHeight: 2),
                  ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: ListingBottomSearchDock(
                    searchBarKey: const ValueKey('pools_search_input'),
                    controller: _searchController,
                    hintText: 'Search pool name…',
                    onSubmitted: (_) => _loadPage(1),
                    trailingActions: [
                      ListingSortMenuButton<String>(
                        key: const ValueKey('pools_sort_button'),
                        tooltip: 'Sort pools',
                        value: _order,
                        options: const [
                          ListingSortOption(
                            value: 'updated_at',
                            label: 'Recently updated',
                          ),
                          ListingSortOption(
                            value: 'created_at',
                            label: 'Newest',
                          ),
                          ListingSortOption(
                            value: 'post_count',
                            label: 'Most posts',
                          ),
                          ListingSortOption(value: 'name', label: 'Name A–Z'),
                        ],
                        onSelected: (value) {
                          setState(() => _order = value);
                          _loadPage(1);
                        },
                      ),
                      IconButton(
                        tooltip: 'Refresh',
                        onPressed: _isLoading
                            ? null
                            : () => _loadPage(_page, forceRefresh: true),
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                    ],
                    pager: ListingPagerBar(
                      page: _page,
                      canGoPrevious: _page > 1 && !_isLoading,
                      canGoNext: _hasNextPage && !_isLoading,
                      isLoading: _isLoading,
                      onPrevious: () => _loadPage(_page - 1),
                      onNext: () => _loadPage(_page + 1),
                      onJumpToPage: (target) => _loadPage(target),
                    ),
                    createButton: _isSignedIn
                        ? ListingCreateButton(
                            key: const ValueKey('new_pool_fab'),
                            label: 'New Pool',
                            onPressed: _openCreatePoolSheet,
                          )
                        : null,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Native Pool reader screen displaying the pool's DText description and its
/// ordered post pages (opening directly into [PostViewerScreen] in exact comic
/// reading order).
class PoolDetailScreen extends StatefulWidget {
  const PoolDetailScreen({
    super.key,
    required this.initialPool,
    required this.accountRepository,
    required this.settingsRepository,
    required this.apiClient,
    this.imageCacheService,
    this.onSearchTagQuery,
    this.onOpenUserName,
    this.onOpenPostId,
    this.onOpenWiki,
    this.permissions,
  });

  final PoolSummary initialPool;
  final AccountRepository accountRepository;
  final SettingsRepository settingsRepository;
  final E621ApiClient apiClient;
  final ImageCacheService? imageCacheService;
  final void Function(String query)? onSearchTagQuery;
  final void Function(String userName)? onOpenUserName;
  final void Function(int postId)? onOpenPostId;
  final void Function(String title)? onOpenWiki;
  final UserPermissions? permissions;

  @override
  State<PoolDetailScreen> createState() => _PoolDetailScreenState();
}

class _PoolDetailScreenState extends State<PoolDetailScreen>
    with AppScrollToTopStateMixin {
  static const int _chunkSize = 40;
  late final String _heroPrefix =
      'pool_${widget.initialPool.id}_${identityHashCode(this)}';

  final _filterController = TextEditingController();
  late PoolSummary _pool;
  late final ListingPagePreloader<
    ({List<PostSummary> posts, Map<int, int> pageNumbers})
  >
  _preloader = ListingPagePreloader(
    settingsRepository: widget.settingsRepository,
    imageCacheService: widget.imageCacheService,
  );
  List<PostSummary> _posts = const [];
  Map<int, int> _postPageNumbers = const {};
  final Set<int> _removingPostIds = <int>{};
  bool _isLoadingPosts = true;
  String? _error;
  int _page = 1;
  String _activeFilter = '';
  bool _hasNextFilteredPage = false;
  CancelToken? _cancelToken;
  CancelToken? _prefetchCancelToken;
  String? _lastAccountKey;

  String? _accountSignature(AccountRepository repo) {
    final account = repo.activeAccount;
    if (account == null) return null;
    return '${account.id}|${account.host}|${account.isAnonymous}|${account.username ?? ''}';
  }

  bool get _isSignedIn =>
      widget.accountRepository.activeAccount?.isAnonymous == false;

  bool get _isFiltering => _activeFilter.isNotEmpty;

  int get _totalPages => _pool.postIds.isEmpty
      ? 1
      : ((_pool.postIds.length - 1) ~/ _chunkSize) + 1;

  bool get _canGoNextPage =>
      _isFiltering ? _hasNextFilteredPage : _page < _totalPages;

  String _scopeKeyFor(SiteAccount account) =>
      '${account.id}|pool_${_pool.id}|${_pool.postIds.length}|filter:$_activeFilter';

  List<String> _gridUrlsFor(List<PostSummary> posts) {
    final res = _preloader.effectiveGridResolution;
    return [
      for (final p in posts)
        if (p.thumbnailUrlFor(res) != null) p.thumbnailUrlFor(res)!,
    ];
  }

  List<String> _viewerUrlsFor(List<PostSummary> posts) {
    final viewerRes = _preloader.effectiveViewerResolution;
    final gridRes = _preloader.effectiveGridResolution;
    if (viewerRes == gridRes) return const [];
    return [
      for (final p in posts)
        if (!p.isVideo && !p.isSwf)
          if (p.viewerUrlFor(viewerRes) != null &&
              p.viewerUrlFor(viewerRes) != p.thumbnailUrlFor(gridRes))
            p.viewerUrlFor(viewerRes)!,
    ];
  }

  @override
  void initState() {
    super.initState();
    _pool = widget.initialPool;
    _lastAccountKey = _accountSignature(widget.accountRepository);
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadPoolPosts(1);
  }

  @override
  void didUpdateWidget(covariant PoolDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accountRepository != widget.accountRepository) {
      oldWidget.accountRepository.removeListener(_handleAccountChanged);
      widget.accountRepository.addListener(_handleAccountChanged);
      _handleAccountChanged();
    }
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_handleAccountChanged);
    _cancelToken?.cancel('Disposed');
    _prefetchCancelToken?.cancel('Disposed');
    _preloader.dispose();
    _filterController.dispose();
    super.dispose();
  }

  void _handleAccountChanged() {
    final nextKey = _accountSignature(widget.accountRepository);
    if (nextKey == _lastAccountKey) return;
    _lastAccountKey = nextKey;
    _preloader.clear();
    _loadPoolPosts(1, forceRefreshPool: true);
  }

  Future<
    PrefetchedPageResult<({List<PostSummary> posts, Map<int, int> pageNumbers})>
  >
  _fetchPoolPage({
    required SiteAccount account,
    required int page,
    required String filterQuery,
    required CancelToken token,
  }) async {
    if (filterQuery.isNotEmpty) {
      final tags = 'pool:${_pool.id} $filterQuery';
      final fetched = await widget.apiClient.fetchPosts(
        account: account,
        tags: tags,
        page: '$page',
        limit: _chunkSize,
        cancelToken: token,
      );
      final visible = fetched
          .where((p) => p.isVisibleInPublicFeed)
          .toList(growable: false);
      final pageNumbers = <int, int>{};
      for (final post in visible) {
        final idx = _pool.postIds.indexOf(post.id);
        if (idx >= 0) {
          pageNumbers[post.id] = idx + 1;
        }
      }
      return PrefetchedPageResult(
        data: (posts: visible, pageNumbers: pageNumbers),
        hasNextPage: fetched.length >= _chunkSize,
        imageUrls: _gridUrlsFor(visible),
        viewerImageUrls: _viewerUrlsFor(visible),
      );
    }

    final start = (page - 1) * _chunkSize;
    final end = (start + _chunkSize).clamp(0, _pool.postIds.length);
    final slice = start < _pool.postIds.length
        ? _pool.postIds.sublist(start, end)
        : const <int>[];

    if (slice.isEmpty) {
      return const PrefetchedPageResult(
        data: (posts: <PostSummary>[], pageNumbers: <int, int>{}),
        hasNextPage: false,
      );
    }

    final fetched = await widget.apiClient.fetchPostsByIdsExtended(
      account: account,
      ids: slice,
      cancelToken: token,
    );
    final byId = {for (final p in fetched) p.id: p};
    final ordered = <PostSummary>[];
    final pageNumbers = <int, int>{};
    for (var i = 0; i < slice.length; i++) {
      final id = slice[i];
      final post = byId[id];
      if (post != null && post.isVisibleInPublicFeed) {
        ordered.add(post);
        pageNumbers[post.id] = start + i + 1;
      }
    }
    return PrefetchedPageResult(
      data: (posts: ordered, pageNumbers: pageNumbers),
      hasNextPage: page < _totalPages,
      imageUrls: _gridUrlsFor(ordered),
      viewerImageUrls: _viewerUrlsFor(ordered),
    );
  }

  void _triggerPoolPostPrefetch(
    SiteAccount account,
    int page,
    List<PostSummary> ordered,
    String scopeKey,
    bool hasNextPage,
    String filterQuery,
  ) {
    PostViewCache.instance.putPool(account, _toPoolDetailItem(_pool));
    _prefetchCancelToken?.cancel('NewPoolPage');
    final prefetchToken = CancelToken();
    _prefetchCancelToken = prefetchToken;
    unawaited(
      PostViewPrefetcher(widget.apiClient).prefetchForPosts(
        account: account,
        posts: ordered,
        canApprovePosts: widget.permissions?.canApprovePosts == true,
        includeComments: true,
        cancelToken: prefetchToken,
      ),
    );
    _preloader.schedulePrefetch(
      currentPage: page,
      scopeKey: scopeKey,
      hasNextPage: hasNextPage,
      maxPage: filterQuery.isNotEmpty ? 750 : _totalPages,
      currentImageUrls: _gridUrlsFor(ordered),
      currentViewerImageUrls: _viewerUrlsFor(ordered),
      fetchPage: (targetPage, token) => _fetchPoolPage(
        account: account,
        page: targetPage,
        filterQuery: filterQuery,
        token: token,
      ),
    );
  }

  void _applyFilter(String rawQuery) {
    final nextFilter = rawQuery.trim();
    setState(() {
      _activeFilter = nextFilter;
    });
    _loadPoolPosts(1);
  }

  Future<void> _loadPoolPosts(int page, {bool forceRefreshPool = false}) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) return;
    final filterQuery = _activeFilter;

    if (forceRefreshPool) {
      _preloader.clear();
    } else if (filterQuery.isNotEmpty || _pool.postIds.isNotEmpty) {
      final scopeKey = _scopeKeyFor(account);
      _preloader.ensureScope(scopeKey);
      final cached = _preloader.getCached(page, scopeKey: scopeKey);
      if (cached != null) {
        _cancelToken?.cancel('Restored cached pool chunk $page');
        setState(() {
          _page = page;
          _posts = cached.data.posts;
          _postPageNumbers = cached.data.pageNumbers;
          _hasNextFilteredPage = filterQuery.isNotEmpty && cached.hasNextPage;
          _error = null;
          _isLoadingPosts = false;
        });
        _triggerPoolPostPrefetch(
          account,
          page,
          cached.data.posts,
          scopeKey,
          cached.hasNextPage,
          filterQuery,
        );
        return;
      }
    }

    _preloader.cancelPrefetch();
    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isLoadingPosts = true;
      _error = null;
      _page = page;
    });

    try {
      // Refresh pool details if post_ids weren't populated yet or after mutation.
      if (filterQuery.isEmpty &&
          (forceRefreshPool || _pool.postIds.isEmpty) &&
          _pool.id > 0) {
        final fresh = await widget.apiClient.fetchPool(
          account: account,
          poolId: _pool.id,
          cancelToken: token,
        );
        if (!mounted || token.isCancelled) return;
        _pool = fresh;
      }

      final scopeKey = _scopeKeyFor(account);
      _preloader.ensureScope(scopeKey);
      final result = await _fetchPoolPage(
        account: account,
        page: page,
        filterQuery: filterQuery,
        token: token,
      );
      if (!mounted || token.isCancelled) return;
      _preloader.put(page, result, scopeKey: scopeKey);
      setState(() {
        _posts = result.data.posts;
        _postPageNumbers = result.data.pageNumbers;
        _hasNextFilteredPage = filterQuery.isNotEmpty && result.hasNextPage;
        _isLoadingPosts = false;
      });
      _triggerPoolPostPrefetch(
        account,
        page,
        result.data.posts,
        scopeKey,
        result.hasNextPage,
        filterQuery,
      );
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = error.message;
        _isLoadingPosts = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = '$error';
        _isLoadingPosts = false;
      });
    }
  }

  PoolDetailItem _toPoolDetailItem(PoolSummary pool) => PoolDetailItem(
    id: pool.id,
    name: pool.name,
    description: pool.description,
    category: pool.category,
    isActive: pool.isActive,
    postIds: pool.postIds,
    postCount: pool.effectivePostCount,
    creatorName: pool.creatorName,
    createdAt: pool.createdAt,
    updatedAt: pool.updatedAt,
  );

  PoolSummary _toPoolSummary(PoolDetailItem pool) => PoolSummary(
    id: pool.id,
    name: pool.name,
    description: pool.description,
    category: pool.category,
    isActive: pool.isActive,
    postIds: pool.postIds,
    postCount: pool.totalPages,
    creatorName: pool.creatorName ?? _pool.creatorName,
    createdAt: pool.createdAt ?? _pool.createdAt,
    updatedAt: pool.updatedAt ?? _pool.updatedAt,
  );

  Future<void> _openEditPoolSheet() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;

    final result = await showPoolEditorSheet(
      context: context,
      apiClient: widget.apiClient,
      account: account,
      existingPool: _toPoolDetailItem(_pool),
      isStaff: widget.permissions?.isStaff == true,
    );
    if (!mounted || result == null) return;
    if (result.deleted) {
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(
          SnackBar(content: Text('Deleted pool "${_pool.displayName}".')),
        );
      Navigator.of(context).pop(true);
      return;
    }
    if (result.pool != null) {
      setState(() {
        _pool = _toPoolSummary(result.pool!);
      });
      await _loadPoolPosts(1, forceRefreshPool: true);
    }
  }

  Future<void> _openPoolHistorySheet() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || _pool.id <= 0) return;

    final reverted = await showPoolVersionsSheet(
      context: context,
      apiClient: widget.apiClient,
      account: account,
      poolId: _pool.id,
      poolName: _pool.displayName,
    );
    if (reverted == true && mounted) {
      await _loadPoolPosts(1, forceRefreshPool: true);
    }
  }

  Future<void> _removePostFromPool(PostSummary post) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null ||
        account.isAnonymous ||
        _removingPostIds.contains(post.id)) {
      return;
    }

    final confirmed = await confirmExpressiveActionDialog(
      context: context,
      title: 'Remove post from pool?',
      message: 'Remove Post #${post.id} from "${_pool.displayName}"?',
      confirmLabel: 'Remove',
      icon: Icons.remove_circle_outline_rounded,
      isDestructive: true,
      confirmKey: ValueKey('pool_remove_post_confirm_${post.id}'),
    );
    if (!confirmed || !mounted) return;

    setState(() => _removingPostIds.add(post.id));
    try {
      await SetsAndPoolsApi(
        widget.apiClient,
      ).removePostFromPool(account: account, postId: post.id, poolId: _pool.id);
      if (!mounted) return;
      final remainingIds = _pool.postIds
          .where((id) => id != post.id)
          .toList(growable: false);
      setState(() {
        _removingPostIds.remove(post.id);
        _posts = _posts.where((p) => p.id != post.id).toList(growable: false);
        _pool = PoolSummary(
          id: _pool.id,
          name: _pool.name,
          description: _pool.description,
          category: _pool.category,
          isActive: _pool.isActive,
          postIds: remainingIds,
          postCount: remainingIds.length,
          creatorName: _pool.creatorName,
          createdAt: _pool.createdAt,
          updatedAt: _pool.updatedAt,
        );
      });
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(
          SnackBar(content: Text('Removed Post #${post.id} from pool.')),
        );
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _removingPostIds.remove(post.id));
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(error.message)));
    } catch (error) {
      if (!mounted) return;
      setState(() => _removingPostIds.remove(post.id));
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  Future<void> _openNestedPool(int poolId) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AppDrawerHostScope.wrap(
          context,
          PoolDetailScreen(
            initialPool: PoolSummary(id: poolId, name: 'Pool #$poolId'),
            accountRepository: widget.accountRepository,
            settingsRepository: widget.settingsRepository,
            apiClient: widget.apiClient,
            imageCacheService: widget.imageCacheService,
            onSearchTagQuery: widget.onSearchTagQuery,
            onOpenUserName: widget.onOpenUserName,
            onOpenPostId: widget.onOpenPostId,
            onOpenWiki: widget.onOpenWiki,
            permissions: widget.permissions,
          ),
        ),
      ),
    );
  }

  Future<void> _copyPoolLink() async {
    final host =
        widget.accountRepository.activeAccount?.host ?? 'https://e926.net';
    final url = '$host/pools/${_pool.id}';
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text('Copied pool #${_pool.id} link.')));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final host =
        widget.accountRepository.activeAccount?.host ?? 'https://e926.net';
    final dockActions = <Widget>[
      if (_isSignedIn && _pool.id > 0)
        IconButton(
          key: const ValueKey('pool_edit_button'),
          tooltip: 'Edit pool',
          onPressed: _openEditPoolSheet,
          icon: const Icon(Icons.edit_outlined),
        ),
      if (_pool.id > 0)
        IconButton(
          key: const ValueKey('pool_history_button'),
          tooltip: 'Pool history',
          onPressed: _openPoolHistorySheet,
          icon: const Icon(Icons.history_rounded),
        ),
      if (_pool.id > 0)
        IconButton(
          key: const ValueKey('pool_copy_link_button'),
          tooltip: 'Copy pool link',
          onPressed: _copyPoolLink,
          icon: const Icon(Icons.link_rounded),
        ),
      IconButton(
        key: const ValueKey('pool_detail_refresh_button'),
        tooltip: 'Refresh',
        onPressed: _isLoadingPosts
            ? null
            : () => _loadPoolPosts(_page, forceRefreshPool: !_isFiltering),
        icon: const Icon(Icons.refresh_rounded),
      ),
    ];
    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: true,
      hasTopRow: true,
      hasFilterStrip: false,
    );

    final dpr = MediaQuery.devicePixelRatioOf(context);
    final gridThumbCacheWidth = (190 * dpr).round().clamp(256, 640);

    return Scaffold(
      key: ValueKey('pool_detail_${_pool.id}'),
      appBar: AppBar(title: Text(_pool.displayName)),
      body: Stack(
        children: [
          Positioned.fill(
            child: RefreshIndicator(
              onRefresh: () =>
                  _loadPoolPosts(_page, forceRefreshPool: !_isFiltering),
              child: CustomScrollView(
                controller: primaryScrollController,
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_pool.creatorName != null &&
                              _pool.creatorName!.trim().isNotEmpty &&
                              widget.onOpenUserName != null) ...[
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                ActionChip(
                                  key: ValueKey(
                                    'pool_detail_creator_${_pool.id}',
                                  ),
                                  avatar: const Icon(
                                    Icons.person_outline_rounded,
                                    size: 16,
                                  ),
                                  label: Text(
                                    'By ${_pool.creatorName!.trim()}',
                                  ),
                                  onPressed: () => widget.onOpenUserName!(
                                    _pool.creatorName!.trim(),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                          ],
                          if (_pool.description.trim().isNotEmpty) ...[
                            Card(
                              elevation: 0,
                              margin: EdgeInsets.zero,
                              color: colors.surfaceContainerLow,
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: DTextView(
                                  text: _pool.description,
                                  baseHost: host,
                                  onOpenPoolId: _openNestedPool,
                                  onOpenPostId: widget.onOpenPostId,
                                  onOpenWiki: widget.onOpenWiki,
                                  onOpenTagSearch:
                                      widget.onSearchTagQuery == null
                                      ? null
                                      : (query) {
                                          Navigator.of(context)
                                              .popUntil((r) => r.isFirst);
                                          widget.onSearchTagQuery!(query);
                                        },
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                          ],
                          AppSectionHeader(
                            title: _isFiltering
                                ? 'Matching posts (${_posts.length})'
                                : 'Pages (${_pool.effectivePostCount})',
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_isLoadingPosts && _posts.isEmpty)
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(12, 8, 12, bottomClearance),
                      sliver: const SliverToBoxAdapter(
                        child: ExpressiveGridSkeleton(
                          itemCount: 8,
                          padding: EdgeInsets.zero,
                        ),
                      ),
                    )
                  else if (_error != null)
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(12, 24, 12, bottomClearance),
                      sliver: SliverToBoxAdapter(
                        child: Center(
                          child: ExpressiveErrorCard(
                            message: _error!,
                            onRetry: () => _loadPoolPosts(_page),
                          ),
                        ),
                      ),
                    )
                  else if (_posts.isEmpty)
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(12, 32, 12, bottomClearance),
                      sliver: SliverToBoxAdapter(
                        child: Center(
                          child: ExpressiveEmptyState(
                            icon: _isFiltering
                                ? Icons.search_off_rounded
                                : Icons.collections_outlined,
                            title: _isFiltering
                                ? 'No posts match "$_activeFilter" in this pool.'
                                : 'No visible posts in this pool.',
                          ),
                        ),
                      ),
                    )
                  else
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(12, 0, 12, bottomClearance),
                      sliver: SliverGrid(
                        gridDelegate:
                            const SliverGridDelegateWithMaxCrossAxisExtent(
                              maxCrossAxisExtent: 190,
                              mainAxisSpacing: 8,
                              crossAxisSpacing: 8,
                              childAspectRatio: 0.82,
                            ),
                        delegate: SliverChildBuilderDelegate(
                          (context, index) {
                            final post = _posts[index];
                            final pageNum = _postPageNumbers[post.id];
                            final url =
                                post.preferredThumbnailUrl ??
                                post.sampleUrl ??
                                post.fileUrl;
                            return InkWell(
                              key: ValueKey('pool_post_${post.id}'),
                              borderRadius: BorderRadius.circular(12),
                              onTap: () {
                                Navigator.of(context).push(
                                  PostViewerScreen.buildRoute(
                                    builder: (_) => PostViewerScreen(
                                      posts: _posts,
                                      initialIndex: index,
                                      accountRepository:
                                          widget.accountRepository,
                                      settingsRepository:
                                          widget.settingsRepository,
                                      apiClient: widget.apiClient,
                                      heroTagPrefix: _heroPrefix,
                                      onTagSelected:
                                          widget.onSearchTagQuery == null
                                          ? null
                                          : (tag) {
                                              Navigator.of(context)
                                                  .popUntil((r) => r.isFirst);
                                              widget.onSearchTagQuery!(tag);
                                            },
                                    ),
                                  ),
                                );
                              },
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(12),
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    if (url != null)
                                      (!post.isVideo && !post.isSwf)
                                          ? Hero(
                                              tag:
                                                  '${_heroPrefix}_post_${post.id}',
                                              createRectTween: (b, e) =>
                                                  MaterialRectArcTween(
                                                    begin: b,
                                                    end: e,
                                                  ),
                                              child: CachedPostImage(
                                                url: url,
                                                fit: BoxFit.cover,
                                                cacheWidth: gridThumbCacheWidth,
                                                cacheService:
                                                    widget.imageCacheService,
                                              ),
                                            )
                                          : CachedPostImage(
                                              url: url,
                                              fit: BoxFit.cover,
                                              cacheWidth: gridThumbCacheWidth,
                                              cacheService:
                                                  widget.imageCacheService,
                                            )
                                    else
                                      Container(
                                        color: colors.surfaceContainerHighest,
                                        child: const Icon(Icons.image_outlined),
                                      ),
                                    if (pageNum != null)
                                      Positioned(
                                        left: 8,
                                        top: 8,
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            color: colors.inverseSurface
                                                .withValues(alpha: 0.88),
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                          ),
                                          child: Text(
                                            '#$pageNum',
                                            style: theme.textTheme.labelSmall
                                                ?.copyWith(
                                                  color:
                                                      colors.onInverseSurface,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                          ),
                                        ),
                                      ),
                                    if (_isSignedIn)
                                      Positioned(
                                        right: 0,
                                        top: 0,
                                        child: Material(
                                          type: MaterialType.transparency,
                                          child: InkWell(
                                            key: ValueKey(
                                              'pool_remove_post_${post.id}',
                                            ),
                                            customBorder: const CircleBorder(),
                                            onTap:
                                                _removingPostIds.contains(
                                                  post.id,
                                                )
                                                ? null
                                                : () =>
                                                      _removePostFromPool(post),
                                            child: SizedBox(
                                              width: 44,
                                              height: 44,
                                              child: Tooltip(
                                                message: 'Remove from pool',
                                                child: Center(
                                                  child: DecoratedBox(
                                                    decoration: BoxDecoration(
                                                      color: colors
                                                          .inverseSurface
                                                          .withValues(
                                                            alpha: 0.88,
                                                          ),
                                                      shape: BoxShape.circle,
                                                    ),
                                                    child: Padding(
                                                      padding:
                                                          const EdgeInsets.all(
                                                            4,
                                                          ),
                                                      child:
                                                          _removingPostIds
                                                              .contains(post.id)
                                                          ? SizedBox(
                                                              width: 16,
                                                              height: 16,
                                                              child: CircularProgressIndicator(
                                                                strokeWidth: 2,
                                                                color: colors
                                                                    .onInverseSurface,
                                                              ),
                                                            )
                                                          : Icon(
                                                              Icons
                                                                  .close_rounded,
                                                              size: 16,
                                                              color: colors
                                                                  .onInverseSurface,
                                                            ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            );
                          },
                          childCount: _posts.length,
                          addAutomaticKeepAlives: false,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (_isLoadingPosts && _posts.isNotEmpty)
            const Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: LinearProgressIndicator(minHeight: 2),
            ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: ListingBottomSearchDock(
              searchBarKey: const ValueKey('pool_detail_filter_input'),
              controller: _filterController,
              hintText: 'Filter posts in this pool…',
              onSubmitted: _applyFilter,
              onClear: () => _applyFilter(''),
              trailingActions: dockActions,
              pager: ListingPagerBar(
                page: _page,
                maxPage: _isFiltering ? 750 : _totalPages,
                canGoPrevious: _page > 1 && !_isLoadingPosts,
                canGoNext: _canGoNextPage && !_isLoadingPosts,
                isLoading: _isLoadingPosts,
                onPrevious: () => _loadPoolPosts(_page - 1),
                onNext: () => _loadPoolPosts(_page + 1),
                onJumpToPage: (target) => _loadPoolPosts(target),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
