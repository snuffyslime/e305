import 'dart:async';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/posts/post_summary.dart';
import '../../data/settings/app_settings.dart';
import '../../data/uploads/post_upload_models.dart';
import '../post_viewer/tag_category_colors.dart';
import '../tags/semantic_tag_search_sheet.dart';
import '../tags/tag_autocomplete.dart';
import '../tags/tag_colored_text_controller.dart';
import '../widgets/expressive_ui.dart';

enum BatchEditPoolAction { none, addToExisting, createNew }

/// User-configured batch edit operation to apply to selected existing posts via
/// `PATCH /posts/{id}.json` (`tag_string_diff`, `source_diff`, `rating`,
/// `parent_id`, `edit_reason`) and/or e621 Pool endpoints.
class BatchEditPostsPlan {
  const BatchEditPostsPlan({
    this.tagsToAdd = '',
    this.tagsToRemove = '',
    this.rating,
    this.sourcesToAdd = '',
    this.parentId,
    this.editReason = '',
    this.poolAction = BatchEditPoolAction.none,
    this.existingPoolId,
    this.existingPoolName,
    this.newPoolName = '',
    this.newPoolDescription = '',
    this.newPoolCategory = 'series',
  });

  final String tagsToAdd;
  final String tagsToRemove;
  final String? rating;
  final String sourcesToAdd;
  final int? parentId;
  final String editReason;

  final BatchEditPoolAction poolAction;
  final int? existingPoolId;
  final String? existingPoolName;
  final String newPoolName;
  final String newPoolDescription;
  final String newPoolCategory;

  /// Builds the e621 `post[tag_string_diff]` payload combining [tagsToAdd] and
  /// negated [tagsToRemove] tokens.
  String get tagStringDiff {
    final parts = <String>[];
    final seen = <String>{};
    for (final raw in tagsToAdd.trim().split(RegExp(r'\s+'))) {
      final token = raw.trim();
      if (token.isEmpty) continue;
      if (seen.add(token.toLowerCase())) {
        parts.add(token);
      }
    }
    for (final raw in tagsToRemove.trim().split(RegExp(r'\s+'))) {
      final token = raw.trim();
      if (token.isEmpty) continue;
      final negated = token.startsWith('-') ? token : '-$token';
      if (negated.length > 1 && seen.add(negated.toLowerCase())) {
        parts.add(negated);
      }
    }
    return parts.join(' ');
  }

  /// Builds the `post[source_diff]` payload (one URL per line).
  String get sourceDiff => sourcesToAdd
      .split('\n')
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .join('\n');

  /// Builds the [PostUpdateRequest] to send to `PATCH /posts/{id}.json`, or
  /// `null` if only a pool action was requested.
  PostUpdateRequest? toPostUpdateRequest() {
    final req = PostUpdateRequest(
      tagStringDiff: tagStringDiff.isNotEmpty ? tagStringDiff : null,
      rating: rating,
      sourceDiff: sourceDiff.isNotEmpty ? sourceDiff : null,
      parentId: parentId,
      editReason: editReason.trim().isNotEmpty ? editReason.trim() : null,
    );
    // Only edit posts if at least one actual post field (beyond editReason) changed.
    final hasFieldChange =
        tagStringDiff.isNotEmpty ||
        rating != null ||
        sourceDiff.isNotEmpty ||
        parentId != null;
    return hasFieldChange ? req : null;
  }

  bool get hasPoolAction => poolAction != BatchEditPoolAction.none;

  bool get hasAnyAction => toPostUpdateRequest() != null || hasPoolAction;
}

/// Opens the Material 3 bottom sheet for batch-editing [selectedCount]
/// already-uploaded posts (tags, rating, sources, parent ID, and/or pools).
Future<BatchEditPostsPlan?> showBatchEditPostsSheet({
  required BuildContext context,
  required int selectedCount,
  required SiteAccount account,
  required E621ApiClient apiClient,
  TagAutocompleteService? tagAutocompleteService,
  SettingsRepository? settingsRepository,
}) {
  return showAdaptiveModalSheet<BatchEditPostsPlan>(
    context: context,
    bottomSheetHeightFactor: 0.88,
    builder: (context) => _BatchEditPostsSheet(
      selectedCount: selectedCount,
      account: account,
      apiClient: apiClient,
      tagAutocompleteService: tagAutocompleteService,
      settingsRepository: settingsRepository,
    ),
  );
}

class _BatchEditPostsSheet extends StatefulWidget {
  const _BatchEditPostsSheet({
    required this.selectedCount,
    required this.account,
    required this.apiClient,
    this.tagAutocompleteService,
    this.settingsRepository,
  });

