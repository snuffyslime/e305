import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/posts/post_view_cache.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/data/social/post_comments_api.dart';
import 'package:e305/ui/post_viewer/fullscreen_image_viewer.dart';
import 'package:e305/ui/post_viewer/pinch_zoom_surface.dart';
import 'package:e305/ui/post_viewer/post_media_view.dart';
import 'package:e305/ui/post_viewer/post_viewer_screen.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubScrollSwitchApi extends E621ApiClient {
  _StubScrollSwitchApi(this.details)
    : super(
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        retryDelay: Duration.zero,
      );

  final Map<int, PostDetail> details;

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
  Future<List<PostSummary>> fetchPostsByIdsExtended({
    required SiteAccount account,
    required List<int> ids,
    CancelToken? cancelToken,
    ApiRequestPriority priority = ApiRequestPriority.normal,
  }) async => const [];

  @override
  Future<String?> fetchUsername({
    required SiteAccount account,
    required int userId,
    CancelToken? cancelToken,
  }) async => 'uploader_$userId';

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
    return const <dynamic>[];
  }
}

PostSummary _summary(int id, {String ext = 'png'}) {
  return PostSummary(
    id: id,
    fileExt: ext,
    width: 1200,
    height: 800,
    duration: (ext == 'webm' || ext == 'mp4') ? 45.0 : null,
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

PostDetail _detail(int id, {String ext = 'png', String? description}) {
  return PostDetail.fromJson({
    'id': id,
    'rating': 's',
    'description':
        description ??
        List.filled(25, 'Long description line for scroll testing $id.').join('\n'),
    'has_notes': false,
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
      'general': [for (var i = 0; i < 35; i++) 'tag_${id}_$i'],
    },
    'relationships': {'parent_id': null, 'children': <int>[]},
    'pools': <int>[],
    'sources': ['https://example.com/$id'],
    'uploader_id': 77,
    'created_at': '2026-01-01T00:00:00Z',
  });
}

Future<({AccountRepository accounts, SettingsRepository settings})>
_createRepos() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final accountRepo = AccountRepository(prefs);
  final settingsRepo = SettingsRepository(prefs);
  await accountRepo.load();
  await settingsRepo.load();
  await accountRepo.saveAndActivate(
    host: 'e926.net',
    username: 'tester',
    apiKey: 'secret_key',
  );
  return (accounts: accountRepo, settings: settingsRepo);
}

Future<void> _sendMouseWheel(
  WidgetTester tester,
  Offset position,
  Offset scrollDelta, {
  int pointerId = 1,
}) async {
  final pointer = TestPointer(pointerId, PointerDeviceKind.mouse);
  await tester.sendEventToBinding(pointer.hover(position));
  await tester.sendEventToBinding(pointer.scroll(scrollDelta));
}

