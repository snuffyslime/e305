/// Native API helpers and models for e621/e926 community interactions:
/// Forum Post Votes, Forum Topic/Post mutations & search, Blip threading &
/// editing, DMail unread/filter mutations, and Saved Search updates/badges.
library;

import 'package:dio/dio.dart';

import '../accounts/site_account.dart';
import '../api/e621_api_client.dart';
import '../community/forum_models.dart';
import '../listings/site_listings_models.dart';

/// A single vote on a forum post (`GET /forum_posts/{id}/votes.json`).
///
/// Valid [score] values on e621/e926 are:
/// - `1`: Upvote
/// - `0`: Meh / Neutral
/// - `-1`: Downvote
/// - `2`: Flip (tag proposal / BUR flip vote)
class ForumPostVoteItem {
  const ForumPostVoteItem({
    required this.id,
    required this.forumPostId,
    required this.creatorId,
    this.creatorName,
    required this.score,
    this.createdAt,
  });

  final int id;
  final int forumPostId;
  final int creatorId;
  final String? creatorName;
  final int score;
  final DateTime? createdAt;

  bool get isUpvote => score == 1;
  bool get isMeh => score == 0;
  bool get isDownvote => score == -1;
  bool get isFlip => score == 2;

  String get displayCreatorName {
    final clean = creatorName?.trim();
    if (clean != null && clean.isNotEmpty) return clean;
    return creatorId > 0 ? 'User #$creatorId' : 'Unknown';
  }

  String get scoreLabel => switch (score) {
    1 => '+1 Upvote',
    0 => '0 Meh',
    -1 => '-1 Downvote',
    2 => 'Flip',
    _ => '$score',
  };

  ForumPostVoteItem copyWith({
    int? id,
    int? forumPostId,
    int? creatorId,
    String? creatorName,
    int? score,
    DateTime? createdAt,
  }) => ForumPostVoteItem(
    id: id ?? this.id,
    forumPostId: forumPostId ?? this.forumPostId,
    creatorId: creatorId ?? this.creatorId,
    creatorName: creatorName ?? this.creatorName,
    score: score ?? this.score,
    createdAt: createdAt ?? this.createdAt,
  );

  factory ForumPostVoteItem.fromJson(Map<String, dynamic> json) =>
      ForumPostVoteItem(
        id: _asInt(json['id']) ?? 0,
        forumPostId: _asInt(json['forum_post_id']) ?? 0,
        creatorId: _asInt(json['creator_id']) ?? 0,
        creatorName: _asOptStr(json['creator_name']),
        score: _asInt(json['score']) ?? 0,
        createdAt: _parseDate(json['created_at']),
      );
}

/// Detailed Blip model used for conversation threads, editing, and replies
/// (`GET /blips/{id}.json`, `GET /blips.json?search[response_to]=...`).
class BlipDetailItem {
  const BlipDetailItem({
    required this.id,
    this.creatorId,
    this.creatorName,
    required this.body,
    this.responseTo,
    this.isHidden = false,
    this.warningType,
    this.createdAt,
    this.updatedAt,
  });

  /// e621 allows non-admin authors to edit blips for 5 minutes after creation.
  static const Duration editWindow = Duration(minutes: 5);

  final int id;
  final int? creatorId;
  final String? creatorName;
  final String body;
  final int? responseTo;
  final bool isHidden;
  final String? warningType;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  String get displayCreatorName {
    final clean = creatorName?.trim();
    if (clean != null && clean.isNotEmpty) return clean;
    return creatorId != null && creatorId! > 0
        ? 'User #$creatorId'
        : 'Anonymous';
  }

  /// Remaining time inside the 5-minute edit window, or [Duration.zero] once
  /// expired, unavailable, or when marked with a staff warning.
  Duration editWindowRemaining({DateTime? now}) {
    if (isHidden) return Duration.zero;
    if (warningType != null && warningType!.trim().isNotEmpty) {
      return Duration.zero;
    }
    final created = createdAt;
    if (created == null) return Duration.zero;
    final current = (now ?? DateTime.now()).toUtc();
    final elapsed = current.difference(created.toUtc());
    if (elapsed.isNegative) return editWindow;
    final remaining = editWindow - elapsed;
    return remaining.isNegative ? Duration.zero : remaining;
  }

