import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../accounts/site_account.dart';
import '../api/e621_api_client.dart';
import '../posts/post_summary.dart';
import '../security/network_security.dart';
import 'blacklist_engine.dart';

/// How blacklisted posts should be treated in feed grids.
enum BlacklistDisplayMode {
  /// Completely omit matched posts from the feed grid.
  hide,

  /// Keep matched posts in the feed grid, blurred until revealed.
  blur,
}

/// Manages per-account e621 blacklist rules, server synchronization, global
/// display preferences, and temporary session-only rule toggles.
class BlacklistRepository extends ChangeNotifier {
  BlacklistRepository(this._prefs) {
    _loadGlobalPrefs();
  }

  static const String _enabledKey = 'e305.blacklist.enabled';
  static const String _displayModeKey = 'e305.blacklist.display_mode';
  static const String _localOnlyKey = 'e305.blacklist.local_only';
  static const String _rulesKeyPrefix = 'e305.blacklist.rules.';
  static const String _userIdKeyPrefix = 'e305.blacklist.user_id.';

  /// Standard e621 default anonymous blacklist preset (from `e621:blacklist`).
  static const String e621DefaultBlacklist = '''
# Violence
gore
snuff
rape

# ABDL
young -rating:s
diaper -rating:s

# Fetish
feces
urine
fart_fetish
realistic_feral rating:e

# Controversial
politics''';

  final SharedPreferences _prefs;

  String? _activeAccountId;
  String _rawRules = '';
  List<BlacklistRule> _rules = const [];
  bool _enabled = true;
  BlacklistDisplayMode _displayMode = BlacklistDisplayMode.hide;
  bool _localOnly = false;
  final Set<String> _disabledRuleLines = <String>{};
  final Map<String, int> _cachedUserIds = <String, int>{};

  bool _isSyncing = false;
  String? _lastSyncError;
  int _syncGeneration = 0;
  bool _disposed = false;

  /// Storage key used in [SharedPreferences] for an account's cached rules.
  static String rulesStorageKey(String accountId) =>
      '$_rulesKeyPrefix$accountId';

  static String _userIdStorageKey(String accountId) =>
      '$_userIdKeyPrefix$accountId';

  /// Active account ID currently loaded into this repository, if any.
  String? get activeAccountId => _activeAccountId;

  /// Raw multi-line blacklist text for the active account.
  String get rawRules => _rawRules;

  /// Parsed non-empty, non-comment rules for the active account.
  List<BlacklistRule> get rules => _rules;

  /// Global toggle controlling whether the client-side blacklist is active.
  bool get enabled => _enabled;

  /// Whether matched posts are hidden completely or blurred in-place.
  BlacklistDisplayMode get displayMode => _displayMode;

  /// Whether blacklist rules are stored locally on this device only instead of
  /// syncing with the signed-in e621/e926 account.
  bool get localOnly => _localOnly;

  /// Rule lines (`BlacklistRule.rawLine`) temporarily disabled for the current
  /// session so the user can peek at matching posts without editing their list.
  Set<String> get disabledRuleLines => Set.unmodifiable(_disabledRuleLines);

  /// Whether a remote account sync is currently in flight.
  bool get isSyncing => _isSyncing;

  /// Human-readable message from the most recent failed sync, or `null`.
  String? get lastSyncError => _lastSyncError;

  /// `true` when at least one rule exists and every active account rule is
  /// currently temporarily disabled.
  bool get allRulesTemporarilyDisabled =>
      _rules.isNotEmpty &&
      _rules.every((r) => _disabledRuleLines.contains(r.rawLine));

  /// `true` when the blacklist is enabled and at least one rule inspects
  /// fields only available in `mode=extended` (`tags`, `uploader`, `pool`,
  /// `filesize`, `tagcount`, `status:flagged`/`deleted`).
  bool get hasDetailDependentRules =>
      _enabled && _rules.any((r) => r.requiresPostDetail);

  /// Reloads global settings and optionally loads cached local rules for [account].
  Future<void> load({SiteAccount? account}) async {
    if (_disposed) return;
    _syncGeneration++;
    _isSyncing = false;
    _loadGlobalPrefs();
    if (account != null) {
      _applyLocalRulesForAccount(account, clearTemporaryToggles: true);
    }
    _safeNotify();
  }

  /// Returns locally persisted raw blacklist text for [accountId], or `''`.
  String rawRulesForAccount(String accountId) {
    return _prefs.getString(rulesStorageKey(accountId)) ?? '';
  }

