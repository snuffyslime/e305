import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/posts/post_summary.dart';
import '../../data/tags/search_cheatsheet_suggestions.dart';
import '../../data/tags/semantic_tag_search.dart';
import '../../data/tags/tag_database_repository.dart';
import '../post_viewer/tag_category_colors.dart';
import '../widgets/expressive_ui.dart';

export '../../data/tags/search_cheatsheet_suggestions.dart'
    show CheatsheetTagSuggestion, SearchCheatsheetSuggestions;

/// Active whitespace-delimited tag token around the text cursor.
class TagCursorToken {
  const TagCursorToken({
    required this.start,
    required this.end,
    required this.word,
    required this.prefix,
    required this.cleanWord,
  });

  final int start;
  final int end;
  final String word;

  /// Leading tag modifier (`-` or `~`), or `''`.
  final String prefix;

  /// Token without any leading `-` or `~` modifier.
  final String cleanWord;
}

/// Extracts the active whitespace-delimited tag token surrounding [cursorOffset].
TagCursorToken? extractCursorToken(String text, int cursorOffset) {
  if (text.isEmpty) return null;
  final clamped = cursorOffset < 0 || cursorOffset > text.length
      ? text.length
      : cursorOffset;

  var start = clamped;
  while (start > 0 && !RegExp(r'\s').hasMatch(text[start - 1])) {
    start--;
  }
  var end = clamped;
  while (end < text.length && !RegExp(r'\s').hasMatch(text[end])) {
    end++;
  }
  if (start == end) return null;

  final word = text.substring(start, end);
  var prefix = '';
  var cleanWord = word;
  if (word.startsWith('-') || word.startsWith('~')) {
    prefix = word[0];
    cleanWord = word.substring(1);
  }
  return TagCursorToken(
    start: start,
    end: end,
    word: word,
    prefix: prefix,
    cleanWord: cleanWord,
  );
}

/// Replaces only the active token around the cursor in [current] with [tagName],
/// preserving any leading `-`/`~` modifier and surrounding lines, and moves the
/// collapsed cursor right after the inserted tag (and trailing space, unless
/// [tagName] is a bare metatag prefix ending in `:`).
TextEditingValue replaceCursorToken(TextEditingValue current, String tagName) {
  final text = current.text;
  final cursor = current.selection.baseOffset;
  final token = extractCursorToken(text, cursor);
  final needsTrailingSpace = !tagName.endsWith(':');

  if (token == null) {
    final trimmed = text.trimRight();
    final suffix = needsTrailingSpace ? ' ' : '';
    final nextText = trimmed.isEmpty
        ? '$tagName$suffix'
        : '$trimmed $tagName$suffix';
    return TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextText.length),
    );
  }

  final replacement = '${token.prefix}$tagName';
  final before = text.substring(0, token.start);
  final after = text.substring(token.end);
  final hasTrailingSpace = after.startsWith(' ');
  final inserted = !needsTrailingSpace || hasTrailingSpace
      ? replacement
      : '$replacement ';
  final nextText = '$before$inserted$after';
  final nextCursorOffset = needsTrailingSpace
      ? before.length + replacement.length + 1 // right after trailing space
      : before.length + replacement.length;
  return TextEditingValue(
    text: nextText,
    selection: TextSelection.collapsed(
      offset: nextCursorOffset.clamp(0, nextText.length),
    ),
  );
}

/// Appends [tagsToAdd] to a space-separated tag [controller], skipping tags
/// already present (case-insensitive) and placing the cursor at the end.
void appendTagsToController(
  TextEditingController controller,
  Iterable<String> tagsToAdd,
) {
  final currentText = controller.text.trim();
  final existingLower = currentText
      .split(RegExp(r'\s+'))
      .where((t) => t.isNotEmpty)
      .map((t) => t.toLowerCase())
      .toSet();
  final additions = <String>[];
  for (final raw in tagsToAdd) {
    final clean = raw.trim();
    if (clean.isEmpty) continue;
    if (existingLower.add(clean.toLowerCase())) {
      additions.add(clean);
    }
  }
  if (additions.isEmpty) return;
  final nextText = currentText.isEmpty
      ? additions.join(' ')
      : '$currentText ${additions.join(' ')}';
  controller.value = TextEditingValue(
    text: nextText,
    selection: TextSelection.collapsed(offset: nextText.length),
  );
}

/// Shared tag suggestion engine that queries the local SQLite database first
/// (<5 ms, offline, supports aliases + semantic synonyms) and falls back
/// seamlessly to e621's online `GET /tags/autocomplete.json` before the first
/// sync completes.
class TagAutocompleteService {
  TagAutocompleteService({
    required this.apiClient,
    this.tagDatabaseRepository,
  }) : semanticSearch = SemanticTagSearchService(
         apiClient: apiClient,
         tagDatabaseRepository: tagDatabaseRepository,
       );

