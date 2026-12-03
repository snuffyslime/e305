import 'package:material_ui/material_ui.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/navigation/app_sections.dart';
import '../widgets/expressive_ui.dart';
import '../widgets/scroll_to_top_scope.dart';

/// Lightweight native screen shown for registered sections whose dedicated
/// browser UI is being built in upcoming milestones (Pools, Forums, Site
/// Settings, and the 12 Site Map Listings).
class SectionPlaceholderScreen extends StatelessWidget {
  const SectionPlaceholderScreen({
    super.key,
    required this.section,
    required this.isAnonymous,
    this.accountRepository,
    this.onOpenAccountSwitcher,
  });

  final AppSectionInfo section;
  final bool isAnonymous;
  final AccountRepository? accountRepository;
  final VoidCallback? onOpenAccountSwitcher;

  @override
  Widget build(BuildContext context) {
    final repo = accountRepository;
    if (repo == null) {
      return _buildScaffold(context, effectiveAnonymous: isAnonymous);
    }
    return ListenableBuilder(
      listenable: repo,
      builder: (context, _) {
        final effectiveAnonymous = repo.activeAccount?.isAnonymous != false;
        return _buildScaffold(context, effectiveAnonymous: effectiveAnonymous);
      },
    );
  }

  Widget _buildScaffold(
    BuildContext context, {
    required bool effectiveAnonymous,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(title: Text(section.title)),
      body: SafeArea(
        child: Center(
          child: AppScrollToTopBuilder(
            builder: (context, scrollController) => SingleChildScrollView(
              controller: scrollController,
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Card(
                  key: ValueKey('section_placeholder_${section.storageKey}'),
                  elevation: 0,
                  color: colors.surfaceContainerLow,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Material(
                          color: colors.primaryContainer,
                          shape: MaterialShapeBorder(
                            shape: MaterialShapes.clover4Leaf,
                            side: amoledHairlineBorderSide(context),
                          ),
                          child: SizedBox(
                            width: 56,
                            height: 56,
                            child: Icon(
                              section.icon,
                              size: 28,
                              color: colors.onPrimaryContainer,
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          section.title,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          section.subtitle,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'Native ${section.title} browsing is wired into navigation and coming in the next build milestone.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        if (effectiveAnonymous && section.requiresSignIn) ...[
                          const SizedBox(height: 16),
                          ExpressiveBannerCard(
                            tone: ExpressiveBannerTone.warning,
                            icon: Icons.lock_outline_rounded,
                            message:
                                '${section.title} requires a signed-in account on e926 / e621.',
                          ),
                          if (onOpenAccountSwitcher != null) ...[
                            const SizedBox(height: 12),
                            FilledButton.icon(
                              onPressed: onOpenAccountSwitcher,
                              icon: const Icon(Icons.switch_account_rounded),
                              label: const Text('Switch account'),
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
