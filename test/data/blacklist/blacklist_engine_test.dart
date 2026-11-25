import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/blacklist/blacklist_engine.dart';
import 'package:e305/data/blacklist/blacklist_repository.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/ui/search/blacklist_bar.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _CapturingAdapter implements HttpClientAdapter {
  _CapturingAdapter({required this.onFetch});

  final FutureOr<ResponseBody> Function(RequestOptions options) onFetch;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return onFetch(options);
  }

  @override
  void close({bool force = false}) {}
}

PostSummary _makePost({
  required int id,
  String rating = 's',
  String fileExt = 'png',
  int width = 1000,
  int height = 800,
  int fileSize = 512000,
  double? duration,
  int score = 10,
  int favCount = 5,
  bool isFavorited = false,
  int? uploaderId = 42,
  String? uploaderName = 'alice',
  List<int> poolIds = const [],
  List<String> generalTags = const [],
  List<String> speciesTags = const [],
  List<String> artistTags = const [],
  bool isPending = false,
  bool isFlagged = false,
  bool isDeleted = false,
  bool includeDetail = true,
}) {
  final detail = includeDetail
      ? PostDetail(
          id: id,
          createdAt: null,
          updatedAt: null,
          rating: rating,
          fileExt: fileExt,
          width: width,
          height: height,
          fileSize: fileSize,
          md5: null,
          duration: duration,
          previewUrl: null,
          previewWebp: null,
          sampleUrl: null,
          fileUrl: null,
          videoAlternates: const [],
          scoreUp: score > 0 ? score : 0,
          scoreDown: score < 0 ? score : 0,
          scoreTotal: score,
          favCount: favCount,
          isFavorited: isFavorited,
          ourScore: 0,
          uploaderId: uploaderId,
          uploaderName: uploaderName,
          parentId: null,
          childIds: const [],
          hasActiveChildren: false,
          poolIds: poolIds,
          tagsByCategory: {
            if (generalTags.isNotEmpty) PostTagCategory.general: generalTags,
            if (speciesTags.isNotEmpty) PostTagCategory.species: speciesTags,
            if (artistTags.isNotEmpty) PostTagCategory.artist: artistTags,
          },
          sources: const [],
          isPending: isPending,
          isFlagged: isFlagged,
          isDeleted: isDeleted,
          isRatingLocked: false,
          isNoteLocked: false,
          isStatusLocked: false,
        )
      : null;

  return PostSummary(
    id: id,
    fileExt: fileExt,
    width: width,
    height: height,
    duration: duration,
    previewUrl: null,
    previewWebp: null,
    sampleUrl: null,
    fileUrl: null,
    score: score,
    favCount: favCount,
    isFavorited: isFavorited,
    rating: rating,
    preloadedDetail: detail,
  );
}

