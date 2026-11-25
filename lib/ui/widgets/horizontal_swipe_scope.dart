import 'dart:async' show unawaited;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Priority tiers for content-area horizontal swipe navigation.
///
/// Higher-priority controls (smaller [index]) take precedence when a screen
/// hosts multiple switchable chrome elements.
///
/// [pager] takes top priority whenever a screen has multiple pages so phone
/// users (where the visible pager pill is hidden) can always swipe between
/// pages; on single-page or non-paginated screens, swipes step [modeTabs] or
/// [filterChips] instead.
enum AppHorizontalSwipePriority {
  /// Paginated listing / feed page switching (`ListingBottomSearchDock`,
  /// `ListingFloatingBottomActions`, or standalone `ListingPagerBar`).
  pager,

  /// Top-level screen mode tabs (`AppSegmentedPillBar`, e.g. Upload Post,
  /// Reverse Search, Popular Archive, Search Trends, Admin Governance).
  modeTabs,

  /// Horizontal filter chip strips (`ListingFilterChipStrip`) on non-paginated
  /// or single-page screens.
  filterChips,
}

/// Width of the hamburger-menu proximity zone on phones where an inward
/// horizontal swipe opens the navigation drawer instead of switching pages or
/// internal menus.
///
/// Sized comfortably past Android's ~24dp system-back gesture strip (`~104dp`
/// on typical phones, clamped to `[84, 112]` / 28% of viewport width).
double hamburgerMenuSwipeZoneWidth(double screenWidth) {
  if (screenWidth <= 0) return 96.0;
  return (screenWidth * 0.28).clamp(84.0, 112.0);
}

/// Registration descriptor for a swipeable control inside an
/// [AppHorizontalSwipeScope].
class AppHorizontalSwipeHandler {
  const AppHorizontalSwipeHandler({
    required this.priority,
    required this.onStep,
    this.isActive,
  });

  /// Precedence tier of this handler.
  final AppHorizontalSwipePriority priority;

  /// Invoked when a horizontal swipe completes.
  ///
  /// - `delta == 1`: swipe right-to-left (next tab / filter / page).
  /// - `delta == -1`: swipe left-to-right (previous tab / filter / page).
  ///
  /// Returns `true` if the control stepped to a new selection/page.
  final bool Function(int delta) onStep;

  /// Optional predicate indicating whether this handler currently owns swipe
  /// navigation at its [priority] tier (for example, it is on the active route
  /// and currently presents multiple switchable options).
  ///
  /// When non-null:
  /// - Returning `false` skips this handler without blocking lower-priority
  ///   handlers.
  /// - Returning `true` claims [priority] so hitting the first or last tab or
  ///   filter stops cleanly instead of falling through to a lower-priority
  ///   control (such as paging).
  final bool Function()? isActive;
}

class _RegisteredSwipeEntry {
  _RegisteredSwipeEntry(this.handler);

  final AppHorizontalSwipeHandler handler;
}

/// Coordinates content-area horizontal swipe handlers for a screen subtree.
class AppHorizontalSwipeController {
  final List<_RegisteredSwipeEntry> _entries = <_RegisteredSwipeEntry>[];
  int _suppressionToken = 0;

  /// Whether at least one handler is currently registered.
  bool get hasHandlers => _entries.isNotEmpty;

  /// Monotonically increasing counter bumped whenever a child horizontal drag
  /// control (such as `AppPagerPill` or a date-switcher pill) claims the
  /// current pointer gesture so outer passive swipe detection does not
  /// double-fire.
  int get suppressionToken => _suppressionToken;

  /// Marks the currently active pointer gesture as already handled by a child
  /// horizontal drag control.
  void suppressCurrentGesture() {
    _suppressionToken++;
  }

  /// Registers [handler] sorted by [AppHorizontalSwipePriority] and returns an
  /// idempotent disposer that unregisters it.
  VoidCallback register(AppHorizontalSwipeHandler handler) {
    final entry = _RegisteredSwipeEntry(handler);
    _entries.add(entry);
    _entries.sort(
      (a, b) => a.handler.priority.index.compareTo(b.handler.priority.index),
    );
    var disposed = false;
    return () {
      if (disposed) return;
      disposed = true;
      _entries.remove(entry);
    };
  }