  /// Switches the active account to [account] and loads its locally cached
  /// blacklist rules immediately without making network requests.
  void loadLocalRules(SiteAccount account) {
    if (_disposed) return;
    _syncGeneration++;
    _isSyncing = false;
    final switchedAccount = _activeAccountId != account.id;
    _applyLocalRulesForAccount(account, clearTemporaryToggles: switchedAccount);
    _safeNotify();
  }

  /// Synchronizes blacklist rules for [account].
  ///
  /// - When [localOnly] is `true` or [account] is anonymous: loads local rules
  ///   and returns immediately without fetching from or overwriting with the
  ///   e621/e926 server.
  /// - Otherwise (signed-in accounts with [localOnly] == `false`): loads
  ///   locally cached rules immediately, then fetches `blacklisted_tags` from
  ///   `GET /users/me.json` via [E621ApiClient.fetchSiteUserSettings] and
  ///   updates the local cache.
  Future<void> syncFromAccount(
    SiteAccount account,
    E621ApiClient apiClient, {
    CancelToken? cancelToken,
  }) async {
    if (_disposed) return;
    final generation = ++_syncGeneration;
    final switchedAccount = _activeAccountId != account.id;
    final previousAccountId = _activeAccountId;
    final previousRules = _rawRules;
    final previousError = _lastSyncError;
    final previousDisabledCount = _disabledRuleLines.length;
    _applyLocalRulesForAccount(account, clearTemporaryToggles: switchedAccount);
    final localRulesAfterApply = _rawRules;
    _lastSyncError = null;

    final initialChanged =
        previousAccountId != account.id ||
        previousRules != localRulesAfterApply ||
        previousError != null ||
        previousDisabledCount != _disabledRuleLines.length;

    if (account.isAnonymous || _localOnly) {
      _isSyncing = false;
      if (initialChanged) {
        _safeNotify();
      }
      return;
    }

    _isSyncing = true;
    if (initialChanged) {
      _safeNotify();
    }

    try {
      final settings = await apiClient.fetchSiteUserSettings(
        account: account,
        cancelToken: cancelToken,
      );
      if (_disposed ||
          (cancelToken?.isCancelled ?? false) ||
          generation != _syncGeneration) {
        return;
      }
      if (settings.id > 0) {
        _cachedUserIds[account.id] = settings.id;
        await _prefs.setInt(_userIdStorageKey(account.id), settings.id);
      }

      if (_disposed || generation != _syncGeneration || _localOnly) return;

      final normalized = _normalizeLineEndings(settings.blacklistedTags);
      await _prefs.setString(rulesStorageKey(account.id), normalized);

      if (!_disposed &&
          generation == _syncGeneration &&
          _activeAccountId == account.id &&
          !_localOnly) {
        _setRulesInMemory(normalized);
        _lastSyncError = null;
      }
    } catch (error) {
      if (error is ApiException && error.isCancelled) return;
      if (!_disposed && generation == _syncGeneration) {
        _lastSyncError = NetworkSecurity.sanitizeErrorMessage(error);
      }
    } finally {
      if (!_disposed && generation == _syncGeneration) {
        _isSyncing = false;
        final finalChanged =
            _rawRules != localRulesAfterApply || _lastSyncError != null;
        if (finalChanged) {
          _safeNotify();
        }
      }
    }
  }

