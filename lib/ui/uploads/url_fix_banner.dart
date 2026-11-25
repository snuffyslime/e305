import 'package:material_ui/material_ui.dart';

import '../../data/uploads/upload_url_rules.dart';
import '../widgets/expressive_ui.dart';

/// Displays live whitelist status, recommended direct-URL auto-fixes, and
/// gallery-page detection directly below a Direct Media URL field.
class DirectUrlGuidanceBanner extends StatelessWidget {
  const DirectUrlGuidanceBanner({
    super.key,
    required this.evaluation,
    required this.onApplyFix,
    this.onMoveToSources,
  });

  final DirectUrlEvaluation evaluation;
  final void Function(String fixedUrl) onApplyFix;
  final void Function(String pageUrl)? onMoveToSources;

  @override
  Widget build(BuildContext context) {
    if (!evaluation.isValidHttpUrl) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final fix = evaluation.fixSuggestion;

    return Column(
      key: const ValueKey('direct_url_guidance_banner'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (fix != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: ExpressiveBannerCard(
              key: const ValueKey('direct_url_fix_card'),
              tone: ExpressiveBannerTone.warning,
              icon: Icons.auto_fix_high_rounded,
              title: 'Recommended URL fix (${fix.ruleName})',
              message: '${fix.reason}\n${fix.fixedUrl}',
              action: FilledButton.tonal(
                key: const ValueKey('apply_direct_url_fix_button'),
                onPressed: () => onApplyFix(fix.fixedUrl),
                child: const Text('Apply fix'),
              ),
            ),
          )
        else if (evaluation.isLikelyWebPage)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: ExpressiveBannerCard(
              key: const ValueKey('direct_url_webpage_card'),
              tone: ExpressiveBannerTone.error,
              icon: Icons.web_asset_off_rounded,
              title: 'This looks like a webpage, not a direct image file',
              message:
                  'Direct URL uploads need the raw image/video file link. Paste gallery links into Sources instead.',
              action: onMoveToSources == null
                  ? null
                  : FilledButton.tonal(
                      key: const ValueKey('move_url_to_sources_button'),
                      onPressed: () => onMoveToSources!(evaluation.url),
                      child: const Text('Move to Sources'),
                    ),
            ),
          )
        else if (evaluation.warningMessage != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: ExpressiveBannerCard(
              key: const ValueKey('direct_url_warning_card'),
              tone: ExpressiveBannerTone.warning,
              icon: Icons.warning_amber_rounded,
              title: 'Low-resolution thumbnail detected',
              message: evaluation.warningMessage!,
            ),
          )
        else if (evaluation.isExplicitlyDisallowed)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: ExpressiveBannerCard(
              key: const ValueKey('direct_url_disallowed_card'),
              tone: ExpressiveBannerTone.error,
              icon: Icons.block_rounded,
              title: 'URL not allowed by site whitelist',
              message: evaluation.whitelistMatch!.reason.isNotEmpty
                  ? evaluation.whitelistMatch!.reason
                  : 'Download the file locally and upload it from your device instead.',
            ),
          )
        else if (evaluation.isUnknownDomain)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: ExpressiveBannerCard(
              key: ValueKey('direct_url_unknown_domain_card'),
              tone: ExpressiveBannerTone.info,
              icon: Icons.help_outline_rounded,
              title: 'Domain not found in cached upload whitelist',
              message:
                  'You can tap Check whitelist to verify with the server, or download and upload the file locally.',
            ),
          )
        else if (evaluation.isWhitelisted)
          Padding(
            key: const ValueKey('direct_url_whitelisted_badge'),
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              children: [
                Icon(
                  Icons.verified_outlined,
                  size: 16,
                  color: colors.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    evaluation.whitelistMatch!.note.isNotEmpty
                        ? 'Whitelisted direct host (${evaluation.whitelistMatch!.note})'
                        : 'Whitelisted direct upload URL',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Compact auto-fix banner shown below a Sources text field whenever any pasted
/// source URL can be cleaned (e.g. `vxtwitter` → `x.com`, tracking params
/// stripped, FurAffinity `/full/` → `/view/`, or `http://` → `https://`).
class SourceUrlFixesBanner extends StatelessWidget {
  const SourceUrlFixesBanner({
    super.key,
    required this.fixes,
    required this.onApplyAll,
  });

  final List<UrlFixSuggestion> fixes;
  final VoidCallback onApplyAll;

  @override
  Widget build(BuildContext context) {
    if (fixes.isEmpty) return const SizedBox.shrink();

    final count = fixes.length;
    final summary = count == 1
        ? '${fixes.first.reason}\n${fixes.first.fixedUrl}'
        : fixes.take(3).map((f) => '• ${f.reason}').join('\n');

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: ExpressiveBannerCard(
        key: const ValueKey('source_url_fixes_banner'),
        tone: ExpressiveBannerTone.secondary,
        icon: Icons.cleaning_services_rounded,
        title: count == 1
            ? 'Clean up source URL?'
            : 'Clean up $count source URLs?',
        message: summary,
        action: FilledButton.tonal(
          key: const ValueKey('apply_source_url_fixes_button'),
          onPressed: onApplyAll,
          child: Text(count == 1 ? 'Apply fix' : 'Clean all ($count)'),
        ),
      ),
    );
  }
}
