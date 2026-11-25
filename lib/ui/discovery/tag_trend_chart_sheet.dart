import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/discovery/trends_and_popular_api.dart';
import '../../data/posts/post_detail.dart';
import '../post_viewer/tag_category_colors.dart';
import '../widgets/expressive_ui.dart';

/// Opens an adaptive Material 3 Expressive bottom sheet (compact viewports) or
/// centered dialog (wide viewports) displaying a tag's historical search volume
/// sparkline fetched from `GET /search_trends/track.json?tag=...`.
Future<void> showTagTrendChartSheet({
  required BuildContext context,
  required E621ApiClient apiClient,
  required SiteAccount account,
  required String tag,
  PostTagCategory? category,
  String? prettyName,
  void Function(String tag)? onSearchTag,
  Future<void> Function(String tag)? onFollowTag,
  TrendsAndPopularApi? api,
}) {
  final screenSize = MediaQuery.sizeOf(context);
  final isDialog =
      screenSize.width >= 600.0 || verticalHingeBounds(context) != null;

  return showAdaptiveModalSheet<void>(
    context: context,
    maxDialogWidth: 540,
    bottomSheetHeightFactor: null,
    builder: (sheetContext) => _TagTrendChartSheetBody(
      api: api ?? TrendsAndPopularApi(apiClient),
      account: account,
      tag: tag,
      category: category,
      prettyName: prettyName,
      onSearchTag: onSearchTag,
      onFollowTag: onFollowTag,
      isDialog: isDialog,
    ),
  );
}

class _TagTrendChartSheetBody extends StatefulWidget {
  const _TagTrendChartSheetBody({
    required this.api,
    required this.account,
    required this.tag,
    required this.isDialog,
    this.category,
    this.prettyName,
    this.onSearchTag,
    this.onFollowTag,
  });

  final TrendsAndPopularApi api;
  final SiteAccount account;
  final String tag;
  final PostTagCategory? category;
  final String? prettyName;
  final void Function(String tag)? onSearchTag;
  final Future<void> Function(String tag)? onFollowTag;
  final bool isDialog;

  @override
  State<_TagTrendChartSheetBody> createState() =>
      _TagTrendChartSheetBodyState();
}

class _TagTrendChartSheetBodyState extends State<_TagTrendChartSheetBody> {
  CancelToken? _cancelToken;
  List<TrackedSearchTrendPoint> _points = const [];
  bool _isLoading = true;
  String? _error;
  int? _selectedIndex;
  bool _isFollowingBusy = false;

  @override
  void initState() {
    super.initState();
    _loadTrend();
  }

  @override
  void dispose() {
    _cancelToken?.cancel('Disposed');
    super.dispose();
  }

