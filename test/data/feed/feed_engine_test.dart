import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/blacklist/blacklist_repository.dart';
import 'package:e305/data/feed/feed_engine.dart';
import 'package:e305/data/feed/feed_models.dart';
import 'package:e305/data/feed/feed_profile.dart';
import 'package:e305/data/feed/user_signal_store.dart';
import 'package:e305/data/followed_tags/followed_tag.dart';
import 'package:e305/data/followed_tags/followed_tags_database.dart';
import 'package:e305/data/followed_tags/followed_tags_repository.dart';
import 'package:e305/data/history/view_history_database.dart';
import 'package:e305/data/history/view_history_repository.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/posts/search_filters.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _extendedPostJson(
  int id, {
  String rating = 's',
  String fileExt = 'png',
  int width = 800,
  int height = 600,
  int fileSize = 100000,
  double? duration,
  int score = 25,
  int? scoreUp,
  int scoreDown = 0,
  int favCount = 10,
  int? commentCount,
  bool isPending = false,
  bool isDeleted = false,
  bool hasFiles = true,
  List<String> sources = const [],
  List<int> pools = const [],
  List<String> artists = const ['artist_1'],
  List<String> characters = const [],
  List<String> copyright = const [],
  List<String> general = const ['fox', 'outdoor'],
  List<String> species = const ['canine'],
  List<String> meta = const [],
  String createdAt = '2026-05-25T12:00:00.000Z',
}) => {
  'id': id,
  'created_at': createdAt,
  'rating': rating,
  'sources': sources,
  'pools': pools,
  'flags': {'pending': isPending, 'flagged': false, 'deleted': isDeleted},
  'files': {
    'meta': {'ext': fileExt, 'size': fileSize, 'duration': duration},
    'original': {
      'width': width,
      'height': height,
      'url': hasFiles ? 'https://static1.e621.net/$id.$fileExt' : null,
    },
    'preview': {'jpg': hasFiles ? 'https://static1.e621.net/p/$id.jpg' : null},
    'sample': {'jpg': hasFiles ? 'https://static1.e621.net/s/$id.jpg' : null},
  },
  'stats': {
    'score': {'up': scoreUp ?? score, 'down': scoreDown, 'total': score},
    'fav_count': favCount,
    'comment_count': ?commentCount,
    'is_favorited': false,
    'vote': 0,
  },
  'tags': {
    'artist': artists,
    'character': characters,
    'copyright': copyright,
    'species': species,
    'general': general,
    'meta': meta,
  },
};

Map<String, dynamic> _thumbnailPostJson(
  int id, {
  String rating = 's',
  int score = 18,
  int favCount = 9,
}) => {
  'id': id,
  'rating': rating,
  'file_ext': 'png',
  'width': 800,
  'height': 600,
  'preview_url': 'https://static1.e621.net/p/$id.jpg',
  'sample_url': 'https://static1.e621.net/s/$id.jpg',
  'file_url': 'https://static1.e621.net/$id.png',
  'score': score,
  'fav_count': favCount,
  'is_favorited': false,
  'tags': 'fox outdoor',
};

