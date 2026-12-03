import 'dart:io';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/followed_tags/followed_tag.dart';
import 'package:e305/data/followed_tags/followed_tags_database.dart';
import 'package:e305/data/followed_tags/followed_tags_repository.dart';
import 'package:e305/data/history/view_history_database.dart';
import 'package:e305/data/history/view_history_repository.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/search/post_grid_tile.dart';
import 'package:e305/ui/search/search_screen.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubNewPillsApiClient extends E621ApiClient {
  _StubNewPillsApiClient()
    : super(rateLimiter: ApiRateLimiter(minInterval: Duration.zero));

  final List<FollowedTag> serverTags = [];
  List<PostSummary> searchPosts = const [];
  List<SyncedPost> Function(String tags, String page)? onFetchExtended;
  List<PostSummary> Function(String tags, String page)? onFetchPosts;

  @override
  Future<List<FollowedTag>> fetchTagSubscriptions({
    required SiteAccount account,
    CancelToken? cancelToken,
  }) async {
    return List<FollowedTag>.from(serverTags);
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
    return const [];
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
    if (onFetchPosts != null) {
      return onFetchPosts!(tags, page);
    }
    return searchPosts;
  }

  @override
  Future<List<SyncedPost>> fetchPostsExtended({
    required SiteAccount account,
    String tags = '',
    String page = '1',
    int limit = 100,
    CancelToken? cancelToken,
  }) async {
    return onFetchExtended?.call(tags, page) ?? const [];
  }

  @override
  Future<PostDetail> fetchPostDetail({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async {
    return PostDetail.fromJson({
      'id': postId,
      'rating': 's',
      'description': 'Post $postId',
      'created_at': '2026-01-01T00:00:00Z',
      'updated_at': '2026-01-01T00:00:00Z',
      'file': {
        'width': 800,
        'height': 800,
        'ext': 'png',
        'size': 1000,
        'md5': 'abc$postId',
        'url': 'https://static1.e621.net/data/$postId.png',
      },
      'preview': {
        'width': 150,
        'height': 150,
        'url': 'https://static1.e621.net/data/preview/$postId.jpg',
      },
      'sample': {
        'has': true,
        'width': 800,
        'height': 800,
        'url': 'https://static1.e621.net/data/sample/$postId.jpg',
      },
      'score': {'up': 10, 'down': 0, 'total': 10},
      'fav_count': 5,
      'is_favorited': false,
      'tags': {
        'artist': ['art_a'],
        'general': ['fox'],
      },
      'sources': const <String>[],
      'pools': const <int>[],
      'relationships': {
        'parent_id': null,
        'has_active_children': false,
        'children': const <int>[],
      },
      'flags': {
        'pending': false,
        'flagged': false,
        'note_locked': false,
        'status_locked': false,
        'rating_locked': false,
        'deleted': false,
      },
      'uploader_id': 1,
      'uploader_name': 'alice',
      'comment_count': 0,
    });
  }
}

PostSummary _makeSummary(
  int id, {
  String ext = 'png',
  int width = 800,
  int height = 800,
  double? duration,
  int score = 42,
  int favCount = 19,
}) {
  return PostSummary(
    id: id,
    fileExt: ext,
    width: width,
    height: height,
    duration: duration,
    previewUrl: 'https://static1.e621.net/data/preview/$id.jpg',
    previewWebp: null,
    sampleUrl: 'https://static1.e621.net/data/sample/$id.jpg',
    fileUrl: 'https://static1.e621.net/data/$id.$ext',
    score: score,
    favCount: favCount,
    isFavorited: false,
    rating: 's',
  );
}

SyncedPost _makeSyncedPost(
  int id, {
  String artist = 'art_a',
  List<String> tags = const ['fox'],
  String ext = 'png',
  double? duration,
}) {
  return SyncedPost(
    summary: _makeSummary(id, ext: ext, duration: duration),
    artists: [artist],
    allTags: [artist, ...tags],
  );
}

double _contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final lighter = la > lb ? la : lb;
  final darker = la > lb ? lb : la;
  return (lighter + 0.05) / (darker + 0.05);
}

