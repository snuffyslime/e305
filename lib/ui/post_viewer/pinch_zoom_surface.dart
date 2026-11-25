import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Default cooldown between mouse-wheel / trackpad post switches so
/// high-resolution scroll gestures advance cleanly by one post at a time.
const Duration kPostScrollSwitchCooldown = Duration(milliseconds: 220);

/// Cooldown gate for mouse-wheel / trackpad post switching.
///
/// Uses a cancellable [Timer] by default (which automatically cooperates with
/// `FakeAsync` in widget tests) and supports an injectable [clock] for
/// deterministic time control.
class PostScrollSwitchCooldown {
  PostScrollSwitchCooldown({
    this.cooldown = kPostScrollSwitchCooldown,
    this.clock,
  });

  final Duration cooldown;
  final DateTime Function()? clock;

  DateTime? _lastTriggerAt;
  Timer? _cooldownTimer;
  bool _isCoolingDown = false;

  /// Whether a scroll-triggered switch is currently allowed.
  bool get canTrigger {
    if (cooldown <= Duration.zero) return true;
    final clockFn = clock;
    if (clockFn != null) {
      final last = _lastTriggerAt;
      if (last == null) return true;
      return clockFn().difference(last) >= cooldown;
    }
    return !_isCoolingDown;
  }

  /// Consumes a scroll-switch slot and starts the cooldown window.
  ///
  /// Returns `true` if allowed, or `false` if suppressed by cooldown.
  bool tryAcquire() {
    if (!canTrigger) return false;
    if (cooldown <= Duration.zero) return true;
    final clockFn = clock;
    if (clockFn != null) {
      _lastTriggerAt = clockFn();
      return true;
    }
    _isCoolingDown = true;
    _cooldownTimer?.cancel();
    _cooldownTimer = Timer(cooldown, () {
      _isCoolingDown = false;
      _cooldownTimer = null;
    });
    return true;
  }

  void reset() {
    _lastTriggerAt = null;
    _isCoolingDown = false;
    _cooldownTimer?.cancel();
    _cooldownTimer = null;
  }

  void dispose() {
    _cooldownTimer?.cancel();
    _cooldownTimer = null;
  }
}

/// Intercepts vertical [PointerScrollEvent]s over post media to switch between
/// posts (`+1` for scroll down, `-1` for scroll up) while keeping `Ctrl/Cmd +
/// scroll` zoom and zoomed-media guards intact.
///
/// Registers handled events with
/// [GestureBinding.instance.pointerSignalResolver] so enclosing scrollables
/// (such as compact `PostViewerScreen`'s `CustomScrollView`) do not
/// simultaneously jitter-scroll.
void handleMediaScrollSwitchSignal(
  PointerSignalEvent event, {
  required bool enabled,
  required bool isZoomed,
  required ValueChanged<int> onSwitchDelta,
}) {
  if (!enabled || isZoomed || event is! PointerScrollEvent) return;
  final keyboard = HardwareKeyboard.instance;
  if (keyboard.isControlPressed || keyboard.isMetaPressed) return;
  final dy = event.scrollDelta.dy;
  if (dy == 0) return;
  if (event.scrollDelta.dx.abs() > dy.abs()) return;
  final delta = dy > 0 ? 1 : -1;
  GestureBinding.instance.pointerSignalResolver.register(event, (_) {
    onSwitchDelta(delta);
  });
}

/// Controller managing zoom scale and pan offset for [PinchZoomSurface].
///
/// Works identically for images, GIFs, and video surfaces (both inline and
/// fullscreen) with exact focal-point anchoring and viewport-clamped panning.
class PinchZoomController extends ChangeNotifier {
  PinchZoomController({this.minScale = 1.0, this.maxScale = 5.0});

  final double minScale;
  final double maxScale;

  double _scale = 1.0;
  Offset _offset = Offset.zero;

  /// Current zoom multiplier (`1.0` = unzoomed fit).
  double get scale => _scale;

  /// Current top-left translation in logical pixels.
  Offset get offset => _offset;

  /// Whether the media is meaningfully zoomed in beyond default `1.0x`.
  bool get isZoomed => _scale > 1.02;

  /// Transformation matrix suitable for [Transform] with [Alignment.topLeft].
  Matrix4 get matrix => Matrix4.identity()
    ..translateByDouble(_offset.dx, _offset.dy, 0, 1)
    ..scaleByDouble(_scale, _scale, 1, 1);

