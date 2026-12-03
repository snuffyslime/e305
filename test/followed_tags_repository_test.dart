import 'dart:io';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/followed_tags/followed_tag.dart';
import 'package:e305/data/followed_tags/followed_tags_database.dart';
import 'package:e305/data/followed_tags/followed_tags_repository.dart';
import 'package:e305/data/listings/site_listings_models.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/posts/search_filters.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

class _StubFollowedApiClient extends E621ApiClient {
  _StubFollowedApiClient()
    : super(rateLimiter: ApiRateLimiter(minInterval: Duration.zero));

  final List<FollowedTag> serverTags = [];
  final List<Map<String, dynamic>> savedSearches = [];
  final List<String> fetchedExtendedQueries = [];
  final List<String> fetchedPostQueries = [];
  List<SyncedPost> Function(String tags, String page)? onFetchExtended;
  List<PostSummary> Function(String tags, String page)? onFetchPosts;
  int nextSubId = 100;
  int nextSavedSearchId = 500;

  @override
  Future<List<FollowedTag>> fetchTagSubscriptions({
    required SiteAccount account,
    CancelToken? cancelToken,
  }) async {
    final copy = List<FollowedTag>.from(serverTags)
      ..sort((a, b) => a.name.compareTo(b.name));
    return copy;
  }

  @override
  Future<TagSubscriptionCreateResult> subscribeToTags({
    required SiteAccount account,
    required List<String> tagNames,
    CancelToken? cancelToken,
  }) async {
    final added = <FollowedTag>[];
    final skipped = <TagSubscriptionSkipped>[];
    for (final raw in tagNames) {
      final name = normalizeFollowedTagName(raw);
      if (serverTags.any((t) => t.name == name)) {
        skipped.add(
          TagSubscriptionSkipped(name: name, reason: 'already subscribed'),
        );
      } else if (serverTags.length >= FollowedTagsRepository.serverTagLimit) {
        skipped.add(
          TagSubscriptionSkipped(name: name, reason: 'over the limit of 500'),
        );
      } else {
        final created = FollowedTag(
          name: name,
          category: 1,
          subscriptionId: nextSubId++,
        );
        serverTags.add(created);
        added.add(created);
      }
    }
    return TagSubscriptionCreateResult(added: added, skipped: skipped);
  }

  @override
  Future<void> unsubscribeFromTag({
    required SiteAccount account,
    required int subscriptionId,
    CancelToken? cancelToken,
  }) async {
    serverTags.removeWhere((t) => t.subscriptionId == subscriptionId);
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
    if (path == '/saved_searches.json') {
      return savedSearches
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
    }
    return const [];
  }

  @override
  Future<dynamic> mutateEndpointJson({
    required SiteAccount account,
    required String method,
    required String path,
    Map<String, dynamic>? queryParameters,
    Object? formData,
    String authErrorMessage = 'Sign in to perform this action.',
    bool followRedirects = true,
    bool acceptRedirectAsSuccess = false,
    CancelToken? cancelToken,
  }) async {
    final upperMethod = method.toUpperCase();
    final fields = formData is Map
        ? Map<String, dynamic>.from(formData)
        : const <String, dynamic>{};

    if (upperMethod == 'POST' && path == '/saved_searches.json') {
      if (savedSearches.length >= FollowedTagsRepository.serverSavedSearchLimit) {
        throw const ApiException(
          'You can only have up to 250 saved searches.',
          statusCode: 422,
        );
      }
      final created = <String, dynamic>{
        'id': nextSavedSearchId++,
        'query': (fields['saved_search[query]'] ?? '').toString(),
        'name': (fields['saved_search[name]'] ?? '').toString(),
        'is_tracked': fields['saved_search[is_tracked]'] == 'true',
        'is_subscription': false,
      };
      savedSearches.add(created);
      return Map<String, dynamic>.from(created);
    }

    final match = RegExp(r'^/saved_searches/(\d+)\.json$').firstMatch(path);
    if (match != null) {
      final id = int.parse(match.group(1)!);
      final idx = savedSearches.indexWhere((s) => s['id'] == id);
      if (upperMethod == 'DELETE') {
        if (idx >= 0) savedSearches.removeAt(idx);
        return null;
      }
      if (upperMethod == 'PATCH' && idx >= 0) {
        final current = savedSearches[idx];
        if (fields.containsKey('saved_search[query]')) {
          current['query'] = (fields['saved_search[query]'] ?? '').toString();
        }
        if (fields.containsKey('saved_search[name]')) {
          current['name'] = (fields['saved_search[name]'] ?? '').toString();
        }
        if (fields.containsKey('saved_search[is_tracked]')) {
          current['is_tracked'] = fields['saved_search[is_tracked]'] == 'true';
        }
        return Map<String, dynamic>.from(current);
      }
    }
    return null;
  }

  @override
  Future<List<PostSummary>> fetchPosts({
    required SiteAccount account,
    String tags = '',
    String page = '1',
    int limit = 40,
    bool lowDataThumbnailMode = false,
    CancelToken? cancelToken,
  }) async {
    fetchedPostQueries.add(tags);
    return onFetchPosts?.call(tags, page) ?? const [];
  }

  @override
  Future<List<SyncedPost>> fetchPostsExtended({
    required SiteAccount account,
    String tags = '',
    String page = '1',
    int limit = 100,
    CancelToken? cancelToken,
  }) async {
    fetchedExtendedQueries.add(tags);
    return onFetchExtended?.call(tags, page) ?? const [];
  }
}

