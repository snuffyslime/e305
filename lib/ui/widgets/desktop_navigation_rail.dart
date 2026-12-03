import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/site_account.dart';
import '../../data/accounts/user_permissions.dart';
import '../../data/navigation/app_sections.dart';
import '../../data/settings/app_settings.dart';
import '../../data/supporter/supporter_models.dart';
import '../keyboard/app_keyboard_shortcuts.dart';
import 'cached_post_image.dart';
import 'expressive_ui.dart';

/// Viewport width threshold (`>= 840 dp`) at which the permanent collapsible
/// [DesktopNavigationRail] replaces the modal slide-out `NavigationDrawer`.
const double kDesktopNavigationRailBreakpoint = 840.0;

/// Width of [DesktopNavigationRail] when collapsed to icons only (default).
const double kDesktopRailCollapsedWidth = 72.0;

/// Width of [DesktopNavigationRail] when expanded to show full text labels,
/// section group headers, and the full account switcher card.
const double kDesktopRailExpandedWidth = 268.0;

/// Returns `true` when the current viewport is wide enough (`>= 840 dp`) to
/// host the permanent collapsible [DesktopNavigationRail].
bool shouldShowDesktopNavigationRail(BuildContext context) =>
    MediaQuery.sizeOf(context).width >= kDesktopNavigationRailBreakpoint;

/// Permanent, collapsible Material 3 Expressive navigation rail shown on big
/// screens (`width >= 840 dp`) across both `SearchScreen` and standalone menu
/// screens.
///
/// - Starts **collapsed** (`72 dp`, icons only) by default.
/// - Expands smoothly (`220 ms`, `Curves.easeOutCubic`) to `268 dp` showing
///   `bodyLarge` (`16 sp`), `56 dp` row-height destinations, group headers, and
///   the full account card matching `docs/DESIGN.md`.
/// - Supports direct horizontal swipe on the rail to expand/collapse (mirrored
///   automatically when [isRightEdge] is `true` for left-handed mode).
class DesktopNavigationRail extends StatefulWidget {
  const DesktopNavigationRail({
    super.key,
    required this.expanded,
    required this.onExpandedChanged,
    required this.settings,
    required this.activeSectionId,
    required this.onSelectSection,
    required this.onOpenAccountSwitcher,
    required this.onOpenSettings,
    this.onOpenCustomizeMenu,
    this.account,
    this.permissions = const UserPermissions.anonymous(),
    this.isRightEdge = false,
    this.scrollController,
    this.sharedScrollOffset,
  });

  /// Whether the rail is currently expanded (`268 dp`) vs collapsed (`72 dp`).
  final bool expanded;

  /// Invoked when the user expands or collapses the rail via swipe or button.
  final ValueChanged<bool> onExpandedChanged;

  /// Current [AppSettings] providing section visibility, custom ordering, and
  /// supporter heart state.
  final AppSettings settings;

  /// Currently active section highlighted with the Material 3 stadium pill.
  final AppSectionId activeSectionId;

  /// Invoked when the user selects any visible section in the rail.
  final ValueChanged<AppSectionInfo> onSelectSection;

  /// Invoked when the user taps the account avatar or expanded account card.
  final VoidCallback onOpenAccountSwitcher;

  /// Invoked when the user taps the pinned bottom Settings action.
  final VoidCallback onOpenSettings;

  /// Optional callback invoked when the user taps Customize Menu in the footer.
  final VoidCallback? onOpenCustomizeMenu;

  /// Currently active account, if any.
  final SiteAccount? account;

  /// Active account's permissions (controls Staff section & unread mail badge).
  final UserPermissions permissions;

  /// When `true` (left-handed mode), the rail docks to the right screen edge
  /// with its divider on the left and mirrored swipe directions.
  final bool isRightEdge;

  /// Optional explicit scroll controller for the destination list.
  final ScrollController? scrollController;

  /// Optional shared scroll offset synced across concurrently mounted rails so
  /// switching menus on desktop never resets the rail back to the top.
  final ValueNotifier<double>? sharedScrollOffset;

  @override
  State<DesktopNavigationRail> createState() => _DesktopNavigationRailState();
}

class _DesktopNavigationRailState extends State<DesktopNavigationRail> {
  double _dragDx = 0.0;
  ScrollController? _ownedScrollController;
  bool _syncingScrollOffset = false;

