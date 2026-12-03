import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/feed/feed_models.dart';
import '../../data/feed/user_signal_store.dart';
import '../../data/history/view_history_repository.dart';
import '../../data/posts/post_detail.dart';
import '../../data/posts/post_download_queue.dart';
import '../../data/posts/post_downloader.dart';
import '../../data/posts/post_summary.dart';
import '../../data/posts/post_view_cache.dart';

/// Loaded parent/child post previews for one post in the viewer.
class RelatedPostsState {
  const RelatedPostsState({
    this.parentPost,
    this.childPosts = const [],
    this.isLoading = false,
    this.errorMessage,
  });

  final PostSummary? parentPost;
  final List<PostSummary> childPosts;
  final bool isLoading;
  final String? errorMessage;

  bool get hasAny => parentPost != null || childPosts.isNotEmpty;
}

/// Download progress lifecycle for a single post.
enum PostDownloadStatus { idle, downloading, completed, error }

/// Current download state for a single post.
class PostDownloadState {
  const PostDownloadState({
    this.status = PostDownloadStatus.idle,
    this.progress,
    this.message,
  });

  final PostDownloadStatus status;
  final double? progress;
  final String? message;
}

/// Outcome of a user-triggered action (vote, favorite, download).
enum PostActionStatus { ok, requiresAuth, busy, error }

/// Result returned from [PostViewerController] action methods so the UI can
/// show SnackBars or sign-in prompts cleanly.
class PostActionOutcome {
  const PostActionOutcome(this.status, {this.message});

  final PostActionStatus status;
  final String? message;
}

/// Manages full post detail fetching, parent/child preview batching, uploader
/// name caching, voting/favoriting with grid sync, and downloads.
class PostViewerController extends ChangeNotifier {
  PostViewerController({
    required List<PostSummary> initialPosts,
    required int initialIndex,
    required this._accountRepository,
    required this._apiClient,
    PostDownloadService? downloadService,
    this.postDownloadQueue,
    this._viewHistoryRepository,
    this.userSignalStore,
    this.shouldRecordView,
    this.onPostUpdated,
  }) : assert(initialPosts.isNotEmpty),
       _posts = List<PostSummary>.of(initialPosts),
       _postIds = {for (final post in initialPosts) post.id},
       _currentIndex = initialIndex.clamp(0, initialPosts.length - 1),
       _downloadService = downloadService ?? DefaultPostDownloadService() {
    final activeAccount = _accountRepository.activeAccount;
    _lastAccountKey = _accountKey(activeAccount);
    _hydratePosts(_posts, activeAccount: activeAccount);
    _accountRepository.addListener(_onAccountChanged);
    _recordCurrentView();
    _recordViewerOpenSignal(currentPost.id);
  }

  static const int _retentionWindowRadius = 40;

  static String? _accountKey(SiteAccount? account) {
    if (account == null) return null;
    return '${account.id}|${account.host}|${account.username ?? ''}';
  }

  void _hydratePosts(
    Iterable<PostSummary> postsToHydrate, {
    required SiteAccount? activeAccount,
  }) {
    final postsById = <int, PostSummary>{
      for (final post in _posts) post.id: post,
    };
    if (activeAccount != null) {
      PostViewCache.instance.putPostSummaries(activeAccount, postsToHydrate);
    }
    for (final post in postsToHydrate) {
      final preloaded =
          post.preloadedDetail ??
          (activeAccount != null
              ? PostViewCache.instance.getDetail(activeAccount, post.id)
              : null);
      if (preloaded != null) {
        _detailsById[post.id] = preloaded;
        if (preloaded.ourScore != 0) {
          _ourVoteById[post.id] = preloaded.ourScore;
        }
        if (preloaded.uploaderId != null) {
          if (preloaded.uploaderName != null &&
              preloaded.uploaderName!.isNotEmpty) {
            _usernamesById[preloaded.uploaderId!] = preloaded.uploaderName!;
          } else if (activeAccount != null) {
            final cachedName = PostViewCache.instance.getUsername(
              activeAccount,
              preloaded.uploaderId!,
            );
            if (cachedName != null) {
              _usernamesById[preloaded.uploaderId!] = cachedName;
            }
          }
        }
        _hydrateRelatedSynchronously(
          detail: preloaded,
          activeAccount: activeAccount,
          postsById: postsById,
        );
      }
    }
  }

  /// Appends [newPosts] to the viewer feed, deduplicating by post ID and
  /// hydrating preloaded/cached details and related posts.
  ///
  /// Returns the newly appended unique posts in order.
  List<PostSummary> appendPosts(List<PostSummary> newPosts) {
    if (_disposed || newPosts.isEmpty) return const [];
    final uniqueNew = <PostSummary>[];
    for (final post in newPosts) {
      if (_postIds.add(post.id)) {
        uniqueNew.add(post);
      }
    }
    if (uniqueNew.isEmpty) return const [];
    _posts.addAll(uniqueNew);
    _hydratePosts(
      uniqueNew,
      activeAccount: _accountRepository.activeAccount,
    );
    _evictDistantDetails();
    _safeNotify();
    return List.unmodifiable(uniqueNew);
  }

