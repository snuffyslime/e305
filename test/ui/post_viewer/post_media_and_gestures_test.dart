import 'package:e305/data/notes/post_notes_api.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/post_viewer/fullscreen_image_viewer.dart';
import 'package:e305/ui/post_viewer/pinch_zoom_surface.dart';
import 'package:e305/ui/post_viewer/post_media_view.dart';
import 'package:e305/ui/post_viewer/post_video_player.dart';
import 'package:e305/ui/post_viewer/swipe_to_dismiss.dart';
import 'package:e305/ui/search/post_grid_tile.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

PostSummary _summary({
  int id = 10,
  String ext = 'png',
  String? fileUrl = 'https://static1.e621.net/data/10.png',
  String? sampleUrl = 'https://static1.e621.net/sample/10.jpg',
}) {
  return PostSummary(
    id: id,
    fileExt: ext,
    width: 1280,
    height: 720,
    duration: ext == 'webm' || ext == 'mp4' ? 30.0 : null,
    previewUrl: 'https://static1.e621.net/prev/10.jpg',
    previewWebp: null,
    sampleUrl: sampleUrl,
    fileUrl: fileUrl,
    score: 20,
    favCount: 5,
    isFavorited: false,
    rating: 's',
  );
}

void main() {
  testWidgets(
    'SwipeDownToDismiss triggers onDismiss only when canStartDismiss is true',
    (tester) async {
      var dismissed = false;
      var canDismiss = true;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SwipeDownToDismiss(
              canStartDismiss: () => canDismiss,
              onDismiss: () => dismissed = true,
              child: const SizedBox(
                width: 300,
                height: 300,
                child: ColoredBox(color: Colors.blue),
              ),
            ),
          ),
        ),
      );

      // Blocked when canStartDismiss returns false
      canDismiss = false;
      await tester.drag(find.byType(SwipeDownToDismiss), const Offset(0, 220));
      await tester.pumpAndSettle();
      expect(dismissed, isFalse);

      // Fires when canStartDismiss returns true
      canDismiss = true;
      await tester.drag(find.byType(SwipeDownToDismiss), const Offset(0, 220));
      await tester.pumpAndSettle();
      expect(dismissed, isTrue);
    },
  );

  testWidgets(
    'SwipeDownToDismiss triggers onSwipeUp on bottom-to-up swipe and PostMediaView opens FullscreenImageViewer on swipe up',
    (tester) async {
      var swipedUp = false;
      var dismissed = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SwipeDownToDismiss(
              onDismiss: () => dismissed = true,
              onSwipeUp: () => swipedUp = true,
              child: const SizedBox(
                width: 300,
                height: 300,
                child: ColoredBox(color: Colors.blue),
              ),
            ),
          ),
        ),
      );

      await tester.drag(find.byType(SwipeDownToDismiss), const Offset(0, -140));
      await tester.pumpAndSettle();
      expect(swipedUp, isTrue);
      expect(dismissed, isFalse);

      // Inline images do NOT open fullscreen on swipe-up (so scrolling down to
      // details works freely); tapping opens FullscreenImageViewer with
      // widescreen auto-rotate controlled by autoRotateWidescreenImages.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PostMediaView(
              summary: _summary(ext: 'png'),
              detail: null,
              resolution: ImageResolution.sample,
              isActive: true,
              autoRotateWidescreenImages: true,
              canStartMinimizeDismiss: () => true,
              onMinimizeDismiss: () {},
              onDownload: () {},
              onOpenInBrowser: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      // Swipe up on inline image must NOT open fullscreen.
      await tester.drag(
        find.byKey(const ValueKey('post_image_tap_target')),
        const Offset(0, -140),
      );
      await tester.pumpAndSettle();
      expect(find.byType(FullscreenImageViewer), findsNothing);

      // Tap with autoRotateWidescreenImages=true -> widescreen auto-rotate enabled.
      await tester.tap(find.byKey(const ValueKey('post_image_tap_target')));
      await tester.pumpAndSettle();
      final rotatingViewer = tester.widget<FullscreenImageViewer>(
        find.byType(FullscreenImageViewer),
      );
      expect(rotatingViewer.autoRotateIfWidescreen, isTrue);
      expect(rotatingViewer.aspectRatio, closeTo(16 / 9, 0.01));
      await tester.tap(find.byTooltip('Close fullscreen'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.byType(FullscreenImageViewer), findsNothing);

      // Tap with autoRotateWidescreenImages=false -> no auto-rotate.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PostMediaView(
              summary: _summary(ext: 'png'),
              detail: null,
              resolution: ImageResolution.sample,
              isActive: true,
              autoRotateWidescreenImages: false,
              canStartMinimizeDismiss: () => true,
              onMinimizeDismiss: () {},
              onDownload: () {},
              onOpenInBrowser: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('post_image_tap_target')));
      await tester.pumpAndSettle();
      final nonRotatingViewer = tester.widget<FullscreenImageViewer>(
        find.byType(FullscreenImageViewer),
      );
      expect(nonRotatingViewer.autoRotateIfWidescreen, isFalse);
    },
  );

  testWidgets(
    'PostGridTile renders muted grid video preview only when animateVideo is enabled on non-blurred videos',
    (tester) async {
      final videoPost = _summary(
        ext: 'mp4',
        fileUrl: 'https://static1.e621.net/data/10.mp4',
      );
      String? renderedUrl;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 200,
              child: PostGridTile(
                post: videoPost,
                animateVideo: false,
                onTap: () {},
                gridVideoPreviewBuilder: (_, _, url) {
                  renderedUrl = url;
                  return const SizedBox(key: ValueKey('stub_grid_video'));
                },
              ),
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('stub_grid_video')), findsNothing);
      expect(renderedUrl, isNull);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 200,
              child: PostGridTile(
                post: videoPost,
                animateVideo: true,
                onTap: () {},
                gridVideoPreviewBuilder: (_, _, url) {
                  renderedUrl = url;
                  return const SizedBox(key: ValueKey('stub_grid_video'));
                },
              ),
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('stub_grid_video')), findsOneWidget);
      expect(renderedUrl, 'https://static1.e621.net/data/10.mp4');
    },
  );

  testWidgets(
    'FullscreenImageViewer dismisses on swipe-down at 1x zoom, but stays open when zoomed in',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => FullscreenImageViewer(
                          imageWidget: const SizedBox(
                            width: 400,
                            height: 400,
                            child: ColoredBox(color: Colors.teal),
                          ),
                          title: '#10',
                          onDownload: () {},
                        ),
                      ),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      // Open and double-tap to zoom in -> dragging down must NOT pop the route
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.byType(FullscreenImageViewer), findsOneWidget);

      final center = tester.getCenter(
        find.byKey(const ValueKey('fullscreen_zoom_surface')),
      );
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(center);
      await tester.pumpAndSettle();

      await tester.dragFrom(center, const Offset(0, 240));
      await tester.pumpAndSettle();
      expect(find.byType(FullscreenImageViewer), findsOneWidget);

      // Double-tap again to reset to 1x -> dragging down pops back
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(center);
      await tester.pumpAndSettle();

      await tester.dragFrom(center, const Offset(0, 240));
      await tester.pumpAndSettle();
      expect(find.byType(FullscreenImageViewer), findsNothing);
    },
  );

  testWidgets(
    'YouTubeVideoControlsOverlay supports double-tap +/-5s seek and swipe up/down maximize/minimize',
    (tester) async {
      final seeks = <Duration>[];
      var maximized = false;
      var minimized = false;
      var dismissed = false;
      var toggledPlay = false;

      Widget buildOverlay({required bool isFullscreen}) {
        return MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 400,
                height: 240,
                child: YouTubeVideoControlsOverlay(
                  isPlaying: false,
                  isBuffering: false,
                  isMuted: false,
                  isLooping: true,
                  isFullscreen: isFullscreen,
                  position: const Duration(seconds: 10),
                  duration: const Duration(seconds: 60),
                  onTogglePlayPause: () => toggledPlay = true,
                  onSeekTo: (_) {},
                  onSeekRelative: seeks.add,
                  onToggleMute: () {},
                  onToggleLoop: () {},
                  onMaximize: () => maximized = true,
                  onMinimize: () => minimized = true,
                  onDismiss: () => dismissed = true,
                  child: const ColoredBox(color: Colors.black),
                ),
              ),
            ),
          ),
        );
      }

      await tester.pumpWidget(buildOverlay(isFullscreen: false));

      // Material 3 Expressive floating dock, gapped slider, and quick-skip pills
      // never collide with each other even on compact 16:9 inline videos.
      final dockFinder = find.byKey(const ValueKey('video_expressive_dock'));
      final playSurfaceFinder = find.byKey(
        const ValueKey('video_play_pause_surface'),
      );
      expect(dockFinder, findsOneWidget);
      expect(find.byKey(const ValueKey('video_expressive_slider')), findsOneWidget);
      expect(find.byKey(const ValueKey('video_rewind_button')), findsOneWidget);
      expect(find.byKey(const ValueKey('video_forward_button')), findsOneWidget);
      expect(
        tester.getRect(playSurfaceFinder).bottom,
        lessThan(tester.getRect(dockFinder).top),
      );

      // Center morphing play button
      await tester.tap(find.byKey(const ValueKey('video_play_pause_button')));
      await tester.pump();
      expect(toggledPlay, isTrue);

      // Double-tap left half -> -5s
      final box = tester.getRect(find.byType(YouTubeVideoControlsOverlay));
      final leftPoint = Offset(box.left + 60, box.center.dy);
      await tester.tapAt(leftPoint);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(leftPoint);
      await tester.pump();
      expect(seeks, [const Duration(seconds: -5)]);
      expect(find.text('-5s'), findsOneWidget);

      // Double-tap right half -> +5s
      final rightPoint = Offset(box.right - 60, box.center.dy);
      await tester.tapAt(rightPoint);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(rightPoint);
      await tester.pump();
      expect(seeks, [const Duration(seconds: -5), const Duration(seconds: 5)]);
      expect(find.text('+5s'), findsOneWidget);

      // Let seek indicator timer finish
      await tester.pump(const Duration(milliseconds: 800));

      // Swipe up when inline -> maximize
      await tester.drag(
        find.byType(YouTubeVideoControlsOverlay),
        const Offset(0, -140),
      );
      await tester.pump();
      expect(maximized, isTrue);

      // Swipe down when inline -> dismiss
      await tester.drag(
        find.byType(YouTubeVideoControlsOverlay),
        const Offset(0, 140),
      );
      await tester.pump();
      expect(dismissed, isTrue);

      // Swipe down when fullscreen -> minimize
      await tester.pumpWidget(buildOverlay(isFullscreen: true));
      await tester.drag(
        find.byType(YouTubeVideoControlsOverlay),
        const Offset(0, 140),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(minimized, isTrue);
    },
  );

  testWidgets(
    'PostMediaView routes video through videoPlayerBuilder and renders SWF fallback card',
    (tester) async {
      PostVideoPlayerConfig? capturedVideoConfig;
      var downloaded = false;
      var openedExternal = false;

      final videoDetail = PostDetail.fromJson({
        'id': 10,
        'file': {
          'ext': 'webm',
          'width': 1280,
          'height': 720,
          'size': 10000,
          'url': 'https://static1.e621.net/data/10.webm',
        },
        'sample': {
          'url': 'https://static1.e621.net/sample/10.jpg',
          'alternates': {
            'samples': {
              '720p': {'url': 'https://static1.e621.net/sample/720p.mp4'},
            },
          },
        },
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PostMediaView(
              summary: _summary(
                ext: 'webm',
                fileUrl: 'https://static1.e621.net/data/10.webm',
              ),
              detail: videoDetail,
              resolution: ImageResolution.sample,
              isActive: true,
              canStartMinimizeDismiss: () => true,
              onMinimizeDismiss: () {},
              onDownload: () => downloaded = true,
              onOpenInBrowser: () => openedExternal = true,
              videoPlayerBuilder: (context, config) {
                capturedVideoConfig = config;
                return const SizedBox(
                  key: ValueKey('stub_video_player'),
                  height: 200,
                );
              },
            ),
          ),
        ),
      );

      expect(find.byKey(const ValueKey('stub_video_player')), findsOneWidget);
      expect(
        capturedVideoConfig?.url,
        'https://static1.e621.net/sample/720p.mp4',
      );
      expect(capturedVideoConfig?.isActive, isTrue);

      // Now test SWF fallback card
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PostMediaView(
              summary: _summary(
                ext: 'swf',
                fileUrl: 'https://static1.e621.net/data/10.swf',
              ),
              detail: null,
              resolution: ImageResolution.sample,
              isActive: true,
              canStartMinimizeDismiss: () => true,
              onMinimizeDismiss: () {},
              onDownload: () => downloaded = true,
              onOpenInBrowser: () => openedExternal = true,
            ),
          ),
        ),
      );

      expect(find.textContaining('Flash (.swf)'), findsOneWidget);
      await tester.tap(find.text('Download'));
      await tester.tap(find.text('Open in browser'));
      expect(downloaded, isTrue);
      expect(openedExternal, isTrue);
    },
  );

  test(
    'videoPlayerEngineForPlatform uses native ExoPlayer on Android and media_kit on iOS/desktop',
    () {
      expect(
        videoPlayerEngineForPlatform(
          platform: TargetPlatform.android,
          isWeb: false,
        ),
        VideoPlayerEngine.nativeAndroid,
      );
      for (final platform in [
        TargetPlatform.iOS,
        TargetPlatform.linux,
        TargetPlatform.macOS,
        TargetPlatform.windows,
      ]) {
        expect(
          videoPlayerEngineForPlatform(platform: platform, isWeb: false),
          VideoPlayerEngine.mediaKit,
        );
      }
      expect(
        videoPlayerEngineForPlatform(
          platform: TargetPlatform.android,
          isWeb: true,
        ),
        VideoPlayerEngine.mediaKit,
      );
    },
  );

  testWidgets(
    'SwipeDownToDismiss keeps media stationary during downward swipe (no menu collision) and dismisses cleanly',
    (tester) async {
      var dismissed = false;
      const childKey = ValueKey('stationary_media_child');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                SwipeDownToDismiss(
                  onDismiss: () => dismissed = true,
                  child: const SizedBox(
                    key: childKey,
                    width: 300,
                    height: 220,
                    child: ColoredBox(color: Colors.blue),
                  ),
                ),
                const SizedBox(height: 100, child: Text('Menu below')),
              ],
            ),
          ),
        ),
      );

      final beforeRect = tester.getRect(find.byKey(childKey));
      final gesture = await tester.startGesture(beforeRect.center);
      await gesture.moveBy(const Offset(0, 70));
      await tester.pump();

      // Media box must stay completely inside its original bounds — never colliding below.
      final midDragRect = tester.getRect(find.byKey(childKey));
      expect(midDragRect, equals(beforeRect));
      expect(dismissed, isFalse);

      await gesture.moveBy(const Offset(0, 60));
      await gesture.up();
      await tester.pump();
      expect(dismissed, isTrue);
    },
  );

  testWidgets(
    'PinchZoomSurface zooms inline images in and out with two-finger pinch and suspends swipe-to-dismiss while zoomed',
    (tester) async {
      var dismissed = false;
      bool? latestZoomState;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 360,
                height: 240,
                child: PostMediaView(
                  summary: _summary(ext: 'png'),
                  detail: null,
                  resolution: ImageResolution.sample,
                  isActive: true,
                  canStartMinimizeDismiss: () => true,
                  onMinimizeDismiss: () => dismissed = true,
                  onDownload: () {},
                  onOpenInBrowser: () {},
                  onZoomChanged: (zoomed) => latestZoomState = zoomed,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final rect = tester.getRect(find.byType(PinchZoomSurface));
      final p1Start = rect.center - const Offset(30, 0);
      final p2Start = rect.center + const Offset(30, 0);

      // Two-finger pinch apart -> zoom in.
      final g1 = await tester.startGesture(p1Start, pointer: 1);
      final g2 = await tester.startGesture(p2Start, pointer: 2);
      await tester.pump();
      await g1.moveBy(const Offset(-45, 0));
      await g2.moveBy(const Offset(45, 0));
      await tester.pump();
      await g1.up();
      await g2.up();
      await tester.pump();

      expect(latestZoomState, isTrue);
      expect(find.byKey(const ValueKey('pinch_zoom_reset_chip')), findsOneWidget);

      // Swiping down while zoomed must pan rather than dismiss.
      await tester.drag(find.byType(PinchZoomSurface), const Offset(0, 150));
      await tester.pump();
      expect(dismissed, isFalse);

      // Pinching back together resets to 1.0x and restores swipe-down dismiss.
      final g3 = await tester.startGesture(rect.center - const Offset(80, 0), pointer: 3);
      final g4 = await tester.startGesture(rect.center + const Offset(80, 0), pointer: 4);
      await tester.pump();
      await g3.moveBy(const Offset(65, 0));
      await g4.moveBy(const Offset(-65, 0));
      await tester.pump();
      await g3.up();
      await g4.up();
      await tester.pump();

      expect(latestZoomState, isFalse);
      expect(find.byKey(const ValueKey('pinch_zoom_reset_chip')), findsNothing);

      await tester.drag(find.byType(PinchZoomSurface), const Offset(0, 150));
      await tester.pump();
      expect(dismissed, isTrue);
    },
  );

  testWidgets(
    'ExpressiveVideoControlsOverlay supports pinch-to-zoom in/out on videos and suspends swipe dismiss while zoomed',
    (tester) async {
      var minimized = false;
      var dismissed = false;
      bool? latestZoomState;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 400,
                height: 240,
                child: ExpressiveVideoControlsOverlay(
                  isPlaying: false,
                  isBuffering: false,
                  isMuted: false,
                  isLooping: true,
                  isFullscreen: true,
                  position: const Duration(seconds: 5),
                  duration: const Duration(seconds: 30),
                  onTogglePlayPause: () {},
                  onSeekTo: (_) {},
                  onSeekRelative: (_) {},
                  onToggleMute: () {},
                  onToggleLoop: () {},
                  onMinimize: () => minimized = true,
                  onDismiss: () => dismissed = true,
                  onZoomChanged: (z) => latestZoomState = z,
                  child: const ColoredBox(color: Colors.black),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final rect = tester.getRect(find.byType(ExpressiveVideoControlsOverlay));
      // Pinch apart on video -> zoom in.
      final g1 = await tester.startGesture(rect.center - const Offset(30, 0), pointer: 10);
      final g2 = await tester.startGesture(rect.center + const Offset(30, 0), pointer: 11);
      await tester.pump();
      await g1.moveBy(const Offset(-50, 0));
      await g2.moveBy(const Offset(50, 0));
      await tester.pump();
      await g1.up();
      await g2.up();
      await tester.pump();

      expect(latestZoomState, isTrue);
      expect(find.byKey(const ValueKey('video_zoom_reset_chip')), findsOneWidget);

      // Swiping down while zoomed must NOT minimize fullscreen video.
      await tester.drag(
        find.byType(ExpressiveVideoControlsOverlay),
        const Offset(0, 150),
      );
      await tester.pump();
      expect(minimized, isFalse);
      expect(dismissed, isFalse);

      // Tapping reset zoom chip returns video to 1.0x and restores swipe-down minimize.
      await tester.tap(find.byKey(const ValueKey('video_zoom_reset_chip')));
      await tester.pump();
      expect(latestZoomState, isFalse);
      expect(find.byKey(const ValueKey('video_zoom_reset_chip')), findsNothing);

      await tester.drag(
        find.byType(ExpressiveVideoControlsOverlay),
        const Offset(0, 150),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(minimized, isTrue);
    },
  );

  testWidgets(
    'PostMediaView zoomed page transition resets zoom post-frame without setState during build error',
    (tester) async {
      bool? latestZoomState;
      Widget buildHarness({required int postId, required bool isActive}) {
        return MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 360,
                height: 240,
                child: PostMediaView(
                  summary: _summary(id: postId, ext: 'png'),
                  detail: null,
                  resolution: ImageResolution.sample,
                  isActive: isActive,
                  canStartMinimizeDismiss: () => true,
                  onMinimizeDismiss: () {},
                  onDownload: () {},
                  onOpenInBrowser: () {},
                  onZoomChanged: (zoomed) => latestZoomState = zoomed,
                ),
              ),
            ),
          ),
        );
      }

      await tester.pumpWidget(buildHarness(postId: 10, isActive: true));
      await tester.pump();

      // Pinch apart to zoom in.
      final rect = tester.getRect(find.byType(PinchZoomSurface));
      final g1 = await tester.startGesture(
        rect.center - const Offset(30, 0),
        pointer: 21,
      );
      final g2 = await tester.startGesture(
        rect.center + const Offset(30, 0),
        pointer: 22,
      );
      await tester.pump();
      await g1.moveBy(const Offset(-45, 0));
      await g2.moveBy(const Offset(45, 0));
      await tester.pump();
      await g1.up();
      await g2.up();
      await tester.pump();
      expect(latestZoomState, isTrue);

      // Navigate away while zoomed (isActive -> false and postId changes).
      // Must NOT throw "setState() or markNeedsBuild() called during build".
      await tester.pumpWidget(buildHarness(postId: 11, isActive: false));
      expect(tester.takeException(), isNull);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(latestZoomState, isFalse);
      expect(find.byKey(const ValueKey('pinch_zoom_reset_chip')), findsNothing);
    },
  );

  test(
    'computeViewerDecodeWidth scales by DPI, caps at naturalWidth, and skips animated GIFs',
    () {
      // Animated GIF -> always null to preserve animation frames.
      expect(
        computeViewerDecodeWidth(
          fileExt: 'gif',
          naturalWidth: 2000,
          viewportSize: const Size(412, 915),
          devicePixelRatio: 3.0,
        ),
        isNull,
      );
      // High-res PNG on 3x phone -> capped at 2560.
      expect(
        computeViewerDecodeWidth(
          fileExt: 'png',
          naturalWidth: 4000,
          viewportSize: const Size(412, 915),
          devicePixelRatio: 3.0,
        ),
        2560,
      );
      // Smaller PNG -> capped at naturalWidth (no upscaling).
      expect(
        computeViewerDecodeWidth(
          fileExt: 'jpg',
          naturalWidth: 1000,
          viewportSize: const Size(412, 915),
          devicePixelRatio: 3.0,
        ),
        1000,
      );
      // Low-DPI viewport -> clamped to minimum floor 1440 (or naturalWidth if smaller).
      expect(
        computeViewerDecodeWidth(
          fileExt: 'png',
          naturalWidth: 3000,
          viewportSize: const Size(400, 800),
          devicePixelRatio: 1.0,
        ),
        1440,
      );
    },
  );

  testWidgets(
    'ExpressiveVideoControlsOverlay positionListenable updates scrubber without rebuilding video child',
    (tester) async {
      final positionNotifier = ValueNotifier<Duration>(
        const Duration(seconds: 5),
      );
      final durationNotifier = ValueNotifier<Duration>(
        const Duration(seconds: 60),
      );
      addTearDown(positionNotifier.dispose);
      addTearDown(durationNotifier.dispose);

      var childBuildCount = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 400,
                height: 240,
                child: ExpressiveVideoControlsOverlay(
                  isPlaying: false,
                  isBuffering: false,
                  isMuted: false,
                  isLooping: true,
                  isFullscreen: false,
                  positionListenable: positionNotifier,
                  durationListenable: durationNotifier,
                  onTogglePlayPause: () {},
                  onSeekTo: (_) {},
                  onSeekRelative: (_) {},
                  onToggleMute: () {},
                  onToggleLoop: () {},
                  child: Builder(
                    builder: (_) {
                      childBuildCount++;
                      return const ColoredBox(color: Colors.black);
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('0:05'), findsOneWidget);
      final initialBuilds = childBuildCount;

      // Position ticks update the visible timestamp WITHOUT rebuilding the video child.
      positionNotifier.value = const Duration(seconds: 22);
      await tester.pump();
      expect(find.text('0:22'), findsOneWidget);
      expect(childBuildCount, initialBuilds);

      // Hide controls -> tap open video area (away from play button) and wait
      // for double-tap disambiguation so controls unmount.
      final overlayRect = tester.getRect(
        find.byType(ExpressiveVideoControlsOverlay),
      );
      await tester.tapAt(overlayRect.topLeft + const Offset(20, 20));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('0:22'), findsNothing);
      final hiddenBuilds = childBuildCount;

      positionNotifier.value = const Duration(seconds: 40);
      await tester.pump();
      expect(childBuildCount, hiddenBuilds);
    },
  );

  testWidgets(
    'ExpressiveVideoControlsOverlay adapts cleanly down to 67.5dp and 82.1dp widths at 1.0x and 2.0x text scale without overflow',
    (tester) async {
      for (final scale in [1.0, 2.0]) {
        for (final size in const [
          Size(67.5, 120),
          Size(82.1, 146),
          Size(140, 248),
          Size(171, 304),
        ]) {
          await tester.pumpWidget(
            MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                child: Scaffold(
                  body: Center(
                    child: SizedBox(
                      width: size.width,
                      height: size.height,
                      child: ExpressiveVideoControlsOverlay(
                        isPlaying: false,
                        isBuffering: false,
                        isMuted: false,
                        isLooping: true,
                        isFullscreen: false,
                        position: const Duration(minutes: 1, seconds: 5),
                        duration: const Duration(minutes: 10, seconds: 0),
                        onTogglePlayPause: () {},
                        onSeekTo: (_) {},
                        onSeekRelative: (_) {},
                        onToggleMute: () {},
                        onToggleLoop: () {},
                        onMaximize: () {},
                        onMinimize: () {},
                        child: const ColoredBox(color: Colors.black),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          expect(
            tester.takeException(),
            isNull,
            reason: 'Overflow at $size @ ${scale}x',
          );
          expect(
            find.byKey(const ValueKey('video_fullscreen_button')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('video_mute_button')),
            findsNothing,
          );
          expect(
            find.byKey(const ValueKey('video_loop_button')),
            findsNothing,
          );
        }
      }
    },
  );

  testWidgets(
    'PostMediaView preserves video player State across portrait, landscape, and fillHeight transitions',
    (tester) async {
      tester.view.physicalSize = const Size(412, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var initCount = 0;
      var disposeCount = 0;

      Widget buildHarness({required bool fillHeight}) {
        return MaterialApp(
          home: Scaffold(
            body: Center(
              child: PostMediaView(
                summary: _summary(id: 50, ext: 'webm'),
                detail: null,
                resolution: ImageResolution.sample,
                isActive: true,
                fillHeight: fillHeight,
                canStartMinimizeDismiss: () => true,
                onMinimizeDismiss: () {},
                onDownload: () {},
                onOpenInBrowser: () {},
                videoPlayerBuilder: (_, _) => _TrackedVideoPlaceholder(
                  onInit: () => initCount++,
                  onDispose: () => disposeCount++,
                ),
              ),
            ),
          ),
        );
      }

      await tester.pumpWidget(buildHarness(fillHeight: false));
      await tester.pump();
      expect(initCount, 1);
      expect(disposeCount, 0);

      // Rotate to landscape (< 840dp)
      tester.view.physicalSize = const Size(800, 412);
      await tester.pumpWidget(buildHarness(fillHeight: false));
      await tester.pump();
      expect(initCount, 1);
      expect(disposeCount, 0);

      // Switch to fillHeight: true (wide mode branch)
      await tester.pumpWidget(buildHarness(fillHeight: true));
      await tester.pump();
      expect(initCount, 1);
      expect(disposeCount, 0);
    },
  );

  testWidgets(
    'PostMediaView resets _isImageZoomInteracting and notifies onZoomChanged(false) even when pointers remain down at scale 1.0',
    (tester) async {
      bool? latestZoomState;
      var dismissed = false;

      Widget buildHarness({required int postId, required bool isActive}) {
        return MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 360,
                height: 240,
                child: PostMediaView(
                  summary: _summary(id: postId, ext: 'png'),
                  detail: null,
                  resolution: ImageResolution.sample,
                  isActive: isActive,
                  canStartMinimizeDismiss: () => true,
                  onMinimizeDismiss: () => dismissed = true,
                  onDownload: () {},
                  onOpenInBrowser: () {},
                  onZoomChanged: (zoomed) => latestZoomState = zoomed,
                ),
              ),
            ),
          ),
        );
      }

      await tester.pumpWidget(buildHarness(postId: 10, isActive: true));
      await tester.pump();

      // Hold two pointers down WITHOUT moving apart -> scale stays 1.0, pinching = true.
      final rect = tester.getRect(find.byType(PinchZoomSurface));
      final g1 = await tester.startGesture(
        rect.center - const Offset(20, 0),
        pointer: 31,
      );
      final g2 = await tester.startGesture(
        rect.center + const Offset(20, 0),
        pointer: 32,
      );
      await tester.pump();
      expect(latestZoomState, isTrue);

      // Update isActive -> false while both pointers are still down at scale 1.0.
      await tester.pumpWidget(buildHarness(postId: 10, isActive: false));
      expect(tester.takeException(), isNull);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(latestZoomState, isFalse);

      // Also switch summary.id to 11 (active) while old pointers were not released cleanly.
      await tester.pumpWidget(buildHarness(postId: 11, isActive: true));
      await tester.pump();
      await g1.up();
      await g2.up();
      await tester.pump();
      expect(latestZoomState, isFalse);

      // SwipeDownToDismiss must work immediately on the new post.
      await tester.drag(find.byType(PostMediaView), const Offset(0, 160));
      await tester.pump(const Duration(milliseconds: 400));
      expect(dismissed, isTrue);
    },
  );

  testWidgets(
    'FullscreenImageViewer.gallery swipes across posts, locks PageView physics while zoomed, handles video gracefully, and returns final index',
    (tester) async {
      int? returnedIndex;
      final visitedIndices = <int>[];
      final items = <FullscreenMediaItem>[
        FullscreenMediaItem(
          id: 10,
          title: '#10',
          kind: FullscreenMediaKind.image,
          imageBuilder: (_) => const SizedBox(
            width: 400,
            height: 400,
            child: ColoredBox(color: Colors.teal),
          ),
          canDownload: true,
        ),
        FullscreenMediaItem(
          id: 11,
          title: '#11',
          kind: FullscreenMediaKind.image,
          imageBuilder: (_) => const SizedBox(
            width: 400,
            height: 400,
            child: ColoredBox(color: Colors.indigo),
          ),
          canDownload: true,
        ),
        FullscreenMediaItem(
          id: 12,
          title: '#12',
          kind: FullscreenMediaKind.video,
          duration: 30.0,
          thumbnailBuilder: (_) => const SizedBox(
            width: 400,
            height: 225,
            child: ColoredBox(color: Colors.deepPurple),
          ),
          canDownload: true,
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () async {
                    returnedIndex = await Navigator.of(context).push<int>(
                      MaterialPageRoute<int>(
                        builder: (_) => FullscreenImageViewer.gallery(
                          items: items,
                          initialIndex: 0,
                          onPageChanged: visitedIndices.add,
                        ),
                      ),
                    );
                  },
                  child: const Text('Open Gallery'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Gallery'));
      await tester.pumpAndSettle();
      expect(find.byType(FullscreenImageViewer), findsOneWidget);
      expect(find.text('#10'), findsOneWidget);
      expect(find.text('1 / 3'), findsOneWidget);

      PageView currentPageView() => tester.widget<PageView>(
        find.byKey(const ValueKey('fullscreen_gallery_page_view')),
      );
      expect(
        currentPageView().physics,
        isNot(isA<NeverScrollableScrollPhysics>()),
      );

      // Double-tap to zoom in -> PageView swipe physics must lock so panning
      // while zoomed never swipes to the next post.
      final center = tester.getCenter(
        find.byKey(const ValueKey('fullscreen_zoom_surface')),
      );
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(center);
      await tester.pumpAndSettle();

      expect(currentPageView().physics, isA<NeverScrollableScrollPhysics>());
      await tester.dragFrom(center, const Offset(-320, 0));
      await tester.pumpAndSettle();
      expect(find.text('#10'), findsOneWidget);
      expect(find.text('1 / 3'), findsOneWidget);

      // Double-tap again to zoom back to 1.0x -> PageView swipe unlocks.
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(center);
      await tester.pumpAndSettle();
      expect(
        currentPageView().physics,
        isNot(isA<NeverScrollableScrollPhysics>()),
      );

      // Swipe to #11 (index 1).
      await tester.drag(
        find.byKey(const ValueKey('fullscreen_gallery_page_view')),
        const Offset(-450, 0),
      );
      await tester.pumpAndSettle();
      expect(find.text('#11'), findsOneWidget);
      expect(find.text('2 / 3'), findsOneWidget);

      // Swipe to video #12 (index 2) -> renders graceful video card.
      await tester.drag(
        find.byKey(const ValueKey('fullscreen_gallery_page_view')),
        const Offset(-450, 0),
      );
      await tester.pumpAndSettle();
      expect(find.text('#12'), findsOneWidget);
      expect(find.text('3 / 3'), findsOneWidget);
      expect(find.text('Video · 0:30'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('fullscreen_non_still_return_button')),
        findsOneWidget,
      );
      expect(visitedIndices, [1, 2]);
      expect(tester.takeException(), isNull);

      // Tap return-to-post button -> closes fullscreen and returns index 2.
      await tester.tap(
        find.byKey(const ValueKey('fullscreen_non_still_return_button')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(FullscreenImageViewer), findsNothing);
      expect(returnedIndex, 2);
    },
  );

  testWidgets(
    'FullscreenImageViewer.gallery handles SWF/unavailable items and renders cleanly across {Light, Dark, AMOLED} x 320x568 @ 2.0x',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final items = <FullscreenMediaItem>[
        const FullscreenMediaItem(
          id: 21,
          title: '#21',
          kind: FullscreenMediaKind.swf,
        ),
        const FullscreenMediaItem(
          id: 22,
          title: '#22',
          kind: FullscreenMediaKind.unavailable,
        ),
      ];

      final themes = [
        buildAppTheme(brightness: Brightness.light),
        buildAppTheme(brightness: Brightness.dark),
        buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
      ];

      for (final theme in themes) {
        int? returned;
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2.0)),
              child: child!,
            ),
            home: Builder(
              builder: (context) => Scaffold(
                body: FilledButton(
                  onPressed: () async {
                    returned = await Navigator.of(context).push<int>(
                      MaterialPageRoute<int>(
                        builder: (_) => FullscreenImageViewer.gallery(
                          items: items,
                          initialIndex: 0,
                        ),
                      ),
                    );
                  },
                  child: const Text('Launch'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Launch'));
        await tester.pumpAndSettle();
        expect(find.text('Flash (.swf) post'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.drag(
          find.byKey(const ValueKey('fullscreen_gallery_page_view')),
          const Offset(-280, 0),
        );
        await tester.pumpAndSettle();
        expect(find.text('Media unavailable'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.byTooltip('Close fullscreen'));
        await tester.pumpAndSettle();
        expect(returned, 1);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'PostMediaView hides notes by default, pins >=44x44 top-left notes button, and toggles notes overlay across themes at 320x568 @ 2.0x',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final sampleNotes = [
        PostNoteItem(
          id: 101,
          postId: 10,
          x: 100,
          y: 100,
          width: 240,
          height: 120,
          body: 'First translated line',
          isActive: true,
          version: 1,
        ),
        PostNoteItem(
          id: 102,
          postId: 10,
          x: 400,
          y: 260,
          width: 220,
          height: 100,
          body: 'Second translated line',
          isActive: true,
          version: 1,
        ),
      ];

      // Without notes -> button is absent.
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: Scaffold(
            body: PostMediaView(
              summary: _summary(id: 10, ext: 'png'),
              detail: null,
              resolution: ImageResolution.sample,
              isActive: true,
              canStartMinimizeDismiss: () => true,
              onMinimizeDismiss: () {},
              onDownload: () {},
              onOpenInBrowser: () {},
              notes: const [],
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('post_image_notes_button')),
        findsNothing,
      );

      final themes = [
        buildAppTheme(brightness: Brightness.light),
        buildAppTheme(brightness: Brightness.dark),
        buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
      ];

      for (final theme in themes) {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2.0)),
              child: child!,
            ),
            home: Scaffold(
              body: PostMediaView(
                summary: _summary(id: 10, ext: 'png'),
                detail: null,
                resolution: ImageResolution.sample,
                isActive: true,
                canStartMinimizeDismiss: () => true,
                onMinimizeDismiss: () {},
                onDownload: () {},
                onOpenInBrowser: () {},
                notes: sampleNotes,
              ),
            ),
          ),
        );
        await tester.pump();

        // Notes are hidden by default.
        expect(find.byKey(const ValueKey('post_note_box_101')), findsNothing);
        expect(find.byKey(const ValueKey('post_note_box_102')), findsNothing);

        final notesBtn = find.byKey(const ValueKey('post_image_notes_button'));
        expect(notesBtn, findsOneWidget);
        expect(find.byTooltip('Show notes'), findsOneWidget);
        expect(find.byIcon(Icons.sticky_note_2_outlined), findsOneWidget);
        final btnSize = tester.getSize(notesBtn);
        expect(btnSize.width, greaterThanOrEqualTo(44.0));
        expect(btnSize.height, greaterThanOrEqualTo(44.0));

        // Positioned near top-left of media stage.
        final stageTopLeft = tester.getTopLeft(find.byType(PostMediaView));
        final btnTopLeft = tester.getTopLeft(notesBtn);
        expect(btnTopLeft.dx - stageTopLeft.dx, closeTo(8.0, 2.0));
        expect(btnTopLeft.dy - stageTopLeft.dy, closeTo(8.0, 2.0));
        expect(tester.takeException(), isNull);

        // Tap shows notes and does not open fullscreen.
        await tester.tap(notesBtn);
        await tester.pumpAndSettle();
        expect(find.byType(FullscreenImageViewer), findsNothing);
        expect(find.byKey(const ValueKey('post_note_box_101')), findsOneWidget);
        expect(find.byKey(const ValueKey('post_note_box_102')), findsOneWidget);
        expect(find.byTooltip('Hide notes'), findsOneWidget);
        expect(find.byIcon(Icons.sticky_note_2_rounded), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Tap again hides notes.
        await tester.tap(notesBtn);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('post_note_box_101')), findsNothing);
        expect(find.byTooltip('Show notes'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    },
  );
}

class _TrackedVideoPlaceholder extends StatefulWidget {
  const _TrackedVideoPlaceholder({
    required this.onInit,
    required this.onDispose,
  });

  final VoidCallback onInit;
  final VoidCallback onDispose;

  @override
  State<_TrackedVideoPlaceholder> createState() =>
      _TrackedVideoPlaceholderState();
}

class _TrackedVideoPlaceholderState extends State<_TrackedVideoPlaceholder> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox(height: 180);
}
