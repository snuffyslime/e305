import 'dart:async' show unawaited;
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/navigation/app_sections.dart';
import '../keyboard/app_keyboard_shortcuts.dart';
import '../onboarding/keyboard_shortcuts_guide_sheet.dart';
import '../widgets/bottom_chrome.dart';
import '../widgets/expressive_ui.dart';
import '../widgets/glow_shimmer.dart';
import '../widgets/horizontal_swipe_scope.dart';
import '../widgets/page_transition_switcher.dart';
import '../widgets/scroll_to_top_scope.dart';

export '../widgets/expressive_ui.dart'
    show
        AppSegmentedPillBar,
        AppSegmentedPillOption,
        ListingFilterChipStrip,
        ListingFilterOption,
        ListingSortMenuButton,
        ListingSortOption;
export '../widgets/glow_shimmer.dart' show ListingSkeletonVariant;
export '../widgets/scroll_to_top_scope.dart';

/// Uniform top-of-screen container for filter chip strips (e.g. Pools
/// category filters, Forum categories, status filters) placed directly under
/// the `AppBar` so bottom docks stay focused on search, pager, and actions.
///
/// Registers a route-scoped `Ctrl+F` (`Cmd+F` on macOS) keyboard shortcut to
/// move focus directly into the first focusable filter chip or control.
class ListingTopFilterBar extends StatefulWidget {
  const ListingTopFilterBar({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(12, 4, 12, 8),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  State<ListingTopFilterBar> createState() => _ListingTopFilterBarState();
}

class _ListingTopFilterBarState extends State<ListingTopFilterBar> {
  late final FocusNode _containerFocusNode = FocusNode(
    debugLabel: 'ListingTopFilterBar',
    canRequestFocus: false,
    skipTraversal: true,
  );

  @override
  void dispose() {
    _containerFocusNode.dispose();
    super.dispose();
  }

  bool _handleKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final platform = Theme.of(context).platform;
    final keyboard = HardwareKeyboard.instance;
    if (!isPrimaryModifierPressed(platform) ||
        keyboard.isShiftPressed ||
        keyboard.isAltPressed ||
        event.logicalKey != LogicalKeyboardKey.keyF) {
      return false;
    }

    final scaffold = Scaffold.maybeOf(context);
    if (scaffold != null &&
        (scaffold.isDrawerOpen || scaffold.isEndDrawerOpen)) {
      return false;
    }

    for (final node in _containerFocusNode.traversalDescendants) {
      if (node.canRequestFocus && !node.skipTraversal) {
        node.requestFocus();
        return true;
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return AppRouteShortcutListener(
      onKeyEvent: _handleKeyEvent,
      child: Focus(
        focusNode: _containerFocusNode,
        canRequestFocus: false,
        skipTraversal: true,
        child: Padding(padding: widget.padding, child: widget.child),
      ),
    );
  }
}

/// Recommended bottom list padding for scrollable views using
/// [ListingBottomSearchDock] with a pager/create row and optional filter strip
/// so the final item scrolls cleanly above the floating bottom chrome.
const double kListingBottomSearchDockPadding = 174;

/// Recommended bottom list padding for scrollable views using
/// [ListingFloatingBottomActions] so the final item scrolls cleanly above the
/// floating pager and bottom-right action pills.
const double kListingBottomActionsPadding = 112;

/// Computes recommended bottom padding for a `ListView` / `CustomScrollView`
/// layered beneath a floating [ListingBottomSearchDock] or
/// [ListingFloatingBottomActions].
double listingBottomDockClearance({
  bool hasSearchBar = true,
  bool hasTopRow = true,
  bool hasFilterStrip = false,
  double bottomInset = 0.0,
  double textScale = 1.0,
}) {
  final scaleAllowance = 1.0 + (math.max(1.0, textScale) - 1.0) * 0.35;
  var clearance = 24.0;
  if (hasSearchBar) clearance += 66.0 * scaleAllowance;
  if (hasTopRow) clearance += 52.0 * scaleAllowance;
  if (hasFilterStrip) clearance += 48.0 * scaleAllowance;
  return clearance + math.max(0.0, bottomInset);
}

/// Computes [listingBottomDockClearance] including the current
/// `MediaQuery.paddingOf(context).bottom` inset and text scale so scrollable
/// content clears floating bottom docks on gesture-navigation viewports.
double listingBottomDockClearanceFor(
  BuildContext context, {
  bool hasSearchBar = true,
  bool hasTopRow = true,
  bool hasFilterStrip = false,
}) {
  final textScale = MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
  final viewportWidth = MediaQuery.sizeOf(context).width;
  final availableWidth =
      viewportWidth - MediaQuery.paddingOf(context).horizontal - 24.0;
  final narrowSplitExtra =
      (hasSearchBar && viewportWidth > 0 && availableWidth < 340.0)
      ? 48.0
      : 0.0;
  return listingBottomDockClearance(
        hasSearchBar: hasSearchBar,
        hasTopRow: hasTopRow,
        hasFilterStrip: hasFilterStrip,
        bottomInset: MediaQuery.paddingOf(context).bottom,
        textScale: textScale,
      ) +
      narrowSplitExtra;
}

/// Shared swipeable and tappable Material 3 Expressive `[ ‹ Page N › ]`
/// pagination pill used across all native listing screens.
///
/// A thin wrapper around [AppPagerPill] (the shared template also used by
/// `SearchScreen`) that adds the **Jump to page** dialog when [onJumpToPage] is
/// provided.
class ListingPagerBar extends StatefulWidget {
  const ListingPagerBar({
    super.key,
    required this.page,
    required this.canGoPrevious,
    required this.canGoNext,
    required this.onPrevious,
    required this.onNext,
    this.isLoading = false,
    this.onJumpToPage,
    this.maxPage = 750,
    this.floating = true,
  });

  final int page;
  final bool canGoPrevious;
  final bool canGoNext;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final bool isLoading;
  final void Function(int page)? onJumpToPage;
  final int maxPage;
  final bool floating;

  @override
  State<ListingPagerBar> createState() => _ListingPagerBarState();
}

Future<void> _openListingJumpToPageDialog({
  required BuildContext context,
  required int currentPage,
  required int maxPage,
  required void Function(int page) onJumpToPage,
}) async {
  final targetPage = await showDialog<int>(
    context: context,
    builder: (_) =>
        _ListingJumpToPageDialog(currentPage: currentPage, maxPage: maxPage),
  );
  if (!context.mounted || targetPage == null) return;
  onJumpToPage(targetPage);
}

class _ListingPagerBarState extends State<ListingPagerBar> {
  AppHorizontalSwipeController? _swipeController;
  VoidCallback? _unregisterSwipe;
  bool _routeIsCurrent = true;

  bool _isStandalonePagerSwipeActive() {
    if (!mounted || !_routeIsCurrent) return false;
    return widget.canGoPrevious || widget.canGoNext;
  }

  bool _handleStandalonePagerSwipeStep(int delta) {
    if (!mounted || !_routeIsCurrent) return false;
    if (delta > 0) {
      if (!widget.canGoNext) return false;
      widget.onNext();
      if (!shouldShowPageSwitcher(context)) {
        showTransientPageIndicator(context, widget.page + 1);
      }
      return true;
    }
    if (delta < 0) {
      if (!widget.canGoPrevious) return false;
      widget.onPrevious();
      if (!shouldShowPageSwitcher(context)) {
        showTransientPageIndicator(context, math.max(1, widget.page - 1));
      }
      return true;
    }
    return false;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeIsCurrent = ModalRoute.isCurrentOf(context) ?? true;
    final shouldRegisterStandalone = !shouldShowPageSwitcher(context);
    final nextController = shouldRegisterStandalone
        ? AppHorizontalSwipeScope.maybeOf(context)
        : null;
    if (!identical(nextController, _swipeController)) {
      _unregisterSwipe?.call();
      _unregisterSwipe = null;
      _swipeController = nextController;
      if (nextController != null) {
        _unregisterSwipe = nextController.register(
          AppHorizontalSwipeHandler(
            priority: AppHorizontalSwipePriority.pager,
            isActive: _isStandalonePagerSwipeActive,
            onStep: _handleStandalonePagerSwipeStep,
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    _unregisterSwipe?.call();
    _unregisterSwipe = null;
    _swipeController = null;
    super.dispose();
  }

  Future<void> _openJumpDialog() async {
    final onJump = widget.onJumpToPage;
    if (onJump == null || widget.isLoading) return;
    await _openListingJumpToPageDialog(
      context: context,
      currentPage: widget.page,
      maxPage: widget.maxPage,
      onJumpToPage: onJump,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!shouldShowPageSwitcher(context)) {
      return const SizedBox.shrink();
    }
    final colors = Theme.of(context).colorScheme;
    final canJump = widget.onJumpToPage != null && !widget.isLoading;

    final pill = AppPagerPill(
      key: const ValueKey('listing_pager_pill'),
      prevKey: const ValueKey('listing_pager_prev'),
      nextKey: const ValueKey('listing_pager_next'),
      indicatorKey: const ValueKey('listing_pager_indicator'),
      page: widget.page,
      canGoPrevious: widget.canGoPrevious,
      canGoNext: widget.canGoNext,
      onPrevious: widget.onPrevious,
      onNext: widget.onNext,
      onTapPage: canJump ? _openJumpDialog : null,
      floating: widget.floating,
    );

    if (!widget.floating) {
      return SafeArea(
        top: false,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            border: Border(
              top: BorderSide(
                color: colors.outlineVariant.withValues(alpha: 0.4),
              ),
            ),
          ),
          child: Center(child: pill),
        ),
      );
    }

    return Align(
      alignment: Alignment.center,
      widthFactor: 1,
      heightFactor: 1,
      child: pill,
    );
  }
}

class _ListingJumpToPageDialog extends StatefulWidget {
  const _ListingJumpToPageDialog({
    required this.currentPage,
    required this.maxPage,
  });

  final int currentPage;
  final int maxPage;

  @override
  State<_ListingJumpToPageDialog> createState() =>
      _ListingJumpToPageDialogState();
}

class _ListingJumpToPageDialogState extends State<_ListingJumpToPageDialog> {
  late final TextEditingController _controller;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: '${widget.currentPage}');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final parsed = int.tryParse(_controller.text.trim());
    if (parsed == null || parsed < 1 || parsed > widget.maxPage) {
      setState(() {
        _errorText = 'Enter a page between 1 and ${widget.maxPage}.';
      });
      return;
    }
    Navigator.of(context).pop(parsed);
  }

  @override
  Widget build(BuildContext context) {
    return ExpressiveDialog(
      icon: Icons.pages_rounded,
      title: 'Jump to page',
      content: SingleChildScrollView(
        child: TextField(
          key: const ValueKey('listing_jump_to_page_input'),
          controller: _controller,
          autofocus: true,
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.go,
          onSubmitted: (_) => _submit(),
          decoration: InputDecoration(
            labelText: 'Page number (1–${widget.maxPage})',
            errorText: _errorText,
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('listing_jump_to_page_confirm'),
          onPressed: _submit,
          child: const Text('Go'),
        ),
      ],
    );
  }
}

/// Uniform Material You `ControlPointIcon` (`Icons.control_point_rounded`)
/// create button placed inside the [AppActionPill] above the search bar of
/// [ListingBottomSearchDock] (rightmost), or inside
/// [ListingFloatingBottomActions]'s floating pill.
class ListingCreateButton extends StatelessWidget {
  const ListingCreateButton({
    super.key,
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: AppShortcutCatalog.tooltipWithShortcut(
        label,
        'Ctrl+N',
        platform: Theme.of(context).platform,
      ),
      onPressed: onPressed,
      icon: const Icon(Icons.control_point_rounded),
    );
  }
}

Widget _unwrapActionDecorator(Widget widget) {
  var current = widget;
  while (true) {
    if (current is Tooltip && current.child != null) {
      current = current.child!;
    } else if (current is KeyedSubtree) {
      current = current.child;
    } else if (current is Padding && current.child != null) {
      current = current.child!;
    } else if (current is Align && current.child != null) {
      current = current.child!;
    } else {
      return current;
    }
  }
}

bool _isRefreshAction(Widget action) {
  final inner = _unwrapActionDecorator(action);
  if (inner is IconButton) {
    final tooltip = inner.tooltip?.toLowerCase() ?? '';
    if (tooltip.contains('refresh')) return true;
    final icon = inner.icon;
    if (icon is Icon &&
        (icon.icon == Icons.refresh ||
            icon.icon == Icons.refresh_rounded ||
            icon.icon == Icons.refresh_outlined)) {
      return true;
    }
  }
  return false;
}

VoidCallback? _extractRefreshCallback(List<Widget> actions) {
  for (final action in actions) {
    if (!_isRefreshAction(action)) continue;
    final inner = _unwrapActionDecorator(action);
    if (inner is IconButton) {
      return inner.onPressed;
    }
  }
  return null;
}

VoidCallback? _extractCreateCallback(Widget? createButton) {
  if (createButton == null) return null;
  final inner = _unwrapActionDecorator(createButton);
  if (inner is ListingCreateButton) return inner.onPressed;
  if (inner is IconButton) return inner.onPressed;
  return null;
}

class _ListingPagerCallbacks {
  const _ListingPagerCallbacks({
    required this.page,
    required this.canGoPrevious,
    required this.canGoNext,
    required this.onPrevious,
    required this.onNext,
    this.onJump,
  });

  final int page;
  final bool canGoPrevious;
  final bool canGoNext;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback? onJump;
}

_ListingPagerCallbacks? _extractPagerCallbacks(
  BuildContext context,
  Widget? pager,
) {
  if (pager == null) return null;
  final inner = _unwrapActionDecorator(pager);
  if (inner is ListingPagerBar) {
    final onJump = inner.onJumpToPage;
    return _ListingPagerCallbacks(
      page: inner.page,
      canGoPrevious: inner.canGoPrevious,
      canGoNext: inner.canGoNext,
      onPrevious: inner.onPrevious,
      onNext: inner.onNext,
      onJump: (onJump != null && !inner.isLoading)
          ? () => unawaited(
              _openListingJumpToPageDialog(
                context: context,
                currentPage: inner.page,
                maxPage: inner.maxPage,
                onJumpToPage: onJump,
              ),
            )
          : null,
    );
  }
  if (inner is AppPagerPill) {
    return _ListingPagerCallbacks(
      page: inner.page,
      canGoPrevious: inner.canGoPrevious,
      canGoNext: inner.canGoNext,
      onPrevious: inner.onPrevious,
      onNext: inner.onNext,
      onJump: inner.onTapPage,
    );
  }
  return null;
}

void _toggleDrawerForContext(BuildContext context) {
  FocusManager.instance.primaryFocus?.unfocus();
  final scaffold = Scaffold.maybeOf(context);
  if (scaffold != null && (scaffold.isDrawerOpen || scaffold.isEndDrawerOpen)) {
    Navigator.of(context).maybePop();
    return;
  }
  final openDrawer = AppDrawerOpenerScope.maybeOf(context);
  if (openDrawer != null) {
    openDrawer();
    return;
  }
  if (scaffold != null && scaffold.hasEndDrawer) {
    scaffold.openEndDrawer();
  } else if (scaffold != null && scaffold.hasDrawer) {
    scaffold.openDrawer();
  } else {
    AppRootDrawerOpener.openFrom(context);
  }
}

AppSectionId? _sectionForQuickJumpKey(LogicalKeyboardKey key) {
  final digit = switch (key) {
    LogicalKeyboardKey.digit1 => 1,
    LogicalKeyboardKey.digit2 => 2,
    LogicalKeyboardKey.digit3 => 3,
    LogicalKeyboardKey.digit4 => 4,
    LogicalKeyboardKey.digit5 => 5,
    LogicalKeyboardKey.digit6 => 6,
    LogicalKeyboardKey.digit7 => 7,
    LogicalKeyboardKey.digit8 => 8,
    LogicalKeyboardKey.digit9 => 9,
    _ => null,
  };
  if (digit == null) return null;
  return AppShortcutCatalog.quickJumpDigitSections[digit];
}

bool _handleListingChromeKeyEvent({
  required BuildContext context,
  required KeyEvent event,
  required List<Widget> allActions,
  Widget? pager,
  Widget? createButton,
  TextEditingController? searchController,
  FocusNode? searchFocusNode,
  VoidCallback? onClearSearch,
}) {
  if (event is! KeyDownEvent) return false;

  final platform = Theme.of(context).platform;
  final keyboard = HardwareKeyboard.instance;
  final primaryMod = isPrimaryModifierPressed(platform);
  final shift = keyboard.isShiftPressed;
  final alt = keyboard.isAltPressed;
  final control = keyboard.isControlPressed;
  final meta = keyboard.isMetaPressed;
  final key = event.logicalKey;

  // Esc unfocuses the listing search bar first when it owns focus.
  if (key == LogicalKeyboardKey.escape && !control && !meta && !alt && !shift) {
    if (searchFocusNode != null && searchFocusNode.hasFocus) {
      searchFocusNode.unfocus();
      return true;
    }
    return false;
  }

  // Ctrl+B / Cmd+B toggles the Navigation Drawer (even while open).
  if (primaryMod && !shift && !alt && key == LogicalKeyboardKey.keyB) {
    _toggleDrawerForContext(context);
    return true;
  }

  final scaffold = Scaffold.maybeOf(context);
  if (scaffold != null && (scaffold.isDrawerOpen || scaffold.isEndDrawerOpen)) {
    return false;
  }

  final editableFocused = isEditableTextFocused();
  final paletteScope = AppCommandPaletteScope.maybeOf(context);

  // Search-bar shortcuts (only when a search bar is active).
  if (searchController != null && searchFocusNode != null) {
    // Ctrl+L / Cmd+L: focus search bar and select all text.
    if (primaryMod && !shift && !alt && key == LogicalKeyboardKey.keyL) {
      searchFocusNode.requestFocus();
      searchController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: searchController.text.length,
      );
      return true;
    }

    // Ctrl+Shift+X / Cmd+Shift+X: clear entire search query
    // (preserves standard Ctrl+Backspace delete-previous-word).
    if (primaryMod && shift && !alt && key == LogicalKeyboardKey.keyX) {
      if (searchController.text.isNotEmpty) {
        onClearSearch?.call();
      }
      return true;
    }
  }

  // Ctrl+R / Cmd+R or F5: refresh listing.
  final isRefreshKey =
      (primaryMod && !shift && !alt && key == LogicalKeyboardKey.keyR) ||
      (!control && !meta && !alt && !shift && key == LogicalKeyboardKey.f5);
  if (isRefreshKey) {
    final onRefresh = _extractRefreshCallback(allActions);
    if (onRefresh != null) {
      onRefresh();
      return true;
    }
    return false;
  }

  // Ctrl+N / Cmd+N: create item.
  if (primaryMod && !shift && !alt && key == LogicalKeyboardKey.keyN) {
    final onCreate = _extractCreateCallback(createButton);
    if (onCreate != null) {
      onCreate();
      return true;
    }
    return false;
  }

  // Pager shortcuts: Ctrl+G (jump), PageUp/Alt+Left (prev), PageDown/Alt+Right (next).
  final pagerCallbacks = _extractPagerCallbacks(context, pager);
  if (pagerCallbacks != null) {
    if (primaryMod && !shift && !alt && key == LogicalKeyboardKey.keyG) {
      final onJump = pagerCallbacks.onJump;
      if (onJump != null) {
        onJump();
        return true;
      }
      return false;
    }
    final isPrevPage =
        (!editableFocused &&
            !control &&
            !meta &&
            !alt &&
            !shift &&
            key == LogicalKeyboardKey.pageUp) ||
        (!editableFocused &&
            primaryMod &&
            !shift &&
            !alt &&
            key == LogicalKeyboardKey.arrowLeft) ||
        (alt &&
            !control &&
            !meta &&
            !shift &&
            key == LogicalKeyboardKey.arrowLeft);
    if (isPrevPage) {
      if (pagerCallbacks.canGoPrevious) {
        pagerCallbacks.onPrevious();
      }
      return true;
    }
    final isNextPage =
        (!editableFocused &&
            !control &&
            !meta &&
            !alt &&
            !shift &&
            key == LogicalKeyboardKey.pageDown) ||
        (!editableFocused &&
            primaryMod &&
            !shift &&
            !alt &&
            key == LogicalKeyboardKey.arrowRight) ||
        (alt &&
            !control &&
            !meta &&
            !shift &&
            key == LogicalKeyboardKey.arrowRight);
    if (isNextPage) {
      if (pagerCallbacks.canGoNext) {
        pagerCallbacks.onNext();
      }
      return true;
    }
  }

  // Global navigation delegation via AppCommandPaletteScope.
  if (primaryMod && !shift && !alt && key == LogicalKeyboardKey.arrowUp) {
    if (paletteScope?.onStepSection != null) {
      paletteScope!.onStepSection!(-1);
      return true;
    }
    return false;
  }
  if (primaryMod && !shift && !alt && key == LogicalKeyboardKey.arrowDown) {
    if (paletteScope?.onStepSection != null) {
      paletteScope!.onStepSection!(1);
      return true;
    }
    return false;
  }
  if (primaryMod && !shift && !alt && key == LogicalKeyboardKey.keyK) {
    if (paletteScope != null) {
      paletteScope.onOpenCommandPalette();
      return true;
    }
    return false;
  }

  if (primaryMod && !shift && !alt && key == LogicalKeyboardKey.comma) {
    final onOpenSettings = paletteScope?.onOpenSettings;
    if (onOpenSettings != null) {
      onOpenSettings();
      return true;
    }
    return false;
  }

  if (primaryMod && !shift && !alt) {
    final section = _sectionForQuickJumpKey(key);
    final onJumpToSection = paletteScope?.onJumpToSection;
    if (section != null && onJumpToSection != null) {
      onJumpToSection(section);
      return true;
    }
  }

  // Keyboard Shortcuts Guide: F1, Ctrl+/ (Cmd+/), or ? outside text inputs.
  final isF1 =
      !control && !meta && !alt && !shift && key == LogicalKeyboardKey.f1;
  final isCtrlSlash =
      primaryMod && !alt && !shift && key == LogicalKeyboardKey.slash;
  final isQuestion =
      !editableFocused &&
      !control &&
      !meta &&
      !alt &&
      (event.character == '?' ||
          key == LogicalKeyboardKey.question ||
          (shift && key == LogicalKeyboardKey.slash));
  if (isF1 || isCtrlSlash || isQuestion) {
    if (paletteScope != null) {
      paletteScope.onOpenShortcutsGuide();
    } else {
      unawaited(
        showKeyboardShortcutsGuideSheet(context: context, platform: platform),
      );
    }
    return true;
  }

  return false;
}

List<Widget> _mergeCreateButtonIntoActions(
  List<Widget> actions,
  Widget? createButton,
) {
  if (createButton == null) return actions;
  final refreshIndex = actions.indexWhere(_isRefreshAction);
  if (refreshIndex >= 0) {
    return [
      ...actions.sublist(0, refreshIndex),
      createButton,
      ...actions.sublist(refreshIndex),
    ];
  }
  return [...actions, createButton];
}

/// Floating bottom search dock — the shared bottom chrome of every listing,
/// tool and staff screen (see `docs/DESIGN.md` → "Bottom chrome").
///
/// Stacks from top to bottom inside `SafeArea(top: false)`:
/// 1. [AppBottomUtilityRow]: optional [pager] ([ListingPagerBar]) sharing one
///    row with the [AppActionPill] that holds every [trailingActions] button
///    (Sort, Filter, Mark all read, …) plus the optional [createButton]
///    ([ListingCreateButton]). On narrow screens the pill stacks under the
///    pager.
/// 2. Optional [filterStrip] sitting directly above the search bar.
/// 3. Floating M3 [AppBottomSearchBar] (or [batchBar] when multi-selecting)
///    that only holds the leading icon, an automatic Clear button whenever
///    [controller] has text, and the Refresh button (if one is supplied in
///    [trailingActions]).
///
/// Pair scrollable bodies with [kListingBottomSearchDockPadding] or
/// [listingBottomDockClearance] when layered inside a `Stack`.
class ListingBottomSearchDock extends StatefulWidget {
  const ListingBottomSearchDock({
    super.key,
    required this.controller,
    required this.hintText,
    required this.onSubmitted,
    this.onChanged,
    this.onClear,
    this.focusNode,
    this.leading,
    this.trailingActions = const <Widget>[],
    this.filterStrip,
    this.pager,
    this.createButton,
    this.batchBar,
    this.searchBarKey,
    this.floating = true,
    this.showClearButton = true,
  });

  final TextEditingController controller;
  final String hintText;
  final ValueChanged<String> onSubmitted;
  final ValueChanged<String>? onChanged;

  /// Optional custom handler invoked after clearing [controller]. When omitted,
  /// clearing calls `onChanged?.call('')` and `onSubmitted('')`.
  final VoidCallback? onClear;

  final FocusNode? focusNode;
  final Widget? leading;
  final List<Widget> trailingActions;
  final Widget? filterStrip;
  final Widget? pager;
  final Widget? createButton;

  /// When non-null, replaces the [SearchBar] (e.g. during DMails multi-select).
  final Widget? batchBar;

  final Key? searchBarKey;
  final bool floating;
  final bool showClearButton;

  @override
  State<ListingBottomSearchDock> createState() =>
      _ListingBottomSearchDockState();
}

class _ListingBottomSearchDockState extends State<ListingBottomSearchDock> {
  FocusNode? _ownedFocusNode;
  AppHorizontalSwipeController? _swipeController;
  VoidCallback? _unregisterSwipe;
  bool _routeIsCurrent = true;

  FocusNode get _effectiveFocusNode {
    if (widget.focusNode != null) return widget.focusNode!;
    return _ownedFocusNode ??= FocusNode(
      debugLabel: 'ListingBottomSearchDockSearch',
    );
  }

  bool _isPagerSwipeActive() {
    if (!mounted || !_routeIsCurrent) return false;
    final pagerCallbacks = _extractPagerCallbacks(context, widget.pager);
    return pagerCallbacks != null &&
        (pagerCallbacks.canGoPrevious || pagerCallbacks.canGoNext);
  }

  bool _handlePagerSwipeStep(int delta) {
    if (!mounted || !_routeIsCurrent) return false;
    final pagerCallbacks = _extractPagerCallbacks(context, widget.pager);
    if (pagerCallbacks == null) return false;
    if (delta > 0) {
      if (!pagerCallbacks.canGoNext) return false;
      pagerCallbacks.onNext();
      if (!shouldShowPageSwitcher(context)) {
        showTransientPageIndicator(context, pagerCallbacks.page + 1);
      }
      return true;
    }
    if (delta < 0) {
      if (!pagerCallbacks.canGoPrevious) return false;
      pagerCallbacks.onPrevious();
      if (!shouldShowPageSwitcher(context)) {
        showTransientPageIndicator(
          context,
          math.max(1, pagerCallbacks.page - 1),
        );
      }
      return true;
    }
    return false;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeIsCurrent = ModalRoute.isCurrentOf(context) ?? true;
    final nextController = AppHorizontalSwipeScope.maybeOf(context);
    if (!identical(nextController, _swipeController)) {
      _unregisterSwipe?.call();
      _unregisterSwipe = null;
      _swipeController = nextController;
      if (nextController != null) {
        _unregisterSwipe = nextController.register(
          AppHorizontalSwipeHandler(
            priority: AppHorizontalSwipePriority.pager,
            isActive: _isPagerSwipeActive,
            onStep: _handlePagerSwipeStep,
          ),
        );
      }
    }
  }

  @override
  void didUpdateWidget(covariant ListingBottomSearchDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode == null && widget.focusNode != null) {
      _ownedFocusNode?.dispose();
      _ownedFocusNode = null;
    }
  }

  @override
  void dispose() {
    _unregisterSwipe?.call();
    _unregisterSwipe = null;
    _swipeController = null;
    _ownedFocusNode?.dispose();
    _ownedFocusNode = null;
    super.dispose();
  }

  void _clearSearchQuery() {
    widget.controller.clear();
    if (widget.onClear != null) {
      widget.onClear!();
    } else {
      widget.onChanged?.call('');
      widget.onSubmitted('');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final focusNode = _effectiveFocusNode;
    final mergedActions = _mergeCreateButtonIntoActions(
      widget.trailingActions,
      widget.createButton,
    );
    // Every action (including Clear when non-empty, with Refresh at the far
    // right) lives in the horizontal action pill above the search bar.
    // Inside the search bar: only Hamburger Menu (leading) and Send (trailing).
    final refreshActions = mergedActions.where(_isRefreshAction).toList();
    final nonRefreshActions = mergedActions
        .where((action) => !_isRefreshAction(action))
        .toList();

    final content = ValueListenableBuilder<TextEditingValue>(
      valueListenable: widget.controller,
      builder: (context, value, _) {
        final clearButton = (widget.showClearButton && value.text.isNotEmpty)
            ? AppSearchBarClearButton(
                key: const ValueKey('listing_search_clear_button'),
                onPressed: _clearSearchQuery,
              )
            : null;
        final aboveActions = <Widget>[
          ...nonRefreshActions,
          ?clearButton,
          ...refreshActions,
        ];
        final actionsPill = widget.batchBar == null && aboveActions.isNotEmpty
            ? AppActionPill(
                key: const ValueKey('listing_search_actions_pill'),
                floating: widget.floating,
                actions: aboveActions,
              )
            : null;

        final visiblePager = shouldShowPageSwitcher(context)
            ? widget.pager
            : null;
        final hasTopRow = visiblePager != null || actionsPill != null;

        final effectiveLeading =
            widget.leading ??
            IconButton(
              key: const ValueKey('listing_search_menu_button'),
              tooltip: AppShortcutCatalog.tooltipWithShortcut(
                'Open navigation menu',
                'Ctrl+B',
                platform: theme.platform,
              ),
              onPressed: () => _toggleDrawerForContext(context),
              icon: const Icon(Icons.menu),
            );

        final submitButton = AppSearchBarSubmitButton(
          key: const ValueKey('listing_search_submit_button'),
          onPressed: () {
            focusNode.unfocus();
            widget.onSubmitted(widget.controller.text);
          },
        );

        final leftHandedMode = AppLeftHandedModeScope.of(context);
        final barLeading = leftHandedMode ? submitButton : effectiveLeading;
        final barTrailing = <Widget>[
          leftHandedMode ? effectiveLeading : submitButton,
        ];

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (hasTopRow) ...[
              AppBottomUtilityRow(pager: visiblePager, trailing: actionsPill),
              const SizedBox(height: kBottomChromeGap),
            ],
            if (widget.filterStrip != null) ...[
              widget.filterStrip!,
              const SizedBox(height: kBottomChromeGap),
            ],
            if (widget.batchBar != null)
              widget.batchBar!
            else
              AppBottomSearchBar(
                searchBarKey:
                    widget.searchBarKey ??
                    const ValueKey('listing_bottom_search_bar'),
                controller: widget.controller,
                focusNode: focusNode,
                hintText: widget.hintText,
                onChanged: widget.onChanged,
                onSubmitted: widget.onSubmitted,
                floating: widget.floating,
                leading: barLeading,
                trailing: barTrailing,
              ),
          ],
        );
      },
    );

    final constrainedContent = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: kBottomChromeMaxWidth),
        child: content,
      ),
    );

    final Widget dockWidget;
    if (!widget.floating) {
      dockWidget = Material(
        color: colors.surfaceContainerLow,
        child: SafeArea(
          top: false,
          child: Container(
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(
                  color: colors.outlineVariant.withValues(alpha: 0.4),
                ),
              ),
            ),
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            child: constrainedContent,
          ),
        ),
      );
    } else {
      dockWidget = Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                key: const ValueKey('listing_bottom_dock_scrim'),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      colors.surface.withValues(alpha: 0.0),
                      colors.surface.withValues(alpha: 0.92),
                    ],
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
              child: constrainedContent,
            ),
          ),
        ],
      );
    }

    return AppRouteShortcutListener(
      onKeyEvent: (event) => _handleListingChromeKeyEvent(
        context: context,
        event: event,
        allActions: mergedActions,
        pager: widget.pager,
        createButton: widget.createButton,
        searchController: widget.batchBar == null ? widget.controller : null,
        searchFocusNode: widget.batchBar == null ? focusNode : null,
        onClearSearch: _clearSearchQuery,
      ),
      child: AppTypeToSearchScope(
        controller: widget.controller,
        focusNode: focusNode,
        onChanged: widget.onChanged,
        enabled: widget.batchBar == null,
        child: dockWidget,
      ),
    );
  }
}

