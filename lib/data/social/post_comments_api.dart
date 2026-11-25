import 'dart:collection';

import 'package:dio/dio.dart';

import '../accounts/site_account.dart';
import '../api/e621_api_client.dart';
import '../api/rate_limiter.dart';

/// In-memory LRU cache of fetched/prefetched comments per `(host, user, postId)`.
///
/// Allows `SearchScreen` and `PostViewerScreen` to prefetch comments before the
/// user taps a post (or swipes to the next post) so `PostCommentsSection`
/// displays comments immediately without a loading spinner or duplicate API
/// calls.
class PostCommentsCache {
  PostCommentsCache._();

  static final PostCommentsCache instance = PostCommentsCache._();

  static const int maxEntries = 250;

  final LinkedHashMap<String, List<PostCommentItem>> _entries =
      LinkedHashMap<String, List<PostCommentItem>>();

  String _keyFor(SiteAccount account, int postId) =>
      '${account.host}|${account.username ?? ''}|$postId';

  bool contains(SiteAccount account, int postId) =>
      _entries.containsKey(_keyFor(account, postId));

  List<PostCommentItem>? get(SiteAccount account, int postId) {
    final key = _keyFor(account, postId);
    final hit = _entries.remove(key);
    if (hit == null) return null;
    _entries[key] = hit;
    return hit;
  }

  void put(SiteAccount account, int postId, List<PostCommentItem> comments) {
    if (postId <= 0) return;
    final key = _keyFor(account, postId);
    _entries.remove(key);
    _entries[key] = List<PostCommentItem>.unmodifiable(comments);
    while (_entries.length > maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }

  void invalidate(SiteAccount account, int postId) {
    _entries.remove(_keyFor(account, postId));
  }

  void clear() {
    _entries.clear();
  }
}

/// Full representation of an e621/e926 post comment (`Comment` schema).
class PostCommentItem {
  const PostCommentItem({
    required this.id,
    required this.postId,
    this.creatorId,
    this.creatorName,
    required this.body,
    this.score = 0,
    this.isHidden = false,
    this.isSticky = false,
    this.doNotBumpPost = false,
    this.warningType,
    this.warningUserId,
    this.createdAt,
    this.updatedAt,
    this.updaterId,
    this.updaterName,
    this.userVote,
  });

  final int id;
  final int postId;
  final int? creatorId;
  final String? creatorName;
  final String body;
  final int score;
  final bool isHidden;
  final bool isSticky;
  final bool doNotBumpPost;
  final String? warningType;
  final int? warningUserId;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final int? updaterId;
  final String? updaterName;

  /// Signed-in user's vote direction on this comment (`1`, `-1`, or `null`).
  final int? userVote;

  /// Displayable author label with graceful fallback when name is absent.
  String get displayAuthor {
    final name = creatorName?.trim();
    if (name != null && name.isNotEmpty) return name;
    if (creatorId != null && creatorId! > 0) return 'User #$creatorId';
    return 'Anonymous';
  }

  /// Whether the comment has been edited meaningfully after creation.
  bool get isEdited {
    if (createdAt == null || updatedAt == null) return false;
    return updatedAt!.difference(createdAt!).abs() > const Duration(seconds: 1);
  }

  /// Whether a moderator warning/record/ban badge is attached to this comment.
  bool get hasWarning => warningType != null && warningType!.trim().isNotEmpty;

  /// Returns `true` if this comment was authored by the signed-in [account].
  bool isOwnedBy(SiteAccount? account) {
    if (account == null || account.isAnonymous) return false;
    final author = creatorName?.trim().toLowerCase();
    final username = account.username?.trim().toLowerCase();
    if (author == null || author.isEmpty || username == null || username.isEmpty) {
      return false;
    }
    return author == username;
  }

  /// Formats this comment as a canonical e621 DText quote block.
  String toQuoteDText() {
    final author = displayAuthor;
    final attribution = (creatorId != null && creatorId! > 0)
        ? '"$author":/users/$creatorId said:'
        : '$author said:';
    return '[quote]$attribution\n${body.trim()}\n[/quote]';
  }

  PostCommentItem copyWith({
    int? id,
    int? postId,
    int? creatorId,
    String? creatorName,
    String? body,
    int? score,
    bool? isHidden,
    bool? isSticky,
    bool? doNotBumpPost,
    String? warningType,
    int? warningUserId,
    DateTime? createdAt,
    DateTime? updatedAt,
    int? updaterId,
    String? updaterName,
    int? userVote,
    bool clearUserVote = false,
  }) {
    return PostCommentItem(
      id: id ?? this.id,
      postId: postId ?? this.postId,
      creatorId: creatorId ?? this.creatorId,
      creatorName: creatorName ?? this.creatorName,
      body: body ?? this.body,
      score: score ?? this.score,
      isHidden: isHidden ?? this.isHidden,
      isSticky: isSticky ?? this.isSticky,
      doNotBumpPost: doNotBumpPost ?? this.doNotBumpPost,
      warningType: warningType ?? this.warningType,
      warningUserId: warningUserId ?? this.warningUserId,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      updaterId: updaterId ?? this.updaterId,
      updaterName: updaterName ?? this.updaterName,
      userVote: clearUserVote ? null : (userVote ?? this.userVote),
    );
  }

