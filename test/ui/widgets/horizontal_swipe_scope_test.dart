import 'package:e305/ui/listings/listing_scaffold_widgets.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/horizontal_swipe_scope.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void _setViewportSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Widget _wrapTestApp(Widget child) {
  return MaterialApp(
    theme: buildAppTheme(brightness: Brightness.light),
    home: child,
  );
}

void main() {
  group('AppHorizontalSwipeController', () {
    test('orders handlers by priority, supports idempotent dispose, and fires haptics only on step', () {
      final calls = <String>[];
      final haptics = <String>[];

      TestWidgetsFlutterBinding.ensureInitialized();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'HapticFeedback.vibrate') {
              haptics.add('${call.arguments}');
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      final controller = AppHorizontalSwipeController();
      final disposePager = controller.register(
        AppHorizontalSwipeHandler(
          priority: AppHorizontalSwipePriority.pager,
          onStep: (delta) {
            calls.add('pager:$delta');
            return true;
          },
        ),
      );
      final disposeFilters = controller.register(
        AppHorizontalSwipeHandler(
          priority: AppHorizontalSwipePriority.filterChips,
          onStep: (delta) {
            calls.add('filters:$delta');
            return false;
          },
        ),
      );
      final disposeTabs = controller.register(
        AppHorizontalSwipeHandler(
          priority: AppHorizontalSwipePriority.modeTabs,
          onStep: (delta) {
            calls.add('tabs:$delta');
            return true;
          },
        ),
      );

      expect(controller.hasHandlers, isTrue);
      expect(controller.handleSwipeStep(1), isTrue);
      expect(calls, ['pager:1']);
      expect(haptics, ['HapticFeedbackType.selectionClick']);

      // Disposing pager twice is safe and allows lower priorities to run.
      disposePager();
      disposePager();
      calls.clear();
      haptics.clear();

      expect(controller.handleSwipeStep(-1), isTrue);
      expect(calls, ['tabs:-1']);
      expect(haptics, ['HapticFeedbackType.selectionClick']);

      // Disposing modeTabs leaves only filters returning false -> no haptic.
      disposeTabs();
      calls.clear();
      haptics.clear();

      expect(controller.handleSwipeStep(1), isFalse);
      expect(calls, ['filters:1']);
      expect(haptics, isEmpty);

      disposeFilters();
      expect(controller.hasHandlers, isFalse);
      expect(controller.handleSwipeStep(1), isFalse);
    });

    test('active higher-priority handler claims swipe at boundary while inactive falls through', () {
      var pagerActive = true;
      var tabsCalls = 0;
      final controller = AppHorizontalSwipeController();

      controller.register(
        AppHorizontalSwipeHandler(
          priority: AppHorizontalSwipePriority.pager,
          isActive: () => pagerActive,
          onStep: (_) => false, // already at boundary
        ),
      );
      controller.register(
        AppHorizontalSwipeHandler(
          priority: AppHorizontalSwipePriority.modeTabs,
          isActive: () => true,
          onStep: (_) {
            tabsCalls++;
            return true;
          },
        ),
      );

      // Active pager at boundary must not fall through to modeTabs.
      expect(controller.handleSwipeStep(-1), isFalse);
      expect(tabsCalls, 0);

      // Inactive pager (e.g. single-page screen) falls through to modeTabs.
      pagerActive = false;
      expect(controller.handleSwipeStep(1), isTrue);
      expect(tabsCalls, 1);
    });
  });

  group('AppSegmentedPillBar horizontal swipe switching', () {
    testWidgets('switches Forums Topics <-> Posts on horizontal swipe', (
      tester,
    ) async {
      final controller = AppHorizontalSwipeController();
      var selected = 'topics';
      var callbackCount = 0;

      await tester.pumpWidget(
        _wrapTestApp(
          StatefulBuilder(
            builder: (context, setState) {
              return AppHorizontalSwipeScope(
                controller: controller,
                child: Scaffold(
                  body: AppHorizontalSwipeDetector(
                    child: Column(
                      children: [
                        AppSegmentedPillBar<String>(
                          options: const [
                            AppSegmentedPillOption(
                              value: 'topics',
                              label: 'Topics',
                            ),
                            AppSegmentedPillOption(
                              value: 'posts',
                              label: 'Posts',
                            ),
                          ],
                          selectedValue: selected,
                          onSelected: (next) {
                            callbackCount++;
                            setState(() => selected = next);
                          },
                        ),
                        Expanded(
                          child: Container(
                            key: const ValueKey('swipe_body'),
                            alignment: Alignment.center,
                            child: Text('Mode: $selected'),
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

      expect(find.text('Mode: topics'), findsOneWidget);

      // Swipe left-to-right at first tab stays on Topics with no callback.
      await tester.drag(
        find.byKey(const ValueKey('swipe_body')),
        const Offset(120, 0),
      );
      await tester.pumpAndSettle();
      expect(selected, 'topics');
      expect(callbackCount, 0);

      // Swipe right-to-left switches Topics -> Posts.
      await tester.drag(
        find.byKey(const ValueKey('swipe_body')),
        const Offset(-120, 0),
      );
      await tester.pumpAndSettle();
      expect(selected, 'posts');
      expect(callbackCount, 1);
      expect(find.text('Mode: posts'), findsOneWidget);

      // Swipe right-to-left at last tab stays on Posts with no extra callback.
      await tester.drag(
        find.byKey(const ValueKey('swipe_body')),
        const Offset(-120, 0),
      );
      await tester.pumpAndSettle();
      expect(selected, 'posts');
      expect(callbackCount, 1);

      // Swipe left-to-right switches Posts -> Topics.
      await tester.drag(
        find.byKey(const ValueKey('swipe_body')),
        const Offset(120, 0),
      );
      await tester.pumpAndSettle();
      expect(selected, 'topics');
      expect(callbackCount, 2);
    });

    testWidgets('switches Popular Archive Day <-> Week <-> Month', (
      tester,
    ) async {
      final controller = AppHorizontalSwipeController();
      var scale = 'day';

      await tester.pumpWidget(
        _wrapTestApp(
          StatefulBuilder(
            builder: (context, setState) {
              return AppHorizontalSwipeScope(
                controller: controller,
                child: Scaffold(
                  body: AppHorizontalSwipeDetector(
                    child: Column(
                      children: [
                        AppSegmentedPillBar<String>(
                          options: const [
                            AppSegmentedPillOption(value: 'day', label: 'Day'),
                            AppSegmentedPillOption(
                              value: 'week',
                              label: 'Week',
                            ),
                            AppSegmentedPillOption(
                              value: 'month',
                              label: 'Month',
                            ),
                          ],
                          selectedValue: scale,
                          onSelected: (next) => setState(() => scale = next),
                        ),
                        Expanded(
                          child: Container(
                            key: const ValueKey('popular_body'),
                            alignment: Alignment.center,
                            child: Text('Scale: $scale'),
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

      final body = find.byKey(const ValueKey('popular_body'));
      await tester.drag(body, const Offset(-120, 0));
      await tester.pumpAndSettle();
      expect(scale, 'week');

      await tester.drag(body, const Offset(-120, 0));
      await tester.pumpAndSettle();
      expect(scale, 'month');

      await tester.drag(body, const Offset(120, 0));
      await tester.pumpAndSettle();
      expect(scale, 'week');

      await tester.drag(body, const Offset(120, 0));
      await tester.pumpAndSettle();
      expect(scale, 'day');
    });
  });

  group('ListingFilterChipStrip horizontal swipe switching', () {
    testWidgets(
      'default constructor steps Bans / Tags / Pools filter options',
      (tester) async {
        final controller = AppHorizontalSwipeController();
        var filter = 'all';

        await tester.pumpWidget(
          _wrapTestApp(
            StatefulBuilder(
              builder: (context, setState) {
                return AppHorizontalSwipeScope(
                  controller: controller,
                  child: Scaffold(
                    body: AppHorizontalSwipeDetector(
                      child: Column(
                        children: [
                          ListingTopFilterBar(
                            child: ListingFilterChipStrip<String>(
                              options: const [
                                ListingFilterOption(value: 'all', label: 'All'),
                                ListingFilterOption(
                                  value: 'active',
                                  label: 'Active',
                                ),
                                ListingFilterOption(
                                  value: 'expired',
                                  label: 'Expired',
                                ),
                              ],
                              selectedValue: filter,
                              onSelected: (next) =>
                                  setState(() => filter = next),
                            ),
                          ),
                          Expanded(
                            child: Container(
                              key: const ValueKey('bans_body'),
                              alignment: Alignment.center,
                              child: Text('Filter: $filter'),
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

        final body = find.byKey(const ValueKey('bans_body'));
        expect(filter, 'all');

        await tester.drag(body, const Offset(-120, 0));
        await tester.pumpAndSettle();
        expect(filter, 'active');

        await tester.drag(body, const Offset(-120, 0));
        await tester.pumpAndSettle();
        expect(filter, 'expired');

        await tester.drag(body, const Offset(120, 0));
        await tester.pumpAndSettle();
        expect(filter, 'active');
      },
    );

    testWidgets(
      '.chips() steps ChoiceChips while ignoring trailing FilterChip dropdown',
      (tester) async {
        final controller = AppHorizontalSwipeController();
        var selectedQueue = 'unclaimed';
        var dropdownOpened = 0;

        await tester.pumpWidget(
          _wrapTestApp(
            StatefulBuilder(
              builder: (context, setState) {
                return AppHorizontalSwipeScope(
                  controller: controller,
                  child: Scaffold(
                    body: AppHorizontalSwipeDetector(
                      child: Column(
                        children: [
                          ListingTopFilterBar(
                            child: ListingFilterChipStrip<void>.chips(
                              chips: [
                                ChoiceChip(
                                  label: const Text('Unclaimed'),
                                  selected: selectedQueue == 'unclaimed',
                                  onSelected: (_) => setState(
                                    () => selectedQueue = 'unclaimed',
                                  ),
                                ),
                                ChoiceChip(
                                  label: const Text('Pending'),
                                  selected: selectedQueue == 'pending',
                                  onSelected: (_) =>
                                      setState(() => selectedQueue = 'pending'),
                                ),
                                ChoiceChip(
                                  label: const Text('Resolved'),
                                  selected: selectedQueue == 'resolved',
                                  onSelected: (_) => setState(
                                    () => selectedQueue = 'resolved',
                                  ),
                                ),
                                FilterChip(
                                  label: const Text('Type: All'),
                                  selected: false,
                                  onSelected: (_) => dropdownOpened++,
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: Container(
                              key: const ValueKey('staff_queue_body'),
                              alignment: Alignment.center,
                              child: Text('Queue: $selectedQueue'),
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

        final body = find.byKey(const ValueKey('staff_queue_body'));
        await tester.drag(body, const Offset(-120, 0));
        await tester.pumpAndSettle();
        expect(selectedQueue, 'pending');

        await tester.drag(body, const Offset(-120, 0));
        await tester.pumpAndSettle();
        expect(selectedQueue, 'resolved');

        // Swiping past last ChoiceChip must not activate trailing FilterChip.
        await tester.drag(body, const Offset(-120, 0));
        await tester.pumpAndSettle();
        expect(selectedQueue, 'resolved');
        expect(dropdownOpened, 0);

        await tester.drag(body, const Offset(120, 0));
        await tester.pumpAndSettle();
        expect(selectedQueue, 'pending');
      },
    );

    testWidgets('.chips() steps mutually exclusive FilterChips', (
      tester,
    ) async {
      final controller = AppHorizontalSwipeController();
      var selected = 'all';

      await tester.pumpWidget(
        _wrapTestApp(
          StatefulBuilder(
            builder: (context, setState) {
              return AppHorizontalSwipeScope(
                controller: controller,
                child: Scaffold(
                  body: AppHorizontalSwipeDetector(
                    child: Column(
                      children: [
                        ListingFilterChipStrip<void>.chips(
                          chips: [
                            FilterChip(
                              label: const Text('All'),
                              selected: selected == 'all',
                              onSelected: (_) =>
                                  setState(() => selected = 'all'),
                            ),
                            FilterChip(
                              label: const Text('Series'),
                              selected: selected == 'series',
                              onSelected: (_) =>
                                  setState(() => selected = 'series'),
                            ),
                            FilterChip(
                              label: const Text('Collection'),
                              selected: selected == 'collection',
                              onSelected: (_) =>
                                  setState(() => selected = 'collection'),
                            ),
                          ],
                        ),
                        Expanded(
                          child: Container(
                            key: const ValueKey('filter_chips_body'),
                            alignment: Alignment.center,
                            child: Text('Category: $selected'),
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

      final body = find.byKey(const ValueKey('filter_chips_body'));
      await tester.drag(body, const Offset(-120, 0));
      await tester.pumpAndSettle();
      expect(selected, 'series');

      await tester.drag(body, const Offset(-120, 0));
      await tester.pumpAndSettle();
      expect(selected, 'collection');
    });

    testWidgets(
      '.chips() with 0-selected dropdown FilterChips falls through to pager',
      (tester) async {
        final controller = AppHorizontalSwipeController();
        var page = 1;
        var sheetOpened = 0;

        await tester.pumpWidget(
          _wrapTestApp(
            StatefulBuilder(
              builder: (context, setState) {
                return AppHorizontalSwipeScope(
                  controller: controller,
                  child: Scaffold(
                    body: AppHorizontalSwipeDetector(
                      child: Stack(
                        children: [
                          Column(
                            children: [
                              ListingFilterChipStrip<void>.chips(
                                chips: [
                                  FilterChip(
                                    label: const Text('Status: All'),
                                    selected: false,
                                    onSelected: (_) => sheetOpened++,
                                  ),
                                  FilterChip(
                                    label: const Text('Type: All'),
                                    selected: false,
                                    onSelected: (_) => sheetOpened++,
                                  ),
                                ],
                              ),
                              Expanded(
                                child: Container(
                                  key: const ValueKey('tickets_body'),
                                  alignment: Alignment.center,
                                  child: Text('Page $page'),
                                ),
                              ),
                            ],
                          ),
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: ListingFloatingBottomActions(
                              pager: ListingPagerBar(
                                page: page,
                                canGoPrevious: page > 1,
                                canGoNext: page < 3,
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

        await tester.drag(
          find.byKey(const ValueKey('tickets_body')),
          const Offset(-120, 0),
        );
        await tester.pumpAndSettle();
        expect(page, 2);
        expect(sheetOpened, 0);
      },
    );
  });

  group('Priority resolution & pager fallback', () {
    testWidgets(
      'Forums-style screen (modeTabs + filterChips + pager) switches modeTabs first',
      (tester) async {
        final swipeController = AppHorizontalSwipeController();
        final searchController = TextEditingController();
        addTearDown(searchController.dispose);

        var mode = 'topics';
        var category = 'all';
        var page = 2;

        await tester.pumpWidget(
          _wrapTestApp(
            StatefulBuilder(
              builder: (context, setState) {
                return AppHorizontalSwipeScope(
                  controller: swipeController,
                  child: Scaffold(
                    body: AppHorizontalSwipeDetector(
                      child: Stack(
                        children: [
                          Column(
                            children: [
                              AppSegmentedPillBar<String>(
                                options: const [
                                  AppSegmentedPillOption(
                                    value: 'topics',
                                    label: 'Topics',
                                  ),
                                  AppSegmentedPillOption(
                                    value: 'posts',
                                    label: 'Posts',
                                  ),
                                ],
                                selectedValue: mode,
                                onSelected: (next) =>
                                    setState(() => mode = next),
                              ),
                              ListingTopFilterBar(
                                child: ListingFilterChipStrip<String>(
                                  options: const [
                                    ListingFilterOption(
                                      value: 'all',
                                      label: 'All',
                                    ),
                                    ListingFilterOption(
                                      value: 'general',
                                      label: 'General',
                                    ),
                                  ],
                                  selectedValue: category,
                                  onSelected: (next) =>
                                      setState(() => category = next),
                                ),
                              ),
                              Expanded(
                                child: Container(
                                  key: const ValueKey('forums_body'),
                                  alignment: Alignment.center,
                                  child: Text('$mode / $category / p$page'),
                                ),
                              ),
                            ],
                          ),
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: ListingBottomSearchDock(
                              controller: searchController,
                              hintText: 'Search forums',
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

        final body = find.byKey(const ValueKey('forums_body'));

        // Swipe right-to-left switches pager first (Page 2 -> 3) on paginated
        // screens, not modeTabs or filters.
        await tester.drag(body, const Offset(-120, 0));
        await tester.pumpAndSettle();
        expect(mode, 'topics');
        expect(category, 'all');
        expect(page, 3);

        // Swipe left-to-right switches pager back (Page 3 -> 2).
        await tester.drag(body, const Offset(120, 0));
        await tester.pumpAndSettle();
        expect(mode, 'topics');
        expect(category, 'all');
        expect(page, 2);

        // Swipe left-to-right again reaches Page 1; swiping past Page 1 does
        // NOT fall through to modeTabs or filters while pager is active.
        await tester.drag(body, const Offset(120, 0));
        await tester.pumpAndSettle();
        expect(page, 1);

        await tester.drag(body, const Offset(120, 0));
        await tester.pumpAndSettle();
        expect(mode, 'topics');
        expect(category, 'all');
        expect(page, 1);
      },
    );

    testWidgets(
      'falls back to ListingBottomSearchDock pager on tab-less listing screens',
      (tester) async {
        final swipeController = AppHorizontalSwipeController();
        final searchController = TextEditingController();
        addTearDown(searchController.dispose);

        var page = 1;

        await tester.pumpWidget(
          _wrapTestApp(
            StatefulBuilder(
              builder: (context, setState) {
                return AppHorizontalSwipeScope(
                  controller: swipeController,
                  child: Scaffold(
                    body: AppHorizontalSwipeDetector(
                      child: Stack(
                        children: [
                          Container(
                            key: const ValueKey('comments_body'),
                            alignment: Alignment.center,
                            child: Text('Comments page $page'),
                          ),
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: ListingBottomSearchDock(
                              controller: searchController,
                              hintText: 'Search comments',
                              onSubmitted: (_) {},
                              pager: ListingPagerBar(
                                page: page,
                                canGoPrevious: page > 1,
                                canGoNext: page < 3,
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

        final body = find.byKey(const ValueKey('comments_body'));
        // On page 1, swipe left-to-right does nothing.
        await tester.drag(body, const Offset(120, 0));
        await tester.pumpAndSettle();
        expect(page, 1);

        // Swipe right-to-left goes to page 2.
        await tester.drag(body, const Offset(-120, 0));
        await tester.pumpAndSettle();
        expect(page, 2);

        // Swipe left-to-right returns to page 1.
        await tester.drag(body, const Offset(120, 0));
        await tester.pumpAndSettle();
        expect(page, 1);
      },
    );

    testWidgets(
      'falls back to ListingFloatingBottomActions pager on searchless screens',
      (tester) async {
        final swipeController = AppHorizontalSwipeController();
        var page = 1;

        await tester.pumpWidget(
          _wrapTestApp(
            StatefulBuilder(
              builder: (context, setState) {
                return AppHorizontalSwipeScope(
                  controller: swipeController,
                  child: Scaffold(
                    body: AppHorizontalSwipeDetector(
                      child: Stack(
                        children: [
                          Container(
                            key: const ValueKey('changes_body'),
                            alignment: Alignment.center,
                            child: Text('Changes page $page'),
                          ),
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: ListingFloatingBottomActions(
                              pager: ListingPagerBar(
                                page: page,
                                canGoPrevious: page > 1,
                                canGoNext: page < 3,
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

        final body = find.byKey(const ValueKey('changes_body'));
        await tester.drag(body, const Offset(-120, 0));
        await tester.pumpAndSettle();
        expect(page, 2);

        await tester.drag(body, const Offset(120, 0));
        await tester.pumpAndSettle();
        expect(page, 1);
      },
    );

    testWidgets(
      'route safety: covered route tabs do not hijack pushed route swipe',
      (tester) async {
        _setViewportSize(tester, const Size(412, 915));
        final sharedController = AppHorizontalSwipeController();
        var rootTab = 'topics';
        var detailPage = 1;

        await tester.pumpWidget(
          AppHorizontalSwipeScope(
            controller: sharedController,
            child: MaterialApp(
              theme: buildAppTheme(brightness: Brightness.light),
              home: StatefulBuilder(
                builder: (context, setState) {
                  return Scaffold(
                    body: AppHorizontalSwipeDetector(
                      child: Column(
                        children: [
                          AppSegmentedPillBar<String>(
                            options: const [
                              AppSegmentedPillOption(
                                value: 'topics',
                                label: 'Topics',
                              ),
                              AppSegmentedPillOption(
                                value: 'posts',
                                label: 'Posts',
                              ),
                            ],
                            selectedValue: rootTab,
                            onSelected: (next) =>
                                setState(() => rootTab = next),
                          ),
                          Expanded(
                            child: Center(
                              child: FilledButton(
                                key: const ValueKey('open_detail_route'),
                                onPressed: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) => StatefulBuilder(
                                        builder: (context, setDetailState) {
                                          return Scaffold(
                                            body: AppHorizontalSwipeDetector(
                                              child: Stack(
                                                children: [
                                                  Container(
                                                    key: const ValueKey(
                                                      'detail_body',
                                                    ),
                                                    alignment: Alignment.center,
                                                    child: Text(
                                                      'Detail page $detailPage',
                                                    ),
                                                  ),
                                                  Positioned(
                                                    left: 0,
                                                    right: 0,
                                                    bottom: 0,
                                                    child: ListingFloatingBottomActions(
                                                      pager: ListingPagerBar(
                                                        page: detailPage,
                                                        canGoPrevious:
                                                            detailPage > 1,
                                                        canGoNext:
                                                            detailPage < 4,
                                                        onPrevious: () =>
                                                            setDetailState(
                                                              () =>
                                                                  detailPage--,
                                                            ),
                                                        onNext: () =>
                                                            setDetailState(
                                                              () =>
                                                                  detailPage++,
                                                            ),
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                  );
                                },
                                child: const Text('Open detail'),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        );

        // Push detail route on top of root route.
        await tester.tap(find.byKey(const ValueKey('open_detail_route')));
        await tester.pumpAndSettle();

        // Swipe on detail route advances detailPage without touching covered rootTab.
        await tester.drag(
          find.byKey(const ValueKey('detail_body')),
          const Offset(-120, 0),
        );
        await tester.pumpAndSettle();
        expect(detailPage, 2);
        expect(rootTab, 'topics');

        // Pop back to root route; rootTab resumes handling swipes.
        Navigator.of(tester.element(find.byKey(const ValueKey('detail_body'))))
            .pop();
        await tester.pumpAndSettle();

        await tester.drag(
          find.byKey(const ValueKey('open_detail_route')),
          const Offset(-120, 0),
        );
        await tester.pumpAndSettle();
        expect(rootTab, 'posts');
      },
    );
  });

  group('Gesture arena, vertical scroll, diagonal guard, and edge exclusion', () {
    testWidgets('inner horizontal ListView wins drags without switching tabs', (
      tester,
    ) async {
      final swipeController = AppHorizontalSwipeController();
      final horizontalScrollController = ScrollController();
      addTearDown(horizontalScrollController.dispose);
      var selected = 'all';

      await tester.pumpWidget(
        _wrapTestApp(
          StatefulBuilder(
            builder: (context, setState) {
              return AppHorizontalSwipeScope(
                controller: swipeController,
                child: Scaffold(
                  body: AppHorizontalSwipeDetector(
                    child: Column(
                      children: [
                        ListingFilterChipStrip<String>(
                          options: const [
                            ListingFilterOption(value: 'all', label: 'All'),
                            ListingFilterOption(
                              value: 'series',
                              label: 'Series',
                            ),
                          ],
                          selectedValue: selected,
                          onSelected: (next) => setState(() => selected = next),
                        ),
                        SizedBox(
                          height: 140,
                          child: ListView.builder(
                            key: const ValueKey('inner_horizontal_strip'),
                            controller: horizontalScrollController,
                            scrollDirection: Axis.horizontal,
                            itemCount: 15,
                            itemBuilder: (_, index) => SizedBox(
                              width: 120,
                              child: Card(
                                child: Center(child: Text('Item $index')),
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          child: Container(
                            key: const ValueKey('outer_content'),
                            color: Colors.transparent,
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

      // Dragging the inner horizontal ListView scrolls it and does NOT switch tabs.
      await tester.drag(
        find.byKey(const ValueKey('inner_horizontal_strip')),
        const Offset(-160, 0),
      );
      await tester.pumpAndSettle();
      expect(horizontalScrollController.offset, greaterThan(0));
      expect(selected, 'all');

      // Dragging the outer content area DOES switch tabs.
      await tester.drag(
        find.byKey(const ValueKey('outer_content')),
        const Offset(-120, 0),
      );
      await tester.pumpAndSettle();
      expect(selected, 'series');
    });

    testWidgets('vertical and diagonal drags do not switch tabs', (
      tester,
    ) async {
      final swipeController = AppHorizontalSwipeController();
      final verticalController = ScrollController();
      addTearDown(verticalController.dispose);
      var selected = 'day';

      await tester.pumpWidget(
        _wrapTestApp(
          StatefulBuilder(
            builder: (context, setState) {
              return AppHorizontalSwipeScope(
                controller: swipeController,
                child: Scaffold(
                  body: AppHorizontalSwipeDetector(
                    child: Column(
                      children: [
                        AppSegmentedPillBar<String>(
                          options: const [
                            AppSegmentedPillOption(value: 'day', label: 'Day'),
                            AppSegmentedPillOption(
                              value: 'week',
                              label: 'Week',
                            ),
                          ],
                          selectedValue: selected,
                          onSelected: (next) => setState(() => selected = next),
                        ),
                        Expanded(
                          child: ListView.builder(
                            key: const ValueKey('vertical_list'),
                            controller: verticalController,
                            itemCount: 40,
                            itemBuilder: (_, index) =>
                                ListTile(title: Text('Row $index')),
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

      final listFinder = find.byKey(const ValueKey('vertical_list'));

      // Pure vertical drag scrolls vertically and does not switch tabs.
      await tester.drag(listFinder, const Offset(0, -180));
      await tester.pumpAndSettle();
      expect(verticalController.offset, greaterThan(0));
      expect(selected, 'day');

      // Diagonal drag (|dx| = 80, |dy| = 70 -> ratio ~1.14 < 1.8) scrolls
      // vertically smoothly (passive Listener never steals the Gesture Arena!)
      // and does not switch tabs.
      final offsetBeforeDiagonal = verticalController.offset;
      await tester.drag(listFinder, const Offset(-80, -70));
      await tester.pumpAndSettle();
      expect(verticalController.offset, greaterThan(offsetBeforeDiagonal));
      expect(selected, 'day');

      // Deliberate horizontal drag (|dx| = 120, |dy| = 10 -> ratio 12 >= 1.8) switches tabs.
      await tester.drag(listFinder, const Offset(-120, -10));
      await tester.pumpAndSettle();
      expect(selected, 'week');
    });

    testWidgets(
      'edge exclusion preserves phone drawer edge-swipe on left and ignores right edge',
      (tester) async {
        _setViewportSize(tester, const Size(412, 915));
        final steps = <int>[];
        final scaffoldKey = GlobalKey<ScaffoldState>();

        await tester.pumpWidget(
          _wrapTestApp(
            Scaffold(
              key: scaffoldKey,
              drawerEdgeDragWidth: 28,
              drawer: const Drawer(child: Center(child: Text('Nav Drawer'))),
              body: AppHorizontalSwipeDetector(
                excludeScreenEdges: true,
                edgeExclusionWidth: 28.0,
                onStep: steps.add,
                child: Container(
                  key: const ValueKey('edge_test_body'),
                  color: Colors.transparent,
                ),
              ),
            ),
          ),
        );

        // Drag from left screen edge (x = 10 < 28) opens drawer without firing onStep.
        await tester.dragFrom(const Offset(10, 400), const Offset(180, 0));
        await tester.pumpAndSettle();
        expect(scaffoldKey.currentState?.isDrawerOpen, isTrue);
        expect(steps, isEmpty);

        // Close drawer.
        scaffoldKey.currentState?.closeDrawer();
        await tester.pumpAndSettle();
        expect(scaffoldKey.currentState?.isDrawerOpen, isFalse);

        // Drag from right screen edge (x = 402 > 412 - 28 = 384) is ignored.
        await tester.dragFrom(const Offset(402, 400), const Offset(-160, 0));
        await tester.pumpAndSettle();
        expect(steps, isEmpty);

        // Drag from middle of screen (x = 200) triggers onStep(1).
        await tester.dragFrom(const Offset(200, 400), const Offset(-120, 0));
        await tester.pumpAndSettle();
        expect(steps, [1]);
      },
    );

    testWidgets(
      'enabled: false completely disables horizontal swipe detection',
      (tester) async {
        final steps = <int>[];

        await tester.pumpWidget(
          _wrapTestApp(
            Scaffold(
              body: AppHorizontalSwipeDetector(
                enabled: false,
                onStep: steps.add,
                child: Container(
                  key: const ValueKey('disabled_body'),
                  color: Colors.transparent,
                ),
              ),
            ),
          ),
        );

        await tester.drag(
          find.byKey(const ValueKey('disabled_body')),
          const Offset(-140, 0),
        );
        await tester.pumpAndSettle();
        expect(steps, isEmpty);
      },
    );
  });
}
