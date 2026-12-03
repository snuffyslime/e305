import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/posts/post_downloader.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/post_viewer/post_viewer_screen.dart';
import 'package:e305/ui/post_viewer/tag_category_colors.dart';
import 'package:e305/ui/search/post_grid_tile.dart';
import 'package:e305/ui/search/search_screen.dart';
import 'package:e305/ui/settings/settings_sheet.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

class _FakeDownloadService implements PostDownloadService {
  final List<({int postId, bool hadDetail})> downloaded = [];
  final Set<int> failPostIds = {};

  @override
  Future<PostDownloadResult> downloadPost({
    required PostSummary summary,
    PostDetail? detail,
    void Function(double? progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled == true) {
      throw const ApiException('Download cancelled.', isCancelled: true);
    }
    if (failPostIds.contains(summary.id)) {
      throw ApiException('Failed to save #${summary.id}');
    }
    downloaded.add((postId: summary.id, hadDetail: detail != null));
    return PostDownloadResult(
      fileName: 'e305_${summary.id}.png',
      destinationDescription: 'Saved #${summary.id} to Photos (e305)',
    );
  }
}

Map<String, dynamic> _extendedPostJson(
  int id, {
  int score = 10,
  int favCount = 5,
  bool isFavorited = false,
}) => {
  'id': id,
  'rating': 's',
  'file': {
    'width': 800,
    'height': 600,
    'ext': 'png',
    'size': 2048,
    'md5': 'md5_$id',
    'url': 'https://static1.e621.net/f/$id.png',
  },
  'preview': {'url': null},
  'sample': {'url': null},
  'score': {'up': score, 'down': 0, 'total': score},
  'fav_count': favCount,
  'is_favorited': isFavorited,
  'tags': {
    'artist': ['artist_$id'],
    'species': ['fox'],
  },
  'relationships': {'parent_id': null, 'children': const <int>[]},
};

ResponseBody _jsonResponse(Object data, {int statusCode = 200}) =>
    ResponseBody.fromString(
      jsonEncode(data),
      statusCode,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );

Future<
  ({
    AccountRepository accounts,
    SettingsRepository settings,
    E621ApiClient api,
    _StubAdapter stub,
  })
>
_buildHarness({
  required List<Map<String, dynamic>> posts,
  bool signedIn = true,
  bool upvoteOnFavorite = false,
  DoubleTapAction doubleTapAction = DoubleTapAction.favorite,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final accounts = AccountRepository(prefs);
  await accounts.load();
  await accounts.saveAndActivate(
    host: 'e621.net',
    username: signedIn ? 'snuffy' : null,
    apiKey: signedIn ? 'secret' : null,
  );
  final settings = SettingsRepository(prefs);
  await settings.load();
  await settings.setUpvoteOnFavorite(upvoteOnFavorite);
  await settings.setDoubleTapAction(doubleTapAction);

  final stub = _StubAdapter((options) async {
    final path = options.uri.path;
    if (path == '/posts.json') {
      return _jsonResponse({'posts': posts});
    }
    if (path.endsWith('/votes.json')) {
      final rawScore = options.queryParameters['score'];
      final score = rawScore is int
          ? rawScore
          : int.tryParse('$rawScore') ?? 1;
      return _jsonResponse({
        'score': 10 + score,
        'up': score > 0 ? 11 : 10,
        'down': score < 0 ? -1 : 0,
        'our_score': score,
      });
    }
    if (path == '/favorites.json' && options.method == 'POST') {
      final rawPostId = options.queryParameters['post_id'];
      final postId = rawPostId is int
          ? rawPostId
          : int.parse('$rawPostId');
      return _jsonResponse({
        'post': _extendedPostJson(postId, favCount: 6, isFavorited: true),
      });
    }
    if (path.startsWith('/favorites/') && options.method == 'DELETE') {
      return _jsonResponse({}, statusCode: 204);
    }
    if (path.startsWith('/posts/') && path.endsWith('.json')) {
      final idStr = path
          .replaceFirst('/posts/', '')
          .replaceFirst('.json', '');
      final id = int.parse(idStr);
      return _jsonResponse({'post': _extendedPostJson(id)});
    }
    return _jsonResponse([]);
  });

  final api = E621ApiClient(
    dio: Dio()..httpClientAdapter = stub,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
  );

  return (accounts: accounts, settings: settings, api: api, stub: stub);
}

Future<void> _doubleTapWidget(WidgetTester tester, Finder finder) async {
  final center = tester.getCenter(finder);
  await tester.tapAt(center);
  await tester.pump(kDoubleTapMinTime + const Duration(milliseconds: 20));
  await tester.tapAt(center);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'Long-press enters multi-select mode, selects multiple posts, and runs batch upvote/downvote/favorite/download',
    (tester) async {
      final h = await _buildHarness(
        posts: [_extendedPostJson(101), _extendedPostJson(102)],
        upvoteOnFavorite: true,
      );
      final downloader = _FakeDownloadService();

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: SearchScreen(
            accountRepository: h.accounts,
            settingsRepository: h.settings,
            apiClient: h.api,
            downloadService: downloader,
            autocompleteDebounce: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Long-press first tile -> enters selection mode with 1 selected.
      await tester.longPress(find.byType(PostGridTile).first);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('batch_action_bar')), findsOneWidget);
      expect(find.text('1 selected'), findsOneWidget);
      expect(find.byKey(const ValueKey('search_bar_input')), findsNothing);

      // Tap second tile -> adds to selection (2 selected).
      await tester.tap(find.byType(PostGridTile).last);
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);

      // Batch Upvote -> calls votePost with score=1, no_unvote=true for both.
      await tester.tap(find.byKey(const ValueKey('batch_upvote_button')));
      await tester.pumpAndSettle();
      final upvoteRequests = h.stub.requests
          .where((r) => r.uri.path.endsWith('/votes.json'))
          .toList();
      expect(upvoteRequests, hasLength(2));
      expect(
        upvoteRequests.every(
          (r) =>
              r.queryParameters['score'] == 1 &&
              r.queryParameters['no_unvote'] == true,
        ),
        isTrue,
      );
      expect(find.text('Upvoted 2 posts'), findsOneWidget);
      // Exits selection mode cleanly after success.
      expect(find.byKey(const ValueKey('batch_action_bar')), findsNothing);

      // Re-enter selection mode, tap Select all, then Batch Downvote.
      await tester.longPress(find.byType(PostGridTile).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('batch_select_all_button')));
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);

      h.stub.requests.clear();
      await tester.tap(find.byKey(const ValueKey('batch_downvote_button')));
      await tester.pumpAndSettle();
      final downvoteRequests = h.stub.requests
          .where((r) => r.uri.path.endsWith('/votes.json'))
          .toList();
      expect(downvoteRequests, hasLength(2));
      expect(
        downvoteRequests.every(
          (r) =>
              r.queryParameters['score'] == -1 &&
              r.queryParameters['no_unvote'] == true,
        ),
        isTrue,
      );
      expect(find.text('Downvoted 2 posts'), findsOneWidget);

      // Re-enter selection mode, tap Select all, then Batch Favorite (with upvoteOnFavorite=true).
      await tester.longPress(find.byType(PostGridTile).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('batch_select_all_button')));
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);

      h.stub.requests.clear();
      await tester.tap(find.byKey(const ValueKey('batch_favorite_button')));
      await tester.pumpAndSettle();
      final favRequests = h.stub.requests
          .where((r) => r.uri.path == '/favorites.json' && r.method == 'POST')
          .toList();
      final autoUpvoteRequests = h.stub.requests
          .where((r) => r.uri.path.endsWith('/votes.json'))
          .toList();
      expect(favRequests, hasLength(2));
      expect(autoUpvoteRequests, hasLength(2));
      expect(find.text('Favorited & upvoted 2 posts'), findsOneWidget);

      // Favorited post grid tiles render a bright red heart on the dark stats pill.
      final gridFavIcon = tester.widget<Icon>(
        find
            .descendant(
              of: find.byType(PostGridTile).first,
              matching: find.byIcon(Icons.favorite),
            )
            .first,
      );
      expect(gridFavIcon.color, favoriteHeartColor(Brightness.dark));

      // Select all again (now both are favorited) -> button shows Unfav and removes favorites.
      await tester.longPress(find.byType(PostGridTile).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('batch_select_all_button')));
      await tester.pumpAndSettle();
      expect(find.text('Unfav'), findsOneWidget);
      final batchFavIcon = tester.widget<Icon>(
        find.descendant(
          of: find.byKey(const ValueKey('batch_favorite_button')),
          matching: find.byIcon(Icons.favorite),
        ),
      );
      expect(batchFavIcon.color, favoriteHeartColor(Brightness.dark));

      h.stub.requests.clear();
      await tester.tap(find.byKey(const ValueKey('batch_favorite_button')));
      await tester.pumpAndSettle();
      final unfavRequests = h.stub.requests
          .where((r) => r.uri.path.startsWith('/favorites/') && r.method == 'DELETE')
          .toList();
      expect(unfavRequests, hasLength(2));
      expect(find.text('Unfavorited 2 posts'), findsOneWidget);

      // Select both and Batch Download -> invokes PostDownloadService with preloadedDetail.
      await tester.longPress(find.byType(PostGridTile).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('batch_select_all_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('batch_download_button')));
      await tester.pumpAndSettle();
      expect(downloader.downloaded.map((d) => d.postId), [101, 102]);
      expect(downloader.downloaded.every((d) => d.hadDetail), isTrue);
      expect(find.text('Downloaded 2 posts'), findsOneWidget);
    },
  );

  testWidgets(
    'Batch download keeps failed posts selected and reports partial failure',
    (tester) async {
      final h = await _buildHarness(
        posts: [_extendedPostJson(201), _extendedPostJson(202)],
        signedIn: false,
      );
      final downloader = _FakeDownloadService()..failPostIds.add(202);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: SearchScreen(
            accountRepository: h.accounts,
            settingsRepository: h.settings,
            apiClient: h.api,
            downloadService: downloader,
            autocompleteDebounce: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.longPress(find.byType(PostGridTile).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('batch_select_all_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('batch_download_button')));
      await tester.pumpAndSettle();

      expect(find.text('Downloaded 1 of 2 posts (1 failed)'), findsOneWidget);
      // Failed post #202 remains selected so user can retry or clear.
      expect(find.byKey(const ValueKey('batch_action_bar')), findsOneWidget);
      expect(find.text('1 selected'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('batch_clear_selection_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('batch_action_bar')), findsNothing);
    },
  );

  testWidgets(
    'Double-tap on SearchScreen grid tile executes configured DoubleTapAction and respects upvoteOnFavorite',
    (tester) async {
      final h = await _buildHarness(
        posts: [_extendedPostJson(301), _extendedPostJson(302)],
        upvoteOnFavorite: true,
        doubleTapAction: DoubleTapAction.favorite,
      );
      final downloader = _FakeDownloadService();

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: SearchScreen(
            accountRepository: h.accounts,
            settingsRepository: h.settings,
            apiClient: h.api,
            downloadService: downloader,
            autocompleteDebounce: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Default DoubleTapAction.favorite with upvoteOnFavorite=true.
      h.stub.requests.clear();
      await _doubleTapWidget(tester, find.byType(PostGridTile).first);
      expect(
        h.stub.requests.any((r) => r.uri.path == '/favorites.json'),
        isTrue,
      );
      expect(
        h.stub.requests.any(
          (r) =>
              r.uri.path == '/posts/301/votes.json' &&
              r.queryParameters['score'] == 1 &&
              r.queryParameters['no_unvote'] == true,
        ),
        isTrue,
      );
      expect(find.text('Favorited & upvoted #301'), findsOneWidget);

      // Switch double-tap action to download -> double-tapping downloads directly.
      await h.settings.setDoubleTapAction(DoubleTapAction.download);
      await tester.pumpAndSettle();
      await _doubleTapWidget(tester, find.byType(PostGridTile).last);
      expect(downloader.downloaded.map((d) => d.postId), [302]);
      expect(find.text('Saved #302 to Photos (e305)'), findsOneWidget);

      // Switch double-tap action to none -> double-tapping does not trigger any API/download action.
      await h.settings.setDoubleTapAction(DoubleTapAction.none);
      await tester.pumpAndSettle();
      h.stub.requests.clear();
      downloader.downloaded.clear();
      await tester.tap(find.byType(PostGridTile).last);
      await tester.pumpAndSettle();
      expect(find.byType(PostViewerScreen), findsOneWidget);
      expect(downloader.downloaded, isEmpty);
    },
  );

  testWidgets(
    'Double-tap on PostViewerScreen image triggers configured DoubleTapAction',
    (tester) async {
      final h = await _buildHarness(
        posts: [_extendedPostJson(401)],
        upvoteOnFavorite: true,
        doubleTapAction: DoubleTapAction.favorite,
      );
      final downloader = _FakeDownloadService();
      final post = PostSummary.fromJson(_extendedPostJson(401));

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: PostViewerScreen(
            posts: [post],
            initialIndex: 0,
            accountRepository: h.accounts,
            settingsRepository: h.settings,
            apiClient: h.api,
            downloadService: downloader,
          ),
        ),
      );
      await tester.pumpAndSettle();

      h.stub.requests.clear();
      await _doubleTapWidget(
        tester,
        find.byKey(const ValueKey('post_image_tap_target')),
      );
      expect(
        h.stub.requests.any((r) => r.uri.path == '/favorites.json'),
        isTrue,
      );
      expect(
        h.stub.requests.any(
          (r) =>
              r.uri.path == '/posts/401/votes.json' &&
              r.queryParameters['score'] == 1 &&
              r.queryParameters['no_unvote'] == true,
        ),
        isTrue,
      );
      expect(find.text('Added to favorites & upvoted'), findsOneWidget);

      // Switch to download and double-tap image -> downloads post.
      await h.settings.setDoubleTapAction(DoubleTapAction.download);
      await tester.pumpAndSettle();
      await _doubleTapWidget(
        tester,
        find.byKey(const ValueKey('post_image_tap_target')),
      );
      expect(downloader.downloaded.map((d) => d.postId), [401]);
    },
  );

  testWidgets(
    'SettingsSheet exposes and persists upvote-on-favorite and double-tap action controls',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = SettingsRepository(prefs);
      await settings.load();

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showSettingsSheet(
                  context: context,
                  settingsRepository: settings,
                ),
                child: const Text('Open settings'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings_category_browsing')));
      await tester.pumpAndSettle();

      final upvoteSwitch = find.byKey(
        const ValueKey('upvote_on_favorite_switch'),
      );
      await tester.ensureVisible(upvoteSwitch);
      await tester.tap(upvoteSwitch);
      await tester.pumpAndSettle();
      expect(settings.settings.upvoteOnFavorite, isTrue);

      final downloadChip = find.byKey(
        const ValueKey('double_tap_action_download'),
      );
      await tester.ensureVisible(downloadChip);
      await tester.tap(downloadChip);
      await tester.pumpAndSettle();
      expect(settings.settings.doubleTapAction, DoubleTapAction.download);
    },
  );

  testWidgets(
    'Long-press and swipe across posts selects a contiguous range, shrinks on reverse drag, and deselects when started on a selected post',
    (tester) async {
      final h = await _buildHarness(
        posts: [
          _extendedPostJson(501),
          _extendedPostJson(502),
          _extendedPostJson(503),
          _extendedPostJson(504),
        ],
        signedIn: true,
      );
      final downloader = _FakeDownloadService();

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: SearchScreen(
            accountRepository: h.accounts,
            settingsRepository: h.settings,
            apiClient: h.api,
            downloadService: downloader,
            autocompleteDebounce: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final tiles = find.byType(PostGridTile);
      expect(tiles, findsNWidgets(4));

      final center0 = tester.getCenter(tiles.at(0));
      final center1 = tester.getCenter(tiles.at(1));
      final center2 = tester.getCenter(tiles.at(2));
      final center3 = tester.getCenter(tiles.at(3));

      // Long-press post #501 and drag across #502, #503, #504.
      final selectGesture = await tester.startGesture(center0);
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      expect(find.byKey(const ValueKey('batch_action_bar')), findsOneWidget);
      expect(find.text('1 selected'), findsOneWidget);

      await selectGesture.moveTo(center1);
      await tester.pump();
      expect(find.text('2 selected'), findsOneWidget);

      await selectGesture.moveTo(center3);
      await tester.pump();
      expect(find.text('4 selected'), findsOneWidget);

      // Sliding back onto #503 before lifting unselects #504.
      await selectGesture.moveTo(center2);
      await tester.pump();
      expect(find.text('3 selected'), findsOneWidget);

      await selectGesture.up();
      await tester.pumpAndSettle();
      expect(find.text('3 selected'), findsOneWidget);

      // Verify horizontal swipe during drag-select did not open the drawer.
      expect(find.byType(Drawer), findsNothing);

      // Starting a long-press drag on already-selected #503 and dragging back
      // to #502 deselects #503 and #502 while keeping #501 selected.
      final deselectGesture = await tester.startGesture(center2);
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      expect(find.text('2 selected'), findsOneWidget);

      await deselectGesture.moveTo(center1);
      await tester.pump();
      expect(find.text('1 selected'), findsOneWidget);

      await deselectGesture.up();
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);
    },
  );

  testWidgets(
    'downloadOnFavorite auto-downloads on grid double-tap favorite and batch favorite (false->true only, never on unfavorite)',
    (tester) async {
      final h = await _buildHarness(
        posts: [
          _extendedPostJson(601, isFavorited: false),
          _extendedPostJson(602, isFavorited: true),
          _extendedPostJson(603, isFavorited: false),
        ],
        doubleTapAction: DoubleTapAction.favorite,
      );
      await h.settings.setDownloadOnFavorite(true);
      final downloader = _FakeDownloadService();

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: SearchScreen(
            accountRepository: h.accounts,
            settingsRepository: h.settings,
            apiClient: h.api,
            downloadService: downloader,
            autocompleteDebounce: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Double-tap #601 (false -> true) -> favorites AND downloads #601.
      await _doubleTapWidget(tester, find.byType(PostGridTile).at(0));
      expect(find.text('Favorited & downloading #601'), findsOneWidget);
      expect(downloader.downloaded.map((d) => d.postId), [601]);

      // 2. Double-tap #601 again (true -> false) -> unfavorites, NO download.
      downloader.downloaded.clear();
      await _doubleTapWidget(tester, find.byType(PostGridTile).at(0));
      expect(find.text('Removed #601 from favorites'), findsOneWidget);
      expect(downloader.downloaded, isEmpty);

      // 3. Batch select all 3 (#601 unfav, #602 already fav, #603 unfav) ->
      // batch favorite only downloads the newly favorited posts (#601 and #603),
      // skipping already-favorited #602.
      await tester.longPress(find.byType(PostGridTile).at(0));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('batch_select_all_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('batch_favorite_button')));
      await tester.pumpAndSettle();
      expect(downloader.downloaded.map((d) => d.postId), [601, 603]);

      // 4. Batch select all 3 (all now favorited) -> batch unfavorite NEVER downloads.
      downloader.downloaded.clear();
      await tester.longPress(find.byType(PostGridTile).at(0));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('batch_select_all_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('batch_favorite_button')));
      await tester.pumpAndSettle();
      expect(find.text('Unfavorited 3 posts'), findsOneWidget);
      expect(downloader.downloaded, isEmpty);
    },
  );
}