  final int selectedCount;
  final SiteAccount account;
  final E621ApiClient apiClient;
  final TagAutocompleteService? tagAutocompleteService;
  final SettingsRepository? settingsRepository;

  @override
  State<_BatchEditPostsSheet> createState() => _BatchEditPostsSheetState();
}

class _BatchEditPostsSheetState extends State<_BatchEditPostsSheet> {
  late final TagColoredTextController _addTagsController;
  late final TagColoredTextController _removeTagsController;
  final _sourcesController = TextEditingController();
  final _parentIdController = TextEditingController();
  final _editReasonController = TextEditingController();
  final _existingPoolIdController = TextEditingController();
  final _newPoolNameController = TextEditingController();
  final _newPoolDescriptionController = TextEditingController();

  String? _rating;
  BatchEditPoolAction _poolAction = BatchEditPoolAction.none;
  String _newPoolCategory = 'series';

  bool _lookingUpPool = false;
  PoolSummary? _resolvedPool;
  String? _poolError;

  Timer? _autocompleteTimer;
  CancelToken? _autocompleteCancelToken;
  bool _autocompleteForRemove = false;
  List<TagSuggestion> _suggestions = const [];

  @override
  void initState() {
    super.initState();
    _addTagsController = TagColoredTextController(
      tagAutocompleteService: widget.tagAutocompleteService,
      apiClient: widget.apiClient,
      accountProvider: () => widget.account,
    );
    _removeTagsController = TagColoredTextController(
      tagAutocompleteService: widget.tagAutocompleteService,
      apiClient: widget.apiClient,
      accountProvider: () => widget.account,
    );
    _addTagsController.addListener(_onAddTagsChanged);
    _removeTagsController.addListener(_onRemoveTagsChanged);
    _sourcesController.addListener(_refresh);
    _parentIdController.addListener(_refresh);
    _existingPoolIdController.addListener(_onExistingPoolChanged);
    _newPoolNameController.addListener(_refresh);
  }

