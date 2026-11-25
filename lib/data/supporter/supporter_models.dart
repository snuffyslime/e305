import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';

/// Build-time distribution channel selector.
///
/// Defaults to `'fdroid'` so direct source builds (F-Droid, IzzyOnDroid, and
/// plain `flutter build` invocations with no `--dart-define`) ship with all
/// monetized features disabled by default.
///
/// Supported values:
/// - `'fdroid'` / `'izzyondroid'` (default): No monetized features at all.
/// - `'github'`: Monetized perks enabled with Google Play Billing (Android) +
///   voluntary GitHub Sponsors & Patreon links.
/// - `'play_store'`: Monetized perks enabled with Google Play Billing +
///   voluntary GitHub Sponsors & Patreon links (with non-unlocking warning).
const String kDistributionChannel = String.fromEnvironment(
  'E305_DISTRIBUTION',
  defaultValue: 'fdroid',
);

/// Build-time flag indicating whether this binary is distributed through
/// Google Play Store.
///
/// Play Store builds use native Google Play Billing only for unlocking digital
/// perks (custom themes, AMOLED dark, custom app logos) to stay compliant with
/// Google Play payment policies.
const bool kIsStoreBuild = bool.fromEnvironment(
  'E305_STORE_BUILD',
  defaultValue: kDistributionChannel == 'play_store',
);

/// Build-time flag controlling whether monetized features (Support e305,
/// custom themes, AMOLED dark, custom app logos, and donation UI) are compiled
/// into the active UI.
///
/// Defaults to `false` for direct source builds (F-Droid / IzzyOnDroid), and
/// activates automatically for Play Store (`E305_DISTRIBUTION=play_store` /
/// `E305_STORE_BUILD=true`) and GitHub (`E305_DISTRIBUTION=github`) builds, or
/// when explicitly enabled via `--dart-define=E305_ENABLE_MONETIZATION=true`.
const bool kEnableMonetizedFeatures = bool.fromEnvironment(
  'E305_ENABLE_MONETIZATION',
  defaultValue: kIsStoreBuild || kDistributionChannel == 'github',
);

/// Build-time flag controlling whether Google Play Billing donation UI is
/// enabled on builds with monetization active (both Play Store and GitHub
/// Android builds). Enabled by default (`true`) in preparation for Play Store
/// releases; can still be disabled explicitly via
/// `--dart-define=E305_ENABLE_STORE_DONATIONS=false`.
const bool kEnableStoreDonations = bool.fromEnvironment(
  'E305_ENABLE_STORE_DONATIONS',
  defaultValue: true,
);

/// Whether monetized features (Support e305, custom themes, AMOLED dark,
/// custom app logos, and donations) should be exposed on [platform].
///
/// Always `false` on iOS (monetized features are removed on iOS for now), and
/// `false` by default on F-Droid / IzzyOnDroid source builds.
bool isMonetizationEnabledForPlatform({
  TargetPlatform? platform,
  bool? enableMonetizedFeaturesOverride,
}) {
  final target = platform ?? defaultTargetPlatform;
  if (target == TargetPlatform.iOS) return false;
  return enableMonetizedFeaturesOverride ?? kEnableMonetizedFeatures;
}

/// Whether native Google Play Billing donation UI should be active on
/// [platform].
///
/// Enabled on Android Play Store and GitHub builds (where monetization and
/// [kEnableStoreDonations] are both enabled), and disabled on iOS, F-Droid,
/// IzzyOnDroid, and desktop platforms.
bool isStoreDonationsEnabledForPlatform({
  TargetPlatform? platform,
  bool? enableMonetizedFeaturesOverride,
  bool? enableStoreDonationsOverride,
}) {
  final target = platform ?? defaultTargetPlatform;
  if (target != TargetPlatform.android) return false;
  if (!isMonetizationEnabledForPlatform(
    platform: target,
    enableMonetizedFeaturesOverride: enableMonetizedFeaturesOverride,
  )) {
    return false;
  }
  return enableStoreDonationsOverride ?? kEnableStoreDonations;
}

/// Public GitHub Sponsors page URL for `e305` supporter donations (0% platform
/// fee on personal accounts).
const String kGithubSponsorsDonationUrl =
    'https://github.com/sponsors/snuffyslime';

/// Public Patreon page URL for `e305` supporter donations.
const String kPatreonDonationUrl = 'https://www.patreon.com/snuffyslime';

