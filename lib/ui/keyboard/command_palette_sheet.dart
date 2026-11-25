import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/navigation/app_sections.dart';
import '../widgets/expressive_ui.dart';

/// An executable global action surfaced inside the `Ctrl+K` / `Cmd+K`
/// Quick Jump & Command Palette.
class CommandPaletteAction {
  const CommandPaletteAction({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
    this.shortcutLabel,
    required this.onExecute,
  });

  final String id;
  final String title;
  final String subtitle;
  final IconData icon;
  final String? shortcutLabel;
  final VoidCallback onExecute;
}

/// Opens the universal Quick Jump & Command Palette (`Ctrl+K` / `Cmd+K`)
/// allowing keyboard-only jumping to any accessible [AppSectionInfo] or
/// executing global [CommandPaletteAction]s.
Future<void> showCommandPaletteSheet({
  required BuildContext context,
  required List<AppSectionInfo> sections,
  required bool isAnonymous,
  required ValueChanged<AppSectionInfo> onSelectSection,
  required List<CommandPaletteAction> commands,
  Map<AppSectionId, String> sectionShortcuts = const {},
}) async {
  await showAdaptiveModalSheet<void>(
    context: context,
    maxDialogWidth: 560,
    maxDialogHeight: 640,
    bottomSheetHeightFactor: 0.86,
    builder: (sheetContext) => _CommandPaletteContent(
      sections: sections,
      isAnonymous: isAnonymous,
      onSelectSection: (section) {
        Navigator.of(sheetContext).pop();
        onSelectSection(section);
      },
      commands: commands,
      sectionShortcuts: sectionShortcuts,
      onDismiss: () => Navigator.of(sheetContext).pop(),
    ),
  );
}

enum _PaletteItemKind { section, command }

class _PaletteItem {
  const _PaletteItem({
    required this.id,
    required this.kind,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.searchableText,
    required this.onExecute,
    this.shortcutLabel,
    this.requiresSignIn = false,
  });

  final String id;
  final _PaletteItemKind kind;
  final String title;
  final String subtitle;
  final IconData icon;
  final String searchableText;
  final VoidCallback onExecute;
  final String? shortcutLabel;
  final bool requiresSignIn;
}

class _CommandPaletteContent extends StatefulWidget {
  const _CommandPaletteContent({
    required this.sections,
    required this.isAnonymous,
    required this.onSelectSection,
    required this.commands,
    required this.sectionShortcuts,
    required this.onDismiss,
  });

  final List<AppSectionInfo> sections;
  final bool isAnonymous;
  final ValueChanged<AppSectionInfo> onSelectSection;
  final List<CommandPaletteAction> commands;
  final Map<AppSectionId, String> sectionShortcuts;
  final VoidCallback onDismiss;

  @override
  State<_CommandPaletteContent> createState() => _CommandPaletteContentState();
}

class _CommandPaletteContentState extends State<_CommandPaletteContent> {
  final TextEditingController _queryController = TextEditingController();
  late final FocusNode _searchFocusNode;
  final ScrollController _scrollController = ScrollController();
  final Map<String, GlobalKey> _itemKeys = <String, GlobalKey>{};

  late List<_PaletteItem> _allItems;
  late List<_PaletteItem> _filteredItems;
  int _highlightedIndex = 0;

  @override
  void initState() {
    super.initState();
    _searchFocusNode = FocusNode(onKeyEvent: _handleKeyEvent);
    _allItems = _buildAllItems();
    _filteredItems = _allItems;
    _queryController.addListener(_onQueryChanged);
  }

