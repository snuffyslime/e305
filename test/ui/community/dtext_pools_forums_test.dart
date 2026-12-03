import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/cache/image_cache_service.dart';
import 'package:e305/data/community/forum_models.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/community/forums_screen.dart';
import 'package:e305/ui/community/pools_screen.dart';
import 'package:e305/ui/listings/listing_scaffold_widgets.dart';
import 'package:e305/ui/search/search_screen.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/bottom_chrome.dart';
import 'package:e305/ui/widgets/dtext_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _CommunityAdapter implements HttpClientAdapter {
  final List<String> postedReplyBodies = [];
  String? lastPoolCategoryQuery;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    final method = options.method.toUpperCase();
    Object body = const <Object>[];

    if (path.endsWith('/pools.json')) {
      lastPoolCategoryQuery = options.queryParameters['search[category]']
          ?.toString();
      body = [
        {
          'id': 500,
          'name': 'Fox_Adventure_Chapter_1',
          'description': 'h5. Chapter 1\n[b]Welcome![/b] See "Next":/pools/501 or {{fox solo}}.',
          'category': 'series',
          'is_active': true,
          'creator_name': 'comic_author',
          'post_ids': [201, 202],
          'post_count': 2,
        },
        {
          'id': 501,
          'name': 'Hidden_NSFW_Only_Pool',
          'description': 'Contains only unavailable posts on e926',
          'category': 'series',
          'is_active': true,
          'creator_name': 'nsfw_author',
          'post_ids': [299],
          'post_count': 1,
        },
      ];
    } else if (path.endsWith('/posts.json')) {
      body = {
        'posts': [
          {
            'id': 202,
            'file': {
              'width': 800,
              'height': 600,
              'ext': 'png',
              'size': 1000,
              'url': 'https://static1.e926.net/data/202.png',
            },
            'preview': {
              'width': 150,
              'height': 112,
              'url': 'https://static1.e926.net/data/preview/202.jpg',
            },
            'sample': {'has': false, 'width': 800, 'height': 600, 'url': null},
            'score': {'up': 5, 'down': 0, 'total': 5},
            'fav_count': 3,
            'is_favorited': false,
            'rating': 's',
            'tags': {
              'general': ['fox'],
              'artist': ['a'],
            },
            'relationships': {
              'parent_id': null,
              'has_children': false,
              'children': <int>[],
            },
            'sources': <String>[],
            'description': '',
          },
          {
            'id': 201,
            'file': {
              'width': 800,
              'height': 600,
              'ext': 'png',
              'size': 1000,
              'url': 'https://static1.e926.net/data/201.png',
            },
            'preview': {
              'width': 150,
              'height': 112,
              'url': 'https://static1.e926.net/data/preview/201.jpg',
            },
            'sample': {'has': false, 'width': 800, 'height': 600, 'url': null},
            'score': {'up': 10, 'down': 0, 'total': 10},
            'fav_count': 8,
            'is_favorited': false,
            'rating': 's',
            'tags': {
              'general': ['fox'],
              'artist': ['a'],
            },
            'relationships': {
              'parent_id': null,
              'has_children': false,
              'children': <int>[],
            },
            'sources': <String>[],
            'description': '',
          },
        ],
      };
    } else if (path.endsWith('/forum_topics.json')) {
      body = [
        {
          'id': 900,
          'title': 'Welcome to the native forum!',
          'category_id': 1,
          'response_count': 2,
          'is_sticky': true,
          'is_locked': false,
          'creator_name': 'mod_fox',
        },
      ];
    } else if (path.endsWith('/forum_posts.json') && method == 'GET') {
      body = [
        {
          'id': 9001,
          'topic_id': 900,
          'body': '[b]Hello everyone![/b]\n[quote]Quoted wisdom[/quote]',
          'creator_name': 'mod_fox',
        },
      ];
    } else if (path.endsWith('/forum_posts.json') && method == 'POST') {
      final raw = options.data;
      String replyText = '';
      if (raw is Map) {
        replyText = (raw['forum_post[body]'] ?? '').toString();
      } else if (raw is String) {
        replyText = Uri.splitQueryString(raw)['forum_post[body]'] ?? '';
      }
      postedReplyBodies.add(replyText);
      body = {
        'id': 9002,
        'topic_id': 900,
        'body': replyText,
        'creator_name': 'signed_user',
      };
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

void main() {
  testWidgets(
    'DTextView renders headers, quotes, code, collapsible sections, tables, spoilers & links',
    (tester) async {
      int? openedPool;
      String? searchedTag;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: DTextView(
                text: '''
h3. Overview
[b]Bold text[/b] and [spoiler]Secret[/spoiler]
[quote]A helpful quote[/quote]
[code]const x = 1;[/code]
[section=More Info]Hidden inside section[/section]
[ltable]
Col A | Col B
Val 1 | Val 2
[/ltable]
"Next chapter":/pools/46038 and {{fox solo}}
''',
                onOpenPoolId: (id) => openedPool = id,
                onOpenTagSearch: (q) => searchedTag = q,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Overview'), findsOneWidget);
      expect(find.textContaining('Bold text'), findsOneWidget);
      expect(find.text('A helpful quote'), findsOneWidget);
      expect(find.text('const x = 1;'), findsOneWidget);
      expect(find.text('Col A'), findsOneWidget);
      expect(find.text('Val 2'), findsOneWidget);

      // Collapsible section starts collapsed and reveals body on tap.
      expect(find.text('Hidden inside section'), findsNothing);
      await tester.tap(find.text('More Info'));
      await tester.pumpAndSettle();
      expect(find.text('Hidden inside section'), findsOneWidget);

      // Ensure callbacks compile and wire cleanly.
      expect(openedPool, isNull);
      expect(searchedTag, isNull);
    },
  );

  testWidgets(
    'PoolsScreen browses pools, filters category, opens PoolDetailScreen in exact post_ids order',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accountRepo = AccountRepository(prefs);
      await accountRepo.load();
      await accountRepo.saveAndActivate(host: 'https://e926.net');
      final settingsRepo = SettingsRepository(prefs);
      await settingsRepo.load();

      final adapter = _CommunityAdapter();
      final dio = Dio()..httpClientAdapter = adapter;
      final api = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );

      final imageCache = ImageCacheService(
        fetcher: (url, headers, onProgress) async => base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
        ),
      );
      String? searchTriggered;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true, platform: TargetPlatform.linux),
          home: PoolsScreen(
            accountRepository: accountRepo,
            settingsRepository: settingsRepo,
            apiClient: api,
            imageCacheService: imageCache,
            onSearchTagQuery: (q) => searchTriggered = q,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Fox Adventure Chapter 1'), findsOneWidget);
      // Pool #501 has no visible images on this host, so it is hidden completely.
      expect(find.text('Hidden NSFW Only Pool'), findsNothing);
      expect(find.byKey(const ValueKey('pool_card_501')), findsNothing);
      expect(find.byType(ListingBottomSearchDock), findsOneWidget);
      expect(find.byType(ListingPagerBar), findsOneWidget);
      // Sort button lives in AppActionPill above the bottom SearchBar, leaving AppBar clean.
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byType(IconButton),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('pools_search_input')),
          matching: find.byKey(const ValueKey('pools_sort_button')),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(AppActionPill),
          matching: find.byKey(const ValueKey('pools_sort_button')),
        ),
        findsOneWidget,
      );
      expect(
        tester.getRect(find.byKey(const ValueKey('pools_sort_button'))).bottom,
        lessThanOrEqualTo(
          tester.getRect(find.byKey(const ValueKey('pools_search_input'))).top,
        ),
      );
      // Category filter strip sits directly above the bottom SearchBar.
      expect(
        tester.getRect(find.byKey(const ValueKey('pools_cat_series'))).bottom,
        lessThanOrEqualTo(
          tester.getRect(find.byKey(const ValueKey('pools_search_input'))).top,
        ),
      );

      await tester.tap(find.byKey(const ValueKey('pools_cat_series')));
      await tester.pumpAndSettle();
      expect(adapter.lastPoolCategoryQuery, 'series');

      await tester.tap(find.byKey(const ValueKey('pool_card_500')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('pool_detail_500')), findsOneWidget);
      expect(find.byType(ListingBottomSearchDock), findsOneWidget);
      expect(
        find.byKey(const ValueKey('pool_open_in_search_button')),
        findsNothing,
      );
      expect(find.text('Filter posts in this pool…'), findsOneWidget);
      expect(find.text('Chapter 1'), findsOneWidget);
      // Pages appear in exact post_ids order (201 before 202 even though API returned 202 first).
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('pool_post_201'))).dx,
        lessThan(
          tester.getTopLeft(find.byKey(const ValueKey('pool_post_202'))).dx,
        ),
      );
      expect(searchTriggered, isNull);
    },
  );

  testWidgets(
    'ForumsScreen lists topics, renders DText posts chronologically, and posts replies',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accountRepo = AccountRepository(prefs);
      await accountRepo.load();
      await accountRepo.saveAndActivate(
        host: 'https://e926.net',
        username: 'signed_user',
        apiKey: 'secret',
      );

      final adapter = _CommunityAdapter();
      final dio = Dio()..httpClientAdapter = adapter;
      final api = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true, platform: TargetPlatform.linux),
          home: ForumsScreen(accountRepository: accountRepo, apiClient: api),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Welcome to the native forum!'), findsOneWidget);
      expect(find.byType(ListingBottomSearchDock), findsOneWidget);
      expect(find.byType(ListingPagerBar), findsOneWidget);
      // Circular + New Topic create button sits in AppActionPill above the bottom search bar.
      final newTopicButton = find.byKey(
        const ValueKey('forums_new_topic_button'),
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('forums_search_input')),
          matching: newTopicButton,
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(AppActionPill),
          matching: newTopicButton,
        ),
        findsOneWidget,
      );
      expect(
        tester.getRect(newTopicButton).bottom,
        lessThanOrEqualTo(
          tester.getRect(find.byKey(const ValueKey('forums_search_input'))).top,
        ),
      );
      expect(
        find.descendant(
          of: newTopicButton,
          matching: find.byIcon(Icons.control_point_rounded),
        ),
        findsOneWidget,
      );
      expect(
        tester
            .getRect(find.byKey(const ValueKey('forums_mode_selector')))
            .bottom,
        lessThanOrEqualTo(
          tester.getRect(find.byKey(const ValueKey('forums_search_input'))).top,
        ),
      );

      await tester.tap(find.byKey(const ValueKey('forum_topic_900')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('forum_topic_detail_900')),
        findsOneWidget,
      );
      expect(find.textContaining('Hello everyone!'), findsOneWidget);
      expect(find.text('Quoted wisdom'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('forum_reply_input')),
        'Great native forum!',
      );
      await tester.tap(find.byKey(const ValueKey('forum_reply_send_button')));
      await tester.pumpAndSettle();

      expect(adapter.postedReplyBodies, ['Great native forum!']);
      expect(find.text('Great native forum!'), findsOneWidget);
    },
  );

  testWidgets(
    'ForumTopicDetailScreen floats ListingPagerBar transparently inside Stack over post list with bottom clearance',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accountRepo = AccountRepository(prefs);
      await accountRepo.load();
      await accountRepo.saveAndActivate(
        host: 'https://e926.net',
        username: 'signed_user',
        apiKey: 'secret',
      );
      addTearDown(accountRepo.dispose);

      final adapter = _MultiPageForumAdapter(postCount: 40);
      final dio = Dio()..httpClientAdapter = adapter;
      final api = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      const topic = ForumTopic(
        id: 901,
        title: 'Multi-page discussion',
        categoryId: 1,
        responseCount: 40,
      );

      for (final config in [
        (
          name: 'dark_phone_signed_in',
          theme: buildAppTheme(brightness: Brightness.dark),
          size: const Size(412, 840),
          scale: 1.0,
          locked: false,
        ),
        (
          name: 'amoled_narrow_2x_locked',
          theme: buildAppTheme(
            brightness: Brightness.dark,
            useAmoledDark: true,
          ),
          size: const Size(320, 640),
          scale: 2.0,
          locked: true,
        ),
        (
          name: 'light_phone_signed_in',
          theme: buildAppTheme(brightness: Brightness.light),
          size: const Size(412, 840),
          scale: 1.0,
          locked: false,
        ),
      ]) {
        tester.view.physicalSize = config.size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('forum_pager_${config.name}'),
            theme: config.theme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(config.scale)),
              child: child!,
            ),
            home: ForumTopicDetailScreen(
              topic: ForumTopic(
                id: topic.id,
                title: topic.title,
                categoryId: topic.categoryId,
                responseCount: topic.responseCount,
                isLocked: config.locked,
              ),
              accountRepository: accountRepo,
              apiClient: api,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final stackFinder = find.byKey(
          const ValueKey('forum_topic_detail_content_stack'),
        );
        final pagerFinder = find.byType(ListingPagerBar);
        final listViewFinder = find.byType(ListView);

        expect(stackFinder, findsOneWidget, reason: config.name);
        expect(pagerFinder, findsOneWidget, reason: config.name);
        expect(
          find.descendant(of: stackFinder, matching: pagerFinder),
          findsOneWidget,
          reason: 'Pager must float inside content Stack (${config.name})',
        );
        expect(
          find.descendant(of: stackFinder, matching: listViewFinder),
          findsOneWidget,
          reason: 'Post ListView must share Stack with pager (${config.name})',
        );

        final pagerWidget = tester.widget<ListingPagerBar>(pagerFinder);
        expect(pagerWidget.floating, isTrue, reason: config.name);

        // Pager overlaps the bottom of the ListView (transparent overlay, no
        // solid Column strip separating ListView from the bottom dock).
        final listRect = tester.getRect(listViewFinder);
        final pagerRect = tester.getRect(pagerFinder);
        expect(
          pagerRect.top,
          lessThan(listRect.bottom),
          reason:
              'Floating pager should overlap ListView bottom (${config.name})',
        );
        expect(
          pagerRect.bottom,
          lessThanOrEqualTo(listRect.bottom),
          reason: 'Floating pager stays inside Stack bounds (${config.name})',
        );

        // ListView adds sufficient bottom padding so the last post clears the
        // floating pager pill.
        final listView = tester.widget<ListView>(listViewFinder);
        final padding = listView.padding! as EdgeInsets;
        expect(
          padding.bottom,
          greaterThanOrEqualTo(76.0),
          reason:
              'ListView bottom padding clears floating pager (${config.name})',
        );

        expect(tester.takeException(), isNull, reason: config.name);
      }
    },
  );

  testWidgets(
    'Horizontal swipe opens hamburger drawer in ForumsScreen AND pushed ForumTopicDetailScreen while vertical scrolling still wins',
    (tester) async {
      tester.view.physicalSize = const Size(412, 840);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accountRepo = AccountRepository(prefs);
      await accountRepo.load();
      await accountRepo.saveAndActivate(
        host: 'https://e926.net',
        username: 'signed_user',
        apiKey: 'secret',
      );
      final settingsRepo = SettingsRepository(prefs);
      await settingsRepo.load();
      addTearDown(() {
        accountRepo.dispose();
        settingsRepo.dispose();
      });

      final adapter = _MultiPageForumAdapter(topicCount: 20, postCount: 18);
      final dio = Dio()..httpClientAdapter = adapter;
      final api = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: SearchScreen(
            accountRepository: accountRepo,
            settingsRepository: settingsRepo,
            apiClient: api,
            enableOnboardingGuides: false,
            autocompleteDebounce: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open drawer on SearchScreen and navigate to Forums.
      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('drawer_section_forums')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('forums_screen')), findsOneWidget);
      expect(find.byType(NavigationDrawer), findsNothing);

      // 1. Vertical and diagonal scrolls on ForumsScreen must scroll and NOT open drawer.
      await tester.dragFrom(const Offset(200, 420), const Offset(0, -220));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationDrawer), findsNothing);

      await tester.dragFrom(const Offset(200, 420), const Offset(65, -220));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationDrawer), findsNothing);

      // Scroll back to top so topic 0 is visible.
      await tester.dragFrom(const Offset(200, 320), const Offset(0, 400));
      await tester.pumpAndSettle();

      // 2. Left-edge horizontal swipe opens drawer on ForumsScreen.
      await tester.dragFrom(const Offset(10, 400), const Offset(240, 12));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationDrawer), findsOneWidget);

      // Close drawer by tapping scrim on right side.
      await tester.tapAt(const Offset(390, 400));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationDrawer), findsNothing);

      // 3. Open a topic -> ForumTopicDetailScreen (pushed via AppDrawerHostScope).
      await tester.tap(find.byKey(const ValueKey('forum_topic_900')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('forum_topic_detail_900')),
        findsOneWidget,
      );

      // Vertical scroll on ForumTopicDetailScreen must NOT open drawer.
      await tester.dragFrom(const Offset(200, 420), const Offset(0, -220));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationDrawer), findsNothing);

      // Left-edge horizontal swipe on ForumTopicDetailScreen DOES open drawer!
      await tester.dragFrom(const Offset(10, 400), const Offset(240, 12));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationDrawer), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

class _MultiPageForumAdapter implements HttpClientAdapter {
  _MultiPageForumAdapter({this.topicCount = 5, this.postCount = 25});

  final int topicCount;
  final int postCount;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    Object body = const <Object>[];

    if (path.endsWith('/posts.json')) {
      body = {'posts': const <Object>[]};
    } else if (path.endsWith('/forum_topics.json')) {
      body = [
        for (var i = 0; i < topicCount; i++)
          {
            'id': 900 + i,
            'title': 'Forum topic #$i',
            'category_id': 1,
            'response_count': postCount,
            'is_sticky': i == 0,
            'is_locked': false,
            'creator_name': 'author_$i',
          },
      ];
    } else if (path.endsWith('/forum_posts.json')) {
      body = [
        for (var i = 0; i < postCount; i++)
          {
            'id': 2000 + i,
            'topic_id': 900,
            'creator_id': 10 + i,
            'creator_name': 'poster_$i',
            'body': 'Forum post number $i with enough text to test scrolling.',
          },
      ];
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
