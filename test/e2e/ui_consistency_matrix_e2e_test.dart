import 'package:e305/data/accounts/user_permissions.dart';
import 'package:e305/ui/community/forums_screen.dart';
import 'package:e305/ui/community/pools_screen.dart';
import 'package:e305/ui/listings/activity_listings_screens.dart';
import 'package:e305/ui/listings/discovery_listings_screens.dart';
import 'package:e305/ui/listings/listing_scaffold_widgets.dart';
import 'package:e305/ui/listings/social_listings_screens.dart';
import 'package:e305/ui/post_viewer/post_viewer_screen.dart';
import 'package:e305/ui/search/search_screen.dart';
import 'package:e305/ui/widgets/bottom_chrome.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'harness/e2e_app_harness.dart';

class _MatrixCondition {
  const _MatrixCondition({
    required this.themeMode,
    required this.useAmoledDark,
    required this.surfaceSize,
    required this.textScaler,
    required this.label,
  });

  final ThemeMode themeMode;
  final bool useAmoledDark;
  final Size surfaceSize;
  final TextScaler textScaler;
  final String label;
}

const List<_MatrixCondition> _matrix12 = [
  _MatrixCondition(
    themeMode: ThemeMode.light,
    useAmoledDark: false,
    surfaceSize: Size(320, 568),
    textScaler: TextScaler.linear(1.0),
    label: 'Light 320x568 1.0x',
  ),
  _MatrixCondition(
    themeMode: ThemeMode.light,
    useAmoledDark: false,
    surfaceSize: Size(320, 568),
    textScaler: TextScaler.linear(2.0),
    label: 'Light 320x568 2.0x',
  ),
  _MatrixCondition(
    themeMode: ThemeMode.light,
    useAmoledDark: false,
    surfaceSize: Size(412, 915),
    textScaler: TextScaler.linear(1.0),
    label: 'Light 412x915 1.0x',
  ),
  _MatrixCondition(
    themeMode: ThemeMode.light,
    useAmoledDark: false,
    surfaceSize: Size(412, 915),
    textScaler: TextScaler.linear(2.0),
    label: 'Light 412x915 2.0x',
  ),
  _MatrixCondition(
    themeMode: ThemeMode.dark,
    useAmoledDark: false,
    surfaceSize: Size(320, 568),
    textScaler: TextScaler.linear(1.0),
    label: 'Dark 320x568 1.0x',
  ),
  _MatrixCondition(
    themeMode: ThemeMode.dark,
    useAmoledDark: false,
    surfaceSize: Size(320, 568),
    textScaler: TextScaler.linear(2.0),
    label: 'Dark 320x568 2.0x',
  ),
  _MatrixCondition(
    themeMode: ThemeMode.dark,
    useAmoledDark: false,
    surfaceSize: Size(412, 915),
    textScaler: TextScaler.linear(1.0),
    label: 'Dark 412x915 1.0x',
  ),
  _MatrixCondition(
    themeMode: ThemeMode.dark,
    useAmoledDark: false,
    surfaceSize: Size(412, 915),
    textScaler: TextScaler.linear(2.0),
    label: 'Dark 412x915 2.0x',
  ),
  _MatrixCondition(
    themeMode: ThemeMode.dark,
    useAmoledDark: true,
    surfaceSize: Size(320, 568),
    textScaler: TextScaler.linear(1.0),
    label: 'AMOLED 320x568 1.0x',
  ),
  _MatrixCondition(
    themeMode: ThemeMode.dark,
    useAmoledDark: true,
    surfaceSize: Size(320, 568),
    textScaler: TextScaler.linear(2.0),
    label: 'AMOLED 320x568 2.0x',
  ),
  _MatrixCondition(
    themeMode: ThemeMode.dark,
    useAmoledDark: true,
    surfaceSize: Size(412, 915),
    textScaler: TextScaler.linear(1.0),
    label: 'AMOLED 412x915 1.0x',
  ),
  _MatrixCondition(
    themeMode: ThemeMode.dark,
    useAmoledDark: true,
    surfaceSize: Size(412, 915),
    textScaler: TextScaler.linear(2.0),
    label: 'AMOLED 412x915 2.0x',
  ),
];

bool _isAllowedSearchBarIconButton(Element element, IconButton button) {
  if (button.key == const ValueKey('drawer_menu_button') ||
      button.key == const ValueKey('clear_search_button') ||
      button.key == const ValueKey('listing_search_clear_button')) {
    return true;
  }
  final loc = MaterialLocalizations.of(element);
  final rawTooltip = button.tooltip ?? '';
  if (rawTooltip == loc.openAppDrawerTooltip ||
      rawTooltip == loc.backButtonTooltip ||
      rawTooltip == 'Open navigation menu' ||
      rawTooltip == 'Back' ||
      rawTooltip == 'Navigate up') {
    return true;
  }
  final tooltip = rawTooltip.toLowerCase();
  if (rawTooltip == 'Clear search' || tooltip == 'clear') {
    return true;
  }
  final icon = button.icon;
  if (icon is Icon &&
      (icon.icon == Icons.refresh ||
          icon.icon == Icons.refresh_rounded ||
          icon.icon == Icons.refresh_outlined ||
          icon.icon == Icons.send_rounded)) {
    return true;
  }
  return false;
}

Future<void> _expectSearchBarPlacementCompliant(
  WidgetTester tester, {
  required String contextLabel,
  Finder? searchBarFinder,
  List<Key> expectedAbovePillKeys = const [],
}) async {
  final barFinder = searchBarFinder ?? find.byType(SearchBar);
  expect(
    barFinder,
    findsOneWidget,
    reason: '$contextLabel: expected SearchBar to be present',
  );

  void checkBarDescendants(String phase) {
    final barButtons = find.descendant(
      of: barFinder,
      matching: find.byWidgetPredicate(
        (w) =>
            w is IconButton ||
            w is PopupMenuButton ||
            w is ListingCreateButton ||
            w is TextButton ||
            w is ActionChip ||
            w is FilterChip ||
            w is ChoiceChip ||
            w is InputChip ||
            w is MenuAnchor ||
            w is OutlinedButton ||
            w is FilledButton ||
            w is ElevatedButton ||
            w is DropdownButton ||
            w is SegmentedButton,
      ),
    );
    for (final element in barButtons.evaluate()) {
      final widget = element.widget;
      expect(
        widget,
        isNot(isA<PopupMenuButton>()),
        reason:
            '$contextLabel ($phase): PopupMenuButton forbidden inside SearchBar',
      );
      expect(
        widget,
        isNot(isA<ListingCreateButton>()),
        reason:
            '$contextLabel ($phase): ListingCreateButton forbidden inside SearchBar',
      );
      expect(
        widget,
        isNot(isA<TextButton>()),
        reason: '$contextLabel ($phase): TextButton forbidden inside SearchBar',
      );
      expect(
        widget,
        isNot(isA<ActionChip>()),
        reason: '$contextLabel ($phase): ActionChip forbidden inside SearchBar',
      );
      expect(
        widget,
        isNot(isA<FilterChip>()),
        reason: '$contextLabel ($phase): FilterChip forbidden inside SearchBar',
      );
      expect(
        widget,
        isNot(isA<ChoiceChip>()),
        reason: '$contextLabel ($phase): ChoiceChip forbidden inside SearchBar',
      );
      expect(
        widget,
        isNot(isA<InputChip>()),
        reason: '$contextLabel ($phase): InputChip forbidden inside SearchBar',
      );
      expect(
        widget,
        isNot(isA<MenuAnchor>()),
        reason: '$contextLabel ($phase): MenuAnchor forbidden inside SearchBar',
      );
      expect(
        widget,
        isNot(isA<OutlinedButton>()),
        reason:
            '$contextLabel ($phase): OutlinedButton forbidden inside SearchBar',
      );
      expect(
        widget,
        isNot(isA<FilledButton>()),
        reason:
            '$contextLabel ($phase): FilledButton forbidden inside SearchBar',
      );
      expect(
        widget,
        isNot(isA<ElevatedButton>()),
        reason:
            '$contextLabel ($phase): ElevatedButton forbidden inside SearchBar',
      );
      expect(
        widget is DropdownButton,
        isFalse,
        reason:
            '$contextLabel ($phase): DropdownButton forbidden inside SearchBar',
      );
      expect(
        widget is SegmentedButton,
        isFalse,
        reason:
            '$contextLabel ($phase): SegmentedButton forbidden inside SearchBar',
      );
      if (widget is IconButton) {
        expect(
          _isAllowedSearchBarIconButton(element, widget),
          isTrue,
          reason:
              '$contextLabel ($phase): Disallowed IconButton inside SearchBar '
              '(key=${widget.key}, tooltip=${widget.tooltip})',
        );
      }
    }
  }

  checkBarDescendants('initial');

  // Verify clear button appears inside SearchBar when text is entered.
  final currentText =
      tester.widget<SearchBar>(barFinder).controller?.text ?? '';
  if (currentText.isEmpty) {
    await tester.enterText(barFinder, 'fox');
    await tester.pump();
    checkBarDescendants('with_text');
    await tester.enterText(barFinder, '');
    await tester.pump();
  }

  final pillFinder = find.byType(AppActionPill);
  if (expectedAbovePillKeys.isNotEmpty) {
    expect(
      pillFinder,
      findsWidgets,
      reason: '$contextLabel: expected AppActionPill above SearchBar',
    );
  }
  if (pillFinder.evaluate().isNotEmpty) {
    final activePill = pillFinder.last;
    expect(
      tester.getRect(activePill).bottom,
      lessThanOrEqualTo(tester.getRect(barFinder).top + 0.5),
      reason: '$contextLabel: AppActionPill must sit above SearchBar',
    );
    for (final key in expectedAbovePillKeys) {
      final actionFinder = find.byKey(key);
      expect(
        find.descendant(of: activePill, matching: actionFinder),
        findsOneWidget,
        reason: '$contextLabel: expected $key inside AppActionPill',
      );
      expect(
        find.descendant(of: barFinder, matching: actionFinder),
        findsNothing,
        reason: '$contextLabel: $key must NOT be inside SearchBar',
      );
    }
  }
}

