import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app_keyboard_shortcuts.dart';

/// Modifier-only keys that should not by themselves trigger hardware keyboard
/// detection.
final Set<LogicalKeyboardKey> _modifierOnlyKeys = {
  LogicalKeyboardKey.shift,
  LogicalKeyboardKey.shiftLeft,
  LogicalKeyboardKey.shiftRight,
  LogicalKeyboardKey.control,
  LogicalKeyboardKey.controlLeft,
  LogicalKeyboardKey.controlRight,
  LogicalKeyboardKey.alt,
  LogicalKeyboardKey.altLeft,
  LogicalKeyboardKey.altRight,
  LogicalKeyboardKey.meta,
  LogicalKeyboardKey.metaLeft,
  LogicalKeyboardKey.metaRight,
  LogicalKeyboardKey.capsLock,
  LogicalKeyboardKey.numLock,
  LogicalKeyboardKey.scrollLock,
  LogicalKeyboardKey.fn,
  LogicalKeyboardKey.fnLock,
  LogicalKeyboardKey.superKey,
  LogicalKeyboardKey.hyper,
  LogicalKeyboardKey.symbol,
  LogicalKeyboardKey.symbolLock,
};

/// Mobile device hardware buttons, media/telephony keys, and soft-IME
/// composition keys that must never trigger physical keyboard detection.
final Set<LogicalKeyboardKey> _ignoredDeviceAndImeKeys = {
  // System & mobile navigation buttons
  LogicalKeyboardKey.goBack,
  LogicalKeyboardKey.goHome,
  LogicalKeyboardKey.navigatePrevious,
  LogicalKeyboardKey.navigateNext,
  LogicalKeyboardKey.appSwitch,
  LogicalKeyboardKey.notification,
  LogicalKeyboardKey.contextMenu,
  LogicalKeyboardKey.browserBack,
  LogicalKeyboardKey.browserForward,
  LogicalKeyboardKey.browserRefresh,
  LogicalKeyboardKey.browserStop,
  LogicalKeyboardKey.browserSearch,
  LogicalKeyboardKey.browserFavorites,
  LogicalKeyboardKey.browserHome,

  // Volume, audio & power hardware buttons
  LogicalKeyboardKey.audioVolumeUp,
  LogicalKeyboardKey.audioVolumeDown,
  LogicalKeyboardKey.audioVolumeMute,
  LogicalKeyboardKey.microphoneVolumeMute,
  LogicalKeyboardKey.microphoneVolumeUp,
  LogicalKeyboardKey.microphoneVolumeDown,
  LogicalKeyboardKey.power,
  LogicalKeyboardKey.powerOff,
  LogicalKeyboardKey.sleep,
  LogicalKeyboardKey.wakeUp,
  LogicalKeyboardKey.standby,
  LogicalKeyboardKey.eject,
  LogicalKeyboardKey.brightnessUp,
  LogicalKeyboardKey.brightnessDown,

  // Camera, headset & telephony buttons
  LogicalKeyboardKey.camera,
  LogicalKeyboardKey.cameraFocus,
  LogicalKeyboardKey.headsetHook,
  LogicalKeyboardKey.call,
  LogicalKeyboardKey.endCall,
  LogicalKeyboardKey.voiceDial,
  LogicalKeyboardKey.lastNumberRedial,

  // Media transport keys
  LogicalKeyboardKey.mediaPlay,
  LogicalKeyboardKey.mediaPause,
  LogicalKeyboardKey.mediaPlayPause,
  LogicalKeyboardKey.mediaStop,
  LogicalKeyboardKey.mediaTrackNext,
  LogicalKeyboardKey.mediaTrackPrevious,
  LogicalKeyboardKey.mediaFastForward,
  LogicalKeyboardKey.mediaRewind,
  LogicalKeyboardKey.mediaRecord,
  LogicalKeyboardKey.mediaClose,
  LogicalKeyboardKey.mediaSkipForward,
  LogicalKeyboardKey.mediaSkipBackward,
  LogicalKeyboardKey.mediaStepForward,
  LogicalKeyboardKey.mediaStepBackward,

  // Soft IME / composition keys
  LogicalKeyboardKey.process,
  LogicalKeyboardKey.unidentified,
  LogicalKeyboardKey.compose,
  LogicalKeyboardKey.convert,
  LogicalKeyboardKey.nonConvert,
  LogicalKeyboardKey.accept,
  LogicalKeyboardKey.modeChange,
  LogicalKeyboardKey.kanaMode,
  LogicalKeyboardKey.kanjiMode,
  LogicalKeyboardKey.hangulMode,
  LogicalKeyboardKey.hanjaMode,
  LogicalKeyboardKey.junjaMode,
  LogicalKeyboardKey.finalMode,
  LogicalKeyboardKey.hiragana,
  LogicalKeyboardKey.katakana,
  LogicalKeyboardKey.romaji,
  LogicalKeyboardKey.zenkaku,
  LogicalKeyboardKey.hankaku,
  LogicalKeyboardKey.zenkakuHankaku,
  LogicalKeyboardKey.alphanumeric,
  LogicalKeyboardKey.allCandidates,
  LogicalKeyboardKey.previousCandidate,
  LogicalKeyboardKey.singleCandidate,
  LogicalKeyboardKey.codeInput,
};

