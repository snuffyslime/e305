import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Summary returned by [SecureSecretStore.migratePlaintextSecrets].
class SecretMigrationResult {
  const SecretMigrationResult({
    required this.migratedCount,
    required this.skippedCount,
    required this.failedKeys,
    required this.usedNativeBackend,
  });

  /// Number of plaintext secrets newly written and verified in secure storage.
  final int migratedCount;

  /// Number of secrets skipped because they were blank or already stored.
  final int skippedCount;

  /// Keys that failed to migrate (their plaintext sources were left untouched).
  final List<String> failedKeys;

  /// Whether the platform Keystore/Keychain channel handled the migration.
  final bool usedNativeBackend;

  bool get hasFailures => failedKeys.isNotEmpty;
}

/// Platform-bridged secret storage wrapping
/// `MethodChannel('org.snuffyslime.e305/secure_storage')` (`read`, `write`,
/// `delete`, `deleteAll`).
///
/// When the native Android Keystore / Apple Keychain channel is not registered
/// (for example in widget tests or unsupported desktop targets), operations
/// transparently fall back to [SharedPreferences] under keys prefixed with
/// [fallbackKeyPrefix].
class SecureSecretStore {
  SecureSecretStore({
    MethodChannel? channel,
    SharedPreferences? prefs,
    Future<SharedPreferences> Function()? prefsProvider,
    this.nativeSupportedOverride,
  }) : _channel = channel ?? const MethodChannel(channelName),
       _injectedPrefs = prefs,
       _prefsProvider = prefsProvider ?? SharedPreferences.getInstance;

  /// Platform method channel name for native encrypted secret storage.
  static const String channelName = 'org.snuffyslime.e305/secure_storage';

  /// Key prefix used in [SharedPreferences] when the native store is unavailable.
  static const String fallbackKeyPrefix = 'e305.secret.fallback.';

  /// Shared default instance for app-wide secret storage.
  static final SecureSecretStore instance = SecureSecretStore();

  final MethodChannel _channel;
  final SharedPreferences? _injectedPrefs;
  final Future<SharedPreferences> Function() _prefsProvider;
  @visibleForTesting
  bool? nativeSupportedOverride;
  bool _usingFallback = false;

  bool get _isNativePlatformSupported {
    final override = nativeSupportedOverride;
    if (override != null) return override;
    if (kIsWeb) return false;
    try {
      return Platform.isAndroid || Platform.isIOS || Platform.isMacOS;
    } catch (_) {
      return false;
    }
  }

  /// Whether this store has fallen back to [SharedPreferences] because the
  /// native Keystore/Keychain channel was missing or unavailable on this
  /// platform.
  bool get isUsingFallback => _usingFallback || !_isNativePlatformSupported;

  @visibleForTesting
  void resetForTesting({bool? nativeSupportedOverride}) {
    _usingFallback = false;
    this.nativeSupportedOverride = nativeSupportedOverride;
  }

  bool get _canInvokeChannel {
    if (_usingFallback) return false;
    if (!_isNativePlatformSupported) {
      _usingFallback = true;
      return false;
    }
    try {
      ServicesBinding.instance;
      return true;
    } catch (_) {
      return false;
    }
  }

  String _fallbackKey(String key) => '$fallbackKeyPrefix$key';

  Future<SharedPreferences> _getPrefs() async {
    return _injectedPrefs ?? await _prefsProvider();
  }

  Future<({String? value, bool fromNative})> _readWithSource(String key) async {
    if (_canInvokeChannel) {
      try {
        final nativeValue = await _channel.invokeMethod<String?>('read', {
          'key': key,
        });
        if (nativeValue != null) {
          return (value: nativeValue, fromNative: true);
        }
        // Check fallback store in case a value was written before native
        // storage became available on this device, and best-effort promote it.
        final prefs = await _getPrefs();
        final fbKey = _fallbackKey(key);
        final fbValue = prefs.getString(fbKey);
        if (fbValue != null) {
          try {
            await _channel.invokeMethod<void>('write', {
              'key': key,
              'value': fbValue,
            });
            final promoted = await _channel.invokeMethod<String?>('read', {
              'key': key,
            });
            if (promoted == fbValue) {
              await prefs.remove(fbKey);
              return (value: fbValue, fromNative: true);
            }
          } on MissingPluginException {
            _usingFallback = true;
          } on UnimplementedError {
            _usingFallback = true;
          } catch (_) {
            // Keep fallback copy intact if native promotion fails.
          }
        }
        return (value: fbValue, fromNative: false);
      } on MissingPluginException {
        _usingFallback = true;
      } on UnimplementedError {
        _usingFallback = true;
      }
    }

    final prefs = await _getPrefs();
    return (value: prefs.getString(_fallbackKey(key)), fromNative: false);
  }

