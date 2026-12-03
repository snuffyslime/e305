import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/posts/post_summary.dart';

/// One post placed inside a justified edge-to-edge row grid.
@immutable
class PlacedJustifiedTile {
  const PlacedJustifiedTile({
    required this.post,
    required this.rowIndex,
    required this.geometry,
  });

  final PostSummary post;
  final int rowIndex;
  final SliverGridGeometry geometry;
}

/// Precomputed justified row layout where every full row spans 100% of the
/// available width with zero blank holes between posts while preserving natural
/// aspect ratios.
@immutable
class JustifiedGridLayout {
  JustifiedGridLayout({
    required this.items,
    required this.crossAxisCount,
    required this.mainAxisSpacing,
    required this.maxScrollOffset,
  });

  final List<PlacedJustifiedTile> items;
  final int crossAxisCount;
  final double mainAxisSpacing;
  final double maxScrollOffset;

  // Foldable panes can overlap along the scroll axis. Index the largest
  // trailing offset so a short tile cannot hide an earlier, taller neighbor.
  late final List<double> _prefixMaxTrailing = _buildTrailingIndex();

  List<double> _buildTrailingIndex() {
    final index = List<double>.filled(items.length, 0);
    var maxTrailing = 0.0;
    for (var i = 0; i < items.length; i++) {
      maxTrailing = math.max(
        maxTrailing,
        items[i].geometry.trailingScrollOffset,
      );
      index[i] = maxTrailing;
    }
    return index;
  }

  int _firstTileAt(
    double offset, {
    double spacing = 0,
    bool includeTouching = false,
  }) {
    var low = 0;
    var high = items.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      final trailing = _prefixMaxTrailing[mid] + spacing;
      if (trailing < offset || (!includeTouching && trailing == offset)) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low;
  }

  /// Finds tiles intersecting the given main-axis interval in layout order.
  Iterable<int> visibleTileIndices(double start, double end) sync* {
    if (end <= start) return;
    for (var i = _firstTileAt(start); i < items.length; i++) {
      final geometry = items[i].geometry;
      if (geometry.scrollOffset >= end) break;
      if (geometry.trailingScrollOffset > start) yield i;
    }
  }
}

/// Minimum clamped aspect ratio used inside justified rows so ultra-tall comic
/// strips stay wide enough for legibility and stat badges.
const double kJustifiedMinAspectRatio = 0.45;

/// Maximum clamped aspect ratio used inside justified rows so ultra-wide
/// banners stay tall enough to tap comfortably.
const double kJustifiedMaxAspectRatio = 2.8;

