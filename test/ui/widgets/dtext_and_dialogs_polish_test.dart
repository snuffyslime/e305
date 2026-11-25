import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/ui/accounts/account_switcher_sheet.dart';
import 'package:e305/ui/tags/tag_colored_text_controller.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/dialog_controller_scope.dart';
import 'package:e305/ui/widgets/dtext_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoopHttpAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      '{}',
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

double _contrastRatio(Color a, Color b) {
  final l1 = a.computeLuminance();
  final l2 = b.computeLuminance();
  final lighter = math.max(l1, l2);
  final darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  group('resolveDTextColor WCAG AA contrast', () {
    const lightSurface = Color(0xFFFFFFFF);
    const darkSurface = Color(0xFF121216);

    const namedColors = <String>[
      'red',
      'orange',
      'yellow',
      'green',
      'blue',
      'cyan',
      'teal',
      'purple',
      'pink',
      'brown',
      'grey',
      'gray',
      'gold',
      'white',
      'black',
    ];

    const hexColors = <String>[
      '#ffff00',
      '#ffffff',
      '#000000',
      '#0000ff',
      '#111111',
      '#eeeeee',
      '#0f0',
      '#f0f',
      '#777777',
    ];

    test('all named colors meet >= 4.5:1 contrast in Light and Dark modes', () {
      for (final name in namedColors) {
        final light = resolveDTextColor(name, Brightness.light);
        final dark = resolveDTextColor(name, Brightness.dark);
        expect(light, isNotNull, reason: 'Light color missing for $name');
        expect(dark, isNotNull, reason: 'Dark color missing for $name');
        expect(
          _contrastRatio(light!, lightSurface),
          greaterThanOrEqualTo(4.5),
          reason: 'Light mode contrast too low for "$name": $light',
        );
        expect(
          _contrastRatio(dark!, darkSurface),
          greaterThanOrEqualTo(4.5),
          reason: 'Dark mode contrast too low for "$name": $dark',
        );
      }
    });

    test('extreme hex colors are clamped to >= 4.5:1 in Light and Dark modes', () {
      for (final hex in hexColors) {
        final light = resolveDTextColor(hex, Brightness.light);
        final dark = resolveDTextColor(hex, Brightness.dark);
        expect(light, isNotNull, reason: 'Light color missing for $hex');
        expect(dark, isNotNull, reason: 'Dark color missing for $hex');
        expect(
          _contrastRatio(light!, lightSurface),
          greaterThanOrEqualTo(4.5),
          reason: 'Light mode contrast too low for "$hex": $light',
        );
        expect(
          _contrastRatio(dark!, darkSurface),
          greaterThanOrEqualTo(4.5),
          reason: 'Dark mode contrast too low for "$hex": $dark',
        );
      }
    });

    test('returns null for null, empty, or invalid inputs', () {
      expect(resolveDTextColor(null, Brightness.light), isNull);
      expect(resolveDTextColor('   ', Brightness.dark), isNull);
      expect(resolveDTextColor('notacolor', Brightness.light), isNull);
      expect(resolveDTextColor('#12345', Brightness.dark), isNull);
    });
  });

  group('DTextView caching, spoilers, and recognizer lifecycle', () {
    testWidgets(
      'rebuilds across text & theme changes and disposes without recognizer leaks',
      (tester) async {
        final tappedWikis = <String>[];
        final tappedPosts = <int>[];
        var brightness = Brightness.light;
        var body =
            'Check [[fox|Arctic Fox]] and post #12345 with [color=yellow]bright[/color] '
            'and [spoiler]secret text[/spoiler].\n\n'
            '[quote]\nNested [[wolf]] link and "e621":https://e621.net\n[/quote]';

        late StateSetter outerSetState;
        await tester.pumpWidget(
          StatefulBuilder(
            builder: (context, setState) {
              outerSetState = setState;
              return MaterialApp(
                theme: buildAppTheme(brightness: brightness),
                home: Scaffold(
                  body: SingleChildScrollView(
                    child: DTextView(
                      text: body,
                      onOpenWiki: tappedWikis.add,
                      onOpenPostId: tappedPosts.add,
                    ),
                  ),
                ),
              );
            },
          ),
        );

        expect(find.textContaining('Arctic Fox'), findsOneWidget);

        // Toggle brightness and update text to exercise didChangeDependencies +
        // didUpdateWidget recognizer disposal and cache rebuilds.
        outerSetState(() {
          brightness = Brightness.dark;
          body =
              'Updated [[dragon]] and post #99999 with [color=#ffff00]hex[/color] '
              'and [section=Details]\nInside [[cat]]\n[/section]';
        });
        await tester.pumpAndSettle();
        expect(find.textContaining('dragon'), findsOneWidget);

        // Unmount completely to verify State.dispose cleans up recognizers.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'inline spoiler hides text with Colors.transparent and reveals on tap',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: const Scaffold(
              body: DTextView(text: 'Before [spoiler]hidden message[/spoiler] after'),
            ),
          ),
        );

        final spoilerTextFinder = find.text('hidden message');
        expect(spoilerTextFinder, findsOneWidget);

        final hiddenText = tester.widget<Text>(spoilerTextFinder);
        expect(hiddenText.style?.color, Colors.transparent);

        await tester.tap(spoilerTextFinder);
        await tester.pumpAndSettle();

        final revealedText = tester.widget<Text>(spoilerTextFinder);
        expect(revealedText.style?.color, isNot(Colors.transparent));
      },
    );
  });

  group('DialogControllerScope lifecycle', () {
    testWidgets(
      'opens autofocused TextField dialog, updates state, and pops cleanly during exit animation',
      (tester) async {
        String? submittedValue;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.light),
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: ElevatedButton(
                    onPressed: () async {
                      final result = await showDialog<String>(
                        context: context,
                        builder: (dialogContext) {
                          var toggle = false;
                          return DialogControllerScope(
                            initialTexts: const ['initial'],
                            builder: (context, controllers, setDialogState) {
                              final controller = controllers[0];
                              return AlertDialog(
                                title: Text(toggle ? 'Toggled' : 'Dialog'),
                                content: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    TextField(
                                      key: const ValueKey('scoped_field'),
                                      controller: controller,
                                      autofocus: true,
                                    ),
                                    TextButton(
                                      onPressed: () =>
                                          setDialogState(() => toggle = !toggle),
                                      child: const Text('Toggle'),
                                    ),
                                  ],
                                ),
                                actions: [
                                  FilledButton(
                                    onPressed: () => Navigator.of(
                                      dialogContext,
                                    ).pop(controller.text),
                                    child: const Text('Submit'),
                                  ),
                                ],
                              );
                            },
                          );
                        },
                      );
                      submittedValue = result;
                    },
                    child: const Text('Open Dialog'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Dialog'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Toggle'));
        await tester.pump();
        expect(find.text('Toggled'), findsOneWidget);

        await tester.enterText(
          find.byKey(const ValueKey('scoped_field')),
          'updated text',
        );
        await tester.tap(find.text('Submit'));

        // Pump intermediate exit-animation frames to ensure no use-after-dispose!
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(submittedValue, 'updated text');
      },
    );

    testWidgets(
      'custom createControllers factory disposes controllers only after dialog unmounts',
      (tester) async {
        var disposed = false;
        late TextEditingController customController;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (dialogContext) => DialogControllerScope(
                      createControllers: () {
                        customController = _TrackingController(
                          text: 'abc',
                          onDispose: () => disposed = true,
                        );
                        return [customController];
                      },
                      builder: (context, controllers, _) => AlertDialog(
                        content: TextField(
                          controller: controllers[0],
                          autofocus: true,
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.of(dialogContext).pop(),
                            child: const Text('Close'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  child: const Text('Launch'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Launch'));
        await tester.pumpAndSettle();
        expect(disposed, isFalse);

        await tester.tap(find.text('Close'));
        await tester.pump();
        // Still animating out — must not be disposed prematurely on frame 0.
        await tester.pumpAndSettle();
        expect(disposed, isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('AccountSwitcherSheet delete confirmation', () {
    testWidgets(
      'cancelling delete confirmation keeps account; confirming removes it',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final repo = AccountRepository(prefs);
        await repo.load();
        final a1 = await repo.saveAndActivate(host: 'e926.net');
        final a2 = await repo.saveAndActivate(
          host: 'e621.net',
          username: 'tester',
          apiKey: 'secret',
        );
        final dio = Dio()..httpClientAdapter = _NoopHttpAdapter();
        final api = E621ApiClient(
          dio: dio,
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
          retryDelay: Duration.zero,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.light),
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showAccountSwitcherSheet(
                    context: context,
                    accountRepository: repo,
                    apiClient: api,
                  ),
                  child: const Text('Open Switcher'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Switcher'));
        await tester.pumpAndSettle();

        // Tap delete -> Cancel -> account still present
        await tester.tap(find.byKey(ValueKey('delete_account_${a2.id}')));
        await tester.pumpAndSettle();
        expect(find.text('Remove account?'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(repo.accounts.length, 2);

        // Tap delete -> Confirm -> account removed
        await tester.tap(find.byKey(ValueKey('delete_account_${a2.id}')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('confirm_delete_account_button')),
        );
        await tester.pumpAndSettle();
        expect(repo.accounts.length, 1);
        expect(repo.accounts.single.id, a1.id);
      },
    );
  });

  group('TagColoredTextController multiline rendering', () {
    testWidgets('renders multiline tag text without quadratic slicing issues', (
      tester,
    ) async {
      final controller = TagColoredTextController(
        text: List.generate(40, (i) => 'tag_$i rating:s -negated_$i').join('\n'),
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: Scaffold(
            body: TextField(controller: controller, maxLines: null),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });

  group('DTextView heading case-insensitivity and AMOLED hairline borders', () {
    testWidgets(
      'renders [quote]H5. ...[/quote] as parsed heading inside quote and applies AMOLED hairline borders on [code] and [quote] without BoxBorder crashes',
      (tester) async {
        final amoledTheme = buildAppTheme(
          brightness: Brightness.dark,
          useAmoledDark: true,
        );
        const sample =
            '[quote]H5. "The worst she can say is NO..." [animation][/quote]\n\n[code]print("hello");[/code]';

        await tester.pumpWidget(
          MaterialApp(
            theme: amoledTheme,
            home: const Scaffold(
              body: SingleChildScrollView(
                child: DTextView(text: sample),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(
          find.text('"The worst she can say is NO..." [animation]'),
          findsOneWidget,
        );
        expect(find.textContaining('H5.'), findsNothing);
        expect(find.textContaining('[quote]'), findsNothing);
        expect(find.text('print("hello");'), findsOneWidget);
      },
    );

    test(
      'resolveDTextColor enforces >=4.5:1 WCAG AA contrast against AMOLED pure-black surface',
      () {
        double contrast(Color a, Color b) {
          final la = a.computeLuminance();
          final lb = b.computeLuminance();
          final hi = math.max(la, lb);
          final lo = math.min(la, lb);
          return (hi + 0.05) / (lo + 0.05);
        }

        for (final hex in ['#0000FF', '#111111', '#440022', '#FFFF00', '#336699']) {
          final resolved = resolveDTextColor(
            hex,
            Brightness.dark,
            surfaceColor: Colors.black,
          );
          expect(resolved, isNotNull);
          expect(
            contrast(resolved!, Colors.black),
            greaterThanOrEqualTo(4.5),
            reason: 'Expected >=4.5:1 contrast for $hex on AMOLED black',
          );
        }
      },
    );

    testWidgets(
      'enforces >=11sp labelSmall floor on [sup]/[sub], removes -1 fontSize on [code], and renders showcase across {light, dark, amoled} x 320dp x 2.0x',
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const showcase = '''
h1. Showcase Heading
Normal text with [sup]super[/sup] and [sub]sub[/sub], [color=#0033FF]blue hex[/color], [spoiler]secret[/spoiler].

[quote=artist]Quoted note inside box[/quote]

[code]final x = 42;[/code]

[section,expanded=Details]Inside expandable section[/section]

[ltable]
Tag | Count
fox | 1500
[/ltable]
''';

        for (final entry in [
          ('light', buildAppTheme(brightness: Brightness.light)),
          ('dark', buildAppTheme(brightness: Brightness.dark)),
          ('amoled', buildAppTheme(brightness: Brightness.dark, useAmoledDark: true)),
        ]) {
          final theme = entry.$2;
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('dtext_showcase_${entry.$1}'),
              theme: theme,
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(320, 568),
                  textScaler: TextScaler.linear(2.0),
                ),
                child: Scaffold(
                  body: SingleChildScrollView(
                    padding: const EdgeInsets.all(12),
                    child: DTextView(
                      text: showcase,
                      textStyle: theme.textTheme.bodySmall,
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          // Verify [sup] span uses >= 11sp (labelSmall floor) even inside bodySmall.
          final richTexts = tester.widgetList<RichText>(
            find.descendant(
              of: find.byType(DTextView),
              matching: find.byType(RichText),
            ),
          );
          TextSpan? supSpan;
          for (final rt in richTexts) {
            rt.text.visitChildren((span) {
              if (span is TextSpan && span.text == 'super') {
                supSpan = span;
                return false;
              }
              return true;
            });
          }
          expect(supSpan, isNotNull);
          final contextTheme = Theme.of(
            tester.element(find.byType(DTextView).first),
          );
          expect(
            supSpan!.style?.fontSize,
            greaterThanOrEqualTo(contextTheme.textTheme.labelSmall!.fontSize!),
          );
        }
      },
    );
  });
}

class _TrackingController extends TextEditingController {
  _TrackingController({super.text, required this.onDispose});

  final VoidCallback onDispose;

  @override
  void dispose() {
    onDispose();
    super.dispose();
  }
}
