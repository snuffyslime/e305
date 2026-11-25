import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/posts/search_filters.dart';
import '../widgets/expressive_ui.dart';

/// Opens the Filters sheet with Sort Order, Rating, and File Type directly
/// inline, and additional filter categories revealed when the user swipes up
/// (or taps) the top handle bar.
///
/// Returns the updated [SearchFilters] when the user taps **Apply** (or `null`
/// if dismissed).
Future<SearchFilters?> showFiltersSheet({
  required BuildContext context,
  required SearchFilters initialFilters,
  bool showSortOrder = true,
}) {
  final screenSize = MediaQuery.sizeOf(context);
  final isWide =
      screenSize.width >= 600.0 || verticalHingeBounds(context) != null;

  return showAdaptiveModalSheet<SearchFilters>(
    context: context,
    maxDialogWidth: 560,
    maxDialogHeight: 740,
    bottomSheetHeightFactor: null,
    showDragHandle: false,
    enableDrag: false,
    builder: (_) => _FiltersMenuBody(
      initialFilters: initialFilters,
      showSortOrder: showSortOrder,
      isBottomSheet: !isWide,
    ),
  );
}

enum _FilterCategory { root, status, date, thresholds, dimensions, flags }

enum _ComparisonOp { gte, lte, exact, range }

class _FiltersMenuBody extends StatefulWidget {
  const _FiltersMenuBody({
    required this.initialFilters,
    required this.showSortOrder,
    required this.isBottomSheet,
  });

  final SearchFilters initialFilters;
  final bool showSortOrder;
  final bool isBottomSheet;

  @override
  State<_FiltersMenuBody> createState() => _FiltersMenuBodyState();
}

class _FiltersMenuBodyState extends State<_FiltersMenuBody> {
  late SearchFilters _draft;
  _FilterCategory _page = _FilterCategory.root;
  bool _showMoreFilters = false;
  bool _showAllSortOrders = false;
  bool _isDragging = false;
  double _dragDelta = 0.0;

  @override
  void initState() {
    super.initState();
    _draft = widget.initialFilters;
    // Automatically expand the extended Sort Order list only if an extended
    // sort option (like duration or comment_count_asc) is active. Ascending
    // variants of quick sorts (score_asc, favcount_asc, id_asc) stay on their
    // quick chip without forcing More… open.
    final currentOrder = _draft.order;
    if (currentOrder != null &&
        !SearchFilterCatalog.quickSortOrderOptions.any(
          (option) => option.matches(currentOrder),
        )) {
      _showAllSortOrders = true;
    }
  }

  void _goBack() {
    setState(() {
      _page = _FilterCategory.root;
    });
  }

  void _toggleMoreFilters() {
    HapticFeedback.selectionClick();
    setState(() {
      _showMoreFilters = !_showMoreFilters;
      _dragDelta = 0.0;
    });
  }

  void _handleTopBarDragStart(DragStartDetails details) {
    setState(() {
      _isDragging = true;
      _dragDelta = 0.0;
    });
  }

  void _handleTopBarDragUpdate(DragUpdateDetails details) {
    setState(() {
      _dragDelta += details.delta.dy;
    });
  }

  void _handleTopBarDragCancel() {
    if (!_isDragging) return;
    setState(() {
      _isDragging = false;
      _dragDelta = 0.0;
    });
  }

  void _handleTopBarDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0.0;
    final delta = _dragDelta;
    setState(() {
      _isDragging = false;
      _dragDelta = 0.0;
    });

    // Swipe up: expand to show all other filter options.
    if (velocity < -250 || delta < -36) {
      if (!_showMoreFilters) {
        HapticFeedback.selectionClick();
        setState(() {
          _showMoreFilters = true;
        });
      }
      return;
    }