  /// Hydrates cached [PostDetail], uploader usernames, vote states, and
  /// parent/child previews from [PostViewCache] for [postIds] (e.g. the
  /// adjacent right-3 + left-1 preload window) so swiping to any preloaded
  /// post renders all metadata on Frame 0 with zero loading delay.
  ///
  /// Returns `true` when at least one new entry was hydrated.
  bool hydrateCachedPosts(Iterable<int> postIds, {bool notify = true}) {
    if (_disposed) return false;
    final activeAccount = _accountRepository.activeAccount;
    if (activeAccount == null) return false;

    final postsById = <int, PostSummary>{
      for (final post in _posts) post.id: post,
    };
    var changed = false;

    for (final postId in postIds) {
      if (postId <= 0) continue;
      var detail = _detailsById[postId];
      if (detail == null) {
        final cachedDetail = PostViewCache.instance.getDetail(
          activeAccount,
          postId,
        );
        if (cachedDetail != null) {
          _detailsById[postId] = cachedDetail;
          detail = cachedDetail;
          changed = true;
          if (cachedDetail.ourScore != 0 && !_ourVoteById.containsKey(postId)) {
            _ourVoteById[postId] = cachedDetail.ourScore;
          }
        }
      }
      if (detail == null) continue;

      final uploaderId = detail.uploaderId;
      if (uploaderId != null && !_usernamesById.containsKey(uploaderId)) {
        final name =
            (detail.uploaderName != null && detail.uploaderName!.isNotEmpty)
            ? detail.uploaderName
            : PostViewCache.instance.getUsername(activeAccount, uploaderId);
        if (name != null && name.isNotEmpty) {
          _usernamesById[uploaderId] = name;
          changed = true;
        }
      }

      if (!_loadedRelatedPostIds.contains(detail.id) &&
          (detail.parentId != null || detail.childIds.isNotEmpty)) {
        final hadBefore = _loadedRelatedPostIds.contains(detail.id);
        _hydrateRelatedSynchronously(
          detail: detail,
          activeAccount: activeAccount,
          postsById: postsById,
        );
        if (!hadBefore && _loadedRelatedPostIds.contains(detail.id)) {
          changed = true;
        }
      }
    }

    if (changed && notify) {
      _safeNotify();
    }
    return changed;
  }

  void _hydrateRelatedSynchronously({
    required PostDetail detail,
    required SiteAccount? activeAccount,
    required Map<int, PostSummary> postsById,
  }) {
    final parentId = detail.parentId;
    final childIds = detail.childIds;
    if (parentId == null && childIds.isEmpty) return;

    PostSummary? resolve(int id) =>
        postsById[id] ??
        (activeAccount != null
            ? PostViewCache.instance.getPostSummary(activeAccount, id)
            : null);

    PostSummary? parentPost;
    if (parentId != null) {
      parentPost = resolve(parentId);
      if (parentPost == null) return;
    }

    final children = <PostSummary>[];
    for (final childId in childIds) {
      final child = resolve(childId);
      if (child == null) return;
      children.add(child);
    }

    _relatedById[detail.id] = RelatedPostsState(
      parentPost: parentPost,
      childPosts: List.unmodifiable(children),
      isLoading: false,
    );
    _loadedRelatedPostIds.add(detail.id);
  }

  final List<PostSummary> _posts;
  final Set<int> _postIds;
  final AccountRepository _accountRepository;
  final E621ApiClient _apiClient;
  final PostDownloadService _downloadService;
  final PostDownloadQueue? postDownloadQueue;
  final ViewHistoryRepository? _viewHistoryRepository;
  final UserSignalStore? userSignalStore;
  final bool Function()? shouldRecordView;
  final void Function(PostSummary updated)? onPostUpdated;

  int _currentIndex;
  String? _lastAccountKey;
  bool _disposed = false;
  final Set<int> _recordedViewerOpenSignalIds = {};
  final Set<int> _pendingViewerOpenSignalIds = {};

  final Map<int, PostDetail> _detailsById = {};
  final Set<int> _loadingDetailIds = {};
  final Set<int> _loadedRelatedPostIds = {};
  final Map<int, String> _detailErrorsById = {};
  final Map<int, RelatedPostsState> _relatedById = {};
  final Map<int, String> _usernamesById = {};
  final Set<int> _loadingUserIds = {};
  final Map<int, int> _ourVoteById = {};
  final Set<int> _pendingVoteIds = {};
  final Set<int> _pendingFavIds = {};
  final Set<int> _pendingModerationIds = {};
  final ValueNotifier<Map<int, PostDownloadState>> _downloadStatesNotifier =
      ValueNotifier<Map<int, PostDownloadState>>(const {});
  final Map<int, CancelToken> _detailCancelTokens = {};

  List<PostSummary> get posts => List.unmodifiable(_posts);
  int get currentIndex => _currentIndex;
  PostSummary get currentPost => _posts[_currentIndex];

  PostDetail? detailFor(int postId) => _detailsById[postId];
  bool isLoadingDetail(int postId) => _loadingDetailIds.contains(postId);
  String? detailErrorFor(int postId) => _detailErrorsById[postId];

  RelatedPostsState relatedFor(int postId) =>
      _relatedById[postId] ?? const RelatedPostsState();

