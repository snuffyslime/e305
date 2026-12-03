import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/cache/image_cache_service.dart';
import '../../data/notes/post_notes_api.dart';
import '../../data/posts/post_detail.dart';
import '../../data/posts/post_summary.dart';
import '../../data/settings/app_settings.dart';
import '../widgets/cached_post_image.dart';
import 'fullscreen_image_viewer.dart';
import 'pinch_zoom_surface.dart';
import 'post_notes_overlay.dart';
import 'post_video_player.dart';
import 'swipe_to_dismiss.dart';

/// Computes a memory-safe DPI-aware pixel decode width for inline Post Viewer
/// still images so `PostMediaView` and adjacent preloading share identical
/// `ImageCache` keys without allocating oversized GPU textures.
///
/// When [zoomed] is `false` (default inline viewing & swipe preloading), caps
/// decode width to the viewport's physical pixel width (`720`–`1600` px) so
/// Android avoids decoding oversized multi-megapixel bitmaps mid-swipe while
/// staying 1:1 native-sharp at 1.0× zoom. When [zoomed] is `true`, allows up
/// to `2560` px for crisp inline pinch-zoom.
///
/// Returns `null` for animated GIFs (`fileExt == 'gif'`) so Flutter preserves
/// multi-frame animation, and when dimensions/DPI are unavailable. Fullscreen
/// viewing intentionally remains uncapped for razor-sharp 5× pinch-zoom.
int? computeViewerDecodeWidth({
  required String fileExt,
  required int naturalWidth,
  required Size viewportSize,
  required double devicePixelRatio,
  bool zoomed = true,
}) {
  if (fileExt.trim().toLowerCase() == 'gif') return null;
  if (viewportSize.isEmpty || devicePixelRatio <= 0) return null;
  final int target;
  if (zoomed) {
    final maxSide = math.max(viewportSize.width, viewportSize.height);
    target = (maxSide * devicePixelRatio * 1.5).round().clamp(1440, 2560);
  } else {
    target = (viewportSize.width * devicePixelRatio).round().clamp(720, 1600);
  }
  if (naturalWidth > 0) {
    return math.min(naturalWidth, target);
  }
  return target;
}

/// Displays the post's image/GIF, inline YouTube-style video player, or
/// Flash/unavailable fallback card with minimize-to-dismiss gestures and
/// optional interactive on-image notes overlay.
class PostMediaView extends StatefulWidget {
  const PostMediaView({
    super.key,
    required this.summary,
    required this.detail,
    required this.resolution,
    this.gridResolution = ImageResolution.preview,
    required this.isActive,
    required this.canStartMinimizeDismiss,
    required this.onMinimizeDismiss,
    required this.onDownload,
    required this.onOpenInBrowser,
    this.onDoubleTap,
    this.onZoomChanged,
    this.onScrollSwitchPost,
    this.onOpenFullscreen,
    this.videoPlayerBuilder,
    this.videoResumePosition,
    this.fillHeight = false,
    this.bottomOverlayClearance = 0.0,
    this.autoRotateWidescreenVideos = false,
    this.autoRotateWidescreenImages = false,
    this.videoLongPressSpeed = AppSettings.defaultVideoLongPressSpeed,
    this.heroTag,
    this.notes = const [],
    this.showNotes = false,
    this.comicReadingMode = false,
    this.isEditingNotes = false,
    this.selectedNoteId,
    this.onSelectNote,
    this.onNoteMovedOrResized,
    this.onNotesChanged,
    this.onToggleShowNotes,
    this.onToggleComicReadingMode,
    this.onEditNoteRequested,
    this.account,
    this.apiClient,
    this.onOpenPost,
    this.onOpenPool,
    this.onOpenTagSearch,
    this.onOpenWiki,
    this.onOpenUrl,
  });

  final PostSummary summary;
  final PostDetail? detail;
  final ImageResolution resolution;
  final ImageResolution gridResolution;
  final bool isActive;
  final bool Function() canStartMinimizeDismiss;
  final VoidCallback onMinimizeDismiss;
  final VoidCallback onDownload;
  final VoidCallback onOpenInBrowser;
  final VoidCallback? onDoubleTap;
  final ValueChanged<bool>? onZoomChanged;
  final ValueChanged<int>? onScrollSwitchPost;
  final void Function({required bool autoRotateIfWidescreen})? onOpenFullscreen;
  final PostVideoPlayerBuilder? videoPlayerBuilder;
  final PostVideoResumePosition? videoResumePosition;
  final bool fillHeight;
  final double bottomOverlayClearance;
  final bool autoRotateWidescreenVideos;
  final bool autoRotateWidescreenImages;
  final double videoLongPressSpeed;
  final Object? heroTag;