  @override
  void didUpdateWidget(covariant _CommandPaletteContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sections != widget.sections ||
        oldWidget.commands != widget.commands ||
        oldWidget.sectionShortcuts != widget.sectionShortcuts ||
        oldWidget.isAnonymous != widget.isAnonymous) {
      _allItems = _buildAllItems();
      _applyFilter(_queryController.text);
    }
  }

  @override
  void dispose() {
    _queryController
      ..removeListener(_onQueryChanged)
      ..dispose();
    _searchFocusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  List<_PaletteItem> _buildAllItems() {
    final items = <_PaletteItem>[];
    for (final section in widget.sections) {
      final shortcut = widget.sectionShortcuts[section.id];
      items.add(
        _PaletteItem(
          id: 'section:${section.storageKey}',
          kind: _PaletteItemKind.section,
          title: section.title,
          subtitle: section.subtitle,
          icon: section.icon,
          shortcutLabel: shortcut,
          requiresSignIn: widget.isAnonymous && section.requiresSignIn,
          searchableText: [
            section.title,
            section.subtitle,
            section.storageKey,
            ...section.keywords,
            ?shortcut,
          ].join(' ').toLowerCase(),
          onExecute: () => widget.onSelectSection(section),
        ),
      );
    }
    for (final command in widget.commands) {
      items.add(
        _PaletteItem(
          id: 'command:${command.id}',
          kind: _PaletteItemKind.command,
          title: command.title,
          subtitle: command.subtitle,
          icon: command.icon,
          shortcutLabel: command.shortcutLabel,
          searchableText: [
            command.id,
            command.title,
            command.subtitle,
            ?command.shortcutLabel,
          ].join(' ').toLowerCase(),
          onExecute: () {
            widget.onDismiss();
            command.onExecute();
          },
        ),
      );
    }
    return items;
  }

  void _onQueryChanged() {
    setState(() {
      _applyFilter(_queryController.text);
    });
  }

  void _applyFilter(String rawQuery) {
    final normalized = rawQuery.trim().toLowerCase();
    if (normalized.isEmpty) {
      _filteredItems = _allItems;
      _highlightedIndex = 0;
      return;
    }

    final terms = normalized
        .split(RegExp(r'\s+'))
        .where((term) => term.isNotEmpty)
        .toList(growable: false);

    final scored = <(_PaletteItem, int)>[];
    for (final item in _allItems) {
      final matchesAll = terms.every(item.searchableText.contains);
      if (!matchesAll) continue;
      final titleLower = item.title.toLowerCase();
      final int score;
      if (titleLower == normalized) {
        score = 300;
      } else if (titleLower.startsWith(normalized)) {
        score = 200;
      } else if (titleLower.contains(normalized)) {
        score = 120;
      } else {
        score = 60;
      }
      scored.add((item, score));
    }

    scored.sort((a, b) => b.$2.compareTo(a.$2));
    _filteredItems = scored.map((entry) => entry.$1).toList(growable: false);
    _highlightedIndex = 0;
  }

  void _moveHighlight(int delta) {
    if (_filteredItems.isEmpty) return;
    final next = (_highlightedIndex + delta).clamp(
      0,
      _filteredItems.length - 1,
    );
    if (next == _highlightedIndex) return;
    setState(() {
      _highlightedIndex = next;
    });
    _scrollHighlightedIntoView();
  }

  void _scrollHighlightedIntoView() {
    if (_filteredItems.isEmpty) return;
    final item = _filteredItems[_highlightedIndex];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final key = _itemKeys[item.id];
      final targetContext = key?.currentContext;
      if (targetContext != null) {
        Scrollable.ensureVisible(
          targetContext,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOutCubic,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        );
        Scrollable.ensureVisible(
          targetContext,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOutCubic,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        );
      }
    });
  }

  void _executeHighlighted() {
    if (_filteredItems.isEmpty) return;
    final index = _highlightedIndex.clamp(0, _filteredItems.length - 1);
    _filteredItems[index].onExecute();
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown) {
      _moveHighlight(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _moveHighlight(-1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (event is KeyDownEvent) {
        _executeHighlighted();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent) {
        widget.onDismiss();
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  GlobalKey _keyForItem(String id) =>
      _itemKeys.putIfAbsent(id, () => GlobalKey());

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasQuery = _queryController.text.isNotEmpty;

    return Focus(
      onKeyEvent: _handleKeyEvent,
      child: Column(
        key: const ValueKey('command_palette_sheet'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExpressiveHeaderBar(
            icon: Icons.bolt_rounded,
            title: 'Quick Jump & Commands',
            subtitle: 'Jump to any section or run an action with your keyboard.',
            trailing: [
              IconButton(
                tooltip: 'Close',
                onPressed: widget.onDismiss,
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: TextField(
              key: const ValueKey('command_palette_search_field'),
              controller: _queryController,
              focusNode: _searchFocusNode,
              autofocus: true,
              textInputAction: TextInputAction.go,
              onSubmitted: (_) => _executeHighlighted(),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded),
                hintText: 'Filter sections and commands…',
                suffixIcon: hasQuery
                    ? IconButton(
                        tooltip: 'Clear filter',
                        onPressed: () {
                          _queryController.clear();
                          _searchFocusNode.requestFocus();
                        },
                        icon: const Icon(Icons.close_rounded),
                      )
                    : null,
              ),
            ),
          ),
          Expanded(
            child: _filteredItems.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: ExpressiveEmptyState(
                        icon: Icons.search_off_rounded,
                        title: 'No matching results',
                        subtitle:
                            'Try another keyword like settings, pools, favorites, or filters.',
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                    itemCount: _filteredItems.length,
                    itemBuilder: (context, index) {
                      final item = _filteredItems[index];
                      final isHighlighted = index == _highlightedIndex;
                      final showGroupHeader =
                          index == 0 ||
                          _filteredItems[index - 1].kind != item.kind;

                      return Column(
                        key: _keyForItem(item.id),
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (showGroupHeader)
                            Padding(
                              padding: EdgeInsets.fromLTRB(
                                8,
                                index == 0 ? 4 : 12,
                                8,
                                4,
                              ),
                              child: AppSectionHeader(
                                title: item.kind == _PaletteItemKind.section
                                    ? 'SECTIONS'
                                    : 'COMMANDS',
                                variant: AppSectionHeaderVariant.groupLabel,
                              ),
                            ),
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Material(
                              color: isHighlighted
                                  ? colors.secondaryContainer
                                  : Colors.transparent,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                                side: isHighlighted
                                    ? amoledHairlineBorderSide(context)
                                    : BorderSide.none,
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                key: ValueKey('command_palette_item_${item.id}'),
                                borderRadius: BorderRadius.circular(16),
                                onTap: item.onExecute,
                                onHover: (hovering) {
                                  if (hovering && _highlightedIndex != index) {
                                    setState(() {
                                      _highlightedIndex = index;
                                    });
                                  }
                                },
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    minHeight: 52,
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 8,
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(
                                          item.icon,
                                          size: 22,
                                          color: isHighlighted
                                              ? colors.onSecondaryContainer
                                              : colors.onSurfaceVariant,
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(
                                                item.title,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: theme
                                                    .textTheme
                                                    .titleMedium
                                                    ?.copyWith(
                                                      fontWeight: isHighlighted
                                                          ? FontWeight.w600
                                                          : FontWeight.w500,
                                                      color: isHighlighted
                                                          ? colors
                                                                .onSecondaryContainer
                                                          : colors.onSurface,
                                                    ),
                                              ),
                                              if (item.subtitle.isNotEmpty) ...[
                                                const SizedBox(height: 2),
                                                Text(
                                                  item.subtitle,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: theme
                                                      .textTheme
                                                      .bodySmall
                                                      ?.copyWith(
                                                        color: isHighlighted
                                                            ? colors
                                                                  .onSecondaryContainer
                                                                  .withValues(
                                                                    alpha: 0.85,
                                                                  )
                                                            : colors
                                                                  .onSurfaceVariant,
                                                      ),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                        if (item.requiresSignIn) ...[
                                          const SizedBox(width: 8),
                                          const AppStatusPill(
                                            label: 'Sign in',
                                            tone: AppStatusTone.secondary,
                                          ),
                                        ],
                                        if (item.shortcutLabel != null &&
                                            item.shortcutLabel!.isNotEmpty) ...[
                                          const SizedBox(width: 8),
                                          _PaletteKeycap(
                                            label: item.shortcutLabel!,
                                            highlighted: isHighlighted,
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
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

class _PaletteKeycap extends StatelessWidget {
  const _PaletteKeycap({
    required this.label,
    required this.highlighted,
  });

  final String label;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: highlighted
            ? colors.surfaceContainerHighest.withValues(alpha: 0.9)
            : colors.surfaceContainerHighest,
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
