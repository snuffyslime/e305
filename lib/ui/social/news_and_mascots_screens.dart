import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/cache/image_cache_service.dart';
import '../../data/cache/listing_page_preloader.dart';
import '../../data/security/network_security.dart';
import '../../data/social/tickets_news_mascots_api.dart';
import '../listings/listing_scaffold_widgets.dart';
import '../widgets/cached_post_image.dart';
import '../widgets/dtext_view.dart';
import '../widgets/expressive_ui.dart';

/// Parses an e621/e926 mascot hex color string (such as `#012e56`, `012e56`,
/// `#abc`, or `#80012e56`) into a Flutter [Color], returning `null` when
/// empty or malformed.
Color? parseMascotColor(String? raw) {
  final argb = MascotItem.parseHexColorArgb(raw);
  return argb == null ? null : Color(argb);
}

/// Sleek dismissible Material 3 Expressive banner highlighting the latest
/// official [NewsUpdateItem] announcement with full DText rendering.
class SiteNewsBanner extends StatelessWidget {
  const SiteNewsBanner({
    super.key,
    required this.newsUpdate,
    required this.onDismiss,
    this.onOpenAllNews,
    this.baseHost = 'https://e926.net',
    this.onOpenUrl,
    this.onOpenTagSearch,
    this.onOpenWiki,
    this.onOpenPostId,
    this.onOpenPoolId,
    this.onOpenTopicId,
  });

  final NewsUpdateItem newsUpdate;
  final VoidCallback onDismiss;
  final VoidCallback? onOpenAllNews;
  final String baseHost;
  final Future<bool> Function(Uri uri)? onOpenUrl;
  final void Function(String query)? onOpenTagSearch;
  final void Function(String title)? onOpenWiki;
  final void Function(int postId)? onOpenPostId;
  final void Function(int poolId)? onOpenPoolId;
  final void Function(int topicId)? onOpenTopicId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final borderSide = isAmoledDarkTheme(context)
        ? amoledHairlineBorderSide(context)
        : BorderSide(color: colors.secondary.withValues(alpha: 0.25));