  final E621ApiClient apiClient;
  final TagDatabaseRepository? tagDatabaseRepository;
  final SemanticTagSearchService semanticSearch;

  bool get isUsingLocalDatabase =>
      tagDatabaseRepository?.state.hasLocalDatabase == true;

  /// Returns synchronous offline search cheatsheet metatag suggestions and typo
  /// autocorrections for [rawToken] with zero network or database latency.
  List<CheatsheetTagSuggestion> suggestCheatsheetSync(
    String rawToken, {
    int limit = 15,
  }) => SearchCheatsheetSuggestions.suggest(rawToken, limit: limit);

  /// Returns up to [limit] suggestions matching [rawToken], combining:
  /// - offline-instant e621 search cheatsheet metatags & typo autocorrect
  ///   (`order:fav` → `order:favcount`, `ratng:e` → `rating:e`, `-rating:s`,
  ///   `ord` → `order:`),
  /// - local SQLite prefix/alias search (or online `/tags/autocomplete.json`),
  /// - instant plain-English semantic concept rescue (`"woods"` → `forest`).
  Future<List<TagSuggestion>> suggest({
    required SiteAccount account,
    required String rawToken,
    int limit = 15,
    CancelToken? cancelToken,
    bool includeCheatsheet = true,
  }) async {
    final clean = SearchCheatsheetSuggestions.stripPrefix(rawToken);
    if (clean.isEmpty) {
      return const [];
    }

    // Explicit metatag tokens (`order:`, `order:fav`, `ratng:e`, `-type:w`,
    // etc.) are resolved offline from the cheatsheet catalog with zero network
    // latency and without hitting `/tags/autocomplete.json`.
    if (clean.contains(':')) {
      if (!includeCheatsheet) return const [];
      return SearchCheatsheetSuggestions.suggest(rawToken, limit: limit);
    }

    final cheatsheetHits = includeCheatsheet
        ? SearchCheatsheetSuggestions.suggest(rawToken, limit: limit)
        : const <CheatsheetTagSuggestion>[];

    List<TagSuggestion> base;
    if (isUsingLocalDatabase) {
      base = tagDatabaseRepository!.searchLocal(clean, limit: limit);
    } else if (clean.length < 3) {
      return cheatsheetHits.length > limit
          ? cheatsheetHits.sublist(0, limit)
          : cheatsheetHits;
    } else {
      try {
        final results = await apiClient.autocompleteTags(
          account: account,
          query: rawToken,
          cancelToken: cancelToken,
        );
        base = results.length > limit ? results.sublist(0, limit) : results;
      } on ApiException {
        if (cheatsheetHits.isNotEmpty) {
          return cheatsheetHits.length > limit
              ? cheatsheetHits.sublist(0, limit)
              : cheatsheetHits;
        }
        rethrow;
      }
    }

    if (base.isEmpty && cheatsheetHits.isNotEmpty) {
      return cheatsheetHits.length > limit
          ? cheatsheetHits.sublist(0, limit)
          : cheatsheetHits;
    }

    if (base.isEmpty && clean.length >= 2) {
      // No prefix/alias or metatag hits found — rescue the user with instant
      // offline plain-English semantic concept suggestions (e.g. "woods" -> forest).
      return semanticSearch.expandInlineSuggestions(clean, limit: limit);
    }

    if (cheatsheetHits.isEmpty) {
      return base;
    }

    return _mergePlainWordSuggestions(
      cleanLower: clean.toLowerCase(),
      normalTags: base,
      cheatsheetHits: cheatsheetHits,
      limit: limit,
    );
  }

  /// Merges plain-word cheatsheet prefix matches (e.g. `order` → `order:`,
  /// `rat` → `rating:`, `sta` → `status:`) with real tag results without
  /// crowding out or displacing normal tags.
  static List<TagSuggestion> _mergePlainWordSuggestions({
    required String cleanLower,
    required List<TagSuggestion> normalTags,
    required List<CheatsheetTagSuggestion> cheatsheetHits,
    required int limit,
  }) {
    final exactNormalTags = <TagSuggestion>[];
    final otherNormalTags = <TagSuggestion>[];
    for (final tag in normalTags) {
      if (tag.name.toLowerCase() == cleanLower) {
        exactNormalTags.add(tag);
      } else {
        otherNormalTags.add(tag);
      }
    }

    final exactMetatagKey = '$cleanLower:';
    final exactCheatsheet = <CheatsheetTagSuggestion>[];
    final partialCheatsheet = <CheatsheetTagSuggestion>[];
    for (final hit in cheatsheetHits) {
      if (hit.name.toLowerCase() == exactMetatagKey) {
        exactCheatsheet.add(hit);
      } else {
        partialCheatsheet.add(hit);
      }
    }

    final maxPartial = limit <= 4 ? 1 : 2;
    final cappedPartial = partialCheatsheet.length > maxPartial
        ? partialCheatsheet.sublist(0, maxPartial)
        : partialCheatsheet;

    final merged = <TagSuggestion>[];
    void addUpTo(Iterable<TagSuggestion> items, int maxTotal) {
      for (final item in items) {
        if (merged.length >= maxTotal) break;
        merged.add(item);
      }
    }

    // 1. Exact real tag match stays #1 (e.g. `rat` -> `rat`).
    addUpTo(exactNormalTags, limit);
    // 2. Exact metatag key match stays prominent (e.g. `order` -> `order:`).
    addUpTo(exactCheatsheet, limit);
    // 3. Normal tag matches come before non-exact partial metatag prefixes
    //    (e.g. `sta` keeps `standing` above `status:` / `statuslocked:`),
    //    while reserving trailing slots so partial metatags stay discoverable.
    final normalBudget = (limit - cappedPartial.length).clamp(0, limit);
    addUpTo(otherNormalTags, normalBudget);
    addUpTo(cappedPartial, limit);
    return merged;
  }
}

