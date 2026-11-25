import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/api/e621_api_client.dart';
import '../../data/cache/image_cache_service.dart';
import '../../data/settings/app_settings.dart';

/// Computes a memory-safe quantized pixel decode width for grid tiles so an
/// entire page of `sample` / `full` images can stay pre-decoded inside
/// Flutter's in-memory [ImageCache] at crisp native DPI without OOM.
///
/// Returns `null` for [ImageResolution.preview] because preview thumbnails are
/// already small (`<= 256px`) and keeping them unresized guarantees exact
/// [ImageProvider] key sharing with the post viewer's instant placeholder.
int? computeGridDecodeWidth({
  required ImageResolution resolution,
  required double viewportWidth,
  required int columns,
  required double devicePixelRatio,
}) {
  if (resolution == ImageResolution.preview) return null;
  if (viewportWidth <= 0 || columns <= 0 || devicePixelRatio <= 0) return null;
  final tileWidthPx = (viewportWidth / columns) * devicePixelRatio;
  final clamped = tileWidthPx.clamp(256.0, 1440.0);
  return (clamped / 64.0).ceil() * 64;
}

/// [ImageProvider] backed by [ImageCacheService] (persistent LRU disk cache +
/// in-flight request deduplication) and Flutter's in-memory [ImageCache].
///
/// Using the same [CachedPostImageProvider] key across the main search grid
/// and the post viewer guarantees that identical URLs reuse the already-decoded
/// in-memory frame without triggering a second load, and previously viewed
/// images reload straight from disk across searches and restarts.
@immutable
class CachedPostImageProvider extends ImageProvider<CachedPostImageProvider> {
  CachedPostImageProvider(
    this.url, {
    ImageCacheService? cacheService,
    Map<String, String>? headers,
    this.scale = 1.0,
  }) : cacheService = cacheService ?? ImageCacheService.instance,
       headers = headers ?? const {'User-Agent': E621ApiClient.userAgent};

  final String url;
  final ImageCacheService cacheService;
  final Map<String, String> headers;
  final double scale;

  @override
  Future<CachedPostImageProvider> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture<CachedPostImageProvider>(this);
  }

  @override
  ImageStreamCompleter loadImage(
    CachedPostImageProvider key,
    ImageDecoderCallback decode,
  ) {
    final chunkEvents = StreamController<ImageChunkEvent>();
    return MultiFrameImageStreamCompleter(
      codec: _loadAsync(key, chunkEvents, decode),
      chunkEvents: chunkEvents.stream,
      scale: key.scale,
      debugLabel: key.url,
      informationCollector: () => <DiagnosticsNode>[
        DiagnosticsProperty<ImageProvider>('Image provider', this),
        DiagnosticsProperty<String>('URL', key.url),
      ],
    );
  }

  Future<ui.Codec> _loadAsync(
    CachedPostImageProvider key,
    StreamController<ImageChunkEvent> chunkEvents,
    ImageDecoderCallback decode,
  ) async {
    try {
      final bytes = await key.cacheService.getImageBytes(
        key.url,
        headers: key.headers,
        onProgress: (received, total) {
          if (!chunkEvents.isClosed) {
            chunkEvents.add(
              ImageChunkEvent(
                cumulativeBytesLoaded: received,
                expectedTotalBytes: total > 0 ? total : null,
              ),
            );
          }
        },
      );
      if (bytes.isEmpty) {
        PaintingBinding.instance.imageCache.evict(key);
        throw StateError('Image data at ${key.url} was empty');
      }
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      return await decode(buffer);
    } catch (error) {
      scheduleMicrotask(() {
        PaintingBinding.instance.imageCache.evict(key);
      });
      rethrow;
    } finally {
      if (!chunkEvents.isClosed) {
        await chunkEvents.close();
      }
    }
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CachedPostImageProvider &&
        other.url == url &&
        other.scale == scale &&
        identical(other.cacheService, cacheService);
  }

  @override
  int get hashCode => Object.hash(url, scale, identityHashCode(cacheService));

  @override
  String toString() =>
      '${objectRuntimeType(this, 'CachedPostImageProvider')}("$url", scale: $scale)';
}

