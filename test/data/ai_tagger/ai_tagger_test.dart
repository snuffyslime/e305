import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/ai_tagger/ai_tagger_models.dart';
import 'package:e305/data/ai_tagger/ai_tagger_service.dart';
import 'package:e305/data/ai_tagger/huggingface_model_manager.dart';
import 'package:e305/data/ai_tagger/native_ai_tagger_bridge.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/data/tags/tag_database.dart';
import 'package:e305/data/tags/tag_database_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeNativeAiTaggerBridge implements NativeAiTaggerBridge {
  bool onnxSupported = true;
  NativeAiAvailability geminiNanoStatus = NativeAiAvailability.available;
  NativeAiAvailability appleStatus = NativeAiAvailability.available;
  NativeOnnxOutput? onnxOutput;
  String geminiNanoResponse = '{"rating":"s","tags":["anthro","doggy","fox"]}';
  String appleResponse = '{"rating":"q","tags":["anthro","blue_eyes"]}';
  Object? geminiNanoError;
  Object? appleError;

  OnnxPreprocessConfig? lastPreprocess;
  String? lastModelPath;
  double? lastThreshold;

  @override
  Future<bool> isOnnxSupported() async => onnxSupported;

  @override
  Future<NativeAiAvailability> checkGeminiNanoStatus() async =>
      geminiNanoStatus;

  @override
  Future<NativeAiAvailability> downloadGeminiNano() async =>
      NativeAiAvailability.available;

  @override
  Future<String> analyzeWithGeminiNano({
    required String imagePath,
    required String prompt,
  }) async {
    if (geminiNanoError != null) throw geminiNanoError!;
    return geminiNanoResponse;
  }

  @override
  Future<NativeAiAvailability> checkAppleIntelligenceStatus() async =>
      appleStatus;

  @override
  Future<String> analyzeWithAppleIntelligence({
    required String imagePath,
    required String prompt,
  }) async {
    if (appleError != null) throw appleError!;
    return appleResponse;
  }

  @override
  Future<NativeOnnxOutput> runOnnxTagger({
    required String modelPath,
    required String imagePath,
    required OnnxPreprocessConfig preprocess,
    required double threshold,
    required int maxTags,
  }) async {
    lastModelPath = modelPath;
    lastPreprocess = preprocess;
    lastThreshold = threshold;
    return onnxOutput ??
        const NativeOnnxOutput(matches: [], headScores: [], totalLabels: 0);
  }

  @override
  Future<void> unloadOnnxModel() async {}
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

ResponseBody _jsonResponse(Object payload, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(payload),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/json; charset=utf-8'],
    },
  );
}

ResponseBody _bytesResponse(List<int> bytes, {int statusCode = 200}) {
  return ResponseBody.fromBytes(
    Uint8List.fromList(bytes),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/octet-stream'],
      Headers.contentLengthHeader: ['${bytes.length}'],
    },
  );
}

Future<TagDatabaseRepository> _createTestTagDbRepo(
  Directory baseDir,
  SharedPreferences prefs,
) async {
  final tagDbDir = Directory('${baseDir.path}/tag_db');
  await tagDbDir.create(recursive: true);

  const tagsCsv =
      'id,name,category,post_count,created_at,updated_at,is_locked\n'
      '1,anthro,0,2500000,2020-01-01,2026-01-01,f\n'
      '2,fox,5,450000,2020-01-01,2026-01-01,f\n'
      '3,canine,5,900000,2020-01-01,2026-01-01,f\n'
      '4,blue_eyes,0,320000,2020-01-01,2026-01-01,f\n'
      '5,solo,0,1800000,2020-01-01,2026-01-01,f\n'
      '6,red_fur,0,80000,2020-01-01,2026-01-01,f\n';

  const aliasesCsv =
      'id,antecedent_name,consequent_name,created_at,status,forum_post_id,forum_topic_id,reason,updated_at,creator_id,approver_id,post_count,down_votes,meh_votes,up_votes\n'
      '10,doggy,canine,2020-01-01,active,1,1,alias,2020-01-02,1,1,900000,0,0,10\n'
      '11,vulpine,fox,2020-01-01,active,1,1,alias,2020-01-02,1,1,450000,0,0,10\n'
      '12,retired_tag,fox,2020-01-01,retired,1,1,old,2020-01-02,1,1,0,0,0,0\n';

  final tagsGz = File('${baseDir.path}/tags.csv.gz');
  final aliasesGz = File('${baseDir.path}/aliases.csv.gz');
  await tagsGz.writeAsBytes(gzip.encode(utf8.encode(tagsCsv)));
  await aliasesGz.writeAsBytes(gzip.encode(utf8.encode(aliasesCsv)));

  await TagDatabase.buildFromGzipFiles(
    tagsGzPath: tagsGz.path,
    aliasesGzPath: aliasesGz.path,
    outputDbPath: '${tagDbDir.path}/tags_v1.sqlite',
  );

  final repo = TagDatabaseRepository(
    prefs: prefs,
    fetchExports: (_) async => const [],
    baseDirectoryProvider: () async => baseDir,
  );
  await repo.initialize();
  return repo;
}

