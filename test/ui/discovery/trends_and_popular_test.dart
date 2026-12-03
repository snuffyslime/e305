import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/discovery/trends_and_popular_api.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/discovery/popular_archive_screen.dart';
import 'package:e305/ui/discovery/search_trends_screen.dart';
import 'package:e305/ui/discovery/tag_trend_chart_sheet.dart';
import 'package:e305/ui/listings/listing_scaffold_widgets.dart';
import 'package:e305/ui/post_viewer/tag_category_colors.dart';
import 'package:e305/ui/search/justified_post_grid.dart';
import 'package:e305/ui/search/post_grid_tile.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/bottom_chrome.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _extendedPostJson({
  required int id,
  required int score,
  required int favCount,
  int width = 1200,
  int height = 900,
  String ext = 'png',
}) {
  return {
    'id': id,
    'created_at': '2026-11-22T00:00:00.000Z',
    'updated_at': '2026-11-22T00:00:00.000Z',
    'change_seq': 1,
    'files': {
      'meta': {
        'md5': 'md5_$id',
        'ext': ext,
        'size': 204800,
        'duration': null,
        'has_sample': false,
      },
      'original': {
        'width': width,
        'height': height,
        'url': 'https://static1.e621.net/data/$id.$ext',
      },
      'preview': {
        'width': 150,
        'height': 112,
        'jpg': 'https://static1.e621.net/data/preview/$id.jpg',
        'webp': null,
      },
      'sample': {'width': width, 'height': height, 'jpg': null, 'webp': null},
    },
    'uploader_id': 10,
    'uploader_name': 'uploader',
    'approver_id': 2,
    'stats': {
      'score': {'up': score, 'down': 0, 'total': score},
      'fav_count': favCount,
      'is_favorited': false,
      'vote': 0,
      'comment_count': 3,
      'hotness': 99.5,
    },
    'flags': {
      'pending': false,
      'flagged': false,
      'note_locked': false,
      'status_locked': false,
      'rating_locked': false,
      'deleted': false,
    },
    'has': {
      'parent': false,
      'children': false,
      'active_children': false,
      'notes': false,
      'sample': false,
    },
    'relationships': {'parent_id': null, 'children': <int>[]},
    'pools': <int>[],
    'rating': 's',
    'locked_tags': <String>[],
    'sources': <String>[],
    'description': 'Popular post #$id',
    'tags': {
      'general': ['solo', 'smiling'],
      'artist': ['sample_artist'],
      'contributor': <String>[],
      'copyright': <String>[],
      'character': <String>[],
      'species': ['fox'],
      'invalid': <String>[],
      'meta': <String>[],
      'lore': <String>[],
    },
  };
}

class _MockDiscoveryAdapter implements HttpClientAdapter {
  final List<Uri> requestedUris = [];

  List<Map<String, dynamic>> Function(String? date, String? scale)?
  popularBuilder;
  Object? Function(String? tag)? trackedBuilder;
  List<Map<String, dynamic>> Function(String? day, String? page)? dailyBuilder;
  List<Map<String, dynamic>> Function(String? names)? tagsBuilder;
  List<Map<String, dynamic>>? risingOverride;

  final Map<String, Map<String, dynamic>> defaultTagCatalog = {
    'fox': {
      'id': 101,
      'name': 'fox',
      'category': 5, // species
      'post_count': 420000,
      'is_locked': false,
    },
    'wolf': {
      'id': 102,
      'name': 'wolf',
      'category': 5, // species
      'post_count': 310000,
      'is_locked': false,
    },
    'dragon': {
      'id': 103,
      'name': 'dragon',
      'category': 5, // species
      'post_count': 250000,
      'is_locked': false,
    },
    'dividebyezer0': {
      'id': 104,
      'name': 'dividebyezer0',
      'category': 1, // artist
      'post_count': 185,
      'is_locked': false,
    },
  };

  final List<Map<String, dynamic>> defaultRising = [
    {
      'name': 'red_fox',
      'pretty_name': 'Red Fox',
      'post_count': 18420,
      'category': 5, // species
    },
    {
      'name': 'starlight_artist',
      'pretty_name': 'Starlight Artist',
      'post_count': 620,
      'category': 1, // artist
    },
  ];

  final List<Map<String, dynamic>> defaultDaily = [
    {'tag': 'fox', 'count': 4200, 'day': '2026-11-22'},
    {'tag': 'wolf', 'count': 2100, 'day': '2026-11-22'},
    {'tag': 'dragon', 'count': 1050, 'day': '2026-11-22'},
  ];

  final Map<String, dynamic> defaultTracked = {
    'fox': [
      {'day': '2026-11-18T00:00:00.000Z', 'count': 1200},
      {'day': '2026-11-22T00:00:00.000Z', 'count': 1800},
      {'day': '2026-11-20T00:00:00.000Z', 'count': 3000},
      {'day': '2026-11-19T00:00:00.000Z', 'count': 1500},
      {'day': '2026-11-21T00:00:00.000Z', 'count': 2500},
    ],
  };

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requestedUris.add(options.uri);
    final path = options.uri.path;
    final qp = options.uri.queryParameters;

    Object body = const <Object>[];

