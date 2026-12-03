import 'dart:math' as math;
import 'dart:ui' show DisplayFeature, DisplayFeatureType;

import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../post_viewer/tag_category_colors.dart';
import 'horizontal_swipe_scope.dart';
import 'scroll_to_top_scope.dart';

/// Returns `true` when [Theme.of(context)] is running in pure-black AMOLED
/// dark mode (`brightness == Brightness.dark` and `surface == Colors.black`).
bool isAmoledDarkTheme(BuildContext context) {
  final theme = Theme.of(context);
  return theme.brightness == Brightness.dark &&
      theme.colorScheme.surface == Colors.black;
}

/// Returns the subtle hairline [BorderSide] used on elevated cards, sheets,
/// and floating docks in AMOLED dark mode, or [BorderSide.none] otherwise.
BorderSide amoledHairlineBorderSide(
  BuildContext context, {
  double alpha = 0.42,
}) {
  if (!isAmoledDarkTheme(context)) return BorderSide.none;
  return BorderSide(
    color: Theme.of(context).colorScheme.outlineVariant
        .withValues(alpha: alpha),
  );
}

/// Returns the bounding [Rect] of the first vertical hinge or fold
/// [DisplayFeature] reported by [MediaQuery.displayFeaturesOf], or `null` if
/// the device does not currently report a vertical fold/hinge.
///
/// Works for both `0dp` seamless folds (`postureFlat` / `postureHalfOpened`)
/// and physical hinges with non-zero width.
Rect? verticalHingeBounds(BuildContext context) {
  final features =
      MediaQuery.maybeDisplayFeaturesOf(context) ?? const <DisplayFeature>[];
  for (final feature in features) {
    final isFoldOrHinge =
        feature.type == DisplayFeatureType.hinge ||
        feature.type == DisplayFeatureType.fold;
    if (!isFoldOrHinge) continue;
    final bounds = feature.bounds;
    if (bounds.height > bounds.width && bounds.height > 0 && bounds.left > 0) {
      return bounds;
    }
  }
  return null;
}

/// Returns `true` when the viewport should present a two-pane layout: either a
/// vertical foldable hinge/fold is present OR the viewport width meets
/// [fallbackBreakpoint] (defaults to `760dp`, covering `Pixel_10_Pro_Fold_2`
/// `851.7dp` unfolded even under mild display-size scaling).
bool shouldUseTwoPane(
  BuildContext context, {
  double fallbackBreakpoint = 760.0,
}) {
  if (verticalHingeBounds(context) != null) return true;
  final size = MediaQuery.maybeSizeOf(context);
  return size != null && size.width >= fallbackBreakpoint;
}

/// Splits [left] and [right] panes around a detected vertical foldable hinge
/// (`hinge.left` / `hinge.right`), or uses a configurable fallback split when no
/// hinge is present.
class HingeAwareTwoPane extends StatefulWidget {
  const HingeAwareTwoPane({
    super.key,
    required this.left,
    required this.right,
    this.fallbackLeftWidth,
    this.fallbackRightWidth,
    this.fallbackLeftFlex = 1,
    this.fallbackRightFlex = 1,
    this.showDivider = true,
  }) : assert(
         fallbackLeftWidth == null || fallbackRightWidth == null,
         'Provide at most one fixed fallback pane width.',
       );

  final Widget left;
  final Widget right;
  final double? fallbackLeftWidth;
  final double? fallbackRightWidth;
  final int fallbackLeftFlex;
  final int fallbackRightFlex;
  final bool showDivider;

  @override
  State<HingeAwareTwoPane> createState() => _HingeAwareTwoPaneState();
}

class _HingeAwareTwoPaneState extends State<HingeAwareTwoPane> {
  final GlobalKey _containerKey = GlobalKey();
  double? _measuredGlobalLeft;
  bool _measurementScheduled = false;

  void _scheduleOriginMeasurement() {
    if (_measurementScheduled) return;
    _measurementScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measurementScheduled = false;
      if (!mounted) return;
      final renderObject = _containerKey.currentContext?.findRenderObject();
      if (renderObject is RenderBox &&
          renderObject.hasSize &&
          renderObject.attached) {
        final originX = renderObject.localToGlobal(Offset.zero).dx;
        if (_measuredGlobalLeft == null ||
            (_measuredGlobalLeft! - originX).abs() > 0.25) {
          setState(() {
            _measuredGlobalLeft = originX;
          });
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final hinge = verticalHingeBounds(context);
    if (hinge != null) {
      _scheduleOriginMeasurement();
    } else {
      _measuredGlobalLeft = null;
    }

    return LayoutBuilder(
      key: _containerKey,
      builder: (context, constraints) {
        final totalWidth = constraints.maxWidth;
        if (hinge != null && totalWidth.isFinite && totalWidth > 0) {
          final screenWidth =
              MediaQuery.maybeSizeOf(context)?.width ?? totalWidth;
          final estimatedLeftOffset = (screenWidth - totalWidth).abs() < 1.0
              ? 0.0
              : (screenWidth - totalWidth) / 2.0;
          final leftOffset = _measuredGlobalLeft ?? estimatedLeftOffset;
          final localHingeLeft = hinge.left - leftOffset;
          final localHingeRight = hinge.right - leftOffset;

          if (localHingeLeft > 0 && localHingeRight < totalWidth) {
            final hingeWidth = hinge.width;
            final dividerWidth = (hingeWidth == 0 && widget.showDivider)
                ? 1.0
                : 0.0;
            final rightPaneWidth = math.max(
              0.0,
              totalWidth - localHingeRight - dividerWidth,
            );

            return Row(
              textDirection: TextDirection.ltr,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(width: localHingeLeft, child: widget.left),
                if (hingeWidth > 0)
                  SizedBox(
                    width: hingeWidth,
                    child: widget.showDivider
                        ? const Center(child: VerticalDivider(width: 1))
                        : null,
                  )
                else if (widget.showDivider)
                  const VerticalDivider(width: 1),
                SizedBox(width: rightPaneWidth, child: widget.right),
              ],
            );
          }
        }

        if (widget.fallbackLeftWidth != null) {
          return Row(
            textDirection: TextDirection.ltr,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(width: widget.fallbackLeftWidth, child: widget.left),
              if (widget.showDivider) const VerticalDivider(width: 1),
              Expanded(child: widget.right),
            ],
          );
        }

        if (widget.fallbackRightWidth != null) {
          return Row(
            textDirection: TextDirection.ltr,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: widget.left),
              if (widget.showDivider) const VerticalDivider(width: 1),
              SizedBox(width: widget.fallbackRightWidth, child: widget.right),
            ],
          );
        }

        return Row(
          textDirection: TextDirection.ltr,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(flex: widget.fallbackLeftFlex, child: widget.left),
            if (widget.showDivider) const VerticalDivider(width: 1),
            Expanded(flex: widget.fallbackRightFlex, child: widget.right),
          ],
        );
      },
    );
  }
}

