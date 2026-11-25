import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../keyboard/app_keyboard_shortcuts.dart';
import 'expressive_ui.dart' show isAmoledDarkTheme;
import 'horizontal_swipe_scope.dart';

// ---------------------------------------------------------------------------
// Bottom chrome templates (see docs/DESIGN.md → "Bottom chrome").
//
// Every feed, listing, tool and staff screen builds its floating bottom area
// from these widgets so the pager pill, the action pill and the search bar are
// identical in size everywhere without colliding:
//
// Mobile (vertical AppActionPill):
//                                      [ ⚙ ]
//                                      [ ★ ]
//   [ ‹ Page N › ]                     [ ＋ ]  <- AppBottomUtilityRow
//   ( ☰  Search tags…              ✕  ⟳ )     <- AppBottomSearchBar
//
// Desktop (horizontal AppActionPill):
//   [ ‹ Page N › ]               [ ⚙  ★  ＋ ]  <- AppBottomUtilityRow
//   ( ☰  Search tags…              ✕  ⟳ )     <- AppBottomSearchBar
//
// In left-handed mode (`AppLeftHandedModeScope` / `mirrored: true`), the
// action pill flips to the left edge and the pager moves right.
// ---------------------------------------------------------------------------

/// Propagates `AppSettings.leftHandedMode` down the widget tree so every
/// [AppBottomUtilityRow] (including [ListingBottomSearchDock] and
/// [ListingFloatingBottomActions]) moves its vertical [AppActionPill] to the
/// left edge automatically in left-handed mode.
class AppLeftHandedModeScope extends InheritedWidget {
  const AppLeftHandedModeScope({
    super.key,
    required this.leftHandedMode,
    required super.child,
  });

  final bool leftHandedMode;

  static bool of(BuildContext context) {
    return context
            .dependOnInheritedWidgetOfExactType<AppLeftHandedModeScope>()
            ?.leftHandedMode ??
        false;
  }

  @override
  bool updateShouldNotify(AppLeftHandedModeScope oldWidget) =>
      oldWidget.leftHandedMode != leftHandedMode;
}

/// Propagates a [ValueListenable<bool>] down the widget tree so any descendant
/// [AppBottomSearchBar] suppresses automatic focus restoration while an
/// enclosing navigation drawer is open or closing.
class AppSearchFocusSuppressionScope extends InheritedWidget {
  const AppSearchFocusSuppressionScope({
    super.key,
    required this.suppressed,
    required super.child,
  });

  final ValueListenable<bool> suppressed;

  static ValueListenable<bool>? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<AppSearchFocusSuppressionScope>()
        ?.suppressed;
  }

  @override
  bool updateShouldNotify(AppSearchFocusSuppressionScope oldWidget) =>
      oldWidget.suppressed != suppressed;
}

/// Propagates a drawer-opening callback down the widget tree (provided by
/// `_DrawerSwipeHost` / `SearchScreen`) so every [ListingBottomSearchDock]
/// across all menus shows an interactive hamburger menu button instead of a
/// static search icon.
class AppDrawerOpenerScope extends InheritedWidget {
  const AppDrawerOpenerScope({
    super.key,
    required this.onOpenDrawer,
    required super.child,
  });

  final VoidCallback onOpenDrawer;

  static VoidCallback? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<AppDrawerOpenerScope>()
        ?.onOpenDrawer;
  }

  @override
  bool updateShouldNotify(AppDrawerOpenerScope oldWidget) =>
      onOpenDrawer != oldWidget.onOpenDrawer;
}

/// Wraps a pushed route's widget in the active navigation-drawer host (such as
/// `_DrawerSwipeHost`) so detail routes pushed from standalone sections inherit
/// the navigation drawer, horizontal swipe-to-open gesture, and
/// [AppDrawerOpenerScope].
typedef AppDrawerHostWrapper = Widget Function(Widget child);

