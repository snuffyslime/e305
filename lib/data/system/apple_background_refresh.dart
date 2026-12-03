import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../accounts/account_repository.dart';
import '../api/e621_api_client.dart';
import '../followed_tags/followed_tags_database.dart';
import '../followed_tags/followed_tags_repository.dart';
import '../followed_tags/followed_tags_sync_scheduler.dart';
import '../network/network_status_service.dart';
import '../settings/app_settings.dart';
import '../tags/tag_database_repository.dart';
import '../tags/tag_sync_scheduler.dart';

/// Channel used by the iOS `BGAppRefreshTask` host
/// (`org.snuffyslime.e305.background_refresh`) to learn when the headless
/// Dart entrypoint finished (`complete({success: bool})`).
const MethodChannel appleBackgroundRefreshChannel = MethodChannel(
  'org.snuffyslime.e305/background_refresh',
);

/// Maps the network type passed by the native host as the first entrypoint
/// argument (`"wifi"`, `"cellular"`, `"none"`) to [NetworkConnectionType].
///
/// Defaults to [NetworkConnectionType.mobile] when unknown so Wi-Fi-only tag
/// database syncs stay conservative on unidentified (possibly metered) links.
@visibleForTesting
NetworkConnectionType parseBackgroundNetworkType(List<String> args) {
  final raw = args.isEmpty ? '' : args.first.trim().toLowerCase();
  return switch (raw) {
    'wifi' || 'ethernet' || 'unmetered' => NetworkConnectionType.wifi,
    'none' || 'offline' => NetworkConnectionType.offline,
    _ => NetworkConnectionType.mobile,
  };
}

/// Headless Dart entry point launched by the iOS `BGAppRefreshTask` handler
/// in `ios/Runner/AppDelegate.swift`.
///
/// Reuses the same non-Android stale-sync paths as desktop launch/resume:
/// 1. [FollowedTagsSyncScheduler.maybeRunStaleDesktopSync] (honors the
///    configured interval and active account, and posts one grouped
///    `UNUserNotificationCenter` summary when new posts are found).
/// 2. [TagSyncScheduler.maybeRunStaleDesktopSync] (`> 24h` stale and
///    Wi-Fi-only constraints).
///
/// Always reports `complete` back to the host so the task is finished
/// promptly, even after failures.
@pragma('vm:entry-point')
Future<void> appleBackgroundRefreshEntrypoint(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  var ok = false;
  AccountRepository? accountRepository;
  SettingsRepository? settingsRepository;
  E621ApiClient? apiClient;
  FollowedTagsDatabase? followedDatabase;
  FollowedTagsRepository? followedRepository;
  TagDatabaseRepository? tagRepository;
  try {
    final networkType = parseBackgroundNetworkType(args);
    final prefs = await SharedPreferences.getInstance();
    accountRepository = AccountRepository(prefs);
    settingsRepository = SettingsRepository(prefs);
    await Future.wait([accountRepository.load(), settingsRepository.load()]);
    final settings = settingsRepository.settings;
    final client = E621ApiClient();
    apiClient = client;

    final interval = settings.followedTagsSyncIntervalMinutes;
    if (networkType != NetworkConnectionType.offline &&
        accountRepository.activeAccount != null &&
        interval != null &&
        interval > 0) {
      followedDatabase = FollowedTagsDatabase();
      followedRepository = FollowedTagsRepository(
        accountRepository: accountRepository,
        settingsRepository: settingsRepository,
        apiClient: client,
        database: followedDatabase,
      );
      await followedRepository.initialize();
      await FollowedTagsSyncScheduler.maybeRunStaleDesktopSync(
        repository: followedRepository,
        intervalMinutes: interval,
        networkType: networkType,
        minCheckInterval: Duration.zero,
      );
    }

    if (networkType != NetworkConnectionType.offline) {
      tagRepository = TagDatabaseRepository(
        prefs: prefs,
        fetchExports: (host) => client.fetchDbExports(host: host),
      );
      await tagRepository.initialize();
      await TagSyncScheduler.maybeRunStaleDesktopSync(
        repository: tagRepository,
        wifiOnly: settings.tagDbWifiOnly,
        networkType: networkType,
        minCheckInterval: Duration.zero,
      );
    }
    ok = true;
  } catch (_) {
    ok = false;
  } finally {
    followedRepository?.dispose();
    tagRepository?.dispose();
    apiClient?.close();
    followedDatabase?.close();
    accountRepository?.dispose();
    settingsRepository?.dispose();
    try {
      await appleBackgroundRefreshChannel.invokeMethod<void>('complete', {
        'success': ok,
      });
    } catch (_) {}
  }
}
