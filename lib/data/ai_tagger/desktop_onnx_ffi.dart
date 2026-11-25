import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'ai_tagger_models.dart';
import 'native_ai_tagger_bridge.dart';

/// Exception thrown by the native desktop ONNX Runtime FFI engine.
class OnnxRuntimeException implements Exception {
  const OnnxRuntimeException(this.message, {this.code = 'ONNX_ERROR'});

  final String message;
  final String code;

  @override
  String toString() => 'OnnxRuntimeException($code): $message';
}

/// ONNX tensor element data types from `onnxruntime_c_api.h` (`ONNXTensorElementDataType`).
abstract final class OrtElementType {
  static const int undefined = 0;
  static const int float32 = 1;
  static const int uint8 = 2;
  static const int int8 = 3;
  static const int uint16 = 4;
  static const int int16 = 5;
  static const int int32 = 6;
  static const int int64 = 7;
  static const int string = 8;
  static const int boolean = 9;
  static const int float16 = 10;
  static const int double64 = 11;
  static const int uint32 = 12;
  static const int uint64 = 13;
  static const int bfloat16 = 16;
}

/// `OrtLoggingLevel` values from `onnxruntime_c_api.h`.
abstract final class OrtLoggingLevel {
  static const int verbose = 0;
  static const int info = 1;
  static const int warning = 2;
  static const int error = 3;
  static const int fatal = 4;
}

/// `GraphOptimizationLevel` values from `onnxruntime_c_api.h`.
abstract final class OrtGraphOptimizationLevel {
  static const int disableAll = 0;
  static const int enableBasic = 1;
  static const int enableExtended = 2;
  static const int enableAll = 99;
}

/// `OrtAllocatorType` and `OrtMemType` constants from `onnxruntime_c_api.h`.
abstract final class OrtMemoryConstants {
  static const int deviceAllocator = 0;
  static const int arenaAllocator = 1;
  static const int memTypeDefault = 0;
}

/// Patch-sequence input descriptor for ViT/SigLIP2 NaFlex ONNX models
/// (e.g. RedRocket JTP-3 with shape `[1, numPatches, patchSize * patchSize * 3]`).
class OnnxPatchInputSpec {
  const OnnxPatchInputSpec({
    required this.numPatches,
    required this.patchDim,
    required this.gridSize,
    required this.patchSize,
  });

  final int numPatches;
  final int patchDim;
  final int gridSize;
  final int patchSize;

  int get imageSize => gridSize * patchSize;
}

/// Pure-Dart image preprocessing, fp16 conversion, and score postprocessing
/// matching Android's `AiTaggerChannelHandler.kt`.
abstract final class OnnxImageProcessor {
  static const List<double> _imagenetMean = [0.485, 0.456, 0.406];
  static const List<double> _imagenetStd = [0.229, 0.224, 0.225];

  /// Resolves `'white'`, `'black'`, or `'gray'`/`'grey'` into `(r, g, b)` bytes.
  static (int r, int g, int b) resolvePadRgb(String padColor) {
    return switch (padColor.trim().toLowerCase()) {
      'black' => (0, 0, 0),
      'gray' || 'grey' => (128, 128, 128),
      _ => (255, 255, 255),
    };
  }

  /// Aspect-preserving letterbox resize of raw RGBA8888 pixels with bilinear
  /// interpolation and centered padding in [padColor].
  static Uint8List letterboxResizeRgba({
    required Uint8List rgba,
    required int srcWidth,
    required int srcHeight,
    required int targetWidth,
    required int targetHeight,
    String padColor = 'white',
  }) {
    if (srcWidth <= 0 || srcHeight <= 0) {
      throw ArgumentError('Source image dimensions must be positive.');
    }
    if (targetWidth <= 0 || targetHeight <= 0) {
      throw ArgumentError('Target image dimensions must be positive.');
    }
    if (rgba.length < srcWidth * srcHeight * 4) {
      throw ArgumentError(
        'RGBA buffer too small: got ${rgba.length}, expected ${srcWidth * srcHeight * 4}.',
      );
    }

    final (padR, padG, padB) = resolvePadRgb(padColor);
    final out = Uint8List(targetWidth * targetHeight * 4);

    // Pre-fill canvas with opaque pad color.
    for (var i = 0; i < out.length; i += 4) {
      out[i] = padR;
      out[i + 1] = padG;
      out[i + 2] = padB;
      out[i + 3] = 255;
    }

    final scale = math.min(targetWidth / srcWidth, targetHeight / srcHeight);
    final drawW = srcWidth * scale;
    final drawH = srcHeight * scale;
    final left = (targetWidth - drawW) / 2.0;
    final top = (targetHeight - drawH) / 2.0;

    final xStart = math.max(0, left.floor());
    final xEnd = math.min(targetWidth, (left + drawW).ceil());
    final yStart = math.max(0, top.floor());
    final yEnd = math.min(targetHeight, (top + drawH).ceil());
    final maxSrcX = srcWidth - 1;
    final maxSrcY = srcHeight - 1;

    for (var dy = yStart; dy < yEnd; dy++) {
      final centerY = dy + 0.5;
      if (centerY < top || centerY > top + drawH) continue;
      final sy = ((centerY - top) / scale) - 0.5;
      final clampedY = sy.clamp(0.0, maxSrcY.toDouble());
      final y0 = clampedY.floor();
      final y1 = math.min(y0 + 1, maxSrcY);
      final fy = clampedY - y0;
      final invFy = 1.0 - fy;
      final row0 = y0 * srcWidth;
      final row1 = y1 * srcWidth;
      final dstRow = dy * targetWidth;

      for (var dx = xStart; dx < xEnd; dx++) {
        final centerX = dx + 0.5;
        if (centerX < left || centerX > left + drawW) continue;
        final sx = ((centerX - left) / scale) - 0.5;
        final clampedX = sx.clamp(0.0, maxSrcX.toDouble());
        final x0 = clampedX.floor();
        final x1 = math.min(x0 + 1, maxSrcX);
        final fx = clampedX - x0;
        final invFx = 1.0 - fx;

        final w00 = invFx * invFy;
        final w10 = fx * invFy;
        final w01 = invFx * fy;
        final w11 = fx * fy;

        final i00 = (row0 + x0) * 4;
        final i10 = (row0 + x1) * 4;
        final i01 = (row1 + x0) * 4;
        final i11 = (row1 + x1) * 4;

        final rF =
            rgba[i00] * w00 +
            rgba[i10] * w10 +
            rgba[i01] * w01 +
            rgba[i11] * w11;
        final gF =
            rgba[i00 + 1] * w00 +
            rgba[i10 + 1] * w10 +
            rgba[i01 + 1] * w01 +
            rgba[i11 + 1] * w11;
        final bF =
            rgba[i00 + 2] * w00 +
            rgba[i10 + 2] * w10 +
            rgba[i01 + 2] * w01 +
            rgba[i11 + 2] * w11;
        final aF =
            rgba[i00 + 3] * w00 +
            rgba[i10 + 3] * w10 +
            rgba[i01 + 3] * w01 +
            rgba[i11 + 3] * w11;

        final dstIdx = (dstRow + dx) * 4;
        if (aF >= 254.5) {
          out[dstIdx] = rF.round().clamp(0, 255);
          out[dstIdx + 1] = gF.round().clamp(0, 255);
          out[dstIdx + 2] = bF.round().clamp(0, 255);
          out[dstIdx + 3] = 255;
        } else {
          final alpha = (aF / 255.0).clamp(0.0, 1.0);
          final invAlpha = 1.0 - alpha;
          out[dstIdx] = (rF * alpha + padR * invAlpha).round().clamp(0, 255);
          out[dstIdx + 1] = (gF * alpha + padG * invAlpha).round().clamp(
            0,
            255,
          );
          out[dstIdx + 2] = (bF * alpha + padB * invAlpha).round().clamp(
            0,
            255,
          );
          out[dstIdx + 3] = 255;
        }
      }
    }

    return out;
  }

  /// Detects a 3D patch-sequence model input `[batch, numPatches, patchSize^2 * 3]`.
  static OnnxPatchInputSpec? detectPatchInputSpec(List<int> shape) {
    if (shape.length != 3) return null;
    final numPatches = shape[1];
    final patchDim = shape[2];
    if (numPatches <= 0 || patchDim <= 0 || patchDim % 3 != 0) return null;
    final patchArea = patchDim ~/ 3;
    final patchSize = math.sqrt(patchArea).round();
    final gridSize = math.sqrt(numPatches).round();
    if (patchSize <= 0 || gridSize <= 0) return null;
    if (patchSize * patchSize * 3 != patchDim ||
        gridSize * gridSize != numPatches) {
      return null;
    }
    return OnnxPatchInputSpec(
      numPatches: numPatches,
      patchDim: patchDim,
      gridSize: gridSize,
      patchSize: patchSize,
    );
  }

  /// Resolves `nhwc` vs `nchw` layout from [requestedLayout] and model input [shape].
  static bool resolveIsNchw(String requestedLayout, List<int> shape) {
    return switch (requestedLayout.trim().toLowerCase()) {
      'nchw' => true,
      'nhwc' => false,
      _ => shape.length == 4 && shape[1] == 3 && shape[3] != 3,
    };
  }

