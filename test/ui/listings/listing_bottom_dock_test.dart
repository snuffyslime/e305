import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/ui/listings/listing_scaffold_widgets.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/bottom_chrome.dart';
import 'package:e305/ui/widgets/expressive_ui.dart';
import 'package:e305/ui/widgets/glow_shimmer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _wrap(
  Widget child, {
  Size? size,
  TargetPlatform platform = TargetPlatform.linux,
}) {
  final body = size == null
      ? child
      : Center(
          child: SizedBox(width: size.width, height: size.height, child: child),
        );
  return MaterialApp(
    theme: ThemeData(useMaterial3: true, platform: platform),
    home: Scaffold(body: body),
  );
}

void main() {
  group('ListingPagerBar', () {
    testWidgets('taps previous and next arrows respecting enabled flags', (
      tester,
    ) async {
      var prevCount = 0;
      var nextCount = 0;

      await tester.pumpWidget(
        _wrap(
          ListingPagerBar(
            page: 2,
            canGoPrevious: true,
            canGoNext: true,
            onPrevious: () => prevCount++,
            onNext: () => nextCount++,
          ),
        ),
      );

      expect(find.text('Page 2'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('listing_pager_prev')));
      await tester.tap(find.byKey(const ValueKey('listing_pager_next')));
      await tester.pump();

      expect(prevCount, 1);
      expect(nextCount, 1);

      // Disabled boundaries do not trigger callbacks.
      await tester.pumpWidget(
        _wrap(
          ListingPagerBar(
            page: 1,
            canGoPrevious: false,
            canGoNext: false,
            onPrevious: () => prevCount++,
            onNext: () => nextCount++,
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey('listing_pager_prev')));
      await tester.tap(find.byKey(const ValueKey('listing_pager_next')));
      await tester.pump();

      expect(prevCount, 1);
      expect(nextCount, 1);
    });

    testWidgets(
      'swiping right-to-left calls onNext and left-to-right calls onPrevious',
      (tester) async {
        var prevCount = 0;
        var nextCount = 0;

        await tester.pumpWidget(
          _wrap(
            Center(
              child: ListingPagerBar(
                page: 3,
                canGoPrevious: true,
                canGoNext: true,
                onPrevious: () => prevCount++,
                onNext: () => nextCount++,
              ),
            ),
          ),
        );

        final pill = find.byKey(const ValueKey('listing_pager_pill'));
        // Swipe right-to-left -> next page.
        await tester.drag(pill, const Offset(-40, 0));
        await tester.pumpAndSettle();
        expect(nextCount, 1);
        expect(prevCount, 0);

        // Swipe left-to-right -> previous page.
        await tester.drag(pill, const Offset(40, 0));
        await tester.pumpAndSettle();
        expect(prevCount, 1);
        expect(nextCount, 1);
      },
    );

    testWidgets('swipes do nothing when direction is disabled', (tester) async {
      var prevCount = 0;
      var nextCount = 0;

      await tester.pumpWidget(
        _wrap(
          Center(
            child: ListingPagerBar(
              page: 1,
              canGoPrevious: false,
              canGoNext: false,
              onPrevious: () => prevCount++,
              onNext: () => nextCount++,
            ),
          ),
        ),
      );

      final pill = find.byKey(const ValueKey('listing_pager_pill'));
      await tester.drag(pill, const Offset(-40, 0));
      await tester.pumpAndSettle();
      await tester.drag(pill, const Offset(40, 0));
      await tester.pumpAndSettle();

      expect(prevCount, 0);
      expect(nextCount, 0);
    });

    testWidgets(
      'tapping Page N opens Jump to page dialog and validates input',
      (tester) async {
        int? jumpedPage;

        await tester.pumpWidget(
          _wrap(
            Center(
              child: ListingPagerBar(
                page: 4,
                canGoPrevious: true,
                canGoNext: true,
                onPrevious: () {},
                onNext: () {},
                maxPage: 50,
                onJumpToPage: (p) => jumpedPage = p,
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const ValueKey('listing_pager_indicator')));
        await tester.pumpAndSettle();

        expect(find.text('Jump to page'), findsOneWidget);

        // Out-of-range page shows validation error and keeps dialog open.
        await tester.enterText(
          find.byKey(const ValueKey('listing_jump_to_page_input')),
          '999',
        );
        await tester.tap(
          find.byKey(const ValueKey('listing_jump_to_page_confirm')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Enter a page between 1 and 50.'), findsOneWidget);
        expect(jumpedPage, isNull);

        // Valid page closes dialog and invokes callback.
        await tester.enterText(
          find.byKey(const ValueKey('listing_jump_to_page_input')),
          '17',
        );
        await tester.tap(
          find.byKey(const ValueKey('listing_jump_to_page_confirm')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Jump to page'), findsNothing);
        expect(jumpedPage, 17);
      },
    );

    testWidgets('omits inline spinner while loading and ignores jump taps', (
      tester,
    ) async {
      var jumped = false;

      await tester.pumpWidget(
        _wrap(
          Center(
            child: ListingPagerBar(
              page: 2,
              canGoPrevious: true,
              canGoNext: true,
              isLoading: true,
              floating: false,
              onPrevious: () {},
              onNext: () {},
              onJumpToPage: (_) => jumped = true,
            ),
          ),
        ),
      );

      expect(find.byType(CircularProgressIndicator), findsNothing);

      await tester.tap(find.byKey(const ValueKey('listing_pager_indicator')));
      await tester.pump();
      expect(find.text('Jump to page'), findsNothing);
      expect(jumped, isFalse);
    });
  });

  group('ListingCreateButton', () {
    testWidgets(
      'renders circular + addition button with tooltip and semantics',
      (tester) async {
        var tapped = false;

        await tester.pumpWidget(
          _wrap(
            Center(
              child: ListingCreateButton(
                label: 'New Proposal',
                onPressed: () => tapped = true,
              ),
            ),
            platform: TargetPlatform.android,
          ),
        );

        final buttonFinder = find.byType(ListingCreateButton);
        expect(
          find.descendant(
            of: buttonFinder,
            matching: find.byIcon(Icons.control_point_rounded),
          ),
          findsOneWidget,
        );
        expect(find.byTooltip('New Proposal'), findsOneWidget);
        expect(
          find.descendant(of: buttonFinder, matching: find.byType(IconButton)),
          findsOneWidget,
        );

        await tester.tap(buttonFinder);
        await tester.pump();
        expect(tapped, isTrue);
      },
    );

    testWidgets(
      'renders disabled circular + button without invoking callback',
      (tester) async {
        await tester.pumpWidget(
          _wrap(
            const Center(
              child: ListingCreateButton(label: 'New Pool', onPressed: null),
            ),
            platform: TargetPlatform.android,
          ),
        );

        expect(find.byTooltip('New Pool'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(ListingCreateButton),
            matching: find.byIcon(Icons.control_point_rounded),
          ),
          findsOneWidget,
        );
      },
    );
  });

  group('ListingBottomSearchDock', () {
    testWidgets(
      'places circular create button inside SearchBar left of Refresh (and rightmost when no Refresh exists)',
      (tester) async {
        final controller = TextEditingController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _wrap(
            Stack(
              children: [
                const SizedBox.expand(),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: ListingBottomSearchDock(
                    controller: controller,
                    hintText: 'Search proposals…',
                    onSubmitted: (_) {},
                    pager: ListingPagerBar(
                      page: 12,
                      canGoPrevious: true,
                      canGoNext: true,
                      onPrevious: () {},
                      onNext: () {},
                    ),
                    createButton: ListingCreateButton(
                      label: 'New Proposal',
                      onPressed: () {},
                    ),
                    trailingActions: [
                      IconButton(
                        key: const ValueKey('test_sort_btn'),
                        tooltip: 'Sort',
                        onPressed: () {},
                        icon: const Icon(Icons.sort_rounded),
                      ),
                      IconButton(
                        key: const ValueKey('test_refresh_btn'),
                        tooltip: 'Refresh',
                        onPressed: () {},
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                    ],
                    filterStrip: SizedBox(
                      key: const ValueKey('test_filter_strip'),
                      height: 36,
                      child: Row(
                        children: [
                          FilterChip(
                            label: const Text('All'),
                            selected: true,
                            onSelected: (_) {},
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            size: const Size(360, 640),
          ),
        );

        final pagerRect = tester.getRect(find.byType(ListingPagerBar));
        final createRect = tester.getRect(find.byType(ListingCreateButton));
        final sortRect = tester.getRect(
          find.byKey(const ValueKey('test_sort_btn')),
        );
        final refreshRect = tester.getRect(
          find.byKey(const ValueKey('test_refresh_btn')),
        );
        final filterRect = tester.getRect(
          find.byKey(const ValueKey('test_filter_strip')),
        );
        final searchBarRect = tester.getRect(find.byType(SearchBar));

        // Vertical order: pager above filterStrip above SearchBar.
        expect(pagerRect.bottom, lessThanOrEqualTo(filterRect.top));
        expect(filterRect.bottom, lessThanOrEqualTo(searchBarRect.top));

        // Create + Sort + Refresh live in the horizontal action pill above the
        // SearchBar (sharing a row with the pager); SearchBar only has Menu & Send.
        final actionsPillRect = tester.getRect(
          find.byKey(const ValueKey('listing_search_actions_pill')),
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('listing_search_actions_pill')),
            matching: find.byType(ListingCreateButton),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(SearchBar),
            matching: find.byType(ListingCreateButton),
          ),
          findsNothing,
        );
        expect(actionsPillRect.bottom, lessThanOrEqualTo(searchBarRect.top));
        expect(createRect.top, greaterThanOrEqualTo(actionsPillRect.top));
        expect(createRect.bottom, lessThanOrEqualTo(actionsPillRect.bottom));
        expect(sortRect.center.dx, lessThan(createRect.center.dx));
        expect(
          (sortRect.center.dy - createRect.center.dy).abs(),
          lessThanOrEqualTo(0.5),
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('listing_search_actions_pill')),
            matching: find.byKey(const ValueKey('test_refresh_btn')),
          ),
          findsOneWidget,
        );
        expect(createRect.center.dx, lessThan(refreshRect.center.dx));
        expect(refreshRect.top, greaterThanOrEqualTo(actionsPillRect.top));
        expect(refreshRect.bottom, lessThanOrEqualTo(actionsPillRect.bottom));

        // Without a Refresh button, create button still sits rightmost in the pill.
        await tester.pumpWidget(
          _wrap(
            Stack(
              children: [
                const SizedBox.expand(),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: ListingBottomSearchDock(
                    controller: controller,
                    hintText: 'Search proposals…',
                    onSubmitted: (_) {},
                    createButton: ListingCreateButton(
                      label: 'New Proposal',
                      onPressed: () {},
                    ),
                    trailingActions: [
                      IconButton(
                        key: const ValueKey('test_sort_btn_no_refresh'),
                        tooltip: 'Sort',
                        onPressed: () {},
                        icon: const Icon(Icons.sort_rounded),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            size: const Size(360, 640),
          ),
        );

        final sortOnlyRect = tester.getRect(
          find.byKey(const ValueKey('test_sort_btn_no_refresh')),
        );
        final rightmostCreateRect = tester.getRect(
          find.byType(ListingCreateButton),
        );
        expect(sortOnlyRect.center.dx, lessThan(rightmostCreateRect.center.dx));
        expect(
          (sortOnlyRect.center.dy - rightmostCreateRect.center.dy).abs(),
          lessThanOrEqualTo(0.5),
        );
      },
    );

    testWidgets(
      'reacts to controller text for clear button and invokes trailing actions',
      (tester) async {
        final controller = TextEditingController();
        addTearDown(controller.dispose);

        final changed = <String>[];
        final submitted = <String>[];
        var sortTapped = false;

        await tester.pumpWidget(
          _wrap(
            Align(
              alignment: Alignment.bottomCenter,
              child: ListingBottomSearchDock(
                controller: controller,
                hintText: 'Filter tags…',
                onChanged: changed.add,
                onSubmitted: submitted.add,
                trailingActions: [
                  IconButton(
                    key: const ValueKey('sort_action'),
                    tooltip: 'Sort',
                    onPressed: () => sortTapped = true,
                    icon: const Icon(Icons.sort_rounded),
                  ),
                ],
              ),
            ),
            size: const Size(400, 640),
          ),
        );

        final clearFinder = find.byKey(
          const ValueKey('listing_search_clear_button'),
        );
        expect(clearFinder, findsNothing);

        // Programmatic or user input makes the Clear button appear reactively.
        await tester.enterText(find.byType(SearchBar), 'fox');
        await tester.pump();
        expect(clearFinder, findsOneWidget);
        expect(changed, ['fox']);

        // Tapping Clear empties controller and notifies onChanged + onSubmitted.
        await tester.tap(clearFinder);
        await tester.pump();
        expect(controller.text, isEmpty);
        expect(clearFinder, findsNothing);
        expect(changed.last, '');
        expect(submitted.last, '');

        // Trailing action lives in the action pill above the SearchBar and works.
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('listing_search_actions_pill')),
            matching: find.byKey(const ValueKey('sort_action')),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(SearchBar),
            matching: find.byKey(const ValueKey('sort_action')),
          ),
          findsNothing,
        );
        await tester.tap(find.byKey(const ValueKey('sort_action')));
        await tester.pump();
        expect(sortTapped, isTrue);
      },
    );

    testWidgets('swaps SearchBar for batchBar when batchBar is provided', (
      tester,
    ) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrap(
          Align(
            alignment: Alignment.bottomCenter,
            child: ListingBottomSearchDock(
              controller: controller,
              hintText: 'Search DMails…',
              onSubmitted: (_) {},
              batchBar: const Card(
                key: ValueKey('dmail_batch_bar'),
                child: Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('3 selected'),
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.byType(SearchBar), findsNothing);
      expect(find.byKey(const ValueKey('dmail_batch_bar')), findsOneWidget);
      expect(find.text('3 selected'), findsOneWidget);
    });

    testWidgets('supports non-floating mode in a Column', (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrap(
          Column(
            children: [
              const Expanded(child: SizedBox()),
              ListingBottomSearchDock(
                controller: controller,
                hintText: 'Search…',
                onSubmitted: (_) {},
                floating: false,
              ),
            ],
          ),
        ),
      );

      expect(find.byType(SearchBar), findsOneWidget);
    });
  });

  group('ListingFloatingBottomActions', () {
    testWidgets(
      'renders filterStrip above pager and bottom-right action pill + create button with zero overlap',
      (tester) async {
        var filterTapped = false;
        var createTapped = false;

        await tester.pumpWidget(
          _wrap(
            Stack(
              children: [
                const SizedBox.expand(),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: ListingFloatingBottomActions(
                    filterStrip: SizedBox(
                      key: const ValueKey('actions_filter_strip'),
                      height: 36,
                      child: Row(
                        children: [
                          FilterChip(
                            label: const Text('Pending'),
                            selected: true,
                            onSelected: (_) {},
                          ),
                        ],
                      ),
                    ),
                    pager: ListingPagerBar(
                      page: 2,
                      canGoPrevious: true,
                      canGoNext: true,
                      onPrevious: () {},
                      onNext: () {},
                    ),
                    actions: [
                      IconButton(
                        key: const ValueKey('filter_btn'),
                        tooltip: 'Filter',
                        onPressed: () => filterTapped = true,
                        icon: const Icon(Icons.filter_list_rounded),
                      ),
                    ],
                    createButton: ListingCreateButton(
                      label: 'New Ticket',
                      onPressed: () => createTapped = true,
                    ),
                  ),
                ),
              ],
            ),
            size: const Size(360, 640),
          ),
        );

        final filterStripRect = tester.getRect(
          find.byKey(const ValueKey('actions_filter_strip')),
        );
        final pagerRect = tester.getRect(find.byType(ListingPagerBar));
        final actionsPillRect = tester.getRect(
          find.byKey(const ValueKey('listing_floating_actions_pill')),
        );
        final filterRect = tester.getRect(
          find.byKey(const ValueKey('filter_btn')),
        );
        final createRect = tester.getRect(find.byType(ListingCreateButton));

        expect(filterStripRect.bottom, lessThanOrEqualTo(pagerRect.top));
        expect(pagerRect.right, lessThanOrEqualTo(actionsPillRect.left - 7.5));
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('listing_floating_actions_pill')),
            matching: find.byType(ListingCreateButton),
          ),
          findsOneWidget,
        );
        expect(filterRect.center.dx, lessThan(createRect.center.dx));
        expect(
          (filterRect.center.dy - createRect.center.dy).abs(),
          lessThanOrEqualTo(0.5),
        );

        await tester.tap(find.byKey(const ValueKey('filter_btn')));
        await tester.tap(find.byType(ListingCreateButton));
        await tester.pump();
        expect(filterTapped, isTrue);
        expect(createTapped, isTrue);
      },
    );

    testWidgets('returns empty shrink when no children are passed', (
      tester,
    ) async {
      await tester.pumpWidget(_wrap(const ListingFloatingBottomActions()));
      expect(
        find.byKey(const ValueKey('listing_floating_actions_pill')),
        findsNothing,
      );
      expect(find.byType(ListingPagerBar), findsNothing);
    });
  });

  group('Clearance constants and helper', () {
    test('provides sensible non-zero clearances', () {
      expect(kListingBottomSearchDockPadding, greaterThanOrEqualTo(150));
      expect(kListingBottomActionsPadding, greaterThanOrEqualTo(96));
      expect(
        listingBottomDockClearance(
          hasSearchBar: true,
          hasTopRow: true,
          hasFilterStrip: true,
        ),
        greaterThan(
          listingBottomDockClearance(
            hasSearchBar: true,
            hasTopRow: false,
            hasFilterStrip: false,
          ),
        ),
      );
      expect(
        listingBottomDockClearance(
          hasSearchBar: true,
          hasTopRow: true,
          textScale: 1.5,
        ),
        greaterThan(
          listingBottomDockClearance(
                hasSearchBar: true,
                hasTopRow: true,
                textScale: 1.0,
              ) +
              12,
        ),
      );
    });

    testWidgets(
      'listingBottomDockClearanceFor increases allowance when textScale > 1.0',
      (tester) async {
        late double scale1Clearance;
        late double scale15Clearance;

        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                padding: EdgeInsets.only(bottom: 34),
                textScaler: TextScaler.linear(1.0),
              ),
              child: Builder(
                builder: (context) {
                  scale1Clearance = listingBottomDockClearanceFor(context);
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                padding: EdgeInsets.only(bottom: 34),
                textScaler: TextScaler.linear(1.5),
              ),
              child: Builder(
                builder: (context) {
                  scale15Clearance = listingBottomDockClearanceFor(context);
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );

        expect(scale15Clearance, greaterThan(scale1Clearance + 12.0));
      },
    );
  });

  group('Narrow viewport and 2.0x text-scale remediation', () {
    testWidgets(
      'ListingPagerBar Page 99999 renders cleanly at 320x568 @ 2.0x in floating and non-floating modes and stacks cleanly in ListingFloatingBottomActions',
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        for (final floating in [true, false]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(
                useMaterial3: true,
                platform: TargetPlatform.linux,
              ),
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(320, 568),
                  padding: EdgeInsets.fromLTRB(20, 48, 20, 34),
                  textScaler: TextScaler.linear(2.0),
                ),
                child: Scaffold(
                  body: Align(
                    alignment: Alignment.bottomCenter,
                    child: SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: ListingPagerBar(
                          page: 99999,
                          maxPage: 100000,
                          canGoPrevious: true,
                          canGoNext: true,
                          floating: floating,
                          onPrevious: () {},
                          onNext: () {},
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          expect(tester.takeException(), isNull);
          expect(
            find.byKey(const ValueKey('listing_pager_pill')),
            findsOneWidget,
          );
        }

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              useMaterial3: true,
              platform: TargetPlatform.linux,
            ),
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                padding: EdgeInsets.fromLTRB(20, 48, 20, 34),
                textScaler: TextScaler.linear(2.0),
              ),
              child: Scaffold(
                body: Stack(
                  children: [
                    const SizedBox.expand(),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: ListingFloatingBottomActions(
                        pager: ListingPagerBar(
                          page: 99999,
                          maxPage: 100000,
                          canGoPrevious: true,
                          canGoNext: true,
                          onPrevious: () {},
                          onNext: () {},
                        ),
                        actions: [
                          IconButton(
                            key: const ValueKey('narrow_action_1'),
                            tooltip: 'Action 1',
                            onPressed: () {},
                            icon: const Icon(Icons.filter_list_rounded),
                          ),
                          IconButton(
                            key: const ValueKey('narrow_action_2'),
                            tooltip: 'Action 2',
                            onPressed: () {},
                            icon: const Icon(Icons.refresh_rounded),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        final pagerRect = tester.getRect(find.byType(ListingPagerBar));
        final actionsRect = tester.getRect(
          find.byKey(const ValueKey('listing_floating_actions_pill')),
        );
        expect(pagerRect.overlaps(actionsRect), isFalse);
        expect(actionsRect.width, greaterThan(40));
      },
    );

    testWidgets(
      'ListingBottomSearchDock splits 3-action Pools-like dock at 320x568 @ 1.0x/1.5x/2.0x with clear scroll clearance and >=88dp SearchBar input',
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        for (final scale in [1.0, 1.5, 2.0]) {
          for (final initialText in ['', 'fox']) {
            final controller = TextEditingController(text: initialText);
            final scrollController = ScrollController();
            addTearDown(controller.dispose);
            addTearDown(scrollController.dispose);

            await tester.pumpWidget(
              MaterialApp(
                theme: ThemeData(useMaterial3: true),
                home: MediaQuery(
                  data: MediaQueryData(
                    size: const Size(320, 568),
                    padding: const EdgeInsets.fromLTRB(20, 48, 20, 34),
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: Scaffold(
                    body: Builder(
                      builder: (context) {
                        final clearance = listingBottomDockClearanceFor(
                          context,
                          hasSearchBar: true,
                          hasTopRow: true,
                          hasFilterStrip: true,
                        );
                        return Stack(
                          children: [
                            Positioned.fill(
                              child: ListView.builder(
                                controller: scrollController,
                                padding: EdgeInsets.fromLTRB(
                                  16,
                                  8,
                                  16,
                                  clearance,
                                ),
                                itemCount: 12,
                                itemBuilder: (_, i) => Card(
                                  key: ValueKey('dock_card_$i'),
                                  child: SizedBox(
                                    height: 60,
                                    child: Center(child: Text('Item $i')),
                                  ),
                                ),
                              ),
                            ),
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              child: ListingBottomSearchDock(
                                controller: controller,
                                hintText: 'Search pool name…',
                                onSubmitted: (_) {},
                                filterStrip: SizedBox(
                                  height: 36,
                                  child: Row(
                                    children: [
                                      ChoiceChip(
                                        label: const Text('All'),
                                        selected: true,
                                        onSelected: (_) {},
                                      ),
                                    ],
                                  ),
                                ),
                                pager: ListingPagerBar(
                                  page: 1,
                                  canGoPrevious: false,
                                  canGoNext: true,
                                  onPrevious: () {},
                                  onNext: () {},
                                ),
                                createButton: ListingCreateButton(
                                  label: 'New Pool',
                                  onPressed: () {},
                                ),
                                trailingActions: [
                                  ListingSortMenuButton<String>(
                                    value: 'newest',
                                    tooltip: 'Sort pools',
                                    options: const [
                                      ListingSortOption(
                                        value: 'newest',
                                        label: 'Newest',
                                      ),
                                      ListingSortOption(
                                        value: 'name',
                                        label: 'Name',
                                      ),
                                    ],
                                    onSelected: (_) {},
                                  ),
                                  IconButton(
                                    tooltip: 'Refresh',
                                    onPressed: () {},
                                    icon: const Icon(Icons.refresh_rounded),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);

            expect(
              find.byKey(const ValueKey('listing_search_actions_pill')),
              findsOneWidget,
            );
            final textFieldRect = tester.getRect(
              find.descendant(
                of: find.byType(SearchBar),
                matching: find.byType(TextField),
              ),
            );
            expect(textFieldRect.width, greaterThanOrEqualTo(88.0));

            scrollController.jumpTo(scrollController.position.maxScrollExtent);
            await tester.pumpAndSettle();
            final lastCardRect = tester.getRect(
              find.byKey(const ValueKey('dock_card_11')),
            );
            final topDockElement = find.byKey(
              const ValueKey('listing_search_actions_pill'),
            );
            expect(
              lastCardRect.bottom,
              lessThanOrEqualTo(tester.getRect(topDockElement).top + 16),
            );
          }
        }
      },
    );

    testWidgets(
      'ListingBottomSearchDock handles 4-action Artists-like dock and 6-action overflow stress at 320x568 @ 1.0x and 2.0x',
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        for (final scale in [1.0, 2.0]) {
          for (final actionCount in [4, 6]) {
            final controller = TextEditingController(text: 'artist_query');
            addTearDown(controller.dispose);

            await tester.pumpWidget(
              MaterialApp(
                theme: ThemeData(useMaterial3: true),
                home: MediaQuery(
                  data: MediaQueryData(
                    size: const Size(320, 568),
                    padding: const EdgeInsets.fromLTRB(20, 48, 20, 34),
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: Scaffold(
                    body: Stack(
                      children: [
                        const SizedBox.expand(),
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: ListingBottomSearchDock(
                            controller: controller,
                            hintText: 'Search artists…',
                            onSubmitted: (_) {},
                            pager: ListingPagerBar(
                              page: 1,
                              canGoPrevious: false,
                              canGoNext: true,
                              onPrevious: () {},
                              onNext: () {},
                            ),
                            createButton: ListingCreateButton(
                              label: 'New Artist',
                              onPressed: () {},
                            ),
                            trailingActions: [
                              for (var i = 0; i < actionCount - 1; i++)
                                IconButton(
                                  tooltip: 'Action $i',
                                  onPressed: () {},
                                  icon: Icon(
                                    i == actionCount - 2
                                        ? Icons.refresh_rounded
                                        : Icons.link_rounded,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            expect(
              find.byKey(const ValueKey('listing_search_actions_pill')),
              findsOneWidget,
            );
            expect(
              find.descendant(
                of: find.byKey(const ValueKey('listing_search_actions_pill')),
                matching: find.byKey(
                  const ValueKey('listing_search_clear_button'),
                ),
              ),
              findsOneWidget,
            );
          }
        }
      },
    );
  });

  group('Listing scaffold design consistency & R2 templates', () {
    testWidgets(
      'enforces 44x44 action pill buttons, >=48 pill height, >=54 search bar height, and 40x40 inside-bar buttons',
      (tester) async {
        final controller = TextEditingController(text: 'query');
        addTearDown(controller.dispose);
        var selectedSort = 'recent';
        var selectedFilter = 'all';

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(
              brightness: Brightness.dark,
              useAmoledDark: true,
            ).copyWith(platform: TargetPlatform.linux),
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: ListingBottomSearchDock(
                  controller: controller,
                  hintText: 'Search…',
                  onSubmitted: (_) {},
                  pager: ListingPagerBar(
                    page: 3,
                    canGoPrevious: true,
                    canGoNext: true,
                    onPrevious: () {},
                    onNext: () {},
                  ),
                  filterStrip: ListingFilterChipStrip<String>(
                    options: const [
                      ListingFilterOption(value: 'all', label: 'All'),
                      ListingFilterOption(value: 'active', label: 'Active'),
                    ],
                    selectedValue: selectedFilter,
                    onSelected: (v) => selectedFilter = v,
                  ),
                  createButton: ListingCreateButton(
                    label: 'New item',
                    onPressed: () {},
                  ),
                  trailingActions: [
                    ListingSortMenuButton<String>(
                      value: selectedSort,
                      options: const [
                        ListingSortOption(value: 'recent', label: 'Recent'),
                        ListingSortOption(value: 'count', label: 'Count'),
                      ],
                      onSelected: (v) => selectedSort = v,
                    ),
                    Tooltip(
                      message: 'Refresh list',
                      child: IconButton(
                        key: const ValueKey('wrapped_refresh_btn'),
                        onPressed: () {},
                        icon: const Icon(Icons.refresh_outlined),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          tester
              .getSize(
                find.byKey(const ValueKey('listing_search_actions_pill')),
              )
              .height,
          greaterThanOrEqualTo(kBottomChromePillHeight),
        );
        expect(
          tester.getSize(find.byType(ListingPagerBar)).height,
          greaterThanOrEqualTo(kBottomChromePillHeight),
        );
        expect(
          tester.getSize(find.byType(SearchBar)).height,
          greaterThanOrEqualTo(kBottomChromeSearchBarHeight),
        );

        final pillButtons = find.descendant(
          of: find.byKey(const ValueKey('listing_search_actions_pill')),
          matching: find.byType(IconButton),
        );
        // Sort + Create + Clear + Refresh all sit in the action pill at 44x44.
        expect(pillButtons, findsNWidgets(4));
        for (final el in pillButtons.evaluate()) {
          expect(
            tester.getSize(find.byWidget(el.widget)),
            const Size.square(kBottomChromeIconButtonSize),
          );
        }

        // Tooltip-wrapped refresh button sits rightmost in the action pill.
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('listing_search_actions_pill')),
            matching: find.byKey(const ValueKey('wrapped_refresh_btn')),
          ),
          findsOneWidget,
        );
        final barButtons = find.descendant(
          of: find.byType(SearchBar),
          matching: find.byType(IconButton),
        );
        // Menu + Send are locked to 40x40 inside SearchBar.
        expect(barButtons, findsNWidgets(2));
        for (final el in barButtons.evaluate()) {
          expect(
            tester.getSize(find.byWidget(el.widget)),
            const Size.square(kBottomChromeSearchBarIconSize),
          );
        }

        // ListingSortMenuButton opens non-dense PopupMenuItem and triggers onSelected.
        await tester.tap(find.byType(ListingSortMenuButton<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Count'));
        await tester.pumpAndSettle();
        expect(selectedSort, 'count');
      },
    );

    testWidgets(
      'ListingStateBody renders loading, ExpressiveErrorCard with Retry, ExpressiveEmptyState, and non-empty child',
      (tester) async {
        var retried = false;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.light),
            home: Scaffold(
              body: ListingStateBody(
                isLoading: true,
                isEmpty: true,
                error: null,
                emptyLabel: 'No entries',
                onRetry: () {},
                child: const Text('Loaded'),
              ),
            ),
          ),
        );
        expect(find.byType(ExpressiveListingSkeleton), findsOneWidget);
        expect(find.byType(ExpressiveImageGlowPlaceholder), findsWidgets);
        expect(find.byType(CircularProgressIndicator), findsNothing);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(
              brightness: Brightness.dark,
              useAmoledDark: true,
            ),
            home: Scaffold(
              body: ListingStateBody(
                isLoading: false,
                isEmpty: true,
                error: 'Request failed',
                emptyLabel: 'No entries',
                onRetry: () => retried = true,
                child: const Text('Loaded'),
              ),
            ),
          ),
        );
        expect(find.byType(ExpressiveErrorCard), findsOneWidget);
        expect(find.text('Request failed'), findsOneWidget);
        await tester.tap(find.text('Retry'));
        expect(retried, isTrue);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: Scaffold(
              body: ListingStateBody(
                isLoading: false,
                isEmpty: true,
                error: null,
                emptyLabel: 'No entries',
                emptySubtitle: 'Try clearing filters.',
                onRetry: () {},
                child: const Text('Loaded'),
              ),
            ),
          ),
        );
        expect(find.byType(ExpressiveEmptyState), findsOneWidget);
        expect(find.text('No entries'), findsOneWidget);
        expect(find.text('Try clearing filters.'), findsOneWidget);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.light),
            home: Scaffold(
              body: ListingStateBody(
                isLoading: false,
                isEmpty: false,
                error: null,
                emptyLabel: 'No entries',
                onRetry: () {},
                child: const Text('Loaded'),
              ),
            ),
          ),
        );
        expect(find.text('Loaded'), findsOneWidget);
      },
    );

    testWidgets(
      'ListingSignInGate uses bodyMedium description, reacts live on sign-in, and renders {light, dark, amoled} x 320x568 @ 2.0x',
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final repo = AccountRepository(prefs);
        await repo.load();
        addTearDown(repo.dispose);

        for (final entry in [
          ('light', buildAppTheme(brightness: Brightness.light)),
          ('dark', buildAppTheme(brightness: Brightness.dark)),
          (
            'amoled',
            buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
          ),
        ]) {
          final theme = entry.$2;
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('sign_in_gate_${entry.$1}'),
              theme: theme,
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(320, 568),
                  textScaler: TextScaler.linear(2.0),
                ),
                child: Scaffold(
                  body: ListingSignInGate(
                    accountRepository: repo,
                    sectionTitle: 'DMails',
                    description: 'Sign in with your account to view messages.',
                    onOpenAccountSwitcher: () {},
                    signedInChild: const Text('Signed In Body'),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.text('Sign in for DMails'), findsOneWidget);
          final contextTheme = Theme.of(
            tester.element(find.byType(ListingSignInGate)),
          );
          final desc = tester.widget<Text>(
            find.text('Sign in with your account to view messages.'),
          );
          expect(
            desc.style?.fontSize,
            contextTheme.textTheme.bodyMedium?.fontSize,
          );
          expect(
            find.byKey(const ValueKey('listing_switch_account_button')),
            findsOneWidget,
          );
        }

        await repo.saveAndActivate(
          host: 'https://e926.net',
          username: 'tester',
          apiKey: 'secret',
        );
        await tester.pumpAndSettle();
        expect(find.text('Signed In Body'), findsOneWidget);
      },
    );

    testWidgets(
      'ListingBottomSearchDock & ListingFloatingBottomActions render cleanly across {light, dark, amoled} x 320x568 @ 2.0x',
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final controller = TextEditingController(text: 'fox');
        addTearDown(controller.dispose);

        for (final entry in [
          ('light', buildAppTheme(brightness: Brightness.light)),
          ('dark', buildAppTheme(brightness: Brightness.dark)),
          (
            'amoled',
            buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
          ),
        ]) {
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('dock_matrix_${entry.$1}'),
              theme: entry.$2,
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(320, 568),
                  textScaler: TextScaler.linear(2.0),
                ),
                child: Scaffold(
                  body: Stack(
                    children: [
                      const SizedBox.expand(),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: ListingBottomSearchDock(
                          controller: controller,
                          hintText: 'Search…',
                          onSubmitted: (_) {},
                          filterStrip: ListingFilterChipStrip<String>(
                            options: const [
                              ListingFilterOption(value: 'all', label: 'All'),
                              ListingFilterOption(value: 'mine', label: 'Mine'),
                              ListingFilterOption(
                                value: 'starred',
                                label: 'Starred',
                              ),
                            ],
                            selectedValue: 'all',
                            onSelected: (_) {},
                          ),
                          pager: ListingPagerBar(
                            page: 12,
                            canGoPrevious: true,
                            canGoNext: true,
                            onPrevious: () {},
                            onNext: () {},
                          ),
                          createButton: ListingCreateButton(
                            label: 'New',
                            onPressed: () {},
                          ),
                          trailingActions: [
                            ListingSortMenuButton<String>(
                              value: 'newest',
                              options: const [
                                ListingSortOption(
                                  value: 'newest',
                                  label: 'Newest',
                                ),
                              ],
                              onSelected: (_) {},
                            ),
                            IconButton(
                              tooltip: 'Refresh',
                              onPressed: () {},
                              icon: const Icon(Icons.refresh_rounded),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      },
    );
  });
}
