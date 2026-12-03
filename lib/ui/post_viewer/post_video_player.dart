import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:video_player/video_player.dart';

import '../../data/api/e621_api_client.dart';
import '../../data/settings/app_settings.dart';
import '../keyboard/app_keyboard_shortcuts.dart';
import '../onboarding/keyboard_shortcuts_guide_sheet.dart';
import '../widgets/cached_post_image.dart';
import '../widgets/expressive_ui.dart';
import 'pinch_zoom_surface.dart';

export '../../data/settings/app_settings.dart' show VideoPlaybackPreferences;

/// Video playback backend selected per host platform.
enum VideoPlayerEngine {
  /// Native Android Media3/ExoPlayer via `video_player` (supports WebM + MP4
  /// natively without bundling `libmpv.so`).
  nativeAndroid,

  /// `media_kit` (`libmpv`) for iOS and desktop platforms (Linux/macOS/Windows).
  mediaKit,
}

/// Selects the playback engine for [platform]: Android uses native ExoPlayer
/// (`video_player`), while iOS and desktop platforms use `media_kit`.
VideoPlayerEngine videoPlayerEngineForPlatform({
  required TargetPlatform platform,
  required bool isWeb,
}) {
  if (!isWeb && platform == TargetPlatform.android) {
    return VideoPlayerEngine.nativeAndroid;
  }
  return VideoPlayerEngine.mediaKit;
}

/// Returns `true` when fullscreen video playback should automatically rotate a
/// handheld phone into landscape orientation for a widescreen video.
///
/// Only activates on Android/iOS phones (`shortestSide < 600`) when [enabled]
/// is `true` and the video is genuinely widescreen (`aspectRatio >= 1.2`).
bool shouldAutoRotateWidescreenVideo({
  required bool enabled,
  required double aspectRatio,
  required double shortestSide,
  required TargetPlatform platform,
  required bool isWeb,
}) {
  if (!enabled || isWeb) return false;
  if (platform != TargetPlatform.android && platform != TargetPlatform.iOS) {
    return false;
  }
  if (shortestSide >= 600) return false;
  if (!aspectRatio.isFinite || aspectRatio <= 0) return false;
  return aspectRatio >= 1.2;
}

/// Lightweight controller allowing keyboard shortcuts (such as `Space`/`K`,
/// `M`, `J`/`L`, `Enter`/`V` in `PostViewerScreen`) to drive the active inline
/// [PostVideoPlayer] across both `media_kit` and native `video_player`
/// backends.
class PostVideoKeyboardController {
  Future<void> Function()? _onTogglePlayPause;
  Future<void> Function()? _onToggleMute;
  Future<void> Function(Duration delta)? _onSeekRelative;

  /// Callback invoked when fullscreen video playback is requested via keyboard.
  VoidCallback? onOpenFullscreen;

  Object? _ownerToken;

  /// Whether an active inline video player is currently attached.
  bool get hasAttachedPlayer => _ownerToken != null;

  /// Attaches playback callbacks from the currently active inline player.
  void attach({
    required Object owner,
    required Future<void> Function() onTogglePlayPause,
    required Future<void> Function() onToggleMute,
    required Future<void> Function(Duration delta) onSeekRelative,
    required VoidCallback onOpenFullscreen,
  }) {
    _ownerToken = owner;
    _onTogglePlayPause = onTogglePlayPause;
    _onToggleMute = onToggleMute;
    _onSeekRelative = onSeekRelative;
    this.onOpenFullscreen = onOpenFullscreen;
  }

  /// Detaches callbacks only if [owner] is still the active bound player.
  void detach(Object owner) {
    if (!identical(_ownerToken, owner)) return;
    _ownerToken = null;
    _onTogglePlayPause = null;
    _onToggleMute = null;
    _onSeekRelative = null;
    onOpenFullscreen = null;
  }

  /// Toggles play/pause on the active inline video player.
  Future<void> togglePlayPause() async {
    await _onTogglePlayPause?.call();
  }

  /// Toggles mute on the active inline video player.
  Future<void> toggleMute() async {
    await _onToggleMute?.call();
  }

  /// Seeks the active inline video player by [delta].
  Future<void> seekRelative(Duration delta) async {
    await _onSeekRelative?.call(delta);
  }

  /// Opens fullscreen video playback if an active inline player is attached.
  void openFullscreen() {
    onOpenFullscreen?.call();
  }
}

/// Inherited scope providing a [PostVideoKeyboardController] to descendant
/// [PostVideoPlayer] widgets without requiring intermediate wrappers to thread
/// it explicitly.
class PostVideoKeyboardScope extends InheritedWidget {
  const PostVideoKeyboardScope({
    super.key,
    required this.controller,
    required super.child,
  });

  final PostVideoKeyboardController controller;

  static PostVideoKeyboardController? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<PostVideoKeyboardScope>()
        ?.controller;
  }

  @override
  bool updateShouldNotify(PostVideoKeyboardScope oldWidget) =>
      oldWidget.controller != controller;
}

/// A post's last incomplete position during one viewer session.
class PostVideoResumePosition {
  Duration? _position;

  Duration? forDuration(Duration duration) {
    final position = _position;
    if (position == null || (duration > Duration.zero && position >= duration)) {
      return null;
    }
    return position;
  }

  void remember(
    Duration position,
    Duration duration, {
    required bool completed,
  }) {
    if (completed) {
      _position = null;
    } else if (duration > Duration.zero) {
      _position = position > Duration.zero && position < duration
          ? position
          : null;
    }
  }
}

/// Parameters passed to a video player builder so tests can substitute a stub.
class PostVideoPlayerConfig {
  const PostVideoPlayerConfig({
    required this.url,
    required this.posterUrl,
    required this.isActive,
    this.aspectRatio,
    this.autoRotateWidescreenVideos = false,
    this.videoLongPressSpeed = AppSettings.defaultVideoLongPressSpeed,
    this.canStartDismiss,
    this.onMinimizeDismiss,
    this.onOpenExternal,
    this.onZoomChanged,
    this.keyboardController,
    this.resumePosition,
  });

  final String url;
  final String? posterUrl;
  final bool isActive;
  final double? aspectRatio;
  final bool autoRotateWidescreenVideos;
  final double videoLongPressSpeed;
  final bool Function()? canStartDismiss;
  final VoidCallback? onMinimizeDismiss;
  final VoidCallback? onOpenExternal;
  final ValueChanged<bool>? onZoomChanged;
  final PostVideoKeyboardController? keyboardController;
  final PostVideoResumePosition? resumePosition;
}

typedef PostVideoPlayerBuilder =
    Widget Function(BuildContext context, PostVideoPlayerConfig config);

/// Material 3 Expressive overlay controls and gestures wrapped around any video
/// surface.
///
/// - Dynamic theme-colored floating pill dock with an M3 Expressive gapped
///   handle scrubber, morphing play/pause shape, and connected toggle buttons.
/// - Tap: toggles translucent controls (auto-hides while playing).
/// - Double-tap left/right halves: seeks `-5s` / `+5s` with tonal pill feedback.
/// - Long-press & hold: temporarily speeds up playback to [longPressSpeed]
///   with a top-center speed pill, restoring `1.0x` immediately on release.
/// - Swipe up (when inline): calls [onMaximize] to open fullscreen video.
/// - Swipe down (when fullscreen): calls [onMinimize] to return to inline.
/// - Swipe down (when inline & [canStartDismiss]): calls [onDismiss].
class ExpressiveVideoControlsOverlay extends StatefulWidget {
  const ExpressiveVideoControlsOverlay({
    super.key,
    required this.child,
    required this.isPlaying,
    required this.isBuffering,
    required this.isMuted,
    required this.isLooping,
    required this.isFullscreen,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.positionListenable,
    this.durationListenable,
    required this.onTogglePlayPause,
    required this.onSeekTo,
    required this.onSeekRelative,
    required this.onToggleMute,
    required this.onToggleLoop,
    this.longPressSpeed = AppSettings.defaultVideoLongPressSpeed,
    this.onPlaybackSpeedChanged,
    this.canStartDismiss,
    this.onMaximize,
    this.onMinimize,
    this.onDismiss,
    this.onZoomChanged,
  });

  final Widget child;
  final bool isPlaying;
  final bool isBuffering;
  final bool isMuted;
  final bool isLooping;
  final bool isFullscreen;
  final Duration position;
  final Duration duration;

  /// Optional live playback position listenable. When provided, only the
  /// scrubber & timestamp inside `if (_controlsVisible)` subscribe to it so
  /// playback ticks never rebuild the video surface or hidden controls.
  final ValueListenable<Duration>? positionListenable;

  /// Optional live video duration listenable paired with [positionListenable].
  final ValueListenable<Duration>? durationListenable;
  final VoidCallback onTogglePlayPause;
  final ValueChanged<Duration> onSeekTo;
  final ValueChanged<Duration> onSeekRelative;
  final VoidCallback onToggleMute;
  final VoidCallback onToggleLoop;

  /// Playback speed multiplier applied while long-pressing the video surface.
  final double longPressSpeed;

  /// Callback invoked when temporary long-press playback speed activates
  /// (`longPressSpeed`) or restores (`1.0`).
  final ValueChanged<double>? onPlaybackSpeedChanged;
  final bool Function()? canStartDismiss;
  final VoidCallback? onMaximize;
  final VoidCallback? onMinimize;
  final VoidCallback? onDismiss;
  final ValueChanged<bool>? onZoomChanged;

  @override
  State<ExpressiveVideoControlsOverlay> createState() =>
      _ExpressiveVideoControlsOverlayState();
}

/// Backward-compatible alias for [ExpressiveVideoControlsOverlay].
typedef YouTubeVideoControlsOverlay = ExpressiveVideoControlsOverlay;

