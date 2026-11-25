import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/site_account.dart';
import '../../data/ai_tagger/ai_tagger_models.dart';
import '../../data/ai_tagger/ai_tagger_service.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/posts/post_detail.dart';
import '../../data/posts/post_summary.dart';
import '../../data/settings/app_settings.dart';
import '../../data/tags/tag_database_repository.dart';
import '../../data/uploads/post_upload_models.dart';
import '../ai_tagger/ai_tag_suggestions_sheet.dart';
import '../post_viewer/tag_category_colors.dart';
import '../tags/semantic_tag_search_sheet.dart';
import '../tags/tag_autocomplete.dart';
import '../widgets/expressive_ui.dart';
import 'avoid_posting_banner.dart';
import 'batch_upload_section.dart';

/// Step-by-step full-preview review and tagging screen for a queued batch of
/// posts before uploading.
///
/// Edits directly update the shared [BatchQueueItem] instances in [items] so
/// returning to [BatchUploadSection] preserves every change immediately.
class BatchItemReviewScreen extends StatefulWidget {
  const BatchItemReviewScreen({
    super.key,
    required this.items,
    required this.initialIndex,
    required this.sharedTags,
    required this.sharedRating,
    required this.account,
    required this.apiClient,
    required this.onCheckIqdb,
    required this.onMoveItem,
    required this.onRemoveItem,
    required this.onChanged,
    this.tagAutocompleteService,
    this.aiTaggerService,
    this.settingsRepository,
    this.tagDatabaseRepository,
    this.onOpenPost,
    this.autocompleteDebounce = const Duration(milliseconds: 220),
  });

  final List<BatchQueueItem> items;
  final int initialIndex;
  final String sharedTags;
  final String? sharedRating;
  final SiteAccount? account;
  final E621ApiClient apiClient;
  final Future<void> Function(BatchQueueItem item) onCheckIqdb;
  final void Function(int index, int delta) onMoveItem;
  final void Function(int index) onRemoveItem;
  final VoidCallback onChanged;
  final TagAutocompleteService? tagAutocompleteService;
  final AiTaggerService? aiTaggerService;
  final SettingsRepository? settingsRepository;
  final TagDatabaseRepository? tagDatabaseRepository;
  final Future<void> Function(int postId, PostSummary? summary)? onOpenPost;
  final Duration autocompleteDebounce;

  @override
  State<BatchItemReviewScreen> createState() => _BatchItemReviewScreenState();
}

class _BatchItemReviewScreenState extends State<BatchItemReviewScreen> {
  late int _currentIndex;
  late final AvoidPostingDetailsFetcher _avoidPostingDetails;
  Timer? _autocompleteTimer;
  CancelToken? _autocompleteCancelToken;
  List<TagSuggestion> _tagSuggestions = const [];

  @override
  void initState() {
    super.initState();
    _avoidPostingDetails = AvoidPostingDetailsFetcher(
      apiClient: widget.apiClient,
    );
    _currentIndex = widget.items.isEmpty
        ? 0
        : widget.initialIndex.clamp(0, widget.items.length - 1);
  }

  @override
  void dispose() {
    _autocompleteTimer?.cancel();
    _autocompleteCancelToken?.cancel('Disposed');
    _avoidPostingDetails.dispose();
    super.dispose();
  }

  List<AvoidPostingMatch> _avoidPostingMatchesFor(List<String> effectiveTags) {
    final repo = widget.tagDatabaseRepository;
    if (repo == null) return const [];
    final matches = repo.checkAvoidPostingsLocal(effectiveTags);
    if (matches.isNotEmpty) {
      _avoidPostingDetails.ensureFetched(
        account: widget.account,
        matches: matches,
        onUpdated: () {
          if (mounted) setState(() {});
        },
      );
    }
    return matches;
  }

  void _removeAvoidPostingTag(BatchQueueItem item, AvoidPostingMatch match) {
    final removedFromOwn = removeAvoidPostingMatchFromController(
      item.extraTagsController,
      match,
    );
    if (!removedFromOwn) {
      // Tag came from shared tags — exclude it for this post with `-tag`.
      final exclusion = '-${match.typedTag}';
      final current = item.extraTagsController.text.trim();
      final next = current.isEmpty ? exclusion : '$current $exclusion';
      item.extraTagsController.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
    }
    widget.onChanged();
    setState(() {});
  }

