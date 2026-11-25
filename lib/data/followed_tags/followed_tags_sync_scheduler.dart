import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../accounts/account_repository.dart';
import '../api/e621_api_client.dart';
import '../settings/app_settings.dart';
import 'followed_tags_database.dart';
import 'followed_tags_repository.dart';

const MethodChannel _followedSchedulerChannel = MethodChannel(
  'e305/followed_tags_scheduler',
);
const MethodChannel _followedWorkerChannel = MethodChannel(
  'e305/followed_tags_worker',
);

/// Top-level background entry point invoked by Android `FollowedTagsSyncWorker`
/// (Jetpack WorkManager) to check followed tags, update the ongoing sync
/// notification, and show a summary of artists who posted.
@pragma('vm:entry-point')
Future<void> followedTagsBackgroundEntrypoint() async {
  WidgetsFlutterBinding.ensureInitialized();
  var ok = false;
  var newPostCount = 0;
  var artistCounts = <String, int>{};

  FollowedTagsDatabase? database;
  FollowedTagsRepository? repository;
  AccountRepository? accountRepository;
  SettingsRepository? settingsRepository;
  E621ApiClient? apiClient;

  try {
    final prefs = await SharedPreferences.getInstance();
    accountRepository = AccountRepository(prefs);
    settingsRepository = SettingsRepository(prefs);
    await Future.wait([
      accountRepository.load(),
      settingsRepository.load(),
    ]);

    if (accountRepository.activeAccount == null) {
      ok = true;
    } else {
      apiClient = E621ApiClient();
      database = FollowedTagsDatabase();
      repository = FollowedTagsRepository(
        accountRepository: accountRepository,
        settingsRepository: settingsRepository,
        apiClient: apiClient,
        database: database,
      );

      final result = await repository.syncNewPosts(
        onProgress: (progress) {
          _followedWorkerChannel
              .invokeMethod<void>('progress', {
                'completed': progress.completed,
                'total': progress.total,
                'message': progress.statusLabel,
              })
              .catchError((_) {});
        },
      );
      ok = result.isSuccess;
      newPostCount = result.newPostCount;
      artistCounts = result.artistPostCounts;
    }
  } catch (_) {
    ok = false;
  } finally {
    repository?.dispose();
    apiClient?.close();
    database?.close();
    accountRepository?.dispose();
    settingsRepository?.dispose();
    try {
      await _followedWorkerChannel.invokeMethod<void>('complete', {
        'success': ok,
        'newPostCount': newPostCount,
        'artistCounts': artistCounts,
      });
    } catch (_) {}
  }
}

/// Schedules periodic Android background followed-tag sync via Jetpack
/// WorkManager, handles Android 13+ notification permissions, and relays
/// notification-tap navigation into the Followed Tags section.
class FollowedTagsSyncScheduler {
  static const String periodicTaskUniqueName = 'e305_followed_tags_sync';

  /// Schedules or cancels periodic background sync on Android.
  ///
  /// Passing `null` or `<= 0` cancels background sync. Otherwise clamps to
  /// Android WorkManager's minimum of `15` minutes.
  static Future<void> schedule({
    required int? intervalMinutes,
    bool replaceExisting = true,
  }) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      if (intervalMinutes == null || intervalMinutes <= 0) {
        await _followedSchedulerChannel.invokeMethod<void>('cancel');
        return;
      }
      final clamped = intervalMinutes.clamp(
        AppSettings.minFollowedTagsSyncIntervalMinutes,
        AppSettings.maxFollowedTagsSyncIntervalMinutes,
      );
      await _followedSchedulerChannel.invokeMethod<void>('schedule', {
        'intervalMinutes': clamped,
        'replaceExisting': replaceExisting,
      });
    } on MissingPluginException {
      // Safe no-op in headless/test environments without the Android host.
    }
  }

  /// Requests Android 13+ (`POST_NOTIFICATIONS`) runtime permission when
  /// enabling background sync notifications. Returns `true` on platforms or
  /// Android API levels that do not require an explicit runtime prompt.
  static Future<bool> requestNotificationPermission() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      final granted = await _followedSchedulerChannel.invokeMethod<bool>(
        'requestNotificationPermission',
      );
      return granted ?? true;
    } on MissingPluginException {
      return true;
    }
  }

  /// Reads and clears any pending section target set by tapping a notification
  /// when launching the app cold.
  static Future<String?> consumeInitialSection() async {
    if (kIsWeb || !Platform.isAndroid) return null;
    try {
      return await _followedSchedulerChannel.invokeMethod<String>(
        'consumeInitialSection',
      );
    } on MissingPluginException {
      return null;
    }
  }

  /// Registers a callback invoked when the user taps a followed-tags
  /// notification while the app is already running.
  static void setOnOpenSection(void Function(String section)? callback) {
    if (kIsWeb || !Platform.isAndroid) return;
    if (callback == null) {
      _followedSchedulerChannel.setMethodCallHandler(null);
      return;
    }
    _followedSchedulerChannel.setMethodCallHandler((call) async {
      if (call.method == 'openSection') {
        final section = call.arguments as String?;
        if (section != null && section.isNotEmpty) {
          callback(section);
        }
      }
    });
  }
}