/// Shared color-coded tag autocomplete suggestion dropdown used by both the
/// Search Bar and the Post Editor.
class TagSuggestionsPanel extends StatefulWidget {
  const TagSuggestionsPanel({
    super.key,
    required this.suggestions,
    required this.onSelected,
    this.maxHeight = 240,
    this.highlightedIndex,
  });

  final List<TagSuggestion> suggestions;
  final ValueChanged<String> onSelected;
  final double maxHeight;
  final int? highlightedIndex;

  @override
  State<TagSuggestionsPanel> createState() => _TagSuggestionsPanelState();
}

class _TagSuggestionsPanelState extends State<TagSuggestionsPanel> {
  final ScrollController _scrollController = ScrollController();
  final Map<int, GlobalKey> _itemKeys = <int, GlobalKey>{};

  @override
  void didUpdateWidget(covariant TagSuggestionsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.suggestions.length != oldWidget.suggestions.length) {
      _itemKeys.removeWhere((index, _) => index >= widget.suggestions.length);
    }
    if (widget.highlightedIndex != oldWidget.highlightedIndex &&
        widget.highlightedIndex != null) {
      _scrollHighlightedIntoView(widget.highlightedIndex!);
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollHighlightedIntoView(int index) {
    if (index < 0 || index >= widget.suggestions.length) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final itemContext = _itemKeys[index]?.currentContext;
      if (itemContext != null) {
        Scrollable.ensureVisible(
          itemContext,
          alignmentPolicy: ScrollPositionAlignmentPolicy.explicit,
          alignment: 0.5,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOutCubic,
        );
        return;
      }
      if (!_scrollController.hasClients) return;
      final position = _scrollController.position;
      const estimatedItemExtent = 68.0;
      final target = (index * estimatedItemExtent - widget.maxHeight * 0.35)
          .clamp(position.minScrollExtent, position.maxScrollExtent);
      _scrollController.jumpTo(target);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final brightness = theme.brightness;

    return Material(
      elevation: 3,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: isAmoledDarkTheme(context)
            ? amoledHairlineBorderSide(context)
            : BorderSide(
                color: colors.outlineVariant.withValues(alpha: 0.45),
              ),
      ),
      color: colors.surfaceContainerHigh,
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: widget.maxHeight),
        child: ListView.separated(
          controller: _scrollController,
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 4),
          itemCount: widget.suggestions.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final item = widget.suggestions[index];
            final tagColor = tagCategoryColor(item.tagCategory, brightness);
            final isCheatsheet = item is CheatsheetTagSuggestion;
            final isHighlighted = widget.highlightedIndex == index;
            final subtitleText = isCheatsheet
                ? (item.correctedFrom != null
                      ? '${item.correctedFrom} → ${item.description}'
                      : item.description)
                : (item.antecedentName != null
                      ? '${item.antecedentName} → ${item.categoryLabel}'
                      : item.categoryLabel);
            final trailingText = isCheatsheet
                ? item.trailingLabel
                : item.formattedPostCount;
            final rowKey = _itemKeys.putIfAbsent(index, GlobalKey.new);

            return Semantics(
              selected: isHighlighted,
              child: Padding(
                key: rowKey,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: ListTile(
                  selected: isHighlighted,
                  selectedTileColor: colors.secondaryContainer,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: isHighlighted
                        ? BorderSide(
                            color: colors.primary.withValues(alpha: 0.45),
                          )
                        : BorderSide.none,
                  ),
                  title: Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: tagColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: Text(
                    subtitleText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: isHighlighted
                          ? colors.onSecondaryContainer.withValues(alpha: 0.85)
                          : colors.onSurfaceVariant,
                    ),
                  ),
                  trailing: Text(
                    trailingText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: isHighlighted
                          ? colors.primary
                          : colors.onSurfaceVariant,
                      fontWeight: isHighlighted ? FontWeight.w700 : null,
                    ),
                  ),
                  onTap: () => widget.onSelected(item.name),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
