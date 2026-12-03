import 'dart:async';

import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/post_viewer/post_video_player.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

class _FakeVideoPlayerController extends ValueNotifier<VideoPlayerValue>
    with Fake
    implements VideoPlayerController {
  _FakeVideoPlayerController()
    : super(
        const VideoPlayerValue(
          duration: Duration(minutes: 3, seconds: 11),
          size: Size(1280, 720),
          isInitialized: false,
        ),
      );

  final List<double> volumeCalls = <double>[];
  final List<bool> loopingCalls = <bool>[];
  final List<double> speedCalls = <double>[];
  bool playCalled = false;
  bool disposed = false;

  @override
  Future<void> initialize() async {
    value = value.copyWith(
      isInitialized: true,
      isBuffering: false,
      position: const Duration(seconds: 2),
      duration: const Duration(minutes: 3, seconds: 11),
      size: const Size(1280, 720),
    );
  }

  @override
  Future<void> setLooping(bool looping) async {
    loopingCalls.add(looping);
    value = value.copyWith(isLooping: looping);
  }

  @override
  Future<void> setVolume(double volume) async {
    volumeCalls.add(volume);
    value = value.copyWith(volume: volume);
  }

  @override
  Future<void> setPlaybackSpeed(double speed) async {
    speedCalls.add(speed);
    value = value.copyWith(playbackSpeed: speed);
  }

  @override
  Future<void> play() async {
    playCalled = true;
    value = value.copyWith(isPlaying: true, isBuffering: false);
  }

  @override
  Future<void> pause() async {
    value = value.copyWith(isPlaying: false);
  }

  @override
  Future<void> seekTo(Duration position) async {
    value = value.copyWith(position: position);
  }

  @override
  Future<void> dispose() async {
    if (disposed) return;
    disposed = true;
    super.dispose();
  }
}

class _FakeMediaKitStream with Fake implements PlayerStream {
  final StreamController<bool> playingCtrl = StreamController<bool>.broadcast();
  final StreamController<bool> bufferingCtrl =
      StreamController<bool>.broadcast();
  final StreamController<Duration> positionCtrl =
      StreamController<Duration>.broadcast();
  final StreamController<Duration> durationCtrl =
      StreamController<Duration>.broadcast();
  final StreamController<String> errorCtrl =
      StreamController<String>.broadcast();

  @override
  Stream<bool> get playing => playingCtrl.stream;

  @override
  Stream<bool> get buffering => bufferingCtrl.stream;

  @override
  Stream<Duration> get position => positionCtrl.stream;

  @override
  Stream<Duration> get duration => durationCtrl.stream;

  @override
  Stream<String> get error => errorCtrl.stream;

  Future<void> close() async {
    await playingCtrl.close();
    await bufferingCtrl.close();
    await positionCtrl.close();
    await durationCtrl.close();
    await errorCtrl.close();
  }
}

class _FakeMediaKitPlayer with Fake implements Player {
  _FakeMediaKitPlayer({this.delayDuration = false});

  final bool delayDuration;

  final _FakeMediaKitStream _stream = _FakeMediaKitStream();
  final List<double> volumeCalls = <double>[];
  final List<double> rateCalls = <double>[];
  final List<PlaylistMode> playlistModeCalls = <PlaylistMode>[];
  bool opened = false;
  bool disposed = false;

  PlayerState _state = const PlayerState(
    playing: true,
    buffering: false,
    position: Duration(seconds: 2),
    duration: Duration(minutes: 3, seconds: 11),
    width: 1280,
    height: 720,
  );

  @override
  PlayerState get state => _state;

  @override
  PlayerStream get stream => _stream;

  @override
  Future<void> setPlaylistMode(PlaylistMode playlistMode) async {
    playlistModeCalls.add(playlistMode);
  }

  @override
  Future<void> setVolume(double volume) async {
    volumeCalls.add(volume);
    _state = _state.copyWith(volume: volume);
  }