/// Whether searchless [ListingFloatingBottomActions] should dock at the
/// top-right instead of the bottom-right.
///
/// On desktop platforms (`Linux`, `Windows`, `macOS`), menus without a bottom
/// search bar place their floating action pill in the top-right corner rather
/// than floating over the bottom edge.
bool shouldDockFloatingActionsTopRight(BuildContext context) =>
    isDesktopPlatform(Theme.of(context).platform);

/// Floating action cluster & pager bar for screens without a bottom search bar
/// (e.g. `Post Changes`, `Tickets`, `My Uploads`, `Site Stats`, `Mascots`,
/// `Popular Archive`, `DB Exports`, and searchless Staff queues).
///
/// Renders at the bottom-right on mobile and docks to the top-right on desktop
/// (`shouldDockFloatingActionsTopRight`).
///
/// Uses the same [AppBottomUtilityRow] / [AppActionPill] templates as
/// [ListingBottomSearchDock] so pills are identical in height everywhere.
///
/// Pair scrollable bodies with [kListingBottomActionsPadding] or
/// [listingBottomDockClearance] when layered inside a `Stack`.
class ListingFloatingBottomActions extends StatefulWidget {
  const ListingFloatingBottomActions({
    super.key,
    this.pager,
    this.actions = const <Widget>[],
    this.createButton,
    this.filterStrip,
    this.floating = true,
  });

