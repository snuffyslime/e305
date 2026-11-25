import 'dart:async';

import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/post_viewer/post_video_player.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:flutter/foundation.dart';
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
  _FakeMediaKitPlayer();

  final _FakeMediaKitStream _stream = _FakeMediaKitStream();
  final List<double> volumeCalls = <double>[];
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
  Future<void> open(Playable playable, {bool play = true}) async {
    opened = true;
    _state = _state.copyWith(playing: play, buffering: false);
    _stream.bufferingCtrl.add(false);
    _stream.playingCtrl.add(play);
    _stream.durationCtrl.add(const Duration(minutes: 3, seconds: 11));
    _stream.positionCtrl.add(const Duration(seconds: 2));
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
}