/// Computes a Google Photos / Flickr-style optimal justified row layout using
/// dynamic programming (Knuth-Plass row breaking).
///
/// - Preserves strict chronological post order (no reordering).
/// - Every full row fills `crossAxisExtent` edge-to-edge with zero vertical
///   gaps or holes.
/// - Every post keeps its natural aspect ratio (clamped only for extreme
///   dimensions outside `[0.45, 2.8]`).
/// - Uses [crossAxisCount] as the target density (average tiles per row).
JustifiedGridLayout computeJustifiedGridLayout({
  required List<PostSummary> posts,
  required int crossAxisCount,
  required double crossAxisExtent,
  double mainAxisSpacing = 3,
  double crossAxisSpacing = 3,
  bool forceSquare = false,
  double? hingeGapStart,
  double? hingeGapEnd,
}) {
  final n = posts.length;
  if (n == 0 || crossAxisCount <= 0 || crossAxisExtent <= 0) {
    return JustifiedGridLayout(
      items: const [],
      crossAxisCount: crossAxisCount,
      mainAxisSpacing: mainAxisSpacing,
      maxScrollOffset: 0,
    );
  }

  if (hingeGapStart != null &&
      hingeGapEnd != null &&
      crossAxisCount >= 2 &&
      hingeGapStart > 0 &&
      hingeGapEnd >= hingeGapStart &&
      hingeGapEnd < crossAxisExtent) {
    return _computeHingeSplitJustifiedGridLayout(
      posts: posts,
      crossAxisCount: crossAxisCount,
      crossAxisExtent: crossAxisExtent,
      mainAxisSpacing: mainAxisSpacing,
      crossAxisSpacing: crossAxisSpacing,
      forceSquare: forceSquare,
      hingeGapStart: hingeGapStart,
      hingeGapEnd: hingeGapEnd,
    );
  }

  // Uniform 1:1 square grid mode: exact `crossAxisCount` equal square tiles
  // per row, including incomplete final rows.
  if (forceSquare) {
    final tileSize = math.max(
      1.0,
      (crossAxisExtent - crossAxisSpacing * (crossAxisCount - 1)) /
          crossAxisCount,
    );
    final placed = <PlacedJustifiedTile>[];
    for (var i = 0; i < n; i++) {
      final row = i ~/ crossAxisCount;
      final col = i % crossAxisCount;
      final x = col * (tileSize + crossAxisSpacing);
      final y = row * (tileSize + mainAxisSpacing);
      final isRightEdge = col == crossAxisCount - 1;
      final width = isRightEdge
          ? math.max(1.0, crossAxisExtent - x)
          : tileSize;
      placed.add(
        PlacedJustifiedTile(
          post: posts[i],
          rowIndex: row,
          geometry: SliverGridGeometry(
            scrollOffset: y,
            crossAxisOffset: x,
            mainAxisExtent: tileSize,
            crossAxisExtent: width,
          ),
        ),
      );
    }
    final totalRows = (n + crossAxisCount - 1) ~/ crossAxisCount;
    final maxScrollOffset = totalRows > 0
        ? math.max(
            0.0,
            totalRows * tileSize + (totalRows - 1) * mainAxisSpacing,
          )
        : 0.0;
    return JustifiedGridLayout(
      items: List.unmodifiable(placed),
      crossAxisCount: crossAxisCount,
      mainAxisSpacing: mainAxisSpacing,
      maxScrollOffset: maxScrollOffset,
    );
  }

  final ratios = List<double>.generate(
    n,
    (i) => posts[i].displayAspectRatio
        .clamp(kJustifiedMinAspectRatio, kJustifiedMaxAspectRatio)
        .toDouble(),
    growable: false,
  );

  // Single-column feed: strictly 1 full-width post per row at natural aspect ratio.
  if (crossAxisCount == 1) {
    final placed = <PlacedJustifiedTile>[];
    var currentY = 0.0;
    for (var i = 0; i < n; i++) {
      final tileHeight = crossAxisExtent / ratios[i];
      placed.add(
        PlacedJustifiedTile(
          post: posts[i],
          rowIndex: i,
          geometry: SliverGridGeometry(
            scrollOffset: currentY,
            crossAxisOffset: 0,
            mainAxisExtent: tileHeight,
            crossAxisExtent: crossAxisExtent,
          ),
        ),
      );
      currentY += tileHeight + mainAxisSpacing;
    }
    return JustifiedGridLayout(
      items: List.unmodifiable(placed),
      crossAxisCount: 1,
      mainAxisSpacing: mainAxisSpacing,
      maxScrollOffset: math.max(0.0, currentY - mainAxisSpacing),
    );
  }

  // Target row height derived from the configured column density (`crossAxisCount`).
  final unitWidth = math.max(
    1.0,
    (crossAxisExtent - crossAxisSpacing * (crossAxisCount - 1)) /
        crossAxisCount,
  );
  final targetRowHeight = unitWidth * 1.05;
  final minRowHeight = targetRowHeight * 0.55;
  final maxRowHeight = targetRowHeight * 1.65;
  final maxLastRowStretchHeight = targetRowHeight * 1.45;
  final cappedLastRowHeight = targetRowHeight * 1.25;
  final maxItemsPerRow = math.max(crossAxisCount + 2, 3);
  final minTileWidth = math.min(unitWidth * 0.45, 76.0);

  // DP: dp[i] = minimum badness cost to lay out posts[i..n).
  final dp = List<double>.filled(n + 1, double.infinity);
  final nextBreak = List<int>.filled(n, n);
  dp[n] = 0.0;

  for (var i = n - 1; i >= 0; i--) {
    var sumR = 0.0;
    var minR = double.infinity;
    final maxJ = math.min(n, i + maxItemsPerRow);

    for (var j = i + 1; j <= maxJ; j++) {
      final count = j - i;
      final availWidth = crossAxisExtent - crossAxisSpacing * (count - 1);
      if (availWidth <= 1.0) break;

      final r = ratios[j - 1];
      sumR += r;
      if (r < minR) minR = r;

      final rowHeight = availWidth / sumR;
      final isLastRow = j == n;

      double rowCost;
      if (isLastRow && rowHeight > maxLastRowStretchHeight) {
        // Left-aligned incomplete final row: penalize slightly so DP prefers
        // balancing the last two rows when practical, without distorting earlier rows.
        final usedWidth =
            cappedLastRowHeight * sumR + crossAxisSpacing * (count - 1);
        final unfilledFraction =
            (1.0 - (usedWidth / crossAxisExtent)).clamp(0.0, 1.0);
        rowCost = 0.35 + unfilledFraction * 0.45;
      } else {
        final logRatio = math.log(rowHeight / targetRowHeight);
        rowCost = logRatio * logRatio;
        if (rowHeight < minRowHeight) {
          final deficit = (minRowHeight - rowHeight) / targetRowHeight;
          rowCost += deficit * 6.0;
        } else if (rowHeight > maxRowHeight) {
          final excess = (rowHeight - maxRowHeight) / targetRowHeight;
          rowCost += excess * 6.0;
        }
        if (count > 1 && rowHeight * minR < minTileWidth) {
          rowCost += 4.0;
        }
      }

      final candidate = rowCost + dp[j];
      if (candidate < dp[i]) {
        dp[i] = candidate;
        nextBreak[i] = j;
      }

      // Adding even more tiles will only make the row shorter.
      if (count > 1 && rowHeight < minRowHeight * 0.6) {
        break;
      }
    }
  }

  final placed = <PlacedJustifiedTile>[];
  var currentY = 0.0;
  var rowIndex = 0;
  var i = 0;

  while (i < n) {
    final j = nextBreak[i];
    final count = j - i;
    final availWidth = math.max(
      1.0,
      crossAxisExtent - crossAxisSpacing * (count - 1),
    );
    var sumR = 0.0;
    for (var k = i; k < j; k++) {
      sumR += ratios[k];
    }

    final justifiedHeight = availWidth / sumR;
    final isIncompleteLastRow =
        j == n && justifiedHeight > maxLastRowStretchHeight;
    final rowHeight = isIncompleteLastRow
        ? math.min(justifiedHeight, cappedLastRowHeight)
        : justifiedHeight;

    var currentX = 0.0;
    for (var k = i; k < j; k++) {
      final isRightEdgeTile = !isIncompleteLastRow && k == j - 1;
      final tileWidth = isRightEdgeTile
          ? math.max(1.0, crossAxisExtent - currentX)
          : rowHeight * ratios[k];

      placed.add(
        PlacedJustifiedTile(
          post: posts[k],
          rowIndex: rowIndex,
          geometry: SliverGridGeometry(
            scrollOffset: currentY,
            crossAxisOffset: currentX,
            mainAxisExtent: rowHeight,
            crossAxisExtent: tileWidth,
          ),
        ),
      );
      currentX += tileWidth + crossAxisSpacing;
    }

    currentY += rowHeight + mainAxisSpacing;
    rowIndex++;
    i = j;
  }

  final maxScrollOffset = currentY > 0
      ? math.max(0.0, currentY - mainAxisSpacing)
      : 0.0;

  return JustifiedGridLayout(
    items: List.unmodifiable(placed),
    crossAxisCount: crossAxisCount,
    mainAxisSpacing: mainAxisSpacing,
    maxScrollOffset: maxScrollOffset,
  );
}

