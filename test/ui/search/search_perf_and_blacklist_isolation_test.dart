import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/blacklist/blacklist_repository.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/discovery/popular_archive_screen.dart';
import 'package:e305/ui/post_viewer/post_viewer_screen.dart';
import 'package:e305/ui/search/justified_post_grid.dart';
import 'package:e305/ui/search/post_grid_tile.dart';
import 'package:e305/ui/search/search_controller.dart';
import 'package:e305/ui/search/search_screen.dart';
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

ResponseBody _jsonResponse(Object data) => ResponseBody.fromString(
  jsonEncode(data),
  200,
  headers: {
    Headers.contentTypeHeader: ['application/json'],
  },
);

Map<String, dynamic> _extendedPostJson(
  int id, {
  String rating = 's',
  List<String> generalTags = const ['solo'],
  int width = 800,
  int height = 600,
}) => {
  'id': id,
  'rating': rating,
  'file': {
    'width': width,
    'height': height,
    'ext': 'png',
    'size': 2048,
    'md5': 'md5_$id',
    'url': 'https://static1.e621.net/f/$id.png',
  },
  'preview': {'url': 'https://static1.e621.net/p/$id.jpg'},
  'sample': {'url': 'https://static1.e621.net/s/$id.jpg'},
  'score': {'up': 10, 'down': 0, 'total': 10},
  'fav_count': 4,
  'is_favorited': false,
  'tags': {
    'artist': ['artist_$id'],
    'general': generalTags,
  },
  'relationships': {'parent_id': null, 'children': const <int>[]},
};

