import 'package:dio/dio.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/followed_tags/followed_tag.dart';
import 'package:e305/data/followed_tags/followed_tags_database.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/posts/search_filters.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);
}

SyncedPost _makeSyncedPost({
  required int id,
  List<String> artists = const ['alice_artist'],
  List<String> extraTags = const ['fox'],
  String rating = 's',
  String ext = 'png',
  int score = 10,
  int favCount = 5,
}) {
  return SyncedPost(
    summary: PostSummary(
      id: id,
      fileExt: ext,
      width: 800,
      height: 600,
      duration: null,
      previewUrl: 'https://static1.e621.net/data/preview/$id.jpg',
      previewWebp: null,
      sampleUrl: 'https://static1.e621.net/data/sample/$id.jpg',
      fileUrl: 'https://static1.e621.net/data/$id.$ext',
      score: score,
      favCount: favCount,
      isFavorited: false,
      rating: rating,
    ),
    artists: artists,
    allTags: {...artists, ...extraTags}.toList()..sort(),
  );
}

void main() {
  group('Followed tag utilities', () {
    test('formatSyncIntervalLabel formats all presets and custom values', () {
      expect(formatSyncIntervalLabel(null), 'Off');
      expect(formatSyncIntervalLabel(0), 'Off');
      expect(formatSyncIntervalLabel(15), '15 min');
      expect(formatSyncIntervalLabel(30), '30 min');
      expect(formatSyncIntervalLabel(60), '60 min');
      expect(formatSyncIntervalLabel(180), '3 hours');
      expect(formatSyncIntervalLabel(360), '6 hours');
      expect(formatSyncIntervalLabel(720), '12 hours');
      expect(formatSyncIntervalLabel(1440), '1 day');
      expect(formatSyncIntervalLabel(90), '1h 30m');
      expect(formatSyncIntervalLabel(2880), '2 days');
    });

    test('tallyArtistPostCounts counts artists, ignores meta-artist warnings, and falls back', () {
      final posts = [
        _makeSyncedPost(id: 1, artists: ['zeta_art', 'conditional_dnp']),
        _makeSyncedPost(id: 2, artists: ['alpha_art']),
        _makeSyncedPost(id: 3, artists: ['zeta_art', 'alpha_art']),
        // Duplicate ID ignored
        _makeSyncedPost(id: 3, artists: ['zeta_art']),
        // Post with no artist falls back to matching followed tag
        _makeSyncedPost(id: 4, artists: const [], extraTags: ['canine', 'fox']),
        // Post with neither artist nor matched followed tag -> unknown_artist
        _makeSyncedPost(id: 5, artists: const [], extraTags: ['solo']),
      ];

      final counts = tallyArtistPostCounts(posts, followedTags: {'fox'});
      expect(counts.keys.toList(), ['alpha_art', 'zeta_art', 'fox', 'unknown_artist']);
      expect(counts['alpha_art'], 2);
      expect(counts['zeta_art'], 2);
      expect(counts['fox'], 1);
      expect(counts['unknown_artist'], 1);
    });

    test('combined followed tag rule helpers normalize, split lines, and require ALL tags', () {
      expect(normalizeFollowedTagRule('  Fox   Paws  fox '), 'fox paws');
      expect(isCombinedFollowedTagRule('fox'), isFalse);
      expect(isCombinedFollowedTagRule('fox paws'), isTrue);

      expect(
        parseFollowedTagLines('fox paws\n  wolf \nFOX   paws\n\nred_panda'),
        ['fox paws', 'wolf', 'red_panda'],
      );

      expect(matchesFollowedTagRule({'fox', 'paws', 'solo'}, 'fox paws'), isTrue);
      expect(matchesFollowedTagRule({'fox', 'solo'}, 'fox paws'), isFalse);
      expect(matchesFollowedTagRule({'paws', 'solo'}, 'fox paws'), isFalse);
      expect(
        matchesFollowedTagRule({'fox', 'paws', 'cat'}, 'fox paws -cat'),
        isFalse,
      );
      expect(
        matchesFollowedTagRule({'fox', 'paws'}, 'fox paws -cat'),
        isTrue,
      );
    });

    test('SearchQueryTagEditor adds, removes, and excludes tags cleanly', () {
      expect(SearchQueryTagEditor.containsTag('fox canine', 'fox'), isTrue);
      expect(SearchQueryTagEditor.containsTag('fox canine', 'wolf'), isFalse);
      expect(SearchQueryTagEditor.containsExcludedTag('fox -wolf', 'wolf'), isTrue);

      expect(SearchQueryTagEditor.addTag('fox', 'wolf'), 'fox wolf');
      expect(SearchQueryTagEditor.addTag('fox -wolf', 'wolf'), 'fox wolf');
      expect(SearchQueryTagEditor.removeTag('fox wolf canine', 'wolf'), 'fox canine');
      expect(SearchQueryTagEditor.excludeTag('fox wolf', 'wolf'), 'fox -wolf');
      expect(SearchQueryTagEditor.removeExcludedTag('fox -wolf', 'wolf'), 'fox');
    });
  });

  group('SettingsRepository followed tags persistence', () {
    test('defaults to server sync mode and Off interval, persists updates & clamps custom', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = SettingsRepository(prefs);
      await repo.load();

      expect(repo.settings.followedTagsSyncMode, FollowedTagsSyncMode.server);
      expect(repo.settings.followedTagsSyncIntervalMinutes, isNull);

      await repo.setFollowedTagsSyncMode(FollowedTagsSyncMode.local);
      await repo.setFollowedTagsSyncIntervalMinutes(10); // below 15 -> clamped to 15

      final reloaded = SettingsRepository(prefs);
      await reloaded.load();
      expect(reloaded.settings.followedTagsSyncMode, FollowedTagsSyncMode.local);
      expect(reloaded.settings.followedTagsSyncIntervalMinutes, 15);

      await reloaded.setFollowedTagsSyncIntervalMinutes(null);
      final offReload = SettingsRepository(prefs);
      await offReload.load();
      expect(offReload.settings.followedTagsSyncIntervalMinutes, isNull);
    });
  });

  group('FollowedTagsDatabase (SQLite)', () {
    late FollowedTagsDatabase db;

    setUp(() async {
      db = FollowedTagsDatabase.inMemory();
      await db.open();
    });

    tearDown(() => db.close());

    test('stores local tags per account and returns them sorted alphabetically', () {
      db.upsertLocalTag('acc1', 'wolf', category: 5);
      db.upsertLocalTag('acc1', 'artist_a', category: 1);
      db.upsertLocalTag('acc1', 'Fox', category: 5);
      db.upsertLocalTag('acc2', 'cat', category: 5);

      final acc1Tags = db.getLocalTags('acc1');
      expect(acc1Tags.map((t) => t.name).toList(), ['artist_a', 'fox', 'wolf']);
      expect(acc1Tags.first.category, 1);

      expect(db.getLocalTags('acc2').map((t) => t.name).toList(), ['cat']);

      db.deleteLocalTag('acc1', 'fox');
      expect(db.getLocalTags('acc1').map((t) => t.name).toList(), ['artist_a', 'wolf']);
    });

    test('caches posts, pages newest-first, filters locally, and updates watermark monotonically', () {
      db.upsertCachedPosts('acc1', [
        _makeSyncedPost(id: 100, artists: ['a1'], extraTags: ['fox'], rating: 's', score: 20),
        _makeSyncedPost(id: 102, artists: ['a2'], extraTags: ['wolf'], rating: 'q', score: 5),
        _makeSyncedPost(id: 101, artists: ['a1'], extraTags: ['fox', 'blue'], rating: 's', score: 90),
      ]);

      final page1 = db.queryCachedPostsPage(accountId: 'acc1', page: 1, limit: 2);
      expect(page1.map((p) => p.id).toList(), [102, 101]);

      final page2 = db.queryCachedPostsPage(accountId: 'acc1', page: 2, limit: 2);
      expect(page2.map((p) => p.id).toList(), [100]);

      final filtered = db.queryCachedPostsPage(
        accountId: 'acc1',
        page: 1,
        limit: 10,
        extraQuery: 'fox -blue',
        filters: const SearchFilters(ratings: {'s'}),
      );
      expect(filtered.map((p) => p.id).toList(), [100]);

      final sortedByScore = db.queryCachedPostsPage(
        accountId: 'acc1',
        page: 1,
        limit: 10,
        filters: const SearchFilters(order: 'score'),
      );
      expect(sortedByScore.map((p) => p.id).toList(), [101, 100, 102]);

      db.saveSyncMeta('acc1', lastSeenPostId: 102);
      db.saveSyncMeta('acc1', lastSeenPostId: 50); // never regresses
      expect(db.getSyncMeta('acc1').lastSeenPostId, 102);
    });

    test('combined followed tag rule in SQLite only returns posts containing ALL required tags', () {
      db.upsertLocalTag('acc1', 'Fox   Paws');
      expect(db.getLocalTags('acc1').map((t) => t.name).toList(), ['fox paws']);

      db.upsertCachedPosts('acc1', [
        _makeSyncedPost(id: 201, artists: const [], extraTags: ['fox']),
        _makeSyncedPost(id: 202, artists: const [], extraTags: ['paws']),
        _makeSyncedPost(id: 203, artists: const [], extraTags: ['fox', 'paws']),
        _makeSyncedPost(id: 204, artists: const [], extraTags: ['fox', 'paws', 'solo']),
      ]);

      final matching = db.queryCachedPostsPage(
        accountId: 'acc1',
        page: 1,
        limit: 10,
        activeFollowedTags: {'fox paws'},
      );
      expect(matching.map((p) => p.id).toList(), [204, 203]);

      db.deleteLocalTag('acc1', 'fox paws');
      expect(db.getLocalTags('acc1'), isEmpty);
    });
  });

  group('E621ApiClient tag subscriptions & extended posts', () {
    test('parses GET/POST/DELETE /tag_subscriptions.json and mode=extended posts', () async {
      final requests = <RequestOptions>[];
      final dio = Dio();
      dio.httpClientAdapter = _StubAdapter((options) async {
        requests.add(options);
        if (options.path.endsWith('/tag_subscriptions.json') &&
            options.method == 'GET') {
          return ResponseBody.fromString(
            '[{"id":11,"tag_id":500,"tag_name":"zeta_art","category":1,"created_at":"2026-11-20T10:00:00Z"},'
            '{"id":12,"tag_id":501,"tag_name":"alpha_fox","category":5,"created_at":"2026-11-20T11:00:00Z"}]',
            200,
            headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
          );
        }
        if (options.path.endsWith('/tag_subscriptions.json') &&
            options.method == 'POST') {
          return ResponseBody.fromString(
            '{"added":[{"id":15,"tag_id":600,"tag_name":"canine","category":5,"created_at":"2026-11-20T12:00:00Z"}],'
            '"skipped":[{"name":"bogus_tag","reason":"does not exist"}]}',
            200,
            headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
          );
        }
        if (options.path.endsWith('/tag_subscriptions/15.json') &&
            options.method == 'DELETE') {
          return ResponseBody.fromString('', 204);
        }
        if (options.path.endsWith('/posts.json')) {
          return ResponseBody.fromString(
            '[{"id":999,"rating":"s","files":{"meta":{"ext":"png"},"original":{"width":400,"height":300,"url":"https://e/999.png"}},"stats":{"score":{"total":42},"fav_count":7},"tags":{"artist":["cool_artist"],"species":["fox"]}}]',
            200,
            headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
          );
        }
        return ResponseBody.fromString('{}', 404);
      });

      final client = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      final account = SiteAccount(
        id: 'signed',
        host: 'https://e621.net',
        username: 'alice',
        apiKey: 'secret',
      );

      final subs = await client.fetchTagSubscriptions(account: account);
      expect(subs.map((t) => t.name).toList(), ['alpha_fox', 'zeta_art']);
      expect(subs.last.subscriptionId, 11);

      final created = await client.subscribeToTags(
        account: account,
        tagNames: ['canine', 'bogus_tag'],
      );
      expect(created.added.single.name, 'canine');
      expect(created.skipped.single.reason, 'does not exist');

      await client.unsubscribeFromTag(account: account, subscriptionId: 15);

      final extended = await client.fetchPostsExtended(
        account: account,
        tags: 'search:subscriptions',
      );
      expect(extended.single.summary.id, 999);
      expect(extended.single.artists, ['cool_artist']);
      expect(extended.single.allTags, containsAll(['cool_artist', 'fox']));
      expect(requests.last.queryParameters['mode'], 'extended');
    });
  });
}
