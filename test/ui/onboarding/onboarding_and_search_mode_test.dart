import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/data/tags/semantic_tag_search.dart';
import 'package:e305/ui/onboarding/gestures_guide_sheet.dart';
import 'package:e305/ui/search/search_screen.dart';
import 'package:e305/ui/settings/settings_sheet.dart';
import 'package:e305/ui/onboarding/search_cheatsheet_guide_sheet.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/expressive_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingPostsAdapter implements HttpClientAdapter {
  final List<String> requestedTagQueries = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    if (path.endsWith('/posts.json')) {
      final tags = options.queryParameters['tags']?.toString() ?? '';
      requestedTagQueries.add(tags);
      return ResponseBody.fromString(
        jsonEncode({'posts': const []}),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json; charset=utf-8'],
        },
      );
    }
    return ResponseBody.fromString(
      '[]',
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
    E621ApiClient api,
    _RecordingPostsAdapter adapter,
  })
>
_buildDeps({Map<String, Object> initialPrefs = const {}}) async {
  SharedPreferences.setMockInitialValues(initialPrefs);
  final prefs = await SharedPreferences.getInstance();
  final accountRepo = AccountRepository(prefs);
  await accountRepo.load();
  await accountRepo.saveAndActivate(host: 'https://e926.net');
  final settingsRepo = SettingsRepository(prefs);
  await settingsRepo.load();
  final adapter = _RecordingPostsAdapter();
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

void main() {
  test('SettingsRepository persists & backs up searchBarMode and onboarding guide flags', () async {
    final deps = await _buildDeps();
    expect(deps.settingsRepo.settings.searchBarMode, SearchBarMode.tags);
    expect(deps.settingsRepo.settings.hasSeenGesturesGuide, isFalse);
    expect(deps.settingsRepo.settings.hasSeenSearchCheatsheetGuide, isFalse);

    await deps.settingsRepo.setSearchBarMode(SearchBarMode.semantic);
    await deps.settingsRepo.setHasSeenGesturesGuide(true);
    await deps.settingsRepo.setHasSeenSearchCheatsheetGuide(true);

    final reloaded = SettingsRepository(deps.prefs);
    await reloaded.load();
    expect(reloaded.settings.searchBarMode, SearchBarMode.semantic);
    expect(reloaded.settings.hasSeenGesturesGuide, isTrue);
    expect(reloaded.settings.hasSeenSearchCheatsheetGuide, isTrue);

    final backupJson = reloaded.settings.toJson();
    await reloaded.setSearchBarMode(SearchBarMode.tags);
    await reloaded.setHasSeenGesturesGuide(false);
    await reloaded.setHasSeenSearchCheatsheetGuide(false);

    await reloaded.restoreFromJson(backupJson);
    expect(reloaded.settings.searchBarMode, SearchBarMode.semantic);
    expect(reloaded.settings.hasSeenGesturesGuide, isTrue);
    expect(reloaded.settings.hasSeenSearchCheatsheetGuide, isTrue);
  });

  test('SemanticTagSearchService.translatePhraseToQuery converts plain English and preserves metatags', () async {
    final deps = await _buildDeps();
    final service = SemanticTagSearchService(apiClient: deps.api);

    final t1 = service.translatePhraseToQuery('fluffy fox in woods');
    expect(t1.tags, unorderedEquals(['fluffy', 'fox', 'forest']));
    expect(t1.tags, isNot(contains('in')));

    final t2 = service.translatePhraseToQuery(
      'red panda looking at camera -animated rating:s',
    );
    expect(
      t2.tags,
      unorderedEquals([
        'red_panda',
        'looking_at_viewer',
        '-animated',
        'rating:s',
      ]),
    );

    final t3 = service.translatePhraseToQuery('blue eyes wolf');
    expect(t3.tags, containsAllInOrder(['blue_eyes', 'wolf']));
  });

  testWidgets(
    'First-run Hidden Gestures guide shows once, adapts to left-handed mode, and never repeats after dismissal',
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
            enableOnboardingGuides: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Auto-shown on first startup.
      expect(
        find.byKey(const ValueKey('gestures_guide_sheet')),
        findsOneWidget,
      );
      expect(
        find.textContaining('Swipe across screens to switch pages or tabs'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Swipe near the left hamburger menu side'),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey('gestures_guide_done_button')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('gestures_guide_sheet')), findsNothing);
      expect(deps.settingsRepo.settings.hasSeenGesturesGuide, isTrue);

      // Re-mounting does NOT auto-show the guide again.
      await tester.pumpWidget(
        MaterialApp(
          home: SearchScreen(
            key: const ValueKey('second_mount'),
            accountRepository: deps.accountRepo,
            settingsRepository: deps.settingsRepo,
            apiClient: deps.api,
            enableOnboardingGuides: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('gestures_guide_sheet')), findsNothing);

      // Left-handed mode adapts the drawer swipe copy cleanly.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GesturesGuideContent(leftHandedMode: true, onDismiss: () {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Swipe near the right hamburger menu side'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'One-time optional Search Cheatsheet prompt opens guide, inserts example, and marks itself seen',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      await deps.settingsRepo.setHasSeenGesturesGuide(true);

      await tester.pumpWidget(
        MaterialApp(
          home: SearchScreen(
            accountRepository: deps.accountRepo,
            settingsRepository: deps.settingsRepo,
            apiClient: deps.api,
            enableOnboardingGuides: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Focusing the search bar in Tag mode shows the optional one-time prompt.
      await tester.tap(find.byKey(const ValueKey('search_bar_input')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('search_cheatsheet_prompt_card')),
        findsOneWidget,
      );

      // Opening the guide marks it seen and lets users tap an example to search.
      await tester.tap(
        find.byKey(const ValueKey('search_cheatsheet_open_button')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('search_cheatsheet_guide_sheet')),
        findsOneWidget,
      );
      expect(deps.settingsRepo.settings.hasSeenSearchCheatsheetGuide, isTrue);

      await tester.tap(find.text('fox -animated'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('search_cheatsheet_guide_sheet')),
        findsNothing,
      );
      expect(deps.adapter.requestedTagQueries.last, contains('fox -animated'));
    },
  );

  testWidgets(
    'Search bar mode switch toggles to Semantic Search, previews tags, and submits translated query',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      await deps.settingsRepo.setHasSeenGesturesGuide(true);
      await deps.settingsRepo.setHasSeenSearchCheatsheetGuide(true);
      await deps.settingsRepo.setSearchBarButtonVisible(
        SearchBarButton.searchMode,
        true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: SearchScreen(
            accountRepository: deps.accountRepo,
            settingsRepository: deps.settingsRepo,
            apiClient: deps.api,
            enableOnboardingGuides: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Toggle search bar to Semantic Search mode.
      await tester.tap(find.byKey(const ValueKey('search_mode_toggle_button')));
      await tester.pumpAndSettle();
      expect(deps.settingsRepo.settings.searchBarMode, SearchBarMode.semantic);

      // Type plain English and check debounced live translation preview.
      await tester.tap(find.byKey(const ValueKey('search_bar_input')));
      await tester.enterText(
        find.byKey(const ValueKey('search_bar_input')),
        'fluffy fox in woods',
      );
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('semantic_translation_panel')),
        findsOneWidget,
      );
      expect(find.text('forest'), findsOneWidget);

      // Submit via the Search button and verify translated e621 query was sent.
      await tester.tap(
        find.byKey(const ValueKey('semantic_search_submit_button')),
      );
      await tester.pumpAndSettle();
      expect(
        deps.adapter.requestedTagQueries.last.split(' '),
        unorderedEquals(['fluffy', 'fox', 'forest', 'status:active']),
      );
    },
  );

  testWidgets(
    'Settings shows Search bar mode chips only when the search bar mode button is hidden, plus replayable guides',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => showSettingsSheet(
                    context: context,
                    settingsRepository: deps.settingsRepo,
                  ),
                  child: const Text('Open settings'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open settings'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('settings_category_browsing')),
      );
      await tester.pumpAndSettle();

      // By default, the search bar mode button is hidden, so Settings exposes
      // the Search bar mode chips; once enabled on the search bar, the
      // duplicate Settings chips hide.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('search_mode_semantic_chip')),
        250,
        scrollable: find.byType(Scrollable).last,
      );
      expect(
        find.byKey(const ValueKey('search_mode_semantic_chip')),
        findsOneWidget,
      );

      await deps.settingsRepo.setSearchBarButtonVisible(
        SearchBarButton.searchMode,
        true,
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('search_mode_semantic_chip')),
        findsNothing,
      );

      // Hide the search bar mode button again -> chips return so user can switch modes.
      await deps.settingsRepo.setSearchBarButtonVisible(
        SearchBarButton.searchMode,
        false,
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('search_mode_semantic_chip')),
        250,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.byKey(const ValueKey('search_mode_semantic_chip')));
      await tester.pumpAndSettle();
      expect(deps.settingsRepo.settings.searchBarMode, SearchBarMode.semantic);

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('settings_gestures_guide_tile')),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(
        find.byKey(const ValueKey('settings_gestures_guide_tile')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('gestures_guide_sheet')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('gestures_guide_done_button')),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('settings_search_cheatsheet_tile')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('search_cheatsheet_guide_sheet')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'GesturesGuideSheet and SearchCheatsheetGuideSheet render across Light, Dark, and AMOLED at 320x568 @ 2.0x with >=44dp targets and zero overflow',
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
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('guides_${entry.$1}'),
            theme: entry.$2,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                padding: EdgeInsets.fromLTRB(20, 48, 20, 34),
                textScaler: TextScaler.linear(2.0),
              ),
              child: Scaffold(
                body: Builder(
                  builder: (context) => Column(
                    children: [
                      FilledButton(
                        onPressed: () => showGesturesGuideSheet(
                          context: context,
                          leftHandedMode: false,
                        ),
                        child: const Text('Gestures'),
                      ),
                      FilledButton(
                        onPressed: () => showSearchCheatsheetGuideSheet(
                          context: context,
                          onInsertExample: (_) {},
                        ),
                        child: const Text('Cheatsheet'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Gestures'));
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'GesturesGuideSheet ${entry.$1} overflow at 320x568 @ 2.0x',
        );
        expect(find.byType(ExpressiveHeaderBar), findsOneWidget);
        expect(find.byType(ElevatedButton), findsNothing);
        final doneGestures = find.byKey(
          const ValueKey('gestures_guide_done_button'),
        );
        await tester.ensureVisible(doneGestures);
        await tester.pumpAndSettle();
        await tester.tap(doneGestures);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Cheatsheet'));
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'SearchCheatsheetGuideSheet ${entry.$1} overflow @ 2.0x',
        );
        expect(find.byType(ExpressiveHeaderBar), findsOneWidget);
        expect(find.byType(ElevatedButton), findsNothing);
        final firstExample = find.text('score:>=100');
        await tester.scrollUntilVisible(
          firstExample,
          150,
          scrollable: find.descendant(
            of: find.byKey(const ValueKey('search_cheatsheet_guide_sheet')),
            matching: find.byType(Scrollable),
          ),
        );
        await tester.pumpAndSettle();
        final inkWellFinder = find.ancestor(
          of: firstExample,
          matching: find.byType(InkWell),
        );
        expect(
          tester.getSize(inkWellFinder.first).height,
          greaterThanOrEqualTo(44.0),
        );
        final bannerFinder = find.byType(ExpressiveBannerCard);
        await tester.scrollUntilVisible(
          bannerFinder,
          150,
          scrollable: find.descendant(
            of: find.byKey(const ValueKey('search_cheatsheet_guide_sheet')),
            matching: find.byType(Scrollable),
          ),
        );
        await tester.pumpAndSettle();
        expect(bannerFinder, findsOneWidget);
        expect(
          tester.takeException(),
          isNull,
          reason: 'SearchCheatsheetGuideSheet ${entry.$1} scrolled overflow',
        );
        await tester.tap(
          find.byKey(const ValueKey('search_cheatsheet_done_button')),
        );
        await tester.pumpAndSettle();
      }
    },
  );
}
