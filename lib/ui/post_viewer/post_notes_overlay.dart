import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/notes/post_notes_api.dart';
import '../widgets/dtext_view.dart';
import '../widgets/expressive_ui.dart';

/// Computes the exact rectangle where an image of size
/// ([imageWidth] × [imageHeight]) renders inside [containerSize] under
/// `BoxFit.contain` and `Alignment.center`.
///
/// Returns [Rect.zero] when [containerSize] is empty or image dimensions are
/// non-positive.
Rect computeContainedImageRect({
  required Size containerSize,
  required int imageWidth,
  required int imageHeight,
}) {
  if (containerSize.isEmpty ||
      !containerSize.width.isFinite ||
      !containerSize.height.isFinite ||
      imageWidth <= 0 ||
      imageHeight <= 0) {
    return Rect.zero;
  }

  final scaleX = containerSize.width / imageWidth;
  final scaleY = containerSize.height / imageHeight;
  final scale = math.min(scaleX, scaleY);
  final renderedWidth = imageWidth * scale;
  final renderedHeight = imageHeight * scale;
  final dx = (containerSize.width - renderedWidth) / 2.0;
  final dy = (containerSize.height - renderedHeight) / 2.0;
  return Rect.fromLTWH(dx, dy, renderedWidth, renderedHeight);
}

/// Projects a note's original image-pixel bounds into overlay coordinates
/// inside [imageRect].
Rect noteToOverlayRect({
  required PostNoteItem note,
  required Rect imageRect,
  required int imageWidth,
  required int imageHeight,
}) {
  if (imageRect.isEmpty || imageWidth <= 0 || imageHeight <= 0) {
    return Rect.zero;
  }
  final scaleX = imageRect.width / imageWidth;
  final scaleY = imageRect.height / imageHeight;
  return Rect.fromLTWH(
    imageRect.left + note.x * scaleX,
    imageRect.top + note.y * scaleY,
    math.max(0.0, note.width * scaleX),
    math.max(0.0, note.height * scaleY),
  );
}

/// Converts an overlay-space rectangle back into clamped integer image-pixel
/// coordinates suitable for e621 `POST/PATCH /notes.json`.
({int x, int y, int width, int height}) overlayRectToNoteBounds({
  required Rect overlayRect,
  required Rect imageRect,
  required int imageWidth,
  required int imageHeight,
  int minSize = 10,
}) {
  if (imageRect.isEmpty || imageWidth <= 0 || imageHeight <= 0) {
    return (x: 0, y: 0, width: minSize, height: minSize);
  }
  final scaleX = imageRect.width / imageWidth;
  final scaleY = imageRect.height / imageHeight;
  final effectiveMinW = math.min(minSize, imageWidth);
  final effectiveMinH = math.min(minSize, imageHeight);

  final width = (overlayRect.width / scaleX).round().clamp(
    effectiveMinW,
    imageWidth,
  );
  final height = (overlayRect.height / scaleY).round().clamp(
    effectiveMinH,
    imageHeight,
  );
  final maxX = math.max(0, imageWidth - width);
  final maxY = math.max(0, imageHeight - height);
  final x = ((overlayRect.left - imageRect.left) / scaleX).round().clamp(
    0,
    maxX,
  );
  final y = ((overlayRect.top - imageRect.top) / scaleY).round().clamp(0, maxY);

  return (x: x, y: y, width: width, height: height);
}

/// Computes a sensible default centered note rectangle in image pixel space
/// when creating a brand-new note.
({int x, int y, int width, int height}) computeCenteredNoteBounds({
  required int imageWidth,
  required int imageHeight,
}) {
  final safeW = math.max(40, imageWidth);
  final safeH = math.max(40, imageHeight);
  final width = (safeW * 0.28).round().clamp(40, safeW).toInt();
  final height = (safeH * 0.16).round().clamp(30, safeH).toInt();
  final x = ((safeW - width) / 2)
      .round()
      .clamp(0, math.max(0, safeW - width))
      .toInt();
  final y = ((safeH - height) / 2)
      .round()
      .clamp(0, math.max(0, safeH - height))
      .toInt();
  return (x: x, y: y, width: width, height: height);
}

/// Strips DText tags into clean, readable plain text for inline Comic Reading
/// Mode speech bubbles.
String stripDTextForComicBubble(String raw) {
  var text = raw.replaceAll('\r\n', '\n').trim();
  if (text.isEmpty) return '';
  // Replace "label":[url] and "label":url with label.
  text = text.replaceAllMapped(
    RegExp(r'"([^"]+)":(?:\[[^\]]+\]|(?:https?://|/)[^\s<>,;\)\]]+)'),
    (m) => m.group(1) ?? '',
  );
  // Replace [[wiki|label]] -> label or [[wiki]] -> wiki.
  text = text.replaceAllMapped(RegExp(r'\[\[([^\]]+)\]\]'), (m) {
    final inner = m.group(1) ?? '';
    final parts = inner.split('|');
    return (parts.length > 1 && parts[1].trim().isNotEmpty
            ? parts[1]
            : parts.first)
        .replaceAll('_', ' ')
        .trim();
  });
  // Replace {{tag search}} -> tag search.
  text = text.replaceAllMapped(
    RegExp(r'\{\{([^\}]+)\}\}'),
    (m) => (m.group(1) ?? '').trim(),
  );
  // Strip [tag] / [/tag] / [tag=...] markers while keeping inner text.
  text = text.replaceAll(RegExp(r'\[/?[A-Za-z0-9_#,\-= ]+\]'), '');
  // Collapse excessive blank lines while preserving intentional line breaks.
  text = text.replaceAll(RegExp(r'\n{3,}'), '\n\n');
  return text.trim();
}

/// Interactive on-image note overlay supporting:
/// - **Normal mode:** pixel-aligned amber/primary bordered note boxes with
///   `#1`, `#2` index pills; tapping opens a comic-bubble reader sheet with
///   `DTextView` and Next/Previous arrows (`1 / N`).
/// - **Comic Reading Mode:** high-contrast auto-scaled speech-bubble text
///   rendered directly over each note box for effortless reading without taps.
/// - **Edit Mode:** draggable boxes with a bottom-right resize handle that
///   report updated image-pixel coordinates via [onNoteMovedOrResized].
/// Controls speech-bubble surface palette in comic reading mode.
enum ComicBubbleThemeMode { auto, dark, light }

class PostNotesOverlay extends StatefulWidget {
  const PostNotesOverlay({
    super.key,
    required this.notes,
    required this.imageWidth,
    required this.imageHeight,
    this.showNotes = true,
    this.comicReadingMode = false,
    this.comicBubbleThemeMode = ComicBubbleThemeMode.auto,
    this.isEditing = false,
    this.selectedNoteId,
    this.baseHost = 'https://e926.net',
    this.onSelectNote,
    this.onNoteTap,
    this.onNoteMovedOrResized,
    this.onEditNoteRequested,
    this.onOpenUrl,
    this.onOpenTagSearch,
    this.onOpenWiki,
    this.onOpenPostId,
    this.onOpenPoolId,
    this.onOpenTopicId,
  });

