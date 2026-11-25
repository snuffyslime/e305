import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/feed/feed.dart';
import 'package:e305/data/history/view_history_database.dart';
import 'package:e305/data/history/view_history_repository.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/posts/search_filters.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/post_viewer/post_viewer_screen.dart';
import 'package:e305/ui/search/post_grid_tile.dart';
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

Map<String, dynamic> _extendedPostJson(
  int id, {
  int score = 10,
  int favCount = 5,
  String rating = 's',
  String fileExt = 'png',
  List<String> species = const ['fox'],
}) => {
  'id': id,
  'rating': rating,
  'file': {
    'width': 800,
    'height': 600,
    'ext': fileExt,
    'size': 2048,
    'md5': 'md5_$id',
    'url': 'https://static1.e621.net/f/$id.$fileExt',
  },
  'preview': {'url': null},
  'sample': {'url': null},
  'score': {'up': score, 'down': 0, 'total': score},
  'fav_count': favCount,
  'is_favorited': false,
  'tags': {
    'artist': ['artist_$id'],
    'species': species,
  },
  'relationships': {'parent_id': null, 'children': const <int>[]},
};

ResponseBody _jsonResponse(Object data) => ResponseBody.fromString(
  jsonEncode(data),
  200,
  headers: {
    Headers.contentTypeHeader: ['application/json'],
  },
);