  factory PostCommentItem.fromJson(Map<String, dynamic> json) {
    return PostCommentItem(
      id: _asInt(json['id']) ?? 0,
      postId: _asInt(json['post_id']) ?? 0,
      creatorId: _asInt(json['creator_id']),
      creatorName: _asOptStr(json['creator_name']),
      body: _asStr(json['body']),
      score: _asInt(json['score']) ?? 0,
      isHidden: json['is_hidden'] == true,
      isSticky: json['is_sticky'] == true,
      doNotBumpPost: json['do_not_bump_post'] == true,
      warningType: _asOptStr(json['warning_type']),
      warningUserId: _asInt(json['warning_user_id']),
      createdAt: _parseDate(json['created_at']),
      updatedAt: _parseDate(json['updated_at']),
      updaterId: _asInt(json['updater_id']),
      updaterName: _asOptStr(json['updater_name']),
      userVote: _parseUserVote(
        json['vote'] ?? json['user_vote'] ?? json['our_score'],
      ),
    );
  }
}

/// Response returned by `POST /comments/{id}/votes.json`.
class CommentVoteResult {
  const CommentVoteResult({
    required this.score,
    required this.ourScore,
  });

  final int score;
  final int ourScore;

  /// Normalized user vote (`1`, `-1`, or `null` when unvoted).
  int? get normalizedUserVote {
    if (ourScore > 0) return 1;
    if (ourScore < 0) return -1;
    return null;
  }

  factory CommentVoteResult.fromJson(Map<String, dynamic> json) {
    return CommentVoteResult(
      score: _asInt(json['score']) ?? 0,
      ourScore: _asInt(json['our_score']) ?? 0,
    );
  }
}

/// Native e621/e926 API client for reading, posting, editing, hiding, and
/// voting on comments via [E621ApiClient].
class PostCommentsApi {
  const PostCommentsApi(this.client);

  final E621ApiClient client;

  static final Map<String, Object> _inFlightPrefetchKeys = <String, Object>{};

  static bool _isInFlightActive(String key) {
    final existing = _inFlightPrefetchKeys[key];
    if (existing == null) return false;
    if (existing is CancelToken && existing.isCancelled) return false;
    return true;
  }

  static void _releaseInFlight(List<String> keys, Object guard) {
    for (final key in keys) {
      if (identical(_inFlightPrefetchKeys[key], guard)) {
        _inFlightPrefetchKeys.remove(key);
      }
    }
  }

  /// Batch-prefetches comments for [postIds] in chunks of up to 20 posts per
  /// `GET /comments.json?group_by=comment&search[post_id]=...` call and stores
  /// the results in [PostCommentsCache.instance].
  ///
  /// When [maxPosts] is provided, caps the uncached posts to prefetch (preserving
  /// top-of-page order). Skips any post IDs already cached or currently in
  /// flight. Swallows transient/cancellation errors so background preloading
  /// never disrupts UI.
  Future<void> prefetchCommentsForPosts({
    required SiteAccount account,
    required Iterable<int> postIds,
    CancelToken? cancelToken,
    int batchSize = 20,
    int? maxPosts,
    ApiRequestPriority priority = ApiRequestPriority.low,
  }) async {
    if ((cancelToken?.isCancelled ?? false) ||
        (maxPosts != null && maxPosts <= 0)) {
      return;
    }
    final cache = PostCommentsCache.instance;
    final pending = <int>[];
    final seen = <int>{};
    for (final id in postIds) {
      if (id <= 0 || !seen.add(id)) continue;
      if (cache.contains(account, id)) continue;
      final inFlightKey = '${account.host}|${account.username ?? ''}|$id';
      if (_isInFlightActive(inFlightKey)) continue;
      pending.add(id);
      if (maxPosts != null && pending.length >= maxPosts) break;
    }
    if (pending.isEmpty) return;

    final clampedBatchSize = batchSize.clamp(1, 40);
    final batches = <List<int>>[];
    for (var offset = 0; offset < pending.length; offset += clampedBatchSize) {
      batches.add(
        pending.sublist(
          offset,
          (offset + clampedBatchSize).clamp(0, pending.length),
        ),
      );
    }

    await Future.wait(
      batches.map(
        (batch) => _prefetchCommentBatch(
          account: account,
          batch: batch,
          cache: cache,
          cancelToken: cancelToken,
          priority: priority,
        ),
      ),
    );
  }

