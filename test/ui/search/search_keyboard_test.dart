import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/blacklist/blacklist_repository.dart';
import 'package:e305/data/navigation/app_sections.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/keyboard/hardware_keyboard_detector.dart';
import 'package:e305/ui/post_viewer/post_viewer_screen.dart';
import 'package:e305/ui/search/blacklist_bar.dart';
import 'package:e305/ui/search/search_screen.dart';
import 'package:e305/ui/search/section_quick_jump_panel.dart';
import 'package:e305/ui/tags/tag_autocomplete.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _postJson(int id, {String tag = 'fox'}) => {
  'id': id,
  'file': {
    'width': 800,
    'height': 800,
    'ext': 'png',
    'size': 12345,
    'url': 'https://static1.e621.net/data/$id.png',
  },
  'preview': {
    'width': 150,
    'height': 150,
    'url': 'https://static1.e621.net/data/preview/$id.jpg',
  },
  'sample': {'has': false, 'width': 800, 'height': 800, 'url': null},
  'score': {'up': 12, 'down': -1, 'total': 11},
  'fav_count': 7,
  'is_favorited': false,
  'rating': 's',
  'tags': {
    'general': [tag],
    'species': <String>[],
    'character': <String>[],
    'copyright': <String>[],
    'artist': ['test_artist'],
    'invalid': <String>[],
    'lore': <String>[],
    'meta': <String>[],
  },
  'relationships': {
    'parent_id': null,
    'has_children': false,
    'children': <int>[],
  },
  'sources': <String>[],
  'description': '',
};

class _KeyboardTestAdapter implements HttpClientAdapter {
  _KeyboardTestAdapter({this.postCountPerPage = 6});

  final int postCountPerPage;
  final List<String> requestedPaths = <String>[];
  final List<Map<String, dynamic>> requestedQueries = <Map<String, dynamic>>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    requestedPaths.add(path);
    requestedQueries.add(Map<String, dynamic>.from(options.queryParameters));

    final Object body;
    if (path.endsWith('/posts.json')) {
      final page =
          int.tryParse('${options.queryParameters['page'] ?? '1'}') ?? 1;
      final baseId = page * 1000;
      body = {
        'posts': [
          for (var i = 1; i <= postCountPerPage; i++)
            _postJson(baseId + i, tag: 'fox_$i'),
        ],
      };
    } else if (RegExp(r'/posts/\d+\.json$').hasMatch(path)) {
      final idStr = path.split('/').last.replaceAll('.json', '');
      final id = int.tryParse(idStr) ?? 1001;
      body = {'post': _postJson(id)};
    } else if (path.endsWith('/tags/autocomplete.json')) {
      body = [
        {
          'id': 1,
          'name': 'fox_tail',
          'post_count': 4200,
          'category': 0,
          'antecedent_name': null,
        },
        {
          'id': 2,
          'name': 'fox_ears',
          'post_count': 3100,
          'category': 0,
          'antecedent_name': null,
        },
      ];
    } else if (path.endsWith('/pools.json')) {
      body = const <Object>[];
    } else if (path.endsWith('/post_sets.json')) {
      body = const <Object>[];
    } else if (path.endsWith('/forum_topics.json')) {
      body = const <Object>[];
    } else if (path.endsWith('/saved_searches.json')) {
      body = {'id': 1, 'query': 'fox', 'labels': <String>[]};
    } else {
      body = const <Object>[];
    }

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
    SharedPreferences prefs,
    AccountRepository accountRepo,
    SettingsRepository settingsRepo,
    BlacklistRepository blacklistRepo,
    E621ApiClient api,
    _KeyboardTestAdapter adapter,
  })
>
_buildTestDeps({
  Map<String, Object> initialPrefs = const {},
  int postCountPerPage = 6,
  int gridColumns = 2,
  bool squareGridTiles = true,
  int postsPerPage = 6,
}) async {
  SharedPreferences.setMockInitialValues(initialPrefs);
  final prefs = await SharedPreferences.getInstance();
  final accountRepo = AccountRepository(prefs);
  await accountRepo.load();
  await accountRepo.saveAndActivate(host: 'https://e926.net');
  final settingsRepo = SettingsRepository(prefs);
  await settingsRepo.load();
  await settingsRepo.setGridColumns(gridColumns);
  await settingsRepo.setSquareGridTiles(squareGridTiles);
  await settingsRepo.setPostsPerPage(postsPerPage);
  final blacklistRepo = BlacklistRepository(prefs);
  await blacklistRepo.load();
  final adapter = _KeyboardTestAdapter(postCountPerPage: postCountPerPage);
  final dio = Dio()..httpClientAdapter = adapter;
  final api = E621ApiClient(
    dio: dio,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
  );
  return (
    prefs: prefs,
    accountRepo: accountRepo,
    settingsRepo: settingsRepo,
    blacklistRepo: blacklistRepo,
    api: api,
    adapter: adapter,
  );
}

