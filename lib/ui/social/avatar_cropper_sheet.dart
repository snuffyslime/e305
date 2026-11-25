import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/social/user_profile_api.dart';
import '../widgets/cached_post_image.dart';
import '../widgets/expressive_ui.dart';

/// Pixel-exact result returned by [showAvatarCropperSheet] when saved.
@immutable
class AvatarCropResult {
  const AvatarCropResult({
    required this.postId,
    required this.cropX,
    required this.cropY,
    required this.cropW,
  });

  final int postId;
  final int cropX;
  final int cropY;
  final int cropW;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is AvatarCropResult &&
            other.postId == postId &&
            other.cropX == cropX &&
            other.cropY == cropY &&
            other.cropW == cropW);
  }

  @override
  int get hashCode => Object.hash(postId, cropX, cropY, cropW);

  @override
  String toString() =>
      'AvatarCropResult(postId: $postId, x: $cropX, y: $cropY, w: $cropW)';
}

/// Pure mathematical state for a square crop box in original image pixels.
@immutable
class AvatarCropGeometry {
  const AvatarCropGeometry({
    required this.imageWidth,
    required this.imageHeight,
    required this.cropX,
    required this.cropY,
    required this.cropW,
  });

  /// Creates a centered full-size square crop for an image of
  /// [imageWidth] × [imageHeight] pixels.
  factory AvatarCropGeometry.centered({
    required int imageWidth,
    required int imageHeight,
  }) {
    final safeW = imageWidth > 0 ? imageWidth : 1000;
    final safeH = imageHeight > 0 ? imageHeight : 1000;
    final maxSide = math.min(safeW, safeH).toDouble();
    final x = (safeW - maxSide) / 2.0;
    final y = (safeH - maxSide) / 2.0;
    return AvatarCropGeometry(
      imageWidth: safeW,
      imageHeight: safeH,
      cropX: x,
      cropY: y,
      cropW: maxSide,
    );
  }

  final int imageWidth;
  final int imageHeight;
  final double cropX;
  final double cropY;
  final double cropW;

  double get maxSide => math.min(imageWidth, imageHeight).toDouble();

  double get minSide {
    final upper = maxSide;
    final candidate = math.max(64.0, upper * 0.2);
    return math.min(upper, candidate);
  }

  /// Maximum zoom ratio (`maxSide / minSide`), always >= 1.0.
  double get maxZoom => minSide > 0 ? math.max(1.0, maxSide / minSide) : 1.0;

  /// Current zoom ratio (`1.0` = largest possible square).
  double get zoom =>
      cropW > 0 ? (maxSide / cropW).clamp(1.0, maxZoom).toDouble() : 1.0;

  /// Translates the crop box by `(dxImagePx, dyImagePx)` in original image
  /// coordinates, clamping strictly inside image bounds.
  AvatarCropGeometry translatedBy(double dxImagePx, double dyImagePx) {
    final maxX = math.max(0.0, imageWidth - cropW);
    final maxY = math.max(0.0, imageHeight - cropW);
    return AvatarCropGeometry(
      imageWidth: imageWidth,
      imageHeight: imageHeight,
      cropX: (cropX + dxImagePx).clamp(0.0, maxX).toDouble(),
      cropY: (cropY + dyImagePx).clamp(0.0, maxY).toDouble(),
      cropW: cropW,
    );
  }

  /// Adjusts crop square size from a [newZoom] factor while keeping the crop
  /// center anchored (clamped to image boundaries).
  AvatarCropGeometry withZoom(double newZoom) {
    final clampedZoom = newZoom.clamp(1.0, maxZoom).toDouble();
    final nextW = (maxSide / clampedZoom).clamp(minSide, maxSide).toDouble();
    final centerX = cropX + cropW / 2.0;
    final centerY = cropY + cropW / 2.0;
    final maxX = math.max(0.0, imageWidth - nextW);
    final maxY = math.max(0.0, imageHeight - nextW);
    return AvatarCropGeometry(
      imageWidth: imageWidth,
      imageHeight: imageHeight,
      cropX: (centerX - nextW / 2.0).clamp(0.0, maxX).toDouble(),
      cropY: (centerY - nextW / 2.0).clamp(0.0, maxY).toDouble(),
      cropW: nextW,
    );
  }

  /// Rounds and clamps the floating-point crop box to exact integer pixels
  /// accepted by `PATCH /maintenance/user/avatar.json`.
  ({int cropX, int cropY, int cropW}) toPixelCrop() {
    final maxIntSide = math.max(1, math.min(imageWidth, imageHeight));
    final w = cropW.round().clamp(1, maxIntSide).toInt();
    final x = cropX.round().clamp(0, math.max(0, imageWidth - w)).toInt();
    final y = cropY.round().clamp(0, math.max(0, imageHeight - w)).toInt();
    return (cropX: x, cropY: y, cropW: w);
  }
}

