import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/blacklist/blacklist_repository.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/accounts/site_settings_screen.dart';
import 'package:e305/ui/search/search_screen.dart';
import 'package:e305/ui/tags/tag_colored_text_controller.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/expressive_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SiteSettingsAdapter implements HttpClientAdapter {
  _SiteSettingsAdapter({this.patchGate});

  Completer<void>? patchGate;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (options.method == 'GET' && options.uri.path.endsWith('/users/me.json')) {
      return _json({
        'id': 77,
        'name': 'snuffyslime',
        'blacklisted_tags': 'gore\nsnuff',
        'favorite_tags': 'fox',
        'blacklist_users': false,
        'enable_privacy_mode': false,
        'disable_user_dmails': false,
        'receive_email_notifications': false,
        'forum_notification_dot': false,
        'dmail_filter': {'id': 5, 'words': ''},
        'profile_about': 'Bio text',
        'profile_artinfo': '',
        'avatar_id': null,
        'enable_safe_mode': true,
        'comment_threshold': -10,
        'default_image_size': 'large',
        'per_page': 75,
        'time_zone': 'UTC',
        'enable_auto_complete': true,
      });
    }
    if (options.method == 'PATCH' && options.uri.path.endsWith('/users/77.json')) {
      if (patchGate != null) {
        await patchGate!.future;
      }
      return ResponseBody.fromString('', 204);
    }
    if (options.uri.path.endsWith('/tags.json')) {
      return _json([
        {'name': 'gore', 'category': 0, 'post_count': 100},
        {'name': 'snuff', 'category': 0, 'post_count': 50},
      ]);
    }
    if (options.uri.path.endsWith('/posts.json')) {
      return _json({'posts': const []});
    }
    return _json(const []);
  }

  ResponseBody _json(Object body) {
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

void main() {
  testWidgets(
    'SiteSettingsScreen shows sign-in prompt for anonymous, loads & saves minimal PATCH diff, and expands website preferences',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accountRepo = AccountRepository(prefs);
      await accountRepo.load();
      await accountRepo.saveAndActivate(host: 'https://e926.net');

      final adapter = _SiteSettingsAdapter();
      final api = E621ApiClient(
        dio: Dio()..httpClientAdapter = adapter,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      final openedUrls = <Uri>[];

      await tester.pumpWidget(
        MaterialApp(
          home: SiteSettingsScreen(
            accountRepository: accountRepo,
            apiClient: api,
            onOpenUrl: (uri) async {
              openedUrls.add(uri);
              return true;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Anonymous user sees sign-in prompt and zero API calls.
      expect(
        find.byKey(const ValueKey('site_settings_sign_in_card')),
        findsOneWidget,
      );
      expect(adapter.requests, isEmpty);

      // 2. Signing in automatically loads /users/me.json.
      await accountRepo.saveAndActivate(
        host: 'https://e926.net',
        username: 'snuffyslime',
        apiKey: 'secret',
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('site_settings_blacklisted_tags')),
        findsOneWidget,
      );
      // Verify multi-tag helper wording on Blacklisted tags & Favorite tags fields.
      final blacklistField = tester.widget<TextField>(
        find.byKey(const ValueKey('site_settings_blacklisted_tags')),
      );
      expect(
        blacklistField.decoration?.helperText,
        allOf(
          contains('multiple tags on one line separated by spaces'),
          contains('fox feral'),
          contains('both tags are present'),
        ),
      );
      final favoriteField = tester.widget<TextField>(
        find.byKey(const ValueKey('site_settings_favorite_tags')),
      );
      expect(
        favoriteField.decoration?.helperText,
        allOf(
          contains('multiple tags on the same line separated by spaces'),
          contains('fox feral'),
        ),
      );
      // Website preferences start collapsed (Option A).
      expect(
        find.byKey(const ValueKey('site_settings_safe_mode')),
        findsNothing,
      );

      // 3. Edit Blacklist + Privacy mode + expand Website preferences and change image size.
      await tester.enterText(
        find.byKey(const ValueKey('site_settings_blacklisted_tags')),
        'gore\nsnuff\npolitics',
      );
      await tester.tap(find.byKey(const ValueKey('site_settings_privacy_mode')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const ValueKey('site_settings_web_prefs_tile')),
      );
      await tester.tap(
        find.byKey(const ValueKey('site_settings_web_prefs_tile')),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const ValueKey('site_settings_image_size_fit')),
      );
      await tester.tap(
        find.byKey(const ValueKey('site_settings_image_size_fit')),
      );
      await tester.pumpAndSettle();

      // Save sends PATCH with ONLY the 3 changed fields.
      await tester.tap(find.byKey(const ValueKey('site_settings_save_button')));
      await tester.pumpAndSettle();

      final patchReq = adapter.requests.last;
      expect(patchReq.method, 'PATCH');
      expect(patchReq.uri.toString(), 'https://e926.net/users/77.json');
      expect(patchReq.data, {
        'user[blacklisted_tags]': 'gore\nsnuff\npolitics',
        'user[enable_privacy_mode]': 'true',
        'user[default_image_size]': 'fit',
      });

      // Browser security link opens https://e926.net/users/settings.
      await tester.ensureVisible(
        find.byKey(const ValueKey('site_settings_open_browser_button')),
      );
      await tester.tap(
        find.byKey(const ValueKey('site_settings_open_browser_button')),
      );
      await tester.pumpAndSettle();
      expect(openedUrls.single, Uri.parse('https://e926.net/users/settings'));
    },
  );

  testWidgets('Search quick-jump "site settings" opens native SiteSettingsScreen directly', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final accountRepo = AccountRepository(prefs);
    await accountRepo.load();
    await accountRepo.saveAndActivate(
      host: 'https://e926.net',
      username: 'snuffyslime',
      apiKey: 'secret',
    );
    final settingsRepo = SettingsRepository(prefs);
    await settingsRepo.load();
    final api = E621ApiClient(
      dio: Dio()..httpClientAdapter = _SiteSettingsAdapter(),
      rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: SearchScreen(
          accountRepository: accountRepo,
          settingsRepository: settingsRepo,
          apiClient: api,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('search_bar_input')),
      'site settings',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('quick_jump_site_settings')));
    await tester.pumpAndSettle();

    expect(find.byType(SiteSettingsScreen), findsOneWidget);
    expect(
      find.byKey(const ValueKey('site_settings_blacklisted_tags')),
      findsOneWidget,
    );
  });

  testWidgets(
    'SiteSettingsScreen syncs blacklisted_tags to BlacklistRepository and fires callback without extra PATCH, respecting localOnly',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accountRepo = AccountRepository(prefs);
      await accountRepo.load();
      await accountRepo.saveAndActivate(
        host: 'https://e926.net',
        username: 'snuffyslime',
        apiKey: 'secret',
      );
      final blacklistRepo = BlacklistRepository(prefs);
      addTearDown(blacklistRepo.dispose);

      final adapter = _SiteSettingsAdapter();
      final api = E621ApiClient(
        dio: Dio()..httpClientAdapter = adapter,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      final callbacks = <(SiteAccount, String)>[];

      await tester.pumpWidget(
        MaterialApp(
          home: SiteSettingsScreen(
            accountRepository: accountRepo,
            apiClient: api,
            blacklistRepository: blacklistRepo,
            onBlacklistedTagsSaved: (acct, tags) {
              callbacks.add((acct, tags));
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Initial load applies fetched blacklist rules & caches userId.
      expect(blacklistRepo.rawRules, 'gore\nsnuff');
      expect(prefs.getInt('e305.blacklist.user_id.${accountRepo.activeAccount!.id}'), 77);

      // Edit blacklisted_tags and save -> single PATCH, updates blacklistRepo + callback.
      await tester.enterText(
        find.byKey(const ValueKey('site_settings_blacklisted_tags')),
        'gore\nsnuff\nferal',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('site_settings_save_button')));
      await tester.pumpAndSettle();

      final patchRequests = adapter.requests
          .where((r) => r.method == 'PATCH')
          .toList();
      expect(patchRequests.length, 1);
      expect(blacklistRepo.rawRules, 'gore\nsnuff\nferal');
      expect(callbacks.single.$2, 'gore\nsnuff\nferal');

      // When localOnly is true, saving on SiteSettingsScreen does NOT overwrite local-only rules.
      await blacklistRepo.setLocalOnly(true);
      await blacklistRepo.saveRules(
        accountRepo.activeAccount!,
        'local_only_rule',
        syncToServer: false,
      );

      await tester.enterText(
        find.byKey(const ValueKey('site_settings_blacklisted_tags')),
        'gore\nsnuff\nferal\npolitics',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('site_settings_save_button')));
      await tester.pumpAndSettle();

      expect(blacklistRepo.rawRules, 'local_only_rule');
      expect(callbacks.length, 2);
      expect(callbacks.last.$2, 'gore\nsnuff\nferal\npolitics');
    },
  );

  testWidgets(
    'SiteSettingsScreen keystrokes only rebuild scoped dirty-bar / PopScope and not form body widgets',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accountRepo = AccountRepository(prefs);
      await accountRepo.load();
      await accountRepo.saveAndActivate(
        host: 'https://e926.net',
        username: 'snuffyslime',
        apiKey: 'secret',
      );
      final api = E621ApiClient(
        dio: Dio()..httpClientAdapter = _SiteSettingsAdapter(),
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: SiteSettingsScreen(
            accountRepository: accountRepo,
            apiClient: api,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('No unsaved changes'), findsOneWidget);

      final rebuiltTypesDuringKeystroke = <Type>[];
      final rebuiltKeysDuringKeystroke = <Key?>[];
      final prevHook = debugOnRebuildDirtyWidget;
      addTearDown(() => debugOnRebuildDirtyWidget = prevHook);

      debugOnRebuildDirtyWidget = (Element element, bool builtOnce) {
        rebuiltTypesDuringKeystroke.add(element.widget.runtimeType);
        rebuiltKeysDuringKeystroke.add(element.widget.key);
      };

      await tester.enterText(
        find.byKey(const ValueKey('site_settings_blacklisted_tags')),
        'gore\nsnuff\npolitics',
      );
      await tester.pump();

      debugOnRebuildDirtyWidget = prevHook;

      expect(find.text('Save changes (1)'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('site_settings_discard_button')),
        findsOneWidget,
      );
      expect(rebuiltTypesDuringKeystroke.contains(Scaffold), isFalse);
      expect(
        rebuiltKeysDuringKeystroke.contains(
          const ValueKey('site_settings_privacy_mode'),
        ),
        isFalse,
      );
      expect(
        rebuiltKeysDuringKeystroke.contains(
          const ValueKey('site_settings_favorite_tags'),
        ),
        isFalse,
      );

      // Tapping Discard resets dirty counter cleanly.
      await tester.tap(
        find.byKey(const ValueKey('site_settings_discard_button')),
      );
      await tester.pumpAndSettle();
      expect(find.text('No unsaved changes'), findsOneWidget);
    },
  );

  testWidgets(
    'SiteSettingsScreen PopScope updates canPop across clean, dirty, Discard, and in-flight saving states',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accountRepo = AccountRepository(prefs);
      await accountRepo.load();
      await accountRepo.saveAndActivate(
        host: 'https://e926.net',
        username: 'snuffyslime',
        apiKey: 'secret',
      );
      final patchGate = Completer<void>();
      final adapter = _SiteSettingsAdapter(patchGate: patchGate);
      final api = E621ApiClient(
        dio: Dio()..httpClientAdapter = adapter,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );

      final popScopeFinder = find.byWidgetPredicate((w) => w is PopScope);

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  key: const ValueKey('open_site_settings'),
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => SiteSettingsScreen(
                          accountRepository: accountRepo,
                          apiClient: api,
                        ),
                      ),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      // Push SiteSettingsScreen.
      await tester.tap(find.byKey(const ValueKey('open_site_settings')));
      await tester.pumpAndSettle();
      expect(find.byType(SiteSettingsScreen), findsOneWidget);

      // 1. Clean state -> PopScope.canPop == true and maybePop() pops cleanly without dialog.
      expect(tester.widget<PopScope<Object?>>(popScopeFinder).canPop, isTrue);
      await Navigator.of(
        tester.element(find.byType(SiteSettingsScreen)),
      ).maybePop();
      await tester.pumpAndSettle();
      expect(find.byType(SiteSettingsScreen), findsNothing);
      expect(find.text('Discard unsaved changes?'), findsNothing);

      // Re-open SiteSettingsScreen.
      await tester.tap(find.byKey(const ValueKey('open_site_settings')));
      await tester.pumpAndSettle();
      expect(tester.widget<PopScope<Object?>>(popScopeFinder).canPop, isTrue);

      // 2. Dirty state -> PopScope.canPop == false and maybePop() shows Discard dialog.
      await tester.enterText(
        find.byKey(const ValueKey('site_settings_blacklisted_tags')),
        'gore\nsnuff\npolitics',
      );
      await tester.pump();
      expect(tester.widget<PopScope<Object?>>(popScopeFinder).canPop, isFalse);

      await Navigator.of(
        tester.element(find.byType(SiteSettingsScreen)),
      ).maybePop();
      await tester.pumpAndSettle();
      expect(find.text('Discard unsaved changes?'), findsOneWidget);

      // Keep editing keeps SiteSettingsScreen open and still dirty.
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(find.byType(SiteSettingsScreen), findsOneWidget);
      expect(tester.widget<PopScope<Object?>>(popScopeFinder).canPop, isFalse);

      // Discard button resets dirty state and restores PopScope.canPop == true.
      await tester.tap(
        find.byKey(const ValueKey('site_settings_discard_button')),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<PopScope<Object?>>(popScopeFinder).canPop, isTrue);

      // 3. In-flight save -> PopScope.canPop == false and maybePop() neither pops nor shows dialog.
      await tester.enterText(
        find.byKey(const ValueKey('site_settings_blacklisted_tags')),
        'gore\nsnuff\nferal',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('site_settings_save_button')));
      await tester.pump();

      expect(find.text('Saving…'), findsOneWidget);
      expect(tester.widget<PopScope<Object?>>(popScopeFinder).canPop, isFalse);

      await Navigator.of(
        tester.element(find.byType(SiteSettingsScreen)),
      ).maybePop();
      await tester.pump();
      expect(find.byType(SiteSettingsScreen), findsOneWidget);
      expect(find.text('Discard unsaved changes?'), findsNothing);

      // Complete PATCH -> PopScope.canPop returns to true.
      patchGate.complete();
      await tester.pumpAndSettle();
      expect(tester.widget<PopScope<Object?>>(popScopeFinder).canPop, isTrue);
    },
  );

  testWidgets(
    'SiteSettingsScreen ignores selection-only and color-only controller notifications without rebuilding form or save bar',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accountRepo = AccountRepository(prefs);
      await accountRepo.load();
      await accountRepo.saveAndActivate(
        host: 'https://e926.net',
        username: 'snuffyslime',
        apiKey: 'secret',
      );
      final api = E621ApiClient(
        dio: Dio()..httpClientAdapter = _SiteSettingsAdapter(),
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: SiteSettingsScreen(
            accountRepository: accountRepo,
            apiClient: api,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final controller =
          tester
                  .widget<TextField>(
                    find.byKey(const ValueKey('site_settings_blacklisted_tags')),
                  )
                  .controller!
              as TagColoredTextController;

      final rebuiltTypes = <Type>[];
      final rebuiltKeys = <Key?>[];
      final prevHook = debugOnRebuildDirtyWidget;
      addTearDown(() => debugOnRebuildDirtyWidget = prevHook);

      debugOnRebuildDirtyWidget = (Element element, bool builtOnce) {
        rebuiltTypes.add(element.widget.runtimeType);
        rebuiltKeys.add(element.widget.key);
      };

      // 1. Selection-only change without text change.
      controller.selection = const TextSelection.collapsed(offset: 2);
      await tester.pump();

      // 2. Color-only TagColoredTextController notification (debounced online tag lookup at 350ms).
      await tester.pump(const Duration(milliseconds: 400));
      // Also fire a direct color-only notifyListeners() via selection/notify check.
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      controller.notifyListeners();
      await tester.pump();

      debugOnRebuildDirtyWidget = prevHook;

      expect(rebuiltTypes.contains(Scaffold), isFalse);
      expect(
        rebuiltTypes.any((t) => t.toString().startsWith('PopScope')),
        isFalse,
      );
      expect(
        rebuiltKeys.contains(const ValueKey('site_settings_privacy_mode')),
        isFalse,
      );
      expect(
        rebuiltKeys.contains(const ValueKey('site_settings_save_button')),
        isFalse,
      );
      expect(find.text('No unsaved changes'), findsOneWidget);
    },
  );

  testWidgets(
    'SiteSettingsScreen renders across Light, Dark, and AMOLED at 320x568 @ 2.0x with AppSectionHeader, zero ElevatedButton, and zero overflow',
    (tester) async {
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
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final accounts = AccountRepository(prefs);
        await accounts.load();
        await accounts.saveAndActivate(
          host: 'https://e926.net',
          username: 'snuffyslime',
          apiKey: 'secret',
        );
        final api = E621ApiClient(
          dio: Dio()..httpClientAdapter = _SiteSettingsAdapter(),
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        );

        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('site_settings_${entry.$1}'),
            theme: entry.$2,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                padding: EdgeInsets.fromLTRB(20, 48, 20, 34),
                textScaler: TextScaler.linear(2.0),
              ),
              child: SiteSettingsScreen(
                accountRepository: accounts,
                apiClient: api,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          tester.takeException(),
          isNull,
          reason: 'SiteSettingsScreen ${entry.$1} overflow at 320x568 @ 2.0x',
        );
        expect(find.byType(AppSectionHeader), findsWidgets);
        expect(find.byType(ElevatedButton), findsNothing);
      }
    },
  );
}