    // Swipe down: collapse expanded options first; if already compact (or a
    // strong dismiss swipe), close the bottom sheet.
    if (velocity > 250 || delta > 44) {
      if (_page == _FilterCategory.root &&
          _showMoreFilters &&
          velocity < 1100 &&
          delta < 160) {
        HapticFeedback.selectionClick();
        setState(() {
          _showMoreFilters = false;
        });
      } else if (widget.isBottomSheet) {
        Navigator.of(context).pop();
      } else if (_showMoreFilters && _page == _FilterCategory.root) {
        HapticFeedback.selectionClick();
        setState(() {
          _showMoreFilters = false;
        });
      }
    }
  }

  int get _advancedActiveCount {
    var count = 0;
    count += _draft.statuses.length;
    if (_draft.dateRange != null && _draft.dateRange!.isNotEmpty) count++;
    if (_draft.minScore != null && _draft.minScore!.isNotEmpty) count++;
    if (_draft.minFavs != null && _draft.minFavs!.isNotEmpty) count++;
    if (_draft.minComments != null && _draft.minComments!.isNotEmpty) count++;
    count += _draft.ratios.length;
    count += _draft.durations.length;
    count += _draft.fileSizes.length;
    count += _draft.flags.length;
    return count;
  }

  String get _headerTitle => switch (_page) {
    _FilterCategory.root => 'Filters',
    _FilterCategory.status => 'Post Status',
    _FilterCategory.date => 'Date',
    _FilterCategory.thresholds => 'Thresholds & Counts',
    _FilterCategory.dimensions => 'Dimensions & Media',
    _FilterCategory.flags => 'Metadata & Flags',
  };

  Future<void> _openCustomDateDialog() async {
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _CustomDateDialog(initialValue: _draft.dateRange),
    );
    if (result != null && mounted) {
      setState(() {
        _draft = _draft.copyWith(dateRange: result);
      });
    }
  }

  Future<void> _openCustomThresholdDialog({
    required String title,
    required String? initialValue,
    required bool allowNegative,
    required void Function(String value) onApply,
  }) async {
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _CustomNumericRangeDialog(
        title: title,
        initialValue: initialValue,
        allowNegative: allowNegative,
        allowDecimals: false,
        confirmLabel: 'Set',
      ),
    );
    if (result != null && mounted) {
      setState(() => onApply(result));
    }
  }

  Future<void> _openCustomRatioDialog() async {
    final result = await showDialog<String>(
      context: context,
      builder: (_) => const _CustomRatioDialog(),
    );
    if (result != null && mounted) {
      setState(() {
        final next = Set<String>.from(_draft.ratios)..add(result);
        _draft = _draft.copyWith(ratios: next);
      });
    }
  }

  Future<void> _openCustomDurationDialog() async {
    final result = await showDialog<String>(
      context: context,
      builder: (_) => const _CustomNumericRangeDialog(
        title: 'Custom video duration',
        allowNegative: false,
        allowDecimals: true,
        unitLabel: 'seconds',
        confirmLabel: 'Add',
      ),
    );
    if (result != null && mounted) {
      setState(() {
        final next = Set<String>.from(_draft.durations)..add(result);
        _draft = _draft.copyWith(durations: next);
      });
    }
  }

  Future<void> _openCustomFileSizeDialog() async {
    final result = await showDialog<String>(
      context: context,
      builder: (_) => const _CustomFileSizeDialog(),
    );
    if (result != null && mounted) {
      setState(() {
        final next = Set<String>.from(_draft.fileSizes)..add(result);
        _draft = _draft.copyWith(fileSizes: next);
      });
    }
  }

  Widget _buildTopDragHandle(ThemeData theme) {
    final colors = theme.colorScheme;
    final advancedActive = _advancedActiveCount;
    final showRootHint = _page == _FilterCategory.root;
    final hintText = _showMoreFilters
        ? 'Swipe down for quick filters'
        : advancedActive > 0
        ? 'Swipe up for more filters · $advancedActive active'
        : 'Swipe up for more filters';
    final hintColor = !_showMoreFilters && advancedActive > 0
        ? colors.primary
        : colors.onSurfaceVariant;

    return GestureDetector(
      key: const ValueKey('filters_drag_handle_bar'),
      behavior: HitTestBehavior.opaque,
      onTap: showRootHint ? _toggleMoreFilters : null,
      onVerticalDragStart: _handleTopBarDragStart,
      onVerticalDragUpdate: _handleTopBarDragUpdate,
      onVerticalDragEnd: _handleTopBarDragEnd,
      onVerticalDragCancel: _handleTopBarDragCancel,
      child: Semantics(
        button: showRootHint,
        label: showRootHint
            ? (_showMoreFilters ? 'Hide more filters' : 'Show more filters')
            : 'Drag handle',
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.onSurfaceVariant.withValues(alpha: 0.42),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                if (showRootHint) ...[
                  const SizedBox(height: 4),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        _showMoreFilters
                            ? Icons.keyboard_arrow_down_rounded
                            : Icons.keyboard_arrow_up_rounded,
                        size: 16,
                        color: hintColor,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          hintText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: hintColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final activeCount = _draft.activeCount;
    final mediaQuery = MediaQuery.of(context);
    final availableHeight =
        (mediaQuery.size.height - mediaQuery.padding.vertical).clamp(
          320.0,
          2000.0,
        );

    final compactHeight = (availableHeight * 0.62).clamp(
      280.0,
      availableHeight * 0.82,
    );
    final expandedHeight = (availableHeight * 0.90).clamp(
      compactHeight,
      availableHeight,
    );
    final isExpandedHeight = _showMoreFilters || _page != _FilterCategory.root;
    final baseHeight = isExpandedHeight ? expandedHeight : compactHeight;
    final liveHeight = (baseHeight - _dragDelta).clamp(
      compactHeight * 0.55,
      expandedHeight,
    );

    final content = Column(
      children: [
        _buildTopDragHandle(theme),
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onVerticalDragStart: _handleTopBarDragStart,
          onVerticalDragUpdate: _handleTopBarDragUpdate,
          onVerticalDragEnd: _handleTopBarDragEnd,
          onVerticalDragCancel: _handleTopBarDragCancel,
          child: ExpressiveHeaderBar(
            icon: Icons.tune_rounded,
            title: _headerTitle,
            badgeLabel: activeCount > 0 ? '$activeCount' : null,
            padding: const EdgeInsets.fromLTRB(16, 4, 12, 12),
            leading: _page != _FilterCategory.root
                ? IconButton(
                    tooltip: 'Back',
                    onPressed: _goBack,
                    icon: const Icon(Icons.arrow_back),
                  )
                : null,
            trailing: [
              IconButton(
                tooltip: 'Close',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: SingleChildScrollView(
            key: ValueKey(_page),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: _buildCurrentPageItems(theme),
            ),
          ),
        ),
        const Divider(height: 1),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  TextButton(
                    onPressed: activeCount == 0
                        ? null
                        : () => setState(() => _draft = _draft.cleared()),
                    child: const Text('Reset all'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(_draft),
                    child: const Text('Apply'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );

    final body = widget.isBottomSheet
        ? AnimatedContainer(
            duration: _isDragging
                ? Duration.zero
                : const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            height: liveHeight,
            child: content,
          )
        : content;

    return PopScope(
      canPop: _page == _FilterCategory.root,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _page != _FilterCategory.root) {
          _goBack();
        }
      },
      child: body,
    );
  }

  List<Widget> _buildCurrentPageItems(ThemeData theme) {
    switch (_page) {
      case _FilterCategory.root:
        return [
          if (widget.showSortOrder) ...[
            _buildInlineSortOrderSection(theme),
            _sectionDivider(),
          ],
          _buildMultiChoiceSection(
            theme: theme,
            title: 'Rating',
            choices: SearchFilterCatalog.ratingChoices,
            selectedValues: _draft.ratings,
            onToggle: (value) {
              if (value == null) {
                _draft = _draft.copyWith(ratings: const {});
                return;
              }
              final next = Set<String>.from(_draft.ratings);
              if (!next.add(value)) {
                next.remove(value);
              }
              // All 3 ratings selected equals no rating filter at all.
              _draft = _draft.copyWith(
                ratings: next.length == 3 ? const {} : next,
              );
            },
          ),
          _sectionDivider(),
          _buildMultiChoiceSection(
            theme: theme,
            title: 'File Type',
            choices: SearchFilterCatalog.fileTypeChoices,
            selectedValues: _draft.fileTypes,
            onToggle: (value) {
              _draft = _draft.copyWith(
                fileTypes: _toggleInSet(_draft.fileTypes, value),
              );
            },
          ),
          if (_showMoreFilters) ...[
            _sectionDivider(),
            AppSectionHeader(
              title: 'More filters',
              variant: AppSectionHeaderVariant.groupLabel,
              accentColor: _advancedActiveCount > 0
                  ? theme.colorScheme.primary
                  : theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 8),
            _categoryTile(
              title: 'Post Status',
              subtitle: _multiChoiceLabel(
                SearchFilterCatalog.statusChoices,
                _draft.statuses,
              ),
              icon: Icons.flag_outlined,
              isActive: _draft.statuses.isNotEmpty,
              onTap: () => setState(() => _page = _FilterCategory.status),
            ),
            _categoryTile(
              title: 'Date',
              subtitle: _choiceLabel(
                SearchFilterCatalog.dateChoices,
                _draft.dateRange,
              ),
              icon: Icons.calendar_today_outlined,
              isActive: _draft.dateRange != null,
              onTap: () => setState(() => _page = _FilterCategory.date),
            ),
            _categoryTile(
              title: 'Thresholds & Counts',
              subtitle: _thresholdsSummary(),
              icon: Icons.trending_up,
              isActive:
                  _draft.minScore != null ||
                  _draft.minFavs != null ||
                  _draft.minComments != null,
              onTap: () => setState(() => _page = _FilterCategory.thresholds),
            ),
            _categoryTile(
              title: 'Dimensions & Media',
              subtitle: _dimensionsSummary(),
              icon: Icons.aspect_ratio,
              isActive:
                  _draft.ratios.isNotEmpty ||
                  _draft.durations.isNotEmpty ||
                  _draft.fileSizes.isNotEmpty,
              onTap: () => setState(() => _page = _FilterCategory.dimensions),
            ),
            _categoryTile(
              title: 'Metadata & Flags',
              subtitle: _draft.flags.isEmpty
                  ? 'None'
                  : '${_draft.flags.length} selected',
              icon: Icons.checklist_rtl,
              isActive: _draft.flags.isNotEmpty,
              onTap: () => setState(() => _page = _FilterCategory.flags),
            ),
          ],
        ];

      case _FilterCategory.status:
        return [
          _buildMultiChoiceSection(
            theme: theme,
            title: 'Pending, Flagged, and Deleted can be combined',
            choices: SearchFilterCatalog.statusChoices,
            selectedValues: _draft.statuses,
            onToggle: (value) {
              if (value == null) {
                _draft = _draft.copyWith(statuses: const {});
                return;
              }
              if (value == 'any') {
                final next = _draft.statuses.contains('any')
                    ? const <String>{}
                    : const {'any'};
                _draft = _draft.copyWith(statuses: next);
                return;
              }
              final next = Set<String>.from(_draft.statuses)..remove('any');
              if (!next.add(value)) {
                next.remove(value);
              }
              _draft = _draft.copyWith(statuses: next);
            },
          ),
        ];

      case _FilterCategory.date:
        return [
          _buildSingleChoiceSection(
            theme: theme,
            title: 'Upload Date',
            choices: SearchFilterCatalog.dateChoices,
            selectedValue: _draft.dateRange,
            customChipKey: const ValueKey('filter_custom_date'),
            onCustomTap: _openCustomDateDialog,
            onSelect: (value) {
              final clear = value == null || value == _draft.dateRange;
              _draft = _draft.copyWith(
                dateRange: clear ? null : value,
                clearDateRange: clear,
              );
            },
          ),
        ];

      case _FilterCategory.thresholds:
        return [
          _buildSingleChoiceSection(
            theme: theme,
            title: 'Score',
            choices: SearchFilterCatalog.minScoreChoices,
            selectedValue: _draft.minScore,
            customChipKey: const ValueKey('filter_custom_score'),
            onCustomTap: () => _openCustomThresholdDialog(
              title: 'Custom score',
              initialValue: _draft.minScore,
              allowNegative: true,
              onApply: (value) => _draft = _draft.copyWith(minScore: value),
            ),
            onSelect: (value) {
              final clear = value == null || value == _draft.minScore;
              _draft = _draft.copyWith(
                minScore: clear ? null : value,
                clearMinScore: clear,
              );
            },
          ),
          _sectionDivider(),
          _buildSingleChoiceSection(
            theme: theme,
            title: 'Favorites',
            choices: SearchFilterCatalog.minFavsChoices,
            selectedValue: _draft.minFavs,
            customChipKey: const ValueKey('filter_custom_favs'),
            onCustomTap: () => _openCustomThresholdDialog(
              title: 'Custom favorites',
              initialValue: _draft.minFavs,
              allowNegative: false,
              onApply: (value) => _draft = _draft.copyWith(minFavs: value),
            ),
            onSelect: (value) {
              final clear = value == null || value == _draft.minFavs;
              _draft = _draft.copyWith(
                minFavs: clear ? null : value,
                clearMinFavs: clear,
              );
            },
          ),
          _sectionDivider(),
          _buildSingleChoiceSection(
            theme: theme,
            title: 'Comments',
            choices: SearchFilterCatalog.minCommentsChoices,
            selectedValue: _draft.minComments,
            customChipKey: const ValueKey('filter_custom_comments'),
            onCustomTap: () => _openCustomThresholdDialog(
              title: 'Custom comments',
              initialValue: _draft.minComments,
              allowNegative: false,
              onApply: (value) => _draft = _draft.copyWith(minComments: value),
            ),
            onSelect: (value) {
              final clear = value == null || value == _draft.minComments;
              _draft = _draft.copyWith(
                minComments: clear ? null : value,
                clearMinComments: clear,
              );
            },
          ),
        ];

      case _FilterCategory.dimensions:
        return [
          _buildMultiChoiceSection(
            theme: theme,
            title: 'Aspect Ratio',
            choices: SearchFilterCatalog.ratioChoices,
            selectedValues: _draft.ratios,
            customChipKey: const ValueKey('filter_custom_ratio'),
            onCustomTap: _openCustomRatioDialog,
            onToggle: (value) {
              _draft = _draft.copyWith(
                ratios: _toggleInSet(_draft.ratios, value),
              );
            },
          ),
          _sectionDivider(),
          _buildMultiChoiceSection(
            theme: theme,
            title: 'Video Duration',
            choices: SearchFilterCatalog.durationChoices,
            selectedValues: _draft.durations,
            customChipKey: const ValueKey('filter_custom_duration'),
            onCustomTap: _openCustomDurationDialog,
            customChipLabelBuilder: (value) => '${value}s',
            onToggle: (value) {
              _draft = _draft.copyWith(
                durations: _toggleInSet(_draft.durations, value),
              );
            },
          ),
          _sectionDivider(),
          _buildMultiChoiceSection(
            theme: theme,
            title: 'File Size',
            choices: SearchFilterCatalog.fileSizeChoices,
            selectedValues: _draft.fileSizes,
            customChipKey: const ValueKey('filter_custom_filesize'),
            onCustomTap: _openCustomFileSizeDialog,
            onToggle: (value) {
              _draft = _draft.copyWith(
                fileSizes: _toggleInSet(_draft.fileSizes, value),
              );
            },
          ),
        ];

      case _FilterCategory.flags:
        return [
          _buildMultiChoiceSection(
            theme: theme,
            title: 'Toggle post flags',
            choices: SearchFilterCatalog.flagChoices,
            selectedValues: _draft.flags,
            onToggle: (value) {
              if (value == null) return;
              final next = Set<String>.from(_draft.flags);
              if (!next.add(value)) {
                next.remove(value);
              }
              _draft = _draft.copyWith(flags: next);
            },
          ),
        ];
    }
  }

  Widget _buildInlineSortOrderSection(ThemeData theme) {
    final isActive = _draft.order != null;
    final colors = theme.colorScheme;
    final visibleOptions = _showAllSortOrders
        ? SearchFilterCatalog.sortOrderOptions
        : SearchFilterCatalog.quickSortOrderOptions;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppSectionHeader(
          title: 'Sort Order',
          subtitle: isActive ? _orderSummaryLabel() : null,
          accentColor: isActive ? colors.primary : colors.onSurfaceVariant,
        ),
        const SizedBox(height: 4),
        Text(
          'Tap a selected sort again to flip descending (↓) / ascending (↑).',
          key: const ValueKey('filter_order_toggle_hint'),
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final option in visibleOptions)
              ChoiceChip(
                key: ValueKey('filter_order_${option.id}'),
                label: Text(option.labelFor(_draft.order)),
                selected: option.matches(_draft.order),
                onSelected: (_) => _selectSortOrder(option),
              ),
            ActionChip(
              key: const ValueKey('filter_order_toggle_more'),
              avatar: Icon(
                _showAllSortOrders
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded,
                size: 16,
              ),
              label: Text(_showAllSortOrders ? 'Less' : 'More…'),
              onPressed: () {
                HapticFeedback.selectionClick();
                setState(() => _showAllSortOrders = !_showAllSortOrders);
              },
            ),
          ],
        ),
      ],
    );
  }

  void _selectSortOrder(SortOrderOption option) {
    final nextOrder = option.nextOrderOnTap(_draft.order);
    HapticFeedback.selectionClick();
    setState(() {
      final clear = nextOrder == null || nextOrder.isEmpty;
      _draft = _draft.copyWith(
        order: clear ? null : nextOrder,
        clearOrder: clear,
      );
    });
  }

  Widget _sectionDivider() => const Padding(
    padding: EdgeInsets.symmetric(vertical: 12),
    child: Divider(height: 1),
  );

  Widget _buildSingleChoiceSection({
    required ThemeData theme,
    required String title,
    required List<FilterChoice> choices,
    required String? selectedValue,
    required void Function(String? value) onSelect,
    Key? customChipKey,
    VoidCallback? onCustomTap,
  }) {
    final isActive = selectedValue != null && selectedValue.isNotEmpty;
    final isCustomSelected =
        isActive && !choices.any((choice) => choice.value == selectedValue);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppSectionHeader(
          title: title,
          accentColor: isActive
              ? theme.colorScheme.primary
              : theme.colorScheme.onSurfaceVariant,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final choice in choices)
              ChoiceChip(
                label: Text(choice.label),
                selected: choice.value == selectedValue,
                onSelected: (_) => setState(() => onSelect(choice.value)),
              ),
            if (onCustomTap != null)
              ChoiceChip(
                key: customChipKey,
                label: Text(
                  isCustomSelected ? 'Custom ($selectedValue)' : 'Custom…',
                ),
                selected: isCustomSelected,
                onSelected: (_) => onCustomTap(),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildMultiChoiceSection({
    required ThemeData theme,
    required String title,
    required List<FilterChoice> choices,
    required Set<String> selectedValues,
    required void Function(String? value) onToggle,
    Key? customChipKey,
    VoidCallback? onCustomTap,
    String Function(String value)? customChipLabelBuilder,
  }) {
    final isActive = selectedValues.isNotEmpty;
    final presetValues = {
      for (final choice in choices)
        if (choice.value != null) choice.value!,
    };
    final customValues =
        selectedValues.where((value) => !presetValues.contains(value)).toList()
          ..sort();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppSectionHeader(
          title: title,
          accentColor: isActive
              ? theme.colorScheme.primary
              : theme.colorScheme.onSurfaceVariant,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final choice in choices)
              FilterChip(
                label: Text(choice.label),
                selected: choice.value == null
                    ? selectedValues.isEmpty
                    : selectedValues.contains(choice.value),
                onSelected: (_) => setState(() => onToggle(choice.value)),
              ),
            for (final customValue in customValues)
              FilterChip(
                label: Text(
                  customChipLabelBuilder?.call(customValue) ?? customValue,
                ),
                selected: true,
                onSelected: (_) => setState(() => onToggle(customValue)),
              ),
            if (onCustomTap != null)
              ActionChip(
                key: customChipKey,
                avatar: const Icon(Icons.add, size: 16),
                label: const Text('Custom…'),
                onPressed: onCustomTap,
              ),
          ],
        ),
      ],
    );
  }

  Set<String> _toggleInSet(Set<String> current, String? value) {
    if (value == null) return const {};
    final next = Set<String>.from(current);
    if (!next.add(value)) {
      next.remove(value);
    }
    return next;
  }

  Widget _categoryTile({
    required String title,
    required String subtitle,
    required IconData icon,
    required bool isActive,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: isActive ? colors.primary : null),
      title: Text(title),
      subtitle: Text(
        subtitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: isActive ? colors.primary : colors.onSurfaceVariant,
        ),
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
    );
  }

  String _choiceLabel(List<FilterChoice> choices, String? value) {
    for (final c in choices) {
      if (c.value == value) return c.label;
    }
    if (value != null && value.isNotEmpty) return value;
    return 'Default';
  }

  String _multiChoiceLabel(List<FilterChoice> choices, Set<String> values) {
    if (values.isEmpty) {
      for (final c in choices) {
        if (c.value == null) return c.label;
      }
      return 'Default';
    }
    final labels = <String>[
      for (final c in choices)
        if (c.value != null && values.contains(c.value)) c.label,
    ];
    final presetValues = {
      for (final c in choices)
        if (c.value != null) c.value!,
    };
    final customValues = values.where((v) => !presetValues.contains(v)).toList()
      ..sort();
    labels.addAll(customValues);
    return labels.isEmpty ? 'Default' : labels.join(', ');
  }

  String _orderSummaryLabel() =>
      SearchFilterCatalog.sortOrderLabelFor(_draft.order);

  String _thresholdsSummary() {
    final parts = <String>[
      if (_draft.minScore != null) 'score:${_draft.minScore}',
      if (_draft.minFavs != null) 'favs:${_draft.minFavs}',
      if (_draft.minComments != null) 'comments:${_draft.minComments}',
    ];
    return parts.isEmpty ? 'Any' : parts.join(', ');
  }

  String _dimensionsSummary() {
    final parts = <String>[
      for (final r in _draft.ratios) 'ratio:$r',
      for (final d in _draft.durations) 'duration:$d',
      for (final s in _draft.fileSizes) 'size:$s',
    ];
    return parts.isEmpty ? 'Any' : parts.join(', ');
  }
}