class _RoutingHttpAdapter implements HttpClientAdapter {
  _RoutingHttpAdapter(this.handler);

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

E621ApiClient _clientFor(_RoutingHttpAdapter adapter) => E621ApiClient(
  dio: Dio()..httpClientAdapter = adapter,
  rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
  retryDelay: Duration.zero,
);

void main() {
  group('FeedEngine', () {
    test('spaces one unfamiliar discovery among favorite matches', () async {
      final store = UserSignalStore.inMemory();
      addTearDown(store.close);
      final account = SiteAccount(id: 'mixed-feed', host: 'https://e621.net');
      await store.recordSignal(
        accountId: account.id,
        type: UserSignalType.favorite,
        postId: 12,
        tags: const ['favorite_topic'],
      );
      final adapter = _RoutingHttpAdapter((options) async {
        final tags = options.uri.queryParameters['tags'] ?? '';
        return _jsonResponse([
          if (tags.contains('order:random'))
            for (var id = 201; id <= 215; id++)
              _extendedPostJson(id, score: 10, general: ['new_topic_$id']),
          if (tags.contains('favorite_topic'))
            for (var id = 101; id <= 115; id++)
              _extendedPostJson(id, general: const ['favorite_topic']),
        ]);
      });
      final engine = FeedEngine(
        apiClient: _clientFor(adapter),
        profileBuilder: FeedProfileBuilder(signalStore: store),
        signalStore: store,
      );

      final result = await engine.fetchFeedPage(
        account: account,
        page: 1,
        limit: 10,
      );

      expect(result.posts.first.id, inInclusiveRange(101, 115));
      expect(result.posts.where((post) => post.id >= 201), hasLength(1));
      expect(result.posts, hasLength(10));
      expect(adapter.requests, hasLength(4));

      expect(await store.getRecentImpressions(account.id), isEmpty);
      expect(await store.getArmStats(account.id), isEmpty);
      final displayed = result.posts.first.id;
      await engine.recordDisplayedPosts(
        SiteAccount(id: 'different-account', host: 'https://e621.net'),
        [displayed],
      );
      await engine.recordDisplayedPosts(account, [displayed, 9999, displayed]);
      expect((await store.getRecentImpressions(account.id)).keys, [displayed]);
      final stats = await store.getArmStats(account.id);
      expect(stats.values, isNotEmpty);
      expect(stats.values.map((arm) => arm.impressions), everyElement(1));

      engine.invalidateProfileCache(account.id);
      await engine.recordDisplayedPosts(account, [result.posts[1].id]);
      expect((await store.getRecentImpressions(account.id)).keys, [displayed]);
    });

    test(
      'retains continuation after a full source batch is filtered',
      () async {
        final store = UserSignalStore.inMemory();
        addTearDown(store.close);
        final adapter = _RoutingHttpAdapter((options) async {
          final limit = int.tryParse(
            options.uri.queryParameters['limit'] ?? '',
          );
          return _jsonResponse([
            if (limit != null)
              for (var id = 1; id <= limit; id++) _extendedPostJson(id),
          ]);
        });
        final engine = FeedEngine(
          apiClient: _clientFor(adapter),
          profileBuilder: FeedProfileBuilder(signalStore: store),
        );
        final account = SiteAccount(id: 'short-feed', host: 'https://e621.net');

        for (final lastSeen in [9, 10]) {
          final page = await engine.fetchFeedPage(
            account: account,
            page: 2,
            limit: 10,
            seenPostIds: {for (var id = 1; id <= lastSeen; id++) id},
          );
          expect(page.posts, hasLength(10 - lastSeen));
          expect(page.hasMore, isTrue);
        }
      },
    );

    for (final withSingleFollow in [false, true]) {
      test(
        'checks both sparse combined follows ${withSingleFollow ? 'between single follow pages' : 'before stopping'}',
        () async {
          SharedPreferences.setMockInitialValues({});
          final prefs = await SharedPreferences.getInstance();
          final accounts = AccountRepository(prefs);
          final account = await accounts.saveAndActivate(
            host: 'https://e621.net',
          );
          final settings = SettingsRepository(prefs);
          await settings.load();
          await settings.setFollowedTagsSyncMode(FollowedTagsSyncMode.local);

          final adapter = _RoutingHttpAdapter((options) async {
            final tags = options.uri.queryParameters['tags'] ?? '';
            if (!tags.contains('order:id_desc') ||
                options.uri.queryParameters['page'] != '1') {
              return _jsonResponse([]);
            }
            return _jsonResponse([
              if (tags.startsWith('reef seahorse '))
                _extendedPostJson(101, general: ['reef', 'seahorse']),
              if (tags.startsWith('waterfall mist '))
                _extendedPostJson(102, general: ['waterfall', 'mist']),
            ]);
          });
          final api = _clientFor(adapter);
          final follows = FollowedTagsRepository(
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
            database: FollowedTagsDatabase.inMemory(),
          );
          await follows.initialize();
          addTearDown(follows.dispose);
          await follows.followTag(
            [
              if (withSingleFollow) 'sky',
              'reef seahorse',
              'waterfall mist',
            ].join('\n'),
          );

          final store = UserSignalStore.inMemory();
          addTearDown(store.close);
          final engine = FeedEngine(
            apiClient: api,
            profileBuilder: FeedProfileBuilder(
              signalStore: store,
              followedTagsRepository: follows,
            ),
          );
          final expectedPages = withSingleFollow
              ? [
                  const <int>[],
                  [101],
                  const <int>[],
                  [102],
                ]
              : [
                  [101],
                  [102],
                ];

          for (var page = 1; page <= expectedPages.length; page++) {
            final result = await engine.fetchFeedPage(
              account: account,
              page: page,
              limit: 10,
            );
            expect(
              result.posts.map((post) => post.id),
              expectedPages[page - 1],
            );
            expect(
              result.hasMore,
              page < expectedPages.length,
              reason: 'page $page',
            );
          }
        },
      );
    }

    test('handles cold-start via hot + popular + random, enforces <= 4 API calls, and filters deleted/hidden/unsafe posts', () async {
      final adapter = _RoutingHttpAdapter((options) async {
        if (options.uri.path == '/popular.json') {
          return _jsonResponse([
            _extendedPostJson(1, rating: 's', artists: ['pop_artist']),
            _extendedPostJson(2, rating: 'e', artists: ['unsafe_artist']),
            _extendedPostJson(3, rating: 's', isDeleted: true),
          ]);
        }
        if (options.uri.path == '/posts.json') {
          final tags = options.uri.queryParameters['tags'] ?? '';
          if (tags.contains('order:hot')) {
            return _jsonResponse([
              _extendedPostJson(4, rating: 's', hasFiles: false),
              _extendedPostJson(5, rating: 's', isPending: true),
              _extendedPostJson(6, rating: 's', artists: ['hot_artist']),
            ]);
          }
          if (tags.contains('order:random')) {
            return _jsonResponse([
              _extendedPostJson(7, rating: 's', artists: ['rand_artist']),
              _extendedPostJson(8, rating: 'q', artists: ['q_artist']),
            ]);
          }
        }
        return _jsonResponse([]);
      });

      final store = UserSignalStore.inMemory();
      await store.open();
      addTearDown(store.close);

      final e926Account = SiteAccount(id: 'anon_926', host: 'https://e926.net');
      final engine = FeedEngine(
        apiClient: _clientFor(adapter),
        profileBuilder: FeedProfileBuilder(
          signalStore: store,
          enableRemoteHydration: false,
        ),
        signalStore: store,
      );

      final result = await engine.fetchFeedPage(
        account: e926Account,
        page: 1,
        limit: 20,
      );

      expect(result.isColdStart, isTrue);
      expect(adapter.requests.length, lessThanOrEqualTo(4));
      // Only Safe, visible, non-deleted, non-pending posts survive (1, 6, 7).
      expect(result.posts.map((p) => p.id).toSet(), {1, 6, 7});
      expect(result.hasMore, isFalse);
    });

    test('retrieves personalized arms, populates reasonTagsByPostId, and enforces BlacklistRepository even in blur mode', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final blacklistRepo = BlacklistRepository(prefs);
      final acc = SiteAccount(id: 'acc_1', host: 'https://e621.net');
      await blacklistRepo.setEnabled(true);
      await blacklistRepo.setDisplayMode(BlacklistDisplayMode.blur);
      await blacklistRepo.saveRules(acc, 'bad_tag', syncToServer: false);

      final store = UserSignalStore.inMemory();
      await store.open();
      addTearDown(store.close);

      for (var i = 1; i <= 5; i++) {
        await store.recordSignal(
          accountId: acc.id,
          type: UserSignalType.favorite,
          postId: i,
          tags: ['celestial', 'starry_fox'],
        );
      }

      final adapter = _RoutingHttpAdapter((options) async {
        if (options.uri.path == '/posts.json') {
          return _jsonResponse([
            _extendedPostJson(
              101,
              score: 50,
              artists: ['a1'],
              general: ['celestial', 'starry_fox'],
            ),
            _extendedPostJson(
              102,
              score: 90,
              artists: ['a2'],
              general: ['celestial', 'bad_tag'],
            ),
            _extendedPostJson(
              103,
              score: 20,
              artists: ['a3'],
              general: ['unrelated'],
            ),
          ]);
        }
        return _jsonResponse([]);
      });

      final engine = FeedEngine(
        apiClient: _clientFor(adapter),
        profileBuilder: FeedProfileBuilder(
          signalStore: store,
          blacklistRepository: blacklistRepo,
          enableRemoteHydration: false,
        ),
        signalStore: store,
        blacklistRepository: blacklistRepo,
      );

      final result = await engine.fetchFeedPage(
        account: acc,
        page: 1,
        limit: 10,
      );

      expect(result.isColdStart, isFalse);
      expect(adapter.requests.length, lessThanOrEqualTo(4));
      expect(result.activeTasteTags, isNotEmpty);
      // Post 102 is dropped even though BlacklistDisplayMode is blur!
      expect(result.posts.map((p) => p.id).toList(), [101, 103]);
      expect(result.reasonTagsByPostId[101], contains('celestial'));
    });

    test('hydrates similar/tags ThumbnailPosts within 4-call cap and tolerates partial arm HTTP 500', () async {
      final store = UserSignalStore.inMemory();
      await store.open();
      addTearDown(store.close);

      final acc = SiteAccount(id: 'acc_1', host: 'https://e621.net');
      // Single-tag positive signals -> empty co-occurrence -> triggers similar/tags!
      for (var i = 1; i <= 5; i++) {
        await store.recordSignal(
          accountId: acc.id,
          type: UserSignalType.favorite,
          postId: 500 + i,
          tags: ['single_niche_tag'],
        );
      }

      final adapter = _RoutingHttpAdapter((options) async {
        if (options.uri.path == '/posts.json') {
          final tags = options.uri.queryParameters['tags'] ?? '';
          if (tags.startsWith('id:')) {
            return _jsonResponse([
              _extendedPostJson(
                777,
                artists: ['sim_artist'],
                general: ['single_niche_tag', 'glowing'],
              ),
            ]);
          }
          if (tags.contains('order:score')) {
            return _jsonResponse({'success': false}, statusCode: 500);
          }
          if (tags.contains('order:id_desc')) {
            return _jsonResponse([
              _extendedPostJson(
                778,
                artists: ['fresh_artist'],
                general: ['single_niche_tag'],
              ),
            ]);
          }
          return _jsonResponse([]);
        }
        if (options.uri.path.contains('/similar/tags.json')) {
          return _jsonResponse({
            'post_data': [_thumbnailPostJson(777)],
          });
        }
        return _jsonResponse([]);
      });

      final engine = FeedEngine(
        apiClient: _clientFor(adapter),
        profileBuilder: FeedProfileBuilder(
          signalStore: store,
          enableRemoteHydration: false,
        ),
        signalStore: store,
      );

      final result = await engine.fetchFeedPage(
        account: acc,
        page: 1,
        limit: 10,
      );

      expect(adapter.requests.length, lessThanOrEqualTo(4));
      expect(result.posts.map((p) => p.id), containsAll([777, 778]));
      final hydrated = result.posts.firstWhere((p) => p.id == 777);
      expect(hydrated.preloadedDetail, isNotNull);
    });

    test('applies MMR artist cap on diverse candidates and backfills on narrow tastes', () async {
      final store = UserSignalStore.inMemory();
      await store.open();
      addTearDown(store.close);

      final acc = SiteAccount(id: 'acc_1', host: 'https://e621.net');
      for (var i = 1; i <= 5; i++) {
        await store.recordSignal(
          accountId: acc.id,
          type: UserSignalType.favorite,
          postId: i,
          tags: ['tag_a', 'tag_b', 'tag_c', 'tag_d'],
        );
      }

      // Case 1: 5 posts from artist_a (higher score) + 3 posts from artist_b/artist_c/artist_d.
      var diverseAdapter = _RoutingHttpAdapter((options) async {
        if (options.uri.path == '/posts.json' &&
            (options.uri.queryParameters['tags'] ?? '').contains(
              'order:score',
            )) {
          return _jsonResponse([
            for (var i = 1; i <= 5; i++)
              _extendedPostJson(
                i,
                score: 200 - i,
                artists: ['artist_a'],
                general: ['tag_a', 'tag_b'],
              ),
            _extendedPostJson(
              6,
              score: 40,
              artists: ['artist_b'],
              general: ['tag_a'],
            ),
            _extendedPostJson(
              7,
              score: 35,
              artists: ['artist_c'],
              general: ['tag_c'],
            ),
            _extendedPostJson(
              8,
              score: 30,
              artists: ['artist_d'],
              general: ['tag_d'],
            ),
          ]);
        }
        return _jsonResponse([]);
      });

      final diverseEngine = FeedEngine(
        apiClient: _clientFor(diverseAdapter),
        profileBuilder: FeedProfileBuilder(
          signalStore: store,
          enableRemoteHydration: false,
        ),
        signalStore: store,
      );

      final diversePage = await diverseEngine.fetchFeedPage(
        account: acc,
        page: 1,
        limit: 5,
      );
      expect(diversePage.posts.length, 5);
      final artistACount = diversePage.posts
          .where((p) => p.preloadedDetail!.artists.contains('artist_a'))
          .length;
      expect(artistACount, lessThanOrEqualTo(3));

      // Case 2: Narrow taste where ONLY artist_a posts are returned -> Phase 2 backfills up to limit!
      final narrowAdapter = _RoutingHttpAdapter((options) async {
        if (options.uri.path == '/posts.json' &&
            (options.uri.queryParameters['tags'] ?? '').contains(
              'order:score',
            )) {
          return _jsonResponse([
            for (var i = 1; i <= 6; i++)
              _extendedPostJson(
                100 + i,
                score: 100 - i,
                artists: ['artist_a'],
                general: ['tag_a'],
              ),
          ]);
        }
        return _jsonResponse([]);
      });

      final narrowEngine = FeedEngine(
        apiClient: _clientFor(narrowAdapter),
        profileBuilder: FeedProfileBuilder(
          signalStore: store,
          enableRemoteHydration: false,
        ),
        signalStore: store,
      );

      final narrowPage = await narrowEngine.fetchFeedPage(
        account: acc,
        page: 1,
        limit: 6,
      );
      expect(narrowPage.posts.length, 6);
    });

    test('excludes viewed posts when unseen exist, falls back to downranked viewed posts when unseen empty, and deduplicates seenPostIds', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      final acc = await accounts.saveAndActivate(host: 'https://e621.net');

      final historyRepo = ViewHistoryRepository(
        accountRepository: accounts,
        database: ViewHistoryDatabase.inMemory(),
      );
      await historyRepo.initialize();
      addTearDown(historyRepo.dispose);

      final store = UserSignalStore.inMemory();
      await store.open();
      addTearDown(store.close);
      for (var i = 1; i <= 5; i++) {
        await store.recordSignal(
          accountId: acc.id,
          type: UserSignalType.favorite,
          postId: i,
          tags: ['fox', 'sunset'],
        );
      }

      // Record post 10 as viewed and post 11 as dismissed.
      await historyRepo.recordView(PostSummary.fromJson(_extendedPostJson(10)));
      await store.recordSignal(
        accountId: acc.id,
        type: UserSignalType.feedDismiss,
        postId: 11,
        tags: ['fox'],
      );

      // Pass 1: unseen post 12 exists -> viewed post 10 and dismissed post 11 excluded.
      final adapterWithUnseen = _RoutingHttpAdapter((options) async {
        if (options.uri.path == '/posts.json' &&
            (options.uri.queryParameters['tags'] ?? '').contains(
              'order:score',
            )) {
          return _jsonResponse([
            _extendedPostJson(10, score: 500, general: ['fox', 'sunset']),
            _extendedPostJson(11, score: 400, general: ['fox', 'sunset']),
            _extendedPostJson(12, score: 20, general: ['fox']),
          ]);
        }
        return _jsonResponse([]);
      });

      final engine1 = FeedEngine(
        apiClient: _clientFor(adapterWithUnseen),
        profileBuilder: FeedProfileBuilder(
          signalStore: store,
          viewHistoryRepository: historyRepo,
          enableRemoteHydration: false,
        ),
        signalStore: store,
        viewHistoryRepository: historyRepo,
      );
      final page1 = await engine1.fetchFeedPage(
        account: acc,
        page: 1,
        limit: 10,
      );
      expect(page1.posts.map((p) => p.id).toList(), [12]);

      // Pass 2: unseen results empty (post 12 in seenPostIds) -> falls back to viewed post 10 (still never dismissed 11).
      final page2 = await engine1.fetchFeedPage(
        account: acc,
        page: 2,
        limit: 10,
        seenPostIds: const {12},
      );
      expect(page2.posts.map((p) => p.id).toList(), [10]);
    });

    test('applies client-side SearchFilters & queryFilter and rethrows on CancelToken or total failure', () async {
      final store = UserSignalStore.inMemory();
      await store.open();
      addTearDown(store.close);

      final acc = SiteAccount(id: 'acc_1', host: 'https://e621.net');

      final filterAdapter = _RoutingHttpAdapter((options) async {
        if (options.uri.path == '/popular.json') {
          return _jsonResponse([
            _extendedPostJson(
              1,
              rating: 's',
              fileExt: 'png',
              score: 50,
              general: ['fox', 'night'],
            ),
            _extendedPostJson(
              2,
              rating: 'e',
              fileExt: 'png',
              score: 80,
              general: ['fox', 'night'],
            ),
            _extendedPostJson(
              3,
              rating: 's',
              fileExt: 'webm',
              score: 80,
              general: ['fox', 'night'],
            ),
            _extendedPostJson(
              4,
              rating: 's',
              fileExt: 'png',
              score: 80,
              general: ['wolf'],
            ),
          ]);
        }
        return _jsonResponse([]);
      });

      final engine = FeedEngine(
        apiClient: _clientFor(filterAdapter),
        profileBuilder: FeedProfileBuilder(
          signalStore: store,
          enableRemoteHydration: false,
        ),
        signalStore: store,
      );

      final filtered = await engine.fetchFeedPage(
        account: acc,
        page: 1,
        limit: 10,
        filters: const SearchFilters(
          ratings: {'s'},
          fileTypes: {'png'},
          minScore: '>=20',
        ),
        queryFilter: 'fox',
      );
      expect(filtered.posts.map((p) => p.id).toList(), [1]);

      // CancelToken throws cancelled ApiException.
      final cancelToken = CancelToken()..cancel('user aborted');
      await expectLater(
        engine.fetchFeedPage(
          account: acc,
          page: 1,
          limit: 10,
          cancelToken: cancelToken,
        ),
        throwsA(
          isA<ApiException>().having(
            (e) => e.isCancelled,
            'isCancelled',
            isTrue,
          ),
        ),
      );

      // Total failure across all arms rethrows ApiException.
      final downAdapter = _RoutingHttpAdapter(
        (_) async => _jsonResponse({'success': false}, statusCode: 503),
      );
      final failingEngine = FeedEngine(
        apiClient: _clientFor(downAdapter),
        profileBuilder: FeedProfileBuilder(
          signalStore: store,
          enableRemoteHydration: false,
        ),
        signalStore: store,
      );
      await expectLater(
        failingEngine.fetchFeedPage(account: acc, page: 1, limit: 10),
        throwsA(isA<ApiException>()),
      );
    });

    test('applies feedImpression soft fatigue without hiding posts while feedDismiss hides permanently', () async {
      var now = DateTime.utc(2026, 6, 1, 12, 0, 0);
      final store = UserSignalStore.inMemory(now: () => now);
      await store.open();
      addTearDown(store.close);

      final acc = SiteAccount(id: 'acc_imp', host: 'https://e621.net');
      for (var i = 1; i <= 5; i++) {
        await store.recordSignal(
          accountId: acc.id,
          type: UserSignalType.favorite,
          postId: i,
          tags: ['fox'],
          timestamp: now,
        );
      }

      // Post 10 and 11 have identical tags/score; post 10 was impressed recently, post 12 was dismissed.
      await store.recordImpressions('acc_imp', [10], timestamp: now);
      await store.recordSignal(
        accountId: acc.id,
        type: UserSignalType.feedDismiss,
        postId: 12,
        tags: ['fox'],
        timestamp: now,
      );

      final adapter = _RoutingHttpAdapter((options) async {
        if (options.uri.path == '/posts.json' &&
            (options.uri.queryParameters['tags'] ?? '').contains(
              'order:score',
            )) {
          return _jsonResponse([
            _extendedPostJson(10, score: 50, artists: ['a1'], general: ['fox']),
            _extendedPostJson(11, score: 50, artists: ['a2'], general: ['fox']),
            _extendedPostJson(12, score: 99, artists: ['a3'], general: ['fox']),
          ]);
        }
        return _jsonResponse([]);
      });

      final engine = FeedEngine(
        apiClient: _clientFor(adapter),
        profileBuilder: FeedProfileBuilder(
          signalStore: store,
          enableRemoteHydration: false,
          now: () => now,
        ),
        signalStore: store,
        now: () => now,
      );

      final result = await engine.fetchFeedPage(
        account: acc,
        page: 1,
        limit: 10,
      );
      // Post 11 (no impression fatigue) outranks post 10, while post 10 still appears and post 12 is hidden.
      expect(result.posts.map((p) => p.id).toList(), [11, 10]);
    });

    test('enforces SearchFilters minComments, ratios, durations, fileSizes, flags, -type:, ~type:, and score:25..50 ranges', () async {
      final store = UserSignalStore.inMemory();
      await store.open();
      addTearDown(store.close);
      final acc = SiteAccount(id: 'acc_flt', host: 'https://e621.net');

      final adapter = _RoutingHttpAdapter((options) async {
        if (options.uri.path == '/popular.json') {
          return _jsonResponse([
            // Matches all criteria: score 30, 5 comments, 16:9 ratio, 30s webm, 2MB, has source.
            _extendedPostJson(
              1,
              rating: 's',
              fileExt: 'webm',
              width: 1600,
              height: 900,
              fileSize: 2 * 1024 * 1024,
              duration: 30.0,
              score: 30,
              commentCount: 5,
              sources: ['https://example.com'],
            ),
            // Fails score range (70 > 50).
            _extendedPostJson(
              2,
              rating: 's',
              fileExt: 'webm',
              width: 1600,
              height: 900,
              fileSize: 2 * 1024 * 1024,
              duration: 30.0,
              score: 70,
              commentCount: 5,
              sources: ['https://example.com'],
            ),
            // Fails minComments (1 < 3).
            _extendedPostJson(
              3,
              rating: 's',
              fileExt: 'webm',
              width: 1600,
              height: 900,
              fileSize: 2 * 1024 * 1024,
              duration: 30.0,
              score: 30,
              commentCount: 1,
              sources: ['https://example.com'],
            ),
            // Fails -type:mp4.
            _extendedPostJson(
              4,
              rating: 's',
              fileExt: 'mp4',
              width: 1600,
              height: 900,
              fileSize: 2 * 1024 * 1024,
              duration: 30.0,
              score: 30,
              commentCount: 5,
              sources: ['https://example.com'],
            ),
            // Fails flags (no sources).
            _extendedPostJson(
              5,
              rating: 's',
              fileExt: 'webm',
              width: 1600,
              height: 900,
              fileSize: 2 * 1024 * 1024,
              duration: 30.0,
              score: 30,
              commentCount: 5,
            ),
          ]);
        }
        return _jsonResponse([]);
      });

      final engine = FeedEngine(
        apiClient: _clientFor(adapter),
        profileBuilder: FeedProfileBuilder(
          signalStore: store,
          enableRemoteHydration: false,
        ),
        signalStore: store,
      );

      final result = await engine.fetchFeedPage(
        account: acc,
        page: 1,
        limit: 10,
        filters: const SearchFilters(
          minComments: '>=3',
          ratios: {'>=1.6'},
          durations: {'15..60'},
          fileSizes: {'<=5MB'},
          flags: {'hassource:true'},
        ),
        queryFilter: 'score:25..50 -type:mp4 ~type:webm ~type:mp4',
      );
      expect(result.posts.map((p) => p.id).toList(), [1]);
    });

    test('runs interactive fetchFeedPage at ApiRequestPriority.high', () async {
      final store = UserSignalStore.inMemory();
      await store.open();
      addTearDown(store.close);
      final acc = SiteAccount(id: 'acc_prio', host: 'https://e621.net');

      final callOrder = <String>[];
      final rateLimiter = ApiRateLimiter(
        minInterval: const Duration(milliseconds: 20),
        maxConcurrent: 1,
      );
      final adapter = _RoutingHttpAdapter((options) async {
        if (options.uri.path == '/posts.json') {
          callOrder.add('feed:${options.uri.queryParameters['tags']}');
          return _jsonResponse([]);
        }
        if (options.uri.path == '/popular.json') {
          callOrder.add('feed:popular');
          return _jsonResponse([]);
        }
        callOrder.add('other:${options.uri.path}');
        return _jsonResponse({'post': _extendedPostJson(999)});
      });
      final apiClient = E621ApiClient(
        dio: Dio()..httpClientAdapter = adapter,
        rateLimiter: rateLimiter,
        retryDelay: Duration.zero,
      );
      final engine = FeedEngine(
        apiClient: apiClient,
        profileBuilder: FeedProfileBuilder(
          signalStore: store,
          enableRemoteHydration: false,
        ),
        signalStore: store,
      );

      // Queue low-priority requests first, then immediately invoke fetchFeedPage.
      final lowFuture = E621ApiClient.runWithRequestPriority(
        ApiRequestPriority.low,
        () => apiClient.fetchPostDetail(account: acc, postId: 998),
      );
      // Queue a second low-priority request behind the first in-flight slot.
      final lowFuture2 = E621ApiClient.runWithRequestPriority(
        ApiRequestPriority.low,
        () => apiClient.fetchPostDetail(account: acc, postId: 999),
      );
      final feedFuture = engine.fetchFeedPage(account: acc, page: 1, limit: 10);

      await Future.wait([lowFuture, lowFuture2, feedFuture]);
      final firstFeedIdx = callOrder.indexWhere((c) => c.startsWith('feed:'));
      final secondLowIdx = callOrder.indexOf('other:/posts/999.json');
      expect(firstFeedIdx, greaterThanOrEqualTo(0));
      expect(firstFeedIdx, lessThan(secondLowIdx));
    });

    test('ranks bigram pair synergy & Bayesian quality higher and applies consecutive tag/artist spacing in MMR', () async {
      final now = DateTime.utc(2026, 6, 1, 12, 0, 0);
      final store = UserSignalStore.inMemory(now: () => now);
      await store.open();
      addTearDown(store.close);
      final acc = SiteAccount(id: 'acc_synergy', host: 'https://e621.net');

      // User consistently favorites (hero_fox, aurora_sky) together and (lone_wolf, campfire) separately.
      for (var i = 1; i <= 5; i++) {
        await store.recordSignal(
          accountId: acc.id,
          type: UserSignalType.favorite,
          postId: i,
          tags: ['hero_fox', 'aurora_sky'],
          timestamp: now,
        );
        await store.recordSignal(
          accountId: acc.id,
          type: UserSignalType.favorite,
          postId: 10 + i,
          tags: ['lone_wolf', 'campfire'],
          timestamp: now,
        );
      }

      // Downvote a disliked artist so it drops sharply.
      await store.recordSignal(
        accountId: acc.id,
        type: UserSignalType.downvote,
        postId: 99,
        tags: ['bad_artist'],
        timestamp: now,
      );

      final adapter = _RoutingHttpAdapter((options) async {
        if (options.uri.path == '/posts.json' &&
            (options.uri.queryParameters['tags'] ?? '').contains(
              'order:score',
            )) {
          return _jsonResponse([
            // Post 201: matching bigram (hero_fox + aurora_sky) with strong upvote ratio.
            _extendedPostJson(
              201,
              score: 40,
              scoreUp: 42,
              scoreDown: 2,
              favCount: 60,
              artists: ['good_a'],
              general: ['hero_fox', 'aurora_sky'],
              species: const [],
            ),
            // Post 202: cross-pair (hero_fox + campfire) with same individual tag weights
            // but NO bigram co-occurrence synergy + worse upvote ratio.
            _extendedPostJson(
              202,
              score: 40,
              scoreUp: 65,
              scoreDown: 25,
              favCount: 8,
              artists: ['good_b'],
              general: ['hero_fox', 'campfire'],
              species: const [],
            ),
            // Post 203: same tags as 201, same artist good_a -> should be spaced after diverse post!
            _extendedPostJson(
              203,
              score: 39,
              scoreUp: 40,
              scoreDown: 1,
              favCount: 55,
              artists: ['good_a'],
              general: ['hero_fox', 'aurora_sky'],
              species: const [],
            ),
            // Post 204: matching bigram (lone_wolf + campfire), different artist good_c.
            _extendedPostJson(
              204,
              score: 38,
              scoreUp: 40,
              scoreDown: 2,
              favCount: 52,
              artists: ['good_c'],
              general: ['lone_wolf', 'campfire'],
              species: const [],
            ),
            // Post 205: downvoted artist bad_artist -> drops to the bottom.
            _extendedPostJson(
              205,
              score: 45,
              scoreUp: 46,
              scoreDown: 1,
              favCount: 60,
              artists: ['bad_artist'],
              general: ['hero_fox', 'aurora_sky'],
              species: const [],
            ),
          ]);
        }
        return _jsonResponse([]);
      });

      final engine = FeedEngine(
        apiClient: _clientFor(adapter),
        profileBuilder: FeedProfileBuilder(
          signalStore: store,
          enableRemoteHydration: false,
          now: () => now,
        ),
        signalStore: store,
        now: () => now,
      );

      final page = await engine.fetchFeedPage(account: acc, page: 1, limit: 5);
      final ids = page.posts.map((p) => p.id).toList();
      // Top-1 stays highest relevance (201), slot 2 diversifies to 204 (different pair & artist)
      // before repeating good_a / (hero_fox, aurora_sky) in 203, and bad_artist (205) drops below 201 & 204.
      expect(ids.first, 201);
      expect(ids.indexOf(201), lessThan(ids.indexOf(202)));
      expect(ids.indexOf(204), lessThan(ids.indexOf(203)));
      expect(ids.indexOf(204), lessThan(ids.indexOf(205)));
    });

    test('fetchPostSuggestions uses <= 2 API calls, personalizes via profile, enforces blacklist/safe-mode/exclusions, and caches per (account, seed)', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final blacklistRepo = BlacklistRepository(prefs);
      final acc = SiteAccount(id: 'acc_sugg', host: 'https://e621.net');
      await blacklistRepo.setEnabled(true);
      await blacklistRepo.setDisplayMode(BlacklistDisplayMode.blur);
      await blacklistRepo.saveRules(acc, 'blocked_theme', syncToServer: false);

      final now = DateTime.utc(2026, 6, 1, 12, 0, 0);
      final store = UserSignalStore.inMemory(now: () => now);
      await store.open();
      addTearDown(store.close);

      // User strongly likes 'starry_night' and 'fav_artist_x'.
      for (var i = 1; i <= 5; i++) {
        await store.recordSignal(
          accountId: acc.id,
          type: UserSignalType.favorite,
          postId: i,
          tags: ['starry_night', 'fav_artist_x'],
          timestamp: now,
        );
      }

      final seedPost = PostSummary.fromJson(
        _extendedPostJson(
          500,
          rating: 's',
          artists: ['seed_artist'],
          characters: ['reynard'],
          species: ['red_fox'],
          general: ['anthro', 'solo', 'lantern'],
          meta: ['hi_res'],
        ),
      );

      final adapter = _RoutingHttpAdapter((options) async {
        if (options.uri.path == '/posts.json') {
          return _jsonResponse([
            // Seed post itself -> must be excluded.
            _extendedPostJson(
              500,
              artists: ['seed_artist'],
              characters: ['reynard'],
              species: ['red_fox'],
              general: ['lantern'],
            ),
            // Explicitly excluded via excludePostIds -> must be excluded.
            _extendedPostJson(
              501,
              artists: ['seed_artist'],
              characters: ['reynard'],
              species: ['red_fox'],
              general: ['lantern', 'starry_night'],
            ),
            // Blacklisted -> must be excluded even in blur mode.
            _extendedPostJson(
              502,
              artists: ['seed_artist'],
              characters: ['reynard'],
              species: ['red_fox'],
              general: ['blocked_theme'],
            ),
            // High seed similarity + matches user's 'starry_night' taste -> should rank #1!
            _extendedPostJson(
              503,
              score: 40,
              favCount: 25,
              artists: ['seed_artist'],
              characters: ['reynard'],
              species: ['red_fox'],
              general: ['lantern', 'starry_night'],
            ),
            // Same seed similarity, NO user taste match -> ranks below 503.
            _extendedPostJson(
              504,
              score: 40,
              favCount: 25,
              artists: ['other_artist'],
              characters: ['reynard'],
              species: ['red_fox'],
              general: ['lantern', 'plain_tag'],
            ),
            // Unrelated post -> ranks below both 503 and 504.
            _extendedPostJson(
              505,
              score: 40,
              favCount: 25,
              artists: ['random_artist'],
              characters: const [],
              species: ['dragon'],
              general: ['lava'],
            ),
            // Explicit rating post (survives on e621, filtered on e926).
            _extendedPostJson(
              506,
              rating: 'e',
              score: 80,
              favCount: 50,
              artists: ['seed_artist'],
              characters: ['reynard'],
              species: ['red_fox'],
              general: ['lantern', 'starry_night'],
            ),
          ]);
        }
        return _jsonResponse([]);
      });

      final engine = FeedEngine(
        apiClient: _clientFor(adapter),
        profileBuilder: FeedProfileBuilder(
          signalStore: store,
          blacklistRepository: blacklistRepo,
          enableRemoteHydration: false,
          now: () => now,
        ),
        signalStore: store,
        blacklistRepository: blacklistRepo,
        now: () => now,
      );

      final suggestions = await engine.fetchPostSuggestions(
        account: acc,
        seedPost: seedPost,
        excludePostIds: const {501},
        limit: 10,
      );

      // Strictly <= 2 API calls, ignoring meta/generic boilerplate in anchor query.
      expect(adapter.requests.length, lessThanOrEqualTo(2));
      expect(adapter.requests, isNotEmpty);
      final primaryQuery =
          adapter.requests.first.uri.queryParameters['tags'] ?? '';
      expect(primaryQuery, contains('reynard'));
      expect(primaryQuery, isNot(contains('hi_res')));

      final ids = suggestions.map((p) => p.id).toList();
      expect(ids, isNot(contains(500)));
      expect(ids, isNot(contains(501)));
      expect(ids, isNot(contains(502)));
      expect(ids, containsAll([503, 504, 505, 506]));
      // Personalized + seed-matched (503) beats seed-matched without profile boost (504),
      // which beats unrelated (505).
      expect(ids.indexOf(503), lessThan(ids.indexOf(504)));
      expect(ids.indexOf(504), lessThan(ids.indexOf(505)));

      // Repeat call hits in-memory cache (0 additional API requests) and honors new excludePostIds!
      final requestCountAfterFirst = adapter.requests.length;
      final cachedAgain = await engine.fetchPostSuggestions(
        account: acc,
        seedPost: seedPost,
        excludePostIds: const {501, 503},
        limit: 10,
      );
      expect(adapter.requests.length, requestCountAfterFirst);
      expect(cachedAgain.map((p) => p.id), isNot(contains(503)));
      expect(cachedAgain.map((p) => p.id), contains(504));

      // Safe-only e926 account enforces rating:s both in API queries and client-side filtering.
      final e926Acc = SiteAccount(id: 'anon_926', host: 'https://e926.net');
      final reqsBeforeSafe = adapter.requests.length;
      final safeSuggestions = await engine.fetchPostSuggestions(
        account: e926Acc,
        seedPost: seedPost,
        limit: 10,
      );
      expect(adapter.requests.length - reqsBeforeSafe, lessThanOrEqualTo(2));
      for (final req in adapter.requests.skip(reqsBeforeSafe)) {
        expect(req.uri.queryParameters['tags'], contains('rating:s'));
      }
      expect(safeSuggestions.map((p) => p.id), isNot(contains(506)));
      expect(safeSuggestions.every((p) => p.rating == 's'), isTrue);

      // Cancelled token throws ApiException(isCancelled: true).
      final cancelled = CancelToken()..cancel('aborted');
      await expectLater(
        engine.fetchPostSuggestions(
          account: acc,
          seedPost: seedPost,
          cancelToken: cancelled,
        ),
        throwsA(
          isA<ApiException>().having(
            (e) => e.isCancelled,
            'isCancelled',
            isTrue,
          ),
        ),
      );
    });
  });
}