  BlipDetailItem copyWith({
    int? id,
    int? creatorId,
    String? creatorName,
    String? body,
    int? responseTo,
    bool? isHidden,
    String? warningType,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) => BlipDetailItem(
    id: id ?? this.id,
    creatorId: creatorId ?? this.creatorId,
    creatorName: creatorName ?? this.creatorName,
    body: body ?? this.body,
    responseTo: responseTo ?? this.responseTo,
    isHidden: isHidden ?? this.isHidden,
    warningType: warningType ?? this.warningType,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  factory BlipDetailItem.fromBlipItem(BlipItem item) => BlipDetailItem(
    id: item.id,
    creatorId: item.creatorId,
    creatorName: item.creatorName,
    body: item.body,
    responseTo: (item.responseTo != null && item.responseTo! > 0)
        ? item.responseTo
        : null,
    isHidden: item.isHidden,
    warningType: item.warningType,
    createdAt: item.createdAt,
  );

  BlipItem toBlipItem() => BlipItem(
    id: id,
    body: body,
    creatorId: creatorId,
    creatorName: creatorName,
    responseTo: responseTo,
    isHidden: isHidden,
    warningType: warningType,
    createdAt: createdAt,
  );

  factory BlipDetailItem.fromJson(Map<String, dynamic> json) {
    final rawResponseTo = _asInt(json['response_to']);
    return BlipDetailItem(
      id: _asInt(json['id']) ?? 0,
      creatorId: _asInt(json['creator_id']),
      creatorName: _asOptStr(json['creator_name']),
      body: _asStr(json['body']),
      responseTo: (rawResponseTo != null && rawResponseTo > 0)
          ? rawResponseTo
          : null,
      isHidden: json['is_hidden'] == true || json['is_deleted'] == true,
      warningType: _asOptStr(json['warning_type']),
      createdAt: _parseDate(json['created_at']),
      updatedAt: _parseDate(json['updated_at']),
    );
  }
}

/// Cached unread count across tracked saved searches (`GET /saved_searches/badge.json`).
class SavedSearchBadge {
  const SavedSearchBadge({required this.count, this.fresh = false});

  final int count;
  final bool fresh;

  factory SavedSearchBadge.fromJson(Map<String, dynamic> json) =>
      SavedSearchBadge(
        count: _asInt(json['count']) ?? 0,
        fresh: json['fresh'] == true,
      );
}

/// Typed native API wrapper for e621/e926 forum voting/subscriptions/editing,
/// threaded blips, DMail unread/filter tools, and saved search mutations.
class CommunityInteractionsApi {
  const CommunityInteractionsApi(this.client);

  final E621ApiClient client;

  static const Set<int> validForumVoteScores = {2, 1, 0, -1};

  // --- Forums ---

  /// Lists all votes cast on [forumPostId] (`GET /forum_posts/{id}/votes.json`).
  Future<List<ForumPostVoteItem>> fetchForumPostVotes({
    required SiteAccount account,
    required int forumPostId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/forum_posts/$forumPostId/votes.json',
      requireAuth: true,
      authErrorMessage: 'Sign in to view forum post votes.',
      cancelToken: cancelToken,
    );
    if (data is Map && data['forum_post_votes'] is List) {
      return _parseList(data['forum_post_votes'], ForumPostVoteItem.fromJson);
    }
    return _parseList(data, ForumPostVoteItem.fromJson);
  }

  /// Casts or updates the current user's vote on [forumPostId]
  /// (`POST /forum_posts/{id}/votes.json`).
  ///
  /// [score] must be one of `2` (Flip), `1` (Upvote), `0` (Meh), or `-1`
  /// (Downvote).
  Future<ForumPostVoteItem> voteForumPost({
    required SiteAccount account,
    required int forumPostId,
    required int score,
    CancelToken? cancelToken,
  }) async {
    if (!validForumVoteScores.contains(score)) {
      throw ArgumentError.value(
        score,
        'score',
        'Forum post vote score must be 2, 1, 0, or -1.',
      );
    }
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/forum_posts/$forumPostId/votes.json',
      formData: {'forum_post_vote[score]': '$score'},
      authErrorMessage: 'Sign in to vote on forum posts.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return ForumPostVoteItem.fromJson(Map<String, dynamic>.from(data));
    }
    return ForumPostVoteItem(
      id: 0,
      forumPostId: forumPostId,
      creatorId: 0,
      creatorName: account.username,
      score: score,
      createdAt: DateTime.now().toUtc(),
    );
  }

  /// Removes the current user's vote on [forumPostId]
  /// (`DELETE /forum_posts/{id}/votes.json`).
  Future<void> removeForumPostVote({
    required SiteAccount account,
    required int forumPostId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/forum_posts/$forumPostId/votes.json',
      authErrorMessage: 'Sign in to remove your forum vote.',
      cancelToken: cancelToken,
    );
  }

  /// Updates an existing forum topic (`PATCH /forum_topics/{id}.json`).
  Future<void> updateForumTopic({
    required SiteAccount account,
    required int topicId,
    String? title,
    String? body,
    int? originalPostId,
    int? categoryId,
    bool? isSticky,
    bool? isLocked,
    bool? doNotBump,
    CancelToken? cancelToken,
  }) async {
    final form = <String, dynamic>{
      if (title != null && title.trim().isNotEmpty)
        'forum_topic[title]': title.trim(),
      if (categoryId != null) 'forum_topic[category_id]': '$categoryId',
      if (isSticky != null) 'forum_topic[is_sticky]': isSticky ? 'true' : 'false',
      if (isLocked != null) 'forum_topic[is_locked]': isLocked ? 'true' : 'false',
      if (doNotBump != null)
        'forum_topic[do_not_bump]': doNotBump ? 'true' : 'false',
      if (originalPostId != null && originalPostId > 0)
        'forum_topic[original_post_attributes][id]': '$originalPostId',
      if (body != null && body.trim().isNotEmpty)
        'forum_topic[original_post_attributes][body]': body.trim(),
    };
    await client.mutateEndpointJson(
      account: account,
      method: 'PATCH',
      path: '/forum_topics/$topicId.json',
      formData: form,
      authErrorMessage: 'Sign in to edit forum topics.',
      cancelToken: cancelToken,
    );
  }

  /// Soft-hides a forum topic (`POST /forum_topics/{id}/hide.json`).
  Future<ForumTopic?> hideForumTopic({
    required SiteAccount account,
    required int topicId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/forum_topics/$topicId/hide.json',
      authErrorMessage: 'Sign in to hide forum topics.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return ForumTopic.fromJson(Map<String, dynamic>.from(data));
    }
    return null;
  }

  /// Subscribes to a forum topic (`POST /forum_topics/{id}/subscribe.json`).
  Future<ForumTopic?> subscribeForumTopic({
    required SiteAccount account,
    required int topicId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/forum_topics/$topicId/subscribe.json',
      authErrorMessage: 'Sign in to subscribe to forum topics.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return ForumTopic.fromJson(Map<String, dynamic>.from(data));
    }
    return null;
  }

  /// Unsubscribes from a forum topic (`POST /forum_topics/{id}/unsubscribe.json`).
  Future<ForumTopic?> unsubscribeForumTopic({
    required SiteAccount account,
    required int topicId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/forum_topics/$topicId/unsubscribe.json',
      authErrorMessage: 'Sign in to unsubscribe from forum topics.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return ForumTopic.fromJson(Map<String, dynamic>.from(data));
    }
    return null;
  }

  /// Marks all forum topics in [categoryId] as read
  /// (`POST /forum_topics/mark_all_as_read.json`).
  Future<void> markForumCategoryRead({
    required SiteAccount account,
    required int categoryId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/forum_topics/mark_all_as_read.json',
      formData: {'category_id': '$categoryId'},
      authErrorMessage: 'Sign in to mark forum categories as read.',
      cancelToken: cancelToken,
    );
  }

  /// Edits an existing forum post body (`PATCH /forum_posts/{id}.json`).
  Future<void> updateForumPost({
    required SiteAccount account,
    required int postId,
    required String body,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PATCH',
      path: '/forum_posts/$postId.json',
      formData: {'forum_post[body]': body.trim()},
      authErrorMessage: 'Sign in to edit forum posts.',
      cancelToken: cancelToken,
    );
  }

  /// Soft-hides a forum post (`POST /forum_posts/{id}/hide.json`).
  Future<ForumPost?> hideForumPost({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/forum_posts/$postId/hide.json',
      authErrorMessage: 'Sign in to hide forum posts.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return ForumPost.fromJson(Map<String, dynamic>.from(data));
    }
    return null;
  }

  /// Searches forum posts across topics (`GET /forum_posts.json`).
  Future<List<ForumPost>> searchForumPosts({
    required SiteAccount account,
    String? bodyMatches,
    String? creatorName,
    String? topicTitleMatches,
    int? topicCategoryId,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/forum_posts.json',
      queryParameters: {
        'page': page,
        'limit': limit,
        if (bodyMatches != null && bodyMatches.trim().isNotEmpty)
          'search[body_matches]': bodyMatches.trim(),
        if (creatorName != null && creatorName.trim().isNotEmpty)
          'search[creator_name]': creatorName.trim(),
        if (topicTitleMatches != null && topicTitleMatches.trim().isNotEmpty)
          'search[topic_title_matches]': topicTitleMatches.trim(),
        if (topicCategoryId != null && topicCategoryId > 0)
          'search[topic_category_id]': topicCategoryId,
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, ForumPost.fromJson);
  }

  // --- Blips ---

  /// Fetches a single blip by ID (`GET /blips/{id}.json`).
  Future<BlipDetailItem> fetchBlipById({
    required SiteAccount account,
    required int blipId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/blips/$blipId.json',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return BlipDetailItem.fromJson(Map<String, dynamic>.from(data));
    }
    throw ApiException('Blip #$blipId was not found.', statusCode: 404);
  }

  /// Lists direct replies to [responseToId]
  /// (`GET /blips.json?search[response_to]=$responseToId`).
  Future<List<BlipDetailItem>> fetchBlipReplies({
    required SiteAccount account,
    required int responseToId,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/blips.json',
      queryParameters: {
        'search[response_to]': responseToId,
        'page': page,
        'limit': limit,
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, BlipDetailItem.fromJson);
  }

  /// Creates a blip or threaded blip reply (`POST /blips.json`).
  Future<BlipDetailItem> createBlip({
    required SiteAccount account,
    required String body,
    int? responseTo,
    CancelToken? cancelToken,
  }) async {
    final trimmed = body.trim();
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/blips.json',
      formData: {
        'blip[body]': trimmed,
        if (responseTo != null && responseTo > 0)
          'blip[response_to]': '$responseTo',
      },
      authErrorMessage: 'Sign in to post a blip.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return BlipDetailItem.fromJson(Map<String, dynamic>.from(data));
    }
    return BlipDetailItem(
      id: 0,
      creatorName: account.username,
      body: trimmed,
      responseTo: (responseTo != null && responseTo > 0) ? responseTo : null,
      createdAt: DateTime.now().toUtc(),
    );
  }

  /// Edits a blip body within the 5-minute window (`PATCH /blips/{id}.json`).
  Future<void> updateBlip({
    required SiteAccount account,
    required int blipId,
    required String body,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PATCH',
      path: '/blips/$blipId.json',
      formData: {'blip[body]': body.trim()},
      authErrorMessage: 'Sign in to edit blips.',
      cancelToken: cancelToken,
    );
  }

  /// Soft-deletes a blip (`POST /blips/{id}/delete.json`).
  ///
  /// e621 responds with `302` on success, so redirects are accepted without
  /// following HTML redirect targets.
  Future<void> deleteBlip({
    required SiteAccount account,
    required int blipId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/blips/$blipId/delete.json',
      authErrorMessage: 'Sign in to delete blips.',
      followRedirects: false,
      acceptRedirectAsSuccess: true,
      cancelToken: cancelToken,
    );
  }

  // --- DMails ---

  /// Marks a DMail back to unread (`PUT /dmails/{id}/mark_as_unread.json`).
  Future<void> markDmailUnread({
    required SiteAccount account,
    required int dmailId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PUT',
      path: '/dmails/$dmailId/mark_as_unread.json',
      authErrorMessage: 'Sign in to manage DMails.',
      cancelToken: cancelToken,
    );
  }

  /// Updates the user's DMail mute filter (`PATCH /maintenance/user/dmail_filter.json`).
  Future<void> updateDmailFilter({
    required SiteAccount account,
    required int dmailId,
    required String words,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PATCH',
      path: '/maintenance/user/dmail_filter.json',
      formData: {
        'dmail_id': '$dmailId',
        'dmail_filter[words]': words.trim(),
      },
      authErrorMessage: 'Sign in to update your DMail filter.',
      cancelToken: cancelToken,
    );
  }

  // --- Saved Searches ---

  /// Updates a saved search's query, name, or tracked flag
  /// (`PATCH /saved_searches/{id}.json`).
  Future<SavedSearchItem> updateSavedSearch({
    required SiteAccount account,
    required int id,
    String? query,
    String? name,
    bool? isTracked,
    CancelToken? cancelToken,
  }) async {
    final form = <String, dynamic>{
      if (query != null) 'saved_search[query]': query.trim(),
      if (name != null) 'saved_search[name]': name.trim(),
      if (isTracked != null)
        'saved_search[is_tracked]': isTracked ? 'true' : 'false',
    };
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'PATCH',
      path: '/saved_searches/$id.json',
      formData: form,
      authErrorMessage: 'Sign in to update saved searches.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return SavedSearchItem.fromJson(Map<String, dynamic>.from(data));
    }
    return SavedSearchItem(
      id: id,
      query: query?.trim() ?? '',
      name: name?.trim() ?? '',
      isTracked: isTracked ?? false,
    );
  }

  /// Marks all tracked saved searches as seen
  /// (`POST /saved_searches/mark_all_seen.json`).
  Future<void> markAllSavedSearchesSeen({
    required SiteAccount account,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/saved_searches/mark_all_seen.json',
      authErrorMessage: 'Sign in to manage saved searches.',
      cancelToken: cancelToken,
    );
  }

  /// Reads the cached unread badge across tracked saved searches
  /// (`GET /saved_searches/badge.json`).
  Future<SavedSearchBadge> fetchSavedSearchBadge({
    required SiteAccount account,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/saved_searches/badge.json',
      requireAuth: true,
      authErrorMessage: 'Sign in to view saved search badge.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return SavedSearchBadge.fromJson(Map<String, dynamic>.from(data));
    }
    return const SavedSearchBadge(count: 0, fresh: false);
  }

  static List<T> _parseList<T>(
    dynamic data,
    T Function(Map<String, dynamic>) parser,
  ) {
    if (data is! List) return const [];
    return [
      for (final item in data)
        if (item is Map) parser(Map<String, dynamic>.from(item)),
    ];
  }
}

int? _asInt(Object? raw) {
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  if (raw is String) return int.tryParse(raw.trim());
  return null;
}

String _asStr(Object? raw) => raw is String ? raw.trim() : '';

String? _asOptStr(Object? raw) {
  if (raw is! String) return null;
  final trimmed = raw.trim();
  return trimmed.isEmpty ? null : trimmed;
}

DateTime? _parseDate(Object? raw) {
  if (raw is! String || raw.trim().isEmpty) return null;
  return DateTime.tryParse(raw.trim());
}