void main() {
  testWidgets(
    'Feed impressions track visible tiles with grid history tracking off',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(412, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      final account = await accounts.saveAndActivate(host: 'e926.net');
      final settings = SettingsRepository(prefs);
      await settings.load();
      await settings.setMarkViewedFromGrid(false);
      await settings.setSquareGridTiles(true);
      final history = ViewHistoryRepository(
        accountRepository: accounts,
        database: ViewHistoryDatabase.inMemory(),
      );
      await history.initialize();
      final signals = UserSignalStore.inMemory();
      await signals.open();
      addTearDown(history.dispose);
      addTearDown(signals.dispose);

      final posts = [for (var id = 1; id <= 24; id++) _extendedPostJson(id)];
      final api = E621ApiClient(
        dio: Dio()
          ..httpClientAdapter = _StubAdapter((options) async {
            return _jsonResponse(
              options.uri.path == '/posts.json' ? posts : [],
            );
          }),
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      addTearDown(api.close);
      final engine = FeedEngine(
        apiClient: api,
        signalStore: signals,
        profileBuilder: FeedProfileBuilder(
          signalStore: signals,
          enableRemoteHydration: false,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: SearchScreen(
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
            feedEngine: engine,
            userSignalStore: signals,
            viewHistoryRepository: history,
            enableFeedPreloading: false,
            enableOnboardingGuides: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(await signals.getRecentImpressions(account.id), isEmpty);

      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Feed'));
      await tester.pumpAndSettle();

      final initialImpressions = await signals.getRecentImpressions(account.id);
      expect(initialImpressions, isNotEmpty);
      expect(initialImpressions.length, lessThan(posts.length));
      final scrollable = find.descendant(
        of: find.byType(CustomScrollView),
        matching: find.byType(Scrollable),
      );
      final position = tester.state<ScrollableState>(scrollable).position;
      position.jumpTo(position.maxScrollExtent / 2);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 200));
      final laterImpressions = await signals.getRecentImpressions(account.id);
      expect(laterImpressions.length, greaterThan(initialImpressions.length));
      expect(history.entryCount, 0);
    },
  );

  test(
    'ViewHistoryRepository records per-account recency, deduplicates re-views, filters locally, and clears cleanly',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      await accounts.load();
      await accounts.saveAndActivate(host: 'e926.net');

      final history = ViewHistoryRepository(
        accountRepository: accounts,
        database: ViewHistoryDatabase.inMemory(),
      );
      await history.initialize();

      final p1 = PostSummary.fromJson(
        _extendedPostJson(101, score: 50, species: ['fox']),
      );
      final p2 = PostSummary.fromJson(
        _extendedPostJson(102, score: 15, species: ['wolf'], fileExt: 'gif'),
      );
      final p3 = PostSummary.fromJson(
        _extendedPostJson(103, score: 90, species: ['fox'], rating: 'q'),
      );

      final t0 = DateTime.utc(2026, 1, 1, 10, 0, 0);
      await history.recordView(p1, viewedAt: t0);
      await history.recordView(
        p2,
        viewedAt: t0.add(const Duration(seconds: 10)),
      );
      await history.recordView(
        p3,
        viewedAt: t0.add(const Duration(seconds: 20)),
      );
      expect(history.entryCount, 3);

      // Most recently viewed first: 103, 102, 101.
      var page1 = await history.fetchHistoryPage(page: 1, limit: 10);
      expect(page1.map((p) => p.id), [103, 102, 101]);

      // Re-viewing p1 moves it to the very top without duplicating.
      await history.recordView(
        p1,
        viewedAt: t0.add(const Duration(seconds: 30)),
      );
      expect(history.entryCount, 3);
      page1 = await history.fetchHistoryPage(page: 1, limit: 10);
      expect(page1.map((p) => p.id), [101, 103, 102]);

      // Updating summary stats keeps viewed_at ordering intact.
      history.updatePost(p2.copyWith(score: 999, isFavorited: true));
      page1 = await history.fetchHistoryPage(page: 1, limit: 10);
      expect(page1.map((p) => p.id), [101, 103, 102]);
      expect(page1.last.score, 999);
      expect(page1.last.isFavorited, isTrue);

      // Local tag, ID, and filter queries work client-side.
      final foxOnly = await history.fetchHistoryPage(
        page: 1,
        limit: 10,
        extraQuery: 'fox',
      );
      expect(foxOnly.map((p) => p.id), [101, 103]);

      final byId = await history.fetchHistoryPage(
        page: 1,
        limit: 10,
        extraQuery: '#102',
      );
      expect(byId.map((p) => p.id), [102]);

      final safeSortedByScore = await history.fetchHistoryPage(
        page: 1,
        limit: 10,
        filters: const SearchFilters(ratings: {'s'}, order: 'score'),
      );
      expect(safeSortedByScore.map((p) => p.id), [102, 101]);

      // Pagination slices cleanly.
      final paged1 = await history.fetchHistoryPage(page: 1, limit: 2);
      final paged2 = await history.fetchHistoryPage(page: 2, limit: 2);
      expect(paged1.map((p) => p.id), [101, 103]);
      expect(paged2.map((p) => p.id), [102]);

      // Switching account isolates history cleanly.
      await accounts.saveAndActivate(
        host: 'e621.net',
        username: 'snuffy',
        apiKey: 'secret',
      );
      expect(history.entryCount, 0);
      expect(await history.fetchHistoryPage(page: 1, limit: 10), isEmpty);

      // Switch back to first account -> original history intact.
      await accounts.activate(accounts.accounts.first.id);
      expect(history.entryCount, 3);

      // Remove one entry, then clear the rest.
      await history.removePosts([103]);
      expect(history.entryCount, 2);
      expect(
        (await history.fetchHistoryPage(page: 1, limit: 10)).map((p) => p.id),
        [101, 102],
      );

      await history.clearHistory();
      expect(history.entryCount, 0);
      expect(await history.fetchHistoryPage(page: 1, limit: 10), isEmpty);

      history.dispose();
    },
  );

  testWidgets(
    'Hamburger drawer History section shows viewed posts, supports search, batch remove, and clear history',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      await accounts.load();
      await accounts.saveAndActivate(
        host: 'e621.net',
        username: 'snuffy',
        apiKey: 'secret',
      );
      final settings = SettingsRepository(prefs);
      await settings.load();
      final history = ViewHistoryRepository(
        accountRepository: accounts,
        database: ViewHistoryDatabase.inMemory(),
      );
      await history.initialize();

      final postsJson = [
        _extendedPostJson(501, species: ['fox']),
        _extendedPostJson(502, species: ['wolf']),
        _extendedPostJson(503, species: ['dragon']),
      ];
      final stub = _StubAdapter((options) async {
        if (options.uri.path == '/posts.json') {
          return _jsonResponse({'posts': postsJson});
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
            viewHistoryRepository: history,
            autocompleteDebounce: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Open drawer -> verify History sits between Followed Tags and Settings.
      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      final followedY = tester.getTopLeft(find.text('Followed Tags')).dy;
      final historyY = tester.getTopLeft(find.text('History')).dy;
      expect(historyY, greaterThan(followedY));
      await tester.scrollUntilVisible(
        find.text('Settings'),
        150,
        scrollable: find.descendant(
          of: find.byType(NavigationDrawer),
          matching: find.byType(Scrollable),
        ),
      );
      final settingsY = tester.getTopLeft(find.text('Settings')).dy;
      expect(settingsY, greaterThan(0));
      await tester.scrollUntilVisible(
        find.text('History'),
        -150,
        scrollable: find.descendant(
          of: find.byType(NavigationDrawer),
          matching: find.byType(Scrollable),
        ),
      );

      // Switch to History before viewing any posts -> empty state shown.
      await tester.tap(find.text('History'));
      await tester.pumpAndSettle();
      expect(find.text('No viewed posts yet.'), findsOneWidget);
      expect(find.text('Search history'), findsOneWidget);

      // 2. Return to Search, open first post (#501) and swipe to second (#502).
      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Search'),
        -150,
        scrollable: find.descendant(
          of: find.byType(NavigationDrawer),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Search'));
      await tester.pumpAndSettle();

      await tester.tap(find.byType(PostGridTile).first);
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();
      expect(find.byType(PostViewerScreen), findsOneWidget);
      expect(find.text('#501'), findsOneWidget);

      // Swipe to #502 inside PostViewerScreen.
      await tester.drag(find.byType(PageView), const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(find.text('#502'), findsOneWidget);

      // Pop back to SearchScreen.
      await tester.pageBack();
      await tester.pumpAndSettle();

      // 3. Open History -> shows the 2 viewed posts (502 then 501) without API requests.
      stub.requests.clear();
      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('History'));
      await tester.pumpAndSettle();

      expect(stub.requests, isEmpty);
      final historyTiles = tester
          .widgetList<PostGridTile>(find.byType(PostGridTile))
          .toList();
      expect(historyTiles.map((t) => t.post.id), [502, 501]);

      // 4. Search locally inside History for 'fox' -> narrows to #501 only.
      final searchInput = find.byKey(const ValueKey('search_bar_input'));
      await tester.enterText(searchInput, 'fox');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      final filteredTiles = tester
          .widgetList<PostGridTile>(find.byType(PostGridTile))
          .toList();
      expect(filteredTiles.map((t) => t.post.id), [501]);

      // Clear search -> both return.
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(find.byType(PostGridTile), findsNWidgets(2));

      // 5. Clear view history button is removed from the search bar;
      // long-press selection bar provides icon-only Select all (left) & Deselect all (right).
      expect(find.byKey(const ValueKey('clear_history_button')), findsNothing);

      await tester.longPress(find.byType(PostGridTile).first);
      await tester.pumpAndSettle();

      final selectAllFinder = find.byKey(
        const ValueKey('batch_select_all_button'),
      );
      final deselectAllFinder = find.byKey(
        const ValueKey('batch_deselect_all_button'),
      );
      expect(selectAllFinder, findsOneWidget);
      expect(deselectAllFinder, findsOneWidget);
      expect(
        find.descendant(
          of: selectAllFinder,
          matching: find.byIcon(Icons.select_all_rounded),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: deselectAllFinder,
          matching: find.byIcon(Icons.deselect_rounded),
        ),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(selectAllFinder).dx,
        lessThan(tester.getTopLeft(deselectAllFinder).dx),
      );

      // Tap remove from history for the 1 selected tile (#502).
      await tester.tap(
        find.byKey(const ValueKey('batch_remove_from_history_button')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Removed 1 post from history'), findsOneWidget);
      final remainingTiles = tester
          .widgetList<PostGridTile>(find.byType(PostGridTile))
          .toList();
      expect(remainingTiles.map((t) => t.post.id), [501]);

      // 6. Long-press remaining tile and remove it -> empties history cleanly.
      await tester.longPress(find.byType(PostGridTile).first);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('batch_remove_from_history_button')),
      );
      await tester.pumpAndSettle();
      expect(find.text('No viewed posts yet.'), findsOneWidget);

      history.dispose();
    },
  );

  testWidgets(
    'Switching between menus shows current/saved posts immediately with zero loading screens while refreshing in background',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      await accounts.load();
      await accounts.saveAndActivate(host: 'e926.net');
      final settings = SettingsRepository(prefs);
      await settings.load();

      Completer<void>? hotGate;
      Completer<void>? searchRefreshGate;
      var searchLoadCount = 0;

      final stub = _StubAdapter((options) async {
        if (options.uri.path == '/posts.json') {
          final tags = options.uri.queryParameters['tags'] ?? '';
          if (tags.contains('order:hot')) {
            if (hotGate != null && !hotGate.isCompleted) {
              await hotGate.future;
            }
            return _jsonResponse({
              'posts': [_extendedPostJson(901), _extendedPostJson(902)],
            });
          }
          searchLoadCount++;
          if (searchLoadCount == 1) {
            return _jsonResponse({
              'posts': [_extendedPostJson(101), _extendedPostJson(102)],
            });
          }
          if (searchRefreshGate != null && !searchRefreshGate.isCompleted) {
            await searchRefreshGate.future;
          }
          return _jsonResponse({
            'posts': [_extendedPostJson(103), _extendedPostJson(101)],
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
            autocompleteDebounce: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Initial Search posts are loaded.
      expect(
        tester
            .widgetList<PostGridTile>(find.byType(PostGridTile))
            .map((t) => t.post.id),
        [101, 102],
      );

      // 1. Switch to Hot (first visit) while Hot request is still pending:
      //    keeps current posts visible with ZERO loading spinner/bar.
      hotGate = Completer<void>();
      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hot'));
      await tester.pumpAndSettle();

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(
        tester
            .widgetList<PostGridTile>(find.byType(PostGridTile))
            .map((t) => t.post.id),
        [101, 102],
      );

      // Hot finishes loading in background -> swaps cleanly to Hot posts.
      hotGate.complete();
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<PostGridTile>(find.byType(PostGridTile))
            .map((t) => t.post.id),
        [901, 902],
      );

      // 2. Switch back to Search while Search background refresh is still pending:
      //    instantly shows Search's saved posts [101, 102] with ZERO loading screens/bars!
      searchRefreshGate = Completer<void>();
      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Search'));
      await tester.pumpAndSettle();

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(
        tester
            .widgetList<PostGridTile>(find.byType(PostGridTile))
            .map((t) => t.post.id),
        [101, 102],
      );

      // Background refresh completes -> silently updates Search to latest posts [103, 101].
      searchRefreshGate.complete();
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<PostGridTile>(find.byType(PostGridTile))
            .map((t) => t.post.id),
        [103, 101],
      );
    },
  );

  testWidgets(
    'hideViewedPosts hides previously viewed posts and markViewedFromGrid / markViewedOnOpen control tracking',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      await accounts.load();
      await accounts.saveAndActivate(host: 'e926.net');
      final settings = SettingsRepository(prefs);
      await settings.load();
      await settings.setHideViewedPosts(true);
      await settings.setMarkViewedFromGrid(true);
      await settings.setMarkViewedOnOpen(false);

      final historyRepo = ViewHistoryRepository(
        accountRepository: accounts,
        database: ViewHistoryDatabase.inMemory(),
      );
      await historyRepo.initialize();
      addTearDown(historyRepo.dispose);

      final post101 = PostSummary.fromJson(_extendedPostJson(101));
      final postsJson = [_extendedPostJson(101), _extendedPostJson(102)];
      final stub = _StubAdapter((options) async {
        if (options.uri.path == '/posts.json') {
          return _jsonResponse({'posts': postsJson});
        }
        return _jsonResponse([]);
      });
      final api = E621ApiClient(
        dio: Dio()..httpClientAdapter = stub,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );

      // Pre-mark post #101 as already viewed before opening the feed.
      await historyRepo.recordView(post101);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: SearchScreen(
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
            viewHistoryRepository: historyRepo,
            enableFeedPreloading: false,
            enableOnboardingGuides: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Post #101 is already viewed -> hidden immediately; #102 stays visible
      // on the current page even while markViewedFromGrid records it.
      expect(
        tester
            .widgetList<PostGridTile>(find.byType(PostGridTile))
            .map((t) => t.post.id),
        [102],
      );

      // Verify markViewedFromGrid recorded post #102 in view history.
      final historyItems = await historyRepo.fetchHistoryPage(
        page: 1,
        limit: 50,
      );
      expect(historyItems.map((p) => p.id), containsAll([101, 102]));

      await accounts.saveAndActivate(
        host: 'e926.net',
        username: 'another_user',
        apiKey: 'test_key',
      );
      await tester.pumpAndSettle();
      final secondAccountHistory = await historyRepo.fetchHistoryPage(
        page: 1,
        limit: 50,
      );
      expect(secondAccountHistory.map((p) => p.id), contains(102));
    },
  );
}