void _expectBottomChromeSizingUniform(
  WidgetTester tester, {
  required String contextLabel,
  bool checkFilterBadgeAlignment = false,
}) {
  final pillFinder = find.byType(AppActionPill);
  expect(
    pillFinder,
    findsWidgets,
    reason: '$contextLabel: AppActionPill must be present',
  );
  final activePill = pillFinder.last;
  expect(
    tester.getSize(activePill).height,
    greaterThanOrEqualTo(48.0),
    reason: '$contextLabel: AppActionPill height must be >= 48dp',
  );

  final iconBtnFinder = find.descendant(
    of: activePill,
    matching: find.byType(IconButton),
  );
  final popupBtnFinder = find.descendant(
    of: activePill,
    matching: find.byWidgetPredicate((w) => w is PopupMenuButton),
  );

  final heights = <double>[];
  for (final element in iconBtnFinder.evaluate()) {
    final box = element.renderObject! as RenderBox;
    final button = element.widget as IconButton;
    final isUnscaled = MediaQuery.textScalerOf(element) == TextScaler.noScaling;
    heights.add(box.size.height);
    expect(
      button.visualDensity,
      isNot(VisualDensity.compact),
      reason:
          '$contextLabel: ${button.key} inside AppActionPill must not use VisualDensity.compact',
    );
    expect(
      box.size.width,
      greaterThanOrEqualTo(44.0),
      reason: '$contextLabel: ${element.widget.key} width < 44dp (${box.size})',
    );
    if (isUnscaled) {
      expect(
        box.size.height,
        equals(44.0),
        reason:
            '$contextLabel: ${element.widget.key} height != 44dp (${box.size})',
      );
    } else {
      expect(
        box.size.height,
        greaterThanOrEqualTo(44.0),
        reason:
            '$contextLabel: ${element.widget.key} height < 44dp (${box.size})',
      );
    }
  }
  for (final element in popupBtnFinder.evaluate()) {
    final box = element.renderObject! as RenderBox;
    final popup = element.widget as PopupMenuButton<dynamic>;
    final isUnscaled = MediaQuery.textScalerOf(element) == TextScaler.noScaling;
    heights.add(box.size.height);
    expect(
      popup.padding,
      equals(EdgeInsets.zero),
      reason:
          '$contextLabel: ${popup.key} PopupMenuButton inside AppActionPill must use padding: EdgeInsets.zero',
    );
    expect(
      box.size.width,
      greaterThanOrEqualTo(44.0),
      reason:
          '$contextLabel: ${element.widget.key} PopupMenuButton width < 44dp (${box.size})',
    );
    if (isUnscaled) {
      expect(
        box.size.height,
        equals(44.0),
        reason:
            '$contextLabel: ${element.widget.key} PopupMenuButton height != 44dp (${box.size})',
      );
    } else {
      expect(
        box.size.height,
        greaterThanOrEqualTo(44.0),
        reason:
            '$contextLabel: ${element.widget.key} PopupMenuButton height < 44dp (${box.size})',
      );
    }
  }
  if (heights.isNotEmpty) {
    final rounded = heights.map((h) => h.roundToDouble()).toSet();
    expect(
      rounded.length,
      lessThanOrEqualTo(1),
      reason: '$contextLabel: AppActionPill button heights mismatch: $heights',
    );
  }

  if (checkFilterBadgeAlignment) {
    final filterBtn = find.descendant(
      of: activePill,
      matching: find.byKey(const ValueKey('filters_button')),
    );
    final saveBtn = find.descendant(
      of: activePill,
      matching: find.byKey(const ValueKey('save_search_button')),
    );
    if (filterBtn.evaluate().isNotEmpty && saveBtn.evaluate().isNotEmpty) {
      final filterRect = tester.getRect(filterBtn);
      final saveRect = tester.getRect(saveBtn);
      expect(
        (filterRect.center.dy - saveRect.center.dy).abs(),
        lessThanOrEqualTo(0.5),
        reason:
            '$contextLabel: badged filters_button misaligned vertically vs save_search_button in horizontal AppActionPill',
      );
    }
  }

  final barFinder = find.byType(SearchBar);
  if (barFinder.evaluate().isNotEmpty) {
    final activeBar = barFinder.last;
    expect(
      tester.getSize(activeBar).height,
      greaterThanOrEqualTo(54.0),
      reason: '$contextLabel: SearchBar height < 54dp',
    );
    final barIcons = find.descendant(
      of: activeBar,
      matching: find.byType(IconButton),
    );
    for (final element in barIcons.evaluate()) {
      final box = element.renderObject! as RenderBox;
      expect(
        box.size.width,
        greaterThanOrEqualTo(40.0),
        reason:
            '$contextLabel: SearchBar IconButton ${element.widget.key} width < 40dp',
      );
      expect(
        box.size.height,
        greaterThanOrEqualTo(40.0),
        reason:
            '$contextLabel: SearchBar IconButton ${element.widget.key} height < 40dp',
      );
    }
  }
}

Future<void> _expectDrawerTextConsistent(
  WidgetTester tester, {
  required String contextLabel,
  List<String> expectedLabelsSeen = const [],
}) async {
  final drawerFinder = find.byType(NavigationDrawer);
  expect(
    drawerFinder,
    findsOneWidget,
    reason: '$contextLabel: NavigationDrawer must be open',
  );
  final drawerBox = tester.renderObject<RenderBox>(drawerFinder);
  final drawerCtx = tester.element(drawerFinder);
  final theme = Theme.of(drawerCtx);
  final expectedBodyLarge = theme.textTheme.bodyLarge?.fontSize ?? 16.0;
  final activeScaler = MediaQuery.textScalerOf(drawerCtx);

  final destWeights = <FontWeight?>{};
  final seenLabels = <String>{};

  void verifyItem(
    Finder itemFinder,
    String kind, {
    required bool collectWeights,
  }) {
    for (final element in itemFinder.evaluate()) {
      final singleFinder = find.byWidget(element.widget);
      expect(
        find.descendant(of: singleFinder, matching: find.byType(FittedBox)),
        findsNothing,
        reason:
            '$contextLabel ($kind): drawer item must not wrap text in FittedBox',
      );
      final textFinder = find.descendant(
        of: singleFinder,
        matching: find.byType(Text),
      );
      expect(
        textFinder.evaluate().isNotEmpty,
        isTrue,
        reason: '$contextLabel ($kind): expected label Text inside drawer item',
      );
      for (final textElement in textFinder.evaluate()) {
        final textWidget = textElement.widget as Text;
        if (textWidget.data != null) {
          seenLabels.add(textWidget.data!);
        }
        final richTextFinder = find.descendant(
          of: find.byWidget(textWidget),
          matching: find.byType(RichText),
        );
        expect(
          richTextFinder.evaluate().isNotEmpty,
          isTrue,
          reason:
              '$contextLabel ($kind): expected RichText inside label Text "${textWidget.data}"',
        );
        final paragraph = tester.renderObject<RenderParagraph>(
          richTextFinder.first,
        );
        final style = paragraph.text.style;
        expect(
          style?.fontSize,
          equals(expectedBodyLarge),
          reason:
              '$contextLabel ($kind "${textWidget.data}"): fontSize != bodyLarge ($expectedBodyLarge)',
        );
        expect(
          paragraph.textScaler,
          equals(activeScaler),
          reason:
              '$contextLabel ($kind "${textWidget.data}"): paragraph textScaler mismatch',
        );
        final transform = paragraph.getTransformTo(drawerBox);
        final p0 = MatrixUtils.transformPoint(transform, Offset.zero);
        final p1 = MatrixUtils.transformPoint(transform, const Offset(100, 0));
        final effectiveScaleX = (p1 - p0).distance / 100.0;
        expect(
          MatrixUtils.getAsScale(transform) ?? effectiveScaleX,
          closeTo(1.0, 0.001),
          reason:
              '$contextLabel ($kind "${textWidget.data}"): label visually scaled down ($effectiveScaleX)',
        );
        if (collectWeights) {
          destWeights.add(style?.fontWeight);
        }
      }
    }
  }

  void verifyCurrentViewport() {
    final destinations = find.descendant(
      of: drawerFinder,
      matching: find.byType(NavigationDrawerDestination),
    );
    final tiles = find.descendant(
      of: drawerFinder,
      matching: find.byType(ListTile),
    );
    verifyItem(
      destinations,
      'NavigationDrawerDestination',
      collectWeights: true,
    );
    verifyItem(tiles, 'ListTile', collectWeights: false);
  }

  verifyCurrentViewport();

  final scrollable = find.descendant(
    of: drawerFinder,
    matching: find.byType(Scrollable),
  );
  if (scrollable.evaluate().isNotEmpty) {
    for (var step = 0; step < 8; step++) {
      final pos = tester.state<ScrollableState>(scrollable.first).position;
      if (pos.pixels >= pos.maxScrollExtent - 1.0) break;
      await tester.drag(scrollable.first, const Offset(0, -240));
      await tester.pumpAndSettle();
      expect(
        tester.takeException(),
        isNull,
        reason: '$contextLabel: drawer scroll exception',
      );
      verifyCurrentViewport();
    }
    for (var step = 0; step < 8; step++) {
      final pos = tester.state<ScrollableState>(scrollable.first).position;
      if (pos.pixels <= pos.minScrollExtent + 1.0) break;
      await tester.drag(scrollable.first, const Offset(0, 240));
      await tester.pumpAndSettle();
    }
  }

  expect(
    destWeights.isNotEmpty &&
        destWeights.every((w) => w == FontWeight.w400 || w == FontWeight.w600),
    isTrue,
    reason:
        '$contextLabel: unexpected drawer destination fontWeights $destWeights',
  );
  for (final expected in expectedLabelsSeen) {
    expect(
      seenLabels,
      contains(expected),
      reason:
          '$contextLabel: expected drawer scroll audit to reach "$expected" (saw $seenLabels)',
    );
  }
}

