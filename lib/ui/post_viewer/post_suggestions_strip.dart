import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/cache/image_cache_service.dart';
import '../../data/feed/feed_engine.dart';
import '../../data/posts/post_detail.dart';
import '../../data/posts/post_summary.dart';
import '../../data/settings/app_settings.dart';
import '../widgets/cached_post_image.dart';
import '../widgets/expressive_ui.dart';
import 'tag_category_colors.dart';

/// Function signature matching [FeedEngine.fetchPostSuggestions] so tests or
/// custom callers can supply an alternate loader.
typedef PostSuggestionsLoader =
    Future<List<PostSummary>> Function({
      required SiteAccount account,
      required PostSummary seedPost,
      PostDetail? seedDetail,
      Set<int> excludePostIds,
      int limit,
      CancelToken? cancelToken,
    });

/// Bounded in-memory LRU cache of suggested posts keyed by
/// `(accountId, seedPostId)` so swiping back and forth in `PostViewerScreen`
/// displays previously fetched suggestions immediately without re-querying.
class PostSuggestionsCache {
  PostSuggestionsCache({this.maxEntries = 48});

  final int maxEntries;
  final LinkedHashMap<(String, int), List<PostSummary>> _entries =
      LinkedHashMap<(String, int), List<PostSummary>>();

  bool contains(String accountId, int postId) =>
      _entries.containsKey((accountId, postId));

  List<PostSummary>? get(String accountId, int postId) {
    final key = (accountId, postId);
    final existing = _entries.remove(key);
    if (existing != null) {
      _entries[key] = existing;
    }
    return existing;
  }

  void put(String accountId, int postId, List<PostSummary> posts) {
    final key = (accountId, postId);
    _entries.remove(key);
    _entries[key] = List<PostSummary>.unmodifiable(posts);
    while (_entries.length > maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }

  void remove(String accountId, int postId) {
    _entries.remove((accountId, postId));
  }

  void clearForAccount(String accountId) {
    _entries.removeWhere((key, _) => key.$1 == accountId);
  }

  void clear() {
    _entries.clear();
  }
}

/// Horizontal algorithm-powered post suggestion strip rendered at the very
/// bottom of `PostViewerScreen`'s details scroll column.
///
/// Lazy-loads suggestions for the currently active post via
/// [FeedEngine.fetchPostSuggestions], caches results in memory keyed by
/// `(account.id, seedPost.id)` for instant swipe-back, cancels stale in-flight
/// requests on swipe/dispose, and quietly hides when empty or unavailable.
class PostSuggestionsStrip extends StatefulWidget {
  const PostSuggestionsStrip({
    super.key,
    required this.seedPost,
    this.seedDetail,
    required this.account,
    this.feedEngine,
    this.suggestionsLoader,
    required this.onOpenSuggestion,
    this.isActive = true,
    this.activationDelay = const Duration(milliseconds: 250),
    this.deferInitialFetch = false,
    this.excludePostIds = const {},
    this.limit = 16,
    this.cache,
    this.imageCache,
    this.gridResolution = ImageResolution.preview,
  });

  final PostSummary seedPost;
  final PostDetail? seedDetail;
  final SiteAccount? account;
  final FeedEngine? feedEngine;
  final PostSuggestionsLoader? suggestionsLoader;
  final void Function(List<PostSummary> suggestions, int index)
  onOpenSuggestion;
  final bool isActive;

  /// Delay waited after transitioning from inactive to active (or on initial
  /// mount when [deferInitialFetch] is `true`) before firing
  /// [FeedEngine.fetchPostSuggestions], cancelled immediately if the user
  /// swipes away.
  final Duration activationDelay;

  /// When `true`, also applies [activationDelay] to the initial active mount
  /// (used by `PostViewerScreen` after horizontal swipes).
  final bool deferInitialFetch;
  final Set<int> excludePostIds;
  final int limit;
  final PostSuggestionsCache? cache;
  final ImageCacheService? imageCache;
  final ImageResolution gridResolution;

  @override
  State<PostSuggestionsStrip> createState() => _PostSuggestionsStripState();
}

class _PostSuggestionsStripState extends State<PostSuggestionsStrip> {
  static const int _skeletonCount = 4;

  late final PostSuggestionsCache _cache;
  List<PostSummary>? _suggestions;
  bool _isLoading = false;
  String? _errorMessage;
  Timer? _activationTimer;
  CancelToken? _cancelToken;
  int _requestGeneration = 0;
  bool _fetchedWithDetail = false;

