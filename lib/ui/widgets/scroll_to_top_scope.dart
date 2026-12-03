import 'package:material_ui/material_ui.dart';

/// Instantly jumps every attached scroll position of [controller] to offset
/// `0.0` when currently scrolled past the top.
///
/// Guards with `hasClients`, `positions.isNotEmpty`, `position.hasPixels`, and
/// `position.pixels > 0`, and uses instant `jumpTo(0)` (never slow
/// `animateTo`). Returns `true` if at least one scroll position jumped.
bool jumpScrollControllerToTop(ScrollController controller) {
  if (!controller.hasClients || controller.positions.isEmpty) {
    return false;
  }
  var jumped = false;
  for (final position in List<ScrollPosition>.of(controller.positions)) {
    if (position.hasPixels && position.pixels > 0) {
      position.jumpTo(0);
      jumped = true;
    }
  }
  return jumped;
}

/// Registration descriptor for a scrollable target inside an
/// [AppScrollToTopScope].
class AppScrollToTopHandler {
  const AppScrollToTopHandler({required this.onScrollToTop, this.isActive});

  /// Instantly jumps the target scrollable(s) to offset `0.0`.
  /// Returns `true` if any scrollable jumped.
  final bool Function() onScrollToTop;

  /// Optional predicate indicating whether this handler owns the currently
  /// visible scrollable (for example, the active tab in a `TabBarView`).
  final bool Function()? isActive;
}

class _RegisteredScrollToTopEntry {
  _RegisteredScrollToTopEntry(this.handler);

  final AppScrollToTopHandler handler;
}

/// Coordinates instant scroll-to-top actions for a screen or navigation subtree
/// when the user re-taps the currently active navigation item, rail entry,
/// drawer item, or internal tab bar.
class AppScrollToTopController {
  final List<_RegisteredScrollToTopEntry> _entries =
      <_RegisteredScrollToTopEntry>[];

  /// Whether at least one handler is currently registered.
  bool get hasHandlers => _entries.isNotEmpty;

  /// Registers [handler] and returns an idempotent disposer to unregister it.
  VoidCallback register(AppScrollToTopHandler handler) {
    final entry = _RegisteredScrollToTopEntry(handler);
    _entries.add(entry);
    var disposed = false;
    return () {
      if (disposed) return;
      disposed = true;
      _entries.remove(entry);
    };
  }

  /// Registers [controller] for instant `jumpTo(0)` and returns an idempotent
  /// disposer.
  VoidCallback registerScrollController(
    ScrollController controller, {
    bool Function()? isActive,
  }) {
    return register(
      AppScrollToTopHandler(
        onScrollToTop: () => jumpScrollControllerToTop(controller),
        isActive: isActive,
      ),
    );
  }

  /// Invokes all currently active registered handlers to jump their visible
  /// scrollables to `0.0` immediately.
  ///
  /// Returns `true` if at least one scrollable jumped.
  bool scrollToTop() {
    if (_entries.isEmpty) return false;
    var jumped = false;
    final snapshot = List<_RegisteredScrollToTopEntry>.of(_entries).reversed;
    for (final entry in snapshot) {
      final activeCheck = entry.handler.isActive;
      if (activeCheck != null && !activeCheck()) continue;
      if (entry.handler.onScrollToTop()) {
        jumped = true;
      }
    }
    return jumped;
  }
}

/// Provides an [AppScrollToTopController] to descendant screens, tabs, and
/// sub-views so re-tapping the active navigation destination instantly jumps
/// the visible scrollable content to offset `0.0`.
class AppScrollToTopScope extends InheritedWidget {
  const AppScrollToTopScope({
    super.key,
    required this.controller,
    required super.child,
  });

  final AppScrollToTopController controller;

  /// Subscribes [context] to the nearest ancestor [AppScrollToTopScope], if
  /// any.
  static AppScrollToTopController? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<AppScrollToTopScope>()
        ?.controller;
  }

  /// Triggers instant scroll-to-top on the nearest ancestor
  /// [AppScrollToTopScope] without registering a build dependency.
  static bool scrollToTop(BuildContext context) {
    return context
            .getInheritedWidgetOfExactType<AppScrollToTopScope>()
            ?.controller
            .scrollToTop() ??
        false;
  }

  @override
  bool updateShouldNotify(AppScrollToTopScope oldWidget) =>
      !identical(controller, oldWidget.controller);
}