  final List<PostNoteItem> notes;
  final int imageWidth;
  final int imageHeight;
  final bool showNotes;
  final bool comicReadingMode;
  final ComicBubbleThemeMode comicBubbleThemeMode;
  final bool isEditing;
  final int? selectedNoteId;
  final String baseHost;
  final ValueChanged<PostNoteItem?>? onSelectNote;
  final ValueChanged<PostNoteItem>? onNoteTap;
  final void Function(PostNoteItem note, int x, int y, int width, int height)?
  onNoteMovedOrResized;
  final ValueChanged<PostNoteItem>? onEditNoteRequested;
  final Future<bool> Function(Uri uri)? onOpenUrl;
  final void Function(String query)? onOpenTagSearch;
  final void Function(String title)? onOpenWiki;
  final void Function(int postId)? onOpenPostId;
  final void Function(int poolId)? onOpenPoolId;
  final void Function(int topicId)? onOpenTopicId;

  @override
  State<PostNotesOverlay> createState() => _PostNotesOverlayState();
}

class _PostNotesOverlayState extends State<PostNotesOverlay> {
  /// In-progress overlay-space rects keyed by note ID during drag/resize.
  final Map<int, Rect> _draftRects = {};

  @override
  void didUpdateWidget(covariant PostNotesOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.isEditing || oldWidget.notes != widget.notes) {
      _draftRects.clear();
    }
  }

  void _handleNoteTap(int index) {
    final note = widget.notes[index];
    widget.onSelectNote?.call(note);
    if (widget.isEditing) return;
    if (widget.onNoteTap != null) {
      widget.onNoteTap!(note);
      return;
    }
    showPostNoteReaderSheet(
      context: context,
      notes: widget.notes,
      initialIndex: index,
      baseHost: widget.baseHost,
      onSelectNote: widget.onSelectNote,
      onEditNote: widget.onEditNoteRequested,
      onOpenUrl: widget.onOpenUrl,
      onOpenTagSearch: widget.onOpenTagSearch,
      onOpenWiki: widget.onOpenWiki,
      onOpenPostId: widget.onOpenPostId,
      onOpenPoolId: widget.onOpenPoolId,
      onOpenTopicId: widget.onOpenTopicId,
    );
  }

  void _startMove(PostNoteItem note, Rect baseRect) {
    widget.onSelectNote?.call(note);
    setState(() {
      _draftRects[note.id] = baseRect;
    });
  }

  void _updateMove(PostNoteItem note, Offset delta, Rect imageRect) {
    final current = _draftRects[note.id];
    if (current == null) return;
    final maxLeft = math.max(imageRect.left, imageRect.right - current.width);
    final maxTop = math.max(imageRect.top, imageRect.bottom - current.height);
    final nextLeft = (current.left + delta.dx).clamp(imageRect.left, maxLeft);
    final nextTop = (current.top + delta.dy).clamp(imageRect.top, maxTop);
    setState(() {
      _draftRects[note.id] = Rect.fromLTWH(
        nextLeft,
        nextTop,
        current.width,
        current.height,
      );
    });
  }

  void _updateResize(PostNoteItem note, Offset delta, Rect imageRect) {
    final current = _draftRects[note.id];
    if (current == null) return;
    final minOverlayW = math.min(
      imageRect.width,
      math.max(16.0, 10.0 * (imageRect.width / widget.imageWidth)),
    );
    final minOverlayH = math.min(
      imageRect.height,
      math.max(16.0, 10.0 * (imageRect.height / widget.imageHeight)),
    );
    final maxW = math.max(minOverlayW, imageRect.right - current.left);
    final maxH = math.max(minOverlayH, imageRect.bottom - current.top);
    final nextW = (current.width + delta.dx).clamp(minOverlayW, maxW);
    final nextH = (current.height + delta.dy).clamp(minOverlayH, maxH);
    setState(() {
      _draftRects[note.id] = Rect.fromLTWH(
        current.left,
        current.top,
        nextW,
        nextH,
      );
    });
  }

  void _commitDraft(PostNoteItem note, Rect imageRect) {
    final draft = _draftRects.remove(note.id);
    setState(() {});
    if (draft == null) return;
    final bounds = overlayRectToNoteBounds(
      overlayRect: draft,
      imageRect: imageRect,
      imageWidth: widget.imageWidth,
      imageHeight: widget.imageHeight,
    );
    widget.onNoteMovedOrResized?.call(
      note,
      bounds.x,
      bounds.y,
      bounds.width,
      bounds.height,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.showNotes ||
        widget.notes.isEmpty ||
        widget.imageWidth <= 0 ||
        widget.imageHeight <= 0) {
      return const SizedBox.shrink();
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final containerSize = Size(constraints.maxWidth, constraints.maxHeight);
        final imageRect = computeContainedImageRect(
          containerSize: containerSize,
          imageWidth: widget.imageWidth,
          imageHeight: widget.imageHeight,
        );
        if (imageRect.isEmpty) {
          return const SizedBox.shrink();
        }

        return Stack(
          clipBehavior: Clip.none,
          children: [
            for (var i = 0; i < widget.notes.length; i++)
              _buildNoteBox(context, i, widget.notes[i], imageRect),
          ],
        );
      },
    );
  }

  Widget _buildNoteBox(
    BuildContext context,
    int index,
    PostNoteItem note,
    Rect imageRect,
  ) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final baseRect = noteToOverlayRect(
      note: note,
      imageRect: imageRect,
      imageWidth: widget.imageWidth,
      imageHeight: widget.imageHeight,
    );
    final rawRect = _draftRects[note.id] ?? baseRect;
    // Guarantee minimum tap/visibility footprint while preserving exact anchor.
    final double renderLeft;
    final double renderTop;
    final double renderWidth;
    final double renderHeight;
    if (widget.comicReadingMode && !widget.isEditing) {
      final minBubbleWidth = math.min(100.0, imageRect.width);
      final minBubbleHeight = math.min(32.0, imageRect.height);
      renderWidth = math.min(
        imageRect.width,
        math.max(rawRect.width, minBubbleWidth),
      );
      renderHeight = math.min(
        imageRect.height,
        math.max(rawRect.height, minBubbleHeight),
      );
      final maxLeft = math.max(imageRect.left, imageRect.right - renderWidth);
      final maxTop = math.max(imageRect.top, imageRect.bottom - renderHeight);
      final desiredLeft = renderWidth > rawRect.width
          ? rawRect.center.dx - renderWidth / 2.0
          : rawRect.left;
      final desiredTop = renderHeight > rawRect.height
          ? rawRect.center.dy - renderHeight / 2.0
          : rawRect.top;
      renderLeft = desiredLeft.clamp(imageRect.left, maxLeft).toDouble();
      renderTop = desiredTop.clamp(imageRect.top, maxTop).toDouble();
    } else {
      renderWidth = math.max(math.min(18.0, imageRect.width), rawRect.width);
      renderHeight = math.max(math.min(18.0, imageRect.height), rawRect.height);
      final maxLeft = math.max(imageRect.left, imageRect.right - renderWidth);
      final maxTop = math.max(imageRect.top, imageRect.bottom - renderHeight);
      renderLeft = rawRect.left.clamp(imageRect.left, maxLeft).toDouble();
      renderTop = rawRect.top.clamp(imageRect.top, maxTop).toDouble();
    }
    final isSelected = widget.selectedNoteId == note.id;
    final isDrafting = _draftRects.containsKey(note.id);

    Widget boxChild;
    if (widget.comicReadingMode && !widget.isEditing) {
      boxChild = _ComicSpeechBubbleBox(
        key: ValueKey('post_note_comic_bubble_${note.id}'),
        note: note,
        index: index,
        width: renderWidth,
        height: renderHeight,
        isSelected: isSelected,
        themeMode: widget.comicBubbleThemeMode,
      );
    } else {
      final accent = isSelected || widget.isEditing
          ? colors.primary
          : colors.tertiary;
      final fillColor = widget.isEditing
          ? accent.withValues(alpha: isDrafting ? 0.34 : 0.24)
          : (isSelected
                ? colors.primary.withValues(alpha: 0.26)
                : colors.tertiary.withValues(alpha: 0.16));

      final liveBounds = isDrafting
          ? overlayRectToNoteBounds(
              overlayRect: rawRect,
              imageRect: imageRect,
              imageWidth: widget.imageWidth,
              imageHeight: widget.imageHeight,
            )
          : (x: note.x, y: note.y, width: note.width, height: note.height);

      boxChild = DecoratedBox(
        decoration: BoxDecoration(
          color: fillColor,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: accent,
            width: isSelected || isDrafting ? 2.2 : 1.5,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.32),
              blurRadius: 3,
              spreadRadius: 0.5,
            ),
          ],
        ),
        child: Stack(
          clipBehavior: Clip.hardEdge,
          children: [
            Positioned(
              left: 4,
              top: 4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                decoration: BoxDecoration(
                  color: isSelected
                      ? colors.primary
                      : Colors.black.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: colors.tertiaryFixed.withValues(alpha: 0.8),
                    width: 0.8,
                  ),
                ),
                child: Text(
                  '#${index + 1}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    height: 1.1,
                    color: isSelected ? colors.onPrimary : colors.tertiaryFixed,
                  ),
                ),
              ),
            ),
            if (widget.isEditing &&
                (isSelected || isDrafting) &&
                renderWidth >= 78 &&
                renderHeight >= 40)
              Positioned(
                left: 4,
                bottom: 4,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.76),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    '${liveBounds.x},${liveBounds.y} · ${liveBounds.width}×${liveBounds.height}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
            if (widget.isEditing)
              Positioned(
                right: 0,
                bottom: 0,
                child: GestureDetector(
                  key: ValueKey('post_note_resize_${note.id}'),
                  behavior: HitTestBehavior.opaque,
                  dragStartBehavior: DragStartBehavior.down,
                  onPanStart: (_) => _startMove(note, rawRect),
                  onPanUpdate: (details) =>
                      _updateResize(note, details.delta, imageRect),
                  onPanEnd: (_) => _commitDraft(note, imageRect),
                  onPanCancel: () => _commitDraft(note, imageRect),
                  child: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: colors.primary,
                      borderRadius: const BorderRadius.only(
                        topLeft: Radius.circular(8),
                        bottomRight: Radius.circular(4),
                      ),
                    ),
                    child: Icon(
                      Icons.open_in_full,
                      size: 12,
                      color: colors.onPrimary,
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    }

    return Positioned(
      left: renderLeft,
      top: renderTop,
      width: renderWidth,
      height: renderHeight,
      child: Semantics(
        label: 'Note ${index + 1}',
        button: !widget.isEditing,
        child: GestureDetector(
          key: ValueKey('post_note_box_${note.id}'),
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down,
          onTap: () => _handleNoteTap(index),
          onPanStart: widget.isEditing ? (_) => _startMove(note, rawRect) : null,
          onPanUpdate: widget.isEditing
              ? (details) => _updateMove(note, details.delta, imageRect)
              : null,
          onPanEnd: widget.isEditing
              ? (_) => _commitDraft(note, imageRect)
              : null,
          onPanCancel: widget.isEditing
              ? () => _commitDraft(note, imageRect)
              : null,
          child: boxChild,
        ),
      ),
    );
  }
}

