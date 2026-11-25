import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

/// Wraps a media widget with downward swipe-to-dismiss and optional upward
/// swipe-to-fullscreen gestures.
///
/// Uses passive pointer tracking when [animateDrag] is `false` (the default) so
/// upward drags on inline images NEVER steal vertical scroll gestures from an
/// enclosing `SingleChildScrollView` and horizontal drags NEVER steal swipes
/// from an enclosing `PageView`.
///
/// Downward dismiss only engages when [enabled] is `true`, [canStartDismiss]
/// returns `true`, only a single touch pointer is active, and vertical movement
/// clearly dominates horizontal movement.
class SwipeDownToDismiss extends StatefulWidget {
  const SwipeDownToDismiss({
    super.key,
    required this.child,
    required this.onDismiss,
    this.onSwipeUp,
    this.enabled = true,
    this.animateDrag = false,
    this.canStartDismiss,
    this.onProgressChanged,
    this.dismissDistance = 90.0,
    this.dismissVelocity = 600.0,
    this.swipeUpDistance = 60.0,
    this.swipeUpVelocity = 450.0,
  });

  final Widget child;
  final VoidCallback onDismiss;
  final VoidCallback? onSwipeUp;
  final bool enabled;
  final bool animateDrag;
  final bool Function()? canStartDismiss;
  final ValueChanged<double>? onProgressChanged;
  final double dismissDistance;
  final double dismissVelocity;
  final double swipeUpDistance;
  final double swipeUpVelocity;

  @override
  State<SwipeDownToDismiss> createState() => _SwipeDownToDismissState();
}

