import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/data/storage/app_storage_service.dart';
import 'package:e305/data/uploads/upload_url_rules.dart';
import 'package:e305/ui/uploads/upload_post_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _UploadRulesAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    final Object body;
    if (path.endsWith('/upload_whitelists.json')) {
      body = [
        {
          'id': 1,
          'domain': r'.+\.twimg\.com',
          'path': r'\/.+',
          'allowed': true,
          'reason': '',
          'note': 'Twitter',
          'hidden': false,
        },
        {
          'id': 2,
          'domain': r'cdn\.discordapp\.com',
          'path': r'\/.+',
          'allowed': true,
          'reason': '',
          'note': 'Discord',
          'hidden': false,
        },
      ];
    } else if (path.endsWith('/upload_url_rules.json')) {
      body = const <Object>[];
    } else if (path.contains('/upload_limit.json')) {
      body = {'upload_limit': 10};
    } else {
      body = const <Object>[];
    }
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _StubStorageService implements AppStorageService {
  @override
  bool get supportsNativeDirectoryPicker => false;

  @override
  bool get supportsNativeFilePicker => false;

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
    String mimeType = 'application/octet-stream',
  }) async =>
      StoredFileWriteResult(name: fileName, location: '$directory/$fileName');

  @override
  Future<List<StoredFileEntry>> listFiles(String directory) async => const [];

  @override
  Future<StoredFileWriteResult> renameFile({
    required String directory,
    required StoredFileEntry entry,
    required String newFileName,
  }) async =>
      StoredFileWriteResult(name: newFileName, location: '$directory/$newFileName');

  @override
  String describeDirectory(
    String? directory, {
    String? label,
    required String defaultDescription,
  }) => label ?? directory ?? defaultDescription;
}