JustifiedGridLayout _computeHingeSplitJustifiedGridLayout({
  required List<PostSummary> posts,
  required int crossAxisCount,
  required double crossAxisExtent,
  required double mainAxisSpacing,
  required double crossAxisSpacing,
  required bool forceSquare,
  required double hingeGapStart,
  required double hingeGapEnd,
}) {
  final n = posts.length;
  final leftPaneWidth = hingeGapStart;
  final rightPaneStart = hingeGapEnd;
  final rightPaneWidth = math.max(1.0, crossAxisExtent - rightPaneStart);
  final totalPaneWidth = leftPaneWidth + rightPaneWidth;
  final leftCols = (crossAxisCount * leftPaneWidth / totalPaneWidth)
      .round()
      .clamp(1, crossAxisCount - 1);
  final rightCols = math.max(1, crossAxisCount - leftCols);

  final placed = <PlacedJustifiedTile>[];
  var leftY = 0.0;
  var rightY = 0.0;
  var rowIndex = 0;

  if (forceSquare) {
    final leftTileSize = math.max(
      1.0,
      (leftPaneWidth - crossAxisSpacing * (leftCols - 1)) / leftCols,
    );
    final rightTileSize = math.max(
      1.0,
      (rightPaneWidth - crossAxisSpacing * (rightCols - 1)) / rightCols,
    );
    var i = 0;
    while (i < n) {
      final useLeft = leftY <= rightY;
      final paneY = useLeft ? leftY : rightY;
      final paneX = useLeft ? 0.0 : rightPaneStart;
      final paneWidth = useLeft ? leftPaneWidth : rightPaneWidth;
      final paneCols = useLeft ? leftCols : rightCols;
      final tileSize = useLeft ? leftTileSize : rightTileSize;
      final count = math.min(paneCols, n - i);

      var currentX = paneX;
      for (var col = 0; col < count; col++) {
        final isRightEdge = col == paneCols - 1;
        final width = isRightEdge
            ? math.max(1.0, paneX + paneWidth - currentX)
            : tileSize;
        placed.add(
          PlacedJustifiedTile(
            post: posts[i + col],
            rowIndex: rowIndex,
            geometry: SliverGridGeometry(
              scrollOffset: paneY,
              crossAxisOffset: currentX,
              mainAxisExtent: tileSize,
              crossAxisExtent: width,
            ),
          ),
        );
        currentX += width + crossAxisSpacing;
      }

      if (useLeft) {
        leftY += tileSize + mainAxisSpacing;
      } else {
        rightY += tileSize + mainAxisSpacing;
      }
      rowIndex++;
      i += count;
    }

    final maxScrollOffset = math.max(
      0.0,
      math.max(leftY, rightY) - mainAxisSpacing,
    );
    return JustifiedGridLayout(
      items: List.unmodifiable(placed),
      crossAxisCount: crossAxisCount,
      mainAxisSpacing: mainAxisSpacing,
      maxScrollOffset: maxScrollOffset,
    );
  }

  final ratios = List<double>.generate(
    n,
    (i) => posts[i].displayAspectRatio
        .clamp(kJustifiedMinAspectRatio, kJustifiedMaxAspectRatio)
        .toDouble(),
    growable: false,
  );

  final unitWidth = math.max(
    1.0,
    (totalPaneWidth - crossAxisSpacing * (crossAxisCount - 2)) / crossAxisCount,
  );
  final targetRowHeight = unitWidth * 1.05;
  final minRowHeight = targetRowHeight * 0.55;
  final maxRowHeight = targetRowHeight * 1.65;
  final maxLastRowStretchHeight = targetRowHeight * 1.45;
  final cappedLastRowHeight = targetRowHeight * 1.25;
  final minTileWidth = math.min(unitWidth * 0.45, 76.0);

  var i = 0;
  while (i < n) {
    final useLeft = leftY <= rightY;
    final paneY = useLeft ? leftY : rightY;
    final paneX = useLeft ? 0.0 : rightPaneStart;
    final paneWidth = useLeft ? leftPaneWidth : rightPaneWidth;
    final paneCols = useLeft ? leftCols : rightCols;
    final maxItems = math.max(paneCols + 2, 2);
    final maxJ = math.min(n, i + maxItems);

    var bestJ = i + 1;
    var bestCost = double.infinity;
    var sumR = 0.0;
    var minR = double.infinity;

    for (var j = i + 1; j <= maxJ; j++) {
      final count = j - i;
      final availWidth = paneWidth - crossAxisSpacing * (count - 1);
      if (availWidth <= 1.0) break;

      final r = ratios[j - 1];
      sumR += r;
      if (r < minR) minR = r;

      final rowHeight = availWidth / sumR;
      final isLastRow = j == n;

      double rowCost;
      if (isLastRow && rowHeight > maxLastRowStretchHeight) {
        final usedWidth =
            cappedLastRowHeight * sumR + crossAxisSpacing * (count - 1);
        final unfilledFraction =
            (1.0 - (usedWidth / paneWidth)).clamp(0.0, 1.0);
        rowCost = 0.35 + unfilledFraction * 0.45;
      } else {
        final logRatio = math.log(rowHeight / targetRowHeight);
        rowCost = logRatio * logRatio;
        if (rowHeight < minRowHeight) {
          final deficit = (minRowHeight - rowHeight) / targetRowHeight;
          rowCost += deficit * 6.0;
        } else if (rowHeight > maxRowHeight) {
          final excess = (rowHeight - maxRowHeight) / targetRowHeight;
          rowCost += excess * 6.0;
        }
        if (count > 1 && rowHeight * minR < minTileWidth) {
          rowCost += 4.0;
        }
      }

      if (rowCost < bestCost) {
        bestCost = rowCost;
        bestJ = j;
      }

      if (count > 1 && rowHeight < minRowHeight * 0.6) {
        break;
      }
    }

    final count = bestJ - i;
    final availWidth = math.max(
      1.0,
      paneWidth - crossAxisSpacing * (count - 1),
    );
    var rowSumR = 0.0;
    for (var k = i; k < bestJ; k++) {
      rowSumR += ratios[k];
    }
    final justifiedHeight = availWidth / rowSumR;
    final isIncompleteLastRow =
        bestJ == n && justifiedHeight > maxLastRowStretchHeight;
    final rowHeight = isIncompleteLastRow
        ? math.min(justifiedHeight, cappedLastRowHeight)
        : justifiedHeight;

    var currentX = paneX;
    for (var k = i; k < bestJ; k++) {
      final isRightEdgeTile = !isIncompleteLastRow && k == bestJ - 1;
      final tileWidth = isRightEdgeTile
          ? math.max(1.0, paneX + paneWidth - currentX)
          : rowHeight * ratios[k];
      placed.add(
        PlacedJustifiedTile(
          post: posts[k],
          rowIndex: rowIndex,
          geometry: SliverGridGeometry(
            scrollOffset: paneY,
            crossAxisOffset: currentX,
            mainAxisExtent: rowHeight,
            crossAxisExtent: tileWidth,
          ),
        ),
      );
      currentX += tileWidth + crossAxisSpacing;
    }

    if (useLeft) {
      leftY += rowHeight + mainAxisSpacing;
    } else {
      rightY += rowHeight + mainAxisSpacing;
    }
    rowIndex++;
    i = bestJ;
  }

  final maxScrollOffset = math.max(
    0.0,
    math.max(leftY, rightY) - mainAxisSpacing,
  );
  return JustifiedGridLayout(
    items: List.unmodifiable(placed),
    crossAxisCount: crossAxisCount,
    mainAxisSpacing: mainAxisSpacing,
    maxScrollOffset: maxScrollOffset,
  );
}