  ScrollController? get _effectiveScrollController =>
      widget.scrollController ?? _ownedScrollController;

  @override
  void initState() {
    super.initState();
    _initOwnedScrollControllerIfNeeded();
    widget.sharedScrollOffset?.addListener(_handleSharedScrollOffsetChanged);
  }

  @override
  void didUpdateWidget(covariant DesktopNavigationRail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sharedScrollOffset != widget.sharedScrollOffset) {
      oldWidget.sharedScrollOffset?.removeListener(
        _handleSharedScrollOffsetChanged,
      );
      widget.sharedScrollOffset?.addListener(_handleSharedScrollOffsetChanged);
    }
    if (oldWidget.scrollController != widget.scrollController) {
      if (widget.scrollController != null) {
        _disposeOwnedScrollController();
      } else {
        _initOwnedScrollControllerIfNeeded();
      }
    }
    if (oldWidget.sharedScrollOffset != widget.sharedScrollOffset) {
      _handleSharedScrollOffsetChanged();
    }
  }

  @override
  void dispose() {
    widget.sharedScrollOffset?.removeListener(_handleSharedScrollOffsetChanged);
    _disposeOwnedScrollController();
    super.dispose();
  }

  void _initOwnedScrollControllerIfNeeded() {
    if (widget.scrollController != null || _ownedScrollController != null) {
      return;
    }
    final initialOffset = widget.sharedScrollOffset?.value ?? 0.0;
    final controller = ScrollController(
      initialScrollOffset: initialOffset < 0.0 ? 0.0 : initialOffset,
      keepScrollOffset: false,
    );
    controller.addListener(_handleLocalScrollChanged);
    _ownedScrollController = controller;
  }

  void _disposeOwnedScrollController() {
    final controller = _ownedScrollController;
    if (controller == null) return;
    controller.removeListener(_handleLocalScrollChanged);
    controller.dispose();
    _ownedScrollController = null;
  }

  void _handleLocalScrollChanged() {
    if (_syncingScrollOffset) return;
    final shared = widget.sharedScrollOffset;
    final controller = _ownedScrollController;
    if (shared == null || controller == null || !controller.hasClients) return;
    final nextOffset = controller.offset;
    if (!nextOffset.isFinite) return;
    final clamped = nextOffset < 0.0 ? 0.0 : nextOffset;
    if ((shared.value - clamped).abs() <= 0.5) return;
    _syncingScrollOffset = true;
    try {
      shared.value = clamped;
    } finally {
      _syncingScrollOffset = false;
    }
  }

  void _handleSharedScrollOffsetChanged() {
    if (_syncingScrollOffset) return;
    final shared = widget.sharedScrollOffset;
    final controller = _ownedScrollController;
    if (shared == null || controller == null || !controller.hasClients) return;
    final maxExtent = controller.position.maxScrollExtent;
    final target = shared.value.clamp(0.0, maxExtent);
    if ((controller.offset - target).abs() <= 0.5) return;
    _syncingScrollOffset = true;
    try {
      controller.jumpTo(target);
    } finally {
      _syncingScrollOffset = false;
    }
  }

  void _handleHorizontalDragStart(DragStartDetails details) {
    _dragDx = 0.0;
  }

  void _handleHorizontalDragUpdate(DragUpdateDetails details) {
    _dragDx += details.delta.dx;
  }

  void _handleHorizontalDragEnd(DragEndDetails details) {
    final dx = _dragDx;
    _dragDx = 0.0;
    final vx = details.primaryVelocity ?? 0.0;

    // Positive values represent swiping inward (toward the screen center) to
    // expand; negative values represent swiping outward (toward the rail edge)
    // to collapse.
    final inwardDx = widget.isRightEdge ? -dx : dx;
    final inwardVx = widget.isRightEdge ? -vx : vx;

    if (inwardDx > 28.0 || inwardVx > 200.0) {
      if (!widget.expanded) {
        HapticFeedback.selectionClick();
        widget.onExpandedChanged(true);
      }
    } else if (inwardDx < -28.0 || inwardVx < -200.0) {
      if (widget.expanded) {
        HapticFeedback.selectionClick();
        widget.onExpandedChanged(false);
      }
    }
  }

  void _handleHorizontalDragCancel() {
    _dragDx = 0.0;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final safePadding = MediaQuery.paddingOf(context);
    final isAmoled = isAmoledDarkTheme(context);

    final innerBorder = isAmoled
        ? amoledHairlineBorderSide(context)
        : BorderSide(color: colors.outlineVariant.withValues(alpha: 0.45));

    final targetWidth = widget.expanded
        ? kDesktopRailExpandedWidth
        : kDesktopRailCollapsedWidth;
    final outerEdgePadding = widget.isRightEdge
        ? safePadding.right
        : safePadding.left;

    final sectionShortcuts = AppShortcutCatalog.sectionShortcutsFor(
      platform: theme.platform,
    );

    final sections = _resolveVisibleSections();

    return GestureDetector(
      key: const ValueKey('desktop_navigation_rail'),
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: _handleHorizontalDragStart,
      onHorizontalDragUpdate: _handleHorizontalDragUpdate,
      onHorizontalDragEnd: _handleHorizontalDragEnd,
      onHorizontalDragCancel: _handleHorizontalDragCancel,
      child: Semantics(
        container: true,
        label: widget.expanded
            ? 'Navigation rail expanded'
            : 'Navigation rail collapsed',
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          width: targetWidth + outerEdgePadding,
          foregroundDecoration: BoxDecoration(
            border: widget.isRightEdge
                ? Border(left: innerBorder)
                : Border(right: innerBorder),
          ),
          child: Material(
            color: colors.surfaceContainerLow,
            child: ClipRect(
              child: Padding(
                padding: EdgeInsets.only(
                  top: safePadding.top,
                  bottom: safePadding.bottom,
                  left: widget.isRightEdge ? 0 : safePadding.left,
                  right: widget.isRightEdge ? safePadding.right : 0,
                ),
                child: widget.expanded
                    ? OverflowBox(
                        alignment: widget.isRightEdge
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        minWidth: kDesktopRailExpandedWidth,
                        maxWidth: kDesktopRailExpandedWidth,
                        child: SizedBox(
                          width: kDesktopRailExpandedWidth,
                          child: _buildExpandedColumn(
                            context,
                            theme,
                            colors,
                            sections,
                            sectionShortcuts,
                          ),
                        ),
                      )
                    : Align(
                        alignment: widget.isRightEdge
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        child: SizedBox(
                          width: kDesktopRailCollapsedWidth,
                          child: _buildCollapsedColumn(
                            context,
                            theme,
                            colors,
                            sections,
                            sectionShortcuts,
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

  _RailSections _resolveVisibleSections() {
    final settings = widget.settings;
    final showStaffSection = widget.permissions.canModerateQueue;
    final useCustomOrder = settings.drawerSectionOrder.isNotEmpty;

    bool isEligible(AppSectionInfo s) =>
        s.id != AppSectionId.settings &&
        AppSectionRegistry.isSectionAvailable(
          s,
          canModerateQueue: showStaffSection,
        );

    if (useCustomOrder) {
      final eligible = AppSectionRegistry.all
          .where(isEligible)
          .toList(growable: false);
      final ordered = settings
          .orderDrawerSections(eligible)
          .where(settings.isSectionVisibleInDrawer)
          .toList(growable: false);
      return _RailSections(useCustomOrder: true, customOrdered: ordered);
    }

    return _RailSections(
      useCustomOrder: false,
      feeds: AppSectionRegistry.byGroup(AppSectionGroup.feeds)
          .where(isEligible)
          .where(settings.isSectionVisibleInDrawer)
          .toList(growable: false),
      listings: AppSectionRegistry.byGroup(AppSectionGroup.listings)
          .where(isEligible)
          .where(settings.isSectionVisibleInDrawer)
          .toList(growable: false),
      tools: AppSectionRegistry.byGroup(AppSectionGroup.tools)
          .where(isEligible)
          .where(settings.isSectionVisibleInDrawer)
          .toList(growable: false),
      staff: showStaffSection
          ? AppSectionRegistry.byGroup(AppSectionGroup.staff)
                .where(isEligible)
                .where(settings.isSectionVisibleInDrawer)
                .toList(growable: false)
          : const <AppSectionInfo>[],
    );
  }

  String _tooltipForSection(
    AppSectionInfo section,
    Map<AppSectionId, String> sectionShortcuts,
  ) {
    final shortcut = sectionShortcuts[section.id];
    return shortcut != null ? '${section.title} ($shortcut)' : section.title;
  }

  Widget _buildCollapsedColumn(
    BuildContext context,
    ThemeData theme,
    ColorScheme colors,
    _RailSections sections,
    Map<AppSectionId, String> sectionShortcuts,
  ) {
    final hasUnreadMail = widget.permissions.hasMail;
    final account = widget.account;
    final isSignedIn = account?.isAnonymous == false;
    final hostLabel = account == null
        ? null
        : (Uri.tryParse(account.host)?.host ?? account.host).replaceFirst(
            RegExp(r'^www\.'),
            '',
          );
    final accountName = account == null
        ? 'No account'
        : (account.isAnonymous ? 'Anonymous' : account.username!);
    final accountTooltip = hostLabel != null && hostLabel.isNotEmpty
        ? '$accountName ($hostLabel) — Switch account'
        : '$accountName — Switch account';

    final items = <Widget>[];
    void addGroup(List<AppSectionInfo> group, {bool addDividerBefore = false}) {
      if (group.isEmpty) return;
      if (addDividerBefore && items.isNotEmpty) {
        items.add(
          Divider(
            height: 12,
            indent: 18,
            endIndent: 18,
            color: colors.outlineVariant.withValues(alpha: 0.45),
          ),
        );
      }
      for (final section in group) {
        items.add(
          _buildCollapsedDestination(
            section,
            colors,
            tooltip: _tooltipForSection(section, sectionShortcuts),
          ),
        );
      }
    }

    if (sections.useCustomOrder) {
      addGroup(sections.customOrdered);
    } else {
      addGroup(sections.feeds);
      addGroup(sections.listings, addDividerBefore: true);
      addGroup(sections.tools, addDividerBefore: true);
      addGroup(sections.staff, addDividerBefore: true);
    }

    return Column(
      children: [
        const SizedBox(height: 8),
        IconButton(
          key: const ValueKey('desktop_rail_toggle_button'),
          tooltip: AppShortcutCatalog.tooltipWithShortcut(
            'Expand navigation rail',
            'Ctrl+B',
            platform: theme.platform,
          ),
          onPressed: () => widget.onExpandedChanged(true),
          icon: Badge(
            isLabelVisible: hasUnreadMail,
            child: const Icon(Icons.menu_rounded),
          ),
        ),
        const SizedBox(height: 4),
        Tooltip(
          message: accountTooltip,
          child: InkResponse(
            key: const ValueKey('desktop_rail_account_button'),
            onTap: widget.onOpenAccountSwitcher,
            radius: 24,
            child: SizedBox(
              width: 48,
              height: 48,
              child: Center(
                child: _buildAccountAvatar(
                  colors,
                  account: account,
                  isSignedIn: isSignedIn,
                  radius: 16,
                ),
              ),
            ),
          ),
        ),
        Divider(
          height: 16,
          indent: 16,
          endIndent: 16,
          color: colors.outlineVariant.withValues(alpha: 0.45),
        ),
        Expanded(
          child: ListView(
            controller: _effectiveScrollController,
            padding: const EdgeInsets.symmetric(vertical: 4),
            children: items,
          ),
        ),
        Divider(
          height: 12,
          indent: 16,
          endIndent: 16,
          color: colors.outlineVariant.withValues(alpha: 0.45),
        ),
        IconButton(
          key: const ValueKey('desktop_rail_settings_button'),
          tooltip: AppShortcutCatalog.tooltipWithShortcut(
            'Settings',
            'Ctrl+,',
            platform: theme.platform,
          ),
          onPressed: widget.onOpenSettings,
          icon: const Icon(Icons.settings_outlined),
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  Widget _buildCollapsedDestination(
    AppSectionInfo section,
    ColorScheme colors, {
    required String tooltip,
  }) {
    final isActive = section.id == widget.activeSectionId;
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 250),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Center(
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              key: ValueKey('desktop_rail_section_${section.storageKey}'),
              onTap: () => widget.onSelectSection(section),
              customBorder: const StadiumBorder(),
              child: SizedBox(
                width: 56,
                height: 48,
                child: Center(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    width: 56,
                    height: 36,
                    decoration: ShapeDecoration(
                      color: isActive
                          ? colors.secondaryContainer
                          : Colors.transparent,
                      shape: const StadiumBorder(),
                    ),
                    child: Icon(
                      isActive ? section.selectedIcon : section.icon,
                      size: 24,
                      color: isActive
                          ? colors.onSecondaryContainer
                          : colors.onSurfaceVariant,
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

  Widget _buildExpandedColumn(
    BuildContext context,
    ThemeData theme,
    ColorScheme colors,
    _RailSections sections,
    Map<AppSectionId, String> sectionShortcuts,
  ) {
    final hasUnreadMail = widget.permissions.hasMail;
    final sectionDivider = Divider(
      height: 16,
      indent: 20,
      endIndent: 20,
      color: colors.outlineVariant.withValues(alpha: 0.45),
    );

    final listChildren = <Widget>[];
    if (sections.useCustomOrder) {
      for (final section in sections.customOrdered) {
        listChildren.add(
          _buildExpandedTile(
            section,
            theme,
            colors,
            tooltip: _tooltipForSection(section, sectionShortcuts),
          ),
        );
      }
    } else {
      void addGrouped(
        String title,
        List<AppSectionInfo> group, {
        Color? accentColor,
      }) {
        if (group.isEmpty) return;
        if (listChildren.isNotEmpty) {
          listChildren.add(sectionDivider);
        }
        listChildren.add(
          AppSectionHeader(
            title: title,
            variant: AppSectionHeaderVariant.groupLabel,
            accentColor: accentColor ?? colors.onSurfaceVariant,
            padding: const EdgeInsets.fromLTRB(24, 12, 16, 4),
          ),
        );
        for (final section in group) {
          listChildren.add(
            _buildExpandedTile(
              section,
              theme,
              colors,
              tooltip: _tooltipForSection(section, sectionShortcuts),
            ),
          );
        }
      }

      addGrouped('Browse', sections.feeds);
      addGrouped('Listings', sections.listings);
      addGrouped('Tools', sections.tools);
      addGrouped('Staff', sections.staff, accentColor: colors.primary);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Navigation',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey('desktop_rail_toggle_button'),
                tooltip: AppShortcutCatalog.tooltipWithShortcut(
                  'Collapse navigation rail',
                  'Ctrl+B',
                  platform: theme.platform,
                ),
                onPressed: () => widget.onExpandedChanged(false),
                icon: Badge(
                  isLabelVisible: hasUnreadMail,
                  child: const Icon(Icons.menu_open_rounded),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          child: _buildExpandedAccountCard(context, theme, colors),
        ),
        Divider(
          height: 12,
          indent: 16,
          endIndent: 16,
          color: colors.outlineVariant.withValues(alpha: 0.45),
        ),
        Expanded(
          child: ListView(
            controller: _effectiveScrollController,
            padding: const EdgeInsets.symmetric(vertical: 4),
            children: listChildren,
          ),
        ),
        Divider(
          height: 12,
          indent: 16,
          endIndent: 16,
          color: colors.outlineVariant.withValues(alpha: 0.45),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Tooltip(
            message: AppShortcutCatalog.tooltipWithShortcut(
              'Settings',
              'Ctrl+,',
              platform: theme.platform,
            ),
            waitDuration: const Duration(milliseconds: 450),
            child: ListTile(
              key: const ValueKey('desktop_rail_settings_button'),
              minTileHeight: 56,
              shape: const StadiumBorder(),
              contentPadding: const EdgeInsets.symmetric(horizontal: 16),
              horizontalTitleGap: 12,
              iconColor: colors.onSurface,
              textColor: colors.onSurface,
              titleTextStyle: theme.textTheme.bodyLarge?.copyWith(
                color: colors.onSurface,
                fontWeight: FontWeight.w400,
              ),
              leading: const Icon(Icons.settings_outlined, size: 24),
              title: const Text(
                'Settings',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: widget.onOpenSettings,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildExpandedTile(
    AppSectionInfo section,
    ThemeData theme,
    ColorScheme colors, {
    required String tooltip,
  }) {
    final isActive = section.id == widget.activeSectionId;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Tooltip(
        message: tooltip,
        waitDuration: const Duration(milliseconds: 500),
        child: ListTile(
          key: ValueKey('desktop_rail_section_${section.storageKey}'),
          minTileHeight: 56,
          shape: const StadiumBorder(),
          contentPadding: const EdgeInsets.symmetric(horizontal: 16),
          horizontalTitleGap: 12,
          selected: isActive,
          selectedTileColor: colors.secondaryContainer,
          selectedColor: colors.onSecondaryContainer,
          iconColor: colors.onSurface,
          textColor: colors.onSurface,
          titleTextStyle: theme.textTheme.bodyLarge?.copyWith(
            color: isActive ? colors.onSecondaryContainer : colors.onSurface,
            fontWeight: isActive ? FontWeight.w600 : FontWeight.w400,
          ),
          leading: Icon(
            isActive ? section.selectedIcon : section.icon,
            size: 24,
          ),
          title: Text(
            section.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () => widget.onSelectSection(section),
        ),
      ),
    );
  }

  Widget _buildExpandedAccountCard(
    BuildContext context,
    ThemeData theme,
    ColorScheme colors,
  ) {
    final account = widget.account;
    final isSignedIn = account?.isAnonymous == false;
    final statusLabel = widget.permissions.canModerateQueue
        ? widget.permissions.levelString
        : (isSignedIn ? 'Signed in' : 'Anonymous');
    final hostLabel = account == null
        ? null
        : (Uri.tryParse(account.host)?.host ?? account.host).replaceFirst(
            RegExp(r'^www\.'),
            '',
          );
    final showSupporterHeart =
        widget.settings.isSupporter && isMonetizationEnabledForPlatform();
    final accountCardColor = Color.alphaBlend(
      colors.primaryContainer.withValues(alpha: 0.28),
      colors.surfaceContainerHigh,
    );

    return Material(
      color: accountCardColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: isAmoledDarkTheme(context)
            ? amoledHairlineBorderSide(context)
            : BorderSide(color: colors.outlineVariant.withValues(alpha: 0.45)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const ValueKey('desktop_rail_account_button'),
        onTap: widget.onOpenAccountSwitcher,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Row(
            children: [
              _buildAccountAvatar(
                colors,
                account: account,
                isSignedIn: isSignedIn,
                radius: 18,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            account == null
                                ? 'No account'
                                : (account.isAnonymous
                                      ? 'Anonymous'
                                      : account.username!),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (showSupporterHeart) ...[
                          const SizedBox(width: 4),
                          Icon(
                            Icons.favorite_rounded,
                            size: 16,
                            color: colors.primary,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        AppStatusPill(
                          label: statusLabel,
                          tone: isSignedIn
                              ? AppStatusTone.primary
                              : AppStatusTone.neutral,
                        ),
                        if (hostLabel != null && hostLabel.isNotEmpty)
                          AppStatusPill(
                            label: hostLabel,
                            tone: AppStatusTone.neutral,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: colors.secondaryContainer,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.swap_horiz_rounded,
                  size: 18,
                  color: colors.onSecondaryContainer,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAccountAvatar(
    ColorScheme colors, {
    required SiteAccount? account,
    required bool isSignedIn,
    required double radius,
  }) {
    final avatarSize = radius * 2;
    return Container(
      padding: isSignedIn ? const EdgeInsets.all(2) : EdgeInsets.zero,
      decoration: isSignedIn
          ? BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: colors.primary, width: 2),
            )
          : null,
      child: CircleAvatar(
        radius: radius,
        backgroundColor: colors.primaryContainer,
        child:
            (isSignedIn &&
                account?.avatarUrl != null &&
                account!.avatarUrl!.isNotEmpty)
            ? ClipOval(
                child: SizedBox.square(
                  dimension: avatarSize,
                  child: CachedPostImage(
                    url: account.avatarUrl!,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Icon(
                      Icons.person_rounded,
                      size: radius,
                      color: colors.onPrimaryContainer,
                    ),
                  ),
                ),
              )
            : Icon(
                isSignedIn ? Icons.person_rounded : Icons.visibility_outlined,
                size: radius + 2,
                color: colors.onPrimaryContainer,
              ),
      ),
    );
  }
}

class _RailSections {
  const _RailSections({
    required this.useCustomOrder,
    this.customOrdered = const [],
    this.feeds = const [],
    this.listings = const [],
    this.tools = const [],
    this.staff = const [],
  });

  final bool useCustomOrder;
  final List<AppSectionInfo> customOrdered;
  final List<AppSectionInfo> feeds;
  final List<AppSectionInfo> listings;
  final List<AppSectionInfo> tools;
  final List<AppSectionInfo> staff;
}