Widget _wrapApp(
  Widget home, {
  TargetPlatform platform = TargetPlatform.linux,
  Brightness brightness = Brightness.light,
  bool useAmoledDark = false,
  double textScale = 1.0,
}) {
  final baseTheme = buildAppTheme(
    brightness: brightness,
    useAmoledDark: useAmoledDark,
  );
  return MaterialApp(
    theme: baseTheme.copyWith(platform: platform),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: home,
  );
}

Future<void> _sendCtrlKey(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  bool shift = false,
}) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  if (shift) {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  }
  await tester.sendKeyDownEvent(key);
  await tester.sendKeyUpEvent(key);
  if (shift) {
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  }
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
}

Future<void> _sendAltKey(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
  await tester.sendKeyDownEvent(key);
  await tester.sendKeyUpEvent(key);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
  await tester.pumpAndSettle();
}

Future<void> _sendShiftKey(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyDownEvent(key);
  await tester.sendKeyUpEvent(key);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    HardwareKeyboardDetectorScope.hasDetectedHardwareKeyboard.value = false;
  });

  group('Autocomplete & Quick-Jump highlightedIndex styling', () {
    testWidgets(
      'SectionQuickJumpPanel and TagSuggestionsPanel highlight active row cleanly across Light/Dark/AMOLED at 320dp @ 2.0x',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final sections = [
          AppSectionRegistry.byId(AppSectionId.pools),
          AppSectionRegistry.byId(AppSectionId.forums),
        ];
        final suggestions = [
          const TagSuggestion(
            id: 1,
            name: 'fox_tail',
            postCount: 4200,
            category: 0,
          ),
          const TagSuggestion(
            id: 2,
            name: 'fox_ears',
            postCount: 3100,
            category: 0,
          ),
        ];

        final configs = [
          (Brightness.light, false),
          (Brightness.dark, false),
          (Brightness.dark, true),
        ];

        for (final (brightness, amoled) in configs) {
          await tester.pumpWidget(
            _wrapApp(
              Scaffold(
                body: ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    SectionQuickJumpPanel(
                      sections: sections,
                      isAnonymous: false,
                      highlightedIndex: 1,
                      onSelected: (_) {},
                    ),
                    const SizedBox(height: 12),
                    TagSuggestionsPanel(
                      suggestions: suggestions,
                      highlightedIndex: 0,
                      onSelected: (_) {},
                    ),
                  ],
                ),
              ),
              brightness: brightness,
              useAmoledDark: amoled,
              textScale: 2.0,
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          final theme = Theme.of(
            tester.element(find.byType(SectionQuickJumpPanel)),
          );
          final highlightedTile = tester.widget<ListTile>(
            find.widgetWithText(ListTile, 'fox_tail'),
          );
          expect(highlightedTile.selected, isTrue);
          expect(
            highlightedTile.selectedTileColor,
            theme.colorScheme.secondaryContainer,
          );
          final unhighlightedTile = tester.widget<ListTile>(
            find.widgetWithText(ListTile, 'fox_ears'),
          );
          expect(unhighlightedTile.selected, isFalse);
        }
      },
    );
  });

  group('Type-to-search, search bar shortcuts & autocomplete navigation', () {
    testWidgets(
      'typing a printable char focuses search bar, Ctrl+L selects all, Ctrl+Shift+X clears query',
      (tester) async {
        tester.view.physicalSize = const Size(1000, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final deps = await _buildTestDeps();
        await tester.pumpWidget(
          _wrapApp(
            SearchScreen(
              accountRepository: deps.accountRepo,
              settingsRepository: deps.settingsRepo,
              apiClient: deps.api,
              autocompleteDebounce: Duration.zero,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Start typing 'f' without tapping the search bar.
        await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
        await tester.pumpAndSettle();

        final searchBar = tester.widget<SearchBar>(
          find.byKey(const ValueKey('search_bar_input')),
        );
        expect(searchBar.controller!.text, 'f');
        expect(searchBar.focusNode!.hasFocus, isTrue);

        // Set a multi-word query and verify Ctrl+L selects all text.
        searchBar.controller!.text = 'fox_tail blue_eyes';
        searchBar.focusNode!.unfocus();
        await tester.pumpAndSettle();
        expect(searchBar.focusNode!.hasFocus, isFalse);

        await _sendCtrlKey(tester, LogicalKeyboardKey.keyL);
        expect(searchBar.focusNode!.hasFocus, isTrue);
        expect(searchBar.controller!.selection.baseOffset, 0);
        expect(
          searchBar.controller!.selection.extentOffset,
          'fox_tail blue_eyes'.length,
        );

        // Ctrl+Shift+X clears the entire search query.
        await _sendCtrlKey(tester, LogicalKeyboardKey.keyX, shift: true);
        expect(searchBar.controller!.text, isEmpty);
      },
    );

    testWidgets(
      'autocomplete and quick-jump support Up/Down highlight and Enter/Tab accept',
      (tester) async {
        tester.view.physicalSize = const Size(1000, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final deps = await _buildTestDeps();
        await tester.pumpWidget(
          _wrapApp(
            SearchScreen(
              accountRepository: deps.accountRepo,
              settingsRepository: deps.settingsRepo,
              apiClient: deps.api,
              autocompleteDebounce: Duration.zero,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Focus search bar and enter 'fox' to trigger tag suggestions.
        await tester.tap(find.byKey(const ValueKey('search_bar_input')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('search_bar_input')),
          'fox',
        );
        await tester.pumpAndSettle();

        expect(find.byType(TagSuggestionsPanel), findsOneWidget);
        expect(find.text('fox_tail'), findsOneWidget);
        expect(find.text('fox_ears'), findsOneWidget);

        // Down -> index 0 ('fox_tail'), Down -> index 1 ('fox_ears').
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(
          tester.widget<TagSuggestionsPanel>(find.byType(TagSuggestionsPanel)).highlightedIndex,
          0,
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(
          tester.widget<TagSuggestionsPanel>(find.byType(TagSuggestionsPanel)).highlightedIndex,
          1,
        );

        // Enter accepts highlighted 'fox_ears' into the search bar.
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        final searchBar = tester.widget<SearchBar>(
          find.byKey(const ValueKey('search_bar_input')),
        );
        expect(searchBar.controller!.text.trim(), 'fox_ears');

        // Type 'pools' to show SectionQuickJumpPanel and accept with Tab.
        await tester.enterText(
          find.byKey(const ValueKey('search_bar_input')),
          'pools',
        );
        await tester.pumpAndSettle();
        expect(find.byType(SectionQuickJumpPanel), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        // Tab jumped directly into PoolsScreen!
        expect(find.text('Pools'), findsWidgets);
      },
    );
  });

  group('2D column-aware Post Grid cursor, multi-select & Esc unwinding', () {
    testWidgets(
      'Arrows move 2D focus cursor with 3dp primary ring, Enter opens PostViewer & syncs index back, Space/Shift+Arrows/Ctrl+A multi-select, Esc unwinds layers',
      (tester) async {
        tester.view.physicalSize = const Size(900, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final deps = await _buildTestDeps(
          postCountPerPage: 6,
          postsPerPage: 20,
          gridColumns: 2,
          squareGridTiles: true,
        );
        await tester.pumpWidget(
          _wrapApp(
            SearchScreen(
              accountRepository: deps.accountRepo,
              settingsRepository: deps.settingsRepo,
              apiClient: deps.api,
              autocompleteDebounce: Duration.zero,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Initially no focus ring is shown.
        expect(find.byKey(const ValueKey('grid_focus_ring_1001')), findsNothing);

        // ArrowRight activates focus cursor at index 0 (post 1001).
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        final ringFinder = find.byKey(const ValueKey('grid_focus_ring_1001'));
        expect(ringFinder, findsOneWidget);
        final ringBox = tester.widget<DecoratedBox>(ringFinder);
        final ringDecoration = ringBox.decoration as BoxDecoration;
        final primaryColor = Theme.of(
          tester.element(ringFinder),
        ).colorScheme.primary;
        expect(ringDecoration.border, Border.all(color: primaryColor, width: 3));

        // ArrowRight -> index 1 (1002); ArrowDown -> index 3 (1004); ArrowLeft -> index 2 (1003).
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('grid_focus_ring_1002')), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('grid_focus_ring_1004')), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('grid_focus_ring_1003')), findsOneWidget);

        // Enter opens PostViewerScreen at post 1003.
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(
          find.byType(PostViewerScreen, skipOffstage: false),
          findsOneWidget,
        );

        // Navigate forward to post 1004 in PostViewerScreen and pop back via Esc.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        expect(find.byType(PostViewerScreen), findsNothing);
        // Focused grid cursor synced back to 1004 without focusing search bar!
        expect(find.byKey(const ValueKey('grid_focus_ring_1004')), findsOneWidget);
        final searchBar = tester.widget<SearchBar>(
          find.byKey(const ValueKey('search_bar_input')),
        );
        expect(searchBar.focusNode!.hasFocus, isFalse);

        // Space toggles selection on focused post 1004 -> opens batch action bar.
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('batch_action_bar')), findsOneWidget);
        expect(find.text('1 selected'), findsOneWidget);

        // Shift+ArrowRight extends range to 1005 (2 selected).
        await _sendShiftKey(tester, LogicalKeyboardKey.arrowRight);
        expect(find.byKey(const ValueKey('grid_focus_ring_1005')), findsOneWidget);
        expect(find.text('2 selected'), findsOneWidget);

        // Ctrl+A selects all 6 visible posts.
        await _sendCtrlKey(tester, LogicalKeyboardKey.keyA);
        expect(find.text('6 selected'), findsOneWidget);

        // Esc unwinding: 1st Esc exits multi-select, keeps grid cursor on 1005.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('batch_action_bar')), findsNothing);
        expect(find.byKey(const ValueKey('grid_focus_ring_1005')), findsOneWidget);

        // 2nd Esc clears the grid focus cursor.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('grid_focus_ring_1005')), findsNothing);
      },
    );

    testWidgets(
      'Esc priority unwinds drawer -> autocomplete -> search focus in strict order',
      (tester) async {
        // Use a narrow (< 840dp) viewport to exercise modal NavigationDrawer Esc unwinding.
        tester.view.physicalSize = const Size(800, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final deps = await _buildTestDeps();
        await tester.pumpWidget(
          _wrapApp(
            SearchScreen(
              accountRepository: deps.accountRepo,
              settingsRepository: deps.settingsRepo,
              apiClient: deps.api,
              autocompleteDebounce: Duration.zero,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Layer 1: Open drawer via Ctrl+B, then Esc closes drawer.
        await _sendCtrlKey(tester, LogicalKeyboardKey.keyB);
        expect(find.byType(NavigationDrawer), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(NavigationDrawer), findsNothing);

        // Layer 2 -> Layer 3: Focus search bar with autocomplete open.
        await tester.tap(find.byKey(const ValueKey('search_bar_input')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('search_bar_input')),
          'fox',
        );
        await tester.pumpAndSettle();
        expect(find.byType(TagSuggestionsPanel), findsOneWidget);

        final searchBar = tester.widget<SearchBar>(
          find.byKey(const ValueKey('search_bar_input')),
        );
        expect(searchBar.focusNode!.hasFocus, isTrue);

        // 1st Esc dismisses autocomplete overlay, keeping search bar focused.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(TagSuggestionsPanel), findsNothing);
        expect(searchBar.focusNode!.hasFocus, isTrue);

        // 2nd Esc unfocuses the search bar.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(searchBar.focusNode!.hasFocus, isFalse);
      },
    );
  });

  group('Global shell, action shortcuts & drawer-hosted inheritance', () {
    testWidgets(
      'Ctrl+K, Ctrl+B, Ctrl+1..9, Ctrl+,, F1/?, Ctrl+F, Ctrl+G, Ctrl+R/F5, Ctrl+Shift+M/B, PageDown/Alt+Arrows all work',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final deps = await _buildTestDeps();
        await tester.pumpWidget(
          _wrapApp(
            SearchScreen(
              accountRepository: deps.accountRepo,
              settingsRepository: deps.settingsRepo,
              apiClient: deps.api,
              blacklistRepository: deps.blacklistRepo,
              autocompleteDebounce: Duration.zero,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Ctrl+K opens Command Palette; Esc closes it.
        await _sendCtrlKey(tester, LogicalKeyboardKey.keyK);
        expect(
          find.byKey(const ValueKey('command_palette_sheet')),
          findsOneWidget,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('command_palette_sheet')),
          findsNothing,
        );

        // Ctrl+F opens Filters sheet; Esc closes it.
        await _sendCtrlKey(tester, LogicalKeyboardKey.keyF);
        expect(find.text('Filters'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text('Filters'), findsNothing);

        // Ctrl+G opens Jump to Page dialog; Esc closes it.
        await _sendCtrlKey(tester, LogicalKeyboardKey.keyG);
        expect(
          find.byKey(const ValueKey('jump_to_page_input')),
          findsOneWidget,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        // Ctrl+Shift+M toggles semantic search mode and back.
        expect(deps.settingsRepo.settings.searchBarMode, SearchBarMode.tags);
        await _sendCtrlKey(tester, LogicalKeyboardKey.keyM, shift: true);
        expect(
          deps.settingsRepo.settings.searchBarMode,
          SearchBarMode.semantic,
        );
        await _sendCtrlKey(tester, LogicalKeyboardKey.keyM, shift: true);
        expect(deps.settingsRepo.settings.searchBarMode, SearchBarMode.tags);

        // Ctrl+Shift+B opens BlacklistEditorSheet; Esc closes it.
        await _sendCtrlKey(tester, LogicalKeyboardKey.keyB, shift: true);
        expect(find.byType(BlacklistEditorSheet), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        // Ctrl+R and F5 trigger refresh requests.
        final beforeRefreshCount = deps.adapter.requestedPaths
            .where((p) => p.endsWith('/posts.json'))
            .length;
        await _sendCtrlKey(tester, LogicalKeyboardKey.keyR);
        await tester.sendKeyEvent(LogicalKeyboardKey.f5);
        await tester.pumpAndSettle();
        final afterRefreshCount = deps.adapter.requestedPaths
            .where((p) => p.endsWith('/posts.json'))
            .length;
        expect(afterRefreshCount, greaterThanOrEqualTo(beforeRefreshCount + 2));

        // PageDown -> page 2; Alt+ArrowLeft -> back to page 1.
        await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
        await tester.pumpAndSettle();
        expect(find.text('Page 2'), findsOneWidget);

        await _sendAltKey(tester, LogicalKeyboardKey.arrowLeft);
        expect(find.text('Page 1'), findsOneWidget);

        // Ctrl+, opens Settings sheet; Esc closes it.
        await _sendCtrlKey(tester, LogicalKeyboardKey.comma);
        expect(find.text('Settings'), findsWidgets);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        // F1 opens Keyboard Shortcuts Guide; Esc closes it.
        await tester.sendKeyEvent(LogicalKeyboardKey.f1);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('keyboard_shortcuts_guide_sheet')),
          findsOneWidget,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('keyboard_shortcuts_guide_sheet')),
          findsNothing,
        );

        // On big screens (>= 840dp), Ctrl+B toggles the permanent collapsible
        // DesktopNavigationRail between collapsed and expanded states.
        expect(deps.settingsRepo.settings.desktopRailExpanded, isFalse);
        await _sendCtrlKey(tester, LogicalKeyboardKey.keyB);
        expect(deps.settingsRepo.settings.desktopRailExpanded, isTrue);
        await _sendCtrlKey(tester, LogicalKeyboardKey.keyB);
        expect(deps.settingsRepo.settings.desktopRailExpanded, isFalse);

        // Ctrl+1 returns to Search.
        await _sendCtrlKey(tester, LogicalKeyboardKey.digit1);

        // Ctrl+S invokes Save Search (anonymous prompt).
        await _sendCtrlKey(tester, LogicalKeyboardKey.keyS);
        expect(
          find.text('Sign in to save searches to your account.'),
          findsOneWidget,
        );

        // Unmodified `?` opens Keyboard Shortcuts Guide outside text inputs.
        await _sendShiftKey(tester, LogicalKeyboardKey.slash);
        expect(
          find.byKey(const ValueKey('keyboard_shortcuts_guide_sheet')),
          findsOneWidget,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('keyboard_shortcuts_guide_sheet')),
          findsNothing,
        );

        // While search bar is focused (via Ctrl+L), `?` does NOT open the guide,
        // but Ctrl+/ does.
        await _sendCtrlKey(tester, LogicalKeyboardKey.keyL);
        await _sendShiftKey(tester, LogicalKeyboardKey.slash);
        expect(
          find.byKey(const ValueKey('keyboard_shortcuts_guide_sheet')),
          findsNothing,
        );
        await _sendCtrlKey(tester, LogicalKeyboardKey.slash);
        expect(
          find.byKey(const ValueKey('keyboard_shortcuts_guide_sheet')),
          findsOneWidget,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        // Ctrl+7 jumps directly to Pools (drawer-hosted standalone route).
        await _sendCtrlKey(tester, LogicalKeyboardKey.digit7);
        expect(find.text('Pools'), findsWidgets);

        // Inside drawer-hosted PoolsScreen, Ctrl+K opens exactly ONE Command Palette!
        await _sendCtrlKey(tester, LogicalKeyboardKey.keyK);
        expect(
          find.byKey(const ValueKey('command_palette_sheet')),
          findsOneWidget,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        // Inside drawer-hosted PoolsScreen, Ctrl+1 returns directly to SearchScreen!
        await _sendCtrlKey(tester, LogicalKeyboardKey.digit1);
        expect(
          find.byKey(const ValueKey('search_bar_input')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'desktop tooltips include shortcut hints while mobile tooltips stay clean',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final deps = await _buildTestDeps();
        await tester.pumpWidget(
          _wrapApp(
            SearchScreen(
              accountRepository: deps.accountRepo,
              settingsRepository: deps.settingsRepo,
              apiClient: deps.api,
              autocompleteDebounce: Duration.zero,
            ),
            platform: TargetPlatform.linux,
          ),
        );
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<IconButton>(find.byKey(const ValueKey('filters_button')))
              .tooltip,
          'Filters (Ctrl+F)',
        );
        expect(
          tester
              .widget<IconButton>(
                find.byKey(const ValueKey('save_search_button')),
              )
              .tooltip,
          'Save this search (Ctrl+S)',
        );
        expect(
          tester
              .widget<IconButton>(
                find.byKey(const ValueKey('refresh_posts_button')),
              )
              .tooltip,
          'Refresh posts (Ctrl+R)',
        );
        expect(
          tester
              .widget<IconButton>(
                find.byKey(const ValueKey('drawer_menu_button')),
              )
              .tooltip,
          'Menu (Ctrl+B)',
        );

        // On macOS, tooltips use Cmd instead of Ctrl.
        await tester.pumpWidget(
          _wrapApp(
            SearchScreen(
              accountRepository: deps.accountRepo,
              settingsRepository: deps.settingsRepo,
              apiClient: deps.api,
              autocompleteDebounce: Duration.zero,
            ),
            platform: TargetPlatform.macOS,
          ),
        );
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<IconButton>(find.byKey(const ValueKey('filters_button')))
              .tooltip,
          'Filters (Cmd+F)',
        );
        expect(
          tester
              .widget<IconButton>(
                find.byKey(const ValueKey('refresh_posts_button')),
              )
              .tooltip,
          'Refresh posts (Cmd+R)',
        );

        // On mobile (Android), tooltips have no shortcut suffix.
        await tester.pumpWidget(
          _wrapApp(
            SearchScreen(
              accountRepository: deps.accountRepo,
              settingsRepository: deps.settingsRepo,
              apiClient: deps.api,
              autocompleteDebounce: Duration.zero,
            ),
            platform: TargetPlatform.android,
          ),
        );
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<IconButton>(find.byKey(const ValueKey('filters_button')))
              .tooltip,
          'Filters',
        );
        expect(
          tester
              .widget<IconButton>(
                find.byKey(const ValueKey('refresh_posts_button')),
              )
              .tooltip,
          'Refresh posts',
        );
      },
    );
  });

  group('Smart 1-time Keyboard Shortcuts Guide gating (desktop vs mobile)', () {
    testWidgets(
      'desktop first launch auto-shows KeyboardShortcutsGuideSheet once (skipping GesturesGuideSheet) and persists seen flag',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final deps = await _buildTestDeps();
        expect(
          deps.settingsRepo.settings.hasSeenKeyboardShortcutsGuide,
          isFalse,
        );

        await tester.pumpWidget(
          _wrapApp(
            SearchScreen(
              accountRepository: deps.accountRepo,
              settingsRepository: deps.settingsRepo,
              apiClient: deps.api,
              enableOnboardingGuides: true,
              autocompleteDebounce: Duration.zero,
            ),
            platform: TargetPlatform.linux,
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('keyboard_shortcuts_guide_sheet')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('keyboard_shortcuts_external_banner')),
          findsNothing,
        );
        expect(find.text('Hidden Gestures'), findsNothing);

        // Dismiss via "Got it" button.
        await tester.tap(
          find.byKey(const ValueKey('keyboard_shortcuts_guide_done_button')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('keyboard_shortcuts_guide_sheet')),
          findsNothing,
        );
        expect(
          deps.settingsRepo.settings.hasSeenKeyboardShortcutsGuide,
          isTrue,
        );
      },
    );

    testWidgets(
      'mobile ignores volume/back buttons and auto-shows KeyboardShortcutsGuideSheet ONCE with external banner when physical key is pressed',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final deps = await _buildTestDeps();
        await deps.settingsRepo.setHasSeenGesturesGuide(true);
        expect(
          deps.settingsRepo.settings.hasSeenKeyboardShortcutsGuide,
          isFalse,
        );

        await tester.pumpWidget(
          _wrapApp(
            SearchScreen(
              accountRepository: deps.accountRepo,
              settingsRepository: deps.settingsRepo,
              apiClient: deps.api,
              enableOnboardingGuides: true,
              autocompleteDebounce: Duration.zero,
            ),
            platform: TargetPlatform.android,
          ),
        );
        await tester.pumpAndSettle();

        // Must NOT auto-show on mobile launch.
        expect(
          find.byKey(const ValueKey('keyboard_shortcuts_guide_sheet')),
          findsNothing,
        );

        // Hardware volume & back buttons must NOT trigger the guide.
        await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp);
        HardwareKeyboard.instance.handleKeyEvent(
          const KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.browserBack,
            logicalKey: LogicalKeyboardKey.goBack,
            timeStamp: Duration.zero,
          ),
        );
        HardwareKeyboard.instance.handleKeyEvent(
          const KeyUpEvent(
            physicalKey: PhysicalKeyboardKey.browserBack,
            logicalKey: LogicalKeyboardKey.goBack,
            timeStamp: Duration(milliseconds: 10),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('keyboard_shortcuts_guide_sheet')),
          findsNothing,
        );
        expect(
          deps.settingsRepo.settings.hasSeenKeyboardShortcutsGuide,
          isFalse,
        );

        // Genuine physical keyboard event triggers the guide ONCE with external banner.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('keyboard_shortcuts_guide_sheet')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('keyboard_shortcuts_external_banner')),
          findsOneWidget,
        );
        expect(
          deps.settingsRepo.settings.hasSeenKeyboardShortcutsGuide,
          isTrue,
        );

        // Dismiss the guide; subsequent hardware keys must NEVER re-open it.
        await tester.tap(
          find.byKey(const ValueKey('keyboard_shortcuts_guide_done_button')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('keyboard_shortcuts_guide_sheet')),
          findsNothing,
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('keyboard_shortcuts_guide_sheet')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'Ctrl+Right/Left switches pages in paged modes and Ctrl+Down/Up steps between menus',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final deps = await _buildTestDeps();
        await deps.settingsRepo.setPostGridViewMode(
          PostGridViewMode.justifiedPaged,
        );

        await tester.pumpWidget(
          _wrapApp(
            SearchScreen(
              accountRepository: deps.accountRepo,
              settingsRepository: deps.settingsRepo,
              apiClient: deps.api,
              enableOnboardingGuides: false,
              autocompleteDebounce: Duration.zero,
            ),
            platform: TargetPlatform.linux,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Page 1'), findsOneWidget);

        // Ctrl+Right -> Page 2, Ctrl+Left -> Page 1.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(find.text('Page 2'), findsOneWidget);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(find.text('Page 1'), findsOneWidget);

        // Ctrl+Down steps from Search -> Feed, Ctrl+Up steps back to Search!
        expect(find.text('Search tags'), findsOneWidget);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(find.text('Filter Feed'), findsOneWidget);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(find.text('Search tags'), findsOneWidget);
      },
    );
  });
}
