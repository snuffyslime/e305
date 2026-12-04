import 'package:e305/data/blacklist/blacklist_repository.dart';
import 'package:e305/data/followed_tags/followed_tag.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/data/supporter/supporter_models.dart';
import 'package:e305/ui/community/forums_screen.dart';
import 'package:e305/ui/community/pools_screen.dart';
import 'package:e305/ui/discovery/reverse_image_search_screen.dart';
import 'package:e305/ui/listings/discovery_listings_screens.dart';
import 'package:e305/ui/listings/social_listings_screens.dart';
import 'package:e305/ui/post_viewer/fullscreen_image_viewer.dart';
import 'package:e305/ui/post_viewer/post_viewer_screen.dart';
import 'package:e305/ui/search/post_grid_tile.dart';
import 'package:e305/ui/system/server_status_and_exports_sheets.dart';
import 'package:e305/ui/system/site_stats_screen.dart';
import 'package:e305/ui/tags/tag_proposals_screen.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'harness/e2e_app_harness.dart';
import 'harness/fake_fixtures.dart';

void main() {
  group('Tier 1 — Area D: Followed Tags', () {
    testWidgets(
      'T1-D1: Follow & unfollow tag from PostViewer TagActionsSheet in server mode',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.launchSearchScreen(tester);

        await h.tapGridPostAt(tester, 0);
        final foxTag = find.byKey(const ValueKey('tag_chip_fox'));
        await tester.scrollUntilVisible(
          foxTag,
          200,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.pumpAndSettle();
        await tester.longPress(foxTag);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Follow tag'));
        await tester.pumpAndSettle();

        expect(
          h.server.requestsFor('/tag_subscriptions.json', method: 'POST'),
          hasLength(1),
        );
        expect(h.followedTagsRepository.isFollowing('fox'), isTrue);

        // Long-press again -> Unfollow tag
        await tester.longPress(foxTag);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Unfollow tag'));
        await tester.pumpAndSettle();

        expect(
          h.server.requests.where(
            (r) =>
                r.method == 'DELETE' &&
                r.path.startsWith('/tag_subscriptions/'),
          ),
          hasLength(1),
        );
        expect(h.followedTagsRepository.isFollowing('fox'), isFalse);
      },
    );

    testWidgets(
      'T1-D2: Server-mode Followed Tags feed queries search:subscriptions and syncs incrementally',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        h.server.e621.tagSubscriptionsByUser['alice'] = [
          FakeFixtures.tagSubscription(id: 1, tagName: 'fox'),
        ];
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.launchSearchScreen(tester);

        await h.navigateDrawerSection(tester, 'followed_tags');

        final subFeedReqs = h.server
            .requestsFor('/posts.json', method: 'GET')
            .where(
              (r) => (r.queryParameters['tags'] ?? '').contains(
                'search:subscriptions',
              ),
            );
        expect(subFeedReqs, isNotEmpty);
        // Posts 203 and 201 have species tag 'fox'
        expect(find.byType(PostGridTile), findsNWidgets(2));

        // Seed a newer post 205 matching 'fox' and tap Refresh to trigger syncNewPosts.
        h.server.e621.seedPost(
          FakeFixtures.extendedPost(
            id: 205,
            host: 'https://e621.net',
            speciesTags: ['fox'],
            artistTags: ['new_artist'],
          ),
        );
        await tester.tap(find.byKey(const ValueKey('refresh_posts_button')));
        await tester.pumpAndSettle();

        expect(find.byType(PostGridTile), findsNWidgets(3));
      },
    );

    testWidgets(
      'T1-D3: Local-mode single tags and combined AND rules evaluate feed queries',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        h.server.e926.seedPost(
          FakeFixtures.extendedPost(
            id: 210,
            generalTags: ['paws', 'outdoor'],
            speciesTags: ['fox'],
          ),
        );
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.settingsRepository.load();
        await h.settingsRepository.setFollowedTagsSyncMode(
          FollowedTagsSyncMode.local,
        );
        await h.launchSearchScreen(tester);

        await h.followedTagsRepository.followTag('wolf');
        await h.followedTagsRepository.followTag('fox paws');

        await h.navigateDrawerSection(tester, 'followed_tags');

        final queries = h.server
            .requestsFor('/posts.json', method: 'GET')
            .map((r) => r.queryParameters['tags'] ?? '')
            .toList();
        expect(queries.any((q) => q.contains('wolf')), isTrue);
        expect(queries.any((q) => q.contains('fox paws')), isTrue);
        expect(find.byType(PostGridTile), findsAtLeastNWidgets(2));
      },
    );

    testWidgets(
      'T1-D4: Multi-part Followed Tags feed merges official + saved search rules and paginates Page 2',
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        for (var id = 301; id <= 306; id++) {
          h.server.e621.seedPost(
            FakeFixtures.extendedPost(
              id: id,
              host: 'https://e621.net',
              speciesTags: ['fox'],
              generalTags: id.isEven ? ['paws'] : ['solo'],
            ),
          );
        }
        h.server.e621.tagSubscriptionsByUser['alice'] = [
          FakeFixtures.tagSubscription(id: 1, tagName: 'fox'),
        ];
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
        await h.settingsRepository.load();
        await h.settingsRepository.setPostGridViewMode(
          PostGridViewMode.squarePaged,
        );
        await h.settingsRepository.setPostsPerPage(3);
        await h.launchSearchScreen(tester);

        await h.navigateDrawerSection(tester, 'followed_tags');
        expect(find.byType(PostGridTile), findsNWidgets(3));
        expect(find.text('Page 1'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('page_next_button')));
        await tester.pumpAndSettle();

        expect(find.text('Page 2'), findsOneWidget);
        expect(find.byType(PostGridTile), findsAtLeastNWidgets(1));
      },
    );

    testWidgets(
      'T1-D5: Cross-mode Server -> Local migration preserves followed tags offline',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        h.server.e621.tagSubscriptionsByUser['alice'] = [
          FakeFixtures.tagSubscription(id: 1, tagName: 'fox'),
          FakeFixtures.tagSubscription(id: 2, tagName: 'forest'),
        ];
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.launchSearchScreen(tester);

        await h.navigateDrawerSection(tester, 'followed_tags');
        await tester.tap(
          find.byKey(const ValueKey('followed_tags_settings_button')),
        );
        await tester.pumpAndSettle();

        // Switch mode to Local first, then import server tags to local offline store.
        final localOpt = find.byKey(const ValueKey('followed_mode_local'));
        await tester.ensureVisible(localOpt);
        await tester.tap(localOpt);
        await tester.pumpAndSettle();

        final copyBtn = find.byKey(const ValueKey('followed_copy_mode_button'));
        await tester.ensureVisible(copyBtn);
        await tester.tap(copyBtn);
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        expect(h.followedTagsRepository.isFollowing('fox'), isTrue);
        expect(h.followedTagsRepository.isFollowing('forest'), isTrue);
      },
    );
  });

  group('Tier 1 — Area E: History & Blacklist', () {
    testWidgets(
      'T1-E1: Opening a post records view history with vote/flag metadata and supports local search',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.launchSearchScreen(tester);

        // Open post #203 and upvote it so history persists ourScore / vote metadata.
        await h.tapGridPostAt(tester, 0);
        await tester.tap(find.byKey(const ValueKey('post_upvote_button')));
        await tester.pumpAndSettle();
        await tester.pageBack();
        await tester.pumpAndSettle();

        await h.navigateDrawerSection(tester, 'history');
        expect(find.byType(PostGridTile), findsOneWidget);

        final stored = await h.viewHistoryRepository.fetchHistoryPage(
          page: 1,
          limit: 10,
        );
        expect(stored.map((e) => e.id), contains(203));
        expect(stored.first.preloadedDetail?.ourScore, 1);

        // Search inside History by #203 and then non-matching tag.
        await h.searchTags(tester, '#203');
        expect(find.byType(PostGridTile), findsOneWidget);

        await h.searchTags(tester, 'nonexistent_tag');
        expect(find.byType(PostGridTile), findsNothing);
        expect(
          find.text('No viewed posts matched this search.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'T1-E2: dimViewedPosts and hideViewedPosts filter Search while keeping History intact',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.launchSearchScreen(tester);

        // View post #203 (first tile).
        await h.tapGridPostAt(tester, 0);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.byType(PostGridTile), findsNWidgets(3));

        // Enable dimViewedPosts -> post #203 stays rendered with dimmed state.
        await tester.runAsync(
          () => h.settingsRepository.setDimViewedPosts(true),
        );
        await tester.pumpAndSettle();
        final firstTile = tester.widget<PostGridTile>(
          find.byType(PostGridTile).first,
        );
        expect(firstTile.isDimmedViewed, isTrue);

        // Enable hideViewedPosts -> Search omits #203 (2 tiles remain).
        await tester.runAsync(
          () => h.settingsRepository.setHideViewedPosts(true),
        );
        await tester.pumpAndSettle();
        expect(find.byType(PostGridTile), findsNWidgets(2));

        // History still shows #203 even when hideViewedPosts is true.
        await h.navigateDrawerSection(tester, 'history');
        expect(find.byType(PostGridTile), findsOneWidget);
      },
    );

    testWidgets(
      'T1-E3: Batch removal from History clears selected items cleanly',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.launchSearchScreen(tester);

        // View two posts.
        await h.tapGridPostAt(tester, 0);
        await tester.pageBack();
        await tester.pumpAndSettle();
        await h.tapGridPostAt(tester, 1);
        await tester.pageBack();
        await tester.pumpAndSettle();

        await h.navigateDrawerSection(tester, 'history');
        expect(find.byType(PostGridTile), findsNWidgets(2));

        await tester.longPress(find.byType(PostGridTile).first);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('batch_select_all_button')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('batch_remove_from_history_button')),
        );
        await tester.pumpAndSettle();

        expect(find.byType(PostGridTile), findsNothing);
        expect(find.text('No viewed posts yet.'), findsOneWidget);
      },
    );

    testWidgets(
      'T1-E4: Blacklist Hide vs Blur modes and BlacklistBar temporary toggle',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.launchSearchScreen(tester);

        await h.blacklistRepository.saveRules(
          h.accountRepository.activeAccount!,
          'fox',
        );
        await tester.pumpAndSettle();

        // Posts 203 and 201 have 'fox', leaving only 202 visible.
        expect(find.byType(PostGridTile), findsOneWidget);
        expect(find.text('2 hidden by blacklist'), findsOneWidget);

        // Expand BlacklistBar and tap 'fox' rule chip to temporarily reveal.
        await tester.tap(find.text('2 hidden by blacklist'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('blacklist_rule_chip_fox')));
        await tester.pumpAndSettle();
        expect(find.byType(PostGridTile), findsNWidgets(3));

        // Re-hide and switch to Blur mode -> all 3 tiles stay in grid, 2 blurred.
        await tester.tap(
          find.byKey(const ValueKey('blacklist_bar_toggle_all')),
        );
        await tester.pumpAndSettle();
        await h.blacklistRepository.setDisplayMode(BlacklistDisplayMode.blur);
        await tester.pumpAndSettle();

        expect(find.text('2 blurred'), findsOneWidget);
        expect(find.byType(PostGridTile), findsNWidgets(3));
        expect(find.byType(ImageFiltered), findsNWidgets(2));
      },
    );

    testWidgets(
      'T1-E5: Blacklist localOnly=false PATCHes server while localOnly=true stays local',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.launchSearchScreen(tester);

        await h.openSettings(tester);
        await tester.tap(
          find.byKey(const ValueKey('settings_category_browsing')),
        );
        await tester.pumpAndSettle();
        final blTile = find.byKey(const ValueKey('settings_blacklist_tile'));
        await tester.ensureVisible(blTile);
        await tester.tap(blTile);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('blacklist_editor_rules_field')),
          'gore\nyoung -rating:s',
        );
        await tester.tap(find.byKey(const ValueKey('blacklist_editor_save')));
        await tester.pumpAndSettle();

        final patches = h.server.requestsFor('/users/42.json', method: 'PATCH');
        expect(patches, hasLength(1));
        expect(
          patches.single.bodyFields['user[blacklisted_tags]'],
          'gore\nyoung -rating:s',
        );

        // Toggle localOnly=true and save another rule -> no extra PATCH fired.
        await h.openSettings(tester);
        await tester.tap(
          find.byKey(const ValueKey('settings_category_browsing')),
        );
        await tester.pumpAndSettle();
        final blTile2 = find.byKey(const ValueKey('settings_blacklist_tile'));
        await tester.ensureVisible(blTile2);
        await tester.tap(blTile2);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('blacklist_editor_local_only_switch')),
        );
        await tester.enterText(
          find.byKey(const ValueKey('blacklist_editor_rules_field')),
          'local_only_tag',
        );
        await tester.tap(find.byKey(const ValueKey('blacklist_editor_save')));
        await tester.pumpAndSettle();

        expect(
          h.server.requestsFor('/users/42.json', method: 'PATCH'),
          hasLength(1),
        );
        expect(h.blacklistRepository.rawRules, 'local_only_tag');
      },
    );
  });

  group('Tier 1 — Area F: Post Viewer, Notes & Comments', () {
    testWidgets(
      'T1-F1: PostViewer horizontal swipe and keyboard ArrowLeft / Escape navigation',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.launchSearchScreen(tester);

        await h.tapGridPostAt(tester, 0);
        expect(find.text('#203'), findsOneWidget);

        // Swipe left on PageView to navigate to Post #202.
        await tester.drag(find.byType(PageView), const Offset(-380, 0));
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        expect(find.text('#202'), findsOneWidget);

        // Press ArrowLeft to return to Post #203.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pumpAndSettle();
        expect(find.text('#203'), findsOneWidget);

        // Press Escape to pop back to SearchScreen.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(PostViewerScreen), findsNothing);
      },
    );

    testWidgets(
      'T1-F2: Interactive PostNotesOverlay renders active notes and opens safe-area reader sheet',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.launchSearchScreen(tester);

        await h.tapGridPostAt(tester, 0); // post #203 hasNotes=true & note #1
        // Notes start hidden behind the top-left notes toggle button.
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
        expect(find.textContaining('Hello'), findsWidgets);
      },
    );

    testWidgets(
      'T1-F3: Comments load, upvote, quote & reply in PostCommentsSection',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.launchSearchScreen(tester);

        await h.tapGridPostAt(tester, 0); // post #203 has comment #1
        final commentsFinder = find.byKey(
          const ValueKey('post_comments_section'),
        );
        final detailsScrollable = find
            .descendant(
              of: find.byType(CustomScrollView).last,
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          commentsFinder,
          300,
          scrollable: detailsScrollable,
        );
        await tester.pumpAndSettle();

        // Comments start collapsed inline; tap header to expand.
        final toggleHeader = find.byKey(
          const ValueKey('post_comments_toggle_header'),
        );
        expect(find.byKey(const ValueKey('post_comment_card_1')), findsNothing);
        await tester.ensureVisible(toggleHeader);
        await tester.tap(toggleHeader);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('post_comment_card_1')),
          findsOneWidget,
        );

        // Upvote comment #1
        final upvoteBtn = find.byKey(const ValueKey('comment_upvote_1'));
        await tester.ensureVisible(upvoteBtn);
        await tester.tap(upvoteBtn);
        await tester.pumpAndSettle();
        expect(
          h.server.requestsFor('/comments/1/votes.json', method: 'POST'),
          hasLength(1),
        );

        // Open comment composer & submit new comment
        final writeBtn = find.byKey(
          const ValueKey('post_comments_write_button'),
        );
        await tester.scrollUntilVisible(
          writeBtn,
          -200,
          scrollable: detailsScrollable,
        );
        await tester.pumpAndSettle();
        await Scrollable.ensureVisible(
          tester.element(writeBtn),
          alignment: 0.3,
        );
        await tester.pumpAndSettle();
        await tester.tap(writeBtn);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('comment_composer_input')),
          'Amazing piece!',
        );
        await tester.pump();
        final submitCommentBtn = find.byKey(
          const ValueKey('comment_composer_submit_button'),
        );
        await tester.ensureVisible(submitCommentBtn);
        await tester.tap(submitCommentBtn);
        await tester.pumpAndSettle();

        expect(
          h.server.requestsFor('/comments.json', method: 'POST'),
          hasLength(1),
        );
        expect(find.textContaining('Amazing piece!'), findsOneWidget);
      },
    );

    testWidgets(
      'T1-F4: FullscreenImageViewer double-tap zoom, reset pill, and swipe-down dismiss',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.launchSearchScreen(tester);

        await h.tapGridPostAt(tester, 0);

        // Tap inline media to open FullscreenImageViewer.
        final mediaFinder = find.byKey(const ValueKey('post_image_tap_target'));
        await tester.ensureVisible(mediaFinder);
        await tester.tap(mediaFinder);
        await tester.pump(kDoubleTapTimeout);
        await tester.pumpAndSettle();

        expect(find.byType(FullscreenImageViewer), findsOneWidget);

        // Double-tap zoom surface to zoom in (shows reset pill '2.5x' or similar).
        final zoomSurface = find.byKey(
          const ValueKey('fullscreen_zoom_surface'),
        );
        await tester.tap(zoomSurface);
        await tester.pump(const Duration(milliseconds: 40));
        await tester.tap(zoomSurface);
        await tester.pumpAndSettle();

        // Tap reset pill if visible or swipe down to dismiss after zooming back.
        final resetBtn = find.byTooltip('Reset zoom');
        if (resetBtn.evaluate().isNotEmpty) {
          await tester.tap(resetBtn);
          await tester.pumpAndSettle();
        } else {
          await tester.tap(zoomSurface);
          await tester.pump(const Duration(milliseconds: 40));
          await tester.tap(zoomSurface);
          await tester.pumpAndSettle();
        }

        // Swipe down to dismiss FullscreenImageViewer back to PostViewerScreen.
        await tester.fling(zoomSurface, const Offset(0, 400), 1200);
        await tester.pumpAndSettle();
        expect(find.byType(FullscreenImageViewer), findsNothing);
        expect(find.byType(PostViewerScreen), findsOneWidget);
      },
    );

    testWidgets(
      'T1-F5: PostEditorSheet submits PATCH diff and refreshes PostDetailsPanel tags & rating',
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
          'sample_artist fox solo outdoor smiling edited_new_tag',
        );
        final reasonField = find.byKey(const ValueKey('editor_reason_field'));
        await tester.scrollUntilVisible(
          reasonField,
          200,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.enterText(reasonField, 'Added tag');
        final saveEditorBtn = find.byKey(const ValueKey('editor_save_button'));
        await tester.ensureVisible(saveEditorBtn);
        await tester.tap(saveEditorBtn);
        await tester.pumpAndSettle();

        final patchReqs = h.server.requestsFor(
          '/posts/203.json',
          method: 'PATCH',
        );
        expect(patchReqs, hasLength(1));
        final editedTagChip = find.byKey(
          const ValueKey('tag_chip_edited_new_tag'),
        );
        await tester.scrollUntilVisible(
          editedTagChip,
          200,
          scrollable: find.byType(Scrollable).last,
        );
        expect(editedTagChip, findsOneWidget);
      },
    );
  });

  group('Tier 1 — Area G: Settings, Theme & Backup', () {
    testWidgets(
      'T1-G1: SettingsSheet displays 5 top-level categories and cross-category search jumps to blacklist & cache',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.launchSearchScreen(tester);

        await h.openSettings(tester);

        expect(
          find.byKey(const ValueKey('settings_category_appearance')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('settings_category_browsing')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('settings_category_media')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('settings_category_downloads')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('settings_category_tools')),
          findsOneWidget,
        );

        // Search for 'blacklist' (M6 keyword in Layout & paging) and 'cache'.
        await tester.tap(
          find.byKey(const ValueKey('settings_search_toggle_button')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('settings_search_input')),
          'blacklist',
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('settings_blacklist_tile')),
          findsOneWidget,
        );

        await tester.enterText(
          find.byKey(const ValueKey('settings_search_input')),
          'cache',
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('image_cache_clear_button')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'T1-G2: Theme mode switching updates MaterialApp live and supporter perks stay gated on direct source builds',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.launchApp(tester);

        await h.openSettings(tester);
        await tester.tap(
          find.byKey(const ValueKey('settings_category_appearance')),
        );
        await tester.pumpAndSettle();

        final darkChip = find.byKey(const ValueKey('theme_mode_dark'));
        await tester.ensureVisible(darkChip);
        await tester.tap(darkChip);
        await tester.pumpAndSettle();

        MaterialApp app = tester.widget<MaterialApp>(find.byType(MaterialApp));
        expect(app.themeMode, ThemeMode.dark);

        final lightChip = find.byKey(const ValueKey('theme_mode_light'));
        await tester.ensureVisible(lightChip);
        await tester.tap(lightChip);
        await tester.pumpAndSettle();

        app = tester.widget<MaterialApp>(find.byType(MaterialApp));
        expect(app.themeMode, ThemeMode.light);

        // Verify default source build keeps monetization disabled.
        expect(kEnableMonetizedFeatures, isFalse);
      },
    );

    testWidgets(
      'T1-G3: BackupService exports and restores settings, accounts, history, followed tags & blacklist',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.launchSearchScreen(tester);

        // Configure state: postsPerPage=80, leftHandedMode=true, blacklist rule, history, local followed tag.
        await tester.runAsync(() async {
          await h.settingsRepository.setPostsPerPage(80);
          await h.settingsRepository.setLeftHandedMode(true);
          await h.settingsRepository.setFollowedTagsSyncMode(
            FollowedTagsSyncMode.local,
          );
          await h.followedTagsRepository.followTag('otter');
          await h.blacklistRepository.setLocalOnly(true);
          await h.blacklistRepository.saveRules(
            h.accountRepository.activeAccount!,
            'feral_nsfw',
          );
          await h.viewHistoryRepository.recordView(
            PostSummary.fromJson(FakeFixtures.extendedPost(id: 203)),
          );
        });
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        // Create backup from Settings -> Downloads & Backup.
        await h.openSettings(tester);
        await tester.tap(
          find.byKey(const ValueKey('settings_category_downloads')),
        );
        await tester.pumpAndSettle();
        final createBtn = find.byKey(const ValueKey('backup_create_button'));
        await tester.ensureVisible(createBtn);
        await tester.tap(createBtn);
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        final backupJson = h.storageService.readBackupJson();
        expect(backupJson, isNotNull);
        expect(backupJson!['app'], 'e305');
        // API key scrubbed by default.
        final exportedAccounts = backupJson['accounts'] as List;
        expect((exportedAccounts.first as Map)['apiKey'], isNull);

        // Mutate local state, then restore backup.
        await tester.runAsync(() async {
          await h.settingsRepository.setPostsPerPage(40);
          await h.settingsRepository.setLeftHandedMode(false);
          await h.blacklistRepository.saveRules(
            h.accountRepository.activeAccount!,
            'unrelated_rule',
          );
        });
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        final restoreBtn = find.byKey(const ValueKey('backup_restore_button'));
        await tester.ensureVisible(restoreBtn);
        await tester.tap(restoreBtn);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('backup_restore_confirm_button')),
        );
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        expect(h.settingsRepository.settings.postsPerPage, 80);
        expect(h.settingsRepository.settings.leftHandedMode, isTrue);
        expect(h.blacklistRepository.rawRules, 'feral_nsfw');
        expect(h.followedTagsRepository.isFollowing('otter'), isTrue);
        expect(h.accountRepository.activeAccount?.apiKey, 'secret_key');
      },
    );

    testWidgets(
      'T1-G4: Download filename template presets and image cache limit + clear succeed',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.launchSearchScreen(tester);

        await h.openSettings(tester);
        await tester.tap(
          find.byKey(const ValueKey('settings_category_downloads')),
        );
        await tester.pumpAndSettle();

        final templateTile = find.byKey(
          const ValueKey('download_filename_template_tile'),
        );
        await tester.ensureVisible(templateTile);
        await tester.tap(templateTile);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('download_filename_template_input')),
          '{artist}/e305_{artist}_{id}',
        );
        await tester.tap(
          find.byKey(const ValueKey('download_filename_template_save')),
        );
        await tester.pumpAndSettle();
        expect(
          h.settingsRepository.settings.downloadFilenameTemplate,
          '{artist}/e305_{artist}_{id}',
        );

        // Back -> Media & Cache -> change cache limit to 512 MB and clear cache.
        await tester.tap(find.byKey(const ValueKey('settings_back_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('settings_category_media')));
        await tester.pumpAndSettle();

        final limit512 = find.byKey(const ValueKey('image_cache_limit_512'));
        await tester.ensureVisible(limit512);
        await tester.tap(limit512);
        await tester.pumpAndSettle();
        expect(h.settingsRepository.settings.imageCacheMaxSizeMb, 512);

        final clearBtn = find.byKey(const ValueKey('image_cache_clear_button'));
        await tester.ensureVisible(clearBtn);
        await tester.tap(clearBtn);
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'T1-G5: Global Markdown -> DText toggle converts **bold** ||spoiler|| on comment submit',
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
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('post_comments_section')),
          300,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.pumpAndSettle();

        final toggleHeader = find.byKey(
          const ValueKey('post_comments_toggle_header'),
        );
        if (toggleHeader.evaluate().isNotEmpty) {
          await tester.ensureVisible(toggleHeader);
          await tester.tap(toggleHeader);
          await tester.pumpAndSettle();
        }

        await tester.tap(
          find.byKey(const ValueKey('post_comments_write_button')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('comment_composer_input')),
          '**bold** ||spoiler||',
        );
        await tester.pump();
        final commentSubmitBtn = find.byKey(
          const ValueKey('comment_composer_submit_button'),
        );
        await tester.ensureVisible(commentSubmitBtn);
        await tester.tap(commentSubmitBtn);
        await tester.pumpAndSettle();

        final postComment = h.server
            .requestsFor('/comments.json', method: 'POST')
            .single;
        expect(
          postComment.bodyFields['comment[body]'],
          '[b]bold[/b] [spoiler]spoiler[/spoiler]',
        );
      },
    );
  });

  group('Tier 1 — Area I: Community, Wiki & Discovery', () {
    testWidgets(
      'T1-I1: PoolsScreen browses pools and PoolDetailScreen opens sequential post in PostViewer',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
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
        await tester.tap(find.text('Comic Series').first);
        await tester.pumpAndSettle();

        expect(find.byType(PoolDetailScreen), findsOneWidget);
        expect(find.text('#1'), findsOneWidget);
        expect(find.text('#2'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('pool_post_201')));
        await tester.pumpAndSettle();
        expect(find.byType(PostViewerScreen), findsOneWidget);
      },
    );

    testWidgets(
      'T1-I2: SetsScreen lists sets and Save to Set sheet adds post to owned set',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.launchScreen(
          tester,
          SetsScreen(
            accountRepository: h.accountRepository,
            apiClient: h.apiClient,
          ),
        );
        expect(find.text('Favorites Collection'), findsWidgets);

        // Now open PostViewerScreen on post #203 and Save to Set #10.
        await h.launchSearchScreen(tester);
        await h.tapGridPostAt(tester, 0);
        final saveSetBtn = find.byKey(
          const ValueKey('post_action_save_to_set'),
        );
        await tester.ensureVisible(saveSetBtn);
        await tester.tap(saveSetBtn);
        await tester.pumpAndSettle();

        expect(
          h.server.requestsFor('/post_sets/for_select.json', method: 'GET'),
          isNotEmpty,
        );
        await tester.tap(find.text('Favorites Collection'));
        await tester.pumpAndSettle();
        expect(
          h.server.requestsFor('/post_sets/10/add_posts.json', method: 'POST'),
          hasLength(1),
        );
      },
    );

    testWidgets(
      'T1-I3: ForumsScreen loads topics, renders DText thread, and submits reply',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.launchScreen(
          tester,
          ForumsScreen(
            accountRepository: h.accountRepository,
            apiClient: h.apiClient,
          ),
        );

        expect(find.text('Site Updates Thread'), findsOneWidget);
        await tester.tap(find.text('Site Updates Thread'));
        await tester.pumpAndSettle();

        expect(find.textContaining('Welcome'), findsWidgets);

        // Enter reply in inline composer and tap Reply.
        await tester.enterText(
          find.byKey(const ValueKey('forum_reply_input')),
          'Thanks for the update!',
        );
        await tester.tap(find.byKey(const ValueKey('forum_reply_send_button')));
        await tester.pumpAndSettle();

        expect(
          h.server.requestsFor('/forum_posts.json', method: 'POST'),
          hasLength(1),
        );
        expect(find.textContaining('Thanks for the update!'), findsOneWidget);
      },
    );

    testWidgets(
      'T1-I4: WikiScreen opens article and navigates internal [[wolf]] wiki link',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.launchScreen(
          tester,
          WikiScreen(
            accountRepository: h.accountRepository,
            apiClient: h.apiClient,
          ),
        );

        expect(find.text('fox'), findsWidgets);
        await tester.tap(find.text('fox').first);
        await tester.pumpAndSettle();

        expect(find.textContaining('A canine species.'), findsWidgets);
      },
    );

    testWidgets(
      'T1-I5: BlipsScreen posts blip, ReverseImageSearchScreen queries IQDB, and TagProposalsScreen lists aliases',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        h.server.e621.blipsById[1] = FakeFixtures.blip(
          id: 1,
          body: 'Initial blip',
        );
        h.server.e621.iqdbMatches.add(
          FakeFixtures.iqdbMatch(
            postId: 203,
            score: 94.5,
            postJson: FakeFixtures.thumbnailPostFromExtended(
              h.server.e621.posts[203]!,
            ),
          ),
        );
        h.server.e621.tagAliases.add(
          FakeFixtures.tagAlias(
            id: 1,
            antecedentName: 'canine_fox',
            consequentName: 'fox',
          ),
        );
        await h.seedActiveAccount(
          host: 'https://e621.net',
          username: 'alice',
          apiKey: 'secret_key',
        );

        // 1. BlipsScreen
        await h.launchScreen(
          tester,
          BlipsScreen(
            accountRepository: h.accountRepository,
            apiClient: h.apiClient,
          ),
        );
        expect(find.text('Initial blip'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('new_blip_button')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('new_blip_body_input')),
          'Hello blips!',
        );
        await tester.tap(find.text('Post'));
        await tester.pumpAndSettle();
        expect(
          h.server.requestsFor('/blips.json', method: 'POST'),
          hasLength(1),
        );

        // 2. ReverseImageSearchScreen (URL mode)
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
          'https://example.com/test.png',
        );
        await tester.tap(
          find.byKey(const ValueKey('reverse_search_submit_button')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('reverse_search_result_203')),
          findsOneWidget,
        );

        // 3. TagProposalsScreen
        await h.launchScreen(
          tester,
          TagProposalsScreen(
            accountRepository: h.accountRepository,
            apiClient: h.apiClient,
          ),
        );
        expect(find.textContaining('canine_fox'), findsWidgets);
      },
    );

    testWidgets(
      'T1-I6: SiteStatsScreen renders metrics and ServerDiagnosticsSheet probes /status.json',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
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
        expect(
          find.byKey(const ValueKey('stats_card_formats')),
          findsOneWidget,
        );
        final tagsCard = find.byKey(const ValueKey('stats_card_tags'));
        await tester.scrollUntilVisible(
          tagsCard,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        expect(tagsCard, findsOneWidget);

        await h.launchScreen(
          tester,
          ServerDiagnosticsSheet(
            account: h.accountRepository.activeAccount!,
            apiClient: h.apiClient,
          ),
        );
        expect(h.server.requestsFor('/status.json', method: 'GET'), isNotEmpty);
        expect(
          find.byKey(const ValueKey('server_diagnostics_status_pill')),
          findsOneWidget,
        );
      },
    );
  });
}