  BatchQueueItem? get _currentItem =>
      widget.items.isNotEmpty &&
          _currentIndex >= 0 &&
          _currentIndex < widget.items.length
      ? widget.items[_currentIndex]
      : null;

  void _goTo(int index) {
    if (widget.items.isEmpty) return;
    final clamped = index.clamp(0, widget.items.length - 1);
    if (clamped == _currentIndex) return;
    _autocompleteTimer?.cancel();
    _autocompleteCancelToken?.cancel('Switched item');
    setState(() {
      _currentIndex = clamped;
      _tagSuggestions = const [];
    });
  }

  void _scheduleAutocomplete(BatchQueueItem item) {
    _autocompleteTimer?.cancel();
    final service = widget.tagAutocompleteService;
    final account = widget.account;
    if (service == null || account == null) return;

    final token = extractCursorToken(
      item.extraTagsController.text,
      item.extraTagsController.selection.baseOffset,
    );
    if (token == null || token.cleanWord.length < 2) {
      if (_tagSuggestions.isNotEmpty) {
        setState(() => _tagSuggestions = const []);
      }
      return;
    }

    _autocompleteTimer = Timer(widget.autocompleteDebounce, () async {
      _autocompleteCancelToken?.cancel('Superseded');
      final cancelToken = CancelToken();
      _autocompleteCancelToken = cancelToken;
      try {
        final results = await service.suggest(
          account: account,
          rawToken: token.cleanWord,
          limit: 8,
          cancelToken: cancelToken,
        );
        if (!mounted || cancelToken.isCancelled) return;
        setState(() => _tagSuggestions = results);
      } catch (_) {
        // Ignore transient autocomplete errors.
      }
    });
  }

  void _applySuggestion(BatchQueueItem item, TagSuggestion suggestion) {
    item.extraTagsController.value = replaceCursorToken(
      item.extraTagsController.value,
      suggestion.name,
    );
    widget.onChanged();
    setState(() => _tagSuggestions = const []);
  }

  Future<void> _runIqdbCheck(BatchQueueItem item) async {
    await widget.onCheckIqdb(item);
    if (mounted) setState(() {});
  }

  void _moveCurrent(int delta) {
    final target = _currentIndex + delta;
    if (target < 0 || target >= widget.items.length) return;
    widget.onMoveItem(_currentIndex, delta);
    setState(() {
      _currentIndex = target;
      _tagSuggestions = const [];
    });
  }

