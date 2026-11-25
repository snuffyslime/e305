import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../widgets/expressive_ui.dart';

/// Displays the optional Search Cheatsheet guide teaching e621 search syntax
/// (`-exclude`, `~or`, `( groups )`, wildcards, metatags, and ranges).
///
/// When [onInsertExample] is provided, tapping an example snippet inserts it
/// directly into the search bar and closes the sheet; otherwise tapping copies
/// the example to the clipboard.
Future<void> showSearchCheatsheetGuideSheet({
  required BuildContext context,
  void Function(String example)? onInsertExample,
}) async {
  await showAdaptiveModalSheet<void>(
    context: context,
    maxDialogWidth: 560,
    maxDialogHeight: 720,
    bottomSheetHeightFactor: null,
    builder: (sheetContext) => SearchCheatsheetGuideContent(
      onInsertExample: onInsertExample == null
          ? null
          : (example) {
              Navigator.of(sheetContext).pop();
              onInsertExample(example);
            },
      onDismiss: () => Navigator.of(sheetContext).pop(),
    ),
  );
}

/// Content body for the e621 Search Cheatsheet guide.
class SearchCheatsheetGuideContent extends StatelessWidget {
  const SearchCheatsheetGuideContent({
    super.key,
    required this.onDismiss,
    this.onInsertExample,
  });

  final VoidCallback onDismiss;
  final void Function(String example)? onInsertExample;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Column(
      key: const ValueKey('search_cheatsheet_guide_sheet'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExpressiveHeaderBar(
          icon: Icons.menu_book_rounded,
          title: 'Search Cheatsheet',
          subtitle: onInsertExample != null
              ? 'Tap any example to try it in the search bar.'
              : 'Tap any example to copy it.',
          iconBackgroundColor: colors.secondaryContainer,
          iconColor: colors.onSecondaryContainer,
        ),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            children: [
              _CheatsheetSection(
                title: 'Basics & Combining Tags',
                rows: const [
                  _CheatsheetRow(
                    syntax: 'fox solo',
                    meaning:
                        'Both tags (AND). Use underscores inside multi-word tags like red_panda. Max 40 tags.',
                  ),
                  _CheatsheetRow(
                    syntax: 'fox -animated',
                    meaning: 'Exclude a tag with a leading minus (-).',
                  ),
                  _CheatsheetRow(
                    syntax: '~fox ~wolf',
                    meaning: 'Match either tag (OR) using ~.',
                  ),
                  _CheatsheetRow(
                    syntax: '( ~cat ~fox ) -animated',
                    meaning:
                        'Group logic with spaces around ( and ) so parentheses stay separate from tag names.',
                  ),
                  _CheatsheetRow(
                    syntax: 'african_*',
                    meaning:
                        'Wildcard matches up to 40 tags starting with that prefix (limit 1 positive wildcard).',
                  ),
                ],
                onTapExample: (ex) => _handleExampleTap(context, ex),
              ),
              const SizedBox(height: 12),
              _CheatsheetSection(
                title: 'Ratings, Sorting & Ranges',
                rows: const [
                  _CheatsheetRow(
                    syntax: 'rating:s',
                    meaning:
                        'Filter by rating: rating:s (Safe), rating:q (Questionable), rating:e (Explicit).',
                  ),
                  _CheatsheetRow(
                    syntax: 'order:score',
                    meaning:
                        'Sort by score, favcount, random, or duration. Prefix - reverses (e.g. -order:score).',
                  ),
                  _CheatsheetRow(
                    syntax: 'score:>=100',
                    meaning:
                        'Compare counts with >=, <=, >, <, or ranges like score:25..50 and favcount:>50.',
                  ),
                  _CheatsheetRow(
                    syntax: 'type:webm duration:>30',
                    meaning:
                        'Match file formats (jpg, png, gif, webp, webm, mp4) and video length in seconds.',
                  ),
                ],
                onTapExample: (ex) => _handleExampleTap(context, ex),
              ),
              const SizedBox(height: 12),
              _CheatsheetSection(
                title: 'Users, Dates & Extras',
                rows: const [
                  _CheatsheetRow(
                    syntax: 'fav:me',
                    meaning:
                        'Your favorites (or fav:username, user:username, votedup:me).',
                  ),
                  _CheatsheetRow(
                    syntax: 'date:week',
                    meaning:
                        'Filter by date: today, week, month, year, 5_days_ago, or ranges like date:year..month.',
                  ),
                  _CheatsheetRow(
                    syntax: 'inpool:true',
                    meaning:
                        'Boolean flags like inpool:true, isparent:true, hassource:true, or pool:<id>.',
                  ),
                ],
                onTapExample: (ex) => _handleExampleTap(context, ex),
              ),
              const SizedBox(height: 12),
              const ExpressiveBannerCard(
                tone: ExpressiveBannerTone.info,
                icon: Icons.auto_awesome_rounded,
                message:
                    'Prefer plain English? Switch the search bar to Semantic Search with the sparkle button, or use Filters for point-and-click options.',
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Re-open anytime from Settings.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              FilledButton(
                key: const ValueKey('search_cheatsheet_done_button'),
                onPressed: onDismiss,
                child: const Text('Done'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _handleExampleTap(BuildContext context, String example) async {
    if (onInsertExample != null) {
      onInsertExample!(example);
      return;
    }
    await Clipboard.setData(ClipboardData(text: example));
    if (!context.mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text('Copied "$example"')));
  }
}

class _CheatsheetSection extends StatelessWidget {
  const _CheatsheetSection({
    required this.title,
    required this.rows,
    required this.onTapExample,
  });

  final String title;
  final List<_CheatsheetRow> rows;
  final void Function(String example) onTapExample;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppSectionHeader(
              title: title,
              accentColor: colors.primary,
            ),
            const SizedBox(height: 12),
            for (var i = 0; i < rows.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => onTapExample(rows[i].syntax),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 4,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: colors.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            rows[i].syntax,
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontFamily: 'monospace',
                              color: colors.onSurface,
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          rows[i].meaning,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CheatsheetRow {
  const _CheatsheetRow({
    required this.syntax,
    required this.meaning,
  });

  final String syntax;
  final String meaning;
}