  bool get _canFetch =>
      widget.account != null &&
      (widget.suggestionsLoader != null || widget.feedEngine != null);

  @override
  void initState() {
    super.initState();
    _cache = widget.cache ?? PostSuggestionsCache();
    _syncForCurrentPost(
      allowFetch: widget.isActive,
      fromInitState: true,
      deferFetch: widget.deferInitialFetch,
    );
  }

  @override
  void didUpdateWidget(covariant PostSuggestionsStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    final seedChanged = oldWidget.seedPost.id != widget.seedPost.id;
    final accountChanged =
        oldWidget.account?.id != widget.account?.id ||
        oldWidget.account?.host != widget.account?.host;
    final sourceChanged =
        oldWidget.feedEngine != widget.feedEngine ||
        oldWidget.suggestionsLoader != widget.suggestionsLoader;

    final becameActive = !oldWidget.isActive && widget.isActive;
    if (seedChanged || accountChanged || sourceChanged) {
      _cancelInFlight();
      _fetchedWithDetail = false;
      _syncForCurrentPost(
        allowFetch: widget.isActive,
        deferFetch: widget.deferInitialFetch || becameActive,
      );
      return;
    }

    if (!oldWidget.isActive && widget.isActive) {
      if (_suggestions == null && !_isLoading && _errorMessage == null) {
        _syncForCurrentPost(allowFetch: true, deferFetch: true);
      }
      return;
    }

    if (oldWidget.isActive && !widget.isActive) {
      _cancelInFlight();
      if (_isLoading) {
        setState(() => _isLoading = false);
      }
      return;
    }

    final detailJustArrived =
        oldWidget.seedDetail == null && widget.seedDetail != null;
    if (widget.isActive &&
        detailJustArrived &&
        !_fetchedWithDetail &&
        !_isLoading &&
        _activationTimer == null &&
        (_suggestions == null || _suggestions!.isEmpty)) {
      unawaited(_fetchSuggestions(forceRefresh: false));
    }
  }

  @override
  void dispose() {
    _cancelInFlight();
    super.dispose();
  }

  void _cancelInFlight() {
    _activationTimer?.cancel();
    _activationTimer = null;
    final token = _cancelToken;
    _cancelToken = null;
    if (token != null && !token.isCancelled) {
      token.cancel('PostSuggestionsStrip post changed or inactive');
    }
  }

  void _scheduleDeferredFetch() {
    _activationTimer?.cancel();
    _activationTimer = Timer(widget.activationDelay, () {
      _activationTimer = null;
      if (!mounted || !widget.isActive || !_canFetch) return;
      if (_suggestions != null || _isLoading) return;
      unawaited(_fetchSuggestions(forceRefresh: false));
    });
  }

  void _syncForCurrentPost({
    required bool allowFetch,
    bool fromInitState = false,
    bool deferFetch = false,
  }) {
    _activationTimer?.cancel();
    _activationTimer = null;

    if (!_canFetch) {
      if (fromInitState) {
        _suggestions = null;
        _isLoading = false;
        _errorMessage = null;
      } else {
        setState(() {
          _suggestions = null;
          _isLoading = false;
          _errorMessage = null;
        });
      }
      return;
    }

    final account = widget.account!;
    final cached = _cache.get(account.id, widget.seedPost.id);
    if (cached != null) {
      final hasDetail =
          widget.seedDetail != null || widget.seedPost.preloadedDetail != null;
      if (fromInitState) {
        _suggestions = cached;
        _isLoading = false;
        _errorMessage = null;
        _fetchedWithDetail = hasDetail;
      } else {
        setState(() {
          _suggestions = cached;
          _isLoading = false;
          _errorMessage = null;
          _fetchedWithDetail = hasDetail;
        });
      }
      return;
    }

    final shouldDefer =
        allowFetch && deferFetch && widget.activationDelay > Duration.zero;
    final startLoadingImmediately = allowFetch && !shouldDefer;

    if (fromInitState) {
      _suggestions = null;
      _errorMessage = null;
      _isLoading = startLoadingImmediately;
    } else {
      setState(() {
        _suggestions = null;
        _errorMessage = null;
        _isLoading = startLoadingImmediately;
      });
    }

    if (shouldDefer) {
      _scheduleDeferredFetch();
    } else if (startLoadingImmediately) {
      unawaited(_fetchSuggestions(forceRefresh: false, alreadyMarkedLoading: true));
    }
  }