void _expectDesignAuditClean(
  WidgetTester tester, {
  required String contextLabel,
  bool checkElevatedButton = true,
  bool checkDenseListTile = true,
  bool checkMinFontSize = true,
  bool checkNoScaleDownFittedBox = true,
}) {
  if (checkElevatedButton) {
    expect(
      find.byType(ElevatedButton),
      findsNothing,
      reason: '$contextLabel: ElevatedButton should be replaced per DESIGN.md',
    );
  }
  if (checkDenseListTile) {
    for (final element in find.byType(ListTile).evaluate()) {
      final tile = element.widget as ListTile;
      expect(
        tile.dense,
        isNot(true),
        reason: '$contextLabel: dense: true ListTile found (${tile.key})',
      );
    }
    for (final element in find.byType(SwitchListTile).evaluate()) {
      final tile = element.widget as SwitchListTile;
      expect(
        tile.dense,
        isNot(true),
        reason: '$contextLabel: dense: true SwitchListTile found (${tile.key})',
      );
    }
    for (final element in find.byType(CheckboxListTile).evaluate()) {
      final tile = element.widget as CheckboxListTile;
      expect(
        tile.dense,
        isNot(true),
        reason:
            '$contextLabel: dense: true CheckboxListTile found (${tile.key})',
      );
    }
  }
  if (checkNoScaleDownFittedBox) {
    for (final element in find.byType(FittedBox).evaluate()) {
      final box = element.widget as FittedBox;
      if (box.fit == BoxFit.scaleDown) {
        final hasText = find
            .descendant(of: find.byWidget(box), matching: find.byType(Text))
            .evaluate()
            .isNotEmpty;
        expect(
          hasText,
          isFalse,
          reason:
              '$contextLabel: FittedBox(BoxFit.scaleDown) wrapping Text found (${box.key})',
        );
      }
    }
  }
  if (checkMinFontSize) {
    for (final element in find.byType(Text).evaluate()) {
      final text = element.widget as Text;
      final size = text.style?.fontSize;
      if (size != null) {
        expect(
          size,
          greaterThanOrEqualTo(11.0),
          reason:
              '$contextLabel: Text "${text.data}" has fontSize $size < 11.0',
        );
      }
    }
  }
}

