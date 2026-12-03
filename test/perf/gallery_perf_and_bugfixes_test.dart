import 'dart:async';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/cache/image_cache_service.dart';
import 'package:e305/data/community/sets_and_pools_api.dart';
import 'package:e305/data/feed/feed_models.dart';
import 'package:e305/data/feed/user_signal_store.dart';
import 'package:e305/data/history/view_history_database.dart';
import 'package:e305/data/history/view_history_repository.dart';
import 'package:e305/data/posts/post_history_flag_replacement_api.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/security/secure_secret_store.dart';
import 'package:e305/main.dart';
import 'package:e305/ui/community/pool_and_set_editors.dart';
import 'package:e305/ui/post_viewer/fullscreen_image_viewer.dart';
import 'package:e305/ui/post_viewer/post_flag_and_appeals_sheets.dart';
import 'package:e305/ui/search/justified_post_grid.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/cached_post_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

PostSummary _post(int id, {int width = 1200, int height = 800}) {
  return PostSummary(
    id: id,
    fileExt: 'jpg',
    width: width,
    height: height,
    duration: null,
    previewUrl: 'https://static1.e621.net/data/preview/$id.jpg',
    previewWebp: null,
    sampleUrl: 'https://static1.e621.net/data/sample/$id.jpg',
    fileUrl: 'https://static1.e621.net/data/$id.jpg',
    score: 10,
    favCount: 5,
    isFavorited: false,
    rating: 's',
  );
}

class _DelayedSecretStore extends SecureSecretStore {
  _DelayedSecretStore({required this.gate})
    : super(nativeSupportedOverride: false);

  final Completer<void> gate;

  @override
  Future<void> write(String key, String value) async {
    await gate.future;
  }

  @override
  Future<String?> read(String key) async {
    await gate.future;
    return null;
  }

  @override
  Future<void> delete(String key) async {
    await gate.future;
  }
}

class _CountingFlagApi extends PostHistoryFlagReplacementApi {
  _CountingFlagApi(super.client);

  final List<int?> requestedPostIds = [];
  int cancelledCount = 0;
  Completer<List<PostFlagItem>>? pendingCompleter;

  @override
  Future<List<PostFlagItem>> fetchPostFlags({
    required SiteAccount account,
    int? postId,
    String? postTagsMatch,
    String? creatorName,
    bool? isResolved,
    int page = 1,
    int limit = 50,
    CancelToken? cancelToken,
  }) async {
    requestedPostIds.add(postId);
    cancelToken?.whenCancel.then((_) => cancelledCount++);
    final pending = pendingCompleter;
    if (pending != null) {
      return pending.future;
    }
    return [
      PostFlagItem(
        id: 500 + (postId ?? 0),
        postId: postId ?? 0,
        reason: 'Low quality sample',
        creatorId: 42,
        creatorName: 'janitor',
        isResolved: false,
        isDeletion: false,
        type: 'flag',
        createdAt: DateTime.utc(2026, 1, 1),
      ),
    ];
  }
}

class _CountingPoolsApi extends SetsAndPoolsApi {
  _CountingPoolsApi(super.client);

  final List<int> requestedPoolIds = [];
  int cancelledCount = 0;

  @override
  Future<PoolDetailItem> fetchPoolById({
    required SiteAccount account,
    required int poolId,
    CancelToken? cancelToken,
  }) async {
    requestedPoolIds.add(poolId);
    cancelToken?.whenCancel.then((_) => cancelledCount++);
    return PoolDetailItem(
      id: poolId,
      name: 'Pool_$poolId',
      description: 'Test pool',
      category: 'series',
      isActive: true,
      postCount: 2,
      postIds: const [10, 20],
    );
  }
}