class _SwipeDownToDismissState extends State<SwipeDownToDismiss>
    with SingleTickerProviderStateMixin {
  late final AnimationController _resetController;
  Animation<double>? _resetAnimation;
  final Set<int> _activePointers = {};
  int? _primaryPointer;
  VelocityTracker? _velocityTracker;
  double _dragOffset = 0;
  double _upwardDrag = 0;
  double _horizontalDrift = 0;
  bool _trackingDismiss = false;
  bool _trackingSwipeUp = false;
  bool _hadMultiTouch = false;

  @override
  void initState() {
    super.initState();
    _resetController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    )..addListener(() {
      if (_resetAnimation != null) {
        if (widget.animateDrag) {
          setState(() {
            _dragOffset = _resetAnimation!.value;
          });
        } else {
          _dragOffset = _resetAnimation!.value;
        }
        widget.onProgressChanged?.call(_progress);
      }
    });
  }

  @override
  void dispose() {
    _resetController.dispose();
    super.dispose();
  }

  double get _progress =>
      (_dragOffset / (widget.dismissDistance * 1.8)).clamp(0.0, 1.0);

  void _resetTracking() {
    _primaryPointer = null;
    _velocityTracker = null;
    _trackingDismiss = false;
    _trackingSwipeUp = false;
    _upwardDrag = 0;
    _horizontalDrift = 0;
  }

  void _handlePointerDown(PointerDownEvent event) {
    _activePointers.add(event.pointer);
    if (_activePointers.length > 1) {
      _hadMultiTouch = true;
      _resetTracking();
      if (_dragOffset != 0) {
        if (widget.animateDrag) {
          setState(() => _dragOffset = 0);
        } else {
          _dragOffset = 0;
        }
        widget.onProgressChanged?.call(0);
      }
      return;
    }

    if (!widget.animateDrag) {
      _dragOffset = 0;
      _upwardDrag = 0;
      _horizontalDrift = 0;
      if (!widget.enabled || _hadMultiTouch) {
        _resetTracking();
        return;
      }
      _primaryPointer = event.pointer;
      _velocityTracker = VelocityTracker.withKind(event.kind)
        ..addPosition(event.timeStamp, event.position);
      _trackingDismiss = widget.canStartDismiss?.call() ?? true;
      _trackingSwipeUp = widget.onSwipeUp != null;
    }
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (widget.animateDrag) return;
    if (_hadMultiTouch ||
        _activePointers.length > 1 ||
        event.pointer != _primaryPointer) {
      return;
    }
    _velocityTracker?.addPosition(event.timeStamp, event.position);
    _horizontalDrift += event.delta.dx.abs();

    if (_trackingSwipeUp && event.delta.dy < 0 && _dragOffset <= 0) {
      _upwardDrag += -event.delta.dy;
    } else if (event.delta.dy > 0) {
      _upwardDrag = 0;
    }

    if (!_trackingDismiss) return;
    final next = _dragOffset + event.delta.dy;
    if (next <= 0) {
      _dragOffset = 0;
      return;
    }
    _dragOffset = next;
  }

  void _handlePointerUp(PointerUpEvent event) {
    _activePointers.remove(event.pointer);
    if (!widget.animateDrag && event.pointer == _primaryPointer) {
      final wasDismiss = _trackingDismiss;
      final wasSwipeUp = _trackingSwipeUp;
      final upward = _upwardDrag;
      final dragOffset = _dragOffset;
      final horiz = _horizontalDrift;
      final multiTouch = _hadMultiTouch || _activePointers.isNotEmpty;
      final velocity =
          _velocityTracker?.getVelocity().pixelsPerSecond.dy ?? 0.0;
      _dragOffset = 0;
      _resetTracking();

      if (!multiTouch && widget.enabled) {
        final mostlyVerticalDown = dragOffset > horiz * 1.25;
        if (wasDismiss &&
            mostlyVerticalDown &&
            (dragOffset >= widget.dismissDistance ||
                (dragOffset > 24 && velocity >= widget.dismissVelocity))) {
          widget.onDismiss();
        } else {
          final mostlyVerticalUp = upward > horiz * 1.25;
          if (wasSwipeUp &&
              dragOffset <= 0 &&
              mostlyVerticalUp &&
              widget.onSwipeUp != null &&
              (upward >= widget.swipeUpDistance ||
                  (upward > 16 && velocity <= -widget.swipeUpVelocity))) {
            widget.onSwipeUp!();
          }
        }
      }
    }

    if (_activePointers.isEmpty) {
      _hadMultiTouch = false;
    }
  }

  void _handlePointerCancel(int pointerId) {
    _activePointers.remove(pointerId);
    if (!widget.animateDrag && pointerId == _primaryPointer) {
      _dragOffset = 0;
      _resetTracking();
    }
    if (_activePointers.isEmpty) {
      _hadMultiTouch = false;
    }
  }

  void _handleDragStart(DragStartDetails details) {
    _upwardDrag = 0;
    _dragOffset = 0;
    if (!widget.enabled || _activePointers.length > 1 || _hadMultiTouch) {
      _trackingDismiss = false;
      _trackingSwipeUp = false;
      return;
    }
    final allowed = widget.canStartDismiss?.call() ?? true;
    _trackingDismiss = allowed;
    _trackingSwipeUp = widget.onSwipeUp != null;
    if (_trackingDismiss && widget.animateDrag) {
      _resetController.stop();
    }
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    if (_activePointers.length > 1 || _hadMultiTouch) {
      _trackingDismiss = false;
      _trackingSwipeUp = false;
      _upwardDrag = 0;
      _dragOffset = 0;
      return;
    }

    if (_trackingSwipeUp && details.delta.dy < 0 && _dragOffset <= 0) {
      _upwardDrag += -details.delta.dy;
    } else if (details.delta.dy > 0) {
      _upwardDrag = 0;
    }

    if (!_trackingDismiss) return;
    final next = _dragOffset + details.delta.dy;
    if (next <= 0) {
      if (_dragOffset != 0) {
        setState(() => _dragOffset = 0);
        widget.onProgressChanged?.call(0);
      }
      return;
    }
    setState(() => _dragOffset = next);
    widget.onProgressChanged?.call(_progress);
  }

  void _handleDragEnd(DragEndDetails details) {
    final wasDismiss = _trackingDismiss;
    final wasSwipeUp = _trackingSwipeUp;
    final upward = _upwardDrag;
    final dragOffset = _dragOffset;
    final multiTouch = _hadMultiTouch || _activePointers.length > 1;
    _trackingDismiss = false;
    _trackingSwipeUp = false;
    _upwardDrag = 0;

    if (multiTouch) {
      _dragOffset = 0;
      return;
    }

    final velocity = details.primaryVelocity ?? 0;
    if (wasDismiss &&
        (dragOffset >= widget.dismissDistance ||
            (dragOffset > 24 && velocity >= widget.dismissVelocity))) {
      _dragOffset = 0;
      widget.onDismiss();
      return;
    }

    if (wasSwipeUp &&
        dragOffset <= 0 &&
        widget.onSwipeUp != null &&
        (upward >= widget.swipeUpDistance ||
            (upward > 16 && velocity <= -widget.swipeUpVelocity))) {
      _dragOffset = 0;
      widget.onSwipeUp!();
      return;
    }

    if (wasDismiss && dragOffset > 0) {
      _resetAnimation = Tween<double>(begin: dragOffset, end: 0).animate(
        CurvedAnimation(parent: _resetController, curve: Curves.easeOutCubic),
      );
      _resetController
        ..reset()
        ..forward();
    }
  }

  void _handleDragCancel() {
    final wasDismiss = _trackingDismiss;
    final dragOffset = _dragOffset;
    _trackingDismiss = false;
    _trackingSwipeUp = false;
    _upwardDrag = 0;
    if (!wasDismiss || dragOffset <= 0) return;
    _resetAnimation = Tween<double>(begin: dragOffset, end: 0).animate(
      CurvedAnimation(parent: _resetController, curve: Curves.easeOutCubic),
    );
    _resetController
      ..reset()
      ..forward();
  }

  @override
  Widget build(BuildContext context) {
    final childWidget = widget.animateDrag
        ? Transform.translate(
            offset: Offset(0, _dragOffset),
            child: Transform.scale(
              scale: (1.0 - (_progress * 0.14)).clamp(0.84, 1.0),
              child: widget.child,
            ),
          )
        : widget.child;

    final useVerticalDragGesture = widget.animateDrag && widget.enabled;

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _handlePointerDown,
      onPointerMove: _handlePointerMove,
      onPointerUp: _handlePointerUp,
      onPointerCancel: (e) => _handlePointerCancel(e.pointer),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onVerticalDragStart: useVerticalDragGesture ? _handleDragStart : null,
        onVerticalDragUpdate: useVerticalDragGesture ? _handleDragUpdate : null,
        onVerticalDragEnd: useVerticalDragGesture ? _handleDragEnd : null,
        onVerticalDragCancel: useVerticalDragGesture ? _handleDragCancel : null,
        child: childWidget,
      ),
    );
  }
}