  final Widget? pager;
  final List<Widget> actions;
  final Widget? createButton;
  final Widget? filterStrip;
  final bool floating;

  @override
  State<ListingFloatingBottomActions> createState() =>
      _ListingFloatingBottomActionsState();
}

class _ListingFloatingBottomActionsState
    extends State<ListingFloatingBottomActions> {
  AppHorizontalSwipeController? _swipeController;
  VoidCallback? _unregisterSwipe;
  bool _routeIsCurrent = true;

  bool _isPagerSwipeActive() {
    if (!mounted || !_routeIsCurrent) return false;
    final pagerCallbacks = _extractPagerCallbacks(context, widget.pager);
    return pagerCallbacks != null &&
        (pagerCallbacks.canGoPrevious || pagerCallbacks.canGoNext);
  }

  bool _handlePagerSwipeStep(int delta) {
    if (!mounted || !_routeIsCurrent) return false;
    final pagerCallbacks = _extractPagerCallbacks(context, widget.pager);
    if (pagerCallbacks == null) return false;
    if (delta > 0) {
      if (!pagerCallbacks.canGoNext) return false;
      pagerCallbacks.onNext();
      if (!shouldShowPageSwitcher(context)) {
        showTransientPageIndicator(context, pagerCallbacks.page + 1);
      }
      return true;
    }
    if (delta < 0) {
      if (!pagerCallbacks.canGoPrevious) return false;
      pagerCallbacks.onPrevious();
      if (!shouldShowPageSwitcher(context)) {
        showTransientPageIndicator(
          context,
          math.max(1, pagerCallbacks.page - 1),
        );
      }
      return true;
    }
    return false;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeIsCurrent = ModalRoute.isCurrentOf(context) ?? true;
    final nextController = AppHorizontalSwipeScope.maybeOf(context);
    if (!identical(nextController, _swipeController)) {
      _unregisterSwipe?.call();
      _unregisterSwipe = null;
      _swipeController = nextController;
      if (nextController != null) {
        _unregisterSwipe = nextController.register(
          AppHorizontalSwipeHandler(
            priority: AppHorizontalSwipePriority.pager,
            isActive: _isPagerSwipeActive,
            onStep: _handlePagerSwipeStep,
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    _unregisterSwipe?.call();
    _unregisterSwipe = null;
    _swipeController = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rawMergedActions = _mergeCreateButtonIntoActions(
      widget.actions,
      widget.createButton,
    );
    final mergedActions = <Widget>[
      ...rawMergedActions.where((action) => !_isRefreshAction(action)),
      ...rawMergedActions.where(_isRefreshAction),
    ];
    final visiblePager = shouldShowPageSwitcher(context) ? widget.pager : null;
    final hasActions = mergedActions.isNotEmpty;
    final hasBottomRow = visiblePager != null || hasActions;

    final Widget body;
    if (!hasBottomRow && widget.filterStrip == null) {
      body = const SizedBox.shrink();
    } else {
      final colors = Theme.of(context).colorScheme;

      final Widget? trailingCluster = hasActions
          ? AppActionPill(
              key: const ValueKey('listing_floating_actions_pill'),
              floating: widget.floating,
              actions: mergedActions,
            )
          : null;

      final content = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.filterStrip != null) ...[
            widget.filterStrip!,
            if (hasBottomRow) const SizedBox(height: kBottomChromeGap),
          ],
          if (hasBottomRow)
            AppBottomUtilityRow(pager: visiblePager, trailing: trailingCluster),
        ],
      );

      final constrainedContent = Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kBottomChromeMaxWidth),
          child: content,
        ),
      );

      final dockTopRight =
          widget.floating &&
          widget.filterStrip == null &&
          shouldDockFloatingActionsTopRight(context);

      if (!widget.floating) {
        body = Material(
          color: colors.surfaceContainerLow,
          child: SafeArea(
            top: false,
            child: Container(
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(
                    color: colors.outlineVariant.withValues(alpha: 0.4),
                  ),
                ),
              ),
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              child: constrainedContent,
            ),
          ),
        );
      } else if (dockTopRight) {
        body = SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Align(
              alignment: Alignment.topRight,
              widthFactor: 1.0,
              heightFactor: 1.0,
              child: trailingCluster ?? const SizedBox.shrink(),
            ),
          ),
        );
      } else {
        body = Stack(
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  key: const ValueKey('listing_floating_actions_scrim'),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        colors.surface.withValues(alpha: 0.0),
                        colors.surface.withValues(alpha: 0.92),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
                child: constrainedContent,
              ),
            ),
          ],
        );
      }
    }

    return AppRouteShortcutListener(
      onKeyEvent: (event) => _handleListingChromeKeyEvent(
        context: context,
        event: event,
        allActions: mergedActions,
        pager: widget.pager,
        createButton: widget.createButton,
      ),
      child: body,
    );
  }
}

