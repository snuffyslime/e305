import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/blacklist/blacklist_repository.dart';
import 'package:e305/data/feed/feed_models.dart';
import 'package:e305/data/feed/feed_profile.dart';
import 'package:e305/data/feed/user_signal_store.dart';
import 'package:e305/data/followed_tags/followed_tag.dart';
import 'package:e305/data/followed_tags/followed_tags_database.dart';
import 'package:e305/data/followed_tags/followed_tags_repository.dart';
import 'package:e305/data/history/view_history_database.dart';
import 'package:e305/data/history/view_history_repository.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/data/tags/tag_database.dart';
import 'package:e305/data/tags/tag_database_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

PostSummary _extendedPost(
  int id, {
  Map<PostTagCategory, List<String>> tagsByCategory = const {},
  bool isFavorited = false,
  String rating = 's',
}) {
  final detail = PostDetail(
    id: id,
    createdAt: DateTime.utc(2026, 5, 1),
    updatedAt: null,
    rating: rating,
    fileExt: 'png',
    width: 800,
    height: 600,
    fileSize: 100000,
    md5: null,
    duration: null,
    previewUrl: 'https://static1.e621.net/p/$id.jpg',
    previewWebp: null,
    sampleUrl: 'https://static1.e621.net/s/$id.jpg',
    fileUrl: 'https://static1.e621.net/$id.png',
    videoAlternates: const [],
    scoreUp: 10,
    scoreDown: 0,
    scoreTotal: 10,
    favCount: 5,
    isFavorited: isFavorited,
    ourScore: 0,
    uploaderId: 1,
    uploaderName: 'tester',
    parentId: null,
    childIds: const [],
    hasActiveChildren: false,
    poolIds: const [],
    tagsByCategory: tagsByCategory,
    description: '',
    sources: const [],
    isPending: false,
    isFlagged: false,
    isDeleted: false,
    isRatingLocked: false,
    isNoteLocked: false,
    hasActiveNotes: false,
    isStatusLocked: false,
    lockedTags: const [],
    bgColor: null,
    isCommentLocked: false,
    isCommentDisabled: false,
    hideFromAnonymous: false,
    hideFromSearchEngines: false,
    hideFavoritesList: false,
  );
  return PostSummary(
    id: id,
    fileExt: 'png',
    width: 800,
    height: 600,
    duration: null,
    previewUrl: 'https://static1.e621.net/p/$id.jpg',
    previewWebp: null,
    sampleUrl: 'https://static1.e621.net/s/$id.jpg',
    fileUrl: 'https://static1.e621.net/$id.png',
    score: 10,
    favCount: 5,
    isFavorited: isFavorited,
    rating: rating,
    preloadedDetail: detail,
  );
}

Map<String, dynamic> _extendedPostJson(
  int id, {
  String rating = 's',
  List<String> artists = const ['cool_artist'],
  List<String> general = const ['fox'],
}) => {
  'id': id,
  'created_at': '2026-05-20T12:00:00.000Z',
  'rating': rating,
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
    'score': {'up': 10, 'down': 0, 'total': 10},
    'fav_count': 5,
    'is_favorited': false,
    'vote': 0,
  },
  'tags': {'artist': artists, 'general': general},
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

