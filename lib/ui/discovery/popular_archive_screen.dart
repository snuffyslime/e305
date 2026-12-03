import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/cache/listing_page_preloader.dart';
import '../../data/discovery/trends_and_popular_api.dart';
import '../../data/posts/post_summary.dart';
import '../../data/posts/post_view_cache.dart';
import '../../data/settings/app_settings.dart';
import '../listings/listing_scaffold_widgets.dart';
import '../search/justified_post_grid.dart';
import '../search/post_grid_tile.dart';
import '../widgets/cached_post_image.dart';
import '../widgets/expressive_ui.dart';
import '../widgets/horizontal_swipe_scope.dart';

/// Material 3 Expressive browser for e621/e926 Popular rankings across Day,
/// Week, and Month archive scales (`GET /popular.json`).
class PopularArchiveScreen extends StatefulWidget {
  const PopularArchiveScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.settingsRepository,
    this.onOpenPost,
    this.initialDate,
    this.initialScale = PopularScale.day,
    this.todayProvider,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final SettingsRepository? settingsRepository;
  final void Function(PostSummary post, List<PostSummary> allPosts)? onOpenPost;
  final DateTime? initialDate;
  final PopularScale initialScale;
  final DateTime Function()? todayProvider;

  @override
  State<PopularArchiveScreen> createState() => _PopularArchiveScreenState();
}

