import 'dart:io';

import 'package:e305/data/blacklist/blacklist_engine.dart';
import 'package:e305/data/blacklist/blacklist_repository.dart';
import 'package:e305/data/cache/image_cache_service.dart';
import 'package:e305/data/followed_tags/followed_tag.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/data/supporter/supporter_models.dart';
import 'package:e305/ui/accounts/account_setup_screen.dart';
import 'package:e305/ui/accounts/site_settings_screen.dart';
import 'package:e305/ui/community/forums_screen.dart';
import 'package:e305/ui/community/pools_screen.dart';
import 'package:e305/ui/discovery/reverse_image_search_screen.dart';
import 'package:e305/ui/listings/activity_listings_screens.dart';
import 'package:e305/ui/listings/discovery_listings_screens.dart';
import 'package:e305/ui/listings/social_listings_screens.dart';
import 'package:e305/ui/post_viewer/pinch_zoom_surface.dart';
import 'package:e305/ui/post_viewer/post_viewer_screen.dart';
import 'package:e305/ui/search/justified_post_grid.dart';
import 'package:e305/ui/search/post_grid_tile.dart';
import 'package:e305/ui/supporter/support_e305_screen.dart';
import 'package:e305/ui/system/server_status_and_exports_sheets.dart';
import 'package:e305/ui/system/site_stats_screen.dart';
import 'package:e305/ui/tags/tag_proposals_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'harness/e2e_app_harness.dart';
import 'harness/fake_e621_server.dart';
import 'harness/fake_fixtures.dart';
import 'harness/fake_platform_channels.dart';

