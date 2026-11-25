import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/settings/app_settings.dart';
import '../../data/supporter/supporter_models.dart';
import '../../data/supporter/supporter_service.dart';
import '../widgets/expressive_ui.dart';

/// Dedicated voluntary Donations & Support screen for `e305`.
///
/// All 20 theme palettes, Pure-Black AMOLED dark mode, and all 6 custom app
/// logos are 100% free for every user across all builds and platforms.
/// Donations via Google Play Billing (on `full` Android builds), GitHub
/// Sponsors, and Patreon are purely voluntary to support open-source
/// development.
class SupportE305Screen extends StatefulWidget {
  const SupportE305Screen({
    super.key,
    required this.settingsRepository,
    this.billingAdapter,
    this.appIconService,
    this.urlLauncher,
    this.isStoreBuild = kIsStoreBuild,
    bool? monetizationEnabled,
    bool? enableStoreDonations,
  }) : _monetizationEnabledOverride = monetizationEnabled,
       enableStoreDonations =
           enableStoreDonations ?? (isStoreBuild || kEnableStoreDonations);

  final SettingsRepository settingsRepository;
  final StoreBillingAdapter? billingAdapter;
  final AppIconService? appIconService;
  final Future<bool> Function(Uri uri)? urlLauncher;
  final bool isStoreBuild;
  final bool? _monetizationEnabledOverride;
  final bool enableStoreDonations;

  bool get isMonetizationEnabled =>
      _monetizationEnabledOverride ?? isMonetizationEnabledForPlatform();

  @override
  State<SupportE305Screen> createState() => _SupportE305ScreenState();
}

class _SupportE305ScreenState extends State<SupportE305Screen> {
  late final StoreBillingAdapter _billing;
  DonationFrequency _selectedFrequency = DonationFrequency.oneTime;
  int _selectedTierIndex = 0;
  bool _isProcessingPurchase = false;
  Map<String, String> _localizedPrices = const {};

  @override
  void initState() {
    super.initState();
    _billing = widget.billingAdapter ?? InAppPurchaseStoreBillingAdapter.instance;
    if (widget.isMonetizationEnabled && widget.enableStoreDonations) {
      _loadStorePrices();
    }
  }

  Future<void> _loadStorePrices() async {
    final prices = await _billing.loadLocalizedPrices();
    if (!mounted || prices.isEmpty) return;
    setState(() => _localizedPrices = prices);
  }

  String _priceFor(DonationTier tier) {
    final localized = _localizedPrices[tier.productId];
    if (localized == null || localized.isEmpty) return tier.priceDisplay;
    if (tier.frequency == DonationFrequency.monthly &&
        !localized.contains('/')) {
      return '$localized / mo';
    }
    return localized;
  }

  Future<void> _openExternalDonationLink(
    String rawUrl,
    String platformName,
  ) async {
    final uri = Uri.parse(rawUrl);
    final launcher =
        widget.urlLauncher ??
        (target) => launchUrl(target, mode: LaunchMode.externalApplication);
    final launched = await launcher(uri);
    if (!launched && mounted) {
      _showSnackBar('Could not open $platformName link.');
    }
  }

  Future<void> _purchaseTier(DonationTier tier) async {
    if (_isProcessingPurchase) return;
    setState(() => _isProcessingPurchase = true);
    try {
      final result = await _billing.purchase(tier);
      if (!mounted) return;
      if (result.unlocksSupporter && tier.unlocksSupporterPerks) {
        await widget.settingsRepository.unlockSupporter(
          source: result.source ?? _billing.storeSourceId ?? 'store',
        );
      }
      if (mounted && result.message != null) {
        _showSnackBar(result.message!);
      }
    } finally {
      if (mounted) {
        setState(() => _isProcessingPurchase = false);
      }
    }
  }

  Future<void> _restorePurchases() async {
    if (_isProcessingPurchase) return;
    setState(() => _isProcessingPurchase = true);
    try {
      final result = await _billing.restorePurchases();
      if (!mounted) return;
      if (result.unlocksSupporter) {
        await widget.settingsRepository.unlockSupporter(
          source: result.source ?? _billing.storeSourceId ?? 'store',
        );
      }
      if (mounted && result.message != null) {
        _showSnackBar(result.message!);
      }
    } finally {
      if (mounted) {
        setState(() => _isProcessingPurchase = false);
      }
    }
  }