  /// Returns the resolved uploader username for [postId], or `null` if unknown.
  String? uploaderNameFor(int postId) {
    final detail = _detailsById[postId];
    if (detail == null) return null;
    if (detail.uploaderName != null && detail.uploaderName!.isNotEmpty) {
      return detail.uploaderName;
    }
    final uploaderId = detail.uploaderId;
    if (uploaderId == null) return null;
    final local = _usernamesById[uploaderId];
    if (local != null) return local;
    final account = _accountRepository.activeAccount;
    if (account == null) return null;
    final cached = PostViewCache.instance.getUsername(account, uploaderId);
    if (cached != null) {
      _usernamesById[uploaderId] = cached;
    }
    return cached;
  }

  /// Session vote state for [postId] (`1`, `-1`, or `0`).
  int ourVoteFor(int postId) =>
      _ourVoteById[postId] ??
      _detailsById[postId]?.ourScore ??
      _findSummary(postId)?.preloadedDetail?.ourScore ??
      0;

  bool isVoting(int postId) => _pendingVoteIds.contains(postId);
  bool isTogglingFavorite(int postId) => _pendingFavIds.contains(postId);
  bool isModerating(int postId) => _pendingModerationIds.contains(postId);

  /// Dedicated listenable for per-post download progress so chunk ticks update
  /// only the AppBar download button without rebuilding the entire `PageView`.
  ValueListenable<Map<int, PostDownloadState>> get downloadStatesListenable =>
      _downloadStatesNotifier;

  PostDownloadState downloadStateFor(int postId) =>
      _downloadStatesNotifier.value[postId] ?? const PostDownloadState();

  void _setDownloadState(int postId, PostDownloadState state) {
    if (_disposed) return;
    final next = Map<int, PostDownloadState>.of(_downloadStatesNotifier.value);
    next[postId] = state;
    _downloadStatesNotifier.value = Map.unmodifiable(next);
  }

  /// Returns the canonical web URL for [postId] using the active site host.
  String postUrlFor(int postId) {
    final host = _accountRepository.activeAccount?.host ?? 'https://e926.net';
    return '$host/posts/$postId';
  }

  void _onAccountChanged() {
    final nextAccount = _accountRepository.activeAccount;
    final nextKey = _accountKey(nextAccount);
    if (nextKey == _lastAccountKey) {
      _safeNotify();
      return;
    }
    _lastAccountKey = nextKey;
    for (final token in _detailCancelTokens.values) {
      token.cancel('Account switched');
    }
    _detailCancelTokens.clear();
    _loadingDetailIds.clear();
    _detailsById.clear();
    _detailErrorsById.clear();
    _ourVoteById.clear();
    _usernamesById.clear();
    _loadingUserIds.clear();
    _relatedById.clear();
    _loadedRelatedPostIds.clear();
    _recordedViewerOpenSignalIds.clear();
    _pendingViewerOpenSignalIds.clear();
    _safeNotify();
    if (!_disposed && nextAccount != null && _posts.isNotEmpty) {
      unawaited(loadPost(currentPost.id, forceRefresh: true));
    }
  }

  /// Updates the active page index and ensures its full details are loaded.
  void setCurrentIndex(int index) {
    if (index < 0 || index >= _posts.length) return;
    if (_currentIndex == index) return;
    _currentIndex = index;
    _evictDistantDetails();
    _recordCurrentView();
    final postId = _posts[index].id;
    _recordViewerOpenSignal(postId);
    final willStartLoading =
        _accountRepository.activeAccount != null &&
        !_detailsById.containsKey(postId) &&
        !_loadingDetailIds.contains(postId);
    if (!willStartLoading) {
      _safeNotify();
    }
    unawaited(loadPost(postId));
  }

  void _evictDistantDetails() {
    const threshold = _retentionWindowRadius * 2 + 10;
    if (_detailsById.length <= threshold && _relatedById.length <= threshold) {
      return;
    }
    final minIdx = math.max(0, _currentIndex - _retentionWindowRadius);
    final maxIdx = math.min(
      _posts.length - 1,
      _currentIndex + _retentionWindowRadius,
    );
    final retainedIds = <int>{
      for (var i = minIdx; i <= maxIdx; i++) _posts[i].id,
    };
    _detailsById.removeWhere((id, _) => !retainedIds.contains(id));
    _relatedById.removeWhere((id, _) => !retainedIds.contains(id));
    _loadedRelatedPostIds.removeWhere((id) => !retainedIds.contains(id));
    _detailErrorsById.removeWhere((id, _) => !retainedIds.contains(id));
  }

  void _recordCurrentView() {
    if (shouldRecordView != null && !shouldRecordView!()) return;
    final repo = _viewHistoryRepository;
    if (repo == null) return;
    final post = currentPost;
    unawaited(repo.recordView(post, detail: _detailsById[post.id]));
  }

  List<String> _extractTagsForPost(int postId, {PostDetail? detail}) {
    final account = _accountRepository.activeAccount;
    final resolvedDetail =
        detail ??
        _detailsById[postId] ??
        _findSummary(postId)?.preloadedDetail ??
        (account != null ? PostViewCache.instance.getDetail(account, postId) : null);
    if (resolvedDetail == null || resolvedDetail.tagsByCategory.isEmpty) {
      return const [];
    }
    final seen = <String>{};
    final out = <String>[];
    for (final list in resolvedDetail.tagsByCategory.values) {
      for (final tag in list) {
        final trimmed = tag.trim().toLowerCase();
        if (trimmed.isNotEmpty && seen.add(trimmed)) {
          out.add(trimmed);
        }
      }
    }
    return out;
  }