/// Shared sign-in-required card for authenticated listings (`Saved Searches`,
/// `DMails`) that reacts live when the user signs in via [AccountRepository].
class ListingSignInGate extends StatelessWidget {
  const ListingSignInGate({
    super.key,
    required this.accountRepository,
    required this.sectionTitle,
    required this.description,
    this.onOpenAccountSwitcher,
    required this.signedInChild,
  });

  final AccountRepository accountRepository;
  final String sectionTitle;
  final String description;
  final VoidCallback? onOpenAccountSwitcher;
  final Widget signedInChild;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: accountRepository,
      builder: (context, _) {
        final isSignedIn =
            accountRepository.activeAccount?.isAnonymous == false;
        if (isSignedIn) return signedInChild;

        final theme = Theme.of(context);
        final colors = theme.colorScheme;
        return Center(
          child: AppScrollToTopBuilder(
            builder: (context, scrollController) => SingleChildScrollView(
              controller: scrollController,
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Card(
                  elevation: 0,
                  color: colors.surfaceContainerLow,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Material(
                          color: colors.primaryContainer,
                          shape: MaterialShapeBorder(
                            shape: MaterialShapes.clover4Leaf,
                            side: amoledHairlineBorderSide(context),
                          ),
                          child: SizedBox(
                            width: 56,
                            height: 56,
                            child: Icon(
                              Icons.lock_outline_rounded,
                              size: 28,
                              color: colors.onPrimaryContainer,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Sign in for $sectionTitle',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          description,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        if (onOpenAccountSwitcher != null) ...[
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            key: const ValueKey(
                              'listing_switch_account_button',
                            ),
                            onPressed: onOpenAccountSwitcher,
                            icon: const Icon(Icons.switch_account_rounded),
                            label: const Text('Switch account'),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Shared loading / error / empty state helper for listing bodies.
///
/// Opens immediately with a realistic glowing skeleton
/// ([ExpressiveListingSkeleton] / [ExpressiveGridSkeleton]) while initial data
/// loads instead of a blocking centered spinner, and applies a smooth
/// directional slide + fade transition ([DirectionalPageTransitionSwitcher])
/// whenever [page] changes.
class ListingStateBody extends StatelessWidget {
  const ListingStateBody({
    super.key,
    required this.isLoading,
    required this.isEmpty,
    required this.error,
    required this.emptyLabel,
    required this.onRetry,
    required this.child,
    this.emptyIcon = Icons.inbox_outlined,
    this.emptySubtitle,
    this.emptyAction,
    this.errorIcon = Icons.cloud_off_outlined,
    this.retryLabel = 'Retry',
    this.skeletonVariant = ListingSkeletonVariant.cards,
    this.loadingSkeleton,
    this.page,
    this.pageScopeKey,
  });

  final bool isLoading;
  final bool isEmpty;
  final String? error;
  final String emptyLabel;
  final VoidCallback onRetry;
  final Widget child;
  final IconData emptyIcon;
  final String? emptySubtitle;
  final Widget? emptyAction;
  final IconData errorIcon;
  final String retryLabel;
  final ListingSkeletonVariant skeletonVariant;
  final Widget? loadingSkeleton;

  /// Optional current page number for directional slide + fade page-switching
  /// animations on paginated listings.
  final int? page;

  /// Optional scope key (e.g. active filter or mode) so changing filters does
  /// not trigger a left/right page slide.
  final Object? pageScopeKey;

  @override
  Widget build(BuildContext context) {
    if (isLoading && isEmpty) {
      return loadingSkeleton ??
          ExpressiveListingSkeleton(variant: skeletonVariant);
    }
    if (error != null && isEmpty) {
      return Center(
        child: AppScrollToTopBuilder(
          builder: (context, scrollController) => SingleChildScrollView(
            controller: scrollController,
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: ExpressiveErrorCard(
                message: error!,
                icon: errorIcon,
                onRetry: onRetry,
                retryLabel: retryLabel,
              ),
            ),
          ),
        ),
      );
    }
    if (isEmpty) {
      return Center(
        child: AppScrollToTopBuilder(
          builder: (context, scrollController) => SingleChildScrollView(
            controller: scrollController,
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: ExpressiveEmptyState(
                icon: emptyIcon,
                title: emptyLabel,
                subtitle: emptySubtitle,
                action: emptyAction,
              ),
            ),
          ),
        ),
      );
    }
    if (page != null) {
      return DirectionalPageTransitionSwitcher(
        key: const ValueKey('listing_page_transition_switcher'),
        pageIndex: page!,
        scopeKey: pageScopeKey,
        child: child,
      );
    }
    return child;
  }
}
