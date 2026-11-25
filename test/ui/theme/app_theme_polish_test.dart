import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/storage/app_storage_service.dart';
import 'package:e305/data/supporter/supporter_models.dart';
import 'package:e305/ui/discovery/reverse_image_search_screen.dart';
import 'package:e305/ui/post_viewer/fullscreen_image_viewer.dart';
import 'package:e305/ui/post_viewer/tag_category_colors.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/bottom_chrome.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoNativePickerStorage implements AppStorageService {
  @override
  bool get supportsNativeDirectoryPicker => false;

  @override
  bool get supportsNativeFilePicker => false;

  @override
  Future<PickedMediaFile?> pickMediaFile() async => null;

  @override
  Future<List<PickedMediaFile>> pickMediaFiles() async => const [];

  @override
  Future<PickedDirectory?> pickDirectory() async => null;

  @override
  Future<String> resolveDefaultBackupDirectory() async => '/tmp';

  @override
  Future<String> writeTextFile({
    required String directory,
    required String fileName,
    required String content,
    String mimeType = 'application/json',
  }) async => '$directory/$fileName';

  @override
  Future<String?> readTextFile({
    required String directory,
    required String fileName,
  }) async => null;

  @override
  Future<StoredFileWriteResult> saveLocalFileToDirectory({
    required String directory,
    required String sourcePath,
    required String fileName,
    required String mimeType,
  }) async => StoredFileWriteResult(
    name: fileName,
    location: '$directory/$fileName',
  );

  @override
  Future<List<StoredFileEntry>> listFiles(String directory) async => const [];

  @override
  Future<StoredFileWriteResult> renameFile({
    required String directory,
    required StoredFileEntry entry,
    required String newFileName,
  }) async => StoredFileWriteResult(
    name: newFileName,
    location: '$directory/$newFileName',
  );

  @override
  String describeDirectory(
    String? directory, {
    String? label,
    required String defaultDescription,
  }) => label ?? directory ?? defaultDescription;
}

