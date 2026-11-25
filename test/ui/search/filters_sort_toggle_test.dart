import 'package:e305/data/posts/search_filters.dart';
import 'package:e305/ui/search/filters_sheet.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('SortOrderOption & SearchFilterCatalog unit tests', () {
    test('every reversible sort flips descending <-> ascending cleanly', () {
      final reversibleCases = <(String, String?, String, String, String)>[
        ('default', null, 'id_asc', 'Newest ↓', 'Oldest ↑'),
        ('score', 'score', 'score_asc', 'Score ↓', 'Score ↑'),
        ('favcount', 'favcount', 'favcount_asc', 'Favorites ↓', 'Favorites ↑'),
        (
          'comment_count',
          'comment_count',
          'comment_count_asc',
          'Comments ↓',
          'Comments ↑',
        ),
        (
          'comment',
          'comment',
          'comment_asc',
          'Comment date ↓',
          'Comment date ↑',
        ),
        ('duration', 'duration', 'duration_asc', 'Duration ↓', 'Duration ↑'),
        ('filesize', 'filesize', 'filesize_asc', 'File size ↓', 'File size ↑'),
        ('mpixels', 'mpixels', 'mpixels_asc', 'Resolution ↓', 'Resolution ↑'),
        ('landscape', 'landscape', 'portrait', 'Landscape ↓', 'Portrait ↑'),
      ];

      for (final (id, descVal, ascVal, descLabel, ascLabel)
          in reversibleCases) {
        final option = SearchFilterCatalog.sortOrderOptions.singleWhere(
          (o) => o.id == id,
        );
        expect(option.isReversible, isTrue, reason: '$id must be reversible');
        expect(option.descendingValue, descVal);
        expect(option.ascendingValue, ascVal);
        expect(option.descendingLabel, descLabel);
        expect(option.ascendingLabel, ascLabel);

        // Unselected -> selects descending.
        expect(option.nextOrderOnTap('hot'), descVal);
        expect(option.labelFor('hot'), descLabel);
        expect(option.matches('hot'), isFalse);

        // Selected descending -> flips to ascending.
        expect(option.matches(descVal), isTrue);
        expect(option.labelFor(descVal), descLabel);
        expect(option.nextOrderOnTap(descVal), ascVal);

        // Selected ascending -> flips back to descending.
        expect(option.matches(ascVal), isTrue);
        expect(option.labelFor(ascVal), ascLabel);
        expect(option.nextOrderOnTap(ascVal), descVal);
      }
    });

    test('recognizes legacy id and id_desc aliases on Newest/Oldest option', () {
      final defaultOption = SearchFilterCatalog.quickSortOrderOptions.first;
      expect(defaultOption.id, 'default');
      expect(defaultOption.matches('id'), isTrue);
      expect(defaultOption.matchesAscending('id'), isTrue);
      expect(defaultOption.labelFor('id'), 'Oldest ↑');
      expect(defaultOption.nextOrderOnTap('id'), isNull);

      expect(defaultOption.matches('id_desc'), isTrue);
      expect(defaultOption.matchesDescending('id_desc'), isTrue);
      expect(defaultOption.labelFor('id_desc'), 'Newest ↓');
      expect(defaultOption.nextOrderOnTap('id_desc'), 'id_asc');
    });

    test('non-reversible sorts select on first tap and clear on second tap', () {
      for (final id in ['hot', 'random', 'updated']) {
        final option = SearchFilterCatalog.sortOrderOptions.singleWhere(
          (o) => o.id == id,
        );
        expect(option.isReversible, isFalse);
        expect(option.nextOrderOnTap(null), id);
        expect(option.nextOrderOnTap(id), isNull);
        expect(option.labelFor(id), option.descendingLabel);
      }
    });

    test('SearchFilters serializes all toggled orders into e621 metatags', () {
      expect(const SearchFilters().toMetatags(), isEmpty);

      for (final order in const [
        'id_asc',
        'score',
        'score_asc',
        'favcount',
        'favcount_asc',
        'comment_count',
        'comment_count_asc',
        'comment',
        'comment_asc',
        'duration',
        'duration_asc',
        'filesize',
        'filesize_asc',
        'mpixels',
        'mpixels_asc',
        'landscape',
        'portrait',
        'hot',
        'random',
        'updated',
      ]) {
        final filters = SearchFilters(order: order);
        expect(filters.hasCustomOrder, isTrue);
        expect(filters.toMetatags(), ['order:$order']);
        expect(
          SearchQuery(rawText: 'fox', filters: filters).buildTagsParam(),
          'fox order:$order',
        );
      }
    });

    test('sortOrderLabelFor returns labels for built-ins, aliases, and custom', () {
      expect(SearchFilterCatalog.sortOrderLabelFor(null), 'Newest ↓');
      expect(SearchFilterCatalog.sortOrderLabelFor('id_asc'), 'Oldest ↑');
      expect(SearchFilterCatalog.sortOrderLabelFor('id'), 'Oldest ↑');
      expect(SearchFilterCatalog.sortOrderLabelFor('score_asc'), 'Score ↑');
      expect(SearchFilterCatalog.sortOrderLabelFor('portrait'), 'Portrait ↑');
      expect(SearchFilterCatalog.sortOrderLabelFor('tagcount'), 'tagcount');
    });
  });

  group('FiltersSheet toggleable sort buttons widget tests', () {
    Future<void> openSheet(
      WidgetTester tester, {
      required SearchFilters initialFilters,
      required void Function(SearchFilters?) onResult,
      ThemeData? theme,
      MediaQueryData? mediaQuery,
    }) async {
      Widget home = Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: FilledButton(
              onPressed: () async {
                onResult(
                  await showFiltersSheet(
                    context: context,
                    initialFilters: initialFilters,
                  ),
                );
              },
              child: const Text('Filters'),
            ),
          ),
        ),
      );
      if (mediaQuery != null) {
        home = MediaQuery(data: mediaQuery, child: home);
      }
      await tester.pumpWidget(
        MaterialApp(
          theme: theme ?? buildAppTheme(brightness: Brightness.light),
          home: home,
        ),
      );
      await tester.tap(find.text('Filters'));
      await tester.pumpAndSettle();
    }

    testWidgets(
      'renders one chip per sort with bodySmall hint and flips quick sorts with haptics',
      (tester) async {
        final hapticCalls = <MethodCall>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'HapticFeedback.vibrate') {
              hapticCalls.add(call);
            }
            return null;
          },
        );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          );
        });

        SearchFilters? applied;
        await openSheet(
          tester,
          initialFilters: const SearchFilters(),
          onResult: (result) => applied = result,
        );

        // Concise helper hint under Sort Order uses bodySmall + onSurfaceVariant.
        final hintFinder = find.byKey(
          const ValueKey('filter_order_toggle_hint'),
        );
        expect(hintFinder, findsOneWidget);
        final hintWidget = tester.widget<Text>(hintFinder);
        final hintContext = tester.element(hintFinder);
        final hintTheme = Theme.of(hintContext);
        expect(hintWidget.data, contains('↓'));
        expect(hintWidget.data, contains('↑'));
        expect(
          hintWidget.style?.fontSize,
          hintTheme.textTheme.bodySmall?.fontSize,
        );
        expect(hintWidget.style?.color, hintTheme.colorScheme.onSurfaceVariant);

        // Compact quick row renders single chips, no separate ascending chips.
        expect(find.byKey(const ValueKey('filter_order_default')), findsOneWidget);
        expect(find.byKey(const ValueKey('filter_order_hot')), findsOneWidget);
        expect(find.byKey(const ValueKey('filter_order_score')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('filter_order_favcount')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('filter_order_random')), findsOneWidget);
        expect(find.byKey(const ValueKey('filter_order_score_asc')), findsNothing);
        expect(
          find.byKey(const ValueKey('filter_order_favcount_asc')),
          findsNothing,
        );
        expect(find.text('More…'), findsOneWidget);

        // Default chip starts selected as Newest ↓; tapping flips to Oldest ↑ (id_asc).
        final defaultChip = find.byKey(const ValueKey('filter_order_default'));
        expect(tester.widget<ChoiceChip>(defaultChip).selected, isTrue);
        expect(
          find.descendant(of: defaultChip, matching: find.text('Newest ↓')),
          findsOneWidget,
        );

        await tester.tap(defaultChip);
        await tester.pump();
        expect(hapticCalls, isNotEmpty);
        expect(tester.widget<ChoiceChip>(defaultChip).selected, isTrue);
        expect(
          find.descendant(of: defaultChip, matching: find.text('Oldest ↑')),
          findsOneWidget,
        );

        // Tapping Oldest ↑ flips back to Newest ↓ (null).
        await tester.tap(defaultChip);
        await tester.pump();
        expect(
          find.descendant(of: defaultChip, matching: find.text('Newest ↓')),
          findsOneWidget,
        );

        // Tap Score ↓ -> selects descending; tap again -> flips to Score ↑; tap again -> Score ↓.
        final scoreChip = find.byKey(const ValueKey('filter_order_score'));
        await tester.tap(scoreChip);
        await tester.pump();
        expect(tester.widget<ChoiceChip>(scoreChip).selected, isTrue);
        expect(tester.widget<ChoiceChip>(defaultChip).selected, isFalse);
        expect(
          find.descendant(of: scoreChip, matching: find.text('Score ↓')),
          findsOneWidget,
        );

        final hapticsBeforeFlip = hapticCalls.length;
        await tester.tap(scoreChip);
        await tester.pump();
        expect(hapticCalls.length, greaterThan(hapticsBeforeFlip));
        expect(tester.widget<ChoiceChip>(scoreChip).selected, isTrue);
        expect(
          find.descendant(of: scoreChip, matching: find.text('Score ↑')),
          findsOneWidget,
        );

        // Switching to Favorites resets Score's label back to Score ↓.
        final favChip = find.byKey(const ValueKey('filter_order_favcount'));
        await tester.tap(favChip);
        await tester.pump();
        expect(tester.widget<ChoiceChip>(favChip).selected, isTrue);
        expect(tester.widget<ChoiceChip>(scoreChip).selected, isFalse);
        expect(
          find.descendant(of: scoreChip, matching: find.text('Score ↓')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: favChip, matching: find.text('Favorites ↓')),
          findsOneWidget,
        );

        // Second tap on Favorites flips to Favorites ↑ (favcount_asc).
        await tester.tap(favChip);
        await tester.pump();
        expect(
          find.descendant(of: favChip, matching: find.text('Favorites ↑')),
          findsOneWidget,
        );

        // Apply emits favcount_asc.
        await tester.tap(find.text('Apply'));
        await tester.pumpAndSettle();
        expect(applied?.order, 'favcount_asc');
      },
    );

    testWidgets(
      'non-reversible quick sort Hot toggles on and clears back to default on second tap',
      (tester) async {
        SearchFilters? applied;
        await openSheet(
          tester,
          initialFilters: const SearchFilters(),
          onResult: (result) => applied = result,
        );

        final hotChip = find.byKey(const ValueKey('filter_order_hot'));
        final defaultChip = find.byKey(const ValueKey('filter_order_default'));

        await tester.tap(hotChip);
        await tester.pump();
        expect(tester.widget<ChoiceChip>(hotChip).selected, isTrue);
        expect(tester.widget<ChoiceChip>(defaultChip).selected, isFalse);

        await tester.tap(hotChip);
        await tester.pump();
        expect(tester.widget<ChoiceChip>(hotChip).selected, isFalse);
        expect(tester.widget<ChoiceChip>(defaultChip).selected, isTrue);

        await tester.tap(find.text('Apply'));
        await tester.pumpAndSettle();
        expect(applied?.order, isNull);
      },
    );

    testWidgets(
      'ascending quick sorts (score_asc, favcount_asc, id_asc, legacy id) stay on quick row without expanding More…',
      (tester) async {
        final cases = <(String, String, String)>[
          ('score_asc', 'filter_order_score', 'Score ↑'),
          ('favcount_asc', 'filter_order_favcount', 'Favorites ↑'),
          ('id_asc', 'filter_order_default', 'Oldest ↑'),
          ('id', 'filter_order_default', 'Oldest ↑'),
        ];

        for (final (order, keyName, expectedLabel) in cases) {
          await openSheet(
            tester,
            initialFilters: SearchFilters(order: order),
            onResult: (_) {},
          );

          final chip = find.byKey(ValueKey(keyName));
          expect(chip, findsOneWidget, reason: 'quick chip missing for $order');
          expect(tester.widget<ChoiceChip>(chip).selected, isTrue);
          expect(
            find.descendant(of: chip, matching: find.text(expectedLabel)),
            findsOneWidget,
          );
          // More… stays collapsed (extended options hidden).
          expect(find.text('More…'), findsOneWidget);
          expect(find.text('Recently updated'), findsNothing);
          expect(find.byKey(const ValueKey('filter_order_duration')), findsNothing);

          await tester.tap(find.byTooltip('Close'));
          await tester.pumpAndSettle();
        }
      },
    );

    testWidgets(
      'More… reveals extended single-chip toggleable sorts with zero duplicate ascending chips',
      (tester) async {
        SearchFilters? applied;
        await openSheet(
          tester,
          initialFilters: const SearchFilters(),
          onResult: (result) => applied = result,
        );

        await tester.tap(find.byKey(const ValueKey('filter_order_toggle_more')));
        await tester.pumpAndSettle();

        expect(find.text('Less'), findsOneWidget);
        expect(find.text('Recently updated'), findsOneWidget);

        // No duplicate separate ascending chips exist.
        for (final oldKey in const [
          'filter_order_score_asc',
          'filter_order_favcount_asc',
          'filter_order_comment_count_asc',
          'filter_order_comment_asc',
          'filter_order_duration_asc',
          'filter_order_filesize_asc',
          'filter_order_mpixels_asc',
          'filter_order_portrait',
          'filter_order_id',
        ]) {
          expect(find.byKey(ValueKey(oldKey)), findsNothing);
        }

        // Toggle each extended reversible sort descending -> ascending.
        final extendedPairs = <(String, String, String)>[
          ('filter_order_comment_count', 'Comments ↓', 'Comments ↑'),
          ('filter_order_comment', 'Comment date ↓', 'Comment date ↑'),
          ('filter_order_duration', 'Duration ↓', 'Duration ↑'),
          ('filter_order_filesize', 'File size ↓', 'File size ↑'),
          ('filter_order_mpixels', 'Resolution ↓', 'Resolution ↑'),
          ('filter_order_landscape', 'Landscape ↓', 'Portrait ↑'),
        ];

        for (final (keyName, descLabel, ascLabel) in extendedPairs) {
          final chip = find.byKey(ValueKey(keyName));
          await tester.ensureVisible(chip);
          await tester.tap(chip);
          await tester.pump();
          expect(tester.widget<ChoiceChip>(chip).selected, isTrue);
          expect(
            find.descendant(of: chip, matching: find.text(descLabel)),
            findsOneWidget,
          );

          await tester.tap(chip);
          await tester.pump();
          expect(tester.widget<ChoiceChip>(chip).selected, isTrue);
          expect(
            find.descendant(of: chip, matching: find.text(ascLabel)),
            findsOneWidget,
          );
        }

        await tester.tap(find.text('Apply'));
        await tester.pumpAndSettle();
        expect(applied?.order, 'portrait');
      },
    );

    testWidgets(
      'opening with an extended ascending sort auto-expands More… and highlights that chip',
      (tester) async {
        await openSheet(
          tester,
          initialFilters: const SearchFilters(order: 'duration_asc'),
          onResult: (_) {},
        );

        final durationChip = find.byKey(const ValueKey('filter_order_duration'));
        expect(durationChip, findsOneWidget);
        expect(tester.widget<ChoiceChip>(durationChip).selected, isTrue);
        expect(
          find.descendant(of: durationChip, matching: find.text('Duration ↑')),
          findsOneWidget,
        );
        expect(find.text('Less'), findsOneWidget);
      },
    );

    testWidgets(
      'multi-condition matrix: Light/Dark/AMOLED x 320dp @ 2.0x text scale renders compact and expanded sorts with zero overflow',
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final themes = <(String, ThemeData)>[
          ('light', buildAppTheme(brightness: Brightness.light)),
          ('dark', buildAppTheme(brightness: Brightness.dark)),
          (
            'amoled',
            buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
          ),
        ];

        for (final (label, theme) in themes) {
          await openSheet(
            tester,
            initialFilters: const SearchFilters(order: 'score_asc'),
            onResult: (_) {},
            theme: theme,
            mediaQuery: const MediaQueryData(
              size: Size(320, 568),
              padding: EdgeInsets.fromLTRB(12, 36, 12, 24),
              textScaler: TextScaler.linear(2.0),
            ),
          );

          expect(
            tester.takeException(),
            isNull,
            reason: 'compact FiltersSheet ($label) overflow at 320x568 @ 2.0x',
          );
          expect(
            find.byKey(const ValueKey('filter_order_toggle_hint')),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: find.byKey(const ValueKey('filter_order_score')),
              matching: find.text('Score ↑'),
            ),
            findsOneWidget,
          );

          // Expand More… and verify zero overflow at 320dp @ 2.0x as well.
          final moreChip = find.byKey(
            const ValueKey('filter_order_toggle_more'),
          );
          await tester.ensureVisible(moreChip);
          await tester.tap(moreChip);
          await tester.pumpAndSettle();

          expect(
            tester.takeException(),
            isNull,
            reason:
                'expanded Sort Order ($label) overflow at 320x568 @ 2.0x',
          );
          expect(find.byKey(const ValueKey('filter_order_landscape')), findsOneWidget);

          await tester.tap(find.byTooltip('Close'));
          await tester.pumpAndSettle();
        }
      },
    );
  });
}
