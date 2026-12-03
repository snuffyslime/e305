import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/accounts/site_account.dart';
import '../../data/accounts/user_permissions.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/cache/listing_page_preloader.dart';
import '../../data/listings/site_listings_api.dart';
import '../../data/listings/site_listings_models.dart';
import '../../data/social/community_interactions_api.dart';
import '../../data/social/post_comments_api.dart';
import '../social/blip_thread_sheet.dart';
import '../social/dmail_filter_sheet.dart';
import '../social/user_profile_screen.dart';
import '../staff/moderator_and_admin_screens.dart';
import '../widgets/dialog_controller_scope.dart';
import '../widgets/dtext_composer_field.dart';
import '../widgets/dtext_view.dart';
import '../widgets/expressive_ui.dart';
import 'listing_scaffold_widgets.dart';

/// Native e621/e926 Comments listing (`GET /comments.json?group_by=comment`)
/// with body search, pagination, post jump chips, and full DText rendering.
class CommentsScreen extends StatefulWidget {
  const CommentsScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.onSearchTagQuery,
    this.onOpenPostId,
    this.onOpenUserName,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final void Function(String query)? onSearchTagQuery;
  final void Function(int postId)? onOpenPostId;
  final void Function(String userName)? onOpenUserName;

  @override
  State<CommentsScreen> createState() => _CommentsScreenState();
}

