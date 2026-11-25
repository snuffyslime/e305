import 'dart:collection';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/cache/image_cache_service.dart';
import '../../data/posts/post_summary.dart';
import '../post_viewer/tag_category_colors.dart';
import '../widgets/cached_post_image.dart';
import '../widgets/expressive_ui.dart';

/// Maximum number of horizontal preview thumbnails rendered per pool or set
/// card in listing screens.
const int kCollectionPreviewMaxPosts = 8;

/// Account-scoped, bounded in-memory LRU cache of preview [PostSummary] items
/// used by `PoolsScreen` and `SetsScreen` so scrolling and revisiting pages
/// avoids duplicate `GET /posts.json` requests and respects e621 rate limits.
class CollectionPreviewPostCache {
  CollectionPreviewPostCache({this.maxEntries = 600});

  final int maxEntries;

  String? _accountKey;
  final LinkedHashMap<int, PostSummary> _postsById =
      LinkedHashMap<int, PostSummary>();
  final Set<int> _unavailableIds = <int>{};

  static String _signatureFor(SiteAccount account) =>
      '${account.id}|${account.host}|${account.isAnonymous}|${account.username ?? ''}';

  /// Returns up to [maxCount] unique positive post IDs from [postIds] in their
  /// canonical order.
  static List<int> samplePreviewIds(
    List<int> postIds, {
    int maxCount = kCollectionPreviewMaxPosts,
  }) {
    if (postIds.isEmpty || maxCount <= 0) return const [];
    final sampled = <int>[];
    final seen = <int>{};
    for (final id in postIds) {
      if (id > 0 && seen.add(id)) {
        sampled.add(id);
        if (sampled.length >= maxCount) break;
      }
    }
    return sampled;
  }

  void _ensureAccount(SiteAccount account) {
    final key = _signatureFor(account);
    if (_accountKey != key) {
      _accountKey = key;
      _postsById.clear();
      _unavailableIds.clear();
    }
  }

  /// Clears all cached preview posts and unavailable markers.
  void clear() {
    _postsById.clear();
    _unavailableIds.clear();
  }

  /// Returns the cached [PostSummary] for [postId] under [account], or `null`.
  PostSummary? getCached(SiteAccount account, int postId) {
    _ensureAccount(account);
    final existing = _postsById.remove(postId);
    if (existing != null) {
      _postsById[postId] = existing;
    }
    return existing;
  }

  /// Batch-fetches any uncached [ids] via [E621ApiClient.fetchPostsByIds],
  /// caches visible results in memory, and returns a map of visible posts by ID.
  Future<Map<int, PostSummary>> fetchAndCachePosts({
    required E621ApiClient apiClient,
    required SiteAccount account,
    required Iterable<int> ids,
    CancelToken? cancelToken,
  }) async {
    _ensureAccount(account);

    final uniqueIds = <int>[];
    final seen = <int>{};
    for (final id in ids) {
      if (id > 0 && seen.add(id)) {
        uniqueIds.add(id);
      }
    }
    if (uniqueIds.isEmpty) return const {};

    final missingIds = <int>[
      for (final id in uniqueIds)
        if (!_postsById.containsKey(id) && !_unavailableIds.contains(id)) id,
    ];

    if (missingIds.isNotEmpty) {
      final fetched = await apiClient.fetchPostsByIds(
        account: account,
        ids: missingIds,
        cancelToken: cancelToken,
      );
      if (cancelToken?.isCancelled == true) {
        return const {};
      }
      final visibleFetched = <int, PostSummary>{};
      for (final post in fetched) {
        if (post.id > 0 && post.isVisibleInPublicFeed) {
          visibleFetched[post.id] = post;
        }
      }
      for (final id in missingIds) {
        final post = visibleFetched[id];
        if (post != null) {
          _put(id, post);
        } else {
          _unavailableIds.add(id);
        }
      }
    }

    final result = <int, PostSummary>{};
    for (final id in uniqueIds) {
      final post = _postsById[id];
      if (post != null) {
        result[id] = post;
      }
    }
    return result;
  }

  void _put(int id, PostSummary post) {
    _unavailableIds.remove(id);
    _postsById.remove(id);
    _postsById[id] = post;
    while (_postsById.length > maxEntries) {
      _postsById.remove(_postsById.keys.first);
    }
  }
}

/// Reusable Material 3 Expressive horizontal strip of rounded (`12dp`) post
/// thumbnail previews used inside `PoolsScreen` and `SetsScreen` cards.
///
/// Renders:
/// - Loading skeleton placeholders while [isLoading] is `true` and [posts] is
///   empty.
/// - A compact tonal fallback when [posts] is empty and [showEmptyFallback] is
///   `true`.
/// - A horizontally scrollable `ListView.separated` of [CachedPostImage] tiles
///   with compact WCAG AA rating badges and video/GIF indicators.
class CollectionPreviewStrip extends StatelessWidget {
  const CollectionPreviewStrip({
    super.key,
    required this.posts,
    this.isLoading = false,
    this.expectedCount = 0,
    this.itemWidth = 84,
    this.itemHeight = 88,
    this.emptyLabel = 'No preview posts available',
    this.showEmptyFallback = true,
    this.heroTagPrefix,
    this.imageCacheService,
    this.onTapPost,
    this.stripKey,
    this.itemKeyPrefix,
  });

