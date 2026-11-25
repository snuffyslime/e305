import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/downloads/background_download_notifier.dart';
import 'package:e305/data/security/secure_secret_store.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/data/share/native_share_service.dart';
import 'package:e305/data/storage/app_storage_service.dart';
import 'package:e305/data/system/system_diagnostics_api.dart';
import 'package:e305/ui/listings/listing_scaffold_widgets.dart';
import 'package:e305/ui/post_viewer/tag_category_colors.dart';
import 'package:e305/ui/system/server_status_and_exports_sheets.dart';
import 'package:e305/ui/system/site_stats_screen.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/bottom_chrome.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _fullStatsPayload({int activePosts = 5241920}) => {
  'started': '2007-02-10T00:00:00.000Z',
  'total_posts': 5700000,
  'active_posts': activePosts,
  'deleted_posts': 412000,
  'existing_posts': activePosts + 412000,
  'destroyed_posts': 46080,
  'total_votes': 84200000,
  'total_notes': 194500,
  'total_favorites': 192500000,
  'total_pools': 48200,
  'public_sets': 61200,
  'private_sets': 38800,
  'total_sets': 100000,
  'average_posts_per_pool': 31.4,
  'average_posts_per_set': 54.2,
  'safe_posts': 1520000,
  'questionable_posts': 980000,
  'explicit_posts': 2741920,
  'jpg_posts': 2900000,
  'png_posts': 1850000,
  'webp_posts': 120000,
  'gif_posts': 170000,
  'swf_posts': 11920,
  'webm_posts': 150000,
  'mp4_posts': 40000,
  'average_file_size': 3685420.5,
  'total_file_size': 20260000000000, // ~18.43 TB
  'average_posts_per_day': 812,
  'total_users': 945000,
  'anonymous_users': 1,
  'blocked_users': 14200,
  'member_users': 915000,
  'privileged_users': 14500,
  'former_staff_users': 42,
  'staff_users': 18,
  'janitor_users': 34,
  'moderator_users': 14,
  'admin_users': 6,
  'unactivated_users': 1185,
  'total_dmails': 1680000,
  'average_registrations_per_day': 134,
  'active_users': 182400,
  'total_comments': 14900000,
  'active_comments': 14450000,
  'hidden_comments': 390000,
  'deleted_comments': 60000,
  'average_comments_per_day': 2100,
  'total_forum_threads': 74200,
  'total_forum_posts': 1820000,
  'average_posts_per_thread': 24,
  'average_forum_posts_per_day': 260,
  'total_blips': 920000,
  'active_blips': 880000,
  'deleted_blips': 35000,
  'destroyed_blips': 5000,
  'average_blips_per_day': 140,
  'total_tags': 1120000,
  'general_tags': 125000,
  'species_tags': 48000,
  'character_tags': 540000,
  'copyright_tags': 95000,
  'artist_tags': 280000,
  'contributor_tags': 8400,
  'invalid_tags': 4200,
  'lore_tags': 1400,
  'meta_tags': 18000,
  'updated_at': '2026-11-22T06:00:00.000Z',
};

List<Map<String, dynamic>> _sampleDbExports() => [
  {
    'name': 'posts',
    'file_name': 'posts-2026-11-22.csv.gz',
    'file_size': 1610612736, // 1.50 GB
    'updated_at': '2026-11-22T04:00:00.000Z',
    'url': 'https://e621.net/db_export/posts-2026-11-22.csv.gz',
    'checksum':
        'a3f4c891e0b27d556129ab45cd7890ef1234567890abcdef1234567890abcdef',
  },
  {
    'name': 'bulk_update_requests',
    'file_name': 'bulk_update_requests-2026-11-18.csv.gz',
    'file_size': 15728640, // 15.0 MB
    'updated_at': '2026-11-18T04:00:00.000Z',
    'url': 'https://e621.net/db_export/bulk_update_requests-2026-11-18.csv.gz',
    'checksum':
        '99887766554433221100ffeeddccbbaa99887766554433221100ffeeddccbbaa',
  },
];

List<Map<String, dynamic>> _sampleApiKeys() => [
  {
    'id': 42,
    'user_id': 7,
    'name': 'e305 Android',
    'permissions': ['posts:read', 'favorites:write'],
    'uses': 1284,
    'last_used_at': '2026-11-22T06:30:00.000Z',
    'last_used_ip_address': '203.0.113.10',
    'last_user_agent': 'e305/1.0 (by tester)',
    'expires_at': '2026-12-06T07:00:00.000Z',
    'created_at': '2026-01-01T00:00:00.000Z',
    'updated_at': '2026-11-22T06:30:00.000Z',
  },
  {
    'id': 43,
    'user_id': 7,
    'name': 'Legacy Script',
    'permissions': <String>[],
    'uses': 12,
    'last_used_at': null,
    'last_used_ip_address': null,
    'last_user_agent': null,
    'expires_at': null,
    'created_at': '2025-05-01T00:00:00.000Z',
    'updated_at': '2025-05-01T00:00:00.000Z',
  },
];

class _MockSystemAdapter implements HttpClientAdapter {
  final List<Uri> requestedUris = [];
  int statsFetchCount = 0;

  int statsStatusCode = 200;

  int statusCode = 200;
  Object statusBody = {
    'status': 'ok',
    'timestamp': '2026-11-22T07:00:00.120Z',
  };

  int healthCode = 200;
  String healthBody = 'OK';

  int apiKeysStatusCode = 200;
  Object apiKeysBody = _sampleApiKeys();

  int dbExportsStatusCode = 200;
  Object dbExportsBody = _sampleDbExports();

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requestedUris.add(options.uri);
    final path = options.uri.path;

