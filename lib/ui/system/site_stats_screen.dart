import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/posts/post_detail.dart';
import '../../data/system/system_diagnostics_api.dart';
import '../listings/listing_scaffold_widgets.dart';
import '../post_viewer/tag_category_colors.dart';
import '../widgets/expressive_ui.dart';

/// Material 3 Expressive bento dashboard presenting all site-wide statistics
/// from `GET /stats.json`.
class SiteStatsScreen extends StatefulWidget {
  const SiteStatsScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.diagnosticsApi,
    this.initialStats,
    this.clock,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final SystemDiagnosticsApi? diagnosticsApi;
  final SiteStatsSnapshot? initialStats;
  final DateTime Function()? clock;

  @override
  State<SiteStatsScreen> createState() => _SiteStatsScreenState();
}

class _SiteStatsScreenState extends State<SiteStatsScreen>
    with AppScrollToTopStateMixin {
  late final SystemDiagnosticsApi _api;
  CancelToken? _cancelToken;
  SiteStatsSnapshot? _stats;
  bool _isLoading = false;
  String? _error;
  String? _lastHost;

  SiteAccount get _account =>
      widget.accountRepository.activeAccount ??
      SiteAccount(id: 'guest', host: 'https://e926.net');

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _api =
        widget.diagnosticsApi ??
        SystemDiagnosticsApi(widget.apiClient, clock: widget.clock);
    _stats = widget.initialStats;
    _lastHost = _account.host;
    widget.accountRepository.addListener(_handleAccountChange);
    if (_stats == null) {
      _loadStats();
    }
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_handleAccountChange);
    _cancelToken?.cancel('disposed');
    super.dispose();
  }

  void _handleAccountChange() {
    final nextHost = _account.host;
    if (nextHost != _lastHost) {
      _lastHost = nextHost;
      _loadStats();
    }
  }

  Future<void> _loadStats() async {
    _cancelToken?.cancel('refresh');
    final token = CancelToken();
    _cancelToken = token;

    if (mounted) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }

    try {
      final snapshot = await _api.fetchSiteStats(
        account: _account,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _stats = snapshot;
        _isLoading = false;
        _error = null;
      });
    } on ApiException catch (error) {
      if (error.isCancelled || !mounted) return;
      setState(() {
        _isLoading = false;
        _error = error.message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = 'Failed to load site statistics: $error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final account = _account;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Site Statistics'),
            Text(
              account.displayHost,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
      body: Stack(
        children: [
          _buildBody(context),
          Positioned(
            left: shouldDockFloatingActionsTopRight(context) ? null : 0,
            right: 0,
            top: shouldDockFloatingActionsTopRight(context) ? 0 : null,
            bottom: shouldDockFloatingActionsTopRight(context) ? null : 0,
            child: ListingFloatingBottomActions(
              actions: [
                IconButton(
                  key: const ValueKey('site_stats_refresh_button'),
                  tooltip: 'Refresh statistics',
                  onPressed: _isLoading ? null : _loadStats,
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    if (_isLoading && _stats == null) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null && _stats == null) {
      return Center(
        child: SingleChildScrollView(
          controller: primaryScrollController,
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: ExpressiveErrorCard(
              message: _error!,
              icon: Icons.bar_chart_rounded,
              onRetry: _loadStats,
            ),
          ),
        ),
      );
    }

    final stats = _stats!;
    final brightness = theme.brightness;
    final now = _now();
    final siteAge = stats.siteAge(now: now);

    return RefreshIndicator(
      onRefresh: _loadStats,
      child: ListView(
        key: const ValueKey('site_stats_scroll_view'),
        controller: primaryScrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          12,
          12,
          12,
          listingBottomDockClearanceFor(
            context,
            hasSearchBar: false,
            hasTopRow: true,
          ),
        ),
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: ExpressiveBannerCard(
                tone: ExpressiveBannerTone.error,
                icon: Icons.warning_amber_rounded,
                message: _error!,
              ),
            ),
          _buildHeroBentoGrid(context, stats, siteAge),
          const SizedBox(height: 16),
          _ProportionalBarCard(
            key: const ValueKey('stats_card_ratings'),
            title: 'Rating Split',
            subtitle:
                '${formatGroupedNumber(stats.totalRatedPosts)} rated posts',
            icon: Icons.shield_outlined,
            segments: [
              _BarSegment(
                label: 'Safe',
                count: stats.safePosts,
                color: ratingBadgeColor('s', brightness),
              ),
              _BarSegment(
                label: 'Questionable',
                count: stats.questionablePosts,
                color: ratingBadgeColor('q', brightness),
              ),
              _BarSegment(
                label: 'Explicit',
                count: stats.explicitPosts,
                color: ratingBadgeColor('e', brightness),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _ProportionalBarCard(
            key: const ValueKey('stats_card_formats'),
            title: 'File Formats',
            subtitle:
                'Avg ${formatByteSize(stats.averageFileSize)} · ${formatByteSize(stats.totalFileSize)} total',
            icon: Icons.perm_media_outlined,
            segments: [
              _BarSegment(
                label: 'JPG',
                count: stats.jpgPosts,
                color: colors.primary,
              ),
              _BarSegment(
                label: 'PNG',
                count: stats.pngPosts,
                color: colors.tertiary,
              ),
              _BarSegment(
                label: 'WebP',
                count: stats.webpPosts,
                color: colors.secondary,
              ),
              _BarSegment(
                label: 'GIF',
                count: stats.gifPosts,
                color: Color.lerp(colors.primary, colors.tertiary, 0.5)!,
              ),
              _BarSegment(
                label: 'WebM',
                count: stats.webmPosts,
                color: colors.error,
              ),
              _BarSegment(
                label: 'MP4',
                count: stats.mp4Posts,
                color: Color.lerp(colors.secondary, colors.primary, 0.5)!,
              ),
              _BarSegment(
                label: 'SWF',
                count: stats.swfPosts,
                color: colors.outline,
              ),
            ],
          ),
          const SizedBox(height: 16),
          _ProportionalBarCard(
            key: const ValueKey('stats_card_tags'),
            title: 'Tags by Category',
            subtitle: '${formatGroupedNumber(stats.totalTags)} total tags',
            icon: Icons.sell_outlined,
            segments: [
              _BarSegment(
                label: 'General',
                count: stats.generalTags,
                color: tagCategoryColor(PostTagCategory.general, brightness),
              ),
              _BarSegment(
                label: 'Artist',
                count: stats.artistTags,
                color: tagCategoryColor(PostTagCategory.artist, brightness),
              ),
              _BarSegment(
                label: 'Character',
                count: stats.characterTags,
                color: tagCategoryColor(PostTagCategory.character, brightness),
              ),
              _BarSegment(
                label: 'Copyright',
                count: stats.copyrightTags,
                color: tagCategoryColor(PostTagCategory.copyright, brightness),
              ),
              _BarSegment(
                label: 'Species',
                count: stats.speciesTags,
                color: tagCategoryColor(PostTagCategory.species, brightness),
              ),
              _BarSegment(
                label: 'Contributor',
                count: stats.contributorTags,
                color: tagCategoryColor(
                  PostTagCategory.contributor,
                  brightness,
                ),
              ),
              _BarSegment(
                label: 'Meta',
                count: stats.metaTags,
                color: tagCategoryColor(PostTagCategory.meta, brightness),
              ),
              _BarSegment(
                label: 'Lore',
                count: stats.loreTags,
                color: tagCategoryColor(PostTagCategory.lore, brightness),
              ),
              _BarSegment(
                label: 'Invalid',
                count: stats.invalidTags,
                color: tagCategoryColor(PostTagCategory.invalid, brightness),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _buildCommunityTotalsCard(context, stats),
          const SizedBox(height: 16),
          _buildUserRanksCard(context, stats),
          const SizedBox(height: 16),
          _buildUpdatedFooter(context, stats),
        ],
      ),
    );
  }

  Widget _buildHeroBentoGrid(
    BuildContext context,
    SiteStatsSnapshot stats,
    Duration? siteAge,
  ) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final heroCards = <Widget>[
      AppMetricCard(
        key: const ValueKey('hero_card_total_storage'),
        label: 'Total Storage',
        value: formatByteSize(stats.totalFileSize),
        subtitle: 'Avg ${formatByteSize(stats.averageFileSize)} / post',
        icon: Icons.storage_rounded,
        backgroundColor: colors.secondaryContainer,
        foregroundColor: colors.onSecondaryContainer,
      ),
      AppMetricCard(
        key: const ValueKey('hero_card_posts_per_day'),
        label: 'Posts / Day',
        value: formatGroupedNumber(stats.postsPerDay),
        subtitle: '${formatCompactNumber(stats.totalFavorites)} favorites',
        icon: Icons.trending_up_rounded,
        backgroundColor: colors.tertiaryContainer,
        foregroundColor: colors.onTertiaryContainer,
      ),
      AppMetricCard(
        key: const ValueKey('hero_card_total_users'),
        label: 'Total Users',
        value: formatCompactNumber(stats.totalUsers),
        subtitle:
            '${formatCompactNumber(stats.activeUsers3Months)} active (3mo)',
        icon: Icons.people_outline_rounded,
        backgroundColor: colors.surfaceContainerHigh,
        foregroundColor: colors.onSurface,
      ),
      AppMetricCard(
        key: const ValueKey('hero_card_site_age'),
        label: 'Site Age',
        value: siteAge != null ? formatSiteAge(siteAge) : '—',
        subtitle: stats.started != null
            ? 'Since ${_formatIsoDate(stats.started!)}'
            : 'Launch date unknown',
        icon: Icons.cake_outlined,
        backgroundColor: colors.surfaceContainerHigh,
        foregroundColor: colors.onSurface,
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Featured Active Posts banner card
        Card(
          key: const ValueKey('hero_card_active_posts'),
          elevation: 0,
          margin: EdgeInsets.zero,
          color: colors.primaryContainer,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: amoledHairlineBorderSide(context),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: colors.primary.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        Icons.collections_rounded,
                        color: colors.onPrimaryContainer,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Active Posts',
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: colors.onPrimaryContainer.withValues(
                                alpha: 0.85,
                              ),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            formatGroupedNumber(stats.activePosts),
                            style: theme.textTheme.headlineMedium?.copyWith(
                              color: colors.onPrimaryContainer,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    AppStatusPill(
                      label: '${formatCompactNumber(stats.totalPosts)} total',
                      backgroundColor: colors.onPrimaryContainer.withValues(
                        alpha: 0.1,
                      ),
                      foregroundColor: colors.onPrimaryContainer,
                    ),
                    AppStatusPill(
                      label:
                          '${formatCompactNumber(stats.deletedPosts)} deleted',
                      backgroundColor: colors.onPrimaryContainer.withValues(
                        alpha: 0.1,
                      ),
                      foregroundColor: colors.onPrimaryContainer,
                    ),
                    AppStatusPill(
                      label:
                          '${formatCompactNumber(stats.destroyedPosts)} destroyed',
                      backgroundColor: colors.onPrimaryContainer.withValues(
                        alpha: 0.1,
                      ),
                      foregroundColor: colors.onPrimaryContainer,
                    ),
                    AppStatusPill(
                      label: '${formatCompactNumber(stats.totalVotes)} votes',
                      backgroundColor: colors.onPrimaryContainer.withValues(
                        alpha: 0.1,
                      ),
                      foregroundColor: colors.onPrimaryContainer,
                    ),
                    AppStatusPill(
                      label: '${formatCompactNumber(stats.totalNotes)} notes',
                      backgroundColor: colors.onPrimaryContainer.withValues(
                        alpha: 0.1,
                      ),
                      foregroundColor: colors.onPrimaryContainer,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final textScale =
                MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
            final columns = constraints.maxWidth >= 720
                ? 4
                : (textScale >= 1.7 || constraints.maxWidth < 300 ? 1 : 2);
            const spacing = 12.0;
            final itemWidth =
                (constraints.maxWidth - spacing * (columns - 1)) / columns;
            return Wrap(
              spacing: spacing,
              runSpacing: spacing,
              children: [
                for (final card in heroCards)
                  SizedBox(width: itemWidth, child: card),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildCommunityTotalsCard(
    BuildContext context,
    SiteStatsSnapshot stats,
  ) {
    final colors = Theme.of(context).colorScheme;

    final segments = <_BarSegment>[
      _BarSegment(
        label: 'Comments',
        count: stats.totalComments,
        color: colors.primary,
      ),
      _BarSegment(
        label: 'Forum Posts',
        count: stats.totalForumPosts,
        color: colors.tertiary,
      ),
      _BarSegment(
        label: 'Blips',
        count: stats.totalBlips,
        color: colors.secondary,
      ),
      _BarSegment(
        label: 'DMails',
        count: stats.totalDmails,
        color: Color.lerp(colors.primary, colors.tertiary, 0.5)!,
      ),
      _BarSegment(label: 'Pools', count: stats.totalPools, color: colors.error),
      _BarSegment(
        label: 'Sets',
        count: stats.totalSets,
        color: Color.lerp(colors.secondary, colors.primary, 0.5)!,
      ),
    ];

    final details = <({String title, String primary, String secondary})>[
      (
        title: 'Comments',
        primary: formatCompactNumber(stats.totalComments),
        secondary:
            '${formatCompactNumber(stats.activeComments)} active · ${stats.averageCommentsPerDay}/day',
      ),
      (
        title: 'Forum Posts',
        primary: formatCompactNumber(stats.totalForumPosts),
        secondary:
            '${formatCompactNumber(stats.totalForumThreads)} threads · ${stats.averagePostsPerThread}/thread',
      ),
      (
        title: 'Blips',
        primary: formatCompactNumber(stats.totalBlips),
        secondary:
            '${formatCompactNumber(stats.activeBlips)} active · ${stats.averageBlipsPerDay}/day',
      ),
      (
        title: 'DMails',
        primary: formatCompactNumber(stats.totalDmails),
        secondary: '${stats.averageRegistrationsPerDay} signups/day',
      ),
      (
        title: 'Pools',
        primary: formatCompactNumber(stats.totalPools),
        secondary:
            'Avg ${stats.averagePostsPerPool.toStringAsFixed(1)} posts/pool',
      ),
      (
        title: 'Sets',
        primary: formatCompactNumber(stats.totalSets),
        secondary:
            '${formatCompactNumber(stats.publicSets)} pub · ${stats.averagePostsPerSet.toStringAsFixed(1)}/set',
      ),
    ];

    return Card(
      key: const ValueKey('stats_card_community'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: isAmoledDarkTheme(context)
            ? amoledHairlineBorderSide(context)
            : BorderSide(color: colors.outlineVariant.withValues(alpha: 0.35)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const AppSectionHeader(
              icon: Icons.forum_outlined,
              title: 'Community Totals',
            ),
            const SizedBox(height: 12),
            _StackedProportionalBar(segments: segments),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                final textScale =
                    MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
                final cols = constraints.maxWidth >= 560
                    ? 3
                    : (textScale >= 1.7 || constraints.maxWidth < 300 ? 1 : 2);
                const gap = 8.0;
                final tileWidth =
                    (constraints.maxWidth - gap * (cols - 1)) / cols;
                return Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children: [
                    for (var i = 0; i < details.length; i++)
                      SizedBox(
                        width: tileWidth,
                        child: AppMetricCard(
                          compact: true,
                          accentDotColor: segments[i].color,
                          label: details[i].title,
                          value: details[i].primary,
                          subtitle: details[i].secondary,
                          backgroundColor: colors.surfaceContainer,
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUserRanksCard(BuildContext context, SiteStatsSnapshot stats) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final ranks = <({String label, int count})>[
      (label: 'Members', count: stats.memberUsers),
      (label: 'Privileged', count: stats.privilegedUsers),
      (label: 'Unactivated', count: stats.unactivatedUsers),
      (label: 'Blocked', count: stats.blockedUsers),
      (label: 'Former Staff', count: stats.formerStaffUsers),
      (label: 'Staff', count: stats.staffUsers),
      (label: 'Janitors', count: stats.janitorUsers),
      (label: 'Moderators', count: stats.moderatorUsers),
      (label: 'Admins', count: stats.adminUsers),
    ];

    return Card(
      key: const ValueKey('stats_card_user_ranks'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: isAmoledDarkTheme(context)
            ? amoledHairlineBorderSide(context)
            : BorderSide(color: colors.outlineVariant.withValues(alpha: 0.35)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppSectionHeader(
              icon: Icons.workspace_premium_outlined,
              title: 'User Ranks',
              trailing: Text(
                '${formatGroupedNumber(stats.activeUsers3Months)} active',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final rank in ranks)
                  AppStatusPill(
                    label: '${rank.label}: ${formatGroupedNumber(rank.count)}',
                    tone: AppStatusTone.neutral,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUpdatedFooter(BuildContext context, SiteStatsSnapshot stats) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final updated = stats.updatedAt;
    final label = updated != null
        ? 'Snapshot updated ${_formatTimestampUtc(updated)}'
        : 'Snapshot timestamp unavailable';

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(Icons.schedule_rounded, size: 14, color: colors.onSurfaceVariant),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            label,
            key: const ValueKey('site_stats_updated_at'),
            style: theme.textTheme.labelSmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

class _BarSegment {
  const _BarSegment({
    required this.label,
    required this.count,
    required this.color,
  });

  final String label;
  final int count;
  final Color color;
}

class _ProportionalBarCard extends StatelessWidget {
  const _ProportionalBarCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.segments,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final List<_BarSegment> segments;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final total = segments.fold<int>(0, (sum, s) => sum + s.count);

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: isAmoledDarkTheme(context)
            ? amoledHairlineBorderSide(context)
            : BorderSide(color: colors.outlineVariant.withValues(alpha: 0.35)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppSectionHeader(icon: icon, title: title, subtitle: subtitle),
            const SizedBox(height: 12),
            _StackedProportionalBar(segments: segments),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                for (final segment in segments)
                  _BarLegendChip(segment: segment, total: total),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _StackedProportionalBar extends StatelessWidget {
  const _StackedProportionalBar({required this.segments});

  final List<_BarSegment> segments;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final active = segments.where((s) => s.count > 0).toList(growable: false);
    final total = active.fold<int>(0, (sum, s) => sum + s.count);

    if (active.isEmpty || total <= 0) {
      return Container(
        height: 16,
        decoration: BoxDecoration(
          color: colors.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(8),
        ),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        height: 16,
        child: Row(
          children: [
            for (var i = 0; i < active.length; i++) ...[
              if (i > 0) const SizedBox(width: 2),
              Expanded(
                flex: ((active[i].count / total) * 1000).round().clamp(8, 1000),
                child: ColoredBox(color: active[i].color),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _BarLegendChip extends StatelessWidget {
  const _BarLegendChip({required this.segment, required this.total});

  final _BarSegment segment;
  final int total;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final pct = total > 0 ? (segment.count / total) * 100 : 0.0;
    final pctLabel = pct >= 10 || pct == 0
        ? '${pct.toStringAsFixed(1)}%'
        : pct >= 0.1
        ? '${pct.toStringAsFixed(1)}%'
        : '<0.1%';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: segment.color,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  segment.label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  '${formatCompactNumber(segment.count)} ($pctLabel)',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String _formatIsoDate(DateTime dt) {
  final utc = dt.toUtc();
  final y = utc.year.toString().padLeft(4, '0');
  final m = utc.month.toString().padLeft(2, '0');
  final d = utc.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

String _formatTimestampUtc(DateTime dt) {
  final utc = dt.toUtc();
  final hh = utc.hour.toString().padLeft(2, '0');
  final mm = utc.minute.toString().padLeft(2, '0');
  return '${_formatIsoDate(utc)} $hh:$mm UTC';
}
