import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/navigation/app_sections.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/onboarding/gestures_guide_sheet.dart';
import 'package:e305/ui/search/search_screen.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/desktop_navigation_rail.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MultiMenuFakeAdapter implements HttpClientAdapter {
  final List<RequestOptions> requests = <RequestOptions>[];

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final path = options.path;
    final page = int.tryParse('${options.queryParameters['page'] ?? '1'}') ?? 1;

    if (path.endsWith('/posts.json')) {
      final posts = List<Map<String, dynamic>>.generate(12, (index) {
        final id = (page * 1000) + index + 1;
        return {
          'id': id,
          'rating': 's',
          'file': {
            'width': 600,
            'height': 600,
            'ext': 'jpg',
            'size': 24000,
            'url': null,
          },
          'preview': {'width': 150, 'height': 150, 'url': null},
          'sample': {'has': false, 'width': 600, 'height': 600, 'url': null},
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
      return _jsonResponse([
        {
          'id': 42,
          'name': 'Winter_Comic',
          'created_at': '2026-01-01T00:00:00Z',
          'updated_at': '2026-01-02T00:00:00Z',
          'creator_id': 1,
          'creator_name': 'creator',
          'description': 'A winter story.',
          'is_active': true,
          'category': 'series',
          'post_ids': <int>[],
          'post_count': 0,
        },
      ]);
    }

    if (path.endsWith('/forum_topics.json')) {
      return _jsonResponse([
        {
          'id': 101,
          'creator_id': 1,
          'creator_name': 'alice',
          'updater_id': 1,
          'updater_name': 'alice',
          'title': 'General Art Chat',
          'response_count': 5,
          'is_sticky': false,
          'is_locked': false,
          'is_hidden': false,
          'category_id': 1,
          'created_at': '2026-01-01T00:00:00Z',
          'updated_at': '2026-01-02T00:00:00Z',
        },
      ]);
    }

    if (path.endsWith('/forum_posts.json')) {
      return _jsonResponse([
        {
          'id': 201,
          'topic_id': 101,
          'creator_id': 2,
          'creator_name': 'bob',
          'updater_id': 2,
          'updater_name': 'bob',
          'body': 'Hello from forum posts!',
          'is_hidden': false,
          'created_at': '2026-01-02T00:00:00Z',
          'updated_at': '2026-01-02T00:00:00Z',
        },
      ]);
    }

    if (path.endsWith('/bans.json')) {
      final expired = options.queryParameters['search[expired]'];
      final label = expired == 'false'
          ? 'Active Ban Reason'
          : (expired == 'true' ? 'Expired Ban Reason' : 'All Ban Reason');
      return _jsonResponse([
        {
          'id': 301,
          'user_id': 9,
          'user_name': 'banned_user',
          'banner_id': 1,
          'banner_name': 'mod',
          'reason': label,
          'duration': 7,
          'is_forever': false,
          'expires_at': expired == 'true'
              ? '2020-01-01T00:00:00Z'
              : '2099-12-01T00:00:00Z',
          'created_at': '2020-01-01T00:00:00Z',
          'updated_at': '2026-01-01T00:00:00Z',
        },
      ]);
    }

    if (path.endsWith('/tags.json')) {
      final category = options.queryParameters['search[category]']?.toString();
      final tagName = switch (category) {
        '0' => 'general_fox_tag',
        '1' => 'artist_fox_tag',
        _ => 'all_fox_tag',
      };
      return _jsonResponse([
        {
          'id': 401,
          'name': tagName,
          'post_count': 1234,
          'category': int.tryParse(category ?? '0') ?? 0,
          'is_locked': false,
          'created_at': '2026-01-01T00:00:00Z',
          'updated_at': '2026-01-01T00:00:00Z',
        },
      ]);
    }

    if (path.endsWith('/news_updates.json')) {
      return _jsonResponse(<Object>[]);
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
    SharedPreferences prefs,
    AccountRepository accountRepo,
    SettingsRepository settingsRepo,
    E621ApiClient api,
    _MultiMenuFakeAdapter adapter,
  })
>
_buildDeps({
  PostGridViewMode gridMode = PostGridViewMode.squarePaged,
  bool leftHanded = false,
  bool railExpanded = false,
  bool showBansAndTags = false,
}) async {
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
  await settingsRepo.setPostGridViewMode(gridMode);
  await settingsRepo.setLeftHandedMode(leftHanded);
  await settingsRepo.setDesktopRailExpanded(railExpanded);
  if (showBansAndTags) {
    await settingsRepo.setDrawerSectionVisible(
      AppSectionRegistry.byId(AppSectionId.bans).storageKey,
      true,
    );
    await settingsRepo.setDrawerSectionVisible(
      AppSectionRegistry.byId(AppSectionId.tags).storageKey,
      true,
    );
  }
  final adapter = _MultiMenuFakeAdapter();
  final dio = Dio()..httpClientAdapter = adapter;
  final api = E621ApiClient(
    dio: dio,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
  );
  return (
    prefs: prefs,
    accountRepo: accountRepo,
    settingsRepo: settingsRepo,
    api: api,
    adapter: adapter,
  );
}

Future<void> _sendCtrlKey(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(key);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
}

void main() {
  test(
    'SettingsRepository persists, reloads, and backs up desktopRailExpanded',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = SettingsRepository(prefs);
      await repo.load();

      expect(repo.settings.desktopRailExpanded, isFalse);

      await repo.setDesktopRailExpanded(true);
      expect(repo.settings.desktopRailExpanded, isTrue);
      expect(prefs.getBool(SettingsRepository.desktopRailExpandedKey), isTrue);

      final reloaded = SettingsRepository(prefs);
      await reloaded.load();
      expect(reloaded.settings.desktopRailExpanded, isTrue);

      final exported = reloaded.settings.toJson();
      expect(exported['desktopRailExpanded'], isTrue);

      await reloaded.setDesktopRailExpanded(false);
      expect(reloaded.settings.desktopRailExpanded, isFalse);

      await reloaded.restoreFromJson(exported);
      expect(reloaded.settings.desktopRailExpanded, isTrue);
      repo.dispose();
      reloaded.dispose();
    },
  );

  testWidgets(
    '1280x800 shows permanent collapsed icons-only rail on left, swipe/Ctrl+B/menu toggles & persists, left-handed mirrors to right, and rail persists across Pools/Forums/Bans',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps(showBansAndTags: true);
      addTearDown(() {
        deps.accountRepo.dispose();
        deps.settingsRepo.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: SearchScreen(
            accountRepository: deps.accountRepo,
            settingsRepository: deps.settingsRepo,
            apiClient: deps.api,
            enableOnboardingGuides: false,
            autocompleteDebounce: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Permanent rail starts collapsed (72dp) on the left edge; no modal drawer.
      final railFinder = find.byKey(const ValueKey('desktop_navigation_rail'));
      expect(railFinder, findsOneWidget);
      expect(find.byType(NavigationDrawer), findsNothing);
      var railRect = tester.getRect(railFinder);
      expect(railRect.left, closeTo(0.0, 0.5));
      expect(railRect.width, closeTo(kDesktopRailCollapsedWidth, 0.5));

      // Collapsed rail shows tooltips including keyboard shortcuts (e.g. Pools).
      final poolsTooltip = tester.widget<Tooltip>(
        find.ancestor(
          of: find.byKey(const ValueKey('desktop_rail_section_pools')),
          matching: find.byType(Tooltip),
        ),
      );
      expect(poolsTooltip.message, contains('Pools'));
      expect(poolsTooltip.message, contains('7'));

      // Swipe right directly on the rail expands it to 268dp and persists state.
      await tester.drag(railFinder, const Offset(120, 0));
      await tester.pumpAndSettle();
      expect(deps.settingsRepo.settings.desktopRailExpanded, isTrue);
      railRect = tester.getRect(railFinder);
      expect(railRect.width, closeTo(kDesktopRailExpandedWidth, 0.5));

      // Expanded rail shows full bodyLarge labels, group headers, and account card.
      expect(
        find.descendant(of: railFinder, matching: find.text('Browse')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: railFinder, matching: find.text('Pools')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: railFinder, matching: find.text('tester')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: railFinder, matching: find.byType(FittedBox)),
        findsNothing,
      );

      // Swipe left directly on the rail collapses it back to 72dp.
      await tester.drag(railFinder, const Offset(-120, 0));
      await tester.pumpAndSettle();
      expect(deps.settingsRepo.settings.desktopRailExpanded, isFalse);
      railRect = tester.getRect(railFinder);
      expect(railRect.width, closeTo(kDesktopRailCollapsedWidth, 0.5));

      // Ctrl+B expands and collapses the rail.
      await _sendCtrlKey(tester, LogicalKeyboardKey.keyB);
      expect(deps.settingsRepo.settings.desktopRailExpanded, isTrue);
      await _sendCtrlKey(tester, LogicalKeyboardKey.keyB);
      expect(deps.settingsRepo.settings.desktopRailExpanded, isFalse);

      // Tapping search bar menu button also toggles the rail on big screens.
      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      expect(deps.settingsRepo.settings.desktopRailExpanded, isTrue);
      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      expect(deps.settingsRepo.settings.desktopRailExpanded, isFalse);

      // Left-handed mode moves rail to the right edge and mirrors swipe directions!
      await deps.settingsRepo.setLeftHandedMode(true);
      await tester.pumpAndSettle();
      railRect = tester.getRect(railFinder);
      expect(railRect.right, closeTo(1280.0, 0.5));
      expect(railRect.width, closeTo(kDesktopRailCollapsedWidth, 0.5));

      // Swipe left (inward from right edge) expands the right-side rail.
      await tester.drag(railFinder, const Offset(-120, 0));
      await tester.pumpAndSettle();
      expect(deps.settingsRepo.settings.desktopRailExpanded, isTrue);
      expect(
        tester.getRect(railFinder).width,
        closeTo(kDesktopRailExpandedWidth, 0.5),
      );

      // Swipe right (outward toward right edge) collapses the right-side rail.
      await tester.drag(railFinder, const Offset(120, 0));
      await tester.pumpAndSettle();
      expect(deps.settingsRepo.settings.desktopRailExpanded, isFalse);

      // Restore right-handed mode and verify rail stays visible across standalone menus!
      await deps.settingsRepo.setLeftHandedMode(false);
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('desktop_rail_section_pools')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pools_screen')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('desktop_navigation_rail')),
        findsOneWidget,
      );

      // Switch directly from Pools to Forums via the permanent rail.
      await tester.tap(
        find.byKey(const ValueKey('desktop_rail_section_forums')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('forums_screen')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('desktop_navigation_rail')),
        findsOneWidget,
      );

      // Switch from Forums to Bans via the permanent rail.
      final railScrollable = find
          .descendant(
            of: find.byKey(const ValueKey('desktop_navigation_rail')),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('desktop_rail_section_bans')),
        200,
        scrollable: railScrollable,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('desktop_rail_section_bans')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('bans_screen')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('desktop_navigation_rail')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Horizontal swipe on SearchScreen grid switches pages in paged mode and stays quiet in Infinite View',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps(gridMode: PostGridViewMode.squarePaged);
      addTearDown(() {
        deps.accountRepo.dispose();
        deps.settingsRepo.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: SearchScreen(
            accountRepository: deps.accountRepo,
            settingsRepository: deps.settingsRepo,
            apiClient: deps.api,
            enableOnboardingGuides: false,
            autocompleteDebounce: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Page 1'), findsOneWidget);

      // Swipe right-to-left across the middle of the post grid -> Page 2.
      await tester.dragFrom(const Offset(320, 350), const Offset(-220, 0));
      await tester.pumpAndSettle();
      expect(find.text('Page 2'), findsOneWidget);

      // Swipe left-to-right across the middle of the post grid -> Page 1.
      await tester.dragFrom(const Offset(100, 350), const Offset(220, 0));
      await tester.pumpAndSettle();
      expect(find.text('Page 1'), findsOneWidget);

      // Switch to Infinite View: horizontal swipe does nothing and causes no error.
      await deps.settingsRepo.setPostGridViewMode(
        PostGridViewMode.infiniteView,
      );
      await tester.pumpAndSettle();
      final requestsBefore = deps.adapter.requests.length;
      await tester.dragFrom(const Offset(320, 350), const Offset(-220, 0));
      await tester.pumpAndSettle();
      expect(deps.adapter.requests.length, requestsBefore);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Horizontal swipe on standalone menus switches Forums tabs, Bans filters, and Tags categories',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps(showBansAndTags: true);
      addTearDown(() {
        deps.accountRepo.dispose();
        deps.settingsRepo.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: SearchScreen(
            accountRepository: deps.accountRepo,
            settingsRepository: deps.settingsRepo,
            apiClient: deps.api,
            enableOnboardingGuides: false,
            autocompleteDebounce: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. ForumsScreen: Topics <-> Posts via content-area horizontal swipe.
      await tester.tap(
        find.byKey(const ValueKey('desktop_rail_section_forums')),
      );
      await tester.pumpAndSettle();
      expect(find.text('General Art Chat'), findsOneWidget);

      await tester.dragFrom(const Offset(900, 420), const Offset(-320, 0));
      await tester.pumpAndSettle();
      expect(find.text('Hello from forum posts!'), findsOneWidget);

      await tester.dragFrom(const Offset(400, 420), const Offset(320, 0));
      await tester.pumpAndSettle();
      expect(find.text('General Art Chat'), findsOneWidget);

      // 2. BansScreen: All -> Active -> Expired via content-area horizontal swipe.
      final railScrollable = find
          .descendant(
            of: find.byKey(const ValueKey('desktop_navigation_rail')),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('desktop_rail_section_bans')),
        200,
        scrollable: railScrollable,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('desktop_rail_section_bans')));
      await tester.pumpAndSettle();
      expect(find.text('All Ban Reason'), findsOneWidget);

      await tester.dragFrom(const Offset(900, 420), const Offset(-320, 0));
      await tester.pumpAndSettle();
      expect(find.text('Active Ban Reason'), findsOneWidget);

      await tester.dragFrom(const Offset(900, 420), const Offset(-320, 0));
      await tester.pumpAndSettle();
      expect(find.text('Expired Ban Reason'), findsOneWidget);

      // 3. TagsScreen: All -> General -> Artist via content-area horizontal swipe.
      final tagsRailScrollable = find
          .descendant(
            of: find.byKey(const ValueKey('desktop_navigation_rail')),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('desktop_rail_section_tags')),
        200,
        scrollable: tagsRailScrollable,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('desktop_rail_section_tags')));
      await tester.pumpAndSettle();
      expect(find.text('all_fox_tag'), findsOneWidget);

      await tester.dragFrom(const Offset(900, 420), const Offset(-320, 0));
      await tester.pumpAndSettle();
      expect(find.text('general_fox_tag'), findsOneWidget);

      await tester.dragFrom(const Offset(900, 420), const Offset(-320, 0));
      await tester.pumpAndSettle();
      expect(find.text('artist_fox_tag'), findsOneWidget);

      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Narrow phone 412x915 uses modal NavigationDrawer via menu button and edge swipe (no permanent rail)',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      addTearDown(() {
        deps.accountRepo.dispose();
        deps.settingsRepo.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: SearchScreen(
            accountRepository: deps.accountRepo,
            settingsRepository: deps.settingsRepo,
            apiClient: deps.api,
            enableOnboardingGuides: false,
            autocompleteDebounce: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('desktop_navigation_rail')),
        findsNothing,
      );
      expect(find.byType(NavigationDrawer), findsNothing);

      // Menu button opens modal drawer.
      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationDrawer), findsOneWidget);

      // Dismiss modal drawer.
      Navigator.of(tester.element(find.byType(NavigationDrawer))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(NavigationDrawer), findsNothing);

      // Left-edge swipe opens modal drawer.
      await tester.dragFrom(const Offset(10, 420), const Offset(240, 0));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationDrawer), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Design matrix: zero overflow across {Light, Dark, AMOLED} x {320x568 @ 2.0x, 1280x800 @ 1.3x} and GesturesGuideContent copy',
    (tester) async {
      final themes = <(String, ThemeData)>[
        ('Light', buildAppTheme(brightness: Brightness.light)),
        ('Dark', buildAppTheme(brightness: Brightness.dark)),
        (
          'AMOLED',
          buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
        ),
      ];
      final viewports = <(String, Size, double)>[
        ('320x568 @ 2.0x', const Size(320, 568), 2.0),
        ('1280x800 @ 1.3x', const Size(1280, 800), 1.3),
      ];

      for (final (themeName, theme) in themes) {
        for (final (vpName, size, scale) in viewports) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;

          final deps = await _buildDeps(railExpanded: false);
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: SearchScreen(
                accountRepository: deps.accountRepo,
                settingsRepository: deps.settingsRepo,
                apiClient: deps.api,
                enableOnboardingGuides: false,
                autocompleteDebounce: Duration.zero,
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: '$themeName $vpName (collapsed) overflowed',
          );

          if (size.width >= kDesktopNavigationRailBreakpoint) {
            await deps.settingsRepo.setDesktopRailExpanded(true);
            await tester.pumpAndSettle();
            expect(
              tester.takeException(),
              isNull,
              reason: '$themeName $vpName (expanded rail) overflowed',
            );
          }

          deps.accountRepo.dispose();
          deps.settingsRepo.dispose();
        }
      }

      // Verify updated GesturesGuideContent renders without overflow and matches new swipe behavior.
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2.0)),
            child: child!,
          ),
          home: Scaffold(
            body: GesturesGuideContent(leftHandedMode: false, onDismiss: () {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final guideScrollable = find
          .descendant(
            of: find.byKey(const ValueKey('gestures_guide_sheet')),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('Swipe across menus to switch tabs & filters'),
        150,
        scrollable: guideScrollable,
      );
      expect(
        find.text('Swipe across menus to switch tabs & filters'),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.text('Swipe from the left edge (or the side rail)'),
        150,
        scrollable: guideScrollable,
      );
      expect(
        find.text('Swipe from the left edge (or the side rail)'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