/// Computes the WCAG 2.1 contrast ratio between [a] and [b] (`1.0` to `21.0`).
double contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final lighter = math.max(la, lb);
  final darker = math.min(la, lb);
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  group('buildAppTheme WCAG AA contrast & surface ladders', () {
    for (final palette in AppThemePalette.values) {
      for (final mode in [
        (label: 'light', brightness: Brightness.light, amoled: false),
        (label: 'dark', brightness: Brightness.dark, amoled: false),
        (label: 'amoled', brightness: Brightness.dark, amoled: true),
      ]) {
        test(
          '${palette.name} (${mode.label}) meets WCAG AA contrast & monotonic surface ladder',
          () {
            final theme = buildAppTheme(
              brightness: mode.brightness,
              palette: palette,
              useAmoledDark: mode.amoled,
            );
            final s = theme.colorScheme;

            // Every accent foreground/background pair must meet WCAG AA (>= 4.5:1).
            final pairs = <(String, Color, Color)>[
              ('primary/onPrimary', s.primary, s.onPrimary),
              ('secondary/onSecondary', s.secondary, s.onSecondary),
              ('tertiary/onTertiary', s.tertiary, s.onTertiary),
              (
                'primaryContainer/onPrimaryContainer',
                s.primaryContainer,
                s.onPrimaryContainer,
              ),
              (
                'secondaryContainer/onSecondaryContainer',
                s.secondaryContainer,
                s.onSecondaryContainer,
              ),
              (
                'tertiaryContainer/onTertiaryContainer',
                s.tertiaryContainer,
                s.onTertiaryContainer,
              ),
              ('primaryFixed/onPrimaryFixed', s.primaryFixed, s.onPrimaryFixed),
              (
                'primaryFixedDim/onPrimaryFixed',
                s.primaryFixedDim,
                s.onPrimaryFixed,
              ),
              (
                'primaryFixed/onPrimaryFixedVariant',
                s.primaryFixed,
                s.onPrimaryFixedVariant,
              ),
              (
                'secondaryFixed/onSecondaryFixed',
                s.secondaryFixed,
                s.onSecondaryFixed,
              ),
              (
                'secondaryFixedDim/onSecondaryFixed',
                s.secondaryFixedDim,
                s.onSecondaryFixed,
              ),
              (
                'tertiaryFixed/onTertiaryFixed',
                s.tertiaryFixed,
                s.onTertiaryFixed,
              ),
              (
                'tertiaryFixedDim/onTertiaryFixed',
                s.tertiaryFixedDim,
                s.onTertiaryFixed,
              ),
              ('surface/onSurface', s.surface, s.onSurface),
              ('surface/onSurfaceVariant', s.surface, s.onSurfaceVariant),
              (
                'surfaceContainerHigh/onSurfaceVariant',
                s.surfaceContainerHigh,
                s.onSurfaceVariant,
              ),
              (
                'surfaceContainerHighest/onSurfaceVariant',
                s.surfaceContainerHighest,
                s.onSurfaceVariant,
              ),
            ];
            for (final (name, bg, fg) in pairs) {
              final ratio = contrastRatio(bg, fg);
              expect(
                ratio,
                greaterThanOrEqualTo(4.5),
                reason:
                    '${palette.name} (${mode.label}) $name contrast was '
                    '${ratio.toStringAsFixed(2)} (bg=$bg, fg=$fg)',
              );
            }

            // surfaceTint must match primary (no stale seed leftovers).
            expect(
              s.surfaceTint,
              s.primary,
              reason: '${palette.name} (${mode.label}) surfaceTint != primary',
            );

            // Monotonic surface luminance ladders.
            if (mode.brightness == Brightness.light) {
              final ladder = [
                ('surfaceContainerLowest', s.surfaceContainerLowest),
                ('surface', s.surface),
                ('surfaceContainerLow', s.surfaceContainerLow),
                ('surfaceContainer', s.surfaceContainer),
                ('surfaceContainerHigh', s.surfaceContainerHigh),
                ('surfaceContainerHighest', s.surfaceContainerHighest),
                ('surfaceDim', s.surfaceDim),
              ];
              for (var i = 0; i < ladder.length - 1; i++) {
                expect(
                  ladder[i].$2.computeLuminance(),
                  greaterThanOrEqualTo(
                    ladder[i + 1].$2.computeLuminance() - 1e-6,
                  ),
                  reason:
                      '${palette.name} (light) expected ${ladder[i].$1} >= '
                      '${ladder[i + 1].$1}',
                );
              }
            } else {
              final ladder = [
                ('surfaceContainerLowest', s.surfaceContainerLowest),
                ('surfaceDim', s.surfaceDim),
                ('surface', s.surface),
                ('surfaceContainerLow', s.surfaceContainerLow),
                ('surfaceContainer', s.surfaceContainer),
                ('surfaceContainerHigh', s.surfaceContainerHigh),
                ('surfaceContainerHighest', s.surfaceContainerHighest),
                ('surfaceBright', s.surfaceBright),
              ];
              for (var i = 0; i < ladder.length - 1; i++) {
                expect(
                  ladder[i].$2.computeLuminance(),
                  lessThanOrEqualTo(
                    ladder[i + 1].$2.computeLuminance() + 1e-6,
                  ),
                  reason:
                      '${palette.name} (${mode.label}) expected ${ladder[i].$1} '
                      '<= ${ladder[i + 1].$1}',
                );
              }
            }
          },
        );
      }
    }
  });

  group('buildAppTheme AMOLED borders & M3 Expressive global themes', () {
    test('AMOLED dark mode uses pure black scaffold and hairline borders', () {
      final theme = buildAppTheme(
        brightness: Brightness.dark,
        palette: AppThemePalette.catppuccin,
        useAmoledDark: true,
      );

      expect(theme.scaffoldBackgroundColor, Colors.black);
      expect(theme.colorScheme.surface, Colors.black);
      expect(theme.colorScheme.surfaceDim, Colors.black);
      expect(theme.colorScheme.surfaceContainerLowest, Colors.black);

      void expectHairlineBorder(ShapeBorder? shape, String label) {
        expect(shape, isA<RoundedRectangleBorder>(), reason: label);
        final side = (shape! as RoundedRectangleBorder).side;
        expect(side, isNot(BorderSide.none), reason: label);
        expect(side.width, greaterThan(0), reason: label);
      }

      expectHairlineBorder(theme.cardTheme.shape, 'cardTheme');
      expectHairlineBorder(theme.dialogTheme.shape, 'dialogTheme');
      expectHairlineBorder(theme.bottomSheetTheme.shape, 'bottomSheetTheme');
      expectHairlineBorder(theme.popupMenuTheme.shape, 'popupMenuTheme');
      expectHairlineBorder(theme.drawerTheme.shape, 'drawerTheme');
      expectHairlineBorder(theme.drawerTheme.endShape, 'drawerTheme.endShape');

      final menuSide = theme.menuTheme.style?.side?.resolve(const {});
      expect(menuSide, isNotNull);
      expect(menuSide, isNot(BorderSide.none));
      expect(menuSide!.width, greaterThan(0));

      final searchSide = theme.searchBarTheme.side?.resolve(const {});
      expect(searchSide, isNotNull);
      expect(searchSide, isNot(BorderSide.none));
      expect(searchSide!.width, greaterThan(0));
      final focusedSearchSide = theme.searchBarTheme.side?.resolve(
        const {WidgetState.focused},
      );
      expect(focusedSearchSide, searchSide);
      expect(focusedSearchSide?.color, isNot(theme.colorScheme.primary));
      expect(focusedSearchSide?.width, 1.0);

      expect(theme.navigationDrawerTheme.indicatorShape, isA<StadiumBorder>());
      expect(theme.navigationDrawerTheme.tileHeight, 56);
      final drawerUnselectedStyle = theme.navigationDrawerTheme.labelTextStyle
          ?.resolve(const <WidgetState>{});
      final drawerSelectedStyle = theme.navigationDrawerTheme.labelTextStyle
          ?.resolve(const <WidgetState>{WidgetState.selected});
      expect(drawerUnselectedStyle?.fontSize, 16.0);
      expect(drawerUnselectedStyle?.fontWeight, FontWeight.w400);
      expect(drawerUnselectedStyle?.color, theme.colorScheme.onSurface);
      expect(drawerSelectedStyle?.fontSize, 16.0);
      expect(drawerSelectedStyle?.fontWeight, FontWeight.w600);
      expect(
        drawerSelectedStyle?.color,
        theme.colorScheme.onSecondaryContainer,
      );
      expect(
        theme.navigationDrawerTheme.iconTheme?.resolve(const {})?.size,
        24,
      );
      expect(
        theme.searchBarTheme.shape?.resolve(const {}),
        isA<StadiumBorder>(),
      );
      final tooltipDeco = theme.tooltipTheme.decoration! as BoxDecoration;
      expect(tooltipDeco.borderRadius, BorderRadius.circular(12));
      expect(tooltipDeco.border, isNotNull);
      expect(theme.appBarTheme.backgroundColor, Colors.black);
      expect(theme.appBarTheme.surfaceTintColor, Colors.transparent);
      expect(theme.appBarTheme.shape, isA<Border>());
      expect(theme.chipTheme.side, isNot(BorderSide.none));
      expect(theme.chipTheme.side!.width, greaterThan(0));
      expect(theme.navigationRailTheme.indicatorShape, isA<StadiumBorder>());
    });

    test('Custom palettes derive *Fixed tokens directly from overrides', () {
      for (final palette in AppThemePalette.values) {
        final info = AppThemePalettes.byPalette(palette);
        for (final brightness in Brightness.values) {
          final overrides = brightness == Brightness.dark
              ? info.darkOverrides
              : info.lightOverrides;
          if (overrides == null) continue;
          final customTheme = buildAppTheme(
            brightness: brightness,
            palette: palette,
          );
          final seededScheme = ColorScheme.fromSeed(
            seedColor: info.seedColor,
            brightness: brightness,
            dynamicSchemeVariant: info.variant,
          );
          final expectedPrimaryFixed = Color.lerp(
            overrides.primary,
            Colors.white,
            0.72,
          )!;
          final expectedTertiaryFixed = Color.lerp(
            overrides.tertiary,
            Colors.white,
            0.72,
          )!;
          expect(customTheme.colorScheme.primaryFixed, expectedPrimaryFixed);
          expect(customTheme.colorScheme.tertiaryFixed, expectedTertiaryFixed);
          expect(
            customTheme.colorScheme.primaryFixed,
            isNot(seededScheme.primaryFixed),
          );
        }
      }
    });

    test('Global M3 Expressive sub-themes are configured consistently', () {
      for (final brightness in Brightness.values) {
        final theme = buildAppTheme(brightness: brightness);

        expect(theme.appBarTheme.surfaceTintColor, Colors.transparent);
        expect(theme.visualDensity, VisualDensity.standard);
        expect(theme.materialTapTargetSize, MaterialTapTargetSize.padded);
        expect(theme.chipTheme.shape, RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)));
        expect(theme.dividerTheme.thickness, 1);
        expect(theme.elevatedButtonTheme.variant, StyleVariant.material3Expressive);
        expect(theme.elevatedButtonTheme.style?.shape?.resolve(const {}), isA<StadiumBorder>());
        expect(theme.elevatedButtonTheme.style?.minimumSize?.resolve(const {}), const Size(0, 44));
        expect(theme.filledButtonTheme.style?.shape?.resolve(const {}), isA<StadiumBorder>());
        expect(theme.filledButtonTheme.style?.minimumSize?.resolve(const {}), const Size(0, 44));
        expect(theme.outlinedButtonTheme.style?.shape?.resolve(const {}), isA<StadiumBorder>());
        expect(theme.outlinedButtonTheme.style?.minimumSize?.resolve(const {}), const Size(0, 44));
        expect(theme.textButtonTheme.style?.shape?.resolve(const {}), isA<StadiumBorder>());
        expect(theme.textButtonTheme.style?.minimumSize?.resolve(const {}), const Size(0, 44));
        expect(theme.segmentedButtonTheme.style?.shape?.resolve(const {}), isA<StadiumBorder>());
        expect(theme.segmentedButtonTheme.style?.minimumSize?.resolve(const {}), const Size(0, 44));
        expect(theme.searchBarTheme.shape?.resolve(const {}), isA<StadiumBorder>());
        final defaultSearchSide = theme.searchBarTheme.side?.resolve(const {});
        final focusedSearchSide = theme.searchBarTheme.side?.resolve(
          const {WidgetState.focused},
        );
        expect(focusedSearchSide, defaultSearchSide);
        expect(focusedSearchSide?.color, isNot(theme.colorScheme.primary));
        expect(focusedSearchSide?.width, 1.0);
        expect(theme.navigationDrawerTheme.tileHeight, 56);
        final drawerUnselected = theme.navigationDrawerTheme.labelTextStyle
            ?.resolve(const <WidgetState>{});
        final drawerSelected = theme.navigationDrawerTheme.labelTextStyle
            ?.resolve(const <WidgetState>{WidgetState.selected});
        expect(drawerUnselected?.fontSize, 16.0);
        expect(drawerUnselected?.fontWeight, FontWeight.w400);
        expect(drawerUnselected?.color, theme.colorScheme.onSurface);
        expect(drawerSelected?.fontSize, 16.0);
        expect(drawerSelected?.fontWeight, FontWeight.w600);
        expect(drawerSelected?.color, theme.colorScheme.onSecondaryContainer);
        expect(theme.navigationDrawerTheme.iconTheme?.resolve(const {})?.size, 24);
        expect(theme.listTileTheme.shape, RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)));
        expect(theme.tabBarTheme.indicatorSize, TabBarIndicatorSize.tab);
        expect(theme.tooltipTheme.decoration, isA<BoxDecoration>());
        expect(
          (theme.tooltipTheme.decoration! as BoxDecoration).borderRadius,
          BorderRadius.circular(12),
        );
        expect(theme.navigationRailTheme.indicatorShape, isA<StadiumBorder>());

        expect(theme.snackBarTheme.behavior, SnackBarBehavior.floating);
        expect(theme.snackBarTheme.shape, isA<RoundedRectangleBorder>());
        final snackRadius =
            (theme.snackBarTheme.shape! as RoundedRectangleBorder)
                .borderRadius;
        expect(snackRadius, BorderRadius.circular(16));

        expect(theme.inputDecorationTheme.border, isA<OutlineInputBorder>());
        final inputRadius =
            (theme.inputDecorationTheme.border! as OutlineInputBorder)
                .borderRadius;
        expect(inputRadius, BorderRadius.circular(16));

        expect(theme.expansionTileTheme.shape, const Border());
        expect(theme.expansionTileTheme.collapsedShape, const Border());

        final resolvedUnselectedColor = WidgetStateProperty.resolveAs<Color?>(
          theme.chipTheme.labelStyle?.color,
          const <WidgetState>{},
        );
        final resolvedSelectedColor = WidgetStateProperty.resolveAs<Color?>(
          theme.chipTheme.labelStyle?.color,
          const <WidgetState>{WidgetState.selected},
        );
        expect(resolvedUnselectedColor, theme.colorScheme.onSurface);
        expect(resolvedSelectedColor, theme.colorScheme.onSecondaryContainer);
        expect(
          contrastRatio(
            theme.chipTheme.backgroundColor!,
            resolvedUnselectedColor!,
          ),
          greaterThanOrEqualTo(4.5),
        );
      }
    });

    testWidgets(
      'ChoiceChip unselected and selected labels render with WCAG AA contrast in Light mode',
      (tester) async {
        final lightTheme = buildAppTheme(brightness: Brightness.light);
        await tester.pumpWidget(
          MaterialApp(
            theme: lightTheme,
            home: Scaffold(
              body: DefaultTextStyle(
                style: const TextStyle(color: Colors.white),
                child: Wrap(
                  children: [
                    ChoiceChip(
                      label: const Text('System'),
                      selected: false,
                      onSelected: (_) {},
                    ),
                    ChoiceChip(
                      label: const Text('Light'),
                      selected: true,
                      onSelected: (_) {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final systemText = tester.renderObject<RenderParagraph>(
          find.text('System'),
        );
        final lightText = tester.renderObject<RenderParagraph>(
          find.text('Light'),
        );
        expect(
          systemText.text.style?.color,
          lightTheme.colorScheme.onSurface,
        );
        expect(
          lightText.text.style?.color,
          lightTheme.colorScheme.onSecondaryContainer,
        );
      },
    );

    testWidgets(
      'NavigationDrawer renders destination labels at bodyLarge 16sp (w600 selected / w400 unselected) and 56dp height',
      (tester) async {
        for (final entry in [
          ('light', buildAppTheme(brightness: Brightness.light)),
          ('dark', buildAppTheme(brightness: Brightness.dark)),
          ('amoled', buildAppTheme(brightness: Brightness.dark, useAmoledDark: true)),
        ]) {
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('drawer_theme_${entry.$1}'),
              theme: entry.$2,
              home: Scaffold(
                body: NavigationDrawer(
                  selectedIndex: 0,
                  onDestinationSelected: (_) {},
                  children: const [
                    NavigationDrawerDestination(
                      icon: Icon(Icons.search_rounded),
                      label: Text('Search'),
                    ),
                    NavigationDrawerDestination(
                      icon: Icon(Icons.favorite_rounded),
                      label: Text('Favorites'),
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final selectedPara = tester.renderObject<RenderParagraph>(
            find.text('Search'),
          );
          final unselectedPara = tester.renderObject<RenderParagraph>(
            find.text('Favorites'),
          );
          expect(selectedPara.text.style?.fontSize, 16.0);
          expect(selectedPara.text.style?.fontWeight, FontWeight.w600);
          expect(unselectedPara.text.style?.fontSize, 16.0);
          expect(unselectedPara.text.style?.fontWeight, FontWeight.w400);
        }
      },
    );

    test('Dynamic color scheme is harmonized when defaultBlue is active', () {
      final rawDynamic = ColorScheme.fromSeed(
        seedColor: const Color(0xFF00AA55),
        brightness: Brightness.dark,
      );
      final built = buildAppTheme(
        brightness: Brightness.dark,
        dynamicScheme: rawDynamic,
      );
      expect(built.colorScheme.primary, rawDynamic.primary);
      // Harmonization shifts error slightly toward primary green.
      expect(built.colorScheme.error, isNot(rawDynamic.error));
    });
  });

  group('Unified semantic color helpers WCAG AA contrast', () {
    const lightBg = Color(0xFFFFFFFF);
    const darkBg = Color(0xFF121216);

    test('ratingBadgeColor meets >= 4.5:1 on Light and Dark surfaces', () {
      for (final rating in ['s', 'q', 'e']) {
        final lightColor = ratingBadgeColor(rating, Brightness.light);
        final darkColor = ratingBadgeColor(rating, Brightness.dark);
        expect(
          contrastRatio(lightColor, lightBg),
          greaterThanOrEqualTo(4.5),
          reason: 'ratingBadgeColor($rating, light) too low contrast',
        );
        expect(
          contrastRatio(darkColor, darkBg),
          greaterThanOrEqualTo(4.5),
          reason: 'ratingBadgeColor($rating, dark) too low contrast',
        );
      }
    });

    test('ratingSolidBadgeColors meets >= 4.5:1 foreground/background', () {
      for (final rating in ['s', 'q', 'e', '?']) {
        final pair = ratingSolidBadgeColors(rating);
        expect(
          contrastRatio(pair.background, pair.foreground),
          greaterThanOrEqualTo(4.5),
          reason: 'ratingSolidBadgeColors($rating) too low contrast',
        );
      }
    });

    test('favoriteHeartColor meets >= 4.5:1 on Light and Dark surfaces', () {
      expect(
        contrastRatio(favoriteHeartColor(Brightness.light), lightBg),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrastRatio(favoriteHeartColor(Brightness.dark), darkBg),
        greaterThanOrEqualTo(4.5),
      );
    });

    test('tagCategoryColor artist, copyright, and lore meet >= 4.5:1', () {
      for (final cat in [
        PostTagCategory.artist,
        PostTagCategory.copyright,
        PostTagCategory.lore,
      ]) {
        expect(
          contrastRatio(tagCategoryColor(cat, Brightness.light), lightBg),
          greaterThanOrEqualTo(4.5),
          reason: 'tagCategoryColor($cat, light) too low contrast',
        );
        expect(
          contrastRatio(tagCategoryColor(cat, Brightness.dark), darkBg),
          greaterThanOrEqualTo(4.5),
          reason: 'tagCategoryColor($cat, dark) too low contrast',
        );
      }
    });
  });

  group('FullscreenImageViewer system bar chrome', () {
    testWidgets('forces light status and nav bar icons on black canvas', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.light),
          home: const FullscreenImageViewer(
            imageWidget: SizedBox(width: 200, height: 200),
            title: 'Post #1',
          ),
        ),
      );
      await tester.pumpAndSettle();

      final region = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
        find.descendant(
          of: find.byType(FullscreenImageViewer),
          matching: find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
        ),
      );
      expect(region.value.statusBarIconBrightness, Brightness.light);
      expect(region.value.systemNavigationBarIconBrightness, Brightness.light);
      expect(region.value.systemNavigationBarContrastEnforced, isFalse);
    });
  });

  group('ReverseImageSearchScreen file path dialog lifecycle', () {
    testWidgets(
      'dismissing autofocused file path dialog does not use disposed controller',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final accountRepo = AccountRepository(prefs);
        await accountRepo.load();
        final apiClient = E621ApiClient(
          dio: Dio(),
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: ReverseImageSearchScreen(
              accountRepository: accountRepo,
              apiClient: apiClient,
              storageService: _NoNativePickerStorage(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('reverse_search_pick_file_button')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Select image file path'), findsOneWidget);

        await tester.tap(find.text('Cancel'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();

        expect(find.text('Select image file path'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Desktop platform button & chip minimum touch targets', () {
    testWidgets(
      'buttons and chips keep >=44dp height while AppActionPill=44x44 and AppBottomSearchBar=40x40 on linux, macOS, and windows',
      (tester) async {
        tester.view.physicalSize = const Size(900, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          debugDefaultTargetPlatformOverride = null;
          tester.view.reset();
        });

        for (final platform in [
          TargetPlatform.linux,
          TargetPlatform.macOS,
          TargetPlatform.windows,
        ]) {
          debugDefaultTargetPlatformOverride = platform;
          final controller = TextEditingController();
          addTearDown(controller.dispose);

          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('desktop_sizing_${platform.name}'),
              theme: buildAppTheme(brightness: Brightness.dark),
              home: Scaffold(
                body: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextButton(onPressed: () {}, child: const Text('TextBtn')),
                      FilledButton(onPressed: () {}, child: const Text('FilledBtn')),
                      OutlinedButton(onPressed: () {}, child: const Text('OutlinedBtn')),
                      ElevatedButton(onPressed: () {}, child: const Text('ElevatedBtn')),
                      SegmentedButton<int>(
                        segments: const [
                          ButtonSegment<int>(value: 0, label: Text('One')),
                          ButtonSegment<int>(value: 1, label: Text('Two')),
                        ],
                        selected: const {0},
                        onSelectionChanged: (_) {},
                      ),
                      Wrap(
                        spacing: 8,
                        children: [
                          ChoiceChip(
                            label: const Text('Choice'),
                            selected: true,
                            onSelected: (_) {},
                          ),
                          FilterChip(
                            label: const Text('Filter'),
                            selected: false,
                            onSelected: (_) {},
                          ),
                          ActionChip(
                            label: const Text('Action'),
                            onPressed: () {},
                          ),
                        ],
                      ),
                      AppActionPill(
                        actions: [
                          IconButton(
                            key: ValueKey('pill_btn_${platform.name}'),
                            onPressed: () {},
                            icon: const Icon(Icons.tune_rounded),
                          ),
                        ],
                      ),
                      AppBottomSearchBar(
                        controller: controller,
                        hintText: 'Search...',
                        leading: IconButton(
                          key: ValueKey('search_leading_${platform.name}'),
                          onPressed: () {},
                          icon: const Icon(Icons.menu_rounded),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: platform.name);

          for (final finder in [
            find.widgetWithText(TextButton, 'TextBtn'),
            find.widgetWithText(FilledButton, 'FilledBtn'),
            find.widgetWithText(OutlinedButton, 'OutlinedBtn'),
            find.widgetWithText(ElevatedButton, 'ElevatedBtn'),
            find.byType(SegmentedButton<int>),
            find.widgetWithText(ChoiceChip, 'Choice'),
            find.widgetWithText(FilterChip, 'Filter'),
            find.widgetWithText(ActionChip, 'Action'),
          ]) {
            expect(
              tester.getSize(finder).height,
              greaterThanOrEqualTo(44.0),
              reason: '${platform.name} expected >= 44dp for $finder',
            );
          }

          expect(
            tester.getSize(find.byKey(ValueKey('pill_btn_${platform.name}'))),
            const Size(44, 44),
            reason: '${platform.name} AppActionPill slot must stay 44x44',
          );
          expect(
            tester.getSize(find.byKey(ValueKey('search_leading_${platform.name}'))),
            const Size(40, 40),
            reason: '${platform.name} AppBottomSearchBar slot must stay 40x40',
          );
        }
      },
    );
  });
}
