import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:video_player/video_player.dart';

import '../../data/api/e621_api_client.dart';
import '../../data/posts/post_summary.dart';
import '../../data/settings/app_settings.dart';
import '../post_viewer/post_video_player.dart';
import '../post_viewer/tag_category_colors.dart';
import '../widgets/cached_post_image.dart';
import '../widgets/expressive_ui.dart';
import '../widgets/glow_shimmer.dart';

/// Coordinates active muted grid video decoders so scrolling through video-heavy
/// feeds stays smooth and never exhausts mobile hardware video decoders.
class _GridVideoDecoderPool {
  static const int maxActive = 3;
  static final Set<Object> _activeTokens = {};
  static final List<VoidCallback> _waiters = [];

  static bool tryAcquire(Object token) {
    if (_activeTokens.contains(token)) return true;
    if (_activeTokens.length >= maxActive) return false;
    _activeTokens.add(token);
    return true;
  }

  static void waitForSlot(VoidCallback onSlotAvailable) {
    if (!_waiters.contains(onSlotAvailable)) {
      _waiters.add(onSlotAvailable);
    }
  }

  static void cancelWait(VoidCallback onSlotAvailable) {
    _waiters.remove(onSlotAvailable);
  }

  static void release(Object token) {
    if (!_activeTokens.remove(token)) return;
    while (_activeTokens.length < maxActive && _waiters.isNotEmpty) {
      final next = _waiters.removeAt(0);
      next();
    }
  }
}

/// Controls metadata pill compactness on [PostGridTile] based on column width.
enum TileBadgeDensity { standard, compact, minimal }

/// Displays one post thumbnail in its natural aspect ratio (clamped for
/// extreme dimensions) inside the masonry grid.
class PostGridTile extends StatefulWidget {
  const PostGridTile({
    super.key,
    required this.post,
    required this.onTap,
    this.onLongPress,
    this.onDoubleTap,
    this.isSelectionMode = false,
    this.isSelected = false,
    this.resolution = ImageResolution.preview,
    this.cacheWidth,
    this.forceSquare = false,
    this.isBlurredByBlacklist = false,
    this.isDimmedViewed = false,
    this.showNewBadge = false,
    this.animateVideo = false,
    this.borderRadius = 6.0,
    this.badgeDensity = TileBadgeDensity.standard,
    this.heroTag,
    this.gridVideoPreviewBuilder,
    this.feedReasonTags = const [],
    this.onDismissFromFeed,
  });

  final PostSummary post;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onDoubleTap;
  final bool isSelectionMode;
  final bool isSelected;
  final ImageResolution resolution;
  final int? cacheWidth;
  final bool forceSquare;
  final bool isBlurredByBlacklist;
  final bool isDimmedViewed;
  final bool showNewBadge;
  final bool animateVideo;
  final double borderRadius;
  final TileBadgeDensity badgeDensity;
  final Object? heroTag;
  final Widget Function(BuildContext context, PostSummary post, String url)?
  gridVideoPreviewBuilder;
  final List<String> feedReasonTags;
  final VoidCallback? onDismissFromFeed;

  @override
  State<PostGridTile> createState() => _PostGridTileState();
}

class _PostGridTileState extends State<PostGridTile> {
  /// Snappy double-tap window (faster than Flutter's default 300ms
  /// `kDoubleTapTimeout`) so tapping a post to open Post View feels immediate
  /// while double-tap actions still work reliably.
  static const Duration _fastDoubleTapWindow = Duration(milliseconds: 165);

  Timer? _doubleTapTimer;

  bool get _hasActiveDoubleTap =>
      !widget.isSelectionMode && widget.onDoubleTap != null;

  void _cancelPendingTap() {
    _doubleTapTimer?.cancel();
    _doubleTapTimer = null;
  }

  void _handleTap() {
    if (!_hasActiveDoubleTap) {
      _cancelPendingTap();
      widget.onTap();
      return;
    }
    if (_doubleTapTimer != null) {
      _cancelPendingTap();
      widget.onDoubleTap!();
      return;
    }
    _doubleTapTimer = Timer(_fastDoubleTapWindow, () {
      _doubleTapTimer = null;
      if (mounted) {
        widget.onTap();
      }
    });
  }

