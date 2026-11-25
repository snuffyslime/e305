import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../security/network_security.dart';
import '../settings/app_settings.dart';
import '../tags/tag_database.dart';
import '../tags/tag_database_repository.dart';
import 'ai_tagger_models.dart';
import 'desktop_onnx_bridge.dart';
import 'huggingface_model_manager.dart';
import 'native_ai_tagger_bridge.dart';

/// Unified AI auto-tagging orchestrator supporting:
/// - Local HuggingFace e621/booru ONNX tagger models (Android & Desktop: Linux, Windows, macOS)
/// - On-device Gemini Nano (Android ML Kit Prompt API)
/// - On-device Apple Intelligence (iOS / macOS 27+ FoundationModels)
/// - Cloud Google Gemini API (user API key)
/// - Cloud Anthropic Claude API (user API key)
/// - Cloud OpenAI / OpenAI-compatible Vision API (user API key + custom base URL)
///
/// Every suggested tag is verified and alias-resolved against the app's local
/// SQLite [TagDatabaseRepository] whenever synced.
class AiTaggerService {
  AiTaggerService({
    required this.settingsRepository,
    this.tagDatabaseRepository,
    HuggingFaceModelManager? huggingFaceManager,
    NativeAiTaggerBridge? nativeBridge,
    Dio? dio,
  }) : huggingFaceManager = huggingFaceManager ?? HuggingFaceModelManager(),
       nativeBridge =
           nativeBridge ??
           (DesktopOnnxAiTaggerBridge.isDesktopPlatform
               ? DesktopOnnxAiTaggerBridge()
               : MethodChannelAiTaggerBridge()),
       _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 20),
               sendTimeout: const Duration(seconds: 30),
               receiveTimeout: const Duration(seconds: 60),
             ),
           );

  static const int maxImageBytes = 32 * 1024 * 1024;
  static const int _maxRedirects = 5;
  static final RegExp _trailingSlashRe = RegExp(r'/+$');
  static final RegExp _tagSplitWhitespaceRe = RegExp(r'[,\n\s]+');
  static final RegExp _tagSplitLineOrCommaRe = RegExp(r'[,\n]+');

  final SettingsRepository settingsRepository;
  final TagDatabaseRepository? tagDatabaseRepository;
  final HuggingFaceModelManager huggingFaceManager;
  final NativeAiTaggerBridge nativeBridge;
  final Dio _dio;

  static const String _llmSystemPrompt = '''
You are an expert e621/e926 booru tagger. Inspect the image carefully and output ONLY a JSON object with this exact shape:
{"rating":"s","tags":["tag_one","tag_two"]}

Rules:
- Use standard lowercase underscore-separated e621 tags (e.g. "anthro", "fox", "blue_eyes", "solo", "standing", "clothed", "simple_background").
- Focus on clearly visible attributes: character count (solo, duo, group), species, body/fur colors, clothing, pose, expression, setting/background, and art medium.
- Do NOT guess artist names or copyrights unless unmistakably visible in the image.
- "rating" must be "s" (safe), "q" (questionable), or "e" (explicit).
- Return between 10 and 35 high-confidence tags. Output valid JSON only with no markdown fences.
''';

  /// Analyzes [image] using the active (or overridden) [AiTaggerProvider],
  /// looks up suggested tags in the local e621 SQLite database, and returns
  /// enriched, reviewable [AiTaggingResult] suggestions.
  Future<AiTaggingResult> analyzeImage({
    required AiImageInput image,
    Set<String> existingTags = const {},
    AiTaggerProvider? providerOverride,
    CancelToken? cancelToken,
  }) async {
    final settings = settingsRepository.settings;
    if (!settings.aiTaggingEnabled) {
      throw const AiTaggerException(
        'AI Auto-Tagging is currently disabled. Enable it in Settings → AI Auto-Tagging first.',
        code: 'AI_DISABLED',
        needsConfiguration: true,
      );
    }
    final provider = providerOverride ?? settings.aiTaggerProvider;

    final prepared = await _prepareImageFile(image, cancelToken: cancelToken);
    try {
      return await switch (provider) {
        AiTaggerProvider.huggingfaceOnnx => _runHuggingFaceOnnx(
          imagePath: prepared.path,
          settings: settings,
          existingTags: existingTags,
        ),
        AiTaggerProvider.geminiNano => _runGeminiNano(
          imagePath: prepared.path,
          settings: settings,
          existingTags: existingTags,
        ),
        AiTaggerProvider.appleIntelligence => _runAppleIntelligence(
          imagePath: prepared.path,
          settings: settings,
          existingTags: existingTags,
        ),
        AiTaggerProvider.geminiCloud => _runGeminiCloud(
          imagePath: prepared.path,
          mimeType: prepared.mimeType,
          settings: settings,
          existingTags: existingTags,
          cancelToken: cancelToken,
        ),
        AiTaggerProvider.claude => _runClaude(
          imagePath: prepared.path,
          mimeType: prepared.mimeType,
          settings: settings,
          existingTags: existingTags,
          cancelToken: cancelToken,
        ),
        AiTaggerProvider.openai => _runOpenAi(
          imagePath: prepared.path,
          mimeType: prepared.mimeType,
          settings: settings,
          existingTags: existingTags,
          cancelToken: cancelToken,
        ),
      };
    } finally {
      if (prepared.isTemporary) {
        try {
          final file = File(prepared.path);
          if (file.existsSync()) {
            await file.delete();
          }
        } catch (_) {}
      }
    }
  }

  Future<AiTaggingResult> _runHuggingFaceOnnx({
    required String imagePath,
    required AppSettings settings,
    required Set<String> existingTags,
  }) async {
    final supported = await nativeBridge.isOnnxSupported();
    if (!supported) {
      throw const AiTaggerException(
        'Local ONNX tagger execution is unavailable on this device (supported natively on Android and Desktop Linux/Windows/macOS when the bundled ONNX Runtime library is present). Switch to Gemini, Claude, OpenAI, or Apple Intelligence in Settings → AI Auto-Tagging.',
        code: 'ONNX_UNSUPPORTED',
        needsConfiguration: true,
      );
    }

    final presetId = settings.aiHuggingFacePresetId;
    final preset = HuggingFaceTaggerPreset.byId(presetId);
    final repoId = preset != null
        ? preset.repoId
        : HuggingFaceModelManager.normalizeRepoId(
            settings.aiCustomHuggingFaceRepo ?? '',
          );

    if (repoId.isEmpty) {
      throw const AiTaggerException(
        'No HuggingFace model is configured yet. Choose a preset or enter a custom HuggingFace repo in Settings → AI Auto-Tagging.',
        code: 'HF_NOT_CONFIGURED',
        needsConfiguration: true,
      );
    }

    final downloaded = await huggingFaceManager.getDownloadedModel(repoId);
    if (downloaded == null) {
      throw AiTaggerException(
        'Model "$repoId" has not been downloaded yet. Open Settings → AI Auto-Tagging to download it first.',
        code: 'MODEL_NOT_DOWNLOADED',
        needsConfiguration: true,
      );
    }

    final preprocessMode = preset != null
        ? HuggingFacePreprocessMode.auto
        : settings.aiCustomHuggingFacePreprocess;
    final effectivePreprocess = await huggingFaceManager
        .resolveEffectivePreprocess(
          downloaded: downloaded,
          fallback:
              preset?.preprocess ??
              HuggingFaceModelManager.preprocessForMode(preprocessMode),
          mode: preprocessMode,
        );

    final labels = await huggingFaceManager.loadTagLabels(downloaded.tagsPath);
    if (labels.isEmpty) {
      throw const AiTaggerException(
        'The downloaded tagger labels file is empty or could not be parsed.',
        code: 'HF_EMPTY_LABELS',
      );
    }

    final output = await nativeBridge.runOnnxTagger(
      modelPath: downloaded.modelPath,
      imagePath: imagePath,
      preprocess: effectivePreprocess,
      threshold: settings.aiConfidenceThreshold,
      maxTags: settings.aiMaxSuggestedTags + 15,
    );

    // Inspect rating tags (category == 9 or rating: / general / sensitive / questionable / explicit).
    String? bestRating;
    var bestRatingScore = -1.0;

    final rawCandidates = <(String tag, double score, int? modelCategory)>[];
    for (final (idx, score) in output.headScores) {
      if (idx < 0 || idx >= labels.length) continue;
      final label = labels[idx];
      final mappedRating = _mapModelRatingLabel(label);
      if (mappedRating != null && score > bestRatingScore) {
        bestRatingScore = score;
        bestRating = mappedRating;
      }
    }

    for (final (idx, score) in output.matches) {
      if (idx < 0 || idx >= labels.length) continue;
      final label = labels[idx];
      final mappedRating = _mapModelRatingLabel(label);
      if (mappedRating != null) {
        if (score > bestRatingScore) {
          bestRatingScore = score;
          bestRating = mappedRating;
        }
        continue;
      }
      rawCandidates.add((label.name, score, label.category));
    }

    return _groundSuggestions(
      provider: AiTaggerProvider.huggingfaceOnnx,
      modelLabel: preset?.name ?? repoId,
      candidates: rawCandidates,
      suggestedRating: bestRating,
      settings: settings,
      existingTags: existingTags,
    );
  }

  Future<AiTaggingResult> _runGeminiNano({
    required String imagePath,
    required AppSettings settings,
    required Set<String> existingTags,
  }) async {
    final raw = await nativeBridge.analyzeWithGeminiNano(
      imagePath: imagePath,
      prompt: _llmSystemPrompt,
    );
    final parsed = parseLlmTagResponse(raw);
    return _groundSuggestions(
      provider: AiTaggerProvider.geminiNano,
      modelLabel: 'Gemini Nano (On-device)',
      candidates: [for (final tag in parsed.tags) (tag, null, null)],
      suggestedRating: parsed.rating,
      settings: settings,
      existingTags: existingTags,
    );
  }

  Future<AiTaggingResult> _runAppleIntelligence({
    required String imagePath,
    required AppSettings settings,
    required Set<String> existingTags,
  }) async {
    final raw = await nativeBridge.analyzeWithAppleIntelligence(
      imagePath: imagePath,
      prompt: _llmSystemPrompt,
    );
    final parsed = parseLlmTagResponse(raw);
    return _groundSuggestions(
      provider: AiTaggerProvider.appleIntelligence,
      modelLabel: 'Apple Intelligence (On-device)',
      candidates: [for (final tag in parsed.tags) (tag, null, null)],
      suggestedRating: parsed.rating,
      settings: settings,
      existingTags: existingTags,
    );
  }

  Future<AiTaggingResult> _runGeminiCloud({
    required String imagePath,
    required String mimeType,
    required AppSettings settings,
    required Set<String> existingTags,
    CancelToken? cancelToken,
  }) async {
    final apiKey = settings.geminiApiKey?.trim() ?? '';
    if (apiKey.isEmpty) {
      throw const AiTaggerException(
        'Enter your Google Gemini API key in Settings → AI Auto-Tagging first.',
        code: 'MISSING_API_KEY',
        needsConfiguration: true,
      );
    }

    final model = settings.geminiModel.trim().isEmpty
        ? AppSettings.defaultGeminiModel
        : settings.geminiModel.trim();
    final bytes = await File(imagePath).readAsBytes();
    final b64 = base64Encode(bytes);

    try {
      final response = await _dio.post<dynamic>(
        'https://generativelanguage.googleapis.com/v1beta/models/${Uri.encodeComponent(model)}:generateContent',
        cancelToken: cancelToken,
        options: Options(
          contentType: Headers.jsonContentType,
          headers: {'x-goog-api-key': apiKey},
          followRedirects: false,
        ),
        data: {
          'contents': [
            {
              'parts': [
                {'text': _llmSystemPrompt},
                {
                  'inline_data': {'mime_type': mimeType, 'data': b64},
                },
              ],
            },
          ],
          'generationConfig': {
            'temperature': 0.2,
            'responseMimeType': 'application/json',
          },
        },
      );

      final body = response.data;
      if (body is! Map) {
        throw const AiTaggerException('Unexpected response from Gemini API.');
      }

      final promptFeedback = body['promptFeedback'];
      if (promptFeedback is Map && promptFeedback['blockReason'] != null) {
        throw AiTaggerException(
          'Gemini blocked this image (${promptFeedback['blockReason']}). Cloud Gemini enforces safety filters on explicit artwork — try a local HuggingFace e621 model instead.',
          code: 'SAFETY_BLOCK',
          isSafetyBlock: true,
        );
      }

      final candidates = body['candidates'];
      if (candidates is! List || candidates.isEmpty) {
        throw const AiTaggerException(
          'Gemini returned no candidates (likely blocked by safety filters).',
          code: 'SAFETY_BLOCK',
          isSafetyBlock: true,
        );
      }
      final first = candidates.first;
      if (first is Map && first['finishReason'] == 'SAFETY') {
        throw const AiTaggerException(
          'Gemini refused to tag this image due to safety filters. Try a local HuggingFace e621 ONNX model for NSFW posts.',
          code: 'SAFETY_BLOCK',
          isSafetyBlock: true,
        );
      }

      final parts = (first is Map && first['content'] is Map)
          ? (first['content'] as Map)['parts']
          : null;
      final buffer = StringBuffer();
      if (parts is List) {
        for (final part in parts) {
          if (part is Map && part['text'] is String) {
            buffer.write(part['text']);
          }
        }
      }

      final parsed = parseLlmTagResponse(buffer.toString());
      return _groundSuggestions(
        provider: AiTaggerProvider.geminiCloud,
        modelLabel: 'Gemini ($model)',
        candidates: [for (final tag in parsed.tags) (tag, null, null)],
        suggestedRating: parsed.rating,
        settings: settings,
        existingTags: existingTags,
      );
    } on DioException catch (e) {
      throw _translateDioError('Gemini API', e);
    }
  }

  Future<AiTaggingResult> _runClaude({
    required String imagePath,
    required String mimeType,
    required AppSettings settings,
    required Set<String> existingTags,
    CancelToken? cancelToken,
  }) async {
    final apiKey = settings.claudeApiKey?.trim() ?? '';
    if (apiKey.isEmpty) {
      throw const AiTaggerException(
        'Enter your Anthropic Claude API key in Settings → AI Auto-Tagging first.',
        code: 'MISSING_API_KEY',
        needsConfiguration: true,
      );
    }

    final model = settings.claudeModel.trim().isEmpty
        ? AppSettings.defaultClaudeModel
        : settings.claudeModel.trim();
    final bytes = await File(imagePath).readAsBytes();
    final b64 = base64Encode(bytes);

    try {
      final response = await _dio.post<dynamic>(
        'https://api.anthropic.com/v1/messages',
        cancelToken: cancelToken,
        options: Options(
          headers: {
            'x-api-key': apiKey,
            'anthropic-version': '2023-06-01',
            'content-type': 'application/json',
          },
          followRedirects: false,
        ),
        data: {
          'model': model,
          'max_tokens': 512,
          'temperature': 0.2,
          'messages': [
            {
              'role': 'user',
              'content': [
                {
                  'type': 'image',
                  'source': {
                    'type': 'base64',
                    'media_type': mimeType,
                    'data': b64,
                  },
                },
                {'type': 'text', 'text': _llmSystemPrompt},
              ],
            },
          ],
        },
      );

      final body = response.data;
      if (body is! Map) {
        throw const AiTaggerException('Unexpected response from Claude API.');
      }

      final stopReason = body['stop_reason'] as String?;
      if (stopReason == 'refusal') {
        throw const AiTaggerException(
          'Claude refused to analyze this image due to content safety rules. Try a local HuggingFace e621 ONNX model for NSFW posts.',
          code: 'SAFETY_BLOCK',
          isSafetyBlock: true,
        );
      }

      final content = body['content'];
      final buffer = StringBuffer();
      if (content is List) {
        for (final block in content) {
          if (block is Map && block['text'] is String) {
            buffer.write(block['text']);
          }
        }
      }

      final parsed = parseLlmTagResponse(buffer.toString());
      return _groundSuggestions(
        provider: AiTaggerProvider.claude,
        modelLabel: 'Claude ($model)',
        candidates: [for (final tag in parsed.tags) (tag, null, null)],
        suggestedRating: parsed.rating,
        settings: settings,
        existingTags: existingTags,
      );
    } on DioException catch (e) {
      throw _translateDioError('Claude API', e);
    }
  }

  Future<AiTaggingResult> _runOpenAi({
    required String imagePath,
    required String mimeType,
    required AppSettings settings,
    required Set<String> existingTags,
    CancelToken? cancelToken,
  }) async {
    final rawBaseUrl = settings.openaiBaseUrl.trim().isEmpty
        ? AppSettings.defaultOpenAiBaseUrl
        : settings.openaiBaseUrl.trim().replaceAll(_trailingSlashRe, '');
    late final Uri validatedBaseUri;
    try {
      validatedBaseUri = NetworkSecurity.validateEndpointUri(
        rawBaseUrl,
        allowLocalHttp: true,
        allowRemoteHttp: false,
      );
    } on FormatException catch (e) {
      throw AiTaggerException(
        e.message,
        code: 'INSECURE_URL',
        needsConfiguration: true,
      );
    }
    if (validatedBaseUri.hasQuery || validatedBaseUri.hasFragment) {
      throw const AiTaggerException(
        'OpenAI Base URL must not contain query parameters or fragments.',
        code: 'INSECURE_URL',
        needsConfiguration: true,
      );
    }
    final baseUrl = validatedBaseUri.toString().replaceAll(_trailingSlashRe, '');
    final isOfficialOpenAi =
        validatedBaseUri.host.toLowerCase() == 'api.openai.com';
    final apiKey = settings.openaiApiKey?.trim() ?? '';
    if (isOfficialOpenAi && apiKey.isEmpty) {
      throw const AiTaggerException(
        'Enter your OpenAI API key in Settings → AI Auto-Tagging first (or point Base URL to a local OpenAI-compatible server).',
        code: 'MISSING_API_KEY',
        needsConfiguration: true,
      );
    }

    final model = settings.openaiModel.trim().isEmpty
        ? AppSettings.defaultOpenAiModel
        : settings.openaiModel.trim();
    final bytes = await File(imagePath).readAsBytes();
    final b64 = base64Encode(bytes);

    final headers = <String, String>{'Content-Type': 'application/json'};
    if (apiKey.isNotEmpty) {
      headers['Authorization'] = 'Bearer $apiKey';
    }

    try {
      final response = await _dio.post<dynamic>(
        '$baseUrl/chat/completions',
        cancelToken: cancelToken,
        options: Options(headers: headers, followRedirects: false),
        data: {
          'model': model,
          'temperature': 0.2,
          'max_tokens': 512,
          'response_format': {'type': 'json_object'},
          'messages': [
            {
              'role': 'user',
              'content': [
                {'type': 'text', 'text': _llmSystemPrompt},
                {
                  'type': 'image_url',
                  'image_url': {'url': 'data:$mimeType;base64,$b64'},
                },
              ],
            },
          ],
        },
      );

      final body = response.data;
      if (body is! Map) {
        throw const AiTaggerException('Unexpected response from OpenAI API.');
      }

      final choices = body['choices'];
      if (choices is! List || choices.isEmpty || choices.first is! Map) {
        throw const AiTaggerException('OpenAI returned no completion choices.');
      }
      final first = choices.first as Map;
      final message = first['message'];
      if (message is Map &&
          message['refusal'] is String &&
          (message['refusal'] as String).trim().isNotEmpty) {
        throw AiTaggerException(
          'OpenAI refused to tag this image: ${message['refusal']}',
          code: 'SAFETY_BLOCK',
          isSafetyBlock: true,
        );
      }
      final content = message is Map ? message['content'] : null;
      final rawText = content is String ? content : '';

      final parsed = parseLlmTagResponse(rawText);
      return _groundSuggestions(
        provider: AiTaggerProvider.openai,
        modelLabel: isOfficialOpenAi ? 'OpenAI ($model)' : 'Custom ($model)',
        candidates: [for (final tag in parsed.tags) (tag, null, null)],
        suggestedRating: parsed.rating,
        settings: settings,
        existingTags: existingTags,
      );
    } on DioException catch (e) {
      throw _translateDioError('OpenAI API', e);
    }
  }

  AiTaggingResult _groundSuggestions({
    required AiTaggerProvider provider,
    required String modelLabel,
    required List<(String tag, double? confidence, int? modelCategory)>
    candidates,
    required String? suggestedRating,
    required AppSettings settings,
    required Set<String> existingTags,
  }) {
    final dbRepo = tagDatabaseRepository;
    final hasDb = dbRepo != null && dbRepo.hasOpenLocalDatabase;
    final normalizedExisting = {
      for (final t in existingTags) TagDatabase.normalizeTagCandidate(t),
    };

    final warnings = <String>[];
    if (!hasDb) {
      warnings.add(
        'Local e621 tag database is not synced yet — tags could not be verified or alias-resolved. Sync the tag database in Settings for accurate canonical e621 tags.',
      );
    }

    final deduped = <String, AiTagSuggestion>{};
    var filteredOut = 0;

    for (final (rawTag, confidence, modelCategory) in candidates) {
      final normalized = TagDatabase.normalizeTagCandidate(rawTag);
      if (normalized.isEmpty) continue;

      if (hasDb) {
        final resolved = dbRepo.resolveLocalTag(normalized);
        if (resolved != null) {
          final existing = deduped[resolved.name];
          if (existing == null ||
              ((confidence ?? 0) > (existing.confidence ?? 0))) {
            deduped[resolved.name] = AiTagSuggestion(
              tag: resolved.name,
              matchedInDatabase: true,
              category: resolved.category,
              postCount: resolved.postCount,
              confidence: confidence,
              resolvedFromAlias: resolved.antecedentName,
              alreadyPresent: normalizedExisting.contains(resolved.name),
            );
          }
        } else if (!settings.aiOnlyDatabaseVerifiedTags) {
          deduped.putIfAbsent(
            normalized,
            () => AiTagSuggestion(
              tag: normalized,
              matchedInDatabase: false,
              category: modelCategory ?? 0,
              confidence: confidence,
              alreadyPresent: normalizedExisting.contains(normalized),
            ),
          );
        } else {
          filteredOut++;
        }
      } else {
        deduped.putIfAbsent(
          normalized,
          () => AiTagSuggestion(
            tag: normalized,
            matchedInDatabase: false,
            category: modelCategory ?? 0,
            confidence: confidence,
            alreadyPresent: normalizedExisting.contains(normalized),
          ),
        );
      }
    }

    final suggestions = deduped.values.toList()
      ..sort((a, b) {
        // Put new (not already on post) tags first, then higher confidence, then post count.
        if (a.alreadyPresent != b.alreadyPresent) {
          return a.alreadyPresent ? 1 : -1;
        }
        if (a.matchedInDatabase != b.matchedInDatabase) {
          return a.matchedInDatabase ? -1 : 1;
        }
        final confA = a.confidence ?? -1;
        final confB = b.confidence ?? -1;
        if (confA != confB) return confB.compareTo(confA);
        final countA = a.postCount ?? 0;
        final countB = b.postCount ?? 0;
        if (countA != countB) return countB.compareTo(countA);
        return a.tag.compareTo(b.tag);
      });

    final capped = suggestions.length > settings.aiMaxSuggestedTags
        ? suggestions.sublist(0, settings.aiMaxSuggestedTags)
        : suggestions;

    return AiTaggingResult(
      provider: provider,
      modelLabel: modelLabel,
      suggestions: capped,
      databaseChecked: hasDb,
      suggestedRating: suggestedRating,
      filteredOutCount: filteredOut,
      warnings: warnings,
    );
  }

  /// Parses JSON (or fallback comma/newline-separated) LLM tag responses.
  static ({List<String> tags, String? rating}) parseLlmTagResponse(String raw) {
    final cleaned = raw.trim();
    if (cleaned.isEmpty) {
      throw const AiTaggerException(
        'The AI model returned an empty response.',
        code: 'EMPTY_RESPONSE',
      );
    }

    // Detect common plain-text refusal responses from cloud LLMs.
    final lower = cleaned.toLowerCase();
    if (!cleaned.contains('{') &&
        (lower.contains("i can't assist") ||
            lower.contains('i cannot assist') ||
            lower.contains("i can't help") ||
            lower.contains('i cannot fulfill') ||
            lower.contains('explicit sexual') ||
            lower.contains('violates safety') ||
            lower.contains('unable to analyze this image'))) {
      throw AiTaggerException(
        'The AI model refused to analyze this image (safety filter). Try a local HuggingFace e621 ONNX model for NSFW artwork.',
        code: 'SAFETY_BLOCK',
        isSafetyBlock: true,
      );
    }

    // Try extracting a JSON object even if wrapped in ```json ... ``` fences.
    final startObj = cleaned.indexOf('{');
    final endObj = cleaned.lastIndexOf('}');
    if (startObj >= 0 && endObj > startObj) {
      try {
        final decoded = jsonDecode(cleaned.substring(startObj, endObj + 1));
        if (decoded is Map) {
          final tags = <String>[];
          final rawTags = decoded['tags'];
          if (rawTags is List) {
            for (final item in rawTags) {
              if (item is String && item.trim().isNotEmpty) {
                tags.add(item.trim());
              }
            }
          } else if (rawTags is String) {
            tags.addAll(
              rawTags
                  .split(_tagSplitWhitespaceRe)
                  .where((t) => t.trim().isNotEmpty),
            );
          }

          String? rating;
          final rawRating = (decoded['rating'] as String?)
              ?.trim()
              .toLowerCase();
          if (rawRating == 's' || rawRating == 'safe') {
            rating = 's';
          } else if (rawRating == 'q' || rawRating == 'questionable') {
            rating = 'q';
          } else if (rawRating == 'e' || rawRating == 'explicit') {
            rating = 'e';
          }

          if (tags.isNotEmpty) {
            return (tags: tags, rating: rating);
          }
        }
      } catch (_) {
        // Fall through to plain token extraction.
      }
    }

    // Fallback: JSON array or comma/newline-separated list.
    final startArr = cleaned.indexOf('[');
    final endArr = cleaned.lastIndexOf(']');
    if (startArr >= 0 && endArr > startArr) {
      try {
        final decoded = jsonDecode(cleaned.substring(startArr, endArr + 1));
        if (decoded is List) {
          final tags = [
            for (final item in decoded)
              if (item is String && item.trim().isNotEmpty) item.trim(),
          ];
          if (tags.isNotEmpty) return (tags: tags, rating: null);
        }
      } catch (_) {}
    }

    final fallbackTags = cleaned
        .replaceAll('```json', '')
        .replaceAll('```', '')
        .split(_tagSplitLineOrCommaRe)
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty && s.length <= 64)
        .toList();
    return (tags: fallbackTags, rating: null);
  }

  String? _mapModelRatingLabel(HfTagLabel label) {
    final name = label.name.trim().toLowerCase();
    if (label.category == 9 || name.startsWith('rating:')) {
      final clean = name.replaceFirst('rating:', '');
      return switch (clean) {
        'general' || 'safe' || 's' => 's',
        'sensitive' || 'questionable' || 'q' => 'q',
        'explicit' || 'e' => 'e',
        _ => null,
      };
    }
    return null;
  }

  Future<_PreparedImage> _prepareImageFile(
    AiImageInput input, {
    CancelToken? cancelToken,
  }) async {
    final localPath = input.localPath?.trim();
    if (localPath != null && localPath.isNotEmpty) {
      final file = File(localPath);
      if (!file.existsSync()) {
        throw const AiTaggerException(
          'Selected image file could not be found on disk.',
          code: 'FILE_NOT_FOUND',
        );
      }
      final mime = _inferImageMime(localPath);
      if (mime == null) {
        throw const AiTaggerException(
          'AI auto-tagging currently supports still images (PNG, JPEG, WebP, GIF).',
          code: 'UNSUPPORTED_MEDIA',
        );
      }
      return _PreparedImage(
        path: localPath,
        mimeType: mime,
        isTemporary: false,
      );
    }

    final url = input.remoteUrl?.trim();
    if (url == null || url.isEmpty) {
      throw const AiTaggerException(
        'Choose an image file or enter a direct image URL first.',
        code: 'NO_IMAGE',
      );
    }

    late Uri currentUri;
    try {
      currentUri = NetworkSecurity.validateEndpointUri(
        url,
        allowLocalHttp: true,
        allowRemoteHttp: false,
      );
    } on FormatException {
      throw const AiTaggerException(
        'The image URL is not valid or uses an insecure scheme.',
        code: 'INVALID_URL',
      );
    }

    try {
      Response<ResponseBody>? response;
      for (var hop = 0; hop <= _maxRedirects; hop++) {
        final candidate = await _dio.get<ResponseBody>(
          currentUri.toString(),
          cancelToken: cancelToken,
          options: Options(
            responseType: ResponseType.stream,
            followRedirects: false,
            validateStatus: (status) =>
                status != null &&
                ((status >= 200 && status < 300) ||
                    (status >= 300 && status < 400)),
          ),
        );
        final status = candidate.statusCode ?? 200;
        if (status >= 300 && status < 400) {
          try {
            await candidate.data?.stream.drain<void>();
          } catch (_) {}
          if (hop >= _maxRedirects) {
            throw const AiTaggerException(
              'Too many redirects while downloading image.',
              code: 'IMAGE_DOWNLOAD_FAILED',
            );
          }
          final location = candidate.headers.value('location')?.trim();
          if (location == null || location.isEmpty) {
            throw const AiTaggerException(
              'Image redirect did not include a destination.',
              code: 'IMAGE_DOWNLOAD_FAILED',
            );
          }
          final nextUri = currentUri.resolve(location);
          try {
            final validatedNext = NetworkSecurity.validateEndpointUri(
              nextUri.toString(),
              allowLocalHttp: currentUri.scheme == 'http',
              allowRemoteHttp: false,
            );
            if (currentUri.scheme == 'https' && validatedNext.scheme != 'https') {
              throw const FormatException('Blocked HTTPS to HTTP downgrade.');
            }
            currentUri = validatedNext;
          } on FormatException {
            throw const AiTaggerException(
              'Blocked insecure redirect while downloading image.',
              code: 'INVALID_URL',
            );
          }
          continue;
        }
        response = candidate;
        break;
      }

      if (response == null) {
        throw const AiTaggerException(
          'Could not download image bytes for AI analysis.',
          code: 'IMAGE_DOWNLOAD_EMPTY',
        );
      }

      final contentLength = int.tryParse(
        response.headers.value(Headers.contentLengthHeader) ?? '',
      );
      if (contentLength != null && contentLength > maxImageBytes) {
        try {
          await response.data?.stream.drain<void>();
        } catch (_) {}
        throw const AiTaggerException(
          'Image exceeds the 32 MB size limit for AI analysis.',
          code: 'IMAGE_TOO_LARGE',
        );
      }

      final body = response.data;
      if (body == null) {
        throw const AiTaggerException(
          'Could not download image bytes for AI analysis.',
          code: 'IMAGE_DOWNLOAD_EMPTY',
        );
      }

      final builder = BytesBuilder(copy: false);
      await for (final chunk in body.stream) {
        if (builder.length + chunk.length > maxImageBytes) {
          throw const AiTaggerException(
            'Image exceeds the 32 MB size limit for AI analysis.',
            code: 'IMAGE_TOO_LARGE',
          );
        }
        builder.add(chunk);
      }
      final bytes = builder.takeBytes();
      if (bytes.isEmpty) {
        throw const AiTaggerException(
          'Could not download image bytes for AI analysis.',
          code: 'IMAGE_DOWNLOAD_EMPTY',
        );
      }
      final contentType = response.headers.value(Headers.contentTypeHeader);
      final mime =
          _normalizeImageMime(contentType) ??
          _inferImageMime(currentUri.path) ??
          'image/jpeg';
      if (!mime.startsWith('image/')) {
        throw const AiTaggerException(
          'AI auto-tagging only supports still images (PNG, JPEG, WebP, GIF).',
          code: 'UNSUPPORTED_MEDIA',
        );
      }
      final ext = switch (mime) {
        'image/png' => 'png',
        'image/webp' => 'webp',
        'image/gif' => 'gif',
        _ => 'jpg',
      };
      final tempFile = File(
        '${Directory.systemTemp.path}/e305_ai_img_${DateTime.now().microsecondsSinceEpoch}.$ext',
      );
      await tempFile.writeAsBytes(bytes, flush: true);
      return _PreparedImage(
        path: tempFile.path,
        mimeType: mime,
        isTemporary: true,
      );
    } on DioException catch (e) {
      throw AiTaggerException(
        'Could not download image for AI analysis: ${NetworkSecurity.sanitizeErrorMessage(e)}',
        code: 'IMAGE_DOWNLOAD_FAILED',
      );
    }
  }

  AiTaggerException _translateDioError(String providerName, DioException e) {
    if (e.type == DioExceptionType.cancel) {
      return const AiTaggerException('AI tagging cancelled.', code: 'CANCELLED');
    }
    final status = e.response?.statusCode;
    final data = e.response?.data;
    String? serverMsg;
    if (data is Map) {
      final err = data['error'];
      if (err is Map && err['message'] is String) {
        serverMsg = NetworkSecurity.redactSensitiveText(err['message'] as String);
      } else if (data['message'] is String) {
        serverMsg = NetworkSecurity.redactSensitiveText(
          data['message'] as String,
        );
      }
    }
    if (status == 401 || status == 403) {
      return AiTaggerException(
        '$providerName rejected the API key ($status)${serverMsg != null ? ': $serverMsg' : ''}.',
        code: 'AUTH_ERROR',
        needsConfiguration: true,
      );
    }
    final lower = (serverMsg ?? '').toLowerCase();
    final isSafety =
        lower.contains('safety') ||
        lower.contains('policy') ||
        lower.contains('inappropriate') ||
        lower.contains('blocked');
    final detail = serverMsg ?? NetworkSecurity.sanitizeErrorMessage(e);
    return AiTaggerException(
      '$providerName request failed${status != null ? ' ($status)' : ''}: $detail',
      code: isSafety ? 'SAFETY_BLOCK' : 'HTTP_ERROR',
      isSafetyBlock: isSafety,
    );
  }

  static String? _normalizeImageMime(String? header) {
    if (header == null) return null;
    final clean = header.split(';').first.trim().toLowerCase();
    if (clean == 'image/jpg') return 'image/jpeg';
    if (clean.startsWith('image/')) return clean;
    return null;
  }

  static String? _inferImageMime(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.webm') ||
        lower.endsWith('.mp4') ||
        lower.endsWith('.mov') ||
        lower.endsWith('.swf')) {
      return null;
    }
    return 'image/jpeg';
  }
}

class _PreparedImage {
  const _PreparedImage({
    required this.path,
    required this.mimeType,
    required this.isTemporary,
  });

  final String path;
  final String mimeType;
  final bool isTemporary;
}