/// Minimum donation amount (USD) that unlocks all Supporter perks.
const double kSupporterMinimumUsd = 1.0;

/// Handcrafted Material 3 Expressive and iconic community color palettes.
enum AppThemePalette {
  defaultBlue,
  catppuccin,
  dracula,
  nord,
  gruvbox,
  tokyoNight,
  rosePine,
  solarized,
  kanagawa,
  everforest,
  oneDark,
  e621Midnight,
  foxEmber,
  forestMoss,
  sakuraBloom,
  amethystDusk,
  sunsetAmber,
  crimsonVelvet,
  cyberTeal,
  monochromeSlate,
}

/// Optional authentic surface & accent overrides for iconic community themes
/// (Catppuccin, Dracula, Nord, Gruvbox, Tokyo Night, Rosé Pine, etc.) so
/// their signature dark/light surfaces match the real colorschemes closely.
class ThemePaletteOverrides {
  const ThemePaletteOverrides({
    required this.surface,
    required this.surfaceLow,
    required this.surfaceContainer,
    required this.surfaceHigh,
    required this.surfaceHighest,
    required this.primary,
    required this.onPrimary,
    required this.secondary,
    required this.tertiary,
  });

  final Color surface;
  final Color surfaceLow;
  final Color surfaceContainer;
  final Color surfaceHigh;
  final Color surfaceHighest;
  final Color primary;
  final Color onPrimary;
  final Color secondary;
  final Color tertiary;
}

/// Metadata describing an [AppThemePalette].
class AppThemePaletteInfo {
  const AppThemePaletteInfo({
    required this.palette,
    required this.name,
    required this.subtitle,
    required this.seedColor,
    required this.variant,
    required this.requiresSupporter,
    this.darkOverrides,
    this.lightOverrides,
  });

  final AppThemePalette palette;
  final String name;
  final String subtitle;
  final Color seedColor;
  final DynamicSchemeVariant variant;
  final bool requiresSupporter;
  final ThemePaletteOverrides? darkOverrides;
  final ThemePaletteOverrides? lightOverrides;

  String get id => palette.name;
}

