import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/cache/image_cache_service.dart';
import '../../data/discovery/discovery_api.dart';
import '../../data/posts/post_summary.dart';
import '../widgets/cached_post_image.dart';
import '../widgets/expressive_ui.dart';

/// Similarity source tab inside [SimilarPostsCarousel].
enum SimilarPostsTab {
  artist('By Artist'),
  tags('Similar Tags'),
  iqdb('Visual (IQDB)');

  const SimilarPostsTab(this.label);

  final String label;
}

/// Compact, lazy-loaded **"More like this"** carousel card for the bottom of
/// `PostDetailsPanel`.
///
/// To conserve e621/e926 API rate limits, no network requests are made until the
/// user expands the card or taps one of the similarity tabs (unless [autoLoad]
/// is set to `true`). Results for each tab are cached in memory per [postId].
class SimilarPostsCarousel extends StatefulWidget {
  const SimilarPostsCarousel({
    super.key,
    required this.postId,
    required this.account,
    required this.apiClient,
    required this.onOpenPost,
    this.discoveryApi,
    this.imageCache,
    this.autoLoad = false,
    this.limit = 20,
    this.iqdbScoreCutoff = 60,
    this.initialTab = SimilarPostsTab.artist,
  });

  final int postId;
  final SiteAccount account;
  final E621ApiClient apiClient;
  final void Function(PostSummary post, List<PostSummary> allMatches) onOpenPost;
  final DiscoveryApi? discoveryApi;
  final ImageCacheService? imageCache;

  /// When `true`, immediately expands and fetches [initialTab] on mount.
  /// Defaults to `false` to avoid unsolicited API calls while scrolling posts.
  final bool autoLoad;

  /// Maximum number of recommendations to request for artist/tag similarity.
  final int limit;

  /// Similarity threshold (`0..100`) sent when querying `Visual (IQDB)`.
  final int iqdbScoreCutoff;

  /// Initial tab loaded when the user expands via the header toggle or when
  /// [autoLoad] is enabled.
  final SimilarPostsTab initialTab;

  @override
  State<SimilarPostsCarousel> createState() => _SimilarPostsCarouselState();
}

class _SimilarPostsCarouselState extends State<SimilarPostsCarousel> {
  final Map<SimilarPostsTab, List<SimilarPostMatch>> _cache = {};
  final Map<SimilarPostsTab, String> _errors = {};
  final Set<SimilarPostsTab> _loadingTabs = {};
  final Map<SimilarPostsTab, CancelToken> _cancelTokens = {};

  late bool _isExpanded;
  late SimilarPostsTab _activeTab;