/// Propagates an [AppDrawerHostWrapper] down the widget tree so routes pushed
/// from inside a drawer host (e.g. `ForumTopicDetailScreen`,
/// `WikiArticleDetailScreen`) can wrap themselves via [wrap] and retain
/// swipe-to-open navigation drawer support.
class AppDrawerHostScope extends InheritedWidget {
  const AppDrawerHostScope({
    super.key,
    required this.wrapChild,
    required super.child,
  });

  final AppDrawerHostWrapper wrapChild;

  static AppDrawerHostScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<AppDrawerHostScope>();
  }

  /// Wraps [child] in the nearest ancestor [AppDrawerHostScope] if present;
  /// otherwise returns [child] unchanged.
  static Widget wrap(BuildContext context, Widget child) {
    if (!context.mounted) return child;
    final scope = context.getInheritedWidgetOfExactType<AppDrawerHostScope>();
    if (scope == null) return child;
    return scope.wrapChild(child);
  }

  @override
  bool updateShouldNotify(AppDrawerHostScope oldWidget) =>
      wrapChild != oldWidget.wrapChild;
}

/// Fallback registry for opening the root navigation drawer from deeply nested
/// routes pushed without an enclosing [AppDrawerOpenerScope] (for example,
/// Staff Workbench sub-screens).
class AppRootDrawerOpener {
  static VoidCallback? _rootOpener;

  static void register(VoidCallback opener) {
    _rootOpener = opener;
  }

  static void unregister(VoidCallback opener) {
    if (identical(_rootOpener, opener)) {
      _rootOpener = null;
    }
  }

  static void openFrom(BuildContext context) {
    final opener = _rootOpener;
    if (opener == null) return;
    final navigator = Navigator.maybeOf(context);
    if (navigator != null && navigator.canPop()) {
      navigator.popUntil((route) => route.isFirst);
      WidgetsBinding.instance.addPostFrameCallback((_) => opener());
    } else {
      opener();
    }
  }
}

/// Width of the vertical action pill and minimum height of every floating pill.
const double kBottomChromePillHeight = 48;

/// Tap-target size of every icon button inside a pill.
const double kBottomChromeIconButtonSize = 44;

/// Minimum height of the floating [SearchBar].
const double kBottomChromeSearchBarHeight = 54;

/// Tap-target size of icon buttons inside the [SearchBar].
const double kBottomChromeSearchBarIconSize = 40;

/// Gap between stacked/adjacent bottom chrome items.
const double kBottomChromeGap = 8;

/// Maximum width of the bottom chrome on wide screens.
const double kBottomChromeMaxWidth = 720;

/// Elevation shared by floating pills and the floating search bar.
const double kBottomChromeElevation = 3;

/// Whether the visible `[ ‹ Page N › ]` page switcher pill should be shown.
///
/// Desktop platforms (`Linux`, `Windows`, `macOS`) display the pager pill for
/// mouse/pointer interaction; phone/mobile platforms (`Android`, `iOS`) hide
/// the page switcher everywhere and use horizontal swipe gestures instead.
bool shouldShowPageSwitcher(BuildContext context) =>
    isDesktopPlatform(Theme.of(context).platform);

OverlayEntry? _activeTransientPageOverlay;

/// Shows a brief, non-interactive `Page N` floating stadium pill on mobile
/// when a swipe gesture switches pages so users see immediate confirmation
/// without permanent page-switcher chrome.
void showTransientPageIndicator(BuildContext context, int page) {
  if (!context.mounted) return;
  final overlay = Overlay.maybeOf(context);
  if (overlay == null) return;

  final previous = _activeTransientPageOverlay;
  _activeTransientPageOverlay = null;
  if (previous != null && previous.mounted) {
    previous.remove();
  }

  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (overlayContext) => _TransientPageBadge(
      key: ValueKey('transient_page_badge_$page'),
      page: page,
      onDone: () {
        if (identical(_activeTransientPageOverlay, entry)) {
          _activeTransientPageOverlay = null;
        }
        if (entry.mounted) {
          entry.remove();
        }
      },
    ),
  );
  _activeTransientPageOverlay = entry;
  overlay.insert(entry);
}