  Future<void> _prefetchCommentBatch({
    required SiteAccount account,
    required List<int> batch,
    required PostCommentsCache cache,
    required CancelToken? cancelToken,
    required ApiRequestPriority priority,
  }) async {
    if (cancelToken?.isCancelled ?? false) return;
    final batchKeys = [
      for (final id in batch)
        '${account.host}|${account.username ?? ''}|$id',
    ];
    final guard = cancelToken ?? Object();
    for (final key in batchKeys) {
      _inFlightPrefetchKeys[key] = guard;
    }
    try {
      final data = await client.getEndpointJson(
        account: account,
        path: '/comments.json',
        queryParameters: {
          'group_by': 'comment',
          'search[post_id]': batch.join(','),
          'search[order]': 'id_asc',
          'limit': 320,
        },
        cancelToken: cancelToken,
        priority: priority,
      );
      if (cancelToken?.isCancelled ?? false) return;
      final List<PostCommentItem> fetched;
      if (data is List) {
        fetched = _parseCommentList(data);
      } else if (data is Map && data['comments'] is List) {
        fetched = _parseCommentList(data['comments']);
      } else {
        fetched = const [];
      }

      // Only cache when the response did not hit the 320-comment cap; since
      // search[order]=id_asc interleaves comments across posts, a capped
      // response can truncate any post's comment list.
      if (fetched.length < 320) {
        final grouped = <int, List<PostCommentItem>>{
          for (final id in batch) id: <PostCommentItem>[],
        };
        for (final comment in fetched) {
          grouped[comment.postId]?.add(comment);
        }
        for (final id in batch) {
          cache.put(account, id, grouped[id] ?? const <PostCommentItem>[]);
        }
      }
    } catch (_) {
      // Ignore background prefetch errors; individual post opens still retry.
    } finally {
      _releaseInFlight(batchKeys, guard);
    }
  }

  /// Fetches comments for a specific post via `GET /posts/{postId}/comments.json`.
  ///
  /// Handles both raw JSON array responses and `{comments: [...]}` wrappers.
  /// If a site returns a non-list HTML wrapper (e.g. `DTextResponse` without a
  /// `comments` key), falls back cleanly to `GET /comments.json?group_by=comment`.
  Future<List<PostCommentItem>> fetchPostComments({
    required SiteAccount account,
    required int postId,
    int page = 1,
    int limit = 50,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/posts/$postId/comments.json',
      queryParameters: {
        'page': page,
        'limit': limit,
      },
      cancelToken: cancelToken,
    );
    if (data is List) {
      return _parseCommentList(data);
    }
    if (data is Map) {
      if (data['comments'] is List) {
        return _parseCommentList(data['comments']);
      }
      if (data.containsKey('html')) {
        return fetchComments(
          account: account,
          groupBy: 'comment',
          postId: postId,
          order: 'id_asc',
          page: page,
          limit: limit,
          cancelToken: cancelToken,
        );
      }
    }
    return const [];
  }

  /// Searches or lists comments via `GET /comments.json`.
  Future<List<PostCommentItem>> fetchComments({
    required SiteAccount account,
    String groupBy = 'comment',
    int? postId,
    String? creatorName,
    String? bodyMatches,
    String? postTagsMatch,
    String order = 'id_desc',
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/comments.json',
      queryParameters: {
        'group_by': groupBy,
        'page': page,
        'limit': limit,
        if (order.trim().isNotEmpty) 'search[order]': order.trim(),
        if (postId != null && postId > 0) 'search[post_id]': postId,
        if (creatorName != null && creatorName.trim().isNotEmpty)
          'search[creator_name]': creatorName.trim(),
        if (bodyMatches != null && bodyMatches.trim().isNotEmpty)
          'search[body_matches]': bodyMatches.trim(),
        if (postTagsMatch != null && postTagsMatch.trim().isNotEmpty)
          'search[post_tags_match]': postTagsMatch.trim(),
      },
      cancelToken: cancelToken,
    );
    if (data is Map && data['comments'] is List) {
      return _parseCommentList(data['comments']);
    }
    return _parseCommentList(data);
  }

  /// Fetches a single comment by ID via `GET /comments/{commentId}.json`.
  Future<PostCommentItem> fetchCommentById({
    required SiteAccount account,
    required int commentId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/comments/$commentId.json',
      cancelToken: cancelToken,
    );
    final parsed = _parseSingleComment(data);
    if (parsed != null) return parsed;
    throw const ApiException('Unexpected comment response format.');
  }