  // Interactive post notes overlay parameters (optional, backward-compatible).
  final List<PostNoteItem> notes;
  final bool showNotes;
  final bool comicReadingMode;
  final bool isEditingNotes;
  final int? selectedNoteId;
  final ValueChanged<PostNoteItem?>? onSelectNote;
  final void Function(PostNoteItem note, int x, int y, int width, int height)?
  onNoteMovedOrResized;
  final ValueChanged<List<PostNoteItem>>? onNotesChanged;
  final ValueChanged<bool>? onToggleShowNotes;
  final ValueChanged<bool>? onToggleComicReadingMode;
  final ValueChanged<PostNoteItem>? onEditNoteRequested;
  final SiteAccount? account;
  final E621ApiClient? apiClient;
  final void Function(int postId)? onOpenPost;
  final void Function(int poolId)? onOpenPool;
  final void Function(String query)? onOpenTagSearch;
  final void Function(String title)? onOpenWiki;
  final Future<bool> Function(Uri uri)? onOpenUrl;

  @override
  State<PostMediaView> createState() => _PostMediaViewState();
}

class _PostMediaViewState extends State<PostMediaView> {
  final GlobalKey _videoPlayerKey = GlobalKey();
  final PinchZoomController _imageZoomController = PinchZoomController(
    minScale: 1.0,
    maxScale: 5.0,
  );
  bool _isImageZoomInteracting = false;
  bool _isImageScaleZoomed = false;
  bool _isVideoZoomed = false;
  bool _lastReportedZoom = false;
  late bool _showNotes;
  late bool _comicReadingMode;

  bool get _isMediaZoomed =>
      _imageZoomController.isZoomed ||
      _isImageZoomInteracting ||
      _isVideoZoomed;

  @override
  void initState() {
    super.initState();
    _showNotes = widget.showNotes;
    _comicReadingMode = widget.comicReadingMode;
    _isImageScaleZoomed = _imageZoomController.isZoomed;
    _imageZoomController.addListener(_onImageZoomControllerChanged);
  }

  void _onImageZoomControllerChanged() {
    final zoomed = _imageZoomController.isZoomed;
    if (zoomed != _isImageScaleZoomed && mounted) {
      setState(() => _isImageScaleZoomed = zoomed);
    }
  }

