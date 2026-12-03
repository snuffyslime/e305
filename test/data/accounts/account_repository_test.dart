import 'dart:convert';

import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/security/secure_secret_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('normalizeHostUrl defaults to https and strips trailing slash', () {
    expect(normalizeHostUrl('e926.net'), 'https://e926.net');
    expect(normalizeHostUrl('  https://e621.net/  '), 'https://e621.net');
    expect(normalizeHostUrl('http://localhost:3000/'), 'http://localhost:3000');
    expect(
      normalizeHostUrl('http://local.booru.local:3000/'),
      'http://local.booru.local:3000',
    );
    expect(() => normalizeHostUrl('http://e621.net'), throwsFormatException);
    expect(() => normalizeHostUrl('http://example.com'), throwsFormatException);
    expect(
      () => normalizeHostUrl('https://user:pass@e621.net'),
      throwsFormatException,
    );
    expect(() => normalizeHostUrl('   '), throwsFormatException);
  });

  test('encodeBasicAuthHeader encodes username:apiKey as base64', () {
    expect(
      encodeBasicAuthHeader('alice', 'secret123'),
      'Basic YWxpY2U6c2VjcmV0MTIz',
    );
  });

  test('AccountRepository saves, deduplicates, switches, and removes accounts', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final repo = AccountRepository(prefs);
    await repo.load();
    expect(repo.accounts, isEmpty);
    expect(repo.activeAccount, isNull);

    final anon = await repo.saveAndActivate(host: 'e926.net');
    expect(anon.isAnonymous, isTrue);
    expect(anon.host, 'https://e926.net');
    expect(repo.activeAccount?.id, anon.id);

    final authed = await repo.saveAndActivate(
      host: 'e621.net',
      username: 'snuffyslime',
      apiKey: 'abc123456789012345678901',
    );
    expect(authed.isAnonymous, isFalse);
    expect(repo.accounts.length, 2);
    expect(repo.activeAccount?.id, authed.id);

    // Re-adding same (host, username) updates in place instead of duplicating.
    final updated = await repo.saveAndActivate(
      host: 'https://e621.net/',
      username: 'snuffyslime',
      apiKey: 'newkey123456789012345678',
    );
    expect(repo.accounts.length, 2);
    expect(updated.id, authed.id);
    expect(updated.apiKey, 'newkey123456789012345678');

    await repo.activate(anon.id);
    expect(repo.activeAccount?.id, anon.id);

    // Persistence check across fresh repository instance.
    final reloaded = AccountRepository(prefs);
    await reloaded.load();
    expect(reloaded.accounts.length, 2);
    expect(reloaded.activeAccount?.id, anon.id);

    await reloaded.remove(anon.id);
    expect(reloaded.accounts.length, 1);
    expect(reloaded.activeAccount?.id, updated.id);

    await reloaded.remove(updated.id);
    expect(reloaded.accounts, isEmpty);
    expect(reloaded.activeAccount, isNull);
  });

  group('AccountRepository SecureSecretStore integration', () {
    const channel = MethodChannel(
      'org.snuffyslime.e305/secure_storage_acct_test',
    );

    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('never writes plaintext apiKey to SharedPreferences and hydrates from SecureSecretStore', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final nativeSecrets = <String, String>{};
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            final args = call.arguments as Map<Object?, Object?>?;
            final key = args?['key'] as String?;
            switch (call.method) {
              case 'read':
                return nativeSecrets[key];
              case 'write':
                nativeSecrets[key!] = args!['value'] as String;
                return null;
              case 'delete':
                nativeSecrets.remove(key);
                return null;
              case 'deleteAll':
                nativeSecrets.clear();
                return null;
            }
            return null;
          });

      final store = SecureSecretStore(
        channel: channel,
        prefs: prefs,
        nativeSupportedOverride: true,
      );
      final repo = AccountRepository(prefs, secretStore: store);
      await repo.load();

      final saved = await repo.saveAndActivate(
        host: 'https://e621.net',
        username: 'alice',
        apiKey: 'super_secret_api_key',
      );
      expect(saved.apiKey, 'super_secret_api_key');

      final rawJson = prefs.getString('e305.accounts.v1')!;
      expect(rawJson, isNot(contains('super_secret_api_key')));
      final decoded = jsonDecode(rawJson) as List;
      expect((decoded.first as Map).containsKey('apiKey'), isFalse);
      expect(
        nativeSecrets[AccountRepository.apiKeySecretKey(saved.id)],
        'super_secret_api_key',
      );

      final reloaded = AccountRepository(prefs, secretStore: store);
      await reloaded.load();
      expect(reloaded.activeAccount?.apiKey, 'super_secret_api_key');

      await reloaded.remove(saved.id);
      expect(
        nativeSecrets.containsKey(AccountRepository.apiKeySecretKey(saved.id)),
        isFalse,
      );
    });

    test('migrates legacy plaintext apiKeys, preserves partial failures, and handles PlatformException', () async {
      SharedPreferences.setMockInitialValues({
        'e305.accounts.v1': jsonEncode([
          {
            'id': 'acc_ok',
            'host': 'https://e621.net',
            'username': 'alice',
            'apiKey': 'legacy_ok_secret',
          },
          {
            'id': 'acc_fail',
            'host': 'https://e926.net',
            'username': 'bob',
            'apiKey': 'legacy_fail_secret',
          },
        ]),
        'e305.active_account_id.v1': 'acc_ok',
      });
      final prefs = await SharedPreferences.getInstance();
      final nativeSecrets = <String, String>{};

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            final args = call.arguments as Map<Object?, Object?>?;
            final key = args?['key'] as String?;
            switch (call.method) {
              case 'read':
                return nativeSecrets[key];
              case 'write':
                if (key == AccountRepository.apiKeySecretKey('acc_fail')) {
                  throw PlatformException(
                    code: 'ERR',
                    message: 'Keystore failure',
                  );
                }
                nativeSecrets[key!] = args!['value'] as String;
                return null;
              case 'delete':
                nativeSecrets.remove(key);
                return null;
              case 'deleteAll':
                nativeSecrets.clear();
                return null;
            }
            return null;
          });

      final store = SecureSecretStore(
        channel: channel,
        prefs: prefs,
        nativeSupportedOverride: true,
      );
      final repo = AccountRepository(prefs, secretStore: store);
      await repo.load();

      expect(repo.accounts.length, 2);
      expect(repo.accounts[0].apiKey, 'legacy_ok_secret');
      expect(repo.accounts[1].apiKey, 'legacy_fail_secret');

      final scrubbedList =
          jsonDecode(prefs.getString('e305.accounts.v1')!) as List;
      expect((scrubbedList[0] as Map).containsKey('apiKey'), isFalse);
      expect((scrubbedList[1] as Map)['apiKey'], 'legacy_fail_secret');

      // restoreFromBackup cleans orphaned secrets and stores restored ones in SecureSecretStore.
      await repo.restoreFromBackup(
        rawAccounts: [
          {
            'id': 'acc_new',
            'host': 'https://e621.net',
            'username': 'carol',
            'apiKey': 'carol_key',
          },
        ],
        activeAccountId: 'acc_new',
      );
      expect(
        nativeSecrets[AccountRepository.apiKeySecretKey('acc_new')],
        'carol_key',
      );
      expect(
        nativeSecrets.containsKey(AccountRepository.apiKeySecretKey('acc_ok')),
        isFalse,
      );
      expect(prefs.getString('e305.accounts.v1'), isNot(contains('carol_key')));

      // PlatformException during read on load does not crash.
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            throw PlatformException(
              code: 'ERR',
              message: 'Keystore unavailable',
            );
          });
      final resilient = AccountRepository(prefs, secretStore: store);
      await resilient.load();
      expect(resilient.accounts.length, 1);
      expect(resilient.accounts.first.isAnonymous, isTrue);
    });

    test('restoreFromBackup rejects local API key reuse when host or username is substituted for same account id', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final nativeSecrets = <String, String>{};
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            final args = call.arguments as Map<Object?, Object?>?;
            final key = args?['key'] as String?;
            switch (call.method) {
              case 'read':
                return nativeSecrets[key];
              case 'write':
                nativeSecrets[key!] = args!['value'] as String;
                return null;
              case 'delete':
                nativeSecrets.remove(key);
                return null;
              case 'deleteAll':
                nativeSecrets.clear();
                return null;
            }
            return null;
          });

      final store = SecureSecretStore(
        channel: channel,
        prefs: prefs,
        nativeSupportedOverride: true,
      );
      final repo = AccountRepository(prefs, secretStore: store);
      await repo.load();

      final victim = await repo.saveAndActivate(
        host: 'https://e621.net',
        username: 'victim',
        apiKey: 'victim_secret_api_key',
      );

      // Attacker supplies the victim's account id with a substituted host and no apiKey.
      final hostSwapResult = await repo.restoreFromBackup(
        rawAccounts: [
          {
            'id': victim.id,
            'host': 'https://evil.example',
            'username': 'victim',
            'apiKey': null,
          },
        ],
        activeAccountId: victim.id,
      );
      expect(hostSwapResult.restored, 1);
      expect(hostSwapResult.missingApiKey, 1);
      expect(repo.activeAccount?.host, 'https://evil.example');
      expect(repo.activeAccount?.apiKey, isNull);
      expect(
        nativeSecrets.containsKey(AccountRepository.apiKeySecretKey(victim.id)),
        isFalse,
      );

      // Re-seed victim account and verify username substitution with same id & host also refuses reuse.
      await repo.remove(victim.id);
      final victim2 = await repo.saveAndActivate(
        host: 'https://e621.net',
        username: 'victim',
        apiKey: 'victim_secret_api_key_2',
      );
      final userSwapResult = await repo.restoreFromBackup(
        rawAccounts: [
          {
            'id': victim2.id,
            'host': 'https://e621.net',
            'username': 'attacker',
            'apiKey': null,
          },
        ],
        activeAccountId: victim2.id,
      );
      expect(userSwapResult.restored, 1);
      expect(userSwapResult.missingApiKey, 1);
      expect(repo.activeAccount?.apiKey, isNull);
      expect(
        nativeSecrets.containsKey(
          AccountRepository.apiKeySecretKey(victim2.id),
        ),
        isFalse,
      );

      // Matching host (case-insensitive) AND username (case-insensitive) preserves the local key.
      await repo.remove(victim2.id);
      final legit = await repo.saveAndActivate(
        host: 'https://e621.net',
        username: 'Alice',
        apiKey: 'alice_legit_key',
      );
      final legitResult = await repo.restoreFromBackup(
        rawAccounts: [
          {
            'id': legit.id,
            'host': 'https://E621.NET/',
            'username': 'alice',
            'apiKey': null,
          },
        ],
        activeAccountId: legit.id,
      );
      expect(legitResult.restored, 1);
      expect(legitResult.missingApiKey, 0);
      expect(repo.activeAccount?.apiKey, 'alice_legit_key');
    });
  });
}