/// Incrementally extends [previous] when [posts] strictly appends new items
/// after the already-laid-out prefix without changing geometry parameters.
///
/// Reuses all finalized earlier rows verbatim (zero scroll-offset drift above
/// the viewport and O(added) work instead of re-running full Knuth-Plass DP
/// from index 0). Returns `null` when incremental append is not applicable so
/// callers fall back to [computeJustifiedGridLayout].
JustifiedGridLayout? appendJustifiedGridLayout({
  required JustifiedGridLayout previous,
  required List<PostSummary> posts,
  required int crossAxisCount,
  required double crossAxisExtent,
  double mainAxisSpacing = 3,
  double crossAxisSpacing = 3,
  bool forceSquare = false,
  double? hingeGapStart,
  double? hingeGapEnd,
}) {
  final oldCount = previous.items.length;
  final n = posts.length;
  if (oldCount == 0 ||
      n <= oldCount ||
      crossAxisCount <= 0 ||
      crossAxisExtent <= 0 ||
      hingeGapStart != null ||
      hingeGapEnd != null) {
    return null;
  }

  if (forceSquare) {
    final tileSize = math.max(
      1.0,
      (crossAxisExtent - crossAxisSpacing * (crossAxisCount - 1)) /
          crossAxisCount,
    );
    final placed = List<PlacedJustifiedTile>.of(previous.items);
    for (var i = oldCount; i < n; i++) {
      final row = i ~/ crossAxisCount;
      final col = i % crossAxisCount;
      final x = col * (tileSize + crossAxisSpacing);
      final y = row * (tileSize + mainAxisSpacing);
      final isRightEdge = col == crossAxisCount - 1;
      final width = isRightEdge
          ? math.max(1.0, crossAxisExtent - x)
          : tileSize;
      placed.add(
        PlacedJustifiedTile(
          post: posts[i],
          rowIndex: row,
          geometry: SliverGridGeometry(
            scrollOffset: y,
            crossAxisOffset: x,
            mainAxisExtent: tileSize,
            crossAxisExtent: width,
          ),
        ),
      );
    }
    final totalRows = (n + crossAxisCount - 1) ~/ crossAxisCount;
    final maxScrollOffset = totalRows > 0
        ? math.max(
            0.0,
            totalRows * tileSize + (totalRows - 1) * mainAxisSpacing,
          )
        : 0.0;
    return JustifiedGridLayout(
      items: List.unmodifiable(placed),
      crossAxisCount: crossAxisCount,
      mainAxisSpacing: mainAxisSpacing,
      maxScrollOffset: maxScrollOffset,
    );
  }

  if (crossAxisCount == 1) {
    final placed = List<PlacedJustifiedTile>.of(previous.items);
    var currentY = previous.maxScrollOffset + mainAxisSpacing;
    for (var i = oldCount; i < n; i++) {
      final ratio = posts[i].displayAspectRatio
          .clamp(kJustifiedMinAspectRatio, kJustifiedMaxAspectRatio)
          .toDouble();
      final tileHeight = crossAxisExtent / ratio;
      placed.add(
        PlacedJustifiedTile(
          post: posts[i],
          rowIndex: i,
          geometry: SliverGridGeometry(
            scrollOffset: currentY,
            crossAxisOffset: 0,
            mainAxisExtent: tileHeight,
            crossAxisExtent: crossAxisExtent,
          ),
        ),
      );
      currentY += tileHeight + mainAxisSpacing;
    }
    return JustifiedGridLayout(
      items: List.unmodifiable(placed),
      crossAxisCount: 1,
      mainAxisSpacing: mainAxisSpacing,
      maxScrollOffset: math.max(0.0, currentY - mainAxisSpacing),
    );
  }

  // Justified Knuth-Plass: keep every finalized row before the previous tail
  // row verbatim, and only re-run DP on the tail row + newly appended items.
  final lastRowIndex = previous.items.last.rowIndex;
  var tailStartIndex = oldCount - 1;
  while (tailStartIndex > 0 &&
      previous.items[tailStartIndex - 1].rowIndex == lastRowIndex) {
    tailStartIndex--;
  }
  if (tailStartIndex == 0) {
    return null;
  }

  final tailStartY = previous.items[tailStartIndex].geometry.scrollOffset;
  final tailLayout = computeJustifiedGridLayout(
    posts: posts.sublist(tailStartIndex),
    crossAxisCount: crossAxisCount,
    crossAxisExtent: crossAxisExtent,
    mainAxisSpacing: mainAxisSpacing,
    crossAxisSpacing: crossAxisSpacing,
    forceSquare: false,
  );

  final placed = <PlacedJustifiedTile>[
    ...previous.items.sublist(0, tailStartIndex),
    for (final tile in tailLayout.items)
      PlacedJustifiedTile(
        post: tile.post,
        rowIndex: lastRowIndex + tile.rowIndex,
        geometry: SliverGridGeometry(
          scrollOffset: tailStartY + tile.geometry.scrollOffset,
          crossAxisOffset: tile.geometry.crossAxisOffset,
          mainAxisExtent: tile.geometry.mainAxisExtent,
          crossAxisExtent: tile.geometry.crossAxisExtent,
        ),
      ),
  ];

  return JustifiedGridLayout(
    items: List.unmodifiable(placed),
    crossAxisCount: crossAxisCount,
    mainAxisSpacing: mainAxisSpacing,
    maxScrollOffset: tailStartY + tailLayout.maxScrollOffset,
  );
}