class _CustomDateDialog extends StatefulWidget {
  const _CustomDateDialog({this.initialValue});

  final String? initialValue;

  @override
  State<_CustomDateDialog> createState() => _CustomDateDialogState();
}

class _CustomDateDialogState extends State<_CustomDateDialog> {
  static final _isoDateRegex = RegExp(r'^\d{4}-\d{2}-\d{2}$');
  static final _relativeRegex = RegExp(
    r'^(\d+)_(day|days|week|weeks|month|months|year|years)_ago$',
  );

  bool _isRelative = false;
  _ComparisonOp _calendarOp = _ComparisonOp.exact;
  String _relativeUnit = 'days';

  late final TextEditingController _startDateController;
  late final TextEditingController _endDateController;
  late final TextEditingController _relativeAmountController;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _startDateController = TextEditingController();
    _endDateController = TextEditingController();
    _relativeAmountController = TextEditingController(text: '7');

    final initial = widget.initialValue?.trim() ?? '';
    final relMatch = _relativeRegex.firstMatch(initial);
    if (relMatch != null) {
      _isRelative = true;
      _relativeAmountController.text = relMatch.group(1)!;
      final unit = relMatch.group(2)!;
      _relativeUnit = unit.endsWith('s') ? unit : '${unit}s';
    } else if (initial.contains('..')) {
      final parts = initial.split('..');
      if (parts.length == 2) {
        _calendarOp = _ComparisonOp.range;
        _startDateController.text = parts[0];
        _endDateController.text = parts[1];
      }
    } else if (initial.startsWith('>=')) {
      _calendarOp = _ComparisonOp.gte;
      _startDateController.text = initial.substring(2);
    } else if (initial.startsWith('<=')) {
      _calendarOp = _ComparisonOp.lte;
      _startDateController.text = initial.substring(2);
    } else if (_isoDateRegex.hasMatch(initial)) {
      _calendarOp = _ComparisonOp.exact;
      _startDateController.text = initial;
    }
  }

  @override
  void dispose() {
    _startDateController.dispose();
    _endDateController.dispose();
    _relativeAmountController.dispose();
    super.dispose();
  }

  Future<void> _pickDate(TextEditingController target) async {
    final parsed = DateTime.tryParse(target.text.trim());
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: parsed ?? now,
      firstDate: DateTime(2007, 1, 1),
      lastDate: now,
    );
    if (picked == null || !mounted) return;
    final y = picked.year.toString().padLeft(4, '0');
    final m = picked.month.toString().padLeft(2, '0');
    final d = picked.day.toString().padLeft(2, '0');
    setState(() {
      target.text = '$y-$m-$d';
      _errorText = null;
    });
  }

  void _submit() {
    if (_isRelative) {
      final amount = int.tryParse(_relativeAmountController.text.trim());
      if (amount == null || amount < 1) {
        setState(() => _errorText = 'Enter a positive whole number.');
        return;
      }
      final unit = amount == 1
          ? _relativeUnit.substring(0, _relativeUnit.length - 1)
          : _relativeUnit;
      Navigator.of(context).pop('${amount}_${unit}_ago');
      return;
    }

    final start = _startDateController.text.trim();
    if (!_isValidIsoDate(start)) {
      setState(() => _errorText = 'Use YYYY-MM-DD format (e.g. 2026-05-01).');
      return;
    }

    if (_calendarOp == _ComparisonOp.range) {
      final end = _endDateController.text.trim();
      if (!_isValidIsoDate(end)) {
        setState(
          () => _errorText = 'Enter a valid end date in YYYY-MM-DD format.',
        );
        return;
      }
      if (start.compareTo(end) > 0) {
        setState(() => _errorText = 'Start date must be on or before end date.');
        return;
      }
      Navigator.of(context).pop('$start..$end');
      return;
    }

    final prefix = switch (_calendarOp) {
      _ComparisonOp.exact => '',
      _ComparisonOp.gte => '>=',
      _ComparisonOp.lte => '<=',
      _ComparisonOp.range => '',
    };
    Navigator.of(context).pop('$prefix$start');
  }

  bool _isValidIsoDate(String value) {
    if (!_isoDateRegex.hasMatch(value)) return false;
    return DateTime.tryParse(value) != null;
  }

  @override
  Widget build(BuildContext context) {
    return ExpressiveDialog(
      icon: Icons.date_range_outlined,
      title: 'Custom date',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                key: const ValueKey('custom_date_mode_calendar'),
                label: const Text('Date / Range'),
                selected: !_isRelative,
                onSelected: (_) => setState(() {
                  _isRelative = false;
                  _errorText = null;
                }),
              ),
              ChoiceChip(
                key: const ValueKey('custom_date_mode_relative'),
                label: const Text('Relative'),
                selected: _isRelative,
                onSelected: (_) => setState(() {
                  _isRelative = true;
                  _errorText = null;
                }),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (_isRelative) ...[
            TextField(
              key: const ValueKey('custom_date_relative_amount'),
              controller: _relativeAmountController,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Past how many…',
                errorText: _errorText,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final unit in ['days', 'weeks', 'months', 'years'])
                  ChoiceChip(
                    key: ValueKey('custom_date_unit_$unit'),
                    label: Text(unit),
                    selected: _relativeUnit == unit,
                    onSelected: (_) => setState(() => _relativeUnit = unit),
                  ),
              ],
            ),
          ] else ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  key: const ValueKey('custom_date_op_exact'),
                  label: const Text('Exact'),
                  selected: _calendarOp == _ComparisonOp.exact,
                  onSelected: (_) => setState(() {
                    _calendarOp = _ComparisonOp.exact;
                    _errorText = null;
                  }),
                ),
                ChoiceChip(
                  key: const ValueKey('custom_date_op_gte'),
                  label: const Text('On or after'),
                  selected: _calendarOp == _ComparisonOp.gte,
                  onSelected: (_) => setState(() {
                    _calendarOp = _ComparisonOp.gte;
                    _errorText = null;
                  }),
                ),
                ChoiceChip(
                  key: const ValueKey('custom_date_op_lte'),
                  label: const Text('On or before'),
                  selected: _calendarOp == _ComparisonOp.lte,
                  onSelected: (_) => setState(() {
                    _calendarOp = _ComparisonOp.lte;
                    _errorText = null;
                  }),
                ),
                ChoiceChip(
                  key: const ValueKey('custom_date_op_range'),
                  label: const Text('Range'),
                  selected: _calendarOp == _ComparisonOp.range,
                  onSelected: (_) => setState(() {
                    _calendarOp = _ComparisonOp.range;
                    _errorText = null;
                  }),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('custom_date_start_input'),
              controller: _startDateController,
              decoration: InputDecoration(
                labelText: _calendarOp == _ComparisonOp.range
                    ? 'Start date (YYYY-MM-DD)'
                    : 'Date (YYYY-MM-DD)',
                hintText: '2026-05-01',
                errorText: _calendarOp != _ComparisonOp.range
                    ? _errorText
                    : null,
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: 'Pick date',
                  onPressed: () => _pickDate(_startDateController),
                  icon: const Icon(Icons.calendar_month_outlined),
                ),
              ),
            ),
            if (_calendarOp == _ComparisonOp.range) ...[
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('custom_date_end_input'),
                controller: _endDateController,
                decoration: InputDecoration(
                  labelText: 'End date (YYYY-MM-DD)',
                  hintText: '2026-11-20',
                  errorText: _errorText,
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                    tooltip: 'Pick end date',
                    onPressed: () => _pickDate(_endDateController),
                    icon: const Icon(Icons.calendar_month_outlined),
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Set'),
        ),
      ],
    );
  }
}