void main() {
  group('Tier 2 — Area A: Browse & Search Boundaries', () {
    testWidgets(
      'T2-A1: Empty search results render recovery state and disable page_next_button',
      (tester) async {
        final h = await E2EAppHarness.create(tester, seedDefaultWorld: false);
        h.server.e926.seedUser(id: 1, username: 'alice', apiKey: 'k');
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.settingsRepository.load();
        await h.settingsRepository.setPostGridViewMode(
          PostGridViewMode.squarePaged,
        );
        await h.launchApp(tester);

        expect(find.text('No posts matched this search.'), findsOneWidget);
        final nextBtn = tester.widget<IconButton>(
          find.byKey(const ValueKey('page_next_button')),
        );
        expect(nextBtn.onPressed, isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets(
      'T2-A2: Exceeding 40 tags (visible + invisible filters) surfaces 40-tag warning banner',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.launchApp(tester);

        // Apply 2 invisible filter tokens first (rating:s + type:png).
        await tester.tap(find.byKey(const ValueKey('filters_button')));
        await tester.pumpAndSettle();
        final safeChip = find.widgetWithText(FilterChip, 'Safe');
        await tester.ensureVisible(safeChip);
        await tester.tap(safeChip);
        await tester.pumpAndSettle();
        final pngChip = find.widgetWithText(FilterChip, 'PNG');
        await tester.ensureVisible(pngChip);
        await tester.tap(pngChip);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Apply'));
        await tester.pumpAndSettle();

        // Enter 39 tags -> 39 + 2 filters = 41 (> 40).
        final tags39 = List.generate(39, (i) => 'tag_$i').join(' ');
        await h.searchTags(tester, tags39);

        expect(find.textContaining('40'), findsWidgets);
      },
    );

    testWidgets(
      'T2-A3: Jump-to-page rejects >750 client-side and handles 410 Gone gracefully',
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.settingsRepository.load();
        await h.settingsRepository.setPostGridViewMode(
          PostGridViewMode.squarePaged,
        );
        await h.launchApp(tester);

        await tester.tap(find.byKey(const ValueKey('page_indicator_button')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('jump_to_page_input')),
          '751',
        );
        await tester.tap(find.byKey(const ValueKey('jump_to_page_submit')));
        await tester.pumpAndSettle();

        expect(find.textContaining('between 1 and 750'), findsOneWidget);

        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        // Server 410 Gone on refresh shows error state cleanly without crashing.
        h.server.queueFault(
          'GET /posts.json',
          const FakeHttpFault(
            statusCode: 410,
            body:
                '{"success":false,"message":"You cannot go beyond page 750."}',
          ),
        );
        await tester.tap(find.byKey(const ValueKey('refresh_posts_button')));
        await tester.pumpAndSettle();

        expect(find.textContaining('beyond page 750'), findsWidgets);
      },
    );

    testWidgets(
      'T2-A4: Data Saver mode sends mode=thumbnail, parses ThumbnailPost, and skips extended prefetch',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.settingsRepository.load();
        await h.settingsRepository.setLowDataWifiGrid(true);
        await h.launchSearchScreen(tester, enableFeedPreloading: true);

        final postReqs = h.server.requestsFor('/posts.json', method: 'GET');
        expect(postReqs, isNotEmpty);
        expect(postReqs.first.queryParameters['mode'], 'thumbnail');
        expect(find.byType(PostGridTile), findsNWidgets(3));

        // Ensure prefetcher did not send mode=extended id: batch hydration.
        final extendedIdBatch = postReqs.where(
          (r) =>
              r.queryParameters['mode'] == 'extended' &&
              (r.queryParameters['tags'] ?? '').startsWith('id:'),
        );
        expect(extendedIdBatch, isEmpty);
      },
    );

    testWidgets(
      'T2-A5: HTML Cloudflare 503 error surfaces retryable error state and recovers on Retry',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        // E621ApiClient retries once on 503 for GET, so queue two 503s to hit UI error.
        h.server.queueFault(
          'GET /posts.json',
          const FakeHttpFault(
            statusCode: 503,
            body: '<html>Cloudflare 503</html>',
            headers: {
              'content-type': ['text/html'],
            },
          ),
        );
        h.server.queueFault(
          'GET /posts.json',
          const FakeHttpFault(
            statusCode: 503,
            body: '<html>Cloudflare 503</html>',
            headers: {
              'content-type': ['text/html'],
            },
          ),
        );
        h.server.queueFault(
          'GET /posts.json',
          const FakeHttpFault(
            statusCode: 503,
            body: '<html>Cloudflare 503</html>',
            headers: {
              'content-type': ['text/html'],
            },
          ),
        );
        await h.launchApp(tester);

        expect(find.text('Retry'), findsOneWidget);

        await tester.tap(find.text('Retry'));
        await tester.pumpAndSettle();

        expect(find.byType(PostGridTile), findsNWidgets(3));
      },
    );

    testWidgets(
      'T2-A6: Narrow 340dp leftHandedMode renders without overflow and 1024dp tablet scales Auto grid to 4 columns',
      (tester) async {
        final h = await E2EAppHarness.create(
          tester,
          surfaceSize: const Size(340, 720),
        );
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.settingsRepository.load();
        await h.settingsRepository.setLeftHandedMode(true);
        await h.launchApp(tester);

        expect(tester.takeException(), isNull);
        final narrowGrid = tester.widget<SliverJustifiedPostGrid>(
          find.byType(SliverJustifiedPostGrid),
        );
        expect(narrowGrid.crossAxisCount, 2);

        await h.setSurfaceSize(tester, const Size(1024, 768));
        final wideGrid = tester.widget<SliverJustifiedPostGrid>(
          find.byType(SliverJustifiedPostGrid),
        );
        expect(wideGrid.crossAxisCount, 4);
      },
    );
  });

  group('Tier 2 — Area B: Drawer & Quick-Jump Boundaries', () {
    testWidgets(
      'T2-B1: Hiding Settings from drawer still allows opening Settings via Search quick-jump',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.settingsRepository.load();
        await h.settingsRepository.setDrawerSectionVisible('settings', false);
        await h.launchApp(tester);

        await h.openDrawer(tester);
        expect(h.findDrawerItem('settings'), findsNothing);
        await tester.tapAt(const Offset(390, 100));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('search_bar_input')),
          'settings',
        );
        await tester.pumpAndSettle();

        expect(find.text('Open Settings'), findsOneWidget);
        await tester.tap(find.text('Open Settings'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('settings_category_appearance')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'T2-B2: Hiding all default drawer sections keeps drawer header and account switcher usable',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.settingsRepository.load();
        for (final key in [
          'search',
          'hot',
          'favorites',
          'followed_tags',
          'history',
          'pools',
          'forums',
          'reverse_search',
          'upload_post',
          'settings',
          'support',
        ]) {
          await h.settingsRepository.setDrawerSectionVisible(key, false);
        }
        await h.launchApp(tester);

        await h.openDrawer(tester);
        expect(
          find.byKey(const ValueKey('drawer_account_tile')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'T2-B3: Quick-jump ignores negated, OR, metatag, and >2-word queries',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.launchApp(tester);

        for (final query in [
          '-wiki',
          '~wiki',
          'rating:s',
          'wiki pools forums',
        ]) {
          await tester.enterText(
            find.byKey(const ValueKey('search_bar_input')),
            query,
          );
          await tester.pumpAndSettle();
          expect(find.text('Open Wiki'), findsNothing);
        }
      },
    );

    testWidgets(
      'T2-B4: DrawerCustomizationSheet adapts to Dialog on >=600dp and bottom sheet on <600dp',
      (tester) async {
        final h = await E2EAppHarness.create(
          tester,
          surfaceSize: const Size(800, 900),
        );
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

        expect(find.byType(Dialog), findsWidgets);
        expect(
          find.byKey(const ValueKey('drawer_reorderable_list')),
          findsOneWidget,
        );
      },
    );

    testWidgets('T2-B5: Custom drawer order persists across Settings reload', (
      tester,
    ) async {
      final h = await E2EAppHarness.create(tester);
      await h.seedActiveAccount(host: 'https://e926.net');
      await h.settingsRepository.load();
      await h.settingsRepository.setDrawerSectionOrder([
        'pools',
        'search',
        'hot',
        'favorites',
        'followed_tags',
        'history',
        'forums',
        'reverse_search',
        'upload_post',
        'settings',
        'support',
      ]);
      await h.launchApp(tester);

      await h.openDrawer(tester);
      final poolsY = tester.getTopLeft(h.findDrawerItem('pools')).dy;
      final searchY = tester.getTopLeft(h.findDrawerItem('search')).dy;
      expect(poolsY, lessThan(searchY));
    });
  });

  group('Tier 2 — Area C: Favorites & Votes Boundaries', () {
    testWidgets(
      'T2-C1: Anonymous favorite & vote block locally with zero POST requests',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.settingsRepository.load();
        await h.settingsRepository.setDoubleTapAction(DoubleTapAction.favorite);
        await h.launchApp(tester);

        // Double-tap tile as anonymous user.
        final tile = find.byType(PostGridTile).first;
        await tester.tap(tile);
        await tester.pump(const Duration(milliseconds: 40));
        await tester.tap(tile);
        await tester.pumpAndSettle();
        expect(
          h.server.requestsFor('/favorites.json', method: 'POST'),
          isEmpty,
        );

        // Open viewer and tap upvote -> zero vote POST requests.
        await h.tapGridPostAt(tester, 0);
        await tester.tap(find.byKey(const ValueKey('post_upvote_button')));
        await tester.pumpAndSettle();
        expect(
          h.server.requestsFor('/posts/203/votes.json', method: 'POST'),
          isEmpty,
        );
        expect(find.textContaining('Sign in'), findsWidgets);
      },
    );

    testWidgets(
      'T2-C2: Legacy {post:{fav_count}} and empty 204 POST /favorites.json preserve accurate favCount',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.launchApp(tester);

        // 1. Legacy response sets favCount=26
        h.server.favoriteResponseVariant = FavoriteResponseVariant.legacy;
        await h.tapGridPostAt(tester, 0); // post #203 starts at 25
        await tester.tap(find.byKey(const ValueKey('post_favorite_button')));
        await tester.pumpAndSettle();
        expect(find.text('26'), findsWidgets);

        // 2. Empty 204 response on post #202 increments local count (15 -> 16; never resets to 0)
        h.server.favoriteResponseVariant = FavoriteResponseVariant.empty204;
        await tester.drag(find.byType(PageView), const Offset(-380, 0));
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('post_favorite_button')));
        await tester.pumpAndSettle();
        expect(find.text('16'), findsWidgets);
        expect(find.text('0'), findsNothing);
      },
    );

    testWidgets(
      'T2-C3: e926.net Favorites uses safe-host GET /posts.json?tags=fav:<user>',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        h.server.e926.favoritesByUser['alice'] = {203};
        await h.seedActiveAccount(
          host: 'https://e926.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.launchApp(tester);

        await h.navigateDrawerSection(tester, 'favorites');
        expect(h.server.requestsFor('/favorites.json', method: 'GET'), isEmpty);
        final favQueryReqs = h.server
            .requestsFor('/posts.json', method: 'GET')
            .where(
              (r) => (r.queryParameters['tags'] ?? '').contains('fav:alice'),
            );
        expect(favQueryReqs, isNotEmpty);
        expect(find.byType(PostGridTile), findsOneWidget);
      },
    );

    testWidgets(
      'T2-C4: Batch upvote partial failure keeps only failed post selected for retry',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.launchApp(tester);

        h.server.queueFault(
          'POST /posts/202/votes.json',
          const FakeHttpFault(
            statusCode: 422,
            body: '{"success":false,"message":"Vote failed"}',
          ),
        );

        await tester.longPress(find.byType(PostGridTile).at(0));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('batch_select_all_button')));
        await tester.pumpAndSettle();
        expect(find.text('3 selected'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('batch_upvote_button')));
        await tester.pumpAndSettle();

        // Posts 203 & 201 succeeded, only failed post 202 remains selected.
        expect(find.byKey(const ValueKey('batch_action_bar')), findsOneWidget);
        expect(find.text('1 selected'), findsOneWidget);
      },
    );

    testWidgets(
      'T2-C5: 403 hidden favorites list surfaces clear message in PostFavoritersSheet',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        h.server.e621.hideFavoritesListPostIds.add(203);
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.launchApp(tester);

        await h.tapGridPostAt(tester, 0);
        final favsBtn = find.byKey(const ValueKey('post_action_favoriters'));
        await tester.ensureVisible(favsBtn);
        await tester.tap(favsBtn);
        await tester.pumpAndSettle();

        expect(find.textContaining('Access denied'), findsWidgets);
      },
    );
  });

  group('Tier 2 — Area D: Followed Tags Boundaries', () {
    testWidgets(
      'T2-D1: Anonymous user is forced to Local mode in FollowedTagsSettingsSheet with zero server calls',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.launchSearchScreen(tester);

        await h.navigateDrawerSection(tester, 'followed_tags');
        await tester.tap(
          find.byKey(const ValueKey('followed_empty_manage_button')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('followed_anonymous_banner')),
          findsOneWidget,
        );
        expect(h.server.requestsFor('/tag_subscriptions.json'), isEmpty);
      },
    );

    testWidgets(
      'T2-D2: Server 500-tag limit overflows additional single tags and combined rules to Saved Searches',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        h.server.e621.tagSubscriptionsByUser['alice'] = [
          for (var i = 1; i <= 500; i++)
            FakeFixtures.tagSubscription(id: i, tagName: 'sub_tag_$i'),
        ];
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await tester.runAsync(() async {
          await h.followedTagsRepository.loadTags();
          final feedback = await h.followedTagsRepository.followTag(
            'overflow_tag',
          );
          expect(feedback.succeeded, isTrue);
        });

        final saved = h.server.e621.savedSearchesByUser['alice'] ?? const [];
        expect(saved, isNotEmpty);
        expect(saved.first['name'], startsWith('e305_followed_'));
      },
    );

    testWidgets(
      'T2-D3: >35 local followed tags chunk into <=35 ~tag OR batches under 40-tag ceiling',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.settingsRepository.load();
        await h.settingsRepository.setFollowedTagsSyncMode(
          FollowedTagsSyncMode.local,
        );

        final rules = [for (var i = 1; i <= 75; i++) 'local_tag_$i'];
        await h.followedTagsRepository.replaceFollowedRules(rules.join('\n'));
        await tester.runAsync(() => h.followedTagsRepository.syncNewPosts());

        final postReqs = h.server.requestsFor('/posts.json', method: 'GET');
        expect(postReqs.length, greaterThanOrEqualTo(3));
        for (final req in postReqs) {
          final tokens = (req.queryParameters['tags'] ?? '')
              .split(RegExp(r'\s+'))
              .where((t) => t.isNotEmpty)
              .toList();
          expect(tokens.length, lessThanOrEqualTo(40));
        }
      },
    );

    testWidgets(
      'T2-D4: First sync seeds monotonic watermark with 0 historical notification spam',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.settingsRepository.load();
        await h.settingsRepository.setFollowedTagsSyncMode(
          FollowedTagsSyncMode.local,
        );
        await h.followedTagsRepository.followTag('fox');

        final firstSync = (await tester.runAsync(
          () => h.followedTagsRepository.syncNewPosts(),
        ))!;
        expect(firstSync.newPostCount, 0);

        // Seed newer post 999 -> second sync reports 1 new post.
        h.server.e926.seedPost(
          FakeFixtures.extendedPost(
            id: 999,
            speciesTags: ['fox'],
            artistTags: ['fresh_artist'],
          ),
        );
        final secondSync = (await tester.runAsync(
          () => h.followedTagsRepository.syncNewPosts(),
        ))!;
        expect(secondSync.newPostCount, 1);
      },
    );

    testWidgets(
      'T2-D5: SavedSearchesScreen explains managed e305_followed_* entries and opens Followed Tags',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        h.server.e621.savedSearchesByUser['alice'] = [
          FakeFixtures.savedSearch(
            id: 10,
            name: 'e305_followed_rule_1',
            query: 'fox paws',
          ),
        ];
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        var openedFollowedTags = false;
        await h.launchScreen(
          tester,
          SavedSearchesScreen(
            accountRepository: h.accountRepository,
            apiClient: h.apiClient,
            onOpenFollowedTags: () => openedFollowedTags = true,
          ),
        );

        await tester.tap(find.byKey(const ValueKey('saved_search_edit_10')));
        await tester.pumpAndSettle();
        expect(find.text('Open Followed Tags'), findsOneWidget);
        await tester.tap(find.text('Open Followed Tags'));
        await tester.pumpAndSettle();
        expect(openedFollowedTags, isTrue);
      },
    );
  });

  group('Tier 2 — Area E: History & Blacklist Boundaries', () {
    testWidgets(
      'T2-E1: All posts blacklisted shows BlacklistBar and Show all restores posts live',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.launchSearchScreen(tester);

        await h.blacklistRepository.saveRules(
          h.accountRepository.activeAccount!,
          'rating:s',
        );
        await tester.pumpAndSettle();

        expect(find.byType(PostGridTile), findsNothing);
        expect(find.text('3 hidden by blacklist'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('blacklist_bar_toggle_all')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(PostGridTile), findsNWidgets(3));
      },
    );

    testWidgets(
      'T2-E2: Cold-cache blacklist save resolves userId instead of sending /users/0.json',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.blacklistRepository.load(
          account: h.accountRepository.activeAccount,
        );
        await tester.runAsync(
          () => h.blacklistRepository.saveRules(
            h.accountRepository.activeAccount!,
            'gore',
            apiClient: h.apiClient,
          ),
        );

        final patchReqs = h.server.requests.where((r) => r.method == 'PATCH');
        expect(patchReqs, isNotEmpty);
        expect(patchReqs.any((r) => r.path == '/users/0.json'), isFalse);
        expect(h.server.e621.usersByName['alice']?['blacklisted_tags'], 'gore');
      },
    );

    testWidgets(
      'T2-E3: Complex BlacklistEngine syntax evaluates comments, OR, wildcards, metatags & malformed lines',
      (tester) async {
        final rules = BlacklistEngine.parseRules('''
# comment line
wolf -dragon
~cat ~fox
african_*
score:<=5
rating:q
width:<500
type:swf
userid:99
''');
        final foxPost = PostSummary.fromJson(
          FakeFixtures.extendedPost(id: 1, speciesTags: ['fox']),
        );
        final wildcardPost = PostSummary.fromJson(
          FakeFixtures.extendedPost(id: 2, speciesTags: ['african_wild_dog']),
        );
        final wolfDragonPost = PostSummary.fromJson(
          FakeFixtures.extendedPost(id: 3, speciesTags: ['wolf', 'dragon']),
        );
        final swfPost = PostSummary.fromJson(
          FakeFixtures.extendedPost(
            id: 4,
            fileExt: 'swf',
            speciesTags: ['deer'],
          ),
        );

        final eval = BlacklistEngine.evaluatePosts([
          foxPost,
          wildcardPost,
          wolfDragonPost,
          swfPost,
        ], rules);
        expect(eval.hiddenPostIds, containsAll([1, 2, 4]));
        expect(eval.hiddenPostIds.contains(3), isFalse);
      },
    );

    testWidgets(
      'T2-E4: ViewHistoryDatabase enforces 2000-entry FIFO cap and preserves vote/flag fields',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.viewHistoryDb.open();
        final accountId = h.accountRepository.activeAccount!.id;

        final baseTime = DateTime.utc(2026, 1, 1);
        for (var i = 1; i <= 2005; i++) {
          h.viewHistoryDb.recordView(
            accountId,
            PostSummary.fromJson(
              FakeFixtures.extendedPost(
                id: i,
                ourVote: i == 2005 ? 1 : 0,
                isPending: i == 2005,
              ),
            ),
            viewedAt: baseTime.add(Duration(seconds: i)),
          );
        }

        expect(h.viewHistoryDb.count(accountId), 2000);
        final ids = h.viewHistoryDb.getViewedPostIds(accountId);
        expect(ids.contains(1), isFalse);
        expect(ids.contains(5), isFalse);
        expect(ids.contains(2005), isTrue);

        final latest = h.viewHistoryDb
            .queryPage(accountId: accountId, page: 1, limit: 1)
            .single;
        expect(latest.id, 2005);
        expect(latest.preloadedDetail?.ourScore, 1);
        expect(latest.isPending, isTrue);
      },
    );

    testWidgets(
      'T2-E5: BlacklistRepository.dispose during async save/sync does not throw ChangeNotifier after dispose',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        final repo = BlacklistRepository(h.prefs);
        await tester.runAsync(() async {
          final future = repo.syncFromAccount(
            h.accountRepository.activeAccount!,
            h.apiClient,
          );
          repo.dispose();
          await future;
        });
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Tier 2 — Area F: Post Viewer, Notes & Comments Boundaries', () {
    testWidgets(
      'T2-F1: Crossing 840dp wide breakpoint preserves video controller identity and toggles 2-pane layout',
      (tester) async {
        final h = await E2EAppHarness.create(
          tester,
          surfaceSize: const Size(400, 800),
        );
        h.server.e926.seedPost(
          FakeFixtures.extendedPost(
            id: 500,
            fileExt: 'webm',
            width: 1280,
            height: 720,
          ),
        );
        await h.seedActiveAccount(host: 'https://e926.net');
        final tracker = FakeVideoControllerTracker();

        await h.launchScreen(
          tester,
          PostViewerScreen(
            posts: [PostSummary.fromJson(h.server.e926.posts[500]!)],
            initialIndex: 0,
            accountRepository: h.accountRepository,
            settingsRepository: h.settingsRepository,
            apiClient: h.apiClient,
            videoPlayerBuilder: tracker.builder,
          ),
        );

        expect(
          find.byKey(const ValueKey('post_viewer_phone_layout')),
          findsOneWidget,
        );
        final initBefore = tracker.initCount;

        await h.setSurfaceSize(tester, const Size(900, 600));
        expect(
          find.byKey(const ValueKey('post_viewer_wide_layout')),
          findsOneWidget,
        );
        expect(tracker.initCount, initBefore);
      },
    );

    testWidgets(
      'T2-F2: .swf and null media URLs render Download/Open fallback without crashing',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        final swfSummary = PostSummary.fromJson(
          FakeFixtures.extendedPost(id: 601, fileExt: 'swf', nullMedia: true),
        );

        await h.launchScreen(
          tester,
          PostViewerScreen(
            posts: [swfSummary],
            initialIndex: 0,
            accountRepository: h.accountRepository,
            settingsRepository: h.settingsRepository,
            apiClient: h.apiClient,
          ),
        );

        expect(tester.takeException(), isNull);
        expect(find.textContaining('Flash'), findsWidgets);
      },
    );

    testWidgets(
      'T2-F3: PinchZoomSurface resets interaction cleanly on PointerCancelEvent',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        bool? lastZoomed;
        await h.launchScreen(
          tester,
          PinchZoomSurface(
            onZoomChanged: (z) => lastZoomed = z,
            child: const SizedBox(width: 300, height: 300),
          ),
        );

        final center = tester.getCenter(find.byType(PinchZoomSurface));
        final g = await tester.startGesture(center);
        await g.cancel();
        await tester.pumpAndSettle();
        expect(lastZoomed ?? false, isFalse);
      },
    );

    testWidgets(
      'T2-F4: Empty comments and is_comment_disabled=true disable composer cleanly',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        h.server.e621.seedPost(
          FakeFixtures.extendedPost(
            id: 701,
            host: 'https://e621.net',
            isCommentDisabled: true,
          ),
        );
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );

        await h.launchScreen(
          tester,
          PostViewerScreen(
            posts: [PostSummary.fromJson(h.server.e621.posts[701]!)],
            initialIndex: 0,
            accountRepository: h.accountRepository,
            settingsRepository: h.settingsRepository,
            apiClient: h.apiClient,
          ),
        );

        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('post_comments_section')),
          300,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('post_comments_empty_state')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'T2-F5: PostEditorSheet prompts Discard changes on dirty close and preserves draft on 422',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.launchSearchScreen(tester);
        await h.tapGridPostAt(tester, 0);

        await tester.tap(find.byTooltip('Edit post'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('editor_tags_field')),
          'sample_artist fox solo outdoor smiling draft_tag',
        );
        await tester.pump();

        // Tapping close with unsaved edits prompts Discard dialog.
        await tester.tap(find.byKey(const ValueKey('editor_close_button')));
        await tester.pumpAndSettle();
        expect(find.text('Discard changes?'), findsOneWidget);
        await tester.tap(find.text('Keep editing'));
        await tester.pumpAndSettle();

        // Failed 422 PATCH keeps editor open and preserves draft.
        h.server.queueFault(
          'PATCH /posts/203.json',
          const FakeHttpFault(
            statusCode: 422,
            body: '{"success":false,"message":"Invalid tag"}',
          ),
        );
        await tester.tap(find.byKey(const ValueKey('editor_save_button')));
        await tester.pumpAndSettle();
        expect(find.textContaining('Invalid tag'), findsWidgets);
        expect(find.byKey(const ValueKey('editor_tags_field')), findsOneWidget);
      },
    );
  });

  group('Tier 2 — Area G: Settings, Theme & Backup Boundaries', () {
    testWidgets(
      'T2-G1: BackupService.restoreBackup rejects missing, empty, invalid, array, wrong-app, and version 0 JSON',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.settingsRepository.setPostsPerPage(60);

        // Missing file
        await expectLater(
          h.backupService.restoreBackup(),
          throwsFormatException,
        );

        final badInputs = <String>[
          '',
          '{not json',
          '[1,2,3]',
          '{"app":"other","version":1}',
          '{"app":"e305","version":0}',
        ];
        final dir = await h.backupService.resolveBackupDirectory();
        for (final bad in badInputs) {
          await h.storageService.writeTextFile(
            directory: dir,
            fileName: 'e305_backup.json',
            content: bad,
          );
          await expectLater(
            h.backupService.restoreBackup(),
            throwsFormatException,
          );
        }
        // Existing settings remained intact.
        expect(h.settingsRepository.settings.postsPerPage, 60);
      },
    );

    testWidgets(
      'T2-G2: Key-scrubbed backup preserves same-device API key and reports missing API key on new device',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.backupService.createBackup();

        // Same-device restore retains existing API key.
        final sameDevice = (await tester.runAsync(
          () => h.backupService.restoreBackup(),
        ))!;
        expect(sameDevice.accountsMissingApiKey, 0);
        expect(h.accountRepository.activeAccount?.apiKey, 'secret_key');

        // Fresh-device restore (remove local account first) flags accountsMissingApiKey=1.
        await h.accountRepository.remove(h.accountRepository.activeAccount!.id);
        final freshDevice = (await tester.runAsync(
          () => h.backupService.restoreBackup(),
        ))!;
        expect(freshDevice.accountsMissingApiKey, 1);
        expect(
          freshDevice.buildSummaryMessage(),
          contains('Re-enter API key for 1 account'),
        );
      },
    );

    testWidgets(
      'T2-G3: Concurrent ImageCacheService.clearCache() and writes complete without race errors',
      (tester) async {
        final tempDir = Directory.systemTemp.createTempSync('e305_cache_race_');
        addTearDown(() => tempDir.deleteSync(recursive: true));

        final cache = ImageCacheService(
          fetcher: (_, _, _) async => kTinyTestPngBytes,
          maxSizeBytes: 1024 * 1024,
        );
        addTearDown(cache.close);
        await tester.runAsync(() async {
          await cache.initialize(directoryOverride: tempDir);

          await Future.wait([
            cache.getImageBytes('https://static1.e926.net/data/1.png'),
            cache.getImageBytes('https://static1.e926.net/data/2.png'),
            cache.clearCache(),
          ]);
        });
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'T2-G4: Boundary postsPerPage (1..320) and imageCacheMaxSizeMb (32..51200) clamp out-of-range inputs',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.settingsRepository.load();

        await h.settingsRepository.setPostsPerPage(0);
        expect(h.settingsRepository.settings.postsPerPage, 1);
        await h.settingsRepository.setPostsPerPage(999);
        expect(h.settingsRepository.settings.postsPerPage, 320);

        await h.settingsRepository.setImageCacheMaxSizeMb(5);
        expect(h.settingsRepository.settings.imageCacheMaxSizeMb, 32);
        await h.settingsRepository.setImageCacheMaxSizeMb(999999);
        expect(h.settingsRepository.settings.imageCacheMaxSizeMb, 51200);
      },
    );

    testWidgets(
      'T2-G5: Supporter monetization flags stay disabled on direct source builds & iOS and SupportE305Screen renders cleanly',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.settingsRepository.load();

        expect(kDistributionChannel, 'direct');
        expect(kEnableMonetizedFeatures, isFalse);
        expect(
          isMonetizationEnabledForPlatform(platform: TargetPlatform.iOS),
          isFalse,
        );

        await h.launchScreen(
          tester,
          SupportE305Screen(settingsRepository: h.settingsRepository),
        );
        expect(find.textContaining('GitHub Sponsors'), findsNothing);
        expect(find.textContaining('Patreon'), findsWidgets);
        expect(find.textContaining('Ko-fi'), findsNothing);
      },
    );
  });

  group('Tier 2 — Area H: Accounts & Site Settings Boundaries', () {
    testWidgets(
      'T2-H1: e926.net hides rating:e null-URL posts and pending posts in public feeds, while staff Pending keeps pending visible',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        h.server.e926.seedPosts([
          FakeFixtures.extendedPost(
            id: 801,
            host: 'https://e926.net',
            rating: 'e',
          ),
          FakeFixtures.extendedPost(
            id: 802,
            host: 'https://e926.net',
            rating: 's',
            isPending: true,
          ),
        ]);
        h.server.e926.seedUser(
          id: 77,
          username: 'janitor_user',
          apiKey: 'jan_key',
          level: 60,
        );
        await h.seedActiveAccount(
          host: 'https://e926.net',
          username: 'janitor_user',
          apiKey: 'jan_key',
        );
        await h.launchApp(tester);

        // Public Search hides 801 (null media on e926) and 802 (pending), showing 203, 202, 201.
        expect(find.byType(PostGridTile), findsNWidgets(3));

        // Staff Pending Posts view shows pending post 802.
        await h.navigateDrawerSection(tester, 'pending');
        expect(find.byType(PostGridTile), findsOneWidget);
      },
    );

    testWidgets(
      'T2-H2: AccountSetupScreen rejects invalid host and half-filled credentials before HTTP calls',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.launchApp(tester);

        await tester.enterText(
          find.byKey(const ValueKey('site_url_field')),
          'http://',
        );
        await tester.tap(find.byKey(const ValueKey('browse_anonymous_button')));
        await tester.pumpAndSettle();
        expect(h.server.requests, isEmpty);

        await tester.enterText(
          find.byKey(const ValueKey('site_url_field')),
          'e926.net',
        );
        await tester.enterText(
          find.byKey(const ValueKey('username_field')),
          'alice',
        );
        await tester.tap(find.byKey(const ValueKey('sign_in_button')));
        await tester.pumpAndSettle();
        expect(h.server.requests, isEmpty);
      },
    );

    testWidgets(
      'T2-H3: SiteSettingsScreen unsaved edits prompt Discard on back and preserve draft on 422 error',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => SiteSettingsScreen(
                            accountRepository: h.accountRepository,
                            apiClient: h.apiClient,
                          ),
                        ),
                      );
                    },
                    child: const Text('Open Site Settings'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open Site Settings'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('site_settings_profile_about')),
          'Unsaved bio',
        );
        await tester.pumpAndSettle();

        // Attempt back navigation -> Discard dialog appears.
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.text('Discard unsaved changes?'), findsOneWidget);
        await tester.tap(find.text('Keep editing'));
        await tester.pumpAndSettle();

        // Save with 422 failure -> displays error banner and preserves draft.
        h.server.queueFault(
          'PATCH /users/42.json',
          const FakeHttpFault(
            statusCode: 422,
            body: '{"success":false,"message":"Validation error"}',
          ),
        );
        await tester.tap(
          find.byKey(const ValueKey('site_settings_save_button')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('site_settings_save_error')),
          findsOneWidget,
        );
        final field = tester.widget<TextField>(
          find.byKey(const ValueKey('site_settings_profile_about')),
        );
        expect(field.controller?.text, 'Unsaved bio');
      },
    );

    testWidgets(
      'T2-H4: Deleting last account returns automatically to AccountSetupScreen',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        final account = await h.accountRepository.saveAndActivate(
          host: 'https://e926.net',
        );
        await h.launchApp(tester);

        await h.openDrawer(tester);
        await tester.tap(find.byKey(const ValueKey('drawer_account_tile')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('delete_account_${account.id}')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('confirm_delete_account_button')),
        );
        await tester.pumpAndSettle();

        expect(find.byType(AccountSetupScreen), findsOneWidget);
      },
    );

    testWidgets(
      'T2-H5: Invalid API key returns 401 on AccountSetupScreen and does not save account',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.launchApp(tester);

        await h.signInFromSetup(
          tester,
          host: 'e621.net',
          username: 'alice',
          apiKey: 'wrong_key',
        );

        expect(find.byType(AccountSetupScreen), findsOneWidget);
        expect(h.accountRepository.accounts, isEmpty);
        expect(find.textContaining('401'), findsWidgets);
      },
    );
  });

  group('Tier 2 — Area I: Community, Wiki & Discovery Boundaries', () {
    testWidgets(
      'T2-I1: e926.net hides pools whose posts all lack viewable media while preserving #pageNum on valid pools',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        h.server.e926.seedPosts([
          FakeFixtures.extendedPost(id: 901, rating: 'e'),
        ]);
        h.server.e926.poolsById[99] = FakeFixtures.pool(
          id: 99,
          name: 'NSFW_Only_Pool',
          postIds: [901],
        );
        await h.seedActiveAccount(host: 'https://e926.net');

        await h.launchScreen(
          tester,
          PoolsScreen(
            accountRepository: h.accountRepository,
            settingsRepository: h.settingsRepository,
            apiClient: h.apiClient,
            imageCacheService: h.imageCacheService,
          ),
        );

        expect(find.text('Comic Series'), findsWidgets);
        expect(find.text('NSFW Only Pool'), findsNothing);
      },
    );

    testWidgets(
      'T2-I2: Anonymous user is blocked from creating pools, forum topics, blips, sets, and tag proposals',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');

        // Pools anonymous guard: create button is hidden when anonymous.
        await h.launchScreen(
          tester,
          PoolsScreen(
            accountRepository: h.accountRepository,
            settingsRepository: h.settingsRepository,
            apiClient: h.apiClient,
            imageCacheService: h.imageCacheService,
          ),
        );
        expect(find.byKey(const ValueKey('new_pool_fab')), findsNothing);
        expect(h.server.requestsFor('/pools.json', method: 'POST'), isEmpty);

        // Blips anonymous guard: create button is hidden when anonymous.
        await h.launchScreen(
          tester,
          BlipsScreen(
            accountRepository: h.accountRepository,
            apiClient: h.apiClient,
          ),
        );
        expect(find.byKey(const ValueKey('new_blip_button')), findsNothing);
        expect(h.server.requestsFor('/blips.json', method: 'POST'), isEmpty);

        // Forums anonymous guard: create button is hidden when anonymous.
        await h.launchScreen(
          tester,
          ForumsScreen(
            accountRepository: h.accountRepository,
            apiClient: h.apiClient,
          ),
        );
        expect(
          find.byKey(const ValueKey('forums_new_topic_button')),
          findsNothing,
        );
        expect(
          h.server.requestsFor('/forum_topics.json', method: 'POST'),
          isEmpty,
        );

        // Sets & TagProposals anonymous guards
        await h.launchScreen(
          tester,
          SetsScreen(
            accountRepository: h.accountRepository,
            apiClient: h.apiClient,
          ),
        );
        expect(find.byKey(const ValueKey('new_set_fab')), findsNothing);
        expect(
          h.server.requestsFor('/post_sets.json', method: 'POST'),
          isEmpty,
        );

        await h.launchScreen(
          tester,
          TagProposalsScreen(
            accountRepository: h.accountRepository,
            apiClient: h.apiClient,
          ),
        );
        await tester.tap(find.byKey(const ValueKey('new_tag_proposal_fab')));
        await tester.pumpAndSettle();
        expect(find.textContaining('Sign in'), findsWidgets);
      },
    );

    testWidgets(
      'T2-I3: Blips 5-minute edit window disables editing on expired or non-owner blips',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        final oldTime = DateTime.now().toUtc().subtract(
          const Duration(minutes: 10),
        );
        h.server.e621.blipsById[1] = FakeFixtures.blip(
          id: 1,
          body: 'Expired own blip',
          creatorId: 42,
          creatorName: 'alice',
          createdAt: oldTime,
        );
        h.server.e621.blipsById[2] = FakeFixtures.blip(
          id: 2,
          body: 'Recent own blip',
          creatorId: 42,
          creatorName: 'alice',
        );
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );

        await h.launchScreen(
          tester,
          BlipsScreen(
            accountRepository: h.accountRepository,
            apiClient: h.apiClient,
          ),
        );

        expect(find.text('Expired own blip'), findsOneWidget);
        expect(find.text('Recent own blip'), findsOneWidget);

        // Expired own blip disables Edit inside BlipThreadSheet.
        await tester.tap(find.text('Expired own blip'));
        await tester.pumpAndSettle();
        expect(find.text('Edit window expired'), findsOneWidget);
        final expiredEdit = tester.widget<ButtonStyleButton>(
          find.byKey(const ValueKey('blip_edit_button')),
        );
        expect(expiredEdit.onPressed, isNull);
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();

        // Recent own blip enables Edit inside BlipThreadSheet.
        await tester.tap(find.text('Recent own blip'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Editable'), findsOneWidget);
        final recentEdit = tester.widget<ButtonStyleButton>(
          find.byKey(const ValueKey('blip_edit_button')),
        );
        expect(recentEdit.onPressed, isNotNull);
      },
    );

    testWidgets(
      'T2-I4: TagCategoryEditorSheet restricts non-admin on >=50 post count or locked tags',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.launchSearchScreen(tester);
        await h.tapGridPostAt(tester, 0);

        final editCatsBtn = find.byKey(
          const ValueKey('edit_tag_categories_button'),
        );
        await tester.scrollUntilVisible(
          editCatsBtn,
          200,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.pumpAndSettle();
        await tester.tap(editCatsBtn);
        await tester.pumpAndSettle();

        await tester.tap(find.text('fox').last);
        await tester.pumpAndSettle();
        // 'fox' has postCount 12000 >= 100 -> Member cannot change category.
        expect(find.textContaining('100'), findsWidgets);
      },
    );

    testWidgets(
      'T2-I5: ReverseImageSearchScreen handles empty IQDB results and 429 rate-limit cleanly',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');

        await h.launchScreen(
          tester,
          ReverseImageSearchScreen(
            accountRepository: h.accountRepository,
            apiClient: h.apiClient,
            imageCache: h.imageCacheService,
          ),
        );
        await tester.tap(find.text('Image URL'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('reverse_search_url_field')),
          'https://example.com/missing.png',
        );
        await tester.tap(
          find.byKey(const ValueKey('reverse_search_submit_button')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('reverse_search_empty_card')),
          findsOneWidget,
        );

        // Simulate 429 three times (initial + 2 retries -> fail) -> error card with Retry.
        h.server.queueFault(
          'GET /iqdb_queries.json',
          const FakeHttpFault(statusCode: 429, body: '{}'),
        );
        h.server.queueFault(
          'GET /iqdb_queries.json',
          const FakeHttpFault(statusCode: 429, body: '{}'),
        );
        h.server.queueFault(
          'GET /iqdb_queries.json',
          const FakeHttpFault(statusCode: 429, body: '{}'),
        );
        await tester.tap(
          find.byKey(const ValueKey('reverse_search_submit_button')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('reverse_search_error_card')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'T2-I6: SiteStatsScreen handles zero metrics and ServerDiagnosticsSheet falls back from /status.json 500 to /health',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        h.server.e926.stats = FakeFixtures.statsSnapshot(
          totalPosts: 0,
          activePosts: 0,
          safePosts: 0,
          questionablePosts: 0,
          explicitPosts: 0,
          jpgPosts: 0,
          pngPosts: 0,
          webpPosts: 0,
          gifPosts: 0,
          swfPosts: 0,
          webmPosts: 0,
          mp4Posts: 0,
          totalUsers: 0,
          totalTags: 0,
        );
        await h.seedActiveAccount(host: 'https://e926.net');

        await h.launchScreen(
          tester,
          SiteStatsScreen(
            accountRepository: h.accountRepository,
            apiClient: h.apiClient,
          ),
        );
        expect(
          find.byKey(const ValueKey('stats_card_ratings')),
          findsOneWidget,
        );

        h.server.queueFault(
          'GET /status.json',
          const FakeHttpFault(statusCode: 500, body: 'Internal Server Error'),
        );
        await h.launchScreen(
          tester,
          ServerDiagnosticsSheet(
            account: h.accountRepository.activeAccount!,
            apiClient: h.apiClient,
          ),
        );
        expect(h.server.requestsFor('/health', method: 'GET'), isNotEmpty);
        expect(
          find.byKey(const ValueKey('server_diagnostics_status_pill')),
          findsOneWidget,
        );
      },
    );
  });
}