/// Sliver grid laying out posts in justified edge-to-edge rows with zero
/// inter-post holes and preserved natural aspect ratios.
///
/// Memoizes [JustifiedGridLayout] across scroll frames inside its state so
/// scrolling executes zero Knuth-Plass DP work.
class SliverJustifiedPostGrid extends StatefulWidget {
  const SliverJustifiedPostGrid({
    super.key,
    required this.posts,
    required this.crossAxisCount,
    required this.itemBuilder,
    this.crossAxisExtent,
    this.mainAxisSpacing = 3,
    this.crossAxisSpacing = 3,
    this.forceSquare = false,
    this.hingeGapStart,
    this.hingeGapEnd,
    this.onLayoutComputed,
  });

  /// Diagnostic counter incremented only when [SliverJustifiedPostGrid] runs a
  /// fresh full [computeJustifiedGridLayout] pass on a cache miss.
  @visibleForTesting
  static int debugLayoutComputeCount = 0;

  /// Diagnostic counter incremented when [SliverJustifiedPostGrid] extends an
  /// existing layout via the O(added) [appendJustifiedGridLayout] fast-path.
  @visibleForTesting
  static int debugIncrementalAppendCount = 0;

  final List<PostSummary> posts;
  final int crossAxisCount;
  final double? crossAxisExtent;
  final double mainAxisSpacing;
  final double crossAxisSpacing;
  final bool forceSquare;
  final double? hingeGapStart;
  final double? hingeGapEnd;
  final Widget Function(BuildContext context, PostSummary post) itemBuilder;
  final ValueChanged<JustifiedGridLayout>? onLayoutComputed;

