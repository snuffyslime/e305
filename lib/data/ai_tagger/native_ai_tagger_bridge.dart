import 'package:flutter/services.dart';

import 'ai_tagger_models.dart';

/// Availability status for native on-device AI engines (Gemini Nano / Apple Intelligence).
enum NativeAiAvailability {
  available,
  downloadable,
  downloading,
  requiresOs27,
  unavailable,
}

/// Raw top-score output returned from native ONNX Runtime inference.
class NativeOnnxOutput {
  const NativeOnnxOutput({
    required this.matches,
    required this.headScores,
    required this.totalLabels,
  });

  /// `(labelIndex, probability)` pairs meeting the requested threshold, sorted descending.
  final List<(int index, double score)> matches;

  /// Scores for the leading indices (used to inspect rating slots if present).
  final List<(int index, double score)> headScores;

  final int totalLabels;
}

/// Abstract bridge to native on-device AI engines (Android Kotlin, iOS/macOS
/// Swift, and Desktop Dart FFI ONNX Runtime) so AI tagging logic remains cleanly
/// unit-testable in pure Dart tests.
abstract class NativeAiTaggerBridge {
  Future<bool> isOnnxSupported();

  Future<NativeAiAvailability> checkGeminiNanoStatus();

  Future<NativeAiAvailability> downloadGeminiNano();

  Future<String> analyzeWithGeminiNano({
    required String imagePath,
    required String prompt,
  });

  Future<NativeAiAvailability> checkAppleIntelligenceStatus();

  Future<String> analyzeWithAppleIntelligence({
    required String imagePath,
    required String prompt,
  });

  Future<NativeOnnxOutput> runOnnxTagger({
    required String modelPath,
    required String imagePath,
    required OnnxPreprocessConfig preprocess,
    required double threshold,
    required int maxTags,
  });

  Future<void> unloadOnnxModel();
}