  void _recordSignal(
    UserSignalType type,
    int postId, {
    PostDetail? detail,
  }) {
    final store = userSignalStore;
    final account = _accountRepository.activeAccount;
    if (store == null || account == null) return;
    final tags = _extractTagsForPost(postId, detail: detail);
    unawaited(
      store.recordSignal(
        accountId: account.id,
        type: type,
        postId: postId,
        tags: tags,
      ),
    );
  }

  void _recordViewerOpenSignal(int postId) {
    if (userSignalStore == null ||
        _recordedViewerOpenSignalIds.contains(postId)) {
      return;
    }
    final tags = _extractTagsForPost(postId);
    if (tags.isNotEmpty) {
      _recordedViewerOpenSignalIds.add(postId);
      _pendingViewerOpenSignalIds.remove(postId);
      _recordSignal(UserSignalType.viewerOpen, postId);
    } else {
      _pendingViewerOpenSignalIds.add(postId);
    }
  }

  /// Removes [postId] from the active viewer session (e.g. when dismissed from
  /// Feed via "Not interested"). Returns `true` when posts remain in the viewer.
  bool removePost(int postId) {
    final index = _posts.indexWhere((post) => post.id == postId);
    if (index < 0) return _posts.isNotEmpty;
    _posts.removeAt(index);
    _postIds.remove(postId);
    _detailsById.remove(postId);
    _relatedById.remove(postId);
    _loadedRelatedPostIds.remove(postId);
    _detailErrorsById.remove(postId);
    _loadingDetailIds.remove(postId);
    _detailCancelTokens.remove(postId)?.cancel('Post removed');
    if (_posts.isEmpty) {
      _currentIndex = 0;
      _safeNotify();
      return false;
    }
    if (_currentIndex >= _posts.length) {
      _currentIndex = _posts.length - 1;
    }
    _safeNotify();
    return true;
  }

  /// Loads full [PostDetail], uploader name (if missing), and parent/child
  /// previews for [postId]. Preloaded details from `GET /posts.json?mode=extended`
  /// are reused immediately with zero extra detail API requests unless [forceRefresh].
  Future<void> loadPost(int postId, {bool forceRefresh = false}) async {
    final account = _accountRepository.activeAccount;
    if (account == null) return;
    if (!forceRefresh && !_detailsById.containsKey(postId)) {
      // Reuse any PostDetail already cached by main menus or adjacent
      // preloading directly with zero redundant network request.
      if (hydrateCachedPosts([postId], notify: true)) {
        final hydrated = _detailsById[postId];
        if (hydrated != null) {
          await _loadFollowUps(hydrated);
          return;
        }
      }
    }
    final existing = _detailsById[postId];
    if (!forceRefresh && existing != null) {
      await _loadFollowUps(existing);
      return;
    }
    if (!forceRefresh && _loadingDetailIds.contains(postId)) return;

    _detailCancelTokens[postId]?.cancel('Superseded');
    final cancelToken = CancelToken();
    _detailCancelTokens[postId] = cancelToken;

    _loadingDetailIds.add(postId);
    _detailErrorsById.remove(postId);
    _safeNotify();

    try {
      final detail = await _apiClient.fetchPostDetail(
        account: account,
        postId: postId,
        cancelToken: cancelToken,
      );
      if (_disposed ||
          cancelToken.isCancelled ||
          !identical(_detailCancelTokens[postId], cancelToken)) {
        return;
      }

      _detailsById[postId] = detail;
      PostViewCache.instance.putDetail(account, detail);
      _ourVoteById[postId] = detail.ourScore;
      if (_pendingViewerOpenSignalIds.remove(postId) &&
          !_recordedViewerOpenSignalIds.contains(postId)) {
        _recordedViewerOpenSignalIds.add(postId);
        _recordSignal(UserSignalType.viewerOpen, postId, detail: detail);
      }
      if (detail.uploaderId != null && detail.uploaderName != null) {
        _usernamesById[detail.uploaderId!] = detail.uploaderName!;
      }

      _syncSummaryStats(
        postId: postId,
        score: detail.scoreTotal,
        favCount: detail.favCount,
        isFavorited: detail.isFavorited,
        fileUrl: detail.fileUrl,
        sampleUrl: detail.sampleUrl,
      );
      final updatedSummary = _findSummary(postId);
      if (updatedSummary != null) {
        _viewHistoryRepository?.updatePost(updatedSummary, detail: detail);
      }

      _loadingDetailIds.remove(postId);
      _evictDistantDetails();
      _safeNotify();

      await _loadFollowUps(detail, forceRelated: forceRefresh);
    } on ApiException catch (error) {
      if (_disposed ||
          error.isCancelled ||
          cancelToken.isCancelled ||
          !identical(_detailCancelTokens[postId], cancelToken)) {
        return;
      }
      _loadingDetailIds.remove(postId);
      _detailErrorsById[postId] = error.message;
      _safeNotify();
    } finally {
      if (identical(_detailCancelTokens[postId], cancelToken)) {
        _detailCancelTokens.remove(postId);
        final wasStillLoading = _loadingDetailIds.remove(postId);
        if (wasStillLoading && !_disposed) {
          _safeNotify();
        }
      }
    }
  }

