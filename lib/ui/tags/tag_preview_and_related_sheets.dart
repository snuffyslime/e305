import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/posts/post_detail.dart';
import '../../data/tools/tagger_uploader_tools_api.dart';
import '../listings/listing_scaffold_widgets.dart';
import '../post_viewer/tag_category_colors.dart';
import '../widgets/expressive_ui.dart';

/// Opens a Material 3 bottom sheet analyzing [tags] via `POST /tags/preview.json`.
///
/// Groups results into Resolved Aliases, Auto-Implied Tags, Verified Tags
/// (color-coded by e621 tag category), and an amber warning section for
/// New / 0-Post Tags so taggers catch typos before submitting.
Future<void> showTagPreviewSheet({
  required BuildContext context,
  required TaggerUploaderToolsApi toolsApi,
  required SiteAccount account,
  required String tags,
  void Function(String tag)? onOpenTagSearch,
}) {
  return showAdaptiveModalSheet<void>(
    context: context,
    showDragHandle: true,
    bottomSheetHeightFactor: 0.88,
    builder: (context) => _TagPreviewSheetContent(
      toolsApi: toolsApi,
      account: account,
      tags: tags,
      onOpenTagSearch: onOpenTagSearch,
    ),
  );
}

class _TagPreviewSheetContent extends StatefulWidget {
  const _TagPreviewSheetContent({
    required this.toolsApi,
    required this.account,
    required this.tags,
    this.onOpenTagSearch,
  });

  final TaggerUploaderToolsApi toolsApi;
  final SiteAccount account;
  final String tags;
  final void Function(String tag)? onOpenTagSearch;

  @override
  State<_TagPreviewSheetContent> createState() =>
      _TagPreviewSheetContentState();
}

