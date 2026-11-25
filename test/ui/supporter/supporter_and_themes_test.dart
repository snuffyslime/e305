import 'dart:async';

import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/data/supporter/supporter_models.dart';
import 'package:e305/data/supporter/supporter_service.dart';
import 'package:e305/ui/supporter/support_e305_screen.dart';
import 'package:e305/ui/supporter/supporter_customization_widgets.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/supporter/app_logo_badge.dart';
import 'package:e305/ui/widgets/expressive_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeBillingAdapter implements StoreBillingAdapter {
  _FakeBillingAdapter({
    this.storeName = 'Google Play Store',
    this.sourceId = 'play_store',
    this.localizedPrices = const {},
  });

  final String? storeName;
  final String? sourceId;
  final Map<String, String> localizedPrices;
  final List<String> purchasedProductIds = [];

  @override
  String? get storeDisplayName => storeName;

  @override
  String? get storeSourceId => sourceId;

  @override
  Future<Map<String, String>> loadLocalizedPrices() async => localizedPrices;

  @override
  Future<StorePurchaseResult> purchase(DonationTier tier) async {
    purchasedProductIds.add(tier.productId);
    return StorePurchaseResult(
      status: StorePurchaseStatus.purchased,
      source: sourceId,
      message: 'Purchased ${tier.productId}',
    );
  }

  @override
  Future<StorePurchaseResult> restorePurchases() async {
    return StorePurchaseResult(
      status: StorePurchaseStatus.restored,
      source: sourceId,
      message: 'Restored',
    );
  }
}

class _FakeIapGateway implements InAppPurchaseGateway {
  _FakeIapGateway({
    Map<String, ProductDetails>? products,
  }) : products = products ?? {};

  final Map<String, ProductDetails> products;
  final StreamController<List<PurchaseDetails>> controller =
      StreamController<List<PurchaseDetails>>.broadcast();
  final List<String> consumableBuys = [];
  final List<String> nonConsumableBuys = [];
  final List<String> completedPurchases = [];
  bool restoreTriggersEvent = true;

  @override
  Stream<List<PurchaseDetails>> get purchaseStream => controller.stream;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<ProductDetailsResponse> queryProductDetails(
    Set<String> identifiers,
  ) async {
    final found = <ProductDetails>[];
    final notFound = <String>[];
    for (final id in identifiers) {
      final product = products[id];
      if (product != null) {
        found.add(product);
      } else {
        notFound.add(id);
      }
    }
    return ProductDetailsResponse(
      productDetails: found,
      notFoundIDs: notFound,
    );
  }

  @override
  Future<bool> buyConsumable({
    required PurchaseParam purchaseParam,
    bool autoConsume = true,
  }) async {
    final id = purchaseParam.productDetails.id;
    consumableBuys.add(id);
    scheduleMicrotask(() {
      controller.add([
        PurchaseDetails(
          purchaseID: 'p_$id',
          productID: id,
          verificationData: PurchaseVerificationData(
            localVerificationData: 'local',
            serverVerificationData: 'server',
            source: 'google_play',
          ),
          transactionDate: '1700000000000',
          status: PurchaseStatus.purchased,
        )..pendingCompletePurchase = true,
      ]);
    });
    return true;
  }

  @override
  Future<bool> buyNonConsumable({required PurchaseParam purchaseParam}) async {
    final id = purchaseParam.productDetails.id;
    nonConsumableBuys.add(id);
    scheduleMicrotask(() {
      controller.add([
        PurchaseDetails(
          purchaseID: 'p_$id',
          productID: id,
          verificationData: PurchaseVerificationData(
            localVerificationData: 'local',
            serverVerificationData: 'server',
            source: 'app_store',
          ),
          transactionDate: '1700000000000',
          status: PurchaseStatus.purchased,
        )..pendingCompletePurchase = true,
      ]);
    });
    return true;
  }

  @override
  Future<void> completePurchase(PurchaseDetails purchase) async {
    completedPurchases.add(purchase.productID);
  }