  /// Builds a normalized 4D float32 input tensor (`NHWC` or `NCHW`) from RGBA8888 pixels.
  static Float32List buildInputFloatList({
    required Uint8List rgba,
    required int width,
    required int height,
    required bool isNchw,
    required bool isBgr,
    required String normalization,
    List<double>? mean,
    List<double>? std,
  }) {
    final count = width * height;
    final out = Float32List(count * 3);
    final norm = _canonicalNormalization(normalization);

    final effMean = (norm == 'mean_std')
        ? ((mean != null && mean.length == 3) ? mean : _imagenetMean)
        : null;
    final effStd = (norm == 'mean_std')
        ? ((std != null && std.length == 3) ? std : _imagenetStd)
        : null;
    final m0 = effMean != null ? effMean[0] : 0.0;
    final m1 = effMean != null ? effMean[1] : 0.0;
    final m2 = effMean != null ? effMean[2] : 0.0;
    final s0 = effStd != null ? effStd[0] : 1.0;
    final s1 = effStd != null ? effStd[1] : 1.0;
    final s2 = effStd != null ? effStd[2] : 1.0;

    for (var i = 0; i < count; i++) {
      final p = i * 4;
      final rRaw = rgba[p].toDouble();
      final gRaw = rgba[p + 1].toDouble();
      final bRaw = rgba[p + 2].toDouble();

      var c0 = isBgr ? bRaw : rRaw;
      var c1 = gRaw;
      var c2 = isBgr ? rRaw : bRaw;

      switch (norm) {
        case 'range_0_1':
          c0 /= 255.0;
          c1 /= 255.0;
          c2 /= 255.0;
        case 'range_-1_1':
          c0 = (c0 / 127.5) - 1.0;
          c1 = (c1 / 127.5) - 1.0;
          c2 = (c2 / 127.5) - 1.0;
        case 'mean_std':
          c0 = ((c0 / 255.0) - m0) / s0;
          c1 = ((c1 / 255.0) - m1) / s1;
          c2 = ((c2 / 255.0) - m2) / s2;
        default:
          // range_0_255
          break;
      }

      if (isNchw) {
        out[i] = c0;
        out[count + i] = c1;
        out[2 * count + i] = c2;
      } else {
        final base = i * 3;
        out[base] = c0;
        out[base + 1] = c1;
        out[base + 2] = c2;
      }
    }

    return out;
  }

  /// Builds a normalized 3D patch-sequence float32 input tensor for ViT/JTP-3 models.
  static Float32List buildPatchInputFloatList({
    required Uint8List rgba,
    required int gridSize,
    required int patchSize,
    required bool isBgr,
    required String normalization,
    List<double>? mean,
    List<double>? std,
  }) {
    final imageSize = gridSize * patchSize;
    final numPatches = gridSize * gridSize;
    final patchDim = patchSize * patchSize * 3;
    final out = Float32List(numPatches * patchDim);
    final norm = _canonicalNormalization(normalization);

    final effMean = (norm == 'mean_std')
        ? ((mean != null && mean.length == 3) ? mean : _imagenetMean)
        : null;
    final effStd = (norm == 'mean_std')
        ? ((std != null && std.length == 3) ? std : _imagenetStd)
        : null;
    final m0 = effMean != null ? effMean[0] : 0.0;
    final m1 = effMean != null ? effMean[1] : 0.0;
    final m2 = effMean != null ? effMean[2] : 0.0;
    final s0 = effStd != null ? effStd[0] : 1.0;
    final s1 = effStd != null ? effStd[1] : 1.0;
    final s2 = effStd != null ? effStd[2] : 1.0;

    var outIdx = 0;
    for (var gy = 0; gy < gridSize; gy++) {
      final yOffset = gy * patchSize;
      for (var gx = 0; gx < gridSize; gx++) {
        final xOffset = gx * patchSize;
        for (var py = 0; py < patchSize; py++) {
          final rowStart = (yOffset + py) * imageSize + xOffset;
          for (var px = 0; px < patchSize; px++) {
            final p = (rowStart + px) * 4;
            final rRaw = rgba[p].toDouble();
            final gRaw = rgba[p + 1].toDouble();
            final bRaw = rgba[p + 2].toDouble();

            var c0 = isBgr ? bRaw : rRaw;
            var c1 = gRaw;
            var c2 = isBgr ? rRaw : bRaw;

            switch (norm) {
              case 'range_0_1':
                c0 /= 255.0;
                c1 /= 255.0;
                c2 /= 255.0;
              case 'range_-1_1':
                c0 = (c0 / 127.5) - 1.0;
                c1 = (c1 / 127.5) - 1.0;
                c2 = (c2 / 127.5) - 1.0;
              case 'mean_std':
                c0 = ((c0 / 255.0) - m0) / s0;
                c1 = ((c1 / 255.0) - m1) / s1;
                c2 = ((c2 / 255.0) - m2) / s2;
              default:
                break;
            }

            out[outIdx++] = c0;
            out[outIdx++] = c1;
            out[outIdx++] = c2;
          }
        }
      }
    }

    return out;
  }

  static String _canonicalNormalization(String raw) {
    return switch (raw.trim().toLowerCase()) {
      'range_0_1' || '0_1' => 'range_0_1',
      'range_-1_1' || 'neg1_1' || '-1_1' => 'range_-1_1',
      'mean_std' || 'imagenet' => 'mean_std',
      _ => 'range_0_255',
    };
  }

  /// Converts a 32-bit float into IEEE 754 binary16 (uint16 bits).
  static int float32ToFloat16(double value) {
    final bd = ByteData(4)..setFloat32(0, value, Endian.little);
    final bits = bd.getUint32(0, Endian.little);
    final sign = (bits >>> 16) & 0x8000;
    final expRaw = (bits >>> 23) & 0xFF;
    var mant = bits & 0x007FFFFF;

    if (expRaw == 0xFF) {
      // NaN or Inf
      return mant != 0 ? (sign | 0x7E00) : (sign | 0x7C00);
    }

    final exp = expRaw - 127 + 15;
    if (exp <= 0) {
      if (exp < -10) return sign;
      mant = (mant | 0x00800000) >>> (1 - exp);
      return sign | ((mant + 0x00001000) >>> 13);
    }
    if (exp >= 31) {
      return sign | 0x7C00;
    }
    return sign | (exp << 10) | ((mant + 0x00001000) >>> 13);
  }

  /// Converts an IEEE 754 binary16 (uint16 bits) value to a Dart double.
  static double float16ToFloat32(int halfBits) {
    final h = halfBits & 0xFFFF;
    final sign = (h & 0x8000) << 16;
    final exp = (h >>> 10) & 0x1F;
    final mant = h & 0x03FF;

    int fBits;
    if (exp == 0) {
      if (mant == 0) {
        fBits = sign;
      } else {
        // Subnormal half -> normalized float32
        var m = mant;
        var e = -1;
        do {
          e++;
          m <<= 1;
        } while ((m & 0x0400) == 0);
        m &= 0x03FF;
        fBits = sign | ((127 - 15 - e) << 23) | (m << 13);
      }
    } else if (exp == 31) {
      fBits = sign | 0x7F800000 | (mant << 13);
    } else {
      fBits = sign | ((exp + (127 - 15)) << 23) | (mant << 13);
    }

    final bd = ByteData(4)..setUint32(0, fBits, Endian.little);
    return bd.getFloat32(0, Endian.little);
  }

  /// Converts a bfloat16 (uint16 bits) value to a Dart double.
  static double bfloat16ToFloat32(int bf16Bits) {
    final bd = ByteData(4)
      ..setUint32(0, (bf16Bits & 0xFFFF) << 16, Endian.little);
    return bd.getFloat32(0, Endian.little);
  }

  /// Converts a [Float32List] into IEEE 754 float16 [Uint16List].
  static Uint16List float32ListToFloat16(Float32List values) {
    final out = Uint16List(values.length);
    for (var i = 0; i < values.length; i++) {
      out[i] = float32ToFloat16(values[i]);
    }
    return out;
  }

  /// Post-processes raw model output scores/logits into sorted matches and headScores.
  static NativeOnnxOutput postprocessScores(
    List<double> rawScores, {
    required bool forceSigmoid,
    required double threshold,
    required int maxTags,
    int alwaysIncludeCount = 6,
  }) {
    var needsSigmoid = forceSigmoid;
    if (!needsSigmoid) {
      for (var i = 0; i < rawScores.length; i++) {
        final v = rawScores[i];
        if (v < -0.001 || v > 1.001) {
          needsSigmoid = true;
          break;
        }
      }
    }

    final probabilities = Float32List(rawScores.length);
    if (needsSigmoid) {
      for (var i = 0; i < rawScores.length; i++) {
        final x = rawScores[i].clamp(-40.0, 40.0);
        probabilities[i] = 1.0 / (1.0 + math.exp(-x));
      }
    } else {
      for (var i = 0; i < rawScores.length; i++) {
        probabilities[i] = rawScores[i];
      }
    }

    final headScores = <(int, double)>[];
    final matches = <(int, double)>[];
    for (var i = 0; i < probabilities.length; i++) {
      final score = probabilities[i].toDouble();
      if (i < alwaysIncludeCount) {
        headScores.add((i, score));
      }
      if (score >= threshold) {
        matches.add((i, score));
      }
    }

    matches.sort((a, b) => b.$2.compareTo(a.$2));
    final limited = matches.length > maxTags
        ? matches.sublist(0, maxTags)
        : matches;

    return NativeOnnxOutput(
      matches: limited,
      headScores: headScores,
      totalLabels: probabilities.length,
    );
  }
}

