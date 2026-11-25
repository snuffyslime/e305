import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/followed_tags/followed_tags_database.dart';
import 'package:e305/data/followed_tags/followed_tags_repository.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/community/forums_screen.dart';
import 'package:e305/ui/community/pools_screen.dart';
import 'package:e305/ui/discovery/popular_archive_screen.dart';
import 'package:e305/ui/discovery/search_trends_screen.dart';
import 'package:e305/ui/listings/discovery_listings_screens.dart';
import 'package:e305/ui/post_viewer/post_viewer_screen.dart';
import 'package:e305/ui/search/search_screen.dart';
import 'package:e305/ui/social/user_profile_screen.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.handler);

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

ResponseBody _jsonResponse(Object payload, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(payload),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );
}

Map<String, dynamic> _postDetailJson(int id) => {
  'post': {
    'id': id,
    'created_at': '2026-01-01T00:00:00Z',
    'file': {
      'width': 1200,
      'height': 800,
      'ext': 'png',
      'size': 102400,
      'md5': 'abcdef0123456789abcdef0123456789',
      'url': null,
    },
    'preview': {'width': 150, 'height': 100, 'url': null},
    'sample': {'has': false, 'width': 1200, 'height': 800, 'url': null},
    'score': {'up': 12, 'down': 0, 'total': 12},
    'tags': {
      'general': ['fox', 'solo'],
      'species': ['canine'],
      'character': <String>[],
      'copyright': <String>[],
      'artist': ['cool_artist'],
      'invalid': <String>[],
      'lore': <String>[],
      'meta': <String>[],
    },
    'flags': {
      'pending': false,
      'flagged': false,
      'note_locked': false,
      'status_locked': false,
      'rating_locked': false,
      'deleted': false,
    },
    'rating': 's',
    'fav_count': 4,
    'sources': <String>[],
    'pools': <int>[],
    'relationships': {
      'parent_id': null,
      'has_children': false,
      'has_active_children': false,
      'children': <int>[],
    },
    'uploader_id': 1,
    'description': 'Test post',
    'comment_count': 0,
    'is_favorited': false,
  },
};