class _ExpressiveVideoControlsOverlayState
    extends State<ExpressiveVideoControlsOverlay> {
  final PinchZoomController _zoomController = PinchZoomController(
    minScale: 1.0,
    maxScale: 5.0,
  );
  final Set<int> _activePointers = {};
  bool _hadMultiTouch = false;
  bool _isZoomInteracting = false;
  bool _controlsVisible = true;
  Timer? _hideTimer;
  Timer? _seekBadgeTimer;
  String? _seekBadgeText;
  bool _seekBadgeOnRight = false;
  Offset _lastDoubleTapLocal = Offset.zero;
  double _verticalDragDelta = 0;
  bool _isScrubbing = false;
  bool _isLongPressSpeedActive = false;
  double _appliedLongPressSpeed = 1.0;

  static String _formatSpeedLabel(double speed) =>
      speed == speed.roundToDouble() ? '${speed.toInt()}×' : '$speed×';

  @override
  void initState() {
    super.initState();
    _zoomController.addListener(_onZoomControllerChanged);
    _scheduleAutoHide();
  }

  @override
  void didUpdateWidget(covariant ExpressiveVideoControlsOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isFullscreen != widget.isFullscreen &&
        (_zoomController.isZoomed || _zoomController.scale != 1.0)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _zoomController.reset();
      });
    }
    if (oldWidget.isFullscreen != widget.isFullscreen &&
        _isLongPressSpeedActive) {
      _endLongPressSpeedup();
    } else if (_isLongPressSpeedActive &&
        oldWidget.longPressSpeed != widget.longPressSpeed) {
      if (widget.longPressSpeed <= 1.0) {
        _endLongPressSpeedup();
      } else {
        _appliedLongPressSpeed = widget.longPressSpeed;
        widget.onPlaybackSpeedChanged?.call(widget.longPressSpeed);
      }
    }
    if (!oldWidget.isPlaying && widget.isPlaying && _controlsVisible) {
      _scheduleAutoHide();
    } else if (!widget.isPlaying) {
      _hideTimer?.cancel();
    }
  }

  @override
  void dispose() {
    _endLongPressSpeedup(notifyState: false);
    _zoomController
      ..removeListener(_onZoomControllerChanged)
      ..dispose();
    _hideTimer?.cancel();
    _seekBadgeTimer?.cancel();
    super.dispose();
  }

  void _onZoomControllerChanged() {
    if (mounted) setState(() {});
  }

  void _startLongPressSpeedup() {
    if (_isLongPressSpeedActive ||
        _activePointers.length > 1 ||
        _hadMultiTouch ||
        _isScrubbing ||
        widget.longPressSpeed <= 1.0) {
      return;
    }
    final targetSpeed = widget.longPressSpeed;
    HapticFeedback.selectionClick();
    setState(() {
      _isLongPressSpeedActive = true;
      _appliedLongPressSpeed = targetSpeed;
    });
    widget.onPlaybackSpeedChanged?.call(targetSpeed);
  }

  void _endLongPressSpeedup({bool notifyState = true}) {
    if (!_isLongPressSpeedActive && _appliedLongPressSpeed == 1.0) {
      return;
    }
    _isLongPressSpeedActive = false;
    _appliedLongPressSpeed = 1.0;
    widget.onPlaybackSpeedChanged?.call(1.0);
    if (notifyState && mounted) {
      setState(() {});
    }
  }

  void _handlePointerDown(PointerDownEvent event) {
    _activePointers.add(event.pointer);
    if (_activePointers.length > 1) {
      _hadMultiTouch = true;
      _verticalDragDelta = 0;
      if (_isLongPressSpeedActive) {
        _endLongPressSpeedup();
      }
    }
  }

  void _handlePointerEnd(int pointerId) {
    _activePointers.remove(pointerId);
    if (_activePointers.isEmpty) {
      _hadMultiTouch = false;
      if (_isLongPressSpeedActive) {
        _endLongPressSpeedup();
      }
    }
  }

  void _scheduleAutoHide() {
    _hideTimer?.cancel();
    if (!widget.isPlaying || _isScrubbing) return;
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && widget.isPlaying && !_isScrubbing) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  void _handleScrubbingChanged(bool scrubbing) {
    _isScrubbing = scrubbing;
    if (scrubbing) {
      _hideTimer?.cancel();
    } else {
      _scheduleAutoHide();
    }
  }

  void _toggleControls() {
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) {
      _scheduleAutoHide();
    } else {
      _hideTimer?.cancel();
    }
  }

  void _triggerRelativeSeek(Duration delta, {bool showBadge = true}) {
    widget.onSeekRelative(delta);
    if (!showBadge) return;
    final isRight = !delta.isNegative;
    final seconds = delta.inSeconds.abs();
    _seekBadgeTimer?.cancel();
    setState(() {
      _seekBadgeOnRight = isRight;
      _seekBadgeText = isRight ? '+${seconds}s' : '-${seconds}s';
    });
    _seekBadgeTimer = Timer(const Duration(milliseconds: 650), () {
      if (mounted) {
        setState(() => _seekBadgeText = null);
      }
    });
  }

  void _handleDoubleTap(double width) {
    final isRight = _lastDoubleTapLocal.dx >= width / 2;
    final delta = isRight
        ? const Duration(seconds: 5)
        : const Duration(seconds: -5);
    _triggerRelativeSeek(delta);
  }

  void _handleVerticalDragStart(DragStartDetails details) {
    _verticalDragDelta = 0;
  }

  void _handleVerticalDragUpdate(DragUpdateDetails details) {
    if (_activePointers.length > 1 ||
        _hadMultiTouch ||
        _zoomController.isZoomed ||
        _isZoomInteracting ||
        _isLongPressSpeedActive) {
      _verticalDragDelta = 0;
      return;
    }
    _verticalDragDelta += details.delta.dy;
  }

  void _handleVerticalDragEnd(DragEndDetails details) {
    if (_activePointers.length > 1 ||
        _hadMultiTouch ||
        _zoomController.isZoomed ||
        _isZoomInteracting ||
        _isLongPressSpeedActive) {
      _verticalDragDelta = 0;
      return;
    }
    final velocity = details.primaryVelocity ?? 0;

    if (!widget.isFullscreen) {
      if (_verticalDragDelta <= -60 || velocity <= -450) {
        widget.onMaximize?.call();
      } else if ((_verticalDragDelta >= 90 || velocity >= 600) &&
          (widget.canStartDismiss?.call() ?? true)) {
        widget.onDismiss?.call();
      }
    } else {
      if (_verticalDragDelta >= 60 || velocity >= 450) {
        widget.onMinimize?.call();
      }
    }
    _verticalDragDelta = 0;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final dockSurface = colors.surfaceContainerHigh.withValues(alpha: 0.82);
    final dockBorder = colors.outlineVariant.withValues(alpha: 0.30);

    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = !widget.isFullscreen && constraints.maxHeight < 280;
        final isNarrow = !widget.isFullscreen && constraints.maxWidth < 310;
        final isUltraNarrow =
            !widget.isFullscreen && constraints.maxWidth < 210;
        final isTinyWidth = !widget.isFullscreen && constraints.maxWidth < 120;
        final showSkipButtons =
            constraints.maxWidth >= 300 && constraints.maxHeight >= 150;
        final showSecondaryToggles = widget.isFullscreen || !isUltraNarrow;
        final showBottomDock =
            widget.isFullscreen ||
            (constraints.maxWidth >= 56 && constraints.maxHeight >= 84);
        final dockHeight = widget.isFullscreen
            ? 44.0
            : (isTinyWidth ? 32.0 : 38.0);
        final buttonHeight = widget.isFullscreen
            ? 32.0
            : (isNarrow ? 26.0 : 28.0);
        final buttonWidth = widget.isFullscreen
            ? 36.0
            : (isTinyWidth ? 26.0 : (isNarrow ? 28.0 : 30.0));
        final showDurationLabel = constraints.maxWidth >= 310;
        final dockOuterPadding = isTinyWidth
            ? const EdgeInsets.fromLTRB(4, 0, 4, 4)
            : (isUltraNarrow
                  ? const EdgeInsets.fromLTRB(8, 0, 8, 8)
                  : (isNarrow
                        ? const EdgeInsets.fromLTRB(8, 0, 8, 8)
                        : const EdgeInsets.fromLTRB(12, 0, 12, 8)));
        final dockInnerPadding = isTinyWidth
            ? const EdgeInsets.fromLTRB(4, 0, 4, 0)
            : (isNarrow
                  ? const EdgeInsets.fromLTRB(8, 0, 4, 0)
                  : const EdgeInsets.fromLTRB(12, 0, 4, 0));
        final basePlaySize = widget.isFullscreen
            ? 56.0
            : (isCompact ? 44.0 : 50.0);
        final reservedBottomHeight = showBottomDock
            ? (dockHeight + dockOuterPadding.vertical)
            : 0.0;
        final availablePlayWidth = constraints.maxWidth >= 48.0
            ? constraints.maxWidth - 4.0
            : math.max(0.0, constraints.maxWidth);
        final availablePlayHeight =
            (constraints.maxHeight - reservedBottomHeight) >= 48.0
            ? constraints.maxHeight - reservedBottomHeight - 4.0
            : math.max(0.0, constraints.maxHeight - reservedBottomHeight);
        final playSize = widget.isFullscreen
            ? basePlaySize
            : math.min(
                basePlaySize,
                math.min(availablePlayWidth, availablePlayHeight),
              );
        const skipSize = 44.0;

        final zoomBlocksSwipe =
            _zoomController.isZoomed || _isZoomInteracting;

        return Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: _handlePointerDown,
          onPointerUp: (e) => _handlePointerEnd(e.pointer),
          onPointerCancel: (e) => _handlePointerEnd(e.pointer),
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onVerticalDragStart: zoomBlocksSwipe
                ? null
                : _handleVerticalDragStart,
            onVerticalDragUpdate: zoomBlocksSwipe
                ? null
                : _handleVerticalDragUpdate,
            onVerticalDragEnd: zoomBlocksSwipe ? null : _handleVerticalDragEnd,
            child: Stack(
              fit: StackFit.expand,
              children: [
                PinchZoomSurface(
                  controller: _zoomController,
                  showResetChip: false,
                  onInteractionChanged: (interacting) {
                    if (_isZoomInteracting != interacting && mounted) {
                      setState(() => _isZoomInteracting = interacting);
                    }
                    widget.onZoomChanged?.call(interacting);
                  },
                  gestureOverlay: GestureDetector(
                    key: const ValueKey('video_gesture_surface'),
                    behavior: HitTestBehavior.translucent,
                    onTap: _toggleControls,
                    onDoubleTapDown: (details) {
                      _lastDoubleTapLocal = details.localPosition;
                    },
                    onDoubleTap: () => _handleDoubleTap(constraints.maxWidth),
                    onLongPressStart: (_) => _startLongPressSpeedup(),
                    onLongPressEnd: (_) => _endLongPressSpeedup(),
                    onLongPressUp: _endLongPressSpeedup,
                    onLongPressCancel: _endLongPressSpeedup,
                    child: const SizedBox.expand(),
                  ),
                  child: widget.child,
                ),
              if (_seekBadgeText != null)
                IgnorePointer(
                  child: Align(
                    alignment: _seekBadgeOnRight
                        ? const Alignment(0.58, -0.1)
                        : const Alignment(-0.58, -0.1),
                    child: Material(
                      key: const ValueKey('video_seek_feedback_pill'),
                      color: colors.primaryContainer.withValues(alpha: 0.94),
                      elevation: 2,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _seekBadgeOnRight
                                  ? Icons.fast_forward_rounded
                                  : Icons.fast_rewind_rounded,
                              color: colors.onPrimaryContainer,
                              size: 16,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              _seekBadgeText!,
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: colors.onPrimaryContainer,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              if (widget.isBuffering)
                IgnorePointer(
                  child: Center(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: dockSurface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: dockBorder),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.8,
                            strokeCap: StrokeCap.round,
                            color: colors.primary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _controlsVisible ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: const [0.0, 0.55, 1.0],
                        colors: [
                          colors.scrim.withValues(alpha: 0.24),
                          Colors.transparent,
                          colors.scrim.withValues(alpha: 0.44),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (_controlsVisible)
                Positioned.fill(
                  child: SafeArea(
                    top: widget.isFullscreen,
                    bottom: widget.isFullscreen,
                    child: Column(
                      children: [
                        if (widget.isFullscreen)
                          Align(
                            alignment: Alignment.topLeft,
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                              child: Material(
                                color: dockSurface,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                  side: BorderSide(color: dockBorder),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  onTap: widget.onMinimize,
                                  child: Tooltip(
                                    message: 'Minimize video',
                                    child: SizedBox(
                                      width: 44,
                                      height: 44,
                                      child: Icon(
                                        Icons.keyboard_arrow_down_rounded,
                                        size: 24,
                                        color: colors.onSurface,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        Expanded(
                          child: widget.isBuffering
                              ? const SizedBox.shrink()
                              : Center(
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (showSkipButtons) ...[
                                        _ExpressiveSkipPill(
                                          key: const ValueKey(
                                            'video_rewind_button',
                                          ),
                                          size: skipSize,
                                          iconSize:
                                              widget.isFullscreen ? 20 : 18,
                                          icon: Icons.replay_5_rounded,
                                          tooltip: 'Rewind 5 seconds',
                                          backgroundColor: dockSurface,
                                          foregroundColor: colors.onSurface,
                                          borderColor: dockBorder,
                                          onPressed: () {
                                            _triggerRelativeSeek(
                                              const Duration(seconds: -5),
                                              showBadge: false,
                                            );
                                            _scheduleAutoHide();
                                          },
                                        ),
                                        SizedBox(
                                          width: widget.isFullscreen ? 16 : 12,
                                        ),
                                      ],
                                      // Morphing M3 Expressive play/pause pill:
                                      // circle when paused -> squircle when playing.
                                      Tooltip(
                                        message: widget.isPlaying
                                            ? 'Pause'
                                            : 'Play',
                                        child: SizedBox(
                                          width: playSize,
                                          height: playSize,
                                          child: AnimatedContainer(
                                            key: const ValueKey(
                                              'video_play_pause_surface',
                                            ),
                                            duration: const Duration(
                                              milliseconds: 240,
                                            ),
                                            curve: Curves.easeOutCubic,
                                            decoration: BoxDecoration(
                                            color: widget.isPlaying
                                                ? colors.primaryContainer
                                                      .withValues(alpha: 0.92)
                                                : colors.primary,
                                            borderRadius: BorderRadius.circular(
                                              widget.isPlaying
                                                  ? (playSize * 0.30)
                                                  : (playSize / 2),
                                            ),
                                            boxShadow: [
                                              BoxShadow(
                                                color: Colors.black.withValues(
                                                  alpha: 0.24,
                                                ),
                                                blurRadius: 8,
                                                offset: const Offset(0, 2),
                                              ),
                                            ],
                                          ),
                                          child: Material(
                                            type: MaterialType.transparency,
                                            clipBehavior: Clip.antiAlias,
                                            borderRadius: BorderRadius.circular(
                                              widget.isPlaying
                                                  ? (playSize * 0.30)
                                                  : (playSize / 2),
                                            ),
                                            child: InkWell(
                                              key: const ValueKey(
                                                'video_play_pause_button',
                                              ),
                                              onTap: () {
                                                widget.onTogglePlayPause();
                                                _scheduleAutoHide();
                                              },
                                              child: Center(
                                                child: AnimatedSwitcher(
                                                  duration: const Duration(
                                                    milliseconds: 180,
                                                  ),
                                                  transitionBuilder:
                                                      (child, anim) =>
                                                          ScaleTransition(
                                                            scale: anim,
                                                            child:
                                                                FadeTransition(
                                                                  opacity: anim,
                                                                  child: child,
                                                                ),
                                                          ),
                                                  child: Icon(
                                                    widget.isPlaying
                                                        ? Icons.pause_rounded
                                                        : Icons
                                                              .play_arrow_rounded,
                                                    key: ValueKey(
                                                      widget.isPlaying,
                                                    ),
                                                    size: playSize * 0.56,
                                                    color: widget.isPlaying
                                                        ? colors
                                                              .onPrimaryContainer
                                                        : colors.onPrimary,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      ),
                                      if (showSkipButtons) ...[
                                        SizedBox(
                                          width: widget.isFullscreen ? 16 : 12,
                                        ),
                                        _ExpressiveSkipPill(
                                          key: const ValueKey(
                                            'video_forward_button',
                                          ),
                                          size: skipSize,
                                          iconSize:
                                              widget.isFullscreen ? 20 : 18,
                                          icon: Icons.forward_5_rounded,
                                          tooltip: 'Forward 5 seconds',
                                          backgroundColor: dockSurface,
                                          foregroundColor: colors.onSurface,
                                          borderColor: dockBorder,
                                          onPressed: () {
                                            _triggerRelativeSeek(
                                              const Duration(seconds: 5),
                                              showBadge: false,
                                            );
                                            _scheduleAutoHide();
                                          },
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                        ),
                        if (showBottomDock)
                          Padding(
                            padding: dockOuterPadding,
                            child: MediaQuery.withClampedTextScaling(
                              maxScaleFactor: 1.15,
                              child: Material(
                                key: const ValueKey('video_expressive_dock'),
                                color: dockSurface,
                                elevation: 1,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(
                                    dockHeight / 2,
                                  ),
                                  side: BorderSide(color: dockBorder),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: SizedBox(
                                  height: dockHeight,
                                  child: Padding(
                                    padding: dockInnerPadding,
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: _ExpressiveScrubberRow(
                                            position: widget.position,
                                            duration: widget.duration,
                                            positionListenable:
                                                widget.positionListenable,
                                            durationListenable:
                                                widget.durationListenable,
                                            showDurationLabel:
                                                showDurationLabel,
                                            onSeekTo: widget.onSeekTo,
                                            onScrubbingChanged:
                                                _handleScrubbingChanged,
                                          ),
                                        ),
                                        SizedBox(width: isTinyWidth ? 4 : 8),
                                        // Compact M3 Expressive connected toggles.
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            if (showSecondaryToggles) ...[
                                              _ConnectedExpressiveButton(
                                                key: const ValueKey(
                                                  'video_mute_button',
                                                ),
                                                width: buttonWidth,
                                                height: buttonHeight,
                                                iconSize: 16,
                                                tooltip: widget.isMuted
                                                    ? 'Unmute'
                                                    : 'Mute',
                                                icon: widget.isMuted
                                                    ? Icons.volume_off_rounded
                                                    : Icons.volume_up_rounded,
                                                selected: widget.isMuted,
                                                selectedBackground:
                                                    colors.errorContainer,
                                                selectedForeground:
                                                    colors.onErrorContainer,
                                                borderRadius:
                                                    const BorderRadius.horizontal(
                                                      left: Radius.circular(12),
                                                      right: Radius.circular(4),
                                                    ),
                                                onPressed: () {
                                                  widget.onToggleMute();
                                                  _scheduleAutoHide();
                                                },
                                              ),
                                              const SizedBox(width: 2),
                                              _ConnectedExpressiveButton(
                                                key: const ValueKey(
                                                  'video_loop_button',
                                                ),
                                                width: buttonWidth,
                                                height: buttonHeight,
                                                iconSize: 16,
                                                tooltip: widget.isLooping
                                                    ? 'Loop on'
                                                    : 'Loop off',
                                                icon: Icons.repeat_rounded,
                                                selected: widget.isLooping,
                                                selectedBackground:
                                                    colors.primaryContainer,
                                                selectedForeground:
                                                    colors.onPrimaryContainer,
                                                borderRadius:
                                                    BorderRadius.circular(4),
                                                onPressed: () {
                                                  widget.onToggleLoop();
                                                  _scheduleAutoHide();
                                                },
                                              ),
                                              const SizedBox(width: 2),
                                            ],
                                            _ConnectedExpressiveButton(
                                              key: const ValueKey(
                                                'video_fullscreen_button',
                                              ),
                                              width: buttonWidth,
                                              height: buttonHeight,
                                              iconSize: 17,
                                              tooltip: widget.isFullscreen
                                                  ? 'Exit fullscreen'
                                                  : 'Fullscreen',
                                              icon: widget.isFullscreen
                                                  ? Icons
                                                        .fullscreen_exit_rounded
                                                  : Icons.fullscreen_rounded,
                                              selected: widget.isFullscreen,
                                              selectedBackground:
                                                  colors.secondaryContainer,
                                              selectedForeground:
                                                  colors.onSecondaryContainer,
                                              borderRadius: showSecondaryToggles
                                                  ? const BorderRadius.horizontal(
                                                      left: Radius.circular(4),
                                                      right: Radius.circular(
                                                        12,
                                                      ),
                                                    )
                                                  : BorderRadius.circular(12),
                                              onPressed: widget.isFullscreen
                                                  ? widget.onMinimize
                                                  : widget.onMaximize,
                                            ),
                                          ],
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
                  ),
                ),
              if (_isLongPressSpeedActive)
                IgnorePointer(
                  child: SafeArea(
                    top: widget.isFullscreen,
                    bottom: false,
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: Padding(
                        padding: const EdgeInsets.only(
                          top: 12,
                          left: 12,
                          right: 12,
                        ),
                        child: Material(
                          key: const ValueKey('video_speed_hud_pill'),
                          color: colors.primaryContainer.withValues(
                            alpha: 0.94,
                          ),
                          elevation: 3,
                          shape: StadiumBorder(
                            side: isAmoledDarkTheme(context)
                                ? amoledHairlineBorderSide(context)
                                : BorderSide(
                                    color: colors.outlineVariant.withValues(
                                      alpha: 0.35,
                                    ),
                                  ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _formatSpeedLabel(_appliedLongPressSpeed),
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    color: colors.onPrimaryContainer,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Icon(
                                  Icons.fast_forward_rounded,
                                  color: colors.onPrimaryContainer,
                                  size: 18,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              if (_zoomController.isZoomed)
                SafeArea(
                  top: widget.isFullscreen,
                  right: widget.isFullscreen,
                  left: false,
                  bottom: false,
                  child: Align(
                    alignment: Alignment.topRight,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        0,
                        widget.isFullscreen ? 8 : 8,
                        12,
                        0,
                      ),
                      child: Material(
                        key: const ValueKey('video_zoom_reset_chip'),
                        color: dockSurface,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: BorderSide(color: dockBorder),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: _zoomController.reset,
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
                                      '${_zoomController.scale.toStringAsFixed(1)}×',
                                      style: theme.textTheme.labelSmall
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
          ),
        ),
        );
      },
    );
  }
}

class _ExpressiveScrubberRow extends StatefulWidget {
  const _ExpressiveScrubberRow({
    required this.position,
    required this.duration,
    required this.positionListenable,
    required this.durationListenable,
    required this.showDurationLabel,
    required this.onSeekTo,
    required this.onScrubbingChanged,
  });

  final Duration position;
  final Duration duration;
  final ValueListenable<Duration>? positionListenable;
  final ValueListenable<Duration>? durationListenable;
  final bool showDurationLabel;
  final ValueChanged<Duration> onSeekTo;
  final ValueChanged<bool> onScrubbingChanged;

  @override
  State<_ExpressiveScrubberRow> createState() => _ExpressiveScrubberRowState();
}

class _ExpressiveScrubberRowState extends State<_ExpressiveScrubberRow> {
  double? _scrubbingMs;

  @override
  void dispose() {
    if (_scrubbingMs != null) {
      _scrubbingMs = null;
      widget.onScrubbingChanged(false);
    }
    super.dispose();
  }

  Widget _buildRow(BuildContext context, Duration position, Duration duration) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final totalMs = duration.inMilliseconds;
    final rawPosMs = _scrubbingMs?.round() ?? position.inMilliseconds;
    final clampedPosMs = totalMs > 0 ? rawPosMs.clamp(0, totalMs) : 0;
    final displayPosition = Duration(milliseconds: clampedPosMs);

    final textScale = MediaQuery.textScalerOf(context).scale(11.0) / 11.0;

    return LayoutBuilder(
      builder: (context, rowConstraints) {
        final showPositionLabel = rowConstraints.maxWidth >= 96.0 * textScale;
        final showDuration =
            widget.showDurationLabel &&
            rowConstraints.maxWidth >= 164.0 * textScale;
        final maxLabelWidth = math.max(48.0, rowConstraints.maxWidth * 0.30);
        return Row(
          children: [
            if (showPositionLabel)
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxLabelWidth),
                child: Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: Text(
                    _formatClock(displayPosition),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurface,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            Expanded(
              child: rowConstraints.maxWidth >= 44.0
                  ? SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 4,
                        trackGap: 4,
                        trackShape: const GappedSliderTrackShape(),
                        thumbShape: const HandleThumbShape(),
                        thumbSize: const WidgetStatePropertyAll(Size(3.5, 16)),
                        overlayShape: const RoundSliderOverlayShape(
                          overlayRadius: 11,
                        ),
                        activeTrackColor: colors.primary,
                        inactiveTrackColor: colors.surfaceContainerHighest,
                        disabledActiveTrackColor: colors.primary.withValues(
                          alpha: 0.38,
                        ),
                        disabledInactiveTrackColor: colors
                            .surfaceContainerHighest
                            .withValues(alpha: 0.38),
                        thumbColor: colors.primary,
                        disabledThumbColor: colors.primary.withValues(
                          alpha: 0.38,
                        ),
                      ),
                      child: Slider(
                        key: const ValueKey('video_expressive_slider'),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        value: clampedPosMs.toDouble(),
                        min: 0,
                        max: totalMs > 0 ? totalMs.toDouble() : 1.0,
                        onChangeStart: totalMs > 0
                            ? (value) {
                                widget.onScrubbingChanged(true);
                                setState(() => _scrubbingMs = value);
                              }
                            : null,
                        onChanged: totalMs > 0
                            ? (value) {
                                setState(() => _scrubbingMs = value);
                                widget.onSeekTo(
                                  Duration(milliseconds: value.round()),
                                );
                              }
                            : null,
                        onChangeEnd: totalMs > 0
                            ? (value) {
                                setState(() => _scrubbingMs = null);
                                widget.onSeekTo(
                                  Duration(milliseconds: value.round()),
                                );
                                widget.onScrubbingChanged(false);
                              }
                            : null,
                      ),
                    )
                  : Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          key: const ValueKey('video_expressive_slider'),
                          minHeight: 4,
                          value: totalMs > 0 ? clampedPosMs / totalMs : 0.0,
                          backgroundColor: colors.surfaceContainerHighest,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            colors.primary,
                          ),
                        ),
                      ),
                    ),
            ),
            if (showDuration)
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxLabelWidth),
                child: Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Text(
                    _formatClock(duration),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      fontWeight: FontWeight.w500,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final posListenable = widget.positionListenable;
    final durListenable = widget.durationListenable;
    if (posListenable == null && durListenable == null) {
      return _buildRow(context, widget.position, widget.duration);
    }
    return ListenableBuilder(
      listenable: Listenable.merge([?posListenable, ?durListenable]),
      builder: (context, _) => _buildRow(
        context,
        posListenable?.value ?? widget.position,
        durListenable?.value ?? widget.duration,
      ),
    );
  }

  String _formatClock(Duration d) {
    final total = d.inSeconds.clamp(0, 359999);
    final minutes = total ~/ 60;
    final seconds = (total % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }
}

class _ExpressiveSkipPill extends StatelessWidget {
  const _ExpressiveSkipPill({
    super.key,
    required this.size,
    required this.iconSize,
    required this.icon,
    required this.tooltip,
    required this.backgroundColor,
    required this.foregroundColor,
    required this.borderColor,
    required this.onPressed,
  });

  final double size;
  final double iconSize;
  final IconData icon;
  final String tooltip;
  final Color backgroundColor;
  final Color foregroundColor;
  final Color borderColor;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: backgroundColor,
        shape: CircleBorder(side: BorderSide(color: borderColor)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(icon, size: iconSize, color: foregroundColor),
          ),
        ),
      ),
    );
  }
}

class _ConnectedExpressiveButton extends StatelessWidget {
  const _ConnectedExpressiveButton({
    super.key,
    required this.width,
    required this.height,
    required this.iconSize,
    required this.tooltip,
    required this.icon,
    required this.selected,
    required this.selectedBackground,
    required this.selectedForeground,
    required this.borderRadius,
    required this.onPressed,
  });

  final double width;
  final double height;
  final double iconSize;
  final String tooltip;
  final IconData icon;
  final bool selected;
  final Color selectedBackground;
  final Color selectedForeground;
  final BorderRadius borderRadius;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final effectiveRadius = selected ? BorderRadius.circular(12) : borderRadius;
    return Tooltip(
      message: tooltip,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: selected ? selectedBackground : colors.surfaceContainerHighest,
          borderRadius: effectiveRadius,
        ),
        child: Material(
          type: MaterialType.transparency,
          borderRadius: effectiveRadius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: SizedBox(
              width: width,
              height: height,
              child: Icon(
                icon,
                size: iconSize,
                color: selected ? selectedForeground : colors.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Cross-platform inline `.webm`/`.mp4` video player using Android's native
/// Media3/ExoPlayer (`video_player`) on Android and `media_kit` on iOS and
/// desktop platforms, all sharing [ExpressiveVideoControlsOverlay].
class PostVideoPlayer extends StatelessWidget {
  const PostVideoPlayer({
    super.key,
    required this.config,
    this.keyboardController,
    @visibleForTesting this.nativeControllerFactory,
    @visibleForTesting this.nativeSurfaceBuilder,
    @visibleForTesting this.mediaKitPlayerFactory,
    @visibleForTesting this.mediaKitSurfaceBuilder,
  });

  final PostVideoPlayerConfig config;

  /// Optional keyboard controller override; falls back to
  /// [PostVideoPlayerConfig.keyboardController] and [PostVideoKeyboardScope].
  final PostVideoKeyboardController? keyboardController;

  /// Optional test seam for injecting a fake [VideoPlayerController].
  @visibleForTesting
  final VideoPlayerController Function(Uri uri, Map<String, String> headers)?
  nativeControllerFactory;

  /// Optional test seam for replacing the platform [VideoPlayer] surface widget.
  @visibleForTesting
  final Widget Function(VideoPlayerController controller)? nativeSurfaceBuilder;

  /// Optional test seam for injecting a fake `media_kit` [Player].
  @visibleForTesting
  final Player Function()? mediaKitPlayerFactory;

  /// Optional test seam for replacing the platform `media_kit` [Video] widget.
  @visibleForTesting
  final Widget Function(Player player)? mediaKitSurfaceBuilder;

  @override
  Widget build(BuildContext context) {
    final engine = videoPlayerEngineForPlatform(
      platform: defaultTargetPlatform,
      isWeb: kIsWeb,
    );
    final effectiveKeyboardController =
        keyboardController ?? config.keyboardController;
    return switch (engine) {
      VideoPlayerEngine.nativeAndroid => _AndroidNativePostVideoPlayer(
        config: config,
        keyboardController: effectiveKeyboardController,
        controllerFactory: nativeControllerFactory,
        surfaceBuilder: nativeSurfaceBuilder,
      ),
      VideoPlayerEngine.mediaKit => _MediaKitPostVideoPlayer(
        config: config,
        keyboardController: effectiveKeyboardController,
        playerFactory: mediaKitPlayerFactory,
        surfaceBuilder: mediaKitSurfaceBuilder,
      ),
    };
  }
}

class _VideoErrorView extends StatelessWidget {
  const _VideoErrorView({
    required this.message,
    this.onOpenExternal,
  });

  final String message;
  final VoidCallback? onOpenExternal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ColoredBox(
      color: colors.surfaceContainerLowest,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Card(
            elevation: 0,
            color: colors.surfaceContainerHigh,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
              side: amoledHairlineBorderSide(context),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: colors.errorContainer,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Icon(
                      Icons.videocam_off_outlined,
                      color: colors.onErrorContainer,
                      size: 26,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  if (onOpenExternal != null) ...[
                    const SizedBox(height: 12),
                    FilledButton.tonalIcon(
                      onPressed: onOpenExternal,
                      icon: const Icon(Icons.open_in_new_rounded, size: 18),
                      label: const Text('Open in browser'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _VideoPosterPlaceholder extends StatelessWidget {
  const _VideoPosterPlaceholder({required this.posterUrl});

  final String? posterUrl;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (posterUrl != null)
            CachedPostImage(
              url: posterUrl!,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          Center(
            child: Container(
              width: 60,
              height: 60,
              decoration: BoxDecoration(
                color: colors.primaryContainer.withValues(alpha: 0.90),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Icon(
                Icons.play_arrow_rounded,
                color: colors.onPrimaryContainer,
                size: 34,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AndroidNativePostVideoPlayer extends StatefulWidget {
  const _AndroidNativePostVideoPlayer({
    required this.config,
    this.keyboardController,
    this.controllerFactory,
    this.surfaceBuilder,
  });

  final PostVideoPlayerConfig config;
  final PostVideoKeyboardController? keyboardController;
  final VideoPlayerController Function(Uri uri, Map<String, String> headers)?
  controllerFactory;
  final Widget Function(VideoPlayerController controller)? surfaceBuilder;

  @override
  State<_AndroidNativePostVideoPlayer> createState() =>
      _AndroidNativePostVideoPlayerState();
}

class _AndroidNativePostVideoPlayerState
    extends State<_AndroidNativePostVideoPlayer> {
  VideoPlayerController? _controller;
  PostVideoKeyboardController? _boundKeyboardController;
  int _initEpoch = 0;
  bool _positionReady = false;

  bool _isPlaying = false;
  bool _isBuffering = true;
  bool _isInitialized = false;
  bool _isMuted = VideoPlaybackPreferences.isMuted;
  bool _isLooping = true;
  double _playbackSpeed = 1.0;
  final ValueNotifier<Duration> _positionNotifier = ValueNotifier<Duration>(
    Duration.zero,
  );
  final ValueNotifier<Duration> _durationNotifier = ValueNotifier<Duration>(
    Duration.zero,
  );
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _isMuted = VideoPlaybackPreferences.isMuted;
    VideoPlaybackPreferences.mutedNotifier.addListener(_onGlobalMuteChanged);
    if (widget.config.isActive) {
      _initPlayer();
    }
  }

  void _onGlobalMuteChanged() {
    final nextMuted = VideoPlaybackPreferences.isMuted;
    if (!mounted || _isMuted == nextMuted) return;
    setState(() => _isMuted = nextMuted);
    final controller = _controller;
    if (controller != null && controller.value.isInitialized) {
      unawaited(controller.setVolume(nextMuted ? 0.0 : 1.0));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncKeyboardControllerBinding();
  }

  void _syncKeyboardControllerBinding() {
    final target =
        widget.keyboardController ??
        widget.config.keyboardController ??
        PostVideoKeyboardScope.maybeOf(context);
    if (!widget.config.isActive || target == null) {
      _boundKeyboardController?.detach(this);
      _boundKeyboardController = null;
      return;
    }
    if (_boundKeyboardController != null &&
        !identical(_boundKeyboardController, target)) {
      _boundKeyboardController!.detach(this);
    }
    _boundKeyboardController = target;
    target.attach(
      owner: this,
      onTogglePlayPause: _togglePlayPauseAsync,
      onToggleMute: _toggleMute,
      onSeekRelative: _seekRelativeAsync,
      onOpenFullscreen: () => unawaited(_openFullscreen()),
    );
  }

  @override
  void didUpdateWidget(covariant _AndroidNativePostVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.config.isActive != widget.config.isActive) {
      if (widget.config.isActive) {
        _initPlayer();
      } else {
        _disposePlayer(oldWidget.config.resumePosition);
      }
    } else if (oldWidget.config.url != widget.config.url &&
        widget.config.isActive) {
      _disposePlayer(oldWidget.config.resumePosition);
      _initPlayer();
    }
    _syncKeyboardControllerBinding();
  }

  Future<void> _initPlayer() async {
    if (_controller != null) return;
    final epoch = ++_initEpoch;
    _positionReady = false;
    final uri = Uri.tryParse(widget.config.url);
    if (uri == null) {
      if (mounted) {
        setState(() {
          _errorMessage = 'Invalid video URL.';
          _isBuffering = false;
        });
      }
      return;
    }

    const headers = {'User-Agent': E621ApiClient.userAgent};
    final controller =
        widget.controllerFactory?.call(uri, headers) ??
        VideoPlayerController.networkUrl(uri, httpHeaders: headers);
    _controller = controller;
    _errorMessage = null;
    _isBuffering = true;
    _isInitialized = false;
    _isMuted = VideoPlaybackPreferences.isMuted;
    _positionNotifier.value = Duration.zero;
    _durationNotifier.value = Duration.zero;
    controller.addListener(_onControllerChanged);
    if (mounted) setState(() {});

    try {
      await controller.initialize();
      if (!mounted ||
          epoch != _initEpoch ||
          !widget.config.isActive ||
          !identical(_controller, controller)) {
        // Only dispose if `_disposePlayer()` has not already taken ownership
        // and disposed this controller.
        if (identical(_controller, controller)) {
          _controller = null;
          controller.removeListener(_onControllerChanged);
          await controller.dispose();
        }
        return;
      }

      await controller.setLooping(_isLooping);
      if (!mounted ||
          epoch != _initEpoch ||
          !identical(_controller, controller)) {
        return;
      }
      _isMuted = VideoPlaybackPreferences.isMuted;
      await controller.setVolume(_isMuted ? 0.0 : 1.0);
      if (!mounted ||
          epoch != _initEpoch ||
          !identical(_controller, controller)) {
        return;
      }
      final saved = widget.config.resumePosition?.forDuration(
        controller.value.duration,
      );
      if (saved != null) {
        await controller.seekTo(saved);
        if (!mounted ||
            epoch != _initEpoch ||
            !identical(_controller, controller)) {
          return;
        }
      }
      _positionReady = true;
      await controller.play();
      if (!mounted ||
          epoch != _initEpoch ||
          !identical(_controller, controller)) {
        return;
      }
      _onControllerChanged();
    } catch (error) {
      if (identical(_controller, controller)) {
        _controller = null;
        controller.removeListener(_onControllerChanged);
        unawaited(controller.dispose());
        if (mounted && epoch == _initEpoch) {
          setState(() {
            _errorMessage = 'Could not start video player: $error';
            _isBuffering = false;
            _isInitialized = false;
          });
        }
      }
    }
  }

  void _onControllerChanged() {
    final controller = _controller;
    if (!mounted || controller == null) return;
    final value = controller.value;
    if (value.hasError) {
      setState(() {
        _errorMessage = value.errorDescription ?? 'Video playback error.';
        _isBuffering = false;
        _isPlaying = false;
      });
      return;
    }
    if (_positionNotifier.value != value.position) {
      _positionNotifier.value = value.position;
    }
    if (_durationNotifier.value != value.duration) {
      _durationNotifier.value = value.duration;
    }
    final nextPlaying = value.isPlaying;
    final nextBuffering = !value.isInitialized || value.isBuffering;
    final nextInitialized = value.isInitialized;
    if (nextPlaying != _isPlaying ||
        nextBuffering != _isBuffering ||
        nextInitialized != _isInitialized) {
      setState(() {
        _isPlaying = nextPlaying;
        _isBuffering = nextBuffering;
        _isInitialized = nextInitialized;
      });
    }
  }

  void _disposePlayer(PostVideoResumePosition? resumePosition) {
    _initEpoch++;
    final controller = _controller;
    if (_positionReady && controller != null) {
      final value = controller.value;
      resumePosition?.remember(
        value.position,
        value.duration,
        completed: value.isCompleted,
      );
    }
    _positionReady = false;
    _controller = null;
    _isPlaying = false;
    _isBuffering = false;
    _isInitialized = false;
    _playbackSpeed = 1.0;
    if (controller != null) {
      controller.removeListener(_onControllerChanged);
      controller.pause();
      controller.dispose();
    }
  }

  @override
  void dispose() {
    _boundKeyboardController?.detach(this);
    _boundKeyboardController = null;
    VideoPlaybackPreferences.mutedNotifier.removeListener(_onGlobalMuteChanged);
    _disposePlayer(widget.config.resumePosition);
    _positionNotifier.dispose();
    _durationNotifier.dispose();
    super.dispose();
  }

  Future<void> _togglePlayPauseAsync() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    if (controller.value.isPlaying) {
      await controller.pause();
    } else {
      await controller.play();
    }
  }

  void _togglePlayPause() => unawaited(_togglePlayPauseAsync());

  Future<void> _seekToAsync(Duration target) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    await controller.seekTo(_clampDuration(target));
  }

  void _seekTo(Duration target) => unawaited(_seekToAsync(target));

  Future<void> _seekRelativeAsync(Duration delta) =>
      _seekToAsync(_positionNotifier.value + delta);

  void _seekRelative(Duration delta) =>
      _seekTo(_positionNotifier.value + delta);

  Duration _clampDuration(Duration target) {
    if (target < Duration.zero) return Duration.zero;
    final duration = _durationNotifier.value;
    if (duration > Duration.zero && target > duration) return duration;
    return target;
  }

  Future<void> _toggleMute() async {
    final nextMuted = !_isMuted;
    setState(() => _isMuted = nextMuted);
    VideoPlaybackPreferences.setMuted(nextMuted);
    await _controller?.setVolume(nextMuted ? 0.0 : 1.0);
  }

  Future<void> _toggleLoop() async {
    final nextLoop = !_isLooping;
    setState(() => _isLooping = nextLoop);
    await _controller?.setLooping(nextLoop);
  }

  void _setPlaybackSpeed(double speed) {
    _playbackSpeed = speed;
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    unawaited(controller.setPlaybackSpeed(speed));
  }

  Future<void> _openFullscreen() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized || !mounted) {
      return;
    }
    if (_playbackSpeed != 1.0) {
      _setPlaybackSpeed(1.0);
    }

    await Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 180),
        reverseTransitionDuration: const Duration(milliseconds: 100),
        pageBuilder: (context, _, _) => _FullscreenNativeVideoScreen(
          controller: controller,
          surfaceBuilder: widget.surfaceBuilder,
          initialMuted: _isMuted,
          initialLooping: _isLooping,
          autoRotateWidescreenVideos: widget.config.autoRotateWidescreenVideos,
          videoLongPressSpeed: widget.config.videoLongPressSpeed,
          fallbackAspectRatio: widget.config.aspectRatio,
          onStateSynced: (muted, looping) {
            if (mounted) {
              setState(() {
                _isMuted = muted;
                _isLooping = looping;
              });
            }
          },
        ),
        transitionsBuilder: (context, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_errorMessage != null) {
      return _VideoErrorView(
        message: _errorMessage!,
        onOpenExternal: widget.config.onOpenExternal,
      );
    }

    final controller = _controller;
    if (!widget.config.isActive || controller == null) {
      return _VideoPosterPlaceholder(posterUrl: widget.config.posterUrl);
    }

    final value = controller.value;
    final videoSurface = value.isInitialized
        ? ColoredBox(
            color: Colors.black,
            child: Center(
              child: AspectRatio(
                aspectRatio: value.aspectRatio > 0 ? value.aspectRatio : 16 / 9,
                child:
                    widget.surfaceBuilder?.call(controller) ??
                    VideoPlayer(controller),
              ),
            ),
          )
        : ColoredBox(
            color: Colors.black,
            child: widget.config.posterUrl != null
                ? CachedPostImage(
                    url: widget.config.posterUrl!,
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  )
                : const SizedBox.expand(),
          );

    return ExpressiveVideoControlsOverlay(
      isPlaying: _isPlaying,
      isBuffering: _isBuffering,
      isMuted: _isMuted,
      isLooping: _isLooping,
      isFullscreen: false,
      positionListenable: _positionNotifier,
      durationListenable: _durationNotifier,
      canStartDismiss: widget.config.canStartDismiss,
      onTogglePlayPause: _togglePlayPause,
      onSeekTo: _seekTo,
      onSeekRelative: _seekRelative,
      onToggleMute: _toggleMute,
      onToggleLoop: _toggleLoop,
      longPressSpeed: widget.config.videoLongPressSpeed,
      onPlaybackSpeedChanged: _setPlaybackSpeed,
      onMaximize: _openFullscreen,
      onDismiss: widget.config.onMinimizeDismiss,
      onZoomChanged: widget.config.onZoomChanged,
      child: videoSurface,
    );
  }
}

/// Manages immersive fullscreen system chrome and optional automatic landscape
/// rotation for widescreen media on handheld phones, seamlessly restoring
/// portrait orientation BEFORE popping so the underlying post view never
/// flashes sideways.
class FullscreenVideoOrientationScope extends StatefulWidget {
  const FullscreenVideoOrientationScope({
    super.key,
    required this.aspectRatio,
    required this.autoRotateWidescreenVideos,
    required this.child,
    this.setPreferredOrientations,
    this.setEnabledSystemUIMode,
    this.portraitWaitTimeout = const Duration(milliseconds: 280),
  });

  final double aspectRatio;
  final bool autoRotateWidescreenVideos;
  final Widget child;
  final Future<void> Function(List<DeviceOrientation> orientations)?
  setPreferredOrientations;
  final Future<void> Function(SystemUiMode mode)? setEnabledSystemUIMode;
  final Duration portraitWaitTimeout;

  /// Restores orientation & system bars before popping the fullscreen route.
  static Future<void> restoreAndPop(BuildContext context) async {
    final state = context
        .findAncestorStateOfType<_FullscreenVideoOrientationScopeState>();
    if (state != null) {
      await state.restoreAndPop();
    } else if (context.mounted) {
      await Navigator.of(context).maybePop();
    }
  }

  @override
  State<FullscreenVideoOrientationScope> createState() =>
      _FullscreenVideoOrientationScopeState();
}

class _FullscreenVideoOrientationScopeState
    extends State<FullscreenVideoOrientationScope>
    with WidgetsBindingObserver {
  bool _applied = false;
  bool _forcedLandscape = false;
  bool _enteredImmersive = false;
  bool _exiting = false;
  Completer<void>? _portraitCompleter;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_applied) return;
    _applied = true;

    final isMobile =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS);
    if (isMobile) {
      _enteredImmersive = true;
      final uiModeSetter =
          widget.setEnabledSystemUIMode ?? SystemChrome.setEnabledSystemUIMode;
      unawaited(uiModeSetter(SystemUiMode.immersiveSticky));
    }

    final view = View.maybeOf(context);
    if (view != null && view.devicePixelRatio > 0) {
      final shortestSide =
          (view.physicalSize / view.devicePixelRatio).shortestSide;
      if (shouldAutoRotateWidescreenVideo(
        enabled: widget.autoRotateWidescreenVideos,
        aspectRatio: widget.aspectRatio,
        shortestSide: shortestSide,
        platform: defaultTargetPlatform,
        isWeb: kIsWeb,
      )) {
        _forcedLandscape = true;
        final orientSetter =
            widget.setPreferredOrientations ??
            SystemChrome.setPreferredOrientations;
        unawaited(
          orientSetter(const [
            DeviceOrientation.landscapeLeft,
            DeviceOrientation.landscapeRight,
          ]),
        );
      }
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

  void _restoreSystemState() {
    if (_enteredImmersive) {
      _enteredImmersive = false;
      final uiModeSetter =
          widget.setEnabledSystemUIMode ?? SystemChrome.setEnabledSystemUIMode;
      unawaited(uiModeSetter(SystemUiMode.edgeToEdge));
    }
    if (_forcedLandscape) {
      _forcedLandscape = false;
      final orientSetter =
          widget.setPreferredOrientations ??
          SystemChrome.setPreferredOrientations;
      unawaited(orientSetter(const []));
    }
  }

  Future<void> restoreAndPop() async {
    if (_exiting || !mounted) return;
    _exiting = true;
    final wasLandscape = _forcedLandscape;
    _restoreSystemState();
    if (!mounted) return;

    if (wasLandscape) {
      final view = View.maybeOf(context);
      final currentlyLandscape =
          view != null && view.physicalSize.width > view.physicalSize.height;
      if (currentlyLandscape) {
        final completer = Completer<void>();
        _portraitCompleter = completer;
        var didRotate = false;
        try {
          await completer.future.timeout(widget.portraitWaitTimeout);
          didRotate = true;
        } on TimeoutException {
          // Proceed immediately if device stays physically rotated or in headless tests.
        } finally {
          _portraitCompleter = null;
        }
        if (!mounted) return;
        if (didRotate) {
          await WidgetsBinding.instance.endOfFrame;
          if (!mounted) return;
        }
      }
    }

    Navigator.of(context).pop();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final completer = _portraitCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
    _portraitCompleter = null;
    if (_enteredImmersive) {
      _enteredImmersive = false;
      final uiModeSetter =
          widget.setEnabledSystemUIMode ?? SystemChrome.setEnabledSystemUIMode;
      unawaited(uiModeSetter(SystemUiMode.edgeToEdge));
    }
    if (_forcedLandscape) {
      _forcedLandscape = false;
      final orientSetter =
          widget.setPreferredOrientations ??
          SystemChrome.setPreferredOrientations;
      unawaited(orientSetter(const []));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          unawaited(restoreAndPop());
        }
      },
      child: widget.child,
    );
  }
}

bool _handleFullscreenVideoKeyEvent({
  required BuildContext context,
  required KeyEvent event,
  required VoidCallback onTogglePlayPause,
  required VoidCallback onToggleMute,
  required ValueChanged<Duration> onSeekRelative,
  required VoidCallback onExitFullscreen,
}) {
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
    onExitFullscreen();
    return true;
  }

  if (isKeyDown &&
      key == LogicalKeyboardKey.f1 &&
      !hasModifier &&
      !keyboard.isShiftPressed) {
    unawaited(showKeyboardShortcutsGuideSheet(context: context));
    return true;
  }

  if (isKeyDown &&
      key == LogicalKeyboardKey.slash &&
      isPrimaryModifierPressed(Theme.of(context).platform) &&
      !keyboard.isAltPressed &&
      !keyboard.isShiftPressed) {
    unawaited(showKeyboardShortcutsGuideSheet(context: context));
    return true;
  }

  if (isEditableTextFocused() || hasModifier) return false;

  if (isKeyDown &&
      (key == LogicalKeyboardKey.question ||
          (key == LogicalKeyboardKey.slash && keyboard.isShiftPressed) ||
          event.character == '?')) {
    unawaited(showKeyboardShortcutsGuideSheet(context: context));
    return true;
  }

  if (keyboard.isShiftPressed) return false;

  if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.keyJ) {
    onSeekRelative(const Duration(seconds: -5));
    return true;
  }
  if (key == LogicalKeyboardKey.arrowRight || key == LogicalKeyboardKey.keyL) {
    onSeekRelative(const Duration(seconds: 5));
    return true;
  }

  if (!isKeyDown) return false;

  if (key == LogicalKeyboardKey.space || key == LogicalKeyboardKey.keyK) {
    onTogglePlayPause();
    return true;
  }
  if (key == LogicalKeyboardKey.keyM) {
    onToggleMute();
    return true;
  }
  if (key == LogicalKeyboardKey.enter ||
      key == LogicalKeyboardKey.numpadEnter ||
      key == LogicalKeyboardKey.keyV) {
    onExitFullscreen();
    return true;
  }

  return false;
}

class _FullscreenNativeVideoScreen extends StatefulWidget {
  const _FullscreenNativeVideoScreen({
    required this.controller,
    this.surfaceBuilder,
    required this.initialMuted,
    required this.initialLooping,
    required this.autoRotateWidescreenVideos,
    required this.videoLongPressSpeed,
    required this.fallbackAspectRatio,
    required this.onStateSynced,
  });

  final VideoPlayerController controller;
  final Widget Function(VideoPlayerController controller)? surfaceBuilder;
  final bool initialMuted;
  final bool initialLooping;
  final bool autoRotateWidescreenVideos;
  final double videoLongPressSpeed;
  final double? fallbackAspectRatio;
  final void Function(bool muted, bool looping) onStateSynced;

  @override
  State<_FullscreenNativeVideoScreen> createState() =>
      _FullscreenNativeVideoScreenState();
}

const SystemUiOverlayStyle _kFullscreenVideoOverlayStyle = SystemUiOverlayStyle(
  statusBarColor: Colors.transparent,
  statusBarIconBrightness: Brightness.light,
  statusBarBrightness: Brightness.dark,
  systemNavigationBarColor: Colors.transparent,
  systemNavigationBarIconBrightness: Brightness.light,
  systemNavigationBarDividerColor: Colors.transparent,
  systemNavigationBarContrastEnforced: false,
);

class _FullscreenNativeVideoScreenState
    extends State<_FullscreenNativeVideoScreen> {
  late bool _isPlaying;
  late bool _isBuffering;
  late bool _isMuted;
  late bool _isLooping;
  double _playbackSpeed = 1.0;
  late final ValueNotifier<Duration> _positionNotifier;
  late final ValueNotifier<Duration> _durationNotifier;

  @override
  void initState() {
    super.initState();
    _isMuted = widget.initialMuted;
    _isLooping = widget.initialLooping;
    final value = widget.controller.value;
    _isPlaying = value.isPlaying;
    _isBuffering = !value.isInitialized || value.isBuffering;
    _positionNotifier = ValueNotifier<Duration>(value.position);
    _durationNotifier = ValueNotifier<Duration>(value.duration);
    widget.controller.addListener(_onChanged);
    VideoPlaybackPreferences.mutedNotifier.addListener(_onGlobalMuteChanged);
  }

  void _onGlobalMuteChanged() {
    final nextMuted = VideoPlaybackPreferences.isMuted;
    if (!mounted || _isMuted == nextMuted) return;
    setState(() => _isMuted = nextMuted);
    unawaited(widget.controller.setVolume(nextMuted ? 0.0 : 1.0));
    widget.onStateSynced(_isMuted, _isLooping);
  }

  void _onChanged() {
    if (!mounted) return;
    final value = widget.controller.value;
    if (_positionNotifier.value != value.position) {
      _positionNotifier.value = value.position;
    }
    if (_durationNotifier.value != value.duration) {
      _durationNotifier.value = value.duration;
    }
    final nextPlaying = value.isPlaying;
    final nextBuffering = !value.isInitialized || value.isBuffering;
    if (nextPlaying != _isPlaying || nextBuffering != _isBuffering) {
      setState(() {
        _isPlaying = nextPlaying;
        _isBuffering = nextBuffering;
      });
    }
  }

  @override
  void dispose() {
    if (_playbackSpeed != 1.0 && widget.controller.value.isInitialized) {
      _playbackSpeed = 1.0;
      unawaited(widget.controller.setPlaybackSpeed(1.0));
    }
    VideoPlaybackPreferences.mutedNotifier.removeListener(_onGlobalMuteChanged);
    widget.controller.removeListener(_onChanged);
    _positionNotifier.dispose();
    _durationNotifier.dispose();
    super.dispose();
  }

  void _setPlaybackSpeed(double speed) {
    _playbackSpeed = speed;
    if (!widget.controller.value.isInitialized) return;
    unawaited(widget.controller.setPlaybackSpeed(speed));
  }

  void _togglePlayPause() {
    if (widget.controller.value.isPlaying) {
      unawaited(widget.controller.pause());
    } else {
      unawaited(widget.controller.play());
    }
  }

  void _seekTo(Duration target) {
    var clamped = target;
    if (clamped < Duration.zero) clamped = Duration.zero;
    final duration = _durationNotifier.value;
    if (duration > Duration.zero && clamped > duration) clamped = duration;
    unawaited(widget.controller.seekTo(clamped));
  }

  Future<void> _toggleMute() async {
    final next = !_isMuted;
    setState(() => _isMuted = next);
    VideoPlaybackPreferences.setMuted(next);
    await widget.controller.setVolume(next ? 0.0 : 1.0);
    widget.onStateSynced(_isMuted, _isLooping);
  }

  Future<void> _toggleLoop() async {
    final next = !_isLooping;
    setState(() => _isLooping = next);
    await widget.controller.setLooping(next);
    widget.onStateSynced(_isMuted, _isLooping);
  }

  @override
  Widget build(BuildContext context) {
    final value = widget.controller.value;
    final ratio = value.aspectRatio > 0
        ? value.aspectRatio
        : (widget.fallbackAspectRatio ?? 16 / 9);
    return FullscreenVideoOrientationScope(
      aspectRatio: ratio,
      autoRotateWidescreenVideos: widget.autoRotateWidescreenVideos,
      child: Builder(
        builder: (scopeContext) => AppRouteShortcutListener(
          onKeyEvent: (event) => _handleFullscreenVideoKeyEvent(
            context: scopeContext,
            event: event,
            onTogglePlayPause: _togglePlayPause,
            onToggleMute: () => unawaited(_toggleMute()),
            onSeekRelative: (delta) => _seekTo(_positionNotifier.value + delta),
            onExitFullscreen: () => unawaited(
              FullscreenVideoOrientationScope.restoreAndPop(scopeContext),
            ),
          ),
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: _kFullscreenVideoOverlayStyle,
            child: Scaffold(
              backgroundColor: Colors.black,
              body: ExpressiveVideoControlsOverlay(
                isPlaying: _isPlaying,
                isBuffering: _isBuffering,
                isMuted: _isMuted,
                isLooping: _isLooping,
                isFullscreen: true,
                positionListenable: _positionNotifier,
                durationListenable: _durationNotifier,
                onTogglePlayPause: _togglePlayPause,
                onSeekTo: _seekTo,
                onSeekRelative: (delta) =>
                    _seekTo(_positionNotifier.value + delta),
                onToggleMute: _toggleMute,
                onToggleLoop: _toggleLoop,
                longPressSpeed: widget.videoLongPressSpeed,
                onPlaybackSpeedChanged: _setPlaybackSpeed,
                onMinimize: () =>
                    FullscreenVideoOrientationScope.restoreAndPop(scopeContext),
                child: Center(
                  child: AspectRatio(
                    aspectRatio: ratio,
                    child:
                        widget.surfaceBuilder?.call(widget.controller) ??
                        VideoPlayer(widget.controller),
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

class _MediaKitPostVideoPlayer extends StatefulWidget {
  const _MediaKitPostVideoPlayer({
    required this.config,
    this.keyboardController,
    this.playerFactory,
    this.surfaceBuilder,
  });

  final PostVideoPlayerConfig config;
  final PostVideoKeyboardController? keyboardController;
  final Player Function()? playerFactory;
  final Widget Function(Player player)? surfaceBuilder;

  @override
  State<_MediaKitPostVideoPlayer> createState() =>
      _MediaKitPostVideoPlayerState();
}

class _MediaKitPostVideoPlayerState extends State<_MediaKitPostVideoPlayer> {
  Player? _player;
  VideoController? _videoController;
  PostVideoKeyboardController? _boundKeyboardController;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  int _initEpoch = 0;
  bool _positionReady = false;
  Completer<Duration?>? _awaitingResumeDuration;

  bool _isPlaying = false;
  bool _isBuffering = true;
  bool _isMuted = VideoPlaybackPreferences.isMuted;
  bool _isLooping = true;
  double _playbackSpeed = 1.0;
  final ValueNotifier<Duration> _positionNotifier = ValueNotifier<Duration>(
    Duration.zero,
  );
  final ValueNotifier<Duration> _durationNotifier = ValueNotifier<Duration>(
    Duration.zero,
  );
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _isMuted = VideoPlaybackPreferences.isMuted;
    VideoPlaybackPreferences.mutedNotifier.addListener(_onGlobalMuteChanged);
    if (widget.config.isActive) {
      _initPlayer();
    }
  }

  void _onGlobalMuteChanged() {
    final nextMuted = VideoPlaybackPreferences.isMuted;
    if (!mounted || _isMuted == nextMuted) return;
    setState(() => _isMuted = nextMuted);
    final player = _player;
    if (player != null) {
      unawaited(player.setVolume(nextMuted ? 0 : 100));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncKeyboardControllerBinding();
  }

  void _syncKeyboardControllerBinding() {
    final target =
        widget.keyboardController ??
        widget.config.keyboardController ??
        PostVideoKeyboardScope.maybeOf(context);
    if (!widget.config.isActive || target == null) {
      _boundKeyboardController?.detach(this);
      _boundKeyboardController = null;
      return;
    }
    if (_boundKeyboardController != null &&
        !identical(_boundKeyboardController, target)) {
      _boundKeyboardController!.detach(this);
    }
    _boundKeyboardController = target;
    target.attach(
      owner: this,
      onTogglePlayPause: _togglePlayPauseAsync,
      onToggleMute: _toggleMute,
      onSeekRelative: _seekRelativeAsync,
      onOpenFullscreen: () => unawaited(_openFullscreen()),
    );
  }

  @override
  void didUpdateWidget(covariant _MediaKitPostVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.config.isActive != widget.config.isActive) {
      if (widget.config.isActive) {
        _initPlayer();
      } else {
        _disposePlayer(oldWidget.config.resumePosition);
      }
    } else if (oldWidget.config.url != widget.config.url &&
        widget.config.isActive) {
      _disposePlayer(oldWidget.config.resumePosition);
      _initPlayer();
    }
    _syncKeyboardControllerBinding();
  }

  Future<void> _initPlayer() async {
    if (_player != null) return;
    final epoch = ++_initEpoch;
    _positionReady = false;
    Player? createdPlayer;
    try {
      if (!mounted || epoch != _initEpoch || !widget.config.isActive) return;

      final player = widget.playerFactory?.call() ?? Player();
      createdPlayer = player;
      final controller = widget.surfaceBuilder == null
          ? VideoController(player)
          : null;
      _player = player;
      _videoController = controller;
      _errorMessage = null;
      _isBuffering = true;
      _isMuted = VideoPlaybackPreferences.isMuted;
      _positionNotifier.value = Duration.zero;
      _durationNotifier.value = Duration.zero;
      if (mounted) setState(() {});

      _subscriptions.addAll([
        player.stream.playing.listen((playing) {
          if (mounted && _isPlaying != playing) {
            setState(() => _isPlaying = playing);
          }
        }),
        player.stream.buffering.listen((buffering) {
          if (mounted && _isBuffering != buffering) {
            setState(() => _isBuffering = buffering);
          }
        }),
        player.stream.position.listen((position) {
          if (mounted && _positionNotifier.value != position) {
            _positionNotifier.value = position;
          }
        }),
        player.stream.duration.listen((duration) {
          if (!identical(_player, player)) return;
          if (duration > Duration.zero) _completeResumeWait(duration);
          if (mounted && _durationNotifier.value != duration) {
            _durationNotifier.value = duration;
          }
        }),
        player.stream.error.listen((error) {
          if (mounted && identical(_player, player) && error.isNotEmpty) {
            _completeResumeWait(null);
            setState(() => _errorMessage = error);
          }
        }),
      ]);

      await player.setPlaylistMode(
        _isLooping ? PlaylistMode.single : PlaylistMode.none,
      );
      if (!mounted || epoch != _initEpoch || !identical(_player, player)) {
        return;
      }
      _isMuted = VideoPlaybackPreferences.isMuted;
      await player.setVolume(_isMuted ? 0 : 100);
      if (!mounted || epoch != _initEpoch || !identical(_player, player)) {
        return;
      }
      final resume = widget.config.resumePosition;
      final hasSaved = resume?.forDuration(Duration.zero) != null;
      await player.open(
        Media(
          widget.config.url,
          httpHeaders: const {'User-Agent': E621ApiClient.userAgent},
        ),
        play: !hasSaved,
      );
      if (!mounted || epoch != _initEpoch || !identical(_player, player)) {
        return;
      }
      if (hasSaved) {
        // Opening an mpv playlist only queues the remote file. Wait for its
        // seekable timeline before restoring a position.
        final duration = await _resumeDuration(player);
        if (!mounted || epoch != _initEpoch || !identical(_player, player)) {
          return;
        }
        final saved = duration == null ? null : resume?.forDuration(duration);
        if (saved != null) {
          await player.seek(saved);
          if (!mounted || epoch != _initEpoch || !identical(_player, player)) {
            return;
          }
        }
        _positionReady = duration != null;
        await player.play();
      } else {
        _positionReady = true;
      }
    } catch (error) {
      if (createdPlayer != null && identical(_player, createdPlayer)) {
        for (final sub in _subscriptions) {
          sub.cancel();
        }
        _subscriptions.clear();
        _player = null;
        _videoController = null;
        unawaited(createdPlayer.dispose());
      }
      if (mounted && epoch == _initEpoch) {
        setState(() {
          _errorMessage = 'Could not start video player: $error';
          _isBuffering = false;
        });
      }
    }
  }

  Future<Duration?> _resumeDuration(Player player) async {
    final duration = player.state.duration;
    if (duration > Duration.zero) return duration;
    if (_errorMessage != null) return null;
    final ready = Completer<Duration?>();
    _awaitingResumeDuration = ready;
    try {
      return await ready.future.timeout(
        const Duration(seconds: 8),
        onTimeout: () => null,
      );
    } finally {
      if (identical(_awaitingResumeDuration, ready)) {
        _awaitingResumeDuration = null;
      }
    }
  }

  void _completeResumeWait(Duration? duration) {
    final ready = _awaitingResumeDuration;
    _awaitingResumeDuration = null;
    ready?.complete(duration);
  }

  void _disposePlayer(PostVideoResumePosition? resumePosition) {
    _initEpoch++;
    _completeResumeWait(null);
    for (final sub in _subscriptions) {
      sub.cancel();
    }
    _subscriptions.clear();
    final player = _player;
    if (_positionReady && player != null) {
      final value = player.state;
      resumePosition?.remember(
        value.position,
        value.duration,
        completed: value.completed,
      );
    }
    _positionReady = false;
    _player = null;
    _videoController = null;
    _isPlaying = false;
    _isBuffering = false;
    _playbackSpeed = 1.0;
    player?.pause();
    player?.dispose();
  }

  @override
  void dispose() {
    _boundKeyboardController?.detach(this);
    _boundKeyboardController = null;
    VideoPlaybackPreferences.mutedNotifier.removeListener(_onGlobalMuteChanged);
    _disposePlayer(widget.config.resumePosition);
    _positionNotifier.dispose();
    _durationNotifier.dispose();
    super.dispose();
  }

  Future<void> _togglePlayPauseAsync() async {
    await _player?.playOrPause();
  }

  void _togglePlayPause() => unawaited(_togglePlayPauseAsync());

  Future<void> _seekToAsync(Duration target) async {
    final clamped = _clampDuration(target);
    await _player?.seek(clamped);
  }

  void _seekTo(Duration target) => unawaited(_seekToAsync(target));

  Future<void> _seekRelativeAsync(Duration delta) =>
      _seekToAsync(_positionNotifier.value + delta);

  void _seekRelative(Duration delta) {
    _seekTo(_positionNotifier.value + delta);
  }

  Duration _clampDuration(Duration target) {
    if (target < Duration.zero) return Duration.zero;
    final duration = _durationNotifier.value;
    if (duration > Duration.zero && target > duration) return duration;
    return target;
  }

  Future<void> _toggleMute() async {
    final nextMuted = !_isMuted;
    setState(() => _isMuted = nextMuted);
    VideoPlaybackPreferences.setMuted(nextMuted);
    await _player?.setVolume(nextMuted ? 0 : 100);
  }

  Future<void> _toggleLoop() async {
    final nextLoop = !_isLooping;
    setState(() => _isLooping = nextLoop);
    await _player?.setPlaylistMode(
      nextLoop ? PlaylistMode.single : PlaylistMode.none,
    );
  }

  void _setPlaybackSpeed(double speed) {
    _playbackSpeed = speed;
    final player = _player;
    if (player == null) return;
    unawaited(player.setRate(speed));
  }

  Future<void> _openFullscreen() async {
    final player = _player;
    final controller = _videoController;
    if (player == null ||
        (widget.surfaceBuilder == null && controller == null) ||
        !mounted) {
      return;
    }
    if (_playbackSpeed != 1.0) {
      _setPlaybackSpeed(1.0);
    }

    await Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 180),
        reverseTransitionDuration: const Duration(milliseconds: 100),
        pageBuilder: (context, _, _) => _FullscreenMediaKitVideoScreen(
          player: player,
          videoController: controller,
          surfaceBuilder: widget.surfaceBuilder,
          initialMuted: _isMuted,
          initialLooping: _isLooping,
          autoRotateWidescreenVideos: widget.config.autoRotateWidescreenVideos,
          videoLongPressSpeed: widget.config.videoLongPressSpeed,
          fallbackAspectRatio: widget.config.aspectRatio,
          onStateSynced: (muted, looping) {
            if (mounted) {
              setState(() {
                _isMuted = muted;
                _isLooping = looping;
              });
            }
          },
        ),
        transitionsBuilder: (context, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_errorMessage != null) {
      return _VideoErrorView(
        message: _errorMessage!,
        onOpenExternal: widget.config.onOpenExternal,
      );
    }

    final player = _player;
    final controller = _videoController;
    if (!widget.config.isActive ||
        player == null ||
        (widget.surfaceBuilder == null && controller == null)) {
      return _VideoPosterPlaceholder(posterUrl: widget.config.posterUrl);
    }

    return ExpressiveVideoControlsOverlay(
      isPlaying: _isPlaying,
      isBuffering: _isBuffering,
      isMuted: _isMuted,
      isLooping: _isLooping,
      isFullscreen: false,
      positionListenable: _positionNotifier,
      durationListenable: _durationNotifier,
      canStartDismiss: widget.config.canStartDismiss,
      onTogglePlayPause: _togglePlayPause,
      onSeekTo: _seekTo,
      onSeekRelative: _seekRelative,
      onToggleMute: _toggleMute,
      onToggleLoop: _toggleLoop,
      longPressSpeed: widget.config.videoLongPressSpeed,
      onPlaybackSpeedChanged: _setPlaybackSpeed,
      onMaximize: _openFullscreen,
      onDismiss: widget.config.onMinimizeDismiss,
      onZoomChanged: widget.config.onZoomChanged,
      child:
          widget.surfaceBuilder?.call(player) ??
          Video(controller: controller!, controls: NoVideoControls),
    );
  }
}

class _FullscreenMediaKitVideoScreen extends StatefulWidget {
  const _FullscreenMediaKitVideoScreen({
    required this.player,
    required this.videoController,
    this.surfaceBuilder,
    required this.initialMuted,
    required this.initialLooping,
    required this.autoRotateWidescreenVideos,
    required this.videoLongPressSpeed,
    required this.fallbackAspectRatio,
    required this.onStateSynced,
  });

  final Player player;
  final VideoController? videoController;
  final Widget Function(Player player)? surfaceBuilder;
  final bool initialMuted;
  final bool initialLooping;
  final bool autoRotateWidescreenVideos;
  final double videoLongPressSpeed;
  final double? fallbackAspectRatio;
  final void Function(bool muted, bool looping) onStateSynced;

  @override
  State<_FullscreenMediaKitVideoScreen> createState() =>
      _FullscreenMediaKitVideoScreenState();
}

class _FullscreenMediaKitVideoScreenState
    extends State<_FullscreenMediaKitVideoScreen> {
  final List<StreamSubscription<dynamic>> _subs = [];
  late bool _isPlaying;
  late bool _isBuffering;
  late bool _isMuted;
  late bool _isLooping;
  double _playbackSpeed = 1.0;
  late final ValueNotifier<Duration> _positionNotifier;
  late final ValueNotifier<Duration> _durationNotifier;

  @override
  void initState() {
    super.initState();
    _isPlaying = widget.player.state.playing;
    _isBuffering = widget.player.state.buffering;
    _isMuted = widget.initialMuted;
    _isLooping = widget.initialLooping;
    _positionNotifier = ValueNotifier<Duration>(widget.player.state.position);
    _durationNotifier = ValueNotifier<Duration>(widget.player.state.duration);
    VideoPlaybackPreferences.mutedNotifier.addListener(_onGlobalMuteChanged);

    _subs.addAll([
      widget.player.stream.playing.listen((v) {
        if (mounted && _isPlaying != v) setState(() => _isPlaying = v);
      }),
      widget.player.stream.buffering.listen((v) {
        if (mounted && _isBuffering != v) setState(() => _isBuffering = v);
      }),
      widget.player.stream.position.listen((v) {
        if (mounted && _positionNotifier.value != v) {
          _positionNotifier.value = v;
        }
      }),
      widget.player.stream.duration.listen((v) {
        if (mounted && _durationNotifier.value != v) {
          _durationNotifier.value = v;
        }
      }),
    ]);
  }

  void _onGlobalMuteChanged() {
    final nextMuted = VideoPlaybackPreferences.isMuted;
    if (!mounted || _isMuted == nextMuted) return;
    setState(() => _isMuted = nextMuted);
    unawaited(widget.player.setVolume(nextMuted ? 0 : 100));
    widget.onStateSynced(_isMuted, _isLooping);
  }

  @override
  void dispose() {
    if (_playbackSpeed != 1.0) {
      _playbackSpeed = 1.0;
      unawaited(widget.player.setRate(1.0));
    }
    VideoPlaybackPreferences.mutedNotifier.removeListener(_onGlobalMuteChanged);
    for (final sub in _subs) {
      sub.cancel();
    }
    _positionNotifier.dispose();
    _durationNotifier.dispose();
    super.dispose();
  }

  void _setPlaybackSpeed(double speed) {
    _playbackSpeed = speed;
    unawaited(widget.player.setRate(speed));
  }

  void _seekTo(Duration target) {
    var clamped = target;
    if (clamped < Duration.zero) clamped = Duration.zero;
    final duration = _durationNotifier.value;
    if (duration > Duration.zero && clamped > duration) clamped = duration;
    widget.player.seek(clamped);
  }

  Future<void> _toggleMute() async {
    final next = !_isMuted;
    setState(() => _isMuted = next);
    VideoPlaybackPreferences.setMuted(next);
    await widget.player.setVolume(next ? 0 : 100);
    widget.onStateSynced(_isMuted, _isLooping);
  }

  Future<void> _toggleLoop() async {
    final next = !_isLooping;
    setState(() => _isLooping = next);
    await widget.player.setPlaylistMode(
      next ? PlaylistMode.single : PlaylistMode.none,
    );
    widget.onStateSynced(_isMuted, _isLooping);
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.player.state.width ?? 0;
    final h = widget.player.state.height ?? 0;
    final ratio = (w > 0 && h > 0)
        ? (w / h)
        : (widget.fallbackAspectRatio ?? 16 / 9);
    return FullscreenVideoOrientationScope(
      aspectRatio: ratio,
      autoRotateWidescreenVideos: widget.autoRotateWidescreenVideos,
      child: Builder(
        builder: (scopeContext) => AppRouteShortcutListener(
          onKeyEvent: (event) => _handleFullscreenVideoKeyEvent(
            context: scopeContext,
            event: event,
            onTogglePlayPause: () => unawaited(widget.player.playOrPause()),
            onToggleMute: () => unawaited(_toggleMute()),
            onSeekRelative: (delta) => _seekTo(_positionNotifier.value + delta),
            onExitFullscreen: () => unawaited(
              FullscreenVideoOrientationScope.restoreAndPop(scopeContext),
            ),
          ),
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: _kFullscreenVideoOverlayStyle,
            child: Scaffold(
              backgroundColor: Colors.black,
              body: ExpressiveVideoControlsOverlay(
                isPlaying: _isPlaying,
                isBuffering: _isBuffering,
                isMuted: _isMuted,
                isLooping: _isLooping,
                isFullscreen: true,
                positionListenable: _positionNotifier,
                durationListenable: _durationNotifier,
                onTogglePlayPause: widget.player.playOrPause,
                onSeekTo: _seekTo,
                onSeekRelative: (delta) =>
                    _seekTo(_positionNotifier.value + delta),
                onToggleMute: _toggleMute,
                onToggleLoop: _toggleLoop,
                longPressSpeed: widget.videoLongPressSpeed,
                onPlaybackSpeedChanged: _setPlaybackSpeed,
                onMinimize: () =>
                    FullscreenVideoOrientationScope.restoreAndPop(scopeContext),
                child:
                    widget.surfaceBuilder?.call(widget.player) ??
                    Video(
                      controller: widget.videoController!,
                      controls: NoVideoControls,
                    ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