SyncedPost _post(int id, {List<String> artists = const ['art_a'], List<String> tags = const ['fox']}) {
  return SyncedPost.fromExtendedJson({
    'id': id,
    'rating': 's',
    'file_ext': 'png',
    'width': 500,
    'height': 500,
    'preview_url': 'https://static1.e621.net/data/preview/$id.jpg',
    'score': 10,
    'fav_count': 2,
    'tags': {
      'artist': artists,
      'general': tags,
    },
  });
}

void main() {
  for (final isServer in [false, true]) {
    final mode = isServer ? 'server' : 'local';
    test('$mode sync can retry after a failed discovery write', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      final settings = SettingsRepository(prefs);
      await accounts.saveAndActivate(
        host: 'https://e926.net',
        username: isServer ? 'fixture_user' : null,
        apiKey: isServer ? 'fixture_key' : null,
      );
      await settings.load();

      final temp = await Directory.systemTemp.createTemp('followed_sync_');
      addTearDown(() => temp.delete(recursive: true));
      final db = FollowedTagsDatabase(baseDirectoryProvider: () async => temp);
      addTearDown(db.close);
      final api = _StubFollowedApiClient();
      var now = DateTime.utc(2026, 1, 1);
      final repo = FollowedTagsRepository(
        accountRepository: accounts,
        settingsRepository: settings,
        apiClient: api,
        database: db,
        now: () => now,
      );
      addTearDown(repo.dispose);
      await repo.initialize();
      expect(repo.isUsingServerSync, isServer);
      expect((await repo.followTag('fox')).succeeded, isTrue);

      final accountId = accounts.activeAccount!.id;
      final seedTime = now;
      final query = isServer ? 'search:subscriptions' : 'fox';
      api.onFetchExtended = (tags, _) => tags == query ? [_post(100)] : [];
      expect((await repo.syncNewPosts()).newPostCount, 0);
      expect(db.getSyncMeta(accountId).lastSeenPostId, 100);

      final raw = sqlite3.open(
        '${temp.path}${Platform.pathSeparator}${FollowedTagsDatabase.fileName}',
      );
      addTearDown(raw.dispose);
      final failedWrite = isServer
          ? 'UPDATE ON followed_sync_meta'
          : 'INSERT ON followed_new_posts';
      final failureAction = isServer ? 'ROLLBACK' : 'ABORT';
      raw.execute('''
        CREATE TRIGGER reject_sync_write BEFORE $failedWrite
        BEGIN
          SELECT RAISE($failureAction, 'fixture write rejected');
        END;
      ''');

      now = now.add(const Duration(hours: 1));
      api.onFetchExtended = (tags, _) =>
          tags == '$query id:>100' ? [_post(101)] : [];
      await expectLater(
        repo.syncNewPosts(),
        throwsA(
          isA<SqliteException>().having(
            (error) => error.message,
            'message',
            contains('fixture write rejected'),
          ),
        ),
      );
      expect(db.getSyncMeta(accountId).lastSeenPostId, 100);
      expect(db.getSyncMeta(accountId).lastSyncedAt, seedTime);
      expect(db.getNewPostIds(accountId), isEmpty);
      expect(repo.isSyncing, isFalse);

      raw.execute('DROP TRIGGER reject_sync_write');
      final retried = await repo.syncNewPosts();
      expect(retried.newPostCount, 1);
      expect(db.getSyncMeta(accountId).lastSeenPostId, 101);
      expect(db.getSyncMeta(accountId).lastSyncedAt, now);
      expect(db.getNewPostIds(accountId), {101});
    });
  }

  test('Server mode syncs tags alphabetically, enforces 500 limit, and tallies new artist posts', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final accounts = AccountRepository(prefs);
    final settings = SettingsRepository(prefs);
    await accounts.saveAndActivate(
      host: 'https://e621.net',
      username: 'alice',
      apiKey: 'secret',
    );
    await settings.load();

    final api = _StubFollowedApiClient();
    final db = FollowedTagsDatabase.inMemory();
    final repo = FollowedTagsRepository(
      accountRepository: accounts,
      settingsRepository: settings,
      apiClient: api,
      database: db,
    );
    await repo.initialize();

    expect(repo.isUsingServerSync, isTrue);

    await repo.followTag('zebra_art');
    await repo.followTag('alpha_art');
    expect(repo.tags.map((t) => t.name).toList(), ['alpha_art', 'zebra_art']);
    expect(repo.isFollowing('ALPHA_ART'), isTrue);

    // First sync seeds watermark at post #500 with 0 new notifications.
    api.onFetchExtended = (tags, page) {
      if (tags == 'search:subscriptions') {
        return [_post(500, artists: ['alpha_art'])];
      }
      return const [];
    };
    final seedSync = await repo.syncNewPosts();
    expect(seedSync.newPostCount, 0);

    // Second sync queries id:>500 and reports per-artist counts.
    api.onFetchExtended = (tags, page) {
      if (tags == 'search:subscriptions id:>500') {
        return [
          _post(503, artists: ['zebra_art']),
          _post(502, artists: ['alpha_art']),
          _post(501, artists: ['zebra_art']),
        ];
      }
      return const [];
    };
    final progressEvents = <FollowedTagsSyncProgress>[];
    final nextSync = await repo.syncNewPosts(onProgress: progressEvents.add);
    expect(nextSync.newPostCount, 3);
    expect(nextSync.artistPostCounts, {'zebra_art': 2, 'alpha_art': 1});
    expect(nextSync.formatArtistSummary(), 'zebra_art (2), alpha_art (1)');
    expect(progressEvents, isNotEmpty);

    // Unfollow removes from server and local list.
    final unfollow = await repo.unfollowTag('alpha_art');
    expect(unfollow.succeeded, isTrue);
    expect(repo.isFollowing('alpha_art'), isFalse);

    repo.dispose();
    db.close();
  });

  test('Local mode batches >35 tags into OR queries, caches feed pages, and works anonymously', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final accounts = AccountRepository(prefs);
    final settings = SettingsRepository(prefs);
    await accounts.saveAndActivate(host: 'https://e926.net'); // anonymous
    await settings.load();

    final api = _StubFollowedApiClient();
    final db = FollowedTagsDatabase.inMemory();
    final repo = FollowedTagsRepository(
      accountRepository: accounts,
      settingsRepository: settings,
      apiClient: api,
      database: db,
    );
    await repo.initialize();

    expect(repo.isUsingServerSync, isFalse);
    expect(repo.isForcedLocalBecauseAnonymous, isTrue);

    // Follow 40 tags -> 2 batches (35 + 5)
    for (var i = 1; i <= 40; i++) {
      await repo.followTag('tag_${i.toString().padLeft(2, '0')}');
    }
    expect(repo.tagCount, 40);

    api.onFetchExtended = (tags, page) {
      if (tags.contains('~tag_01')) {
        return [_post(10, artists: ['artist_one'], tags: ['tag_01'])];
      }
      if (tags.contains('~tag_36')) {
        return [_post(12, artists: ['artist_two'], tags: ['tag_36'])];
      }
      return const [];
    };

    final progressSteps = <FollowedTagsSyncProgress>[];
    final initial = await repo.syncNewPosts(onProgress: progressSteps.add);
    expect(initial.newPostCount, 0); // first sync seeds cache + watermark
    expect(api.fetchedExtendedQueries.length, 2);
    expect(progressSteps.any((p) => p.total == 2 && p.completed == 2), isTrue);

    final feed = await repo.fetchFeedPage(page: 1, limit: 10);
    expect(feed.map((p) => p.id).toList(), [12, 10]);

    // Subsequent sync fetches incrementally with id:>12 and counts new artist posts.
    api.fetchedExtendedQueries.clear();
    api.onFetchExtended = (tags, page) {
      if (tags.contains('id:>12') && tags.contains('~tag_01')) {
        return [
          _post(15, artists: ['artist_one'], tags: ['tag_01']),
          _post(14, artists: ['artist_one'], tags: ['tag_01']),
        ];
      }
      return const [];
    };
    final incremental = await repo.syncNewPosts();
    expect(incremental.newPostCount, 2);
    expect(incremental.artistPostCounts, {'artist_one': 2});

    repo.dispose();
    db.close();
  });

  test('Server mode stores combined rules in Saved Searches, scans all parts, and Local mode still works', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final accounts = AccountRepository(prefs);
    final settings = SettingsRepository(prefs);
    await accounts.saveAndActivate(
      host: 'https://e621.net',
      username: 'alice',
      apiKey: 'secret',
    );
    await settings.load();

    final api = _StubFollowedApiClient();
    final db = FollowedTagsDatabase.inMemory();
    final repo = FollowedTagsRepository(
      accountRepository: accounts,
      settingsRepository: settings,
      apiClient: api,
      database: db,
    );
    await repo.initialize();

    // 1. Server mode stores combined rule "fox paws" in Saved Searches (e305_followed_rule_1).
    final serverCombined = await repo.followTag('fox paws');
    expect(serverCombined.succeeded, isTrue);
    expect(repo.isFollowing('fox paws'), isTrue);
    expect(api.serverTags, isEmpty);
    expect(api.savedSearches.length, 1);
    expect(
      api.savedSearches.first['name'],
      startsWith(SavedSearchItem.managedFollowedRulePrefix),
    );
    expect(api.savedSearches.first['query'], 'fox paws');
    expect(repo.savedSearchBackedTagCount, 1);

    // 2. Server mode stores single tag "wolf" in official Tag Subscriptions alongside saved-search combined rule.
    final serverMixed = await repo.followTag('wolf');
    expect(serverMixed.succeeded, isTrue);
    expect(repo.tags.map((t) => t.name).toList(), ['fox paws', 'wolf']);
    expect(repo.officialServerTagCount, 1);
    expect(repo.savedSearchBackedTagCount, 1);

    // Sync scans BOTH official search:subscriptions and managed saved search!
    api.fetchedExtendedQueries.clear();
    api.onFetchExtended = (tags, page) {
      if (tags == 'search:subscriptions') {
        return [_post(401, artists: ['a1'], tags: ['wolf'])];
      }
      if (tags == 'search:${api.savedSearches.first['name']}') {
        return [_post(402, artists: ['a2'], tags: ['fox', 'paws'])];
      }
      return const [];
    };
    await repo.syncNewPosts();
    expect(api.fetchedExtendedQueries, [
      'search:subscriptions',
      'search:${api.savedSearches.first['name']}',
    ]);

    // 3. Switch to Local mode -> combined rule "fox paws" + single tag "red_panda" work.
    await settings.setFollowedTagsSyncMode(FollowedTagsSyncMode.local);
    await repo.loadTags();
    final localAdd = await repo.followTag('fox paws\nred_panda\nFOX   paws');
    expect(localAdd.succeeded, isTrue);
    expect(repo.tags.map((t) => t.name).toList(), ['fox paws', 'red_panda']);
    expect(repo.isFollowing('Fox  Paws'), isTrue);

    api.fetchedExtendedQueries.clear();
    api.onFetchExtended = (tags, page) {
      if (tags == 'red_panda') {
        return [_post(301, artists: ['a1'], tags: ['red_panda'])];
      }
      if (tags == 'fox paws') {
        return [
          _post(302, artists: ['a2'], tags: ['fox', 'paws']),
          // Even if an extra post without both tags ended up cached, feed must filter it out.
          _post(303, artists: ['a3'], tags: ['fox']),
        ];
      }
      return const [];
    };

    await repo.syncNewPosts();
    expect(api.fetchedExtendedQueries, ['red_panda', 'fox paws']);

    final feed = await repo.fetchFeedPage(page: 1, limit: 10);
    expect(feed.map((p) => p.id).toList(), [302, 301]);

    // 4. copyLocalTagsToServer uploads both single tags AND combined rules cleanly.
    final copyRes = await repo.copyLocalTagsToServer();
    expect(copyRes.succeeded, isTrue);
    expect(api.serverTags.map((t) => t.name).toList(), ['wolf', 'red_panda']);
    expect(
      api.savedSearches.any((s) => s['query'] == 'fox paws'),
      isTrue,
    );

    // 5. Unfollowing combined rule removes it cleanly in Local mode.
    final unfollowRes = await repo.unfollowTag('fox paws');
    expect(unfollowRes.succeeded, isTrue);
    expect(repo.isFollowing('fox paws'), isFalse);

    // 6. replaceFollowedRules diffs additions & removals cleanly in Local mode.
    final replaceLocal = await repo.replaceFollowedRules(
      'fox paws\ncanine\n',
    );
    expect(replaceLocal.succeeded, isTrue);
    expect(repo.tags.map((t) => t.name).toList(), ['canine', 'fox paws']);

    // 7. replaceFollowedRules in Server mode diffs both official single tags and saved-search combined rules.
    await settings.setFollowedTagsSyncMode(FollowedTagsSyncMode.server);
    await repo.loadTags();
    expect(
      repo.tags.map((t) => t.name).toList(),
      ['fox paws', 'red_panda', 'wolf'],
    );

    final replaceServer = await repo.replaceFollowedRules(
      'wolf\nalpha_fox\nblue eyes',
    );
    expect(replaceServer.succeeded, isTrue);
    expect(
      repo.tags.map((t) => t.name).toList(),
      ['alpha_fox', 'blue eyes', 'wolf'],
    );
    expect(api.serverTags.map((t) => t.name).toList(), ['wolf', 'alpha_fox']);
    expect(api.savedSearches.map((s) => s['query']).toList(), ['blue eyes']);

    repo.dispose();
    db.close();
  });

  test('Server mode overflows >500 single tags into split Saved Searches chunks and suggests Local mode at 250 cap', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final accounts = AccountRepository(prefs);
    final settings = SettingsRepository(prefs);
    await accounts.saveAndActivate(
      host: 'https://e621.net',
      username: 'alice',
      apiKey: 'secret',
    );
    await settings.load();

    final api = _StubFollowedApiClient();
    // Pre-fill all 500 official Tag Subscription slots.
    for (var i = 1; i <= FollowedTagsRepository.serverTagLimit; i++) {
      api.serverTags.add(
        FollowedTag(
          name: 'official_${i.toString().padLeft(3, '0')}',
          category: 0,
          subscriptionId: api.nextSubId++,
        ),
      );
    }

    final db = FollowedTagsDatabase.inMemory();
    final repo = FollowedTagsRepository(
      accountRepository: accounts,
      settingsRepository: settings,
      apiClient: api,
      database: db,
    );
    await repo.initialize();

    expect(repo.officialServerTagCount, 500);
    expect(repo.isAtServerLimit, isTrue);

    // Follow 40 overflow tags -> split into 2 Saved Searches chunks (35 + 5)!
    final overflowInput = [
      for (var i = 1; i <= 40; i++) 'extra_${i.toString().padLeft(2, '0')}',
    ].join('\n');
    final overflowRes = await repo.followTag(overflowInput);
    expect(overflowRes.succeeded, isTrue);
    expect(repo.officialServerTagCount, 500);
    expect(repo.savedSearchBackedTagCount, 40);
    expect(repo.tagCount, 540);
    expect(repo.managedSavedSearchCount, 2);

    final chunkNames = api.savedSearches
        .map((s) => s['name'] as String)
        .toList();
    expect(chunkNames, ['e305_followed_tags_1', 'e305_followed_tags_2']);
    expect(
      (api.savedSearches[0]['query'] as String).split(' ').length,
      FollowedTagsRepository.serverSavedSearchOverflowChunkSize,
    );
    expect((api.savedSearches[1]['query'] as String).split(' ').length, 5);

    // syncNewPosts scans official subscriptions + BOTH split overflow parts!
    api.fetchedExtendedQueries.clear();
    api.onFetchExtended = (tags, page) {
      if (tags == 'search:subscriptions') {
        return [_post(901, artists: ['a1'], tags: ['official_001'])];
      }
      if (tags == 'search:e305_followed_tags_1') {
        return [_post(902, artists: ['a2'], tags: ['extra_01'])];
      }
      if (tags == 'search:e305_followed_tags_2') {
        return [_post(903, artists: ['a3'], tags: ['extra_36'])];
      }
      return const [];
    };
    await repo.syncNewPosts();
    expect(api.fetchedExtendedQueries, [
      'search:subscriptions',
      'search:e305_followed_tags_1',
      'search:e305_followed_tags_2',
    ]);

    // Fill remaining Saved Searches up to 250 -> trying to add a combined rule suggests Local mode.
    while (api.savedSearches.length < FollowedTagsRepository.serverSavedSearchLimit) {
      api.savedSearches.add({
        'id': api.nextSavedSearchId++,
        'query': 'user_query_${api.savedSearches.length}',
        'name': 'user_saved_${api.savedSearches.length}',
        'is_tracked': false,
        'is_subscription': false,
      });
    }
    await repo.loadTags();
    expect(repo.isAtSavedSearchLimit, isTrue);

    final fullRes = await repo.followTag('fox paws');
    expect(fullRes.succeeded, isFalse);
    expect(fullRes.message, contains('Local mode'));

    repo.dispose();
    db.close();
  });

  test(
    'CompiledFollowedTagMatcher matches single, combined AND, and excluded rules accurately',
    () {
      final matcher = CompiledFollowedTagMatcher.fromRules([
        'wolf',
        'Fox   Paws -cat',
        '-banned_tag',
      ]);

      expect(matcher.matches({'wolf'}), isTrue);
      expect(matcher.matches({'fox', 'paws'}), isTrue);
      expect(matcher.matches({'fox', 'paws', 'cat', 'banned_tag'}), isFalse);
      expect(matcher.matches({'fox', 'banned_tag'}), isFalse);
      expect(matcher.matches({'solo'}), isTrue); // matches -banned_tag
    },
  );

  test(
    'superseded sync cancellation never clobbers newer sync progress or result, and newly added local tags backfill silently',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      final settings = SettingsRepository(prefs);
      await accounts.saveAndActivate(host: 'https://e926.net'); // anonymous -> local
      await settings.load();

      final api = _StubFollowedApiClient();
      final db = FollowedTagsDatabase.inMemory();
      final repo = FollowedTagsRepository(
        accountRepository: accounts,
        settingsRepository: settings,
        apiClient: api,
        database: db,
      );
      await repo.initialize();

      await repo.followTag('fox');
      api.onFetchExtended = (tags, page) {
        if (tags == 'fox') {
          return [_post(100, artists: ['a1'], tags: ['fox'])];
        }
        return const [];
      };
      final initial = await repo.syncNewPosts();
      expect(initial.newPostCount, 0);

      // Follow a brand-new local tag after initial sync -> gets silent 1-page
      // historical backfill without inflating newPostCount!
      await repo.followTag('dragon');
      api.fetchedExtendedQueries.clear();
      api.onFetchExtended = (tags, page) {
        if (tags.contains('id:>100')) {
          return [_post(105, artists: ['a1'], tags: ['fox'])];
        }
        if (tags == 'dragon') {
          // Historical posts (IDs <= 100) for newly followed tag.
          return [
            _post(90, artists: ['a2'], tags: ['dragon']),
            _post(80, artists: ['a2'], tags: ['dragon']),
          ];
        }
        return const [];
      };
      final second = await repo.syncNewPosts();
      expect(second.newPostCount, 1); // only post #105 counted as new!
      expect(second.artistPostCounts, {'a1': 1});
      expect(api.fetchedExtendedQueries, contains('dragon'));

      // Both new post (#105) AND silently backfilled posts (#90, #80) are in the feed!
      final feed = await repo.fetchFeedPage(page: 1, limit: 10);
      expect(feed.map((p) => p.id).toList(), [105, 100, 90, 80]);

      // Third sync does NOT re-backfill 'dragon' (marked backfilled = 1).
      api.fetchedExtendedQueries.clear();
      api.onFetchExtended = (tags, page) => const [];
      await repo.syncNewPosts();
      expect(api.fetchedExtendedQueries, isNot(contains('dragon')));

      // Superseded sync cancellation must not clear the newer sync's result.
      final firstToken = CancelToken();
      final secondToken = CancelToken();
      api.onFetchExtended = (tags, page) => [
        _post(110, artists: ['a3'], tags: ['fox']),
      ];
      firstToken.cancel('Superseded');
      final cancelledRes = await repo.syncNewPosts(cancelToken: firstToken);
      expect(cancelledRes.cancelled, isTrue);

      final freshRes = await repo.syncNewPosts(cancelToken: secondToken);
      expect(freshRes.cancelled, isFalse);
      expect(freshRes.newPostCount, 1);
      expect(repo.lastSyncResult?.newPostCount, 1);

      repo.dispose();
      db.close();
    },
  );

  test(
    'Multi-part server numeric paging (order:score) preserves all surplus posts across 3 parts without duplicates or truncation',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      final settings = SettingsRepository(prefs);
      await accounts.saveAndActivate(
        host: 'https://e621.net',
        username: 'alice',
        apiKey: 'secret',
      );
      await settings.load();

      final api = _StubFollowedApiClient();
      for (var i = 1; i <= FollowedTagsRepository.serverTagLimit; i++) {
        api.serverTags.add(
          FollowedTag(
            name: 'official_${i.toString().padLeft(3, '0')}',
            category: 0,
            subscriptionId: api.nextSubId++,
          ),
        );
      }
      api.savedSearches.addAll([
        {
          'id': api.nextSavedSearchId++,
          'name': '${SavedSearchItem.managedFollowedTagsPrefix}1',
          'query': '~extra_1',
          'is_tracked': false,
          'is_subscription': false,
        },
        {
          'id': api.nextSavedSearchId++,
          'name': '${SavedSearchItem.managedFollowedRulePrefix}1',
          'query': 'fox paws',
          'is_tracked': false,
          'is_subscription': false,
        },
      ]);

      final db = FollowedTagsDatabase.inMemory();
      final repo = FollowedTagsRepository(
        accountRepository: accounts,
        settingsRepository: settings,
        apiClient: api,
        database: db,
      );
      await repo.initialize();

      PostSummary summary(int id, int score) => PostSummary(
        id: id,
        fileExt: 'png',
        width: 800,
        height: 600,
        duration: null,
        previewUrl: 'https://static1.e621.net/data/preview/$id.jpg',
        previewWebp: null,
        sampleUrl: 'https://static1.e621.net/data/sample/$id.jpg',
        fileUrl: 'https://static1.e621.net/data/$id.png',
        score: score,
        favCount: 1,
        isFavorited: false,
        rating: 's',
      );

      // Part 1 (subscriptions): scores [100, 95, 50, 40] on p1, [10] on p2
      // Part 2 (overflow): scores [98, 95(dup id 200!), 80, 70] on p1, [20] on p2
      // Part 3 (rule): scores [90, 60, 30] on p1
      final p200 = summary(200, 95);
      api.onFetchPosts = (tags, page) {
        if (tags.startsWith('search:subscriptions')) {
          if (page == '1') {
            return [summary(101, 100), p200, summary(103, 50), summary(104, 40)];
          }
          if (page == '2') return [summary(105, 10)];
        }
        if (tags.startsWith('search:${SavedSearchItem.managedFollowedTagsPrefix}1')) {
          if (page == '1') {
            return [summary(201, 98), p200, summary(202, 80), summary(203, 70)];
          }
          if (page == '2') return [summary(204, 20)];
        }
        if (tags.startsWith('search:${SavedSearchItem.managedFollowedRulePrefix}1')) {
          if (page == '1') {
            return [summary(301, 90), summary(302, 60), summary(303, 30)];
          }
        }
        return const [];
      };

      const filters = SearchFilters(order: 'score');
      final collected = <PostSummary>[];
      for (var p = 1; p <= 4; p++) {
        final pagePosts = await repo.fetchFeedPage(
          page: p,
          limit: 4,
          filters: filters,
          pageParam: '$p',
        );
        collected.addAll(pagePosts);
      }

      expect(collected.map((p) => p.id).toList(), [
        101, // 100
        201, // 98
        200, // 95 (deduped across part 1 & 2)
        301, // 90
        202, // 80
        203, // 70
        302, // 60
        103, // 50
        104, // 40
        303, // 30
        204, // 20
        105, // 10
      ]);
      expect(collected.map((p) => p.id).toSet(), hasLength(12));

      repo.dispose();
      db.close();
    },
  );

  test(
    'Multi-part server non-comparable order (order:hot) emits all unique posts round-robin across pages',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      final settings = SettingsRepository(prefs);
      await accounts.saveAndActivate(
        host: 'https://e621.net',
        username: 'alice',
        apiKey: 'secret',
      );
      await settings.load();

      final api = _StubFollowedApiClient();
      api.serverTags.add(const FollowedTag(name: 'wolf', subscriptionId: 1));
      api.savedSearches.add({
        'id': 501,
        'name': '${SavedSearchItem.managedFollowedRulePrefix}1',
        'query': 'fox paws',
        'is_tracked': false,
        'is_subscription': false,
      });

      final db = FollowedTagsDatabase.inMemory();
      final repo = FollowedTagsRepository(
        accountRepository: accounts,
        settingsRepository: settings,
        apiClient: api,
        database: db,
      );
      await repo.initialize();

      PostSummary summary(int id) => PostSummary(
        id: id,
        fileExt: 'png',
        width: 500,
        height: 500,
        duration: null,
        previewUrl: 'https://static1.e621.net/data/preview/$id.jpg',
        previewWebp: null,
        sampleUrl: null,
        fileUrl: null,
        score: 10,
        favCount: 2,
        isFavorited: false,
        rating: 's',
      );

      api.onFetchPosts = (tags, page) {
        if (tags.startsWith('search:subscriptions') && page == '1') {
          return [summary(10), summary(20), summary(30)];
        }
        if (tags.startsWith('search:${SavedSearchItem.managedFollowedRulePrefix}1') &&
            page == '1') {
          return [summary(40), summary(50), summary(60)];
        }
        return const [];
      };

      const filters = SearchFilters(order: 'hot');
      final p1 = await repo.fetchFeedPage(
        page: 1,
        limit: 3,
        filters: filters,
        pageParam: '1',
      );
      final p2 = await repo.fetchFeedPage(
        page: 2,
        limit: 3,
        filters: filters,
        pageParam: '2',
      );
      final p3 = await repo.fetchFeedPage(
        page: 3,
        limit: 3,
        filters: filters,
        pageParam: '3',
      );

      final allIds = [...p1, ...p2, ...p3].map((p) => p.id).toList();
      expect(allIds, [10, 40, 20, 50, 30, 60]);

      repo.dispose();
      db.close();
    },
  );

  test(
    'Multi-part server keyset paging, backwards a<id>, refresh/filter/tag invalidation, pending continuation, and cancel/error isolation',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      final settings = SettingsRepository(prefs);
      await accounts.saveAndActivate(
        host: 'https://e621.net',
        username: 'alice',
        apiKey: 'secret',
      );
      await settings.load();

      final api = _StubFollowedApiClient();
      api.serverTags.add(const FollowedTag(name: 'wolf', subscriptionId: 1));
      api.savedSearches.add({
        'id': 501,
        'name': '${SavedSearchItem.managedFollowedRulePrefix}1',
        'query': 'fox paws',
        'is_tracked': false,
        'is_subscription': false,
      });

      final db = FollowedTagsDatabase.inMemory();
      final repo = FollowedTagsRepository(
        accountRepository: accounts,
        settingsRepository: settings,
        apiClient: api,
        database: db,
      );
      await repo.initialize();

      PostSummary summary(int id, {bool isPending = false}) => PostSummary(
        id: id,
        fileExt: 'png',
        width: 500,
        height: 500,
        duration: null,
        previewUrl: 'https://static1.e621.net/data/preview/$id.jpg',
        previewWebp: null,
        sampleUrl: null,
        fileUrl: null,
        score: 10,
        favCount: 2,
        isFavorited: false,
        rating: 's',
        isPending: isPending,
      );

      var part1Calls = 0;
      var part2Calls = 0;
      var throwOnNextPart1 = false;
      var extraNewPost = false;

      api.onFetchPosts = (tags, page) {
        if (tags.startsWith('search:subscriptions')) {
          part1Calls++;
          if (throwOnNextPart1) {
            throw const ApiException('Transient error');
          }
          if (page == '1') {
            return [
              if (extraNewPost) summary(999),
              summary(900),
              summary(890),
              summary(880),
            ];
          }
          if (page == 'b880') {
            return [summary(850), summary(840)];
          }
          if (page == 'a850') {
            return [summary(910), summary(900), summary(890)];
          }
        }
        if (tags.startsWith('search:${SavedSearchItem.managedFollowedRulePrefix}1')) {
          part2Calls++;
          if (page == '1') {
            // Full limit=3 page containing pending posts + lower IDs
            return [
              summary(895, isPending: true),
              summary(870),
              summary(860),
            ];
          }
          if (page == 'b860') {
            return [summary(830)];
          }
          if (page == 'a850') {
            return [summary(870), summary(860)];
          }
        }
        return const [];
      };

      // Page 1 (newest-first): [900, 890, 880] (part2's 870, 860 remain buffered!)
      final p1 = await repo.fetchFeedPage(page: 1, limit: 3, pageParam: '1');
      expect(p1.map((p) => p.id).toList(), [900, 890, 880]);
      expect(part1Calls, 1);
      expect(part2Calls, 1);

      // Cancelled page 2 does NOT corrupt session state.
      final cancelToken = CancelToken()..cancel('user aborted');
      final cancelledP2 = await repo.fetchFeedPage(
        page: 2,
        limit: 3,
        pageParam: 'b880',
        cancelToken: cancelToken,
      );
      expect(cancelledP2, isEmpty);

      // Failed page 2 does NOT corrupt session state.
      throwOnNextPart1 = true;
      await expectLater(
        () => repo.fetchFeedPage(page: 2, limit: 3, pageParam: 'b880'),
        throwsA(isA<ApiException>()),
      );
      throwOnNextPart1 = false;

      // Retry page 2 with b880: part1 refills with b880 -> [850, 840],
      // part2 emits buffered [870, 860] and refills b860 -> [830] (proving
      // full-limit page with pending post did not falsely mark part2 exhausted).
      final p2 = await repo.fetchFeedPage(
        page: 2,
        limit: 3,
        pageParam: 'b880',
      );
      expect(p2.map((p) => p.id).toList(), [870, 860, 850]);
      expect(part2Calls, 2);

      // Page 3 with b850: both part1 ([840]) and part2 ([830]) are served
      // purely from buffered queues with ZERO extra network calls!
      final part1CallsBeforeP3 = part1Calls;
      final part2CallsBeforeP3 = part2Calls;
      final p3 = await repo.fetchFeedPage(
        page: 3,
        limit: 3,
        pageParam: 'b850',
      );
      expect(p3.map((p) => p.id).toList(), [840, 830]);
      expect(part1Calls, part1CallsBeforeP3);
      expect(part2Calls, part2CallsBeforeP3);

      // Backwards keyset a850 returns the smallest 3 IDs above 850 (890, 870, 860)
      final back = await repo.fetchFeedPage(
        page: 2,
        limit: 3,
        pageParam: 'a850',
      );
      expect(back.map((p) => p.id).toList(), [890, 870, 860]);

      // Refresh (page: 1) resets session and picks up newly uploaded #999.
      extraNewPost = true;
      final refreshed = await repo.fetchFeedPage(
        page: 1,
        limit: 3,
        pageParam: '1',
      );
      expect(refreshed.map((p) => p.id).toList(), [999, 900, 890]);

      // Filter/query change resets session (does not return stale cached p2).
      api.onFetchPosts = (tags, page) {
        if (tags.contains('rating:s') && page == '1') {
          return [summary(777)];
        }
        if (page == '1') {
          return [summary(888)];
        }
        return const [];
      };
      final filteredP2 = await repo.fetchFeedPage(
        page: 1,
        limit: 3,
        extraQuery: 'rating:s',
        pageParam: '1',
      );
      expect(filteredP2.map((p) => p.id).toList(), [777]);

      // Following/unfollowing a tag invalidates session.
      await repo.followTag('canine');
      final p1AfterFollow = await repo.fetchFeedPage(
        page: 1,
        limit: 3,
        pageParam: '1',
      );
      expect(p1AfterFollow.map((p) => p.id).toList(), [888]);

      repo.dispose();
      db.close();
    },
  );

  test(
    'Multi-part keyset reset at page>=2 preserves b<id>, fetchFeedPage does not advance lastSeenPostId, updateCachedPost updates session pages, and offline loadTags falls back to cached_server_tags',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      await accounts.load();
      final account = await accounts.saveAndActivate(
        host: 'https://e621.net',
        username: 'alice',
        apiKey: 'secret',
      );
      final settings = SettingsRepository(prefs);
      await settings.load();
      await settings.setFollowedTagsSyncMode(FollowedTagsSyncMode.server);

      final api = _StubFollowedApiClient();
      api.serverTags.add(const FollowedTag(name: 'fox', subscriptionId: 1));
      api.savedSearches.add({
        'id': 501,
        'name': '${SavedSearchItem.managedFollowedRulePrefix}1',
        'query': 'canid feral',
        'is_tracked': false,
      });

      PostSummary summary(int id, {int score = 1}) => PostSummary(
        id: id,
        fileExt: 'png',
        width: 800,
        height: 600,
        duration: null,
        previewUrl: 'https://static1.e621.net/data/preview/$id.jpg',
        previewWebp: null,
        sampleUrl: null,
        fileUrl: 'https://static1.e621.net/data/$id.png',
        score: score,
        favCount: 1,
        isFavorited: false,
        rating: 's',
      );

      final recordedCalls = <({String tags, String page})>[];
      api.onFetchPosts = (tags, page) {
        recordedCalls.add((tags: tags, page: page));
        if (tags.contains('search:subscriptions')) {
          if (page == '1') return [summary(900), summary(880)];
          if (page == 'b5000') return [summary(4990), summary(4980)];
        } else {
          if (page == '1') return [summary(890), summary(870)];
          if (page == 'b5000') return [summary(4985), summary(4975)];
        }
        return const [];
      };

      final db = FollowedTagsDatabase.inMemory();
      final repo = FollowedTagsRepository(
        accountRepository: accounts,
        settingsRepository: settings,
        apiClient: api,
        database: db,
      );
      await repo.initialize();
      expect(repo.tagCount, 2);

      // 1. Page 1 fetchFeedPage must NOT advance lastSeenPostId watermark.
      final p1 = await repo.fetchFeedPage(page: 1, limit: 2);
      expect(p1.map((p) => p.id).toList(), [900, 890]);
      expect(db.getSyncMeta(account.id).lastSeenPostId, 0);

      // 2. Cold reset with page >= 2 and keyset param 'b5000' must fetch b5000 directly (no page 1..2 skip or numeric re-anchor).
      recordedCalls.clear();
      final p3 = await repo.fetchFeedPage(
        page: 3,
        limit: 2,
        pageParam: 'b5000',
      );
      expect(p3.map((p) => p.id).toList(), [4990, 4985]);
      expect(recordedCalls.every((c) => c.page == 'b5000'), isTrue);

      // Re-reading cached page 3 works and updateCachedPost updates session cache.
      repo.updateCachedPost(summary(4990, score: 777));
      final p3Again = await repo.fetchFeedPage(
        page: 3,
        limit: 2,
      );
      expect(p3Again.first.score, 777);

      // 3. Offline / transient error on subsequent loadTags() preserves cached_server_tags.
      final offlineApi = _OfflineFollowedApiClient();
      final offlineRepo = FollowedTagsRepository(
        accountRepository: accounts,
        settingsRepository: settings,
        apiClient: offlineApi,
        database: db,
      );
      await offlineRepo.initialize();
      expect(offlineRepo.tagCount, 2);
      expect(offlineRepo.isFollowing('fox'), isTrue);
      expect(offlineRepo.isFollowing('canid feral'), isTrue);
      expect(offlineRepo.tagsError, isNotNull);

      offlineRepo.dispose();
      repo.dispose();
      db.close();
    },
  );
}

class _OfflineFollowedApiClient extends E621ApiClient {
  _OfflineFollowedApiClient()
    : super(rateLimiter: ApiRateLimiter(minInterval: Duration.zero));

  @override
  Future<List<FollowedTag>> fetchTagSubscriptions({
    required SiteAccount account,
    CancelToken? cancelToken,
  }) async {
    throw const ApiException('Network offline');
  }
}