    return Card(
      key: ValueKey('site_news_banner_${newsUpdate.id}'),
      elevation: 0,
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      color: colors.secondaryContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: borderSide,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: colors.secondary.withValues(alpha: 0.16),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.campaign_rounded,
                    size: 18,
                    color: colors.onSecondaryContainer,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        'Site News',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: colors.onSecondaryContainer,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (newsUpdate.createdAt != null)
                        Text(
                          _formatDateShort(newsUpdate.createdAt!),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSecondaryContainer.withValues(
                              alpha: 0.8,
                            ),
                          ),
                        ),
                      if (onOpenAllNews != null)
                        TextButton(
                          key: const ValueKey('site_news_banner_all_news'),
                          style: TextButton.styleFrom(
                            foregroundColor: colors.onSecondaryContainer,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                          ),
                          onPressed: onOpenAllNews,
                          child: const Text(
                            'All news',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  key: const ValueKey('site_news_banner_dismiss'),
                  tooltip: 'Dismiss news banner',
                  color: colors.onSecondaryContainer,
                  onPressed: onDismiss,
                  icon: const Icon(Icons.close_rounded, size: 20),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: DTextView(
                text: newsUpdate.message,
                baseHost: baseHost,
                textStyle: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSecondaryContainer,
                ),
                onOpenUrl: onOpenUrl,
                onOpenTagSearch: onOpenTagSearch,
                onOpenWiki: onOpenWiki,
                onOpenPostId: onOpenPostId,
                onOpenPoolId: onOpenPoolId,
                onOpenTopicId: onOpenTopicId,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Chronological feed of all official e621/e926 site announcements
/// (`GET /news_updates.json`) rendered natively with [DTextView].
class NewsUpdatesScreen extends StatefulWidget {
  const NewsUpdatesScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.onOpenUrl,
    this.onOpenTagSearch,
    this.onOpenWiki,
    this.onOpenPostId,
    this.onOpenPoolId,
    this.onOpenTopicId,
    this.onOpenUserName,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final Future<bool> Function(Uri uri)? onOpenUrl;
  final void Function(String query)? onOpenTagSearch;
  final void Function(String title)? onOpenWiki;
  final void Function(int postId)? onOpenPostId;
  final void Function(int poolId)? onOpenPoolId;
  final void Function(int topicId)? onOpenTopicId;
  final void Function(String userName)? onOpenUserName;

  @override
  State<NewsUpdatesScreen> createState() => _NewsUpdatesScreenState();
}

class _NewsUpdatesScreenState extends State<NewsUpdatesScreen>
    with AppScrollToTopStateMixin {
  final _searchController = TextEditingController();
  final _preloader = ListingPagePreloader<List<NewsUpdateItem>>();
  CancelToken? _cancelToken;

  List<NewsUpdateItem> _updates = const [];
  final Map<int, List<NewsUpdateItem>> _pageCache = {};
  bool _isLoading = true;
  bool _isScanningSearch = false;
  String? _error;
  int _page = 1;
  bool _hasNextPage = false;
  String _searchQuery = '';
  String? _lastAccountKey;

  static const int _pageSize = 25;
  static const int _maxSearchScanPages = 5;

  TicketsNewsMascotsApi get _api => TicketsNewsMascotsApi(widget.apiClient);

  bool get _isSearching => _searchQuery.trim().isNotEmpty;

  String _scopeKeyFor(SiteAccount account) => account.id;

  @override
  void initState() {
    super.initState();
    _lastAccountKey = _accountSignature(widget.accountRepository);
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadPage(1);
  }

  @override
  void didUpdateWidget(covariant NewsUpdatesScreen oldWidget) {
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
    _preloader.clear();
    _pageCache.clear();
    _loadPage(1, forceRefresh: true);
  }

  bool _matchesQuery(NewsUpdateItem item, String normalizedQuery) {
    if (normalizedQuery.isEmpty) return true;
    if (item.message.toLowerCase().contains(normalizedQuery)) return true;
    final creator = item.creatorName;
    if (creator != null && creator.toLowerCase().contains(normalizedQuery)) {
      return true;
    }
    return false;
  }

  List<NewsUpdateItem> _allCachedUpdates() {
    if (_pageCache.isEmpty) return _updates;
    final sortedPages = _pageCache.keys.toList()..sort();
    final seenIds = <int>{};
    final combined = <NewsUpdateItem>[];
    for (final p in sortedPages) {
      for (final item in _pageCache[p]!) {
        if (item.id <= 0 || seenIds.add(item.id)) {
          combined.add(item);
        }
      }
    }
    return combined;
  }

  List<NewsUpdateItem> get _visibleUpdates {
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return _updates;
    return [
      for (final item in _allCachedUpdates())
        if (_matchesQuery(item, q)) item,
    ];
  }

  void _schedulePrefetch({
    required SiteAccount account,
    required int page,
    required String scopeKey,
    required bool hasNextPage,
  }) {
    _preloader.schedulePrefetch(
      currentPage: page,
      scopeKey: scopeKey,
      hasNextPage: hasNextPage,
      fetchPage: (targetPage, token) async {
        final results = await _api.fetchNewsUpdates(
          account: account,
          page: targetPage,
          limit: _pageSize,
          cancelToken: token,
        );
        if (!token.isCancelled &&
            mounted &&
            widget.accountRepository.activeAccount?.id == account.id) {
          _pageCache[targetPage] = results;
        }
        return PrefetchedPageResult(
          data: results,
          hasNextPage: results.length >= _pageSize,
        );
      },
    );
  }

  Future<void> _loadPage(int page, {bool forceRefresh = false}) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) {
      _preloader.clear();
      if (mounted) {
        setState(() {
          _updates = const [];
          _pageCache.clear();
          _isLoading = false;
          _isScanningSearch = false;
          _error = null;
          _hasNextPage = false;
        });
      }
      return;
    }

    final scopeKey = _scopeKeyFor(account);
    _preloader.ensureScope(scopeKey);
    if (forceRefresh) {
      _preloader.clear();
      _pageCache.clear();
    } else {
      final cached = _preloader.getCached(page, scopeKey: scopeKey);
      if (cached != null) {
        _cancelToken?.cancel('Restored cached news page $page');
        _pageCache[page] = cached.data;
        setState(() {
          _page = page;
          _updates = cached.data;
          _hasNextPage = cached.hasNextPage;
          _isLoading = false;
          _error = null;
        });
        _schedulePrefetch(
          account: account,
          page: page,
          scopeKey: scopeKey,
          hasNextPage: cached.hasNextPage,
        );
        return;
      }
      if (_pageCache.containsKey(page)) {
        final cachedList = _pageCache[page]!;
        final hasNextPage = cachedList.length >= _pageSize;
        _preloader.put(
          page,
          PrefetchedPageResult(data: cachedList, hasNextPage: hasNextPage),
          scopeKey: scopeKey,
        );
        _cancelToken?.cancel('Restored cached news page $page');
        setState(() {
          _page = page;
          _updates = cachedList;
          _hasNextPage = hasNextPage;
          _isLoading = false;
          _error = null;
        });
        _schedulePrefetch(
          account: account,
          page: page,
          scopeKey: scopeKey,
          hasNextPage: hasNextPage,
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
      _isScanningSearch = false;
      _error = null;
      _page = page;
    });

    try {
      final results = await _api.fetchNewsUpdates(
        account: account,
        page: page,
        limit: _pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      final hasNextPage = results.length >= _pageSize;
      _pageCache[page] = results;
      _preloader.put(
        page,
        PrefetchedPageResult(data: results, hasNextPage: hasNextPage),
        scopeKey: scopeKey,
      );
      setState(() {
        _updates = results;
        _hasNextPage = hasNextPage;
        _isLoading = false;
      });
      _schedulePrefetch(
        account: account,
        page: page,
        scopeKey: scopeKey,
        hasNextPage: hasNextPage,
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

  Future<void> _submitSearch(String rawQuery) async {
    final trimmed = rawQuery.trim();
    if (_searchQuery != rawQuery) {
      setState(() => _searchQuery = rawQuery);
    }
    if (trimmed.isEmpty) return;

    final account = widget.accountRepository.activeAccount;
    if (account == null) return;

    final normalized = trimmed.toLowerCase();
    // If we already have plenty of matches in cached pages, no extra scan needed.
    final currentMatches = _allCachedUpdates()
        .where((item) => _matchesQuery(item, normalized))
        .length;
    if (currentMatches >= 5) return;

    // Check if an already-loaded page returned fewer than _pageSize items
    // (meaning the server has no more pages).
    var reachedEnd = false;
    final pagesToScan = <int>[];
    for (var p = 1; p <= _maxSearchScanPages; p++) {
      final cached = _pageCache[p];
      if (cached != null) {
        if (cached.length < _pageSize) {
          reachedEnd = true;
          break;
        }
      } else {
        pagesToScan.add(p);
      }
    }
    if (reachedEnd || pagesToScan.isEmpty) return;

    _cancelToken?.cancel('Search scan');
    final token = CancelToken();
    _cancelToken = token;

    setState(() => _isScanningSearch = true);
    try {
      for (final p in pagesToScan) {
        if (!mounted || token.isCancelled) return;
        final results = await _api.fetchNewsUpdates(
          account: account,
          page: p,
          limit: _pageSize,
          cancelToken: token,
        );
        if (!mounted || token.isCancelled) return;
        _pageCache[p] = results;
        _preloader.put(
          p,
          PrefetchedPageResult(
            data: results,
            hasNextPage: results.length >= _pageSize,
          ),
          scopeKey: _scopeKeyFor(account),
        );
        if (p == _page) {
          _updates = results;
          _hasNextPage = results.length >= _pageSize;
        }
        setState(() {});
        final totalMatches = _allCachedUpdates()
            .where((item) => _matchesQuery(item, normalized))
            .length;
        if (results.length < _pageSize || totalMatches >= 5) {
          break;
        }
      }
    } catch (_) {
      // Keep already-cached matches visible if background page scan fails.
    } finally {
      if (mounted && !token.isCancelled) {
        setState(() => _isScanningSearch = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final baseHost =
        widget.accountRepository.activeAccount?.host ?? 'https://e926.net';
    final visible = _visibleUpdates;
    final showPager = !_isSearching;
    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: true,
      hasTopRow: showPager,
      hasFilterStrip: false,
    );

    return Scaffold(
      key: const ValueKey('news_updates_screen'),
      appBar: AppBar(title: const Text('Site News')),
      body: Stack(
        children: [
          Positioned.fill(
            child: ListingStateBody(
              isLoading: _isLoading,
              isEmpty: visible.isEmpty && !_isScanningSearch,
              error: _error,
              emptyLabel: _isSearching
                  ? 'No announcements match "${_searchQuery.trim()}".'
                  : 'No site announcements found.',
              onRetry: () => _loadPage(_page, forceRefresh: true),
              child: RefreshIndicator(
                onRefresh: () => _loadPage(_page, forceRefresh: true),
                child: ListView.separated(
                  controller: primaryScrollController,
                  padding: EdgeInsets.fromLTRB(12, 12, 12, bottomClearance),
                  itemCount: visible.length + (_isScanningSearch ? 1 : 0),
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    if (index >= visible.length) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            const SizedBox(width: 12),
                            Flexible(
                              child: Text(
                                'Searching earlier announcements…',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    }
                    final item = visible[index];
                    final isLatest = !_isSearching && _page == 1 && index == 0;
                    final cardSide = isAmoledDarkTheme(context)
                        ? amoledHairlineBorderSide(context)
                        : BorderSide(
                            color: isLatest
                                ? colors.secondary.withValues(alpha: 0.35)
                                : colors.outlineVariant.withValues(alpha: 0.4),
                          );
                    return Card(
                      key: ValueKey('news_update_card_${item.id}'),
                      elevation: 0,
                      margin: EdgeInsets.zero,
                      color: isLatest
                          ? colors.secondaryContainer.withValues(alpha: 0.45)
                          : colors.surfaceContainerLow,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                        side: cardSide,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Icon(
                                    Icons.campaign_outlined,
                                    size: 18,
                                    color: isLatest
                                        ? colors.secondary
                                        : colors.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Wrap(
                                    spacing: 8,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      if (isLatest)
                                        AppStatusPill(
                                          label: 'Latest',
                                          backgroundColor: colors.secondary,
                                          foregroundColor: colors.onSecondary,
                                        ),
                                      if (item.creatorName != null &&
                                          item.creatorName!.trim().isNotEmpty &&
                                          widget.onOpenUserName != null)
                                        InkWell(
                                          key: ValueKey(
                                            'news_creator_${item.id}',
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                          onTap: () => widget.onOpenUserName!(
                                            item.creatorName!.trim(),
                                          ),
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 2,
                                              vertical: 2,
                                            ),
                                            child: Text(
                                              'Posted by ${item.creatorName}',
                                              style: theme.textTheme.labelMedium
                                                  ?.copyWith(
                                                    color: colors.primary,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                            ),
                                          ),
                                        )
                                      else
                                        Text(
                                          item.creatorName != null
                                              ? 'Posted by ${item.creatorName}'
                                              : 'Announcement #${item.id}',
                                          style: theme.textTheme.labelMedium
                                              ?.copyWith(
                                                color: colors.onSurfaceVariant,
                                                fontWeight: FontWeight.w600,
                                              ),
                                        ),
                                      if (item.createdAt != null)
                                        Text(
                                          _formatDateShort(item.createdAt!),
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: colors.onSurfaceVariant,
                                              ),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            DTextView(
                              text: item.message,
                              baseHost: baseHost,
                              onOpenUrl: widget.onOpenUrl,
                              onOpenTagSearch: widget.onOpenTagSearch,
                              onOpenWiki: widget.onOpenWiki,
                              onOpenPostId: widget.onOpenPostId,
                              onOpenPoolId: widget.onOpenPoolId,
                              onOpenTopicId: widget.onOpenTopicId,
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: ListingBottomSearchDock(
              searchBarKey: const ValueKey('news_updates_search_input'),
              controller: _searchController,
              hintText: 'Search Site News…',
              onChanged: (value) => setState(() => _searchQuery = value),
              onSubmitted: _submitSearch,
              onClear: () {
                setState(() {
                  _searchQuery = '';
                  _isScanningSearch = false;
                });
              },
              trailingActions: [
                IconButton(
                  key: const ValueKey('news_updates_refresh_button'),
                  tooltip: 'Refresh',
                  onPressed: _isLoading
                      ? null
                      : () => _loadPage(_page, forceRefresh: true),
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
              pager: showPager
                  ? ListingPagerBar(
                      page: _page,
                      canGoPrevious: _page > 1 && !_isLoading,
                      canGoNext: _hasNextPage && !_isLoading,
                      onPrevious: () => _loadPage(_page - 1),
                      onNext: () => _loadPage(_page + 1),
                      isLoading: _isLoading,
                      onJumpToPage: (target) => _loadPage(target),
                    )
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

/// Responsive visual gallery of e621/e926 site mascots (`GET /mascots.json`).
///
/// Renders each mascot over its parsed [MascotItem.backgroundColor] tint with
/// artist credit links, site availability badges (`e621` / `e926`), and a
/// full-resolution zoomable preview dialog on tap.
class MascotsScreen extends StatefulWidget {
  const MascotsScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.imageCacheService,
    this.onOpenUrl,
    this.onOpenTagSearch,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final ImageCacheService? imageCacheService;
  final Future<bool> Function(Uri uri)? onOpenUrl;
  final void Function(String query)? onOpenTagSearch;

  @override
  State<MascotsScreen> createState() => _MascotsScreenState();
}

class _MascotsScreenState extends State<MascotsScreen>
    with AppScrollToTopStateMixin {
  late final ListingPagePreloader<List<MascotItem>> _preloader =
      ListingPagePreloader(imageCacheService: widget.imageCacheService);
  CancelToken? _cancelToken;

  List<MascotItem> _mascots = const [];
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  bool _hasNextPage = false;

  bool _activeOnly = false;
  String? _siteFilter;
  String? _lastAccountKey;

  static const int _pageSize = 60;

  TicketsNewsMascotsApi get _api => TicketsNewsMascotsApi(widget.apiClient);

  String _scopeKeyFor(SiteAccount account) => account.id;

  List<String> _imageUrlsFor(List<MascotItem> mascots, String host) => [
    for (final mascot in mascots)
      if (mascot.resolvedImageUrl(host).isNotEmpty)
        mascot.resolvedImageUrl(host),
  ];

  @override
  void initState() {
    super.initState();
    _lastAccountKey = _accountSignature(widget.accountRepository);
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadPage(1);
  }

  @override
  void didUpdateWidget(covariant MascotsScreen oldWidget) {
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
    super.dispose();
  }

  void _handleAccountChanged() {
    final nextKey = _accountSignature(widget.accountRepository);
    if (nextKey == _lastAccountKey) return;
    _lastAccountKey = nextKey;
    _preloader.clear();
    _loadPage(1, forceRefresh: true);
  }

  void _schedulePrefetch({
    required SiteAccount account,
    required int page,
    required String scopeKey,
    required bool hasNextPage,
    required List<String> currentImageUrls,
  }) {
    _preloader.schedulePrefetch(
      currentPage: page,
      scopeKey: scopeKey,
      hasNextPage: hasNextPage,
      currentImageUrls: currentImageUrls,
      fetchPage: (targetPage, token) async {
        final results = await _api.fetchMascots(
          account: account,
          page: targetPage,
          limit: _pageSize,
          cancelToken: token,
        );
        return PrefetchedPageResult(
          data: results,
          hasNextPage: results.length >= _pageSize,
          imageUrls: _imageUrlsFor(results, account.host),
        );
      },
    );
  }

  Future<void> _loadPage(int page, {bool forceRefresh = false}) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) {
      _preloader.clear();
      if (mounted) {
        setState(() {
          _mascots = const [];
          _isLoading = false;
          _error = null;
          _hasNextPage = false;
        });
      }
      return;
    }

    final scopeKey = _scopeKeyFor(account);
    _preloader.ensureScope(scopeKey);
    if (forceRefresh) {
      _preloader.clear();
    } else {
      final cached = _preloader.getCached(page, scopeKey: scopeKey);
      if (cached != null) {
        _cancelToken?.cancel('Restored cached mascots page $page');
        setState(() {
          _page = page;
          _mascots = cached.data;
          _hasNextPage = cached.hasNextPage;
          _error = null;
          _isLoading = false;
        });
        _schedulePrefetch(
          account: account,
          page: page,
          scopeKey: scopeKey,
          hasNextPage: cached.hasNextPage,
          currentImageUrls: cached.imageUrls,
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
      final results = await _api.fetchMascots(
        account: account,
        page: page,
        limit: _pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      final hasNextPage = results.length >= _pageSize;
      final imageUrls = _imageUrlsFor(results, account.host);
      _preloader.put(
        page,
        PrefetchedPageResult(
          data: results,
          hasNextPage: hasNextPage,
          imageUrls: imageUrls,
        ),
        scopeKey: scopeKey,
      );
      setState(() {
        _mascots = results;
        _hasNextPage = hasNextPage;
        _isLoading = false;
      });
      _schedulePrefetch(
        account: account,
        page: page,
        scopeKey: scopeKey,
        hasNextPage: hasNextPage,
        currentImageUrls: imageUrls,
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

  List<MascotItem> get _filteredMascots {
    return _mascots
        .where((mascot) {
          if (_activeOnly && !mascot.active) return false;
          if (_siteFilter != null) {
            final target = _siteFilter!.toLowerCase();
            final matchesSite = mascot.availableOn.any(
              (site) => site.toLowerCase().contains(target),
            );
            if (!matchesSite) return false;
          }
          return true;
        })
        .toList(growable: false);
  }

  Future<void> _openArtistUrl(String rawUrl) async {
    final uri = NetworkSecurity.parseLaunchableHttpUrl(rawUrl);
    if (uri == null) return;
    if (widget.onOpenUrl != null) {
      await widget.onOpenUrl!(uri);
      return;
    }
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  void _handleTapArtist(MascotItem mascot) {
    if (mascot.artistUrl.trim().isNotEmpty) {
      _openArtistUrl(mascot.artistUrl);
      return;
    }
    if (widget.onOpenTagSearch != null && mascot.artistName.trim().isNotEmpty) {
      widget.onOpenTagSearch!(
        mascot.artistName.trim().replaceAll(RegExp(r'\s+'), '_'),
      );
    }
  }

  Future<void> _showMascotPreview(MascotItem mascot, String host) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => _MascotPreviewDialog(
        mascot: mascot,
        host: host,
        imageCacheService: widget.imageCacheService,
        onOpenArtistUrl: () => _handleTapArtist(mascot),
        canTapArtist:
            mascot.artistUrl.trim().isNotEmpty ||
            widget.onOpenTagSearch != null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final baseHost =
        widget.accountRepository.activeAccount?.host ?? 'https://e926.net';
    final visible = _filteredMascots;
    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: false,
      hasTopRow: true,
    );

    return Scaffold(
      key: const ValueKey('mascots_screen'),
      appBar: AppBar(title: const Text('Site Mascots')),
      body: Column(
        children: [
          ListingTopFilterBar(child: _buildFilterRow(context)),
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: ListingStateBody(
                    isLoading: _isLoading,
                    isEmpty: visible.isEmpty,
                    error: _error,
                    emptyLabel: _mascots.isEmpty
                        ? 'No mascots found.'
                        : 'No mascots match these filters.',
                    onRetry: () => _loadPage(_page, forceRefresh: true),
                    child: RefreshIndicator(
                      onRefresh: () => _loadPage(_page, forceRefresh: true),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final width = constraints.maxWidth;
                          final textScale =
                              MediaQuery.textScalerOf(context).scale(14.0) /
                              14.0;
                          final effectiveWidth = textScale >= 1.5
                              ? width / 1.5
                              : width;
                          final columns = effectiveWidth >= 1040
                              ? 4
                              : effectiveWidth >= 720
                              ? 3
                              : effectiveWidth >= 380
                              ? 2
                              : 1;
                          final cardWidth =
                              (width - 24 - 12 * (columns - 1)) / columns;
                          final artworkHeight = math.max(
                            120.0,
                            math.min(240.0, cardWidth * 0.72),
                          );
                          final mainAxisExtent =
                              artworkHeight +
                              104.0 +
                              72.0 * math.max(1.0, textScale);
                          return GridView.builder(
                            controller: primaryScrollController,
                            padding: EdgeInsets.fromLTRB(
                              12,
                              12,
                              12,
                              bottomClearance,
                            ),
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: columns,
                                  crossAxisSpacing: 12,
                                  mainAxisSpacing: 12,
                                  mainAxisExtent: mainAxisExtent,
                                ),
                            itemCount: visible.length,
                            itemBuilder: (context, index) {
                              final mascot = visible[index];
                              return _MascotCard(
                                mascot: mascot,
                                host: baseHost,
                                imageCacheService: widget.imageCacheService,
                                onTap: () =>
                                    _showMascotPreview(mascot, baseHost),
                                onTapArtist: () => _handleTapArtist(mascot),
                                canTapArtist:
                                    mascot.artistUrl.trim().isNotEmpty ||
                                    widget.onOpenTagSearch != null,
                              );
                            },
                          );
                        },
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: shouldDockFloatingActionsTopRight(context) ? null : 0,
                  right: 0,
                  top: shouldDockFloatingActionsTopRight(context) ? 0 : null,
                  bottom: shouldDockFloatingActionsTopRight(context) ? null : 0,
                  child: ListingFloatingBottomActions(
                    pager: ListingPagerBar(
                      page: _page,
                      canGoPrevious: _page > 1 && !_isLoading,
                      canGoNext: _hasNextPage && !_isLoading,
                      onPrevious: () => _loadPage(_page - 1),
                      onNext: () => _loadPage(_page + 1),
                      isLoading: _isLoading,
                      onJumpToPage: (target) => _loadPage(target),
                    ),
                    actions: [
                      IconButton(
                        key: const ValueKey('mascots_refresh_button'),
                        tooltip: 'Refresh',
                        onPressed: _isLoading
                            ? null
                            : () => _loadPage(_page, forceRefresh: true),
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterRow(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListingFilterChipStrip.chips(
      chips: [
        FilterChip(
          key: const ValueKey('mascots_filter_active'),
          label: const Text('Active only'),
          selected: _activeOnly,
          backgroundColor: colors.surfaceContainerHigh,
          onSelected: (value) => setState(() => _activeOnly = value),
        ),
        ChoiceChip(
          key: const ValueKey('mascots_filter_site_all'),
          label: const Text('All sites'),
          selected: _siteFilter == null,
          backgroundColor: colors.surfaceContainerHigh,
          onSelected: (_) {
            if (_siteFilter == null) {
              scrollToTop();
              return;
            }
            setState(() => _siteFilter = null);
          },
        ),
        ChoiceChip(
          key: const ValueKey('mascots_filter_site_e621'),
          label: const Text('e621'),
          selected: _siteFilter == 'e621',
          backgroundColor: colors.surfaceContainerHigh,
          onSelected: (_) => setState(
            () => _siteFilter = _siteFilter == 'e621' ? null : 'e621',
          ),
        ),
        ChoiceChip(
          key: const ValueKey('mascots_filter_site_e926'),
          label: const Text('e926'),
          selected: _siteFilter == 'e926',
          backgroundColor: colors.surfaceContainerHigh,
          onSelected: (_) => setState(
            () => _siteFilter = _siteFilter == 'e926' ? null : 'e926',
          ),
        ),
      ],
    );
  }
}

class _MascotCard extends StatelessWidget {
  const _MascotCard({
    required this.mascot,
    required this.host,
    required this.imageCacheService,
    required this.onTap,
    required this.onTapArtist,
    this.canTapArtist = false,
  });

  final MascotItem mascot;
  final String host;
  final ImageCacheService? imageCacheService;
  final VoidCallback onTap;
  final VoidCallback onTapArtist;
  final bool canTapArtist;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final parsedBg = parseMascotColor(mascot.backgroundColor);
    final backdropColor = parsedBg ?? colors.surfaceContainerHigh;
    final effectiveBackdrop = _compositeBackdropColor(
      backdropColor,
      colors.surfaceContainerLow,
    );
    final fallbackIconColor = _contrastingFallbackIconColor(
      context,
      effectiveBackdrop,
      preferredInk: parsedBg == null ? colors.onSurfaceVariant : null,
      preferredAlpha: 0.65,
    );
    final imageUrl = mascot.resolvedImageUrl(host);
    final cardSide = isAmoledDarkTheme(context)
        ? amoledHairlineBorderSide(context)
        : BorderSide(
            color: (parsedBg ?? colors.outlineVariant).withValues(alpha: 0.45),
          );

    return Card(
      key: ValueKey('mascot_card_${mascot.id}'),
      elevation: 0,
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: cardSide,
      ),
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Container(
                key: ValueKey('mascot_backdrop_${mascot.id}'),
                color: backdropColor,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (imageUrl.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: CachedPostImage(
                          url: imageUrl,
                          fit: BoxFit.contain,
                          cacheService: imageCacheService,
                          errorBuilder: (_, _, _) => Center(
                            child: Icon(
                              Icons.pets_rounded,
                              size: 40,
                              color: fallbackIconColor,
                            ),
                          ),
                        ),
                      )
                    else
                      Center(
                        child: Icon(
                          Icons.pets_rounded,
                          size: 40,
                          color: fallbackIconColor,
                        ),
                      ),
                    if (!mascot.active)
                      Positioned(
                        top: 8,
                        right: 8,
                        child: AppStatusPill(
                          label: 'Inactive',
                          tone: AppStatusTone.neutral,
                          backgroundColor: colors.surface.withValues(
                            alpha: 0.9,
                          ),
                          foregroundColor: colors.onSurface,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    mascot.displayName.isNotEmpty
                        ? mascot.displayName
                        : 'Mascot #${mascot.id}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (mascot.artistName.isNotEmpty)
                        ActionChip(
                          key: ValueKey('mascot_artist_${mascot.id}'),
                          avatar: const Icon(Icons.brush_outlined, size: 16),
                          label: Text(
                            mascot.artistName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onPressed: canTapArtist ? onTapArtist : null,
                        ),
                      for (final site in _normalizedSites(mascot.availableOn))
                        _buildSiteAvailabilityPill(
                          site: site,
                          mascotId: mascot.id,
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MascotPreviewDialog extends StatelessWidget {
  const _MascotPreviewDialog({
    required this.mascot,
    required this.host,
    required this.imageCacheService,
    required this.onOpenArtistUrl,
    this.canTapArtist = false,
  });

  final MascotItem mascot;
  final String host;
  final ImageCacheService? imageCacheService;
  final VoidCallback onOpenArtistUrl;
  final bool canTapArtist;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final parsedBg = parseMascotColor(mascot.backgroundColor);
    final backdropColor = parsedBg ?? colors.surfaceContainerHigh;
    final dialogSurface =
        theme.dialogTheme.backgroundColor ?? colors.surfaceContainerHigh;
    final effectiveBackdrop = _compositeBackdropColor(
      backdropColor,
      dialogSurface,
    );
    final fallbackIconColor = _contrastingFallbackIconColor(
      context,
      effectiveBackdrop,
      preferredInk: parsedBg == null ? colors.onSurfaceVariant : null,
      preferredAlpha: 0.7,
    );
    final imageUrl = mascot.resolvedImageUrl(host);

    return Dialog(
      key: ValueKey('mascot_preview_dialog_${mascot.id}'),
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(28),
        side: amoledHairlineBorderSide(context),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 680),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              flex: 3,
              child: Container(
                key: ValueKey('mascot_preview_backdrop_${mascot.id}'),
                color: backdropColor,
                constraints: const BoxConstraints(minHeight: 140),
                child: Stack(
                  children: [
                    Center(
                      child: InteractiveViewer(
                        minScale: 1.0,
                        maxScale: 4.0,
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: imageUrl.isNotEmpty
                              ? CachedPostImage(
                                  url: imageUrl,
                                  fit: BoxFit.contain,
                                  cacheService: imageCacheService,
                                  errorBuilder: (_, _, _) => Icon(
                                    Icons.pets_rounded,
                                    size: 64,
                                    color: fallbackIconColor,
                                  ),
                                )
                              : Icon(
                                  Icons.pets_rounded,
                                  size: 64,
                                  color: fallbackIconColor,
                                ),
                        ),
                      ),
                    ),
                    Positioned(
                      top: 8,
                      right: 8,
                      child: IconButton.filledTonal(
                        tooltip: 'Close preview',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Flexible(
              flex: 2,
              fit: FlexFit.loose,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          mascot.displayName.isNotEmpty
                              ? mascot.displayName
                              : 'Mascot #${mascot.id}',
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (parsedBg != null)
                          Material(
                            color: colors.surfaceContainerHigh,
                            shape: StadiumBorder(
                              side: amoledHairlineBorderSide(
                                context,
                                alpha: 0.35,
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 12,
                                    height: 12,
                                    decoration: BoxDecoration(
                                      color: parsedBg,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: colors.outlineVariant,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Flexible(
                                    child: Text(
                                      mascot.backgroundColor
                                          .trim()
                                          .toUpperCase(),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            fontFamily: 'monospace',
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (mascot.artistName.isNotEmpty)
                          FilledButton.tonalIcon(
                            key: ValueKey('mascot_preview_artist_${mascot.id}'),
                            onPressed: canTapArtist ? onOpenArtistUrl : null,
                            icon: Icon(
                              mascot.artistUrl.trim().isNotEmpty
                                  ? Icons.open_in_new_rounded
                                  : Icons.search_rounded,
                              size: 16,
                            ),
                            label: Text('Art by ${mascot.artistName}'),
                          ),
                        for (final site in _normalizedSites(mascot.availableOn))
                          _buildSiteAvailabilityPill(
                            site: site,
                            mascotId: mascot.id,
                          ),
                        if (!mascot.active)
                          const AppStatusPill(
                            label: 'Inactive',
                            tone: AppStatusTone.neutral,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Widget _buildSiteAvailabilityPill({
  required String site,
  required int mascotId,
}) {
  final lower = site.toLowerCase();
  final tone = lower.contains('e926')
      ? AppStatusTone.primary
      : lower.contains('e621')
      ? AppStatusTone.tertiary
      : AppStatusTone.neutral;
  return AppStatusPill(
    key: ValueKey('mascot_site_${mascotId}_$lower'),
    label: site,
    tone: tone,
  );
}

List<String> _normalizedSites(List<String> rawSites) {
  final result = <String>[];
  final seen = <String>{};
  for (final raw in rawSites) {
    final lower = raw.trim().toLowerCase();
    if (lower.isEmpty) continue;
    final label = lower.contains('e621')
        ? 'e621'
        : lower.contains('e926')
        ? 'e926'
        : raw.trim();
    if (seen.add(label.toLowerCase())) {
      result.add(label);
    }
  }
  return result;
}

double _wcagContrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final lighter = la > lb ? la : lb;
  final darker = la > lb ? lb : la;
  return (lighter + 0.05) / (darker + 0.05);
}

Color _compositeBackdropColor(Color background, Color surface) {
  return background.a >= 1.0
      ? background
      : Color.alphaBlend(background, surface);
}

Color _contrastingForeground(
  BuildContext context,
  Color background, {
  Color? surfaceFallback,
}) {
  final colors = Theme.of(context).colorScheme;
  final effectiveBg = _compositeBackdropColor(
    background,
    surfaceFallback ?? colors.surfaceContainerHighest,
  );
  final candidates = <Color>[
    colors.onSurface,
    colors.onInverseSurface,
    colors.scrim,
    HSLColor.fromColor(colors.onSurface).withLightness(1.0).toColor(),
  ];
  var best = candidates.first;
  var bestRatio = -1.0;
  for (final candidate in candidates) {
    final ratio = _wcagContrastRatio(effectiveBg, candidate);
    if (ratio > bestRatio) {
      bestRatio = ratio;
      best = candidate;
    }
  }
  return best;
}

Color _contrastingFallbackIconColor(
  BuildContext context,
  Color effectiveBg, {
  Color? preferredInk,
  double preferredAlpha = 0.7,
}) {
  const minAaContrast = 4.5;
  final bestInk = _contrastingForeground(
    context,
    effectiveBg,
    surfaceFallback: effectiveBg,
  );
  final inkCandidates = <Color>[?preferredInk, bestInk];
  for (final ink in inkCandidates) {
    for (final alpha in <double>[preferredAlpha, 0.85, 0.95, 1.0]) {
      final candidate = alpha >= 1.0 ? ink : ink.withValues(alpha: alpha);
      final composited = alpha >= 1.0
          ? candidate
          : Color.alphaBlend(candidate, effectiveBg);
      if (_wcagContrastRatio(composited, effectiveBg) >= minAaContrast) {
        return candidate;
      }
    }
  }
  return bestInk;
}

String _accountSignature(AccountRepository repo) {
  final account = repo.activeAccount;
  if (account == null) return 'none';
  return '${account.id}|${account.host}|${account.username ?? ''}';
}

String _formatDateShort(DateTime dt) {
  final local = dt.toLocal();
  final y = local.year.toString().padLeft(4, '0');
  final m = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}