  Future<void> _loadFollowUps(
    PostDetail detail, {
    bool forceRelated = false,
  }) async {
    final followUps = <Future<void>>[];
    if (detail.uploaderName == null &&
        detail.uploaderId != null &&
        !_usernamesById.containsKey(detail.uploaderId!) &&
        !_loadingUserIds.contains(detail.uploaderId!)) {
      followUps.add(_loadUploaderName(detail.uploaderId!));
    }
    if ((detail.parentId != null || detail.childIds.isNotEmpty) &&
        (forceRelated || !_loadedRelatedPostIds.contains(detail.id))) {
      _loadedRelatedPostIds.add(detail.id);
      followUps.add(_loadRelatedPosts(detail));
    }
    if (followUps.isNotEmpty) {
      await Future.wait(followUps);
    }
  }

  Future<void> _loadUploaderName(int userId) async {
    final account = _accountRepository.activeAccount;
    if (account == null) return;
    final cached = PostViewCache.instance.getUsername(account, userId);
    if (cached != null) {
      _usernamesById[userId] = cached;
      _safeNotify();
      return;
    }
    _loadingUserIds.add(userId);
    try {
      final name = await _apiClient.fetchUsername(
        account: account,
        userId: userId,
      );
      if (_disposed) return;
      if (name != null && name.isNotEmpty) {
        _usernamesById[userId] = name;
        PostViewCache.instance.putUsername(account, userId, name);
        _safeNotify();
      }
    } on ApiException {
      // Gracefully keep fallback `User #<id>` without erroring the post.
    } finally {
      _loadingUserIds.remove(userId);
    }
  }

  Future<void> _loadRelatedPosts(PostDetail detail) async {
    final account = _accountRepository.activeAccount;
    if (account == null) return;

    final ids = <int>[
      if (detail.parentId != null) detail.parentId!,
      ...detail.childIds,
    ];
    if (ids.isEmpty) return;

    final knownById = <int, PostSummary>{};
    final missingIds = <int>[];
    for (final id in ids) {
      final fromFeed = _findSummary(id);
      final fromCache = PostViewCache.instance.getPostSummary(account, id);
      final found = fromFeed ?? fromCache;
      if (found != null) {
        knownById[id] = found;
      } else {
        missingIds.add(id);
      }
    }

    if (missingIds.isEmpty) {
      final parentPost = detail.parentId != null
          ? knownById[detail.parentId!]
          : null;
      final childPosts = <PostSummary>[
        for (final childId in detail.childIds)
          if (knownById.containsKey(childId)) knownById[childId]!,
      ];
      _relatedById[detail.id] = RelatedPostsState(
        parentPost: parentPost,
        childPosts: List.unmodifiable(childPosts),
        isLoading: false,
      );
      _safeNotify();
      return;
    }

    _relatedById[detail.id] = const RelatedPostsState(isLoading: true);
    _safeNotify();

    try {
      final fetched = await _apiClient.fetchPostsByIds(
        account: account,
        ids: missingIds,
      );
      if (_disposed) return;

      PostViewCache.instance.putPostSummaries(account, fetched);
      for (final post in fetched) {
        knownById[post.id] = post;
      }
      final parentPost = detail.parentId != null
          ? knownById[detail.parentId!]
          : null;
      final childPosts = <PostSummary>[
        for (final childId in detail.childIds)
          if (knownById.containsKey(childId)) knownById[childId]!,
      ];
      _relatedById[detail.id] = RelatedPostsState(
        parentPost: parentPost,
        childPosts: List.unmodifiable(childPosts),
        isLoading: false,
      );
      _safeNotify();
    } on ApiException catch (error) {
      if (_disposed) return;
      _relatedById[detail.id] = RelatedPostsState(
        isLoading: false,
        errorMessage: error.message,
      );
      _safeNotify();
    }
  }

  /// Upvotes (`direction == 1`) or downvotes (`direction == -1`) [postId].
  Future<PostActionOutcome> vote(int postId, int direction) async {
    final account = _accountRepository.activeAccount;
    if (account == null || account.isAnonymous) {
      return const PostActionOutcome(
        PostActionStatus.requiresAuth,
        message: 'Sign in to vote on posts.',
      );
    }
    if (_pendingVoteIds.contains(postId)) {
      return const PostActionOutcome(PostActionStatus.busy);
    }

    _pendingVoteIds.add(postId);
    _safeNotify();

    try {
      final result = await _apiClient.votePost(
        account: account,
        postId: postId,
        score: direction >= 0 ? 1 : -1,
        noUnvote: false,
      );
      if (_disposed) return const PostActionOutcome(PostActionStatus.ok);

      _ourVoteById[postId] = result.ourScore;
      final existingDetail = _detailsById[postId];
      if (existingDetail != null) {
        final nextDetail = existingDetail.copyWith(
          scoreTotal: result.score,
          scoreUp: result.up,
          scoreDown: result.down,
          ourScore: result.ourScore,
        );
        _detailsById[postId] = nextDetail;
        PostViewCache.instance.putDetail(account, nextDetail);
      }
      _syncSummaryStats(postId: postId, score: result.score);
      _recordSignal(
        result.ourScore == 1
            ? UserSignalType.upvote
            : result.ourScore == -1
            ? UserSignalType.downvote
            : UserSignalType.clearVote,
        postId,
      );
      return const PostActionOutcome(PostActionStatus.ok);
    } on ApiException catch (error) {
      return PostActionOutcome(PostActionStatus.error, message: error.message);
    } finally {
      _pendingVoteIds.remove(postId);
      _safeNotify();
    }
  }