/// Renders a network post image via [CachedPostImageProvider] with optional
/// progressive upgrade from an already-cached [placeholderUrl] (for example,
/// showing the main grid's cached preview/sample image immediately while the
/// higher-resolution post viewer image loads).
class CachedPostImage extends StatelessWidget {
  const CachedPostImage({
    super.key,
    required this.url,
    this.placeholderUrl,
    this.fit = BoxFit.contain,
    this.alignment = Alignment.center,
    this.showProgressIndicator = false,
    this.cacheService,
    this.cacheWidth,
    this.errorBuilder,
  });

  /// Builds the exact [ImageProvider] used by [CachedPostImage] so
  /// `precacheImage` and grid tiles share identical [ImageCache] keys.
  static ImageProvider providerFor(
    String url, {
    ImageCacheService? cacheService,
    int? cacheWidth,
  }) {
    final base = CachedPostImageProvider(url, cacheService: cacheService);
    if (cacheWidth != null && cacheWidth > 0) {
      return ResizeImage(base, width: cacheWidth, allowUpscaling: false);
    }
    return base;
  }

  final String url;
  final String? placeholderUrl;
  final BoxFit fit;
  final AlignmentGeometry alignment;
  final bool showProgressIndicator;
  final ImageCacheService? cacheService;
  final int? cacheWidth;
  final ImageErrorWidgetBuilder? errorBuilder;

  @override
  Widget build(BuildContext context) {
    final effectivePlaceholder =
        (placeholderUrl != null &&
            placeholderUrl!.isNotEmpty &&
            placeholderUrl != url)
        ? placeholderUrl
        : null;

    return Image(
      image: providerFor(
        url,
        cacheService: cacheService,
        cacheWidth: cacheWidth,
      ),
      fit: fit,
      alignment: alignment,
      gaplessPlayback: true,
      frameBuilder: effectivePlaceholder == null && !showProgressIndicator
          ? null
          : (context, child, frame, wasSynchronouslyLoaded) {
              if (wasSynchronouslyLoaded || frame != null) {
                return child;
              }
              return _PlaceholderLayer(
                placeholderUrl: effectivePlaceholder,
                fit: fit,
                alignment: alignment,
                cacheService: cacheService,
                showProgressBar: showProgressIndicator,
                progress: null,
              );
            },
      loadingBuilder: !showProgressIndicator && effectivePlaceholder == null
          ? null
          : (context, child, loadingProgress) {
              if (loadingProgress == null) return child;
              final progress = loadingProgress.expectedTotalBytes != null &&
                      loadingProgress.expectedTotalBytes! > 0
                  ? (loadingProgress.cumulativeBytesLoaded /
                            loadingProgress.expectedTotalBytes!)
                        .clamp(0.0, 1.0)
                  : null;
              return _PlaceholderLayer(
                placeholderUrl: effectivePlaceholder,
                fit: fit,
                alignment: alignment,
                cacheService: cacheService,
                showProgressBar: showProgressIndicator,
                progress: progress,
              );
            },
      errorBuilder: errorBuilder,
    );
  }
}

class _PlaceholderLayer extends StatelessWidget {
  const _PlaceholderLayer({
    required this.placeholderUrl,
    required this.fit,
    required this.alignment,
    required this.cacheService,
    required this.showProgressBar,
    required this.progress,
  });

  final String? placeholderUrl;
  final BoxFit fit;
  final AlignmentGeometry alignment;
  final ImageCacheService? cacheService;
  final bool showProgressBar;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      alignment: Alignment.center,
      children: [
        if (placeholderUrl != null)
          Image(
            key: const ValueKey('cached_post_image_placeholder'),
            image: CachedPostImageProvider(
              placeholderUrl!,
              cacheService: cacheService,
            ),
            fit: fit,
            alignment: alignment,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        if (showProgressBar)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: LinearProgressIndicator(
              key: const ValueKey('cached_post_image_progress_bar'),
              minHeight: 3,
              value: progress,
            ),
          ),
      ],
    );
  }
}