void main() {
  testWidgets(
    'Option A Blur-mode blacklist isolates blurred tiles from viewer swipe, Select All, and drag-select while allowing intentional single-post tap',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(420, 840));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      await accounts.load();
      final account = await accounts.saveAndActivate(host: 'e621.net');
      final settings = SettingsRepository(prefs);
      await settings.load();
      await settings.setPostGridViewMode(PostGridViewMode.squarePaged);
      final blacklist = BlacklistRepository(prefs);
      await blacklist.setDisplayMode(BlacklistDisplayMode.blur);
      await blacklist.saveRules(account, 'bad_tag', syncToServer: false);

      final page1Posts = [
        _extendedPostJson(301, generalTags: ['fox']),
        _extendedPostJson(302, generalTags: ['bad_tag']),
        _extendedPostJson(303, generalTags: ['wolf']),
      ];
      final page2Posts = [
        _extendedPostJson(201, generalTags: ['bad_tag']),
        _extendedPostJson(202, generalTags: ['otter']),
      ];

      final stub = _StubAdapter((options) async {
        if (options.uri.path == '/posts.json') {
          final page = options.uri.queryParameters['page'] ?? '1';
          if (page == '1') {
            return _jsonResponse({'posts': page1Posts});
          }
          if (page == 'b301') {
            return _jsonResponse({'posts': page2Posts});
          }
          return _jsonResponse({'posts': const <Object>[]});
        }
        return _jsonResponse([]);
      });
      final api = E621ApiClient(
        dio: Dio()..httpClientAdapter = stub,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: SearchScreen(
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
            blacklistRepository: blacklist,
            autocompleteDebounce: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Grid shows all 3 posts, with #302 blurred using ImageFiltered (zero BackdropFilter).
      final tiles = tester
          .widgetList<PostGridTile>(find.byType(PostGridTile))
          .toList();
      expect(tiles.map((t) => t.post.id), [301, 302, 303]);
      expect(tiles[0].isBlurredByBlacklist, isFalse);
      expect(tiles[1].isBlurredByBlacklist, isTrue);
      expect(tiles[2].isBlurredByBlacklist, isFalse);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(ImageFiltered), findsOneWidget);

      // 1. Tapping blurred tile #302 directly opens it as a single-post viewer with onLoadMorePosts == null.
      stub.requests.clear();
      await tester.tap(find.byType(PostGridTile).at(1));
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();

      expect(find.byType(PostViewerScreen), findsOneWidget);
      final blurredViewer = tester.widget<PostViewerScreen>(
        find.byType(PostViewerScreen),
      );
      expect(blurredViewer.posts.map((p) => p.id), [302]);
      expect(blurredViewer.onLoadMorePosts, isNull);
      expect(find.text('#302'), findsOneWidget);
      expect(
        stub.requests.where((r) => r.uri.path == '/posts.json'),
        isEmpty,
      );

      await tester.pageBack();
      await tester.pumpAndSettle();

      // 2. Long-pressing blurred tile #302 does NOT enter selection mode.
      await tester.longPress(find.byType(PostGridTile).at(1));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('batch_action_bar')), findsNothing);

      // 3. Long-pressing normal tile #301 and dragging across blurred #302 to #303 selects ONLY [301, 303].
      final tile0Center = tester.getCenter(find.byType(PostGridTile).at(0));
      final tile2Center = tester.getCenter(find.byType(PostGridTile).at(2));
      final gesture = await tester.startGesture(tile0Center);
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      await gesture.moveTo(tile2Center);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('batch_action_bar')), findsOneWidget);
      expect(find.text('2 selected'), findsOneWidget);

      // Verify Clear -> select 1 -> Select All selects strictly 2 (excluding blurred #302).
      await tester.tap(find.byKey(const ValueKey('batch_clear_selection_button')));
      await tester.pumpAndSettle();
      await tester.longPress(find.byType(PostGridTile).at(0));
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('batch_select_all_button')));
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);

      final updatedTiles = tester
          .widgetList<PostGridTile>(find.byType(PostGridTile))
          .toList();
      expect(updatedTiles[0].isSelected, isTrue);
      expect(updatedTiles[1].isSelected, isFalse);
      expect(updatedTiles[2].isSelected, isTrue);

      await tester.tap(find.byKey(const ValueKey('batch_clear_selection_button')));
      await tester.pumpAndSettle();

      // 4. Tapping normal post #301 opens PostViewerScreen with ONLY non-blurred posts [301, 303].
      await tester.tap(find.byType(PostGridTile).at(0));
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();

      expect(find.byType(PostViewerScreen), findsOneWidget);
      final normalViewer = tester.widget<PostViewerScreen>(
        find.byType(PostViewerScreen),
      );
      expect(normalViewer.posts.map((p) => p.id), [301, 303]);
      expect(normalViewer.onLoadMorePosts, isNotNull);

      // Swiping to next post goes directly from #301 -> #303 (skipping blurred #302).
      await tester.drag(find.byType(PageView), const Offset(-400, 0));
      await tester.pumpAndSettle();
      expect(find.text('#303'), findsOneWidget);
      expect(find.text('#302'), findsNothing);

      // Swiping onto page 2 filters out blurred #201 and appends only #202.
      await tester.drag(find.byType(PageView), const Offset(-400, 0));
      await tester.pumpAndSettle();
      expect(find.text('#202'), findsOneWidget);
      expect(find.text('#201'), findsNothing);
    },
  );

  testWidgets(
    'Hide-mode blacklist omits blacklisted posts from grid, viewer swipe, and Select All',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(420, 840));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      await accounts.load();
      final account = await accounts.saveAndActivate(host: 'e621.net');
      final settings = SettingsRepository(prefs);
      await settings.load();
      await settings.setPostGridViewMode(PostGridViewMode.squarePaged);
      final blacklist = BlacklistRepository(prefs);
      await blacklist.setDisplayMode(BlacklistDisplayMode.hide);
      await blacklist.saveRules(account, 'bad_tag', syncToServer: false);

      final stub = _StubAdapter((options) async {
        if (options.uri.path == '/posts.json') {
          return _jsonResponse({
            'posts': [
              _extendedPostJson(401, generalTags: ['fox']),
              _extendedPostJson(402, generalTags: ['bad_tag']),
              _extendedPostJson(403, generalTags: ['wolf']),
            ],
          });
        }
        return _jsonResponse([]);
      });
      final api = E621ApiClient(
        dio: Dio()..httpClientAdapter = stub,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: SearchScreen(
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
            blacklistRepository: blacklist,
            autocompleteDebounce: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final tiles = tester
          .widgetList<PostGridTile>(find.byType(PostGridTile))
          .toList();
      expect(tiles.map((t) => t.post.id), [401, 403]);

      await tester.longPress(find.byType(PostGridTile).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('batch_select_all_button')));
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('batch_clear_selection_button')));
      await tester.pumpAndSettle();

      await tester.tap(find.byType(PostGridTile).first);
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();
      final viewer = tester.widget<PostViewerScreen>(
        find.byType(PostViewerScreen),
      );
      expect(viewer.posts.map((p) => p.id), [401, 403]);
    },
  );

  testWidgets(
    'External viewer opened from Popular Archive passes onLoadMorePosts == null and does not trigger Search page 2',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(420, 840));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      await accounts.load();
      await accounts.saveAndActivate(host: 'e926.net');
      final settings = SettingsRepository(prefs);
      await settings.load();

      final stub = _StubAdapter((options) async {
        if (options.uri.path == '/posts.json') {
          return _jsonResponse({
            'posts': [_extendedPostJson(101), _extendedPostJson(102)],
          });
        }
        if (options.uri.path == '/popular.json') {
          return _jsonResponse([_extendedPostJson(901)]);
        }
        return _jsonResponse([]);
      });
      final api = E621ApiClient(
        dio: Dio()..httpClientAdapter = stub,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: SearchScreen(
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
            autocompleteDebounce: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Popular Archive via quick-jump in SearchBar.
      final searchInput = find.byKey(const ValueKey('search_bar_input'));
      await tester.tap(searchInput);
      await tester.enterText(searchInput, 'popular');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('quick_jump_popular_archive')));
      await tester.pumpAndSettle();

      expect(find.byType(PopularArchiveScreen), findsOneWidget);
      stub.requests.clear();

      // Open the single popular post in PostViewerScreen.
      await tester.tap(find.byKey(const ValueKey('popular_post_tile_901')));
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();

      expect(find.byType(PostViewerScreen), findsOneWidget);
      final viewer = tester.widget<PostViewerScreen>(
        find.byType(PostViewerScreen),
      );
      expect(viewer.onLoadMorePosts, isNull);
      expect(
        stub.requests.where((r) => r.uri.path == '/posts.json'),
        isEmpty,
      );
    },
  );

  testWidgets(
    'Typing in SearchBar and receiving autocomplete suggestions does not rebuild SliverJustifiedPostGrid',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(420, 840));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      await accounts.load();
      await accounts.saveAndActivate(host: 'e926.net');
      final settings = SettingsRepository(prefs);
      await settings.load();

      final stub = _StubAdapter((options) async {
        if (options.uri.path == '/posts.json') {
          return _jsonResponse({
            'posts': [_extendedPostJson(501), _extendedPostJson(502)],
          });
        }
        if (options.uri.path == '/tags/autocomplete.json') {
          return _jsonResponse([
            {'id': 1, 'name': 'fox_tail', 'post_count': 540, 'category': 0},
          ]);
        }
        return _jsonResponse([]);
      });
      final api = E621ApiClient(
        dio: Dio()..httpClientAdapter = stub,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: SearchScreen(
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
            autocompleteDebounce: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final gridElement = tester.element(find.byType(SliverJustifiedPostGrid));
      final gridWidgetBefore = gridElement.widget;
      SliverJustifiedPostGrid.debugLayoutComputeCount = 0;

      // Focus and type into SearchBar to trigger autocomplete suggestions.
      final searchInput = find.byKey(const ValueKey('search_bar_input'));
      await tester.tap(searchInput);
      await tester.pump();
      await tester.enterText(searchInput, 'f');
      await tester.pump();
      await tester.enterText(searchInput, 'fo');
      await tester.pump();
      await tester.enterText(searchInput, 'fox');
      await tester.pumpAndSettle();

      expect(find.text('fox_tail'), findsOneWidget);
      // The exact SliverJustifiedPostGrid widget instance was never rebuilt!
      expect(
        identical(
          tester.element(find.byType(SliverJustifiedPostGrid)).widget,
          gridWidgetBefore,
        ),
        isTrue,
      );
      expect(SliverJustifiedPostGrid.debugLayoutComputeCount, 0);
    },
  );

  testWidgets(
    'SliverJustifiedPostGrid memoizes JustifiedGridLayout across multiple scroll frames',
    (tester) async {
      final posts = List<PostSummary>.generate(
        40,
        (i) => PostSummary.fromJson(
          _extendedPostJson(
            1000 + i,
            width: i.isEven ? 1200 : 800,
            height: i.isEven ? 800 : 1200,
          ),
        ),
      );
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);

      SliverJustifiedPostGrid.debugLayoutComputeCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: Scaffold(
            body: LayoutBuilder(
              builder: (context, constraints) => CustomScrollView(
                controller: scrollController,
                slivers: [
                  SliverJustifiedPostGrid(
                    posts: posts,
                    crossAxisCount: 2,
                    crossAxisExtent: constraints.maxWidth,
                    itemBuilder: (context, post) => ColoredBox(
                      key: ValueKey('tile_${post.id}'),
                      color: Colors.blueGrey,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(SliverJustifiedPostGrid.debugLayoutComputeCount, 1);

      // Scroll repeatedly across multiple frames -> zero layout recomputations.
      for (var step = 1; step <= 6; step++) {
        scrollController.jumpTo(step * 250.0);
        await tester.pump();
      }
      expect(SliverJustifiedPostGrid.debugLayoutComputeCount, 1);
    },
  );

  testWidgets(
    'PostGridTile uses Image.color BlendMode.modulate for dimmed viewed posts without Opacity saveLayer',
    (tester) async {
      final post = PostSummary.fromJson(_extendedPostJson(701));
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: Scaffold(
            body: SizedBox(
              width: 200,
              height: 200,
              child: PostGridTile(
                post: post,
                isDimmedViewed: true,
                onTap: () {},
              ),
            ),
          ),
        ),
      );

      final image = tester.widget<Image>(find.byType(Image));
      expect(image.colorBlendMode, BlendMode.modulate);
      expect(image.color, Colors.white.withValues(alpha: 0.55));
      expect(find.byType(Opacity), findsNothing);
    },
  );

  testWidgets(
    'PostGridTile stacks upvote and favorite counts on narrow portrait tiles so both numbers stay visible',
    (tester) async {
      const post = PostSummary(
        id: 777,
        fileExt: 'png',
        width: 400,
        height: 1200,
        duration: null,
        previewUrl: null,
        previewWebp: null,
        sampleUrl: null,
        fileUrl: null,
        rating: 's',
        score: 38,
        favCount: 412,
        isFavorited: false,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 78,
                child: PostGridTile(
                  post: post,
                  resolution: ImageResolution.preview,
                  badgeDensity: TileBadgeDensity.standard,
                  onTap: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('post_tile_stats_stacked')), findsOneWidget);
      expect(find.text('38'), findsOneWidget);
      expect(find.text('412'), findsOneWidget);
    },
  );

  test(
    'PostSearchController caps LRU page cache at 12 pages, isolates suggestion notifications, and guards canGoNext during initial silent section switch',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      await accounts.load();
      await accounts.saveAndActivate(host: 'e926.net');

      Completer<void>? hotGate;
      var pageCounter = 0;

      final stub = _StubAdapter((options) async {
        if (options.uri.path == '/tags/autocomplete.json') {
          return _jsonResponse([
            {'id': 1, 'name': 'fox_tail', 'post_count': 540, 'category': 0},
          ]);
        }
        if (options.uri.path == '/posts.json') {
          final tags = options.uri.queryParameters['tags'] ?? '';
          if (tags.contains('order:hot')) {
            if (hotGate != null && !hotGate.isCompleted) {
              await hotGate.future;
            }
            return _jsonResponse({'posts': [_extendedPostJson(9001)]});
          }
          pageCounter++;
          final baseId = 50000 - (pageCounter * 10);
          return _jsonResponse({
            'posts': [_extendedPostJson(baseId), _extendedPostJson(baseId - 1)],
          });
        }
        return _jsonResponse([]);
      });
      final api = E621ApiClient(
        dio: Dio()..httpClientAdapter = stub,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );

      final controller = PostSearchController(
        accountRepository: accounts,
        apiClient: api,
        autocompleteDebounce: Duration.zero,
      );
      addTearDown(controller.dispose);

      await controller.loadInitial();
      for (var i = 0; i < 15; i++) {
        await controller.nextPage();
      }
      expect(
        controller.debugCachedPageCount,
        lessThanOrEqualTo(PostSearchController.maxCachedPages),
      );

      // Autocomplete updates suggestionsNotifier without notifying main listeners.
      var mainNotifications = 0;
      var suggestionNotifications = 0;
      final suggestionsReady = Completer<void>();
      controller.addListener(() => mainNotifications++);
      controller.suggestionsNotifier.addListener(() {
        suggestionNotifications++;
        if (controller.suggestions.isNotEmpty &&
            !suggestionsReady.isCompleted) {
          suggestionsReady.complete();
        }
      });

      controller.onQueryInputChanged('fox', 3);
      await suggestionsReady.future.timeout(const Duration(seconds: 2));

      expect(controller.suggestions.single.name, 'fox_tail');
      expect(suggestionNotifications, 1);
      expect(mainNotifications, 0);

      // Switching to unvisited Hot section keeps canGoNext == false while page 1 is pending.
      hotGate = Completer<void>();
      final switchFuture = controller.setSection(SearchSection.hot);
      expect(controller.canGoNext, isFalse);
      hotGate.complete();
      await switchFuture;
      expect(controller.canGoNext, isTrue);
      expect(controller.posts.single.id, 9001);
    },
  );
}