  /// Attempts to step registered handlers in priority order.
  ///
  /// - `delta == 1`: next (swipe right-to-left).
  /// - `delta == -1`: previous (swipe left-to-right).
  ///
  /// Returns `true` on the first handler that steps and triggers
  /// [HapticFeedback.selectionClick].
  bool handleSwipeStep(int delta) {
    if (delta == 0 || _entries.isEmpty) return false;
    final normalizedDelta = delta > 0 ? 1 : -1;
    final snapshot = List<_RegisteredSwipeEntry>.of(_entries);
    AppHorizontalSwipePriority? claimedPriority;
    for (final entry in snapshot) {
      final handler = entry.handler;
      if (claimedPriority != null &&
          handler.priority.index > claimedPriority.index) {
        break;
      }
      final activeCheck = handler.isActive;
      if (activeCheck != null) {
        if (!activeCheck()) continue;
        claimedPriority ??= handler.priority;
      }
      if (handler.onStep(normalizedDelta)) {
        unawaited(HapticFeedback.selectionClick());
        return true;
      }
    }
    return false;
  }
}

/// Provides an [AppHorizontalSwipeController] to descendant mode bars, filter
/// strips, and listing docks so they automatically participate in content-area
/// horizontal swipe navigation.
class AppHorizontalSwipeScope extends InheritedWidget {
  const AppHorizontalSwipeScope({
    super.key,
    required this.controller,
    required super.child,
  });

  final AppHorizontalSwipeController controller;

  static AppHorizontalSwipeController? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<AppHorizontalSwipeScope>()
        ?.controller;
  }

  @override
  bool updateShouldNotify(AppHorizontalSwipeScope oldWidget) =>
      !identical(controller, oldWidget.controller);
}

/// Passively detects deliberate horizontal swipes across a screen body using
/// raw pointer events ([Listener]) + [NotificationListener] so it **never**
/// enters Flutter's Gesture Arena or competes with vertical scrolling,
/// `Scaffold` drawer edge-drags, or inner horizontal scrollers (such as
/// `CollectionPreviewStrip`, `ListingFilterChipStrip`, or `AppPagerPill`).
///
/// - Swipe right-to-left dispatches `delta = 1` (next tab/filter/page).
/// - Swipe left-to-right dispatches `delta = -1` (previous tab/filter/page).
///
/// When [onStep] is provided, it is invoked directly; otherwise the swipe is
/// forwarded to [controller] or the nearest ancestor [AppHorizontalSwipeScope].
class AppHorizontalSwipeDetector extends StatefulWidget {
  const AppHorizontalSwipeDetector({
    super.key,
    required this.child,
    this.onStep,
    this.controller,
    this.onOpenDrawer,
    this.drawerOnRight = false,
    this.drawerZoneWidth,
    this.oppositeEdgeExclusionWidth = 20.0,
    this.enabled = true,
    this.excludeScreenEdges = true,
    this.edgeExclusionWidth = 72.0,
    this.minSwipeDistance = 48.0,
    this.minSwipeVelocity = 300.0,
    this.horizontalDominanceRatio = 1.8,
  });

  final Widget child;

  /// Optional direct swipe callback (`1` = next, `-1` = previous).
  ///
  /// When null, dispatches to [controller] or
  /// `AppHorizontalSwipeScope.maybeOf(context)?.handleSwipeStep(delta)`.
  final ValueChanged<int>? onStep;

  /// Optional explicit controller override when [onStep] is null.
  final AppHorizontalSwipeController? controller;

  /// Optional callback invoked on phones when a swipe starts close to the
  /// hamburger-menu side of the screen (left side in normal mode, right side
  /// when [drawerOnRight] is `true`) and moves inward toward the screen center.
  ///
  /// When non-null, swipes starting *outside* the hamburger-menu proximity zone
  /// switch pages or internal menus instead of opening the drawer.
  final VoidCallback? onOpenDrawer;

  /// Whether the hamburger menu & navigation drawer live on the right edge
  /// (`AppSettings.leftHandedMode`).
  final bool drawerOnRight;

  /// Optional explicit width of the hamburger-menu proximity strip. Defaults
  /// to [hamburgerMenuSwipeZoneWidth] when [onOpenDrawer] is provided.
  final double? drawerZoneWidth;

  /// Thin system-back margin on the opposite (non-drawer) screen edge when
  /// [onOpenDrawer] is provided and [excludeScreenEdges] is `true`.
  final double oppositeEdgeExclusionWidth;

