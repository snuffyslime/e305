import 'package:e305/data/navigation/app_sections.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/keyboard/app_keyboard_shortcuts.dart';
import 'package:e305/ui/keyboard/command_palette_sheet.dart';
import 'package:e305/ui/keyboard/hardware_keyboard_detector.dart';
import 'package:e305/ui/onboarding/keyboard_shortcuts_guide_sheet.dart';
import 'package:e305/ui/settings/settings_sheet.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('Platform helpers & AppShortcutCatalog', () {
    test('isDesktopPlatform distinguishes desktop vs mobile platforms', () {
      expect(isDesktopPlatform(TargetPlatform.linux), isTrue);
      expect(isDesktopPlatform(TargetPlatform.windows), isTrue);
      expect(isDesktopPlatform(TargetPlatform.macOS), isTrue);
      expect(isDesktopPlatform(TargetPlatform.android), isFalse);
      expect(isDesktopPlatform(TargetPlatform.iOS), isFalse);
      expect(isDesktopPlatform(TargetPlatform.fuchsia), isFalse);
    });

    test('primary modifier helpers adapt Ctrl vs Cmd by platform', () {
      expect(usesMetaPrimaryModifier(TargetPlatform.macOS), isTrue);
      expect(primaryModLabel(TargetPlatform.macOS), 'Cmd');

      for (final p in const [
        TargetPlatform.linux,
        TargetPlatform.windows,
        TargetPlatform.android,
        TargetPlatform.iOS,
      ]) {
        expect(usesMetaPrimaryModifier(p), isFalse);
        expect(primaryModLabel(p), 'Ctrl');
      }

      final macAct = primaryActivator(
        LogicalKeyboardKey.keyK,
        shift: true,
        alt: true,
        platform: TargetPlatform.macOS,
      );
      expect(macAct.meta, isTrue);
      expect(macAct.control, isFalse);
      expect(macAct.shift, isTrue);
      expect(macAct.alt, isTrue);

      final linuxAct = primaryActivator(
        LogicalKeyboardKey.keyK,
        shift: true,
        platform: TargetPlatform.linux,
      );
      expect(linuxAct.control, isTrue);
      expect(linuxAct.meta, isFalse);
      expect(linuxAct.shift, isTrue);
      expect(linuxAct.alt, isFalse);
    });

    test(
      'AppShortcutCatalog formats groups and desktop-only tooltip hints',
      () {
        final linuxGroups = AppShortcutCatalog.groupsFor(
          platform: TargetPlatform.linux,
        );
        final macGroups = AppShortcutCatalog.groupsFor(
          platform: TargetPlatform.macOS,
        );

        expect(linuxGroups.length, 5);
        expect(macGroups.length, 5);

        final linuxKeys = linuxGroups
            .expand((g) => g.entries)
            .expand((e) => e.keys)
            .toList();
        final macKeys = macGroups
            .expand((g) => g.entries)
            .expand((e) => e.keys)
            .toList();

        expect(linuxKeys, contains('Ctrl+K'));
        expect(linuxKeys, contains('Ctrl+Shift+X'));
        expect(macKeys, contains('Cmd+K'));
        expect(macKeys, contains('Cmd+Shift+X'));

        expect(
          AppShortcutCatalog.tooltipWithShortcut(
            'Filters',
            'Ctrl+F',
            platform: TargetPlatform.linux,
          ),
          'Filters (Ctrl+F)',
        );
        expect(
          AppShortcutCatalog.tooltipWithShortcut(
            'Filters',
            'Ctrl+F',
            platform: TargetPlatform.macOS,
          ),
          'Filters (Cmd+F)',
        );
        expect(
          AppShortcutCatalog.tooltipWithShortcut(
            'Filters',
            'Ctrl+F',
            platform: TargetPlatform.android,
          ),
          'Filters',
        );
        expect(
          AppShortcutCatalog.tooltipWithShortcut(
            'Filters',
            'Ctrl+F',
            platform: TargetPlatform.iOS,
          ),
          'Filters',
        );
      },
    );
  });

  group('extractPrintableTypeToSearchChar', () {
    test('accepts e621 search characters on unmodified KeyDownEvent', () {
      const samples = [
        (PhysicalKeyboardKey.keyF, LogicalKeyboardKey.keyF, 'f'),
        (PhysicalKeyboardKey.keyA, LogicalKeyboardKey.keyA, 'A'),
        (PhysicalKeyboardKey.digit9, LogicalKeyboardKey.digit9, '9'),
        (PhysicalKeyboardKey.minus, LogicalKeyboardKey.minus, '-'),
        (PhysicalKeyboardKey.minus, LogicalKeyboardKey.underscore, '_'),
        (PhysicalKeyboardKey.semicolon, LogicalKeyboardKey.colon, ':'),
        (PhysicalKeyboardKey.backquote, LogicalKeyboardKey.tilde, '~'),
        (PhysicalKeyboardKey.digit8, LogicalKeyboardKey.asterisk, '*'),
        (PhysicalKeyboardKey.slash, LogicalKeyboardKey.slash, '/'),
        (PhysicalKeyboardKey.equal, LogicalKeyboardKey.add, '+'),
      ];

      for (final (physical, logical, char) in samples) {
        final event = KeyDownEvent(
          physicalKey: physical,
          logicalKey: logical,
          character: char,
          timeStamp: Duration.zero,
        );
        expect(extractPrintableTypeToSearchChar(event), char);
      }
    });

    test('rejects Space, ?, KeyUpEvent, KeyRepeatEvent, and arrows', () {
      expect(
        extractPrintableTypeToSearchChar(
          const KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.space,
            logicalKey: LogicalKeyboardKey.space,
            character: ' ',
            timeStamp: Duration.zero,
          ),
        ),
        isNull,
      );
      expect(
        extractPrintableTypeToSearchChar(
          const KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.slash,
            logicalKey: LogicalKeyboardKey.question,
            character: '?',
            timeStamp: Duration.zero,
          ),
        ),
        isNull,
      );
      expect(
        extractPrintableTypeToSearchChar(
          const KeyUpEvent(
            physicalKey: PhysicalKeyboardKey.keyF,
            logicalKey: LogicalKeyboardKey.keyF,
            timeStamp: Duration.zero,
          ),
        ),
        isNull,
      );
      expect(
        extractPrintableTypeToSearchChar(
          const KeyRepeatEvent(
            physicalKey: PhysicalKeyboardKey.keyF,
            logicalKey: LogicalKeyboardKey.keyF,
            character: 'f',
            timeStamp: Duration.zero,
          ),
        ),
        isNull,
      );
      expect(
        extractPrintableTypeToSearchChar(
          const KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.arrowDown,
            logicalKey: LogicalKeyboardKey.arrowDown,
            timeStamp: Duration.zero,
          ),
        ),
        isNull,
      );
    });

    testWidgets('rejects printable keys while Ctrl or Alt is held', (
      tester,
    ) async {
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      try {
        expect(
          extractPrintableTypeToSearchChar(
            const KeyDownEvent(
              physicalKey: PhysicalKeyboardKey.keyK,
              logicalKey: LogicalKeyboardKey.keyK,
              character: 'k',
              timeStamp: Duration.zero,
            ),
          ),
          isNull,
        );
      } finally {
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      }
    });
  });

  group('isEditableTextFocused & AppRouteShortcutListener', () {
    testWidgets('isEditableTextFocused tracks TextField and SearchBar focus', (
      tester,
    ) async {
      final textFocus = FocusNode();
      final buttonFocus = FocusNode();
      addTearDown(() {
        textFocus.dispose();
        buttonFocus.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                TextField(focusNode: textFocus),
                FilledButton(
                  focusNode: buttonFocus,
                  onPressed: () {},
                  child: const Text('Tap'),
                ),
              ],
            ),
          ),
        ),
      );

      expect(isEditableTextFocused(), isFalse);

      buttonFocus.requestFocus();
      await tester.pump();
      expect(isEditableTextFocused(), isFalse);

      textFocus.requestFocus();
      await tester.pump();
      expect(isEditableTextFocused(), isTrue);

      textFocus.unfocus();
      await tester.pump();
      expect(isEditableTextFocused(), isFalse);
    });

    testWidgets(
      'AppRouteShortcutListener ignores keys while covered by another route',
      (tester) async {
        var count = 0;

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => AppRouteShortcutListener(
                onKeyEvent: (event) {
                  if (event is KeyDownEvent &&
                      event.logicalKey == LogicalKeyboardKey.keyR) {
                    count++;
                    return true;
                  }
                  return false;
                },
                child: Scaffold(
                  body: FilledButton(
                    onPressed: () {
                      showDialog<void>(
                        context: context,
                        builder: (dialogContext) => AlertDialog(
                          title: const Text('Modal'),
                          actions: [
                            TextButton(
                              onPressed: () =>
                                  Navigator.of(dialogContext).pop(),
                              child: const Text('Close'),
                            ),
                          ],
                        ),
                      );
                    },
                    child: const Text('Open Modal'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
        await tester.pump();
        expect(count, 1);

        // Open covering dialog route.
        await tester.tap(find.text('Open Modal'));
        await tester.pumpAndSettle();

        await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
        await tester.pump();
        expect(count, 1);

        // Close dialog and verify listener resumes.
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();

        await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
        await tester.pump();
        expect(count, 2);
      },
    );
  });

  group('AppTypeToSearchScope', () {
    testWidgets(
      'typing printable keys focuses search bar, appends text, and never steals from another TextField',
      (tester) async {
        final searchController = TextEditingController();
        final searchFocus = FocusNode();
        final otherController = TextEditingController();
        final otherFocus = FocusNode();
        final changedValues = <String>[];

        addTearDown(() {
          searchController.dispose();
          searchFocus.dispose();
          otherController.dispose();
          otherFocus.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AppTypeToSearchScope(
                controller: searchController,
                focusNode: searchFocus,
                onChanged: changedValues.add,
                child: Column(
                  children: [
                    TextField(
                      key: const ValueKey('search_input'),
                      controller: searchController,
                      focusNode: searchFocus,
                    ),
                    TextField(
                      key: const ValueKey('other_input'),
                      controller: otherController,
                      focusNode: otherFocus,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        // Unfocused -> typing 'f' triggers type-to-search.
        await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
        await tester.pump();
        expect(searchFocus.hasFocus, isTrue);
        expect(searchController.text, 'f');
        expect(changedValues, ['f']);

        // Unfocus and press Space -> must NOT trigger type-to-search.
        searchFocus.unfocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump();
        expect(searchFocus.hasFocus, isFalse);
        expect(searchController.text, 'f');

        // Focus another text input -> typing must NOT steal into search bar.
        otherFocus.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
        await tester.pump();
        expect(searchFocus.hasFocus, isFalse);
        expect(searchController.text, 'f');
      },
    );
  });

  group('HardwareKeyboardDetector', () {
    test(
      'rejects Android volume/back/media/power buttons and soft-IME editing keys',
      () {
        const rejectedHardwareButtons = [
          (PhysicalKeyboardKey.audioVolumeUp, LogicalKeyboardKey.audioVolumeUp),
          (
            PhysicalKeyboardKey.audioVolumeDown,
            LogicalKeyboardKey.audioVolumeDown,
          ),
          (
            PhysicalKeyboardKey.audioVolumeMute,
            LogicalKeyboardKey.audioVolumeMute,
          ),
          (PhysicalKeyboardKey.browserBack, LogicalKeyboardKey.goBack),
          (PhysicalKeyboardKey.browserHome, LogicalKeyboardKey.goHome),
          (PhysicalKeyboardKey.power, LogicalKeyboardKey.power),
          (PhysicalKeyboardKey.launchApp1, LogicalKeyboardKey.camera),
          (
            PhysicalKeyboardKey.mediaPlayPause,
            LogicalKeyboardKey.mediaPlayPause,
          ),
          (PhysicalKeyboardKey.shiftLeft, LogicalKeyboardKey.shiftLeft),
          (PhysicalKeyboardKey.controlLeft, LogicalKeyboardKey.controlLeft),
        ];

        for (final (physical, logical) in rejectedHardwareButtons) {
          final event = KeyDownEvent(
            physicalKey: physical,
            logicalKey: logical,
            timeStamp: Duration.zero,
          );
          expect(
            isGenuineHardwareKeyboardEvent(event, editableTextFocused: false),
            isFalse,
            reason: 'Expected ${logical.debugName} to be ignored',
          );
          expect(
            isGenuineHardwareKeyboardEvent(event, editableTextFocused: true),
            isFalse,
            reason:
                'Expected ${logical.debugName} to be ignored when editable focused',
          );
        }

        // Soft IME typing letters/backspace/enter while editable text focused.
        for (final (physical, logical, char) in const [
          (PhysicalKeyboardKey.keyA, LogicalKeyboardKey.keyA, 'a'),
          (PhysicalKeyboardKey.backspace, LogicalKeyboardKey.backspace, null),
          (PhysicalKeyboardKey.enter, LogicalKeyboardKey.enter, '\n'),
          (PhysicalKeyboardKey.space, LogicalKeyboardKey.space, ' '),
        ]) {
          final event = KeyDownEvent(
            physicalKey: physical,
            logicalKey: logical,
            character: char,
            timeStamp: Duration.zero,
          );
          expect(
            isGenuineHardwareKeyboardEvent(event, editableTextFocused: true),
            isFalse,
            reason:
                'Soft IME ${logical.debugName} must not trigger while typing',
          );
        }

        // Dedicated hardware keys still qualify even when editable text focused.
        for (final (physical, logical) in const [
          (PhysicalKeyboardKey.escape, LogicalKeyboardKey.escape),
          (PhysicalKeyboardKey.tab, LogicalKeyboardKey.tab),
          (PhysicalKeyboardKey.f1, LogicalKeyboardKey.f1),
        ]) {
          expect(
            isGenuineHardwareKeyboardEvent(
              KeyDownEvent(
                physicalKey: physical,
                logicalKey: logical,
                timeStamp: Duration.zero,
              ),
              editableTextFocused: true,
            ),
            isTrue,
          );
        }

        // Normal hardware keys qualify when no editable text is focused.
        expect(
          isGenuineHardwareKeyboardEvent(
            const KeyDownEvent(
              physicalKey: PhysicalKeyboardKey.keyF,
              logicalKey: LogicalKeyboardKey.keyF,
              character: 'f',
              timeStamp: Duration.zero,
            ),
            editableTextFocused: false,
          ),
          isTrue,
        );
        expect(
          isGenuineHardwareKeyboardEvent(
            const KeyDownEvent(
              physicalKey: PhysicalKeyboardKey.arrowDown,
              logicalKey: LogicalKeyboardKey.arrowDown,
              timeStamp: Duration.zero,
            ),
            editableTextFocused: false,
          ),
          isTrue,
        );
      },
    );

    testWidgets(
      'HardwareKeyboardDetectorScope fires at most once and never consumes events',
      (tester) async {
        var detectedCount = 0;
        var downstreamCount = 0;

        await tester.pumpWidget(
          MaterialApp(
            home: HardwareKeyboardDetectorScope(
              onHardwareKeyboardDetected: () => detectedCount++,
              child: AppRouteShortcutListener(
                onKeyEvent: (event) {
                  if (event is KeyDownEvent &&
                      event.logicalKey == LogicalKeyboardKey.keyF) {
                    downstreamCount++;
                    return true;
                  }
                  return false;
                },
                child: const Scaffold(),
              ),
            ),
          ),
        );

        // Volume and media hardware buttons must not trigger detection.
        await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp);
        await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeDown);
        await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlayPause);
        await tester.pump();
        expect(detectedCount, 0);

        // Physical 'F' triggers detection once and still reaches downstream listener.
        await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
        await tester.pump();
        expect(detectedCount, 1);
        expect(downstreamCount, 1);

        // Subsequent physical key presses must not re-fire detection.
        await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
        await tester.pump();
        expect(detectedCount, 1);
        expect(downstreamCount, 2);
      },
    );
  });

  group('CommandPaletteSheet', () {
    testWidgets(
      'filters sections & commands, navigates with arrows, executes with Enter, dismisses with Escape',
      (tester) async {
        AppSectionInfo? selectedSection;
        var executedSettings = false;

        final testSections = [
          AppSectionRegistry.byId(AppSectionId.search),
          AppSectionRegistry.byId(AppSectionId.pools),
          AppSectionRegistry.byId(AppSectionId.favorites),
        ];
        final testCommands = [
          CommandPaletteAction(
            id: 'open_settings',
            title: 'Open Settings',
            subtitle: 'Configure appearance and browsing',
            icon: Icons.settings_outlined,
            shortcutLabel: 'Ctrl+,',
            onExecute: () => executedSettings = true,
          ),
        ];

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () => showCommandPaletteSheet(
                      context: context,
                      sections: testSections,
                      isAnonymous: true,
                      onSelectSection: (s) => selectedSection = s,
                      commands: testCommands,
                      sectionShortcuts: AppShortcutCatalog.sectionShortcutsFor(
                        platform: TargetPlatform.linux,
                      ),
                    ),
                    child: const Text('Open Palette'),
                  ),
                ),
              ),
            ),
          ),
        );

        // Open palette.
        await tester.tap(find.text('Open Palette'));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('command_palette_sheet')), findsOneWidget);
        // Favorites requires sign-in -> shows Sign in pill for anonymous users.
        expect(find.text('Sign in'), findsOneWidget);
        expect(find.text('Ctrl+1'), findsOneWidget);

        // ArrowDown from Search (0) -> Pools (1), then Enter selects Pools.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(selectedSection?.id, AppSectionId.pools);
        expect(find.byKey(const ValueKey('command_palette_sheet')), findsNothing);

        // Re-open, type "settings" to filter down to the command, press Enter.
        await tester.tap(find.text('Open Palette'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('command_palette_search_field')),
          'settings',
        );
        await tester.pump();
        expect(find.text('Open Settings'), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(executedSettings, isTrue);

        // Re-open and press Escape to dismiss cleanly.
        await tester.tap(find.text('Open Palette'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('command_palette_sheet')), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('command_palette_sheet')), findsNothing);
      },
    );

    testWidgets(
      'renders cleanly at 320dp narrow and 2.0x text scale in AMOLED Dark theme',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(
              brightness: Brightness.dark,
              useAmoledDark: true,
            ),
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 640),
                textScaler: TextScaler.linear(2.0),
              ),
              child: Builder(
                builder: (context) => Scaffold(
                  body: FilledButton(
                    onPressed: () => showCommandPaletteSheet(
                      context: context,
                      sections: [
                        AppSectionRegistry.byId(AppSectionId.search),
                        AppSectionRegistry.byId(AppSectionId.favorites),
                      ],
                      isAnonymous: true,
                      onSelectSection: (_) {},
                      commands: [
                        CommandPaletteAction(
                          id: 'settings',
                          title: 'Open Settings',
                          subtitle: 'Preferences and keyboard shortcuts',
                          icon: Icons.settings_outlined,
                          shortcutLabel: 'Ctrl+,',
                          onExecute: () {},
                        ),
                      ],
                      sectionShortcuts: AppShortcutCatalog.sectionShortcutsFor(
                        platform: TargetPlatform.linux,
                      ),
                    ),
                    child: const Text('Palette'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Palette'));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('command_palette_sheet')), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('KeyboardShortcutsGuideSheet', () {
    testWidgets(
      'renders cleanly across Light, Dark, and AMOLED Dark at 320dp narrow and 2.0x text scale',
      (tester) async {
        final themes = [
          ('light', buildAppTheme(brightness: Brightness.light)),
          ('dark', buildAppTheme(brightness: Brightness.dark)),
          (
            'amoled',
            buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
          ),
        ];

        for (final (name, theme) in themes) {
          tester.view.physicalSize = const Size(320, 640);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          var dismissed = false;
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('guide_host_$name'),
              theme: theme,
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(320, 640),
                  textScaler: TextScaler.linear(2.0),
                ),
                child: Scaffold(
                  body: KeyboardShortcutsGuideContent(
                    detectedExternalKeyboard: true,
                    platform: TargetPlatform.macOS,
                    onDismiss: () => dismissed = true,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(
            tester.takeException(),
            isNull,
            reason: 'Overflow or exception in $name theme at 320dp x 2.0x',
          );
          expect(
            find.byKey(const ValueKey('keyboard_shortcuts_external_banner')),
            findsOneWidget,
          );
          expect(find.text('Keyboard Shortcuts'), findsOneWidget);
          await tester.scrollUntilVisible(
            find.text('Cmd+K'),
            200,
            scrollable: find.byType(Scrollable).first,
          );
          expect(find.text('Cmd+K'), findsOneWidget);
          expect(
            tester.takeException(),
            isNull,
            reason: 'Overflow after scrolling in $name theme at 320dp x 2.0x',
          );

          await tester.tap(
            find.byKey(const ValueKey('keyboard_shortcuts_guide_done_button')),
          );
          await tester.pump();
          expect(dismissed, isTrue);
        }
      },
    );

    testWidgets('hides external banner by default and dismisses on Escape', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: Builder(
            builder: (context) => Scaffold(
              body: FilledButton(
                onPressed: () => showKeyboardShortcutsGuideSheet(
                  context: context,
                  platform: TargetPlatform.linux,
                ),
                child: const Text('Show Guide'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Show Guide'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('keyboard_shortcuts_guide_sheet')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('keyboard_shortcuts_external_banner')),
        findsNothing,
      );
      expect(find.text('Ctrl+K'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('keyboard_shortcuts_guide_sheet')),
        findsNothing,
      );
    });
  });

  group('Settings persistence & Keyboard shortcuts tile', () {
    test(
      'AppSettings.hasSeenKeyboardShortcutsGuide persists and round-trips through backup JSON',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final repo = SettingsRepository(prefs);
        await repo.load();

        expect(repo.settings.hasSeenKeyboardShortcutsGuide, isFalse);
        expect(
          SettingsRepository.keyboardShortcutsGuideSeenKey,
          'e305.onboarding.keyboard_shortcuts_seen.v1',
        );

        await repo.setHasSeenKeyboardShortcutsGuide(true);
        expect(repo.settings.hasSeenKeyboardShortcutsGuide, isTrue);
        expect(
          prefs.getBool(SettingsRepository.keyboardShortcutsGuideSeenKey),
          isTrue,
        );

        final reloaded = SettingsRepository(prefs);
        await reloaded.load();
        expect(reloaded.settings.hasSeenKeyboardShortcutsGuide, isTrue);

        final backup = reloaded.settings.toJson();
        expect(backup['hasSeenKeyboardShortcutsGuide'], isTrue);

        await reloaded.setHasSeenKeyboardShortcutsGuide(false);
        expect(reloaded.settings.hasSeenKeyboardShortcutsGuide, isFalse);

        await reloaded.restoreFromJson(backup);
        expect(reloaded.settings.hasSeenKeyboardShortcutsGuide, isTrue);
      },
    );

    testWidgets(
      'SettingsSheet Browsing section exposes searchable Keyboard shortcuts tile that opens the guide',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final repo = SettingsRepository(prefs);
        await repo.load();

        tester.view.physicalSize = const Size(900, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () => showSettingsSheet(
                      context: context,
                      settingsRepository: repo,
                    ),
                    child: const Text('Open Settings'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Settings'));
        await tester.pumpAndSettle();

        // Navigate to Browsing category.
        await tester.tap(find.text('Browsing').first);
        await tester.pumpAndSettle();

        final tileFinder = find.byKey(
          const ValueKey('settings_keyboard_shortcuts_tile'),
        );
        await tester.scrollUntilVisible(
          tileFinder,
          200,
          scrollable: find.byType(Scrollable).last,
        );
        expect(tileFinder, findsOneWidget);

        await tester.tap(tileFinder);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('keyboard_shortcuts_guide_sheet')),
          findsOneWidget,
        );
      },
    );
  });
}