/// Presents a modal sheet adaptively:
/// - On wide/foldable viewports (`width >= wideBreakpoint` or vertical hinge),
///   opens an M3 Expressive rounded `Dialog` (`28dp` radius) aligned safely to
///   one screen half when a vertical hinge exists so it never straddles the
///   fold.
/// - On compact phones, opens a `ModalBottomSheet` with drag handle, keyboard
///   inset padding, and safe area handling.
Future<T?> showAdaptiveModalSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double wideBreakpoint = 600.0,
  double maxDialogWidth = 560.0,
  double maxDialogHeight = 740.0,
  double? bottomSheetHeightFactor = 0.88,
  bool showDragHandle = true,
  bool enableDrag = true,
  bool preferRightPaneOnHinge = true,
  bool avoidHinge = true,
}) {
  final screenSize = MediaQuery.sizeOf(context);
  final hinge = avoidHinge ? verticalHingeBounds(context) : null;
  final isWide = screenSize.width >= wideBreakpoint || hinge != null;

  if (isWide) {
    final leftHalfWidth = hinge?.left ?? 0.0;
    final rightHalfWidth = hinge != null ? screenSize.width - hinge.right : 0.0;
    final placeRight = hinge != null
        ? (preferRightPaneOnHinge ? rightHalfWidth >= 300 : leftHalfWidth < 300)
        : false;

    return showDialog<T>(
      context: context,
      anchorPoint: hinge == null
          ? null
          : Offset(placeRight ? screenSize.width : 0, 0),
      builder: (dialogContext) {
        final remainingHinge = avoidHinge
            ? verticalHingeBounds(dialogContext)
            : null;
        final EdgeInsets insetPadding;
        if (remainingHinge != null) {
          final dialogSize = MediaQuery.sizeOf(dialogContext);
          final remLeftHalfWidth = remainingHinge.left;
          final remRightHalfWidth = dialogSize.width - remainingHinge.right;
          if (placeRight && remRightHalfWidth >= 300) {
            insetPadding = EdgeInsets.fromLTRB(
              remainingHinge.right + 16,
              24,
              16,
              24,
            );
          } else if (remLeftHalfWidth >= 300) {
            insetPadding = EdgeInsets.fromLTRB(
              16,
              24,
              (dialogSize.width - remainingHinge.left) + 16,
              24,
            );
          } else {
            insetPadding = const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 24,
            );
          }
        } else if (hinge != null) {
          // RawDialogRoute's DisplayFeatureSubScreen already cropped to one sub-screen.
          insetPadding = const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 24,
          );
        } else {
          insetPadding = const EdgeInsets.symmetric(
            horizontal: 40,
            vertical: 24,
          );
        }

        return Dialog(
          insetPadding: insetPadding,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(28),
            side: amoledHairlineBorderSide(dialogContext),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: maxDialogWidth,
              maxHeight: maxDialogHeight,
            ),
            child: Builder(builder: builder),
          ),
        );
      },
    );
  }

  final contentKey = GlobalKey();

  return showModalBottomSheet<T>(
    context: context,
    showDragHandle: showDragHandle,
    enableDrag: enableDrag,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetContext) {
      final content = Builder(key: contentKey, builder: builder);
      final bottomInset = MediaQuery.viewInsetsOf(sheetContext).bottom;
      return Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: bottomSheetHeightFactor != null
            ? FractionallySizedBox(
                heightFactor: bottomInset > 0 ? null : bottomSheetHeightFactor,
                child: content,
              )
            : content,
      );
    },
  );
}

/// Shared Material 3 Expressive header bar with a shaped tonal icon badge,
/// title, optional subtitle, optional status pill, and optional trailing widgets.
class ExpressiveHeaderBar extends StatelessWidget {
  const ExpressiveHeaderBar({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.badgeLabel,
    this.leading,
    this.trailing,
    this.iconBackgroundColor,
    this.iconColor,
    this.padding = const EdgeInsets.fromLTRB(16, 12, 12, 12),
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final String? badgeLabel;
  final Widget? leading;
  final List<Widget>? trailing;
  final Color? iconBackgroundColor;
  final Color? iconColor;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final bg = iconBackgroundColor ?? colors.primaryContainer;
    final fg = iconColor ?? colors.onPrimaryContainer;

    return Padding(
      padding: padding,
      child: Row(
        children: [
          if (leading != null) ...[leading!, const SizedBox(width: 4)],
          Material(
            color: bg,
            shape: MaterialShapeBorder(shape: MaterialShapes.cookie4Sided),
            child: SizedBox(
              width: 40,
              height: 40,
              child: Icon(icon, size: 20, color: fg),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (badgeLabel != null)
                      AppStatusPill(
                        label: badgeLabel!,
                        tone: AppStatusTone.secondary,
                      ),
                  ],
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    subtitle!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
          ...?trailing,
        ],
      ),
    );
  }
}

/// Material 3 Expressive dialog with an expressive icon badge header, `28dp`
/// rounded surface, and clean action layout.
class ExpressiveDialog extends StatelessWidget {
  const ExpressiveDialog({
    super.key,
    required this.title,
    required this.content,
    required this.actions,
    this.icon,
    this.isDestructive = false,
    this.scrollable = true,
  });

  final String title;
  final Widget content;
  final List<Widget> actions;
  final IconData? icon;
  final bool isDestructive;
  final bool scrollable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final badgeBg = isDestructive
        ? colors.errorContainer
        : colors.primaryContainer;
    final badgeFg = isDestructive
        ? colors.onErrorContainer
        : colors.onPrimaryContainer;

    return AlertDialog(
      scrollable: scrollable,
      icon: icon == null
          ? null
          : Center(
              child: Material(
                color: badgeBg,
                shape: MaterialShapeBorder(
                  shape: isDestructive
                      ? MaterialShapes.softBurst
                      : MaterialShapes.clover4Leaf,
                ),
                child: SizedBox(
                  width: 48,
                  height: 48,
                  child: Icon(icon, size: 24, color: badgeFg),
                ),
              ),
            ),
      title: Text(title, textAlign: icon != null ? TextAlign.center : null),
      content: content,
      actions: actions,
    );
  }
}

/// Shows an expressive confirmation dialog returning `true` when confirmed.
Future<bool> confirmExpressiveActionDialog({
  required BuildContext context,
  required String title,
  required String message,
  required String confirmLabel,
  String cancelLabel = 'Cancel',
  IconData icon = Icons.help_outline_rounded,
  bool isDestructive = false,
  Key? confirmKey,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      final colors = Theme.of(dialogContext).colorScheme;
      return ExpressiveDialog(
        icon: icon,
        isDestructive: isDestructive,
        title: title,
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(cancelLabel),
          ),
          FilledButton(
            key: confirmKey,
            style: isDestructive
                ? FilledButton.styleFrom(
                    backgroundColor: colors.error,
                    foregroundColor: colors.onError,
                  )
                : null,
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(confirmLabel),
          ),
        ],
      );
    },
  );
  return result == true;
}

/// Material 3 Expressive empty state featuring a [MaterialShapes.clover4Leaf]
/// tonal icon container and an optional action widget or button.
class ExpressiveEmptyState extends StatelessWidget {
  const ExpressiveEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: colors.surfaceContainerHigh,
          shape: MaterialShapeBorder(
            shape: MaterialShapes.clover4Leaf,
            side: amoledHairlineBorderSide(context),
          ),
          child: SizedBox(
            width: 72,
            height: 72,
            child: Icon(icon, size: 32, color: colors.primary),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          title,
          textAlign: TextAlign.center,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 8),
          Text(
            subtitle!,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
        if (action != null) ...[const SizedBox(height: 16), action!],
      ],
    );
  }
}

/// Material 3 Expressive error card with a [MaterialShapes.softBurst] error
/// badge, rounded surface container, AMOLED hairline border, and retry action.
class ExpressiveErrorCard extends StatelessWidget {
  const ExpressiveErrorCard({
    super.key,
    required this.message,
    this.icon = Icons.cloud_off_outlined,
    this.onRetry,
    this.retryLabel = 'Retry',
  });

