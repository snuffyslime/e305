import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../accounts/account_repository.dart';
import '../blacklist/blacklist_repository.dart';
import '../followed_tags/followed_tags_repository.dart';
import '../history/view_history_repository.dart';
import '../settings/app_settings.dart';
import '../storage/app_storage_service.dart';

/// Result of creating or overwriting the single fixed `e305_backup.json` file.
class BackupCreateResult {
  const BackupCreateResult({
    required this.fileLocation,
    required this.directoryLabel,
    required this.fileName,
    required this.accountCount,
    required this.historyCount,
    required this.followedTagsCount,
    this.serverFollowedTagsCount = 0,
    this.isServerFollowedSync = false,
    required this.includedApiKeys,
    required this.createdAt,
    this.blacklistAccountCount = 0,
  });

  final String fileLocation;
  final String directoryLabel;
  final String fileName;
  final int accountCount;
  final int historyCount;
  final int followedTagsCount;
  final int serverFollowedTagsCount;
  final bool isServerFollowedSync;
  final bool includedApiKeys;
  final DateTime createdAt;
  final int blacklistAccountCount;
}

/// Result of restoring data from the single fixed `e305_backup.json` file.
class BackupRestoreResult {
  const BackupRestoreResult({
    required this.accountsRestored,
    required this.accountsMissingApiKey,
    required this.historyRestored,
    required this.followedTagsRestored,
    required this.includedApiKeys,
    this.backupCreatedAt,
    this.blacklistAccountsRestored = 0,
  });

  final int accountsRestored;
  final int accountsMissingApiKey;
  final int historyRestored;
  final int followedTagsRestored;
  final bool includedApiKeys;
  final DateTime? backupCreatedAt;
  final int blacklistAccountsRestored;

  String buildSummaryMessage() {
    final parts = <String>[
      if (accountsRestored > 0)
        '$accountsRestored account${accountsRestored == 1 ? '' : 's'}',
      '$historyRestored history item${historyRestored == 1 ? '' : 's'}',
      '$followedTagsRestored followed tag${followedTagsRestored == 1 ? '' : 's'}',
      if (blacklistAccountsRestored > 0)
        '$blacklistAccountsRestored blacklist${blacklistAccountsRestored == 1 ? '' : 's'}',
    ];
    final base = 'Restored settings, ${parts.join(', ')}.';
    if (accountsMissingApiKey > 0) {
      return '$base Re-enter API key for $accountsMissingApiKey account${accountsMissingApiKey == 1 ? '' : 's'}.';
    }
    return base;
  }
}

/// Manages single-file backup & restore (`e305_backup.json`) for settings,
/// accounts (with optional API keys, off by default), viewed history,
/// followed tags, and blacklist rules/preferences.
class BackupService {
  BackupService({
    required this._accountRepository,
    required this._settingsRepository,
    required this._followedTagsRepository,
    required this._viewHistoryRepository,
    required this._storageService,
    this._blacklistRepository,
    this._prefs,
    DateTime Function()? now,
  }) : _now = now ?? (() => DateTime.now().toUtc());

  /// Single fixed backup filename (always overwritten in place; never creates
  /// multiple timestamped backup files).
  static const String backupFileName = 'e305_backup.json';

  static const int schemaVersion = 1;
  static const String appIdentifier = 'e305';

  final AccountRepository _accountRepository;
  final SettingsRepository _settingsRepository;
  final FollowedTagsRepository _followedTagsRepository;
  final ViewHistoryRepository _viewHistoryRepository;
  final AppStorageService _storageService;
  final BlacklistRepository? _blacklistRepository;
  final SharedPreferences? _prefs;
  final DateTime Function() _now;

  Future<SharedPreferences> _resolvePrefs() async =>
      _prefs ?? await SharedPreferences.getInstance();

  /// Resolves the configured custom backup directory, or the default app folder.
  Future<String> resolveBackupDirectory() async {
    final customDir = _settingsRepository.settings.backupDirectory?.trim();
    if (customDir != null && customDir.isNotEmpty) {
      return customDir;
    }
    return _storageService.resolveDefaultBackupDirectory();
  }

  /// Creates or overwrites the single fixed `e305_backup.json` file in the
  /// configured backup directory.
  Future<BackupCreateResult> createBackup() async {
    final settings = _settingsRepository.settings;
    final includeApiKeys = settings.includeApiKeysInBackup;
    final targetDir = await resolveBackupDirectory();
    final createdAt = _now().toUtc();

    final exportedAccounts = [
      for (final account in _accountRepository.accounts)
        {
          'id': account.id,
          'host': account.host,
          'username': account.username,
          'apiKey': includeApiKeys ? account.apiKey : null,
        },
    ];

    final historyRows = await _viewHistoryRepository.exportAllForBackup();
    final followedTagsData = await _followedTagsRepository.exportAllForBackup();
    final localTags = followedTagsData['local_followed_tags'];
    final localTagCount = localTags is List ? localTags.length : 0;
    final isServerFollowedSync = _followedTagsRepository.isUsingServerSync;
    final serverFollowedTagsCount = isServerFollowedSync
        ? _followedTagsRepository.tagCount
        : 0;
    final accountIds = [
      for (final account in _accountRepository.accounts) account.id,
    ];
    final blacklistData =
        _blacklistRepository?.exportAllForBackup(accountIds: accountIds) ??
        BlacklistRepository.exportFromPrefs(
          await _resolvePrefs(),
          accountIds: accountIds,
        );
    final rawRulesByAccount = blacklistData['rules_by_account'];
    final blacklistAccountCount = rawRulesByAccount is Map
        ? rawRulesByAccount.length
        : 0;

    final payload = <String, dynamic>{
      'app': appIdentifier,
      'version': schemaVersion,
      'created_at': createdAt.toIso8601String(),
      'include_api_keys': includeApiKeys,
      'settings': settings.toJson(includeSecrets: includeApiKeys),
      'active_account_id': _accountRepository.activeAccount?.id,
      'accounts': exportedAccounts,
      'history': historyRows,
      'followed_tags': followedTagsData,
      'blacklist': blacklistData,
    };

    const encoder = JsonEncoder.withIndent('  ');
    final location = await _storageService.writeTextFile(
      directory: targetDir,
      fileName: backupFileName,
      content: encoder.convert(payload),
      mimeType: 'application/json',
    );

    final dirLabel = _storageService.describeDirectory(
      settings.backupDirectory,
      label: settings.backupDirectoryLabel,
      defaultDescription: targetDir,
    );

    return BackupCreateResult(
      fileLocation: location,
      directoryLabel: dirLabel,
      fileName: backupFileName,
      accountCount: exportedAccounts.length,
      historyCount: historyRows.length,
      followedTagsCount: localTagCount,
      serverFollowedTagsCount: serverFollowedTagsCount,
      isServerFollowedSync: isServerFollowedSync,
      includedApiKeys: includeApiKeys,
      createdAt: createdAt,
      blacklistAccountCount: blacklistAccountCount,
    );
  }