  @override
  void didUpdateWidget(covariant PostGridTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_hasActiveDoubleTap || oldWidget.post.id != widget.post.id) {
      _cancelPendingTap();
    }
  }

  @override
  void dispose() {
    _cancelPendingTap();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final post = widget.post;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final thumbUrl = post.thumbnailUrlFor(widget.resolution);
    final videoPreviewUrl =
        (widget.animateVideo && post.isVideo && !widget.isBlurredByBlacklist)
        ? post.gridVideoPreviewUrl
        : null;

    Widget buildThumbnail(String url) {
      Widget image = Image(
        image: CachedPostImage.providerFor(
          url,
          cacheWidth: widget.cacheWidth,
        ),
        fit: BoxFit.cover,
        alignment: Alignment.center,
        gaplessPlayback: true,
        color: widget.isDimmedViewed
            ? Colors.white.withValues(alpha: 0.55)
            : null,
        colorBlendMode: widget.isDimmedViewed ? BlendMode.modulate : null,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (wasSynchronouslyLoaded) return child;
          if (frame == null) {
            return ExpressiveImageGlowPlaceholder(
              phaseOffset: (post.id % 11) * 0.08,
            );
          }
          return _TileFadeIn(child: child);
        },
        errorBuilder: (_, _, _) => _PlaceholderArt(isSwf: post.isSwf),
      );
      if (widget.isBlurredByBlacklist) {
        image = ImageFiltered(
          imageFilter: ImageFilter.blur(
            sigmaX: 14,
            sigmaY: 14,
            tileMode: TileMode.clamp,
          ),
          child: image,
        );
      } else if (widget.heroTag != null) {
        final radius = widget.borderRadius;
        final heroImage = Image(
          image: CachedPostImage.providerFor(
            url,
            cacheWidth: widget.cacheWidth,
          ),
          fit: BoxFit.cover,
          alignment: Alignment.center,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => _PlaceholderArt(isSwf: post.isSwf),
        );
        image = Hero(
          tag: widget.heroTag!,
          flightShuttleBuilder:
              (
                flightContext,
                animation,
                flightDirection,
                fromHeroContext,
                toHeroContext,
              ) {
                return AnimatedBuilder(
                  animation: animation,
                  builder: (context, _) {
                    final r = radius * (1.0 - animation.value);
                    return ClipRRect(
                      borderRadius: BorderRadius.circular(r),
                      child: heroImage,
                    );
                  },
                );
              },
          child: image,
        );
      }
      return image;
    }

    Widget buildVideoPreview(String url) {
      final child = widget.gridVideoPreviewBuilder != null
          ? widget.gridVideoPreviewBuilder!(context, post, url)
          : _GridMutedVideoPreview(
              key: ValueKey('grid_video_preview_${post.id}'),
              url: url,
            );
      if (widget.isDimmedViewed) {
        return Opacity(opacity: 0.55, child: child);
      }
      return child;
    }

    final tileRadius = BorderRadius.circular(widget.borderRadius);

    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: tileRadius),
      clipBehavior: Clip.antiAlias,
      color: colors.surfaceContainerHighest,
      child: AspectRatio(
        aspectRatio: widget.forceSquare ? 1.0 : post.displayAspectRatio,
        child: InkWell(
          borderRadius: tileRadius,
          onTap: _handleTap,
          onLongPress: widget.onLongPress,
          child: LayoutBuilder(
            builder: (context, tileConstraints) {
              final rawTextScale =
                  MediaQuery.textScalerOf(context).scale(11.0) / 11.0;
              final badgeTextScale = rawTextScale.clamp(1.0, 1.25);
              final isUltraShort =
                  tileConstraints.maxHeight < 56.0 * badgeTextScale;
              final isCompactHeight =
                  tileConstraints.maxHeight < 88.0 * badgeTextScale;
              final isMediaPost = post.isAnimated || post.isSwf;
              final hasTopRightBadge = isMediaPost || widget.showNewBadge;
              final reserveBottomRightBlacklist =
                  !isUltraShort &&
                  widget.isBlurredByBlacklist &&
                  hasTopRightBadge &&
                  isCompactHeight;
              final hasFeedMore =
                  !isUltraShort &&
                  !widget.isSelectionMode &&
                  !widget.isBlurredByBlacklist &&
                  widget.onDismissFromFeed != null;
              final statsRightInset = hasFeedMore
                  ? 48.0
                  : (reserveBottomRightBlacklist ? 36.0 : 4.0);
              final statsAvailableWidth = math.max(
                0.0,
                tileConstraints.maxWidth - 4.0 - statsRightInset,
              );
              final showUltraShortNew =
                  widget.showNewBadge && !widget.isBlurredByBlacklist;
              final showUltraShortMedia =
                  isMediaPost &&
                  !widget.isBlurredByBlacklist &&
                  (!showUltraShortNew || tileConstraints.maxWidth >= 156.0);
              final ultraShortStatsWidth = math.max(
                0.0,
                tileConstraints.maxWidth -
                    8.0 -
                    (widget.isSelectionMode ? 28.0 : 0.0) -
                    (showUltraShortNew ? 48.0 : 0.0) -
                    (showUltraShortMedia ? 68.0 : 0.0),
              );
              final Widget? mediaPill = isMediaPost
                  ? _OverlayPill(
                      key: ValueKey('post_tile_media_badge_${post.id}'),
                      label: _mediaBadgeLabel(post),
                      icon: post.isVideo
                          ? Icons.play_arrow_rounded
                          : post.isSwf
                          ? Icons.bolt_rounded
                          : Icons.gif,
                      density: widget.badgeDensity,
                    )
                  : null;
              final Widget? newPill = widget.showNewBadge
                  ? _NewPostPill(
                      postId: post.id,
                      density: widget.badgeDensity,
                    )
                  : null;
              return MediaQuery.withClampedTextScaling(
                minScaleFactor: 1.0,
                maxScaleFactor: 1.25,
                child: Stack(
                  fit: StackFit.expand,
                children: [
                  if (thumbUrl != null)
                    buildThumbnail(thumbUrl)
                  else
                    _PlaceholderArt(isSwf: post.isSwf),
                  if (videoPreviewUrl != null)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: buildVideoPreview(videoPreviewUrl),
                      ),
                    ),
                  if (widget.isBlurredByBlacklist)
                    Positioned.fill(
                      child: ColoredBox(
                        color: Colors.black.withValues(alpha: 0.42),
                        child: isUltraShort
                            ? null
                            : (isCompactHeight
                                  ? Align(
                                      alignment: hasTopRightBadge
                                          ? Alignment.bottomRight
                                          : Alignment.topRight,
                                      child: Padding(
                                        padding: const EdgeInsets.all(4),
                                        child: _buildCompactBlacklistBadge(
                                          post.id,
                                        ),
                                      ),
                                    )
                                  : Center(
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 4,
                                        ),
                                        child: AppStatusPill(
                                          label: 'Blacklisted',
                                          icon: Icons.visibility_off_outlined,
                                          backgroundColor: Colors.black
                                              .withValues(alpha: 0.65),
                                          foregroundColor: Colors.white,
                                        ),
                                      ),
                                    )),
                      ),
                    ),
                  if (widget.isSelected)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.primary.withValues(alpha: 0.24),
                        borderRadius: tileRadius,
                        border: Border.all(color: colors.primary, width: 3),
                      ),
                    ),
                  if (isUltraShort)
                    Positioned.fill(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            if (widget.isSelectionMode)
                              _buildSelectBadge(post.id, colors),
                            if (!widget.isBlurredByBlacklist) ...[
                              if (widget.isSelectionMode)
                                const SizedBox(width: 4),
                              Expanded(
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: _StatsPill(
                                    score: post.score,
                                    favCount: post.favCount,
                                    isFavorited: post.isFavorited,
                                    density: widget.badgeDensity,
                                    availableWidth: ultraShortStatsWidth,
                                    allowTwoLineStack: false,
                                  ),
                                ),
                              ),
                              if (showUltraShortNew) ...[
                                const SizedBox(width: 4),
                                newPill!,
                              ],
                              if (showUltraShortMedia) ...[
                                const SizedBox(width: 4),
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 64,
                                  ),
                                  child: mediaPill!,
                                ),
                              ],
                            ] else ...[
                              const Spacer(),
                              _buildCompactBlacklistBadge(post.id),
                            ],
                          ],
                        ),
                      ),
                    )
                  else ...[
                    if (widget.isSelectionMode)
                      Positioned(
                        top: 4,
                        left: 4,
                        child: _buildSelectBadge(post.id, colors),
                      ),
                    if (hasTopRightBadge)
                      Positioned(
                        top: 4,
                        left: widget.isSelectionMode ? 32 : 4,
                        right: 4,
                        child: Align(
                          alignment: Alignment.topRight,
                          child: (newPill != null && mediaPill != null)
                              ? (isCompactHeight
                                    ? Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Flexible(child: mediaPill),
                                          const SizedBox(width: 4),
                                          newPill,
                                        ],
                                      )
                                    : Wrap(
                                        alignment: WrapAlignment.end,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        spacing: 4,
                                        runSpacing: 4,
                                        children: [newPill, mediaPill],
                                      ))
                              : (newPill ?? mediaPill!),
                        ),
                      ),
                    Positioned(
                      left: 4,
                      right: statsRightInset,
                      bottom: 4,
                      child: Align(
                        alignment: Alignment.bottomLeft,
                        child: _StatsPill(
                          score: post.score,
                          favCount: post.favCount,
                          isFavorited: post.isFavorited,
                          density: widget.badgeDensity,
                          availableWidth: statsAvailableWidth,
                          allowTwoLineStack: !isCompactHeight,
                        ),
                      ),
                    ),
                    if (hasFeedMore)
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: IconButton(
                          key: ValueKey('feed_tile_not_interested_${post.id}'),
                          tooltip: 'Not interested',
                          padding: EdgeInsets.zero,
                          style: IconButton.styleFrom(
                            minimumSize: const Size(44, 44),
                            fixedSize: const Size(44, 44),
                            padding: EdgeInsets.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: widget.onDismissFromFeed,
                          icon: Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.62),
                              shape: BoxShape.circle,
                            ),
                            alignment: Alignment.center,
                            child: const Icon(
                              Icons.visibility_off_outlined,
                              size: 16,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                  ],
                ],
              ),
            );
          },
        ),
        ),
      ),
    );
  }

  Widget _buildCompactBlacklistBadge(int postId) {
    return Container(
      key: ValueKey('post_tile_blacklisted_compact_$postId'),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.65),
        shape: BoxShape.circle,
      ),
      child: const Icon(
        Icons.visibility_off_outlined,
        size: 13,
        color: Colors.white,
      ),
    );
  }

  Widget _buildSelectBadge(int postId, ColorScheme colors) {
    return Container(
      key: ValueKey('post_tile_select_badge_$postId'),
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: widget.isSelected
            ? colors.primary
            : Colors.black.withValues(alpha: 0.55),
        border: Border.all(
          color: widget.isSelected
              ? colors.onPrimary
              : Colors.white.withValues(alpha: 0.9),
          width: 2,
        ),
      ),
      child: widget.isSelected
          ? Icon(
              Icons.check_rounded,
              size: 15,
              color: colors.onPrimary,
            )
          : null,
    );
  }

  String _mediaBadgeLabel(PostSummary post) {
    final ext = post.fileExt.toUpperCase();
    final duration = post.duration;
    if (post.isVideo && duration != null && duration > 0) {
      final totalSeconds = duration.round();
      final minutes = totalSeconds ~/ 60;
      final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
      if (widget.badgeDensity != TileBadgeDensity.standard) {
        return '$minutes:$seconds';
      }
      return '$ext $minutes:$seconds';
    }
    return ext.isEmpty ? 'MEDIA' : ext;
  }
}

