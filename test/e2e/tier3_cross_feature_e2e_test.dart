import 'package:e305/data/followed_tags/followed_tag.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/ui/accounts/site_settings_screen.dart';
import 'package:e305/ui/post_viewer/post_viewer_screen.dart';
import 'package:e305/ui/search/post_grid_tile.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'harness/e2e_app_harness.dart';
import 'harness/fake_fixtures.dart';

void main() {
  group('Tier 3 — Cross-Feature Pairwise Integration Scenarios', () {
    testWidgets(
      'T3-1: Blacklist + History (hideViewedPosts) + Search recovery & BlacklistBar live toggle',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.launchSearchScreen(tester);

        // View post #203 (first tile), then enable hideViewedPosts + blacklist 'wolf'.
        await h.tapGridPostAt(tester, 0);
        await tester.pageBack();
        await tester.pumpAndSettle();

        await h.settingsRepository.setHideViewedPosts(true);
        await h.blacklistRepository.saveRules(
          h.accountRepository.activeAccount!,
          'wolf',
        );
        await tester.pumpAndSettle();

        // #203 hidden by hideViewedPosts, #202 hidden by blacklist 'wolf', leaving #201.
        expect(find.byType(PostGridTile), findsOneWidget);
        expect(find.text('1 hidden by blacklist'), findsOneWidget);

        // Toggle 'wolf' chip off in BlacklistBar -> #202 reappears while #203 stays hidden by history.
        await tester.tap(find.text('1 hidden by blacklist'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('blacklist_rule_chip_wolf')));
        await tester.pumpAndSettle();
        expect(find.byType(PostGridTile), findsNWidgets(2));

        // History still displays #203.
        await h.navigateDrawerSection(tester, 'history');
        expect(find.byType(PostGridTile), findsOneWidget);

        // Feed inherits the temporary BlacklistBar toggle ('wolf' off) while still hiding #203 by hideViewedPosts.
        await h.navigateDrawerSection(tester, 'feed');
        expect(find.byType(PostGridTile), findsNWidgets(2));
        // Expand BlacklistBar in Feed and re-enable 'wolf' chip -> #202 hides, leaving only #201.
        await tester.tap(find.text('1 revealed'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('blacklist_rule_chip_wolf')));
        await tester.pumpAndSettle();
        expect(find.byType(PostGridTile), findsOneWidget);
      },
    );

    testWidgets(
      'T3-2: SiteSettingsScreen blacklist sync updates BlacklistRepository and BackupService round-trips it',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        h.server.e621.seedPost(
          FakeFixtures.extendedPost(
            id: 204,
            host: 'https://e621.net',
            generalTags: ['feral_nsfw'],
          ),
        );
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.launchSearchScreen(tester);

        expect(find.byType(PostGridTile), findsNWidgets(4));

        // Push SiteSettingsScreen with BlacklistRepository wired (M1) and save feral_nsfw.
        await tester.pumpWidget(
          MaterialApp(
            home: SiteSettingsScreen(
              accountRepository: h.accountRepository,
              apiClient: h.apiClient,
              blacklistRepository: h.blacklistRepository,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('site_settings_blacklisted_tags')),
          'feral_nsfw',
        );
        await tester.pump();
        final saveBtn = find.byKey(const ValueKey('site_settings_save_button'));
        await tester.ensureVisible(saveBtn);
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();

        expect(h.blacklistRepository.rawRules, 'feral_nsfw');

        // Create backup -> clear local rules -> restore backup -> feral_nsfw returns.
        await tester.runAsync(() => h.backupService.createBackup());
        await tester.runAsync(
          () => h.blacklistRepository.saveRules(
            h.accountRepository.activeAccount!,
            'temporary_rule',
            syncToServer: false,
          ),
        );
        expect(h.blacklistRepository.rawRules, 'temporary_rule');

        await tester.runAsync(() => h.backupService.restoreBackup());
        expect(h.blacklistRepository.rawRules, 'feral_nsfw');
      },
    );

    testWidgets(
      'T3-3: Followed Tags >35 local chunks + artist sync tally + FiltersSheet local filtering',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        for (var id = 401; id <= 403; id++) {
          h.server.e926.seedPost(
            FakeFixtures.extendedPost(
              id: id,
              rating: id == 403 ? 'q' : 's',
              scoreUp: id * 10,
              speciesTags: ['fox'],
              artistTags: ['real_artist', 'conditional_dnp'],
            ),
          );
        }
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.settingsRepository.load();
        await h.settingsRepository.setFollowedTagsSyncMode(
          FollowedTagsSyncMode.local,
        );

        final manyTags = [
          'fox',
          for (var i = 1; i <= 38; i++) 'extra_tag_$i',
          'fox outdoor',
        ];
        await h.followedTagsRepository.replaceFollowedRules(manyTags.join('\n'));

        // Seed watermark first, then add post 450 from real_artist + conditional_dnp.
        await tester.runAsync(() => h.followedTagsRepository.syncNewPosts());
        h.server.e926.seedPost(
          FakeFixtures.extendedPost(
            id: 450,
            speciesTags: ['fox'],
            artistTags: ['real_artist', 'conditional_dnp'],
          ),
        );
        final syncResult = (await tester.runAsync(
          () => h.followedTagsRepository.syncNewPosts(),
        ))!;
        expect(syncResult.newPostCount, 1);
        expect(syncResult.artistPostCounts.containsKey('real_artist'), isTrue);
        expect(
          syncResult.artistPostCounts.containsKey('conditional_dnp'),
          isFalse,
        );

        // Open Followed Tags feed and apply Rating: Safe filter.
        await h.launchSearchScreen(tester);
        await h.navigateDrawerSection(tester, 'followed_tags');
        await tester.tap(find.byKey(const ValueKey('filters_button')));
        await tester.pumpAndSettle();
        final safeChip = find.widgetWithText(FilterChip, 'Safe');
        await tester.ensureVisible(safeChip);
        await tester.tap(safeChip);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Apply'));
        await tester.pumpAndSettle();

        // Post 403 (rating:q) is filtered out locally while safe posts remain.
        expect(find.byType(PostGridTile), findsAtLeastNWidgets(2));
      },
    );

    testWidgets(
      'T3-4: Custom Drawer Order + leftHandedMode + Quick Jump to hidden Support section',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.settingsRepository.load();
        await h.settingsRepository.setLeftHandedMode(true);
        await h.settingsRepository.setDrawerSectionVisible('support', false);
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

        // Verify endDrawer order has Pools before Search and Support hidden.
        await h.openDrawer(tester);
        expect(h.findDrawerItem('support'), findsNothing);
        final poolsY = tester.getTopLeft(h.findDrawerItem('pools')).dy;
        final searchY = tester.getTopLeft(h.findDrawerItem('search')).dy;
        expect(poolsY, lessThan(searchY));
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();

        // Hidden Support section remains reachable via SearchBar quick-jump.
        await tester.enterText(
          find.byKey(const ValueKey('search_bar_input')),
          'support',
        );
        await tester.pumpAndSettle();
        expect(find.text('Open Support e305'), findsOneWidget);
        await tester.tap(find.text('Open Support e305'));
        await tester.pumpAndSettle();
        expect(find.textContaining('GitHub Sponsors'), findsNothing);
        expect(find.textContaining('Patreon'), findsWidgets);
        expect(find.textContaining('Ko-fi'), findsNothing);
      },
    );

    testWidgets(
      'T3-5: Data Saver mode + Preloader skips extended hydration + Viewer loads full detail on demand',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.settingsRepository.load();
        await h.settingsRepository.setLowDataWifiGrid(true);
        await h.launchSearchScreen(tester, enableFeedPreloading: true);

        final gridPosts = h.server.requestsFor('/posts.json', method: 'GET');
        expect(gridPosts.first.queryParameters['mode'], 'thumbnail');
        expect(
          gridPosts.where((r) => r.queryParameters['mode'] == 'extended'),
          isEmpty,
        );

        // Tapping post #203 in Data Saver mode fetches /posts/203.json?mode=extended on demand.
        await h.tapGridPostAt(tester, 0);
        expect(find.byType(PostViewerScreen), findsOneWidget);
        expect(
          h.server.requestsFor('/posts/203.json', method: 'GET'),
          isNotEmpty,
        );
      },
    );

    testWidgets(
      'T3-6: Account Switch (e926.net <-> e621.net) isolates Blacklist, History, Followed Tags & Safe-Host Favorites',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        h.server.e926.favoritesByUser['alice'] = {203};
        h.server.e621.favoritesByUser['alice'] = {201};

        await h.accountRepository.load();
        await h.settingsRepository.load();
        await h.accountRepository.saveAndActivate(
          host: 'https://e926.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.accountRepository.saveAndActivate(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.launchSearchScreen(tester);

        // Record local history + blacklist on e621 account.
        await tester.runAsync(
          () => h.blacklistRepository.saveRules(
            h.accountRepository.activeAccount!,
            'fox',
            syncToServer: false,
          ),
        );
        await tester.runAsync(
          () => h.viewHistoryRepository.recordView(
            PostSummary.fromJson(FakeFixtures.extendedPost(id: 201)),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(PostGridTile), findsOneWidget); // only 202 (wolf)

        // Switch to e926 account -> blacklist is empty, history is empty, favorites uses tags=fav:alice.
        await h.openDrawer(tester);
        await tester.tap(find.byKey(const ValueKey('drawer_account_tile')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('alice @ e926.net'));
        await tester.pumpAndSettle();

        expect(find.byType(PostGridTile), findsNWidgets(3));
        await h.navigateDrawerSection(tester, 'favorites');
        expect(
          h.server
              .requestsFor('/posts.json', method: 'GET')
              .any((r) => (r.queryParameters['tags'] ?? '').contains('fav:alice')),
          isTrue,
        );
      },
    );

    testWidgets(
      'T3-7: leftHandedMode + >=840dp 2-pane PostViewer + Multi-select Batch Edit',
      (tester) async {
        final h = await E2EAppHarness.create(
          tester,
          surfaceSize: const Size(1024, 768),
        );
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.settingsRepository.load();
        await h.settingsRepository.setLeftHandedMode(true);
        await h.launchSearchScreen(tester);

        // Multi-select 2 posts and run Batch Edit to add 'smiling'.
        await tester.longPress(find.byType(PostGridTile).at(0));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(PostGridTile).at(1));
        await tester.pump(kDoubleTapTimeout);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('batch_edit_button')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('batch_edit_add_tags_input')),
          'smiling',
        );
        await tester.pump();
        final batchApplyBtn = find.byKey(
          const ValueKey('batch_edit_apply_button'),
        );
        await tester.ensureVisible(batchApplyBtn);
        await tester.tap(batchApplyBtn);
        await tester.pumpAndSettle();

        expect(
          h.server.requests.where((r) => r.method == 'PATCH'),
          hasLength(2),
        );

        // Open post -> >=840dp wide 2-pane layout with left-handed details pane.
        await h.tapGridPostAt(tester, 0);
        expect(
          find.byKey(const ValueKey('post_viewer_wide_layout')),
          findsOneWidget,
        );
        final detailsX = tester
            .getTopLeft(find.byKey(const ValueKey('post_upvote_button')))
            .dx;
        final mediaX = tester
            .getTopLeft(find.byKey(const ValueKey('post_image_tap_target')))
            .dx;
        expect(detailsX, lessThan(mediaX));
      },
    );

    testWidgets(
      'T3-8: Markdown -> DText + quickEditTags pinning + PostEditorSheet + TagActionsSheet',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.settingsRepository.load();
        await h.settingsRepository.setPreferMarkdownInput(true);
        await h.launchSearchScreen(tester);

        await h.tapGridPostAt(tester, 0);

        // Long-press tag 'solo' -> pin for quick edit.
        final soloChip = find.byKey(const ValueKey('tag_chip_solo'));
        await tester.scrollUntilVisible(
          soloChip,
          200,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.pumpAndSettle();
        await tester.longPress(soloChip);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Add to quick edit tags'));
        await tester.pumpAndSettle();

        expect(h.settingsRepository.settings.quickEditTags, contains('solo'));

        // Open PostEditorSheet -> pinned 'solo' chip appears and Markdown description converts to DText.
        await tester.drag(
          find.byType(CustomScrollView).last,
          const Offset(0, 120),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Edit post'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('quick_edit_tag_chip_solo')),
          findsOneWidget,
        );
        final descField = find.byKey(const ValueKey('editor_description_field'));
        await tester.scrollUntilVisible(
          descField,
          200,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.enterText(descField, '**Markdown** description');
        await tester.pump();
        final saveBtn = find.byKey(const ValueKey('editor_save_button'));
        await tester.ensureVisible(saveBtn);
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();

        final patchReq = h.server
            .requestsFor('/posts/203.json', method: 'PATCH')
            .single;
        expect(
          patchReq.bodyFields['post[description]'],
          '[b]Markdown[/b] description',
        );
      },
    );
  });
}