  /// Saves [rawRules] locally for [account], and when [localOnly] is `false`,
  /// [account] is signed in, and [syncToServer] is `true` with a non-null
  /// [apiClient], pushes the updated list to e621 via `PATCH /users/{id}.json`
  /// (`user[blacklisted_tags]`).
  ///
  /// When [localOnly] is `true`, rules are saved locally only and server sync
  /// is skipped even if [syncToServer] is `true`.
  ///
  /// Local persistence always happens first so edits are preserved even if the
  /// server sync fails (in which case the error is recorded in [lastSyncError]
  /// and rethrown for the caller to notify the user).
  Future<void> saveRules(
    SiteAccount account,
    String rawRules, {
    E621ApiClient? apiClient,
    bool syncToServer = true,
    CancelToken? cancelToken,
  }) async {
    if (_disposed) return;
    final generation = ++_syncGeneration;
    _isSyncing = false;
    final normalized = _normalizeLineEndings(rawRules);
    final switchedAccount = _activeAccountId != account.id;
    _activeAccountId = account.id;
    if (switchedAccount) {
      _disabledRuleLines.clear();
    }

    await _prefs.setString(rulesStorageKey(account.id), normalized);
    if (_disposed || generation != _syncGeneration) return;
    _setRulesInMemory(normalized);
    _lastSyncError = null;
    _safeNotify();

    if (!account.isAnonymous &&
        !_localOnly &&
        syncToServer &&
        apiClient != null) {
      if (cancelToken?.isCancelled ?? false) return;
      _isSyncing = true;
      _safeNotify();
      try {
        var resolvedUserId =
            _cachedUserIds[account.id] ??
            _prefs.getInt(_userIdStorageKey(account.id));
        if (resolvedUserId != null && resolvedUserId > 0) {
          _cachedUserIds[account.id] = resolvedUserId;
        } else {
          final settings = await apiClient.fetchSiteUserSettings(
            account: account,
            cancelToken: cancelToken,
          );
          if (_disposed ||
              (cancelToken?.isCancelled ?? false) ||
              _localOnly ||
              generation != _syncGeneration) {
            return;
          }
          if (settings.id > 0) {
            resolvedUserId = settings.id;
            _cachedUserIds[account.id] = settings.id;
            await _prefs.setInt(_userIdStorageKey(account.id), settings.id);
            if (_disposed ||
                (cancelToken?.isCancelled ?? false) ||
                _localOnly ||
                generation != _syncGeneration) {
              return;
            }
          }
        }
        if (_disposed ||
            (cancelToken?.isCancelled ?? false) ||
            _localOnly ||
            generation != _syncGeneration) {
          return;
        }
        if (resolvedUserId == null || resolvedUserId <= 0) {
          throw ApiException(
            'Could not resolve user ID for ${account.displayHost}.',
          );
        }
        await apiClient.updateSiteUserSettings(
          account: account,
          userId: resolvedUserId,
          fields: {'user[blacklisted_tags]': normalized},
          cancelToken: cancelToken,
        );
        if (!_disposed && generation == _syncGeneration) {
          _lastSyncError = null;
        }
      } catch (error) {
        if (error is ApiException && error.isCancelled) return;
        if (!_disposed && generation == _syncGeneration) {
          _lastSyncError = NetworkSecurity.sanitizeErrorMessage(error);
        }
        rethrow;
      } finally {
        if (!_disposed && generation == _syncGeneration) {
          _isSyncing = false;
          _safeNotify();
        }
      }
    }
  }

  /// Applies server-fetched or server-saved [blacklistedTags] (and optional
  /// [userId]) for [account] into local storage and memory without issuing any
  /// network requests.
  ///
  /// Positive [userId] values are cached even when [localOnly] is `true`.
  /// When [localOnly] is `false` and [account] is signed in, updates persisted
  /// rules for [account] and refreshes active in-memory rules if applicable.
  Future<void> applyServerSettings(
    SiteAccount account, {
    required String blacklistedTags,
    int? userId,
  }) async {
    if (_disposed) return;
    if (userId != null && userId > 0) {
      _cachedUserIds[account.id] = userId;
      await _prefs.setInt(_userIdStorageKey(account.id), userId);
      if (_disposed) return;
    }
    if (_localOnly || account.isAnonymous) return;

    final generation = ++_syncGeneration;
    _isSyncing = false;
    final normalized = _normalizeLineEndings(blacklistedTags);
    await _prefs.setString(rulesStorageKey(account.id), normalized);
    if (_disposed || generation != _syncGeneration || _localOnly) return;

    if (_activeAccountId == null || _activeAccountId == account.id) {
      _activeAccountId = account.id;
      _setRulesInMemory(normalized);
    }
    _lastSyncError = null;
    _safeNotify();
  }

  /// Exports global blacklist preferences, per-account rules, and cached user
  /// IDs from [prefs] for backup storage.
  static Map<String, dynamic> exportFromPrefs(
    SharedPreferences prefs, {
    Iterable<String> accountIds = const [],
  }) {
    final rulesByAccount = <String, String>{};
    final userIdsByAccount = <String, int>{};

    for (final key in prefs.getKeys()) {
      if (key.startsWith(_rulesKeyPrefix)) {
        final accountId = key.substring(_rulesKeyPrefix.length);
        if (accountId.isEmpty) continue;
        final raw = prefs.getString(key);
        if (raw != null) {
          rulesByAccount[accountId] = _normalizeLineEndings(raw);
        }
      } else if (key.startsWith(_userIdKeyPrefix)) {
        final accountId = key.substring(_userIdKeyPrefix.length);
        if (accountId.isEmpty) continue;
        final userId = prefs.getInt(key);
        if (userId != null && userId > 0) {
          userIdsByAccount[accountId] = userId;
        }
      }
    }

    for (final accountId in accountIds) {
      if (accountId.isEmpty) continue;
      if (!rulesByAccount.containsKey(accountId)) {
        final raw = prefs.getString(rulesStorageKey(accountId));
        if (raw != null) {
          rulesByAccount[accountId] = _normalizeLineEndings(raw);
        }
      }
      if (!userIdsByAccount.containsKey(accountId)) {
        final userId = prefs.getInt(_userIdStorageKey(accountId));
        if (userId != null && userId > 0) {
          userIdsByAccount[accountId] = userId;
        }
      }
    }

    final rawMode = prefs.getString(_displayModeKey);
    final displayMode = rawMode == BlacklistDisplayMode.blur.name
        ? BlacklistDisplayMode.blur.name
        : BlacklistDisplayMode.hide.name;

    return <String, dynamic>{
      'enabled': prefs.getBool(_enabledKey) ?? true,
      'display_mode': displayMode,
      'local_only': prefs.getBool(_localOnlyKey) ?? false,
      'rules_by_account': rulesByAccount,
      'user_ids_by_account': userIdsByAccount,
    };
  }