  /// Reads the stored secret for [key], or `null` if not present.
  Future<String?> read(String key) async {
    final result = await _readWithSource(key);
    return result.value;
  }

  /// Writes [value] under [key] in native secure storage (or fallback prefs).
  Future<void> write(String key, String value) async {
    if (_canInvokeChannel) {
      try {
        await _channel.invokeMethod<void>('write', {
          'key': key,
          'value': value,
        });
        // Clear any stale fallback copy now that native storage holds the secret.
        final prefs = await _getPrefs();
        final fbKey = _fallbackKey(key);
        if (prefs.containsKey(fbKey)) {
          await prefs.remove(fbKey);
        }
        return;
      } on MissingPluginException {
        _usingFallback = true;
      } on UnimplementedError {
        _usingFallback = true;
      }
    }

    final prefs = await _getPrefs();
    await prefs.setString(_fallbackKey(key), value);
  }

  /// Deletes the stored secret for [key] from both native and fallback storage.
  Future<void> delete(String key) async {
    if (_canInvokeChannel) {
      try {
        await _channel.invokeMethod<void>('delete', {'key': key});
      } on MissingPluginException {
        _usingFallback = true;
      } on UnimplementedError {
        _usingFallback = true;
      }
    }

    final prefs = await _getPrefs();
    await prefs.remove(_fallbackKey(key));
  }

  /// Removes all secrets managed by this store.
  Future<void> deleteAll() async {
    if (_canInvokeChannel) {
      try {
        await _channel.invokeMethod<void>('deleteAll');
      } on MissingPluginException {
        _usingFallback = true;
      } on UnimplementedError {
        _usingFallback = true;
      }
    }

    final prefs = await _getPrefs();
    final fallbackKeys = prefs
        .getKeys()
        .where((k) => k.startsWith(fallbackKeyPrefix))
        .toList(growable: false);
    for (final k in fallbackKeys) {
      await prefs.remove(k);
    }
  }

  /// Safely migrates legacy plaintext [plaintextSecrets] (`key -> secret`) into
  /// this store without risking data loss.
  ///
  /// For every non-empty secret:
  /// 1. If a secret already exists for that key and [overwriteExisting] is
  ///    `false`, it is preserved and counted in [SecretMigrationResult.skippedCount].
  /// 2. Otherwise the secret is written and immediately read back to verify
  ///    persistence before invoking [onMigrated] (where the caller may scrub
  ///    the legacy plaintext field).
  /// 3. If writing or read-back verification fails, [onMigrated] is NOT called
  ///    and the key is recorded in [SecretMigrationResult.failedKeys].
  Future<SecretMigrationResult> migratePlaintextSecrets(
    Map<String, String> plaintextSecrets, {
    Future<void> Function(String key)? onMigrated,
    bool overwriteExisting = false,
  }) async {
    var migrated = 0;
    var skipped = 0;
    final failed = <String>[];

    for (final entry in plaintextSecrets.entries) {
      final key = entry.key.trim();
      final secret = entry.value;
      if (key.isEmpty || secret.isEmpty) {
        skipped++;
        continue;
      }

      try {
        if (!overwriteExisting) {
          final existing = await _readWithSource(key);
          final existingVal = existing.value;
          if (existingVal != null &&
              existingVal.isNotEmpty &&
              (existing.fromNative || !_canInvokeChannel)) {
            skipped++;
            if (existingVal == secret && onMigrated != null) {
              await onMigrated(key);
            }
            continue;
          }
        }

        await write(key, secret);
        final verified = await _readWithSource(key);
        if (verified.value != secret ||
            (_canInvokeChannel && !verified.fromNative)) {
          failed.add(key);
          continue;
        }

        if (onMigrated != null) {
          await onMigrated(key);
        }
        migrated++;
      } catch (_) {
        failed.add(key);
      }
    }

    return SecretMigrationResult(
      migratedCount: migrated,
      skippedCount: skipped,
      failedKeys: List.unmodifiable(failed),
      usedNativeBackend: _canInvokeChannel,
    );
  }
}
