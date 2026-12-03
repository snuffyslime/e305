import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'expressive_ui.dart';

/// Static Material 3 elevated shadow placeholder surface for loading posts and
/// listing cards.
///
/// Renders a calm, non-animated tonal surface card with a subtle drop shadow
/// derived strictly from `Theme.of(context).colorScheme` (`surfaceContainerHigh`,
/// `surfaceContainerLow`, `shadow`, and `outlineVariant`) — never hardcoded
/// colors — adapting cleanly across Light, Dark, and pure-black AMOLED Dark
/// modes with zero ticking or pulsing animation loops.
class ExpressiveImageGlowPlaceholder extends StatelessWidget {
  const ExpressiveImageGlowPlaceholder({
    super.key,
    this.width,
    this.height,
    this.borderRadius,
    this.phaseOffset = 0.0,
    this.showBorder = false,
    this.child,
  });

  final double? width;
  final double? height;
  final BorderRadiusGeometry? borderRadius;

  /// Retained for call-site compatibility; static placeholders do not animate.
  final double phaseOffset;

  /// Whether to draw a subtle hairline border (AMOLED-aware) around the
  /// placeholder.
  final bool showBorder;

  /// Optional foreground widget layered over the placeholder surface.
  final Widget? child;

  /// Exposed for widget tests verifying that zero animation tickers are active.
  @visibleForTesting
  static bool get debugHasActiveTicker => false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isAmoled = isAmoledDarkTheme(context);

    final baseColor = isAmoled
        ? colors.surfaceContainerLow
        : colors.surfaceContainerHigh;

    final BorderSide? borderSide = showBorder
        ? (isAmoled
              ? amoledHairlineBorderSide(context)
              : BorderSide(
                  color: colors.outlineVariant.withValues(alpha: 0.35),
                ))
        : null;

    final shadowAlpha = isAmoled ? 0.28 : (isDark ? 0.22 : 0.08);
    final decoration = BoxDecoration(
      color: baseColor,
      borderRadius: borderRadius,
      border: (borderSide != null && borderSide != BorderSide.none)
          ? Border.fromBorderSide(borderSide)
          : null,
      boxShadow: [
        BoxShadow(
          color: colors.shadow.withValues(alpha: shadowAlpha),
          blurRadius: 6,
          offset: const Offset(0, 2),
        ),
      ],
    );

    Widget? inner = child;
    if (inner != null && borderRadius != null) {
      inner = ClipRRect(borderRadius: borderRadius!, child: inner);
    }

    Widget content = DecoratedBox(
      decoration: decoration,
      child:
          inner ??
          const LimitedBox(maxWidth: 0, maxHeight: 0, child: SizedBox.expand()),
    );

    if (width != null || height != null) {
      content = SizedBox(width: width, height: height, child: content);
    }

    return content;
  }
}

/// Visual layout variant for [ListingStateBody]'s immediate glowing loading
/// skeleton.
enum ListingSkeletonVariant {
  /// Standard M3 Expressive tonal cards with glowing title, pills, and body
  /// lines.
  cards,

  /// Collection/media cards (e.g. Pools, Sets) featuring a horizontal strip of
  /// glowing thumbnail placeholders.
  mediaCards,

  /// Justified / square post-feed glowing tile grid (e.g. Popular Archive).
  postGrid,
}

/// Realistic immediate glowing skeleton grid for post feeds (`Search`, `Feed`,
/// `Hot`, `Favorites`, `Followed Tags`, `History`, `Pending`, `Modqueue`,
/// `Popular Archive`, `PoolDetail`, etc.) shown immediately when opening a
/// menu before the first page arrives.
class ExpressiveGridSkeleton extends StatelessWidget {
  const ExpressiveGridSkeleton({
    super.key,
    this.columns,
    this.forceSquare = false,
    this.tileBorderRadius,
    this.padding,
    this.itemCount = 14,
  });

  final int? columns;
  final bool forceSquare;
  final double? tileBorderRadius;
  final EdgeInsetsGeometry? padding;
  final int itemCount;

  static const List<double> _naturalAspectRatios = [
    0.78,
    1.16,
    0.92,
    1.28,
    0.84,
    1.04,
    0.74,
    1.22,
    0.96,
    1.12,
    0.80,
    1.24,
  ];

  static int _resolveAutoColumns(double width) {
    if (width < 520) return 2;
    if (width < 840) return 3;
    if (width < 1180) return 4;
    return 5;
  }

