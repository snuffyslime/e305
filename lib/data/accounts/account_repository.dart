import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../security/secure_secret_store.dart';
import 'site_account.dart';

/// Stores saved sites/accounts and tracks which one is currently active.
///
/// Extends [ChangeNotifier] so Flutter widgets automatically rebuild when the
/// user switches, adds, or removes an account.
class AccountRepository extends ChangeNotifier {
  AccountRepository(this._prefs, {SecureSecretStore? secretStore})
    : _secretStore = secretStore ?? SecureSecretStore.instance;

  static const String _accountsKey = 'e305.accounts.v1';
  static const String _activeIdKey = 'e305.active_account_id.v1';

  /// Secret store key for an account's API key.
  static String apiKeySecretKey(String accountId) =>
      'account.$accountId.apiKey';

  final SharedPreferences _prefs;
  final SecureSecretStore _secretStore;
  final List<SiteAccount> _accounts = [];
  String? _activeId;
  int _nextIdCounter = 0;
  bool _disposed = false;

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

  /// All saved accounts in insertion order.
  List<SiteAccount> get accounts => List.unmodifiable(_accounts);

  /// Currently selected account, or `null` before first-run setup finishes.
  SiteAccount? get activeAccount {
    if (_accounts.isEmpty) return null;
    for (final account in _accounts) {
      if (account.id == _activeId) return account;
    }
    return _accounts.first;
  }

