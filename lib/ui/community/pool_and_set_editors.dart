import 'dart:async';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/community/sets_and_pools_api.dart';
import '../../data/posts/post_view_cache.dart';
import '../widgets/dtext_composer_field.dart';
import '../widgets/expressive_ui.dart';

/// Outcome returned by [showSetEditorSheet].
class SetEditorResult {
  const SetEditorResult({this.set, this.deleted = false});

  final PostSetDetail? set;
  final bool deleted;
}

/// Outcome returned by [showPoolEditorSheet].
class PoolEditorResult {
  const PoolEditorResult({this.pool, this.deleted = false});

  final PoolDetailItem? pool;
  final bool deleted;
}

/// Shows a Material 3 modal bottom sheet to create or edit an e621 Post Set.
Future<SetEditorResult?> showSetEditorSheet({
  required BuildContext context,
  required E621ApiClient apiClient,
  required SiteAccount account,
  SetsAndPoolsApi? api,
  PostSetDetail? existingSet,
  bool allowDelete = true,
}) {
  return showAdaptiveModalSheet<SetEditorResult>(
    context: context,
    bottomSheetHeightFactor: null,
    builder: (sheetContext) => _SetEditorSheetBody(
      api: api ?? SetsAndPoolsApi(apiClient),
      account: account,
      existingSet: existingSet,
      allowDelete: allowDelete,
    ),
  );
}

class _SetEditorSheetBody extends StatefulWidget {
  const _SetEditorSheetBody({
    required this.api,
    required this.account,
    this.existingSet,
    required this.allowDelete,
  });

  final SetsAndPoolsApi api;
  final SiteAccount account;
  final PostSetDetail? existingSet;
  final bool allowDelete;

  @override
  State<_SetEditorSheetBody> createState() => _SetEditorSheetBodyState();
}

class _SetEditorSheetBodyState extends State<_SetEditorSheetBody> {
  late final TextEditingController _nameController;
  late final TextEditingController _shortnameController;
  late final TextEditingController _descriptionController;

  late bool _isPublic;
  late bool _transferOnDelete;
  late bool _shortnameEditedManually;
  bool _isSubmitting = false;
  String? _error;

  bool get _isEditing => widget.existingSet != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existingSet;
    _nameController = TextEditingController(text: existing?.name ?? '');
    _shortnameController = TextEditingController(
      text: existing?.shortname ?? '',
    );
    _descriptionController = TextEditingController(
      text: existing?.description ?? '',
    );
    _isPublic = existing?.isPublic ?? true;
    _transferOnDelete = existing?.transferOnDelete ?? false;
    _shortnameEditedManually = existing != null;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _shortnameController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  void _onNameChanged(String value) {
    if (!_isEditing && !_shortnameEditedManually) {
      final slug = slugifySetShortname(value);
      _shortnameController.value = TextEditingValue(
        text: slug,
        selection: TextSelection.collapsed(offset: slug.length),
      );
    }
    if (_error != null) {
      setState(() => _error = null);
    }
  }