  /// Restores blacklist preferences, per-account rules, and cached user IDs
  /// from [data] into [prefs], returning the number of restored accounts.
  static Future<int> restoreToPrefs(
    SharedPreferences prefs,
    Map<String, dynamic> data, {
    bool replace = true,
  }) async {
    final enabled = data['enabled'];
    if (enabled is bool) {
      await prefs.setBool(_enabledKey, enabled);
    }

    final rawMode = data['display_mode'];
    if (rawMode is String) {
      final mode = rawMode == BlacklistDisplayMode.blur.name
          ? BlacklistDisplayMode.blur.name
          : BlacklistDisplayMode.hide.name;
      await prefs.setString(_displayModeKey, mode);
    }

    final localOnly = data['local_only'];
    if (localOnly is bool) {
      await prefs.setBool(_localOnlyKey, localOnly);
    }

    if (replace) {
      final keysToRemove = prefs
          .getKeys()
          .where(
            (k) =>
                k.startsWith(_rulesKeyPrefix) || k.startsWith(_userIdKeyPrefix),
          )
          .toList();
      for (final key in keysToRemove) {
        await prefs.remove(key);
      }
    }

    final restoredAccounts = <String>{};
    final rawRulesByAccount = data['rules_by_account'];
    if (rawRulesByAccount is Map) {
      for (final entry in rawRulesByAccount.entries) {
        final accountId = entry.key?.toString().trim() ?? '';
        final rawRules = entry.value;
        if (accountId.isEmpty || rawRules is! String) continue;
        await prefs.setString(
          rulesStorageKey(accountId),
          _normalizeLineEndings(rawRules),
        );
        restoredAccounts.add(accountId);
      }
    }

    final rawUserIdsByAccount = data['user_ids_by_account'];
    if (rawUserIdsByAccount is Map) {
      for (final entry in rawUserIdsByAccount.entries) {
        final accountId = entry.key?.toString().trim() ?? '';
        final rawId = entry.value;
        final userId = rawId is num && rawId.isFinite ? rawId.toInt() : null;
        if (accountId.isEmpty || userId == null || userId <= 0) continue;
        await prefs.setInt(_userIdStorageKey(accountId), userId);
        restoredAccounts.add(accountId);
      }
    }

    return restoredAccounts.length;
  }

  /// Exports blacklist preferences, per-account rules, and cached user IDs for
  /// backup storage.
  Map<String, dynamic> exportAllForBackup({
    Iterable<String> accountIds = const [],
  }) {
    return exportFromPrefs(_prefs, accountIds: accountIds);
  }

  /// Restores blacklist preferences, per-account rules, and cached user IDs
  /// from [data], reloading in-memory state for [activeAccount] (or the current
  /// active account) and returning the number of restored accounts.
  Future<int> restoreFromBackup(
    Map<String, dynamic> data, {
    SiteAccount? activeAccount,
    bool replace = true,
  }) async {
    if (_disposed) return 0;
    final generation = ++_syncGeneration;
    final restoredCount = await restoreToPrefs(
      _prefs,
      data,
      replace: replace,
    );
    if (_disposed || generation != _syncGeneration) return restoredCount;

    _isSyncing = false;
    _lastSyncError = null;
    _disabledRuleLines.clear();
    if (replace) {
      _cachedUserIds.clear();
    }
    _loadGlobalPrefs();

    final targetAccountId = activeAccount?.id ?? _activeAccountId;
    if (activeAccount != null) {
      _applyLocalRulesForAccount(activeAccount, clearTemporaryToggles: true);
    } else if (targetAccountId != null) {
      final storedUserId = _prefs.getInt(_userIdStorageKey(targetAccountId));
      if (storedUserId != null && storedUserId > 0) {
        _cachedUserIds[targetAccountId] = storedUserId;
      }
      final storedRules =
          _prefs.getString(rulesStorageKey(targetAccountId)) ?? '';
      _setRulesInMemory(storedRules);
    } else {
      _setRulesInMemory('');
    }

    _safeNotify();
    return restoredCount;
  }