class _ComicSpeechBubbleBox extends StatelessWidget {
  const _ComicSpeechBubbleBox({
    super.key,
    required this.note,
    required this.index,
    required this.width,
    required this.height,
    required this.isSelected,
    this.themeMode = ComicBubbleThemeMode.auto,
  });

  final PostNoteItem note;
  final int index;
  final double width;
  final double height;
  final bool isSelected;
  final ComicBubbleThemeMode themeMode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDarkTheme = theme.brightness == Brightness.dark;
    final useDarkBubble = switch (themeMode) {
      ComicBubbleThemeMode.auto => isDarkTheme,
      ComicBubbleThemeMode.dark => true,
      ComicBubbleThemeMode.light => false,
    };
    final isAmoled = useDarkBubble && isAmoledDarkTheme(context);
    final bubbleColors = useDarkBubble == isDarkTheme
        ? colors
        : ColorScheme.fromSeed(
            seedColor: colors.primary,
            brightness: useDarkBubble ? Brightness.dark : Brightness.light,
          );

    final Color bgColor;
    final Color borderColor;
    final Color textColor;
    if (useDarkBubble) {
      final darkSurfaceBase = isAmoled
          ? bubbleColors.surfaceContainerLow
          : bubbleColors.surfaceContainerHigh;
      bgColor = Color.alphaBlend(
        colors.primary.withValues(alpha: isAmoled ? 0.06 : 0.08),
        darkSurfaceBase,
      ).withValues(alpha: 0.88);
      borderColor = isSelected
          ? colors.primary
          : (isAmoled
                ? colors.primary.withValues(alpha: 0.38)
                : bubbleColors.outlineVariant.withValues(alpha: 0.72));
      textColor = bubbleColors.onSurface;
    } else {
      bgColor = bubbleColors.surfaceContainerLowest.withValues(alpha: 0.96);
      borderColor = isSelected ? colors.primary : bubbleColors.outline;
      textColor = bubbleColors.onSurface;
    }