/// Locates and opens the bundled (or system) ONNX Runtime shared library.
abstract final class DesktopOnnxLibraryLocator {
  /// Returns ordered candidate library paths for the current (or overridden) desktop OS.
  static List<String> resolveCandidatePaths({
    String? executablePath,
    String? explicitLibraryPath,
    String? platformOverride,
  }) {
    final candidates = <String>[];
    if (explicitLibraryPath != null && explicitLibraryPath.trim().isNotEmpty) {
      candidates.add(explicitLibraryPath.trim());
    }

    final exe = executablePath ?? Platform.resolvedExecutable;
    final exeDir = File(exe).parent.path;
    final sep = Platform.pathSeparator;
    final os = platformOverride ?? Platform.operatingSystem;

    switch (os) {
      case 'linux':
        candidates.addAll([
          '$exeDir${sep}lib${sep}libonnxruntime.so',
          '$exeDir${sep}lib${sep}libonnxruntime.so.1',
          'libonnxruntime.so.1',
          'libonnxruntime.so',
          '/usr/lib/libonnxruntime.so',
          '/usr/local/lib/libonnxruntime.so',
          '/usr/lib/x86_64-linux-gnu/libonnxruntime.so',
          '/usr/lib/aarch64-linux-gnu/libonnxruntime.so',
        ]);
      case 'windows':
        candidates.addAll(['$exeDir${sep}onnxruntime.dll', 'onnxruntime.dll']);
      case 'macos':
        final frameworksDir = File(
          '$exeDir$sep..${sep}Frameworks${sep}libonnxruntime.dylib',
        ).path;
        candidates.addAll([
          frameworksDir,
          '/opt/homebrew/lib/libonnxruntime.dylib',
          '/usr/local/lib/libonnxruntime.dylib',
          'libonnxruntime.dylib',
        ]);
    }
    return candidates;
  }

  /// Opens the first loadable ONNX Runtime shared library, or throws [OnnxRuntimeException].
  static (DynamicLibrary library, String resolvedPath) open({
    String? explicitLibraryPath,
  }) {
    final candidates = resolveCandidatePaths(
      explicitLibraryPath: explicitLibraryPath,
    );
    final errors = <String>[];
    for (final path in candidates) {
      try {
        // Avoid calling DynamicLibrary.open on obviously missing absolute paths
        // so error messages stay clean and fast.
        if (path.contains(Platform.pathSeparator) && !File(path).existsSync()) {
          continue;
        }
        final lib = DynamicLibrary.open(path);
        return (lib, path);
      } catch (e) {
        errors.add('$path ($e)');
      }
    }
    throw OnnxRuntimeException(
      'Could not load bundled or system ONNX Runtime shared library. '
      'Tried: ${candidates.join(', ')}.'
      '${errors.isEmpty ? '' : ' Last error: ${errors.last}'}',
      code: 'ONNX_LIBRARY_NOT_FOUND',
    );
  }
}

/// Minimal zero-dependency native heap allocator built purely on `dart:ffi`.
class _NativeAlloc {
  _NativeAlloc._(this._calloc, this._free);

  factory _NativeAlloc() {
    final DynamicLibrary crt;
    if (Platform.isWindows) {
      DynamicLibrary? loaded;
      for (final name in const ['ucrtbase.dll', 'msvcrt.dll']) {
        try {
          loaded = DynamicLibrary.open(name);
          break;
        } catch (_) {}
      }
      if (loaded == null) {
        throw const OnnxRuntimeException(
          'Could not locate Windows C runtime (ucrtbase.dll / msvcrt.dll) for FFI allocations.',
          code: 'ONNX_CRT_MISSING',
        );
      }
      crt = loaded;
    } else {
      crt = DynamicLibrary.process();
    }

    final callocFn = crt
        .lookupFunction<
          Pointer<Void> Function(Size, Size),
          Pointer<Void> Function(int, int)
        >('calloc');
    final freeFn = crt
        .lookupFunction<
          Void Function(Pointer<Void>),
          void Function(Pointer<Void>)
        >('free');
    return _NativeAlloc._(callocFn, freeFn);
  }

  final Pointer<Void> Function(int count, int size) _calloc;
  final void Function(Pointer<Void> ptr) _free;

  Pointer<T> allocate<T extends NativeType>(int byteCount) {
    final ptr = _calloc(1, math.max(1, byteCount));
    if (ptr == nullptr) {
      throw const OnnxRuntimeException(
        'Native memory allocation failed (out of memory).',
        code: 'ONNX_OOM',
      );
    }
    return ptr.cast<T>();
  }

  void free(Pointer<NativeType> ptr) {
    if (ptr != nullptr) {
      _free(ptr.cast<Void>());
    }
  }

  Pointer<Uint8> toUtf8(String value) {
    final bytes = utf8.encode(value);
    final ptr = allocate<Uint8>(bytes.length + 1);
    final view = ptr.asTypedList(bytes.length + 1);
    view.setAll(0, bytes);
    view[bytes.length] = 0;
    return ptr;
  }

  Pointer<Uint16> toUtf16(String value) {
    final units = value.codeUnits;
    final ptr = allocate<Uint16>((units.length + 1) * 2);
    final view = ptr.asTypedList(units.length + 1);
    view.setAll(0, units);
    view[units.length] = 0;
    return ptr;
  }

  /// Allocates `ORTCHAR_T*` (`wchar_t*` UTF-16 on Windows, `char*` UTF-8 on POSIX).
  Pointer<Void> toOrtPath(String path) {
    return Platform.isWindows ? toUtf16(path).cast() : toUtf8(path).cast();
  }

  String fromUtf8(Pointer<Uint8> ptr, {int maxBytes = 65536}) {
    if (ptr == nullptr) return '';
    var len = 0;
    while (len < maxBytes && ptr[len] != 0) {
      len++;
    }
    if (len == 0) return '';
    return utf8.decode(ptr.asTypedList(len), allowMalformed: true);
  }
}

// ============================================================================
// Official ONNX Runtime C API v1 bindings (verified against 1.20.1 header)
// ============================================================================

typedef _OrtGetApiBaseNative = Pointer<Pointer<Void>> Function();
typedef _OrtGetApiBaseDart = Pointer<Pointer<Void>> Function();

typedef _OrtGetApiNative = Pointer<Pointer<Void>> Function(Uint32);
typedef _OrtGetApiDart = Pointer<Pointer<Void>> Function(int);

typedef _OrtGetVersionStringNative = Pointer<Uint8> Function();
typedef _OrtGetVersionStringDart = Pointer<Uint8> Function();

typedef _GetErrorMessageNative = Pointer<Uint8> Function(Pointer<Void>);
typedef _GetErrorMessageDart = Pointer<Uint8> Function(Pointer<Void>);

typedef _CreateEnvNative =
    Pointer<Void> Function(Int32, Pointer<Uint8>, Pointer<Pointer<Void>>);
typedef _CreateEnvDart =
    Pointer<Void> Function(int, Pointer<Uint8>, Pointer<Pointer<Void>>);

typedef _CreateSessionNative =
    Pointer<Void> Function(
      Pointer<Void>,
      Pointer<Void>,
      Pointer<Void>,
      Pointer<Pointer<Void>>,
    );
typedef _CreateSessionDart =
    Pointer<Void> Function(
      Pointer<Void>,
      Pointer<Void>,
      Pointer<Void>,
      Pointer<Pointer<Void>>,
    );

typedef _RunNative =
    Pointer<Void> Function(
      Pointer<Void>,
      Pointer<Void>,
      Pointer<Pointer<Uint8>>,
      Pointer<Pointer<Void>>,
      Size,
      Pointer<Pointer<Uint8>>,
      Size,
      Pointer<Pointer<Void>>,
    );
typedef _RunDart =
    Pointer<Void> Function(
      Pointer<Void>,
      Pointer<Void>,
      Pointer<Pointer<Uint8>>,
      Pointer<Pointer<Void>>,
      int,
      Pointer<Pointer<Uint8>>,
      int,
      Pointer<Pointer<Void>>,
    );

typedef _CreateSessionOptionsNative =
    Pointer<Void> Function(Pointer<Pointer<Void>>);
typedef _CreateSessionOptionsDart =
    Pointer<Void> Function(Pointer<Pointer<Void>>);

typedef _SetIntOptionNative = Pointer<Void> Function(Pointer<Void>, Int32);
typedef _SetIntOptionDart = Pointer<Void> Function(Pointer<Void>, int);

typedef _SessionGetCountNative =
    Pointer<Void> Function(Pointer<Void>, Pointer<UintPtr>);
typedef _SessionGetCountDart =
    Pointer<Void> Function(Pointer<Void>, Pointer<UintPtr>);

typedef _SessionGetTypeInfoNative =
    Pointer<Void> Function(Pointer<Void>, Size, Pointer<Pointer<Void>>);
typedef _SessionGetTypeInfoDart =
    Pointer<Void> Function(Pointer<Void>, int, Pointer<Pointer<Void>>);

typedef _SessionGetNameNative =
    Pointer<Void> Function(
      Pointer<Void>,
      Size,
      Pointer<Void>,
      Pointer<Pointer<Uint8>>,
    );
typedef _SessionGetNameDart =
    Pointer<Void> Function(
      Pointer<Void>,
      int,
      Pointer<Void>,
      Pointer<Pointer<Uint8>>,
    );

typedef _CreateTensorWithDataNative =
    Pointer<Void> Function(
      Pointer<Void>,
      Pointer<Void>,
      Size,
      Pointer<Int64>,
      Size,
      Int32,
      Pointer<Pointer<Void>>,
    );
typedef _CreateTensorWithDataDart =
    Pointer<Void> Function(
      Pointer<Void>,
      Pointer<Void>,
      int,
      Pointer<Int64>,
      int,
      int,
      Pointer<Pointer<Void>>,
    );

typedef _GetTensorMutableDataNative =
    Pointer<Void> Function(Pointer<Void>, Pointer<Pointer<Void>>);
typedef _GetTensorMutableDataDart =
    Pointer<Void> Function(Pointer<Void>, Pointer<Pointer<Void>>);

typedef _CastTypeInfoNative =
    Pointer<Void> Function(Pointer<Void>, Pointer<Pointer<Void>>);
