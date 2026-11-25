import 'dart:async';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/site_account.dart';
import '../../data/tags/semantic_tag_search.dart';
import '../post_viewer/tag_category_colors.dart';
import '../widgets/expressive_ui.dart';
import 'tag_autocomplete.dart';

/// Opens the Semantic Tag Search sheet/dialog so users can describe what they
/// see or want in plain English (e.g. `"fluffy fox wearing hoodie in woods"`,
/// `"smiling looking at camera"`, `"two characters hugging"`) and select real
/// canonical e621 tags with category colors, post counts, and wiki meanings.
///
/// Returns the list of selected tag strings (with leading `-` for excluded tags
/// when [allowNegation] is `true`), or `null` if cancelled.
Future<List<String>?> showSemanticTagSearchSheet({
  required BuildContext context,
  required TagAutocompleteService tagAutocompleteService,
  SiteAccount? account,
  String? initialQuery,
  Set<String> existingTags = const {},
  bool allowNegation = false,
  String title = 'Semantic Tag Search',
  String actionLabel = 'Add tags',
  Duration onlineDebounce = const Duration(milliseconds: 450),
}) {
  final effectiveAccount =
      account ?? SiteAccount(id: 'semantic_anon', host: 'https://e621.net');
  final body = _SemanticTagSearchBody(
    semanticService: tagAutocompleteService.semanticSearch,
    account: effectiveAccount,
    initialQuery: initialQuery ?? '',
    existingTags: {for (final t in existingTags) t.trim().toLowerCase()},
    allowNegation: allowNegation,
    title: title,
    actionLabel: actionLabel,
    onlineDebounce: onlineDebounce,
  );

  return showAdaptiveModalSheet<List<String>>(
    context: context,
    maxDialogWidth: 620,
    maxDialogHeight: 760,
    bottomSheetHeightFactor: 0.90,
    builder: (_) => body,
  );
}

class _SemanticTagSearchBody extends StatefulWidget {
  const _SemanticTagSearchBody({
    required this.semanticService,
    required this.account,
    required this.initialQuery,
    required this.existingTags,
    required this.allowNegation,
    required this.title,
    required this.actionLabel,
    required this.onlineDebounce,
  });

  final SemanticTagSearchService semanticService;
  final SiteAccount account;
  final String initialQuery;
  final Set<String> existingTags;
  final bool allowNegation;
  final String title;
  final String actionLabel;
  final Duration onlineDebounce;

  @override
  State<_SemanticTagSearchBody> createState() => _SemanticTagSearchBodyState();
}

class _SemanticTagSearchBodyState extends State<_SemanticTagSearchBody> {
  static const List<String> _exampleQueries = [
    'smiling looking at camera',
    'fluffy fox in woods',
    'wearing hoodie',
    'two characters hugging',
    'blue glowing eyes',
    'simple background',
  ];

  static const List<(int?, String)> _categoryFilters = [
    (null, 'All'),
    (0, 'General'),
    (5, 'Species'),
    (4, 'Character'),
    (3, 'Copyright'),
    (7, 'Meta'),
    (1, 'Artist'),
  ];

  late final TextEditingController _queryController;
  final FocusNode _queryFocusNode = FocusNode();

  int? _categoryFilter;
  bool _includeWikiSearch = true;
  bool _loadingOnline = false;
  List<SemanticTagMatch> _localMatches = const [];
  List<SemanticTagMatch> _onlineMatches = const [];

  /// Selected canonical tag -> `true` if excluded (`-tag`), `false` if included.
  final Map<String, bool> _selectedTags = <String, bool>{};

  Timer? _localScanDebounceTimer;
  Timer? _onlineDebounceTimer;
  CancelToken? _onlineCancelToken;
  int _localScanGen = 0;

  @override
  void initState() {
    super.initState();
    _queryController = TextEditingController(text: widget.initialQuery);
    if (widget.initialQuery.trim().isNotEmpty) {
      _runSearch(widget.initialQuery);
    }
  }

  @override
  void dispose() {
    _localScanDebounceTimer?.cancel();
    _onlineDebounceTimer?.cancel();
    _onlineCancelToken?.cancel('Disposed');
    _queryController.dispose();
    _queryFocusNode.dispose();
    super.dispose();
  }

