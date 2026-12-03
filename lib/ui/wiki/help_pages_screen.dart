import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/cache/image_cache_service.dart';
import '../../data/posts/post_summary.dart';
import '../../data/wiki/wiki_help_artist_api.dart';
import '../listings/listing_scaffold_widgets.dart';
import '../widgets/dtext_view.dart';
import '../widgets/expressive_ui.dart';
import 'wiki_editor_and_history_sheets.dart';

/// Native Material 3 Help Pages directory (`GET /help/list.json`).
///
/// Groups official e621/e926 help guides into clean categories with instant
/// local search and opens any guide natively via [showNativeHelpPageSheet].
class HelpPagesScreen extends StatefulWidget {
  const HelpPagesScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.api,
    this.cacheService,
    this.onSearchTagQuery,
    this.onOpenWiki,
    this.onOpenPost,
    this.onOpenPostId,
    this.onOpenPoolId,
    this.onOpenTopicId,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final WikiHelpArtistApi? api;
  final ImageCacheService? cacheService;
  final void Function(String query)? onSearchTagQuery;
  final void Function(String title)? onOpenWiki;
  final void Function(PostSummary post)? onOpenPost;
  final void Function(int postId)? onOpenPostId;
  final void Function(int poolId)? onOpenPoolId;
  final void Function(int topicId)? onOpenTopicId;

  @override
  State<HelpPagesScreen> createState() => _HelpPagesScreenState();
}

