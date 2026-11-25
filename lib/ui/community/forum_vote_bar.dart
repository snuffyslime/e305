import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/social/community_interactions_api.dart';
import '../widgets/expressive_ui.dart';

/// Expressive Material 3 segmented voting bar for tag-proposal and BUR forum
/// posts (`+1 Upvote`, `0 Meh`, `-1 Downvote`, `Flip` [score `2`]).
///
/// Displays a live consensus meter across all votes and lets the user tap the
/// vote count pill to inspect every voter in a modal bottom sheet.
class ForumPostVoteBar extends StatefulWidget {
  const ForumPostVoteBar({
    super.key,
    required this.account,
    required this.apiClient,
    required this.forumPostId,
    this.interactionsApi,
    this.initialVotes,
    this.initialVoteScore,
    this.autoLoadVotes = true,
    this.onVotesChanged,
  });

  final SiteAccount account;
  final E621ApiClient apiClient;
  final int forumPostId;
  final CommunityInteractionsApi? interactionsApi;
  final List<ForumPostVoteItem>? initialVotes;
  final int? initialVoteScore;
  final bool autoLoadVotes;
  final ValueChanged<List<ForumPostVoteItem>>? onVotesChanged;

  @override
  State<ForumPostVoteBar> createState() => _ForumPostVoteBarState();
}

class _ForumPostVoteBarState extends State<ForumPostVoteBar> {
  late final CommunityInteractionsApi _api;
  CancelToken? _cancelToken;

  List<ForumPostVoteItem> _votes = const [];
  int? _myVoteScore;
  bool _hasLoadedVotes = false;
  bool _isLoadingVotes = false;
  bool _isSubmitting = false;
  String? _error;

  bool get _isSignedIn => !widget.account.isAnonymous;

  @override
  void initState() {
    super.initState();
    _api = widget.interactionsApi ?? CommunityInteractionsApi(widget.apiClient);
    if (widget.initialVotes != null) {
      _votes = List<ForumPostVoteItem>.from(widget.initialVotes!);
      _myVoteScore = _findMyVoteScore(_votes);
      _hasLoadedVotes = true;
    } else if (widget.autoLoadVotes && _isSignedIn) {
      _loadVotes();
    }
  }