  void _showSnackBar(String message) {
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final storeName = _billing.storeDisplayName;

    return Scaffold(
      key: const ValueKey('support_e305_screen'),
      appBar: AppBar(
        title: const Text('Support e305'),
      ),
      body: ListenableBuilder(
        listenable: widget.settingsRepository,
        builder: (context, _) {
          final settings = widget.settingsRepository.settings;
          final isSupporter = settings.isSupporter;
          final activeTiers = _selectedFrequency == DonationFrequency.oneTime
              ? DonationTiers.oneTime
              : DonationTiers.monthly;

          final showMonetization = widget.isMonetizationEnabled;
          final showStoreBilling =
              showMonetization &&
              widget.enableStoreDonations &&
              storeName != null;

          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                children: [
                  if (showStoreBilling) ...[
                    _buildStoreDonationCard(
                      theme: theme,
                      colors: colors,
                      storeName: storeName,
                      tiers: activeTiers,
                      isSupporter: isSupporter,
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (showMonetization)
                    const ExpressiveBannerCard(
                      key: ValueKey('external_donation_monetization_warning'),
                      icon: Icons.favorite_outline_rounded,
                      tone: ExpressiveBannerTone.info,
                      message:
                          'All themes, colors, AMOLED dark, and custom app icons are free for everyone in Settings → Appearance. Donations via Google Play, GitHub Sponsors, or Patreon are purely voluntary.',
                    )
                  else
                    const ExpressiveBannerCard(
                      key: ValueKey('external_donation_voluntary_note'),
                      icon: Icons.favorite_outline_rounded,
                      tone: ExpressiveBannerTone.info,
                      message:
                          'Voluntary support only — all themes, colors, AMOLED dark, and custom app icons are free, and no app store billing is active in this build.',
                    ),
                  const SizedBox(height: 16),
                  _buildGithubSponsorsCard(theme, colors),
                  const SizedBox(height: 16),
                  _buildPatreonCard(theme, colors),
                  const SizedBox(height: 16),
                  _buildMilestonesCard(theme, colors),
                  const SizedBox(height: 16),
                  if (showMonetization) _buildFeeBreakdownCard(theme, colors),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildStoreDonationCard({
    required ThemeData theme,
    required ColorScheme colors,
    required String storeName,
    required List<DonationTier> tiers,
    required bool isSupporter,
  }) {
    final isOneTime = _selectedFrequency == DonationFrequency.oneTime;
    final clampedIndex = _selectedTierIndex.clamp(0, tiers.length - 1);
    final selectedTier = tiers[clampedIndex];
    // For a first-time $1 one-time supporter, use the permanent restorable
    // non-consumable SKU so Google Play Restore Purchases restores perks
    // across devices; afterwards (or for $3–$100), use repeatable consumables.
    final effectiveTier =
        (isOneTime && !isSupporter && selectedTier.productId == 'e305_tip_1')
            ? DonationTiers.supporterPass
            : selectedTier;
    final displayPrice = _priceFor(effectiveTier);
    final minPrice = _priceFor(tiers.first);
    final maxPrice = _priceFor(tiers.last);

    return Card(
      key: const ValueKey('store_donation_card'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppSectionHeader(
              icon: Icons.storefront_rounded,
              title: 'Donate via $storeName',
              trailing: TextButton(
                key: const ValueKey('restore_purchases_button'),
                onPressed: _isProcessingPurchase ? null : _restorePurchases,
                child: const Text('Restore'),
              ),
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, segConstraints) {
                final hideIcons =
                    segConstraints.maxWidth < 340 ||
                    MediaQuery.textScalerOf(context).scale(14) > 20;
                return SegmentedButton<DonationFrequency>(
                  showSelectedIcon: !hideIcons,
                  segments: [
                    ButtonSegment(
                      value: DonationFrequency.oneTime,
                      label: const Text(
                        'One-time',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      icon: hideIcons
                          ? null
                          : const Icon(
                              Icons.volunteer_activism_outlined,
                              size: 18,
                            ),
                    ),
                    ButtonSegment(
                      value: DonationFrequency.monthly,
                      label: const Text(
                        'Monthly',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      icon: hideIcons
                          ? null
                          : const Icon(Icons.autorenew_rounded, size: 18),
                    ),
                  ],
                  selected: {_selectedFrequency},
                  onSelectionChanged: (selection) {
                    setState(() {
                      _selectedFrequency = selection.first;
                      final nextTiers =
                          _selectedFrequency == DonationFrequency.oneTime
                          ? DonationTiers.oneTime
                          : DonationTiers.monthly;
                      _selectedTierIndex = _selectedTierIndex.clamp(
                        0,
                        nextTiers.length - 1,
                      );
                    });
                  },
                );
              },
            ),
            const SizedBox(height: 16),
            Center(
              child: Text(
                displayPrice,
                key: const ValueKey('store_selected_amount_label'),
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: colors.primary,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Slider(
              key: const ValueKey('store_donation_slider'),
              value: clampedIndex.toDouble(),
              min: 0,
              max: (tiers.length - 1).toDouble(),
              divisions: tiers.length - 1,
              label: displayPrice,
              onChanged: _isProcessingPurchase
                  ? null
                  : (value) {
                      setState(() => _selectedTierIndex = value.round());
                    },
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    minPrice,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  Text(
                    maxPrice,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const ValueKey('store_donate_button'),
                onPressed: _isProcessingPurchase
                    ? null
                    : () => _purchaseTier(effectiveTier),
                icon: _isProcessingPurchase
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.favorite_rounded, size: 18),
                label: Text('Donate $displayPrice'),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              isOneTime
                  ? 'Slide to pick an amount. One-time tips can be sent as many times as you like.'
                  : 'Monthly donations renew automatically through $storeName and can be cancelled anytime.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGithubSponsorsCard(ThemeData theme, ColorScheme colors) {
    return Card(
      key: const ValueKey('github_sponsors_donation_card'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.secondaryContainer.withValues(alpha: 0.45),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: amoledHairlineBorderSide(context),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppSectionHeader(
              icon: Icons.volunteer_activism_rounded,
              title: 'GitHub Sponsors (0% fee)',
              accentColor: colors.onSecondaryContainer,
            ),
            const SizedBox(height: 8),
            Text(
              'Supports both one-time and monthly sponsorships with 0% GitHub platform fee on personal accounts.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSecondaryContainer,
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const ValueKey('open_github_sponsors_button'),
              onPressed: () => _openExternalDonationLink(
                kGithubSponsorsDonationUrl,
                'GitHub Sponsors',
              ),
              icon: const Icon(Icons.open_in_new_rounded, size: 18),
              label: const Text('Sponsor on GitHub'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPatreonCard(ThemeData theme, ColorScheme colors) {
    return Card(
      key: const ValueKey('patreon_donation_card'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: amoledHairlineBorderSide(context),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const AppSectionHeader(
              icon: Icons.workspace_premium_rounded,
              title: 'Support on Patreon',
            ),
            const SizedBox(height: 8),
            Text(
              'Support ongoing e305 development with monthly memberships or one-time tips on patreon.com/snuffyslime.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              key: const ValueKey('open_patreon_button'),
              onPressed: () =>
                  _openExternalDonationLink(kPatreonDonationUrl, 'Patreon'),
              icon: const Icon(Icons.open_in_new_rounded, size: 18),
              label: const Text('Support on Patreon'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMilestonesCard(ThemeData theme, ColorScheme colors) {
    final milestones = FundingMilestones.all;
    return Card(
      key: const ValueKey('funding_milestones_card'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: amoledHairlineBorderSide(context),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const AppSectionHeader(
              icon: Icons.flag_rounded,
              title: 'Community milestones',
            ),
            const SizedBox(height: 8),
            Text(
              'Voluntary donations help fund official Apple platform releases and dedicated hardware:',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            for (var i = 0; i < milestones.length; i++) ...[
              if (i > 0) const Divider(height: 24),
              _MilestoneRow(milestone: milestones[i]),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildFeeBreakdownCard(ThemeData theme, ColorScheme colors) {
    final entries = widget.enableStoreDonations
        ? DonationFeeBreakdowns.all
        : DonationFeeBreakdowns.all
              .where((e) => !e.platformName.toLowerCase().contains('play'))
              .toList(growable: false);
    return Card(
      key: const ValueKey('donation_fee_breakdown_card'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const AppSectionHeader(
              icon: Icons.receipt_long_rounded,
              title: 'Platform fee breakdown',
            ),
            const SizedBox(height: 8),
            Text(
              'So you know how much of your donation goes to extra fees:',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            for (var i = 0; i < entries.length; i++) ...[
              if (i > 0) const Divider(height: 16),
              _FeeRow(entry: entries[i]),
            ],
          ],
        ),
      ),
    );
  }
}

class _MilestoneRow extends StatelessWidget {
  const _MilestoneRow({required this.milestone});

  final FundingMilestone milestone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Column(
      key: ValueKey('funding_milestone_${milestone.id}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            AppStatusPill(
              label: milestone.targetDisplay,
              backgroundColor: colors.primaryContainer,
              foregroundColor: colors.onPrimaryContainer,
            ),
            Text(
              milestone.title,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          milestone.description,
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _FeeRow extends StatelessWidget {
  const _FeeRow({required this.entry});

  final DonationFeeBreakdownEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          entry.platformName,
          style: theme.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '${entry.platformFeeSummary} · ${entry.monthlySupportSummary}',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurface,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          entry.notes,
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