final Set<LogicalKeyboardKey> _functionKeys = {
  LogicalKeyboardKey.f1,
  LogicalKeyboardKey.f2,
  LogicalKeyboardKey.f3,
  LogicalKeyboardKey.f4,
  LogicalKeyboardKey.f5,
  LogicalKeyboardKey.f6,
  LogicalKeyboardKey.f7,
  LogicalKeyboardKey.f8,
  LogicalKeyboardKey.f9,
  LogicalKeyboardKey.f10,
  LogicalKeyboardKey.f11,
  LogicalKeyboardKey.f12,
};

final Set<LogicalKeyboardKey> _navigationAndEditingKeys = {
  LogicalKeyboardKey.arrowUp,
  LogicalKeyboardKey.arrowDown,
  LogicalKeyboardKey.arrowLeft,
  LogicalKeyboardKey.arrowRight,
  LogicalKeyboardKey.tab,
  LogicalKeyboardKey.enter,
  LogicalKeyboardKey.numpadEnter,
  LogicalKeyboardKey.escape,
  LogicalKeyboardKey.backspace,
  LogicalKeyboardKey.delete,
  LogicalKeyboardKey.pageUp,
  LogicalKeyboardKey.pageDown,
  LogicalKeyboardKey.home,
  LogicalKeyboardKey.end,
  LogicalKeyboardKey.insert,
  LogicalKeyboardKey.space,
};

bool _isPrintableHardwareKey(LogicalKeyboardKey key) {
  final label = key.keyLabel;
  if (label.length != 1) return false;
  final code = label.codeUnitAt(0);
  // Printable ASCII (0x21..0x7E — space is handled separately).
  return code >= 0x21 && code <= 0x7E;
}

/// Returns `true` when [event] represents a genuine physical hardware keyboard
/// key press, filtering out mobile soft on-screen keyboard IME input and
/// Android/iOS hardware buttons (Volume, Back, Home, Power, Camera, Media).
///
/// When [editableTextFocused] is `true`, ordinary text/editing key events are
/// ignored because soft touch IMEs may synthesize `Backspace`, `Enter`, or
/// character key events while typing; only hardware modifier combos
/// (`Ctrl`/`Cmd`/`Alt`) or dedicated hardware keys (`Escape`, `Tab`, `F1`–`F12`)
/// qualify.
bool isGenuineHardwareKeyboardEvent(
  KeyEvent event, {
  required bool editableTextFocused,
}) {
  if (event is! KeyDownEvent) return false;

  final key = event.logicalKey;
  if (_modifierOnlyKeys.contains(key) ||
      _ignoredDeviceAndImeKeys.contains(key)) {
    return false;
  }

  final keyboard = HardwareKeyboard.instance;
  final hasHardwareModifier =
      keyboard.isControlPressed ||
      keyboard.isMetaPressed ||
      keyboard.isAltPressed;

  if (editableTextFocused) {
    return hasHardwareModifier ||
        key == LogicalKeyboardKey.escape ||
        key == LogicalKeyboardKey.tab ||
        _functionKeys.contains(key);
  }

  return hasHardwareModifier ||
      _functionKeys.contains(key) ||
      _navigationAndEditingKeys.contains(key) ||
      _isPrintableHardwareKey(key);
}

/// Listens passively to [HardwareKeyboard] events (never consuming them) and
/// fires [onHardwareKeyboardDetected] at most once when a genuine physical
/// keyboard key press is observed while [enabled] is `true`.
class HardwareKeyboardDetectorScope extends StatefulWidget {
  const HardwareKeyboardDetectorScope({
    super.key,
    required this.onHardwareKeyboardDetected,
    this.enabled = true,
    required this.child,
  });

  final VoidCallback onHardwareKeyboardDetected;
  final bool enabled;
  final Widget child;

  /// Process-wide reactive signal set to `true` once any physical keyboard
  /// press has been observed.
  static final ValueNotifier<bool> hasDetectedHardwareKeyboard =
      ValueNotifier<bool>(false);

  @override
  State<HardwareKeyboardDetectorScope> createState() =>
      _HardwareKeyboardDetectorScopeState();
}

class _HardwareKeyboardDetectorScopeState
    extends State<HardwareKeyboardDetectorScope> {
  bool _hasTriggered = false;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    super.dispose();
  }

  bool _handleKeyEvent(KeyEvent event) {
    if (!mounted || !widget.enabled || _hasTriggered) return false;
    if (!isGenuineHardwareKeyboardEvent(
      event,
      editableTextFocused: isEditableTextFocused(),
    )) {
      return false;
    }
    _hasTriggered = true;
    HardwareKeyboardDetectorScope.hasDetectedHardwareKeyboard.value = true;
    widget.onHardwareKeyboardDetected();
    return false;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