  @override
  void dispose() {
    _autocompleteTimer?.cancel();
    _autocompleteCancelToken?.cancel('Disposed');
    _addTagsController.dispose();
    _removeTagsController.dispose();
    _sourcesController.dispose();
    _parentIdController.dispose();
    _editReasonController.dispose();
    _existingPoolIdController.dispose();
    _newPoolNameController.dispose();
    _newPoolDescriptionController.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _onExistingPoolChanged() {
    _resolvedPool = null;
    _poolError = null;
    if (mounted) setState(() {});
  }

  void _onAddTagsChanged() {
    setState(() {});
    _scheduleAutocomplete(_addTagsController, isRemoveField: false);
  }

  void _onRemoveTagsChanged() {
    setState(() {});
    _scheduleAutocomplete(_removeTagsController, isRemoveField: true);
  }

  void _scheduleAutocomplete(
    TextEditingController controller, {
    required bool isRemoveField,
  }) {
    _autocompleteTimer?.cancel();
    final service = widget.tagAutocompleteService;
    if (service == null) return;

    final token = extractCursorToken(
      controller.text,
      controller.selection.baseOffset,
    );
    if (token == null || token.cleanWord.length < 2) {
      if (_suggestions.isNotEmpty) setState(() => _suggestions = const []);
      return;
    }

    _autocompleteTimer = Timer(const Duration(milliseconds: 200), () async {
      _autocompleteCancelToken?.cancel('Superseded');
      final cancelToken = CancelToken();
      _autocompleteCancelToken = cancelToken;
      try {
        final results = await service.suggest(
          account: widget.account,
          rawToken: token.cleanWord,
          limit: 8,
          cancelToken: cancelToken,
        );
        if (!mounted || cancelToken.isCancelled) return;
        setState(() {
          _autocompleteForRemove = isRemoveField;
          _suggestions = results;
        });
      } catch (_) {
        // Ignore transient autocomplete errors.
      }
    });
  }

  void _applySuggestion(TagSuggestion suggestion) {
    final controller = _autocompleteForRemove
        ? _removeTagsController
        : _addTagsController;
    controller.value = replaceCursorToken(controller.value, suggestion.name);
    setState(() => _suggestions = const []);
  }

  Future<void> _openSemanticTagSearch({required bool forRemove}) async {
    final controller = forRemove ? _removeTagsController : _addTagsController;
    final existing = controller.text
        .trim()
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toSet();
    final service =
        widget.tagAutocompleteService ??
        TagAutocompleteService(apiClient: widget.apiClient);
    final selected = await showSemanticTagSearchSheet(
      context: context,
      tagAutocompleteService: service,
      account: widget.account,
      existingTags: existing,
      title: forRemove ? 'Find tags to remove' : 'Find tags to add',
      actionLabel: forRemove ? 'Remove tags' : 'Add tags',
    );
    if (!mounted || selected == null || selected.isEmpty) return;
    appendTagsToController(controller, selected);
  }

  Future<void> _lookupPool() async {
    final id = int.tryParse(_existingPoolIdController.text.trim());
    if (id == null || id <= 0) {
      setState(() => _poolError = 'Enter a valid numeric pool ID.');
      return;
    }
    setState(() {
      _lookingUpPool = true;
      _poolError = null;
      _resolvedPool = null;
    });
    try {
      final pool = await widget.apiClient.fetchPool(
        account: widget.account,
        poolId: id,
      );
      if (!mounted) return;
      setState(() {
        _lookingUpPool = false;
        _resolvedPool = pool;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _lookingUpPool = false;
        _poolError = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _lookingUpPool = false;
        _poolError = 'Could not look up pool #$id.';
      });
    }
  }

  BatchEditPostsPlan _buildPlan() {
    return BatchEditPostsPlan(
      tagsToAdd: _addTagsController.text.trim(),
      tagsToRemove: _removeTagsController.text.trim(),
      rating: _rating,
      sourcesToAdd: _sourcesController.text.trim(),
      parentId: int.tryParse(_parentIdController.text.trim()),
      editReason: _editReasonController.text.trim(),
      poolAction: _poolAction,
      existingPoolId: int.tryParse(_existingPoolIdController.text.trim()),
      existingPoolName: _resolvedPool?.displayName,
      newPoolName: _newPoolNameController.text.trim(),
      newPoolDescription: _newPoolDescriptionController.text.trim(),
      newPoolCategory: _newPoolCategory,
    );
  }

  bool get _canApply {
    final plan = _buildPlan();
    if (!plan.hasAnyAction) return false;
    if (_poolAction == BatchEditPoolAction.addToExisting &&
        (plan.existingPoolId == null || plan.existingPoolId! <= 0)) {
      return false;
    }
    if (_poolAction == BatchEditPoolAction.createNew &&
        plan.newPoolName.isEmpty) {
      return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExpressiveHeaderBar(
            key: const ValueKey('batch_edit_sheet_title'),
            icon: Icons.edit_note_rounded,
            title:
                'Batch edit ${widget.selectedCount} post${widget.selectedCount == 1 ? '' : 's'}',
            subtitle:
                'Changes apply sequentially using e621 tag/source diffs so existing tags on each post are preserved.',
            padding: EdgeInsets.zero,
          ),
          const SizedBox(height: 16),
          TextField(
            key: const ValueKey('batch_edit_add_tags_input'),
            controller: _addTagsController,
            minLines: 1,
            maxLines: 3,
            decoration: InputDecoration(
              labelText: 'Add tags (space-separated)',
              hintText: 'comic wolf artist:name',
              border: const OutlineInputBorder(),
              suffixIcon:
                  widget.settingsRepository?.settings
                          .isSemanticSearchButtonVisible ==
                      true
                  ? IconButton(
                      key: const ValueKey(
                        'batch_edit_add_semantic_tags_button',
                      ),
                      tooltip: 'Find tags by description',
                      onPressed: () =>
                          _openSemanticTagSearch(forRemove: false),
                      icon: const Icon(Icons.manage_search_rounded),
                    )
                  : null,
            ),
          ),
          if (!_autocompleteForRemove && _suggestions.isNotEmpty) ...[
            const SizedBox(height: 8),
            _buildSuggestionChips(theme),
          ],
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('batch_edit_remove_tags_input'),
            controller: _removeTagsController,
            minLines: 1,
            maxLines: 3,
            decoration: InputDecoration(
              labelText: 'Remove tags (space-separated)',
              hintText: 'tagme wrong_tag',
              border: const OutlineInputBorder(),
              suffixIcon:
                  widget.settingsRepository?.settings
                          .isSemanticSearchButtonVisible ==
                      true
                  ? IconButton(
                      key: const ValueKey(
                        'batch_edit_remove_semantic_tags_button',
                      ),
                      tooltip: 'Find tags by description',
                      onPressed: () =>
                          _openSemanticTagSearch(forRemove: true),
                      icon: const Icon(Icons.manage_search_rounded),
                    )
                  : null,
            ),
          ),
          if (_autocompleteForRemove && _suggestions.isNotEmpty) ...[
            const SizedBox(height: 8),
            _buildSuggestionChips(theme),
          ],
          const SizedBox(height: 12),
          const AppSectionHeader(title: 'Rating (optional)'),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                key: const ValueKey('batch_edit_rating_keep'),
                label: const Text('Keep current'),
                selected: _rating == null,
                onSelected: (_) => setState(() => _rating = null),
              ),
              for (final entry in const [
                ('s', 'Safe'),
                ('q', 'Questionable'),
                ('e', 'Explicit'),
              ])
                ChoiceChip(
                  key: ValueKey('batch_edit_rating_${entry.$1}'),
                  label: Text(entry.$2),
                  selected: _rating == entry.$1,
                  onSelected: (_) => setState(() => _rating = entry.$1),
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('batch_edit_sources_input'),
            controller: _sourcesController,
            minLines: 1,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Add source URL(s) (optional, one per line)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('batch_edit_parent_input'),
            controller: _parentIdController,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Set parent post ID (optional)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('batch_edit_reason_input'),
            controller: _editReasonController,
            decoration: const InputDecoration(
              labelText: 'Edit reason (optional)',
              hintText: 'Tagged comic pages / fixed rating',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          const AppSectionHeader(title: 'Pool action (optional)'),
          const SizedBox(height: 8),
          KeyedSubtree(
            key: const ValueKey('batch_edit_pool_selector'),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('None'),
                  selected: _poolAction == BatchEditPoolAction.none,
                  onSelected: (_) =>
                      setState(() => _poolAction = BatchEditPoolAction.none),
                ),
                ChoiceChip(
                  label: const Text('Existing Pool'),
                  selected: _poolAction == BatchEditPoolAction.addToExisting,
                  onSelected: (_) => setState(
                    () => _poolAction = BatchEditPoolAction.addToExisting,
                  ),
                ),
                ChoiceChip(
                  label: const Text('New Pool'),
                  selected: _poolAction == BatchEditPoolAction.createNew,
                  onSelected: (_) => setState(
                    () => _poolAction = BatchEditPoolAction.createNew,
                  ),
                ),
              ],
            ),
          ),
          if (_poolAction == BatchEditPoolAction.addToExisting) ...[
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('batch_edit_existing_pool_input'),
                    controller: _existingPoolIdController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Pool ID',
                      hintText: 'e.g. 12345',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  key: const ValueKey('batch_edit_lookup_pool_button'),
                  onPressed: _lookingUpPool ? null : _lookupPool,
                  child: Text(_lookingUpPool ? 'Checking…' : 'Lookup'),
                ),
              ],
            ),
            if (_resolvedPool != null) ...[
              const SizedBox(height: 8),
              Text(
                'Pool #${_resolvedPool!.id}: ${_resolvedPool!.displayName} '
                '(${_resolvedPool!.effectivePostCount} posts)',
                key: const ValueKey('batch_edit_resolved_pool_text'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ] else if (_poolError != null) ...[
              const SizedBox(height: 8),
              Text(
                _poolError!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.error,
                ),
              ),
            ],
          ] else if (_poolAction == BatchEditPoolAction.createNew) ...[
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('batch_edit_new_pool_name_input'),
              controller: _newPoolNameController,
              decoration: const InputDecoration(
                labelText: 'New pool name',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('Series'),
                  selected: _newPoolCategory == 'series',
                  onSelected: (_) =>
                      setState(() => _newPoolCategory = 'series'),
                ),
                ChoiceChip(
                  label: const Text('Collection'),
                  selected: _newPoolCategory == 'collection',
                  onSelected: (_) =>
                      setState(() => _newPoolCategory = 'collection'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('batch_edit_new_pool_desc_input'),
              controller: _newPoolDescriptionController,
              minLines: 2,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Pool description (optional)',
                border: OutlineInputBorder(),
              ),
            ),
          ],
          const SizedBox(height: 16),
          FilledButton.icon(
            key: const ValueKey('batch_edit_apply_button'),
            onPressed: _canApply
                ? () => Navigator.of(context).pop(_buildPlan())
                : null,
            icon: const Icon(Icons.edit_note_rounded),
            label: Text(
              'Apply to ${widget.selectedCount} post${widget.selectedCount == 1 ? '' : 's'}',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSuggestionChips(ThemeData theme) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final suggestion in _suggestions)
          ActionChip(
            label: Text(
              '${suggestion.name} (${suggestion.formattedPostCount})',
              style: theme.textTheme.labelLarge?.copyWith(
                color: tagCategoryColor(
                  suggestion.tagCategory,
                  theme.brightness,
                ),
              ),
            ),
            onPressed: () => _applySuggestion(suggestion),
          ),
      ],
    );
  }
}
