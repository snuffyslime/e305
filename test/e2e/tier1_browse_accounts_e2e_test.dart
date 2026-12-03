import 'package:e305/data/accounts/user_permissions.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/accounts/account_setup_screen.dart';
import 'package:e305/ui/accounts/site_settings_screen.dart';
import 'package:e305/ui/post_viewer/post_viewer_screen.dart';
import 'package:e305/ui/search/justified_post_grid.dart';
import 'package:e305/ui/search/post_grid_tile.dart';
import 'package:e305/ui/search/search_screen.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'harness/e2e_app_harness.dart';
import 'harness/fake_fixtures.dart';

void main() {
  group('Tier 1 — Area A: Browse & Search', () {
    testWidgets(
      'T1-A1: Initial search grid loads mode=extended and renders tiles with score & fav count',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.launchApp(tester);

        expect(find.byType(SearchScreen), findsOneWidget);
        expect(find.byType(PostGridTile), findsNWidgets(3));

        final getPosts = h.server.requestsFor('/posts.json', method: 'GET');
        expect(getPosts, isNotEmpty);
        expect(getPosts.last.queryParameters['mode'], 'extended');
        expect(getPosts.last.queryParameters['limit'], '100');
        expect(getPosts.last.queryParameters['page'], '1');
      },
    );

    testWidgets(
      'T1-A2: Typing tag query shows autocomplete suggestions and submitting updates grid',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.launchApp(tester);

        final searchInput = find.byKey(const ValueKey('search_bar_input'));
        await tester.enterText(searchInput, 'fox');
        await tester.pumpAndSettle();

        expect(find.text('fox_tail'), findsOneWidget);
        await tester.tap(find.text('fox_tail'));
        await tester.pumpAndSettle();

        final searchField = tester.widget<SearchBar>(searchInput);
        expect(searchField.controller?.text, 'fox_tail ');

        // Seed a post matching fox_tail so the submitted search returns it.
        h.server.e926.seedPost(
          FakeFixtures.extendedPost(
            id: 301,
            generalTags: ['fox_tail'],
            speciesTags: ['fox'],
          ),
        );

        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();

        final lastPostsReq = h.server
            .requestsFor('/posts.json', method: 'GET')
            .last;
        expect(lastPostsReq.queryParameters['tags'], contains('fox_tail'));
        expect(find.byType(PostGridTile), findsOneWidget);
      },
    );

    testWidgets(
      'T1-A3: FiltersSheet applies invisible Sort, Rating & File Type metatags cleanly',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.launchApp(tester);

        await tester.tap(find.byKey(const ValueKey('filters_button')));
        await tester.pumpAndSettle();

        // Sort Order -> double-tap Score chip to flip Score ↓ -> Score ↑ (order:score_asc)
        final scoreChip = find.byKey(const ValueKey('filter_order_score'));
        await tester.ensureVisible(scoreChip);
        await tester.tap(scoreChip);
        await tester.pumpAndSettle();
        await tester.tap(scoreChip);
        await tester.pumpAndSettle();

        // Rating -> Safe (directly inline)
        final safeChip = find.widgetWithText(FilterChip, 'Safe');
        await tester.ensureVisible(safeChip);
        await tester.tap(safeChip);
        await tester.pumpAndSettle();

        // File Type -> PNG (directly inline)
        final pngChip = find.widgetWithText(FilterChip, 'PNG');
        await tester.ensureVisible(pngChip);
        await tester.tap(pngChip);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Apply'));
        await tester.pumpAndSettle();

        // SearchBar text stays empty while outgoing query carries metatags.
        final searchField = tester.widget<SearchBar>(
          find.byKey(const ValueKey('search_bar_input')),
        );
        expect(searchField.controller?.text, isEmpty);

        final lastReq = h.server.requestsFor('/posts.json', method: 'GET').last;
        final tags = lastReq.queryParameters['tags'] ?? '';
        expect(tags, contains('order:score_asc'));
        expect(tags, contains('rating:s'));
        expect(tags, contains('type:png'));
      },
    );

    testWidgets(
      'T1-A4: Keyset paging next/prev, Jump-to-page numeric, and Count matching posts',
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        // Set small postsPerPage=2 in 1:1 Square paged mode so next page triggers b<lowestId>.
        await h.settingsRepository.load();
        await h.settingsRepository.setPostGridViewMode(
          PostGridViewMode.squarePaged,
        );
        await h.settingsRepository.setPostsPerPage(2);
        await h.launchApp(tester);

        expect(find.byType(PostGridTile), findsNWidgets(2));
        expect(find.text('Page 1'), findsOneWidget);

        // Next page uses keyset cursor b202 (since 203, 202 were on page 1).
        await tester.tap(find.byKey(const ValueKey('page_next_button')));
        await tester.pumpAndSettle();

        expect(find.text('Page 2'), findsOneWidget);
        final page2Req = h.server
            .requestsFor('/posts.json', method: 'GET')
            .last;
        expect(page2Req.queryParameters['page'], 'b202');
        expect(find.byType(PostGridTile), findsOneWidget);

        // Previous returns to cached Page 1 without issuing another page=1 call.
        final countBeforePrev = h.server
            .requestsFor('/posts.json', method: 'GET')
            .length;
        await tester.tap(find.byKey(const ValueKey('page_prev_button')));
        await tester.pumpAndSettle();
        expect(find.text('Page 1'), findsOneWidget);
        expect(
          h.server.requestsFor('/posts.json', method: 'GET').length,
          countBeforePrev,
        );

        // Tap Page 1 pill -> Count total matching posts & Jump to page 3.
        await tester.tap(find.byKey(const ValueKey('page_indicator_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Count total matching posts'));
        await tester.pumpAndSettle();
        expect(find.text('Matching posts: 3'), findsOneWidget);
        expect(
          h.server.requestsFor('/posts/count.json', method: 'GET'),
          isNotEmpty,
        );

        await tester.enterText(
          find.byKey(const ValueKey('jump_to_page_input')),
          '3',
        );
        await tester.tap(find.byKey(const ValueKey('jump_to_page_submit')));
        await tester.pumpAndSettle();
        expect(
          h.server
              .requestsFor('/posts.json', method: 'GET')
              .last
              .queryParameters['page'],
          '3',
        );
      },
    );

    testWidgets(
      'T1-A5: Hot feed uses order:hot and squareGridTiles toggles 1:1 grid ratio',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.launchApp(tester);

        await h.navigateDrawerSection(tester, 'hot');
        expect(find.text('Search hot posts'), findsOneWidget);
        expect(
          h.server
              .requestsFor('/posts.json', method: 'GET')
              .last
              .queryParameters['tags'],
          contains('order:hot'),
        );

        // Sort Order is hidden in FiltersSheet when browsing Hot.
        await tester.tap(find.byKey(const ValueKey('filters_button')));
        await tester.pumpAndSettle();
        expect(find.text('Sort Order'), findsNothing);
        await tester.tap(find.byIcon(Icons.close));
        await tester.pumpAndSettle();

        // Enable 1:1 square grid tiles via Settings -> Browsing.
        await h.openSettings(tester);
        await tester.tap(
          find.byKey(const ValueKey('settings_category_browsing')),
        );
        await tester.pumpAndSettle();
        final sqSwitch = find.byKey(
          const ValueKey('settings_square_grid_switch'),
        );
        await tester.ensureVisible(sqSwitch);
        await tester.tap(sqSwitch);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('settings_close_button')));
        await tester.pumpAndSettle();

        final grid = tester.widget<SliverJustifiedPostGrid>(
          find.byType(SliverJustifiedPostGrid),
        );
        expect(grid.forceSquare, isTrue);
      },
    );
  });

  group('Tier 1 — Area B: Hamburger Menu & Drawer Customization', () {
    testWidgets(
      'T1-B1: Default non-staff drawer hides staff queues and matches registry order',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.launchApp(tester);

        await h.openDrawer(tester);

        expect(h.findDrawerItem('search'), findsOneWidget);
        expect(h.findDrawerItem('feed'), findsOneWidget);
        expect(h.findDrawerItem('hot'), findsOneWidget);
        expect(h.findDrawerItem('favorites'), findsOneWidget);
        expect(h.findDrawerItem('followed_tags'), findsOneWidget);
        expect(h.findDrawerItem('pools'), findsOneWidget);
        expect(h.findDrawerItem('history'), findsOneWidget);
        expect(h.findDrawerItem('forums'), findsOneWidget);
        expect(h.findDrawerItem('settings'), findsOneWidget);
        // Staff queues must not appear for regular/anonymous users.
        expect(h.findDrawerItem('pending'), findsNothing);
        expect(h.findDrawerItem('modqueue'), findsNothing);

        // Verify top-to-bottom Y ordering of main visible items matches registry.
        final searchY = tester.getTopLeft(h.findDrawerItem('search')).dy;
        final feedY = tester.getTopLeft(h.findDrawerItem('feed')).dy;
        final hotY = tester.getTopLeft(h.findDrawerItem('hot')).dy;
        final favY = tester.getTopLeft(h.findDrawerItem('favorites')).dy;
        final poolsY = tester.getTopLeft(h.findDrawerItem('pools')).dy;
        final historyY = tester.getTopLeft(h.findDrawerItem('history')).dy;
        final forumsY = tester.getTopLeft(h.findDrawerItem('forums')).dy;
        final reverseY = tester
            .getTopLeft(h.findDrawerItem('reverse_search'))
            .dy;
        final settingsY = tester.getTopLeft(h.findDrawerItem('settings')).dy;
        final uploadY = tester.getTopLeft(h.findDrawerItem('upload_post')).dy;
        expect(searchY, lessThan(feedY));
        expect(feedY, lessThan(hotY));
        expect(hotY, lessThan(favY));
        expect(poolsY, lessThan(historyY));
        expect(historyY, lessThan(forumsY));
        expect(forumsY, lessThan(reverseY));
        expect(settingsY, lessThan(uploadY));
      },
    );

    testWidgets(
      'T1-B2: Drawer customization toggles visibility, persists order, and Reset restores defaults',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.launchApp(tester);

        await h.openSettings(tester);
        await tester.tap(
          find.byKey(const ValueKey('settings_category_browsing')),
        );
        await tester.pumpAndSettle();

        final menuTile = find.text('Hamburger menu');
        await tester.ensureVisible(menuTile);
        await tester.tap(menuTile);
        await tester.pumpAndSettle();

        // Hide Support e305
        final drawerList = find.byKey(
          const ValueKey('drawer_reorderable_list'),
        );
        await tester.drag(drawerList, const Offset(0, -250));
        await tester.pumpAndSettle();
        final supportToggle = find.byKey(
          const ValueKey('drawer_toggle_support'),
        );
        await tester.scrollUntilVisible(
          supportToggle,
          150,
          scrollable: find
              .descendant(of: drawerList, matching: find.byType(Scrollable))
              .first,
        );
        await tester.ensureVisible(supportToggle);
        await tester.pumpAndSettle();
        await tester.tap(supportToggle);
        await tester.pumpAndSettle();

        // Close customization & settings and inspect drawer.
        await tester.tap(find.byTooltip('Close').last);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('settings_close_button')));
        await tester.pumpAndSettle();

        await h.openDrawer(tester);
        expect(h.findDrawerItem('support'), findsNothing);

        // Re-open customization and Reset.
        await tester.tap(h.findDrawerItem('settings'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('settings_category_browsing')),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Hamburger menu'));
        await tester.tap(find.text('Hamburger menu'));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('drawer_reset_defaults_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Close').last);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('settings_close_button')));
        await tester.pumpAndSettle();

        await h.openDrawer(tester);
        final supportTile = h.findDrawerItem('support');
        await tester.ensureVisible(supportTile);
        expect(supportTile, findsOneWidget);
      },
    );

    testWidgets(
      'T1-B3: Expanding More selections in DrawerCustomizationSheet reveals Wiki and pins it to drawer',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.launchApp(tester);

        await h.openSettings(tester);
        await tester.tap(
          find.byKey(const ValueKey('settings_category_browsing')),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Hamburger menu'));
        await tester.tap(find.text('Hamburger menu'));
        await tester.pumpAndSettle();

        final drawerList = find.byKey(
          const ValueKey('drawer_reorderable_list'),
        );
        await tester.drag(drawerList, const Offset(0, -300));
        await tester.pumpAndSettle();
        final drawerScrollable = find
            .descendant(of: drawerList, matching: find.byType(Scrollable))
            .first;

        final moreHeader = find.byKey(
          const ValueKey('drawer_section_header_more_selections'),
        );
        await tester.scrollUntilVisible(
          moreHeader,
          200,
          scrollable: drawerScrollable,
        );
        await tester.ensureVisible(moreHeader);
        await tester.pumpAndSettle();
        await tester.tap(moreHeader);
        await tester.pumpAndSettle();

        await tester.drag(drawerList, const Offset(0, -250));
        await tester.pumpAndSettle();
        final wikiToggle = find.byKey(const ValueKey('drawer_toggle_wiki'));
        await tester.scrollUntilVisible(
          wikiToggle,
          200,
          scrollable: drawerScrollable,
        );
        await tester.ensureVisible(wikiToggle);
        await tester.pumpAndSettle();
        await tester.tap(wikiToggle);
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Close').last);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('settings_close_button')));
        await tester.pumpAndSettle();

        await h.openDrawer(tester);
        final wikiDrawerTile = h.findDrawerItem('wiki');
        await tester.scrollUntilVisible(
          wikiDrawerTile,
          200,
          scrollable: find.byType(Scrollable).last,
        );
        expect(wikiDrawerTile, findsOneWidget);
      },
    );

    testWidgets(
      'T1-B4: SearchBar quick-jump surfaces non-drawer sections like Wiki and navigates cleanly',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.launchApp(tester);

        await tester.enterText(
          find.byKey(const ValueKey('search_bar_input')),
          'wiki',
        );
        await tester.pumpAndSettle();

        expect(find.text('Open Wiki'), findsOneWidget);
        await tester.tap(find.text('Open Wiki'));
        await tester.pumpAndSettle();

        expect(find.text('Wiki'), findsWidgets);
        expect(
          h.server.requestsFor('/wiki_pages.json', method: 'GET'),
          isNotEmpty,
        );
      },
    );

    testWidgets(
      'T1-B5: leftHandedMode moves navigation drawer to endDrawer without breaking menu navigation',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.settingsRepository.load();
        await h.settingsRepository.setLeftHandedMode(true);
        await h.launchApp(tester);

        final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
        expect(scaffold.endDrawer, isNotNull);
        expect(scaffold.drawer, isNull);

        await h.openDrawer(tester);
        expect(h.findDrawerItem('hot'), findsOneWidget);
      },
    );
  });

  group('Tier 1 — Area C: Favorites & Votes', () {
    testWidgets(
      'T1-C1: Favorite & unfavorite post updates accurate favCount in viewer and grid',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.launchApp(tester);

        await h.tapGridPostAt(tester, 0);
        expect(find.byType(PostViewerScreen), findsOneWidget);
        expect(find.text('25'), findsWidgets); // post 203 initial favCount

        await tester.tap(find.byKey(const ValueKey('post_favorite_button')));
        await tester.pumpAndSettle();

        expect(
          h.server.requestsFor('/favorites.json', method: 'POST'),
          hasLength(1),
        );
        expect(find.text('26'), findsWidgets);

        // Return to grid and verify count synced on tile.
        await tester.pageBack();
        await tester.pumpAndSettle();
        final gridTile = tester.widget<PostGridTile>(
          find.byType(PostGridTile).first,
        );
        expect(gridTile.post.favCount, 26);
        expect(gridTile.post.isFavorited, isTrue);

        // Reopen and unfavorite -> reverts to 25.
        await h.tapGridPostAt(tester, 0);
        await tester.tap(find.byKey(const ValueKey('post_favorite_button')));
        await tester.pumpAndSettle();
        expect(
          h.server.requestsFor('/favorites/203.json', method: 'DELETE'),
          hasLength(1),
        );
        expect(find.text('25'), findsWidgets);
      },
    );

    testWidgets(
      'T1-C2: Upvote & downvote post in PostViewerScreen updates live score',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.launchApp(tester);

        await h.tapGridPostAt(tester, 0);
        expect(find.text('80'), findsWidgets); // post 203 scoreUp=80

        await tester.tap(find.byKey(const ValueKey('post_upvote_button')));
        await tester.pumpAndSettle();
        expect(
          h.server.requestsFor('/posts/203/votes.json', method: 'POST'),
          hasLength(1),
        );
        expect(find.text('81'), findsWidgets);

        await tester.tap(find.byKey(const ValueKey('post_downvote_button')));
        await tester.pumpAndSettle();
        expect(
          h.server.requestsFor('/posts/203/votes.json', method: 'POST'),
          hasLength(2),
        );
        // After switching upvote (+1) to downvote (-1), scoreUp returns to 80, down becomes -3
        expect(find.text('80'), findsWidgets);
      },
    );

    testWidgets(
      'T1-C3: Double-tap grid tile favorites and casts no_unvote upvote when upvoteOnFavorite is true',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.settingsRepository.load();
        await h.settingsRepository.setDoubleTapAction(DoubleTapAction.favorite);
        await h.settingsRepository.setUpvoteOnFavorite(true);
        await h.launchApp(tester);

        final firstTile = find.byType(PostGridTile).first;
        await tester.tap(firstTile);
        await tester.pump(const Duration(milliseconds: 40));
        await tester.tap(firstTile);
        await tester.pumpAndSettle();

        final favReqs = h.server.requestsFor('/favorites.json', method: 'POST');
        final voteReqs = h.server.requestsFor(
          '/posts/203/votes.json',
          method: 'POST',
        );
        expect(favReqs, hasLength(1));
        expect(voteReqs, hasLength(1));
        expect(voteReqs.single.queryParameters['score'], '1');
        expect(voteReqs.single.queryParameters['no_unvote'], 'true');
        final tile = tester.widget<PostGridTile>(firstTile);
        expect(tile.post.favCount, 26);
        expect(tile.post.isFavorited, isTrue);
        expect(tile.post.score, 79); // 80 - 2 + 1
      },
    );

    testWidgets(
      'T1-C4: Multi-select batch upvote & favorite/unfav clears selection cleanly',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.launchApp(tester);

        // Long-press first tile to enter selection mode, then tap second tile.
        await tester.longPress(find.byType(PostGridTile).at(0));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('batch_action_bar')), findsOneWidget);

        await tester.tap(find.byType(PostGridTile).at(1));
        await tester.pump(kDoubleTapTimeout);
        await tester.pumpAndSettle();
        expect(find.text('2 selected'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('batch_upvote_button')));
        await tester.pumpAndSettle();
        expect(h.server.requestsFor('/posts/203/votes.json'), hasLength(1));
        expect(h.server.requestsFor('/posts/202/votes.json'), hasLength(1));

        // Re-select both and batch favorite.
        await tester.longPress(find.byType(PostGridTile).at(0));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(PostGridTile).at(1));
        await tester.pump(kDoubleTapTimeout);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('batch_favorite_button')));
        await tester.pumpAndSettle();

        expect(
          h.server.requestsFor('/favorites.json', method: 'POST'),
          hasLength(2),
        );
        expect(find.byKey(const ValueKey('batch_action_bar')), findsNothing);
      },
    );

    testWidgets(
      'T1-C5: Favorites drawer feed on e621.net and PostFavoritersSheet list',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        h.server.e621.favoritesByUser['alice'] = {203};
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.launchApp(tester);

        await h.navigateDrawerSection(tester, 'favorites');
        expect(
          h.server.requestsFor('/favorites.json', method: 'GET'),
          isNotEmpty,
        );
        expect(find.byType(PostGridTile), findsOneWidget);

        await h.tapGridPostAt(tester, 0);
        final favsAction = find.byKey(const ValueKey('post_action_favoriters'));
        await tester.ensureVisible(favsAction);
        await tester.tap(favsAction);
        await tester.pumpAndSettle();

        expect(
          h.server.requestsFor('/posts/203/favorites.json', method: 'GET'),
          isNotEmpty,
        );
        expect(find.text('alice'), findsWidgets);
      },
    );
  });

  group('Tier 1 — Area H: Accounts & Site Settings', () {
    testWidgets(
      'T1-H1: First-run onboarding supports e926.net anonymous and signed-in auth headers',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.launchApp(tester);

        expect(find.byType(AccountSetupScreen), findsOneWidget);
        final siteField = tester.widget<TextField>(
          find.byKey(const ValueKey('site_url_field')),
        );
        expect(siteField.controller?.text, 'e926.net');

        await h.browseAnonymously(tester);
        expect(find.byType(SearchScreen), findsOneWidget);

        // Add signed-in e621.net account from drawer switcher.
        await h.openDrawer(tester);
        await tester.tap(find.byKey(const ValueKey('drawer_account_tile')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('add_account_button')));
        await tester.pumpAndSettle();

        await h.signInFromSetup(
          tester,
          host: 'e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        expect(find.byType(SearchScreen), findsOneWidget);
        final userVerify = h.server.requestsFor('/users/alice.json');
        expect(userVerify, isNotEmpty);
        expect(userVerify.last.headers['authorization'], startsWith('Basic '));
      },
    );

    testWidgets(
      'T1-H2: Multi-account switching reloads active host and deleting account updates active fallback',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.accountRepository.load();
        await h.settingsRepository.load();
        final first = await h.accountRepository.saveAndActivate(
          host: 'https://e926.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.accountRepository.saveAndActivate(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.launchApp(tester);

        // Switch back to e926.net account.
        await h.openDrawer(tester);
        await tester.tap(find.byKey(const ValueKey('drawer_account_tile')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('alice @ e926.net'));
        await tester.pumpAndSettle();

        expect(
          h.server.requestsFor('/posts.json', method: 'GET').last.host,
          'e926.net',
        );

        // Delete the e926 account -> falls back to e621.net.
        await h.openDrawer(tester);
        await tester.tap(find.byKey(const ValueKey('drawer_account_tile')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('delete_account_${first.id}')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('confirm_delete_account_button')),
        );
        await tester.pumpAndSettle();
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();

        expect(
          h.server.requestsFor('/posts.json', method: 'GET').last.host,
          'e621.net',
        );
      },
    );

    testWidgets(
      'T1-H3: Native SiteSettingsScreen loads /users/me.json and PATCHes minimal diff only',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.launchScreen(
          tester,
          SiteSettingsScreen(
            accountRepository: h.accountRepository,
            apiClient: h.apiClient,
          ),
        );

        expect(
          h.server.requestsFor('/users/me.json', method: 'GET'),
          isNotEmpty,
        );

        await tester.enterText(
          find.byKey(const ValueKey('site_settings_profile_about')),
          'Updated bio text',
        );
        await tester.pumpAndSettle();

        // Expand Website preferences and toggle Enable website autocomplete.
        final webPrefs = find.byKey(
          const ValueKey('site_settings_web_prefs_tile'),
        );
        await tester.ensureVisible(webPrefs);
        await tester.tap(webPrefs);
        await tester.pumpAndSettle();

        final autoSwitch = find.text('Enable website autocomplete');
        await tester.ensureVisible(autoSwitch);
        await tester.tap(autoSwitch);
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('site_settings_save_button')),
        );
        await tester.pumpAndSettle();

        final patches = h.server.requestsFor('/users/42.json', method: 'PATCH');
        expect(patches, hasLength(1));
        expect(patches.single.bodyFields.keys.toSet(), {
          'user[profile_about]',
          'user[enable_autocomplete]',
        });
        expect(
          patches.single.bodyFields['user[profile_about]'],
          'Updated bio text',
        );
        expect(patches.single.bodyFields['user[enable_autocomplete]'], 'false');
      },
    );

    testWidgets(
      'T1-H4: Janitor permissions show staff queues and has_mail shows unread mail badge',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        h.server.e621.seedUser(
          id: 77,
          username: 'janitor_user',
          apiKey: 'jan_key',
          level: 60,
          hasMail: true,
        );
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'janitor_user',
          apiKey: 'jan_key',
        );
        await h.launchApp(tester);

        // Badge on drawer_menu_button indicates unread mail.
        final badge = tester.widget<Badge>(
          find.descendant(
            of: find.byKey(const ValueKey('drawer_menu_button')),
            matching: find.byType(Badge),
          ),
        );
        expect(badge.isLabelVisible, isTrue);

        await h.openDrawer(tester);
        final drawerScroll = find
            .descendant(
              of: find.byType(NavigationDrawer),
              matching: find.byType(Scrollable),
            )
            .first;
        final pending = h.findDrawerItem('pending');
        await tester.scrollUntilVisible(pending, 150, scrollable: drawerScroll);
        expect(pending, findsOneWidget);
        final modqueue = h.findDrawerItem('modqueue');
        await tester.scrollUntilVisible(
          modqueue,
          150,
          scrollable: drawerScroll,
        );
        expect(modqueue, findsOneWidget);
        final staffWorkbench = h.findDrawerItem('staff_workbench');
        await tester.scrollUntilVisible(
          staffWorkbench,
          150,
          scrollable: drawerScroll,
        );
        expect(staffWorkbench, findsOneWidget);
      },
    );

    testWidgets(
      'T1-H5: Anonymous user sees sign-in prompt in Favorites and SiteSettingsScreen while signed-in loads data',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.launchApp(tester);

        await h.navigateDrawerSection(tester, 'favorites');
        expect(find.textContaining('Sign in'), findsWidgets);

        await h.launchScreen(
          tester,
          SiteSettingsScreen(
            accountRepository: h.accountRepository,
            apiClient: h.apiClient,
          ),
        );
        expect(
          find.byKey(const ValueKey('site_settings_sign_in_card')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'T1-H6: Staff UI is gated strictly by real server permissions while preserving userId, username, and hasMail',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        h.server.e621.seedUser(
          id: 42,
          username: 'alice',
          apiKey: 'secret_key',
          level: 20,
          hasMail: true,
        );
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        final perms = UserPermissionsController(
          accountRepository: h.accountRepository,
          fetchPermissions: (account) =>
              h.apiClient.fetchCurrentUser(account: account),
        );
        addTearDown(perms.dispose);

        await h.launchSearchScreen(tester, permissionsController: perms);

        // Regular Member does NOT get staff moderation access.
        expect(perms.permissions.canModerateQueue, isFalse);
        expect(perms.permissions.userId, 42);
        expect(perms.permissions.username, 'alice');
        expect(perms.permissions.hasMail, isTrue);

        await h.openDrawer(tester);
        expect(h.findDrawerItem('pending'), findsNothing);
        Navigator.of(tester.element(find.byType(NavigationDrawer))).pop();
        await tester.pumpAndSettle();

        // Promoting account to real Moderator unlocks staff UI while preserving identity & mail badge.
        h.server.e621.seedUser(
          id: 42,
          username: 'alice',
          apiKey: 'secret_key',
          level: 70,
          hasMail: true,
        );
        await tester.runAsync(() => perms.refresh());
        await tester.pumpAndSettle();

        expect(perms.permissions.canModerateQueue, isTrue);
        expect(perms.permissions.isModeratorPlus, isTrue);
        expect(perms.permissions.userId, 42);
        expect(perms.permissions.username, 'alice');
        expect(perms.permissions.hasMail, isTrue);

        // Unread mail badge remains visible and staff sections appear in drawer.
        final badge = tester.widget<Badge>(
          find.descendant(
            of: find.byKey(const ValueKey('drawer_menu_button')),
            matching: find.byType(Badge),
          ),
        );
        expect(badge.isLabelVisible, isTrue);

        await h.openDrawer(tester);
        final pending = h.findDrawerItem('pending');
        await tester.scrollUntilVisible(
          pending,
          150,
          scrollable: find
              .descendant(
                of: find.byType(NavigationDrawer),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expect(pending, findsOneWidget);
      },
    );
  });
}
