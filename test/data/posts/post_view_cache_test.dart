import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/cache/listing_page_preloader.dart';
import 'package:e305/data/network/network_status_service.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/posts/post_view_cache.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/data/social/post_comments_api.dart';
import 'package:e305/ui/post_viewer/post_details_panel.dart';
import 'package:e305/ui/post_viewer/post_viewer_controller.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object body) => ResponseBody.fromString(
  jsonEncode(body),
  200,
  headers: {
    Headers.contentTypeHeader: ['application/json; charset=utf-8'],
  },
);

PostSummary _samplePostSummary({
  required int id,
  bool isPending = false,
  bool isFlagged = false,
  List<int> pools = const [],
  int? uploaderId,
  int? parentId,
  List<int> childIds = const [],
  bool hasNotes = false,
}) {
  return PostSummary.fromJson({
    'id': id,
    'rating': 's',
    'file': {
      'width': 1200,
      'height': 800,
      'ext': 'png',
      'size': 4096,
      'url': 'https://static1.e926.net/data/$id.png',
    },
    'preview': {'url': 'https://static1.e926.net/data/preview/$id.jpg'},
    'sample': {'url': 'https://static1.e926.net/data/sample/$id.jpg'},
    'score': {'up': 10, 'down': 0, 'total': 10},
    'fav_count': 5,
    'tags': {
      'artist': ['test_artist'],
      'species': ['fox'],
      if (hasNotes) 'meta': ['translated'],
    },
    'flags': {
      'pending': isPending,
      'flagged': isFlagged,
    },
    'pools': pools,
    'relationships': {
      'parent_id': parentId,
      'children': childIds,
    },
    'uploader_id': uploaderId,
    'has_notes': hasNotes,
    'sources': const <String>[],
  });
}