  /// Toggles favorite status for [postId], always keeping real server counts.
  ///
  /// When [upvoteOnFavorite] is `true`:
  /// - Adding to favorites also sends an upvote (`noUnvote: true`) so
  ///   already-upvoted posts remain upvoted.
  /// - Removing from favorites also removes the user's upvote (`score: 1`,
  ///   `noUnvote: false`) when the post is currently upvoted (`ourVote == 1`),
  ///   leaving neutral (`0`) or downvoted (`-1`) posts untouched.
  /// When [downloadOnFavorite] is `true`, adding a post to favorites
  /// (`isFavorited: false -> true`) also enqueues a download of its original
  /// file (unless already downloading or downloaded in this session).
  /// Unfavoriting never triggers a download.
  Future<PostActionOutcome> toggleFavorite(
    int postId, {
    bool upvoteOnFavorite = false,
    bool downloadOnFavorite = false,
  }) async {
    final account = _accountRepository.activeAccount;
    if (account == null || account.isAnonymous) {
      return const PostActionOutcome(
        PostActionStatus.requiresAuth,
        message: 'Sign in to favorite posts.',
      );
    }
    if (_pendingFavIds.contains(postId)) {
      return const PostActionOutcome(PostActionStatus.busy);
    }

    final summary = _findSummary(postId);
    final detail = _detailsById[postId];
    final wasFavorited = detail?.isFavorited ?? summary?.isFavorited ?? false;
    final currentFavCount = detail?.favCount ?? summary?.favCount ?? 0;

    _pendingFavIds.add(postId);
    _safeNotify();

    try {
      if (wasFavorited) {
        final wasUpvoted = ourVoteFor(postId) == 1;
        await _apiClient.removeFavorite(account: account, postId: postId);
        if (_disposed) return const PostActionOutcome(PostActionStatus.ok);

        final nextFavCount = math.max(0, currentFavCount - 1);
        var nextDetail = detail?.copyWith(
          isFavorited: false,
          favCount: nextFavCount,
        );
        if (nextDetail != null) {
          _detailsById[postId] = nextDetail;
          PostViewCache.instance.putDetail(account, nextDetail);
        }

        int? nextScore;
        var unvoted = false;
        if (upvoteOnFavorite && wasUpvoted) {
          try {
            final voteResult = await _apiClient.votePost(
              account: account,
              postId: postId,
              score: 1,
              noUnvote: false,
            );
            if (_disposed) return const PostActionOutcome(PostActionStatus.ok);
            _ourVoteById[postId] = voteResult.ourScore;
            nextScore = voteResult.score;
            unvoted = voteResult.ourScore == 0;
            if (nextDetail != null) {
              nextDetail = nextDetail.copyWith(
                scoreTotal: voteResult.score,
                scoreUp: voteResult.up,
                scoreDown: voteResult.down,
                ourScore: voteResult.ourScore,
              );
              _detailsById[postId] = nextDetail;
              PostViewCache.instance.putDetail(account, nextDetail);
            }
          } on ApiException {
            // Keep the unfavorite state even if the secondary unvote request fails.
          }
        }

        _syncSummaryStats(
          postId: postId,
          score: nextScore,
          isFavorited: false,
          favCount: nextFavCount,
        );
        _recordSignal(UserSignalType.unfavorite, postId, detail: nextDetail);
        if (unvoted) {
          _recordSignal(UserSignalType.clearVote, postId, detail: nextDetail);
        }
        return PostActionOutcome(
          PostActionStatus.ok,
          message: unvoted
              ? 'Removed from favorites & upvote removed'
              : 'Removed from favorites',
        );
      } else {
        final updated = await _apiClient.addFavorite(
          account: account,
          postId: postId,
        );
        if (_disposed) return const PostActionOutcome(PostActionStatus.ok);

        final serverFavCount = updated?.favCount;
        final nextFavCount = (serverFavCount != null && serverFavCount > 0)
            ? serverFavCount
            : (currentFavCount + 1);
        var nextDetail = detail?.copyWith(
          isFavorited: true,
          favCount: nextFavCount,
        );
        if (nextDetail != null) {
          _detailsById[postId] = nextDetail;
          PostViewCache.instance.putDetail(account, nextDetail);
        }

        int? nextScore;
        var upvoted = false;
        if (upvoteOnFavorite) {
          try {
            final voteResult = await _apiClient.votePost(
              account: account,
              postId: postId,
              score: 1,
              noUnvote: true,
            );
            if (_disposed) return const PostActionOutcome(PostActionStatus.ok);
            _ourVoteById[postId] = voteResult.ourScore;
            nextScore = voteResult.score;
            upvoted = voteResult.ourScore == 1;
            if (nextDetail != null) {
              nextDetail = nextDetail.copyWith(
                scoreTotal: voteResult.score,
                scoreUp: voteResult.up,
                scoreDown: voteResult.down,
                ourScore: voteResult.ourScore,
              );
              _detailsById[postId] = nextDetail;
              PostViewCache.instance.putDetail(account, nextDetail);
            }
          } on ApiException {
            // Keep the favorite state even if the secondary upvote request fails.
          }
        }

        _syncSummaryStats(
          postId: postId,
          score: nextScore,
          isFavorited: true,
          favCount: nextFavCount,
        );
        _recordSignal(UserSignalType.favorite, postId, detail: nextDetail);
        if (upvoted) {
          _recordSignal(UserSignalType.upvote, postId, detail: nextDetail);
        }
        var downloadTriggered = false;
        if (downloadOnFavorite) {
          final dlStatus = downloadStateFor(postId).status;
          final alreadyActive = postDownloadQueue?.isPostActive(postId) ?? false;
          if (!alreadyActive &&
              dlStatus != PostDownloadStatus.downloading &&
              dlStatus != PostDownloadStatus.completed) {
            downloadTriggered = true;
            unawaited(downloadPost(postId));
          }
        }
        return PostActionOutcome(
          PostActionStatus.ok,
          message: switch ((upvoted, downloadTriggered)) {
            (true, true) => 'Added to favorites, upvoted & downloading',
            (true, false) => 'Added to favorites & upvoted',
            (false, true) => 'Added to favorites & downloading',
            (false, false) => 'Added to favorites',
          },
        );
      }
    } on ApiException catch (error) {
      return PostActionOutcome(PostActionStatus.error, message: error.message);
    } finally {
      _pendingFavIds.remove(postId);
      _safeNotify();
    }
  }

