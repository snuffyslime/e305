import 'package:material_ui/material_ui.dart';

import '../../data/followed_tags/followed_tag.dart';
import '../../data/posts/post_detail.dart';
import '../widgets/expressive_ui.dart';
import 'tag_category_colors.dart';

/// Action selected from the Post Viewer long-press tag menu.
enum PostTagAction {
  addToSearch,
  removeFromSearch,
  excludeFromSearch,
  removeExclusionFromSearch,
  searchOnlyThisTag,
  followTag,
  unfollowTag,
  addToQuickEditTags,
  removeFromQuickEditTags,
  copyTag,
  openWiki,
  searchTrend,
  editCategory,
  artistProfile,
}

/// Shows the Material 3 bottom sheet for long-pressing a tag in the Post Viewer.
Future<PostTagAction?> showPostTagActionsSheet({
  required BuildContext context,
  required String tag,
  required PostTagCategory category,
  required String currentSearchQuery,
  required bool isFollowing,
  required bool canFollow,
  String? followSubtitle,
  bool isQuickEditTag = false,
  bool canQuickEditTag = true,
  bool canEditCategory = true,
}) {
  final inSearch = SearchQueryTagEditor.containsTag(currentSearchQuery, tag);
  final isExcluded = SearchQueryTagEditor.containsExcludedTag(
    currentSearchQuery,
    tag,
  );

  return showAdaptiveModalSheet<PostTagAction>(
    context: context,
    bottomSheetHeightFactor: null,
    builder: (sheetContext) {
      final theme = Theme.of(sheetContext);
      final brightness = theme.brightness;
      final tagColor = tagCategoryColor(category, brightness);

      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ExpressiveHeaderBar(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                icon: Icons.label_outlined,
                iconColor: tagColor,
                iconBackgroundColor: tagColor.withValues(alpha: 0.14),
                title: tag,
                subtitle: category.label,
              ),
              const Divider(height: 1),
              if (inSearch)
                ListTile(
                  key: const ValueKey('tag_action_remove_from_search'),
                  leading: const Icon(Icons.remove_circle_outline),
                  title: const Text('Remove from search'),
                  onTap: () => Navigator.of(
                    sheetContext,
                  ).pop(PostTagAction.removeFromSearch),
                )
              else
                ListTile(
                  key: const ValueKey('tag_action_add_to_search'),
                  leading: const Icon(Icons.add_circle_outline),
                  title: const Text('Add to search'),
                  onTap: () => Navigator.of(
                    sheetContext,
                  ).pop(PostTagAction.addToSearch),
                ),
              if (isExcluded)
                ListTile(
                  key: const ValueKey('tag_action_remove_exclusion'),
                  leading: const Icon(Icons.undo_rounded),
                  title: Text('Remove exclusion (-$tag)'),
                  onTap: () => Navigator.of(
                    sheetContext,
                  ).pop(PostTagAction.removeExclusionFromSearch),
                )
              else
                ListTile(
                  key: const ValueKey('tag_action_exclude_from_search'),
                  leading: const Icon(Icons.block_outlined),
                  title: Text('Exclude from search (-$tag)'),
                  onTap: () => Navigator.of(
                    sheetContext,
                  ).pop(PostTagAction.excludeFromSearch),
                ),
              ListTile(
                key: const ValueKey('tag_action_search_only'),
                leading: const Icon(Icons.search),
                title: const Text('Search only this tag'),
                onTap: () => Navigator.of(
                  sheetContext,
                ).pop(PostTagAction.searchOnlyThisTag),
              ),
              if (canFollow)
                ListTile(
                  key: ValueKey(
                    isFollowing
                        ? 'tag_action_unfollow'
                        : 'tag_action_follow',
                  ),
                  leading: Icon(
                    isFollowing
                        ? Icons.bookmark_remove_outlined
                        : Icons.bookmark_add_outlined,
                  ),
                  title: Text(isFollowing ? 'Unfollow tag' : 'Follow tag'),
                  subtitle: followSubtitle != null ? Text(followSubtitle) : null,
                  onTap: () => Navigator.of(sheetContext).pop(
                    isFollowing
                        ? PostTagAction.unfollowTag
                        : PostTagAction.followTag,
                  ),
                ),
              if (canQuickEditTag)
                ListTile(
                  key: ValueKey(
                    isQuickEditTag
                        ? 'tag_action_remove_quick_edit'
                        : 'tag_action_add_quick_edit',
                  ),
                  leading: Icon(
                    isQuickEditTag
                        ? Icons.push_pin_rounded
                        : Icons.push_pin_outlined,
                  ),
                  title: Text(
                    isQuickEditTag
                        ? 'Remove from quick edit tags'
                        : 'Add to quick edit tags',
                  ),
                  subtitle: const Text(
                    'Show on Edit Tags screen for 1-tap adding',
                  ),
                  onTap: () => Navigator.of(sheetContext).pop(
                    isQuickEditTag
                        ? PostTagAction.removeFromQuickEditTags
                        : PostTagAction.addToQuickEditTags,
                  ),
                ),
              ListTile(
                key: const ValueKey('tag_action_copy'),
                leading: const Icon(Icons.content_copy_outlined),
                title: const Text('Copy tag'),
                onTap: () =>
                    Navigator.of(sheetContext).pop(PostTagAction.copyTag),
              ),
              ListTile(
                key: const ValueKey('tag_action_open_wiki'),
                leading: const Icon(Icons.menu_book_outlined),
                title: const Text('Open tag wiki'),
                onTap: () =>
                    Navigator.of(sheetContext).pop(PostTagAction.openWiki),
              ),
              if (category == PostTagCategory.artist)
                ListTile(
                  key: const ValueKey('tag_action_artist_profile'),
                  leading: const Icon(Icons.brush_outlined),
                  title: const Text('Artist profile'),
                  onTap: () => Navigator.of(
                    sheetContext,
                  ).pop(PostTagAction.artistProfile),
                ),
              ListTile(
                key: const ValueKey('tag_action_search_trend'),
                leading: const Icon(Icons.trending_up_rounded),
                title: const Text('View search trend'),
                onTap: () =>
                    Navigator.of(sheetContext).pop(PostTagAction.searchTrend),
              ),
              if (canEditCategory)
                ListTile(
                  key: const ValueKey('tag_action_edit_category'),
                  leading: const Icon(Icons.label_outlined),
                  title: const Text('Edit tag category'),
                  onTap: () => Navigator.of(
                    sheetContext,
                  ).pop(PostTagAction.editCategory),
                ),
            ],
          ),
        ),
      );
    },
  );
}
