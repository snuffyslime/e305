import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/discovery/trends_and_popular_api.dart';
import '../../data/posts/post_detail.dart';
import '../listings/listing_scaffold_widgets.dart';
import '../post_viewer/tag_category_colors.dart';
import '../widgets/bottom_chrome.dart';
import '../widgets/expressive_ui.dart';
import '../widgets/horizontal_swipe_scope.dart';
import 'tag_trend_chart_sheet.dart';

/// Material 3 Expressive Discovery screen for e621/e926 live Search Trends
/// (`Rising Now` and `Daily Top Searches`).
class SearchTrendsScreen extends StatefulWidget {
  const SearchTrendsScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.onSearchTag,
    this.onFollowTag,
    this.onUnfollowTag,
    this.isTagFollowed,
    this.initialDate,
    this.initialTabIndex = 0,
    this.todayProvider,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final void Function(String tag)? onSearchTag;
  final Future<void> Function(String tag)? onFollowTag;
  final Future<void> Function(String tag)? onUnfollowTag;
  final bool Function(String tag)? isTagFollowed;
  final DateTime? initialDate;
  final int initialTabIndex;
  final DateTime Function()? todayProvider;

  @override
  State<SearchTrendsScreen> createState() => _SearchTrendsScreenState();
}

class _SearchTrendsScreenState extends State<SearchTrendsScreen>
    with SingleTickerProviderStateMixin, AppScrollToTopStateMixin {
  static final DateTime _kFirstTrendsDate = DateTime(2020, 1, 1);
  static const int _kDailyPageLimit = 50;
  static const int _kTagMetaBatchSize = 50;

  late final TabController _tabController;
  final TextEditingController _risingSearchController = TextEditingController();
  final TextEditingController _dailySearchController = TextEditingController();
  final ScrollController _risingScrollController = ScrollController();
  final ScrollController _dailyScrollController = ScrollController();

  @override
  bool scrollToTop() => _tabController.index == 0
      ? jumpScrollControllerToTop(_risingScrollController)
      : jumpScrollControllerToTop(_dailyScrollController);

  CancelToken? _risingCancelToken;
  CancelToken? _dailyCancelToken;
  CancelToken? _tagMetaCancelToken;

  List<RisingSearchTrendEntry> _risingEntries = const [];
  bool _isLoadingRising = true;
  String? _risingError;

  late DateTime _selectedDay;
  int _dailyPage = 1;
  bool _dailyHasNextPage = false;
  List<SearchTrendEntry> _dailyEntries = const [];
  bool _isLoadingDaily = true;
  String? _dailyError;
  bool _dailyLoadedOnce = false;
  double _dateDragOffset = 0;

  final Map<String, bool> _localFollowOverrides = <String, bool>{};
  final Set<String> _followingBusyTags = <String>{};
  String? _lastAccountId;

  String? _tagCacheHost;
  final Map<String, E621TagInfo> _tagInfoCache = <String, E621TagInfo>{};
  final Set<String> _attemptedTagLookups = <String>{};

  DateTime get _today {
    final now = widget.todayProvider?.call() ?? DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  bool get _isViewingToday => _isSameDay(_selectedDay, _today);

  bool get _canStepDayBack =>
      DateTime(
        _selectedDay.year,
        _selectedDay.month,
        _selectedDay.day - 1,
      ).compareTo(_kFirstTrendsDate) >=
      0;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialDate ?? _today;
    _selectedDay = DateTime(initial.year, initial.month, initial.day);
    _lastAccountId = widget.accountRepository.activeAccount?.id;
    _tagCacheHost = widget.accountRepository.activeAccount?.host;
    _tabController = TabController(
      length: 2,
      initialIndex: widget.initialTabIndex.clamp(0, 1),
      vsync: this,
    );
    _tabController.addListener(_handleTabChanged);
    widget.accountRepository.addListener(_handleAccountChanged);

    _loadRising();
    if (_tabController.index == 1) {
      _loadDaily(page: 1);
    }
  }

  @override
  void didUpdateWidget(covariant SearchTrendsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accountRepository != widget.accountRepository) {
      oldWidget.accountRepository.removeListener(_handleAccountChanged);
      widget.accountRepository.addListener(_handleAccountChanged);
      _lastAccountId = widget.accountRepository.activeAccount?.id;
      _localFollowOverrides.clear();
      _syncTagCacheHost(widget.accountRepository.activeAccount?.host);
      _reloadActiveData();
    }
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_handleAccountChanged);
    _tabController.removeListener(_handleTabChanged);
    _tabController.dispose();
    _risingSearchController.dispose();
    _dailySearchController.dispose();
    _risingScrollController.dispose();
    _dailyScrollController.dispose();
    _risingCancelToken?.cancel('Disposed');
    _dailyCancelToken?.cancel('Disposed');
    _tagMetaCancelToken?.cancel('Disposed');
    super.dispose();
  }

  void _syncTagCacheHost(String? host) {
    if (host != _tagCacheHost) {
      _tagCacheHost = host;
      _tagInfoCache.clear();
      _attemptedTagLookups.clear();
    }
  }

  void _handleAccountChanged() {
    final active = widget.accountRepository.activeAccount;
    final nextId = active?.id;
    if (nextId != _lastAccountId) {
      _lastAccountId = nextId;
      _localFollowOverrides.clear();
      _syncTagCacheHost(active?.host);
      _reloadActiveData();
    }
  }

  void _reloadActiveData() {
    _loadRising();
    if (_dailyLoadedOnce || _tabController.index == 1) {
      _loadDaily(page: 1);
    }
  }

  void _handleTabChanged() {
    if (_tabController.index == 1 && !_dailyLoadedOnce) {
      _loadDaily(page: 1);
    }
    if (mounted) setState(() {});
  }

  Future<void> _loadRising() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) {
      setState(() {
        _isLoadingRising = false;
        _risingError = 'No active site account selected.';
      });
      return;
    }

    _risingCancelToken?.cancel('Reload');
    final token = CancelToken();
    _risingCancelToken = token;

    setState(() {
      _isLoadingRising = true;
      _risingError = null;
    });

    try {
      final results = await TrendsAndPopularApi(widget.apiClient)
          .fetchRisingSearchTrends(account: account, cancelToken: token);
      if (!mounted || token.isCancelled) return;
      _syncTagCacheHost(account.host);
      for (final entry in results) {
        final key = entry.name.trim().toLowerCase();
        if (key.isNotEmpty) {
          _tagInfoCache[key] = E621TagInfo(
            id: 0,
            name: entry.name,
            category: entry.category,
            postCount: entry.postCount,
            isLocked: false,
          );
          _attemptedTagLookups.add(key);
        }
      }
      setState(() {
        _risingEntries = results;
        _isLoadingRising = false;
      });
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _risingError = error.message;
        _isLoadingRising = false;
      });
    } catch (_) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _risingError = 'Could not load rising search trends.';
        _isLoadingRising = false;
      });
    }
  }

  Future<void> _loadDaily({required int page}) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) {
      setState(() {
        _isLoadingDaily = false;
        _dailyError = 'No active site account selected.';
      });
      return;
    }

    _dailyLoadedOnce = true;
    _dailyCancelToken?.cancel('Reload');
    final token = CancelToken();
    _dailyCancelToken = token;

    setState(() {
      _isLoadingDaily = true;
      _dailyError = null;
      _dailyPage = page;
    });

    try {
      final results = await TrendsAndPopularApi(widget.apiClient)
          .fetchDailySearchTrends(
            account: account,
            day: _selectedDay,
            page: page,
            limit: _kDailyPageLimit,
            cancelToken: token,
          );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _dailyEntries = results;
        _dailyHasNextPage = results.length >= _kDailyPageLimit;
        _isLoadingDaily = false;
      });
      if (_dailyScrollController.hasClients) {
        _dailyScrollController.jumpTo(0);
      }
      unawaited(_resolveDailyTagMetadata(account: account, entries: results));
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _dailyError = error.message;
        _isLoadingDaily = false;
      });
    } catch (_) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _dailyError = 'Could not load daily search trends.';
        _isLoadingDaily = false;
      });
    }
  }

  Future<void> _resolveDailyTagMetadata({
    required SiteAccount account,
    required List<SearchTrendEntry> entries,
  }) async {
    _syncTagCacheHost(account.host);
    final toFetch = <String>[];
    for (final entry in entries) {
      final normalized = entry.tag.trim().toLowerCase();
      if (normalized.isEmpty) continue;
      if (_tagInfoCache.containsKey(normalized) ||
          _attemptedTagLookups.contains(normalized)) {
        continue;
      }
      if (normalized.contains(' ') ||
          normalized.contains(':') ||
          normalized.contains('*') ||
          normalized.contains(',')) {
        continue;
      }
      _attemptedTagLookups.add(normalized);
      toFetch.add(normalized);
    }
    if (toFetch.isEmpty) return;

    _tagMetaCancelToken?.cancel('New daily tag metadata lookup');
    final token = CancelToken();
    _tagMetaCancelToken = token;

    for (var i = 0; i < toFetch.length; i += _kTagMetaBatchSize) {
      if (!mounted || token.isCancelled) return;
      final end = math.min(i + _kTagMetaBatchSize, toFetch.length);
      final batch = toFetch.sublist(i, end);
      try {
        final data = await widget.apiClient.getEndpointJson(
          account: account,
          path: '/tags.json',
          queryParameters: {
            'search[name]': batch.join(','),
            'limit': '${batch.length}',
          },
          cancelToken: token,
        );
        if (!mounted || token.isCancelled) return;

        final rawList = data is List
            ? data
            : (data is Map && data['tags'] is List
                  ? data['tags'] as List<dynamic>
                  : const <dynamic>[]);
        var updated = false;
        for (final item in rawList) {
          if (item is Map) {
            final map = item is Map<String, dynamic>
                ? item
                : Map<String, dynamic>.from(item);
            final info = E621TagInfo.fromJson(map);
            final key = info.name.trim().toLowerCase();
            if (key.isNotEmpty) {
              _tagInfoCache[key] = info;
              updated = true;
            }
          }
        }
        if (updated && mounted) {
          setState(() {});
        }
      } catch (_) {
        // Allow retry on subsequent loads if cancelled or transiently failed.
        for (final tag in batch) {
          if (!_tagInfoCache.containsKey(tag)) {
            _attemptedTagLookups.remove(tag);
          }
        }
      }
    }
  }

  void _stepDay(int deltaDays) {
    final candidate = DateTime(
      _selectedDay.year,
      _selectedDay.month,
      _selectedDay.day + deltaDays,
    );
    final today = _today;
    if (candidate.isAfter(today) || candidate.isBefore(_kFirstTrendsDate)) {
      return;
    }
    setState(() => _selectedDay = candidate);
    _loadDaily(page: 1);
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

    // Swipe right-to-left -> Next day (matches AppPagerPill & PopularArchiveScreen).
    if ((velocity < -250 || offset <= -24) && !_isViewingToday) {
      HapticFeedback.selectionClick();
      _stepDay(1);
      return;
    }
    // Swipe left-to-right -> Previous day (matches AppPagerPill & PopularArchiveScreen).
    if ((velocity > 250 || offset >= 24) && _canStepDayBack) {
      HapticFeedback.selectionClick();
      _stepDay(-1);
    }
  }

  void _onDateDragCancel() {
    if (_dateDragOffset != 0) {
      setState(() => _dateDragOffset = 0);
    }
  }

  void _jumpToToday() {
    final today = _today;
    if (_isSameDay(_selectedDay, today)) return;
    setState(() => _selectedDay = today);
    _loadDaily(page: 1);
  }

  Future<void> _pickDay() async {
    final today = _today;
    final initial = _selectedDay.isAfter(today)
        ? today
        : _selectedDay.isBefore(_kFirstTrendsDate)
        ? _kFirstTrendsDate
        : _selectedDay;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: _kFirstTrendsDate,
      lastDate: today,
      helpText: 'Select search trends date',
    );
    if (picked == null || !mounted) return;
    final normalized = DateTime(picked.year, picked.month, picked.day);
    if (_isSameDay(normalized, _selectedDay)) return;
    setState(() => _selectedDay = normalized);
    _loadDaily(page: 1);
  }

  String _followKey(String tag) => tag.trim().toLowerCase();

  bool _isFollowed(String tag) {
    final key = _followKey(tag);
    if (_localFollowOverrides.containsKey(key)) {
      return _localFollowOverrides[key]!;
    }
    return widget.isTagFollowed?.call(tag) ?? false;
  }

  bool get _canToggleFollow =>
      widget.onFollowTag != null || widget.onUnfollowTag != null;

  Future<void> _handleToggleFollow(String tag) async {
    final key = _followKey(tag);
    if (_followingBusyTags.contains(key)) return;

    final wasFollowed = _isFollowed(tag);
    final callback = wasFollowed
        ? (widget.onUnfollowTag ?? widget.onFollowTag)
        : widget.onFollowTag;
    if (callback == null) return;

    final hadOverride = _localFollowOverrides.containsKey(key);
    final previousOverride = _localFollowOverrides[key];

    setState(() {
      _followingBusyTags.add(key);
      _localFollowOverrides[key] = !wasFollowed;
    });

    try {
      await callback(tag);
    } catch (_) {
      if (mounted) {
        setState(() {
          if (hadOverride) {
            _localFollowOverrides[key] = previousOverride!;
          } else {
            _localFollowOverrides.remove(key);
          }
        });
      }
    } finally {
      if (mounted) {
        setState(() => _followingBusyTags.remove(key));
      }
    }
  }

  void _openTrendChart({
    required String tag,
    PostTagCategory? category,
    String? prettyName,
  }) {
    final account = widget.accountRepository.activeAccount;
    if (account == null) return;

    showTagTrendChartSheet(
      context: context,
      apiClient: widget.apiClient,
      account: account,
      tag: tag,
      category: category,
      prettyName: prettyName,
      onSearchTag: widget.onSearchTag,
      onFollowTag: _canToggleFollow ? _handleToggleFollow : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Search Trends')),
      body: Column(
        children: [
          AppSegmentedPillBar<int>(
            selectedValue: _tabController.index,
            onSelected: (index) => _tabController.animateTo(index),
            onReselected: (_) => scrollToTop(),
            options: const [
              AppSegmentedPillOption(
                value: 0,
                optionKey: ValueKey('trends_tab_rising'),
                icon: Icons.trending_up_rounded,
                label: 'Rising Now',
              ),
              AppSegmentedPillOption(
                value: 1,
                optionKey: ValueKey('trends_tab_daily'),
                icon: Icons.leaderboard_rounded,
                label: 'Daily Top Searches',
              ),
            ],
          ),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              physics: const NeverScrollableScrollPhysics(),
              children: [_buildRisingTab(context), _buildDailyTab(context)],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRisingTab(BuildContext context) {
    final query = _risingSearchController.text.trim().toLowerCase();
    final indexedEntries = <({int rank, RisingSearchTrendEntry entry})>[
      for (var i = 0; i < _risingEntries.length; i++)
        if (query.isEmpty ||
            _risingEntries[i].name.toLowerCase().contains(query) ||
            _risingEntries[i].displayName.toLowerCase().contains(query))
          (rank: i + 1, entry: _risingEntries[i]),
    ];

    return Stack(
      children: [
        ListingStateBody(
          isLoading: _isLoadingRising,
          isEmpty: indexedEntries.isEmpty,
          error: _risingError,
          emptyLabel: _risingEntries.isEmpty
              ? 'No rising search trends right now.'
              : 'No rising tags match "${_risingSearchController.text.trim()}".',
          onRetry: _loadRising,
          child: RefreshIndicator(
            onRefresh: _loadRising,
            child: ListView.separated(
              controller: _risingScrollController,
              padding: EdgeInsets.fromLTRB(
                12,
                12,
                12,
                listingBottomDockClearanceFor(
                  context,
                  hasSearchBar: true,
                  hasTopRow: false,
                ),
              ),
              itemCount: indexedEntries.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final item = indexedEntries[index];
                final entry = item.entry;
                final followed = _isFollowed(entry.name);
                final busy = _followingBusyTags.contains(
                  _followKey(entry.name),
                );

                return _TrendTagCard(
                  key: ValueKey('rising_trend_card_${entry.name}'),
                  rank: item.rank,
                  displayName: entry.displayName,
                  category: entry.tagCategory,
                  metricLabel: '${entry.formattedPostCount} posts',
                  isFollowed: followed,
                  isFollowBusy: busy,
                  showFollowButton: _canToggleFollow,
                  followButtonKey: ValueKey(
                    'rising_trend_follow_${entry.name}',
                  ),
                  chartButtonKey: ValueKey('rising_trend_chart_${entry.name}'),
                  onTap: () => widget.onSearchTag?.call(entry.name),
                  onToggleFollow: () => _handleToggleFollow(entry.name),
                  onOpenChart: () => _openTrendChart(
                    tag: entry.name,
                    category: entry.tagCategory,
                    prettyName: entry.displayName,
                  ),
                );
              },
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: ListingBottomSearchDock(
            searchBarKey: const ValueKey('rising_trends_search_field'),
            controller: _risingSearchController,
            hintText: 'Filter rising tags…',
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => setState(() {}),
            onClear: () => setState(() {}),
            trailingActions: [
              IconButton(
                tooltip: 'Refresh trends',
                onPressed: _isLoadingRising ? null : _loadRising,
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDailyTab(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final canStepBack = _canStepDayBack;

    final maxCount = _dailyEntries.fold<int>(
      0,
      (prev, entry) => math.max(prev, entry.count),
    );
    final query = _dailySearchController.text.trim().toLowerCase();
    final indexedEntries = <({int rank, SearchTrendEntry entry})>[
      for (var i = 0; i < _dailyEntries.length; i++)
        if (query.isEmpty ||
            _dailyEntries[i].tag.toLowerCase().contains(query) ||
            _dailyEntries[i].tag
                .replaceAll('_', ' ')
                .toLowerCase()
                .contains(query))
          (
            rank: (_dailyPage - 1) * _kDailyPageLimit + i + 1,
            entry: _dailyEntries[i],
          ),
    ];
    final showPager = _dailyPage > 1 || _dailyHasNextPage;

    return Stack(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
              child: Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 460),
                    child: GestureDetector(
                      key: const ValueKey('daily_trends_date_pill'),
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
                        child: AppBottomPill(
                          floating: false,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                key: const ValueKey('daily_trends_prev_day'),
                                tooltip: 'Previous day',
                                onPressed: canStepBack
                                    ? () => _stepDay(-1)
                                    : null,
                                icon: const Icon(Icons.chevron_left_rounded),
                              ),
                              Flexible(
                                child: InkWell(
                                  key: const ValueKey(
                                    'daily_trends_date_picker',
                                  ),
                                  customBorder: const StadiumBorder(),
                                  onTap: _pickDay,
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
                                                formatApiDate(_selectedDay),
                                                key: const ValueKey(
                                                  'daily_trends_date_label',
                                                ),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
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
                                key: const ValueKey('daily_trends_next_day'),
                                tooltip: 'Next day',
                                onPressed: _isViewingToday
                                    ? null
                                    : () => _stepDay(1),
                                icon: const Icon(Icons.chevron_right_rounded),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (!_isViewingToday)
                    TextButton(
                      key: const ValueKey('daily_trends_today_button'),
                      onPressed: _jumpToToday,
                      child: const Text('Today'),
                    ),
                ],
              ),
            ),
            Expanded(
              child: ListingStateBody(
                isLoading: _isLoadingDaily,
                isEmpty: indexedEntries.isEmpty,
                error: _dailyError,
                emptyLabel: _dailyEntries.isEmpty
                    ? 'No daily top searches recorded for ${formatApiDate(_selectedDay)}.'
                    : 'No daily trends match "${_dailySearchController.text.trim()}".',
                onRetry: () => _loadDaily(page: _dailyPage),
                child: RefreshIndicator(
                  onRefresh: () => _loadDaily(page: _dailyPage),
                  child: ListView.separated(
                    controller: _dailyScrollController,
                    padding: EdgeInsets.fromLTRB(
                      12,
                      12,
                      12,
                      listingBottomDockClearanceFor(
                        context,
                        hasSearchBar: true,
                        hasTopRow: showPager,
                      ),
                    ),
                    itemCount: indexedEntries.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final item = indexedEntries[index];
                      final entry = item.entry;
                      final rank = item.rank;
                      final ratio = maxCount > 0
                          ? (entry.count / maxCount).clamp(0.0, 1.0)
                          : 0.0;
                      final resolvedMeta =
                          _tagInfoCache[entry.tag.trim().toLowerCase()];
                      final category = resolvedMeta?.tagCategory;
                      final displayName = entry.tag.replaceAll('_', ' ');
                      final followed = _isFollowed(entry.tag);
                      final busy = _followingBusyTags.contains(
                        _followKey(entry.tag),
                      );

                      return _TrendTagCard(
                        key: ValueKey('daily_trend_row_${entry.tag}'),
                        rank: rank,
                        displayName: displayName,
                        category: category,
                        metricLabel:
                            '${formatGroupedInt(entry.count)} searches',
                        progressRatio: ratio,
                        progressBarKey: ValueKey(
                          'daily_trend_bar_${entry.tag}',
                        ),
                        isFollowed: followed,
                        isFollowBusy: busy,
                        showFollowButton: _canToggleFollow,
                        followButtonKey: ValueKey(
                          'daily_trend_follow_${entry.tag}',
                        ),
                        chartButtonKey: ValueKey(
                          'daily_trend_chart_${entry.tag}',
                        ),
                        onTap: () => widget.onSearchTag?.call(entry.tag),
                        onToggleFollow: () => _handleToggleFollow(entry.tag),
                        onOpenChart: () => _openTrendChart(
                          tag: entry.tag,
                          category: category,
                          prettyName: displayName,
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: ListingBottomSearchDock(
            searchBarKey: const ValueKey('daily_trends_search_field'),
            controller: _dailySearchController,
            hintText: 'Filter daily top tags…',
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => setState(() {}),
            onClear: () => setState(() {}),
            pager: showPager
                ? ListingPagerBar(
                    page: _dailyPage,
                    isLoading: _isLoadingDaily,
                    canGoPrevious: _dailyPage > 1 && !_isLoadingDaily,
                    canGoNext: _dailyHasNextPage && !_isLoadingDaily,
                    onPrevious: () => _loadDaily(page: _dailyPage - 1),
                    onNext: () => _loadDaily(page: _dailyPage + 1),
                    onJumpToPage: (target) => _loadDaily(page: target),
                  )
                : null,
            trailingActions: [
              IconButton(
                tooltip: 'Refresh trends',
                onPressed: _isLoadingDaily
                    ? null
                    : () => _loadDaily(page: _dailyPage),
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Unified Material 3 Expressive ranked tag card shared by both **Rising Now**
/// and **Daily Top Searches**.
class _TrendTagCard extends StatelessWidget {
  const _TrendTagCard({
    super.key,
    required this.rank,
    required this.displayName,
    required this.category,
    required this.metricLabel,
    required this.isFollowed,
    required this.isFollowBusy,
    required this.showFollowButton,
    required this.followButtonKey,
    required this.chartButtonKey,
    required this.onTap,
    required this.onToggleFollow,
    required this.onOpenChart,
    this.progressRatio,
    this.progressBarKey,
  });

  final int rank;
  final String displayName;
  final PostTagCategory? category;
  final String metricLabel;
  final double? progressRatio;
  final Key? progressBarKey;
  final bool isFollowed;
  final bool isFollowBusy;
  final bool showFollowButton;
  final Key followButtonKey;
  final Key chartButtonKey;
  final VoidCallback onTap;
  final VoidCallback onToggleFollow;
  final VoidCallback onOpenChart;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isAmoled = isAmoledDarkTheme(context);
    final catColor = category != null
        ? tagCategoryColor(category!, theme.brightness)
        : null;
    final isTopThree = rank <= 3;

    final borderSide = catColor != null
        ? BorderSide(color: catColor.withValues(alpha: isAmoled ? 0.42 : 0.32))
        : (isTopThree
              ? BorderSide(
                  color: colors.primary.withValues(
                    alpha: isAmoled ? 0.42 : 0.30,
                  ),
                )
              : (isAmoled
                    ? amoledHairlineBorderSide(context)
                    : BorderSide(
                        color: colors.outlineVariant.withValues(alpha: 0.35),
                      )));

    final rankBg = catColor != null
        ? catColor.withValues(alpha: 0.16)
        : (isTopThree ? colors.primaryContainer : colors.surfaceContainerHigh);
    final rankFg =
        catColor ??
        (isTopThree ? colors.onPrimaryContainer : colors.onSurfaceVariant);
    final titleColor = catColor ?? colors.onSurface;
    final chartColor = catColor ?? colors.primary;
    final barColor =
        catColor ?? (isTopThree ? colors.primary : colors.secondary);

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: borderSide,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final textScale =
                  MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
              final stackActions =
                  constraints.maxWidth < 320 || textScale >= 1.5;

              final rankBadge = ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: rankBg,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '#$rank',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: rankFg,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              );

              final titleSection = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: titleColor,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (category != null && catColor != null)
                        AppStatusPill(
                          label: category!.label,
                          backgroundColor: catColor.withValues(alpha: 0.14),
                          foregroundColor: catColor,
                        ),
                      Text(
                        metricLabel,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  if (progressRatio != null) ...[
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: Container(
                        height: 4,
                        width: double.infinity,
                        color: colors.surfaceContainerHighest,
                        alignment: Alignment.centerLeft,
                        child: FractionallySizedBox(
                          key: progressBarKey,
                          widthFactor: progressRatio,
                          child: Container(
                            decoration: BoxDecoration(
                              color: barColor,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              );

              final actionButtons = <Widget>[
                if (showFollowButton)
                  IconButton(
                    key: followButtonKey,
                    tooltip: isFollowed ? 'Unfollow tag' : 'Follow tag',
                    onPressed: isFollowBusy ? null : onToggleFollow,
                    icon: Icon(
                      isFollowed
                          ? Icons.bookmark_added_rounded
                          : Icons.bookmark_add_outlined,
                      color: isFollowed ? colors.primary : null,
                    ),
                  ),
                IconButton(
                  key: chartButtonKey,
                  tooltip: 'View search trend chart',
                  onPressed: onOpenChart,
                  icon: Icon(Icons.show_chart_rounded, color: chartColor),
                ),
              ];

              if (stackActions) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        rankBadge,
                        const SizedBox(width: 12),
                        Expanded(child: titleSection),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 4,
                      runSpacing: 4,
                      children: actionButtons,
                    ),
                  ],
                );
              }

              return Row(
                children: [
                  rankBadge,
                  const SizedBox(width: 12),
                  Expanded(child: titleSection),
                  const SizedBox(width: 4),
                  ...actionButtons,
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

bool _isSameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;
