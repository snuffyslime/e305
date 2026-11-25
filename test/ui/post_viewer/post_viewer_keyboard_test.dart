import 'dart:async';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/posts/post_downloader.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/posts/post_view_cache.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/data/social/post_comments_api.dart';
import 'package:e305/ui/keyboard/app_keyboard_shortcuts.dart';
import 'package:e305/ui/post_viewer/fullscreen_image_viewer.dart';
import 'package:e305/ui/post_viewer/post_video_player.dart';
import 'package:e305/ui/post_viewer/post_viewer_screen.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

class _StubKeyboardViewerApi extends E621ApiClient {
  _StubKeyboardViewerApi(this.details, {this.notesByPostId = const {}})
    : super(
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        retryDelay: Duration.zero,
      );

  final Map<int, PostDetail> details;
  final Map<int, List<Map<String, dynamic>>> notesByPostId;

  final List<({int postId, int score, bool noUnvote})> voteCalls = [];
  final List<int> addFavoriteCalls = [];
  final List<int> removeFavoriteCalls = [];
  final Map<int, int> _votesByPost = {};
  final Set<int> _favPosts = {};

  @override
  Future<PostDetail> fetchPostDetail({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async {
    return details[postId]!;
  }

  @override
  Future<List<PostSummary>> fetchPostsByIds({
    required SiteAccount account,
    required List<int> ids,
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<String?> fetchUsername({
    required SiteAccount account,
    required int userId,
    CancelToken? cancelToken,
  }) async => 'uploader_$userId';

  @override
  Future<PostVoteResult> votePost({
    required SiteAccount account,
    required int postId,
    required int score,
    bool noUnvote = false,
    CancelToken? cancelToken,
  }) async {
    voteCalls.add((postId: postId, score: score, noUnvote: noUnvote));
    final current = _votesByPost[postId] ?? details[postId]?.ourScore ?? 0;
    final nextVote = (!noUnvote && current == score) ? 0 : score;
    _votesByPost[postId] = nextVote;
    final baseScore = details[postId]?.scoreTotal ?? 100;
    final nextScore = baseScore + nextVote;
    return PostVoteResult(
      score: nextScore,
      up: nextScore + 1,
      down: -1,
      ourScore: nextVote,
    );
  }

  @override
  Future<PostDetail?> addFavorite({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async {
    addFavoriteCalls.add(postId);
    _favPosts.add(postId);
    final base = details[postId]!;
    return base.copyWith(favCount: base.favCount + 1, isFavorited: true);
  }

  @override
  Future<void> removeFavorite({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async {
    removeFavoriteCalls.add(postId);
    _favPosts.remove(postId);
  }

  @override
  Future<dynamic> getEndpointJson({
    required SiteAccount account,
    required String path,
    Map<String, dynamic>? queryParameters,
    bool requireAuth = false,
    String authErrorMessage = 'Sign in to access this section.',
    CancelToken? cancelToken,
    ApiRequestPriority priority = ApiRequestPriority.normal,
  }) async {
    if (path == '/notes.json') {
      final postId = int.tryParse('${queryParameters?['search[post_id]']}');
      return notesByPostId[postId] ?? const <dynamic>[];
    }
    if (path == '/post_sets.json') {
      return const <dynamic>[];
    }
    if (path == '/comments.json') {
      return const <dynamic>[];
    }
    return const <dynamic>[];
  }
}

class _StubDownloader implements PostDownloadService {
  final List<int> downloadedPostIds = [];

  @override
  Future<PostDownloadResult> downloadPost({
    required PostSummary summary,
    PostDetail? detail,
    void Function(double? progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    downloadedPostIds.add(summary.id);
    onProgress?.call(1.0);
    return PostDownloadResult(
      fileName: 'e305_${summary.id}.png',
      destinationDescription: 'Saved to Photos (e305)',
    );
  }
}

class _FakeVideoPlayerController extends ValueNotifier<VideoPlayerValue>
    with Fake
    implements VideoPlayerController {
  _FakeVideoPlayerController()
    : super(
        const VideoPlayerValue(
          duration: Duration(seconds: 60),
          size: Size(1280, 720),
          isInitialized: false,
        ),
      );

  final List<double> volumeCalls = <double>[];
  final List<Duration> seekCalls = <Duration>[];
  int playCalls = 0;
  int pauseCalls = 0;
  bool disposed = false;

  @override
  Future<void> initialize() async {
    value = value.copyWith(
      isInitialized: true,
      isBuffering: false,
      position: const Duration(seconds: 15),
      duration: const Duration(seconds: 60),
      size: const Size(1280, 720),
    );
  }

  @override
  Future<void> setLooping(bool looping) async {
    value = value.copyWith(isLooping: looping);
  }

  @override
  Future<void> setVolume(double volume) async {
    volumeCalls.add(volume);
    value = value.copyWith(volume: volume);
  }

  @override
  Future<void> play() async {
    playCalls++;
    value = value.copyWith(isPlaying: true, isBuffering: false);
  }

  @override
  Future<void> pause() async {
    pauseCalls++;
    value = value.copyWith(isPlaying: false);
  }

  @override
  Future<void> seekTo(Duration position) async {
    seekCalls.add(position);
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
  final List<Duration> seekCalls = <Duration>[];
  int playOrPauseCalls = 0;
  bool disposed = false;

  PlayerState _state = const PlayerState(
    playing: true,
    buffering: false,
    position: Duration(seconds: 20),
    duration: Duration(seconds: 90),
    width: 1280,
    height: 720,
  );

  @override
  PlayerState get state => _state;

  @override
  PlayerStream get stream => _stream;

  @override
  Future<void> setPlaylistMode(PlaylistMode playlistMode) async {}

  @override
  Future<void> setVolume(double volume) async {
    volumeCalls.add(volume);
    _state = _state.copyWith(volume: volume);
  }

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    _state = _state.copyWith(playing: play, buffering: false);
    _stream.bufferingCtrl.add(false);
    _stream.playingCtrl.add(play);
    _stream.durationCtrl.add(const Duration(seconds: 90));
    _stream.positionCtrl.add(const Duration(seconds: 20));
  }

  @override
  Future<void> playOrPause() async {
    playOrPauseCalls++;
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
    seekCalls.add(duration);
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

PostSummary _summary(int id, {String ext = 'png'}) {
  return PostSummary(
    id: id,
    fileExt: ext,
    width: 1200,
    height: 800,
    duration: ext == 'webm' ? 90.0 : null,
    previewUrl: null,
    previewWebp: null,
    sampleUrl: null,
    fileUrl: 'https://static1.e926.net/data/$id.$ext',
    score: 100,
    favCount: 50,
    isFavorited: false,
    rating: 's',
  );
}

PostDetail _detail(
  int id, {
  String ext = 'png',
  bool hasNotes = false,
  String description = '',
}) {
  return PostDetail.fromJson({
    'id': id,
    'rating': 's',
    'description': description,
    'has_notes': hasNotes,
    'file': {
      'width': 1200,
      'height': 800,
      'ext': ext,
      'size': 102400,
      'md5': 'md5_$id',
      'url': 'https://static1.e926.net/data/$id.$ext',
    },
    'score': {'up': 100, 'down': 0, 'total': 100},
    'fav_count': 50,
    'is_favorited': false,
    'tags': {
      'artist': ['artist_$id'],
      'species': ['fox'],
      'general': [
        for (var i = 0; i < 30; i++) 'tag_${id}_$i',
        if (hasNotes) 'translated',
      ],
    },
    'relationships': {'parent_id': null, 'children': <int>[]},
    'pools': <int>[],
    'sources': ['https://example.com/$id'],
    'uploader_id': 77,
    'created_at': '2026-01-01T00:00:00Z',
  });
}

Future<({AccountRepository accounts, SettingsRepository settings})>
_createRepos({bool signedIn = true}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final accountRepo = AccountRepository(prefs);
  final settingsRepo = SettingsRepository(prefs);
  await accountRepo.load();
  await settingsRepo.load();
  await accountRepo.saveAndActivate(
    host: 'e926.net',
    username: signedIn ? 'tester' : null,
    apiKey: signedIn ? 'secret_key' : null,
  );
  await settingsRepo.setUpvoteOnFavorite(false);
  return (accounts: accountRepo, settings: settingsRepo);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    PostViewCache.instance.clear();
    PostCommentsCache.instance.clear();
    VideoPlaybackPreferences.onPreferenceChanged = null;
    VideoPlaybackPreferences.isMuted = true;
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    VideoPlaybackPreferences.onPreferenceChanged = null;
    VideoPlaybackPreferences.isMuted = true;
  });

  group('PostViewerScreen keyboard shortcuts', () {
    testWidgets(
      'supports navigation, smooth scrolling, fav/vote/download/copy/notes/edit/set/fullscreen/guide/Esc',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        String? lastCopied;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              lastCopied = (call.arguments as Map)['text'] as String?;
            }
            return null;
          },
        );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          );
        });

        final repos = await _createRepos();
        final posts = [_summary(101), _summary(102)];
        final api = _StubKeyboardViewerApi(
          {
            101: _detail(
              101,
              hasNotes: true,
              description: List.filled(20, 'Long post description line.').join('\n'),
            ),
            102: _detail(102),
          },
          notesByPostId: {
            101: [
              {
                'id': 501,
                'post_id': 101,
                'x': 100,
                'y': 100,
                'width': 200,
                'height': 100,
                'body': 'Translated speech bubble',
                'is_active': true,
                'version': 1,
                'creator_id': 1,
                'creator_name': 'translator',
              },
            ],
          },
        );
        final downloader = _StubDownloader();
        final activeChanges = <int>[];

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => PostViewerScreen(
                            posts: posts,
                            initialIndex: 0,
                            accountRepository: repos.accounts,
                            settingsRepository: repos.settings,
                            apiClient: api,
                            downloadService: downloader,
                            onActivePostChanged: (post) =>
                                activeChanges.add(post.id),
                          ),
                        ),
                      );
                    },
                    child: const Text('Open viewer'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open viewer'));
        await tester.pumpAndSettle();

        expect(find.byType(PostViewerScreen), findsOneWidget);
        expect(find.text('#101'), findsOneWidget);

        // Ctrl+F / Ctrl+S must NOT trigger single-key F / S shortcuts.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.keyF);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.keyF);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.keyS);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.keyS);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        expect(api.addFavoriteCalls, isEmpty);
        expect(downloader.downloadedPostIds, isEmpty);

        // F toggles favorite.
        await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
        await tester.pumpAndSettle();
        expect(api.addFavoriteCalls, [101]);

        // U upvotes, D downvotes.
        await tester.sendKeyEvent(LogicalKeyboardKey.keyU);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
        await tester.pumpAndSettle();
        expect(api.voteCalls.map((c) => (c.postId, c.score)), [
          (101, 1),
          (101, -1),
        ]);

        // S downloads current post.
        await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
        await tester.pumpAndSettle();
        expect(downloader.downloadedPostIds, [101]);

        // Y copies post link.
        await tester.sendKeyEvent(LogicalKeyboardKey.keyY);
        await tester.pumpAndSettle();
        expect(lastCopied, 'https://e926.net/posts/101');

        // N toggles notes overlay on and off.
        expect(find.byKey(const ValueKey('post_note_box_501')), findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('post_note_box_501')), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('post_note_box_501')), findsNothing);

        // Down / Up smoothly scrolls details panel.
        final scrollViewFinder = find.byType(CustomScrollView).first;
        final scrollableState = tester.state<ScrollableState>(
          find
              .descendant(
                of: scrollViewFinder,
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expect(scrollableState.position.pixels, 0.0);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(scrollableState.position.pixels, greaterThan(0.0));
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        expect(scrollableState.position.pixels, 0.0);

        // E opens Edit Post sheet; close it cleanly.
        await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
        await tester.pumpAndSettle();
        expect(find.text('Edit Post #101'), findsOneWidget);
        Navigator.of(tester.element(find.text('Edit Post #101'))).pop();
        await tester.pumpAndSettle();
        expect(find.text('Edit Post #101'), findsNothing);
        expect(find.byType(PostViewerScreen), findsOneWidget);

        // A opens Save to Set sheet; close it cleanly.
        await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
        await tester.pumpAndSettle();
        expect(find.text('Save to Set'), findsOneWidget);
        Navigator.of(tester.element(find.text('Save to Set'))).pop();
        await tester.pumpAndSettle();

        // Enter opens FullscreenImageViewer; V closes it back to PostViewerScreen.
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.byType(FullscreenImageViewer), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
        await tester.pumpAndSettle();
        expect(find.byType(FullscreenImageViewer), findsNothing);
        expect(find.byType(PostViewerScreen), findsOneWidget);

        // V also opens FullscreenImageViewer; Enter closes it.
        await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
        await tester.pumpAndSettle();
        expect(find.byType(FullscreenImageViewer), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.byType(FullscreenImageViewer), findsNothing);

        // F1 opens Keyboard Shortcuts Guide; Esc closes guide only.
        await tester.sendKeyEvent(LogicalKeyboardKey.f1);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('keyboard_shortcuts_guide_sheet')),
          findsOneWidget,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('keyboard_shortcuts_guide_sheet')),
          findsNothing,
        );
        expect(find.byType(PostViewerScreen), findsOneWidget);

        // ? (Shift + /) opens Keyboard Shortcuts Guide too.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.slash);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.slash);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('keyboard_shortcuts_guide_sheet')),
          findsOneWidget,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        // ArrowRight / ArrowLeft steps between posts and triggers onActivePostChanged.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        expect(find.text('#102'), findsOneWidget);
        expect(activeChanges, contains(102));

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pumpAndSettle();
        expect(find.text('#101'), findsOneWidget);
        expect(activeChanges.last, 101);

        // Esc pops PostViewerScreen when no editable input is focused.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(PostViewerScreen), findsNothing);
        expect(find.text('Open viewer'), findsOneWidget);
      },
    );

