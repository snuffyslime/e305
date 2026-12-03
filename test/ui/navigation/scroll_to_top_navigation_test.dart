import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/user_permissions.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/navigation/app_sections.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/community/pools_screen.dart';
import 'package:e305/ui/listings/listing_scaffold_widgets.dart';
import 'package:e305/ui/search/search_screen.dart';
import 'package:e305/ui/settings/settings_sheet.dart';
import 'package:e305/ui/social/user_profile_screen.dart';
import 'package:e305/ui/staff/moderator_and_admin_screens.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/desktop_navigation_rail.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ScrollToTopFakeAdapter implements HttpClientAdapter {
  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.path;
    final page = int.tryParse('${options.queryParameters['page'] ?? '1'}') ?? 1;

    if (path.endsWith('/posts.json')) {
      final posts = List<Map<String, dynamic>>.generate(30, (index) {
        final id = (page * 1000) + index + 1;
        return {
          'id': id,
          'rating': 's',
          'file': {
            'width': 600,
            'height': 600,
            'ext': 'jpg',
            'size': 24000,
            'url': 'https://static1.e926.net/data/full/$id.jpg',
          },
          'preview': {
            'width': 150,
            'height': 150,
            'url': 'https://static1.e926.net/data/preview/$id.jpg',
          },
          'sample': {
            'has': true,
            'width': 600,
            'height': 600,
            'url': 'https://static1.e926.net/data/sample/$id.jpg',
          },
          'score': {'up': 10 + index, 'down': 0, 'total': 10 + index},
          'fav_count': 5 + index,
          'is_favorited': false,
          'tags': {
            'general': ['fox', 'outdoor'],
            'species': ['fox'],
            'character': <String>[],
            'copyright': <String>[],
            'artist': ['test_artist'],
            'invalid': <String>[],
            'lore': <String>[],
            'meta': <String>[],
          },
          'flags': {
            'pending': false,
            'flagged': false,
            'deleted': false,
            'note_locked': false,
            'status_locked': false,
            'rating_locked': false,
          },
          'description': '',
          'sources': <String>[],
          'pools': <int>[],
          'relationships': {
            'parent_id': null,
            'has_children': false,
            'has_active_children': false,
            'children': <int>[],
          },
          'uploader_id': 1,
          'created_at': '2026-01-01T00:00:00Z',
          'updated_at': '2026-01-01T00:00:00Z',
        };
      });
      return _jsonResponse({'posts': posts});
    }

    if (path.endsWith('/pools.json')) {
      final pools = List<Map<String, dynamic>>.generate(30, (i) {
        return {
          'id': 100 + i,
          'name': 'Winter_Comic_$i',
          'created_at': '2026-01-01T00:00:00Z',
          'updated_at': '2026-01-02T00:00:00Z',
          'creator_id': 1,
          'creator_name': 'creator',
          'description': 'A long winter story entry #$i.',
          'is_active': true,
          'category': 'series',
          'post_ids': [1001, 1002],
          'post_count': 2,
        };
      });
      return _jsonResponse(pools);
    }

    if (path.endsWith('/forum_topics.json')) {
      final topics = List<Map<String, dynamic>>.generate(30, (i) {
        return {
          'id': 200 + i,
          'creator_id': 1,
          'creator_name': 'alice',
          'updater_id': 1,
          'updater_name': 'alice',
          'title': 'Forum Topic #$i',
          'response_count': 5 + i,
          'is_sticky': false,
          'is_locked': false,
          'is_hidden': false,
          'category_id': 1,
          'created_at': '2026-01-01T00:00:00Z',
          'updated_at': '2026-01-02T00:00:00Z',
        };
      });
      return _jsonResponse(topics);
    }

    if (path.endsWith('/forum_posts.json')) {
      final posts = List<Map<String, dynamic>>.generate(30, (i) {
        return {
          'id': 300 + i,
          'topic_id': 200,
          'creator_id': 2,
          'creator_name': 'bob',
          'updater_id': 2,
          'updater_name': 'bob',
          'body': 'Forum post body entry #$i',
          'is_hidden': false,
          'created_at': '2026-01-02T00:00:00Z',
          'updated_at': '2026-01-02T00:00:00Z',
        };
      });
      return _jsonResponse(posts);
    }

    if (path.endsWith('/staff_notes.json')) {
      final notes = List<Map<String, dynamic>>.generate(30, (i) {
        return {
          'id': 500 + i,
          'user_id': 42,
          'user_name': 'member_user',
          'creator_id': 1,
          'creator_name': 'mod_user',
          'updater_id': 1,
          'updater_name': 'mod_user',
          'body': 'Staff note #$i with details.',
          'is_deleted': false,
          'created_at': '2026-01-01T00:00:00Z',
          'updated_at': '2026-01-01T00:00:00Z',
        };
      });
      return _jsonResponse(notes);
    }

    if (path.endsWith('/users/tester.json')) {
      return _jsonResponse({
        'id': 42,
        'name': 'tester',
        'level': 20,
        'level_string': 'Member',
        'created_at': '2024-01-01T00:00:00Z',
        'post_upload_count': 25,
        'post_update_count': 120,
        'note_update_count': 10,
        'favorite_count': 50,
        'comment_count': 15,
        'forum_post_count': 8,
        'wiki_page_version_count': 3,
        'artist_version_count': 2,
        'pool_version_count': 1,
        'positive_feedback_count': 4,
        'neutral_feedback_count': 0,
        'negative_feedback_count': 0,
        'profile_about': List.filled(20, 'Bio paragraph line.').join('\n\n'),
        'profile_artinfo': 'Commissions open.',
      });
    }

    if (path.endsWith('/user_feedbacks.json')) {
      final feedbacks = List<Map<String, dynamic>>.generate(25, (i) {
        return {
          'id': 700 + i,
          'user_id': 42,
          'user_name': 'tester',
          'creator_id': 1,
          'creator_name': 'mod',
          'category': 'positive',
          'body': 'Great contribution #$i!',
          'created_at': '2026-01-01T00:00:00Z',
          'updated_at': '2026-01-01T00:00:00Z',
        };
      });
      return _jsonResponse(feedbacks);
    }

    return _jsonResponse(<Object>[]);
  }

  ResponseBody _jsonResponse(Object payload) {
    return ResponseBody.fromString(
      jsonEncode(payload),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }
}