  void _runSearch(String rawQuery) {
    _localScanDebounceTimer?.cancel();
    _localScanGen++;
    _onlineDebounceTimer?.cancel();
    _onlineCancelToken?.cancel('Superseded');

    final trimmed = rawQuery.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _localMatches = const [];
        _onlineMatches = const [];
        _loadingOnline = false;
      });
      return;
    }

    final instant = widget.semanticService.searchLocalInstant(
      trimmed,
      categoryFilter: _categoryFilter,
      limit: 30,
    );
    setState(() {
      _localMatches = instant;
      _onlineMatches = const [];
      _loadingOnline = _includeWikiSearch && trimmed.length >= 2;
    });

    if (widget.semanticService.hasLocalDatabase) {
      final gen = _localScanGen;
      final category = _categoryFilter;
      final delay = widget.onlineDebounce == Duration.zero
          ? Duration.zero
          : const Duration(milliseconds: 140);
      _localScanDebounceTimer = Timer(delay, () {
        unawaited(
          _fetchLocalWordMatches(trimmed, categoryFilter: category, gen: gen),
        );
      });
    }

    if (_includeWikiSearch && trimmed.length >= 2) {
      _onlineDebounceTimer = Timer(widget.onlineDebounce, () {
        unawaited(_fetchOnlineMatches(trimmed));
      });
    }
  }

  Future<void> _fetchLocalWordMatches(
    String query, {
    required int? categoryFilter,
    required int gen,
  }) async {
    try {
      final full = await widget.semanticService.searchLocalAsync(
        query,
        categoryFilter: categoryFilter,
        limit: 30,
      );
      if (!mounted ||
          gen != _localScanGen ||
          _queryController.text.trim() != query ||
          _categoryFilter != categoryFilter) {
        return;
      }
      setState(() => _localMatches = full);
    } catch (_) {
      // Non-fatal: instant dictionary/prefix matches remain visible.
    }
  }

  Future<void> _fetchOnlineMatches(String query) async {
    final token = CancelToken();
    _onlineCancelToken = token;
    try {
      final online = await widget.semanticService.searchOnline(
        account: widget.account,
        rawQuery: query,
        categoryFilter: _categoryFilter,
        limit: 20,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      if (_queryController.text.trim() != query) return;
      setState(() {
        _onlineMatches = online;
        _loadingOnline = false;
      });
    } catch (_) {
      if (!mounted || token.isCancelled) return;
      setState(() => _loadingOnline = false);
    }
  }

  void _toggleTag(String tagName, {bool exclude = false}) {
    setState(() {
      if (_selectedTags.containsKey(tagName)) {
        if (exclude && _selectedTags[tagName] == false) {
          _selectedTags[tagName] = true;
        } else if (!exclude && _selectedTags[tagName] == true) {
          _selectedTags[tagName] = false;
        } else {
          _selectedTags.remove(tagName);
        }
      } else {
        _selectedTags[tagName] = exclude;
      }
    });
  }

  void _applySelected() {
    final result = <String>[
      for (final entry in _selectedTags.entries)
        entry.value ? '-${entry.key}' : entry.key,
    ];
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final brightness = theme.brightness;

    final merged = SemanticTagSearchService.mergeResults(
      local: _localMatches,
      online: _onlineMatches,
      limit: 40,
    );
    final hasQuery = _queryController.text.trim().isNotEmpty;

    return SafeArea(
      top: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ExpressiveHeaderBar(
                        icon: Icons.manage_search_rounded,
                        title: widget.title,
                        subtitle:
                            'Describe what you see or want in plain English — no need to memorize exact e621 tags.',
                        padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
                        trailing: [
                          IconButton(
                            tooltip: 'Close',
                            onPressed: () => Navigator.of(context).pop(),
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                        child: TextField(
                          key: const ValueKey('semantic_tag_search_input'),
                          controller: _queryController,
                          focusNode: _queryFocusNode,
                          autofocus: true,
                          textInputAction: TextInputAction.search,
                          onChanged: _runSearch,
                          onSubmitted: _runSearch,
                          decoration: InputDecoration(
                            hintText:
                                'e.g. "fluffy fox in woods", "smiling at camera", "hoodie"...',
                            prefixIcon: const Icon(Icons.search_rounded),
                            suffixIcon: hasQuery
                                ? IconButton(
                                    tooltip: 'Clear',
                                    onPressed: () {
                                      _queryController.clear();
                                      _runSearch('');
                                    },
                                    icon: const Icon(Icons.clear),
                                  )
                                : null,
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ),
                      ListingFilterChipStrip<int?>.chips(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        spacing: 8,
                        chips: [
                          for (final (catId, label) in _categoryFilters)
                            ChoiceChip(
                              key: ValueKey('semantic_cat_${catId ?? 'all'}'),
                              label: Text(label),
                              selected: _categoryFilter == catId,
                              onSelected: (_) {
                                setState(() => _categoryFilter = catId);
                                _runSearch(_queryController.text);
                              },
                            ),
                          FilterChip(
                            key: const ValueKey('semantic_wiki_toggle'),
                            label: const Text('e621 Wiki meanings'),
                            avatar: const Icon(
                              Icons.menu_book_outlined,
                              size: 16,
                            ),
                            selected: _includeWikiSearch,
                            onSelected: (value) {
                              setState(() => _includeWikiSearch = value);
                              _runSearch(_queryController.text);
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (_loadingOnline)
                        const LinearProgressIndicator(minHeight: 2),
                      const Divider(height: 1),
                    ],
                  ),
                ),
                if (!hasQuery)
                  SliverToBoxAdapter(child: _buildEmptyGuide(theme, colors))
                else if (merged.isEmpty && !_loadingOnline)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: _buildNoResults(),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    sliver: SliverList.separated(
                      itemCount: merged.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, index) => _buildMatchTile(
                        theme,
                        colors,
                        brightness,
                        merged[index],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const Divider(height: 1),
          _buildBottomSelectionBar(theme, colors),
        ],
      ),
    );
  }

  Widget _buildEmptyGuide(ThemeData theme, ColorScheme colors) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Try describing something in plain English',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final sample in _exampleQueries)
                ActionChip(
                  key: ValueKey('semantic_example_${sample.replaceAll(' ', '_')}'),
                  avatar: const Icon(Icons.lightbulb_outline, size: 16),
                  label: Text(sample),
                  onPressed: () {
                    _queryController.text = sample;
                    _queryController.selection = TextSelection.collapsed(
                      offset: sample.length,
                    );
                    _runSearch(sample);
                  },
                ),
            ],
          ),
          const SizedBox(height: 16),
          ExpressiveBannerCard(
            tone: ExpressiveBannerTone.info,
            message: widget.semanticService.hasLocalDatabase
                ? 'Matches everyday words, synonyms, compound tags, aliases in your local SQLite e621 tag database, and e621 tag wiki definitions.'
                : 'Matches everyday words, synonyms, and e621 tag wiki definitions. Tip: sync the local Tag Database in Settings for instant offline results with post counts.',
          ),
        ],
      ),
    );
  }

  Widget _buildNoResults() {
    return const Center(
      child: Padding(
        padding: EdgeInsets.all(24),
        child: ExpressiveEmptyState(
          icon: Icons.search_off_rounded,
          title: 'No matching tags found',
          subtitle:
              'Try shorter descriptive words like "forest", "smiling", "hoodie", or "blue eyes".',
        ),
      ),
    );
  }

  Widget _buildMatchTile(
    ThemeData theme,
    ColorScheme colors,
    Brightness brightness,
    SemanticTagMatch match,
  ) {
    final tag = match.tag;
    final tagColor = tagCategoryColor(tag.tagCategory, brightness);
    final isSelected = _selectedTags.containsKey(tag.name);
    final isExcluded = _selectedTags[tag.name] == true;
    final alreadyPresent = widget.existingTags.contains(tag.name.toLowerCase());

    return InkWell(
      key: ValueKey('semantic_result_${tag.name}'),
      onTap: () => _toggleTag(tag.name),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(
                isSelected
                    ? (isExcluded
                          ? Icons.remove_circle_rounded
                          : Icons.check_circle_rounded)
                    : Icons.radio_button_unchecked_rounded,
                size: 22,
                color: isSelected
                    ? (isExcluded ? colors.error : colors.primary)
                    : colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          isExcluded ? '-${tag.name}' : tag.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            color: isExcluded ? colors.error : tagColor,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (tag.postCount > 0) ...[
                        const SizedBox(width: 8),
                        Text(
                          tag.formattedPostCount,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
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
                        label: tag.categoryLabel,
                        tone: AppStatusTone.neutral,
                      ),
                      AppStatusPill(
                        label: match.matchReason,
                        tone: match.isWikiMatch
                            ? AppStatusTone.secondary
                            : AppStatusTone.primary,
                      ),
                      if (alreadyPresent)
                        const AppStatusPill(
                          label: 'Already added',
                          tone: AppStatusTone.neutral,
                        ),
                    ],
                  ),
                  if (match.description != null &&
                      match.description!.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      match.description!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (widget.allowNegation) ...[
              const SizedBox(width: 8),
              IconButton(
                key: ValueKey('semantic_exclude_${tag.name}'),
                tooltip: isExcluded
                    ? 'Remove exclusion'
                    : 'Exclude tag (-${tag.name})',
                onPressed: () => _toggleTag(tag.name, exclude: true),
                icon: Icon(
                  Icons.do_not_disturb_on_outlined,
                  size: 20,
                  color: isExcluded ? colors.error : colors.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildBottomSelectionBar(ThemeData theme, ColorScheme colors) {
    final count = _selectedTags.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (count > 0) ...[
            ListingFilterChipStrip<void>.chips(
              spacing: 8,
              chips: [
                for (final entry in _selectedTags.entries)
                  InputChip(
                    label: Text(
                      entry.value ? '-${entry.key}' : entry.key,
                      style: entry.value
                          ? theme.textTheme.labelLarge?.copyWith(
                              color: colors.error,
                            )
                          : null,
                    ),
                    onDeleted: () =>
                        setState(() => _selectedTags.remove(entry.key)),
                  ),
              ],
            ),
            const SizedBox(height: 8),
          ],
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                if (count > 0)
                  TextButton(
                    onPressed: () => setState(() => _selectedTags.clear()),
                    child: const Text('Clear'),
                  ),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton.icon(
                  key: const ValueKey('semantic_tag_apply_button'),
                  onPressed: count == 0 ? null : _applySelected,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: Text(
                    count == 0
                        ? widget.actionLabel
                        : '${widget.actionLabel} ($count)',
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