  @override
  Future<void> setRate(double rate) async {
    rateCalls.add(rate);
    _state = _state.copyWith(rate: rate);
  }

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    opened = true;
    _state = _state.copyWith(
      playing: play,
      buffering: false,
      duration: delayDuration ? Duration.zero : _state.duration,
    );
    _stream.bufferingCtrl.add(false);
    _stream.playingCtrl.add(play);
    if (!delayDuration) publishDuration();
    _stream.positionCtrl.add(const Duration(seconds: 2));
  }

  void publishDuration() {
    const duration = Duration(minutes: 3, seconds: 11);
    _state = _state.copyWith(duration: duration);
    _stream.durationCtrl.add(duration);
  }

  @override
  Future<void> play() async {
    _state = _state.copyWith(playing: true);
    _stream.playingCtrl.add(true);
  }

  @override
  Future<void> playOrPause() async {
    final next = !_state.playing;
    _state = _state.copyWith(playing: next);
    _stream.playingCtrl.add(next);
  }

  @override
  Future<void> pause() async {
    _state = _state.copyWith(playing: false);
    _stream.playingCtrl.add(false);
  }

  @override
  Future<void> seek(Duration duration) async {
    _state = _state.copyWith(position: duration);
    _stream.positionCtrl.add(duration);
  }

  @override
  Future<void> dispose() async {
    if (disposed) return;
    disposed = true;
    await _stream.close();
  }
}