  /// Loads saved accounts from local storage into memory, migrating any legacy
  /// plaintext API keys into [SecureSecretStore] and scrubbing them from
  /// [SharedPreferences].
  Future<void> load() async {
    _accounts.clear();
    final rawList = _prefs.getString(_accountsKey);
    if (rawList != null && rawList.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawList);
        if (decoded is List) {
          final rawEntries = <Map<String, dynamic>>[];
          for (final item in decoded) {
            if (item is Map<String, dynamic>) {
              rawEntries.add(Map<String, dynamic>.from(item));
            } else if (item is Map) {
              rawEntries.add(Map<String, dynamic>.from(item));
            }
          }

          final legacyBySecretKey = <String, String>{};
          final secretKeyToIndex = <String, int>{};
          for (var i = 0; i < rawEntries.length; i++) {
            final id = (rawEntries[i]['id'] as String?)?.trim();
            final rawKey = (rawEntries[i]['apiKey'] as String?)?.trim();
            if (id != null &&
                id.isNotEmpty &&
                rawKey != null &&
                rawKey.isNotEmpty) {
              final sk = apiKeySecretKey(id);
              legacyBySecretKey[sk] = rawKey;
              secretKeyToIndex[sk] = i;
            }
          }

          if (legacyBySecretKey.isNotEmpty) {
            final scrubbedIndices = <int>{};
            await _secretStore.migratePlaintextSecrets(
              legacyBySecretKey,
              onMigrated: (secretKey) async {
                final idx = secretKeyToIndex[secretKey];
                if (idx != null) scrubbedIndices.add(idx);
              },
            );
            if (scrubbedIndices.isNotEmpty) {
              for (final idx in scrubbedIndices) {
                rawEntries[idx].remove('apiKey');
              }
              await _prefs.setString(_accountsKey, jsonEncode(rawEntries));
            }
          }

          for (final entry in rawEntries) {
            final id = (entry['id'] as String?)?.trim();
            final host = entry['host'] as String?;
            if (id == null || id.isEmpty || host == null) continue;
            final username = entry['username'] as String?;
            final legacyApiKey = (entry['apiKey'] as String?)?.trim();
            String? secretApiKey;
            try {
              secretApiKey = (await _secretStore.read(apiKeySecretKey(id)))
                  ?.trim();
            } on PlatformException {
              secretApiKey = null;
            } catch (_) {
              secretApiKey = null;
            }
            final resolvedApiKey =
                (secretApiKey != null && secretApiKey.isNotEmpty)
                ? secretApiKey
                : (legacyApiKey != null && legacyApiKey.isNotEmpty)
                ? legacyApiKey
                : null;
            try {
              _accounts.add(
                SiteAccount(
                  id: id,
                  host: host,
                  username: username,
                  apiKey: resolvedApiKey,
                  avatarUrl: entry['avatarUrl'] as String?,
                ),
              );
            } catch (_) {
              // Skip invalid account entry rather than aborting load.
            }
          }
        }
      } catch (_) {
        // Ignore corrupted persisted data and start cleanly.
        _accounts.clear();
      }
    }
    _activeId = _prefs.getString(_activeIdKey);
    if (_activeId == null && _accounts.isNotEmpty) {
      _activeId = _accounts.first.id;
    }
    _safeNotify();
  }

  /// Saves a site/account (or updates an existing matching one) and makes it active.
  Future<SiteAccount> saveAndActivate({
    required String host,
    String? username,
    String? apiKey,
  }) async {
    final normalizedHost = normalizeHostUrl(host);
    final trimmedUser = username?.trim();
    final trimmedKey = apiKey?.trim();
    final hasCredentials =
        trimmedUser != null &&
        trimmedUser.isNotEmpty &&
        trimmedKey != null &&
        trimmedKey.isNotEmpty;

    final targetUsername = hasCredentials ? trimmedUser : null;
    final targetKey = hasCredentials ? trimmedKey : null;

    final existingIndex = _accounts.indexWhere(
      (account) =>
          account.host == normalizedHost &&
          account.username?.toLowerCase() == targetUsername?.toLowerCase(),
    );

    late final SiteAccount saved;
    if (existingIndex >= 0) {
      saved = _accounts[existingIndex].copyWith(
        host: normalizedHost,
        username: targetUsername,
        apiKey: targetKey,
      );
      _accounts[existingIndex] = saved;
    } else {
      saved = SiteAccount(
        id: _generateId(),
        host: normalizedHost,
        username: targetUsername,
        apiKey: targetKey,
      );
      _accounts.add(saved);
    }

    if (targetKey != null) {
      await _secretStore.write(apiKeySecretKey(saved.id), targetKey);
    } else {
      await _secretStore.delete(apiKeySecretKey(saved.id));
    }

    _activeId = saved.id;
    await _persist();
    _safeNotify();
    return saved;
  }

  /// Switches the active account to the saved entry matching [id].
  Future<void> activate(String id) async {
    final exists = _accounts.any((account) => account.id == id);
    if (!exists || _activeId == id) return;
    _activeId = id;
    await _persist();
    _safeNotify();
  }

  /// Updates the cached profile avatar image URL for the saved account [id].
  Future<void> updateAvatarUrl(String id, String? avatarUrl) async {
    final index = _accounts.indexWhere((account) => account.id == id);
    if (index < 0) return;
    final current = _accounts[index];
    if (current.isAnonymous) return;
    final updated = current.copyWith(
      avatarUrl: avatarUrl,
      clearAvatarUrl: avatarUrl == null || avatarUrl.trim().isEmpty,
    );
    if (updated.avatarUrl == current.avatarUrl) return;
    _accounts[index] = updated;
    await _persist();
    _safeNotify();
  }

  /// Deletes the saved account matching [id].
  ///
  /// If the deleted account was active, falls back to the first remaining
  /// account (or `null` if none remain).
  Future<void> remove(String id) async {
    final removedCountBefore = _accounts.length;
    _accounts.removeWhere((account) => account.id == id);
    if (_accounts.length == removedCountBefore) return;

    if (_activeId == id) {
      _activeId = _accounts.isEmpty ? null : _accounts.first.id;
    }
    await _persist();
    await _secretStore.delete(apiKeySecretKey(id));
    _safeNotify();
  }

  /// Restores accounts from a backup payload, preserving account IDs so
  /// per-account history and followed tags remain linked.
  ///
  /// When an exported account omits its API key (default backup setting), any
  /// existing local API key for a matching account (`host` + `username`) is
  /// preserved so the user isn't unexpectedly signed out on the same device.
  /// Accounts whose host or username changed never inherit an existing key.
  Future<({int restored, int missingApiKey})> restoreFromBackup({
    required List<Map<String, dynamic>> rawAccounts,
    String? activeAccountId,
  }) async {
    final previousIds = _accounts.map((a) => a.id).toSet();
    final existingById = {for (final a in _accounts) a.id: a};
    final existingByHostUser = <String, SiteAccount>{
      for (final a in _accounts)
        if (!a.isAnonymous)
          '${a.host.toLowerCase()}|${a.username!.toLowerCase()}': a,
    };

    final restored = <SiteAccount>[];
    final seenIds = <String>{};
    var missingApiKey = 0;

    for (final raw in rawAccounts) {
      final rawHost = (raw['host'] as String?)?.trim();
      if (rawHost == null || rawHost.isEmpty) continue;
      final normalizedHost = normalizeHostUrl(rawHost);
      final rawId = (raw['id'] as String?)?.trim();
      final id = (rawId != null && rawId.isNotEmpty) ? rawId : _generateId();
      if (!seenIds.add(id)) continue;

      final rawUsername = (raw['username'] as String?)?.trim();
      var apiKey = (raw['apiKey'] as String?)?.trim();
      if (apiKey != null && apiKey.isEmpty) apiKey = null;

      var username = (rawUsername != null && rawUsername.isNotEmpty)
          ? rawUsername
          : null;

      if (username != null && apiKey == null) {
        final normalizedHostLower = normalizedHost.toLowerCase();
        final usernameLower = username.toLowerCase();
        final idMatch = existingById[id];
        final idMatchesHostAndUser =
            idMatch != null &&
            !idMatch.isAnonymous &&
            idMatch.host.toLowerCase() == normalizedHostLower &&
            idMatch.username?.toLowerCase() == usernameLower;
        final localMatch = idMatchesHostAndUser
            ? idMatch
            : existingByHostUser['$normalizedHostLower|$usernameLower'];
        if (localMatch != null &&
            !localMatch.isAnonymous &&
            localMatch.host.toLowerCase() == normalizedHostLower &&
            localMatch.username?.toLowerCase() == usernameLower) {
          username = localMatch.username;
          apiKey = localMatch.apiKey;
        } else {
          missingApiKey++;
        }
      }

      restored.add(
        SiteAccount(
          id: id,
          host: normalizedHost,
          username: username,
          apiKey: apiKey,
        ),
      );
    }

    if (restored.isNotEmpty) {
      for (final account in restored) {
        if (account.apiKey != null) {
          await _secretStore.write(
            apiKeySecretKey(account.id),
            account.apiKey!,
          );
        } else {
          await _secretStore.delete(apiKeySecretKey(account.id));
        }
      }
      final restoredIds = restored.map((a) => a.id).toSet();
      for (final oldId in previousIds.difference(restoredIds)) {
        await _secretStore.delete(apiKeySecretKey(oldId));
      }

      _accounts
        ..clear()
        ..addAll(restored);
      if (activeAccountId != null &&
          _accounts.any((a) => a.id == activeAccountId)) {
        _activeId = activeAccountId;
      } else {
        _activeId = _accounts.first.id;
      }
      await _persist();
      _safeNotify();
    }

    return (restored: restored.length, missingApiKey: missingApiKey);
  }

  String _generateId() {
    _nextIdCounter++;
    return 'acc_${DateTime.now().microsecondsSinceEpoch}_$_nextIdCounter';
  }

  Future<void> _persist() async {
    final encoded = jsonEncode(
      _accounts.map((a) => a.toJson(includeApiKey: false)).toList(),
    );
    await _prefs.setString(_accountsKey, encoded);
    if (_activeId != null) {
      await _prefs.setString(_activeIdKey, _activeId!);
    } else {
      await _prefs.remove(_activeIdKey);
    }
  }
}
