import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/social/post_comments_api.dart';
import '../widgets/dtext_composer_field.dart';
import '../widgets/dtext_view.dart';
import '../widgets/expressive_ui.dart';

/// Controller allowing [PostViewerScreen] (e.g. via the `C` keyboard shortcut)
/// to expand, scroll into view, and focus the active post's comments section.
class PostCommentsKeyboardController {
  int? _boundPostId;
  VoidCallback? _onExpandAndFocus;

  /// Registers the currently active post's comments section.
  void attach({required int postId, required VoidCallback onExpandAndFocus}) {
    _boundPostId = postId;
    _onExpandAndFocus = onExpandAndFocus;
  }

  /// Unregisters the comments section if it matches [postId] and
  /// [onExpandAndFocus].
  void detach({required int postId, required VoidCallback onExpandAndFocus}) {
    if (_boundPostId == postId &&
        identical(_onExpandAndFocus, onExpandAndFocus)) {
      _boundPostId = null;
      _onExpandAndFocus = null;
    }
  }

  /// Expands the active post's comments and focuses the composer if signed in.
  /// Returns `true` when a matching comments section handled the request.
  bool expandAndFocus({int? postId}) {
    final handler = _onExpandAndFocus;
    if (handler == null) return false;
    if (postId != null && _boundPostId != postId) return false;
    handler();
    return true;
  }
}

/// Inherited scope providing [PostCommentsKeyboardController] to
/// [PostCommentsSection] without requiring intermediate layout panels to thread
/// it explicitly.
class PostCommentsKeyboardScope extends InheritedWidget {
  const PostCommentsKeyboardScope({
    super.key,
    required this.controller,
    required super.child,
  });

  final PostCommentsKeyboardController controller;

  static PostCommentsKeyboardController? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<PostCommentsKeyboardScope>()
        ?.controller;
  }

  @override
  bool updateShouldNotify(PostCommentsKeyboardScope oldWidget) =>
      oldWidget.controller != controller;
}

/// Opens [PostCommentsSection] inside an adaptive Material 3 modal sheet.
Future<void> showPostCommentsSheet(
  BuildContext context, {
  required int postId,
  required SiteAccount? account,
  required E621ApiClient apiClient,
  PostCommentsApi? commentsApi,
  int? initialCommentCount,
  int commentThreshold = -10,
  bool showHiddenComments = false,
  void Function(String username, int? userId)? onOpenUser,
  void Function(int postId)? onOpenPost,
  void Function(int poolId)? onOpenPool,
  void Function(String query)? onOpenTagSearch,
  void Function(String title)? onOpenWiki,
  void Function(int topicId)? onOpenTopic,
  Future<bool> Function(Uri uri)? onOpenUrl,
  void Function(String label, String text)? onCopyText,
  void Function(int count)? onCommentCountChanged,
}) {
  return showAdaptiveModalSheet<void>(
    context: context,
    bottomSheetHeightFactor: 0.88,
    builder: (sheetContext) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: PostCommentsSection(
          postId: postId,
          account: account,
          apiClient: apiClient,
          commentsApi: commentsApi,
          initialCommentCount: initialCommentCount,
          commentThreshold: commentThreshold,
          showHiddenComments: showHiddenComments,
          initiallyExpanded: true,
          scrollable: true,
          onOpenUser: onOpenUser,
          onOpenPost: onOpenPost,
          onOpenPool: onOpenPool,
          onOpenTagSearch: onOpenTagSearch,
          onOpenWiki: onOpenWiki,
          onOpenTopic: onOpenTopic,
          onOpenUrl: onOpenUrl,
          onCopyText: onCopyText,
          onCommentCountChanged: onCommentCountChanged,
        ),
      );
    },
  );
}

/// Interactive in-post comments section designed both to drop directly into
/// `PostDetailsPanel` (`scrollable: false` or `asSliver: true`) and to power
/// [showPostCommentsSheet] (`scrollable: true`).
class PostCommentsSection extends StatefulWidget {
  const PostCommentsSection({
    super.key,
    required this.postId,
    required this.account,
    required this.apiClient,
    this.commentsApi,
    this.initialCommentCount,
    this.commentThreshold = -10,
    this.showHiddenComments = false,
    this.initiallyExpanded = false,
    this.autoLoad = true,
    this.scrollable = false,
    this.asSliver = false,
    this.scrollController,
    this.onOpenUser,
    this.onOpenPost,
    this.onOpenPool,
    this.onOpenTagSearch,
    this.onOpenWiki,
    this.onOpenTopic,
    this.onOpenUrl,
    this.onCopyText,
    this.onCommentCountChanged,
  });

  final int postId;
  final SiteAccount? account;
  final E621ApiClient apiClient;
  final PostCommentsApi? commentsApi;
  final int? initialCommentCount;
  final int commentThreshold;
  final bool showHiddenComments;

  /// Whether the inline comments list starts expanded.
  ///
  /// Defaults to `false` so Post View stays compact above Artist & Tags until
  /// the user taps the header to expand. [showPostCommentsSheet] passes `true`.
  final bool initiallyExpanded;
  final bool autoLoad;
  final bool scrollable;
  final bool asSliver;
  final ScrollController? scrollController;
  final void Function(String username, int? userId)? onOpenUser;
  final void Function(int postId)? onOpenPost;
  final void Function(int poolId)? onOpenPool;
  final void Function(String query)? onOpenTagSearch;
  final void Function(String title)? onOpenWiki;
  final void Function(int topicId)? onOpenTopic;
  final Future<bool> Function(Uri uri)? onOpenUrl;
  final void Function(String label, String text)? onCopyText;
  final void Function(int count)? onCommentCountChanged;

  @override
  State<PostCommentsSection> createState() => _PostCommentsSectionState();
}

enum _CommentMenuAction { quote, copy, edit, hide, collapse }

class _PostCommentsSectionState extends State<PostCommentsSection> {
  static const int _pageSize = 50;

  late PostCommentsApi _api;
  CancelToken? _loadCancelToken;

  List<PostCommentItem> _comments = const [];
  bool _isLoading = false;
  bool _isManualRefresh = false;
  bool _isLoadingMore = false;
  bool _hasLoaded = false;
  bool _hasMore = false;
  int _page = 1;
  String? _error;