void main() {
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    VideoPlaybackPreferences.onPreferenceChanged = null;
    VideoPlaybackPreferences.isMuted = true;
  });

  group('Video scrubber bar layout', () {
    testWidgets(
      'Slider spans full available width between timestamps and action toggles on 412dp phone (inline & fullscreen)',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        for (final isFullscreen in [false, true]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(brightness: Brightness.dark),
              home: Scaffold(
                body: Center(
                  child: SizedBox(
                    width: 412,
                    height: isFullscreen ? 915 : 260,
                    child: ExpressiveVideoControlsOverlay(
                      isPlaying: false,
                      isBuffering: false,
                      isMuted: true,
                      isLooping: true,
                      isFullscreen: isFullscreen,
                      position: const Duration(seconds: 2),
                      duration: const Duration(minutes: 3, seconds: 11),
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
          );
          await tester.pump();

          final sliderRect = tester.getRect(
            find.byKey(const ValueKey('video_expressive_slider')),
          );
          final elapsedRect = tester.getRect(find.text('0:02'));
          final durationRect = tester.getRect(find.text('3:11'));
          final muteRect = tester.getRect(
            find.byKey(const ValueKey('video_mute_button')),
          );

          // Scrubber bar must stretch wide across the dock, never squished to ~60dp.
          expect(
            sliderRect.width,
            greaterThan(140),
            reason:
                'Expected wide slider (isFullscreen=$isFullscreen), got ${sliderRect.width}',
          );
          // Elapsed timestamp sits to the left of slider, duration to its right.
          expect(elapsedRect.right, lessThanOrEqualTo(sliderRect.left + 1));
          expect(durationRect.left, greaterThanOrEqualTo(sliderRect.right - 1));
          // No huge empty gap between duration timestamp and the mute button.
          expect(
            muteRect.left - durationRect.right,
            lessThanOrEqualTo(16),
            reason:
                'Unexpected gap before right-side buttons (isFullscreen=$isFullscreen)',
          );
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'ExpressiveVideoControlsOverlay has zero overflow and wide scrubber across Light/Dark/AMOLED at 320x568 @ 1.0x & 2.0x',
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final themes = <(String, ThemeData)>[
          ('Light', buildAppTheme(brightness: Brightness.light)),
          ('Dark', buildAppTheme(brightness: Brightness.dark)),
          (
            'AMOLED',
            buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
          ),
        ];

        for (final (themeName, theme) in themes) {
          for (final textScale in [1.0, 2.0]) {
            for (final isFullscreen in [false, true]) {
              await tester.pumpWidget(
                MaterialApp(
                  theme: theme,
                  home: MediaQuery(
                    data: MediaQueryData(
                      size: const Size(320, 568),
                      textScaler: TextScaler.linear(textScale),
                    ),
                    child: Scaffold(
                      body: SizedBox(
                        width: 320,
                        height: isFullscreen ? 568 : 220,
                        child: ExpressiveVideoControlsOverlay(
                          isPlaying: false,
                          isBuffering: false,
                          isMuted: true,
                          isLooping: true,
                          isFullscreen: isFullscreen,
                          position: const Duration(seconds: 2),
                          duration: const Duration(minutes: 3, seconds: 11),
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
              );
              await tester.pump();
              expect(
                tester.takeException(),
                isNull,
                reason:
                    'Overflow on $themeName @ ${textScale}x (fullscreen=$isFullscreen)',
              );
              final sliderRect = tester.getRect(
                find.byKey(const ValueKey('video_expressive_slider')),
              );
              expect(
                sliderRect.width,
                greaterThan(70),
                reason:
                    'Slider squished on $themeName @ ${textScale}x (fullscreen=$isFullscreen): ${sliderRect.width}',
              );
            }
          }
        }
      },
    );
  });

  group('Persisted video mute across engines, fullscreen, and restarts', () {
    testWidgets(
      'Android native PostVideoPlayer defaults to muted on fresh install, persists toggles across fullscreen & restarts',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final repo = SettingsRepository(prefs);
        await repo.load();

        expect(repo.settings.videoMuted, isTrue);
        expect(VideoPlaybackPreferences.isMuted, isTrue);

        final createdControllers = <_FakeVideoPlayerController>[];

        Widget buildPlayer(String url) {
          return MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: Scaffold(
              body: SizedBox(
                width: 412,
                height: 260,
                child: PostVideoPlayer(
                  key: ValueKey(url),
                  config: PostVideoPlayerConfig(
                    url: url,
                    posterUrl: null,
                    isActive: true,
                    autoRotateWidescreenVideos: false,
                  ),
                  nativeControllerFactory: (uri, headers) {
                    final fake = _FakeVideoPlayerController();
                    createdControllers.add(fake);
                    return fake;
                  },
                  nativeSurfaceBuilder: (_) => const ColoredBox(
                    key: ValueKey('fake_native_video_surface'),
                    color: Colors.black,
                  ),
                ),
              ),
            ),
          );
        }

        await tester.pumpWidget(buildPlayer('https://static1.e621.net/1.mp4'));
        await tester.pump();
        await tester.pump();

        expect(createdControllers, hasLength(1));
        final first = createdControllers.single;
        expect(first.volumeCalls, [0.0]);
        expect(find.byIcon(Icons.volume_off_rounded), findsOneWidget);

        // Unmute inline -> sets volume 1.0 and persists videoMuted=false.
        await tester.tap(find.byKey(const ValueKey('video_mute_button')));
        await tester.pump();
        expect(first.volumeCalls.last, 1.0);
        expect(VideoPlaybackPreferences.isMuted, isFalse);
        expect(repo.settings.videoMuted, isFalse);
        expect(find.byIcon(Icons.volume_up_rounded), findsOneWidget);

        // Enter fullscreen -> starts unmuted, toggle back to muted inside fullscreen.
        await tester.tap(find.byKey(const ValueKey('video_fullscreen_button')));
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.volume_up_rounded), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('video_mute_button')));
        await tester.pump();
        expect(first.volumeCalls.last, 0.0);
        expect(VideoPlaybackPreferences.isMuted, isTrue);
        expect(repo.settings.videoMuted, isTrue);

        // Exit fullscreen -> inline player stays muted.
        await tester.tap(find.byKey(const ValueKey('video_fullscreen_button')));
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.volume_off_rounded), findsOneWidget);

        // Unmute again, simulate app restart with a fresh SettingsRepository,
        // and open a second video post -> starts unmuted automatically!
        await tester.tap(find.byKey(const ValueKey('video_mute_button')));
        await tester.pump();
        expect(repo.settings.videoMuted, isFalse);

        repo.dispose();
        VideoPlaybackPreferences.isMuted = true; // Simulate cold start reset.
        final restartedRepo = SettingsRepository(prefs);
        addTearDown(restartedRepo.dispose);
        await restartedRepo.load();
        expect(restartedRepo.settings.videoMuted, isFalse);
        expect(VideoPlaybackPreferences.isMuted, isFalse);

        await tester.pumpWidget(buildPlayer('https://static1.e621.net/2.mp4'));
        await tester.pump();
        await tester.pump();

        expect(createdControllers, hasLength(2));
        expect(createdControllers.last.volumeCalls, [1.0]);
        expect(find.byIcon(Icons.volume_up_rounded), findsOneWidget);

        // Unmount before timers / tearDown.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        debugDefaultTargetPlatformOverride = null;
      },
    );

    testWidgets(
      'media_kit PostVideoPlayer defaults to muted on fresh install, persists toggles across fullscreen & next posts',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final repo = SettingsRepository(prefs);
        addTearDown(repo.dispose);
        await repo.load();

        final createdPlayers = <_FakeMediaKitPlayer>[];

        Widget buildPlayer(String url) {
          return MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: Scaffold(
              body: SizedBox(
                width: 412,
                height: 260,
                child: PostVideoPlayer(
                  key: ValueKey(url),
                  config: PostVideoPlayerConfig(
                    url: url,
                    posterUrl: null,
                    isActive: true,
                    autoRotateWidescreenVideos: false,
                  ),
                  mediaKitPlayerFactory: () {
                    final fake = _FakeMediaKitPlayer();
                    createdPlayers.add(fake);
                    return fake;
                  },
                  mediaKitSurfaceBuilder: (_) => const ColoredBox(
                    key: ValueKey('fake_mk_video_surface'),
                    color: Colors.black,
                  ),
                ),
              ),
            ),
          );
        }

        await tester.pumpWidget(buildPlayer('https://static1.e621.net/10.webm'));
        await tester.pump();
        await tester.pump();

        expect(createdPlayers, hasLength(1));
        final first = createdPlayers.single;
        expect(first.volumeCalls, [0.0]);
        expect(find.byIcon(Icons.volume_off_rounded), findsOneWidget);

        // Unmute inline -> volume 100 and persisted.
        await tester.tap(find.byKey(const ValueKey('video_mute_button')));
        await tester.pump();
        expect(first.volumeCalls.last, 100.0);
        expect(repo.settings.videoMuted, isFalse);

        // Open fullscreen -> starts unmuted, toggle mute -> volume 0 and persisted.
        await tester.tap(find.byKey(const ValueKey('video_fullscreen_button')));
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.volume_up_rounded), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('video_mute_button')));
        await tester.pump();
        expect(first.volumeCalls.last, 0.0);
        expect(repo.settings.videoMuted, isTrue);

        // Close fullscreen -> stays muted.
        await tester.tap(find.byKey(const ValueKey('video_fullscreen_button')));
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.volume_off_rounded), findsOneWidget);

        // Unmute and move to a new video post -> new player starts unmuted!
        await tester.tap(find.byKey(const ValueKey('video_mute_button')));
        await tester.pump();
        expect(repo.settings.videoMuted, isFalse);

        await tester.pumpWidget(buildPlayer('https://static1.e621.net/11.webm'));
        await tester.pump();
        await tester.pump();

        expect(createdPlayers, hasLength(2));
        expect(createdPlayers.last.volumeCalls, [100.0]);
        expect(find.byIcon(Icons.volume_up_rounded), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        debugDefaultTargetPlatformOverride = null;
      },
    );
  });

  testWidgets('MediaKit waits for remote metadata before resuming', (tester) async {
    final player = _FakeMediaKitPlayer(delayDuration: true);
    final resume = PostVideoResumePosition()
      ..remember(const Duration(seconds: 45), const Duration(minutes: 3), completed: false);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PostVideoPlayer(
          config: PostVideoPlayerConfig(
            url: 'https://example.invalid/synthetic.mp4',
            posterUrl: null,
            isActive: true,
            resumePosition: resume,
          ),
          mediaKitPlayerFactory: () => player,
          mediaKitSurfaceBuilder: (_) => const ColoredBox(color: Colors.black),
        ),
      ),
    ));
    await tester.pump();
    expect(player.opened, isTrue);
    expect(player.state.playing, isFalse);

    player.publishDuration();
    await tester.pumpAndSettle();
    expect(player.state.position, const Duration(seconds: 45));
    expect(player.state.playing, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets(
    'Video activation resumes remembered position and restarts completed clips',
    (tester) async {
      final resume = PostVideoResumePosition();
      final native = <_FakeVideoPlayerController>[];
      final desktop = <_FakeMediaKitPlayer>[];
      const surface = ColoredBox(color: Colors.black);

      Future<void> show(bool active) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: PostVideoPlayer(
                config: PostVideoPlayerConfig(
                  url: 'https://example.invalid/synthetic.mp4',
                  posterUrl: null,
                  isActive: active,
                  resumePosition: resume,
                ),
                nativeControllerFactory: (_, _) {
                  final controller = _FakeVideoPlayerController();
                  native.add(controller);
                  return controller;
                },
                nativeSurfaceBuilder: (_) => surface,
                mediaKitPlayerFactory: () {
                  final player = _FakeMediaKitPlayer();
                  desktop.add(player);
                  return player;
                },
                mediaKitSurfaceBuilder: (_) => surface,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      final runsNative = defaultTargetPlatform == TargetPlatform.android;
      Duration position() => runsNative
          ? native.last.value.position
          : desktop.last.state.position;
      Future<void> seek(Duration target) => runsNative
          ? native.last.seekTo(target)
          : desktop.last.seek(target);

      await show(true);
      const saved = Duration(seconds: 41);
      await seek(saved);
      await show(false);
      await show(true);
      expect(position(), saved);
      expect(
        runsNative ? native.last.value.isPlaying : desktop.last.state.playing,
        isTrue,
      );

      await seek(const Duration(minutes: 3, seconds: 11));
      await show(false);
      await show(true);
      expect(position(), const Duration(seconds: 2));
      await show(false);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.linux,
    }),
  );

  testWidgets(
    'Fullscreen controls auto-hide during ongoing playback',
    (tester) async {
      const surface = ColoredBox(color: Colors.black);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PostVideoPlayer(
              config: const PostVideoPlayerConfig(
                url: 'https://example.invalid/synthetic.mp4',
                posterUrl: null,
                isActive: true,
              ),
              nativeControllerFactory: (_, _) => _FakeVideoPlayerController(),
              nativeSurfaceBuilder: (_) => surface,
              mediaKitPlayerFactory: _FakeMediaKitPlayer.new,
              mediaKitSurfaceBuilder: (_) => surface,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final fullscreenButton = find.byKey(
        const ValueKey('video_fullscreen_button'),
      );
      await tester.tap(fullscreenButton);
      await tester.pumpAndSettle();

      final fullscreen = find.byWidgetPredicate(
        (widget) =>
            widget is ExpressiveVideoControlsOverlay && widget.isFullscreen,
      );
      expect(fullscreen, findsOneWidget);
      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
      expect(fullscreenButton, findsOneWidget);

      await tester.pump(const Duration(seconds: 3));
      expect(fullscreenButton, findsNothing);
      expect(fullscreen, findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('video_gesture_surface')));
      await tester.pumpAndSettle();
      expect(fullscreenButton, findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('video_play_pause_button')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));
      expect(fullscreenButton, findsOneWidget);
      expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.linux,
    }),
  );

  group('YouTube-style video long-press fast-forward', () {
    testWidgets(
      'ExpressiveVideoControlsOverlay shows top-center speed pill while held, restores 1.0x on release/dispose, and never conflicts with tap/double-tap/swipe',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final speeds = <double>[];
        final seeks = <Duration>[];
        var maximized = false;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 412,
                  height: 260,
                  child: ExpressiveVideoControlsOverlay(
                    isPlaying: false,
                    isBuffering: false,
                    isMuted: true,
                    isLooping: true,
                    isFullscreen: false,
                    longPressSpeed: 2.5,
                    onPlaybackSpeedChanged: speeds.add,
                    position: const Duration(seconds: 10),
                    duration: const Duration(minutes: 2),
                    onTogglePlayPause: () {},
                    onSeekTo: (_) {},
                    onSeekRelative: seeks.add,
                    onToggleMute: () {},
                    onToggleLoop: () {},
                    onMaximize: () => maximized = true,
                    child: const ColoredBox(color: Colors.black),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        final surface = find.byKey(const ValueKey('video_gesture_surface'));
        final surfaceRect = tester.getRect(surface);
        // Pick an empty point on the video surface away from center buttons & bottom dock.
        final holdPoint = Offset(surfaceRect.left + 40, surfaceRect.top + 40);

        // 1. Long-press & hold -> activates 2.5x and shows top-center HUD pill.
        final hold = await tester.startGesture(holdPoint);
        await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
        expect(speeds, [2.5]);
        expect(find.byKey(const ValueKey('video_speed_hud_pill')), findsOneWidget);
        expect(find.text('2.5×'), findsOneWidget);

        // 2. Pointer up -> immediately restores 1.0x and hides HUD pill.
        await hold.up();
        await tester.pump();
        expect(speeds, [2.5, 1.0]);
        expect(find.byKey(const ValueKey('video_speed_hud_pill')), findsNothing);

        // 3. Single tap toggles controls without touching playback speed.
        speeds.clear();
        expect(find.byKey(const ValueKey('video_expressive_dock')), findsOneWidget);
        await tester.tapAt(holdPoint);
        await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 50));
        expect(find.byKey(const ValueKey('video_expressive_dock')), findsNothing);
        expect(speeds, isEmpty);

        // 4. Double-tap right half seeks +5s without touching playback speed.
        final rightTap = Offset(surfaceRect.right - 40, surfaceRect.top + 40);
        await tester.tapAt(rightTap);
        await tester.pump(kDoubleTapMinTime + const Duration(milliseconds: 20));
        await tester.tapAt(rightTap);
        await tester.pump();
        expect(seeks, [const Duration(seconds: 5)]);
        expect(speeds, isEmpty);
        await tester.pump(const Duration(milliseconds: 700));

        // 5. Vertical swipe up maximizes without triggering speedup.
        await tester.flingFrom(holdPoint, const Offset(0, -140), 700);
        await tester.pump();
        expect(maximized, isTrue);
        expect(speeds, isEmpty);

        // 6. Disposing while long-press is held ALWAYS restores 1.0x.
        final stuckHold = await tester.startGesture(holdPoint);
        await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
        expect(speeds, [2.5]);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(speeds, [2.5, 1.0]);
        await stuckHold.cancel();
      },
    );

    testWidgets(
      'Speed HUD pill renders with zero overflow across Light/Dark/AMOLED at 320x568 @ 2.0x (inline & fullscreen)',
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final themes = <(String, ThemeData)>[
          ('Light', buildAppTheme(brightness: Brightness.light)),
          ('Dark', buildAppTheme(brightness: Brightness.dark)),
          (
            'AMOLED',
            buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
          ),
        ];

        for (final (themeName, theme) in themes) {
          for (final isFullscreen in [false, true]) {
            await tester.pumpWidget(
              MaterialApp(
                theme: theme,
                home: MediaQuery(
                  data: const MediaQueryData(
                    size: Size(320, 568),
                    textScaler: TextScaler.linear(2.0),
                  ),
                  child: Scaffold(
                    body: SizedBox(
                      width: 320,
                      height: isFullscreen ? 568 : 220,
                      child: ExpressiveVideoControlsOverlay(
                        isPlaying: false,
                        isBuffering: false,
                        isMuted: true,
                        isLooping: true,
                        isFullscreen: isFullscreen,
                        longPressSpeed: 2.5,
                        position: const Duration(seconds: 2),
                        duration: const Duration(minutes: 3, seconds: 11),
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
            );
            await tester.pump();

            final surfaceRect = tester.getRect(
              find.byKey(const ValueKey('video_gesture_surface')),
            );
            final hold = await tester.startGesture(
              Offset(surfaceRect.right - 24, surfaceRect.top + 32),
            );
            await tester.pump(
              kLongPressTimeout + const Duration(milliseconds: 50),
            );
            expect(
              find.byKey(const ValueKey('video_speed_hud_pill')),
              findsOneWidget,
            );
            expect(
              tester.takeException(),
              isNull,
              reason:
                  'Speed HUD overflow on $themeName @ 2.0x (fullscreen=$isFullscreen)',
            );
            await hold.up();
            await tester.pump();
          }
        }
      },
    );

    testWidgets(
      'Android native PostVideoPlayer applies setPlaybackSpeed on long-press and restores 1.0x on release (inline & fullscreen)',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        final created = <_FakeVideoPlayerController>[];

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: Scaffold(
              body: SizedBox(
                width: 412,
                height: 260,
                child: PostVideoPlayer(
                  config: const PostVideoPlayerConfig(
                    url: 'https://static1.e621.net/speed_native.mp4',
                    posterUrl: null,
                    isActive: true,
                    autoRotateWidescreenVideos: false,
                    videoLongPressSpeed: 2.5,
                  ),
                  nativeControllerFactory: (uri, headers) {
                    final fake = _FakeVideoPlayerController();
                    created.add(fake);
                    return fake;
                  },
                  nativeSurfaceBuilder: (_) => const ColoredBox(
                    color: Colors.black,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        final controller = created.single;
        final inlineRect = tester.getRect(
          find.byKey(const ValueKey('video_gesture_surface')),
        );
        final inlineHold = await tester.startGesture(
          Offset(inlineRect.left + 40, inlineRect.top + 40),
        );
        await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
        expect(controller.speedCalls, [2.5]);
        expect(find.byKey(const ValueKey('video_speed_hud_pill')), findsOneWidget);
        await inlineHold.up();
        await tester.pump();
        expect(controller.speedCalls, [2.5, 1.0]);

        // Enter fullscreen and test long-press speed there too.
        controller.speedCalls.clear();
        await tester.tap(find.byKey(const ValueKey('video_fullscreen_button')));
        await tester.pumpAndSettle();

        final fsRect = tester.getRect(
          find.byKey(const ValueKey('video_gesture_surface')),
        );
        final fsHold = await tester.startGesture(
          Offset(fsRect.right - 40, fsRect.top + 80),
        );
        await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
        expect(controller.speedCalls, [2.5]);
        expect(find.byKey(const ValueKey('video_speed_hud_pill')), findsOneWidget);
        await fsHold.up();
        await tester.pump();
        expect(controller.speedCalls, [2.5, 1.0]);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        debugDefaultTargetPlatformOverride = null;
      },
    );

    testWidgets(
      'media_kit PostVideoPlayer applies setRate on long-press and restores 1.0x on release (inline & fullscreen)',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        final created = <_FakeMediaKitPlayer>[];

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: Scaffold(
              body: SizedBox(
                width: 412,
                height: 260,
                child: PostVideoPlayer(
                  config: const PostVideoPlayerConfig(
                    url: 'https://static1.e621.net/speed_mk.webm',
                    posterUrl: null,
                    isActive: true,
                    autoRotateWidescreenVideos: false,
                    videoLongPressSpeed: 3.0,
                  ),
                  mediaKitPlayerFactory: () {
                    final fake = _FakeMediaKitPlayer();
                    created.add(fake);
                    return fake;
                  },
                  mediaKitSurfaceBuilder: (_) => const ColoredBox(
                    color: Colors.black,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        final player = created.single;
        final inlineRect = tester.getRect(
          find.byKey(const ValueKey('video_gesture_surface')),
        );
        final inlineHold = await tester.startGesture(
          Offset(inlineRect.left + 40, inlineRect.top + 40),
        );
        await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
        expect(player.rateCalls, [3.0]);
        expect(find.text('3×'), findsOneWidget);
        await inlineHold.up();
        await tester.pump();
        expect(player.rateCalls, [3.0, 1.0]);

        // Enter fullscreen and test long-press speed there too.
        player.rateCalls.clear();
        await tester.tap(find.byKey(const ValueKey('video_fullscreen_button')));
        await tester.pumpAndSettle();

        final fsRect = tester.getRect(
          find.byKey(const ValueKey('video_gesture_surface')),
        );
        final fsHold = await tester.startGesture(
          Offset(fsRect.right - 40, fsRect.top + 80),
        );
        await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
        expect(player.rateCalls, [3.0]);
        expect(find.text('3×'), findsOneWidget);
        await fsHold.up();
        await tester.pump();
        expect(player.rateCalls, [3.0, 1.0]);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        debugDefaultTargetPlatformOverride = null;
      },
    );
  });
}
