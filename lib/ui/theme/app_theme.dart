import 'package:dynamic_color/dynamic_color.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/supporter/supporter_models.dart';

/// Default seed color used when OS dynamic color is unavailable or disabled.
const Color kDefaultSeedColor = Color(0xFF005B96);

/// Minimum WCAG 2.1 AA contrast ratio for normal text and semantic icons.
const double _kMinAaContrast = 4.5;

double _contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final lighter = la > lb ? la : lb;
  final darker = la > lb ? lb : la;
  return (lighter + 0.05) / (darker + 0.05);
}

Color _bestOnColor(
  Color background, {
  Color? preferred,
  Color darkInk = const Color(0xFF111216),
  Color lightInk = Colors.white,
}) {
  if (preferred != null &&
      _contrastRatio(background, preferred) >= _kMinAaContrast) {
    return preferred;
  }
  final darkRatio = _contrastRatio(background, darkInk);
  final lightRatio = _contrastRatio(background, lightInk);
  final candidate = darkRatio >= lightRatio ? darkInk : lightInk;
  if (_contrastRatio(background, candidate) >= _kMinAaContrast) {
    return candidate;
  }
  final blackRatio = _contrastRatio(background, Colors.black);
  final whiteRatio = _contrastRatio(background, Colors.white);
  return blackRatio >= whiteRatio ? Colors.black : Colors.white;
}

({Color container, Color onContainer}) _deriveContainerPair({
  required Color accent,
  required Color surface,
  required Brightness brightness,
}) {
  if (brightness == Brightness.dark) {
    final container = Color.lerp(surface, accent, 0.24)!;
    var onContainer = Color.lerp(accent, Colors.white, 0.72)!;
    if (_contrastRatio(container, onContainer) < _kMinAaContrast) {
      onContainer = _bestOnColor(container, lightInk: Colors.white);
    }
    return (container: container, onContainer: onContainer);
  }
  final container = Color.lerp(surface, accent, 0.18)!;
  var onContainer = Color.lerp(accent, const Color(0xFF0E1014), 0.65)!;
  if (_contrastRatio(container, onContainer) < _kMinAaContrast) {
    onContainer = _bestOnColor(container, darkInk: const Color(0xFF0E1014));
  }
  return (container: container, onContainer: onContainer);
}

({Color fixed, Color fixedDim, Color onFixed, Color onFixedVariant})
_deriveFixedTokens(Color accent) {
  final fixed = Color.lerp(accent, Colors.white, 0.72)!;
  var fixedDim = Color.lerp(accent, Colors.white, 0.54)!;
  final onFixed = _bestOnColor(
    fixed,
    darkInk: const Color(0xFF0E1014),
    lightInk: Colors.white,
  );
  if (_contrastRatio(fixedDim, onFixed) < _kMinAaContrast) {
    fixedDim = Color.lerp(fixedDim, fixed, 0.45)!;
  }
  final preferredVariant = Color.lerp(accent, const Color(0xFF1A1C22), 0.72)!;
  final onFixedVariant =
      (_contrastRatio(fixed, preferredVariant) >= _kMinAaContrast &&
          _contrastRatio(fixedDim, preferredVariant) >= _kMinAaContrast)
      ? preferredVariant
      : _bestOnColor(
          fixedDim,
          preferred: onFixed,
          darkInk: const Color(0xFF1A1C22),
          lightInk: Colors.white,
        );
  return (
    fixed: fixed,
    fixedDim: fixedDim,
    onFixed: onFixed,
    onFixedVariant: onFixedVariant,
  );
}

