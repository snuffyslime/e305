import 'dart:io';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/user_permissions.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/backup/backup_service.dart';
import 'package:e305/data/followed_tags/followed_tags_database.dart';
import 'package:e305/data/followed_tags/followed_tags_repository.dart';
import 'package:e305/data/history/view_history_database.dart';
import 'package:e305/data/history/view_history_repository.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/data/storage/app_storage_service.dart';
import 'package:e305/data/supporter/supporter_models.dart';
import 'package:e305/data/tags/tag_database_repository.dart';
import 'package:e305/ui/search/justified_post_grid.dart';
import 'package:e305/ui/settings/settings_sheet.dart';
import 'package:e305/ui/supporter/supporter_customization_widgets.dart';
import 'package:e305/ui/settings/drawer_customization_sheet.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/expressive_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'SettingsSheet opens to categories only (no All), drills into each category menu, supports back & global search, and toggles 1:1 square grid',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settingsRepo = SettingsRepository(prefs);
      await settingsRepo.load();

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => showSettingsSheet(
                    context: context,
                    settingsRepository: settingsRepo,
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

      // Opens directly to the 5 categories only — no "All" category and no inline option cards yet.
      expect(find.byKey(const ValueKey('settings_category_all')), findsNothing);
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
      expect(find.text('Layout & paging'), findsNothing);
      expect(find.text('Dynamic colors'), findsNothing);

      // Tap Appearance -> enters Appearance menu only (all custom themes, AMOLED dark & custom logos are free everywhere).
      await tester.tap(
        find.byKey(const ValueKey('settings_category_appearance')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Dynamic colors'), findsOneWidget);
      expect(find.text('Appearance & supporter perks'), findsNothing);
      expect(
        find.byKey(const ValueKey('theme_palette_catppuccin')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('amoled_dark_switch')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('app_icon_option_foxfire')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('settings_support_e305_tile')),
        findsOneWidget,
      );
      expect(find.text('Layout & paging'), findsNothing);

      // Tap Back -> returns to category list.
      await tester.tap(find.byKey(const ValueKey('settings_back_button')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings_category_browsing')),
        findsOneWidget,
      );

      // Tap Browsing -> toggle Square 1:1 grid thumbnails.
      await tester.tap(
        find.byKey(const ValueKey('settings_category_browsing')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Layout & paging'), findsOneWidget);
      expect(find.text('Dynamic colors'), findsNothing);
      await tester.tap(
        find.byKey(const ValueKey('settings_square_grid_switch')),
      );
      await tester.pumpAndSettle();
      expect(settingsRepo.settings.squareGridTiles, isTrue);

      // Persist & backup round-trip for squareGridTiles.
      final reloaded = SettingsRepository(prefs);
      await reloaded.load();
      expect(reloaded.settings.squareGridTiles, isTrue);
      final backupJson = reloaded.settings.toJson();
      await reloaded.setSquareGridTiles(false);
      await reloaded.restoreFromJson(backupJson);
      expect(reloaded.settings.squareGridTiles, isTrue);

      // Tap Back -> Media & Cache shows Image loading (with per-tab Data saver
      // and consistent Preload wording) & Image cache only.
      await tester.tap(find.byKey(const ValueKey('settings_back_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings_category_media')));
      await tester.pumpAndSettle();
      expect(find.text('Image loading'), findsOneWidget);
      expect(find.text('Image cache'), findsOneWidget);
      expect(find.text('Appearance & supporter perks'), findsNothing);
      expect(find.text('Mobile data saver'), findsNothing);
      expect(find.text('Data saver'), findsOneWidget);
      expect(find.text('Preload pages on Wi-Fi'), findsOneWidget);
      expect(
        find.text(
          'Preloads every image on the current page and next 3 pages on Wi-Fi.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('on cellular data'), findsNothing);

      // Switch to Mobile data tab -> matching wording & independent Data saver.
      await tester.tap(find.byKey(const ValueKey('image_loading_tab_mobile')));
      await tester.pumpAndSettle();
      expect(find.text('Data saver'), findsOneWidget);
      expect(find.text('Preload pages on mobile data'), findsOneWidget);
      expect(
        find.text(
          'Preloads every image on the current page and next 3 pages on mobile data.',
        ),
        findsOneWidget,
      );

      // Inline search finds settings across all categories.
      await tester.tap(
        find.byKey(const ValueKey('settings_search_toggle_button')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('settings_search_input')),
        'left',
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('left_handed_mode_switch')),
        findsOneWidget,
      );
      expect(find.text('Image cache'), findsNothing);
    },
  );

  test('computeJustifiedGridLayout(forceSquare: true) lays out uniform 1:1 square tiles', () {
    final posts = [
      PostSummary(
        id: 1,
        width: 1600,
        height: 400,
        fileExt: 'png',
        score: 10,
        favCount: 5,
        rating: 's',
        duration: null,
        previewUrl: null,
        previewWebp: null,
        sampleUrl: null,
        fileUrl: null,
        isFavorited: false,
      ),
      PostSummary(
        id: 2,
        width: 400,
        height: 1600,
        fileExt: 'png',
        score: 10,
        favCount: 5,
        rating: 's',
        duration: null,
        previewUrl: null,
        previewWebp: null,
        sampleUrl: null,
        fileUrl: null,
        isFavorited: false,
      ),
      PostSummary(
        id: 3,
        width: 800,
        height: 600,
        fileExt: 'png',
        score: 10,
        favCount: 5,
        rating: 's',
        duration: null,
        previewUrl: null,
        previewWebp: null,
        sampleUrl: null,
        fileUrl: null,
        isFavorited: false,
      ),
    ];

    final layout = computeJustifiedGridLayout(
      posts: posts,
      crossAxisCount: 2,
      crossAxisExtent: 404,
      mainAxisSpacing: 4,
      crossAxisSpacing: 4,
      forceSquare: true,
    );

    expect(layout.items.length, 3);
    for (final item in layout.items) {
      expect(item.geometry.crossAxisExtent, closeTo(200, 0.01));
      expect(item.geometry.mainAxisExtent, closeTo(200, 0.01));
    }
    expect(layout.items[0].rowIndex, 0);
    expect(layout.items[1].rowIndex, 0);
    expect(layout.items[2].rowIndex, 1);
  });

  testWidgets(
    'SettingsSheet displays live category summary chips, unified card headers, live appearance preview, and respects SupporterThemePickerSection lock',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settingsRepo = SettingsRepository(prefs);
      await settingsRepo.load();
      await settingsRepo.setLeftHandedMode(true);
      await settingsRepo.setPostsPerPage(120);

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => showSettingsSheet(
                    context: context,
                    settingsRepository: settingsRepo,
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

      // Root view renders live summary chips without exposing forbidden strings.
      expect(find.text('System'), findsOneWidget);
      expect(find.text('Dynamic'), findsOneWidget);
      expect(find.text('Auto grid'), findsOneWidget);
      expect(find.text('120/page'), findsOneWidget);
      expect(find.text('Left-handed'), findsOneWidget);
      expect(find.text('All'), findsNothing);
      expect(find.text('Layout & paging'), findsNothing);
      expect(find.text('Dynamic colors'), findsNothing);

      // Appearance shows live preview card and icon-badged theme chips.
      await tester.tap(
        find.byKey(const ValueKey('settings_category_appearance')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings_live_appearance_preview')),
        findsOneWidget,
      );
      expect(find.text('Live preview'), findsOneWidget);
      expect(find.byIcon(Icons.dark_mode_rounded), findsOneWidget);

      // Tools shows unified icon-badged AI Auto-Tagging header (no duplicate text).
      await tester.tap(find.byKey(const ValueKey('settings_back_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings_category_tools')));
      await tester.pumpAndSettle();
      expect(find.text('AI Auto-Tagging'), findsOneWidget);
      expect(find.byIcon(Icons.auto_awesome_outlined), findsOneWidget);

      // SupporterThemePickerSection renders all 20 palette preview cards and
      // applies themes + AMOLED dark freely even when !isSupporter.
      await tester.tap(find.byKey(const ValueKey('settings_close_button')));
      await tester.pumpAndSettle();

      var lockedTapped = 0;
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: SupporterThemePickerSection(
                settingsRepository: settingsRepo,
                onLockedTap: () => lockedTapped++,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (final info in AppThemePalettes.all) {
        expect(
          find.byKey(ValueKey('theme_palette_${info.id}')),
          findsOneWidget,
        );
      }

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('theme_palette_catppuccin')),
        200,
      );
      await tester.tap(find.byKey(const ValueKey('theme_palette_catppuccin')));
      await tester.pumpAndSettle();
      expect(lockedTapped, 0);
      expect(
        settingsRepo.settings.effectiveThemePalette,
        AppThemePalette.catppuccin,
      );

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('amoled_dark_switch')),
        200,
      );
      await tester.tap(find.byKey(const ValueKey('amoled_dark_switch')));
      await tester.pumpAndSettle();
      expect(settingsRepo.settings.effectiveUseAmoledDark, isTrue);
    },
  );

  testWidgets(
    'SettingsSheet updates followed tags chip reactively, matches "developer" search keyword, and displays accurate category subtitles',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accountRepo = AccountRepository(prefs);
      await accountRepo.load();
      await accountRepo.saveAndActivate(host: 'https://e926.net');
      final settingsRepo = SettingsRepository(prefs);
      await settingsRepo.load();
      final api = E621ApiClient(
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      final followedRepo = FollowedTagsRepository(
        accountRepository: accountRepo,
        settingsRepository: settingsRepo,
        apiClient: api,
        database: FollowedTagsDatabase.inMemory(),
      );
      await followedRepo.initialize();
      final permissions = UserPermissionsController(
        accountRepository: accountRepo,
        fetchPermissions: (_) async => const UserPermissions.anonymous(),
      );
      addTearDown(() {
        permissions.dispose();
        followedRepo.dispose();
        accountRepo.dispose();
        settingsRepo.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => showSettingsSheet(
                    context: context,
                    settingsRepository: settingsRepo,
                    followedTagsRepository: followedRepo,
                    permissionsController: permissions,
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

      // Category subtitles accurately reflect each section's tiles.
      expect(
        find.text(
          'Theme mode, Dynamic Color, palettes, AMOLED dark, logos & Support e305',
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          'Feed tuning, grid layout, viewed posts, blacklist, gestures, search bar & drawer menu',
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          'Wi-Fi & mobile image quality, data saver, preloading & disk cache',
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          'Site settings, API keys, diagnostics, followed tags, AI & tag database',
        ),
        findsOneWidget,
      );

      // Tools summary chip starts at "0 followed" and updates live when tags are added.
      expect(find.text('0 followed'), findsOneWidget);
      await followedRepo.followTag('fox');
      await followedRepo.followTag('wolf');
      await tester.pumpAndSettle();
      expect(find.text('0 followed'), findsNothing);
      expect(find.text('2 followed'), findsOneWidget);

      // Temporary pre-release Developer preview toggle is removed in production.
      await tester.tap(
        find.byKey(const ValueKey('settings_search_toggle_button')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('settings_search_input')),
        'developer',
      );
      await tester.pumpAndSettle();
      expect(find.text('Developer preview'), findsNothing);
      expect(
        find.byKey(const ValueKey('settings_staff_preview_switch')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'SettingsSheet unifies section card headers across all 12 cards, indexes blacklist in Layout & paging, and manages quickEditTags',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final tempDir = Directory.systemTemp.createTempSync(
        'e305_settings_test_',
      );
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settingsRepo = SettingsRepository(prefs);
      await settingsRepo.load();
      await settingsRepo.toggleQuickEditTag('fox');
      await settingsRepo.toggleQuickEditTag('wolf');
      await settingsRepo.toggleQuickEditTag('solo');

      final accountRepo = AccountRepository(prefs);
      await accountRepo.load();
      await accountRepo.saveAndActivate(host: 'https://e926.net');

      final apiClient = E621ApiClient(
        dio: Dio(),
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      final followedRepo = FollowedTagsRepository(
        accountRepository: accountRepo,
        settingsRepository: settingsRepo,
        apiClient: apiClient,
        database: FollowedTagsDatabase.inMemory(),
      );
      await followedRepo.initialize();
      addTearDown(followedRepo.dispose);

      final historyRepo = ViewHistoryRepository(
        accountRepository: accountRepo,
        database: ViewHistoryDatabase.inMemory(),
      );
      await historyRepo.initialize();
      addTearDown(historyRepo.dispose);

      final tagDbRepo = TagDatabaseRepository(
        prefs: prefs,
        baseDirectoryProvider: () async => tempDir,
        fetchExports: (_) async => const [],
      );
      addTearDown(tagDbRepo.dispose);
      final permissionsController = UserPermissionsController(
        accountRepository: accountRepo,
        fetchPermissions: (_) async => const UserPermissions.anonymous(),
      );
      addTearDown(permissionsController.dispose);

      final backupService = BackupService(
        accountRepository: accountRepo,
        settingsRepository: settingsRepo,
        followedTagsRepository: followedRepo,
        viewHistoryRepository: historyRepo,
        storageService: DefaultAppStorageService(),
      );

      var blacklistTapped = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => showSettingsSheet(
                    context: context,
                    settingsRepository: settingsRepo,
                    tagDatabaseRepository: tagDbRepo,
                    followedTagsRepository: followedRepo,
                    permissionsController: permissionsController,
                    backupService: backupService,
                    onOpenBlacklist: () => blacklistTapped++,
                    onOpenSiteSettings: () {},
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

      Future<void> checkCategory(
        String categoryKey,
        List<(String title, IconData icon)> expectedCards,
      ) async {
        await tester.tap(find.byKey(ValueKey(categoryKey)));
        await tester.pumpAndSettle();
        for (final (title, icon) in expectedCards) {
          expect(
            find.text(title),
            title == 'Appearance' ? findsNWidgets(2) : findsOneWidget,
          );
          expect(find.byIcon(icon), findsAtLeastNWidgets(1));
        }
        await tester.tap(find.byKey(const ValueKey('settings_back_button')));
        await tester.pumpAndSettle();
      }

      await checkCategory('settings_category_appearance', [
        ('Appearance', Icons.palette_outlined),
      ]);
      await checkCategory('settings_category_browsing', [
        ('Layout & paging', Icons.grid_view_rounded),
        ('Actions, gestures & search', Icons.touch_app_rounded),
        ('Navigation menu', Icons.menu_open_rounded),
        ('Search bar buttons', Icons.search_rounded),
      ]);
      await checkCategory('settings_category_media', [
        ('Image loading', Icons.photo_size_select_actual_outlined),
        ('Image cache', Icons.cached_rounded),
      ]);
      await checkCategory('settings_category_downloads', [
        ('Downloads', Icons.download_outlined),
        ('Backup & restore', Icons.backup_outlined),
      ]);
      await checkCategory('settings_category_tools', [
        ('Account & followed tags', Icons.manage_accounts_outlined),
        ('AI Auto-Tagging', Icons.auto_awesome_outlined),
        ('Tag autocomplete database', Icons.sell_outlined),
      ]);

      // Search 'blacklist' surfaces Layout & paging + settings_blacklist_tile
      await tester.tap(
        find.byKey(const ValueKey('settings_search_toggle_button')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('settings_search_input')),
        'blacklist',
      );
      await tester.pumpAndSettle();
      expect(find.text('Layout & paging'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('settings_blacklist_tile')),
        findsOneWidget,
      );

      // Search 'quick edit' surfaces Quick edit tags tile
      await tester.enterText(
        find.byKey(const ValueKey('settings_search_input')),
        'quick edit',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings_quick_edit_tags_tile')),
        findsOneWidget,
      );
      expect(find.textContaining('3 pinned tags'), findsOneWidget);

      // Open Quick edit tags dialog, remove 'wolf', verify persistence
      final quickEditTile = find.byKey(
        const ValueKey('settings_quick_edit_tags_tile'),
      );
      await tester.ensureVisible(quickEditTile);
      await tester.pumpAndSettle();
      await tester.tap(quickEditTile);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings_quick_edit_tag_chip_fox')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('settings_quick_edit_tag_chip_wolf')),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Remove wolf'));
      await tester.pumpAndSettle();
      expect(settingsRepo.settings.quickEditTags, ['fox', 'solo']);

      final reloaded = SettingsRepository(prefs);
      await reloaded.load();
      expect(reloaded.settings.quickEditTags, ['fox', 'solo']);

      // Clear all remaining tags
      await tester.tap(
        find.byKey(const ValueKey('quick_edit_tags_clear_all_button')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('quick_edit_tags_empty_state')),
        findsOneWidget,
      );
      expect(settingsRepo.settings.quickEditTags, isEmpty);

      await tester.tap(
        find.byKey(const ValueKey('quick_edit_tags_done_button')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('No pinned tags'), findsOneWidget);

      // Verify tapping blacklist tile invokes callback
      await tester.enterText(
        find.byKey(const ValueKey('settings_search_input')),
        'blacklist',
      );
      await tester.pumpAndSettle();
      final blacklistTile = find.byKey(
        const ValueKey('settings_blacklist_tile'),
      );
      await tester.ensureVisible(blacklistTile);
      await tester.pumpAndSettle();
      await tester.tap(blacklistTile);
      await tester.pumpAndSettle();
      expect(blacklistTapped, 1);
    },
  );

  testWidgets(
    'SettingsSheet renders without overflow on 320x640 viewport including AI preprocess dropdown and long quickEditTags',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settingsRepo = SettingsRepository(prefs);
      await settingsRepo.load();
      await settingsRepo.setHasAcknowledgedAiTaggingWarning(true);
      await settingsRepo.setAiTaggingEnabled(true);
      await settingsRepo.toggleQuickEditTag(
        'very_long_character_tag_name_exceeding_fifty_characters_test',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => showSettingsSheet(
                    context: context,
                    settingsRepository: settingsRepo,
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
      expect(tester.takeException(), isNull);

      for (final categoryKey in const [
        'settings_category_appearance',
        'settings_category_media',
        'settings_category_downloads',
      ]) {
        final categoryTile = find.byKey(ValueKey(categoryKey));
        await tester.ensureVisible(categoryTile);
        await tester.pumpAndSettle();
        await tester.tap(categoryTile);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.tap(find.byKey(const ValueKey('settings_back_button')));
        await tester.pumpAndSettle();
      }

      // Tools -> AI Auto-Tagging -> Custom preset -> preprocess dropdown
      final toolsTile = find.byKey(const ValueKey('settings_category_tools'));
      await tester.ensureVisible(toolsTile);
      await tester.pumpAndSettle();
      await tester.tap(toolsTile);
      await tester.pumpAndSettle();
      final customPreset = find.byKey(const ValueKey('ai_hf_preset_custom'));
      await tester.ensureVisible(customPreset);
      await tester.pumpAndSettle();
      await tester.tap(customPreset);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('ai_hf_custom_preprocess_dropdown')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const ValueKey('settings_back_button')));
      await tester.pumpAndSettle();

      // Browsing -> Quick edit tags dialog with 50+ char tag
      final browsingTile = find.byKey(
        const ValueKey('settings_category_browsing'),
      );
      await tester.ensureVisible(browsingTile);
      await tester.pumpAndSettle();
      await tester.tap(browsingTile);
      await tester.pumpAndSettle();
      final quickEditTile = find.byKey(
        const ValueKey('settings_quick_edit_tags_tile'),
      );
      await tester.ensureVisible(quickEditTile);
      await tester.pumpAndSettle();
      await tester.tap(quickEditTile);
      await tester.pumpAndSettle();
      expect(
        find.text(
          'very_long_character_tag_name_exceeding_fifty_characters_test',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'SettingsSheet and DrawerCustomizationSheet render across Light, Dark, and AMOLED at 320x568 @ 2.0x with >=11sp pills and zero ElevatedButton',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settingsRepo = SettingsRepository(prefs);
      await settingsRepo.load();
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
            key: ValueKey('settings_matrix_${entry.$1}'),
            theme: entry.$2,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                padding: EdgeInsets.fromLTRB(20, 48, 20, 34),
                textScaler: TextScaler.linear(2.0),
              ),
              child: Scaffold(
                body: Builder(
                  builder: (context) => Center(
                    child: FilledButton(
                      onPressed: () => showSettingsSheet(
                        context: context,
                        settingsRepository: settingsRepo,
                      ),
                      child: const Text('Settings'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Settings'));
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'SettingsSheet ${entry.$1} overflow at 320x568 @ 2.0x',
        );
        expect(find.byType(ExpressiveHeaderBar), findsOneWidget);
        expect(find.byType(ElevatedButton), findsNothing);
        for (final el in find.byType(AppStatusPill).evaluate()) {
          final rt = find.descendant(
            of: find.byWidget(el.widget),
            matching: find.byType(RichText),
          );
          final p = rt.evaluate().first.renderObject! as RenderParagraph;
          expect(p.text.style?.fontSize ?? 11.0, greaterThanOrEqualTo(11.0));
        }
        await tester.tap(find.byKey(const ValueKey('settings_close_button')));
        await tester.pumpAndSettle();

        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('drawer_cust_${entry.$1}'),
            theme: entry.$2,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                padding: EdgeInsets.fromLTRB(20, 48, 20, 34),
                textScaler: TextScaler.linear(2.0),
              ),
              child: Scaffold(
                body: Builder(
                  builder: (context) => Center(
                    child: FilledButton(
                      onPressed: () => showDrawerCustomizationSheet(
                        context: context,
                        settingsRepository: settingsRepo,
                        canModerateQueue: false,
                      ),
                      child: const Text('Drawer Cust'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Drawer Cust'));
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'DrawerCustomizationSheet ${entry.$1} overflow @ 2.0x',
        );
        expect(find.byType(ExpressiveHeaderBar), findsOneWidget);
        expect(find.byType(ElevatedButton), findsNothing);
      }
    },
  );

  testWidgets(
    'SettingsSheet exposes downloadOnFavorite, videoLongPressSpeed, and showNewPostPills with search and zero overflow across Light/Dark/AMOLED @ 320x568 x 2.0x',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settingsRepo = SettingsRepository(prefs);
      addTearDown(settingsRepo.dispose);
      await settingsRepo.load();

      final themes = <(String, ThemeData)>[
        ('Light', buildAppTheme(brightness: Brightness.light)),
        ('Dark', buildAppTheme(brightness: Brightness.dark)),
        (
          'AMOLED',
          buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
        ),
      ];

      for (final (themeName, theme) in themes) {
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('settings_new_controls_$themeName'),
            theme: theme,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                textScaler: TextScaler.linear(2.0),
              ),
              child: Scaffold(
                body: Builder(
                  builder: (context) => Center(
                    child: FilledButton(
                      onPressed: () => showSettingsSheet(
                        context: context,
                        settingsRepository: settingsRepo,
                      ),
                      child: const Text('Open Settings'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Settings'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('settings_category_browsing')),
        );
        await tester.pumpAndSettle();

        expect(
          tester.takeException(),
          isNull,
          reason: 'Browsing settings overflow on $themeName @ 320x568 x 2.0x',
        );

        // Scroll through the Browsing settings sheet to check all 3 new controls.
        final scrollable = find.byType(Scrollable).last;

        final newBadgeSwitch = find.byKey(
          const ValueKey('settings_show_new_post_pills_switch'),
        );
        await tester.scrollUntilVisible(
          newBadgeSwitch,
          200,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        expect(newBadgeSwitch, findsOneWidget);
        expect(
          tester.takeException(),
          isNull,
          reason: 'NEW badge switch overflow on $themeName @ 2.0x',
        );

        final speedSelector = find.byKey(
          const ValueKey('video_long_press_speed_selector'),
        );
        await tester.scrollUntilVisible(
          speedSelector,
          200,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        expect(speedSelector, findsOneWidget);
        expect(find.text('1.5×'), findsOneWidget);
        expect(find.text('2×'), findsOneWidget);
        expect(find.text('2.5×'), findsOneWidget);
        expect(find.text('3×'), findsOneWidget);
        expect(
          tester.takeException(),
          isNull,
          reason: 'Video speed selector overflow on $themeName @ 2.0x',
        );

        final dlOnFavSwitch = find.byKey(
          const ValueKey('download_on_favorite_switch'),
        );
        await tester.scrollUntilVisible(
          dlOnFavSwitch,
          200,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        expect(dlOnFavSwitch, findsOneWidget);
        expect(
          tester.takeException(),
          isNull,
          reason: 'Download on favorite switch overflow on $themeName @ 2.0x',
        );

        if (themeName == 'Light') {
          // Verify tapping toggles/chips updates SettingsRepository.
          await tester.tap(dlOnFavSwitch);
          await tester.pumpAndSettle();
          expect(settingsRepo.settings.downloadOnFavorite, isTrue);

          await tester.scrollUntilVisible(
            find.byKey(const ValueKey('video_long_press_speed_2.5')),
            -200,
            scrollable: scrollable,
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('video_long_press_speed_2.5')),
          );
          await tester.pumpAndSettle();
          expect(settingsRepo.settings.videoLongPressSpeed, 2.5);

          await tester.scrollUntilVisible(
            newBadgeSwitch,
            -200,
            scrollable: scrollable,
          );
          await tester.pumpAndSettle();
          await tester.tap(newBadgeSwitch);
          await tester.pumpAndSettle();
          expect(settingsRepo.settings.showNewPostPills, isFalse);
        }

        await tester.tap(find.byKey(const ValueKey('settings_close_button')));
        await tester.pumpAndSettle();
      }
    },
  );
}