/// Complete catalog of built-in, popular community, and supporter themes.
class AppThemePalettes {
  static const List<AppThemePaletteInfo> all = [
    AppThemePaletteInfo(
      palette: AppThemePalette.defaultBlue,
      name: 'e305 Classic',
      subtitle: 'Default deep blue (or OS Dynamic Color)',
      seedColor: Color(0xFF005B96),
      variant: DynamicSchemeVariant.expressive,
      requiresSupporter: false,
    ),
    // --- Popular Community Themes ---
    AppThemePaletteInfo(
      palette: AppThemePalette.catppuccin,
      name: 'Catppuccin',
      subtitle: 'Soothing pastel Mocha (dark) & Latte (light)',
      seedColor: Color(0xFFCBA6F7),
      variant: DynamicSchemeVariant.fidelity,
      requiresSupporter: false,
      darkOverrides: ThemePaletteOverrides(
        surface: Color(0xFF1E1E2E),
        surfaceLow: Color(0xFF181825),
        surfaceContainer: Color(0xFF242436),
        surfaceHigh: Color(0xFF313244),
        surfaceHighest: Color(0xFF45475A),
        primary: Color(0xFFCBA6F7),
        onPrimary: Color(0xFF11111B),
        secondary: Color(0xFFF5C2E7),
        tertiary: Color(0xFF94E2D5),
      ),
      lightOverrides: ThemePaletteOverrides(
        surface: Color(0xFFEFF1F5),
        surfaceLow: Color(0xFFE6E9EF),
        surfaceContainer: Color(0xFFDCE0E8),
        surfaceHigh: Color(0xFFCCD0DA),
        surfaceHighest: Color(0xFFBCC0CC),
        primary: Color(0xFF8839EF),
        onPrimary: Color(0xFFFFFFFF),
        secondary: Color(0xFFB52B8E),
        tertiary: Color(0xFF0F767C),
      ),
    ),
    AppThemePaletteInfo(
      palette: AppThemePalette.dracula,
      name: 'Dracula',
      subtitle: 'Classic vampire dark with purple, pink & cyan',
      seedColor: Color(0xFFBD93F9),
      variant: DynamicSchemeVariant.vibrant,
      requiresSupporter: false,
      darkOverrides: ThemePaletteOverrides(
        surface: Color(0xFF282A36),
        surfaceLow: Color(0xFF21222C),
        surfaceContainer: Color(0xFF313444),
        surfaceHigh: Color(0xFF3B3E52),
        surfaceHighest: Color(0xFF44475A),
        primary: Color(0xFFBD93F9),
        onPrimary: Color(0xFF1E1F29),
        secondary: Color(0xFFFF79C6),
        tertiary: Color(0xFF8BE9FD),
      ),
    ),
    AppThemePaletteInfo(
      palette: AppThemePalette.nord,
      name: 'Nord',
      subtitle: 'Arctic Polar Night slate & icy Frost blues',
      seedColor: Color(0xFF88C0D0),
      variant: DynamicSchemeVariant.fidelity,
      requiresSupporter: false,
      darkOverrides: ThemePaletteOverrides(
        surface: Color(0xFF2E3440),
        surfaceLow: Color(0xFF272C36),
        surfaceContainer: Color(0xFF3B4252),
        surfaceHigh: Color(0xFF434C5E),
        surfaceHighest: Color(0xFF4C566A),
        primary: Color(0xFF88C0D0),
        onPrimary: Color(0xFF242933),
        secondary: Color(0xFF81A1C1),
        tertiary: Color(0xFFA3BE8C),
      ),
      lightOverrides: ThemePaletteOverrides(
        surface: Color(0xFFECEFF4),
        surfaceLow: Color(0xFFE5E9F0),
        surfaceContainer: Color(0xFFD8DEE9),
        surfaceHigh: Color(0xFFCDD5E3),
        surfaceHighest: Color(0xFFC2CCDC),
        primary: Color(0xFF3F638F),
        onPrimary: Color(0xFFFFFFFF),
        secondary: Color(0xFF466B8F),
        tertiary: Color(0xFF336F6E),
      ),
    ),
    AppThemePaletteInfo(
      palette: AppThemePalette.gruvbox,
      name: 'Gruvbox',
      subtitle: 'Retro groove warm charcoal, amber & olive',
      seedColor: Color(0xFFFE8019),
      variant: DynamicSchemeVariant.fidelity,
      requiresSupporter: false,
      darkOverrides: ThemePaletteOverrides(
        surface: Color(0xFF282828),
        surfaceLow: Color(0xFF1D2021),
        surfaceContainer: Color(0xFF32302F),
        surfaceHigh: Color(0xFF3C3836),
        surfaceHighest: Color(0xFF504945),
        primary: Color(0xFFFE8019),
        onPrimary: Color(0xFF1D2021),
        secondary: Color(0xFFFABD2F),
        tertiary: Color(0xFF8EC07C),
      ),
      lightOverrides: ThemePaletteOverrides(
        surface: Color(0xFFFBF1C7),
        surfaceLow: Color(0xFFF2E5BC),
        surfaceContainer: Color(0xFFEBDBB2),
        surfaceHigh: Color(0xFFE0CFA0),
        surfaceHighest: Color(0xFFD5C4A1),
        primary: Color(0xFFAF3A03),
        onPrimary: Color(0xFFFFFFFF),
        secondary: Color(0xFF8F5B00),
        tertiary: Color(0xFF3B7050),
      ),
    ),
    AppThemePaletteInfo(
      palette: AppThemePalette.tokyoNight,
      name: 'Tokyo Night',
      subtitle: 'Neon Tokyo midnight blue, indigo & cyan',
      seedColor: Color(0xFF7AA2F7),
      variant: DynamicSchemeVariant.fidelity,
      requiresSupporter: false,
      darkOverrides: ThemePaletteOverrides(
        surface: Color(0xFF1A1B26),
        surfaceLow: Color(0xFF16161E),
        surfaceContainer: Color(0xFF24283B),
        surfaceHigh: Color(0xFF2F354D),
        surfaceHighest: Color(0xFF414868),
        primary: Color(0xFF7AA2F7),
        onPrimary: Color(0xFF15161E),
        secondary: Color(0xFFBB9AF7),
        tertiary: Color(0xFF7DCFFF),
      ),
    ),
    AppThemePaletteInfo(
      palette: AppThemePalette.rosePine,
      name: 'Rosé Pine',
      subtitle: 'Soho velvet plum, muted rose & iris',
      seedColor: Color(0xFFEBBCBA),
      variant: DynamicSchemeVariant.fidelity,
      requiresSupporter: false,
      darkOverrides: ThemePaletteOverrides(
        surface: Color(0xFF191724),
        surfaceLow: Color(0xFF13111C),
        surfaceContainer: Color(0xFF26233A),
        surfaceHigh: Color(0xFF312D48),
        surfaceHighest: Color(0xFF403D52),
        primary: Color(0xFFEBBCBA),
        onPrimary: Color(0xFF191724),
        secondary: Color(0xFFC4A7E7),
        tertiary: Color(0xFF9CCFD8),
      ),
      lightOverrides: ThemePaletteOverrides(
        surface: Color(0xFFFAF4ED),
        surfaceLow: Color(0xFFF5ECE3),
        surfaceContainer: Color(0xFFF2E9E1),
        surfaceHigh: Color(0xFFE8DDD4),
        surfaceHighest: Color(0xFFDFDAD9),
        primary: Color(0xFFA64B4D),
        onPrimary: Color(0xFFFFFFFF),
        secondary: Color(0xFF6E568A),
        tertiary: Color(0xFF2C6E7A),
      ),
    ),
    AppThemePaletteInfo(
      palette: AppThemePalette.solarized,
      name: 'Solarized',
      subtitle: 'Precision low-glare deep teal & warm parchment',
      seedColor: Color(0xFF268BD2),
      variant: DynamicSchemeVariant.fidelity,
      requiresSupporter: false,
      darkOverrides: ThemePaletteOverrides(
        surface: Color(0xFF002B36),
        surfaceLow: Color(0xFF00212B),
        surfaceContainer: Color(0xFF073642),
        surfaceHigh: Color(0xFF0E4554),
        surfaceHighest: Color(0xFF185566),
        primary: Color(0xFF4DA6E8),
        onPrimary: Color(0xFF001F29),
        secondary: Color(0xFF38B2A9),
        tertiary: Color(0xFFD4A520),
      ),
      lightOverrides: ThemePaletteOverrides(
        surface: Color(0xFFFDF6E3),
        surfaceLow: Color(0xFFF5EEDB),
        surfaceContainer: Color(0xFFEEE8D5),
        surfaceHigh: Color(0xFFE4DEC9),
        surfaceHighest: Color(0xFFD9D2BC),
        primary: Color(0xFF166DAC),
        onPrimary: Color(0xFFFFFFFF),
        secondary: Color(0xFF18756E),
        tertiary: Color(0xFFB53F0E),
      ),
    ),
    AppThemePaletteInfo(
      palette: AppThemePalette.kanagawa,
      name: 'Kanagawa',
      subtitle: 'Sumi ink dark with wave blue & sakura accents',
      seedColor: Color(0xFF7E9CD8),
      variant: DynamicSchemeVariant.fidelity,
      requiresSupporter: false,
      darkOverrides: ThemePaletteOverrides(
        surface: Color(0xFF1F1F28),
        surfaceLow: Color(0xFF16161D),
        surfaceContainer: Color(0xFF2A2A37),
        surfaceHigh: Color(0xFF363646),
        surfaceHighest: Color(0xFF54546D),
        primary: Color(0xFF7E9CD8),
        onPrimary: Color(0xFF16161D),
        secondary: Color(0xFFD27E99),
        tertiary: Color(0xFFE6C384),
      ),
    ),
    AppThemePaletteInfo(
      palette: AppThemePalette.everforest,
      name: 'Everforest',
      subtitle: 'Comfortable woodland sage green & soft cream',
      seedColor: Color(0xFFA7C080),
      variant: DynamicSchemeVariant.fidelity,
      requiresSupporter: false,
      darkOverrides: ThemePaletteOverrides(
        surface: Color(0xFF2D353B),
        surfaceLow: Color(0xFF232A2E),
        surfaceContainer: Color(0xFF343F44),
        surfaceHigh: Color(0xFF3D484D),
        surfaceHighest: Color(0xFF475258),
        primary: Color(0xFFA7C080),
        onPrimary: Color(0xFF1E2326),
        secondary: Color(0xFF83C092),
        tertiary: Color(0xFFDBBC7F),
      ),
      lightOverrides: ThemePaletteOverrides(
        surface: Color(0xFFFDF6E3),
        surfaceLow: Color(0xFFF4F0D9),
        surfaceContainer: Color(0xFFEFECD4),
        surfaceHigh: Color(0xFFE6E2CC),
        surfaceHighest: Color(0xFFDCD8C0),
        primary: Color(0xFF5E6E00),
        onPrimary: Color(0xFFFFFFFF),
        secondary: Color(0xFF1F7857),
        tertiary: Color(0xFF8E6300),
      ),
    ),
    AppThemePaletteInfo(
      palette: AppThemePalette.oneDark,
      name: 'One Dark',
      subtitle: 'Iconic Atom charcoal with vibrant sky & violet',
      seedColor: Color(0xFF61AFEF),
      variant: DynamicSchemeVariant.fidelity,
      requiresSupporter: false,
      darkOverrides: ThemePaletteOverrides(
        surface: Color(0xFF282C34),
        surfaceLow: Color(0xFF21252B),
        surfaceContainer: Color(0xFF2F343F),
        surfaceHigh: Color(0xFF383E4A),
        surfaceHighest: Color(0xFF434A59),
        primary: Color(0xFF61AFEF),
        onPrimary: Color(0xFF1B1F26),
        secondary: Color(0xFFC678DD),
        tertiary: Color(0xFF98C379),
      ),
    ),
    // --- Handcrafted Expressive Palettes ---
    AppThemePaletteInfo(
      palette: AppThemePalette.e621Midnight,
      name: 'Hexagon Cobalt',
      subtitle: 'Rich navy blue inspired by e621',
      seedColor: Color(0xFF012E57),
      variant: DynamicSchemeVariant.fidelity,
      requiresSupporter: false,
    ),
    AppThemePaletteInfo(
      palette: AppThemePalette.foxEmber,
      name: 'Foxfire Ember',
      subtitle: 'Warm burnt orange & golden highlights',
      seedColor: Color(0xFFD8572A),
      variant: DynamicSchemeVariant.expressive,
      requiresSupporter: false,
    ),
    AppThemePaletteInfo(
      palette: AppThemePalette.forestMoss,
      name: 'Evergreen Moss',
      subtitle: 'Calm pine green & sage accents',
      seedColor: Color(0xFF2D6A4F),
      variant: DynamicSchemeVariant.expressive,
      requiresSupporter: false,
    ),
    AppThemePaletteInfo(
      palette: AppThemePalette.sakuraBloom,
      name: 'Sakura Bloom',
      subtitle: 'Vibrant rose pink & soft blossom tones',
      seedColor: Color(0xFFC94C7C),
      variant: DynamicSchemeVariant.vibrant,
      requiresSupporter: false,
    ),
    AppThemePaletteInfo(
      palette: AppThemePalette.amethystDusk,
      name: 'Amethyst Dusk',
      subtitle: 'Twilight violet & lavender surfaces',
      seedColor: Color(0xFF6C4AB6),
      variant: DynamicSchemeVariant.expressive,
      requiresSupporter: false,
    ),
    AppThemePaletteInfo(
      palette: AppThemePalette.sunsetAmber,
      name: 'Honey Amber',
      subtitle: 'Warm sunlit gold & caramel hues',
      seedColor: Color(0xFFC87D12),
      variant: DynamicSchemeVariant.expressive,
      requiresSupporter: false,
    ),
    AppThemePaletteInfo(
      palette: AppThemePalette.crimsonVelvet,
      name: 'Crimson Velvet',
      subtitle: 'Deep ruby red with crisp contrast',
      seedColor: Color(0xFFA4161A),
      variant: DynamicSchemeVariant.fidelity,
      requiresSupporter: false,
    ),
    AppThemePaletteInfo(
      palette: AppThemePalette.cyberTeal,
      name: 'Synthwave Teal',
      subtitle: 'Electric cyan-teal with vivid accents',
      seedColor: Color(0xFF008B8B),
      variant: DynamicSchemeVariant.vibrant,
      requiresSupporter: false,
    ),
    AppThemePaletteInfo(
      palette: AppThemePalette.monochromeSlate,
      name: 'Nordic Slate',
      subtitle: 'Minimal neutral graphite & steel',
      seedColor: Color(0xFF4A5568),
      variant: DynamicSchemeVariant.neutral,
      requiresSupporter: false,
    ),
  ];

