import 'package:material_ui/material_ui.dart';

import '../widgets/expressive_ui.dart';

/// Displays the one-time (and replayable) guide covering only invisible
/// gestures & hidden shortcuts in `e305`.
///
/// Intentionally avoids explaining visible buttons so users can explore the UI
/// naturally while still discovering swipe, double-tap, and long-press actions.
Future<void> showGesturesGuideSheet({
  required BuildContext context,
  required bool leftHandedMode,
}) async {
  await showAdaptiveModalSheet<void>(
    context: context,
    maxDialogWidth: 520,
    maxDialogHeight: 680,
    bottomSheetHeightFactor: null,
    builder: (sheetContext) => GesturesGuideContent(
      leftHandedMode: leftHandedMode,
      onDismiss: () => Navigator.of(sheetContext).pop(),
    ),
  );
}

/// Content body for the invisible gestures guide.
class GesturesGuideContent extends StatelessWidget {
  const GesturesGuideContent({
    super.key,
    required this.leftHandedMode,
    required this.onDismiss,
  });

  final bool leftHandedMode;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final drawerSwipeTitle = leftHandedMode
        ? 'Swipe near the right hamburger menu side'
        : 'Swipe near the left hamburger menu side';
    final drawerSwipeSubtitle = leftHandedMode
        ? 'On phones, swipe inward starting close to the right edge or hamburger menu to open the navigation drawer. On big screens, swipe the right navigation rail to expand or collapse it.'
        : 'On phones, swipe inward starting close to the left edge or hamburger menu to open the navigation drawer. On big screens, swipe the left navigation rail to expand or collapse it.';

    final items = <_GestureItem>[
      const _GestureItem(
        icon: Icons.swap_horiz_rounded,
        title: 'Swipe across screens to switch pages or tabs',
        subtitle:
            'Start away from the hamburger menu side and swipe left or right to switch pages on paginated feeds and listings, or switch tabs and filters on single-page screens.',
      ),
      _GestureItem(
        icon: Icons.swipe_rounded,
        title: drawerSwipeTitle,
        subtitle: drawerSwipeSubtitle,
      ),
      const _GestureItem(
        icon: Icons.touch_app_rounded,
        title: 'Double-tap a post',
        subtitle:
            'Runs your quick action (Favorite by default) on any grid tile or post image. Customize it in Settings.',
      ),
      const _GestureItem(
        icon: Icons.checklist_rounded,
        title: 'Long-press & drag across posts',
        subtitle:
            'Long-press a post and swipe across other posts to select a range for voting, favoriting, downloading, or batch editing.',
      ),
      const _GestureItem(
        icon: Icons.swipe_vertical_rounded,
        title: 'Swipe in the Post Viewer',
        subtitle:
            'Swipe down on an image or video to close the viewer. On videos, swipe up for fullscreen or double-tap left/right to seek ±5s.',
      ),
      const _GestureItem(
        icon: Icons.sell_outlined,
        title: 'Long-press any tag',
        subtitle:
            'Opens quick actions to add or exclude the tag from your search, follow it, copy it, or open its wiki.',
      ),
    ];

    return Column(
      key: const ValueKey('gestures_guide_sheet'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: 12),
            children: [
              const ExpressiveHeaderBar(
                icon: Icons.gesture_rounded,
                title: 'Hidden Gestures',
                subtitle:
                    'A quick look at swipe and press shortcuts you might not spot right away.',
              ),
              const SizedBox(height: 8),
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Card(
                    elevation: 0,
                    margin: EdgeInsets.zero,
                    color: colors.surfaceContainerLow,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(items[i].icon, size: 24, color: colors.primary),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  items[i].title,
                                  style: theme.textTheme.titleMedium,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  items[i].subtitle,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ],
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
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'You can replay this anytime in Settings.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              FilledButton(
                key: const ValueKey('gestures_guide_done_button'),
                onPressed: onDismiss,
                child: const Text('Got it'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _GestureItem {
  const _GestureItem({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;
}