  /// Resets scale to `1.0` and offset to [Offset.zero].
  void reset() {
    if (_scale == 1.0 && _offset == Offset.zero) return;
    _scale = 1.0;
    _offset = Offset.zero;
    notifyListeners();
  }

  /// Applies a relative zoom multiplier around [focalPoint] (in local viewport
  /// coordinates) plus an optional [focalDelta] pan translation.
  void applyZoomDelta({
    required double scaleFactor,
    required Offset focalPoint,
    required Size viewportSize,
    Offset focalDelta = Offset.zero,
  }) {
    if (!scaleFactor.isFinite || scaleFactor <= 0) return;
    final nextScale = (_scale * scaleFactor).clamp(minScale, maxScale);
    if (nextScale <= 1.001) {
      reset();
      return;
    }

    final effectiveRatio = nextScale / _scale;
    final rawOffset =
        focalPoint - (focalPoint - _offset) * effectiveRatio + focalDelta;
    final clamped = _clampOffset(rawOffset, nextScale, viewportSize);

    if (nextScale == _scale && clamped == _offset) return;
    _scale = nextScale;
    _offset = clamped;
    notifyListeners();
  }

  /// Pans the zoomed viewport by [delta] while keeping edges clamped inside
  /// [viewportSize].
  void applyPanDelta(Offset delta, Size viewportSize) {
    if (!isZoomed) return;
    final clamped = _clampOffset(_offset + delta, _scale, viewportSize);
    if (clamped == _offset) return;
    _offset = clamped;
    notifyListeners();
  }

  /// Toggles between `1.0x` and [targetScale] anchored at [focalPoint].
  void toggleDoubleTapZoom({
    required Offset focalPoint,
    required Size viewportSize,
    double targetScale = 2.5,
  }) {
    if (isZoomed) {
      reset();
      return;
    }
    final clampedScale = targetScale.clamp(minScale, maxScale);
    final rawOffset = focalPoint - focalPoint * clampedScale;
    _scale = clampedScale;
    _offset = _clampOffset(rawOffset, clampedScale, viewportSize);
    notifyListeners();
  }

  /// Re-clamps the current pan offset if the viewport size changes (e.g.
  /// rotation or window resize).
  void clampToViewport(Size viewportSize) {
    if (!isZoomed) {
      if (_offset != Offset.zero) {
        _offset = Offset.zero;
        notifyListeners();
      }
      return;
    }
    final clamped = _clampOffset(_offset, _scale, viewportSize);
    if (clamped != _offset) {
      _offset = clamped;
      notifyListeners();
    }
  }

  Offset _clampOffset(Offset raw, double scale, Size viewport) {
    if (viewport.width <= 0 || viewport.height <= 0 || scale <= 1.0) {
      return Offset.zero;
    }
    final minX = viewport.width * (1.0 - scale);
    final minY = viewport.height * (1.0 - scale);
    return Offset(raw.dx.clamp(minX, 0.0), raw.dy.clamp(minY, 0.0));
  }
}

/// Reusable pinch-to-zoom and pan surface for both images and videos.
///
/// Key gesture guarantees:
/// - At `1.0x` with a single finger, attaches NO drag/pan gesture recognizer so
///   parent `PageView` horizontal swipes, vertical scroll views, swipe-up to
///   fullscreen, and swipe-down to dismiss work with zero conflict.
/// - As soon as two fingers touch down, immediately tracks pinch scaling and
///   midpoint panning around the fingers and notifies [onInteractionChanged].
/// - Also supports trackpad pinch (`PointerScaleEvent`) and `Ctrl/Cmd + scroll`
///   zoom on desktop platforms.
/// - While zoomed (`> 1.02x`), enables clamped single-finger panning and shows
///   an optional compact zoom pill (`2.4x`) to reset back to `1.0x` in one tap.
class PinchZoomSurface extends StatefulWidget {
  const PinchZoomSurface({
    super.key,
    required this.child,
    this.controller,
    this.gestureOverlay,
    this.minScale = 1.0,
    this.maxScale = 5.0,
    this.enabled = true,
    this.showResetChip = true,
    this.resetChipAlignment = Alignment.topRight,
    this.resetChipPadding = const EdgeInsets.all(12),
    this.resetChipSafeAreaTop = false,
    this.resetChipSafeAreaRight = false,
    this.onInteractionChanged,
    this.onZoomChanged,
  });