  /// Downloads the original file for [postId] and updates [downloadStateFor].
  Future<PostActionOutcome> downloadPost(int postId) async {
    final summary = _findSummary(postId);
    if (summary == null) {
      return const PostActionOutcome(
        PostActionStatus.error,
        message: 'Post not found.',
      );
    }
    if (downloadStateFor(postId).status == PostDownloadStatus.downloading) {
      return const PostActionOutcome(PostActionStatus.busy);
    }

    _setDownloadState(
      postId,
      const PostDownloadState(
        status: PostDownloadStatus.downloading,
        progress: null,
      ),
    );

    try {
      final queue = postDownloadQueue;
      final PostDownloadResult result;
      if (queue != null) {
        void onQueueChanged() {
          if (_disposed) return;
          if (queue.currentPostId == postId) {
            _setDownloadState(
              postId,
              PostDownloadState(
                status: PostDownloadStatus.downloading,
                progress: queue.progress,
              ),
            );
          }
        }

        queue.addListener(onQueueChanged);
        try {
          final queuedResult = await queue.enqueueSingle(
            summary: summary,
            detail: _detailsById[postId],
          );
          if (queuedResult == null) {
            throw ApiException(
              queue.wasCancelled
                  ? 'Download cancelled.'
                  : (queue.lastError ?? 'Download failed. Please try again.'),
              isCancelled: queue.wasCancelled,
            );
          }
          result = queuedResult;
        } finally {
          queue.removeListener(onQueueChanged);
        }
      } else {
        result = await _downloadService.downloadPost(
          summary: summary,
          detail: _detailsById[postId],
          onProgress: (progress) {
            if (_disposed) return;
            _setDownloadState(
              postId,
              PostDownloadState(
                status: PostDownloadStatus.downloading,
                progress: progress,
              ),
            );
          },
        );
      }
      if (_disposed) return const PostActionOutcome(PostActionStatus.ok);
      _setDownloadState(
        postId,
        PostDownloadState(
          status: PostDownloadStatus.completed,
          progress: 1.0,
          message: result.destinationDescription,
        ),
      );
      _recordSignal(UserSignalType.download, postId);
      return PostActionOutcome(
        PostActionStatus.ok,
        message: result.destinationDescription,
      );
    } on ApiException catch (error) {
      if (_disposed) {
        return PostActionOutcome(PostActionStatus.error, message: error.message);
      }
      _setDownloadState(
        postId,
        PostDownloadState(
          status: PostDownloadStatus.error,
          message: error.message,
        ),
      );
      return PostActionOutcome(PostActionStatus.error, message: error.message);
    }
  }

  /// Submits a full post edit (`PATCH /posts/{id}.json`), refreshes cached
  /// detail & related posts, and syncs the updated summary back to the grid.
  Future<PostActionOutcome> updatePost(
    int postId,
    PostUpdateRequest request,
  ) async {
    final account = _accountRepository.activeAccount;
    if (account == null || account.isAnonymous) {
      return const PostActionOutcome(
        PostActionStatus.requiresAuth,
        message: 'Sign in to edit posts.',
      );
    }

    final previousParentId = _detailsById[postId]?.parentId;
    try {
      final returned = await _apiClient.updatePost(
        account: account,
        postId: postId,
        request: request,
      );
      if (_disposed) return const PostActionOutcome(PostActionStatus.ok);

      final updatedDetail =
          returned ??
          await _apiClient.fetchPostDetail(account: account, postId: postId);
      if (_disposed) return const PostActionOutcome(PostActionStatus.ok);

      _detailsById[postId] = updatedDetail;
      PostViewCache.instance.putDetail(account, updatedDetail);
      _syncSummaryStats(
        postId: postId,
        score: updatedDetail.scoreTotal,
        favCount: updatedDetail.favCount,
        isFavorited: updatedDetail.isFavorited,
        fileUrl: updatedDetail.fileUrl,
        sampleUrl: updatedDetail.sampleUrl,
        rating: updatedDetail.rating,
      );

      if (updatedDetail.parentId != previousParentId) {
        if (updatedDetail.parentId != null ||
            updatedDetail.childIds.isNotEmpty) {
          await _loadRelatedPosts(updatedDetail);
        } else {
          _relatedById[postId] = const RelatedPostsState();
        }
      }
      _safeNotify();
      return const PostActionOutcome(
        PostActionStatus.ok,
        message: 'Post updated',
      );
    } on ApiException catch (error) {
      return PostActionOutcome(PostActionStatus.error, message: error.message);
    }
  }