  static AppThemePaletteInfo byPalette(AppThemePalette palette) {
    for (final info in all) {
      if (info.palette == palette) return info;
    }
    return all.first;
  }

  static AppThemePalette parseId(String? raw) {
    if (raw == null || raw.isEmpty) return AppThemePalette.defaultBlue;
    for (final value in AppThemePalette.values) {
      if (value.name == raw) return value;
    }
    return AppThemePalette.defaultBlue;
  }
}

/// Custom app logo variants (Android `activity-alias`, iOS alternate icons,
/// and in-app drawer branding across all platforms).
enum AppIconOption {
  classic,
  midnight,
  foxfire,
  forest,
  sakura,
  monochrome,
}

/// Visual & native platform metadata for an [AppIconOption].
class AppIconOptionInfo {
  const AppIconOptionInfo({
    required this.option,
    required this.name,
    required this.subtitle,
    required this.backgroundColor,
    required this.foregroundColor,
    required this.accentColor,
    required this.androidAliasName,
    required this.iosAlternateIconName,
    required this.requiresSupporter,
  });

  final AppIconOption option;
  final String name;
  final String subtitle;
  final Color backgroundColor;
  final Color foregroundColor;
  final Color accentColor;
  final String androidAliasName;

  /// `null` restores the default primary iOS app icon.
  final String? iosAlternateIconName;
  final bool requiresSupporter;