/// Opens a Material 3 Expressive visual square avatar cropper bottom sheet.
///
/// Computes exact `(cropX, cropY, cropW)` in original image pixels, sets
/// `user[avatar_id]` via `PATCH /users/{idOrName}.json` (unless disabled),
/// and submits the crop via `PATCH /maintenance/user/avatar.json`.
Future<AvatarCropResult?> showAvatarCropperSheet({
  required BuildContext context,
  required SiteAccount account,
  required E621ApiClient apiClient,
  required int postId,
  required String imageUrl,
  required int imageWidth,
  required int imageHeight,
  int? userId,
  String? userIdOrName,
  bool updateAvatarPostId = true,
}) {
  return showAdaptiveModalSheet<AvatarCropResult>(
    context: context,
    builder: (sheetContext) {
      return _AvatarCropperSheet(
        account: account,
        apiClient: apiClient,
        postId: postId,
        imageUrl: imageUrl,
        imageWidth: imageWidth,
        imageHeight: imageHeight,
        userId: userId,
        userIdOrName: userIdOrName,
        updateAvatarPostId: updateAvatarPostId,
      );
    },
  );
}

class _AvatarCropperSheet extends StatefulWidget {
  const _AvatarCropperSheet({
    required this.account,
    required this.apiClient,
    required this.postId,
    required this.imageUrl,
    required this.imageWidth,
    required this.imageHeight,
    required this.userId,
    required this.userIdOrName,
    required this.updateAvatarPostId,
  });

  final SiteAccount account;
  final E621ApiClient apiClient;
  final int postId;
  final String imageUrl;
  final int imageWidth;
  final int imageHeight;
  final int? userId;
  final String? userIdOrName;
  final bool updateAvatarPostId;

  @override
  State<_AvatarCropperSheet> createState() => _AvatarCropperSheetState();
}

class _AvatarCropperSheetState extends State<_AvatarCropperSheet> {
  late AvatarCropGeometry _geometry;
  double _gestureStartZoom = 1.0;
  bool _isSaving = false;
  String? _error;

  UserProfileApi get _api => UserProfileApi(widget.apiClient);

  @override
  void initState() {
    super.initState();
    _geometry = AvatarCropGeometry.centered(
      imageWidth: widget.imageWidth,
      imageHeight: widget.imageHeight,
    );
  }

  String _resolveUserTarget() {
    if (widget.userId != null && widget.userId! > 0) {
      return '${widget.userId}';
    }
    final explicit = widget.userIdOrName?.trim() ?? '';
    if (explicit.isNotEmpty) return explicit;
    return widget.account.username?.trim() ?? '';
  }

  void _resetCrop() {
    setState(() {
      _geometry = AvatarCropGeometry.centered(
        imageWidth: widget.imageWidth,
        imageHeight: widget.imageHeight,
      );
      _error = null;
    });
  }