Future<void> _settlePageTransition(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    PostViewCache.instance.clear();
    PostCommentsCache.instance.clear();
  });

  group('PostScrollSwitchCooldown unit tests', () {
    test('enforces injected clock cooldown cleanly', () {
      var now = DateTime(2026, 1, 1, 12, 0, 0);
      final cooldown = PostScrollSwitchCooldown(
        cooldown: const Duration(milliseconds: 220),
        clock: () => now,
      );

      expect(cooldown.canTrigger, isTrue);
      expect(cooldown.tryAcquire(), isTrue);
      expect(cooldown.canTrigger, isFalse);
      expect(cooldown.tryAcquire(), isFalse);

      now = now.add(const Duration(milliseconds: 219));
      expect(cooldown.canTrigger, isFalse);
      expect(cooldown.tryAcquire(), isFalse);

      now = now.add(const Duration(milliseconds: 1));
      expect(cooldown.canTrigger, isTrue);
      expect(cooldown.tryAcquire(), isTrue);

      cooldown.reset();
      expect(cooldown.canTrigger, isTrue);
      cooldown.dispose();
    });
  });

  group('PostViewerScreen mouse-wheel switching (wide layout)', () {
    testWidgets(
      'scroll down/up over image media switches posts while details panel scrolls independently',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var now = DateTime(2026, 1, 1, 12, 0, 0);
        final repos = await _createRepos();
        final posts = [_summary(101), _summary(102), _summary(103)];
        final api = _StubScrollSwitchApi({
          101: _detail(101),
          102: _detail(102),
          103: _detail(103),
        });
        final activeIds = <int>[];

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: PostViewerScreen(
              posts: posts,
              initialIndex: 0,
              accountRepository: repos.accounts,
              settingsRepository: repos.settings,
              apiClient: api,
              scrollSwitchClock: () => now,
              onActivePostChanged: (p) => activeIds.add(p.id),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.byKey(const ValueKey('post_viewer_wide_layout')), findsOneWidget);
        expect(find.text('#101'), findsOneWidget);

        // Scroll down over media -> switches to post #102.
        final mediaCenter = tester.getCenter(find.byType(PostMediaView));
        await _sendMouseWheel(tester, mediaCenter, const Offset(0, 120));
        await _settlePageTransition(tester);

        expect(find.text('#102'), findsOneWidget);
        expect(activeIds, [102]);

        // Advance clock past cooldown and scroll down again -> post #103.
        now = now.add(const Duration(milliseconds: 250));
        await _sendMouseWheel(tester, mediaCenter, const Offset(0, 120));
        await _settlePageTransition(tester);

        expect(find.text('#103'), findsOneWidget);
        expect(activeIds, [102, 103]);

        // Advance clock past cooldown and scroll up -> back to post #102.
        now = now.add(const Duration(milliseconds: 250));
        await _sendMouseWheel(tester, mediaCenter, const Offset(0, -120));
        await _settlePageTransition(tester);

        expect(find.text('#102'), findsOneWidget);
        expect(activeIds, [102, 103, 102]);

        // Scrolling over the details/comments panel must scroll details, NOT switch posts.
        now = now.add(const Duration(milliseconds: 500));
        final detailsScrollable = find.byType(CustomScrollView).first;
        final detailsCenter = tester.getCenter(detailsScrollable);
        final scrollableState = tester.state<ScrollableState>(
          find.descendant(
            of: detailsScrollable,
            matching: find.byType(Scrollable),
          ).first,
        );
        final initialOffset = scrollableState.position.pixels;

        await _sendMouseWheel(tester, detailsCenter, const Offset(0, 240));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.text('#102'), findsOneWidget);
        expect(activeIds, [102, 103, 102]);
        expect(scrollableState.position.pixels, greaterThan(initialOffset));
      },
    );

    testWidgets(
      'Ctrl+scroll zooms image instead of switching posts, and zoomed image blocks wheel switching',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var now = DateTime(2026, 1, 1, 12, 0, 0);
        final repos = await _createRepos();
        final posts = [_summary(201), _summary(202)];
        final api = _StubScrollSwitchApi({
          201: _detail(201),
          202: _detail(202),
        });
        final activeIds = <int>[];

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: PostViewerScreen(
              posts: posts,
              initialIndex: 0,
              accountRepository: repos.accounts,
              settingsRepository: repos.settings,
              apiClient: api,
              scrollSwitchClock: () => now,
              onActivePostChanged: (p) => activeIds.add(p.id),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        final mediaCenter = tester.getCenter(find.byType(PostMediaView));

        // Hold Ctrl and scroll up -> zooms in, does NOT switch posts.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        try {
          await _sendMouseWheel(tester, mediaCenter, const Offset(0, -180));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
        } finally {
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        }

        expect(find.text('#201'), findsOneWidget);
        expect(activeIds, isEmpty);
        // Reset chip proves PinchZoomSurface zoomed beyond 1.0x.
        expect(find.byKey(const ValueKey('pinch_zoom_reset_chip')), findsOneWidget);

        // Now Ctrl is released, but image is zoomed -> scroll down must NOT switch posts.
        now = now.add(const Duration(milliseconds: 500));
        await _sendMouseWheel(tester, mediaCenter, const Offset(0, 120));
        await _settlePageTransition(tester);

        expect(find.text('#201'), findsOneWidget);
        expect(activeIds, isEmpty);

        // Tap zoom reset chip to return to 1.0x -> wheel scroll now switches posts again.
        await tester.tap(find.byKey(const ValueKey('pinch_zoom_reset_chip')));
        await tester.pump();
        expect(find.byKey(const ValueKey('pinch_zoom_reset_chip')), findsNothing);

        now = now.add(const Duration(milliseconds: 500));
        await _sendMouseWheel(tester, mediaCenter, const Offset(0, 120));
        await _settlePageTransition(tester);

        expect(find.text('#202'), findsOneWidget);
        expect(activeIds, [202]);
      },
    );

    testWidgets(
      'debounce prevents rapid duplicate wheel events from skipping multiple posts',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var now = DateTime(2026, 1, 1, 12, 0, 0);
        final repos = await _createRepos();
        final posts = [
          _summary(301),
          _summary(302),
          _summary(303),
          _summary(304),
        ];
        final api = _StubScrollSwitchApi({
          for (final p in posts) p.id: _detail(p.id),
        });
        final activeIds = <int>[];

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: PostViewerScreen(
              posts: posts,
              initialIndex: 0,
              accountRepository: repos.accounts,
              settingsRepository: repos.settings,
              apiClient: api,
              scrollSwitchClock: () => now,
              onActivePostChanged: (p) => activeIds.add(p.id),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        final mediaCenter = tester.getCenter(find.byType(PostMediaView));

        // Fire 5 rapid wheel ticks spaced 30ms apart (total 120ms < 220ms cooldown).
        for (var i = 0; i < 5; i++) {
          await _sendMouseWheel(tester, mediaCenter, const Offset(0, 60));
          now = now.add(const Duration(milliseconds: 30));
          await tester.pump(const Duration(milliseconds: 30));
        }
        await _settlePageTransition(tester);

        // Only 1 post advance should have occurred (#301 -> #302).
        expect(find.text('#302'), findsOneWidget);
        expect(activeIds, [302]);

        // Once cooldown elapses, next scroll advances cleanly to #303.
        now = now.add(const Duration(milliseconds: 220));
        await _sendMouseWheel(tester, mediaCenter, const Offset(0, 60));
        await _settlePageTransition(tester);

        expect(find.text('#303'), findsOneWidget);
        expect(activeIds, [302, 303]);
      },
    );

    testWidgets(
      'works for video posts and respects zoomed video state',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var now = DateTime(2026, 1, 1, 12, 0, 0);
        final repos = await _createRepos();
        final posts = [
          _summary(401, ext: 'webm'),
          _summary(402, ext: 'mp4'),
          _summary(403, ext: 'png'),
        ];
        final api = _StubScrollSwitchApi({
          401: _detail(401, ext: 'webm'),
          402: _detail(402, ext: 'mp4'),
          403: _detail(403, ext: 'png'),
        });
        final activeIds = <int>[];
        ValueChanged<bool>? videoZoomCallback;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: PostViewerScreen(
              posts: posts,
              initialIndex: 0,
              accountRepository: repos.accounts,
              settingsRepository: repos.settings,
              apiClient: api,
              scrollSwitchClock: () => now,
              onActivePostChanged: (p) => activeIds.add(p.id),
              videoPlayerBuilder: (_, config) {
                if (config.isActive) {
                  videoZoomCallback = config.onZoomChanged;
                }
                return ColoredBox(
                  key: ValueKey('stub_video_${config.url}'),
                  color: Colors.black,
                );
              },
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.text('#401'), findsOneWidget);
        final mediaCenter = tester.getCenter(find.byType(PostMediaView));

        // Simulate video zoomed in -> scrolling over video must NOT switch posts.
        videoZoomCallback?.call(true);
        await tester.pump();
        await _sendMouseWheel(tester, mediaCenter, const Offset(0, 120));
        await _settlePageTransition(tester);
        expect(find.text('#401'), findsOneWidget);
        expect(activeIds, isEmpty);

        // Unzoom video -> scrolling down switches to video post #402.
        videoZoomCallback?.call(false);
        await tester.pump();
        now = now.add(const Duration(milliseconds: 250));
        await _sendMouseWheel(tester, mediaCenter, const Offset(0, 120));
        await _settlePageTransition(tester);
        expect(find.text('#402'), findsOneWidget);
        expect(activeIds, [402]);

        // Scrolling down over video post #402 switches to image post #403.
        now = now.add(const Duration(milliseconds: 250));
        await _sendMouseWheel(tester, mediaCenter, const Offset(0, 120));
        await _settlePageTransition(tester);
        expect(find.text('#403'), findsOneWidget);
        expect(activeIds, [402, 403]);
      },
    );
  });

  group('PostViewerScreen mouse-wheel switching (compact layout)', () {
    testWidgets(
      'scroll over media switches posts without jitter-scrolling CustomScrollView, while scroll over details scrolls normally',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var now = DateTime(2026, 1, 1, 12, 0, 0);
        final repos = await _createRepos();
        final posts = [_summary(501), _summary(502), _summary(503)];
        final api = _StubScrollSwitchApi({
          501: _detail(501),
          502: _detail(502),
          503: _detail(503),
        });
        final activeIds = <int>[];

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: PostViewerScreen(
              posts: posts,
              initialIndex: 0,
              accountRepository: repos.accounts,
              settingsRepository: repos.settings,
              apiClient: api,
              scrollSwitchClock: () => now,
              onActivePostChanged: (p) => activeIds.add(p.id),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(
          find.byKey(const ValueKey('post_viewer_phone_layout')),
          findsOneWidget,
        );
        expect(find.text('#501'), findsOneWidget);

        final mediaRect = tester.getRect(find.byType(PostMediaView));
        final phoneScrollFinder = find.byKey(
          const ValueKey('post_viewer_phone_layout'),
        );
        final firstPageScrollable = tester.state<ScrollableState>(
          find.descendant(
            of: phoneScrollFinder,
            matching: find.byType(Scrollable),
          ).first,
        );
        expect(firstPageScrollable.position.pixels, 0.0);

        // Send a burst of wheel-down events over media -> switches once to #502
        // and does NOT jitter-scroll the enclosing CustomScrollView.
        await _sendMouseWheel(tester, mediaRect.center, const Offset(0, 120));
        await tester.pump(const Duration(milliseconds: 20));
        await _sendMouseWheel(tester, mediaRect.center, const Offset(0, 120));
        expect(firstPageScrollable.position.pixels, 0.0);
        await _settlePageTransition(tester);

        expect(find.text('#502'), findsOneWidget);
        expect(activeIds, [502]);

        // Scroll up over media after cooldown -> back to #501.
        now = now.add(const Duration(milliseconds: 250));
        await _sendMouseWheel(tester, mediaRect.center, const Offset(0, -120));
        await _settlePageTransition(tester);

        expect(find.text('#501'), findsOneWidget);
        expect(activeIds, [502, 501]);

        // Now scroll down over the details/comments region BELOW PostMediaView ->
        // must scroll CustomScrollView instead of switching posts!
        now = now.add(const Duration(milliseconds: 500));
        final detailsPoint = Offset(mediaRect.center.dx, mediaRect.bottom + 120);
        final currentScrollable = tester.state<ScrollableState>(
          find.descendant(
            of: find.byKey(const ValueKey('post_viewer_phone_layout')),
            matching: find.byType(Scrollable),
          ).first,
        );
        expect(currentScrollable.position.pixels, 0.0);

        await _sendMouseWheel(tester, detailsPoint, const Offset(0, 260));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.text('#501'), findsOneWidget);
        expect(activeIds, [502, 501]);
        expect(currentScrollable.position.pixels, greaterThan(0.0));
      },
    );

    testWidgets(
      'Ctrl+scroll over media in compact layout zooms without scrolling CustomScrollView or switching posts',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var now = DateTime(2026, 1, 1, 12, 0, 0);
        final repos = await _createRepos();
        final posts = [_summary(601), _summary(602)];
        final api = _StubScrollSwitchApi({
          601: _detail(601),
          602: _detail(602),
        });
        final activeIds = <int>[];

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: PostViewerScreen(
              posts: posts,
              initialIndex: 0,
              accountRepository: repos.accounts,
              settingsRepository: repos.settings,
              apiClient: api,
              scrollSwitchClock: () => now,
              onActivePostChanged: (p) => activeIds.add(p.id),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        final mediaCenter = tester.getCenter(find.byType(PostMediaView));
        final phoneScrollable = tester.state<ScrollableState>(
          find.descendant(
            of: find.byKey(const ValueKey('post_viewer_phone_layout')),
            matching: find.byType(Scrollable),
          ).first,
        );

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        try {
          await _sendMouseWheel(tester, mediaCenter, const Offset(0, -180));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
        } finally {
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        }

        expect(find.text('#601'), findsOneWidget);
        expect(activeIds, isEmpty);
        expect(phoneScrollable.position.pixels, 0.0);
        expect(find.byKey(const ValueKey('pinch_zoom_reset_chip')), findsOneWidget);
      },
    );

    testWidgets(
      'works for video posts in compact layout and preserves touch vertical drag scrolling on phones',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var now = DateTime(2026, 1, 1, 12, 0, 0);
        final repos = await _createRepos();
        final posts = [
          _summary(701, ext: 'webm'),
          _summary(702, ext: 'png'),
        ];
        final api = _StubScrollSwitchApi({
          701: _detail(701, ext: 'webm'),
          702: _detail(702, ext: 'png'),
        });
        final activeIds = <int>[];

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: PostViewerScreen(
              posts: posts,
              initialIndex: 0,
              accountRepository: repos.accounts,
              settingsRepository: repos.settings,
              apiClient: api,
              scrollSwitchClock: () => now,
              onActivePostChanged: (p) => activeIds.add(p.id),
              videoPlayerBuilder: (_, config) => ColoredBox(
                key: ValueKey('compact_stub_video_${config.url}'),
                color: Colors.black,
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.text('#701'), findsOneWidget);
        final mediaCenter = tester.getCenter(find.byType(PostMediaView));

        // Mouse wheel down over compact video switches to post #702 without scrolling.
        await _sendMouseWheel(tester, mediaCenter, const Offset(0, 120));
        await _settlePageTransition(tester);
        expect(find.text('#702'), findsOneWidget);
        expect(activeIds, [702]);

        // Touch drag up over the post media in compact mode still scrolls
        // the enclosing CustomScrollView to details (touch uses PointerMoveEvent,
        // never PointerScrollEvent).
        final phoneScrollable = tester.state<ScrollableState>(
          find.descendant(
            of: find.byKey(const ValueKey('post_viewer_phone_layout')),
            matching: find.byType(Scrollable),
          ).first,
        );
        expect(phoneScrollable.position.pixels, 0.0);

        await tester.drag(find.byType(PostMediaView), const Offset(0, -180));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('post_page_702')), findsOneWidget);
        expect(activeIds, [702]);
        expect(phoneScrollable.position.pixels, greaterThan(0.0));
      },
    );
  });

  group('FullscreenImageViewer.gallery mouse-wheel switching', () {
    List<FullscreenMediaItem> buildGalleryItems() => [
      FullscreenMediaItem(
        id: 1,
        title: '#1',
        kind: FullscreenMediaKind.image,
        imageBuilder: (_) => const SizedBox.expand(
          child: ColoredBox(color: Colors.red),
        ),
      ),
      FullscreenMediaItem(
        id: 2,
        title: '#2',
        kind: FullscreenMediaKind.image,
        imageBuilder: (_) => const SizedBox.expand(
          child: ColoredBox(color: Colors.green),
        ),
      ),
      FullscreenMediaItem(
        id: 3,
        title: '#3',
        kind: FullscreenMediaKind.video,
        duration: 42.0,
      ),
    ];

    testWidgets(
      'scroll down/up switches gallery pages and respects default timer debounce',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final pageChanges = <int>[];
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: FullscreenImageViewer.gallery(
              items: buildGalleryItems(),
              initialIndex: 0,
              onPageChanged: pageChanges.add,
            ),
          ),
        );
        await tester.pump();

        expect(find.text('1 / 3'), findsOneWidget);
        final stageCenter = tester.getCenter(
          find.byKey(const ValueKey('fullscreen_gallery_page_view')),
        );

        // Rapid burst within default 220ms cooldown -> advances only once to page 2.
        await _sendMouseWheel(tester, stageCenter, const Offset(0, 120));
        await tester.pump(const Duration(milliseconds: 40));
        await _sendMouseWheel(tester, stageCenter, const Offset(0, 120));
        await tester.pump(const Duration(milliseconds: 40));
        await _sendMouseWheel(tester, stageCenter, const Offset(0, 120));
        await _settlePageTransition(tester);

        expect(find.text('2 / 3'), findsOneWidget);
        expect(pageChanges, [1]);

        // Wait past 220ms cooldown -> next scroll down switches to video page 3.
        await _sendMouseWheel(tester, stageCenter, const Offset(0, 120));
        await _settlePageTransition(tester);

        expect(find.text('3 / 3'), findsOneWidget);
        expect(pageChanges, [1, 2]);

        // Scroll up from video page (non-still) -> switches back to page 2.
        await _sendMouseWheel(tester, stageCenter, const Offset(0, -120));
        await _settlePageTransition(tester);

        expect(find.text('2 / 3'), findsOneWidget);
        expect(pageChanges, [1, 2, 1]);

        // Horizontal-only wheel scroll should NOT switch pages.
        await _sendMouseWheel(tester, stageCenter, const Offset(120, 0));
        await _settlePageTransition(tester);
        expect(find.text('2 / 3'), findsOneWidget);
        expect(pageChanges, [1, 2, 1]);
      },
    );

    testWidgets(
      'Ctrl+scroll zooms in gallery without switching, and zoomed gallery page blocks wheel switching',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var now = DateTime(2026, 1, 1, 12, 0, 0);
        final pageChanges = <int>[];
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: FullscreenImageViewer.gallery(
              items: buildGalleryItems(),
              initialIndex: 0,
              scrollSwitchClock: () => now,
              onPageChanged: pageChanges.add,
            ),
          ),
        );
        await tester.pump();

        expect(find.text('1 / 3'), findsOneWidget);
        final stageCenter = tester.getCenter(
          find.byKey(const ValueKey('fullscreen_gallery_page_view')),
        );

        // Ctrl+scroll zooms in and does NOT switch pages.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        try {
          await _sendMouseWheel(tester, stageCenter, const Offset(0, -180));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
        } finally {
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        }

        expect(find.text('1 / 3'), findsOneWidget);
        expect(pageChanges, isEmpty);
        expect(find.byKey(const ValueKey('pinch_zoom_reset_chip')), findsOneWidget);

        // Regular scroll while zoomed must NOT switch pages.
        now = now.add(const Duration(milliseconds: 500));
        await _sendMouseWheel(tester, stageCenter, const Offset(0, 120));
        await _settlePageTransition(tester);

        expect(find.text('1 / 3'), findsOneWidget);
        expect(pageChanges, isEmpty);

        // Reset zoom -> wheel scroll switches to page 2.
        await tester.tap(find.byKey(const ValueKey('pinch_zoom_reset_chip')));
        await tester.pump();
        expect(find.byKey(const ValueKey('pinch_zoom_reset_chip')), findsNothing);

        now = now.add(const Duration(milliseconds: 500));
        await _sendMouseWheel(tester, stageCenter, const Offset(0, 120));
        await _settlePageTransition(tester);

        expect(find.text('2 / 3'), findsOneWidget);
        expect(pageChanges, [1]);
      },
    );

    testWidgets(
      'Meta+scroll zooms in gallery without switching pages',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final pageChanges = <int>[];
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: FullscreenImageViewer.gallery(
              items: buildGalleryItems(),
              initialIndex: 0,
              onPageChanged: pageChanges.add,
            ),
          ),
        );
        await tester.pump();

        final stageCenter = tester.getCenter(
          find.byKey(const ValueKey('fullscreen_gallery_page_view')),
        );

        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        try {
          await _sendMouseWheel(tester, stageCenter, const Offset(0, -180));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
        } finally {
          await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        }

        expect(find.text('1 / 3'), findsOneWidget);
        expect(pageChanges, isEmpty);
        expect(find.byKey(const ValueKey('pinch_zoom_reset_chip')), findsOneWidget);
      },
    );
  });
}
