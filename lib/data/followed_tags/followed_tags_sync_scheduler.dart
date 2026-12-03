import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../accounts/account_repository.dart';
import '../api/e621_api_client.dart';
import '../network/network_status_service.dart';
import '../settings/app_settings.dart';
import '../system/completion_notification_service.dart';
import 'followed_tag.dart';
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
    await Future.wait([accountRepository.load(), settingsRepository.load()]);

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
/// WorkManager, handles Android 13+ notification permissions, relays
/// notification-tap navigation into the Followed Tags section, and provides
/// non-blocking stale-sync checks on launch/resume for non-Android platforms
/// (Linux, macOS, Windows, iOS).
class FollowedTagsSyncScheduler {
  static const String periodicTaskUniqueName = 'e305_followed_tags_sync';

  /// Minimum interval between non-Android launch/resume staleness checks to
  /// avoid redundant checks on rapid window focus/resume transitions.
  static const Duration desktopCheckThrottle = Duration(minutes: 5);

  static DateTime? _lastDesktopCheckAt;
  static bool _desktopSyncInFlight = false;

  /// Whether the current platform relies on non-blocking foreground
  /// launch/resume stale-sync checks instead of Android WorkManager.
  static bool isDesktopStaleSyncPlatform({
    bool? isWebOverride,
    bool? isAndroidOverride,
  }) {
    final web = isWebOverride ?? kIsWeb;
    if (web) return false;
    final android = isAndroidOverride ?? Platform.isAndroid;
    return !android;
  }

  /// Returns `true` when [intervalMinutes] is positive and [lastSyncedAt] is
  /// missing or older than the configured interval relative to [now].
  static bool isDesktopSyncStale({
    required DateTime? lastSyncedAt,
    required int? intervalMinutes,
    required DateTime now,
  }) {
    if (intervalMinutes == null || intervalMinutes <= 0) return false;
    final clampedMinutes = intervalMinutes.clamp(
      AppSettings.minFollowedTagsSyncIntervalMinutes,
      AppSettings.maxFollowedTagsSyncIntervalMinutes,
    );
    if (lastSyncedAt == null) return true;
    return now.toUtc().difference(lastSyncedAt.toUtc()) >
        Duration(minutes: clampedMinutes);
  }

  /// Resets in-memory throttle and in-flight state between unit tests.
  @visibleForTesting
  static void resetDesktopSyncStateForTesting() {
    _lastDesktopCheckAt = null;
    _desktopSyncInFlight = false;
  }

  /// Non-blocking launch/resume check for non-Android native platforms
  /// (Linux, macOS, Windows, iOS) where Jetpack WorkManager is unavailable.
  ///
  /// When [enabled] is `true`, [intervalMinutes] is positive, an active account
  /// exists, the device is online, the check is outside [minCheckInterval], and
  /// [repository.lastSyncedAt] is missing or older than [intervalMinutes],
  /// runs [repository.syncNewPosts] asynchronously without interrupting an
  /// active foreground sync.
  ///
  /// When the sync discovers new posts, posts one grouped OS completion
  /// notification through [notifications] (defaults to
  /// [CompletionNotificationService.instance], which is auto-disabled under
  /// `flutter test`).
  ///
  /// Returns `true` when a sync ran and succeeded, or `false` when skipped or
  /// failed.
  static Future<bool> maybeRunStaleDesktopSync({
    required FollowedTagsRepository repository,
    required int? intervalMinutes,
    bool enabled = true,
    NetworkConnectionType? networkType,
    Duration minCheckInterval = desktopCheckThrottle,
    DateTime Function()? now,
    Future<bool> Function()? triggerSync,
    Future<FollowedTagsSyncResult> Function()? syncNewPosts,
    CompletionNotificationService? notifications,
    bool? isWebOverride,
    bool? isAndroidOverride,
  }) async {
    if (!enabled ||
        intervalMinutes == null ||
        intervalMinutes <= 0 ||
        !isDesktopStaleSyncPlatform(
          isWebOverride: isWebOverride,
          isAndroidOverride: isAndroidOverride,
        )) {
      return false;
    }
    if (repository.activeAccount == null) return false;
    if (_desktopSyncInFlight || repository.isSyncing) return false;

    final connection =
        networkType ?? NetworkStatusService.instance.connectionType;
    if (connection == NetworkConnectionType.offline) return false;

    final currentUtc = (now ?? () => DateTime.now().toUtc())().toUtc();
    if (_lastDesktopCheckAt != null &&
        currentUtc.difference(_lastDesktopCheckAt!) < minCheckInterval) {
      return false;
    }

    if (!isDesktopSyncStale(
      lastSyncedAt: repository.lastSyncedAt,
      intervalMinutes: intervalMinutes,
      now: currentUtc,
    )) {
      _lastDesktopCheckAt = currentUtc;
      return false;
    }

    _lastDesktopCheckAt = currentUtc;
    _desktopSyncInFlight = true;
    try {
      if (triggerSync != null) {
        return await triggerSync();
      }
      final result = await (syncNewPosts ?? repository.syncNewPosts)();
      if (result.isSuccess && result.newPostCount > 0) {
        try {
          await (notifications ?? CompletionNotificationService.instance)
              .notifyFollowedTagsSynced(
                newPostCount: result.newPostCount,
                artistPostCounts: result.artistPostCounts,
              );
        } catch (_) {
          // Best-effort OS notification; never fail the sync over it.
        }
      }
      return result.isSuccess;
    } catch (_) {
      return false;
    } finally {
      _desktopSyncInFlight = false;
    }
  }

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