bool _rectsOverlap(Rect a, Rect b) {
  const epsilon = 0.5;
  return a.left < b.right - epsilon &&
      a.right > b.left + epsilon &&
      a.top < b.bottom - epsilon &&
      a.bottom > b.top + epsilon;
}

void main() {
  group('FollowedTagsRepository NEW post persistence', () {
    test('incremental sync marks newly found posts NEW and persists across database reload without marking initial seed', () async {
      final tempDir = await Directory.systemTemp.createTemp('new_pills_db_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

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
      await settings.setFollowedTagsSyncMode(FollowedTagsSyncMode.local);

      final api = _StubNewPillsApiClient();
      final db1 = FollowedTagsDatabase(
        baseDirectoryProvider: () async => tempDir,
      );
      final repo1 = FollowedTagsRepository(
        accountRepository: accounts,
        settingsRepository: settings,
        apiClient: api,
        database: db1,
      );
      await repo1.initialize();
      await repo1.followTag('fox');

      // 1. Initial seed fetches historical posts 101 and 100 — NOT marked NEW.
      api.onFetchExtended = (tags, page) => [
        _makeSyncedPost(101),
        _makeSyncedPost(100),
      ];
      final seedResult = await repo1.syncNewPosts();
      expect(seedResult.newPostCount, 0);
      expect(repo1.newPostIds, isEmpty);
      expect(repo1.isPostNew(101), isFalse);

      // 2. Incremental sync discovers posts 103 and 102 — marked NEW!
      api.onFetchExtended = (tags, page) {
        if (tags.contains('id:>101')) {
          return [_makeSyncedPost(103), _makeSyncedPost(102)];
        }
        return const [];
      };
      final incResult = await repo1.syncNewPosts();
      expect(incResult.newPostCount, 2);
      expect(repo1.newPostIds, {102, 103});
      expect(repo1.isPostNew(103), isTrue);
      expect(repo1.isPostNew(102), isTrue);
      expect(repo1.isPostNew(101), isFalse);

      repo1.dispose();
      db1.close();

      // 3. Reopen database & repository (simulated app restart) — NEW flags survive!
      final db2 = FollowedTagsDatabase(
        baseDirectoryProvider: () async => tempDir,
      );
      final repo2 = FollowedTagsRepository(
        accountRepository: accounts,
        settingsRepository: settings,
        apiClient: api,
        database: db2,
      );
      await repo2.initialize();
      expect(repo2.newPostIds, {102, 103});
      expect(repo2.isPostNew(102), isTrue);
      expect(repo2.isPostNew(103), isTrue);

      // 4. Clearing a single flag persists.
      await repo2.clearNewFlag(102);
      expect(repo2.newPostIds, {103});
      expect(repo2.isPostNew(102), isFalse);

      // 5. Mark all new as viewed clears all remaining flags.
      await repo2.markAllNewAsViewed();
      expect(repo2.newPostIds, isEmpty);

      repo2.dispose();
      db2.close();

      // 6. Verify cleared state survives another restart.
      final db3 = FollowedTagsDatabase(
        baseDirectoryProvider: () async => tempDir,
      );
      final repo3 = FollowedTagsRepository(
        accountRepository: accounts,
        settingsRepository: settings,
        apiClient: api,
        database: db3,
      );
      await repo3.initialize();
      expect(repo3.newPostIds, isEmpty);
      repo3.dispose();
      db3.close();
    });

    test('server mode tracks NEW posts per account and isolates across account switches', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      final settings = SettingsRepository(prefs);
      await accounts.saveAndActivate(
        host: 'https://e621.net',
        username: 'alice',
        apiKey: 'secret',
      );
      final aliceId = accounts.activeAccount!.id;
      await settings.load();

      final api = _StubNewPillsApiClient()
        ..serverTags.add(
          const FollowedTag(name: 'fox', category: 0, subscriptionId: 1),
        );
      final db = FollowedTagsDatabase.inMemory();
      final repo = FollowedTagsRepository(
        accountRepository: accounts,
        settingsRepository: settings,
        apiClient: api,
        database: db,
      );
      await repo.initialize();

      // Initial server seed sets watermark at 500 with 0 NEW posts.
      api.onFetchExtended = (tags, page) => [_makeSyncedPost(500)];
      await repo.syncNewPosts();
      expect(repo.newPostIds, isEmpty);

      // Incremental server sync finds 502 and 501.
      api.onFetchExtended = (tags, page) {
        if (tags == 'search:subscriptions id:>500') {
          return [_makeSyncedPost(502), _makeSyncedPost(501)];
        }
        return const [];
      };
      final res = await repo.syncNewPosts();
      expect(res.newPostCount, 2);
      expect(repo.newPostIds, {501, 502});

      // Switch to a different account -> NEW flags are isolated per account.
      await accounts.saveAndActivate(
        host: 'https://e926.net',
        username: 'bob',
        apiKey: 'secret2',
      );
      await repo.loadTags();
      expect(repo.newPostIds, isEmpty);

      // Switch back to Alice -> NEW flags restored from SQLite.
      await accounts.activate(aliceId);
      await repo.loadTags();
      expect(repo.newPostIds, {501, 502});

      await repo.clearNewFlags([501, 502]);
      expect(repo.newPostIds, isEmpty);

      repo.dispose();
      db.close();
    });
  });

  group('SearchScreen NEW pills & Mark all as viewed', () {
    Future<
      ({
        AccountRepository accounts,
        SettingsRepository settings,
        _StubNewPillsApiClient api,
        FollowedTagsDatabase followedDb,
        FollowedTagsRepository followedRepo,
        ViewHistoryRepository historyRepo,
      })
    >
    createSeededEnv({
      bool markViewedOnOpen = true,
      bool markViewedFromGrid = false,
      List<SyncedPost>? seedPosts,
      List<SyncedPost>? newPosts,
    }) async {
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
      await settings.setFollowedTagsSyncMode(FollowedTagsSyncMode.local);
      await settings.setMarkViewedOnOpen(markViewedOnOpen);
      await settings.setMarkViewedFromGrid(markViewedFromGrid);

      final api = _StubNewPillsApiClient();
      final followedDb = FollowedTagsDatabase.inMemory();
      final followedRepo = FollowedTagsRepository(
        accountRepository: accounts,
        settingsRepository: settings,
        apiClient: api,
        database: followedDb,
      );
      await followedRepo.initialize();
      await followedRepo.followTag('fox');

      final initialBatch = seedPosts ?? [_makeSyncedPost(201)];
      api.onFetchExtended = (tags, page) => initialBatch;
      await followedRepo.syncNewPosts();

      final latestSeedId = initialBatch
          .map((p) => p.summary.id)
          .reduce((a, b) => a > b ? a : b);
      final newlyFound =
          newPosts ?? [_makeSyncedPost(203), _makeSyncedPost(202)];
      api.onFetchExtended = (tags, page) {
        if (tags.contains('id:>$latestSeedId')) {
          return newlyFound;
        }
        return const [];
      };
      await followedRepo.syncNewPosts();

      api.searchPosts = [
        for (final p in [...newlyFound, ...initialBatch]) p.summary,
      ];

      final historyRepo = ViewHistoryRepository(
        accountRepository: accounts,
        database: ViewHistoryDatabase.inMemory(),
      );
      await historyRepo.initialize();

      return (
        accounts: accounts,
        settings: settings,
        api: api,
        followedDb: followedDb,
        followedRepo: followedRepo,
        historyRepo: historyRepo,
      );
    }

    Future<void> openFollowedTagsSection(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Followed Tags'));
      await tester.pumpAndSettle();
    }

    testWidgets(
      'viewing a post via open clears its NEW pill only when markViewedOnOpen is enabled',
      (tester) async {
        final env = await createSeededEnv(
          markViewedOnOpen: false,
          markViewedFromGrid: false,
        );
        addTearDown(() {
          env.followedRepo.dispose();
          env.followedDb.close();
          env.historyRepo.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: SearchScreen(
              accountRepository: env.accounts,
              settingsRepository: env.settings,
              apiClient: env.api,
              followedTagsRepository: env.followedRepo,
              viewHistoryRepository: env.historyRepo,
              autocompleteDebounce: Duration.zero,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await openFollowedTagsSection(tester);

        // Posts 203 & 202 have NEW pills; seeded post 201 does not.
        expect(
          find.byKey(const ValueKey('post_tile_new_badge_203')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('post_tile_new_badge_202')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('post_tile_new_badge_201')),
          findsNothing,
        );

        // With markViewedOnOpen = false, opening post 203 keeps its NEW pill.
        final tile203 = find.byWidgetPredicate(
          (w) => w is PostGridTile && w.post.id == 203,
        );
        await tester.tap(tile203);
        await tester.pumpAndSettle();
        Navigator.of(tester.element(find.byType(Scaffold).last)).pop();
        await tester.pumpAndSettle();

        expect(env.historyRepo.cachedViewedPostIds, isEmpty);
        expect(env.followedRepo.isPostNew(203), isTrue);
        expect(
          find.byKey(const ValueKey('post_tile_new_badge_203')),
          findsOneWidget,
        );

        // Enable markViewedOnOpen = true -> opening post 203 removes its NEW pill.
        await env.settings.setMarkViewedOnOpen(true);
        await tester.pumpAndSettle();

        await tester.tap(tile203);
        await tester.pumpAndSettle();
        Navigator.of(tester.element(find.byType(Scaffold).last)).pop();
        await tester.pumpAndSettle();

        expect(env.historyRepo.cachedViewedPostIds, contains(203));
        expect(env.followedRepo.isPostNew(203), isFalse);
        expect(
          find.byKey(const ValueKey('post_tile_new_badge_203')),
          findsNothing,
        );
        // Unviewed post 202 still shows NEW.
        expect(env.followedRepo.isPostNew(202), isTrue);
        expect(
          find.byKey(const ValueKey('post_tile_new_badge_202')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'markViewedFromGrid clears NEW pills automatically as tiles become visible in the grid',
      (tester) async {
        final env = await createSeededEnv(
          markViewedOnOpen: false,
          markViewedFromGrid: true,
          seedPosts: [_makeSyncedPost(301)],
          newPosts: [_makeSyncedPost(303), _makeSyncedPost(302)],
        );
        addTearDown(() {
          env.followedRepo.dispose();
          env.followedDb.close();
          env.historyRepo.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: SearchScreen(
              accountRepository: env.accounts,
              settingsRepository: env.settings,
              apiClient: env.api,
              followedTagsRepository: env.followedRepo,
              viewHistoryRepository: env.historyRepo,
              autocompleteDebounce: Duration.zero,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await openFollowedTagsSection(tester);
        // Let the post-frame viewport check & async DB writes flush.
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pumpAndSettle();

        expect(env.historyRepo.cachedViewedPostIds, containsAll([302, 303]));
        expect(env.followedRepo.newPostIds, isEmpty);
        expect(
          find.byKey(const ValueKey('post_tile_new_badge_302')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('post_tile_new_badge_303')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'Mark all as viewed button appears by default in Followed Tags AppActionPill left of Refresh and clears all NEW pills + records views',
      (tester) async {
        final env = await createSeededEnv(
          markViewedOnOpen: true,
          markViewedFromGrid: false,
          seedPosts: [_makeSyncedPost(400), _makeSyncedPost(401)],
          newPosts: [_makeSyncedPost(403), _makeSyncedPost(402)],
        );
        addTearDown(() {
          env.followedRepo.dispose();
          env.followedDb.close();
          env.historyRepo.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: SearchScreen(
              accountRepository: env.accounts,
              settingsRepository: env.settings,
              apiClient: env.api,
              followedTagsRepository: env.followedRepo,
              viewHistoryRepository: env.historyRepo,
              autocompleteDebounce: Duration.zero,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Not shown in Search section.
        expect(
          find.byKey(const ValueKey('followed_tags_mark_all_viewed_button')),
          findsNothing,
        );

        await openFollowedTagsSection(tester);

        final markAllBtn = find.byKey(
          const ValueKey('followed_tags_mark_all_viewed_button'),
        );
        final actionPill = find.byKey(
          const ValueKey('search_action_dock_pill'),
        );
        final searchBar = find.byKey(const ValueKey('search_bar_input'));
        final refreshBtn = find.byKey(const ValueKey('refresh_posts_button'));

        expect(markAllBtn, findsOneWidget);
        expect(
          find.descendant(of: actionPill, matching: markAllBtn),
          findsOneWidget,
        );
        expect(
          find.descendant(of: searchBar, matching: markAllBtn),
          findsNothing,
        );
        expect(
          tester.widget<IconButton>(markAllBtn).tooltip,
          'Mark all as viewed',
        );
        expect(
          find.descendant(
            of: markAllBtn,
            matching: find.byIcon(Icons.done_all_rounded),
          ),
          findsOneWidget,
        );

        // Uniform 44x44 slot & placed cleanly left of Refresh inside horizontal pill.
        final markAllRect = tester.getRect(markAllBtn);
        final refreshRect = tester.getRect(refreshBtn);
        expect(markAllRect.width, greaterThanOrEqualTo(44.0));
        expect(markAllRect.height, greaterThanOrEqualTo(44.0));
        expect(markAllRect.right, lessThanOrEqualTo(refreshRect.left + 0.5));

        // NEW pills visible before tapping Mark all as viewed.
        expect(
          find.byKey(const ValueKey('post_tile_new_badge_403')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('post_tile_new_badge_402')),
          findsOneWidget,
        );

        // Tap Mark all as viewed -> clears NEW pills, records all views, shows SnackBar.
        await tester.tap(markAllBtn);
        await tester.pumpAndSettle();

        expect(env.followedRepo.newPostIds, isEmpty);
        expect(
          env.historyRepo.cachedViewedPostIds,
          containsAll([400, 401, 402, 403]),
        );
        expect(
          find.byKey(const ValueKey('post_tile_new_badge_403')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('post_tile_new_badge_402')),
          findsNothing,
        );
        expect(find.text('Marked 4 followed posts as viewed.'), findsOneWidget);

        // Tapping again reports already viewed cleanly.
        await tester.tap(markAllBtn);
        await tester.pumpAndSettle();
        expect(
          find.text('All followed posts are already viewed.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'setting showNewPostPills to false hides NEW pills even when posts are in newPostIds',
      (tester) async {
        final env = await createSeededEnv(
          markViewedOnOpen: true,
          markViewedFromGrid: false,
          seedPosts: [_makeSyncedPost(501)],
          newPosts: [_makeSyncedPost(503), _makeSyncedPost(502)],
        );
        addTearDown(() {
          env.followedRepo.dispose();
          env.followedDb.close();
          env.historyRepo.dispose();
        });

        await env.settings.setShowNewPostPills(false);
        expect(env.settings.settings.showNewPostPills, isFalse);
        expect(env.followedRepo.newPostIds, containsAll([502, 503]));

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: SearchScreen(
              accountRepository: env.accounts,
              settingsRepository: env.settings,
              apiClient: env.api,
              followedTagsRepository: env.followedRepo,
              viewHistoryRepository: env.historyRepo,
              autocompleteDebounce: Duration.zero,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await openFollowedTagsSection(tester);

        // Posts 502 & 503 are in newPostIds, yet NEW pills stay hidden when disabled.
        expect(
          find.byKey(const ValueKey('post_tile_new_badge_503')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('post_tile_new_badge_502')),
          findsNothing,
        );
        expect(env.followedRepo.newPostIds, containsAll([502, 503]));

        // Re-enabling showNewPostPills immediately reveals the NEW pills.
        await env.settings.setShowNewPostPills(true);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('post_tile_new_badge_503')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('post_tile_new_badge_502')),
          findsOneWidget,
        );
      },
    );
  });

  group('PostGridTile NEW pill layout & collision matrix', () {
    testWidgets(
      'NEW pill + media badges (GIF, WEBM, SWF) have zero overlap/overflow, >=11sp text, and WCAG AA contrast across {Light, Dark, AMOLED} x 320dp x 2.0x',
      (tester) async {
        final themes = <(String, ThemeData)>[
          ('light', buildAppTheme(brightness: Brightness.light)),
          ('dark', buildAppTheme(brightness: Brightness.dark)),
          (
            'amoled',
            buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
          ),
        ];

        final posts = <(String, PostSummary)>[
          ('png', _makeSummary(9001, ext: 'png', width: 800, height: 1000)),
          ('gif', _makeSummary(9002, ext: 'gif', width: 800, height: 1000)),
          (
            'webm',
            _makeSummary(
              9003,
              ext: 'webm',
              width: 800,
              height: 1000,
              duration: 15.0,
            ),
          ),
          ('swf', _makeSummary(9004, ext: 'swf', width: 800, height: 1000)),
        ];

        // Cover standard 2-col on 320dp (152x210), narrow 3-col (100x130),
        // compact height (120x68), and ultra-short (120x44).
        const sizes = <(String, Size, TileBadgeDensity)>[
          ('2col_320', Size(152, 210), TileBadgeDensity.standard),
          ('3col_320', Size(100, 130), TileBadgeDensity.compact),
          ('compact_h', Size(120, 68), TileBadgeDensity.compact),
          ('ultra_short', Size(120, 44), TileBadgeDensity.compact),
        ];

        for (final (themeName, theme) in themes) {
          // Verify theme primary/onPrimary WCAG AA contrast (>= 4.5:1).
          final contrast = _contrastRatio(
            theme.colorScheme.primary,
            theme.colorScheme.onPrimary,
          );
          expect(
            contrast,
            greaterThanOrEqualTo(4.5),
            reason: 'NEW pill contrast must meet WCAG AA in $themeName',
          );

          for (final (mediaName, post) in posts) {
            for (final (sizeName, tileSize, density) in sizes) {
              final tag = '$themeName/$mediaName/$sizeName';
              await tester.pumpWidget(
                MaterialApp(
                  key: ValueKey('matrix_$tag'),
                  theme: theme,
                  home: MediaQuery(
                    data: const MediaQueryData(
                      size: Size(320, 568),
                      textScaler: TextScaler.linear(2.0),
                    ),
                    child: Scaffold(
                      body: Center(
                        child: SizedBox(
                          width: tileSize.width,
                          height: tileSize.height,
                          child: PostGridTile(
                            post: post,
                            onTap: () {},
                            showNewBadge: true,
                            badgeDensity: density,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
              await tester.pump();

              expect(
                tester.takeException(),
                isNull,
                reason: 'Overflow or layout exception on $tag',
              );
              expect(find.byType(FittedBox), findsNothing, reason: tag);

              final newFinder = find.byKey(
                ValueKey('post_tile_new_badge_${post.id}'),
              );
              expect(newFinder, findsOneWidget, reason: 'Missing NEW on $tag');

              // Verify >= 11sp floor on every text node.
              for (final el in find.byType(RichText).evaluate()) {
                final p = el.renderObject! as RenderParagraph;
                expect(
                  p.text.style?.fontSize ?? 14.0,
                  greaterThanOrEqualTo(11.0),
                  reason: 'Text below 11sp floor on $tag',
                );
              }

              // Verify NEW pill stays completely within the tile bounds.
              final tileRect = tester.getRect(find.byType(PostGridTile));
              final newRect = tester.getRect(newFinder);
              expect(
                newRect.left,
                greaterThanOrEqualTo(tileRect.left - 0.5),
                reason: 'NEW pill clipped left on $tag',
              );
              expect(
                newRect.right,
                lessThanOrEqualTo(tileRect.right + 0.5),
                reason: 'NEW pill clipped right on $tag',
              );
              expect(
                newRect.top,
                greaterThanOrEqualTo(tileRect.top - 0.5),
                reason: 'NEW pill clipped top on $tag',
              );
              expect(
                newRect.bottom,
                lessThanOrEqualTo(tileRect.bottom + 0.5),
                reason: 'NEW pill clipped bottom on $tag',
              );

              // Verify zero overlap between NEW pill and media badge when both are shown.
              final mediaFinder = find.byKey(
                ValueKey('post_tile_media_badge_${post.id}'),
              );
              if (mediaFinder.evaluate().isNotEmpty) {
                final mediaRect = tester.getRect(mediaFinder);
                expect(
                  _rectsOverlap(newRect, mediaRect),
                  isFalse,
                  reason:
                      'NEW pill ($newRect) overlaps media badge ($mediaRect) on $tag',
                );
                expect(
                  mediaRect.right,
                  lessThanOrEqualTo(tileRect.right + 0.5),
                  reason: 'Media badge clipped right on $tag',
                );
              }
            }
          }
        }
      },
    );
  });

  group('Server Sync feed fetch NEW badge detection & Settings toggle', () {
    testWidgets(
      'opening Followed Tags in Server Sync mode marks newly arrived posts NEW and respects showNewPostPills setting',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final accounts = AccountRepository(prefs);
        final settings = SettingsRepository(prefs);
        final account = await accounts.saveAndActivate(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret',
        );
        await settings.load();
        await settings.setFollowedTagsSyncMode(FollowedTagsSyncMode.server);
        expect(settings.settings.showNewPostPills, isTrue);

        final api = _StubNewPillsApiClient()
          ..serverTags.add(const FollowedTag(name: 'fox'))
          ..onFetchPosts = (tags, page) {
            if (tags.contains('search:subscriptions')) {
              return [_makeSummary(502), _makeSummary(501)];
            }
            return [_makeSummary(502), _makeSummary(501)];
          };
        final db = FollowedTagsDatabase.inMemory();
        final repo = FollowedTagsRepository(
          accountRepository: accounts,
          settingsRepository: settings,
          apiClient: api,
          database: db,
        );
        await repo.initialize();

        // Seed watermark at 501 (simulating a previous sync).
        db.saveSyncMeta(account.id, lastSeenPostId: 501);
        expect(repo.newPostIds, isEmpty);

        // Fetching Followed Tags feed page 1 discovers post 502 (> 501) and marks
        // it NEW without advancing lastSeenPostId.
        final fetched = await repo.fetchFeedPage(page: 1, limit: 20);
        expect(fetched.map((p) => p.id).toList(), [502, 501]);
        expect(repo.isPostNew(502), isTrue);
        expect(repo.isPostNew(501), isFalse);
        expect(db.getSyncMeta(account.id).lastSeenPostId, 501);

        // Render SearchScreen -> NEW badge is shown on 502 when setting is enabled.
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: SearchScreen(
              accountRepository: accounts,
              settingsRepository: settings,
              apiClient: api,
              followedTagsRepository: repo,
              autocompleteDebounce: Duration.zero,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('post_tile_new_badge_502')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('post_tile_new_badge_501')),
          findsNothing,
        );

        // Disabling showNewPostPills in Settings hides the NEW badge immediately.
        await settings.setShowNewPostPills(false);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('post_tile_new_badge_502')),
          findsNothing,
        );

        // Re-enabling showNewPostPills restores the NEW badge immediately.
        await settings.setShowNewPostPills(true);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('post_tile_new_badge_502')),
          findsOneWidget,
        );
      },
    );
  });
}