  @override
  State<SliverJustifiedPostGrid> createState() =>
      _SliverJustifiedPostGridState();
}

class _SliverJustifiedPostGridState extends State<SliverJustifiedPostGrid> {
  final _JustifiedGridLayoutCache _layoutCache = _JustifiedGridLayoutCache();

  @override
  Widget build(BuildContext context) {
    final posts = widget.posts;
    return SliverGrid(
      delegate: SliverChildBuilderDelegate(
        (context, index) => widget.itemBuilder(context, posts[index]),
        childCount: posts.length,
        addAutomaticKeepAlives: false,
      ),
      gridDelegate: _JustifiedPostGridDelegate(
        cache: _layoutCache,
        posts: posts,
        crossAxisCount: widget.crossAxisCount,
        crossAxisExtent: widget.crossAxisExtent,
        mainAxisSpacing: widget.mainAxisSpacing,
        crossAxisSpacing: widget.crossAxisSpacing,
        forceSquare: widget.forceSquare,
        hingeGapStart: widget.hingeGapStart,
        hingeGapEnd: widget.hingeGapEnd,
        onLayoutComputed: widget.onLayoutComputed,
      ),
    );
  }
}

class _JustifiedGridLayoutCache {
  List<PostSummary>? _posts;
  int? _crossAxisCount;
  double? _crossAxisExtent;
  double? _mainAxisSpacing;
  double? _crossAxisSpacing;
  bool? _forceSquare;
  double? _hingeGapStart;
  double? _hingeGapEnd;
  JustifiedGridLayout? _layout;
  _JustifiedPostSliverLayout? _sliverLayout;

