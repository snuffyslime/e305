import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/accounts/site_account.dart';
import '../../data/accounts/user_permissions.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/cache/image_cache_service.dart';
import '../../data/cache/listing_page_preloader.dart';
import '../../data/community/sets_and_pools_api.dart';
import '../../data/listings/site_listings_api.dart';
import '../../data/listings/site_listings_models.dart';
import '../../data/posts/post_detail.dart';
import '../../data/posts/post_summary.dart';
import '../../data/settings/app_settings.dart';
import '../../data/tools/tagger_uploader_tools_api.dart';
import '../../data/wiki/wiki_help_artist_api.dart';
import '../artists/artist_profile_and_editor_sheets.dart';
import '../community/collection_preview_strip.dart';
import '../community/pool_and_set_editors.dart';
import '../discovery/tag_trend_chart_sheet.dart';
import '../post_viewer/post_viewer_screen.dart';
import '../post_viewer/tag_category_colors.dart';
import '../tags/tag_preview_and_related_sheets.dart';
import '../widgets/bottom_chrome.dart';
import '../widgets/cached_post_image.dart';
import '../widgets/dtext_view.dart';
import '../widgets/expressive_ui.dart';
import '../wiki/wiki_editor_and_history_sheets.dart';
import 'listing_scaffold_widgets.dart';

// ---------------------------------------------------------------------------
// 1. Artists Listing Screen
// ---------------------------------------------------------------------------

/// Native Material 3 Expressive Artists directory (`GET /artists.json`).
class ArtistsScreen extends StatefulWidget {
  const ArtistsScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.onSearchTagQuery,
    this.onOpenPostId,
    this.onOpenUserName,
    this.onOpenWiki,
    this.permissions,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final void Function(String query)? onSearchTagQuery;
  final void Function(int postId)? onOpenPostId;
  final void Function(String userName)? onOpenUserName;
  final void Function(String title)? onOpenWiki;
  final UserPermissions? permissions;

  @override
  State<ArtistsScreen> createState() => _ArtistsScreenState();
}

