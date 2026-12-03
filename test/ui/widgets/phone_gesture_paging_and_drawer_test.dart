import 'package:e305/ui/listings/listing_scaffold_widgets.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/horizontal_swipe_scope.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'Page switcher pill is hidden everywhere on both phones and desktop',
    (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);

      // Android phone: pager pill is completely omitted.
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark).copyWith(
            platform: TargetPlatform.android,
          ),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: ListingBottomSearchDock(
                controller: controller,
                hintText: 'Search pools…',
                onSubmitted: (_) {},
                pager: ListingPagerBar(
                  page: 1,
                  canGoPrevious: false,
                  canGoNext: true,
                  onPrevious: () {},
                  onNext: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('listing_pager_pill')), findsNothing);
      expect(find.text('Page 1'), findsNothing);

      // Linux desktop: pager pill is also completely omitted everywhere.
      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('linux_desktop_app'),
          theme: buildAppTheme(brightness: Brightness.dark).copyWith(
            platform: TargetPlatform.linux,
          ),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: ListingBottomSearchDock(
                controller: controller,
                hintText: 'Search pools…',
                onSubmitted: (_) {},
                pager: ListingPagerBar(
                  page: 1,
                  canGoPrevious: false,
                  canGoNext: true,
                  onPrevious: () {},
                  onNext: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('listing_pager_pill')), findsNothing);
      expect(find.text('Page 1'), findsNothing);
    },
  );

  testWidgets(
    'Phone swipe near hamburger menu opens drawer while swipe away from it switches pages (normal & left-handed)',
    (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final swipeController = AppHorizontalSwipeController();
      final textController = TextEditingController();
      addTearDown(textController.dispose);

      var page = 1;
      var drawerOpens = 0;
      var leftHanded = false;
      late StateSetter setHostState;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark).copyWith(
            platform: TargetPlatform.android,
          ),
          home: StatefulBuilder(
            builder: (context, setState) {
              setHostState = setState;
              return Scaffold(
                body: AppHorizontalSwipeScope(
                  controller: swipeController,
                  child: AppHorizontalSwipeDetector(
                    controller: swipeController,
                    drawerOnRight: leftHanded,
                    onOpenDrawer: () => drawerOpens++,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Center(child: Text('Current page $page')),
                        Align(
                          alignment: Alignment.bottomCenter,
                          child: ListingBottomSearchDock(
                            controller: textController,
                            hintText: 'Search…',
                            onSubmitted: (_) {},
                            pager: ListingPagerBar(
                              page: page,
                              canGoPrevious: page > 1,
                              canGoNext: page < 5,
                              onPrevious: () => setState(() => page--),
                              onNext: () => setState(() => page++),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      );
      await tester.pump();

      // 1. Swipe right-to-left AWAY from hamburger menu (dx=300 -> 180) -> Page 2.
      await tester.dragFrom(const Offset(300, 360), const Offset(-120, 0));
      await tester.pump();
      expect(page, 2);
      expect(drawerOpens, 0);
      expect(
        find.byKey(const ValueKey('transient_page_indicator')),
        findsOneWidget,
      );
      expect(find.text('Page 2'), findsOneWidget);

      // 2. Swipe left-to-right AWAY from hamburger menu (dx=180 -> 300) -> Page 1 (NOT drawer).
      await tester.dragFrom(const Offset(180, 360), const Offset(120, 0));
      await tester.pump();
      expect(page, 1);
      expect(drawerOpens, 0);

      // 3. Swipe left-to-right CLOSE to left hamburger menu side (dx=48 -> 170) -> opens drawer.
      await tester.dragFrom(const Offset(48, 360), const Offset(122, 0));
      await tester.pump();
      expect(drawerOpens, 1);
      expect(page, 1);

      // 4. Swipe left-to-right CLOSE to bottom-left hamburger button corner (dx=120, dy=740) -> opens drawer.
      await tester.dragFrom(const Offset(120, 740), const Offset(110, 0));
      await tester.pump();
      expect(drawerOpens, 2);

      // 5. Left-handed mode: hamburger menu moves to the RIGHT side.
      setHostState(() => leftHanded = true);
      await tester.pump();

      // Swipe right-to-left CLOSE to right hamburger side (dx=352 -> 230) -> opens drawer.
      await tester.dragFrom(const Offset(352, 360), const Offset(-122, 0));
      await tester.pump();
      expect(drawerOpens, 3);
      expect(page, 1);

      // Swipe right-to-left AWAY from right hamburger side (dx=220 -> 100) -> switches to Page 2.
      await tester.dragFrom(const Offset(220, 360), const Offset(-120, 0));
      await tester.pump();
      expect(page, 2);
      expect(drawerOpens, 3);

      // Let transient page indicator fade cleanly.
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('transient_page_indicator')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'Single-page screens fall through to internal menu tabs on horizontal swipe',
    (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final swipeController = AppHorizontalSwipeController();
      var selectedTab = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark).copyWith(
            platform: TargetPlatform.android,
          ),
          home: StatefulBuilder(
            builder: (context, setState) {
              return Scaffold(
                body: AppHorizontalSwipeScope(
                  controller: swipeController,
                  child: AppHorizontalSwipeDetector(
                    controller: swipeController,
                    onOpenDrawer: () {},
                    child: Column(
                      children: [
                        AppSegmentedPillBar<int>(
                          options: const [
                            AppSegmentedPillOption(value: 0, label: 'Topics'),
                            AppSegmentedPillOption(value: 1, label: 'Posts'),
                          ],
                          selectedValue: selectedTab,
                          onSelected: (v) => setState(() => selectedTab = v),
                        ),
                        Expanded(child: Center(child: Text('Tab $selectedTab'))),
                        ListingPagerBar(
                          page: 1,
                          canGoPrevious: false,
                          canGoNext: false, // single page -> inactive
                          onPrevious: () {},
                          onNext: () {},
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      );
      await tester.pump();

      await tester.dragFrom(const Offset(280, 400), const Offset(-120, 0));
      await tester.pump();
      expect(selectedTab, 1);

      await tester.dragFrom(const Offset(160, 400), const Offset(120, 0));
      await tester.pump();
      expect(selectedTab, 0);
    },
  );

  testWidgets(
    'Search bar shows Hamburger + Send button while top-right horizontal AppActionPill holds Clear and all actions with Refresh at very right (zero overflow across Light/Dark/AMOLED @ 320x568 x 2.0x)',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final themes = <(String, ThemeData)>[
        (
          'light',
          buildAppTheme(
            brightness: Brightness.light,
          ).copyWith(platform: TargetPlatform.android),
        ),
        (
          'dark',
          buildAppTheme(
            brightness: Brightness.dark,
          ).copyWith(platform: TargetPlatform.android),
        ),
        (
          'amoled',
          buildAppTheme(
            brightness: Brightness.dark,
            useAmoledDark: true,
          ).copyWith(platform: TargetPlatform.android),
        ),
      ];

      for (final entry in themes) {
        final controller = TextEditingController(text: 'fox');
        final submitted = <String>[];
        var refreshed = 0;

        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('dock_${entry.$1}'),
            theme: entry.$2,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                textScaler: TextScaler.linear(2.0),
              ),
              child: Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: ListingBottomSearchDock(
                    controller: controller,
                    hintText: 'Search tags…',
                    onSubmitted: submitted.add,
                    trailingActions: [
                      IconButton(
                        key: const ValueKey('test_filter_btn'),
                        tooltip: 'Filters',
                        onPressed: () {},
                        icon: const Icon(Icons.tune_rounded),
                      ),
                      IconButton(
                        key: const ValueKey('test_refresh_btn'),
                        tooltip: 'Refresh',
                        onPressed: () => refreshed++,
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
        expect(tester.takeException(), isNull, reason: entry.$1);

        // Inside search bar: Hamburger menu + Send button (no Refresh or Clear).
        final searchBarFinder = find.byKey(
          const ValueKey('listing_bottom_search_bar'),
        );
        expect(
          find.descendant(
            of: searchBarFinder,
            matching: find.byKey(const ValueKey('listing_search_menu_button')),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: searchBarFinder,
            matching: find.byKey(
              const ValueKey('listing_search_submit_button'),
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: searchBarFinder,
            matching: find.byKey(const ValueKey('test_refresh_btn')),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: searchBarFinder,
            matching: find.byKey(const ValueKey('listing_search_clear_button')),
          ),
          findsNothing,
        );

        // Top-right action pill: horizontal Row with Filter, Clear, and Refresh at very right.
        final actionPillFinder = find.byKey(
          const ValueKey('listing_search_actions_pill'),
        );
        expect(actionPillFinder, findsOneWidget);
        final filterRect = tester.getRect(
          find.byKey(const ValueKey('test_filter_btn')),
        );
        final clearRect = tester.getRect(
          find.byKey(const ValueKey('listing_search_clear_button')),
        );
        final refreshRect = tester.getRect(
          find.byKey(const ValueKey('test_refresh_btn')),
        );
        expect(filterRect.center.dy, closeTo(refreshRect.center.dy, 1.0));
        expect(clearRect.center.dy, closeTo(refreshRect.center.dy, 1.0));
        expect(filterRect.right, lessThanOrEqualTo(clearRect.left + 1));
        expect(clearRect.right, lessThanOrEqualTo(refreshRect.left + 1));

        // Tapping Send submits the typed query.
        await tester.tap(
          find.byKey(const ValueKey('listing_search_submit_button')),
        );
        await tester.pump();
        expect(submitted, ['fox']);

        // Tapping Refresh inside the top-right pill works.
        await tester.tap(find.byKey(const ValueKey('test_refresh_btn')));
        await tester.pump();
        expect(refreshed, 1);

        controller.dispose();
      }
    },
  );
}