typedef _CastTypeInfoDart =
    Pointer<Void> Function(Pointer<Void>, Pointer<Pointer<Void>>);

typedef _GetTensorElementTypeNative =
    Pointer<Void> Function(Pointer<Void>, Pointer<Int32>);
typedef _GetTensorElementTypeDart =
    Pointer<Void> Function(Pointer<Void>, Pointer<Int32>);

typedef _GetDimensionsCountNative =
    Pointer<Void> Function(Pointer<Void>, Pointer<UintPtr>);
typedef _GetDimensionsCountDart =
    Pointer<Void> Function(Pointer<Void>, Pointer<UintPtr>);

typedef _GetDimensionsNative =
    Pointer<Void> Function(Pointer<Void>, Pointer<Int64>, Size);
typedef _GetDimensionsDart =
    Pointer<Void> Function(Pointer<Void>, Pointer<Int64>, int);

typedef _GetShapeElementCountNative =
    Pointer<Void> Function(Pointer<Void>, Pointer<UintPtr>);
typedef _GetShapeElementCountDart =
    Pointer<Void> Function(Pointer<Void>, Pointer<UintPtr>);

typedef _GetTensorTypeAndShapeNative =
    Pointer<Void> Function(Pointer<Void>, Pointer<Pointer<Void>>);
typedef _GetTensorTypeAndShapeDart =
    Pointer<Void> Function(Pointer<Void>, Pointer<Pointer<Void>>);

typedef _CreateCpuMemoryInfoNative =
    Pointer<Void> Function(Int32, Int32, Pointer<Pointer<Void>>);
typedef _CreateCpuMemoryInfoDart =
    Pointer<Void> Function(int, int, Pointer<Pointer<Void>>);

typedef _AllocatorFreeNative =
    Pointer<Void> Function(Pointer<Void>, Pointer<Void>);
typedef _AllocatorFreeDart =
    Pointer<Void> Function(Pointer<Void>, Pointer<Void>);

typedef _GetAllocatorNative = Pointer<Void> Function(Pointer<Pointer<Void>>);
typedef _GetAllocatorDart = Pointer<Void> Function(Pointer<Pointer<Void>>);

typedef _ReleaseNative = Void Function(Pointer<Void>);
typedef _ReleaseDart = void Function(Pointer<Void>);

/// Low-level FFI bindings to the official Microsoft ONNX Runtime C API v1.
///
/// All function-pointer table indices below are verified directly against
/// `onnxruntime_c_api.h` from ONNX Runtime v1.20.1 (`ORT_API_VERSION = 20`).
class OrtApiBindings {
  OrtApiBindings._({
    required this.libraryPath,
    required this.versionString,
    required this.apiVersion,
    required this._alloc,
    required this._getErrorMessage,
    required this._createEnv,
    required this._createSession,
    required this._run,
    required this._createSessionOptions,
    required this._setSessionGraphOptimizationLevel,
    required this._setIntraOpNumThreads,
    required this._sessionGetInputCount,
    required this._sessionGetOutputCount,
    required this._sessionGetInputTypeInfo,
    required this._sessionGetInputName,
    required this._sessionGetOutputName,
    required this._createTensorWithDataAsOrtValue,
    required this._getTensorMutableData,
    required this._castTypeInfoToTensorInfo,
    required this._getTensorElementType,
    required this._getDimensionsCount,
    required this._getDimensions,
    required this._getTensorShapeElementCount,
    required this._getTensorTypeAndShape,
    required this._createCpuMemoryInfo,
    required this._allocatorFree,
    required this._getAllocatorWithDefaultOptions,
    required this._releaseEnv,
    required this._releaseStatus,
    required this._releaseMemoryInfo,
    required this._releaseSession,
    required this._releaseValue,
    required this._releaseTypeInfo,
    required this._releaseTensorTypeAndShapeInfo,
    required this._releaseSessionOptions,
  });

  // Verified 0-based indices into `struct OrtApi` (onnxruntime_c_api.h v1.20.1).
  static const int _idxGetErrorMessage = 2;
  static const int _idxCreateEnv = 3;
  static const int _idxCreateSession = 7;
  static const int _idxRun = 9;
  static const int _idxCreateSessionOptions = 10;
  static const int _idxSetSessionGraphOptimizationLevel = 23;
  static const int _idxSetIntraOpNumThreads = 24;
  static const int _idxSessionGetInputCount = 30;
  static const int _idxSessionGetOutputCount = 31;
  static const int _idxSessionGetInputTypeInfo = 33;
  static const int _idxSessionGetInputName = 36;
  static const int _idxSessionGetOutputName = 37;
  static const int _idxCreateTensorWithDataAsOrtValue = 49;
  static const int _idxGetTensorMutableData = 51;
  static const int _idxCastTypeInfoToTensorInfo = 55;
  static const int _idxGetTensorElementType = 60;
  static const int _idxGetDimensionsCount = 61;
  static const int _idxGetDimensions = 62;
  static const int _idxGetTensorShapeElementCount = 64;
  static const int _idxGetTensorTypeAndShape = 65;
  static const int _idxCreateCpuMemoryInfo = 69;
  static const int _idxAllocatorFree = 76;
  static const int _idxGetAllocatorWithDefaultOptions = 78;
  static const int _idxReleaseEnv = 92;
  static const int _idxReleaseStatus = 93;
  static const int _idxReleaseMemoryInfo = 94;
  static const int _idxReleaseSession = 95;
  static const int _idxReleaseValue = 96;
  static const int _idxReleaseTypeInfo = 98;
  static const int _idxReleaseTensorTypeAndShapeInfo = 99;
  static const int _idxReleaseSessionOptions = 100;

  /// Loads ONNX Runtime and resolves the `OrtApi` vtable.
  static OrtApiBindings load({String? explicitLibraryPath}) {
    final (lib, resolvedPath) = DesktopOnnxLibraryLocator.open(
      explicitLibraryPath: explicitLibraryPath,
    );
    final alloc = _NativeAlloc();

    final getApiBase = lib.lookupFunction<_OrtGetApiBaseNative, _OrtGetApiBaseDart>(
      'OrtGetApiBase',
    );
    final basePtr = getApiBase();
    if (basePtr == nullptr) {
      throw const OnnxRuntimeException(
        'OrtGetApiBase() returned null.',
        code: 'ONNX_INIT_FAILED',
      );
    }

    final getApiFn = basePtr[0]
        .cast<NativeFunction<_OrtGetApiNative>>()
        .asFunction<_OrtGetApiDart>();
    final getVersionStringFn = basePtr[1]
        .cast<NativeFunction<_OrtGetVersionStringNative>>()
        .asFunction<_OrtGetVersionStringDart>();

    final versionPtr = getVersionStringFn();
    final versionString = alloc.fromUtf8(versionPtr);

    // Prefer ORT_API_VERSION = 20 (1.20.1), falling back to 17 or 14 for older
    // system libraries. All slots 0..100 are ABI-frozen across v1.1..v1.32+.
    Pointer<Pointer<Void>> api = nullptr;
    var selectedApiVersion = 0;
    for (final v in const [20, 17, 14]) {
      final candidate = getApiFn(v);
      if (candidate != nullptr) {
        api = candidate;
        selectedApiVersion = v;
        break;
      }
    }
    if (api == nullptr) {
      throw OnnxRuntimeException(
        'ONNX Runtime ($versionString) does not support compatible OrtApi v14–v20.',
        code: 'ONNX_API_UNSUPPORTED',
      );
    }

    Pointer<NativeFunction<T>> fnPtr<T extends Function>(int index) {
      final p = api[index];
      if (p == nullptr) {
        throw OnnxRuntimeException(
          'OrtApi vtable entry #$index is null in ONNX Runtime $versionString.',
          code: 'ONNX_API_INCOMPLETE',
        );
      }
      return p.cast<NativeFunction<T>>();
    }

    return OrtApiBindings._(
      libraryPath: resolvedPath,
      versionString: versionString,
      apiVersion: selectedApiVersion,
      alloc: alloc,
      getErrorMessage: fnPtr<_GetErrorMessageNative>(
        _idxGetErrorMessage,
      ).asFunction<_GetErrorMessageDart>(),
      createEnv: fnPtr<_CreateEnvNative>(
        _idxCreateEnv,
      ).asFunction<_CreateEnvDart>(),
      createSession: fnPtr<_CreateSessionNative>(
        _idxCreateSession,
      ).asFunction<_CreateSessionDart>(),
      run: fnPtr<_RunNative>(_idxRun).asFunction<_RunDart>(),
      createSessionOptions: fnPtr<_CreateSessionOptionsNative>(
        _idxCreateSessionOptions,
      ).asFunction<_CreateSessionOptionsDart>(),
      setSessionGraphOptimizationLevel: fnPtr<_SetIntOptionNative>(
        _idxSetSessionGraphOptimizationLevel,
      ).asFunction<_SetIntOptionDart>(),
      setIntraOpNumThreads: fnPtr<_SetIntOptionNative>(
        _idxSetIntraOpNumThreads,
      ).asFunction<_SetIntOptionDart>(),
      sessionGetInputCount: fnPtr<_SessionGetCountNative>(
        _idxSessionGetInputCount,
      ).asFunction<_SessionGetCountDart>(),
      sessionGetOutputCount: fnPtr<_SessionGetCountNative>(
        _idxSessionGetOutputCount,
      ).asFunction<_SessionGetCountDart>(),
      sessionGetInputTypeInfo: fnPtr<_SessionGetTypeInfoNative>(
        _idxSessionGetInputTypeInfo,
      ).asFunction<_SessionGetTypeInfoDart>(),
      sessionGetInputName: fnPtr<_SessionGetNameNative>(
        _idxSessionGetInputName,
      ).asFunction<_SessionGetNameDart>(),
      sessionGetOutputName: fnPtr<_SessionGetNameNative>(
        _idxSessionGetOutputName,
      ).asFunction<_SessionGetNameDart>(),
      createTensorWithDataAsOrtValue: fnPtr<_CreateTensorWithDataNative>(
        _idxCreateTensorWithDataAsOrtValue,
      ).asFunction<_CreateTensorWithDataDart>(),
      getTensorMutableData: fnPtr<_GetTensorMutableDataNative>(
        _idxGetTensorMutableData,
      ).asFunction<_GetTensorMutableDataDart>(),
      castTypeInfoToTensorInfo: fnPtr<_CastTypeInfoNative>(
        _idxCastTypeInfoToTensorInfo,
      ).asFunction<_CastTypeInfoDart>(),
      getTensorElementType: fnPtr<_GetTensorElementTypeNative>(
        _idxGetTensorElementType,
      ).asFunction<_GetTensorElementTypeDart>(),
      getDimensionsCount: fnPtr<_GetDimensionsCountNative>(
        _idxGetDimensionsCount,
      ).asFunction<_GetDimensionsCountDart>(),
      getDimensions: fnPtr<_GetDimensionsNative>(
        _idxGetDimensions,
      ).asFunction<_GetDimensionsDart>(),
      getTensorShapeElementCount: fnPtr<_GetShapeElementCountNative>(
        _idxGetTensorShapeElementCount,
      ).asFunction<_GetShapeElementCountDart>(),
      getTensorTypeAndShape: fnPtr<_GetTensorTypeAndShapeNative>(
        _idxGetTensorTypeAndShape,
      ).asFunction<_GetTensorTypeAndShapeDart>(),
      createCpuMemoryInfo: fnPtr<_CreateCpuMemoryInfoNative>(
        _idxCreateCpuMemoryInfo,
      ).asFunction<_CreateCpuMemoryInfoDart>(),
      allocatorFree: fnPtr<_AllocatorFreeNative>(
        _idxAllocatorFree,
      ).asFunction<_AllocatorFreeDart>(),
      getAllocatorWithDefaultOptions: fnPtr<_GetAllocatorNative>(
        _idxGetAllocatorWithDefaultOptions,
      ).asFunction<_GetAllocatorDart>(),
      releaseEnv: fnPtr<_ReleaseNative>(
        _idxReleaseEnv,
      ).asFunction<_ReleaseDart>(),
      releaseStatus: fnPtr<_ReleaseNative>(
        _idxReleaseStatus,
      ).asFunction<_ReleaseDart>(),
      releaseMemoryInfo: fnPtr<_ReleaseNative>(
        _idxReleaseMemoryInfo,
      ).asFunction<_ReleaseDart>(),
      releaseSession: fnPtr<_ReleaseNative>(
        _idxReleaseSession,
      ).asFunction<_ReleaseDart>(),
      releaseValue: fnPtr<_ReleaseNative>(
        _idxReleaseValue,
      ).asFunction<_ReleaseDart>(),
      releaseTypeInfo: fnPtr<_ReleaseNative>(
        _idxReleaseTypeInfo,
      ).asFunction<_ReleaseDart>(),
      releaseTensorTypeAndShapeInfo: fnPtr<_ReleaseNative>(
        _idxReleaseTensorTypeAndShapeInfo,
      ).asFunction<_ReleaseDart>(),
      releaseSessionOptions: fnPtr<_ReleaseNative>(
        _idxReleaseSessionOptions,
      ).asFunction<_ReleaseDart>(),
    );
  }