  /// Media widget (image, GIF, notes stack, or video surface) to scale & pan.
  final Widget child;

  /// Optional external controller for double-tap zoom or programmatic resets.
  final PinchZoomController? controller;

  /// Optional unscaled gesture overlay (e.g. tap / double-tap surface for
  /// video controls) placed inside the zoom listener so taps remain crisp.
  final Widget? gestureOverlay;

  final double minScale;
  final double maxScale;
  final bool enabled;
  final bool showResetChip;
  final Alignment resetChipAlignment;
  final EdgeInsets resetChipPadding;
  final bool resetChipSafeAreaTop;
  final bool resetChipSafeAreaRight;

  /// Fires whenever either 2+ pointers are pinching OR the media is zoomed in
  /// (`scale > 1.02`). Parents can use this to lock `PageView` / scroll physics
  /// and suspend swipe-to-dismiss cleanly.
  final ValueChanged<bool>? onInteractionChanged;

  /// Fires whenever zoomed state (`scale > 1.02`) toggles.
  final ValueChanged<bool>? onZoomChanged;

  @override
  State<PinchZoomSurface> createState() => _PinchZoomSurfaceState();
}

class _PinchZoomSurfaceState extends State<PinchZoomSurface> {
  PinchZoomController? _ownedController;
  final Map<int, Offset> _pointers = {};
  double? _lastPinchSpan;
  Offset? _lastPinchFocal;
  Size _viewportSize = Size.zero;
  bool _lastZoomed = false;
  bool _lastInteracting = false;

  PinchZoomController get _controller => widget.controller ?? _ownedController!;

  bool get _isPinching => _pointers.length >= 2;
  bool get _isInteracting => _controller.isZoomed || _isPinching;

  @override
  void initState() {
    super.initState();
    if (widget.controller == null) {
      _ownedController = PinchZoomController(
        minScale: widget.minScale,
        maxScale: widget.maxScale,
      );
    }
    _controller.addListener(_onControllerChanged);
    _lastZoomed = _controller.isZoomed;
    _lastInteracting = _isInteracting;
  }