class _TransientPageBadge extends StatefulWidget {
  const _TransientPageBadge({
    super.key,
    required this.page,
    required this.onDone,
  });

  final int page;
  final VoidCallback onDone;

  @override
  State<_TransientPageBadge> createState() => _TransientPageBadgeState();
}

class _TransientPageBadgeState extends State<_TransientPageBadge>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 950),
    )
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          widget.onDone();
        }
      })
      ..forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  double _opacityFor(double t) {
    if (t < 0.14) return (t / 0.14).clamp(0.0, 1.0);
    if (t > 0.72) return ((1.0 - t) / 0.28).clamp(0.0, 1.0);
    return 1.0;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final topInset = MediaQuery.paddingOf(context).top;
    return Positioned(
      top: topInset + 16,
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, child) => Opacity(
            opacity: _opacityFor(_controller.value),
            child: child,
          ),
          child: Center(
            child: Material(
              key: const ValueKey('transient_page_indicator'),
              color: colors.inverseSurface,
              elevation: kBottomChromeElevation,
              shape: const StadiumBorder(),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Text(
                  'Page ${widget.page}',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: colors.onInverseSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Floating rounded pill (stadium) with the shared border, elevation, height
/// and icon-button sizing. Building block for [AppActionPill] and
/// [AppPagerPill].
class AppBottomPill extends StatelessWidget {
  const AppBottomPill({
    super.key,
    required this.child,
    this.floating = true,
    this.padding = EdgeInsets.zero,
  });

  final Widget child;
  final bool floating;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final isAmoled = isAmoledDarkTheme(context);
    final inheritedIconButtonTheme = IconButtonTheme.of(context);
    final baseIconStyle = inheritedIconButtonTheme.style ?? const ButtonStyle();
    final pillIconColor = WidgetStateProperty.resolveWith<Color>((states) {
      if (states.contains(WidgetState.disabled)) {
        return colors.onSurface.withValues(alpha: 0.38);
      }
      return colors.onSurfaceVariant;
    });
    return Material(
      color: colors.surfaceContainerHigh,
      elevation: floating ? kBottomChromeElevation : 0,
      shape: StadiumBorder(
        side: BorderSide(
          color: colors.outlineVariant.withValues(
            alpha: isAmoled ? 0.42 : 0.35,
          ),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: IconTheme.merge(
        data: IconThemeData(color: colors.onSurfaceVariant, size: 24),
        child: IconButtonTheme(
          data: IconButtonThemeData(
            variant: inheritedIconButtonTheme.variant,
            style: baseIconStyle.copyWith(
              foregroundColor: pillIconColor,
              iconSize: const WidgetStatePropertyAll(24),
              padding: const WidgetStatePropertyAll(EdgeInsets.zero),
              minimumSize: const WidgetStatePropertyAll(
                Size.square(kBottomChromeIconButtonSize),
              ),
              fixedSize: const WidgetStatePropertyAll(
                Size.square(kBottomChromeIconButtonSize),
              ),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.standard,
            ),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minWidth: kBottomChromePillHeight,
              minHeight: kBottomChromePillHeight,
            ),
            child: Padding(padding: padding, child: child),
          ),
        ),
      ),
    );
  }
}

/// Floating pill holding every search bar button except Hamburger Menu and
/// Send/Search (Filters, Save this search, Semantic search, Sort, Create,
/// Clear, and Refresh at the far right).
///
/// Defaults to [Axis.horizontal] (`Row`, `48 dp` high) across both mobile and
/// desktop platforms. Pass [axis] to override explicitly. Pass plain
/// [IconButton]s, `ListingSortMenuButton<T>`, or
/// `PopupMenuButton(padding: EdgeInsets.zero, icon: ...)` — callers should not
/// pass `visualDensity: VisualDensity.compact` or `padding: EdgeInsets.all(8)`.
/// The pill locks every action button to the shared 44×44 size.
class AppActionPill extends StatelessWidget {
  const AppActionPill({
    super.key,
    required this.actions,
    this.floating = true,
    this.axis,
  });

  final List<Widget> actions;
  final bool floating;
  final Axis? axis;

  @override
  Widget build(BuildContext context) {
    final effectiveAxis = axis ?? Axis.horizontal;
    final slots = [for (final action in actions) _PillSlot(child: action)];

    return AppBottomPill(
      floating: floating,
      padding: effectiveAxis == Axis.horizontal
          ? const EdgeInsets.symmetric(horizontal: 4)
          : const EdgeInsets.symmetric(vertical: 4),
      child: effectiveAxis == Axis.horizontal
          ? SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: slots,
              ),
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: slots,
            ),
    );
  }
}

/// Gives every action in an [AppActionPill] the same 44×44 minimum footprint,
/// even when a caller passes a compact-density button.
class _PillSlot extends StatelessWidget {
  const _PillSlot({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(
        minWidth: kBottomChromeIconButtonSize,
        minHeight: kBottomChromeIconButtonSize,
      ),
      child: Center(widthFactor: 1, heightFactor: 1, child: child),
    );
  }
}

/// Swipeable and tappable `[ ‹ Page N › ]` pill.
///
/// - Tap the chevrons to step pages.
/// - Swipe right-to-left for the next page, left-to-right for the previous.
/// - Tap `Page N` to jump when [onTapPage] is non-null.
class AppPagerPill extends StatefulWidget {
  const AppPagerPill({
    super.key,
    required this.page,
    required this.canGoPrevious,
    required this.canGoNext,
    required this.onPrevious,
    required this.onNext,
    this.onTapPage,
    this.floating = true,
    this.prevKey,
    this.nextKey,
    this.indicatorKey,
  });

  final int page;
  final bool canGoPrevious;
  final bool canGoNext;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback? onTapPage;
  final bool floating;
  final Key? prevKey;
  final Key? nextKey;
  final Key? indicatorKey;

  @override
  State<AppPagerPill> createState() => _AppPagerPillState();
}

class _AppPagerPillState extends State<AppPagerPill> {
  double _dragOffset = 0;

  void _onDragUpdate(DragUpdateDetails details) {
    setState(() {
      _dragOffset = (_dragOffset + details.delta.dx).clamp(-36.0, 36.0);
    });
  }

  void _onDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final offset = _dragOffset;
    setState(() => _dragOffset = 0);

    // Swipe right-to-left -> Next page.
    if ((velocity < -250 || offset <= -24) && widget.canGoNext) {
      widget.onNext();
      return;
    }
    // Swipe left-to-right -> Previous page.
    if ((velocity > 250 || offset >= 24) && widget.canGoPrevious) {
      widget.onPrevious();
    }
  }

  void _onDragCancel() {
    if (_dragOffset != 0) {
      setState(() => _dragOffset = 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: (_) {
        AppHorizontalSwipeScope.maybeOf(context)?.suppressCurrentGesture();
      },
      onHorizontalDragUpdate: _onDragUpdate,
      onHorizontalDragEnd: _onDragEnd,
      onHorizontalDragCancel: _onDragCancel,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        transform: Matrix4.translationValues(_dragOffset, 0, 0),
        child: AppBottomPill(
          floating: widget.floating,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              IconButton(
                key: widget.prevKey,
                tooltip: AppShortcutCatalog.tooltipWithShortcut(
                  'Previous page',
                  'PageUp',
                  platform: theme.platform,
                ),
                onPressed: widget.canGoPrevious ? widget.onPrevious : null,
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              Flexible(
                child: InkWell(
                  key: widget.indicatorKey,
                  borderRadius: BorderRadius.circular(20),
                  onTap: widget.onTapPage,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    child: Text(
                      'Page ${widget.page}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge,
                    ),
                  ),
                ),
              ),
              IconButton(
                key: widget.nextKey,
                tooltip: AppShortcutCatalog.tooltipWithShortcut(
                  'Next page',
                  'PageDown',
                  platform: theme.platform,
                ),
                onPressed: widget.canGoNext ? widget.onNext : null,
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Standard clear (×) button for search controls.
class AppSearchBarClearButton extends StatelessWidget {
  const AppSearchBarClearButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final platform = Theme.of(context).platform;
    return IconButton(
      tooltip: AppShortcutCatalog.tooltipWithShortcut(
        'Clear search',
        'Ctrl+Shift+X',
        platform: platform,
      ),
      onPressed: onPressed,
      icon: const Icon(Icons.close_rounded),
    );
  }
}

/// Standard send / submit button (`Icons.send_rounded`) inside an
/// [AppBottomSearchBar] that submits the currently typed search query.
class AppSearchBarSubmitButton extends StatelessWidget {
  const AppSearchBarSubmitButton({
    super.key,
    required this.onPressed,
    this.tooltip = 'Search',
  });

  final VoidCallback? onPressed;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: const Icon(Icons.send_rounded),
    );
  }
}

/// The floating Material 3 search bar used by every screen with search.
///
/// Inside the bar there is only a leading widget (menu / search icon) and
/// trailing Clear + Refresh buttons. Everything else belongs in the
/// [AppActionPill] directly above (see [AppBottomUtilityRow]).
///
/// Automatically suppresses focus restoration when another route, dialog,
/// sheet, or navigation drawer covers and then reveals this screen so returning
/// from routes or switching sections never opens the soft keyboard unexpectedly.
class AppBottomSearchBar extends StatefulWidget {
  const AppBottomSearchBar({
    super.key,
    required this.controller,
    required this.hintText,
    this.searchBarKey,
    this.focusNode,
    this.onTap,
    this.onChanged,
    this.onSubmitted,
    this.leading,
    this.trailing,
    this.floating = true,
    this.suppressFocus = false,
  });

  final TextEditingController controller;
  final String hintText;
  final Key? searchBarKey;
  final FocusNode? focusNode;
  final VoidCallback? onTap;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final Widget? leading;
  final List<Widget>? trailing;
  final bool floating;
  final bool suppressFocus;

  @override
  State<AppBottomSearchBar> createState() => _AppBottomSearchBarState();
}

class _AppBottomSearchBarState extends State<AppBottomSearchBar> {
  ValueListenable<bool>? _scopeSuppressed;
  bool _routeIsCurrent = true;
  bool _pendingRouteReturnReenable = false;

  bool get _shouldSuppressFocus =>
      !_routeIsCurrent ||
      _pendingRouteReturnReenable ||
      widget.suppressFocus ||
      (_scopeSuppressed?.value ?? false);

  void _onScopeSuppressionChanged() {
    if (!mounted) return;
    setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

    final nextScope = AppSearchFocusSuppressionScope.maybeOf(context);
    if (!identical(nextScope, _scopeSuppressed)) {
      _scopeSuppressed?.removeListener(_onScopeSuppressionChanged);
      _scopeSuppressed = nextScope;
      _scopeSuppressed?.addListener(_onScopeSuppressionChanged);
    }

    final nextIsCurrent = ModalRoute.isCurrentOf(context) ?? true;
    final wasCurrent = _routeIsCurrent;
    _routeIsCurrent = nextIsCurrent;
    if (!nextIsCurrent) {
      _pendingRouteReturnReenable = false;
    } else if (!wasCurrent) {
      // Keep descendants excluded from focus for the route-return
      // reconciliation frame so ModalRoute's FocusScopeNode evicts the search
      // bar instead of restoring focus and popping open the keyboard.
      _pendingRouteReturnReenable = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_pendingRouteReturnReenable) return;
        setState(() => _pendingRouteReturnReenable = false);
      });
    }
  }

  @override
  void dispose() {
    _scopeSuppressed?.removeListener(_onScopeSuppressionChanged);
    _scopeSuppressed = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final isAmoled = isAmoledDarkTheme(context);
    final inheritedIconButtonTheme = IconButtonTheme.of(context);
    final baseIconStyle = inheritedIconButtonTheme.style ?? const ButtonStyle();
    final barIconTheme = IconButtonThemeData(
      variant: inheritedIconButtonTheme.variant,
      style: baseIconStyle.copyWith(
        foregroundColor: WidgetStateProperty.resolveWith<Color>((states) {
          if (states.contains(WidgetState.disabled)) {
            return colors.onSurface.withValues(alpha: 0.38);
          }
          return colors.onSurfaceVariant;
        }),
        iconSize: const WidgetStatePropertyAll(24),
        padding: const WidgetStatePropertyAll(EdgeInsets.zero),
        minimumSize: const WidgetStatePropertyAll(
          Size.square(kBottomChromeSearchBarIconSize),
        ),
        fixedSize: const WidgetStatePropertyAll(
          Size.square(kBottomChromeSearchBarIconSize),
        ),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.standard,
      ),
    );

    final rawLeading = widget.leading;
    final alignedLeading = (rawLeading is Icon || rawLeading is Badge)
        ? SizedBox.square(
            dimension: kBottomChromeSearchBarIconSize,
            child: Center(child: rawLeading),
          )
        : rawLeading;

    return IconButtonTheme(
      data: barIconTheme,
      child: ExcludeFocus(
        excluding: _shouldSuppressFocus,
        child: SearchBar(
          key: widget.searchBarKey,
          controller: widget.controller,
          focusNode: widget.focusNode,
          autoFocus: false,
          hintText: widget.hintText,
          onTap: widget.onTap,
          onChanged: widget.onChanged,
          onSubmitted: widget.onSubmitted,
          constraints: const BoxConstraints(
            minWidth: 0,
            maxWidth: kBottomChromeMaxWidth,
            minHeight: kBottomChromeSearchBarHeight,
          ),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 6),
          ),
          elevation: WidgetStatePropertyAll(
            widget.floating ? kBottomChromeElevation : 0,
          ),
          side: WidgetStatePropertyAll(
            BorderSide(
              color: colors.outlineVariant.withValues(
                alpha: isAmoled ? 0.42 : (widget.floating ? 0.35 : 0.45),
              ),
            ),
          ),
          leading: alignedLeading,
          trailing: (widget.trailing == null || widget.trailing!.isEmpty)
              ? null
              : widget.trailing,
        ),
      ),
    );
  }
}