Future<
  ({
    AccountRepository accountRepo,
    SettingsRepository settingsRepo,
    E621ApiClient api,
  })
>
_buildDeps({bool railExpanded = false}) async {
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
  await settingsRepo.setPostGridViewMode(PostGridViewMode.squarePaged);
  await settingsRepo.setDesktopRailExpanded(railExpanded);
  final dio = Dio()..httpClientAdapter = _ScrollToTopFakeAdapter();
  final api = E621ApiClient(
    dio: dio,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
  );
  return (accountRepo: accountRepo, settingsRepo: settingsRepo, api: api);
}

class _MixinTestList extends StatefulWidget {
  const _MixinTestList({super.key, required this.isActive});

  final bool isActive;

  @override
  State<_MixinTestList> createState() => _MixinTestListState();
}

class _MixinTestListState extends State<_MixinTestList>
    with AppScrollToTopStateMixin<_MixinTestList> {
  @override
  bool get isScrollToTopActive => mounted && widget.isActive;

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      controller: primaryScrollController,
      itemCount: 40,
      itemExtent: 64,
      itemBuilder: (_, index) => Text('Item $index'),
    );
  }
}

void main() {
  testWidgets(
    'AppScrollToTopController & mixin instantly jump active scrollables to 0.0 and skip inactive ones',
    (tester) async {
      final scopeController = AppScrollToTopController();
      final activeKey = GlobalKey<_MixinTestListState>();
      final inactiveKey = GlobalKey<_MixinTestListState>();

      await tester.pumpWidget(
        MaterialApp(
          home: AppScrollToTopScope(
            controller: scopeController,
            child: Scaffold(
              body: Column(
                children: [
                  Expanded(
                    child: _MixinTestList(key: activeKey, isActive: true),
                  ),
                  Expanded(
                    child: _MixinTestList(key: inactiveKey, isActive: false),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      activeKey.currentState!.primaryScrollController.jumpTo(400);
      inactiveKey.currentState!.primaryScrollController.jumpTo(350);
      await tester.pump();

      expect(activeKey.currentState!.primaryScrollController.offset, 400.0);
      expect(inactiveKey.currentState!.primaryScrollController.offset, 350.0);

      // Single jump returns true, resets active list immediately, leaves inactive untouched.
      expect(scopeController.scrollToTop(), isTrue);
      await tester.pump();

      expect(activeKey.currentState!.primaryScrollController.offset, 0.0);
      expect(inactiveKey.currentState!.primaryScrollController.offset, 350.0);

      // Calling again while already at 0.0 is a no-op returning false.
      expect(scopeController.scrollToTop(), isFalse);
    },
  );

  testWidgets(
    'AppSegmentedPillBar and ListingFilterChipStrip jump ancestor scope on re-tap without re-firing onSelected',
    (tester) async {
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);
      final scopeController = AppScrollToTopController();
      final selectedPills = <int>[];
      final selectedFilters = <String>[];
      var pill = 0;
      var filter = 'all';

      await tester.pumpWidget(
        MaterialApp(
          home: AppScrollToTopScope(
            controller: scopeController,
            child: StatefulBuilder(
              builder: (context, setState) => Scaffold(
                body: Column(
                  children: [
                    AppSegmentedPillBar<int>(
                      selectedValue: pill,
                      onSelected: (next) {
                        selectedPills.add(next);
                        setState(() => pill = next);
                      },
                      options: const [
                        AppSegmentedPillOption(
                          value: 0,
                          optionKey: ValueKey('pill_a'),
                          label: 'Alpha',
                        ),
                        AppSegmentedPillOption(
                          value: 1,
                          optionKey: ValueKey('pill_b'),
                          label: 'Beta',
                        ),
                      ],
                    ),
                    ListingFilterChipStrip<String>(
                      selectedValue: filter,
                      onSelected: (next) {
                        selectedFilters.add(next);
                        setState(() => filter = next);
                      },
                      options: const [
                        ListingFilterOption(value: 'all', label: 'All'),
                        ListingFilterOption(value: 'hot', label: 'Hot'),
                      ],
                    ),
                    Expanded(
                      child: AppScrollToTopBinding(
                        controller: scrollController,
                        child: ListView.builder(
                          controller: scrollController,
                          itemCount: 50,
                          itemExtent: 64,
                          itemBuilder: (_, i) => Text('Row $i'),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

      // Scroll down and re-tap active pill -> jumps instantly on a single pump.
      scrollController.jumpTo(500);
      await tester.pump();
      expect(scrollController.offset, 500.0);

      await tester.tap(find.byKey(const ValueKey('pill_a')));
      await tester.pump();
      expect(scrollController.offset, 0.0);
      expect(selectedPills, isEmpty);

      // Tapping a different pill switches selection and does not jump.
      scrollController.jumpTo(420);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('pill_b')));
      await tester.pump();
      expect(selectedPills, [1]);
      expect(scrollController.offset, 420.0);

      // Re-tapping active filter chip jumps instantly without firing onSelected.
      await tester.tap(find.text('All'));
      await tester.pump();
      expect(scrollController.offset, 0.0);
      expect(selectedFilters, isEmpty);
    },
  );

  testWidgets(
    'Compact NavigationDrawer re-tap instantly jumps SearchScreen and standalone PoolsScreen to 0.0 while preserving scroll across different tabs',
    (tester) async {
      tester.view.physicalSize = const Size(420, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: SearchScreen(
            accountRepository: deps.accountRepo,
            settingsRepository: deps.settingsRepo,
            apiClient: deps.api,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byType(CustomScrollView),
        findsOneWidget,
        reason:
            'SearchScreen texts: ${tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).toList()}',
      );
      ScrollableState feedScrollable() => tester.state<ScrollableState>(
        find.descendant(
          of: find.byType(CustomScrollView),
          matching: find.byType(Scrollable),
        ),
      );

      final searchTitle = AppSectionRegistry.byId(AppSectionId.search).title;
      final hotTitle = AppSectionRegistry.byId(AppSectionId.hot).title;

      // Scroll the Posts feed down.
      feedScrollable().position.jumpTo(480);
      await tester.pump();
      expect(feedScrollable().position.pixels, greaterThan(400));

      // Open drawer and switch to Hot (a DIFFERENT tab) -> then back to Search
      // should restore the saved offset rather than resetting to 0.0.
      tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
      await tester.pumpAndSettle();
      await tester.tap(find.text(hotTitle).last);
      await tester.pumpAndSettle();

      tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
      await tester.pumpAndSettle();
      await tester.tap(find.text(searchTitle).last);
      await tester.pumpAndSettle();
      expect(feedScrollable().position.pixels, greaterThan(400));

      // Now re-tap the CURRENTLY ACTIVE Search tab in the drawer -> instantly 0.0.
      tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
      await tester.pumpAndSettle();
      await tester.tap(find.text(searchTitle).last);
      await tester.pump();
      expect(feedScrollable().position.pixels, 0.0);
      await tester.pumpAndSettle();

      // Open standalone Pools section from drawer, scroll down, then re-tap Pools in drawer.
      tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('drawer_section_pools')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('drawer_section_pools')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('pools_screen')), findsOneWidget);
      final poolsScrollable = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.descendant(
                of: find.byKey(const ValueKey('pools_screen')),
                matching: find.byType(RefreshIndicator),
              ),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      poolsScrollable.position.jumpTo(520);
      await tester.pump();
      expect(poolsScrollable.position.pixels, greaterThan(400));

      // Open Pools route's drawer and re-tap Pools -> stays on Pools and jumps to 0.0!
      tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('drawer_section_pools')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('drawer_section_pools')));
      await tester.pump();
      expect(poolsScrollable.position.pixels, 0.0);
    },
  );

  testWidgets(
    'Widescreen DesktopNavigationRail re-tap instantly jumps SearchScreen and ForumsScreen (including internal sub-tabs) to 0.0',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps(railExpanded: true);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: SearchScreen(
            accountRepository: deps.accountRepo,
            settingsRepository: deps.settingsRepo,
            apiClient: deps.api,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(DesktopNavigationRail), findsOneWidget);

      final feedScrollable = tester.state<ScrollableState>(
        find.descendant(
          of: find.byType(CustomScrollView),
          matching: find.byType(Scrollable),
        ),
      );
      feedScrollable.position.jumpTo(450);
      await tester.pump();
      expect(feedScrollable.position.pixels, greaterThan(350));

      // Click active Posts destination in the desktop rail -> instant 0.0 on single pump!
      final postsRailKey = ValueKey(
        'desktop_rail_section_${AppSectionRegistry.byId(AppSectionId.search).storageKey}',
      );
      await tester.tap(find.byKey(postsRailKey));
      await tester.pump();
      expect(feedScrollable.position.pixels, 0.0);

      // Navigate to standalone Forums via the desktop rail.
      final forumsRailKey = ValueKey(
        'desktop_rail_section_${AppSectionRegistry.byId(AppSectionId.forums).storageKey}',
      );
      await tester.ensureVisible(find.byKey(forumsRailKey));
      await tester.tap(find.byKey(forumsRailKey));
      await tester.pumpAndSettle();

      ScrollableState forumsScrollable() => tester.state<ScrollableState>(
        find.descendant(
          of: find.byType(RefreshIndicator),
          matching: find.byType(Scrollable),
        ),
      );

      forumsScrollable().position.jumpTo(480);
      await tester.pump();
      expect(forumsScrollable().position.pixels, greaterThan(400));

      // Re-click active Forums in the desktop rail -> instant 0.0 on single pump!
      await tester.ensureVisible(find.byKey(forumsRailKey));
      await tester.tap(find.byKey(forumsRailKey));
      await tester.pump();
      expect(forumsScrollable().position.pixels, 0.0);

      // Scroll down again and re-tap the active Forums mode pill ("Topics") -> instant 0.0!
      forumsScrollable().position.jumpTo(420);
      await tester.pump();
      expect(forumsScrollable().position.pixels, greaterThan(350));
      await tester.tap(find.text('Topics'));
      await tester.pump();
      expect(forumsScrollable().position.pixels, 0.0);

      // Scroll down again and re-tap the active Forums category chip ("All") -> instant 0.0!
      forumsScrollable().position.jumpTo(390);
      await tester.pump();
      expect(forumsScrollable().position.pixels, greaterThan(300));
      await tester.tap(find.text('All'));
      await tester.pump();
      expect(forumsScrollable().position.pixels, 0.0);
    },
  );

  testWidgets(
    'Two-pane SettingsSheet re-tapping active category instantly jumps details pane to 0.0',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => showSettingsSheet(
                    context: context,
                    settingsRepository: deps.settingsRepo,
                  ),
                  child: const Text('Open Settings'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Settings'));
      await tester.pumpAndSettle();

      // In two-pane mode, Appearance is active on the right pane.
      expect(
        find.byKey(const ValueKey('settings_two_pane_layout')),
        findsOneWidget,
      );
      final scrollViews = find.byType(SingleChildScrollView);
      expect(scrollViews, findsAtLeastNWidgets(2));
      final detailScrollable = tester.state<ScrollableState>(
        find.descendant(
          of: scrollViews.last,
          matching: find.byType(Scrollable),
        ),
      );
      detailScrollable.position.jumpTo(300);
      await tester.pump();
      expect(detailScrollable.position.pixels, greaterThan(200));

      // Re-tap active Appearance category in the left rail -> instant 0.0!
      await tester.tap(
        find.byKey(const ValueKey('settings_category_appearance')),
      );
      await tester.pump();
      expect(detailScrollable.position.pixels, 0.0);
    },
  );

  testWidgets(
    'Two-pane StaffWorkbenchHubScreen re-tapping active tool in left rail instantly jumps embedded tool list to 0.0',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      const adminPerms = UserPermissions(
        userId: 1,
        username: 'admin',
        level: 80,
        levelString: 'Admin',
        canApprovePosts: true,
        isBdStaff: true,
        isBdAuditor: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: StaffWorkbenchHubScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
            permissions: adminPerms,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Select Staff Notes in the left rail (scroll rail down if needed).
      final staffNotesTile = find.byKey(
        const ValueKey('staff_hub_tile_staff_notes'),
      );
      final railScrollable = find.descendant(
        of: find.byKey(const ValueKey('staff_hub_rail_list')),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        staffNotesTile,
        200,
        scrollable: railScrollable,
      );
      await tester.tap(staffNotesTile);
      await tester.pumpAndSettle();

      final embeddedScrollable = tester.state<ScrollableState>(
        find.descendant(
          of: find.byType(RefreshIndicator),
          matching: find.byType(Scrollable),
        ),
      );
      embeddedScrollable.position.jumpTo(450);
      await tester.pump();
      expect(embeddedScrollable.position.pixels, greaterThan(350));

      // Re-tap active Staff Notes tile in the left rail -> instant 0.0!
      await tester.tap(staffNotesTile);
      await tester.pump();
      expect(embeddedScrollable.position.pixels, 0.0);
    },
  );

  testWidgets(
    'UserProfileScreen re-tapping active TabBar tab instantly jumps NestedScrollView to 0.0',
    (tester) async {
      tester.view.physicalSize = const Size(600, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: UserProfileScreen(
            idOrName: 'tester',
            account: deps.accountRepo.activeAccount!,
            apiClient: deps.api,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final nestedState = tester.state<NestedScrollViewState>(
        find.byType(NestedScrollView),
      );
      // Scroll outer & inner scrollables down.
      if (nestedState.outerController.hasClients &&
          nestedState.outerController.position.maxScrollExtent > 0) {
        nestedState.outerController.jumpTo(
          nestedState.outerController.position.maxScrollExtent,
        );
      }
      if (nestedState.innerController.hasClients &&
          nestedState.innerController.position.maxScrollExtent > 0) {
        nestedState.innerController.jumpTo(200);
      }
      await tester.pump();

      final scrolledBefore =
          (nestedState.outerController.hasClients
              ? nestedState.outerController.offset
              : 0.0) +
          (nestedState.innerController.hasClients
              ? nestedState.innerController.offset
              : 0.0);
      expect(scrolledBefore, greaterThan(0));

      // Re-tap active About & Art tab -> instantly jumps both inner and outer to 0.0!
      await tester.tap(find.text('About & Art'));
      await tester.pump();

      if (nestedState.outerController.hasClients) {
        expect(nestedState.outerController.offset, 0.0);
      }
      if (nestedState.innerController.hasClients) {
        expect(nestedState.innerController.offset, 0.0);
      }

      // Switch to Feedbacks tab, scroll outer header partially down so the chip
      // remains visible, then re-tap active 'All' feedback chip -> instant 0.0!
      await tester.tap(find.textContaining('Feedbacks'));
      await tester.pumpAndSettle();

      if (nestedState.outerController.hasClients &&
          nestedState.outerController.position.maxScrollExtent > 0) {
        nestedState.outerController.jumpTo(
          (nestedState.outerController.position.maxScrollExtent / 2).clamp(
            1.0,
            150.0,
          ),
        );
      }
      await tester.pump();
      expect(nestedState.outerController.offset, greaterThan(0));

      await tester.tap(find.byKey(const ValueKey('feedback_filter_all')));
      await tester.pump();
      if (nestedState.outerController.hasClients) {
        expect(nestedState.outerController.offset, 0.0);
      }
      if (nestedState.innerController.hasClients) {
        expect(nestedState.innerController.offset, 0.0);
      }
    },
  );

  testWidgets(
    'Collapsed widescreen DesktopNavigationRail re-tap instantly jumps SearchScreen to 0.0',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps(railExpanded: false);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: SearchScreen(
            accountRepository: deps.accountRepo,
            settingsRepository: deps.settingsRepo,
            apiClient: deps.api,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(DesktopNavigationRail), findsOneWidget);
      final feedScrollable = tester.state<ScrollableState>(
        find.descendant(
          of: find.byType(CustomScrollView),
          matching: find.byType(Scrollable),
        ),
      );
      feedScrollable.position.jumpTo(460);
      await tester.pump();
      expect(feedScrollable.position.pixels, greaterThan(350));

      final postsRailKey = ValueKey(
        'desktop_rail_section_${AppSectionRegistry.byId(AppSectionId.search).storageKey}',
      );
      await tester.tap(find.byKey(postsRailKey));
      await tester.pump();
      expect(feedScrollable.position.pixels, 0.0);
    },
  );

  testWidgets(
    'Standalone PoolsScreen filter chip re-tap and ListingStateBody error scroll jump to 0.0',
    (tester) async {
      tester.view.physicalSize = const Size(420, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: PoolsScreen(
            accountRepository: deps.accountRepo,
            settingsRepository: deps.settingsRepo,
            apiClient: deps.api,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final poolsScrollable = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byType(RefreshIndicator),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      poolsScrollable.position.jumpTo(450);
      await tester.pump();
      expect(poolsScrollable.position.pixels, greaterThan(350));

      await tester.tap(find.byKey(const ValueKey('pools_cat_all')));
      await tester.pump();
      expect(poolsScrollable.position.pixels, 0.0);

      // Verify ListingStateBody error state registers with AppScrollToTopScope.
      final scope = AppScrollToTopController();
      await tester.pumpWidget(
        MaterialApp(
          home: AppScrollToTopScope(
            controller: scope,
            child: Scaffold(
              body: SizedBox(
                height: 180,
                child: ListingStateBody(
                  isLoading: false,
                  isEmpty: true,
                  error: List.filled(
                    20,
                    'Network timeout detail line.',
                  ).join('\n'),
                  emptyLabel: 'Empty',
                  onRetry: () {},
                  child: const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final errorScrollable = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      errorScrollable.position.jumpTo(120);
      await tester.pump();
      expect(errorScrollable.position.pixels, greaterThan(0));

      expect(scope.scrollToTop(), isTrue);
      await tester.pump();
      expect(errorScrollable.position.pixels, 0.0);
    },
  );
}