void main() {
  setUp(() {
    PostViewCache.instance.clear();
    PostCommentsCache.instance.clear();
  });

  test(
    'PostViewPrefetcher batch-caches disapprovals, flags, pools, usernames, related posts, notes, and comments',
    () async {
      final account = SiteAccount(
        id: 'staff-1',
        host: 'https://e926.net',
        username: 'janitor_mod',
        apiKey: 'secret_key',
      );
      final post = _samplePostSummary(
        id: 7001,
        isPending: true,
        isFlagged: true,
        pools: const [55],
        uploaderId: 901,
        parentId: 7000,
        hasNotes: true,
      );

      final adapter = _RecordingAdapter((options) {
        final path = options.uri.path;
        if (path == '/staff/post/disapprovals.json') {
          return _json([
            {
              'id': 1,
              'post_id': 7001,
              'creator_id': 88,
              'creator_name': 'reviewer_a',
              'reason': 'borderline_quality',
              'message': 'Needs better resolution',
            },
          ]);
        }
        if (path == '/post_flags.json') {
          return _json([
            {
              'id': 2,
              'post_id': 7001,
              'creator_id': 42,
              'creator_name': 'flagger_b',
              'reason': 'Inferior version of post #7000',
              'is_resolved': false,
              'type': 'flag',
            },
          ]);
        }
        if (path == '/pools.json') {
          return _json([
            {
              'id': 55,
              'name': 'Autumn_Fox_Comic',
              'description': 'Series',
              'category': 'series',
              'is_active': true,
              'post_ids': [7000, 7001, 7002],
              'post_count': 3,
            },
          ]);
        }
        if (path == '/users.json') {
          return _json([
            {'id': 901, 'name': 'cached_uploader'},
          ]);
        }
        if (path == '/posts.json') {
          return _json({
            'posts': [
              {
                'id': 7000,
                'rating': 's',
                'file': {
                  'width': 800,
                  'height': 600,
                  'ext': 'png',
                  'url': 'https://static1.e926.net/data/7000.png',
                },
                'preview': {
                  'url': 'https://static1.e926.net/data/preview/7000.jpg',
                },
                'score': {'up': 5, 'down': 0, 'total': 5},
                'fav_count': 2,
                'tags': {'species': ['fox']},
                'flags': {},
                'relationships': {},
              },
            ],
          });
        }
        if (path == '/notes.json') {
          return _json([
            {
              'id': 300,
              'post_id': 7001,
              'x': 10,
              'y': 20,
              'width': 100,
              'height': 40,
              'body': 'Translated sign',
              'is_active': true,
            },
          ]);
        }
        if (path == '/comments.json') {
          return _json([
            {
              'id': 400,
              'post_id': 7001,
              'creator_id': 50,
              'creator_name': 'commenter_c',
              'body': 'Pre-cached comment!',
              'score': 3,
            },
          ]);
        }
        return _json([]);
      });

      final dio = Dio()
        ..transformer = SyncTransformer()
        ..httpClientAdapter = adapter;
      final apiClient = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        retryDelay: Duration.zero,
      );

      await PostViewPrefetcher(apiClient).prefetchForPosts(
        account: account,
        posts: [post],
        canApprovePosts: true,
        includeComments: true,
      );

      expect(
        adapter.requests.map((r) => r.uri.path).toSet(),
        containsAll([
          '/staff/post/disapprovals.json',
          '/post_flags.json',
          '/pools.json',
          '/users.json',
          '/posts.json',
          '/notes.json',
          '/comments.json',
        ]),
      );

      expect(PostViewCache.instance.getUsername(account, 901), 'cached_uploader');
      expect(PostViewCache.instance.getNotes(account, 7001)?.single.body, 'Translated sign');
      expect(PostViewCache.instance.getPool(account, 55)?.displayName, 'Autumn Fox Comic');
      expect(PostViewCache.instance.getFlags(account, 7001)?.length, 1);
      expect(PostViewCache.instance.getDisapprovals(account, 7001)?.length, 1);
      expect(PostCommentsCache.instance.get(account, 7001)?.length, 1);

      // Second prefetch for the same post makes zero extra API calls.
      adapter.requests.clear();
      await PostViewPrefetcher(apiClient).prefetchForPosts(
        account: account,
        posts: [post],
        canApprovePosts: true,
        includeComments: true,
      );
      expect(adapter.requests, isEmpty);
      dio.close();
    },
  );

  testWidgets(
    'PostDetailsPanel renders pre-cached disapprovals, flags, pools, uploader, related posts, and comments on Frame 0 with zero post-tap API requests',
    (tester) async {
      final post = _samplePostSummary(
        id: 7001,
        isPending: true,
        isFlagged: true,
        pools: const [55],
        uploaderId: 901,
        parentId: 7000,
        hasNotes: true,
      );

      final adapter = _RecordingAdapter((options) {
        final path = options.uri.path;
        if (path == '/staff/post/disapprovals.json') {
          return _json([
            {
              'id': 1,
              'post_id': 7001,
              'creator_id': 88,
              'creator_name': 'reviewer_a',
              'reason': 'borderline_quality',
              'message': 'Needs better resolution',
            },
          ]);
        }
        if (path == '/post_flags.json') {
          return _json([
            {
              'id': 2,
              'post_id': 7001,
              'creator_id': 42,
              'creator_name': 'flagger_b',
              'reason': 'Inferior version of post #7000',
              'is_resolved': false,
              'type': 'flag',
            },
          ]);
        }
        if (path == '/pools.json') {
          return _json([
            {
              'id': 55,
              'name': 'Autumn_Fox_Comic',
              'description': 'Series',
              'category': 'series',
              'is_active': true,
              'post_ids': [7000, 7001, 7002],
              'post_count': 3,
            },
          ]);
        }
        if (path == '/users.json') {
          return _json([
            {'id': 901, 'name': 'cached_uploader'},
          ]);
        }
        if (path == '/posts.json') {
          return _json({
            'posts': [
              {
                'id': 7000,
                'rating': 's',
                'file': {
                  'width': 800,
                  'height': 600,
                  'ext': 'png',
                  'url': 'https://static1.e926.net/data/7000.png',
                },
                'preview': {
                  'url': 'https://static1.e926.net/data/preview/7000.jpg',
                },
                'score': {'up': 5, 'down': 0, 'total': 5},
                'fav_count': 2,
                'tags': {'species': ['fox']},
                'flags': {},
                'relationships': {},
              },
            ],
          });
        }
        if (path == '/notes.json') {
          return _json([
            {
              'id': 300,
              'post_id': 7001,
              'x': 10,
              'y': 20,
              'width': 100,
              'height': 40,
              'body': 'Translated sign',
              'is_active': true,
            },
          ]);
        }
        if (path == '/comments.json') {
          return _json([
            {
              'id': 400,
              'post_id': 7001,
              'creator_id': 50,
              'creator_name': 'commenter_c',
              'body': 'Pre-cached comment!',
              'score': 3,
            },
          ]);
        }
        return _json([]);
      });

      late AccountRepository accountRepo;
      late Dio dio;
      late E621ApiClient apiClient;

      await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        accountRepo = AccountRepository(prefs);
        await accountRepo.load();
        await accountRepo.saveAndActivate(
          host: 'e926.net',
          username: 'janitor_mod',
          apiKey: 'secret_key',
        );
        dio = Dio()
          ..transformer = SyncTransformer()
          ..httpClientAdapter = adapter;
        apiClient = E621ApiClient(
          dio: dio,
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
          retryDelay: Duration.zero,
        );
        await PostViewPrefetcher(apiClient).prefetchForPosts(
          account: accountRepo.activeAccount!,
          posts: [post],
          canApprovePosts: true,
          includeComments: true,
        );
      });

      // Clear recorded requests, then open PostViewerController +
      // PostDetailsPanel as if the user just tapped the post in the main menu.
      adapter.requests.clear();

      final controller = PostViewerController(
        initialPosts: [post],
        initialIndex: 0,
        accountRepository: accountRepo,
        apiClient: apiClient,
      );
      await tester.runAsync(() => controller.loadPost(7001));

      expect(controller.uploaderNameFor(7001), 'cached_uploader');
      expect(controller.relatedFor(7001).parentPost?.id, 7000);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: Scaffold(
            body: SingleChildScrollView(
              child: PostDetailsPanel(
                summary: post,
                detail: controller.detailFor(7001),
                isLoadingDetail: controller.isLoadingDetail(7001),
                detailError: null,
                onRetryDetail: () {},
                relatedState: controller.relatedFor(7001),
                uploaderName: controller.uploaderNameFor(7001),
                ourVote: 0,
                isVoting: false,
                isTogglingFavorite: false,
                onUpvote: () {},
                onDownvote: () {},
                onToggleFavorite: () {},
                canModeratePost: true,
                onApprovePost: () {},
                onDisapprovePost: () {},
                onDeletePost: () {},
                apiClient: apiClient,
                account: accountRepo.activeAccount,
                autoLoadComments: true,
                onTagTap: (_) {},
                onTagLongPress: (_) {},
                onOpenRelatedPost: (_) {},
                onOpenSourceUrl: (_) {},
                onCopyText: (_, _) {},
              ),
            ),
          ),
        ),
      );

      // Frame 0: ZERO post-tap API requests and ZERO loading indicators,
      // while EVERY prefetched section is already visible immediately!
      expect(adapter.requests, isEmpty);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.byKey(const ValueKey('post_disapprovals_strip')), findsOneWidget);
      expect(find.textContaining('Needs better resolution'), findsOneWidget);
      expect(find.textContaining('Inferior version of post #7000'), findsOneWidget);
      expect(find.textContaining('Autumn Fox Comic'), findsOneWidget);
      expect(find.text('cached_uploader'), findsOneWidget);
      expect(find.byKey(const ValueKey('related_post_7000')), findsOneWidget);
      // Inline comments start collapsed by default with pre-cached count on Frame 0.
      expect(find.text('Comments (1)'), findsOneWidget);
      expect(find.text('Pre-cached comment!'), findsNothing);

      // Expanding reveals the pre-cached comment immediately with zero API requests.
      final commentsToggle = find.byKey(
        const ValueKey('post_comments_toggle_header'),
      );
      await tester.ensureVisible(commentsToggle);
      await tester.tap(commentsToggle);
      await tester.pump();
      expect(find.text('Pre-cached comment!'), findsOneWidget);
      expect(adapter.requests, isEmpty);

      controller.dispose();
      dio.close();
    },
  );

  test(
    'PostViewPrefetcher runs all stages at ApiRequestPriority.low so foreground high/normal calls preempt',
    () async {
      final account = SiteAccount(
        id: 'staff-1',
        host: 'https://e926.net',
        username: 'janitor_mod',
        apiKey: 'secret_key',
      );
      final post = _samplePostSummary(
        id: 8001,
        isPending: true,
        isFlagged: true,
        pools: const [55],
        uploaderId: 901,
        parentId: 8000,
        hasNotes: true,
      );

      final executedPaths = <String>[];
      final gate = Completer<void>();
      var delayCount = 0;

      final limiter = ApiRateLimiter(
        minInterval: const Duration(milliseconds: 25),
        maxConcurrent: 3,
        delay: (_) async {
          delayCount++;
          if (delayCount == 1) {
            await gate.future;
          }
        },
      );

      final adapter = _RecordingAdapter((options) {
        executedPaths.add(options.uri.path);
        return _json([]);
      });
      final dio = Dio()
        ..transformer = SyncTransformer()
        ..httpClientAdapter = adapter;
      final apiClient = E621ApiClient(
        dio: dio,
        rateLimiter: limiter,
        retryDelay: Duration.zero,
      );

      final occupy = apiClient.getEndpointJson(
        account: account,
        path: '/occupy.json',
      );
      final prefetch = PostViewPrefetcher(apiClient).prefetchForPosts(
        account: account,
        posts: [post],
        canApprovePosts: true,
        includeComments: true,
      );
      final foregroundTap = apiClient.getEndpointJson(
        account: account,
        path: '/posts/9999.json',
        priority: ApiRequestPriority.high,
      );

      gate.complete();
      await Future.wait([occupy, prefetch, foregroundTap]);

      expect(executedPaths.first, '/occupy.json');
      expect(executedPaths[1], '/posts/9999.json');
      dio.close();
    },
  );

  test(
    'PostViewPrefetcher skips _prefetchMissingDetails and bulk comments in Data Saver mode (explicit & global settings)',
    () async {
      final prevSettings = ListingPagePreloader.globalSettingsRepository;
      final prevNet = ListingPagePreloader.globalNetworkStatusService;
      final prevEnabled = ListingPagePreloader.globalEnabled;
      addTearDown(() {
        ListingPagePreloader.globalSettingsRepository = prevSettings;
        ListingPagePreloader.globalNetworkStatusService = prevNet;
        ListingPagePreloader.globalEnabled = prevEnabled;
      });

      final account = SiteAccount(id: 'anon', host: 'https://e926.net');
      // Thumbnail-only post (preloadedDetail == null) simulating mode=thumbnail.
      const thumbPost = PostSummary(
        id: 8100,
        fileExt: 'png',
        width: 500,
        height: 500,
        duration: null,
        previewUrl: 'https://static1.e926.net/p/8100.jpg',
        previewWebp: null,
        sampleUrl: null,
        fileUrl: null,
        score: 5,
        favCount: 2,
        isFavorited: false,
        rating: 's',
      );

      final adapter = _RecordingAdapter((_) => _json([]));
      final dio = Dio()
        ..transformer = SyncTransformer()
        ..httpClientAdapter = adapter;
      final apiClient = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        retryDelay: Duration.zero,
      );

      // 1. Explicit lowDataMode: true skips /posts.json and /comments.json.
      await PostViewPrefetcher(apiClient).prefetchForPosts(
        account: account,
        posts: const [thumbPost],
        includeComments: true,
        lowDataMode: true,
      );
      expect(adapter.requests, isEmpty);

      // 2. Auto-resolved from ListingPagePreloader.globalSettingsRepository + NetworkStatusService.
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settingsRepo = SettingsRepository(prefs);
      await settingsRepo.load();
      await settingsRepo.setLowDataMobileGrid(true);
      final netService = NetworkStatusService(
        initialType: NetworkConnectionType.mobile,
      );
      ListingPagePreloader.configure(
        settingsRepository: settingsRepo,
        networkStatusService: netService,
        enabled: true,
      );

      await PostViewPrefetcher(apiClient).prefetchForPosts(
        account: account,
        posts: const [thumbPost],
        includeComments: true,
      );
      expect(adapter.requests, isEmpty);

      // 3. Even when posts already carry preloadedDetail (or cached PostDetail)
      //    with pools, notes, parentId, uploaderId, isPending, and isFlagged,
      //    lowDataMode: true seeds summaries/details into cache and fires 0 requests.
      final staffAccount = SiteAccount(
        id: 'staff-low-data',
        host: 'https://e926.net',
        username: 'janitor_mod',
        apiKey: 'secret_key',
      );
      final preloadedRichPost = _samplePostSummary(
        id: 8101,
        isPending: true,
        isFlagged: true,
        pools: const [55],
        uploaderId: 901,
        parentId: 8100,
        hasNotes: true,
      );
      expect(preloadedRichPost.preloadedDetail, isNotNull);

      await PostViewPrefetcher(apiClient).prefetchForPosts(
        account: staffAccount,
        posts: [preloadedRichPost],
        canApprovePosts: true,
        includeComments: true,
        lowDataMode: true,
      );
      expect(adapter.requests, isEmpty);
      expect(
        PostViewCache.instance.getPostSummary(staffAccount, 8101),
        isNotNull,
      );
      expect(PostViewCache.instance.getDetail(staffAccount, 8101), isNotNull);

      // Also verify when PostDetail is already cached on a summary without preloadedDetail.
      const cachedDetailOnlyPost = PostSummary(
        id: 8101,
        fileExt: 'png',
        width: 1200,
        height: 800,
        duration: null,
        previewUrl: 'https://static1.e926.net/data/preview/8101.jpg',
        previewWebp: null,
        sampleUrl: null,
        fileUrl: null,
        score: 10,
        favCount: 5,
        isFavorited: false,
        rating: 's',
      );
      await PostViewPrefetcher(apiClient).prefetchForPosts(
        account: staffAccount,
        posts: const [cachedDetailOnlyPost],
        canApprovePosts: true,
        includeComments: true,
        lowDataMode: true,
      );
      expect(adapter.requests, isEmpty);
      dio.close();
    },
  );

  test(
    'PostViewPrefetcher caps comments to maxCommentPosts, runs independent stages concurrently, and avoids cross-account bleed / 320-cap poisoning / cancellation starvation',
    () async {
      final accountA = SiteAccount(
        id: 'a',
        host: 'https://e926.net',
        username: 'user_a',
        apiKey: 'k1',
      );
      final accountB = SiteAccount(
        id: 'b',
        host: 'https://e926.net',
        username: 'user_b',
        apiKey: 'k2',
      );

      // 1. Cross-account _summaries isolation.
      final favPost = _samplePostSummary(id: 5001).copyWith(isFavorited: true);
      PostViewCache.instance.putPostSummary(accountA, favPost);
      expect(
        PostViewCache.instance.getPostSummary(accountA, 5001)?.isFavorited,
        isTrue,
      );
      expect(PostViewCache.instance.getPostSummary(accountB, 5001), isNull);

      // 2. Comment capping (120 posts -> maxCommentPosts: 40 -> 2 batches) & concurrent stages.
      final posts120 = [
        for (var i = 1; i <= 120; i++)
          _samplePostSummary(
            id: i,
            pools: i == 1 ? const [90] : const [],
            hasNotes: i == 1,
          ),
      ];

      var concurrentInFlight = 0;
      var maxConcurrentObserved = 0;
      final stageBarriers = <String, Completer<void>>{};
      final releaseAll = Completer<void>();

      final asyncAdapter = _AsyncRecordingAdapter((options) async {
        final path = options.uri.path;
        if (path == '/pools.json' || path == '/notes.json' || path == '/comments.json') {
          concurrentInFlight++;
          if (concurrentInFlight > maxConcurrentObserved) {
            maxConcurrentObserved = concurrentInFlight;
          }
          stageBarriers.putIfAbsent(path, Completer<void>.new);
          if (!stageBarriers[path]!.isCompleted) {
            stageBarriers[path]!.complete();
          }
          await releaseAll.future;
          concurrentInFlight--;
        }
        return _json([]);
      });
      final dio = Dio()..httpClientAdapter = asyncAdapter;
      final apiClient = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(
          minInterval: Duration.zero,
          maxConcurrent: 4,
        ),
        retryDelay: Duration.zero,
      );

      final prefetchFuture = PostViewPrefetcher(apiClient).prefetchForPosts(
        account: accountA,
        posts: posts120,
        includeComments: true,
        maxCommentPosts: 40,
      );

      // Wait until /pools.json, /notes.json, and /comments.json are all simultaneously in-flight.
      await Future.doWhile(() async {
        await Future<void>.delayed(Duration.zero);
        return stageBarriers.length < 3;
      });
      releaseAll.complete();
      await prefetchFuture;

      expect(maxConcurrentObserved, greaterThanOrEqualTo(3));
      final commentCalls = asyncAdapter.requests
          .where((r) => r.uri.path == '/comments.json')
          .toList();
      expect(commentCalls.length, 2);
      expect(PostCommentsCache.instance.contains(accountA, 40), isTrue);
      expect(PostCommentsCache.instance.contains(accountA, 41), isFalse);

      // 3. Cancellation-starvation & 320-cap truncation protection for notes/flags.
      PostViewCache.instance.clear();
      final noteFirstStarted = Completer<void>();
      final noteReleaseFirst = Completer<void>();
      var noteCalls = 0;
      final edgeAdapter = _AsyncRecordingAdapter((options) async {
        if (options.uri.path == '/notes.json') {
          noteCalls++;
          if (noteCalls == 1) {
            noteFirstStarted.complete();
            await noteReleaseFirst.future;
            return _json([]);
          }
          return _json([
            {
              'id': 1,
              'post_id': 9101,
              'x': 0,
              'y': 0,
              'width': 10,
              'height': 10,
              'body': 'Recovered note',
              'is_active': true,
            },
          ]);
        }
        if (options.uri.path == '/post_flags.json') {
          // 320 flags returned -> truncated batch must NOT cache empty/partial flags.
          return _json([
            for (var i = 0; i < 320; i++)
              {
                'id': i + 1,
                'post_id': 9101,
                'creator_id': 1,
                'creator_name': 'mod',
                'reason': 'dup',
                'is_resolved': false,
                'type': 'flag',
              },
          ]);
        }
        return _json([]);
      });
      final edgeDio = Dio()..httpClientAdapter = edgeAdapter;
      final edgeClient = E621ApiClient(
        dio: edgeDio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        retryDelay: Duration.zero,
      );
      final edgePost = _samplePostSummary(
        id: 9101,
        isFlagged: true,
        hasNotes: true,
      );

      final cancelA = CancelToken();
      final callA = PostViewPrefetcher(edgeClient).prefetchForPosts(
        account: accountA,
        posts: [edgePost],
        includeComments: false,
        cancelToken: cancelA,
      );
      await noteFirstStarted.future;
      cancelA.cancel('NewPage');

      // Immediately start call B for the same post before call A unwinds.
      await PostViewPrefetcher(edgeClient).prefetchForPosts(
        account: accountA,
        posts: [edgePost],
        includeComments: false,
      );
      noteReleaseFirst.complete();
      await callA;

      expect(
        PostViewCache.instance.getNotes(accountA, 9101)?.single.body,
        'Recovered note',
      );
      expect(PostViewCache.instance.containsFlags(accountA, 9101), isFalse);

      dio.close();
      edgeDio.close();
    },
  );
}

class _AsyncRecordingAdapter implements HttpClientAdapter {
  _AsyncRecordingAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}
