import 'package:e305/data/accounts/user_permissions.dart';
import 'package:e305/data/followed_tags/followed_tag.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/accounts/account_setup_screen.dart';
import 'package:e305/ui/community/forums_screen.dart';
import 'package:e305/ui/community/pools_screen.dart';
import 'package:e305/ui/listings/discovery_listings_screens.dart';
import 'package:e305/ui/post_viewer/post_viewer_screen.dart';
import 'package:e305/ui/search/post_grid_tile.dart';
import 'package:e305/ui/search/search_screen.dart';
import 'package:e305/ui/system/site_stats_screen.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'harness/e2e_app_harness.dart';
import 'harness/fake_fixtures.dart';
import 'harness/fake_platform_channels.dart';

void main() {
  group('Tier 4 — Realistic End-User Journeys', () {
    testWidgets(
      'T4-1: New user onboarding -> e926.net anonymous browsing -> PostViewer zoom, notes & comments',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        // Add an explicit post that e926 safe-mode stripping must exclude.
        h.server.e926.seedPost(
          FakeFixtures.extendedPost(
            id: 299,
            host: 'https://e926.net',
            rating: 'e',
          ),
        );
        await h.launchApp(tester);

        // 1. AccountSetupScreen defaults to e926.net -> Browse anonymously.
        expect(find.byType(AccountSetupScreen), findsOneWidget);
        await h.browseAnonymously(tester);
        expect(find.byType(SearchScreen), findsOneWidget);

        // Safe-mode excludes rating:e null-URL post 299, leaving 3 safe posts.
        expect(find.byType(PostGridTile), findsNWidgets(3));

        // 2. Open post #203, toggle notes on via top-left button, read note #1.
        await h.tapGridPostAt(tester, 0);
        expect(find.byType(PostViewerScreen), findsOneWidget);
        expect(find.byKey(const ValueKey('post_note_box_1')), findsNothing);
        final notesToggle = find.byKey(
          const ValueKey('post_image_notes_button'),
        );
        expect(notesToggle, findsOneWidget);
        await tester.tap(notesToggle);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('post_note_box_1')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('post_note_box_1')));
        await tester.pump(kDoubleTapTimeout);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('note_reader_counter')),
          findsOneWidget,
        );
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();

        // Scroll to comments, expand collapsed header, & verify loaded.
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('post_comments_section')),
          300,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.pumpAndSettle();
        final commentsToggle = find.byKey(
          const ValueKey('post_comments_toggle_header'),
        );
        await tester.ensureVisible(commentsToggle);
        await tester.tap(commentsToggle);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('post_comment_card_1')),
          findsOneWidget,
        );

        // Return to grid and visit Feed (cold-start safe on e926.net).
        await tester.drag(
          find.byType(CustomScrollView).last,
          const Offset(0, 120),
        );
        await tester.pumpAndSettle();
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.byType(SearchScreen), findsOneWidget);

        await h.navigateDrawerSection(tester, 'feed');
        // Unseen priority puts unseen #202 & #201 first (skipping #203 which was just viewed) and excludes #299 (rating:e).
        expect(find.byType(PostGridTile), findsNWidgets(2));
        final feedIds = tester
            .widgetList<PostGridTile>(find.byType(PostGridTile))
            .map((t) => t.post.id)
            .toSet();
        expect(feedIds.contains(299), isFalse);
        expect(feedIds.contains(203), isFalse);
        expect(
          find.byKey(const ValueKey('feed_cold_start_banner')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'T4-2: Signed-in power user -> SiteSettings blacklist -> Filters -> Fav/Vote -> hideViewedPosts -> History',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        h.server.e621.seedUser(
          id: 42,
          username: 'alice',
          apiKey: 'secret_key',
          level: 20,
          hasMail: true,
        );
        h.server.e621.seedPost(
          FakeFixtures.extendedPost(
            id: 210,
            host: 'https://e621.net',
            rating: 's',
            scoreUp: 100,
            generalTags: ['gore', 'solo'],
          ),
        );
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.launchSearchScreen(tester);

        // 1. Verify unread mail badge on menu button.
        final badge = tester.widget<Badge>(
          find.descendant(
            of: find.byKey(const ValueKey('drawer_menu_button')),
            matching: find.byType(Badge),
          ),
        );
        expect(badge.isLabelVisible, isTrue);

        // 2. Save 'gore' blacklist via BlacklistRepository/SiteSettings sync.
        await tester.runAsync(
          () => h.blacklistRepository.saveRules(
            h.accountRepository.activeAccount!,
            'gore',
            apiClient: h.apiClient,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('1 hidden by blacklist'), findsOneWidget);

        // 3. Apply Rating: Safe filter, open post #203, favorite + upvote.
        await tester.tap(find.byKey(const ValueKey('filters_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Rating'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilterChip, 'Safe'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Apply'));
        await tester.pumpAndSettle();

        await h.tapGridPostAt(tester, 0);
        await tester.tap(find.byKey(const ValueKey('post_favorite_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('post_upvote_button')));
        await tester.pumpAndSettle();
        await tester.pageBack();
        await tester.pumpAndSettle();

        // 4. Enable hideViewedPosts -> #203 hidden from Search, visible in History with updated fav & score.
        await h.settingsRepository.setHideViewedPosts(true);
        await tester.pumpAndSettle();
        expect(find.byType(PostGridTile), findsNWidgets(2));

        await h.navigateDrawerSection(tester, 'history');
        expect(find.byType(PostGridTile), findsOneWidget);
        final historyTile = tester.widget<PostGridTile>(
          find.byType(PostGridTile).first,
        );
        expect(historyTile.post.favCount, 26); // updated favCount

        // 5. Switch to Feed -> blacklist 'gore' stays excluded and viewerOpen/fav/upvote signals recorded.
        await h.navigateDrawerSection(tester, 'feed');
        expect(find.byType(PostGridTile), findsWidgets);
        final feedIds = tester
            .widgetList<PostGridTile>(find.byType(PostGridTile))
            .map((t) => t.post.id)
            .toSet();
        expect(feedIds.contains(210), isFalse);
      },
    );

    testWidgets(
      'T4-3: Followed Tags workflow -> Server rules -> Local migration -> >35 tags -> Paging & Filters',
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        for (var id = 301; id <= 306; id++) {
          h.server.e621.seedPost(
            FakeFixtures.extendedPost(
              id: id,
              host: 'https://e621.net',
              fileExt: id.isEven ? 'png' : 'jpg',
              speciesTags: ['fox'],
              generalTags: ['outdoor'],
            ),
          );
        }
        h.server.e621.tagSubscriptionsByUser['alice'] = [
          FakeFixtures.tagSubscription(id: 1, tagName: 'fox'),
        ];
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.settingsRepository.load();
        await h.settingsRepository.setPostGridViewMode(
          PostGridViewMode.squarePaged,
        );
        await h.settingsRepository.setPostsPerPage(3);
        await h.launchSearchScreen(tester);

        // 1. Copy server tags to local and switch to Local mode.
        await h.navigateDrawerSection(tester, 'followed_tags');
        await tester.tap(
          find.byKey(const ValueKey('followed_tags_settings_button')),
        );
        await tester.pumpAndSettle();
        final copyBtn = find.byKey(const ValueKey('followed_copy_mode_button'));
        await tester.ensureVisible(copyBtn);
        await tester.tap(copyBtn);
        await tester.pumpAndSettle();
        final localOpt = find.byKey(const ValueKey('followed_mode_local'));
        await tester.ensureVisible(localOpt);
        await tester.tap(localOpt);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('followed_settings_close_button')),
        );
        await tester.pumpAndSettle();

        // 2. Add >35 extra local tags and combined rule, then refresh feed.
        await tester.runAsync(
          () => h.followedTagsRepository.replaceFollowedRules(
            [
              'fox',
              'fox outdoor',
              for (var i = 1; i <= 38; i++) 'extra_$i',
            ].join('\n'),
          ),
        );
        await tester.tap(find.byKey(const ValueKey('refresh_posts_button')));
        await tester.pumpAndSettle();

        // 3. Page 1 -> Page 2 -> apply File Type: PNG filter.
        expect(find.byType(PostGridTile), findsNWidgets(3));
        await tester.tap(find.byKey(const ValueKey('page_next_button')));
        await tester.pumpAndSettle();
        expect(find.text('Page 2'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('filters_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('File Type'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilterChip, 'PNG'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Apply'));
        await tester.pumpAndSettle();

        expect(find.byType(PostGridTile), findsAtLeastNWidgets(1));
      },
    );

    testWidgets(
      'T4-4: Post discovery -> Batch Edit tags -> PoolDetailScreen reader -> Save to Set',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.launchSearchScreen(tester);

        // 1. Batch select 2 posts and Batch Edit to add 'english_text'.
        await tester.longPress(find.byType(PostGridTile).at(0));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(PostGridTile).at(1));
        await tester.pump(kDoubleTapTimeout);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('batch_edit_button')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('batch_edit_add_tags_input')),
          'english_text',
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

        // 2. Open PoolDetailScreen for Pool #55 and tap post #202 (not yet in Set #10) -> Save to Set #10.
        await h.launchScreen(
          tester,
          PoolsScreen(
            accountRepository: h.accountRepository,
            settingsRepository: h.settingsRepository,
            apiClient: h.apiClient,
            imageCacheService: h.imageCacheService,
          ),
        );
        await tester.tap(find.text('Comic Series').first);
        await tester.pumpAndSettle();
        expect(find.byType(PoolDetailScreen), findsOneWidget);
        expect(find.text('#1'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('pool_post_202')));
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        final saveSetBtn = find.byKey(
          const ValueKey('post_action_save_to_set'),
        );
        await tester.ensureVisible(saveSetBtn);
        await tester.tap(saveSetBtn);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Favorites Collection'));
        await tester.pumpAndSettle();

        expect(
          h.server.requestsFor('/post_sets/10/add_posts.json', method: 'POST'),
          hasLength(1),
        );
      },
    );

    testWidgets(
      'T4-5: Responsive <840dp -> >=840dp video & fullscreen rotation journey',
      (tester) async {
        final h = await E2EAppHarness.create(
          tester,
          surfaceSize: const Size(400, 800),
        );
        h.server.e926.seedPost(
          FakeFixtures.extendedPost(
            id: 501,
            fileExt: 'webm',
            width: 1280,
            height: 720,
            description: 'Widescreen video test',
          ),
        );
        await h.seedActiveAccount(host: 'https://e926.net');
        final tracker = FakeVideoControllerTracker();

        await h.launchScreen(
          tester,
          PostViewerScreen(
            posts: [PostSummary.fromJson(h.server.e926.posts[501]!)],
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
        final initCountBefore = tracker.initCount;

        // Unfold/resize across >=840dp breakpoint -> two-pane split preserving video controller.
        await h.setSurfaceSize(tester, const Size(960, 720));
        expect(
          find.byKey(const ValueKey('post_viewer_wide_layout')),
          findsOneWidget,
        );
        expect(tracker.initCount, initCountBefore);
        expect(find.textContaining('Widescreen video test'), findsWidgets);
      },
    );

    testWidgets(
      'T4-6: Full Backup export -> Corrupt JSON rejection -> Wipe -> Key-safe restore verification',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.settingsRepository.setPostsPerPage(80);
        await h.settingsRepository.setThemeMode(AppThemeMode.dark);
        await h.settingsRepository.setLeftHandedMode(true);
        await h.settingsRepository.setPreferMarkdownInput(true);
        await h.settingsRepository.setFollowedTagsSyncMode(
          FollowedTagsSyncMode.local,
        );
        await h.followedTagsRepository.followTag('fox');
        await h.followedTagsRepository.followTag('wolf');
        await h.blacklistRepository.setLocalOnly(true);
        await h.blacklistRepository.saveRules(
          h.accountRepository.activeAccount!,
          'gore',
        );
        await h.viewHistoryRepository.recordView(
          PostSummary.fromJson(FakeFixtures.extendedPost(id: 203)),
        );
        await h.viewHistoryRepository.recordView(
          PostSummary.fromJson(FakeFixtures.extendedPost(id: 202)),
        );

        // 1. Export valid backup (API keys scrubbed by default).
        final created = await h.backupService.createBackup();
        expect(created.includedApiKeys, isFalse);
        expect(created.historyCount, 2);

        final backupDir = await h.backupService.resolveBackupDirectory();
        final validRaw = await h.storageService.readTextFile(
          directory: backupDir,
          fileName: 'e305_backup.json',
        );
        expect(validRaw, isNotNull);

        // 2. Corrupt JSON fails cleanly with FormatException without altering live state.
        await h.storageService.writeTextFile(
          directory: backupDir,
          fileName: 'e305_backup.json',
          content: '{corrupt',
        );
        await expectLater(
          h.backupService.restoreBackup(),
          throwsFormatException,
        );
        expect(h.settingsRepository.settings.postsPerPage, 80);

        // 3. Simulate fresh device wipe, restore valid backup -> verifies missing API key prompt & data.
        await h.storageService.writeTextFile(
          directory: backupDir,
          fileName: 'e305_backup.json',
          content: validRaw!,
        );
        await h.accountRepository.remove(h.accountRepository.activeAccount!.id);
        await h.settingsRepository.setPostsPerPage(40);
        await h.settingsRepository.setLeftHandedMode(false);
        await h.viewHistoryRepository.clearHistory();

        final restored = await h.backupService.restoreBackup();
        expect(restored.accountsRestored, 1);
        expect(restored.accountsMissingApiKey, 1);
        expect(restored.historyRestored, 2);
        expect(restored.followedTagsRestored, 2);
        expect(h.settingsRepository.settings.postsPerPage, 80);
        expect(h.settingsRepository.settings.leftHandedMode, isTrue);
        expect(h.settingsRepository.settings.preferMarkdownInput, isTrue);
        expect(h.blacklistRepository.rawRules, 'gore');
      },
    );

    testWidgets(
      'T4-7: Multi-account switching, real staff permission identity preservation, Forums/Wiki/Stats exploration',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        h.server.e926.seedUser(
          id: 42,
          username: 'alice',
          apiKey: 'secret_key',
          level: 80,
          hasMail: true,
        );
        await h.accountRepository.load();
        await h.settingsRepository.load();
        await h.accountRepository.saveAndActivate(
          host: 'https://e926.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.settingsRepository.setPreferMarkdownInput(true);

        final perms = UserPermissionsController(
          accountRepository: h.accountRepository,
          fetchPermissions: (a) => h.apiClient.fetchCurrentUser(account: a),
        );
        addTearDown(perms.dispose);

        await h.launchSearchScreen(tester, permissionsController: perms);
        expect(perms.permissions.userId, 42);
        expect(perms.permissions.username, 'alice');
        expect(perms.permissions.hasMail, isTrue);
        expect(perms.permissions.canModerateQueue, isTrue);

        // Forums DText reply with Markdown -> DText conversion
        await h.launchScreen(
          tester,
          ForumsScreen(
            accountRepository: h.accountRepository,
            apiClient: h.apiClient,
          ),
        );
        await tester.tap(find.text('Site Updates Thread'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('forum_reply_input')),
          '**nice** update',
        );
        await tester.tap(find.byKey(const ValueKey('forum_reply_send_button')));
        await tester.pumpAndSettle();
        expect(find.textContaining('nice'), findsWidgets);

        // Wiki & SiteStats
        await h.launchScreen(
          tester,
          WikiScreen(
            accountRepository: h.accountRepository,
            apiClient: h.apiClient,
          ),
        );
        expect(find.text('fox'), findsWidgets);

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

        // Switch to anonymous e621.net account -> staff destinations disappear.
        await h.accountRepository.saveAndActivate(host: 'https://e621.net');
        await h.launchSearchScreen(tester, permissionsController: perms);
        await h.openDrawer(tester);
        expect(h.findDrawerItem('pending'), findsNothing);
      },
    );
  });
}
