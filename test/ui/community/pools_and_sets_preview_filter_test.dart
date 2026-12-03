import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/cache/image_cache_service.dart';
import 'package:e305/data/listings/site_listings_models.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/data/uploads/post_upload_models.dart';
import 'package:e305/ui/community/collection_preview_strip.dart';
import 'package:e305/ui/community/pools_screen.dart';
import 'package:e305/ui/listings/discovery_listings_screens.dart';
import 'package:e305/ui/listings/listing_scaffold_widgets.dart';
import 'package:e305/ui/post_viewer/post_viewer_screen.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/bottom_chrome.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

final Uint8List _kTransparentPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

Map<String, dynamic> _mockPostJson({
  required int id,
  String ext = 'png',
  String rating = 's',
  List<String> generalTags = const ['fox'],
}) {
  return {
    'id': id,
    'file': {
      'width': 800,
      'height': 600,
      'ext': ext,
      'size': 1024,
      'url': 'https://static1.e926.net/data/$id.$ext',
    },
    'preview': {
      'width': 150,
      'height': 112,
      'url': 'https://static1.e926.net/data/preview/$id.jpg',
    },
    'sample': {
      'has': true,
      'width': 800,
      'height': 600,
      'url': 'https://static1.e926.net/data/sample/$id.jpg',
    },
    'score': {'up': 12, 'down': 0, 'total': 12},
    'fav_count': 7,
    'is_favorited': false,
    'rating': rating,
    'tags': {
      'general': generalTags,
      'artist': ['sample_artist'],
    },
    'relationships': {
      'parent_id': null,
      'has_children': false,
      'children': <int>[],
    },
    'sources': <String>[],
    'description': '',
  };
}

class _PoolsSetsTestAdapter implements HttpClientAdapter {
  final List<String> requestedPostTags = [];
  int postIdBatchCallCount = 0;

  final Map<int, Map<String, dynamic>> _postsById = {
    201: _mockPostJson(
      id: 201,
      ext: 'png',
      rating: 's',
      generalTags: ['fox', 'solo'],
    ),
    202: _mockPostJson(
      id: 202,
      ext: 'gif',
      rating: 'q',
      generalTags: ['fox', 'duo'],
    ),
    203: _mockPostJson(
      id: 203,
      ext: 'mp4',
      rating: 'e',
      generalTags: ['wolf', 'solo'],
    ),
    801: _mockPostJson(
      id: 801,
      ext: 'png',
      rating: 's',
      generalTags: ['landscape', 'feral'],
    ),
    802: _mockPostJson(
      id: 802,
      ext: 'gif',
      rating: 'q',
      generalTags: ['landscape', 'anthro'],
    ),
    803: _mockPostJson(
      id: 803,
      ext: 'webm',
      rating: 's',
      generalTags: ['mountain', 'feral'],
    ),
  };

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    if (path.endsWith('.png') || path.endsWith('.jpg')) {
      return ResponseBody.fromBytes(
        _kTransparentPng,
        200,
        headers: {
          Headers.contentTypeHeader: ['image/png'],
        },
      );
    }

    Object body = const <Object>[];