  String get id => option.name;
}

/// Complete catalog of free app icons.
class AppIconOptions {
  static const List<AppIconOptionInfo> all = [
    AppIconOptionInfo(
      option: AppIconOption.classic,
      name: 'Classic e305',
      subtitle: 'Default Catppuccin Mocha Lavender slime',
      backgroundColor: Color(0xFF1E1E2E),
      foregroundColor: Color(0xFFB4BEFE),
      accentColor: Color(0xFF11111B),
      androidAliasName: 'org.snuffyslime.e305.LauncherClassic',
      iosAlternateIconName: null,
      requiresSupporter: false,
    ),
    AppIconOptionInfo(
      option: AppIconOption.midnight,
      name: 'Midnight OLED',
      subtitle: 'Catppuccin Mocha Crust & Sapphire',
      backgroundColor: Color(0xFF11111B),
      foregroundColor: Color(0xFF74C7EC),
      accentColor: Color(0xFF11111B),
      androidAliasName: 'org.snuffyslime.e305.LauncherMidnight',
      iosAlternateIconName: 'AppIconMidnight',
      requiresSupporter: false,
    ),
    AppIconOptionInfo(
      option: AppIconOption.foxfire,
      name: 'Foxfire',
      subtitle: 'Catppuccin Mocha Peach & Base',
      backgroundColor: Color(0xFF1E1E2E),
      foregroundColor: Color(0xFFFAB387),
      accentColor: Color(0xFF11111B),
      androidAliasName: 'org.snuffyslime.e305.LauncherFoxfire',
      iosAlternateIconName: 'AppIconFoxfire',
      requiresSupporter: false,
    ),
    AppIconOptionInfo(
      option: AppIconOption.forest,
      name: 'Evergreen',
      subtitle: 'Catppuccin Mocha Green & Base',
      backgroundColor: Color(0xFF1E1E2E),
      foregroundColor: Color(0xFFA6E3A1),
      accentColor: Color(0xFF11111B),
      androidAliasName: 'org.snuffyslime.e305.LauncherForest',
      iosAlternateIconName: 'AppIconForest',
      requiresSupporter: false,
    ),
    AppIconOptionInfo(
      option: AppIconOption.sakura,
      name: 'Sakura',
      subtitle: 'Catppuccin Mocha Pink & Base',
      backgroundColor: Color(0xFF1E1E2E),
      foregroundColor: Color(0xFFF5C2E7),
      accentColor: Color(0xFF11111B),
      androidAliasName: 'org.snuffyslime.e305.LauncherSakura',
      iosAlternateIconName: 'AppIconSakura',
      requiresSupporter: false,
    ),
    AppIconOptionInfo(
      option: AppIconOption.monochrome,
      name: 'Stealth Mono',
      subtitle: 'Catppuccin Mocha Mantle & Subtext',
      backgroundColor: Color(0xFF181825),
      foregroundColor: Color(0xFFBAC2DE),
      accentColor: Color(0xFF11111B),
      androidAliasName: 'org.snuffyslime.e305.LauncherMonochrome',
      iosAlternateIconName: 'AppIconMonochrome',
      requiresSupporter: false,
    ),
  ];