class _ArtistsScreenState extends State<ArtistsScreen>
    with AppScrollToTopStateMixin {
  final _searchController = TextEditingController();
  final _preloader = ListingPagePreloader<List<ArtistItem>>();
  CancelToken? _cancelToken;

  List<ArtistItem> _artists = const [];
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  String _order = 'updated_at';
  bool _hasNextPage = false;
  String? _lastAccountKey;

  static const int _pageSize = 40;

  bool get _isSignedIn =>
      widget.accountRepository.activeAccount?.isAnonymous == false;

  String _scopeKeyFor(SiteAccount account) =>
      '${account.id}|${_searchController.text.trim()}|$_order';

  @override
  void initState() {
    super.initState();
    _lastAccountKey = _discoveryAccountSignature(widget.accountRepository);
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadPage(1);
  }

  @override
  void didUpdateWidget(covariant ArtistsScreen oldWidget) {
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
    final nextKey = _discoveryAccountSignature(widget.accountRepository);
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
  }) {
    final nameQuery = _searchController.text;
    final order = _order;
    _preloader.schedulePrefetch(
      currentPage: page,
      scopeKey: scopeKey,
      hasNextPage: hasNextPage,
      fetchPage: (targetPage, token) async {
        final results = await SiteListingsApi(widget.apiClient).fetchArtists(
          account: account,
          nameMatches: nameQuery,
          order: order,
          page: targetPage,
          limit: _pageSize,
          cancelToken: token,
        );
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
      setState(() {
        _isLoading = false;
        _error = 'No active site account selected.';
      });
      return;
    }

    final scopeKey = _scopeKeyFor(account);
    _preloader.ensureScope(scopeKey);
    if (forceRefresh) {
      _preloader.clear();
    } else {
      final cached = _preloader.getCached(page, scopeKey: scopeKey);
      if (cached != null) {
        _cancelToken?.cancel('Restored cached artists page $page');
        setState(() {
          _page = page;
          _artists = cached.data;
          _hasNextPage = cached.hasNextPage;
          _error = null;
          _isLoading = false;
        });
        _schedulePrefetch(
          account: account,
          page: page,
          scopeKey: scopeKey,
          hasNextPage: cached.hasNextPage,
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
      final results = await SiteListingsApi(widget.apiClient).fetchArtists(
        account: account,
        nameMatches: _searchController.text,
        order: _order,
        page: page,
        limit: _pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      final hasNextPage = results.length >= _pageSize;
      _preloader.put(
        page,
        PrefetchedPageResult(data: results, hasNextPage: hasNextPage),
        scopeKey: scopeKey,
      );
      setState(() {
        _artists = results;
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

  ArtistDetailItem _toArtistDetail(ArtistItem artist) {
    final urls = <ArtistUrlEntry>[];
    for (var i = 0; i < artist.urls.length; i++) {
      final raw = artist.urls[i];
      final isInactive = raw.startsWith('-');
      final clean = isInactive ? raw.substring(1) : raw;
      urls.add(
        ArtistUrlEntry(
          id: i + 1,
          artistId: artist.id,
          url: clean,
          normalizedUrl: clean,
          isActive: !isInactive,
        ),
      );
    }
    return ArtistDetailItem(
      id: artist.id,
      name: artist.name,
      otherNames: artist.otherNames,
      groupName: artist.groupName,
      isLocked: artist.isLocked,
      linkedUserId: artist.linkedUserId,
      notes: artist.notes,
      urls: urls,
    );
  }

  void _openWikiTitle(String title) {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return;
    if (widget.onOpenWiki != null) {
      widget.onOpenWiki!(trimmed);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AppDrawerHostScope.wrap(
          context,
          WikiArticleDetailScreen(
            accountRepository: widget.accountRepository,
            apiClient: widget.apiClient,
            title: trimmed,
            onSearchTagQuery: widget.onSearchTagQuery,
            onOpenPostId: widget.onOpenPostId,
            onOpenUserName: widget.onOpenUserName,
            onOpenWiki: widget.onOpenWiki,
            permissions: widget.permissions,
          ),
        ),
      ),
    );
  }

  Future<void> _openArtistDetail(ArtistItem artist) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) return;
    final result = await showArtistProfileSheet(
      context: context,
      apiClient: widget.apiClient,
      account: account,
      idOrName: artist.id > 0 ? artist.id : artist.name,
      initialArtist: _toArtistDetail(artist),
      isStaff: widget.permissions?.isStaff == true,
      isAdmin: widget.permissions?.isAdmin == true,
      onSearchPosts: (query) =>
          _searchAndPopToRoot(context, widget.onSearchTagQuery, query),
      onOpenWiki: _openWikiTitle,
      onOpenPostId: widget.onOpenPostId,
      onOpenUserName: widget.onOpenUserName,
    );
    if (mounted && (result?.modified == true || result?.deleted == true)) {
      await _loadPage(_page, forceRefresh: true);
    }
  }

  Future<void> _openNewArtistSheet() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;

    final result = await showArtistEditorSheet(
      context: context,
      apiClient: widget.apiClient,
      account: account,
      isStaff: widget.permissions?.isStaff == true,
      isAdmin: widget.permissions?.isAdmin == true,
    );
    if (!mounted || result?.saved != true) return;
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(
            result?.artist != null
                ? 'Created artist "${result!.artist!.displayName}".'
                : 'Artist created.',
          ),
        ),
      );
    await _loadPage(1, forceRefresh: true);
  }

  Future<void> _openFindByUrlSheet() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) return;
    final selectedArtistName = await showFindArtistByUrlSheet(
      context: context,
      apiClient: widget.apiClient,
      account: account,
    );
    if (!mounted ||
        selectedArtistName == null ||
        selectedArtistName.trim().isEmpty) {
      return;
    }
    final clean = selectedArtistName.trim();
    final result = await showArtistProfileSheet(
      context: context,
      apiClient: widget.apiClient,
      account: account,
      idOrName: clean,
      isStaff: widget.permissions?.isStaff == true,
      isAdmin: widget.permissions?.isAdmin == true,
      onSearchPosts: (query) =>
          _searchAndPopToRoot(context, widget.onSearchTagQuery, query),
      onOpenWiki: _openWikiTitle,
      onOpenPostId: widget.onOpenPostId,
      onOpenUserName: widget.onOpenUserName,
    );
    if (mounted && (result?.modified == true || result?.deleted == true)) {
      await _loadPage(_page, forceRefresh: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final artistColor = tagCategoryColor(
      PostTagCategory.artist,
      theme.brightness,
    );
    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: true,
      hasTopRow: true,
      hasFilterStrip: false,
    );

    return Scaffold(
      key: const ValueKey('artists_screen'),
      appBar: AppBar(title: const Text('Artists')),
      body: Stack(
        children: [
          Positioned.fill(
            child: ListingStateBody(
              isLoading: _isLoading,
              isEmpty: _artists.isEmpty,
              error: _error,
              emptyLabel: 'No artists matched your search.',
              onRetry: () => _loadPage(_page, forceRefresh: true),
              page: _page,
              child: RefreshIndicator(
                onRefresh: () => _loadPage(_page, forceRefresh: true),
                child: ListView.separated(
                  controller: primaryScrollController,
                  padding: EdgeInsets.fromLTRB(12, 8, 12, bottomClearance),
                  itemCount: _artists.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final artist = _artists[index];
                    return Card(
                      elevation: 0,
                      margin: EdgeInsets.zero,
                      color: colors.surfaceContainerLow,
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => _openArtistDetail(artist),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      artist.name.replaceAll('_', ' '),
                                      style: theme.textTheme.titleMedium
                                          ?.copyWith(
                                            color: artistColor,
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                  ),
                                  if (artist.isLocked)
                                    Padding(
                                      padding: const EdgeInsets.only(left: 8),
                                      child: Icon(
                                        Icons.lock_outline_rounded,
                                        size: 16,
                                        color: colors.onSurfaceVariant,
                                      ),
                                    ),
                                  const SizedBox(width: 4),
                                  Icon(
                                    Icons.chevron_right_rounded,
                                    size: 20,
                                    color: colors.onSurfaceVariant,
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  _TappablePill(
                                    key: ValueKey(
                                      'artist_tag_pill_${artist.id}',
                                    ),
                                    icon: Icons.search_rounded,
                                    label: '#${artist.name}',
                                    tone: AppStatusTone.primary,
                                    foregroundColor: artistColor,
                                    backgroundColor: artistColor.withValues(
                                      alpha: 0.14,
                                    ),
                                    onTap: () => _searchAndPopToRoot(
                                      context,
                                      widget.onSearchTagQuery,
                                      artist.name,
                                    ),
                                  ),
                                  if (artist.groupName.isNotEmpty)
                                    _TappablePill(
                                      key: ValueKey(
                                        'artist_group_pill_${artist.id}',
                                      ),
                                      icon: Icons.groups_outlined,
                                      label:
                                          'Group: ${artist.groupName.replaceAll('_', ' ')}',
                                      tone: AppStatusTone.secondary,
                                      onTap: () => _searchAndPopToRoot(
                                        context,
                                        widget.onSearchTagQuery,
                                        artist.groupName,
                                      ),
                                    ),
                                  if (artist.urls.isNotEmpty)
                                    AppMetaPill(
                                      icon: Icons.link_rounded,
                                      label:
                                          '${artist.urls.length} ${artist.urls.length == 1 ? 'URL' : 'URLs'}',
                                    ),
                                  if (artist.notes.isNotEmpty)
                                    const AppMetaPill(
                                      icon: Icons.notes_rounded,
                                      label: 'Notes',
                                    ),
                                ],
                              ),
                              if (artist.otherNames.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    for (final alias in artist.otherNames.take(
                                      4,
                                    ))
                                      _TappablePill(
                                        key: ValueKey(
                                          'artist_alias_pill_${artist.id}_$alias',
                                        ),
                                        icon: Icons.tag_rounded,
                                        label: alias,
                                        tone: AppStatusTone.neutral,
                                        onTap: () => _searchAndPopToRoot(
                                          context,
                                          widget.onSearchTagQuery,
                                          alias,
                                        ),
                                      ),
                                    if (artist.otherNames.length > 4)
                                      AppMetaPill(
                                        icon: Icons.more_horiz_rounded,
                                        label:
                                            '+${artist.otherNames.length - 4}',
                                      ),
                                  ],
                                ),
                              ],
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
          if (_isLoading && _artists.isNotEmpty)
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
              searchBarKey: const ValueKey('artists_search_input'),
              controller: _searchController,
              hintText: 'Search artist name or alias…',
              onSubmitted: (_) => _loadPage(1),
              trailingActions: [
                IconButton(
                  key: const ValueKey('artists_find_by_url_button'),
                  tooltip: 'Find by URL',
                  icon: const Icon(Icons.link_rounded),
                  onPressed: _openFindByUrlSheet,
                ),
                ListingSortMenuButton<String>(
                  tooltip: 'Sort artists',
                  value: _order,
                  options: const [
                    ListingSortOption(
                      value: 'updated_at',
                      label: 'Recently updated',
                    ),
                    ListingSortOption(value: 'name', label: 'Name'),
                    ListingSortOption(value: 'post_count', label: 'Post count'),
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
                      key: const ValueKey('new_artist_fab'),
                      label: 'New Artist',
                      onPressed: _openNewArtistSheet,
                    )
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 2. Tags Listing Screen
// ---------------------------------------------------------------------------

/// Native Material 3 Expressive Tags directory (`GET /tags.json`).
class TagsScreen extends StatefulWidget {
  const TagsScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.onSearchTagQuery,
    this.onOpenPostId,
    this.onOpenUserName,
    this.onOpenWiki,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final void Function(String query)? onSearchTagQuery;
  final void Function(int postId)? onOpenPostId;
  final void Function(String userName)? onOpenUserName;
  final void Function(String title)? onOpenWiki;

  @override
  State<TagsScreen> createState() => _TagsScreenState();
}

class _TagsScreenState extends State<TagsScreen> with AppScrollToTopStateMixin {
  final _searchController = TextEditingController();
  final _preloader = ListingPagePreloader<List<TagListingItem>>();
  CancelToken? _cancelToken;

  List<TagListingItem> _tags = const [];
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  int? _category;
  String _order = 'count';
  bool _hasNextPage = false;
  String? _lastAccountKey;

  static const int _pageSize = 50;

  static const List<(String label, int? categoryId)> _categoryOptions = [
    ('All', null),
    ('General', 0),
    ('Artist', 1),
    ('Copyright', 3),
    ('Character', 4),
    ('Species', 5),
    ('Meta', 7),
    ('Lore', 8),
  ];

  String _scopeKeyFor(SiteAccount account) =>
      '${account.id}|${_searchController.text.trim()}|${_category ?? ''}|$_order';

  @override
  void initState() {
    super.initState();
    _lastAccountKey = _discoveryAccountSignature(widget.accountRepository);
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadPage(1);
  }

  @override
  void didUpdateWidget(covariant TagsScreen oldWidget) {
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
    final nextKey = _discoveryAccountSignature(widget.accountRepository);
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
  }) {
    final nameQuery = _searchController.text;
    final category = _category;
    final order = _order;
    _preloader.schedulePrefetch(
      currentPage: page,
      scopeKey: scopeKey,
      hasNextPage: hasNextPage,
      fetchPage: (targetPage, token) async {
        final results = await SiteListingsApi(widget.apiClient).fetchTags(
          account: account,
          nameMatches: nameQuery,
          category: category,
          order: order,
          page: targetPage,
          limit: _pageSize,
          cancelToken: token,
        );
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
      setState(() {
        _isLoading = false;
        _error = 'No active site account selected.';
      });
      return;
    }

    final scopeKey = _scopeKeyFor(account);
    _preloader.ensureScope(scopeKey);
    if (forceRefresh) {
      _preloader.clear();
    } else {
      final cached = _preloader.getCached(page, scopeKey: scopeKey);
      if (cached != null) {
        _cancelToken?.cancel('Restored cached tags page $page');
        setState(() {
          _page = page;
          _tags = cached.data;
          _hasNextPage = cached.hasNextPage;
          _error = null;
          _isLoading = false;
        });
        _schedulePrefetch(
          account: account,
          page: page,
          scopeKey: scopeKey,
          hasNextPage: cached.hasNextPage,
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
      final results = await SiteListingsApi(widget.apiClient).fetchTags(
        account: account,
        nameMatches: _searchController.text,
        category: _category,
        order: _order,
        page: page,
        limit: _pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      final hasNextPage = results.length >= _pageSize;
      _preloader.put(
        page,
        PrefetchedPageResult(data: results, hasNextPage: hasNextPage),
        scopeKey: scopeKey,
      );
      setState(() {
        _tags = results;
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

  Future<void> _openRelatedTags(TagListingItem tag) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) return;
    final selected = await showRelatedTagsSheet(
      context: context,
      toolsApi: TaggerUploaderToolsApi(widget.apiClient),
      account: account,
      query: tag.name,
      existingTags: {tag.name},
    );
    if (!mounted || selected == null || selected.isEmpty) return;
    _searchAndPopToRoot(context, widget.onSearchTagQuery, selected.join(' '));
  }

  Future<void> _openCategoryHistory({String? tagName}) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) return;
    await showTagTypeVersionsSheet(
      context: context,
      toolsApi: TaggerUploaderToolsApi(widget.apiClient),
      account: account,
      tagName: tagName,
      onOpenTagSearch: (q) =>
          _searchAndPopToRoot(context, widget.onSearchTagQuery, q),
    );
  }

  void _openTagWiki(TagListingItem tag) {
    final title = tag.name.trim();
    if (title.isEmpty) return;
    if (widget.onOpenWiki != null) {
      widget.onOpenWiki!(title);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AppDrawerHostScope.wrap(
          context,
          WikiArticleDetailScreen(
            accountRepository: widget.accountRepository,
            apiClient: widget.apiClient,
            title: title,
            onSearchTagQuery: widget.onSearchTagQuery,
            onOpenPostId: widget.onOpenPostId,
            onOpenUserName: widget.onOpenUserName,
            onOpenWiki: widget.onOpenWiki,
          ),
        ),
      ),
    );
  }

  Future<void> _openTrendChart(TagListingItem tag, PostTagCategory cat) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) return;
    await showTagTrendChartSheet(
      context: context,
      apiClient: widget.apiClient,
      account: account,
      tag: tag.name,
      category: cat,
      onSearchTag: (q) =>
          _searchAndPopToRoot(context, widget.onSearchTagQuery, q),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: true,
      hasTopRow: true,
      hasFilterStrip: false,
    );

    return Scaffold(
      key: const ValueKey('tags_screen'),
      appBar: AppBar(title: const Text('Tags')),
      body: Column(
        children: [
          ListingTopFilterBar(
            child: ListingFilterChipStrip<int?>(
              options: [
                for (final (label, categoryId) in _categoryOptions)
                  ListingFilterOption<int?>(
                    value: categoryId,
                    label: label,
                    avatar: categoryId == null
                        ? null
                        : CircleAvatar(
                            backgroundColor: tagCategoryColor(
                              PostTagCategory.fromApiId(categoryId),
                              theme.brightness,
                            ),
                            radius: 4,
                          ),
                  ),
              ],
              selectedValue: _category,
              onSelected: (categoryId) {
                if (_category == categoryId) return;
                setState(() => _category = categoryId);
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
                    isEmpty: _tags.isEmpty,
                    error: _error,
                    emptyLabel: 'No tags matched your filters.',
                    onRetry: () => _loadPage(_page, forceRefresh: true),
                    page: _page,
                    pageScopeKey: _category,
                    child: RefreshIndicator(
                      onRefresh: () => _loadPage(_page, forceRefresh: true),
                      child: ListView.separated(
                        controller: primaryScrollController,
                        padding: EdgeInsets.fromLTRB(
                          12,
                          8,
                          12,
                          bottomClearance,
                        ),
                        itemCount: _tags.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final tag = _tags[index];
                          final tagCategory = PostTagCategory.fromApiId(
                            tag.category,
                          );
                          final color = tagCategoryColor(
                            tagCategory,
                            theme.brightness,
                          );
                          return Card(
                            elevation: 0,
                            margin: EdgeInsets.zero,
                            color: colors.surfaceContainerLow,
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () => _searchAndPopToRoot(
                                context,
                                widget.onSearchTagQuery,
                                tag.name,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 8,
                                      height: 8,
                                      decoration: BoxDecoration(
                                        color: color,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Flexible(
                                                child: Text(
                                                  tag.name,
                                                  maxLines: 1,
                                                  style: theme
                                                      .textTheme
                                                      .titleMedium
                                                      ?.copyWith(
                                                        color: color,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                      ),
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              ),
                                              if (tag.isLocked) ...[
                                                const SizedBox(width: 4),
                                                Icon(
                                                  Icons.lock_outline_rounded,
                                                  size: 14,
                                                  color:
                                                      colors.onSurfaceVariant,
                                                ),
                                              ],
                                            ],
                                          ),
                                          const SizedBox(height: 4),
                                          Wrap(
                                            spacing: 8,
                                            runSpacing: 4,
                                            crossAxisAlignment:
                                                WrapCrossAlignment.center,
                                            children: [
                                              Text(
                                                tagCategory.label,
                                                style: theme.textTheme.bodySmall
                                                    ?.copyWith(
                                                      color: colors
                                                          .onSurfaceVariant,
                                                    ),
                                              ),
                                              AppStatusPill(
                                                label: _formatCount(
                                                  tag.postCount,
                                                ),
                                                tone: AppStatusTone.neutral,
                                                useMediumLabel: true,
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    PopupMenuButton<String>(
                                      key: ValueKey('tag_actions_${tag.id}'),
                                      tooltip: 'Tag tools',
                                      icon: Icon(
                                        Icons.more_vert_rounded,
                                        size: 20,
                                        color: colors.onSurfaceVariant,
                                      ),
                                      onSelected: (action) {
                                        switch (action) {
                                          case 'wiki':
                                            _openTagWiki(tag);
                                          case 'related':
                                            _openRelatedTags(tag);
                                          case 'history':
                                            _openCategoryHistory(
                                              tagName: tag.name,
                                            );
                                          case 'trend':
                                            _openTrendChart(tag, tagCategory);
                                        }
                                      },
                                      itemBuilder: (_) => [
                                        PopupMenuItem(
                                          value: 'wiki',
                                          child: Row(
                                            children: [
                                              Icon(
                                                Icons.menu_book_outlined,
                                                size: 20,
                                                color: colors.onSurfaceVariant,
                                              ),
                                              const SizedBox(width: 12),
                                              const Flexible(
                                                child: Text('Wiki page'),
                                              ),
                                            ],
                                          ),
                                        ),
                                        PopupMenuItem(
                                          value: 'related',
                                          child: Row(
                                            children: [
                                              Icon(
                                                Icons.hub_outlined,
                                                size: 20,
                                                color: colors.onSurfaceVariant,
                                              ),
                                              const SizedBox(width: 12),
                                              const Flexible(
                                                child: Text('Related tags'),
                                              ),
                                            ],
                                          ),
                                        ),
                                        PopupMenuItem(
                                          value: 'history',
                                          child: Row(
                                            children: [
                                              Icon(
                                                Icons.history_rounded,
                                                size: 20,
                                                color: colors.onSurfaceVariant,
                                              ),
                                              const SizedBox(width: 12),
                                              const Flexible(
                                                child: Text('Category history'),
                                              ),
                                            ],
                                          ),
                                        ),
                                        PopupMenuItem(
                                          value: 'trend',
                                          child: Row(
                                            children: [
                                              Icon(
                                                Icons.show_chart_rounded,
                                                size: 20,
                                                color: colors.onSurfaceVariant,
                                              ),
                                              const SizedBox(width: 12),
                                              const Flexible(
                                                child: Text(
                                                  'Search trend chart',
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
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
                if (_isLoading && _tags.isNotEmpty)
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
                    searchBarKey: const ValueKey('tags_search_input'),
                    controller: _searchController,
                    hintText: 'Search tags (supports * wildcards)…',
                    onSubmitted: (_) => _loadPage(1),
                    trailingActions: [
                      IconButton(
                        key: const ValueKey('tags_category_history_button'),
                        tooltip: 'Category history',
                        icon: const Icon(Icons.history_rounded),
                        onPressed: () => _openCategoryHistory(),
                      ),
                      ListingSortMenuButton<String>(
                        tooltip: 'Sort tags',
                        value: _order,
                        options: const [
                          ListingSortOption(value: 'count', label: 'Count'),
                          ListingSortOption(value: 'name', label: 'Name'),
                          ListingSortOption(value: 'date', label: 'Date'),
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

// ---------------------------------------------------------------------------
// 3. Wiki Listing & Article Detail Screens
// ---------------------------------------------------------------------------

/// Native Material 3 Expressive Wiki directory (`GET /wiki_pages.json`).
class WikiScreen extends StatefulWidget {
  const WikiScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.onSearchTagQuery,
    this.onOpenPostId,
    this.onOpenUserName,
    this.onOpenWiki,
    this.permissions,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final void Function(String query)? onSearchTagQuery;
  final void Function(int postId)? onOpenPostId;
  final void Function(String userName)? onOpenUserName;
  final void Function(String title)? onOpenWiki;
  final UserPermissions? permissions;

  @override
  State<WikiScreen> createState() => _WikiScreenState();
}

class _WikiScreenState extends State<WikiScreen> with AppScrollToTopStateMixin {
  final _searchController = TextEditingController();
  final _preloader = ListingPagePreloader<List<WikiArticle>>();
  CancelToken? _cancelToken;

  List<WikiArticle> _articles = const [];
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  String _order = 'time';
  bool _hasNextPage = false;
  String? _lastAccountKey;

  static const int _pageSize = 40;

  bool get _isSignedIn =>
      widget.accountRepository.activeAccount?.isAnonymous == false;

  String _scopeKeyFor(SiteAccount account) =>
      '${account.id}|${_searchController.text.trim()}|$_order';

  @override
  void initState() {
    super.initState();
    _lastAccountKey = _discoveryAccountSignature(widget.accountRepository);
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadPage(1);
  }

  @override
  void didUpdateWidget(covariant WikiScreen oldWidget) {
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
    final nextKey = _discoveryAccountSignature(widget.accountRepository);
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
  }) {
    final titleQuery = _searchController.text;
    final order = _order;
    _preloader.schedulePrefetch(
      currentPage: page,
      scopeKey: scopeKey,
      hasNextPage: hasNextPage,
      fetchPage: (targetPage, token) async {
        final results = await SiteListingsApi(widget.apiClient).fetchWikiPages(
          account: account,
          titleMatches: titleQuery,
          order: order,
          page: targetPage,
          limit: _pageSize,
          cancelToken: token,
        );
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
      setState(() {
        _isLoading = false;
        _error = 'No active site account selected.';
      });
      return;
    }

    final scopeKey = _scopeKeyFor(account);
    _preloader.ensureScope(scopeKey);
    if (forceRefresh) {
      _preloader.clear();
    } else {
      final cached = _preloader.getCached(page, scopeKey: scopeKey);
      if (cached != null) {
        _cancelToken?.cancel('Restored cached wiki page $page');
        setState(() {
          _page = page;
          _articles = cached.data;
          _hasNextPage = cached.hasNextPage;
          _error = null;
          _isLoading = false;
        });
        _schedulePrefetch(
          account: account,
          page: page,
          scopeKey: scopeKey,
          hasNextPage: cached.hasNextPage,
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
      final results = await SiteListingsApi(widget.apiClient).fetchWikiPages(
        account: account,
        titleMatches: _searchController.text,
        order: _order,
        page: page,
        limit: _pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      final hasNextPage = results.length >= _pageSize;
      _preloader.put(
        page,
        PrefetchedPageResult(data: results, hasNextPage: hasNextPage),
        scopeKey: scopeKey,
      );
      setState(() {
        _articles = results;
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

  Future<void> _openNewWikiSheet() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;

    final result = await showWikiEditorSheet(
      context: context,
      apiClient: widget.apiClient,
      account: account,
      isStaff: widget.permissions?.isStaff == true,
      isAdmin: widget.permissions?.isAdmin == true,
    );
    if (!mounted || result?.saved != true) return;
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(
            result?.page != null
                ? 'Created wiki "${result!.page!.displayTitle}".'
                : 'Wiki page created.',
          ),
        ),
      );
    await _loadPage(1, forceRefresh: true);
  }

  Future<void> _openArticle(WikiArticle article) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => AppDrawerHostScope.wrap(
          context,
          WikiArticleDetailScreen(
            accountRepository: widget.accountRepository,
            apiClient: widget.apiClient,
            article: article,
            onSearchTagQuery: widget.onSearchTagQuery,
            onOpenPostId: widget.onOpenPostId,
            onOpenUserName: widget.onOpenUserName,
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
      hasFilterStrip: false,
    );

    return Scaffold(
      key: const ValueKey('wiki_screen'),
      appBar: AppBar(title: const Text('Wiki')),
      body: Stack(
        children: [
          Positioned.fill(
            child: ListingStateBody(
              isLoading: _isLoading,
              isEmpty: _articles.isEmpty,
              error: _error,
              emptyLabel: 'No wiki pages matched your search.',
              onRetry: () => _loadPage(_page, forceRefresh: true),
              page: _page,
              child: RefreshIndicator(
                onRefresh: () => _loadPage(_page, forceRefresh: true),
                child: ListView.separated(
                  controller: primaryScrollController,
                  padding: EdgeInsets.fromLTRB(12, 8, 12, bottomClearance),
                  itemCount: _articles.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final article = _articles[index];
                    final snippet = _plainPreview(article.body);
                    return Card(
                      elevation: 0,
                      margin: EdgeInsets.zero,
                      color: colors.surfaceContainerLow,
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => _openArticle(article),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      article.displayTitle,
                                      style: theme.textTheme.titleMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                  ),
                                  if (article.isLocked)
                                    Padding(
                                      padding: const EdgeInsets.only(left: 8),
                                      child: Icon(
                                        Icons.lock_outline_rounded,
                                        size: 16,
                                        color: colors.onSurfaceVariant,
                                      ),
                                    ),
                                  const SizedBox(width: 4),
                                  Icon(
                                    Icons.chevron_right_rounded,
                                    size: 20,
                                    color: colors.onSurfaceVariant,
                                  ),
                                ],
                              ),
                              if (snippet.isNotEmpty) ...[
                                const SizedBox(height: 8),
                                Text(
                                  snippet,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ],
                              if (isWikiTagEligibleForSamplePosts(
                                    article.title,
                                  ) ||
                                  article.otherNames.isNotEmpty ||
                                  article.categoryName != null ||
                                  article.updatedAt != null) ...[
                                const SizedBox(height: 4),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    if (isWikiTagEligibleForSamplePosts(
                                      article.title,
                                    ))
                                      _TappablePill(
                                        key: ValueKey(
                                          'wiki_card_tag_${article.id}',
                                        ),
                                        icon: Icons.search_rounded,
                                        label: '#${article.title}',
                                        tone: AppStatusTone.primary,
                                        onTap: () => _searchAndPopToRoot(
                                          context,
                                          widget.onSearchTagQuery,
                                          article.title,
                                        ),
                                      ),
                                    for (final alias in article.otherNames.take(
                                      3,
                                    ))
                                      _TappablePill(
                                        key: ValueKey(
                                          'wiki_card_alias_${article.id}_$alias',
                                        ),
                                        icon: Icons.tag_rounded,
                                        label: alias,
                                        tone: AppStatusTone.neutral,
                                        onTap: () => _searchAndPopToRoot(
                                          context,
                                          widget.onSearchTagQuery,
                                          alias,
                                        ),
                                      ),
                                    if (article.categoryName != null)
                                      AppMetaPill(
                                        icon: Icons.label_outline_rounded,
                                        label: article.categoryName!,
                                      ),
                                    if (article.updatedAt != null)
                                      AppMetaPill(
                                        icon: Icons.schedule_rounded,
                                        label: _formatDate(article.updatedAt!),
                                      ),
                                  ],
                                ),
                              ],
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
          if (_isLoading && _articles.isNotEmpty)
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
              searchBarKey: const ValueKey('wiki_search_input'),
              controller: _searchController,
              hintText: 'Search wiki titles…',
              onSubmitted: (_) => _loadPage(1),
              trailingActions: [
                ListingSortMenuButton<String>(
                  tooltip: 'Sort wiki pages',
                  value: _order,
                  options: const [
                    ListingSortOption(value: 'time', label: 'Recently updated'),
                    ListingSortOption(value: 'title', label: 'Title'),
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
                      key: const ValueKey('new_wiki_fab'),
                      label: 'New Wiki',
                      onPressed: _openNewWikiSheet,
                    )
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

/// Native wiki article reader supporting recursive `[[wiki]]` navigation and
/// direct tag searches.
class WikiArticleDetailScreen extends StatefulWidget {
  const WikiArticleDetailScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.article,
    this.title,
    this.onSearchTagQuery,
    this.onOpenPostId,
    this.onOpenUserName,
    this.onOpenWiki,
    this.permissions,
  }) : assert(
         article != null || title != null,
         'Either article or title must be provided.',
       );

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final WikiArticle? article;
  final String? title;
  final void Function(String query)? onSearchTagQuery;
  final void Function(int postId)? onOpenPostId;
  final void Function(String userName)? onOpenUserName;
  final void Function(String title)? onOpenWiki;
  final UserPermissions? permissions;

  @override
  State<WikiArticleDetailScreen> createState() =>
      _WikiArticleDetailScreenState();
}

class _WikiArticleDetailScreenState extends State<WikiArticleDetailScreen>
    with AppScrollToTopStateMixin {
  CancelToken? _cancelToken;
  WikiArticle? _article;
  WikiPageDetail? _wikiDetail;
  bool _isLoading = false;
  String? _error;
  String? _lastAccountKey;

  bool get _isSignedIn =>
      widget.accountRepository.activeAccount?.isAnonymous == false;

  String get _requestedTitle =>
      _article?.title ?? widget.title ?? widget.article?.title ?? '';

  @override
  void initState() {
    super.initState();
    _article = widget.article;
    _lastAccountKey = _discoveryAccountSignature(widget.accountRepository);
    widget.accountRepository.addListener(_handleAccountChanged);
    if (_article == null) {
      _loadByTitle();
    } else {
      _enrichWikiDetail();
    }
  }

  @override
  void didUpdateWidget(covariant WikiArticleDetailScreen oldWidget) {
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
    super.dispose();
  }

  void _handleAccountChanged() {
    final nextKey = _discoveryAccountSignature(widget.accountRepository);
    if (nextKey == _lastAccountKey) return;
    _lastAccountKey = nextKey;
    _loadByTitle();
  }

  WikiArticle _toWikiArticle(WikiPageDetail detail) => WikiArticle(
    id: detail.id,
    title: detail.title,
    body: detail.body,
    otherNames: detail.otherNames,
    categoryName: detail.categoryId > 0
        ? '${detail.categoryId}'
        : _article?.categoryName,
    isLocked: detail.isLocked,
    isDeleted: detail.isDeleted,
    parent: detail.parent,
    updatedAt: detail.updatedAt,
  );

  WikiPageDetail _effectiveWikiDetail(WikiArticle article) {
    final existing = _wikiDetail;
    if (existing != null) return existing;
    return WikiPageDetail(
      id: article.id,
      title: article.title,
      body: article.body,
      creatorId: 0,
      isLocked: article.isLocked,
      isDeleted: article.isDeleted,
      otherNames: article.otherNames,
      parent: article.parent,
      categoryId: int.tryParse(article.categoryName ?? '') ?? 0,
      updatedAt: article.updatedAt,
    );
  }

  Future<void> _enrichWikiDetail() async {
    final account = widget.accountRepository.activeAccount;
    final lookup = _requestedTitle.trim();
    if (account == null || lookup.isEmpty) return;

    final token = CancelToken();
    _cancelToken = token;
    try {
      final detail = await WikiHelpArtistApi(
        widget.apiClient,
      ).fetchWikiPage(account: account, idOrTitle: lookup, cancelToken: token);
      if (!mounted || token.isCancelled) return;
      setState(() {
        _wikiDetail = detail;
        _article = _toWikiArticle(detail);
      });
    } catch (_) {
      // Optional enrichment (e.g., featured_posts) should not break initial article view.
    }
  }

  Future<void> _loadByTitle() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) {
      setState(() {
        _isLoading = false;
        _error = 'No active site account selected.';
      });
      return;
    }

    final lookupTitle = _requestedTitle.trim();
    if (lookupTitle.isEmpty) {
      setState(() {
        _isLoading = false;
        _error = 'Missing wiki page title.';
      });
      return;
    }

    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final detail = await WikiHelpArtistApi(widget.apiClient).fetchWikiPage(
        account: account,
        idOrTitle: lookupTitle,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _wikiDetail = detail;
        _article = _toWikiArticle(detail);
        _isLoading = false;
      });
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

  Future<void> _openEditSheet() async {
    final account = widget.accountRepository.activeAccount;
    final article = _article;
    if (account == null || account.isAnonymous || article == null) return;

    final result = await showWikiEditorSheet(
      context: context,
      apiClient: widget.apiClient,
      account: account,
      existingPage: _effectiveWikiDetail(article),
      isStaff: widget.permissions?.isStaff == true,
      isAdmin: widget.permissions?.isAdmin == true,
    );
    if (!mounted || result == null) return;
    if (result.deleted) {
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(const SnackBar(content: Text('Wiki page deleted.')));
      Navigator.of(context).pop(true);
      return;
    }
    if (result.saved) {
      if (result.page != null) {
        setState(() {
          _wikiDetail = result.page;
          _article = _toWikiArticle(result.page!);
        });
      } else {
        await _loadByTitle();
      }
    }
  }

  Future<void> _openHistorySheet() async {
    final account = widget.accountRepository.activeAccount;
    final article = _article;
    if (account == null || article == null || article.id <= 0) return;

    final reverted = await showWikiVersionsSheet(
      context: context,
      apiClient: widget.apiClient,
      account: account,
      wikiPageId: article.id,
      wikiTitle: article.displayTitle,
    );
    if (reverted == true && mounted) {
      await _loadByTitle();
    }
  }

  void _pushWikiLink(String linkedTitle) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AppDrawerHostScope.wrap(
          context,
          WikiArticleDetailScreen(
            accountRepository: widget.accountRepository,
            apiClient: widget.apiClient,
            title: linkedTitle,
            onSearchTagQuery: widget.onSearchTagQuery,
            onOpenPostId: widget.onOpenPostId,
            onOpenUserName: widget.onOpenUserName,
            onOpenWiki: widget.onOpenWiki,
            permissions: widget.permissions,
          ),
        ),
      ),
    );
  }

  List<int> _resolveExplicitFeaturedPostIds(WikiArticle? article) {
    final seen = <int>{};
    final result = <int>[];
    void addAll(Iterable<int> ids) {
      for (final id in ids) {
        if (id > 0 && seen.add(id)) {
          result.add(id);
        }
      }
    }

    final detailIds = _wikiDetail?.featuredPosts;
    if (detailIds != null) {
      addAll(detailIds);
    }
    if (article != null && article.body.isNotEmpty) {
      addAll(extractWikiThumbPostIds(article.body));
    }
    return result;
  }

  void _handleOpenPostId(int postId) {
    if (widget.onOpenPostId != null) {
      widget.onOpenPostId!(postId);
      return;
    }
    _searchAndPopToRoot(context, widget.onSearchTagQuery, 'id:$postId');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final article = _article;
    final account = widget.accountRepository.activeAccount;
    final displayTitle =
        article?.displayTitle ?? _requestedTitle.replaceAll('_', ' ');
    final baseHost = account?.host ?? 'https://e926.net';
    final featuredPosts = _resolveExplicitFeaturedPostIds(article);
    final fallbackSampleTag =
        article != null && isWikiTagEligibleForSamplePosts(article.title)
        ? article.title
        : null;
    final canOpenPost =
        widget.onOpenPostId != null || widget.onSearchTagQuery != null;

    return Scaffold(
      key: const ValueKey('wiki_article_detail_screen'),
      appBar: AppBar(
        title: Text(displayTitle.isEmpty ? 'Wiki Article' : displayTitle),
        actions: [
          if (_isSignedIn && article != null)
            IconButton(
              key: const ValueKey('wiki_edit_button'),
              tooltip: 'Edit wiki',
              icon: const Icon(Icons.edit_outlined),
              onPressed: _openEditSheet,
            ),
          if (article != null && article.id > 0)
            IconButton(
              key: const ValueKey('wiki_history_button'),
              tooltip: 'Wiki history',
              icon: const Icon(Icons.history_rounded),
              onPressed: _openHistorySheet,
            ),
          if (_requestedTitle.trim().isNotEmpty)
            IconButton(
              key: const ValueKey('wiki_search_tag_button'),
              tooltip: 'Search tag',
              icon: const Icon(Icons.search_rounded),
              onPressed: () => _searchAndPopToRoot(
                context,
                widget.onSearchTagQuery,
                article?.title ?? _requestedTitle.trim().replaceAll(' ', '_'),
              ),
            ),
        ],
      ),
      body: ListingStateBody(
        isLoading: _isLoading,
        isEmpty: article == null,
        error: _error,
        emptyLabel: 'Wiki page not found.',
        onRetry: _loadByTitle,
        child: article == null
            ? const SizedBox.shrink()
            : RefreshIndicator(
                onRefresh: _loadByTitle,
                child: ListView(
                  controller: primaryScrollController,
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _TappablePill(
                          key: const ValueKey('wiki_detail_tag_pill'),
                          icon: Icons.tag_rounded,
                          label: article.title,
                          tone: AppStatusTone.primary,
                          onTap: () => _searchAndPopToRoot(
                            context,
                            widget.onSearchTagQuery,
                            article.title,
                          ),
                        ),
                        if (article.categoryName != null)
                          AppMetaPill(
                            icon: Icons.label_outline_rounded,
                            label: article.categoryName!,
                          ),
                        if (article.isLocked)
                          const AppMetaPill(
                            icon: Icons.lock_outline_rounded,
                            label: 'Locked',
                          ),
                        if (article.updatedAt != null)
                          AppMetaPill(
                            icon: Icons.schedule_rounded,
                            label: 'Updated ${_formatDate(article.updatedAt!)}',
                          ),
                      ],
                    ),
                    if (article.parent != null &&
                        article.parent!.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: ActionChip(
                          avatar: const Icon(
                            Icons.account_tree_outlined,
                            size: 16,
                          ),
                          label: Text(
                            'Parent: ${article.parent!.replaceAll('_', ' ')}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onPressed: () => _pushWikiLink(article.parent!),
                        ),
                      ),
                    ],
                    if (article.otherNames.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      const AppSectionHeader(title: 'Other names'),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        children: [
                          for (final alias in article.otherNames)
                            ActionChip(
                              key: ValueKey('wiki_other_name_chip_$alias'),
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              avatar: const Icon(
                                Icons.search_rounded,
                                size: 16,
                              ),
                              label: Text(
                                alias,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              onPressed: () => _searchAndPopToRoot(
                                context,
                                widget.onSearchTagQuery,
                                alias,
                              ),
                            ),
                        ],
                      ),
                    ],
                    if (account != null &&
                        (featuredPosts.isNotEmpty || fallbackSampleTag != null))
                      WikiFeaturedPostsStrip(
                        apiClient: widget.apiClient,
                        account: account,
                        postIds: featuredPosts,
                        fallbackTag: fallbackSampleTag,
                        padding: const EdgeInsets.only(top: 12),
                        onOpenPostId: canOpenPost ? _handleOpenPostId : null,
                      ),
                    const SizedBox(height: 12),
                    Card(
                      elevation: 0,
                      margin: EdgeInsets.zero,
                      color: colors.surfaceContainerLow,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: article.body.trim().isEmpty
                            ? Text(
                                'This wiki page has no content yet.',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              )
                            : DTextView(
                                text: article.body,
                                baseHost: baseHost,
                                onOpenWiki: _pushWikiLink,
                                onOpenTagSearch: (query) => _searchAndPopToRoot(
                                  context,
                                  widget.onSearchTagQuery,
                                  query,
                                ),
                                onOpenPostId: canOpenPost
                                    ? _handleOpenPostId
                                    : null,
                              ),
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 4. Sets Listing & Set Detail Screens
// ---------------------------------------------------------------------------

/// Native Material 3 Expressive Post Sets directory (`GET /post_sets.json`)
/// with horizontal post preview strips, in-memory preview caching, and direct
/// navigation to [SetDetailScreen].
class SetsScreen extends StatefulWidget {
  const SetsScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.settingsRepository,
    this.imageCacheService,
    this.onSearchTagQuery,
    this.onOpenPostId,
    this.onOpenUserName,
    this.onOpenWiki,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final SettingsRepository? settingsRepository;
  final ImageCacheService? imageCacheService;
  final void Function(String query)? onSearchTagQuery;
  final void Function(int postId)? onOpenPostId;
  final void Function(String userName)? onOpenUserName;
  final void Function(String title)? onOpenWiki;

  @override
  State<SetsScreen> createState() => _SetsScreenState();
}

class _SetsScreenState extends State<SetsScreen> with AppScrollToTopStateMixin {
  final _searchController = TextEditingController();
  final _previewCache = CollectionPreviewPostCache();
  late final ListingPagePreloader<
    ({List<PostSetItem> sets, Map<int, List<PostSummary>> previews})
  >
  _preloader = ListingPagePreloader(
    settingsRepository: widget.settingsRepository,
    imageCacheService: widget.imageCacheService,
  );
  CancelToken? _cancelToken;
  SettingsRepository? _fallbackSettingsRepo;

  List<PostSetItem> _sets = const [];
  Map<int, List<PostSummary>> _previewPostsBySetId = const {};
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  String _order = 'updated_at';
  bool _hasNextPage = false;
  String? _lastAccountKey;

  static const int _pageSize = 30;

  bool get _isSignedIn =>
      widget.accountRepository.activeAccount?.isAnonymous == false;

  String _scopeKeyFor(SiteAccount account) =>
      '${account.id}|${_searchController.text.trim()}|$_order';

  @override
  void initState() {
    super.initState();
    _lastAccountKey = _discoveryAccountSignature(widget.accountRepository);
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadPage(1);
  }

  @override
  void didUpdateWidget(covariant SetsScreen oldWidget) {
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
    _fallbackSettingsRepo?.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _handleAccountChanged() {
    final nextKey = _discoveryAccountSignature(widget.accountRepository);
    if (nextKey == _lastAccountKey) return;
    _lastAccountKey = nextKey;
    _previewCache.clear();
    _preloader.clear();
    _loadPage(1, forceRefresh: true);
  }

  Future<SettingsRepository> _resolveSettingsRepository() async {
    final provided = widget.settingsRepository;
    if (provided != null) return provided;
    final existing = _fallbackSettingsRepo;
    if (existing != null) return existing;
    final prefs = await SharedPreferences.getInstance();
    final repo = SettingsRepository(prefs);
    await repo.load();
    _fallbackSettingsRepo = repo;
    return repo;
  }

  Future<
    PrefetchedPageResult<
      ({List<PostSetItem> sets, Map<int, List<PostSummary>> previews})
    >
  >
  _fetchSetsPage({
    required SiteAccount account,
    required String nameQuery,
    required String order,
    required int page,
    required CancelToken token,
  }) async {
    final results = await SiteListingsApi(widget.apiClient).fetchPostSets(
      account: account,
      nameMatches: nameQuery,
      order: order,
      page: page,
      limit: _pageSize,
      cancelToken: token,
    );
    if (token.isCancelled) {
      return const PrefetchedPageResult(
        data: (sets: <PostSetItem>[], previews: <int, List<PostSummary>>{}),
        hasNextPage: false,
      );
    }

    final samplesBySetId = <int, List<int>>{
      for (final s in results)
        s.id: CollectionPreviewPostCache.samplePreviewIds(s.postIds),
    };
    final sampleIds = <int>{for (final ids in samplesBySetId.values) ...ids}
        .toList(growable: false);

    final previewsBySetId = <int, List<PostSummary>>{};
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
            data: (sets: <PostSetItem>[], previews: <int, List<PostSummary>>{}),
            hasNextPage: false,
          );
        }
        for (final postSet in results) {
          final previews = <PostSummary>[
            for (final postId in samplesBySetId[postSet.id] ?? const <int>[])
              if (availableById[postId] != null) availableById[postId]!,
          ];
          if (previews.isNotEmpty) {
            previewsBySetId[postSet.id] = previews;
          }
        }
      } catch (_) {
        // Keep sets visible with empty preview fallback on transient preview error.
      }
    }

    final previewUrls = <String>[
      for (final previews in previewsBySetId.values)
        for (final post in previews.take(4))
          if (post.preferredThumbnailUrl != null) post.preferredThumbnailUrl!,
    ];

    return PrefetchedPageResult(
      data: (sets: results, previews: previewsBySetId),
      hasNextPage: results.length >= _pageSize,
      imageUrls: previewUrls,
    );
  }

  void _schedulePrefetch({
    required SiteAccount account,
    required int page,
    required String scopeKey,
    required bool hasNextPage,
    required List<String> currentPreviewUrls,
  }) {
    final nameQuery = _searchController.text;
    final order = _order;
    _preloader.schedulePrefetch(
      currentPage: page,
      scopeKey: scopeKey,
      hasNextPage: hasNextPage,
      currentImageUrls: currentPreviewUrls,
      fetchPage: (targetPage, token) => _fetchSetsPage(
        account: account,
        nameQuery: nameQuery,
        order: order,
        page: targetPage,
        token: token,
      ),
    );
  }

  Future<void> _loadPage(int page, {bool forceRefresh = false}) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) {
      setState(() {
        _isLoading = false;
        _error = 'No active site account selected.';
      });
      return;
    }

    final scopeKey = _scopeKeyFor(account);
    _preloader.ensureScope(scopeKey);
    if (forceRefresh) {
      _previewCache.clear();
      _preloader.clear();
    } else {
      final cached = _preloader.getCached(page, scopeKey: scopeKey);
      if (cached != null) {
        _cancelToken?.cancel('Restored cached sets page $page');
        setState(() {
          _page = page;
          _sets = cached.data.sets;
          _previewPostsBySetId = cached.data.previews;
          _hasNextPage = cached.hasNextPage;
          _error = null;
          _isLoading = false;
        });
        _schedulePrefetch(
          account: account,
          page: page,
          scopeKey: scopeKey,
          hasNextPage: cached.hasNextPage,
          currentPreviewUrls: cached.imageUrls,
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
      final result = await _fetchSetsPage(
        account: account,
        nameQuery: _searchController.text,
        order: _order,
        page: page,
        token: token,
      );
      if (!mounted || token.isCancelled) return;
      _preloader.put(page, result, scopeKey: scopeKey);
      setState(() {
        _sets = result.data.sets;
        _previewPostsBySetId = result.data.previews;
        _hasNextPage = result.hasNextPage;
        _isLoading = false;
      });
      _schedulePrefetch(
        account: account,
        page: page,
        scopeKey: scopeKey,
        hasNextPage: result.hasNextPage,
        currentPreviewUrls: result.imageUrls,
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

  Future<void> _openNewSetSheet() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;

    final result = await showSetEditorSheet(
      context: context,
      apiClient: widget.apiClient,
      account: account,
    );
    if (!mounted || result?.set == null) return;
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(
        SnackBar(content: Text('Created set "${result!.set!.name}".')),
      );
    await _loadPage(1, forceRefresh: true);
  }

  Future<void> _openPreviewPost(
    PostSetItem postSet,
    List<PostSummary> posts,
    int index,
  ) async {
    if (posts.isEmpty || index < 0 || index >= posts.length) return;
    final settingsRepo = await _resolveSettingsRepository();
    if (!mounted) return;
    await Navigator.of(context).push(
      PostViewerScreen.buildRoute(
        builder: (_) => PostViewerScreen(
          posts: posts,
          initialIndex: index,
          accountRepository: widget.accountRepository,
          settingsRepository: settingsRepo,
          apiClient: widget.apiClient,
          heroTagPrefix: 'sets_list_${postSet.id}',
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

  Future<void> _openSetDetail(PostSetItem postSet) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => AppDrawerHostScope.wrap(
          context,
          SetDetailScreen(
            postSet: postSet,
            accountRepository: widget.accountRepository,
            settingsRepository: widget.settingsRepository,
            apiClient: widget.apiClient,
            imageCacheService: widget.imageCacheService,
            onSearchTagQuery: widget.onSearchTagQuery,
            onOpenPostId: widget.onOpenPostId,
            onOpenUserName: widget.onOpenUserName,
            onOpenWiki: widget.onOpenWiki,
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
      hasFilterStrip: false,
    );

    return Scaffold(
      key: const ValueKey('sets_screen'),
      appBar: AppBar(title: const Text('Sets')),
      body: Stack(
        children: [
          Positioned.fill(
            child: ListingStateBody(
              isLoading: _isLoading,
              isEmpty: _sets.isEmpty,
              error: _error,
              emptyLabel: 'No sets matched your search.',
              onRetry: () => _loadPage(_page, forceRefresh: true),
              skeletonVariant: ListingSkeletonVariant.mediaCards,
              page: _page,
              child: RefreshIndicator(
                onRefresh: () => _loadPage(_page, forceRefresh: true),
                child: ListView.separated(
                  controller: primaryScrollController,
                  padding: EdgeInsets.fromLTRB(12, 8, 12, bottomClearance),
                  itemCount: _sets.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final postSet = _sets[index];
                    final snippet = _plainPreview(postSet.description);
                    final previews =
                        _previewPostsBySetId[postSet.id] ??
                        const <PostSummary>[];
                    return Card(
                      key: ValueKey('set_card_${postSet.id}'),
                      elevation: 0,
                      margin: EdgeInsets.zero,
                      color: colors.surfaceContainerLow,
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => _openSetDetail(postSet),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: Text(
                                      postSet.name,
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
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  AppStatusPill(
                                    icon: postSet.isPublic
                                        ? Icons.public_rounded
                                        : Icons.lock_outline_rounded,
                                    label: postSet.isPublic
                                        ? 'Public'
                                        : 'Private',
                                    tone: postSet.isPublic
                                        ? AppStatusTone.secondary
                                        : AppStatusTone.tertiary,
                                  ),
                                  AppStatusPill(
                                    key: ValueKey(
                                      'set_shortname_pill_${postSet.id}',
                                    ),
                                    icon: Icons.tag_rounded,
                                    label: 'set:${postSet.shortname}',
                                    tone: AppStatusTone.primary,
                                    useMediumLabel: true,
                                  ),
                                  AppStatusPill(
                                    key: ValueKey(
                                      'set_posts_pill_${postSet.id}',
                                    ),
                                    icon: Icons.collections_outlined,
                                    label:
                                        '${_formatCount(postSet.postCount)} ${postSet.postCount == 1 ? 'post' : 'posts'}',
                                    tone: AppStatusTone.neutral,
                                    useMediumLabel: true,
                                  ),
                                  if (postSet.creatorName != null)
                                    _TappablePill(
                                      key: ValueKey(
                                        'set_creator_pill_${postSet.id}',
                                      ),
                                      icon: Icons.person_outline_rounded,
                                      label: postSet.creatorName!,
                                      tone: widget.onOpenUserName != null
                                          ? AppStatusTone.secondary
                                          : AppStatusTone.neutral,
                                      onTap: widget.onOpenUserName == null
                                          ? null
                                          : () => widget.onOpenUserName!(
                                              postSet.creatorName!,
                                            ),
                                    ),
                                  if (postSet.updatedAt != null)
                                    AppMetaPill(
                                      icon: Icons.schedule_rounded,
                                      label: _formatDate(postSet.updatedAt!),
                                    ),
                                ],
                              ),
                              if (snippet.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  snippet,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 12),
                              CollectionPreviewStrip(
                                stripKey: ValueKey(
                                  'set_preview_strip_${postSet.id}',
                                ),
                                itemKeyPrefix: 'set_${postSet.id}_preview',
                                posts: previews,
                                expectedCount: postSet.postIds.length.clamp(
                                  0,
                                  kCollectionPreviewMaxPosts,
                                ),
                                emptyLabel: postSet.postCount > 0
                                    ? 'Tap to browse ${_formatCount(postSet.postCount)} posts'
                                    : 'No posts in this set yet',
                                heroTagPrefix: 'sets_list_${postSet.id}',
                                imageCacheService: widget.imageCacheService,
                                onTapPost: (post, postIndex) =>
                                    _openPreviewPost(
                                      postSet,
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
          if (_isLoading && _sets.isNotEmpty)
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
              searchBarKey: const ValueKey('sets_search_input'),
              controller: _searchController,
              hintText: 'Search sets by name…',
              onSubmitted: (_) => _loadPage(1),
              trailingActions: [
                ListingSortMenuButton<String>(
                  tooltip: 'Sort sets',
                  value: _order,
                  options: const [
                    ListingSortOption(
                      value: 'updated_at',
                      label: 'Recently updated',
                    ),
                    ListingSortOption(value: 'post_count', label: 'Post count'),
                    ListingSortOption(value: 'name', label: 'Name'),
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
                      key: const ValueKey('new_set_fab'),
                      label: 'New Set',
                      onPressed: _openNewSetSheet,
                    )
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

/// Native Post Set reader screen displaying set metadata, DText description,
/// paginated post grid (opening directly into [PostViewerScreen]), and an
/// in-place filter search dock (`set:<shortname> <query>`).
class SetDetailScreen extends StatefulWidget {
  const SetDetailScreen({
    super.key,
    required this.postSet,
    this.accountRepository,
    this.settingsRepository,
    this.apiClient,
    this.imageCacheService,
    this.onSearchTagQuery,
    this.onOpenPostId,
    this.onOpenUserName,
    this.onOpenWiki,
  });

  final PostSetItem postSet;
  final AccountRepository? accountRepository;
  final SettingsRepository? settingsRepository;
  final E621ApiClient? apiClient;
  final ImageCacheService? imageCacheService;
  final void Function(String query)? onSearchTagQuery;
  final void Function(int postId)? onOpenPostId;
  final void Function(String userName)? onOpenUserName;
  final void Function(String title)? onOpenWiki;

  @override
  State<SetDetailScreen> createState() => _SetDetailScreenState();
}

class _SetDetailScreenState extends State<SetDetailScreen>
    with AppScrollToTopStateMixin {
  static const int _chunkSize = 40;
  late final String _heroPrefix =
      'set_${widget.postSet.id}_${identityHashCode(this)}';

  final _filterController = TextEditingController();
  late PostSetItem _postSet;
  late final ListingPagePreloader<List<PostSummary>> _preloader =
      ListingPagePreloader(
        settingsRepository: widget.settingsRepository,
        imageCacheService: widget.imageCacheService,
      );
  List<PostSummary> _posts = const [];
  final Set<int> _removingPostIds = <int>{};
  bool _isLoadingPosts = false;
  bool _isDeleting = false;
  String? _error;
  int _page = 1;
  String _activeFilter = '';
  bool _hasNextPage = false;
  CancelToken? _cancelToken;
  SettingsRepository? _fallbackSettingsRepo;
  String? _lastAccountKey;

  bool get _canManage {
    final account = widget.accountRepository?.activeAccount;
    return account != null &&
        !account.isAnonymous &&
        widget.apiClient != null &&
        _postSet.id > 0;
  }

  bool get _isFiltering => _activeFilter.isNotEmpty;

  int get _effectivePostCount => _postSet.postIds.isNotEmpty
      ? _postSet.postIds.length
      : _postSet.postCount;

  int get _totalPages => _postSet.postIds.isEmpty
      ? 1
      : ((_postSet.postIds.length - 1) ~/ _chunkSize) + 1;

  bool get _canGoNextPage => _isFiltering
      ? _hasNextPage
      : (_postSet.postIds.isNotEmpty ? _page < _totalPages : _hasNextPage);

  String _scopeKeyFor(SiteAccount account) =>
      '${account.id}|set_${_postSet.id}|${_postSet.postIds.length}|filter:$_activeFilter';

  List<String> _gridUrlsFor(List<PostSummary> posts) {
    final res = _preloader.effectiveGridResolution;
    return [
      for (final p in posts)
        if (p.thumbnailUrlFor(res) != null) p.thumbnailUrlFor(res)!,
    ];
  }

  @override
  void initState() {
    super.initState();
    _postSet = widget.postSet;
    final repo = widget.accountRepository;
    if (repo != null) {
      _lastAccountKey = _discoveryAccountSignature(repo);
      repo.addListener(_handleAccountChanged);
    }
    _loadSetPosts(1);
  }

  @override
  void didUpdateWidget(covariant SetDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accountRepository != widget.accountRepository) {
      oldWidget.accountRepository?.removeListener(_handleAccountChanged);
      widget.accountRepository?.addListener(_handleAccountChanged);
      _handleAccountChanged();
    }
  }

  @override
  void dispose() {
    widget.accountRepository?.removeListener(_handleAccountChanged);
    _cancelToken?.cancel('Disposed');
    _preloader.dispose();
    _fallbackSettingsRepo?.dispose();
    _filterController.dispose();
    super.dispose();
  }

  void _handleAccountChanged() {
    final repo = widget.accountRepository;
    if (repo == null) return;
    final nextKey = _discoveryAccountSignature(repo);
    if (nextKey == _lastAccountKey) return;
    _lastAccountKey = nextKey;
    _preloader.clear();
    _loadSetPosts(1, forceRefreshSet: true);
  }

  Future<SettingsRepository> _resolveSettingsRepository() async {
    final provided = widget.settingsRepository;
    if (provided != null) return provided;
    final existing = _fallbackSettingsRepo;
    if (existing != null) return existing;
    final prefs = await SharedPreferences.getInstance();
    final repo = SettingsRepository(prefs);
    await repo.load();
    _fallbackSettingsRepo = repo;
    return repo;
  }

  PostSetDetail _toPostSetDetail(PostSetItem item) => PostSetDetail(
    id: item.id,
    name: item.name,
    shortname: item.shortname,
    description: item.description,
    isPublic: item.isPublic,
    creatorId: item.creatorId ?? 0,
    postIds: item.postIds,
    postCount: item.postCount,
    updatedAt: item.updatedAt,
  );

  PostSetItem _fromPostSetDetail(PostSetDetail detail) => PostSetItem(
    id: detail.id,
    name: detail.name,
    shortname: detail.shortname,
    description: detail.description,
    isPublic: detail.isPublic,
    postCount: detail.postCount,
    postIds: detail.postIds,
    creatorId: detail.creatorId > 0 ? detail.creatorId : _postSet.creatorId,
    creatorName: _postSet.creatorName,
    updatedAt: detail.updatedAt ?? DateTime.now().toUtc(),
  );

  Future<PrefetchedPageResult<List<PostSummary>>> _fetchSetPage({
    required E621ApiClient apiClient,
    required SiteAccount account,
    required int page,
    required String filterQuery,
    required CancelToken token,
  }) async {
    if (filterQuery.isNotEmpty) {
      final tags = 'set:${_postSet.shortname} $filterQuery';
      final fetched = await apiClient.fetchPosts(
        account: account,
        tags: tags,
        page: '$page',
        limit: _chunkSize,
        cancelToken: token,
      );
      final visible = fetched
          .where((p) => p.isVisibleInPublicFeed)
          .toList(growable: false);
      return PrefetchedPageResult(
        data: visible,
        hasNextPage: fetched.length >= _chunkSize,
        imageUrls: _gridUrlsFor(visible),
      );
    }

    if (_postSet.postIds.isNotEmpty) {
      final start = (page - 1) * _chunkSize;
      final end = (start + _chunkSize).clamp(0, _postSet.postIds.length);
      final slice = start < _postSet.postIds.length
          ? _postSet.postIds.sublist(start, end)
          : const <int>[];
      if (slice.isEmpty) {
        return const PrefetchedPageResult(
          data: <PostSummary>[],
          hasNextPage: false,
        );
      }

      final fetched = await apiClient.fetchPostsByIds(
        account: account,
        ids: slice,
        cancelToken: token,
      );
      final byId = {for (final p in fetched) p.id: p};
      final ordered = <PostSummary>[
        for (final id in slice)
          if (byId[id] != null && byId[id]!.isVisibleInPublicFeed) byId[id]!,
      ];
      return PrefetchedPageResult(
        data: ordered,
        hasNextPage: page < _totalPages,
        imageUrls: _gridUrlsFor(ordered),
      );
    }

    if (_postSet.postCount > 0 && _postSet.shortname.trim().isNotEmpty) {
      final fetched = await apiClient.fetchPosts(
        account: account,
        tags: 'set:${_postSet.shortname}',
        page: '$page',
        limit: _chunkSize,
        cancelToken: token,
      );
      final visible = fetched
          .where((p) => p.isVisibleInPublicFeed)
          .toList(growable: false);
      return PrefetchedPageResult(
        data: visible,
        hasNextPage: fetched.length >= _chunkSize,
        imageUrls: _gridUrlsFor(visible),
      );
    }

    return const PrefetchedPageResult(
      data: <PostSummary>[],
      hasNextPage: false,
    );
  }

  void _scheduleSetPrefetch({
    required E621ApiClient apiClient,
    required SiteAccount account,
    required int page,
    required String scopeKey,
    required bool hasNextPage,
    required String filterQuery,
    required List<PostSummary> posts,
  }) {
    _preloader.schedulePrefetch(
      currentPage: page,
      scopeKey: scopeKey,
      hasNextPage: hasNextPage,
      maxPage: (filterQuery.isEmpty && _postSet.postIds.isNotEmpty)
          ? _totalPages
          : 750,
      currentImageUrls: _gridUrlsFor(posts),
      fetchPage: (targetPage, token) => _fetchSetPage(
        apiClient: apiClient,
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
    _loadSetPosts(1);
  }

  Future<void> _loadSetPosts(int page, {bool forceRefreshSet = false}) async {
    final account = widget.accountRepository?.activeAccount;
    final apiClient = widget.apiClient;
    if (account == null || apiClient == null) {
      if (mounted) {
        setState(() {
          _isLoadingPosts = false;
        });
      }
      return;
    }

    final filterQuery = _activeFilter;
    if (forceRefreshSet) {
      _preloader.clear();
    } else if (filterQuery.isNotEmpty || _postSet.postIds.isNotEmpty) {
      final scopeKey = _scopeKeyFor(account);
      _preloader.ensureScope(scopeKey);
      final cached = _preloader.getCached(page, scopeKey: scopeKey);
      if (cached != null) {
        _cancelToken?.cancel('Restored cached set page $page');
        setState(() {
          _page = page;
          _posts = cached.data;
          _hasNextPage = cached.hasNextPage;
          _error = null;
          _isLoadingPosts = false;
        });
        _scheduleSetPrefetch(
          apiClient: apiClient,
          account: account,
          page: page,
          scopeKey: scopeKey,
          hasNextPage: cached.hasNextPage,
          filterQuery: filterQuery,
          posts: cached.data,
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
      if (filterQuery.isEmpty &&
          (forceRefreshSet ||
              (_postSet.postIds.isEmpty && _postSet.postCount > 0)) &&
          _postSet.id > 0) {
        try {
          final fresh = await SetsAndPoolsApi(apiClient).fetchSetById(
            account: account,
            setId: _postSet.id,
            cancelToken: token,
          );
          if (!mounted || token.isCancelled) return;
          _postSet = _fromPostSetDetail(fresh);
        } catch (_) {
          // Non-fatal: continue with existing postIds / set shortname fallback.
        }
      }

      final scopeKey = _scopeKeyFor(account);
      _preloader.ensureScope(scopeKey);
      final result = await _fetchSetPage(
        apiClient: apiClient,
        account: account,
        page: page,
        filterQuery: filterQuery,
        token: token,
      );
      if (!mounted || token.isCancelled) return;
      _preloader.put(page, result, scopeKey: scopeKey);
      setState(() {
        _posts = result.data;
        _hasNextPage = result.hasNextPage;
        _isLoadingPosts = false;
      });
      _scheduleSetPrefetch(
        apiClient: apiClient,
        account: account,
        page: page,
        scopeKey: scopeKey,
        hasNextPage: result.hasNextPage,
        filterQuery: filterQuery,
        posts: result.data,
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

  Future<void> _openPostAt(int index) async {
    final accountRepo = widget.accountRepository;
    final apiClient = widget.apiClient;
    if (index < 0 || index >= _posts.length) return;
    if (accountRepo == null || apiClient == null) {
      _handleOpenPostId(_posts[index].id);
      return;
    }
    final settingsRepo = await _resolveSettingsRepository();
    if (!mounted) return;
    await Navigator.of(context).push(
      PostViewerScreen.buildRoute(
        builder: (_) => PostViewerScreen(
          posts: _posts,
          initialIndex: index,
          accountRepository: accountRepo,
          settingsRepository: settingsRepo,
          apiClient: apiClient,
          heroTagPrefix: _heroPrefix,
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

  Future<void> _removePostFromSet(PostSummary post) async {
    final account = widget.accountRepository?.activeAccount;
    final apiClient = widget.apiClient;
    if (account == null ||
        account.isAnonymous ||
        apiClient == null ||
        _removingPostIds.contains(post.id)) {
      return;
    }

    final confirmed = await confirmExpressiveActionDialog(
      context: context,
      title: 'Remove post from set?',
      message: 'Remove Post #${post.id} from "${_postSet.name}"?',
      confirmLabel: 'Remove',
      icon: Icons.remove_circle_outline_rounded,
      isDestructive: true,
      confirmKey: ValueKey('set_remove_post_confirm_${post.id}'),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _removingPostIds.add(post.id));
    try {
      await SetsAndPoolsApi(apiClient).removePostsFromSet(
        account: account,
        setId: _postSet.id,
        postIds: [post.id],
      );
      if (!mounted) return;
      final remainingIds = _postSet.postIds
          .where((id) => id != post.id)
          .toList(growable: false);
      final nextCount = remainingIds.isNotEmpty
          ? remainingIds.length
          : (_postSet.postCount > 0 ? _postSet.postCount - 1 : 0);
      setState(() {
        _removingPostIds.remove(post.id);
        _posts = _posts.where((p) => p.id != post.id).toList(growable: false);
        _postSet = PostSetItem(
          id: _postSet.id,
          name: _postSet.name,
          shortname: _postSet.shortname,
          description: _postSet.description,
          isPublic: _postSet.isPublic,
          postCount: nextCount,
          postIds: remainingIds,
          creatorId: _postSet.creatorId,
          creatorName: _postSet.creatorName,
          updatedAt: _postSet.updatedAt,
        );
      });
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(
          SnackBar(content: Text('Removed Post #${post.id} from set.')),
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

  Future<void> _openEditSetSheet() async {
    final account = widget.accountRepository?.activeAccount;
    final apiClient = widget.apiClient;
    if (account == null || account.isAnonymous || apiClient == null) return;

    final result = await showSetEditorSheet(
      context: context,
      apiClient: apiClient,
      account: account,
      existingSet: _toPostSetDetail(_postSet),
    );
    if (!mounted || result == null) return;
    if (result.deleted) {
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(
          SnackBar(content: Text('Deleted set "${_postSet.name}".')),
        );
      Navigator.of(context).pop(true);
      return;
    }
    if (result.set != null) {
      setState(() {
        _postSet = _fromPostSetDetail(result.set!);
      });
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(const SnackBar(content: Text('Set updated.')));
      await _loadSetPosts(1, forceRefreshSet: true);
    }
  }

  Future<void> _confirmAndDeleteSet() async {
    final account = widget.accountRepository?.activeAccount;
    final apiClient = widget.apiClient;
    if (account == null ||
        account.isAnonymous ||
        apiClient == null ||
        _isDeleting) {
      return;
    }

    final confirmed = await confirmExpressiveActionDialog(
      context: context,
      title: 'Delete post set?',
      message:
          'Permanently delete "${_postSet.name}" (set:${_postSet.shortname})? '
          'This cannot be undone.',
      confirmLabel: 'Delete',
      icon: Icons.delete_outline_rounded,
      isDestructive: true,
      confirmKey: const ValueKey('set_detail_confirm_delete_button'),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _isDeleting = true);
    try {
      await SetsAndPoolsApi(apiClient)
          .deleteSet(account: account, setId: _postSet.id);
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(
          SnackBar(content: Text('Deleted set "${_postSet.name}".')),
        );
      Navigator.of(context).pop(true);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _isDeleting = false);
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(error.message)));
    } catch (error) {
      if (!mounted) return;
      setState(() => _isDeleting = false);
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  Future<void> _copySetTag() async {
    final setTagQuery = 'set:${_postSet.shortname}';
    await Clipboard.setData(ClipboardData(text: setTagQuery));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text('Copied $setTagQuery')));
  }

  void _handleOpenPostId(int postId) {
    if (widget.onOpenPostId != null) {
      widget.onOpenPostId!(postId);
      return;
    }
    _searchAndPopToRoot(context, widget.onSearchTagQuery, 'id:$postId');
  }

  void _handleOpenWiki(String title) {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return;
    if (widget.onOpenWiki != null) {
      widget.onOpenWiki!(trimmed);
      return;
    }
    if (widget.accountRepository == null || widget.apiClient == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AppDrawerHostScope.wrap(
          context,
          WikiArticleDetailScreen(
            accountRepository: widget.accountRepository!,
            apiClient: widget.apiClient!,
            title: trimmed,
            onSearchTagQuery: widget.onSearchTagQuery,
            onOpenPostId: widget.onOpenPostId,
            onOpenUserName: widget.onOpenUserName,
            onOpenWiki: widget.onOpenWiki,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final setTagQuery = 'set:${_postSet.shortname}';
    final baseHost =
        widget.accountRepository?.activeAccount?.host ?? 'https://e926.net';
    final creatorLabel =
        _postSet.creatorName ??
        (_postSet.creatorId != null ? 'User #${_postSet.creatorId}' : null);
    final canOpenPost =
        widget.onOpenPostId != null || widget.onSearchTagQuery != null;
    final canOpenWiki =
        widget.onOpenWiki != null ||
        (widget.accountRepository != null && widget.apiClient != null);

    final dockActions = <Widget>[
      if (_canManage) ...[
        IconButton(
          key: const ValueKey('set_edit_button'),
          tooltip: 'Edit set',
          onPressed: _isDeleting ? null : _openEditSetSheet,
          icon: const Icon(Icons.edit_outlined),
        ),
        IconButton(
          key: const ValueKey('set_delete_button'),
          tooltip: 'Delete set',
          onPressed: _isDeleting ? null : _confirmAndDeleteSet,
          icon: _isDeleting
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.delete_outline_rounded),
        ),
      ],
      IconButton(
        key: const ValueKey('set_copy_link_button'),
        tooltip: 'Copy set tag',
        onPressed: _copySetTag,
        icon: const Icon(Icons.link_rounded),
      ),
      IconButton(
        key: const ValueKey('set_detail_refresh_button'),
        tooltip: 'Refresh',
        onPressed: _isLoadingPosts
            ? null
            : () => _loadSetPosts(_page, forceRefreshSet: !_isFiltering),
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
      key: const ValueKey('set_detail_screen'),
      appBar: AppBar(title: Text(_postSet.name)),
      body: Stack(
        children: [
          Positioned.fill(
            child: RefreshIndicator(
              onRefresh: () =>
                  _loadSetPosts(_page, forceRefreshSet: !_isFiltering),
              child: CustomScrollView(
                controller: primaryScrollController,
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              AppStatusPill(
                                icon: _postSet.isPublic
                                    ? Icons.public_rounded
                                    : Icons.lock_outline_rounded,
                                label: _postSet.isPublic ? 'Public' : 'Private',
                                tone: _postSet.isPublic
                                    ? AppStatusTone.secondary
                                    : AppStatusTone.tertiary,
                              ),
                              _TappablePill(
                                key: const ValueKey(
                                  'set_detail_shortname_pill',
                                ),
                                icon: Icons.copy_rounded,
                                label: setTagQuery,
                                tone: AppStatusTone.primary,
                                onTap: _copySetTag,
                              ),
                              AppStatusPill(
                                key: const ValueKey('set_detail_posts_pill'),
                                icon: Icons.collections_outlined,
                                label:
                                    '${_formatCount(_effectivePostCount)} ${_effectivePostCount == 1 ? 'post' : 'posts'}',
                                tone: AppStatusTone.neutral,
                                useMediumLabel: true,
                              ),
                              if (creatorLabel != null)
                                _TappablePill(
                                  key: const ValueKey(
                                    'set_detail_creator_pill',
                                  ),
                                  icon: Icons.person_outline_rounded,
                                  label: creatorLabel,
                                  tone:
                                      _postSet.creatorName != null &&
                                          widget.onOpenUserName != null
                                      ? AppStatusTone.secondary
                                      : AppStatusTone.neutral,
                                  onTap:
                                      _postSet.creatorName != null &&
                                          widget.onOpenUserName != null
                                      ? () => widget.onOpenUserName!(
                                          _postSet.creatorName!,
                                        )
                                      : null,
                                ),
                              if (_postSet.updatedAt != null)
                                AppMetaPill(
                                  icon: Icons.schedule_rounded,
                                  label:
                                      'Updated ${_formatDate(_postSet.updatedAt!)}',
                                ),
                            ],
                          ),
                          if (_postSet.description.trim().isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Card(
                              elevation: 0,
                              margin: EdgeInsets.zero,
                              color: colors.surfaceContainerLow,
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: DTextView(
                                  text: _postSet.description,
                                  baseHost: baseHost,
                                  onOpenTagSearch: (query) =>
                                      _searchAndPopToRoot(
                                        context,
                                        widget.onSearchTagQuery,
                                        query,
                                      ),
                                  onOpenPostId: canOpenPost
                                      ? _handleOpenPostId
                                      : null,
                                  onOpenWiki: canOpenWiki
                                      ? _handleOpenWiki
                                      : null,
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: 12),
                          AppSectionHeader(
                            title: _isFiltering
                                ? 'Matching posts (${_posts.length})'
                                : 'Posts (${_formatCount(_effectivePostCount)})',
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_isLoadingPosts && _posts.isEmpty)
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(12, 32, 12, bottomClearance),
                      sliver: const SliverToBoxAdapter(
                        child: Center(child: CircularProgressIndicator()),
                      ),
                    )
                  else if (_error != null)
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(12, 24, 12, bottomClearance),
                      sliver: SliverToBoxAdapter(
                        child: Center(
                          child: ExpressiveErrorCard(
                            message: _error!,
                            onRetry: () => _loadSetPosts(_page),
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
                                ? 'No posts match "$_activeFilter" in this set.'
                                : 'No visible posts in this set.',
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
                            final url =
                                post.preferredThumbnailUrl ??
                                post.sampleUrl ??
                                post.fileUrl;
                            final ratingColors = ratingSolidBadgeColors(
                              post.rating,
                            );
                            final normalizedRating = post.rating
                                .trim()
                                .toLowerCase();
                            final ratingCode = normalizedRating.isEmpty
                                ? '?'
                                : normalizedRating[0].toUpperCase();
                            final isGif = post.isAnimated && !post.isVideo;

                            return InkWell(
                              key: ValueKey('set_post_${post.id}'),
                              borderRadius: BorderRadius.circular(12),
                              onTap: () => _openPostAt(index),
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
                                    Positioned(
                                      left: 8,
                                      bottom: 8,
                                      child: IgnorePointer(
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            color: ratingColors.background,
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                          ),
                                          child: Text(
                                            ratingCode,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.labelSmall
                                                ?.copyWith(
                                                  color:
                                                      ratingColors.foreground,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    if (post.isVideo)
                                      Positioned(
                                        left: 8,
                                        top: 8,
                                        child: IgnorePointer(
                                          child: Container(
                                            padding: const EdgeInsets.all(4),
                                            decoration: BoxDecoration(
                                              color: colors.inverseSurface
                                                  .withValues(alpha: 0.88),
                                              borderRadius:
                                                  BorderRadius.circular(12),
                                            ),
                                            child: Icon(
                                              Icons.play_arrow_rounded,
                                              size: 16,
                                              color: colors.onInverseSurface,
                                            ),
                                          ),
                                        ),
                                      )
                                    else if (isGif)
                                      Positioned(
                                        left: 8,
                                        top: 8,
                                        child: IgnorePointer(
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 4,
                                            ),
                                            decoration: BoxDecoration(
                                              color: colors.inverseSurface
                                                  .withValues(alpha: 0.88),
                                              borderRadius:
                                                  BorderRadius.circular(12),
                                            ),
                                            child: Text(
                                              'GIF',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: theme.textTheme.labelSmall
                                                  ?.copyWith(
                                                    color:
                                                        colors.onInverseSurface,
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    if (_canManage)
                                      Positioned(
                                        right: 0,
                                        top: 0,
                                        child: Material(
                                          type: MaterialType.transparency,
                                          child: InkWell(
                                            key: ValueKey(
                                              'set_remove_post_${post.id}',
                                            ),
                                            customBorder: const CircleBorder(),
                                            onTap:
                                                _removingPostIds.contains(
                                                  post.id,
                                                )
                                                ? null
                                                : () =>
                                                      _removePostFromSet(post),
                                            child: SizedBox(
                                              width: 44,
                                              height: 44,
                                              child: Tooltip(
                                                message: 'Remove from set',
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
              searchBarKey: const ValueKey('set_detail_filter_input'),
              controller: _filterController,
              hintText: 'Filter posts in this set…',
              onSubmitted: _applyFilter,
              onClear: () => _applyFilter(''),
              trailingActions: dockActions,
              pager: ListingPagerBar(
                page: _page,
                maxPage: (_isFiltering || _postSet.postIds.isEmpty)
                    ? 750
                    : _totalPages,
                canGoPrevious: _page > 1 && !_isLoadingPosts,
                canGoNext: _canGoNextPage && !_isLoadingPosts,
                isLoading: _isLoadingPosts,
                onPrevious: () => _loadSetPosts(_page - 1),
                onNext: () => _loadSetPosts(_page + 1),
                onJumpToPage: (target) => _loadSetPosts(target),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Shared Private Helpers
// ---------------------------------------------------------------------------

/// Tappable Material 3 stadium pill matching [AppStatusPill] / [AppMetaPill]
/// styling with compact inline spacing inside dense listing cards.
class _TappablePill extends StatelessWidget {
  const _TappablePill({
    super.key,
    required this.icon,
    required this.label,
    this.tone = AppStatusTone.secondary,
    this.backgroundColor,
    this.foregroundColor,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final AppStatusTone tone;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final pill = AppStatusPill(
      icon: icon,
      label: label,
      tone: tone,
      backgroundColor: backgroundColor,
      foregroundColor: foregroundColor,
      useMediumLabel: true,
    );
    if (onTap == null) return pill;
    return Semantics(
      button: true,
      label: label,
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: pill,
      ),
    );
  }
}

String? _discoveryAccountSignature(AccountRepository repo) {
  final account = repo.activeAccount;
  if (account == null) return null;
  return '${account.id}|${account.host}|${account.isAnonymous}|${account.username ?? ''}';
}

void _searchAndPopToRoot(
  BuildContext context,
  void Function(String query)? onSearchTagQuery,
  String query,
) {
  final trimmed = query.trim();
  if (trimmed.isEmpty) return;
  Navigator.of(context).popUntil((route) => route.isFirst);
  onSearchTagQuery?.call(trimmed);
}

String _formatCount(int value) {
  final raw = '$value';
  if (raw.length <= 3) return raw;
  final buffer = StringBuffer();
  final firstGroup = raw.length % 3;
  var index = 0;
  if (firstGroup > 0) {
    buffer.write(raw.substring(0, firstGroup));
    index = firstGroup;
  }
  while (index < raw.length) {
    if (buffer.isNotEmpty) buffer.write(',');
    buffer.write(raw.substring(index, index + 3));
    index += 3;
  }
  return buffer.toString();
}

String _formatDate(DateTime date) {
  final local = date.toLocal();
  final y = local.year.toString().padLeft(4, '0');
  final m = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

String _plainPreview(String raw) {
  final compact = raw
      .replaceAll(RegExp(r'\[/?[a-zA-Z0-9_,=#-]+\]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return compact;
}