  /// Approves a pending/flagged post (`POST /staff/post/approval.json`).
  Future<PostActionOutcome> approvePost(int postId) => _runModerationAction(
    postId,
    authMessage: 'Sign in to approve posts.',
    successMessage: 'Post approved',
    action: (account) =>
        _apiClient.approvePost(account: account, postId: postId),
  );

  /// Unapproves a post (`DELETE /staff/post/approval.json`).
  Future<PostActionOutcome> unapprovePost(int postId) => _runModerationAction(
    postId,
    authMessage: 'Sign in to unapprove posts.',
    successMessage: 'Post unapproved',
    action: (account) =>
        _apiClient.unapprovePost(account: account, postId: postId),
  );

  /// Disapproves a pending post (`POST /staff/post/disapprovals.json`).
  Future<PostActionOutcome> disapprovePost(
    int postId,
    String reason, {
    String? message,
  }) => _runModerationAction(
    postId,
    authMessage: 'Sign in to disapprove posts.',
    successMessage: 'Post disapproved',
    action: (account) => _apiClient.disapprovePost(
      account: account,
      postId: postId,
      reason: reason,
      message: message,
    ),
  );

  /// Deletes a post (`POST /staff/post/posts/{id}/delete.json`).
  Future<PostActionOutcome> deletePost(
    int postId,
    String reason, {
    bool moveFavorites = false,
    bool copySources = false,
    bool copyTags = false,
  }) => _runModerationAction(
    postId,
    authMessage: 'Sign in to delete posts.',
    successMessage: 'Post deleted',
    action: (account) => _apiClient.deletePost(
      account: account,
      postId: postId,
      reason: reason,
      moveFavorites: moveFavorites,
      copySources: copySources,
      copyTags: copyTags,
    ),
  );

  /// Restores a deleted post (`POST /staff/post/posts/{id}/undelete.json`).
  Future<PostActionOutcome> undeletePost(int postId) => _runModerationAction(
    postId,
    authMessage: 'Sign in to undelete posts.',
    successMessage: 'Post restored',
    action: (account) =>
        _apiClient.undeletePost(account: account, postId: postId),
  );

  Future<PostActionOutcome> _runModerationAction(
    int postId, {
    required String authMessage,
    required String successMessage,
    required Future<void> Function(SiteAccount account) action,
  }) async {
    final account = _accountRepository.activeAccount;
    if (account == null || account.isAnonymous) {
      return PostActionOutcome(
        PostActionStatus.requiresAuth,
        message: authMessage,
      );
    }
    if (_pendingModerationIds.contains(postId)) {
      return const PostActionOutcome(PostActionStatus.busy);
    }

    _pendingModerationIds.add(postId);
    _safeNotify();

    try {
      await action(account);
      PostViewCache.instance.invalidateDisapprovals(account, postId);
      PostViewCache.instance.invalidateFlags(account, postId);
      if (_disposed) return const PostActionOutcome(PostActionStatus.ok);
      await loadPost(postId, forceRefresh: true);
      return PostActionOutcome(PostActionStatus.ok, message: successMessage);
    } on ApiException catch (error) {
      return PostActionOutcome(PostActionStatus.error, message: error.message);
    } finally {
      _pendingModerationIds.remove(postId);
      _safeNotify();
    }
  }

  PostSummary? _findSummary(int postId) {
    for (final post in _posts) {
      if (post.id == postId) return post;
    }
    return null;
  }

  void _syncSummaryStats({
    required int postId,
    int? score,
    int? favCount,
    bool? isFavorited,
    String? fileUrl,
    String? sampleUrl,
    String? rating,
  }) {
    final index = _posts.indexWhere((post) => post.id == postId);
    if (index < 0) return;

    final current = _posts[index];
    final updated = PostSummary(
      id: current.id,
      fileExt: current.fileExt,
      width: current.width,
      height: current.height,
      duration: current.duration,
      previewUrl: current.previewUrl,
      previewWebp: current.previewWebp,
      sampleUrl: sampleUrl ?? current.sampleUrl,
      fileUrl: fileUrl ?? current.fileUrl,
      score: score ?? current.score,
      favCount: favCount ?? current.favCount,
      isFavorited: isFavorited ?? current.isFavorited,
      rating: rating ?? current.rating,
      isPending: _detailsById[postId]?.isPending ?? current.isPending,
      preloadedDetail: _detailsById[postId] ?? current.preloadedDetail,
    );
    _posts[index] = updated;
    final activeAccount = _accountRepository.activeAccount;
    if (activeAccount != null) {
      PostViewCache.instance.putPostSummaries(activeAccount, [updated]);
    }
    onPostUpdated?.call(updated);
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _accountRepository.removeListener(_onAccountChanged);
    for (final token in _detailCancelTokens.values) {
      token.cancel('Controller disposed');
    }
    _detailCancelTokens.clear();
    _downloadStatesNotifier.dispose();
    super.dispose();
  }
}