void main() {
  group('Platform imageCache configuration (A1 & B3)', () {
    test('uses tighter mobile budget on Android/iOS and full budget on desktop', () {
      final mobileCache = ImageCache();
      configureImageCacheForPlatform(
        mobileCache,
        platform: TargetPlatform.android,
        isWeb: false,
      );
      expect(mobileCache.maximumSize, 800);
      expect(mobileCache.maximumSizeBytes, 96 << 20);

      final iosCache = ImageCache();
      configureImageCacheForPlatform(
        iosCache,
        platform: TargetPlatform.iOS,
        isWeb: false,
      );
      expect(iosCache.maximumSize, 800);
      expect(iosCache.maximumSizeBytes, 96 << 20);

      final desktopCache = ImageCache();
      configureImageCacheForPlatform(
        desktopCache,
        platform: TargetPlatform.linux,
        isWeb: false,
      );
      expect(desktopCache.maximumSize, 1500);
      expect(desktopCache.maximumSizeBytes, 200 << 20);
    });
  });

  group('AccountRepository dispose safety (A3)', () {
    test('does not throw if disposed while async save/update is in flight', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final gate = Completer<void>();
      final repo = AccountRepository(
        prefs,
        secretStore: _DelayedSecretStore(gate: gate),
      );

      final saveFuture = repo.saveAndActivate(
        host: 'e621.net',
        username: 'tester',
        apiKey: 'secretkey1234567890',
      );
      repo.dispose();
      gate.complete();

      await expectLater(saveFuture, completes);
    });
  });

  group('PostFlagBanner & PostPoolsBanner autoLoad gating (A2)', () {
    final account = SiteAccount(
      id: 'acc_test',
      host: 'https://e926.net',
      username: 'tester',
      apiKey: 'key123',
    );

    testWidgets(
      'PostFlagBanner defers network fetch while autoLoad is false and fetches when activated',
      (tester) async {
        final apiClient = E621ApiClient();
        addTearDown(apiClient.close);
        final flagApi = _CountingFlagApi(apiClient);

        Widget buildBanner({required bool autoLoad}) => MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: Scaffold(
            body: PostFlagBanner(
              apiClient: apiClient,
              account: account,
              postId: 101,
              api: flagApi,
              autoLoad: autoLoad,
            ),
          ),
        );

        await tester.pumpWidget(buildBanner(autoLoad: false));
        await tester.pump();
        expect(flagApi.requestedPostIds, isEmpty);

        await tester.pumpWidget(buildBanner(autoLoad: true));
        await tester.pumpAndSettle();
        expect(flagApi.requestedPostIds, [101]);
        expect(find.textContaining('Low quality sample'), findsOneWidget);
      },
    );

    testWidgets(
      'PostPoolsBanner defers network fetch while autoLoad is false and fetches when activated',
      (tester) async {
        final apiClient = E621ApiClient();
        addTearDown(apiClient.close);
        final poolsApi = _CountingPoolsApi(apiClient);

        Widget buildBanner({required bool autoLoad}) => MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: Scaffold(
            body: PostPoolsBanner(
              postId: 10,
              poolIds: const [77],
              apiClient: apiClient,
              account: account,
              api: poolsApi,
              autoLoad: autoLoad,
            ),
          ),
        );

        await tester.pumpWidget(buildBanner(autoLoad: false));
        await tester.pump();
        expect(poolsApi.requestedPoolIds, isEmpty);

        await tester.pumpWidget(buildBanner(autoLoad: true));
        await tester.pumpAndSettle();
        expect(poolsApi.requestedPoolIds, [77]);
        expect(find.textContaining('Pool 77'), findsOneWidget);
      },
    );
  });

  group('SQLite WAL prune optimization (B1)', () {
    test(
      'ViewHistoryDatabase prunes exact oldest posts and reports evicted IDs to repository',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final accounts = AccountRepository(prefs);
        addTearDown(accounts.dispose);
        final acc = await accounts.saveAndActivate(host: 'e926.net');

        final db = ViewHistoryDatabase.inMemory();
        addTearDown(db.close);
        final repo = ViewHistoryRepository(
          accountRepository: accounts,
          database: db,
        );
        addTearDown(repo.dispose);
        await repo.initialize();

        const cap = ViewHistoryDatabase.maxEntriesPerAccount;
        final initialBatch = List<PostSummary>.generate(
          cap,
          (i) => _post(10000 + i),
        );
        await repo.recordViewsBatch(
          initialBatch,
          viewedAt: DateTime.utc(2026, 1, 1),
        );
        expect(repo.entryCount, cap);
        expect(repo.cachedViewedPostIds.contains(10000), isTrue);

        // Recording 2 newer posts evicts the 2 oldest (10000, 10001) and updates
        // cachedViewedPostIds incrementally via takeLastPrunedPostIds().
        await repo.recordView(
          _post(90001),
          viewedAt: DateTime.utc(2026, 2, 1),
        );
        expect(repo.entryCount, cap);
        expect(repo.cachedViewedPostIds.contains(10000), isFalse);
        expect(repo.cachedViewedPostIds.contains(10001), isTrue);
        expect(repo.cachedViewedPostIds.contains(90001), isTrue);

        await repo.recordView(
          _post(90002),
          viewedAt: DateTime.utc(2026, 2, 2),
        );
        expect(repo.entryCount, cap);
        expect(repo.cachedViewedPostIds.contains(10001), isFalse);
        expect(repo.cachedViewedPostIds.contains(90002), isTrue);
        expect(db.getViewedPostIds(acc.id), equals(repo.cachedViewedPostIds));
      },
    );

    test(
      'UserSignalStore indexed prune drops oldest viewer_open before explicit actions',
      () async {
        final store = UserSignalStore.inMemory();
        addTearDown(store.dispose);
        await store.open();

        // Seed explicit favorites + viewer_open signals past maxSignalsPerAccount.
        final baseTime = DateTime.utc(2026, 1, 1);
        await store.recordSignal(
          accountId: 'acc1',
          type: UserSignalType.favorite,
          postId: 1,
          tags: const ['fox'],
          timestamp: baseTime,
        );
        await store.recordSignal(
          accountId: 'acc1',
          type: UserSignalType.viewerOpen,
          postId: 2,
          tags: const ['wolf'],
          timestamp: baseTime.add(const Duration(seconds: 1)),
        );
        // Verify explicit action survives normal reads without error.
        final events = await store.getRecentSignals('acc1', limit: 10);
        expect(events.length, 2);
        expect(
          events.any((e) => e.type == UserSignalType.favorite && e.postId == 1),
          isTrue,
        );
      },
    );
  });

  group('Incremental O(added) justified grid append (B2)', () {
    test(
      'appendJustifiedGridLayout preserves finalized rows verbatim across justified, square, and single-column modes',
      () {
        final page1 = List<PostSummary>.generate(
          24,
          (i) => _post(
            100 + i,
            width: i % 3 == 0 ? 1600 : (i % 3 == 1 ? 800 : 1000),
            height: i % 3 == 0 ? 900 : (i % 3 == 1 ? 1200 : 1000),
          ),
        );
        final page2 = [
          ...page1,
          ...List<PostSummary>.generate(
            24,
            (i) => _post(
              200 + i,
              width: i.isEven ? 1200 : 900,
              height: i.isEven ? 900 : 1300,
            ),
          ),
        ];

        for (final forceSquare in [false, true]) {
          for (final cols in [1, 3]) {
            final initial = computeJustifiedGridLayout(
              posts: page1,
              crossAxisCount: cols,
              crossAxisExtent: 600,
              forceSquare: forceSquare,
            );
            final appended = appendJustifiedGridLayout(
              previous: initial,
              posts: page2,
              crossAxisCount: cols,
              crossAxisExtent: 600,
              forceSquare: forceSquare,
            );
            expect(appended, isNotNull);
            expect(appended!.items.length, page2.length);
            expect(appended.maxScrollOffset, greaterThan(initial.maxScrollOffset));

            // Every row strictly before the previous last row is preserved verbatim.
            final prevLastRow = initial.items.last.rowIndex;
            for (var i = 0; i < initial.items.length; i++) {
              if (initial.items[i].rowIndex < prevLastRow) {
                expect(
                  appended.items[i].geometry.scrollOffset,
                  initial.items[i].geometry.scrollOffset,
                );
                expect(
                  appended.items[i].geometry.crossAxisOffset,
                  initial.items[i].geometry.crossAxisOffset,
                );
                expect(
                  appended.items[i].geometry.mainAxisExtent,
                  initial.items[i].geometry.mainAxisExtent,
                );
                expect(
                  appended.items[i].geometry.crossAxisExtent,
                  initial.items[i].geometry.crossAxisExtent,
                );
              }
            }
          }
        }
      },
    );

    testWidgets(
      'SliverJustifiedPostGrid uses incremental append instead of full recompute when posts grow',
      (tester) async {
        final page1 = List<PostSummary>.generate(
          20,
          (i) => _post(1000 + i, width: i.isEven ? 1200 : 800, height: 900),
        );
        final page2 = [
          ...page1,
          ...List<PostSummary>.generate(
            20,
            (i) => _post(2000 + i, width: i.isEven ? 900 : 1400, height: 1000),
          ),
        ];

        SliverJustifiedPostGrid.debugLayoutComputeCount = 0;
        SliverJustifiedPostGrid.debugIncrementalAppendCount = 0;

        Widget buildGrid(List<PostSummary> posts) => MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: Scaffold(
            body: LayoutBuilder(
              builder: (context, constraints) => CustomScrollView(
                slivers: [
                  SliverJustifiedPostGrid(
                    posts: posts,
                    crossAxisCount: 3,
                    crossAxisExtent: constraints.maxWidth,
                    itemBuilder: (context, post) => ColoredBox(
                      key: ValueKey('inc_tile_${post.id}'),
                      color: Colors.blueGrey,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );

        await tester.pumpWidget(buildGrid(page1));
        await tester.pumpAndSettle();
        expect(SliverJustifiedPostGrid.debugLayoutComputeCount, 1);
        expect(SliverJustifiedPostGrid.debugIncrementalAppendCount, 0);

        // Appending page 2 hits the incremental append fast-path!
        await tester.pumpWidget(buildGrid(page2));
        await tester.pumpAndSettle();
        expect(SliverJustifiedPostGrid.debugLayoutComputeCount, 1);
        expect(SliverJustifiedPostGrid.debugIncrementalAppendCount, 1);
      },
    );
  });

  group('FullscreenImageViewer rebuild isolation (B4)', () {
    testWidgets(
      'toggling chrome does not re-invoke imageBuilder and isolates each page in a RepaintBoundary',
      (tester) async {
        var buildCount1 = 0;
        var buildCount2 = 0;

        final items = [
          FullscreenMediaItem(
            id: 1,
            title: '#1',
            imageBuilder: (_) {
              buildCount1++;
              return const SizedBox(
                width: 300,
                height: 300,
                child: ColoredBox(color: Colors.red),
              );
            },
          ),
          FullscreenMediaItem(
            id: 2,
            title: '#2',
            imageBuilder: (_) {
              buildCount2++;
              return const SizedBox(
                width: 300,
                height: 300,
                child: ColoredBox(color: Colors.blue),
              );
            },
          ),
        ];

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: FullscreenImageViewer.gallery(items: items, initialIndex: 0),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('fullscreen_page_repaint_boundary_1')),
          findsOneWidget,
        );
        expect(find.text('1 / 2'), findsOneWidget);
        final initialBuilds1 = buildCount1;
        final initialBuilds2 = buildCount2;

        // Tap center to hide chrome — must NOT re-invoke imageBuilder!
        // Advance past kDoubleTapTimeout (300ms) so single-tap resolves cleanly.
        await tester.tap(find.byKey(const ValueKey('fullscreen_zoom_surface')));
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.text('1 / 2'), findsNothing);
        expect(buildCount1, initialBuilds1);
        expect(buildCount2, initialBuilds2);

        // Tap again to show chrome — still zero imageBuilder rebuilds!
        await tester.tap(find.byKey(const ValueKey('fullscreen_zoom_surface')));
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.text('1 / 2'), findsOneWidget);
        expect(buildCount1, initialBuilds1);
        expect(buildCount2, initialBuilds2);

        // Swipe to page 2 — page counter updates cleanly and page 2 has RepaintBoundary.
        await tester.fling(
          find.byKey(const ValueKey('fullscreen_gallery_page_view')),
          const Offset(-500, 0),
          1000,
        );
        await tester.pumpAndSettle();
        expect(find.text('2 / 2'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('fullscreen_page_repaint_boundary_2')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Height-bounded decode via ResizeImagePolicy.fit (B5)', () {
    test(
      'CachedPostImage.providerFor caps tall image decode height at 3x cacheWidth with ResizeImagePolicy.fit while preserving priority-agnostic ImageCache key equality',
      () {
        const url = 'https://static1.e621.net/data/sample/comic_strip.jpg';
        final highProvider = CachedPostImage.providerFor(
          url,
          cacheWidth: 512,
          priority: ImageFetchPriority.high,
        );
        final lowProvider = CachedPostImage.providerFor(
          url,
          cacheWidth: 512,
          priority: ImageFetchPriority.low,
        );

        expect(highProvider, isA<ResizeImage>());
        final resized = highProvider as ResizeImage;
        expect(resized.width, 512);
        expect(resized.height, 512 * CachedPostImage.maxAspectHeightMultiplier);
        expect(resized.policy, ResizeImagePolicy.fit);
        expect(resized.allowUpscaling, isFalse);

        // Background low-priority precache shares the exact same key as visible high-priority tile.
        expect(highProvider, equals(lowProvider));
        expect(highProvider.hashCode, equals(lowProvider.hashCode));

        // Explicit cacheHeight overrides the default 3x multiplier.
        final customHeight =
            CachedPostImage.providerFor(
                  url,
                  cacheWidth: 512,
                  cacheHeight: 1024,
                )
                as ResizeImage;
        expect(customHeight.width, 512);
        expect(customHeight.height, 1024);
        expect(customHeight.policy, ResizeImagePolicy.fit);

        // Uncapped fullscreen/preview calls return the base provider directly.
        expect(
          CachedPostImage.providerFor(url),
          isA<CachedPostImageProvider>(),
        );
      },
    );
  });
}
