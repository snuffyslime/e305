import 'package:e305/data/navigation/app_sections.dart';
import 'package:e305/ui/keyboard/app_keyboard_shortcuts.dart';
import 'package:e305/ui/listings/listing_scaffold_widgets.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/bottom_chrome.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _pressCombo(
  WidgetTester tester,
  List<LogicalKeyboardKey> modifiers,
  LogicalKeyboardKey key, {
  String? character,
}) async {
  for (final mod in modifiers) {
    await tester.sendKeyDownEvent(mod);
  }
  await tester.sendKeyDownEvent(key, character: character);
  await tester.sendKeyUpEvent(key);
  for (final mod in modifiers.reversed) {
    await tester.sendKeyUpEvent(mod);
  }
  await tester.pump();
}

void main() {
  group('ListingBottomSearchDock & ListingTopFilterBar keyboard shortcuts', () {
    testWidgets(
      'supports type-to-search, Ctrl+L select-all, Ctrl+Shift+X clear, Esc unfocus, and preserves Ctrl+Backspace',
      (tester) async {
        final controller = TextEditingController();
        final searchFocusNode = FocusNode();
        final otherController = TextEditingController();
        final otherFocusNode = FocusNode();
        addTearDown(() {
          controller.dispose();
          searchFocusNode.dispose();
          otherController.dispose();
          otherFocusNode.dispose();
        });

        final changes = <String>[];
        final submits = <String>[];
        var clears = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(
              brightness: Brightness.dark,
            ).copyWith(platform: TargetPlatform.linux),
            home: Scaffold(
              body: Column(
                children: [
                  TextField(
                    key: const ValueKey('other_input'),
                    controller: otherController,
                    focusNode: otherFocusNode,
                  ),
                  const Spacer(),
                  ListingBottomSearchDock(
                    controller: controller,
                    focusNode: searchFocusNode,
                    hintText: 'Search pools…',
                    onChanged: changes.add,
                    onSubmitted: submits.add,
                    onClear: () => clears++,
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(searchFocusNode.hasFocus, isFalse);

        // 1. Type-to-search: typing 'f' focuses the search bar and inserts 'f'.
        await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
        await tester.pump();
        expect(searchFocusNode.hasFocus, isTrue);
        expect(controller.text, 'f');
        expect(changes, ['f']);

        // 2. Esc unfocuses search bar.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(searchFocusNode.hasFocus, isFalse);

        // 3. Ctrl+L focuses search bar and selects all text.
        controller.text = 'blue wolf';
        await tester.pump();
        await _pressCombo(
          tester,
          [LogicalKeyboardKey.controlLeft],
          LogicalKeyboardKey.keyL,
        );
        expect(searchFocusNode.hasFocus, isTrue);
        expect(controller.selection.baseOffset, 0);
        expect(controller.selection.extentOffset, 'blue wolf'.length);

        // 4. Ctrl+Backspace must NOT be hijacked into full-query clear.
        controller.selection = TextSelection.collapsed(
          offset: controller.text.length,
        );
        await _pressCombo(
          tester,
          [LogicalKeyboardKey.controlLeft],
          LogicalKeyboardKey.backspace,
        );
        expect(clears, 0);

        // 5. Ctrl+Shift+X clears entire search query via onClear.
        controller.text = 'blue wolf';
        await _pressCombo(
          tester,
          [LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.shiftLeft],
          LogicalKeyboardKey.keyX,
        );
        expect(controller.text, isEmpty);
        expect(clears, 1);

        // 6. Typing inside another TextField must NOT trigger type-to-search.
        otherFocusNode.requestFocus();
        await tester.pump();
        expect(otherFocusNode.hasFocus, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
        await tester.pump();
        expect(searchFocusNode.hasFocus, isFalse);
        expect(controller.text, isEmpty);
        expect(submits, isEmpty);
      },
    );

    testWidgets(
      'handles Ctrl+F top filters, Ctrl+R/F5 refresh, Ctrl+N create, Ctrl+G jump, PageUp/PageDown & Alt+Arrows, and Ctrl+B drawer',
      (tester) async {
        final controller = TextEditingController();
        addTearDown(controller.dispose);

        var refreshes = 0;
        var creates = 0;
        var prevPages = 0;
        var nextPages = 0;
        var jumpedPage = 0;
        var drawerOpens = 0;
        var activeFilter = 'all';

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(
              brightness: Brightness.dark,
            ).copyWith(platform: TargetPlatform.linux),
            home: AppDrawerOpenerScope(
              onOpenDrawer: () => drawerOpens++,
              child: Scaffold(
                body: StatefulBuilder(
                  builder: (context, setState) => Column(
                    children: [
                      ListingTopFilterBar(
                        child: ListingFilterChipStrip<String>(
                          selectedValue: activeFilter,
                          onSelected: (next) =>
                              setState(() => activeFilter = next),
                          options: const [
                            ListingFilterOption(
                              value: 'all',
                              label: 'All',
                              chipKey: ValueKey('filter_chip_all'),
                            ),
                            ListingFilterOption(
                              value: 'series',
                              label: 'Series',
                              chipKey: ValueKey('filter_chip_series'),
                            ),
                          ],
                        ),
                      ),
                      const Spacer(),
                      ListingBottomSearchDock(
                        controller: controller,
                        hintText: 'Search pools…',
                        onSubmitted: (_) {},
                        pager: ListingPagerBar(
                          page: 3,
                          canGoPrevious: true,
                          canGoNext: true,
                          onPrevious: () => prevPages++,
                          onNext: () => nextPages++,
                          onJumpToPage: (target) => jumpedPage = target,
                        ),
                        trailingActions: [
                          IconButton(
                            tooltip: 'Refresh',
                            onPressed: () => refreshes++,
                            icon: const Icon(Icons.refresh_rounded),
                          ),
                        ],
                        createButton: ListingCreateButton(
                          label: 'New pool',
                          onPressed: () => creates++,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Ctrl+F focuses the first chip in ListingTopFilterBar.
        await _pressCombo(
          tester,
          [LogicalKeyboardKey.controlLeft],
          LogicalKeyboardKey.keyF,
        );
        final firstChipContext = tester.element(
          find.byKey(const ValueKey('filter_chip_all')),
        );
        expect(Focus.of(firstChipContext).hasFocus, isTrue);

        // Ctrl+R and F5 refresh.
        await _pressCombo(
          tester,
          [LogicalKeyboardKey.controlLeft],
          LogicalKeyboardKey.keyR,
        );
        expect(refreshes, 1);

        await tester.sendKeyEvent(LogicalKeyboardKey.f5);
        await tester.pump();
        expect(refreshes, 2);

        // Ctrl+N triggers ListingCreateButton.
        await _pressCombo(
          tester,
          [LogicalKeyboardKey.controlLeft],
          LogicalKeyboardKey.keyN,
        );
        expect(creates, 1);

        // PageUp / Alt+Left -> previous page; PageDown / Alt+Right -> next page.
        await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
        await tester.pump();
        expect(prevPages, 1);

        await _pressCombo(
          tester,
          [LogicalKeyboardKey.altLeft],
          LogicalKeyboardKey.arrowLeft,
        );
        expect(prevPages, 2);

        await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
        await tester.pump();
        expect(nextPages, 1);

        await _pressCombo(
          tester,
          [LogicalKeyboardKey.altLeft],
          LogicalKeyboardKey.arrowRight,
        );
        expect(nextPages, 2);

        // Ctrl+B opens navigation drawer.
        await _pressCombo(
          tester,
          [LogicalKeyboardKey.controlLeft],
          LogicalKeyboardKey.keyB,
        );
        expect(drawerOpens, 1);

        // Ctrl+G opens Jump to Page dialog and submits target page.
        await _pressCombo(
          tester,
          [LogicalKeyboardKey.controlLeft],
          LogicalKeyboardKey.keyG,
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('listing_jump_to_page_input')), findsOneWidget);

        await tester.enterText(
          find.byKey(const ValueKey('listing_jump_to_page_input')),
          '12',
        );
        await tester.tap(find.byKey(const ValueKey('listing_jump_to_page_confirm')));
        await tester.pumpAndSettle();
        expect(jumpedPage, 12);
      },
    );

    testWidgets(
      'delegates Ctrl+K, Ctrl+1..9, Ctrl+,, F1, Ctrl+/, and ? via AppCommandPaletteScope and guards ? inside text input',
      (tester) async {
        final controller = TextEditingController();
        final searchFocusNode = FocusNode();
        addTearDown(() {
          controller.dispose();
          searchFocusNode.dispose();
        });

        var paletteOpens = 0;
        var guideOpens = 0;
        var settingsOpens = 0;
        final jumpedSections = <AppSectionId>[];

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(
              brightness: Brightness.dark,
            ).copyWith(platform: TargetPlatform.linux),
            home: AppCommandPaletteScope(
              onOpenCommandPalette: () => paletteOpens++,
              onOpenShortcutsGuide: () => guideOpens++,
              onOpenSettings: () => settingsOpens++,
              onJumpToSection: jumpedSections.add,
              child: Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: ListingBottomSearchDock(
                    controller: controller,
                    focusNode: searchFocusNode,
                    hintText: 'Search tags…',
                    onSubmitted: (_) {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Ctrl+K -> Command Palette.
        await _pressCombo(
          tester,
          [LogicalKeyboardKey.controlLeft],
          LogicalKeyboardKey.keyK,
        );
        expect(paletteOpens, 1);

        // Ctrl+, -> Settings.
        await _pressCombo(
          tester,
          [LogicalKeyboardKey.controlLeft],
          LogicalKeyboardKey.comma,
        );
        expect(settingsOpens, 1);

        // Ctrl+1..9 -> 9 canonical sections.
        const digitKeys = [
          LogicalKeyboardKey.digit1,
          LogicalKeyboardKey.digit2,
          LogicalKeyboardKey.digit3,
          LogicalKeyboardKey.digit4,
          LogicalKeyboardKey.digit5,
          LogicalKeyboardKey.digit6,
          LogicalKeyboardKey.digit7,
          LogicalKeyboardKey.digit8,
          LogicalKeyboardKey.digit9,
        ];
        for (final key in digitKeys) {
          await _pressCombo(tester, [LogicalKeyboardKey.controlLeft], key);
        }
        expect(jumpedSections, const [
          AppSectionId.search,
          AppSectionId.feed,
          AppSectionId.hot,
          AppSectionId.favorites,
          AppSectionId.followedTags,
          AppSectionId.history,
          AppSectionId.pools,
          AppSectionId.sets,
          AppSectionId.forums,
        ]);

        // F1, Ctrl+/, and ? outside text inputs -> Shortcuts Guide.
        await tester.sendKeyEvent(LogicalKeyboardKey.f1);
        await tester.pump();
        expect(guideOpens, 1);

        await _pressCombo(
          tester,
          [LogicalKeyboardKey.controlLeft],
          LogicalKeyboardKey.slash,
        );
        expect(guideOpens, 2);

        await _pressCombo(
          tester,
          [LogicalKeyboardKey.shiftLeft],
          LogicalKeyboardKey.slash,
          character: '?',
        );
        expect(guideOpens, 3);

        // Focusing search bar blocks bare '?' from opening the guide.
        searchFocusNode.requestFocus();
        await tester.pump();
        await _pressCombo(
          tester,
          [LogicalKeyboardKey.shiftLeft],
          LogicalKeyboardKey.slash,
          character: '?',
        );
        expect(guideOpens, 3);
      },
    );

    testWidgets(
      'F1 falls back to opening KeyboardShortcutsGuideSheet when no AppCommandPaletteScope is present',
      (tester) async {
        final controller = TextEditingController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(
              brightness: Brightness.dark,
            ).copyWith(platform: TargetPlatform.linux),
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: ListingBottomSearchDock(
                  controller: controller,
                  hintText: 'Search…',
                  onSubmitted: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.sendKeyEvent(LogicalKeyboardKey.f1);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('keyboard_shortcuts_guide_sheet')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'ListingFloatingBottomActions handles refresh, create, pager, drawer, and palette shortcuts and respects route scope',
      (tester) async {
        var refreshes = 0;
        var creates = 0;
        var prevPages = 0;
        var nextPages = 0;
        var jumpTaps = 0;
        var drawerOpens = 0;
        var paletteOpens = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(
              brightness: Brightness.dark,
            ).copyWith(platform: TargetPlatform.linux),
            home: AppCommandPaletteScope(
              onOpenCommandPalette: () => paletteOpens++,
              onOpenShortcutsGuide: () {},
              child: AppDrawerOpenerScope(
                onOpenDrawer: () => drawerOpens++,
                child: Builder(
                  builder: (context) => Scaffold(
                    body: Column(
                      children: [
                        FilledButton(
                          key: const ValueKey('push_child_route'),
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => const Scaffold(
                                  body: Center(child: Text('Child route')),
                                ),
                              ),
                            );
                          },
                          child: const Text('Push'),
                        ),
                        const Spacer(),
                        ListingFloatingBottomActions(
                          pager: AppPagerPill(
                            page: 2,
                            canGoPrevious: true,
                            canGoNext: true,
                            onPrevious: () => prevPages++,
                            onNext: () => nextPages++,
                            onTapPage: () => jumpTaps++,
                          ),
                          actions: [
                            IconButton(
                              tooltip: 'Refresh',
                              onPressed: () => refreshes++,
                              icon: const Icon(Icons.refresh_rounded),
                            ),
                          ],
                          createButton: ListingCreateButton(
                            label: 'New ticket',
                            onPressed: () => creates++,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await _pressCombo(
          tester,
          [LogicalKeyboardKey.controlLeft],
          LogicalKeyboardKey.keyR,
        );
        await _pressCombo(
          tester,
          [LogicalKeyboardKey.controlLeft],
          LogicalKeyboardKey.keyN,
        );
        await _pressCombo(
          tester,
          [LogicalKeyboardKey.controlLeft],
          LogicalKeyboardKey.keyG,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
        await tester.pump();
        await _pressCombo(
          tester,
          [LogicalKeyboardKey.controlLeft],
          LogicalKeyboardKey.keyB,
        );
        await _pressCombo(
          tester,
          [LogicalKeyboardKey.controlLeft],
          LogicalKeyboardKey.keyK,
        );

        expect(refreshes, 1);
        expect(creates, 1);
        expect(jumpTaps, 1);
        expect(prevPages, 1);
        expect(nextPages, 1);
        expect(drawerOpens, 1);
        expect(paletteOpens, 1);

        // Push a child route -> inactive underlying route must NOT react to shortcuts.
        await tester.tap(find.byKey(const ValueKey('push_child_route')));
        await tester.pumpAndSettle();
        expect(find.text('Child route'), findsOneWidget);

        await _pressCombo(
          tester,
          [LogicalKeyboardKey.controlLeft],
          LogicalKeyboardKey.keyR,
        );
        await _pressCombo(
          tester,
          [LogicalKeyboardKey.controlLeft],
          LogicalKeyboardKey.keyK,
        );
        expect(refreshes, 1);
        expect(paletteOpens, 1);
      },
    );

    testWidgets(
      'uses Cmd (Meta) primary modifier on macOS across listing chrome shortcuts',
      (tester) async {
        final controller = TextEditingController(text: 'fox');
        final searchFocusNode = FocusNode();
        addTearDown(() {
          controller.dispose();
          searchFocusNode.dispose();
        });

        var refreshes = 0;
        var paletteOpens = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(
              brightness: Brightness.dark,
            ).copyWith(platform: TargetPlatform.macOS),
            home: AppCommandPaletteScope(
              onOpenCommandPalette: () => paletteOpens++,
              onOpenShortcutsGuide: () {},
              child: Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: ListingBottomSearchDock(
                    controller: controller,
                    focusNode: searchFocusNode,
                    hintText: 'Search…',
                    onSubmitted: (_) {},
                    trailingActions: [
                      IconButton(
                        tooltip: 'Refresh',
                        onPressed: () => refreshes++,
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Cmd+L focuses & selects all.
        await _pressCombo(
          tester,
          [LogicalKeyboardKey.metaLeft],
          LogicalKeyboardKey.keyL,
        );
        expect(searchFocusNode.hasFocus, isTrue);
        expect(controller.selection.baseOffset, 0);
        expect(controller.selection.extentOffset, 3);

        // Cmd+R refreshes; Cmd+K opens palette.
        await _pressCombo(
          tester,
          [LogicalKeyboardKey.metaLeft],
          LogicalKeyboardKey.keyR,
        );
        await _pressCombo(
          tester,
          [LogicalKeyboardKey.metaLeft],
          LogicalKeyboardKey.keyK,
        );
        expect(refreshes, 1);
        expect(paletteOpens, 1);
      },
    );
  });
}