  final String message;
  final IconData icon;
  final VoidCallback? onRetry;
  final String retryLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Card(
      elevation: 0,
      color: colors.surfaceContainerLow,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Material(
              color: colors.errorContainer,
              shape: MaterialShapeBorder(shape: MaterialShapes.softBurst),
              child: SizedBox(
                width: 56,
                height: 56,
                child: Icon(icon, size: 26, color: colors.onErrorContainer),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge,
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 16),
              FilledButton.tonalIcon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh_rounded),
                label: Text(retryLabel),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Animates child scale using Material 3 Expressive spring physics
/// ([Springs.expressiveFastSpatial]).
class ExpressiveSpringScale extends StatefulWidget {
  const ExpressiveSpringScale({
    super.key,
    required this.scale,
    required this.child,
    this.spring = Springs.expressiveFastSpatial,
  });

  final double scale;
  final Widget child;
  final SpringDescription spring;

  @override
  State<ExpressiveSpringScale> createState() => _ExpressiveSpringScaleState();
}

class _ExpressiveSpringScaleState extends State<ExpressiveSpringScale>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController.unbounded(
      vsync: this,
      value: widget.scale,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context) && _controller.isAnimating) {
      _controller.value = widget.scale;
    }
  }

  @override
  void didUpdateWidget(covariant ExpressiveSpringScale oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scale != widget.scale) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _controller.value = widget.scale;
        return;
      }
      final simulation = SpringSimulation(
        widget.spring,
        _controller.value,
        widget.scale,
        _controller.velocity,
      );
      _controller.animateWith(simulation);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) =>
          Transform.scale(scale: _controller.value, child: child),
      child: widget.child,
    );
  }
}

// ---------------------------------------------------------------------------
// R2 Shared UI Templates (see docs/DESIGN.md → "Reusable widget templates")
// ---------------------------------------------------------------------------

/// Semantic color tone for [AppStatusPill].
enum AppStatusTone { neutral, primary, secondary, tertiary, error }

/// Shared Material 3 Expressive status/count/tag pill (`StadiumBorder`,
/// `labelSmall` / `labelMedium` `>= 11sp`).
class AppStatusPill extends StatelessWidget {
  const AppStatusPill({
    super.key,
    required this.label,
    this.icon,
    this.tone = AppStatusTone.secondary,
    this.backgroundColor,
    this.foregroundColor,
    this.borderColor,
    this.useMediumLabel = false,
    this.maxLines = 1,
    this.padding = const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
  });

  final String label;
  final IconData? icon;
  final AppStatusTone tone;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final Color? borderColor;
  final bool useMediumLabel;
  final int maxLines;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final (defaultBg, defaultFg) = switch (tone) {
      AppStatusTone.neutral => (
        colors.surfaceContainerHighest,
        colors.onSurfaceVariant,
      ),
      AppStatusTone.primary => (
        colors.primaryContainer,
        colors.onPrimaryContainer,
      ),
      AppStatusTone.secondary => (
        colors.secondaryContainer,
        colors.onSecondaryContainer,
      ),
      AppStatusTone.tertiary => (
        colors.tertiaryContainer,
        colors.onTertiaryContainer,
      ),
      AppStatusTone.error => (colors.errorContainer, colors.onErrorContainer),
    };

    final bg = backgroundColor ?? defaultBg;
    final fg = foregroundColor ?? defaultFg;
    final side = borderColor != null
        ? BorderSide(color: borderColor!)
        : (tone == AppStatusTone.neutral
              ? amoledHairlineBorderSide(context, alpha: 0.35)
              : BorderSide.none);
    final textStyle =
        (useMediumLabel
                ? theme.textTheme.labelMedium
                : theme.textTheme.labelSmall)
            ?.copyWith(color: fg, fontWeight: FontWeight.w600);

    return Material(
      color: bg,
      shape: StadiumBorder(side: side),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: padding,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 14, color: fg),
              const SizedBox(width: 4),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: maxLines,
                overflow: TextOverflow.ellipsis,
                style: textStyle,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shared neutral metadata pill with leading icon and label (`StadiumBorder`).
class AppMetaPill extends StatelessWidget {
  const AppMetaPill({
    super.key,
    required this.icon,
    required this.label,
    this.backgroundColor,
    this.foregroundColor,
    this.maxLines = 1,
  });

  final IconData icon;
  final String label;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    return AppStatusPill(
      label: label,
      icon: icon,
      tone: AppStatusTone.neutral,
      backgroundColor: backgroundColor,
      foregroundColor: foregroundColor,
      maxLines: maxLines,
    );
  }
}

/// Shared WCAG AA post rating badge (`S`/`Q`/`E` or `Safe`/`Questionable`/`Explicit`)
/// using `12dp` corner radius and `labelSmall` (`>= 11sp`).
class AppRatingBadge extends StatelessWidget {
  const AppRatingBadge({super.key, required this.rating, this.compact = true});

  final String rating;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final trimmed = rating.trim();
    final normalized = trimmed.toLowerCase();
    final code = normalized.isEmpty ? '' : normalized[0];
    final accent = ratingBadgeColor(normalized, theme.brightness);
    final label = switch (code) {
      's' => compact ? 'S' : 'Safe',
      'q' => compact ? 'Q' : 'Questionable',
      'e' => compact ? 'E' : 'Explicit',
      _ => trimmed.isEmpty ? '?' : (compact ? code.toUpperCase() : trimmed),
    };

    return Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 12, vertical: 4),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.5)),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.labelSmall?.copyWith(
          color: accent,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// Semantic tone for [ExpressiveBannerCard].
enum ExpressiveBannerTone { info, secondary, warning, error, success }

/// Shared inline advisory, warning, status, or error banner card (`16dp` radius
/// by default, AMOLED hairline border, optional title, action, and dismiss button).
class ExpressiveBannerCard extends StatelessWidget {
  const ExpressiveBannerCard({
    super.key,
    required this.message,
    this.title,
    this.icon,
    this.tone = ExpressiveBannerTone.info,
    this.action,
    this.onDismiss,
    this.dismissKey,
    this.elevation = 0,
    this.padding = const EdgeInsets.all(12),
    this.borderRadius = 16,
  });

  final String message;
  final String? title;
  final IconData? icon;
  final ExpressiveBannerTone tone;
  final Widget? action;
  final VoidCallback? onDismiss;
  final Key? dismissKey;
  final double elevation;
  final EdgeInsetsGeometry padding;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final (bg, fg, iconFg, defaultIcon) = switch (tone) {
      ExpressiveBannerTone.info => (
        colors.surfaceContainerHigh,
        colors.onSurface,
        colors.primary,
        Icons.info_outline_rounded,
      ),
      ExpressiveBannerTone.secondary => (
        colors.secondaryContainer,
        colors.onSecondaryContainer,
        colors.onSecondaryContainer,
        Icons.info_outline_rounded,
      ),
      ExpressiveBannerTone.warning => (
        colors.tertiaryContainer,
        colors.onTertiaryContainer,
        colors.onTertiaryContainer,
        Icons.warning_amber_rounded,
      ),
      ExpressiveBannerTone.error => (
        colors.errorContainer,
        colors.onErrorContainer,
        colors.onErrorContainer,
        Icons.error_outline_rounded,
      ),
      ExpressiveBannerTone.success => (
        colors.primaryContainer,
        colors.onPrimaryContainer,
        colors.onPrimaryContainer,
        Icons.check_circle_outline_rounded,
      ),
    };

    return Material(
      color: bg,
      elevation: elevation,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(borderRadius),
        side: amoledHairlineBorderSide(context),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: padding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(icon ?? defaultIcon, size: 20, color: iconFg),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (title != null && title!.trim().isNotEmpty) ...[
                        Text(
                          title!,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: fg,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                      ],
                      Text(
                        message,
                        style: theme.textTheme.bodyMedium?.copyWith(color: fg),
                      ),
                    ],
                  ),
                ),
                if (onDismiss != null)
                  IconButton(
                    key: dismissKey,
                    tooltip: 'Dismiss',
                    onPressed: onDismiss,
                    icon: Icon(Icons.close_rounded, color: fg),
                  ),
              ],
            ),
            if (action != null) ...[
              const SizedBox(height: 8),
              Align(alignment: Alignment.centerRight, child: action!),
            ],
          ],
        ),
      ),
    );
  }
}