  @override
  void didUpdateWidget(covariant PinchZoomSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      (oldWidget.controller ?? _ownedController)?.removeListener(
        _onControllerChanged,
      );
      if (widget.controller == null) {
        _ownedController ??= PinchZoomController(
          minScale: widget.minScale,
          maxScale: widget.maxScale,
        );
      } else {
        _ownedController?.dispose();
        _ownedController = null;
      }
      _controller.addListener(_onControllerChanged);
      if (_controller.isZoomed != _lastZoomed ||
          _isInteracting != _lastInteracting) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _notifyStateChanges();
        });
      }
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    _ownedController?.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    _notifyStateChanges();
    setState(() {});
  }

  void _notifyStateChanges() {
    final zoomed = _controller.isZoomed;
    final interacting = _isInteracting;
    if (zoomed != _lastZoomed) {
      _lastZoomed = zoomed;
      widget.onZoomChanged?.call(zoomed);
    }
    if (interacting != _lastInteracting) {
      _lastInteracting = interacting;
      widget.onInteractionChanged?.call(interacting);
    }
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (!widget.enabled) return;
    _pointers[event.pointer] = event.localPosition;
    if (_pointers.length == 2) {
      final pts = _pointers.values.toList(growable: false);
      _lastPinchSpan = (pts[1] - pts[0]).distance;
      _lastPinchFocal = (pts[0] + pts[1]) / 2;
    }
    _notifyStateChanges();
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (!widget.enabled || !_pointers.containsKey(event.pointer)) return;
    _pointers[event.pointer] = event.localPosition;
    if (_pointers.length < 2) return;

    final pts = _pointers.values.take(2).toList(growable: false);
    final span = (pts[1] - pts[0]).distance;
    final focal = (pts[0] + pts[1]) / 2;

    if (_lastPinchSpan != null &&
        _lastPinchFocal != null &&
        _lastPinchSpan! > 4.0 &&
        span > 4.0) {
      _controller.applyZoomDelta(
        scaleFactor: span / _lastPinchSpan!,
        focalPoint: focal,
        focalDelta: focal - _lastPinchFocal!,
        viewportSize: _viewportSize,
      );
    }

    _lastPinchSpan = span;
    _lastPinchFocal = focal;
  }

  void _handlePointerEnd(int pointerId) {
    _pointers.remove(pointerId);
    if (_pointers.length < 2) {
      _lastPinchSpan = null;
      _lastPinchFocal = null;
    } else {
      final pts = _pointers.values.take(2).toList(growable: false);
      _lastPinchSpan = (pts[1] - pts[0]).distance;
      _lastPinchFocal = (pts[0] + pts[1]) / 2;
    }

    if (_pointers.isEmpty && _controller.scale < 1.03) {
      _controller.reset();
    }
    _notifyStateChanges();
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (!widget.enabled) return;
    if (event is PointerScaleEvent) {
      _controller.applyZoomDelta(
        scaleFactor: event.scale,
        focalPoint: event.localPosition,
        viewportSize: _viewportSize,
      );
      return;
    }
    if (event is PointerScrollEvent) {
      final isCtrlOrMeta =
          HardwareKeyboard.instance.isControlPressed ||
          HardwareKeyboard.instance.isMetaPressed;
      if (!isCtrlOrMeta) return;
      final dy = event.scrollDelta.dy;
      if (dy == 0) return;
      GestureBinding.instance.pointerSignalResolver.register(event, (
        PointerSignalEvent resolvedEvent,
      ) {
        if (!mounted || !widget.enabled) return;
        final scroll = resolvedEvent as PointerScrollEvent;
        final factor = math.exp(-scroll.scrollDelta.dy * 0.0025);
        _controller.applyZoomDelta(
          scaleFactor: factor,
          focalPoint: scroll.localPosition,
          viewportSize: _viewportSize,
        );
      });
    }
  }

  void _handlePanUpdate(DragUpdateDetails details) {
    if (!widget.enabled || _isPinching || !_controller.isZoomed) return;
    _controller.applyPanDelta(details.delta, _viewportSize);
  }

  @override
  Widget build(BuildContext context) {
    final isZoomed = _controller.isZoomed;
    final colors = Theme.of(context).colorScheme;

    return LayoutBuilder(
      builder: (context, constraints) {
        final nextSize = constraints.biggest;
        if (nextSize.isFinite && nextSize != _viewportSize) {
          _viewportSize = nextSize;
          if (_controller.isZoomed) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _controller.clampToViewport(_viewportSize);
            });
          }
        }

        final content = Stack(
          fit: StackFit.expand,
          children: [
            ClipRect(
              child: Transform(
                alignment: Alignment.topLeft,
                transform: _controller.matrix,
                child: widget.child,
              ),
            ),
            if (widget.gestureOverlay != null)
              Positioned.fill(child: widget.gestureOverlay!),
            if (widget.showResetChip && isZoomed)
              SafeArea(
                top: widget.resetChipSafeAreaTop,
                right: widget.resetChipSafeAreaRight,
                left: false,
                bottom: false,
                child: Align(
                  alignment: widget.resetChipAlignment,
                  child: Padding(
                    padding: widget.resetChipPadding,
                    child: Material(
                      key: const ValueKey('pinch_zoom_reset_chip'),
                      color: colors.surfaceContainerHigh.withValues(
                        alpha: 0.86,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(999),
                        side: BorderSide(
                          color: colors.outlineVariant.withValues(alpha: 0.35),
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: _controller.reset,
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
                                  Text(
                                    '${_controller.scale.toStringAsFixed(1)}×',
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall
                                        ?.copyWith(
                                          color: colors.onSurface,
                                          fontWeight: FontWeight.w700,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                  ),
                                  const SizedBox(width: 4),
                                  Icon(
                                    Icons.close_rounded,
                                    size: 14,
                                    color: colors.onSurfaceVariant,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );

        return Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: _handlePointerDown,
          onPointerMove: _handlePointerMove,
          onPointerUp: (e) => _handlePointerEnd(e.pointer),
          onPointerCancel: (e) => _handlePointerEnd(e.pointer),
          onPointerSignal: _handlePointerSignal,
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onPanUpdate: isZoomed ? _handlePanUpdate : null,
            child: content,
          ),
        );
      },
    );
  }
}