class _CommentsScreenState extends State<CommentsScreen>
    with AppScrollToTopStateMixin {
  final _searchController = TextEditingController();
  final _preloader = ListingPagePreloader<List<PostCommentItem>>();
  CancelToken? _cancelToken;

  List<PostCommentItem> _comments = const [];
  final Set<int> _votingIds = <int>{};
  String _groupBy = 'comment';
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  bool _hasNextPage = false;
  String? _lastAccountKey;

  static const int _pageSize = 40;

  PostCommentsApi get _commentsApi => PostCommentsApi(widget.apiClient);

  bool get _isSignedIn =>
      widget.accountRepository.activeAccount?.isAnonymous == false;

  String _scopeKeyFor(SiteAccount account) =>
      '${account.id}|$_groupBy|${_searchController.text.trim()}';

  @override
  void initState() {
    super.initState();
    _lastAccountKey = _accountSignature(widget.accountRepository);
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadPage(1);
  }

  @override
  void didUpdateWidget(covariant CommentsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accountRepository != widget.accountRepository) {
      oldWidget.accountRepository.removeListener(_handleAccountChanged);
      widget.accountRepository.addListener(_handleAccountChanged);
      _handleAccountChanged();
    }
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_handleAccountChanged);
    _cancelToken?.cancel('Disposed');
    _preloader.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _handleAccountChanged() {
    final nextKey = _accountSignature(widget.accountRepository);
    if (nextKey == _lastAccountKey) return;
    _lastAccountKey = nextKey;
    _preloader.clear();
    _loadPage(1, forceRefresh: true);
  }

  void _schedulePrefetch({
    required SiteAccount account,
    required int page,
    required String scopeKey,
    required bool hasNextPage,
  }) {
    final groupBy = _groupBy;
    final bodyMatches = _searchController.text;
    _preloader.schedulePrefetch(
      currentPage: page,
      scopeKey: scopeKey,
      hasNextPage: hasNextPage,
      fetchPage: (targetPage, token) async {
        final results = await _commentsApi.fetchComments(
          account: account,
          groupBy: groupBy,
          bodyMatches: bodyMatches,
          page: targetPage,
          limit: _pageSize,
          cancelToken: token,
        );
        return PrefetchedPageResult(
          data: results,
          hasNextPage: results.length >= _pageSize,
        );
      },
    );
  }

  Future<void> _loadPage(int page, {bool forceRefresh = false}) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) {
      _preloader.clear();
      if (mounted) {
        setState(() {
          _comments = const [];
          _isLoading = false;
          _error = null;
          _hasNextPage = false;
        });
      }
      return;
    }

    final scopeKey = _scopeKeyFor(account);
    _preloader.ensureScope(scopeKey);
    if (forceRefresh) {
      _preloader.clear();
    } else {
      final cached = _preloader.getCached(page, scopeKey: scopeKey);
      if (cached != null) {
        _cancelToken?.cancel('Restored cached comments page $page');
        setState(() {
          _page = page;
          _comments = cached.data;
          _hasNextPage = cached.hasNextPage;
          _error = null;
          _isLoading = false;
        });
        _schedulePrefetch(
          account: account,
          page: page,
          scopeKey: scopeKey,
          hasNextPage: cached.hasNextPage,
        );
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
      _page = page;
    });

    try {
      final results = await _commentsApi.fetchComments(
        account: account,
        groupBy: _groupBy,
        bodyMatches: _searchController.text,
        page: page,
        limit: _pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      final hasNextPage = results.length >= _pageSize;
      _preloader.put(
        page,
        PrefetchedPageResult(data: results, hasNextPage: hasNextPage),
        scopeKey: scopeKey,
      );
      setState(() {
        _comments = results;
        _hasNextPage = hasNextPage;
        _isLoading = false;
      });
      _schedulePrefetch(
        account: account,
        page: page,
        scopeKey: scopeKey,
        hasNextPage: hasNextPage,
      );
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = error.message;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = '$error';
        _isLoading = false;
      });
    }
  }

  Future<void> _voteComment(PostCommentItem comment, int score) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null ||
        account.isAnonymous ||
        _votingIds.contains(comment.id)) {
      return;
    }

    setState(() => _votingIds.add(comment.id));
    try {
      final result = await _commentsApi.voteComment(
        account: account,
        commentId: comment.id,
        score: score,
      );
      if (!mounted) return;
      final nextVote = result.normalizedUserVote;
      setState(() {
        _votingIds.remove(comment.id);
        _comments = [
          for (final item in _comments)
            if (item.id == comment.id)
              item.copyWith(
                score: result.score,
                userVote: nextVote,
                clearUserVote: nextVote == null,
              )
            else
              item,
        ];
      });
      _preloader.put(
        _page,
        PrefetchedPageResult(data: _comments, hasNextPage: _hasNextPage),
        scopeKey: _scopeKeyFor(account),
      );
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _votingIds.remove(comment.id));
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(error.message)));
    } catch (error) {
      if (!mounted) return;
      setState(() => _votingIds.remove(comment.id));
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  List<PostCommentItem>? _cachedGroupedSource;
  List<({int postId, List<PostCommentItem> comments})> _cachedGroupedResult =
      const [];

  List<({int postId, List<PostCommentItem> comments})> _groupedByPost() {
    if (identical(_cachedGroupedSource, _comments)) {
      return _cachedGroupedResult;
    }
    final groups = <int, List<PostCommentItem>>{};
    final order = <int>[];
    for (final comment in _comments) {
      final list = groups[comment.postId];
      if (list != null) {
        list.add(comment);
      } else {
        groups[comment.postId] = [comment];
        order.add(comment.postId);
      }
    }
    _cachedGroupedSource = _comments;
    _cachedGroupedResult = [
      for (final postId in order) (postId: postId, comments: groups[postId]!),
    ];
    return _cachedGroupedResult;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final baseHost =
        widget.accountRepository.activeAccount?.host ?? 'https://e926.net';
    final postGroups = _groupBy == 'post' ? _groupedByPost() : null;

    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: true,
      hasTopRow: true,
      hasFilterStrip: false,
    );

    return Scaffold(
      key: const ValueKey('comments_screen'),
      appBar: AppBar(title: const Text('Comments')),
      body: Column(
        children: [
          ListingTopFilterBar(
            child: ListingFilterChipStrip<String>(
              options: const [
                ListingFilterOption(
                  value: 'comment',
                  label: 'By Comment',
                  chipKey: ValueKey('comments_group_comment'),
                ),
                ListingFilterOption(
                  value: 'post',
                  label: 'By Post',
                  chipKey: ValueKey('comments_group_post'),
                ),
              ],
              selectedValue: _groupBy,
              onSelected: (value) {
                if (_groupBy == value) return;
                setState(() => _groupBy = value);
                _loadPage(1);
              },
              onReselected: (_) => scrollToTop(),
            ),
          ),
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: ListingStateBody(
                    isLoading: _isLoading,
                    isEmpty: _comments.isEmpty,
                    error: _error,
                    emptyLabel: 'No comments found.',
                    onRetry: () => _loadPage(_page, forceRefresh: true),
                    page: _page,
                    pageScopeKey: _groupBy,
                    child: RefreshIndicator(
                      onRefresh: () => _loadPage(_page, forceRefresh: true),
                      child: postGroups != null
                          ? ListView.separated(
                              controller: primaryScrollController,
                              padding: EdgeInsets.fromLTRB(
                                12,
                                12,
                                12,
                                bottomClearance,
                              ),
                              itemCount: postGroups.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 12),
                              itemBuilder: (context, index) {
                                final group = postGroups[index];
                                return Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: Wrap(
                                        spacing: 8,
                                        runSpacing: 4,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          ActionChip(
                                            key: ValueKey(
                                              'comment_group_post_${group.postId}',
                                            ),
                                            avatar: const Icon(
                                              Icons.image_outlined,
                                              size: 16,
                                            ),
                                            label: Text(
                                              'Post #${group.postId}',
                                            ),
                                            onPressed:
                                                widget.onOpenPostId != null
                                                ? () => widget.onOpenPostId!(
                                                    group.postId,
                                                  )
                                                : (widget.onSearchTagQuery ==
                                                          null
                                                      ? null
                                                      : () =>
                                                            widget
                                                                .onSearchTagQuery!(
                                                              'id:${group.postId}',
                                                            )),
                                          ),
                                          Text(
                                            '${group.comments.length} ${group.comments.length == 1 ? 'comment' : 'comments'}',
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(
                                                  color:
                                                      colors.onSurfaceVariant,
                                                ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    for (
                                      var i = 0;
                                      i < group.comments.length;
                                      i++
                                    ) ...[
                                      if (i > 0) const SizedBox(height: 8),
                                      _CommentCard(
                                        comment: group.comments[i],
                                        baseHost: baseHost,
                                        colors: colors,
                                        theme: theme,
                                        showPostChip: false,
                                        canVote: _isSignedIn,
                                        isVoting: _votingIds.contains(
                                          group.comments[i].id,
                                        ),
                                        onVote: (score) => _voteComment(
                                          group.comments[i],
                                          score,
                                        ),
                                        onSearchTagQuery:
                                            widget.onSearchTagQuery,
                                        onOpenPostId: widget.onOpenPostId,
                                        onOpenUserName: widget.onOpenUserName,
                                      ),
                                    ],
                                  ],
                                );
                              },
                            )
                          : ListView.separated(
                              controller: primaryScrollController,
                              padding: EdgeInsets.fromLTRB(
                                12,
                                12,
                                12,
                                bottomClearance,
                              ),
                              itemCount: _comments.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (context, index) {
                                final comment = _comments[index];
                                return _CommentCard(
                                  comment: comment,
                                  baseHost: baseHost,
                                  colors: colors,
                                  theme: theme,
                                  canVote: _isSignedIn,
                                  isVoting: _votingIds.contains(comment.id),
                                  onVote: (score) =>
                                      _voteComment(comment, score),
                                  onSearchTagQuery: widget.onSearchTagQuery,
                                  onOpenPostId: widget.onOpenPostId,
                                  onOpenUserName: widget.onOpenUserName,
                                );
                              },
                            ),
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: ListingBottomSearchDock(
                    searchBarKey: const ValueKey('comments_search_input'),
                    controller: _searchController,
                    hintText: 'Search comment text…',
                    onSubmitted: (_) => _loadPage(1),
                    trailingActions: [
                      IconButton(
                        key: const ValueKey('comments_refresh_button'),
                        tooltip: 'Refresh',
                        onPressed: _isLoading
                            ? null
                            : () => _loadPage(_page, forceRefresh: true),
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                    ],
                    pager: ListingPagerBar(
                      page: _page,
                      canGoPrevious: _page > 1 && !_isLoading,
                      canGoNext: _hasNextPage && !_isLoading,
                      onPrevious: () => _loadPage(_page - 1),
                      onNext: () => _loadPage(_page + 1),
                      isLoading: _isLoading,
                      onJumpToPage: (target) => _loadPage(target),
                    ),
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

class _CommentCard extends StatelessWidget {
  const _CommentCard({
    required this.comment,
    required this.baseHost,
    required this.colors,
    required this.theme,
    this.showPostChip = true,
    this.canVote = false,
    this.isVoting = false,
    this.onVote,
    this.onSearchTagQuery,
    this.onOpenPostId,
    this.onOpenUserName,
  });

  final PostCommentItem comment;
  final String baseHost;
  final ColorScheme colors;
  final ThemeData theme;
  final bool showPostChip;
  final bool canVote;
  final bool isVoting;
  final ValueChanged<int>? onVote;
  final void Function(String query)? onSearchTagQuery;
  final void Function(int postId)? onOpenPostId;
  final void Function(String userName)? onOpenUserName;

  @override
  Widget build(BuildContext context) {
    final creator = comment.displayAuthor;
    final creatorTarget =
        comment.creatorName != null && comment.creatorName!.trim().isNotEmpty
        ? comment.creatorName!.trim()
        : (comment.creatorId != null && comment.creatorId! > 0
              ? '${comment.creatorId}'
              : null);
    final canOpenAuthor = creatorTarget != null && onOpenUserName != null;
    final timestamp = _formatTimestamp(comment.createdAt);
    final scoreLabel = comment.score > 0
        ? '+${comment.score}'
        : '${comment.score}';
    final scoreTone = comment.score > 0
        ? AppStatusTone.primary
        : comment.score < 0
        ? AppStatusTone.error
        : AppStatusTone.neutral;
    final isUpvoted = comment.userVote == 1;
    final isDownvoted = comment.userVote == -1;

    return Card(
      key: ValueKey('comment_card_${comment.id}'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: comment.isSticky
          ? colors.secondaryContainer.withValues(alpha: 0.45)
          : colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (canOpenAuthor)
                  InkWell(
                    key: ValueKey('comment_author_${comment.id}'),
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => onOpenUserName!(creatorTarget),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 2,
                        vertical: 2,
                      ),
                      child: Text(
                        creator,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: colors.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  )
                else
                  Text(
                    creator,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                if (timestamp != null)
                  Text(
                    timestamp,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                AppStatusPill(
                  key: ValueKey('comment_score_${comment.id}'),
                  label: 'Score $scoreLabel',
                  tone: scoreTone,
                ),
                if (comment.isSticky)
                  const AppStatusPill(
                    label: 'Sticky',
                    icon: Icons.push_pin_rounded,
                    tone: AppStatusTone.secondary,
                  ),
                if (comment.warningType != null &&
                    comment.warningType!.isNotEmpty)
                  AppStatusPill(
                    label: _formatWarningType(comment.warningType!),
                    icon: Icons.warning_amber_rounded,
                    tone: AppStatusTone.error,
                  ),
                if (comment.isHidden)
                  const AppStatusPill(
                    label: 'Hidden',
                    tone: AppStatusTone.neutral,
                  ),
              ],
            ),
            if (showPostChip) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: ActionChip(
                  key: ValueKey('comment_post_${comment.id}_${comment.postId}'),
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  avatar: const Icon(Icons.image_outlined, size: 16),
                  label: Text('Post #${comment.postId}'),
                  onPressed: onOpenPostId != null
                      ? () => onOpenPostId!(comment.postId)
                      : (onSearchTagQuery == null
                            ? null
                            : () => onSearchTagQuery!('id:${comment.postId}')),
                ),
              ),
            ],
            const SizedBox(height: 8),
            DTextView(
              text: comment.body,
              baseHost: baseHost,
              onOpenTagSearch: onSearchTagQuery,
              onOpenPostId:
                  onOpenPostId ??
                  (onSearchTagQuery == null
                      ? null
                      : (id) => onSearchTagQuery!('id:$id')),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                IconButton(
                  key: ValueKey('comment_upvote_${comment.id}'),
                  tooltip: canVote ? 'Upvote comment' : 'Sign in to vote',
                  color: isUpvoted ? colors.primary : colors.onSurfaceVariant,
                  onPressed: canVote && !isVoting && onVote != null
                      ? () => onVote!(1)
                      : null,
                  icon: Icon(
                    isUpvoted
                        ? Icons.thumb_up_alt_rounded
                        : Icons.thumb_up_alt_outlined,
                    size: 18,
                  ),
                ),
                IconButton(
                  key: ValueKey('comment_downvote_${comment.id}'),
                  tooltip: canVote ? 'Downvote comment' : 'Sign in to vote',
                  color: isDownvoted ? colors.error : colors.onSurfaceVariant,
                  onPressed: canVote && !isVoting && onVote != null
                      ? () => onVote!(-1)
                      : null,
                  icon: Icon(
                    isDownvoted
                        ? Icons.thumb_down_alt_rounded
                        : Icons.thumb_down_alt_outlined,
                    size: 18,
                  ),
                ),
                if (isVoting) ...[
                  const SizedBox(width: 8),
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Native e621/e926 Blips feed (`GET /blips.json`) with body search,
/// pagination, DText rendering, and a composer dialog for signed-in users.
class BlipsScreen extends StatefulWidget {
  const BlipsScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.onSearchTagQuery,
    this.onOpenPostId,
    this.onOpenUserName,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final void Function(String query)? onSearchTagQuery;
  final void Function(int postId)? onOpenPostId;
  final void Function(String userName)? onOpenUserName;

  @override
  State<BlipsScreen> createState() => _BlipsScreenState();
}

class _BlipsScreenState extends State<BlipsScreen>
    with AppScrollToTopStateMixin {
  final _searchController = TextEditingController();
  final _preloader = ListingPagePreloader<List<BlipItem>>();
  CancelToken? _cancelToken;

  List<BlipItem> _blips = const [];
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  bool _hasNextPage = false;
  String? _lastAccountKey;

  static const int _pageSize = 40;

  SiteListingsApi get _listingsApi => SiteListingsApi(widget.apiClient);

  bool get _isSignedIn =>
      widget.accountRepository.activeAccount?.isAnonymous == false;

  String _scopeKeyFor(SiteAccount account) =>
      '${account.id}|${_searchController.text.trim()}';

  @override
  void initState() {
    super.initState();
    _lastAccountKey = _accountSignature(widget.accountRepository);
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadPage(1);
  }

  @override
  void didUpdateWidget(covariant BlipsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accountRepository != widget.accountRepository) {
      oldWidget.accountRepository.removeListener(_handleAccountChanged);
      widget.accountRepository.addListener(_handleAccountChanged);
      _handleAccountChanged();
    }
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_handleAccountChanged);
    _cancelToken?.cancel('Disposed');
    _preloader.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _handleAccountChanged() {
    final nextKey = _accountSignature(widget.accountRepository);
    if (nextKey == _lastAccountKey) return;
    _lastAccountKey = nextKey;
    _preloader.clear();
    _loadPage(1, forceRefresh: true);
  }

  void _schedulePrefetch({
    required SiteAccount account,
    required int page,
    required String scopeKey,
    required bool hasNextPage,
  }) {
    final bodyMatches = _searchController.text;
    _preloader.schedulePrefetch(
      currentPage: page,
      scopeKey: scopeKey,
      hasNextPage: hasNextPage,
      fetchPage: (targetPage, token) async {
        final results = await _listingsApi.fetchBlips(
          account: account,
          bodyMatches: bodyMatches,
          page: targetPage,
          limit: _pageSize,
          cancelToken: token,
        );
        return PrefetchedPageResult(
          data: results,
          hasNextPage: results.length >= _pageSize,
        );
      },
    );
  }

  Future<void> _loadPage(int page, {bool forceRefresh = false}) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) {
      _preloader.clear();
      if (mounted) {
        setState(() {
          _blips = const [];
          _isLoading = false;
          _error = null;
          _hasNextPage = false;
        });
      }
      return;
    }

    final scopeKey = _scopeKeyFor(account);
    _preloader.ensureScope(scopeKey);
    if (forceRefresh) {
      _preloader.clear();
    } else {
      final cached = _preloader.getCached(page, scopeKey: scopeKey);
      if (cached != null) {
        _cancelToken?.cancel('Restored cached blips page $page');
        setState(() {
          _page = page;
          _blips = cached.data;
          _hasNextPage = cached.hasNextPage;
          _error = null;
          _isLoading = false;
        });
        _schedulePrefetch(
          account: account,
          page: page,
          scopeKey: scopeKey,
          hasNextPage: cached.hasNextPage,
        );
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
      _page = page;
    });

    try {
      final results = await _listingsApi.fetchBlips(
        account: account,
        bodyMatches: _searchController.text,
        page: page,
        limit: _pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      final hasNextPage = results.length >= _pageSize;
      _preloader.put(
        page,
        PrefetchedPageResult(data: results, hasNextPage: hasNextPage),
        scopeKey: scopeKey,
      );
      setState(() {
        _blips = results;
        _hasNextPage = hasNextPage;
        _isLoading = false;
      });
      _schedulePrefetch(
        account: account,
        page: page,
        scopeKey: scopeKey,
        hasNextPage: hasNextPage,
      );
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = error.message;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = '$error';
        _isLoading = false;
      });
    }
  }

  Future<void> _openCreateBlipDialog({int? initialResponseTo}) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;

    String? formError;
    var isSubmitting = false;

    final created = await showDialog<BlipItem?>(
      context: context,
      builder: (dialogContext) => DialogControllerScope(
        initialTexts: [
          '',
          initialResponseTo != null ? '$initialResponseTo' : '',
        ],
        builder: (ctx, controllers, setDialogState) {
          final bodyController = controllers[0];
          final responseController = controllers[1];
          return ExpressiveDialog(
            icon: initialResponseTo != null
                ? Icons.reply_rounded
                : Icons.chat_bubble_outline_rounded,
            title: initialResponseTo != null
                ? 'Reply to Blip #$initialResponseTo'
                : 'New Blip',
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const ValueKey('new_blip_body_input'),
                    controller: bodyController,
                    minLines: 3,
                    maxLines: 6,
                    autofocus: true,
                    decoration: InputDecoration(
                      labelText: 'Message (DText supported)',
                      errorText: formError,
                    ),
                  ),
                  MarkdownDTextHelper(
                    key: const ValueKey('new_blip_markdown_helper'),
                    controller: bodyController,
                    enabled: !isSubmitting,
                    padding: const EdgeInsets.only(top: 8),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const ValueKey('new_blip_response_to_input'),
                    controller: responseController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Reply to blip ID (optional)',
                      hintText: 'e.g. 12345',
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSubmitting
                    ? null
                    : () => Navigator.of(dialogContext).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const ValueKey('submit_new_blip_button'),
                onPressed: isSubmitting
                    ? null
                    : () async {
                        final rawBody = bodyController.text.trim();
                        if (rawBody.isEmpty) {
                          setDialogState(
                            () => formError = 'Please enter a blip message.',
                          );
                          return;
                        }
                        final trimmedBody = resolveDTextForSubmit(rawBody).dtext
                            .trim();
                        if (trimmedBody.isEmpty) {
                          setDialogState(
                            () => formError = 'Please enter a blip message.',
                          );
                          return;
                        }
                        final rawReply = responseController.text.trim();
                        int? parsedReply;
                        if (rawReply.isNotEmpty) {
                          parsedReply = int.tryParse(rawReply);
                          if (parsedReply == null || parsedReply <= 0) {
                            setDialogState(
                              () => formError =
                                  'Reply-to ID must be a positive number.',
                            );
                            return;
                          }
                        }

                        setDialogState(() {
                          isSubmitting = true;
                          formError = null;
                        });

                        try {
                          final blip = await _listingsApi.createBlip(
                            account: account,
                            body: trimmedBody,
                            responseTo: parsedReply,
                          );
                          if (dialogContext.mounted) {
                            Navigator.of(dialogContext).pop(blip);
                          }
                        } on ApiException catch (err) {
                          if (dialogContext.mounted) {
                            setDialogState(() {
                              isSubmitting = false;
                              formError = err.message;
                            });
                          }
                        } catch (err) {
                          if (dialogContext.mounted) {
                            setDialogState(() {
                              isSubmitting = false;
                              formError = '$err';
                            });
                          }
                        }
                      },
                child: isSubmitting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Post'),
              ),
            ],
          );
        },
      ),
    );

    if (created != null && mounted) {
      final hydrated = (created.creatorName == null && account.username != null)
          ? BlipItem(
              id: created.id,
              body: created.body,
              creatorId: created.creatorId,
              creatorName: account.username,
              responseTo: created.responseTo,
              isHidden: created.isHidden,
              warningType: created.warningType,
              createdAt: created.createdAt ?? DateTime.now(),
            )
          : created;
      _preloader.clear();
      setState(() {
        _blips = [hydrated, ..._blips];
        _error = null;
      });
    }
  }

  Future<void> _openBlipThread(BlipItem blip) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || blip.id <= 0) return;

    await showBlipThreadSheet(
      context: context,
      account: account,
      apiClient: widget.apiClient,
      blip: BlipDetailItem.fromBlipItem(blip),
      onSearchTagQuery: widget.onSearchTagQuery,
      onBlipUpdated: (updated) {
        if (!mounted) return;
        _preloader.clear();
        setState(() {
          _blips = [
            for (final item in _blips)
              if (item.id == updated.id) updated.toBlipItem() else item,
          ];
        });
      },
      onBlipDeleted: (deletedId) {
        if (!mounted) return;
        _preloader.clear();
        setState(() {
          _blips = _blips
              .where((item) => item.id != deletedId)
              .toList(growable: false);
        });
      },
      onReplyCreated: (reply) {
        if (!mounted) return;
        _preloader.clear();
        setState(() {
          _blips = [reply.toBlipItem(), ..._blips];
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final baseHost =
        widget.accountRepository.activeAccount?.host ?? 'https://e926.net';

    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: true,
      hasTopRow: true,
      hasFilterStrip: false,
    );

    return Scaffold(
      key: const ValueKey('blips_screen'),
      appBar: AppBar(title: const Text('Blips')),
      body: Stack(
        children: [
          Positioned.fill(
            child: ListingStateBody(
              isLoading: _isLoading,
              isEmpty: _blips.isEmpty,
              error: _error,
              emptyLabel: 'No blips found.',
              onRetry: () => _loadPage(_page, forceRefresh: true),
              page: _page,
              child: RefreshIndicator(
                onRefresh: () => _loadPage(_page, forceRefresh: true),
                child: ListView.separated(
                  controller: primaryScrollController,
                  padding: EdgeInsets.fromLTRB(12, 12, 12, bottomClearance),
                  itemCount: _blips.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final blip = _blips[index];
                    return _BlipCard(
                      blip: blip,
                      baseHost: baseHost,
                      colors: colors,
                      theme: theme,
                      onSearchTagQuery: widget.onSearchTagQuery,
                      onOpenPostId: widget.onOpenPostId,
                      onOpenUserName: widget.onOpenUserName,
                      onOpenThread: blip.id > 0
                          ? () => _openBlipThread(blip)
                          : null,
                      onReply: _isSignedIn && blip.id > 0
                          ? () => _openCreateBlipDialog(
                              initialResponseTo: blip.id,
                            )
                          : null,
                    );
                  },
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: ListingBottomSearchDock(
              searchBarKey: const ValueKey('blips_search_input'),
              controller: _searchController,
              hintText: 'Search blips…',
              onSubmitted: (_) => _loadPage(1),
              trailingActions: [
                IconButton(
                  key: const ValueKey('blips_refresh_button'),
                  tooltip: 'Refresh',
                  onPressed: _isLoading
                      ? null
                      : () => _loadPage(_page, forceRefresh: true),
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
              pager: ListingPagerBar(
                page: _page,
                canGoPrevious: _page > 1 && !_isLoading,
                canGoNext: _hasNextPage && !_isLoading,
                onPrevious: () => _loadPage(_page - 1),
                onNext: () => _loadPage(_page + 1),
                isLoading: _isLoading,
                onJumpToPage: (target) => _loadPage(target),
              ),
              createButton: _isSignedIn
                  ? ListingCreateButton(
                      key: const ValueKey('new_blip_button'),
                      label: 'New Blip',
                      onPressed: () => _openCreateBlipDialog(),
                    )
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

class _BlipCard extends StatelessWidget {
  const _BlipCard({
    required this.blip,
    required this.baseHost,
    required this.colors,
    required this.theme,
    this.onSearchTagQuery,
    this.onOpenPostId,
    this.onOpenUserName,
    this.onOpenThread,
    this.onReply,
  });

  final BlipItem blip;
  final String baseHost;
  final ColorScheme colors;
  final ThemeData theme;
  final void Function(String query)? onSearchTagQuery;
  final void Function(int postId)? onOpenPostId;
  final void Function(String userName)? onOpenUserName;
  final VoidCallback? onOpenThread;
  final VoidCallback? onReply;

  @override
  Widget build(BuildContext context) {
    final creator =
        blip.creatorName ??
        (blip.creatorId != null ? 'User #${blip.creatorId}' : 'Anonymous');
    final creatorTarget =
        blip.creatorName != null && blip.creatorName!.trim().isNotEmpty
        ? blip.creatorName!.trim()
        : (blip.creatorId != null && blip.creatorId! > 0
              ? '${blip.creatorId}'
              : null);
    final canOpenAuthor = creatorTarget != null && onOpenUserName != null;
    final timestamp = _formatTimestamp(blip.createdAt);

    return Card(
      key: ValueKey('blip_card_${blip.id}'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpenThread,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (canOpenAuthor)
                          InkWell(
                            key: ValueKey('blip_author_${blip.id}'),
                            borderRadius: BorderRadius.circular(8),
                            onTap: () => onOpenUserName!(creatorTarget),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 2,
                                vertical: 2,
                              ),
                              child: Text(
                                creator,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  color: colors.primary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          )
                        else
                          Text(
                            creator,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        AppStatusPill(
                          label: '#${blip.id}',
                          tone: AppStatusTone.neutral,
                        ),
                        if (blip.responseTo != null && blip.responseTo! > 0)
                          AppStatusPill(
                            key: ValueKey('blip_reply_badge_${blip.id}'),
                            label: 'Reply to #${blip.responseTo}',
                            icon: Icons.reply_rounded,
                            tone: AppStatusTone.secondary,
                          ),
                        if (blip.warningType != null &&
                            blip.warningType!.isNotEmpty)
                          AppStatusPill(
                            label: _formatWarningType(blip.warningType!),
                            icon: Icons.warning_amber_rounded,
                            tone: AppStatusTone.error,
                          ),
                        if (blip.isHidden)
                          const AppStatusPill(
                            label: 'Hidden',
                            tone: AppStatusTone.neutral,
                          ),
                        if (timestamp != null)
                          Text(
                            timestamp,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (onReply != null)
                    IconButton(
                      tooltip: 'Reply to #${blip.id}',
                      onPressed: onReply,
                      icon: const Icon(Icons.reply_rounded, size: 18),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              DTextView(
                text: blip.body,
                baseHost: baseHost,
                onOpenTagSearch: onSearchTagQuery,
                onOpenPostId:
                    onOpenPostId ??
                    (onSearchTagQuery == null
                        ? null
                        : (id) => onSearchTagQuery!('id:$id')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Native e621/e926 Users directory (`GET /users.json`) with username search,
/// sort menu (`date`, `post_upload_count`, `name`), pagination, and quick
/// uploads/favorites search chips.
class UsersScreen extends StatefulWidget {
  const UsersScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.onSearchTagQuery,
    this.permissions,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final void Function(String query)? onSearchTagQuery;
  final UserPermissions? permissions;

  @override
  State<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends State<UsersScreen>
    with AppScrollToTopStateMixin {
  final _searchController = TextEditingController();
  final _preloader = ListingPagePreloader<List<UserListingItem>>();
  CancelToken? _cancelToken;

  List<UserListingItem> _users = const [];
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  String _order = 'date';
  bool _hasNextPage = false;
  String? _lastAccountKey;

  static const int _pageSize = 40;

  static const Map<String, String> _sortLabels = {
    'date': 'Newest (Date)',
    'post_upload_count': 'Most Uploads',
    'name': 'Name',
  };

  SiteListingsApi get _listingsApi => SiteListingsApi(widget.apiClient);

  String _scopeKeyFor(SiteAccount account) =>
      '${account.id}|${_searchController.text.trim()}|$_order';

  @override
  void initState() {
    super.initState();
    _lastAccountKey = _accountSignature(widget.accountRepository);
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadPage(1);
  }

  @override
  void didUpdateWidget(covariant UsersScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accountRepository != widget.accountRepository) {
      oldWidget.accountRepository.removeListener(_handleAccountChanged);
      widget.accountRepository.addListener(_handleAccountChanged);
      _handleAccountChanged();
    }
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_handleAccountChanged);
    _cancelToken?.cancel('Disposed');
    _preloader.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _handleAccountChanged() {
    final nextKey = _accountSignature(widget.accountRepository);
    if (nextKey == _lastAccountKey) return;
    _lastAccountKey = nextKey;
    _preloader.clear();
    _loadPage(1, forceRefresh: true);
  }

  void _schedulePrefetch({
    required SiteAccount account,
    required int page,
    required String scopeKey,
    required bool hasNextPage,
  }) {
    final nameQuery = _searchController.text;
    final order = _order;
    _preloader.schedulePrefetch(
      currentPage: page,
      scopeKey: scopeKey,
      hasNextPage: hasNextPage,
      fetchPage: (targetPage, token) async {
        final results = await _listingsApi.fetchUsers(
          account: account,
          nameMatches: nameQuery,
          order: order,
          page: targetPage,
          limit: _pageSize,
          cancelToken: token,
        );
        return PrefetchedPageResult(
          data: results,
          hasNextPage: results.length >= _pageSize,
        );
      },
    );
  }

  Future<void> _loadPage(int page, {bool forceRefresh = false}) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) {
      _preloader.clear();
      if (mounted) {
        setState(() {
          _users = const [];
          _isLoading = false;
          _error = null;
          _hasNextPage = false;
        });
      }
      return;
    }

    final scopeKey = _scopeKeyFor(account);
    _preloader.ensureScope(scopeKey);
    if (forceRefresh) {
      _preloader.clear();
    } else {
      final cached = _preloader.getCached(page, scopeKey: scopeKey);
      if (cached != null) {
        _cancelToken?.cancel('Restored cached users page $page');
        setState(() {
          _page = page;
          _users = cached.data;
          _hasNextPage = cached.hasNextPage;
          _error = null;
          _isLoading = false;
        });
        _schedulePrefetch(
          account: account,
          page: page,
          scopeKey: scopeKey,
          hasNextPage: cached.hasNextPage,
        );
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
      _page = page;
    });

    try {
      final results = await _listingsApi.fetchUsers(
        account: account,
        nameMatches: _searchController.text,
        order: _order,
        page: page,
        limit: _pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      final hasNextPage = results.length >= _pageSize;
      _preloader.put(
        page,
        PrefetchedPageResult(data: results, hasNextPage: hasNextPage),
        scopeKey: scopeKey,
      );
      setState(() {
        _users = results;
        _hasNextPage = hasNextPage;
        _isLoading = false;
      });
      _schedulePrefetch(
        account: account,
        page: page,
        scopeKey: scopeKey,
        hasNextPage: hasNextPage,
      );
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = error.message;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = '$error';
        _isLoading = false;
      });
    }
  }

  void _openUserProfile(UserListingItem user) {
    final account = widget.accountRepository.activeAccount;
    if (account == null) return;
    final perms = widget.permissions;
    final target = user.name.trim().isNotEmpty
        ? user.name.trim()
        : '${user.id}';
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (profileContext) => UserProfileScreen(
          idOrName: target,
          account: account,
          apiClient: widget.apiClient,
          onSearchTagQuery: widget.onSearchTagQuery == null
              ? null
              : (query) {
                  Navigator.of(profileContext).popUntil((r) => r.isFirst);
                  widget.onSearchTagQuery!(query);
                },
          onOpenStaffTools: perms != null && perms.isModeratorPlus
              ? (profile) {
                  showUserStaffToolsSheet(
                    context: profileContext,
                    account: account,
                    apiClient: widget.apiClient,
                    permissions: perms,
                    userId: profile.id > 0 ? profile.id : user.id,
                    userName: profile.name.isNotEmpty
                        ? profile.name
                        : user.name,
                    profile: profile,
                    onOpenTagSearch: widget.onSearchTagQuery == null
                        ? null
                        : (query) {
                            Navigator.of(profileContext)
                                .popUntil((r) => r.isFirst);
                            widget.onSearchTagQuery!(query);
                          },
                  );
                }
              : null,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: true,
      hasTopRow: true,
      hasFilterStrip: false,
    );

    return Scaffold(
      key: const ValueKey('users_screen'),
      appBar: AppBar(title: const Text('Users')),
      body: Stack(
        children: [
          Positioned.fill(
            child: ListingStateBody(
              isLoading: _isLoading,
              isEmpty: _users.isEmpty,
              error: _error,
              emptyLabel: 'No users found.',
              onRetry: () => _loadPage(_page, forceRefresh: true),
              page: _page,
              child: RefreshIndicator(
                onRefresh: () => _loadPage(_page, forceRefresh: true),
                child: ListView.separated(
                  controller: primaryScrollController,
                  padding: EdgeInsets.fromLTRB(12, 12, 12, bottomClearance),
                  itemCount: _users.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final user = _users[index];
                    return _UserCard(
                      user: user,
                      colors: colors,
                      theme: theme,
                      onTap: () => _openUserProfile(user),
                      onSearchTagQuery: widget.onSearchTagQuery,
                    );
                  },
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: ListingBottomSearchDock(
              searchBarKey: const ValueKey('users_search_input'),
              controller: _searchController,
              hintText: 'Search usernames…',
              onSubmitted: (_) => _loadPage(1),
              trailingActions: [
                ListingSortMenuButton<String>(
                  key: const ValueKey('users_sort_menu'),
                  tooltip: 'Sort users',
                  value: _order,
                  options: [
                    for (final entry in _sortLabels.entries)
                      ListingSortOption(
                        value: entry.key,
                        label: entry.value,
                        itemKey: ValueKey('users_sort_${entry.key}'),
                      ),
                  ],
                  onSelected: (value) {
                    setState(() => _order = value);
                    _loadPage(1);
                  },
                ),
                IconButton(
                  key: const ValueKey('users_refresh_button'),
                  tooltip: 'Refresh',
                  onPressed: _isLoading
                      ? null
                      : () => _loadPage(_page, forceRefresh: true),
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
              pager: ListingPagerBar(
                page: _page,
                canGoPrevious: _page > 1 && !_isLoading,
                canGoNext: _hasNextPage && !_isLoading,
                onPrevious: () => _loadPage(_page - 1),
                onNext: () => _loadPage(_page + 1),
                isLoading: _isLoading,
                onJumpToPage: (target) => _loadPage(target),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _UserCard extends StatelessWidget {
  const _UserCard({
    required this.user,
    required this.colors,
    required this.theme,
    this.onTap,
    this.onSearchTagQuery,
  });

  final UserListingItem user;
  final ColorScheme colors;
  final ThemeData theme;
  final VoidCallback? onTap;
  final void Function(String query)? onSearchTagQuery;

  @override
  Widget build(BuildContext context) {
    final joined = _formatDateOnly(user.createdAt);
    final isStaff = user.level >= 35;

    return Card(
      key: ValueKey('user_card_${user.id}'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    user.name,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  AppStatusPill(
                    key: ValueKey('user_level_${user.id}'),
                    label: user.levelString,
                    tone: isStaff
                        ? AppStatusTone.tertiary
                        : AppStatusTone.secondary,
                  ),
                  if (user.isBanned)
                    AppStatusPill(
                      key: ValueKey('user_banned_${user.id}'),
                      label: 'Banned',
                      icon: Icons.gavel_rounded,
                      tone: AppStatusTone.error,
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                [
                  '${user.postUploadCount} uploads',
                  '${user.favoriteCount} favorites',
                  if (joined != null) 'Joined $joined',
                ].join(' • '),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ActionChip(
                    key: ValueKey('user_uploads_${user.id}'),
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    avatar: const Icon(Icons.upload_outlined, size: 16),
                    label: const Text('Uploads'),
                    onPressed: onSearchTagQuery == null
                        ? null
                        : () => onSearchTagQuery!('user:${user.name}'),
                  ),
                  ActionChip(
                    key: ValueKey('user_favorites_${user.id}'),
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    avatar: const Icon(
                      Icons.favorite_outline_rounded,
                      size: 16,
                    ),
                    label: const Text('Favorites'),
                    onPressed: onSearchTagQuery == null
                        ? null
                        : () => onSearchTagQuery!('fav:${user.name}'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Native e621/e926 Direct Mail inbox (`GET /dmails.json`) behind
/// [ListingSignInGate] with bottom search dock, folder filters (`All`,
/// `Received`, `Sent`), long-press + drag multi-selection batch actions,
/// mark-all-read, and [DMailDetailScreen].
class DMailsScreen extends StatefulWidget {
  const DMailsScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.onOpenAccountSwitcher,
    this.onSearchTagQuery,
    this.onOpenPostId,
    this.onOpenUserName,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final VoidCallback? onOpenAccountSwitcher;
  final void Function(String query)? onSearchTagQuery;
  final void Function(int postId)? onOpenPostId;
  final void Function(String userName)? onOpenUserName;

  @override
  State<DMailsScreen> createState() => _DMailsScreenState();
}

class _DMailsScreenState extends State<DMailsScreen>
    with AppScrollToTopStateMixin {
  final _searchController = TextEditingController();
  final _scrollController = ScrollController();

  @override
  bool scrollToTop() => jumpScrollControllerToTop(_scrollController);
  final _listGestureKey = GlobalKey();
  final _preloader = ListingPagePreloader<List<DMailItem>>();
  CancelToken? _cancelToken;

  List<DMailItem> _dmails = const [];
  final Set<int> _selectedDMailIds = <int>{};
  bool _isLoading = false;
  bool _isMarkingAllRead = false;
  bool _isBatchRunning = false;
  String? _batchProgressLabel;
  String? _error;
  int _page = 1;
  String _folder = 'all';
  bool _hasNextPage = false;
  String? _lastAccountKey;

  int? _dragAnchorIndex;
  int? _dragLastIndex;
  bool _dragSelectAdding = true;
  Set<int> _dragBaseSelectedIds = const <int>{};
  Offset? _dragLastGlobalPosition;
  Timer? _dragAutoScrollTimer;
  double _dragAutoScrollSpeed = 0;

  static const int _pageSize = 40;

  SiteListingsApi get _listingsApi => SiteListingsApi(widget.apiClient);
  CommunityInteractionsApi get _interactionsApi =>
      CommunityInteractionsApi(widget.apiClient);

  bool get _isSignedIn =>
      widget.accountRepository.activeAccount?.isAnonymous == false;

  bool get _isSelectionMode => _selectedDMailIds.isNotEmpty;
  bool get _isDragSelecting => _dragAnchorIndex != null;

  @override
  void initState() {
    super.initState();
    _lastAccountKey = _accountSignature(widget.accountRepository);
    widget.accountRepository.addListener(_handleAccountChanged);
    if (_isSignedIn) {
      _loadPage(1);
    }
  }

  @override
  void didUpdateWidget(covariant DMailsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accountRepository != widget.accountRepository) {
      oldWidget.accountRepository.removeListener(_handleAccountChanged);
      widget.accountRepository.addListener(_handleAccountChanged);
      _handleAccountChanged();
    }
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_handleAccountChanged);
    _stopDragSelection();
    _cancelToken?.cancel('Disposed');
    _preloader.dispose();
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _handleAccountChanged() {
    final nextKey = _accountSignature(widget.accountRepository);
    if (nextKey == _lastAccountKey) return;
    _lastAccountKey = nextKey;
    _stopDragSelection();
    _selectedDMailIds.clear();
    _preloader.clear();

    if (_isSignedIn) {
      _loadPage(1, forceRefresh: true);
    } else {
      _cancelToken?.cancel('Signed out');
      if (mounted) {
        setState(() {
          _dmails = const [];
          _isLoading = false;
          _error = null;
          _page = 1;
          _hasNextPage = false;
        });
      }
    }
  }

  void _clearSelection() {
    _stopDragSelection();
    if (_selectedDMailIds.isEmpty) return;
    setState(() => _selectedDMailIds.clear());
  }

  void _toggleDMailSelection(int dmailId) {
    if (_isBatchRunning) return;
    setState(() {
      if (_selectedDMailIds.contains(dmailId)) {
        _selectedDMailIds.remove(dmailId);
      } else {
        _selectedDMailIds.add(dmailId);
      }
    });
  }

  void _toggleSelectAll() {
    if (_isBatchRunning || _dmails.isEmpty) return;
    setState(() {
      final allSelected = _dmails.every(
        (d) => _selectedDMailIds.contains(d.id),
      );
      if (allSelected) {
        _selectedDMailIds.clear();
      } else {
        _selectedDMailIds
          ..clear()
          ..addAll(_dmails.map((d) => d.id));
      }
    });
  }

  _DMailHitTarget? _hitTestDMail(Offset globalPosition) {
    final renderObj = _listGestureKey.currentContext?.findRenderObject();
    if (renderObj is! RenderBox || !renderObj.hasSize) return null;
    final size = renderObj.size;
    final rawLocal = renderObj.globalToLocal(globalPosition);
    final maxX = math.max(4.0, size.width - 4.0);
    final maxY = math.max(4.0, size.height - 4.0);
    final clampedX = rawLocal.dx.clamp(4.0, maxX).toDouble();
    final clampedY = rawLocal.dy.clamp(4.0, maxY).toDouble();

    final probes = <Offset>[
      Offset(clampedX, clampedY),
      Offset(clampedX, (clampedY + 5).clamp(4.0, maxY).toDouble()),
      Offset(clampedX, (clampedY - 5).clamp(4.0, maxY).toDouble()),
      Offset((clampedX + 5).clamp(4.0, maxX).toDouble(), clampedY),
      Offset((clampedX - 5).clamp(4.0, maxX).toDouble(), clampedY),
    ];

    for (final probe in probes) {
      final result = BoxHitTestResult();
      renderObj.hitTest(result, position: probe);
      for (final entry in result.path) {
        final target = entry.target;
        if (target is RenderMetaData && target.metaData is _DMailHitTarget) {
          return target.metaData as _DMailHitTarget;
        }
      }
    }
    return null;
  }

  int? _resolveDMailIndex(_DMailHitTarget hit) {
    if (_dmails.isEmpty) return null;
    if (hit.index >= 0 &&
        hit.index < _dmails.length &&
        _dmails[hit.index].id == hit.dmailId) {
      return hit.index;
    }
    final found = _dmails.indexWhere((d) => d.id == hit.dmailId);
    return found >= 0 ? found : null;
  }

  void _handleListLongPressStart(LongPressStartDetails details) {
    if (_isBatchRunning) return;
    final hit = _hitTestDMail(details.globalPosition);
    if (hit == null) return;
    final index = _resolveDMailIndex(hit);
    if (index == null) return;

    ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
    _dragBaseSelectedIds = Set<int>.of(_selectedDMailIds);
    _dragSelectAdding = !_selectedDMailIds.contains(hit.dmailId);
    _dragAnchorIndex = index;
    _dragLastIndex = index;
    _dragLastGlobalPosition = details.globalPosition;

    HapticFeedback.mediumImpact();
    _applyDragSelectionRange(index);
  }

  void _handleListLongPressMoveUpdate(LongPressMoveUpdateDetails details) {
    if (!_isDragSelecting || _isBatchRunning) return;
    _dragLastGlobalPosition = details.globalPosition;
    _updateDragSelectionAt(details.globalPosition);
    _updateDragAutoScroll(details.globalPosition);
  }

  void _updateDragSelectionAt(Offset globalPosition) {
    final anchor = _dragAnchorIndex;
    if (anchor == null) return;
    final hit = _hitTestDMail(globalPosition);
    if (hit == null) return;
    final targetIndex = _resolveDMailIndex(hit);
    if (targetIndex == null || targetIndex == _dragLastIndex) return;

    _dragLastIndex = targetIndex;
    HapticFeedback.selectionClick();
    _applyDragSelectionRange(targetIndex);
  }

  void _applyDragSelectionRange(int targetIndex) {
    final anchor = _dragAnchorIndex;
    if (anchor == null || _dmails.isEmpty) return;

    final start = math.min(anchor, targetIndex).clamp(0, _dmails.length - 1);
    final end = math.max(anchor, targetIndex).clamp(0, _dmails.length - 1);
    final updated = Set<int>.of(_dragBaseSelectedIds);
    for (var i = start; i <= end; i++) {
      final id = _dmails[i].id;
      if (_dragSelectAdding) {
        updated.add(id);
      } else {
        updated.remove(id);
      }
    }

    if (mounted) {
      setState(() {
        _selectedDMailIds
          ..clear()
          ..addAll(updated);
      });
    }
  }

  void _updateDragAutoScroll(Offset globalPosition) {
    final renderObj = _listGestureKey.currentContext?.findRenderObject();
    if (renderObj is! RenderBox || !renderObj.hasSize) {
      _stopDragAutoScroll();
      return;
    }
    final local = renderObj.globalToLocal(globalPosition);
    final height = renderObj.size.height;
    const topZone = 72.0;
    const bottomZoneHeight = 72.0;
    final bottomZoneStart = math.max(topZone + 24.0, height - 152.0);
    const maxStep = 14.0;

    if (local.dy < topZone) {
      final intensity = ((topZone - local.dy) / topZone).clamp(0.15, 1.0);
      _dragAutoScrollSpeed = -maxStep * intensity;
    } else if (local.dy > bottomZoneStart) {
      final intensity = ((local.dy - bottomZoneStart) / bottomZoneHeight).clamp(
        0.15,
        1.0,
      );
      _dragAutoScrollSpeed = maxStep * intensity;
    } else {
      _stopDragAutoScroll();
      return;
    }

    _dragAutoScrollTimer ??= Timer.periodic(
      const Duration(milliseconds: 16),
      _onDragAutoScrollTick,
    );
  }

  void _onDragAutoScrollTick(Timer timer) {
    if (!mounted ||
        !_isDragSelecting ||
        _dragAutoScrollSpeed == 0 ||
        !_scrollController.hasClients) {
      _stopDragAutoScroll();
      return;
    }
    final pos = _scrollController.position;
    final nextOffset = (_scrollController.offset + _dragAutoScrollSpeed).clamp(
      pos.minScrollExtent,
      pos.maxScrollExtent,
    );
    if ((nextOffset - _scrollController.offset).abs() < 0.1) return;

    _scrollController.jumpTo(nextOffset);
    final pointer = _dragLastGlobalPosition;
    if (pointer != null) {
      _updateDragSelectionAt(pointer);
    }
  }

  void _stopDragAutoScroll() {
    _dragAutoScrollTimer?.cancel();
    _dragAutoScrollTimer = null;
    _dragAutoScrollSpeed = 0;
  }

  void _stopDragSelection() {
    _stopDragAutoScroll();
    _dragAnchorIndex = null;
    _dragLastIndex = null;
    _dragLastGlobalPosition = null;
    _dragBaseSelectedIds = const <int>{};
  }

  String _scopeKeyFor(SiteAccount account) =>
      '${account.id}|$_folder|${_searchController.text.trim()}';

  void _schedulePrefetch({
    required SiteAccount account,
    required int page,
    required String scopeKey,
    required bool hasNextPage,
  }) {
    final titleMatches = _searchController.text;
    final folder = _folder == 'all' ? null : _folder;
    _preloader.schedulePrefetch(
      currentPage: page,
      scopeKey: scopeKey,
      hasNextPage: hasNextPage,
      fetchPage: (targetPage, token) async {
        final results = await _listingsApi.fetchDMails(
          account: account,
          titleMatches: titleMatches,
          folder: folder,
          page: targetPage,
          limit: _pageSize,
          cancelToken: token,
        );
        return PrefetchedPageResult(
          data: results,
          hasNextPage: results.length >= _pageSize,
        );
      },
    );
  }

  Future<void> _loadPage(int page, {bool forceRefresh = false}) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;

    final scopeKey = _scopeKeyFor(account);
    _preloader.ensureScope(scopeKey);
    if (forceRefresh) {
      _preloader.clear();
    } else {
      final cached = _preloader.getCached(page, scopeKey: scopeKey);
      if (cached != null) {
        _cancelToken?.cancel('Restored cached dmails page $page');
        _stopDragSelection();
        setState(() {
          _page = page;
          _dmails = cached.data;
          _hasNextPage = cached.hasNextPage;
          _error = null;
          _isLoading = false;
          _selectedDMailIds.clear();
        });
        _schedulePrefetch(
          account: account,
          page: page,
          scopeKey: scopeKey,
          hasNextPage: cached.hasNextPage,
        );
        return;
      }
    }

    _preloader.cancelPrefetch();
    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;
    _stopDragSelection();

    setState(() {
      _isLoading = true;
      _error = null;
      _page = page;
      _selectedDMailIds.clear();
    });

    try {
      final results = await _listingsApi.fetchDMails(
        account: account,
        titleMatches: _searchController.text,
        folder: _folder == 'all' ? null : _folder,
        page: page,
        limit: _pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      final hasNextPage = results.length >= _pageSize;
      _preloader.put(
        page,
        PrefetchedPageResult(data: results, hasNextPage: hasNextPage),
        scopeKey: scopeKey,
      );
      setState(() {
        _dmails = results;
        _hasNextPage = hasNextPage;
        _isLoading = false;
      });
      _schedulePrefetch(
        account: account,
        page: page,
        scopeKey: scopeKey,
        hasNextPage: hasNextPage,
      );
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = error.message;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = '$error';
        _isLoading = false;
      });
    }
  }

  Future<void> _markAllRead() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous || _isMarkingAllRead) return;

    setState(() => _isMarkingAllRead = true);
    try {
      await _listingsApi.markAllDMailsRead(account: account);
      if (!mounted) return;
      _preloader.clear();
      setState(() {
        _dmails = [for (final item in _dmails) item.copyWith(isRead: true)];
        _isMarkingAllRead = false;
      });
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(
          const SnackBar(content: Text('All DMails marked as read.')),
        );
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _isMarkingAllRead = false);
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(error.message)));
    } catch (error) {
      if (!mounted) return;
      setState(() => _isMarkingAllRead = false);
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  Future<void> _batchMarkRead() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous || _isBatchRunning) return;
    final targets = [
      for (final item in _dmails)
        if (_selectedDMailIds.contains(item.id) && !item.isRead) item,
    ];
    if (targets.isEmpty) return;

    _stopDragSelection();
    setState(() {
      _isBatchRunning = true;
      _batchProgressLabel = 'Marking 0/${targets.length} read…';
    });

    var succeeded = 0;
    final failedIds = <int>{};
    String? lastError;

    for (var i = 0; i < targets.length; i++) {
      final item = targets[i];
      try {
        await _listingsApi.markDMailRead(account: account, id: item.id);
        succeeded++;
        if (!mounted) return;
        setState(() {
          _dmails = [
            for (final d in _dmails)
              if (d.id == item.id) d.copyWith(isRead: true) else d,
          ];
          _batchProgressLabel = 'Marking ${i + 1}/${targets.length} read…';
        });
      } on ApiException catch (error) {
        failedIds.add(item.id);
        lastError = error.message;
      } catch (error) {
        failedIds.add(item.id);
        lastError = '$error';
      }
    }

    if (!mounted) return;
    if (succeeded > 0) {
      _preloader.clear();
    }
    setState(() {
      _isBatchRunning = false;
      _batchProgressLabel = null;
      _selectedDMailIds
        ..clear()
        ..addAll(failedIds);
    });

    final message = failedIds.isEmpty
        ? 'Marked $succeeded DMail${succeeded == 1 ? '' : 's'} as read.'
        : 'Marked $succeeded read, ${failedIds.length} failed${lastError != null ? ': $lastError' : '.'}';
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _batchMarkUnread() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous || _isBatchRunning) return;
    final targets = [
      for (final item in _dmails)
        if (_selectedDMailIds.contains(item.id) && item.isRead) item,
    ];
    if (targets.isEmpty) return;

    _stopDragSelection();
    setState(() {
      _isBatchRunning = true;
      _batchProgressLabel = 'Marking 0/${targets.length} unread…';
    });

    var succeeded = 0;
    final failedIds = <int>{};
    String? lastError;

    for (var i = 0; i < targets.length; i++) {
      final item = targets[i];
      try {
        await _interactionsApi.markDmailUnread(
          account: account,
          dmailId: item.id,
        );
        succeeded++;
        if (!mounted) return;
        setState(() {
          _dmails = [
            for (final d in _dmails)
              if (d.id == item.id) d.copyWith(isRead: false) else d,
          ];
          _batchProgressLabel = 'Marking ${i + 1}/${targets.length} unread…';
        });
      } on ApiException catch (error) {
        failedIds.add(item.id);
        lastError = error.message;
      } catch (error) {
        failedIds.add(item.id);
        lastError = '$error';
      }
    }

    if (!mounted) return;
    if (succeeded > 0) {
      _preloader.clear();
    }
    setState(() {
      _isBatchRunning = false;
      _batchProgressLabel = null;
      _selectedDMailIds
        ..clear()
        ..addAll(failedIds);
    });

    final message = failedIds.isEmpty
        ? 'Marked $succeeded DMail${succeeded == 1 ? '' : 's'} as unread.'
        : 'Marked $succeeded unread, ${failedIds.length} failed${lastError != null ? ': $lastError' : '.'}';
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _batchDelete() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous || _isBatchRunning) return;
    final targets = [
      for (final item in _dmails)
        if (_selectedDMailIds.contains(item.id)) item,
    ];
    if (targets.isEmpty) return;

    final confirmed = await confirmExpressiveActionDialog(
      context: context,
      title: 'Delete ${targets.length} DMail${targets.length == 1 ? '' : 's'}?',
      message: 'Deleted messages are hidden from your DMail inbox.',
      confirmLabel: 'Delete',
      icon: Icons.delete_outline_rounded,
      isDestructive: true,
      confirmKey: const ValueKey('dmails_batch_delete_confirm'),
    );
    if (confirmed != true || !mounted) return;

    _stopDragSelection();
    setState(() {
      _isBatchRunning = true;
      _batchProgressLabel = 'Deleting 0/${targets.length}…';
    });

    var deleted = 0;
    final failedIds = <int>{};
    String? lastError;

    for (var i = 0; i < targets.length; i++) {
      final item = targets[i];
      try {
        await _listingsApi.deleteDMail(account: account, id: item.id);
        deleted++;
        if (!mounted) return;
        setState(() {
          _dmails = [
            for (final d in _dmails)
              if (d.id != item.id) d,
          ];
          _selectedDMailIds.remove(item.id);
          _batchProgressLabel = 'Deleting ${i + 1}/${targets.length}…';
        });
      } on ApiException catch (error) {
        failedIds.add(item.id);
        lastError = error.message;
      } catch (error) {
        failedIds.add(item.id);
        lastError = '$error';
      }
    }

    if (!mounted) return;
    if (deleted > 0) {
      _preloader.clear();
    }
    setState(() {
      _isBatchRunning = false;
      _batchProgressLabel = null;
      _selectedDMailIds
        ..clear()
        ..addAll(failedIds);
    });

    final message = failedIds.isEmpty
        ? 'Deleted $deleted DMail${deleted == 1 ? '' : 's'}.'
        : 'Deleted $deleted, ${failedIds.length} failed${lastError != null ? ': $lastError' : '.'}';
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _openDMail(DMailItem dmail) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DMailDetailScreen(
          dmail: dmail,
          accountRepository: widget.accountRepository,
          apiClient: widget.apiClient,
          onSearchTagQuery: widget.onSearchTagQuery,
          onOpenPostId: widget.onOpenPostId,
          onOpenUserName: widget.onOpenUserName,
          onMarkedRead: () {
            if (!mounted) return;
            _preloader.clear();
            setState(() {
              _dmails = [
                for (final item in _dmails)
                  if (item.id == dmail.id)
                    item.copyWith(isRead: true)
                  else
                    item,
              ];
            });
          },
          onMarkedUnread: () {
            if (!mounted) return;
            _preloader.clear();
            setState(() {
              _dmails = [
                for (final item in _dmails)
                  if (item.id == dmail.id)
                    item.copyWith(isRead: false)
                  else
                    item,
              ];
            });
          },
          onDeleted: () {
            if (!mounted) return;
            _preloader.clear();
            setState(() {
              _dmails = [
                for (final item in _dmails)
                  if (item.id != dmail.id) item,
              ];
              _selectedDMailIds.remove(dmail.id);
            });
          },
        ),
      ),
    );
  }

  Widget _buildBatchActionBar(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final selectedItems = [
      for (final d in _dmails)
        if (_selectedDMailIds.contains(d.id)) d,
    ];
    final hasUnread = selectedItems.any((d) => !d.isRead);
    final hasRead = selectedItems.any((d) => d.isRead);
    final allSelected =
        _dmails.isNotEmpty &&
        _dmails.every((d) => _selectedDMailIds.contains(d.id));

    return Material(
      key: const ValueKey('dmails_batch_bar'),
      color: colors.surfaceContainerHigh,
      elevation: 3,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: isAmoledDarkTheme(context)
            ? amoledHairlineBorderSide(context)
            : BorderSide(color: colors.outlineVariant.withValues(alpha: 0.5)),
      ),
      clipBehavior: Clip.antiAlias,
      child: _isBatchRunning
          ? Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Text(
                      _batchProgressLabel ?? 'Updating DMails…',
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge,
                    ),
                  ),
                ],
              ),
            )
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                children: [
                  Expanded(
                    child: _DMailBatchActionButton(
                      key: const ValueKey('dmails_batch_mark_read'),
                      icon: Icons.mark_email_read_outlined,
                      label: 'Mark read',
                      tooltip: 'Mark selected read',
                      onPressed: hasUnread ? _batchMarkRead : null,
                    ),
                  ),
                  Expanded(
                    child: _DMailBatchActionButton(
                      key: const ValueKey('dmails_batch_mark_unread'),
                      icon: Icons.mark_email_unread_outlined,
                      label: 'Mark unread',
                      tooltip: 'Mark selected unread',
                      onPressed: hasRead ? _batchMarkUnread : null,
                    ),
                  ),
                  Expanded(
                    child: _DMailBatchActionButton(
                      key: const ValueKey('dmails_batch_select_all'),
                      icon: allSelected
                          ? Icons.deselect_rounded
                          : Icons.select_all_rounded,
                      label: allSelected ? 'Deselect all' : 'Select all',
                      tooltip: allSelected ? 'Deselect all' : 'Select all',
                      onPressed: _dmails.isNotEmpty ? _toggleSelectAll : null,
                    ),
                  ),
                  Expanded(
                    child: _DMailBatchActionButton(
                      key: const ValueKey('dmails_batch_delete'),
                      icon: Icons.delete_outline_rounded,
                      label: 'Delete',
                      tooltip: 'Delete selected',
                      foregroundColor: colors.error,
                      onPressed: selectedItems.isNotEmpty ? _batchDelete : null,
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: true,
      hasTopRow: !_isSelectionMode,
      hasFilterStrip: false,
    );

    return PopScope(
      canPop: !_isSelectionMode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isSelectionMode && !_isBatchRunning) {
          _clearSelection();
        }
      },
      child: Scaffold(
        key: const ValueKey('dmails_screen'),
        appBar: _isSelectionMode
            ? AppBar(
                leading: IconButton(
                  key: const ValueKey('dmails_selection_close'),
                  tooltip: 'Cancel selection',
                  onPressed: _isBatchRunning ? null : _clearSelection,
                  icon: const Icon(Icons.close_rounded),
                ),
                title: Text('${_selectedDMailIds.length} selected'),
              )
            : AppBar(title: const Text('DMails')),
        body: ListingSignInGate(
          accountRepository: widget.accountRepository,
          sectionTitle: 'DMails',
          description: 'Sign in with your e621/e926 account to read and manage your direct messages.',
          onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
          signedInChild: Column(
            children: [
              IgnorePointer(
                ignoring: _isSelectionMode,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 150),
                  opacity: _isSelectionMode ? 0.45 : 1.0,
                  child: ListingTopFilterBar(
                    child: ListingFilterChipStrip<String>(
                      key: const ValueKey('dmails_folder_filter'),
                      options: const [
                        ListingFilterOption(value: 'all', label: 'All'),
                        ListingFilterOption(
                          value: 'received',
                          label: 'Received',
                        ),
                        ListingFilterOption(value: 'sent', label: 'Sent'),
                      ],
                      selectedValue: _folder,
                      onSelected: (next) {
                        if (next == _folder) return;
                        setState(() => _folder = next);
                        _loadPage(1);
                      },
                      onReselected: (_) => scrollToTop(),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: ListingStateBody(
                        isLoading: _isLoading,
                        isEmpty: _dmails.isEmpty,
                        error: _error,
                        emptyLabel: 'No DMails found.',
                        onRetry: () => _loadPage(_page, forceRefresh: true),
                        page: _page,
                        child: RefreshIndicator(
                          onRefresh: () => _loadPage(_page, forceRefresh: true),
                          child: GestureDetector(
                            key: _listGestureKey,
                            onLongPressStart: _handleListLongPressStart,
                            onLongPressMoveUpdate:
                                _handleListLongPressMoveUpdate,
                            onLongPressEnd: (_) => _stopDragSelection(),
                            onLongPressCancel: _stopDragSelection,
                            child: ListView.separated(
                              controller: _scrollController,
                              physics: const AlwaysScrollableScrollPhysics(),
                              padding: EdgeInsets.fromLTRB(
                                12,
                                12,
                                12,
                                bottomClearance,
                              ),
                              itemCount: _dmails.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (context, index) {
                                final dmail = _dmails[index];
                                final isUnread = !dmail.isRead;
                                final isSelected = _selectedDMailIds.contains(
                                  dmail.id,
                                );
                                final fromLabel =
                                    dmail.fromName ??
                                    (dmail.fromId != null
                                        ? 'User #${dmail.fromId}'
                                        : 'Unknown');
                                final toLabel =
                                    dmail.toName ??
                                    (dmail.toId != null
                                        ? 'User #${dmail.toId}'
                                        : 'Unknown');
                                final timestamp = _formatTimestamp(
                                  dmail.createdAt,
                                );

                                return MetaData(
                                  metaData: _DMailHitTarget(
                                    index: index,
                                    dmailId: dmail.id,
                                  ),
                                  behavior: HitTestBehavior.translucent,
                                  child: Card(
                                    key: ValueKey('dmail_card_${dmail.id}'),
                                    elevation: 0,
                                    margin: EdgeInsets.zero,
                                    clipBehavior: Clip.antiAlias,
                                    color: isSelected
                                        ? colors.primaryContainer.withValues(
                                            alpha: 0.55,
                                          )
                                        : isUnread
                                        ? colors.primaryContainer.withValues(
                                            alpha: 0.35,
                                          )
                                        : colors.surfaceContainerLow,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(20),
                                      side: isSelected
                                          ? BorderSide(
                                              color: colors.primary,
                                              width: 1.5,
                                            )
                                          : isAmoledDarkTheme(context)
                                          ? amoledHairlineBorderSide(context)
                                          : BorderSide(
                                              color: colors.outlineVariant
                                                  .withValues(alpha: 0.35),
                                            ),
                                    ),
                                    child: ListTile(
                                      onTap: _isBatchRunning
                                          ? null
                                          : () {
                                              if (_isSelectionMode) {
                                                _toggleDMailSelection(dmail.id);
                                              } else {
                                                _openDMail(dmail);
                                              }
                                            },
                                      leading: SizedBox(
                                        width: 24,
                                        child: Center(
                                          child: _isSelectionMode
                                              ? Container(
                                                  key: ValueKey(
                                                    'dmail_selection_badge_${dmail.id}',
                                                  ),
                                                  width: 20,
                                                  height: 20,
                                                  decoration: BoxDecoration(
                                                    color: isSelected
                                                        ? colors.primary
                                                        : Colors.transparent,
                                                    shape: BoxShape.circle,
                                                    border: Border.all(
                                                      color: isSelected
                                                          ? colors.primary
                                                          : colors.outline,
                                                      width: 1.8,
                                                    ),
                                                  ),
                                                  child: isSelected
                                                      ? Icon(
                                                          Icons.check_rounded,
                                                          size: 14,
                                                          color:
                                                              colors.onPrimary,
                                                        )
                                                      : null,
                                                )
                                              : isUnread
                                              ? Container(
                                                  key: ValueKey(
                                                    'dmail_unread_dot_${dmail.id}',
                                                  ),
                                                  width: 8,
                                                  height: 8,
                                                  decoration: BoxDecoration(
                                                    color: colors.primary,
                                                    shape: BoxShape.circle,
                                                  ),
                                                )
                                              : Icon(
                                                  Icons.mail_outline_rounded,
                                                  size: 16,
                                                  color:
                                                      colors.onSurfaceVariant,
                                                ),
                                        ),
                                      ),
                                      title: Text(
                                        dmail.title.isNotEmpty
                                            ? dmail.title
                                            : '(No subject)',
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.titleMedium
                                            ?.copyWith(
                                              fontWeight: isUnread
                                                  ? FontWeight.w700
                                                  : FontWeight.w500,
                                            ),
                                      ),
                                      subtitle: Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: Text(
                                          [
                                            'From $fromLabel → $toLabel',
                                            ?timestamp,
                                          ].join(' • '),
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: colors.onSurfaceVariant,
                                              ),
                                        ),
                                      ),
                                      trailing: _isSelectionMode
                                          ? (isUnread
                                                ? Container(
                                                    key: ValueKey(
                                                      'dmail_unread_dot_${dmail.id}',
                                                    ),
                                                    width: 8,
                                                    height: 8,
                                                    decoration: BoxDecoration(
                                                      color: colors.primary,
                                                      shape: BoxShape.circle,
                                                    ),
                                                  )
                                                : null)
                                          : const Icon(
                                              Icons.chevron_right_rounded,
                                            ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: ListingBottomSearchDock(
                        searchBarKey: const ValueKey('dmails_search_input'),
                        controller: _searchController,
                        hintText: 'Search DMail titles…',
                        onSubmitted: (_) => _loadPage(1),
                        trailingActions: [
                          IconButton(
                            key: const ValueKey('dmails_mark_all_read_button'),
                            tooltip: 'Mark all read',
                            onPressed: _isMarkingAllRead || _isLoading
                                ? null
                                : _markAllRead,
                            icon: _isMarkingAllRead
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.done_all_rounded),
                          ),
                          IconButton(
                            key: const ValueKey('dmails_refresh_button'),
                            tooltip: 'Refresh',
                            onPressed: _isLoading
                                ? null
                                : () => _loadPage(_page, forceRefresh: true),
                            icon: const Icon(Icons.refresh_rounded),
                          ),
                        ],
                        pager: _isSelectionMode
                            ? null
                            : ListingPagerBar(
                                page: _page,
                                canGoPrevious: _page > 1 && !_isLoading,
                                canGoNext: _hasNextPage && !_isLoading,
                                onPrevious: () => _loadPage(_page - 1),
                                onNext: () => _loadPage(_page + 1),
                                isLoading: _isLoading,
                                onJumpToPage: (target) => _loadPage(target),
                              ),
                        batchBar: _isSelectionMode
                            ? _buildBatchActionBar(context)
                            : null,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DMailHitTarget {
  const _DMailHitTarget({required this.index, required this.dmailId});

  final int index;
  final int dmailId;
}

class _DMailBatchActionButton extends StatelessWidget {
  const _DMailBatchActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onPressed,
    this.foregroundColor,
  });

  final IconData icon;
  final String label;
  final String tooltip;
  final VoidCallback? onPressed;
  final Color? foregroundColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final enabled = onPressed != null;
    final color = enabled
        ? (foregroundColor ?? colors.onSurface)
        : colors.onSurface.withValues(alpha: 0.38);

    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20, color: color),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Native detail reader for a single [DMailItem].
///
/// Automatically marks unread DMails as read via `PUT /dmails/{id}/mark_as_read.json`,
/// renders the message body with [DTextView], and provides a Delete action.
class DMailDetailScreen extends StatefulWidget {
  const DMailDetailScreen({
    super.key,
    required this.dmail,
    required this.accountRepository,
    required this.apiClient,
    this.onSearchTagQuery,
    this.onOpenPostId,
    this.onOpenUserName,
    this.onMarkedRead,
    this.onMarkedUnread,
    this.onDeleted,
  });

  final DMailItem dmail;
  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final void Function(String query)? onSearchTagQuery;
  final void Function(int postId)? onOpenPostId;
  final void Function(String userName)? onOpenUserName;
  final VoidCallback? onMarkedRead;
  final VoidCallback? onMarkedUnread;
  final VoidCallback? onDeleted;

  @override
  State<DMailDetailScreen> createState() => _DMailDetailScreenState();
}

class _DMailDetailScreenState extends State<DMailDetailScreen>
    with AppScrollToTopStateMixin {
  late DMailItem _dmail;
  bool _isDeleting = false;
  bool _isMarkingUnread = false;

  SiteListingsApi get _listingsApi => SiteListingsApi(widget.apiClient);
  CommunityInteractionsApi get _interactionsApi =>
      CommunityInteractionsApi(widget.apiClient);

  @override
  void initState() {
    super.initState();
    _dmail = widget.dmail;
    if (!_dmail.isRead) {
      _markReadIfNeeded();
    }
  }

  Future<void> _markReadIfNeeded() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    try {
      await _listingsApi.markDMailRead(account: account, id: _dmail.id);
      if (!mounted) return;
      setState(() => _dmail = _dmail.copyWith(isRead: true));
      widget.onMarkedRead?.call();
    } catch (_) {
      // Non-fatal: keep message readable even if read-receipt update fails.
    }
  }

  Future<void> _markUnread() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous || _isMarkingUnread) return;
    setState(() => _isMarkingUnread = true);
    try {
      await _interactionsApi.markDmailUnread(
        account: account,
        dmailId: _dmail.id,
      );
      if (!mounted) return;
      setState(() {
        _dmail = _dmail.copyWith(isRead: false);
        _isMarkingUnread = false;
      });
      widget.onMarkedUnread?.call();
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(
          const SnackBar(content: Text('DMail marked as unread.')),
        );
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _isMarkingUnread = false);
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(error.message)));
    } catch (error) {
      if (!mounted) return;
      setState(() => _isMarkingUnread = false);
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  Future<void> _openFilterSheet() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    final savedWords = await showDmailFilterSheet(
      context: context,
      account: account,
      apiClient: widget.apiClient,
      dmailId: _dmail.id,
      senderName: _dmail.fromName,
      interactionsApi: _interactionsApi,
    );
    if (!mounted || savedWords == null) return;
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(
            savedWords.isEmpty
                ? 'DMail filter cleared.'
                : 'DMail filter updated.',
          ),
        ),
      );
  }

  Future<void> _openReplyOnWeb() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null) return;
    final me = account.username?.trim().toLowerCase();
    final from = _dmail.fromName?.trim() ?? '';
    final to = _dmail.toName?.trim() ?? '';
    final replyTo = (from.isNotEmpty && from.toLowerCase() != me) ? from : to;
    final uri = buildWebDmailReplyUrl(
      account,
      toName: replyTo,
      title: _dmail.title,
    );
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched && mounted) {
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(
          SnackBar(content: Text('Could not open ${uri.toString()}')),
        );
    }
  }

  Future<void> _deleteDMail() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous || _isDeleting) return;

    setState(() => _isDeleting = true);
    try {
      await _listingsApi.deleteDMail(account: account, id: _dmail.id);
      if (!mounted) return;
      widget.onDeleted?.call();
      Navigator.of(context).pop(true);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _isDeleting = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error.message)));
    } catch (error) {
      if (!mounted) return;
      setState(() => _isDeleting = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final baseHost =
        widget.accountRepository.activeAccount?.host ?? 'https://e926.net';
    final fromLabel =
        _dmail.fromName ??
        (_dmail.fromId != null ? 'User #${_dmail.fromId}' : 'Unknown');
    final toLabel =
        _dmail.toName ??
        (_dmail.toId != null ? 'User #${_dmail.toId}' : 'Unknown');
    final timestamp = _formatTimestamp(_dmail.createdAt);

    return Scaffold(
      key: const ValueKey('dmail_detail_screen'),
      appBar: AppBar(
        title: const Text('DMail'),
        actions: [
          IconButton(
            key: const ValueKey('dmail_mark_unread_button'),
            tooltip: 'Mark unread',
            onPressed: _isMarkingUnread || _isDeleting ? null : _markUnread,
            icon: _isMarkingUnread
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.mark_email_unread_outlined),
          ),
          IconButton(
            key: const ValueKey('dmail_filter_button'),
            tooltip: 'Mute / Filter',
            onPressed: _isDeleting ? null : _openFilterSheet,
            icon: const Icon(Icons.filter_alt_outlined),
          ),
          IconButton(
            key: const ValueKey('dmail_delete_button'),
            tooltip: 'Delete',
            onPressed: _isDeleting ? null : _deleteDMail,
            icon: _isDeleting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.delete_outline_rounded),
          ),
        ],
      ),
      body: SingleChildScrollView(
        controller: primaryScrollController,
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Card(
              elevation: 0,
              margin: EdgeInsets.zero,
              color: colors.surfaceContainerLow,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _dmail.title.isNotEmpty ? _dmail.title : '(No subject)',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (widget.onOpenUserName != null &&
                            (_dmail.fromName?.trim().isNotEmpty == true ||
                                (_dmail.fromId != null && _dmail.fromId! > 0)))
                          ActionChip(
                            key: const ValueKey('dmail_from_user'),
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                            avatar: const Icon(
                              Icons.person_outline_rounded,
                              size: 16,
                            ),
                            label: Text('From: $fromLabel'),
                            onPressed: () => widget.onOpenUserName!(
                              _dmail.fromName?.trim().isNotEmpty == true
                                  ? _dmail.fromName!.trim()
                                  : '${_dmail.fromId}',
                            ),
                          )
                        else
                          AppStatusPill(
                            label: 'From: $fromLabel',
                            tone: AppStatusTone.secondary,
                          ),
                        if (widget.onOpenUserName != null &&
                            (_dmail.toName?.trim().isNotEmpty == true ||
                                (_dmail.toId != null && _dmail.toId! > 0)))
                          ActionChip(
                            key: const ValueKey('dmail_to_user'),
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                            avatar: const Icon(
                              Icons.person_outline_rounded,
                              size: 16,
                            ),
                            label: Text('To: $toLabel'),
                            onPressed: () => widget.onOpenUserName!(
                              _dmail.toName?.trim().isNotEmpty == true
                                  ? _dmail.toName!.trim()
                                  : '${_dmail.toId}',
                            ),
                          )
                        else
                          AppStatusPill(
                            label: 'To: $toLabel',
                            tone: AppStatusTone.neutral,
                          ),
                        if (timestamp != null)
                          Text(
                            timestamp,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              elevation: 0,
              margin: EdgeInsets.zero,
              color: colors.surfaceContainerLow,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: DTextView(
                  text: _dmail.body,
                  baseHost: baseHost,
                  onOpenTagSearch: widget.onSearchTagQuery,
                  onOpenPostId:
                      widget.onOpenPostId ??
                      (widget.onSearchTagQuery == null
                          ? null
                          : (id) => widget.onSearchTagQuery!('id:$id')),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  key: const ValueKey('dmail_reply_web_button'),
                  onPressed: _openReplyOnWeb,
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  label: const Text('Reply on web'),
                ),
                OutlinedButton.icon(
                  onPressed: _isDeleting ? null : _openFilterSheet,
                  icon: const Icon(Icons.filter_alt_outlined, size: 18),
                  label: const Text('Mute / Filter'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String _accountSignature(AccountRepository repo) {
  final account = repo.activeAccount;
  if (account == null) return 'none';
  return '${account.id}|${account.host}|${account.username ?? ''}|${account.isAnonymous}';
}

String _formatWarningType(String raw) {
  final clean = raw.trim();
  if (clean.isEmpty) return 'Warning';
  final lower = clean.toLowerCase();
  if (lower == 'warning') return 'Warning';
  if (lower == 'record') return 'Record';
  if (lower == 'ban') return 'Ban';
  return 'Warning: $clean';
}

String? _formatTimestamp(DateTime? dt) {
  if (dt == null) return null;
  final local = dt.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}

String? _formatDateOnly(DateTime? dt) {
  if (dt == null) return null;
  final local = dt.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)}';
}
