import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/settings/app_settings.dart';
import '../../data/supporter/supporter_models.dart';
import '../../data/supporter/supporter_service.dart';
import '../widgets/expressive_ui.dart';
import '../widgets/scroll_to_top_scope.dart';

/// Dedicated voluntary Support screen for `e305`.
///
/// All 20 theme palettes, Pure-Black AMOLED dark mode, and all 6 custom app
/// logos are 100% free for every user across all builds and platforms.
/// Voluntary support on Patreon helps fund continued open-source development.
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
       enableStoreDonations = enableStoreDonations ?? false;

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

class _SupportE305ScreenState extends State<SupportE305Screen>
    with AppScrollToTopStateMixin {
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

  void _showSnackBar(String message) {
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Scaffold(
      key: const ValueKey('support_e305_screen'),
      appBar: AppBar(title: const Text('Support e305')),
      body: ListenableBuilder(
        listenable: widget.settingsRepository,
        builder: (context, _) {
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListView(
                controller: primaryScrollController,
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                children: [
                  const ExpressiveBannerCard(
                    key: ValueKey('external_donation_voluntary_note'),
                    icon: Icons.favorite_outline_rounded,
                    tone: ExpressiveBannerTone.info,
                    message:
                        'All themes, colors, AMOLED dark, and custom app icons are 100% free for everyone in Settings → Appearance. Voluntary support on Patreon helps fund continued open-source development.',
                  ),
                  const SizedBox(height: 16),
                  _buildPatreonCard(theme, colors),
                  const SizedBox(height: 16),
                  _buildMilestonesCard(theme, colors),
                ],
              ),
            ),
          );
        },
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
            const SizedBox(height: 8),
            Text(
              'Patreon also includes early access to e305 pre-releases before public GitHub releases.',
              key: const ValueKey('patreon_prereleases_note'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurface,
                fontWeight: FontWeight.w600,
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
