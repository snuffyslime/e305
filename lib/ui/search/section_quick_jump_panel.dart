import 'package:material_ui/material_ui.dart';

import '../../data/navigation/app_sections.dart';
import '../widgets/expressive_ui.dart';

/// Compact Material 3 Expressive panel floating directly above tag suggestions
/// (or above the Search Bar when there are no tag hits) recommending matching
/// app sections to jump straight into (e.g., typing "dmail" → "Open DMails").
class SectionQuickJumpPanel extends StatelessWidget {
  const SectionQuickJumpPanel({
    super.key,
    required this.sections,
    required this.isAnonymous,
    required this.onSelected,
    this.highlightedIndex,
  });

  final List<AppSectionInfo> sections;
  final bool isAnonymous;
  final ValueChanged<AppSectionInfo> onSelected;
  final int? highlightedIndex;

  @override
  Widget build(BuildContext context) {
    if (sections.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Material(
      key: const ValueKey('section_quick_jump_panel'),
      elevation: 3,
      color: colors.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: isAmoledDarkTheme(context)
            ? amoledHairlineBorderSide(context)
            : BorderSide(
                color: colors.outlineVariant.withValues(alpha: 0.45),
              ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Text(
                'Jump to section',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            for (var i = 0; i < sections.length; i++)
              _buildSectionRow(
                context,
                theme: theme,
                colors: colors,
                section: sections[i],
                isHighlighted: highlightedIndex == i,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionRow(
    BuildContext context, {
    required ThemeData theme,
    required ColorScheme colors,
    required AppSectionInfo section,
    required bool isHighlighted,
  }) {
    return Semantics(
      selected: isHighlighted,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Material(
          color: isHighlighted ? colors.secondaryContainer : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: isHighlighted
                ? BorderSide(color: colors.primary.withValues(alpha: 0.45))
                : BorderSide.none,
          ),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: InkWell(
              key: ValueKey('quick_jump_${section.storageKey}'),
              onTap: () => onSelected(section),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: isHighlighted
                            ? colors.primary
                            : colors.primaryContainer.withValues(alpha: 0.7),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        section.icon,
                        size: 20,
                        color: isHighlighted
                            ? colors.onPrimary
                            : colors.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Open ${section.title}',
                            style: theme.textTheme.bodyLarge?.copyWith(
                              color: isHighlighted
                                  ? colors.onSecondaryContainer
                                  : null,
                              fontWeight: FontWeight.w600,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            isAnonymous && section.requiresSignIn
                                ? '${section.subtitle} • Sign in required'
                                : section.subtitle,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: isHighlighted
                                  ? colors.onSecondaryContainer.withValues(
                                      alpha: 0.85,
                                    )
                                  : colors.onSurfaceVariant,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(
                      Icons.arrow_forward_rounded,
                      size: 18,
                      color: isHighlighted
                          ? colors.primary
                          : colors.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