class _HelpPagesScreenState extends State<HelpPagesScreen>
    with AppScrollToTopStateMixin {
  final _searchController = TextEditingController();
  CancelToken? _cancelToken;

  List<HelpPageItem> _pages = const [];
  String _query = '';
  bool _isLoading = true;
  String? _error;
  String? _lastAccountKey;

  WikiHelpArtistApi get _api =>
      widget.api ?? WikiHelpArtistApi(widget.apiClient);

  String? _accountSignature(AccountRepository repo) {
    final account = repo.activeAccount;
    if (account == null) return null;
    return '${account.id}|${account.host}|${account.isAnonymous}|${account.username ?? ''}';
  }

  @override
  void initState() {
    super.initState();
    _lastAccountKey = _accountSignature(widget.accountRepository);
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadHelpPages();
  }

  @override
  void didUpdateWidget(covariant HelpPagesScreen oldWidget) {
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
    _searchController.dispose();
    super.dispose();
  }

  void _handleAccountChanged() {
    final nextKey = _accountSignature(widget.accountRepository);
    if (nextKey == _lastAccountKey) return;
    _lastAccountKey = nextKey;
    _loadHelpPages();
  }

  Future<void> _loadHelpPages() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) {
      setState(() {
        _isLoading = false;
        _error = 'No active site account selected.';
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
      final fetched = await _api.fetchHelpPages(
        account: account,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      final sorted = [...fetched]
        ..sort(
          (a, b) => a.displayTitle.toLowerCase().compareTo(
            b.displayTitle.toLowerCase(),
          ),
        );
      setState(() {
        _pages = sorted;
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

  List<HelpPageItem> get _filteredPages {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return _pages;
    return _pages
        .where((page) {
          return page.displayTitle.toLowerCase().contains(q) ||
              page.name.toLowerCase().contains(q) ||
              page.wikiPage.toLowerCase().contains(q) ||
              page.related.toLowerCase().contains(q);
        })
        .toList(growable: false);
  }

  void _openHelpPage(HelpPageItem page) {
    final account = widget.accountRepository.activeAccount;
    if (account == null) return;
    showNativeHelpPageSheet(
      context: context,
      apiClient: widget.apiClient,
      account: account,
      idOrName: page.name.isNotEmpty ? page.name : page.id,
      api: _api,
      initialHelpPage: page,
      cacheService: widget.cacheService,
      onSearchTagQuery: widget.onSearchTagQuery,
      onOpenWiki: widget.onOpenWiki,
      onOpenPost: widget.onOpenPost,
      onOpenPostId: widget.onOpenPostId,
      onOpenPoolId: widget.onOpenPoolId,
      onOpenTopicId: widget.onOpenTopicId,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final filtered = _filteredPages;
    final grouped = _groupHelpPages(filtered);

    return Scaffold(
      key: const ValueKey('help_pages_screen'),
      appBar: AppBar(title: const Text('Help & Guides')),
      body: Stack(
        children: [
          Column(
            children: [
              if (_isLoading && _pages.isNotEmpty)
                const LinearProgressIndicator(minHeight: 2),
              Expanded(
                child: ListingStateBody(
                  isLoading: _isLoading,
                  isEmpty: filtered.isEmpty,
                  error: _error,
                  emptyLabel: _pages.isEmpty
                      ? 'No help pages available.'
                      : 'No help guides match "$_query".',
                  onRetry: _loadHelpPages,
                  child: RefreshIndicator(
                    onRefresh: _loadHelpPages,
                    child: ListView(
                      controller: primaryScrollController,
                      padding: EdgeInsets.fromLTRB(
                        12,
                        4,
                        12,
                        listingBottomDockClearanceFor(
                          context,
                          hasSearchBar: true,
                          hasTopRow: true,
                        ),
                      ),
                      children: [
                        for (final group in grouped) ...[
                          AppSectionHeader(
                            icon: group.icon,
                            title: '${group.label} (${group.items.length})',
                            accentColor: colors.primary,
                            padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
                            showTrailingDivider: true,
                          ),
                          for (final page in group.items) ...[
                            Card(
                              key: ValueKey('help_page_card_${page.name}'),
                              elevation: 0,
                              margin: const EdgeInsets.only(bottom: 8),
                              color: colors.surfaceContainerLow,
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap: () => _openHelpPage(page),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 12,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              page.displayTitle,
                                              style: theme.textTheme.titleMedium
                                                  ?.copyWith(
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              'help:${page.name}',
                                              style: theme.textTheme.bodySmall
                                                  ?.copyWith(
                                                    color:
                                                        colors.onSurfaceVariant,
                                                    fontFamily: 'monospace',
                                                  ),
                                            ),
                                            if (page
                                                .relatedSlugs
                                                .isNotEmpty) ...[
                                              const SizedBox(height: 8),
                                              AppStatusPill(
                                                label:
                                                    '${page.relatedSlugs.length} related',
                                                tone: AppStatusTone.neutral,
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Icon(
                                        Icons.chevron_right_rounded,
                                        color: colors.onSurfaceVariant,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: ListingBottomSearchDock(
              searchBarKey: const ValueKey('help_pages_search_field'),
              controller: _searchController,
              hintText: 'Filter help guides…',
              onChanged: (text) => setState(() => _query = text),
              onSubmitted: (text) => setState(() => _query = text),
              onClear: () => setState(() => _query = ''),
              trailingActions: [
                IconButton(
                  tooltip: 'Refresh',
                  onPressed: _isLoading ? null : _loadHelpPages,
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Opens a native Help Page viewer (`GET /help/{idOrName}.json` + its backing
/// `GET /wiki_pages/{wiki_page}.json`), rendering DText content and tappable
/// "Related guides" chips at the bottom.
Future<void> showNativeHelpPageSheet({
  required BuildContext context,
  required E621ApiClient apiClient,
  required SiteAccount account,
  required Object idOrName,
  WikiHelpArtistApi? api,
  HelpPageItem? initialHelpPage,
  ImageCacheService? cacheService,
  void Function(String query)? onSearchTagQuery,
  void Function(String title)? onOpenWiki,
  void Function(PostSummary post)? onOpenPost,
  void Function(int postId)? onOpenPostId,
  void Function(int poolId)? onOpenPoolId,
  void Function(int topicId)? onOpenTopicId,
}) {
  final effectiveApi = api ?? WikiHelpArtistApi(apiClient);
  return showAdaptiveModalSheet<void>(
    context: context,
    maxDialogWidth: 720,
    maxDialogHeight: 800,
    bottomSheetHeightFactor: 0.9,
    builder: (modalContext) => _NativeHelpPageSheetBody(
      apiClient: apiClient,
      api: effectiveApi,
      account: account,
      initialIdOrName: idOrName,
      initialHelpPage: initialHelpPage,
      cacheService: cacheService,
      onSearchTagQuery: onSearchTagQuery,
      onOpenWiki: onOpenWiki,
      onOpenPost: onOpenPost,
      onOpenPostId: onOpenPostId,
      onOpenPoolId: onOpenPoolId,
      onOpenTopicId: onOpenTopicId,
    ),
  );
}

class _NativeHelpPageSheetBody extends StatefulWidget {
  const _NativeHelpPageSheetBody({
    required this.apiClient,
    required this.api,
    required this.account,
    required this.initialIdOrName,
    this.initialHelpPage,
    this.cacheService,
    this.onSearchTagQuery,
    this.onOpenWiki,
    this.onOpenPost,
    this.onOpenPostId,
    this.onOpenPoolId,
    this.onOpenTopicId,
  });

  final E621ApiClient apiClient;
  final WikiHelpArtistApi api;
  final SiteAccount account;
  final Object initialIdOrName;
  final HelpPageItem? initialHelpPage;
  final ImageCacheService? cacheService;
  final void Function(String query)? onSearchTagQuery;
  final void Function(String title)? onOpenWiki;
  final void Function(PostSummary post)? onOpenPost;
  final void Function(int postId)? onOpenPostId;
  final void Function(int poolId)? onOpenPoolId;
  final void Function(int topicId)? onOpenTopicId;

  @override
  State<_NativeHelpPageSheetBody> createState() =>
      _NativeHelpPageSheetBodyState();
}

class _NativeHelpPageSheetBodyState extends State<_NativeHelpPageSheetBody> {
  final List<Object> _historyStack = [];
  CancelToken? _cancelToken;

  late Object _currentIdOrName;
  HelpPageItem? _helpPage;
  WikiPageDetail? _wikiPage;
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _currentIdOrName = widget.initialIdOrName;
    _helpPage = widget.initialHelpPage;
    _loadHelpAndWiki(
      idOrName: _currentIdOrName,
      preloadedHelp: widget.initialHelpPage,
    );
  }

  @override
  void dispose() {
    _cancelToken?.cancel('Disposed');
    super.dispose();
  }

  Future<void> _loadHelpAndWiki({
    required Object idOrName,
    HelpPageItem? preloadedHelp,
  }) async {
    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _currentIdOrName = idOrName;
      _helpPage = preloadedHelp;
      _wikiPage = null;
      _isLoading = true;
      _error = null;
    });

    try {
      final helpPage = await widget.api.fetchHelpPage(
        account: widget.account,
        idOrName: idOrName,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() => _helpPage = helpPage);

      final wikiSlug = helpPage.wikiPage.trim().isNotEmpty
          ? helpPage.wikiPage.trim()
          : helpPage.name.trim();
      final wiki = await widget.api.fetchWikiPage(
        account: widget.account,
        idOrTitle: wikiSlug,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _wikiPage = wiki;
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

  void _navigateToRelated(String slug) {
    _historyStack.add(_currentIdOrName);
    _loadHelpAndWiki(idOrName: slug);
  }

  void _navigateBack() {
    if (_historyStack.isEmpty) return;
    final previous = _historyStack.removeLast();
    _loadHelpAndWiki(idOrName: previous);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final help = _helpPage;
    final wiki = _wikiPage;
    final heading =
        help?.displayTitle ?? '$_currentIdOrName'.replaceAll('_', ' ');

    return Column(
      key: const ValueKey('native_help_page_sheet'),
      children: [
        ExpressiveHeaderBar(
          leading: _historyStack.isNotEmpty
              ? IconButton(
                  key: const ValueKey('help_sheet_back_button'),
                  tooltip: 'Previous guide',
                  onPressed: _navigateBack,
                  icon: const Icon(Icons.arrow_back_rounded),
                )
              : null,
          icon: Icons.help_outline_rounded,
          title: heading,
          subtitle: (help != null && help.wikiPage.isNotEmpty)
              ? 'wiki:${help.wikiPage}'
              : null,
          trailing: [
            IconButton(
              tooltip: 'Close',
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close_rounded),
            ),
          ],
        ),
        const Divider(height: 1),
        Expanded(
          child: ListingStateBody(
            isLoading: _isLoading,
            isEmpty: wiki == null && help == null,
            error: _error,
            emptyLabel: 'Help guide could not be found.',
            onRetry: () => _loadHelpAndWiki(idOrName: _currentIdOrName),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              children: [
                if (wiki != null && wiki.featuredPosts.isNotEmpty) ...[
                  WikiFeaturedPostsStrip(
                    apiClient: widget.apiClient,
                    account: widget.account,
                    postIds: wiki.featuredPosts,
                    cacheService: widget.cacheService,
                    onOpenPost: widget.onOpenPost,
                    onOpenPostId: widget.onOpenPostId,
                  ),
                  const SizedBox(height: 16),
                ],
                if (wiki != null)
                  Card(
                    elevation: 0,
                    margin: EdgeInsets.zero,
                    color: colors.surfaceContainerLow,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: wiki.body.trim().isEmpty
                          ? Text(
                              'This help page has no content yet.',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            )
                          : DTextView(
                              text: wiki.body,
                              baseHost: widget.account.host,
                              onOpenTagSearch: widget.onSearchTagQuery,
                              onOpenWiki: widget.onOpenWiki,
                              onOpenPostId: widget.onOpenPostId,
                              onOpenPoolId: widget.onOpenPoolId,
                              onOpenTopicId: widget.onOpenTopicId,
                            ),
                    ),
                  ),
                if (help != null && help.relatedSlugs.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  const AppSectionHeader(
                    icon: Icons.menu_book_rounded,
                    title: 'Related guides',
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final slug in help.relatedSlugs)
                        ActionChip(
                          key: ValueKey('help_related_chip_$slug'),
                          avatar: const Icon(Icons.article_outlined, size: 16),
                          label: Text(
                            _formatSlugLabel(slug),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onPressed: () => _navigateToRelated(slug),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _HelpCategoryGroup {
  const _HelpCategoryGroup({
    required this.label,
    required this.icon,
    required this.items,
  });

  final String label;
  final IconData icon;
  final List<HelpPageItem> items;
}

List<_HelpCategoryGroup> _groupHelpPages(List<HelpPageItem> pages) {
  final buckets = <String, List<HelpPageItem>>{
    'rules': [],
    'uploading': [],
    'tagging': [],
    'community': [],
    'technical': [],
    'other': [],
  };

  for (final page in pages) {
    final key = '${page.name} ${page.title}'.toLowerCase();
    if (_matchesAny(key, const [
      'rule',
      'code_of_conduct',
      'terms',
      'privacy',
      'takedown',
      'avoid_posting',
      'dnp',
      'ban',
      'rating',
      'guideline',
      'about',
      'faq',
    ])) {
      if (_matchesAny(key, const ['upload', 'replace', 'post_'])) {
        buckets['uploading']!.add(page);
      } else {
        buckets['rules']!.add(page);
      }
    } else if (_matchesAny(key, const [
      'upload',
      'post',
      'pool',
      'set',
      'note',
      'video',
      'flash',
      'replace',
    ])) {
      buckets['uploading']!.add(page);
    } else if (_matchesAny(key, const [
      'tag',
      'wiki',
      'artist',
      'alias',
      'implication',
      'blacklist',
      'dtext',
      'cheatsheet',
      'search',
    ])) {
      buckets['tagging']!.add(page);
    } else if (_matchesAny(key, const [
      'account',
      'user',
      'forum',
      'comment',
      'blip',
      'dmail',
      'ticket',
      'staff',
      'mod',
      'janitor',
    ])) {
      buckets['community']!.add(page);
    } else if (_matchesAny(key, const [
      'api',
      'oauth',
      'rss',
      'irc',
      'discord',
      'developer',
      'export',
    ])) {
      buckets['technical']!.add(page);
    } else {
      buckets['other']!.add(page);
    }
  }

  final specs = <(String, String, IconData)>[
    ('rules', 'Getting Started & Rules', Icons.gavel_rounded),
    ('uploading', 'Uploading & Posts', Icons.cloud_upload_outlined),
    ('tagging', 'Tagging, Search & Wiki', Icons.sell_outlined),
    ('community', 'Community & Account', Icons.groups_outlined),
    ('technical', 'API & Technical', Icons.code_rounded),
    ('other', 'Other Guides', Icons.help_outline_rounded),
  ];

  return [
    for (final (id, label, icon) in specs)
      if (buckets[id]!.isNotEmpty)
        _HelpCategoryGroup(
          label: label,
          icon: icon,
          items: List.unmodifiable(buckets[id]!),
        ),
  ];
}

bool _matchesAny(String haystack, List<String> needles) {
  for (final needle in needles) {
    if (haystack.contains(needle)) return true;
  }
  return false;
}

String _formatSlugLabel(String slug) {
  return slug
      .trim()
      .replaceAll('_', ' ')
      .split(RegExp(r'\s+'))
      .map((w) => w.isEmpty ? '' : '${w[0].toUpperCase()}${w.substring(1)}')
      .join(' ');
}