  @override
  void didUpdateWidget(covariant PostMediaView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.summary.id != widget.summary.id ||
        (oldWidget.isActive && !widget.isActive)) {
      final wasInteracting = _isImageZoomInteracting;
      final needsScaleReset =
          _imageZoomController.isZoomed || _imageZoomController.scale != 1.0;
      if (wasInteracting) {
        _isImageZoomInteracting = false;
      }
      _isVideoZoomed = false;
      if (needsScaleReset || wasInteracting || _lastReportedZoom) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (_imageZoomController.isZoomed ||
              _imageZoomController.scale != 1.0) {
            _imageZoomController.reset();
          }
          if (!widget.isActive || oldWidget.summary.id != widget.summary.id) {
            _reportZoomChanged(false);
          } else if (wasInteracting && !_isImageZoomInteracting) {
            _reportZoomChanged(false);
          }
        });
      }
    }
    if (oldWidget.showNotes != widget.showNotes) {
      _showNotes = widget.showNotes;
    }
    if (oldWidget.comicReadingMode != widget.comicReadingMode) {
      _comicReadingMode = widget.comicReadingMode;
    }
  }

  @override
  void dispose() {
    _imageZoomController.removeListener(_onImageZoomControllerChanged);
    _imageZoomController.dispose();
    super.dispose();
  }

  void _reportZoomChanged(bool interacting) {
    if (_lastReportedZoom == interacting) return;
    _lastReportedZoom = interacting;
    widget.onZoomChanged?.call(interacting);
  }

  void _handleImageZoomInteraction(bool interacting) {
    if (!mounted) return;
    if (_isImageZoomInteracting != interacting) {
      setState(() => _isImageZoomInteracting = interacting);
    }
    _reportZoomChanged(interacting);
  }

  void _handleVideoZoomChanged(bool zoomed) {
    if (!mounted) return;
    _isVideoZoomed = zoomed;
    _reportZoomChanged(zoomed);
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    handleMediaScrollSwitchSignal(
      event,
      enabled: widget.onScrollSwitchPost != null,
      isZoomed: _isMediaZoomed,
      onSwitchDelta: (delta) => widget.onScrollSwitchPost?.call(delta),
    );
  }

  void _toggleShowNotes() {
    final next = !_showNotes;
    setState(() => _showNotes = next);
    widget.onToggleShowNotes?.call(next);
  }

  @override
  Widget build(BuildContext context) {
    final content = RepaintBoundary(
      key: ValueKey('post_media_repaint_boundary_${widget.summary.id}'),
      child: _buildMediaContent(context),
    );
    if (widget.onScrollSwitchPost == null) {
      return content;
    }
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerSignal: _handlePointerSignal,
      child: content,
    );
  }

  Widget _buildMediaContent(BuildContext context) {
    final isSwf = widget.detail?.isSwf ?? widget.summary.isSwf;
    final isVideo = widget.detail?.isVideo ?? widget.summary.isVideo;

    if (isSwf) {
      return _buildFallbackCard(
        context,
        icon: Icons.extension_outlined,
        title: 'Flash (.swf) post',
        subtitle:
            'Flash animations cannot play inline. Download the file or open this post in your browser.',
      );
    }

    if (isVideo) {
      final videoUrl =
          widget.detail?.preferredVideoUrl(widget.resolution) ??
          widget.summary.viewerUrlFor(widget.resolution);
      if (videoUrl == null) {
        return _buildFallbackCard(
          context,
          icon: Icons.videocam_off_outlined,
          title: 'Video unavailable',
          subtitle: 'This post does not have a playable video file URL.',
        );
      }

      final config = PostVideoPlayerConfig(
        url: videoUrl,
        resumePosition: widget.videoResumePosition,
        posterUrl:
            widget.summary.thumbnailUrlFor(widget.gridResolution) ??
            widget.summary.thumbnailUrlFor(ImageResolution.sample),
        isActive: widget.isActive,
        aspectRatio: _safeAspectRatio,
        autoRotateWidescreenVideos: widget.autoRotateWidescreenVideos,
        videoLongPressSpeed: widget.videoLongPressSpeed,
        canStartDismiss: widget.canStartMinimizeDismiss,
        onMinimizeDismiss: widget.onMinimizeDismiss,
        onOpenExternal: widget.onOpenInBrowser,
        onZoomChanged: _handleVideoZoomChanged,
      );

      final playerWidget = KeyedSubtree(
        key: _videoPlayerKey,
        child: widget.videoPlayerBuilder != null
            ? widget.videoPlayerBuilder!(context, config)
            : PostVideoPlayer(config: config),
      );

      if (widget.fillHeight) {
        return ColoredBox(
          color: Colors.black,
          child: Center(
            child: AspectRatio(
              aspectRatio: _safeAspectRatio,
              child: playerWidget,
            ),
          ),
        );
      }

      final isLandscape =
          MediaQuery.orientationOf(context) == Orientation.landscape;
      if (isLandscape || widget.bottomOverlayClearance > 0) {
        final viewportSize = MediaQuery.sizeOf(context);
        final mediaPadding = MediaQuery.paddingOf(context);
        final topChromeHeight = mediaPadding.top + kToolbarHeight;
        final available = widget.bottomOverlayClearance > 0
            ? (viewportSize.height -
                  topChromeHeight -
                  widget.bottomOverlayClearance)
            : (viewportSize.height -
                  kToolbarHeight -
                  mediaPadding.vertical);
        final maxCap = isLandscape ? 560.0 : 760.0;
        final maxHeight = math.max(0.0, math.min(maxCap, available));
        return ColoredBox(
          color: Colors.black,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: Center(
              heightFactor: 1.0,
              child: AspectRatio(
                aspectRatio: _safeAspectRatio,
                child: playerWidget,
              ),
            ),
          ),
        );
      }

      return ColoredBox(
        color: Colors.black,
        child: AspectRatio(aspectRatio: _safeAspectRatio, child: playerWidget),
      );
    }

    final imageUrl = _resolveImageUrl();
    if (imageUrl == null) {
      return _buildFallbackCard(
        context,
        icon: Icons.image_not_supported_outlined,
        title: 'Media unavailable',
        subtitle: 'This post has no viewable image URL.',
      );
    }

    // Reuse the main grid's cached image as an instant placeholder while the
    // selected viewer resolution loads. When both resolutions match (or resolve
    // to the same URL), omit the placeholder so we never trigger a second load.
    final gridPlaceholderUrl = widget.summary.thumbnailUrlFor(
      widget.gridResolution,
    );
    final effectivePlaceholderUrl =
        (widget.gridResolution == widget.resolution ||
            gridPlaceholderUrl == imageUrl)
        ? null
        : gridPlaceholderUrl;
    final imageWidth = widget.detail?.width ?? widget.summary.width;
    final imageHeight = widget.detail?.height ?? widget.summary.height;
    final fileExt = widget.detail?.fileExt ?? widget.summary.fileExt;
    final viewerCacheWidth = computeViewerDecodeWidth(
      fileExt: fileExt,
      naturalWidth: imageWidth,
      viewportSize: MediaQuery.sizeOf(context),
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
      zoomed: _isImageScaleZoomed || _isImageZoomInteracting,
    );
    final imageWidget = _NetworkPostImage(
      url: imageUrl,
      placeholderUrl: effectivePlaceholderUrl,
      cacheWidth: viewerCacheWidth,
      priority: widget.isActive
          ? ImageFetchPriority.high
          : ImageFetchPriority.low,
    );

    final hasNotesOverlay = widget.notes.isNotEmpty || widget.isEditingNotes;

    void openFullscreenImage({required bool autoRotateIfWidescreen}) {
      if (widget.onOpenFullscreen != null) {
        widget.onOpenFullscreen!(
          autoRotateIfWidescreen: autoRotateIfWidescreen,
        );
        return;
      }
      Navigator.of(context).push(
        PageRouteBuilder<void>(
          opaque: autoRotateIfWidescreen,
          transitionDuration: const Duration(milliseconds: 180),
          reverseTransitionDuration: Duration(
            milliseconds: autoRotateIfWidescreen ? 100 : 180,
          ),
          pageBuilder: (_, _, _) => FullscreenImageViewer(
            imageWidget: _NetworkPostImage(
              url: imageUrl,
              placeholderUrl: effectivePlaceholderUrl,
            ),
            title: '#${widget.summary.id}',
            aspectRatio: _safeAspectRatio,
            autoRotateIfWidescreen: autoRotateIfWidescreen,
            onDownload:
                (widget.detail?.fileUrl ?? widget.summary.fileUrl) != null
                ? widget.onDownload
                : null,
          ),
          transitionsBuilder: (_, animation, _, child) =>
              FadeTransition(opacity: animation, child: child),
        ),
      );
    }

    final mediaStage = SwipeDownToDismiss(
      enabled: !_isImageZoomInteracting,
      animateDrag: false,
      canStartDismiss: () =>
          !_isImageZoomInteracting && widget.canStartMinimizeDismiss(),
      onDismiss: widget.onMinimizeDismiss,
      child: Stack(
        fit: StackFit.expand,
        children: [
          PinchZoomSurface(
            key: ValueKey('pinch_zoom_${widget.summary.id}'),
            controller: _imageZoomController,
            showResetChip: true,
            resetChipAlignment: Alignment.topRight,
            resetChipPadding: const EdgeInsets.all(12),
            onInteractionChanged: _handleImageZoomInteraction,
            child: GestureDetector(
              key: const ValueKey('post_image_tap_target'),
              onDoubleTap: widget.onDoubleTap,
              onTap: () => openFullscreenImage(
                autoRotateIfWidescreen: widget.autoRotateWidescreenImages,
              ),
              child: ColoredBox(
                color: Colors.black,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Positioned.fill(
                      child: widget.heroTag != null
                          ? Hero(
                              tag: widget.heroTag!,
                              createRectTween: (begin, end) =>
                                  MaterialRectArcTween(begin: begin, end: end),
                              child: imageWidget,
                            )
                          : imageWidget,
                    ),
                    if (hasNotesOverlay)
                      Positioned.fill(
                        child: PostNotesOverlay(
                          notes: widget.notes,
                          imageWidth: imageWidth,
                          imageHeight: imageHeight,
                          showNotes: _showNotes,
                          comicReadingMode: _comicReadingMode,
                          isEditing: widget.isEditingNotes,
                          selectedNoteId: widget.selectedNoteId,
                          baseHost: widget.account?.host ?? 'https://e926.net',
                          onSelectNote: widget.onSelectNote,
                          onNoteMovedOrResized: widget.onNoteMovedOrResized,
                          onEditNoteRequested: widget.onEditNoteRequested,
                          onOpenUrl: widget.onOpenUrl,
                          onOpenTagSearch: widget.onOpenTagSearch,
                          onOpenWiki: widget.onOpenWiki,
                          onOpenPostId: widget.onOpenPost,
                          onOpenPoolId: widget.onOpenPool,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          if (hasNotesOverlay)
            Positioned(
              top: 8,
              left: 8,
              child: _PostImageNotesButton(
                noteCount: widget.notes.length,
                showNotes: _showNotes,
                isEditingNotes: widget.isEditingNotes,
                onPressed: _toggleShowNotes,
              ),
            ),
        ],
      ),
    );

    if (widget.fillHeight) {
      return mediaStage;
    }

    final viewportHeight = MediaQuery.sizeOf(context).height;
    final maxHeight = (viewportHeight * 0.62).clamp(240.0, 560.0);
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: AspectRatio(aspectRatio: _safeAspectRatio, child: mediaStage),
    );
  }

  double get _safeAspectRatio {
    final w = widget.detail?.width ?? widget.summary.width;
    final h = widget.detail?.height ?? widget.summary.height;
    if (w <= 0 || h <= 0) return 16 / 9;
    return (w / h).clamp(0.45, 2.6).toDouble();
  }

  String? _resolveImageUrl() {
    if (widget.detail != null) {
      return widget.detail!.toSummary().viewerUrlFor(widget.resolution);
    }
    return widget.summary.viewerUrlFor(widget.resolution);
  }

  Widget _buildFallbackCard(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final canDownload =
        (widget.detail?.fileUrl ?? widget.summary.fileUrl) != null;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      color: colors.surfaceContainerHighest,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 48, color: colors.onSurfaceVariant),
          const SizedBox(height: 12),
          Text(title, style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              if (canDownload)
                FilledButton.icon(
                  onPressed: widget.onDownload,
                  icon: const Icon(Icons.download_rounded),
                  label: const Text('Download'),
                ),
              OutlinedButton.icon(
                onPressed: widget.onOpenInBrowser,
                icon: const Icon(Icons.open_in_new_rounded),
                label: const Text('Open in browser'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PostImageNotesButton extends StatelessWidget {
  const _PostImageNotesButton({
    required this.noteCount,
    required this.showNotes,
    required this.isEditingNotes,
    required this.onPressed,
  });

  final int noteCount;
  final bool showNotes;
  final bool isEditingNotes;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isActive = showNotes || isEditingNotes;
    final tooltip = isEditingNotes
        ? 'Editing notes'
        : (showNotes ? 'Hide notes' : 'Show notes');
    final bgColor = isActive
        ? colors.primaryContainer.withValues(alpha: 0.94)
        : Colors.black.withValues(alpha: 0.66);
    final borderColor = isActive
        ? colors.primary.withValues(alpha: 0.72)
        : Colors.white.withValues(alpha: 0.22);
    final fgColor = isActive ? colors.onPrimaryContainer : Colors.white;

    return Semantics(
      button: true,
      toggled: isActive,
      label: noteCount > 0 ? '$tooltip ($noteCount)' : tooltip,
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: bgColor,
          shape: StadiumBorder(side: BorderSide(color: borderColor)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const ValueKey('post_image_notes_button'),
            onTap: onPressed,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              child: Center(
                widthFactor: 1.0,
                heightFactor: 1.0,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        isActive
                            ? Icons.sticky_note_2_rounded
                            : Icons.sticky_note_2_outlined,
                        size: 20,
                        color: fgColor,
                      ),
                      if (isEditingNotes) ...[
                        const SizedBox(width: 4),
                        Text(
                          'Editing',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: fgColor,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ] else if (noteCount > 0) ...[
                        const SizedBox(width: 4),
                        Text(
                          '$noteCount',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: fgColor,
                            fontWeight: FontWeight.w600,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NetworkPostImage extends StatelessWidget {
  const _NetworkPostImage({
    required this.url,
    this.placeholderUrl,
    this.cacheWidth,
    this.priority = ImageFetchPriority.high,
  });

  final String url;
  final String? placeholderUrl;
  final int? cacheWidth;
  final ImageFetchPriority priority;

  @override
  Widget build(BuildContext context) {
    return CachedPostImage(
      url: url,
      placeholderUrl: placeholderUrl,
      cacheWidth: cacheWidth,
      priority: priority,
      fit: BoxFit.contain,
      showProgressIndicator: true,
      errorBuilder: (_, _, _) => const Center(
        child: Icon(
          Icons.broken_image_outlined,
          size: 42,
          color: Colors.white54,
        ),
      ),
    );
  }
}