  final String libraryPath;
  final String versionString;
  final int apiVersion;
  final _NativeAlloc _alloc;

  final _GetErrorMessageDart _getErrorMessage;
  final _CreateEnvDart _createEnv;
  final _CreateSessionDart _createSession;
  final _RunDart _run;
  final _CreateSessionOptionsDart _createSessionOptions;
  final _SetIntOptionDart _setSessionGraphOptimizationLevel;
  final _SetIntOptionDart _setIntraOpNumThreads;
  final _SessionGetCountDart _sessionGetInputCount;
  final _SessionGetCountDart _sessionGetOutputCount;
  final _SessionGetTypeInfoDart _sessionGetInputTypeInfo;
  final _SessionGetNameDart _sessionGetInputName;
  final _SessionGetNameDart _sessionGetOutputName;
  final _CreateTensorWithDataDart _createTensorWithDataAsOrtValue;
  final _GetTensorMutableDataDart _getTensorMutableData;
  final _CastTypeInfoDart _castTypeInfoToTensorInfo;
  final _GetTensorElementTypeDart _getTensorElementType;
  final _GetDimensionsCountDart _getDimensionsCount;
  final _GetDimensionsDart _getDimensions;
  final _GetShapeElementCountDart _getTensorShapeElementCount;
  final _GetTensorTypeAndShapeDart _getTensorTypeAndShape;
  final _CreateCpuMemoryInfoDart _createCpuMemoryInfo;
  final _AllocatorFreeDart _allocatorFree;
  final _GetAllocatorDart _getAllocatorWithDefaultOptions;
  final _ReleaseDart _releaseEnv;
  final _ReleaseDart _releaseStatus;
  final _ReleaseDart _releaseMemoryInfo;
  final _ReleaseDart _releaseSession;
  final _ReleaseDart _releaseValue;
  final _ReleaseDart _releaseTypeInfo;
  final _ReleaseDart _releaseTensorTypeAndShapeInfo;
  final _ReleaseDart _releaseSessionOptions;

  /// Throws [OnnxRuntimeException] and frees [status] when non-null.
  void checkStatus(Pointer<Void> status, {String context = 'ONNX Runtime'}) {
    if (status == nullptr) return;
    String msg;
    try {
      msg = _alloc.fromUtf8(_getErrorMessage(status));
    } finally {
      _releaseStatus(status);
    }
    throw OnnxRuntimeException(
      '$context: ${msg.isEmpty ? 'unknown error' : msg}',
    );
  }
}

class _TensorMeta {
  const _TensorMeta({
    required this.name,
    required this.elementType,
    required this.shape,
  });

  final String name;
  final int elementType;
  final List<int> shape;
}

class _NativeTensorHandle {
  const _NativeTensorHandle({
    required this.value,
    required this.backingBuffer,
  });

  final Pointer<Void> value;
  final Pointer<Void> backingBuffer;
}

/// Stateful native ONNX Runtime session engine (designed to live inside a
/// dedicated background worker isolate or direct test harness).
class DesktopOnnxRuntime {
  DesktopOnnxRuntime({this.explicitLibraryPath});

  final String? explicitLibraryPath;

  OrtApiBindings? _api;
  Pointer<Void> _env = nullptr;
  Pointer<Void> _cpuMemInfo = nullptr;
  Pointer<Void> _allocator = nullptr;

  String? _cachedModelPath;
  Pointer<Void> _cachedSession = nullptr;
  List<_TensorMeta> _cachedInputs = const [];
  List<String> _cachedOutputs = const [];

  bool get isInitialized => _api != null && _env != nullptr;

  String? get versionString => _api?.versionString;

  String? get loadedModelPath => _cachedModelPath;

  /// Initializes the native ONNX Runtime library and creates an [OrtEnv].
  void initialize() {
    if (_api != null && _env != nullptr) return;
    final api = OrtApiBindings.load(explicitLibraryPath: explicitLibraryPath);
    final alloc = api._alloc;

    final logId = alloc.toUtf8('e305');
    final envOut = alloc.allocate<Pointer<Void>>(sizeOf<Pointer<Void>>());
    final memOut = alloc.allocate<Pointer<Void>>(sizeOf<Pointer<Void>>());
    final allocatorOut = alloc.allocate<Pointer<Void>>(sizeOf<Pointer<Void>>());
    try {
      api.checkStatus(
        api._createEnv(OrtLoggingLevel.warning, logId, envOut),
        context: 'CreateEnv',
      );
      api.checkStatus(
        api._createCpuMemoryInfo(
          OrtMemoryConstants.arenaAllocator,
          OrtMemoryConstants.memTypeDefault,
          memOut,
        ),
        context: 'CreateCpuMemoryInfo',
      );
      api.checkStatus(
        api._getAllocatorWithDefaultOptions(allocatorOut),
        context: 'GetAllocatorWithDefaultOptions',
      );
      _api = api;
      _env = envOut.value;
      _cpuMemInfo = memOut.value;
      _allocator = allocatorOut.value;
    } catch (_) {
      if (memOut.value != nullptr) api._releaseMemoryInfo(memOut.value);
      if (envOut.value != nullptr) api._releaseEnv(envOut.value);
      rethrow;
    } finally {
      alloc.free(logId);
      alloc.free(envOut);
      alloc.free(memOut);
      alloc.free(allocatorOut);
    }
  }

  /// Releases the cached [OrtSession], keeping [OrtEnv] alive for future runs.
  void unloadModel() {
    final api = _api;
    if (api != null && _cachedSession != nullptr) {
      api._releaseSession(_cachedSession);
    }
    _cachedSession = nullptr;
    _cachedModelPath = null;
    _cachedInputs = const [];
    _cachedOutputs = const [];
  }

  /// Releases all native ONNX Runtime resources (session, memory info, env).
  void dispose() {
    unloadModel();
    final api = _api;
    if (api != null) {
      if (_cpuMemInfo != nullptr) {
        api._releaseMemoryInfo(_cpuMemInfo);
        _cpuMemInfo = nullptr;
      }
      if (_env != nullptr) {
        api._releaseEnv(_env);
        _env = nullptr;
      }
    }
    _allocator = nullptr;
    _api = null;
  }