class _TagPreviewSheetContentState extends State<_TagPreviewSheetContent> {
  CancelToken? _cancelToken;
  int _loadGen = 0;
  bool _isLoading = true;
  String? _error;
  List<TagPreviewEntry> _entries = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _cancelToken?.cancel('Disposed');
    super.dispose();
  }

  Future<void> _load() async {
    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;
    final gen = ++_loadGen;

    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final results = await widget.toolsApi.previewTags(
        account: widget.account,
        tags: widget.tags,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled || gen != _loadGen) return;
      setState(() {
        _entries = results;
        _isLoading = false;
      });
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled || gen != _loadGen) return;
      setState(() {
        _error = error.message;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled || gen != _loadGen) return;
      setState(() {
        _error = 'Failed to preview tags: $error';
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final brightness = theme.brightness;

    final resolvedAliases = _entries.where((e) => e.isAliasResolved).toList();
    final impliedEntries = _entries.where((e) => e.hasImplications).toList();
    final newOrZeroTags = _entries.where((e) => e.isNewOrEmpty).toList();
    final verifiedTags = _entries
        .where((e) => !e.isNewOrEmpty && !e.isAliasResolved)
        .toList();

    final uniqueImplied = <String>{};
    for (final entry in impliedEntries) {
      uniqueImplied.addAll(entry.implies);
    }

    return SafeArea(
      top: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExpressiveHeaderBar(
            icon: Icons.fact_check_outlined,
            title: 'Tag Preview',
            subtitle: 'Checks aliases, implications, categories, and typos',
            trailing: [
              IconButton(
                tooltip: 'Refresh preview',
                onPressed: _isLoading ? null : _load,
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
          const Divider(height: 1),
          Expanded(
            child: ListingStateBody(
              isLoading: _isLoading,
              isEmpty: _entries.isEmpty,
              error: _error,
              emptyLabel: 'Enter at least one tag to preview.',
              onRetry: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                children: [
                  if (newOrZeroTags.isNotEmpty) ...[
                    _NewTagsWarningSection(
                      entries: newOrZeroTags,
                      onTapTag: widget.onOpenTagSearch,
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (resolvedAliases.isNotEmpty) ...[
                    AppSectionHeader(
                      icon: Icons.alt_route_rounded,
                      title: 'Resolved Aliases (${resolvedAliases.length})',
                      accentColor: colors.secondary,
                    ),
                    const SizedBox(height: 8),
                    Card(
                      elevation: 0,
                      margin: EdgeInsets.zero,
                      color: colors.surfaceContainerLow,
                      child: Column(
                        children: [
                          for (var i = 0; i < resolvedAliases.length; i++) ...[
                            if (i > 0) const Divider(height: 1),
                            ListTile(
                              title: Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    resolvedAliases[i].name,
                                    style: theme.textTheme.bodyLarge?.copyWith(
                                      decoration: TextDecoration.lineThrough,
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                                  const Icon(
                                    Icons.arrow_forward_rounded,
                                    size: 16,
                                  ),
                                  Text(
                                    resolvedAliases[i].resolvedName,
                                    style: theme.textTheme.bodyLarge?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      color: tagCategoryColor(
                                        resolvedAliases[i].category,
                                        brightness,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              trailing: resolvedAliases[i].postCount != null
                                  ? Text(
                                      '${resolvedAliases[i].postCount} posts',
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: colors.onSurfaceVariant,
                                          ),
                                    )
                                  : null,
                              onTap: widget.onOpenTagSearch != null
                                  ? () => widget.onOpenTagSearch!(
                                      resolvedAliases[i].resolvedName,
                                    )
                                  : null,
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (impliedEntries.isNotEmpty) ...[
                    AppSectionHeader(
                      icon: Icons.account_tree_outlined,
                      title: 'Auto-Implied Tags (${uniqueImplied.length})',
                      accentColor: colors.tertiary,
                    ),
                    const SizedBox(height: 8),
                    Card(
                      elevation: 0,
                      margin: EdgeInsets.zero,
                      color: colors.surfaceContainerLow,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (var i = 0; i < impliedEntries.length; i++) ...[
                              if (i > 0) const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    impliedEntries[i].resolvedName,
                                    style: theme.textTheme.labelLarge?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      color: tagCategoryColor(
                                        impliedEntries[i].category,
                                        brightness,
                                      ),
                                    ),
                                  ),
                                  Icon(
                                    Icons.subdirectory_arrow_right_rounded,
                                    size: 16,
                                    color: colors.onSurfaceVariant,
                                  ),
                                  for (final implied in impliedEntries[i].implies)
                                    ActionChip(
                                      label: Text(implied),
                                      onPressed: widget.onOpenTagSearch != null
                                          ? () =>
                                                widget.onOpenTagSearch!(implied)
                                          : null,
                                    ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (verifiedTags.isNotEmpty) ...[
                    AppSectionHeader(
                      icon: Icons.verified_outlined,
                      title: 'Verified Tags (${verifiedTags.length})',
                      accentColor: colors.primary,
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final entry in verifiedTags)
                          _CategoryTagChip(
                            name: entry.resolvedName,
                            category: entry.category,
                            count: entry.postCount,
                            onPressed: widget.onOpenTagSearch != null
                                ? () => widget.onOpenTagSearch!(
                                    entry.resolvedName,
                                  )
                                : null,
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NewTagsWarningSection extends StatelessWidget {
  const _NewTagsWarningSection({required this.entries, this.onTapTag});

  final List<TagPreviewEntry> entries;
  final void Function(String tag)? onTapTag;

  @override
  Widget build(BuildContext context) {
    return ExpressiveBannerCard(
      key: const ValueKey('tag_preview_zero_post_warning'),
      tone: ExpressiveBannerTone.warning,
      icon: Icons.warning_amber_rounded,
      title: 'New / 0-Post Tags (Check for Typos!)',
      message:
          'These tags have 0 existing posts on the server. Double-check spelling before saving.',
      padding: const EdgeInsets.all(16),
      action: SizedBox(
        width: double.infinity,
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final entry in entries)
              AppTagDiffChip(
                label: '${entry.name} (0)',
                tone: AppTagDiffTone.warning,
                icon: Icons.error_outline_rounded,
                onTap: onTapTag != null ? () => onTapTag!(entry.name) : null,
              ),
          ],
        ),
      ),
    );
  }
}

/// Opens a Material 3 bottom sheet suggesting related tags via
/// `POST /related_tag/bulk.json`.
///
/// Users can filter by category (`All`, `General`, `Species`, `Character`,
/// `Copyright`, `Meta`), multi-select tags, and return the chosen tag names.
Future<List<String>?> showRelatedTagsSheet({
  required BuildContext context,
  required TaggerUploaderToolsApi toolsApi,
  required SiteAccount account,
  required String query,
  Set<String> existingTags = const {},
}) {
  return showAdaptiveModalSheet<List<String>>(
    context: context,
    showDragHandle: true,
    bottomSheetHeightFactor: 0.90,
    builder: (context) => _RelatedTagsSheetContent(
      toolsApi: toolsApi,
      account: account,
      initialQuery: query,
      existingTags: existingTags,
    ),
  );
}

class _RelatedCategoryFilter {
  const _RelatedCategoryFilter({required this.label, this.categoryId});
  final String label;
  final int? categoryId;
}

const List<_RelatedCategoryFilter> _kRelatedCategoryFilters = [
  _RelatedCategoryFilter(label: 'All'),
  _RelatedCategoryFilter(label: 'General', categoryId: 0),
  _RelatedCategoryFilter(label: 'Species', categoryId: 5),
  _RelatedCategoryFilter(label: 'Character', categoryId: 4),
  _RelatedCategoryFilter(label: 'Copyright', categoryId: 3),
  _RelatedCategoryFilter(label: 'Meta', categoryId: 7),
];

class _RelatedTagsSheetContent extends StatefulWidget {
  const _RelatedTagsSheetContent({
    required this.toolsApi,
    required this.account,
    required this.initialQuery,
    required this.existingTags,
  });

  final TaggerUploaderToolsApi toolsApi;
  final SiteAccount account;
  final String initialQuery;
  final Set<String> existingTags;

  @override
  State<_RelatedTagsSheetContent> createState() =>
      _RelatedTagsSheetContentState();
}

class _RelatedTagsSheetContentState extends State<_RelatedTagsSheetContent> {
  late final TextEditingController _queryController;
  CancelToken? _cancelToken;
  int _loadGen = 0;
  int? _selectedCategoryId;
  bool _isLoading = true;
  String? _error;
  List<RelatedTagEntry> _results = const [];
  final Set<String> _chosenTags = <String>{};

  @override
  void initState() {
    super.initState();
    _queryController = TextEditingController(text: widget.initialQuery.trim());
    _load();
  }

  @override
  void dispose() {
    _cancelToken?.cancel('Disposed');
    _queryController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    _cancelToken?.cancel('Reload');
    final gen = ++_loadGen;
    final query = _queryController.text.trim();
    if (query.isEmpty) {
      setState(() {
        _results = const [];
        _isLoading = false;
        _error = null;
      });
      return;
    }
    final token = CancelToken();
    _cancelToken = token;
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final results = await widget.toolsApi.fetchRelatedTags(
        account: widget.account,
        query: query,
        categoryId: _selectedCategoryId,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled || gen != _loadGen) return;
      setState(() {
        _results = results;
        _isLoading = false;
      });
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled || gen != _loadGen) return;
      setState(() {
        _error = error.message;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled || gen != _loadGen) return;
      setState(() {
        _error = 'Failed to fetch related tags: $error';
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final brightness = theme.brightness;
    final existingNormalized = widget.existingTags
        .map((t) => t.trim().toLowerCase())
        .toSet();

    final filtered = _selectedCategoryId == null
        ? _results
        : _results
              .where((item) => item.categoryId == _selectedCategoryId)
              .toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const ExpressiveHeaderBar(
                  icon: Icons.auto_awesome_outlined,
                  title: 'Related Tags',
                  padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              key: const ValueKey('related_tags_query_field'),
                              controller: _queryController,
                              textInputAction: TextInputAction.search,
                              onSubmitted: (_) => _load(),
                              decoration: const InputDecoration(
                                labelText: 'Seed tags',
                                hintText: 'e.g. red_fox solo',
                                border: OutlineInputBorder(),
                                prefixIcon: Icon(Icons.search_rounded),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.tonal(
                            onPressed: _isLoading ? null : _load,
                            child: const Text('Find'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      ListingFilterChipStrip<int?>.chips(
                        spacing: 8,
                        chips: [
                          for (final filter in _kRelatedCategoryFilters)
                            FilterChip(
                              key: ValueKey('related_cat_${filter.label}'),
                              selected:
                                  _selectedCategoryId == filter.categoryId,
                              label: Text(filter.label),
                              onSelected: (_) {
                                setState(() {
                                  _selectedCategoryId = filter.categoryId;
                                });
                                _load();
                              },
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                ListingStateBody(
                  isLoading: _isLoading,
                  isEmpty: filtered.isEmpty,
                  error: _error,
                  emptyLabel: 'No related tags found for this query.',
                  onRetry: _load,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final entry in filtered)
                          Builder(
                            builder: (context) {
                              final alreadyAdded = existingNormalized.contains(
                                entry.name.toLowerCase(),
                              );
                              final isSelected =
                                  _chosenTags.contains(entry.name);
                              final catColor = tagCategoryColor(
                                entry.category,
                                brightness,
                              );
                              return FilterChip(
                                key: ValueKey('related_tag_chip_${entry.name}'),
                                selected: isSelected || alreadyAdded,
                                onSelected: alreadyAdded
                                    ? null
                                    : (selected) {
                                        setState(() {
                                          if (selected) {
                                            _chosenTags.add(entry.name);
                                          } else {
                                            _chosenTags.remove(entry.name);
                                          }
                                        });
                                      },
                                label: Text(
                                  entry.count > 0
                                      ? '${entry.name} (${entry.count})'
                                      : entry.name,
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    color: alreadyAdded
                                        ? colors.onSurfaceVariant
                                        : catColor,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              );
                            },
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        SafeArea(
          top: false,
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            decoration: BoxDecoration(
              color: colors.surfaceContainerLow,
              border: Border(
                top: BorderSide(
                  color: colors.outlineVariant.withValues(
                    alpha: isAmoledDarkTheme(context) ? 0.42 : 0.35,
                  ),
                ),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  _chosenTags.isEmpty
                      ? 'Tap tags above to select'
                      : '${_chosenTags.length} tag${_chosenTags.length == 1 ? '' : 's'} selected',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Cancel'),
                    ),
                    FilledButton.icon(
                      key: const ValueKey('related_tags_add_button'),
                      onPressed: _chosenTags.isEmpty
                          ? null
                          : () => Navigator.of(context).pop(
                              _chosenTags.toList(growable: false),
                            ),
                      icon: const Icon(Icons.add_rounded),
                      label: Text(
                        _chosenTags.isEmpty
                            ? 'Add tags'
                            : 'Add (${_chosenTags.length})',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Opens a bottom sheet showing color-coded `Old Category → New Category`
/// history for [tagName] (or all recent changes when omitted) via
/// `GET /tag_type_versions.json`.
Future<void> showTagTypeVersionsSheet({
  required BuildContext context,
  required TaggerUploaderToolsApi toolsApi,
  required SiteAccount account,
  String? tagName,
  void Function(String tag)? onOpenTagSearch,
}) {
  return showAdaptiveModalSheet<void>(
    context: context,
    showDragHandle: true,
    bottomSheetHeightFactor: 0.88,
    builder: (context) => _TagTypeVersionsSheetContent(
      toolsApi: toolsApi,
      account: account,
      tagName: tagName,
      onOpenTagSearch: onOpenTagSearch,
    ),
  );
}

class _TagTypeVersionsSheetContent extends StatefulWidget {
  const _TagTypeVersionsSheetContent({
    required this.toolsApi,
    required this.account,
    this.tagName,
    this.onOpenTagSearch,
  });

  final TaggerUploaderToolsApi toolsApi;
  final SiteAccount account;
  final String? tagName;
  final void Function(String tag)? onOpenTagSearch;

  @override
  State<_TagTypeVersionsSheetContent> createState() =>
      _TagTypeVersionsSheetContentState();
}

class _TagTypeVersionsSheetContentState
    extends State<_TagTypeVersionsSheetContent> {
  CancelToken? _cancelToken;
  int _loadGen = 0;
  bool _isLoading = true;
  String? _error;
  List<TagTypeVersionItem> _items = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _cancelToken?.cancel('Disposed');
    super.dispose();
  }

  Future<void> _load() async {
    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;
    final gen = ++_loadGen;
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final items = await widget.toolsApi.fetchTagTypeVersions(
        account: widget.account,
        tag: widget.tagName,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled || gen != _loadGen) return;
      setState(() {
        _items = items;
        _isLoading = false;
      });
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled || gen != _loadGen) return;
      setState(() {
        _error = error.message;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled || gen != _loadGen) return;
      setState(() {
        _error = 'Failed to load tag type history: $error';
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cleanTag = widget.tagName?.trim();

    return SafeArea(
      top: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExpressiveHeaderBar(
            icon: Icons.history_edu_outlined,
            title: cleanTag != null && cleanTag.isNotEmpty
                ? 'Category History: $cleanTag'
                : 'Tag Category History',
            subtitle: 'Old Category → New Category audit timeline',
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
              isLoading: _isLoading,
              isEmpty: _items.isEmpty,
              error: _error,
              emptyLabel: 'No tag category changes found.',
              onRetry: _load,
              child: ListView.separated(
                padding: const EdgeInsets.all(16),
                itemCount: _items.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) => _TagTypeVersionCard(
                  item: _items[index],
                  onOpenTagSearch: widget.onOpenTagSearch,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Full-page browsable Tag Category History timeline (`GET /tag_type_versions.json`).
class TagTypeVersionsScreen extends StatefulWidget {
  const TagTypeVersionsScreen({
    super.key,
    required this.apiClient,
    required this.accountRepository,
    this.initialTag,
    this.onOpenTagSearch,
  });

  final E621ApiClient apiClient;
  final AccountRepository accountRepository;
  final String? initialTag;
  final void Function(String tag)? onOpenTagSearch;

  @override
  State<TagTypeVersionsScreen> createState() => _TagTypeVersionsScreenState();
}

class _TagTypeVersionsScreenState extends State<TagTypeVersionsScreen> {
  late final TaggerUploaderToolsApi _toolsApi = TaggerUploaderToolsApi(
    widget.apiClient,
  );
  late final TextEditingController _tagController;
  final TextEditingController _userController = TextEditingController();
  CancelToken? _cancelToken;
  int _loadGen = 0;
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  List<TagTypeVersionItem> _items = const [];
  static const int _pageLimit = 40;

  @override
  void initState() {
    super.initState();
    _tagController = TextEditingController(text: widget.initialTag ?? '');
    widget.accountRepository.addListener(_onAccountChanged);
    _load();
  }

  @override
  void didUpdateWidget(covariant TagTypeVersionsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accountRepository != widget.accountRepository) {
      oldWidget.accountRepository.removeListener(_onAccountChanged);
      widget.accountRepository.addListener(_onAccountChanged);
      _onAccountChanged();
    }
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_onAccountChanged);
    _cancelToken?.cancel('Disposed');
    _tagController.dispose();
    _userController.dispose();
    super.dispose();
  }

  void _onAccountChanged() {
    if (!mounted) return;
    _page = 1;
    _load();
  }

  SiteAccount get _account =>
      widget.accountRepository.activeAccount ??
      SiteAccount(id: 'anon', host: 'https://e926.net');

  Future<void> _load() async {
    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;
    final gen = ++_loadGen;
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final items = await _toolsApi.fetchTagTypeVersions(
        account: _account,
        tag: _tagController.text.trim(),
        userName: _userController.text.trim(),
        page: _page,
        limit: _pageLimit,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled || gen != _loadGen) return;
      setState(() {
        _items = items;
        _isLoading = false;
      });
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled || gen != _loadGen) return;
      setState(() {
        _error = error.message;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled || gen != _loadGen) return;
      setState(() {
        _error = 'Failed to load tag category history: $error';
        _isLoading = false;
      });
    }
  }

  Future<void> _openEditorFilterSheet() async {
    await showAdaptiveModalSheet<void>(
      context: context,
      showDragHandle: true,
      bottomSheetHeightFactor: null,
      builder: (sheetCtx) {
        void applyAndClose() {
          setState(() => _page = 1);
          Navigator.of(sheetCtx).pop();
          _load();
        }

        void clearAndClose() {
          _userController.clear();
          setState(() => _page = 1);
          Navigator.of(sheetCtx).pop();
          _load();
        }

        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const ExpressiveHeaderBar(
                  icon: Icons.person_search_rounded,
                  title: 'Filter by editor',
                  padding: EdgeInsets.zero,
                ),
                const SizedBox(height: 16),
                TextField(
                  key: const ValueKey('tag_type_versions_user_field'),
                  controller: _userController,
                  autofocus: true,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => applyAndClose(),
                  decoration: const InputDecoration(
                    labelText: 'Editor username',
                    hintText: 'e.g. tag_curator',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    TextButton(
                      onPressed: clearAndClose,
                      child: const Text('Clear'),
                    ),
                    FilledButton.tonal(
                      onPressed: applyAndClose,
                      child: const Text('Apply'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final activeEditor = _userController.text.trim();

    return Scaffold(
      appBar: AppBar(title: const Text('Tag Type History')),
      body: Column(
        children: [
          if (activeEditor.isNotEmpty)
            ListingTopFilterBar(
              child: ListingFilterChipStrip<void>.chips(
                chips: [
                  InputChip(
                    backgroundColor: colors.surfaceContainerHigh,
                    avatar: const Icon(Icons.person_outline, size: 16),
                    label: Text('Editor: $activeEditor'),
                    onDeleted: () {
                      _userController.clear();
                      setState(() => _page = 1);
                      _load();
                    },
                  ),
                ],
              ),
            ),
          Expanded(
            child: Stack(
              children: [
                ListingStateBody(
                  isLoading: _isLoading,
                  isEmpty: _items.isEmpty,
                  error: _error,
                  emptyLabel: 'No tag category changes matched your filters.',
                  onRetry: _load,
                  child: RefreshIndicator(
                    onRefresh: _load,
                    child: ListView.separated(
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
                      itemBuilder: (context, index) => _TagTypeVersionCard(
                        item: _items[index],
                        onOpenTagSearch: widget.onOpenTagSearch,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: ListingBottomSearchDock(
                    searchBarKey: const ValueKey('tag_type_versions_tag_field'),
                    controller: _tagController,
                    hintText: 'Filter by tag name…',
                    onSubmitted: (_) {
                      _page = 1;
                      _load();
                    },
                    onClear: () {
                      _page = 1;
                      _load();
                    },
                    trailingActions: [
                      IconButton(
                        key: const ValueKey(
                          'tag_type_versions_editor_filter_button',
                        ),
                        tooltip: 'Filter by editor username',
                        onPressed: _openEditorFilterSheet,
                        icon: Badge(
                          isLabelVisible: activeEditor.isNotEmpty,
                          child: const Icon(Icons.person_search_rounded),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Refresh',
                        onPressed: _isLoading ? null : _load,
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                    ],
                    pager: ListingPagerBar(
                      page: _page,
                      isLoading: _isLoading,
                      canGoPrevious: _page > 1 && !_isLoading,
                      canGoNext: _items.length >= _pageLimit && !_isLoading,
                      onPrevious: () {
                        setState(() => _page--);
                        _load();
                      },
                      onNext: () {
                        setState(() => _page++);
                        _load();
                      },
                      onJumpToPage: (target) {
                        setState(() => _page = target);
                        _load();
                      },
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

class _TagTypeVersionCard extends StatelessWidget {
  const _TagTypeVersionCard({required this.item, this.onOpenTagSearch});

  final TagTypeVersionItem item;
  final void Function(String tag)? onOpenTagSearch;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final brightness = theme.brightness;
    final oldColor = tagCategoryColor(item.oldCategory, brightness);
    final newColor = tagCategoryColor(item.newCategory, brightness);
    final tagLabel = item.tagName ?? 'Tag #${item.tagId}';
    final editorLabel = item.creatorName ?? 'User #${item.creatorId}';

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: item.tagName != null && onOpenTagSearch != null
            ? () => onOpenTagSearch!(item.tagName!)
            : null,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          tagLabel,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: newColor,
                          ),
                        ),
                      ),
                      if (item.isLocked) ...[
                        const SizedBox(width: 8),
                        Icon(
                          Icons.lock_outline_rounded,
                          size: 16,
                          color: colors.tertiary,
                        ),
                      ],
                    ],
                  ),
                  if (item.createdAt != null)
                    Text(
                      _formatShortDate(item.createdAt!),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  AppStatusPill(
                    label: item.oldCategory.label,
                    backgroundColor: oldColor.withValues(alpha: 0.16),
                    foregroundColor: oldColor,
                    borderColor: oldColor.withValues(alpha: 0.65),
                  ),
                  Icon(
                    Icons.arrow_forward_rounded,
                    size: 16,
                    color: colors.onSurfaceVariant,
                  ),
                  AppStatusPill(
                    label: item.newCategory.label,
                    backgroundColor: newColor.withValues(alpha: 0.16),
                    foregroundColor: newColor,
                    borderColor: newColor.withValues(alpha: 0.65),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Changed by $editorLabel · #${item.id}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CategoryTagChip extends StatelessWidget {
  const _CategoryTagChip({
    required this.name,
    required this.category,
    this.count,
    this.onPressed,
  });

  final String name;
  final PostTagCategory category;
  final int? count;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final catColor = tagCategoryColor(category, brightness);
    return ActionChip(
      side: BorderSide(color: catColor.withValues(alpha: 0.45)),
      label: Text(
        count != null ? '$name ($count)' : name,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: catColor,
          fontWeight: FontWeight.w600,
        ),
      ),
      onPressed: onPressed,
    );
  }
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