/// Default [MethodChannel]-backed implementation talking to
/// `org.snuffyslime.e305/ai_tagger`.
class MethodChannelAiTaggerBridge implements NativeAiTaggerBridge {
  MethodChannelAiTaggerBridge({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'org.snuffyslime.e305/ai_tagger';
  final MethodChannel _channel;

  @override
  Future<bool> isOnnxSupported() async {
    try {
      final supported = await _channel.invokeMethod<bool>('isOnnxSupported');
      return supported ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<NativeAiAvailability> checkGeminiNanoStatus() async {
    try {
      final raw = await _channel.invokeMethod<String>('checkGeminiNanoStatus');
      return _parseAvailability(raw);
    } on MissingPluginException {
      return NativeAiAvailability.unavailable;
    } on PlatformException {
      return NativeAiAvailability.unavailable;
    }
  }

  @override
  Future<NativeAiAvailability> downloadGeminiNano() async {
    try {
      final raw = await _channel.invokeMethod<String>('downloadGeminiNano');
      return _parseAvailability(raw);
    } on MissingPluginException {
      throw const AiTaggerException(
        'Gemini Nano is only available on supported Android devices.',
        code: 'UNAVAILABLE',
      );
    } on PlatformException catch (e) {
      throw AiTaggerException(
        e.message ?? 'Could not download Gemini Nano.',
        code: e.code,
      );
    }
  }

  @override
  Future<String> analyzeWithGeminiNano({
    required String imagePath,
    required String prompt,
  }) async {
    try {
      final text = await _channel.invokeMethod<String>(
        'analyzeWithGeminiNano',
        {'imagePath': imagePath, 'prompt': prompt},
      );
      return text ?? '';
    } on MissingPluginException {
      throw const AiTaggerException(
        'Gemini Nano is only available on supported Android devices.',
        code: 'UNAVAILABLE',
      );
    } on PlatformException catch (e) {
      final msg = e.message ?? 'Gemini Nano failed to analyze this image.';
      final isSafety =
          e.code == 'SAFETY_OR_EMPTY' ||
          msg.toLowerCase().contains('safety') ||
          msg.toLowerCase().contains('policy') ||
          msg.toLowerCase().contains('blocked');
      throw AiTaggerException(
        msg,
        code: e.code,
        isSafetyBlock: isSafety,
        needsConfiguration: e.code == 'UNAVAILABLE',
      );
    }
  }

  @override
  Future<NativeAiAvailability> checkAppleIntelligenceStatus() async {
    try {
      final raw = await _channel.invokeMethod<String>(
        'checkAppleIntelligenceStatus',
      );
      return _parseAvailability(raw);
    } on MissingPluginException {
      return NativeAiAvailability.unavailable;
    } on PlatformException {
      return NativeAiAvailability.unavailable;
    }
  }

  @override
  Future<String> analyzeWithAppleIntelligence({
    required String imagePath,
    required String prompt,
  }) async {
    try {
      final text = await _channel.invokeMethod<String>(
        'analyzeWithAppleIntelligence',
        {'imagePath': imagePath, 'prompt': prompt},
      );
      return text ?? '';
    } on MissingPluginException {
      throw const AiTaggerException(
        'Apple Intelligence is only available on Apple devices (iOS 27 / macOS 27+).',
        code: 'UNAVAILABLE',
      );
    } on PlatformException catch (e) {
      final msg =
          e.message ?? 'Apple Intelligence could not analyze this image.';
      final lower = msg.toLowerCase();
      final isSafety =
          lower.contains('guardrail') ||
          lower.contains('safety') ||
          lower.contains('explicit');
      throw AiTaggerException(
        msg,
        code: e.code,
        isSafetyBlock: isSafety,
        needsConfiguration: e.code == 'UNAVAILABLE',
      );
    }
  }

  @override
  Future<NativeOnnxOutput> runOnnxTagger({
    required String modelPath,
    required String imagePath,
    required OnnxPreprocessConfig preprocess,
    required double threshold,
    required int maxTags,
  }) async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'runOnnxTagger',
        {
          'modelPath': modelPath,
          'imagePath': imagePath,
          'inputSize': preprocess.inputSize,
          'layout': preprocess.layout,
          'colorOrder': preprocess.colorOrder,
          'normalization': preprocess.normalization,
          'mean': preprocess.mean,
          'std': preprocess.std,
          'padColor': preprocess.padColor,
          'applySigmoid': preprocess.applySigmoid,
          'threshold': threshold,
          'maxTags': maxTags,
          'alwaysIncludeCount': 6,
        },
      );
      if (raw == null) {
        throw const AiTaggerException(
          'Local ONNX model returned no output.',
          code: 'ONNX_EMPTY',
        );
      }

      List<(int, double)> parsePairs(dynamic list) {
        if (list is! List) return const [];
        final out = <(int, double)>[];
        for (final item in list) {
          if (item is Map) {
            final idx = (item['index'] as num?)?.toInt();
            final score = (item['score'] as num?)?.toDouble();
            if (idx != null && score != null) {
              out.add((idx, score));
            }
          }
        }
        return out;
      }

      return NativeOnnxOutput(
        matches: parsePairs(raw['matches']),
        headScores: parsePairs(raw['headScores']),
        totalLabels: (raw['totalLabels'] as num?)?.toInt() ?? 0,
      );
    } on MissingPluginException {
      throw const AiTaggerException(
        'Local ONNX tagger execution is supported natively on Android and Desktop (Linux, Windows, macOS). On iOS, use Apple Intelligence, Gemini, Claude, or an OpenAI-compatible local server.',
        code: 'ONNX_UNSUPPORTED',
      );
    } on PlatformException catch (e) {
      throw AiTaggerException(
        e.message ?? 'Local ONNX model inference failed.',
        code: e.code,
        needsConfiguration: e.code == 'MODEL_NOT_FOUND',
      );
    }
  }

  @override
  Future<void> unloadOnnxModel() async {
    try {
      await _channel.invokeMethod<void>('unloadOnnxModel');
    } catch (_) {
      // Non-fatal cleanup.
    }
  }

  NativeAiAvailability _parseAvailability(String? raw) => switch (raw) {
    'available' => NativeAiAvailability.available,
    'downloadable' => NativeAiAvailability.downloadable,
    'downloading' => NativeAiAvailability.downloading,
    'requires_os_27' => NativeAiAvailability.requiresOs27,
    _ => NativeAiAvailability.unavailable,
  };
}