  Future<void> _saveCrop() async {
    if (_isSaving) return;
    setState(() {
      _isSaving = true;
      _error = null;
    });

    final pixels = _geometry.toPixelCrop();
    try {
      if (widget.updateAvatarPostId) {
        final target = _resolveUserTarget();
        if (target.isEmpty) {
          throw const ApiException(
            'Sign in before setting or cropping your avatar.',
          );
        }
        await _api.updateAvatarPostId(
          account: widget.account,
          idOrName: target,
          postId: widget.postId,
        );
      }
      await _api.cropAvatar(
        account: widget.account,
        cropX: pixels.cropX,
        cropY: pixels.cropY,
        cropW: pixels.cropW,
      );
      if (!mounted) return;
      Navigator.of(context).pop(
        AvatarCropResult(
          postId: widget.postId,
          cropX: pixels.cropX,
          cropY: pixels.cropY,
          cropW: pixels.cropW,
        ),
      );
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _isSaving = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
        _isSaving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final pixels = _geometry.toPixelCrop();
    final canZoom = _geometry.maxZoom > 1.01;
    final aspectRatio = _geometry.imageWidth / _geometry.imageHeight;
    final canvasHeight = math.min(
      260.0,
      math.max(160.0, MediaQuery.sizeOf(context).height * 0.36),
    );
    final handleColor = theme.brightness == Brightness.dark
        ? colors.onSurface
        : colors.surface;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        key: const ValueKey('avatar_cropper_sheet'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExpressiveHeaderBar(
            icon: Icons.crop_rounded,
            title: 'Crop Avatar',
            subtitle:
                'Post #${widget.postId} • ${_geometry.imageWidth} × ${_geometry.imageHeight} px',
            padding: EdgeInsets.zero,
            trailing: [
              TextButton.icon(
                key: const ValueKey('avatar_cropper_reset_button'),
                onPressed: _isSaving ? null : _resetCrop,
                icon: const Icon(Icons.restart_alt_rounded, size: 18),
                label: const Text('Reset'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // Interactive crop canvas
          Container(
            height: canvasHeight,
            decoration: BoxDecoration(
              color: colors.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(20),
            ),
            clipBehavior: Clip.antiAlias,
            child: Center(
              child: AspectRatio(
                aspectRatio: aspectRatio,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final renderedWidth = constraints.maxWidth;
                    final scale = renderedWidth / _geometry.imageWidth;
                    return GestureDetector(
                      key: const ValueKey('avatar_cropper_canvas'),
                      onScaleStart: (_) {
                        _gestureStartZoom = _geometry.zoom;
                      },
                      onScaleUpdate: (details) {
                        if (_isSaving || scale <= 0) return;
                        setState(() {
                          var next = _geometry;
                          if ((details.scale - 1.0).abs() > 0.01 && canZoom) {
                            next = next.withZoom(
                              _gestureStartZoom * details.scale,
                            );
                          }
                          if (details.focalPointDelta != Offset.zero) {
                            next = next.translatedBy(
                              details.focalPointDelta.dx / scale,
                              details.focalPointDelta.dy / scale,
                            );
                          }
                          _geometry = next;
                        });
                      },
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          CachedPostImage(
                            url: widget.imageUrl,
                            fit: BoxFit.fill,
                            errorBuilder: (_, _, _) => ColoredBox(
                              color: colors.surfaceContainerHigh,
                              child: Center(
                                child: Icon(
                                  Icons.image_outlined,
                                  size: 40,
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                          CustomPaint(
                            painter: _AvatarCropOverlayPainter(
                              cropRect: Rect.fromLTWH(
                                _geometry.cropX * scale,
                                _geometry.cropY * scale,
                                _geometry.cropW * scale,
                                _geometry.cropW * scale,
                              ),
                              borderColor: colors.primary,
                              guideColor: colors.onPrimary.withValues(
                                alpha: 0.7,
                              ),
                              scrimColor: colors.scrim.withValues(alpha: 0.56),
                              handleColor: handleColor,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          // Live circular preview + exact pixel readouts
          Card(
            elevation: 0,
            margin: EdgeInsets.zero,
            color: colors.surfaceContainerLow,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: amoledHairlineBorderSide(context),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  _LiveAvatarPreview(
                    imageUrl: widget.imageUrl,
                    geometry: _geometry,
                    diameter: 68,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Live avatar preview',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Drag the square to pan, or adjust zoom below.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            AppStatusPill(
                              label: 'X ${pixels.cropX}',
                              tone: AppStatusTone.neutral,
                            ),
                            AppStatusPill(
                              label: 'Y ${pixels.cropY}',
                              tone: AppStatusTone.neutral,
                            ),
                            AppStatusPill(
                              label: '${pixels.cropW} × ${pixels.cropW} px',
                              tone: AppStatusTone.neutral,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          // Zoom / crop size slider
          Row(
            children: [
              Icon(
                Icons.zoom_out_rounded,
                size: 20,
                color: colors.onSurfaceVariant,
              ),
              Expanded(
                child: Slider(
                  key: const ValueKey('avatar_cropper_zoom_slider'),
                  value: _geometry.zoom.clamp(1.0, _geometry.maxZoom),
                  min: 1.0,
                  max: canZoom ? _geometry.maxZoom : 1.01,
                  onChanged: (_isSaving || !canZoom)
                      ? null
                      : (value) {
                          setState(() {
                            _geometry = _geometry.withZoom(value);
                          });
                        },
                ),
              ),
              Icon(
                Icons.zoom_in_rounded,
                size: 20,
                color: colors.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 44),
                child: Text(
                  '${_geometry.zoom.toStringAsFixed(1)}×',
                  textAlign: TextAlign.end,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            ExpressiveBannerCard(
              message: _error!,
              tone: ExpressiveBannerTone.error,
            ),
          ],
          const SizedBox(height: 16),
          OverflowBar(
            alignment: MainAxisAlignment.end,
            spacing: 8,
            overflowSpacing: 8,
            overflowAlignment: OverflowBarAlignment.end,
            children: [
              OutlinedButton(
                onPressed: _isSaving ? null : () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton.icon(
                key: const ValueKey('avatar_cropper_save_button'),
                onPressed: _isSaving ? null : _saveCrop,
                icon: _isSaving
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: colors.onPrimary,
                        ),
                      )
                    : const Icon(Icons.check_rounded, size: 18),
                label: Text(_isSaving ? 'Saving…' : 'Save avatar'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LiveAvatarPreview extends StatelessWidget {
  const _LiveAvatarPreview({
    required this.imageUrl,
    required this.geometry,
    required this.diameter,
  });

  final String imageUrl;
  final AvatarCropGeometry geometry;
  final double diameter;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final previewScale = geometry.cropW > 0 ? diameter / geometry.cropW : 1.0;

    return Container(
      key: const ValueKey('avatar_cropper_live_preview'),
      width: diameter,
      height: diameter,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: colors.primary, width: 2),
        color: colors.surfaceContainerHighest,
      ),
      clipBehavior: Clip.antiAlias,
      child: ClipOval(
        child: Stack(
          clipBehavior: Clip.hardEdge,
          children: [
            Positioned(
              left: -geometry.cropX * previewScale,
              top: -geometry.cropY * previewScale,
              width: geometry.imageWidth * previewScale,
              height: geometry.imageHeight * previewScale,
              child: CachedPostImage(
                url: imageUrl,
                fit: BoxFit.fill,
                errorBuilder: (_, _, _) => ColoredBox(
                  color: colors.primaryContainer,
                  child: Icon(
                    Icons.person_rounded,
                    color: colors.onPrimaryContainer,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AvatarCropOverlayPainter extends CustomPainter {
  const _AvatarCropOverlayPainter({
    required this.cropRect,
    required this.borderColor,
    required this.guideColor,
    required this.scrimColor,
    required this.handleColor,
  });

  final Rect cropRect;
  final Color borderColor;
  final Color guideColor;
  final Color scrimColor;
  final Color handleColor;

  @override
  void paint(Canvas canvas, Size size) {
    final fullRect = Offset.zero & size;
    final clampedCrop = cropRect.intersect(fullRect);

    // Darken region outside the square crop box.
    final scrimPath = Path.combine(
      PathOperation.difference,
      Path()..addRect(fullRect),
      Path()..addRect(clampedCrop),
    );
    canvas.drawPath(scrimPath, Paint()..color = scrimColor);

    // Subtle circular preview guide inside the square.
    final circlePaint = Paint()
      ..color = guideColor.withValues(alpha: 0.45)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    canvas.drawOval(clampedCrop, circlePaint);

    // Rule-of-thirds lines.
    final gridPaint = Paint()
      ..color = guideColor.withValues(alpha: 0.25)
      ..strokeWidth = 1.0;
    final thirdW = clampedCrop.width / 3;
    final thirdH = clampedCrop.height / 3;
    for (var i = 1; i <= 2; i++) {
      canvas.drawLine(
        Offset(clampedCrop.left + thirdW * i, clampedCrop.top),
        Offset(clampedCrop.left + thirdW * i, clampedCrop.bottom),
        gridPaint,
      );
      canvas.drawLine(
        Offset(clampedCrop.left, clampedCrop.top + thirdH * i),
        Offset(clampedCrop.right, clampedCrop.top + thirdH * i),
        gridPaint,
      );
    }

    // Crisp square border.
    final borderPaint = Paint()
      ..color = borderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2;
    canvas.drawRect(clampedCrop, borderPaint);

    // Corner handles.
    final handleLen = math.min(18.0, clampedCrop.width * 0.22);
    final handlePaint = Paint()
      ..color = handleColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2
      ..strokeCap = StrokeCap.round;

    final corners = [
      (
        clampedCrop.topLeft,
        Offset(handleLen, 0),
        Offset(0, handleLen),
      ),
      (
        clampedCrop.topRight,
        Offset(-handleLen, 0),
        Offset(0, handleLen),
      ),
      (
        clampedCrop.bottomLeft,
        Offset(handleLen, 0),
        Offset(0, -handleLen),
      ),
      (
        clampedCrop.bottomRight,
        Offset(-handleLen, 0),
        Offset(0, -handleLen),
      ),
    ];
    for (final (corner, dx, dy) in corners) {
      canvas.drawLine(corner, corner + dx, handlePaint);
      canvas.drawLine(corner, corner + dy, handlePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _AvatarCropOverlayPainter oldDelegate) {
    return oldDelegate.cropRect != cropRect ||
        oldDelegate.borderColor != borderColor ||
        oldDelegate.guideColor != guideColor ||
        oldDelegate.scrimColor != scrimColor ||
        oldDelegate.handleColor != handleColor;
  }
}