  /// Runs inference on already-decoded RGBA8888 image pixels.
  NativeOnnxOutput runTaggerOnRgba({
    required String modelPath,
    required Uint8List rgba,
    required int imageWidth,
    required int imageHeight,
    required OnnxPreprocessConfig preprocess,
    required double threshold,
    required int maxTags,
    int alwaysIncludeCount = 6,
  }) {
    initialize();
    _ensureSession(modelPath);

    final api = _api!;
    final alloc = api._alloc;
    final inputs = _cachedInputs;
    if (inputs.isEmpty) {
      throw const OnnxRuntimeException(
        'ONNX model exposes no input tensor.',
        code: 'ONNX_INVALID_MODEL',
      );
    }

    final primary = _selectPrimaryInput(inputs);
    final rawShape = primary.shape.isNotEmpty
        ? primary.shape
        : const [1, 448, 448, 3];
    final patchSpec = OnnxImageProcessor.detectPatchInputSpec(rawShape);

    final bool isNchw;
    final int targetWidth;
    final int targetHeight;
    if (patchSpec != null) {
      isNchw = false;
      targetWidth = patchSpec.imageSize;
      targetHeight = patchSpec.imageSize;
    } else {
      isNchw = OnnxImageProcessor.resolveIsNchw(preprocess.layout, rawShape);
      final modelH = rawShape.length == 4
          ? (isNchw ? rawShape[2] : rawShape[1])
          : 0;
      final modelW = rawShape.length == 4
          ? (isNchw ? rawShape[3] : rawShape[2])
          : 0;
      targetHeight = modelH > 0
          ? modelH
          : (preprocess.inputSize > 0 ? preprocess.inputSize : 448);
      targetWidth = modelW > 0
          ? modelW
          : (preprocess.inputSize > 0 ? preprocess.inputSize : 448);
    }

    final resizedRgba = OnnxImageProcessor.letterboxResizeRgba(
      rgba: rgba,
      srcWidth: imageWidth,
      srcHeight: imageHeight,
      targetWidth: targetWidth,
      targetHeight: targetHeight,
      padColor: preprocess.padColor,
    );

    final isBgr = preprocess.colorOrder.trim().toUpperCase() == 'BGR';
    final List<int> tensorShape;
    final Float32List floatData;
    if (patchSpec != null) {
      tensorShape = [1, patchSpec.numPatches, patchSpec.patchDim];
      floatData = OnnxImageProcessor.buildPatchInputFloatList(
        rgba: resizedRgba,
        gridSize: patchSpec.gridSize,
        patchSize: patchSpec.patchSize,
        isBgr: isBgr,
        normalization: preprocess.normalization,
        mean: preprocess.mean,
        std: preprocess.std,
      );
    } else {
      tensorShape = isNchw
          ? [1, 3, targetHeight, targetWidth]
          : [1, targetHeight, targetWidth, 3];
      floatData = OnnxImageProcessor.buildInputFloatList(
        rgba: resizedRgba,
        width: targetWidth,
        height: targetHeight,
        isNchw: isNchw,
        isBgr: isBgr,
        normalization: preprocess.normalization,
        mean: preprocess.mean,
        std: preprocess.std,
      );
    }

    final preferredOutput = _cachedOutputs.contains('refined_predictions')
        ? 'refined_predictions'
        : (_cachedOutputs.isNotEmpty ? _cachedOutputs.first : null);
    if (preferredOutput == null) {
      throw const OnnxRuntimeException(
        'ONNX model exposes no output tensor.',
        code: 'ONNX_INVALID_MODEL',
      );
    }

    final inputHandles = <(String name, _NativeTensorHandle handle)>[];
    final inputNamePtrs = <Pointer<Uint8>>[];
    Pointer<Pointer<Uint8>> inputNamesArray = nullptr;
    Pointer<Pointer<Void>> inputValuesArray = nullptr;
    Pointer<Uint8> outputNamePtr = nullptr;
    Pointer<Pointer<Uint8>> outputNamesArray = nullptr;
    Pointer<Pointer<Void>> outputValuesArray = nullptr;

    try {
      inputHandles.add((
        primary.name,
        _createFloatOrHalfTensor(
          values: floatData,
          shape: tensorShape,
          targetElementType: primary.elementType,
        ),
      ));

      for (final meta in inputs) {
        if (meta.name == primary.name) continue;
        inputHandles.add((
          meta.name,
          _createSecondaryMaskTensor(
            meta: meta,
            numPatches: patchSpec?.numPatches,
          ),
        ));
      }

      final inputCount = inputHandles.length;
      inputNamesArray = alloc.allocate<Pointer<Uint8>>(
        inputCount * sizeOf<Pointer<Uint8>>(),
      );
      inputValuesArray = alloc.allocate<Pointer<Void>>(
        inputCount * sizeOf<Pointer<Void>>(),
      );
      for (var i = 0; i < inputCount; i++) {
        final namePtr = alloc.toUtf8(inputHandles[i].$1);
        inputNamePtrs.add(namePtr);
        inputNamesArray[i] = namePtr;
        inputValuesArray[i] = inputHandles[i].$2.value;
      }

      outputNamePtr = alloc.toUtf8(preferredOutput);
      outputNamesArray = alloc.allocate<Pointer<Uint8>>(
        sizeOf<Pointer<Uint8>>(),
      );
      outputNamesArray[0] = outputNamePtr;

      outputValuesArray = alloc.allocate<Pointer<Void>>(
        sizeOf<Pointer<Void>>(),
      );
      outputValuesArray[0] = nullptr;

      api.checkStatus(
        api._run(
          _cachedSession,
          nullptr,
          inputNamesArray,
          inputValuesArray,
          inputCount,
          outputNamesArray,
          1,
          outputValuesArray,
        ),
        context: 'Run',
      );

      final outputValue = outputValuesArray[0];
      if (outputValue == nullptr) {
        throw const OnnxRuntimeException(
          'ONNX model returned a null output tensor.',
          code: 'ONNX_EMPTY',
        );
      }

      final rawScores = _extractOutputScores(outputValue);
      return OnnxImageProcessor.postprocessScores(
        rawScores,
        forceSigmoid: preprocess.applySigmoid,
        threshold: threshold,
        maxTags: maxTags,
        alwaysIncludeCount: alwaysIncludeCount,
      );
    } finally {
      if (outputValuesArray != nullptr && outputValuesArray[0] != nullptr) {
        api._releaseValue(outputValuesArray[0]);
      }
      alloc.free(outputValuesArray);
      alloc.free(outputNamesArray);
      alloc.free(outputNamePtr);
      alloc.free(inputValuesArray);
      alloc.free(inputNamesArray);
      for (final ptr in inputNamePtrs) {
        alloc.free(ptr);
      }
      for (final entry in inputHandles) {
        if (entry.$2.value != nullptr) {
          api._releaseValue(entry.$2.value);
        }
        alloc.free(entry.$2.backingBuffer);
      }
    }
  }

  void _ensureSession(String modelPath) {
    final file = File(modelPath);
    if (!file.existsSync()) {
      throw OnnxRuntimeException(
        'ONNX model file not found at "$modelPath".',
        code: 'MODEL_NOT_FOUND',
      );
    }
    final canonicalPath = file.resolveSymbolicLinksSync();
    if (_cachedSession != nullptr && _cachedModelPath == canonicalPath) {
      return;
    }

    unloadModel();
    final api = _api!;
    final alloc = api._alloc;

    final optionsOut = alloc.allocate<Pointer<Void>>(sizeOf<Pointer<Void>>());
    final sessionOut = alloc.allocate<Pointer<Void>>(sizeOf<Pointer<Void>>());
    final pathPtr = alloc.toOrtPath(canonicalPath);
    try {
      api.checkStatus(
        api._createSessionOptions(optionsOut),
        context: 'CreateSessionOptions',
      );
      final options = optionsOut.value;
      final threads = Platform.numberOfProcessors.clamp(2, 8);
      api.checkStatus(
        api._setIntraOpNumThreads(options, threads),
        context: 'SetIntraOpNumThreads',
      );
      api.checkStatus(
        api._setSessionGraphOptimizationLevel(
          options,
          OrtGraphOptimizationLevel.enableAll,
        ),
        context: 'SetSessionGraphOptimizationLevel',
      );
      api.checkStatus(
        api._createSession(_env, pathPtr, options, sessionOut),
        context: 'CreateSession',
      );

      _cachedSession = sessionOut.value;
      _cachedModelPath = canonicalPath;
      _cachedInputs = _inspectInputs(_cachedSession);
      _cachedOutputs = _inspectOutputNames(_cachedSession);
    } catch (_) {
      if (sessionOut.value != nullptr) {
        api._releaseSession(sessionOut.value);
      }
      _cachedSession = nullptr;
      _cachedModelPath = null;
      _cachedInputs = const [];
      _cachedOutputs = const [];
      rethrow;
    } finally {
      if (optionsOut.value != nullptr) {
        api._releaseSessionOptions(optionsOut.value);
      }
      alloc.free(pathPtr);
      alloc.free(optionsOut);
      alloc.free(sessionOut);
    }
  }

  List<_TensorMeta> _inspectInputs(Pointer<Void> session) {
    final api = _api!;
    final alloc = api._alloc;
    final countOut = alloc.allocate<UintPtr>(sizeOf<UintPtr>());
    try {
      api.checkStatus(
        api._sessionGetInputCount(session, countOut),
        context: 'SessionGetInputCount',
      );
      final count = countOut.value;
      final result = <_TensorMeta>[];
      for (var i = 0; i < count; i++) {
        final name = _readSessionName(session, i, isInput: true);
        final (elemType, shape) = _readInputTensorTypeAndShape(session, i);
        result.add(_TensorMeta(name: name, elementType: elemType, shape: shape));
      }
      return result;
    } finally {
      alloc.free(countOut);
    }
  }