  Future<void> _loadTrend() async {
    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isLoading = true;
      _error = null;
      _selectedIndex = null;
    });

    try {
      final points = await widget.api.fetchTrackedSearchTrend(
        account: widget.account,
        tag: widget.tag,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _points = points;
        _isLoading = false;
      });
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = error.message;
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = 'Could not load search trend history.';
        _isLoading = false;
      });
    }
  }

  void _handleSearchTag() {
    Navigator.of(context).pop();
    widget.onSearchTag?.call(widget.tag);
  }

  Future<void> _handleFollowTag() async {
    final onFollow = widget.onFollowTag;
    if (onFollow == null || _isFollowingBusy) return;
    setState(() => _isFollowingBusy = true);
    try {
      await onFollow(widget.tag);
    } finally {
      if (mounted) setState(() => _isFollowingBusy = false);
    }
  }

  void _updateScrubIndex(double dx, double width) {
    if (_points.isEmpty || width <= 0) return;
    if (_points.length == 1) {
      setState(() => _selectedIndex = 0);
      return;
    }
    const horizontalInset = TagTrendSparklinePainter.horizontalPadding;
    final usableWidth = math.max(1.0, width - horizontalInset * 2);
    final fraction = ((dx - horizontalInset) / usableWidth).clamp(0.0, 1.0);
    final idx = (fraction * (_points.length - 1)).round();
    if (_selectedIndex != idx) {
      setState(() => _selectedIndex = idx);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accentColor = widget.category != null
        ? tagCategoryColor(widget.category!, theme.brightness)
        : colors.primary;

    final displayTitle = (widget.prettyName?.trim().isNotEmpty ?? false)
        ? widget.prettyName!.trim()
        : widget.tag.replaceAll('_', ' ');
    final subtitleText = displayTitle != widget.tag
        ? '${widget.tag} · ${_dateRangeSubtitle()}'
        : _dateRangeSubtitle();

    return SafeArea(
      top: widget.isDialog,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          16,
          widget.isDialog ? 16 : 8,
          16,
          16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ExpressiveHeaderBar(
              padding: EdgeInsets.zero,
              icon: Icons.show_chart_rounded,
              title: displayTitle,
              subtitle: subtitleText,
              badgeLabel: widget.category?.label,
              iconBackgroundColor: accentColor.withValues(alpha: 0.14),
              iconColor: accentColor,
              trailing: [
                if (widget.isDialog)
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            _buildBody(theme, colors, accentColor),
            const SizedBox(height: 16),
            LayoutBuilder(
              builder: (context, constraints) {
                final textScale =
                    MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
                final stackButtons =
                    widget.onFollowTag != null &&
                    constraints.maxWidth < 380 &&
                    textScale >= 1.5;
                final followBtn = widget.onFollowTag == null
                    ? null
                    : OutlinedButton.icon(
                        key: const ValueKey('tag_trend_chart_follow_button'),
                        onPressed: _isFollowingBusy ? null : _handleFollowTag,
                        icon: const Icon(
                          Icons.bookmark_add_outlined,
                          size: 18,
                        ),
                        label: const Text('Follow'),
                      );
                final searchBtn = FilledButton.icon(
                  key: const ValueKey('tag_trend_chart_search_cta'),
                  onPressed: widget.onSearchTag != null
                      ? _handleSearchTag
                      : null,
                  icon: const Icon(Icons.search_rounded),
                  label: const Text('Search this tag'),
                );
                if (stackButtons) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      followBtn!,
                      const SizedBox(height: 8),
                      searchBtn,
                    ],
                  );
                }
                return Row(
                  children: [
                    if (followBtn != null) ...[
                      followBtn,
                      const SizedBox(width: 8),
                    ],
                    Expanded(child: searchBtn),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(ThemeData theme, ColorScheme colors, Color accentColor) {
    if (_isLoading) {
      return Container(
        height: 220,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: colors.surfaceContainerLow,
          borderRadius: BorderRadius.circular(20),
          border: Border.fromBorderSide(amoledHairlineBorderSide(context)),
        ),
        child: const CircularProgressIndicator(),
      );
    }

    if (_error != null) {
      return ExpressiveBannerCard(
        tone: ExpressiveBannerTone.error,
        padding: const EdgeInsets.all(16),
        message: _error!,
        action: FilledButton.tonalIcon(
          key: const ValueKey('tag_trend_chart_retry'),
          onPressed: _loadTrend,
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: const Text('Retry'),
        ),
      );
    }

    if (_points.isEmpty) {
      return Card(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: colors.surfaceContainerLow,
        child: const Padding(
          padding: EdgeInsets.all(24),
          child: ExpressiveEmptyState(
            icon: Icons.timeline_rounded,
            title: 'No trend history available for this tag yet.',
          ),
        ),
      );
    }

    final stats = _TrendStats.fromPoints(_points);
    final selectedPoint =
        _selectedIndex != null &&
            _selectedIndex! >= 0 &&
            _selectedIndex! < _points.length
        ? _points[_selectedIndex!]
        : null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(20),
            border: Border.fromBorderSide(
              isAmoledDarkTheme(context)
                  ? amoledHairlineBorderSide(context)
                  : BorderSide(
                      color: colors.outlineVariant.withValues(alpha: 0.45),
                    ),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  Text(
                    selectedPoint != null
                        ? '${_formatMonthDay(selectedPoint.day)} · ${formatGroupedInt(selectedPoint.count)} searches'
                        : 'Daily search volume',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: selectedPoint != null
                          ? accentColor
                          : colors.onSurfaceVariant,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    'Max ${formatCompactCount(stats.peakCount)}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              LayoutBuilder(
                builder: (context, constraints) {
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (details) => _updateScrubIndex(
                      details.localPosition.dx,
                      constraints.maxWidth,
                    ),
                    onHorizontalDragStart: (details) => _updateScrubIndex(
                      details.localPosition.dx,
                      constraints.maxWidth,
                    ),
                    onHorizontalDragUpdate: (details) => _updateScrubIndex(
                      details.localPosition.dx,
                      constraints.maxWidth,
                    ),
                    onHorizontalDragEnd: (_) =>
                        setState(() => _selectedIndex = null),
                    child: SizedBox(
                      height: 156,
                      width: double.infinity,
                      child: CustomPaint(
                        key: const ValueKey('tag_trend_sparkline_paint'),
                        painter: TagTrendSparklinePainter(
                          points: _points,
                          lineColor: accentColor,
                          gridColor: colors.outlineVariant.withValues(
                            alpha: 0.35,
                          ),
                          dotBorderColor: colors.surfaceContainerLow,
                          peakIndex: stats.peakIndex,
                          selectedIndex: _selectedIndex,
                        ),
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 8),
              _buildDateAxisLabels(theme, colors),
            ],
          ),
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final textScale =
                MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
            final stackCards =
                constraints.maxWidth < 360 ||
                (textScale >= 1.5 && constraints.maxWidth < 460);
            final peakCard = AppMetricCard(
              key: const ValueKey('tag_trend_stat_peak'),
              label: 'Peak',
              value: formatGroupedInt(stats.peakCount),
              subtitle: _formatMonthDay(stats.peakDay),
              accentDotColor: accentColor,
              compact: true,
            );
            final latestCard = AppMetricCard(
              key: const ValueKey('tag_trend_stat_latest'),
              label: 'Latest',
              value: formatGroupedInt(stats.latestCount),
              subtitle: _formatMonthDay(stats.latestDay),
              accentDotColor: colors.secondary,
              compact: true,
            );
            final avgCard = AppMetricCard(
              key: const ValueKey('tag_trend_stat_average'),
              label: 'Average',
              value: formatGroupedInt(stats.averageCount),
              subtitle: '${_points.length}d tracked',
              accentDotColor: colors.tertiary,
              compact: true,
            );
            if (stackCards) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  peakCard,
                  const SizedBox(height: 8),
                  latestCard,
                  const SizedBox(height: 8),
                  avgCard,
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: peakCard),
                const SizedBox(width: 8),
                Expanded(child: latestCard),
                const SizedBox(width: 8),
                Expanded(child: avgCard),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildDateAxisLabels(ThemeData theme, ColorScheme colors) {
    final first = _points.first.day;
    final last = _points.last.day;
    final middle = _points.length >= 3 ? _points[_points.length ~/ 2].day : null;
    final labelStyle = theme.textTheme.labelSmall?.copyWith(
      color: colors.onSurfaceVariant,
    );

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: Text(
            _formatMonthDay(first),
            key: const ValueKey('tag_trend_axis_start'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: labelStyle,
          ),
        ),
        if (middle != null) ...[
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              _formatMonthDay(middle),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: labelStyle,
            ),
          ),
        ],
        if (_points.length > 1) ...[
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              _formatMonthDay(last),
              key: const ValueKey('tag_trend_axis_end'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: labelStyle,
            ),
          ),
        ],
      ],
    );
  }

  String _dateRangeSubtitle() {
    if (_points.isEmpty) return 'Search trend history';
    if (_points.length == 1) {
      return _formatMonthDayYear(_points.first.day);
    }
    return '${_formatMonthDay(_points.first.day)} – ${_formatMonthDayYear(_points.last.day)}';
  }
}

class _TrendStats {
  const _TrendStats({
    required this.peakCount,
    required this.peakDay,
    required this.peakIndex,
    required this.latestCount,
    required this.latestDay,
    required this.averageCount,
  });

  final int peakCount;
  final DateTime peakDay;
  final int peakIndex;
  final int latestCount;
  final DateTime latestDay;
  final int averageCount;

  factory _TrendStats.fromPoints(List<TrackedSearchTrendPoint> points) {
    var peakIdx = 0;
    var peak = points.first.count;
    var sum = 0;

    for (var i = 0; i < points.length; i++) {
      final count = points[i].count;
      sum += count;
      if (count >= peak) {
        peak = count;
        peakIdx = i;
      }
    }

    final latest = points.last;
    return _TrendStats(
      peakCount: peak,
      peakDay: points[peakIdx].day,
      peakIndex: peakIdx,
      latestCount: latest.count,
      latestDay: latest.day,
      averageCount: (sum / points.length).round(),
    );
  }
}

/// Custom-painted Material 3 Expressive sparkline and gradient area chart
/// rendered with zero third-party charting dependencies.
class TagTrendSparklinePainter extends CustomPainter {
  const TagTrendSparklinePainter({
    required this.points,
    required this.lineColor,
    required this.gridColor,
    required this.dotBorderColor,
    required this.peakIndex,
    this.selectedIndex,
  });

  static const double horizontalPadding = 8.0;
  static const double topPadding = 12.0;
  static const double bottomPadding = 10.0;

  final List<TrackedSearchTrendPoint> points;
  final Color lineColor;
  final Color gridColor;
  final Color dotBorderColor;
  final int peakIndex;
  final int? selectedIndex;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty || size.width <= 0 || size.height <= 0) return;

    final chartLeft = horizontalPadding;
    final chartRight = math.max(chartLeft + 1, size.width - horizontalPadding);
    final chartTop = topPadding;
    final chartBottom = math.max(chartTop + 1, size.height - bottomPadding);
    final chartWidth = chartRight - chartLeft;
    final chartHeight = chartBottom - chartTop;

    // Subtle horizontal reference lines (top, middle, bottom).
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1.0
      ..style = PaintingStyle.stroke;

    for (final fraction in const [0.0, 0.5, 1.0]) {
      final y = chartTop + chartHeight * fraction;
      canvas.drawLine(Offset(chartLeft, y), Offset(chartRight, y), gridPaint);
    }

    var minVal = points.first.count;
    var maxVal = points.first.count;
    for (final p in points) {
      if (p.count < minVal) minVal = p.count;
      if (p.count > maxVal) maxVal = p.count;
    }

    final baseline = math.min(0, minVal);
    final span = maxVal - baseline;

    double yForCount(int count) {
      if (span <= 0) {
        return chartTop + chartHeight * 0.5;
      }
      final normalized = ((count - baseline) / span).clamp(0.0, 1.0);
      return chartBottom - normalized * chartHeight;
    }

    final offsets = <Offset>[];
    if (points.length == 1) {
      offsets.add(
        Offset(chartLeft + chartWidth / 2, yForCount(points.first.count)),
      );
    } else {
      for (var i = 0; i < points.length; i++) {
        final x = chartLeft + (i / (points.length - 1)) * chartWidth;
        final y = yForCount(points[i].count);
        offsets.add(Offset(x, y));
      }
    }

    if (offsets.length >= 2) {
      final linePath = _buildSmoothPath(offsets);

      // Soft vertical area gradient fill beneath the curve.
      final fillPath = Path.from(linePath)
        ..lineTo(offsets.last.dx, chartBottom)
        ..lineTo(offsets.first.dx, chartBottom)
        ..close();

      final fillPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            lineColor.withValues(alpha: 0.28),
            lineColor.withValues(alpha: 0.02),
          ],
        ).createShader(Rect.fromLTRB(chartLeft, chartTop, chartRight, chartBottom))
        ..style = PaintingStyle.fill;

      canvas.drawPath(fillPath, fillPaint);

      final linePaint = Paint()
        ..color = lineColor
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;

      canvas.drawPath(linePath, linePaint);
    }

    // Highlight peak point.
    if (peakIndex >= 0 && peakIndex < offsets.length) {
      _drawMarker(canvas, offsets[peakIndex], radius: 4.5, halo: true);
    }

    // Highlight latest point (if different from peak).
    if (offsets.isNotEmpty && offsets.length - 1 != peakIndex) {
      _drawMarker(canvas, offsets.last, radius: 4.0, halo: false);
    }

    // Interactive scrub cursor and highlighted point.
    if (selectedIndex != null &&
        selectedIndex! >= 0 &&
        selectedIndex! < offsets.length) {
      final selectedOffset = offsets[selectedIndex!];
      final cursorPaint = Paint()
        ..color = lineColor.withValues(alpha: 0.45)
        ..strokeWidth = 1.4;
      canvas.drawLine(
        Offset(selectedOffset.dx, chartTop),
        Offset(selectedOffset.dx, chartBottom),
        cursorPaint,
      );
      _drawMarker(canvas, selectedOffset, radius: 5.5, halo: true);
    }
  }

  Path _buildSmoothPath(List<Offset> pts) {
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    if (pts.length == 2) {
      path.lineTo(pts[1].dx, pts[1].dy);
      return path;
    }

    for (var i = 0; i < pts.length - 1; i++) {
      final p0 = i > 0 ? pts[i - 1] : pts[i];
      final p1 = pts[i];
      final p2 = pts[i + 1];
      final p3 = i + 2 < pts.length ? pts[i + 2] : p2;

      final minY = math.min(p1.dy, p2.dy);
      final maxY = math.max(p1.dy, p2.dy);

      final cp1x = p1.dx + (p2.dx - p0.dx) / 6;
      final cp1y = (p1.dy + (p2.dy - p0.dy) / 6).clamp(minY, maxY).toDouble();
      final cp2x = p2.dx - (p3.dx - p1.dx) / 6;
      final cp2y = (p2.dy - (p3.dy - p1.dy) / 6).clamp(minY, maxY).toDouble();

      path.cubicTo(cp1x, cp1y, cp2x, cp2y, p2.dx, p2.dy);
    }
    return path;
  }

  void _drawMarker(
    Canvas canvas,
    Offset center, {
    required double radius,
    required bool halo,
  }) {
    if (halo) {
      canvas.drawCircle(
        center,
        radius + 4.5,
        Paint()..color = lineColor.withValues(alpha: 0.2),
      );
    }
    canvas.drawCircle(
      center,
      radius + 1.8,
      Paint()..color = dotBorderColor,
    );
    canvas.drawCircle(
      center,
      radius,
      Paint()..color = lineColor,
    );
  }

  @override
  bool shouldRepaint(covariant TagTrendSparklinePainter oldDelegate) {
    return oldDelegate.points != points ||
        oldDelegate.lineColor != lineColor ||
        oldDelegate.gridColor != gridColor ||
        oldDelegate.dotBorderColor != dotBorderColor ||
        oldDelegate.peakIndex != peakIndex ||
        oldDelegate.selectedIndex != selectedIndex;
  }
}

const List<String> _kShortMonths = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _formatMonthDay(DateTime date) {
  return '${_kShortMonths[date.month - 1]} ${date.day}';
}

String _formatMonthDayYear(DateTime date) {
  return '${_kShortMonths[date.month - 1]} ${date.day}, ${date.year}';
}
