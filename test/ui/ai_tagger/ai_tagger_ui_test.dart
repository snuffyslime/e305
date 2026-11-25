import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/accounts/user_permissions.dart';
import 'package:e305/data/ai_tagger/ai_tagger_models.dart';
import 'package:e305/data/ai_tagger/ai_tagger_service.dart';
import 'package:e305/data/ai_tagger/huggingface_model_manager.dart';
import 'package:e305/data/ai_tagger/native_ai_tagger_bridge.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/data/storage/app_storage_service.dart';
import 'package:e305/data/tags/tag_database.dart';
import 'package:e305/data/tags/tag_database_repository.dart';
import 'package:e305/ui/ai_tagger/ai_tag_suggestions_sheet.dart';
import 'package:e305/ui/ai_tagger/ai_tagging_warning_dialog.dart';
import 'package:e305/ui/post_viewer/post_editor_sheet.dart';
import 'package:e305/ui/settings/ai_tagger_settings_section.dart';
import 'package:e305/ui/tags/tag_autocomplete.dart';
import 'package:e305/ui/uploads/upload_post_screen.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/expressive_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockNativeBridge implements NativeAiTaggerBridge {
  @override
  Future<bool> isOnnxSupported() async => true;

  @override
  Future<NativeAiAvailability> checkGeminiNanoStatus() async =>
      NativeAiAvailability.available;

  @override
  Future<NativeAiAvailability> downloadGeminiNano() async =>
      NativeAiAvailability.available;

  @override
  Future<String> analyzeWithGeminiNano({
    required String imagePath,
    required String prompt,
  }) async => '{"rating":"s","tags":["anthro","doggy"]}';

  @override
  Future<NativeAiAvailability> checkAppleIntelligenceStatus() async =>
      NativeAiAvailability.requiresOs27;

  @override
  Future<String> analyzeWithAppleIntelligence({
    required String imagePath,
    required String prompt,
  }) async => '{"rating":"s","tags":["anthro"]}';

  @override
  Future<NativeOnnxOutput> runOnnxTagger({
    required String modelPath,
    required String imagePath,
    required OnnxPreprocessConfig preprocess,
    required double threshold,
    required int maxTags,
  }) async =>
      const NativeOnnxOutput(matches: [], headScores: [], totalLabels: 0);

  @override
  Future<void> unloadOnnxModel() async {}
}

class _StubRemoteAiTaggerService extends AiTaggerService {
  _StubRemoteAiTaggerService({required super.settingsRepository})
    : super(nativeBridge: _MockNativeBridge());

  @override
  Future<AiTaggingResult> analyzeImage({
    required AiImageInput image,
    Set<String> existingTags = const {},
    AiTaggerProvider? providerOverride,
    CancelToken? cancelToken,
  }) async {
    return const AiTaggingResult(
      provider: AiTaggerProvider.geminiNano,
      modelLabel: 'Gemini Nano (On-device)',
      databaseChecked: true,
      suggestedRating: 's',
      suggestions: [
        AiTagSuggestion(
          tag: 'anthro',
          matchedInDatabase: true,
          category: 0,
          postCount: 2500000,
        ),
        AiTagSuggestion(
          tag: 'canine',
          matchedInDatabase: true,
          category: 5,
          postCount: 900000,
          resolvedFromAlias: 'doggy',
        ),
      ],
    );
  }
}

class _FakeDioAdapter implements HttpClientAdapter {
  _FakeDioAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);

  @override
  void close({bool force = false}) {}
}

class _FakeStorageService implements AppStorageService {
  _FakeStorageService(this.pickedFile);

  final PickedMediaFile pickedFile;

  @override
  bool get supportsNativeDirectoryPicker => false;

  @override
  bool get supportsNativeFilePicker => true;

  @override
  Future<PickedDirectory?> pickDirectory() async => null;

  @override
  Future<PickedMediaFile?> pickMediaFile() async => pickedFile;