/// Declaratively binds an explicit [ScrollController] or custom
/// [onScrollToTop] callback to the nearest ancestor [AppScrollToTopScope].
class AppScrollToTopBinding extends StatefulWidget {
  const AppScrollToTopBinding({
    super.key,
    required this.child,
    this.controller,
    this.onScrollToTop,
    this.isActive,
  }) : assert(
         controller != null || onScrollToTop != null,
         'Either controller or onScrollToTop must be provided.',
       );

  final Widget child;
  final ScrollController? controller;
  final bool Function()? onScrollToTop;
  final bool Function()? isActive;

  @override
  State<AppScrollToTopBinding> createState() => _AppScrollToTopBindingState();
}

class _AppScrollToTopBindingState extends State<AppScrollToTopBinding> {
  AppScrollToTopController? _scopeController;
  VoidCallback? _unregister;

  bool _handleScrollToTop() {
    if (!mounted) return false;
    var jumped = false;
    final ctrl = widget.controller;
    if (ctrl != null && jumpScrollControllerToTop(ctrl)) {
      jumped = true;
    }
    final custom = widget.onScrollToTop;
    if (custom != null && custom()) {
      jumped = true;
    }
    return jumped;
  }

  bool _isActive() {
    if (!mounted) return false;
    return widget.isActive?.call() ?? true;
  }

  void _syncRegistration() {
    final nextController = AppScrollToTopScope.maybeOf(context);
    if (identical(nextController, _scopeController) && _unregister != null) {
      return;
    }
    _unregister?.call();
    _unregister = null;
    _scopeController = nextController;
    if (nextController != null) {
      _unregister = nextController.register(
        AppScrollToTopHandler(
          onScrollToTop: _handleScrollToTop,
          isActive: _isActive,
        ),
      );
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncRegistration();
  }

  @override
  void dispose() {
    _unregister?.call();
    _unregister = null;
    _scopeController = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Owns (or reuses) a [ScrollController], registers it with any ancestor
/// [AppScrollToTopScope], and passes it to [builder].
class AppScrollToTopBuilder extends StatefulWidget {
  const AppScrollToTopBuilder({
    super.key,
    required this.builder,
    this.controller,
    this.isActive,
  });

  final Widget Function(BuildContext context, ScrollController controller)
  builder;
  final ScrollController? controller;
  final bool Function()? isActive;

  @override
  State<AppScrollToTopBuilder> createState() => _AppScrollToTopBuilderState();
}

class _AppScrollToTopBuilderState extends State<AppScrollToTopBuilder> {
  ScrollController? _ownedController;

  ScrollController get _effectiveController =>
      widget.controller ?? (_ownedController ??= ScrollController());

  @override
  void dispose() {
    _ownedController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _effectiveController;
    return AppScrollToTopBinding(
      controller: controller,
      isActive: widget.isActive,
      child: widget.builder(context, controller),
    );
  }
}

/// Mixin for [State] classes that own a primary vertical [ScrollController]
/// and want it automatically registered with any ancestor [AppScrollToTopScope]
/// and disposed when the state is unmounted.
mixin AppScrollToTopStateMixin<T extends StatefulWidget> on State<T> {
  ScrollController? _primaryScrollController;
  AppScrollToTopController? _scrollToTopScopeController;
  VoidCallback? _unregisterScrollToTop;

  /// Lazily created primary vertical [ScrollController] owned and disposed by
  /// this mixin.
  ScrollController get primaryScrollController =>
      _primaryScrollController ??= ScrollController();

  /// Override to return `false` when this scrollable is not currently visible
  /// (for example, an inactive tab inside a `TabBarView`).
  bool get isScrollToTopActive => mounted;

  /// Instantly jumps [primaryScrollController] to `0.0`.
  /// Override to jump additional or custom scroll controllers.
  bool scrollToTop() {
    final controller = _primaryScrollController;
    if (controller == null) return false;
    return jumpScrollControllerToTop(controller);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextController = AppScrollToTopScope.maybeOf(context);
    if (!identical(nextController, _scrollToTopScopeController)) {
      _unregisterScrollToTop?.call();
      _unregisterScrollToTop = null;
      _scrollToTopScopeController = nextController;
      if (nextController != null) {
        _unregisterScrollToTop = nextController.register(
          AppScrollToTopHandler(
            onScrollToTop: scrollToTop,
            isActive: () => isScrollToTopActive,
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    _unregisterScrollToTop?.call();
    _unregisterScrollToTop = null;
    _scrollToTopScopeController = null;
    _primaryScrollController?.dispose();
    _primaryScrollController = null;
    super.dispose();
  }
}