  @override
  Future<void> restorePurchases() async {
    if (!restoreTriggersEvent) return;
    scheduleMicrotask(() {
      controller.add([
        PurchaseDetails(
          purchaseID: 'restored_1',
          productID: DonationTiers.supporterPass.productId,
          verificationData: PurchaseVerificationData(
            localVerificationData: 'local',
            serverVerificationData: 'server',
            source: 'google_play',
          ),
          transactionDate: '1700000000000',
          status: PurchaseStatus.restored,
        )..pendingCompletePurchase = true,
      ]);
    });
  }

  Future<void> dispose() => controller.close();
}

class _FakeAppIconService implements AppIconService {
  final List<AppIconOption> appliedIcons = [];

  @override
  Future<AppIconApplyResult> applyIcon(AppIconOption option) async {
    appliedIcons.add(option);
    return AppIconApplyResult(
      appliedLauncherIcon: true,
      message: 'Applied ${option.name}',
    );
  }
}

Future<({SharedPreferences prefs, SettingsRepository settingsRepo})>
_buildSettings() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final repo = SettingsRepository(prefs);
  await repo.load();
  return (prefs: prefs, settingsRepo: repo);
}

void main() {
  test(
    'SettingsRepository keeps all custom themes, AMOLED dark & custom logos free, and persists/backs up changes and supporter status',
    () async {
      final deps = await _buildSettings();
      final repo = deps.settingsRepo;

      // Themes, AMOLED dark & custom logos are completely free even before donating.
      await repo.setCustomThemePalette(AppThemePalette.foxEmber);
      await repo.setUseAmoledDark(true);
      await repo.setCustomAppIcon(AppIconOption.foxfire);
      expect(repo.settings.isSupporter, isFalse);
      expect(repo.settings.effectiveThemePalette, AppThemePalette.foxEmber);
      expect(repo.settings.effectiveUseAmoledDark, isTrue);
      expect(repo.settings.effectiveAppIcon, AppIconOption.foxfire);

      // Voluntary supporter donation records supporter status cleanly.
      await repo.unlockSupporter(source: 'play_store');

      expect(repo.settings.isSupporter, isTrue);
      expect(repo.settings.supporterSource, 'play_store');
      expect(repo.settings.effectiveThemePalette, AppThemePalette.foxEmber);
      expect(repo.settings.effectiveUseAmoledDark, isTrue);
      expect(repo.settings.effectiveAppIcon, AppIconOption.foxfire);

      // Persists across reload.
      final reloaded = SettingsRepository(deps.prefs);
      await reloaded.load();
      expect(reloaded.settings.isSupporter, isTrue);
      expect(reloaded.settings.customThemePalette, AppThemePalette.foxEmber);
      expect(reloaded.settings.useAmoledDark, isTrue);
      expect(reloaded.settings.customAppIcon, AppIconOption.foxfire);

      // Round-trips cleanly in backup JSON.
      final backup = reloaded.settings.toJson();
      await reloaded.setCustomThemePalette(AppThemePalette.defaultBlue);
      await reloaded.setUseAmoledDark(false);
      await reloaded.setCustomAppIcon(AppIconOption.classic);

      await reloaded.restoreFromJson(backup);
      expect(reloaded.settings.customThemePalette, AppThemePalette.foxEmber);
      expect(reloaded.settings.useAmoledDark, isTrue);
      expect(reloaded.settings.customAppIcon, AppIconOption.foxfire);
    },
  );

  test(
    'buildAppTheme applies custom supporter palettes and pure-black AMOLED dark surfaces',
    () {
      final defaultDark = buildAppTheme(brightness: Brightness.dark);
      final foxDark = buildAppTheme(
        brightness: Brightness.dark,
        palette: AppThemePalette.foxEmber,
      );
      expect(foxDark.colorScheme.primary, isNot(defaultDark.colorScheme.primary));

      final amoledDark = buildAppTheme(
        brightness: Brightness.dark,
        palette: AppThemePalette.amethystDusk,
        useAmoledDark: true,
      );
      expect(amoledDark.scaffoldBackgroundColor, Colors.black);
      expect(amoledDark.colorScheme.surface, Colors.black);
      expect(amoledDark.colorScheme.surfaceContainerLowest, Colors.black);

      // Authentic community palettes apply signature dark/light surfaces & accents.
      final catppuccinDark = buildAppTheme(
        brightness: Brightness.dark,
        palette: AppThemePalette.catppuccin,
      );
      expect(catppuccinDark.colorScheme.surface, const Color(0xFF1E1E2E));
      expect(catppuccinDark.colorScheme.primary, const Color(0xFFCBA6F7));

      final draculaDark = buildAppTheme(
        brightness: Brightness.dark,
        palette: AppThemePalette.dracula,
      );
      expect(draculaDark.colorScheme.surface, const Color(0xFF282A36));
      expect(draculaDark.colorScheme.primary, const Color(0xFFBD93F9));

      final nordDark = buildAppTheme(
        brightness: Brightness.dark,
        palette: AppThemePalette.nord,
      );
      expect(nordDark.colorScheme.surface, const Color(0xFF2E3440));
      expect(nordDark.colorScheme.primary, const Color(0xFF88C0D0));

      // AMOLED dark still forces pure black surfaces on top of community themes.
      final draculaAmoled = buildAppTheme(
        brightness: Brightness.dark,
        palette: AppThemePalette.dracula,
        useAmoledDark: true,
      );
      expect(draculaAmoled.scaffoldBackgroundColor, Colors.black);
      expect(draculaAmoled.colorScheme.surface, Colors.black);
      expect(draculaAmoled.colorScheme.primary, const Color(0xFFBD93F9));
    },
  );

  testWidgets(
    'SupportE305Screen shows GitHub Sponsors & Patreon (no Ko-fi), omits store-billing warning on F-Droid builds, keeps warning on monetized builds, and unlocks perks only via store billing',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildSettings();
      final billing = _FakeBillingAdapter();
      final iconService = _FakeAppIconService();
      final launchedUris = <Uri>[];

      // 1. Default F-Droid / source build (monetizationEnabled: false):
      // GitHub Sponsors + Patreon cards + voluntary note shown; Ko-fi & store billing hidden.
      await tester.pumpWidget(
        MaterialApp(
          home: SupportE305Screen(
            settingsRepository: deps.settingsRepo,
            billingAdapter: billing,
            appIconService: iconService,
            urlLauncher: (uri) async {
              launchedUris.add(uri);
              return true;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Ko-fi'), findsNothing);
      expect(
        find.byKey(const ValueKey('github_sponsors_donation_card')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('patreon_donation_card')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('external_donation_monetization_warning')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('external_donation_voluntary_note')),
        findsOneWidget,
      );
      expect(find.textContaining('Google Play Billing'), findsNothing);
      expect(find.textContaining('Apple App Store'), findsNothing);
      expect(
        find.textContaining('do not unlock custom themes or custom app icons'),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('store_donation_card')), findsNothing);
      expect(find.byKey(const ValueKey('theme_palette_catppuccin')), findsNothing);
      expect(find.byKey(const ValueKey('app_icon_option_foxfire')), findsNothing);

      // Opening GitHub Sponsors & Patreon launch their configured URLs without unlocking perks.
      await tester.tap(find.byKey(const ValueKey('open_github_sponsors_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('open_patreon_button')));
      await tester.pumpAndSettle();
      expect(launchedUris.map((u) => u.toString()).toList(), [
        kGithubSponsorsDonationUrl,
        kPatreonDonationUrl,
      ]);
      expect(deps.settingsRepo.settings.isSupporter, isFalse);

      // 2. Monetized GitHub build (monetizationEnabled: true, isStoreBuild: false):
      // Shows Google Play Store billing + GitHub Sponsors + Patreon (with warning) + themes/logos.
      await tester.pumpWidget(
        MaterialApp(
          home: SupportE305Screen(
            settingsRepository: deps.settingsRepo,
            billingAdapter: billing,
            appIconService: iconService,
            isStoreBuild: false,
            monetizationEnabled: true,
            urlLauncher: (uri) async {
              launchedUris.add(uri);
              return true;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('store_donation_card')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('github_sponsors_donation_card')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('patreon_donation_card')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('external_donation_monetization_warning')),
        findsOneWidget,
      );
      expect(find.textContaining('Ko-fi'), findsNothing);
      expect(
        find.byKey(const ValueKey('donation_fee_breakdown_card')),
        findsOneWidget,
      );
      expect(find.textContaining('0% platform fee'), findsWidgets);
      expect(find.textContaining('Patreon'), findsWidgets);
      expect(find.textContaining('15% store fee'), findsOneWidget);

      // Voluntary donation via Google Play Store billing ($1+) records supporter status cleanly.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('store_donate_button')),
        -200,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('store_donate_button')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('store_donate_button')));
      await tester.pumpAndSettle();
      expect(billing.purchasedProductIds, ['e305_supporter_1']);
      expect(deps.settingsRepo.settings.isSupporter, isTrue);
    },
  );

  testWidgets(
    'SupportE305Screen keeps GitHub Sponsors & Patreon with monetization warning on Play Store builds and unlocks via native Play Billing',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildSettings();
      final billing = _FakeBillingAdapter(
        storeName: 'Google Play Store',
        sourceId: 'play_store',
        localizedPrices: const {
          'e305_supporter_1': '€0.99',
          'e305_tip_1': '€0.99',
          'e305_tip_100': '€99.99',
          'e305_monthly_100': '€99.99',
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          home: SupportE305Screen(
            settingsRepository: deps.settingsRepo,
            billingAdapter: billing,
            isStoreBuild: true,
            monetizationEnabled: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Play Store builds show Play Billing + GitHub Sponsors + Patreon (pure donation with monetization warning).
      expect(find.byKey(const ValueKey('store_donation_card')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('github_sponsors_donation_card')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('patreon_donation_card')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('external_donation_monetization_warning')),
        findsOneWidget,
      );
      expect(find.textContaining('Ko-fi'), findsNothing);
      expect(find.textContaining('free forever'), findsNothing);
      expect(find.textContaining('Small Tip'), findsNothing);
      expect(find.textContaining('Super Supporter'), findsNothing);

      // Localized price overrides default USD label on slider readout & donate button.
      expect(find.byKey(const ValueKey('store_donation_slider')), findsOneWidget);
      final amountLabel = tester.widget<Text>(
        find.byKey(const ValueKey('store_selected_amount_label')),
      );
      expect(amountLabel.data, '€0.99');

      // First-time $1 one-time tap buys the permanent restorable Supporter Pass.
      await tester.tap(find.byKey(const ValueKey('store_donate_button')));
      await tester.pumpAndSettle();
      expect(billing.purchasedProductIds, ['e305_supporter_1']);
      expect(deps.settingsRepo.settings.isSupporter, isTrue);
      expect(deps.settingsRepo.settings.supporterSource, 'play_store');

      // Dragging slider to max ($100) and tapping Donate buys repeatable e305_tip_100.
      final slider = tester.widget<Slider>(
        find.byKey(const ValueKey('store_donation_slider')),
      );
      slider.onChanged!(slider.max);
      await tester.pumpAndSettle();
      expect(find.text('Donate €99.99'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('store_donate_button')));
      await tester.pumpAndSettle();
      expect(billing.purchasedProductIds.last, 'e305_tip_100');

      // Switching to Monthly at max uses e305_monthly_100.
      await tester.tap(find.text('Monthly'));
      await tester.pumpAndSettle();
      expect(find.text('Donate €99.99 / mo'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('store_donate_button')));
      await tester.pumpAndSettle();
      expect(billing.purchasedProductIds.last, 'e305_monthly_100');
    },
  );

  test(
    'InAppPurchaseStoreBillingAdapter handles repeatable consumables, non-consumable pass, monthly subs, localized prices & restore',
    () async {
      final gateway = _FakeIapGateway(
        products: {
          'e305_supporter_1': ProductDetails(
            id: 'e305_supporter_1',
            title: 'Supporter Pass',
            description: 'Permanent unlock',
            price: '€0.99',
            rawPrice: 0.99,
            currencyCode: 'EUR',
          ),
          'e305_tip_100': ProductDetails(
            id: 'e305_tip_100',
            title: 'Legend Tip',
            description: 'Repeatable tip',
            price: '€99.99',
            rawPrice: 99.99,
            currencyCode: 'EUR',
          ),
          'e305_monthly_25': ProductDetails(
            id: 'e305_monthly_25',
            title: 'Monthly Champion',
            description: 'Monthly support',
            price: '€24.99',
            rawPrice: 24.99,
            currencyCode: 'EUR',
          ),
        },
      );
      addTearDown(gateway.dispose);

      final unlockedSources = <String>[];
      final adapter = InAppPurchaseStoreBillingAdapter(
        gateway: gateway,
        platformOverride: TargetPlatform.android,
        restoreWaitWindow: const Duration(milliseconds: 50),
      );
      addTearDown(adapter.dispose);
      adapter.initialize(onEntitlementUnlocked: unlockedSources.add);

      // 1. Loads localized prices from Play Store.
      final prices = await adapter.loadLocalizedPrices();
      expect(prices['e305_supporter_1'], '€0.99');
      expect(prices['e305_tip_100'], '€99.99');

      // 2. Repeatable consumable tip uses buyConsumable and completes transaction.
      final tip100 = DonationTiers.byProductId('e305_tip_100')!;
      final tipRes1 = await adapter.purchase(tip100);
      final tipRes2 = await adapter.purchase(tip100);
      expect(tipRes1.status, StorePurchaseStatus.purchased);
      expect(tipRes2.status, StorePurchaseStatus.purchased);
      expect(gateway.consumableBuys, ['e305_tip_100', 'e305_tip_100']);
      expect(gateway.completedPurchases, contains('e305_tip_100'));

      // 3. Permanent pass & monthly subscription use buyNonConsumable.
      final passRes = await adapter.purchase(DonationTiers.supporterPass);
      final monthlyRes = await adapter.purchase(
        DonationTiers.byProductId('e305_monthly_25')!,
      );
      expect(passRes.status, StorePurchaseStatus.purchased);
      expect(monthlyRes.status, StorePurchaseStatus.purchased);
      expect(gateway.nonConsumableBuys, [
        'e305_supporter_1',
        'e305_monthly_25',
      ]);

      // 4. Unconfigured product reports clean unavailable message.
      final missingRes = await adapter.purchase(
        DonationTiers.byProductId('e305_tip_50')!,
      );
      expect(missingRes.status, StorePurchaseStatus.unavailable);
      expect(missingRes.message, contains('e305_tip_50'));

      // 5. Restore purchases unlocks supporter perks and completes transaction.
      final restoreRes = await adapter.restorePurchases();
      expect(restoreRes.status, StorePurchaseStatus.restored);
      expect(restoreRes.source, 'play_store');
      expect(unlockedSources, contains('play_store'));

      // 6. Empty restore returns cleanly after wait window.
      gateway.restoreTriggersEvent = false;
      final emptyRestore = await adapter.restorePurchases();
      expect(emptyRestore.status, StorePurchaseStatus.cancelled);
    },
  );

  test(
    'Feature flags default to F-Droid/source (monetization off), enable Play Store donations for GitHub/Play Store Android, and always disable monetization on iOS',
    () {
      // Source defaults (F-Droid / IzzyOnDroid builds from source without --dart-define).
      expect(kDistributionChannel, 'fdroid');
      expect(kIsStoreBuild, isFalse);
      expect(kEnableMonetizedFeatures, isFalse);
      expect(kEnableStoreDonations, isTrue);

      // Default source build: monetization & Play Store billing are OFF.
      expect(
        isMonetizationEnabledForPlatform(platform: TargetPlatform.android),
        isFalse,
      );
      expect(
        isStoreDonationsEnabledForPlatform(platform: TargetPlatform.android),
        isFalse,
      );

      // Play Store / GitHub Android builds: monetization & Play Store billing are ON.
      expect(
        isMonetizationEnabledForPlatform(
          platform: TargetPlatform.android,
          enableMonetizedFeaturesOverride: true,
        ),
        isTrue,
      );
      expect(
        isStoreDonationsEnabledForPlatform(
          platform: TargetPlatform.android,
          enableMonetizedFeaturesOverride: true,
        ),
        isTrue,
      );

      // iOS: monetization & store billing are ALWAYS disabled even if flag is forced true.
      expect(
        isMonetizationEnabledForPlatform(
          platform: TargetPlatform.iOS,
          enableMonetizedFeaturesOverride: true,
        ),
        isFalse,
      );
      expect(
        isStoreDonationsEnabledForPlatform(
          platform: TargetPlatform.iOS,
          enableMonetizedFeaturesOverride: true,
          enableStoreDonationsOverride: true,
        ),
        isFalse,
      );
      final iosAdapter = InAppPurchaseStoreBillingAdapter(
        platformOverride: TargetPlatform.iOS,
      );
      expect(iosAdapter.storeDisplayName, isNull);
      expect(iosAdapter.storeSourceId, isNull);
    },
  );

  testWidgets(
    'Supporter UI shows iOS/macOS funding milestones while omitting Apple App Store billing and stale iOS icon copy',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildSettings();
      final billing = _FakeBillingAdapter();
      final iconService = _FakeAppIconService();

      // 1. SupportE305Screen shows the $200 & $3,000 iOS/macOS milestones,
      //    while never presenting Apple App Store billing.
      await tester.pumpWidget(
        MaterialApp(
          home: SupportE305Screen(
            settingsRepository: deps.settingsRepo,
            billingAdapter: billing,
            appIconService: iconService,
            isStoreBuild: true,
            monetizationEnabled: true,
            enableStoreDonations: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('funding_milestones_card')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.byKey(const ValueKey('funding_milestones_card')),
        findsOneWidget,
      );
      expect(find.text('\$200'), findsOneWidget);
      expect(find.text('\$3,000'), findsOneWidget);
      expect(find.text('Official iOS & macOS release'), findsOneWidget);
      expect(find.text('Proper native iOS & macOS versions'), findsOneWidget);
      expect(find.textContaining('Apple App Store'), findsNothing);

      // 2. SupporterAppIconPickerSection works freely without supporter status and omits iOS copy.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SupporterAppIconPickerSection(
              settingsRepository: deps.settingsRepo,
              appIconService: iconService,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Changes the in-app badge everywhere and updates the launcher icon on Android.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('iOS'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('app_icon_option_foxfire')));
      await tester.pumpAndSettle();
      expect(deps.settingsRepo.settings.effectiveAppIcon, AppIconOption.foxfire);
      expect(iconService.appliedIcons, [AppIconOption.foxfire]);
    },
  );

  testWidgets(
    'AppLogoBadge renders pure vector slime across all 6 Catppuccin Mocha variants at 2.0x and SupportE305Screen renders across Light, Dark, and AMOLED at 320x568 @ 2.0x without ElevatedButton or overflow',
    (tester) async {
      final themes = <(String, ThemeData)>[
        ('light', buildAppTheme(brightness: Brightness.light)),
        ('dark', buildAppTheme(brightness: Brightness.dark)),
        (
          'amoled',
          buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
        ),
      ];
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      for (final entry in themes) {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final settings = SettingsRepository(prefs);
        await settings.load();

        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('badge_${entry.$1}'),
            theme: entry.$2,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                textScaler: TextScaler.linear(2.0),
              ),
              child: Scaffold(
                body: Center(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final option in AppIconOption.values)
                        AppLogoBadge(option: option),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.byType(AppLogoBadge), findsNWidgets(AppIconOption.values.length));
        expect(
          find.descendant(
            of: find.byType(AppLogoBadge),
            matching: find.byType(CustomPaint),
          ),
          findsNWidgets(AppIconOption.values.length),
        );
        expect(
          find.descendant(
            of: find.byType(AppLogoBadge),
            matching: find.byType(RichText),
          ),
          findsNothing,
        );
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('support_${entry.$1}'),
            theme: entry.$2,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                padding: EdgeInsets.fromLTRB(20, 48, 20, 34),
                textScaler: TextScaler.linear(2.0),
              ),
              child: SupportE305Screen(settingsRepository: settings),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(ExpressiveBannerCard), findsWidgets);
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('funding_milestones_card')),
          180,
          scrollable: find.byType(Scrollable).first,
        );
        expect(
          tester.takeException(),
          isNull,
          reason: 'SupportE305Screen ${entry.$1} overflow at 320x568 @ 2.0x',
        );
        expect(
          find.byKey(const ValueKey('funding_milestones_card')),
          findsOneWidget,
        );
        expect(find.byType(ElevatedButton), findsNothing);
      }
    },
  );
}