  /// Restores settings, accounts, history, and followed tags from the single
  /// fixed `e305_backup.json` file in the configured backup directory.
  Future<BackupRestoreResult> restoreBackup() async {
    final targetDir = await resolveBackupDirectory();
    final rawText = await _storageService.readTextFile(
      directory: targetDir,
      fileName: backupFileName,
    );
    if (rawText == null || rawText.trim().isEmpty) {
      throw const FormatException(
        'No backup file ($backupFileName) found in the selected backup folder.',
      );
    }

    final dynamic decoded;
    try {
      decoded = jsonDecode(rawText);
    } catch (_) {
      throw const FormatException(
        'Backup file is corrupted or not valid JSON.',
      );
    }

    if (decoded is! Map) {
      throw const FormatException('Invalid backup file format.');
    }
    final payload = Map<String, dynamic>.from(decoded);
    final app = payload['app'] as String?;
    final version = (payload['version'] as num?)?.toInt();
    if (app != appIdentifier || version == null || version < 1) {
      throw const FormatException(
        'This file is not a supported e305 backup.',
      );
    }

    final backupCreatedAt = DateTime.tryParse(
      (payload['created_at'] as String?) ?? '',
    );
    final includedApiKeys = payload['include_api_keys'] == true;

    // 1. Restore settings (keeping the currently chosen backup folder intact).
    final rawSettings = payload['settings'];
    if (rawSettings is Map) {
      await _settingsRepository.restoreFromJson(
        Map<String, dynamic>.from(rawSettings),
        preserveBackupDirectory: true,
      );
    }

    // 2. Restore accounts (preserving IDs so history & followed tags stay linked).
    var accountsRestored = 0;
    var accountsMissingApiKey = 0;
    final rawAccounts = payload['accounts'];
    if (rawAccounts is List) {
      final accountMaps = <Map<String, dynamic>>[
        for (final item in rawAccounts)
          if (item is Map) Map<String, dynamic>.from(item),
      ];
      final accountResult = await _accountRepository.restoreFromBackup(
        rawAccounts: accountMaps,
        activeAccountId: payload['active_account_id'] as String?,
      );
      accountsRestored = accountResult.restored;
      accountsMissingApiKey = accountResult.missingApiKey;
    }

    // 3. Restore viewed post history across all accounts.
    var historyRestored = 0;
    final rawHistory = payload['history'];
    if (rawHistory is List) {
      final historyMaps = <Map<String, dynamic>>[
        for (final item in rawHistory)
          if (item is Map) Map<String, dynamic>.from(item),
      ];
      historyRestored = await _viewHistoryRepository.restoreFromBackup(
        historyMaps,
        replace: true,
      );
    }

    // 4. Restore local followed tags, cached posts, and sync metadata.
    var followedTagsRestored = 0;
    final rawFollowed = payload['followed_tags'];
    if (rawFollowed is Map) {
      followedTagsRestored = await _followedTagsRepository.restoreFromBackup(
        Map<String, dynamic>.from(rawFollowed),
        replace: true,
      );
    }

    // 5. Restore blacklist preferences, per-account rules, and cached user IDs.
    var blacklistAccountsRestored = 0;
    final rawBlacklist = payload['blacklist'];
    if (rawBlacklist is Map) {
      final blacklistMap = Map<String, dynamic>.from(rawBlacklist);
      if (_blacklistRepository != null) {
        blacklistAccountsRestored = await _blacklistRepository
            .restoreFromBackup(
              blacklistMap,
              activeAccount: _accountRepository.activeAccount,
              replace: true,
            );
      } else {
        blacklistAccountsRestored = await BlacklistRepository.restoreToPrefs(
          await _resolvePrefs(),
          blacklistMap,
          replace: true,
        );
      }
    } else {
      final activeAccount = _accountRepository.activeAccount;
      if (activeAccount != null) {
        await _blacklistRepository?.load(account: activeAccount);
      }
    }

    return BackupRestoreResult(
      accountsRestored: accountsRestored,
      accountsMissingApiKey: accountsMissingApiKey,
      historyRestored: historyRestored,
      followedTagsRestored: followedTagsRestored,
      includedApiKeys: includedApiKeys,
      backupCreatedAt: backupCreatedAt,
      blacklistAccountsRestored: blacklistAccountsRestored,
    );
  }
}