  List<String> _inspectOutputNames(Pointer<Void> session) {
    final api = _api!;
    final alloc = api._alloc;
    final countOut = alloc.allocate<UintPtr>(sizeOf<UintPtr>());
    try {
      api.checkStatus(
        api._sessionGetOutputCount(session, countOut),
        context: 'SessionGetOutputCount',
      );
      final count = countOut.value;
      return [
        for (var i = 0; i < count; i++)
          _readSessionName(session, i, isInput: false),
      ];
    } finally {
      alloc.free(countOut);
    }
  }

  String _readSessionName(
    Pointer<Void> session,
    int index, {
    required bool isInput,
  }) {
    final api = _api!;
    final alloc = api._alloc;
    final nameOut = alloc.allocate<Pointer<Uint8>>(sizeOf<Pointer<Uint8>>());
    try {
      final status = isInput
          ? api._sessionGetInputName(session, index, _allocator, nameOut)
          : api._sessionGetOutputName(session, index, _allocator, nameOut);
      api.checkStatus(
        status,
        context: isInput ? 'SessionGetInputName' : 'SessionGetOutputName',
      );
      final ptr = nameOut.value;
      final value = alloc.fromUtf8(ptr);
      if (ptr != nullptr) {
        api.checkStatus(
          api._allocatorFree(_allocator, ptr.cast()),
          context: 'AllocatorFree',
        );
      }
      return value;
    } finally {
      alloc.free(nameOut);
    }
  }

  (int elementType, List<int> shape) _readInputTensorTypeAndShape(
    Pointer<Void> session,
    int index,
  ) {
    final api = _api!;
    final alloc = api._alloc;
    final typeInfoOut = alloc.allocate<Pointer<Void>>(sizeOf<Pointer<Void>>());
    final tensorInfoOut = alloc.allocate<Pointer<Void>>(sizeOf<Pointer<Void>>());
    final elemTypeOut = alloc.allocate<Int32>(sizeOf<Int32>());
    final dimsCountOut = alloc.allocate<UintPtr>(sizeOf<UintPtr>());
    Pointer<Int64> dimsBuf = nullptr;
    try {
      api.checkStatus(
        api._sessionGetInputTypeInfo(session, index, typeInfoOut),
        context: 'SessionGetInputTypeInfo',
      );
      api.checkStatus(
        api._castTypeInfoToTensorInfo(typeInfoOut.value, tensorInfoOut),
        context: 'CastTypeInfoToTensorInfo',
      );
      final tensorInfo = tensorInfoOut.value;
      if (tensorInfo == nullptr) {
        return (OrtElementType.float32, const <int>[]);
      }
      api.checkStatus(
        api._getTensorElementType(tensorInfo, elemTypeOut),
        context: 'GetTensorElementType',
      );
      api.checkStatus(
        api._getDimensionsCount(tensorInfo, dimsCountOut),
        context: 'GetDimensionsCount',
      );
      final rank = dimsCountOut.value;
      final shape = <int>[];
      if (rank > 0) {
        dimsBuf = alloc.allocate<Int64>(rank * sizeOf<Int64>());
        api.checkStatus(
          api._getDimensions(tensorInfo, dimsBuf, rank),
          context: 'GetDimensions',
        );
        for (var d = 0; d < rank; d++) {
          shape.add(dimsBuf[d]);
        }
      }
      return (elemTypeOut.value, shape);
    } finally {
      alloc.free(dimsBuf);
      alloc.free(dimsCountOut);
      alloc.free(elemTypeOut);
      alloc.free(tensorInfoOut);
      // Note: tensorInfo from CastTypeInfoToTensorInfo is owned by typeInfo;
      // only release typeInfo.
      if (typeInfoOut.value != nullptr) {
        api._releaseTypeInfo(typeInfoOut.value);
      }
      alloc.free(typeInfoOut);
    }
  }

  _TensorMeta _selectPrimaryInput(List<_TensorMeta> inputs) {
    for (final meta in inputs) {
      final isFloat =
          meta.elementType == OrtElementType.float32 ||
          meta.elementType == OrtElementType.float16 ||
          meta.elementType == OrtElementType.bfloat16 ||
          meta.elementType == OrtElementType.double64;
      if (isFloat && (meta.shape.length == 4 || meta.shape.length == 3)) {
        return meta;
      }
    }
    return inputs.first;
  }

  _NativeTensorHandle _createFloatOrHalfTensor({
    required Float32List values,
    required List<int> shape,
    required int targetElementType,
  }) {
    final api = _api!;
    final alloc = api._alloc;
    final Pointer<Void> dataPtr;
    final int byteLength;
    final int ortType;

    if (targetElementType == OrtElementType.float16) {
      final halfs = OnnxImageProcessor.float32ListToFloat16(values);
      byteLength = halfs.length * 2;
      final buf = alloc.allocate<Uint16>(byteLength);
      buf.asTypedList(halfs.length).setAll(0, halfs);
      dataPtr = buf.cast();
      ortType = OrtElementType.float16;
    } else {
      byteLength = values.length * 4;
      final buf = alloc.allocate<Float>(byteLength);
      buf.asTypedList(values.length).setAll(0, values);
      dataPtr = buf.cast();
      ortType = OrtElementType.float32;
    }

    return _wrapTensorBuffer(
      dataPtr: dataPtr,
      byteLength: byteLength,
      shape: shape,
      elementType: ortType,
    );
  }

  _NativeTensorHandle _createSecondaryMaskTensor({
    required _TensorMeta meta,
    required int? numPatches,
  }) {
    final lower = meta.name.toLowerCase();
    final isMask =
        lower == 'valid' || lower.contains('mask') || lower.contains('valid');
    if (!isMask) {
      throw OnnxRuntimeException(
        'Unsupported secondary ONNX input "${meta.name}" (type ${meta.elementType}, shape ${meta.shape}).',
      );
    }

    final resolvedShape = meta.shape.isNotEmpty
        ? [
            for (var idx = 0; idx < meta.shape.length; idx++)
              if (meta.shape[idx] > 0)
                meta.shape[idx]
              else if (idx == 0)
                1
              else if (idx == 1 && numPatches != null)
                numPatches
              else
                1,
          ]
        : (numPatches != null ? [1, numPatches] : [1]);

    var total = 1;
    for (final d in resolvedShape) {
      total *= math.max(1, d);
    }

    final alloc = _api!._alloc;
    final elemType = meta.elementType == OrtElementType.undefined
        ? OrtElementType.boolean
        : meta.elementType;

    switch (elemType) {
      case OrtElementType.boolean:
      case OrtElementType.uint8:
      case OrtElementType.int8:
        final buf = alloc.allocate<Uint8>(total);
        buf.asTypedList(total).fillRange(0, total, 1);
        return _wrapTensorBuffer(
          dataPtr: buf.cast(),
          byteLength: total,
          shape: resolvedShape,
          elementType: elemType,
        );
      case OrtElementType.int64:
        final byteLen = total * 8;
        final buf = alloc.allocate<Int64>(byteLen);
        buf.asTypedList(total).fillRange(0, total, 1);
        return _wrapTensorBuffer(
          dataPtr: buf.cast(),
          byteLength: byteLen,
          shape: resolvedShape,
          elementType: elemType,
        );
      case OrtElementType.int32:
        final byteLen = total * 4;
        final buf = alloc.allocate<Int32>(byteLen);
        buf.asTypedList(total).fillRange(0, total, 1);
        return _wrapTensorBuffer(
          dataPtr: buf.cast(),
          byteLength: byteLen,
          shape: resolvedShape,
          elementType: elemType,
        );
      case OrtElementType.float32:
        final byteLen = total * 4;
        final buf = alloc.allocate<Float>(byteLen);
        buf.asTypedList(total).fillRange(0, total, 1.0);
        return _wrapTensorBuffer(
          dataPtr: buf.cast(),
          byteLength: byteLen,
          shape: resolvedShape,
          elementType: elemType,
        );
      default:
        throw OnnxRuntimeException(
          'Unsupported mask tensor element type $elemType for ONNX input "${meta.name}".',
        );
    }
  }

  _NativeTensorHandle _wrapTensorBuffer({
    required Pointer<Void> dataPtr,
    required int byteLength,
    required List<int> shape,
    required int elementType,
  }) {
    final api = _api!;
    final alloc = api._alloc;
    final shapePtr = alloc.allocate<Int64>(shape.length * sizeOf<Int64>());
    final valOut = alloc.allocate<Pointer<Void>>(sizeOf<Pointer<Void>>());
    try {
      for (var i = 0; i < shape.length; i++) {
        shapePtr[i] = shape[i];
      }
      api.checkStatus(
        api._createTensorWithDataAsOrtValue(
          _cpuMemInfo,
          dataPtr,
          byteLength,
          shapePtr,
          shape.length,
          elementType,
          valOut,
        ),
        context: 'CreateTensorWithDataAsOrtValue',
      );
      return _NativeTensorHandle(value: valOut.value, backingBuffer: dataPtr);
    } catch (_) {
      if (valOut.value != nullptr) {
        api._releaseValue(valOut.value);
      }
      alloc.free(dataPtr);
      rethrow;
    } finally {
      alloc.free(shapePtr);
      alloc.free(valOut);
    }
  }