void main() {
  Future<
    (
      AccountRepository,
      SettingsRepository,
      E621ApiClient,
      _StubAdapter,
      SharedPreferences,
    )
  >
  createEnv(
    Future<ResponseBody> Function(RequestOptions options) handler, {
    bool signedIn = false,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final accounts = AccountRepository(prefs);
    await accounts.load();
    await accounts.saveAndActivate(
      host: 'e926.net',
      username: signedIn ? 'testuser' : null,
      apiKey: signedIn ? 'secretkey' : null,
    );
    final settings = SettingsRepository(prefs);
    await settings.load();

    final stub = _StubAdapter(handler);
    final dio = Dio()..httpClientAdapter = stub;
    final api = E621ApiClient(
      dio: dio,
      rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      retryDelay: Duration.zero,
    );
    return (accounts, settings, api, stub, prefs);
  }

  Widget buildTestApp({
    required AccountRepository accounts,
    required SettingsRepository settings,
    required E621ApiClient api,
    FollowedTagsRepository? followedTagsRepository,
    ThemeData? theme,
    double textScale = 1.0,
  }) {
    return MaterialApp(
      theme: theme ?? buildAppTheme(brightness: Brightness.dark),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: SearchScreen(
        accountRepository: accounts,
        settingsRepository: settings,
        apiClient: api,
        followedTagsRepository: followedTagsRepository,
        enableOnboardingGuides: false,
      ),
    );
  }

  testWidgets('pasting e621 post URL opens PostViewerScreen natively and restores search input', (
    tester,
  ) async {
    final (accounts, settings, api, stub, _) = await createEnv((options) async {
      final path = options.uri.path;
      if (path == '/posts/45678.json') {
        return _jsonResponse(_postDetailJson(45678));
      }
      if (path == '/comments.json') {
        return _jsonResponse([]);
      }
      return _jsonResponse([]);
    });

    await tester.pumpWidget(
      buildTestApp(accounts: accounts, settings: settings, api: api),
    );
    await tester.pumpAndSettle();

    final searchBar = find.byKey(const ValueKey('search_bar_input'));
    expect(searchBar, findsOneWidget);

    await tester.tap(searchBar);
    await tester.pump();
    await tester.enterText(
      searchBar,
      'https://e621.net/posts/45678?q=fox#comment-9',
    );
    await tester.pump();

    // Quick-open card appears for the pasted URL.
    expect(
      find.byKey(const ValueKey('e621_url_quick_open_card')),
      findsOneWidget,
    );
    expect(find.text('Open Post #45678'), findsOneWidget);

    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.byType(PostViewerScreen), findsOneWidget);
    expect(
      stub.requests.any((r) => r.uri.path == '/posts/45678.json'),
      isTrue,
    );
    // Should NOT have sent the URL as a tags query.
    expect(
      stub.requests.any(
        (r) =>
            r.uri.path == '/posts.json' &&
            (r.uri.queryParameters['tags']?.contains('e621.net') ?? false),
      ),
      isFalse,
    );
  });

  testWidgets('pasting e621 post search URL and favorites URL runs decoded tag search', (
    tester,
  ) async {
    final (accounts, settings, api, stub, _) = await createEnv((options) async {
      return _jsonResponse([]);
    });

    await tester.pumpWidget(
      buildTestApp(accounts: accounts, settings: settings, api: api),
    );
    await tester.pumpAndSettle();

    final searchBar = find.byKey(const ValueKey('search_bar_input'));
    await tester.tap(searchBar);
    await tester.enterText(
      searchBar,
      'https://e621.net/posts?tags=fox+order%3Ascore',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(
      stub.requests.any(
        (r) =>
            r.uri.path == '/posts.json' &&
            (r.uri.queryParameters['tags']?.contains('fox order:score') ??
                false),
      ),
      isTrue,
    );

    await tester.tap(searchBar);
    await tester.enterText(
      searchBar,
      'https://e926.net/favorites?user_id=9876',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(
      stub.requests.any(
        (r) =>
            r.uri.path == '/posts.json' &&
            (r.uri.queryParameters['tags']?.contains('fav:9876') ?? false),
      ),
      isTrue,
    );
  });

  testWidgets('normal tag queries and source: metatags are NOT hijacked by URL router', (
    tester,
  ) async {
    final (accounts, settings, api, stub, _) = await createEnv((options) async {
      return _jsonResponse([]);
    });

    await tester.pumpWidget(
      buildTestApp(accounts: accounts, settings: settings, api: api),
    );
    await tester.pumpAndSettle();

    final searchBar = find.byKey(const ValueKey('search_bar_input'));
    await tester.tap(searchBar);
    await tester.enterText(searchBar, 'source:https://e621.net/posts/123');
    await tester.pump();

    expect(
      find.byKey(const ValueKey('e621_url_quick_open_card')),
      findsNothing,
    );

    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.byType(PostViewerScreen), findsNothing);
    expect(
      stub.requests.any(
        (r) =>
            r.uri.path == '/posts.json' &&
            (r.uri.queryParameters['tags']?.contains(
                  'source:https://e621.net/posts/123',
                ) ??
                false),
      ),
      isTrue,
    );
  });

  testWidgets('pasting deleted/offline post URL shows friendly SnackBar and does not crash', (
    tester,
  ) async {
    final (accounts, settings, api, _, _) = await createEnv((options) async {
      if (options.uri.path == '/posts/999999.json') {
        return _jsonResponse({'success': false, 'message': 'Not found'}, statusCode: 404);
      }
      return _jsonResponse([]);
    });

    await tester.pumpWidget(
      buildTestApp(accounts: accounts, settings: settings, api: api),
    );
    await tester.pumpAndSettle();

    final searchBar = find.byKey(const ValueKey('search_bar_input'));
    await tester.tap(searchBar);
    await tester.enterText(searchBar, 'https://e621.net/posts/999999');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.byType(PostViewerScreen), findsNothing);
    expect(find.byType(SnackBar), findsOneWidget);
  });

  testWidgets('pasting pool, wiki, user, forum topic, popular, and trends URLs opens matching native screens', (
    tester,
  ) async {
    final (accounts, settings, api, _, _) = await createEnv((options) async {
      final path = options.uri.path;
      if (path == '/pools/77.json') {
        return _jsonResponse({
          'id': 77,
          'name': 'Cool_Comic',
          'description': 'Comic pool',
          'post_ids': <int>[],
          'post_count': 0,
          'category': 'series',
          'is_active': true,
        });
      }
      if (path.startsWith('/wiki_pages/')) {
        return _jsonResponse({
          'id': 10,
          'title': 'fox',
          'body': 'A canine species.',
          'creator_id': 1,
          'other_names': <String>[],
        });
      }
      if (path == '/users/CoolUser.json') {
        return _jsonResponse({
          'id': 55,
          'name': 'CoolUser',
          'level': 20,
          'level_string': 'Member',
          'post_upload_count': 0,
          'favorite_count': 0,
          'positive_feedback_count': 0,
          'neutral_feedback_count': 0,
          'negative_feedback_count': 0,
        });
      }
      if (path == '/forum_topics/88.json') {
        return _jsonResponse({
          'id': 88,
          'title': 'General Thread',
          'category_id': 1,
          'response_count': 1,
          'is_sticky': false,
          'is_locked': false,
          'is_hidden': false,
        });
      }
      if (path == '/forum_posts.json') {
        return _jsonResponse([]);
      }
      if (path == '/popular.json') {
        return _jsonResponse({'posts': <Object>[]});
      }
      if (path == '/search_trends/rising.json') {
        return _jsonResponse({'rising': <Object>[]});
      }
      return _jsonResponse([]);
    });

    await tester.pumpWidget(
      buildTestApp(accounts: accounts, settings: settings, api: api),
    );
    await tester.pumpAndSettle();

    Future<void> submitAndExpect(String url, Type expectedScreen) async {
      final searchBar = find.byKey(const ValueKey('search_bar_input'));
      await tester.tap(searchBar);
      await tester.enterText(searchBar, url);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(find.byType(expectedScreen), findsOneWidget);
      Navigator.of(tester.element(find.byType(expectedScreen))).pop();
      await tester.pumpAndSettle();
    }

    await submitAndExpect('https://e621.net/pools/77', PoolDetailScreen);
    await submitAndExpect('https://e621.net/wiki_pages/fox', WikiArticleDetailScreen);
    await submitAndExpect('https://e621.net/users/CoolUser', UserProfileScreen);
    await submitAndExpect('https://e621.net/forum_topics/88', ForumTopicDetailScreen);
    await submitAndExpect('https://e621.net/posts/popular', PopularArchiveScreen);
    await submitAndExpect('https://e621.net/explore/posts/searches', SearchTrendsScreen);
  });

  testWidgets('tapping a tag inside a pushed screen pops back to SearchScreen and searches the tag', (
    tester,
  ) async {
    final (accounts, settings, api, stub, _) = await createEnv((options) async {
      if (options.uri.path == '/artists.json') {
        return _jsonResponse([
          {
            'id': 42,
            'name': 'cool_artist',
            'other_names': ['alias_one'],
            'group_name': '',
            'is_active': true,
            'is_locked': false,
            'urls': <Object>[],
          },
        ]);
      }
      return _jsonResponse([]);
    });

    await tester.pumpWidget(
      buildTestApp(accounts: accounts, settings: settings, api: api),
    );
    await tester.pumpAndSettle();

    // Navigate to ArtistsScreen via pasted e621 URL.
    final searchBar = find.byKey(const ValueKey('search_bar_input'));
    await tester.tap(searchBar);
    await tester.enterText(searchBar, 'https://e621.net/artists');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.byType(ArtistsScreen), findsOneWidget);

    // Tap the artist tag pill — should pop back to SearchScreen AND search `cool_artist`.
    final artistPill = find.byKey(const ValueKey('artist_tag_pill_42'));
    expect(artistPill, findsOneWidget);
    await tester.tap(artistPill);
    await tester.pumpAndSettle();

    expect(find.byType(ArtistsScreen), findsNothing);
    expect(
      stub.requests.any(
        (r) =>
            r.uri.path == '/posts.json' &&
            (r.uri.queryParameters['tags']?.contains('cool_artist') ?? false),
      ),
      isTrue,
    );
  });

  testWidgets('SearchTrendsScreen unfollow button removes followed tag through SearchScreen wiring', (
    tester,
  ) async {
    final (accounts, settings, api, _, _) = await createEnv((options) async {
      if (options.uri.path == '/search_trends/rising.json') {
        return _jsonResponse({
          'rising': [
            {
              'name': 'fox',
              'category': 5,
              'post_count': 1234,
            },
          ],
        });
      }
      return _jsonResponse([]);
    });

    final db = FollowedTagsDatabase.inMemory();
    final followedRepo = FollowedTagsRepository(
      accountRepository: accounts,
      settingsRepository: settings,
      apiClient: api,
      database: db,
    );
    addTearDown(() {
      followedRepo.dispose();
      db.close();
    });
    await followedRepo.initialize();
    await followedRepo.followTag('fox');
    expect(followedRepo.isFollowing('fox'), isTrue);

    await tester.pumpWidget(
      buildTestApp(
        accounts: accounts,
        settings: settings,
        api: api,
        followedTagsRepository: followedRepo,
      ),
    );
    await tester.pumpAndSettle();

    final searchBar = find.byKey(const ValueKey('search_bar_input'));
    await tester.tap(searchBar);
    await tester.enterText(searchBar, 'https://e621.net/explore/posts/searches');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.byType(SearchTrendsScreen), findsOneWidget);
    final unfollowButton = find.byIcon(Icons.bookmark_added_rounded);
    expect(unfollowButton, findsOneWidget);

    await tester.tap(unfollowButton);
    await tester.pumpAndSettle();

    expect(followedRepo.isFollowing('fox'), isFalse);
  });

  testWidgets('URL quick-open card renders cleanly across Light/Dark/AMOLED at 320x568 and 2.0x scale', (
    tester,
  ) async {
    final themes = [
      buildAppTheme(brightness: Brightness.light),
      buildAppTheme(brightness: Brightness.dark),
      buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
    ];

    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    for (final theme in themes) {
      final (accounts, settings, api, _, _) = await createEnv((options) async {
        return _jsonResponse([]);
      });
      await tester.pumpWidget(
        buildTestApp(
          accounts: accounts,
          settings: settings,
          api: api,
          theme: theme,
          textScale: 2.0,
        ),
      );
      await tester.pumpAndSettle();

      final searchBar = find.byKey(const ValueKey('search_bar_input'));
      await tester.tap(searchBar);
      await tester.enterText(
        searchBar,
        'https://e621.net/wiki_pages/very_long_wiki_article_title_for_narrow_viewport',
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('e621_url_quick_open_card')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    }
  });
}