ColorScheme _applyCustomOverrides(
  ColorScheme base,
  ThemePaletteOverrides overrides,
  Brightness brightness,
) {
  final isDark = brightness == Brightness.dark;
  final darkInk = isDark
      ? Color.lerp(overrides.surfaceLow, Colors.black, 0.25)!
      : const Color(0xFF111216);
  const lightInk = Colors.white;

  final onPrimary = _bestOnColor(
    overrides.primary,
    preferred: overrides.onPrimary,
    darkInk: darkInk,
    lightInk: lightInk,
  );
  final onSecondary = _bestOnColor(
    overrides.secondary,
    darkInk: darkInk,
    lightInk: lightInk,
  );
  final onTertiary = _bestOnColor(
    overrides.tertiary,
    darkInk: darkInk,
    lightInk: lightInk,
  );

  final primaryPair = _deriveContainerPair(
    accent: overrides.primary,
    surface: overrides.surface,
    brightness: brightness,
  );
  final secondaryPair = _deriveContainerPair(
    accent: overrides.secondary,
    surface: overrides.surface,
    brightness: brightness,
  );
  final tertiaryPair = _deriveContainerPair(
    accent: overrides.tertiary,
    surface: overrides.surface,
    brightness: brightness,
  );
  final primaryFixedTokens = _deriveFixedTokens(overrides.primary);
  final secondaryFixedTokens = _deriveFixedTokens(overrides.secondary);
  final tertiaryFixedTokens = _deriveFixedTokens(overrides.tertiary);

  final onSurface = _bestOnColor(
    overrides.surface,
    preferred: isDark
        ? Color.lerp(const Color(0xFFECEEF4), overrides.primary, 0.04)!
        : Color.lerp(const Color(0xFF1A1C20), overrides.primary, 0.04)!,
    darkInk: const Color(0xFF14161A),
    lightInk: const Color(0xFFF3F4F8),
  );
  bool meetsSurfaceAndHighest(Color fg) =>
      _contrastRatio(overrides.surface, fg) >= _kMinAaContrast &&
      _contrastRatio(overrides.surfaceHigh, fg) >= _kMinAaContrast &&
      _contrastRatio(overrides.surfaceHighest, fg) >= _kMinAaContrast;

  var onSurfaceVariant = Color.lerp(onSurface, overrides.surface, 0.26)!;
  if (!meetsSurfaceAndHighest(onSurfaceVariant)) {
    for (final t in const [0.20, 0.14, 0.08, 0.0]) {
      final candidate = Color.lerp(onSurface, overrides.surface, t)!;
      if (meetsSurfaceAndHighest(candidate)) {
        onSurfaceVariant = candidate;
        break;
      }
    }
  }
  if (!meetsSurfaceAndHighest(onSurfaceVariant)) {
    onSurfaceVariant = _bestOnColor(
      overrides.surfaceHighest,
      preferred: onSurface,
      darkInk: const Color(0xFF0E1014),
      lightInk: Colors.white,
    );
  }

  final outline = Color.lerp(overrides.surface, onSurface, 0.44)!;
  final outlineVariant = Color.lerp(overrides.surface, onSurface, 0.22)!;

  final Color surfaceContainerLowest;
  final Color surfaceDim;
  final Color surfaceContainerLow;
  final Color surfaceBright;

  if (isDark) {
    surfaceContainerLowest = Color.lerp(overrides.surfaceLow, Colors.black, 0.30)!;
    surfaceDim = overrides.surfaceLow;
    surfaceContainerLow = Color.lerp(
      overrides.surface,
      overrides.surfaceContainer,
      0.50,
    )!;
    surfaceBright = Color.lerp(overrides.surfaceHighest, Colors.white, 0.08)!;
  } else {
    surfaceContainerLowest = Color.lerp(overrides.surface, Colors.white, 0.65)!;
    surfaceBright = Color.lerp(overrides.surface, Colors.white, 0.30)!;
    surfaceContainerLow = overrides.surfaceLow;
    surfaceDim = Color.lerp(overrides.surfaceHighest, Colors.black, 0.08)!;
  }

  return base.copyWith(
    primary: overrides.primary,
    onPrimary: onPrimary,
    primaryContainer: primaryPair.container,
    onPrimaryContainer: primaryPair.onContainer,
    primaryFixed: primaryFixedTokens.fixed,
    primaryFixedDim: primaryFixedTokens.fixedDim,
    onPrimaryFixed: primaryFixedTokens.onFixed,
    onPrimaryFixedVariant: primaryFixedTokens.onFixedVariant,
    secondary: overrides.secondary,
    onSecondary: onSecondary,
    secondaryContainer: secondaryPair.container,
    onSecondaryContainer: secondaryPair.onContainer,
    secondaryFixed: secondaryFixedTokens.fixed,
    secondaryFixedDim: secondaryFixedTokens.fixedDim,
    onSecondaryFixed: secondaryFixedTokens.onFixed,
    onSecondaryFixedVariant: secondaryFixedTokens.onFixedVariant,
    tertiary: overrides.tertiary,
    onTertiary: onTertiary,
    tertiaryContainer: tertiaryPair.container,
    onTertiaryContainer: tertiaryPair.onContainer,
    tertiaryFixed: tertiaryFixedTokens.fixed,
    tertiaryFixedDim: tertiaryFixedTokens.fixedDim,
    onTertiaryFixed: tertiaryFixedTokens.onFixed,
    onTertiaryFixedVariant: tertiaryFixedTokens.onFixedVariant,
    surface: overrides.surface,
    onSurface: onSurface,
    onSurfaceVariant: onSurfaceVariant,
    surfaceDim: surfaceDim,
    surfaceBright: surfaceBright,
    surfaceContainerLowest: surfaceContainerLowest,
    surfaceContainerLow: surfaceContainerLow,
    surfaceContainer: overrides.surfaceContainer,
    surfaceContainerHigh: overrides.surfaceHigh,
    surfaceContainerHighest: overrides.surfaceHighest,
    surfaceTint: overrides.primary,
    outline: outline,
    outlineVariant: outlineVariant,
    inverseSurface: onSurface,
    onInverseSurface: overrides.surface,
    inversePrimary: isDark
        ? Color.lerp(overrides.primary, Colors.black, 0.35)!
        : Color.lerp(overrides.primary, Colors.white, 0.35)!,
  );
}