class _PopularArchiveScreenState extends State<PopularArchiveScreen>
    with AppScrollToTopStateMixin {
  static final DateTime _kFirstArchiveDate = DateTime(2007, 2, 1);

  final _scrollController = ScrollController();

  @override
  bool scrollToTop() => jumpScrollControllerToTop(_scrollController);
  CancelToken? _cancelToken;

  late DateTime _selectedDate;
  late PopularScale _scale;
  List<PostSummary> _posts = const [];
  bool _isLoading = true;
  String? _error;
  String? _lastAccountId;
  double _dateDragOffset = 0;

  DateTime get _today {
    final now = widget.todayProvider?.call() ?? DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  bool get _isInCurrentPeriod {
    final today = _today;
    switch (_scale) {
      case PopularScale.day:
        return _isSameDay(_selectedDate, today);
      case PopularScale.week:
        return _isSameDay(_weekStart(_selectedDate), _weekStart(today));
      case PopularScale.month:
        return _selectedDate.year == today.year &&
            _selectedDate.month == today.month;
    }
  }

  bool get _canStepBackward {
    return _stepDate(-1).compareTo(_kFirstArchiveDate) >= 0;
  }

  bool get _canStepForward => !_isInCurrentPeriod;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialDate ?? _today;
    _selectedDate = DateTime(initial.year, initial.month, initial.day);
    _scale = widget.initialScale;
    _lastAccountId = widget.accountRepository.activeAccount?.id;
    widget.accountRepository.addListener(_handleAccountChanged);
    widget.settingsRepository?.addListener(_handleSettingsChanged);
    _loadPosts();
  }

  @override
  void didUpdateWidget(covariant PopularArchiveScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accountRepository != widget.accountRepository) {
      oldWidget.accountRepository.removeListener(_handleAccountChanged);
      widget.accountRepository.addListener(_handleAccountChanged);
      _lastAccountId = widget.accountRepository.activeAccount?.id;
      _loadPosts();
    }
    if (oldWidget.settingsRepository != widget.settingsRepository) {
      oldWidget.settingsRepository?.removeListener(_handleSettingsChanged);
      widget.settingsRepository?.addListener(_handleSettingsChanged);
    }
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_handleAccountChanged);
    widget.settingsRepository?.removeListener(_handleSettingsChanged);
    _cancelToken?.cancel('Disposed');
    _prefetchCancelToken?.cancel('Disposed');
    _preloader.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  CancelToken? _prefetchCancelToken;
  late final ListingPagePreloader<List<PostSummary>> _preloader =
      ListingPagePreloader(settingsRepository: widget.settingsRepository);

  static final DateTime _kIndexEpoch = DateTime.utc(2099, 12, 31);
  static final DateTime _kIndexEpochWeekStart = DateTime.utc(2099, 12, 27);

  int _pageKeyForDate(DateTime date, [PopularScale? scale]) {
    final effectiveScale = scale ?? _scale;
    switch (effectiveScale) {
      case PopularScale.day:
        return _kIndexEpoch
            .difference(DateTime.utc(date.year, date.month, date.day))
            .inDays;
      case PopularScale.week:
        final ws = _weekStart(date);
        return _kIndexEpochWeekStart
                .difference(DateTime.utc(ws.year, ws.month, ws.day))
                .inDays ~/
            7;
      case PopularScale.month:
        return (2099 * 12 + 11) - (date.year * 12 + (date.month - 1));
    }
  }

  DateTime _dateOffsetFrom(
    DateTime base,
    int stepsBack, [
    PopularScale? scale,
  ]) {
    final effectiveScale = scale ?? _scale;
    var cursor = base;
    for (var i = 0; i < stepsBack; i++) {
      final next = switch (effectiveScale) {
        PopularScale.day => DateTime(cursor.year, cursor.month, cursor.day - 1),
        PopularScale.week => DateTime(
          cursor.year,
          cursor.month,
          cursor.day - 7,
        ),
        PopularScale.month => _shiftMonth(cursor, -1),
      };
      if (next.isBefore(_kFirstArchiveDate)) return _kFirstArchiveDate;
      cursor = next;
    }
    return cursor;
  }

  List<String> _gridUrlsFor(List<PostSummary> posts) {
    final res = _preloader.effectiveGridResolution;
    return [
      for (final p in posts)
        if (p.thumbnailUrlFor(res) != null) p.thumbnailUrlFor(res)!,
    ];
  }

  List<String> _viewerUrlsFor(List<PostSummary> posts) {
    final viewerRes = _preloader.effectiveViewerResolution;
    final gridRes = _preloader.effectiveGridResolution;
    if (viewerRes == gridRes) return const [];
    return [
      for (final p in posts)
        if (!p.isVideo && !p.isSwf)
          if (p.viewerUrlFor(viewerRes) != null &&
              p.viewerUrlFor(viewerRes) != p.thumbnailUrlFor(gridRes))
            p.viewerUrlFor(viewerRes)!,
    ];
  }

  void _triggerPopularPrefetch(
    SiteAccount account,
    List<PostSummary> results,
    String scopeKey,
  ) {
    _prefetchCancelToken?.cancel('NewPopularPage');
    final prefetchToken = CancelToken();
    _prefetchCancelToken = prefetchToken;
    unawaited(
      PostViewPrefetcher(widget.apiClient).prefetchForPosts(
        account: account,
        posts: results,
        includeComments: true,
        cancelToken: prefetchToken,
      ),
    );
    final anchorDate = _selectedDate;
    final anchorScale = _scale;
    final anchorKey = _pageKeyForDate(anchorDate, anchorScale);
    final maxKey = _pageKeyForDate(_kFirstArchiveDate, anchorScale);
    _preloader.schedulePrefetch(
      currentPage: anchorKey,
      scopeKey: scopeKey,
      hasNextPage: _canStepBackward,
      maxPage: maxKey,
      currentImageUrls: _gridUrlsFor(results),
      currentViewerImageUrls: _viewerUrlsFor(results),
      fetchPage: (targetKey, token) async {
        final stepsBack = targetKey - anchorKey;
        if (stepsBack <= 0) return null;
        final targetDate = _dateOffsetFrom(anchorDate, stepsBack, anchorScale);
        final fetched = await TrendsAndPopularApi(widget.apiClient)
            .fetchPopularPosts(
              account: account,
              date: targetDate,
              scale: anchorScale,
              cancelToken: token,
            );
        final visible = fetched
            .where((p) => p.isVisibleInPublicFeed)
            .toList(growable: false);
        return PrefetchedPageResult<List<PostSummary>>(
          data: visible,
          hasNextPage: targetDate.isAfter(_kFirstArchiveDate),
          imageUrls: _gridUrlsFor(visible),
          viewerImageUrls: _viewerUrlsFor(visible),
        );
      },
    );
  }

  void _handleAccountChanged() {
    final nextId = widget.accountRepository.activeAccount?.id;
    if (nextId != _lastAccountId) {
      _lastAccountId = nextId;
      _preloader.clear();
      _loadPosts();
    }
  }

  void _handleSettingsChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadPosts({bool forceRefresh = false}) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) {
      setState(() {
        _isLoading = false;
        _error = 'No active site account selected.';
      });
      return;
    }

    final scopeKey = '${account.id}|${_scale.name}';
    final dateKey = _pageKeyForDate(_selectedDate);
    _preloader.ensureScope(scopeKey);
    if (forceRefresh) {
      _preloader.clear();
    } else {
      final cached = _preloader.getCached(dateKey, scopeKey: scopeKey);
      if (cached != null) {
        _cancelToken?.cancel('Restored cached popular date');
        setState(() {
          _posts = cached.data;
          _error = null;
          _isLoading = false;
        });
        _triggerPopularPrefetch(account, cached.data, scopeKey);
        if (_scrollController.hasClients) {
          _scrollController.jumpTo(0);
        }
        return;
      }
    }

    _preloader.cancelPrefetch();
    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final results = await TrendsAndPopularApi(widget.apiClient)
          .fetchPopularPosts(
            account: account,
            date: _selectedDate,
            scale: _scale,
            cancelToken: token,
          );
      if (!mounted || token.isCancelled) return;
      final visible = results
          .where((p) => p.isVisibleInPublicFeed)
          .toList(growable: false);
      _preloader.put(
        dateKey,
        PrefetchedPageResult<List<PostSummary>>(
          data: visible,
          hasNextPage: _canStepBackward,
          imageUrls: _gridUrlsFor(visible),
          viewerImageUrls: _viewerUrlsFor(visible),
        ),
        scopeKey: scopeKey,
      );
      setState(() {
        _posts = visible;
        _isLoading = false;
      });
      _triggerPopularPrefetch(account, visible, scopeKey);
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = error.message;
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = 'Could not load popular posts.';
        _isLoading = false;
      });
    }
  }

  DateTime _stepDate(int direction) {
    final raw = switch (_scale) {
      PopularScale.day => DateTime(
        _selectedDate.year,
        _selectedDate.month,
        _selectedDate.day + direction,
      ),
      PopularScale.week => DateTime(
        _selectedDate.year,
        _selectedDate.month,
        _selectedDate.day + (direction * 7),
      ),
      PopularScale.month => _shiftMonth(_selectedDate, direction),
    };
    final today = _today;
    if (raw.isAfter(today)) return today;
    if (raw.isBefore(_kFirstArchiveDate)) return _kFirstArchiveDate;
    return raw;
  }

  void _selectScale(PopularScale scale) {
    if (_scale == scale) return;
    setState(() => _scale = scale);
    _loadPosts();
  }

  void _stepBackward() {
    if (!_canStepBackward) return;
    setState(() => _selectedDate = _stepDate(-1));
    _loadPosts();
  }

  void _stepForward() {
    if (!_canStepForward) return;
    setState(() => _selectedDate = _stepDate(1));
    _loadPosts();
  }

  void _onDateDragUpdate(DragUpdateDetails details) {
    setState(() {
      _dateDragOffset = (_dateDragOffset + details.delta.dx).clamp(-36.0, 36.0);
    });
  }

  void _onDateDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final offset = _dateDragOffset;
    setState(() => _dateDragOffset = 0);

    // Swipe right-to-left -> Next date (matches AppPagerPill).
    if ((velocity < -250 || offset <= -24) && _canStepForward) {
      HapticFeedback.selectionClick();
      _stepForward();
      return;
    }
    // Swipe left-to-right -> Previous date (matches AppPagerPill).
    if ((velocity > 250 || offset >= 24) && _canStepBackward) {
      HapticFeedback.selectionClick();
      _stepBackward();
    }
  }

  void _onDateDragCancel() {
    if (_dateDragOffset != 0) {
      setState(() => _dateDragOffset = 0);
    }
  }

  void _jumpToToday() {
    final today = _today;
    if (_isSameDay(_selectedDate, today)) return;
    setState(() => _selectedDate = today);
    _loadPosts();
  }

  Future<void> _openDatePicker() async {
    final today = _today;
    final clampedInitial = _selectedDate.isAfter(today)
        ? today
        : _selectedDate.isBefore(_kFirstArchiveDate)
        ? _kFirstArchiveDate
        : _selectedDate;

    final picked = await showDatePicker(
      context: context,
      initialDate: clampedInitial,
      firstDate: _kFirstArchiveDate,
      lastDate: today,
      helpText: 'Select popular archive date',
    );
    if (picked == null || !mounted) return;
    final normalized = DateTime(picked.year, picked.month, picked.day);
    if (_isSameDay(normalized, _selectedDate)) return;
    setState(() => _selectedDate = normalized);
    _loadPosts();
  }

  int _resolveColumns(double width, AppSettings settings) {
    final configured = settings.gridColumns;
    if (configured != null) {
      return configured.clamp(1, 6);
    }
    if (width < 460) return 2;
    if (width < 760) return 3;
    if (width < 1080) return 4;
    return 5;
  }

  String _formattedDateLabel() {
    switch (_scale) {
      case PopularScale.day:
        final formatted = _formatShortDate(_selectedDate);
        return _isSameDay(_selectedDate, _today)
            ? 'Today · $formatted'
            : formatted;
      case PopularScale.week:
        final start = _weekStart(_selectedDate);
        final end = DateTime(start.year, start.month, start.day + 6);
        final sameYear = start.year == end.year;
        final startLabel = sameYear
            ? '${_kShortMonths[start.month - 1]} ${start.day}'
            : _formatShortDate(start);
        return '$startLabel – ${_formatShortDate(end)}';
      case PopularScale.month:
        return '${_kFullMonths[_selectedDate.month - 1]} ${_selectedDate.year}';
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final settings = widget.settingsRepository?.settings ?? const AppSettings();
    final squareTiles = settings.squareGridTiles;
    final resolution = _preloader.effectiveGridResolution;
    final displayPosts = _posts
        .where((post) => post.isVisibleInPublicFeed)
        .toList(growable: false);

    return Scaffold(
      appBar: AppBar(title: const Text('Popular Archive')),
      body: Stack(
        children: [
          Column(
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                decoration: BoxDecoration(
                  color: colors.surface,
                  border: Border(
                    bottom: BorderSide(
                      color: colors.outlineVariant.withValues(
                        alpha: isAmoledDarkTheme(context) ? 0.42 : 0.35,
                      ),
                    ),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AppSegmentedPillBar<PopularScale>(
                      key: const ValueKey('popular_scale_segmented'),
                      padding: const EdgeInsets.only(bottom: 8),
                      selectedValue: _scale,
                      onSelected: _selectScale,
                      onReselected: (_) => scrollToTop(),
                      options: const [
                        AppSegmentedPillOption(
                          value: PopularScale.day,
                          icon: Icons.today_rounded,
                          label: 'Day',
                        ),
                        AppSegmentedPillOption(
                          value: PopularScale.week,
                          icon: Icons.date_range_rounded,
                          label: 'Week',
                        ),
                        AppSegmentedPillOption(
                          value: PopularScale.month,
                          icon: Icons.calendar_month_rounded,
                          label: 'Month',
                        ),
                      ],
                    ),
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 460),
                        child: GestureDetector(
                          key: const ValueKey('popular_date_pill'),
                          behavior: HitTestBehavior.opaque,
                          onHorizontalDragStart: (_) {
                            AppHorizontalSwipeScope.maybeOf(context)
                                ?.suppressCurrentGesture();
                          },
                          onHorizontalDragUpdate: _onDateDragUpdate,
                          onHorizontalDragEnd: _onDateDragEnd,
                          onHorizontalDragCancel: _onDateDragCancel,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 120),
                            transform: Matrix4.translationValues(
                              _dateDragOffset,
                              0,
                              0,
                            ),
                            child: Material(
                              color: colors.surfaceContainerHigh,
                              shape: StadiumBorder(
                                side: isAmoledDarkTheme(context)
                                    ? amoledHairlineBorderSide(context)
                                    : BorderSide(
                                        color: colors.outlineVariant.withValues(
                                          alpha: 0.35,
                                        ),
                                      ),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    key: const ValueKey('popular_date_prev'),
                                    tooltip:
                                        'Previous ${_scale.label.toLowerCase()}',
                                    onPressed: _canStepBackward
                                        ? _stepBackward
                                        : null,
                                    icon: const Icon(
                                      Icons.chevron_left_rounded,
                                    ),
                                  ),
                                  Flexible(
                                    child: InkWell(
                                      key: const ValueKey(
                                        'popular_date_picker_button',
                                      ),
                                      customBorder: const StadiumBorder(),
                                      onTap: _openDatePicker,
                                      child: ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          minHeight: 44,
                                        ),
                                        child: Center(
                                          widthFactor: 1,
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 12,
                                              vertical: 8,
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(
                                                  Icons.calendar_today_rounded,
                                                  size: 16,
                                                  color: colors.primary,
                                                ),
                                                const SizedBox(width: 8),
                                                Flexible(
                                                  child: Text(
                                                    _formattedDateLabel(),
                                                    key: const ValueKey(
                                                      'popular_date_label',
                                                    ),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: theme
                                                        .textTheme
                                                        .labelLarge
                                                        ?.copyWith(
                                                          fontWeight:
                                                              FontWeight.w700,
                                                        ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    key: const ValueKey('popular_date_next'),
                                    tooltip:
                                        'Next ${_scale.label.toLowerCase()}',
                                    onPressed: _canStepForward
                                        ? _stepForward
                                        : null,
                                    icon: const Icon(
                                      Icons.chevron_right_rounded,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListingStateBody(
                  isLoading: _isLoading,
                  isEmpty: displayPosts.isEmpty,
                  error: _error,
                  emptyLabel:
                      'No popular posts found for ${_formattedDateLabel()}.',
                  onRetry: _loadPosts,
                  skeletonVariant: ListingSkeletonVariant.postGrid,
                  page: -_pageKeyForDate(_selectedDate),
                  pageScopeKey: _scale,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final columns = _resolveColumns(
                        constraints.maxWidth,
                        settings,
                      );
                      final estimatedTileWidth = constraints.maxWidth / columns;
                      final badgeDensity = estimatedTileWidth >= 135
                          ? TileBadgeDensity.standard
                          : (estimatedTileWidth >= 90
                                ? TileBadgeDensity.compact
                                : TileBadgeDensity.minimal);
                      final tileBorderRadius = columns >= 4 ? 4.0 : 8.0;
                      final decodeWidth = computeGridDecodeWidth(
                        resolution: resolution,
                        viewportWidth: constraints.maxWidth,
                        columns: columns,
                        devicePixelRatio: MediaQuery.devicePixelRatioOf(
                          context,
                        ),
                      );

                      return RefreshIndicator(
                        onRefresh: () => _loadPosts(forceRefresh: true),
                        child: CustomScrollView(
                          controller: _scrollController,
                          physics: const AlwaysScrollableScrollPhysics(),
                          slivers: [
                            SliverToBoxAdapter(
                              child: AppSectionHeader(
                                padding: const EdgeInsets.fromLTRB(
                                  12,
                                  12,
                                  12,
                                  8,
                                ),
                                icon: Icons.local_fire_department_rounded,
                                title:
                                    '${displayPosts.length} popular ${displayPosts.length == 1 ? 'post' : 'posts'} · ${_scale.label}',
                              ),
                            ),
                            SliverPadding(
                              padding: EdgeInsets.fromLTRB(
                                4,
                                4,
                                4,
                                listingBottomDockClearanceFor(
                                  context,
                                  hasSearchBar: false,
                                  hasTopRow: true,
                                ),
                              ),
                              sliver: SliverJustifiedPostGrid(
                                posts: displayPosts,
                                crossAxisCount: columns,
                                crossAxisExtent: constraints.maxWidth,
                                mainAxisSpacing: 4,
                                crossAxisSpacing: 4,
                                forceSquare: squareTiles,
                                itemBuilder: (context, post) => PostGridTile(
                                  key: ValueKey('popular_post_tile_${post.id}'),
                                  post: post,
                                  resolution: resolution,
                                  cacheWidth: decodeWidth,
                                  forceSquare: squareTiles,
                                  borderRadius: tileBorderRadius,
                                  badgeDensity: badgeDensity,
                                  onTap: () => widget.onOpenPost?.call(
                                    post,
                                    List<PostSummary>.unmodifiable(
                                      displayPosts,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
          Positioned(
            left: shouldDockFloatingActionsTopRight(context) ? null : 0,
            right: 0,
            top: shouldDockFloatingActionsTopRight(context) ? 0 : null,
            bottom: shouldDockFloatingActionsTopRight(context) ? null : 0,
            child: ListingFloatingBottomActions(
              actions: [
                if (!_isInCurrentPeriod)
                  IconButton(
                    key: const ValueKey('popular_today_button'),
                    tooltip: 'Jump to today',
                    onPressed: _jumpToToday,
                    icon: const Icon(Icons.today_rounded),
                  ),
                IconButton(
                  tooltip: 'Refresh popular archive',
                  onPressed: _isLoading
                      ? null
                      : () => _loadPosts(forceRefresh: true),
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

bool _isSameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

DateTime _weekStart(DateTime date) {
  final normalized = DateTime(date.year, date.month, date.day);
  final daysFromSunday = normalized.weekday % 7;
  return DateTime(
    normalized.year,
    normalized.month,
    normalized.day - daysFromSunday,
  );
}

DateTime _shiftMonth(DateTime date, int deltaMonths) {
  final totalMonths = date.year * 12 + (date.month - 1) + deltaMonths;
  final targetYear = totalMonths ~/ 12;
  final targetMonth = (totalMonths % 12) + 1;
  final daysInTargetMonth = DateTime(targetYear, targetMonth + 1, 0).day;
  final clampedDay = math.min(date.day, daysInTargetMonth);
  return DateTime(targetYear, targetMonth, clampedDay);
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

const List<String> _kFullMonths = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

String _formatShortDate(DateTime date) {
  return '${_kShortMonths[date.month - 1]} ${date.day}, ${date.year}';
}
