import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/feed/feed.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/posts/search_filters.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/search/search_controller.dart';
import 'package:e305/ui/search/search_screen.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _extendedPostJson(
  int id, {
  int score = 40,
  List<String> artists = const ['artist_1'],
  List<String> general = const ['fox', 'outdoor'],
  String rating = 's',
}) => {
  'id': id,
  'created_at': '2026-06-01T12:00:00.000Z',
  'rating': rating,
  'flags': {'pending': false, 'flagged': false, 'deleted': false},
  'files': {
    'meta': {'ext': 'png', 'size': 100000, 'duration': null},
    'original': {
      'width': 800,
      'height': 600,
      'url': 'https://static1.e621.net/$id.png',
    },
    'preview': {'jpg': 'https://static1.e621.net/p/$id.jpg'},
    'sample': {'jpg': 'https://static1.e621.net/s/$id.jpg'},
  },
  'stats': {
    'score': {'up': score, 'down': 0, 'total': score},
    'fav_count': 10,
    'is_favorited': false,
    'vote': 0,
  },
  'tags': {
    'artist': artists,
    'general': general,
  },
};

class _RoutingStubAdapter implements HttpClientAdapter {
  _RoutingStubAdapter(this.handler);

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

ResponseBody _jsonResponse(Object body, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/json; charset=utf-8'],
    },
  );
}

class _ScriptedFeedEngine extends FeedEngine {
  _ScriptedFeedEngine(E621ApiClient api, UserSignalStore signals, this.pages)
    : super(apiClient: api, profileBuilder: FeedProfileBuilder(signalStore: signals));

  final Map<int, ({List<int> ids, bool hasMore})> pages;
  final requests = <int>[];

  @override
  Future<FeedPageResult> fetchFeedPage({
    required SiteAccount account,
    required int page,
    required int limit,
    SearchFilters? filters,
    Set<int> seenPostIds = const {},
    String? queryFilter,
    int? randSeed,
    CancelToken? cancelToken,
    bool forceRefreshProfile = false,
  }) async {
    requests.add(page);
    final result = pages[page]!;
    return FeedPageResult(
      posts: [for (final id in result.ids) PostSummary.fromJson(_extendedPostJson(id))],
      hasMore: result.hasMore,
      activeTasteTags: const [],
      isColdStart: false,
    );
  }
}