    if (path.endsWith('/stats.json')) {
      statsFetchCount++;
      if (statsStatusCode != 200) {
        return ResponseBody.fromString(
          jsonEncode({'success': false, 'message': 'Stats unavailable'}),
          statsStatusCode,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
      }
      return ResponseBody.fromString(
        jsonEncode(_fullStatsPayload(activePosts: 5241920 + statsFetchCount)),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }

    if (path.endsWith('/status.json')) {
      final raw = statusBody is String
          ? statusBody as String
          : jsonEncode(statusBody);
      return ResponseBody.fromString(
        raw,
        statusCode,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }

    if (path.endsWith('/health')) {
      return ResponseBody.fromString(
        healthBody,
        healthCode,
        headers: {
          Headers.contentTypeHeader: ['text/plain'],
        },
      );
    }

    if (path.endsWith('/db_exports.json')) {
      return ResponseBody.fromString(
        jsonEncode(dbExportsBody),
        dbExportsStatusCode,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }

    if (path.endsWith('/api_keys.json')) {
      return ResponseBody.fromString(
        jsonEncode(apiKeysBody),
        apiKeysStatusCode,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }

    return ResponseBody.fromString(
      '{"success":false,"reason":"not found"}',
      404,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _TimeoutHealthMockAdapter extends _MockSystemAdapter {
  _TimeoutHealthMockAdapter() {
    statusCode = 404;
    statusBody = {'success': false, 'reason': 'not found'};
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.uri.path.endsWith('/health')) {
      requestedUris.add(options.uri);
      throw DioException.receiveTimeout(
        timeout: const Duration(seconds: 10),
        requestOptions: options,
      );
    }
    return super.fetch(options, requestStream, cancelFuture);
  }
}

E621ApiClient _makeClient(_MockSystemAdapter adapter) {
  final dio = Dio()..httpClientAdapter = adapter;
  return E621ApiClient(
    dio: dio,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
    retryDelay: Duration.zero,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final fixedNow = DateTime.utc(2026, 11, 22, 7, 0, 0);

  group('SiteStatsSnapshot & formatting utilities', () {
    test('parses all 65 numeric stats metrics plus started & updatedAt', () {
      final snapshot = SiteStatsSnapshot.fromJson(_fullStatsPayload());

      expect(snapshot.started, DateTime.utc(2007, 2, 10));
      expect(snapshot.updatedAt, DateTime.utc(2026, 11, 22, 6, 0));
      expect(snapshot.totalPosts, 5700000);
      expect(snapshot.activePosts, 5241920);
      expect(snapshot.deletedPosts, 412000);
      expect(snapshot.existingPosts, 5653920);
      expect(snapshot.destroyedPosts, 46080);
      expect(snapshot.totalVotes, 84200000);
      expect(snapshot.totalNotes, 194500);
      expect(snapshot.totalFavorites, 192500000);
      expect(snapshot.totalPools, 48200);
      expect(snapshot.publicSets, 61200);
      expect(snapshot.privateSets, 38800);
      expect(snapshot.totalSets, 100000);
      expect(snapshot.averagePostsPerPool, closeTo(31.4, 0.001));
      expect(snapshot.averagePostsPerSet, closeTo(54.2, 0.001));
      expect(snapshot.safePosts, 1520000);
      expect(snapshot.questionablePosts, 980000);
      expect(snapshot.explicitPosts, 2741920);
      expect(snapshot.jpgPosts, 2900000);
      expect(snapshot.pngPosts, 1850000);
      expect(snapshot.webpPosts, 120000);
      expect(snapshot.gifPosts, 170000);
      expect(snapshot.swfPosts, 11920);
      expect(snapshot.webmPosts, 150000);
      expect(snapshot.mp4Posts, 40000);
      expect(snapshot.averageFileSize, closeTo(3685420.5, 0.1));
      expect(snapshot.totalFileSize, 20260000000000);
      expect(snapshot.postsPerDay, 812);
      expect(snapshot.totalUsers, 945000);
      expect(snapshot.activeUsers3Months, 182400);
      expect(snapshot.memberUsers, 915000);
      expect(snapshot.privilegedUsers, 14500);
      expect(snapshot.totalStaffUsers, 18 + 34 + 14 + 6);
      expect(snapshot.totalDmails, 1680000);
      expect(snapshot.totalComments, 14900000);
      expect(snapshot.totalForumThreads, 74200);
      expect(snapshot.totalForumPosts, 1820000);
      expect(snapshot.totalBlips, 920000);
      expect(snapshot.totalTags, 1120000);
      expect(snapshot.generalTags, 125000);
      expect(snapshot.speciesTags, 48000);
      expect(snapshot.characterTags, 540000);
      expect(snapshot.copyrightTags, 95000);
      expect(snapshot.artistTags, 280000);
      expect(snapshot.contributorTags, 8400);
      expect(snapshot.invalidTags, 4200);
      expect(snapshot.loreTags, 1400);
      expect(snapshot.metaTags, 18000);
      expect(snapshot.totalCategorizedTags, 1120000);
    });

    test('formats byte sizes, compact numbers, and site age cleanly', () {
      expect(formatByteSize(0), '0 B');
      expect(formatByteSize(512), '512 B');
      expect(formatByteSize(15728640), '15.0 MB');
      expect(formatByteSize(1610612736), '1.50 GB');
      expect(formatByteSize(20260000000000), '18.4 TB');
      expect(formatCompactNumber(5241920), '5.24M');
      expect(formatCompactNumber(182400), '182.4K');
      expect(formatCompactNumber(9842), '9,842');
      expect(formatSiteAge(const Duration(days: 365 * 19 + 280)), '19y 9m');
    });
  });

  group('SystemDiagnosticsApi', () {
    final account = SiteAccount(
      id: 'acc-1',
      host: 'https://e621.net',
      username: 'tester',
      apiKey: 'secret_key',
    );

    test('checkServerHealth succeeds via /status.json with timestamp', () async {
      final adapter = _MockSystemAdapter();
      final api = SystemDiagnosticsApi(_makeClient(adapter), clock: () => fixedNow);

      final result = await api.checkServerHealth(account: account);

      expect(result.isHealthy, isTrue);
      expect(result.statusText, 'ok');
      expect(result.latencyMs, greaterThanOrEqualTo(0));
      expect(result.serverTimestamp, DateTime.utc(2026, 11, 22, 7, 0, 0, 120));
      expect(result.clockDrift(referenceTime: fixedNow)?.inMilliseconds, 120);
      expect(result.usedFallbackHealthEndpoint, isFalse);
      expect(adapter.requestedUris.single.path, '/status.json');
    });

    test('checkServerHealth falls back to /health text/plain OK', () async {
      final adapter = _MockSystemAdapter()
        ..statusCode = 500
        ..statusBody = {'message': 'status endpoint down'}
        ..healthCode = 200
        ..healthBody = 'OK';
      final api = SystemDiagnosticsApi(_makeClient(adapter), clock: () => fixedNow);

      final result = await api.checkServerHealth(account: account);

      expect(result.isHealthy, isTrue);
      expect(result.usedFallbackHealthEndpoint, isTrue);
      expect(
        adapter.requestedUris.map((u) => u.path),
        ['/status.json', '/health'],
      );
    });

    test('checkServerHealth reports unreachable when both probes fail', () async {
      final adapter = _MockSystemAdapter()
        ..statusCode = 502
        ..statusBody = {'message': 'Bad Gateway'}
        ..healthCode = 502
        ..healthBody = 'Bad Gateway';
      final api = SystemDiagnosticsApi(_makeClient(adapter), clock: () => fixedNow);

      final result = await api.checkServerHealth(account: account);

      expect(result.isHealthy, isFalse);
      expect(result.statusText, 'unreachable');
      expect(result.errorMessage, contains('Bad Gateway'));
    });

    test('checkServerHealth falls back to /stats.json when /status.json returns 404 and /health returns 403', () async {
      final adapter = _MockSystemAdapter()
        ..statusCode = 404
        ..statusBody = {'success': false, 'reason': 'not found'}
        ..healthCode = 403
        ..healthBody = 'Just a moment...';
      final api = SystemDiagnosticsApi(_makeClient(adapter), clock: () => fixedNow);

      final result = await api.checkServerHealth(account: account);

      expect(result.isHealthy, isTrue);
      expect(result.usedFallbackHealthEndpoint, isTrue);
      expect(result.probeEndpoint, '/stats.json');
      expect(result.errorMessage, isNull);
      expect(
        adapter.requestedUris.map((u) => u.path),
        ['/status.json', '/health', '/stats.json'],
      );
    });

    test('checkServerHealth fails immediately without probing /stats.json on 404 /status.json + timeout /health', () async {
      final adapter = _TimeoutHealthMockAdapter();
      final api = SystemDiagnosticsApi(_makeClient(adapter), clock: () => fixedNow);

      final result = await api.checkServerHealth(account: account);

      expect(result.isHealthy, isFalse);
      expect(result.statusText, 'unreachable');
      expect(
        adapter.requestedUris.map((u) => u.path),
        ['/status.json', '/health', '/health'],
      );
      expect(adapter.statsFetchCount, 0);
    });

    test('fetchDbExports and fetchApiKeys parse API responses', () async {
      final adapter = _MockSystemAdapter();
      final api = SystemDiagnosticsApi(_makeClient(adapter), clock: () => fixedNow);

      final exports = await api.fetchDbExports(account: account);
      expect(exports, hasLength(2));
      expect(exports.first.displayName, 'Posts');
      expect(exports.first.isFresh(now: fixedNow), isTrue);
      expect(exports[1].displayName, 'Bulk Update Requests');
      expect(exports[1].isFresh(now: fixedNow), isFalse);

      final keys = await api.fetchApiKeys(account: account);
      expect(keys, hasLength(2));
      expect(keys.first.name, 'e305 Android');
      expect(keys.first.uses, 1284);
      expect(keys.first.lastIpAddress, '203.0.113.10');
      expect(keys.first.permissions, ['posts:read', 'favorites:write']);
      expect(keys.first.isExpired(now: fixedNow), isFalse);
    });
  });

  group('NativeShareService', () {
    const channel = MethodChannel(NativeShareService.channelName);

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('falls back to clipboard when native share plugin is missing', () async {
      final copied = <String>[];
      final service = NativeShareService(
        channel: const MethodChannel('org.snuffyslime.e305/share_unregistered'),
        clipboardWriter: (text) async => copied.add(text),
      );

      final textOutcome = await service.shareText(
        'https://e621.net/posts/12345',
        subject: 'Post #12345',
      );
      expect(textOutcome, ShareOutcome.copiedToClipboard);
      expect(copied, ['https://e621.net/posts/12345']);

      final fileOutcome = await service.shareFile(
        filePath: '/tmp/post_12345.png',
        mimeType: 'image/png',
        fallbackCopyText: 'https://e621.net/posts/12345',
      );
      expect(fileOutcome, ShareOutcome.copiedToClipboard);
      expect(copied, [
        'https://e621.net/posts/12345',
        'https://e621.net/posts/12345',
      ]);
    });

    test('returns sharedNatively when platform channel handles calls', () async {
      final recordedCalls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            recordedCalls.add(call);
            return true;
          });

      final copied = <String>[];
      final service = NativeShareService(
        channel: channel,
        clipboardWriter: (text) async => copied.add(text),
      );

      final textOutcome = await service.shareText(
        'Hello e305',
        subject: 'Greeting',
      );
      final fileOutcome = await service.shareFile(
        filePath: '/tmp/art.png',
        mimeType: 'image/png',
      );

      expect(textOutcome, ShareOutcome.sharedNatively);
      expect(fileOutcome, ShareOutcome.sharedNatively);
      expect(copied, isEmpty);
      expect(recordedCalls.map((c) => c.method), ['shareText', 'shareFile']);
    });
  });

  group('SecureSecretStore', () {
    const channel = MethodChannel(SecureSecretStore.channelName);

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('transparently falls back to SharedPreferences for read/write/delete', () async {
      SharedPreferences.setMockInitialValues({'unrelated.key': 'keep_me'});
      final prefs = await SharedPreferences.getInstance();

      final store = SecureSecretStore(
        channel: const MethodChannel('org.snuffyslime.e305/secure_missing'),
        prefs: prefs,
        nativeSupportedOverride: true,
      );

      expect(await store.read('account.1.apiKey'), isNull);
      expect(store.isUsingFallback, isTrue);

      await store.write('account.1.apiKey', 'secret_alpha');
      await store.write('account.2.apiKey', 'secret_beta');

      expect(
        prefs.getString('${SecureSecretStore.fallbackKeyPrefix}account.1.apiKey'),
        'secret_alpha',
      );
      expect(await store.read('account.1.apiKey'), 'secret_alpha');

      await store.delete('account.1.apiKey');
      expect(await store.read('account.1.apiKey'), isNull);
      expect(await store.read('account.2.apiKey'), 'secret_beta');

      await store.deleteAll();
      expect(await store.read('account.2.apiKey'), isNull);
      // Must never disturb non-secret SharedPreferences entries.
      expect(prefs.getString('unrelated.key'), 'keep_me');
    });

    test('uses native MethodChannel when registered and migrates safely', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final nativeMap = <String, String>{};

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            final args = call.arguments as Map<Object?, Object?>?;
            final key = args?['key'] as String?;
            switch (call.method) {
              case 'read':
                return nativeMap[key];
              case 'write':
                nativeMap[key!] = args!['value'] as String;
                return null;
              case 'delete':
                nativeMap.remove(key);
                return null;
              case 'deleteAll':
                nativeMap.clear();
                return null;
            }
            return null;
          });

      final store = SecureSecretStore(
        channel: channel,
        prefs: prefs,
        nativeSupportedOverride: true,
      );
      final scrubbed = <String>[];

      final migration = await store.migratePlaintextSecrets(
        {
          'acc_1': 'api_key_one',
          'acc_2': 'api_key_two',
          'acc_empty': '',
        },
        onMigrated: (key) async => scrubbed.add(key),
      );

      expect(migration.migratedCount, 2);
      expect(migration.skippedCount, 1);
      expect(migration.hasFailures, isFalse);
      expect(migration.usedNativeBackend, isTrue);
      expect(scrubbed, ['acc_1', 'acc_2']);
      expect(await store.read('acc_1'), 'api_key_one');
      expect(await store.read('acc_2'), 'api_key_two');

      // Second migration pass skips already-stored keys safely.
      final secondPass = await store.migratePlaintextSecrets({
        'acc_1': 'api_key_one',
      });
      expect(secondPass.migratedCount, 0);
      expect(secondPass.skippedCount, 1);
    });

    test('promotes fallback values to native store and cleans stale fallback on write/delete/deleteAll', () async {
      SharedPreferences.setMockInitialValues({
        '${SecureSecretStore.fallbackKeyPrefix}acc_fb': 'fallback_secret',
        '${SecureSecretStore.fallbackKeyPrefix}acc_stale': 'stale_secret',
        'unrelated.pref': 'keep',
      });
      final prefs = await SharedPreferences.getInstance();
      final nativeMap = <String, String>{};

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            final args = call.arguments as Map<Object?, Object?>?;
            final key = args?['key'] as String?;
            switch (call.method) {
              case 'read':
                return nativeMap[key];
              case 'write':
                nativeMap[key!] = args!['value'] as String;
                return null;
              case 'delete':
                nativeMap.remove(key);
                return null;
              case 'deleteAll':
                nativeMap.clear();
                return null;
            }
            return null;
          });

      final store = SecureSecretStore(
        channel: channel,
        prefs: prefs,
        nativeSupportedOverride: true,
      );
      final scrubbed = <String>[];
      final res = await store.migratePlaintextSecrets(
        {'acc_fb': 'fallback_secret'},
        onMigrated: (k) async => scrubbed.add(k),
      );
      expect(res.skippedCount, 1);
      expect(nativeMap['acc_fb'], 'fallback_secret');
      expect(
        prefs.getString('${SecureSecretStore.fallbackKeyPrefix}acc_fb'),
        isNull,
      );
      expect(scrubbed, ['acc_fb']);

      await store.write('acc_stale', 'fresh_native');
      expect(nativeMap['acc_stale'], 'fresh_native');
      expect(
        prefs.getString('${SecureSecretStore.fallbackKeyPrefix}acc_stale'),
        isNull,
      );

      await store.delete('acc_stale');
      expect(nativeMap.containsKey('acc_stale'), isFalse);

      await store.deleteAll();
      expect(nativeMap, isEmpty);
      expect(prefs.getString('unrelated.pref'), 'keep');
    });

    test('preserves legacy plaintext source in failedKeys when native write throws PlatformException', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'read') return null;
            if (call.method == 'write') {
              throw PlatformException(code: 'SECURE_STORAGE_ERROR', message: 'Keystore locked');
            }
            return null;
          });