  void _removeCurrent() {
    if (widget.items.isEmpty) return;
    widget.onRemoveItem(_currentIndex);
    if (widget.items.isEmpty) {
      setState(() {
        _tagSuggestions = const [];
      });
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _currentIndex = _currentIndex.clamp(0, widget.items.length - 1);
      _tagSuggestions = const [];
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final item = _currentItem;

    if (item == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Review & Tag')),
        body: const Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.all(24),
            child: ExpressiveEmptyState(
              icon: Icons.collections_outlined,
              title: 'No posts in queue.',
            ),
          ),
        ),
      );
    }

    final total = widget.items.length;
    final effectiveRating = item.ratingOverride ?? widget.sharedRating;
    final effectiveTags = mergeUploadTagList(
      widget.sharedTags,
      item.extraTagsController.text,
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Review & Tag (${_currentIndex + 1} / $total)',
          key: const ValueKey('review_appbar_title'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            key: const ValueKey('review_move_earlier_button'),
            tooltip: 'Move earlier in pool',
            onPressed: _currentIndex > 0 ? () => _moveCurrent(-1) : null,
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          IconButton(
            key: const ValueKey('review_move_later_button'),
            tooltip: 'Move later in pool',
            onPressed: _currentIndex < total - 1
                ? () => _moveCurrent(1)
                : null,
            icon: const Icon(Icons.arrow_forward_rounded),
          ),
          IconButton(
            key: const ValueKey('review_remove_button'),
            tooltip: 'Remove from batch',
            onPressed: _removeCurrent,
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              key: ValueKey('review_scroll_${item.id}'),
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
              children: [
                if (total > 1) ...[
                  ListingFilterChipStrip<int>(
                    options: [
                      for (var i = 0; i < total; i++)
                        ListingFilterOption(
                          value: i,
                          label: '#${i + 1}',
                          chipKey: ValueKey('review_page_chip_$i'),
                        ),
                    ],
                    selectedValue: _currentIndex,
                    onSelected: _goTo,
                  ),
                  const SizedBox(height: 8),
                ],
                _buildLargePreviewCard(theme, colors, item),
                const SizedBox(height: 12),
                _buildIqdbCard(theme, colors, item),
                const SizedBox(height: 16),
                Text('Rating override', style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      key: const ValueKey('review_rating_shared'),
                      label: Text(
                        widget.sharedRating == null
                            ? 'Use shared (none)'
                            : 'Use shared (${widget.sharedRating!.toUpperCase()})',
                      ),
                      selected: item.ratingOverride == null,
                      onSelected: (_) {
                        setState(() => item.ratingOverride = null);
                        widget.onChanged();
                      },
                    ),
                    for (final entry in const [
                      ('s', 'Safe'),
                      ('q', 'Questionable'),
                      ('e', 'Explicit'),
                    ])
                      ChoiceChip(
                        key: ValueKey('review_rating_${entry.$1}'),
                        label: Text(entry.$2),
                        selected: item.ratingOverride == entry.$1,
                        onSelected: (_) {
                          setState(() => item.ratingOverride = entry.$1);
                          widget.onChanged();
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Per-post tags',
                      style: theme.textTheme.titleSmall,
                    ),
                    Text(
                      '${effectiveTags.length} total tag${effectiveTags.length == 1 ? '' : 's'}'
                      '${effectiveRating == null ? ' • Needs rating' : ''}',
                      key: const ValueKey('review_effective_count'),
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: effectiveTags.length >= 10
                            ? colors.primary
                            : colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (widget.settingsRepository?.settings
                            .isSemanticSearchButtonVisible ==
                        true)
                      OutlinedButton.icon(
                        key: const ValueKey('review_semantic_tags_button'),
                      onPressed: () async {
                        final autocomplete =
                            widget.tagAutocompleteService ??
                            TagAutocompleteService(
                              apiClient: widget.apiClient,
                              tagDatabaseRepository:
                                  widget.tagDatabaseRepository,
                            );
                        final selected = await showSemanticTagSearchSheet(
                          context: context,
                          tagAutocompleteService: autocomplete,
                          account: widget.account,
                          existingTags: effectiveTags.toSet(),
                          title: 'Find Tags by Description',
                          actionLabel: 'Add tags',
                        );
                        if (!mounted || selected == null || selected.isEmpty) {
                          return;
                        }
                        final mergedExisting = effectiveTags.toSet();
                        final toAdd = selected
                            .where((t) => !mergedExisting.contains(t))
                            .toList();
                        if (toAdd.isNotEmpty) {
                          appendTagsToController(
                            item.extraTagsController,
                            toAdd,
                          );
                          widget.onChanged();
                          setState(() {});
                        }
                      },
                      icon: const Icon(Icons.manage_search_rounded, size: 18),
                      label: const Text('Find Tags'),
                    ),
                    if (widget.aiTaggerService != null &&
                        widget.settingsRepository != null)
                      ListenableBuilder(
                        listenable: widget.settingsRepository!,
                        builder: (context, _) {
                          if (!widget
                              .settingsRepository!
                              .settings
                              .aiTaggingEnabled) {
                            return const SizedBox.shrink();
                          }
                          return FilledButton.tonalIcon(
                            key: const ValueKey(
                              'review_ai_suggest_tags_button',
                            ),
                            onPressed: () async {
                              final image = item.file != null
                                  ? AiImageInput(localPath: item.file!.path)
                                  : AiImageInput(remoteUrl: item.directUrl);
                              final selection = await showAiTagSuggestionsSheet(
                                context: context,
                                image: image,
                                aiTaggerService: widget.aiTaggerService!,
                                settingsRepository: widget.settingsRepository!,
                                tagDatabaseRepository:
                                    widget.tagDatabaseRepository,
                                existingTags: effectiveTags.toSet(),
                              );
                              if (!mounted || selection == null) return;
                              if (selection.tags.isNotEmpty) {
                                final mergedExisting = effectiveTags.toSet();
                                final toAdd = selection.tags
                                    .where((t) => !mergedExisting.contains(t))
                                    .toList();
                                if (toAdd.isNotEmpty) {
                                  final current = item.extraTagsController.text
                                      .trim();
                                  item.extraTagsController.text =
                                      current.isEmpty
                                      ? toAdd.join(' ')
                                      : '$current ${toAdd.join(' ')}';
                                }
                              }
                              if (selection.rating != null) {
                                item.ratingOverride = selection.rating;
                              }
                              widget.onChanged();
                              setState(() {});
                            },
                            icon: const Icon(
                              Icons.auto_awesome_outlined,
                              size: 18,
                            ),
                            label: const Text('AI Suggest Tags'),
                          );
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                KeyedSubtree(
                  key: ValueKey('review_tags_item_${item.id}'),
                  child: TextField(
                    key: const ValueKey('review_tags_input'),
                    controller: item.extraTagsController,
                    minLines: 3,
                    maxLines: 6,
                    keyboardType: TextInputType.multiline,
                    onChanged: (_) {
                      widget.onChanged();
                      setState(() {});
                      _scheduleAutocomplete(item);
                    },
                    decoration: const InputDecoration(
                      hintText:
                          'Add page-specific tags, or exclude shared tags with -tag…',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                Builder(
                  builder: (_) {
                    final avoidMatches = _avoidPostingMatchesFor(effectiveTags);
                    if (avoidMatches.isEmpty) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: AvoidPostingBanner(
                        matches: avoidMatches,
                        detailsByTag: _avoidPostingDetails.detailsByTag,
                        onRemoveTag: (match) =>
                            _removeAvoidPostingTag(item, match),
                        keyPrefix: 'review_avoid_posting',
                      ),
                    );
                  },
                ),
                if (_tagSuggestions.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final suggestion in _tagSuggestions)
                        ActionChip(
                          label: Text(
                            '${suggestion.name} (${suggestion.formattedPostCount})',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: tagCategoryColor(
                                suggestion.tagCategory,
                                theme.brightness,
                              ),
                            ),
                          ),
                          onPressed: () => _applySuggestion(item, suggestion),
                        ),
                    ],
                  ),
                ],
                if (effectiveTags.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Effective merged tags: ${effectiveTags.join(' ')}',
                    key: const ValueKey('review_effective_tags_text'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                KeyedSubtree(
                  key: ValueKey('review_sources_item_${item.id}'),
                  child: TextField(
                    key: const ValueKey('review_sources_input'),
                    controller: item.extraSourcesController,
                    minLines: 1,
                    maxLines: 4,
                    onChanged: (_) => widget.onChanged(),
                    decoration: const InputDecoration(
                      labelText: 'Per-post extra source(s) (optional)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                KeyedSubtree(
                  key: ValueKey('review_description_item_${item.id}'),
                  child: TextField(
                    key: const ValueKey('review_description_input'),
                    controller: item.descriptionController,
                    minLines: 2,
                    maxLines: 5,
                    onChanged: (_) => widget.onChanged(),
                    decoration: const InputDecoration(
                      labelText: 'Description override (optional, DText)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                KeyedSubtree(
                  key: ValueKey('review_parent_item_${item.id}'),
                  child: TextField(
                    key: const ValueKey('review_parent_input'),
                    controller: item.parentIdController,
                    keyboardType: TextInputType.number,
                    onChanged: (_) => widget.onChanged(),
                    decoration: const InputDecoration(
                      labelText: 'Parent post ID override (optional)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            border: Border(
              top: BorderSide(
                color: colors.outlineVariant.withValues(alpha: 0.4),
              ),
            ),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final prevButton = OutlinedButton.icon(
                key: const ValueKey('review_prev_button'),
                onPressed: _currentIndex > 0
                    ? () => _goTo(_currentIndex - 1)
                    : null,
                icon: const Icon(Icons.chevron_left_rounded),
                label: const Text('Previous'),
              );
              final nextOrDoneButton = _currentIndex < total - 1
                  ? FilledButton.icon(
                      key: const ValueKey('review_next_button'),
                      onPressed: () => _goTo(_currentIndex + 1),
                      icon: const Icon(Icons.chevron_right_rounded),
                      label: const Text('Next'),
                    )
                  : FilledButton.icon(
                      key: const ValueKey('review_done_button'),
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.check_rounded),
                      label: const Text('Done'),
                    );
              final textScale =
                  MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
              if (constraints.maxWidth >= 360 && textScale < 1.5) {
                return Row(
                  children: [
                    prevButton,
                    Expanded(
                      child: Text(
                        '${_currentIndex + 1} / $total',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.labelLarge,
                      ),
                    ),
                    nextOrDoneButton,
                  ],
                );
              }
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '${_currentIndex + 1} / $total',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelLarge,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 8,
                    runSpacing: 8,
                    children: [prevButton, nextOrDoneButton],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildLargePreviewCard(
    ThemeData theme,
    ColorScheme colors,
    BatchQueueItem item,
  ) {
    final file = item.file;
    Widget preview;
    if (file != null && file.isImage && File(file.path).existsSync()) {
      preview = Image.file(
        File(file.path),
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => _previewPlaceholder(
          theme,
          colors,
          Icons.broken_image_outlined,
          item.displayName,
        ),
      );
    } else if (item.directUrl != null && item.directUrl!.trim().isNotEmpty) {
      preview = _previewPlaceholder(
        theme,
        colors,
        Icons.link_rounded,
        item.directUrl!,
      );
    } else {
      preview = _previewPlaceholder(
        theme,
        colors,
        file?.isVideo == true
            ? Icons.movie_outlined
            : Icons.insert_drive_file_outlined,
        item.displayName,
      );
    }

    return Card(
      elevation: 0,
      color: colors.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: isAmoledDarkTheme(context)
            ? amoledHairlineBorderSide(context)
            : BorderSide(color: colors.outlineVariant.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 220,
            color: colors.surfaceContainerHighest.withValues(alpha: 0.5),
            alignment: Alignment.center,
            child: preview,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    item.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (file != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    formatFileSize(file.sizeBytes),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _previewPlaceholder(
    ThemeData theme,
    ColorScheme colors,
    IconData icon,
    String label,
  ) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 44, color: colors.onSurfaceVariant),
          const SizedBox(height: 8),
          Text(
            label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildIqdbCard(
    ThemeData theme,
    ColorScheme colors,
    BatchQueueItem item,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton.icon(
          key: const ValueKey('review_iqdb_button'),
          onPressed: item.checkingIqdb ? null : () => _runIqdbCheck(item),
          icon: item.checkingIqdb
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.image_search_rounded),
          label: Text(
            item.checkingIqdb
                ? 'Checking IQDB for duplicates…'
                : 'Check duplicates (IQDB)',
          ),
        ),
        if (item.iqdbError != null) ...[
          const SizedBox(height: 8),
          Text(
            item.iqdbError!,
            style: theme.textTheme.bodySmall?.copyWith(color: colors.error),
          ),
        ] else if (item.iqdbMatches != null && item.iqdbMatches!.isEmpty) ...[
          const SizedBox(height: 8),
          const ExpressiveBannerCard(
            key: ValueKey('review_iqdb_no_matches'),
            tone: ExpressiveBannerTone.secondary,
            icon: Icons.check_circle_outline_rounded,
            message: 'No similar posts found on IQDB.',
          ),
        ] else if (item.iqdbMatches != null &&
            item.iqdbMatches!.isNotEmpty) ...[
          const SizedBox(height: 8),
          Card(
            key: const ValueKey('review_iqdb_matches_card'),
            elevation: 0,
            color: colors.errorContainer.withValues(alpha: 0.5),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Possible duplicates found (${item.iqdbMatches!.length})',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: colors.onErrorContainer,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  for (final match in item.iqdbMatches!.take(4))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        'Post #${match.postId} (${match.score.toStringAsFixed(1)}% match)',
                      ),
                      trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                      onTap: widget.onOpenPost == null
                          ? null
                          : () => widget.onOpenPost!(
                              match.postId,
                              match.summary,
                            ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}
