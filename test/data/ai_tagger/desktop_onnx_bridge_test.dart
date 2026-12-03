import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:e305/data/ai_tagger/ai_tagger_models.dart';
import 'package:e305/data/ai_tagger/desktop_onnx_bridge.dart';
import 'package:e305/data/ai_tagger/desktop_onnx_ffi.dart';
import 'package:e305/data/ai_tagger/native_ai_tagger_bridge.dart';
import 'package:flutter_test/flutter_test.dart';

void _exitingOnCommandWorker((SendPort, String?, String?) init) {
  final (hostPort, _, _) = init;
  final inbox = ReceivePort();
  hostPort.send(inbox.sendPort);
  inbox.listen((dynamic _) {
    inbox.close();
    Isolate.exit();
  });
}

void _crashingOnCommandWorker((SendPort, String?, String?) init) {
  final (hostPort, _, _) = init;
  final inbox = ReceivePort();
  hostPort.send(inbox.sendPort);
  inbox.listen((dynamic _) {
    Future<void>.microtask(() => throw StateError('simulated native crash'));
  });
}

void _stallingWorker((SendPort, String?, String?) init) {
  final (hostPort, _, _) = init;
  final inbox = ReceivePort();
  hostPort.send(inbox.sendPort);
  inbox.listen((dynamic _) {
    // Intentionally never responds to test commandTimeout.
  });
}

class _RecordingFallbackBridge implements NativeAiTaggerBridge {
  int isOnnxSupportedCalls = 0;
  int runOnnxTaggerCalls = 0;
  int unloadCalls = 0;
  int geminiStatusCalls = 0;
  int geminiDownloadCalls = 0;
  int geminiAnalyzeCalls = 0;
  int appleStatusCalls = 0;
  int appleAnalyzeCalls = 0;

  @override
  Future<bool> isOnnxSupported() async {
    isOnnxSupportedCalls++;
    return false;
  }

  @override
  Future<NativeAiAvailability> checkGeminiNanoStatus() async {
    geminiStatusCalls++;
    return NativeAiAvailability.downloadable;
  }

  @override
  Future<NativeAiAvailability> downloadGeminiNano() async {
    geminiDownloadCalls++;
    return NativeAiAvailability.available;
  }

  @override
  Future<String> analyzeWithGeminiNano({
    required String imagePath,
    required String prompt,
  }) async {
    geminiAnalyzeCalls++;
    return '{"rating":"s","tags":["fox"]}';
  }

  @override
  Future<NativeAiAvailability> checkAppleIntelligenceStatus() async {
    appleStatusCalls++;
    return NativeAiAvailability.available;
  }

  @override
  Future<String> analyzeWithAppleIntelligence({
    required String imagePath,
    required String prompt,
  }) async {
    appleAnalyzeCalls++;
    return '{"rating":"s","tags":["anthro"]}';
  }

  @override
  Future<NativeOnnxOutput> runOnnxTagger({
    required String modelPath,
    required String imagePath,
    required OnnxPreprocessConfig preprocess,
    required double threshold,
    required int maxTags,
  }) async {
    runOnnxTaggerCalls++;
    return const NativeOnnxOutput(
      matches: [(1, 0.9)],
      headScores: [(0, 0.1)],
      totalLabels: 2,
    );
  }

  @override
  Future<void> unloadOnnxModel() async {
    unloadCalls++;
  }
}

Uint8List _solidRgba(int w, int h, int r, int g, int b, [int a = 255]) {
  final out = Uint8List(w * h * 4);
  for (var i = 0; i < out.length; i += 4) {
    out[i] = r;
    out[i + 1] = g;
    out[i + 2] = b;
    out[i + 3] = a;
  }
  return out;
}