void main() {
  setUp(() {
    UploadUrlRulesCache.instance.clear();
  });

  test(
    'UploadUrlRuleEngine evaluates whitelists, direct-URL fixes, webpage detection & source cleanup',
    () {
      final whitelists = [
        UploadWhitelistRule(
          id: 1,
          domain: r'.+\.twimg\.com',
          path: r'\/.+',
          allowed: true,
          note: 'Twitter',
        ),
        UploadWhitelistRule(
          id: 2,
          domain: r'cdn\.discordapp\.com',
          path: r'\/.+',
          allowed: true,
          note: 'Discord',
        ),
        UploadWhitelistRule(
          id: 3,
          domain: r'[^.]+\.furaffinity\.net',
          path: r'\/.+',
          allowed: true,
          note: 'FurAffinity',
        ),
      ];

      // 1. Twitter name=large -> name=orig.
      final tw = UploadUrlRuleEngine.evaluateDirectUrl(
        'https://pbs.twimg.com/media/Abc123?format=jpg&name=large',
        whitelists: whitelists,
      );
      expect(tw.isWhitelisted, isTrue);
      expect(tw.fixSuggestion, isNotNull);
      expect(
        tw.fixSuggestion!.fixedUrl,
        'https://pbs.twimg.com/media/Abc123?format=jpg&name=orig',
      );

      // Already name=orig -> no fix suggested, whitelisted badge shown.
      final twOrig = UploadUrlRuleEngine.evaluateDirectUrl(
        'https://pbs.twimg.com/media/Abc123?format=jpg&name=orig',
        whitelists: whitelists,
      );
      expect(twOrig.isWhitelisted, isTrue);
      expect(twOrig.fixSuggestion, isNull);

      // 2. Discord media proxy -> cdn.discordapp.com (preserving auth params, stripping resize).
      final discord = UploadUrlRuleEngine.evaluateDirectUrl(
        'https://media.discordapp.net/attachments/1/2/art.png?ex=abc&width=640&height=480',
        whitelists: whitelists,
      );
      expect(discord.fixSuggestion, isNotNull);
      expect(
        discord.fixSuggestion!.fixedUrl,
        'https://cdn.discordapp.com/attachments/1/2/art.png?ex=abc',
      );

      // 3. FurAffinity legacy d.facdn.net -> d.furaffinity.net.
      final fa = UploadUrlRuleEngine.evaluateDirectUrl(
        'http://d.facdn.net/art/artist/12345.png',
        whitelists: whitelists,
      );
      expect(
        fa.fixSuggestion?.fixedUrl,
        'https://d.furaffinity.net/art/artist/12345.png',
      );

      // 4. Reddit preview.redd.it -> i.redd.it.
      final reddit = UploadUrlRuleEngine.evaluateDirectUrl(
        'https://preview.redd.it/fox123.png?width=640&auto=webp',
      );
      expect(reddit.fixSuggestion?.fixedUrl, 'https://i.redd.it/fox123.png');

      // 5. Gallery webpage pasted in Direct URL is flagged cleanly.
      final page = UploadUrlRuleEngine.evaluateDirectUrl(
        'https://x.com/artist/status/1234567890?s=20&t=xyz',
        whitelists: whitelists,
      );
      expect(page.isLikelyWebPage, isTrue);

      // 6. Source URL cleanup normalizes vxtwitter, FA /full/, and strips tracking params.
      final rawSources = [
        'https://vxtwitter.com/artist/status/12345?s=20&t=abc',
        'http://furaffinity.net/full/987654/',
        '-https://dead.example.com/old',
      ].join('\n');
      final sourceFixes = UploadUrlRuleEngine.evaluateSourceUrls(rawSources);
      expect(sourceFixes.length, 2);
      final cleaned = UploadUrlRuleEngine.applySourceUrlFixes(rawSources);
      expect(
        cleaned,
        [
          'https://x.com/artist/status/12345',
          'https://www.furaffinity.net/view/987654/',
          '-https://dead.example.com/old',
        ].join('\n'),
      );
    },
  );

  testWidgets(
    'UploadPostScreen applies live Direct URL auto-fixes, Move to Sources, and Source URL cleanups',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accountRepo = AccountRepository(prefs);
      await accountRepo.load();
      await accountRepo.saveAndActivate(
        host: 'https://e926.net',
        username: 'uploader',
        apiKey: 'secret',
      );
      final settingsRepo = SettingsRepository(prefs);
      await settingsRepo.load();
      await settingsRepo.setHasAcknowledgedUploadGuidelines(true);

      final dio = Dio()..httpClientAdapter = _UploadRulesAdapter();
      final api = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: UploadPostScreen(
            accountRepository: accountRepo,
            apiClient: api,
            storageService: _StubStorageService(),
            settingsRepository: settingsRepo,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to Direct URL mode.
      await tester.tap(find.text('Direct URL'));
      await tester.pumpAndSettle();

      // Enter Twitter name=large URL -> recommended fix card appears -> tap Apply fix.
      await tester.enterText(
        find.byKey(const ValueKey('upload_direct_url_input')),
        'https://pbs.twimg.com/media/TestImg?format=png&name=large',
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('direct_url_fix_card')), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('apply_direct_url_fix_button')),
      );
      await tester.pumpAndSettle();

      final urlField = tester.widget<TextField>(
        find.byKey(const ValueKey('upload_direct_url_input')),
      );
      expect(
        urlField.controller?.text,
        'https://pbs.twimg.com/media/TestImg?format=png&name=orig',
      );
      expect(
        find.byKey(const ValueKey('direct_url_whitelisted_badge')),
        findsOneWidget,
      );

      // Paste a gallery webpage URL -> Move to Sources moves & cleans it into Sources.
      await tester.enterText(
        find.byKey(const ValueKey('upload_direct_url_input')),
        'https://vxtwitter.com/foxartist/status/999?s=20&t=track',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('direct_url_webpage_card')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('move_url_to_sources_button')),
      );
      await tester.pumpAndSettle();

      final sourcesField = tester.widget<TextField>(
        find.byKey(const ValueKey('upload_sources_input')),
      );
      expect(sourcesField.controller?.text, 'https://x.com/foxartist/status/999');
      expect(urlField.controller?.text, isEmpty);
    },
  );
}