  @override
  Future<List<PickedMediaFile>> pickMediaFiles() async => [pickedFile];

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

Future<TagDatabaseRepository> _buildDb(
  Directory dir,
  SharedPreferences prefs,
) async {
  final tagDbDir = Directory('${dir.path}/tag_db');
  tagDbDir.createSync(recursive: true);

  const tagsCsv =
      'id,name,category,post_count,created_at,updated_at,is_locked\n'
      '1,anthro,0,2500000,2020-01-01,2026-01-01,f\n'
      '2,canine,5,900000,2020-01-01,2026-01-01,f\n';
  const aliasesCsv =
      'id,antecedent_name,consequent_name,created_at,status,forum_post_id,forum_topic_id,reason,updated_at,creator_id,approver_id,post_count,down_votes,meh_votes,up_votes\n'
      '10,doggy,canine,2020-01-01,active,1,1,alias,2020-01-02,1,1,900000,0,0,10\n';

  final tagsGz = File('${dir.path}/tags.csv.gz');
  final aliasesGz = File('${dir.path}/aliases.csv.gz');
  tagsGz.writeAsBytesSync(gzip.encode(utf8.encode(tagsCsv)));
  aliasesGz.writeAsBytesSync(gzip.encode(utf8.encode(aliasesCsv)));

  await TagDatabase.buildFromGzipFiles(
    tagsGzPath: tagsGz.path,
    aliasesGzPath: aliasesGz.path,
    outputDbPath: '${tagDbDir.path}/tags_v1.sqlite',
  );

  final repo = TagDatabaseRepository(
    prefs: prefs,
    fetchExports: (_) async => const [],
    baseDirectoryProvider: () async => dir,
  );
  await repo.initialize();
  return repo;
}

void main() {
  testWidgets(
    'AiTaggerSettingsSection starts disabled, gates enabling behind timed reading warning once, then exposes all 6 providers and settings',
    (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('e305_ai_ui_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settingsRepo = SettingsRepository(prefs);

      final dio = Dio();
      dio.httpClientAdapter = _FakeDioAdapter((options) async {
        if (options.uri
            .toString()
            .endsWith('/api/models/myuser/my-e621-tagger')) {
          return ResponseBody.fromString(
            jsonEncode({
              'siblings': [
                {'rfilename': 'model.onnx'},
                {'rfilename': 'selected_tags.csv'},
              ],
            }),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        }
        return ResponseBody.fromString('{}', 404);
      });

      final aiService = AiTaggerService(
        settingsRepository: settingsRepo,
        huggingFaceManager: HuggingFaceModelManager(
          dio: dio,
          baseDirectoryProvider: () async => tempDir,
        ),
        nativeBridge: _MockNativeBridge(),
        dio: dio,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: AiTaggerSettingsSection(
                settingsRepository: settingsRepo,
                aiTaggerService: aiService,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Disabled by default: master switch visible, provider controls hidden.
      expect(
        find.byKey(const ValueKey('ai_tagging_enabled_switch')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('ai_provider_chip_huggingfaceOnnx')),
        findsNothing,
      );

      // Turning it on triggers the mandatory timed reading warning dialog.
      await tester.tap(find.byKey(const ValueKey('ai_tagging_enabled_switch')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('ai_tagging_warning_dialog')),
        findsOneWidget,
      );
      expect(find.text(kAiTaggingPurposeWarning), findsOneWidget);

      // Acknowledge button must stay disabled during the countdown.
      final ackFinder = find.byKey(
        const ValueKey('ai_warning_acknowledge_button'),
      );
      expect(tester.widget<FilledButton>(ackFinder).onPressed, isNull);

      // Canceling leaves AI disabled and warning unacknowledged.
      await tester.tap(find.byKey(const ValueKey('ai_warning_cancel_button')));
      await tester.pumpAndSettle();
      expect(settingsRepo.settings.aiTaggingEnabled, isFalse);
      expect(settingsRepo.settings.hasAcknowledgedAiTaggingWarning, isFalse);

      // Re-open warning, wait out countdown, and confirm.
      await tester.tap(find.byKey(const ValueKey('ai_tagging_enabled_switch')));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(ackFinder).onPressed, isNull);

      await tester.pump(const Duration(seconds: 5));
      expect(tester.widget<FilledButton>(ackFinder).onPressed, isNull);

      await tester.pump(const Duration(seconds: 5));
      expect(tester.widget<FilledButton>(ackFinder).onPressed, isNotNull);

      await tester.tap(ackFinder);
      await tester.pumpAndSettle();

      expect(settingsRepo.settings.aiTaggingEnabled, isTrue);
      expect(settingsRepo.settings.hasAcknowledgedAiTaggingWarning, isTrue);

      // Turning AI off and back on never shows the warning again.
      await tester.tap(find.byKey(const ValueKey('ai_tagging_enabled_switch')));
      await tester.pumpAndSettle();
      expect(settingsRepo.settings.aiTaggingEnabled, isFalse);

      await tester.tap(find.byKey(const ValueKey('ai_tagging_enabled_switch')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('ai_tagging_warning_dialog')),
        findsNothing,
      );
      expect(settingsRepo.settings.aiTaggingEnabled, isTrue);

      // All 6 provider chips rendered once enabled
      for (final p in AiTaggerProvider.values) {
        expect(find.byKey(ValueKey('ai_provider_chip_${p.name}')), findsOneWidget);
      }

      // Provider & HF model Pros & Cons warning cards are visible
      expect(
        find.byKey(const ValueKey('ai_provider_guidance_card')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('ai_hf_model_guidance_card')),
        findsOneWidget,
      );

      // Select Custom HuggingFace Repo and inspect a custom repo
      await tester.ensureVisible(
        find.byKey(const ValueKey('ai_hf_preset_custom')),
      );
      await tester.tap(find.byKey(const ValueKey('ai_hf_preset_custom')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('ai_hf_custom_warning_card')),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const ValueKey('ai_hf_custom_repo_input')),
        'myuser/my-e621-tagger',
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('ai_hf_inspect_repo_button')),
      );
      await tester.tap(find.byKey(const ValueKey('ai_hf_inspect_repo_button')));
      await tester.pumpAndSettle();

      expect(find.textContaining('model.onnx'), findsWidgets);
      expect(find.textContaining('selected_tags.csv'), findsWidgets);

      // Switch to Claude, verify no hardcoded model preset chips exist, and save API key
      await tester.ensureVisible(
        find.byKey(const ValueKey('ai_provider_chip_claude')),
      );
      await tester.tap(find.byKey(const ValueKey('ai_provider_chip_claude')));
      await tester.pumpAndSettle();

      expect(find.byType(ActionChip), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('ai_claude_key_input')),
        'sk-ant-ui-test',
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('ai_claude_save_button')),
      );
      await tester.tap(find.byKey(const ValueKey('ai_claude_save_button')));
      await tester.pumpAndSettle();

      expect(settingsRepo.settings.aiTaggerProvider, AiTaggerProvider.claude);
      expect(settingsRepo.settings.claudeApiKey, 'sk-ant-ui-test');

      // Gemini Cloud and OpenAI panels also omit hardcoded model preset chips.
      await tester.ensureVisible(
        find.byKey(const ValueKey('ai_provider_chip_geminiCloud')),
      );
      await tester.tap(
        find.byKey(const ValueKey('ai_provider_chip_geminiCloud')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ActionChip), findsNothing);

      await tester.ensureVisible(
        find.byKey(const ValueKey('ai_provider_chip_openai')),
      );
      await tester.tap(find.byKey(const ValueKey('ai_provider_chip_openai')));
      await tester.pumpAndSettle();
      expect(find.byType(ActionChip), findsNothing);
    },
  );

