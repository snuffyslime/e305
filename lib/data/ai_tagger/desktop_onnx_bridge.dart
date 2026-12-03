import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'ai_tagger_models.dart';
import 'desktop_onnx_ffi.dart';
import 'native_ai_tagger_bridge.dart';

/// Decoded RGBA8888 pixel buffer and dimensions.
class DecodedRgbaImage {
  const DecodedRgbaImage({
    required this.rgba,
    required this.width,
    required this.height,
  });

  final Uint8List rgba;
  final int width;
  final int height;
}

/// Callback signature for decoding an image file into raw RGBA8888 pixels.
typedef DesktopImageDecoder = Future<DecodedRgbaImage> Function(
  String imagePath, {
  int maxDecodeSide,
});

/// Desktop [NativeAiTaggerBridge] backed by bundled MIT Microsoft ONNX Runtime
/// via pure `dart:ffi` (`libonnxruntime.so` / `onnxruntime.dll` / `libonnxruntime.dylib`).
///
/// Handles local HuggingFace ONNX tagger models natively on Linux, Windows, and
/// macOS while delegating platform-specific on-device LLM methods (Apple
/// Intelligence on macOS, Gemini Nano on Android) to [fallbackBridge].
class DesktopOnnxAiTaggerBridge implements NativeAiTaggerBridge {
  DesktopOnnxAiTaggerBridge({
    NativeAiTaggerBridge? fallbackBridge,
    DesktopOnnxWorker? worker,
    DesktopImageDecoder? imageDecoder,
    Future<Directory> Function()? allowedModelRootProvider,
    bool? isDesktopOverride,
    String? explicitLibraryPath,
  }) : _fallbackBridge = fallbackBridge ?? MethodChannelAiTaggerBridge(),
       _worker =
           worker ??
           DesktopOnnxWorker(explicitLibraryPath: explicitLibraryPath),
       _imageDecoder = imageDecoder ?? decodeImageFileToRgba,
       _allowedModelRootProvider =
           allowedModelRootProvider ?? getApplicationSupportDirectory,
       _isDesktop =
           isDesktopOverride ??
           (!kIsWeb &&
               (Platform.isLinux || Platform.isWindows || Platform.isMacOS));

  final NativeAiTaggerBridge _fallbackBridge;
  final DesktopOnnxWorker _worker;
  final DesktopImageDecoder _imageDecoder;
  final Future<Directory> Function() _allowedModelRootProvider;
  final bool _isDesktop;

  /// Returns `true` when running on a desktop OS with Dart FFI desktop ONNX support.
  static bool get isDesktopPlatform =>
      !kIsWeb && (Platform.isLinux || Platform.isWindows || Platform.isMacOS);

  /// Decodes a still image file into RGBA8888 pixels using Flutter's Skia codec,
  /// safely downscaling very large images before full rasterization.
  static Future<DecodedRgbaImage> decodeImageFileToRgba(
    String imagePath, {
    int maxDecodeSide = 1024,
  }) async {
    final file = File(imagePath);
    if (!file.existsSync()) {
      throw const AiTaggerException(
        'Selected image file could not be found on disk.',
        code: 'INVALID_IMAGE',
      );
    }
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) {
      throw const AiTaggerException(
        'Selected image file is empty.',
        code: 'INVALID_IMAGE',
      );
    }

    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final srcW = descriptor.width;
      final srcH = descriptor.height;
      if (srcW <= 0 || srcH <= 0) {
        throw const AiTaggerException(
          'Could not decode image dimensions.',
          code: 'INVALID_IMAGE',
        );
      }

      int? targetW;
      int? targetH;
      if (maxDecodeSide > 0 && (srcW > maxDecodeSide || srcH > maxDecodeSide)) {
        if (srcW >= srcH) {
          targetW = maxDecodeSide;
        } else {
          targetH = maxDecodeSide;
        }
      }

