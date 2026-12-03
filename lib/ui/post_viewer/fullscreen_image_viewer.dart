import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../keyboard/app_keyboard_shortcuts.dart';
import '../onboarding/keyboard_shortcuts_guide_sheet.dart';
import 'pinch_zoom_surface.dart';
import 'post_video_player.dart';
import 'swipe_to_dismiss.dart';

/// Media type for an entry displayed inside [FullscreenImageViewer.gallery].
enum FullscreenMediaKind { image, video, swf, unavailable }

/// Describes a single post item inside [FullscreenImageViewer.gallery].
class FullscreenMediaItem {
  const FullscreenMediaItem({
    required this.id,
    required this.title,
    this.kind = FullscreenMediaKind.image,
    this.imageBuilder,
    this.thumbnailBuilder,
    this.aspectRatio,
    this.canDownload = false,
    this.duration,
  });

  final int id;
  final String title;
  final FullscreenMediaKind kind;
  final WidgetBuilder? imageBuilder;
  final WidgetBuilder? thumbnailBuilder;
  final double? aspectRatio;
  final bool canDownload;
  final double? duration;
}

/// Fullscreen dark-canvas image viewer with pinch-to-zoom, double-tap zoom,
/// clamped panning, swipe-down-to-dismiss when at default 1x scale, and
/// optional multi-post horizontal swiping via [FullscreenImageViewer.gallery].
///
/// When [autoRotateIfWidescreen] is `true` and [aspectRatio] is widescreen
/// (`>= 1.2`), phones rotate cleanly to landscape and seamlessly restore
/// portrait before closing.
///
/// When opened with [FullscreenImageViewer.gallery], popping returns the final
/// viewed `int` page index so callers (such as `PostViewerScreen`) can stay
/// perfectly in sync.
class FullscreenImageViewer extends StatefulWidget {
  const FullscreenImageViewer({
    super.key,
    required Widget this.imageWidget,
    required String this.title,
    this.onDownload,
    this.aspectRatio,
    this.autoRotateIfWidescreen = false,
  }) : items = null,
       initialIndex = 0,
       itemsListenable = null,
       itemsBuilder = null,
       onDownloadItem = null,
       onPageChanged = null,
       scrollSwitchCooldown = kPostScrollSwitchCooldown,
       scrollSwitchClock = null;

  const FullscreenImageViewer.gallery({
    super.key,
    required List<FullscreenMediaItem> this.items,
    this.initialIndex = 0,
    this.itemsListenable,
    this.itemsBuilder,
    this.onDownloadItem,
    this.onPageChanged,
    this.aspectRatio,
    this.autoRotateIfWidescreen = false,
    this.scrollSwitchCooldown = kPostScrollSwitchCooldown,
    this.scrollSwitchClock,
  }) : imageWidget = null,
       title = null,
       onDownload = null;

  final Widget? imageWidget;
  final String? title;
  final VoidCallback? onDownload;

  final List<FullscreenMediaItem>? items;
  final int initialIndex;
  final Listenable? itemsListenable;
  final List<FullscreenMediaItem> Function()? itemsBuilder;
  final void Function(int index, FullscreenMediaItem item)? onDownloadItem;
  final ValueChanged<int>? onPageChanged;

  final double? aspectRatio;
  final bool autoRotateIfWidescreen;
  final Duration scrollSwitchCooldown;
  final DateTime Function()? scrollSwitchClock;

  bool get isGallery => items != null || itemsBuilder != null;

  @override
  State<FullscreenImageViewer> createState() => _FullscreenImageViewerState();
}

