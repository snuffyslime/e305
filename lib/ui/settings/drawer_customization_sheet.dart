import 'package:material_ui/material_ui.dart';

import '../../data/navigation/app_sections.dart';
import '../../data/settings/app_settings.dart';
import '../widgets/expressive_ui.dart';

/// Opens an adaptive sheet/dialog for showing, hiding, and reordering any
/// section in the Navigation Drawer (hamburger menu).
Future<void> showDrawerCustomizationSheet({
  required BuildContext context,
  required SettingsRepository settingsRepository,
  required bool canModerateQueue,
}) {
  return showAdaptiveModalSheet<void>(
    context: context,
    maxDialogWidth: 560,
    maxDialogHeight: 720,
    bottomSheetHeightFactor: 0.88,
    builder: (_) => _DrawerCustomizationBody(
      settingsRepository: settingsRepository,
      canModerateQueue: canModerateQueue,
    ),
  );
}

/// Partition of ordered drawer sections into the three visual groups shown in
/// the Hamburger Menu customization sheet (`main`, `staffRelated`,
/// `moreSelections`).
class DrawerCustomizationPartition {
  const DrawerCustomizationPartition({
    required this.main,
    required this.staffRelated,
    required this.moreSelections,
  });

  final List<AppSectionInfo> main;
  final List<AppSectionInfo> staffRelated;
  final List<AppSectionInfo> moreSelections;
}

/// Splits [orderedSections] into contiguous `main`, `staffRelated`, and
/// `moreSelections` slices while respecting any custom user ordering.
///
/// Chooses the split boundaries `(staffStart, moreStart)` that maximize the
/// number of sections sitting in their home category, so dragging an item from
/// `More selections` or `Staff-related` up into the top section keeps it right
/// where the user dropped it without shifting or hiding the section headers.
DrawerCustomizationPartition partitionDrawerCustomizationSections(
  List<AppSectionInfo> orderedSections,
) {
  final n = orderedSections.length;
  final prefixMain = List<int>.filled(n + 1, 0);
  final prefixStaff = List<int>.filled(n + 1, 0);
  final prefixMore = List<int>.filled(n + 1, 0);

  for (var i = 0; i < n; i++) {
    final category = orderedSections[i].drawerCategory;
    prefixMain[i + 1] =
        prefixMain[i] + (category == DrawerCustomizationCategory.main ? 1 : 0);
    prefixStaff[i + 1] =
        prefixStaff[i] +
        (category == DrawerCustomizationCategory.staffRelated ? 1 : 0);
    prefixMore[i + 1] =
        prefixMore[i] +
        (category == DrawerCustomizationCategory.moreSelections ? 1 : 0);
  }

  var bestScore = -1;
  var bestStaffStart = n;
  var bestMoreStart = n;

  for (var staffStart = 0; staffStart <= n; staffStart++) {
    final mainMatches = prefixMain[staffStart];
    for (var moreStart = staffStart; moreStart <= n; moreStart++) {
      final staffMatches = prefixStaff[moreStart] - prefixStaff[staffStart];
      final moreMatches = prefixMore[n] - prefixMore[moreStart];
      final score = mainMatches + staffMatches + moreMatches;
      if (score >= bestScore) {
        bestScore = score;
        bestStaffStart = staffStart;
        bestMoreStart = moreStart;
      }
    }
  }

  return DrawerCustomizationPartition(
    main: orderedSections.sublist(0, bestStaffStart),
    staffRelated: orderedSections.sublist(bestStaffStart, bestMoreStart),
    moreSelections: orderedSections.sublist(bestMoreStart),
  );
}

enum _DrawerRowKind { section, staffHeader, moreHeader }

class _DrawerCustomizationRow {
  const _DrawerCustomizationRow.section(this.section)
    : kind = _DrawerRowKind.section,
      collapsedSections = const [];

  const _DrawerCustomizationRow.staffHeader({
    required this.collapsedSections,
  }) : kind = _DrawerRowKind.staffHeader,
       section = null;

  const _DrawerCustomizationRow.moreHeader({
    required this.collapsedSections,
  }) : kind = _DrawerRowKind.moreHeader,
       section = null;

  final _DrawerRowKind kind;
  final AppSectionInfo? section;
  final List<AppSectionInfo> collapsedSections;
}

class _DrawerCustomizationBody extends StatefulWidget {
  const _DrawerCustomizationBody({
    required this.settingsRepository,
    required this.canModerateQueue,
  });

  final SettingsRepository settingsRepository;
  final bool canModerateQueue;

  @override
  State<_DrawerCustomizationBody> createState() =>
      _DrawerCustomizationBodyState();
}