  /// Enables or disables the client-side blacklist globally.
  Future<void> setEnabled(bool value) async {
    if (_disposed || _enabled == value) return;
    _enabled = value;
    await _prefs.setBool(_enabledKey, value);
    _safeNotify();
  }

  /// Sets whether matched posts are hidden completely or blurred in-place.
  Future<void> setDisplayMode(BlacklistDisplayMode mode) async {
    if (_disposed || _displayMode == mode) return;
    _displayMode = mode;
    await _prefs.setString(_displayModeKey, mode.name);
    _safeNotify();
  }

  /// Sets whether blacklist rules remain local-only on this device instead of
  /// syncing with the signed-in e621/e926 account.
  Future<void> setLocalOnly(bool value) async {
    if (_disposed || _localOnly == value) return;
    _localOnly = value;
    await _prefs.setBool(_localOnlyKey, value);
    _safeNotify();
  }

  /// Temporarily disables [rawLine] if active, or re-enables it if disabled.
  void toggleRuleTemporarily(String rawLine) {
    if (_disposed) return;
    if (_disabledRuleLines.contains(rawLine)) {
      _disabledRuleLines.remove(rawLine);
    } else {
      _disabledRuleLines.add(rawLine);
    }
    _safeNotify();
  }

  /// Returns `true` when [rawLine] is currently temporarily disabled.
  bool isRuleTemporarilyDisabled(String rawLine) =>
      _disabledRuleLines.contains(rawLine);

  /// Re-enables every rule by clearing all temporary session overrides.
  void enableAllRules() {
    if (_disposed || _disabledRuleLines.isEmpty) return;
    _disabledRuleLines.clear();
    _safeNotify();
  }

  /// Temporarily disables all rules (or only [onlyRuleLines] if provided) for
  /// the current session so the user can view hidden posts without modifying
  /// their saved blacklist.
  void disableAllRulesTemporarily({Iterable<String>? onlyRuleLines}) {
    if (_disposed) return;
    final targets = onlyRuleLines ?? _rules.map((r) => r.rawLine);
    var changed = false;
    for (final line in targets) {
      if (_disabledRuleLines.add(line)) {
        changed = true;
      }
    }
    if (changed) {
      _safeNotify();
    }
  }

  /// Resets all temporary per-rule session toggles back to active.
  void resetTemporaryToggles() => enableAllRules();

  /// Evaluates [posts] against the active rules, global enabled state, display
  /// mode, and temporary session toggles.
  BlacklistEvaluation evaluate(List<PostSummary> posts) {
    return BlacklistEngine.evaluatePosts(
      posts,
      _rules,
      disabledRuleLines: _disabledRuleLines,
      enabled: _enabled,
      keepHiddenInVisible: _displayMode == BlacklistDisplayMode.blur,
    );
  }

  void _loadGlobalPrefs() {
    _enabled = _prefs.getBool(_enabledKey) ?? true;
    final rawMode = _prefs.getString(_displayModeKey);
    _displayMode = rawMode == BlacklistDisplayMode.blur.name
        ? BlacklistDisplayMode.blur
        : BlacklistDisplayMode.hide;
    _localOnly = _prefs.getBool(_localOnlyKey) ?? false;
  }

  void _applyLocalRulesForAccount(
    SiteAccount account, {
    required bool clearTemporaryToggles,
  }) {
    _activeAccountId = account.id;
    if (clearTemporaryToggles) {
      _disabledRuleLines.clear();
    }
    final storedUserId = _prefs.getInt(_userIdStorageKey(account.id));
    if (storedUserId != null && storedUserId > 0) {
      _cachedUserIds[account.id] = storedUserId;
    }
    final storedRules = _prefs.getString(rulesStorageKey(account.id)) ?? '';
    _setRulesInMemory(storedRules);
  }

  void _setRulesInMemory(String rawText) {
    _rawRules = rawText;
    _rules = BlacklistEngine.parseRules(rawText);
    final validLines = _rules.map((r) => r.rawLine).toSet();
    _disabledRuleLines.retainAll(validLines);
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  static String _normalizeLineEndings(String raw) =>
      raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
}