void main() {
  group('FeedProfileBuilder', () {
    test('flags cold start when < 5 positive posts and no followed tags, and transitions once threshold met', () async {
      final store = UserSignalStore.inMemory();
      await store.open();
      addTearDown(store.close);

      final account = SiteAccount(id: 'anon_1', host: 'https://e621.net');
      final builder = FeedProfileBuilder(signalStore: store);

      for (var i = 1; i <= 4; i++) {
        await store.recordSignal(
          accountId: account.id,
          type: UserSignalType.favorite,
          postId: i,
          tags: ['fox'],
        );
      }

      final coldProfile = await builder.buildProfile(account);
      expect(coldProfile.positivePostCount, 4);
      expect(coldProfile.isColdStart, isTrue);

      await store.recordSignal(
        accountId: account.id,
        type: UserSignalType.favorite,
        postId: 5,
        tags: ['fox'],
      );

      final warmProfile = await builder.buildProfile(
        account,
        forceRefresh: true,
      );
      expect(warmProfile.positivePostCount, 5);
      expect(warmProfile.isColdStart, isFalse);
    });

    test(
      'applies time decay and cancels toggled favorites and votes',
      () async {
        final now = DateTime.utc(2026, 6, 1, 12, 0, 0);
        final store = UserSignalStore.inMemory(now: () => now);
        await store.open();
        addTearDown(store.close);

        final account = SiteAccount(id: 'acc_1', host: 'https://e621.net');

        // Recent favorite vs 120-day-old favorite.
        await store.recordSignal(
          accountId: account.id,
          type: UserSignalType.favorite,
          postId: 1,
          tags: ['recent_tag'],
          timestamp: now.subtract(const Duration(days: 1)),
        );
        await store.recordSignal(
          accountId: account.id,
          type: UserSignalType.favorite,
          postId: 2,
          tags: ['old_tag'],
          timestamp: now.subtract(const Duration(days: 120)),
        );

        // Favorite then unfavorite on post 3 -> 'cancelled_fav' should have 0 weight.
        await store.recordSignal(
          accountId: account.id,
          type: UserSignalType.favorite,
          postId: 3,
          tags: ['cancelled_fav'],
          timestamp: now.subtract(const Duration(days: 2)),
        );
        await store.recordSignal(
          accountId: account.id,
          type: UserSignalType.unfavorite,
          postId: 3,
          tags: ['cancelled_fav'],
          timestamp: now.subtract(const Duration(days: 1)),
        );

        // Upvote then clearVote on post 4 -> 'cancelled_vote' should have 0 weight.
        await store.recordSignal(
          accountId: account.id,
          type: UserSignalType.upvote,
          postId: 4,
          tags: ['cancelled_vote'],
          timestamp: now.subtract(const Duration(days: 2)),
        );
        await store.recordSignal(
          accountId: account.id,
          type: UserSignalType.clearVote,
          postId: 4,
          tags: ['cancelled_vote'],
          timestamp: now.subtract(const Duration(days: 1)),
        );

        final builder = FeedProfileBuilder(signalStore: store, now: () => now);
        final profile = await builder.buildProfile(account);

        expect(
          profile.tagWeights['recent_tag']!,
          greaterThan(profile.tagWeights['old_tag']! * 2.0),
        );
        expect(profile.tagWeights['cancelled_fav'] ?? 0.0, 0.0);
        expect(profile.tagWeights['cancelled_vote'] ?? 0.0, 0.0);
        expect(profile.positivePostCount, 2);
      },
    );

    test(
      'uses explicit legacy history without rewarding passive re-views',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final accounts = AccountRepository(prefs);
        final acc = await accounts.saveAndActivate(host: 'https://e621.net');

        final historyDb = ViewHistoryDatabase.inMemory();
        final historyRepo = ViewHistoryRepository(
          accountRepository: accounts,
          database: historyDb,
        );
        await historyRepo.initialize();
        addTearDown(historyRepo.dispose);

        final now = DateTime.utc(2026, 6, 1, 12, 0, 0);
        PostSummary historyPost(int id) => _extendedPost(
          id,
          isFavorited: id <= 6,
          tagsByCategory: {
            PostTagCategory.artist: const ['fav_artist'],
            PostTagCategory.species: const ['fox'],
            PostTagCategory.general: id <= 6
                ? const ['starry_sky', 'anthro']
                : const ['grid_only'],
            PostTagCategory.meta: const ['hi_res'],
          },
        );
        // Insert > 50 rows so Isolate.run branch executes cleanly.
        for (var i = 1; i <= 60; i++) {
          await historyRepo.recordView(
            historyPost(i),
            viewedAt: now.subtract(Duration(hours: i)),
          );
        }

        final store = UserSignalStore.inMemory(now: () => now);
        await store.open();
        addTearDown(store.close);

        final builder = FeedProfileBuilder(
          signalStore: store,
          viewHistoryRepository: historyRepo,
          now: () => now,
        );
        final profile = await builder.buildProfile(acc);

        expect(profile.positivePostCount, 6);
        expect(profile.tagWeights, isNot(contains('grid_only')));
        expect(profile.isColdStart, isFalse);
        // Without TagDatabaseRepository, tags_json is flat; stoplist still downweights 'anthro'.
        expect(profile.tagWeights['fav_artist'], greaterThan(0));
        expect(
          profile.tagWeights['starry_sky']!,
          greaterThan(profile.tagWeights['anthro']!),
        );
        // Meta tags receive 0.0 seeding weight and do not appear in topTags.
        expect(profile.topTags.any((t) => t.name == 'hi_res'), isFalse);
        // Co-occurrence graph connects co-occurring positive tags.
        expect(profile.cooccurrence['fox']?['starry_sky'], greaterThan(0));

        // The last of the known favorites becomes the most recently viewed one.
        // Its taste and seed priority stay linked to the favorite state.
        await historyRepo.recordView(historyPost(6), viewedAt: now);
        final refreshed = await builder.buildProfile(acc, forceRefresh: true);
        expect(refreshed.tagWeights, profile.tagWeights);
        expect(refreshed.tagPairWeights, profile.tagPairWeights);
        expect(refreshed.positiveSeedPostIds, profile.positiveSeedPostIds);
      },
    );

    test('canonicalizes aliases and applies real TF-IDF weights when TagDatabaseRepository is open', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'e305_feed_tagdb_test_',
      );
      addTearDown(() async {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      });

      final tagDbDir = Directory('${tempDir.path}/tag_db');
      await tagDbDir.create(recursive: true);

      const tagsCsv =
          'id,name,category,post_count,created_at,updated_at,is_locked\n'
          '1,canine,5,500000,2020-01-01,2026-01-01,f\n'
          '2,niche_painter,1,40,2020-01-01,2026-01-01,f\n'
          '3,hi_res,7,800000,2020-01-01,2026-01-01,f\n'
          '4,eq_artist,1,5000,2020-01-01,2026-01-01,f\n'
          '5,eq_char,4,5000,2020-01-01,2026-01-01,f\n'
          '6,eq_species,5,5000,2020-01-01,2026-01-01,f\n'
          '7,eq_general,0,5000,2020-01-01,2026-01-01,f\n'
          '8,eq_lore,8,5000,2020-01-01,2026-01-01,f\n';
      const aliasesCsv =
          'id,antecedent_name,consequent_name,created_at,status,forum_post_id,forum_topic_id,reason,updated_at,creator_id,approver_id,post_count,down_votes,meh_votes,up_votes\n'
          '10,doggy,canine,2020-01-01,active,1,1,alias,2020-01-02,1,1,500000,0,0,10\n';

      final tagsGz = File('${tempDir.path}/tags.csv.gz');
      final aliasesGz = File('${tempDir.path}/aliases.csv.gz');
      await tagsGz.writeAsBytes(gzip.encode(utf8.encode(tagsCsv)));
      await aliasesGz.writeAsBytes(gzip.encode(utf8.encode(aliasesCsv)));
      await TagDatabase.buildFromGzipFiles(
        tagsGzPath: tagsGz.path,
        aliasesGzPath: aliasesGz.path,
        outputDbPath: '${tagDbDir.path}/tags_v1.sqlite',
      );

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final tagDbRepo = TagDatabaseRepository(
        prefs: prefs,
        fetchExports: (_) async => const [],
        baseDirectoryProvider: () async => tempDir,
      );
      await tagDbRepo.initialize();
      expect(tagDbRepo.hasOpenLocalDatabase, isTrue);

      final store = UserSignalStore.inMemory();
      await store.open();
      addTearDown(store.close);

      final acc = SiteAccount(id: 'acc_1', host: 'https://e621.net');
      await store.recordSignal(
        accountId: acc.id,
        type: UserSignalType.favorite,
        postId: 1,
        tags: [
          'doggy',
          'niche_painter',
          'hi_res',
          'eq_artist',
          'eq_char',
          'eq_species',
          'eq_general',
          'eq_lore',
        ],
      );

      final builder = FeedProfileBuilder(
        signalStore: store,
        tagDatabaseRepository: tagDbRepo,
      );
      final profile = await builder.buildProfile(acc);

      // 'doggy' alias resolved to canonical 'canine' with species category.
      expect(profile.tagWeights.containsKey('doggy'), isFalse);
      expect(profile.tagWeights['canine'], greaterThan(0));
      expect(profile.tagCategories['canine'], PostTagCategory.species);
      // Low postCount artist 'niche_painter' gets much higher TF-IDF + category weight than high-count 'canine'.
      expect(
        profile.tagWeights['niche_painter']!,
        greaterThan(profile.tagWeights['canine']!),
      );
      // Equal-count category hierarchy: artist (1.4) > character (1.3) > species (1.2) > general (1.0) > lore (0.8).
      expect(
        profile.tagWeights['eq_artist']!,
        greaterThan(profile.tagWeights['eq_char']!),
      );
      expect(
        profile.tagWeights['eq_char']!,
        greaterThan(profile.tagWeights['eq_species']!),
      );
      expect(
        profile.tagWeights['eq_species']!,
        greaterThan(profile.tagWeights['eq_general']!),
      );
      expect(
        profile.tagWeights['eq_general']!,
        greaterThan(profile.tagWeights['eq_lore']!),
      );
      expect(profile.topTags.any((t) => t.name == 'hi_res'), isFalse);
    });

    test('handles FollowedTagsRepository single & combined rules and excludes BlacklistRepository rules', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      final acc = await accounts.saveAndActivate(host: 'https://e621.net');
      final otherAcc = await accounts.saveAndActivate(host: 'https://e926.net');
      await accounts.activate(acc.id);

      final settingsRepo = SettingsRepository(prefs);
      await settingsRepo.load();
      await settingsRepo.setFollowedTagsSyncMode(FollowedTagsSyncMode.local);

      final dummyAdapter = _RoutingStubAdapter((_) async => _jsonResponse([]));
      final apiClient = E621ApiClient(
        dio: Dio()..httpClientAdapter = dummyAdapter,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        retryDelay: Duration.zero,
      );

      final followedDb = FollowedTagsDatabase.inMemory();
      final followedRepo = FollowedTagsRepository(
        accountRepository: accounts,
        settingsRepository: settingsRepo,
        apiClient: apiClient,
        database: followedDb,
      );
      await followedRepo.initialize();
      addTearDown(followedRepo.dispose);

      await followedRepo.followTag('dragon\nfox paws\nwolf -feral');

      final blacklistRepo = BlacklistRepository(prefs);
      await blacklistRepo.saveRules(
        acc,
        'gore\n*cub*\n~feral ~macro',
        syncToServer: false,
      );
      // Switch blacklist active account away from `acc` to verify rawRulesForAccount fallback!
      blacklistRepo.loadLocalRules(otherAcc);

      final store = UserSignalStore.inMemory();
      await store.open();
      addTearDown(store.close);
      await store.recordSignal(
        accountId: acc.id,
        type: UserSignalType.favorite,
        postId: 77,
        tags: ['fox', 'gore', 'young_cub_tag', 'feral', 'dragon'],
      );

      final builder = FeedProfileBuilder(
        signalStore: store,
        followedTagsRepository: followedRepo,
        blacklistRepository: blacklistRepo,
      );
      final profile = await builder.buildProfile(acc);

      expect(profile.isColdStart, isFalse);
      expect(profile.followedSingleTags, contains('dragon'));
      expect(
        profile.combinedFollowedRules,
        containsAll(['fox paws', 'wolf -feral']),
      );
      expect(profile.tagWeights['paws'], greaterThan(0));
      expect(profile.cooccurrence['fox']?['paws'], greaterThan(0));

      // Blacklisted single, OR, and wildcard tags are excluded from positive weights & marked negative.
      expect(profile.tagWeights.containsKey('gore'), isFalse);
      expect(profile.tagWeights.containsKey('young_cub_tag'), isFalse);
      expect(profile.tagWeights.containsKey('feral'), isFalse);
      expect(profile.negativeTags, containsAll(['gore', 'feral']));
    });

    test('hydrates signed-in remote settings/favorites/votes with TTL caching and tolerates offline errors', () async {
      var apiCalls = 0;
      final adapter = _RoutingStubAdapter((options) async {
        apiCalls++;
        if (options.uri.path == '/users/me.json') {
          return _jsonResponse({
            'id': 9,
            'name': 'alice',
            'favorite_tags': 'painted_bg scenic',
            'blacklisted_tags': '',
            'enable_safe_mode': true,
          });
        }
        if (options.uri.path == '/favorites.json') {
          expect(
            int.parse(options.uri.queryParameters['limit']!),
            greaterThan(40),
          );
          return _jsonResponse([
            _extendedPostJson(
              901,
              rating: 's',
              artists: ['remote_artist'],
              general: ['moonlight'],
            ),
            _extendedPostJson(904, rating: 's', general: ['dawnlight']),
            // Unsafe rating should be ignored when enable_safe_mode is true.
            _extendedPostJson(
              902,
              rating: 'e',
              artists: ['unsafe_artist'],
              general: ['nsfw_tag'],
            ),
          ]);
        }
        if (options.uri.path == '/posts.json') {
          final tags = options.uri.queryParameters['tags'] ?? '';
          if (tags.contains('votedup:me')) {
            return _jsonResponse([
              _extendedPostJson(
                903,
                rating: 's',
                artists: ['upvoted_artist'],
                general: ['sunbeam'],
              ),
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

      var now = DateTime.utc(2026, 6, 1, 12, 0, 0);
      final store = UserSignalStore.inMemory(now: () => now);
      await store.open();
      addTearDown(store.close);

      final signedIn = SiteAccount(
        id: 'signed_1',
        host: 'https://e621.net',
        username: 'alice',
        apiKey: 'secret',
      );

      final builder = FeedProfileBuilder(
        signalStore: store,
        apiClient: apiClient,
        enableRemoteHydration: true,
        hydrationTtl: const Duration(hours: 6),
        now: () => now,
      );

      final profile1 = await builder.buildProfile(signedIn);
      expect(apiCalls, 3);
      expect(profile1.safeModeEnabled, isTrue);
      expect(profile1.tagWeights['painted_bg'], greaterThan(0));
      expect(profile1.tagWeights['remote_artist'], greaterThan(0));
      expect(profile1.tagWeights['upvoted_artist'], greaterThan(0));
      expect(profile1.tagWeights.containsKey('unsafe_artist'), isFalse);

      // Force profile rebuild within TTL -> uses SQLite hydration cache (0 extra API calls).
      builder.invalidateCache(signedIn.id);
      final profile2 = await builder.buildProfile(signedIn);
      expect(apiCalls, 3);
      expect(profile2.tagWeights['remote_artist'], greaterThan(0));

      await store.recordSignal(
        accountId: signedIn.id,
        type: UserSignalType.unfavorite,
        postId: 901,
        tags: const ['moonlight'],
      );
      await store.recordSignal(
        accountId: signedIn.id,
        type: UserSignalType.clearVote,
        postId: 903,
      );
      final updated = await builder.buildProfile(signedIn);
      expect(updated.tagWeights, isNot(contains('moonlight')));
      expect(updated.tagWeights, isNot(contains('sunbeam')));
      expect(apiCalls, 3);

      // Offline / 500 error after TTL expiry must still return valid profile without throwing.
      now = now.add(const Duration(hours: 7));
      final failingAdapter = _RoutingStubAdapter(
        (_) async => _jsonResponse({'success': false}, statusCode: 500),
      );
      final failingBuilder = FeedProfileBuilder(
        signalStore: store,
        apiClient: E621ApiClient(
          dio: Dio()..httpClientAdapter = failingAdapter,
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
          retryDelay: Duration.zero,
        ),
        now: () => now,
      );
      final offlineProfile = await failingBuilder.buildProfile(signedIn);
      expect(offlineProfile.accountId, signedIn.id);
      expect(offlineProfile.safeModeEnabled, isTrue);
      expect(offlineProfile.favoriteTagWeights, contains('dawnlight'));
      expect(offlineProfile.favoriteTagWeights, isNot(contains('moonlight')));
    });

    test(
      'samples safe host favorites without using slots for hidden ratings',
      () async {
        final account = SiteAccount(
          id: 'safe-favorites',
          host: 'https://e926.net',
          username: 'alice',
          apiKey: 'test-key',
        );
        final adapter = _RoutingStubAdapter((options) async {
          if (options.uri.path == '/users/me.json') {
            return _jsonResponse({
              'id': 9,
              'name': 'alice',
              'enable_safe_mode': false,
            });
          }
          if (options.uri.queryParameters['tags'] ==
              'fav:alice rating:s status:active') {
            return _jsonResponse([
              _extendedPostJson(
                901,
                rating: 's',
                general: const ['safely_favorited'],
              ),
              _extendedPostJson(
                902,
                rating: 'q',
                general: const ['outside_safe_mode'],
              ),
            ]);
          }
          return _jsonResponse([]);
        });
        final store = UserSignalStore.inMemory();
        addTearDown(store.close);
        final builder = FeedProfileBuilder(
          signalStore: store,
          apiClient: E621ApiClient(
            dio: Dio()..httpClientAdapter = adapter,
            rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
            retryDelay: Duration.zero,
          ),
        );

        final profile = await builder.buildProfile(account);
        expect(profile.safeModeEnabled, isTrue);
        expect(profile.favoritePostIds, {901});
        expect(profile.favoriteTagWeights, contains('safely_favorited'));
        expect(
          profile.favoriteTagWeights,
          isNot(contains('outside_safe_mode')),
        );
        expect(adapter.requests, hasLength(3));
        expect(
          adapter.requests.any(
            (request) => request.uri.path == '/favorites.json',
          ),
          isFalse,
        );
        final sample = adapter.requests.singleWhere(
          (request) =>
              request.uri.queryParameters['tags']?.startsWith('fav:') ?? false,
        );
        expect(sample.uri.host, 'e926.net');
        expect(sample.uri.path, '/posts.json');
        expect(sample.uri.queryParameters['limit'], '160');
        expect(sample.headers['Authorization'], account.authorizationHeader);

        await builder.buildProfile(account, forceRefresh: true);
        expect(adapter.requests, hasLength(3));
      },
    );

    test('does not flip isColdStart on tagless, meta-only, or all-blacklisted history rows', () async {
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

      final blacklistRepo = BlacklistRepository(prefs);
      await blacklistRepo.setEnabled(true);
      await blacklistRepo.saveRules(acc, 'only_blocked', syncToServer: false);

      // Record 6 history posts with only meta/empty/blacklisted tags.
      for (var i = 1; i <= 6; i++) {
        await historyRepo.recordView(
          _extendedPost(
            i,
            tagsByCategory: i <= 2
                ? const {}
                : {
                    PostTagCategory.meta: const ['hi_res'],
                    PostTagCategory.general: const ['only_blocked'],
                  },
          ),
        );
      }

      final store = UserSignalStore.inMemory();
      await store.open();
      addTearDown(store.close);

      final builder = FeedProfileBuilder(
        signalStore: store,
        viewHistoryRepository: historyRepo,
        blacklistRepository: blacklistRepo,
      );
      final profile = await builder.buildProfile(acc);
      expect(profile.positivePostCount, 0);
      expect(profile.topTags, isEmpty);
      expect(profile.isColdStart, isTrue);
    });

    test('canonicalizes aliased blacklist tags and excludes canonical target from topTags', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'e305_feed_alias_bl_test_',
      );
      addTearDown(() async {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      });

      final tagDbDir = Directory('${tempDir.path}/tag_db');
      await tagDbDir.create(recursive: true);

      const tagsCsv =
          'id,name,category,post_count,created_at,updated_at,is_locked\n'
          '1,canine,5,50000,2020-01-01,2026-01-01,f\n'
          '2,fox,5,40000,2020-01-01,2026-01-01,f\n';
      const aliasesCsv =
          'id,antecedent_name,consequent_name,created_at,status,forum_post_id,forum_topic_id,reason,updated_at,creator_id,approver_id,post_count,down_votes,meh_votes,up_votes\n'
          '10,doggy,canine,2020-01-01,active,1,1,alias,2020-01-02,1,1,50000,0,0,10\n';

      final tagsGz = File('${tempDir.path}/tags.csv.gz');
      final aliasesGz = File('${tempDir.path}/aliases.csv.gz');
      await tagsGz.writeAsBytes(gzip.encode(utf8.encode(tagsCsv)));
      await aliasesGz.writeAsBytes(gzip.encode(utf8.encode(aliasesCsv)));
      await TagDatabase.buildFromGzipFiles(
        tagsGzPath: tagsGz.path,
        aliasesGzPath: aliasesGz.path,
        outputDbPath: '${tagDbDir.path}/tags_v1.sqlite',
      );

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final tagDbRepo = TagDatabaseRepository(
        prefs: prefs,
        fetchExports: (_) async => const [],
        baseDirectoryProvider: () async => tempDir,
      );
      await tagDbRepo.initialize();

      final blacklistRepo = BlacklistRepository(prefs);
      final acc = SiteAccount(id: 'acc_alias_bl', host: 'https://e621.net');
      await blacklistRepo.setEnabled(true);
      // User blacklists the alias 'doggy'.
      await blacklistRepo.saveRules(acc, 'doggy', syncToServer: false);

      final store = UserSignalStore.inMemory();
      await store.open();
      addTearDown(store.close);
      await store.recordSignal(
        accountId: acc.id,
        type: UserSignalType.favorite,
        postId: 1,
        tags: ['canine', 'fox'],
      );

      final builder = FeedProfileBuilder(
        signalStore: store,
        tagDatabaseRepository: tagDbRepo,
        blacklistRepository: blacklistRepo,
      );
      final profile = await builder.buildProfile(acc);
      expect(profile.tagWeights.containsKey('canine'), isFalse);
      expect(profile.negativeTags, contains('canine'));
      expect(profile.tagWeights['fox'], greaterThan(0));
    });

    test('protects common liked tags from single post-level feedDismiss and deduplicates downloads/search queries', () async {
      var now = DateTime.utc(2026, 6, 1, 12, 0, 0);
      final store = UserSignalStore.inMemory(now: () => now);
      await store.open();
      addTearDown(store.close);

      final acc = SiteAccount(id: 'acc_dedup', host: 'https://e621.net');

      // Single post-level dismiss on a neutral tag should NOT poison negativeTags
      // (score > -1.5), and common liked tags remain positive.
      await store.recordSignal(
        accountId: acc.id,
        type: UserSignalType.favorite,
        postId: 1,
        tags: ['fox', 'starry_sky'],
        timestamp: now,
      );
      await store.recordSignal(
        accountId: acc.id,
        type: UserSignalType.feedDismiss,
        postId: 2,
        tags: ['fox', 'neutral_tag'],
        timestamp: now,
      );

      // Duplicate download signals for post 10 should count only once.
      await store.recordSignal(
        accountId: acc.id,
        type: UserSignalType.download,
        postId: 10,
        tags: ['dl_tag'],
        timestamp: now,
      );
      await store.recordSignal(
        accountId: acc.id,
        type: UserSignalType.download,
        postId: 10,
        tags: ['dl_tag'],
        timestamp: now.add(const Duration(seconds: 5)),
      );
      // Single download on post 11 for baseline comparison.
      await store.recordSignal(
        accountId: acc.id,
        type: UserSignalType.download,
        postId: 11,
        tags: ['dl_single'],
        timestamp: now,
      );

      // Duplicate searchQuery within 30 minutes should count only once.
      await store.recordSignal(
        accountId: acc.id,
        type: UserSignalType.searchQuery,
        queryText: 'moonlight',
        timestamp: now,
      );
      await store.recordSignal(
        accountId: acc.id,
        type: UserSignalType.searchQuery,
        queryText: 'moonlight',
        timestamp: now.add(const Duration(minutes: 5)),
      );
      await store.recordSignal(
        accountId: acc.id,
        type: UserSignalType.searchQuery,
        queryText: 'sunbeam',
        timestamp: now,
      );

      final builder = FeedProfileBuilder(signalStore: store, now: () => now);
      final profile = await builder.buildProfile(acc);
      expect(profile.negativeTags.contains('fox'), isFalse);
      expect(profile.negativeTags.contains('neutral_tag'), isFalse);
      expect(profile.tagWeights['fox'], greaterThan(0));
      expect(
        profile.tagWeights['dl_tag']!,
        closeTo(profile.tagWeights['dl_single']!, 0.01),
      );
      expect(
        profile.tagWeights['moonlight']!,
        closeTo(profile.tagWeights['sunbeam']!, 0.01),
      );
    });

    test(
      'caches empty signed-in /users/me.json hydration response for 6h TTL',
      () async {
        var apiCalls = 0;
        final adapter = _RoutingStubAdapter((options) async {
          apiCalls++;
          if (options.uri.path == '/users/me.json') {
            return _jsonResponse({
              'id': 11,
              'name': 'empty_user',
              'favorite_tags': '',
              'blacklisted_tags': '',
              'enable_safe_mode': false,
            });
          }
          return _jsonResponse([]);
        });

        final apiClient = E621ApiClient(
          dio: Dio()..httpClientAdapter = adapter,
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
          retryDelay: Duration.zero,
        );
        final now = DateTime.utc(2026, 6, 1, 12, 0, 0);
        final store = UserSignalStore.inMemory(now: () => now);
        await store.open();
        addTearDown(store.close);

        final signedIn = SiteAccount(
          id: 'signed_empty',
          host: 'https://e621.net',
          username: 'empty_user',
          apiKey: 'secret',
        );
        final builder = FeedProfileBuilder(
          signalStore: store,
          apiClient: apiClient,
          enableRemoteHydration: true,
          hydrationTtl: const Duration(hours: 6),
          now: () => now,
        );

        await builder.buildProfile(signedIn);
        expect(apiCalls, 3);

        builder.invalidateCache(signedIn.id);
        await builder.buildProfile(signedIn);
        expect(apiCalls, 3);
      },
    );

    test('normalizes co-occurrence with Ochiai cosine so niche pairs beat ubiquitous high-frequency tags', () async {
      final now = DateTime.utc(2026, 6, 1, 12, 0, 0);
      final store = UserSignalStore.inMemory(now: () => now);
      await store.open();
      addTearDown(store.close);

      final acc = SiteAccount(id: 'acc_ochiai', host: 'https://e621.net');

      // 'ubiq' appears in 80 unrelated posts AND 5 posts with 'niche_a'.
      // 'niche_b' appears ONLY in 5 posts with 'niche_a' (tight coupling).
      for (var i = 1; i <= 5; i++) {
        await store.recordSignal(
          accountId: acc.id,
          type: UserSignalType.favorite,
          postId: i,
          tags: ['niche_a', 'niche_b', 'ubiq'],
          timestamp: now,
        );
      }
      for (var i = 6; i <= 85; i++) {
        await store.recordSignal(
          accountId: acc.id,
          type: UserSignalType.favorite,
          postId: i,
          tags: ['ubiq', 'other_$i'],
          timestamp: now,
        );
      }

      final builder = FeedProfileBuilder(signalStore: store, now: () => now);
      final profile = await builder.buildProfile(acc);
      final neighborsOfA = profile.cooccurrence['niche_a']!;
      expect(neighborsOfA['niche_b'], isNotNull);
      expect(neighborsOfA['ubiq'], isNotNull);
      expect(neighborsOfA['niche_b']!, greaterThan(neighborsOfA['ubiq']!));
    });

    test('extracts distinctive co-occurrences and ignores rapid browsing', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'e305_feed_bigram_test_',
      );
      addTearDown(() async {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      });

      final tagDbDir = Directory('${tempDir.path}/tag_db');
      await tagDbDir.create(recursive: true);

      const tagsCsv =
          'id,name,category,post_count,created_at,updated_at,is_locked\n'
          '1,hero_fox,4,250,2020-01-01,2026-01-01,f\n'
          '2,red_fox,5,4500,2020-01-01,2026-01-01,f\n'
          '3,star_painter,1,300,2020-01-01,2026-01-01,f\n'
          '4,anthro,0,1500000,2020-01-01,2026-01-01,f\n'
          '5,fur,0,1200000,2020-01-01,2026-01-01,f\n'
          '6,solo,0,1100000,2020-01-01,2026-01-01,f\n'
          '7,recent_theme,0,800,2020-01-01,2026-01-01,f\n'
          '8,older_theme,0,800,2020-01-01,2026-01-01,f\n'
          '9,skipped_theme,0,900,2020-01-01,2026-01-01,f\n';
      const aliasesCsv =
          'id,antecedent_name,consequent_name,created_at,status,forum_post_id,forum_topic_id,reason,updated_at,creator_id,approver_id,post_count,down_votes,meh_votes,up_votes\n';

      final tagsGz = File('${tempDir.path}/tags.csv.gz');
      final aliasesGz = File('${tempDir.path}/aliases.csv.gz');
      await tagsGz.writeAsBytes(gzip.encode(utf8.encode(tagsCsv)));
      await aliasesGz.writeAsBytes(gzip.encode(utf8.encode(aliasesCsv)));
      await TagDatabase.buildFromGzipFiles(
        tagsGzPath: tagsGz.path,
        aliasesGzPath: aliasesGz.path,
        outputDbPath: '${tagDbDir.path}/tags_v1.sqlite',
      );

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final tagDbRepo = TagDatabaseRepository(
        prefs: prefs,
        fetchExports: (_) async => const [],
        baseDirectoryProvider: () async => tempDir,
      );
      await tagDbRepo.initialize();

      final now = DateTime.utc(2026, 6, 1, 12, 0, 0);
      final store = UserSignalStore.inMemory(now: () => now);
      await store.open();
      addTearDown(store.close);
      final acc = SiteAccount(id: 'acc_bigram', host: 'https://e621.net');

      // 5 favorites with specific (character, species, artist) + generic (anthro, fur, solo).
      for (var i = 1; i <= 5; i++) {
        await store.recordSignal(
          accountId: acc.id,
          type: UserSignalType.favorite,
          postId: i,
          tags: [
            'hero_fox',
            'red_fox',
            'star_painter',
            'anthro',
            'fur',
            'solo',
          ],
          timestamp: now.subtract(Duration(hours: i)),
        );
      }

      // Compare recency momentum: today's favorite vs 30-day-old favorite (same postCount).
      await store.recordSignal(
        accountId: acc.id,
        type: UserSignalType.favorite,
        postId: 20,
        tags: ['recent_theme'],
        timestamp: now,
      );
      await store.recordSignal(
        accountId: acc.id,
        type: UserSignalType.favorite,
        postId: 21,
        tags: ['older_theme'],
        timestamp: now.subtract(const Duration(days: 30)),
      );

      // Rapid skip: post 30 opened then immediately moved to post 31 after 1.5s.
      await store.recordSignal(
        accountId: acc.id,
        type: UserSignalType.viewerOpen,
        postId: 30,
        tags: ['skipped_theme'],
        timestamp: now.subtract(const Duration(seconds: 10)),
      );
      await store.recordSignal(
        accountId: acc.id,
        type: UserSignalType.viewerOpen,
        postId: 31,
        tags: ['recent_theme'],
        timestamp: now.subtract(const Duration(seconds: 8, milliseconds: 500)),
      );

      final builder = FeedProfileBuilder(
        signalStore: store,
        tagDatabaseRepository: tagDbRepo,
        now: () => now,
      );
      final profile = await builder.buildProfile(acc);

      // Sharp IDF: specific character/species/artist crush generic anthro/fur/solo (>10x).
      expect(
        profile.tagWeights['hero_fox']!,
        greaterThan(profile.tagWeights['anthro']! * 10.0),
      );
      expect(
        profile.tagWeights['red_fox']!,
        greaterThan(profile.tagWeights['fur']! * 5.0),
      );

      // Bigram pair affinities: (hero_fox, red_fox) & (star_painter, red_fox)
      // vastly outrank generic (anthro, fur).
      expect(profile.topTagPairs, isNotEmpty);
      final charSpeciesKey = FeedTagPair.canonicalKey('hero_fox', 'red_fox');
      final artistSpeciesKey = FeedTagPair.canonicalKey(
        'star_painter',
        'red_fox',
      );
      final genericPairKey = FeedTagPair.canonicalKey('anthro', 'fur');
      expect(profile.tagPairWeights[charSpeciesKey], greaterThan(0));
      expect(profile.tagPairWeights[artistSpeciesKey], greaterThan(0));
      expect(
        profile.tagPairWeights[charSpeciesKey]!,
        greaterThan((profile.tagPairWeights[genericPairKey] ?? 0.0) * 10.0),
      );

      // Artist weights populated.
      expect(profile.artistWeights['star_painter'], greaterThan(0));

      // Two-timescale recency momentum strongly lifts today's favorite over 30d old.
      expect(
        profile.tagWeights['recent_theme']!,
        greaterThan(profile.tagWeights['older_theme']! * 2.0),
      );

      // Passive opens are neutral in both directions.
      expect(profile.tagWeights.containsKey('skipped_theme'), isFalse);
      expect(profile.negativeTagWeights.containsKey('skipped_theme'), isFalse);
    });
  });
}
