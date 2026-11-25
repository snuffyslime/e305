import 'dart:collection';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/ui/accounts/account_setup_screen.dart';
import 'package:e305/ui/accounts/account_switcher_sheet.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/expressive_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter([List<(int, String)>? responses])
    : _responses = Queue.of(responses ?? const []);

  final Queue<(int, String)> _responses;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final next = _responses.isEmpty ? (200, '{}') : _responses.removeFirst();
    return ResponseBody.fromString(
      next.$2,
      next.$1,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  Future<(AccountRepository, E621ApiClient, _StubAdapter)> createDeps([
    List<(int, String)>? responses,
  ]) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final repo = AccountRepository(prefs);
    await repo.load();
    final adapter = _StubAdapter(responses);
    final dio = Dio()..httpClientAdapter = adapter;
    final api = E621ApiClient(
      dio: dio,
      rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      retryDelay: Duration.zero,
    );
    return (repo, api, adapter);
  }

  testWidgets('AccountSetupScreen defaults to e926.net with no redundant site chips and hides e621.net', (
    tester,
  ) async {
    final (repo, api, _) = await createDeps();

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(brightness: Brightness.light),
        home: AccountSetupScreen(accountRepository: repo, apiClient: api),
      ),
    );

    final siteField = tester.widget<TextField>(
      find.byKey(const ValueKey('site_url_field')),
    );
    expect(siteField.controller?.text, 'e926.net');
    expect(find.byKey(const ValueKey('username_field')), findsOneWidget);
    expect(find.byKey(const ValueKey('api_key_field')), findsOneWidget);

    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.text('e621.net'), findsNothing);
    expect(find.textContaining('e621.net'), findsNothing);
  });

  testWidgets('AccountSetupScreen validates half-filled credentials without API call', (
    tester,
  ) async {
    final (repo, api, adapter) = await createDeps();

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(brightness: Brightness.light),
        home: AccountSetupScreen(accountRepository: repo, apiClient: api),
      ),
    );

    await tester.enterText(
      find.byKey(const ValueKey('username_field')),
      'alice',
    );
    await tester.tap(find.byKey(const ValueKey('sign_in_button')));
    await tester.pump();

    expect(adapter.requests, isEmpty);
    expect(
      find.text('Enter both username and API key, or browse anonymously.'),
      findsOneWidget,
    );
  });

  testWidgets('Browse anonymously verifies e926.net and saves anonymous account', (
    tester,
  ) async {
    final (repo, api, adapter) = await createDeps([(200, '[]')]);
    var completed = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(brightness: Brightness.light),
        home: AccountSetupScreen(
          accountRepository: repo,
          apiClient: api,
          onCompleted: () => completed = true,
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('browse_anonymous_button')));
    await tester.pumpAndSettle();

    expect(adapter.requests.single.uri.toString(), 'https://e926.net/posts.json?limit=1');
    expect(repo.activeAccount?.isAnonymous, isTrue);
    expect(repo.activeAccount?.host, 'https://e926.net');
    expect(completed, isTrue);
  });

  testWidgets('Sign in verifies user credentials and invokes onCompleted', (
    tester,
  ) async {
    final (repo, api, adapter) = await createDeps([(200, '{"id":1}')]);
    var completed = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(brightness: Brightness.light),
        home: AccountSetupScreen(
          accountRepository: repo,
          apiClient: api,
          onCompleted: () => completed = true,
        ),
      ),
    );

    await tester.enterText(
      find.byKey(const ValueKey('username_field')),
      'snuffyslime',
    );
    await tester.enterText(
      find.byKey(const ValueKey('api_key_field')),
      'secret_api_key',
    );
    await tester.tap(find.byKey(const ValueKey('sign_in_button')));
    await tester.pumpAndSettle();

    expect(
      adapter.requests.single.uri.toString(),
      'https://e926.net/users/snuffyslime.json',
    );
    expect(repo.activeAccount?.isAnonymous, isFalse);
    expect(repo.activeAccount?.username, 'snuffyslime');
    expect(completed, isTrue);
  });

  testWidgets('AccountSwitcherSheet shows active check, switches, and deletes account', (
    tester,
  ) async {
    final (repo, api, _) = await createDeps();
    final a1 = await repo.saveAndActivate(host: 'e926.net');
    final a2 = await repo.saveAndActivate(
      host: 'e621.net',
      username: 'snuffyslime',
      apiKey: 'secret_key',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(brightness: Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => showAccountSwitcherSheet(
                  context: context,
                  accountRepository: repo,
                  apiClient: api,
                ),
                child: const Text('Open Accounts'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Accounts'));
    await tester.pumpAndSettle();

    expect(find.text('Anonymous @ e926.net'), findsOneWidget);
    expect(find.text('snuffyslime @ e621.net'), findsOneWidget);
    expect(find.byIcon(Icons.check), findsOneWidget);

    await tester.tap(find.text('Anonymous @ e926.net'));
    await tester.pumpAndSettle();
    expect(repo.activeAccount?.id, a1.id);

    await tester.tap(find.text('Open Accounts'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('delete_account_${a2.id}')));
    await tester.pumpAndSettle();
    expect(find.text('Remove account?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm_delete_account_button')));
    await tester.pumpAndSettle();
    expect(repo.accounts.length, 1);
    expect(repo.activeAccount?.id, a1.id);
  });

  testWidgets(
    'AccountSetupScreen shows SFW e926 API key guide, opens active host /api_keys, and supports Paste',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final (repo, api, _) = await createDeps();
      final launched = <Uri>[];

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.light),
          home: AccountSetupScreen(
            accountRepository: repo,
            apiClient: api,
            onOpenUrl: (uri) async {
              launched.add(uri);
              return true;
            },
            readClipboardText: () async => '  pasted_secret_key_123  ',
          ),
        ),
      );

      // Default screen never mentions e621.net.
      expect(find.textContaining('e621.net'), findsNothing);

      // Expand API key guide.
      await tester.tap(find.byKey(const ValueKey('api_key_guide_toggle')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Manage API Keys'), findsOneWidget);
      expect(find.textContaining('e621.net'), findsNothing);

      // Default host opens https://e926.net/api_keys.
      await tester.tap(
        find.byKey(const ValueKey('open_api_keys_page_button')),
      );
      await tester.pumpAndSettle();
      expect(launched.single, Uri.parse('https://e926.net/api_keys'));

      // Custom host updates the API keys URL dynamically.
      await tester.enterText(
        find.byKey(const ValueKey('site_url_field')),
        'custom.example',
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey('open_api_keys_page_button')),
      );
      await tester.pumpAndSettle();
      expect(launched.last, Uri.parse('https://custom.example/api_keys'));

      // Paste button trims and populates the API Key field.
      await tester.tap(find.byKey(const ValueKey('paste_api_key_button')));
      await tester.pumpAndSettle();
      final apiField = tester.widget<TextField>(
        find.byKey(const ValueKey('api_key_field')),
      );
      expect(apiField.controller?.text, 'pasted_secret_key_123');
    },
  );

  testWidgets(
    'showAccountSwitcherSheet respects useSafeArea under top padding and Add account navigates cleanly',
    (tester) async {
      final (repo, api, _) = await createDeps();
      await repo.saveAndActivate(host: 'e926.net');

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.light),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(400, 800),
              padding: EdgeInsets.only(top: 48, bottom: 24),
            ),
            child: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: ElevatedButton(
                    onPressed: () => showAccountSwitcherSheet(
                      context: context,
                      accountRepository: repo,
                      apiClient: api,
                    ),
                    child: const Text('Open Accounts'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Accounts'));
      await tester.pumpAndSettle();

      final sheetFinder = find.byType(BottomSheet);
      expect(sheetFinder, findsOneWidget);
      expect(tester.getTopLeft(sheetFinder).dy, greaterThanOrEqualTo(48.0));

      final route = ModalRoute.of(tester.element(sheetFinder));
      expect(route, isA<ModalBottomSheetRoute<void>>());
      expect((route! as ModalBottomSheetRoute<void>).useSafeArea, isTrue);

      await tester.tap(find.byKey(const ValueKey('add_account_button')));
      await tester.pumpAndSettle();

      expect(find.byType(BottomSheet), findsNothing);
      expect(find.byType(AccountSetupScreen), findsOneWidget);
    },
  );

  testWidgets(
    'AccountSetupScreen renders across Light, Dark, and AMOLED at 320x568 @ 2.0x with FilledButton, ExpressiveBannerCard, and zero ElevatedButton',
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
        final (repo, api, _) = await createDeps();
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('setup_${entry.$1}'),
            theme: entry.$2,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                padding: EdgeInsets.fromLTRB(20, 48, 20, 34),
                textScaler: TextScaler.linear(2.0),
              ),
              child: AccountSetupScreen(
                accountRepository: repo,
                apiClient: api,
                allowCancel: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(ElevatedButton), findsNothing);
        expect(find.byType(AppSectionHeader), findsWidgets);

        await tester.enterText(
          find.byKey(const ValueKey('username_field')),
          'alice',
        );
        final saveBtn = find.byKey(const ValueKey('sign_in_button'));
        await tester.ensureVisible(saveBtn);
        await tester.pumpAndSettle();
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();

        expect(
          tester.takeException(),
          isNull,
          reason: 'AccountSetupScreen ${entry.$1} overflow at 320x568 @ 2.0x',
        );
        expect(find.byType(ExpressiveBannerCard), findsOneWidget);
        expect(find.byType(ElevatedButton), findsNothing);
      }
    },
  );
}