  Future<void> _fetchSuggestions({
    required bool forceRefresh,
    bool alreadyMarkedLoading = false,
  }) async {
    if (!_canFetch) return;
    final account = widget.account!;
    final seedPost = widget.seedPost;
    final seedDetail = widget.seedDetail ?? seedPost.preloadedDetail;

    _cancelInFlight();
    if (forceRefresh) {
      _cache.remove(account.id, seedPost.id);
      widget.feedEngine?.invalidateProfileCache(account.id);
    }

    final token = CancelToken();
    _cancelToken = token;
    final generation = ++_requestGeneration;

    if (!alreadyMarkedLoading && mounted) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    }

    try {
      final loader =
          widget.suggestionsLoader ?? widget.feedEngine!.fetchPostSuggestions;
      final exclude = <int>{...widget.excludePostIds, seedPost.id};
      final rawResults = await loader(
        account: account,
        seedPost: seedPost,
        seedDetail: seedDetail,
        excludePostIds: exclude,
        limit: widget.limit,
        cancelToken: token,
      );

      if (!mounted ||
          token.isCancelled ||
          generation != _requestGeneration ||
          widget.seedPost.id != seedPost.id ||
          widget.account?.id != account.id) {
        return;
      }

      final seenIds = <int>{seedPost.id};
      final filtered = <PostSummary>[];
      for (final post in rawResults) {
        if (seenIds.add(post.id) && post.isVisibleInPublicFeed) {
          filtered.add(post);
        }
      }

      if (filtered.isNotEmpty || seedDetail != null) {
        _cache.put(account.id, seedPost.id, filtered);
      }

      setState(() {
        _isLoading = false;
        _suggestions = filtered;
        _errorMessage = null;
        _fetchedWithDetail = seedDetail != null;
      });
    } on DioException catch (error) {
      if (error.type == DioExceptionType.cancel || token.isCancelled) return;
      _handleFetchError(generation, seedPost.id, account.id);
    } on ApiException catch (error) {
      if (error.isCancelled || token.isCancelled) return;
      _handleFetchError(generation, seedPost.id, account.id);
    } catch (_) {
      if (token.isCancelled) return;
      _handleFetchError(generation, seedPost.id, account.id);
    }
  }

  void _handleFetchError(int generation, int seedPostId, String accountId) {
    if (!mounted ||
        generation != _requestGeneration ||
        widget.seedPost.id != seedPostId ||
        widget.account?.id != accountId) {
      return;
    }
    setState(() {
      _isLoading = false;
      _errorMessage = 'Could not load suggestions.';
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_canFetch) {
      return const SizedBox.shrink();
    }

    final suggestions = _suggestions;
    final hasResults = suggestions != null && suggestions.isNotEmpty;
    if (!_isLoading && _errorMessage == null && !hasResults) {
      return const SizedBox.shrink();
    }

    final textScale = math.max(
      1.0,
      MediaQuery.textScalerOf(context).scale(11.0) / 11.0,
    );
    final extraScale = (textScale - 1.0).clamp(0.0, 1.5);
    final stripHeight = (176.0 + extraScale * 48.0).roundToDouble();
    final cardWidth = (132.0 + extraScale * 56.0).roundToDouble();

    return RepaintBoundary(
      child: Column(
        key: const ValueKey('post_suggestions_strip'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
        AppSectionHeader(
          padding: const EdgeInsets.fromLTRB(16, 0, 4, 8),
          icon: Icons.auto_awesome_outlined,
          title: 'Suggested for you',
          trailing: IconButton(
            key: const ValueKey('post_suggestions_refresh_button'),
            tooltip: 'Refresh suggestions',
            onPressed: _isLoading
                ? null
                : () => _fetchSuggestions(forceRefresh: true),
            icon: _isLoading && hasResults
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded, size: 20),
          ),
        ),
        if (_isLoading && !hasResults)
          SizedBox(
            height: stripHeight,
            child: ListView.separated(
              key: const ValueKey('post_suggestions_loading'),
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: _skeletonCount,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, index) => _SuggestionSkeletonCard(
                key: ValueKey('post_suggestion_skeleton_$index'),
                width: cardWidth,
                height: stripHeight,
              ),
            ),
          )
        else if (_errorMessage != null && !hasResults)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: ExpressiveBannerCard(
              key: const ValueKey('post_suggestions_error'),
              tone: ExpressiveBannerTone.error,
              message: _errorMessage!,
              action: TextButton(
                key: const ValueKey('post_suggestions_retry_button'),
                onPressed: () => _fetchSuggestions(forceRefresh: true),
                child: const Text('Retry'),
              ),
            ),
          )
        else if (hasResults)
          SizedBox(
            height: stripHeight,
            child: ListView.separated(
              key: const ValueKey('post_suggestions_list'),
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: suggestions.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final post = suggestions[index];
                return _SuggestionPostCard(
                  post: post,
                  width: cardWidth,
                  height: stripHeight,
                  gridResolution: widget.gridResolution,
                  imageCache: widget.imageCache,
                  onTap: () => widget.onOpenSuggestion(suggestions, index),
                );
              },
            ),
          ),
      ],
      ),
    );
  }
}