      codec = await descriptor.instantiateCodec(
        targetWidth: targetW,
        targetHeight: targetH,
      );
      final frame = await codec.getNextFrame();
      image = frame.image;
      final byteData = await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      if (byteData == null) {
        throw const AiTaggerException(
          'Could not extract RGBA pixels from decoded image.',
          code: 'INVALID_IMAGE',
        );
      }
      final rgba = byteData.buffer.asUint8List(
        byteData.offsetInBytes,
        byteData.lengthInBytes,
      );
      return DecodedRgbaImage(
        rgba: Uint8List.fromList(rgba),
        width: image.width,
        height: image.height,
      );
    } on AiTaggerException {
      rethrow;
    } catch (e) {
      throw AiTaggerException(
        'Could not decode image for local ONNX tagging: $e',
        code: 'INVALID_IMAGE',
      );
    } finally {
      image?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  @override
  Future<bool> isOnnxSupported() async {
    if (!_isDesktop) {
      return _fallbackBridge.isOnnxSupported();
    }
    return _worker.isAvailable();
  }

  @override
  Future<NativeOnnxOutput> runOnnxTagger({
    required String modelPath,
    required String imagePath,
    required OnnxPreprocessConfig preprocess,
    required double threshold,
    required int maxTags,
  }) async {
    if (!_isDesktop) {
      return _fallbackBridge.runOnnxTagger(
        modelPath: modelPath,
        imagePath: imagePath,
        preprocess: preprocess,
        threshold: threshold,
        maxTags: maxTags,
      );
    }

    if (modelPath.trim().isEmpty ||
        FileSystemEntity.isLinkSync(modelPath) ||
        FileSystemEntity.typeSync(modelPath, followLinks: false) !=
            FileSystemEntityType.file) {
      throw const AiTaggerException(
        'ONNX model file not found on disk. Download the model again in Settings → AI Auto-Tagging.',
        code: 'MODEL_NOT_FOUND',
        needsConfiguration: true,
      );
    }

    final String allowedModelRoot;
    try {
      allowedModelRoot = (await _allowedModelRootProvider()).path;
      DesktopOnnxRuntime.validateModelPath(
        modelPath,
        allowedModelRoot: allowedModelRoot,
      );
    } on OnnxRuntimeException catch (e) {
      throw AiTaggerException(
        e.message,
        code: e.code,
        needsConfiguration: e.code == 'MODEL_NOT_FOUND',
      );
    } catch (_) {
      throw const AiTaggerException(
        'ONNX model file must reside inside application support storage.',
        code: 'MODEL_NOT_FOUND',
        needsConfiguration: true,
      );
    }

    final maxDecodeSide = math.max(preprocess.inputSize, 512) * 2;
    final decoded = await _imageDecoder(
      imagePath,
      maxDecodeSide: maxDecodeSide,
    );

    try {
      return await _worker.runTagger(
        modelPath: modelPath,
        rgbaBytes: decoded.rgba,
        imageWidth: decoded.width,
        imageHeight: decoded.height,
        preprocess: preprocess,
        threshold: threshold,
        maxTags: maxTags,
        alwaysIncludeCount: 6,
        allowedModelRoot: allowedModelRoot,
      );
    } on OnnxRuntimeException catch (e) {
      throw AiTaggerException(
        e.message,
        code: e.code,
        needsConfiguration:
            e.code == 'MODEL_NOT_FOUND' || e.code == 'ONNX_LIBRARY_NOT_FOUND',
      );
    } catch (e) {
      throw AiTaggerException(
        'Local ONNX model inference failed: $e',
        code: 'ONNX_ERROR',
      );
    }
  }

  @override
  Future<void> unloadOnnxModel() async {
    if (!_isDesktop) {
      return _fallbackBridge.unloadOnnxModel();
    }
    await _worker.unloadModel();
  }

  /// Releases the background ONNX worker isolate and native resources.
  Future<void> dispose() => _worker.dispose();

  @override
  Future<NativeAiAvailability> checkGeminiNanoStatus() =>
      _fallbackBridge.checkGeminiNanoStatus();

  @override
  Future<NativeAiAvailability> downloadGeminiNano() =>
      _fallbackBridge.downloadGeminiNano();

  @override
  Future<String> analyzeWithGeminiNano({
    required String imagePath,
    required String prompt,
  }) => _fallbackBridge.analyzeWithGeminiNano(
    imagePath: imagePath,
    prompt: prompt,
  );

  @override
  Future<NativeAiAvailability> checkAppleIntelligenceStatus() =>
      _fallbackBridge.checkAppleIntelligenceStatus();

  @override
  Future<String> analyzeWithAppleIntelligence({
    required String imagePath,
    required String prompt,
  }) => _fallbackBridge.analyzeWithAppleIntelligence(
    imagePath: imagePath,
    prompt: prompt,
  );
}