class _TileFadeIn extends StatefulWidget {
  const _TileFadeIn({required this.child});

  final Widget child;

  @override
  State<_TileFadeIn> createState() => _TileFadeInState();
}

class _TileFadeInState extends State<_TileFadeIn>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _opacity;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
    );
    _opacity = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
    );
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted && !_done) {
        setState(() => _done = true);
      }
    });
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_done) return widget.child;
    return FadeTransition(opacity: _opacity, child: widget.child);
  }
}

class _PlaceholderArt extends StatelessWidget {
  const _PlaceholderArt({required this.isSwf});

  final bool isSwf;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(
      color: colors.surfaceContainerHigh,
      child: Center(
        child: Icon(
          isSwf ? Icons.extension_outlined : Icons.image_not_supported_outlined,
          size: 32,
          color: colors.onSurfaceVariant,
        ),
      ),
    );
  }
}

String _formatCompactTileStat(int count, TileBadgeDensity density) {
  if (density == TileBadgeDensity.standard) return '$count';
  final abs = count.abs();
  if (abs >= 1000) {
    final prefix = count < 0 ? '-' : '';
    return '$prefix${(abs / 1000).toStringAsFixed(abs >= 10000 ? 0 : 1)}k';
  }
  return '$count';
}

class _NewPostPill extends StatelessWidget {
  const _NewPostPill({
    required this.postId,
    required this.density,
  });

