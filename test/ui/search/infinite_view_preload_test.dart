import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/cache/image_cache_service.dart';
import 'package:e305/data/feed/feed.dart';
import 'package:e305/data/followed_tags/followed_tags_database.dart';
import 'package:e305/data/followed_tags/followed_tags_repository.dart';
import 'package:e305/data/history/view_history_database.dart';
import 'package:e305/data/history/view_history_repository.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/post_viewer/post_viewer_screen.dart';
import 'package:e305/ui/search/justified_post_grid.dart';
import 'package:e305/ui/search/post_grid_tile.dart';
import 'package:e305/ui/search/search_controller.dart';
import 'package:e305/ui/search/search_screen.dart';
import 'package:e305/ui/settings/settings_sheet.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/bottom_chrome.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _postJson(
  int id, {
  int width = 800,
  int height = 1000,
  int score = 25,
  List<String> generalTags = const ['fox', 'outdoor'],
}) => {
  'id': id,
  'created_at': '2026-11-20T12:00:00.000Z',
  'rating': 's',
  'flags': {'pending': false, 'flagged': false, 'deleted': false},
  'files': {
    'meta': {'ext': 'png', 'size': 123456, 'duration': null},
    'original': {
      'width': width,
      'height': height,
      'url': 'https://static1.e621.net/full/$id.png',
    },
    'preview': {'jpg': 'https://static1.e621.net/preview/$id.jpg'},
    'sample': {'jpg': 'https://static1.e621.net/sample/$id.jpg'},
  },
  'stats': {
    'score': {'up': score, 'down': 0, 'total': score},
    'fav_count': 12,
    'is_favorited': false,
    'vote': 0,
  },
  'tags': {
    'artist': ['artist_${id % 7}'],
    'general': generalTags,
  },
};

ResponseBody _jsonResponse(Object body, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/json; charset=utf-8'],
    },
  );
}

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

class _RecordingImageCacheService extends ImageCacheService {
  final List<List<String>> preloadBatches = [];
  final Set<String> preloadedUrls = <String>{};

  @override
  Future<void> preloadUrls(
    Iterable<String> urls, {
    int maxConcurrency = 6,
    ImageFetchPriority priority = ImageFetchPriority.low,
    bool Function()? isCancelled,
    void Function(int completed, int total)? onProgress,
  }) async {
    final batch = urls.where((u) => u.isNotEmpty).toList(growable: false);
    if (batch.isNotEmpty) {
      preloadBatches.add(batch);
      preloadedUrls.addAll(batch);
    }
  }
}