/// Builds a minimal valid ONNX protobuf (`ir_version=8`, opset 13) with a
/// single `Identity` op (`[1, 2, 2, 3]` float32 -> `[1, 2, 2, 3]` float32)
/// so we can exercise every OrtApi session/tensor/Run call end-to-end.
Uint8List _buildMinimalIdentityOnnxModel() {
  List<int> varint(int v) {
    final out = <int>[];
    var x = v;
    while (x >= 0x80) {
      out.add((x & 0x7F) | 0x80);
      x >>>= 7;
    }
    out.add(x);
    return out;
  }

  List<int> fieldVarint(int fieldNumber, int value) => [
    ...varint((fieldNumber << 3) | 0),
    ...varint(value),
  ];

  List<int> fieldBytes(int fieldNumber, List<int> data) => [
    ...varint((fieldNumber << 3) | 2),
    ...varint(data.length),
    ...data,
  ];

  List<int> fieldString(int fieldNumber, String s) =>
      fieldBytes(fieldNumber, s.codeUnits);

  List<int> valueInfo(String name, List<int> dims) {
    final shapeBytes = <int>[
      for (final d in dims) ...fieldBytes(1, fieldVarint(1, d)),
    ];
    final tensorType = <int>[
      ...fieldVarint(1, 1), // ONNX FLOAT
      ...fieldBytes(2, shapeBytes),
    ];
    final typeProto = fieldBytes(1, tensorType);
    return [...fieldString(1, name), ...fieldBytes(2, typeProto)];
  }

  final nodeProto = <int>[
    ...fieldString(1, 'input'),
    ...fieldString(2, 'output'),
    ...fieldString(4, 'Identity'),
  ];

  final graphProto = <int>[
    ...fieldBytes(1, nodeProto),
    ...fieldString(2, 'identity_test'),
    ...fieldBytes(11, valueInfo('input', [1, 2, 2, 3])),
    ...fieldBytes(12, valueInfo('output', [1, 2, 2, 3])),
  ];

  final opsetImport = fieldVarint(2, 13);

  final modelProto = <int>[
    ...fieldVarint(1, 8), // ir_version = 8
    ...fieldBytes(7, graphProto),
    ...fieldBytes(8, opsetImport),
  ];

  return Uint8List.fromList(modelProto);
}