  @override
  void didUpdateWidget(covariant ForumPostVoteBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.forumPostId != widget.forumPostId ||
        oldWidget.account.id != widget.account.id ||
        oldWidget.account.username != widget.account.username) {
      _cancelToken?.cancel('Updated');
      if (widget.initialVotes != null) {
        _votes = List<ForumPostVoteItem>.from(widget.initialVotes!);
        _myVoteScore = _findMyVoteScore(_votes);
        _hasLoadedVotes = true;
        _isLoadingVotes = false;
        _error = null;
      } else {
        _votes = const [];
        _myVoteScore = null;
        _hasLoadedVotes = false;
        _error = null;
        if (widget.autoLoadVotes && _isSignedIn) {
          _loadVotes();
        }
      }
    }
  }

  @override
  void dispose() {
    _cancelToken?.cancel('Disposed');
    super.dispose();
  }

  int? _findMyVoteScore(List<ForumPostVoteItem> votes) {
    final username = widget.account.username?.trim().toLowerCase();
    if (username == null || username.isEmpty) return null;
    for (final vote in votes) {
      if (vote.creatorName?.trim().toLowerCase() == username) {
        return vote.score;
      }
    }
    return null;
  }

  Future<void> _loadVotes() async {
    if (!_isSignedIn) return;
    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isLoadingVotes = true;
      _error = null;
    });

    try {
      final votes = await _api.fetchForumPostVotes(
        account: widget.account,
        forumPostId: widget.forumPostId,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _votes = votes;
        _myVoteScore = _findMyVoteScore(votes);
        _hasLoadedVotes = true;
        _isLoadingVotes = false;
      });
      widget.onVotesChanged?.call(_votes);
    } on ApiException catch (err) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = err.message;
        _isLoadingVotes = false;
      });
    } catch (err) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = '$err';
        _isLoadingVotes = false;
      });
    }
  }

  Future<void> _toggleVote(int score) async {
    if (!_isSignedIn || _isSubmitting) return;
    final previousVotes = _votes;
    final previousScore = _myVoteScore;
    final isRemoving = _myVoteScore == score;

    setState(() {
      _isSubmitting = true;
      _error = null;
    });

    try {
      if (isRemoving) {
        await _api.removeForumPostVote(
          account: widget.account,
          forumPostId: widget.forumPostId,
        );
        if (!mounted) return;
        final updated = _removeCurrentUserVote(previousVotes);
        setState(() {
          _votes = updated;
          _myVoteScore = null;
          _hasLoadedVotes = true;
          _isSubmitting = false;
        });
        widget.onVotesChanged?.call(_votes);
      } else {
        final created = await _api.voteForumPost(
          account: widget.account,
          forumPostId: widget.forumPostId,
          score: score,
        );
        if (!mounted) return;
        final normalized =
            (created.creatorName == null && widget.account.username != null)
            ? created.copyWith(creatorName: widget.account.username)
            : created;
        final updated = _upsertCurrentUserVote(previousVotes, normalized);
        setState(() {
          _votes = updated;
          _myVoteScore = normalized.score;
          _hasLoadedVotes = true;
          _isSubmitting = false;
        });
        widget.onVotesChanged?.call(_votes);
      }
    } on ApiException catch (err) {
      if (!mounted) return;
      setState(() {
        _votes = previousVotes;
        _myVoteScore = previousScore;
        _error = err.message;
        _isSubmitting = false;
      });
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(err.message)));
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _votes = previousVotes;
        _myVoteScore = previousScore;
        _error = '$err';
        _isSubmitting = false;
      });
    }
  }

  List<ForumPostVoteItem> _removeCurrentUserVote(
    List<ForumPostVoteItem> current,
  ) {
    final username = widget.account.username?.trim().toLowerCase();
    if (username == null || username.isEmpty) return current;
    return [
      for (final vote in current)
        if (vote.creatorName?.trim().toLowerCase() != username) vote,
    ];
  }

  List<ForumPostVoteItem> _upsertCurrentUserVote(
    List<ForumPostVoteItem> current,
    ForumPostVoteItem nextVote,
  ) {
    final username =
        (nextVote.creatorName ?? widget.account.username)?.trim().toLowerCase();
    final filtered = [
      for (final vote in current)
        if (username == null ||
            username.isEmpty ||
            vote.creatorName?.trim().toLowerCase() != username)
          vote,
    ];
    return [nextVote, ...filtered];
  }

  Future<void> _openVotersSheet() async {
    final latestVotes = await showForumPostVotersSheet(
      context: context,
      account: widget.account,
      apiClient: widget.apiClient,
      forumPostId: widget.forumPostId,
      interactionsApi: _api,
      initialVotes: _hasLoadedVotes ? _votes : null,
    );
    if (!mounted || latestVotes == null) return;
    setState(() {
      _votes = latestVotes;
      _myVoteScore = _findMyVoteScore(latestVotes);
      _hasLoadedVotes = true;
    });
    widget.onVotesChanged?.call(_votes);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final stats = _VoteBreakdown.fromVotes(_votes);
    final voteCountLabel = stats.total == 1 ? '1 vote' : '${stats.total} votes';

    return Container(
      key: ValueKey('forum_vote_bar_${widget.forumPostId}'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(16),
        border: Border.fromBorderSide(
          amoledHairlineBorderSide(context, alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Icon(
                      Icons.how_to_vote_outlined,
                      size: 16,
                      color: colors.primary,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        _consensusHeadline(stats),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: colors.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Material(
                type: MaterialType.transparency,
                child: InkWell(
                  key: ValueKey('forum_vote_count_button_${widget.forumPostId}'),
                  borderRadius: BorderRadius.circular(999),
                  onTap: _isSignedIn ? _openVotersSheet : null,
                  child: _isLoadingVotes
                      ? Material(
                          color: colors.secondaryContainer,
                          shape: const StadiumBorder(),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 4,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const SizedBox(
                                  width: 12,
                                  height: 12,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  voteCountLabel,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: colors.onSecondaryContainer,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      : AppStatusPill(
                          label: voteCountLabel,
                          icon: Icons.people_outline_rounded,
                          tone: AppStatusTone.secondary,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 4,
                          ),
                        ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _ConsensusMeter(
            key: ValueKey('forum_vote_consensus_meter_${widget.forumPostId}'),
            stats: stats,
            colors: colors,
          ),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, constraints) {
              final scaledBase = MediaQuery.textScalerOf(context).scale(11);
              final useTwoByTwo =
                  constraints.maxWidth < (scaledBase * 28).clamp(280.0, 560.0);
              final upButton = _buildSegmentButton(
                context: context,
                score: 1,
                label: '+1',
                tooltip: _isSignedIn
                    ? (_myVoteScore == 1 ? 'Remove Upvote' : 'Upvote (+1)')
                    : 'Sign in to vote',
                icon: _myVoteScore == 1
                    ? Icons.thumb_up_alt_rounded
                    : Icons.thumb_up_alt_outlined,
                activeBg: _voteColor(1, colors),
                activeFg: _voteOnColor(1, colors),
                count: stats.up,
              );
              final mehButton = _buildSegmentButton(
                context: context,
                score: 0,
                label: 'Meh',
                tooltip: _isSignedIn
                    ? (_myVoteScore == 0 ? 'Remove Meh vote' : 'Meh (0)')
                    : 'Sign in to vote',
                icon: Icons.sentiment_neutral_rounded,
                activeBg: _voteColor(0, colors),
                activeFg: _voteOnColor(0, colors),
                count: stats.meh,
              );
              final downButton = _buildSegmentButton(
                context: context,
                score: -1,
                label: '-1',
                tooltip: _isSignedIn
                    ? (_myVoteScore == -1
                          ? 'Remove Downvote'
                          : 'Downvote (-1)')
                    : 'Sign in to vote',
                icon: _myVoteScore == -1
                    ? Icons.thumb_down_alt_rounded
                    : Icons.thumb_down_alt_outlined,
                activeBg: _voteColor(-1, colors),
                activeFg: _voteOnColor(-1, colors),
                count: stats.down,
              );
              final flipButton = _buildSegmentButton(
                context: context,
                score: 2,
                label: 'Flip',
                tooltip: _isSignedIn
                    ? (_myVoteScore == 2 ? 'Remove Flip vote' : 'Flip (2)')
                    : 'Sign in to vote',
                icon: Icons.swap_horiz_rounded,
                activeBg: _voteColor(2, colors),
                activeFg: _voteOnColor(2, colors),
                count: stats.flip,
              );

              return Container(
                decoration: BoxDecoration(
                  color: colors.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(useTwoByTwo ? 20 : 999),
                  border: Border.fromBorderSide(
                    amoledHairlineBorderSide(context, alpha: 0.6),
                  ),
                ),
                padding: const EdgeInsets.all(4),
                child: useTwoByTwo
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Expanded(child: upButton),
                              const SizedBox(width: 4),
                              Expanded(child: mehButton),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              Expanded(child: downButton),
                              const SizedBox(width: 4),
                              Expanded(child: flipButton),
                            ],
                          ),
                        ],
                      )
                    : Row(
                        children: [
                          Expanded(child: upButton),
                          const SizedBox(width: 4),
                          Expanded(child: mehButton),
                          const SizedBox(width: 4),
                          Expanded(child: downButton),
                          const SizedBox(width: 4),
                          Expanded(child: flipButton),
                        ],
                      ),
              );
            },
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.error),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSegmentButton({
    required BuildContext context,
    required int score,
    required String label,
    required String tooltip,
    required IconData icon,
    required Color activeBg,
    required Color activeFg,
    required int count,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final selected = _myVoteScore == score;
    final enabled = _isSignedIn && !_isSubmitting;

    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        selected: selected,
        label: '$tooltip, $count',
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            color: selected ? activeBg : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: ValueKey('forum_vote_btn_${score}_${widget.forumPostId}'),
              borderRadius: BorderRadius.circular(999),
              onTap: enabled ? () => _toggleVote(score) : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 8,
                ),
                child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        icon,
                        size: 15,
                        color: selected
                            ? activeFg
                            : enabled
                            ? colors.onSurfaceVariant
                            : colors.onSurfaceVariant.withValues(alpha: 0.45),
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          count > 0 ? '$label ($count)' : label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontWeight: selected
                                ? FontWeight.w700
                                : FontWeight.w600,
                            color: selected
                                ? activeFg
                                : enabled
                                ? colors.onSurface
                                : colors.onSurface.withValues(alpha: 0.45),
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
    );
  }

  String _consensusHeadline(_VoteBreakdown stats) {
    if (stats.total == 0) {
      if (widget.initialVoteScore != null) {
        return 'Score ${widget.initialVoteScore}';
      }
      return 'No votes yet';
    }
    final pct = (stats.positiveRatio * 100).round();
    final net = stats.netScore;
    final netText = net > 0 ? '+$net' : '$net';
    return '$pct% positive ($netText)';
  }
}

/// Opens a Material 3 modal bottom sheet listing all voters on [forumPostId].
///
/// Returns the fetched list of votes if refreshed, so callers can synchronize
/// local vote counts immediately.
Future<List<ForumPostVoteItem>?> showForumPostVotersSheet({
  required BuildContext context,
  required SiteAccount account,
  required E621ApiClient apiClient,
  required int forumPostId,
  CommunityInteractionsApi? interactionsApi,
  List<ForumPostVoteItem>? initialVotes,
}) {
  return showAdaptiveModalSheet<List<ForumPostVoteItem>>(
    context: context,
    bottomSheetHeightFactor: 0.82,
    builder: (sheetContext) => _ForumPostVotersSheet(
      account: account,
      apiClient: apiClient,
      forumPostId: forumPostId,
      interactionsApi:
          interactionsApi ?? CommunityInteractionsApi(apiClient),
      initialVotes: initialVotes,
    ),
  );
}

class _ForumPostVotersSheet extends StatefulWidget {
  const _ForumPostVotersSheet({
    required this.account,
    required this.apiClient,
    required this.forumPostId,
    required this.interactionsApi,
    this.initialVotes,
  });

  final SiteAccount account;
  final E621ApiClient apiClient;
  final int forumPostId;
  final CommunityInteractionsApi interactionsApi;
  final List<ForumPostVoteItem>? initialVotes;

  @override
  State<_ForumPostVotersSheet> createState() => _ForumPostVotersSheetState();
}

class _ForumPostVotersSheetState extends State<_ForumPostVotersSheet> {
  CancelToken? _cancelToken;
  late List<ForumPostVoteItem> _votes;
  bool _isLoading = true;
  String? _error;
  int? _scoreFilter;

  @override
  void initState() {
    super.initState();
    _votes = widget.initialVotes != null
        ? List<ForumPostVoteItem>.from(widget.initialVotes!)
        : const [];
    _loadVotes();
  }

  @override
  void dispose() {
    _cancelToken?.cancel('Disposed');
    super.dispose();
  }

  Future<void> _loadVotes() async {
    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final fetched = await widget.interactionsApi.fetchForumPostVotes(
        account: widget.account,
        forumPostId: widget.forumPostId,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _votes = fetched;
        _isLoading = false;
      });
    } on ApiException catch (err) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = err.message;
        _isLoading = false;
      });
    } catch (err) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = '$err';
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final stats = _VoteBreakdown.fromVotes(_votes);
    final visible = _scoreFilter == null
        ? _votes
        : [for (final v in _votes) if (v.score == _scoreFilter) v];

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        key: ValueKey('forum_voters_sheet_${widget.forumPostId}'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExpressiveHeaderBar(
            icon: Icons.how_to_vote_outlined,
            title: 'Forum Post #${widget.forumPostId} Votes',
            subtitle: stats.total == 1
                ? '1 voter recorded'
                : '${stats.total} voters recorded',
            padding: const EdgeInsets.fromLTRB(0, 8, 0, 8),
            trailing: [
              IconButton(
                tooltip: 'Refresh votes',
                onPressed: _isLoading ? null : _loadVotes,
                icon: const Icon(Icons.refresh_rounded),
              ),
              IconButton(
                tooltip: 'Close',
                onPressed: () => Navigator.of(context).pop(_votes),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _ConsensusMeter(stats: stats, colors: colors),
          const SizedBox(height: 12),
          ListingFilterChipStrip<int?>(
            selectedValue: _scoreFilter,
            options: [
              ListingFilterOption(value: null, label: 'All (${stats.total})'),
              ListingFilterOption(value: 1, label: '+1 Up (${stats.up})'),
              ListingFilterOption(value: 0, label: '0 Meh (${stats.meh})'),
              ListingFilterOption(value: -1, label: '-1 Down (${stats.down})'),
              ListingFilterOption(value: 2, label: 'Flip (${stats.flip})'),
            ],
            onSelected: (value) => setState(() => _scoreFilter = value),
          ),
          const SizedBox(height: 12),
          const Divider(height: 1),
          Flexible(
            child: _isLoading && _votes.isEmpty
                ? const Padding(
                    padding: EdgeInsets.symmetric(vertical: 32),
                    child: Center(child: CircularProgressIndicator()),
                  )
                : _error != null && _votes.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Center(
                      child: ExpressiveErrorCard(
                        message: _error!,
                        onRetry: _loadVotes,
                      ),
                    ),
                  )
                : visible.isEmpty
                ? const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Center(
                      child: ExpressiveEmptyState(
                        icon: Icons.how_to_vote_outlined,
                        title: 'No votes match this filter.',
                      ),
                    ),
                  )
                : ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: visible.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final vote = visible[index];
                      final bg = _voteColor(vote.score, colors);
                      final fg = _voteOnColor(vote.score, colors);
                      final timestamp = _formatTimestamp(vote.createdAt);
                      return ListTile(
                        key: ValueKey('forum_voter_row_${vote.id}_$index'),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: amoledHairlineBorderSide(context),
                        ),
                        tileColor: colors.surfaceContainerLow,
                        leading: CircleAvatar(
                          radius: 16,
                          backgroundColor: bg,
                          foregroundColor: fg,
                          child: Icon(_voteIcon(vote.score), size: 16),
                        ),
                        title: Text(
                          vote.displayCreatorName,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: timestamp != null
                            ? Text(
                                timestamp,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              )
                            : null,
                        trailing: AppStatusPill(
                          label: vote.scoreLabel,
                          backgroundColor: bg,
                          foregroundColor: fg,
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _VoteBreakdown {
  const _VoteBreakdown({
    required this.up,
    required this.meh,
    required this.down,
    required this.flip,
  });

  final int up;
  final int meh;
  final int down;
  final int flip;

  int get total => up + meh + down + flip;
  int get netScore => up - down;
  double get positiveRatio => total == 0 ? 0 : up / total;

  factory _VoteBreakdown.fromVotes(List<ForumPostVoteItem> votes) {
    var up = 0;
    var meh = 0;
    var down = 0;
    var flip = 0;
    for (final v in votes) {
      switch (v.score) {
        case 1:
          up++;
        case 0:
          meh++;
        case -1:
          down++;
        case 2:
          flip++;
      }
    }
    return _VoteBreakdown(up: up, meh: meh, down: down, flip: flip);
  }
}

class _ConsensusMeter extends StatelessWidget {
  const _ConsensusMeter({
    super.key,
    required this.stats,
    required this.colors,
  });

  final _VoteBreakdown stats;
  final ColorScheme colors;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: SizedBox(
        height: 8,
        child: stats.total == 0
            ? ColoredBox(
                color: colors.surfaceContainerHighest,
                child: const SizedBox.expand(),
              )
            : Row(
                children: [
                  if (stats.up > 0)
                    Expanded(
                      flex: stats.up,
                      child: ColoredBox(
                        color: _voteColor(1, colors),
                        child: const SizedBox.expand(),
                      ),
                    ),
                  if (stats.flip > 0)
                    Expanded(
                      flex: stats.flip,
                      child: ColoredBox(
                        color: _voteColor(2, colors),
                        child: const SizedBox.expand(),
                      ),
                    ),
                  if (stats.meh > 0)
                    Expanded(
                      flex: stats.meh,
                      child: ColoredBox(
                        color: _voteColor(0, colors),
                        child: const SizedBox.expand(),
                      ),
                    ),
                  if (stats.down > 0)
                    Expanded(
                      flex: stats.down,
                      child: ColoredBox(
                        color: _voteColor(-1, colors),
                        child: const SizedBox.expand(),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

IconData _voteIcon(int score) => switch (score) {
  1 => Icons.thumb_up_alt_rounded,
  0 => Icons.sentiment_neutral_rounded,
  -1 => Icons.thumb_down_alt_rounded,
  2 => Icons.swap_horiz_rounded,
  _ => Icons.how_to_vote_rounded,
};

Color _voteColor(int score, ColorScheme colors) => switch (score) {
  1 => colors.primary,
  0 => colors.secondaryContainer,
  -1 => colors.error,
  2 => colors.tertiary,
  _ => colors.primary,
};

Color _voteOnColor(int score, ColorScheme colors) => switch (score) {
  1 => colors.onPrimary,
  0 => colors.onSecondaryContainer,
  -1 => colors.onError,
  2 => colors.onTertiary,
  _ => colors.onPrimary,
};

String? _formatTimestamp(DateTime? dt) {
  if (dt == null) return null;
  final local = dt.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}
