import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../keyboard/app_keyboard_shortcuts.dart';
import '../widgets/expressive_ui.dart';

/// Displays the Material 3 Expressive Keyboard Shortcuts Guide.
///
/// Shown automatically once on desktop first launch (or once on mobile when an
/// external physical keyboard is detected), and always accessible via `F1`,
/// `Ctrl+/` (`Cmd+/` on macOS), `?` outside text inputs, or Settings.
Future<void> showKeyboardShortcutsGuideSheet({
  required BuildContext context,
  bool detectedExternalKeyboard = false,
  TargetPlatform? platform,
}) async {
  await showAdaptiveModalSheet<void>(
    context: context,
    maxDialogWidth: 600,
    maxDialogHeight: 740,
    bottomSheetHeightFactor: 0.88,
    builder: (sheetContext) => KeyboardShortcutsGuideContent(
      detectedExternalKeyboard: detectedExternalKeyboard,
      platform: platform,
      onDismiss: () => Navigator.of(sheetContext).pop(),
    ),
  );
}

/// Content body for the Keyboard Shortcuts Guide sheet/dialog.
class KeyboardShortcutsGuideContent extends StatelessWidget {
  const KeyboardShortcutsGuideContent({
    super.key,
    required this.onDismiss,
    this.detectedExternalKeyboard = false,
    this.platform,
  });

  final VoidCallback onDismiss;
  final bool detectedExternalKeyboard;
  final TargetPlatform? platform;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final resolvedPlatform = platform ?? theme.platform;
    final groups = AppShortcutCatalog.groupsFor(platform: resolvedPlatform);

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): onDismiss,
        const SingleActivator(LogicalKeyboardKey.enter): onDismiss,
      },
      child: Column(
        key: const ValueKey('keyboard_shortcuts_guide_sheet'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExpressiveHeaderBar(
            icon: Icons.keyboard_rounded,
            title: 'Keyboard Shortcuts',
            subtitle: 'Browse, search, and control e305 without a mouse.',
            trailing: [
              IconButton(
                tooltip: 'Close',
                onPressed: onDismiss,
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              children: [
                if (detectedExternalKeyboard) ...[
                  const ExpressiveBannerCard(
                    key: ValueKey('keyboard_shortcuts_external_banner'),
                    tone: ExpressiveBannerTone.info,
                    icon: Icons.keyboard_alt_outlined,
                    message:
                        'External keyboard detected — all shortcuts are active!',
                  ),
                  const SizedBox(height: 12),
                ],
                for (var i = 0; i < groups.length; i++) ...[
                  if (i > 0) const SizedBox(height: 12),
                  _ShortcutGroupCard(group: groups[i]),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final scaledBody = MediaQuery.textScalerOf(context).scale(14);
                final stackFooter =
                    constraints.maxWidth < 380 || scaledBody >= 20.0;
                final hint = Text(
                  'Press F1 or ? anytime, or replay this in Settings.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                );
                final doneButton = FilledButton(
                  key: const ValueKey('keyboard_shortcuts_guide_done_button'),
                  autofocus: true,
                  onPressed: onDismiss,
                  child: const Text('Got it'),
                );

                if (stackFooter) {
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      hint,
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: doneButton,
                      ),
                    ],
                  );
                }

                return Row(
                  children: [
                    Expanded(child: hint),
                    const SizedBox(width: 12),
                    doneButton,
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _ShortcutGroupCard extends StatelessWidget {
  const _ShortcutGroupCard({required this.group});

  final AppShortcutGroup group;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Card(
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
            Row(
              children: [
                Icon(group.icon, size: 20, color: colors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    group.title,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: colors.primary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            for (var i = 0; i < group.entries.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              _ShortcutRow(entry: group.entries[i]),
            ],
          ],
        ),
      ),
    );
  }
}

class _ShortcutRow extends StatelessWidget {
  const _ShortcutRow({required this.entry});

  final AppShortcutEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final scaledBody = MediaQuery.textScalerOf(context).scale(14);

    return LayoutBuilder(
      builder: (context, constraints) {
        final useVerticalStack =
            constraints.maxWidth < 380 || scaledBody >= 20.0;

        final keycaps = Wrap(
          spacing: 4,
          runSpacing: 4,
          alignment: useVerticalStack ? WrapAlignment.start : WrapAlignment.end,
          children: [
            for (final keyLabel in entry.keys) _ShortcutKeycap(label: keyLabel),
          ],
        );

        final description = Text(
          entry.description,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        );

        if (useVerticalStack) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              keycaps,
              const SizedBox(height: 4),
              description,
            ],
          );
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(flex: 3, child: description),
            const SizedBox(width: 12),
            Flexible(flex: 2, child: Align(alignment: Alignment.centerRight, child: keycaps)),
          ],
        );
      },
    );
  }
}

class _ShortcutKeycap extends StatelessWidget {
  const _ShortcutKeycap({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelMedium?.copyWith(
          fontWeight: FontWeight.w700,
          color: colors.onSurface,
        ),
      ),
    );
  }
}
