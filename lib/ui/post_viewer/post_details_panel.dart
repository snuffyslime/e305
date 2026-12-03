import 'package:material_ui/material_ui.dart';

import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/community/sets_and_pools_api.dart';
import '../../data/posts/post_detail.dart';
import '../../data/posts/post_summary.dart';
import '../../data/storage/app_storage_service.dart';
import '../community/pool_and_set_editors.dart';
import '../staff/janitor_workbench_screens.dart';
import '../widgets/cached_post_image.dart';
import '../widgets/dtext_view.dart';
import '../widgets/expressive_ui.dart';
import 'post_comments_section.dart';
import 'post_flag_and_appeals_sheets.dart';
import 'post_viewer_controller.dart';
import 'tag_category_colors.dart';

/// Displays the full post details menu: action buttons, quick actions, flags,
/// staff moderation, description, comments, pools, artist & uploader,
/// parent/child posts, e621-colored grouped tags, file metadata, and sources.
class PostDetailsPanel extends StatelessWidget {
  const PostDetailsPanel({
    super.key,
    required this.summary,
    required this.detail,
    required this.isLoadingDetail,
    required this.detailError,
    required this.onRetryDetail,
    required this.relatedState,
    required this.uploaderName,
    required this.ourVote,
    required this.isVoting,
    required this.isTogglingFavorite,
    required this.onUpvote,
    required this.onDownvote,
    required this.onToggleFavorite,
    this.onEditTagCategories,
    this.canModeratePost = false,
    this.isModerating = false,
    this.onApprovePost,
    this.onUnapprovePost,
    this.onDisapprovePost,
    this.onDeletePost,
    this.onUndeletePost,
    required this.onTagTap,
    this.onTagDoubleTap,
    required this.onTagLongPress,
    required this.onOpenRelatedPost,
    required this.onOpenSourceUrl,
    required this.onCopyText,
    this.leftHandedMode = false,
    this.account,
    this.apiClient,
    this.storageService,
    this.onOpenPool,
    this.onOpenPoolId,
    this.onOpenPostId,
    this.onOpenUser,
    this.onOpenArtistProfile,
    this.onOpenWiki,
    this.onSaveToSet,
    this.onReverseSearch,
    this.onOpenAppeals,
    this.onSetAsAvatar,
    this.onOpenFavoriters,
    this.onOpenMoreStaffActions,
    this.onPostMutated,
    this.confirmRemoveFromPool = true,
    this.onNeverAskRemoveFromPoolAgain,
    this.isActive = true,
    this.autoLoadComments = true,
    this.showActionBar = true,
    this.scrollable = false,
    this.scrollKey,
    this.scrollController,
    this.scrollPhysics,
    this.headerSliver,
    this.leadingSliver,
    this.footerSliver,
    this.bottomScrollPadding = 32.0,
  });

  final PostSummary summary;
  final PostDetail? detail;
  final bool isLoadingDetail;
  final String? detailError;
  final VoidCallback onRetryDetail;
  final RelatedPostsState relatedState;
  final String? uploaderName;
  final int ourVote;
  final bool isVoting;
  final bool isTogglingFavorite;
  final VoidCallback onUpvote;
  final VoidCallback onDownvote;
  final VoidCallback onToggleFavorite;
  final VoidCallback? onEditTagCategories;
  final bool canModeratePost;
  final bool isModerating;
  final VoidCallback? onApprovePost;
  final VoidCallback? onUnapprovePost;
  final VoidCallback? onDisapprovePost;
  final VoidCallback? onDeletePost;
  final VoidCallback? onUndeletePost;
  final void Function(String tag) onTagTap;
  final void Function(String tag)? onTagDoubleTap;
  final void Function(String tag) onTagLongPress;
  final void Function(PostSummary post) onOpenRelatedPost;
  final void Function(String url) onOpenSourceUrl;
  final void Function(String label, String text) onCopyText;
  final bool leftHandedMode;

  // Wave 1–6 optional integrations (all backward-compatible).
  final SiteAccount? account;
  final E621ApiClient? apiClient;
  final AppStorageService? storageService;
  final void Function(PoolDetailItem pool)? onOpenPool;
  final void Function(int poolId)? onOpenPoolId;
  final void Function(int postId)? onOpenPostId;
  final void Function(String username, int? userId)? onOpenUser;
  final void Function(String artistName)? onOpenArtistProfile;
  final void Function(String title)? onOpenWiki;
  final VoidCallback? onSaveToSet;
  final VoidCallback? onReverseSearch;
  final VoidCallback? onOpenAppeals;
  final VoidCallback? onSetAsAvatar;
  final VoidCallback? onOpenFavoriters;
  final VoidCallback? onOpenMoreStaffActions;
  final VoidCallback? onPostMutated;
  final bool confirmRemoveFromPool;
  final VoidCallback? onNeverAskRemoveFromPoolAgain;

  /// Whether this details panel belongs to the currently settled active page.
  ///
  /// When `false` in [scrollable] mode (for example, an incoming page sliding
  /// in during a horizontal `PageView` swipe), heavy below-the-fold sections
  /// (`PostCommentsSection`, `PostFlagBanner`, `PostPoolsBanner`, DText
  /// description, full tag clouds, relationships, and [footerSliver]) are
  /// deferred so zero network requests or synchronous multi-hundred-widget
  /// layouts steal frames mid-swipe.
  final bool isActive;
  final bool autoLoadComments;
  final bool showActionBar;

  /// When `true`, renders inside a lazy [CustomScrollView] using sliver lists
  /// for comments and below-the-fold sections so horizontal swipes never build
  /// off-screen comments or tag lists eagerly on Frame 0.
  final bool scrollable;
  final Key? scrollKey;
  final ScrollController? scrollController;
  final ScrollPhysics? scrollPhysics;
  final Widget? headerSliver;
  final Widget? leadingSliver;
  final Widget? footerSliver;
  final double bottomScrollPadding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final brightness = theme.brightness;