/// The row directly above the search bar: an optional `[ ‹ Page N › ]`
/// [pager] and an optional right-aligned vertical [trailing] [AppActionPill].
///
/// Because [AppActionPill] stacks vertically (`48 dp` wide), both sit flush to
/// the bottom edge above the search bar without colliding. When [mirrored] is
/// omitted (`null`), it automatically reads [AppLeftHandedModeScope.of] so
/// left-handed mode flips the vertical action pill to the left edge everywhere.
class AppBottomUtilityRow extends StatelessWidget {
  const AppBottomUtilityRow({
    super.key,
    this.pager,
    this.trailing,
    this.mirrored,
  });

  final Widget? pager;
  final Widget? trailing;
  final bool? mirrored;

  @override
  Widget build(BuildContext context) {
    final textHeight = MediaQuery.textScalerOf(context).scale(16);
    final minRowHeight = math.max(kBottomChromePillHeight, textHeight + 28.0);
    final effectiveMirrored = mirrored ?? AppLeftHandedModeScope.of(context);

    return _UtilityRowRenderWidget(
      gap: kBottomChromeGap,
      minRowHeight: minRowHeight,
      hasPager: pager != null,
      hasTrailing: trailing != null,
      mirrored: effectiveMirrored,
      children: [?pager, ?trailing],
    );
  }
}

