import 'dart:convert';
import 'dart:io';

import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/backup/backup_service.dart';
import 'package:e305/data/blacklist/blacklist_repository.dart';
import 'package:e305/data/followed_tags/followed_tag.dart';
import 'package:e305/data/followed_tags/followed_tags_database.dart';
import 'package:e305/data/followed_tags/followed_tags_repository.dart';
import 'package:e305/data/history/view_history_database.dart';
import 'package:e305/data/history/view_history_repository.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/security/secure_secret_store.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/data/storage/app_storage_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

PostSummary _samplePost(int id) => PostSummary(
  id: id,
  fileExt: 'png',
  width: 800,
  height: 600,
  duration: null,
  previewUrl: 'https://static1.e926.net/data/preview/$id.jpg',
  previewWebp: null,
  sampleUrl: 'https://static1.e926.net/data/sample/$id.jpg',
  fileUrl: 'https://static1.e926.net/data/$id.png',
  score: 42,
  favCount: 15,
  isFavorited: false,
  rating: 's',
);

void main() {
  group('BackupService', () {
    late Directory tempRoot;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('e305_backup_test_');
    });

    tearDown(() async {
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('creates a single fixed-name backup file and excludes API keys by default', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accountRepo = AccountRepository(prefs);
      await accountRepo.load();
      await accountRepo.saveAndActivate(
        host: 'https://e621.net',
        username: 'alice',
        apiKey: 'super-secret-api-key',
      );
      final settingsRepo = SettingsRepository(prefs);
      await settingsRepo.load();

      final customBackupDir = Directory('${tempRoot.path}/custom_backups');
      await settingsRepo.setBackupDirectory(customBackupDir.path);
      await settingsRepo.setGridColumns(4);
      await settingsRepo.setUpvoteOnFavorite(true);
      await settingsRepo.setDownloadFilenameTemplate('{artist}-{id}');
      await settingsRepo.setFollowedTagsSyncMode(FollowedTagsSyncMode.local);

      final apiClient = E621ApiClient(
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      final followedDb = FollowedTagsDatabase.inMemory();
      final followedRepo = FollowedTagsRepository(
        accountRepository: accountRepo,
        settingsRepository: settingsRepo,
        apiClient: apiClient,
        database: followedDb,
      );
      await followedRepo.initialize();
      await followedRepo.followTag('canid');
      await followedRepo.followTag('forest');

      final historyDb = ViewHistoryDatabase.inMemory();
      final historyRepo = ViewHistoryRepository(
        accountRepository: accountRepo,
        database: historyDb,
      );
      await historyRepo.initialize();
      await historyRepo.recordView(_samplePost(1001));
      await historyRepo.recordView(_samplePost(1002));

      final storage = DefaultAppStorageService(
        platformOverride: TargetPlatform.linux,
        documentsDirResolver: () async => tempRoot,
      );
      final service = BackupService(
        accountRepository: accountRepo,
        settingsRepository: settingsRepo,
        followedTagsRepository: followedRepo,
        viewHistoryRepository: historyRepo,
        storageService: storage,
      );

      // Default must exclude API keys.
      expect(settingsRepo.settings.includeApiKeysInBackup, isFalse);

      final first = await service.createBackup();
      expect(first.fileName, BackupService.backupFileName);
      expect(first.includedApiKeys, isFalse);
      expect(first.accountCount, 1);
      expect(first.historyCount, 2);
      expect(first.followedTagsCount, 2);

      // Run a second backup -> must overwrite the SAME single fixed file (no duplicates).
      await historyRepo.recordView(_samplePost(1003));
      final second = await service.createBackup();
      expect(second.historyCount, 3);

      final files = customBackupDir.listSync().whereType<File>().toList();
      expect(files.length, 1);
      expect(files.single.path.endsWith(BackupService.backupFileName), isTrue);

      final rawJson =
          jsonDecode(await files.single.readAsString()) as Map<String, dynamic>;
      expect(rawJson['include_api_keys'], isFalse);
      final exportedAccounts = rawJson['accounts'] as List;
      expect(exportedAccounts.length, 1);
      final firstAcc = exportedAccounts.first as Map<String, dynamic>;
      expect(firstAcc['host'], 'https://e621.net');
      expect(firstAcc['username'], 'alice');
      expect(firstAcc['apiKey'], isNull);

      followedRepo.dispose();
      historyRepo.dispose();
      followedDb.close();
      accountRepo.dispose();
      settingsRepo.dispose();
    });

    test('round-trips settings, accounts (with API keys when enabled), history, and followed tags onto a fresh state', () async {
      final backupDir = Directory('${tempRoot.path}/portable_backup');

      // --- Device A: create backup with API keys enabled ---
      SharedPreferences.setMockInitialValues({});
      final prefsA = await SharedPreferences.getInstance();
      final accountsA = AccountRepository(prefsA);
      await accountsA.load();
      await accountsA.saveAndActivate(
        host: 'https://e621.net',
        username: 'bob',
        apiKey: 'bob-secret-key',
      );
      final settingsA = SettingsRepository(prefsA);
      await settingsA.load();
      await settingsA.setBackupDirectory(backupDir.path);
      await settingsA.setIncludeApiKeysInBackup(true);
      await settingsA.setGridColumns(3);
      await settingsA.setThemeMode(AppThemeMode.dark);
      await settingsA.setDoubleTapAction(DoubleTapAction.upvote);
      await settingsA.setUpvoteOnFavorite(true);
      await settingsA.setDownloadOnFavorite(true);
      await settingsA.setVideoLongPressSpeed(2.5);
      await settingsA.setShowNewPostPills(false);
      await settingsA.setAutoRotateWidescreenVideos(true);
      await settingsA.setAutoRotateWidescreenImages(true);
      await settingsA.setDownloadDirectory('/custom/media/dir');
      await settingsA.setDownloadFilenameTemplate('{artist}-{id}_{score}');
      await settingsA.setFollowedTagsSyncMode(FollowedTagsSyncMode.local);

      final apiClient = E621ApiClient(
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      final followedDbA = FollowedTagsDatabase.inMemory();
      final followedA = FollowedTagsRepository(
        accountRepository: accountsA,
        settingsRepository: settingsA,
        apiClient: apiClient,
        database: followedDbA,
      );
      await followedA.initialize();
      await followedA.followTag('fox');
      await followedA.followTag('landscape');

      final historyDbA = ViewHistoryDatabase.inMemory();
      final historyA = ViewHistoryRepository(
        accountRepository: accountsA,
        database: historyDbA,
      );
      await historyA.initialize();
      await historyA.recordView(_samplePost(9001));

      final storage = DefaultAppStorageService(
        platformOverride: TargetPlatform.linux,
        documentsDirResolver: () async => tempRoot,
      );
      final serviceA = BackupService(
        accountRepository: accountsA,
        settingsRepository: settingsA,
        followedTagsRepository: followedA,
        viewHistoryRepository: historyA,
        storageService: storage,
      );

      final backupResult = await serviceA.createBackup();
      expect(backupResult.includedApiKeys, isTrue);

      followedA.dispose();
      historyA.dispose();
      followedDbA.close();
      accountsA.dispose();
      settingsA.dispose();

      // --- Device B: clean slate -> restore from backupDir ---
      SharedPreferences.setMockInitialValues({});
      final prefsB = await SharedPreferences.getInstance();
      final accountsB = AccountRepository(prefsB);
      await accountsB.load();
      final settingsB = SettingsRepository(prefsB);
      await settingsB.load();
      await settingsB.setBackupDirectory(backupDir.path);
      await settingsB.setFollowedTagsSyncMode(FollowedTagsSyncMode.local);

      final followedDbB = FollowedTagsDatabase.inMemory();
      final followedB = FollowedTagsRepository(
        accountRepository: accountsB,
        settingsRepository: settingsB,
        apiClient: apiClient,
        database: followedDbB,
      );
      await followedB.initialize();

      final historyDbB = ViewHistoryDatabase.inMemory();
      final historyB = ViewHistoryRepository(
        accountRepository: accountsB,
        database: historyDbB,
      );
      await historyB.initialize();

      final serviceB = BackupService(
        accountRepository: accountsB,
        settingsRepository: settingsB,
        followedTagsRepository: followedB,
        viewHistoryRepository: historyB,
        storageService: storage,
      );

      final restoreResult = await serviceB.restoreBackup();
      expect(restoreResult.accountsRestored, 1);
      expect(restoreResult.accountsMissingApiKey, 0);
      expect(restoreResult.historyRestored, 1);
      expect(restoreResult.followedTagsRestored, 2);
      expect(restoreResult.includedApiKeys, isTrue);

      // Verify restored credentials & settings & databases!
      expect(accountsB.activeAccount?.host, 'https://e621.net');
      expect(accountsB.activeAccount?.username, 'bob');
      expect(accountsB.activeAccount?.apiKey, 'bob-secret-key');
      expect(settingsB.settings.gridColumns, 3);
      expect(settingsB.settings.themeMode, AppThemeMode.dark);
      expect(settingsB.settings.doubleTapAction, DoubleTapAction.upvote);
      expect(settingsB.settings.upvoteOnFavorite, isTrue);
      expect(settingsB.settings.downloadOnFavorite, isTrue);
      expect(settingsB.settings.videoLongPressSpeed, 2.5);
      expect(settingsB.settings.showNewPostPills, isFalse);
      expect(settingsB.settings.autoRotateWidescreenVideos, isTrue);
      expect(settingsB.settings.autoRotateWidescreenImages, isTrue);
      // Local device downloadDirectory must NOT be overwritten by untrusted backup paths.
      expect(settingsB.settings.downloadDirectory, isNull);
      expect(
        settingsB.settings.downloadFilenameTemplate,
        '{artist}-{id}_{score}',
      );
      expect(historyB.entryCount, 1);
      final restoredHistory = await historyB.fetchHistoryPage(
        page: 1,
        limit: 10,
      );
      expect(restoredHistory.map((p) => p.id), [9001]);
      expect(followedB.tags.map((t) => t.name), ['fox', 'landscape']);

      followedB.dispose();
      historyB.dispose();
      followedDbB.close();
      accountsB.dispose();
      settingsB.dispose();
    });

    test('restoring a backup without API keys preserves local API keys on same device and flags missing keys on fresh device', () async {
      final backupDir = Directory('${tempRoot.path}/no_key_backup');
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      await accounts.load();
      await accounts.saveAndActivate(
        host: 'https://e621.net',
        username: 'carol',
        apiKey: 'carol-secret',
      );
      final settings = SettingsRepository(prefs);
      await settings.load();
      await settings.setBackupDirectory(backupDir.path);
      await settings.setFollowedTagsSyncMode(FollowedTagsSyncMode.local);

      final apiClient = E621ApiClient(
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      final followedDb = FollowedTagsDatabase.inMemory();
      final followed = FollowedTagsRepository(
        accountRepository: accounts,
        settingsRepository: settings,
        apiClient: apiClient,
        database: followedDb,
      );
      await followed.initialize();
      await followed.followTag('wolf');

      final historyDb = ViewHistoryDatabase.inMemory();
      final history = ViewHistoryRepository(
        accountRepository: accounts,
        database: historyDb,
      );
      await history.initialize();
      await history.recordView(_samplePost(3001));

      final storage = DefaultAppStorageService(
        platformOverride: TargetPlatform.linux,
        documentsDirResolver: () async => tempRoot,
      );
      final service = BackupService(
        accountRepository: accounts,
        settingsRepository: settings,
        followedTagsRepository: followed,
        viewHistoryRepository: history,
        storageService: storage,
      );

      await service.createBackup();

      // Same device restore: existing local API key is preserved!
      final sameDevice = await service.restoreBackup();
      expect(sameDevice.accountsMissingApiKey, 0);
      expect(accounts.activeAccount?.apiKey, 'carol-secret');

      followed.dispose();
      history.dispose();
      followedDb.close();
      accounts.dispose();
      settings.dispose();

      // Fresh device restore: reports 1 account missing API key, still restores history & followed tags!
      SharedPreferences.setMockInitialValues({});
      final freshPrefs = await SharedPreferences.getInstance();
      final freshAccounts = AccountRepository(freshPrefs);
      await freshAccounts.load();
      final freshSettings = SettingsRepository(freshPrefs);
      await freshSettings.load();
      await freshSettings.setBackupDirectory(backupDir.path);
      final freshFollowedDb = FollowedTagsDatabase.inMemory();
      final freshFollowed = FollowedTagsRepository(
        accountRepository: freshAccounts,
        settingsRepository: freshSettings,
        apiClient: apiClient,
        database: freshFollowedDb,
      );
      await freshFollowed.initialize();
      final freshHistoryDb = ViewHistoryDatabase.inMemory();
      final freshHistory = ViewHistoryRepository(
        accountRepository: freshAccounts,
        database: freshHistoryDb,
      );
      await freshHistory.initialize();
      final freshService = BackupService(
        accountRepository: freshAccounts,
        settingsRepository: freshSettings,
        followedTagsRepository: freshFollowed,
        viewHistoryRepository: freshHistory,
        storageService: storage,
      );

      final freshRestore = await freshService.restoreBackup();
      expect(freshRestore.accountsRestored, 1);
      expect(freshRestore.accountsMissingApiKey, 1);
      expect(freshAccounts.activeAccount?.isAnonymous, isTrue);
      expect(freshHistory.entryCount, 1);
      expect(freshFollowed.tags.map((t) => t.name), ['wolf']);

      freshFollowed.dispose();
      freshHistory.dispose();
      freshFollowedDb.close();
      freshAccounts.dispose();
      freshSettings.dispose();
    });

    test('round-trips blacklist rules, displayMode, enabled, localOnly, and cached userIds onto fresh state and handles legacy backups', () async {
      final backupDir = Directory('${tempRoot.path}/blacklist_backup');

      // --- Device A: configure blacklist across multiple accounts ---
      SharedPreferences.setMockInitialValues({});
      final prefsA = await SharedPreferences.getInstance();
      final accountsA = AccountRepository(prefsA);
      await accountsA.load();
      final acctBob = await accountsA.saveAndActivate(
        host: 'https://e621.net',
        username: 'bob',
        apiKey: 'bob-key',
      );
      final acctAnon = await accountsA.saveAndActivate(
        host: 'https://e926.net',
      );
      await accountsA.activate(acctBob.id);

      final settingsA = SettingsRepository(prefsA);
      await settingsA.load();
      await settingsA.setBackupDirectory(backupDir.path);
      await settingsA.setIncludeApiKeysInBackup(true);
      await settingsA.setFollowedTagsSyncMode(FollowedTagsSyncMode.local);

      final apiClient = E621ApiClient(
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      final followedDbA = FollowedTagsDatabase.inMemory();
      final followedA = FollowedTagsRepository(
        accountRepository: accountsA,
        settingsRepository: settingsA,
        apiClient: apiClient,
        database: followedDbA,
      );
      await followedA.initialize();
      final historyDbA = ViewHistoryDatabase.inMemory();
      final historyA = ViewHistoryRepository(
        accountRepository: accountsA,
        database: historyDbA,
      );
      await historyA.initialize();

      final blacklistA = BlacklistRepository(prefsA);
      await blacklistA.load(account: acctBob);
      await blacklistA.setEnabled(false);
      await blacklistA.setDisplayMode(BlacklistDisplayMode.blur);
      await blacklistA.setLocalOnly(true);
      await blacklistA.saveRules(acctAnon, 'politics', syncToServer: false);
      await blacklistA.saveRules(
        acctBob,
        'gore\nfox feral',
        syncToServer: false,
      );
      await blacklistA.applyServerSettings(
        acctBob,
        blacklistedTags: 'ignored',
        userId: 777,
      );

      final storage = DefaultAppStorageService(
        platformOverride: TargetPlatform.linux,
        documentsDirResolver: () async => tempRoot,
      );
      final serviceA = BackupService(
        accountRepository: accountsA,
        settingsRepository: settingsA,
        followedTagsRepository: followedA,
        viewHistoryRepository: historyA,
        storageService: storage,
        blacklistRepository: blacklistA,
        prefs: prefsA,
      );

      final createRes = await serviceA.createBackup();
      expect(createRes.blacklistAccountCount, 2);

      blacklistA.dispose();
      followedA.dispose();
      historyA.dispose();
      followedDbA.close();
      accountsA.dispose();
      settingsA.dispose();

      // --- Device B: clean slate with live BlacklistRepository ---
      SharedPreferences.setMockInitialValues({});
      final prefsB = await SharedPreferences.getInstance();
      final accountsB = AccountRepository(prefsB);
      await accountsB.load();
      final settingsB = SettingsRepository(prefsB);
      await settingsB.load();
      await settingsB.setBackupDirectory(backupDir.path);
      await settingsB.setFollowedTagsSyncMode(FollowedTagsSyncMode.local);

      final followedDbB = FollowedTagsDatabase.inMemory();
      final followedB = FollowedTagsRepository(
        accountRepository: accountsB,
        settingsRepository: settingsB,
        apiClient: apiClient,
        database: followedDbB,
      );
      await followedB.initialize();
      final historyDbB = ViewHistoryDatabase.inMemory();
      final historyB = ViewHistoryRepository(
        accountRepository: accountsB,
        database: historyDbB,
      );
      await historyB.initialize();

      final blacklistB = BlacklistRepository(prefsB);
      var blacklistNotified = 0;
      blacklistB.addListener(() => blacklistNotified++);

      final serviceB = BackupService(
        accountRepository: accountsB,
        settingsRepository: settingsB,
        followedTagsRepository: followedB,
        viewHistoryRepository: historyB,
        storageService: storage,
        blacklistRepository: blacklistB,
        prefs: prefsB,
      );

      final restoreRes = await serviceB.restoreBackup();
      expect(restoreRes.blacklistAccountsRestored, 2);
      expect(restoreRes.buildSummaryMessage(), contains('2 blacklists'));
      expect(blacklistNotified, greaterThanOrEqualTo(1));
      expect(blacklistB.enabled, isFalse);
      expect(blacklistB.displayMode, BlacklistDisplayMode.blur);
      expect(blacklistB.localOnly, isTrue);
      expect(blacklistB.rawRules, 'gore\nfox feral');
      expect(blacklistB.rawRulesForAccount(acctAnon.id), 'politics');
      expect(prefsB.getInt('e305.blacklist.user_id.${acctBob.id}'), 777);

      // --- Legacy backup without 'blacklist' key preserves existing blacklist ---
      final backupFile = File(
        '${backupDir.path}/${BackupService.backupFileName}',
      );
      final rawJson =
          jsonDecode(await backupFile.readAsString()) as Map<String, dynamic>;
      rawJson.remove('blacklist');
      await backupFile.writeAsString(jsonEncode(rawJson));

      final legacyRes = await serviceB.restoreBackup();
      expect(legacyRes.blacklistAccountsRestored, 0);
      expect(blacklistB.enabled, isFalse);
      expect(blacklistB.displayMode, BlacklistDisplayMode.blur);
      expect(blacklistB.localOnly, isTrue);
      expect(blacklistB.rawRules, 'gore\nfox feral');

      blacklistB.dispose();
      followedB.dispose();
      historyB.dispose();
      followedDbB.close();
      accountsB.dispose();
      settingsB.dispose();
    });

    test('round-trips blacklist via SharedPreferences fallback when blacklistRepository is null and tolerates malformed blacklist payloads', () async {
      final backupDir = Directory('${tempRoot.path}/fallback_blacklist_backup');

      // --- Device A: persist blacklist keys in SharedPreferences without injecting BlacklistRepository ---
      SharedPreferences.setMockInitialValues({});
      final prefsA = await SharedPreferences.getInstance();
      final accountsA = AccountRepository(prefsA);
      await accountsA.load();
      final acctBob = await accountsA.saveAndActivate(
        host: 'https://e621.net',
        username: 'bob',
        apiKey: 'bob-key',
      );
      final acctAnon = await accountsA.saveAndActivate(
        host: 'https://e926.net',
      );
      await accountsA.activate(acctBob.id);

      final settingsA = SettingsRepository(prefsA);
      await settingsA.load();
      await settingsA.setBackupDirectory(backupDir.path);
      await settingsA.setIncludeApiKeysInBackup(true);
      await settingsA.setFollowedTagsSyncMode(FollowedTagsSyncMode.local);

      await prefsA.setBool('e305.blacklist.enabled', false);
      await prefsA.setString('e305.blacklist.display_mode', 'blur');
      await prefsA.setBool('e305.blacklist.local_only', true);
      await prefsA.setString(
        BlacklistRepository.rulesStorageKey(acctBob.id),
        'gore\r\nfox feral',
      );
      await prefsA.setString(
        BlacklistRepository.rulesStorageKey(acctAnon.id),
        'politics',
      );
      await prefsA.setInt('e305.blacklist.user_id.${acctBob.id}', 5150);

      final apiClient = E621ApiClient(
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      final followedDbA = FollowedTagsDatabase.inMemory();
      final followedA = FollowedTagsRepository(
        accountRepository: accountsA,
        settingsRepository: settingsA,
        apiClient: apiClient,
        database: followedDbA,
      );
      await followedA.initialize();
      final historyDbA = ViewHistoryDatabase.inMemory();
      final historyA = ViewHistoryRepository(
        accountRepository: accountsA,
        database: historyDbA,
      );
      await historyA.initialize();

      final storage = DefaultAppStorageService(
        platformOverride: TargetPlatform.linux,
        documentsDirResolver: () async => tempRoot,
      );
      final serviceA = BackupService(
        accountRepository: accountsA,
        settingsRepository: settingsA,
        followedTagsRepository: followedA,
        viewHistoryRepository: historyA,
        storageService: storage,
        prefs: prefsA,
      );

      final createRes = await serviceA.createBackup();
      expect(createRes.blacklistAccountCount, 2);

      followedA.dispose();
      historyA.dispose();
      followedDbA.close();
      accountsA.dispose();
      settingsA.dispose();

      // --- Device B: clean slate with stale blacklist keys and blacklistRepository: null ---
      SharedPreferences.setMockInitialValues({
        'e305.blacklist.rules.stale_acct': 'stale_rule',
        'e305.blacklist.user_id.stale_acct': 999,
      });
      final prefsB = await SharedPreferences.getInstance();
      final accountsB = AccountRepository(prefsB);
      await accountsB.load();
      final settingsB = SettingsRepository(prefsB);
      await settingsB.load();
      await settingsB.setBackupDirectory(backupDir.path);
      await settingsB.setFollowedTagsSyncMode(FollowedTagsSyncMode.local);

      final followedDbB = FollowedTagsDatabase.inMemory();
      final followedB = FollowedTagsRepository(
        accountRepository: accountsB,
        settingsRepository: settingsB,
        apiClient: apiClient,
        database: followedDbB,
      );
      await followedB.initialize();
      final historyDbB = ViewHistoryDatabase.inMemory();
      final historyB = ViewHistoryRepository(
        accountRepository: accountsB,
        database: historyDbB,
      );
      await historyB.initialize();

      final serviceB = BackupService(
        accountRepository: accountsB,
        settingsRepository: settingsB,
        followedTagsRepository: followedB,
        viewHistoryRepository: historyB,
        storageService: storage,
        prefs: prefsB,
      );

      final restoreRes = await serviceB.restoreBackup();
      expect(restoreRes.blacklistAccountsRestored, 2);
      expect(prefsB.getBool('e305.blacklist.enabled'), isFalse);
      expect(prefsB.getString('e305.blacklist.display_mode'), 'blur');
      expect(prefsB.getBool('e305.blacklist.local_only'), isTrue);
      expect(
        prefsB.getString(BlacklistRepository.rulesStorageKey(acctBob.id)),
        'gore\nfox feral',
      );
      expect(
        prefsB.getString(BlacklistRepository.rulesStorageKey(acctAnon.id)),
        'politics',
      );
      expect(prefsB.getInt('e305.blacklist.user_id.${acctBob.id}'), 5150);
      expect(prefsB.getString('e305.blacklist.rules.stale_acct'), isNull);
      expect(prefsB.getInt('e305.blacklist.user_id.stale_acct'), isNull);

      // --- Malformed 'blacklist' payloads do not crash restoreBackup() ---
      final backupFile = File(
        '${backupDir.path}/${BackupService.backupFileName}',
      );
      final rawJson =
          jsonDecode(await backupFile.readAsString()) as Map<String, dynamic>;

      // Case 1: 'blacklist' is not a Map.
      rawJson['blacklist'] = 'not_a_map';
      await backupFile.writeAsString(jsonEncode(rawJson));
      final nonMapRes = await serviceB.restoreBackup();
      expect(nonMapRes.blacklistAccountsRestored, 0);

      // Case 2: 'blacklist' has invalid nested field types and unknown display_mode.
      rawJson['blacklist'] = {
        'enabled': 'yes',
        'display_mode': 'invalid_mode',
        'local_only': 123,
        'rules_by_account': ['not_a_map'],
        'user_ids_by_account': {
          'bad_neg': -5,
          'bad_str': 'abc',
          '': 10,
          'good_acct': 88,
        },
      };
      await backupFile.writeAsString(jsonEncode(rawJson));
      final malformedFieldsRes = await serviceB.restoreBackup();
      expect(malformedFieldsRes.blacklistAccountsRestored, 1);
      expect(prefsB.getString('e305.blacklist.display_mode'), 'hide');
      expect(prefsB.getInt('e305.blacklist.user_id.good_acct'), 88);
      expect(prefsB.getInt('e305.blacklist.user_id.bad_neg'), isNull);
      expect(prefsB.getInt('e305.blacklist.user_id.bad_str'), isNull);

      followedB.dispose();
      historyB.dispose();
      followedDbB.close();
      accountsB.dispose();
      settingsB.dispose();
    });

    test('BackupCreateResult populates serverFollowedTagsCount and isServerFollowedSync in server sync mode', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      await accounts.load();
      await accounts.saveAndActivate(
        host: 'https://e621.net',
        username: 'alice',
        apiKey: 'secret',
      );
      final settings = SettingsRepository(prefs);
      await settings.load();
      await settings.setFollowedTagsSyncMode(FollowedTagsSyncMode.server);
      await settings.setBackupDirectory(tempRoot.path);

      final apiClient = _StubServerFollowedApiClient();
      final followedDb = FollowedTagsDatabase.inMemory();
      final followedRepo = FollowedTagsRepository(
        accountRepository: accounts,
        settingsRepository: settings,
        apiClient: apiClient,
        database: followedDb,
      );
      await followedRepo.initialize();
      expect(followedRepo.isUsingServerSync, isTrue);
      expect(followedRepo.tagCount, 3);

      final historyDb = ViewHistoryDatabase.inMemory();
      final historyRepo = ViewHistoryRepository(
        accountRepository: accounts,
        database: historyDb,
      );
      await historyRepo.initialize();

      final storage = DefaultAppStorageService(
        platformOverride: TargetPlatform.linux,
        documentsDirResolver: () async => tempRoot,
      );
      final service = BackupService(
        accountRepository: accounts,
        settingsRepository: settings,
        followedTagsRepository: followedRepo,
        viewHistoryRepository: historyRepo,
        storageService: storage,
        prefs: prefs,
      );

      final result = await service.createBackup();
      expect(result.isServerFollowedSync, isTrue);
      expect(result.serverFollowedTagsCount, 3);
      expect(result.followedTagsCount, 0);

      followedRepo.dispose();
      historyRepo.dispose();
      followedDb.close();
      historyDb.close();
      accounts.dispose();
      settings.dispose();
      apiClient.close();
    });

    test('round-trips account and AI secrets through SecureSecretStore without leaking to SharedPreferences', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channelA = MethodChannel('org.snuffyslime.e305/secure_backup_a');
      const channelB = MethodChannel('org.snuffyslime.e305/secure_backup_b');
      final secretsA = <String, String>{};
      final secretsB = <String, String>{};

      void registerMock(MethodChannel ch, Map<String, String> map) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(ch, (call) async {
              final args = call.arguments as Map<Object?, Object?>?;
              final key = args?['key'] as String?;
              switch (call.method) {
                case 'read':
                  return map[key];
                case 'write':
                  map[key!] = args!['value'] as String;
                  return null;
                case 'delete':
                  map.remove(key);
                  return null;
                case 'deleteAll':
                  map.clear();
                  return null;
              }
              return null;
            });
      }

      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channelA, null);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channelB, null);
      });

      registerMock(channelA, secretsA);
      registerMock(channelB, secretsB);

      final backupDir = Directory('${tempRoot.path}/sec_backup');
      SharedPreferences.setMockInitialValues({});
      final prefsA = await SharedPreferences.getInstance();
      final storeA = SecureSecretStore(
        channel: channelA,
        prefs: prefsA,
        nativeSupportedOverride: true,
      );
      final accountsA = AccountRepository(prefsA, secretStore: storeA);
      await accountsA.load();
      await accountsA.saveAndActivate(
        host: 'https://e621.net',
        username: 'alice',
        apiKey: 'alice_key_secret',
      );
      final settingsA = SettingsRepository(prefsA, secretStore: storeA);
      await settingsA.load();
      await settingsA.setBackupDirectory(backupDir.path);
      await settingsA.setFollowedTagsSyncMode(FollowedTagsSyncMode.local);
      await settingsA.setGeminiCloudConfig(apiKey: 'AIzaGeminiSecret');
      await settingsA.setClaudeConfig(apiKey: 'sk-ant-ClaudeSecret');

      final apiClient = E621ApiClient(
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      final followedDbA = FollowedTagsDatabase.inMemory();
      final followedA = FollowedTagsRepository(
        accountRepository: accountsA,
        settingsRepository: settingsA,
        apiClient: apiClient,
        database: followedDbA,
      );
      await followedA.initialize();
      final historyDbA = ViewHistoryDatabase.inMemory();
      final historyA = ViewHistoryRepository(
        accountRepository: accountsA,
        database: historyDbA,
      );
      await historyA.initialize();
      final storage = DefaultAppStorageService(
        platformOverride: TargetPlatform.linux,
        documentsDirResolver: () async => tempRoot,
      );

      final serviceA = BackupService(
        accountRepository: accountsA,
        settingsRepository: settingsA,
        followedTagsRepository: followedA,
        viewHistoryRepository: historyA,
        storageService: storage,
        prefs: prefsA,
      );

      // 1) Default includeApiKeysInBackup == false excludes all secrets.
      await serviceA.createBackup();
      final safeJson = File('${backupDir.path}/${BackupService.backupFileName}')
          .readAsStringSync();
      expect(safeJson, isNot(contains('alice_key_secret')));
      expect(safeJson, isNot(contains('AIzaGeminiSecret')));
      expect(safeJson, isNot(contains('sk-ant-ClaudeSecret')));

      // 2) Opt-in includeApiKeysInBackup == true exports and restores into Device B's SecureSecretStore.
      await settingsA.setIncludeApiKeysInBackup(true);
      await serviceA.createBackup();

      SharedPreferences.setMockInitialValues({});
      final prefsB = await SharedPreferences.getInstance();
      final storeB = SecureSecretStore(
        channel: channelB,
        prefs: prefsB,
        nativeSupportedOverride: true,
      );
      final accountsB = AccountRepository(prefsB, secretStore: storeB);
      await accountsB.load();
      final settingsB = SettingsRepository(prefsB, secretStore: storeB);
      await settingsB.load();
      await settingsB.setBackupDirectory(backupDir.path);
      await settingsB.setFollowedTagsSyncMode(FollowedTagsSyncMode.local);
      final followedDbB = FollowedTagsDatabase.inMemory();
      final followedB = FollowedTagsRepository(
        accountRepository: accountsB,
        settingsRepository: settingsB,
        apiClient: apiClient,
        database: followedDbB,
      );
      await followedB.initialize();
      final historyDbB = ViewHistoryDatabase.inMemory();
      final historyB = ViewHistoryRepository(
        accountRepository: accountsB,
        database: historyDbB,
      );
      await historyB.initialize();

      final serviceB = BackupService(
        accountRepository: accountsB,
        settingsRepository: settingsB,
        followedTagsRepository: followedB,
        viewHistoryRepository: historyB,
        storageService: storage,
        prefs: prefsB,
      );
      await serviceB.restoreBackup();

      expect(accountsB.activeAccount?.apiKey, 'alice_key_secret');
      expect(settingsB.settings.geminiApiKey, 'AIzaGeminiSecret');
      expect(settingsB.settings.claudeApiKey, 'sk-ant-ClaudeSecret');
      expect(
        secretsB.values,
        containsAll([
          'alice_key_secret',
          'AIzaGeminiSecret',
          'sk-ant-ClaudeSecret',
        ]),
      );
      expect(
        prefsB.getString('e305.accounts.v1'),
        isNot(contains('alice_key_secret')),
      );
      expect(prefsB.getString('e305.settings.ai_gemini_api_key.v1'), isNull);
      expect(prefsB.getString('e305.settings.ai_claude_api_key.v1'), isNull);

      followedA.dispose();
      historyA.dispose();
      followedDbA.close();
      accountsA.dispose();
      settingsA.dispose();
      followedB.dispose();
      historyB.dispose();
      followedDbB.close();
      accountsB.dispose();
      settingsB.dispose();
    });
  });
}

class _StubServerFollowedApiClient extends E621ApiClient {
  _StubServerFollowedApiClient()
    : super(rateLimiter: ApiRateLimiter(minInterval: Duration.zero));

  @override
  Future<List<FollowedTag>> fetchTagSubscriptions({
    required SiteAccount account,
    dynamic cancelToken,
  }) async => const [
    FollowedTag(name: 'canid', subscriptionId: 1),
    FollowedTag(name: 'fox', subscriptionId: 2),
    FollowedTag(name: 'wolf', subscriptionId: 3),
  ];

  @override
  Future<dynamic> getEndpointJson({
    required SiteAccount account,
    required String path,
    Map<String, dynamic>? queryParameters,
    bool requireAuth = false,
    String authErrorMessage = 'Sign in to access this section.',
    dynamic cancelToken,
    ApiRequestPriority priority = ApiRequestPriority.normal,
  }) async => const [];
}