  List<double> _extractOutputScores(Pointer<Void> outputValue) {
    final api = _api!;
    final alloc = api._alloc;
    final shapeInfoOut = alloc.allocate<Pointer<Void>>(sizeOf<Pointer<Void>>());
    final elemTypeOut = alloc.allocate<Int32>(sizeOf<Int32>());
    final elemCountOut = alloc.allocate<UintPtr>(sizeOf<UintPtr>());
    final dataOut = alloc.allocate<Pointer<Void>>(sizeOf<Pointer<Void>>());
    try {
      api.checkStatus(
        api._getTensorTypeAndShape(outputValue, shapeInfoOut),
        context: 'GetTensorTypeAndShape',
      );
      final shapeInfo = shapeInfoOut.value;
      api.checkStatus(
        api._getTensorElementType(shapeInfo, elemTypeOut),
        context: 'GetTensorElementType',
      );
      api.checkStatus(
        api._getTensorShapeElementCount(shapeInfo, elemCountOut),
        context: 'GetTensorShapeElementCount',
      );
      api.checkStatus(
        api._getTensorMutableData(outputValue, dataOut),
        context: 'GetTensorMutableData',
      );

      final count = elemCountOut.value;
      final elemType = elemTypeOut.value;
      final rawPtr = dataOut.value;
      if (count == 0 || rawPtr == nullptr) {
        return const <double>[];
      }

      switch (elemType) {
        case OrtElementType.float32:
          final view = rawPtr.cast<Float>().asTypedList(count);
          return List<double>.generate(count, (i) => view[i], growable: false);
        case OrtElementType.float16:
          final view = rawPtr.cast<Uint16>().asTypedList(count);
          return List<double>.generate(
            count,
            (i) => OnnxImageProcessor.float16ToFloat32(view[i]),
            growable: false,
          );
        case OrtElementType.bfloat16:
          final view = rawPtr.cast<Uint16>().asTypedList(count);
          return List<double>.generate(
            count,
            (i) => OnnxImageProcessor.bfloat16ToFloat32(view[i]),
            growable: false,
          );
        case OrtElementType.double64:
          final view = rawPtr.cast<Double>().asTypedList(count);
          return List<double>.generate(count, (i) => view[i], growable: false);
        default:
          throw OnnxRuntimeException(
            'Unsupported ONNX output tensor element type: $elemType.',
          );
      }
    } finally {
      if (shapeInfoOut.value != nullptr) {
        api._releaseTensorTypeAndShapeInfo(shapeInfoOut.value);
      }
      alloc.free(shapeInfoOut);
      alloc.free(elemTypeOut);
      alloc.free(elemCountOut);
      alloc.free(dataOut);
    }
  }
}

// ============================================================================
// Persistent Background Isolate Worker (keeps OrtSession warm off UI thread)
// ============================================================================

/// Manages a lazily-spawned background [Isolate] that owns a [DesktopOnnxRuntime]
/// so model loading and neural-network inference never block Flutter UI frames.
class DesktopOnnxWorker {
  DesktopOnnxWorker({this.explicitLibraryPath});

  final String? explicitLibraryPath;

  Isolate? _isolate;
  SendPort? _workerPort;
  Future<SendPort>? _starting;
  bool? _cachedAvailability;

  /// Returns `true` if ONNX Runtime can be loaded and initialized on this machine.
  Future<bool> isAvailable() async {
    final cached = _cachedAvailability;
    if (cached != null) return cached;
    try {
      final res = await _sendCommand({'cmd': 'probe'});
      final ok = res['ok'] == true;
      _cachedAvailability = ok;
      return ok;
    } catch (_) {
      _cachedAvailability = false;
      return false;
    }
  }

  /// Runs ONNX inference on decoded RGBA8888 pixels in the background isolate.
  Future<NativeOnnxOutput> runTagger({
    required String modelPath,
    required Uint8List rgbaBytes,
    required int imageWidth,
    required int imageHeight,
    required OnnxPreprocessConfig preprocess,
    required double threshold,
    required int maxTags,
    int alwaysIncludeCount = 6,
  }) async {
    final res = await _sendCommand({
      'cmd': 'run',
      'modelPath': modelPath,
      'rgba': TransferableTypedData.fromList([rgbaBytes]),
      'imageWidth': imageWidth,
      'imageHeight': imageHeight,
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
      'alwaysIncludeCount': alwaysIncludeCount,
    });

    if (res['ok'] != true) {
      throw OnnxRuntimeException(
        (res['error'] as String?) ?? 'Local ONNX model inference failed.',
        code: (res['code'] as String?) ?? 'ONNX_ERROR',
      );
    }

    List<(int, double)> decodePairs(Object? raw) {
      if (raw is! List) return const [];
      final out = <(int, double)>[];
      for (final item in raw) {
        if (item is List && item.length == 2) {
          out.add(((item[0] as num).toInt(), (item[1] as num).toDouble()));
        }
      }
      return out;
    }

    return NativeOnnxOutput(
      matches: decodePairs(res['matches']),
      headScores: decodePairs(res['headScores']),
      totalLabels: (res['totalLabels'] as num?)?.toInt() ?? 0,
    );
  }

  /// Releases any cached ONNX model session in the background isolate.
  Future<void> unloadModel() async {
    if (_workerPort == null && _starting == null) return;
    try {
      await _sendCommand({'cmd': 'unload'});
    } catch (_) {
      // Non-fatal cleanup.
    }
  }

  /// Shuts down the background isolate and releases all native ONNX resources.
  Future<void> dispose() async {
    final port = _workerPort;
    if (port != null) {
      try {
        await _sendCommand({'cmd': 'dispose'});
      } catch (_) {}
    }
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _workerPort = null;
    _starting = null;
  }

  Future<SendPort> _ensureWorker() {
    final existing = _workerPort;
    if (existing != null) return Future.value(existing);
    final inflight = _starting;
    if (inflight != null) return inflight;

    final completer = Completer<SendPort>();
    _starting = completer.future;

    () async {
      final readyPort = ReceivePort();
      try {
        final iso = await Isolate.spawn(
          _onnxWorkerEntryPoint,
          (readyPort.sendPort, explicitLibraryPath),
          debugName: 'e305-desktop-onnx',
        );
        final workerSendPort = await readyPort.first as SendPort;
        _isolate = iso;
        _workerPort = workerSendPort;
        completer.complete(workerSendPort);
      } catch (e, st) {
        _starting = null;
        completer.completeError(e, st);
      } finally {
        readyPort.close();
      }
    }();

    return completer.future;
  }

  Future<Map<String, Object?>> _sendCommand(
    Map<String, Object?> payload,
  ) async {
    final port = await _ensureWorker();
    final replyPort = ReceivePort();
    try {
      port.send({...payload, 'reply': replyPort.sendPort});
      final response = await replyPort.first;
      if (response is Map<String, Object?>) return response;
      if (response is Map) {
        return response.map((k, v) => MapEntry(k.toString(), v));
      }
      return const {'ok': false, 'error': 'Unexpected ONNX worker response.'};
    } finally {
      replyPort.close();
    }
  }
}

void _onnxWorkerEntryPoint((SendPort, String?) init) {
  final (hostPort, explicitLibraryPath) = init;
  final inbox = ReceivePort();
  hostPort.send(inbox.sendPort);

  final runtime = DesktopOnnxRuntime(explicitLibraryPath: explicitLibraryPath);

  inbox.listen((dynamic rawMsg) {
    if (rawMsg is! Map) return;
    final reply = rawMsg['reply'] as SendPort?;
    final cmd = rawMsg['cmd'] as String?;

    void respond(Map<String, Object?> data) {
      reply?.send(data);
    }

    try {
      switch (cmd) {
        case 'probe':
          runtime.initialize();
          respond({'ok': true, 'version': runtime.versionString});
        case 'unload':
          runtime.unloadModel();
          respond({'ok': true});
        case 'dispose':
          runtime.dispose();
          respond({'ok': true});
          inbox.close();
        case 'run':
          final transferable = rawMsg['rgba'] as TransferableTypedData;
          final rgba = transferable.materialize().asUint8List();
          final preprocess = OnnxPreprocessConfig(
            inputSize: (rawMsg['inputSize'] as num?)?.toInt() ?? 448,
            layout: (rawMsg['layout'] as String?) ?? 'auto',
            colorOrder: (rawMsg['colorOrder'] as String?) ?? 'BGR',
            normalization: (rawMsg['normalization'] as String?) ?? 'range_0_255',
            mean: (rawMsg['mean'] as List?)
                ?.map((e) => (e as num).toDouble())
                .toList(),
            std: (rawMsg['std'] as List?)
                ?.map((e) => (e as num).toDouble())
                .toList(),
            padColor: (rawMsg['padColor'] as String?) ?? 'white',
            applySigmoid: (rawMsg['applySigmoid'] as bool?) ?? false,
          );

          final output = runtime.runTaggerOnRgba(
            modelPath: rawMsg['modelPath'] as String,
            rgba: rgba,
            imageWidth: (rawMsg['imageWidth'] as num).toInt(),
            imageHeight: (rawMsg['imageHeight'] as num).toInt(),
            preprocess: preprocess,
            threshold: (rawMsg['threshold'] as num).toDouble(),
            maxTags: (rawMsg['maxTags'] as num).toInt(),
            alwaysIncludeCount:
                (rawMsg['alwaysIncludeCount'] as num?)?.toInt() ?? 6,
          );

          respond({
            'ok': true,
            'matches': [
              for (final (idx, score) in output.matches) [idx, score],
            ],
            'headScores': [
              for (final (idx, score) in output.headScores) [idx, score],
            ],
            'totalLabels': output.totalLabels,
          });
        default:
          respond({'ok': false, 'error': 'Unknown ONNX worker command: $cmd'});
      }
    } on OnnxRuntimeException catch (e) {
      respond({'ok': false, 'code': e.code, 'error': e.message});
    } catch (e) {
      respond({'ok': false, 'code': 'ONNX_ERROR', 'error': e.toString()});
    }
  });
}
