import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/e621_api_client.dart';
import 'tag_database_repository.dart';

const MethodChannel _schedulerChannel = MethodChannel('e305/tag_sync_scheduler');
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
/// export).
class TagSyncScheduler {
  static const String nightlyTaskUniqueName = 'e305_nightly_tag_db_sync';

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
    final delayMinutes = delayUntilNextSyncWindow(
      DateTime.now().toUtc(),
    ).inMinutes;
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