    if (path == '/pools.json') {
      body = [
        {
          'id': 500,
          'name': 'Fox_Adventure_Chapter_1',
          'description': 'First chapter of the fox comic.',
          'category': 'series',
          'is_active': true,
          'creator_name': 'comic_author',
          'post_ids': [201, 202, 203],
          'post_count': 3,
        },
      ];
    } else if (path == '/pools/500.json') {
      body = {
        'id': 500,
        'name': 'Fox_Adventure_Chapter_1',
        'description': 'First chapter of the fox comic.',
        'category': 'series',
        'is_active': true,
        'creator_name': 'comic_author',
        'post_ids': [201, 202, 203],
        'post_count': 3,
      };
    } else if (path == '/post_sets.json') {
      body = [
        {
          'id': 30,
          'name': 'Best Landscapes',
          'shortname': 'best_landscapes',
          'description': 'Curated scenic backgrounds.',
          'is_public': true,
          'post_ids': [801, 802, 803],
          'post_count': 3,
          'creator_id': 7,
          'creator_name': 'curator_wolf',
          'updated_at': '2026-06-01T12:00:00Z',
        },
      ];
    } else if (path == '/post_sets/30.json') {
      body = {
        'id': 30,
        'name': 'Best Landscapes',
        'shortname': 'best_landscapes',
        'description': 'Curated scenic backgrounds.',
        'is_public': true,
        'post_ids': [801, 802, 803],
        'post_count': 3,
        'creator_id': 7,
        'updated_at': '2026-06-01T12:00:00Z',
      };
    } else if (path == '/posts.json') {
      final tags = (options.queryParameters['tags'] ?? '').toString().trim();
      requestedPostTags.add(tags);
      if (tags.startsWith('id:')) {
        postIdBatchCallCount++;
        final idList = tags
            .substring(3)
            .split(',')
            .map((part) => int.tryParse(part.trim()))
            .whereType<int>()
            .toList();
        // Return in reverse order to verify canonical ordering is preserved.
        final matched = <Map<String, dynamic>>[
          for (final id in idList.reversed)
            if (_postsById.containsKey(id)) _postsById[id]!,
        ];
        body = {'posts': matched};
      } else if (tags.startsWith('pool:500')) {
        final filter = tags.substring('pool:500'.length).trim();
        if (filter == 'solo rating:s') {
          body = {
            'posts': [_postsById[201]!],
          };
        } else if (filter == 'nonexistent') {
          body = {'posts': const <Object>[]};
        } else {
          body = {
            'posts': [_postsById[201]!, _postsById[202]!, _postsById[203]!],
          };
        }
      } else if (tags.startsWith('set:best_landscapes')) {
        final filter = tags.substring('set:best_landscapes'.length).trim();
        if (filter == 'feral rating:s') {
          body = {
            'posts': [_postsById[801]!, _postsById[803]!],
          };
        } else if (filter == 'empty_match') {
          body = {'posts': const <Object>[]};
        } else {
          body = {
            'posts': [_postsById[801]!, _postsById[802]!, _postsById[803]!],
          };
        }
      } else {
        body = {'posts': const <Object>[]};
      }
    } else if (path.startsWith('/posts/') && path.endsWith('.json')) {
      final idStr = path.replaceAll('/posts/', '').replaceAll('.json', '');
      final id = int.tryParse(idStr);
      if (id != null && _postsById.containsKey(id)) {
        body = {'post': _postsById[id]!};
      }
    } else if (path == '/comments.json' || path == '/notes.json') {
      body = const <Object>[];
    }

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

Future<
  ({
    AccountRepository accountRepo,
    SettingsRepository settingsRepo,
    E621ApiClient apiClient,
    ImageCacheService imageCache,
    _PoolsSetsTestAdapter adapter,
  })
>
_buildDeps({bool signedIn = true}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final accountRepo = AccountRepository(prefs);
  await accountRepo.load();
  await accountRepo.saveAndActivate(
    host: 'https://e926.net',
    username: signedIn ? 'test_user' : null,
    apiKey: signedIn ? 'secret_key' : null,
  );
  final settingsRepo = SettingsRepository(prefs);
  await settingsRepo.load();
  final adapter = _PoolsSetsTestAdapter();
  final dio = Dio()..httpClientAdapter = adapter;
  final apiClient = E621ApiClient(
    dio: dio,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
  );
  final imageCache = ImageCacheService(
    fetcher: (_, _, _) async => _kTransparentPng,
  );
  return (
    accountRepo: accountRepo,
    settingsRepo: settingsRepo,
    apiClient: apiClient,
    imageCache: imageCache,
    adapter: adapter,
  );
}

List<({String name, ThemeData theme})> _themes() => [
  (name: 'light', theme: buildAppTheme(brightness: Brightness.light)),
  (name: 'dark', theme: buildAppTheme(brightness: Brightness.dark)),
  (
    name: 'amoled',
    theme: buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
  ),
];

void _assertDesignAndChromeInvariants(
  WidgetTester tester, {
  required String label,
}) {
  expect(tester.takeException(), isNull, reason: 'Zero overflow in $label');
  expect(find.byType(ElevatedButton), findsNothing, reason: label);

  for (final element in find.byType(ListTile).evaluate()) {
    final tile = element.widget as ListTile;
    expect(tile.dense, isNot(true), reason: 'No dense ListTile in $label');
  }

  for (final element in find.byType(FittedBox).evaluate()) {
    final box = element.widget as FittedBox;
    final hasText = find
        .descendant(of: find.byWidget(box), matching: find.byType(Text))
        .evaluate()
        .isNotEmpty;
    if (hasText) {
      expect(
        box.fit,
        isNot(BoxFit.scaleDown),
        reason: 'No FittedBox(scaleDown) on Text in $label',
      );
    }
  }

  for (final element in find.byType(Text).evaluate()) {
    final text = element.widget as Text;
    final fontSize = text.style?.fontSize;
    if (fontSize != null) {
      expect(
        fontSize,
        greaterThanOrEqualTo(11.0),
        reason: 'Font size >= 11sp in $label for "${text.data}"',
      );
    }
  }

  final actionPills = find.byType(AppActionPill);
  expect(actionPills, findsWidgets, reason: 'Expected AppActionPill in $label');
  for (final element
      in find
          .descendant(of: actionPills, matching: find.byType(IconButton))
          .evaluate()) {
    final btn = element.widget as IconButton;
    expect(btn.visualDensity, isNot(VisualDensity.compact), reason: label);
    expect(
      tester.getSize(find.byWidget(btn)),
      const Size.square(kBottomChromeIconButtonSize),
      reason: '44x44 slot inside AppActionPill in $label',
    );
  }

  final searchBars = find.byType(SearchBar);
  expect(searchBars, findsOneWidget, reason: 'Expected SearchBar in $label');
  for (final element
      in find
          .descendant(of: searchBars, matching: find.byType(IconButton))
          .evaluate()) {
    final btn = element.widget as IconButton;
    final tooltip = (btn.tooltip ?? '').toLowerCase();
    final isAllowed =
        tooltip.startsWith('refresh') ||
        tooltip.startsWith('clear') ||
        tooltip.startsWith('search') ||
        tooltip.startsWith('menu') ||
        tooltip.startsWith('open navigation menu') ||
        tooltip.isEmpty;
    expect(
      isAllowed,
      isTrue,
      reason: 'Disallowed SearchBar button "$tooltip" in $label',
    );
    expect(
      tester.getSize(find.byWidget(btn)),
      const Size.square(kBottomChromeSearchBarIconSize),
      reason: '40x40 slot inside SearchBar in $label',
    );
  }
}

void main() {
  test('CollectionPreviewPostCache batches fetchPostsByIds once and reuses in-memory cache', () async {
    final deps = await _buildDeps();
    final cache = CollectionPreviewPostCache();
    final account = deps.accountRepo.activeAccount!;

    final firstFetch = await cache.fetchAndCachePosts(
      apiClient: deps.apiClient,
      account: account,
      ids: const [201, 202, 203],
    );
    expect(firstFetch.keys, containsAll([201, 202, 203]));
    expect(deps.adapter.postIdBatchCallCount, 1);

    final secondFetch = await cache.fetchAndCachePosts(
      apiClient: deps.apiClient,
      account: account,
      ids: const [201, 202],
    );
    expect(secondFetch.keys, containsAll([201, 202]));
    expect(deps.adapter.postIdBatchCallCount, 1);

    // Clearing cache allows fresh fetch.
    cache.clear();
    await cache.fetchAndCachePosts(
      apiClient: deps.apiClient,
      account: account,
      ids: const [201],
    );
    expect(deps.adapter.postIdBatchCallCount, 2);
  });

  testWidgets(
    'CollectionPreviewStrip renders skeletons, empty fallback, rating/GIF/video badges, and handles taps',
    (tester) async {
      final deps = await _buildDeps();

      // 1. Loading skeleton state settles cleanly (no infinite ticker).
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: const Scaffold(
            body: Padding(
              padding: EdgeInsets.all(12),
              child: CollectionPreviewStrip(
                posts: [],
                isLoading: true,
                expectedCount: 3,
                itemKeyPrefix: 'test_strip',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('test_strip_skeleton_0')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('test_strip_skeleton_2')),
        findsOneWidget,
      );

      // 2. Empty graceful fallback.
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: const Scaffold(
            body: Padding(
              padding: EdgeInsets.all(12),
              child: CollectionPreviewStrip(
                posts: [],
                isLoading: false,
                emptyLabel: 'No posts yet',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('No posts yet'), findsOneWidget);

      // 3. Loaded strip renders rating badges, GIF label, video play icon & taps.
      final posts = [
        PostSummary.fromJson(_mockPostJson(id: 201, ext: 'png', rating: 's')),
        PostSummary.fromJson(_mockPostJson(id: 202, ext: 'gif', rating: 'q')),
        PostSummary.fromJson(_mockPostJson(id: 203, ext: 'mp4', rating: 'e')),
      ];
      PostSummary? tappedPost;
      int? tappedIndex;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.light),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(12),
              child: CollectionPreviewStrip(
                posts: posts,
                itemKeyPrefix: 'loaded_strip',
                imageCacheService: deps.imageCache,
                onTapPost: (post, index) {
                  tappedPost = post;
                  tappedIndex = index;
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('S'), findsOneWidget);
      expect(find.text('Q'), findsOneWidget);
      expect(find.text('E'), findsOneWidget);
      expect(find.text('GIF'), findsOneWidget);
      expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('loaded_strip_202')));
      await tester.pumpAndSettle();
      expect(tappedPost?.id, 202);
      expect(tappedIndex, 1);
    },
  );

  testWidgets(
    'PoolsScreen renders horizontal preview strip, opens PostViewer on thumbnail tap, and PoolDetailScreen filters in-place',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      String? mainSearchTriggered;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark)
              .copyWith(platform: TargetPlatform.linux),
          home: PoolsScreen(
            accountRepository: deps.accountRepo,
            settingsRepository: deps.settingsRepo,
            apiClient: deps.apiClient,
            imageCacheService: deps.imageCache,
            onSearchTagQuery: (q) => mainSearchTriggered = q,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Horizontal preview strip is present with all 3 posts in canonical order.
      expect(
        find.byKey(const ValueKey('pool_preview_strip_500')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('pool_500_preview_201')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('pool_500_preview_202')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('pool_500_preview_203')),
        findsOneWidget,
      );
      expect(
        tester
            .getTopLeft(find.byKey(const ValueKey('pool_500_preview_201')))
            .dx,
        lessThan(
          tester
              .getTopLeft(find.byKey(const ValueKey('pool_500_preview_202')))
              .dx,
        ),
      );

      // Tapping an individual preview thumbnail opens PostViewerScreen directly.
      await tester.tap(find.byKey(const ValueKey('pool_500_preview_202')));
      await tester.pumpAndSettle();
      expect(find.byType(PostViewerScreen), findsOneWidget);

      // Return to PoolsScreen and open PoolDetailScreen via the pool card.
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pools_screen')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('pool_card_500')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pool_detail_500')), findsOneWidget);