  static AppIconOptionInfo byOption(AppIconOption option) {
    for (final info in all) {
      if (info.option == option) return info;
    }
    return all.first;
  }

  static AppIconOption parseId(String? raw) {
    if (raw == null || raw.isEmpty) return AppIconOption.classic;
    for (final value in AppIconOption.values) {
      if (value.name == raw) return value;
    }
    return AppIconOption.classic;
  }
}

/// One-time tip or recurring monthly support tier.
enum DonationFrequency { oneTime, monthly }

/// Platform store product metadata for in-app supporter donations.
class DonationTier {
  const DonationTier({
    required this.productId,
    required this.label,
    required this.priceDisplay,
    required this.usdAmount,
    required this.frequency,
    this.isConsumable = true,
  });

  final String productId;
  final String label;
  final String priceDisplay;
  final double usdAmount;
  final DonationFrequency frequency;

  /// `true` for repeatable one-time tips (`buyConsumable`, unlimited repeats);
  /// `false` for the permanent restorable Supporter Unlock (`e305_supporter_1`)
  /// and monthly auto-renewing subscriptions (`buyNonConsumable`).
  final bool isConsumable;

  bool get unlocksSupporterPerks => usdAmount >= kSupporterMinimumUsd;
}

/// Standard store IAP donation tiers (Google Play, iOS App Store, Mac App Store).
///
/// Note: Both Google Play Billing and Apple StoreKit require pre-registered
/// fixed-price SKUs rather than arbitrary user-typed dollar inputs. To let
/// supporters donate any total amount they wish, all one-time tip tiers are
/// repeatable consumables (`\$1`–`\$100`, unlimited repeats), paired with a
/// permanent restorable `\$1` non-consumable pass (`supporterPass`) and
/// monthly subscriptions (`\$1/mo`–`\$100/mo`).
class DonationTiers {
  /// Permanent non-consumable `\$1` unlock so Apple/Google Restore Purchases
  /// always restores supporter perks on new devices.
  static const DonationTier supporterPass = DonationTier(
    productId: 'e305_supporter_1',
    label: 'Supporter Unlock (Restorable)',
    priceDisplay: '\$1',
    usdAmount: 1.0,
    frequency: DonationFrequency.oneTime,
    isConsumable: false,
  );