  /// When `false`, horizontal swipe detection is disabled completely so inner
  /// drag interactions (such as grid multi-select drag) run unimpeded.
  final bool enabled;

  /// When `true` and [onOpenDrawer] is null, drags starting within
  /// [edgeExclusionWidth] logical pixels of either viewport edge are ignored.
  /// When [onOpenDrawer] is non-null, drags near the drawer edge open the
  /// drawer on inward swipes while only [oppositeEdgeExclusionWidth] is
  /// excluded on the opposite edge.
  final bool excludeScreenEdges;

  /// Width in logical pixels excluded on both left and right viewport edges
  /// when [excludeScreenEdges] is `true` and [onOpenDrawer] is null.
  final double edgeExclusionWidth;

  /// Minimum horizontal travel (`|dx|`) required for a slow drag to trigger.
  final double minSwipeDistance;

  /// Minimum horizontal fling velocity (`|vx|`, logical px/s) required for a
  /// fast flick to trigger.
  final double minSwipeVelocity;

  /// Minimum ratio `|dx| / |dy|` required so diagonal vertical scrolling never
  /// accidentally triggers a horizontal switch.
  final double horizontalDominanceRatio;

  @override
  State<AppHorizontalSwipeDetector> createState() =>
      _AppHorizontalSwipeDetectorState();
}

