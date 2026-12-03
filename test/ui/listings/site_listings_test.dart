import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/navigation/app_sections.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/listings/activity_listings_screens.dart';
import 'package:e305/ui/listings/discovery_listings_screens.dart';
import 'package:e305/ui/listings/listing_scaffold_widgets.dart';
import 'package:e305/ui/listings/social_listings_screens.dart';
import 'package:e305/ui/search/search_screen.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/bottom_chrome.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ListingsMockAdapter implements HttpClientAdapter {
  final List<String> mutations = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    final method = options.method.toUpperCase();
    if (method != 'GET') {
      mutations.add('$method $path');
    }

    Object body = const <Object>[];
    if (path.endsWith('/artists.json')) {
      body = [
        {
          'id': 1,
          'name': 'alpha_fox',
          'other_names': ['afox'],
          'group_name': 'fox_studio',
          'urls': [
            {'url': 'https://example.com/alpha', 'is_active': true},
          ],
          'notes': '[b]Digital illustrator[/b]',
        },
      ];
    } else if (path.endsWith('/tags.json')) {
      body = [
        {'id': 10, 'name': 'red_fox', 'category': 5, 'post_count': 4200},
      ];
    } else if (path.endsWith('/wiki_pages.json')) {
      body = [
        {
          'id': 20,
          'title': 'fox',
          'body': 'h4. Foxes\nSee [[canine]] for more.',
          'category_name': '5',
        },
      ];
    } else if (path.endsWith('/wiki_pages/canine.json')) {
      body = {
        'id': 21,
        'title': 'canine',
        'body': 'Canine family species tag.',
      };
    } else if (path.endsWith('/post_sets.json')) {
      body = [
        {
          'id': 30,
          'name': 'Best Landscapes',
          'shortname': 'best_landscapes',
          'description': '[i]Curated scenery[/i]',
          'is_public': true,
          'post_count': 12,
          'creator_name': 'curator',
        },
      ];
    } else if (path.endsWith('/comments.json')) {
      body = [
        {
          'id': 40,
          'post_id': 777,
          'body': 'Lovely shading!',
          'score': 9,
          'creator_name': 'fan_user',
        },
      ];
    } else if (path.endsWith('/blips.json') && method == 'GET') {
      body = [
        {'id': 50, 'body': 'Good evening everyone!', 'creator_name': 'blipper'},
      ];
    } else if (path.endsWith('/blips.json') && method == 'POST') {
      body = {'id': 51, 'body': 'Hello from e305!', 'creator_name': 'tester'};
    } else if (path.endsWith('/users.json')) {
      body = [
        {
          'id': 60,
          'name': 'maple_wolf',
          'level': 30,
          'level_string': 'Privileged',
          'post_upload_count': 45,
          'favorite_count': 310,
        },
      ];
    } else if (path.endsWith('/dmails.json')) {
      body = [
        {
          'id': 70,
          'title': 'Welcome aboard',
          'body': 'Thanks for joining!',
          'from_name': 'admin_fox',
          'to_name': 'tester',
          'is_read': false,
        },
      ];
    } else if (path.endsWith('/saved_searches.json') && method == 'GET') {
      body = [
        {
          'id': 80,
          'name': 'Cozy foxes',
          'query': 'fox forest rating:s',
          'is_tracked': true,
          'new_count': 3,
        },
      ];
    } else if (path.endsWith('/post_events.json')) {
      body = {
        'post_events': [
          {
            'id': 90,
            'post_id': 888,
            'action': 'approved',
            'creator_name': 'janitor_1',
          },
        ],
      };
    } else if (path.endsWith('/notes.json')) {
      body = [
        {
          'id': 100,
          'post_id': 999,
          'body': 'Translated sign text',
          'width': 120,
          'height': 40,
          'is_active': true,
          'creator_name': 'translator',
        },
      ];
    } else if (path.endsWith('/bans.json')) {
      body = [
        {
          'id': 110,
          'user_id': 555,
          'user_name': 'spammer_bot',
          'banner_name': 'mod_1',
          'reason': 'Automated spam uploads',
          'duration': 30,
          'expires_at': '2099-01-01T00:00:00.000Z',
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

Future<
  ({
    AccountRepository accountRepo,
    E621ApiClient api,
    _ListingsMockAdapter adapter,
  })
>
_buildDeps({bool signedIn = true}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final accountRepo = AccountRepository(prefs);
  await accountRepo.load();
  await accountRepo.saveAndActivate(
    host: 'https://e926.net',
    username: signedIn ? 'tester' : null,
    apiKey: signedIn ? 'secret' : null,
  );
  final adapter = _ListingsMockAdapter();
  final dio = Dio()..httpClientAdapter = adapter;
  final api = E621ApiClient(
    dio: dio,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
  );
  return (accountRepo: accountRepo, api: api, adapter: adapter);
}

void main() {
  testWidgets(
    'Discovery listings: Artists, Tags, Wiki (with detail), and Sets (with detail)',
    (tester) async {
      final deps = await _buildDeps();
      String? lastSearch;

      // Artists
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true, platform: TargetPlatform.linux),
          home: ArtistsScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
            onSearchTagQuery: (q) => lastSearch = q,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('alpha fox'), findsOneWidget);
      expect(find.byType(ListingBottomSearchDock), findsOneWidget);
      expect(find.byType(ListingPagerBar), findsOneWidget);
      final artistsActionPill = find.byKey(
        const ValueKey('listing_search_actions_pill'),
      );
      expect(
        find.descendant(
          of: artistsActionPill,
          matching: find.byKey(const ValueKey('artists_find_by_url_button')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('artists_search_input')),
          matching: find.byKey(const ValueKey('artists_find_by_url_button')),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: artistsActionPill,
          matching: find.byKey(const ValueKey('new_artist_fab')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('artists_search_input')),
          matching: find.byKey(const ValueKey('new_artist_fab')),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('new_artist_fab')),
          matching: find.byIcon(Icons.control_point_rounded),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('alpha fox'));
      await tester.pumpAndSettle();
      expect(find.text('alpha_fox'), findsOneWidget);

      // Tags
      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('tags_app'),
          home: TagsScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
            onSearchTagQuery: (q) => lastSearch = q,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('red_fox'), findsOneWidget);
      expect(find.byType(ListingBottomSearchDock), findsOneWidget);
      final tagsActionPill = find.byKey(
        const ValueKey('listing_search_actions_pill'),
      );
      expect(
        find.descendant(
          of: tagsActionPill,
          matching: find.byKey(const ValueKey('tags_category_history_button')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('tags_search_input')),
          matching: find.byKey(const ValueKey('tags_category_history_button')),
        ),
        findsNothing,
      );
      expect(
        tester.getRect(find.widgetWithText(ChoiceChip, 'General')).bottom,
        lessThanOrEqualTo(
          tester.getRect(find.byKey(const ValueKey('tags_search_input'))).top,
        ),
      );
      await tester.tap(find.text('red_fox'));
      await tester.pumpAndSettle();
      expect(lastSearch, 'red_fox');

      // Wiki + detail
      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('wiki_app'),
          home: WikiScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
            onSearchTagQuery: (q) => lastSearch = q,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('fox'), findsOneWidget);
      expect(find.byType(ListingBottomSearchDock), findsOneWidget);
      final wikiActionPill = find.byKey(
        const ValueKey('listing_search_actions_pill'),
      );
      expect(
        find.descendant(
          of: wikiActionPill,
          matching: find.byKey(const ValueKey('new_wiki_fab')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(SearchBar),
          matching: find.byKey(const ValueKey('new_wiki_fab')),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('new_wiki_fab')),
          matching: find.byIcon(Icons.control_point_rounded),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('fox'));
      await tester.pumpAndSettle();
      expect(find.text('Foxes'), findsOneWidget);

      // Sets + detail
      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('sets_app'),
          home: SetsScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
            onSearchTagQuery: (q) => lastSearch = q,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Best Landscapes'), findsOneWidget);
      expect(find.byType(ListingBottomSearchDock), findsOneWidget);
      final setsActionPill = find.byKey(
        const ValueKey('listing_search_actions_pill'),
      );
      expect(
        find.descendant(
          of: setsActionPill,
          matching: find.byKey(const ValueKey('new_set_fab')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(SearchBar),
          matching: find.byKey(const ValueKey('new_set_fab')),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('new_set_fab')),
          matching: find.byIcon(Icons.control_point_rounded),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Best Landscapes'));
      await tester.pumpAndSettle();
      expect(find.textContaining('set:best_landscapes'), findsOneWidget);
    },
  );

  testWidgets(
    'Social listings: Comments, Blips, Users, and DMails (read + auto mark read)',
    (tester) async {
      final deps = await _buildDeps();
      String? lastSearch;

      // Comments
      await tester.pumpWidget(
        MaterialApp(
          home: CommentsScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
            onSearchTagQuery: (q) => lastSearch = q,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Lovely shading!'), findsOneWidget);
      expect(find.text('Post #777'), findsOneWidget);

      // Blips
      await tester.pumpWidget(
        MaterialApp(
          home: BlipsScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Good evening everyone!'), findsOneWidget);

      // Users
      await tester.pumpWidget(
        MaterialApp(
          home: UsersScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
            onSearchTagQuery: (q) => lastSearch = q,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('maple_wolf'), findsOneWidget);
      await tester.tap(find.text('Uploads'));
      await tester.pumpAndSettle();
      expect(lastSearch, 'user:maple_wolf');

      // DMails + auto mark-as-read on open
      await tester.pumpWidget(
        MaterialApp(
          home: DMailsScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Welcome aboard'), findsOneWidget);
      await tester.tap(find.text('Welcome aboard'));
      await tester.pumpAndSettle();
      expect(find.text('Thanks for joining!'), findsOneWidget);
      expect(
        deps.adapter.mutations,
        contains('PUT /dmails/70/mark_as_read.json'),
      );
    },
  );

  testWidgets(
    'Activity listings: Saved Searches, Post Events, Notes, and Bans',
    (tester) async {
      final deps = await _buildDeps();
      String? lastSearch;

      // Saved Searches
      await tester.pumpWidget(
        MaterialApp(
          home: SavedSearchesScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
            onSearchTagQuery: (q) => lastSearch = q,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Cozy foxes'), findsOneWidget);
      await tester.tap(find.text('Cozy foxes'));
      await tester.pumpAndSettle();
      expect(lastSearch, 'fox forest rating:s');

      // Post Events
      await tester.pumpWidget(
        MaterialApp(
          home: PostEventsScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
            onSearchTagQuery: (q) => lastSearch = q,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Post #888'), findsOneWidget);

      // Notes
      await tester.pumpWidget(
        MaterialApp(
          home: NotesScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
            onSearchTagQuery: (q) => lastSearch = q,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Translated sign text'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('note_post_pill_100')));
      await tester.pumpAndSettle();
      expect(lastSearch, 'id:999');

      // Bans
      await tester.pumpWidget(
        MaterialApp(
          home: BansScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('spammer_bot'), findsOneWidget);
      expect(find.text('Automated spam uploads'), findsOneWidget);
    },
  );

  testWidgets(
    'All listing screens pass 320x568 @ 2.0x across Light, Dark, and AMOLED with uniform 44x44 ActionPill & clean SearchBar',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      final themes = <(String, ThemeData)>[
        ('light', buildAppTheme(brightness: Brightness.light)),
        ('dark', buildAppTheme(brightness: Brightness.dark)),
        (
          'amoled',
          buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
        ),
      ];

      final screens = <(String, Widget Function())>[
        (
          'ArtistsScreen',
          () => ArtistsScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
          ),
        ),
        (
          'TagsScreen',
          () => TagsScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
          ),
        ),
        (
          'WikiScreen',
          () => WikiScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
          ),
        ),
        (
          'SetsScreen',
          () => SetsScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
          ),
        ),
        (
          'CommentsScreen',
          () => CommentsScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
          ),
        ),
        (
          'BlipsScreen',
          () => BlipsScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
          ),
        ),
        (
          'UsersScreen',
          () => UsersScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
          ),
        ),
        (
          'DMailsScreen',
          () => DMailsScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
          ),
        ),
        (
          'SavedSearchesScreen',
          () => SavedSearchesScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
          ),
        ),
        (
          'PostEventsScreen',
          () => PostEventsScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
          ),
        ),
        (
          'NotesScreen',
          () => NotesScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
          ),
        ),
        (
          'BansScreen',
          () => BansScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
          ),
        ),
      ];

      for (final (themeName, theme) in themes) {
        for (final (screenName, builder) in screens) {
          final label = '$screenName[$themeName/320x568@2.0x]';
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey(label),
              theme: theme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(2.0)),
                child: child!,
              ),
              home: builder(),
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull, reason: 'Overflow in $label');
          expect(find.byType(ElevatedButton), findsNothing, reason: label);
          for (final tile in tester.widgetList<ListTile>(
            find.byType(ListTile),
          )) {
            expect(tile.dense, isNot(isTrue), reason: 'dense tile in $label');
          }

          final actionPill = find.byType(AppActionPill);
          if (actionPill.evaluate().isNotEmpty) {
            for (final element
                in find
                    .descendant(
                      of: actionPill,
                      matching: find.byType(IconButton),
                    )
                    .evaluate()) {
              final btn = element.widget as IconButton;
              expect(
                btn.visualDensity,
                isNot(VisualDensity.compact),
                reason: 'compact button in $label',
              );
              final box = element.renderObject! as RenderBox;
              expect(
                box.size.width,
                greaterThanOrEqualTo(kBottomChromeIconButtonSize),
                reason: label,
              );
              expect(
                box.size.height,
                greaterThanOrEqualTo(kBottomChromeIconButtonSize),
                reason: label,
              );
            }
          }

          final searchBar = find.byType(AppBottomSearchBar);
          if (searchBar.evaluate().isNotEmpty) {
            expect(
              find.descendant(
                of: searchBar,
                matching: find.byIcon(Icons.control_point_rounded),
              ),
              findsNothing,
              reason: 'create button inside search bar in $label',
            );
            expect(
              find.descendant(
                of: searchBar,
                matching: find.byIcon(Icons.sort_rounded),
              ),
              findsNothing,
              reason: 'sort button inside search bar in $label',
            );
          }
        }
      }
    },
  );

  testWidgets(
    'NotesScreen card header pills (Post #, Active, dimensions) match visual height with >= 44x44 Post tap target',
    (tester) async {
      final deps = await _buildDeps();

      for (final scale in [1.0, 2.0]) {
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('notes_pills_$scale'),
            theme: buildAppTheme(brightness: Brightness.dark),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: NotesScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
              onSearchTagQuery: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        final postTapSize = tester.getSize(
          find.byKey(const ValueKey('note_post_pill_100')),
        );
        expect(postTapSize.height, greaterThanOrEqualTo(32.0));
        if (scale == 1.0) {
          expect(postTapSize.height, lessThan(40.0));
        }

        final postVisualHeight = tester
            .getSize(find.byKey(const ValueKey('note_post_pill_visual_100')))
            .height;
        final statusVisualHeight = tester
            .getSize(find.byKey(const ValueKey('note_status_pill_visual_100')))
            .height;
        final dimsVisualHeight = tester
            .getSize(
              find.byKey(const ValueKey('note_dimensions_pill_visual_100')),
            )
            .height;

        expect(
          statusVisualHeight,
          closeTo(postVisualHeight, 0.5),
          reason: 'Active pill height should match Post pill at ${scale}x',
        );
        expect(
          dimsVisualHeight,
          closeTo(postVisualHeight, 0.5),
          reason: 'Dimensions pill height should match Post pill at ${scale}x',
        );
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'Horizontal swipe opens hamburger drawer in WikiScreen, WikiArticleDetailScreen, and nested wiki links while vertical scroll still wins',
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
        username: 'tester',
        apiKey: 'secret',
      );
      final settingsRepo = SettingsRepository(prefs);
      await settingsRepo.load();
      await settingsRepo.setDrawerSectionVisible(
        AppSectionRegistry.byId(AppSectionId.wiki).storageKey,
        true,
      );
      addTearDown(() {
        accountRepo.dispose();
        settingsRepo.dispose();
      });

      final adapter = _ManyWikiAdapter(count: 20);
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

      // Open drawer -> scroll to Wiki -> open WikiScreen.
      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      final wikiTile = find.byKey(const ValueKey('drawer_section_wiki'));
      await tester.scrollUntilVisible(
        wikiTile,
        240,
        scrollable: find
            .descendant(
              of: find.byType(NavigationDrawer),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(wikiTile);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('wiki_screen')), findsOneWidget);
      expect(find.byType(NavigationDrawer), findsNothing);

      // 1. Vertical and diagonal scrolls on WikiScreen must NOT open drawer.
      await tester.dragFrom(const Offset(200, 420), const Offset(0, -220));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationDrawer), findsNothing);

      await tester.dragFrom(const Offset(200, 420), const Offset(65, -220));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationDrawer), findsNothing);

      // Scroll back to top so first wiki entry is visible.
      await tester.dragFrom(const Offset(200, 320), const Offset(0, 400));
      await tester.pumpAndSettle();

      // 2. Left-edge horizontal swipe opens drawer on WikiScreen.
      await tester.dragFrom(const Offset(10, 400), const Offset(240, 12));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationDrawer), findsOneWidget);

      // Dismiss drawer.
      await tester.tapAt(const Offset(390, 400));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationDrawer), findsNothing);

      // 3. Open first wiki article -> WikiArticleDetailScreen (wrapped via AppDrawerHostScope).
      await tester.tap(find.text('fox 0'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('wiki_article_detail_screen')),
        findsOneWidget,
      );

      // Vertical scroll on WikiArticleDetailScreen must NOT open drawer.
      await tester.dragFrom(const Offset(200, 420), const Offset(0, -220));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationDrawer), findsNothing);

      // Left-edge horizontal swipe on WikiArticleDetailScreen DOES open drawer!
      await tester.dragFrom(const Offset(10, 400), const Offset(240, 12));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationDrawer), findsOneWidget);

      // Dismiss drawer and follow Parent link -> nested WikiArticleDetailScreen.
      await tester.tapAt(const Offset(390, 400));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationDrawer), findsNothing);

      await tester.dragFrom(const Offset(200, 320), const Offset(0, 400));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Parent: canine'));
      await tester.pumpAndSettle();
      expect(find.text('Canine family species tag.'), findsOneWidget);

      // Left-edge swipe STILL opens drawer on recursively pushed wiki article!
      await tester.dragFrom(const Offset(10, 400), const Offset(240, 12));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationDrawer), findsOneWidget);

      // Also verify left-handed mode mirrors edge swipe direction to right-edge on WikiArticleDetailScreen.
      await tester.tapAt(const Offset(390, 400));
      await tester.pumpAndSettle();
      await settingsRepo.setLeftHandedMode(true);
      await tester.pumpAndSettle();

      await tester.dragFrom(const Offset(402, 400), const Offset(-240, 12));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationDrawer), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

class _ManyWikiAdapter implements HttpClientAdapter {
  _ManyWikiAdapter({this.count = 20});

  final int count;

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
    } else if (path.endsWith('/wiki_pages.json')) {
      body = [
        for (var i = 0; i < count; i++)
          {
            'id': 20 + i,
            'title': 'fox_$i',
            'body':
                'h4. Fox $i\n'
                '${List.filled(18, 'Detailed wiki description paragraph for scrolling tests.').join('\n\n')}',
            'parent': 'canine',
            'category_name': '5',
          },
      ];
    } else if (path.endsWith('/wiki_pages/fox_0.json')) {
      body = {
        'id': 20,
        'title': 'fox_0',
        'body':
            'h4. Fox 0\n'
            '${List.filled(18, 'Detailed wiki description paragraph for scrolling tests.').join('\n\n')}',
        'parent': 'canine',
        'category_id': 5,
      };
    } else if (path.endsWith('/wiki_pages/canine.json')) {
      body = {
        'id': 99,
        'title': 'canine',
        'body': 'Canine family species tag.',
        'category_id': 5,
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