void main() {
  group('Provider & model pros/cons guidance', () {
    test('every provider and built-in HuggingFace preset has pros, cons, and warnings', () {
      for (final provider in AiTaggerProvider.values) {
        final guidance = guidanceForProvider(provider);
        expect(guidance.summary, isNotEmpty);
        expect(guidance.pros, isNotEmpty);
        expect(guidance.cons, isNotEmpty);
        expect(guidance.privacyLabel, isNotEmpty);
        expect(guidance.nsfwSupportLabel, isNotEmpty);
      }

      expect(HuggingFaceTaggerPreset.builtInPresets.length, greaterThanOrEqualTo(4));
      for (final preset in HuggingFaceTaggerPreset.builtInPresets) {
        expect(preset.repoId, contains('/'));
        expect(preset.pros, isNotEmpty);
        expect(preset.cons, isNotEmpty);
      }
    });
  });

  group('TagDatabase.resolveTag', () {
    test('resolves exact tags, active aliases, space/hyphen normalization, and ignores retired/unknown tags', () async {
      final tempDir = await Directory.systemTemp.createTemp('e305_resolve_tag_');
      addTearDown(() async {
        if (tempDir.existsSync()) await tempDir.delete(recursive: true);
      });
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = await _createTestTagDbRepo(tempDir, prefs);
      addTearDown(repo.dispose);

      expect(repo.hasOpenLocalDatabase, isTrue);

      final exact = repo.resolveLocalTag('  Blue Eyes  ');
      expect(exact, isNotNull);
      expect(exact!.name, 'blue_eyes');
      expect(exact.antecedentName, isNull);

      final hyphenated = repo.resolveLocalTag('red-fur');
      expect(hyphenated, isNotNull);
      expect(hyphenated!.name, 'red_fur');

      final alias = repo.resolveLocalTag('doggy');
      expect(alias, isNotNull);
      expect(alias!.name, 'canine');
      expect(alias.antecedentName, 'doggy');
      expect(alias.category, 5);
      expect(alias.postCount, 900000);

      expect(repo.resolveLocalTag('retired_tag'), isNull);
      expect(repo.resolveLocalTag('nonexistent_hallucinated_tag'), isNull);
    });
  });

  group('HuggingFaceModelManager', () {
    test('normalizes repo IDs from URLs and raw strings', () {
      expect(
        HuggingFaceModelManager.normalizeRepoId(
          'https://huggingface.co/toynya/Z3D-E621-Convnext/tree/main',
        ),
        'toynya/Z3D-E621-Convnext',
      );
      expect(
        HuggingFaceModelManager.normalizeRepoId('  nzs234/eva02_large_E621_FULL_V1/  '),
        'nzs234/eva02_large_E621_FULL_V1',
      );
      expect(HuggingFaceModelManager.normalizeRepoId(''), isEmpty);
    });

    test('parses CSV and JSON tag label formats', () {
      const wdCsv =
          'tag_id,name,category,count\n'
          '0,general,9,0\n'
          '1,anthro,0,2500000\n'
          '2,fox,5,450000\n';
      final wdLabels = HuggingFaceModelManager.parseTagLabelsCsv(wdCsv);
      expect(wdLabels.map((e) => e.name).toList(), ['general', 'anthro', 'fox']);
      expect(wdLabels[0].category, 9);
      expect(wdLabels[2].category, 5);

      const singleColCsv = 'name\nanthro\nblue_eyes\n';
      final singleLabels = HuggingFaceModelManager.parseTagLabelsCsv(singleColCsv);
      expect(singleLabels.map((e) => e.name).toList(), ['anthro', 'blue_eyes']);

      const jtpJson = '{"fox": 1, "anthro": 0, "solo": 2}';
      final jtpLabels = HuggingFaceModelManager.parseTagLabelsJson(jtpJson);
      expect(jtpLabels.map((e) => e.name).toList(), ['anthro', 'fox', 'solo']);

      const camieJson =
          '{"dataset_info":{"tag_mapping":{"idx_to_tag":{"1":"wolf","0":"canine"}}}}';
      final camieLabels = HuggingFaceModelManager.parseTagLabelsJson(camieJson);
      expect(camieLabels.map((e) => e.name).toList(), ['canine', 'wolf']);
    });

    test('parses preprocess.json and info.json configs', () {
      final preprocess = HuggingFaceModelManager.parsePreprocessJson({
        'test': [
          {'type': 'PadToSize', 'background_color': 'white'},
          {'type': 'Resize', 'size': [448, 448]},
          {'type': 'ToTensor'},
          {
            'type': 'Normalize',
            'mean': [0.481, 0.457, 0.408],
            'std': [0.268, 0.261, 0.275],
          },
        ],
      });
      expect(preprocess, isNotNull);
      expect(preprocess!.inputSize, 448);
      expect(preprocess.layout, 'nchw');
      expect(preprocess.colorOrder, 'RGB');
      expect(preprocess.normalization, 'mean_std');
      expect(preprocess.mean, [0.481, 0.457, 0.408]);

      final info = HuggingFaceModelManager.parseInfoJson({
        'normalization': 'range_-1_1',
        'color_order': 'RGB',
        'score_activation': 'sigmoid',
      });
      expect(info, isNotNull);
      expect(info!.normalization, 'range_-1_1');
      expect(info.applySigmoid, isTrue);
      expect(info.padColor, 'gray');
    });

    test('inspects, downloads, detects on disk, and deletes a HuggingFace repo', () async {
      final tempDir = await Directory.systemTemp.createTemp('e305_hf_mgr_');
      addTearDown(() async {
        if (tempDir.existsSync()) await tempDir.delete(recursive: true);
      });

      final dio = Dio();
      dio.httpClientAdapter = _FakeDioAdapter((options) async {
        final url = options.uri.toString();
        if (url.endsWith('/api/models/custom/e621-onnx')) {
          return _jsonResponse({
            'siblings': [
              {'rfilename': 'README.md'},
              {'rfilename': 'model.onnx'},
              {'rfilename': 'model.onnx.data'},
              {'rfilename': 'selected_tags.csv'},
              {'rfilename': 'preprocess.json'},
            ],
          });
        }
        if (url.endsWith('/resolve/main/selected_tags.csv')) {
          return _bytesResponse(
            utf8.encode('tag_id,name,category,count\n0,anthro,0,1000\n'),
          );
        }
        if (url.endsWith('/resolve/main/preprocess.json')) {
          return _bytesResponse(
            utf8.encode(jsonEncode({'test': [{'type': 'Resize', 'size': [384, 384]}]})),
          );
        }
        if (url.endsWith('/resolve/main/model.onnx') ||
            url.endsWith('/resolve/main/model.onnx.data')) {
          return _bytesResponse([1, 2, 3, 4, 5, 6, 7, 8]);
        }
        return _jsonResponse({'error': 'not found'}, statusCode: 404);
      });

      final manager = HuggingFaceModelManager(
        dio: dio,
        baseDirectoryProvider: () async => tempDir,
      );

      final spec = await manager.inspectRepository('custom/e621-onnx');
      expect(spec.modelFile, 'model.onnx');
      expect(spec.externalDataFile, 'model.onnx.data');
      expect(spec.tagsFile, 'selected_tags.csv');
      expect(spec.preprocessFile, 'preprocess.json');

      expect(await manager.getDownloadedModel('custom/e621-onnx'), isNull);

      final downloaded = await manager.downloadModel(spec);
      expect(File(downloaded.modelPath).existsSync(), isTrue);
      expect(File(downloaded.tagsPath).existsSync(), isTrue);
      expect(downloaded.preprocessPath, isNotNull);
      expect(downloaded.totalBytes, greaterThan(0));

      final reloaded = await manager.getDownloadedModel('custom/e621-onnx');
      expect(reloaded, isNotNull);
      expect(reloaded!.repoId, 'custom/e621-onnx');

      await manager.deleteModel('custom/e621-onnx');
      expect(await manager.getDownloadedModel('custom/e621-onnx'), isNull);
    });
  });

  group('AiTaggerService across all 6 providers', () {
    late Directory tempDir;
    late File sampleImageFile;
    late SharedPreferences prefs;
    late SettingsRepository settingsRepo;
    late TagDatabaseRepository tagDbRepo;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('e305_ai_svc_');
      sampleImageFile = File('${tempDir.path}/sample.png');
      await sampleImageFile.writeAsBytes([137, 80, 78, 71, 13, 10, 26, 10]);

      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      settingsRepo = SettingsRepository(prefs);
      await settingsRepo.setAiTaggingEnabled(true);
      tagDbRepo = await _createTestTagDbRepo(tempDir, prefs);
    });

    tearDown(() async {
      tagDbRepo.dispose();
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    });

    test('blocks analysis when AI Auto-Tagging is disabled (default)', () async {
      await settingsRepo.setAiTaggingEnabled(false);
      final service = AiTaggerService(
        settingsRepository: settingsRepo,
        tagDatabaseRepository: tagDbRepo,
        nativeBridge: _FakeNativeAiTaggerBridge(),
      );
      await expectLater(
        () => service.analyzeImage(
          image: AiImageInput(localPath: sampleImageFile.path),
        ),
        throwsA(
          isA<AiTaggerException>().having((e) => e.code, 'code', 'AI_DISABLED'),
        ),
      );
    });

    test('runs local HuggingFace ONNX tagger, resolves aliases in SQLite DB, extracts rating, and filters unverified tags', () async {
      final dio = Dio();
      dio.httpClientAdapter = _FakeDioAdapter((options) async {
        final url = options.uri.toString();
        if (url.endsWith('tags-selected.csv')) {
          return _bytesResponse(
            utf8.encode(
              'tag_id,name,category,count\n'
              '0,general,9,0\n'
              '1,explicit,9,0\n'
              '2,anthro,0,2500000\n'
              '3,doggy,5,100\n'
              '4,invented_non_e621_tag,0,10\n'
              '5,solo,0,1800000\n',
            ),
          );
        }
        return _bytesResponse([0, 1, 2, 3]);
      });

      final hfManager = HuggingFaceModelManager(
        dio: dio,
        baseDirectoryProvider: () async => tempDir,
      );
      final preset = HuggingFaceTaggerPreset.builtInPresets.first;
      final spec = await hfManager.resolveSpec(presetId: preset.id);
      await hfManager.downloadModel(spec);

      final fakeBridge = _FakeNativeAiTaggerBridge()
        ..onnxOutput = const NativeOnnxOutput(
          headScores: [(0, 0.91), (1, 0.04)],
          matches: [
            (2, 0.96),
            (3, 0.88),
            (4, 0.72),
            (5, 0.65),
          ],
          totalLabels: 6,
        );

      final service = AiTaggerService(
        settingsRepository: settingsRepo,
        tagDatabaseRepository: tagDbRepo,
        huggingFaceManager: hfManager,
        nativeBridge: fakeBridge,
        dio: dio,
      );

      final result = await service.analyzeImage(
        image: AiImageInput(localPath: sampleImageFile.path),
        existingTags: const {'solo'},
      );

      expect(result.provider, AiTaggerProvider.huggingfaceOnnx);
      expect(result.suggestedRating, 's');
      expect(result.databaseChecked, isTrue);
      expect(result.filteredOutCount, 1); // invented_non_e621_tag filtered out

      final tagsByName = {for (final s in result.suggestions) s.tag: s};
      expect(tagsByName.keys, containsAll(['anthro', 'canine', 'solo']));
      expect(tagsByName.containsKey('invented_non_e621_tag'), isFalse);
      expect(tagsByName['canine']!.resolvedFromAlias, 'doggy');
      expect(tagsByName['canine']!.category, 5);
      expect(tagsByName['solo']!.alreadyPresent, isTrue);
      expect(tagsByName['anthro']!.alreadyPresent, isFalse);
    });

    test('runs on-device Gemini Nano and Apple Intelligence and grounds tags via SQLite DB', () async {
      final fakeBridge = _FakeNativeAiTaggerBridge();
      final service = AiTaggerService(
        settingsRepository: settingsRepo,
        tagDatabaseRepository: tagDbRepo,
        nativeBridge: fakeBridge,
      );

      final nanoResult = await service.analyzeImage(
        image: AiImageInput(localPath: sampleImageFile.path),
        providerOverride: AiTaggerProvider.geminiNano,
      );
      expect(nanoResult.provider, AiTaggerProvider.geminiNano);
      expect(nanoResult.suggestedRating, 's');
      expect(
        nanoResult.suggestions.map((s) => s.tag),
        containsAll(['anthro', 'canine', 'fox']),
      );

      final appleResult = await service.analyzeImage(
        image: AiImageInput(localPath: sampleImageFile.path),
        providerOverride: AiTaggerProvider.appleIntelligence,
      );
      expect(appleResult.provider, AiTaggerProvider.appleIntelligence);
      expect(appleResult.suggestedRating, 'q');
      expect(
        appleResult.suggestions.map((s) => s.tag),
        containsAll(['anthro', 'blue_eyes']),
      );
    });

    test('runs Gemini Cloud, Claude, and OpenAI (including custom base URL) and detects safety refusals', () async {
      RequestOptions? lastRequest;
      var simulateSafetyBlock = false;

      final dio = Dio();
      dio.httpClientAdapter = _FakeDioAdapter((options) async {
        lastRequest = options;
        final url = options.uri.toString();

        if (url.contains('generativelanguage.googleapis.com')) {
          if (simulateSafetyBlock) {
            return _jsonResponse({
              'promptFeedback': {'blockReason': 'SAFETY'},
            });
          }
          return _jsonResponse({
            'candidates': [
              {
                'finishReason': 'STOP',
                'content': {
                  'parts': [
                    {'text': '{"rating":"s","tags":["anthro","vulpine","fake_tag"]}'},
                  ],
                },
              },
            ],
          });
        }

        if (url.contains('api.anthropic.com')) {
          if (simulateSafetyBlock) {
            return _jsonResponse({'stop_reason': 'refusal', 'content': []});
          }
          return _jsonResponse({
            'stop_reason': 'end_turn',
            'content': [
              {'type': 'text', 'text': '{"rating":"q","tags":["anthro","blue_eyes"]}'},
            ],
          });
        }

        if (url.endsWith('/chat/completions')) {
          if (simulateSafetyBlock) {
            return _jsonResponse({
              'choices': [
                {
                  'message': {'refusal': 'Cannot analyze explicit content.'},
                },
              ],
            });
          }
          return _jsonResponse({
            'choices': [
              {
                'message': {
                  'content': '{"rating":"e","tags":["anthro","solo"]}',
                },
              },
            ],
          });
        }

        return _jsonResponse({'error': 'unexpected'}, statusCode: 500);
      });

      final service = AiTaggerService(
        settingsRepository: settingsRepo,
        tagDatabaseRepository: tagDbRepo,
        nativeBridge: _FakeNativeAiTaggerBridge(),
        dio: dio,
      );

      // 1. Gemini Cloud
      await settingsRepo.setGeminiCloudConfig(
        apiKey: 'AIza-test-key',
        model: 'gemini-2.5-flash',
      );
      final geminiRes = await service.analyzeImage(
        image: AiImageInput(localPath: sampleImageFile.path),
        providerOverride: AiTaggerProvider.geminiCloud,
      );
      expect(lastRequest!.headers['x-goog-api-key'], 'AIza-test-key');
      expect(lastRequest!.uri.queryParameters.containsKey('key'), isFalse);
      expect(geminiRes.suggestions.map((s) => s.tag), containsAll(['anthro', 'fox']));
      expect(geminiRes.filteredOutCount, 1);

      // 2. Claude
      await settingsRepo.setClaudeConfig(
        apiKey: 'sk-ant-test',
        model: 'claude-sonnet-4-5',
      );
      final claudeRes = await service.analyzeImage(
        image: AiImageInput(localPath: sampleImageFile.path),
        providerOverride: AiTaggerProvider.claude,
      );
      expect(lastRequest!.headers['x-api-key'], 'sk-ant-test');
      expect(claudeRes.suggestedRating, 'q');
      expect(claudeRes.suggestions.map((s) => s.tag), containsAll(['anthro', 'blue_eyes']));

      // 3. OpenAI-compatible local server (Ollama without API key)
      await settingsRepo.setOpenAiConfig(
        apiKey: '',
        model: 'qwen2.5vl:7b',
        baseUrl: 'http://localhost:11434/v1',
      );
      final openaiRes = await service.analyzeImage(
        image: AiImageInput(localPath: sampleImageFile.path),
        providerOverride: AiTaggerProvider.openai,
      );
      expect(lastRequest!.uri.toString(), 'http://localhost:11434/v1/chat/completions');
      expect(openaiRes.suggestedRating, 'e');
      expect(openaiRes.suggestions.map((s) => s.tag), containsAll(['anthro', 'solo']));

      // 4. Safety blocks are surfaced with isSafetyBlock = true
      simulateSafetyBlock = true;
      await expectLater(
        () => service.analyzeImage(
          image: AiImageInput(localPath: sampleImageFile.path),
          providerOverride: AiTaggerProvider.geminiCloud,
        ),
        throwsA(isA<AiTaggerException>().having((e) => e.isSafetyBlock, 'isSafetyBlock', isTrue)),
      );
      await expectLater(
        () => service.analyzeImage(
          image: AiImageInput(localPath: sampleImageFile.path),
          providerOverride: AiTaggerProvider.claude,
        ),
        throwsA(isA<AiTaggerException>().having((e) => e.isSafetyBlock, 'isSafetyBlock', isTrue)),
      );
      await expectLater(
        () => service.analyzeImage(
          image: AiImageInput(localPath: sampleImageFile.path),
          providerOverride: AiTaggerProvider.openai,
        ),
        throwsA(isA<AiTaggerException>().having((e) => e.isSafetyBlock, 'isSafetyBlock', isTrue)),
      );
    });
  });

  group('AppSettings AI persistence and backup secret gating', () {
    test('defaults AI tagging to disabled and persists enable + warning acknowledgement + secrets gating', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = SettingsRepository(prefs);
      await repo.load();

      expect(repo.settings.aiTaggingEnabled, isFalse);
      expect(repo.settings.hasAcknowledgedAiTaggingWarning, isFalse);

      await repo.setAiTaggingEnabled(true);
      await repo.setHasAcknowledgedAiTaggingWarning(true);
      await repo.setAiTaggerProvider(AiTaggerProvider.claude);
      await repo.setAiCustomHuggingFaceConfig(
        repo: 'custom/repo',
        modelFile: 'custom.onnx',
        tagsFile: 'tags.csv',
        token: 'hf_secret_token',
        updateToken: true,
      );
      await repo.setGeminiCloudConfig(apiKey: 'gem_secret', model: 'gemini-2.5-pro');
      await repo.setClaudeConfig(apiKey: 'claude_secret', model: 'claude-sonnet-4-5');
      await repo.setOpenAiConfig(
        apiKey: 'openai_secret',
        model: 'gpt-4o',
        baseUrl: 'https://openrouter.ai/api/v1',
      );

      // Reload from SharedPreferences
      final reloadedRepo = SettingsRepository(prefs);
      await reloadedRepo.load();
      expect(reloadedRepo.settings.aiTaggingEnabled, isTrue);
      expect(reloadedRepo.settings.hasAcknowledgedAiTaggingWarning, isTrue);
      expect(reloadedRepo.settings.aiTaggerProvider, AiTaggerProvider.claude);
      expect(reloadedRepo.settings.geminiApiKey, 'gem_secret');
      expect(reloadedRepo.settings.claudeApiKey, 'claude_secret');
      expect(reloadedRepo.settings.openaiApiKey, 'openai_secret');
      expect(reloadedRepo.settings.aiHuggingFaceToken, 'hf_secret_token');

      // Default backup JSON scrubs all AI secrets to null
      final safeBackup = reloadedRepo.settings.toJson();
      expect(safeBackup['aiTaggingEnabled'], isTrue);
      expect(safeBackup['hasAcknowledgedAiTaggingWarning'], isTrue);
      expect(safeBackup['geminiApiKey'], isNull);
      expect(safeBackup['claudeApiKey'], isNull);
      expect(safeBackup['openaiApiKey'], isNull);
      expect(safeBackup['aiHuggingFaceToken'], isNull);
      expect(safeBackup['aiTaggerProvider'], 'claude');

      // Opt-in backup JSON includes all AI secrets
      final fullBackup = reloadedRepo.settings.toJson(includeSecrets: true);
      expect(fullBackup['geminiApiKey'], 'gem_secret');
      expect(fullBackup['claudeApiKey'], 'claude_secret');
      expect(fullBackup['openaiApiKey'], 'openai_secret');
      expect(fullBackup['aiHuggingFaceToken'], 'hf_secret_token');

      // Max suggested tags clamps cleanly to 10..200.
      await reloadedRepo.setAiMaxSuggestedTags(5);
      expect(reloadedRepo.settings.aiMaxSuggestedTags, 10);
      await reloadedRepo.setAiMaxSuggestedTags(120);
      expect(reloadedRepo.settings.aiMaxSuggestedTags, 120);
      await reloadedRepo.setAiMaxSuggestedTags(500);
      expect(reloadedRepo.settings.aiMaxSuggestedTags, 200);
    });
  });

  group('AI Tagger & HuggingFace security hardening', () {
    late Directory secTempDir;
    late File sampleImageFile;

    setUp(() async {
      secTempDir = await Directory.systemTemp.createTemp('e305_ai_sec_');
      sampleImageFile = File('${secTempDir.path}/sample.png')
        ..writeAsBytesSync([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
    });

    tearDown(() async {
      if (await secTempDir.exists()) {
        await secTempDir.delete(recursive: true);
      }
    });

    test('Gemini sends x-goog-api-key header, disables redirects, and redacts errors', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settingsRepo = SettingsRepository(prefs);
      await settingsRepo.load();
      await settingsRepo.setAiTaggingEnabled(true);
      await settingsRepo.setHasAcknowledgedAiTaggingWarning(true);
      await settingsRepo.setGeminiCloudConfig(apiKey: 'AIzaSecretKey123456');

      RequestOptions? captured;
      final dio = Dio()
        ..httpClientAdapter = _FakeDioAdapter((options) async {
          captured = options;
          throw DioException(
            requestOptions: options,
            response: Response(requestOptions: options, statusCode: 401),
            type: DioExceptionType.badResponse,
            message:
                'Request failed for https://generativelanguage.googleapis.com?key=AIzaSecretKey123456',
          );
        });

      final service = AiTaggerService(
        settingsRepository: settingsRepo,
        nativeBridge: _FakeNativeAiTaggerBridge(),
        dio: dio,
      );

      await expectLater(
        () => service.analyzeImage(
          image: AiImageInput(localPath: sampleImageFile.path),
          providerOverride: AiTaggerProvider.geminiCloud,
        ),
        throwsA(
          isA<AiTaggerException>().having(
            (e) => e.message,
            'message',
            allOf(isNot(contains('AIzaSecretKey123456')), isNot(contains('?key='))),
          ),
        ),
      );
      expect(captured?.headers['x-goog-api-key'], 'AIzaSecretKey123456');
      expect(captured?.uri.queryParameters.containsKey('key'), isFalse);
      expect(captured?.followRedirects, isFalse);
    });

    test('OpenAI validates baseUrl and disables redirects on Gemini/Claude/OpenAI', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settingsRepo = SettingsRepository(prefs);
      await settingsRepo.load();
      await settingsRepo.setAiTaggingEnabled(true);
      await settingsRepo.setHasAcknowledgedAiTaggingWarning(true);

      final requests = <RequestOptions>[];
      final dio = Dio()
        ..httpClientAdapter = _FakeDioAdapter((options) async {
          requests.add(options);
          if (options.uri.host == 'api.anthropic.com') {
            return _jsonResponse({
              'content': [
                {'type': 'text', 'text': '{"rating":"s","tags":["fox"]}'},
              ],
            });
          }
          return _jsonResponse({
            'choices': [
              {
                'message': {'content': '{"rating":"s","tags":["fox"]}'},
              },
            ],
          });
        });

      final service = AiTaggerService(
        settingsRepository: settingsRepo,
        nativeBridge: _FakeNativeAiTaggerBridge(),
        dio: dio,
      );

      // Local LAN IP allowed over http://.
      await settingsRepo.setOpenAiConfig(
        apiKey: 'sk-local',
        baseUrl: 'http://192.168.1.10:11434/v1',
      );
      await service.analyzeImage(
        image: AiImageInput(localPath: sampleImageFile.path),
        providerOverride: AiTaggerProvider.openai,
      );
      expect(requests.last.followRedirects, isFalse);

      // Claude also sets followRedirects == false.
      await settingsRepo.setClaudeConfig(apiKey: 'sk-ant-test-key');
      await service.analyzeImage(
        image: AiImageInput(localPath: sampleImageFile.path),
        providerOverride: AiTaggerProvider.claude,
      );
      expect(requests.last.followRedirects, isFalse);

      // Remote http://, file://, and userInfo are rejected even if tampered in prefs.
      for (final badUrl in [
        'http://evil.example.com/v1',
        'file:///etc/passwd',
        'https://user:pass@api.openai.com/v1',
      ]) {
        await prefs.setString('e305.settings.ai_openai_base_url.v1', badUrl);
        await settingsRepo.load();
        if (badUrl == 'http://evil.example.com/v1' ||
            badUrl == 'file:///etc/passwd' ||
            badUrl == 'https://user:pass@api.openai.com/v1') {
          // load() already sanitizes invalid persisted openaiBaseUrl back to default.
          expect(settingsRepo.settings.openaiBaseUrl, AppSettings.defaultOpenAiBaseUrl);
        }
      }
    });

    test('HuggingFaceModelManager rejects repoId/rfilename traversal and strips auth on cross-origin redirect', () async {
      final seenRequests = <RequestOptions>[];
      final dio = Dio()
        ..httpClientAdapter = _FakeDioAdapter((options) async {
          seenRequests.add(options);
          final url = options.uri.toString();
          if (url == 'https://huggingface.co/api/models/owner/good-repo') {
            return _jsonResponse({
              'siblings': [
                {'rfilename': '../../etc/passwd'},
                {'rfilename': '/abs/path.onnx'},
                {'rfilename': r'sub\..\evil.onnx'},
                {'rfilename': 'model.onnx'},
                {'rfilename': 'tags.csv'},
              ],
            });
          }
          if (url == 'https://huggingface.co/owner/good-repo/resolve/main/tags.csv') {
            return ResponseBody.fromString(
              '',
              302,
              headers: {
                'location': ['https://cdn-lfs.huggingface.co/objects/tags.csv'],
              },
            );
          }
          if (url == 'https://cdn-lfs.huggingface.co/objects/tags.csv') {
            return ResponseBody.fromString('tag_id,name,category\n0,fox,5\n', 200);
          }
          if (url == 'https://huggingface.co/owner/good-repo/resolve/main/model.onnx') {
            return ResponseBody.fromString(
              '',
              302,
              headers: {
                'location': ['http://insecure.cdn.example/model.onnx'],
              },
            );
          }
          return ResponseBody.fromString('ok', 200);
        });

      final tempRoot = Directory.systemTemp.createTempSync('e305_hf_sec_');
      addTearDown(() => tempRoot.deleteSync(recursive: true));
      final manager = HuggingFaceModelManager(
        dio: dio,
        baseDirectoryProvider: () async => tempRoot,
        maxDownloadAttempts: 1,
        retryBaseDelay: Duration.zero,
      );

      // Repo ID traversal rejected.
      await expectLater(
        () => manager.inspectRepository('owner/repo/../other'),
        throwsA(isA<AiTaggerException>()),
      );
      await expectLater(
        () => manager.inspectRepository('owner/good-repo', preferredModelFile: '../../evil.onnx'),
        throwsA(isA<AiTaggerException>()),
      );

      // Malicious sibling filenames are filtered out, leaving valid model.onnx & tags.csv.
      final spec = await manager.inspectRepository(
        'owner/good-repo',
        accessToken: 'hf_super_secret_token',
      );
      expect(spec.modelFile, 'model.onnx');
      expect(spec.tagsFile, 'tags.csv');

      // Downloading strips Authorization on cross-origin redirect and blocks http downgrade.
      await expectLater(
        () => manager.downloadModel(spec, accessToken: 'hf_super_secret_token'),
        throwsA(isA<AiTaggerException>()),
      );

      final hfTagsReq = seenRequests.firstWhere(
        (r) => r.uri.host == 'huggingface.co' && r.uri.path.endsWith('tags.csv'),
      );
      expect(hfTagsReq.headers['Authorization'], 'Bearer hf_super_secret_token');

      final cdnTagsReq = seenRequests.firstWhere(
        (r) => r.uri.host == 'cdn-lfs.huggingface.co',
      );
      expect(cdnTagsReq.headers.containsKey('Authorization'), isFalse);
      expect(manager.lastOutcome?.message, isNot(contains('hf_super_secret_token')));
    });
  });
}