/// Visual variant for [AppSectionHeader].
enum AppSectionHeaderVariant { standard, groupLabel }

/// Shared section or group header for drawers, settings subgroups, and
/// detail/staff cards.
class AppSectionHeader extends StatelessWidget {
  const AppSectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.accentColor,
    this.trailing,
    this.showTrailingDivider = false,
    this.variant = AppSectionHeaderVariant.standard,
    this.padding = EdgeInsets.zero,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final Color? accentColor;
  final Widget? trailing;
  final bool showTrailingDivider;
  final AppSectionHeaderVariant variant;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasDivider = showTrailingDivider && trailing == null;
    final textDirection = Directionality.of(context);

    final Widget titleWidget;
    if (variant == AppSectionHeaderVariant.groupLabel) {
      titleWidget = Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.labelMedium?.copyWith(
          color: accentColor ?? colors.onSurfaceVariant,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.4,
        ),
      );
    } else {
      titleWidget = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            style: theme.textTheme.titleSmall?.copyWith(
              color: accentColor ?? colors.onSurface,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              subtitle!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ],
      );
    }

    final Widget leadingHeader = icon == null
        ? titleWidget
        : _LeadingIconTitleWidget(
            gap: 8,
            textDirection: textDirection,
            children: [
              Icon(icon, size: 20, color: accentColor ?? colors.primary),
              titleWidget,
            ],
          );

    return Padding(
      padding: padding,
      child: _SectionHeaderRenderWidget(
        gap: 8,
        textDirection: textDirection,
        trailingIsDivider: hasDivider,
        children: [
          leadingHeader,
          if (trailing != null)
            trailing!
          else if (hasDivider)
            const Divider(height: 1),
        ],
      ),
    );
  }
}

class _LeadingIconTitleParentData extends ContainerBoxParentData<RenderBox> {}

class _LeadingIconTitleWidget extends MultiChildRenderObjectWidget {
  const _LeadingIconTitleWidget({
    required this.gap,
    required this.textDirection,
    required super.children,
  });

  final double gap;
  final TextDirection textDirection;

  @override
  RenderObject createRenderObject(BuildContext context) {
    return _RenderLeadingIconTitle(gap: gap, textDirection: textDirection);
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderLeadingIconTitle renderObject,
  ) {
    renderObject
      ..gap = gap
      ..textDirection = textDirection;
  }
}

class _RenderLeadingIconTitle extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _LeadingIconTitleParentData>,
        RenderBoxContainerDefaultsMixin<
          RenderBox,
          _LeadingIconTitleParentData
        > {
  _RenderLeadingIconTitle({
    required double gap,
    required TextDirection textDirection,
  }) : this._(gap, textDirection);

  _RenderLeadingIconTitle._(this._gap, this._textDirection);

  double _gap;
  double get gap => _gap;
  set gap(double value) {
    if (_gap == value) return;
    _gap = value;
    markNeedsLayout();
  }

  TextDirection _textDirection;
  TextDirection get textDirection => _textDirection;
  set textDirection(TextDirection value) {
    if (_textDirection == value) return;
    _textDirection = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _LeadingIconTitleParentData) {
      child.parentData = _LeadingIconTitleParentData();
    }
  }

  @override
  double computeMinIntrinsicWidth(double height) {
    final icon = firstChild;
    final title = icon != null ? childAfter(icon) : null;
    if (icon == null) return 0;
    final iconW = icon.getMinIntrinsicWidth(height);
    if (title == null) return iconW;
    return iconW + _gap + title.getMinIntrinsicWidth(height);
  }

  @override
  double computeMaxIntrinsicWidth(double height) {
    final icon = firstChild;
    final title = icon != null ? childAfter(icon) : null;
    if (icon == null) return 0;
    final iconW = icon.getMaxIntrinsicWidth(height);
    if (title == null) return iconW;
    return iconW + _gap + title.getMaxIntrinsicWidth(height);
  }

  @override
  double computeMinIntrinsicHeight(double width) {
    final icon = firstChild;
    final title = icon != null ? childAfter(icon) : null;
    if (icon == null) return 0;
    if (title == null) return icon.getMinIntrinsicHeight(width);
    if (!width.isFinite) {
      return math.max(
        icon.getMinIntrinsicHeight(width),
        title.getMinIntrinsicHeight(width),
      );
    }
    final iconW = math.min(width, icon.getMaxIntrinsicWidth(double.infinity));
    final titleW = math.max(0.0, width - iconW - _gap);
    return math.max(
      icon.getMinIntrinsicHeight(iconW),
      title.getMinIntrinsicHeight(titleW),
    );
  }

  @override
  double computeMaxIntrinsicHeight(double width) {
    final icon = firstChild;
    final title = icon != null ? childAfter(icon) : null;
    if (icon == null) return 0;
    if (title == null) return icon.getMaxIntrinsicHeight(width);
    if (!width.isFinite) {
      return math.max(
        icon.getMaxIntrinsicHeight(width),
        title.getMaxIntrinsicHeight(width),
      );
    }
    final iconW = math.min(width, icon.getMaxIntrinsicWidth(double.infinity));
    final titleW = math.max(0.0, width - iconW - _gap);
    return math.max(
      icon.getMaxIntrinsicHeight(iconW),
      title.getMaxIntrinsicHeight(titleW),
    );
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final icon = firstChild;
    final title = icon != null ? childAfter(icon) : null;
    if (icon == null) return constraints.smallest;
    if (title == null) {
      return constraints.constrain(icon.getDryLayout(constraints));
    }
    if (!constraints.hasBoundedWidth) {
      final iconSize = icon.getDryLayout(const BoxConstraints());
      final titleSize = title.getDryLayout(const BoxConstraints());
      return constraints.constrain(
        Size(
          iconSize.width + _gap + titleSize.width,
          math.max(iconSize.height, titleSize.height),
        ),
      );
    }
    final maxWidth = constraints.maxWidth;
    final iconSize = icon.getDryLayout(BoxConstraints(maxWidth: maxWidth));
    final titleMaxWidth = math.max(0.0, maxWidth - iconSize.width - _gap);
    final titleMinWidth = math.min(
      titleMaxWidth,
      math.max(0.0, constraints.minWidth - iconSize.width - _gap),
    );
    final titleSize = title.getDryLayout(
      BoxConstraints(minWidth: titleMinWidth, maxWidth: titleMaxWidth),
    );
    return constraints.constrain(
      Size(
        iconSize.width + _gap + titleSize.width,
        math.max(iconSize.height, titleSize.height),
      ),
    );
  }

  @override
  void performLayout() {
    final icon = firstChild;
    final title = icon != null ? childAfter(icon) : null;
    if (icon == null) {
      size = constraints.smallest;
      return;
    }
    if (title == null) {
      icon.layout(constraints, parentUsesSize: true);
      (icon.parentData! as _LeadingIconTitleParentData).offset = Offset.zero;
      size = constraints.constrain(icon.size);
      return;
    }

    final isRtl = _textDirection == TextDirection.rtl;
    final iconData = icon.parentData! as _LeadingIconTitleParentData;
    final titleData = title.parentData! as _LeadingIconTitleParentData;

    if (!constraints.hasBoundedWidth) {
      icon.layout(const BoxConstraints(), parentUsesSize: true);
      title.layout(const BoxConstraints(), parentUsesSize: true);
      final totalWidth = icon.size.width + _gap + title.size.width;
      final totalHeight = math.max(icon.size.height, title.size.height);
      iconData.offset = Offset(
        isRtl ? title.size.width + _gap : 0,
        (totalHeight - icon.size.height) / 2,
      );
      titleData.offset = Offset(
        isRtl ? 0 : icon.size.width + _gap,
        (totalHeight - title.size.height) / 2,
      );
      size = constraints.constrain(Size(totalWidth, totalHeight));
      return;
    }

    final maxWidth = constraints.maxWidth;
    icon.layout(BoxConstraints(maxWidth: maxWidth), parentUsesSize: true);
    final titleMaxWidth = math.max(0.0, maxWidth - icon.size.width - _gap);
    final titleMinWidth = math.min(
      titleMaxWidth,
      math.max(0.0, constraints.minWidth - icon.size.width - _gap),
    );
    title.layout(
      BoxConstraints(minWidth: titleMinWidth, maxWidth: titleMaxWidth),
      parentUsesSize: true,
    );
    final constrainedSize = constraints.constrain(
      Size(
        icon.size.width + _gap + title.size.width,
        math.max(icon.size.height, title.size.height),
      ),
    );
    final totalWidth = constrainedSize.width;
    final totalHeight = constrainedSize.height;
    iconData.offset = Offset(
      isRtl ? math.max(0.0, totalWidth - icon.size.width) : 0,
      (totalHeight - icon.size.height) / 2,
    );
    titleData.offset = Offset(
      isRtl
          ? math.max(
              0.0,
              totalWidth - icon.size.width - _gap - title.size.width,
            )
          : icon.size.width + _gap,
      (totalHeight - title.size.height) / 2,
    );
    size = constrainedSize;
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    return defaultHitTestChildren(result, position: position);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    defaultPaint(context, offset);
  }
}