      final store = SecureSecretStore(
        channel: channel,
        prefs: prefs,
        nativeSupportedOverride: true,
      );
      final scrubbed = <String>[];
      final res = await store.migratePlaintextSecrets(
        {'acc_fail': 'secret_val'},
        onMigrated: (k) async => scrubbed.add(k),
      );
      expect(res.hasFailures, isTrue);
      expect(res.failedKeys, ['acc_fail']);
      expect(scrubbed, isEmpty);
    });

    testWidgets('ServerDiagnosticsSheet surfaces informational notice when SecureSecretStore uses fallback', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final fallbackStore = SecureSecretStore(
        channel: const MethodChannel('org.snuffyslime.e305/secure_missing_ui'),
        prefs: prefs,
      );
      await fallbackStore.read('probe');
      expect(fallbackStore.isUsingFallback, isTrue);

      final adapter = _MockSystemAdapter();
      final client = _makeClient(adapter);
      final account = SiteAccount(id: '1', host: 'https://e926.net');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ServerDiagnosticsSheet(
              account: account,
              apiClient: client,
              clock: () => fixedNow,
              secretStore: fallbackStore,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('secure_storage_fallback_notice')),
        findsOneWidget,
      );
    });
  });

  group('System UI widgets', () {
    late AccountRepository accountRepo;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      accountRepo = AccountRepository(prefs);
      await accountRepo.load();
      await accountRepo.saveAndActivate(
        host: 'https://e621.net',
        username: 'tester',
        apiKey: 'secret_key',
      );
    });

    testWidgets('SiteStatsScreen renders hero cards, proportional bars, and refreshes', (
      tester,
    ) async {
      final adapter = _MockSystemAdapter();
      final client = _makeClient(adapter);

      await tester.pumpWidget(
        MaterialApp(
          home: SiteStatsScreen(
            accountRepository: accountRepo,
            apiClient: client,
            clock: () => fixedNow,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Hero stat cards
      expect(find.text('Active Posts'), findsOneWidget);
      expect(find.text('5,241,921'), findsOneWidget);
      expect(find.text('Total Storage'), findsOneWidget);
      expect(find.text('18.4 TB'), findsOneWidget);
      expect(find.text('Posts / Day'), findsOneWidget);
      expect(find.text('812'), findsOneWidget);
      expect(find.text('Total Users'), findsOneWidget);
      expect(find.text('945.0K'), findsOneWidget);
      expect(find.text('Site Age'), findsOneWidget);

      final statsScrollable = find.descendant(
        of: find.byKey(const ValueKey('site_stats_scroll_view')),
        matching: find.byType(Scrollable),
      );

      // Proportional bar cards
      expect(find.text('Rating Split'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('File Formats'),
        250,
        scrollable: statsScrollable,
      );
      expect(find.text('File Formats'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Tags by Category'),
        250,
        scrollable: statsScrollable,
      );
      expect(find.text('Tags by Category'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Community Totals'),
        250,
        scrollable: statsScrollable,
      );
      expect(find.text('Community Totals'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('site_stats_updated_at')),
        250,
        scrollable: statsScrollable,
      );
      expect(find.textContaining('2026-11-22 06:00 UTC'), findsOneWidget);

      // Trigger refresh via floating bottom-right button (AppBar is title-only)
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byType(IconButton),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(ListingFloatingBottomActions),
          matching: find.byKey(const ValueKey('site_stats_refresh_button')),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('site_stats_refresh_button')));
      await tester.pumpAndSettle();
      expect(adapter.statsFetchCount, 2);
    });

    testWidgets('showServerDiagnosticsSheet displays healthy and unreachable states', (
      tester,
    ) async {
      final adapter = _MockSystemAdapter();
      final client = _makeClient(adapter);
      final openedUris = <Uri>[];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () => showServerDiagnosticsSheet(
                    context: context,
                    account: accountRepo.activeAccount!,
                    apiClient: client,
                    onOpenUrl: (uri) async {
                      openedUris.add(uri);
                      return true;
                    },
                    clock: () => fixedNow,
                  ),
                  child: const Text('Open Diagnostics'),
                ),
              ),
            ),
          ),
        ),
      );

      // 1) Healthy state
      await tester.tap(find.text('Open Diagnostics'));
      await tester.pumpAndSettle();

      expect(find.text('Server Diagnostics'), findsOneWidget);
      expect(find.text('Online'), findsOneWidget);
      expect(find.textContaining('ms'), findsWidgets);
      expect(find.textContaining('In sync'), findsOneWidget);

      // 2) Switch mock to unreachable & tap Re-check
      adapter
        ..statusCode = 503
        ..statusBody = {'message': 'Maintenance'}
        ..healthCode = 503
        ..healthBody = 'Maintenance';

      await tester.tap(
        find.byKey(const ValueKey('server_diagnostics_recheck_button')),
      );
      await tester.pumpAndSettle();

      expect(find.text('Unreachable'), findsOneWidget);
      expect(find.text('Open status.e621.church'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('server_diagnostics_status_page_button')),
      );
      await tester.pump();
      expect(openedUris, [Uri.parse('https://status.e621.church')]);
    });

    testWidgets('showServerDiagnosticsSheet displays Online via /stats.json on 404+403 and preserves AMOLED error hairline border', (
      tester,
    ) async {
      final adapter = _MockSystemAdapter()
        ..statusCode = 404
        ..statusBody = {'success': false, 'reason': 'not found'}
        ..healthCode = 403
        ..healthBody = 'Cloudflare challenge';
      final client = _makeClient(adapter);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(
            brightness: Brightness.dark,
            useAmoledDark: true,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () => showServerDiagnosticsSheet(
                    context: context,
                    account: accountRepo.activeAccount!,
                    apiClient: client,
                    clock: () => fixedNow,
                  ),
                  child: const Text('Open Diagnostics'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Diagnostics'));
      await tester.pumpAndSettle();

      expect(find.text('Online'), findsOneWidget);
      expect(find.text('Checked via /stats.json'), findsOneWidget);

      // Switch /stats.json to 503 too -> error card renders with AMOLED hairline border.
      adapter.statsStatusCode = 503;
      await tester.tap(
        find.byKey(const ValueKey('server_diagnostics_recheck_button')),
      );
      await tester.pumpAndSettle();

      expect(find.text('Unreachable'), findsOneWidget);
      final errorCard = tester.widget<Material>(
        find.descendant(
          of: find.byKey(const ValueKey('server_diagnostics_error_card')),
          matching: find.byType(Material),
        ).first,
      );
      final shape = errorCard.shape! as RoundedRectangleBorder;
      expect(shape.side, isNot(BorderSide.none));
      expect(shape.side.width, greaterThan(0));
    });

    testWidgets('DbExportsBrowserScreen renders sizes, freshness, checksum copy & native download', (
      tester,
    ) async {
      final adapter = _MockSystemAdapter();
      final client = _makeClient(adapter);
      final openedUris = <Uri>[];
      final downloadedEntries = <DbExportEntry>[];
      final downloadCompleter = Completer<DbExportDownloadResult>();
      void Function(double?)? progressSink;
      String? copiedClipboard;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              final map = call.arguments as Map<Object?, Object?>;
              copiedClipboard = map['text'] as String?;
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: DbExportsBrowserScreen(
            accountRepository: accountRepo,
            apiClient: client,
            onDownloadExport: (entry, {onProgress, cancelToken}) {
              downloadedEntries.add(entry);
              progressSink = onProgress;
              return downloadCompleter.future;
            },
            onOpenUrl: (uri) async {
              openedUris.add(uri);
              return true;
            },
            clock: () => fixedNow,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Posts'), findsOneWidget);
      expect(find.text('1.50 GB'), findsOneWidget);
      expect(find.textContaining('Fresh · 3h ago'), findsOneWidget);
      expect(find.text('Bulk Update Requests'), findsOneWidget);
      expect(find.text('15.0 MB'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byType(IconButton),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(ListingFloatingBottomActions),
          matching: find.byKey(const ValueKey('db_exports_refresh_button')),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('db_export_copy_sha_posts')));
      await tester.pumpAndSettle();
      expect(
        copiedClipboard,
        'a3f4c891e0b27d556129ab45cd7890ef1234567890abcdef1234567890abcdef',
      );
      expect(
        find.text('Copied SHA-256 checksum for Posts'),
        findsOneWidget,
      );

      // Tapping Download invokes native downloader instead of opening browser.
      await tester.tap(find.byKey(const ValueKey('db_export_download_posts')));
      await tester.pump();
      expect(openedUris, isEmpty);
      expect(downloadedEntries, hasLength(1));
      expect(
        downloadedEntries.single.url,
        'https://e621.net/db_export/posts-2026-11-22.csv.gz',
      );
      expect(
        find.byKey(const ValueKey('db_export_progress_posts')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('db_export_cancel_posts')),
        findsOneWidget,
      );

      progressSink?.call(0.45);
      await tester.pump();
      expect(find.text('Downloading… 45%'), findsOneWidget);

      downloadCompleter.complete(
        const DbExportDownloadResult(
          fileName: 'posts-2026-11-22.csv.gz',
          filePath: '/downloads/e305/posts-2026-11-22.csv.gz',
          destinationDescription:
              'Saved to /downloads/e305/posts-2026-11-22.csv.gz',
        ),
      );
      await tester.pumpAndSettle();
      expect(openedUris, isEmpty);
      expect(
        find.text('Saved to /downloads/e305/posts-2026-11-22.csv.gz'),
        findsWidgets,
      );
      expect(
        find.byKey(const ValueKey('db_export_download_posts')),
        findsOneWidget,
      );
    });

    testWidgets('DbExportsBrowserScreen cancels an active native download cleanly', (
      tester,
    ) async {
      final adapter = _MockSystemAdapter();
      final client = _makeClient(adapter);
      final openedUris = <Uri>[];
      CancelToken? capturedToken;

      await tester.pumpWidget(
        MaterialApp(
          home: DbExportsBrowserScreen(
            accountRepository: accountRepo,
            apiClient: client,
            onDownloadExport: (entry, {onProgress, cancelToken}) async {
              capturedToken = cancelToken;
              final completer = Completer<DbExportDownloadResult>();
              cancelToken?.whenCancel.then((_) {
                if (!completer.isCompleted) {
                  completer.completeError(
                    const ApiException('Download cancelled.', isCancelled: true),
                  );
                }
              });
              return completer.future;
            },
            onOpenUrl: (uri) async {
              openedUris.add(uri);
              return true;
            },
            clock: () => fixedNow,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('db_export_download_posts')));
      await tester.pump();
      expect(capturedToken, isNotNull);
      expect(capturedToken!.isCancelled, isFalse);

      await tester.tap(find.byKey(const ValueKey('db_export_cancel_posts')));
      await tester.pumpAndSettle();

      expect(capturedToken!.isCancelled, isTrue);
      expect(openedUris, isEmpty);
      expect(find.text('Download cancelled for Posts'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('db_export_download_posts')),
        findsOneWidget,
      );
    });

    test('DefaultDbExportDownloader streams natively to downloads dir & SAF tree with foreground notifications', () async {
      final tempRoot = Directory.systemTemp.createTempSync('e305_db_exp_test_');
      addTearDown(() {
        if (tempRoot.existsSync()) {
          tempRoot.deleteSync(recursive: true);
        }
      });

      final payloadBytes = utf8.encode('id,tag_string\n1,fox\n2,wolf\n');
      final downloadDio = Dio()
        ..httpClientAdapter = _StreamBytesAdapter(payloadBytes);
      final notifier = _RecordingDownloadNotifier();

      const entry = DbExportEntry(
        name: 'posts',
        fileName: 'posts-2026-11-22.csv.gz',
        fileSize: 28,
        updatedAt: null,
        url: 'https://e621.net/db_export/posts-2026-11-22.csv.gz',
        checksum: 'abc123',
      );

      // 1) Default Downloads directory (<downloads>/e305/<fileName>)
      final downloadsDir = Directory('${tempRoot.path}/downloads')..createSync();
      final progressValues = <double?>[];
      final downloader = DefaultDbExportDownloader(
        dio: downloadDio,
        backgroundNotifier: notifier,
        downloadsDirResolver: () async => downloadsDir,
        documentsDirResolver: () async => tempRoot,
        tempDirResolver: () async => tempRoot,
      );

      final result = await downloader.download(
        entry,
        onProgress: progressValues.add,
      );
      expect(result.fileName, 'posts-2026-11-22.csv.gz');
      expect(result.filePath, isNotNull);
      final savedFile = File(result.filePath!);
      expect(savedFile.existsSync(), isTrue);
      expect(savedFile.readAsBytesSync(), payloadBytes);
      expect(progressValues, isNotEmpty);
      expect(progressValues.last, 1.0);
      expect(notifier.events, contains('start:db_export'));
      expect(notifier.events, contains('finish:true'));

      // 2) Custom Android SAF content:// tree URI via AppStorageService
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settingsRepo = SettingsRepository(prefs);
      await settingsRepo.load();
      await settingsRepo.setDownloadDirectory(
        'content://com.android.externalstorage.documents/tree/primary%3ADownload',
        label: 'Download',
      );
      final fakeStorage = _RecordingStorageService();
      final safDownloader = DefaultDbExportDownloader(
        dio: downloadDio,
        settingsRepository: settingsRepo,
        storageService: fakeStorage,
        backgroundNotifier: notifier,
        tempDirResolver: () async => tempRoot,
      );

      final safResult = await safDownloader.download(entry);
      expect(fakeStorage.savedCalls, hasLength(1));
      expect(fakeStorage.savedCalls.single.fileName, 'posts-2026-11-22.csv.gz');
      expect(fakeStorage.savedCalls.single.mimeType, 'application/gzip');
      expect(
        safResult.destinationDescription,
        'Saved to Download/posts-2026-11-22.csv.gz',
      );
    });

    testWidgets('showApiKeysSheet renders keys and handles 403 web-session reauth', (
      tester,
    ) async {
      final adapter = _MockSystemAdapter();
      final client = _makeClient(adapter);
      final openedUris = <Uri>[];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () => showApiKeysSheet(
                    context: context,
                    account: accountRepo.activeAccount!,
                    apiClient: client,
                    onOpenUrl: (uri) async {
                      openedUris.add(uri);
                      return true;
                    },
                    clock: () => fixedNow,
                  ),
                  child: const Text('Open API Keys'),
                ),
              ),
            ),
          ),
        ),
      );

      // 1) Successful key list
      await tester.tap(find.text('Open API Keys'));
      await tester.pumpAndSettle();

      expect(find.text('e305 Android'), findsOneWidget);
      expect(find.text('1,284 uses'), findsOneWidget);
      expect(find.text('Expires in 14d'), findsOneWidget);
      expect(find.text('IP 203.0.113.10'), findsOneWidget);
      expect(find.text('e305/1.0 (by tester)'), findsOneWidget);
      expect(find.text('Legacy Script'), findsOneWidget);
      expect(find.text('Never expires'), findsOneWidget);

      // 2) Switch mock to 403 reauth required & refresh
      adapter
        ..apiKeysStatusCode = 403
        ..apiKeysBody = {
          'success': false,
          'reason': 'Access Denied: Reauthentication required',
        };

      await tester.tap(find.byKey(const ValueKey('api_keys_refresh_button')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('api_keys_reauth_notice')),
        findsOneWidget,
      );
      expect(
        find.text('Web-session reauthentication required'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('api_keys_open_web_button')));
      await tester.pump();
      expect(openedUris, [Uri.parse('https://e621.net/api_keys')]);
    });

    testWidgets(
      'SiteStatsScreen Rating Split uses canonical WCAG AA ratingBadgeColor in light and dark modes',
      (tester) async {
        for (final brightness in [Brightness.light, Brightness.dark]) {
          final adapter = _MockSystemAdapter();
          final client = _makeClient(adapter);

          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(
                useMaterial3: true,
                brightness: brightness,
              ),
              home: SiteStatsScreen(
                accountRepository: accountRepo,
                apiClient: client,
                clock: () => fixedNow,
              ),
            ),
          );
          await tester.pumpAndSettle();

          final ratingsCard = find.byKey(const ValueKey('stats_card_ratings'));
          expect(ratingsCard, findsOneWidget);

          final barColors = tester
              .widgetList<ColoredBox>(
                find.descendant(
                  of: ratingsCard,
                  matching: find.byType(ColoredBox),
                ),
              )
              .map((b) => b.color)
              .toSet();
          expect(
            barColors,
            containsAll([
              ratingBadgeColor('s', brightness),
              ratingBadgeColor('q', brightness),
              ratingBadgeColor('e', brightness),
            ]),
          );

          final dotColors = tester
              .widgetList<Container>(
                find.descendant(
                  of: ratingsCard,
                  matching: find.byType(Container),
                ),
              )
              .map((c) => c.decoration)
              .whereType<BoxDecoration>()
              .where((d) => d.shape == BoxShape.circle)
              .map((d) => d.color)
              .whereType<Color>()
              .toSet();
          expect(
            dotColors,
            containsAll([
              ratingBadgeColor('s', brightness),
              ratingBadgeColor('q', brightness),
              ratingBadgeColor('e', brightness),
            ]),
          );
        }
      },
    );

    testWidgets(
      'SiteStatsScreen & DbExportsBrowserScreen enforce 44x44 AppActionPill & pass Light/Dark/AMOLED x 320x568 x 2.0x',
      (tester) async {
        addTearDown(tester.view.reset);

        void expectActionPillUniform44(WidgetTester tester, String label) {
          final pills = find.byType(AppActionPill);
          expect(pills, findsWidgets, reason: '$label: expected AppActionPill');
          final pill = pills.last;
          expect(tester.getSize(pill).height, greaterThanOrEqualTo(48.0));
          for (final element in find
              .descendant(of: pill, matching: find.byType(IconButton))
              .evaluate()) {
            final btn = element.widget as IconButton;
            final box = element.renderObject! as RenderBox;
            expect(btn.visualDensity, isNot(VisualDensity.compact));
            expect(box.size.width, greaterThanOrEqualTo(44.0));
            expect(box.size.height, greaterThanOrEqualTo(44.0));
          }
        }

        final themes = [
          ('Light', buildAppTheme(brightness: Brightness.light)),
          ('Dark', buildAppTheme(brightness: Brightness.dark)),
          ('AMOLED', buildAppTheme(brightness: Brightness.dark, useAmoledDark: true)),
        ];

        for (final (themeName, theme) in themes) {
          tester.view.physicalSize = const Size(320, 568);
          tester.view.devicePixelRatio = 1.0;
          final label = '$themeName 320x568 2.0x';
          final adapter = _MockSystemAdapter();
          final client = _makeClient(adapter);

          // 1) SiteStatsScreen
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              builder: (ctx, child) => MediaQuery(
                data: MediaQuery.of(ctx).copyWith(
                  textScaler: const TextScaler.linear(2.0),
                ),
                child: child!,
              ),
              home: SiteStatsScreen(
                accountRepository: accountRepo,
                apiClient: client,
                clock: () => fixedNow,
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'SiteStats $label');
          expectActionPillUniform44(tester, 'SiteStats $label');
          expect(find.byType(ElevatedButton), findsNothing);

          // 2) DbExportsBrowserScreen
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              builder: (ctx, child) => MediaQuery(
                data: MediaQuery.of(ctx).copyWith(
                  textScaler: const TextScaler.linear(2.0),
                ),
                child: child!,
              ),
              home: DbExportsBrowserScreen(
                accountRepository: accountRepo,
                apiClient: client,
                clock: () => fixedNow,
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'DbExports $label');
          expectActionPillUniform44(tester, 'DbExports $label');

          // 3) ServerDiagnosticsSheet (healthy + unreachable+fallback)
          SharedPreferences.setMockInitialValues({});
          final prefs = await SharedPreferences.getInstance();
          final fallbackStore = SecureSecretStore(
            channel: const MethodChannel('org.snuffyslime.e305/missing_sys_m3c'),
            prefs: prefs,
          );
          await fallbackStore.read('probe');

          adapter
            ..statusCode = 503
            ..statusBody = {'message': 'Maintenance window active'}
            ..healthCode = 503
            ..healthBody = 'Maintenance';
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              builder: (ctx, child) => MediaQuery(
                data: MediaQuery.of(ctx).copyWith(
                  textScaler: const TextScaler.linear(2.0),
                ),
                child: child!,
              ),
              home: Scaffold(
                body: Builder(
                  builder: (context) => Center(
                    child: FilledButton(
                      onPressed: () => showServerDiagnosticsSheet(
                        context: context,
                        account: accountRepo.activeAccount!,
                        apiClient: client,
                        clock: () => fixedNow,
                      ),
                      child: const Text('Diag'),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('Diag'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'DiagSheet $label');
          Navigator.of(
            tester.element(find.byType(ServerDiagnosticsSheet)),
          ).pop();
          await tester.pumpAndSettle();

          // 4) ApiKeysViewerSheet (populated + 403 reauth)
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              builder: (ctx, child) => MediaQuery(
                data: MediaQuery.of(ctx).copyWith(
                  textScaler: const TextScaler.linear(2.0),
                ),
                child: child!,
              ),
              home: Scaffold(
                body: Builder(
                  builder: (context) => Center(
                    child: FilledButton(
                      onPressed: () => showApiKeysSheet(
                        context: context,
                        account: accountRepo.activeAccount!,
                        apiClient: client,
                        clock: () => fixedNow,
                      ),
                      child: const Text('Keys'),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('Keys'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'ApiKeys $label');

          adapter
            ..apiKeysStatusCode = 403
            ..apiKeysBody = {'success': false, 'reason': 'Reauth required'};
          await tester.tap(find.byKey(const ValueKey('api_keys_refresh_button')));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'ApiKeys 403 $label');
          Navigator.of(tester.element(find.byType(ApiKeysViewerSheet))).pop();
          await tester.pumpAndSettle();
        }
      },
    );
  });
}

class _StreamBytesAdapter implements HttpClientAdapter {
  _StreamBytesAdapter(this.bytes);

  final List<int> bytes;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromBytes(
      bytes,
      200,
      headers: {
        Headers.contentLengthHeader: ['${bytes.length}'],
        Headers.contentTypeHeader: ['application/gzip'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _RecordingDownloadNotifier extends NoopBackgroundDownloadNotifier {
  final List<String> events = <String>[];

  @override
  Future<void> startJob({
    required String jobId,
    required String kind,
    required String title,
    String subtitle = '',
    int? progress,
    bool indeterminate = true,
  }) async {
    events.add('start:$kind');
  }

  @override
  Future<void> updateJob({
    required String jobId,
    required String kind,
    required String title,
    String subtitle = '',
    int? progress,
    bool indeterminate = false,
    bool force = false,
  }) async {
    events.add('update:$progress');
  }

  @override
  Future<void> finishJob({
    required String jobId,
    required String kind,
    required String title,
    String subtitle = '',
    required bool success,
    bool showResult = true,
  }) async {
    events.add('finish:$success');
  }

  @override
  Future<void> cancelJob(String jobId) async {
    events.add('cancel:$jobId');
  }
}

class _RecordingStorageService implements AppStorageService {
  final List<({String directory, String fileName, String mimeType})> savedCalls =
      [];

  @override
  bool get supportsNativeDirectoryPicker => true;

  @override
  bool get supportsNativeFilePicker => true;

  @override
  Future<PickedDirectory?> pickDirectory() async => null;

  @override
  Future<PickedMediaFile?> pickMediaFile() async => null;

  @override
  Future<List<PickedMediaFile>> pickMediaFiles() async => const [];

  @override
  Future<String> resolveDefaultBackupDirectory() async => '/tmp';

  @override
  Future<String> writeTextFile({
    required String directory,
    required String fileName,
    required String content,
    String mimeType = 'application/json',
  }) async => '$directory/$fileName';

  @override
  Future<String?> readTextFile({
    required String directory,
    required String fileName,
  }) async => null;

  @override
  Future<StoredFileWriteResult> saveLocalFileToDirectory({
    required String directory,
    required String sourcePath,
    required String fileName,
    required String mimeType,
  }) async {
    savedCalls.add((
      directory: directory,
      fileName: fileName,
      mimeType: mimeType,
    ));
    return StoredFileWriteResult(
      name: fileName,
      location: '$directory/$fileName',
    );
  }

  @override
  Future<List<StoredFileEntry>> listFiles(String directory) async => const [];

  @override
  Future<StoredFileWriteResult> renameFile({
    required String directory,
    required StoredFileEntry entry,
    required String newFileName,
  }) async => StoredFileWriteResult(name: newFileName, location: entry.location);

  @override
  String describeDirectory(
    String? directory, {
    String? label,
    required String defaultDescription,
  }) => label ?? directory ?? defaultDescription;
}