  /// Repeatable one-time consumable tips (`\$1`–`\$100`, unlimited repeats).
  static const List<DonationTier> oneTime = [
    DonationTier(
      productId: 'e305_tip_1',
      label: 'Small Tip',
      priceDisplay: '\$1',
      usdAmount: 1.0,
      frequency: DonationFrequency.oneTime,
      isConsumable: true,
    ),
    DonationTier(
      productId: 'e305_tip_3',
      label: 'Coffee',
      priceDisplay: '\$3',
      usdAmount: 3.0,
      frequency: DonationFrequency.oneTime,
      isConsumable: true,
    ),
    DonationTier(
      productId: 'e305_tip_5',
      label: 'Supporter',
      priceDisplay: '\$5',
      usdAmount: 5.0,
      frequency: DonationFrequency.oneTime,
      isConsumable: true,
    ),
    DonationTier(
      productId: 'e305_tip_10',
      label: 'Super Supporter',
      priceDisplay: '\$10',
      usdAmount: 10.0,
      frequency: DonationFrequency.oneTime,
      isConsumable: true,
    ),
    DonationTier(
      productId: 'e305_tip_25',
      label: 'Patron',
      priceDisplay: '\$25',
      usdAmount: 25.0,
      frequency: DonationFrequency.oneTime,
      isConsumable: true,
    ),
    DonationTier(
      productId: 'e305_tip_50',
      label: 'Mega Patron',
      priceDisplay: '\$50',
      usdAmount: 50.0,
      frequency: DonationFrequency.oneTime,
      isConsumable: true,
    ),
    DonationTier(
      productId: 'e305_tip_100',
      label: 'Legend',
      priceDisplay: '\$100',
      usdAmount: 100.0,
      frequency: DonationFrequency.oneTime,
      isConsumable: true,
    ),
  ];