class _SectionHeaderParentData extends ContainerBoxParentData<RenderBox> {}

class _SectionHeaderRenderWidget extends MultiChildRenderObjectWidget {
  const _SectionHeaderRenderWidget({
    required this.gap,
    required this.textDirection,
    required this.trailingIsDivider,
    required super.children,
  });

  final double gap;
  final TextDirection textDirection;
  final bool trailingIsDivider;

  @override
  RenderObject createRenderObject(BuildContext context) {
    return _RenderSectionHeader(
      gap: gap,
      textDirection: textDirection,
      trailingIsDivider: trailingIsDivider,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderSectionHeader renderObject,
  ) {
    renderObject
      ..gap = gap
      ..textDirection = textDirection
      ..trailingIsDivider = trailingIsDivider;
  }
}

class _RenderSectionHeader extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _SectionHeaderParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _SectionHeaderParentData> {
  _RenderSectionHeader({
    required double gap,
    required TextDirection textDirection,
    required bool trailingIsDivider,
  }) : this._(gap, textDirection, trailingIsDivider);

  _RenderSectionHeader._(
    this._gap,
    this._textDirection,
    this._trailingIsDivider,
  );

  static const double _minDividerWidth = 24.0;

  double _gap;
  double get gap => _gap;
  set gap(double value) {
    if (_gap == value) return;
    _gap = value;
    markNeedsLayout();
  }

  TextDirection _textDirection;
  TextDirection get textDirection => _textDirection;
  set textDirection(TextDirection value) {
    if (_textDirection == value) return;
    _textDirection = value;
    markNeedsLayout();
  }

  bool _trailingIsDivider;
  bool get trailingIsDivider => _trailingIsDivider;
  set trailingIsDivider(bool value) {
    if (_trailingIsDivider == value) return;
    _trailingIsDivider = value;
    markNeedsLayout();
  }