class _CustomNumericRangeDialog extends StatefulWidget {
  const _CustomNumericRangeDialog({
    required this.title,
    this.initialValue,
    required this.allowNegative,
    required this.allowDecimals,
    this.unitLabel,
    required this.confirmLabel,
  });

  final String title;
  final String? initialValue;
  final bool allowNegative;
  final bool allowDecimals;
  final String? unitLabel;
  final String confirmLabel;

  @override
  State<_CustomNumericRangeDialog> createState() =>
      _CustomNumericRangeDialogState();
}

class _CustomNumericRangeDialogState extends State<_CustomNumericRangeDialog> {
  _ComparisonOp _op = _ComparisonOp.gte;
  late final TextEditingController _firstController;
  late final TextEditingController _secondController;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _firstController = TextEditingController();
    _secondController = TextEditingController();

    final initial = widget.initialValue?.trim() ?? '';
    if (initial.contains('..')) {
      final parts = initial.split('..');
      if (parts.length == 2) {
        _op = _ComparisonOp.range;
        _firstController.text = parts[0];
        _secondController.text = parts[1];
      }
    } else if (initial.startsWith('>=')) {
      _op = _ComparisonOp.gte;
      _firstController.text = initial.substring(2);
    } else if (initial.startsWith('<=')) {
      _op = _ComparisonOp.lte;
      _firstController.text = initial.substring(2);
    } else if (initial.isNotEmpty) {
      _op = _ComparisonOp.exact;
      _firstController.text = initial;
    }
  }

  @override
  void dispose() {
    _firstController.dispose();
    _secondController.dispose();
    super.dispose();
  }

  num? _parseNumber(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final parsed = widget.allowDecimals
        ? double.tryParse(trimmed)
        : int.tryParse(trimmed);
    if (parsed == null) return null;
    if (!widget.allowNegative && parsed < 0) return null;
    return parsed;
  }

  String _formatNumber(num value) {
    if (value is int) return '$value';
    if (value == value.truncateToDouble()) return '${value.toInt()}';
    return '$value';
  }

  void _submit() {
    final first = _parseNumber(_firstController.text);
    if (first == null) {
      setState(() {
        _errorText = widget.allowNegative
            ? 'Enter a valid number.'
            : 'Enter a valid non-negative number.';
      });
      return;
    }

    if (_op == _ComparisonOp.range) {
      final second = _parseNumber(_secondController.text);
      if (second == null) {
        setState(() => _errorText = 'Enter a valid upper bound.');
        return;
      }
      if (first > second) {
        setState(() => _errorText = 'Minimum must be less than or equal to maximum.');
        return;
      }
      Navigator.of(
        context,
      ).pop('${_formatNumber(first)}..${_formatNumber(second)}');
      return;
    }

    final prefix = switch (_op) {
      _ComparisonOp.gte => '>=',
      _ComparisonOp.lte => '<=',
      _ComparisonOp.exact => '',
      _ComparisonOp.range => '',
    };
    Navigator.of(context).pop('$prefix${_formatNumber(first)}');
  }

  @override
  Widget build(BuildContext context) {
    final suffix = widget.unitLabel != null ? ' (${widget.unitLabel})' : '';
    return ExpressiveDialog(
      icon: Icons.tune_rounded,
      title: widget.title,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                key: const ValueKey('custom_op_gte'),
                label: const Text('At least (>=)'),
                selected: _op == _ComparisonOp.gte,
                onSelected: (_) => setState(() {
                  _op = _ComparisonOp.gte;
                  _errorText = null;
                }),
              ),
              ChoiceChip(
                key: const ValueKey('custom_op_lte'),
                label: const Text('At most (<=)'),
                selected: _op == _ComparisonOp.lte,
                onSelected: (_) => setState(() {
                  _op = _ComparisonOp.lte;
                  _errorText = null;
                }),
              ),
              ChoiceChip(
                key: const ValueKey('custom_op_exact'),
                label: const Text('Exact (=)'),
                selected: _op == _ComparisonOp.exact,
                onSelected: (_) => setState(() {
                  _op = _ComparisonOp.exact;
                  _errorText = null;
                }),
              ),
              ChoiceChip(
                key: const ValueKey('custom_op_range'),
                label: const Text('Between (..)'),
                selected: _op == _ComparisonOp.range,
                onSelected: (_) => setState(() {
                  _op = _ComparisonOp.range;
                  _errorText = null;
                }),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('custom_num_first_input'),
            controller: _firstController,
            autofocus: true,
            keyboardType: TextInputType.numberWithOptions(
              signed: widget.allowNegative,
              decimal: widget.allowDecimals,
            ),
            decoration: InputDecoration(
              labelText: _op == _ComparisonOp.range
                  ? 'Minimum$suffix'
                  : 'Value$suffix',
              errorText: _op != _ComparisonOp.range ? _errorText : null,
              border: const OutlineInputBorder(),
            ),
          ),
          if (_op == _ComparisonOp.range) ...[
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('custom_num_second_input'),
              controller: _secondController,
              keyboardType: TextInputType.numberWithOptions(
                signed: widget.allowNegative,
                decimal: widget.allowDecimals,
              ),
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: 'Maximum$suffix',
                errorText: _errorText,
                border: const OutlineInputBorder(),
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}

class _CustomRatioDialog extends StatefulWidget {
  const _CustomRatioDialog();

  @override
  State<_CustomRatioDialog> createState() => _CustomRatioDialogState();
}

class _CustomRatioDialogState extends State<_CustomRatioDialog> {
  static final _colonRatioRegex = RegExp(r'^(\d+):(\d+)$');

  _ComparisonOp _op = _ComparisonOp.exact;
  late final TextEditingController _firstController;
  late final TextEditingController _secondController;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _firstController = TextEditingController();
    _secondController = TextEditingController();
  }

  @override
  void dispose() {
    _firstController.dispose();
    _secondController.dispose();
    super.dispose();
  }

  double? _ratioNumericValue(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final colonMatch = _colonRatioRegex.firstMatch(trimmed);
    if (colonMatch != null) {
      final w = int.parse(colonMatch.group(1)!);
      final h = int.parse(colonMatch.group(2)!);
      if (w <= 0 || h <= 0) return null;
      return w / h;
    }
    final decimal = double.tryParse(trimmed);
    if (decimal == null || decimal <= 0) return null;
    return decimal;
  }

  void _submit() {
    final firstRaw = _firstController.text.trim();
    final firstVal = _ratioNumericValue(firstRaw);
    if (firstVal == null) {
      setState(
        () => _errorText = 'Use W:H (e.g. 16:9) or a positive decimal (e.g. 1.77).',
      );
      return;
    }

    if (_op == _ComparisonOp.range) {
      final secondRaw = _secondController.text.trim();
      final secondVal = _ratioNumericValue(secondRaw);
      if (secondVal == null) {
        setState(() => _errorText = 'Enter a valid maximum ratio.');
        return;
      }
      if (firstVal > secondVal) {
        setState(
          () => _errorText = 'Minimum ratio must be less than or equal to maximum.',
        );
        return;
      }
      Navigator.of(context).pop('$firstRaw..$secondRaw');
      return;
    }

    final prefix = switch (_op) {
      _ComparisonOp.exact => '',
      _ComparisonOp.gte => '>=',
      _ComparisonOp.lte => '<=',
      _ComparisonOp.range => '',
    };
    Navigator.of(context).pop('$prefix$firstRaw');
  }

  @override
  Widget build(BuildContext context) {
    return ExpressiveDialog(
      icon: Icons.aspect_ratio_rounded,
      title: 'Custom aspect ratio',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                key: const ValueKey('custom_op_exact'),
                label: const Text('Exact (=)'),
                selected: _op == _ComparisonOp.exact,
                onSelected: (_) => setState(() {
                  _op = _ComparisonOp.exact;
                  _errorText = null;
                }),
              ),
              ChoiceChip(
                key: const ValueKey('custom_op_gte'),
                label: const Text('At least (>=)'),
                selected: _op == _ComparisonOp.gte,
                onSelected: (_) => setState(() {
                  _op = _ComparisonOp.gte;
                  _errorText = null;
                }),
              ),
              ChoiceChip(
                key: const ValueKey('custom_op_lte'),
                label: const Text('At most (<=)'),
                selected: _op == _ComparisonOp.lte,
                onSelected: (_) => setState(() {
                  _op = _ComparisonOp.lte;
                  _errorText = null;
                }),
              ),
              ChoiceChip(
                key: const ValueKey('custom_op_range'),
                label: const Text('Between (..)'),
                selected: _op == _ComparisonOp.range,
                onSelected: (_) => setState(() {
                  _op = _ComparisonOp.range;
                  _errorText = null;
                }),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('custom_ratio_first_input'),
            controller: _firstController,
            autofocus: true,
            decoration: InputDecoration(
              labelText: _op == _ComparisonOp.range
                  ? 'Minimum ratio'
                  : 'Aspect ratio',
              hintText: '16:9 or 1.77',
              errorText: _op != _ComparisonOp.range ? _errorText : null,
              border: const OutlineInputBorder(),
            ),
          ),
          if (_op == _ComparisonOp.range) ...[
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('custom_ratio_second_input'),
              controller: _secondController,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: 'Maximum ratio',
                hintText: '21:9 or 2.33',
                errorText: _errorText,
                border: const OutlineInputBorder(),
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Add'),
        ),
      ],
    );
  }
}

