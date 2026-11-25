import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/feed/feed_engine.dart';
import 'package:e305/data/feed/feed_models.dart';
import 'package:e305/data/feed/user_signal_store.dart';
import 'package:e305/data/history/view_history_repository.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/posts/post_view_cache.dart';
import 'package:e305/data/posts/search_filters.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/data/social/post_comments_api.dart';
import 'package:e305/ui/post_viewer/post_comments_section.dart';
import 'package:e305/ui/post_viewer/post_details_panel.dart';
import 'package:e305/ui/post_viewer/post_media_view.dart';
import 'package:e305/ui/post_viewer/post_suggestions_strip.dart';
import 'package:e305/ui/post_viewer/post_viewer_screen.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TrackingViewerApi extends E621ApiClient {
  _TrackingViewerApi(this.details)
    : super(
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        retryDelay: Duration.zero,
      );

  final Map<int, PostDetail> details;
  final List<int> detailFetchedIds = [];
  final List<int> commentsFetchedPostIds = [];

  @override
  Future<PostDetail> fetchPostDetail({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async {
    detailFetchedIds.add(postId);
    return details[postId]!;
  }

  @override
  Future<List<PostSummary>> fetchPostsByIds({
    required SiteAccount account,
    required List<int> ids,
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<List<PostSummary>> fetchPostsByIdsExtended({
    required SiteAccount account,
    required List<int> ids,
    CancelToken? cancelToken,
    ApiRequestPriority priority = ApiRequestPriority.normal,
  }) async {
    return [
      for (final id in ids)
        if (details.containsKey(id))
          _summary(id, preloadedDetail: details[id]),
    ];
  }

  @override
  Future<String?> fetchUsername({
    required SiteAccount account,
    required int userId,
    CancelToken? cancelToken,
  }) async => 'uploader_$userId';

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
    if (path == '/comments.json') {
      final rawIds = '${queryParameters?['search[post_id]'] ?? ''}';
      for (final token in rawIds.split(',')) {
        final parsed = int.tryParse(token.trim());
        if (parsed != null) commentsFetchedPostIds.add(parsed);
      }
    } else if (path.startsWith('/posts/') && path.endsWith('/comments.json')) {
      final raw = path
          .replaceFirst('/posts/', '')
          .replaceFirst('/comments.json', '');
      final parsed = int.tryParse(raw);
      if (parsed != null) commentsFetchedPostIds.add(parsed);
    }
    return const <dynamic>[];
  }
}

class _TrackingHistoryRepo extends ViewHistoryRepository {
  _TrackingHistoryRepo(AccountRepository accountRepository)
    : super(accountRepository: accountRepository);

  final List<int> recordedPostIds = [];

  @override
  Future<void> recordView(
    PostSummary post, {
    PostDetail? detail,
    DateTime? viewedAt,
  }) async {
    recordedPostIds.add(post.id);
  }

  @override
  Future<void> updatePost(PostSummary post, {PostDetail? detail}) async {}
}

class _TrackingSignalStore extends UserSignalStore {
  final List<({UserSignalType type, int? postId})> recordedSignals = [];

  @override
  Future<void> recordSignal({
    required String accountId,
    required UserSignalType type,
    int? postId,
    List<String> tags = const [],
    String? queryText,
    int? dwellMs,
    DateTime? timestamp,
  }) async {
    recordedSignals.add((type: type, postId: postId));
  }
}

class _TrackingFeedEngine implements FeedEngine {
  final List<int> requestedSeedIds = [];

  @override
  Future<void> recordDisplayedPosts(SiteAccount account, Iterable<int> postIds) async {}

  @override
  void invalidateProfileCache([String? accountId]) {}

  @override
  Future<List<PostSummary>> fetchPostSuggestions({
    required SiteAccount account,
    required PostSummary seedPost,
    PostDetail? seedDetail,
    Set<int> excludePostIds = const {},
    int limit = 16,
    CancelToken? cancelToken,
  }) async {
    requestedSeedIds.add(seedPost.id);
    return [
      _summary(
        seedPost.id * 100 + 1,
        previewUrl: 'https://static1.e926.net/data/preview/${seedPost.id}.jpg',
      ),
    ];
  }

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
    return FeedPageResult(
      posts: const [],
      hasMore: false,
      activeTasteTags: const [],
      reasonTagsByPostId: const {},
      isColdStart: false,
    );
  }
}

PostSummary _summary(
  int id, {
  PostDetail? preloadedDetail,
  String? previewUrl,
  String? fileUrl,
}) {
  return PostSummary(
    id: id,
    fileExt: 'png',
    width: 1200,
    height: 900,
    duration: null,
    previewUrl: previewUrl,
    previewWebp: null,
    sampleUrl: null,
    fileUrl: fileUrl,
    score: 40 + id,
    favCount: 10 + id,
    isFavorited: false,
    rating: 's',
    preloadedDetail: preloadedDetail,
  );
}

PostDetail _detail(int id) {
  return PostDetail.fromJson({
    'id': id,
    'rating': 's',
    'description': 'Post #$id description with [b]DText[/b] formatting.',
    'has_notes': false,
    'file': {
      'width': 1200,
      'height': 900,
      'ext': 'png',
      'size': 120000,
      'md5': 'md5_$id',
      'url': null,
    },
    'score': {'up': 40 + id, 'down': 0, 'total': 40 + id},
    'fav_count': 10 + id,
    'is_favorited': false,
    'tags': {
      'artist': ['artist_$id'],
      'species': ['fox'],
      'general': [for (var i = 0; i < 30; i++) 'tag_${id}_$i'],
    },
    'relationships': {'parent_id': null, 'children': <int>[]},
    'pools': <int>[],
    'sources': ['https://example.com/post/$id'],
    'uploader_id': 77,
    'created_at': '2026-01-01T00:00:00Z',
  });
}

Future<({AccountRepository accounts, SettingsRepository settings})>
_createRepos({bool lowDataWifi = false}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final accounts = AccountRepository(prefs);
  await accounts.load();
  await accounts.saveAndActivate(
    host: 'https://e926.net',
    username: 'snuffy',
    apiKey: 'secret',
  );
  final settings = SettingsRepository(prefs);
  await settings.load();
  if (lowDataWifi) {
    await settings.setLowDataWifiGrid(true);
  }
  return (accounts: accounts, settings: settings);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    PostViewCache.instance.clear();
    PostCommentsCache.instance.clear();
  });

  tearDown(() {
    PostViewCache.instance.clear();
    PostCommentsCache.instance.clear();
  });

  group('PostViewerScreen Android swipe performance', () {
    testWidgets(
      'rapidly swiping across 5 posts skips detail, history, signal, comments, and suggestion fetches for skipped intermediate posts',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        // Disable adjacent preloading so we isolate direct per-page fetches
        // cleanly across all 5 posts.
        final repos = await _createRepos(lowDataWifi: true);
        final posts = [for (var i = 1; i <= 5; i++) _summary(i)];
        final details = {for (var i = 1; i <= 5; i++) i: _detail(i)};
        final api = _TrackingViewerApi(details);
        final history = _TrackingHistoryRepo(repos.accounts);
        final signals = _TrackingSignalStore();
        final feedEngine = _TrackingFeedEngine();
        final activeIds = <int>[];

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: PostViewerScreen(
              posts: posts,
              initialIndex: 0,
              accountRepository: repos.accounts,
              settingsRepository: repos.settings,
              apiClient: api,
              viewHistoryRepository: history,
              userSignalStore: signals,
              feedEngine: feedEngine,
              onActivePostChanged: (post) => activeIds.add(post.id),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Initial post #1 settled on open.
        expect(api.detailFetchedIds, [1]);
        expect(history.recordedPostIds, [1]);

        // Rapidly swipe across posts #1 -> #2 -> #3 -> #4 -> #5 with short
        // inter-swipe pauses (<200ms settle window).
        final pageView = find.byType(PageView);
        for (var step = 0; step < 4; step++) {
          await tester.drag(pageView, const Offset(-380, 0));
          await tester.pump(const Duration(milliseconds: 60));
        }

        // Bottom dock and active post callback updated immediately to #5,
        // while ZERO intermediate heavy fetches fired for skipped posts #2-#4.
        expect(activeIds.last, 5);
        expect(api.detailFetchedIds, isNot(contains(2)));
        expect(api.detailFetchedIds, isNot(contains(3)));
        expect(api.detailFetchedIds, isNot(contains(4)));
        expect(history.recordedPostIds, isNot(contains(2)));
        expect(history.recordedPostIds, isNot(contains(3)));
        expect(history.recordedPostIds, isNot(contains(4)));
        expect(feedEngine.requestedSeedIds, isNot(contains(2)));
        expect(feedEngine.requestedSeedIds, isNot(contains(3)));
        expect(feedEngine.requestedSeedIds, isNot(contains(4)));

        // Let swipe animation and settle debounce finish.
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();

        // Only initial post #1 and settled post #5 ran heavy detail, history,
        // and signal writes — skipped posts #2, #3, #4 were completely skipped!
        expect(api.detailFetchedIds, [1, 5]);
        expect(history.recordedPostIds, [1, 5]);
        final openSignalPostIds = signals.recordedSignals
            .where((s) => s.type == UserSignalType.viewerOpen)
            .map((s) => s.postId)
            .toList();
        expect(openSignalPostIds, [1, 5]);
        expect(api.commentsFetchedPostIds, isNot(contains(2)));
        expect(api.commentsFetchedPostIds, isNot(contains(3)));
        expect(api.commentsFetchedPostIds, isNot(contains(4)));

        // Because footerSliver uses lazy SliverList.builder (NOT eager
        // SliverToBoxAdapter), PostSuggestionsStrip is NOT even mounted and
        // triggers ZERO suggestion fetches while viewing/swiping posts at top!
        expect(find.byType(PostSuggestionsStrip), findsNothing);
        expect(feedEngine.requestedSeedIds, isEmpty);

        // Scroll down on settled post #5 -> _hasScrolledDetails unlocks
        // SliverList.builder, mounting PostSuggestionsStrip and fetching ONLY #5!
        for (var i = 0; i < 8 && find.byType(PostSuggestionsStrip).evaluate().isEmpty; i++) {
          await tester.drag(find.byType(PostViewerScreen), const Offset(0, -500));
          await tester.pumpAndSettle();
        }
        expect(find.byType(PostSuggestionsStrip), findsOneWidget);
        expect(feedEngine.requestedSeedIds, [5]);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'wraps each PageView page and PostMediaView in RepaintBoundary and renders full incoming post details mid-swipe without triggering extra network comment fetches',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final repos = await _createRepos(lowDataWifi: true);
        final details = {for (var i = 1; i <= 3; i++) i: _detail(i)};
        final posts = [
          for (var i = 1; i <= 3; i++) _summary(i, preloadedDetail: details[i]),
        ];
        final api = _TrackingViewerApi(details);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: PostViewerScreen(
              posts: posts,
              initialIndex: 0,
              accountRepository: repos.accounts,
              settingsRepository: repos.settings,
              apiClient: api,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Active page #1 has both page-level and media-level RepaintBoundary.
        expect(
          find.byKey(const ValueKey('post_page_repaint_boundary_1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('post_media_repaint_boundary_1')),
          findsOneWidget,
        );
        expect(
          tester.widget<PostDetailsPanel>(find.byType(PostDetailsPanel)).isActive,
          isTrue,
        );

        // Start a partial horizontal drag so page #2 slides partially into view
        // while still mid-swipe (two steps to cross touch slop cleanly).
        final gesture = await tester.startGesture(const Offset(360, 300));
        await gesture.moveBy(const Offset(-30, 0));
        await tester.pump();
        await gesture.moveBy(const Offset(-140, 0));
        await tester.pump();

        // Both visible pages are isolated in their own RepaintBoundary.
        expect(
          find.byKey(const ValueKey('post_page_repaint_boundary_1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('post_page_repaint_boundary_2')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('post_media_repaint_boundary_2')),
          findsOneWidget,
        );

        // Incoming page #2 ALREADY renders its full details & comments pill
        // mid-swipe (no blank empty gap below Artist) while still deferring
        // uncached network comment fetches until settled!
        final panels = tester
            .widgetList<PostDetailsPanel>(find.byType(PostDetailsPanel))
            .toList();
        final incomingPanel = panels.firstWhere((p) => p.summary.id == 2);
        expect(incomingPanel.isActive, isFalse);
        expect(api.commentsFetchedPostIds, isNot(contains(2)));

        final commentsSections = tester
            .widgetList<PostCommentsSection>(find.byType(PostCommentsSection))
            .toList();
        expect(commentsSections.any((c) => c.postId == 2), isTrue);

        // Finish swipe onto page #2 and let it settle -> uncached comments load.
        await gesture.moveBy(const Offset(-180, 0));
        await gesture.up();
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pumpAndSettle();

        final settledPanel = tester
            .widgetList<PostDetailsPanel>(find.byType(PostDetailsPanel))
            .firstWhere((p) => p.summary.id == 2);
        expect(settledPanel.isActive, isTrue);
        expect(api.commentsFetchedPostIds, contains(2));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'PostSuggestionsStrip defers fetch when becoming active and cancels immediately if swiped away before 250ms',
      (tester) async {
        final account = SiteAccount(
          id: 'acc-1',
          host: 'https://e926.net',
          username: 'snuffy',
          apiKey: 'secret',
        );
        final seed = _summary(50);
        var fetchCalls = 0;

        Widget buildStrip({required bool isActive}) {
          return MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: Scaffold(
              body: PostSuggestionsStrip(
                seedPost: seed,
                account: account,
                isActive: isActive,
                suggestionsLoader: ({
                  required account,
                  required seedPost,
                  seedDetail,
                  excludePostIds = const {},
                  limit = 16,
                  cancelToken,
                }) async {
                  fetchCalls++;
                  return [
                    _summary(
                      501,
                      fileUrl: 'https://static1.e926.net/data/501.png',
                    ),
                  ];
                },
                onOpenSuggestion: (_, _) {},
              ),
            ),
          );
        }

        // Start inactive -> zero fetches.
        await tester.pumpWidget(buildStrip(isActive: false));
        await tester.pump(const Duration(milliseconds: 400));
        expect(fetchCalls, 0);

        // Briefly activate for 120ms then deactivate (user swiped past) ->
        // activation timer cancels, ZERO fetches!
        await tester.pumpWidget(buildStrip(isActive: true));
        await tester.pump(const Duration(milliseconds: 120));
        expect(fetchCalls, 0);
        await tester.pumpWidget(buildStrip(isActive: false));
        await tester.pump(const Duration(milliseconds: 400));
        expect(fetchCalls, 0);

        // Activate and stay settled >= 250ms -> fetches exactly once.
        await tester.pumpWidget(buildStrip(isActive: true));
        await tester.pump(const Duration(milliseconds: 260));
        await tester.pumpAndSettle();
        expect(fetchCalls, 1);
        expect(
          find.byKey(const ValueKey('post_suggestion_card_501')),
          findsOneWidget,
        );
      },
    );

    test(
      'computeViewerDecodeWidth bounds unzoomed inline decodes to viewport physical width while preserving zoomed & GIF behavior',
      () {
        // 412dp phone @ 3x DPR -> unzoomed caps to 1236px (vs 2560px zoomed).
        expect(
          computeViewerDecodeWidth(
            fileExt: 'png',
            naturalWidth: 5000,
            viewportSize: const Size(412, 915),
            devicePixelRatio: 3.0,
            zoomed: false,
          ),
          1236,
        );
        // Zoomed still allows high-res up to 2560px.
        expect(
          computeViewerDecodeWidth(
            fileExt: 'png',
            naturalWidth: 5000,
            viewportSize: const Size(412, 915),
            devicePixelRatio: 3.0,
            zoomed: true,
          ),
          2560,
        );
        // Very wide desktop unzoomed clamps to 1600px.
        expect(
          computeViewerDecodeWidth(
            fileExt: 'jpg',
            naturalWidth: 5000,
            viewportSize: const Size(1440, 900),
            devicePixelRatio: 2.0,
            zoomed: false,
          ),
          1600,
        );
        // Small naturalWidth is never upscaled.
        expect(
          computeViewerDecodeWidth(
            fileExt: 'png',
            naturalWidth: 600,
            viewportSize: const Size(412, 915),
            devicePixelRatio: 3.0,
            zoomed: false,
          ),
          600,
        );
        // Animated GIF always remains uncapped (null).
        expect(
          computeViewerDecodeWidth(
            fileExt: 'gif',
            naturalWidth: 2400,
            viewportSize: const Size(412, 915),
            devicePixelRatio: 3.0,
            zoomed: false,
          ),
          isNull,
        );
      },
    );

    testWidgets(
      'keyboard arrow navigation still steps cleanly and settles on target post',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 768);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final repos = await _createRepos(lowDataWifi: true);
        final posts = [for (var i = 1; i <= 3; i++) _summary(i)];
        final details = {for (var i = 1; i <= 3; i++) i: _detail(i)};
        final api = _TrackingViewerApi(details);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: PostViewerScreen(
              posts: posts,
              initialIndex: 0,
              accountRepository: repos.accounts,
              settingsRepository: repos.settings,
              apiClient: api,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('#1'), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        expect(find.text('#2'), findsOneWidget);
        expect(api.detailFetchedIds, contains(2));

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pumpAndSettle();
        expect(find.text('#1'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'preloads all info (details, comments, suggestions) immediately for right 3 and left 2 posts, and uses main-menu cached info directly with zero redundant fetches',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final repos = await _createRepos(lowDataWifi: false);
        final posts = [for (var i = 1; i <= 8; i++) _summary(i)];
        final details = {for (var i = 1; i <= 8; i++) i: _detail(i)};
        final api = _TrackingViewerApi(details);
        final feedEngine = _TrackingFeedEngine();

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: PostViewerScreen(
              posts: posts,
              initialIndex: 2, // Post #3: left 2 = #1, #2; right 3 = #4, #5, #6
              accountRepository: repos.accounts,
              settingsRepository: repos.settings,
              apiClient: api,
              feedEngine: feedEngine,
            ),
          ),
        );

        // Preloading begins immediately on first frame (no 220ms open delay).
        await tester.pumpAndSettle();

        final account = repos.accounts.activeAccount!;
        // All 5 adjacent posts (left 2 = #1, #2; right 3 = #4, #5, #6) are cached!
        for (final id in [1, 2, 4, 5, 6]) {
          expect(
            PostViewCache.instance.getDetail(account, id),
            isNotNull,
            reason: 'Expected PostDetail preloaded for adjacent post #$id',
          );
          expect(
            api.commentsFetchedPostIds,
            contains(id),
            reason: 'Expected comments preloaded for adjacent post #$id',
          );
        }
        // Suggestions are strictly lazy-on-scroll (never prefetched in
        // background for adjacent posts during swipes) so swiping stays smooth.
        for (final id in [1, 2, 4, 5, 6]) {
          expect(feedEngine.requestedSeedIds, isNot(contains(id)));
        }
        // Out-of-window posts (#7, #8) are NOT preloaded yet.
        expect(PostViewCache.instance.getDetail(account, 7), isNull);
        expect(PostViewCache.instance.getDetail(account, 8), isNull);

        // Swipe to post #4 -> zero extra `fetchPostDetail` call needed because
        // `#4` was already hydrated seamlessly into PostViewerController!
        api.detailFetchedIds.clear();
        await tester.drag(find.byType(PageView), const Offset(-380, 0));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pumpAndSettle();

        expect(api.detailFetchedIds, isNot(contains(4)));
        // Now on #4, post #7 entered the right-3 window and is preloaded!
        expect(PostViewCache.instance.getDetail(account, 7), isNotNull);

        // Verify cache-first reuse: when main menus already cached all info for
        // posts #1..#6, opening a fresh PostViewerScreen performs ZERO detail
        // or comment API requests for those cached posts.
        final cachedApi = _TrackingViewerApi(details);
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: PostViewerScreen(
              key: const ValueKey('cached_viewer'),
              posts: posts,
              initialIndex: 2, // #3 with cached window [#1, #2, #3, #4, #5, #6]
              accountRepository: repos.accounts,
              settingsRepository: repos.settings,
              apiClient: cachedApi,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(cachedApi.detailFetchedIds, isEmpty);
        expect(cachedApi.commentsFetchedPostIds, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
