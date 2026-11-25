import 'package:material_ui/material_ui.dart';

import '../../data/accounts/user_permissions.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/posts/post_detail.dart';
import '../widgets/expressive_ui.dart';
import 'tag_category_colors.dart';

/// Opens the Tag Category Editor modal sheet listing every tag on [detail]
/// (including artists) so signed-in users can inspect and edit tag categories.
Future<bool?> showTagCategoryEditorSheet({
  required BuildContext context,
  required PostDetail detail,
  required UserPermissions permissions,
  required Future<E621TagInfo?> Function(String tagName) onLookupTag,
  required Future<String?> Function(
    E621TagInfo tag,
    int newCategory,
    bool? isLocked,
  )
  onSaveTagCategory,
}) {
  return showAdaptiveModalSheet<bool>(
    context: context,
    bottomSheetHeightFactor: 0.82,
    builder: (_) => _TagCategoryEditorContent(
      detail: detail,
      permissions: permissions,
      onLookupTag: onLookupTag,
      onSaveTagCategory: onSaveTagCategory,
    ),
  );
}

class _TagCategoryEditorContent extends StatefulWidget {
  const _TagCategoryEditorContent({
    required this.detail,
    required this.permissions,
    required this.onLookupTag,
    required this.onSaveTagCategory,
  });

  final PostDetail detail;
  final UserPermissions permissions;
  final Future<E621TagInfo?> Function(String tagName) onLookupTag;
  final Future<String?> Function(
    E621TagInfo tag,
    int newCategory,
    bool? isLocked,
  )
  onSaveTagCategory;

  @override
  State<_TagCategoryEditorContent> createState() =>
      _TagCategoryEditorContentState();
}

class _TagCategoryEditorContentState extends State<_TagCategoryEditorContent> {
  static const Set<PostTagCategory> _adminOnlyCategories = {
    PostTagCategory.invalid,
    PostTagCategory.meta,
    PostTagCategory.lore,
  };

  static const List<PostTagCategory> _orderedCategories = [
    PostTagCategory.general,
    PostTagCategory.artist,
    PostTagCategory.contributor,
    PostTagCategory.copyright,
    PostTagCategory.character,
    PostTagCategory.species,
    PostTagCategory.invalid,
    PostTagCategory.meta,
    PostTagCategory.lore,
  ];

  String? _selectedTagName;
  E621TagInfo? _tagInfo;
  bool _isLookingUp = false;
  bool _isSaving = false;
  String? _errorMessage;
  int? _selectedCategory;
  bool _isLocked = false;

  Future<void> _selectTag(String tagName) async {
    setState(() {
      _selectedTagName = tagName;
      _tagInfo = null;
      _isLookingUp = true;
      _errorMessage = null;
    });
    try {
      final info = await widget.onLookupTag(tagName);
      if (!mounted) return;
      if (info == null) {
        setState(() {
          _isLookingUp = false;
          _errorMessage = 'Could not load tag details for "$tagName".';
        });
        return;
      }
      setState(() {
        _tagInfo = info;
        _selectedCategory = info.category;
        _isLocked = info.isLocked;
        _isLookingUp = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isLookingUp = false;
        _errorMessage = error.toString();
      });
    }
  }

  bool _canEditTag(E621TagInfo tag) {
    if (widget.permissions.isAdmin) return true;
    return !tag.isLocked && tag.postCount < 100;
  }

  Future<void> _save() async {
    final tag = _tagInfo;
    final category = _selectedCategory;
    if (tag == null || category == null || _isSaving || !_canEditTag(tag)) {
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });
    final error = await widget.onSaveTagCategory(
      tag,
      category,
      widget.permissions.isAdmin ? _isLocked : null,
    );
    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _isSaving = false;
        _errorMessage = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final brightness = theme.brightness;