  bool _paintTrailing = true;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _SectionHeaderParentData) {
      child.parentData = _SectionHeaderParentData();
    }
  }

  double _minLeadingWidth(double maxWidth) => math.min(maxWidth * 0.5, 120.0);

  @override
  double computeMinIntrinsicWidth(double height) {
    final leading = firstChild;
    final trailing = leading != null ? childAfter(leading) : null;
    if (leading == null) return 0;
    final leadingW = leading.getMinIntrinsicWidth(height);
    if (trailing == null || _trailingIsDivider) return leadingW;
    return math.max(leadingW, trailing.getMinIntrinsicWidth(height));
  }

  @override
  double computeMaxIntrinsicWidth(double height) {
    final leading = firstChild;
    final trailing = leading != null ? childAfter(leading) : null;
    if (leading == null) return 0;
    final leadingW = leading.getMaxIntrinsicWidth(height);
    if (trailing == null || _trailingIsDivider) return leadingW;
    return leadingW + _gap + trailing.getMaxIntrinsicWidth(height);
  }

  @override
  double computeMinIntrinsicHeight(double width) {
    final leading = firstChild;
    final trailing = leading != null ? childAfter(leading) : null;
    if (leading == null) return 0;
    if (trailing == null) return leading.getMinIntrinsicHeight(width);
    if (_trailingIsDivider) {
      return math.max(
        leading.getMinIntrinsicHeight(width),
        trailing.getMinIntrinsicHeight(width.isFinite ? width : 0),
      );
    }
    if (!width.isFinite) {
      return math.max(
        leading.getMinIntrinsicHeight(width),
        trailing.getMinIntrinsicHeight(width),
      );
    }
    final trailingW = math.min(
      width,
      trailing.getMaxIntrinsicWidth(double.infinity),
    );
    final remaining = width - _gap - trailingW;
    if (remaining >= _minLeadingWidth(width)) {
      return math.max(
        leading.getMinIntrinsicHeight(remaining),
        trailing.getMinIntrinsicHeight(trailingW),
      );
    }
    return leading.getMinIntrinsicHeight(width) +
        _gap +
        trailing.getMinIntrinsicHeight(width);
  }

  @override
  double computeMaxIntrinsicHeight(double width) {
    final leading = firstChild;
    final trailing = leading != null ? childAfter(leading) : null;
    if (leading == null) return 0;
    if (trailing == null) return leading.getMaxIntrinsicHeight(width);
    if (_trailingIsDivider) {
      return math.max(
        leading.getMaxIntrinsicHeight(width),
        trailing.getMaxIntrinsicHeight(width.isFinite ? width : 0),
      );
    }
    if (!width.isFinite) {
      return math.max(
        leading.getMaxIntrinsicHeight(width),
        trailing.getMaxIntrinsicHeight(width),
      );
    }
    final trailingW = math.min(
      width,
      trailing.getMaxIntrinsicWidth(double.infinity),
    );
    final remaining = width - _gap - trailingW;
    if (remaining >= _minLeadingWidth(width)) {
      return math.max(
        leading.getMaxIntrinsicHeight(remaining),
        trailing.getMaxIntrinsicHeight(trailingW),
      );
    }
    return leading.getMaxIntrinsicHeight(width) +
        _gap +
        trailing.getMaxIntrinsicHeight(width);
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final leading = firstChild;
    final trailing = leading != null ? childAfter(leading) : null;
    if (leading == null) return constraints.smallest;
    if (trailing == null) {
      if (!constraints.hasBoundedWidth) {
        return constraints.constrain(
          leading.getDryLayout(const BoxConstraints()),
        );
      }
      final maxWidth = constraints.maxWidth;
      final leadingSize = leading.getDryLayout(
        BoxConstraints(minWidth: maxWidth, maxWidth: maxWidth),
      );
      return constraints.constrain(Size(maxWidth, leadingSize.height));
    }
    if (_trailingIsDivider) {
      if (!constraints.hasBoundedWidth) {
        return constraints.constrain(
          leading.getDryLayout(const BoxConstraints()),
        );
      }
      final maxWidth = constraints.maxWidth;
      final leadingSize = leading.getDryLayout(
        BoxConstraints(maxWidth: maxWidth),
      );
      final remaining = maxWidth - _gap - leadingSize.width;
      if (remaining >= _minDividerWidth) {
        final dividerSize = trailing.getDryLayout(
          BoxConstraints(minWidth: remaining, maxWidth: remaining),
        );
        return constraints.constrain(
          Size(maxWidth, math.max(leadingSize.height, dividerSize.height)),
        );
      }
      return constraints.constrain(Size(maxWidth, leadingSize.height));
    }
    if (!constraints.hasBoundedWidth) {
      final leadingSize = leading.getDryLayout(const BoxConstraints());
      final trailingSize = trailing.getDryLayout(const BoxConstraints());
      return constraints.constrain(
        Size(
          leadingSize.width + _gap + trailingSize.width,
          math.max(leadingSize.height, trailingSize.height),
        ),
      );
    }
    final maxWidth = constraints.maxWidth;
    final trailingSize = trailing.getDryLayout(
      BoxConstraints(maxWidth: maxWidth),
    );
    final remaining = maxWidth - _gap - trailingSize.width;
    if (remaining >= _minLeadingWidth(maxWidth)) {
      final leadingSize = leading.getDryLayout(
        BoxConstraints(minWidth: remaining, maxWidth: remaining),
      );
      return constraints.constrain(
        Size(maxWidth, math.max(leadingSize.height, trailingSize.height)),
      );
    }
    final leadingSize = leading.getDryLayout(
      BoxConstraints(minWidth: maxWidth, maxWidth: maxWidth),
    );
    return constraints.constrain(
      Size(maxWidth, leadingSize.height + _gap + trailingSize.height),
    );
  }

  @override
  void performLayout() {
    final leading = firstChild;
    final trailing = leading != null ? childAfter(leading) : null;
    if (leading == null) {
      _paintTrailing = false;
      size = constraints.smallest;
      return;
    }
    if (trailing == null) {
      _paintTrailing = false;
      if (!constraints.hasBoundedWidth) {
        leading.layout(const BoxConstraints(), parentUsesSize: true);
        (leading.parentData! as _SectionHeaderParentData).offset = Offset.zero;
        size = constraints.constrain(leading.size);
        return;
      }
      final maxWidth = constraints.maxWidth;
      leading.layout(
        BoxConstraints(minWidth: maxWidth, maxWidth: maxWidth),
        parentUsesSize: true,
      );
      (leading.parentData! as _SectionHeaderParentData).offset = Offset.zero;
      size = constraints.constrain(Size(maxWidth, leading.size.height));
      return;
    }

    final isRtl = _textDirection == TextDirection.rtl;
    final leadingData = leading.parentData! as _SectionHeaderParentData;
    final trailingData = trailing.parentData! as _SectionHeaderParentData;

    if (_trailingIsDivider) {
      if (!constraints.hasBoundedWidth) {
        _paintTrailing = false;
        leading.layout(const BoxConstraints(), parentUsesSize: true);
        trailing.layout(BoxConstraints.tight(Size.zero), parentUsesSize: true);
        leadingData.offset = Offset.zero;
        trailingData.offset = Offset.zero;
        size = constraints.constrain(leading.size);
        return;
      }
      final maxWidth = constraints.maxWidth;
      leading.layout(BoxConstraints(maxWidth: maxWidth), parentUsesSize: true);
      final remaining = maxWidth - _gap - leading.size.width;
      if (remaining >= _minDividerWidth) {
        _paintTrailing = true;
        trailing.layout(
          BoxConstraints(minWidth: remaining, maxWidth: remaining),
          parentUsesSize: true,
        );
        final totalHeight = math.max(leading.size.height, trailing.size.height);
        leadingData.offset = Offset(
          isRtl ? maxWidth - leading.size.width : 0,
          (totalHeight - leading.size.height) / 2,
        );
        trailingData.offset = Offset(
          isRtl ? 0 : leading.size.width + _gap,
          (totalHeight - trailing.size.height) / 2,
        );
        size = constraints.constrain(Size(maxWidth, totalHeight));
      } else {
        _paintTrailing = false;
        trailing.layout(BoxConstraints.tight(Size.zero), parentUsesSize: true);
        leadingData.offset = Offset(
          isRtl ? math.max(0.0, maxWidth - leading.size.width) : 0,
          0,
        );
        trailingData.offset = Offset.zero;
        size = constraints.constrain(Size(maxWidth, leading.size.height));
      }
      return;
    }

    _paintTrailing = true;
    if (!constraints.hasBoundedWidth) {
      leading.layout(const BoxConstraints(), parentUsesSize: true);
      trailing.layout(const BoxConstraints(), parentUsesSize: true);
      final totalWidth = leading.size.width + _gap + trailing.size.width;
      final totalHeight = math.max(leading.size.height, trailing.size.height);
      leadingData.offset = Offset(
        isRtl ? trailing.size.width + _gap : 0,
        (totalHeight - leading.size.height) / 2,
      );
      trailingData.offset = Offset(
        isRtl ? 0 : leading.size.width + _gap,
        (totalHeight - trailing.size.height) / 2,
      );
      size = constraints.constrain(Size(totalWidth, totalHeight));
      return;
    }

    final maxWidth = constraints.maxWidth;
    trailing.layout(BoxConstraints(maxWidth: maxWidth), parentUsesSize: true);
    final trailingSize = trailing.size;
    final remaining = maxWidth - _gap - trailingSize.width;

    if (remaining >= _minLeadingWidth(maxWidth)) {
      leading.layout(
        BoxConstraints(minWidth: remaining, maxWidth: remaining),
        parentUsesSize: true,
      );
      final totalHeight = math.max(leading.size.height, trailingSize.height);
      leadingData.offset = Offset(
        isRtl ? maxWidth - leading.size.width : 0,
        (totalHeight - leading.size.height) / 2,
      );
      trailingData.offset = Offset(
        isRtl ? 0 : maxWidth - trailingSize.width,
        (totalHeight - trailingSize.height) / 2,
      );
      size = constraints.constrain(Size(maxWidth, totalHeight));
    } else {
      leading.layout(
        BoxConstraints(minWidth: maxWidth, maxWidth: maxWidth),
        parentUsesSize: true,
      );
      leadingData.offset = Offset.zero;
      trailingData.offset = Offset(
        isRtl ? 0 : math.max(0.0, maxWidth - trailingSize.width),
        leading.size.height + _gap,
      );
      size = constraints.constrain(
        Size(maxWidth, leading.size.height + _gap + trailingSize.height),
      );
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    if (childCount == 2 && !_paintTrailing) {
      final leading = firstChild;
      if (leading == null) return false;
      final leadingData = leading.parentData! as _SectionHeaderParentData;
      return result.addWithPaintOffset(
        offset: leadingData.offset,
        position: position,
        hitTest: (BoxHitTestResult result, Offset transformed) {
          return leading.hitTest(result, position: transformed);
        },
      );
    }
    return defaultHitTestChildren(result, position: position);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (childCount == 2 && !_paintTrailing) {
      final leading = firstChild;
      if (leading != null) {
        final leadingData = leading.parentData! as _SectionHeaderParentData;
        context.paintChild(leading, leadingData.offset + offset);
      }
      return;
    }
    defaultPaint(context, offset);
  }
}

/// Shared Material 3 Expressive KPI / stat / metric card (`20dp` radius,
/// AMOLED hairline border, 4-dp padding grid).
class AppMetricCard extends StatelessWidget {
  const AppMetricCard({
    super.key,
    required this.label,
    required this.value,
    this.subtitle,
    this.icon,
    this.accentDotColor,
    this.backgroundColor,
    this.foregroundColor,
    this.onTap,
    this.compact = false,
    this.padding,
  });

  final String label;
  final String value;
  final String? subtitle;
  final IconData? icon;
  final Color? accentDotColor;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final VoidCallback? onTap;
  final bool compact;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final fg = foregroundColor ?? colors.onSurface;
    final fgMuted = foregroundColor != null
        ? foregroundColor!.withValues(alpha: 0.85)
        : colors.onSurfaceVariant;
    final resolvedPadding = padding ?? EdgeInsets.all(compact ? 12 : 16);

