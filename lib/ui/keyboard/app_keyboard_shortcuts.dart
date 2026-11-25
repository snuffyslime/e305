import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/navigation/app_sections.dart';

/// Returns `true` when running on a desktop operating system
/// (`Linux`, `Windows`, or `macOS`).
///
/// Pass [platform] explicitly (for example `Theme.of(context).platform`) in
/// widgets and tests to override [defaultTargetPlatform]. When [platform] is
/// omitted on the web (`kIsWeb`), returns `false`.
bool isDesktopPlatform([TargetPlatform? platform]) {
  if (platform == null && kIsWeb) return false;
  final resolved = platform ?? defaultTargetPlatform;
  return resolved == TargetPlatform.linux ||
      resolved == TargetPlatform.windows ||
      resolved == TargetPlatform.macOS;
}

/// Returns `true` when the platform uses `Cmd` (Meta) as its primary shortcut
/// modifier (`macOS`), and `false` when it uses `Ctrl` (`Linux`, `Windows`,
/// `Android`, `iOS`, etc.).
bool usesMetaPrimaryModifier([TargetPlatform? platform]) {
  final resolved = platform ?? defaultTargetPlatform;
  return resolved == TargetPlatform.macOS;
}

/// Human-readable label for the primary shortcut modifier (`'Cmd'` on macOS,
/// `'Ctrl'` everywhere else).
String primaryModLabel([TargetPlatform? platform]) =>
    usesMetaPrimaryModifier(platform) ? 'Cmd' : 'Ctrl';

/// Builds a platform-aware [SingleActivator] using `Cmd` on macOS and `Ctrl`
/// on Linux, Windows, Android, and other platforms.
SingleActivator primaryActivator(
  LogicalKeyboardKey key, {
  bool shift = false,
  bool alt = false,
  TargetPlatform? platform,
}) {
  final useMeta = usesMetaPrimaryModifier(platform);
  return SingleActivator(
    key,
    control: !useMeta,
    meta: useMeta,
    shift: shift,
    alt: alt,
  );
}

/// Returns `true` when the platform's primary shortcut modifier (`Cmd` on
/// macOS, `Ctrl` elsewhere) is currently held without the opposite modifier.
bool isPrimaryModifierPressed([TargetPlatform? platform]) {
  final keyboard = HardwareKeyboard.instance;
  if (usesMetaPrimaryModifier(platform)) {
    return keyboard.isMetaPressed && !keyboard.isControlPressed;
  }
  return keyboard.isControlPressed && !keyboard.isMetaPressed;
}

/// Returns `true` when Flutter's primary focus currently lives inside an
/// [EditableText] (including [TextField], [TextFormField], and [SearchBar]).
///
/// Single-key shortcuts and type-to-search listeners must check this before
/// acting so they never steal text from active inputs.
bool isEditableTextFocused() {
  final focus = FocusManager.instance.primaryFocus;
  if (focus == null) return false;
  final context = focus.context;
  if (context == null) return false;
  if (context.widget is EditableText) return true;
  return context.findAncestorWidgetOfExactType<EditableText>() != null;
}

final RegExp _typeToSearchAllowedPattern = RegExp(
  r'''^[a-zA-Z0-9_\-:~*/#()"'.+]$''',
);

/// Extracts a printable single character suitable for type-to-search from
/// [event], or returns `null` if the key should not initiate type-to-search.
///
/// Accepts unmodified (or Shift-only) [KeyDownEvent] characters in the e621
/// search alphabet (`a-z`, `A-Z`, `0-9`, `_`, `-`, `:`, `~`, `*`, `/`, `#`,
/// `(`, `)`, `"`, `'`, `.`, `+`). Excludes `Space` (used for grid selection),
/// `?` (opens Keyboard Shortcuts Guide), and any event with `Ctrl`, `Meta`,
/// or `Alt` pressed.
String? extractPrintableTypeToSearchChar(KeyEvent event) {
  if (event is! KeyDownEvent) return null;
  final keyboard = HardwareKeyboard.instance;
  if (keyboard.isControlPressed ||
      keyboard.isMetaPressed ||
      keyboard.isAltPressed) {
    return null;
  }

  final rawChar = event.character;
  if (rawChar != null && rawChar.isNotEmpty) {
    if (rawChar.length != 1) return null;
    if (_typeToSearchAllowedPattern.hasMatch(rawChar)) {
      return rawChar;
    }
    return null;
  }

  // Fallback for synthetic KeyDownEvents in tests where `character` is null.
  final key = event.logicalKey;
  if (key == LogicalKeyboardKey.space || key == LogicalKeyboardKey.question) {
    return null;
  }
  if (key == LogicalKeyboardKey.slash && keyboard.isShiftPressed) {
    return null;
  }

  final label = key.keyLabel;
  if (label.length != 1) return null;

  var candidate = label;
  final code = candidate.codeUnitAt(0);
  final isUpperAscii = code >= 0x41 && code <= 0x5A;
  if (isUpperAscii && !keyboard.isShiftPressed) {
    candidate = candidate.toLowerCase();
  }

  return _typeToSearchAllowedPattern.hasMatch(candidate) ? candidate : null;
}