class _AppHorizontalSwipeDetectorState
    extends State<AppHorizontalSwipeDetector> {
  static const double _maxVerticalScrollBeforeIgnore = 12.0;
  static const double _hamburgerBottomCornerExtraWidth = 36.0;
  static const double _hamburgerBottomCornerHeight = 160.0;

  final Set<int> _downPointers = <int>{};
  int? _activePointer;
  Offset? _startPosition;
  VelocityTracker? _velocityTracker;
  bool _dragIgnored = false;
  bool _startedNearHamburgerMenu = false;
  bool _consumedByHorizontalScroll = false;
  double _verticalScrollAccumulated = 0.0;
  int _downSuppressionToken = 0;

  AppHorizontalSwipeController? _resolveController() =>
      widget.controller ?? AppHorizontalSwipeScope.maybeOf(context);

  void _resetActivePointer() {
    _activePointer = null;
    _startPosition = null;
    _velocityTracker = null;
    _dragIgnored = false;
    _startedNearHamburgerMenu = false;
    _consumedByHorizontalScroll = false;
    _verticalScrollAccumulated = 0.0;
    _downSuppressionToken = 0;
  }

  void _onPointerDown(PointerDownEvent event) {
    _downPointers.add(event.pointer);
    if (_downPointers.length > 1 || _activePointer != null) {
      // Multi-touch gesture (e.g. pinch-to-zoom): never treat as swipe.
      _dragIgnored = true;
      return;
    }

    _resetActivePointer();
    _activePointer = event.pointer;
    _startPosition = event.position;
    _downSuppressionToken = _resolveController()?.suppressionToken ?? 0;

    if (!widget.enabled) {
      _dragIgnored = true;
      return;
    }

    final scaffold = Scaffold.maybeOf(context);
    if (scaffold != null &&
        (scaffold.isDrawerOpen || scaffold.isEndDrawerOpen)) {
      _dragIgnored = true;
      return;
    }

    final screenSize = MediaQuery.maybeSizeOf(context);
    final screenWidth = screenSize?.width;
    final screenHeight = screenSize?.height;
    if (screenWidth != null && screenWidth > 0) {
      if (widget.onOpenDrawer != null) {
        final zone =
            widget.drawerZoneWidth ?? hamburgerMenuSwipeZoneWidth(screenWidth);
        final nearBottom =
            screenHeight != null &&
            event.position.dy >= screenHeight - _hamburgerBottomCornerHeight;
        final effectiveZone =
            nearBottom ? zone + _hamburgerBottomCornerExtraWidth : zone;
        _startedNearHamburgerMenu = widget.drawerOnRight
            ? event.position.dx >= screenWidth - effectiveZone
            : event.position.dx <= effectiveZone;

        if (widget.excludeScreenEdges &&
            widget.oppositeEdgeExclusionWidth > 0 &&
            !_startedNearHamburgerMenu) {
          final inOppositeEdge = widget.drawerOnRight
              ? event.position.dx < widget.oppositeEdgeExclusionWidth
              : event.position.dx >
                    screenWidth - widget.oppositeEdgeExclusionWidth;
          if (inOppositeEdge) {
            _dragIgnored = true;
            return;
          }
        }
      } else if (widget.excludeScreenEdges && widget.edgeExclusionWidth > 0) {
        if (event.position.dx < widget.edgeExclusionWidth ||
            event.position.dx > screenWidth - widget.edgeExclusionWidth) {
          _dragIgnored = true;
          return;
        }
      }
    }

    final tracker = VelocityTracker.withKind(event.kind);
    tracker.addPosition(event.timeStamp, event.position);
    _velocityTracker = tracker;
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (event.pointer != _activePointer || _dragIgnored) return;
    _velocityTracker?.addPosition(event.timeStamp, event.position);
  }

  void _onPointerCancel(PointerCancelEvent event) {
    _downPointers.remove(event.pointer);
    if (event.pointer == _activePointer) {
      _resetActivePointer();
    }
  }

  void _onPointerUp(PointerUpEvent event) {
    _downPointers.remove(event.pointer);
    if (event.pointer != _activePointer) return;

    final ignored = _dragIgnored;
    final startedNearHamburger = _startedNearHamburgerMenu;
    final consumedByHorizontal = _consumedByHorizontalScroll;
    final start = _startPosition;
    final end = event.position;
    final tracker = _velocityTracker;
    final downSuppressionToken = _downSuppressionToken;
    _resetActivePointer();

    if (ignored || consumedByHorizontal || !widget.enabled || start == null) {
      return;
    }

    final controller = _resolveController();
    if (controller != null &&
        controller.suppressionToken != downSuppressionToken) {
      return;
    }

    final scaffold = Scaffold.maybeOf(context);
    if (scaffold != null &&
        (scaffold.isDrawerOpen || scaffold.isEndDrawerOpen)) {
      return;
    }

    final totalDx = end.dx - start.dx;
    final totalDy = end.dy - start.dy;
    final absDx = totalDx.abs();
    final absDy = totalDy.abs();
    if (absDx < widget.horizontalDominanceRatio * absDy) {
      return;
    }

    final velocityX = tracker?.getVelocity().pixelsPerSecond.dx ?? 0.0;
    final meetsDistance = absDx >= widget.minSwipeDistance;
    final meetsVelocity =
        velocityX.abs() >= widget.minSwipeVelocity &&
        absDx >= 18.0 &&
        (totalDx == 0 || (velocityX < 0) == (totalDx < 0));
    if (!meetsDistance && !meetsVelocity) {
      return;
    }

    final delta = totalDx != 0
        ? (totalDx < 0 ? 1 : -1)
        : (velocityX < 0 ? 1 : -1);

    final openDrawer = widget.onOpenDrawer;
    if (openDrawer != null && startedNearHamburger) {
      final opensDrawerDirection = widget.drawerOnRight
          ? delta > 0
          : delta < 0;
      if (opensDrawerDirection) {
        unawaited(HapticFeedback.selectionClick());
        openDrawer();
        return;
      }
    }

    final directOnStep = widget.onStep;
    if (directOnStep != null) {
      directOnStep(delta);
      return;
    }

    controller?.handleSwipeStep(delta);
  }

  bool _onScrollNotification(ScrollNotification notification) {
    if (_activePointer == null || _dragIgnored) return false;
    if (notification.metrics.axis == Axis.horizontal) {
      if (notification is ScrollStartNotification ||
          notification is ScrollUpdateNotification ||
          notification is OverscrollNotification) {
        _consumedByHorizontalScroll = true;
      }
    } else if (notification.metrics.axis == Axis.vertical &&
        notification is ScrollUpdateNotification) {
      _verticalScrollAccumulated += (notification.scrollDelta ?? 0.0).abs();
      if (_verticalScrollAccumulated >= _maxVerticalScrollBeforeIgnore) {
        _dragIgnored = true;
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onPointerDown,
      onPointerMove: _onPointerMove,
      onPointerUp: _onPointerUp,
      onPointerCancel: _onPointerCancel,
      child: NotificationListener<ScrollNotification>(
        onNotification: _onScrollNotification,
        child: widget.child,
      ),
    );
  }
}