  _JustifiedPostSliverLayout getOrCompute({
    required List<PostSummary> posts,
    required int crossAxisCount,
    required double crossAxisExtent,
    required double mainAxisSpacing,
    required double crossAxisSpacing,
    required bool forceSquare,
    double? hingeGapStart,
    double? hingeGapEnd,
    ValueChanged<JustifiedGridLayout>? onLayoutComputed,
  }) {
    final cachedSliver = _sliverLayout;
    final cachedLayout = _layout;
    if (cachedSliver != null &&
        cachedLayout != null &&
        _crossAxisCount == crossAxisCount &&
        _crossAxisExtent == crossAxisExtent &&
        _mainAxisSpacing == mainAxisSpacing &&
        _crossAxisSpacing == crossAxisSpacing &&
        _forceSquare == forceSquare &&
        _hingeGapStart == hingeGapStart &&
        _hingeGapEnd == hingeGapEnd) {
      if (identical(_posts, posts)) {
        return cachedSliver;
      }
      if (_posts != null &&
          _samePostGeometry(_posts!, posts, forceSquare: forceSquare)) {
        _posts = posts;
        return cachedSliver;
      }
      if (_posts != null &&
          posts.length > _posts!.length &&
          _samePrefixGeometry(_posts!, posts, forceSquare: forceSquare)) {
        final appended = appendJustifiedGridLayout(
          previous: cachedLayout,
          posts: posts,
          crossAxisCount: crossAxisCount,
          crossAxisExtent: crossAxisExtent,
          mainAxisSpacing: mainAxisSpacing,
          crossAxisSpacing: crossAxisSpacing,
          forceSquare: forceSquare,
          hingeGapStart: hingeGapStart,
          hingeGapEnd: hingeGapEnd,
        );
        if (appended != null) {
          SliverJustifiedPostGrid.debugIncrementalAppendCount++;
          final sliverLayout = _JustifiedPostSliverLayout(appended);
          _posts = posts;
          _layout = appended;
          _sliverLayout = sliverLayout;
          onLayoutComputed?.call(appended);
          return sliverLayout;
        }
      }
    }

    SliverJustifiedPostGrid.debugLayoutComputeCount++;
    final layout = computeJustifiedGridLayout(
      posts: posts,
      crossAxisCount: crossAxisCount,
      crossAxisExtent: crossAxisExtent,
      mainAxisSpacing: mainAxisSpacing,
      crossAxisSpacing: crossAxisSpacing,
      forceSquare: forceSquare,
      hingeGapStart: hingeGapStart,
      hingeGapEnd: hingeGapEnd,
    );
    final sliverLayout = _JustifiedPostSliverLayout(layout);
    _posts = posts;
    _crossAxisCount = crossAxisCount;
    _crossAxisExtent = crossAxisExtent;
    _mainAxisSpacing = mainAxisSpacing;
    _crossAxisSpacing = crossAxisSpacing;
    _forceSquare = forceSquare;
    _hingeGapStart = hingeGapStart;
    _hingeGapEnd = hingeGapEnd;
    _layout = layout;
    _sliverLayout = sliverLayout;
    onLayoutComputed?.call(layout);
    return sliverLayout;
  }