void main() {
  group('Group 1 — R4: Saved Searches Default & Search Bar Placement', () {
    testWidgets(
      'E2E-M-R4-1: Default AppSettings shows save_search_button in AppActionPill above SearchBar and saves searches',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');
        await h.launchApp(tester);

        final saveBtn = find.byKey(const ValueKey('save_search_button'));
        final pill = find.byKey(const ValueKey('search_action_dock_pill'));
        final bar = find.byKey(const ValueKey('search_bar_input'));

        expect(saveBtn, findsOneWidget);
        expect(
          find.byKey(const ValueKey('search_mode_toggle_button')),
          findsNothing,
        );
        expect(tester.widget<IconButton>(saveBtn).onPressed, isNotNull);
        expect(find.descendant(of: pill, matching: saveBtn), findsOneWidget);
        expect(find.descendant(of: bar, matching: saveBtn), findsNothing);
        expect(
          tester.getRect(saveBtn).bottom,
          lessThanOrEqualTo(tester.getRect(bar).top + 0.5),
        );

        // Anonymous tap prompts sign-in.
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();
        expect(
          find.text('Sign in to save searches to your account.'),
          findsOneWidget,
        );

        // Signed-in save posts to /saved_searches.json.
        await h.seedActiveAccount(
          host: 'https://e926.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.launchSearchScreen(tester);
        await h.searchTags(tester, 'fox');
        await tester.tap(find.byKey(const ValueKey('save_search_button')));
        await tester.pumpAndSettle();

        final posts = h.server.requestsFor(
          '/saved_searches.json',
          method: 'POST',
        );
        expect(posts, hasLength(1));
        expect(find.textContaining('Saved search'), findsOneWidget);
      },
    );

    testWidgets(
      'E2E-M-R4-2: SearchBar contains ONLY leading/menu, clear, and refresh across SearchScreen and all Listing screens',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        h.seedAllListings();
        await h.seedActiveAccount(
          host: 'https://e926.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.launchSearchScreen(tester);

        // 1. SearchScreen sections
        for (final section in const [
          (
            key: 'search',
            pillKeys: <Key>[
              ValueKey('filters_button'),
              ValueKey('save_search_button'),
            ],
          ),
          (
            key: 'feed',
            pillKeys: <Key>[
              ValueKey('feed_actions_button'),
              ValueKey('filters_button'),
              ValueKey('save_search_button'),
            ],
          ),
          (
            key: 'hot',
            pillKeys: <Key>[
              ValueKey('filters_button'),
              ValueKey('save_search_button'),
            ],
          ),
          (
            key: 'favorites',
            pillKeys: <Key>[
              ValueKey('filters_button'),
              ValueKey('save_search_button'),
            ],
          ),
          (
            key: 'followed_tags',
            pillKeys: <Key>[
              ValueKey('followed_tags_settings_button'),
              ValueKey('filters_button'),
              ValueKey('save_search_button'),
            ],
          ),
          (
            key: 'history',
            pillKeys: <Key>[
              ValueKey('filters_button'),
              ValueKey('save_search_button'),
            ],
          ),
        ]) {
          if (section.key != 'search') {
            await h.navigateDrawerSection(tester, section.key);
          }
          await _expectSearchBarPlacementCompliant(
            tester,
            contextLabel: 'SearchScreen[${section.key}]',
            searchBarFinder: find.byKey(const ValueKey('search_bar_input')),
            expectedAbovePillKeys: section.pillKeys,
          );
        }
        await h.navigateDrawerSection(tester, 'search');

        // 2. Default-visible drawer listing screens
        for (final drawerListing in const [
          (
            key: 'pools',
            barKey: ValueKey('pools_search_input'),
            pillKeys: [ValueKey('pools_sort_button')],
          ),
          (
            key: 'forums',
            barKey: ValueKey('forums_search_input'),
            pillKeys: <Key>[],
          ),
        ]) {
          await h.navigateDrawerSection(tester, drawerListing.key);
          expect(
            tester.takeException(),
            isNull,
            reason: 'DrawerListing[${drawerListing.key}] layout exception',
          );
          await _expectSearchBarPlacementCompliant(
            tester,
            contextLabel: 'DrawerListing[${drawerListing.key}]',
            searchBarFinder: find.byKey(drawerListing.barKey),
            expectedAbovePillKeys: drawerListing.pillKeys,
          );
          await tester.pageBack();
          await tester.pumpAndSettle();
        }

        // 3. Hidden Site Map listing screens via Quick-Jump
        final quickJumpListings =
            <
              ({
                String query,
                String storageKey,
                Key barKey,
                List<Key> pillKeys,
              })
            >[
              (
                query: 'artists',
                storageKey: 'artists',
                barKey: const ValueKey('artists_search_input'),
                pillKeys: const [
                  ValueKey('artists_find_by_url_button'),
                  ValueKey('new_artist_fab'),
                ],
              ),
              (
                query: 'tags',
                storageKey: 'tags',
                barKey: const ValueKey('tags_search_input'),
                pillKeys: const [ValueKey('tags_category_history_button')],
              ),
              (
                query: 'wiki',
                storageKey: 'wiki',
                barKey: const ValueKey('wiki_search_input'),
                pillKeys: const [ValueKey('new_wiki_fab')],
              ),
              (
                query: 'sets',
                storageKey: 'sets',
                barKey: const ValueKey('sets_search_input'),
                pillKeys: const [ValueKey('new_set_fab')],
              ),
              (
                query: 'comments',
                storageKey: 'comments',
                barKey: const ValueKey('comments_search_input'),
                pillKeys: const [],
              ),
              (
                query: 'blips',
                storageKey: 'blips',
                barKey: const ValueKey('blips_search_input'),
                pillKeys: const [ValueKey('new_blip_button')],
              ),
              (
                query: 'users',
                storageKey: 'users',
                barKey: const ValueKey('users_search_input'),
                pillKeys: const [ValueKey('users_sort_menu')],
              ),
              (
                query: 'dmails',
                storageKey: 'dmails',
                barKey: const ValueKey('dmails_search_input'),
                pillKeys: const [ValueKey('dmails_mark_all_read_button')],
              ),
              (
                query: 'saved searches',
                storageKey: 'saved_searches',
                barKey: const ValueKey('saved_searches_search_input'),
                pillKeys: const [
                  ValueKey('saved_searches_mark_all_seen_button'),
                  ValueKey('saved_searches_add_button'),
                ],
              ),
              (
                query: 'post events',
                storageKey: 'post_events',
                barKey: const ValueKey('post_events_filter_input'),
                pillKeys: const [],
              ),
              (
                query: 'notes',
                storageKey: 'notes',
                barKey: const ValueKey('notes_search_input'),
                pillKeys: const [],
              ),
              (
                query: 'bans',
                storageKey: 'bans',
                barKey: const ValueKey('bans_search_input'),
                pillKeys: const [ValueKey('bans_sort_menu')],
              ),
              (
                query: 'avoid posting',
                storageKey: 'avoid_postings',
                barKey: const ValueKey('avoid_postings_search_field'),
                pillKeys: const [],
              ),
              (
                query: 'mod actions',
                storageKey: 'mod_actions',
                barKey: const ValueKey('mod_actions_creator_field'),
                pillKeys: const [],
              ),
              (
                query: 'takedowns',
                storageKey: 'takedowns',
                barKey: const ValueKey('takedowns_vericode_field'),
                pillKeys: const [],
              ),
              (
                query: 'site news',
                storageKey: 'news_updates',
                barKey: const ValueKey('news_updates_search_input'),
                pillKeys: const [],
              ),
              (
                query: 'trends',
                storageKey: 'search_trends',
                barKey: const ValueKey('rising_trends_search_field'),
                pillKeys: const [],
              ),
              (
                query: 'help',
                storageKey: 'help_pages',
                barKey: const ValueKey('help_pages_search_field'),
                pillKeys: const [],
              ),
              (
                query: 'whitelist',
                storageKey: 'upload_whitelists',
                barKey: const ValueKey('whitelist_domain_search_field'),
                pillKeys: const [ValueKey('whitelist_check_url_button')],
              ),
            ];

        for (final entry in quickJumpListings) {
          // HelpPagesScreen has a baseline 0.7px Row overflow in its grouped
          // header (`help_pages_screen.dart:225`) when populated; keep it empty
          // here to isolate the R4 SearchBar allowlist check while Group 3
          // (`E2E-M-STRICT-5`) audits the populated HelpPages layout.
          if (entry.storageKey == 'help_pages') {
            h.server.e926.helpPages.clear();
          }
          await h.navigateViaQuickJump(tester, entry.query, entry.storageKey);
          expect(
            tester.takeException(),
            isNull,
            reason: 'QuickJump[${entry.storageKey}] layout exception',
          );
          await _expectSearchBarPlacementCompliant(
            tester,
            contextLabel: 'QuickJump[${entry.storageKey}]',
            searchBarFinder: find.byKey(entry.barKey),
            expectedAbovePillKeys: entry.pillKeys,
          );
          if (entry.storageKey == 'search_trends') {
            final dailyTab = find.byKey(const ValueKey('trends_tab_daily'));
            await tester.ensureVisible(dailyTab);
            await tester.pumpAndSettle();
            await tester.tap(dailyTab);
            await tester.pumpAndSettle();
            expect(
              find.byKey(const ValueKey('daily_trends_search_field')),
              findsOneWidget,
              reason:
                  'QuickJump[search_trends_daily] did not switch to Daily tab',
            );
            expect(
              tester.takeException(),
              isNull,
              reason: 'QuickJump[search_trends_daily] layout exception',
            );
            await _expectSearchBarPlacementCompliant(
              tester,
              contextLabel: 'QuickJump[search_trends_daily]',
              searchBarFinder: find.byKey(
                const ValueKey('daily_trends_search_field'),
              ),
            );
          }
          await tester.pageBack();
          await tester.pumpAndSettle();
        }

        // TagProposals across all 3 tabs
        await h.navigateViaQuickJump(tester, 'tag proposals', 'tag_proposals');
        expect(tester.takeException(), isNull, reason: 'TagProposals[Aliases]');
        await _expectSearchBarPlacementCompliant(
          tester,
          contextLabel: 'TagProposals[Aliases]',
          searchBarFinder: find.byKey(
            const ValueKey('tag_proposals_aliases_search'),
          ),
          expectedAbovePillKeys: const [
            ValueKey('tag_proposals_help_button'),
            ValueKey('new_tag_proposal_fab'),
          ],
        );
        for (final tab in const [
          (
            label: 'Implications',
            searchKey: ValueKey('tag_proposals_implications_search'),
            contextLabel: 'TagProposals[Implications]',
          ),
          (
            label: 'Bulk Updates',
            searchKey: ValueKey('tag_proposals_burs_search'),
            contextLabel: 'TagProposals[BURs]',
          ),
        ]) {
          final tabFinder = find.descendant(
            of: find.byKey(const ValueKey('tag_proposals_mode_selector')),
            matching: find.text(tab.label),
          );
          await tester.ensureVisible(tabFinder);
          await tester.pumpAndSettle();
          await tester.tap(tabFinder);
          await tester.pumpAndSettle();
          expect(
            find.byKey(tab.searchKey),
            findsOneWidget,
            reason: '${tab.contextLabel} did not switch to ${tab.label} tab',
          );
          expect(tester.takeException(), isNull, reason: tab.contextLabel);
          await _expectSearchBarPlacementCompliant(
            tester,
            contextLabel: tab.contextLabel,
            searchBarFinder: find.byKey(tab.searchKey),
            expectedAbovePillKeys: const [
              ValueKey('tag_proposals_help_button'),
              ValueKey('new_tag_proposal_fab'),
            ],
          );
        }
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'After TagProposals pop',
        );

        // Tickets is searchless (ListingFloatingBottomActions).
        // TicketsScreen's populated `_TicketCard` header Row (`tickets_screen.dart:762`)
        // overflows in Ahem at 412dp on baseline; clear ticketsById here to isolate
        // the R4 searchless dock check while Group 3 (`E2E-M-STRICT-5`) audits
        // populated TicketsScreen cards across the 12-condition matrix.
        h.server.e926.ticketsById.clear();
        await h.navigateViaQuickJump(tester, 'tickets', 'tickets');
        expect(tester.takeException(), isNull, reason: 'Tickets');
        expect(find.byType(SearchBar), findsNothing);
        final ticketsPill = find.byKey(
          const ValueKey('listing_floating_actions_pill'),
        );
        expect(ticketsPill, findsOneWidget);
        expect(
          find.descendant(
            of: ticketsPill,
            matching: find.byKey(
              const ValueKey('tickets_report_helper_button'),
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: ticketsPill,
            matching: find.byKey(const ValueKey('tickets_refresh_button')),
          ),
          findsOneWidget,
        );
        await tester.pageBack();
        await tester.pumpAndSettle();

        // Additional searchless / floating-pill / form screens via Quick-Jump
        for (final extra in const [
          (q: 'popular archive', key: 'popular_archive', hasFloatingPill: true),
          (q: 'reverse search', key: 'reverse_search', hasFloatingPill: false),
          (q: 'db exports', key: 'db_exports', hasFloatingPill: true),
          (q: 'my uploads', key: 'my_uploads', hasFloatingPill: true),
          (q: 'post changes', key: 'post_versions', hasFloatingPill: true),
        ]) {
          await h.navigateViaQuickJump(tester, extra.q, extra.key);
          expect(
            tester.takeException(),
            isNull,
            reason: 'QuickJump[${extra.key}] layout exception',
          );
          expect(
            find.byType(SearchBar),
            findsNothing,
            reason: '${extra.key} uses searchless layout',
          );
          if (extra.hasFloatingPill) {
            expect(
              find.byKey(const ValueKey('listing_floating_actions_pill')),
              findsOneWidget,
              reason:
                  '${extra.key}: expected ListingFloatingBottomActions pill',
            );
          }
          await tester.pageBack();
          await tester.pumpAndSettle();
        }

        // Staff workbench & queue screens (with real Admin account permissions)
        h.server.e926.seedUser(
          id: 42,
          username: 'alice',
          apiKey: 'secret_key',
          level: 80,
        );
        final staffPermissions = UserPermissionsController(
          accountRepository: h.accountRepository,
          fetchPermissions: (a) => h.apiClient.fetchCurrentUser(account: a),
        );
        addTearDown(staffPermissions.dispose);
        await h.launchSearchScreen(
          tester,
          permissionsController: staffPermissions,
        );
        for (final staffFloating in const [
          'replacements_queue',
          'appeals_desk',
        ]) {
          await h.navigateDrawerSection(tester, staffFloating);
          expect(
            tester.takeException(),
            isNull,
            reason: 'Staff[$staffFloating]',
          );
          expect(find.byType(SearchBar), findsNothing);
          expect(
            find.byKey(const ValueKey('listing_floating_actions_pill')),
            findsOneWidget,
          );
          await tester.pageBack();
          await tester.pumpAndSettle();
        }

        await h.navigateDrawerSection(tester, 'staff_workbench');
        expect(tester.takeException(), isNull, reason: 'StaffWorkbenchHub');
        for (final sub in const [
          (
            tileKey: ValueKey('staff_hub_tile_disapprovals'),
            barKey: ValueKey('post_disapprovals_search_field'),
            label: 'Staff[PostDisapprovals]',
          ),
          (
            tileKey: ValueKey('staff_hub_tile_staff_notes'),
            barKey: ValueKey('staff_notes_user_filter'),
            label: 'Staff[StaffNotes]',
          ),
          (
            tileKey: ValueKey('staff_hub_tile_staff_wikis'),
            barKey: ValueKey('staff_wikis_search_field'),
            label: 'Staff[StaffWikis]',
          ),
        ]) {
          final tile = find.byKey(sub.tileKey);
          await tester.scrollUntilVisible(
            tile,
            200,
            scrollable: find.descendant(
              of: find.byKey(const ValueKey('staff_hub_list')),
              matching: find.byType(Scrollable),
            ),
          );
          await Scrollable.ensureVisible(tester.element(tile), alignment: 0.5);
          await tester.pumpAndSettle();
          await tester.tap(tile);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: sub.label);
          await _expectSearchBarPlacementCompliant(
            tester,
            contextLabel: sub.label,
            searchBarFinder: find.byKey(sub.barKey),
          );
          await tester.pageBack();
          await tester.pumpAndSettle();
        }

        final ticketsModTile = find.byKey(
          const ValueKey('staff_hub_tile_tickets'),
        );
        await tester.scrollUntilVisible(
          ticketsModTile,
          -200,
          scrollable: find.descendant(
            of: find.byKey(const ValueKey('staff_hub_list')),
            matching: find.byType(Scrollable),
          ),
        );
        await Scrollable.ensureVisible(
          tester.element(ticketsModTile),
          alignment: 0.5,
        );
        await tester.pumpAndSettle();
        await tester.tap(ticketsModTile);
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'Staff[TicketModeration]',
        );
        expect(find.byType(SearchBar), findsNothing);
        expect(
          find.byKey(const ValueKey('listing_floating_actions_pill')),
          findsOneWidget,
        );
        await tester.pageBack();
        await tester.pumpAndSettle();
      },
    );
  });

  group('Group 2 — Multi-Condition Rendering Matrix (Baseline-Clean Flows)', () {
    testWidgets(
      'E2E-M-1: SearchScreen + NavigationDrawer across 12-condition matrix + 1.3x + leftHandedMode + harness isolation',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(
          host: 'https://e926.net',
          username: 'alice',
          apiKey: 'secret_key',
        );

        final allConditions = [
          ..._matrix12,
          const _MatrixCondition(
            themeMode: ThemeMode.dark,
            useAmoledDark: true,
            surfaceSize: Size(412, 915),
            textScaler: TextScaler.linear(1.3),
            label: 'AMOLED 412x915 1.3x',
          ),
        ];

        for (final c in allConditions) {
          await h.launchSearchScreen(
            tester,
            themeMode: c.themeMode,
            useAmoledDark: c.useAmoledDark,
            surfaceSize: c.surfaceSize,
            textScaler: c.textScaler,
          );
          expect(
            tester.takeException(),
            isNull,
            reason: 'SearchScreen @ ${c.label}',
          );

          // Verify harness textScaler & AMOLED surface wiring.
          final searchCtx = tester.element(find.byType(SearchScreen));
          expect(MediaQuery.textScalerOf(searchCtx), equals(c.textScaler));
          if (c.useAmoledDark) {
            expect(Theme.of(searchCtx).scaffoldBackgroundColor, Colors.black);
            expect(Theme.of(searchCtx).colorScheme.surface, Colors.black);
          }

          await h.openDrawer(tester);
          expect(
            tester.takeException(),
            isNull,
            reason: 'Drawer open @ ${c.label}',
          );

          // Verify textScaler propagates into NavigationDrawer.
          final drawerCtx = tester.element(find.byType(NavigationDrawer));
          expect(MediaQuery.textScalerOf(drawerCtx), equals(c.textScaler));

          final scrollable = find.descendant(
            of: find.byType(NavigationDrawer),
            matching: find.byType(Scrollable),
          );
          if (scrollable.evaluate().isNotEmpty) {
            for (var step = 0; step < 8; step++) {
              final pos = tester
                  .state<ScrollableState>(scrollable.first)
                  .position;
              if (pos.pixels >= pos.maxScrollExtent - 1.0) break;
              await tester.drag(scrollable.first, const Offset(0, -240));
              await tester.pumpAndSettle();
              expect(
                tester.takeException(),
                isNull,
                reason: 'Drawer scroll @ ${c.label}',
              );
            }
          }
        }

        // leftHandedMode at narrow 320x568 x 2.0x AMOLED
        await h.settingsRepository.setLeftHandedMode(true);
        await h.launchSearchScreen(
          tester,
          themeMode: ThemeMode.dark,
          useAmoledDark: true,
          surfaceSize: const Size(320, 568),
          textScaler: const TextScaler.linear(2.0),
        );
        expect(tester.takeException(), isNull);
        final searchScaffold = tester.state<ScaffoldState>(
          find.byType(Scaffold).first,
        );
        expect(searchScaffold.hasEndDrawer, isTrue);
        expect(searchScaffold.hasDrawer, isFalse);
        final menuBtnRect = tester.getRect(
          find.byKey(const ValueKey('drawer_menu_button')),
        );
        final searchBarRect = tester.getRect(
          find.byKey(const ValueKey('search_bar_input')),
        );
        expect(menuBtnRect.center.dx, greaterThan(searchBarRect.center.dx));

        await h.openDrawer(tester);
        expect(tester.takeException(), isNull);
        expect(searchScaffold.isEndDrawerOpen, isTrue);
        expect(searchScaffold.isDrawerOpen, isFalse);

        final endDrawerScrollable = find.descendant(
          of: find.byType(NavigationDrawer),
          matching: find.byType(Scrollable),
        );
        if (endDrawerScrollable.evaluate().isNotEmpty) {
          for (var step = 0; step < 8; step++) {
            final pos = tester
                .state<ScrollableState>(endDrawerScrollable.first)
                .position;
            if (pos.pixels >= pos.maxScrollExtent - 1.0) break;
            await tester.drag(endDrawerScrollable.first, const Offset(0, -240));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
          }
        }

        // Deliberately dirty view insets/padding so E2E-M-1b non-vacuously
        // verifies E2EAppHarness.create's addTearDown resets all view state.
        const dirtyInsets = FakeViewPadding(
          left: 8,
          top: 24,
          right: 8,
          bottom: 16,
        );
        tester.view.padding = dirtyInsets;
        tester.view.viewPadding = dirtyInsets;
        tester.view.viewInsets = dirtyInsets;
        tester.view.systemGestureInsets = dirtyInsets;
      },
    );

    testWidgets(
      'E2E-M-1b: Harness addTearDown restores default viewport/padding/viewInsets before next test and sets 412x900',
      (tester) async {
        // Check Flutter test view defaults BEFORE E2EAppHarness.create overrides them.
        final preHarnessLogicalSize =
            tester.view.physicalSize / tester.view.devicePixelRatio;
        expect(preHarnessLogicalSize, equals(const Size(800, 600)));
        expect(tester.view.padding.left, 0.0);
        expect(tester.view.padding.top, 0.0);
        expect(tester.view.padding.right, 0.0);
        expect(tester.view.padding.bottom, 0.0);
        expect(tester.view.viewPadding.left, 0.0);
        expect(tester.view.viewPadding.top, 0.0);
        expect(tester.view.viewPadding.right, 0.0);
        expect(tester.view.viewPadding.bottom, 0.0);
        expect(tester.view.viewInsets.left, 0.0);
        expect(tester.view.viewInsets.top, 0.0);
        expect(tester.view.viewInsets.right, 0.0);
        expect(tester.view.viewInsets.bottom, 0.0);
        expect(tester.view.systemGestureInsets.left, 0.0);
        expect(tester.view.systemGestureInsets.top, 0.0);
        expect(tester.view.systemGestureInsets.right, 0.0);
        expect(tester.view.systemGestureInsets.bottom, 0.0);

        final h = await E2EAppHarness.create(tester);
        final logicalSize =
            tester.view.physicalSize / tester.view.devicePixelRatio;
        expect(logicalSize, equals(const Size(412, 900)));
        await h.launchSearchScreen(tester);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'E2E-M-2: Representative baseline-clean listings (Pools, Forums, Wiki, SavedSearches, Blips) across 12-condition matrix',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        h.seedAllListings();
        await h.seedActiveAccount(
          host: 'https://e926.net',
          username: 'alice',
          apiKey: 'secret_key',
        );

        for (final c in _matrix12) {
          await h.launchSearchScreen(
            tester,
            themeMode: c.themeMode,
            useAmoledDark: c.useAmoledDark,
            surfaceSize: c.surfaceSize,
            textScaler: c.textScaler,
          );

          for (final drawerTarget in const [
            (key: 'pools', screenType: PoolsScreen),
            (key: 'forums', screenType: ForumsScreen),
          ]) {
            await h.navigateDrawerSection(tester, drawerTarget.key);
            expect(
              find.byType(drawerTarget.screenType),
              findsOneWidget,
              reason: '${drawerTarget.key} screen not mounted @ ${c.label}',
            );
            expect(
              tester.takeException(),
              isNull,
              reason: '${drawerTarget.key} @ ${c.label}',
            );
            await tester.pageBack();
            await tester.pumpAndSettle();
          }

          for (final target in const [
            (q: 'wiki', key: 'wiki', screenType: WikiScreen),
            (
              q: 'saved searches',
              key: 'saved_searches',
              screenType: SavedSearchesScreen,
            ),
            (q: 'blips', key: 'blips', screenType: BlipsScreen),
          ]) {
            await h.navigateViaQuickJump(tester, target.q, target.key);
            expect(
              find.byType(target.screenType),
              findsOneWidget,
              reason: '${target.key} screen not mounted @ ${c.label}',
            );
            expect(
              tester.takeException(),
              isNull,
              reason: '${target.key} @ ${c.label}',
            );
            await tester.pageBack();
            await tester.pumpAndSettle();
          }
        }
      },
    );

    testWidgets(
      'E2E-M-3: PostViewerScreen + PostDetailsPanel scroll baseline smoke across {Light, Dark, AMOLED} x {320x568@1.0x, 412x915@1.0x, 412x915@1.3x, 320x568@2.0x}',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(
          host: 'https://e926.net',
          username: 'alice',
          apiKey: 'secret_key',
        );

        const smokePoints = [
          (
            size: Size(320, 568),
            scale: TextScaler.linear(1.0),
            tag: '320x568@1.0x',
          ),
          (
            size: Size(412, 915),
            scale: TextScaler.linear(1.0),
            tag: '412x915@1.0x',
          ),
          (
            size: Size(412, 915),
            scale: TextScaler.linear(1.3),
            tag: '412x915@1.3x',
          ),
          (
            size: Size(320, 568),
            scale: TextScaler.linear(2.0),
            tag: '320x568@2.0x',
          ),
        ];

        for (final themeCfg in const [
          (mode: ThemeMode.light, amoled: false, name: 'Light'),
          (mode: ThemeMode.dark, amoled: false, name: 'Dark'),
          (mode: ThemeMode.dark, amoled: true, name: 'AMOLED'),
        ]) {
          for (final pt in smokePoints) {
            await h.launchSearchScreen(
              tester,
              themeMode: themeCfg.mode,
              useAmoledDark: themeCfg.amoled,
              surfaceSize: pt.size,
              textScaler: pt.scale,
            );
            await h.tapGridPostAt(tester, 0);
            expect(find.byType(PostViewerScreen), findsOneWidget);
            expect(
              tester.takeException(),
              isNull,
              reason: 'PostViewer @ ${themeCfg.name} ${pt.tag}',
            );
            final phoneScroll = find.byKey(
              const ValueKey('post_viewer_phone_layout'),
            );
            expect(
              phoneScroll,
              findsOneWidget,
              reason:
                  'Expected post_viewer_phone_layout @ ${themeCfg.name} ${pt.tag}',
            );
            for (var step = 0; step < 3; step++) {
              await tester.drag(phoneScroll.first, const Offset(0, -400));
              await tester.pumpAndSettle();
              expect(
                tester.takeException(),
                isNull,
                reason:
                    'PostViewer PostDetailsPanel scroll step $step @ ${themeCfg.name} ${pt.tag}',
              );
            }
          }
        }
      },
    );
  });

  group('Group 3 — Strict R3/R4 Design Compliance & Narrow-2.0x Gates (Awaiting M1-M4)', () {
    testWidgets(
      'E2E-M-STRICT-1 (M2): NavigationDrawer text uniformity across 12-condition matrix with real Admin permissions',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        h.server.e926.seedUser(
          id: 42,
          username: 'alice',
          apiKey: 'secret_key',
          level: 80,
        );
        await h.seedActiveAccount(
          host: 'https://e926.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        final staffPermissions = UserPermissionsController(
          accountRepository: h.accountRepository,
          fetchPermissions: (a) => h.apiClient.fetchCurrentUser(account: a),
        );
        addTearDown(staffPermissions.dispose);

        for (final c in _matrix12) {
          await h.launchSearchScreen(
            tester,
            permissionsController: staffPermissions,
            themeMode: c.themeMode,
            useAmoledDark: c.useAmoledDark,
            surfaceSize: c.surfaceSize,
            textScaler: c.textScaler,
          );
          await h.openDrawer(tester);
          expect(tester.takeException(), isNull, reason: c.label);
          await _expectDrawerTextConsistent(
            tester,
            contextLabel: c.label,
            expectedLabelsSeen: const [
              'Search',
              'Followed Tags',
              'Pending Posts',
              'Appeals Desk',
              'Settings',
              'Upload Post',
              'Support e305',
            ],
          );
        }
      },
    );

    testWidgets(
      'E2E-M-STRICT-2 (M1-M4): AppActionPill 44x44 uniform sizing & AppBottomSearchBar 40x40 across Search & Listings at 320x568 (1.0x & 2.0x)',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        h.seedAllListings();
        await h.seedActiveAccount(
          host: 'https://e926.net',
          username: 'alice',
          apiKey: 'secret_key',
        );

        for (final cfg in const [
          (scale: TextScaler.linear(1.0), tag: '320x568@1.0x'),
          (scale: TextScaler.linear(2.0), tag: '320x568@2.0x'),
        ]) {
          await h.launchSearchScreen(
            tester,
            surfaceSize: const Size(320, 568),
            textScaler: cfg.scale,
          );

          // Apply a filter so filters_button renders with active count badge.
          await tester.tap(find.byKey(const ValueKey('filters_button')));
          await tester.pumpAndSettle();
          final ratingItem = find.text('Rating');
          await tester.ensureVisible(ratingItem);
          await tester.pumpAndSettle();
          await tester.tap(ratingItem);
          await tester.pumpAndSettle();
          final safeChip = find.widgetWithText(FilterChip, 'Safe');
          await tester.ensureVisible(safeChip);
          await tester.pumpAndSettle();
          await tester.tap(safeChip);
          await tester.pumpAndSettle();
          final applyBtn = find.text('Apply');
          await tester.ensureVisible(applyBtn);
          await tester.pumpAndSettle();
          await tester.tap(applyBtn);
          await tester.pumpAndSettle();

          final filterBadgeFinder = find.descendant(
            of: find.byKey(const ValueKey('filters_button')),
            matching: find.byType(Badge),
          );
          expect(
            filterBadgeFinder,
            findsOneWidget,
            reason:
                'SearchScreen[badged] @ ${cfg.tag}: expected Badge inside filters_button',
          );
          expect(
            tester.widget<Badge>(filterBadgeFinder).isLabelVisible,
            isTrue,
            reason:
                'SearchScreen[badged] @ ${cfg.tag}: expected active filter count badge to be visible',
          );

          _expectBottomChromeSizingUniform(
            tester,
            contextLabel: 'SearchScreen[badged] @ ${cfg.tag}',
            checkFilterBadgeAlignment: true,
          );

          // SearchScreen[feed] (feed_actions_button) & SearchScreen[followed_tags]
          await h.navigateDrawerSection(tester, 'feed');
          expect(
            find.byKey(const ValueKey('feed_actions_button')),
            findsOneWidget,
            reason: 'feed_actions_button expected @ ${cfg.tag}',
          );
          _expectBottomChromeSizingUniform(
            tester,
            contextLabel: 'SearchScreen[feed] @ ${cfg.tag}',
          );

          await h.navigateDrawerSection(tester, 'followed_tags');
          expect(
            find.byKey(const ValueKey('followed_tags_settings_button')),
            findsOneWidget,
            reason: 'followed_tags_settings_button expected @ ${cfg.tag}',
          );
          _expectBottomChromeSizingUniform(
            tester,
            contextLabel: 'SearchScreen[followed_tags] @ ${cfg.tag}',
          );
          await h.navigateDrawerSection(tester, 'search');

          for (final drawerKey in const ['pools', 'forums']) {
            await h.navigateDrawerSection(tester, drawerKey);
            if (find.byType(AppActionPill).evaluate().isNotEmpty) {
              _expectBottomChromeSizingUniform(
                tester,
                contextLabel: 'Drawer[$drawerKey] @ ${cfg.tag}',
              );
            }
            await tester.pageBack();
            await tester.pumpAndSettle();
          }

          for (final entry in const [
            (q: 'artists', key: 'artists'),
            (q: 'tags', key: 'tags'),
            (q: 'wiki', key: 'wiki'),
            (q: 'sets', key: 'sets'),
            (q: 'blips', key: 'blips'),
            (q: 'users', key: 'users'),
            (q: 'dmails', key: 'dmails'),
            (q: 'saved searches', key: 'saved_searches'),
            (q: 'tag proposals', key: 'tag_proposals'),
            (q: 'bans', key: 'bans'),
            (q: 'whitelist', key: 'upload_whitelists'),
            (q: 'popular archive', key: 'popular_archive'),
            (q: 'site stats', key: 'site_stats'),
            (q: 'mascots', key: 'mascots'),
            (q: 'tickets', key: 'tickets'),
          ]) {
            await h.navigateViaQuickJump(tester, entry.q, entry.key);
            _expectBottomChromeSizingUniform(
              tester,
              contextLabel: 'Listing[${entry.key}] @ ${cfg.tag}',
            );
            await tester.pageBack();
            await tester.pumpAndSettle();
          }
        }
      },
    );

    testWidgets(
      'E2E-M-STRICT-3 (M2): FiltersSheet matrix across 12 conditions with zero overflow and zero ElevatedButton',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');

        for (final c in _matrix12) {
          await h.launchSearchScreen(
            tester,
            themeMode: c.themeMode,
            useAmoledDark: c.useAmoledDark,
            surfaceSize: c.surfaceSize,
            textScaler: c.textScaler,
          );
          await tester.tap(find.byKey(const ValueKey('filters_button')));
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: 'Filters root @ ${c.label}',
          );
          _expectDesignAuditClean(
            tester,
            contextLabel: 'Filters root @ ${c.label}',
            checkElevatedButton: true,
            checkDenseListTile: true,
            checkMinFontSize: true,
            checkNoScaleDownFittedBox: true,
          );

          // Expand more filters via top handle bar and inspect Post Status subpage.
          await tester.tap(
            find.byKey(const ValueKey('filters_drag_handle_bar')),
          );
          await tester.pumpAndSettle();
          final statusItem = find.text('Post Status');
          await tester.ensureVisible(statusItem);
          await tester.tap(statusItem);
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: 'Filters Post Status @ ${c.label}',
          );
          _expectDesignAuditClean(
            tester,
            contextLabel: 'Filters Post Status @ ${c.label}',
            checkElevatedButton: true,
            checkDenseListTile: true,
            checkMinFontSize: true,
            checkNoScaleDownFittedBox: true,
          );
        }
      },
    );

    testWidgets(
      'E2E-M-STRICT-4 (M2): SettingsSheet matrix across 12 conditions, >=11sp floor, titleMedium categories, zero ElevatedButton',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(host: 'https://e926.net');

        for (final c in _matrix12) {
          await h.launchSearchScreen(
            tester,
            themeMode: c.themeMode,
            useAmoledDark: c.useAmoledDark,
            surfaceSize: c.surfaceSize,
            textScaler: c.textScaler,
          );
          await h.openSettings(tester);
          expect(
            tester.takeException(),
            isNull,
            reason: 'Settings root @ ${c.label}',
          );
          _expectDesignAuditClean(
            tester,
            contextLabel: 'Settings root @ ${c.label}',
            checkElevatedButton: true,
            checkDenseListTile: true,
            checkMinFontSize: true,
            checkNoScaleDownFittedBox: true,
          );

          // Category headers must use titleMedium (16sp), not titleSmall (14sp).
          final browsingLabel = find.text('Browsing');
          expect(
            browsingLabel,
            findsWidgets,
            reason: 'Expected Settings Browsing category header @ ${c.label}',
          );
          await tester.ensureVisible(browsingLabel.first);
          await tester.pumpAndSettle();
          final browsingRichText = find.descendant(
            of: find.byWidget(tester.widget<Text>(browsingLabel.first)),
            matching: find.byType(RichText),
          );
          expect(
            browsingRichText,
            findsOneWidget,
            reason: 'Expected RichText inside Browsing header @ ${c.label}',
          );
          final browsingParagraph = tester.renderObject<RenderParagraph>(
            browsingRichText.first,
          );
          final expectedTitleMedium = Theme.of(
            tester.element(browsingLabel.first),
          ).textTheme.titleMedium?.fontSize;
          expect(
            browsingParagraph.text.style?.fontSize,
            equals(expectedTitleMedium),
            reason:
                'Settings category header must use titleMedium @ ${c.label}',
          );

          final browsingTile = find.byKey(
            const ValueKey('settings_category_browsing'),
          );
          await tester.ensureVisible(browsingTile);
          await tester.tap(browsingTile);
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: 'Settings Browsing @ ${c.label}',
          );
          _expectDesignAuditClean(
            tester,
            contextLabel: 'Settings Browsing @ ${c.label}',
            checkElevatedButton: true,
            checkDenseListTile: true,
            checkMinFontSize: true,
            checkNoScaleDownFittedBox: true,
          );
        }
      },
    );

    testWidgets(
      'E2E-M-STRICT-5 (M3): Full Listing, Discovery, Social & System 12-condition sweep with zero overflow and zero dense ListTiles',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        h.seedAllListings();
        await h.seedActiveAccount(
          host: 'https://e926.net',
          username: 'alice',
          apiKey: 'secret_key',
        );

        const quickJumpTargets = <({String query, String key})>[
          (query: 'tags', key: 'tags'),
          (query: 'tag proposals', key: 'tag_proposals'),
          (query: 'dmails', key: 'dmails'),
          (query: 'trends', key: 'search_trends'),
          (query: 'artists', key: 'artists'),
          (query: 'sets', key: 'sets'),
          (query: 'comments', key: 'comments'),
          (query: 'users', key: 'users'),
          (query: 'post events', key: 'post_events'),
          (query: 'notes', key: 'notes'),
          (query: 'bans', key: 'bans'),
          (query: 'avoid posting', key: 'avoid_postings'),
          (query: 'mod actions', key: 'mod_actions'),
          (query: 'takedowns', key: 'takedowns'),
          (query: 'help', key: 'help_pages'),
          (query: 'site news', key: 'news_updates'),
          (query: 'mascots', key: 'mascots'),
          (query: 'tickets', key: 'tickets'),
          (query: 'site stats', key: 'site_stats'),
          (query: 'wiki', key: 'wiki'),
          (query: 'saved searches', key: 'saved_searches'),
          (query: 'blips', key: 'blips'),
          (query: 'whitelist', key: 'upload_whitelists'),
          (query: 'popular archive', key: 'popular_archive'),
          (query: 'reverse search', key: 'reverse_search'),
          (query: 'db exports', key: 'db_exports'),
          (query: 'my uploads', key: 'my_uploads'),
        ];

        for (final c in _matrix12) {
          await h.launchSearchScreen(
            tester,
            themeMode: c.themeMode,
            useAmoledDark: c.useAmoledDark,
            surfaceSize: c.surfaceSize,
            textScaler: c.textScaler,
          );

          for (final drawerKey in const ['pools', 'forums']) {
            await h.navigateDrawerSection(tester, drawerKey);
            expect(
              tester.takeException(),
              isNull,
              reason: '$drawerKey @ ${c.label}',
            );
            _expectDesignAuditClean(
              tester,
              contextLabel: '$drawerKey @ ${c.label}',
            );
            await tester.pageBack();
            await tester.pumpAndSettle();
          }

          for (final target in quickJumpTargets) {
            await h.navigateViaQuickJump(tester, target.query, target.key);
            expect(
              tester.takeException(),
              isNull,
              reason: '${target.key} @ ${c.label}',
            );
            _expectDesignAuditClean(
              tester,
              contextLabel: '${target.key} @ ${c.label}',
            );

            if (target.key == 'search_trends') {
              final dailyTab = find.byKey(const ValueKey('trends_tab_daily'));
              await tester.ensureVisible(dailyTab);
              await tester.pumpAndSettle();
              await tester.tap(dailyTab);
              await tester.pumpAndSettle();
              expect(
                find.byKey(const ValueKey('daily_trends_search_field')),
                findsOneWidget,
                reason:
                    'search_trends[Daily] did not switch to Daily tab @ ${c.label}',
              );
              expect(
                tester.takeException(),
                isNull,
                reason: 'search_trends[Daily] @ ${c.label}',
              );
              _expectDesignAuditClean(
                tester,
                contextLabel: 'search_trends[Daily] @ ${c.label}',
              );
            }

            if (target.key == 'tag_proposals') {
              for (final tab in const [
                (
                  label: 'Implications',
                  searchKey: ValueKey('tag_proposals_implications_search'),
                ),
                (
                  label: 'Bulk Updates',
                  searchKey: ValueKey('tag_proposals_burs_search'),
                ),
              ]) {
                final tabFinder = find.descendant(
                  of: find.byKey(const ValueKey('tag_proposals_mode_selector')),
                  matching: find.text(tab.label),
                );
                await tester.ensureVisible(tabFinder);
                await tester.pumpAndSettle();
                await tester.tap(tabFinder);
                await tester.pumpAndSettle();
                expect(
                  find.byKey(tab.searchKey),
                  findsOneWidget,
                  reason:
                      'tag_proposals[${tab.label}] did not switch tab @ ${c.label}',
                );
                expect(
                  tester.takeException(),
                  isNull,
                  reason: 'tag_proposals[${tab.label}] @ ${c.label}',
                );
                _expectDesignAuditClean(
                  tester,
                  contextLabel: 'tag_proposals[${tab.label}] @ ${c.label}',
                );
              }
            }

            // Verify UserProfileScreen from UsersScreen (tap name text, not ActionChips).
            if (target.key == 'users') {
              final userCard = find.byKey(const ValueKey('user_card_42'));
              expect(
                userCard,
                findsOneWidget,
                reason: 'Expected user_card_42 @ ${c.label}',
              );
              final userName = find.descendant(
                of: userCard.first,
                matching: find.text('alice'),
              );
              await tester.ensureVisible(userName.first);
              await tester.tap(userName.first);
              await tester.pumpAndSettle();
              expect(
                find.byKey(const ValueKey('user_profile_screen')),
                findsOneWidget,
                reason: 'Expected UserProfileScreen to open @ ${c.label}',
              );
              expect(
                tester.takeException(),
                isNull,
                reason: 'UserProfile @ ${c.label}',
              );
              _expectDesignAuditClean(
                tester,
                contextLabel: 'UserProfile @ ${c.label}',
              );
              await tester.pageBack();
              await tester.pumpAndSettle();
            }

            await tester.pageBack();
            await tester.pumpAndSettle();
          }
        }
      },
    );

    testWidgets(
      'E2E-M-STRICT-6 (M4): PostViewerScreen strict 12-condition matrix (>=44x44 buttons, >=11sp, zero ElevatedButton)',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        await h.seedActiveAccount(
          host: 'https://e926.net',
          username: 'alice',
          apiKey: 'secret_key',
        );

        void verifyPostViewerIconButtons(String phaseLabel) {
          final viewerIcons = find.descendant(
            of: find.byType(PostViewerScreen),
            matching: find.byType(IconButton),
          );
          for (final element in viewerIcons.evaluate()) {
            final button = element.widget as IconButton;
            final box = element.renderObject! as RenderBox;
            expect(
              button.visualDensity,
              isNot(VisualDensity.compact),
              reason:
                  '$phaseLabel: ${button.key} must not use VisualDensity.compact',
            );
            expect(
              box.size.width,
              greaterThanOrEqualTo(44.0),
              reason: '$phaseLabel: ${button.key} width < 44dp (${box.size})',
            );
            expect(
              box.size.height,
              greaterThanOrEqualTo(44.0),
              reason: '$phaseLabel: ${button.key} height < 44dp (${box.size})',
            );
          }
        }

        for (final c in _matrix12) {
          await h.launchSearchScreen(
            tester,
            themeMode: c.themeMode,
            useAmoledDark: c.useAmoledDark,
            surfaceSize: c.surfaceSize,
            textScaler: c.textScaler,
          );
          // Open from Feed so appbar_not_interested_button is rendered too.
          // At 320x568 @ 2.0x, feed_cold_start_banner pushes PostGridTile(0)'s
          // center behind search_bar_input; scroll the feed CustomScrollView
          // down cleanly so tapGridPostAt(0) hits the tile instead of the bar.
          await h.navigateDrawerSection(tester, 'feed');
          final feedScroll = find.byType(CustomScrollView);
          if (feedScroll.evaluate().isNotEmpty) {
            await tester.drag(feedScroll.first, const Offset(0, -250));
            await tester.pumpAndSettle();
          }
          await h.tapGridPostAt(tester, 0);
          expect(
            find.byType(PostViewerScreen),
            findsOneWidget,
            reason: 'Expected PostViewerScreen to open from Feed @ ${c.label}',
          );
          expect(
            tester.takeException(),
            isNull,
            reason: 'PostViewer @ ${c.label}',
          );
          _expectDesignAuditClean(
            tester,
            contextLabel: 'PostViewer top @ ${c.label}',
            checkDenseListTile: true,
            checkNoScaleDownFittedBox: true,
          );

          for (final key in const [
            ValueKey('appbar_not_interested_button'),
            ValueKey('appbar_share_button'),
            ValueKey('appbar_copy_link_button'),
            ValueKey('appbar_edit_button'),
            ValueKey('appbar_download_button'),
          ]) {
            final btn = find.byKey(key);
            expect(btn, findsOneWidget, reason: 'Expected $key @ ${c.label}');
            final box = tester.renderObject<RenderBox>(btn.first);
            expect(
              box.size.width,
              greaterThanOrEqualTo(44.0),
              reason: '$key width < 44dp @ ${c.label}',
            );
            expect(
              box.size.height,
              greaterThanOrEqualTo(44.0),
              reason: '$key height < 44dp @ ${c.label}',
            );
          }
          verifyPostViewerIconButtons('PostViewer top @ ${c.label}');

          // Scroll down to audit PostDetailsPanel, PostCommentsSection & SimilarPostsCarousel.
          final phoneScroll = find.byKey(
            const ValueKey('post_viewer_phone_layout'),
          );
          if (phoneScroll.evaluate().isNotEmpty) {
            for (var step = 0; step < 3; step++) {
              await tester.drag(phoneScroll.first, const Offset(0, -400));
              await tester.pumpAndSettle();
              expect(
                tester.takeException(),
                isNull,
                reason: 'PostViewer details scroll $step @ ${c.label}',
              );
              _expectDesignAuditClean(
                tester,
                contextLabel: 'PostViewer details $step @ ${c.label}',
                checkDenseListTile: true,
                checkNoScaleDownFittedBox: true,
              );
              verifyPostViewerIconButtons(
                'PostViewer details $step @ ${c.label}',
              );
            }
          }
        }
      },
    );

    testWidgets(
      'E2E-M-STRICT-7 (Tier 3/4): Narrow AMOLED 2.0x end-to-end journey (Drawer -> Save Search -> SavedSearches & Pools -> PostViewer -> Settings)',
      (tester) async {
        final h = await E2EAppHarness.create(tester);
        h.seedAllListings();
        await h.seedActiveAccount(
          host: 'https://e926.net',
          username: 'alice',
          apiKey: 'secret_key',
        );
        await h.launchSearchScreen(
          tester,
          themeMode: ThemeMode.dark,
          useAmoledDark: true,
          surfaceSize: const Size(320, 568),
          textScaler: const TextScaler.linear(2.0),
        );
        expect(tester.takeException(), isNull);

        // 1. Verify Drawer consistency
        await h.openDrawer(tester);
        await _expectDrawerTextConsistent(
          tester,
          contextLabel: 'Journey Drawer',
        );
        final searchItem = h.findDrawerItem('search');
        await tester.ensureVisible(searchItem);
        await tester.tap(searchItem);
        await tester.pumpAndSettle();

        // 2. Save search via default-visible save_search_button
        await h.searchTags(tester, 'fox');
        await tester.tap(find.byKey(const ValueKey('save_search_button')));
        await tester.pumpAndSettle();
        expect(
          h.server.requestsFor('/saved_searches.json', method: 'POST'),
          hasLength(1),
        );
        expect(find.textContaining('Saved search'), findsOneWidget);
        // Wait for SnackBar auto-dismiss so it does not cover bottom chrome at 320x568 @ 2.0x.
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        expect(find.textContaining('Saved search'), findsNothing);

        // 3. Quick-jump to SavedSearches & Pools
        await h.navigateViaQuickJump(
          tester,
          'saved searches',
          'saved_searches',
        );
        await _expectSearchBarPlacementCompliant(
          tester,
          contextLabel: 'Journey SavedSearches',
          searchBarFinder: find.byKey(
            const ValueKey('saved_searches_search_input'),
          ),
        );
        _expectBottomChromeSizingUniform(
          tester,
          contextLabel: 'Journey SavedSearches',
        );
        await tester.pageBack();
        await tester.pumpAndSettle();

        await h.navigateDrawerSection(tester, 'pools');
        _expectBottomChromeSizingUniform(tester, contextLabel: 'Journey Pools');
        await tester.pageBack();
        await tester.pumpAndSettle();

        // 4. Open PostViewer
        await h.tapGridPostAt(tester, 0);
        expect(tester.takeException(), isNull);
        await tester.pageBack();
        await tester.pumpAndSettle();

        // 5. Open SettingsSheet
        await h.openSettings(tester);
        expect(tester.takeException(), isNull);
        _expectDesignAuditClean(tester, contextLabel: 'Journey Settings');
      },
    );
  });
}