class _CustomFileSizeDialog extends StatefulWidget {
  const _CustomFileSizeDialog();

  @override
  State<_CustomFileSizeDialog> createState() => _CustomFileSizeDialogState();
}

class _CustomFileSizeDialogState extends State<_CustomFileSizeDialog> {
  _ComparisonOp _op = _ComparisonOp.lte;
  String _unit = 'MB';
  late final TextEditingController _firstController;
  late final TextEditingController _secondController;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _firstController = TextEditingController();
    _secondController = TextEditingController();
  }

  @override
  void dispose() {
    _firstController.dispose();
    _secondController.dispose();
    super.dispose();
  }

  String _formatSize(double value) {
    if (value == value.truncateToDouble()) return '${value.toInt()}$_unit';
    return '$value$_unit';
  }

  void _submit() {
    final first = double.tryParse(_firstController.text.trim());
    if (first == null || first <= 0) {
      setState(() => _errorText = 'Enter a positive file size.');
      return;
    }

    if (_op == _ComparisonOp.range) {
      final second = double.tryParse(_secondController.text.trim());
      if (second == null || second <= 0) {
        setState(() => _errorText = 'Enter a valid maximum file size.');
        return;
      }
      if (first > second) {
        setState(
          () => _errorText = 'Minimum size must be less than or equal to maximum.',
        );
        return;
      }
      Navigator.of(context).pop('${_formatSize(first)}..${_formatSize(second)}');
      return;
    }

    final prefix = switch (_op) {
      _ComparisonOp.gte => '>=',
      _ComparisonOp.lte => '<=',
      _ComparisonOp.exact => '',
      _ComparisonOp.range => '',
    };
    Navigator.of(context).pop('$prefix${_formatSize(first)}');
  }

  @override
  Widget build(BuildContext context) {
    return ExpressiveDialog(
      icon: Icons.storage_rounded,
      title: 'Custom file size',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                key: const ValueKey('custom_op_lte'),
                label: const Text('At most (<=)'),
                selected: _op == _ComparisonOp.lte,
                onSelected: (_) => setState(() {
                  _op = _ComparisonOp.lte;
                  _errorText = null;
                }),
              ),
              ChoiceChip(
                key: const ValueKey('custom_op_gte'),
                label: const Text('At least (>=)'),
                selected: _op == _ComparisonOp.gte,
                onSelected: (_) => setState(() {
                  _op = _ComparisonOp.gte;
                  _errorText = null;
                }),
              ),
              ChoiceChip(
                key: const ValueKey('custom_op_exact'),
                label: const Text('Exact (=)'),
                selected: _op == _ComparisonOp.exact,
                onSelected: (_) => setState(() {
                  _op = _ComparisonOp.exact;
                  _errorText = null;
                }),
              ),
              ChoiceChip(
                key: const ValueKey('custom_op_range'),
                label: const Text('Between (..)'),
                selected: _op == _ComparisonOp.range,
                onSelected: (_) => setState(() {
                  _op = _ComparisonOp.range;
                  _errorText = null;
                }),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final unit in ['KB', 'MB'])
                ChoiceChip(
                  key: ValueKey('custom_filesize_unit_$unit'),
                  label: Text(unit),
                  selected: _unit == unit,
                  onSelected: (_) => setState(() => _unit = unit),
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('custom_filesize_first_input'),
            controller: _firstController,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(
              decimal: true,
            ),
            decoration: InputDecoration(
              labelText: _op == _ComparisonOp.range
                  ? 'Minimum ($_unit)'
                  : 'Size ($_unit)',
              errorText: _op != _ComparisonOp.range ? _errorText : null,
              border: const OutlineInputBorder(),
            ),
          ),
          if (_op == _ComparisonOp.range) ...[
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('custom_filesize_second_input'),
              controller: _secondController,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: 'Maximum ($_unit)',
                errorText: _errorText,
                border: const OutlineInputBorder(),
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Add'),
        ),
      ],
    );
  }
}