class _SuggestionPostCard extends StatelessWidget {
  const _SuggestionPostCard({
    required this.post,
    required this.width,
    required this.height,
    required this.gridResolution,
    required this.imageCache,
    required this.onTap,
  });

  final PostSummary post;
  final double width;
  final double height;
  final ImageResolution gridResolution;
  final ImageCacheService? imageCache;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isAmoled = isAmoledDarkTheme(context);
    final thumbUrl =
        post.thumbnailUrlFor(gridResolution) ?? post.preferredThumbnailUrl;
    final decodeWidth = (width * MediaQuery.devicePixelRatioOf(context))
        .round()
        .clamp(160, 480);

    final borderSide = isAmoled
        ? amoledHairlineBorderSide(context)
        : BorderSide(color: colors.outlineVariant.withValues(alpha: 0.35));

    return SizedBox(
      width: width,
      height: height,
      child: Material(
        color: colors.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: borderSide,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('post_suggestion_card_${post.id}'),
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (thumbUrl != null)
                      CachedPostImage(
                        url: thumbUrl,
                        placeholderUrl: post.preferredThumbnailUrl,
                        fit: BoxFit.cover,
                        cacheService: imageCache,
                        cacheWidth: decodeWidth,
                        errorBuilder: (_, _, _) =>
                            _SuggestionThumbnailFallback(post: post),
                      )
                    else
                      _SuggestionThumbnailFallback(post: post),
                    Positioned(
                      top: 8,
                      left: 8,
                      right: 8,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Flexible(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: colors.surface.withValues(alpha: 0.88),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: AppRatingBadge(
                                rating: post.rating,
                                compact: true,
                              ),
                            ),
                          ),
                          if (post.isAnimated) ...[
                            const SizedBox(width: 4),
                            Flexible(
                              child: _SuggestionMediaPill(
                                key: ValueKey(
                                  'post_suggestion_media_pill_${post.id}',
                                ),
                                isVideo: post.isVideo,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              ColoredBox(
                color: colors.surfaceContainerHigh,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              post.score >= 0
                                  ? Icons.arrow_upward_rounded
                                  : Icons.arrow_downward_rounded,
                              size: 14,
                              color: post.score >= 0
                                  ? colors.primary
                                  : colors.error,
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                '${post.score}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: colors.onSurface,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              post.isFavorited
                                  ? Icons.favorite_rounded
                                  : Icons.favorite_border_rounded,
                              size: 14,
                              color: post.isFavorited
                                  ? favoriteHeartColor(theme.brightness)
                                  : colors.onSurfaceVariant,
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                '${post.favCount}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: colors.onSurfaceVariant,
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

class _SuggestionMediaPill extends StatelessWidget {
  const _SuggestionMediaPill({super.key, required this.isVideo});

  final bool isVideo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.inverseSurface.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Text(
          isVideo ? 'VID' : 'GIF',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelSmall?.copyWith(
            color: colors.onInverseSurface,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class _SuggestionThumbnailFallback extends StatelessWidget {
  const _SuggestionThumbnailFallback({required this.post});

  final PostSummary post;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ColoredBox(
      color: colors.surfaceContainerHighest,
      child: Center(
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
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SuggestionSkeletonCard extends StatelessWidget {
  const _SuggestionSkeletonCard({
    super.key,
    required this.width,
    required this.height,
  });

  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final isAmoled = isAmoledDarkTheme(context);
    final borderSide = isAmoled
        ? amoledHairlineBorderSide(context)
        : BorderSide(color: colors.outlineVariant.withValues(alpha: 0.25));

    return SizedBox(
      width: width,
      height: height,
      child: Material(
        color: colors.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: borderSide,
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ColoredBox(
                color: colors.surfaceContainerHigh,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const SizedBox(width: 24, height: 20),
                    ),
                  ),
                ),
              ),
            ),
            ColoredBox(
              color: colors.surfaceContainerHighest,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: const SizedBox(width: 36, height: 12),
                    ),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: const SizedBox(width: 32, height: 12),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