  final Set<int> _revealedCommentIds = <int>{};
  final Set<int> _votingCommentIds = <int>{};
  final Set<int> _hidingCommentIds = <int>{};

  // Section expand/collapse state (inline mode defaults to collapsed).
  late bool _isExpanded;

  // New-comment composer state.
  bool _isComposerOpen = false;
  bool _isSubmittingComment = false;
  bool _doNotBumpPost = false;
  final TextEditingController _composerController = TextEditingController();
  final FocusNode _composerFocusNode = FocusNode();
  final GlobalKey _headerScrollKey = GlobalKey();
  final GlobalKey _composerScrollKey = GlobalKey();
  PostCommentsKeyboardController? _boundKeyboardController;
  int? _boundKeyboardPostId;

  // Inline edit state for the signed-in user's own comment.
  int? _editingCommentId;
  bool _isSavingEdit = false;
  final TextEditingController _editController = TextEditingController();

  List<PostCommentItem> get _visibleComments {
    if (widget.showHiddenComments) return _comments;
    return _comments.where((c) => !c.isHidden).toList(growable: false);
  }

  int get _displayedCount =>
      _hasLoaded ? _visibleComments.length : (widget.initialCommentCount ?? 0);

  @override
  void initState() {
    super.initState();
    _isExpanded = widget.scrollable || widget.initiallyExpanded;
    _api = widget.commentsApi ?? PostCommentsApi(widget.apiClient);
    final account = widget.account;
    final cached = account != null
        ? PostCommentsCache.instance.get(account, widget.postId)
        : null;
    if (cached != null) {
      _comments = cached;
      _hasLoaded = true;
      _hasMore = cached.length >= _pageSize;
      _page = 1;
    } else if (widget.autoLoad) {
      _loadComments(reset: true);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncKeyboardControllerBinding();
  }

  void _syncKeyboardControllerBinding() {
    final target = PostCommentsKeyboardScope.maybeOf(context);
    if (_boundKeyboardController != null &&
        (!identical(_boundKeyboardController, target) ||
            _boundKeyboardPostId != widget.postId)) {
      _boundKeyboardController!.detach(
        postId: _boundKeyboardPostId ?? widget.postId,
        onExpandAndFocus: _expandAndFocusFromKeyboard,
      );
      _boundKeyboardController = null;
      _boundKeyboardPostId = null;
    }
    if (target != null) {
      _boundKeyboardController = target;
      _boundKeyboardPostId = widget.postId;
      target.attach(
        postId: widget.postId,
        onExpandAndFocus: _expandAndFocusFromKeyboard,
      );
    }
  }

  void _expandAndFocusFromKeyboard() {
    if (!mounted) return;
    final account = widget.account;
    final canCompose = account != null && !account.isAnonymous;
    setState(() {
      _isExpanded = true;
      if (canCompose) {
        _isComposerOpen = true;
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final targetContext =
          _composerScrollKey.currentContext ?? _headerScrollKey.currentContext;
      if (targetContext != null) {
        final verticalScrollable = Scrollable.maybeOf(
          targetContext,
          axis: Axis.vertical,
        );
        final renderObject = targetContext.findRenderObject();
        if (verticalScrollable != null && renderObject != null) {
          unawaited(
            verticalScrollable.position.ensureVisible(
              renderObject,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: 0.15,
            ),
          );
        }
      }
      if (canCompose) {
        _composerFocusNode.requestFocus();
      }
    });
  }

  @override
  void didUpdateWidget(covariant PostCommentsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.postId != widget.postId) {
      _syncKeyboardControllerBinding();
    }
    if (oldWidget.apiClient != widget.apiClient ||
        oldWidget.commentsApi != widget.commentsApi) {
      _api = widget.commentsApi ?? PostCommentsApi(widget.apiClient);
    }
    final accountChanged =
        oldWidget.account?.id != widget.account?.id ||
        oldWidget.account?.host != widget.account?.host ||
        oldWidget.account?.username != widget.account?.username;
    if (oldWidget.postId != widget.postId || accountChanged) {
      _revealedCommentIds.clear();
      _editingCommentId = null;
      _editController.clear();
      if (oldWidget.postId != widget.postId) {
        _isExpanded = widget.scrollable || widget.initiallyExpanded;
        _isComposerOpen = false;
        _doNotBumpPost = false;
        _composerController.clear();
      }
      final account = widget.account;
      final cached = account != null
          ? PostCommentsCache.instance.get(account, widget.postId)
          : null;
      if (cached != null) {
        _loadCancelToken?.cancel('CacheHit');
        setState(() {
          _comments = cached;
          _page = 1;
          _hasLoaded = true;
          _hasMore = cached.length >= _pageSize;
          _isLoading = false;
          _isManualRefresh = false;
          _isLoadingMore = false;
          _error = null;
        });
      } else if (widget.autoLoad) {
        _loadComments(reset: true);
      } else {
        _loadCancelToken?.cancel('Inactive');
        setState(() {
          _comments = const [];
          _page = 1;
          _hasLoaded = false;
          _hasMore = false;
          _isLoading = false;
          _isManualRefresh = false;
          _isLoadingMore = false;
          _error = null;
        });
      }
    } else if (!oldWidget.autoLoad && widget.autoLoad) {
      if (!_hasLoaded && !_isLoading) {
        final account = widget.account;
        final cached = account != null
            ? PostCommentsCache.instance.get(account, widget.postId)
            : null;
        if (cached != null) {
          setState(() {
            _comments = cached;
            _page = 1;
            _hasLoaded = true;
            _hasMore = cached.length >= _pageSize;
            _isLoading = false;
            _isManualRefresh = false;
            _isLoadingMore = false;
            _error = null;
          });
        } else {
          _loadComments(reset: true);
        }
      }
    } else if (oldWidget.autoLoad && !widget.autoLoad && _isLoading) {
      _loadCancelToken?.cancel('Inactive');
      setState(() {
        _isLoading = false;
        _isManualRefresh = false;
      });
    }
  }

  void _syncCache() {
    final account = widget.account;
    if (account != null && _hasLoaded) {
      PostCommentsCache.instance.put(account, widget.postId, _comments);
    }
  }

  @override
  void dispose() {
    if (_boundKeyboardController != null) {
      _boundKeyboardController!.detach(
        postId: _boundKeyboardPostId ?? widget.postId,
        onExpandAndFocus: _expandAndFocusFromKeyboard,
      );
      _boundKeyboardController = null;
      _boundKeyboardPostId = null;
    }
    _loadCancelToken?.cancel('Disposed');
    _composerController.dispose();
    _composerFocusNode.dispose();
    _editController.dispose();
    super.dispose();
  }

  Future<void> _loadComments({
    required bool reset,
    bool isManualRefresh = false,
  }) async {
    final account = widget.account;
    if (account == null) {
      if (!mounted) return;
      setState(() {
        _comments = const [];
        _isLoading = false;
        _isManualRefresh = false;
        _isLoadingMore = false;
        _hasLoaded = true;
        _hasMore = false;
        _error = null;
      });
      return;
    }

    if (!reset && (_isLoading || _isLoadingMore || !_hasMore)) return;

    _loadCancelToken?.cancel('Reload');
    final token = CancelToken();
    _loadCancelToken = token;

    final nextPage = reset ? 1 : _page + 1;
    setState(() {
      if (reset) {
        _isLoading = true;
        _isManualRefresh = isManualRefresh;
        _error = null;
      } else {
        _isLoadingMore = true;
      }
    });

    try {
      final fetched = await _api.fetchPostComments(
        account: account,
        postId: widget.postId,
        page: nextPage,
        limit: _pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        if (reset) {
          _comments = fetched;
        } else {
          final existingIds = _comments.map((c) => c.id).toSet();
          _comments = [
            ..._comments,
            ...fetched.where((c) => !existingIds.contains(c.id)),
          ];
        }
        _page = nextPage;
        _hasLoaded = true;
        _hasMore = fetched.length >= _pageSize;
        _isLoading = false;
        _isManualRefresh = false;
        _isLoadingMore = false;
        _error = null;
      });
      _syncCache();
      widget.onCommentCountChanged?.call(_visibleComments.length);
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled || error.isCancelled) return;
      setState(() {
        if (reset) {
          _error = error.message;
        }
        _isLoading = false;
        _isManualRefresh = false;
        _isLoadingMore = false;
      });
      if (!reset) {
        _showMessage(error.message);
      }
    } catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        if (reset) {
          _error = '$error';
        }
        _isLoading = false;
        _isManualRefresh = false;
        _isLoadingMore = false;
      });
      if (!reset) {
        _showMessage('$error');
      }
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _openComposer({bool requestFocus = true}) {
    final account = widget.account;
    if (account == null || account.isAnonymous) {
      _showMessage('Sign in to post a comment.');
      return;
    }
    setState(() {
      _isExpanded = true;
      _isComposerOpen = true;
    });
    if (requestFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _composerFocusNode.requestFocus();
      });
    }
  }

  void _quoteComment(PostCommentItem comment) {
    final account = widget.account;
    if (account == null || account.isAnonymous) {
      _showMessage('Sign in to reply or quote comments.');
      return;
    }
    final quoteBlock = comment.toQuoteDText();
    final existing = _composerController.text.trimRight();
    final nextText = existing.isEmpty
        ? '$quoteBlock\n'
        : '$existing\n\n$quoteBlock\n';
    _composerController.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextText.length),
    );
    setState(() {
      _isExpanded = true;
      _isComposerOpen = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _composerFocusNode.requestFocus();
    });
  }

  Future<void> _copyComment(PostCommentItem comment) async {
    if (widget.onCopyText != null) {
      widget.onCopyText!('Comment', comment.body);
      return;
    }
    await Clipboard.setData(ClipboardData(text: comment.body));
    _showMessage('Comment copied to clipboard.');
  }

  Future<void> _submitNewComment() async {
    final account = widget.account;
    if (account == null || account.isAnonymous) {
      _showMessage('Sign in to post a comment.');
      return;
    }
    final rawBody = _composerController.text.trim();
    if (rawBody.isEmpty || _isSubmittingComment) return;
    final body = resolveDTextForSubmit(rawBody).dtext.trim();
    if (body.isEmpty) return;

    setState(() => _isSubmittingComment = true);
    try {
      final created = await _api.createComment(
        account: account,
        postId: widget.postId,
        body: body,
        doNotBumpPost: _doNotBumpPost,
      );
      if (!mounted) return;
      final isDescending =
          _comments.length >= 2 && _comments.first.id > _comments.last.id;
      setState(() {
        _comments = isDescending
            ? [created, ..._comments]
            : [..._comments, created];
        _hasLoaded = true;
        _isSubmittingComment = false;
        _isComposerOpen = false;
        _doNotBumpPost = false;
        _composerController.clear();
      });
      _syncCache();
      widget.onCommentCountChanged?.call(_visibleComments.length);
      _showMessage('Comment posted.');
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _isSubmittingComment = false);
      _showMessage(error.message);
    } catch (error) {
      if (!mounted) return;
      setState(() => _isSubmittingComment = false);
      _showMessage('Could not post comment: $error');
    }
  }

  void _startEditingComment(PostCommentItem comment) {
    _editController.value = TextEditingValue(
      text: comment.body,
      selection: TextSelection.collapsed(offset: comment.body.length),
    );
    setState(() {
      _editingCommentId = comment.id;
      _isSavingEdit = false;
    });
  }

  Future<void> _saveCommentEdit(PostCommentItem comment) async {
    final account = widget.account;
    if (account == null || account.isAnonymous) {
      _showMessage('Sign in to edit your comment.');
      return;
    }
    final rawBody = _editController.text.trim();
    if (rawBody.isEmpty || _isSavingEdit) return;
    final updatedBody = resolveDTextForSubmit(rawBody).dtext.trim();
    if (updatedBody.isEmpty) return;

    setState(() => _isSavingEdit = true);
    try {
      final serverComment = await _api.updateComment(
        account: account,
        commentId: comment.id,
        body: updatedBody,
      );
      if (!mounted) return;
      final replacement =
          serverComment ??
          comment.copyWith(
            body: updatedBody,
            updatedAt: DateTime.now().toUtc(),
          );
      setState(() {
        _comments = [
          for (final item in _comments)
            if (item.id == comment.id) replacement else item,
        ];
        _editingCommentId = null;
        _isSavingEdit = false;
        _editController.clear();
      });
      _syncCache();
      _showMessage('Comment updated.');
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _isSavingEdit = false);
      _showMessage(error.message);
    } catch (error) {
      if (!mounted) return;
      setState(() => _isSavingEdit = false);
      _showMessage('Could not update comment: $error');
    }
  }

  Future<void> _confirmAndHideComment(PostCommentItem comment) async {
    final account = widget.account;
    if (account == null || account.isAnonymous) {
      _showMessage('Sign in to hide this comment.');
      return;
    }
    final confirmed = await confirmExpressiveActionDialog(
      context: context,
      title: 'Hide comment?',
      message: 'Your comment will be hidden from public view on this post.',
      confirmLabel: 'Hide',
      icon: Icons.visibility_off_rounded,
      isDestructive: true,
      confirmKey: const ValueKey('confirm_hide_comment_button'),
    );
    if (!confirmed || !mounted) return;

    setState(() => _hidingCommentIds.add(comment.id));
    try {
      final updated = await _api.hideComment(
        account: account,
        commentId: comment.id,
      );
      if (!mounted) return;
      final hiddenComment = (updated ?? comment).copyWith(isHidden: true);
      setState(() {
        _hidingCommentIds.remove(comment.id);
        if (_editingCommentId == comment.id) {
          _editingCommentId = null;
          _editController.clear();
        }
        _comments = [
          for (final item in _comments)
            if (item.id == comment.id) hiddenComment else item,
        ];
      });
      _syncCache();
      widget.onCommentCountChanged?.call(_visibleComments.length);
      _showMessage('Comment hidden.');
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _hidingCommentIds.remove(comment.id));
      _showMessage(error.message);
    } catch (error) {
      if (!mounted) return;
      setState(() => _hidingCommentIds.remove(comment.id));
      _showMessage('Could not hide comment: $error');
    }
  }

  Future<void> _voteComment(PostCommentItem comment, int direction) async {
    final account = widget.account;
    if (account == null || account.isAnonymous) {
      _showMessage('Sign in to vote on comments.');
      return;
    }
    if (_votingCommentIds.contains(comment.id)) return;

    final previousScore = comment.score;
    final previousVote = comment.userVote;

    // Optimistic score & vote state update.
    final int? optimisticVote;
    final int delta;
    if (previousVote == direction) {
      optimisticVote = null;
      delta = -direction;
    } else if (previousVote == null) {
      optimisticVote = direction;
      delta = direction;
    } else {
      optimisticVote = direction;
      delta = direction * 2;
    }

    setState(() {
      _votingCommentIds.add(comment.id);
      _comments = [
        for (final item in _comments)
          if (item.id == comment.id)
            item.copyWith(
              score: previousScore + delta,
              userVote: optimisticVote,
              clearUserVote: optimisticVote == null,
            )
          else
            item,
      ];
    });

    try {
      final result = await _api.voteComment(
        account: account,
        commentId: comment.id,
        score: direction,
      );
      if (!mounted) return;
      final normalized = result.normalizedUserVote;
      setState(() {
        _votingCommentIds.remove(comment.id);
        _comments = [
          for (final item in _comments)
            if (item.id == comment.id)
              item.copyWith(
                score: result.score,
                userVote: normalized,
                clearUserVote: normalized == null,
              )
            else
              item,
        ];
      });
      _syncCache();
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _votingCommentIds.remove(comment.id);
        _comments = [
          for (final item in _comments)
            if (item.id == comment.id)
              item.copyWith(
                score: previousScore,
                userVote: previousVote,
                clearUserVote: previousVote == null,
              )
            else
              item,
        ];
      });
      _showMessage(error.message);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _votingCommentIds.remove(comment.id);
        _comments = [
          for (final item in _comments)
            if (item.id == comment.id)
              item.copyWith(
                score: previousScore,
                userVote: previousVote,
                clearUserVote: previousVote == null,
              )
            else
              item,
        ];
      });
      _showMessage('Could not save vote: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final visible = _visibleComments;

    final isCompactEmpty =
        !widget.scrollable &&
        _hasLoaded &&
        _error == null &&
        visible.isEmpty;

    final showExpandedBody = widget.scrollable || (!isCompactEmpty && _isExpanded);
    final composer =
        (_isComposerOpen && (widget.scrollable || isCompactEmpty || _isExpanded))
        ? _buildComposer(theme, colors)
        : null;

    if (widget.asSliver) {
      final headerBlock = KeyedSubtree(
        key: _headerScrollKey,
        child: Column(
          key: const ValueKey('post_comments_section'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (isCompactEmpty)
              _buildCompactEmptyCard(theme, colors)
            else
              _buildCollapsibleHeaderCard(theme, colors),
            if (composer != null) ...[
              const SizedBox(height: 8),
              KeyedSubtree(key: _composerScrollKey, child: composer),
            ],
          ],
        ),
      );

      final slivers = <Widget>[SliverToBoxAdapter(child: headerBlock)];
      if (showExpandedBody) {
        if (_isLoading && !_hasLoaded) {
          slivers.add(
            const SliverPadding(
              padding: EdgeInsets.symmetric(vertical: 16),
              sliver: SliverToBoxAdapter(
                child: Center(
                  key: ValueKey('post_comments_loading'),
                  child: CircularProgressIndicator(),
                ),
              ),
            ),
          );
        } else if (_error != null && visible.isEmpty) {
          slivers.add(
            SliverPadding(
              padding: const EdgeInsets.only(top: 12),
              sliver: SliverToBoxAdapter(
                child: _buildErrorCard(theme, colors),
              ),
            ),
          );
        } else if (visible.isEmpty) {
          slivers.add(
            SliverPadding(
              padding: const EdgeInsets.only(top: 12),
              sliver: SliverToBoxAdapter(
                child: _buildEmptyState(theme, colors),
              ),
            ),
          );
        } else {
          final itemCount = visible.length + (_hasMore ? 1 : 0);
          slivers.add(
            SliverPadding(
              padding: const EdgeInsets.only(top: 12),
              sliver: SliverList.builder(
                itemCount: itemCount,
                itemBuilder: (context, index) {
                  if (index >= visible.length) {
                    return Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: _buildLoadMoreButton(),
                    );
                  }
                  return Padding(
                    padding: EdgeInsets.only(top: index == 0 ? 0 : 8),
                    child: _buildCommentItem(theme, colors, visible[index]),
                  );
                },
              ),
            ),
          );
        }
      }
      return SliverMainAxisGroup(slivers: slivers);
    }

    if (widget.scrollable) {
      final header = _buildStaticHeader(theme, colors, compactEmpty: false);
      final Widget listChild;
      if (_isLoading && !_hasLoaded) {
        listChild = ListView(
          controller: widget.scrollController,
          padding: const EdgeInsets.only(bottom: 16),
          children: const [
            Padding(
              key: ValueKey('post_comments_loading'),
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: CircularProgressIndicator()),
            ),
          ],
        );
      } else if (_error != null && visible.isEmpty) {
        listChild = ListView(
          controller: widget.scrollController,
          padding: const EdgeInsets.only(bottom: 16),
          children: [_buildErrorCard(theme, colors)],
        );
      } else if (visible.isEmpty) {
        listChild = ListView(
          controller: widget.scrollController,
          padding: const EdgeInsets.only(bottom: 16),
          children: [_buildEmptyState(theme, colors)],
        );
      } else {
        final itemCount = visible.length + (_hasMore ? 1 : 0);
        listChild = ListView.builder(
          controller: widget.scrollController,
          padding: const EdgeInsets.only(bottom: 16),
          addAutomaticKeepAlives: false,
          itemCount: itemCount,
          itemBuilder: (context, index) {
            if (index >= visible.length) {
              return Padding(
                padding: const EdgeInsets.only(top: 12),
                child: _buildLoadMoreButton(),
              );
            }
            return Padding(
              padding: EdgeInsets.only(top: index == 0 ? 0 : 8),
              child: _buildCommentItem(theme, colors, visible[index]),
            );
          },
        );
      }
      return Column(
        key: const ValueKey('post_comments_section'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          if (composer != null) ...[
            const SizedBox(height: 12),
            composer,
          ],
          const SizedBox(height: 12),
          Expanded(child: listChild),
        ],
      );
    }

    final bodyItems = showExpandedBody
        ? _buildBodyWidgets(theme, colors, visible)
        : const <Widget>[];

    return KeyedSubtree(
      key: _headerScrollKey,
      child: Column(
        key: const ValueKey('post_comments_section'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (isCompactEmpty)
            _buildCompactEmptyCard(theme, colors)
          else
            _buildCollapsibleHeaderCard(theme, colors),
          if (composer != null) ...[
            const SizedBox(height: 8),
            KeyedSubtree(key: _composerScrollKey, child: composer),
          ],
          if (bodyItems.isNotEmpty) ...[
            const SizedBox(height: 12),
            ...bodyItems,
          ],
        ],
      ),
    );
  }

  Widget _buildCompactEmptyCard(ThemeData theme, ColorScheme colors) {
    return Card(
      key: const ValueKey('post_comments_empty_state'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: amoledHairlineBorderSide(context),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
        child: _buildStaticHeader(theme, colors, compactEmpty: true),
      ),
    );
  }

  void _toggleExpanded() {
    setState(() => _isExpanded = !_isExpanded);
  }

  Widget _buildCollapsibleHeaderCard(ThemeData theme, ColorScheme colors) {
    final title = 'Comments ($_displayedCount)';
    final isComposerVisible = _isComposerOpen && _isExpanded;
    return Card(
      key: const ValueKey('post_comments_header_card'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: amoledHairlineBorderSide(context),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              button: true,
              expanded: _isExpanded,
              label: _isExpanded ? 'Collapse $title' : 'Expand $title',
              child: InkWell(
                key: const ValueKey('post_comments_toggle_header'),
                onTap: _toggleExpanded,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        title,
                        key: const ValueKey('post_comments_header_title'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildHeaderWriteCommentButton(
                  colors,
                  isComposerVisible: isComposerVisible,
                ),
                _buildRefreshButton(colors),
                _buildExpandToggleButton(colors),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeaderWriteCommentButton(
    ColorScheme colors, {
    required bool isComposerVisible,
  }) {
    final style = IconButton.styleFrom(
      minimumSize: const Size.square(44),
      fixedSize: const Size.square(44),
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      foregroundColor: isComposerVisible ? null : colors.onSurfaceVariant,
    );
    void handlePressed() {
      if (isComposerVisible) {
        setState(() => _isComposerOpen = false);
      } else {
        _openComposer();
      }
    }

    if (isComposerVisible) {
      return IconButton.filledTonal(
        key: const ValueKey('post_comments_write_button'),
        tooltip: 'Close comment composer',
        style: style,
        onPressed: handlePressed,
        icon: const Icon(Icons.close_rounded, size: 20),
      );
    }
    return IconButton(
      key: const ValueKey('post_comments_write_button'),
      tooltip: 'Add comment',
      style: style,
      onPressed: handlePressed,
      icon: const Icon(Icons.add_comment_outlined, size: 20),
    );
  }

  Widget _buildRefreshButton(ColorScheme colors) {
    final showLoadingIndicator = _isLoading && _isManualRefresh;
    return IconButton(
      key: const ValueKey('post_comments_refresh_button'),
      tooltip: 'Refresh comments',
      style: IconButton.styleFrom(
        minimumSize: const Size.square(44),
        fixedSize: const Size.square(44),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        foregroundColor: colors.onSurfaceVariant,
      ),
      onPressed: _isLoading
          ? null
          : () => _loadComments(reset: true, isManualRefresh: true),
      icon: showLoadingIndicator
          ? const SizedBox(
              key: ValueKey('post_comments_refresh_loading'),
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.refresh_rounded, size: 20),
    );
  }

  Widget _buildExpandToggleButton(ColorScheme colors) {
    return IconButton(
      key: const ValueKey('post_comments_expand_button'),
      tooltip: _isExpanded ? 'Collapse comments' : 'Expand comments',
      style: IconButton.styleFrom(
        minimumSize: const Size.square(44),
        fixedSize: const Size.square(44),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        foregroundColor: colors.onSurfaceVariant,
      ),
      onPressed: _toggleExpanded,
      icon: Icon(
        _isExpanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
        key: const ValueKey('post_comments_expand_icon'),
        size: 24,
      ),
    );
  }

  Widget _buildWriteCommentButton() {
    return FilledButton.tonalIcon(
      key: const ValueKey('post_comments_write_button'),
      onPressed: () {
        if (_isComposerOpen) {
          setState(() => _isComposerOpen = false);
        } else {
          _openComposer();
        }
      },
      icon: Icon(
        _isComposerOpen ? Icons.close_rounded : Icons.edit_note_rounded,
        size: 18,
      ),
      label: Text(
        _isComposerOpen ? 'Close' : 'Comment',
        softWrap: false,
      ),
    );
  }

  Widget _buildStaticHeader(
    ThemeData theme,
    ColorScheme colors, {
    bool compactEmpty = false,
  }) {
    final titleWidget = Text(
      compactEmpty ? 'No comments' : 'Comments ($_displayedCount)',
      key: const ValueKey('post_comments_header_title'),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: compactEmpty
          ? theme.textTheme.titleSmall?.copyWith(
              color: colors.onSurfaceVariant,
            )
          : theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final textScale =
            (MediaQuery.textScalerOf(context).scale(14.0) / 14.0)
                .clamp(1.0, 2.0);
        if (constraints.maxWidth < 290.0 * textScale) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: titleWidget,
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 4,
                  runSpacing: 8,
                  children: [
                    _buildRefreshButton(colors),
                    _buildWriteCommentButton(),
                  ],
                ),
              ),
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: titleWidget),
            const SizedBox(width: 8),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildRefreshButton(colors),
                const SizedBox(width: 4),
                _buildWriteCommentButton(),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _buildComposer(ThemeData theme, ColorScheme colors) {
    final canSubmit =
        !_isSubmittingComment && _composerController.text.trim().isNotEmpty;
    return Card(
      key: const ValueKey('post_comment_composer_card'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _DTextToolbar(
              controller: _composerController,
              keyPrefix: 'composer',
              onApplied: () => setState(() {}),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('comment_composer_input'),
              controller: _composerController,
              focusNode: _composerFocusNode,
              enabled: !_isSubmittingComment,
              minLines: 3,
              maxLines: 6,
              keyboardType: TextInputType.multiline,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                hintText: 'Write a comment using DText…',
                border: OutlineInputBorder(),
              ),
            ),
            MarkdownDTextHelper(
              key: const ValueKey('comment_composer_markdown_helper'),
              controller: _composerController,
              enabled: !_isSubmittingComment,
              padding: const EdgeInsets.only(top: 8),
              onConvertedToDText: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: _isSubmittingComment
                        ? null
                        : () => setState(
                            () => _doNotBumpPost = !_doNotBumpPost,
                          ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Switch(
                            key: const ValueKey('comment_do_not_bump_switch'),
                            value: _doNotBumpPost,
                            onChanged: _isSubmittingComment
                                ? null
                                : (value) =>
                                      setState(() => _doNotBumpPost = value),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              'Do not bump post',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                TextButton(
                  key: const ValueKey('comment_composer_cancel_button'),
                  onPressed: _isSubmittingComment
                      ? null
                      : () => setState(() => _isComposerOpen = false),
                  child: const Text('Cancel'),
                ),
                FilledButton.icon(
                  key: const ValueKey('comment_composer_submit_button'),
                  onPressed: canSubmit ? _submitNewComment : null,
                  icon: _isSubmittingComment
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.send_rounded, size: 16),
                  label: const Text('Post comment'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorCard(ThemeData theme, ColorScheme colors) {
    return Card(
      key: const ValueKey('post_comments_error_card'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.errorContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: amoledHairlineBorderSide(context),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Could not load comments',
              style: theme.textTheme.titleSmall?.copyWith(
                color: colors.onErrorContainer,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              _error!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onErrorContainer,
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              key: const ValueKey('post_comments_retry_button'),
              onPressed: () => _loadComments(reset: true),
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(ThemeData theme, ColorScheme colors) {
    return Padding(
      key: const ValueKey('post_comments_empty_state'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(
        'No comments yet',
        style: theme.textTheme.bodySmall?.copyWith(
          color: colors.onSurfaceVariant,
        ),
        textAlign: TextAlign.center,
      ),
    );
  }

  Widget _buildLoadMoreButton() {
    return Center(
      child: OutlinedButton.icon(
        key: const ValueKey('post_comments_load_more_button'),
        onPressed: _isLoadingMore ? null : () => _loadComments(reset: false),
        icon: _isLoadingMore
            ? const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.expand_more_rounded, size: 18),
        label: Text(_isLoadingMore ? 'Loading…' : 'Load more comments'),
      ),
    );
  }

  List<Widget> _buildBodyWidgets(
    ThemeData theme,
    ColorScheme colors,
    List<PostCommentItem> visible,
  ) {
    if (_isLoading && !_hasLoaded) {
      if (!widget.scrollable) {
        return const <Widget>[];
      }
      return [
        const Padding(
          key: ValueKey('post_comments_loading'),
          padding: EdgeInsets.symmetric(vertical: 24),
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    }

    if (_error != null && visible.isEmpty) {
      return [_buildErrorCard(theme, colors)];
    }

    if (visible.isEmpty) {
      return [_buildEmptyState(theme, colors)];
    }

    final widgets = <Widget>[];
    for (var i = 0; i < visible.length; i++) {
      if (i > 0) widgets.add(const SizedBox(height: 8));
      widgets.add(_buildCommentItem(theme, colors, visible[i]));
    }

    if (_hasMore) {
      widgets.add(const SizedBox(height: 12));
      widgets.add(_buildLoadMoreButton());
    }

    return widgets;
  }

  Widget _buildCommentItem(
    ThemeData theme,
    ColorScheme colors,
    PostCommentItem comment,
  ) {
    final isBelowThreshold = comment.score < widget.commentThreshold;
    final isRevealed = _revealedCommentIds.contains(comment.id);

    if (isBelowThreshold && !isRevealed) {
      return _CollapsedLowScoreBar(
        key: ValueKey('collapsed_comment_${comment.id}'),
        score: comment.score,
        onTap: () => setState(() => _revealedCommentIds.add(comment.id)),
      );
    }

    final isOwn = comment.isOwnedBy(widget.account);
    final isEditing = _editingCommentId == comment.id;
    final isVoting = _votingCommentIds.contains(comment.id);
    final isHiding = _hidingCommentIds.contains(comment.id);
    final relativeTime = _formatRelativeTime(comment.createdAt);

    return Card(
      key: ValueKey('post_comment_card_${comment.id}'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: comment.isSticky
          ? colors.secondaryContainer.withValues(alpha: 0.42)
          : colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: amoledHairlineBorderSide(context),
      ),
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
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      InkWell(
                        key: ValueKey('comment_author_${comment.id}'),
                        borderRadius: BorderRadius.circular(8),
                        onTap: widget.onOpenUser == null
                            ? null
                            : () => widget.onOpenUser!(
                                comment.displayAuthor,
                                comment.creatorId,
                              ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Text(
                            comment.displayAuthor,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: widget.onOpenUser != null
                                  ? colors.primary
                                  : colors.onSurface,
                            ),
                          ),
                        ),
                      ),
                      if (relativeTime != null)
                        Text(
                          comment.isEdited
                              ? '$relativeTime · edited'
                              : relativeTime,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      if (isOwn)
                        AppStatusPill(
                          label: 'You',
                          tone: AppStatusTone.primary,
                        ),
                      if (comment.isSticky)
                        AppStatusPill(
                          key: ValueKey('comment_sticky_badge_${comment.id}'),
                          label: 'Sticky',
                          icon: Icons.push_pin_rounded,
                          tone: AppStatusTone.secondary,
                        ),
                      if (comment.hasWarning)
                        AppStatusPill(
                          key: ValueKey('comment_warning_badge_${comment.id}'),
                          label: _formatWarningLabel(comment.warningType!),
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
                ),
                PopupMenuButton<_CommentMenuAction>(
                  key: ValueKey('comment_menu_${comment.id}'),
                  tooltip: 'Comment actions',
                  enabled: !isHiding,
                  iconSize: 20,
                  onSelected: (action) {
                    switch (action) {
                      case _CommentMenuAction.quote:
                        _quoteComment(comment);
                      case _CommentMenuAction.copy:
                        _copyComment(comment);
                      case _CommentMenuAction.edit:
                        _startEditingComment(comment);
                      case _CommentMenuAction.hide:
                        _confirmAndHideComment(comment);
                      case _CommentMenuAction.collapse:
                        setState(() => _revealedCommentIds.remove(comment.id));
                    }
                  },
                  itemBuilder: (context) => [
                    PopupMenuItem<_CommentMenuAction>(
                      key: ValueKey('comment_action_quote_${comment.id}'),
                      value: _CommentMenuAction.quote,
                      child: const Row(
                        children: [
                          Icon(Icons.format_quote_rounded, size: 18),
                          SizedBox(width: 12),
                          Text('Quote'),
                        ],
                      ),
                    ),
                    PopupMenuItem<_CommentMenuAction>(
                      key: ValueKey('comment_action_copy_${comment.id}'),
                      value: _CommentMenuAction.copy,
                      child: const Row(
                        children: [
                          Icon(Icons.copy_rounded, size: 18),
                          SizedBox(width: 12),
                          Text('Copy'),
                        ],
                      ),
                    ),
                    if (isBelowThreshold)
                      const PopupMenuItem<_CommentMenuAction>(
                        value: _CommentMenuAction.collapse,
                        child: Row(
                          children: [
                            Icon(Icons.visibility_off_outlined, size: 18),
                            SizedBox(width: 12),
                            Text('Collapse'),
                          ],
                        ),
                      ),
                    if (isOwn) ...[
                      PopupMenuItem<_CommentMenuAction>(
                        key: ValueKey('comment_action_edit_${comment.id}'),
                        value: _CommentMenuAction.edit,
                        child: const Row(
                          children: [
                            Icon(Icons.edit_rounded, size: 18),
                            SizedBox(width: 12),
                            Text('Edit'),
                          ],
                        ),
                      ),
                      PopupMenuItem<_CommentMenuAction>(
                        key: ValueKey('comment_action_hide_${comment.id}'),
                        value: _CommentMenuAction.hide,
                        child: Row(
                          children: [
                            Icon(
                              Icons.visibility_off_rounded,
                              size: 18,
                              color: colors.error,
                            ),
                            const SizedBox(width: 12),
                            Text(
                              'Hide',
                              style: TextStyle(color: colors.error),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (isEditing)
              _buildInlineEditor(theme, colors, comment)
            else
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: DTextView(
                  text: comment.body,
                  baseHost: widget.account?.host ?? 'https://e926.net',
                  textStyle: theme.textTheme.bodyMedium,
                  onOpenUrl: widget.onOpenUrl,
                  onOpenPostId: widget.onOpenPost,
                  onOpenPoolId: widget.onOpenPool,
                  onOpenTagSearch: widget.onOpenTagSearch,
                  onOpenWiki: widget.onOpenWiki,
                  onOpenTopicId: widget.onOpenTopic,
                ),
              ),
            const SizedBox(height: 12),
            Row(
              children: [
                _CommentVotePill(
                  commentId: comment.id,
                  score: comment.score,
                  userVote: comment.userVote,
                  isBusy: isVoting,
                  onUpvote: () => _voteComment(comment, 1),
                  onDownvote: () => _voteComment(comment, -1),
                ),
                const Spacer(),
                if (isHiding)
                  const Padding(
                    padding: EdgeInsets.only(right: 8),
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInlineEditor(
    ThemeData theme,
    ColorScheme colors,
    PostCommentItem comment,
  ) {
    final canSave = !_isSavingEdit && _editController.text.trim().isNotEmpty;
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _DTextToolbar(
            controller: _editController,
            keyPrefix: 'edit_${comment.id}',
            onApplied: () => setState(() {}),
          ),
          const SizedBox(height: 8),
          TextField(
            key: ValueKey('comment_edit_input_${comment.id}'),
            controller: _editController,
            enabled: !_isSavingEdit,
            minLines: 2,
            maxLines: 6,
            keyboardType: TextInputType.multiline,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              hintText: 'Edit your comment…',
            ),
          ),
          MarkdownDTextHelper(
            key: ValueKey('comment_edit_markdown_helper_${comment.id}'),
            controller: _editController,
            enabled: !_isSavingEdit,
            padding: const EdgeInsets.only(top: 8),
            onConvertedToDText: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              TextButton(
                key: ValueKey('comment_edit_cancel_${comment.id}'),
                onPressed: _isSavingEdit
                    ? null
                    : () => setState(() {
                        _editingCommentId = null;
                        _editController.clear();
                      }),
                child: const Text('Cancel'),
              ),
              FilledButton.icon(
                key: ValueKey('comment_edit_save_${comment.id}'),
                onPressed: canSave ? () => _saveCommentEdit(comment) : null,
                icon: _isSavingEdit
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.check_rounded, size: 16),
                label: const Text('Save'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CollapsedLowScoreBar extends StatelessWidget {
  const _CollapsedLowScoreBar({
    super.key,
    required this.score,
    required this.onTap,
  });

  final int score;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: colors.surfaceContainerHighest.withValues(alpha: 0.7),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: amoledHairlineBorderSide(context, alpha: 0.35),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Row(
            children: [
              Icon(
                Icons.visibility_off_outlined,
                size: 16,
                color: colors.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Hidden low-score comment (tap to show)',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              AppStatusPill(
                label: '$score',
                tone: AppStatusTone.error,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CommentVotePill extends StatelessWidget {
  const _CommentVotePill({
    required this.commentId,
    required this.score,
    required this.userVote,
    required this.isBusy,
    required this.onUpvote,
    required this.onDownvote,
  });

  final int commentId;
  final int score;
  final int? userVote;
  final bool isBusy;
  final VoidCallback onUpvote;
  final VoidCallback onDownvote;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final upActive = userVote == 1;
    final downActive = userVote == -1;
    final scoreLabel = score > 0 ? '+$score' : '$score';
    final scoreColor = score > 0
        ? colors.primary
        : score < 0
        ? colors.error
        : colors.onSurfaceVariant;

    return Container(
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(999),
        border: Border.fromBorderSide(
          amoledHairlineBorderSide(context, alpha: 0.35),
        ),
      ),
      padding: const EdgeInsets.all(2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _VotePillButton(
            key: ValueKey('comment_upvote_$commentId'),
            tooltip: upActive ? 'Remove upvote' : 'Upvote comment',
            icon: Icons.arrow_upward_rounded,
            active: upActive,
            activeBackground: colors.primaryContainer,
            activeForeground: colors.onPrimaryContainer,
            onPressed: isBusy ? null : onUpvote,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              scoreLabel,
              key: ValueKey('comment_score_$commentId'),
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: scoreColor,
              ),
            ),
          ),
          _VotePillButton(
            key: ValueKey('comment_downvote_$commentId'),
            tooltip: downActive ? 'Remove downvote' : 'Downvote comment',
            icon: Icons.arrow_downward_rounded,
            active: downActive,
            activeBackground: colors.errorContainer,
            activeForeground: colors.onErrorContainer,
            onPressed: isBusy ? null : onDownvote,
          ),
        ],
      ),
    );
  }
}

class _VotePillButton extends StatelessWidget {
  const _VotePillButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.active,
    required this.activeBackground,
    required this.activeForeground,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final bool active;
  final Color activeBackground;
  final Color activeForeground;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: active ? activeBackground : Colors.transparent,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            child: Center(
              widthFactor: 1.0,
              heightFactor: 1.0,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Icon(
                  icon,
                  size: 16,
                  color: active ? activeForeground : colors.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DTextToolbar extends StatelessWidget {
  const _DTextToolbar({
    required this.controller,
    required this.keyPrefix,
    required this.onApplied,
  });

  final TextEditingController controller;
  final String keyPrefix;
  final VoidCallback onApplied;

  void _wrap(String prefix, [String suffix = '']) {
    final value = controller.value;
    final text = value.text;
    final selection = value.selection;
    final start = selection.isValid
        ? selection.start.clamp(0, text.length)
        : text.length;
    final end = selection.isValid
        ? selection.end.clamp(0, text.length)
        : text.length;
    final selected = text.substring(start, end);
    final inserted = '$prefix$selected$suffix';
    final updated = text.replaceRange(start, end, inserted);
    final cursorOffset = selected.isEmpty
        ? start + prefix.length
        : start + inserted.length;
    controller.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: cursorOffset),
    );
    onApplied();
  }

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        ActionChip(
          key: ValueKey('${keyPrefix}_dtext_bold'),
          label: const Text('B', style: TextStyle(fontWeight: FontWeight.w700)),
          onPressed: () => _wrap('[b]', '[/b]'),
        ),
        ActionChip(
          key: ValueKey('${keyPrefix}_dtext_italic'),
          label: const Text('I', style: TextStyle(fontStyle: FontStyle.italic)),
          onPressed: () => _wrap('[i]', '[/i]'),
        ),
        ActionChip(
          key: ValueKey('${keyPrefix}_dtext_spoiler'),
          label: const Text('Spoiler'),
          onPressed: () => _wrap('[spoiler]', '[/spoiler]'),
        ),
        ActionChip(
          key: ValueKey('${keyPrefix}_dtext_quote'),
          label: const Text('Quote'),
          onPressed: () => _wrap('[quote]', '[/quote]'),
        ),
        ActionChip(
          key: ValueKey('${keyPrefix}_dtext_post'),
          label: const Text('post #'),
          onPressed: () => _wrap('post #'),
        ),
      ],
    );
  }
}

String _formatWarningLabel(String raw) {
  return switch (raw.trim().toLowerCase()) {
    'warning' => 'Warning',
    'record' => 'Record',
    'ban' => 'Banned',
    _ => raw.trim(),
  };
}

String? _formatRelativeTime(DateTime? timestamp) {
  if (timestamp == null) return null;
  final now = DateTime.now().toUtc();
  final diff = now.difference(timestamp.toUtc());
  if (diff.isNegative || diff.inSeconds < 45) return 'just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
  if (diff.inHours < 24) return '${diff.inHours}h ago';
  if (diff.inDays < 30) return '${diff.inDays}d ago';
  if (diff.inDays < 365) return '${diff.inDays ~/ 30}mo ago';
  return '${diff.inDays ~/ 365}y ago';
}