  DiscoveryApi get _api =>
      widget.discoveryApi ?? DiscoveryApi(widget.apiClient);

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab;
    _isExpanded = widget.autoLoad;
    if (widget.autoLoad) {
      _loadTab(_activeTab);
    }
  }

  @override
  void didUpdateWidget(covariant SimilarPostsCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final postChanged = oldWidget.postId != widget.postId;
    final hostChanged = oldWidget.account.host != widget.account.host;
    if (postChanged || hostChanged) {
      _cancelAllRequests();
      _cache.clear();
      _errors.clear();
      _loadingTabs.clear();
      _activeTab = widget.initialTab;
      _isExpanded = widget.autoLoad;
      if (widget.autoLoad) {
        _loadTab(_activeTab);
      }
    } else if (!oldWidget.autoLoad && widget.autoLoad && !_isExpanded) {
      _isExpanded = true;
      _loadTab(_activeTab);
    }
  }

  @override
  void dispose() {
    _cancelAllRequests();
    super.dispose();
  }

  void _cancelAllRequests() {
    for (final token in _cancelTokens.values) {
      if (!token.isCancelled) {
        token.cancel('SimilarPostsCarousel reset or disposed');
      }
    }
    _cancelTokens.clear();
  }

  void _toggleExpanded() {
    if (_isExpanded) {
      setState(() => _isExpanded = false);
      return;
    }
    setState(() => _isExpanded = true);
    _ensureTabLoaded(_activeTab);
  }

  void _selectTab(SimilarPostsTab tab) {
    setState(() {
      _isExpanded = true;
      _activeTab = tab;
    });
    _ensureTabLoaded(tab);
  }

  void _ensureTabLoaded(SimilarPostsTab tab) {
    if (_cache.containsKey(tab) || _loadingTabs.contains(tab)) return;
    _loadTab(tab);
  }

  Future<void> _loadTab(SimilarPostsTab tab, {bool force = false}) async {
    if (!force && (_cache.containsKey(tab) || _loadingTabs.contains(tab))) {
      return;
    }

    _cancelTokens[tab]?.cancel('Reloading similar tab');
    final token = CancelToken();
    _cancelTokens[tab] = token;

    final requestPostId = widget.postId;
    final requestHost = widget.account.host;

    setState(() {
      _loadingTabs.add(tab);
      _errors.remove(tab);
    });

    try {
      final List<SimilarPostMatch> rawMatches = switch (tab) {
        SimilarPostsTab.artist => await _api.fetchSimilarByArtist(
          account: widget.account,
          postId: requestPostId,
          limit: widget.limit,
          cancelToken: token,
        ),
        SimilarPostsTab.tags => await _api.fetchSimilarByTags(
          account: widget.account,
          postId: requestPostId,
          limit: widget.limit,
          cancelToken: token,
        ),
        SimilarPostsTab.iqdb => await _api.queryIqdb(
          account: widget.account,
          postId: requestPostId,
          scoreCutoff: widget.iqdbScoreCutoff,
          cancelToken: token,
        ),
      };

      if (!mounted ||
          token.isCancelled ||
          widget.postId != requestPostId ||
          widget.account.host != requestHost) {
        return;
      }

      // Exclude the currently viewed post itself and unapproved pending posts.
      final filtered = rawMatches
          .where(
            (match) =>
                match.post.id != requestPostId &&
                match.post.isVisibleInPublicFeed,
          )
          .toList(growable: false);

      setState(() {
        _loadingTabs.remove(tab);
        _cache[tab] = filtered;
        _errors.remove(tab);
      });
    } on ApiException catch (error) {
      if (error.isCancelled) return;
      if (!mounted ||
          widget.postId != requestPostId ||
          widget.account.host != requestHost) {
        return;
      }
      setState(() {
        _loadingTabs.remove(tab);
        if (error.statusCode == 404) {
          _cache[tab] = const [];
        } else {
          _errors[tab] = error.message;
        }
      });
    } catch (_) {
      if (!mounted ||
          widget.postId != requestPostId ||
          widget.account.host != requestHost) {
        return;
      }
      setState(() {
        _loadingTabs.remove(tab);
        _errors[tab] = 'Could not load similar posts. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Card(
      key: const ValueKey('similar_posts_carousel'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              key: const ValueKey('similar_posts_toggle'),
              borderRadius: BorderRadius.circular(8),
              onTap: _toggleExpanded,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Icon(
                        Icons.auto_awesome_outlined,
                        size: 18,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'More like this',
                          style: theme.textTheme.titleSmall,
                        ),
                      ),
                      if (!_isExpanded)
                        Text(
                          'Tap to load',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      const SizedBox(width: 4),
                      Icon(
                        _isExpanded
                            ? Icons.expand_less_rounded
                            : Icons.expand_more_rounded,
                        size: 20,
                        color: colors.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            ListingFilterChipStrip<SimilarPostsTab>.chips(
              key: const ValueKey('similar_posts_tabs'),
              chips: [
                for (final tab in SimilarPostsTab.values)
                  ChoiceChip(
                    label: Text(tab.label),
                    selected: _isExpanded && _activeTab == tab,
                    backgroundColor: colors.surfaceContainerHigh,
                    onSelected: (_) => _selectTab(tab),
                  ),
              ],
            ),
            if (_isExpanded) ...[
              const SizedBox(height: 12),
              _buildBody(theme, colors),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildBody(ThemeData theme, ColorScheme colors) {
    final isLoading = _loadingTabs.contains(_activeTab);
    final error = _errors[_activeTab];
    final matches = _cache[_activeTab];

    if (isLoading) {
      return const SizedBox(
        height: 124,
        child: Center(
          child: CircularProgressIndicator(
            key: ValueKey('similar_posts_loading'),
          ),
        ),
      );
    }

    if (error != null) {
      return ExpressiveBannerCard(
        key: const ValueKey('similar_posts_error'),
        tone: ExpressiveBannerTone.error,
        icon: Icons.error_outline_rounded,
        message: error,
        action: TextButton(
          key: const ValueKey('similar_posts_retry_button'),
          onPressed: () => _loadTab(_activeTab, force: true),
          child: const Text('Retry'),
        ),
      );
    }

    if (matches == null || matches.isEmpty) {
      return Padding(
        key: const ValueKey('similar_posts_empty'),
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(
          'No similar posts found for ${_activeTab.label.toLowerCase()}.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
          textAlign: TextAlign.center,
        ),
      );
    }

    final allPosts = matches.map((m) => m.post).toList(growable: false);
    final textScale = MediaQuery.textScalerOf(context).scale(11.0) / 11.0;
    final tileExtent = (124.0 * textScale.clamp(1.0, 1.35)).roundToDouble();

    return SizedBox(
      height: tileExtent,
      child: ListView.separated(
        key: ValueKey('similar_posts_list_${_activeTab.name}'),
        scrollDirection: Axis.horizontal,
        itemCount: matches.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final match = matches[index];
          return _SimilarPostTile(
            match: match,
            extent: tileExtent,
            showSimilarityBadge: _activeTab == SimilarPostsTab.iqdb,
            imageCache: widget.imageCache,
            onTap: () => widget.onOpenPost(match.post, allPosts),
          );
        },
      ),
    );
  }
}

class _SimilarPostTile extends StatelessWidget {
  const _SimilarPostTile({
    required this.match,
    required this.extent,
    required this.showSimilarityBadge,
    required this.imageCache,
    required this.onTap,
  });

  final SimilarPostMatch match;
  final double extent;
  final bool showSimilarityBadge;
  final ImageCacheService? imageCache;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final post = match.post;
    final thumbUrl = post.preferredThumbnailUrl;
    final similarity = showSimilarityBadge ? match.similarityPercent : null;

    final decodeWidth = (extent * MediaQuery.devicePixelRatioOf(context))
        .round()
        .clamp(160, 480);

    return SizedBox(
      width: extent,
      height: extent,
      child: Material(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('similar_post_card_${post.id}'),
          onTap: onTap,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (thumbUrl != null)
                CachedPostImage(
                  url: thumbUrl,
                  fit: BoxFit.cover,
                  cacheService: imageCache,
                  cacheWidth: decodeWidth,
                  errorBuilder: (_, _, _) => _ThumbnailFallback(post: post),
                )
              else
                _ThumbnailFallback(post: post),
              if (similarity != null)
                Positioned(
                  top: 8,
                  left: 8,
                  right: post.isAnimated ? 36 : 8,
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: AppStatusPill(
                      key: ValueKey('similar_post_similarity_${post.id}'),
                      label: '$similarity%',
                      tone: AppStatusTone.primary,
                      backgroundColor: colors.primaryContainer.withValues(
                        alpha: 0.92,
                      ),
                    ),
                  ),
                ),
              if (post.isAnimated)
                Positioned(
                  top: 8,
                  right: 8,
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.65),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      post.isVideo
                          ? Icons.play_arrow_rounded
                          : Icons.gif_rounded,
                      size: 14,
                      color: Colors.white,
                    ),
                  ),
                ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(8, 12, 8, 4),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.86),
                      ],
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Theme(
                          data: theme.copyWith(brightness: Brightness.dark),
                          child: AppRatingBadge(rating: post.rating),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              post.score >= 0
                                  ? Icons.arrow_upward_rounded
                                  : Icons.arrow_downward_rounded,
                              size: 12,
                              color: Colors.white,
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                '${post.score}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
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

class _ThumbnailFallback extends StatelessWidget {
  const _ThumbnailFallback({required this.post});

  final PostSummary post;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.image_outlined,
            size: 24,
            color: colors.onSurfaceVariant,
          ),
          const SizedBox(height: 4),
          Text(
            '#${post.id}',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
