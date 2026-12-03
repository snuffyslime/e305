import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/tools/tagger_uploader_tools_api.dart';
import 'package:e305/ui/listings/listing_scaffold_widgets.dart';
import 'package:e305/ui/tags/tag_preview_and_related_sheets.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/bottom_chrome.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TagSheetsMockAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    Object body = const <Object>[];

    if (path.endsWith('/tags/preview.json')) {
      body = [
        {
          'name': 'canine_paws',
          'resolved_name': 'paws',
          'category': 0,
          'post_count': 42000,
          'implies': ['animal_feet'],
        },
        {
          'name': 'red_fox',
          'resolved_name': 'red_fox',
          'category': 5,
          'post_count': 18000,
          'implies': ['fox', 'canine'],
        },
        {
          'name': 'solo',
          'resolved_name': 'solo',
          'category': 0,
          'post_count': 900000,
          'implies': <String>[],
        },
        {
          'name': 'new_typo_tag',
          'resolved_name': 'new_typo_tag',
          'category': 0,
          'post_count': 0,
          'implies': <String>[],
        },
      ];
    } else if (path.endsWith('/related_tag/bulk.json')) {
      body = {
        'post_tags': {'red_fox': 18000},
        'related_tags': [
          {'name': 'fox', 'category': 5, 'post_count': 95000},
          {'name': 'fluffy_tail', 'category': 0, 'post_count': 41000},
          {'name': 'outside', 'category': 0, 'post_count': 120000},
        ],
      };
    } else if (path.endsWith('/tag_type_versions.json')) {
      body = [
        {
          'id': 101,
          'tag_id': 77,
          'tag_name': 'red_fox_species_long_tag_name',
          'old_type': 0,
          'new_type': 5,
          'creator_id': 12,
          'creator_name': 'tag_curator',
          'is_locked': true,
          'created_at': '2026-11-22T14:30:00.000Z',
        },
      ];
    }

    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  Future<
    ({
      AccountRepository accountRepo,
      E621ApiClient apiClient,
      TaggerUploaderToolsApi toolsApi,
    })
  >
  buildDeps() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final accountRepo = AccountRepository(prefs);
    await accountRepo.load();
    await accountRepo.saveAndActivate(
      host: 'https://e926.net',
      username: 'tester',
      apiKey: 'secret',
    );
    final dio = Dio()..httpClientAdapter = _TagSheetsMockAdapter();
    final apiClient = E621ApiClient(
      dio: dio,
      rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
    );
    final toolsApi = TaggerUploaderToolsApi(apiClient);
    return (accountRepo: accountRepo, apiClient: apiClient, toolsApi: toolsApi);
  }

  void expectDesignClean(WidgetTester tester, String label) {
    expect(
      find.byType(ElevatedButton),
      findsNothing,
      reason: '$label: ElevatedButton',
    );
    for (final element in find.byType(ListTile).evaluate()) {
      final tile = element.widget as ListTile;
      expect(tile.dense, isNot(true), reason: '$label: dense ListTile');
    }
    for (final element in find.byType(FittedBox).evaluate()) {
      final box = element.widget as FittedBox;
      if (box.fit == BoxFit.scaleDown) {
        expect(
          find.descendant(of: find.byWidget(box), matching: find.byType(Text)),
          findsNothing,
          reason: '$label: FittedBox(scaleDown)',
        );
      }
    }
    for (final element in find.byType(Text).evaluate()) {
      final text = element.widget as Text;
      final size = text.style?.fontSize;
      if (size != null) {
        expect(size, greaterThanOrEqualTo(11.0), reason: '$label: < 11sp');
      }
    }
  }

  testWidgets(
    'TagTypeVersionsScreen enforces 44x44 AppActionPill, SearchBar allowlist & passes Light/Dark/AMOLED x 320x568 x 2.0x',
    (tester) async {
      addTearDown(tester.view.reset);
      final themes = [
        ('Light', buildAppTheme(brightness: Brightness.light)),
        ('Dark', buildAppTheme(brightness: Brightness.dark)),
        (
          'AMOLED',
          buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
        ),
      ];

      for (final (themeName, theme) in themes) {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;
        final label = '$themeName 320x568 2.0x';
        final deps = await buildDeps();

        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            builder: (ctx, child) => MediaQuery(
              data: MediaQuery.of(ctx)
                  .copyWith(textScaler: const TextScaler.linear(2.0)),
              child: child!,
            ),
            home: TagTypeVersionsScreen(
              apiClient: deps.apiClient,
              accountRepository: deps.accountRepo,
              onOpenTagSearch: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'Versions $label');
        expectDesignClean(tester, 'Versions $label');

        // Verify AppActionPill 44x44 & SearchBar allowlist
        final pill = find.byType(AppActionPill).last;
        for (final element
            in find
                .descendant(of: pill, matching: find.byType(IconButton))
                .evaluate()) {
          final btn = element.widget as IconButton;
          final box = element.renderObject! as RenderBox;
          expect(btn.visualDensity, isNot(VisualDensity.compact));
          expect(box.size.width, greaterThanOrEqualTo(44.0));
          expect(box.size.height, greaterThanOrEqualTo(44.0));
        }
        final bar = find.byKey(const ValueKey('tag_type_versions_tag_field'));
        expect(bar, findsOneWidget);
        for (final element
            in find
                .descendant(of: bar, matching: find.byType(IconButton))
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
          expect(isMenu || isRefresh || isSend || isClear, isTrue);
        }

        // Open editor filter sheet & apply editor filter -> verifies activeEditor InputChip
        await tester.tap(
          find.byKey(const ValueKey('tag_type_versions_editor_filter_button')),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'EditorFilter $label');
        await tester.enterText(
          find.byKey(const ValueKey('tag_type_versions_user_field')),
          'tag_curator_very_long_username',
        );
        await tester.tap(find.text('Apply'));
        await tester.pumpAndSettle();
        expect(find.byType(ListingFilterChipStrip<void>), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'EditorChip $label');
      }
    },
  );

  testWidgets(
    'showTagPreviewSheet, showRelatedTagsSheet & showTagTypeVersionsSheet pass Light/Dark/AMOLED x {320x568@2.0x, 852x883@1.0x}',
    (tester) async {
      addTearDown(tester.view.reset);
      final themes = [
        ('Light', buildAppTheme(brightness: Brightness.light)),
        ('Dark', buildAppTheme(brightness: Brightness.dark)),
        (
          'AMOLED',
          buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
        ),
      ];
      final viewports = [
        (const Size(320, 568), 2.0, '320x568@2.0x'),
        (const Size(852, 883), 1.0, '852x883@1.0x'),
      ];

      for (final (themeName, theme) in themes) {
        for (final (size, scale, vpLabel) in viewports) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          final label = '$themeName $vpLabel';
          final deps = await buildDeps();
          final account = deps.accountRepo.activeAccount!;

          // 1) showTagPreviewSheet
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('preview_$label'),
              theme: theme,
              builder: (ctx, child) => MediaQuery(
                data: MediaQuery.of(ctx)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: Scaffold(
                body: Builder(
                  builder: (context) => FilledButton(
                    onPressed: () => showTagPreviewSheet(
                      context: context,
                      toolsApi: deps.toolsApi,
                      account: account,
                      tags: 'canine_paws red_fox solo new_typo_tag',
                      onOpenTagSearch: (_) {},
                    ),
                    child: const Text('Preview'),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('Preview'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'TagPreview $label');
          expectDesignClean(tester, 'TagPreview $label');
          if (size.width >= 600) {
            expect(find.byType(Dialog), findsOneWidget);
          }
          Navigator.of(tester.element(find.text('Tag Preview'))).pop();
          await tester.pumpAndSettle();

          // 2) showRelatedTagsSheet (select chips + verify bottom bar)
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('related_$label'),
              theme: theme,
              builder: (ctx, child) => MediaQuery(
                data: MediaQuery.of(ctx)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: Scaffold(
                body: Builder(
                  builder: (context) => FilledButton(
                    onPressed: () => showRelatedTagsSheet(
                      context: context,
                      toolsApi: deps.toolsApi,
                      account: account,
                      query: 'red_fox',
                    ),
                    child: const Text('Related'),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('Related'));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('related_tag_chip_fox')),
            findsOneWidget,
            reason: 'Related chip $label',
          );
          await tester.ensureVisible(
            find.byKey(const ValueKey('related_tag_chip_fox')),
          );
          await tester.tap(find.byKey(const ValueKey('related_tag_chip_fox')));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'Related $label');
          expectDesignClean(tester, 'Related $label');
          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();

          // 3) showTagTypeVersionsSheet
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('versions_$label'),
              theme: theme,
              builder: (ctx, child) => MediaQuery(
                data: MediaQuery.of(ctx)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: Scaffold(
                body: Builder(
                  builder: (context) => FilledButton(
                    onPressed: () => showTagTypeVersionsSheet(
                      context: context,
                      toolsApi: deps.toolsApi,
                      account: account,
                      tagName: 'red_fox',
                      onOpenTagSearch: (_) {},
                    ),
                    child: const Text('History'),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('History'));
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: 'VersionsSheet $label',
          );
          expectDesignClean(tester, 'VersionsSheet $label');
          Navigator.of(tester.element(find.text('Category History: red_fox')))
              .pop();
          await tester.pumpAndSettle();
        }
      }
    },
  );
}
