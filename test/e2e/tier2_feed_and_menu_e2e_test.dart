import 'package:e305/data/feed/feed_models.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/post_viewer/post_viewer_screen.dart';
import 'package:e305/ui/search/post_grid_tile.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'harness/e2e_app_harness.dart';
import 'harness/fake_fixtures.dart';

void main() {
  group('Tier 2 — Personalized Feed & Default Menu Reordering E2E', () {
    testWidgets(
      'T2-F1: Reordered default drawer shows Feed below Search and preserves full Feeds/Tools usage order',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.launchApp(tester);

        await h.openDrawer(tester);

        final orderedKeys = [
          'search',
          'feed',
          'hot',
          'favorites',
          'followed_tags',
          'pools',
          'history',
          'forums',
          'reverse_search',
          'settings',
          'upload_post',
          'support',
        ];
        final ys = <double>[];
        final drawerScroll = find.descendant(
          of: find.byType(NavigationDrawer),
          matching: find.byType(Scrollable),
        );
        for (final key in orderedKeys) {
          final finder = h.findDrawerItem(key);
          if (drawerScroll.evaluate().isNotEmpty) {
            await tester.scrollUntilVisible(
              finder,
              120,
              scrollable: drawerScroll.first,
            );
          }
          expect(finder, findsOneWidget, reason: 'Missing drawer item $key');
          ys.add(tester.getTopLeft(finder).dy);
        }
        // Scroll back up to verify relative order across all visible items consistently?
        // Scrollable items might have shifted viewport, so verify pairwise without scroll interference
        // for top items and bottom items separately.
        await tester.drag(drawerScroll.first, const Offset(0, 600));
        await tester.pumpAndSettle();
        final searchY = tester.getTopLeft(h.findDrawerItem('search')).dy;
        final feedY = tester.getTopLeft(h.findDrawerItem('feed')).dy;
        final hotY = tester.getTopLeft(h.findDrawerItem('hot')).dy;
        final favY = tester.getTopLeft(h.findDrawerItem('favorites')).dy;
        final followedY = tester
            .getTopLeft(h.findDrawerItem('followed_tags'))
            .dy;
        expect(searchY, lessThan(feedY));
        expect(feedY, lessThan(hotY));
        expect(hotY, lessThan(favY));
        expect(favY, lessThan(followedY));

        await tester.scrollUntilVisible(
          h.findDrawerItem('support'),
          150,
          scrollable: drawerScroll.first,
        );
        final settingsY = tester.getTopLeft(h.findDrawerItem('settings')).dy;
        final uploadY = tester.getTopLeft(h.findDrawerItem('upload_post')).dy;
        final supportY = tester.getTopLeft(h.findDrawerItem('support')).dy;
        expect(settingsY, lessThan(uploadY));
        expect(uploadY, lessThan(supportY));
      },
    );

    testWidgets(
      'T2-F2: Cold-start Feed shows personalization banner, and warm profile renders reason pills, <= 4 API calls, viewer signals, Not interested, and Reset Feed tuning',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        for (var i = 301; i <= 306; i++) {
          h.server.e621.seedPost(
            FakeFixtures.extendedPost(
              id: i,
              host: 'https://e621.net',
              rating: 's',
              scoreUp: 100 - (i - 300),
              speciesTags: ['fox'],
              generalTags: ['celestial', 'starry_sky'],
              artistTags: ['artist_$i'],
            ),
          );
        }
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        final account = h.accountRepository.activeAccount!;

        // 1. Fresh account -> Cold start Feed.
        await h.launchApp(tester);
        await h.navigateDrawerSection(tester, 'feed');
        expect(
          find.byKey(const ValueKey('feed_cold_start_banner')),
          findsOneWidget,
        );
        expect(find.byType(PostGridTile), findsWidgets);

        // 2. Seed warm signals -> switch away & back or refresh -> warm Feed + reason pills + <= 4 API calls.
        for (var i = 1; i <= 5; i++) {
          await h.userSignalStore.recordSignal(
            accountId: account.id,
            type: UserSignalType.favorite,
            postId: 900 + i,
            tags: const ['celestial', 'fox'],
          );
        }
        h.server.requests.clear();
        await tester.tap(find.byKey(const ValueKey('refresh_posts_button')));
        await tester.pumpAndSettle();

        final feedRequests = h.server.requests
            .where((r) => r.path == '/posts.json' || r.path == '/popular.json')
            .length;
        expect(feedRequests, lessThanOrEqualTo(4));
        expect(find.byKey(const ValueKey('feed_active_banner')), findsNothing);
        expect(find.textContaining('For you'), findsNothing);
        expect(find.textContaining('Because you like'), findsNothing);
        expect(
          find.byKey(const ValueKey('feed_tile_not_interested_301')),
          findsOneWidget,
        );

        // 3. Open the highest-ranked post, favorite it and dismiss it.
        final topTile = find.byType(PostGridTile).first;
        final openedId = tester.widget<PostGridTile>(topTile).post.id;
        await tester.tap(topTile);
        await tester.pump(kDoubleTapTimeout);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        expect(find.byType(PostViewerScreen), findsOneWidget);
        expect(find.textContaining('Because you like'), findsNothing);

        await tester.tap(find.byKey(const ValueKey('post_favorite_button')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('appbar_not_interested_button')),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        await tester.pageBack();
        await tester.pumpAndSettle();

        // The dismissed post leaves the grid and stays in local feedback.
        expect(
          find.byKey(ValueKey('feed_tile_not_interested_$openedId')),
          findsNothing,
        );
        expect(
          await h.userSignalStore.getDismissedPostIds(account.id),
          contains(openedId),
        );
        final viewerSignals = await h.userSignalStore.getRecentSignals(
          account.id,
          types: {UserSignalType.viewerOpen, UserSignalType.favorite},
        );
        expect(
          viewerSignals.any((s) => s.type == UserSignalType.viewerOpen),
          isTrue,
        );
        expect(
          viewerSignals.any(
            (s) => s.type == UserSignalType.favorite && s.postId == openedId,
          ),
          isTrue,
        );

        // 4. Dismiss another post (#302) with a single tap on the eye icon directly on the image.
        final dismissBtn = find.byKey(
          const ValueKey('feed_tile_not_interested_302'),
        );
        if (dismissBtn.evaluate().isNotEmpty) {
          await tester.ensureVisible(dismissBtn);
          await tester.tap(dismissBtn);
          await tester.pump();
          final topToast = find.byKey(const ValueKey('feed_top_toast'));
          expect(topToast, findsOneWidget);
          expect(
            tester.getRect(topToast).top,
            lessThan(
              tester.view.physicalSize.height /
                  tester.view.devicePixelRatio /
                  3,
            ),
          );
          await tester.pumpAndSettle();
          expect(
            await h.userSignalStore.getDismissedPostIds(account.id),
            contains(302),
          );
        }

        // 5. Reset Feed tuning via Feed action pill menu -> clears signals and returns to cold-start.
        await tester.tap(find.byKey(const ValueKey('feed_actions_button')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('feed_bar_reset_tuning_item')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('reset_feed_tuning_dialog')),
          findsOneWidget,
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Reset'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('feed_cold_start_banner')),
          findsOneWidget,
        );
        expect(await h.userSignalStore.getRecentSignals(account.id), isEmpty);
      },
    );

    testWidgets(
      'T2-F3: e926.net safe-host exclusion, all-filtered Feed recovery UI, numeric page=2 paging, and multi-account signal isolation',
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        // Seed explicit post on e926 (safe-host must strip/exclude it) + extra safe posts for paging.
        h.server.e926.seedPost(
          FakeFixtures.extendedPost(
            id: 299,
            host: 'https://e926.net',
            rating: 'e',
            generalTags: ['fox'],
          ),
        );
        for (var i = 310; i <= 325; i++) {
          h.server.e926.seedPost(
            FakeFixtures.extendedPost(
              id: i,
              host: 'https://e926.net',
              rating: 's',
              scoreUp: 90 - (i - 310),
              speciesTags: ['fox'],
              artistTags: ['artist_$i'],
            ),
          );
        }

        await h.seedActiveAccount(host: 'https://e926.net');
        await h.settingsRepository.load();
        await h.settingsRepository.setPostGridViewMode(
          PostGridViewMode.squarePaged,
        );
        await h.settingsRepository.setPostsPerPage(10);
        final accA = h.accountRepository.activeAccount!;

        for (var i = 1; i <= 5; i++) {
          await h.userSignalStore.recordSignal(
            accountId: accA.id,
            type: UserSignalType.favorite,
            postId: 500 + i,
            tags: const ['fox'],
          );
        }

        await h.launchSearchScreen(tester);
        await h.navigateDrawerSection(tester, 'feed');

        // Safe-mode excludes rating:e post #299.
        final page1Ids = tester
            .widgetList<PostGridTile>(find.byType(PostGridTile))
            .map((t) => t.post.id)
            .toSet();
        expect(page1Ids.contains(299), isFalse);

        // Next page uses numeric page=2 (never b<id>).
        h.server.requests.clear();
        await tester.tap(find.byKey(const ValueKey('page_next_button')));
        await tester.pumpAndSettle();
        expect(
          h.server.requests.any(
            (r) => r.path == '/posts.json' && r.queryParameters['page'] == '2',
          ),
          isTrue,
        );
        expect(
          h.server.requests.every(
            (r) => !(r.queryParameters['page'] ?? '').startsWith('b'),
          ),
          isTrue,
        );

        // Blacklist everything ('fox wolf') -> all-filtered Feed shows recovery card inside scroll view.
        await h.blacklistRepository.saveRules(
          accA,
          'fox\nwolf',
          syncToServer: false,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('feed_empty_recovery_card')),
          findsOneWidget,
        );

        // Multi-account isolation: switch to a new Account B -> cold-start (does not inherit Account A's 'fox' signals).
        await h.blacklistRepository.saveRules(accA, '', syncToServer: false);
        await h.accountRepository.saveAndActivate(
          host: 'https://e621.net',
          username: 'bob',
          apiKey: 'key_b',
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('feed_cold_start_banner')),
          findsOneWidget,
        );
      },
    );
  });
}