  final List<PostSummary> posts;
  final bool isLoading;
  final int expectedCount;
  final double itemWidth;
  final double itemHeight;
  final String emptyLabel;
  final bool showEmptyFallback;
  final String? heroTagPrefix;
  final ImageCacheService? imageCacheService;
  final void Function(PostSummary post, int index)? onTapPost;
  final Key? stripKey;
  final String? itemKeyPrefix;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final tileBorder = isAmoledDarkTheme(context)
        ? amoledHairlineBorderSide(context)
        : BorderSide(color: colors.outlineVariant.withValues(alpha: 0.35));

    if (isLoading && posts.isEmpty) {
      final skeletonCount = expectedCount > 0
          ? expectedCount.clamp(1, kCollectionPreviewMaxPosts)
          : 4;
      return SizedBox(
        height: itemHeight,
        child: ListView.separated(
          key: stripKey,
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          padding: EdgeInsets.zero,
          itemCount: skeletonCount,
          separatorBuilder: (_, _) => const SizedBox(width: 8),
          itemBuilder: (context, index) => Container(
            key: ValueKey('${itemKeyPrefix ?? 'collection_preview'}_skeleton_$index'),
            width: itemWidth,
            height: itemHeight,
            decoration: BoxDecoration(
              color: colors.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(12),
              border: Border.fromBorderSide(tileBorder),
            ),
            alignment: Alignment.center,
            child: Icon(
              Icons.image_outlined,
              size: 20,
              color: colors.onSurfaceVariant.withValues(alpha: 0.5),
            ),
          ),
        ),
      );
    }

    if (posts.isEmpty) {
      if (!showEmptyFallback) return const SizedBox.shrink();
      return Container(
        key: stripKey,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: colors.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(12),
          border: Border.fromBorderSide(tileBorder),
        ),
        child: Row(
          children: [
            Icon(
              Icons.collections_outlined,
              size: 18,
              color: colors.onSurfaceVariant,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                emptyLabel,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final dpr = MediaQuery.devicePixelRatioOf(context);
    final decodeWidth = (itemWidth * dpr).round().clamp(128, 320);

    return SizedBox(
      height: itemHeight,
      child: ListView.separated(
        key: stripKey,
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        padding: EdgeInsets.zero,
        itemCount: posts.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final post = posts[index];
          final thumbUrl =
              post.preferredThumbnailUrl ?? post.sampleUrl ?? post.fileUrl;
          final ratingColors = ratingSolidBadgeColors(post.rating);
          final ratingCode = _ratingCode(post.rating);
          final isGif = post.isAnimated && !post.isVideo;

          Widget media;
          if (thumbUrl != null) {
            final image = CachedPostImage(
              url: thumbUrl,
              fit: BoxFit.cover,
              cacheWidth: decodeWidth,
              cacheService: imageCacheService,
            );
            if (heroTagPrefix != null && !post.isVideo && !post.isSwf) {
              media = Hero(
                tag: '${heroTagPrefix}_post_${post.id}',
                createRectTween: (b, e) =>
                    MaterialRectArcTween(begin: b, end: e),
                child: image,
              );
            } else {
              media = image;
            }
          } else {
            media = Center(
              child: Icon(
                Icons.image_outlined,
                color: colors.onSurfaceVariant,
              ),
            );
          }

          return SizedBox(
            width: itemWidth,
            height: itemHeight,
            child: Material(
              color: colors.surfaceContainerHighest,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: tileBorder,
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: ValueKey(
                  '${itemKeyPrefix ?? 'collection_preview_post'}_${post.id}',
                ),
                onTap: onTapPost == null ? null : () => onTapPost!(post, index),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    media,
                    Positioned(
                      left: 4,
                      bottom: 4,
                      child: IgnorePointer(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: ratingColors.background,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            ratingCode,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: ratingColors.foreground,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (post.isVideo)
                      Positioned(
                        right: 4,
                        top: 4,
                        child: IgnorePointer(
                          child: Container(
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              color: colors.inverseSurface.withValues(
                                alpha: 0.88,
                              ),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(
                              Icons.play_arrow_rounded,
                              size: 16,
                              color: colors.onInverseSurface,
                            ),
                          ),
                        ),
                      )
                    else if (isGif)
                      Positioned(
                        right: 4,
                        top: 4,
                        child: IgnorePointer(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: colors.inverseSurface.withValues(
                                alpha: 0.88,
                              ),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              'GIF',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.onInverseSurface,
                                fontWeight: FontWeight.w700,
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
        },
      ),
    );
  }

  static String _ratingCode(String rating) {
    final normalized = rating.trim().toLowerCase();
    if (normalized.isEmpty) return '?';
    return switch (normalized[0]) {
      's' => 'S',
      'q' => 'Q',
      'e' => 'E',
      _ => normalized[0].toUpperCase(),
    };
  }
}
