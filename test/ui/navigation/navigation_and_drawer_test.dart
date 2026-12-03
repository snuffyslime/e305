import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/user_permissions.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/navigation/app_sections.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/listings/listing_scaffold_widgets.dart';
import 'package:e305/ui/search/search_screen.dart';
import 'package:e305/ui/sections/section_placeholder_screen.dart';
import 'package:e305/ui/settings/drawer_customization_sheet.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _EmptyPostsAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    final Object body = path.endsWith('/posts.json')
        ? {'posts': const []}
        : const [];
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
    SettingsRepository settingsRepo,
    E621ApiClient api,
  })
>
_buildDeps() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final accountRepo = AccountRepository(prefs);
  await accountRepo.load();
  await accountRepo.saveAndActivate(host: 'https://e926.net');
  final settingsRepo = SettingsRepository(prefs);
  await settingsRepo.load();
  final dio = Dio()..httpClientAdapter = _EmptyPostsAdapter();
  final api = E621ApiClient(
    dio: dio,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
  );
  return (accountRepo: accountRepo, settingsRepo: settingsRepo, api: api);
}

void main() {
  testWidgets(
    'Default drawer shows Pools & Forums, hides all 12 Listings, and removes Coming soon',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      await tester.pumpWidget(
        MaterialApp(
          home: SearchScreen(
            accountRepository: deps.accountRepo,
            settingsRepository: deps.settingsRepo,
            apiClient: deps.api,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();

      // Default visible sections.
      expect(find.text('Search'), findsOneWidget);
      expect(find.text('Feed'), findsOneWidget);
      expect(find.text('Hot'), findsOneWidget);
      expect(find.text('Followed Tags'), findsOneWidget);
      expect(find.text('History'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('drawer_section_pools')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('drawer_section_forums')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('drawer_upload_post_tile')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('drawer_section_settings')),
        findsOneWidget,
      );

      // Listings, old Coming soon block, and removed app logo/title must NOT appear in drawer.
      expect(find.text('Coming soon'), findsNothing);
      expect(find.text('e305'), findsNothing);
      expect(find.byKey(const ValueKey('drawer_section_dmails')), findsNothing);
      expect(find.byKey(const ValueKey('drawer_section_wiki')), findsNothing);
      expect(find.byKey(const ValueKey('drawer_section_bans')), findsNothing);

      // Tapping Pools opens the native PoolsScreen cleanly.
      await tester.tap(find.byKey(const ValueKey('drawer_section_pools')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pools_screen')), findsOneWidget);
    },
  );

  testWidgets(
    'Search bar quick-jump recommends DMails on "dmail", ignores non-section queries, and opens DMails on tap',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      await tester.pumpWidget(
        MaterialApp(
          home: SearchScreen(
            accountRepository: deps.accountRepo,
            settingsRepository: deps.settingsRepo,
            apiClient: deps.api,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Multi-tag & exclusion queries should not trigger quick-jump.
      await tester.enterText(
        find.byKey(const ValueKey('search_bar_input')),
        'fox wolf',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('section_quick_jump_panel')),
        findsNothing,
      );

      await tester.enterText(
        find.byKey(const ValueKey('search_bar_input')),
        '-wiki',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('section_quick_jump_panel')),
        findsNothing,
      );

      // Typing "dmail" recommends Open DMails even with zero tag hits.
      await tester.enterText(
        find.byKey(const ValueKey('search_bar_input')),
        'dmail',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('section_quick_jump_panel')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('quick_jump_dmails')), findsOneWidget);

      // Tapping Open DMails opens the native DMails screen.
      await tester.tap(find.byKey(const ValueKey('quick_jump_dmails')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('dmails_screen')), findsOneWidget);

      // Returning from DMails keeps search bar synced (empty since no prior query)
      // and unfocused so quick-jump does not stay open.
      Navigator.of(tester.element(find.byKey(const ValueKey('dmails_screen'))))
          .pop();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('section_quick_jump_panel')),
        findsNothing,
      );

      // If a submitted query ("wolf") was active, typing "dmail" and jumping
      // restores "wolf" in the SearchBar so it stays in sync with the filtered grid.
      await tester.enterText(
        find.byKey(const ValueKey('search_bar_input')),
        'wolf',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('search_bar_input')),
        'dmail',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('quick_jump_dmails')));
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byKey(const ValueKey('dmails_screen'))))
          .pop();
      await tester.pumpAndSettle();
      final searchBar = tester.widget<SearchBar>(
        find.byKey(const ValueKey('search_bar_input')),
      );
      expect(searchBar.controller?.text, 'wolf');
      expect(
        find.byKey(const ValueKey('section_quick_jump_panel')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'Hamburger menu settings toggles drawer items, never crashes when all feeds are hidden, and Settings stays reachable via Search',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      await tester.pumpWidget(
        MaterialApp(
          home: SearchScreen(
            accountRepository: deps.accountRepo,
            settingsRepository: deps.settingsRepo,
            apiClient: deps.api,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open drawer -> Settings -> Hamburger menu.
      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('drawer_section_settings')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('settings_category_browsing')),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const ValueKey('settings_drawer_customization_tile')),
      );
      await tester.tap(
        find.byKey(const ValueKey('settings_drawer_customization_tile')),
      );
      await tester.pumpAndSettle();

      // Enable DMails and hide Hot.
      await tester.tap(find.byKey(const ValueKey('drawer_toggle_hot')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('drawer_toggle_dmails')),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('drawer_toggle_dmails')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('drawer_toggle_dmails')));
      await tester.pumpAndSettle();

      // Close customization dialog & Settings dialog.
      await tester.tap(find.byTooltip('Close').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Close').last);
      await tester.pumpAndSettle();

      // Drawer now shows DMails and hides Hot.
      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('drawer_section_dmails')),
        findsOneWidget,
      );
      expect(find.text('Hot'), findsNothing);
      Navigator.of(tester.element(find.byType(NavigationDrawer))).pop();
      await tester.pumpAndSettle();

      // Reorder drawer sections via SettingsRepository / ReorderableListView and verify drawer reflects custom order.
      await deps.settingsRepo.setDrawerSectionOrder([
        'forums',
        'settings',
        'search',
      ]);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();

      final forumsY = tester
          .getTopLeft(find.byKey(const ValueKey('drawer_section_forums')))
          .dy;
      final settingsY = tester
          .getTopLeft(find.byKey(const ValueKey('drawer_section_settings')))
          .dy;
      final searchY = tester.getTopLeft(find.text('Search')).dy;
      expect(forumsY, lessThan(settingsY));
      expect(settingsY, lessThan(searchY));
      Navigator.of(tester.element(find.byType(NavigationDrawer))).pop();
      await tester.pumpAndSettle();

      // Hide every single section including Search and Settings.
      for (final section in AppSectionRegistry.all) {
        await deps.settingsRepo.setDrawerSectionVisible(
          section.storageKey,
          false,
        );
      }
      await tester.pumpAndSettle();

      // Opening the drawer with zero visible destinations must not crash.
      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('drawer_account_tile')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('drawer_section_settings')),
        findsNothing,
      );
      Navigator.of(tester.element(find.byType(NavigationDrawer))).pop();
      await tester.pumpAndSettle();

      // User can still reach Settings by typing "settings" in Search bar and reset!
      await tester.enterText(
        find.byKey(const ValueKey('search_bar_input')),
        'settings',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('quick_jump_settings')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('settings_category_browsing')),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const ValueKey('settings_drawer_customization_tile')),
      );
      await tester.tap(
        find.byKey(const ValueKey('settings_drawer_customization_tile')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('drawer_reset_defaults_button')),
      );
      await tester.pumpAndSettle();

      expect(deps.settingsRepo.settings.drawerVisibilityOverrides, isEmpty);
      expect(deps.settingsRepo.settings.drawerSectionOrder, isEmpty);
    },
  );

  testWidgets(
    'SectionPlaceholderScreen reacts to account sign-in and Settings Hamburger menu tile reacts to staff permissions',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      var grantStaffPermissions = false;
      final permissions = UserPermissionsController(
        accountRepository: deps.accountRepo,
        fetchPermissions: (_) async => grantStaffPermissions
            ? const UserPermissions(
                userId: 7,
                username: 'member',
                level: 70,
                levelString: 'Moderator',
                canApprovePosts: true,
              )
            : const UserPermissions(
                userId: 7,
                username: 'member',
                level: 20,
                levelString: 'Member',
              ),
      );
      addTearDown(permissions.dispose);

      // 1. Placeholder screen starts anonymous -> shows sign-in notice ->
      // signing in via AccountRepository removes the notice immediately.
      await tester.pumpWidget(
        MaterialApp(
          home: SectionPlaceholderScreen(
            section: AppSectionRegistry.byId(AppSectionId.dmails),
            isAnonymous: true,
            accountRepository: deps.accountRepo,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('requires a signed-in account'),
        findsOneWidget,
      );

      await deps.accountRepo.saveAndActivate(
        host: 'https://e926.net',
        username: 'member',
        apiKey: 'secret_key',
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('requires a signed-in account'), findsNothing);

      // 2. Settings Hamburger menu count updates live when staff permissions refresh.
      await tester.pumpWidget(
        MaterialApp(
          home: SearchScreen(
            accountRepository: deps.accountRepo,
            settingsRepository: deps.settingsRepo,
            permissionsController: permissions,
            apiClient: deps.api,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('drawer_section_settings')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('settings_category_browsing')),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('settings_drawer_customization_tile')),
        250,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.textContaining('12 of 40 sections shown'), findsOneWidget);
      grantStaffPermissions = true;
      await permissions.refresh();
      await tester.pumpAndSettle();
      expect(find.textContaining('17 of 45 sections shown'), findsOneWidget);
    },
  );

  testWidgets(
    'Search bar replaces 3-dot button with Save Search, lets user hide every search bar button except hamburger menu, and orders default Feeds & Tools by usage priority',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      addTearDown(() {
        deps.accountRepo.dispose();
        deps.settingsRepo.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true, platform: TargetPlatform.linux),
          home: SearchScreen(
            accountRepository: deps.accountRepo,
            settingsRepository: deps.settingsRepo,
            apiClient: deps.api,
            enableOnboardingGuides: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 3-dot overflow button is gone; Semantic Search is hidden by default
      // until enabled in Settings, while Save Search is enabled by default.
      expect(
        find.byKey(const ValueKey('search_tools_overflow_button')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('save_search_button')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('search_mode_toggle_button')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('drawer_menu_button')), findsOneWidget);
      expect(find.byKey(const ValueKey('filters_button')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('refresh_posts_button')),
        findsOneWidget,
      );

      // Toggling Save Search off hides it; enabling Semantic Search shows it.
      await deps.settingsRepo.setSearchBarButtonVisible(
        SearchBarButton.saveSearch,
        false,
      );
      await deps.settingsRepo.setSearchBarButtonVisible(
        SearchBarButton.searchMode,
        true,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('save_search_button')), findsNothing);
      expect(
        find.byKey(const ValueKey('search_mode_toggle_button')),
        findsOneWidget,
      );

      // Re-enable Save Search and confirm it returns.
      await deps.settingsRepo.setSearchBarButtonVisible(
        SearchBarButton.saveSearch,
        true,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('save_search_button')), findsOneWidget);

      // Hide every customizable search bar button; hamburger menu stays visible!
      for (final button in SearchBarButton.values) {
        await deps.settingsRepo.setSearchBarButtonVisible(button, false);
      }
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('drawer_menu_button')), findsOneWidget);
      expect(find.byKey(const ValueKey('save_search_button')), findsNothing);
      expect(
        find.byKey(const ValueKey('search_mode_toggle_button')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('filters_button')), findsNothing);
      expect(find.byKey(const ValueKey('refresh_posts_button')), findsNothing);

      // Open drawer and confirm default menu order:
      // Search -> Feed -> Hot -> Favorites -> Followed Tags -> Pools -> History -> Forums -> Reverse Search
      // and Settings before Upload Post.
      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();

      final searchRect = tester.getRect(find.text('Search'));
      final feedRect = tester.getRect(find.text('Feed'));
      final hotRect = tester.getRect(find.text('Hot'));
      final poolsRect = tester.getRect(
        find.byKey(const ValueKey('drawer_section_pools')),
      );
      final historyRect = tester.getRect(find.text('History'));
      final forumsRect = tester.getRect(
        find.byKey(const ValueKey('drawer_section_forums')),
      );
      final reverseRect = tester.getRect(
        find.byKey(const ValueKey('drawer_section_reverse_search')),
      );
      final settingsRect = tester.getRect(
        find.byKey(const ValueKey('drawer_section_settings')),
      );
      final uploadRect = tester.getRect(
        find.byKey(const ValueKey('drawer_upload_post_tile')),
      );

      expect(feedRect.top, greaterThan(searchRect.top));
      expect(hotRect.top, greaterThan(feedRect.top));
      expect(poolsRect.top, greaterThan(hotRect.top));
      expect(historyRect.top, greaterThan(poolsRect.top));
      expect(forumsRect.top, greaterThan(historyRect.top));
      expect(reverseRect.top, greaterThan(forumsRect.top));
      expect(uploadRect.top, greaterThan(settingsRect.top));
    },
  );

  testWidgets(
    'Hamburger menu reorder setting groups Staff-related (above More selections, with non-staff note) and More selections cleanly',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      addTearDown(() {
        deps.accountRepo.dispose();
        deps.settingsRepo.dispose();
      });

      // 1. Non-staff view: Staff-related sits above More selections and shows
      // the non-staff viewing note plus the 7 public staff-related entries.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  key: const ValueKey('open_non_staff_sheet'),
                  onPressed: () => showDrawerCustomizationSheet(
                    context: context,
                    settingsRepository: deps.settingsRepo,
                    canModerateQueue: false,
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey('open_non_staff_sheet')));
      await tester.pumpAndSettle();

      final listScrollable = find.byType(Scrollable).last;
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('drawer_section_header_more_selections')),
        240,
        scrollable: listScrollable,
      );
      await tester.pumpAndSettle();

      final staffHeader = find.byKey(
        const ValueKey('drawer_section_header_staff_related'),
      );
      final moreHeader = find.byKey(
        const ValueKey('drawer_section_header_more_selections'),
      );
      expect(staffHeader, findsOneWidget);
      expect(moreHeader, findsOneWidget);
      expect(
        tester.getTopLeft(staffHeader).dy,
        lessThan(tester.getTopLeft(moreHeader).dy),
      );
      expect(
        find.byKey(const ValueKey('drawer_staff_related_note')),
        findsOneWidget,
      );
      expect(
        find.textContaining('non-staff users can view them too'),
        findsOneWidget,
      );
      expect(find.text('0 of 7 shown'), findsOneWidget);
      expect(find.text('0 of 13 shown'), findsOneWidget);

      // Collapsed by default: More selections & Staff-related items are tucked away.
      expect(find.byKey(const ValueKey('drawer_toggle_tags')), findsNothing);
      expect(
        find.byKey(const ValueKey('drawer_toggle_avoid_postings')),
        findsNothing,
      );

      // Expand Staff-related: shows public staff-related sections, hides real staff-only queues.
      await tester.tap(staffHeader);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('drawer_toggle_upload_whitelists')),
        200,
        scrollable: listScrollable,
      );
      expect(
        find.byKey(const ValueKey('drawer_toggle_avoid_postings')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('drawer_toggle_upload_whitelists')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('drawer_toggle_mod_actions')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('drawer_toggle_modqueue')),
        findsNothing,
      );

      // Expand More selections and enable Tags.
      await tester.scrollUntilVisible(
        moreHeader,
        200,
        scrollable: listScrollable,
      );
      await tester.tap(moreHeader);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('drawer_toggle_mascots')),
        200,
        scrollable: listScrollable,
      );
      expect(
        find.byKey(const ValueKey('drawer_toggle_mascots')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('drawer_toggle_news_updates')),
        findsOneWidget,
      );

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('drawer_toggle_tags')),
        -200,
        scrollable: listScrollable,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('drawer_toggle_tags')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('drawer_toggle_tags')));
      await tester.pumpAndSettle();
      expect(
        deps.settingsRepo.settings.isSectionVisibleInDrawer(
          AppSectionRegistry.byId(AppSectionId.tags),
        ),
        isTrue,
      );

      // Close sheet and verify staff view includes real staff-only options in Staff-related too.
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  key: const ValueKey('open_staff_sheet'),
                  onPressed: () => showDrawerCustomizationSheet(
                    context: context,
                    settingsRepository: deps.settingsRepo,
                    canModerateQueue: true,
                  ),
                  child: const Text('Open Staff'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('open_staff_sheet')));
      await tester.pumpAndSettle();

      final staffListScrollable = find.byType(Scrollable).last;
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('drawer_section_header_staff_related')),
        240,
        scrollable: staffListScrollable,
      );
      await tester.pumpAndSettle();
      expect(find.text('5 of 12 shown'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('drawer_section_header_staff_related')),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('drawer_toggle_staff_workbench')),
        200,
        scrollable: staffListScrollable,
      );
      expect(
        find.byKey(const ValueKey('drawer_toggle_modqueue')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('drawer_toggle_staff_workbench')),
        findsOneWidget,
      );

      // Partition helper preserves an item promoted from More selections to Main.
      final defaultOrder = AppSectionRegistry.defaultCustomizationOrder(
        canModerateQueue: false,
      );
      final promoted = List<AppSectionInfo>.of(defaultOrder);
      final tagsInfo = promoted.removeAt(
        promoted.indexWhere((s) => s.id == AppSectionId.tags),
      );
      promoted.insert(1, tagsInfo);
      final partition = partitionDrawerCustomizationSections(promoted);
      expect(partition.main.map((s) => s.id), contains(AppSectionId.tags));
      expect(partition.staffRelated.length, 7);
      expect(partition.moreSelections.length, 12);
    },
  );

  testWidgets(
    'Swiping right on PoolsScreen and other hamburger menus opens the hamburger drawer while swiping the page switcher does not',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      addTearDown(() {
        deps.accountRepo.dispose();
        deps.settingsRepo.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true, platform: TargetPlatform.linux),
          home: SearchScreen(
            accountRepository: deps.accountRepo,
            settingsRepository: deps.settingsRepo,
            apiClient: deps.api,
            enableOnboardingGuides: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Pools from the hamburger drawer.
      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('drawer_section_pools')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pools_screen')), findsOneWidget);

      // Swiping right on the page switcher pill must NOT open the hamburger drawer.
      final pagerPill = find.byType(ListingPagerBar);
      expect(pagerPill, findsOneWidget);
      await tester.fling(pagerPill, const Offset(160, 0), 800);
      await tester.pumpAndSettle();
      expect(find.byType(NavigationDrawer), findsNothing);

      // Swiping inward from the left edge on PoolsScreen opens the hamburger drawer!
      await tester.dragFrom(const Offset(10, 400), const Offset(240, 0));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationDrawer), findsOneWidget);

      // Selecting Forums from the drawer opened on Pools switches cleanly to Forums.
      await tester.tap(find.byKey(const ValueKey('drawer_section_forums')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('forums_screen')), findsOneWidget);

      // Swiping inward from the left edge on ForumsScreen also opens the hamburger drawer!
      await tester.dragFrom(const Offset(10, 400), const Offset(240, 0));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationDrawer), findsOneWidget);
    },
  );

  testWidgets(
    'NavigationDrawer displays Browse/Tools section headers, StadiumBorder standalone tiles, host chip, and never renders e305 text',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      addTearDown(() {
        deps.accountRepo.dispose();
        deps.settingsRepo.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true, platform: TargetPlatform.linux),
          home: SearchScreen(
            accountRepository: deps.accountRepo,
            settingsRepository: deps.settingsRepo,
            apiClient: deps.api,
            enableOnboardingGuides: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();

      expect(find.text('Browse'), findsOneWidget);
      expect(find.text('Tools'), findsOneWidget);
      expect(find.text('e305'), findsNothing);
      expect(find.text('e926.net'), findsOneWidget);

      final settingsTile = tester.widget<ListTile>(
        find.byKey(const ValueKey('drawer_section_settings')),
      );
      expect(settingsTile.shape, const StadiumBorder());
    },
  );

  testWidgets(
    'Drawer hero shows username without @host duplication and hides staff destinations for non-staff accounts',
    (tester) async {
      tester.view.physicalSize = const Size(412, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      await deps.accountRepo.saveAndActivate(
        host: 'https://e926.net',
        username: 'snuffyslime',
        apiKey: 'secret_key',
      );
      final permissions = UserPermissionsController(
        accountRepository: deps.accountRepo,
        fetchPermissions: (_) async => const UserPermissions.anonymous(),
      );
      addTearDown(() {
        permissions.dispose();
        deps.accountRepo.dispose();
        deps.settingsRepo.dispose();
      });

      expect(permissions.permissions.isStaff, isFalse);

      await tester.pumpWidget(
        MaterialApp(
          home: SearchScreen(
            accountRepository: deps.accountRepo,
            settingsRepository: deps.settingsRepo,
            permissionsController: permissions,
            apiClient: deps.api,
            enableOnboardingGuides: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();

      expect(find.text('snuffyslime'), findsOneWidget);
      expect(find.text('snuffyslime @ e926.net'), findsNothing);
      expect(find.text('e926.net'), findsOneWidget);
      expect(find.text('Signed in'), findsOneWidget);
      expect(find.text('Admin (Preview)'), findsNothing);
      expect(
        find.byKey(const ValueKey('drawer_section_modqueue')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'NavigationDrawer opens cleanly at 2.0x text scale on 320x568 and 412x915 with (20,48,20,34) insets and staff destinations without label overflow',
    (tester) async {
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      await deps.accountRepo.saveAndActivate(
        host: 'https://e926.net',
        username: 'staff_tester',
        apiKey: 'secret_key',
      );
      final permissions = UserPermissionsController(
        accountRepository: deps.accountRepo,
        fetchPermissions: (_) async => const UserPermissions(
          level: 80,
          levelString: 'Admin',
          canApprovePosts: true,
        ),
      );
      addTearDown(() {
        permissions.dispose();
        deps.accountRepo.dispose();
        deps.settingsRepo.dispose();
      });

      for (final size in const [Size(320, 568), Size(412, 915)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        tester.view.padding = const FakeViewPadding(
          left: 20,
          top: 48,
          right: 20,
          bottom: 34,
        );

        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            theme: buildAppTheme(brightness: Brightness.dark),
            home: MediaQuery(
              data: MediaQueryData(
                size: size,
                padding: const EdgeInsets.fromLTRB(20, 48, 20, 34),
                textScaler: const TextScaler.linear(2.0),
              ),
              child: SearchScreen(
                accountRepository: deps.accountRepo,
                settingsRepository: deps.settingsRepo,
                permissionsController: permissions,
                apiClient: deps.api,
                enableOnboardingGuides: false,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
        await tester.pumpAndSettle();

        expect(
          tester.takeException(),
          isNull,
          reason: 'Drawer overflow on initial open at $size @ 2.0x',
        );
        expect(find.byType(NavigationDrawer), findsOneWidget);

        final drawerScrollable = find.descendant(
          of: find.byType(NavigationDrawer),
          matching: find.byType(Scrollable),
        );
        await tester.scrollUntilVisible(
          find.text('Followed Tags'),
          150,
          scrollable: drawerScrollable,
        );
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'Drawer overflow scrolling to Followed Tags at $size @ 2.0x',
        );
        expect(find.text('Followed Tags'), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('Pending Posts'),
          150,
          scrollable: drawerScrollable,
        );
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'Drawer overflow scrolling to Pending Posts at $size @ 2.0x',
        );
        expect(find.text('Pending Posts'), findsOneWidget);
      }
    },
  );

  testWidgets(
    'NavigationDrawer renders across Light, Dark, and AMOLED at 320x568 @ 2.0x with bodyLarge uniformity and zero FittedBox or ElevatedButton',
    (tester) async {
      final deps = await _buildDeps();
      final themes = <(String, ThemeData)>[
        ('light', buildAppTheme(brightness: Brightness.light)),
        ('dark', buildAppTheme(brightness: Brightness.dark)),
        (
          'amoled',
          buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
        ),
      ];

      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      for (final entry in themes) {
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('drawer_matrix_${entry.$1}'),
            theme: entry.$2,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                padding: EdgeInsets.fromLTRB(20, 48, 20, 34),
                textScaler: TextScaler.linear(2.0),
              ),
              child: SearchScreen(
                accountRepository: deps.accountRepo,
                settingsRepository: deps.settingsRepo,
                apiClient: deps.api,
                enableOnboardingGuides: false,
                autocompleteDebounce: Duration.zero,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
        await tester.pumpAndSettle();

        expect(
          tester.takeException(),
          isNull,
          reason: '${entry.$1} drawer initial open overflow',
        );
        final drawerFinder = find.byType(NavigationDrawer);
        expect(drawerFinder, findsOneWidget);
        expect(
          find.descendant(
            of: drawerFinder,
            matching: find.byType(ElevatedButton),
          ),
          findsNothing,
        );

        final destinations = find.descendant(
          of: drawerFinder,
          matching: find.byType(NavigationDrawerDestination),
        );
        expect(destinations, findsWidgets);
        for (final el in destinations.evaluate()) {
          final destFinder = find.byWidget(el.widget);
          expect(
            find.descendant(of: destFinder, matching: find.byType(FittedBox)),
            findsNothing,
          );
          final textLabels = find.descendant(
            of: destFinder,
            matching: find.byType(Text),
          );
          expect(textLabels, findsWidgets);
          final richTexts = find.descendant(
            of: textLabels,
            matching: find.byType(RichText),
          );
          expect(richTexts, findsWidgets);
          for (final rtEl in richTexts.evaluate()) {
            final p = rtEl.renderObject! as RenderParagraph;
            expect(p.text.style?.fontSize, 16.0);
            expect(p.textScaler, const TextScaler.linear(2.0));
          }
        }
      }
    },
  );
}