    final body = Padding(
      padding: resolvedPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              if (accentDotColor != null) ...[
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: accentDotColor,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
              ],
              if (icon != null) ...[
                Icon(icon, size: 18, color: fg),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: fgMuted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: compact ? 4 : 8),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style:
                (compact
                        ? theme.textTheme.titleMedium
                        : theme.textTheme.titleLarge)
                    ?.copyWith(color: fg, fontWeight: FontWeight.w700),
          ),
          if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              subtitle!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: fgMuted),
            ),
          ],
        ],
      ),
    );

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: backgroundColor ?? colors.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: amoledHairlineBorderSide(context),
      ),
      clipBehavior: Clip.antiAlias,
      child: onTap != null
          ? InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(20),
              child: body,
            )
          : body,
    );
  }
}

/// Semantic diff tone for [AppTagDiffChip].
enum AppTagDiffTone { added, removed, neutral, accent, warning }

/// Shared tag/source/version diff chip (`12dp` radius, `labelMedium`, compact
/// inline padding so tag clouds and diff lists stay dense without shrinking text).
class AppTagDiffChip extends StatelessWidget {
  const AppTagDiffChip({
    super.key,
    required this.label,
    this.tone = AppTagDiffTone.neutral,
    this.backgroundColor,
    this.foregroundColor,
    this.icon,
    this.onTap,
  });

  final String label;
  final AppTagDiffTone tone;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final IconData? icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final (defaultBg, defaultFg) = switch (tone) {
      AppTagDiffTone.added => (
        colors.primaryContainer,
        colors.onPrimaryContainer,
      ),
      AppTagDiffTone.removed => (
        colors.errorContainer,
        colors.onErrorContainer,
      ),
      AppTagDiffTone.warning => (
        colors.tertiaryContainer,
        colors.onTertiaryContainer,
      ),
      AppTagDiffTone.accent => (
        colors.secondaryContainer,
        colors.onSecondaryContainer,
      ),
      AppTagDiffTone.neutral => (
        colors.surfaceContainerHighest,
        colors.onSurfaceVariant,
      ),
    };

    final bg = backgroundColor ?? defaultBg;
    final fg = foregroundColor ?? defaultFg;
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 16, color: fg),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(
                color: fg,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );

    if (onTap == null) {
      return Material(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: amoledHairlineBorderSide(context, alpha: 0.35),
        ),
        clipBehavior: Clip.antiAlias,
        child: content,
      );
    }

    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: amoledHairlineBorderSide(context, alpha: 0.35),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(onTap: onTap, child: content),
    );
  }
}

/// Option descriptor for [AppSegmentedPillBar].
class AppSegmentedPillOption<T> {
  const AppSegmentedPillOption({
    required this.value,
    required this.label,
    this.icon,
    this.optionKey,
  });

  final T value;
  final String label;
  final IconData? icon;
  final Key? optionKey;
}

/// Compact Material 3 Expressive floating pill track selector used for screen
/// mode switching (Popular Archive, Reverse Image Search, Search Trends,
/// Forums, etc.).
///
/// Renders a centered, horizontally scrollable stadium track
/// (`surfaceContainerHigh`) containing smooth animated pills (`44 dp` track
/// height at `1.0×` text scale; expands gracefully at `2.0×` with zero clip).
///
/// Automatically registers a route-safe [AppHorizontalSwipePriority.modeTabs]
/// handler with any enclosing [AppHorizontalSwipeScope].
class AppSegmentedPillBar<T> extends StatefulWidget {
  const AppSegmentedPillBar({
    super.key,
    required this.options,
    required this.selectedValue,
    required this.onSelected,
    this.onReselected,
    this.padding = const EdgeInsets.fromLTRB(12, 4, 12, 8),
  });

  final List<AppSegmentedPillOption<T>> options;
  final T selectedValue;
  final ValueChanged<T> onSelected;
  final ValueChanged<T>? onReselected;
  final EdgeInsetsGeometry padding;

  @override
  State<AppSegmentedPillBar<T>> createState() => _AppSegmentedPillBarState<T>();
}

class _AppSegmentedPillBarState<T> extends State<AppSegmentedPillBar<T>> {
  AppHorizontalSwipeController? _swipeController;
  VoidCallback? _unregisterSwipe;
  bool _routeIsCurrent = true;

  bool _isSwipeActive() {
    if (!mounted || !_routeIsCurrent || widget.options.length < 2) {
      return false;
    }
    return widget.options.any((option) => option.value == widget.selectedValue);
  }