    if (path.endsWith('/popular.json')) {
      final date = qp['date'];
      final scale = qp['scale'];
      body =
          popularBuilder?.call(date, scale) ??
          [
            _extendedPostJson(
              id: scale == 'week'
                  ? 2001
                  : scale == 'month'
                  ? 3001
                  : 1001,
              score: 512,
              favCount: 840,
            ),
            _extendedPostJson(
              id: scale == 'week'
                  ? 2002
                  : scale == 'month'
                  ? 3002
                  : 1002,
              score: 388,
              favCount: 620,
              width: 900,
              height: 1200,
            ),
          ];
    } else if (path.endsWith('/search_trends/rising.json')) {
      body = risingOverride ?? defaultRising;
    } else if (path.endsWith('/search_trends/track.json')) {
      final tag = qp['tag'];
      if (trackedBuilder != null) {
        body = trackedBuilder!(tag) ?? const <Object>[];
      } else {
        body = {(tag ?? 'fox'): defaultTracked['fox']};
      }
    } else if (path.endsWith('/search_trends.json')) {
      body = dailyBuilder?.call(qp['day'], qp['page']) ?? defaultDaily;
    } else if (path.endsWith('/tags.json')) {
      final names = qp['search[name]'];
      if (tagsBuilder != null) {
        body = tagsBuilder!(names);
      } else {
        final requested = (names ?? '')
            .split(',')
            .map((e) => e.trim().toLowerCase())
            .where((e) => e.isNotEmpty);
        body = [
          for (final name in requested)
            if (defaultTagCatalog.containsKey(name)) defaultTagCatalog[name]!,
        ];
      }
    }

    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<
  ({
    AccountRepository accountRepo,
    SettingsRepository settingsRepo,
    E621ApiClient apiClient,
    TrendsAndPopularApi api,
    _MockDiscoveryAdapter adapter,
  })
>
_buildDeps({bool squareGridTiles = false}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final accountRepo = AccountRepository(prefs);
  await accountRepo.load();
  await accountRepo.saveAndActivate(host: 'https://e926.net');

  final settingsRepo = SettingsRepository(prefs);
  await settingsRepo.load();
  if (squareGridTiles) {
    await settingsRepo.setSquareGridTiles(true);
  }

  final adapter = _MockDiscoveryAdapter();
  final dio = Dio()..httpClientAdapter = adapter;
  final apiClient = E621ApiClient(
    dio: dio,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
  );
  final api = TrendsAndPopularApi(apiClient);

  return (
    accountRepo: accountRepo,
    settingsRepo: settingsRepo,
    apiClient: apiClient,
    api: api,
    adapter: adapter,
  );
}

void main() {
  group('TrendsAndPopularApi unit tests', () {
    test('fetchPopularPosts requests /popular.json with date, scale & extended mode', () async {
      final deps = await _buildDeps();
      final account = deps.accountRepo.activeAccount!;

      final posts = await deps.api.fetchPopularPosts(
        account: account,
        date: DateTime(2026, 11, 20),
        scale: PopularScale.week,
      );

      expect(posts, hasLength(2));
      expect(posts.first.id, 2001);
      expect(posts.first.score, 512);
      expect(posts.first.favCount, 840);
      expect(posts.first.preloadedDetail, isNotNull);

      final uri = deps.adapter.requestedUris.single;
      expect(uri.path, '/popular.json');
      expect(uri.queryParameters['date'], '2026-11-20');
      expect(uri.queryParameters['scale'], 'week');
      expect(uri.queryParameters['mode'], 'extended');
    });

    test('fetchDailySearchTrends requests /search_trends.json with day, page & limit', () async {
      final deps = await _buildDeps();
      final account = deps.accountRepo.activeAccount!;

      final trends = await deps.api.fetchDailySearchTrends(
        account: account,
        day: DateTime(2026, 11, 19),
        page: 2,
        limit: 25,
      );

      expect(trends, hasLength(3));
      expect(trends.first.tag, 'fox');
      expect(trends.first.count, 4200);
      expect(trends.first.dayString, '2026-11-22');

      final uri = deps.adapter.requestedUris.single;
      expect(uri.path, '/search_trends.json');
      expect(uri.queryParameters['day'], '2026-11-19');
      expect(uri.queryParameters['page'], '2');
      expect(uri.queryParameters['limit'], '25');
    });

    test(
      'fetchRisingSearchTrends parses category-colored rising entries',
      () async {
        final deps = await _buildDeps();
        final account = deps.accountRepo.activeAccount!;

        final rising = await deps.api.fetchRisingSearchTrends(account: account);

        expect(rising, hasLength(2));
        expect(rising[0].name, 'red_fox');
        expect(rising[0].prettyName, 'Red Fox');
        expect(rising[0].postCount, 18420);
        expect(rising[0].category, 5);
        expect(rising[0].tagCategory, PostTagCategory.species);
        expect(rising[0].formattedPostCount, '18.4K');

        expect(rising[1].tagCategory, PostTagCategory.artist);
        expect(
          deps.adapter.requestedUris.single.path,
          '/search_trends/rising.json',
        );
      },
    );

    test('fetchTrackedSearchTrend parses keyed map, bare list & date map sorted ascending', () async {
      final deps = await _buildDeps();
      final account = deps.accountRepo.activeAccount!;

      // 1. Keyed map response (standard e621 object shape)
      final points = await deps.api.fetchTrackedSearchTrend(
        account: account,
        tag: 'fox',
      );
      expect(points, hasLength(5));
      expect(points.map((p) => p.dayString).toList(), [
        '2026-11-18',
        '2026-11-19',
        '2026-11-20',
        '2026-11-21',
        '2026-11-22',
      ]);
      expect(points[2].count, 3000);

      // 2. Bare list response
      deps.adapter.trackedBuilder = (_) => [
        {'day': '2026-11-21', 'count': 90},
        {'day': '2026-11-20', 'count': 45},
      ];
      final listPoints = await deps.api.fetchTrackedSearchTrend(
        account: account,
        tag: 'wolf',
      );
      expect(listPoints.map((p) => p.count).toList(), [45, 90]);

      // 3. Date -> count dictionary response
      deps.adapter.trackedBuilder = (_) => {
        '2026-11-22': 300,
        '2026-11-20': 100,
      };
      final mapPoints = await deps.api.fetchTrackedSearchTrend(
        account: account,
        tag: 'dragon',
      );
      expect(mapPoints.map((p) => p.dayString).toList(), [
        '2026-11-20',
        '2026-11-22',
      ]);
      expect(mapPoints.map((p) => p.count).toList(), [100, 300]);
    });
  });

  group('PopularArchiveScreen widget tests', () {
    testWidgets(
      'switches Day/Week/Month scales, steps dates, resets Today, and opens posts',
      (tester) async {
        final deps = await _buildDeps(squareGridTiles: true);
        final fixedToday = DateTime(2026, 11, 22);

        PostSummary? openedPost;
        List<PostSummary>? openedAllPosts;

        await tester.pumpWidget(
          MaterialApp(
            home: PopularArchiveScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.apiClient,
              settingsRepository: deps.settingsRepo,
              initialDate: fixedToday,
              todayProvider: () => fixedToday,
              onOpenPost: (post, allPosts) {
                openedPost = post;
                openedAllPosts = allPosts;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Verify initial Day posts rendered in SliverJustifiedPostGrid with square tiles.
        final grid = tester.widget<SliverJustifiedPostGrid>(
          find.byType(SliverJustifiedPostGrid),
        );
        expect(grid.forceSquare, isTrue);
        expect(find.byType(PostGridTile), findsNWidgets(2));
        expect(find.text('Today · Nov 22, 2026'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('popular_today_button')),
          findsNothing,
        );
        expect(find.byType(ListingFloatingBottomActions), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.byType(IconButton),
          ),
          findsNothing,
        );

        // Tap a post tile -> onOpenPost invoked with post and full list.
        await tester.tap(find.byKey(const ValueKey('popular_post_tile_1001')));
        await tester.pump();
        expect(openedPost?.id, 1001);
        expect(openedAllPosts?.map((p) => p.id).toList(), [1001, 1002]);

        // Step backward 1 day -> requests 2026-11-21 and reveals Today reset button.
        await tester.tap(find.byKey(const ValueKey('popular_date_prev')));
        await tester.pumpAndSettle();
        expect(find.text('Nov 21, 2026'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('popular_today_button')),
          findsOneWidget,
        );
        // Tap Previous Day -> requests 2026-11-21.
        Uri lastPopularUri() => deps.adapter.requestedUris
            .where((u) => u.path == '/popular.json')
            .last;

        expect(lastPopularUri().queryParameters['date'], '2026-11-21');

        // Tap Today quick reset -> returns to 2026-11-22 (served immediately from cache).
        await tester.tap(find.byKey(const ValueKey('popular_today_button')));
        await tester.pumpAndSettle();
        expect(find.text('Today · Nov 22, 2026'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('popular_post_tile_1001')),
          findsOneWidget,
        );

        // Switch to Week scale.
        await tester.tap(find.text('Week'));
        await tester.pumpAndSettle();
        expect(lastPopularUri().queryParameters['scale'], 'week');
        expect(
          find.byKey(const ValueKey('popular_post_tile_2001')),
          findsOneWidget,
        );

        // Switch to Month scale.
        await tester.tap(find.text('Month'));
        await tester.pumpAndSettle();
        expect(lastPopularUri().queryParameters['scale'], 'month');
        expect(find.text('November 2026'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('popular_post_tile_3001')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'date selector pill supports horizontal swipe left/right and respects bounds',
      (tester) async {
        final deps = await _buildDeps();
        final fixedToday = DateTime(2026, 11, 22);

        Uri lastPopularUri() => deps.adapter.requestedUris
            .where((u) => u.path == '/popular.json')
            .last;

        await tester.pumpWidget(
          MaterialApp(
            home: PopularArchiveScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.apiClient,
              settingsRepository: deps.settingsRepo,
              initialDate: fixedToday,
              todayProvider: () => fixedToday,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Today · Nov 22, 2026'), findsOneWidget);
        final datePickerButton = find.byKey(
          const ValueKey('popular_date_picker_button'),
        );

        // Already at Today: swipe right-to-left (next) must not advance past Today.
        await tester.drag(datePickerButton, const Offset(-80, 0));
        await tester.pumpAndSettle();
        expect(find.text('Today · Nov 22, 2026'), findsOneWidget);

        // Swipe left-to-right (previous, matching AppPagerPill) -> steps back 1 day.
        await tester.drag(datePickerButton, const Offset(80, 0));
        await tester.pumpAndSettle();
        expect(find.text('Nov 21, 2026'), findsOneWidget);
        expect(lastPopularUri().queryParameters['date'], '2026-11-21');

        // Swipe left-to-right again -> steps back to Nov 20.
        await tester.drag(datePickerButton, const Offset(80, 0));
        await tester.pumpAndSettle();
        expect(find.text('Nov 20, 2026'), findsOneWidget);
        expect(lastPopularUri().queryParameters['date'], '2026-11-20');

        // Swipe right-to-left (next, matching AppPagerPill) -> steps forward to Nov 21.
        await tester.drag(datePickerButton, const Offset(-80, 0));
        await tester.pumpAndSettle();
        expect(find.text('Nov 21, 2026'), findsOneWidget);

        // Swipe right-to-left again -> returns to Today (Nov 22).
        await tester.drag(datePickerButton, const Offset(-80, 0));
        await tester.pumpAndSettle();
        expect(find.text('Today · Nov 22, 2026'), findsOneWidget);

        // Boundary check at earliest archive date (2007-02-01): swipe left-to-right is a no-op.
        await tester.pumpWidget(
          MaterialApp(
            home: PopularArchiveScreen(
              key: const ValueKey('popular_earliest_date'),
              accountRepository: deps.accountRepo,
              apiClient: deps.apiClient,
              settingsRepository: deps.settingsRepo,
              initialDate: DateTime(2007, 2, 1),
              todayProvider: () => fixedToday,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Feb 1, 2007'), findsOneWidget);

        await tester.drag(datePickerButton, const Offset(80, 0));
        await tester.pumpAndSettle();
        expect(find.text('Feb 1, 2007'), findsOneWidget);
      },
    );
  });

  group('SearchTrendsScreen widget tests', () {
    testWidgets(
      'Rising Now tab has no search icon, taps card to search, toggles Follow & Unfollow, and opens Trend Chart',
      (tester) async {
        final deps = await _buildDeps();
        final fixedToday = DateTime(2026, 11, 22);
        final searchedTags = <String>[];
        final followedCalls = <String>[];
        final unfollowedCalls = <String>[];
        final followedSet = <String>{'starlight_artist'};

        await tester.pumpWidget(
          MaterialApp(
            home: SearchTrendsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.apiClient,
              initialDate: fixedToday,
              todayProvider: () => fixedToday,
              onSearchTag: searchedTags.add,
              isTagFollowed: followedSet.contains,
              onFollowTag: (tag) async {
                followedCalls.add(tag);
                followedSet.add(tag);
              },
              onUnfollowTag: (tag) async {
                unfollowedCalls.add(tag);
                followedSet.remove(tag);
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Rising cards show prettyName, category label, and post count.
        expect(find.text('Red Fox'), findsOneWidget);
        expect(find.text('Species'), findsOneWidget);
        expect(find.text('18.4K posts'), findsOneWidget);
        expect(find.text('Starlight Artist'), findsOneWidget);
        expect(find.text('Artist'), findsOneWidget);
        expect(find.byType(ListingBottomSearchDock), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.byType(IconButton),
          ),
          findsNothing,
        );

        // No magnifying glass search icon anywhere on Search Trends cards.
        expect(find.byIcon(Icons.search_rounded), findsNothing);
        expect(
          find.byKey(const ValueKey('rising_trend_search_red_fox')),
          findsNothing,
        );

        // Tapping the card itself opens search for that tag.
        await tester.tap(
          find.byKey(const ValueKey('rising_trend_card_red_fox')),
        );
        await tester.pump();
        expect(searchedTags, ['red_fox']);

        // Follow an unfollowed tag -> icon switches to bookmark_added_rounded.
        final redFoxFollow = find.byKey(
          const ValueKey('rising_trend_follow_red_fox'),
        );
        expect(
          find.descendant(
            of: redFoxFollow,
            matching: find.byIcon(Icons.bookmark_add_outlined),
          ),
          findsOneWidget,
        );
        await tester.tap(redFoxFollow);
        await tester.pumpAndSettle();
        expect(followedCalls, ['red_fox']);
        expect(
          find.descendant(
            of: redFoxFollow,
            matching: find.byIcon(Icons.bookmark_added_rounded),
          ),
          findsOneWidget,
        );

        // Tapping again unfollows the tag -> calls onUnfollowTag and switches icon back.
        await tester.tap(redFoxFollow);
        await tester.pumpAndSettle();
        expect(unfollowedCalls, ['red_fox']);
        expect(
          find.descendant(
            of: redFoxFollow,
            matching: find.byIcon(Icons.bookmark_add_outlined),
          ),
          findsOneWidget,
        );

        // Tapping an initially-followed tag unfollows it immediately.
        final artistFollow = find.byKey(
          const ValueKey('rising_trend_follow_starlight_artist'),
        );
        expect(
          find.descendant(
            of: artistFollow,
            matching: find.byIcon(Icons.bookmark_added_rounded),
          ),
          findsOneWidget,
        );
        await tester.tap(artistFollow);
        await tester.pumpAndSettle();
        expect(unfollowedCalls, ['red_fox', 'starlight_artist']);
        expect(
          find.descendant(
            of: artistFollow,
            matching: find.byIcon(Icons.bookmark_add_outlined),
          ),
          findsOneWidget,
        );

        // Tap Trend Chart icon -> opens showTagTrendChartSheet with sparkline & CTA.
        await tester.tap(
          find.byKey(const ValueKey('rising_trend_chart_red_fox')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('tag_trend_sparkline_paint')),
          findsOneWidget,
        );
        expect(find.text('Search this tag'), findsOneWidget);
      },
    );

    testWidgets(
      'Follow toggle falls back to onFollowTag when onUnfollowTag is omitted',
      (tester) async {
        final deps = await _buildDeps();
        final fixedToday = DateTime(2026, 11, 22);
        final toggledTags = <String>[];

        await tester.pumpWidget(
          MaterialApp(
            home: SearchTrendsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.apiClient,
              initialDate: fixedToday,
              todayProvider: () => fixedToday,
              isTagFollowed: (tag) => tag == 'red_fox',
              onFollowTag: (tag) async => toggledTags.add(tag),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final redFoxFollow = find.byKey(
          const ValueKey('rising_trend_follow_red_fox'),
        );
        expect(
          find.descendant(
            of: redFoxFollow,
            matching: find.byIcon(Icons.bookmark_added_rounded),
          ),
          findsOneWidget,
        );

        await tester.tap(redFoxFollow);
        await tester.pumpAndSettle();
        expect(toggledTags, ['red_fox']);
        expect(
          find.descendant(
            of: redFoxFollow,
            matching: find.byIcon(Icons.bookmark_add_outlined),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Daily Top Searches resolves category colors, unifies cards with follow toggle, supports swipeable date pill & swipeable AppPagerPill',
      (tester) async {
        final deps = await _buildDeps();
        final fixedToday = DateTime(2026, 11, 22);
        final searchedTags = <String>[];
        final followedCalls = <String>[];
        final unfollowedCalls = <String>[];
        final followedSet = <String>{};

        deps.adapter.dailyBuilder = (day, page) {
          if (page == '2') {
            return [
              {
                'tag': 'dividebyezer0',
                'count': 900,
                'day': day ?? '2026-11-22',
              },
            ];
          }
          return [
            {'tag': 'fox', 'count': 4200, 'day': day ?? '2026-11-22'},
            {'tag': 'wolf', 'count': 2100, 'day': day ?? '2026-11-22'},
            {'tag': 'dragon', 'count': 1050, 'day': day ?? '2026-11-22'},
            for (var i = 4; i <= 50; i++)
              {
                'tag': 'extra_tag_$i',
                'count': 1000 - i,
                'day': day ?? '2026-11-22',
              },
          ];
        };

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark)
                .copyWith(platform: TargetPlatform.linux),
            home: SearchTrendsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.apiClient,
              initialDate: fixedToday,
              todayProvider: () => fixedToday,
              onSearchTag: searchedTags.add,
              isTagFollowed: followedSet.contains,
              onFollowTag: (tag) async {
                followedCalls.add(tag);
                followedSet.add(tag);
              },
              onUnfollowTag: (tag) async {
                unfollowedCalls.add(tag);
                followedSet.remove(tag);
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Switch to Daily Top Searches tab.
        await tester.tap(find.byKey(const ValueKey('trends_tab_daily')));
        await tester.pumpAndSettle();

        expect(find.text('2026-11-22'), findsOneWidget);
        expect(find.text('4,200 searches'), findsOneWidget);
        expect(find.text('2,100 searches'), findsOneWidget);
        expect(find.text('1,050 searches'), findsOneWidget);

        // No magnifying glass search icon on Daily cards.
        expect(find.byIcon(Icons.search_rounded), findsNothing);

        // Category metadata resolved via /tags.json batch lookup -> Species pill & species color applied.
        expect(
          deps.adapter.requestedUris.where((u) => u.path == '/tags.json'),
          hasLength(1),
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('daily_trend_row_fox')),
            matching: find.text('Species'),
          ),
          findsOneWidget,
        );
        final foxTitle = tester.widget<Text>(
          find.descendant(
            of: find.byKey(const ValueKey('daily_trend_row_fox')),
            matching: find.text('fox'),
          ),
        );
        expect(
          foxTitle.style?.color,
          tagCategoryColor(PostTagCategory.species, Brightness.dark),
        );

        // Verify proportional volume bars relative to #1 tag (4200 -> 1.0, 2100 -> 0.5, 1050 -> 0.25).
        final foxBar = tester.widget<FractionallySizedBox>(
          find.byKey(const ValueKey('daily_trend_bar_fox')),
        );
        final wolfBar = tester.widget<FractionallySizedBox>(
          find.byKey(const ValueKey('daily_trend_bar_wolf')),
        );
        final dragonBar = tester.widget<FractionallySizedBox>(
          find.byKey(const ValueKey('daily_trend_bar_dragon')),
        );
        expect(foxBar.widthFactor, closeTo(1.0, 0.001));
        expect(wolfBar.widthFactor, closeTo(0.5, 0.001));
        expect(dragonBar.widthFactor, closeTo(0.25, 0.001));

        // Follow & Unfollow button works on Daily Top Searches cards.
        final dailyFollowFox = find.byKey(
          const ValueKey('daily_trend_follow_fox'),
        );
        expect(dailyFollowFox, findsOneWidget);
        await tester.tap(dailyFollowFox);
        await tester.pumpAndSettle();
        expect(followedCalls, ['fox']);
        expect(
          find.descendant(
            of: dailyFollowFox,
            matching: find.byIcon(Icons.bookmark_added_rounded),
          ),
          findsOneWidget,
        );
        await tester.tap(dailyFollowFox);
        await tester.pumpAndSettle();
        expect(unfollowedCalls, ['fox']);
        expect(
          find.descendant(
            of: dailyFollowFox,
            matching: find.byIcon(Icons.bookmark_add_outlined),
          ),
          findsOneWidget,
        );

        // Tap a ranked row -> calls onSearchTag.
        await tester.tap(find.byKey(const ValueKey('daily_trend_row_wolf')));
        await tester.pump();
        expect(searchedTags, ['wolf']);

        // Date pill uses AppBottomPill with NO dark rectangular surfaceContainerLow wrapper behind it.
        final datePill = find.byKey(const ValueKey('daily_trends_date_pill'));
        expect(datePill, findsOneWidget);
        expect(
          find.descendant(of: datePill, matching: find.byType(AppBottomPill)),
          findsOneWidget,
        );
        final darkTheme = buildAppTheme(brightness: Brightness.dark);
        final darkWrapper = find.ancestor(
          of: datePill,
          matching: find.byWidgetPredicate(
            (w) =>
                w is Container &&
                w.decoration is BoxDecoration &&
                (w.decoration! as BoxDecoration).color ==
                    darkTheme.colorScheme.surfaceContainerLow,
          ),
        );
        expect(darkWrapper, findsNothing);

        // Swipe date pill left-to-right -> steps backward 1 day (2026-11-21) without re-fetching cached tags.
        await tester.drag(datePill, const Offset(80, 0));
        await tester.pumpAndSettle();
        expect(find.text('2026-11-21'), findsOneWidget);
        final dailyUris = deps.adapter.requestedUris
            .where((u) => u.path == '/search_trends.json')
            .toList();
        expect(dailyUris.last.queryParameters['day'], '2026-11-21');
        // Cached tags were NOT re-fetched.
        expect(
          deps.adapter.requestedUris.where((u) => u.path == '/tags.json'),
          hasLength(1),
        );

        // Swipe date pill right-to-left -> steps forward back to Today (2026-11-22).
        await tester.drag(datePill, const Offset(-80, 0));
        await tester.pumpAndSettle();
        expect(find.text('2026-11-22'), findsOneWidget);

        // Swipe bottom AppPagerPill right-to-left -> advances to Page 2 and resolves Artist tag color!
        final pagerPill = find.byKey(const ValueKey('listing_pager_pill'));
        expect(find.byType(AppPagerPill), findsOneWidget);
        expect(find.text('Page 1'), findsOneWidget);
        await tester.drag(pagerPill, const Offset(-80, 0));
        await tester.pumpAndSettle();
        expect(find.text('Page 2'), findsOneWidget);
        expect(find.text('dividebyezer0'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('daily_trend_row_dividebyezer0')),
            matching: find.text('Artist'),
          ),
          findsOneWidget,
        );

        // Swipe AppPagerPill left-to-right -> returns to Page 1.
        await tester.drag(pagerPill, const Offset(80, 0));
        await tester.pumpAndSettle();
        expect(find.text('Page 1'), findsOneWidget);

        // Open chart sheet from daily row.
        await tester.tap(find.byKey(const ValueKey('daily_trend_chart_fox')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('tag_trend_sparkline_paint')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'horizontal drag on body does NOT switch tabs while tapping segmented pills does',
      (tester) async {
        final deps = await _buildDeps();
        final fixedToday = DateTime(2026, 11, 22);

        await tester.pumpWidget(
          MaterialApp(
            home: SearchTrendsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.apiClient,
              initialDate: fixedToday,
              todayProvider: () => fixedToday,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Red Fox'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('daily_trends_date_label')),
          findsNothing,
        );

        // Swiping horizontally across the body must NOT switch to Daily Top Searches.
        await tester.drag(find.byType(TabBarView), const Offset(-260, 0));
        await tester.pumpAndSettle();
        expect(find.text('Red Fox'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('daily_trends_date_label')),
          findsNothing,
        );

        // Tapping Daily Top Searches pill switches tabs.
        await tester.tap(find.byKey(const ValueKey('trends_tab_daily')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('daily_trends_date_label')),
          findsOneWidget,
        );

        // Swiping horizontally on Daily Top Searches must NOT switch back to Rising Now.
        await tester.drag(find.byType(TabBarView), const Offset(260, 0));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('daily_trends_date_label')),
          findsOneWidget,
        );

        // Tapping Rising Now pill switches back.
        await tester.tap(find.byKey(const ValueKey('trends_tab_rising')));
        await tester.pumpAndSettle();
        expect(find.text('Red Fox'), findsOneWidget);
      },
    );
  });

  group('showTagTrendChartSheet widget tests', () {
    testWidgets(
      'renders sparkline chart, peak/latest/average stats, date range, and Search CTA',
      (tester) async {
        final deps = await _buildDeps();
        final account = deps.accountRepo.activeAccount!;
        String? searchedTag;

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () => showTagTrendChartSheet(
                      context: context,
                      apiClient: deps.apiClient,
                      account: account,
                      tag: 'fox',
                      category: PostTagCategory.species,
                      prettyName: 'Fox',
                      onSearchTag: (tag) => searchedTag = tag,
                    ),
                    child: const Text('Open Chart'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Chart'));
        await tester.pumpAndSettle();

        // CustomPaint with TagTrendSparklinePainter rendered.
        final customPaint = tester.widget<CustomPaint>(
          find.byKey(const ValueKey('tag_trend_sparkline_paint')),
        );
        expect(customPaint.painter, isA<TagTrendSparklinePainter>());

        // Verify Peak (3,000), Latest (1,800), and Average ((1200+1500+3000+2500+1800)/5 = 2,000).
        expect(find.text('Peak'), findsOneWidget);
        expect(find.text('3,000'), findsOneWidget);
        expect(find.text('Latest'), findsOneWidget);
        expect(find.text('1,800'), findsOneWidget);
        expect(find.text('Average'), findsOneWidget);
        expect(find.text('2,000'), findsOneWidget);

        // Date range axis labels.
        expect(
          find.byKey(const ValueKey('tag_trend_axis_start')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('tag_trend_axis_end')),
          findsOneWidget,
        );

        // Tap "Search this tag" CTA -> closes sheet and invokes callback.
        await tester.tap(
          find.byKey(const ValueKey('tag_trend_chart_search_cta')),
        );
        await tester.pumpAndSettle();
        expect(searchedTag, 'fox');
        expect(
          find.byKey(const ValueKey('tag_trend_sparkline_paint')),
          findsNothing,
        );
      },
    );

    testWidgets('handles empty and single-point trend histories cleanly', (
      tester,
    ) async {
      final deps = await _buildDeps();
      final account = deps.accountRepo.activeAccount!;

      // Empty history
      deps.adapter.trackedBuilder = (_) => const <Object>[];

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => showTagTrendChartSheet(
                    context: context,
                    apiClient: deps.apiClient,
                    account: account,
                    tag: 'obscure_tag',
                    onSearchTag: (_) {},
                  ),
                  child: const Text('Open Empty'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Empty'));
      await tester.pumpAndSettle();
      expect(
        find.text('No trend history available for this tag yet.'),
        findsOneWidget,
      );

      // Close and test single-point history
      await tester.tap(
        find.byKey(const ValueKey('tag_trend_chart_search_cta')),
      );
      await tester.pumpAndSettle();

      deps.adapter.trackedBuilder = (_) => {
        'obscure_tag': [
          {'day': '2026-11-22', 'count': 42},
        ],
      };

      await tester.tap(find.text('Open Empty'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('tag_trend_sparkline_paint')),
        findsOneWidget,
      );
      expect(find.text('42'), findsNWidgets(3)); // Peak, Latest, Average
    });
  });

  group('M3c Discovery bottom chrome & multi-condition matrix', () {
    void expectDesignAuditClean(WidgetTester tester, String label) {
      expect(
        find.byType(ElevatedButton),
        findsNothing,
        reason: '$label: ElevatedButton forbidden',
      );
      for (final element in find.byType(ListTile).evaluate()) {
        final tile = element.widget as ListTile;
        expect(tile.dense, isNot(true), reason: '$label: dense ListTile');
      }
      for (final element in find.byType(FittedBox).evaluate()) {
        final box = element.widget as FittedBox;
        if (box.fit == BoxFit.scaleDown) {
          expect(
            find.descendant(
              of: find.byWidget(box),
              matching: find.byType(Text),
            ),
            findsNothing,
            reason: '$label: FittedBox(scaleDown) wrapping Text',
          );
        }
      }
      for (final element in find.byType(Text).evaluate()) {
        final text = element.widget as Text;
        final size = text.style?.fontSize;
        if (size != null) {
          expect(size, greaterThanOrEqualTo(11.0), reason: '$label: < 11sp');
        }
      }
    }

    void expectActionPillUniform44(WidgetTester tester, String label) {
      final pills = find.byType(AppActionPill);
      expect(pills, findsWidgets, reason: '$label: expected AppActionPill');
      final activePill = pills.last;
      expect(tester.getSize(activePill).height, greaterThanOrEqualTo(48.0));
      for (final element
          in find
              .descendant(of: activePill, matching: find.byType(IconButton))
              .evaluate()) {
        final btn = element.widget as IconButton;
        final box = element.renderObject! as RenderBox;
        expect(btn.visualDensity, isNot(VisualDensity.compact));
        expect(box.size.width, greaterThanOrEqualTo(44.0));
        expect(box.size.height, greaterThanOrEqualTo(44.0));
      }
    }

    void expectSearchBarAllowlist(WidgetTester tester, String label) {
      final bar = find.byType(SearchBar);
      expect(bar, findsOneWidget, reason: '$label: expected SearchBar');
      for (final element
          in find
              .descendant(of: bar, matching: find.byType(IconButton))
              .evaluate()) {
        final btn = element.widget as IconButton;
        expect(btn.visualDensity, isNot(VisualDensity.compact));
        final icon = btn.icon;
        final isMenu =
            btn.key == const ValueKey('listing_search_menu_button') ||
            btn.tooltip == 'Open navigation menu';
        final isRefresh = icon is Icon && icon.icon == Icons.refresh_rounded;
        final isSend = icon is Icon && icon.icon == Icons.send_rounded;
        final isClear = btn.tooltip == 'Clear search';
        expect(
          isMenu || isRefresh || isSend || isClear,
          isTrue,
          reason: '$label: unexpected SearchBar IconButton ${btn.tooltip}',
        );
      }
    }

    testWidgets(
      'PopularArchiveScreen & SearchTrendsScreen enforce 44x44 AppActionPill & SearchBar allowlist',
      (tester) async {
        final deps = await _buildDeps();
        final fixedToday = DateTime(2026, 11, 22);

        // 1) PopularArchiveScreen (including Today button)
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.light),
            home: PopularArchiveScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.apiClient,
              settingsRepository: deps.settingsRepo,
              initialDate: DateTime(2026, 11, 21),
              todayProvider: () => fixedToday,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('popular_today_button')),
          findsOneWidget,
        );
        expectActionPillUniform44(tester, 'PopularArchive');

        // 2) SearchTrendsScreen (Rising + Daily with pager)
        deps.adapter.dailyBuilder = (_, _) => [
          for (var i = 0; i < 50; i++)
            {'tag': 'tag_$i', 'count': 5000 - i * 10, 'day': '2026-11-22'},
        ];
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.light)
                .copyWith(platform: TargetPlatform.linux),
            home: SearchTrendsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.apiClient,
              initialDate: fixedToday,
              todayProvider: () => fixedToday,
              onSearchTag: (_) {},
              onFollowTag: (_) async {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        expectSearchBarAllowlist(tester, 'SearchTrends Rising');

        await tester.tap(find.byKey(const ValueKey('trends_tab_daily')));
        await tester.pumpAndSettle();
        expectSearchBarAllowlist(tester, 'SearchTrends Daily with pager');
        expect(find.byType(ListingPagerBar), findsOneWidget);
      },
    );

    testWidgets(
      'PopularArchiveScreen, SearchTrendsScreen & showTagTrendChartSheet pass Light/Dark/AMOLED x 320x568 x {1.0x, 2.0x}',
      (tester) async {
        addTearDown(tester.view.reset);
        final fixedToday = DateTime(2026, 11, 22);
        final themes = [
          ('Light', buildAppTheme(brightness: Brightness.light)),
          ('Dark', buildAppTheme(brightness: Brightness.dark)),
          (
            'AMOLED',
            buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
          ),
        ];

        for (final (themeName, theme) in themes) {
          for (final scale in [1.0, 2.0]) {
            tester.view.physicalSize = const Size(320, 568);
            tester.view.devicePixelRatio = 1.0;
            final label = '$themeName 320x568 ${scale}x';

            final deps = await _buildDeps();
            deps.adapter.risingOverride = [
              for (var i = 1; i <= 10; i++)
                {
                  'name': 'rising_tag_$i',
                  'pretty_name': 'Rising Tag Number $i',
                  'post_count': 12340 + i,
                  'category': 5,
                },
            ];
            deps.adapter.dailyBuilder = (_, _) => [
              for (var i = 1; i <= 50; i++)
                {
                  'tag': 'daily_tag_$i',
                  'count': 10000 - i * 50,
                  'day': '2026-11-22',
                },
            ];

            // 1) PopularArchiveScreen (not today, populated grid)
            await tester.pumpWidget(
              MaterialApp(
                theme: theme,
                builder: (ctx, child) => MediaQuery(
                  data: MediaQuery.of(ctx)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!,
                ),
                home: PopularArchiveScreen(
                  accountRepository: deps.accountRepo,
                  apiClient: deps.apiClient,
                  settingsRepository: deps.settingsRepo,
                  initialDate: DateTime(2026, 11, 21),
                  todayProvider: () => fixedToday,
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: 'Popular $label');
            expectDesignAuditClean(tester, 'Popular $label');

            // 2) SearchTrendsScreen (Rising + Daily)
            await tester.pumpWidget(
              MaterialApp(
                theme: theme,
                builder: (ctx, child) => MediaQuery(
                  data: MediaQuery.of(ctx)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!,
                ),
                home: SearchTrendsScreen(
                  accountRepository: deps.accountRepo,
                  apiClient: deps.apiClient,
                  initialDate: DateTime(2026, 11, 21),
                  todayProvider: () => fixedToday,
                  onSearchTag: (_) {},
                  onFollowTag: (_) async {},
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(
              tester.takeException(),
              isNull,
              reason: 'Trends Rising $label',
            );
            expectDesignAuditClean(tester, 'Trends Rising $label');

            await tester.ensureVisible(
              find.byKey(const ValueKey('trends_tab_daily')),
            );
            await tester.tap(find.byKey(const ValueKey('trends_tab_daily')));
            await tester.pumpAndSettle();
            expect(
              tester.takeException(),
              isNull,
              reason: 'Trends Daily $label',
            );
            expectDesignAuditClean(tester, 'Trends Daily $label');

            // 3) showTagTrendChartSheet (loaded with Follow CTA)
            // At 320x568 @ 2.0x the stacked first card's bottom action row can sit
            // behind the floating pager bar until scrolled slightly up.
            if (scale >= 1.5) {
              await tester.drag(
                find.byKey(const ValueKey('daily_trend_row_daily_tag_1')),
                const Offset(0, -100),
              );
              await tester.pumpAndSettle();
            }
            await tester.tap(
              find.byKey(const ValueKey('daily_trend_chart_daily_tag_1')),
            );
            await tester.pumpAndSettle();
            expect(
              tester.takeException(),
              isNull,
              reason: 'TrendChartSheet $label',
            );
            expectDesignAuditClean(tester, 'TrendChartSheet $label');
            await tester.ensureVisible(
              find.byKey(const ValueKey('tag_trend_chart_search_cta')),
            );
            await tester.tap(
              find.byKey(const ValueKey('tag_trend_chart_search_cta')),
            );
            await tester.pumpAndSettle();
          }
        }

        // Wide 852x883 dialog mode + error & empty states for showTagTrendChartSheet
        tester.view.physicalSize = const Size(852, 883);
        tester.view.devicePixelRatio = 1.0;
        final deps = await _buildDeps();
        final account = deps.accountRepo.activeAccount!;
        deps.adapter.trackedBuilder = (_) => const <Object>[];

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(
              brightness: Brightness.dark,
              useAmoledDark: true,
            ),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () => showTagTrendChartSheet(
                      context: context,
                      apiClient: deps.apiClient,
                      account: account,
                      tag: 'fox',
                      category: PostTagCategory.species,
                      prettyName: 'Fox',
                      onSearchTag: (_) {},
                      onFollowTag: (_) async {},
                    ),
                    child: const Text('Open Wide Chart'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open Wide Chart'));
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsOneWidget);
        expect(tester.takeException(), isNull);
        expectDesignAuditClean(tester, 'TrendChartSheet wide empty');
      },
    );
  });
}
