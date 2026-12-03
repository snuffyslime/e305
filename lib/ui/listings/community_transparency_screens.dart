import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/cache/listing_page_preloader.dart';
import '../../data/tools/tagger_uploader_tools_api.dart';
import '../widgets/dtext_view.dart';
import '../widgets/expressive_ui.dart';
import 'listing_scaffold_widgets.dart';

enum _AvoidPostingFilter {
  all('All'),
  strict('Strict DNP'),
  conditional('Conditional DNP'),
  inactive('Inactive');

  const _AvoidPostingFilter(this.label);
  final String label;
}

/// Public Do-Not-Post / Conditional-DNP directory browser
/// (`GET /avoid_postings.json`) with DText rules and per-artist Rule History
/// bottom sheet (`GET /avoid_posting_versions.json`).
class AvoidPostingsScreen extends StatefulWidget {
  const AvoidPostingsScreen({
    super.key,
    required this.apiClient,
    required this.accountRepository,
    this.onOpenTagSearch,
    this.onOpenWiki,
    this.onOpenPostId,
    this.onOpenUserName,
    this.onOpenUrl,
  });

  final E621ApiClient apiClient;
  final AccountRepository accountRepository;
  final void Function(String query)? onOpenTagSearch;
  final void Function(String title)? onOpenWiki;
  final void Function(int postId)? onOpenPostId;
  final void Function(String userName)? onOpenUserName;
  final Future<bool> Function(Uri uri)? onOpenUrl;

  @override
  State<AvoidPostingsScreen> createState() => _AvoidPostingsScreenState();
}