class _UtilityRowParentData extends ContainerBoxParentData<RenderBox> {}

class _UtilityRowRenderWidget extends MultiChildRenderObjectWidget {
  const _UtilityRowRenderWidget({
    required this.gap,
    required this.minRowHeight,
    required this.hasPager,
    required this.hasTrailing,
    required this.mirrored,
    required super.children,
  });

  final double gap;
  final double minRowHeight;
  final bool hasPager;
  final bool hasTrailing;
  final bool mirrored;

  @override
  RenderObject createRenderObject(BuildContext context) {
    return _RenderUtilityRow(
      gap: gap,
      minRowHeight: minRowHeight,
      hasPager: hasPager,
      hasTrailing: hasTrailing,
      mirrored: mirrored,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderUtilityRow renderObject,
  ) {
    renderObject
      ..gap = gap
      ..minRowHeight = minRowHeight
      ..hasPager = hasPager
      ..hasTrailing = hasTrailing
      ..mirrored = mirrored;
  }
}

class _RenderUtilityRow extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _UtilityRowParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _UtilityRowParentData> {
  _RenderUtilityRow({
    required double gap,
    required double minRowHeight,
    required bool hasPager,
    required bool hasTrailing,
    required bool mirrored,
  }) : this._(gap, minRowHeight, hasPager, hasTrailing, mirrored);

