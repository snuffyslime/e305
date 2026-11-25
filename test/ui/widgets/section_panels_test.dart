import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/navigation/app_sections.dart';
import 'package:e305/ui/search/section_quick_jump_panel.dart';
import 'package:e305/ui/sections/section_placeholder_screen.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

ThemeData _themeFor(String name) => switch (name) {
  'light' => buildAppTheme(brightness: Brightness.light),
  'dark' => buildAppTheme(brightness: Brightness.dark),
  'amoled' => buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
  _ => ThemeData(useMaterial3: true),
};

void main() {
  group('SectionQuickJumpPanel', () {
    testWidgets(
      'uses labelMedium header, bodyLarge row titles, 16dp radius, >=48dp rows, and triggers onSelected',
      (tester) async {
        AppSectionInfo? selected;
        final sections = [
          AppSectionRegistry.byId(AppSectionId.dmails),
          AppSectionRegistry.byId(AppSectionId.pools),
        ];

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
            home: Scaffold(
              body: Center(
                child: SectionQuickJumpPanel(
                  sections: sections,
                  isAnonymous: true,
                  onSelected: (s) => selected = s,
                ),
              ),
            ),
          ),
        );

        expect(tester.takeException(), isNull);
        final panelMaterial = tester.widget<Material>(
          find.byKey(const ValueKey('section_quick_jump_panel')),
        );
        expect(panelMaterial.elevation, 3);
        final shape = panelMaterial.shape! as RoundedRectangleBorder;
        expect(shape.borderRadius, BorderRadius.circular(16));
        expect(shape.side.width, greaterThan(0));

        final contextTheme = Theme.of(
          tester.element(find.byType(SectionQuickJumpPanel)),
        );
        final headerText = tester.widget<Text>(find.text('Jump to section'));
        expect(
          headerText.style?.fontSize,
          contextTheme.textTheme.labelMedium?.fontSize,
        );

        final rowTitle = tester.widget<Text>(find.text('Open DMails'));
        expect(
          rowTitle.style?.fontSize,
          contextTheme.textTheme.bodyLarge?.fontSize,
        );

        final rowInkWell = find.byKey(const ValueKey('quick_jump_dmails'));
        expect(tester.getSize(rowInkWell).height, greaterThanOrEqualTo(48));

        await tester.tap(rowInkWell);
        await tester.pump();
        expect(selected?.id, AppSectionId.dmails);
      },
    );

    testWidgets(
      'renders cleanly across {light, dark, amoled} at 320x568 with 2.0x textScaler',
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final sections = [
          AppSectionRegistry.byId(AppSectionId.dmails),
          AppSectionRegistry.byId(AppSectionId.savedSearches),
        ];

        for (final themeName in ['light', 'dark', 'amoled']) {
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('quick_jump_$themeName'),
              theme: _themeFor(themeName),
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(320, 568),
                  textScaler: TextScaler.linear(2.0),
                ),
                child: Scaffold(
                  body: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: SectionQuickJumpPanel(
                        sections: sections,
                        isAnonymous: true,
                        onSelected: (_) {},
                      ),
                    ),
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

  group('SectionPlaceholderScreen', () {
    testWidgets(
      'renders sign-in advisory and Switch account CTA across {light, dark, amoled} at 320x568 @ 2.0x',
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final repo = AccountRepository(prefs);
        await repo.load();
        addTearDown(repo.dispose);

        final section = AppSectionRegistry.byId(AppSectionId.dmails);
        var switchTapped = 0;

        for (final themeName in ['light', 'dark', 'amoled']) {
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('placeholder_$themeName'),
              theme: _themeFor(themeName),
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(320, 568),
                  textScaler: TextScaler.linear(2.0),
                ),
                child: SectionPlaceholderScreen(
                  section: section,
                  isAnonymous: true,
                  accountRepository: repo,
                  onOpenAccountSwitcher: () => switchTapped++,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          expect(
            find.byKey(ValueKey('section_placeholder_${section.storageKey}')),
            findsOneWidget,
          );
          expect(find.textContaining('requires a signed-in account'), findsOneWidget);

          final switchBtn = find.text('Switch account');
          expect(switchBtn, findsOneWidget);
          await tester.ensureVisible(switchBtn);
          await tester.tap(switchBtn);
          await tester.pump();
        }
        expect(switchTapped, 3);
      },
    );
  });
}