  /// Recurring monthly auto-renewing subscriptions (`\$1/mo`–`\$100/mo`).
  static const List<DonationTier> monthly = [
    DonationTier(
      productId: 'e305_monthly_1',
      label: 'Monthly Supporter',
      priceDisplay: '\$1 / mo',
      usdAmount: 1.0,
      frequency: DonationFrequency.monthly,
      isConsumable: false,
    ),
    DonationTier(
      productId: 'e305_monthly_3',
      label: 'Monthly Coffee',
      priceDisplay: '\$3 / mo',
      usdAmount: 3.0,
      frequency: DonationFrequency.monthly,
      isConsumable: false,
    ),
    DonationTier(
      productId: 'e305_monthly_5',
      label: 'Monthly Sponsor',
      priceDisplay: '\$5 / mo',
      usdAmount: 5.0,
      frequency: DonationFrequency.monthly,
      isConsumable: false,
    ),
    DonationTier(
      productId: 'e305_monthly_10',
      label: 'Monthly Patron',
      priceDisplay: '\$10 / mo',
      usdAmount: 10.0,
      frequency: DonationFrequency.monthly,
      isConsumable: false,
    ),
    DonationTier(
      productId: 'e305_monthly_25',
      label: 'Monthly Champion',
      priceDisplay: '\$25 / mo',
      usdAmount: 25.0,
      frequency: DonationFrequency.monthly,
      isConsumable: false,
    ),
    DonationTier(
      productId: 'e305_monthly_50',
      label: 'Monthly Hero',
      priceDisplay: '\$50 / mo',
      usdAmount: 50.0,
      frequency: DonationFrequency.monthly,
      isConsumable: false,
    ),
    DonationTier(
      productId: 'e305_monthly_100',
      label: 'Monthly Legend',
      priceDisplay: '\$100 / mo',
      usdAmount: 100.0,
      frequency: DonationFrequency.monthly,
      isConsumable: false,
    ),
  ];

  static const List<DonationTier> all = [
    supporterPass,
    ...oneTime,
    ...monthly,
  ];

  static Set<String> get allProductIds => {
    for (final tier in all) tier.productId,
  };

  static DonationTier? byProductId(String productId) {
    for (final tier in all) {
      if (tier.productId == productId) return tier;
    }
    return null;
  }
}

/// Transparent platform fee entry displayed on non-store builds.
class DonationFeeBreakdownEntry {
  const DonationFeeBreakdownEntry({
    required this.platformName,
    required this.platformFeeSummary,
    required this.monthlySupportSummary,
    required this.notes,
  });

  final String platformName;
  final String platformFeeSummary;
  final String monthlySupportSummary;
  final String notes;
}

/// Community funding milestone displayed on [SupportE305Screen].
class FundingMilestone {
  const FundingMilestone({
    required this.id,
    required this.targetDisplay,
    required this.title,
    required this.description,
  });

  final String id;
  final String targetDisplay;
  final String title;
  final String description;
}

/// Voluntary community funding goals for official Apple platform releases.
class FundingMilestones {
  static const List<FundingMilestone> all = [
    FundingMilestone(
      id: 'official_apple_release',
      targetDisplay: '\$200',
      title: 'Official iOS & macOS release',
      description:
          'Covers Apple Developer Program fees for signed iOS and notarized macOS releases. Until reached, unofficial unsigned iOS builds are shared on GitHub for sideloading.',
    ),
    FundingMilestone(
      id: 'proper_apple_versions',
      targetDisplay: '\$3,000',
      title: 'Proper native iOS & macOS versions',
      description:
          'Funds dedicated Apple hardware for full native iOS and macOS development, real-device testing, and platform polish.',
    ),
  ];
}

/// Honest breakdown of extra fees charged by each donation option.
class DonationFeeBreakdowns {
  static const List<DonationFeeBreakdownEntry> all = [
    DonationFeeBreakdownEntry(
      platformName: 'GitHub Sponsors (Recommended)',
      platformFeeSummary: '0% platform fee on personal sponsorships',
      monthlySupportSummary: 'One-time and monthly sponsorships supported',
      notes:
          '100% of personal account sponsorships go to the developer (up to 6% applies only to organization accounts).',
    ),
    DonationFeeBreakdownEntry(
      platformName: 'Patreon',
      platformFeeSummary: '~8–10% platform fee + payment processing',
      monthlySupportSummary: 'Monthly memberships & one-time support',
      notes:
          'Supports card and PayPal checkout directly on patreon.com/snuffyslime.',
    ),
    DonationFeeBreakdownEntry(
      platformName: 'Google Play Store (Android)',
      platformFeeSummary: '15% store fee (Small Business Program)',
      monthlySupportSummary:
          'Automatic monthly subscriptions supported via Google Play',
      notes:
          'Convenient one-tap billing using your Google Play balance or card.',
    ),
  ];
}
