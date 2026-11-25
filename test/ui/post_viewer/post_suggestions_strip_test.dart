import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/feed/feed_engine.dart';
import 'package:e305/data/feed/feed_models.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/posts/search_filters.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/post_viewer/post_suggestions_strip.dart';
import 'package:e305/ui/post_viewer/post_viewer_screen.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/expressive_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeFeedEngine implements FeedEngine {
  _FakeFeedEngine({required this.onFetchSuggestions});

  final Future<List<PostSummary>> Function({
    required SiteAccount account,
    required PostSummary seedPost,
    PostDetail? seedDetail,
    Set<int> excludePostIds,
    int limit,
    CancelToken? cancelToken,
  })
  onFetchSuggestions;

  int invalidateCount = 0;
  final List<int> requestedSeedIds = [];

  @override
  Future<void> recordDisplayedPosts(SiteAccount account, Iterable<int> postIds) async {}

  @override
  void invalidateProfileCache([String? accountId]) {
    invalidateCount++;
  }

  @override
  Future<List<PostSummary>> fetchPostSuggestions({
    required SiteAccount account,
    required PostSummary seedPost,
    PostDetail? seedDetail,
    Set<int> excludePostIds = const {},
    int limit = 16,
    CancelToken? cancelToken,
  }) {
    requestedSeedIds.add(seedPost.id);
    return onFetchSuggestions(
      account: account,
      seedPost: seedPost,
      seedDetail: seedDetail,
      excludePostIds: excludePostIds,
      limit: limit,
      cancelToken: cancelToken,
    );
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

class _StubPostHttpAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    if (path == '/comments.json') {
      return _jsonResponse(const <Object>[]);
    }
    if (path == '/notes.json') {
      return _jsonResponse(const <Object>[]);
    }
    if (path.startsWith('/posts/') && path.endsWith('.json')) {
      final idStr = path.replaceAll('/posts/', '').replaceAll('.json', '');
      final id = int.tryParse(idStr) ?? 1000;
      return _jsonResponse({
        'post': {
          'id': id,
          'created_at': '2026-11-20T12:00:00.000Z',
          'updated_at': '2026-11-20T12:00:00.000Z',
          'file': {
            'width': 1200,
            'height': 900,
            'ext': 'png',
            'size': 250000,
            'md5': 'md5_$id',
            'url': null,
          },
          'preview': {'width': 150, 'height': 112, 'url': null},
          'sample': {'has': false, 'width': 850, 'height': 638, 'url': null},
          'score': {'up': 120, 'down': -2, 'total': 118},
          'tags': {
            'general': ['fox', 'forest', 'night_sky'],
            'species': ['fox'],
            'character': ['krystal'],
            'copyright': <String>[],
            'artist': ['sample_artist'],
            'invalid': <String>[],
            'lore': <String>[],
            'meta': <String>[],
          },
          'locked_tags': <String>[],
          'rating': 's',
          'fav_count': 42,
          'sources': <String>[],
          'pools': <int>[],
          'relationships': {
            'parent_id': null,
            'has_children': false,
            'has_active_children': false,
            'children': <int>[],
          },
          'flags': {
            'pending': false,
            'flagged': false,
            'note_locked': false,
            'status_locked': false,
            'rating_locked': false,
            'deleted': false,
          },
          'description': 'A crisp illustration under a starry sky.',
          'comment_count': 0,
          'is_favorited': false,
        },
      });
    }
    return _jsonResponse({'posts': const <Object>[]});
  }

  ResponseBody _jsonResponse(Object body) {
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

SiteAccount _testAccount({String id = 'acc-1'}) => SiteAccount(
  id: id,
  host: 'https://e926.net',
  username: 'snuffy',
  apiKey: 'secret',
);

PostSummary _makePost({
  required int id,
  String fileExt = 'png',
  String rating = 's',
  int score = 142,
  int favCount = 89,
  bool isFavorited = false,
  PostDetail? preloadedDetail,
}) {
  return PostSummary(
    id: id,
    fileExt: fileExt,
    width: 1000,
    height: 1000,
    duration: fileExt == 'webm' ? 12.5 : null,
    previewUrl: 'https://static1.e926.net/data/preview/$id.jpg',
    previewWebp: null,
    sampleUrl: 'https://static1.e926.net/data/sample/$id.jpg',
    fileUrl: 'https://static1.e926.net/data/$id.$fileExt',
    score: score,
    favCount: favCount,
    isFavorited: isFavorited,
    rating: rating,
    preloadedDetail: preloadedDetail,
  );
}

PostDetail _makeDetail(int id) {
  return PostDetail.fromJson({
    'id': id,
    'created_at': '2026-11-20T12:00:00.000Z',
    'updated_at': '2026-11-20T12:00:00.000Z',
    'file': {
      'width': 1000,
      'height': 1000,
      'ext': 'png',
      'size': 100000,
      'md5': 'md5_$id',
      'url': 'https://static1.e926.net/data/$id.png',
    },
    'preview': {
      'width': 150,
      'height': 150,
      'url': 'https://static1.e926.net/data/preview/$id.jpg',
    },
    'sample': {
      'has': true,
      'width': 850,
      'height': 850,
      'url': 'https://static1.e926.net/data/sample/$id.jpg',
    },
    'score': {'up': 142, 'down': 0, 'total': 142},
    'tags': {
      'general': ['fox', 'sunset'],
      'species': ['fox'],
      'character': <String>[],
      'copyright': <String>[],
      'artist': ['sample_artist'],
      'invalid': <String>[],
      'lore': <String>[],
      'meta': <String>[],
    },
    'locked_tags': <String>[],
    'rating': 's',
    'fav_count': 89,
    'sources': <String>[],
    'pools': <int>[],
    'relationships': {
      'parent_id': null,
      'has_children': false,
      'has_active_children': false,
      'children': <int>[],
    },
    'flags': {
      'pending': false,
      'flagged': false,
      'note_locked': false,
      'status_locked': false,
      'rating_locked': false,
      'deleted': false,
    },
    'description': '',
    'comment_count': 0,
    'is_favorited': false,
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PostSuggestionsStrip', () {
    testWidgets(
      'shows skeleton loading cards then renders horizontal suggestion cards with badges and stats',
      (tester) async {
        final completer = Completer<List<PostSummary>>();
        final account = _testAccount();
        final seed = _makePost(id: 100);
        final suggestions = [
          _makePost(id: 201, fileExt: 'png', rating: 's', score: 312, favCount: 95),
          _makePost(id: 202, fileExt: 'gif', rating: 'q', score: 54, favCount: 21, isFavorited: true),
          _makePost(id: 203, fileExt: 'webm', rating: 'e', score: -4, favCount: 7),
        ];

        List<PostSummary>? openedList;
        int? openedIndex;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.light),
            home: Scaffold(
              body: PostSuggestionsStrip(
                seedPost: seed,
                account: account,
                suggestionsLoader: ({
                  required account,
                  required seedPost,
                  seedDetail,
                  excludePostIds = const {},
                  limit = 16,
                  cancelToken,
                }) => completer.future,
                onOpenSuggestion: (list, index) {
                  openedList = list;
                  openedIndex = index;
                },
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('Suggested for you'), findsOneWidget);
        expect(find.byKey(const ValueKey('post_suggestions_loading')), findsOneWidget);
        expect(find.byKey(const ValueKey('post_suggestion_skeleton_0')), findsOneWidget);

        completer.complete(suggestions);
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('post_suggestions_loading')), findsNothing);
        final listFinder = find.byKey(const ValueKey('post_suggestions_list'));
        expect(listFinder, findsOneWidget);

        final listView = tester.widget<ListView>(listFinder);
        expect(listView.scrollDirection, Axis.horizontal);

        // Verify rating badges, media pills, and score/fav counts.
        expect(find.byType(AppRatingBadge), findsNWidgets(3));
        expect(find.text('GIF'), findsOneWidget);
        expect(find.text('VID'), findsOneWidget);
        expect(find.text('312'), findsOneWidget);
        expect(find.text('95'), findsOneWidget);
        expect(find.text('54'), findsOneWidget);
        expect(find.text('21'), findsOneWidget);

        // Tap the second suggestion card.
        await tester.tap(find.byKey(const ValueKey('post_suggestion_card_202')));
        await tester.pump();
        expect(openedList?.map((p) => p.id).toList(), [201, 202, 203]);
        expect(openedIndex, 1);
      },
    );

    testWidgets('refresh button reloads suggestions and invalidates FeedEngine cache', (
      tester,
    ) async {
      final account = _testAccount();
      final seed = _makePost(id: 100);
      var callCount = 0;

      final fakeEngine = _FakeFeedEngine(
        onFetchSuggestions: ({
          required account,
          required seedPost,
          seedDetail,
          excludePostIds = const {},
          limit = 16,
          cancelToken,
        }) async {
          callCount++;
          if (callCount == 1) {
            return [_makePost(id: 301, score: 11, favCount: 5)];
          }
          return [_makePost(id: 401, score: 99, favCount: 77)];
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: Scaffold(
            body: PostSuggestionsStrip(
              seedPost: seed,
              account: account,
              feedEngine: fakeEngine,
              onOpenSuggestion: (_, _) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('post_suggestion_card_301')), findsOneWidget);
      expect(callCount, 1);

      await tester.tap(find.byKey(const ValueKey('post_suggestions_refresh_button')));
      await tester.pumpAndSettle();

      expect(callCount, 2);
      expect(fakeEngine.invalidateCount, 1);
      expect(find.byKey(const ValueKey('post_suggestion_card_401')), findsOneWidget);
      expect(find.byKey(const ValueKey('post_suggestion_card_301')), findsNothing);
    });

    testWidgets('quietly hides when suggestions are empty', (tester) async {
      final account = _testAccount();
      final seed = _makePost(id: 100);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.light),
          home: Scaffold(
            body: PostSuggestionsStrip(
              seedPost: seed,
              account: account,
              suggestionsLoader: ({
                required account,
                required seedPost,
                seedDetail,
                excludePostIds = const {},
                limit = 16,
                cancelToken,
              }) async => const [],
              onOpenSuggestion: (_, _) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('post_suggestions_strip')), findsNothing);
      expect(find.text('Suggested for you'), findsNothing);
    });

    testWidgets('shows compact error banner and recovers on retry', (
      tester,
    ) async {
      final account = _testAccount();
      final seed = _makePost(id: 100);
      var shouldFail = true;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.light),
          home: Scaffold(
            body: PostSuggestionsStrip(
              seedPost: seed,
              account: account,
              suggestionsLoader: ({
                required account,
                required seedPost,
                seedDetail,
                excludePostIds = const {},
                limit = 16,
                cancelToken,
              }) async {
                if (shouldFail) {
                  throw const ApiException('Network unreachable');
                }
                return [_makePost(id: 501, score: 88, favCount: 33)];
              },
              onOpenSuggestion: (_, _) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('post_suggestions_error')), findsOneWidget);
      expect(find.text('Could not load suggestions.'), findsOneWidget);

      shouldFail = false;
      await tester.tap(find.byKey(const ValueKey('post_suggestions_retry_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('post_suggestions_error')), findsNothing);
      expect(find.byKey(const ValueKey('post_suggestion_card_501')), findsOneWidget);
    });

    testWidgets(
      'caches results per post id for instant swipe-back and cancels stale in-flight fetches on swipe',
      (tester) async {
        final account = _testAccount();
        final postA = _makePost(id: 10);
        final postB = _makePost(id: 20);
        final sharedCache = PostSuggestionsCache();

        var fetchCountA = 0;
        CancelToken? postBToken;
        final postBCompleter = Completer<List<PostSummary>>();

        Widget buildStrip({required PostSummary seed, required bool isActive}) {
          return MaterialApp(
            theme: buildAppTheme(brightness: Brightness.light),
            home: Scaffold(
              body: PostSuggestionsStrip(
                seedPost: seed,
                account: account,
                isActive: isActive,
                cache: sharedCache,
                suggestionsLoader: ({
                  required account,
                  required seedPost,
                  seedDetail,
                  excludePostIds = const {},
                  limit = 16,
                  cancelToken,
                }) {
                  if (seedPost.id == postA.id) {
                    fetchCountA++;
                    return Future.value([_makePost(id: 111)]);
                  }
                  postBToken = cancelToken;
                  return postBCompleter.future;
                },
                onOpenSuggestion: (_, _) {},
              ),
            ),
          );
        }

        // Load Post A.
        await tester.pumpWidget(buildStrip(seed: postA, isActive: true));
        await tester.pumpAndSettle();
        expect(fetchCountA, 1);
        expect(find.byKey(const ValueKey('post_suggestion_card_111')), findsOneWidget);

        // Swipe to Post B (request stays in flight).
        await tester.pumpWidget(buildStrip(seed: postB, isActive: true));
        await tester.pump();
        expect(postBToken, isNotNull);
        expect(postBToken!.isCancelled, isFalse);

        // Mark Post B inactive (simulating swipe away before completion).
        await tester.pumpWidget(buildStrip(seed: postB, isActive: false));
        await tester.pump();
        expect(postBToken!.isCancelled, isTrue);

        // Swipe back to Post A: instant cache hit, zero extra network calls!
        await tester.pumpWidget(buildStrip(seed: postA, isActive: true));
        await tester.pump();
        expect(fetchCountA, 1);
        expect(find.byKey(const ValueKey('post_suggestion_card_111')), findsOneWidget);
      },
    );

    testWidgets(
      'retries once when seedDetail arrives after an empty pre-detail fetch',
      (tester) async {
        final account = _testAccount();
        final seed = _makePost(id: 77);
        var calls = 0;

        Widget buildStrip(PostDetail? detail) {
          return MaterialApp(
            theme: buildAppTheme(brightness: Brightness.light),
            home: Scaffold(
              body: PostSuggestionsStrip(
                seedPost: seed,
                seedDetail: detail,
                account: account,
                suggestionsLoader: ({
                  required account,
                  required seedPost,
                  seedDetail,
                  excludePostIds = const {},
                  limit = 16,
                  cancelToken,
                }) async {
                  calls++;
                  if (seedDetail == null) return const [];
                  return [_makePost(id: 770)];
                },
                onOpenSuggestion: (_, _) {},
              ),
            ),
          );
        }

        await tester.pumpWidget(buildStrip(null));
        await tester.pumpAndSettle();
        expect(calls, 1);
        expect(find.byKey(const ValueKey('post_suggestions_strip')), findsNothing);

        await tester.pumpWidget(buildStrip(_makeDetail(77)));
        await tester.pumpAndSettle();
        expect(calls, 2);
        expect(find.byKey(const ValueKey('post_suggestion_card_770')), findsOneWidget);
      },
    );

    testWidgets(
      'zero overflow across {light, dark, amoled} x 320dp x 2.0x text scale',
      (tester) async {
        final account = _testAccount();
        final seed = _makePost(id: 900);
        final suggestions = [
          _makePost(
            id: 901,
            fileExt: 'webm',
            rating: 'q',
            score: 12345,
            favCount: 67890,
            isFavorited: true,
          ),
          _makePost(
            id: 902,
            fileExt: 'gif',
            rating: 'e',
            score: -999,
            favCount: 4321,
          ),
          _makePost(
            id: 903,
            fileExt: 'png',
            rating: 's',
            score: 500,
            favCount: 250,
          ),
        ];

        final themes = <String, ThemeData>{
          'light': buildAppTheme(brightness: Brightness.light),
          'dark': buildAppTheme(brightness: Brightness.dark),
          'amoled': buildAppTheme(
            brightness: Brightness.dark,
            useAmoledDark: true,
          ),
        };

        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(320, 568);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        for (final entry in themes.entries) {
          // 1. Loaded state
          await tester.pumpWidget(
            MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                textScaler: TextScaler.linear(2.0),
              ),
              child: MaterialApp(
                theme: entry.value,
                home: Scaffold(
                  body: SingleChildScrollView(
                    child: PostSuggestionsStrip(
                      seedPost: seed,
                      account: account,
                      suggestionsLoader: ({
                        required account,
                        required seedPost,
                        seedDetail,
                        excludePostIds = const {},
                        limit = 16,
                        cancelToken,
                      }) async => suggestions,
                      onOpenSuggestion: (_, _) {},
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: 'Loaded strip overflowed in ${entry.key} @ 320dp 2.0x',
          );
          expect(find.byKey(const ValueKey('post_suggestion_card_901')), findsOneWidget);

          // 2. Loading skeleton state
          final pending = Completer<List<PostSummary>>();
          await tester.pumpWidget(
            MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                textScaler: TextScaler.linear(2.0),
              ),
              child: MaterialApp(
                theme: entry.value,
                home: Scaffold(
                  body: SingleChildScrollView(
                    child: PostSuggestionsStrip(
                      seedPost: _makePost(id: 950),
                      account: account,
                      suggestionsLoader: ({
                        required account,
                        required seedPost,
                        seedDetail,
                        excludePostIds = const {},
                        limit = 16,
                        cancelToken,
                      }) => pending.future,
                      onOpenSuggestion: (_, _) {},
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
            reason: 'Loading strip overflowed in ${entry.key} @ 320dp 2.0x',
          );

          // 3. Error state
          await tester.pumpWidget(
            MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                textScaler: TextScaler.linear(2.0),
              ),
              child: MaterialApp(
                theme: entry.value,
                home: Scaffold(
                  body: SingleChildScrollView(
                    child: PostSuggestionsStrip(
                      seedPost: _makePost(id: 960),
                      account: account,
                      suggestionsLoader: ({
                        required account,
                        required seedPost,
                        seedDetail,
                        excludePostIds = const {},
                        limit = 16,
                        cancelToken,
                      }) async => throw const ApiException('Offline'),
                      onOpenSuggestion: (_, _) {},
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: 'Error strip overflowed in ${entry.key} @ 320dp 2.0x',
          );
        }
      },
    );
  });

  group('PostViewerScreen integration', () {
    Future<({
      AccountRepository accounts,
      SettingsRepository settings,
      E621ApiClient apiClient,
    })> createDependencies() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      await accounts.load();
      await accounts.saveAndActivate(host: 'https://e926.net');
      final settings = SettingsRepository(prefs);
      await settings.load();
      final dio = Dio()..httpClientAdapter = _StubPostHttpAdapter();
      final apiClient = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      return (accounts: accounts, settings: settings, apiClient: apiClient);
    }

    testWidgets(
      'renders PostSuggestionsStrip at bottom of compact PostViewerScreen and tapping opens suggestion list propagating feedEngine',
      (tester) async {
        final deps = await createDependencies();
        final seed = _makePost(id: 1000, preloadedDetail: _makeDetail(1000));
        final suggestions = [
          _makePost(id: 2001, preloadedDetail: _makeDetail(2001)),
          _makePost(id: 2002, preloadedDetail: _makeDetail(2002)),
          _makePost(id: 2003, preloadedDetail: _makeDetail(2003)),
        ];

        final fakeEngine = _FakeFeedEngine(
          onFetchSuggestions: ({
            required account,
            required seedPost,
            seedDetail,
            excludePostIds = const {},
            limit = 16,
            cancelToken,
          }) async {
            if (seedPost.id == 1000) return suggestions;
            return [_makePost(id: 3001, preloadedDetail: _makeDetail(3001))];
          },
        );

        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: PostViewerScreen(
              posts: [seed],
              initialIndex: 0,
              accountRepository: deps.accounts,
              settingsRepository: deps.settings,
              apiClient: deps.apiClient,
              feedEngine: fakeEngine,
              enableSuggestionsStrip: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final scrollFinder = find.byKey(const ValueKey('post_viewer_phone_layout'));
        expect(scrollFinder, findsOneWidget);

        // Scroll to the very bottom of the details column to reveal PostSuggestionsStrip.
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('post_suggestions_strip')),
          400,
          scrollable: find.descendant(
            of: scrollFinder,
            matching: find.byType(Scrollable),
          ).first,
        );
        await tester.pumpAndSettle();

        expect(find.text('Suggested for you'), findsOneWidget);
        final cardFinder = find.byKey(const ValueKey('post_suggestion_card_2002'));
        expect(cardFinder, findsOneWidget);

        await tester.ensureVisible(cardFinder);
        await tester.pumpAndSettle();
        await tester.tap(cardFinder);
        await tester.pumpAndSettle();

        // A new PostViewerScreen should be pushed with the suggestions list
        // starting at index 1 (post 2002) and feedEngine propagated.
        expect(
          find.byType(PostViewerScreen, skipOffstage: false),
          findsNWidgets(2),
        );
        final pushedViewer = tester.widget<PostViewerScreen>(
          find.byType(PostViewerScreen),
        );
        expect(pushedViewer.posts.map((p) => p.id).toList(), [2001, 2002, 2003]);
        expect(pushedViewer.initialIndex, 1);
        expect(identical(pushedViewer.feedEngine, fakeEngine), isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'renders PostSuggestionsStrip cleanly at bottom of wide two-pane PostViewerScreen',
      (tester) async {
        final deps = await createDependencies();
        final seed = _makePost(id: 1100, preloadedDetail: _makeDetail(1100));
        final suggestions = [
          _makePost(id: 2101, fileExt: 'gif', preloadedDetail: _makeDetail(2101)),
          _makePost(id: 2102, fileExt: 'webm', preloadedDetail: _makeDetail(2102)),
        ];

        final fakeEngine = _FakeFeedEngine(
          onFetchSuggestions: ({
            required account,
            required seedPost,
            seedDetail,
            excludePostIds = const {},
            limit = 16,
            cancelToken,
          }) async => suggestions,
        );

        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1024, 800);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(
              brightness: Brightness.dark,
              useAmoledDark: true,
            ),
            home: PostViewerScreen(
              posts: [seed],
              initialIndex: 0,
              accountRepository: deps.accounts,
              settingsRepository: deps.settings,
              apiClient: deps.apiClient,
              feedEngine: fakeEngine,
              enableSuggestionsStrip: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('post_viewer_wide_layout')), findsOneWidget);

        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('post_suggestions_strip')),
          400,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.pumpAndSettle();

        expect(find.text('Suggested for you'), findsOneWidget);
        expect(find.byKey(const ValueKey('post_suggestion_card_2101')), findsOneWidget);
        expect(find.byKey(const ValueKey('post_suggestion_card_2102')), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