class _AvoidPostingsScreenState extends State<AvoidPostingsScreen>
    with AppScrollToTopStateMixin {
  late final TaggerUploaderToolsApi _toolsApi = TaggerUploaderToolsApi(
    widget.apiClient,
  );
  final TextEditingController _searchController = TextEditingController();
  final _preloader = ListingPagePreloader<List<AvoidPostingDirectoryItem>>();
  CancelToken? _cancelToken;
  _AvoidPostingFilter _filter = _AvoidPostingFilter.all;
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  bool _hasNextPage = false;
  List<AvoidPostingDirectoryItem> _items = const [];
  static const int _pageLimit = 40;

  SiteAccount get _account =>
      widget.accountRepository.activeAccount ??
      SiteAccount(id: 'anon', host: 'https://e926.net');

  String _scopeKeyFor(SiteAccount account) =>
      '${account.id}|${_searchController.text.trim()}|${_filter.name}';

  bool? _isActiveQueryFor(_AvoidPostingFilter filter) => switch (filter) {
    _AvoidPostingFilter.all => null,
    _AvoidPostingFilter.strict => true,
    _AvoidPostingFilter.conditional => true,
    _AvoidPostingFilter.inactive => false,
  };

  @override
  void initState() {
    super.initState();
    widget.accountRepository.addListener(_onAccountChanged);
    _loadPage(1);
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_onAccountChanged);
    _cancelToken?.cancel('Disposed');
    _preloader.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _onAccountChanged() {
    if (!mounted) return;
    _preloader.clear();
    _loadPage(1, forceRefresh: true);
  }

  void _schedulePrefetch({
    required SiteAccount account,
    required int page,
    required String scopeKey,
    required bool hasNextPage,
  }) {
    final nameQuery = _searchController.text.trim();
    final isActiveQuery = _isActiveQueryFor(_filter);
    _preloader.schedulePrefetch(
      currentPage: page,
      scopeKey: scopeKey,
      hasNextPage: hasNextPage,
      fetchPage: (targetPage, token) async {
        final items = await _toolsApi.fetchAvoidPostingsDirectory(
          account: account,
          nameMatches: nameQuery,
          isActive: isActiveQuery,
          page: targetPage,
          limit: _pageLimit,
          cancelToken: token,
        );
        return PrefetchedPageResult(
          data: items,
          hasNextPage: items.length >= _pageLimit,
        );
      },
    );
  }

  Future<void> _loadPage(int page, {bool forceRefresh = false}) async {
    final account = _account;
    final scopeKey = _scopeKeyFor(account);
    _preloader.ensureScope(scopeKey);
    if (forceRefresh) {
      _preloader.clear();
    } else {
      final cached = _preloader.getCached(page, scopeKey: scopeKey);
      if (cached != null) {
        _cancelToken?.cancel('Restored cached avoid postings page $page');
        setState(() {
          _page = page;
          _items = cached.data;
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
    final isActiveQuery = _isActiveQueryFor(_filter);
    try {
      final items = await _toolsApi.fetchAvoidPostingsDirectory(
        account: account,
        nameMatches: _searchController.text.trim(),
        isActive: isActiveQuery,
        page: page,
        limit: _pageLimit,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      final hasNextPage = items.length >= _pageLimit;
      _preloader.put(
        page,
        PrefetchedPageResult(data: items, hasNextPage: hasNextPage),
        scopeKey: scopeKey,
      );
      setState(() {
        _items = items;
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
        _error = 'Failed to load avoid posting directory: $error';
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = switch (_filter) {
      _AvoidPostingFilter.all => _items,
      _AvoidPostingFilter.strict =>
        _items.where((item) => item.isStrictDnp).toList(growable: false),
      _AvoidPostingFilter.conditional =>
        _items.where((item) => item.isConditional).toList(growable: false),
      _AvoidPostingFilter.inactive =>
        _items.where((item) => !item.isActive).toList(growable: false),
    };

    return Scaffold(
      appBar: AppBar(title: const Text('Avoid Posting List')),
      body: Column(
        children: [
          ListingTopFilterBar(
            child: ListingFilterChipStrip<_AvoidPostingFilter>(
              options: [
                for (final filter in _AvoidPostingFilter.values)
                  ListingFilterOption(
                    value: filter,
                    label: filter.label,
                    chipKey: ValueKey('avoid_posting_filter_${filter.label}'),
                  ),
              ],
              selectedValue: _filter,
              onSelected: (filter) {
                setState(() => _filter = filter);
                _loadPage(1);
              },
              onReselected: (_) => scrollToTop(),
            ),
          ),
          Expanded(
            child: Stack(
              children: [
                ListingStateBody(
                  isLoading: _isLoading,
                  isEmpty: visible.isEmpty,
                  error: _error,
                  emptyLabel: 'No avoid posting entries matched your filters.',
                  onRetry: () => _loadPage(_page, forceRefresh: true),
                  child: RefreshIndicator(
                    onRefresh: () => _loadPage(_page, forceRefresh: true),
                    child: ListView.separated(
                      controller: primaryScrollController,
                      padding: EdgeInsets.fromLTRB(
                        12,
                        8,
                        12,
                        listingBottomDockClearanceFor(
                          context,
                          hasSearchBar: true,
                          hasTopRow: true,
                        ),
                      ),
                      itemCount: visible.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) => _AvoidPostingCard(
                        item: visible[index],
                        baseHost: _account.host,
                        onOpenTagSearch: widget.onOpenTagSearch,
                        onOpenWiki: widget.onOpenWiki,
                        onOpenPostId: widget.onOpenPostId,
                        onOpenUrl: widget.onOpenUrl,
                        onOpenRuleHistory: () => _showAvoidPostingHistorySheet(
                          context: context,
                          toolsApi: _toolsApi,
                          account: _account,
                          artistName: visible[index].artistName,
                          onOpenTagSearch: widget.onOpenTagSearch,
                          onOpenWiki: widget.onOpenWiki,
                          onOpenPostId: widget.onOpenPostId,
                          onOpenUserName: widget.onOpenUserName,
                          onOpenUrl: widget.onOpenUrl,
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: ListingBottomSearchDock(
                    searchBarKey: const ValueKey('avoid_postings_search_field'),
                    controller: _searchController,
                    hintText: 'Search artist name…',
                    onSubmitted: (_) => _loadPage(1),
                    onClear: () => _loadPage(1),
                    trailingActions: [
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
                      isLoading: _isLoading,
                      canGoPrevious: _page > 1 && !_isLoading,
                      canGoNext: _hasNextPage && !_isLoading,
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

class _AvoidPostingCard extends StatelessWidget {
  const _AvoidPostingCard({
    required this.item,
    required this.baseHost,
    required this.onOpenRuleHistory,
    this.onOpenTagSearch,
    this.onOpenWiki,
    this.onOpenPostId,
    this.onOpenUrl,
  });

  final AvoidPostingDirectoryItem item;
  final String baseHost;
  final VoidCallback onOpenRuleHistory;
  final void Function(String query)? onOpenTagSearch;
  final void Function(String title)? onOpenWiki;
  final void Function(int postId)? onOpenPostId;
  final Future<bool> Function(Uri uri)? onOpenUrl;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final String statusLabel;
    final AppStatusTone statusTone;
    if (!item.isActive) {
      statusLabel = 'Inactive';
      statusTone = AppStatusTone.neutral;
    } else if (item.isConditional) {
      statusLabel = 'Conditional DNP';
      statusTone = AppStatusTone.tertiary;
    } else {
      statusLabel = 'Strict DNP';
      statusTone = AppStatusTone.error;
    }

    return Card(
      key: ValueKey('avoid_posting_card_${item.id}'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  if (onOpenTagSearch != null &&
                      item.artistName.trim().isNotEmpty)
                    InkWell(
                      key: ValueKey('avoid_posting_artist_${item.id}'),
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => onOpenTagSearch!(item.artistName.trim()),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 2,
                          vertical: 2,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.brush_outlined,
                              size: 18,
                              color: colors.primary,
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                item.artistName,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  color: colors.primary,
                                  fontWeight: FontWeight.w700,
                                  decoration: TextDecoration.underline,
                                  decorationColor: colors.primary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    Text(
                      item.artistName,
                      key: ValueKey('avoid_posting_artist_${item.id}'),
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  AppStatusPill(label: statusLabel, tone: statusTone),
                ],
              ),
            ),
            if (item.groupName.trim().isNotEmpty) ...[
              const SizedBox(height: 4),
              if (onOpenTagSearch != null)
                AppTagDiffChip(
                  key: ValueKey('avoid_posting_group_${item.id}'),
                  icon: Icons.group_outlined,
                  label: item.groupName.trim(),
                  tone: AppTagDiffTone.accent,
                  onTap: () => onOpenTagSearch!(item.groupName.trim()),
                )
              else
                AppMetaPill(
                  icon: Icons.group_outlined,
                  label: item.groupName.trim(),
                ),
            ],
            if (item.otherNames.isNotEmpty) ...[
              const SizedBox(height: 8),
              if (onOpenTagSearch != null)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Aliases:',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    for (final alias in item.otherNames)
                      if (alias.trim().isNotEmpty)
                        AppTagDiffChip(
                          key: ValueKey(
                            'avoid_posting_alias_${item.id}_${alias.trim()}',
                          ),
                          label: alias.trim(),
                          tone: AppTagDiffTone.neutral,
                          onTap: () => onOpenTagSearch!(alias.trim()),
                        ),
                  ],
                )
              else
                Text(
                  'Aliases: ${item.otherNames.join(', ')}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
            ],
            const SizedBox(height: 8),
            if (item.details.trim().isNotEmpty)
              DTextView(
                text: item.details,
                baseHost: baseHost,
                onOpenTagSearch: onOpenTagSearch,
                onOpenWiki: onOpenWiki,
                onOpenPostId: onOpenPostId,
                onOpenUrl: onOpenUrl,
              )
            else
              Text(
                item.isActive
                    ? 'Do not upload any artwork by this artist.'
                    : 'This avoid posting rule is currently inactive.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  if (item.updatedAt != null)
                    Text(
                      'Updated ${_formatShortDate(item.updatedAt!)}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    )
                  else
                    const SizedBox.shrink(),
                  TextButton.icon(
                    key: ValueKey('avoid_posting_history_${item.id}'),
                    onPressed: onOpenRuleHistory,
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 32),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                    ),
                    icon: const Icon(Icons.history_rounded, size: 18),
                    label: const Text('Rule History'),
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

Future<void> _showAvoidPostingHistorySheet({
  required BuildContext context,
  required TaggerUploaderToolsApi toolsApi,
  required SiteAccount account,
  required String artistName,
  void Function(String query)? onOpenTagSearch,
  void Function(String title)? onOpenWiki,
  void Function(int postId)? onOpenPostId,
  void Function(String userName)? onOpenUserName,
  Future<bool> Function(Uri uri)? onOpenUrl,
}) {
  return showAdaptiveModalSheet<void>(
    context: context,
    bottomSheetHeightFactor: 0.85,
    builder: (context) => _AvoidPostingHistoryContent(
      toolsApi: toolsApi,
      account: account,
      artistName: artistName,
      onOpenTagSearch: onOpenTagSearch,
      onOpenWiki: onOpenWiki,
      onOpenPostId: onOpenPostId,
      onOpenUserName: onOpenUserName,
      onOpenUrl: onOpenUrl,
    ),
  );
}

class _AvoidPostingHistoryContent extends StatefulWidget {
  const _AvoidPostingHistoryContent({
    required this.toolsApi,
    required this.account,
    required this.artistName,
    this.onOpenTagSearch,
    this.onOpenWiki,
    this.onOpenPostId,
    this.onOpenUserName,
    this.onOpenUrl,
  });

  final TaggerUploaderToolsApi toolsApi;
  final SiteAccount account;
  final String artistName;
  final void Function(String query)? onOpenTagSearch;
  final void Function(String title)? onOpenWiki;
  final void Function(int postId)? onOpenPostId;
  final void Function(String userName)? onOpenUserName;
  final Future<bool> Function(Uri uri)? onOpenUrl;

  @override
  State<_AvoidPostingHistoryContent> createState() =>
      _AvoidPostingHistoryContentState();
}

class _AvoidPostingHistoryContentState
    extends State<_AvoidPostingHistoryContent> {
  bool _isLoading = true;
  String? _error;
  List<AvoidPostingVersionItem> _versions = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final versions = await widget.toolsApi.fetchAvoidPostingVersions(
        account: widget.account,
        artistName: widget.artistName,
      );
      if (!mounted) return;
      setState(() {
        _versions = versions;
        _isLoading = false;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = 'Failed to load rule history: $error';
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExpressiveHeaderBar(
          icon: Icons.history_rounded,
          title: 'Rule History: ${widget.artistName}',
          subtitle: 'Avoid posting revisions over time',
          trailing: [
            if (widget.onOpenTagSearch != null &&
                widget.artistName.trim().isNotEmpty)
              IconButton(
                key: const ValueKey('avoid_posting_history_search_artist'),
                tooltip: 'Search ${widget.artistName}',
                onPressed: () {
                  Navigator.of(context).pop();
                  widget.onOpenTagSearch!(widget.artistName.trim());
                },
                icon: const Icon(Icons.search_rounded),
              ),
            IconButton(
              tooltip: 'Refresh',
              onPressed: _isLoading ? null : _load,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        const Divider(height: 1),
        Expanded(
          child: ListingStateBody(
            isLoading: _isLoading,
            isEmpty: _versions.isEmpty,
            error: _error,
            emptyLabel: 'No revision history available for this artist.',
            onRetry: _load,
            child: ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: _versions.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final version = _versions[index];
                final updater =
                    version.updaterName ?? 'User #${version.updaterId}';
                final updaterTarget =
                    version.updaterName != null &&
                        version.updaterName!.trim().isNotEmpty
                    ? version.updaterName!.trim()
                    : (version.updaterId > 0 ? '${version.updaterId}' : null);
                final canOpenUpdater =
                    updaterTarget != null && widget.onOpenUserName != null;
                return Card(
                  elevation: 0,
                  margin: EdgeInsets.zero,
                  color: colors.surfaceContainerLow,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            AppStatusPill(
                              label: version.isActive ? 'Active' : 'Inactive',
                              tone: version.isActive
                                  ? AppStatusTone.error
                                  : AppStatusTone.neutral,
                            ),
                            if (canOpenUpdater)
                              InkWell(
                                key: ValueKey(
                                  'avoid_posting_history_updater_${version.id}',
                                ),
                                borderRadius: BorderRadius.circular(8),
                                onTap: () {
                                  Navigator.of(context).pop();
                                  widget.onOpenUserName!(updaterTarget);
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 2,
                                    vertical: 2,
                                  ),
                                  child: Text(
                                    'Revision #${version.id} by $updater',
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
                                'Revision #${version.id} by $updater',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            if (version.updatedAt != null)
                              Text(
                                _formatShortDate(version.updatedAt!),
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (version.details.trim().isNotEmpty)
                          DTextView(
                            text: version.details,
                            baseHost: widget.account.host,
                            onOpenTagSearch: widget.onOpenTagSearch == null
                                ? null
                                : (query) {
                                    Navigator.of(context).pop();
                                    widget.onOpenTagSearch!(query);
                                  },
                            onOpenWiki: widget.onOpenWiki == null
                                ? null
                                : (title) {
                                    Navigator.of(context).pop();
                                    widget.onOpenWiki!(title);
                                  },
                            onOpenPostId: widget.onOpenPostId == null
                                ? null
                                : (postId) {
                                    Navigator.of(context).pop();
                                    widget.onOpenPostId!(postId);
                                  },
                            onOpenUrl: widget.onOpenUrl,
                          )
                        else
                          Text(
                            'No conditional details (strict Do Not Post).',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// Public moderation transparency log (`GET /mod_actions.json`) with grouped
/// category filter chips, creator username filter, and formatted event details.
class ModActionsScreen extends StatefulWidget {
  const ModActionsScreen({
    super.key,
    required this.apiClient,
    required this.accountRepository,
    this.onOpenPostId,
    this.onOpenUserName,
    this.onOpenTagSearch,
    this.onOpenWiki,
    this.onOpenPoolId,
    this.onOpenForumTopicId,
    this.onOpenSetId,
    this.onOpenArtistName,
  });

  final E621ApiClient apiClient;
  final AccountRepository accountRepository;
  final void Function(int postId)? onOpenPostId;
  final void Function(String userName)? onOpenUserName;
  final void Function(String query)? onOpenTagSearch;
  final void Function(String title)? onOpenWiki;
  final void Function(int poolId)? onOpenPoolId;
  final void Function(int topicId)? onOpenForumTopicId;
  final void Function(int setId)? onOpenSetId;
  final void Function(String artistName)? onOpenArtistName;

  @override
  State<ModActionsScreen> createState() => _ModActionsScreenState();
}

class _ModActionsScreenState extends State<ModActionsScreen>
    with AppScrollToTopStateMixin {
  late final TaggerUploaderToolsApi _toolsApi = TaggerUploaderToolsApi(
    widget.apiClient,
  );
  final TextEditingController _creatorController = TextEditingController();
  final _preloader = ListingPagePreloader<List<ModActionItem>>();
  CancelToken? _cancelToken;
  ModActionCategory _category = ModActionCategory.all;
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  bool _hasNextPage = false;
  List<ModActionItem> _items = const [];
  static const int _pageLimit = 40;

  SiteAccount get _account =>
      widget.accountRepository.activeAccount ??
      SiteAccount(id: 'anon', host: 'https://e926.net');

  String _scopeKeyFor(SiteAccount account) =>
      '${account.id}|${_creatorController.text.trim()}';

  @override
  void initState() {
    super.initState();
    widget.accountRepository.addListener(_onAccountChanged);
    _loadPage(1);
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_onAccountChanged);
    _cancelToken?.cancel('Disposed');
    _preloader.dispose();
    _creatorController.dispose();
    super.dispose();
  }

  void _onAccountChanged() {
    if (!mounted) return;
    _preloader.clear();
    _loadPage(1, forceRefresh: true);
  }

  void _schedulePrefetch({
    required SiteAccount account,
    required int page,
    required String scopeKey,
    required bool hasNextPage,
  }) {
    final creatorName = _creatorController.text.trim();
    _preloader.schedulePrefetch(
      currentPage: page,
      scopeKey: scopeKey,
      hasNextPage: hasNextPage,
      fetchPage: (targetPage, token) async {
        final items = await _toolsApi.fetchModActions(
          account: account,
          creatorName: creatorName,
          page: targetPage,
          limit: _pageLimit,
          cancelToken: token,
        );
        return PrefetchedPageResult(
          data: items,
          hasNextPage: items.length >= _pageLimit,
        );
      },
    );
  }

  Future<void> _loadPage(int page, {bool forceRefresh = false}) async {
    final account = _account;
    final scopeKey = _scopeKeyFor(account);
    _preloader.ensureScope(scopeKey);
    if (forceRefresh) {
      _preloader.clear();
    } else {
      final cached = _preloader.getCached(page, scopeKey: scopeKey);
      if (cached != null) {
        _cancelToken?.cancel('Restored cached mod actions page $page');
        setState(() {
          _page = page;
          _items = cached.data;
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
      final items = await _toolsApi.fetchModActions(
        account: account,
        creatorName: _creatorController.text.trim(),
        page: page,
        limit: _pageLimit,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      final hasNextPage = items.length >= _pageLimit;
      _preloader.put(
        page,
        PrefetchedPageResult(data: items, hasNextPage: hasNextPage),
        scopeKey: scopeKey,
      );
      setState(() {
        _items = items;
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
        _error = 'Failed to load moderation log: $error';
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = _category == ModActionCategory.all
        ? _items
        : _items
              .where((item) => item.category == _category)
              .toList(growable: false);

    return Scaffold(
      appBar: AppBar(title: const Text('Mod Actions Log')),
      body: Column(
        children: [
          ListingTopFilterBar(
            child: ListingFilterChipStrip<ModActionCategory>(
              options: [
                for (final category in ModActionCategory.values)
                  ListingFilterOption(
                    value: category,
                    label: category.label,
                    chipKey: ValueKey('mod_action_cat_${category.label}'),
                  ),
              ],
              selectedValue: _category,
              onSelected: (category) => setState(() => _category = category),
              onReselected: (_) => scrollToTop(),
            ),
          ),
          Expanded(
            child: Stack(
              children: [
                ListingStateBody(
                  isLoading: _isLoading,
                  isEmpty: visible.isEmpty,
                  error: _error,
                  emptyLabel: 'No moderation actions matched your filter.',
                  onRetry: () => _loadPage(_page, forceRefresh: true),
                  child: RefreshIndicator(
                    onRefresh: () => _loadPage(_page, forceRefresh: true),
                    child: ListView.separated(
                      controller: primaryScrollController,
                      padding: EdgeInsets.fromLTRB(
                        12,
                        8,
                        12,
                        listingBottomDockClearanceFor(
                          context,
                          hasSearchBar: true,
                          hasTopRow: true,
                        ),
                      ),
                      itemCount: visible.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final actionItem = visible[index];
                        return _ModActionCard(
                          item: actionItem,
                          baseHost: _account.host,
                          onSelectCategory:
                              actionItem.category == ModActionCategory.all
                              ? null
                              : () => setState(() {
                                  _category = _category == actionItem.category
                                      ? ModActionCategory.all
                                      : actionItem.category;
                                }),
                          onOpenPostId: widget.onOpenPostId,
                          onOpenUserName: widget.onOpenUserName,
                          onOpenTagSearch: widget.onOpenTagSearch,
                          onOpenWiki: widget.onOpenWiki,
                          onOpenPoolId: widget.onOpenPoolId,
                          onOpenForumTopicId: widget.onOpenForumTopicId,
                          onOpenSetId: widget.onOpenSetId,
                          onOpenArtistName: widget.onOpenArtistName,
                          onOpenTakedownId: (takedownId) =>
                              showTakedownDetailSheet(
                                context: context,
                                toolsApi: _toolsApi,
                                account: _account,
                                takedownId: takedownId,
                                onOpenPostId: widget.onOpenPostId,
                                onOpenTagSearch: widget.onOpenTagSearch,
                                onOpenUserName: widget.onOpenUserName,
                                onOpenWiki: widget.onOpenWiki,
                              ),
                        );
                      },
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: ListingBottomSearchDock(
                    searchBarKey: const ValueKey('mod_actions_creator_field'),
                    controller: _creatorController,
                    hintText: 'Moderator username…',
                    onSubmitted: (_) => _loadPage(1),
                    onClear: () => _loadPage(1),
                    trailingActions: [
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
                      isLoading: _isLoading,
                      canGoPrevious: _page > 1 && !_isLoading,
                      canGoNext: _hasNextPage && !_isLoading,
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

class _ModActionCard extends StatelessWidget {
  const _ModActionCard({
    required this.item,
    required this.baseHost,
    this.onSelectCategory,
    this.onOpenPostId,
    this.onOpenUserName,
    this.onOpenTagSearch,
    this.onOpenWiki,
    this.onOpenPoolId,
    this.onOpenForumTopicId,
    this.onOpenSetId,
    this.onOpenArtistName,
    this.onOpenTakedownId,
  });

  final ModActionItem item;
  final String baseHost;
  final VoidCallback? onSelectCategory;
  final void Function(int postId)? onOpenPostId;
  final void Function(String userName)? onOpenUserName;
  final void Function(String query)? onOpenTagSearch;
  final void Function(String title)? onOpenWiki;
  final void Function(int poolId)? onOpenPoolId;
  final void Function(int topicId)? onOpenForumTopicId;
  final void Function(int setId)? onOpenSetId;
  final void Function(String artistName)? onOpenArtistName;
  final void Function(int takedownId)? onOpenTakedownId;

  static const Set<String> _dtextValueKeys = {
    'reason',
    'desc',
    'description',
    'details',
    'body',
    'notes',
  };

  int? _asInt(dynamic raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw.trim());
    return null;
  }

  String? _asNonEmptyString(dynamic raw) {
    if (raw == null) return null;
    final trimmed = '$raw'.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  List<Widget> _buildEntityActionChips() {
    final chips = <Widget>[];
    final seen = <String>{};
    final values = item.values;
    final actionLower = item.action.trim().toLowerCase();

    void addChip({
      required String kind,
      required String dedupeKey,
      required IconData icon,
      required String label,
      required VoidCallback onPressed,
    }) {
      final token = '$kind:${dedupeKey.toLowerCase()}';
      if (!seen.add(token)) return;
      chips.add(
        ActionChip(
          key: ValueKey('mod_action_chip_${item.id}_${kind}_$dedupeKey'),
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          avatar: Icon(icon, size: 18),
          label: Text(label),
          onPressed: onPressed,
        ),
      );
    }

    void addPost(dynamic raw, {String prefix = 'Post'}) {
      final id = _asInt(raw);
      if (id == null || id <= 0) return;
      final VoidCallback? cb = onOpenPostId != null
          ? () => onOpenPostId!(id)
          : (onOpenTagSearch != null ? () => onOpenTagSearch!('id:$id') : null);
      if (cb == null) return;
      addChip(
        kind: 'post',
        dedupeKey: '$id',
        icon: Icons.image_outlined,
        label: '$prefix #$id',
        onPressed: cb,
      );
    }

    void addUserName(dynamic raw, {String prefix = 'User'}) {
      final name = _asNonEmptyString(raw);
      if (name == null || onOpenUserName == null) return;
      addChip(
        kind: 'user',
        dedupeKey: name,
        icon: Icons.person_outline_rounded,
        label: '$prefix: $name',
        onPressed: () => onOpenUserName!(name),
      );
    }

    void addUserId(dynamic raw, {String prefix = 'User'}) {
      final id = _asInt(raw);
      if (id == null || id <= 0 || onOpenUserName == null) return;
      addChip(
        kind: 'user',
        dedupeKey: '$id',
        icon: Icons.person_outline_rounded,
        label: '$prefix #$id',
        onPressed: () => onOpenUserName!('$id'),
      );
    }

    void addArtist(dynamic raw, {String prefix = 'Artist'}) {
      final name = _asNonEmptyString(raw);
      final handler = onOpenArtistName ?? onOpenTagSearch;
      if (name == null || handler == null) return;
      addChip(
        kind: 'artist',
        dedupeKey: name,
        icon: Icons.brush_outlined,
        label: '$prefix: $name',
        onPressed: () => handler(name),
      );
    }

    void addTag(dynamic raw, {String prefix = 'Tag'}) {
      final tag = _asNonEmptyString(raw);
      if (tag == null || onOpenTagSearch == null) return;
      addChip(
        kind: 'tag',
        dedupeKey: tag,
        icon: Icons.label_outline_rounded,
        label: '$prefix: $tag',
        onPressed: () => onOpenTagSearch!(tag),
      );
    }

    void addWiki(dynamic raw, {String prefix = 'Wiki'}) {
      final title = _asNonEmptyString(raw);
      final VoidCallback? cb = title == null
          ? null
          : (onOpenWiki != null
                ? () => onOpenWiki!(title)
                : (onOpenTagSearch != null
                      ? () => onOpenTagSearch!(title)
                      : null));
      if (title == null || cb == null) return;
      addChip(
        kind: 'wiki',
        dedupeKey: title,
        icon: Icons.menu_book_outlined,
        label: '$prefix: $title',
        onPressed: cb,
      );
    }

    void addPool(dynamic rawId, {dynamic rawName}) {
      final id = _asInt(rawId);
      if (id == null || id <= 0) return;
      final name = _asNonEmptyString(rawName);
      final VoidCallback? cb = onOpenPoolId != null
          ? () => onOpenPoolId!(id)
          : (onOpenTagSearch != null
                ? () => onOpenTagSearch!('pool:$id')
                : null);
      if (cb == null) return;
      addChip(
        kind: 'pool',
        dedupeKey: '$id',
        icon: Icons.collections_bookmark_outlined,
        label: name != null ? 'Pool: $name (#$id)' : 'Pool #$id',
        onPressed: cb,
      );
    }

    void addForumTopic(dynamic rawId, {dynamic rawTitle}) {
      final id = _asInt(rawId);
      if (id == null || id <= 0 || onOpenForumTopicId == null) return;
      final title = _asNonEmptyString(rawTitle);
      addChip(
        kind: 'forum_topic',
        dedupeKey: '$id',
        icon: Icons.forum_outlined,
        label: title != null ? 'Topic: $title' : 'Forum Topic #$id',
        onPressed: () => onOpenForumTopicId!(id),
      );
    }

    void addSet(dynamic rawId, {dynamic rawName, dynamic rawShortname}) {
      final id = _asInt(rawId);
      if (id == null || id <= 0) return;
      final name = _asNonEmptyString(rawName);
      final shortname = _asNonEmptyString(rawShortname);
      final VoidCallback? cb = onOpenSetId != null
          ? () => onOpenSetId!(id)
          : (onOpenTagSearch != null
                ? () => onOpenTagSearch!('set:${shortname ?? id}')
                : null);
      if (cb == null) return;
      addChip(
        kind: 'set',
        dedupeKey: '$id',
        icon: Icons.folder_special_outlined,
        label: name != null ? 'Set: $name (#$id)' : 'Set #$id',
        onPressed: cb,
      );
    }

    void addTakedown(dynamic rawId) {
      final id = _asInt(rawId);
      if (id == null || id <= 0 || onOpenTakedownId == null) return;
      addChip(
        kind: 'takedown',
        dedupeKey: '$id',
        icon: Icons.gavel_rounded,
        label: 'Takedown #$id',
        onPressed: () => onOpenTakedownId!(id),
      );
    }

    // 1. Posts
    addPost(values['post_id']);
    addPost(values['parent_id'], prefix: 'Parent');
    addPost(values['other_post_id']);
    addPost(values['target_post_id']);
    addPost(values['replacement_post_id']);
    final rawPostIds = values['post_ids'];
    if (rawPostIds is List) {
      for (final raw in rawPostIds.take(6)) {
        addPost(raw);
      }
    }

    // 2. Users
    final hasExplicitUserName =
        _asNonEmptyString(values['user_name']) != null ||
        _asNonEmptyString(values['username']) != null ||
        _asNonEmptyString(values['target_user_name']) != null;
    addUserName(values['user_name']);
    addUserName(values['username']);
    addUserName(values['target_user_name']);
    addUserName(values['banner_name'], prefix: 'Banner');
    addUserName(values['updater_name'], prefix: 'Updater');
    if (actionLower.startsWith('user_') ||
        actionLower.startsWith('admin_user_')) {
      addUserName(values['old_name'], prefix: 'Old user');
      addUserName(values['new_name'], prefix: 'New user');
    }
    if (!hasExplicitUserName) {
      addUserId(values['user_id']);
      addUserId(values['target_user_id']);
    }
    addUserId(values['accused_id'], prefix: 'Accused');

    // 3. Artists
    addArtist(values['artist_name']);
    if (actionLower.startsWith('artist_') ||
        actionLower.startsWith('avoid_posting_')) {
      addArtist(values['old_name'], prefix: 'Old artist');
      addArtist(values['new_name'], prefix: 'New artist');
      addArtist(values['name']);
      final otherNames = values['other_names'];
      if (otherNames is List) {
        for (final alias in otherNames.take(4)) {
          addArtist(alias, prefix: 'Alias');
        }
      }
    }

    // 4. Tags
    addTag(values['tag_name']);
    addTag(values['tag']);
    addTag(values['antecedent']);
    addTag(values['antecedent_name']);
    addTag(values['consequent']);
    addTag(values['consequent_name']);
    addTag(values['old_tag']);
    addTag(values['new_tag']);
    if (actionLower == 'mass_update' ||
        actionLower == 'nuke_tag' ||
        actionLower.startsWith('tag_') ||
        actionLower.startsWith('search_trend')) {
      addTag(values['query'], prefix: 'Search');
    }
    final rawTags = values['tags'];
    if (rawTags is List) {
      for (final tag in rawTags.take(6)) {
        addTag(tag);
      }
    }

    // 5. Wikis
    addWiki(values['wiki_page_title']);
    addWiki(values['wiki_page']);
    if (actionLower.startsWith('wiki_')) {
      addWiki(values['old_title'], prefix: 'Old wiki');
      addWiki(values['new_title'], prefix: 'New wiki');
      addWiki(values['title']);
    }
    if (_asNonEmptyString(values['wiki_page_title']) == null &&
        _asNonEmptyString(values['wiki_page']) == null &&
        _asNonEmptyString(values['title']) == null) {
      final wikiId = _asInt(values['wiki_page_id']);
      if (wikiId != null && wikiId > 0 && onOpenWiki != null) {
        addChip(
          kind: 'wiki',
          dedupeKey: '$wikiId',
          icon: Icons.menu_book_outlined,
          label: 'Wiki #$wikiId',
          onPressed: () => onOpenWiki!('$wikiId'),
        );
      }
    }

    // 6. Pools
    addPool(values['pool_id'], rawName: values['pool_name']);

    // 7. Forum Topics
    addForumTopic(
      values['forum_topic_id'] ?? values['topic_id'],
      rawTitle: values['forum_topic_title'],
    );

    // 8. Post Sets
    addSet(
      values['post_set_id'] ?? values['set_id'],
      rawName: values['set_name'],
      rawShortname: values['shortname'],
    );

    // 9. Takedowns
    addTakedown(values['takedown_id']);

    // 10. Generic subject_type / subject_id
    final subjectType = _asNonEmptyString(values['subject_type'])
        ?.toLowerCase();
    final subjectId = values['subject_id'];
    if (subjectType != null && subjectId != null) {
      switch (subjectType) {
        case 'post':
          addPost(subjectId);
        case 'user':
          addUserId(subjectId);
        case 'artist':
          addArtist(values['subject_name'] ?? values['artist_name']);
        case 'wiki' || 'wiki_page':
          addWiki(values['subject_title'] ?? '$subjectId');
        case 'pool':
          addPool(subjectId);
        case 'forum_topic' || 'topic':
          addForumTopic(subjectId);
        case 'set' || 'post_set':
          addSet(subjectId);
        case 'takedown':
          addTakedown(subjectId);
        case 'tag':
          addTag(subjectId);
      }
    }

    return chips;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final actor = item.creatorName ?? 'Staff #${item.creatorId}';
    final actorTarget =
        item.creatorName != null && item.creatorName!.trim().isNotEmpty
        ? item.creatorName!.trim()
        : (item.creatorId > 0 ? '${item.creatorId}' : null);
    final canOpenActor = actorTarget != null && onOpenUserName != null;
    final entries = item.formattedValueEntries;
    final rawKeysByLabel = <String, String>{
      for (final rawKey in item.values.keys)
        rawKey
            .split('_')
            .where((p) => p.isNotEmpty)
            .map((p) => '${p[0].toUpperCase()}${p.substring(1)}')
            .join(' '): rawKey
            .trim()
            .toLowerCase(),
    };
    final entityChips = _buildEntityActionChips();

    final actionPill = AppStatusPill(
      label: item.actionLabel,
      tone: AppStatusTone.secondary,
    );

    final actorMetaText = Text(
      'By $actor · Action #${item.id}',
      style: theme.textTheme.bodySmall?.copyWith(
        color: canOpenActor ? colors.primary : colors.onSurfaceVariant,
        fontWeight: FontWeight.w600,
      ),
    );

    return Card(
      key: ValueKey('mod_action_card_${item.id}'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  if (onSelectCategory != null)
                    Tooltip(
                      message: 'Filter by ${item.category.label}',
                      child: InkWell(
                        key: ValueKey('mod_action_category_pill_${item.id}'),
                        customBorder: const StadiumBorder(),
                        onTap: onSelectCategory,
                        child: actionPill,
                      ),
                    )
                  else
                    actionPill,
                  if (item.createdAt != null)
                    Text(
                      _formatShortDate(item.createdAt!),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            if (canOpenActor)
              InkWell(
                key: ValueKey('mod_action_actor_${item.id}'),
                borderRadius: BorderRadius.circular(8),
                onTap: () => onOpenUserName!(actorTarget),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: actorMetaText,
                ),
              )
            else
              actorMetaText,
            if (entries.isNotEmpty) ...[
              const SizedBox(height: 8),
              for (final entry in entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: _dtextValueKeys.contains(rawKeysByLabel[entry.key])
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${entry.key}:',
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: colors.onSurface,
                              ),
                            ),
                            const SizedBox(height: 2),
                            DTextView(
                              text: entry.value,
                              baseHost: baseHost,
                              textStyle: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                              onOpenTagSearch: onOpenTagSearch,
                              onOpenPostId: onOpenPostId,
                              onOpenWiki: onOpenWiki,
                              onOpenPoolId: onOpenPoolId,
                              onOpenTopicId: onOpenForumTopicId,
                            ),
                          ],
                        )
                      : Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: '${entry.key}: ',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: colors.onSurface,
                                ),
                              ),
                              TextSpan(
                                text: entry.value,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                ),
            ],
            if (entityChips.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: entityChips),
            ],
          ],
        ),
      ),
    );
  }
}

enum _TakedownStatusFilter {
  all('All', null),
  pending('Pending', 'pending'),
  approved('Approved', 'approved'),
  partial('Partial', 'partial'),
  denied('Denied', 'denied');

  const _TakedownStatusFilter(this.label, this.apiValue);
  final String label;
  final String? apiValue;
}

/// Public Takedowns transparency browser (`GET /takedowns.json`) with native
/// `takedown #<id>` lookup (`GET /takedowns/{id}.json`) and guided artist
/// takedown request submission (`POST /takedowns.json`).
class TakedownsScreen extends StatefulWidget {
  const TakedownsScreen({
    super.key,
    required this.apiClient,
    required this.accountRepository,
    this.onOpenPostId,
    this.onOpenTagSearch,
    this.onOpenUserName,
    this.onOpenWiki,
    this.onOpenUrl,
  });

  final E621ApiClient apiClient;
  final AccountRepository accountRepository;
  final void Function(int postId)? onOpenPostId;
  final void Function(String query)? onOpenTagSearch;
  final void Function(String userName)? onOpenUserName;
  final void Function(String title)? onOpenWiki;
  final Future<bool> Function(Uri uri)? onOpenUrl;

  @override
  State<TakedownsScreen> createState() => _TakedownsScreenState();
}

class _TakedownsScreenState extends State<TakedownsScreen>
    with AppScrollToTopStateMixin {
  late final TaggerUploaderToolsApi _toolsApi = TaggerUploaderToolsApi(
    widget.apiClient,
  );
  final TextEditingController _vericodeController = TextEditingController();
  final _preloader = ListingPagePreloader<List<TakedownItem>>();
  CancelToken? _cancelToken;
  _TakedownStatusFilter _statusFilter = _TakedownStatusFilter.all;
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  bool _hasNextPage = false;
  List<TakedownItem> _items = const [];
  static const int _pageLimit = 40;

  SiteAccount get _account =>
      widget.accountRepository.activeAccount ??
      SiteAccount(id: 'anon', host: 'https://e926.net');

  String _scopeKeyFor(SiteAccount account) =>
      '${account.id}|${_statusFilter.name}|${_vericodeController.text.trim()}';

  @override
  void initState() {
    super.initState();
    widget.accountRepository.addListener(_onAccountChanged);
    _loadPage(1);
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_onAccountChanged);
    _cancelToken?.cancel('Disposed');
    _preloader.dispose();
    _vericodeController.dispose();
    super.dispose();
  }

  void _onAccountChanged() {
    if (!mounted) return;
    _preloader.clear();
    _loadPage(1, forceRefresh: true);
  }

  void _schedulePrefetch({
    required SiteAccount account,
    required int page,
    required String scopeKey,
    required bool hasNextPage,
  }) {
    final status = _statusFilter.apiValue;
    final vericode = _vericodeController.text.trim();
    _preloader.schedulePrefetch(
      currentPage: page,
      scopeKey: scopeKey,
      hasNextPage: hasNextPage,
      fetchPage: (targetPage, token) async {
        final items = await _toolsApi.fetchTakedowns(
          account: account,
          status: status,
          vericode: vericode,
          page: targetPage,
          limit: _pageLimit,
          cancelToken: token,
        );
        return PrefetchedPageResult(
          data: items,
          hasNextPage: items.length >= _pageLimit,
        );
      },
    );
  }

  Future<void> _loadPage(int page, {bool forceRefresh = false}) async {
    final account = _account;
    final scopeKey = _scopeKeyFor(account);
    _preloader.ensureScope(scopeKey);
    if (forceRefresh) {
      _preloader.clear();
    } else {
      final cached = _preloader.getCached(page, scopeKey: scopeKey);
      if (cached != null) {
        _cancelToken?.cancel('Restored cached takedowns page $page');
        setState(() {
          _page = page;
          _items = cached.data;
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
      final items = await _toolsApi.fetchTakedowns(
        account: account,
        status: _statusFilter.apiValue,
        vericode: _vericodeController.text.trim(),
        page: page,
        limit: _pageLimit,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      final hasNextPage = items.length >= _pageLimit;
      _preloader.put(
        page,
        PrefetchedPageResult(data: items, hasNextPage: hasNextPage),
        scopeKey: scopeKey,
      );
      setState(() {
        _items = items;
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
        _error = 'Failed to load takedowns: $error';
        _isLoading = false;
      });
    }
  }

  Future<void> _openSubmitSheet() async {
    final created = await showSubmitTakedownSheet(
      context: context,
      toolsApi: _toolsApi,
      account: _account,
    );
    if (created != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            created.id > 0
                ? 'Takedown #${created.id} submitted.'
                : 'Takedown request submitted.',
          ),
        ),
      );
      _loadPage(1, forceRefresh: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Takedowns')),
      body: Column(
        children: [
          ListingTopFilterBar(
            child: ListingFilterChipStrip<_TakedownStatusFilter>(
              options: [
                for (final filter in _TakedownStatusFilter.values)
                  ListingFilterOption(
                    value: filter,
                    label: filter.label,
                    chipKey: ValueKey('takedown_status_${filter.label}'),
                  ),
              ],
              selectedValue: _statusFilter,
              onSelected: (filter) {
                setState(() => _statusFilter = filter);
                _loadPage(1);
              },
              onReselected: (_) => scrollToTop(),
            ),
          ),
          Expanded(
            child: Stack(
              children: [
                ListingStateBody(
                  isLoading: _isLoading,
                  isEmpty: _items.isEmpty,
                  error: _error,
                  emptyLabel: 'No takedowns matched your filters.',
                  onRetry: () => _loadPage(_page, forceRefresh: true),
                  child: RefreshIndicator(
                    onRefresh: () => _loadPage(_page, forceRefresh: true),
                    child: ListView.separated(
                      controller: primaryScrollController,
                      padding: EdgeInsets.fromLTRB(
                        12,
                        8,
                        12,
                        listingBottomDockClearanceFor(
                          context,
                          hasSearchBar: true,
                          hasTopRow: true,
                        ),
                      ),
                      itemCount: _items.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final item = _items[index];
                        return Card(
                          key: ValueKey('takedown_card_${item.id}'),
                          elevation: 0,
                          margin: EdgeInsets.zero,
                          color: colors.surfaceContainerLow,
                          child: ListTile(
                            onTap: () => showTakedownDetailSheet(
                              context: context,
                              toolsApi: _toolsApi,
                              account: _account,
                              takedownId: item.id,
                              initialItem: item,
                              onOpenPostId: widget.onOpenPostId,
                              onOpenTagSearch: widget.onOpenTagSearch,
                              onOpenUserName: widget.onOpenUserName,
                              onOpenWiki: widget.onOpenWiki,
                              onOpenUrl: widget.onOpenUrl,
                            ),
                            leading: AppStatusPill(
                              label: item.statusLabel,
                              tone: _takedownStatusTone(item),
                            ),
                            title: Text(
                              'Takedown #${item.id}',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            subtitle: Text(
                              [
                                '${item.postCount} post${item.postCount == 1 ? '' : 's'}',
                                if (item.reasonHidden)
                                  'Reason hidden'
                                else if (item.reason != null)
                                  item.reason!,
                                if (item.createdAt != null)
                                  _formatShortDate(item.createdAt!),
                              ].join(' · '),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: const Icon(Icons.chevron_right_rounded),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: ListingBottomSearchDock(
                    searchBarKey: const ValueKey('takedowns_vericode_field'),
                    controller: _vericodeController,
                    hintText: 'Verification code (optional)…',
                    leading: const Icon(Icons.key_outlined),
                    onSubmitted: (_) => _loadPage(1),
                    onClear: () => _loadPage(1),
                    trailingActions: [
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
                      isLoading: _isLoading,
                      canGoPrevious: _page > 1 && !_isLoading,
                      canGoNext: _hasNextPage && !_isLoading,
                      onPrevious: () => _loadPage(_page - 1),
                      onNext: () => _loadPage(_page + 1),
                      onJumpToPage: (target) => _loadPage(target),
                    ),
                    createButton: ListingCreateButton(
                      key: const ValueKey('takedowns_submit_fab'),
                      label: 'New Takedown',
                      onPressed: _openSubmitSheet,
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

/// Opens a native Material 3 bottom sheet displaying details for
/// `takedown #<takedownId>` via `GET /takedowns/{id}.json`.
Future<void> showTakedownDetailSheet({
  required BuildContext context,
  required TaggerUploaderToolsApi toolsApi,
  required SiteAccount account,
  required int takedownId,
  TakedownItem? initialItem,
  void Function(int postId)? onOpenPostId,
  void Function(String query)? onOpenTagSearch,
  void Function(String userName)? onOpenUserName,
  void Function(String title)? onOpenWiki,
  Future<bool> Function(Uri uri)? onOpenUrl,
}) {
  return showAdaptiveModalSheet<void>(
    context: context,
    bottomSheetHeightFactor: 0.85,
    builder: (context) => _TakedownDetailContent(
      toolsApi: toolsApi,
      account: account,
      takedownId: takedownId,
      initialItem: initialItem,
      onOpenPostId: onOpenPostId,
      onOpenTagSearch: onOpenTagSearch,
      onOpenUserName: onOpenUserName,
      onOpenWiki: onOpenWiki,
      onOpenUrl: onOpenUrl,
    ),
  );
}

class _TakedownDetailContent extends StatefulWidget {
  const _TakedownDetailContent({
    required this.toolsApi,
    required this.account,
    required this.takedownId,
    this.initialItem,
    this.onOpenPostId,
    this.onOpenTagSearch,
    this.onOpenUserName,
    this.onOpenWiki,
    this.onOpenUrl,
  });

  final TaggerUploaderToolsApi toolsApi;
  final SiteAccount account;
  final int takedownId;
  final TakedownItem? initialItem;
  final void Function(int postId)? onOpenPostId;
  final void Function(String query)? onOpenTagSearch;
  final void Function(String userName)? onOpenUserName;
  final void Function(String title)? onOpenWiki;
  final Future<bool> Function(Uri uri)? onOpenUrl;

  @override
  State<_TakedownDetailContent> createState() => _TakedownDetailContentState();
}

class _TakedownDetailContentState extends State<_TakedownDetailContent> {
  TakedownItem? _item;
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _item = widget.initialItem;
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final fetched = await widget.toolsApi.fetchTakedownById(
        account: widget.account,
        takedownId: widget.takedownId,
      );
      if (!mounted) return;
      setState(() {
        _item = fetched;
        _isLoading = false;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = 'Failed to load takedown #${widget.takedownId}: $error';
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final item = _item;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExpressiveHeaderBar(
          icon: Icons.gavel_rounded,
          title: 'Takedown #${widget.takedownId}',
          trailing: [
            IconButton(
              tooltip: 'Refresh',
              onPressed: _isLoading ? null : _load,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        const Divider(height: 1),
        Expanded(
          child: ListingStateBody(
            isLoading: _isLoading && item == null,
            isEmpty: item == null,
            error: item == null ? _error : null,
            emptyLabel: 'Takedown not found.',
            onRetry: _load,
            child: item == null
                ? const SizedBox.shrink()
                : ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          AppStatusPill(
                            label: 'Status: ${item.statusLabel}',
                            tone: _takedownStatusTone(item),
                            useMediumLabel: true,
                          ),
                          AppMetaPill(
                            icon: Icons.collections_outlined,
                            label:
                                '${item.postCount} affected post${item.postCount == 1 ? '' : 's'}',
                          ),
                          if (item.creatorName != null ||
                              (item.creatorId != null && item.creatorId! > 0))
                            if (widget.onOpenUserName != null)
                              ActionChip(
                                key: ValueKey('takedown_creator_${item.id}'),
                                avatar: const Icon(
                                  Icons.person_outline_rounded,
                                  size: 16,
                                ),
                                label: Text(
                                  item.creatorName?.trim().isNotEmpty == true
                                      ? 'By ${item.creatorName!.trim()}'
                                      : 'Creator #${item.creatorId}',
                                ),
                                onPressed: () {
                                  Navigator.of(context).pop();
                                  widget.onOpenUserName!(
                                    item.creatorName?.trim().isNotEmpty == true
                                        ? item.creatorName!.trim()
                                        : '${item.creatorId}',
                                  );
                                },
                              )
                            else
                              AppMetaPill(
                                icon: Icons.person_outline_rounded,
                                label:
                                    item.creatorName?.trim().isNotEmpty == true
                                    ? 'By ${item.creatorName!.trim()}'
                                    : 'Creator #${item.creatorId}',
                              ),
                          if (item.approverId != null && item.approverId! > 0)
                            if (widget.onOpenUserName != null)
                              ActionChip(
                                key: ValueKey('takedown_approver_${item.id}'),
                                avatar: const Icon(
                                  Icons.verified_user_outlined,
                                  size: 16,
                                ),
                                label: Text('Approver #${item.approverId}'),
                                onPressed: () {
                                  Navigator.of(context).pop();
                                  widget.onOpenUserName!('${item.approverId}');
                                },
                              )
                            else
                              AppMetaPill(
                                icon: Icons.verified_user_outlined,
                                label: 'Approver #${item.approverId}',
                              ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (item.createdAt != null)
                        Text(
                          'Created: ${_formatShortDate(item.createdAt!)}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      if (item.updatedAt != null)
                        Text(
                          'Updated: ${_formatShortDate(item.updatedAt!)}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      const SizedBox(height: 16),
                      const AppSectionHeader(title: 'Reason'),
                      const SizedBox(height: 8),
                      if (item.reasonHidden ||
                          item.reason == null ||
                          item.reason!.trim().isEmpty)
                        Text(
                          item.reasonHidden
                              ? 'Reason hidden at requester\'s privacy preference.'
                              : 'No public reason provided.',
                          style: theme.textTheme.bodyMedium,
                        )
                      else
                        DTextView(
                          text: item.reason!,
                          baseHost: widget.account.host,
                          textStyle: theme.textTheme.bodyMedium,
                          onOpenPostId: widget.onOpenPostId,
                          onOpenTagSearch: widget.onOpenTagSearch,
                          onOpenWiki: widget.onOpenWiki,
                          onOpenUrl: widget.onOpenUrl,
                        ),
                      if (item.source != null &&
                          item.source!.trim().isNotEmpty) ...[
                        const SizedBox(height: 16),
                        const AppSectionHeader(
                          title: 'Source / Artist Gallery',
                        ),
                        const SizedBox(height: 4),
                        SelectableText(item.source!),
                        if (widget.onOpenTagSearch != null &&
                            !item.source!.trim().startsWith('http://') &&
                            !item.source!.trim().startsWith('https://')) ...[
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: ActionChip(
                              key: ValueKey(
                                'takedown_source_search_${item.id}',
                              ),
                              avatar: const Icon(
                                Icons.search_rounded,
                                size: 16,
                              ),
                              label: Text('Search "${item.source!.trim()}"'),
                              onPressed: () {
                                Navigator.of(context).pop();
                                widget.onOpenTagSearch!(item.source!.trim());
                              },
                            ),
                          ),
                        ],
                      ],
                      if (item.instructions != null &&
                          item.instructions!.trim().isNotEmpty) ...[
                        const SizedBox(height: 16),
                        const AppSectionHeader(title: 'Instructions'),
                        const SizedBox(height: 4),
                        Text(item.instructions!),
                      ],
                      if (item.notes != null &&
                          item.notes!.trim().isNotEmpty) ...[
                        const SizedBox(height: 16),
                        const AppSectionHeader(title: 'Staff Notes'),
                        const SizedBox(height: 4),
                        DTextView(
                          text: item.notes!,
                          baseHost: widget.account.host,
                          onOpenPostId: widget.onOpenPostId,
                          onOpenTagSearch: widget.onOpenTagSearch,
                          onOpenWiki: widget.onOpenWiki,
                          onOpenUrl: widget.onOpenUrl,
                        ),
                      ],
                      if (item.postIds.isNotEmpty ||
                          item.delPostIds.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        const AppSectionHeader(title: 'Post IDs'),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final postId in <int>{
                              ...item.postIds,
                              ...item.delPostIds,
                            })
                              ActionChip(
                                key: ValueKey(
                                  'takedown_post_${item.id}_$postId',
                                ),
                                avatar: const Icon(
                                  Icons.image_outlined,
                                  size: 16,
                                ),
                                label: Text('post #$postId'),
                                onPressed: widget.onOpenPostId != null
                                    ? () => widget.onOpenPostId!(postId)
                                    : (widget.onOpenTagSearch != null
                                          ? () {
                                              Navigator.of(context).pop();
                                              widget.onOpenTagSearch!(
                                                'id:$postId',
                                              );
                                            }
                                          : null),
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

/// Opens a guided artist / copyright holder takedown request form that submits
/// directly to `POST /takedowns.json`.
Future<TakedownItem?> showSubmitTakedownSheet({
  required BuildContext context,
  required TaggerUploaderToolsApi toolsApi,
  required SiteAccount account,
  List<int> initialPostIds = const [],
}) {
  return showAdaptiveModalSheet<TakedownItem>(
    context: context,
    bottomSheetHeightFactor: 0.9,
    builder: (context) => _SubmitTakedownSheetContent(
      toolsApi: toolsApi,
      account: account,
      initialPostIds: initialPostIds,
    ),
  );
}

class _SubmitTakedownSheetContent extends StatefulWidget {
  const _SubmitTakedownSheetContent({
    required this.toolsApi,
    required this.account,
    required this.initialPostIds,
  });

  final TaggerUploaderToolsApi toolsApi;
  final SiteAccount account;
  final List<int> initialPostIds;

  @override
  State<_SubmitTakedownSheetContent> createState() =>
      _SubmitTakedownSheetContentState();
}

class _SubmitTakedownSheetContentState
    extends State<_SubmitTakedownSheetContent> {
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _sourceController = TextEditingController();
  final TextEditingController _postIdsController = TextEditingController();
  final TextEditingController _reasonController = TextEditingController();
  final TextEditingController _instructionsController = TextEditingController();
  bool _reasonHidden = false;
  bool _isSubmitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.initialPostIds.isNotEmpty) {
      _postIdsController.text = widget.initialPostIds.join(' ');
    }
  }

  @override
  void dispose() {
    _emailController.dispose();
    _sourceController.dispose();
    _postIdsController.dispose();
    _reasonController.dispose();
    _instructionsController.dispose();
    super.dispose();
  }

  List<int> _parsePostIdsInput() {
    final raw = _postIdsController.text.trim();
    if (raw.isEmpty) return const [];
    return raw
        .split(RegExp(r'[\s,#]+'))
        .map((token) => int.tryParse(token.trim()))
        .whereType<int>()
        .where((id) => id > 0)
        .toSet()
        .toList(growable: false);
  }

  Future<void> _submit() async {
    final email = _emailController.text.trim();
    final reason = _reasonController.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      setState(() => _error = 'Please enter a valid contact email address.');
      return;
    }
    if (reason.isEmpty) {
      setState(
        () => _error = 'Please describe why the posts should be taken down.',
      );
      return;
    }

    setState(() {
      _isSubmitting = true;
      _error = null;
    });
    try {
      final created = await widget.toolsApi.createTakedown(
        account: widget.account,
        email: email,
        reason: reason,
        source: _sourceController.text.trim(),
        instructions: _instructionsController.text.trim(),
        postIds: _parsePostIdsInput(),
        reasonHidden: _reasonHidden,
      );
      if (!mounted) return;
      Navigator.of(context).pop(created);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _isSubmitting = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = 'Failed to submit takedown request: $error';
        _isSubmitting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ExpressiveHeaderBar(
          icon: Icons.gavel_rounded,
          title: 'Submit Takedown Request',
          subtitle: 'For artists or copyright holders requesting removal of their work',
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (widget.account.isAnonymous)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: ExpressiveBannerCard(
                    tone: ExpressiveBannerTone.warning,
                    message: 'Sign in with an e621 account to submit a takedown request through the API.',
                  ),
                ),
              TextField(
                key: const ValueKey('takedown_email_field'),
                controller: _emailController,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  labelText: 'Contact Email *',
                  hintText: 'artist@example.com',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('takedown_source_field'),
                controller: _sourceController,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'Artist Gallery / Verification URL',
                  hintText: 'https://www.furaffinity.net/user/...',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('takedown_post_ids_field'),
                controller: _postIdsController,
                decoration: const InputDecoration(
                  labelText: 'Post IDs (space or comma separated)',
                  hintText: '12345 67890',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('takedown_reason_field'),
                controller: _reasonController,
                minLines: 3,
                maxLines: 6,
                decoration: const InputDecoration(
                  labelText: 'Reason for Takedown *',
                  hintText: 'Explain ownership and why these posts should be removed.',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('takedown_instructions_field'),
                controller: _instructionsController,
                minLines: 2,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'Additional Instructions (optional)',
                  hintText: 'e.g. Also add artist to Avoid Posting list.',
                ),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                key: const ValueKey('takedown_hide_reason_switch'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Hide reason from public takedown log'),
                subtitle: const Text(
                  'Recommended if your reason includes personal details.',
                ),
                value: _reasonHidden,
                onChanged: (value) => setState(() => _reasonHidden = value),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.error,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              FilledButton.icon(
                key: const ValueKey('takedown_submit_button'),
                onPressed: _isSubmitting ? null : _submit,
                icon: _isSubmitting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.send_rounded),
                label: Text(_isSubmitting ? 'Submitting…' : 'Submit Takedown'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

AppStatusTone _takedownStatusTone(TakedownItem item) {
  if (item.isApproved) return AppStatusTone.primary;
  if (item.isDenied) return AppStatusTone.error;
  if (item.isPartial) return AppStatusTone.tertiary;
  return AppStatusTone.secondary;
}

String _formatShortDate(DateTime dt) {
  final local = dt.toLocal();
  final y = local.year.toString().padLeft(4, '0');
  final m = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  return '$y-$m-$d $hh:$mm';
}