  Future<void> _submit() async {
    if (_isSubmitting) return;
    final name = _nameController.text.trim();
    final shortname = _shortnameController.text.trim();
    final description = resolveDTextForSubmit(
      _descriptionController.text.trim(),
    ).dtext.trim();

    if (name.isEmpty) {
      setState(() => _error = 'Enter a name for this post set.');
      return;
    }
    if (shortname.isEmpty) {
      setState(() => _error = 'Enter a shortname (used in set:<shortname>).');
      return;
    }
    if (!RegExp(r'^[A-Za-z0-9_]+$').hasMatch(shortname)) {
      setState(
        () => _error =
            'Shortname may only contain letters, numbers, and underscores.',
      );
      return;
    }

    setState(() {
      _isSubmitting = true;
      _error = null;
    });

    try {
      PostSetDetail result;
      if (_isEditing) {
        final existing = widget.existingSet!;
        final updated = await widget.api.updateSet(
          account: widget.account,
          setId: existing.id,
          name: name,
          shortname: shortname,
          description: description,
          isPublic: _isPublic,
          transferOnDelete: _transferOnDelete,
        );
        result =
            updated ??
            existing.copyWith(
              name: name,
              shortname: shortname,
              description: description,
              isPublic: _isPublic,
              transferOnDelete: _transferOnDelete,
            );
      } else {
        result = await widget.api.createSet(
          account: widget.account,
          name: name,
          shortname: shortname,
          description: description,
          isPublic: _isPublic,
          transferOnDelete: _transferOnDelete,
        );
      }

      if (!mounted) return;
      Navigator.of(context).pop(SetEditorResult(set: result));
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _isSubmitting = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
        _isSubmitting = false;
      });
    }
  }

  Future<void> _confirmAndDelete() async {
    final existing = widget.existingSet;
    if (existing == null || _isSubmitting) return;

    final confirmed = await confirmExpressiveActionDialog(
      context: context,
      title: 'Delete post set?',
      message:
          'Permanently delete "${existing.name}" (set:${existing.shortname})? '
          'This cannot be undone.',
      confirmLabel: 'Delete',
      icon: Icons.delete_forever_rounded,
      isDestructive: true,
      confirmKey: const ValueKey('set_editor_confirm_delete_button'),
    );
    if (!confirmed || !mounted) return;

    setState(() {
      _isSubmitting = true;
      _error = null;
    });

    try {
      await widget.api.deleteSet(account: widget.account, setId: existing.id);
      if (!mounted) return;
      Navigator.of(context).pop(const SetEditorResult(deleted: true));
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _isSubmitting = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
        _isSubmitting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Padding(
      key: const ValueKey('set_editor_sheet'),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ExpressiveHeaderBar(
              icon: _isEditing
                  ? Icons.edit_note_rounded
                  : Icons.playlist_add_rounded,
              title: _isEditing ? 'Edit Post Set' : 'New Post Set',
              padding: const EdgeInsets.fromLTRB(0, 8, 0, 12),
            ),
            if (_error != null) ...[
              ExpressiveBannerCard(
                message: _error!,
                tone: ExpressiveBannerTone.error,
              ),
              const SizedBox(height: 12),
            ],
            TextField(
              key: const ValueKey('set_editor_name_input'),
              controller: _nameController,
              enabled: !_isSubmitting,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'Set Name',
                hintText: 'e.g. Cozy Winter Art',
              ),
              onChanged: _onNameChanged,
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('set_editor_shortname_input'),
              controller: _shortnameController,
              enabled: !_isSubmitting,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'Shortname',
                hintText: 'e.g. cozy_winter_art',
                helperText:
                    'Letters, numbers, and underscores only (used in set:<shortname>).',
              ),
              onChanged: (_) {
                _shortnameEditedManually = true;
                if (_error != null) setState(() => _error = null);
              },
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('set_editor_description_input'),
              controller: _descriptionController,
              enabled: !_isSubmitting,
              minLines: 2,
              maxLines: 5,
              decoration: const InputDecoration(
                labelText: 'Description (DText optional)',
                hintText: 'Describe what belongs in this set…',
              ),
            ),
            MarkdownDTextHelper(
              key: const ValueKey('set_editor_description_markdown_helper'),
              controller: _descriptionController,
              enabled: !_isSubmitting,
              padding: const EdgeInsets.only(top: 8),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              key: const ValueKey('set_editor_public_switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Public set'),
              subtitle: const Text(
                'Others can browse and search this set when enabled.',
              ),
              value: _isPublic,
              onChanged: _isSubmitting
                  ? null
                  : (value) => setState(() => _isPublic = value),
            ),
            SwitchListTile(
              key: const ValueKey('set_editor_transfer_switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Transfer on post deletion'),
              subtitle: const Text(
                'Automatically swap deleted posts with their parent post.',
              ),
              value: _transferOnDelete,
              onChanged: _isSubmitting
                  ? null
                  : (value) => setState(() => _transferOnDelete = value),
            ),
            const SizedBox(height: 16),
            OverflowBar(
              alignment: MainAxisAlignment.end,
              spacing: 12,
              overflowSpacing: 8,
              children: [
                if (_isEditing && widget.allowDelete)
                  OutlinedButton.icon(
                    key: const ValueKey('set_editor_delete_button'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colors.error,
                      side: BorderSide(color: colors.error.withAlpha(140)),
                    ),
                    onPressed: _isSubmitting ? null : _confirmAndDelete,
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                    label: const Text('Delete'),
                  ),
                FilledButton.icon(
                  key: const ValueKey('set_editor_save_button'),
                  onPressed: _isSubmitting ? null : _submit,
                  icon: _isSubmitting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          _isEditing ? Icons.check_rounded : Icons.add_rounded,
                        ),
                  label: Text(_isEditing ? 'Save Changes' : 'Create Set'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// Pool Editor Sheet
// =============================================================================

/// Shows a Material 3 modal bottom sheet to create or edit a Pool, including
/// visual drag-and-drop post page reordering and Staff-only deletion.
Future<PoolEditorResult?> showPoolEditorSheet({
  required BuildContext context,
  required E621ApiClient apiClient,
  required SiteAccount account,
  SetsAndPoolsApi? api,
  PoolDetailItem? existingPool,
  bool isStaff = false,
  List<int> initialPostIds = const [],
}) {
  return showAdaptiveModalSheet<PoolEditorResult>(
    context: context,
    bottomSheetHeightFactor: null,
    builder: (sheetContext) => _PoolEditorSheetBody(
      api: api ?? SetsAndPoolsApi(apiClient),
      account: account,
      existingPool: existingPool,
      isStaff: isStaff,
      initialPostIds: initialPostIds,
    ),
  );
}

class _PoolEditorSheetBody extends StatefulWidget {
  const _PoolEditorSheetBody({
    required this.api,
    required this.account,
    this.existingPool,
    required this.isStaff,
    required this.initialPostIds,
  });

  final SetsAndPoolsApi api;
  final SiteAccount account;
  final PoolDetailItem? existingPool;
  final bool isStaff;
  final List<int> initialPostIds;

  @override
  State<_PoolEditorSheetBody> createState() => _PoolEditorSheetBodyState();
}

class _PoolEditorSheetBodyState extends State<_PoolEditorSheetBody> {
  late final TextEditingController _nameController;
  late final TextEditingController _descriptionController;
  final TextEditingController _addPostIdController = TextEditingController();

  late String _category;
  late bool _isActive;
  late List<int> _postIds;
  bool _isSubmitting = false;
  String? _error;

  bool get _isEditing => widget.existingPool != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existingPool;
    _nameController = TextEditingController(
      text: existing?.displayName ?? '',
    );
    _descriptionController = TextEditingController(
      text: existing?.description ?? '',
    );
    _category = (existing?.category == 'collection') ? 'collection' : 'series';
    _isActive = existing?.isActive ?? true;
    _postIds = List<int>.from(
      existing != null ? existing.postIds : widget.initialPostIds,
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    _descriptionController.dispose();
    _addPostIdController.dispose();
    super.dispose();
  }

  void _addPostIdFromField() {
    final raw = _addPostIdController.text.trim();
    if (raw.isEmpty) return;
    final tokens = raw.split(RegExp(r'[\s,]+'));
    var addedAny = false;
    for (final token in tokens) {
      final cleaned = token.replaceFirst('#', '').trim();
      final parsed = int.tryParse(cleaned);
      if (parsed != null && parsed > 0 && !_postIds.contains(parsed)) {
        _postIds.add(parsed);
        addedAny = true;
      }
    }
    if (addedAny) {
      _addPostIdController.clear();
      setState(() => _error = null);
    } else {
      setState(() => _error = 'Enter a valid post ID not already in this pool.');
    }
  }

  void _reorderPosts(int oldIndex, int newIndex) {
    setState(() {
      final moved = _postIds.removeAt(oldIndex);
      _postIds.insert(newIndex, moved);
    });
  }

  void _movePostBy(int index, int delta) {
    final target = index + delta;
    if (target < 0 || target >= _postIds.length) return;
    setState(() {
      final moved = _postIds.removeAt(index);
      _postIds.insert(target, moved);
    });
  }

  Future<void> _submit() async {
    if (_isSubmitting) return;
    final name = _nameController.text.trim();
    final description = resolveDTextForSubmit(
      _descriptionController.text.trim(),
    ).dtext.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Enter a name for this pool.');
      return;
    }

    setState(() {
      _isSubmitting = true;
      _error = null;
    });

    try {
      PoolDetailItem result;
      if (_isEditing) {
        final existing = widget.existingPool!;
        await widget.api.updatePool(
          account: widget.account,
          poolId: existing.id,
          name: name,
          description: description,
          category: _category,
          isActive: _isActive,
          postIds: _postIds,
        );
        result = existing.copyWith(
          name: name,
          description: description,
          category: _category,
          isActive: _isActive,
          postIds: List<int>.unmodifiable(_postIds),
          postCount: _postIds.length,
        );
      } else {
        result = await widget.api.createPool(
          account: widget.account,
          name: name,
          description: description,
          category: _category,
          isActive: _isActive,
          postIds: _postIds,
        );
      }

      if (!mounted) return;
      Navigator.of(context).pop(PoolEditorResult(pool: result));
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _isSubmitting = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
        _isSubmitting = false;
      });
    }
  }

  Future<void> _confirmAndDelete() async {
    final existing = widget.existingPool;
    if (existing == null || !widget.isStaff || _isSubmitting) return;

    final confirmed = await confirmExpressiveActionDialog(
      context: context,
      title: 'Delete pool?',
      message:
          'Permanently delete pool #${existing.id} ("${existing.displayName}")? '
          'This staff action cannot be undone.',
      confirmLabel: 'Delete Pool',
      icon: Icons.delete_forever_rounded,
      isDestructive: true,
      confirmKey: const ValueKey('pool_editor_confirm_delete_button'),
    );
    if (!confirmed || !mounted) return;

    setState(() {
      _isSubmitting = true;
      _error = null;
    });

    try {
      await widget.api.deletePool(account: widget.account, poolId: existing.id);
      if (!mounted) return;
      Navigator.of(context).pop(const PoolEditorResult(deleted: true));
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _isSubmitting = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
        _isSubmitting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Padding(
      key: const ValueKey('pool_editor_sheet'),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ExpressiveHeaderBar(
              icon: _isEditing
                  ? Icons.edit_rounded
                  : Icons.library_add_rounded,
              title: _isEditing ? 'Edit Pool' : 'Create Pool',
              padding: const EdgeInsets.fromLTRB(0, 8, 0, 12),
            ),
            if (_error != null) ...[
              ExpressiveBannerCard(
                message: _error!,
                tone: ExpressiveBannerTone.error,
              ),
              const SizedBox(height: 12),
            ],
            TextField(
              key: const ValueKey('pool_editor_name_input'),
              controller: _nameController,
              enabled: !_isSubmitting,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'Pool Name',
                hintText: 'e.g. Fox Adventure Chapter 1',
              ),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minWidth: constraints.maxWidth),
                  child: SegmentedButton<String>(
                    key: const ValueKey('pool_editor_category_selector'),
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment<String>(
                        value: 'series',
                        icon: Icon(Icons.auto_stories_rounded, size: 18),
                        label: Text(
                          'Series',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      ButtonSegment<String>(
                        value: 'collection',
                        icon: Icon(Icons.collections_rounded, size: 18),
                        label: Text(
                          'Collection',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                    selected: {_category},
                    onSelectionChanged: _isSubmitting
                        ? null
                        : (selection) {
                            if (selection.isNotEmpty) {
                              setState(() => _category = selection.first);
                            }
                          },
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('pool_editor_description_input'),
              controller: _descriptionController,
              enabled: !_isSubmitting,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: 'Description (DText supported)',
                hintText: 'Summary, credits, or links to other chapters…',
              ),
            ),
            MarkdownDTextHelper(
              key: const ValueKey('pool_editor_description_markdown_helper'),
              controller: _descriptionController,
              enabled: !_isSubmitting,
              padding: const EdgeInsets.only(top: 8),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              key: const ValueKey('pool_editor_active_switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Active pool'),
              subtitle: const Text(
                'Turn off when a comic or collection is finished.',
              ),
              value: _isActive,
              onChanged: _isSubmitting
                  ? null
                  : (value) => setState(() => _isActive = value),
            ),
            const SizedBox(height: 8),
            AppSectionHeader(
              title: 'Pages (${_postIds.length})',
              subtitle: 'Drag to reorder',
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('pool_editor_add_post_input'),
                    controller: _addPostIdController,
                    enabled: !_isSubmitting,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      hintText: 'Add post ID(s), e.g. 12345',
                    ),
                    onSubmitted: (_) => _addPostIdFromField(),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonalIcon(
                  key: const ValueKey('pool_editor_add_post_button'),
                  onPressed: _isSubmitting ? null : _addPostIdFromField,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Add'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (_postIds.isEmpty)
              const ExpressiveBannerCard(
                message: 'No posts in this pool yet. Add post IDs above.',
                tone: ExpressiveBannerTone.info,
              )
            else
              Material(
                color: colors.surfaceContainerLow,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: amoledHairlineBorderSide(context),
                ),
                clipBehavior: Clip.antiAlias,
                child: ReorderableListView.builder(
                  key: const ValueKey('pool_editor_reorder_list'),
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  buildDefaultDragHandles: false,
                  itemCount: _postIds.length,
                  onReorderItem: _reorderPosts,
                  itemBuilder: (context, index) {
                    final postId = _postIds[index];
                    return Material(
                      key: ValueKey('pool_editor_post_$postId'),
                      color: Colors.transparent,
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final scaledBody = MediaQuery.textScalerOf(
                            context,
                          ).scale(16);
                          final stackActions =
                              constraints.maxWidth < 340 || scaledBody >= 24;
                          final moveUpButton = SizedBox(
                            width: 44,
                            height: 44,
                            child: IconButton(
                              key: ValueKey('pool_editor_move_up_$postId'),
                              tooltip: 'Move up',
                              padding: EdgeInsets.zero,
                              onPressed: _isSubmitting || index == 0
                                  ? null
                                  : () => _movePostBy(index, -1),
                              icon: const Icon(
                                Icons.arrow_upward_rounded,
                                size: 18,
                              ),
                            ),
                          );
                          final moveDownButton = SizedBox(
                            width: 44,
                            height: 44,
                            child: IconButton(
                              key: ValueKey('pool_editor_move_down_$postId'),
                              tooltip: 'Move down',
                              padding: EdgeInsets.zero,
                              onPressed:
                                  _isSubmitting || index == _postIds.length - 1
                                  ? null
                                  : () => _movePostBy(index, 1),
                              icon: const Icon(
                                Icons.arrow_downward_rounded,
                                size: 18,
                              ),
                            ),
                          );
                          final removeButton = SizedBox(
                            width: 44,
                            height: 44,
                            child: IconButton(
                              key: ValueKey('pool_editor_remove_$postId'),
                              tooltip: 'Remove from pool',
                              padding: EdgeInsets.zero,
                              onPressed: _isSubmitting
                                  ? null
                                  : () => setState(
                                      () => _postIds.removeAt(index),
                                    ),
                              icon: Icon(
                                Icons.close_rounded,
                                size: 18,
                                color: colors.error,
                              ),
                            ),
                          );
                          return Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Row(
                                  children: [
                                    ReorderableDragStartListener(
                                      index: index,
                                      child: SizedBox(
                                        width: 44,
                                        height: 44,
                                        child: Icon(
                                          Icons.drag_handle_rounded,
                                          color: colors.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            'Post #$postId',
                                            style: theme.textTheme.bodyLarge
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w600,
                                                ),
                                          ),
                                          Text(
                                            'Page ${index + 1}',
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(
                                                  color:
                                                      colors.onSurfaceVariant,
                                                ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (!stackActions) ...[
                                      moveUpButton,
                                      moveDownButton,
                                      removeButton,
                                    ],
                                  ],
                                ),
                                if (stackActions)
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      moveUpButton,
                                      moveDownButton,
                                      removeButton,
                                    ],
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
                    );
                  },
                ),
              ),
            const SizedBox(height: 16),
            OverflowBar(
              alignment: MainAxisAlignment.end,
              spacing: 12,
              overflowSpacing: 8,
              children: [
                if (_isEditing && widget.isStaff)
                  OutlinedButton.icon(
                    key: const ValueKey('pool_editor_delete_button'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colors.error,
                      side: BorderSide(color: colors.error.withAlpha(140)),
                    ),
                    onPressed: _isSubmitting ? null : _confirmAndDelete,
                    icon: const Icon(Icons.delete_forever_rounded, size: 18),
                    label: const Text('Delete'),
                  ),
                FilledButton.icon(
                  key: const ValueKey('pool_editor_save_button'),
                  onPressed: _isSubmitting ? null : _submit,
                  icon: _isSubmitting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          _isEditing ? Icons.check_rounded : Icons.add_rounded,
                        ),
                  label: Text(_isEditing ? 'Save Pool' : 'Create Pool'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// Pool Versions Sheet
// =============================================================================

/// Shows a chronological revision timeline for a pool with `+added`/`-removed`
/// post counts, name/description change badges, and 1-tap Revert.
///
/// Returns `true` if a revert succeeded so callers can refresh pool state.
Future<bool?> showPoolVersionsSheet({
  required BuildContext context,
  required E621ApiClient apiClient,
  required SiteAccount account,
  required int poolId,
  String? poolName,
  SetsAndPoolsApi? api,
  int pageSize = 30,
}) {
  return showAdaptiveModalSheet<bool>(
    context: context,
    bottomSheetHeightFactor: 0.85,
    builder: (sheetContext) => _PoolVersionsSheetBody(
      api: api ?? SetsAndPoolsApi(apiClient),
      account: account,
      poolId: poolId,
      poolName: poolName,
      pageSize: pageSize,
    ),
  );
}

class _PoolVersionsSheetBody extends StatefulWidget {
  const _PoolVersionsSheetBody({
    required this.api,
    required this.account,
    required this.poolId,
    this.poolName,
    required this.pageSize,
  });

  final SetsAndPoolsApi api;
  final SiteAccount account;
  final int poolId;
  final String? poolName;
  final int pageSize;

  @override
  State<_PoolVersionsSheetBody> createState() => _PoolVersionsSheetBodyState();
}

class _PoolVersionsSheetBodyState extends State<_PoolVersionsSheetBody> {
  CancelToken? _cancelToken;
  final List<PoolVersionItem> _versions = [];
  bool _isLoading = true;
  bool _isLoadingMore = false;
  bool _hasMore = false;
  int _page = 1;
  int? _revertingVersionId;
  bool _didRevert = false;
  String? _error;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    _loadPage(1, reset: true);
  }

  @override
  void dispose() {
    _cancelToken?.cancel('Disposed');
    super.dispose();
  }

  Future<void> _loadPage(int page, {required bool reset}) async {
    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      if (reset) {
        _isLoading = true;
      } else {
        _isLoadingMore = true;
      }
      _error = null;
    });

    try {
      final fetched = await widget.api.fetchPoolVersions(
        account: widget.account,
        poolId: widget.poolId,
        page: page,
        limit: widget.pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        if (reset) _versions.clear();
        final existingIds = _versions.map((v) => v.id).toSet();
        for (final item in fetched) {
          if (existingIds.add(item.id)) {
            _versions.add(item);
          }
        }
        _page = page;
        _hasMore = fetched.length >= widget.pageSize;
        _isLoading = false;
        _isLoadingMore = false;
      });
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = error.message;
        _isLoading = false;
        _isLoadingMore = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = '$error';
        _isLoading = false;
        _isLoadingMore = false;
      });
    }
  }

  Future<void> _revertTo(PoolVersionItem version) async {
    if (_revertingVersionId != null) return;
    setState(() {
      _revertingVersionId = version.id;
      _error = null;
      _statusMessage = null;
    });

    try {
      await widget.api.revertPool(
        account: widget.account,
        poolId: widget.poolId,
        versionId: version.id,
      );
      if (!mounted) return;
      setState(() {
        _revertingVersionId = null;
        _didRevert = true;
        _statusMessage = 'Reverted pool to version v${version.version}.';
      });
      await _loadPage(1, reset: true);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _revertingVersionId = null;
        _error = error.message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _revertingVersionId = null;
        _error = '$error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<bool>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          Navigator.of(context).pop(_didRevert);
        }
      },
      child: Padding(
        key: const ValueKey('pool_versions_sheet'),
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ExpressiveHeaderBar(
              icon: Icons.history_rounded,
              title: 'Pool History',
              subtitle:
                  widget.poolName != null && widget.poolName!.isNotEmpty
                  ? '${widget.poolName!.replaceAll('_', ' ')} · Pool #${widget.poolId}'
                  : 'Pool #${widget.poolId}',
              padding: const EdgeInsets.fromLTRB(0, 8, 0, 12),
              trailing: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(_didRevert),
                  child: const Text('Done'),
                ),
              ],
            ),
            if (_statusMessage != null) ...[
              ExpressiveBannerCard(
                message: _statusMessage!,
                tone: ExpressiveBannerTone.success,
              ),
              const SizedBox(height: 8),
            ],
            if (_error != null && _versions.isNotEmpty) ...[
              ExpressiveBannerCard(
                message: _error!,
                tone: ExpressiveBannerTone.error,
              ),
              const SizedBox(height: 8),
            ],
            Flexible(
              child: _isLoading && _versions.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 32),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  : _error != null && _versions.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: Center(
                        child: ExpressiveErrorCard(
                          message: _error!,
                          onRetry: () => _loadPage(1, reset: true),
                        ),
                      ),
                    )
                  : _versions.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 32),
                      child: Center(
                        child: ExpressiveEmptyState(
                          icon: Icons.history_rounded,
                          title: 'No version history available.',
                        ),
                      ),
                    )
                  : ListView.separated(
                      shrinkWrap: true,
                      itemCount: _versions.length + (_hasMore ? 1 : 0),
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        if (index == _versions.length) {
                          return Center(
                            child: FilledButton.tonal(
                              key: const ValueKey(
                                'pool_versions_load_more_button',
                              ),
                              onPressed: _isLoadingMore
                                  ? null
                                  : () => _loadPage(_page + 1, reset: false),
                              child: _isLoadingMore
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Text('Load more'),
                            ),
                          );
                        }
                        final item = _versions[index];
                        final isReverting = _revertingVersionId == item.id;
                        return _PoolVersionCard(
                          item: item,
                          canRevert: !widget.account.isAnonymous,
                          isReverting: isReverting,
                          revertDisabled: _revertingVersionId != null,
                          onRevert: () => _revertTo(item),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PoolVersionCard extends StatelessWidget {
  const _PoolVersionCard({
    required this.item,
    required this.canRevert,
    required this.isReverting,
    required this.revertDisabled,
    required this.onRevert,
  });

  final PoolVersionItem item;
  final bool canRevert;
  final bool isReverting;
  final bool revertDisabled;
  final VoidCallback onRevert;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final updaterLabel = item.updaterName ?? 'User #${item.updaterId}';

    return Card(
      key: ValueKey('pool_version_${item.id}'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: double.infinity,
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  AppStatusPill(
                    label: 'v${item.version}',
                    tone: AppStatusTone.primary,
                    useMediumLabel: true,
                  ),
                  Text(
                    updaterLabel,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (item.updatedAt != null)
                    Text(
                      _formatShortDate(item.updatedAt!),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (item.addedPostIds.isNotEmpty)
                  AppTagDiffChip(
                    label: '+${item.addedPostIds.length} added',
                    tone: AppTagDiffTone.added,
                  ),
                if (item.removedPostIds.isNotEmpty)
                  AppTagDiffChip(
                    label: '-${item.removedPostIds.length} removed',
                    tone: AppTagDiffTone.removed,
                  ),
                if (item.nameChanged)
                  const AppTagDiffChip(
                    label: 'Name changed',
                    tone: AppTagDiffTone.warning,
                  ),
                if (item.descriptionChanged)
                  const AppTagDiffChip(
                    label: 'Description changed',
                    tone: AppTagDiffTone.accent,
                  ),
                AppTagDiffChip(
                  label: '${item.postIds.length} total',
                  tone: AppTagDiffTone.neutral,
                ),
              ],
            ),
            if (item.nameChanged) ...[
              const SizedBox(height: 8),
              Text(
                item.displayName,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            if (item.addedPostIds.isNotEmpty ||
                item.removedPostIds.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                _formatPostDiffPreview(item.addedPostIds, item.removedPostIds),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            if (canRevert) ...[
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.tonalIcon(
                  key: ValueKey('pool_version_revert_${item.id}'),
                  onPressed: revertDisabled ? null : onRevert,
                  icon: isReverting
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.restore_rounded, size: 18),
                  label: Text(isReverting ? 'Reverting…' : 'Revert'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _formatPostDiffPreview(List<int> added, List<int> removed) {
    final segments = <String>[];
    if (added.isNotEmpty) {
      final preview = added.take(5).map((id) => '#$id').join(', ');
      final suffix = added.length > 5 ? '…' : '';
      segments.add('Added: $preview$suffix');
    }
    if (removed.isNotEmpty) {
      final preview = removed.take(5).map((id) => '#$id').join(', ');
      final suffix = removed.length > 5 ? '…' : '';
      segments.add('Removed: $preview$suffix');
    }
    return segments.join('  ·  ');
  }
}

// =============================================================================
// Add to Pool Sheet
// =============================================================================

/// Quick Material 3 sheet for adding [postId] to a pool using recent pools
/// chips (`GET /pool_element/recent.json`), live pool search, or direct pool ID.
Future<PoolDetailItem?> showAddToPoolSheet({
  required BuildContext context,
  required E621ApiClient apiClient,
  required SiteAccount account,
  required int postId,
  SetsAndPoolsApi? api,
  Set<int> existingPoolIds = const {},
}) {
  return showAdaptiveModalSheet<PoolDetailItem>(
    context: context,
    bottomSheetHeightFactor: null,
    builder: (sheetContext) => _AddToPoolSheetBody(
      apiClient: apiClient,
      api: api ?? SetsAndPoolsApi(apiClient),
      account: account,
      postId: postId,
      existingPoolIds: existingPoolIds,
    ),
  );
}

class _AddToPoolSheetBody extends StatefulWidget {
  const _AddToPoolSheetBody({
    required this.apiClient,
    required this.api,
    required this.account,
    required this.postId,
    required this.existingPoolIds,
  });

  final E621ApiClient apiClient;
  final SetsAndPoolsApi api;
  final SiteAccount account;
  final int postId;
  final Set<int> existingPoolIds;

  @override
  State<_AddToPoolSheetBody> createState() => _AddToPoolSheetBodyState();
}

class _AddToPoolSheetBodyState extends State<_AddToPoolSheetBody> {
  final _searchController = TextEditingController();
  final _directIdController = TextEditingController();
  CancelToken? _recentToken;
  CancelToken? _searchToken;

  List<RecentPoolOption> _recentPools = const [];
  List<PoolDetailItem> _searchResults = const [];
  bool _isLoadingRecent = true;
  bool _isSearching = false;
  bool _isAdding = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadRecentPools();
  }

  @override
  void dispose() {
    _recentToken?.cancel('Disposed');
    _searchToken?.cancel('Disposed');
    _searchController.dispose();
    _directIdController.dispose();
    super.dispose();
  }

  Future<void> _loadRecentPools() async {
    if (widget.account.isAnonymous) {
      setState(() => _isLoadingRecent = false);
      return;
    }
    _recentToken?.cancel('Reload');
    final token = CancelToken();
    _recentToken = token;

    try {
      final recent = await widget.api.fetchRecentPools(
        account: widget.account,
        postId: widget.postId,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _recentPools = recent;
        _isLoadingRecent = false;
      });
    } catch (_) {
      if (!mounted || token.isCancelled) return;
      setState(() => _isLoadingRecent = false);
    }
  }

  Future<void> _searchPools() async {
    final query = _searchController.text.trim();
    if (query.isEmpty) {
      setState(() {
        _searchResults = const [];
        _isSearching = false;
      });
      return;
    }
    _searchToken?.cancel('New search');
    final token = CancelToken();
    _searchToken = token;

    setState(() {
      _isSearching = true;
      _error = null;
    });

    try {
      final results = await widget.api.searchPools(
        account: widget.account,
        nameMatches: query,
        limit: 15,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _searchResults = results;
        _isSearching = false;
      });
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = error.message;
        _isSearching = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = '$error';
        _isSearching = false;
      });
    }
  }

  Future<void> _addToPool({int? poolId, String? poolName}) async {
    if (_isAdding) return;
    setState(() {
      _isAdding = true;
      _error = null;
    });

    try {
      final updated = await widget.api.addPostToPool(
        account: widget.account,
        postId: widget.postId,
        poolId: poolId,
        poolName: poolName,
      );
      if (!mounted) return;
      Navigator.of(context).pop(
        updated ??
            PoolDetailItem(
              id: poolId ?? 0,
              name: poolName ?? 'Pool #${poolId ?? 0}',
              postIds: [widget.postId],
              postCount: 1,
            ),
      );
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _isAdding = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
        _isAdding = false;
      });
    }
  }

  Future<void> _addByDirectId() async {
    final raw = _directIdController.text.trim().replaceFirst('#', '');
    final parsedId = int.tryParse(raw);
    if (parsedId == null || parsedId <= 0) {
      setState(() => _error = 'Enter a valid numeric pool ID.');
      return;
    }
    await _addToPool(poolId: parsedId);
  }

  Future<void> _createNewPoolWithPost() async {
    final result = await showPoolEditorSheet(
      context: context,
      apiClient: widget.apiClient,
      api: widget.api,
      account: widget.account,
      initialPostIds: [widget.postId],
    );
    if (!mounted) return;
    if (result?.pool != null) {
      Navigator.of(context).pop(result!.pool);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Padding(
      key: const ValueKey('add_to_pool_sheet'),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ExpressiveHeaderBar(
              icon: Icons.library_add_rounded,
              title: 'Add to Pool',
              subtitle: 'Post #${widget.postId}',
              padding: const EdgeInsets.fromLTRB(0, 8, 0, 12),
            ),
            if (widget.account.isAnonymous)
              const ExpressiveBannerCard(
                message: 'Sign in to add posts to pools.',
                tone: ExpressiveBannerTone.error,
              )
            else ...[
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonalIcon(
                  key: const ValueKey('add_to_pool_new_pool_button'),
                  onPressed: _isAdding ? null : _createNewPoolWithPost,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('New Pool'),
                ),
              ),
              const SizedBox(height: 12),
              if (_error != null) ...[
                ExpressiveBannerCard(
                  message: _error!,
                  tone: ExpressiveBannerTone.error,
                ),
                const SizedBox(height: 12),
              ],
              if (_isLoadingRecent)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: LinearProgressIndicator(),
                )
              else if (_recentPools.isNotEmpty) ...[
                const AppSectionHeader(title: 'Recent pools'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final recent in _recentPools)
                      ActionChip(
                        key: ValueKey('recent_pool_chip_${recent.id}'),
                        avatar: const Icon(Icons.history_rounded, size: 16),
                        label: Text(
                          recent.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onPressed: _isAdding
                            ? null
                            : () => _addToPool(
                                poolId: recent.id,
                                poolName: recent.name,
                              ),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
              ],
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('add_to_pool_search_input'),
                      controller: _searchController,
                      enabled: !_isAdding,
                      textInputAction: TextInputAction.search,
                      decoration: const InputDecoration(
                        labelText: 'Search pools by name',
                        prefixIcon: Icon(Icons.search_rounded),
                      ),
                      onSubmitted: (_) => _searchPools(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonal(
                    key: const ValueKey('add_to_pool_search_button'),
                    onPressed: _isAdding || _isSearching ? null : _searchPools,
                    child: _isSearching
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Search'),
                  ),
                ],
              ),
              if (_searchResults.isNotEmpty) ...[
                const SizedBox(height: 12),
                Material(
                  color: colors.surfaceContainerLow,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: amoledHairlineBorderSide(context),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final pool in _searchResults)
                        ListTile(
                          key: ValueKey('add_to_pool_result_${pool.id}'),
                          leading: Icon(
                            pool.category == 'collection'
                                ? Icons.collections_rounded
                                : Icons.auto_stories_rounded,
                            color: colors.primary,
                          ),
                          title: Text(pool.displayName),
                          subtitle: Text(
                            'Pool #${pool.id} · ${pool.totalPages} posts · ${pool.category}',
                          ),
                          trailing: widget.existingPoolIds.contains(pool.id)
                              ? const Icon(Icons.check_circle_rounded)
                              : const Icon(Icons.add_circle_outline_rounded),
                          onTap: _isAdding
                              ? null
                              : () => _addToPool(
                                  poolId: pool.id,
                                  poolName: pool.name,
                                ),
                        ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('add_to_pool_id_input'),
                      controller: _directIdController,
                      enabled: !_isAdding,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Or enter Pool ID directly',
                        hintText: 'e.g. 500',
                      ),
                      onSubmitted: (_) => _addByDirectId(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const ValueKey('add_to_pool_id_submit'),
                    onPressed: _isAdding ? null : _addByDirectId,
                    child: _isAdding
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Add'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// In-Viewer Post Pools Banner
// =============================================================================

/// Material 3 Expressive banner for `PostDetailsPanel` showing each pool a post
/// belongs to (`Pool: <Name> · Page <k> / <total>`) with `[ ‹ Prev ]`,
/// `[ Open Pool ]`, `[ Next › ]`, and `[ Remove ]` controls.
class PostPoolsBanner extends StatefulWidget {
  const PostPoolsBanner({
    super.key,
    required this.postId,
    this.pools,
    this.poolIds = const [],
    this.api,
    this.apiClient,
    this.account,
    this.autoLoad = true,
    this.onNavigateToPostId,
    this.onOpenPool,
    this.onRemoveFromPool,
    this.canRemove = false,
    this.confirmBeforeRemove = true,
    this.onNeverAskRemoveAgain,
  });

  /// ID of the currently viewed post.
  final int postId;

  /// Preloaded pools to render directly (skips network fetching when provided).
  final List<PoolDetailItem>? pools;

  /// Pool IDs from `PostDetail.poolIds` to load automatically when [pools] is
  /// omitted.
  final List<int> poolIds;

  final SetsAndPoolsApi? api;
  final E621ApiClient? apiClient;
  final SiteAccount? account;
  final bool autoLoad;

  /// Invoked with the previous or next post ID when the user taps Prev / Next.
  final void Function(int targetPostId)? onNavigateToPostId;

  /// Invoked when the user taps `[ Open Pool ]`.
  final void Function(PoolDetailItem pool)? onOpenPool;

  /// Invoked when the user taps `[ Remove ]`. If omitted while [canRemove] is
  /// `true` and an authenticated [account] + API are provided, the widget calls
  /// `removePostFromPool` directly.
  final FutureOr<void> Function(PoolDetailItem pool)? onRemoveFromPool;

  /// Whether to show the `[ Remove ]` button on each pool card.
  final bool canRemove;

  /// Whether tapping `[ Remove ]` asks for confirmation before removing the
  /// post from the pool.
  final bool confirmBeforeRemove;

  /// Invoked when the user checks "Never show again" in the remove-from-pool
  /// confirmation dialog and confirms removal.
  final VoidCallback? onNeverAskRemoveAgain;

  @override
  State<PostPoolsBanner> createState() => _PostPoolsBannerState();
}

class _PostPoolsBannerState extends State<PostPoolsBanner> {
  CancelToken? _cancelToken;
  List<PoolDetailItem> _loadedPools = const [];
  bool _hasLoaded = false;
  bool _isLoading = false;
  final Set<int> _removedPoolIds = {};
  final Set<int> _removingPoolIds = {};

  SetsAndPoolsApi? get _effectiveApi =>
      widget.api ??
      (widget.apiClient != null ? SetsAndPoolsApi(widget.apiClient!) : null);

  @override
  void initState() {
    super.initState();
    if (widget.pools == null && widget.poolIds.isNotEmpty) {
      if (!_hydrateFromCache() && widget.autoLoad) {
        _loadPools();
      }
    }
  }

  @override
  void didUpdateWidget(covariant PostPoolsBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    final poolsChanged =
        widget.pools == null &&
        (!_sameIntList(oldWidget.poolIds, widget.poolIds) ||
            oldWidget.postId != widget.postId ||
            oldWidget.account?.id != widget.account?.id);
    if (poolsChanged) {
      _removedPoolIds.clear();
      _hasLoaded = false;
      _isLoading = false;
      _loadedPools = const [];
      if (!_hydrateFromCache()) {
        if (widget.autoLoad && widget.poolIds.isNotEmpty) {
          _loadPools();
        } else {
          _cancelToken?.cancel('Inactive');
        }
      }
      return;
    }
    if (oldWidget.postId != widget.postId) {
      _removedPoolIds.clear();
    }
    if (widget.pools == null && widget.poolIds.isNotEmpty) {
      if (!oldWidget.autoLoad && widget.autoLoad) {
        if (!_hasLoaded && !_isLoading && !_hydrateFromCache()) {
          _loadPools();
        }
      } else if (oldWidget.autoLoad && !widget.autoLoad && _isLoading) {
        _cancelToken?.cancel('Inactive');
        _isLoading = false;
      }
    }
  }

  bool _hydrateFromCache() {
    if (widget.api != null) return false;
    final account = widget.account;
    if (account == null || widget.poolIds.isEmpty) return false;
    final cached = PostViewCache.instance.getAllPools(account, widget.poolIds);
    if (cached == null) return false;
    _cancelToken?.cancel('CacheHit');
    _loadedPools = cached;
    _hasLoaded = true;
    _isLoading = false;
    return true;
  }

  @override
  void dispose() {
    _cancelToken?.cancel('Disposed');
    super.dispose();
  }

  bool _sameIntList(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  Future<void> _loadPools() async {
    final api = _effectiveApi;
    final account = widget.account;
    if (api == null || account == null || widget.poolIds.isEmpty) {
      _isLoading = false;
      _hasLoaded = true;
      setState(() {
        _loadedPools = const [];
      });
      return;
    }

    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;
    _isLoading = true;

    final useCache = widget.api == null;
    final byId = <int, PoolDetailItem>{};
    final missingIds = <int>[];
    for (final poolId in widget.poolIds) {
      final cached = useCache
          ? PostViewCache.instance.getPool(account, poolId)
          : null;
      if (cached != null) {
        byId[poolId] = cached;
      } else {
        missingIds.add(poolId);
      }
    }

    if (missingIds.isNotEmpty) {
      if (useCache && missingIds.length > 1) {
        try {
          final batch = await api.fetchPoolsByIds(
            account: account,
            poolIds: missingIds,
            cancelToken: token,
          );
          for (final pool in batch) {
            byId[pool.id] = pool;
            PostViewCache.instance.putPool(account, pool);
          }
        } catch (_) {
          // Ignore batch failure and keep any cached pools.
        }
      } else {
        for (final poolId in missingIds) {
          if (token.isCancelled) return;
          try {
            final pool = await api.fetchPoolById(
              account: account,
              poolId: poolId,
              cancelToken: token,
            );
            byId[poolId] = pool;
            if (useCache) {
              PostViewCache.instance.putPool(account, pool);
            }
          } catch (_) {
            // Ignore individual pool fetch failures so remaining pools still show.
          }
        }
      }
    }

    final fetched = <PoolDetailItem>[
      for (final poolId in widget.poolIds)
        if (byId[poolId] != null) byId[poolId]!,
    ];
    if (!mounted || token.isCancelled) {
      if (identical(_cancelToken, token)) {
        _isLoading = false;
      }
      return;
    }
    _isLoading = false;
    _hasLoaded = true;
    setState(() {
      _loadedPools = fetched;
    });
  }

  bool _skipRemoveConfirmLocally = false;

  Future<bool> _confirmRemoval(PoolDetailItem pool) async {
    if (!widget.confirmBeforeRemove || _skipRemoveConfirmLocally) {
      return true;
    }
    var neverShowAgain = false;
    final colors = Theme.of(context).colorScheme;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (ctx, setDialogState) => ExpressiveDialog(
          key: const ValueKey('confirm_remove_pool_dialog'),
          icon: Icons.playlist_remove_rounded,
          isDestructive: true,
          title: 'Remove from pool?',
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Remove post #${widget.postId} from "${pool.displayName}"?',
              ),
              const SizedBox(height: 12),
              CheckboxListTile(
                key: const ValueKey('remove_pool_never_show_again_checkbox'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('Never show again'),
                value: neverShowAgain,
                onChanged: (value) {
                  setDialogState(() => neverShowAgain = value ?? false);
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const ValueKey('confirm_remove_pool_button'),
              style: FilledButton.styleFrom(
                backgroundColor: colors.error,
                foregroundColor: colors.onError,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Remove'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return false;
    if (neverShowAgain) {
      _skipRemoveConfirmLocally = true;
      widget.onNeverAskRemoveAgain?.call();
    }
    return true;
  }

  Future<void> _handleRemove(PoolDetailItem pool) async {
    if (_removingPoolIds.contains(pool.id)) return;
    final confirmed = await _confirmRemoval(pool);
    if (!confirmed || !mounted) return;

    if (widget.onRemoveFromPool != null) {
      await widget.onRemoveFromPool!(pool);
      return;
    }

    final api = _effectiveApi;
    final account = widget.account;
    if (api == null || account == null || account.isAnonymous) return;

    setState(() => _removingPoolIds.add(pool.id));
    try {
      await api.removePostFromPool(
        account: account,
        postId: widget.postId,
        poolId: pool.id,
      );
      PostViewCache.instance.invalidatePool(account, pool.id);
      if (!mounted) return;
      setState(() {
        _removingPoolIds.remove(pool.id);
        _removedPoolIds.add(pool.id);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _removingPoolIds.remove(pool.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final sourcePools = widget.pools ?? _loadedPools;
    final visiblePools = sourcePools
        .where((p) => !_removedPoolIds.contains(p.id))
        .toList(growable: false);

    if (visiblePools.isEmpty) {
      return const SizedBox.shrink();
    }

    final showRemove = widget.canRemove || widget.onRemoveFromPool != null;

    return Column(
      key: const ValueKey('post_pools_banner'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < visiblePools.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          _SinglePoolBannerCard(
            pool: visiblePools[i],
            postId: widget.postId,
            showRemove: showRemove,
            isRemoving: _removingPoolIds.contains(visiblePools[i].id),
            onNavigateToPostId: widget.onNavigateToPostId,
            onOpenPool: widget.onOpenPool,
            onRemove: () => _handleRemove(visiblePools[i]),
          ),
        ],
      ],
    );
  }
}

class _SinglePoolBannerCard extends StatelessWidget {
  const _SinglePoolBannerCard({
    required this.pool,
    required this.postId,
    required this.showRemove,
    required this.isRemoving,
    required this.onNavigateToPostId,
    required this.onOpenPool,
    required this.onRemove,
  });

  final PoolDetailItem pool;
  final int postId;
  final bool showRemove;
  final bool isRemoving;
  final void Function(int targetPostId)? onNavigateToPostId;
  final void Function(PoolDetailItem pool)? onOpenPool;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final pageNumber = pool.pageNumberFor(postId);
    final totalPages = pool.totalPages;
    final prevPostId = pool.previousPostId(postId);
    final nextPostId = pool.nextPostId(postId);

    final headerLabel = pageNumber != null
        ? 'Pool: ${pool.displayName} · Page $pageNumber / $totalPages'
        : 'Pool: ${pool.displayName} · $totalPages posts';

    return Card(
      key: ValueKey('pool_banner_card_${pool.id}'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.secondaryContainer.withAlpha(115),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: isAmoledDarkTheme(context)
            ? amoledHairlineBorderSide(context)
            : BorderSide(color: colors.secondary.withAlpha(65)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  pool.category == 'collection'
                      ? Icons.collections_rounded
                      : Icons.auto_stories_rounded,
                  size: 18,
                  color: colors.onSecondaryContainer,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    headerLabel,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: colors.onSecondaryContainer,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonal(
                  key: ValueKey('pool_banner_prev_${pool.id}'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  onPressed: prevPostId != null && onNavigateToPostId != null
                      ? () => onNavigateToPostId!(prevPostId)
                      : null,
                  child: const Text('‹ Prev'),
                ),
                FilledButton.tonal(
                  key: ValueKey('pool_banner_open_${pool.id}'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  onPressed: onOpenPool != null ? () => onOpenPool!(pool) : null,
                  child: const Text('Open Pool'),
                ),
                FilledButton.tonal(
                  key: ValueKey('pool_banner_next_${pool.id}'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  onPressed: nextPostId != null && onNavigateToPostId != null
                      ? () => onNavigateToPostId!(nextPostId)
                      : null,
                  child: const Text('Next ›'),
                ),
                if (showRemove)
                  OutlinedButton(
                    key: ValueKey('pool_banner_remove_${pool.id}'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colors.error,
                      side: BorderSide(color: colors.error.withAlpha(120)),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    onPressed: isRemoving ? null : onRemove,
                    child: isRemoving
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Remove'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// Shared Private UI Helpers
// =============================================================================

String _formatShortDate(DateTime date) {
  final local = date.toLocal();
  final y = local.year.toString().padLeft(4, '0');
  final m = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}