    testWidgets(
      'C expands & focuses comments; typing f u d m ? etc. does NOT fire shortcuts; first Esc unfocuses, second Esc pops',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final repos = await _createRepos();
        final posts = [_summary(201), _summary(202)];
        final api = _StubKeyboardViewerApi({
          201: _detail(201),
          202: _detail(202),
        });
        final downloader = _StubDownloader();

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => PostViewerScreen(
                            posts: posts,
                            initialIndex: 0,
                            accountRepository: repos.accounts,
                            settingsRepository: repos.settings,
                            apiClient: api,
                            downloadService: downloader,
                          ),
                        ),
                      );
                    },
                    child: const Text('Open viewer'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open viewer'));
        await tester.pumpAndSettle();

        // Comments composer is initially closed.
        expect(
          find.byKey(const ValueKey('comment_composer_input')),
          findsNothing,
        );

        // Press C -> expands comments, opens composer, and focuses TextField.
        await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('comment_composer_input')),
          findsOneWidget,
        );
        expect(isEditableTextFocused(), isTrue);

        // Typing shortcut keys while comment input is focused MUST NOT trigger any post action!
        for (final key in const [
          LogicalKeyboardKey.keyF,
          LogicalKeyboardKey.keyU,
          LogicalKeyboardKey.keyD,
          LogicalKeyboardKey.keyM,
          LogicalKeyboardKey.keyS,
          LogicalKeyboardKey.keyE,
          LogicalKeyboardKey.keyA,
          LogicalKeyboardKey.keyN,
          LogicalKeyboardKey.keyV,
          LogicalKeyboardKey.arrowRight,
        ]) {
          await tester.sendKeyEvent(key);
          await tester.pump();
        }
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.slash);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.slash);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pumpAndSettle();

        expect(api.addFavoriteCalls, isEmpty);
        expect(api.voteCalls, isEmpty);
        expect(downloader.downloadedPostIds, isEmpty);
        expect(find.byType(FullscreenImageViewer), findsNothing);
        expect(
          find.byKey(const ValueKey('keyboard_shortcuts_guide_sheet')),
          findsNothing,
        );
        expect(find.text('#201'), findsOneWidget);

        // First Esc unfocuses comment input WITHOUT popping PostViewerScreen!
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(isEditableTextFocused(), isFalse);
        expect(find.byType(PostViewerScreen), findsOneWidget);

        // Second Esc pops PostViewerScreen.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(PostViewerScreen), findsNothing);
      },
    );
  });

  group('PostViewerScreen & Fullscreen video keyboard controls', () {
    testWidgets(
      'media_kit backend: Space/K, M, J/L, Enter/V work inline and in fullscreen video',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final repos = await _createRepos();
        final fakePlayer = _FakeMediaKitPlayer();
        final posts = [_summary(301, ext: 'webm')];
        final api = _StubKeyboardViewerApi({301: _detail(301, ext: 'webm')});

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: PostViewerScreen(
              posts: posts,
              initialIndex: 0,
              accountRepository: repos.accounts,
              settingsRepository: repos.settings,
              apiClient: api,
              videoPlayerBuilder: (context, config) => PostVideoPlayer(
                config: config,
                mediaKitPlayerFactory: () => fakePlayer,
                mediaKitSurfaceBuilder: (_) =>
                    const SizedBox(key: ValueKey('fake_mk_surface')),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Space & K toggle play/pause.
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump();
        expect(fakePlayer.playOrPauseCalls, 1);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
        await tester.pump();
        expect(fakePlayer.playOrPauseCalls, 2);

        // M toggles mute.
        final initialMuted = VideoPlaybackPreferences.isMuted;
        await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
        await tester.pump();
        expect(VideoPlaybackPreferences.isMuted, !initialMuted);

        // J seeks -5s (20s -> 15s), L seeks +5s (15s -> 20s).
        await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
        await tester.pump();
        expect(fakePlayer.seekCalls.last, const Duration(seconds: 15));
        await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
        await tester.pump();
        expect(fakePlayer.seekCalls.last, const Duration(seconds: 20));

        // Enter opens fullscreen video!
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.byTooltip('Minimize video'), findsOneWidget);

        // Inside fullscreen video: Space/K, M, Left/Right, J/L, F1, Esc!
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump();
        expect(fakePlayer.playOrPauseCalls, 3);

        await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
        await tester.pump();
        expect(fakePlayer.playOrPauseCalls, 4);

        final mutedBefore = VideoPlaybackPreferences.isMuted;
        await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
        await tester.pump();
        expect(VideoPlaybackPreferences.isMuted, !mutedBefore);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pump();
        expect(fakePlayer.seekCalls.last, const Duration(seconds: 15));

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(fakePlayer.seekCalls.last, const Duration(seconds: 20));

        await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
        await tester.pump();
        expect(fakePlayer.seekCalls.last, const Duration(seconds: 15));

        await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
        await tester.pump();
        expect(fakePlayer.seekCalls.last, const Duration(seconds: 20));

        // F1 opens guide sheet; Esc closes guide sheet without closing fullscreen video.
        await tester.sendKeyEvent(LogicalKeyboardKey.f1);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('keyboard_shortcuts_guide_sheet')),
          findsOneWidget,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byTooltip('Minimize video'), findsOneWidget);

        // V exits fullscreen video back to PostViewerScreen.
        await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
        await tester.pumpAndSettle();
        expect(find.byTooltip('Minimize video'), findsNothing);
        expect(find.byType(PostViewerScreen), findsOneWidget);
        debugDefaultTargetPlatformOverride = null;
      },
    );

    testWidgets(
      'native Android backend: Space/K, M, J/L, V work inline and in fullscreen video',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        tester.view.physicalSize = const Size(1000, 760);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final repos = await _createRepos();
        final fakeController = _FakeVideoPlayerController();
        final posts = [_summary(302, ext: 'webm')];
        final api = _StubKeyboardViewerApi({302: _detail(302, ext: 'webm')});

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: PostViewerScreen(
              posts: posts,
              initialIndex: 0,
              accountRepository: repos.accounts,
              settingsRepository: repos.settings,
              apiClient: api,
              videoPlayerBuilder: (context, config) => PostVideoPlayer(
                config: config,
                nativeControllerFactory: (_, _) => fakeController,
                nativeSurfaceBuilder: (_) =>
                    const SizedBox(key: ValueKey('fake_native_surface')),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Initially playing -> Space pauses, K resumes.
        expect(fakeController.value.isPlaying, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump();
        expect(fakeController.pauseCalls, 1);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
        await tester.pump();
        expect(fakeController.playCalls, 2);

        // M toggles mute.
        final mutedBefore = VideoPlaybackPreferences.isMuted;
        await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
        await tester.pump();
        expect(VideoPlaybackPreferences.isMuted, !mutedBefore);

        // J / L seek -5s / +5s (15s -> 10s -> 15s).
        await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
        await tester.pump();
        expect(fakeController.seekCalls.last, const Duration(seconds: 10));
        await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
        await tester.pump();
        expect(fakeController.seekCalls.last, const Duration(seconds: 15));

        // V opens fullscreen native video.
        await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
        await tester.pumpAndSettle();
        expect(find.byTooltip('Minimize video'), findsOneWidget);

        // Inside fullscreen native video: ArrowRight seeks +5s, Esc exits.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(fakeController.seekCalls.last, const Duration(seconds: 20));

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byTooltip('Minimize video'), findsNothing);
        expect(find.byType(PostViewerScreen), findsOneWidget);
        debugDefaultTargetPlatformOverride = null;
      },
    );
  });

  group('FullscreenImageViewer keyboard shortcuts', () {
    testWidgets(
      'gallery mode supports Left/Right, +/-/0 zoom, S download, F1/? guide, and Enter/V/Esc exit returning page index',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 768);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final downloadedIds = <int>[];
        int? returnedIndex;

        final items = [
          for (final id in [401, 402, 403])
            FullscreenMediaItem(
              id: id,
              title: '#$id',
              kind: FullscreenMediaKind.image,
              canDownload: true,
              imageBuilder: (_) => ColoredBox(
                key: ValueKey('img_$id'),
                color: Colors.blueGrey,
                child: const SizedBox(width: 400, height: 300),
              ),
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
                            onDownloadItem: (_, item) =>
                                downloadedIds.add(item.id),
                          ),
                        ),
                      );
                    },
                    child: const Text('Open gallery'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open gallery'));
        await tester.pumpAndSettle();

        expect(find.text('1 / 3'), findsOneWidget);

        // ArrowRight / ArrowLeft step through gallery.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        expect(find.text('2 / 3'), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pumpAndSettle();
        expect(find.text('1 / 3'), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        expect(find.text('2 / 3'), findsOneWidget);

        // S downloads current item (#402).
        await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
        await tester.pump();
        expect(downloadedIds, [402]);

        // + / = / Numpad+ zooms in (shows zoom reset chip).
        expect(
          find.byKey(const ValueKey('pinch_zoom_reset_chip')),
          findsNothing,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.equal);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('pinch_zoom_reset_chip')),
          findsOneWidget,
        );
        expect(find.text('1.4×'), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.numpadAdd);
        await tester.pumpAndSettle();
        expect(find.text('1.8×'), findsOneWidget);

        // - zooms out.
        await tester.sendKeyEvent(LogicalKeyboardKey.minus);
        await tester.pumpAndSettle();
        expect(find.text('1.4×'), findsOneWidget);

        // 0 resets zoom back to 1.0x (reset chip disappears).
        await tester.sendKeyEvent(LogicalKeyboardKey.digit0);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('pinch_zoom_reset_chip')),
          findsNothing,
        );

        // F1 opens guide sheet; Esc dismisses guide without exiting gallery.
        await tester.sendKeyEvent(LogicalKeyboardKey.f1);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('keyboard_shortcuts_guide_sheet')),
          findsOneWidget,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(FullscreenImageViewer), findsOneWidget);

        // Enter closes gallery and returns final index (1).
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.byType(FullscreenImageViewer), findsNothing);
        expect(returnedIndex, 1);
      },
    );

    testWidgets(
      'single image mode supports + / - / 0 zoom, S download, and V / Esc exit',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 768);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var downloads = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => FullscreenImageViewer(
                            title: '#555',
                            onDownload: () => downloads++,
                            imageWidget: const ColoredBox(
                              color: Colors.teal,
                              child: SizedBox(width: 400, height: 300),
                            ),
                          ),
                        ),
                      );
                    },
                    child: const Text('Open single'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open single'));
        await tester.pumpAndSettle();

        await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
        await tester.pump();
        expect(downloads, 1);

        await tester.sendKeyEvent(LogicalKeyboardKey.equal);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('pinch_zoom_reset_chip')),
          findsOneWidget,
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.numpad0);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('pinch_zoom_reset_chip')),
          findsNothing,
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
        await tester.pumpAndSettle();
        expect(find.byType(FullscreenImageViewer), findsNothing);
      },
    );
  });
}
