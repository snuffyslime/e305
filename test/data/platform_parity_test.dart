import 'dart:async';

import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/followed_tags/followed_tags_database.dart';
import 'package:e305/data/followed_tags/followed_tags_repository.dart';
import 'package:e305/data/followed_tags/followed_tags_sync_scheduler.dart';
import 'package:e305/data/network/network_status_service.dart';
import 'package:e305/data/security/secure_secret_store.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/data/share/native_share_service.dart';
import 'package:e305/data/storage/app_storage_service.dart';
import 'package:e305/data/tags/tag_database_repository.dart';
import 'package:e305/data/tags/tag_sync_scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SecureSecretStore desktop native & migration parity', () {
    const channel = MethodChannel('org.snuffyslime.e305/secure_parity_test');

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('supports native OS storage across Android, iOS, macOS, Linux, and Windows and auto-migrates legacy fallback on read', () async {
      for (final os in const ['android', 'ios', 'macos', 'linux', 'windows']) {
        expect(
          SecureSecretStore.isOperatingSystemSupported(os),
          isTrue,
          reason: '$os should enable native OS secure storage',
        );
      }
      expect(SecureSecretStore.isOperatingSystemSupported('fuchsia'), isFalse);

      SharedPreferences.setMockInitialValues({
        '${SecureSecretStore.fallbackKeyPrefix}account.1.apiKey':
            'legacy_secret_123',
        'unrelated.setting': 'preserve_me',
      });
      final prefs = await SharedPreferences.getInstance();
      final nativeStore = <String, String>{};

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            final args = call.arguments as Map<Object?, Object?>?;
            final key = args?['key'] as String?;
            switch (call.method) {
              case 'read':
                return nativeStore[key];
              case 'write':
                nativeStore[key!] = args!['value'] as String;
                return null;
              case 'delete':
                nativeStore.remove(key);
                return null;
              case 'deleteAll':
                nativeStore.clear();
                return null;
            }
            return null;
          });

      final store = SecureSecretStore(
        channel: channel,
        prefs: prefs,
        nativeSupportedOverride: true,
      );
      expect(store.isUsingFallback, isFalse);

      // Reading promotes the fallback secret into native storage and deletes plaintext fallback.
      final value = await store.read('account.1.apiKey');
      expect(value, 'legacy_secret_123');
      expect(store.isUsingFallback, isFalse);
      expect(nativeStore['account.1.apiKey'], 'legacy_secret_123');
      expect(
        prefs.containsKey(
          '${SecureSecretStore.fallbackKeyPrefix}account.1.apiKey',
        ),
        isFalse,
      );
      expect(prefs.getString('unrelated.setting'), 'preserve_me');
    });

    test(
      'read cleans up stale fallback key even when native already has value',
      () async {
        SharedPreferences.setMockInitialValues({
          '${SecureSecretStore.fallbackKeyPrefix}token': 'old_plaintext',
        });
        final prefs = await SharedPreferences.getInstance();
        final nativeStore = <String, String>{'token': 'fresh_native_token'};

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              final args = call.arguments as Map<Object?, Object?>?;
              final key = args?['key'] as String?;
              if (call.method == 'read') return nativeStore[key];
              return null;
            });

        final store = SecureSecretStore(
          channel: channel,
          prefs: prefs,
          nativeSupportedOverride: true,
        );

        expect(await store.read('token'), 'fresh_native_token');
        expect(
          prefs.containsKey('${SecureSecretStore.fallbackKeyPrefix}token'),
          isFalse,
        );
      },
    );

    test('migrateFallbackSecrets bulk-migrates plaintext fallbacks and removes them after verification', () async {
      SharedPreferences.setMockInitialValues({
        '${SecureSecretStore.fallbackKeyPrefix}acc_a': 'secret_a',
        '${SecureSecretStore.fallbackKeyPrefix}acc_b': 'secret_b',
        '${SecureSecretStore.fallbackKeyPrefix}acc_existing': 'stale_val',
        'app.theme': 'midnight',
      });
      final prefs = await SharedPreferences.getInstance();
      final nativeStore = <String, String>{
        'acc_existing': 'already_in_keyring',
      };

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            final args = call.arguments as Map<Object?, Object?>?;
            final key = args?['key'] as String?;
            switch (call.method) {
              case 'read':
                return nativeStore[key];
              case 'write':
                nativeStore[key!] = args!['value'] as String;
                return null;
            }
            return null;
          });

      final store = SecureSecretStore(
        channel: channel,
        prefs: prefs,
        nativeSupportedOverride: true,
      );

      final result = await store.migrateFallbackSecrets();
      expect(result.usedNativeBackend, isTrue);
      expect(result.hasFailures, isFalse);
      expect(result.migratedCount, 2);
      expect(result.skippedCount, 1);

      expect(nativeStore['acc_a'], 'secret_a');
      expect(nativeStore['acc_b'], 'secret_b');
      expect(nativeStore['acc_existing'], 'already_in_keyring');
      expect(
        prefs.getKeys().where(
          (k) => k.startsWith(SecureSecretStore.fallbackKeyPrefix),
        ),
        isEmpty,
      );
      expect(prefs.getString('app.theme'), 'midnight');
    });

    test('falls back cleanly when OS keyring daemon reports SECURE_STORAGE_UNAVAILABLE', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            throw PlatformException(
              code: SecureSecretStore.unavailableErrorCode,
              message: 'No Secret Service daemon running in headless CI.',
            );
          });

      final store = SecureSecretStore(
        channel: channel,
        prefs: prefs,
        nativeSupportedOverride: true,
      );

      expect(await store.read('ci_key'), isNull);
      expect(store.isUsingFallback, isTrue);

      await store.write('ci_key', 'ci_secret');
      expect(await store.read('ci_key'), 'ci_secret');
      expect(
        prefs.getString('${SecureSecretStore.fallbackKeyPrefix}ci_key'),
        'ci_secret',
      );

      await store.delete('ci_key');
      expect(await store.read('ci_key'), isNull);
    });

    test(
      'does not silently fall back on real SECURE_STORAGE_ERROR failures',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              throw PlatformException(
                code: 'SECURE_STORAGE_ERROR',
                message: 'Keyring locked by user.',
              );
            });

        final store = SecureSecretStore(
          channel: channel,
          prefs: prefs,
          nativeSupportedOverride: true,
        );

        await expectLater(
          store.write('locked_key', 'val'),
          throwsA(isA<PlatformException>()),
        );
        expect(store.isUsingFallback, isFalse);
        expect(
          prefs.containsKey('${SecureSecretStore.fallbackKeyPrefix}locked_key'),
          isFalse,
        );
      },
    );
  });

  group('DefaultAppStorageService desktop native pickers', () {
    const channel = MethodChannel('org.snuffyslime.e305/storage_parity_test');

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('enables native directory and file pickers on Android, iOS, and all desktops', () {
      for (final platform in const [
        TargetPlatform.android,
        TargetPlatform.iOS,
        TargetPlatform.linux,
        TargetPlatform.macOS,
        TargetPlatform.windows,
      ]) {
        final service = DefaultAppStorageService(
          channel: channel,
          platformOverride: platform,
        );
        expect(
          service.supportsNativeDirectoryPicker,
          isTrue,
          reason: '$platform should support native directory picker',
        );
        expect(
          service.supportsNativeFilePicker,
          isTrue,
          reason: '$platform should support native file picker',
        );
      }

      for (final platform in const [TargetPlatform.fuchsia]) {
        final service = DefaultAppStorageService(
          channel: channel,
          platformOverride: platform,
        );
        expect(service.supportsNativeDirectoryPicker, isFalse);
        expect(service.supportsNativeFilePicker, isFalse);
      }
    });

    test('pickDirectory, pickMediaFile, and pickMediaFiles bridge desktop channels', () async {
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call.method);
            switch (call.method) {
              case 'pickDirectory':
                return <String, dynamic>{
                  'uri': '/home/user/Pictures/e305',
                  'label': 'e305',
                };
              case 'pickMediaFile':
                return <String, dynamic>{
                  'path': r'C:\Users\artist\Desktop\artwork.png',
                  'size': 204800,
                  'mimeType': 'image/png',
                };
              case 'pickMediaFiles':
                return <Map<String, dynamic>>[
                  {
                    'path': '/tmp/one.jpg',
                    'name': 'one.jpg',
                    'size': 1024,
                    'mimeType': 'image/jpeg',
                  },
                  {
                    'path': '/tmp/two.webm',
                    'name': 'two.webm',
                    'size': 987654,
                    'mimeType': 'video/webm',
                  },
                ];
            }
            return null;
          });

      final linuxService = DefaultAppStorageService(
        channel: channel,
        platformOverride: TargetPlatform.linux,
      );
      final pickedDir = await linuxService.pickDirectory();
      expect(pickedDir, isNotNull);
      expect(pickedDir!.location, '/home/user/Pictures/e305');
      expect(pickedDir.label, 'e305');

      final windowsService = DefaultAppStorageService(
        channel: channel,
        platformOverride: TargetPlatform.windows,
      );
      final pickedFile = await windowsService.pickMediaFile();
      expect(pickedFile, isNotNull);
      expect(pickedFile!.path, r'C:\Users\artist\Desktop\artwork.png');
      expect(pickedFile.name, 'artwork.png');
      expect(pickedFile.sizeBytes, 204800);
      expect(pickedFile.isImage, isTrue);

      final macService = DefaultAppStorageService(
        channel: channel,
        platformOverride: TargetPlatform.macOS,
      );
      final pickedFiles = await macService.pickMediaFiles();
      expect(pickedFiles, hasLength(2));
      expect(pickedFiles[0].name, 'one.jpg');
      expect(pickedFiles[0].isImage, isTrue);
      expect(pickedFiles[1].name, 'two.webm');
      expect(pickedFiles[1].isVideo, isTrue);

      expect(calls, ['pickDirectory', 'pickMediaFile', 'pickMediaFiles']);
    });
  });

  group('NativeShareService cross-platform parity', () {
    const channel = MethodChannel('org.snuffyslime.e305/share_parity_test');

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test(
      'returns sharedNatively when native shareText and shareFile succeed',
      () async {
        final calls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              calls.add(call);
              return true;
            });

        final clipboard = <String>[];
        final service = NativeShareService(
          channel: channel,
          clipboardWriter: (value) async => clipboard.add(value),
        );

        final textOutcome = await service.shareText(
          'https://e621.net/posts/42',
          subject: 'Post #42',
        );
        expect(textOutcome, ShareOutcome.sharedNatively);
        expect(clipboard, isEmpty);

        final fileOutcome = await service.shareFile(
          filePath: '/tmp/post_42.png',
          mimeType: 'image/png',
          subject: 'Post #42',
          text: 'Check this out',
        );
        expect(fileOutcome, ShareOutcome.sharedNatively);
        expect(clipboard, isEmpty);
        expect(calls.map((c) => c.method), ['shareText', 'shareFile']);
        expect((calls[1].arguments as Map)['filePath'], '/tmp/post_42.png');
      },
    );

    test('falls back to clipboard when native share returns false', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => false);

      final clipboard = <String>[];
      final service = NativeShareService(
        channel: channel,
        clipboardWriter: (value) async => clipboard.add(value),
      );

      final textOutcome = await service.shareText('https://e926.net/posts/7');
      expect(textOutcome, ShareOutcome.copiedToClipboard);

      final fileOutcome = await service.shareFile(
        filePath: '/tmp/post_7.png',
        fallbackCopyText: 'https://e926.net/posts/7',
      );
      expect(fileOutcome, ShareOutcome.copiedToClipboard);
      expect(clipboard, [
        'https://e926.net/posts/7',
        'https://e926.net/posts/7',
      ]);
    });

    test('dispatches Windows shareText and shareFile paths over org.snuffyslime.e305/share', () async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel(NativeShareService.channelName),
            (call) async {
              calls.add(call);
              final args = call.arguments as Map<Object?, Object?>?;
              // Windows has no share sheet: the runner copies natively
              // (CF_UNICODETEXT / CF_HDROP) and reports "copied".
              if (call.method == 'shareText') {
                final text = args?['text'] as String?;
                return (text != null && text.isNotEmpty) ? 'copied' : false;
              }
              if (call.method == 'shareFile') {
                final path = args?['filePath'] as String?;
                return (path != null && path.endsWith('.png'))
                    ? 'copied'
                    : false;
              }
              return false;
            },
          );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel(NativeShareService.channelName),
              null,
            );
      });

      final clipboard = <String>[];
      final service = NativeShareService(
        clipboardWriter: (value) async => clipboard.add(value),
      );

      final textOutcome = await service.shareText(
        'https://e621.net/posts/99',
        subject: 'Post #99',
      );
      expect(textOutcome, ShareOutcome.copiedToClipboard);

      final fileOutcome = await service.shareFile(
        filePath: r'C:\Users\artist\Pictures\post_99.png',
        mimeType: 'image/png',
        subject: 'Post #99',
      );
      expect(fileOutcome, ShareOutcome.copiedToClipboard);
      // Native clipboard payloads are not overwritten from Dart.
      expect(clipboard, isEmpty);

      // Missing/unsupported file returns false -> falls back cleanly to clipboard.
      final missingOutcome = await service.shareFile(
        filePath: r'C:\Users\artist\Pictures\missing.bin',
        fallbackCopyText: 'https://e621.net/posts/99',
      );
      expect(missingOutcome, ShareOutcome.copiedToClipboard);
      expect(clipboard, ['https://e621.net/posts/99']);

      expect(calls.map((c) => c.method), [
        'shareText',
        'shareFile',
        'shareFile',
      ]);
      expect(
        (calls[1].arguments as Map)['filePath'],
        r'C:\Users\artist\Pictures\post_99.png',
      );
    });
  });

  group('NetworkStatusService cross-platform parity', () {
    const channel = MethodChannel('org.snuffyslime.e305/network_parity_test');

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('initialize, refresh, and networkChanged handle wifi, mobile/cellular, and offline', () async {
      var reported = 'cellular';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'getNetworkType') {
              return reported;
            }
            return null;
          });

      final service = NetworkStatusService(channel: channel);
      var notifications = 0;
      service.addListener(() => notifications++);

      await service.initialize();
      expect(service.connectionType, NetworkConnectionType.mobile);
      expect(service.isMobileData, isTrue);
      expect(notifications, 1);

      reported = 'none';
      expect(await service.refresh(), NetworkConnectionType.offline);
      expect(service.isOffline, isTrue);
      expect(notifications, 2);

      reported = 'wifi';
      expect(await service.refresh(), NetworkConnectionType.wifi);
      expect(service.isWifi, isTrue);
      expect(notifications, 3);

      // Simulate native-initiated networkChanged push (e.g. GNetworkMonitor / NWPathMonitor).
      const codec = StandardMethodCodec();
      final message = codec.encodeMethodCall(
        const MethodCall('networkChanged', 'metered'),
      );
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(channel.name, message, (_) {});

      expect(service.connectionType, NetworkConnectionType.mobile);
      expect(service.isMobileData, isTrue);
      expect(notifications, 4);

      final offlineMessage = codec.encodeMethodCall(
        const MethodCall('networkChanged', 'offline'),
      );
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(channel.name, offlineMessage, (_) {});
      expect(service.isOffline, isTrue);
      expect(notifications, 5);
    });

    test('fails softly when network_status channel is unregistered', () async {
      final service = NetworkStatusService(
        channel: const MethodChannel(
          'org.snuffyslime.e305/network_unregistered',
        ),
      );
      await service.initialize();
      expect(service.connectionType, NetworkConnectionType.wifi);
      expect(service.isWifi, isTrue);
    });
  });

  group('Non-Android stale background sync parity', () {
    tearDown(() {
      TagSyncScheduler.resetDesktopSyncStateForTesting();
      FollowedTagsSyncScheduler.resetDesktopSyncStateForTesting();
    });

    test('TagSyncScheduler.maybeRunStaleDesktopSync triggers when stale (>24h), respects platform/network/wifiOnly, throttles, and prevents overlap', () async {
      final baseNow = DateTime.utc(2026, 12, 2, 12, 0);
      var currentNow = baseNow;

      SharedPreferences.setMockInitialValues({
        TagDatabaseRepository.lastSyncedAtKey: baseNow
            .subtract(const Duration(hours: 25))
            .toIso8601String(),
      });
      final prefs = await SharedPreferences.getInstance();
      final repo = TagDatabaseRepository(
        prefs: prefs,
        fetchExports: (_) async => const [],
      );
      addTearDown(repo.dispose);

      var syncCalls = 0;
      Future<bool> fakeSync() async {
        syncCalls++;
        return true;
      }

      // Skips on Android (WorkManager owns scheduling), web, or disabled.
      expect(
        await TagSyncScheduler.maybeRunStaleDesktopSync(
          repository: repo,
          isAndroidOverride: true,
          now: () => currentNow,
          triggerSync: fakeSync,
        ),
        isFalse,
      );
      expect(
        await TagSyncScheduler.maybeRunStaleDesktopSync(
          repository: repo,
          isWebOverride: true,
          now: () => currentNow,
          triggerSync: fakeSync,
        ),
        isFalse,
      );
      expect(
        await TagSyncScheduler.maybeRunStaleDesktopSync(
          repository: repo,
          enabled: false,
          isAndroidOverride: false,
          now: () => currentNow,
          triggerSync: fakeSync,
        ),
        isFalse,
      );
      // Skips when offline or on mobile data with wifiOnly = true.
      expect(
        await TagSyncScheduler.maybeRunStaleDesktopSync(
          repository: repo,
          networkType: NetworkConnectionType.offline,
          isAndroidOverride: false,
          now: () => currentNow,
          triggerSync: fakeSync,
        ),
        isFalse,
      );
      expect(
        await TagSyncScheduler.maybeRunStaleDesktopSync(
          repository: repo,
          wifiOnly: true,
          networkType: NetworkConnectionType.mobile,
          isAndroidOverride: false,
          now: () => currentNow,
          triggerSync: fakeSync,
        ),
        isFalse,
      );
      expect(syncCalls, 0);

      // Runs on mobile data when wifiOnly is false and last sync is >24h old.
      expect(
        await TagSyncScheduler.maybeRunStaleDesktopSync(
          repository: repo,
          wifiOnly: false,
          networkType: NetworkConnectionType.mobile,
          isAndroidOverride: false,
          now: () => currentNow,
          triggerSync: fakeSync,
        ),
        isTrue,
      );
      expect(syncCalls, 1);

      // Throttled within minCheckInterval (15 min) even if still stale.
      currentNow = baseNow.add(const Duration(minutes: 5));
      expect(
        await TagSyncScheduler.maybeRunStaleDesktopSync(
          repository: repo,
          networkType: NetworkConnectionType.wifi,
          isAndroidOverride: false,
          now: () => currentNow,
          triggerSync: fakeSync,
        ),
        isFalse,
      );
      expect(syncCalls, 1);

      // Fresh sync (<=24h) after throttle window elapses is skipped.
      currentNow = baseNow.add(const Duration(minutes: 20));
      await prefs.setString(
        TagDatabaseRepository.lastSyncedAtKey,
        currentNow.subtract(const Duration(hours: 12)).toIso8601String(),
      );
      expect(
        await TagSyncScheduler.maybeRunStaleDesktopSync(
          repository: repo,
          networkType: NetworkConnectionType.wifi,
          isAndroidOverride: false,
          now: () => currentNow,
          triggerSync: fakeSync,
        ),
        isFalse,
      );
      expect(syncCalls, 1);

      // Concurrent overlapping run is deduplicated by in-flight guard.
      currentNow = currentNow.add(const Duration(minutes: 20));
      await prefs.remove(TagDatabaseRepository.lastSyncedAtKey);
      final completer = Completer<bool>();
      final first = TagSyncScheduler.maybeRunStaleDesktopSync(
        repository: repo,
        networkType: NetworkConnectionType.wifi,
        isAndroidOverride: false,
        now: () => currentNow,
        triggerSync: () {
          syncCalls++;
          return completer.future;
        },
      );
      final second = TagSyncScheduler.maybeRunStaleDesktopSync(
        repository: repo,
        networkType: NetworkConnectionType.wifi,
        isAndroidOverride: false,
        now: () => currentNow.add(const Duration(hours: 1)),
        triggerSync: fakeSync,
      );
      expect(await second, isFalse);
      completer.complete(true);
      expect(await first, isTrue);
      expect(syncCalls, 2);

      // Errors from sync are swallowed cleanly without wedging in-flight state.
      currentNow = currentNow.add(const Duration(minutes: 20));
      expect(
        await TagSyncScheduler.maybeRunStaleDesktopSync(
          repository: repo,
          networkType: NetworkConnectionType.wifi,
          isAndroidOverride: false,
          now: () => currentNow,
          triggerSync: () async => throw StateError('transient failure'),
        ),
        isFalse,
      );
      currentNow = currentNow.add(const Duration(minutes: 20));
      expect(
        await TagSyncScheduler.maybeRunStaleDesktopSync(
          repository: repo,
          networkType: NetworkConnectionType.wifi,
          isAndroidOverride: false,
          now: () => currentNow,
          triggerSync: fakeSync,
        ),
        isTrue,
      );
      expect(syncCalls, 3);
    });

    test('FollowedTagsSyncScheduler.maybeRunStaleDesktopSync honors configured interval, account presence, network, throttling, and overlap', () async {
      final baseNow = DateTime.utc(2026, 12, 2, 12, 0);
      var currentNow = baseNow;

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accountRepo = AccountRepository(prefs);
      final settingsRepo = SettingsRepository(prefs);
      final apiClient = E621ApiClient();
      final db = FollowedTagsDatabase.inMemory();
      final repo = FollowedTagsRepository(
        accountRepository: accountRepo,
        settingsRepository: settingsRepo,
        apiClient: apiClient,
        database: db,
        now: () => currentNow,
      );
      addTearDown(() {
        repo.dispose();
        db.close();
        apiClient.close();
        accountRepo.dispose();
        settingsRepo.dispose();
      });

      var syncCalls = 0;
      Future<bool> fakeSync() async {
        syncCalls++;
        return true;
      }

      // Skips when no active account is signed in.
      expect(
        await FollowedTagsSyncScheduler.maybeRunStaleDesktopSync(
          repository: repo,
          intervalMinutes: 60,
          isAndroidOverride: false,
          now: () => currentNow,
          triggerSync: fakeSync,
        ),
        isFalse,
      );
      expect(syncCalls, 0);

      final account = await accountRepo.saveAndActivate(
        host: 'https://e926.net',
      );
      await db.open();
      db.saveSyncMeta(
        account.id,
        lastSeenPostId: 42,
        lastSyncedAt: baseNow.subtract(const Duration(minutes: 30)),
      );
      await repo.initialize();

      // Skips when disabled (null/0 interval), Android, web, offline, or fresh (30m <= 60m).
      expect(
        await FollowedTagsSyncScheduler.maybeRunStaleDesktopSync(
          repository: repo,
          intervalMinutes: null,
          isAndroidOverride: false,
          now: () => currentNow,
          triggerSync: fakeSync,
        ),
        isFalse,
      );
      expect(
        await FollowedTagsSyncScheduler.maybeRunStaleDesktopSync(
          repository: repo,
          intervalMinutes: 0,
          isAndroidOverride: false,
          now: () => currentNow,
          triggerSync: fakeSync,
        ),
        isFalse,
      );
      expect(
        await FollowedTagsSyncScheduler.maybeRunStaleDesktopSync(
          repository: repo,
          intervalMinutes: 60,
          isAndroidOverride: true,
          now: () => currentNow,
          triggerSync: fakeSync,
        ),
        isFalse,
      );
      expect(
        await FollowedTagsSyncScheduler.maybeRunStaleDesktopSync(
          repository: repo,
          intervalMinutes: 60,
          isWebOverride: true,
          now: () => currentNow,
          triggerSync: fakeSync,
        ),
        isFalse,
      );
      expect(
        await FollowedTagsSyncScheduler.maybeRunStaleDesktopSync(
          repository: repo,
          intervalMinutes: 60,
          networkType: NetworkConnectionType.offline,
          isAndroidOverride: false,
          now: () => currentNow,
          triggerSync: fakeSync,
        ),
        isFalse,
      );
      expect(
        await FollowedTagsSyncScheduler.maybeRunStaleDesktopSync(
          repository: repo,
          intervalMinutes: 60,
          networkType: NetworkConnectionType.wifi,
          isAndroidOverride: false,
          now: () => currentNow,
          triggerSync: fakeSync,
        ),
        isFalse,
      );
      expect(syncCalls, 0);

      // Once elapsed time exceeds configured 60m interval (65m > 60m), triggers sync.
      currentNow = baseNow.add(const Duration(minutes: 35));
      expect(
        await FollowedTagsSyncScheduler.maybeRunStaleDesktopSync(
          repository: repo,
          intervalMinutes: 60,
          networkType: NetworkConnectionType.wifi,
          isAndroidOverride: false,
          now: () => currentNow,
          triggerSync: fakeSync,
        ),
        isTrue,
      );
      expect(syncCalls, 1);

      // Throttled within 5 min window on rapid resume.
      currentNow = currentNow.add(const Duration(minutes: 2));
      expect(
        await FollowedTagsSyncScheduler.maybeRunStaleDesktopSync(
          repository: repo,
          intervalMinutes: 60,
          networkType: NetworkConnectionType.wifi,
          isAndroidOverride: false,
          now: () => currentNow,
          triggerSync: fakeSync,
        ),
        isFalse,
      );
      expect(syncCalls, 1);

      // After throttle window, concurrent overlapping calls are deduplicated.
      currentNow = currentNow.add(const Duration(minutes: 6));
      final completer = Completer<bool>();
      final first = FollowedTagsSyncScheduler.maybeRunStaleDesktopSync(
        repository: repo,
        intervalMinutes: 60,
        networkType: NetworkConnectionType.wifi,
        isAndroidOverride: false,
        now: () => currentNow,
        triggerSync: () {
          syncCalls++;
          return completer.future;
        },
      );
      final second = FollowedTagsSyncScheduler.maybeRunStaleDesktopSync(
        repository: repo,
        intervalMinutes: 60,
        networkType: NetworkConnectionType.wifi,
        isAndroidOverride: false,
        now: () => currentNow.add(const Duration(minutes: 10)),
        triggerSync: fakeSync,
      );
      expect(await second, isFalse);
      completer.complete(true);
      expect(await first, isTrue);
      expect(syncCalls, 2);
    });
  });
}