ColorScheme _ensureAccentContrast(ColorScheme scheme) {
  return scheme.copyWith(
    onPrimary: _bestOnColor(scheme.primary, preferred: scheme.onPrimary),
    onSecondary: _bestOnColor(scheme.secondary, preferred: scheme.onSecondary),
    onTertiary: _bestOnColor(scheme.tertiary, preferred: scheme.onTertiary),
    onPrimaryContainer: _bestOnColor(
      scheme.primaryContainer,
      preferred: scheme.onPrimaryContainer,
    ),
    onSecondaryContainer: _bestOnColor(
      scheme.secondaryContainer,
      preferred: scheme.onSecondaryContainer,
    ),
    onTertiaryContainer: _bestOnColor(
      scheme.tertiaryContainer,
      preferred: scheme.onTertiaryContainer,
    ),
    surfaceTint: scheme.primary,
  );
}

/// Builds the app's Material 3 Expressive [ThemeData] for [brightness].
///
/// When [palette] is a custom supporter palette (anything other than
/// [AppThemePalette.defaultBlue]), its handcrafted seed & scheme variant take
/// precedence over [dynamicScheme]. When [useAmoledDark] is enabled in dark
/// mode, surface backgrounds become pure `#000000` black for OLED displays with
/// harmonized OLED surface tiers and crisp hairline borders on elevated chrome.
ThemeData buildAppTheme({
  required Brightness brightness,
  ColorScheme? dynamicScheme,
  AppThemePalette palette = AppThemePalette.defaultBlue,
  bool useAmoledDark = false,
}) {
  final paletteInfo = AppThemePalettes.byPalette(palette);
  final useCustomPalette = palette != AppThemePalette.defaultBlue;

  late ColorScheme scheme;
  if (!useCustomPalette && dynamicScheme != null) {
    final harmonized = dynamicScheme.harmonized();
    // Android's dynamic_color plugin can leave M3 surfaceContainer* slots on
    // neutral fallback greys; synthesize an expressive tonal surface ladder
    // seeded from the wallpaper's primary while keeping the OS accents intact.
    final tonal = ColorScheme.fromSeed(
      seedColor: harmonized.primary,
      brightness: brightness,
      dynamicSchemeVariant: DynamicSchemeVariant.expressive,
    );
    scheme = harmonized.copyWith(
      surface: tonal.surface,
      surfaceDim: tonal.surfaceDim,
      surfaceBright: tonal.surfaceBright,
      surfaceContainerLowest: tonal.surfaceContainerLowest,
      surfaceContainerLow: tonal.surfaceContainerLow,
      surfaceContainer: tonal.surfaceContainer,
      surfaceContainerHigh: tonal.surfaceContainerHigh,
      surfaceContainerHighest: tonal.surfaceContainerHighest,
    );
  } else {
    scheme = ColorScheme.fromSeed(
      seedColor: useCustomPalette ? paletteInfo.seedColor : kDefaultSeedColor,
      brightness: brightness,
      dynamicSchemeVariant: useCustomPalette
          ? paletteInfo.variant
          : DynamicSchemeVariant.expressive,
    );
  }

  final overrides = brightness == Brightness.dark
      ? paletteInfo.darkOverrides
      : paletteInfo.lightOverrides;
  if (useCustomPalette && overrides != null) {
    scheme = _applyCustomOverrides(scheme, overrides, brightness);
  } else {
    scheme = _ensureAccentContrast(scheme);
  }

  final applyAmoled = brightness == Brightness.dark && useAmoledDark;
  if (applyAmoled) {
    scheme = scheme.copyWith(
      surface: Colors.black,
      surfaceDim: Colors.black,
      surfaceContainerLowest: Colors.black,
      surfaceContainerLow: Color.lerp(
        const Color(0xFF0A0A0C),
        scheme.primary,
        0.03,
      )!,
      surfaceContainer: Color.lerp(
        const Color(0xFF121215),
        scheme.primary,
        0.04,
      )!,
      surfaceContainerHigh: Color.lerp(
        const Color(0xFF1A1A1F),
        scheme.primary,
        0.05,
      )!,
      surfaceContainerHighest: Color.lerp(
        const Color(0xFF23232A),
        scheme.primary,
        0.06,
      )!,
      surfaceBright: Color.lerp(
        const Color(0xFF2D2D36),
        scheme.primary,
        0.07,
      )!,
    );
  }

  final amoledBorderSide = applyAmoled
      ? BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.42))
      : BorderSide.none;

  // Crisp Material 3 keyboard focus & desktop hover highlights across Light,
  // Dark, and pure-black AMOLED themes.
  final focusHighlight = scheme.primary.withValues(
    alpha: applyAmoled ? 0.24 : (brightness == Brightness.dark ? 0.20 : 0.14),
  );
  final hoverHighlight = scheme.primary.withValues(
    alpha: applyAmoled ? 0.12 : (brightness == Brightness.dark ? 0.10 : 0.08),
  );
  final focusedBorderSide = BorderSide(color: scheme.primary, width: 2);
  final focusRingSide = WidgetStateProperty.resolveWith<BorderSide?>((states) {
    if (states.contains(WidgetState.focused)) {
      return focusedBorderSide;
    }
    return null;
  });
  final focusOverlay = WidgetStateProperty.resolveWith<Color?>((states) {
    if (states.contains(WidgetState.focused)) {
      return focusHighlight;
    }
    return null;
  });

  final rawBaseTheme = ThemeData(
    useMaterial3: true,
    brightness: brightness,
  );
  final baseTextTheme = ThemeData.localize(
    rawBaseTheme,
    rawBaseTheme.typography.englishLike,
  ).textTheme;

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    focusColor: focusHighlight,
    hoverColor: hoverHighlight,
    visualDensity: VisualDensity.standard,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    scaffoldBackgroundColor: applyAmoled ? Colors.black : scheme.surface,
    // Enable Material 3 Expressive button shapes, springs, and indicators.
    iconButtonTheme: IconButtonThemeData(
      variant: StyleVariant.material3Expressive,
      style: ButtonStyle(
        overlayColor: focusOverlay,
        side: focusRingSide,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      variant: StyleVariant.material3Expressive,
      style: ButtonStyle(
        shape: const WidgetStatePropertyAll(StadiumBorder()),
        minimumSize: const WidgetStatePropertyAll(Size(0, 44)),
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.padded,
        overlayColor: focusOverlay,
        side: focusRingSide,
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return scheme.secondaryContainer;
          }
          return scheme.surfaceContainerHigh;
        }),
        foregroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return scheme.onSurface.withValues(alpha: 0.38);
          }
          if (states.contains(WidgetState.selected)) {
            return scheme.onSecondaryContainer;
          }
          return scheme.onSurface;
        }),
        iconColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return scheme.onSurface.withValues(alpha: 0.38);
          }
          if (states.contains(WidgetState.selected)) {
            return scheme.onSecondaryContainer;
          }
          return scheme.onSurfaceVariant;
        }),
        overlayColor: focusOverlay,
        side: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.focused)) {
            return focusedBorderSide;
          }
          return BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.7));
        }),
        minimumSize: const WidgetStatePropertyAll(Size(0, 44)),
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.padded,
        shape: WidgetStateProperty.all(const StadiumBorder()),
      ),
    ),
    // ignore: deprecated_member_use
    progressIndicatorTheme: const ProgressIndicatorThemeData(year2023: false),
    // ignore: deprecated_member_use
    sliderTheme: const SliderThemeData(year2023: false),
    cardTheme: CardThemeData(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: amoledBorderSide,
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(28),
        side: amoledBorderSide,
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      modalBackgroundColor: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      dragHandleColor: scheme.onSurfaceVariant.withValues(alpha: 0.4),
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        side: amoledBorderSide,
      ),
    ),
    drawerTheme: DrawerThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.horizontal(right: Radius.circular(24)),
        side: amoledBorderSide,
      ),
      endShape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.horizontal(left: Radius.circular(24)),
        side: amoledBorderSide,
      ),
    ),
    navigationDrawerTheme: NavigationDrawerThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      indicatorColor: scheme.secondaryContainer,
      indicatorShape: const StadiumBorder(),
      tileHeight: 56,
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return baseTextTheme.bodyLarge?.copyWith(
          color: selected ? scheme.onSecondaryContainer : scheme.onSurface,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
        );
      }),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(
          size: 24,
          color: selected ? scheme.onSecondaryContainer : scheme.onSurface,
        );
      }),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: amoledBorderSide,
      ),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainerHigh),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
        side: WidgetStatePropertyAll(amoledBorderSide),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: amoledBorderSide,
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: scheme.primary, width: 2),
      ),
    ),
    expansionTileTheme: const ExpansionTileThemeData(
      shape: Border(),
      collapsedShape: Border(),
    ),
    searchBarTheme: SearchBarThemeData(
      backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainerHigh),
      surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      overlayColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.focused)) {
          return Colors.transparent;
        }
        return null;
      }),
      elevation: const WidgetStatePropertyAll(0),
      shape: const WidgetStatePropertyAll(StadiumBorder()),
      side: WidgetStatePropertyAll(
        applyAmoled
            ? amoledBorderSide
            : BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.35)),
      ),
    ),
    appBarTheme: AppBarThemeData(
      backgroundColor: applyAmoled ? Colors.black : scheme.surface,
      foregroundColor: scheme.onSurface,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: applyAmoled ? 0 : 2,
      shape: applyAmoled
          ? Border(
              bottom: BorderSide(
                color: scheme.outlineVariant.withValues(alpha: 0.42),
              ),
            )
          : null,
    ),
    chipTheme: ChipThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      selectedColor: scheme.secondaryContainer,
      secondarySelectedColor: scheme.secondaryContainer,
      disabledColor: scheme.surfaceContainerLow,
      checkmarkColor: scheme.onSecondaryContainer,
      labelStyle: (baseTextTheme.labelLarge ?? const TextStyle()).copyWith(
        color: WidgetStateColor.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return scheme.onSurface.withValues(alpha: 0.38);
          }
          if (states.contains(WidgetState.selected)) {
            return scheme.onSecondaryContainer;
          }
          return scheme.onSurface;
        }),
      ),
      secondaryLabelStyle: baseTextTheme.labelLarge?.copyWith(
        color: scheme.onSecondaryContainer,
      ),
      side: WidgetStateBorderSide.resolveWith((states) {
        if (states.contains(WidgetState.focused)) {
          return focusedBorderSide;
        }
        return applyAmoled
            ? amoledBorderSide
            : BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.45));
      }),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant.withValues(alpha: 0.45),
      thickness: 1,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        shape: const WidgetStatePropertyAll(StadiumBorder()),
        minimumSize: const WidgetStatePropertyAll(Size(0, 44)),
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.padded,
        side: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.focused)) {
            return BorderSide(color: scheme.onSurface, width: 2);
          }
          return null;
        }),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(
        shape: const WidgetStatePropertyAll(StadiumBorder()),
        minimumSize: const WidgetStatePropertyAll(Size(0, 44)),
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.padded,
        overlayColor: focusOverlay,
        side: focusRingSide,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        shape: const WidgetStatePropertyAll(StadiumBorder()),
        minimumSize: const WidgetStatePropertyAll(Size(0, 44)),
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.padded,
        overlayColor: focusOverlay,
        side: focusRingSide,
      ),
    ),
    listTileTheme: ListTileThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      iconColor: scheme.onSurfaceVariant,
    ),
    tabBarTheme: TabBarThemeData(
      indicatorColor: scheme.primary,
      labelColor: scheme.primary,
      unselectedLabelColor: scheme.onSurfaceVariant,
      dividerColor: scheme.outlineVariant.withValues(alpha: 0.45),
      indicatorSize: TabBarIndicatorSize.tab,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: scheme.inverseSurface,
        borderRadius: BorderRadius.circular(12),
        border: applyAmoled ? Border.fromBorderSide(amoledBorderSide) : null,
      ),
      textStyle: baseTextTheme.bodySmall?.copyWith(
        color: scheme.onInverseSurface,
      ),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      indicatorColor: scheme.secondaryContainer,
      indicatorShape: const StadiumBorder(),
      selectedIconTheme: IconThemeData(color: scheme.onSecondaryContainer),
      unselectedIconTheme: IconThemeData(color: scheme.onSurfaceVariant),
      selectedLabelTextStyle: baseTextTheme.labelMedium?.copyWith(
        color: scheme.onSecondaryContainer,
        fontWeight: FontWeight.w600,
      ),
      unselectedLabelTextStyle: baseTextTheme.labelMedium?.copyWith(
        color: scheme.onSurfaceVariant,
      ),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: <TargetPlatform, PageTransitionsBuilder>{
        TargetPlatform.linux: _DesktopFadePageTransitionsBuilder(),
        TargetPlatform.windows: _DesktopFadePageTransitionsBuilder(),
        TargetPlatform.macOS: _DesktopFadePageTransitionsBuilder(),
      },
    ),
  );
}

/// Subtle opacity-only page transition for desktop platforms so pushing or
/// popping nested routes never zooms or shrinks the entire app window like a
/// full-screen mobile app relaunch.
class _DesktopFadePageTransitionsBuilder extends PageTransitionsBuilder {
  const _DesktopFadePageTransitionsBuilder();

  static final Animatable<double> _easeOutTween = CurveTween(
    curve: Curves.easeOutCubic,
  );

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return child;
    }
    return FadeTransition(
      opacity: animation.drive(_easeOutTween),
      child: child,
    );
  }
}