void main() {
  group('OnnxImageProcessor.letterboxResizeRgba', () {
    test('pads wide image vertically with white', () {
      // 4x2 red image -> 4x4 should have red in rows 1..2 and white in rows 0, 3.
      final src = _solidRgba(4, 2, 200, 50, 20);
      final out = OnnxImageProcessor.letterboxResizeRgba(
        rgba: src,
        srcWidth: 4,
        srcHeight: 2,
        targetWidth: 4,
        targetHeight: 4,
        padColor: 'white',
      );
      expect(out.length, 4 * 4 * 4);

      // Row 0 (top pad) -> white
      for (var x = 0; x < 4; x++) {
        final idx = x * 4;
        expect(
          [out[idx], out[idx + 1], out[idx + 2], out[idx + 3]],
          [255, 255, 255, 255],
        );
      }
      // Rows 1 & 2 -> red
      for (var y = 1; y <= 2; y++) {
        for (var x = 0; x < 4; x++) {
          final idx = (y * 4 + x) * 4;
          expect(
            [out[idx], out[idx + 1], out[idx + 2], out[idx + 3]],
            [200, 50, 20, 255],
          );
        }
      }
      // Row 3 (bottom pad) -> white
      for (var x = 0; x < 4; x++) {
        final idx = (3 * 4 + x) * 4;
        expect(
          [out[idx], out[idx + 1], out[idx + 2], out[idx + 3]],
          [255, 255, 255, 255],
        );
      }
    });

    test('pads tall image horizontally with black and gray', () {
      final src = _solidRgba(2, 4, 10, 20, 30);
      final blackOut = OnnxImageProcessor.letterboxResizeRgba(
        rgba: src,
        srcWidth: 2,
        srcHeight: 4,
        targetWidth: 4,
        targetHeight: 4,
        padColor: 'black',
      );
      // Column 0 -> black
      expect(blackOut.sublist(0, 4), [0, 0, 0, 255]);
      // Column 1 -> source color
      expect(blackOut.sublist(4, 8), [10, 20, 30, 255]);

      final grayOut = OnnxImageProcessor.letterboxResizeRgba(
        rgba: src,
        srcWidth: 2,
        srcHeight: 4,
        targetWidth: 4,
        targetHeight: 4,
        padColor: 'gray',
      );
      expect(grayOut.sublist(0, 4), [128, 128, 128, 255]);
      expect(grayOut.sublist(12, 16), [128, 128, 128, 255]);
    });

    test('composites semi-transparent pixels over pad color', () {
      // 2x2 black pixel with ~50% alpha over white pad -> ~128 gray.
      final src = _solidRgba(2, 2, 0, 0, 0, 128);
      final out = OnnxImageProcessor.letterboxResizeRgba(
        rgba: src,
        srcWidth: 2,
        srcHeight: 2,
        targetWidth: 2,
        targetHeight: 2,
        padColor: 'white',
      );
      expect(out[0], inInclusiveRange(125, 130));
      expect(out[1], inInclusiveRange(125, 130));
      expect(out[2], inInclusiveRange(125, 130));
      expect(out[3], 255);
    });
  });

  group('OnnxImageProcessor tensor layouts & normalizations', () {
    // 2x1 image: pixel 0 = (R=255, G=128, B=0), pixel 1 = (R=0, G=64, B=255)
    final twoPixels = Uint8List.fromList([255, 128, 0, 255, 0, 64, 255, 255]);

    test('NHWC + BGR + range_0_255 (WD14 / Z3D default)', () {
      final tensor = OnnxImageProcessor.buildInputFloatList(
        rgba: twoPixels,
        width: 2,
        height: 1,
        isNchw: false,
        isBgr: true,
        normalization: 'range_0_255',
      );
      expect(tensor, [0.0, 128.0, 255.0, 255.0, 64.0, 0.0]);
    });

    test('NCHW + RGB + range_0_1', () {
      final tensor = OnnxImageProcessor.buildInputFloatList(
        rgba: twoPixels,
        width: 2,
        height: 1,
        isNchw: true,
        isBgr: false,
        normalization: 'range_0_1',
      );
      expect(tensor.length, 6);
      // R plane: [1.0, 0.0]
      expect(tensor[0], closeTo(1.0, 1e-5));
      expect(tensor[1], closeTo(0.0, 1e-5));
      // G plane: [128/255, 64/255]
      expect(tensor[2], closeTo(128 / 255.0, 1e-5));
      expect(tensor[3], closeTo(64 / 255.0, 1e-5));
      // B plane: [0.0, 1.0]
      expect(tensor[4], closeTo(0.0, 1e-5));
      expect(tensor[5], closeTo(1.0, 1e-5));
    });

    test('NHWC + RGB + range_-1_1 (SigLIP / JTP)', () {
      final tensor = OnnxImageProcessor.buildInputFloatList(
        rgba: twoPixels,
        width: 2,
        height: 1,
        isNchw: false,
        isBgr: false,
        normalization: 'neg1_1',
      );
      expect(tensor[0], closeTo(1.0, 1e-5)); // 255 -> +1
      expect(tensor[1], closeTo((128 / 127.5) - 1.0, 1e-5));
      expect(tensor[2], closeTo(-1.0, 1e-5)); // 0 -> -1
    });

    test('NCHW + RGB + mean_std (custom EVA02 & default imagenet)', () {
      final custom = OnnxImageProcessor.buildInputFloatList(
        rgba: twoPixels,
        width: 2,
        height: 1,
        isNchw: true,
        isBgr: false,
        normalization: 'mean_std',
        mean: [0.5, 0.5, 0.5],
        std: [0.25, 0.5, 0.5],
      );
      // Pixel 0 R=255 -> (1.0 - 0.5) / 0.25 = 2.0
      expect(custom[0], closeTo(2.0, 1e-5));
      // Pixel 1 R=0 -> (0.0 - 0.5) / 0.25 = -2.0
      expect(custom[1], closeTo(-2.0, 1e-5));

      final imagenet = OnnxImageProcessor.buildInputFloatList(
        rgba: twoPixels,
        width: 2,
        height: 1,
        isNchw: true,
        isBgr: false,
        normalization: 'imagenet',
      );
      expect(imagenet[0], closeTo((1.0 - 0.485) / 0.229, 1e-4));
      expect(imagenet[4], closeTo((0.0 - 0.406) / 0.225, 1e-4));
    });

    test('detectPatchInputSpec and buildPatchInputFloatList (JTP-3)', () {
      expect(OnnxImageProcessor.detectPatchInputSpec([1, 448, 448, 3]), isNull);
      expect(OnnxImageProcessor.detectPatchInputSpec([1, 3, 12]), isNull);

      final spec = OnnxImageProcessor.detectPatchInputSpec([1, 4, 12]);
      expect(spec, isNotNull);
      expect(spec!.gridSize, 2);
      expect(spec.patchSize, 2);
      expect(spec.imageSize, 4);

      // 4x4 image where each 2x2 quadrant has a distinct R value:
      // TL=10, TR=20, BL=30, BR=40.
      final rgba = Uint8List(4 * 4 * 4);
      for (var y = 0; y < 4; y++) {
        for (var x = 0; x < 4; x++) {
          final r = (y < 2 ? (x < 2 ? 10 : 20) : (x < 2 ? 30 : 40));
          final idx = (y * 4 + x) * 4;
          rgba[idx] = r;
          rgba[idx + 1] = 0;
          rgba[idx + 2] = 0;
          rgba[idx + 3] = 255;
        }
      }

      final patchTensor = OnnxImageProcessor.buildPatchInputFloatList(
        rgba: rgba,
        gridSize: 2,
        patchSize: 2,
        isBgr: false,
        normalization: 'range_0_255',
      );
      expect(patchTensor.length, 4 * 12);
      // Patch 0 (TL) first pixel R = 10
      expect(patchTensor[0], 10.0);
      // Patch 1 (TR) first pixel R = 20
      expect(patchTensor[12], 20.0);
      // Patch 2 (BL) first pixel R = 30
      expect(patchTensor[24], 30.0);
      // Patch 3 (BR) first pixel R = 40
      expect(patchTensor[36], 40.0);
    });
  });

  group('OnnxImageProcessor float16 / bfloat16 conversion', () {
    test('round-trips representative values accurately', () {
      for (final v in [0.0, 1.0, -1.0, 0.5, -0.25, 0.35, 12.5, -40.0, 255.0]) {
        final h = OnnxImageProcessor.float32ToFloat16(v);
        final back = OnnxImageProcessor.float16ToFloat32(h);
        expect(back, closeTo(v, math.max(1e-3, v.abs() * 1e-3)));
      }
      // +Inf and -Inf
      expect(
        OnnxImageProcessor.float16ToFloat32(
          OnnxImageProcessor.float32ToFloat16(double.infinity),
        ),
        double.infinity,
      );
      expect(
        OnnxImageProcessor.float16ToFloat32(
          OnnxImageProcessor.float32ToFloat16(double.negativeInfinity),
        ),
        double.negativeInfinity,
      );
      // NaN
      expect(
        OnnxImageProcessor.float16ToFloat32(
          OnnxImageProcessor.float32ToFloat16(double.nan),
        ).isNaN,
        isTrue,
      );
      // Subnormal half: 0x0001 -> 2^-24
      expect(
        OnnxImageProcessor.float16ToFloat32(0x0001),
        closeTo(math.pow(2, -24).toDouble(), 1e-10),
      );
      // bfloat16: 0x3F80 -> 1.0, 0xBF00 -> -0.5
      expect(OnnxImageProcessor.bfloat16ToFloat32(0x3F80), closeTo(1.0, 1e-6));
      expect(OnnxImageProcessor.bfloat16ToFloat32(0xBF00), closeTo(-0.5, 1e-6));
    });
  });

  group('OnnxImageProcessor.postprocessScores', () {
    test('extracts sorted top-K matches and headScores without sigmoid', () {
      final out = OnnxImageProcessor.postprocessScores(
        [0.05, 0.80, 0.10, 0.05, 0.40, 0.60, 0.95, 0.20, 0.75],
        forceSigmoid: false,
        threshold: 0.35,
        maxTags: 3,
        alwaysIncludeCount: 6,
      );

      expect(out.totalLabels, 9);
      expect(out.headScores.length, 6);
      expect(out.headScores[0].$1, 0);
      expect(out.headScores[0].$2, closeTo(0.05, 1e-5));
      expect(out.headScores[5].$1, 5);
      expect(out.headScores[5].$2, closeTo(0.60, 1e-5));

      expect(out.matches.length, 3);
      expect(out.matches.map((m) => m.$1).toList(), [6, 1, 8]);
      expect(out.matches[0].$2, closeTo(0.95, 1e-5));
      expect(out.matches[1].$2, closeTo(0.80, 1e-5));
      expect(out.matches[2].$2, closeTo(0.75, 1e-5));
    });

    test('auto-detects raw logits and applies clamped sigmoid', () {
      final out = OnnxImageProcessor.postprocessScores(
        [-5.0, 0.0, 2.0, 100.0, -100.0],
        forceSigmoid: false,
        threshold: 0.5,
        maxTags: 10,
        alwaysIncludeCount: 6,
      );

      expect(out.headScores.length, 5);
      expect(out.headScores[1].$2, closeTo(0.5, 1e-5)); // sigmoid(0) = 0.5
      expect(out.headScores[3].$2, closeTo(1.0, 1e-5)); // clamped +100 -> 1.0
      expect(out.headScores[4].$2, closeTo(0.0, 1e-5)); // clamped -100 -> 0.0

      expect(out.matches.map((m) => m.$1).toList(), [3, 2, 1]);
    });

    test('applies sigmoid when forceSigmoid is true even on 0..1 values', () {
      final out = OnnxImageProcessor.postprocessScores(
        [0.0, 0.5],
        forceSigmoid: true,
        threshold: 0.4,
        maxTags: 5,
      );
      expect(out.headScores[0].$2, closeTo(0.5, 1e-5));
      expect(out.headScores[1].$2, closeTo(1.0 / (1.0 + math.exp(-0.5)), 1e-5));
    });
  });

  group('DesktopOnnxLibraryLocator & DesktopOnnxAiTaggerBridge', () {
    test('resolves strictly bundled absolute paths without bare names or user-writable dirs', () {
      final linuxPaths = DesktopOnnxLibraryLocator.resolveCandidatePaths(
        executablePath: '/opt/e305/e305',
        platformOverride: 'linux',
      );
      expect(linuxPaths, [
        '/opt/e305/lib/libonnxruntime.so',
        '/opt/e305/lib/libonnxruntime.so.1',
      ]);
      expect(linuxPaths, isNot(contains('libonnxruntime.so')));
      expect(linuxPaths, isNot(contains('libonnxruntime.so.1')));
      expect(linuxPaths, isNot(contains('/usr/local/lib/libonnxruntime.so')));

      final winPaths = DesktopOnnxLibraryLocator.resolveCandidatePaths(
        executablePath: r'C:\app\e305.exe',
        platformOverride: 'windows',
      );
      expect(winPaths, [r'C:\app\onnxruntime.dll']);
      expect(winPaths, isNot(contains('onnxruntime.dll')));

      final macPaths = DesktopOnnxLibraryLocator.resolveCandidatePaths(
        executablePath: '/Applications/e305.app/Contents/MacOS/e305',
        platformOverride: 'macos',
      );
      expect(macPaths, [
        '/Applications/e305.app/Contents/Frameworks/libonnxruntime.dylib',
      ]);
      expect(macPaths, isNot(contains('libonnxruntime.dylib')));
      expect(
        macPaths,
        isNot(contains('/opt/homebrew/lib/libonnxruntime.dylib')),
      );
      expect(macPaths, isNot(contains('/usr/local/lib/libonnxruntime.dylib')));

      // Explicit test override is honored first when provided.
      final overridden = DesktopOnnxLibraryLocator.resolveCandidatePaths(
        executablePath: '/opt/e305/e305',
        explicitLibraryPath: '/custom/test/libonnxruntime.so',
        platformOverride: 'linux',
      );
      expect(overridden.first, '/custom/test/libonnxruntime.so');
    });

    test('DesktopOnnxRuntime validates tensor bounds, -1 output counts, and model path containment', () {
      // Valid tensor shapes pass.
      expect(
        DesktopOnnxRuntime.checkedTensorElementCount([
          1,
          3,
          448,
          448,
        ], maxElements: DesktopOnnxRuntime.maxInputTensorElements),
        3 * 448 * 448,
      );
      expect(
        DesktopOnnxRuntime.checkedTensorElementCount([
          1,
          4096,
          4096,
          3,
        ], maxElements: DesktopOnnxRuntime.maxInputTensorElements),
        4096 * 4096 * 3,
      );

      // Overflow, oversized, empty, non-positive, and excessive-rank shapes are rejected.
      for (final badShape in [
        <int>[],
        [1, 0, 448, 3],
        [1, -1, 448, 3],
        [1, 4097, 4097, 3],
        [1000000, 1000000, 1000000],
        List<int>.filled(DesktopOnnxRuntime.maxTensorRank + 1, 1),
      ]) {
        expect(
          () => DesktopOnnxRuntime.checkedTensorElementCount(
            badShape,
            maxElements: DesktopOnnxRuntime.maxInputTensorElements,
          ),
          throwsA(
            isA<OnnxRuntimeException>().having(
              (e) => e.code,
              'code',
              'ONNX_INVALID_TENSOR',
            ),
          ),
        );
      }

      // Output element count validation rejects -1 (UintPtr symbolic dim), 0, and > maxOutputScores.
      expect(DesktopOnnxRuntime.validateOutputElementCount(1), 1);
      expect(
        DesktopOnnxRuntime.validateOutputElementCount(
          DesktopOnnxRuntime.maxOutputScores,
        ),
        DesktopOnnxRuntime.maxOutputScores,
      );
      for (final badCount in [
        -1,
        -100,
        0,
        DesktopOnnxRuntime.maxOutputScores + 1,
      ]) {
        expect(
          () => DesktopOnnxRuntime.validateOutputElementCount(badCount),
          throwsA(
            isA<OnnxRuntimeException>().having(
              (e) => e.code,
              'code',
              'ONNX_INVALID_TENSOR',
            ),
          ),
        );
      }

      // Model path containment rejects symlinks and files outside app support root.
      final tmp = Directory.systemTemp.createTempSync('e305_onnx_model_sec_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final appRoot = Directory('${tmp.path}/support')..createSync();
      final outside = Directory('${tmp.path}/outside')..createSync();
      final insideModel = File('${appRoot.path}/hf/model.onnx')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync([1, 2, 3]);
      final outsideModel = File('${outside.path}/evil.onnx')
        ..writeAsBytesSync([1, 2, 3]);
      final symlinkModel = Link('${appRoot.path}/link.onnx')
        ..createSync(insideModel.path);

      expect(
        DesktopOnnxRuntime.validateModelPath(
          insideModel.path,
          allowedModelRoot: appRoot.path,
        ),
        insideModel.resolveSymbolicLinksSync(),
      );
      expect(
        () => DesktopOnnxRuntime.validateModelPath(
          outsideModel.path,
          allowedModelRoot: appRoot.path,
        ),
        throwsA(
          isA<OnnxRuntimeException>().having(
            (e) => e.code,
            'code',
            'MODEL_NOT_FOUND',
          ),
        ),
      );
      expect(
        () => DesktopOnnxRuntime.validateModelPath(
          symlinkModel.path,
          allowedModelRoot: appRoot.path,
        ),
        throwsA(
          isA<OnnxRuntimeException>().having(
            (e) => e.code,
            'code',
            'MODEL_NOT_FOUND',
          ),
        ),
      );
    });

    test('DesktopOnnxWorker fails promptly on isolate exit, uncaught error, and command timeout', () async {
      final exitingWorker = DesktopOnnxWorker(
        workerEntryPointOverride: _exitingOnCommandWorker,
        commandTimeout: const Duration(seconds: 5),
      );
      addTearDown(exitingWorker.dispose);
      await expectLater(
        () => exitingWorker.runTagger(
          modelPath: '/tmp/m.onnx',
          rgbaBytes: Uint8List(4),
          imageWidth: 1,
          imageHeight: 1,
          preprocess: const OnnxPreprocessConfig(),
          threshold: 0.5,
          maxTags: 5,
        ),
        throwsA(
          isA<OnnxRuntimeException>().having(
            (e) => e.code,
            'code',
            'ONNX_WORKER_EXITED',
          ),
        ),
      );

      final crashingWorker = DesktopOnnxWorker(
        workerEntryPointOverride: _crashingOnCommandWorker,
        commandTimeout: const Duration(seconds: 5),
      );
      addTearDown(crashingWorker.dispose);
      await expectLater(
        () => crashingWorker.runTagger(
          modelPath: '/tmp/m.onnx',
          rgbaBytes: Uint8List(4),
          imageWidth: 1,
          imageHeight: 1,
          preprocess: const OnnxPreprocessConfig(),
          threshold: 0.5,
          maxTags: 5,
        ),
        throwsA(
          isA<OnnxRuntimeException>().having(
            (e) => e.code,
            'code',
            anyOf('ONNX_WORKER_ERROR', 'ONNX_WORKER_EXITED'),
          ),
        ),
      );

      final stallingWorker = DesktopOnnxWorker(
        workerEntryPointOverride: _stallingWorker,
        commandTimeout: const Duration(milliseconds: 150),
      );
      addTearDown(stallingWorker.dispose);
      await expectLater(
        () => stallingWorker.runTagger(
          modelPath: '/tmp/m.onnx',
          rgbaBytes: Uint8List(4),
          imageWidth: 1,
          imageHeight: 1,
          preprocess: const OnnxPreprocessConfig(),
          threshold: 0.5,
          maxTags: 5,
        ),
        throwsA(
          isA<OnnxRuntimeException>().having(
            (e) => e.code,
            'code',
            'ONNX_TIMEOUT',
          ),
        ),
      );
    });

    test('delegates non-ONNX methods to fallback bridge on desktop', () async {
      final fallback = _RecordingFallbackBridge();
      final bridge = DesktopOnnxAiTaggerBridge(
        fallbackBridge: fallback,
        isDesktopOverride: true,
      );

      expect(
        await bridge.checkGeminiNanoStatus(),
        NativeAiAvailability.downloadable,
      );
      expect(await bridge.downloadGeminiNano(), NativeAiAvailability.available);
      expect(
        await bridge.analyzeWithGeminiNano(imagePath: 'a.png', prompt: 'p'),
        contains('fox'),
      );
      expect(
        await bridge.checkAppleIntelligenceStatus(),
        NativeAiAvailability.available,
      );
      expect(
        await bridge.analyzeWithAppleIntelligence(
          imagePath: 'a.png',
          prompt: 'p',
        ),
        contains('anthro'),
      );

      expect(fallback.geminiStatusCalls, 1);
      expect(fallback.geminiDownloadCalls, 1);
      expect(fallback.geminiAnalyzeCalls, 1);
      expect(fallback.appleStatusCalls, 1);
      expect(fallback.appleAnalyzeCalls, 1);
    });

    test('delegates ONNX methods when not running on desktop', () async {
      final fallback = _RecordingFallbackBridge();
      final bridge = DesktopOnnxAiTaggerBridge(
        fallbackBridge: fallback,
        isDesktopOverride: false,
      );

      expect(await bridge.isOnnxSupported(), isFalse);
      final out = await bridge.runOnnxTagger(
        modelPath: '/tmp/m.onnx',
        imagePath: '/tmp/i.png',
        preprocess: const OnnxPreprocessConfig(),
        threshold: 0.35,
        maxTags: 20,
      );
      expect(out.totalLabels, 2);
      await bridge.unloadOnnxModel();

      expect(fallback.isOnnxSupportedCalls, 1);
      expect(fallback.runOnnxTaggerCalls, 1);
      expect(fallback.unloadCalls, 1);
    });

    test(
      'throws MODEL_NOT_FOUND when model file is missing on desktop',
      () async {
        final bridge = DesktopOnnxAiTaggerBridge(
          fallbackBridge: _RecordingFallbackBridge(),
          isDesktopOverride: true,
        );
        await expectLater(
          () => bridge.runOnnxTagger(
            modelPath: '/nonexistent/path/to/model.onnx',
            imagePath: '/nonexistent/image.png',
            preprocess: const OnnxPreprocessConfig(),
            threshold: 0.35,
            maxTags: 10,
          ),
          throwsA(
            isA<AiTaggerException>()
                .having((e) => e.code, 'code', 'MODEL_NOT_FOUND')
                .having(
                  (e) => e.needsConfiguration,
                  'needsConfiguration',
                  true,
                ),
          ),
        );
      },
    );
  });

  group('Live Linux bundled ONNX Runtime FFI smoke test', () {
    final bundledCandidates = [
      'build/linux/x64/release/bundle/lib/libonnxruntime.so',
      'build/linux/arm64/release/bundle/lib/libonnxruntime.so',
      'build/linux/x64/debug/bundle/lib/libonnxruntime.so',
    ];
    String? findBundledSo() {
      if (!Platform.isLinux) return null;
      for (final rel in bundledCandidates) {
        final f = File(rel);
        if (f.existsSync()) return f.absolute.path;
      }
      return null;
    }

    test('loads bundled libonnxruntime.so, resolves OrtApi, and creates/releases OrtEnv', () async {
      final soPath = findBundledSo();
      if (soPath == null) {
        markTestSkipped(
          'Bundled Linux libonnxruntime.so not built yet; run `flutter build linux --release` to execute live FFI smoke test.',
        );
        return;
      }

      // 1. Direct OrtApiBindings verification
      final api = OrtApiBindings.load(explicitLibraryPath: soPath);
      expect(api.versionString, startsWith('1.'));
      expect(api.apiVersion, greaterThanOrEqualTo(14));

      // 2. Direct DesktopOnnxRuntime create/unload/dispose cycle
      final runtime = DesktopOnnxRuntime(explicitLibraryPath: soPath);
      expect(runtime.isInitialized, isFalse);
      runtime.initialize();
      expect(runtime.isInitialized, isTrue);
      expect(runtime.versionString, startsWith('1.'));
      runtime.unloadModel();
      runtime.dispose();
      expect(runtime.isInitialized, isFalse);

      // 3. Persistent background worker isolate & DesktopOnnxAiTaggerBridge probe
      final bridge = DesktopOnnxAiTaggerBridge(
        fallbackBridge: _RecordingFallbackBridge(),
        explicitLibraryPath: soPath,
        isDesktopOverride: true,
      );
      try {
        expect(await bridge.isOnnxSupported(), isTrue);
        await bridge.unloadOnnxModel();
      } finally {
        await bridge.dispose();
      }
    });

    test('runs end-to-end Identity ONNX model inference via bundled libonnxruntime.so', () async {
      final soPath = findBundledSo();
      if (soPath == null) {
        markTestSkipped(
          'Bundled Linux libonnxruntime.so not built yet; run `flutter build linux --release` to execute live FFI inference test.',
        );
        return;
      }

      final tempDir = await Directory.systemTemp.createTemp('e305_onnx_test_');
      final modelFile = File('${tempDir.path}/identity.onnx');
      await modelFile.writeAsBytes(
        _buildMinimalIdentityOnnxModel(),
        flush: true,
      );

      // 2x2 RGBA image with known normalized RGB values in [0, 1].
      final rgba = Uint8List.fromList([
        255, 0, 128, 255, // pixel 0: R=1.0, G=0.0, B=0.502
        0, 255, 51, 255, // pixel 1: R=0.0, G=1.0, B=0.2
        26, 77, 204, 255, // pixel 2: R=0.102, G=0.302, B=0.8
        230, 153, 0, 255, // pixel 3: R=0.902, G=0.6, B=0.0
      ]);

      final bridge = DesktopOnnxAiTaggerBridge(
        fallbackBridge: _RecordingFallbackBridge(),
        explicitLibraryPath: soPath,
        allowedModelRootProvider: () async => tempDir,
        isDesktopOverride: true,
        imageDecoder: (imagePath, {int maxDecodeSide = 1024}) async =>
            DecodedRgbaImage(rgba: rgba, width: 2, height: 2),
      );

      try {
        final output = await bridge.runOnnxTagger(
          modelPath: modelFile.path,
          imagePath: 'synthetic.png',
          preprocess: const OnnxPreprocessConfig(
            inputSize: 2,
            layout: 'nhwc',
            colorOrder: 'RGB',
            normalization: 'range_0_1',
            padColor: 'white',
            applySigmoid: false,
          ),
          threshold: 0.5,
          maxTags: 5,
        );

        expect(output.totalLabels, 12);
        expect(output.headScores.length, 6);
        expect(
          output.headScores[0].$2,
          closeTo(1.0, 1e-4),
        ); // index 0 = 255/255
        expect(output.headScores[1].$2, closeTo(0.0, 1e-4)); // index 1 = 0/255
        expect(output.headScores[2].$2, closeTo(128 / 255.0, 1e-3));
        expect(
          output.headScores[4].$2,
          closeTo(1.0, 1e-4),
        ); // index 4 = 255/255

        // Matches >= 0.5 sorted descending, capped at 5:
        // indices 0 (1.0), 4 (1.0), 9 (0.902), 8 (0.8), 10 (0.6)
        expect(output.matches.length, 5);
        expect(output.matches[0].$2, closeTo(1.0, 1e-4));
        expect(output.matches[1].$2, closeTo(1.0, 1e-4));
        expect(output.matches[2].$1, 9);
        expect(output.matches[2].$2, closeTo(230 / 255.0, 1e-3));
        expect(output.matches[3].$1, 8);
        expect(output.matches[3].$2, closeTo(204 / 255.0, 1e-3));
        expect(output.matches[4].$1, 10);
        expect(output.matches[4].$2, closeTo(153 / 255.0, 1e-3));

        // Re-running exercises cached session path, then unloadModel releases it.
        final second = await bridge.runOnnxTagger(
          modelPath: modelFile.path,
          imagePath: 'synthetic.png',
          preprocess: const OnnxPreprocessConfig(
            inputSize: 2,
            layout: 'nhwc',
            colorOrder: 'RGB',
            normalization: 'range_0_1',
          ),
          threshold: 0.75,
          maxTags: 10,
        );
        expect(second.matches.length, 4);
        await bridge.unloadOnnxModel();
      } finally {
        await bridge.dispose();
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      }
    });
  });
}
