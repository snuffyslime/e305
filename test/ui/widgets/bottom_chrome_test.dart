import 'package:e305/ui/listings/listing_scaffold_widgets.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/bottom_chrome.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

ThemeData _themeFor(String name) => switch (name) {
  'light' => buildAppTheme(brightness: Brightness.light),
  'dark' => buildAppTheme(brightness: Brightness.dark),
  'amoled' => buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
  _ => ThemeData(useMaterial3: true),
};

void main() {
  group('AppActionPill & AppBottomPill uniformity', () {
    testWidgets(
      'locks every IconButton, filledTonal, PopupMenuButton, ListingSortMenuButton, and ListingCreateButton to 44x44',
      (tester) async {
        var sortValue = 'newest';
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: Scaffold(
              body: Center(
                child: AppActionPill(
                  actions: [
                    IconButton(
                      key: const ValueKey('pill_legacy_compact'),
                      tooltip: 'Filters',
                      visualDensity: VisualDensity.compact,
                      onPressed: () {},
                      icon: const Icon(Icons.tune_rounded),
                    ),
                    IconButton.filledTonal(
                      key: const ValueKey('pill_filled_tonal'),
                      tooltip: 'Semantic',
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.amber,
                        foregroundColor: Colors.black,
                      ),
                      onPressed: () {},
                      icon: const Icon(Icons.auto_awesome_rounded),
                    ),
                    PopupMenuButton<String>(
                      key: const ValueKey('pill_raw_popup'),
                      tooltip: 'More',
                      icon: const Icon(Icons.more_vert_rounded),
                      itemBuilder: (_) => const [
                        PopupMenuItem<String>(
                          value: 'a',
                          child: Text('Option A'),
                        ),
                      ],
                    ),
                    ListingSortMenuButton<String>(
                      key: const ValueKey('pill_sort_menu'),
                      value: sortValue,
                      options: const [
                        ListingSortOption(value: 'newest', label: 'Newest'),
                        ListingSortOption(value: 'popular', label: 'Popular'),
                      ],
                      onSelected: (next) => sortValue = next,
                    ),
                    ListingCreateButton(
                      key: const ValueKey('pill_create'),
                      label: 'New item',
                      onPressed: () {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        expect(tester.takeException(), isNull);
        final pillSize = tester.getSize(find.byType(AppActionPill));
        expect(pillSize.height, greaterThanOrEqualTo(kBottomChromePillHeight));
        expect(
          pillSize.width,
          greaterThanOrEqualTo(kBottomChromeIconButtonSize * 5),
        );

        final iconButtons = find.descendant(
          of: find.byType(AppActionPill),
          matching: find.byType(IconButton),
        );
        expect(iconButtons, findsNWidgets(5));

        double? prevLeft;
        for (final element in iconButtons.evaluate()) {
          final rect = tester.getRect(find.byWidget(element.widget));
          expect(
            rect.size,
            const Size.square(kBottomChromeIconButtonSize),
            reason: 'Expected 44x44 uniform slot for ${element.widget}',
          );
          if (prevLeft != null) {
            expect(
              rect.left,
              greaterThanOrEqualTo(
                prevLeft + kBottomChromeIconButtonSize - 0.5,
              ),
              reason: 'AppActionPill buttons should lay out horizontally by default',
            );
          }
          prevLeft = rect.left;
        }
      },
    );
  });

  group('AppBottomSearchBar sizing & borders', () {
    testWidgets(
      'enforces >=54dp bar height, exact 40x40 internal buttons, and explicit borders in floating and non-floating modes',
      (tester) async {
        final controller = TextEditingController(text: 'fox');
        addTearDown(controller.dispose);

        for (final themeName in ['fallback', 'light', 'dark', 'amoled']) {
          for (final floating in [true, false]) {
            await tester.pumpWidget(
              MaterialApp(
                key: ValueKey('search_bar_${themeName}_$floating'),
                theme: _themeFor(themeName),
                home: Scaffold(
                  body: Center(
                    child: AppBottomSearchBar(
                      controller: controller,
                      hintText: 'Search tags…',
                      floating: floating,
                      leading: IconButton(
                        key: const ValueKey('bar_leading_btn'),
                        tooltip: 'Menu',
                        onPressed: () {},
                        icon: const Icon(Icons.menu_rounded),
                      ),
                      trailing: [
                        AppSearchBarClearButton(
                          key: const ValueKey('bar_clear_btn'),
                          onPressed: () {},
                        ),
                        IconButton(
                          key: const ValueKey('bar_refresh_btn'),
                          tooltip: 'Refresh',
                          onPressed: () {},
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );

            expect(tester.takeException(), isNull);
            final searchBarFinder = find.byType(SearchBar);
            expect(
              tester.getSize(searchBarFinder).height,
              greaterThanOrEqualTo(kBottomChromeSearchBarHeight),
            );

            final barButtons = find.descendant(
              of: searchBarFinder,
              matching: find.byType(IconButton),
            );
            expect(barButtons, findsNWidgets(3));
            for (final element in barButtons.evaluate()) {
              expect(
                tester.getSize(find.byWidget(element.widget)),
                const Size.square(kBottomChromeSearchBarIconSize),
                reason: 'Expected 40x40 search bar icon button in $themeName',
              );
            }

            final barWidget = tester.widget<SearchBar>(searchBarFinder);
            final side = barWidget.side?.resolve(const {});
            expect(side, isNotNull);
            expect(side, isNot(BorderSide.none));
            expect(side!.width, greaterThan(0));

            final focusedSide = barWidget.side?.resolve(const {
              WidgetState.focused,
            });
            expect(
              focusedSide,
              side,
              reason:
                  'AppBottomSearchBar should keep its subtle outlineVariant border when focused ($themeName floating=$floating)',
            );
            expect(
              focusedSide?.width,
              isNot(2.0),
              reason: 'AppBottomSearchBar must not draw a 2dp focus ring',
            );
            expect(
              focusedSide?.color,
              isNot(_themeFor(themeName).colorScheme.primary),
              reason:
                  'AppBottomSearchBar must not draw a primary blue focus ring',
            );
          }
        }
      },
    );

    testWidgets(
      'AppBottomSearchBar keeps its surface unchanged when tapped and focused',
      (tester) async {
        final controller = TextEditingController();
        final focusNode = FocusNode();
        addTearDown(() {
          controller.dispose();
          focusNode.dispose();
        });

        for (final themeName in const ['light', 'dark', 'amoled']) {
          final theme = _themeFor(themeName);
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('focused_search_bar_$themeName'),
              theme: theme,
              home: Scaffold(
                body: Center(
                  child: AppBottomSearchBar(
                    searchBarKey: ValueKey('focus_check_bar_$themeName'),
                    controller: controller,
                    focusNode: focusNode,
                    hintText: 'Search tags…',
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final search = find.byKey(ValueKey('focus_check_bar_$themeName'));
          final size = tester.getSize(search);
          await tester.tap(search);
          await tester.pumpAndSettle();
          expect(focusNode.hasFocus, isTrue);
          expect(tester.getSize(search), size);

          final bar = tester.widget<SearchBar>(search);
          final ink = tester.widget<InkWell>(
            find.descendant(of: search, matching: find.byType(InkWell)).first,
          );
          expect(
            ink.overlayColor?.resolve(const {WidgetState.focused}),
            Colors.transparent,
          );
          final unfocusedSide = bar.side?.resolve(const {});
          final focusedSide = bar.side?.resolve(const {WidgetState.focused});
          expect(focusedSide, unfocusedSide);
          expect(focusedSide?.width, 1.0);
          expect(focusedSide?.color, isNot(theme.colorScheme.primary));
          expect(tester.takeException(), isNull);
        }
      },
    );
  });

  group('AppPagerPill & AppBottomUtilityRow', () {
    testWidgets(
      'handles prev/next/tap, swipe gestures, and mirrored left-handed layout',
      (tester) async {
        var prev = 0;
        var next = 0;
        var tappedPage = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.light),
            home: Scaffold(
              body: SizedBox(
                width: 600,
                child: AppBottomUtilityRow(
                  mirrored: false,
                  pager: AppPagerPill(
                    prevKey: const ValueKey('pager_prev'),
                    nextKey: const ValueKey('pager_next'),
                    indicatorKey: const ValueKey('pager_tap'),
                    page: 4,
                    canGoPrevious: true,
                    canGoNext: true,
                    onPrevious: () => prev++,
                    onNext: () => next++,
                    onTapPage: () => tappedPage++,
                  ),
                  trailing: AppActionPill(
                    actions: [
                      IconButton(
                        onPressed: () {},
                        icon: const Icon(Icons.tune_rounded),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const ValueKey('pager_prev')));
        await tester.tap(find.byKey(const ValueKey('pager_next')));
        await tester.tap(find.byKey(const ValueKey('pager_tap')));
        await tester.pump();
        expect(prev, 1);
        expect(next, 1);
        expect(tappedPage, 1);

        // Swipe right-to-left -> next, left-to-right -> prev.
        await tester.drag(find.byType(AppPagerPill), const Offset(-60, 0));
        await tester.pumpAndSettle();
        expect(next, 2);

        await tester.drag(find.byType(AppPagerPill), const Offset(60, 0));
        await tester.pumpAndSettle();
        expect(prev, 2);

        // Wide non-mirrored: pager is left of trailing action pill.
        final pagerRect = tester.getRect(find.byType(AppPagerPill));
        final actionRect = tester.getRect(find.byType(AppActionPill));
        expect(pagerRect.center.dx, lessThan(actionRect.center.dx));

        // Wide mirrored: action pill flips to the left of pager.
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.light),
            home: Scaffold(
              body: SizedBox(
                width: 600,
                child: AppBottomUtilityRow(
                  mirrored: true,
                  pager: AppPagerPill(
                    page: 4,
                    canGoPrevious: true,
                    canGoNext: true,
                    onPrevious: () {},
                    onNext: () {},
                  ),
                  trailing: AppActionPill(
                    actions: [
                      IconButton(
                        onPressed: () {},
                        icon: const Icon(Icons.tune_rounded),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );

        final mirroredPagerRect = tester.getRect(find.byType(AppPagerPill));
        final mirroredActionRect = tester.getRect(find.byType(AppActionPill));
        expect(
          mirroredActionRect.center.dx,
          lessThan(mirroredPagerRect.center.dx),
        );
      },
    );

    testWidgets(
      'multi-condition matrix: {light, dark, amoled} x 320x568 x 2.0x textScaler x mirrored stacks cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final controller = TextEditingController(text: 'wolf');
        addTearDown(controller.dispose);

        for (final themeName in ['light', 'dark', 'amoled']) {
          for (final mirrored in [false, true]) {
            await tester.pumpWidget(
              MaterialApp(
                key: ValueKey('matrix_${themeName}_$mirrored'),
                theme: _themeFor(themeName),
                home: MediaQuery(
                  data: const MediaQueryData(
                    size: Size(320, 568),
                    textScaler: TextScaler.linear(2.0),
                  ),
                  child: Scaffold(
                    body: Align(
                      alignment: Alignment.bottomCenter,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            AppBottomUtilityRow(
                              mirrored: mirrored,
                              pager: AppPagerPill(
                                page: 99,
                                canGoPrevious: true,
                                canGoNext: true,
                                onPrevious: () {},
                                onNext: () {},
                              ),
                              trailing: AppActionPill(
                                actions: [
                                  IconButton(
                                    onPressed: () {},
                                    icon: const Icon(Icons.tune_rounded),
                                  ),
                                  IconButton(
                                    onPressed: () {},
                                    icon: const Icon(
                                      Icons.bookmark_add_rounded,
                                    ),
                                  ),
                                  ListingCreateButton(
                                    label: 'Create',
                                    onPressed: () {},
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: kBottomChromeGap),
                            AppBottomSearchBar(
                              controller: controller,
                              hintText: 'Search tags…',
                              leading: const Icon(Icons.menu_rounded),
                              trailing: [
                                AppSearchBarClearButton(onPressed: () {}),
                                IconButton(
                                  onPressed: () {},
                                  icon: const Icon(Icons.refresh_rounded),
                                ),
                              ],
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
            expect(tester.takeException(), isNull);

            final pagerRect = tester.getRect(find.byType(AppPagerPill));
            final actionRect = tester.getRect(find.byType(AppActionPill));
            expect(
              pagerRect.overlaps(actionRect),
              isFalse,
              reason:
                  'Horizontal AppActionPill should never collide with AppPagerPill ($themeName mirrored=$mirrored)',
            );
            expect(
              actionRect.width,
              greaterThan(actionRect.height),
              reason: 'AppActionPill with 3 actions should be horizontal',
            );
            expect(
              pagerRect.bottom,
              lessThanOrEqualTo(actionRect.top + 0.5),
              reason: 'Narrow 320dp utility row stacks pager above horizontal action pill',
            );

            if (themeName == 'amoled') {
              final pillMaterial = tester.widget<Material>(
                find
                    .descendant(
                      of: find.byType(AppActionPill),
                      matching: find.byType(Material),
                    )
                    .first,
              );
              final side = (pillMaterial.shape! as StadiumBorder).side;
              expect(side.width, greaterThan(0));
            }
          }
        }
      },
    );

    testWidgets(
      'AppLeftHandedModeScope automatically mirrors ListingBottomSearchDock action pill to the left',
      (tester) async {
        final controller = TextEditingController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark)
                .copyWith(platform: TargetPlatform.linux),
            home: AppLeftHandedModeScope(
              leftHandedMode: true,
              child: Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: ListingBottomSearchDock(
                    controller: controller,
                    hintText: 'Search pools…',
                    onSubmitted: (_) {},
                    pager: AppPagerPill(
                      page: 2,
                      canGoPrevious: true,
                      canGoNext: true,
                      onPrevious: () {},
                      onNext: () {},
                    ),
                    trailingActions: [
                      IconButton(
                        tooltip: 'Sort',
                        onPressed: () {},
                        icon: const Icon(Icons.sort_rounded),
                      ),
                      IconButton(
                        tooltip: 'Refresh',
                        onPressed: () {},
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                    ],
                    createButton: ListingCreateButton(
                      label: 'New pool',
                      onPressed: () {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final actionRect = tester.getRect(find.byType(AppActionPill));
        final pagerRect = tester.getRect(find.byType(AppPagerPill));
        expect(actionRect.height, closeTo(kBottomChromePillHeight, 0.5));
        expect(actionRect.width, greaterThan(actionRect.height));
        expect(actionRect.right, lessThanOrEqualTo(pagerRect.left + 0.5));
      },
    );

    testWidgets(
      'AppSegmentedPillBar switches selection and passes Light/Dark/AMOLED x 320dp x 2.0x',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final themes = [
          buildAppTheme(brightness: Brightness.light),
          buildAppTheme(brightness: Brightness.dark),
          buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
        ];

        for (final theme in themes) {
          var selected = 'day';
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(320, 640),
                  textScaler: TextScaler.linear(2.0),
                ),
                child: StatefulBuilder(
                  builder: (context, setState) => Scaffold(
                    body: AppSegmentedPillBar<String>(
                      selectedValue: selected,
                      onSelected: (next) => setState(() => selected = next),
                      options: const [
                        AppSegmentedPillOption(
                          value: 'day',
                          optionKey: ValueKey('seg_day'),
                          icon: Icons.today_rounded,
                          label: 'Day',
                        ),
                        AppSegmentedPillOption(
                          value: 'week',
                          optionKey: ValueKey('seg_week'),
                          icon: Icons.date_range_rounded,
                          label: 'Week',
                        ),
                        AppSegmentedPillOption(
                          value: 'month',
                          optionKey: ValueKey('seg_month'),
                          icon: Icons.calendar_month_rounded,
                          label: 'Month',
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          await tester.tap(find.byKey(const ValueKey('seg_week')));
          await tester.pumpAndSettle();
          expect(selected, 'week');
          expect(tester.takeException(), isNull);
        }
      },
    );
  });

  group('AppActionPill icon theme uniformity & AppBottomSearchBar focus', () {
    testWidgets(
      'AppActionPill buttons (ListingCreateButton, ListingSortMenuButton, IconButton) match Refresh onSurfaceVariant color & 24dp size across Light, Dark, and AMOLED while active toggles stay distinct',
      (tester) async {
        final controller = TextEditingController();
        addTearDown(controller.dispose);

        for (final themeName in ['light', 'dark', 'amoled']) {
          final theme = _themeFor(themeName);
          final colors = theme.colorScheme;

          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('icon_uniformity_$themeName'),
              theme: theme,
              home: Scaffold(
                body: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: AppActionPill(
                        key: const ValueKey('active_toggle_probe_pill'),
                        actions: [
                          IconButton.filledTonal(
                            key: const ValueKey('active_toggle_btn'),
                            tooltip: 'Active filter',
                            style: IconButton.styleFrom(
                              backgroundColor: colors.secondaryContainer,
                              foregroundColor: colors.onSecondaryContainer,
                            ),
                            onPressed: () {},
                            icon: const Icon(Icons.tune_rounded),
                          ),
                        ],
                      ),
                    ),
                    ListingBottomSearchDock(
                      controller: controller,
                      hintText: 'Search pools…',
                      onSubmitted: (_) {},
                      trailingActions: [
                        ListingSortMenuButton<String>(
                          key: const ValueKey('dock_sort_btn'),
                          value: 'updated',
                          options: const [
                            ListingSortOption(
                              value: 'updated',
                              label: 'Updated',
                            ),
                          ],
                          onSelected: (_) {},
                        ),
                        IconButton(
                          key: const ValueKey('dock_refresh_btn'),
                          tooltip: 'Refresh',
                          onPressed: () {},
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                      ],
                      createButton: ListingCreateButton(
                        key: const ValueKey('dock_create_btn'),
                        label: 'New pool',
                        onPressed: () {},
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          IconThemeData iconThemeFor(IconData icon) {
            final ctx = tester.element(find.byIcon(icon));
            return IconTheme.of(ctx);
          }

          final refreshTheme = iconThemeFor(Icons.refresh_rounded);
          final sortTheme = iconThemeFor(Icons.sort_rounded);
          final createTheme = iconThemeFor(Icons.control_point_rounded);
          final activeToggleTheme = iconThemeFor(Icons.tune_rounded);

          expect(
            refreshTheme.color,
            colors.onSurfaceVariant,
            reason: '$themeName Refresh icon should be onSurfaceVariant',
          );
          expect(
            sortTheme.color,
            refreshTheme.color,
            reason: '$themeName Sort icon should match Refresh color',
          );
          expect(
            createTheme.color,
            refreshTheme.color,
            reason:
                '$themeName ListingCreateButton must match Refresh (not primary)',
          );
          expect(createTheme.size, 24.0);
          expect(sortTheme.size, 24.0);
          expect(refreshTheme.size, 24.0);
          expect(
            activeToggleTheme.color,
            colors.onSecondaryContainer,
            reason:
                '$themeName active filledTonal toggle should preserve explicit foregroundColor',
          );
        }
      },
    );

    testWidgets(
      'AppBottomSearchBar never steals focus on mount, route push/pop, or AppSearchFocusSuppressionScope toggle while still allowing deliberate taps',
      (tester) async {
        final controller = TextEditingController();
        final focusNode = FocusNode();
        final drawerSuppressed = ValueNotifier<bool>(false);
        addTearDown(() {
          controller.dispose();
          focusNode.dispose();
          drawerSuppressed.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: AppSearchFocusSuppressionScope(
              suppressed: drawerSuppressed,
              child: Builder(
                builder: (context) => Scaffold(
                  body: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      FilledButton(
                        key: const ValueKey('push_detail_route_btn'),
                        onPressed: () {
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => Scaffold(
                                appBar: AppBar(title: const Text('Detail')),
                                body: const Center(child: Text('Detail body')),
                              ),
                            ),
                          );
                        },
                        child: const Text('Push Detail'),
                      ),
                      AppBottomSearchBar(
                        searchBarKey: const ValueKey('test_bottom_search_bar'),
                        controller: controller,
                        focusNode: focusNode,
                        hintText: 'Search…',
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Not focused on initial mount.
        expect(focusNode.hasFocus, isFalse);
        expect(tester.testTextInput.isVisible, isFalse);

        // 2. Deliberate tap focuses the search bar.
        await tester.tap(find.byKey(const ValueKey('test_bottom_search_bar')));
        await tester.pumpAndSettle();
        expect(focusNode.hasFocus, isTrue);

        // 3. Push a route over this screen, then pop back -> focus must NOT restore.
        await tester.tap(find.byKey(const ValueKey('push_detail_route_btn')));
        await tester.pumpAndSettle();
        expect(find.text('Detail body'), findsOneWidget);
        expect(focusNode.hasFocus, isFalse);

        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(focusNode.hasFocus, isFalse);
        expect(tester.testTextInput.isVisible, isFalse);

        // 4. Deliberate tap works again after returning from route.
        await tester.tap(find.byKey(const ValueKey('test_bottom_search_bar')));
        await tester.pumpAndSettle();
        expect(focusNode.hasFocus, isTrue);

        // 5. Suppression scope (e.g. drawer open/close) drops focus and never restores it.
        drawerSuppressed.value = true;
        await tester.pumpAndSettle();
        expect(focusNode.hasFocus, isFalse);
        drawerSuppressed.value = false;
        await tester.pumpAndSettle();
        expect(focusNode.hasFocus, isFalse);
        expect(tester.testTextInput.isVisible, isFalse);
      },
    );

    testWidgets(
      'ListingBottomSearchDock shows hamburger menu button instead of search icon and opens drawer via AppDrawerOpenerScope',
      (tester) async {
        final controller = TextEditingController();
        addTearDown(controller.dispose);
        var drawerOpened = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: AppDrawerOpenerScope(
              onOpenDrawer: () => drawerOpened++,
              child: Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: ListingBottomSearchDock(
                    controller: controller,
                    hintText: 'Search pools…',
                    onSubmitted: (_) {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byIcon(Icons.search_rounded), findsNothing);
        final menuButton = find.byKey(
          const ValueKey('listing_search_menu_button'),
        );
        expect(menuButton, findsOneWidget);
        expect(find.byIcon(Icons.menu), findsOneWidget);
        expect(
          tester.getSize(menuButton),
          const Size.square(kBottomChromeSearchBarIconSize),
        );

        await tester.tap(menuButton);
        await tester.pumpAndSettle();
        expect(drawerOpened, 1);
      },
    );

    testWidgets(
      'AppDrawerHostScope.wrap wraps pushed routes with host wrapper and returns child unchanged when absent',
      (tester) async {
        var wrapCalls = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: Builder(
              builder: (context) => Scaffold(
                body: AppDrawerHostScope.wrap(
                  context,
                  const Text('Unwrapped child'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Unwrapped child'), findsOneWidget);
        expect(wrapCalls, 0);

        await tester.pumpWidget(
          MaterialApp(
            key: const ValueKey('wrapped_host_app'),
            theme: buildAppTheme(brightness: Brightness.dark),
            home: AppDrawerHostScope(
              wrapChild: (child) {
                wrapCalls++;
                return DecoratedBox(
                  key: const ValueKey('drawer_host_wrapper_box'),
                  decoration: const BoxDecoration(),
                  child: child,
                );
              },
              child: Builder(
                builder: (context) => Scaffold(
                  body: FilledButton(
                    key: const ValueKey('push_wrapped_detail'),
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => AppDrawerHostScope.wrap(
                            context,
                            const Scaffold(
                              body: Center(child: Text('Wrapped detail')),
                            ),
                          ),
                        ),
                      );
                    },
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('push_wrapped_detail')));
        await tester.pumpAndSettle();

        expect(wrapCalls, 1);
        expect(
          find.byKey(const ValueKey('drawer_host_wrapper_box')),
          findsOneWidget,
        );
        expect(find.text('Wrapped detail'), findsOneWidget);
      },
    );
  });

  group('Desktop horizontal vs mobile vertical AppActionPill & focus theme', () {
    testWidgets(
      'defaults to horizontal Row on desktop (Linux/Windows/macOS) and vertical Column on mobile (Android/iOS) with explicit axis override',
      (tester) async {
        List<Widget> buildActions() => [
          IconButton(
            tooltip: 'Filters',
            onPressed: () {},
            icon: const Icon(Icons.tune_rounded),
          ),
          IconButton(
            tooltip: 'Save',
            onPressed: () {},
            icon: const Icon(Icons.bookmark_add_rounded),
          ),
          ListingCreateButton(label: 'Create', onPressed: () {}),
        ];

        for (final platform in const [
          TargetPlatform.linux,
          TargetPlatform.windows,
          TargetPlatform.macOS,
        ]) {
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('desktop_pill_$platform'),
              theme: buildAppTheme(brightness: Brightness.dark)
                  .copyWith(platform: platform),
              home: Scaffold(
                body: Center(child: AppActionPill(actions: buildActions())),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          final pillSize = tester.getSize(find.byType(AppActionPill));
          expect(
            pillSize.height,
            closeTo(kBottomChromePillHeight, 1.0),
            reason: '$platform AppActionPill should be 48dp tall',
          );
          expect(
            pillSize.width,
            greaterThanOrEqualTo(kBottomChromeIconButtonSize * 3),
            reason: '$platform AppActionPill should lay out horizontally',
          );
          expect(
            find.descendant(
              of: find.byType(AppActionPill),
              matching: find.byType(Row),
            ),
            findsOneWidget,
          );

          final buttons = find.descendant(
            of: find.byType(AppActionPill),
            matching: find.byType(IconButton),
          );
          expect(buttons, findsNWidgets(3));
          double? prevLeft;
          for (final element in buttons.evaluate()) {
            final rect = tester.getRect(find.byWidget(element.widget));
            expect(rect.size, const Size.square(kBottomChromeIconButtonSize));
            if (prevLeft != null) {
              expect(
                rect.left,
                greaterThanOrEqualTo(
                  prevLeft + kBottomChromeIconButtonSize - 0.5,
                ),
              );
            }
            prevLeft = rect.left;
          }
        }

        for (final platform in const [
          TargetPlatform.android,
          TargetPlatform.iOS,
        ]) {
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('mobile_pill_$platform'),
              theme: buildAppTheme(brightness: Brightness.dark)
                  .copyWith(platform: platform),
              home: Scaffold(
                body: Center(child: AppActionPill(actions: buildActions())),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          final pillSize = tester.getSize(find.byType(AppActionPill));
          expect(
            pillSize.height,
            closeTo(kBottomChromePillHeight, 1.0),
            reason: '$platform AppActionPill should be 48dp tall',
          );
          expect(
            pillSize.width,
            greaterThanOrEqualTo(kBottomChromeIconButtonSize * 3),
            reason: '$platform AppActionPill should lay out horizontally',
          );
          expect(
            find.descendant(
              of: find.byType(AppActionPill),
              matching: find.byType(Row),
            ),
            findsOneWidget,
          );
        }

        // Explicit axis override wins over platform default.
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.light)
                .copyWith(platform: TargetPlatform.linux),
            home: Scaffold(
              body: Center(
                child: AppActionPill(
                  axis: Axis.vertical,
                  actions: buildActions(),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final forcedVertical = tester.getSize(find.byType(AppActionPill));
        expect(forcedVertical.height, greaterThan(forcedVertical.width));

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.light)
                .copyWith(platform: TargetPlatform.android),
            home: Scaffold(
              body: Center(
                child: AppActionPill(
                  axis: Axis.horizontal,
                  actions: buildActions(),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final forcedHorizontal = tester.getSize(find.byType(AppActionPill));
        expect(forcedHorizontal.width, greaterThan(forcedHorizontal.height));
      },
    );

    testWidgets(
      'desktop multi-condition matrix: {light, dark, amoled} x {320, 412, 1280} x {1.0x, 2.0x} x mirrored has zero overflow and stacks cleanly on narrow windows',
      (tester) async {
        addTearDown(tester.view.reset);

        final controller = TextEditingController(text: 'fox');
        addTearDown(controller.dispose);

        const viewports = [Size(320, 640), Size(412, 800), Size(1280, 800)];

        for (final themeName in const ['light', 'dark', 'amoled']) {
          for (final viewport in viewports) {
            for (final textScale in const [1.0, 2.0]) {
              for (final mirrored in const [false, true]) {
                tester.view.physicalSize = viewport;
                tester.view.devicePixelRatio = 1.0;

                await tester.pumpWidget(
                  MaterialApp(
                    key: ValueKey(
                      'desktop_matrix_${themeName}_${viewport.width}_${textScale}_$mirrored',
                    ),
                    theme: _themeFor(themeName)
                        .copyWith(platform: TargetPlatform.linux),
                    home: MediaQuery(
                      data: MediaQueryData(
                        size: viewport,
                        textScaler: TextScaler.linear(textScale),
                      ),
                      child: AppLeftHandedModeScope(
                        leftHandedMode: mirrored,
                        child: Scaffold(
                          body: Align(
                            alignment: Alignment.bottomCenter,
                            child: ListingBottomSearchDock(
                              controller: controller,
                              hintText: 'Search tags…',
                              onSubmitted: (_) {},
                              pager: AppPagerPill(
                                page: 99,
                                canGoPrevious: true,
                                canGoNext: true,
                                onPrevious: () {},
                                onNext: () {},
                              ),
                              trailingActions: [
                                IconButton(
                                  tooltip: 'Filters',
                                  onPressed: () {},
                                  icon: const Icon(Icons.tune_rounded),
                                ),
                                IconButton(
                                  tooltip: 'Save search',
                                  onPressed: () {},
                                  icon: const Icon(Icons.bookmark_add_rounded),
                                ),
                                IconButton(
                                  tooltip: 'Refresh',
                                  onPressed: () {},
                                  icon: const Icon(Icons.refresh_rounded),
                                ),
                              ],
                              createButton: ListingCreateButton(
                                label: 'New pool',
                                onPressed: () {},
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
                await tester.pumpAndSettle();
                expect(
                  tester.takeException(),
                  isNull,
                  reason:
                      'Overflow/exception on $themeName $viewport scale=$textScale mirrored=$mirrored',
                );

                final pagerRect = tester.getRect(find.byType(AppPagerPill));
                final actionRect = tester.getRect(find.byType(AppActionPill));
                expect(
                  actionRect.width,
                  greaterThan(actionRect.height),
                  reason: 'Desktop AppActionPill with 3 actions is horizontal',
                );
                expect(
                  pagerRect.overlaps(actionRect),
                  isFalse,
                  reason:
                      'Horizontal AppActionPill must never collide with AppPagerPill ($themeName $viewport scale=$textScale mirrored=$mirrored)',
                );

                if (viewport.width >= 1280) {
                  // Wide desktop: pager and horizontal pill share one row.
                  expect(
                    (pagerRect.bottom - actionRect.bottom).abs(),
                    lessThanOrEqualTo(1.0),
                  );
                  if (mirrored) {
                    expect(
                      actionRect.right,
                      lessThanOrEqualTo(pagerRect.left + 0.5),
                    );
                  } else {
                    expect(
                      pagerRect.right,
                      lessThanOrEqualTo(actionRect.left + 0.5),
                    );
                  }
                } else if (viewport.width <= 320) {
                  // Narrow desktop: stacks onto two rows cleanly above search bar.
                  expect(
                    pagerRect.bottom,
                    lessThanOrEqualTo(actionRect.top + 0.5),
                    reason: 'Narrow desktop window should stack pager above horizontal action pill',
                  );
                }
              }
            }
          }
        }
      },
    );

    test('buildAppTheme configures crisp M3 keyboard focus highlights across Light, Dark, and AMOLED', () {
      for (final themeName in const ['light', 'dark', 'amoled']) {
        final theme = _themeFor(themeName);
        final primary = theme.colorScheme.primary;

        expect(theme.focusColor.r, closeTo(primary.r, 0.01));
        expect(theme.focusColor.g, closeTo(primary.g, 0.01));
        expect(theme.focusColor.b, closeTo(primary.b, 0.01));
        expect(theme.focusColor.a, greaterThanOrEqualTo(0.14));

        final unfocusedSearchSide = theme.searchBarTheme.side?.resolve(
          const {},
        );
        final focusedSearchSide = theme.searchBarTheme.side?.resolve(const {
          WidgetState.focused,
        });
        expect(focusedSearchSide, unfocusedSearchSide);
        expect(focusedSearchSide?.color, isNot(primary));
        expect(focusedSearchSide?.width, 1.0);

        final focusedIconSide = theme.iconButtonTheme.style?.side?.resolve(
          const {WidgetState.focused},
        );
        expect(focusedIconSide?.color, primary);
        expect(focusedIconSide?.width, 2);

        final focusedChipSide = WidgetStateProperty.resolveAs<BorderSide?>(
          theme.chipTheme.side,
          const {WidgetState.focused},
        );
        expect(focusedChipSide?.color, primary);
        expect(focusedChipSide?.width, 2);
      }
    });
  });
}