class _FullscreenImageViewerState extends State<FullscreenImageViewer>
    with WidgetsBindingObserver {
  final _singleZoomController = PinchZoomController(
    minScale: 1.0,
    maxScale: 5.0,
  );
  PinchZoomController? _activeGalleryZoomController;
  int? _activeGalleryZoomIndex;
  Size _lastViewportSize = Size.zero;
  PageController? _pageController;
  late PostScrollSwitchCooldown _scrollSwitchCooldown;
  List<FullscreenMediaItem> _items = const [];
  int _currentIndex = 0;

  Offset _lastDoubleTapPosition = Offset.zero;
  bool _isSingleZoomInteracting = false;
  bool _isGalleryZoomLocked = false;
  final ValueNotifier<bool> _showChromeNotifier = ValueNotifier<bool>(true);
  late final ValueNotifier<int> _currentIndexNotifier;
  final ValueNotifier<bool> _isZoomLockedNotifier = ValueNotifier<bool>(false);
  bool _dismissed = false;

  void _syncZoomLockedNotifier() {
    final locked = _isZoomLocked;
    if (_isZoomLockedNotifier.value != locked) {
      _isZoomLockedNotifier.value = locked;
    }
  }

  void _toggleChrome() {
    if (!mounted) return;
    _showChromeNotifier.value = !_showChromeNotifier.value;
  }

  VoidCallback? _resolveCurrentDownload() {
    if (!widget.isGallery) return widget.onDownload;
    final idx = _currentIndex;
    if (_items.isEmpty || idx < 0 || idx >= _items.length) return null;
    final item = _items[idx];
    if (!item.canDownload || widget.onDownloadItem == null) return null;
    return () => widget.onDownloadItem!(idx, item);
  }

  // Gallery-mode orientation management so popping always preserves the int
  // page index result while still restoring portrait before the route pops.
  bool _orientationApplied = false;
  bool _forcedLandscape = false;
  bool _enteredImmersive = false;
  Completer<void>? _portraitCompleter;

  bool get _isZoomLocked => widget.isGallery
      ? _isGalleryZoomLocked
      : (_singleZoomController.scale > 1.01 ||
            _singleZoomController.isZoomed ||
            _isSingleZoomInteracting);

  double? get _effectiveInitialAspectRatio {
    if (widget.aspectRatio != null && widget.aspectRatio! > 0) {
      return widget.aspectRatio;
    }
    if (_items.isNotEmpty &&
        _currentIndex >= 0 &&
        _currentIndex < _items.length) {
      final ratio = _items[_currentIndex].aspectRatio;
      if (ratio != null && ratio > 0) return ratio;
    }
    return null;
  }

  bool get _useOrientationManagement {
    final ratio = _effectiveInitialAspectRatio;
    return widget.autoRotateIfWidescreen && ratio != null && ratio > 0;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scrollSwitchCooldown = PostScrollSwitchCooldown(
      cooldown: widget.scrollSwitchCooldown,
      clock: widget.scrollSwitchClock,
    );
    _singleZoomController.addListener(_onSingleZoomChanged);
    if (widget.isGallery) {
      _items = _resolveItems();
      _currentIndex = _items.isEmpty
          ? 0
          : widget.initialIndex.clamp(0, _items.length - 1);
      _pageController = PageController(initialPage: _currentIndex);
      widget.itemsListenable?.addListener(_onItemsListenableChanged);
    }
    _currentIndexNotifier = ValueNotifier<int>(_currentIndex);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.isGallery && _useOrientationManagement && !_orientationApplied) {
      _orientationApplied = true;
      _applyGalleryOrientation();
    }
  }

  @override
  void didUpdateWidget(covariant FullscreenImageViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.itemsListenable != widget.itemsListenable) {
      oldWidget.itemsListenable?.removeListener(_onItemsListenableChanged);
      if (widget.isGallery) {
        widget.itemsListenable?.addListener(_onItemsListenableChanged);
      }
    }
    if (oldWidget.scrollSwitchCooldown != widget.scrollSwitchCooldown ||
        oldWidget.scrollSwitchClock != widget.scrollSwitchClock) {
      _scrollSwitchCooldown.dispose();
      _scrollSwitchCooldown = PostScrollSwitchCooldown(
        cooldown: widget.scrollSwitchCooldown,
        clock: widget.scrollSwitchClock,
      );
    }
    if (widget.isGallery &&
        (oldWidget.items != widget.items ||
            oldWidget.itemsBuilder != widget.itemsBuilder)) {
      _syncItems();
    }
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    final completer = _portraitCompleter;
    if (completer == null || completer.isCompleted || !mounted) return;
    final view = View.maybeOf(context);
    if (view != null && view.physicalSize.height >= view.physicalSize.width) {
      completer.complete();
    }
  }

  @override
  void dispose() {
    _scrollSwitchCooldown.dispose();
    WidgetsBinding.instance.removeObserver(this);
    final completer = _portraitCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
    _portraitCompleter = null;
    _restoreGalleryOrientationImmediate();
    widget.itemsListenable?.removeListener(_onItemsListenableChanged);
    _singleZoomController
      ..removeListener(_onSingleZoomChanged)
      ..dispose();
    _pageController?.dispose();
    _showChromeNotifier.dispose();
    _currentIndexNotifier.dispose();
    _isZoomLockedNotifier.dispose();
    super.dispose();
  }

  List<FullscreenMediaItem> _resolveItems() {
    return widget.itemsBuilder?.call() ?? widget.items ?? const [];
  }

  void _syncItems() {
    final next = _resolveItems();
    if (!mounted) return;
    setState(() {
      _items = next;
      if (_items.isEmpty) {
        _currentIndex = 0;
      } else if (_currentIndex >= _items.length) {
        _currentIndex = _items.length - 1;
      }
    });
    _currentIndexNotifier.value = _currentIndex;
  }

  void _onItemsListenableChanged() {
    _syncItems();
  }

  void _onSingleZoomChanged() {
    if (!mounted) return;
    _syncZoomLockedNotifier();
  }

  void _applyGalleryOrientation() {
    final isMobile =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS);
    if (isMobile) {
      _enteredImmersive = true;
      unawaited(
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
      );
    }

    final ratio = _effectiveInitialAspectRatio;
    final view = View.maybeOf(context);
    if (ratio != null && view != null && view.devicePixelRatio > 0) {
      final shortestSide =
          (view.physicalSize / view.devicePixelRatio).shortestSide;
      if (shouldAutoRotateWidescreenVideo(
        enabled: widget.autoRotateIfWidescreen,
        aspectRatio: ratio,
        shortestSide: shortestSide,
        platform: defaultTargetPlatform,
        isWeb: kIsWeb,
      )) {
        _forcedLandscape = true;
        unawaited(
          SystemChrome.setPreferredOrientations(const [
            DeviceOrientation.landscapeLeft,
            DeviceOrientation.landscapeRight,
          ]),
        );
      }
    }
  }

  void _restoreGalleryOrientationImmediate() {
    if (_enteredImmersive) {
      _enteredImmersive = false;
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
    if (_forcedLandscape) {
      _forcedLandscape = false;
      unawaited(SystemChrome.setPreferredOrientations(const []));
    }
  }

  Future<void> _restoreGalleryOrientationBeforePop() async {
    final wasLandscape = _forcedLandscape;
    _restoreGalleryOrientationImmediate();
    if (!mounted || !wasLandscape) return;
    final view = View.maybeOf(context);
    final currentlyLandscape =
        view != null && view.physicalSize.width > view.physicalSize.height;
    if (!currentlyLandscape) return;

    final completer = Completer<void>();
    _portraitCompleter = completer;
    var didRotate = false;
    try {
      await completer.future.timeout(const Duration(milliseconds: 280));
      didRotate = true;
    } on TimeoutException {
      // Proceed immediately if device stays physically rotated or in tests.
    } finally {
      _portraitCompleter = null;
    }
    if (!mounted) return;
    if (didRotate) {
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  void _handleSingleDoubleTap(Size viewportSize) {
    _singleZoomController.toggleDoubleTapZoom(
      focalPoint: _lastDoubleTapPosition,
      viewportSize: viewportSize,
      targetScale: 2.5,
    );
  }

  void _handleGalleryPageChanged(int index) {
    if (!mounted || index < 0 || index >= _items.length) return;
    if (_activeGalleryZoomIndex != index) {
      _activeGalleryZoomController = null;
      _activeGalleryZoomIndex = null;
    }
    _currentIndex = index;
    _isGalleryZoomLocked = false;
    _currentIndexNotifier.value = index;
    _syncZoomLockedNotifier();
    widget.onPageChanged?.call(index);
  }

  void _handleGalleryZoomControllerChanged(
    int index,
    PinchZoomController? controller,
  ) {
    if (controller == null) {
      if (_activeGalleryZoomIndex == index) {
        _activeGalleryZoomController = null;
        _activeGalleryZoomIndex = null;
      }
      return;
    }
    if (index == _currentIndex) {
      _activeGalleryZoomController = controller;
      _activeGalleryZoomIndex = index;
    }
  }

  PinchZoomController? get _activeZoomController =>
      widget.isGallery ? _activeGalleryZoomController : _singleZoomController;

  void _zoomByFactor(double factor) {
    final controller = _activeZoomController;
    if (controller == null) return;
    final viewport = _lastViewportSize.isEmpty
        ? MediaQuery.sizeOf(context)
        : _lastViewportSize;
    controller.applyZoomDelta(
      scaleFactor: factor,
      focalPoint: Offset(viewport.width / 2, viewport.height / 2),
      viewportSize: viewport,
    );
  }

  void _zoomIn() => _zoomByFactor(1.35);

  void _zoomOut() => _zoomByFactor(1 / 1.35);

  void _resetZoom() => _activeZoomController?.reset();

  void _handleGalleryZoomLockChanged(int index, bool locked) {
    if (!mounted || index != _currentIndex) return;
    if (_isGalleryZoomLocked != locked) {
      _isGalleryZoomLocked = locked;
      _syncZoomLockedNotifier();
    }
  }

  void _stepGalleryPage(int delta) {
    if (!widget.isGallery || _isZoomLocked) return;
    final target = _currentIndex + delta;
    if (target < 0 || target >= _items.length) return;
    _pageController?.animateToPage(
      target,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  bool get _isGalleryCurrentlyZoomed =>
      _isZoomLocked || (_activeGalleryZoomController?.isZoomed ?? false);

  void _handleGalleryPointerSignal(PointerSignalEvent event) {
    handleMediaScrollSwitchSignal(
      event,
      enabled: widget.isGallery && _items.length > 1,
      isZoomed: _isGalleryCurrentlyZoomed,
      onSwitchDelta: _handleGalleryScrollSwitch,
    );
  }

  void _handleGalleryScrollSwitch(int delta) {
    if (!mounted || !widget.isGallery || _isGalleryCurrentlyZoomed) return;
    final target = _currentIndex + delta;
    if (target < 0 || target >= _items.length) return;
    if (!_scrollSwitchCooldown.tryAcquire()) return;
    _stepGalleryPage(delta);
  }

  bool _handleKeyEvent(
    BuildContext bodyContext,
    KeyEvent event,
    VoidCallback? currentDownload,
  ) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return false;
    final isKeyDown = event is KeyDownEvent;
    final keyboard = HardwareKeyboard.instance;
    final hasModifier =
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isAltPressed;
    final key = event.logicalKey;

    if (isKeyDown && key == LogicalKeyboardKey.escape && !hasModifier) {
      if (isEditableTextFocused()) {
        FocusManager.instance.primaryFocus?.unfocus();
        return true;
      }
      unawaited(_dismiss(bodyContext));
      return true;
    }

    if (isKeyDown &&
        key == LogicalKeyboardKey.f1 &&
        !hasModifier &&
        !keyboard.isShiftPressed) {
      unawaited(showKeyboardShortcutsGuideSheet(context: bodyContext));
      return true;
    }

    if (isKeyDown &&
        key == LogicalKeyboardKey.slash &&
        isPrimaryModifierPressed(Theme.of(bodyContext).platform) &&
        !keyboard.isAltPressed &&
        !keyboard.isShiftPressed) {
      unawaited(showKeyboardShortcutsGuideSheet(context: bodyContext));
      return true;
    }

    if (isEditableTextFocused() || hasModifier) return false;

    if (isKeyDown &&
        (key == LogicalKeyboardKey.question ||
            (key == LogicalKeyboardKey.slash && keyboard.isShiftPressed) ||
            event.character == '?')) {
      unawaited(showKeyboardShortcutsGuideSheet(context: bodyContext));
      return true;
    }

    if (key == LogicalKeyboardKey.add ||
        key == LogicalKeyboardKey.equal ||
        key == LogicalKeyboardKey.numpadAdd ||
        event.character == '+' ||
        event.character == '=') {
      _zoomIn();
      return true;
    }

    if (key == LogicalKeyboardKey.minus ||
        key == LogicalKeyboardKey.numpadSubtract ||
        event.character == '-') {
      _zoomOut();
      return true;
    }

    if (isKeyDown &&
        (key == LogicalKeyboardKey.digit0 ||
            key == LogicalKeyboardKey.numpad0 ||
            event.character == '0')) {
      _resetZoom();
      return true;
    }

    if (keyboard.isShiftPressed) return false;

    if (key == LogicalKeyboardKey.arrowLeft) {
      if (widget.isGallery) {
        _stepGalleryPage(-1);
        return true;
      }
      return false;
    }

    if (key == LogicalKeyboardKey.arrowRight) {
      if (widget.isGallery) {
        _stepGalleryPage(1);
        return true;
      }
      return false;
    }

    if (!isKeyDown) return false;

    if (key == LogicalKeyboardKey.keyS) {
      if (currentDownload != null) {
        currentDownload();
        return true;
      }
      return false;
    }

    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.keyV) {
      unawaited(_dismiss(bodyContext));
      return true;
    }

    return false;
  }

  Future<void> _dismiss(BuildContext dismissContext) async {
    if (_dismissed || !mounted) return;
    _dismissed = true;
    if (!widget.isGallery) {
      await FullscreenVideoOrientationScope.restoreAndPop(dismissContext);
      return;
    }
    await _restoreGalleryOrientationBeforePop();
    if (!mounted || !dismissContext.mounted) return;
    Navigator.of(dismissContext).pop(_currentIndex);
  }

  @override
  Widget build(BuildContext context) {
    final useSingleOrientationScope =
        !widget.isGallery && _useOrientationManagement;

    Widget buildBody(BuildContext bodyContext) {
      final content = AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light.copyWith(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.light,
          statusBarBrightness: Brightness.dark,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarIconBrightness: Brightness.light,
          systemNavigationBarContrastEnforced: false,
        ),
        child: Scaffold(
          backgroundColor: Colors.black,
          body: LayoutBuilder(
            builder: (context, constraints) {
              final viewportSize = constraints.biggest;
              if (viewportSize.isFinite && !viewportSize.isEmpty) {
                _lastViewportSize = viewportSize;
              }

              final Widget stage = widget.isGallery
                  ? Listener(
                      behavior: HitTestBehavior.translucent,
                      onPointerSignal: _handleGalleryPointerSignal,
                      child: ValueListenableBuilder<bool>(
                        valueListenable: _isZoomLockedNotifier,
                        builder: (context, isZoomLocked, _) => PageView.builder(
                          key: const ValueKey('fullscreen_gallery_page_view'),
                          controller: _pageController,
                          allowImplicitScrolling: true,
                          physics: isZoomLocked
                              ? const NeverScrollableScrollPhysics()
                              : null,
                          itemCount: _items.length,
                          onPageChanged: _handleGalleryPageChanged,
                          itemBuilder: (pageContext, index) {
                            final item = _items[index];
                            if (item.kind != FullscreenMediaKind.image ||
                                item.imageBuilder == null) {
                              return RepaintBoundary(
                                key: ValueKey(
                                  'fullscreen_page_repaint_boundary_${item.id}',
                                ),
                                child: ValueListenableBuilder<int>(
                                  valueListenable: _currentIndexNotifier,
                                  builder: (context, activeIndex, _) =>
                                      _FullscreenNonStillPage(
                                        key: ValueKey(
                                          'fullscreen_non_still_${item.id}',
                                        ),
                                        item: item,
                                        isActive: index == activeIndex,
                                        onToggleChrome: _toggleChrome,
                                        onReturnToPost: () =>
                                            unawaited(_dismiss(bodyContext)),
                                      ),
                                ),
                              );
                            }
                            final builtImage = item.imageBuilder!(pageContext);
                            return RepaintBoundary(
                              key: ValueKey(
                                'fullscreen_page_repaint_boundary_${item.id}',
                              ),
                              child: ValueListenableBuilder<int>(
                                valueListenable: _currentIndexNotifier,
                                child: builtImage,
                                builder: (context, activeIndex, imageChild) =>
                                    _FullscreenGalleryImagePage(
                                      key: ValueKey(
                                        'fullscreen_image_page_${item.id}',
                                      ),
                                      isActive: index == activeIndex,
                                      imageWidget: imageChild!,
                                      onToggleChrome: _toggleChrome,
                                      onZoomLockChanged: (locked) =>
                                          _handleGalleryZoomLockChanged(
                                            index,
                                            locked,
                                          ),
                                      onZoomControllerChanged: (controller) =>
                                          _handleGalleryZoomControllerChanged(
                                            index,
                                            controller,
                                          ),
                                    ),
                              ),
                            );
                          },
                        ),
                      ),
                    )
                  : RepaintBoundary(
                      child: PinchZoomSurface(
                        controller: _singleZoomController,
                        showResetChip: true,
                        resetChipAlignment: Alignment.bottomRight,
                        resetChipPadding: const EdgeInsets.fromLTRB(
                          0,
                          0,
                          16,
                          24,
                        ),
                        onInteractionChanged: (interacting) {
                          if (_isSingleZoomInteracting != interacting &&
                              mounted) {
                            _isSingleZoomInteracting = interacting;
                            _syncZoomLockedNotifier();
                          }
                        },
                        gestureOverlay: GestureDetector(
                          key: const ValueKey('fullscreen_zoom_surface'),
                          behavior: HitTestBehavior.translucent,
                          onTap: _toggleChrome,
                          onDoubleTapDown: (details) {
                            _lastDoubleTapPosition = details.localPosition;
                          },
                          onDoubleTap: () =>
                              _handleSingleDoubleTap(viewportSize),
                          child: const SizedBox.expand(),
                        ),
                        child: Center(child: widget.imageWidget),
                      ),
                    );

              return Stack(
                fit: StackFit.expand,
                children: [
                  ValueListenableBuilder<bool>(
                    valueListenable: _isZoomLockedNotifier,
                    child: stage,
                    builder: (context, disableDismiss, child) =>
                        SwipeDownToDismiss(
                          enabled: !disableDismiss,
                          animateDrag: false,
                          canStartDismiss: () => !disableDismiss,
                          onDismiss: () => unawaited(_dismiss(bodyContext)),
                          child: child!,
                        ),
                  ),
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: ListenableBuilder(
                      listenable: Listenable.merge([
                        _showChromeNotifier,
                        _currentIndexNotifier,
                      ]),
                      builder: (context, _) {
                        if (!_showChromeNotifier.value) {
                          return const SizedBox.shrink();
                        }
                        final activeIndex = _currentIndexNotifier.value;
                        final currentItem =
                            widget.isGallery &&
                                _items.isNotEmpty &&
                                activeIndex >= 0 &&
                                activeIndex < _items.length
                            ? _items[activeIndex]
                            : null;
                        final currentTitle = widget.isGallery
                            ? (currentItem?.title ?? '')
                            : (widget.title ?? '');
                        final currentDownload = _resolveCurrentDownload();
                        return SafeArea(
                          child: DecoratedBox(
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [Colors.black54, Colors.transparent],
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 8,
                              ),
                              child: Row(
                                children: [
                                  IconButton(
                                    tooltip: 'Close fullscreen',
                                    color: Colors.white,
                                    onPressed: () =>
                                        unawaited(_dismiss(bodyContext)),
                                    icon: const Icon(Icons.arrow_back),
                                  ),
                                  const SizedBox(width: 4),
                                  Expanded(
                                    child: Text(
                                      currentTitle,
                                      style: Theme.of(bodyContext)
                                          .textTheme
                                          .titleMedium
                                          ?.copyWith(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w600,
                                          ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  if (widget.isGallery && _items.length > 1)
                                    Padding(
                                      padding: const EdgeInsets.only(right: 4),
                                      child: DecoratedBox(
                                        key: const ValueKey(
                                          'fullscreen_page_counter',
                                        ),
                                        decoration: ShapeDecoration(
                                          color: Colors.black.withValues(
                                            alpha: 0.45,
                                          ),
                                          shape: StadiumBorder(
                                            side: BorderSide(
                                              color: Colors.white.withValues(
                                                alpha: 0.2,
                                              ),
                                            ),
                                          ),
                                        ),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                            vertical: 4,
                                          ),
                                          child: Text(
                                            '${activeIndex + 1} / ${_items.length}',
                                            style: Theme.of(bodyContext)
                                                .textTheme
                                                .labelMedium
                                                ?.copyWith(
                                                  color: Colors.white,
                                                  fontWeight: FontWeight.w600,
                                                  fontFeatures: const [
                                                    FontFeature.tabularFigures(),
                                                  ],
                                                ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  if (currentDownload != null)
                                    IconButton(
                                      tooltip: 'Download',
                                      color: Colors.white,
                                      onPressed: currentDownload,
                                      icon: const Icon(Icons.download_rounded),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      );

      final withShortcuts = AppRouteShortcutListener(
        onKeyEvent: (event) =>
            _handleKeyEvent(bodyContext, event, _resolveCurrentDownload()),
        child: Focus(autofocus: true, child: content),
      );

      if (widget.isGallery) {
        return PopScope<int>(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) {
              unawaited(_dismiss(bodyContext));
            }
          },
          child: withShortcuts,
        );
      }

      return withShortcuts;
    }

    if (useSingleOrientationScope) {
      return FullscreenVideoOrientationScope(
        aspectRatio: widget.aspectRatio!,
        autoRotateWidescreenVideos: true,
        child: Builder(builder: buildBody),
      );
    }
    return buildBody(context);
  }
}

class _FullscreenGalleryImagePage extends StatefulWidget {
  const _FullscreenGalleryImagePage({
    super.key,
    required this.isActive,
    required this.imageWidget,
    required this.onToggleChrome,
    required this.onZoomLockChanged,
    required this.onZoomControllerChanged,
  });

  final bool isActive;
  final Widget imageWidget;
  final VoidCallback onToggleChrome;
  final ValueChanged<bool> onZoomLockChanged;
  final ValueChanged<PinchZoomController?> onZoomControllerChanged;

  @override
  State<_FullscreenGalleryImagePage> createState() =>
      _FullscreenGalleryImagePageState();
}

class _FullscreenGalleryImagePageState
    extends State<_FullscreenGalleryImagePage> {
  final _zoomController = PinchZoomController(minScale: 1.0, maxScale: 5.0);
  Offset _lastDoubleTapPosition = Offset.zero;
  bool _isInteracting = false;
  bool _lastReportedLocked = false;

  bool get _isLocked =>
      _zoomController.scale > 1.01 ||
      _zoomController.isZoomed ||
      _isInteracting;

  @override
  void initState() {
    super.initState();
    _zoomController.addListener(_onZoomChanged);
    if (widget.isActive) {
      widget.onZoomControllerChanged(_zoomController);
    }
  }

  @override
  void didUpdateWidget(covariant _FullscreenGalleryImagePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.isActive && widget.isActive) {
      widget.onZoomControllerChanged(_zoomController);
    } else if (oldWidget.isActive && !widget.isActive) {
      widget.onZoomControllerChanged(null);
      _isInteracting = false;
      _lastReportedLocked = false;
      if (_zoomController.scale != 1.0 || _zoomController.isZoomed) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _zoomController.reset();
        });
      }
    }
  }

  @override
  void dispose() {
    widget.onZoomControllerChanged(null);
    _zoomController
      ..removeListener(_onZoomChanged)
      ..dispose();
    super.dispose();
  }

  void _notifyLockState() {
    final locked = _isLocked;
    if (locked != _lastReportedLocked) {
      _lastReportedLocked = locked;
      widget.onZoomLockChanged(locked);
    }
  }

  void _onZoomChanged() {
    if (!mounted) return;
    _notifyLockState();
  }

  void _handleDoubleTap(Size viewportSize) {
    _zoomController.toggleDoubleTapZoom(
      focalPoint: _lastDoubleTapPosition,
      viewportSize: viewportSize,
      targetScale: 2.5,
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportSize = constraints.biggest;
        return PinchZoomSurface(
          controller: _zoomController,
          showResetChip: true,
          resetChipAlignment: Alignment.bottomRight,
          resetChipPadding: const EdgeInsets.fromLTRB(0, 0, 16, 24),
          onInteractionChanged: (interacting) {
            if (_isInteracting != interacting && mounted) {
              _isInteracting = interacting;
              _notifyLockState();
            }
          },
          gestureOverlay: GestureDetector(
            key: widget.isActive
                ? const ValueKey('fullscreen_zoom_surface')
                : null,
            behavior: HitTestBehavior.translucent,
            onTap: widget.onToggleChrome,
            onDoubleTapDown: (details) {
              _lastDoubleTapPosition = details.localPosition;
            },
            onDoubleTap: () => _handleDoubleTap(viewportSize),
            child: const SizedBox.expand(),
          ),
          child: Center(child: widget.imageWidget),
        );
      },
    );
  }
}

class _FullscreenNonStillPage extends StatelessWidget {
  const _FullscreenNonStillPage({
    super.key,
    required this.item,
    required this.isActive,
    required this.onToggleChrome,
    required this.onReturnToPost,
  });

  final FullscreenMediaItem item;
  final bool isActive;
  final VoidCallback onToggleChrome;
  final VoidCallback onReturnToPost;

  String _formatDuration(double seconds) {
    final total = seconds.round();
    final mins = total ~/ 60;
    final secs = total % 60;
    return '$mins:${secs.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isVideo = item.kind == FullscreenMediaKind.video;
    final isSwf = item.kind == FullscreenMediaKind.swf;

    final IconData badgeIcon = isVideo
        ? Icons.play_arrow_rounded
        : (isSwf ? Icons.extension_outlined : Icons.image_not_supported_outlined);
    final String heading = isVideo
        ? (item.duration != null && item.duration! > 0
              ? 'Video · ${_formatDuration(item.duration!)}'
              : 'Video post')
        : (isSwf ? 'Flash (.swf) post' : 'Media unavailable');
    final String subtitle = isVideo
        ? 'Return to post view to play this video.'
        : (isSwf
              ? 'Return to post view to download or open in browser.'
              : 'This post has no viewable image.');

    return GestureDetector(
      key: isActive ? const ValueKey('fullscreen_zoom_surface') : null,
      behavior: HitTestBehavior.opaque,
      onTap: onToggleChrome,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (item.thumbnailBuilder != null)
            Center(child: item.thumbnailBuilder!(context)),
          ColoredBox(color: Colors.black.withValues(alpha: 0.45)),
          Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.78),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.2),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 56,
                          height: 56,
                          decoration: BoxDecoration(
                            color: colors.primaryContainer,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            badgeIcon,
                            size: 32,
                            color: colors.onPrimaryContainer,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          heading,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          subtitle,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: Colors.white70,
                          ),
                        ),
                        const SizedBox(height: 16),
                        FilledButton.tonalIcon(
                          key: isActive
                              ? const ValueKey(
                                  'fullscreen_non_still_return_button',
                                )
                              : null,
                          onPressed: onReturnToPost,
                          icon: Icon(
                            isVideo
                                ? Icons.play_arrow_rounded
                                : Icons.open_in_new_rounded,
                          ),
                          label: Text(
                            isVideo ? 'Play in post view' : 'Return to post',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