/// Callback signature for route-scoped [HardwareKeyboard] event handlers.
/// Return `true` to consume the event, or `false` to allow further propagation.
typedef RouteKeyEventHandler = bool Function(KeyEvent event);

/// Attaches a [HardwareKeyboard] listener for the lifetime of this widget and
/// invokes [onKeyEvent] only when [enabled] is `true` and this widget's
/// enclosing [ModalRoute] is currently the top-most active route.
class AppRouteShortcutListener extends StatefulWidget {
  const AppRouteShortcutListener({
    super.key,
    required this.onKeyEvent,
    this.enabled = true,
    required this.child,
  });

  final RouteKeyEventHandler onKeyEvent;
  final bool enabled;
  final Widget child;

  @override
  State<AppRouteShortcutListener> createState() =>
      _AppRouteShortcutListenerState();
}

class _AppRouteShortcutListenerState extends State<AppRouteShortcutListener> {
  bool _isCurrentRoute = true;
  ModalRoute<dynamic>? _modalRoute;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isCurrentRoute = ModalRoute.isCurrentOf(context) ?? true;
    _modalRoute = ModalRoute.of(context);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    super.dispose();
  }

  bool _handleKeyEvent(KeyEvent event) {
    if (!mounted || !widget.enabled) return false;
    if (!_isCurrentRoute) return false;
    final route = _modalRoute;
    if (route != null && !route.isCurrent) return false;
    return widget.onKeyEvent(event);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Enables instant type-to-search on any screen with a search bar.
///
/// When the enclosing route is active, no editable text field has focus, and
/// no enclosing [Scaffold] drawer is open, typing any printable search
/// character focuses [focusNode], appends (or replaces selection with) the
/// character in [controller], invokes [onChanged], and consumes the key event.
class AppTypeToSearchScope extends StatelessWidget {
  const AppTypeToSearchScope({
    super.key,
    required this.controller,
    required this.focusNode,
    this.onChanged,
    this.enabled = true,
    required this.child,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String>? onChanged;
  final bool enabled;
  final Widget child;

  bool _handleKeyEvent(BuildContext context, KeyEvent event) {
    if (!enabled) return false;
    if (focusNode.hasFocus || isEditableTextFocused()) return false;

    final scaffold = Scaffold.maybeOf(context);
    if (scaffold != null &&
        (scaffold.isDrawerOpen || scaffold.isEndDrawerOpen)) {
      return false;
    }

    final char = extractPrintableTypeToSearchChar(event);
    if (char == null) return false;

    focusNode.requestFocus();

    final currentText = controller.text;
    final selection = controller.selection;
    final String nextText;
    final int nextOffset;

    if (selection.isValid &&
        selection.start >= 0 &&
        selection.end <= currentText.length &&
        !selection.isCollapsed) {
      nextText = currentText.replaceRange(selection.start, selection.end, char);
      nextOffset = selection.start + char.length;
    } else {
      nextText = '$currentText$char';
      nextOffset = nextText.length;
    }

    controller.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextOffset),
    );
    onChanged?.call(nextText);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    return AppRouteShortcutListener(
      enabled: enabled,
      onKeyEvent: (event) => _handleKeyEvent(context, event),
      child: child,
    );
  }
}

/// Inherited scope propagating global keyboard command hooks (Command Palette,
/// Keyboard Shortcuts Guide, direct section switching, and Settings) down to
/// shared listing chrome and drawer-hosted screens.
class AppCommandPaletteScope extends InheritedWidget {
  const AppCommandPaletteScope({
    super.key,
    required this.onOpenCommandPalette,
    required this.onOpenShortcutsGuide,
    this.onJumpToSection,
    this.onStepSection,
    this.onOpenSettings,
    required super.child,
  });

  final VoidCallback onOpenCommandPalette;
  final VoidCallback onOpenShortcutsGuide;
  final ValueChanged<AppSectionId>? onJumpToSection;
  final ValueChanged<int>? onStepSection;
  final VoidCallback? onOpenSettings;

  /// Looks up the nearest [AppCommandPaletteScope] without registering a build
  /// dependency, making it safe to invoke from both `build()` and
  /// [HardwareKeyboard] callbacks.
  static AppCommandPaletteScope? maybeOf(BuildContext context) {
    return context.getInheritedWidgetOfExactType<AppCommandPaletteScope>();
  }

  @override
  bool updateShouldNotify(AppCommandPaletteScope oldWidget) =>
      onOpenCommandPalette != oldWidget.onOpenCommandPalette ||
      onOpenShortcutsGuide != oldWidget.onOpenShortcutsGuide ||
      onJumpToSection != oldWidget.onJumpToSection ||
      onStepSection != oldWidget.onStepSection ||
      onOpenSettings != oldWidget.onOpenSettings;
}

/// A single documented keyboard shortcut entry in [AppShortcutCatalog].
class AppShortcutEntry {
  const AppShortcutEntry({
    required this.keys,
    required this.description,
  });

  final List<String> keys;
  final String description;
}

/// A logical group of shortcuts rendered in the Keyboard Shortcuts Guide.
class AppShortcutGroup {
  const AppShortcutGroup({
    required this.title,
    required this.icon,
    required this.entries,
  });

  final String title;
  final IconData icon;
  final List<AppShortcutEntry> entries;
}

/// Single source of truth for all `e305` keyboard shortcuts and desktop
/// tooltip hints, adapting `Ctrl` vs `Cmd` automatically per platform.
class AppShortcutCatalog {
  const AppShortcutCatalog._();

  /// Canonical mapping for `Ctrl+1`..`Ctrl+9` (`Cmd+1`..`Cmd+9` on macOS).
  static const Map<int, AppSectionId> quickJumpDigitSections = {
    1: AppSectionId.search,
    2: AppSectionId.feed,
    3: AppSectionId.hot,
    4: AppSectionId.favorites,
    5: AppSectionId.followedTags,
    6: AppSectionId.history,
    7: AppSectionId.pools,
    8: AppSectionId.sets,
    9: AppSectionId.forums,
  };

  /// Returns formatted shortcut labels (e.g. `Ctrl+1` or `Cmd+1`) keyed by
  /// [AppSectionId] for use in the Command Palette.
  static Map<AppSectionId, String> sectionShortcutsFor({
    TargetPlatform? platform,
  }) {
    final mod = primaryModLabel(platform);
    return {
      for (final entry in quickJumpDigitSections.entries)
        entry.value: '$mod+${entry.key}',
    };
  }

  /// Returns all keyboard shortcut groups formatted for [platform] (`Cmd` on
  /// macOS, `Ctrl` elsewhere).
  static List<AppShortcutGroup> groupsFor({TargetPlatform? platform}) {
    final mod = primaryModLabel(platform);
    return [
      const AppShortcutGroup(
        title: 'Type-to-Search & Autocomplete',
        icon: Icons.search_rounded,
        entries: [
          AppShortcutEntry(
            keys: ['A–Z / 0–9'],
            description: 'Start typing anywhere to focus the search bar',
          ),
          AppShortcutEntry(
            keys: ['↑', '↓'],
            description: 'Move through tag & section suggestions',
          ),
          AppShortcutEntry(
            keys: ['Tab', 'Enter'],
            description: 'Accept highlighted suggestion or submit search',
          ),
          AppShortcutEntry(
            keys: ['Esc'],
            description: 'Dismiss suggestions or unfocus search bar',
          ),
        ],
      ),
      AppShortcutGroup(
        title: 'Menus & Quick Switching',
        icon: Icons.apps_rounded,
        entries: [
          AppShortcutEntry(
            keys: ['$mod+K'],
            description: 'Open Quick Jump & Command Palette',
          ),
          AppShortcutEntry(
            keys: ['$mod+B'],
            description: 'Toggle Navigation Drawer',
          ),
          AppShortcutEntry(
            keys: ['$mod+↑', '$mod+↓'],
            description: 'Switch to previous / next menu',
          ),
          AppShortcutEntry(
            keys: ['$mod+1..9'],
            description:
                'Jump to Search, Feed, Hot, Favorites, Followed, History, Pools, Sets, or Forums',
          ),
          AppShortcutEntry(
            keys: ['$mod+,'],
            description: 'Open Settings',
          ),
          AppShortcutEntry(
            keys: ['F1', '$mod+/', '?'],
            description: 'Open Keyboard Shortcuts Guide',
          ),
          const AppShortcutEntry(
            keys: ['Esc'],
            description: 'Close dialog, sheet, drawer, or cancel active mode',
          ),
        ],
      ),
      AppShortcutGroup(
        title: 'Search Bar & Action Buttons',
        icon: Icons.tune_rounded,
        entries: [
          AppShortcutEntry(
            keys: ['$mod+L'],
            description: 'Focus search bar and select all text',
          ),
          AppShortcutEntry(
            keys: ['$mod+Shift+X'],
            description: 'Clear entire search query',
          ),
          AppShortcutEntry(
            keys: ['$mod+F'],
            description: 'Open Filters or focus top filter chips',
          ),
          AppShortcutEntry(
            keys: ['$mod+S'],
            description: 'Save current search',
          ),
          AppShortcutEntry(
            keys: ['$mod+R', 'F5'],
            description: 'Refresh current feed or listing',
          ),
          AppShortcutEntry(
            keys: ['$mod+G'],
            description: 'Jump to page',
          ),
          AppShortcutEntry(
            keys: ['$mod+←', 'PageUp', 'Alt+←'],
            description: 'Previous page',
          ),
          AppShortcutEntry(
            keys: ['$mod+→', 'PageDown', 'Alt+→'],
            description: 'Next page',
          ),
          AppShortcutEntry(
            keys: ['$mod+N'],
            description: 'Create new Pool, Set, Topic, or listing item',
          ),
          AppShortcutEntry(
            keys: ['$mod+Shift+M'],
            description: 'Toggle Tag / Semantic search mode',
          ),
          AppShortcutEntry(
            keys: ['$mod+Shift+B'],
            description: 'Toggle Blacklist bar or open Blacklist editor',
          ),
        ],
      ),
      AppShortcutGroup(
        title: 'Post Grid & Lists',
        icon: Icons.grid_view_rounded,
        entries: [
          const AppShortcutEntry(
            keys: ['←', '↑', '↓', '→'],
            description: 'Move visible focus cursor across post grid',
          ),
          const AppShortcutEntry(
            keys: ['Tab', 'Shift+Tab'],
            description: 'Navigate listing cards and controls',
          ),
          const AppShortcutEntry(
            keys: ['Enter'],
            description: 'Open focused post or listing item',
          ),
          const AppShortcutEntry(
            keys: ['Space'],
            description: 'Toggle multi-select on focused post',
          ),
          const AppShortcutEntry(
            keys: ['Shift+Arrows'],
            description: 'Extend multi-select range across grid',
          ),
          AppShortcutEntry(
            keys: ['$mod+A'],
            description: 'Select all loaded posts on current page',
          ),
          const AppShortcutEntry(
            keys: ['Esc'],
            description: 'Exit multi-select mode',
          ),
        ],
      ),
      const AppShortcutGroup(
        title: 'Post Viewer, Video & Fullscreen',
        icon: Icons.photo_library_outlined,
        entries: [
          AppShortcutEntry(
            keys: ['←', '→'],
            description: 'Previous / Next post (or seek ±5s in fullscreen video)',
          ),
          AppShortcutEntry(
            keys: ['↑', '↓'],
            description: 'Scroll post details and comments',
          ),
          AppShortcutEntry(
            keys: ['F'],
            description: 'Toggle Favorite',
          ),
          AppShortcutEntry(
            keys: ['U', 'D'],
            description: 'Upvote / Downvote post',
          ),
          AppShortcutEntry(
            keys: ['Space', 'K'],
            description: 'Play / Pause video',
          ),
          AppShortcutEntry(
            keys: ['M'],
            description: 'Toggle Mute video',
          ),
          AppShortcutEntry(
            keys: ['J', 'L'],
            description: 'Seek video backward / forward 5 seconds',
          ),
          AppShortcutEntry(
            keys: ['Enter', 'V'],
            description: 'Open or exit Fullscreen viewer',
          ),
          AppShortcutEntry(
            keys: ['+', '-', '0'],
            description: 'Zoom in, zoom out, or reset zoom in fullscreen image',
          ),
          AppShortcutEntry(
            keys: ['N'],
            description: 'Toggle Notes overlay',
          ),
          AppShortcutEntry(
            keys: ['C'],
            description: 'Expand & focus Comments',
          ),
          AppShortcutEntry(
            keys: ['E'],
            description: 'Edit post & tags',
          ),
          AppShortcutEntry(
            keys: ['S'],
            description: 'Download post',
          ),
          AppShortcutEntry(
            keys: ['Y'],
            description: 'Copy post link',
          ),
          AppShortcutEntry(
            keys: ['A'],
            description: 'Add post to Set',
          ),
          AppShortcutEntry(
            keys: ['Esc'],
            description: 'Unfocus comment input or close viewer',
          ),
        ],
      ),
    ];
  }

  /// Appends a platform-formatted shortcut hint (e.g. `Filters (Ctrl+F)` on
  /// Linux/Windows or `Filters (Cmd+F)` on macOS) on desktop platforms, while
  /// returning plain [label] on mobile platforms.
  static String tooltipWithShortcut(
    String label,
    String shortcut, {
    TargetPlatform? platform,
  }) {
    final trimmed = shortcut.trim();
    if (trimmed.isEmpty || !isDesktopPlatform(platform)) {
      return label;
    }
    final formatted = usesMetaPrimaryModifier(platform)
        ? trimmed.replaceAll('Ctrl', 'Cmd')
        : trimmed;
    return '$label ($formatted)';
  }
}