      // Old "Open pool in Search" button is completely gone.
      expect(
        find.byKey(const ValueKey('pool_open_in_search_button')),
        findsNothing,
      );
      expect(find.text('Open pool in Search'), findsNothing);

      // Real ListingBottomSearchDock with pool filter hint is rendered.
      expect(find.byType(ListingBottomSearchDock), findsOneWidget);
      expect(find.byType(ListingPagerBar), findsOneWidget);
      expect(find.text('Filter posts in this pool…'), findsOneWidget);

      // Unfiltered posts appear in canonical pool order.
      expect(find.byKey(const ValueKey('pool_post_201')), findsOneWidget);
      expect(find.byKey(const ValueKey('pool_post_202')), findsOneWidget);
      expect(find.byKey(const ValueKey('pool_post_203')), findsOneWidget);

      // Submit in-place filter query -> sends `pool:500 solo rating:s` without leaving screen.
      final filterBar = find.byKey(const ValueKey('pool_detail_filter_input'));
      await tester.tap(filterBar);
      await tester.enterText(filterBar, 'solo rating:s');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();

      expect(deps.adapter.requestedPostTags.last, 'pool:500 solo rating:s');
      expect(mainSearchTriggered, isNull);
      expect(find.byKey(const ValueKey('pool_post_201')), findsOneWidget);
      expect(find.byKey(const ValueKey('pool_post_202')), findsNothing);
      expect(find.byKey(const ValueKey('pool_post_203')), findsNothing);