  /// Creates a new comment on [postId] via `POST /comments.json`.
  Future<PostCommentItem> createComment({
    required SiteAccount account,
    required int postId,
    required String body,
    bool doNotBumpPost = false,
    CancelToken? cancelToken,
  }) async {
    final trimmed = body.trim();
    if (trimmed.isEmpty) {
      throw const ApiException('Comment cannot be empty.');
    }
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/comments.json',
      formData: {
        'comment[post_id]': '$postId',
        'comment[body]': trimmed,
        'comment[do_not_bump_post]': doNotBumpPost ? 'true' : 'false',
      },
      authErrorMessage: 'Sign in to post a comment.',
      cancelToken: cancelToken,
    );
    final parsed = _parseSingleComment(data);
    if (parsed != null) return parsed;
    return PostCommentItem(
      id: 0,
      postId: postId,
      creatorName: account.username,
      body: trimmed,
      doNotBumpPost: doNotBumpPost,
      createdAt: DateTime.now().toUtc(),
    );
  }

  /// Updates an existing comment via `PATCH /comments/{commentId}.json`.
  ///
  /// Returns the updated [PostCommentItem] when returned by the server, or
  /// `null` for `204 No Content` responses.
  Future<PostCommentItem?> updateComment({
    required SiteAccount account,
    required int commentId,
    required String body,
    CancelToken? cancelToken,
  }) async {
    final trimmed = body.trim();
    if (trimmed.isEmpty) {
      throw const ApiException('Comment cannot be empty.');
    }
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'PATCH',
      path: '/comments/$commentId.json',
      formData: {
        'comment[body]': trimmed,
      },
      authErrorMessage: 'Sign in to edit your comment.',
      cancelToken: cancelToken,
    );
    return _parseSingleComment(data);
  }

  /// Hides a comment via `POST /comments/{commentId}/hide.json`.
  Future<PostCommentItem?> hideComment({
    required SiteAccount account,
    required int commentId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/comments/$commentId/hide.json',
      authErrorMessage: 'Sign in to hide this comment.',
      cancelToken: cancelToken,
    );
    return _parseSingleComment(data);
  }

  /// Votes up (`score: 1`) or down (`score: -1`) on a comment via
  /// `POST /comments/{commentId}/votes.json`.
  ///
  /// When [noUnvote] is `false` (default), sending the same [score] again
  /// unvotes the comment and returns `ourScore: 0`.
  Future<CommentVoteResult> voteComment({
    required SiteAccount account,
    required int commentId,
    required int score,
    bool noUnvote = false,
    CancelToken? cancelToken,
  }) async {
    if (score != 1 && score != -1) {
      throw ArgumentError.value(score, 'score', 'Vote score must be 1 or -1.');
    }
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/comments/$commentId/votes.json',
      queryParameters: {
        'score': score,
        'no_unvote': noUnvote,
      },
      authErrorMessage: 'Sign in to vote on comments.',
      cancelToken: cancelToken,
    );
    if (data is Map<String, dynamic>) {
      return CommentVoteResult.fromJson(data);
    }
    if (data is Map) {
      return CommentVoteResult.fromJson(Map<String, dynamic>.from(data));
    }
    throw const ApiException('Unexpected comment vote response format.');
  }

  /// Explicitly deletes the signed-in user's vote on [commentId] via
  /// `DELETE /comments/{commentId}/votes.json`.
  Future<void> removeCommentVote({
    required SiteAccount account,
    required int commentId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/comments/$commentId/votes.json',
      authErrorMessage: 'Sign in to remove your comment vote.',
      cancelToken: cancelToken,
    );
  }

  static List<PostCommentItem> _parseCommentList(dynamic raw) {
    if (raw is! List) return const [];
    final items = <PostCommentItem>[];
    for (final entry in raw) {
      if (entry is Map) {
        items.add(PostCommentItem.fromJson(Map<String, dynamic>.from(entry)));
      }
    }
    return items;
  }

  static PostCommentItem? _parseSingleComment(dynamic raw) {
    if (raw is! Map) return null;
    if (raw['comment'] is Map) {
      return PostCommentItem.fromJson(
        Map<String, dynamic>.from(raw['comment'] as Map),
      );
    }
    if (raw.containsKey('id') || raw.containsKey('body')) {
      return PostCommentItem.fromJson(Map<String, dynamic>.from(raw));
    }
    return null;
  }
}

int? _asInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

String _asStr(dynamic value) => value == null ? '' : '$value';

String? _asOptStr(dynamic value) {
  if (value == null) return null;
  final s = '$value'.trim();
  return s.isEmpty ? null : s;
}

DateTime? _parseDate(dynamic value) {
  if (value is String && value.trim().isNotEmpty) {
    return DateTime.tryParse(value.trim());
  }
  return null;
}

int? _parseUserVote(dynamic value) {
  final parsed = _asInt(value);
  if (parsed == null || parsed == 0) return null;
  return parsed > 0 ? 1 : -1;
}
