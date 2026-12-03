import 'package:material_ui/material_ui.dart';

/// Smooth, lightweight directional slide + fade page-switch transition for
/// paginated feeds (`SearchScreen`) and paginated listings (`ListingStateBody`).
///
/// - Stepping forward (`pageIndex > previousPageIndex`): content enters gently
///   from the right (`+slideFraction -> 0`) with a quick fade-in.
/// - Stepping backward (`pageIndex < previousPageIndex`): content enters gently
///   from the left (`-slideFraction -> 0`) with a quick fade-in.
/// - Switching scopes ([scopeKey] changes) resets page tracking without playing
///   a misleading left/right page slide.
/// - Respects `MediaQuery.disableAnimationsOf(context)`.
/// - When [enabled] is `false` (for example in `Infinite View` continuous
///   scrolling), renders [child] directly with zero animation or scroll
///   interference.
///
/// Uses a single-child entrance animation rather than a dual-child
/// `AnimatedSwitcher` so `ScrollController`s and `GlobalKey`s inside [child]
/// are never attached to two scroll views simultaneously.
class DirectionalPageTransitionSwitcher extends StatefulWidget {
  const DirectionalPageTransitionSwitcher({
    super.key,
    required this.pageIndex,
    this.scopeKey,
    this.enabled = true,
    this.duration = const Duration(milliseconds: 220),
    this.curve = Curves.easeOutCubic,
    this.slideFraction = 0.08,
    required this.child,
  });

  final int pageIndex;
  final Object? scopeKey;
  final bool enabled;
  final Duration duration;
  final Curve curve;
  final double slideFraction;
  final Widget child;

  @override
  State<DirectionalPageTransitionSwitcher> createState() =>
      _DirectionalPageTransitionSwitcherState();
}

class _DirectionalPageTransitionSwitcherState
    extends State<DirectionalPageTransitionSwitcher>
    with SingleTickerProviderStateMixin {
  static final Animation<Offset> _kZeroOffsetAnimation =
      AlwaysStoppedAnimation<Offset>(Offset.zero);

  late final AnimationController _controller;
  late CurvedAnimation _curved;
  late Animation<Offset> _slideAnimation;
  late Animation<double> _fadeAnimation;

  late int _lastPageIndex;
  Object? _lastScopeKey;
  int _direction = 1;

  @override
  void initState() {
    super.initState();
    _lastPageIndex = widget.pageIndex;
    _lastScopeKey = widget.scopeKey;
    _controller = AnimationController(
      vsync: this,
      duration: widget.duration,
      value: 1.0,
    );
    _curved = CurvedAnimation(parent: _controller, curve: widget.curve);
    _rebuildTweens();
  }

  void _rebuildTweens() {
    _slideAnimation = Tween<Offset>(
      begin: Offset(_direction * widget.slideFraction, 0.0),
      end: Offset.zero,
    ).animate(_curved);
    _fadeAnimation = Tween<double>(begin: 0.25, end: 1.0).animate(_curved);
  }

  @override
  void didUpdateWidget(covariant DirectionalPageTransitionSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.duration != widget.duration) {
      _controller.duration = widget.duration;
    }
    if (oldWidget.curve != widget.curve) {
      _curved.dispose();
      _curved = CurvedAnimation(parent: _controller, curve: widget.curve);
      _rebuildTweens();
    }

    final scopeChanged = widget.scopeKey != _lastScopeKey;
    final pageChanged = widget.pageIndex != _lastPageIndex;

    if (scopeChanged) {
      _lastScopeKey = widget.scopeKey;
      _lastPageIndex = widget.pageIndex;
      _controller.value = 1.0;
      return;
    }

    if (!widget.enabled) {
      _lastPageIndex = widget.pageIndex;
      _controller.value = 1.0;
      return;
    }

    if (pageChanged) {
      final nextDirection = widget.pageIndex > _lastPageIndex ? 1 : -1;
      _lastPageIndex = widget.pageIndex;

      final disableAnimations = MediaQuery.disableAnimationsOf(context);
      if (disableAnimations) {
        _controller.value = 1.0;
        return;
      }

      if (nextDirection != _direction ||
          oldWidget.slideFraction != widget.slideFraction) {
        _direction = nextDirection;
        _rebuildTweens();
      }
      _controller.forward(from: 0.0);
    } else if (oldWidget.slideFraction != widget.slideFraction) {
      _rebuildTweens();
    }
  }

  @override
  void dispose() {
    _curved.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) {
      return widget.child;
    }
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    return ClipRect(
      child: FadeTransition(
        opacity: disableAnimations ? kAlwaysCompleteAnimation : _fadeAnimation,
        child: SlideTransition(
          position: disableAnimations ? _kZeroOffsetAnimation : _slideAnimation,
          child: widget.child,
        ),
      ),
    );
  }
}