    if (_selectedTagName == null) {
      return _buildTagPicker(theme, colors, brightness);
    }
    return _buildCategoryEditor(theme, colors, brightness);
  }

  Widget _buildTagPicker(
    ThemeData theme,
    ColorScheme colors,
    Brightness brightness,
  ) {
    final groups = <(PostTagCategory, List<String>)>[];
    for (final category in PostTagCategory.values) {
      final tags = widget.detail.tagsByCategory[category];
      if (tags != null && tags.isNotEmpty) {
        groups.add((category, tags));
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExpressiveHeaderBar(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          icon: Icons.label_outlined,
          title: 'Edit tag categories',
          subtitle:
              'Pick any tag from this post (including artists) to change its e621 category.',
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              for (final (category, tags) in groups) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 8),
                  child: Text(
                    '${category.label} (${tags.length})',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: tagCategoryColor(category, brightness),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final tag in tags)
                      ActionChip(
                        backgroundColor: tagCategoryColor(
                          category,
                          brightness,
                        ).withValues(alpha: 0.14),
                        side: BorderSide(
                          color: tagCategoryColor(
                            category,
                            brightness,
                          ).withValues(alpha: 0.36),
                        ),
                        label: Text(
                          tag,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: tagCategoryColor(category, brightness),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onPressed: () => _selectTag(tag),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCategoryEditor(
    ThemeData theme,
    ColorScheme colors,
    Brightness brightness,
  ) {
    final tag = _tagInfo;
    final canEdit = tag != null && _canEditTag(tag);
    final hasChanges =
        tag != null &&
        (_selectedCategory != tag.category ||
            (widget.permissions.isAdmin && _isLocked != tag.isLocked));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExpressiveHeaderBar(
          padding: const EdgeInsets.fromLTRB(8, 4, 16, 8),
          leading: IconButton(
            tooltip: 'Back to tags',
            onPressed: _isSaving
                ? null
                : () => setState(() {
                    _selectedTagName = null;
                    _tagInfo = null;
                    _errorMessage = null;
                  }),
            icon: const Icon(Icons.arrow_back),
          ),
          icon: Icons.label_outlined,
          title: _selectedTagName!,
          subtitle: tag != null
              ? '${tag.postCount} posts${tag.isLocked ? ' • Locked' : ''}'
              : null,
          trailing: [
            FilledButton(
              key: const ValueKey('tag_cat_save_button'),
              onPressed: (canEdit && hasChanges && !_isSaving) ? _save : null,
              child: _isSaving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Save'),
            ),
          ],
        ),
        const Divider(height: 1),
        Expanded(
          child: _isLookingUp
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                  children: [
                    if (_errorMessage != null) ...[
                      ExpressiveBannerCard(
                        tone: ExpressiveBannerTone.error,
                        icon: Icons.error_outline,
                        message: _errorMessage!,
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (tag != null && !canEdit) ...[
                      const ExpressiveBannerCard(
                        tone: ExpressiveBannerTone.secondary,
                        icon: Icons.lock_outline,
                        message:
                            'Only Admins can edit locked tags or tags with 100+ posts. Please request a change via a Bulk Update Request on e621.',
                      ),
                      const SizedBox(height: 12),
                    ] else if (tag != null) ...[
                      const ExpressiveBannerCard(
                        tone: ExpressiveBannerTone.warning,
                        icon: Icons.warning_amber_rounded,
                        message:
                            'Warning: Changing a tag\'s category updates every post on e621 that uses this tag. Double-check e621\'s tagging guidelines before saving.',
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (tag != null) ...[
                      Text('Category', style: theme.textTheme.titleSmall),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final cat in _orderedCategories)
                            _buildCategoryChip(
                              cat: cat,
                              canEditTag: canEdit,
                              brightness: brightness,
                            ),
                        ],
                      ),
                      if (widget.permissions.isAdmin) ...[
                        const SizedBox(height: 16),
                        SwitchListTile(
                          key: const ValueKey('tag_cat_locked_switch'),
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Lock tag category'),
                          subtitle: const Text(
                            'Prevent non-admin users from changing this tag\'s category.',
                          ),
                          value: _isLocked,
                          onChanged: _isSaving
                              ? null
                              : (val) => setState(() => _isLocked = val),
                        ),
                      ],
                    ],
                  ],
                ),
        ),
      ],
    );
  }

  Widget _buildCategoryChip({
    required PostTagCategory cat,
    required bool canEditTag,
    required Brightness brightness,
  }) {
    final isAdminOnly = _adminOnlyCategories.contains(cat);
    final allowed =
        canEditTag && (!isAdminOnly || widget.permissions.isAdmin);
    final color = tagCategoryColor(cat, brightness);
    final label = (isAdminOnly && !widget.permissions.isAdmin)
        ? '${cat.label} (Admin)'
        : cat.label;

    return ChoiceChip(
      key: ValueKey('tag_cat_chip_${cat.apiId}'),
      label: Text(
        label,
        style: TextStyle(
          color: allowed ? color : null,
          fontWeight: FontWeight.w600,
        ),
      ),
      selected: _selectedCategory == cat.apiId,
      onSelected: (allowed && !_isSaving)
          ? (selected) {
              if (selected) {
                setState(() => _selectedCategory = cat.apiId);
              }
            }
          : null,
    );
  }
}