    final upCount =
        detail?.scoreUp ?? (summary.score > 0 ? summary.score : 0);
    final downCount =
        detail?.scoreDown.abs() ?? (summary.score < 0 ? summary.score.abs() : 0);
    final favCount = detail?.favCount ?? summary.favCount;
    final isFavorited = detail?.isFavorited ?? summary.isFavorited;

    if (scrollable) {
      final topBuilders = <WidgetBuilder>[
        if (isLoadingDetail && detail == null)
          // Keep post viewer clean with no inline loading spinner.
          ...const <WidgetBuilder>[]
        else if (detailError != null && detail == null)
          (_) => _buildDetailErrorCard(theme, colors)
        else if (detail != null) ...[
          if (detail!.isFlagged && apiClient != null && account != null)
            (_) => PostFlagBanner(
              apiClient: apiClient!,
              account: account!,
              postId: detail!.id,
              autoLoad: isActive,
              onOpenAppeals: onOpenAppeals,
              onOpenPostId: onOpenPostId,
              onOpenUser: onOpenUser == null
                  ? null
                  : (username) => onOpenUser!(username, null),
            ),
          if (canModeratePost &&
              (detail!.isPending ||
                  detail!.isFlagged ||
                  detail!.isDeleted ||
                  onOpenMoreStaffActions != null))
            (_) => _buildStaffModerationBar(theme, colors, detail!),
          if (detail!.description.isNotEmpty)
            (_) => _DescriptionSection(
              description: detail!.description,
              baseHost: account?.host ?? 'https://e926.net',
              onCopy: () => onCopyText('Description', detail!.description),
              onOpenTagSearch: onTagTap,
              onOpenWiki: onOpenWiki,
              onOpenPostId: onOpenPostId,
              onOpenPoolId: onOpenPoolId,
            ),
        ],
      ];

      final bottomBuilders = <WidgetBuilder>[
        if (detail != null) ...[
          if (relatedState.hasAny)
            (_) => _buildRelationshipsSection(theme, colors),
          if (detail!.poolIds.isNotEmpty &&
              apiClient != null &&
              account != null)
            (_) => PostPoolsBanner(
              postId: detail!.id,
              poolIds: detail!.poolIds,
              apiClient: apiClient,
              account: account,
              autoLoad: isActive,
              canRemove: !account!.isAnonymous,
              confirmBeforeRemove: confirmRemoveFromPool,
              onNeverAskRemoveAgain: onNeverAskRemoveFromPoolAgain,
              onNavigateToPostId: onOpenPostId,
              onOpenPool: onOpenPool,
            ),
          (_) => _buildArtistAndUploaderSection(
            theme,
            colors,
            brightness,
            detail!,
          ),
          (_) => _buildTagsSection(theme, colors, brightness, detail!),
          (_) => _buildFileMetadataSection(theme, colors, detail!),
          (_) => _buildSourcesSection(theme, colors, detail!),
        ],
      ];

      return CustomScrollView(
        key: scrollKey,
        controller: scrollController,
        physics: scrollPhysics,
        scrollCacheExtent: const ScrollCacheExtent.pixels(120),
        slivers: [
          ?headerSliver,
          ?leadingSliver,
          if (showActionBar)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              sliver: SliverToBoxAdapter(
                child: _buildActionBar(
                  colors: colors,
                  brightness: brightness,
                  upCount: upCount,
                  downCount: downCount,
                  favCount: favCount,
                  isFavorited: isFavorited,
                ),
              ),
            )
          else
            const SliverToBoxAdapter(child: SizedBox(height: 12)),
          if (topBuilders.isNotEmpty)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverList.builder(
                addAutomaticKeepAlives: false,
                itemCount: topBuilders.length,
                itemBuilder: (context, index) => Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: topBuilders[index](context),
                ),
              ),
            ),
          if (detail != null && apiClient != null && account != null)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              sliver: PostCommentsSection(
                postId: detail!.id,
                account: account,
                apiClient: apiClient!,
                autoLoad: autoLoadComments && isActive,
                asSliver: true,
                onOpenUser: onOpenUser,
                onOpenPost: onOpenPostId,
                onOpenPool: onOpenPoolId,
                onOpenTagSearch: onTagTap,
                onOpenWiki: onOpenWiki,
                onCopyText: onCopyText,
              ),
            ),
          if (bottomBuilders.isNotEmpty)
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                16,
                0,
                16,
                footerSliver != null ? 16 : bottomScrollPadding,
              ),
              sliver: SliverList.builder(
                addAutomaticKeepAlives: false,
                itemCount: bottomBuilders.length,
                itemBuilder: (context, index) => Padding(
                  padding: EdgeInsets.only(
                    bottom: index == bottomBuilders.length - 1 ? 0 : 16,
                  ),
                  child: bottomBuilders[index](context),
                ),
              ),
            ),
          if (footerSliver != null)
            SliverPadding(
              padding: EdgeInsets.only(bottom: bottomScrollPadding),
              sliver: footerSliver,
            )
          else if (bottomBuilders.isEmpty)
            SliverToBoxAdapter(child: SizedBox(height: bottomScrollPadding)),
        ],
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildActionBar(
            colors: colors,
            brightness: brightness,
            upCount: upCount,
            downCount: downCount,
            favCount: favCount,
            isFavorited: isFavorited,
          ),
          const SizedBox(height: 16),
          if (isLoadingDetail && detail == null)
            const SizedBox.shrink()
          else if (detailError != null && detail == null)
            _buildDetailErrorCard(theme, colors)
          else if (detail != null) ...[
            if (detail!.isFlagged && apiClient != null && account != null) ...[
              PostFlagBanner(
                apiClient: apiClient!,
                account: account!,
                postId: detail!.id,
                autoLoad: isActive,
                onOpenAppeals: onOpenAppeals,
                onOpenPostId: onOpenPostId,
                onOpenUser: onOpenUser == null
                    ? null
                    : (username) => onOpenUser!(username, null),
              ),
              const SizedBox(height: 16),
            ],
            if (canModeratePost &&
                (detail!.isPending ||
                    detail!.isFlagged ||
                    detail!.isDeleted ||
                    onOpenMoreStaffActions != null)) ...[
              _buildStaffModerationBar(theme, colors, detail!),
              const SizedBox(height: 16),
            ],
            if (detail!.description.isNotEmpty) ...[
              _DescriptionSection(
                description: detail!.description,
                baseHost: account?.host ?? 'https://e926.net',
                onCopy: () => onCopyText('Description', detail!.description),
                onOpenTagSearch: onTagTap,
                onOpenWiki: onOpenWiki,
                onOpenPostId: onOpenPostId,
                onOpenPoolId: onOpenPoolId,
              ),
              const SizedBox(height: 16),
            ],
            if (apiClient != null && account != null) ...[
              PostCommentsSection(
                postId: detail!.id,
                account: account,
                apiClient: apiClient!,
                autoLoad: autoLoadComments,
                scrollable: false,
                onOpenUser: onOpenUser,
                onOpenPost: onOpenPostId,
                onOpenPool: onOpenPoolId,
                onOpenTagSearch: onTagTap,
                onOpenWiki: onOpenWiki,
                onCopyText: onCopyText,
              ),
              const SizedBox(height: 16),
            ],
            if (relatedState.hasAny) ...[
              _buildRelationshipsSection(theme, colors),
              const SizedBox(height: 16),
            ],
            if (detail!.poolIds.isNotEmpty &&
                apiClient != null &&
                account != null) ...[
              PostPoolsBanner(
                postId: detail!.id,
                poolIds: detail!.poolIds,
                apiClient: apiClient,
                account: account,
                autoLoad: isActive,
                canRemove: !account!.isAnonymous,
                confirmBeforeRemove: confirmRemoveFromPool,
                onNeverAskRemoveAgain: onNeverAskRemoveFromPoolAgain,
                onNavigateToPostId: onOpenPostId,
                onOpenPool: onOpenPool,
              ),
              const SizedBox(height: 16),
            ],
            _buildArtistAndUploaderSection(theme, colors, brightness, detail!),
            const SizedBox(height: 16),
            _buildTagsSection(theme, colors, brightness, detail!),
            const SizedBox(height: 16),
            _buildFileMetadataSection(theme, colors, detail!),
            const SizedBox(height: 16),
            _buildSourcesSection(theme, colors, detail!),
          ],
        ],
      ),
    );
  }

  Widget _buildActionBar({
    required ColorScheme colors,
    required Brightness brightness,
    required int upCount,
    required int downCount,
    required int favCount,
    required bool isFavorited,
  }) {
    final isSignedIn = account != null && !account!.isAnonymous;
    final isStaticImage =
        !(detail?.isVideo ?? summary.isVideo) &&
        !(detail?.isSwf ?? summary.isSwf);
    final hideFavs = detail?.hideFavoritesList ?? false;
    final hasApi = apiClient != null;

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: _PostActionBarRow(
          ourVote: ourVote,
          isVoting: isVoting,
          isTogglingFavorite: isTogglingFavorite,
          upCount: upCount,
          downCount: downCount,
          favCount: favCount,
          isFavorited: isFavorited,
          onUpvote: onUpvote,
          onDownvote: onDownvote,
          onToggleFavorite: onToggleFavorite,
          leftHandedMode: leftHandedMode,
          onReverseSearch: (hasApi && onReverseSearch != null)
              ? onReverseSearch
              : null,
          onSaveToSet: (hasApi && isSignedIn && onSaveToSet != null)
              ? onSaveToSet
              : null,
          onOpenFavoriters:
              (hasApi && onOpenFavoriters != null && !hideFavs)
              ? onOpenFavoriters
              : null,
          onSetAsAvatar:
              (hasApi && isSignedIn && isStaticImage && onSetAsAvatar != null)
              ? onSetAsAvatar
              : null,
          wrapInWrap: true,
        ),
      ),
    );
  }

  Widget _buildStaffModerationBar(
    ThemeData theme,
    ColorScheme colors,
    PostDetail detail,
  ) {
    return Card(
      key: const ValueKey('staff_moderation_bar'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.secondaryContainer.withValues(alpha: 0.45),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.shield_outlined,
                  size: 18,
                  color: colors.onSecondaryContainer,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Staff moderation',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: colors.onSecondaryContainer,
                    ),
                  ),
                ),
                if (isModerating) ...[
                  const SizedBox(width: 8),
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ],
                if (onOpenMoreStaffActions != null)
                  IconButton(
                    key: const ValueKey('staff_more_actions_button'),
                    tooltip: 'More staff actions',
                    onPressed: isModerating ? null : onOpenMoreStaffActions,
                    icon: Icon(
                      Icons.more_vert_rounded,
                      size: 20,
                      color: colors.onSecondaryContainer,
                    ),
                  ),
              ],
            ),
            if (detail.isPending &&
                canModeratePost &&
                apiClient != null &&
                account != null &&
                !account!.isAnonymous)
              PostDisapprovalsStrip(
                apiClient: apiClient,
                account: account,
                postId: detail.id,
              ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if ((detail.isPending || detail.isFlagged) &&
                    onApprovePost != null)
                  FilledButton.icon(
                    key: const ValueKey('staff_approve_button'),
                    onPressed: isModerating ? null : onApprovePost,
                    icon: const Icon(Icons.check_rounded, size: 18),
                    label: const Text('Approve'),
                  ),
                if (!detail.isPending &&
                    !detail.isDeleted &&
                    onUnapprovePost != null)
                  OutlinedButton.icon(
                    key: const ValueKey('staff_unapprove_button'),
                    onPressed: isModerating ? null : onUnapprovePost,
                    icon: const Icon(Icons.undo_rounded, size: 18),
                    label: const Text('Unapprove'),
                  ),
                if (detail.isPending && onDisapprovePost != null)
                  OutlinedButton.icon(
                    key: const ValueKey('staff_disapprove_button'),
                    onPressed: isModerating ? null : onDisapprovePost,
                    icon: const Icon(Icons.thumb_down_outlined, size: 18),
                    label: const Text('Disapprove'),
                  ),
                if (!detail.isDeleted && onDeletePost != null)
                  FilledButton.tonalIcon(
                    key: const ValueKey('staff_delete_button'),
                    style: FilledButton.styleFrom(
                      backgroundColor: colors.errorContainer,
                      foregroundColor: colors.onErrorContainer,
                    ),
                    onPressed: isModerating ? null : onDeletePost,
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                    label: const Text('Delete'),
                  ),
                if (detail.isDeleted && onUndeletePost != null)
                  FilledButton.icon(
                    key: const ValueKey('staff_undelete_button'),
                    onPressed: isModerating ? null : onUndeletePost,
                    icon: const Icon(Icons.restore_from_trash_rounded, size: 18),
                    label: const Text('Undelete'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDetailErrorCard(ThemeData theme, ColorScheme colors) {
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Could not load post details',
              style: theme.textTheme.titleSmall?.copyWith(
                color: colors.onErrorContainer,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              detailError ?? 'Unknown error',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onErrorContainer,
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: onRetryDetail,
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildArtistAndUploaderSection(
    ThemeData theme,
    ColorScheme colors,
    Brightness brightness,
    PostDetail detail,
  ) {
    final artistColor = tagCategoryColor(PostTagCategory.artist, brightness);
    final uploaderColor = uploaderTagColor(brightness);
    final artists = detail.artists;
    final resolvedUploader = uploaderName ?? detail.uploaderName;
    final uploaderLabel =
        resolvedUploader ??
        (detail.uploaderId != null ? 'User #${detail.uploaderId}' : 'Unknown');

    final artistLabel = Text(
      'Artist',
      style: theme.textTheme.labelLarge?.copyWith(
        color: artistColor,
        fontWeight: FontWeight.w700,
      ),
    );
    final uploaderLabelWidget = Text(
      'Uploader',
      style: theme.textTheme.labelLarge?.copyWith(
        color: uploaderColor,
        fontWeight: FontWeight.w700,
      ),
    );
    final uploaderChip = _TagChip(
      key: const ValueKey('uploader_chip'),
      label: uploaderLabel,
      accentColor: uploaderColor,
      isEmphasized: true,
      onTap:
          onOpenUser != null &&
              (resolvedUploader != null || detail.uploaderId != null)
          ? () => onOpenUser!(
              resolvedUploader ?? '${detail.uploaderId}',
              detail.uploaderId,
            )
          : (resolvedUploader == null
                ? null
                : () => onTagTap('user:$resolvedUploader')),
      onDoubleTap: resolvedUploader != null && onTagDoubleTap != null
          ? () => onTagDoubleTap!('user:$resolvedUploader')
          : null,
      onLongPress: resolvedUploader == null
          ? null
          : () => onTagLongPress('user:$resolvedUploader'),
    );

    return Card(
      key: const ValueKey('artist_uploader_card'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final maxRowWidth = constraints.maxWidth;
            return Wrap(
              spacing: 16,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ConstrainedBox(
                  key: const ValueKey('artist_section_row'),
                  constraints: BoxConstraints(maxWidth: maxRowWidth),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      artistLabel,
                      const SizedBox(width: 8),
                      if (artists.isEmpty)
                        Flexible(
                          child: Text(
                            'Unknown artist',
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        )
                      else
                        Flexible(
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              for (final artist in artists)
                                _TagChip(
                                  key: ValueKey('artist_chip_$artist'),
                                  label: artist,
                                  accentColor: artistColor,
                                  isEmphasized: true,
                                  isStadium: true,
                                  onTap: () => onTagTap(artist),
                                  onDoubleTap: onTagDoubleTap != null
                                      ? () => onTagDoubleTap!(artist)
                                      : null,
                                  onLongPress: () => onTagLongPress(artist),
                                  trailingIcon: onOpenArtistProfile != null
                                      ? Icons.info_outline_rounded
                                      : null,
                                  trailingTooltip: 'Artist profile',
                                  trailingKey: onOpenArtistProfile != null
                                      ? ValueKey('artist_info_$artist')
                                      : null,
                                  onTrailingTap: onOpenArtistProfile != null
                                      ? () => onOpenArtistProfile!(artist)
                                      : null,
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                ConstrainedBox(
                  key: const ValueKey('uploader_section_row'),
                  constraints: BoxConstraints(maxWidth: maxRowWidth),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Flexible(
                        flex: 0,
                        child: uploaderLabelWidget,
                      ),
                      const SizedBox(width: 8),
                      Flexible(child: uploaderChip),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildRelationshipsSection(ThemeData theme, ColorScheme colors) {
    final parentPost = relatedState.parentPost;
    final childPosts = relatedState.childPosts;

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Relationships', style: theme.textTheme.titleSmall),
            if (parentPost != null) ...[
              const SizedBox(height: 12),
              Text(
                'Parent post',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              _RelatedPostCard(
                post: parentPost,
                onTap: () => onOpenRelatedPost(parentPost),
              ),
            ],
            if (childPosts.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                'Child posts (${childPosts.length})',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 112,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: childPosts.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final child = childPosts[index];
                    return _RelatedPostCard(
                      post: child,
                      onTap: () => onOpenRelatedPost(child),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTagsSection(
    ThemeData theme,
    ColorScheme colors,
    Brightness brightness,
    PostDetail detail,
  ) {
    final entries = <MapEntry<PostTagCategory, List<String>>>[
      for (final category in PostTagCategory.values)
        if (category != PostTagCategory.artist &&
            (detail.tagsByCategory[category] ?? const []).isNotEmpty)
          MapEntry(category, detail.tagsByCategory[category]!),
    ];

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('Tags', style: theme.textTheme.titleSmall),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Tap: search • 2× tap: add • Hold: more',
                    textAlign: TextAlign.end,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
                if (onEditTagCategories != null)
                  IconButton(
                    key: const ValueKey('edit_tag_categories_button'),
                    tooltip: 'Edit tag categories',
                    onPressed: onEditTagCategories,
                    icon: const Icon(Icons.label_outlined, size: 18),
                  ),
              ],
            ),
            if (entries.isEmpty) ...[
              const SizedBox(height: 8),
              Text(
                'No tags listed.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ] else
              for (final entry in entries) ...[
                const SizedBox(height: 8),
                _TagCategoryGroup(
                  key: ValueKey('tag_group_${entry.key.apiKey}'),
                  category: entry.key,
                  tags: entry.value,
                  accentColor: tagCategoryColor(entry.key, brightness),
                  onTagTap: onTagTap,
                  onTagDoubleTap: onTagDoubleTap,
                  onTagLongPress: onTagLongPress,
                ),
              ],
          ],
        ),
      ),
    );
  }

  Widget _buildFileMetadataSection(
    ThemeData theme,
    ColorScheme colors,
    PostDetail detail,
  ) {
    final flags = detail.activeFlagLabels;

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('File metadata', style: theme.textTheme.titleSmall),
            const SizedBox(height: 12),
            _MetadataRow(
              label: 'Dimensions',
              value: '${detail.width} × ${detail.height}',
            ),
            _MetadataRow(
              label: 'Format',
              value: detail.fileExt.isEmpty
                  ? 'Unknown'
                  : detail.fileExt.toUpperCase(),
            ),
            _MetadataRow(label: 'File size', value: detail.formattedFileSize),
            if (detail.duration != null && detail.duration! > 0)
              _MetadataRow(
                label: 'Duration',
                value: _formatDuration(detail.duration!),
              ),
            _MetadataRow(label: 'Rating', value: detail.ratingLabel),
            if (detail.createdAt != null)
              _MetadataRow(
                label: 'Created',
                value: _formatTimestamp(detail.createdAt!),
              ),
            if (detail.updatedAt != null)
              _MetadataRow(
                label: 'Updated',
                value: _formatTimestamp(detail.updatedAt!),
              ),
            if (detail.md5 != null)
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 96,
                    child: Text(
                      'MD5',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      detail.md5!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontFamily: 'monospace',
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('copy_md5_button'),
                    tooltip: 'Copy MD5',
                    onPressed: () => onCopyText('MD5', detail.md5!),
                    icon: const Icon(Icons.copy_rounded, size: 16),
                  ),
                ],
              ),
            if (flags.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final flag in flags)
                    AppStatusPill(
                      label: flag,
                      tone: AppStatusTone.secondary,
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSourcesSection(
    ThemeData theme,
    ColorScheme colors,
    PostDetail detail,
  ) {
    final sources = detail.sources;
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Sources', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            if (sources.isEmpty)
              Text(
                'No sources listed',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              )
            else
              for (var i = 0; i < sources.length; i++)
                _SourceRow(
                  index: i,
                  source: sources[i],
                  onOpen: isLaunchableSourceUrl(sources[i])
                      ? () => onOpenSourceUrl(sources[i])
                      : null,
                  onCopy: () => onCopyText('Source', sources[i]),
                ),
          ],
        ),
      ),
    );
  }

  String _formatDuration(double seconds) {
    final total = seconds.round();
    final m = total ~/ 60;
    final s = (total % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  String _formatTimestamp(DateTime dt) {
    final local = dt.toLocal();
    final y = local.year.toString().padLeft(4, '0');
    final mo = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    final h = local.hour.toString().padLeft(2, '0');
    final mi = local.minute.toString().padLeft(2, '0');
    return '$y-$mo-$d $h:$mi';
  }
}

class _ActionPillButton extends StatelessWidget {
  const _ActionPillButton({
    super.key,
    required this.icon,
    this.label,
    this.selected = false,
    this.selectedColor,
    this.selectedForeground,
    this.selectedIconColor,
    required this.onPressed,
    this.onLongPress,
    required this.tooltip,
  });

  final IconData icon;
  final String? label;
  final bool selected;
  final Color? selectedColor;
  final Color? selectedForeground;
  final Color? selectedIconColor;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final bg = selected
        ? (selectedColor ?? colors.primaryContainer)
        : colors.surfaceContainerHighest;
    final fg = selected
        ? (selectedForeground ?? colors.onPrimaryContainer)
        : colors.onSurface;
    final iconFg = selected ? (selectedIconColor ?? fg) : fg;

    return Tooltip(
      message: tooltip,
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          onLongPress: onLongPress,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minWidth: 44,
              minHeight: 44,
            ),
            child: Padding(
              padding: label != null
                  ? const EdgeInsets.symmetric(horizontal: 12, vertical: 8)
                  : const EdgeInsets.all(12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    icon,
                    size: 18,
                    color: onPressed == null
                        ? iconFg.withValues(alpha: 0.45)
                        : iconFg,
                  ),
                  if (label != null) ...[
                    const SizedBox(width: 8),
                    Text(
                      label!,
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        color: onPressed == null
                            ? fg.withValues(alpha: 0.45)
                            : fg,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TagChip extends StatelessWidget {
  const _TagChip({
    super.key,
    required this.label,
    required this.accentColor,
    required this.onTap,
    this.onDoubleTap,
    required this.onLongPress,
    this.isEmphasized = false,
    this.isStadium = false,
    this.trailingIcon,
    this.trailingTooltip,
    this.trailingKey,
    this.onTrailingTap,
  });

  final String label;
  final Color accentColor;
  final VoidCallback? onTap;
  final VoidCallback? onDoubleTap;
  final VoidCallback? onLongPress;
  final bool isEmphasized;
  final bool isStadium;
  final IconData? trailingIcon;
  final String? trailingTooltip;
  final Key? trailingKey;
  final VoidCallback? onTrailingTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final radius = isStadium ? 999.0 : 12.0;
    final fillAlpha = isEmphasized
        ? (isDark ? 0.19 : 0.13)
        : (isDark ? 0.10 : 0.07);
    final borderAlpha = isEmphasized
        ? (isDark ? 0.50 : 0.40)
        : (isDark ? 0.28 : 0.22);
    final fontWeight = isEmphasized ? FontWeight.w700 : FontWeight.w500;
    final chipLabel = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.labelMedium?.copyWith(
        color: accentColor,
        fontWeight: fontWeight,
      ),
    );

    if (trailingIcon != null && onTrailingTap != null) {
      return Material(
        color: accentColor.withValues(alpha: fillAlpha),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
          side: BorderSide(
            color: accentColor.withValues(alpha: borderAlpha),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: InkWell(
                onTap: onTap,
                onDoubleTap: onDoubleTap,
                onLongPress: onLongPress,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 4, 4),
                  child: chipLabel,
                ),
              ),
            ),
            Tooltip(
              message: trailingTooltip ?? '',
              child: InkWell(
                key: trailingKey,
                onTap: onTrailingTap,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(4, 4, 8, 4),
                  child: Icon(trailingIcon, size: 16, color: accentColor),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Material(
      color: accentColor.withValues(alpha: fillAlpha),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: BorderSide(
          color: accentColor.withValues(alpha: borderAlpha),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onDoubleTap: onDoubleTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: chipLabel,
        ),
      ),
    );
  }
}

class _RelatedPostCard extends StatelessWidget {
  const _RelatedPostCard({required this.post, required this.onTap});

  final PostSummary post;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final thumbUrl = post.preferredThumbnailUrl;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cacheWidth = (112 * dpr).round().clamp(112, 512);

    return SizedBox(
      width: 112,
      height: 112,
      child: Card(
        key: ValueKey('related_post_${post.id}'),
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        color: colors.surfaceContainerHighest,
        child: InkWell(
          onTap: onTap,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (thumbUrl != null)
                CachedPostImage(
                  url: thumbUrl,
                  cacheWidth: cacheWidth,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const Center(
                    child: Icon(Icons.broken_image_outlined),
                  ),
                )
              else
                const Center(child: Icon(Icons.image_outlined)),
              Positioned(
                left: 8,
                right: 8,
                bottom: 8,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.65),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    child: Text(
                      '#${post.id}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MetadataRow extends StatelessWidget {
  const _MetadataRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SourceRow extends StatelessWidget {
  const _SourceRow({
    required this.index,
    required this.source,
    required this.onOpen,
    required this.onCopy,
  });

  final int index;
  final String source;
  final VoidCallback? onOpen;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isStruck = source.trim().startsWith('-');

    return Row(
      children: [
        Icon(
          onOpen != null ? Icons.open_in_new_rounded : Icons.notes_rounded,
          size: 16,
          color: onOpen != null ? colors.primary : colors.onSurfaceVariant,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: InkWell(
            onTap: onOpen,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                source,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: onOpen != null
                      ? colors.primary
                      : colors.onSurfaceVariant,
                  decoration: onOpen != null
                      ? TextDecoration.underline
                      : (isStruck ? TextDecoration.lineThrough : null),
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ),
        IconButton(
          key: ValueKey('copy_source_$index'),
          tooltip: 'Copy source',
          onPressed: onCopy,
          icon: const Icon(Icons.copy_rounded, size: 16),
        ),
      ],
    );
  }
}

class _DescriptionSection extends StatefulWidget {
  const _DescriptionSection({
    required this.description,
    required this.onCopy,
    this.baseHost = 'https://e926.net',
    this.onOpenTagSearch,
    this.onOpenWiki,
    this.onOpenPostId,
    this.onOpenPoolId,
  });

  final String description;
  final VoidCallback onCopy;
  final String baseHost;
  final void Function(String query)? onOpenTagSearch;
  final void Function(String title)? onOpenWiki;
  final void Function(int postId)? onOpenPostId;
  final void Function(int poolId)? onOpenPoolId;

  @override
  State<_DescriptionSection> createState() => _DescriptionSectionState();
}

class _DescriptionSectionState extends State<_DescriptionSection> {
  static const int _collapseCharThreshold = 280;
  static const int _collapseLineThreshold = 6;

  bool _isCollapsed = false;
  bool _showFullLongText = false;

  @override
  void didUpdateWidget(covariant _DescriptionSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.description != widget.description) {
      _isCollapsed = false;
      _showFullLongText = false;
    }
  }

  bool get _isLong {
    final text = widget.description;
    if (text.length > _collapseCharThreshold) return true;
    return '\n'.allMatches(text).length + 1 > _collapseLineThreshold;
  }

  void _toggleCollapsed() {
    setState(() => _isCollapsed = !_isCollapsed);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final canTruncate = _isLong;

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.fromLTRB(12, 8, 8, _isCollapsed ? 8 : 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: _toggleCollapsed,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        'Description',
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('copy_description_button'),
                  tooltip: 'Copy description',
                  onPressed: widget.onCopy,
                  icon: const Icon(Icons.copy_rounded, size: 16),
                ),
                IconButton(
                  key: const ValueKey('collapse_description_button'),
                  tooltip: _isCollapsed
                      ? 'Expand description'
                      : 'Collapse description',
                  onPressed: _toggleCollapsed,
                  icon: Icon(
                    _isCollapsed
                        ? Icons.expand_more_rounded
                        : Icons.expand_less_rounded,
                    size: 20,
                  ),
                ),
              ],
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: _isCollapsed
                  ? const SizedBox.shrink()
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 4),
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: canTruncate && !_showFullLongText
                              ? ClipRect(
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxHeight: 144,
                                    ),
                                    child: SingleChildScrollView(
                                      physics:
                                          const NeverScrollableScrollPhysics(),
                                      child: DTextView(
                                        text: widget.description,
                                        baseHost: widget.baseHost,
                                        textStyle: theme.textTheme.bodyMedium,
                                        onOpenTagSearch: widget.onOpenTagSearch,
                                        onOpenWiki: widget.onOpenWiki,
                                        onOpenPostId: widget.onOpenPostId,
                                        onOpenPoolId: widget.onOpenPoolId,
                                      ),
                                    ),
                                  ),
                                )
                              : DTextView(
                                  text: widget.description,
                                  baseHost: widget.baseHost,
                                  textStyle: theme.textTheme.bodyMedium,
                                  onOpenTagSearch: widget.onOpenTagSearch,
                                  onOpenWiki: widget.onOpenWiki,
                                  onOpenPostId: widget.onOpenPostId,
                                  onOpenPoolId: widget.onOpenPoolId,
                                ),
                        ),
                        if (canTruncate) ...[
                          const SizedBox(height: 4),
                          TextButton(
                            key: const ValueKey('toggle_description_button'),
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                            ),
                            onPressed: () => setState(
                              () => _showFullLongText = !_showFullLongText,
                            ),
                            child: Text(
                              _showFullLongText ? 'Show less' : 'Show more',
                            ),
                          ),
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Floating Material 3 Expressive bottom dock for one-handed phone ergonomics
/// in [PostViewerScreen].
class PostFloatingActionDock extends StatelessWidget {
  const PostFloatingActionDock({
    super.key,
    required this.ourVote,
    required this.isVoting,
    required this.isTogglingFavorite,
    required this.upCount,
    required this.downCount,
    required this.favCount,
    required this.isFavorited,
    required this.onUpvote,
    required this.onDownvote,
    required this.onToggleFavorite,
    this.leftHandedMode = false,
    this.onReverseSearch,
    this.onSaveToSet,
    this.onOpenFavoriters,
    this.onSetAsAvatar,
    this.attachKeys = true,
  });

  final int ourVote;
  final bool isVoting;
  final bool isTogglingFavorite;
  final int upCount;
  final int downCount;
  final int favCount;
  final bool isFavorited;
  final VoidCallback onUpvote;
  final VoidCallback onDownvote;
  final VoidCallback onToggleFavorite;
  final bool leftHandedMode;
  final VoidCallback? onReverseSearch;
  final VoidCallback? onSaveToSet;
  final VoidCallback? onOpenFavoriters;
  final VoidCallback? onSetAsAvatar;
  final bool attachKeys;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final isAmoled = isAmoledDarkTheme(context);

    return Center(
      heightFactor: 1.0,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Material(
          key: attachKeys ? const ValueKey('post_floating_action_dock') : null,
          color: colors.surfaceContainerHigh,
          elevation: 3,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(28),
            side: isAmoled
                ? amoledHairlineBorderSide(context)
                : BorderSide(
                    color: colors.outlineVariant.withValues(alpha: 0.35),
                  ),
          ),
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: _PostActionBarRow(
              ourVote: ourVote,
              isVoting: isVoting,
              isTogglingFavorite: isTogglingFavorite,
              upCount: upCount,
              downCount: downCount,
              favCount: favCount,
              isFavorited: isFavorited,
              onUpvote: onUpvote,
              onDownvote: onDownvote,
              onToggleFavorite: onToggleFavorite,
              leftHandedMode: leftHandedMode,
              onReverseSearch: onReverseSearch,
              onSaveToSet: onSaveToSet,
              onOpenFavoriters: onOpenFavoriters,
              onSetAsAvatar: onSetAsAvatar,
              attachKeys: attachKeys,
              wrapInWrap: false,
            ),
          ),
        ),
      ),
    );
  }
}

class _PostActionBarRow extends StatelessWidget {
  const _PostActionBarRow({
    required this.ourVote,
    required this.isVoting,
    required this.isTogglingFavorite,
    required this.upCount,
    required this.downCount,
    required this.favCount,
    required this.isFavorited,
    required this.onUpvote,
    required this.onDownvote,
    required this.onToggleFavorite,
    required this.leftHandedMode,
    this.onReverseSearch,
    this.onSaveToSet,
    this.onOpenFavoriters,
    this.onSetAsAvatar,
    this.attachKeys = true,
    this.wrapInWrap = true,
  });

  final int ourVote;
  final bool isVoting;
  final bool isTogglingFavorite;
  final int upCount;
  final int downCount;
  final int favCount;
  final bool isFavorited;
  final VoidCallback onUpvote;
  final VoidCallback onDownvote;
  final VoidCallback onToggleFavorite;
  final bool leftHandedMode;
  final VoidCallback? onReverseSearch;
  final VoidCallback? onSaveToSet;
  final VoidCallback? onOpenFavoriters;
  final VoidCallback? onSetAsAvatar;
  final bool attachKeys;
  final bool wrapInWrap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final heartColor = favoriteHeartColor(theme.brightness);

    final voteGroup = _ConnectedVotePillGroup(
      ourVote: ourVote,
      isVoting: isVoting,
      upCount: upCount,
      downCount: downCount,
      onUpvote: onUpvote,
      onDownvote: onDownvote,
      attachKeys: attachKeys,
    );

    final favoriteButton = ExpressiveSpringScale(
      scale: isFavorited ? 1.03 : 1.0,
      child: _ActionPillButton(
        key: attachKeys ? const ValueKey('post_favorite_button') : null,
        icon: isFavorited
            ? Icons.favorite_rounded
            : Icons.favorite_border_rounded,
        label: '$favCount',
        selected: isFavorited,
        selectedColor: heartColor.withValues(alpha: 0.18),
        selectedForeground: colors.onSurface,
        selectedIconColor: heartColor,
        onPressed: isTogglingFavorite ? null : onToggleFavorite,
        onLongPress: onOpenFavoriters,
        tooltip: isFavorited
            ? 'Remove favorite (hold for favoriters)'
            : 'Favorite (hold for favoriters)',
      ),
    );

    final trailingIconActions = <Widget>[
      if (onReverseSearch != null)
        _ActionPillButton(
          key: attachKeys ? const ValueKey('post_action_reverse_search') : null,
          icon: Icons.image_search_rounded,
          onPressed: onReverseSearch,
          tooltip: 'Reverse search',
        ),
      if (onSaveToSet != null)
        _ActionPillButton(
          key: attachKeys ? const ValueKey('post_action_save_to_set') : null,
          icon: Icons.playlist_add_rounded,
          onPressed: onSaveToSet,
          tooltip: 'Save to set',
        ),
      if (onOpenFavoriters != null)
        _ActionPillButton(
          key: attachKeys ? const ValueKey('post_action_favoriters') : null,
          icon: Icons.people_outline_rounded,
          onPressed: onOpenFavoriters,
          tooltip: 'Favoriters',
        ),
      if (onSetAsAvatar != null)
        _ActionPillButton(
          key: attachKeys ? const ValueKey('post_action_set_avatar') : null,
          icon: Icons.account_circle_outlined,
          onPressed: onSetAsAvatar,
          tooltip: 'Set as avatar',
        ),
    ];

    final orderedChildren = leftHandedMode
        ? <Widget>[
            ...trailingIconActions.reversed,
            favoriteButton,
            voteGroup,
          ]
        : <Widget>[
            voteGroup,
            favoriteButton,
            ...trailingIconActions,
          ];

    if (wrapInWrap) {
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: orderedChildren,
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < orderedChildren.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          orderedChildren[i],
        ],
      ],
    );
  }
}

class _ConnectedVotePillGroup extends StatelessWidget {
  const _ConnectedVotePillGroup({
    required this.ourVote,
    required this.isVoting,
    required this.upCount,
    required this.downCount,
    required this.onUpvote,
    required this.onDownvote,
    this.attachKeys = true,
  });

  final int ourVote;
  final bool isVoting;
  final int upCount;
  final int downCount;
  final VoidCallback onUpvote;
  final VoidCallback onDownvote;
  final bool attachKeys;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isUpvoted = ourVote > 0;
    final isDownvoted = ourVote < 0;

    return Material(
      color: colors.surfaceContainerHighest,
      shape: StadiumBorder(
        side: amoledHairlineBorderSide(context, alpha: 0.35),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Tooltip(
            message: 'Upvote',
            child: Material(
              key: attachKeys ? const ValueKey('post_upvote_button') : null,
              color: isUpvoted ? colors.primaryContainer : Colors.transparent,
              borderRadius: const BorderRadius.horizontal(
                left: Radius.circular(999),
                right: Radius.circular(8),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: isVoting ? null : onUpvote,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: 44,
                    minHeight: 44,
                  ),
                  child: Center(
                    widthFactor: 1.0,
                    heightFactor: 1.0,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.arrow_upward_rounded,
                            size: 18,
                            color: (isUpvoted
                                    ? colors.onPrimaryContainer
                                    : colors.onSurface)
                                .withValues(alpha: isVoting ? 0.45 : 1.0),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '$upCount',
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: (isUpvoted
                                      ? colors.onPrimaryContainer
                                      : colors.onSurface)
                                  .withValues(alpha: isVoting ? 0.45 : 1.0),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Container(
            width: 1,
            height: 20,
            color: colors.outlineVariant.withValues(alpha: 0.65),
          ),
          Tooltip(
            message: 'Downvote',
            child: Material(
              key: attachKeys ? const ValueKey('post_downvote_button') : null,
              color: isDownvoted ? colors.errorContainer : Colors.transparent,
              borderRadius: const BorderRadius.horizontal(
                left: Radius.circular(8),
                right: Radius.circular(999),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: isVoting ? null : onDownvote,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: 44,
                    minHeight: 44,
                  ),
                  child: Center(
                    widthFactor: 1.0,
                    heightFactor: 1.0,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.arrow_downward_rounded,
                            size: 18,
                            color: (isDownvoted
                                    ? colors.onErrorContainer
                                    : colors.onSurface)
                                .withValues(alpha: isVoting ? 0.45 : 1.0),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '$downCount',
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: (isDownvoted
                                      ? colors.onErrorContainer
                                      : colors.onSurface)
                                  .withValues(alpha: isVoting ? 0.45 : 1.0),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TagCategoryGroup extends StatefulWidget {
  const _TagCategoryGroup({
    super.key,
    required this.category,
    required this.tags,
    required this.accentColor,
    required this.onTagTap,
    this.onTagDoubleTap,
    required this.onTagLongPress,
  });

  final PostTagCategory category;
  final List<String> tags;
  final Color accentColor;
  final void Function(String tag) onTagTap;
  final void Function(String tag)? onTagDoubleTap;
  final void Function(String tag) onTagLongPress;

  @override
  State<_TagCategoryGroup> createState() => _TagCategoryGroupState();
}

class _TagCategoryGroupState extends State<_TagCategoryGroup> {
  static const int _collapseThreshold = 24;
  bool _expanded = false;

  bool get _isEmphasizedCategory => switch (widget.category) {
    PostTagCategory.artist ||
    PostTagCategory.copyright ||
    PostTagCategory.character ||
    PostTagCategory.species => true,
    _ => false,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final canCollapse = widget.tags.length > _collapseThreshold;
    final visibleTags = (!canCollapse || _expanded)
        ? widget.tags
        : widget.tags.take(_collapseThreshold).toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: widget.accentColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                widget.category.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: widget.accentColor,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 8),
            AppStatusPill(
              label: '${widget.tags.length}',
              tone: AppStatusTone.neutral,
            ),
          ],
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [
            for (final tag in visibleTags)
              _TagChip(
                key: ValueKey('tag_chip_$tag'),
                label: tag,
                accentColor: widget.accentColor,
                isEmphasized: _isEmphasizedCategory,
                onTap: () => widget.onTagTap(tag),
                onDoubleTap: widget.onTagDoubleTap != null
                    ? () => widget.onTagDoubleTap!(tag)
                    : null,
                onLongPress: () => widget.onTagLongPress(tag),
              ),
          ],
        ),
        if (canCollapse) ...[
          const SizedBox(height: 8),
          Material(
            color: colors.surfaceContainerHigh,
            shape: StadiumBorder(
              side: amoledHairlineBorderSide(context, alpha: 0.35),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                child: Text(
                  _expanded
                      ? 'Show fewer'
                      : 'Show all ${widget.tags.length} tags',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
