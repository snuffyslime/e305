import 'package:material_ui/material_ui.dart';

import '../../data/settings/app_settings.dart';
import '../../data/supporter/supporter_models.dart';
import '../../data/supporter/supporter_service.dart';
import '../theme/app_theme.dart';
import '../widgets/expressive_ui.dart';
import 'app_logo_badge.dart';

/// Reusable picker for handcrafted Material 3 Expressive themes and Pure-Black
/// AMOLED dark mode (all palettes and AMOLED dark are free for everyone).
class SupporterThemePickerSection extends StatelessWidget {
  const SupporterThemePickerSection({
    super.key,
    required this.settingsRepository,
    this.onLockedTap,
  });

  final SettingsRepository settingsRepository;

  /// Retained for API compatibility; all themes and AMOLED dark are free.
  final VoidCallback? onLockedTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return ListenableBuilder(
      listenable: settingsRepository,
      builder: (context, _) {
        final settings = settingsRepository.settings;
        final activePalette = settings.effectiveThemePalette;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const AppSectionHeader(title: 'Custom theme palettes'),
            const SizedBox(height: 4),
            Text(
              'Pick from ${AppThemePalettes.all.length} palettes (including Catppuccin, Dracula, Nord & more). Classic uses OS Dynamic Color.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                const spacing = 8.0;
                final maxWidth = constraints.maxWidth.isFinite
                    ? constraints.maxWidth
                    : 340.0;
                final columns = (maxWidth / 120).floor().clamp(2, 5);
                final cardWidth =
                    ((maxWidth - spacing * (columns - 1)) / columns)
                        .clamp(92.0, 180.0);
                final brightness = theme.brightness;
                final useAmoled = settings.effectiveUseAmoledDark;

                return Wrap(
                  spacing: spacing,
                  runSpacing: spacing,
                  children: [
                    for (final info in AppThemePalettes.all)
                      SizedBox(
                        width: cardWidth,
                        child: _PalettePreviewCard(
                          key: ValueKey('theme_palette_${info.id}'),
                          info: info,
                          previewScheme: _resolvePalettePreviewScheme(
                            palette: info.palette,
                            brightness: brightness,
                            useAmoledDark: useAmoled,
                          ),
                          selected: activePalette == info.palette,
                          locked: false,
                          onTap: () {
                            settingsRepository.setCustomThemePalette(
                              info.palette,
                            );
                          },
                        ),
                      ),
                  ],
                );
              },
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              key: const ValueKey('amoled_dark_switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Pure-black AMOLED dark'),
              subtitle: const Text(
                'True #000000 pitch-black surfaces in Dark mode for OLED screens.',
              ),
              value: settings.effectiveUseAmoledDark,
              onChanged: settingsRepository.setUseAmoledDark,
            ),
          ],
        );
      },
    );
  }
}

/// Reusable picker for the 6 free `e305` app logo variants.
class SupporterAppIconPickerSection extends StatelessWidget {
  const SupporterAppIconPickerSection({
    super.key,
    required this.settingsRepository,
    required this.appIconService,
    this.onLockedTap,
  });

  final SettingsRepository settingsRepository;
  final AppIconService appIconService;

  /// Retained for API compatibility; all 6 app logos are free.
  final VoidCallback? onLockedTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return ListenableBuilder(
      listenable: settingsRepository,
      builder: (context, _) {
        final settings = settingsRepository.settings;
        final activeIcon = settings.effectiveAppIcon;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const AppSectionHeader(title: 'Custom app logo'),
            const SizedBox(height: 4),
            Text(
              'Changes the in-app badge everywhere and updates the launcher icon on Android.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final info in AppIconOptions.all)
                  _AppIconTile(
                    key: ValueKey('app_icon_option_${info.id}'),
                    info: info,
                    selected: activeIcon == info.option,
                    locked: false,
                    onTap: () async {
                      await settingsRepository.setCustomAppIcon(info.option);
                      final result = await appIconService.applyIcon(
                        info.option,
                      );
                      if (!context.mounted) return;
                      ScaffoldMessenger.maybeOf(context)
                        ?..clearSnackBars()
                        ..showSnackBar(SnackBar(content: Text(result.message)));
                    },
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

final Map<(AppThemePalette, Brightness, bool), ColorScheme>
_palettePreviewSchemeCache = <(AppThemePalette, Brightness, bool), ColorScheme>{};

ColorScheme _resolvePalettePreviewScheme({
  required AppThemePalette palette,
  required Brightness brightness,
  required bool useAmoledDark,
}) {
  final key = (palette, brightness, useAmoledDark);
  return _palettePreviewSchemeCache.putIfAbsent(
    key,
    () => buildAppTheme(
      brightness: brightness,
      palette: palette,
      useAmoledDark: useAmoledDark,
    ).colorScheme,
  );
}

class _PalettePreviewCard extends StatelessWidget {
  const _PalettePreviewCard({
    super.key,
    required this.info,
    required this.previewScheme,
    required this.selected,
    required this.locked,
    required this.onTap,
  });

  final AppThemePaletteInfo info;
  final ColorScheme previewScheme;
  final bool selected;
  final bool locked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final borderColor = selected
        ? previewScheme.primary
        : previewScheme.outlineVariant.withValues(alpha: 0.72);

    return Material(
      color: previewScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: borderColor, width: selected ? 2.2 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Mini top chrome strip + status badge
            Container(
              height: 24,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              color: previewScheme.surfaceContainerHigh,
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: previewScheme.primary,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Container(
                      height: 8,
                      decoration: BoxDecoration(
                        color: previewScheme.onSurface.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  if (selected)
                    Container(
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(
                        color: previewScheme.primary,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.check_rounded,
                        size: 12,
                        color: previewScheme.onPrimary,
                      ),
                    )
                  else if (locked)
                    Container(
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(
                        color: previewScheme.tertiaryContainer,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.lock_rounded,
                        size: 10,
                        color: previewScheme.onTertiaryContainer,
                      ),
                    ),
                ],
              ),
            ),
            // Mini expressive post-tile swatch preview on the palette surface
            Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  Expanded(
                    flex: 5,
                    child: Container(
                      height: 28,
                      decoration: BoxDecoration(
                        color: previewScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      alignment: Alignment.bottomLeft,
                      padding: const EdgeInsets.all(4),
                      child: Container(
                        width: 16,
                        height: 4,
                        decoration: BoxDecoration(
                          color: previewScheme.primary,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    flex: 4,
                    child: Column(
                      children: [
                        Container(
                          height: 12,
                          decoration: BoxDecoration(
                            color: previewScheme.secondaryContainer,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Container(
                          height: 12,
                          decoration: BoxDecoration(
                            color: previewScheme.tertiaryContainer,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            // Footer label bar
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              color: previewScheme.surfaceContainerLow,
              child: Text(
                info.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: previewScheme.onSurface,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AppIconTile extends StatelessWidget {
  const _AppIconTile({
    super.key,
    required this.info,
    required this.selected,
    required this.locked,
    required this.onTap,
  });

  final AppIconOptionInfo info;
  final bool selected;
  final bool locked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Container(
        width: 96,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
        decoration: BoxDecoration(
          color: selected
              ? colors.primaryContainer.withValues(alpha: 0.6)
              : colors.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected
                ? colors.primary
                : colors.outlineVariant.withValues(alpha: 0.5),
            width: selected ? 2 : 1,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppLogoBadge(
              option: info.option,
              size: 48,
              showLockOverlay: locked,
            ),
            const SizedBox(height: 8),
            Text(
              info.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: theme.textTheme.labelSmall?.copyWith(
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