  static bool _samePostGeometry(
    List<PostSummary> a,
    List<PostSummary> b, {
    required bool forceSquare,
  }) {
    if (a.length != b.length) return false;
    return _samePrefixGeometry(a, b, forceSquare: forceSquare);
  }

  static bool _samePrefixGeometry(
    List<PostSummary> prefix,
    List<PostSummary> full, {
    required bool forceSquare,
  }) {
    if (prefix.length > full.length) return false;
    if (forceSquare) {
      for (var i = 0; i < prefix.length; i++) {
        if (prefix[i].id != full[i].id) return false;
      }
      return true;
    }
    for (var i = 0; i < prefix.length; i++) {
      if (prefix[i].id != full[i].id ||
          prefix[i].displayAspectRatio != full[i].displayAspectRatio) {
        return false;
      }
    }
    return true;
  }
}

class _JustifiedPostGridDelegate extends SliverGridDelegate {
  const _JustifiedPostGridDelegate({
    required this.cache,
    required this.posts,
    required this.crossAxisCount,
    required this.crossAxisExtent,
    required this.mainAxisSpacing,
    required this.crossAxisSpacing,
    required this.forceSquare,
    required this.hingeGapStart,
    required this.hingeGapEnd,
    required this.onLayoutComputed,
  });

  final _JustifiedGridLayoutCache cache;
  final List<PostSummary> posts;
  final int crossAxisCount;
  final double? crossAxisExtent;
  final double mainAxisSpacing;
  final double crossAxisSpacing;
  final bool forceSquare;
  final double? hingeGapStart;
  final double? hingeGapEnd;
  final ValueChanged<JustifiedGridLayout>? onLayoutComputed;

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) {
    final effectiveExtent = constraints.crossAxisExtent > 0
        ? constraints.crossAxisExtent
        : (crossAxisExtent ?? 0.0);
    return cache.getOrCompute(
      posts: posts,
      crossAxisCount: crossAxisCount,
      crossAxisExtent: effectiveExtent,
      mainAxisSpacing: mainAxisSpacing,
      crossAxisSpacing: crossAxisSpacing,
      forceSquare: forceSquare,
      hingeGapStart: hingeGapStart,
      hingeGapEnd: hingeGapEnd,
      onLayoutComputed: onLayoutComputed,
    );
  }

  @override
  bool shouldRelayout(covariant _JustifiedPostGridDelegate oldDelegate) {
    if (!identical(oldDelegate.cache, cache) ||
        oldDelegate.crossAxisCount != crossAxisCount ||
        oldDelegate.crossAxisExtent != crossAxisExtent ||
        oldDelegate.mainAxisSpacing != mainAxisSpacing ||
        oldDelegate.crossAxisSpacing != crossAxisSpacing ||
        oldDelegate.forceSquare != forceSquare ||
        oldDelegate.hingeGapStart != hingeGapStart ||
        oldDelegate.hingeGapEnd != hingeGapEnd) {
      return true;
    }
    if (identical(oldDelegate.posts, posts)) return false;
    return !_JustifiedGridLayoutCache._samePostGeometry(
      oldDelegate.posts,
      posts,
      forceSquare: forceSquare,
    );
  }
}

class _JustifiedPostSliverLayout extends SliverGridLayout {
  const _JustifiedPostSliverLayout(this.layout);

  final JustifiedGridLayout layout;

  @override
  double computeMaxScrollOffset(int childCount) => layout.maxScrollOffset;

  @override
  SliverGridGeometry getGeometryForChildIndex(int index) {
    if (index < 0 || index >= layout.items.length) {
      return SliverGridGeometry(
        scrollOffset: layout.maxScrollOffset,
        crossAxisOffset: 0,
        mainAxisExtent: 0,
        crossAxisExtent: 0,
      );
    }
    return layout.items[index].geometry;
  }

  @override
  int getMinChildIndexForScrollOffset(double scrollOffset) =>
      layout._firstTileAt(
        scrollOffset,
        spacing: layout.mainAxisSpacing,
        includeTouching: true,
      );

  @override
  int getMaxChildIndexForScrollOffset(double scrollOffset) {
    final items = layout.items;
    if (items.isEmpty) return 0;
    var low = 0;
    var high = items.length - 1;
    var result = 0;
    while (low <= high) {
      final mid = (low + high) >> 1;
      if (items[mid].geometry.scrollOffset <= scrollOffset) {
        result = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    return result;
  }
}