    final cleaned = stripDTextForComicBubble(note.body);
    final displayText = cleaned.isEmpty ? '#${index + 1}' : cleaned;
    final area = math.max(1.0, width * height);
    final charCount = math.max(1, displayText.length);
    final estimated = math.sqrt((area * 0.58) / charCount);
    final baseStyle = estimated >= 15.0
        ? theme.textTheme.bodyMedium
        : (estimated >= 13.0
              ? theme.textTheme.labelMedium
              : theme.textTheme.labelSmall);
    final pad = math.min(4.0, math.min(width, height) * 0.12);
    final lineHeight = (baseStyle?.fontSize ?? 11.0) * 1.2;
    final maxLines = math.max(1, ((height - pad * 2 - 4) / lineHeight).floor());

    return Container(
      padding: EdgeInsets.all(pad),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(math.min(8.0, height * 0.25)),
        border: Border.all(
          color: borderColor,
          width: math.min(
            isSelected ? 2.0 : 1.2,
            math.min(width, height) * 0.25,
          ),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: useDarkBubble ? 0.45 : 0.28),
            blurRadius: 4,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      alignment: Alignment.center,
      child: ClipRect(
        child: Text(
          displayText,
          textAlign: TextAlign.center,
          maxLines: maxLines,
          overflow: TextOverflow.ellipsis,
          style: baseStyle?.copyWith(
            color: textColor,
            height: 1.2,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

/// Opens a comic-bubble bottom sheet displaying a note with [DTextView] and
/// Next/Previous navigation (`1 / N`) across all notes on the post.
Future<void> showPostNoteReaderSheet({
  required BuildContext context,
  required List<PostNoteItem> notes,
  required int initialIndex,
  String baseHost = 'https://e926.net',
  ValueChanged<PostNoteItem?>? onSelectNote,
  ValueChanged<PostNoteItem>? onEditNote,
  Future<bool> Function(Uri uri)? onOpenUrl,
  void Function(String query)? onOpenTagSearch,
  void Function(String title)? onOpenWiki,
  void Function(int postId)? onOpenPostId,
  void Function(int poolId)? onOpenPoolId,
  void Function(int topicId)? onOpenTopicId,
}) {
  if (notes.isEmpty) return Future.value();
  final safeIndex = initialIndex.clamp(0, notes.length - 1);
  return showAdaptiveModalSheet<void>(
    context: context,
    bottomSheetHeightFactor: null,
    builder: (sheetContext) => PostNoteReaderSheet(
      notes: notes,
      initialIndex: safeIndex,
      baseHost: baseHost,
      onSelectNote: onSelectNote,
      onEditNote: onEditNote == null
          ? null
          : (note) {
              Navigator.of(sheetContext).pop();
              onEditNote(note);
            },
      onOpenUrl: onOpenUrl,
      onOpenTagSearch: onOpenTagSearch,
      onOpenWiki: onOpenWiki,
      onOpenPostId: onOpenPostId,
      onOpenPoolId: onOpenPoolId,
      onOpenTopicId: onOpenTopicId,
    ),
  );
}

/// Comic-bubble note reader sheet with `DTextView` and Next/Previous paging.
class PostNoteReaderSheet extends StatefulWidget {
  const PostNoteReaderSheet({
    super.key,
    required this.notes,
    required this.initialIndex,
    this.baseHost = 'https://e926.net',
    this.onSelectNote,
    this.onEditNote,
    this.onOpenUrl,
    this.onOpenTagSearch,
    this.onOpenWiki,
    this.onOpenPostId,
    this.onOpenPoolId,
    this.onOpenTopicId,
  });

  final List<PostNoteItem> notes;
  final int initialIndex;
  final String baseHost;
  final ValueChanged<PostNoteItem?>? onSelectNote;
  final ValueChanged<PostNoteItem>? onEditNote;
  final Future<bool> Function(Uri uri)? onOpenUrl;
  final void Function(String query)? onOpenTagSearch;
  final void Function(String title)? onOpenWiki;
  final void Function(int postId)? onOpenPostId;
  final void Function(int poolId)? onOpenPoolId;
  final void Function(int topicId)? onOpenTopicId;

  @override
  State<PostNoteReaderSheet> createState() => _PostNoteReaderSheetState();
}

class _PostNoteReaderSheetState extends State<PostNoteReaderSheet> {
  late int _index;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, widget.notes.length - 1);
  }

  void _stepTo(int nextIndex) {
    if (nextIndex < 0 || nextIndex >= widget.notes.length) return;
    setState(() => _index = nextIndex);
    widget.onSelectNote?.call(widget.notes[_index]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final note = widget.notes[_index];
    final total = widget.notes.length;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ExpressiveHeaderBar(
              padding: const EdgeInsets.fromLTRB(0, 4, 0, 8),
              icon: Icons.sticky_note_2_outlined,
              title: 'Note #${_index + 1}',
              subtitle: note.creatorName.isNotEmpty
                  ? 'by ${note.creatorName} · v${note.version}'
                  : 'v${note.version}',
              trailing: [
                if (widget.onEditNote != null)
                  IconButton(
                    key: const ValueKey('note_reader_edit_button'),
                    tooltip: 'Edit note',
                    onPressed: () => widget.onEditNote!(note),
                    icon: const Icon(Icons.edit_outlined),
                  ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Flexible(
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: colors.outlineVariant.withValues(alpha: 0.7),
                  ),
                ),
                child: SingleChildScrollView(
                  child: note.body.trim().isEmpty
                      ? Text(
                          '(Empty note)',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontStyle: FontStyle.italic,
                            color: colors.onSurfaceVariant,
                          ),
                        )
                      : DTextView(
                          text: note.body,
                          baseHost: widget.baseHost,
                          textStyle: theme.textTheme.bodyLarge,
                          onOpenUrl: widget.onOpenUrl,
                          onOpenTagSearch: widget.onOpenTagSearch,
                          onOpenWiki: widget.onOpenWiki,
                          onOpenPostId: widget.onOpenPostId,
                          onOpenPoolId: widget.onOpenPoolId,
                          onOpenTopicId: widget.onOpenTopicId,
                        ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    key: const ValueKey('note_reader_prev'),
                    onPressed: _index > 0 ? () => _stepTo(_index - 1) : null,
                    icon: const Icon(Icons.arrow_back_rounded),
                    label: const Text('Previous'),
                  ),
                  Text(
                    '${_index + 1} / $total',
                    key: const ValueKey('note_reader_counter'),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  FilledButton.tonalIcon(
                    key: const ValueKey('note_reader_next'),
                    onPressed: _index < total - 1
                        ? () => _stepTo(_index + 1)
                        : null,
                    icon: const Icon(Icons.arrow_forward_rounded),
                    label: const Text('Next'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _NotesManagerSection { notes, history, copy, translate }

/// Opens the Notes Manager modal bottom sheet for adding, editing, deleting,
/// viewing history/reverting, copying notes, and updating translation status.
Future<void> showPostNotesManagerSheet({
  required BuildContext context,
  required PostNotesApi api,
  required SiteAccount account,
  required int postId,
  required int imageWidth,
  required int imageHeight,
  required List<PostNoteItem> notes,
  int? parentPostId,
  bool isNoteLocked = false,
  bool showNotes = true,
  bool comicReadingMode = false,
  bool isEditing = false,
  bool initialTranslationCheck = false,
  bool initialPartiallyTranslated = false,
  ValueChanged<bool>? onToggleShowNotes,
  ValueChanged<bool>? onToggleComicReadingMode,
  ValueChanged<bool>? onToggleEditing,
  ValueChanged<List<PostNoteItem>>? onNotesChanged,
  ValueChanged<PostNoteItem?>? onSelectNote,
  void Function(bool translationCheck, bool partiallyTranslated)?
  onTranslationStatusSaved,
}) {
  return showAdaptiveModalSheet<void>(
    context: context,
    bottomSheetHeightFactor: 0.88,
    builder: (sheetContext) => PostNotesToolbarSheet(
      api: api,
      account: account,
      postId: postId,
      imageWidth: imageWidth,
      imageHeight: imageHeight,
      notes: notes,
      parentPostId: parentPostId,
      isNoteLocked: isNoteLocked,
      showNotes: showNotes,
      comicReadingMode: comicReadingMode,
      isEditing: isEditing,
      initialTranslationCheck: initialTranslationCheck,
      initialPartiallyTranslated: initialPartiallyTranslated,
      onToggleShowNotes: onToggleShowNotes,
      onToggleComicReadingMode: onToggleComicReadingMode,
      onToggleEditing: onToggleEditing,
      onNotesChanged: onNotesChanged,
      onSelectNote: onSelectNote,
      onTranslationStatusSaved: onTranslationStatusSaved,
    ),
  );
}

/// Full-featured Notes Manager toolbar sheet:
/// - **Notes:** Add Note (centered default box + editor), Edit Note (body +
///   coordinates), Delete Note, and display mode toggles.
/// - **History:** `GET /note_versions.json` + one-tap `PUT /notes/{id}/revert.json`.
/// - **Copy:** `PUT /posts/{id}/copy_notes.json` with 1-tap parent post shortcut.
/// - **Translate:** `PUT /posts/{id}/mark_as_translated.json` with
///   `translation_check` and `partially_translated` switches.
class PostNotesToolbarSheet extends StatefulWidget {
  const PostNotesToolbarSheet({
    super.key,
    required this.api,
    required this.account,
    required this.postId,
    required this.imageWidth,
    required this.imageHeight,
    required this.notes,
    this.parentPostId,
    this.isNoteLocked = false,
    this.showNotes = true,
    this.comicReadingMode = false,
    this.isEditing = false,
    this.initialTranslationCheck = false,
    this.initialPartiallyTranslated = false,
    this.onToggleShowNotes,
    this.onToggleComicReadingMode,
    this.onToggleEditing,
    this.onNotesChanged,
    this.onSelectNote,
    this.onTranslationStatusSaved,
  });

  final PostNotesApi api;
  final SiteAccount account;
  final int postId;
  final int imageWidth;
  final int imageHeight;
  final List<PostNoteItem> notes;
  final int? parentPostId;
  final bool isNoteLocked;
  final bool showNotes;
  final bool comicReadingMode;
  final bool isEditing;
  final bool initialTranslationCheck;
  final bool initialPartiallyTranslated;
  final ValueChanged<bool>? onToggleShowNotes;
  final ValueChanged<bool>? onToggleComicReadingMode;
  final ValueChanged<bool>? onToggleEditing;
  final ValueChanged<List<PostNoteItem>>? onNotesChanged;
  final ValueChanged<PostNoteItem?>? onSelectNote;
  final void Function(bool translationCheck, bool partiallyTranslated)?
  onTranslationStatusSaved;

  @override
  State<PostNotesToolbarSheet> createState() => _PostNotesToolbarSheetState();
}

class _PostNotesToolbarSheetState extends State<PostNotesToolbarSheet> {
  _NotesManagerSection _section = _NotesManagerSection.notes;

  late List<PostNoteItem> _notes;
  late bool _showNotes;
  late bool _comicReadingMode;
  late bool _isEditing;
  late bool _translationCheck;
  late bool _partiallyTranslated;

  bool _busy = false;
  String? _statusMessage;
  bool _statusIsError = false;

  // History state
  int? _historyNoteFilter;
  bool _loadingHistory = false;
  List<PostNoteVersionItem> _versions = const [];
  String? _historyError;

  // Copy state
  late final TextEditingController _copyTargetController;

  bool get _canMutate => !widget.account.isAnonymous && !widget.isNoteLocked;

  @override
  void initState() {
    super.initState();
    _notes = List<PostNoteItem>.of(widget.notes);
    _showNotes = widget.showNotes;
    _comicReadingMode = widget.comicReadingMode;
    _isEditing = widget.isEditing;
    _translationCheck = widget.initialTranslationCheck;
    _partiallyTranslated = widget.initialPartiallyTranslated;
    _copyTargetController = TextEditingController(
      text: widget.parentPostId != null ? '${widget.parentPostId}' : '',
    );
  }

  @override
  void didUpdateWidget(covariant PostNotesToolbarSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.notes != widget.notes) {
      _notes = List<PostNoteItem>.of(widget.notes);
    }
  }

  @override
  void dispose() {
    _copyTargetController.dispose();
    super.dispose();
  }

  void _setStatus(String message, {bool isError = false}) {
    if (!mounted) return;
    setState(() {
      _statusMessage = message;
      _statusIsError = isError;
    });
  }

  String _formatError(Object error) {
    if (error is ApiException) return error.message;
    return error.toString();
  }

  Future<void> _loadHistory({int? noteId}) async {
    setState(() {
      _historyNoteFilter = noteId;
      _loadingHistory = true;
      _historyError = null;
    });
    try {
      final versions = await widget.api.fetchNoteVersions(
        account: widget.account,
        postId: noteId == null ? widget.postId : null,
        noteId: noteId,
      );
      if (!mounted) return;
      setState(() {
        _versions = versions;
        _loadingHistory = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _historyError = _formatError(error);
        _loadingHistory = false;
      });
    }
  }

  Future<void> _handleAddNote() async {
    if (!_canMutate || _busy) return;
    final defaults = computeCenteredNoteBounds(
      imageWidth: widget.imageWidth,
      imageHeight: widget.imageHeight,
    );
    final result = await showDialog<_NoteFormResult>(
      context: context,
      builder: (_) => _NoteEditorDialog(
        title: 'Add Note',
        initialBody: '',
        initialX: defaults.x,
        initialY: defaults.y,
        initialWidth: defaults.width,
        initialHeight: defaults.height,
        imageWidth: widget.imageWidth,
        imageHeight: widget.imageHeight,
      ),
    );
    if (result == null || !mounted) return;

    setState(() => _busy = true);
    try {
      final created = await widget.api.createNote(
        account: widget.account,
        postId: widget.postId,
        x: result.x,
        y: result.y,
        width: result.width,
        height: result.height,
        body: result.body,
      );
      if (!mounted) return;
      final updated = [..._notes, created];
      setState(() {
        _notes = updated;
        _busy = false;
      });
      widget.onNotesChanged?.call(updated);
      widget.onSelectNote?.call(created);
      _setStatus('Added note #${updated.length}.');
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      _setStatus(_formatError(error), isError: true);
    }
  }

  Future<void> _handleEditNote(PostNoteItem note) async {
    if (!_canMutate || _busy) return;
    final result = await showDialog<_NoteFormResult>(
      context: context,
      builder: (_) => _NoteEditorDialog(
        title: 'Edit Note #${note.id}',
        initialBody: note.body,
        initialX: note.x,
        initialY: note.y,
        initialWidth: note.width,
        initialHeight: note.height,
        imageWidth: widget.imageWidth,
        imageHeight: widget.imageHeight,
      ),
    );
    if (result == null || !mounted) return;

    setState(() => _busy = true);
    try {
      await widget.api.updateNote(
        account: widget.account,
        noteId: note.id,
        x: result.x,
        y: result.y,
        width: result.width,
        height: result.height,
        body: result.body,
      );
      if (!mounted) return;
      final edited = note.copyWith(
        x: result.x,
        y: result.y,
        width: result.width,
        height: result.height,
        body: result.body,
        version: note.version + 1,
      );
      final updated = [
        for (final item in _notes) item.id == note.id ? edited : item,
      ];
      setState(() {
        _notes = updated;
        _busy = false;
      });
      widget.onNotesChanged?.call(updated);
      widget.onSelectNote?.call(edited);
      _setStatus('Updated note #${note.id}.');
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      _setStatus(_formatError(error), isError: true);
    }
  }

  Future<void> _handleDeleteNote(PostNoteItem note) async {
    if (!_canMutate || _busy) return;
    final confirmed = await confirmExpressiveActionDialog(
      context: context,
      title: 'Delete note?',
      message:
          'Deactivate note #${note.id}? You can still restore it later from Note History.',
      confirmLabel: 'Delete',
      icon: Icons.delete_outline_rounded,
      isDestructive: true,
      confirmKey: const ValueKey('note_delete_confirm'),
    );
    if (!confirmed || !mounted) return;

    setState(() => _busy = true);
    try {
      await widget.api.deleteNote(account: widget.account, noteId: note.id);
      if (!mounted) return;
      final updated = _notes.where((item) => item.id != note.id).toList();
      setState(() {
        _notes = updated;
        _busy = false;
      });
      widget.onNotesChanged?.call(updated);
      _setStatus('Deleted note #${note.id}.');
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      _setStatus(_formatError(error), isError: true);
    }
  }

  Future<void> _handleRevertVersion(PostNoteVersionItem version) async {
    if (!_canMutate || _busy) return;
    setState(() => _busy = true);
    try {
      await widget.api.revertNote(
        account: widget.account,
        noteId: version.noteId,
        versionId: version.id,
      );
      final refreshed = await widget.api.fetchPostNotes(
        account: widget.account,
        postId: widget.postId,
      );
      if (!mounted) return;
      setState(() {
        _notes = refreshed;
        _busy = false;
      });
      widget.onNotesChanged?.call(refreshed);
      _setStatus(
        'Reverted note #${version.noteId} to v${version.version}.',
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      _setStatus(_formatError(error), isError: true);
    }
  }

  Future<void> _handleCopyNotes(int? explicitTargetPostId) async {
    if (widget.account.isAnonymous || _busy) return;
    final targetId =
        explicitTargetPostId ?? int.tryParse(_copyTargetController.text.trim());
    if (targetId == null || targetId <= 0) {
      _setStatus('Enter a valid destination post ID.', isError: true);
      return;
    }
    if (targetId == widget.postId) {
      _setStatus('Destination post ID must be different.', isError: true);
      return;
    }

    setState(() => _busy = true);
    try {
      await widget.api.copyNotesToPost(
        account: widget.account,
        fromPostId: widget.postId,
        otherPostId: targetId,
      );
      if (!mounted) return;
      setState(() => _busy = false);
      _setStatus('Copied notes to post #$targetId.');
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      _setStatus(_formatError(error), isError: true);
    }
  }

  Future<void> _handleSaveTranslationStatus() async {
    if (widget.account.isAnonymous || _busy) return;
    setState(() => _busy = true);
    try {
      await widget.api.markPostTranslated(
        account: widget.account,
        postId: widget.postId,
        translationCheck: _translationCheck,
        partiallyTranslated: _partiallyTranslated,
      );
      if (!mounted) return;
      setState(() => _busy = false);
      widget.onTranslationStatusSaved?.call(
        _translationCheck,
        _partiallyTranslated,
      );
      _setStatus('Saved translation status for post #${widget.postId}.');
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      _setStatus(_formatError(error), isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExpressiveHeaderBar(
            icon: Icons.sticky_note_2_outlined,
            title: 'Notes (${_notes.length})',
            subtitle: 'Post #${widget.postId}',
            trailing: [
              if (_busy)
                const Padding(
                  padding: EdgeInsets.only(right: 8),
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              IconButton(
                tooltip: 'Close',
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          ListingFilterChipStrip<_NotesManagerSection>.chips(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            chips: [
              for (final entry in const [
                (_NotesManagerSection.notes, 'Notes', Icons.notes_rounded),
                (
                  _NotesManagerSection.history,
                  'History',
                  Icons.history_rounded,
                ),
                (_NotesManagerSection.copy, 'Copy', Icons.copy_all_rounded),
                (
                  _NotesManagerSection.translate,
                  'Status',
                  Icons.translate_rounded,
                ),
              ])
                ChoiceChip(
                  avatar: Icon(entry.$3, size: 18),
                  label: Text(entry.$2),
                  selected: _section == entry.$1,
                  backgroundColor: colors.surfaceContainerHigh,
                  onSelected: (selected) {
                    if (!selected) return;
                    final next = entry.$1;
                    setState(() => _section = next);
                    if (next == _NotesManagerSection.history &&
                        _versions.isEmpty &&
                        !_loadingHistory) {
                      _loadHistory(noteId: _historyNoteFilter);
                    }
                  },
                ),
            ],
          ),
          if (widget.account.isAnonymous)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: ExpressiveBannerCard(
                icon: Icons.lock_outline,
                tone: ExpressiveBannerTone.secondary,
                message:
                    'Sign in to add, edit, revert, copy, or mark translations.',
              ),
            )
          else if (widget.isNoteLocked)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: ExpressiveBannerCard(
                icon: Icons.lock_outline,
                tone: ExpressiveBannerTone.warning,
                message: 'Notes are locked on this post.',
              ),
            ),
          if (_statusMessage != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: ExpressiveBannerCard(
                key: const ValueKey('notes_manager_status_banner'),
                icon: _statusIsError
                    ? Icons.error_outline
                    : Icons.check_circle_outline,
                tone: _statusIsError
                    ? ExpressiveBannerTone.error
                    : ExpressiveBannerTone.success,
                message: _statusMessage!,
              ),
            ),
          const SizedBox(height: 8),
          Expanded(
            child: switch (_section) {
              _NotesManagerSection.notes => _buildNotesTab(context),
              _NotesManagerSection.history => _buildHistoryTab(context),
              _NotesManagerSection.copy => _buildCopyTab(context),
              _NotesManagerSection.translate => _buildTranslateTab(context),
            },
          ),
        ],
      ),
    );
  }

  Widget _buildNotesTab(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        if (widget.onToggleShowNotes != null ||
            widget.onToggleComicReadingMode != null ||
            widget.onToggleEditing != null) ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (widget.onToggleShowNotes != null)
                FilterChip(
                  key: const ValueKey('notes_toggle_show_chip'),
                  selected: _showNotes,
                  label: const Text('Show Notes'),
                  avatar: const Icon(Icons.visibility_outlined, size: 18),
                  onSelected: (v) {
                    setState(() => _showNotes = v);
                    widget.onToggleShowNotes!(v);
                  },
                ),
              if (widget.onToggleComicReadingMode != null)
                FilterChip(
                  key: const ValueKey('notes_toggle_comic_chip'),
                  selected: _comicReadingMode,
                  label: const Text('Comic Reading'),
                  avatar: const Icon(Icons.auto_stories_outlined, size: 18),
                  onSelected: (v) {
                    setState(() => _comicReadingMode = v);
                    widget.onToggleComicReadingMode!(v);
                  },
                ),
              if (widget.onToggleEditing != null && _canMutate)
                FilterChip(
                  key: const ValueKey('notes_toggle_edit_boxes_chip'),
                  selected: _isEditing,
                  label: const Text('Move / Resize Boxes'),
                  avatar: const Icon(Icons.open_with_rounded, size: 18),
                  onSelected: (v) {
                    setState(() => _isEditing = v);
                    widget.onToggleEditing!(v);
                  },
                ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        FilledButton.icon(
          key: const ValueKey('notes_add_button'),
          onPressed: _canMutate && !_busy ? _handleAddNote : null,
          icon: const Icon(Icons.add_comment_outlined),
          label: const Text('Add Note'),
        ),
        const SizedBox(height: 12),
        if (_notes.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(
              'No active notes on this post yet.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          )
        else
          for (var i = 0; i < _notes.length; i++)
            _buildNoteTile(context, i, _notes[i]),
      ],
    );
  }

  Widget _buildNoteTile(BuildContext context, int index, PostNoteItem note) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final preview = stripDTextForComicBubble(note.body);

    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 8),
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppStatusPill(
              label: '#${index + 1}',
              tone: AppStatusTone.primary,
              useMediumLabel: true,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: InkWell(
                onTap: () => widget.onSelectNote?.call(note),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      preview.isEmpty ? '(Empty note)' : preview,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'ID ${note.id} · (${note.x}, ${note.y}) ${note.width}×${note.height}'
                      '${note.creatorName.isNotEmpty ? ' · ${note.creatorName}' : ''}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            IconButton(
              key: ValueKey('note_history_button_${note.id}'),
              tooltip: 'Note history',
              onPressed: () {
                setState(() => _section = _NotesManagerSection.history);
                _loadHistory(noteId: note.id);
              },
              icon: const Icon(Icons.history_rounded, size: 20),
            ),
            if (_canMutate) ...[
              IconButton(
                key: ValueKey('note_edit_button_${note.id}'),
                tooltip: 'Edit note',
                onPressed: _busy ? null : () => _handleEditNote(note),
                icon: const Icon(Icons.edit_outlined, size: 20),
              ),
              IconButton(
                key: ValueKey('note_delete_button_${note.id}'),
                tooltip: 'Delete note',
                onPressed: _busy ? null : () => _handleDeleteNote(note),
                icon: Icon(
                  Icons.delete_outline,
                  size: 20,
                  color: colors.error,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildHistoryTab(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      selected: _historyNoteFilter == null,
                      label: const Text('All Post Notes'),
                      onSelected: (_) => _loadHistory(noteId: null),
                    ),
                    if (_historyNoteFilter != null)
                      ChoiceChip(
                        selected: true,
                        label: Text('Note #$_historyNoteFilter'),
                        onSelected: (_) {},
                      ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Refresh history',
                onPressed: _loadingHistory
                    ? null
                    : () => _loadHistory(noteId: _historyNoteFilter),
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
        ),
        Expanded(
          child: _loadingHistory
              ? const Center(child: CircularProgressIndicator())
              : _historyError != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      _historyError!,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.error,
                      ),
                    ),
                  ),
                )
              : _versions.isEmpty
              ? Center(
                  child: Text(
                    'No note revisions found.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  itemCount: _versions.length,
                  itemBuilder: (context, index) {
                    final v = _versions[index];
                    return Card(
                      elevation: 0,
                      margin: const EdgeInsets.only(bottom: 8),
                      color: colors.surfaceContainerLow,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  'Note #${v.noteId} · v${v.version}',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                AppStatusPill(
                                  label: v.isActive ? 'Active' : 'Deleted',
                                  tone: v.isActive
                                      ? AppStatusTone.secondary
                                      : AppStatusTone.error,
                                ),
                                const Spacer(),
                                if (_canMutate)
                                  TextButton.icon(
                                    key: ValueKey('note_version_revert_${v.id}'),
                                    onPressed: _busy
                                        ? null
                                        : () => _handleRevertVersion(v),
                                    icon: const Icon(
                                      Icons.restore_rounded,
                                      size: 18,
                                    ),
                                    label: const Text('Revert'),
                                  ),
                              ],
                            ),
                            Text(
                              'by ${v.updaterName ?? 'User #${v.updaterId}'} · '
                              '(${v.x}, ${v.y}) ${v.width}×${v.height}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              v.body.trim().isEmpty ? '(Empty body)' : v.body,
                              style: theme.textTheme.bodyMedium,
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildCopyTab(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        Text(
          'Copy all active notes from post #${widget.postId} onto another post '
          '(for example, a cleaner version or parent post).',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 12),
        if (widget.parentPostId != null) ...[
          Card(
            elevation: 0,
            color: colors.secondaryContainer,
            child: ListTile(
              leading: Icon(
                Icons.account_tree_outlined,
                color: colors.onSecondaryContainer,
              ),
              title: Text(
                'Copy to Parent Post #${widget.parentPostId}',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: colors.onSecondaryContainer,
                  fontWeight: FontWeight.w700,
                ),
              ),
              subtitle: Text(
                '1-tap shortcut for this post\'s parent',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSecondaryContainer,
                ),
              ),
              trailing: FilledButton(
                key: const ValueKey('copy_notes_parent_shortcut'),
                onPressed: !widget.account.isAnonymous && !_busy
                    ? () => _handleCopyNotes(widget.parentPostId)
                    : null,
                child: const Text('Copy'),
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        TextField(
          key: const ValueKey('copy_notes_target_field'),
          controller: _copyTargetController,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(
            labelText: 'Destination Post ID',
            hintText: 'e.g. 4005900',
            border: OutlineInputBorder(),
            prefixIcon: Icon(Icons.tag),
          ),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          key: const ValueKey('copy_notes_submit_button'),
          onPressed: !widget.account.isAnonymous && !_busy
              ? () => _handleCopyNotes(null)
              : null,
          icon: const Icon(Icons.copy_all_rounded),
          label: const Text('Copy Notes to Post'),
        ),
      ],
    );
  }

  Widget _buildTranslateTab(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        Card(
          elevation: 0,
          color: colors.surfaceContainerLow,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              'Per e621:translation guidelines, only English translations belong '
              'in notes. Enable Translation Check if accuracy needs review, or '
              'Partially Translated if text remains untranslated.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          key: const ValueKey('translate_check_switch'),
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          title: const Text('Translation Check'),
          subtitle: const Text(
            'Adds translation_check when accuracy needs review.',
          ),
          value: _translationCheck,
          onChanged: !widget.account.isAnonymous && !_busy
              ? (v) => setState(() => _translationCheck = v)
              : null,
        ),
        SwitchListTile(
          key: const ValueKey('translate_partial_switch'),
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          title: const Text('Partially Translated'),
          subtitle: const Text(
            'Marks post as partially_translated instead of fully translated.',
          ),
          value: _partiallyTranslated,
          onChanged: !widget.account.isAnonymous && !_busy
              ? (v) => setState(() => _partiallyTranslated = v)
              : null,
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          key: const ValueKey('translate_save_button'),
          onPressed: !widget.account.isAnonymous && !_busy
              ? _handleSaveTranslationStatus
              : null,
          icon: const Icon(Icons.check_rounded),
          label: const Text('Mark as Translated'),
        ),
      ],
    );
  }
}

class _NoteFormResult {
  const _NoteFormResult({
    required this.body,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  });

  final String body;
  final int x;
  final int y;
  final int width;
  final int height;
}

class _NoteEditorDialog extends StatefulWidget {
  const _NoteEditorDialog({
    required this.title,
    required this.initialBody,
    required this.initialX,
    required this.initialY,
    required this.initialWidth,
    required this.initialHeight,
    required this.imageWidth,
    required this.imageHeight,
  });

  final String title;
  final String initialBody;
  final int initialX;
  final int initialY;
  final int initialWidth;
  final int initialHeight;
  final int imageWidth;
  final int imageHeight;

  @override
  State<_NoteEditorDialog> createState() => _NoteEditorDialogState();
}

class _NoteEditorDialogState extends State<_NoteEditorDialog> {
  late final TextEditingController _bodyController;
  late final TextEditingController _xController;
  late final TextEditingController _yController;
  late final TextEditingController _wController;
  late final TextEditingController _hController;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    _bodyController = TextEditingController(text: widget.initialBody);
    _xController = TextEditingController(text: '${widget.initialX}');
    _yController = TextEditingController(text: '${widget.initialY}');
    _wController = TextEditingController(text: '${widget.initialWidth}');
    _hController = TextEditingController(text: '${widget.initialHeight}');
  }

  @override
  void dispose() {
    _bodyController.dispose();
    _xController.dispose();
    _yController.dispose();
    _wController.dispose();
    _hController.dispose();
    super.dispose();
  }

  void _insertTranslatorNoteSnippet() {
    final current = _bodyController.text;
    final spacer = current.isEmpty || current.endsWith(' ') ? '' : ' ';
    _bodyController.text = '$current$spacer[sub]TN: [/sub]';
    _bodyController.selection = TextSelection.collapsed(
      offset: _bodyController.text.length - '[/sub]'.length,
    );
  }

  void _submit() {
    final body = _bodyController.text.trim();
    if (body.isEmpty) {
      setState(() => _validationError = 'Note body cannot be empty.');
      return;
    }
    final x = int.tryParse(_xController.text.trim());
    final y = int.tryParse(_yController.text.trim());
    final w = int.tryParse(_wController.text.trim());
    final h = int.tryParse(_hController.text.trim());
    if (x == null || y == null || w == null || h == null || w <= 0 || h <= 0) {
      setState(
        () => _validationError = 'Enter valid positive coordinates and size.',
      );
      return;
    }
    final maxW = widget.imageWidth > 0 ? widget.imageWidth : w;
    final maxH = widget.imageHeight > 0 ? widget.imageHeight : h;
    final clampedW = w.clamp(1, maxW).toInt();
    final clampedH = h.clamp(1, maxH).toInt();
    final clampedX = x.clamp(0, math.max(0, maxW - clampedW)).toInt();
    final clampedY = y.clamp(0, math.max(0, maxH - clampedH)).toInt();

    Navigator.of(context).pop(
      _NoteFormResult(
        body: body,
        x: clampedX,
        y: clampedY,
        width: clampedW,
        height: clampedH,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ExpressiveDialog(
      icon: Icons.edit_note_rounded,
      title: widget.title,
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('note_editor_body_field'),
              controller: _bodyController,
              maxLines: 4,
              minLines: 2,
              decoration: const InputDecoration(
                labelText: 'Note text (DText supported)',
                hintText: 'English translation...',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: ActionChip(
                avatar: const Icon(Icons.notes_outlined, size: 16),
                label: const Text('Insert [sub]TN:[/sub]'),
                onPressed: _insertTranslatorNoteSnippet,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('note_editor_x_field'),
                    controller: _xController,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: 'X',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    key: const ValueKey('note_editor_y_field'),
                    controller: _yController,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: 'Y',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('note_editor_w_field'),
                    controller: _wController,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: 'Width',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    key: const ValueKey('note_editor_h_field'),
                    controller: _hController,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: 'Height',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
              ],
            ),
            if (_validationError != null) ...[
              const SizedBox(height: 8),
              Text(
                _validationError!,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: colors.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('note_editor_save_button'),
          onPressed: _submit,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
