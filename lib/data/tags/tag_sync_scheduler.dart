import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/e621_api_client.dart';
import '../network/network_status_service.dart';
import 'tag_database_repository.dart';

const MethodChannel _schedulerChannel = MethodChannel(
  'e305/tag_sync_scheduler',
);
const MethodChannel _workerChannel = MethodChannel('e305/tag_sync_worker');

/// Top-level background entry point invoked by Android `TagSyncWorker`
/// (Jetpack WorkManager) during the nightly tag database sync window.
@pragma('vm:entry-point')
Future<void> tagSyncBackgroundEntrypoint() async {
  WidgetsFlutterBinding.ensureInitialized();
  var ok = false;
  E621ApiClient? apiClient;
  TagDatabaseRepository? repo;
  try {
    final prefs = await SharedPreferences.getInstance();
    final client = E621ApiClient();
    apiClient = client;
    repo = TagDatabaseRepository(
      prefs: prefs,
      fetchExports: (host) => client.fetchDbExports(host: host),
    );
    await repo.initialize();
    ok = await repo.syncNow();
  } catch (_) {
    ok = false;
  } finally {
    repo?.dispose();
    apiClient?.close();
    try {
      await _workerChannel.invokeMethod<void>('complete', {'success': ok});
    } catch (_) {}
  }
}

/// Schedules automatic nightly tag database updates on Android via Jetpack
/// WorkManager targeting `04:30 UTC` (shortly after e621's `04:00 UTC` daily
/// export), and provides non-blocking stale-sync checks on launch/resume for
/// non-Android platforms (Linux, macOS, Windows, iOS).
class TagSyncScheduler {
  static const String nightlyTaskUniqueName = 'e305_nightly_tag_db_sync';

  /// Threshold after which a non-Android launch/resume check considers the
  /// local tag database stale and triggers a background refresh.
  static const Duration desktopStaleThreshold = Duration(hours: 24);

  /// Minimum interval between non-Android launch/resume staleness checks to
  /// avoid redundant checks on rapid window focus/resume transitions.
  static const Duration desktopCheckThrottle = Duration(minutes: 15);

  static DateTime? _lastDesktopCheckAt;
  static bool _desktopSyncInFlight = false;

  /// Whether the current process is executing under `flutter test`.
  static bool get isRunningInFlutterTest =>
      !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');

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

  /// Returns `true` when [lastSyncedAt] is missing or older than [threshold]
  /// relative to [now].
  static bool isDesktopSyncStale({
    required DateTime? lastSyncedAt,
    required DateTime now,
    Duration threshold = desktopStaleThreshold,
  }) {
    if (lastSyncedAt == null) return true;
    return now.toUtc().difference(lastSyncedAt.toUtc()) > threshold;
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
  /// When [enabled] is `true`, network conditions permit syncing (not offline,
  /// and not metered/mobile data when [wifiOnly] is `true`), the check is
  /// outside [minCheckInterval], and the last sync is missing or older than
  /// [staleThreshold] (`> 24h` by default), runs [repository.syncNow]
  /// asynchronously.
  ///
  /// Returns `true` when a sync ran and succeeded, or `false` when skipped or
  /// failed.
  static Future<bool> maybeRunStaleDesktopSync({
    required TagDatabaseRepository repository,
    bool enabled = true,
    bool wifiOnly = true,
    NetworkConnectionType? networkType,
    Duration staleThreshold = desktopStaleThreshold,
    Duration minCheckInterval = desktopCheckThrottle,
    DateTime Function()? now,
    Future<bool> Function()? triggerSync,
    bool? isWebOverride,
    bool? isAndroidOverride,
  }) async {
    if (!enabled ||
        !isDesktopStaleSyncPlatform(
          isWebOverride: isWebOverride,
          isAndroidOverride: isAndroidOverride,
        )) {
      return false;
    }
    if (_desktopSyncInFlight || repository.state.isSyncing) {
      return false;
    }

    final connection =
        networkType ?? NetworkStatusService.instance.connectionType;
    if (connection == NetworkConnectionType.offline) return false;
    if (wifiOnly && connection == NetworkConnectionType.mobile) return false;

    final currentUtc = (now ?? () => DateTime.now().toUtc())().toUtc();
    if (_lastDesktopCheckAt != null &&
        currentUtc.difference(_lastDesktopCheckAt!) < minCheckInterval) {
      return false;
    }

    final persistedRaw = repository.prefs.getString(
      TagDatabaseRepository.lastSyncedAtKey,
    );
    final lastSyncedAt =
        repository.state.lastSyncedAt ??
        (persistedRaw != null ? DateTime.tryParse(persistedRaw) : null);
    if (!isDesktopSyncStale(
      lastSyncedAt: lastSyncedAt,
      now: currentUtc,
      threshold: staleThreshold,
    )) {
      _lastDesktopCheckAt = currentUtc;
      return false;
    }

    _lastDesktopCheckAt = currentUtc;
    _desktopSyncInFlight = true;
    try {
      final syncCall = triggerSync ?? () => repository.syncNow();
      return await syncCall();
    } catch (_) {
      return false;
    } finally {
      _desktopSyncInFlight = false;
    }
  }

  /// Computes the duration from [nowUtc] until the next daily `04:30 UTC` window.
  static Duration delayUntilNextSyncWindow(DateTime nowUtc) {
    final utc = nowUtc.toUtc();
    var target = DateTime.utc(utc.year, utc.month, utc.day, 4, 30);
    if (!target.isAfter(utc)) {
      target = target.add(const Duration(days: 1));
    }
    return target.difference(utc);
  }

  /// Registers the nightly periodic sync task on Android (`KEEP` policy).
  /// No-op on desktop/web/tests where `Platform.isAndroid` is `false`.
  static Future<void> initializeAndSchedule({required bool wifiOnly}) =>
      _schedule(wifiOnly: wifiOnly, replaceExisting: false);

  /// Updates the scheduled periodic sync constraints (`UPDATE` policy) when
  /// the user toggles Wi-Fi-only in Settings.
  static Future<void> reschedule({required bool wifiOnly}) =>
      _schedule(wifiOnly: wifiOnly, replaceExisting: true);

  static Future<void> _schedule({
    required bool wifiOnly,
    required bool replaceExisting,
  }) async {
    if (kIsWeb || !Platform.isAndroid) return;
    final delayMinutes = delayUntilNextSyncWindow(DateTime.now().toUtc())
        .inMinutes;
    try {
      await _schedulerChannel.invokeMethod<void>('schedule', {
        'wifiOnly': wifiOnly,
        'initialDelayMinutes': delayMinutes > 0 ? delayMinutes : 1,
        'replaceExisting': replaceExisting,
      });
    } on MissingPluginException {
      // Safe no-op in headless/test environments without the Android host.
    }
  }
}