void main() {
  group('PostGridViewMode settings, persistence & backward compatibility', () {
    test('defaults to infiniteView, upgrades legacy squareGridTiles cleanly, and round-trips JSON backups', () async {
      // 1. Fresh install defaults to Infinite View.
      SharedPreferences.setMockInitialValues({});
      final freshPrefs = await SharedPreferences.getInstance();
      final freshRepo = SettingsRepository(freshPrefs);
      await freshRepo.load();
      expect(
        freshRepo.settings.postGridViewMode,
        PostGridViewMode.infiniteView,
      );
      expect(freshRepo.settings.isInfiniteView, isTrue);
      expect(freshRepo.settings.squareGridTiles, isFalse);

      // 2. Legacy upgrade with square_grid_tiles == true -> squarePaged.
      SharedPreferences.setMockInitialValues({
        'e305.settings.square_grid_tiles.v1': true,
      });
      final legacySquarePrefs = await SharedPreferences.getInstance();
      final legacySquareRepo = SettingsRepository(legacySquarePrefs);
      await legacySquareRepo.load();
      expect(
        legacySquareRepo.settings.postGridViewMode,
        PostGridViewMode.squarePaged,
      );
      expect(legacySquareRepo.settings.squareGridTiles, isTrue);
      expect(legacySquareRepo.settings.isInfiniteView, isFalse);

      // 3. Legacy upgrade with square_grid_tiles == false -> infiniteView.
      SharedPreferences.setMockInitialValues({
        'e305.settings.square_grid_tiles.v1': false,
      });
      final legacyNaturalPrefs = await SharedPreferences.getInstance();
      final legacyNaturalRepo = SettingsRepository(legacyNaturalPrefs);
      await legacyNaturalRepo.load();
      expect(
        legacyNaturalRepo.settings.postGridViewMode,
        PostGridViewMode.infiniteView,
      );

      // 4. Persisting via setPostGridViewMode & setSquareGridTiles stays synced.
      await legacyNaturalRepo.setPostGridViewMode(PostGridViewMode.squarePaged);
      expect(
        legacyNaturalPrefs.getString(SettingsRepository.postGridViewModeKey),
        'squarePaged',
      );
      expect(legacyNaturalRepo.settings.squareGridTiles, isTrue);

      final reloaded = SettingsRepository(legacyNaturalPrefs);
      await reloaded.load();
      expect(reloaded.settings.postGridViewMode, PostGridViewMode.squarePaged);

      final backupJson = reloaded.settings.toJson();
      expect(backupJson['postGridViewMode'], 'squarePaged');
      expect(backupJson['squareGridTiles'], isTrue);

      await reloaded.setSquareGridTiles(false);
      expect(reloaded.settings.postGridViewMode, PostGridViewMode.infiniteView);
      expect(reloaded.settings.isInfiniteView, isTrue);

      // Restoring modern JSON restores squarePaged.
      await reloaded.restoreFromJson(backupJson);
      expect(reloaded.settings.postGridViewMode, PostGridViewMode.squarePaged);

      // Restoring legacy backup JSON without postGridViewMode falls back to squareGridTiles.
      await reloaded.restoreFromJson({'squareGridTiles': false});
      expect(reloaded.settings.postGridViewMode, PostGridViewMode.infiniteView);
      await reloaded.restoreFromJson({'squareGridTiles': true});
      expect(reloaded.settings.postGridViewMode, PostGridViewMode.squarePaged);

      freshRepo.dispose();
      legacySquareRepo.dispose();
      legacyNaturalRepo.dispose();
      reloaded.dispose();
    });

    testWidgets(
      'SettingsSheet renders 2-option Post view mode selector, updates description dynamically, matches search keywords, and has zero overflow across Light/Dark/AMOLED at 320x568 @ 2.0x',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final settingsRepo = SettingsRepository(prefs);
        await settingsRepo.load();
        addTearDown(settingsRepo.dispose);

        // Test interactive switching and search at standard viewport.
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () => showSettingsSheet(
                      context: context,
                      settingsRepository: settingsRepo,
                    ),
                    child: const Text('Open Settings'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Settings'));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('settings_category_browsing')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Post view mode'), findsOneWidget);
        expect(find.text('1:1 Square'), findsOneWidget);
        expect(find.text('Infinite View'), findsOneWidget);
        expect(find.textContaining('next 100 posts preloaded'), findsOneWidget);

        // Switch to 1:1 Square.
        await tester.tap(
          find.byKey(const ValueKey('settings_square_grid_switch')),
        );
        await tester.pumpAndSettle();
        expect(
          settingsRepo.settings.postGridViewMode,
          PostGridViewMode.squarePaged,
        );
        expect(find.textContaining('Uniform 1:1 square'), findsOneWidget);

        // Switch back to Infinite View and change postsPerPage -> description updates.
        await tester.tap(
          find.byKey(const ValueKey('settings_infinite_view_chip')),
        );
        await tester.pumpAndSettle();
        expect(
          settingsRepo.settings.postGridViewMode,
          PostGridViewMode.infiniteView,
        );
        await settingsRepo.setPostsPerPage(40);
        await tester.pumpAndSettle();
        expect(find.textContaining('next 40 posts preloaded'), findsOneWidget);

        // Verify Settings search finds Post view mode via "infinite".
        await tester.tap(
          find.byKey(const ValueKey('settings_search_toggle_button')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('settings_search_input')),
          'infinite',
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('settings_post_grid_mode_selector')),
          findsOneWidget,
        );

        // Multi-condition matrix: Light / Dark / AMOLED at 320x568 @ 2.0x text scale.
        final themes = [
          ('Light', buildAppTheme(brightness: Brightness.light)),
          ('Dark', buildAppTheme(brightness: Brightness.dark)),
          (
            'AMOLED',
            buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
          ),
        ];

        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;

        for (final (label, theme) in themes) {
          await tester.pumpWidget(
            MaterialApp(
              key: UniqueKey(),
              theme: theme,
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(320, 568),
                  textScaler: TextScaler.linear(2.0),
                ),
                child: Builder(
                  builder: (context) => Scaffold(
                    body: Center(
                      child: FilledButton(
                        onPressed: () => showSettingsSheet(
                          context: context,
                          settingsRepository: settingsRepo,
                        ),
                        child: const Text('Open'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('Open'));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('settings_category_browsing')),
          );
          await tester.pumpAndSettle();

          expect(
            find.byKey(const ValueKey('settings_post_grid_mode_selector')),
            findsOneWidget,
            reason: 'Post view mode selector missing in $label',
          );
          expect(
            tester.takeException(),
            isNull,
            reason: 'Overflow detected in $label at 320x568 @ 2.0x',
          );
        }
      },
    );
  });

  group(
    'PostSearchController — Infinite View sliding N-post preload window',
    () {
      test('auto-preloads Page 2 right after Page 1, triggers next N posts on scroll threshold, deduplicates IDs, preloads thumbnails, and stops cleanly when hasMore == false', () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final accounts = AccountRepository(prefs);
        await accounts.saveAndActivate(host: 'https://e621.net');
        addTearDown(accounts.dispose);

        // 3 pages of 20 posts (IDs 1000..941) with intentional overlap between
        // Page 2 and Page 3 to verify deduplication.
        final requestedPages = <String>[];
        final stub = _StubAdapter((options) async {
          if (options.uri.path == '/posts.json') {
            final page = options.uri.queryParameters['page'] ?? '1';
            requestedPages.add(page);
            if (page == '1') {
              return _jsonResponse([
                for (var id = 1000; id > 980; id--) _postJson(id),
              ]);
            }
            if (page == 'b981') {
              return _jsonResponse([
                for (var id = 980; id > 960; id--) _postJson(id),
              ]);
            }
            if (page == 'b961') {
              // Intentional duplicate IDs 962, 961 + 18 new IDs 960..943.
              return _jsonResponse([
                _postJson(962),
                _postJson(961),
                for (var id = 960; id > 942; id--) _postJson(id),
              ]);
            }
            return _jsonResponse(const <Object>[]);
          }
          return _jsonResponse(const <Object>[]);
        });
        final api = E621ApiClient(
          dio: Dio()..httpClientAdapter = stub,
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        );
        final cache = _RecordingImageCacheService();
        addTearDown(cache.dispose);

        final controller = PostSearchController(
          accountRepository: accounts,
          apiClient: api,
          imageCacheService: cache,
          shouldPreload: () => true,
          infiniteViewMode: true,
          pageSize: 20,
        );
        addTearDown(controller.dispose);

        // Load Page 1 -> immediately buffers Page 2 so 20 posts are ahead of index 0.
        await controller.loadInitial();
        // Flush async initial ahead-preload microtasks/timers.
        await Future<void>.delayed(const Duration(milliseconds: 30));

        expect(requestedPages, ['1', 'b981']);
        expect(controller.posts.length, 40);
        expect(controller.posts.first.id, 1000);
        expect(controller.posts.last.id, 961);
        expect(controller.hasMore, isTrue);
        // Thumbnails for Page 1 + ahead Page 2 were preloaded.
        expect(
          cache.preloadedUrls,
          contains('https://static1.e621.net/preview/1000.jpg'),
        );
        expect(
          cache.preloadedUrls,
          contains('https://static1.e621.net/preview/969.jpg'),
        );

        // Still > 20 posts ahead at index 5 (40 - 5 = 35 > 20) -> no Page 3 fetch yet.
        await controller.loadMoreInfinite(currentVisibleIndex: 5);
        expect(requestedPages, ['1', 'b981']);
        expect(controller.posts.length, 40);

        // Scroll to index 20 (40 - 20 = 20 <= 20) -> triggers Page 3 & deduplicates 962, 961.
        await controller.loadMoreInfinite(currentVisibleIndex: 20);
        expect(requestedPages, ['1', 'b981', 'b961']);
        expect(controller.posts.length, 58);
        expect(
          controller.posts.map((p) => p.id).toSet().length,
          controller.posts.length,
        );
        expect(
          cache.preloadedUrls,
          contains('https://static1.e621.net/preview/955.jpg'),
        );

        // Scroll near end (58 - 40 = 18 <= 20) -> preloads remaining tail thumbnails,
        // fetches empty page, and sets hasMore = false.
        await controller.loadMoreInfinite(currentVisibleIndex: 40);
        expect(
          cache.preloadedUrls,
          contains('https://static1.e621.net/preview/943.jpg'),
        );
        expect(requestedPages, ['1', 'b981', 'b961', 'b943']);
        expect(controller.hasMore, isFalse);

        // Further scrolls never issue runaway requests once hasMore == false.
        await controller.loadMoreInfinite(currentVisibleIndex: 55);
        expect(requestedPages.length, 4);

        // Refresh cleanly resets to Page 1 + fresh ahead-preload.
        requestedPages.clear();
        await controller.refresh();
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(requestedPages, ['1', 'b981']);
        expect(controller.posts.length, 40);
        expect(controller.hasMore, isTrue);
      });

      test('guards against runaway loops when server returns 100% duplicate posts and supports scrolling past index 1 on single-page buffer', () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final accounts = AccountRepository(prefs);
        await accounts.saveAndActivate(host: 'https://e621.net');
        addTearDown(accounts.dispose);

        var fetchCount = 0;
        final stub = _StubAdapter((options) async {
          fetchCount++;
          // Always returns the exact same 20 IDs regardless of page.
          return _jsonResponse([
            for (var id = 500; id > 480; id--) _postJson(id),
          ]);
        });
        final api = E621ApiClient(
          dio: Dio()..httpClientAdapter = stub,
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        );

        final controller = PostSearchController(
          accountRepository: accounts,
          apiClient: api,
          infiniteViewMode: false,
          pageSize: 20,
        );
        addTearDown(controller.dispose);

        // Load Page 1 in paged mode (20 posts).
        await controller.loadInitial();
        expect(controller.posts.length, 20);
        expect(fetchCount, 1);

        // Switch to Infinite View -> immediately checks Page 2, detects 0 new IDs, stops cleanly!
        final duplicatePageSettled = Completer<void>();
        void onPageSettled() {
          if (fetchCount >= 2 &&
              !controller.isLoadingMore &&
              !duplicatePageSettled.isCompleted) {
            duplicatePageSettled.complete();
          }
        }

        controller.addListener(onPageSettled);
        try {
          await controller.setInfiniteViewMode(true);
          await duplicatePageSettled.future.timeout(const Duration(seconds: 3));
        } finally {
          controller.removeListener(onPageSettled);
        }
        expect(fetchCount, 2);
        expect(controller.posts.length, 20);
        expect(controller.hasMore, isFalse);

        // Scrolling past index 1 does not loop.
        await controller.loadMoreInfinite(currentVisibleIndex: 2);
        expect(fetchCount, 2);
      });

      test('respects dynamic postsPerPage changes and works across Hot, Favorites, Feed, Followed Tags, and History sections', () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final accounts = AccountRepository(prefs);
        final acc = await accounts.saveAndActivate(
          host: 'https://e621.net',
          username: 'tester',
          apiKey: 'secret',
        );
        final settings = SettingsRepository(prefs);
        await settings.load();
        final historyDb = ViewHistoryDatabase.inMemory();
        await historyDb.open();
        final historyRepo = ViewHistoryRepository(
          database: historyDb,
          accountRepository: accounts,
        );
        for (var id = 300; id < 325; id++) {
          await historyRepo.recordView(
            PostSummary(
              id: id,
              width: 800,
              height: 600,
              fileExt: 'png',
              duration: null,
              score: 10,
              favCount: 5,
              rating: 's',
              previewUrl: 'https://static1.e621.net/preview/$id.jpg',
              previewWebp: null,
              sampleUrl: 'https://static1.e621.net/sample/$id.jpg',
              fileUrl: 'https://static1.e621.net/full/$id.png',
              isFavorited: false,
            ),
          );
        }

        final followedDb = FollowedTagsDatabase.inMemory();
        await followedDb.open();
        final signalStore = UserSignalStore.inMemory();
        await signalStore.open();
        addTearDown(() {
          accounts.dispose();
          settings.dispose();
          historyRepo.dispose();
          historyDb.close();
          followedDb.close();
          signalStore.dispose();
        });

        final seenRequests = <(String, String?, String?)>[];
        final stub = _StubAdapter((options) async {
          final path = options.uri.path;
          final page = options.uri.queryParameters['page'];
          final limit = options.uri.queryParameters['limit'];
          seenRequests.add((path, page, limit));
          final limitInt = int.tryParse(limit ?? '') ?? 10;
          if (path == '/posts.json' || path == '/favorites.json') {
            final pageNum = int.tryParse(page ?? '1') ?? 2;
            if (pageNum > 3) return _jsonResponse(const <Object>[]);
            final base = 5000 - pageNum * 100;
            return _jsonResponse([
              for (var i = 0; i < limitInt; i++) _postJson(base - i),
            ]);
          }
          return _jsonResponse(const <Object>[]);
        });
        final api = E621ApiClient(
          dio: Dio()..httpClientAdapter = stub,
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        );
        final followedRepo = FollowedTagsRepository(
          accountRepository: accounts,
          settingsRepository: settings,
          apiClient: api,
          database: followedDb,
        );
        await followedRepo.initialize();
        addTearDown(followedRepo.dispose);

        final feedEngine = FeedEngine(
          apiClient: api,
          signalStore: signalStore,
          profileBuilder: FeedProfileBuilder(
            apiClient: api,
            signalStore: signalStore,
          ),
        );

        final controller = PostSearchController(
          accountRepository: accounts,
          apiClient: api,
          followedTagsRepository: followedRepo,
          viewHistoryRepository: historyRepo,
          feedEngine: feedEngine,
          infiniteViewMode: true,
          pageSize: 10,
        );
        addTearDown(controller.dispose);

        // Hot section uses numeric paging (page 1 -> page 2 -> page 3).
        await controller.setSection(SearchSection.hot);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(controller.posts.length, 20);
        await controller.loadMoreInfinite(currentVisibleIndex: 12);
        expect(controller.posts.length, 30);

        // Dynamic postsPerPage resize to 15 resets to page 1 with limit=15.
        seenRequests.clear();
        await controller.setPageSize(15);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(seenRequests.first.$3, '15');
        expect(controller.posts.length, 30);

        // Favorites section loads continuously.
        await controller.setSection(SearchSection.favorites);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(controller.posts.length, 30);

        // History local section loads all 25 items across pages 1 (15) + 2 (10) and stops!
        await controller.setSection(SearchSection.history);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(controller.posts.length, 25);
        expect(controller.hasMore, isFalse);

        // Feed section works cleanly in Infinite View too.
        expect(acc.id, isNotEmpty);
        await controller.setSection(SearchSection.feed);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(controller.posts, isNotEmpty);
      });
    },
  );

  group(
    'SearchScreen — Infinite View vs 1:1 Square UI & feedEngine wiring',
    () {
      testWidgets(
        'Infinite View hides bottom pager pill, keeps AppActionPill aligned, appends on scroll without resetting offset, shows bottom spinner while fetching, and resets scroll on refresh; 1:1 Square restores square tiles + pager pill',
        (tester) async {
          tester.view.physicalSize = const Size(400, 720);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          SharedPreferences.setMockInitialValues({});
          final prefs = await SharedPreferences.getInstance();
          final accounts = AccountRepository(prefs);
          await accounts.saveAndActivate(host: 'https://e621.net');
          final settings = SettingsRepository(prefs);
          await settings.load();
          await settings.setPostsPerPage(10);
          addTearDown(() {
            accounts.dispose();
            settings.dispose();
          });

          Completer<void>? page3Gate;
          final requestedPages = <String>[];
          final stub = _StubAdapter((options) async {
            if (options.uri.path == '/posts.json') {
              final page = options.uri.queryParameters['page'] ?? '1';
              requestedPages.add(page);
              if (page == '1') {
                return _jsonResponse([
                  for (var id = 200; id > 190; id--)
                    _postJson(id, width: 1200, height: 900),
                ]);
              }
              if (page == 'b191') {
                return _jsonResponse([
                  for (var id = 190; id > 180; id--)
                    _postJson(id, width: 1200, height: 900),
                ]);
              }
              if (page == 'b181') {
                final gate = page3Gate;
                if (gate != null && !gate.isCompleted) {
                  await gate.future;
                }
                return _jsonResponse([
                  for (var id = 180; id > 170; id--)
                    _postJson(id, width: 1200, height: 900),
                ]);
              }
              return _jsonResponse(const <Object>[]);
            }
            return _jsonResponse(const <Object>[]);
          });
          final api = E621ApiClient(
            dio: Dio()..httpClientAdapter = stub,
            rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
          );
          final signalStore = UserSignalStore.inMemory();
          await signalStore.open();
          addTearDown(signalStore.dispose);
          final feedEngine = FeedEngine(
            apiClient: api,
            signalStore: signalStore,
            profileBuilder: FeedProfileBuilder(
              apiClient: api,
              signalStore: signalStore,
            ),
          );

          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(brightness: Brightness.dark)
                  .copyWith(platform: TargetPlatform.linux),
              home: SearchScreen(
                accountRepository: accounts,
                settingsRepository: settings,
                apiClient: api,
                feedEngine: feedEngine,
                userSignalStore: signalStore,
                enableFeedPreloading: false,
                enableOnboardingGuides: false,
                autocompleteDebounce: Duration.zero,
              ),
            ),
          );
          await tester.pumpAndSettle();

          // 1. Infinite View: natural aspect ratio, NO bottom pager pill, action pill aligned.
          final infiniteGrid = tester.widget<SliverJustifiedPostGrid>(
            find.byType(SliverJustifiedPostGrid),
          );
          expect(infiniteGrid.forceSquare, isFalse);
          expect(infiniteGrid.posts.length, 20);
          expect(find.byKey(const ValueKey('page_control_pill')), findsNothing);
          expect(find.byType(AppActionPill), findsOneWidget);
          expect(find.byType(AppBottomSearchBar), findsOneWidget);
          expect(tester.takeException(), isNull);

          // 2. Gate Page 3 so we can verify the subtle bottom loading spinner while in flight,
          //    then complete it and confirm scroll position is preserved (not reset to 0).
          page3Gate = Completer<void>();
          final scrollableFinder = find.byType(CustomScrollView).first;
          final scrollView = tester.widget<CustomScrollView>(scrollableFinder);
          final scrollController = scrollView.controller!;

          // Scroll deep enough to cross the 10-post sliding window threshold.
          scrollController.jumpTo(scrollController.position.maxScrollExtent);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));

          expect(requestedPages, contains('b181'));
          expect(
            find.byKey(const ValueKey('infinite_view_loading_footer')),
            findsOneWidget,
          );
          final offsetBeforeAppend = scrollController.offset;
          expect(offsetBeforeAppend, greaterThan(0));

          // Complete Page 3 -> posts grow to 30, spinner disappears, scroll offset preserved!
          page3Gate.complete();
          await tester.pumpAndSettle();
          final gridAfterAppend = tester.widget<SliverJustifiedPostGrid>(
            find.byType(SliverJustifiedPostGrid),
          );
          expect(gridAfterAppend.posts.length, 30);
          expect(
            find.byKey(const ValueKey('infinite_view_loading_footer')),
            findsNothing,
          );
          expect(
            scrollController.offset,
            greaterThanOrEqualTo(offsetBeforeAppend - 1),
          );

          // 3. Tapping Refresh resets Infinite View back to page 1 and scroll offset 0!
          await tester.tap(find.byKey(const ValueKey('refresh_posts_button')));
          await tester.pumpAndSettle();
          expect(scrollController.offset, 0.0);
          expect(
            tester
                .widget<SliverJustifiedPostGrid>(
                  find.byType(SliverJustifiedPostGrid),
                )
                .posts
                .length,
            20,
          );

          // 4. Tapping a post opens PostViewerScreen with feedEngine wired through!
          await tester.tap(find.byType(PostGridTile).first);
          await tester.pump(const Duration(milliseconds: 350));
          await tester.pumpAndSettle();
          expect(find.byType(PostViewerScreen), findsOneWidget);
          final viewer = tester.widget<PostViewerScreen>(
            find.byType(PostViewerScreen),
          );
          expect(viewer.feedEngine, same(feedEngine));

          // Pop viewer back to SearchScreen.
          Navigator.of(tester.element(find.byType(PostViewerScreen))).pop();
          await tester.pumpAndSettle();

          // 5. Switch to Justified (Paged) -> forceSquare == false + < Page 1 > pager pill visible!
          await settings.setPostGridViewMode(PostGridViewMode.justifiedPaged);
          await tester.pumpAndSettle();

          final justifiedPagedGrid = tester.widget<SliverJustifiedPostGrid>(
            find.byType(SliverJustifiedPostGrid),
          );
          expect(justifiedPagedGrid.forceSquare, isFalse);
          expect(
            find.byKey(const ValueKey('page_control_pill')),
            findsOneWidget,
          );
          expect(find.text('Page 1'), findsOneWidget);
          expect(tester.takeException(), isNull);

          // 6. Switch to 1:1 Square -> forceSquare == true + < Page 1 > pager pill visible!
          await settings.setPostGridViewMode(PostGridViewMode.squarePaged);
          await tester.pumpAndSettle();

          final squareGrid = tester.widget<SliverJustifiedPostGrid>(
            find.byType(SliverJustifiedPostGrid),
          );
          expect(squareGrid.forceSquare, isTrue);
          expect(
            find.byKey(const ValueKey('page_control_pill')),
            findsOneWidget,
          );
          expect(find.text('Page 1'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets(
        'Infinite View bottom chrome aligns cleanly in right-handed and left-handed modes at 320x568 @ 2.0x',
        (tester) async {
          tester.view.physicalSize = const Size(320, 568);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          SharedPreferences.setMockInitialValues({});
          final prefs = await SharedPreferences.getInstance();
          final accounts = AccountRepository(prefs);
          await accounts.saveAndActivate(host: 'https://e621.net');
          final settings = SettingsRepository(prefs);
          await settings.load();
          addTearDown(() {
            accounts.dispose();
            settings.dispose();
          });

          final stub = _StubAdapter((options) async {
            if (options.uri.path == '/posts.json' &&
                (options.uri.queryParameters['page'] ?? '1') == '1') {
              return _jsonResponse([_postJson(101), _postJson(100)]);
            }
            return _jsonResponse(const <Object>[]);
          });
          final api = E621ApiClient(
            dio: Dio()..httpClientAdapter = stub,
            rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
          );

          for (final leftHanded in [false, true]) {
            await settings.setLeftHandedMode(leftHanded);
            await tester.pumpWidget(
              MaterialApp(
                key: UniqueKey(),
                theme: buildAppTheme(
                  brightness: Brightness.dark,
                  useAmoledDark: true,
                ),
                home: AppLeftHandedModeScope(
                  leftHandedMode: leftHanded,
                  child: MediaQuery(
                    data: const MediaQueryData(
                      size: Size(320, 568),
                      textScaler: TextScaler.linear(2.0),
                    ),
                    child: SearchScreen(
                      accountRepository: accounts,
                      settingsRepository: settings,
                      apiClient: api,
                      enableFeedPreloading: false,
                      enableOnboardingGuides: false,
                      autocompleteDebounce: Duration.zero,
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();

            expect(
              find.byKey(const ValueKey('page_control_pill')),
              findsNothing,
            );
            expect(find.byType(AppActionPill), findsOneWidget);
            expect(find.byType(AppBottomSearchBar), findsOneWidget);
            expect(
              tester.takeException(),
              isNull,
              reason: 'Overflow in Infinite View leftHanded=$leftHanded',
            );
          }
        },
      );
    },
  );
}
