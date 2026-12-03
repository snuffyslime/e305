import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/navigation/app_sections.dart';
import 'package:e305/data/tags/tag_proposals_models.dart';
import 'package:e305/ui/listings/listing_scaffold_widgets.dart';
import 'package:e305/ui/tags/tag_proposals_screen.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/bottom_chrome.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TagProposalsMockAdapter implements HttpClientAdapter {
  final List<({String method, String path, Object? data})> requests = [];
  bool failAliasWith406 = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add((
      method: options.method,
      path: options.uri.path,
      data: options.data,
    ));

    if (options.method == 'GET' && options.uri.path == '/tag_aliases.json') {
      return _json([
        {
          'id': 11,
          'antecedent_name': 'grey_wolf',
          'consequent_name': 'gray_wolf',
          'status': 'pending',
          'reason': 'Consistent US spelling.',
          'post_count': 42,
        },
      ]);
    }

    if (options.method == 'GET' &&
        options.uri.path == '/tag_implications.json') {
      return _json([
        {
          'id': 22,
          'antecedent_name': 'red_fox',
          'consequent_name': 'fox',
          'status': 'active',
          'reason': 'Red foxes are foxes.',
          'post_count': 1200,
        },
      ]);
    }

    if (options.method == 'GET' &&
        options.uri.path == '/bulk_update_requests.json') {
      return _json([
        {
          'id': 33,
          'title': 'Normalize fox tags',
          'script': 'create alias old_fox -> fox\ncreate implication arctic_fox -> fox',
          'status': 'pending',
          'reason': 'Clean up fox species hierarchy.',
        },
      ]);
    }

    if (options.method == 'POST' &&
        options.uri.path == '/tag_alias_requests.json') {
      if (failAliasWith406) {
        return ResponseBody.fromString('', 406);
      }
      return ResponseBody.fromString(
        '',
        302,
        headers: {
          'location': ['https://e926.net/forum_topics/999'],
        },
      );
    }

    if (options.method == 'POST' &&
        options.uri.path == '/tag_implication_requests.json') {
      return ResponseBody.fromString('', 302);
    }

    if (options.method == 'POST' &&
        options.uri.path == '/bulk_update_requests.json') {
      return _json({
        'id': 44,
        'title': 'Batch cleanup',
        'script': 'create alias a -> b',
        'status': 'pending',
        'reason': 'Cleanup.',
      }, status: 201);
    }

    if (options.method == 'POST' && options.uri.path == '/wiki_pages.json') {
      return _json({'id': 55, 'title': 'fluffy_ears'}, status: 201);
    }

    if (options.method == 'DELETE' &&
        options.uri.path == '/tag_aliases/11.json') {
      return ResponseBody.fromString('', 204);
    }

    return _json(const []);
  }

  ResponseBody _json(Object body, {int status = 200}) {
    return ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('Tag Proposals is optional in drawer and discoverable via quick-jump keywords', () {
    final section = AppSectionRegistry.byId(AppSectionId.tagProposals);
    expect(section.defaultVisibleInDrawer, isFalse);
    expect(section.isImplemented, isTrue);

    expect(
      AppSectionRegistry.matchQuery('alias', canModerateQueue: false).first.id,
      AppSectionId.tagProposals,
    );
    expect(
      AppSectionRegistry.matchQuery(
        'rename tag',
        canModerateQueue: false,
      ).first.id,
      AppSectionId.tagProposals,
    );
    expect(
      AppSectionRegistry.matchQuery('bur', canModerateQueue: false).first.id,
      AppSectionId.tagProposals,
    );
  });

  test('TagProposalsApi handles 302 success and 406 validation error for alias requests', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final accounts = AccountRepository(prefs);
    await accounts.load();
    await accounts.saveAndActivate(
      host: 'https://e926.net',
      username: 'tagger',
      apiKey: 'secret',
    );
    final adapter = _TagProposalsMockAdapter();
    final api = TagProposalsApi(
      E621ApiClient(
        dio: Dio()..httpClientAdapter = adapter,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      ),
    );

    await api.createTagAliasRequest(
      account: accounts.activeAccount!,
      antecedentName: 'Grey Wolf',
      consequentName: 'Gray Wolf',
      reason: 'Standard spelling',
    );
    final sent = adapter.requests.last;
    expect(sent.method, 'POST');
    expect(sent.path, '/tag_alias_requests.json');
    final form = sent.data as Map<String, dynamic>;
    expect(form['tag_alias_request[antecedent_name]'], 'grey_wolf');
    expect(form['tag_alias_request[consequent_name]'], 'gray_wolf');

    adapter.failAliasWith406 = true;
    await expectLater(
      api.createTagAliasRequest(
        account: accounts.activeAccount!,
        antecedentName: 'bad_a',
        consequentName: 'bad_b',
        reason: 'Duplicate test',
      ),
      throwsA(
        isA<ApiException>().having(
          (e) => e.message,
          'message',
          contains('406'),
        ),
      ),
    );
  });

  testWidgets(
    'TagProposalsScreen renders Aliases, Implications, Bulk Updates and submits proposals',
    (tester) async {
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      await accounts.load();
      await accounts.saveAndActivate(
        host: 'https://e926.net',
        username: 'tagger',
        apiKey: 'secret',
      );

      final adapter = _TagProposalsMockAdapter();
      final apiClient = E621ApiClient(
        dio: Dio()..httpClientAdapter = adapter,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: TagProposalsScreen(
            accountRepository: accounts,
            apiClient: apiClient,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Aliases tab shows mocked pending alias and uniform bottom dock.
      expect(find.text('grey_wolf'), findsOneWidget);
      expect(find.text('gray_wolf'), findsOneWidget);
      expect(find.byType(ListingBottomSearchDock), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('tag_proposals_aliases_search')),
          matching: find.byKey(const ValueKey('new_tag_proposal_fab')),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('listing_search_actions_pill')),
          matching: find.byKey(const ValueKey('new_tag_proposal_fab')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('new_tag_proposal_fab')),
          matching: find.byIcon(Icons.control_point_rounded),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('tag_proposals_aliases_search')),
          matching: find.byKey(const ValueKey('tag_proposals_help_button')),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('listing_search_actions_pill')),
          matching: find.byKey(const ValueKey('tag_proposals_help_button')),
        ),
        findsOneWidget,
      );
      expect(
        tester
            .getRect(find.byKey(const ValueKey('listing_search_actions_pill')))
            .bottom,
        lessThanOrEqualTo(
          tester
              .getRect(
                find.byKey(const ValueKey('tag_proposals_aliases_search')),
              )
              .top,
        ),
      );
      expect(
        tester.getRect(find.widgetWithText(ChoiceChip, 'Pending')).bottom,
        lessThanOrEqualTo(
          tester
              .getRect(
                find.byKey(const ValueKey('tag_proposals_aliases_search')),
              )
              .top,
        ),
      );

      // Withdraw pending alias sends DELETE /tag_aliases/11.json.
      await tester.tap(find.text('Withdraw'));
      await tester.pumpAndSettle();
      expect(
        adapter.requests.any(
          (r) => r.method == 'DELETE' && r.path == '/tag_aliases/11.json',
        ),
        isTrue,
      );

      // Switch to Implications tab.
      await tester.tap(find.text('Implications'));
      await tester.pumpAndSettle();
      expect(find.text('red_fox'), findsOneWidget);
      expect(find.text('fox'), findsOneWidget);

      // Switch to Bulk Updates tab.
      await tester.tap(find.text('Bulk Updates'));
      await tester.pumpAndSettle();
      expect(find.text('Normalize fox tags'), findsOneWidget);

      // Dismiss any active SnackBar from the previous withdrawal before tapping
      // the bottom search bar's circular + button.
      ScaffoldMessenger.of(tester.element(find.byType(Scaffold)))
          .clearSnackBars();
      await tester.pumpAndSettle();

      // Open composer and submit a Bulk Update Request.
      await tester.tap(find.byKey(const ValueKey('new_tag_proposal_fab')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('proposal_title_field')),
        'Batch cleanup',
      );
      await tester.tap(find.text('+ alias'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('proposal_reason_field')),
        'Cleanup.',
      );
      await tester.tap(find.byKey(const ValueKey('proposal_submit_button')));
      await tester.pumpAndSettle();

      expect(
        adapter.requests.any(
          (r) => r.method == 'POST' && r.path == '/bulk_update_requests.json',
        ),
        isTrue,
      );
      expect(find.text('Bulk update request submitted!'), findsOneWidget);
      ScaffoldMessenger.of(tester.element(find.byType(Scaffold)))
          .clearSnackBars();
      await tester.pumpAndSettle();

      // Open composer and create a New Tag Wiki page.
      await tester.tap(find.byKey(const ValueKey('new_tag_proposal_fab')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('proposal_kind_wiki')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('proposal_antecedent_field')),
        'Fluffy Ears',
      );
      await tester.enterText(
        find.byKey(const ValueKey('proposal_reason_field')),
        'Tag for characters with notably fluffy ears.',
      );
      await tester.tap(find.byKey(const ValueKey('proposal_submit_button')));
      await tester.pumpAndSettle();

      expect(
        adapter.requests.any(
          (r) => r.method == 'POST' && r.path == '/wiki_pages.json',
        ),
        isTrue,
      );
    },
  );

  testWidgets(
    'TagProposalsScreen uses centered AppSegmentedPillBar and disables horizontal swipe tab-switching',
    (tester) async {
      tester.view.physicalSize = const Size(800, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      await accounts.load();
      await accounts.saveAndActivate(
        host: 'https://e926.net',
        username: 'tagger',
        apiKey: 'secret',
      );
      final apiClient = E621ApiClient(
        dio: Dio()..httpClientAdapter = _TagProposalsMockAdapter(),
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: TagProposalsScreen(
            accountRepository: accounts,
            apiClient: apiClient,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Uses centered AppSegmentedPillBar instead of TabBar.
      expect(find.byType(TabBar), findsNothing);
      final pillBar = find.byKey(const ValueKey('tag_proposals_mode_selector'));
      expect(pillBar, findsOneWidget);
      expect(tester.widget(pillBar), isA<AppSegmentedPillBar<int>>());
      final trackRect = tester.getRect(
        find.descendant(of: pillBar, matching: find.byType(Material)).first,
      );
      expect(trackRect.center.dx, closeTo(400.0, 4.0));

      // Starts on Aliases tab.
      expect(find.text('grey_wolf'), findsOneWidget);
      expect(find.text('red_fox'), findsNothing);

      // Horizontal drag on the body must NOT switch tabs.
      await tester.drag(find.byType(TabBarView), const Offset(-260, 0));
      await tester.pumpAndSettle();
      expect(find.text('grey_wolf'), findsOneWidget);
      expect(find.text('red_fox'), findsNothing);

      // Tapping the Implications pill switches tabs.
      await tester.tap(
        find.byKey(const ValueKey('tag_proposals_tab_implications')),
      );
      await tester.pumpAndSettle();
      expect(find.text('red_fox'), findsOneWidget);

      // Horizontal drag on Implications must NOT switch tabs either way.
      await tester.drag(find.byType(TabBarView), const Offset(-260, 0));
      await tester.pumpAndSettle();
      expect(find.text('red_fox'), findsOneWidget);
      expect(find.text('Normalize fox tags'), findsNothing);

      await tester.drag(find.byType(TabBarView), const Offset(260, 0));
      await tester.pumpAndSettle();
      expect(find.text('red_fox'), findsOneWidget);

      // Tapping Bulk Updates pill switches tabs.
      await tester.tap(find.byKey(const ValueKey('tag_proposals_tab_burs')));
      await tester.pumpAndSettle();
      expect(find.text('Normalize fox tags'), findsOneWidget);

      // Horizontal drag on Bulk Updates must NOT switch back.
      await tester.drag(find.byType(TabBarView), const Offset(260, 0));
      await tester.pumpAndSettle();
      expect(find.text('Normalize fox tags'), findsOneWidget);

      // Tapping Aliases pill switches back.
      await tester.tap(find.byKey(const ValueKey('tag_proposals_tab_aliases')));
      await tester.pumpAndSettle();
      expect(find.text('grey_wolf'), findsOneWidget);
    },
  );

  testWidgets(
    'TagProposalsScreen enforces 44x44 AppActionPill, SearchBar allowlist & zero overflow across Light/Dark/AMOLED x 320x568 x {1.0x, 2.0x}',
    (tester) async {
      addTearDown(tester.view.reset);

      void expectActionPillAndSearchBar(WidgetTester tester, String label) {
        final pills = find.byType(AppActionPill);
        expect(pills, findsWidgets, reason: '$label: expected AppActionPill');
        final activePill = pills.last;
        expect(tester.getSize(activePill).height, greaterThanOrEqualTo(48.0));
        for (final element
            in find
                .descendant(of: activePill, matching: find.byType(IconButton))
                .evaluate()) {
          final btn = element.widget as IconButton;
          final box = element.renderObject! as RenderBox;
          expect(btn.visualDensity, isNot(VisualDensity.compact));
          expect(box.size.width, greaterThanOrEqualTo(44.0));
          expect(box.size.height, greaterThanOrEqualTo(44.0));
        }
        final bars = find.byType(SearchBar);
        expect(bars, findsWidgets, reason: '$label: expected SearchBar');
        final activeBar = bars.last;
        for (final element
            in find
                .descendant(of: activeBar, matching: find.byType(IconButton))
                .evaluate()) {
          final btn = element.widget as IconButton;
          expect(btn.visualDensity, isNot(VisualDensity.compact));
          final icon = btn.icon;
          final isMenu =
              btn.key == const ValueKey('listing_search_menu_button') ||
              btn.tooltip == 'Open navigation menu';
          final isRefresh = icon is Icon && icon.icon == Icons.refresh_rounded;
          final isSend = icon is Icon && icon.icon == Icons.send_rounded;
          final isClear = btn.tooltip == 'Clear search';
          expect(
            isMenu || isRefresh || isSend || isClear,
            isTrue,
            reason: '$label: disallowed SearchBar btn',
          );
        }
      }

      final themes = [
        ('Light', buildAppTheme(brightness: Brightness.light)),
        ('Dark', buildAppTheme(brightness: Brightness.dark)),
        (
          'AMOLED',
          buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
        ),
      ];

      for (final (themeName, theme) in themes) {
        for (final scale in [1.0, 2.0]) {
          tester.view.physicalSize = const Size(320, 568);
          tester.view.devicePixelRatio = 1.0;
          final label = '$themeName 320x568 ${scale}x';

          SharedPreferences.setMockInitialValues({});
          final prefs = await SharedPreferences.getInstance();
          final accounts = AccountRepository(prefs);
          await accounts.load();
          await accounts.saveAndActivate(
            host: 'https://e926.net',
            username: 'tagger',
            apiKey: 'secret',
          );
          final adapter = _TagProposalsMockAdapter();
          final apiClient = E621ApiClient(
            dio: Dio()..httpClientAdapter = adapter,
            rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
          );

          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              builder: (ctx, child) => MediaQuery(
                data: MediaQuery.of(ctx)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: TagProposalsScreen(
                accountRepository: accounts,
                apiClient: apiClient,
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'Aliases $label');
          expectActionPillAndSearchBar(tester, 'Aliases $label');
          expect(find.byType(ElevatedButton), findsNothing);

          // Switch to Implications
          await tester.ensureVisible(find.text('Implications'));
          await tester.tap(find.text('Implications'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'Implications $label');
          expectActionPillAndSearchBar(tester, 'Implications $label');

          // Switch to Bulk Updates
          await tester.ensureVisible(find.text('Bulk Updates'));
          await tester.tap(find.text('Bulk Updates'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'BulkUpdates $label');
          expectActionPillAndSearchBar(tester, 'BulkUpdates $label');

          // Open help ExpressiveDialog
          await tester.tap(
            find.byKey(const ValueKey('tag_proposals_help_button')),
          );
          await tester.pumpAndSettle();
          expect(find.text('How tag proposals work'), findsOneWidget);
          expect(tester.takeException(), isNull, reason: 'HelpDialog $label');
          await tester.tap(find.text('Got it'));
          await tester.pumpAndSettle();

          // Open composer adaptive sheet
          await tester.tap(find.byKey(const ValueKey('new_tag_proposal_fab')));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'Composer $label');
          await tester.tap(find.byTooltip('Close'));
          await tester.pumpAndSettle();
        }
      }

      // Wide 852x883 adaptive dialog check for composer
      tester.view.physicalSize = const Size(852, 883);
      tester.view.devicePixelRatio = 1.0;
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      await accounts.load();
      await accounts.saveAndActivate(
        host: 'https://e926.net',
        username: 'tagger',
        apiKey: 'secret',
      );
      final apiClient = E621ApiClient(
        dio: Dio()..httpClientAdapter = _TagProposalsMockAdapter(),
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(
            brightness: Brightness.dark,
            useAmoledDark: true,
          ),
          home: TagProposalsScreen(
            accountRepository: accounts,
            apiClient: apiClient,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('new_tag_proposal_fab')));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