  final int postId;
  final TileBadgeDensity density;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final padding = density == TileBadgeDensity.standard
        ? const EdgeInsets.symmetric(horizontal: 8, vertical: 4)
        : const EdgeInsets.symmetric(horizontal: 4, vertical: 4);

    return DecoratedBox(
      key: ValueKey('post_tile_new_badge_$postId'),
      decoration: ShapeDecoration(
        color: colors.primary,
        shape: StadiumBorder(
          side: BorderSide(color: colors.onPrimary.withValues(alpha: 0.2)),
        ),
      ),
      child: Padding(
        padding: padding,
        child: Text(
          'NEW',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          softWrap: false,
          style: theme.textTheme.labelSmall?.copyWith(
            color: colors.onPrimary,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.4,
            height: 1.1,
          ),
        ),
      ),
    );
  }
}

class _OverlayPill extends StatelessWidget {
  const _OverlayPill({
    super.key,
    required this.label,
    required this.icon,
    required this.density,
  });

  final String label;
  final IconData icon;
  final TileBadgeDensity density;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final padding = switch (density) {
      TileBadgeDensity.standard => const EdgeInsets.symmetric(
        horizontal: 8,
        vertical: 4,
      ),
      TileBadgeDensity.compact => const EdgeInsets.symmetric(
        horizontal: 4,
        vertical: 4,
      ),
      TileBadgeDensity.minimal => const EdgeInsets.symmetric(
        horizontal: 4,
        vertical: 4,
      ),
    };
    final iconSize = switch (density) {
      TileBadgeDensity.standard => 14.0,
      TileBadgeDensity.compact => 12.0,
      TileBadgeDensity.minimal => 12.0,
    };

    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.58),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      child: Padding(
        padding: padding,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: iconSize, color: Colors.white),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                softWrap: false,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                  height: 1.1,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatsPill extends StatelessWidget {
  const _StatsPill({
    required this.score,
    required this.favCount,
    required this.isFavorited,
    required this.density,
    this.availableWidth,
    this.allowTwoLineStack = false,
  });

  final int score;
  final int favCount;
  final bool isFavorited;
  final TileBadgeDensity density;
  final double? availableWidth;
  final bool allowTwoLineStack;

  @override
  Widget build(BuildContext context) {
    // Pill sits over a permanent dark scrim regardless of light/dark theme.
    final theme = Theme.of(context);
    final favIconColor = isFavorited
        ? favoriteHeartColor(Brightness.dark)
        : Colors.white;
    const iconSize = 12.0;
    final textStyle = theme.textTheme.labelSmall?.copyWith(
      color: Colors.white,
      fontWeight: FontWeight.w600,
      height: 1.1,
    );
    final textScale = MediaQuery.textScalerOf(context).scale(11.0) / 11.0;
    final minimalShowFavOnly = density == TileBadgeDensity.minimal && isFavorited;
    final minimalShowScoreOnly =
        density == TileBadgeDensity.minimal && !isFavorited;
    final showBoth = !minimalShowFavOnly && !minimalShowScoreOnly;

    final scoreText = _formatCompactTileStat(score, density);
    final favText = _formatCompactTileStat(favCount, density);

    final charWidth = 7.2 * textScale;
    final standardSingleLineWidth = showBoth
        ? 58.0 + (scoreText.length + favText.length) * charWidth
        : 34.0 +
              (minimalShowFavOnly ? favText.length : scoreText.length) *
                  charWidth;
    final tightSingleLineWidth = showBoth
        ? 42.0 + (scoreText.length + favText.length) * charWidth
        : 26.0 +
              (minimalShowFavOnly ? favText.length : scoreText.length) *
                  charWidth;

    final widthLimit = availableWidth;
    final useStackedTwoLine =
        showBoth &&
        allowTwoLineStack &&
        widthLimit != null &&
        widthLimit < tightSingleLineWidth;
    final useTightSingleLine =
        !useStackedTwoLine &&
        widthLimit != null &&
        widthLimit < standardSingleLineWidth;

    if (useStackedTwoLine) {
      final stackedScoreText = widthLimit < 58.0
          ? _formatCompactTileStat(score, TileBadgeDensity.compact)
          : scoreText;
      final stackedFavText = widthLimit < 58.0
          ? _formatCompactTileStat(favCount, TileBadgeDensity.compact)
          : favText;
      return DecoratedBox(
        key: const ValueKey('post_tile_stats_stacked'),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.58),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.arrow_upward,
                    size: iconSize,
                    color: Colors.white,
                  ),
                  const SizedBox(width: 2),
                  Flexible(
                    child: Text(
                      stackedScoreText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      softWrap: false,
                      style: textStyle,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    isFavorited ? Icons.favorite : Icons.favorite_border,
                    size: iconSize,
                    color: favIconColor,
                  ),
                  const SizedBox(width: 2),
                  Flexible(
                    child: Text(
                      stackedFavText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      softWrap: false,
                      style: textStyle,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    final padding = useTightSingleLine
        ? const EdgeInsets.symmetric(horizontal: 4, vertical: 4)
        : switch (density) {
            TileBadgeDensity.standard => const EdgeInsets.symmetric(
              horizontal: 8,
              vertical: 4,
            ),
            TileBadgeDensity.compact => const EdgeInsets.symmetric(
              horizontal: 4,
              vertical: 4,
            ),
            TileBadgeDensity.minimal => const EdgeInsets.symmetric(
              horizontal: 4,
              vertical: 4,
            ),
          };
    final iconTextGap = useTightSingleLine ? 2.0 : 4.0;
    final middleGap = useTightSingleLine
        ? 4.0
        : (density == TileBadgeDensity.compact ? 4.0 : 8.0);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.58),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      child: Padding(
        padding: padding,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!minimalShowFavOnly) ...[
              const Icon(
                Icons.arrow_upward,
                size: iconSize,
                color: Colors.white,
              ),
              SizedBox(width: iconTextGap),
              Flexible(
                child: Text(
                  scoreText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  softWrap: false,
                  style: textStyle,
                ),
              ),
            ],
            if (showBoth) SizedBox(width: middleGap),
            if (!minimalShowScoreOnly) ...[
              Icon(
                isFavorited ? Icons.favorite : Icons.favorite_border,
                size: iconSize,
                color: favIconColor,
              ),
              SizedBox(width: iconTextGap),
              Flexible(
                child: Text(
                  favText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  softWrap: false,
                  style: textStyle,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Muted, looping, slot-limited inline video preview rendered over a grid
/// tile's poster thumbnail when `AppSettings.animateGridVideos` is enabled.
class _GridMutedVideoPreview extends StatefulWidget {
  const _GridMutedVideoPreview({super.key, required this.url});

  final String url;

  @override
  State<_GridMutedVideoPreview> createState() => _GridMutedVideoPreviewState();
}

class _GridMutedVideoPreviewState extends State<_GridMutedVideoPreview> {
  final Object _slotToken = Object();
  VideoPlayerController? _androidController;
  Player? _mediaKitPlayer;
  VideoController? _mediaKitVideoController;
  bool _hasSlot = false;
  bool _ready = false;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _tryStart();
  }

  @override
  void didUpdateWidget(covariant _GridMutedVideoPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _stopAndRelease();
      _tryStart();
    }
  }

  void _onSlotAvailable() {
    if (_disposed || !mounted) return;
    _tryStart();
  }

  void _tryStart() {
    if (_disposed || _hasSlot) return;
    if (!_GridVideoDecoderPool.tryAcquire(_slotToken)) {
      _GridVideoDecoderPool.waitForSlot(_onSlotAvailable);
      return;
    }
    _hasSlot = true;
    final engine = videoPlayerEngineForPlatform(
      platform: defaultTargetPlatform,
      isWeb: kIsWeb,
    );
    if (engine == VideoPlayerEngine.nativeAndroid) {
      unawaited(_startAndroid());
    } else {
      unawaited(_startMediaKit());
    }
  }

  void _releaseSlot() {
    if (_hasSlot) {
      _hasSlot = false;
      _GridVideoDecoderPool.release(_slotToken);
    }
  }

  Future<void> _startAndroid() async {
    final uri = Uri.tryParse(widget.url);
    if (uri == null) {
      _releaseSlot();
      return;
    }
    final controller = VideoPlayerController.networkUrl(
      uri,
      httpHeaders: const {'User-Agent': E621ApiClient.userAgent},
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
    );
    _androidController = controller;
    try {
      await controller.initialize();
      if (!identical(_androidController, controller)) {
        // Ownership already transferred to _stopAndRelease().
        return;
      }
      if (_disposed || !mounted) {
        _androidController = null;
        unawaited(controller.dispose().catchError((_) {}));
        _releaseSlot();
        return;
      }
      await controller.setVolume(0.0);
      if (!identical(_androidController, controller)) return;
      await controller.setLooping(true);
      if (!identical(_androidController, controller)) return;
      await controller.play();
      if (!identical(_androidController, controller)) return;
      if (!_disposed && mounted) {
        setState(() => _ready = true);
      } else {
        _androidController = null;
        unawaited(controller.dispose().catchError((_) {}));
        _releaseSlot();
      }
    } catch (_) {
      if (identical(_androidController, controller)) {
        _androidController = null;
        unawaited(controller.dispose().catchError((_) {}));
        _releaseSlot();
      }
    }
  }

  Future<void> _startMediaKit() async {
    Player? player;
    var assigned = false;
    try {
      player = Player();
      final videoController = VideoController(player);
      if (_disposed || !mounted) {
        unawaited(player.dispose().catchError((_) {}));
        _releaseSlot();
        return;
      }
      _mediaKitPlayer = player;
      _mediaKitVideoController = videoController;
      assigned = true;
      await player.setVolume(0);
      if (!identical(_mediaKitPlayer, player)) return;
      await player.setPlaylistMode(PlaylistMode.single);
      if (!identical(_mediaKitPlayer, player)) return;
      await player.open(
        Media(
          widget.url,
          httpHeaders: const {'User-Agent': E621ApiClient.userAgent},
        ),
        play: true,
      );
      if (!identical(_mediaKitPlayer, player)) {
        // Ownership already transferred to _stopAndRelease().
        return;
      }
      if (_disposed || !mounted) {
        _mediaKitPlayer = null;
        _mediaKitVideoController = null;
        unawaited(player.dispose().catchError((_) {}));
        _releaseSlot();
        return;
      }
      setState(() => _ready = true);
    } catch (_) {
      if (!assigned) {
        if (player != null) {
          unawaited(player.dispose().catchError((_) {}));
        }
        _releaseSlot();
      } else if (player != null && identical(_mediaKitPlayer, player)) {
        _mediaKitPlayer = null;
        _mediaKitVideoController = null;
        unawaited(player.dispose().catchError((_) {}));
        _releaseSlot();
      }
    }
  }

  void _stopAndRelease() {
    _GridVideoDecoderPool.cancelWait(_onSlotAvailable);
    final android = _androidController;
    _androidController = null;
    if (android != null) {
      unawaited(
        android
            .pause()
            .catchError((_) {})
            .whenComplete(() => android.dispose().catchError((_) {})),
      );
    }
    final mk = _mediaKitPlayer;
    _mediaKitPlayer = null;
    _mediaKitVideoController = null;
    if (mk != null) {
      unawaited(
        mk
            .pause()
            .catchError((_) {})
            .whenComplete(() => mk.dispose().catchError((_) {})),
      );
    }
    _ready = false;
    _releaseSlot();
  }

  @override
  void dispose() {
    _disposed = true;
    _stopAndRelease();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final android = _androidController;
    if (_ready && android != null && android.value.isInitialized) {
      final size = android.value.size;
      return FittedBox(
        fit: BoxFit.cover,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(
          width: size.width > 0 ? size.width : 16,
          height: size.height > 0 ? size.height : 9,
          child: VideoPlayer(android),
        ),
      );
    }

    final mk = _mediaKitVideoController;
    if (_ready && mk != null) {
      return Video(
        controller: mk,
        controls: NoVideoControls,
        fit: BoxFit.cover,
      );
    }

    return const SizedBox.shrink();
  }
}