      // Clear button restores full unfiltered canonical pool posts.
      await tester.tap(
        find.byKey(const ValueKey('listing_search_clear_button')),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('pool_post_201')), findsOneWidget);
      expect(find.byKey(const ValueKey('pool_post_202')), findsOneWidget);
      expect(find.byKey(const ValueKey('pool_post_203')), findsOneWidget);
    },
  );

  testWidgets(
    'SetsScreen renders horizontal preview strip, tapping set opens SetDetailScreen (not main search), and SetDetailScreen filters in-place',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      String? mainSearchTriggered;
      var drawerHostWrappedCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark)
              .copyWith(platform: TargetPlatform.linux),
          home: AppDrawerHostScope(
            wrapChild: (child) {
              drawerHostWrappedCount++;
              return child;
            },
            child: SetsScreen(
              accountRepository: deps.accountRepo,
              settingsRepository: deps.settingsRepo,
              apiClient: deps.apiClient,
              imageCacheService: deps.imageCache,
              onSearchTagQuery: (q) => mainSearchTriggered = q,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Horizontal preview strip renders up to 8 posts in canonical order.
      expect(
        find.byKey(const ValueKey('set_preview_strip_30')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('set_30_preview_801')), findsOneWidget);
      expect(find.byKey(const ValueKey('set_30_preview_802')), findsOneWidget);
      expect(find.byKey(const ValueKey('set_30_preview_803')), findsOneWidget);

      // Tapping an individual preview thumbnail opens PostViewerScreen directly.
      await tester.tap(find.byKey(const ValueKey('set_30_preview_802')));
      await tester.pumpAndSettle();
      expect(find.byType(PostViewerScreen), findsOneWidget);

      // Return to SetsScreen and tap the set shortname pill -> opens SetDetailScreen, NOT main search!
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('set_shortname_pill_30')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('set_detail_screen')), findsOneWidget);
      expect(drawerHostWrappedCount, greaterThanOrEqualTo(1));
      expect(mainSearchTriggered, isNull);

      // Old "Open in Search" button is completely gone.
      expect(
        find.byKey(const ValueKey('set_open_in_search_button')),
        findsNothing,
      );
      expect(find.text('Open in Search'), findsNothing);

      // Real ListingBottomSearchDock with set filter hint is rendered.
      expect(find.byType(ListingBottomSearchDock), findsOneWidget);
      expect(find.byType(ListingPagerBar), findsOneWidget);
      expect(find.text('Filter posts in this set…'), findsOneWidget);

      // Visual post grid displays set posts in canonical order.
      expect(find.byKey(const ValueKey('set_post_801')), findsOneWidget);
      expect(find.byKey(const ValueKey('set_post_802')), findsOneWidget);
      expect(find.byKey(const ValueKey('set_post_803')), findsOneWidget);
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('set_post_801'))).dx,
        lessThan(
          tester.getTopLeft(find.byKey(const ValueKey('set_post_802'))).dx,
        ),
      );

      // Submit in-place filter query -> sends `set:best_landscapes feral rating:s`.
      final filterBar = find.byKey(const ValueKey('set_detail_filter_input'));
      await tester.tap(filterBar);
      await tester.enterText(filterBar, 'feral rating:s');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();

      expect(
        deps.adapter.requestedPostTags.last,
        'set:best_landscapes feral rating:s',
      );
      expect(mainSearchTriggered, isNull);
      expect(find.byKey(const ValueKey('set_post_801')), findsOneWidget);
      expect(find.byKey(const ValueKey('set_post_802')), findsNothing);
      expect(find.byKey(const ValueKey('set_post_803')), findsOneWidget);

      // Clear button restores all unfiltered set posts cleanly.
      await tester.tap(
        find.byKey(const ValueKey('listing_search_clear_button')),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('set_post_801')), findsOneWidget);
      expect(find.byKey(const ValueKey('set_post_802')), findsOneWidget);
      expect(find.byKey(const ValueKey('set_post_803')), findsOneWidget);
    },
  );

  testWidgets(
    'Multi-condition matrix: PoolsScreen, PoolDetailScreen, SetsScreen, SetDetailScreen pass {Light, Dark, AMOLED} x 320x568 x 2.0x text scale (including leftHandedMode)',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      const samplePool = PoolSummary(
        id: 500,
        name: 'Very_Long_Pool_Title_For_Narrow_Viewport_Check',
        description: 'Pool description with [b]DText[/b].',
        category: 'series',
        isActive: true,
        creatorName: 'comic_author',
        postIds: [201, 202, 203],
        postCount: 3,
      );
      const sampleSet = PostSetItem(
        id: 30,
        name: 'Very Long Set Title For Narrow Viewport Overflow Check',
        shortname: 'best_landscapes',
        description: 'Set description with [b]DText[/b].',
        isPublic: true,
        postIds: [801, 802, 803],
        postCount: 3,
        creatorName: 'curator_wolf',
      );

      for (final leftHanded in const [false, true]) {
        for (final t in _themes()) {
          final screens = <({String name, Widget Function() build})>[
            (
              name: 'PoolsScreen',
              build: () => PoolsScreen(
                accountRepository: deps.accountRepo,
                settingsRepository: deps.settingsRepo,
                apiClient: deps.apiClient,
                imageCacheService: deps.imageCache,
                onSearchTagQuery: (_) {},
              ),
            ),
            (
              name: 'PoolDetailScreen',
              build: () => PoolDetailScreen(
                initialPool: samplePool,
                accountRepository: deps.accountRepo,
                settingsRepository: deps.settingsRepo,
                apiClient: deps.apiClient,
                imageCacheService: deps.imageCache,
                onSearchTagQuery: (_) {},
              ),
            ),
            (
              name: 'SetsScreen',
              build: () => SetsScreen(
                accountRepository: deps.accountRepo,
                settingsRepository: deps.settingsRepo,
                apiClient: deps.apiClient,
                imageCacheService: deps.imageCache,
                onSearchTagQuery: (_) {},
              ),
            ),
            (
              name: 'SetDetailScreen',
              build: () => SetDetailScreen(
                postSet: sampleSet,
                accountRepository: deps.accountRepo,
                settingsRepository: deps.settingsRepo,
                apiClient: deps.apiClient,
                imageCacheService: deps.imageCache,
                onSearchTagQuery: (_) {},
              ),
            ),
          ];

          for (final entry in screens) {
            await tester.pumpWidget(
              MaterialApp(
                key: ValueKey('${entry.name}_${t.name}_lh_$leftHanded'),
                theme: t.theme,
                home: AppLeftHandedModeScope(
                  leftHandedMode: leftHanded,
                  child: MediaQuery(
                    data: const MediaQueryData(
                      size: Size(320, 568),
                      textScaler: TextScaler.linear(2.0),
                    ),
                    child: entry.build(),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();

            _assertDesignAndChromeInvariants(
              tester,
              label:
                  '${entry.name} [${t.name}, leftHanded=$leftHanded, 320x568@2.0x]',
            );
          }
        }
      }
    },
  );
}