  @override
  Widget build(BuildContext context) {
    final safePadding = MediaQuery.paddingOf(context);
    return LayoutBuilder(
      key: const ValueKey('expressive_grid_skeleton'),
      builder: (context, constraints) {
        final availableWidth = math.max(
          1.0,
          constraints.maxWidth - safePadding.left - safePadding.right,
        );
        final resolvedColumns = (columns ?? _resolveAutoColumns(availableWidth))
            .clamp(1, 6);
        final resolvedRadius =
            tileBorderRadius ?? (resolvedColumns >= 4 ? 4.0 : 6.0);
        final tileRadius = BorderRadius.circular(resolvedRadius);

        final effectivePadding =
            padding ??
            EdgeInsets.fromLTRB(
              4 + safePadding.left,
              4 + safePadding.top,
              4 + safePadding.right,
              152 + safePadding.bottom,
            );

        // Distribute tiles round-robin across columns for a natural masonry
        // silhouette without triggering unbounded height issues.
        final perColumn = (itemCount / resolvedColumns).ceil().clamp(2, 8);
        final columnChildren = List<List<Widget>>.generate(
          resolvedColumns,
          (_) => <Widget>[],
        );

        var tileIndex = 0;
        for (var row = 0; row < perColumn; row++) {
          for (var col = 0; col < resolvedColumns; col++) {
            if (tileIndex >= itemCount) break;
            final ratio = forceSquare
                ? 1.0
                : _naturalAspectRatios[(tileIndex + col * 3) %
                      _naturalAspectRatios.length];
            final phaseOffset = ((row * 0.08) + (col * 0.05)) % 1.0;
            if (row > 0) {
              columnChildren[col].add(const SizedBox(height: 4));
            }
            columnChildren[col].add(
              AspectRatio(
                aspectRatio: ratio,
                child: ExpressiveImageGlowPlaceholder(
                  key: ValueKey('grid_skeleton_tile_$tileIndex'),
                  borderRadius: tileRadius,
                  phaseOffset: phaseOffset,
                  showBorder: isAmoledDarkTheme(context),
                ),
              ),
            );
            tileIndex++;
          }
        }

        return SingleChildScrollView(
          physics: const NeverScrollableScrollPhysics(),
          padding: effectivePadding,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var col = 0; col < resolvedColumns; col++) ...[
                if (col > 0) const SizedBox(width: 4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: columnChildren[col],
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// Realistic immediate glowing card skeleton list for [ListingStateBody]
/// menus (`Pools`, `Sets`, `Forums`, `Artists`, `Tags`, `Wiki`, `Comments`,
/// `Blips`, `Users`, `DMails`, `Tickets`, etc.).
class ExpressiveListingSkeleton extends StatelessWidget {
  const ExpressiveListingSkeleton({
    super.key,
    this.variant = ListingSkeletonVariant.cards,
    this.itemCount = 6,
    this.padding,
  });

  final ListingSkeletonVariant variant;
  final int itemCount;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    if (variant == ListingSkeletonVariant.postGrid) {
      return ExpressiveGridSkeleton(padding: padding);
    }

    final colors = Theme.of(context).colorScheme;
    final safePadding = MediaQuery.paddingOf(context);
    final effectivePadding =
        padding ?? EdgeInsets.fromLTRB(12, 8, 12, 140 + safePadding.bottom);
    final includeMediaStrip = variant == ListingSkeletonVariant.mediaCards;

    return LayoutBuilder(
      builder: (context, constraints) => ListView.separated(
        key: const ValueKey('expressive_listing_skeleton'),
        shrinkWrap: !constraints.hasBoundedHeight,
        physics: const NeverScrollableScrollPhysics(),
        padding: effectivePadding,
        itemCount: itemCount,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (context, index) {
          final phaseOffset = (index * 0.09) % 1.0;
          final titleFraction = 0.56 + ((index * 11) % 24) / 100.0;
          final subtitleFraction = 0.68 + ((index * 7) % 24) / 100.0;

          return Card(
            key: ValueKey('listing_skeleton_card_$index'),
            elevation: 0,
            margin: EdgeInsets.zero,
            color: colors.surfaceContainerLow,
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FractionallySizedBox(
                    widthFactor: titleFraction,
                    child: ExpressiveImageGlowPlaceholder(
                      height: 16,
                      borderRadius: BorderRadius.circular(8),
                      phaseOffset: phaseOffset,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      ExpressiveImageGlowPlaceholder(
                        width: 64,
                        height: 24,
                        borderRadius: BorderRadius.circular(12),
                        phaseOffset: (phaseOffset + 0.04) % 1.0,
                      ),
                      ExpressiveImageGlowPlaceholder(
                        width: 84,
                        height: 24,
                        borderRadius: BorderRadius.circular(12),
                        phaseOffset: (phaseOffset + 0.08) % 1.0,
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  FractionallySizedBox(
                    widthFactor: subtitleFraction,
                    child: ExpressiveImageGlowPlaceholder(
                      height: 12,
                      borderRadius: BorderRadius.circular(8),
                      phaseOffset: (phaseOffset + 0.10) % 1.0,
                    ),
                  ),
                  if (includeMediaStrip) ...[
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 84,
                      child: Row(
                        children: [
                          for (var t = 0; t < 4; t++) ...[
                            if (t > 0) const SizedBox(width: 8),
                            Expanded(
                              child: ExpressiveImageGlowPlaceholder(
                                borderRadius: BorderRadius.circular(12),
                                phaseOffset:
                                    (phaseOffset + 0.05 * (t + 1)) % 1.0,
                                showBorder: true,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ] else ...[
                    const SizedBox(height: 8),
                    FractionallySizedBox(
                      widthFactor: 0.44,
                      child: ExpressiveImageGlowPlaceholder(
                        height: 12,
                        borderRadius: BorderRadius.circular(8),
                        phaseOffset: (phaseOffset + 0.14) % 1.0,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