  _RenderUtilityRow._(
    this._gap,
    this._minRowHeight,
    this._hasPager,
    this._hasTrailing,
    this._mirrored,
  );

  bool _mirrored;
  bool get mirrored => _mirrored;
  set mirrored(bool value) {
    if (_mirrored == value) return;
    _mirrored = value;
    markNeedsLayout();
  }

  double _gap;
  double get gap => _gap;
  set gap(double value) {
    if (_gap == value) return;
    _gap = value;
    markNeedsLayout();
  }

  double _minRowHeight;
  double get minRowHeight => _minRowHeight;
  set minRowHeight(double value) {
    if (_minRowHeight == value) return;
    _minRowHeight = value;
    markNeedsLayout();
  }

  bool _hasPager;
  bool get hasPager => _hasPager;
  set hasPager(bool value) {
    if (_hasPager == value) return;
    _hasPager = value;
    markNeedsLayout();
  }

  bool _hasTrailing;
  bool get hasTrailing => _hasTrailing;
  set hasTrailing(bool value) {
    if (_hasTrailing == value) return;
    _hasTrailing = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _UtilityRowParentData) {
      child.parentData = _UtilityRowParentData();
    }
  }

  (RenderBox?, RenderBox?) _resolveSlots() {
    final RenderBox? pagerChild = _hasPager ? firstChild : null;
    final RenderBox? trailingChild = _hasTrailing
        ? (_hasPager && pagerChild != null
              ? childAfter(pagerChild)
              : firstChild)
        : null;
    return (pagerChild, trailingChild);
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final maxWidth = constraints.maxWidth.isFinite ? constraints.maxWidth : 0.0;
    final childConstraints = BoxConstraints(maxWidth: maxWidth);
    final (pagerChild, trailingChild) = _resolveSlots();

    if (pagerChild != null && trailingChild != null) {
      final trailingSize = trailingChild.getDryLayout(childConstraints);
      final availableForPager = maxWidth - trailingSize.width - _gap;
      final isWideTrailing = trailingSize.width > kBottomChromePillHeight + 4;
      final minPagerWidth = isWideTrailing
          ? math.max(120.0, pagerChild.getDryLayout(childConstraints).width)
          : 120.0;
      if (availableForPager >= minPagerWidth) {
        final pagerSize = pagerChild.getDryLayout(
          BoxConstraints(maxWidth: availableForPager),
        );
        final totalHeight = math.max(
          _minRowHeight,
          math.max(pagerSize.height, trailingSize.height),
        );
        return constraints.constrain(Size(maxWidth, totalHeight));
      }
      final pagerSize = pagerChild.getDryLayout(childConstraints);
      return constraints.constrain(
        Size(maxWidth, pagerSize.height + _gap + trailingSize.height),
      );
    } else if (pagerChild != null) {
      final pagerSize = pagerChild.getDryLayout(childConstraints);
      return constraints.constrain(
        Size(maxWidth, math.max(_minRowHeight, pagerSize.height)),
      );
    } else if (trailingChild != null) {
      final trailingSize = trailingChild.getDryLayout(childConstraints);
      return constraints.constrain(
        Size(maxWidth, math.max(_minRowHeight, trailingSize.height)),
      );
    }
    return constraints.constrain(Size(maxWidth, 0));
  }