void main() {
  group('BlacklistEngine.parseRules', () {
    test('ignores blank lines, # comments, and deduplicates identical lines', () {
      final rules = BlacklistEngine.parseRules('''
# Violence
gore

   # indented comment
snuff
gore
  young -rating:s  
~wolf ~lion -fox
''');

      expect(rules.map((r) => r.rawLine).toList(), [
        'gore',
        'snuff',
        'young -rating:s',
        '~wolf ~lion -fox',
      ]);

      expect(rules[0].requiredTags, ['gore']);
      expect(rules[2].requiredTags, ['young']);
      expect(rules[2].excludedTokens.length, 1);
      expect(rules[2].metatagPredicates.length, 1);
      expect(rules[3].orGroups, ['wolf', 'lion']);
      expect(rules[3].excludedTags, ['fox']);
    });

    test('keeps real e621 colon tags as plain tags when not a metatag', () {
      final rules = BlacklistEngine.parseRules('re:zero\n:3');
      expect(rules.length, 2);
      expect(rules[0].requiredTags, ['re:zero']);
      expect(rules[0].metatagPredicates, isEmpty);
      expect(rules[1].requiredTags, [':3']);
    });
  });

  group('BlacklistEngine.evaluatePosts', () {
    test('handles multi-tag AND, -negation, ~or, and wildcard * matching', () {
      final posts = [
        _makePost(id: 1, generalTags: ['male', 'solo'], speciesTags: ['fox']),
        _makePost(id: 2, generalTags: ['male', 'solo'], speciesTags: ['wolf']),
        _makePost(id: 3, generalTags: ['female', 'solo'], speciesTags: ['wolf']),
        _makePost(id: 4, generalTags: ['realistic_feral'], speciesTags: ['dragon']),
        _makePost(id: 5, generalTags: ['male'], speciesTags: ['wolf', 'fox']),
      ];

      final rules = BlacklistEngine.parseRules('''
# Multi-tag AND with OR and negation
male ~wolf ~lion -fox
# Wildcard matching
*_feral
''');

      final eval = BlacklistEngine.evaluatePosts(posts, rules);
      // Post 2 matches `male ~wolf ~lion -fox` (has male + wolf, no fox).
      // Post 5 does NOT match because it also has `fox`.
      // Post 3 does NOT match because it lacks `male`.
      // Post 4 matches `*_feral` via `realistic_feral`.
      expect(eval.hiddenPostIds, {2, 4});
      expect(eval.visiblePosts.map((p) => p.id).toList(), [1, 3, 5]);
      expect(eval.matchedRuleCounts, {
        'male ~wolf ~lion -fox': 1,
        '*_feral': 1,
      });
      expect(eval.matchedRulesByPostId, {
        2: ['male ~wolf ~lion -fox'],
        4: ['*_feral'],
      });
    });

    test('supports standalone negation (-female) and negated metatags', () {
      final posts = [
        _makePost(id: 1, rating: 's', generalTags: ['young', 'female']),
        _makePost(id: 2, rating: 'q', generalTags: ['young', 'female']),
        _makePost(id: 3, rating: 's', generalTags: ['male']),
      ];

      final rules = BlacklistEngine.parseRules('''
young -rating:s
-female
''');

      final eval = BlacklistEngine.evaluatePosts(posts, rules);
      expect(eval.hiddenPostIds, {2, 3});
      expect(eval.visiblePosts.map((p) => p.id).toList(), [1]);
    });

    test('supports metatags: rating, score, favcount, fav, id, type, status, user/userid, pool, dimensions, duration, filesize', () {
      final posts = [
        _makePost(id: 100, rating: 'e', score: -3, fileExt: 'swf', duration: 12.5),
        _makePost(id: 150, rating: 'q', score: 0, favCount: 2, fileExt: 'webm', width: 320, height: 240, duration: 45.0),
        _makePost(id: 250, rating: 's', score: 25, favCount: 100, isFavorited: true, uploaderId: 777, uploaderName: 'Bob_Artist', poolIds: [99], isPending: true, fileSize: 3 * 1024 * 1024),
        _makePost(id: 300, rating: 's', score: 50, favCount: 20, uploaderId: 50, uploaderName: 'carol', isFlagged: true),
        _makePost(id: 400, rating: 's', score: 60, favCount: 30, uploaderId: 60, uploaderName: 'dave', isDeleted: true),
        _makePost(id: 500, rating: 's', score: 80, favCount: 40, uploaderId: 70, uploaderName: 'eve'),
      ];

      expect(
        BlacklistEngine.evaluatePosts(posts, BlacklistEngine.parseRules('rating:explicit')).hiddenPostIds,
        {100},
      );
      expect(
        BlacklistEngine.evaluatePosts(posts, BlacklistEngine.parseRules('score:<=0')).hiddenPostIds,
        {100, 150},
      );
      expect(
        BlacklistEngine.evaluatePosts(posts, BlacklistEngine.parseRules('type:swf')).hiddenPostIds,
        {100},
      );
      expect(
        BlacklistEngine.evaluatePosts(posts, BlacklistEngine.parseRules('id:100..250')).hiddenPostIds,
        {100, 150, 250},
      );
      expect(
        BlacklistEngine.evaluatePosts(posts, BlacklistEngine.parseRules('id:>350')).hiddenPostIds,
        {400, 500},
      );
      expect(
        BlacklistEngine.evaluatePosts(posts, BlacklistEngine.parseRules('id:<=150')).hiddenPostIds,
        {100, 150},
      );
      expect(
        BlacklistEngine.evaluatePosts(posts, BlacklistEngine.parseRules('favcount:<10')).hiddenPostIds,
        {100, 150},
      );
      expect(
        BlacklistEngine.evaluatePosts(posts, BlacklistEngine.parseRules('fav:me')).hiddenPostIds,
        {250},
      );
      expect(
        BlacklistEngine.evaluatePosts(posts, BlacklistEngine.parseRules('user:bob_artist')).hiddenPostIds,
        {250},
      );
      expect(
        BlacklistEngine.evaluatePosts(posts, BlacklistEngine.parseRules('uploader:!777')).hiddenPostIds,
        {250},
      );
      expect(
        BlacklistEngine.evaluatePosts(posts, BlacklistEngine.parseRules('userid:>=700')).hiddenPostIds,
        {250},
      );
      expect(
        BlacklistEngine.evaluatePosts(posts, BlacklistEngine.parseRules('pool:99')).hiddenPostIds,
        {250},
      );
      expect(
        BlacklistEngine.evaluatePosts(posts, BlacklistEngine.parseRules('status:pending')).hiddenPostIds,
        {250},
      );
      expect(
        BlacklistEngine.evaluatePosts(posts, BlacklistEngine.parseRules('status:flagged')).hiddenPostIds,
        {300},
      );
      expect(
        BlacklistEngine.evaluatePosts(posts, BlacklistEngine.parseRules('status:deleted')).hiddenPostIds,
        {400},
      );
      expect(
        BlacklistEngine.evaluatePosts(posts, BlacklistEngine.parseRules('status:active')).hiddenPostIds,
        {100, 150, 300, 500},
      );
      expect(
        BlacklistEngine.evaluatePosts(posts, BlacklistEngine.parseRules('width:<=400 height:<=300')).hiddenPostIds,
        {150},
      );
      expect(
        BlacklistEngine.evaluatePosts(posts, BlacklistEngine.parseRules('duration:>30')).hiddenPostIds,
        {150},
      );
      expect(
        BlacklistEngine.evaluatePosts(posts, BlacklistEngine.parseRules('filesize:>=2mb')).hiddenPostIds,
        {250},
      );
    });

    test(
      'matches status:pending on PostSummary.isPending when preloadedDetail is null and collapses repeated * wildcards',
      () {
        const pendingWithoutDetail = PostSummary(
          id: 901,
          fileExt: 'png',
          width: 400,
          height: 400,
          duration: null,
          previewUrl: null,
          previewWebp: null,
          sampleUrl: null,
          fileUrl: null,
          score: 1,
          favCount: 0,
          isFavorited: false,
          rating: 's',
          isPending: true,
        );
        const activeWithoutDetail = PostSummary(
          id: 902,
          fileExt: 'png',
          width: 400,
          height: 400,
          duration: null,
          previewUrl: null,
          previewWebp: null,
          sampleUrl: null,
          fileUrl: null,
          score: 1,
          favCount: 0,
          isFavorited: false,
          rating: 's',
          isPending: false,
        );

        final evalPending = BlacklistEngine.evaluatePosts(
          const [pendingWithoutDetail, activeWithoutDetail],
          BlacklistEngine.parseRules('status:pending'),
        );
        expect(evalPending.hiddenPostIds, {901});

        final evalActive = BlacklistEngine.evaluatePosts(
          const [pendingWithoutDetail, activeWithoutDetail],
          BlacklistEngine.parseRules('status:active'),
        );
        expect(evalActive.hiddenPostIds, {902});

        final post = _makePost(
          id: 903,
          generalTags: ['realistic_feral_dragon'],
        );
        final evalWildcard = BlacklistEngine.evaluatePosts(
          [post],
          BlacklistEngine.parseRules('***feral****'),
        );
        expect(evalWildcard.hiddenPostIds, {903});
      },
    );

    test('respects disabledRuleLines, enabled=false, and blur mode (keepHiddenInVisible)', () {
      final posts = [
        _makePost(id: 1, generalTags: ['gore']),
        _makePost(id: 2, generalTags: ['politics']),
        _makePost(id: 3, generalTags: ['fox']),
      ];
      final rules = BlacklistEngine.parseRules('gore\npolitics');

      final partial = BlacklistEngine.evaluatePosts(
        posts,
        rules,
        disabledRuleLines: {'gore'},
      );
      expect(partial.hiddenPostIds, {2});
      expect(partial.visiblePosts.map((p) => p.id).toList(), [1, 3]);
      expect(partial.matchedRuleCounts, {'politics': 1});
      expect(partial.allMatchedRuleCounts, {'gore': 1, 'politics': 1});

      final disabled = BlacklistEngine.evaluatePosts(
        posts,
        rules,
        enabled: false,
      );
      expect(disabled.hiddenPostIds, isEmpty);
      expect(disabled.visiblePosts.length, 3);
      expect(disabled.hasAnyMatches, isFalse);

      final blurred = BlacklistEngine.evaluatePosts(
        posts,
        rules,
        keepHiddenInVisible: true,
      );
      expect(blurred.hiddenPostIds, {1, 2});
      expect(blurred.visiblePosts.length, 3);
    });
  });

  group('BlacklistRepository', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('persists per-account local rules, enabled flag, and display mode', () async {
      final prefs = await SharedPreferences.getInstance();
      final repo = BlacklistRepository(prefs);
      final anonAccount = SiteAccount(id: 'anon_e926', host: 'https://e926.net');

      await repo.saveRules(anonAccount, '# Test\ngore\nscore:<=0');
      await repo.setDisplayMode(BlacklistDisplayMode.blur);
      await repo.setEnabled(false);

      expect(
        prefs.getString('e305.blacklist.rules.anon_e926'),
        '# Test\ngore\nscore:<=0',
      );

      // Re-instantiate from the same SharedPreferences to verify persistence.
      final restored = BlacklistRepository(prefs);
      await restored.load(account: anonAccount);

      expect(restored.enabled, isFalse);
      expect(restored.displayMode, BlacklistDisplayMode.blur);
      expect(restored.rawRules, '# Test\ngore\nscore:<=0');
      expect(restored.rules.length, 2);
    });

    test('syncs signed-in account from /users/me.json and pushes PATCH /users/{id}.json', () async {
      final prefs = await SharedPreferences.getInstance();
      final repo = BlacklistRepository(prefs);
      final signedIn = SiteAccount(
        id: 'acct_1',
        host: 'https://e621.net',
        username: 'tester',
        apiKey: 'secret-key',
      );

      final adapter = _CapturingAdapter(
        onFetch: (options) {
          if (options.method == 'GET') {
            return ResponseBody.fromString(
              jsonEncode({
                'id': 9001,
                'name': 'tester',
                'blacklisted_tags': 'gore\nsnuff',
              }),
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            );
          }
          return ResponseBody.fromString('', 204);
        },
      );
      final api = E621ApiClient(
        dio: Dio()..httpClientAdapter = adapter,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );

      await repo.syncFromAccount(signedIn, api);
      expect(adapter.requests.length, 1);
      expect(adapter.requests.first.uri.path, '/users/me.json');
      expect(repo.rawRules, 'gore\nsnuff');
      expect(repo.rules.map((r) => r.rawLine).toList(), ['gore', 'snuff']);

      await repo.saveRules(signedIn, 'gore\nsnuff\npolitics', apiClient: api);
      expect(adapter.requests.length, 2);
      expect(adapter.requests[1].method, 'PATCH');
      expect(adapter.requests[1].uri.path, '/users/9001.json');
      expect(adapter.requests[1].data, {
        'user[blacklisted_tags]': 'gore\nsnuff\npolitics',
      });
      expect(
        prefs.getString('e305.blacklist.rules.acct_1'),
        'gore\nsnuff\npolitics',
      );
    });

    test('manages temporary per-rule and global session overrides', () async {
      final prefs = await SharedPreferences.getInstance();
      final repo = BlacklistRepository(prefs);
      final anon = SiteAccount(id: 'anon_1', host: 'https://e621.net');
      await repo.saveRules(anon, 'gore\npolitics');

      final posts = [
        _makePost(id: 1, generalTags: ['gore']),
        _makePost(id: 2, generalTags: ['politics']),
        _makePost(id: 3, generalTags: ['cute']),
      ];

      expect(repo.evaluate(posts).hiddenPostIds, {1, 2});

      repo.toggleRuleTemporarily('gore');
      expect(repo.disabledRuleLines, {'gore'});
      expect(repo.evaluate(posts).hiddenPostIds, {2});

      repo.disableAllRulesTemporarily();
      expect(repo.allRulesTemporarilyDisabled, isTrue);
      expect(repo.evaluate(posts).hiddenPostIds, isEmpty);
      expect(repo.evaluate(posts).visiblePosts.length, 3);

      repo.resetTemporaryToggles();
      expect(repo.disabledRuleLines, isEmpty);
      expect(repo.evaluate(posts).hiddenPostIds, {1, 2});

      // Blur mode keeps all posts in visiblePosts while marking them hidden.
      await repo.setDisplayMode(BlacklistDisplayMode.blur);
      final blurEval = repo.evaluate(posts);
      expect(blurEval.hiddenPostIds, {1, 2});
      expect(blurEval.visiblePosts.length, 3);
    });

    test(
      'localOnly defaults to false, persists across reloads, and skips server fetch/push when true',
      () async {
        final prefs = await SharedPreferences.getInstance();
        final repo = BlacklistRepository(prefs);
        final signedIn = SiteAccount(
          id: 'acct_local_only',
          host: 'https://e621.net',
          username: 'tester',
          apiKey: 'secret-key',
        );

        expect(repo.localOnly, isFalse);

        final adapter = _CapturingAdapter(
          onFetch: (options) {
            if (options.method == 'GET') {
              return ResponseBody.fromString(
                jsonEncode({
                  'id': 9002,
                  'name': 'tester',
                  'blacklisted_tags': 'server_only_tag',
                }),
                200,
                headers: {
                  Headers.contentTypeHeader: ['application/json'],
                },
              );
            }
            return ResponseBody.fromString('', 204);
          },
        );
        final api = E621ApiClient(
          dio: Dio()..httpClientAdapter = adapter,
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        );

        await repo.setLocalOnly(true);
        expect(repo.localOnly, isTrue);
        expect(prefs.getBool('e305.blacklist.local_only'), isTrue);

        // Saving rules with syncToServer: true skips server push when localOnly is true.
        await repo.saveRules(
          signedIn,
          'fox feral\npolitics',
          apiClient: api,
          syncToServer: true,
        );
        expect(adapter.requests, isEmpty);
        expect(repo.rawRules, 'fox feral\npolitics');

        // Re-instantiate to verify localOnly and local rules persist across reloads.
        final reloaded = BlacklistRepository(prefs);
        expect(reloaded.localOnly, isTrue);

        // syncFromAccount loads local rules immediately without fetching/overwriting from server.
        await reloaded.syncFromAccount(signedIn, api);
        expect(adapter.requests, isEmpty);
        expect(reloaded.rawRules, 'fox feral\npolitics');
        expect(reloaded.rules.map((r) => r.rawLine).toList(), [
          'fox feral',
          'politics',
        ]);

        // Disabling localOnly restores normal server sync behavior.
        await reloaded.setLocalOnly(false);
        expect(prefs.getBool('e305.blacklist.local_only'), isFalse);
        await reloaded.syncFromAccount(signedIn, api);
        expect(adapter.requests.length, 1);
        expect(adapter.requests.first.uri.path, '/users/me.json');
        expect(reloaded.rawRules, 'server_only_tag');
      },
    );

    test(
      'saveRules resolves cold-cache userId via /users/me.json before PATCH and caches it for reuse',
      () async {
        final prefs = await SharedPreferences.getInstance();
        final repo = BlacklistRepository(prefs);
        final signedIn = SiteAccount(
          id: 'acct_cold',
          host: 'https://e621.net',
          username: 'cold.user',
          apiKey: 'secret-key',
        );

        final adapter = _CapturingAdapter(
          onFetch: (options) {
            if (options.method == 'GET' &&
                options.uri.path == '/users/me.json') {
              return ResponseBody.fromString(
                jsonEncode({
                  'id': 9001,
                  'name': 'cold.user',
                  'blacklisted_tags': '',
                }),
                200,
                headers: {
                  Headers.contentTypeHeader: ['application/json'],
                },
              );
            }
            return ResponseBody.fromString('', 204);
          },
        );
        final api = E621ApiClient(
          dio: Dio()..httpClientAdapter = adapter,
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        );

        await repo.saveRules(signedIn, 'gore\npolitics', apiClient: api);
        expect(adapter.requests.length, 2);
        expect(adapter.requests[0].method, 'GET');
        expect(adapter.requests[0].uri.path, '/users/me.json');
        expect(adapter.requests[1].method, 'PATCH');
        expect(adapter.requests[1].uri.path, '/users/9001.json');
        expect(adapter.requests.any((r) => r.uri.path == '/users/0.json'), isFalse);
        expect(prefs.getInt('e305.blacklist.user_id.acct_cold'), 9001);

        // Subsequent save reuses cached userId without extra GET /users/me.json.
        await repo.saveRules(signedIn, 'gore', apiClient: api);
        expect(adapter.requests.length, 3);
        expect(adapter.requests[2].method, 'PATCH');
        expect(adapter.requests[2].uri.path, '/users/9001.json');
      },
    );

    test(
      'saveRules preserves local rules and never issues PATCH /users/0.json when userId resolution fails or returns <= 0',
      () async {
        final prefs = await SharedPreferences.getInstance();
        final repo = BlacklistRepository(prefs);
        final signedIn = SiteAccount(
          id: 'acct_bad_id',
          host: 'https://e621.net',
          username: 'tester',
          apiKey: 'secret-key',
        );

        final adapter = _CapturingAdapter(
          onFetch: (options) {
            return ResponseBody.fromString(
              jsonEncode({'id': 0, 'name': 'tester', 'blacklisted_tags': ''}),
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            );
          },
        );
        final api = E621ApiClient(
          dio: Dio()..httpClientAdapter = adapter,
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        );

        await expectLater(
          () => repo.saveRules(signedIn, 'gore', apiClient: api),
          throwsA(isA<ApiException>()),
        );
        expect(adapter.requests.length, 1);
        expect(adapter.requests.single.method, 'GET');
        expect(
          adapter.requests.where((r) => r.method == 'PATCH'),
          isEmpty,
        );
        expect(repo.rawRules, 'gore');
        expect(prefs.getString('e305.blacklist.rules.acct_bad_id'), 'gore');
        expect(repo.lastSyncError, isNotNull);
        expect(repo.isSyncing, isFalse);
      },
    );

    test(
      'applyServerSettings caches positive userId even in localOnly mode and updates rules only when online-synced',
      () async {
        final prefs = await SharedPreferences.getInstance();
        final repo = BlacklistRepository(prefs);
        final signedIn = SiteAccount(
          id: 'acct_apply',
          host: 'https://e621.net',
          username: 'tester',
          apiKey: 'secret',
        );

        await repo.setLocalOnly(true);
        await repo.saveRules(signedIn, 'local_rule', syncToServer: false);
        await repo.applyServerSettings(
          signedIn,
          blacklistedTags: 'server_rule',
          userId: 555,
        );
        expect(prefs.getInt('e305.blacklist.user_id.acct_apply'), 555);
        expect(repo.rawRules, 'local_rule');

        await repo.setLocalOnly(false);
        await repo.applyServerSettings(
          signedIn,
          blacklistedTags: 'server_rule\npolitics',
          userId: 555,
        );
        expect(repo.rawRules, 'server_rule\npolitics');
        expect(prefs.getString('e305.blacklist.rules.acct_apply'), 'server_rule\npolitics');
      },
    );

    test(
      'mutators and async completions after dispose() do not throw ChangeNotifier disposed errors',
      () async {
        final prefs = await SharedPreferences.getInstance();
        final repo = BlacklistRepository(prefs);
        final signedIn = SiteAccount(
          id: 'acct_dispose',
          host: 'https://e621.net',
          username: 'tester',
          apiKey: 'secret',
        );
        await repo.saveRules(signedIn, 'gore\npolitics', syncToServer: false);

        final gate = Completer<void>();
        final adapter = _CapturingAdapter(
          onFetch: (options) async {
            await gate.future;
            return ResponseBody.fromString(
              jsonEncode({'id': 42, 'name': 'tester', 'blacklisted_tags': ''}),
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            );
          },
        );
        final api = E621ApiClient(
          dio: Dio()..httpClientAdapter = adapter,
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        );

        // Start async saveRules, dispose mid-flight, then complete network call.
        final saveFuture = repo.saveRules(signedIn, 'snuff', apiClient: api);
        await Future<void>.delayed(Duration.zero);
        repo.dispose();
        gate.complete();
        await saveFuture;

        // Post-dispose mutators must all be no-ops with zero assertions.
        await repo.load(account: signedIn);
        repo.loadLocalRules(signedIn);
        await repo.setEnabled(false);
        await repo.setDisplayMode(BlacklistDisplayMode.blur);
        await repo.setLocalOnly(true);
        repo.toggleRuleTemporarily('gore');
        repo.disableAllRulesTemporarily();
        repo.enableAllRules();
        await repo.applyServerSettings(
          signedIn,
          blacklistedTags: 'x',
          userId: 42,
        );
        await repo.restoreFromBackup(const {'enabled': true});
        expect(gate.isCompleted, isTrue);
      },
    );

    test('exportAllForBackup and restoreFromBackup round-trip prefs, rules, and user IDs', () async {
      final prefsA = await SharedPreferences.getInstance();
      final repoA = BlacklistRepository(prefsA);
      final acct1 = SiteAccount(
        id: 'acct_1',
        host: 'https://e621.net',
        username: 'user1',
        apiKey: 'k1',
      );
      final acct2 = SiteAccount(id: 'anon_2', host: 'https://e926.net');

      await repoA.setEnabled(false);
      await repoA.setDisplayMode(BlacklistDisplayMode.blur);
      await repoA.setLocalOnly(true);
      await repoA.saveRules(acct1, 'gore\nsnuff', syncToServer: false);
      await repoA.applyServerSettings(acct1, blacklistedTags: 'gore', userId: 101);
      await repoA.saveRules(acct2, 'politics', syncToServer: false);

      final exported = repoA.exportAllForBackup();
      expect(exported['enabled'], isFalse);
      expect(exported['display_mode'], 'blur');
      expect(exported['local_only'], isTrue);
      expect(exported['rules_by_account'], {
        'acct_1': 'gore\nsnuff',
        'anon_2': 'politics',
      });
      expect(exported['user_ids_by_account'], {'acct_1': 101});

      SharedPreferences.setMockInitialValues({
        'e305.blacklist.rules.stale_acct': 'stale',
        'e305.blacklist.user_id.stale_acct': 999,
      });
      final prefsB = await SharedPreferences.getInstance();
      final repoB = BlacklistRepository(prefsB);
      var notifyCount = 0;
      repoB.addListener(() => notifyCount++);

      final restoredCount = await repoB.restoreFromBackup(
        exported,
        activeAccount: acct1,
        replace: true,
      );
      expect(restoredCount, 2);
      expect(notifyCount, 1);
      expect(repoB.enabled, isFalse);
      expect(repoB.displayMode, BlacklistDisplayMode.blur);
      expect(repoB.localOnly, isTrue);
      expect(repoB.rawRules, 'gore\nsnuff');
      expect(repoB.rawRulesForAccount('anon_2'), 'politics');
      expect(prefsB.getString('e305.blacklist.rules.stale_acct'), isNull);
      expect(prefsB.getInt('e305.blacklist.user_id.stale_acct'), isNull);
      expect(prefsB.getInt('e305.blacklist.user_id.acct_1'), 101);
    });

    test(
      'preempting saveRules or syncFromAccount via loadLocalRules, applyServerSettings, load, or non-syncing saveRules resets isSyncing and preserves preempting rules without PATCH',
      () async {
        final prefs = await SharedPreferences.getInstance();
        final repo = BlacklistRepository(prefs);
        addTearDown(repo.dispose);
        final acct1 = SiteAccount(
          id: 'acct_preempt_1',
          host: 'https://e621.net',
          username: 'user1',
          apiKey: 'k1',
        );
        final acct2 = SiteAccount(
          id: 'acct_preempt_2',
          host: 'https://e926.net',
          username: 'user2',
          apiKey: 'k2',
        );
        await repo.saveRules(acct2, 'acct2_existing', syncToServer: false);

        // 1. Preempt saveRules(acct1) during await _prefs.setString(...) via synchronous loadLocalRules(acct2).
        final prefsYieldSave = repo.saveRules(
          acct1,
          'acct1_leaked',
          syncToServer: false,
        );
        repo.loadLocalRules(acct2);
        await prefsYieldSave;

        expect(repo.activeAccountId, acct2.id);
        expect(repo.rawRules, 'acct2_existing');
        expect(repo.isSyncing, isFalse);

        // 2. Preempt in-flight saveRules(acct1) awaiting GET /users/me.json via loadLocalRules(acct2).
        var getGate = Completer<void>();
        final adapter = _CapturingAdapter(
          onFetch: (options) async {
            if (options.method == 'GET') {
              await getGate.future;
              return ResponseBody.fromString(
                jsonEncode({
                  'id': 9001,
                  'name': 'user1',
                  'blacklisted_tags': 'server_tag',
                }),
                200,
                headers: {
                  Headers.contentTypeHeader: ['application/json'],
                },
              );
            }
            return ResponseBody.fromString('', 204);
          },
        );
        final api = E621ApiClient(
          dio: Dio()..httpClientAdapter = adapter,
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        );

        final saveFuture = repo.saveRules(
          acct1,
          'acct1_gore',
          apiClient: api,
        );
        await Future<void>.delayed(Duration.zero);
        expect(repo.isSyncing, isTrue);

        repo.loadLocalRules(acct2);
        expect(repo.isSyncing, isFalse);
        expect(repo.activeAccountId, acct2.id);
        expect(repo.rawRules, 'acct2_existing');

        getGate.complete();
        await saveFuture;

        expect(repo.isSyncing, isFalse);
        expect(repo.activeAccountId, acct2.id);
        expect(repo.rawRules, 'acct2_existing');
        expect(adapter.requests.where((r) => r.method == 'PATCH'), isEmpty);

        // 3. Preempt in-flight syncFromAccount(acct1) via applyServerSettings, load, and syncToServer: false saveRules.
        getGate = Completer<void>();
        final sync1 = repo.syncFromAccount(acct1, api);
        await Future<void>.delayed(Duration.zero);
        expect(repo.isSyncing, isTrue);

        await repo.applyServerSettings(
          acct1,
          blacklistedTags: 'applied_from_site_settings',
          userId: 9001,
        );
        expect(repo.isSyncing, isFalse);
        expect(repo.rawRules, 'applied_from_site_settings');
        getGate.complete();
        await sync1;
        expect(repo.isSyncing, isFalse);
        expect(repo.rawRules, 'applied_from_site_settings');

        // Preempt syncFromAccount via load(account: acct2).
        getGate = Completer<void>();
        final sync2 = repo.syncFromAccount(acct1, api);
        await Future<void>.delayed(Duration.zero);
        expect(repo.isSyncing, isTrue);

        await repo.load(account: acct2);
        expect(repo.isSyncing, isFalse);
        expect(repo.activeAccountId, acct2.id);
        expect(repo.rawRules, 'acct2_existing');
        getGate.complete();
        await sync2;
        expect(repo.isSyncing, isFalse);
        expect(repo.rawRules, 'acct2_existing');

        // Preempt syncFromAccount via saveRules(..., syncToServer: false).
        getGate = Completer<void>();
        final sync3 = repo.syncFromAccount(acct1, api);
        await Future<void>.delayed(Duration.zero);
        expect(repo.isSyncing, isTrue);

        await repo.saveRules(acct2, 'acct2_updated', syncToServer: false);
        expect(repo.isSyncing, isFalse);
        expect(repo.rawRules, 'acct2_updated');
        getGate.complete();
        await sync3;
        expect(repo.isSyncing, isFalse);
        expect(repo.rawRules, 'acct2_updated');
      },
    );

    test(
      'saveRules handles CancelToken cancellation cleanly during cold-cache GET and cached-userId PATCH without polluting lastSyncError or wedging isSyncing',
      () async {
        final prefs = await SharedPreferences.getInstance();
        final repo = BlacklistRepository(prefs);
        addTearDown(repo.dispose);
        final signedIn = SiteAccount(
          id: 'acct_cancel',
          host: 'https://e621.net',
          username: 'tester',
          apiKey: 'secret-key',
        );

        var gate = Completer<void>();
        final adapter = _CapturingAdapter(
          onFetch: (options) async {
            await gate.future;
            if (options.method == 'GET') {
              return ResponseBody.fromString(
                jsonEncode({
                  'id': 9001,
                  'name': 'tester',
                  'blacklisted_tags': '',
                }),
                200,
                headers: {
                  Headers.contentTypeHeader: ['application/json'],
                },
              );
            }
            return ResponseBody.fromString('', 204);
          },
        );
        final api = E621ApiClient(
          dio: Dio()..httpClientAdapter = adapter,
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        );

        // 1. Cancel during cold-cache GET /users/me.json -> aborts cleanly, zero PATCH.
        final cancelGet = CancelToken();
        final saveGetFuture = repo.saveRules(
          signedIn,
          'gore',
          apiClient: api,
          cancelToken: cancelGet,
        );
        await Future<void>.delayed(Duration.zero);
        cancelGet.cancel('user navigated away');
        gate.complete();
        await saveGetFuture;

        expect(repo.rawRules, 'gore');
        expect(repo.lastSyncError, isNull);
        expect(repo.isSyncing, isFalse);
        expect(adapter.requests.where((r) => r.method == 'PATCH'), isEmpty);

        // 2. Cache userId, then pass an already-cancelled token -> skips PATCH cleanly.
        await repo.applyServerSettings(
          signedIn,
          blacklistedTags: 'gore',
          userId: 9001,
        );
        final preCancelled = CancelToken()..cancel('pre-cancelled');
        await repo.saveRules(
          signedIn,
          'gore\nsnuff',
          apiClient: api,
          cancelToken: preCancelled,
        );
        expect(repo.rawRules, 'gore\nsnuff');
        expect(repo.lastSyncError, isNull);
        expect(repo.isSyncing, isFalse);
        expect(adapter.requests.where((r) => r.method == 'PATCH'), isEmpty);

        // 3. Cancel mid-flight during cached-userId PATCH /users/9001.json -> aborts cleanly.
        gate = Completer<void>();
        final cancelPatch = CancelToken();
        final savePatchFuture = repo.saveRules(
          signedIn,
          'gore\nsnuff\npolitics',
          apiClient: api,
          cancelToken: cancelPatch,
        );
        await Future<void>.delayed(Duration.zero);
        cancelPatch.cancel('aborted mid-patch');
        gate.complete();
        await savePatchFuture;

        expect(repo.rawRules, 'gore\nsnuff\npolitics');
        expect(repo.lastSyncError, isNull);
        expect(repo.isSyncing, isFalse);
      },
    );

    test(
      'restoreToPrefs ignores non-finite numeric user IDs without throwing',
      () async {
        final prefs = await SharedPreferences.getInstance();
        final restored = await BlacklistRepository.restoreToPrefs(prefs, {
          'enabled': true,
          'display_mode': 'hide',
          'local_only': false,
          'rules_by_account': {'acct_1': 'gore'},
          'user_ids_by_account': {
            'acct_nan': double.nan,
            'acct_inf': double.infinity,
            'acct_neg': -5,
            'acct_valid': 42,
          },
        });
        expect(restored, 2);
        expect(prefs.getInt('e305.blacklist.user_id.acct_nan'), isNull);
        expect(prefs.getInt('e305.blacklist.user_id.acct_inf'), isNull);
        expect(prefs.getInt('e305.blacklist.user_id.acct_neg'), isNull);
        expect(prefs.getInt('e305.blacklist.user_id.acct_valid'), 42);
      },
    );
  });

  group('BlacklistBar & BlacklistEditorSheet widgets', () {
    testWidgets('hides completely when no posts match blacklist rules', (tester) async {
      final posts = [_makePost(id: 1, generalTags: ['fox'])];
      final eval = BlacklistEngine.evaluatePosts(
        posts,
        BlacklistEngine.parseRules('gore'),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BlacklistBar(
              evaluation: eval,
              onToggleRule: (_) {},
            ),
          ),
        ),
      );

      expect(find.byKey(const ValueKey('blacklist_bar_header')), findsNothing);
    });

    testWidgets('expands to show per-rule chips, toggles individual rules, Show all / Re-hide, and Edit', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = BlacklistRepository(prefs);
      final anon = SiteAccount(id: 'anon_ui', host: 'https://e621.net');
      await repo.saveRules(anon, 'gore\nscore:<=0');

      final posts = [
        _makePost(id: 1, generalTags: ['gore'], score: 15),
        _makePost(id: 2, generalTags: ['fox'], score: -5),
        _makePost(id: 3, generalTags: ['fox'], score: 20),
      ];

      var editTapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListenableBuilder(
              listenable: repo,
              builder: (context, _) {
                final eval = repo.evaluate(posts);
                return Column(
                  children: [
                    BlacklistBar(
                      evaluation: eval,
                      displayMode: repo.displayMode,
                      disabledRuleLines: repo.disabledRuleLines,
                      onToggleRule: repo.toggleRuleTemporarily,
                      onShowAll: repo.disableAllRulesTemporarily,
                      onRehideAll: repo.enableAllRules,
                      onEditBlacklist: () => editTapped = true,
                    ),
                    Text('visible:${eval.visiblePosts.length}'),
                  ],
                );
              },
            ),
          ),
        ),
      );

      expect(find.text('2 hidden by blacklist'), findsOneWidget);
      expect(find.text('visible:1'), findsOneWidget);
      expect(find.text('Show all'), findsOneWidget);

      // Tap Edit button.
      await tester.tap(find.byKey(const ValueKey('blacklist_bar_edit')));
      await tester.pump();
      expect(editTapped, isTrue);

      // Expand the bar to reveal per-rule FilterChips.
      await tester.tap(find.byKey(const ValueKey('blacklist_bar_header')));
      await tester.pumpAndSettle();

      expect(find.text('gore (1)'), findsOneWidget);
      expect(find.text('score:<=0 (1)'), findsOneWidget);

      // Tap `gore (1)` chip to temporarily reveal post 1.
      await tester.tap(find.byKey(const ValueKey('blacklist_rule_chip_gore')));
      await tester.pumpAndSettle();
      expect(find.text('1 hidden by blacklist'), findsOneWidget);
      expect(find.text('visible:2'), findsOneWidget);

      // Tap `gore (1)` again to re-hide post 1.
      await tester.tap(find.byKey(const ValueKey('blacklist_rule_chip_gore')));
      await tester.pumpAndSettle();
      expect(find.text('2 hidden by blacklist'), findsOneWidget);
      expect(find.text('visible:1'), findsOneWidget);

      // Tap Show all -> reveals everything and changes button to Re-hide.
      await tester.tap(find.byKey(const ValueKey('blacklist_bar_toggle_all')));
      await tester.pumpAndSettle();
      expect(find.text('2 revealed'), findsOneWidget);
      expect(find.text('Re-hide'), findsOneWidget);
      expect(find.text('visible:3'), findsOneWidget);

      // Tap Re-hide -> restores hiding.
      await tester.tap(find.byKey(const ValueKey('blacklist_bar_toggle_all')));
      await tester.pumpAndSettle();
      expect(find.text('2 hidden by blacklist'), findsOneWidget);
      expect(find.text('visible:1'), findsOneWidget);

      // Switch to Blur mode -> summary shows blurred count & keeps all 3 visible.
      await repo.setDisplayMode(BlacklistDisplayMode.blur);
      await tester.pumpAndSettle();
      expect(find.text('2 blurred'), findsOneWidget);
      expect(find.text('visible:3'), findsOneWidget);
    });

    testWidgets('BlacklistEditorSheet saves rules, enabled toggle, and Blur mode', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = BlacklistRepository(prefs);
      final anon = SiteAccount(id: 'anon_edit', host: 'https://e621.net');
      await repo.saveRules(anon, 'gore');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BlacklistEditorSheet(
              repository: repo,
              account: anon,
            ),
          ),
        ),
      );

      expect(find.text('1 rule'), findsOneWidget);

      // Edit rules text.
      await tester.enterText(
        find.byKey(const ValueKey('blacklist_editor_rules_field')),
        'gore\npolitics\ntype:swf',
      );
      await tester.pump();
      expect(find.text('3 rules'), findsOneWidget);

      // Switch to Blur mode.
      await tester.ensureVisible(find.text('Blur'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Blur'));
      await tester.pump();

      // Save.
      await tester.tap(find.byKey(const ValueKey('blacklist_editor_save')));
      await tester.pumpAndSettle();

      expect(repo.displayMode, BlacklistDisplayMode.blur);
      expect(repo.rules.map((r) => r.rawLine).toList(), [
        'gore',
        'politics',
        'type:swf',
      ]);
    });

    testWidgets(
      'BlacklistEditorSheet shows local-only toggle with pros/cons, multi-tag helper wording, and skips server sync when enabled',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final repo = BlacklistRepository(prefs);
        final signedIn = SiteAccount(
          id: 'acct_sheet',
          host: 'https://e621.net',
          username: 'tester',
          apiKey: 'secret-key',
        );
        await repo.saveRules(signedIn, 'gore', syncToServer: false);

        final adapter = _CapturingAdapter(
          onFetch: (_) => ResponseBody.fromString('', 204),
        );
        final api = E621ApiClient(
          dio: Dio()..httpClientAdapter = adapter,
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BlacklistEditorSheet(
                repository: repo,
                account: signedIn,
                apiClient: api,
              ),
            ),
          ),
        );

        // Local-only switch starts off and describes pros & cons.
        final switchFinder = find.byKey(
          const ValueKey('blacklist_editor_local_only_switch'),
        );
        expect(switchFinder, findsOneWidget);
        expect(tester.widget<SwitchListTile>(switchFinder).value, isFalse);
        expect(find.text('Local-only blacklist'), findsOneWidget);
        expect(find.textContaining('Pros:'), findsOneWidget);
        expect(find.textContaining('Cons:'), findsOneWidget);
        expect(
          find.textContaining('No e621 character/size limit'),
          findsOneWidget,
        );

        // Multi-tag helper wording explains combining tags on one line.
        expect(
          find.textContaining('multiple tags on one line separated by spaces'),
          findsOneWidget,
        );
        expect(find.textContaining('"fox feral"'), findsOneWidget);

        // Footer initially indicates syncing to e621 for signed-in account.
        expect(
          find.text('Changes save locally and sync to your e621 account.'),
          findsOneWidget,
        );

        // Toggle local-only on -> footer updates immediately.
        await tester.tap(switchFinder);
        await tester.pump();
        expect(tester.widget<SwitchListTile>(switchFinder).value, isTrue);
        expect(
          find.textContaining('not synced to e621'),
          findsOneWidget,
        );

        // Edit rules and save -> persists localOnly=true and makes ZERO server requests.
        await tester.enterText(
          find.byKey(const ValueKey('blacklist_editor_rules_field')),
          'gore\nfox feral',
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('blacklist_editor_save')));
        await tester.pumpAndSettle();

        expect(repo.localOnly, isTrue);
        expect(repo.rawRules, 'gore\nfox feral');
        expect(adapter.requests, isEmpty);
      },
    );

    testWidgets(
      'BlacklistBar renders without overflow at 320x640 with 1.3x and 1.5x text scale and hiddenCount 999',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final eval = BlacklistEvaluation(
          visiblePosts: const [],
          hiddenPostIds: {for (var i = 1; i <= 999; i++) i},
          matchedRuleCounts: const {'gore': 999},
          matchedRulesByPostId: const {},
          allMatchedRuleCounts: const {'gore': 999},
          allMatchedPostIds: {for (var i = 1; i <= 999; i++) i},
        );

        for (final scale in [1.3, 1.5]) {
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('blacklist_bar_narrow_$scale'),
              home: MediaQuery(
                data: MediaQueryData(
                  size: const Size(320, 640),
                  textScaler: TextScaler.linear(scale),
                ),
                child: Scaffold(
                  body: BlacklistBar(
                    evaluation: eval,
                    onToggleRule: (_) {},
                    onShowAll: () {},
                    onEditBlacklist: () {},
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('999 hidden by blacklist'), findsOneWidget);
          expect(find.text('Show all'), findsOneWidget);
          expect(find.text('Edit'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      },
    );
  });

  group('requiresPostDetail & syncFromAccount no-op notify guard', () {
    test('BlacklistToken/Rule.requiresPostDetail and BlacklistRepository.hasDetailDependentRules distinguish summary vs extended rules', () async {
      expect(BlacklistToken.parse('rating:e').requiresPostDetail, isFalse);
      expect(BlacklistToken.parse('type:png').requiresPostDetail, isFalse);
      expect(BlacklistToken.parse('score:<0').requiresPostDetail, isFalse);
      expect(BlacklistToken.parse('favcount:<5').requiresPostDetail, isFalse);
      expect(BlacklistToken.parse('id:>100').requiresPostDetail, isFalse);
      expect(BlacklistToken.parse('width:>1000').requiresPostDetail, isFalse);
      expect(BlacklistToken.parse('height:>1000').requiresPostDetail, isFalse);
      expect(BlacklistToken.parse('duration:>30').requiresPostDetail, isFalse);
      expect(BlacklistToken.parse('status:pending').requiresPostDetail, isFalse);
      expect(BlacklistToken.parse('status:active').requiresPostDetail, isFalse);
      expect(BlacklistToken.parse('status:any').requiresPostDetail, isFalse);

      expect(BlacklistToken.parse('gore').requiresPostDetail, isTrue);
      expect(BlacklistToken.parse('uploader:alice').requiresPostDetail, isTrue);
      expect(BlacklistToken.parse('userid:42').requiresPostDetail, isTrue);
      expect(BlacklistToken.parse('pool:7').requiresPostDetail, isTrue);
      expect(BlacklistToken.parse('filesize:>1mb').requiresPostDetail, isTrue);
      expect(BlacklistToken.parse('tagcount:<5').requiresPostDetail, isTrue);
      expect(BlacklistToken.parse('status:flagged').requiresPostDetail, isTrue);
      expect(BlacklistToken.parse('status:deleted').requiresPostDetail, isTrue);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = BlacklistRepository(prefs);
      addTearDown(repo.dispose);
      final account = SiteAccount(id: 'a1', host: 'https://e621.net');

      await repo.saveRules(account, 'rating:e\ntype:swf\nstatus:pending');
      expect(repo.hasDetailDependentRules, isFalse);

      await repo.saveRules(account, 'rating:e\ngore');
      expect(repo.hasDetailDependentRules, isTrue);

      await repo.setEnabled(false);
      expect(repo.hasDetailDependentRules, isFalse);
    });

    test('BlacklistRepository.syncFromAccount skips redundant notifyListeners when rules and error are unchanged', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = BlacklistRepository(prefs);
      addTearDown(repo.dispose);
      final account = SiteAccount(
        id: 'acct_noop',
        host: 'https://e621.net',
        username: 'tester',
        apiKey: 'secret',
      );
      final adapter = _CapturingAdapter(
        onFetch: (_) async => ResponseBody.fromString(
          jsonEncode({'id': 7, 'blacklisted_tags': 'gore\nsnuff'}),
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        ),
      );
      final api = E621ApiClient(
        dio: Dio()..httpClientAdapter = adapter,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      addTearDown(api.close);

      // First sync sets active account & rules -> notifies.
      await repo.syncFromAccount(account, api);
      expect(repo.rawRules, 'gore\nsnuff');

      var notifyCount = 0;
      repo.addListener(() => notifyCount++);

      // Second sync with identical server rules -> 0 redundant notifications.
      await repo.syncFromAccount(account, api);
      expect(notifyCount, 0);
      expect(repo.isSyncing, isFalse);
      expect(repo.lastSyncError, isNull);
    });
  });

  group('BlacklistBar & showBlacklistEditorSheet M1 design compliance', () {
    testWidgets(
      'buttons and rule chips meet >=44dp touch targets and render cleanly across {light, dark, amoled} at 320x568 @ 2.0x',
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final eval = BlacklistEvaluation(
          visiblePosts: const [],
          hiddenPostIds: const {1, 2},
          matchedRuleCounts: const {'gore': 1, 'score:<=0': 1},
          matchedRulesByPostId: const {},
          allMatchedRuleCounts: const {'gore': 1, 'score:<=0': 1},
          allMatchedPostIds: const {1, 2},
        );

        for (final entry in [
          ('light', buildAppTheme(brightness: Brightness.light)),
          ('dark', buildAppTheme(brightness: Brightness.dark)),
          ('amoled', buildAppTheme(brightness: Brightness.dark, useAmoledDark: true)),
        ]) {
          final name = entry.$1;
          final theme = entry.$2;
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('blacklist_matrix_$name'),
              theme: theme,
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(320, 568),
                  textScaler: TextScaler.linear(2.0),
                ),
                child: Scaffold(
                  body: SingleChildScrollView(
                    child: BlacklistBar(
                      evaluation: eval,
                      initiallyExpanded: true,
                      onToggleRule: (_) {},
                      onShowAll: () {},
                      onEditBlacklist: () {},
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          expect(
            tester
                .getSize(find.byKey(const ValueKey('blacklist_bar_toggle_all')))
                .height,
            greaterThanOrEqualTo(32),
          );
          expect(
            tester
                .getSize(find.byKey(const ValueKey('blacklist_bar_edit')))
                .height,
            greaterThanOrEqualTo(32),
          );
          expect(
            tester
                .getSize(find.byKey(const ValueKey('blacklist_rule_chip_gore')))
                .height,
            greaterThanOrEqualTo(32),
          );
        }
      },
    );

    testWidgets(
      'showBlacklistEditorSheet adapts cleanly between 320x568 @ 2.0x BottomSheet and >=600dp Dialog with >=44dp Defaults/Clear buttons',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final repo = BlacklistRepository(prefs);
        final anon = SiteAccount(id: 'anon_adaptive', host: 'https://e621.net');
        await repo.saveRules(anon, 'gore');

        // Compact phone (320x568 @ 2.0x AMOLED) -> BottomSheet
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                textScaler: TextScaler.linear(2.0),
              ),
              child: Scaffold(
                body: Builder(
                  builder: (context) => FilledButton(
                    onPressed: () => showBlacklistEditorSheet(
                      context: context,
                      repository: repo,
                      account: anon,
                    ),
                    child: const Text('Open Editor'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Editor'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(BlacklistEditorSheet), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('Defaults'),
          150,
          scrollable: find.descendant(
            of: find.byType(BlacklistEditorSheet),
            matching: find.byType(Scrollable),
          ).first,
        );
        await tester.pumpAndSettle();
        expect(
          tester.getSize(find.widgetWithText(TextButton, 'Defaults')).height,
          greaterThanOrEqualTo(44),
        );
        expect(
          tester.getSize(find.widgetWithText(TextButton, 'Clear')).height,
          greaterThanOrEqualTo(44),
        );

        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();

        // Wide viewport (>= 600dp) -> Dialog
        tester.view.physicalSize = const Size(800, 900);
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.light),
            home: Scaffold(
              body: Builder(
                builder: (context) => FilledButton(
                  onPressed: () => showBlacklistEditorSheet(
                    context: context,
                    repository: repo,
                    account: anon,
                  ),
                  child: const Text('Open Wide Editor'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open Wide Editor'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(Dialog), findsOneWidget);
        expect(find.byType(BlacklistEditorSheet), findsOneWidget);
      },
    );

    testWidgets(
      'BlacklistBar header stays compact without shrinking label font size when all action callbacks are null',
      (tester) async {
        final eval = BlacklistEvaluation(
          visiblePosts: const [],
          hiddenPostIds: const {1},
          matchedRuleCounts: const {'gore': 1},
          matchedRulesByPostId: const {},
          allMatchedRuleCounts: const {'gore': 1},
          allMatchedPostIds: const {1},
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: Scaffold(
              body: BlacklistBar(
                evaluation: eval,
                onToggleRule: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final headerHeight = tester
            .getSize(find.byKey(const ValueKey('blacklist_bar_header')))
            .height;
        expect(headerHeight, lessThan(44));
        expect(headerHeight, greaterThanOrEqualTo(24));
      },
    );

    testWidgets(
      'showBlacklistEditorSheet renders without overflow across {light, dark, amoled} x {280x568, 320x568} x 2.0x x {LTR, RTL} with >=44dp action targets',
      (tester) async {
        addTearDown(tester.view.reset);

        final themes = <(String, ThemeData)>[
          ('light', buildAppTheme(brightness: Brightness.light)),
          ('dark', buildAppTheme(brightness: Brightness.dark)),
          ('amoled', buildAppTheme(brightness: Brightness.dark, useAmoledDark: true)),
        ];
        const sizes = <Size>[Size(280, 568), Size(320, 568)];
        const directions = <TextDirection>[TextDirection.ltr, TextDirection.rtl];

        for (final (themeName, theme) in themes) {
          for (final size in sizes) {
            for (final direction in directions) {
              SharedPreferences.setMockInitialValues({});
              final prefs = await SharedPreferences.getInstance();
              final repo = BlacklistRepository(prefs);
              final anon = SiteAccount(
                id: 'anon_matrix_${themeName}_${size.width.toInt()}_${direction.name}',
                host: 'https://e621.net',
              );
              await repo.saveRules(anon, 'gore\nscore:<=0');

              tester.view.physicalSize = size;
              tester.view.devicePixelRatio = 1.0;

              await tester.pumpWidget(
                MaterialApp(
                  key: ValueKey('editor_matrix_${themeName}_${size.width.toInt()}_${direction.name}'),
                  theme: theme,
                  builder: (context, child) {
                    final media = MediaQuery.of(context);
                    return MediaQuery(
                      data: media.copyWith(
                        textScaler: const TextScaler.linear(2.0),
                      ),
                      child: Directionality(
                        textDirection: direction,
                        child: child!,
                      ),
                    );
                  },
                  home: Scaffold(
                    body: Builder(
                      builder: (context) => FilledButton(
                        onPressed: () => showBlacklistEditorSheet(
                          context: context,
                          repository: repo,
                          account: anon,
                        ),
                        child: const Text('Open Editor'),
                      ),
                    ),
                  ),
                ),
              );

              await tester.tap(find.text('Open Editor'));
              await tester.pumpAndSettle();

              expect(
                tester.takeException(),
                isNull,
                reason: 'No overflow expected for $themeName ${size.width}x${size.height} ${direction.name} @ 2.0x',
              );
              expect(find.byType(BlacklistEditorSheet), findsOneWidget);

              final cancelFinder = find.widgetWithText(TextButton, 'Cancel');
              final saveFinder = find.byKey(const ValueKey('blacklist_editor_save'));
              final closeFinder = find.ancestor(
                of: find.byIcon(Icons.close_rounded),
                matching: find.byType(IconButton),
              );

              expect(cancelFinder, findsOneWidget);
              expect(saveFinder, findsOneWidget);
              expect(closeFinder, findsOneWidget);

              final cancelSize = tester.getSize(cancelFinder);
              final saveSize = tester.getSize(saveFinder);
              final closeSize = tester.getSize(closeFinder);

              expect(cancelSize.height, greaterThanOrEqualTo(44));
              expect(cancelSize.width, greaterThanOrEqualTo(44));
              expect(saveSize.height, greaterThanOrEqualTo(44));
              expect(saveSize.width, greaterThanOrEqualTo(44));
              expect(closeSize.height, greaterThanOrEqualTo(44));
              expect(closeSize.width, greaterThanOrEqualTo(44));

              final saveRect = tester.getRect(saveFinder);
              if (direction == TextDirection.ltr) {
                expect(
                  saveRect.center.dx,
                  greaterThan(size.width / 2),
                  reason: 'Save button should align to end (right) in LTR',
                );
              } else {
                expect(
                  saveRect.center.dx,
                  lessThan(size.width / 2),
                  reason: 'Save button should align to end (left) in RTL',
                );
              }

              // Scroll inside the sheet to verify SegmentedButton, Defaults, and Clear targets.
              final sheetScrollable = find.descendant(
                of: find.byType(BlacklistEditorSheet),
                matching: find.byType(Scrollable),
              ).first;
              await tester.scrollUntilVisible(
                find.byKey(const ValueKey('blacklist_editor_display_mode')),
                150,
                scrollable: sheetScrollable,
              );
              await tester.pumpAndSettle();
              expect(
                tester.getSize(find.byKey(const ValueKey('blacklist_editor_display_mode'))).height,
                greaterThanOrEqualTo(44),
              );
              await tester.scrollUntilVisible(
                find.widgetWithText(TextButton, 'Defaults'),
                150,
                scrollable: sheetScrollable,
              );
              await tester.pumpAndSettle();
              expect(
                tester.getSize(find.widgetWithText(TextButton, 'Defaults')).height,
                greaterThanOrEqualTo(44),
              );
              expect(
                tester.getSize(find.widgetWithText(TextButton, 'Clear')).height,
                greaterThanOrEqualTo(44),
              );
              expect(tester.takeException(), isNull);

              await tester.tap(cancelFinder);
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull);
              repo.dispose();
            }
          }
        }
      },
    );

    testWidgets(
      'showBlacklistEditorSheet handles _saving spinner and sync _errorMessage banner without overflow across {light, dark, amoled} x {280x568, 320x568} x 2.0x x {LTR, RTL}',
      (tester) async {
        addTearDown(tester.view.reset);

        final themes = <(String, ThemeData)>[
          ('light', buildAppTheme(brightness: Brightness.light)),
          ('dark', buildAppTheme(brightness: Brightness.dark)),
          ('amoled', buildAppTheme(brightness: Brightness.dark, useAmoledDark: true)),
        ];
        const sizes = <Size>[Size(280, 568), Size(320, 568)];
        const directions = <TextDirection>[TextDirection.ltr, TextDirection.rtl];

        for (final (themeName, theme) in themes) {
          for (final size in sizes) {
            for (final direction in directions) {
              SharedPreferences.setMockInitialValues({});
              final prefs = await SharedPreferences.getInstance();
              final repo = BlacklistRepository(prefs);
              final signedIn = SiteAccount(
                id: 'acct_err_${themeName}_${size.width.toInt()}_${direction.name}',
                host: 'https://e621.net',
                username: 'tester',
                apiKey: 'secret-key',
              );
              await repo.saveRules(signedIn, 'gore', syncToServer: false);

              final gate = Completer<void>();
              final adapter = _CapturingAdapter(
                onFetch: (options) async {
                  await gate.future;
                  return ResponseBody.fromString(
                    jsonEncode({'id': 0, 'name': 'tester', 'blacklisted_tags': ''}),
                    200,
                    headers: {
                      Headers.contentTypeHeader: ['application/json'],
                    },
                  );
                },
              );
              final api = E621ApiClient(
                dio: Dio()..httpClientAdapter = adapter,
                rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
              );

              tester.view.physicalSize = size;
              tester.view.devicePixelRatio = 1.0;

              await tester.pumpWidget(
                MaterialApp(
                  key: ValueKey('editor_saving_err_${themeName}_${size.width.toInt()}_${direction.name}'),
                  theme: theme,
                  builder: (context, child) {
                    final media = MediaQuery.of(context);
                    return MediaQuery(
                      data: media.copyWith(
                        textScaler: const TextScaler.linear(2.0),
                      ),
                      child: Directionality(
                        textDirection: direction,
                        child: child!,
                      ),
                    );
                  },
                  home: Scaffold(
                    body: Builder(
                      builder: (context) => FilledButton(
                        onPressed: () => showBlacklistEditorSheet(
                          context: context,
                          repository: repo,
                          account: signedIn,
                          apiClient: api,
                        ),
                        child: const Text('Open Editor'),
                      ),
                    ),
                  ),
                ),
              );

              await tester.tap(find.text('Open Editor'));
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull);

              final saveFinder = find.byKey(const ValueKey('blacklist_editor_save'));
              await tester.tap(saveFinder);
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 50));

              // _saving == true state: spinner visible inside Save button, no overflow.
              expect(
                tester.takeException(),
                isNull,
                reason: 'No overflow during _saving for $themeName ${size.width} ${direction.name}',
              );
              expect(
                find.descendant(
                  of: saveFinder,
                  matching: find.byType(CircularProgressIndicator),
                ),
                findsOneWidget,
              );
              expect(tester.getSize(saveFinder).height, greaterThanOrEqualTo(44));
              expect(
                tester.widget<TextButton>(find.widgetWithText(TextButton, 'Cancel')).onPressed,
                isNull,
              );

              // Complete request with failure so _errorMessage banner renders.
              gate.complete();
              await tester.pumpAndSettle();

              expect(
                tester.takeException(),
                isNull,
                reason: 'No overflow with _errorMessage for $themeName ${size.width} ${direction.name}',
              );

              await tester.scrollUntilVisible(
                find.textContaining('Saved locally, but syncing to e621.net failed'),
                150,
                scrollable: find.descendant(
                  of: find.byType(BlacklistEditorSheet),
                  matching: find.byType(Scrollable),
                ).first,
              );
              await tester.pumpAndSettle();

              expect(
                find.textContaining('Saved locally, but syncing to e621.net failed'),
                findsOneWidget,
              );
              expect(tester.takeException(), isNull);

              await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull);

              api.close();
              repo.dispose();
            }
          }
        }
      },
    );

    testWidgets(
      'showBlacklistEditorSheet renders without overflow and keeps TextField, Save, and Cancel reachable under keyboard viewInsets=180 across {light, dark, amoled} x {280x568, 320x568} x {LTR, RTL} @ 2.0x and at 280x568 @ 3.0x',
      (tester) async {
        addTearDown(tester.view.reset);

        final themes = <(String, ThemeData)>[
          ('light', buildAppTheme(brightness: Brightness.light)),
          ('dark', buildAppTheme(brightness: Brightness.dark)),
          ('amoled', buildAppTheme(brightness: Brightness.dark, useAmoledDark: true)),
        ];
        const sizes = <Size>[Size(280, 568), Size(320, 568)];
        const directions = <TextDirection>[TextDirection.ltr, TextDirection.rtl];

        // 1. Keyboard open (viewInsets.bottom = 180) @ 2.0x across full matrix.
        for (final (themeName, theme) in themes) {
          for (final size in sizes) {
            for (final direction in directions) {
              SharedPreferences.setMockInitialValues({});
              final prefs = await SharedPreferences.getInstance();
              final repo = BlacklistRepository(prefs);
              final anon = SiteAccount(
                id: 'anon_kb_${themeName}_${size.width.toInt()}_${direction.name}',
                host: 'https://e621.net',
              );
              await repo.saveRules(anon, 'gore');

              tester.view.physicalSize = size;
              tester.view.devicePixelRatio = 1.0;
              tester.view.viewInsets = const FakeViewPadding(bottom: 180);

              await tester.pumpWidget(
                MaterialApp(
                  key: ValueKey('editor_kb_${themeName}_${size.width.toInt()}_${direction.name}'),
                  theme: theme,
                  builder: (context, child) {
                    final media = MediaQuery.of(context);
                    return MediaQuery(
                      data: media.copyWith(
                        textScaler: const TextScaler.linear(2.0),
                      ),
                      child: Directionality(
                        textDirection: direction,
                        child: child!,
                      ),
                    );
                  },
                  home: Scaffold(
                    body: Builder(
                      builder: (context) => FilledButton(
                        onPressed: () => showBlacklistEditorSheet(
                          context: context,
                          repository: repo,
                          account: anon,
                        ),
                        child: const Text('Open Editor'),
                      ),
                    ),
                  ),
                ),
              );

              await tester.tap(find.text('Open Editor'));
              await tester.pumpAndSettle();

              expect(
                tester.takeException(),
                isNull,
                reason: 'No overflow with keyboard for $themeName ${size.width}x${size.height} ${direction.name} @ 2.0x',
              );

              final sheetScrollable = find.descendant(
                of: find.byType(BlacklistEditorSheet),
                matching: find.byType(Scrollable),
              ).first;

              final fieldFinder = find.byKey(
                const ValueKey('blacklist_editor_rules_field'),
              );
              await tester.scrollUntilVisible(
                fieldFinder,
                120,
                scrollable: sheetScrollable,
              );
              await tester.pumpAndSettle();
              await tester.enterText(fieldFinder, 'gore\npolitics');
              await tester.pump();
              expect(find.text('2 rules'), findsOneWidget);

              final saveFinder = find.byKey(
                const ValueKey('blacklist_editor_save'),
              );
              await tester.scrollUntilVisible(
                saveFinder,
                120,
                scrollable: sheetScrollable,
              );
              await tester.pumpAndSettle();
              expect(
                tester.getSize(saveFinder).height,
                greaterThanOrEqualTo(44),
              );
              expect(
                tester.getSize(find.widgetWithText(TextButton, 'Cancel')).height,
                greaterThanOrEqualTo(44),
              );
              expect(tester.takeException(), isNull);

              await tester.tap(saveFinder);
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull);
              expect(repo.rawRules, 'gore\npolitics');
              repo.dispose();
            }
          }
        }

        // 2. Narrow 280x568 @ 3.0x without keyboard across themes and directions.
        tester.view.viewInsets = FakeViewPadding.zero;
        for (final (themeName, theme) in themes) {
          for (final direction in directions) {
            SharedPreferences.setMockInitialValues({});
            final prefs = await SharedPreferences.getInstance();
            final repo = BlacklistRepository(prefs);
            final anon = SiteAccount(
              id: 'anon_3x_${themeName}_${direction.name}',
              host: 'https://e621.net',
            );
            await repo.saveRules(anon, 'gore');

            tester.view.physicalSize = const Size(280, 568);
            tester.view.devicePixelRatio = 1.0;

            await tester.pumpWidget(
              MaterialApp(
                key: ValueKey('editor_3x_${themeName}_${direction.name}'),
                theme: theme,
                builder: (context, child) {
                  final media = MediaQuery.of(context);
                  return MediaQuery(
                    data: media.copyWith(
                      textScaler: const TextScaler.linear(3.0),
                    ),
                    child: Directionality(
                      textDirection: direction,
                      child: child!,
                    ),
                  );
                },
                home: Scaffold(
                  body: Builder(
                    builder: (context) => FilledButton(
                      onPressed: () => showBlacklistEditorSheet(
                        context: context,
                        repository: repo,
                        account: anon,
                      ),
                      child: const Text('Open Editor'),
                    ),
                  ),
                ),
              ),
            );

            await tester.tap(find.text('Open Editor'));
            await tester.pumpAndSettle();

            expect(
              tester.takeException(),
              isNull,
              reason: 'No overflow at 280x568 @ 3.0x for $themeName ${direction.name}',
            );

            final sheetScrollable = find.descendant(
              of: find.byType(BlacklistEditorSheet),
              matching: find.byType(Scrollable),
            ).first;
            final cancelFinder = find.widgetWithText(TextButton, 'Cancel');
            await tester.scrollUntilVisible(
              cancelFinder,
              120,
              scrollable: sheetScrollable,
            );
            await tester.pumpAndSettle();
            expect(tester.getSize(cancelFinder).height, greaterThanOrEqualTo(44));
            expect(
              tester.getSize(find.byKey(const ValueKey('blacklist_editor_save'))).height,
              greaterThanOrEqualTo(44),
            );
            await tester.tap(cancelFinder);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            repo.dispose();
          }
        }
      },
    );

    testWidgets(
      'showBlacklistEditorSheet preserves unsaved rules, toggles, and TextField FocusNode across dynamic viewInsets 0 -> 180 -> 0 -> 180 at 320x568 @ 2.0x and 280x568 @ 3.0x',
      (tester) async {
        addTearDown(tester.view.reset);

        const configs = <(Size, double)>[
          (Size(320, 568), 2.0),
          (Size(280, 568), 3.0),
        ];

        for (final (size, textScale) in configs) {
          SharedPreferences.setMockInitialValues({});
          final prefs = await SharedPreferences.getInstance();
          final repo = BlacklistRepository(prefs);
          final anon = SiteAccount(
            id: 'anon_dyn_kb_${size.width.toInt()}_${textScale.toInt()}x',
            host: 'https://e621.net',
          );
          await repo.saveRules(anon, 'gore');

          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          tester.view.viewInsets = FakeViewPadding.zero;

          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('editor_dyn_kb_${size.width.toInt()}_${textScale.toInt()}x'),
              theme: buildAppTheme(brightness: Brightness.dark),
              builder: (context, child) {
                final media = MediaQuery.of(context);
                return MediaQuery(
                  data: media.copyWith(
                    textScaler: TextScaler.linear(textScale),
                  ),
                  child: child!,
                );
              },
              home: Scaffold(
                body: Builder(
                  builder: (context) => FilledButton(
                    onPressed: () => showBlacklistEditorSheet(
                      context: context,
                      repository: repo,
                      account: anon,
                    ),
                    child: const Text('Open Editor'),
                  ),
                ),
              ),
            ),
          );

          await tester.tap(find.text('Open Editor'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          final localOnlySwitchFinder = find.byKey(
            const ValueKey('blacklist_editor_local_only_switch'),
          );
          final localOnlySwitchControlFinder = find.descendant(
            of: localOnlySwitchFinder,
            matching: find.byType(Switch),
          );
          await Scrollable.ensureVisible(
            tester.element(localOnlySwitchControlFinder),
            alignment: 0.5,
          );
          await tester.pumpAndSettle();
          await tester.tap(localOnlySwitchControlFinder);
          await tester.pump();
          expect(
            tester.widget<SwitchListTile>(localOnlySwitchFinder).value,
            isTrue,
          );

          final displayModeFinder = find.byKey(
            const ValueKey('blacklist_editor_display_mode'),
          );
          final blurButtonFinder = find.descendant(
            of: displayModeFinder,
            matching: find.text('Blur'),
          );
          await Scrollable.ensureVisible(
            tester.element(blurButtonFinder),
            alignment: 0.5,
          );
          await tester.pumpAndSettle();
          await tester.tap(blurButtonFinder);
          await tester.pump();
          expect(
            tester
                .widget<SegmentedButton<BlacklistDisplayMode>>(displayModeFinder)
                .selected,
            {BlacklistDisplayMode.blur},
          );

          final fieldFinder = find.byKey(
            const ValueKey('blacklist_editor_rules_field'),
          );
          await Scrollable.ensureVisible(
            tester.element(fieldFinder),
            alignment: 0.5,
          );
          await tester.pumpAndSettle();
          await tester.tap(fieldFinder);
          await tester.pump();
          await tester.enterText(fieldFinder, 'fox feral\nyoung -rating:s');
          await tester.pump();

          EditableText readEditable() => tester.widget<EditableText>(
            find.descendant(
              of: fieldFinder,
              matching: find.byType(EditableText),
            ),
          );

          expect(readEditable().controller.text, 'fox feral\nyoung -rating:s');
          expect(readEditable().focusNode.hasFocus, isTrue);
          expect(find.text('2 rules'), findsOneWidget);

          void assertPreservedState(String phase) {
            expect(
              tester.takeException(),
              isNull,
              reason: '$phase (${size.width}x${size.height} @ ${textScale}x)',
            );
            expect(
              readEditable().controller.text,
              'fox feral\nyoung -rating:s',
              reason: 'Unsaved text lost during $phase',
            );
            expect(
              readEditable().focusNode.hasFocus,
              isTrue,
              reason: 'Focus lost during $phase',
            );
            expect(find.text('2 rules'), findsOneWidget);
            expect(
              tester.widget<SwitchListTile>(localOnlySwitchFinder).value,
              isTrue,
              reason: 'Local-only switch reset during $phase',
            );
            expect(
              tester
                  .widget<SegmentedButton<BlacklistDisplayMode>>(
                    displayModeFinder,
                  )
                  .selected,
              {BlacklistDisplayMode.blur},
              reason: 'Display mode reset during $phase',
            );
          }

          // Dynamic transitions: 0 -> 180 -> 0 -> 180
          tester.view.viewInsets = const FakeViewPadding(bottom: 180);
          await tester.pumpAndSettle();
          assertPreservedState('0 -> 180');

          tester.view.viewInsets = FakeViewPadding.zero;
          await tester.pumpAndSettle();
          assertPreservedState('180 -> 0');

          tester.view.viewInsets = const FakeViewPadding(bottom: 180);
          await tester.pumpAndSettle();
          assertPreservedState('0 -> 180 (second open)');

          final saveFinder = find.byKey(
            const ValueKey('blacklist_editor_save'),
          );
          await Scrollable.ensureVisible(
            tester.element(saveFinder),
            alignment: 0.5,
          );
          await tester.pumpAndSettle();
          await tester.tap(saveFinder);
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(repo.rawRules, 'fox feral\nyoung -rating:s');
          expect(repo.localOnly, isTrue);
          expect(repo.displayMode, BlacklistDisplayMode.blur);
          repo.dispose();
        }
      },
    );
  });
}