  bool _handleSwipeStep(int delta) {
    if (!mounted || !_routeIsCurrent || widget.options.length < 2) {
      return false;
    }
    final currentIndex = widget.options.indexWhere(
      (option) => option.value == widget.selectedValue,
    );
    if (currentIndex < 0) return false;
    final nextIndex = (currentIndex + delta).clamp(
      0,
      widget.options.length - 1,
    );
    if (nextIndex == currentIndex) return false;
    widget.onSelected(widget.options[nextIndex].value);
    return true;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeIsCurrent = ModalRoute.isCurrentOf(context) ?? true;
    final nextController = AppHorizontalSwipeScope.maybeOf(context);
    if (!identical(nextController, _swipeController)) {
      _unregisterSwipe?.call();
      _unregisterSwipe = null;
      _swipeController = nextController;
      if (nextController != null) {
        _unregisterSwipe = nextController.register(
          AppHorizontalSwipeHandler(
            priority: AppHorizontalSwipePriority.modeTabs,
            isActive: _isSwipeActive,
            onStep: _handleSwipeStep,
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    _unregisterSwipe?.call();
    _unregisterSwipe = null;
    _swipeController = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isAmoled = isAmoledDarkTheme(context);

    return Center(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: widget.padding,
        child: Material(
          color: colors.surfaceContainerHigh,
          shape: StadiumBorder(
            side: BorderSide(
              color: colors.outlineVariant.withValues(
                alpha: isAmoled ? 0.42 : 0.35,
              ),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < widget.options.length; i++) ...[
                  if (i > 0) const SizedBox(width: 4),
                  _AppSegmentedPillSegment<T>(
                    option: widget.options[i],
                    selected: widget.options[i].value == widget.selectedValue,
                    onTap: () {
                      final value = widget.options[i].value;
                      if (value != widget.selectedValue) {
                        widget.onSelected(value);
                      } else if (widget.onReselected != null) {
                        widget.onReselected!(value);
                      } else {
                        AppScrollToTopScope.scrollToTop(context);
                      }
                    },
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AppSegmentedPillSegment<T> extends StatelessWidget {
  const _AppSegmentedPillSegment({
    required this.option,
    required this.selected,
    required this.onTap,
  });

  final AppSegmentedPillOption<T> option;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final fg = selected ? colors.onPrimary : colors.onSurfaceVariant;

    return Semantics(
      selected: selected,
      button: true,
      label: option.label,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: option.optionKey,
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            constraints: const BoxConstraints(minHeight: 36, minWidth: 44),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: ShapeDecoration(
              shape: const StadiumBorder(),
              color: selected ? colors.primary : Colors.transparent,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (option.icon != null) ...[
                  Icon(option.icon, size: 16, color: fg),
                  const SizedBox(width: 8),
                ],
                Text(
                  option.label,
                  maxLines: 1,
                  softWrap: false,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: fg,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Option descriptor for [ListingFilterChipStrip].
class ListingFilterOption<T> {
  const ListingFilterOption({
    required this.value,
    required this.label,
    this.avatar,
    this.chipKey,
  });

  final T value;
  final String label;
  final Widget? avatar;
  final Key? chipKey;
}

/// Shared horizontally scrollable filter chip strip that expands naturally at
/// large text scales without clipping.
///
/// Automatically registers a route-safe [AppHorizontalSwipePriority.filterChips]
/// handler with any enclosing [AppHorizontalSwipeScope].
class ListingFilterChipStrip<T> extends StatefulWidget {
  const ListingFilterChipStrip({
    super.key,
    required List<ListingFilterOption<T>> this.options,
    required T this.selectedValue,
    required ValueChanged<T> this.onSelected,
    this.onReselected,
    this.padding = EdgeInsets.zero,
    this.spacing = 8,
  }) : chips = null;

  const ListingFilterChipStrip.chips({
    super.key,
    required List<Widget> this.chips,
    this.padding = EdgeInsets.zero,
    this.spacing = 8,
  }) : options = null,
       selectedValue = null,
       onSelected = null,
       onReselected = null;

  final List<ListingFilterOption<T>>? options;
  final T? selectedValue;
  final ValueChanged<T>? onSelected;
  final ValueChanged<T>? onReselected;
  final List<Widget>? chips;
  final EdgeInsetsGeometry padding;
  final double spacing;

  @override
  State<ListingFilterChipStrip<T>> createState() =>
      _ListingFilterChipStripState<T>();
}

Widget _unwrapChipDecorator(Widget widget) {
  var current = widget;
  while (true) {
    if (current is KeyedSubtree) {
      current = current.child;
    } else if (current is Tooltip && current.child != null) {
      current = current.child!;
    } else if (current is Padding && current.child != null) {
      current = current.child!;
    } else if (current is Semantics && current.child != null) {
      current = current.child!;
    } else if (current is Align && current.child != null) {
      current = current.child!;
    } else {
      return current;
    }
  }
}

class _SwipeableChipEntry {
  const _SwipeableChipEntry({required this.selected, required this.onSelected});

  final bool selected;
  final ValueChanged<bool> onSelected;
}

class _ListingFilterChipStripState<T> extends State<ListingFilterChipStrip<T>> {
  AppHorizontalSwipeController? _swipeController;
  VoidCallback? _unregisterSwipe;
  bool _routeIsCurrent = true;

  List<_SwipeableChipEntry> _extractSwitchableChips() {
    final rawChips = widget.chips;
    if (rawChips == null || rawChips.length < 2) {
      return const <_SwipeableChipEntry>[];
    }

    final choiceEntries = <_SwipeableChipEntry>[];
    final filterEntries = <_SwipeableChipEntry>[];
    for (final raw in rawChips) {
      final unwrapped = _unwrapChipDecorator(raw);
      if (unwrapped is ChoiceChip && unwrapped.onSelected != null) {
        choiceEntries.add(
          _SwipeableChipEntry(
            selected: unwrapped.selected,
            onSelected: unwrapped.onSelected!,
          ),
        );
      } else if (unwrapped is FilterChip && unwrapped.onSelected != null) {
        filterEntries.add(
          _SwipeableChipEntry(
            selected: unwrapped.selected,
            onSelected: unwrapped.onSelected!,
          ),
        );
      }
    }

    if (choiceEntries.length >= 2 && choiceEntries.any((e) => e.selected)) {
      return choiceEntries;
    }

    if (filterEntries.length >= 2) {
      var selectedCount = 0;
      for (final entry in filterEntries) {
        if (entry.selected) selectedCount++;
      }
      if (selectedCount == 1) {
        return filterEntries;
      }
    }

    return const <_SwipeableChipEntry>[];
  }

  bool _isSwipeActive() {
    if (!mounted || !_routeIsCurrent) return false;
    final options = widget.options;
    if (options != null) {
      if (options.length < 2 || widget.onSelected == null) return false;
      return options.any((option) => option.value == widget.selectedValue);
    }
    return _extractSwitchableChips().isNotEmpty;
  }

  bool _handleSwipeStep(int delta) {
    if (!mounted || !_routeIsCurrent) return false;
    final options = widget.options;
    if (options != null) {
      final onSelected = widget.onSelected;
      if (options.length < 2 || onSelected == null) return false;
      final currentIndex = options.indexWhere(
        (option) => option.value == widget.selectedValue,
      );
      if (currentIndex < 0) return false;
      final nextIndex = (currentIndex + delta).clamp(0, options.length - 1);
      if (nextIndex == currentIndex) return false;
      onSelected(options[nextIndex].value);
      return true;
    }

    final switchableChips = _extractSwitchableChips();
    if (switchableChips.length < 2) return false;
    final currentIndex = switchableChips.indexWhere((chip) => chip.selected);
    if (currentIndex < 0) return false;
    final nextIndex = (currentIndex + delta).clamp(
      0,
      switchableChips.length - 1,
    );
    if (nextIndex == currentIndex) return false;
    switchableChips[nextIndex].onSelected(true);
    return true;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeIsCurrent = ModalRoute.isCurrentOf(context) ?? true;
    final nextController = AppHorizontalSwipeScope.maybeOf(context);
    if (!identical(nextController, _swipeController)) {
      _unregisterSwipe?.call();
      _unregisterSwipe = null;
      _swipeController = nextController;
      if (nextController != null) {
        _unregisterSwipe = nextController.register(
          AppHorizontalSwipeHandler(
            priority: AppHorizontalSwipePriority.filterChips,
            isActive: _isSwipeActive,
            onStep: _handleSwipeStep,
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    _unregisterSwipe?.call();
    _unregisterSwipe = null;
    _swipeController = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final items =
        widget.chips ??
        [
          for (final option in widget.options!)
            ChoiceChip(
              key: option.chipKey,
              avatar: option.avatar,
              label: Text(option.label),
              selected: option.value == widget.selectedValue,
              backgroundColor: colors.surfaceContainerHigh,
              onSelected: (selected) {
                if (selected) {
                  widget.onSelected!(option.value);
                } else if (option.value == widget.selectedValue) {
                  if (widget.onReselected != null) {
                    widget.onReselected!(option.value);
                  } else {
                    AppScrollToTopScope.scrollToTop(context);
                  }
                }
              },
            ),
        ];

    return Center(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: widget.padding,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) SizedBox(width: widget.spacing),
              items[i],
            ],
          ],
        ),
      ),
    );
  }
}

/// Option descriptor for [ListingSortMenuButton].
class ListingSortOption<T> {
  const ListingSortOption({
    required this.value,
    required this.label,
    this.itemKey,
  });

  final T value;
  final String label;
  final Key? itemKey;
}

/// Shared sort menu button designed for `AppActionPill` (`padding: EdgeInsets.zero`
/// so it aligns to `44×44`, and non-dense `PopupMenuItem` rows with checkmarks).
class ListingSortMenuButton<T> extends StatelessWidget {
  const ListingSortMenuButton({
    super.key,
    required this.value,
    required this.options,
    required this.onSelected,
    this.tooltip = 'Sort',
    this.icon = Icons.sort_rounded,
  });

  final T value;
  final List<ListingSortOption<T>> options;
  final ValueChanged<T> onSelected;
  final String tooltip;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return PopupMenuButton<T>(
      padding: EdgeInsets.zero,
      tooltip: tooltip,
      initialValue: value,
      icon: Icon(icon),
      onSelected: (next) {
        if (next != value) onSelected(next);
      },
      itemBuilder: (context) => [
        for (final option in options)
          PopupMenuItem<T>(
            key: option.itemKey,
            value: option.value,
            child: Row(
              children: [
                Icon(
                  Icons.check_rounded,
                  size: 18,
                  color: option.value == value
                      ? colors.primary
                      : Colors.transparent,
                ),
                const SizedBox(width: 12),
                Flexible(
                  child: Text(
                    option.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