  @override
  void performLayout() {
    final maxWidth = constraints.maxWidth.isFinite ? constraints.maxWidth : 0.0;
    final childConstraints = BoxConstraints(maxWidth: maxWidth);
    final (pagerChild, trailingChild) = _resolveSlots();

    if (pagerChild != null && trailingChild != null) {
      trailingChild.layout(childConstraints, parentUsesSize: true);
      final trailingSize = trailingChild.size;
      final availableForPager = maxWidth - trailingSize.width - _gap;
      final isWideTrailing = trailingSize.width > kBottomChromePillHeight + 4;
      final minPagerWidth = isWideTrailing
          ? math.max(120.0, pagerChild.getDryLayout(childConstraints).width)
          : 120.0;
      final pagerData = pagerChild.parentData! as _UtilityRowParentData;
      final trailingData = trailingChild.parentData! as _UtilityRowParentData;

      if (availableForPager >= minPagerWidth) {
        pagerChild.layout(
          BoxConstraints(maxWidth: availableForPager),
          parentUsesSize: true,
        );
        final pagerSize = pagerChild.size;
        final totalHeight = math.max(
          _minRowHeight,
          math.max(pagerSize.height, trailingSize.height),
        );
        final trailingX = math.max(0.0, maxWidth - trailingSize.width);
        final idealPagerX = (maxWidth - pagerSize.width) / 2;
        final maxPagerX = trailingX - _gap - pagerSize.width;
        final pagerX = math
            .min(idealPagerX, maxPagerX)
            .clamp(0.0, math.max(0.0, maxWidth - pagerSize.width))
            .toDouble();
        pagerData.offset = Offset(pagerX, totalHeight - pagerSize.height);
        trailingData.offset = Offset(
          trailingX,
          totalHeight - trailingSize.height,
        );
        size = constraints.constrain(Size(maxWidth, totalHeight));
      } else {
        pagerChild.layout(childConstraints, parentUsesSize: true);
        final pagerSize = pagerChild.size;
        final pagerX = math.max(0.0, (maxWidth - pagerSize.width) / 2);
        final trailingX = math.max(0.0, maxWidth - trailingSize.width);
        pagerData.offset = Offset(pagerX, 0);
        trailingData.offset = Offset(trailingX, pagerSize.height + _gap);
        size = constraints.constrain(
          Size(maxWidth, pagerSize.height + _gap + trailingSize.height),
        );
      }
    } else if (pagerChild != null) {
      pagerChild.layout(childConstraints, parentUsesSize: true);
      final pagerSize = pagerChild.size;
      final totalHeight = math.max(_minRowHeight, pagerSize.height);
      final pagerData = pagerChild.parentData! as _UtilityRowParentData;
      pagerData.offset = Offset(
        math.max(0.0, (maxWidth - pagerSize.width) / 2),
        (totalHeight - pagerSize.height) / 2,
      );
      size = constraints.constrain(Size(maxWidth, totalHeight));
    } else if (trailingChild != null) {
      trailingChild.layout(childConstraints, parentUsesSize: true);
      final trailingSize = trailingChild.size;
      final totalHeight = math.max(_minRowHeight, trailingSize.height);
      final trailingData = trailingChild.parentData! as _UtilityRowParentData;
      trailingData.offset = Offset(
        math.max(0.0, maxWidth - trailingSize.width),
        (totalHeight - trailingSize.height) / 2,
      );
      size = constraints.constrain(Size(maxWidth, totalHeight));
    } else {
      size = constraints.constrain(Size(maxWidth, 0));
    }

    if (_mirrored) {
      for (final child in [pagerChild, trailingChild]) {
        if (child == null) continue;
        final data = child.parentData! as _UtilityRowParentData;
        data.offset = Offset(
          maxWidth - data.offset.dx - child.size.width,
          data.offset.dy,
        );
      }
    }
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