  testWidgets(
    'UploadPostScreen hides AI Suggest Tags when disabled and shows + applies tags when enabled',
    (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('e305_ai_upload_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final imageFile = File('${tempDir.path}/art.png')
        ..writeAsBytesSync([137, 80, 78, 71, 13, 10, 26, 10]);

      SharedPreferences.setMockInitialValues({
        'e305.settings.upload_guidelines_ack.v1': true,
      });
      final prefs = await SharedPreferences.getInstance();
      final settingsRepo = SettingsRepository(prefs);
      await settingsRepo.load();
      await settingsRepo.setAiTaggerProvider(AiTaggerProvider.geminiNano);

      final tagDbRepo = (await tester.runAsync(
        () => _buildDb(tempDir, prefs),
      ))!;
      addTearDown(tagDbRepo.dispose);

      final aiService = AiTaggerService(
        settingsRepository: settingsRepo,
        tagDatabaseRepository: tagDbRepo,
        nativeBridge: _MockNativeBridge(),
      );

      final apiDio = Dio();
      apiDio.httpClientAdapter = _FakeDioAdapter((options) async {
        if (options.uri.path.endsWith('/upload_limit.json')) {
          return ResponseBody.fromString(
            jsonEncode({
              'base_upload_limit': 10,
              'current_upload_limit': 10,
              'used_upload_slots': 0,
              'remaining_upload_slots': 10,
              'can_upload_free': false,
              'pending_count': 0,
              'approved_count': 5,
              'deleted_count': 0,
              'replaced_count': 0,
            }),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        }
        return ResponseBody.fromString('[]', 200);
      });

      final apiClient = E621ApiClient(
        dio: apiDio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      final accountRepo = AccountRepository(prefs);
      await accountRepo.load();
      await accountRepo.saveAndActivate(
        host: 'https://e621.net',
        username: 'tester',
        apiKey: 'secret_key',
      );

      final storage = _FakeStorageService(
        PickedMediaFile(
          path: imageFile.path,
          name: 'art.png',
          sizeBytes: 8,
          mimeType: 'image/png',
        ),
      );

      tester.view.physicalSize = const Size(1080, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: UploadPostScreen(
            apiClient: apiClient,
            accountRepository: accountRepo,
            settingsRepository: settingsRepo,
            storageService: storage,
            tagDatabaseRepository: tagDbRepo,
            aiTaggerService: aiService,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Disabled by default: AI Suggest Tags button is hidden.
      expect(
        find.byKey(const ValueKey('upload_ai_suggest_tags_button')),
        findsNothing,
      );

      // Enable AI tagging and acknowledge warning.
      await settingsRepo.setHasAcknowledgedAiTaggingWarning(true);
      await settingsRepo.setAiTaggingEnabled(true);
      await tester.pumpAndSettle();

      // Pick local image file
      final pickButton = find.byKey(const ValueKey('upload_pick_file_button'));
      await tester.ensureVisible(pickButton);
      await tester.pumpAndSettle();
      await tester.tap(pickButton);
      await tester.pumpAndSettle();

      // Tap AI Suggest Tags
      final aiButton = find.byKey(
        const ValueKey('upload_ai_suggest_tags_button'),
      );
      await tester.ensureVisible(aiButton);
      await tester.pumpAndSettle();
      await tester.tap(aiButton);
      await tester.pumpAndSettle();

      // Disclaimer card & alias-resolved DB tags are displayed
      expect(
        find.byKey(const ValueKey('ai_suggestions_disclaimer_card')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('ai_tag_chip_anthro')), findsOneWidget);
      expect(find.byKey(const ValueKey('ai_tag_chip_canine')), findsOneWidget);
      expect(find.textContaining('← doggy'), findsOneWidget);

      // Apply selected tags
      await tester.tap(find.byKey(const ValueKey('ai_apply_tags_button')));
      await tester.pumpAndSettle();

      // Tags field now contains canonical tags
      final tagsField = tester.widget<TextField>(
        find.byKey(const ValueKey('upload_tags_input')),
      );
      expect(tagsField.controller!.text, contains('anthro'));
      expect(tagsField.controller!.text, contains('canine'));
    },
  );

  testWidgets(
    'PostEditorSheet hides AI Suggest Tags when disabled and supports AI tagging once enabled',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settingsRepo = SettingsRepository(prefs);
      await settingsRepo.setAiTaggerProvider(AiTaggerProvider.geminiNano);

      final aiService = _StubRemoteAiTaggerService(
        settingsRepository: settingsRepo,
      );

      final post = PostDetail(
        id: 12345,
        createdAt: DateTime.utc(2026, 1, 1),
        updatedAt: DateTime.utc(2026, 1, 2),
        rating: 's',
        fileExt: 'png',
        width: 100,
        height: 100,
        fileSize: 8,
        md5: 'abc123',
        duration: null,
        previewUrl: null,
        previewWebp: null,
        sampleUrl: 'https://static1.e621.net/data/sample/12345.png',
        fileUrl: 'https://static1.e621.net/data/12345.png',
        videoAlternates: const [],
        scoreUp: 10,
        scoreDown: 0,
        scoreTotal: 10,
        favCount: 5,
        isFavorited: false,
        ourScore: 0,
        uploaderId: 1,
        uploaderName: 'tester',
        parentId: null,
        childIds: const [],
        hasActiveChildren: false,
        poolIds: const [],
        tagsByCategory: const {
          PostTagCategory.general: ['solo'],
        },
        description: '',
        sources: const [],
        isPending: false,
        isFlagged: false,
        isDeleted: false,
        isRatingLocked: false,
        isNoteLocked: false,
        isStatusLocked: false,
      );

      final account = SiteAccount(
        id: 'test-account',
        host: 'e621.net',
        username: 'tester',
        apiKey: 'key123',
      );
      final autocompleteService = TagAutocompleteService(
        apiClient: E621ApiClient(
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  showPostEditorSheet(
                    context: context,
                    detail: post,
                    account: account,
                    permissions: const UserPermissions.anonymous(),
                    autocompleteService: autocompleteService,
                    onSave: (_) async => null,
                    settingsRepository: settingsRepo,
                    aiTaggerService: aiService,
                  );
                },
                child: const Text('Open Editor'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Editor'));
      await tester.pumpAndSettle();

      // Hidden while disabled
      expect(
        find.byKey(const ValueKey('editor_ai_suggest_tags_button')),
        findsNothing,
      );

      // Enable AI tagging (without acknowledging warning yet) — tapping shows timed warning first
      await settingsRepo.setAiTaggingEnabled(true);
      await tester.pumpAndSettle();

      final aiBtn = find.byKey(const ValueKey('editor_ai_suggest_tags_button'));
      await tester.ensureVisible(aiBtn);
      await tester.tap(aiBtn);
      await tester.pumpAndSettle();

      // Timed warning dialog gates usage until 10s countdown finishes
      expect(
        find.byKey(const ValueKey('ai_tagging_warning_dialog')),
        findsOneWidget,
      );
      final ackFinder = find.byKey(
        const ValueKey('ai_warning_acknowledge_button'),
      );
      expect(tester.widget<FilledButton>(ackFinder).onPressed, isNull);
      await tester.pump(const Duration(seconds: 5));
      expect(tester.widget<FilledButton>(ackFinder).onPressed, isNull);
      await tester.pump(const Duration(seconds: 5));
      expect(tester.widget<FilledButton>(ackFinder).onPressed, isNotNull);
      await tester.tap(ackFinder);
      await tester.pumpAndSettle();

      expect(settingsRepo.settings.hasAcknowledgedAiTaggingWarning, isTrue);
      expect(find.byKey(const ValueKey('ai_tag_chip_anthro')), findsOneWidget);
      expect(find.byKey(const ValueKey('ai_tag_chip_canine')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('ai_apply_tags_button')));
      await tester.pumpAndSettle();

      expect(find.textContaining('anthro'), findsWidgets);
      expect(find.textContaining('canine'), findsWidgets);
    },
  );

  testWidgets(
    'AI Tagger warning dialog, suggestions sheet, and settings sheet render across Light, Dark, and AMOLED at 320x568 @ 2.0x without ElevatedButton or overflow',
    (tester) async {
      final themes = <(String, ThemeData)>[
        ('light', buildAppTheme(brightness: Brightness.light)),
        ('dark', buildAppTheme(brightness: Brightness.dark)),
        (
          'amoled',
          buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
        ),
      ];
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      for (final entry in themes) {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final settings = SettingsRepository(prefs);
        await settings.load();
        await settings.setAiTaggingEnabled(true);
        final aiService = _StubRemoteAiTaggerService(
          settingsRepository: settings,
        );

        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('ai_matrix_${entry.$1}'),
            theme: entry.$2,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                padding: EdgeInsets.fromLTRB(20, 48, 20, 34),
                textScaler: TextScaler.linear(2.0),
              ),
              child: Scaffold(
                body: Builder(
                  builder: (context) => Column(
                    children: [
                      FilledButton(
                        onPressed: () => showAiTaggingWarningDialog(
                          context,
                          countdownDuration: Duration.zero,
                        ),
                        child: const Text('Warn'),
                      ),
                      FilledButton(
                        onPressed: () => showAiTagSuggestionsSheet(
                          context: context,
                          image: const AiImageInput(
                            remoteUrl: 'https://static1.e621.net/data/1.png',
                          ),
                          aiTaggerService: aiService,
                          settingsRepository: settings,
                        ),
                        child: const Text('Suggest'),
                      ),
                      FilledButton(
                        onPressed: () => showAiTaggerSettingsSheet(
                          context: context,
                          settingsRepository: settings,
                          aiTaggerService: aiService,
                        ),
                        child: const Text('AI Settings'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );

        // 1. Warning dialog
        await tester.tap(find.text('Warn'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(ExpressiveDialog), findsOneWidget);
        expect(find.byType(ExpressiveBannerCard), findsOneWidget);
        expect(find.byType(ElevatedButton), findsNothing);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        // 2. Suggestions sheet (after acknowledging warning)
        await settings.setHasAcknowledgedAiTaggingWarning(true);
        await tester.tap(find.text('Suggest'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(ExpressiveHeaderBar), findsOneWidget);
        expect(find.byType(ElevatedButton), findsNothing);
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();

        // 3. AI Settings sheet
        await tester.tap(find.text('AI Settings'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(ExpressiveHeaderBar), findsOneWidget);
        expect(find.byType(AppStatusPill), findsWidgets);
        expect(find.byType(ElevatedButton), findsNothing);
      }
    },
  );
}