class _DrawerCustomizationBodyState extends State<_DrawerCustomizationBody> {
  bool _staffExpanded = false;
  bool _moreExpanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return ListenableBuilder(
      listenable: widget.settingsRepository,
      builder: (context, _) {
        final settings = widget.settingsRepository.settings;
        final hasOverrides =
            settings.drawerVisibilityOverrides.isNotEmpty ||
            settings.drawerSectionOrder.isNotEmpty;

        final defaultEligible = AppSectionRegistry.defaultCustomizationOrder(
          canModerateQueue: widget.canModerateQueue,
        );
        final orderedSections = settings.orderDrawerSections(defaultEligible);
        final partition = partitionDrawerCustomizationSections(orderedSections);

        final staffVisibleCount = partition.staffRelated
            .where(settings.isSectionVisibleInDrawer)
            .length;
        final moreVisibleCount = partition.moreSelections
            .where(settings.isSectionVisibleInDrawer)
            .length;

        final rows = <_DrawerCustomizationRow>[
          for (final s in partition.main) _DrawerCustomizationRow.section(s),
          _DrawerCustomizationRow.staffHeader(
            collapsedSections: _staffExpanded
                ? const []
                : partition.staffRelated,
          ),
          if (_staffExpanded)
            for (final s in partition.staffRelated)
              _DrawerCustomizationRow.section(s),
          _DrawerCustomizationRow.moreHeader(
            collapsedSections: _moreExpanded
                ? const []
                : partition.moreSelections,
          ),
          if (_moreExpanded)
            for (final s in partition.moreSelections)
              _DrawerCustomizationRow.section(s),
        ];

        void handleReorderItem(int oldIndex, int newIndex) {
          if (oldIndex < 0 || oldIndex >= rows.length) return;
          final movedRow = rows[oldIndex];
          if (movedRow.kind != _DrawerRowKind.section) return;

          final mutableRows = List<_DrawerCustomizationRow>.of(rows);
          final removed = mutableRows.removeAt(oldIndex);
          final clampedNewIndex = newIndex.clamp(0, mutableRows.length);
          mutableRows.insert(clampedNewIndex, removed);

          final nextOrder = <String>[];
          for (final row in mutableRows) {
            if (row.section != null) {
              nextOrder.add(row.section!.storageKey);
            } else {
              for (final hidden in row.collapsedSections) {
                nextOrder.add(hidden.storageKey);
              }
            }
          }
          widget.settingsRepository.setDrawerSectionOrder(nextOrder);
        }

        return Column(
          children: [
            ExpressiveHeaderBar(
              icon: Icons.menu_open_rounded,
              title: 'Hamburger menu',
              trailing: [
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Drag the handle to reorder sections, or switch items on and off. Hidden sections — including Settings — can always be opened by typing their name in the Search bar.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      key: const ValueKey('drawer_reset_defaults_button'),
                      onPressed: hasOverrides
                          ? () => widget.settingsRepository
                                .resetDrawerVisibility()
                          : null,
                      child: const Text('Reset'),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ReorderableListView.builder(
                key: const ValueKey('drawer_reorderable_list'),
                buildDefaultDragHandles: false,
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                itemCount: rows.length,
                onReorderItem: handleReorderItem,
                itemBuilder: (context, index) {
                  final row = rows[index];
                  switch (row.kind) {
                    case _DrawerRowKind.staffHeader:
                      return _SectionGroupHeaderTile(
                        key: const ValueKey(
                          'drawer_section_header_staff_related',
                        ),
                        icon: Icons.shield_outlined,
                        title: 'Staff-related',
                        countLabel:
                            '$staffVisibleCount of ${partition.staffRelated.length} shown',
                        noteKey: const ValueKey('drawer_staff_related_note'),
                        note: widget.canModerateQueue
                            ? 'Includes staff-only moderation queues plus public logs and policies that non-staff users can view too.'
                            : 'These logs and site policies are mostly related to staff, but non-staff users can view them too.',
                        expanded: _staffExpanded,
                        onTap: () => setState(
                          () => _staffExpanded = !_staffExpanded,
                        ),
                      );
                    case _DrawerRowKind.moreHeader:
                      return _SectionGroupHeaderTile(
                        key: const ValueKey(
                          'drawer_section_header_more_selections',
                        ),
                        icon: Icons.apps_rounded,
                        title: 'More selections',
                        countLabel:
                            '$moreVisibleCount of ${partition.moreSelections.length} shown',
                        note:
                            'Popular archive, search trends, stats, wiki, tags, artists & more',
                        expanded: _moreExpanded,
                        onTap: () => setState(
                          () => _moreExpanded = !_moreExpanded,
                        ),
                      );
                    case _DrawerRowKind.section:
                      final section = row.section!;
                      final visible = settings.isSectionVisibleInDrawer(
                        section,
                      );
                      return ListTile(
                        key: ValueKey('drawer_order_item_${section.storageKey}'),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 8,
                        ),
                        leading: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ReorderableDragStartListener(
                              index: index,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minWidth: 44,
                                  minHeight: 44,
                                ),
                                child: Center(
                                  child: Icon(
                                    Icons.drag_handle_rounded,
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(
                              section.icon,
                              color: visible
                                  ? colors.onSurface
                                  : colors.onSurfaceVariant.withValues(
                                      alpha: 0.6,
                                    ),
                            ),
                          ],
                        ),
                        title: Text(section.title),
                        subtitle: Text(
                          section.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: Switch(
                          key: ValueKey('drawer_toggle_${section.storageKey}'),
                          value: visible,
                          onChanged: (nextVisible) => widget.settingsRepository
                              .setDrawerSectionVisible(
                                section.storageKey,
                                nextVisible,
                              ),
                        ),
                        onTap: () => widget.settingsRepository
                            .setDrawerSectionVisible(
                              section.storageKey,
                              !visible,
                            ),
                      );
                  }
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

class _SectionGroupHeaderTile extends StatelessWidget {
  const _SectionGroupHeaderTile({
    super.key,
    required this.icon,
    required this.title,
    required this.countLabel,
    required this.note,
    required this.expanded,
    required this.onTap,
    this.noteKey,
  });

  final IconData icon;
  final String title;
  final String countLabel;
  final String note;
  final Key? noteKey;
  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
      child: Material(
        color: colors.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: isAmoledDarkTheme(context)
              ? amoledHairlineBorderSide(context)
              : BorderSide(color: colors.outlineVariant.withValues(alpha: 0.6)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppSectionHeader(
                  icon: icon,
                  title: title,
                  trailing: Wrap(
                    spacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      AppStatusPill(
                        label: countLabel,
                        tone: AppStatusTone.neutral,
                      ),
                      Icon(
                        expanded
                            ? Icons.expand_less_rounded
                            : Icons.expand_more_rounded,
                        color: colors.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  note,
                  key: noteKey,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
