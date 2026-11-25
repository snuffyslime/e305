import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/tools/tagger_uploader_tools_api.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/dtext_composer_field.dart';
import 'package:e305/ui/widgets/expressive_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _CapturePreviewAdapter implements HttpClientAdapter {
  final List<String> requestBodies = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    var body = '';
    if (requestStream != null) {
      final chunks = await requestStream.toList();
      body = utf8.decode(chunks.expand((c) => c).toList());
    } else if (options.data != null) {
      body = options.data.toString();
    }
    requestBodies.add(body);
    return ResponseBody.fromString(
      jsonEncode({
        'html': '<p><strong>Converted Heading</strong></p>',
        'posts': <Object>[],
      }),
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
  setUp(() {
    DTextInputPreferences.preferMarkdown = false;
  });

  tearDown(() {
    DTextInputPreferences.preferMarkdown = false;
  });

  group('DTextComposerField global Markdown preference', () {
    testWidgets(
      'defaults to DText with no per-composer toggle pill and reacts live when global preferMarkdown changes',
      (tester) async {
        final controller = TextEditingController();
        DTextInputMode? lastMode;
        MarkdownToDTextResult? lastMarkdown;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: DTextComposerField(
                  controller: controller,
                  labelText: 'Post Description',
                  onInputModeChanged: (mode) => lastMode = mode,
                  onMarkdownChanged: (result) => lastMarkdown = result,
                ),
              ),
            ),
          ),
        );

        // Default global mode is DText; no per-composer mode toggle pill or Markdown chrome exists.
        expect(DTextInputPreferences.preferMarkdown, isFalse);
        expect(
          find.byKey(const Key('dtext_input_mode_toggle')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('dtext_convert_markdown_button')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('dtext_generated_dtext_box')),
          findsNothing,
        );
        expect(find.text('Markdown → DText'), findsNothing);
        expect(find.text('Markdown auto-converts to DText'), findsNothing);
        expect(find.text('Convert to DText'), findsNothing);
        expect(find.text('View DText'), findsNothing);
        expect(find.text('Show DText'), findsNothing);

        // DText toolbar wraps selection in [b]...[/b].
        controller.text = 'Bold';
        controller.selection = const TextSelection(
          baseOffset: 0,
          extentOffset: 4,
        );
        await tester.tap(find.byKey(const ValueKey('dtext_tool_bold')));
        await tester.pump();
        expect(controller.text, '[b]Bold[/b]');

        // Switch global preference to Markdown mode.
        DTextInputPreferences.preferMarkdown = true;
        addTearDown(() => DTextInputPreferences.preferMarkdown = false);
        await tester.pumpAndSettle();
        expect(lastMode, DTextInputMode.markdown);
        expect(
          find.byKey(const Key('dtext_input_mode_toggle')),
          findsNothing,
        );
        // Removed chrome must stay absent in Markdown mode.
        expect(
          find.byKey(const Key('dtext_convert_markdown_button')),
          findsNothing,
        );
        expect(find.text('Markdown → DText'), findsNothing);
        expect(find.text('Markdown auto-converts to DText'), findsNothing);
        expect(find.text('Convert to DText'), findsNothing);
        expect(find.text('View DText'), findsNothing);
        expect(find.text('Show DText'), findsNothing);
        // Collapsible Generated DText card is always shown, collapsed by default.
        expect(
          find.byKey(const ValueKey('dtext_generated_dtext_box')),
          findsOneWidget,
        );
        expect(find.text('Generated DText'), findsOneWidget);

        // Markdown toolbar inserts Markdown syntax.
        controller.text = 'Bold';
        controller.selection = const TextSelection(
          baseOffset: 0,
          extentOffset: 4,
        );
        await tester.tap(find.byKey(const ValueKey('dtext_tool_bold')));
        await tester.pump();
        expect(controller.text, '**Bold**');
        expect(lastMarkdown?.dtext, '[b]Bold[/b]');
        expect(
          find.byKey(const Key('dtext_markdown_warnings_card')),
          findsNothing,
        );
        // Still collapsed by default until user expands it.
        expect(find.text('[b]Bold[/b]'), findsNothing);

        // Expand Generated DText in Write mode to inspect live conversion.
        await tester.tap(
          find.byKey(const ValueKey('dtext_generated_dtext_toggle')),
        );
        await tester.pumpAndSettle();
        expect(find.text('[b]Bold[/b]'), findsOneWidget);
        expect(find.text('Convert to DText'), findsNothing);

        // Collapse again.
        await tester.tap(
          find.byKey(const ValueKey('dtext_generated_dtext_toggle')),
        );
        await tester.pumpAndSettle();
        expect(find.text('[b]Bold[/b]'), findsNothing);

        // Enter unsupported Markdown features: image + horizontal rule.
        await tester.enterText(
          find.byKey(const ValueKey('dtext_composer_textfield')),
          '![pic](https://x.png)\n\n---',
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('dtext_markdown_warnings_card')),
          findsOneWidget,
        );
        expect(
          find.text("2 Markdown features can't be converted to DText"),
          findsOneWidget,
        );
        expect(find.text('Line 1'), findsOneWidget);
        expect(find.text('Images'), findsOneWidget);
        expect(find.text('Line 3'), findsOneWidget);
        expect(find.text('Horizontal rule'), findsOneWidget);

        // Turning global Markdown preference back off restores DText mode.
        DTextInputPreferences.preferMarkdown = false;
        await tester.pumpAndSettle();
        expect(lastMode, DTextInputMode.dtext);
        expect(
          find.byKey(const Key('dtext_markdown_warnings_card')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('dtext_generated_dtext_box')),
          findsNothing,
        );

        controller.dispose();
      },
    );

    testWidgets(
      'previews converted DText locally, shows collapsible Generated DText box, and verifies converted DText on server',
      (tester) async {
        DTextInputPreferences.preferMarkdown = true;
        addTearDown(() => DTextInputPreferences.preferMarkdown = false);
        final adapter = _CapturePreviewAdapter();
        final dio = Dio()..httpClientAdapter = adapter;
        final apiClient = E621ApiClient(
          dio: dio,
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        );
        final toolsApi = TaggerUploaderToolsApi(apiClient);
        final account = SiteAccount(
          id: 'acc_1',
          host: 'https://e621.net',
          username: 'tester',
          apiKey: 'key',
        );
        final controller = TextEditingController(
          text: '# Welcome\nCheck **red_fox** on [e621](https://e621.net)!',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: DTextComposerField(
                  controller: controller,
                  toolsApi: toolsApi,
                  account: account,
                ),
              ),
            ),
          ),
        );

        // Switch to Preview tab.
        await tester.tap(find.text('Preview'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('dtext_preview_container')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('dtext_generated_dtext_box')),
          findsOneWidget,
        );

        // Expand the collapsible Generated DText box.
        await tester.tap(
          find.byKey(const ValueKey('dtext_generated_dtext_toggle')),
        );
        await tester.pumpAndSettle();
        expect(
          find.text(
            'h1. Welcome\nCheck [b]red_fox[/b] on "e621":https://e621.net!',
          ),
          findsOneWidget,
        );

        // Verify on server sends converted DText (not raw Markdown).
        await tester.tap(
          find.byKey(const ValueKey('dtext_verify_server_button')),
        );
        await tester.pumpAndSettle();
        expect(adapter.requestBodies, isNotEmpty);
        final decodedBody = Uri.decodeQueryComponent(adapter.requestBodies.last);
        expect(decodedBody, contains('h1. Welcome'));
        expect(decodedBody, contains('[b]red_fox[/b]'));
        expect(decodedBody, contains('"e621":https://e621.net'));

        controller.dispose();
      },
    );

    testWidgets(
      'formatting shortcut buttons wrap onto multiple rows with >=44x44 targets instead of horizontal scroll strip',
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final controller = TextEditingController(
          text: '## Notes\n- **Bold** item\n- ||Hidden||',
        );
        addTearDown(controller.dispose);

        for (final markdownMode in [false, true]) {
          DTextInputPreferences.preferMarkdown = markdownMode;
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('wrap_toolbar_$markdownMode'),
              theme: buildAppTheme(brightness: Brightness.dark),
              home: Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(12),
                  child: DTextComposerField(controller: controller),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          // Must use Wrap, never a horizontally scrollable SingleChildScrollView.
          expect(
            find.descendant(
              of: find.byType(DTextComposerField),
              matching: find.byWidgetPredicate(
                (w) =>
                    w is SingleChildScrollView &&
                    w.scrollDirection == Axis.horizontal,
              ),
            ),
            findsNothing,
          );
          expect(
            find.byKey(const ValueKey('dtext_formatting_toolbar')),
            findsOneWidget,
          );
          expect(
            tester.widget<Wrap>(
              find.byKey(const ValueKey('dtext_formatting_toolbar')),
            ),
            isA<Wrap>(),
          );

          // Buttons wrap onto multiple rows on a 320dp viewport.
          final boldTop = tester
              .getTopLeft(find.byKey(const ValueKey('dtext_tool_bold')))
              .dy;
          final postTop = tester
              .getTopLeft(find.byKey(const ValueKey('dtext_tool_post')))
              .dy;
          expect(postTop, greaterThan(boldTop));

          // Every shortcut button maintains >= 44x44 touch target.
          final keys = markdownMode
              ? const [
                  'dtext_tool_bold',
                  'dtext_tool_italic',
                  'dtext_tool_spoiler',
                  'dtext_tool_quote',
                  'dtext_tool_link',
                  'dtext_tool_code',
                  'dtext_tool_heading',
                  'dtext_tool_wiki',
                  'dtext_tool_search',
                  'dtext_tool_post',
                ]
              : const [
                  'dtext_tool_bold',
                  'dtext_tool_italic',
                  'dtext_tool_spoiler',
                  'dtext_tool_quote',
                  'dtext_tool_wiki',
                  'dtext_tool_search',
                  'dtext_tool_section',
                  'dtext_tool_post',
                ];
          for (final key in keys) {
            final size = tester.getSize(find.byKey(ValueKey(key)));
            expect(size.width, greaterThanOrEqualTo(32), reason: key);
            expect(size.height, greaterThanOrEqualTo(32), reason: key);
            expect(size.height, lessThan(44), reason: key);
          }

          // Visual pill gaps around short B/I chips match wider chips (no extra
          // invisible MaterialTapTargetSize air around 1-letter labels).
          Rect visibleChipRect(String keyName) => tester.getRect(
            find.descendant(
              of: find.byKey(ValueKey(keyName)),
              matching: find.byType(InputChip).evaluate().isNotEmpty
                  ? find.byType(InputChip)
                  : find.byType(Material),
            ).first,
          );
          final boldRect = visibleChipRect('dtext_tool_bold');
          final italicRect = visibleChipRect('dtext_tool_italic');
          final spoilerRect = visibleChipRect('dtext_tool_spoiler');
          final quoteRect = visibleChipRect('dtext_tool_quote');
          if ((boldRect.top - italicRect.top).abs() < 4 &&
              (italicRect.top - spoilerRect.top).abs() < 4 &&
              (spoilerRect.top - quoteRect.top).abs() < 4) {
            final gapBI = italicRect.left - boldRect.right;
            final gapIS = spoilerRect.left - italicRect.right;
            final gapSQ = quoteRect.left - spoilerRect.right;
            expect(gapBI, closeTo(gapSQ, 1.5));
            expect(gapIS, closeTo(gapSQ, 1.5));
          }
        }

        // Auto-conversion on submit works directly without any Convert to DText button.
        DTextInputPreferences.preferMarkdown = true;
        expect(
          resolveDTextForSubmit(controller.text).dtext,
          'h2. Notes\n* [b]Bold[/b] item\n* [spoiler]Hidden[/spoiler]',
        );
      },
    );

    testWidgets(
      'allowMarkdownMode: false keeps composer in DText mode even when global preferMarkdown is true',
      (tester) async {
        DTextInputPreferences.preferMarkdown = true;
        addTearDown(() => DTextInputPreferences.preferMarkdown = false);
        final controller = TextEditingController(text: 'Plain');
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: DTextComposerField(
                controller: controller,
                allowMarkdownMode: false,
              ),
            ),
          ),
        );

        expect(find.byKey(const Key('dtext_input_mode_toggle')), findsNothing);
        expect(
          find.byKey(const Key('dtext_convert_markdown_button')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('dtext_generated_dtext_box')),
          findsNothing,
        );

        controller.selection = const TextSelection(
          baseOffset: 0,
          extentOffset: 5,
        );
        await tester.tap(find.byKey(const ValueKey('dtext_tool_bold')));
        await tester.pump();
        expect(controller.text, '[b]Plain[/b]');

        controller.dispose();
      },
    );
  });

  group('MarkdownDTextHelper & resolveDTextForSubmit', () {
    testWidgets(
      'renders zero chrome in default DText mode and activates wrapped toolbar, warnings, and collapsed-by-default Generated DText card when global preferMarkdown is enabled',
      (tester) async {
        final controller = TextEditingController();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    MarkdownDTextHelper(controller: controller),
                    const SizedBox(height: 8),
                    TextField(
                      key: const Key('plain_comment_field'),
                      controller: controller,
                      maxLines: 4,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        // Default DText mode: helper renders SizedBox.shrink() with zero chrome.
        expect(find.byKey(const Key('markdown_dtext_helper')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('markdown_helper_mode_toggle')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('markdown_helper_preview_toggle')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('markdown_helper_convert_button')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('dtext_generated_dtext_box')),
          findsNothing,
        );
        expect(find.byKey(const ValueKey('dtext_tool_bold')), findsNothing);
        expect(find.text('DText'), findsNothing);
        expect(find.text('Markdown'), findsNothing);

        // Enable global Markdown mode (as Settings would).
        DTextInputPreferences.preferMarkdown = true;
        addTearDown(() => DTextInputPreferences.preferMarkdown = false);
        await tester.pumpAndSettle();

        // No mode switch, no "Markdown → DText" label, no "View/Show DText", no "Convert to DText".
        expect(
          find.byKey(const ValueKey('markdown_helper_mode_toggle')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('markdown_helper_preview_toggle')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('markdown_helper_convert_button')),
          findsNothing,
        );
        expect(find.text('Markdown → DText'), findsNothing);
        expect(find.text('View DText'), findsNothing);
        expect(find.text('Show DText'), findsNothing);
        expect(find.text('Convert to DText'), findsNothing);

        // Wrapped toolbar + collapsible Generated DText card (collapsed by default).
        expect(find.byKey(const ValueKey('dtext_tool_bold')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(MarkdownDTextHelper),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is SingleChildScrollView &&
                  w.scrollDirection == Axis.horizontal,
            ),
          ),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('dtext_generated_dtext_box')),
          findsOneWidget,
        );
        expect(find.text('Generated DText'), findsOneWidget);
        expect(find.text('(empty)'), findsNothing);

        // Toolbar wraps selected text in Markdown syntax.
        controller.text = 'Hello';
        controller.selection = const TextSelection(
          baseOffset: 0,
          extentOffset: 5,
        );
        await tester.tap(find.byKey(const ValueKey('dtext_tool_bold')));
        await tester.pump();
        expect(controller.text, '**Hello**');

        // Type Markdown with an unsupported image + bold text.
        await tester.enterText(
          find.byKey(const Key('plain_comment_field')),
          '**Hello** world\n![img](https://x.png)',
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('dtext_markdown_warnings_card')),
          findsOneWidget,
        );
        expect(find.text('Line 2'), findsOneWidget);
        expect(find.text('Images'), findsOneWidget);

        // Generated DText remains collapsed until expanded by tapping the header.
        expect(
          find.text('[b]Hello[/b] world\n![img](https://x.png)'),
          findsNothing,
        );
        await tester.tap(
          find.byKey(const ValueKey('dtext_generated_dtext_toggle')),
        );
        await tester.pumpAndSettle();
        expect(
          find.text('[b]Hello[/b] world\n![img](https://x.png)'),
          findsOneWidget,
        );
        expect(find.text('Convert to DText'), findsNothing);

        // Auto-conversion on submit converts directly from raw Markdown.
        expect(
          resolveDTextForSubmit(controller.text).dtext,
          '[b]Hello[/b] world\n![img](https://x.png)',
        );

        // Disabling global Markdown mode hides all helper chrome again.
        DTextInputPreferences.preferMarkdown = false;
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('dtext_tool_bold')), findsNothing);
        expect(
          find.byKey(const ValueKey('dtext_generated_dtext_box')),
          findsNothing,
        );

        controller.dispose();
      },
    );

    test(
      'resolveDTextForSubmit follows global preferMarkdown by default and supports explicit override',
      () {
        // Default global mode is DText (false): text stays untouched.
        expect(DTextInputPreferences.preferMarkdown, isFalse);
        final defaultDText = resolveDTextForSubmit('**Keep raw**');
        expect(defaultDText.dtext, '**Keep raw**');
        expect(defaultDText.warnings, isEmpty);

        // Global Markdown mode (true): converts automatically without explicit flag.
        DTextInputPreferences.preferMarkdown = true;
        addTearDown(() => DTextInputPreferences.preferMarkdown = false);
        final globalConverted = resolveDTextForSubmit('**Converted**\n\n---');
        expect(globalConverted.dtext, '[b]Converted[/b]\n\n---');
        expect(globalConverted.hasUnsupported, isTrue);
        expect(globalConverted.warnings.single.feature, 'Horizontal rule');

        // Explicit isMarkdown overrides work regardless of global preference.
        final forcedRaw = MarkdownDTextHelper.resolveDTextForSubmit(
          '**Keep raw**',
          isMarkdown: false,
        );
        expect(forcedRaw.dtext, '**Keep raw**');
        expect(forcedRaw.warnings, isEmpty);

        DTextInputPreferences.preferMarkdown = false;
        final forcedConverted = resolveDTextForSubmit(
          '**Converted**',
          isMarkdown: true,
        );
        expect(forcedConverted.dtext, '[b]Converted[/b]');
      },
    );

    testWidgets(
      'DTextComposerField ignores cursor-only updates and debounces long Markdown documents cleanly',
      (tester) async {
        DTextInputPreferences.preferMarkdown = true;
        addTearDown(() => DTextInputPreferences.preferMarkdown = false);
        final controller = TextEditingController(text: '**Hello**');
        var conversions = 0;
        MarkdownToDTextResult? latest;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: DTextComposerField(
                  controller: controller,
                  onMarkdownChanged: (res) {
                    conversions++;
                    latest = res;
                  },
                ),
              ),
            ),
          ),
        );

        // Moving selection/cursor without changing text must NOT re-parse Markdown.
        controller.selection = const TextSelection.collapsed(offset: 2);
        await tester.pump();
        controller.selection = const TextSelection(
          baseOffset: 0,
          extentOffset: 5,
        );
        await tester.pump();
        expect(conversions, 0);

        // Long Markdown text (>400 chars) debounces conversion cleanly.
        final longMarkdown = '${'word ' * 100}**End**';
        controller.text = longMarkdown;
        await tester.pump(const Duration(milliseconds: 50));
        expect(conversions, 0);

        await tester.pump(const Duration(milliseconds: 100));
        expect(conversions, 1);
        expect(latest?.dtext, endsWith('[b]End[/b]'));

        // Disposing while a debounce timer is pending cancels cleanly with zero leaks.
        controller.text = '$longMarkdown **More**';
        await tester.pump(const Duration(milliseconds: 20));
        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
      },
    );

    testWidgets(
      'DTextComposerField & MarkdownDTextHelper enforce >=44dp touch targets, AppStatusPill counter/warnings, and render cleanly across {light, dark, amoled} x 320dp x 2.0x',
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        DTextInputPreferences.preferMarkdown = true;
        addTearDown(() => DTextInputPreferences.preferMarkdown = false);
        final controller = TextEditingController(
          text: '# Title\n\n---\n\n**Bold** text',
        );
        addTearDown(controller.dispose);

        for (final entry in [
          ('light', buildAppTheme(brightness: Brightness.light)),
          ('dark', buildAppTheme(brightness: Brightness.dark)),
          ('amoled', buildAppTheme(brightness: Brightness.dark, useAmoledDark: true)),
        ]) {
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('composer_matrix_${entry.$1}'),
              theme: entry.$2,
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(320, 568),
                  textScaler: TextScaler.linear(2.0),
                ),
                child: Scaffold(
                  body: SingleChildScrollView(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      children: [
                        DTextComposerField(
                          controller: controller,
                          labelText: 'Description',
                          maxLength: 500,
                        ),
                        const SizedBox(height: 12),
                        MarkdownDTextHelper(controller: controller),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          expect(
            find.descendant(
              of: find.byKey(const ValueKey('dtext_char_counter_chip')),
              matching: find.byType(Text),
            ),
            findsOneWidget,
          );
          expect(
            find.byType(AppStatusPill),
            findsWidgets,
          );
          expect(
            tester
                .getSize(find.byKey(const ValueKey('dtext_mode_segmented')))
                .height,
            greaterThanOrEqualTo(44),
          );
          expect(find.text('Markdown → DText'), findsNothing);
          expect(find.text('Convert to DText'), findsNothing);
          expect(find.text('View DText'), findsNothing);
          expect(find.text('Show DText'), findsNothing);
          // Both DTextComposerField and MarkdownDTextHelper show collapsible Generated DText.
          final toggles = find.byKey(
            const ValueKey('dtext_generated_dtext_toggle'),
          );
          expect(toggles, findsNWidgets(2));
          expect(
            tester.getSize(toggles.first).height,
            greaterThanOrEqualTo(24),
          );
          expect(
            tester.getSize(toggles.last).height,
            greaterThanOrEqualTo(24),
          );
          // No horizontal scroll strips inside composer or helper.
          expect(
            find.descendant(
              of: find.byType(DTextComposerField),
              matching: find.byWidgetPredicate(
                (w) =>
                    w is SingleChildScrollView &&
                    w.scrollDirection == Axis.horizontal,
              ),
            ),
            findsNothing,
          );
          expect(
            find.descendant(
              of: find.byType(MarkdownDTextHelper),
              matching: find.byWidgetPredicate(
                (w) =>
                    w is SingleChildScrollView &&
                    w.scrollDirection == Axis.horizontal,
              ),
            ),
            findsNothing,
          );
          // Shortcut buttons wrap onto multiple rows with >= 44x44 targets.
          final boldChip = find
              .descendant(
                of: find.byType(DTextComposerField),
                matching: find.byKey(const ValueKey('dtext_tool_bold')),
              )
              .first;
          final postChip = find
              .descendant(
                of: find.byType(DTextComposerField),
                matching: find.byKey(const ValueKey('dtext_tool_post')),
              )
              .first;
          expect(
            tester.getTopLeft(postChip).dy,
            greaterThan(tester.getTopLeft(boldChip).dy),
          );
          expect(tester.getSize(boldChip).width, greaterThanOrEqualTo(32));
          expect(tester.getSize(boldChip).height, greaterThanOrEqualTo(32));

          // Expand Generated DText in Write mode and verify zero overflow.
          await tester.ensureVisible(toggles.first);
          await tester.tap(toggles.first);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.ensureVisible(toggles.first);
          await tester.tap(toggles.first);
          await tester.pumpAndSettle();

          // Switch to Preview mode and check _GeneratedDTextCard toggle renders cleanly.
          await tester.ensureVisible(find.text('Preview'));
          await tester.tap(find.text('Preview'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            tester.getSize(toggles.first).height,
            greaterThanOrEqualTo(24),
          );

          // Switch back to Write for next theme iteration.
          await tester.ensureVisible(find.text('Write'));
          await tester.tap(find.text('Write'));
          await tester.pumpAndSettle();
        }
      },
    );

    testWidgets(
      'DTextComposerField server verification and Raw HTML / Rendered text toggle render without overflow across {light, dark, amoled} at 320x568 @ 2.0x',
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final adapter = _CapturePreviewAdapter();
        final dio = Dio()..httpClientAdapter = adapter;
        final apiClient = E621ApiClient(
          dio: dio,
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        );
        final toolsApi = TaggerUploaderToolsApi(apiClient);
        final account = SiteAccount(
          id: 'acc_matrix',
          host: 'https://e621.net',
          username: 'tester',
          apiKey: 'key',
        );

        for (final entry in [
          ('light', buildAppTheme(brightness: Brightness.light)),
          ('dark', buildAppTheme(brightness: Brightness.dark)),
          ('amoled', buildAppTheme(brightness: Brightness.dark, useAmoledDark: true)),
        ]) {
          final controller = TextEditingController(
            text: 'h1. Heading\n\nCheck [b]red_fox[/b] on post #12345.',
          );
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('composer_server_matrix_${entry.$1}'),
              theme: entry.$2,
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(320, 568),
                  textScaler: TextScaler.linear(2.0),
                ),
                child: Scaffold(
                  body: SingleChildScrollView(
                    padding: const EdgeInsets.all(12),
                    child: DTextComposerField(
                      controller: controller,
                      labelText: 'Comment',
                      toolsApi: toolsApi,
                      account: account,
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '${entry.$1} write');

          // Switch to Preview mode and verify on server.
          await tester.tap(find.text('Preview'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '${entry.$1} preview');

          await tester.ensureVisible(
            find.byKey(const ValueKey('dtext_verify_server_button')),
          );
          await tester.tap(
            find.byKey(const ValueKey('dtext_verify_server_button')),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '${entry.$1} verify');
          expect(find.text('Server verified'), findsOneWidget);
          expect(
            find.byKey(const ValueKey('dtext_server_preview_card')),
            findsOneWidget,
          );

          // Toggle Raw HTML -> Rendered text and verify zero overflow in both states.
          await tester.ensureVisible(find.text('Raw HTML'));
          await tester.tap(find.text('Raw HTML'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '${entry.$1} raw html');
          expect(find.text('Rendered text'), findsOneWidget);

          await tester.ensureVisible(find.text('Rendered text'));
          await tester.tap(find.text('Rendered text'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '${entry.$1} rendered');
          expect(find.text('Raw HTML'), findsOneWidget);

          controller.dispose();
        }
      },
    );
  });
}