void main() {
  group('PostSearchController — SearchSection.feed', () {
    testWidgets('Data Saver can advance an empty Infinite View Feed on demand', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      await accounts.saveAndActivate(host: 'https://e926.net');
      final settings = SettingsRepository(prefs);
      await settings.load();
      await settings.setPostGridViewMode(PostGridViewMode.infiniteView);
      await settings.setLowDataWifiGrid(true);
      final api = E621ApiClient(
        dio: Dio()..httpClientAdapter = _RoutingStubAdapter((_) async => _jsonResponse([])),
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      final signals = UserSignalStore.inMemory();
      addTearDown(api.close);
      addTearDown(signals.dispose);
      final engine = _ScriptedFeedEngine(api, signals, {
        1: (ids: [], hasMore: true),
        2: (ids: [301], hasMore: false),
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: SearchScreen(
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
            feedEngine: engine,
            enableFeedPreloading: false,
            enableOnboardingGuides: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Feed'));
      await tester.pumpAndSettle();

      expect(engine.requests, [1]);
      final loadMore = find.byKey(const ValueKey('feed_load_more_empty_button'));
      expect(loadMore, findsOneWidget);
      await tester.tap(loadMore);
      await tester.pumpAndSettle();
      expect(engine.requests, [1, 2]);
      expect(loadMore, findsNothing);
    });

    test('paged and infinite views continue through recoverable empty Feed pages', () async {
      SharedPreferences.setMockInitialValues({});
      final accounts = AccountRepository(await SharedPreferences.getInstance());
      await accounts.saveAndActivate(host: 'https://e926.net');
      final api = E621ApiClient();
      final signals = UserSignalStore.inMemory();
      addTearDown(api.close);
      addTearDown(signals.dispose);
      final pages = <int, ({List<int> ids, bool hasMore})>{
        1: (ids: [], hasMore: true),
        2: (ids: [], hasMore: true),
        3: (ids: [301], hasMore: false),
      };
      final engine = _ScriptedFeedEngine(api, signals, pages);
      final paged = PostSearchController(
        accountRepository: accounts,
        apiClient: api,
        feedEngine: engine,
        shouldPreload: () => false,
      );
      addTearDown(paged.dispose);
      await paged.setSection(SearchSection.feed);
      expect(paged.posts, isEmpty);
      expect(paged.canGoNext, isTrue);
      await paged.nextPage();
      expect(paged.currentPage, 2);
      expect(paged.canGoNext, isTrue);
      await paged.nextPage();
      expect(paged.posts.map((post) => post.id), [301]);
      expect(paged.canGoNext, isFalse);
      await paged.previousPage();
      await paged.previousPage();
      expect(paged.currentPage, 1);
      expect(paged.canGoNext, isTrue);

      final infiniteEngine = _ScriptedFeedEngine(api, signals, pages);
      final infinite = PostSearchController(
        accountRepository: accounts,
        apiClient: api,
        feedEngine: infiniteEngine,
        infiniteViewMode: true,
        shouldPreload: () => false,
      );
      addTearDown(infinite.dispose);
      await infinite.setSection(SearchSection.feed);
      await Future<void>.delayed(Duration.zero);
      expect(infiniteEngine.requests, [1, 2, 3]);
      expect(infinite.posts.map((post) => post.id), [301]);
      expect(infinite.hasMore, isFalse);
    });

    test(
      'uses numeric paging (never b<id>), deduplicates seenPostIds, skips background multi-page prefetch, and exposes reason tags',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final accounts = AccountRepository(prefs);
        final acc = await accounts.saveAndActivate(host: 'https://e621.net');

        final signalStore = UserSignalStore.inMemory();
        await signalStore.open();
        addTearDown(signalStore.dispose);

        for (var i = 1; i <= 5; i++) {
          await signalStore.recordSignal(
            accountId: acc.id,
            type: UserSignalType.favorite,
            postId: i,
            tags: ['celestial', 'fox'],
          );
        }

        final adapter = _RoutingStubAdapter((options) async {
          if (options.uri.path == '/posts.json') {
            final page = options.uri.queryParameters['page'] ?? '1';
            final tags = options.uri.queryParameters['tags'] ?? '';
            if (page == '1' && tags.contains('order:score')) {
              // Return 25 posts (>= pageSize 20) so hasMore stays true.
              return _jsonResponse([
                for (var i = 100; i < 125; i++)
                  _extendedPostJson(
                    i,
                    score: 300 - i,
                    artists: ['artist_$i'],
                    general: ['celestial', 'fox'],
                  ),
              ]);
            }
            if (page == '2' && tags.contains('order:score')) {
              return _jsonResponse([
                // Post 100 repeats from page 1 -> must be deduplicated by seenPostIds.
                _extendedPostJson(100, score: 200, artists: ['artist_100']),
                _extendedPostJson(201, score: 150, artists: ['artist_201']),
              ]);
            }
          }
          return _jsonResponse([]);
        });

        final apiClient = E621ApiClient(
          dio: Dio()..httpClientAdapter = adapter,
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
          retryDelay: Duration.zero,
        );
        final engine = FeedEngine(
          apiClient: apiClient,
          profileBuilder: FeedProfileBuilder(
            signalStore: signalStore,
            enableRemoteHydration: false,
          ),
          signalStore: signalStore,
        );

        final controller = PostSearchController(
          accountRepository: accounts,
          apiClient: apiClient,
          feedEngine: engine,
          userSignalStore: signalStore,
          prefetchPageCount: 3,
          shouldPreload: () => true,
          pageSize: 20,
          autocompleteDebounce: Duration.zero,
        );
        addTearDown(controller.dispose);

        await controller.setSection(SearchSection.feed);
        expect(controller.isFeedSection, isTrue);
        expect(controller.usesNumericPaging, isTrue);
        expect(controller.isFeedColdStart, isFalse);
        expect(controller.posts.length, 20);
        expect(controller.feedReasonTagsForPost(controller.posts.first.id), isNotEmpty);
        expect(controller.canGoNext, isTrue);

        // Give microtasks a chance to settle and confirm zero page=2/3/4 background prefetch fired.
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(
          adapter.requests.any((r) => r.uri.queryParameters['page'] == '2'),
          isFalse,
        );
        expect(
          adapter.requests.every(
            (r) => !(r.uri.queryParameters['page'] ?? '').startsWith('b'),
          ),
          isTrue,
        );

        // Navigate to page 2 -> uses numeric '2', never 'b<lowestId>', and deduplicates 100.
        await controller.nextPage();
        expect(controller.currentPage, 2);
        expect(
          adapter.requests.any((r) => r.uri.queryParameters['page'] == '2'),
          isTrue,
        );
        expect(controller.posts.map((p) => p.id).toList(), [201]);
        expect(controller.canGoNext, isFalse);

        // keyset jump guard does nothing in Feed section.
        await controller.jumpToKeyset('b5000');
        expect(controller.currentPage, 2);
      },
    );

    test(
      'dismissFeedPost removes post immediately, resetFeedTuning clears signals, submitQuery logs searchQuery (except empty/staff), and account switch resets state',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final accounts = AccountRepository(prefs);
        final acc1 = await accounts.saveAndActivate(host: 'https://e621.net');

        final signalStore = UserSignalStore.inMemory();
        await signalStore.open();
        addTearDown(signalStore.dispose);

        for (var i = 1; i <= 5; i++) {
          await signalStore.recordSignal(
            accountId: acc1.id,
            type: UserSignalType.favorite,
            postId: i,
            tags: ['fox'],
          );
        }

        final adapter = _RoutingStubAdapter((options) async {
          if (options.uri.path == '/popular.json') {
            return _jsonResponse([
              _extendedPostJson(301, score: 50, general: ['hot_tag']),
            ]);
          }
          if (options.uri.path == '/posts.json') {
            return _jsonResponse([
              _extendedPostJson(10, score: 50, artists: ['a1'], general: ['fox']),
              _extendedPostJson(11, score: 40, artists: ['a2'], general: ['fox']),
            ]);
          }
          return _jsonResponse([]);
        });

        final apiClient = E621ApiClient(
          dio: Dio()..httpClientAdapter = adapter,
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
          retryDelay: Duration.zero,
        );
        final engine = FeedEngine(
          apiClient: apiClient,
          profileBuilder: FeedProfileBuilder(
            signalStore: signalStore,
            enableRemoteHydration: false,
          ),
          signalStore: signalStore,
        );

        final controller = PostSearchController(
          accountRepository: accounts,
          apiClient: apiClient,
          feedEngine: engine,
          userSignalStore: signalStore,
          autocompleteDebounce: Duration.zero,
        );
        addTearDown(controller.dispose);

        await controller.setSection(SearchSection.feed);
        expect(controller.posts.map((p) => p.id).toSet(), {10, 11});
        expect(controller.isFeedColdStart, isFalse);

        // Dismiss post 10 -> immediately disappears and persists feedDismiss.
        final post10 = controller.posts.firstWhere((p) => p.id == 10);
        await controller.dismissFeedPost(post10);
        expect(controller.posts.map((p) => p.id).toList(), [11]);
        expect(await signalStore.getDismissedPostIds(acc1.id), {10});

        // Reset Feed tuning -> clears signals and reloads cold-start.
        await controller.resetFeedTuning();
        expect(controller.isFeedColdStart, isTrue);
        expect(await signalStore.getDismissedPostIds(acc1.id), isEmpty);
        expect(await signalStore.getRecentSignals(acc1.id), isEmpty);

        // submitQuery records non-empty searchQuery, skips empty and staff queues.
        await controller.setSection(SearchSection.search);
        await controller.submitQuery('');
        await controller.submitQuery('wolf night_sky');
        await controller.setSection(SearchSection.pending);
        await controller.submitQuery('staff_only_query');
        await Future<void>.delayed(const Duration(milliseconds: 20));

        final queries = await signalStore.getRecentSignals(
          acc1.id,
          types: {UserSignalType.searchQuery},
        );
        expect(queries.map((q) => q.queryText).toList(), ['wolf night_sky']);

        // Account switch resets Feed state.
        await controller.setSection(SearchSection.feed);
        final coldFeedLoaded = Completer<void>();
        void onFeedChanged() {
          if (!coldFeedLoaded.isCompleted && controller.isFeedColdStart) {
            coldFeedLoaded.complete();
          }
        }

        controller.addListener(onFeedChanged);
        try {
          await accounts.saveAndActivate(host: 'https://e926.net');
          await coldFeedLoaded.future.timeout(const Duration(seconds: 3));
        } finally {
          controller.removeListener(onFeedChanged);
        }
        expect(controller.isFeedColdStart, isTrue);
      },
    );
  });
}
