import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;

import '../accounts/site_account.dart';
import '../accounts/site_user_settings.dart';
import '../accounts/user_permissions.dart';
import '../community/forum_models.dart';
import '../followed_tags/followed_tag.dart';
import '../posts/post_detail.dart';
import '../posts/post_summary.dart';
import '../security/network_security.dart';
import '../uploads/post_upload_models.dart';
import '../uploads/upload_url_rules.dart';
import 'rate_limiter.dart';

/// Form payload for `PATCH /posts/{id}.json`.
class PostUpdateRequest {
  const PostUpdateRequest({
    this.tagString,
    this.oldTagString,
    this.tagStringDiff,
    this.rating,
    this.oldRating,
    this.description,
    this.oldDescription,
    this.source,
    this.oldSource,
    this.sourceDiff,
    this.parentId,
    this.oldParentId,
    this.clearParent = false,
    this.editReason,
    this.lockedTags,
    this.bgColor,
    this.isRatingLocked,
    this.isNoteLocked,
    this.isStatusLocked,
    this.isCommentLocked,
    this.isCommentDisabled,
    this.hideFromAnonymous,
    this.hideFromSearchEngines,
    this.hideFavoritesList,
  });

  final String? tagString;
  final String? oldTagString;
  final String? tagStringDiff;
  final String? rating;
  final String? oldRating;
  final String? description;
  final String? oldDescription;
  final String? source;
  final String? oldSource;
  final String? sourceDiff;
  final int? parentId;
  final int? oldParentId;
  final bool clearParent;
  final String? editReason;

  // Staff-only fields (only set when signed-in user is Staff+).
  final String? lockedTags;
  final String? bgColor;
  final bool? isRatingLocked;
  final bool? isNoteLocked;
  final bool? isStatusLocked;
  final bool? isCommentLocked;
  final bool? isCommentDisabled;
  final bool? hideFromAnonymous;
  final bool? hideFromSearchEngines;
  final bool? hideFavoritesList;

  bool get isEmpty => toFormFields().isEmpty;

  Map<String, String> toFormFields() {
    final fields = <String, String>{};
    if (tagString != null) {
      fields['post[tag_string]'] = tagString!;
      if (oldTagString != null) {
        fields['post[old_tag_string]'] = oldTagString!;
      }
    }
    final trimmedTagDiff = tagStringDiff?.trim();
    if (trimmedTagDiff != null && trimmedTagDiff.isNotEmpty) {
      fields['post[tag_string_diff]'] = trimmedTagDiff;
    }
    if (rating != null) {
      fields['post[rating]'] = rating!;
      if (oldRating != null) {
        fields['post[old_rating]'] = oldRating!;
      }
    }
    if (description != null) {
      fields['post[description]'] = description!;
      if (oldDescription != null) {
        fields['post[old_description]'] = oldDescription!;
      }
    }
    if (source != null) {
      fields['post[source]'] = source!;
      if (oldSource != null) {
        fields['post[old_source]'] = oldSource!;
      }
    }
    final trimmedSourceDiff = sourceDiff?.trim();
    if (trimmedSourceDiff != null && trimmedSourceDiff.isNotEmpty) {
      fields['post[source_diff]'] = trimmedSourceDiff;
    }
    if (clearParent) {
      fields['post[parent_id]'] = '';
      if (oldParentId != null) {
        fields['post[old_parent_id]'] = '$oldParentId';
      }
    } else if (parentId != null) {
      fields['post[parent_id]'] = '$parentId';
      if (oldParentId != null) {
        fields['post[old_parent_id]'] = '$oldParentId';
      }
    }
    final reason = editReason?.trim();
    if (reason != null && reason.isNotEmpty) {
      fields['post[edit_reason]'] = reason;
    }
    if (lockedTags != null) {
      fields['post[locked_tags]'] = lockedTags!;
    }
    if (bgColor != null) {
      fields['post[bg_color]'] = bgColor!;
    }
    if (isRatingLocked != null) {
      fields['post[is_rating_locked]'] = isRatingLocked! ? 'true' : 'false';
    }
    if (isNoteLocked != null) {
      fields['post[is_note_locked]'] = isNoteLocked! ? 'true' : 'false';
    }
    if (isStatusLocked != null) {
      fields['post[is_status_locked]'] = isStatusLocked! ? 'true' : 'false';
    }
    if (isCommentLocked != null) {
      fields['post[is_comment_locked]'] = isCommentLocked! ? 'true' : 'false';
    }
    if (isCommentDisabled != null) {
      fields['post[is_comment_disabled]'] =
          isCommentDisabled! ? 'true' : 'false';
    }
    if (hideFromAnonymous != null) {
      fields['post[hide_from_anonymous]'] =
          hideFromAnonymous! ? 'true' : 'false';
    }
    if (hideFromSearchEngines != null) {
      fields['post[hide_from_search_engines]'] =
          hideFromSearchEngines! ? 'true' : 'false';
    }
    if (hideFavoritesList != null) {
      fields['post[hide_favorites_list]'] =
          hideFavoritesList! ? 'true' : 'false';
    }
    return fields;
  }
}

/// Tag record returned by `GET /tags.json`.
class E621TagInfo {
  const E621TagInfo({
    required this.id,
    required this.name,
    required this.category,
    required this.postCount,
    required this.isLocked,
  });

  final int id;
  final String name;
  final int category;
  final int postCount;
  final bool isLocked;

  PostTagCategory get tagCategory => PostTagCategory.fromApiId(category);

  factory E621TagInfo.fromJson(Map<String, dynamic> json) {
    return E621TagInfo(
      id: _asInt(json['id']) ?? 0,
      name: _asString(json['name']) ?? '',
      category: _asInt(json['category']) ?? 0,
      postCount: _asInt(json['post_count']) ?? 0,
      isLocked: json['is_locked'] == true,
    );
  }
}

/// Wiki page summary returned by `GET /wiki_pages.json`.
class WikiPageSummary {
  const WikiPageSummary({
    required this.id,
    required this.title,
    required this.body,
    this.otherNames = const [],
    this.categoryName,
  });

  final int id;
  final String title;
  final String body;
  final List<String> otherNames;
  final String? categoryName;

  static final RegExp _headingPrefixRe = RegExp(
    r'^h[1-6]\.\s*',
    multiLine: true,
  );
  static final RegExp _wikiPipeLinkRe = RegExp(r'\[\[([^|\]]+)\|([^\]]+)\]\]');
  static final RegExp _wikiLinkRe = RegExp(r'\[\[([^\]]+)\]\]');
  static final RegExp _externalLinkRe = RegExp(r'"([^"]+)":https?://\S+');
  static final RegExp _thumbRefRe = RegExp(
    r'thumb\s*#\d+',
    caseSensitive: false,
  );
  static final RegExp _dtextTagRe = RegExp(r'\[/?[a-zA-Z0-9_]+(?:=[^\]]*)?\]');
  static final RegExp _whitespaceRe = RegExp(r'\s+');

  /// Clean, plain-text 1-2 sentence excerpt stripped of e621 DText markup.
  String get plainExcerpt {
    var text = body;
    // Drop heading prefixes like "h4. Overview"
    text = text.replaceAll(_headingPrefixRe, '');
    // Replace wiki links [[target|label]] -> label, [[target]] -> target
    text = text.replaceAllMapped(_wikiPipeLinkRe, (m) => m.group(2) ?? '');
    text = text.replaceAllMapped(
      _wikiLinkRe,
      (m) => (m.group(1) ?? '').replaceAll('_', ' '),
    );
    // Replace external links "label":https://... -> label
    text = text.replaceAllMapped(_externalLinkRe, (m) => m.group(1) ?? '');
    // Strip thumb #123, post #123, and [tag]...[/tag] DText wrappers
    text = text.replaceAll(_thumbRefRe, '');
    text = text.replaceAll(_dtextTagRe, '');
    // Collapse whitespace and grab first concise summary snippet.
    text = text.replaceAll(_whitespaceRe, ' ').trim();
    if (text.length > 180) {
      final cut = text.lastIndexOf(' ', 175);
      text = '${text.substring(0, cut > 60 ? cut : 175).trimRight()}…';
    }
    return text;
  }

  factory WikiPageSummary.fromJson(Map<String, dynamic> json) {
    final rawOther = json['other_names'];
    final otherNames = <String>[
      if (rawOther is List)
        for (final entry in rawOther)
          if (entry is String && entry.trim().isNotEmpty) entry.trim(),
    ];
    final rawCategory = json['category_name'];
    final categoryName = rawCategory?.toString();
    return WikiPageSummary(
      id: _asInt(json['id']) ?? 0,
      title: _asString(json['title']) ?? '',
      body: _asString(json['body']) ?? '',
      otherNames: otherNames,
      categoryName: categoryName,
    );
  }
}

/// Daily database export entry returned by `GET /db_exports.json`.
class DbExportEntry {
  const DbExportEntry({
    required this.name,
    required this.fileName,
    required this.fileSize,
    required this.checksum,
    required this.updatedAt,
    required this.url,
  });

  final String name;
  final String fileName;
  final int fileSize;
  final String checksum;
  final DateTime? updatedAt;
  final String url;

  factory DbExportEntry.fromJson(Map<String, dynamic> json) {
    final rawUpdated = json['updated_at'];
    return DbExportEntry(
      name: _asString(json['name']) ?? '',
      fileName: _asString(json['file_name']) ?? '',
      fileSize: _asInt(json['file_size']) ?? 0,
      checksum: _asString(json['checksum']) ?? '',
      updatedAt: rawUpdated is String ? DateTime.tryParse(rawUpdated) : null,
      url: _asString(json['url']) ?? '',
    );
  }
}

int? _asInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

String? _asString(dynamic value) => value is String ? value : null;

/// User-friendly error thrown by [E621ApiClient].
class ApiException implements Exception {
  const ApiException(
    this.message, {
    this.statusCode,
    this.isRateLimited = false,
    this.isUnauthorized = false,
    this.isCancelled = false,
  });

  final String message;
  final int? statusCode;
  final bool isRateLimited;
  final bool isUnauthorized;
  final bool isCancelled;

  @override
  String toString() => 'ApiException($statusCode): $message';
}

/// Native e621-compatible JSON API client powered by [Dio].
class E621ApiClient {
  E621ApiClient({
    Dio? dio,
    ApiRateLimiter? rateLimiter,
    this.retryDelay = const Duration(seconds: 1),
    this.maxRateLimitRetries = 2,
    Future<void> Function(Duration)? delay,
    DateTime Function()? now,
  }) : _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 15),
               receiveTimeout: const Duration(seconds: 20),
             ),
           ),
       _rateLimiter = rateLimiter ?? ApiRateLimiter(),
       _delay = delay ?? Future<void>.delayed,
       _now = now ?? DateTime.now;

  static const String userAgent = 'e305/0.7 (by snuffyslime on e621)';
  static const int _maxIdsPerBatch = 40;
  static const int _isolateParseThresholdBytes = 65536;
  static const Duration _maxRetryWait = Duration(seconds: 60);
  static final RegExp _imfFixdateRe = RegExp(
    r'^[A-Za-z]{3},\s+(\d{1,2})\s+([A-Za-z]{3})\s+(\d{4})\s+(\d{2}):(\d{2}):(\d{2})\s+GMT$',
    caseSensitive: false,
  );
  static const Map<String, int> _imfMonths = {
    'jan': 1,
    'feb': 2,
    'mar': 3,
    'apr': 4,
    'may': 5,
    'jun': 6,
    'jul': 7,
    'aug': 8,
    'sep': 9,
    'oct': 10,
    'nov': 11,
    'dec': 12,
  };
  static final Object _requestPriorityZoneKey = Object();

  /// Runs [body] in a [Zone] where default-priority (`ApiRequestPriority.normal`)
  /// requests automatically inherit [priority]. Explicit non-normal priorities
  /// (such as [ApiRequestPriority.high]) always take precedence.
  static T runWithRequestPriority<T>(
    ApiRequestPriority priority,
    T Function() body,
  ) {
    return runZoned(body, zoneValues: {_requestPriorityZoneKey: priority});
  }

  static ApiRequestPriority _resolvePriority(ApiRequestPriority priority) {
    if (priority != ApiRequestPriority.normal) return priority;
    final zoned = Zone.current[_requestPriorityZoneKey];
    return zoned is ApiRequestPriority ? zoned : priority;
  }

  final Dio _dio;
  final ApiRateLimiter _rateLimiter;
  final Duration retryDelay;
  final int maxRateLimitRetries;
  final Future<void> Function(Duration) _delay;
  final DateTime Function() _now;
  final math.Random _random = math.Random();
  bool _closed = false;

  /// Parses an HTTP `Retry-After` header (integer delta-seconds or IMF-fixdate)
  /// without `dart:io`, clamping positive delays to `[1s, 60s]`.
  @visibleForTesting
  static Duration? parseRetryAfter(
    String? raw, {
    DateTime Function()? now,
  }) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    final deltaSeconds = int.tryParse(trimmed);
    if (deltaSeconds != null) {
      return Duration(seconds: deltaSeconds.clamp(1, 60));
    }

    final match = _imfFixdateRe.firstMatch(trimmed);
    if (match == null) return null;
    final day = int.tryParse(match.group(1)!);
    final month = _imfMonths[match.group(2)!.toLowerCase()];
    final year = int.tryParse(match.group(3)!);
    final hour = int.tryParse(match.group(4)!);
    final minute = int.tryParse(match.group(5)!);
    final second = int.tryParse(match.group(6)!);
    if (day == null ||
        month == null ||
        year == null ||
        hour == null ||
        minute == null ||
        second == null) {
      return null;
    }
    if (day < 1 ||
        day > 31 ||
        hour > 23 ||
        minute > 59 ||
        second > 59) {
      return null;
    }
    final target = DateTime.utc(year, month, day, hour, minute, second);
    final current = (now ?? DateTime.now)().toUtc();
    final diff = target.difference(current);
    if (diff <= const Duration(seconds: 1)) {
      return const Duration(seconds: 1);
    }
    if (diff >= _maxRetryWait) {
      return _maxRetryWait;
    }
    return diff;
  }

  Duration _computeRateLimitWaitDuration({
    required int attempt,
    required String? retryAfterHeader,
  }) {
    final retryAfter = parseRetryAfter(retryAfterHeader, now: _now);
    if (retryAfter == null && retryDelay == Duration.zero) {
      return Duration.zero;
    }
    final expMs = retryDelay.inMilliseconds * (1 << attempt);
    final jitterMs = retryDelay > Duration.zero ? _random.nextInt(251) : 0;
    final expWithJitter = Duration(milliseconds: expMs + jitterMs);
    var wait = expWithJitter;
    if (retryAfter != null && retryAfter > wait) {
      wait = retryAfter;
    }
    if (wait > _maxRetryWait) {
      wait = _maxRetryWait;
    }
    return wait;
  }

  /// Latest remaining per-minute write quota parsed from e621's `X-Api-Limit`
  /// response header (when present).
  int? _remainingApiWriteLimit;
  int? get remainingApiWriteLimit => _remainingApiWriteLimit;

  /// Closes the underlying HTTP client and releases idle connections.
  void close({bool force = false}) {
    _closed = true;
    _dio.close(force: force);
  }

  /// Fetches posts matching [tags] (empty string loads the latest posts) with
  /// `mode=extended` (or `mode=thumbnail` when [lowDataThumbnailMode] is true)
  /// so categorized tags, descriptions, sources, stats, and video alternates
  /// are preloaded in the same single API request.
  Future<List<PostSummary>> fetchPosts({
    required SiteAccount account,
    String tags = '',
    String page = '1',
    int limit = 40,
    bool lowDataThumbnailMode = false,
    CancelToken? cancelToken,
  }) async {
    final trimmedTags = tags.trim();
    final queryParameters = <String, dynamic>{
      'mode': lowDataThumbnailMode ? 'thumbnail' : 'extended',
      'limit': limit,
      'page': page,
      if (trimmedTags.isNotEmpty) 'tags': trimmedTags,
    };

    final raw = await _requestRawBody(
      method: 'GET',
      url: '${account.host}/posts.json',
      queryParameters: queryParameters,
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );
    return _decodePostSummaries(raw.body, statusCode: raw.statusCode);
  }

  /// Fetches the signed-in account's favorites via `GET /favorites.json`.
  Future<List<PostSummary>> fetchFavorites({
    required SiteAccount account,
    String page = '1',
    int limit = 100,
    bool lowDataThumbnailMode = false,
    CancelToken? cancelToken,
  }) async {
    _requireAuth(account, 'Sign in to view your favorites.');
    final raw = await _requestRawBody(
      method: 'GET',
      url: '${account.host}/favorites.json',
      queryParameters: <String, dynamic>{
        'mode': lowDataThumbnailMode ? 'thumbnail' : 'extended',
        'limit': limit,
        'page': page,
      },
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );
    return _decodePostSummaries(raw.body, statusCode: raw.statusCode);
  }

  /// Fetches posts with `mode=extended` so categorized tags (`tags.artist`, etc.)
  /// are included in the same request for followed-tag sync and notifications.
  Future<List<SyncedPost>> fetchPostsExtended({
    required SiteAccount account,
    String tags = '',
    String page = '1',
    int limit = 100,
    CancelToken? cancelToken,
  }) async {
    final trimmedTags = tags.trim();
    final queryParameters = <String, dynamic>{
      'mode': 'extended',
      'limit': limit,
      'page': page,
      if (trimmedTags.isNotEmpty) 'tags': trimmedTags,
    };

    final data = await _getJson(
      url: '${account.host}/posts.json',
      queryParameters: queryParameters,
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );
    return SyncedPost.parseExtendedList(data);
  }

  /// Lists the signed-in user's server-side tag subscriptions from
  /// `GET /tag_subscriptions.json` (ordered alphabetically by tag name).
  Future<List<FollowedTag>> fetchTagSubscriptions({
    required SiteAccount account,
    CancelToken? cancelToken,
  }) async {
    _requireAuth(account, 'Sign in to sync followed tags with the server.');
    final data = await _getJson(
      url: '${account.host}/tag_subscriptions.json',
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );
    if (data is! List) return const [];
    final result = <FollowedTag>[];
    for (final item in data) {
      if (item is Map<String, dynamic>) {
        result.add(FollowedTag.fromSubscriptionJson(item));
      } else if (item is Map) {
        result.add(
          FollowedTag.fromSubscriptionJson(Map<String, dynamic>.from(item)),
        );
      }
    }
    result.sort(
      (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    return result;
  }

  /// Subscribes the signed-in user to one or more [tagNames] via
  /// `POST /tag_subscriptions.json` (max 500 tags, follows aliases).
  Future<TagSubscriptionCreateResult> subscribeToTags({
    required SiteAccount account,
    required List<String> tagNames,
    CancelToken? cancelToken,
  }) async {
    _requireAuth(account, 'Sign in to follow tags on the server.');
    final normalized = tagNames
        .map(normalizeFollowedTagName)
        .where((name) => name.isNotEmpty)
        .toSet()
        .toList();
    if (normalized.isEmpty) {
      return const TagSubscriptionCreateResult(added: [], skipped: []);
    }
    final data = await _requestJson(
      method: 'POST',
      url: '${account.host}/tag_subscriptions.json',
      data: normalized.length == 1
          ? {'tag_name': normalized.single}
          : {'tag_names': normalized.join(' ')},
      contentType: Headers.formUrlEncodedContentType,
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );
    if (data is Map<String, dynamic>) {
      return TagSubscriptionCreateResult.fromJson(data);
    }
    if (data is Map) {
      return TagSubscriptionCreateResult.fromJson(
        Map<String, dynamic>.from(data),
      );
    }
    return const TagSubscriptionCreateResult(added: [], skipped: []);
  }

  /// Unsubscribes from a server tag subscription via
  /// `DELETE /tag_subscriptions/{subscriptionId}.json`.
  Future<void> unsubscribeFromTag({
    required SiteAccount account,
    required int subscriptionId,
    CancelToken? cancelToken,
  }) async {
    _requireAuth(account, 'Sign in to unfollow server-synced tags.');
    await _requestJson(
      method: 'DELETE',
      url: '${account.host}/tag_subscriptions/$subscriptionId.json',
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );
  }

  /// Fetches full post metadata (tags, sources, file info, relationships) for [postId].
  Future<PostDetail> fetchPostDetail({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async {
    final data = await _getJson(
      url: '${account.host}/posts/$postId.json',
      queryParameters: const {'mode': 'extended'},
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );
    if (data is Map) {
      final map = data is Map<String, dynamic>
          ? data
          : Map<String, dynamic>.from(data);
      if (map['success'] == false &&
          map['post'] == null &&
          map['id'] == null) {
        throw ApiException(
          _extractErrorMessageFromMap(map) ??
              'Post #$postId could not be loaded.',
        );
      }
      return PostDetail.fromJson(map);
    }
    throw const ApiException('Unexpected post detail response format.');
  }

  /// Fetches thumbnail summaries for [ids] in batched `id:...` requests.
  Future<List<PostSummary>> fetchPostsByIds({
    required SiteAccount account,
    required List<int> ids,
    CancelToken? cancelToken,
  }) async {
    final uniqueIds = <int>[];
    final seen = <int>{};
    for (final id in ids) {
      if (id > 0 && seen.add(id)) {
        uniqueIds.add(id);
      }
    }
    if (uniqueIds.isEmpty) return const [];

    final collected = <PostSummary>[];
    for (var offset = 0; offset < uniqueIds.length; offset += _maxIdsPerBatch) {
      final end = (offset + _maxIdsPerBatch < uniqueIds.length)
          ? offset + _maxIdsPerBatch
          : uniqueIds.length;
      final chunk = uniqueIds.sublist(offset, end);
      final data = await _getJson(
        url: '${account.host}/posts.json',
        queryParameters: {
          'mode': 'thumbnail',
          'tags': 'id:${chunk.join(',')}',
          'limit': chunk.length,
        },
        authorizationHeader: account.authorizationHeader,
        cancelToken: cancelToken,
      );
      collected.addAll(PostSummary.parseList(data));
    }
    return collected;
  }

  /// Fetches full extended post summaries (with categorized tags, score,
  /// favorites, rating, pools, etc.) for [ids] in batched `id:...` requests.
  Future<List<PostSummary>> fetchPostsByIdsExtended({
    required SiteAccount account,
    required List<int> ids,
    CancelToken? cancelToken,
    ApiRequestPriority priority = ApiRequestPriority.normal,
  }) async {
    final uniqueIds = <int>[];
    final seen = <int>{};
    for (final id in ids) {
      if (id > 0 && seen.add(id)) {
        uniqueIds.add(id);
      }
    }
    if (uniqueIds.isEmpty) return const [];

    final collected = <PostSummary>[];
    for (var offset = 0; offset < uniqueIds.length; offset += _maxIdsPerBatch) {
      final end = (offset + _maxIdsPerBatch < uniqueIds.length)
          ? offset + _maxIdsPerBatch
          : uniqueIds.length;
      final chunk = uniqueIds.sublist(offset, end);
      final data = await _getJson(
        url: '${account.host}/posts.json',
        queryParameters: {
          'mode': 'extended',
          'tags': 'id:${chunk.join(',')}',
          'limit': chunk.length,
        },
        authorizationHeader: account.authorizationHeader,
        cancelToken: cancelToken,
        priority: priority,
      );
      collected.addAll(PostSummary.parseList(data));
    }
    return collected;
  }

  /// Resolves an uploader username from [userId], returning `null` on 404.
  Future<String?> fetchUsername({
    required SiteAccount account,
    required int userId,
    CancelToken? cancelToken,
  }) async {
    if (userId <= 0) return null;
    try {
      final data = await _getJson(
        url: '${account.host}/users/$userId.json',
        authorizationHeader: account.authorizationHeader,
        cancelToken: cancelToken,
      );
      if (data is Map) {
        final name = data['name'];
        if (name is String && name.trim().isNotEmpty) {
          return name.trim();
        }
      }
      return null;
    } on ApiException catch (error) {
      if (error.statusCode == 404) return null;
      rethrow;
    }
  }

  /// Batch-fetches usernames for [userIds] via `GET /users.json?search[id]=...`
  /// in chunks of up to 100 IDs per request.
  Future<Map<int, String>> fetchUsernamesByIds({
    required SiteAccount account,
    required Iterable<int> userIds,
    CancelToken? cancelToken,
    ApiRequestPriority priority = ApiRequestPriority.normal,
  }) async {
    final unique = <int>[];
    final seen = <int>{};
    for (final id in userIds) {
      if (id > 0 && seen.add(id)) {
        unique.add(id);
      }
    }
    if (unique.isEmpty) return const {};

    final result = <int, String>{};
    const chunkSize = 100;
    for (var i = 0; i < unique.length; i += chunkSize) {
      if (cancelToken?.isCancelled == true) break;
      final end = (i + chunkSize).clamp(0, unique.length);
      final chunk = unique.sublist(i, end);
      final data = await _getJson(
        url: '${account.host}/users.json',
        queryParameters: <String, dynamic>{
          'search[id]': chunk.join(','),
          'limit': chunk.length,
        },
        authorizationHeader: account.authorizationHeader,
        cancelToken: cancelToken,
        priority: priority,
      );
      if (data is List) {
        for (final item in data) {
          if (item is Map) {
            final rawId = item['id'];
            final id = rawId is num
                ? rawId.toInt()
                : int.tryParse('$rawId');
            final name = item['name'];
            if (id != null &&
                id > 0 &&
                name is String &&
                name.trim().isNotEmpty) {
              result[id] = name.trim();
            }
          }
        }
      }
    }
    return result;
  }

  /// Upvotes (`score: 1`) or downvotes (`score: -1`) a post.
  ///
  /// When [noUnvote] is `false` (default), voting in the same direction again
  /// removes the user's vote.
  Future<PostVoteResult> votePost({
    required SiteAccount account,
    required int postId,
    required int score,
    bool noUnvote = false,
    CancelToken? cancelToken,
  }) async {
    _requireAuth(account, 'Sign in to vote on posts.');
    final data = await _requestJson(
      method: 'POST',
      url: '${account.host}/posts/$postId/votes.json',
      queryParameters: {
        'score': score >= 0 ? 1 : -1,
        'no_unvote': noUnvote,
      },
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
      priority: ApiRequestPriority.high,
    );
    if (data is Map<String, dynamic>) {
      return PostVoteResult.fromJson(data);
    }
    if (data is Map) {
      return PostVoteResult.fromJson(Map<String, dynamic>.from(data));
    }
    throw const ApiException('Unexpected vote response format.');
  }

  /// Adds [postId] to the signed-in user's favorites.
  ///
  /// Handles both the modern e621 `201` response (`{post_id, favorite_count}`)
  /// and legacy wrapped `{post: {...}}` responses. Returns `null` when the
  /// server responds with an empty body or omits favorite count fields so
  /// callers preserve local counts instead of resetting to `0`.
  Future<PostDetail?> addFavorite({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async {
    _requireAuth(account, 'Sign in to favorite posts.');
    final data = await _requestJson(
      method: 'POST',
      url: '${account.host}/favorites.json',
      queryParameters: {'post_id': postId},
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
      priority: ApiRequestPriority.high,
    );
    if (data is Map) {
      final raw = Map<String, dynamic>.from(data);
      final postMap = raw['post'] is Map
          ? Map<String, dynamic>.from(raw['post'] as Map)
          : raw;
      final statsMap = postMap['stats'] is Map
          ? Map<String, dynamic>.from(postMap['stats'] as Map)
          : null;
      final hasExplicitFavCount =
          postMap['fav_count'] != null ||
          postMap['favorite_count'] != null ||
          statsMap?['fav_count'] != null ||
          statsMap?['favorite_count'] != null ||
          statsMap?['favorites'] != null;
      if (!hasExplicitFavCount) {
        return null;
      }
      if (raw['post'] == null && raw['id'] == null && raw['post_id'] == null) {
        raw['post_id'] = postId;
      }
      final parsed = PostDetail.fromJson(raw);
      return parsed.copyWith(isFavorited: true);
    }
    return null;
  }

  /// Removes [postId] from the signed-in user's favorites.
  Future<void> removeFavorite({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async {
    _requireAuth(account, 'Sign in to manage favorites.');
    await _requestJson(
      method: 'DELETE',
      url: '${account.host}/favorites/$postId.json',
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
      priority: ApiRequestPriority.high,
    );
  }

  /// Fetches tag suggestions for the currently typed token [query].
  Future<List<TagSuggestion>> autocompleteTags({
    required SiteAccount account,
    required String query,
    CancelToken? cancelToken,
  }) async {
    var clean = query.trim();
    if (clean.startsWith('-')) {
      clean = clean.substring(1);
    }
    if (clean.length < 3 || clean.contains(':')) {
      return const [];
    }

    final data = await _getJson(
      url: '${account.host}/tags/autocomplete.json',
      queryParameters: {'search[name_matches]': clean},
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
      priority: ApiRequestPriority.high,
    );

    if (data is! List) return const [];
    final suggestions = <TagSuggestion>[];
    for (final item in data) {
      if (item is Map<String, dynamic>) {
        suggestions.add(TagSuggestion.fromJson(item));
      } else if (item is Map) {
        suggestions.add(TagSuggestion.fromJson(Map<String, dynamic>.from(item)));
      }
    }
    return suggestions;
  }

  /// Resolves e621 tag category IDs for exact [tagNames] via
  /// `GET /tags.json?search[name]=a,b,c` (batches up to 100 names per request).
  ///
  /// Returns a map of lowercased tag name → e621 numeric category ID.
  Future<Map<String, int>> fetchTagCategories({
    required SiteAccount account,
    required Iterable<String> tagNames,
    CancelToken? cancelToken,
  }) async {
    final cleaned = <String>{
      for (final raw in tagNames)
        if (raw.trim().isNotEmpty && !raw.contains(':') && !raw.contains('*'))
          raw.trim().toLowerCase(),
    }.toList(growable: false);
    if (cleaned.isEmpty) return const {};

    final result = <String, int>{};
    const batchSize = 100;
    for (var i = 0; i < cleaned.length; i += batchSize) {
      final end = (i + batchSize < cleaned.length)
          ? i + batchSize
          : cleaned.length;
      final batch = cleaned.sublist(i, end);
      final data = await _getJson(
        url: '${account.host}/tags.json',
        queryParameters: {
          'search[name]': batch.join(','),
          'limit': batch.length,
        },
        authorizationHeader: account.authorizationHeader,
        cancelToken: cancelToken,
      );
      if (data is List) {
        for (final item in data) {
          if (item is Map) {
            final name = _asString(item['name'])?.trim().toLowerCase();
            final category = _asInt(item['category']);
            if (name != null && name.isNotEmpty && category != null) {
              result[name] = category;
            }
          }
        }
      }
    }
    return result;
  }

  /// Searches e621 wiki pages whose plain-English description body matches
  /// [query] (`GET /wiki_pages.json?search[body_matches]=...`).
  ///
  /// Useful for semantic tag discovery when a user describes a concept in
  /// everyday English without knowing the exact e621 tag name.
  Future<List<WikiPageSummary>> searchWikiPagesByMeaning({
    required SiteAccount account,
    required String query,
    int limit = 15,
    CancelToken? cancelToken,
  }) async {
    final clean = query.trim();
    if (clean.length < 2) return const [];

    final data = await _getJson(
      url: '${account.host}/wiki_pages.json',
      queryParameters: {
        'search[body_matches]': clean,
        'search[order]': 'post_count',
        'search[is_deleted]': 'false',
        'limit': limit.clamp(1, 40),
      },
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );

    if (data is! List) return const [];
    final pages = <WikiPageSummary>[];
    for (final item in data) {
      if (item is Map<String, dynamic>) {
        pages.add(WikiPageSummary.fromJson(item));
      } else if (item is Map) {
        pages.add(WikiPageSummary.fromJson(Map<String, dynamic>.from(item)));
      }
    }
    return pages;
  }

  /// Performs e621 server-side trigram fuzzy tag matching
  /// (`GET /tags.json?search[fuzzy_name_matches]=...`) to recover typos and
  /// approximate tag names.
  Future<List<TagSuggestion>> searchTagsFuzzy({
    required SiteAccount account,
    required String query,
    int? category,
    int limit = 15,
    CancelToken? cancelToken,
  }) async {
    final clean = query.trim();
    if (clean.length < 2) return const [];

    final params = <String, dynamic>{
      'search[fuzzy_name_matches]': clean,
      'search[hide_empty]': 'true',
      'limit': limit.clamp(1, 40),
    };
    if (category != null) {
      params['search[category]'] = category;
    }

    final data = await _getJson(
      url: '${account.host}/tags.json',
      queryParameters: params,
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );

    if (data is! List) return const [];
    final suggestions = <TagSuggestion>[];
    for (final item in data) {
      final map = item is Map<String, dynamic>
          ? item
          : (item is Map ? Map<String, dynamic>.from(item) : null);
      if (map == null) continue;
      final name = _asString(map['name'])?.trim() ?? '';
      if (name.isEmpty) continue;
      suggestions.add(
        TagSuggestion(
          id: _asInt(map['id']) ?? 0,
          name: name,
          category: _asInt(map['category']) ?? 0,
          postCount: _asInt(map['post_count']) ?? 0,
        ),
      );
    }
    return suggestions;
  }

  /// Verifies that [host] is reachable and, when credentials are given,
  /// confirms that [username] and [apiKey] authenticate cleanly.
  Future<void> verifyAccount({
    required String host,
    String? username,
    String? apiKey,
    CancelToken? cancelToken,
  }) async {
    final normalizedHost = normalizeHostUrl(host);
    final cleanUser = username?.trim();
    final cleanKey = apiKey?.trim();
    final hasAuth =
        cleanUser != null &&
        cleanUser.isNotEmpty &&
        cleanKey != null &&
        cleanKey.isNotEmpty;

    if (hasAuth) {
      await _getJson(
        url: '$normalizedHost/users/${Uri.encodeComponent(cleanUser)}.json',
        authorizationHeader: encodeBasicAuthHeader(cleanUser, cleanKey),
        cancelToken: cancelToken,
      );
      return;
    }

    await _getJson(
      url: '$normalizedHost/posts.json',
      queryParameters: const {'limit': 1},
      cancelToken: cancelToken,
    );
  }

  /// Fetches the currently signed-in account's level and permission flags via
  /// `GET /users/me.json`. Returns [UserPermissions.anonymous] for anonymous accounts.
  Future<UserPermissions> fetchCurrentUser({
    required SiteAccount account,
    CancelToken? cancelToken,
  }) async {
    if (account.isAnonymous) {
      return const UserPermissions.anonymous();
    }
    final data = await _getJson(
      url: '${account.host}/users/me.json',
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );
    if (data is Map<String, dynamic>) {
      return UserPermissions.fromJson(data);
    }
    if (data is Map) {
      return UserPermissions.fromJson(Map<String, dynamic>.from(data));
    }
    return const UserPermissions.anonymous();
  }

  /// Fetches the signed-in user's live site settings via `GET /users/me.json`.
  Future<SiteUserSettings> fetchSiteUserSettings({
    required SiteAccount account,
    CancelToken? cancelToken,
  }) async {
    _requireAuth(account, 'Sign in to view and edit site settings.');
    final normalizedHost = normalizeHostUrl(account.host);
    final data = await _getJson(
      url: '$normalizedHost/users/me.json',
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );
    if (data is Map<String, dynamic>) {
      return SiteUserSettings.fromJson(data);
    }
    if (data is Map) {
      return SiteUserSettings.fromJson(Map<String, dynamic>.from(data));
    }
    throw const ApiException('Unexpected response when loading site settings.');
  }

  /// Updates the signed-in user's site settings via `PATCH /users/{id}.json`.
  Future<void> updateSiteUserSettings({
    required SiteAccount account,
    required int userId,
    required Map<String, dynamic> fields,
    CancelToken? cancelToken,
  }) async {
    _requireAuth(account, 'Sign in to update site settings.');
    if (fields.isEmpty) return;
    final normalizedHost = normalizeHostUrl(account.host);
    final idOrName = userId > 0
        ? '$userId'
        : Uri.encodeComponent(account.username!.trim());
    await _requestJson(
      method: 'PATCH',
      url: '$normalizedHost/users/$idOrName.json',
      authorizationHeader: account.authorizationHeader,
      data: fields,
      contentType: Headers.formUrlEncodedContentType,
      cancelToken: cancelToken,
    );
  }

  /// Updates a post via `PATCH /posts/{id}.json?mode=extended`.
  Future<PostDetail?> updatePost({
    required SiteAccount account,
    required int postId,
    required PostUpdateRequest request,
    CancelToken? cancelToken,
  }) async {
    _requireAuth(account, 'Sign in to edit posts.');
    final fields = request.toFormFields();
    final data = await _requestJson(
      method: 'PATCH',
      url: '${account.host}/posts/$postId.json',
      queryParameters: const {'mode': 'extended'},
      data: fields,
      contentType: Headers.formUrlEncodedContentType,
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );
    if (data is Map<String, dynamic>) {
      return PostDetail.fromJson(data);
    }
    if (data is Map) {
      return PostDetail.fromJson(Map<String, dynamic>.from(data));
    }
    return null;
  }

  /// Looks up a single tag by exact [name] via `GET /tags.json?search[name]=...`.
  Future<E621TagInfo?> fetchTagByName({
    required SiteAccount account,
    required String name,
    CancelToken? cancelToken,
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return null;
    final data = await _getJson(
      url: '${account.host}/tags.json',
      queryParameters: {'search[name]': trimmed},
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );
    if (data is List) {
      for (final item in data) {
        final map = item is Map<String, dynamic>
            ? item
            : (item is Map ? Map<String, dynamic>.from(item) : null);
        if (map == null) continue;
        final info = E621TagInfo.fromJson(map);
        if (info.name.toLowerCase() == trimmed.toLowerCase()) {
          return info;
        }
      }
      if (data.isNotEmpty && data.first is Map) {
        return E621TagInfo.fromJson(
          Map<String, dynamic>.from(data.first as Map),
        );
      }
    }
    return null;
  }

  /// Updates a tag's [category] (and optionally [isLocked] for Admins) via
  /// `PATCH /tags/{id}.json`.
  Future<void> updateTagCategory({
    required SiteAccount account,
    required int tagId,
    required int category,
    bool? isLocked,
    CancelToken? cancelToken,
  }) async {
    _requireAuth(account, 'Sign in to edit tag categories.');
    final body = <String, String>{
      'tag[category]': '$category',
      if (isLocked != null) 'tag[is_locked]': isLocked ? 'true' : 'false',
    };
    await _requestJson(
      method: 'PATCH',
      url: '${account.host}/tags/$tagId.json',
      data: body,
      contentType: Headers.formUrlEncodedContentType,
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );
  }

  /// Approves a pending/flagged post via `POST /staff/post/approval.json`.
  Future<void> approvePost({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async {
    _requireAuth(account, 'Sign in to approve posts.');
    await _requestJson(
      method: 'POST',
      url: '${account.host}/staff/post/approval.json',
      data: {'post_id': '$postId'},
      contentType: Headers.formUrlEncodedContentType,
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );
  }

  /// Unapproves a post via `DELETE /staff/post/approval.json`.
  Future<void> unapprovePost({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async {
    _requireAuth(account, 'Sign in to unapprove posts.');
    await _requestJson(
      method: 'DELETE',
      url: '${account.host}/staff/post/approval.json',
      data: {'post_id': '$postId'},
      contentType: Headers.formUrlEncodedContentType,
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );
  }

  /// Disapproves a pending post via `POST /staff/post/disapprovals.json`.
  Future<void> disapprovePost({
    required SiteAccount account,
    required int postId,
    required String reason,
    String? message,
    CancelToken? cancelToken,
  }) async {
    _requireAuth(account, 'Sign in to disapprove posts.');
    final trimmedMessage = message?.trim();
    await _requestJson(
      method: 'POST',
      url: '${account.host}/staff/post/disapprovals.json',
      data: {
        'post_disapproval[post_id]': '$postId',
        'post_disapproval[reason]': reason,
        if (trimmedMessage != null && trimmedMessage.isNotEmpty)
          'post_disapproval[message]': trimmedMessage,
      },
      contentType: Headers.formUrlEncodedContentType,
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );
  }

  /// Deletes a post via `POST /staff/post/posts/{id}/delete.json`.
  Future<void> deletePost({
    required SiteAccount account,
    required int postId,
    required String reason,
    bool moveFavorites = false,
    bool copySources = false,
    bool copyTags = false,
    CancelToken? cancelToken,
  }) async {
    _requireAuth(account, 'Sign in to delete posts.');
    await _requestJson(
      method: 'POST',
      url: '${account.host}/staff/post/posts/$postId/delete.json',
      data: {
        'reason': reason.trim(),
        'commit': 'Delete',
        'move_favorites': moveFavorites ? 'true' : 'false',
        'copy_sources': copySources ? 'true' : 'false',
        'copy_tags': copyTags ? 'true' : 'false',
      },
      contentType: Headers.formUrlEncodedContentType,
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );
  }

  /// Restores a deleted post via `POST /staff/post/posts/{id}/undelete.json`.
  Future<void> undeletePost({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async {
    _requireAuth(account, 'Sign in to undelete posts.');
    await _requestJson(
      method: 'POST',
      url: '${account.host}/staff/post/posts/$postId/undelete.json',
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );
  }

  /// Lists daily database exports from `GET <host>/db_exports.json`.
  Future<List<DbExportEntry>> fetchDbExports({
    required String host,
    CancelToken? cancelToken,
  }) async {
    final normalizedHost = normalizeHostUrl(host);
    final data = await _getJson(
      url: '$normalizedHost/db_exports.json',
      cancelToken: cancelToken,
    );
    if (data is! List) return const [];
    final entries = <DbExportEntry>[];
    for (final item in data) {
      if (item is Map<String, dynamic>) {
        entries.add(DbExportEntry.fromJson(item));
      } else if (item is Map) {
        entries.add(DbExportEntry.fromJson(Map<String, dynamic>.from(item)));
      }
    }
    return entries;
  }

  /// Fetches active Avoid Posting rule details for [artistName] via
  /// `GET /avoid_postings.json?search[artist_name]=...&search[is_active]=true`.
  ///
  /// Returns plain-text rule details (with DText link markup stripped) when
  /// present on the active entry, or `null` if no active entry / details exist.
  Future<String?> fetchAvoidPostingDetails({
    required SiteAccount account,
    required String artistName,
    CancelToken? cancelToken,
  }) async {
    final clean = artistName.trim().toLowerCase();
    if (clean.isEmpty ||
        clean == 'avoid_posting' ||
        clean == 'conditional_dnp') {
      return null;
    }
    final normalizedHost = normalizeHostUrl(account.host);
    final data = await _getJson(
      url: '$normalizedHost/avoid_postings.json',
      authorizationHeader: account.authorizationHeader,
      queryParameters: {
        'limit': 5,
        'search[artist_name]': clean,
        'search[is_active]': 'true',
      },
      cancelToken: cancelToken,
    );
    if (data is! List || data.isEmpty) return null;
    for (final item in data) {
      if (item is! Map) continue;
      final isActive = item['is_active'];
      if (isActive is bool && !isActive) continue;
      final rawDetails = _asString(item['details'])?.trim() ?? '';
      if (rawDetails.isEmpty) continue;
      final cleaned = _stripAvoidPostingDText(rawDetails);
      if (cleaned.isNotEmpty) return cleaned;
    }
    return null;
  }

  static String _stripAvoidPostingDText(String input) {
    var text = input;
    // Replace wiki links [[target|label]] -> label, [[target]] -> target
    text = text.replaceAllMapped(
      RegExp(r'\[\[([^|\]]+)\|([^\]]+)\]\]'),
      (m) => m.group(2) ?? '',
    );
    text = text.replaceAllMapped(
      RegExp(r'\[\[([^\]]+)\]\]'),
      (m) => (m.group(1) ?? '').replaceAll('_', ' '),
    );
    // Replace DText links "label":/path or "label":https://... -> label
    text = text.replaceAllMapped(
      RegExp(r'"([^"]+)":(?:https?://|/)[^\s]+'),
      (m) => m.group(1) ?? '',
    );
    // Strip [b], [i], etc. DText wrappers
    text = text.replaceAll(RegExp(r'\[/?[a-zA-Z0-9_]+(?:=[^\]]*)?\]'), '');
    return text.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// Uploads a new post via `POST /uploads.json` (`multipart/form-data`).
  ///
  /// Handles both `200` success and `412` duplicate/validation responses cleanly.
  Future<PostUploadResponse> uploadPost({
    required SiteAccount account,
    required PostUploadRequest request,
    void Function(double? progress)? onSendProgress,
    CancelToken? cancelToken,
  }) async {
    _requireAuth(account, 'Sign in to upload posts.');

    final hasFile =
        request.filePath != null && request.filePath!.trim().isNotEmpty;
    final hasUrl =
        request.directUrl != null && request.directUrl!.trim().isNotEmpty;
    if (!hasFile && !hasUrl) {
      throw const ApiException('Choose a local file or enter a direct URL.');
    }

    final fields = <String, dynamic>{
      'upload[tag_string]': request.tagString.trim(),
      'upload[rating]': request.rating.trim().toLowerCase(),
      if (request.source.trim().isNotEmpty)
        'upload[source]': request.source.trim(),
      if (request.description.trim().isNotEmpty)
        'upload[description]': request.description.trim(),
      if (request.parentId != null) 'upload[parent_id]': '${request.parentId}',
      if (request.asPending) 'upload[as_pending]': 'true',
      if (request.lockedRating != null)
        'upload[locked_rating]': request.lockedRating! ? 'true' : 'false',
      if (request.lockedTags != null && request.lockedTags!.trim().isNotEmpty)
        'upload[locked_tags]': request.lockedTags!.trim(),
    };

    if (hasFile) {
      fields['upload[file]'] = await MultipartFile.fromFile(
        request.filePath!.trim(),
        filename: request.fileName?.trim(),
      );
    } else {
      fields['upload[direct_url]'] = request.directUrl!.trim();
    }

    if (_closed) {
      throw const ApiException('API client is closed.', isCancelled: true);
    }

    final formData = FormData.fromMap(fields);

    try {
      final response = await _rateLimiter.schedule(
        () {
          if (_closed) {
            throw const ApiException('API client is closed.', isCancelled: true);
          }
          return _dio.request<String>(
            '${account.host}/uploads.json',
            data: formData,
            cancelToken: cancelToken,
            onSendProgress: (sent, total) {
              if (onSendProgress == null) return;
              if (total > 0) {
                onSendProgress((sent / total).clamp(0.0, 1.0));
              } else {
                onSendProgress(null);
              }
            },
            options: Options(
              method: 'POST',
              responseType: ResponseType.plain,
              followRedirects: false,
              validateStatus: (status) => status != null && status < 600,
              headers: {
                'User-Agent': userAgent,
                'Authorization': ?account.authorizationHeader,
              },
            ),
          );
        },
        cancelToken: cancelToken,
        priority: _resolvePriority(ApiRequestPriority.normal),
      );

      final limitHeader = response.headers.value('x-api-limit');
      if (limitHeader != null) {
        final parsedLimit = int.tryParse(limitHeader.trim());
        if (parsedLimit != null) {
          _remainingApiWriteLimit = parsedLimit;
        }
      }

      final status = response.statusCode ?? 0;
      final rawBody = response.data ?? '';

      if (status == 401 || status == 403) {
        final serverMessage = _extractErrorMessage(rawBody);
        throw ApiException(
          serverMessage ??
              'Upload denied ($status). Check your account permissions or upload limit.',
          statusCode: status,
          isUnauthorized: true,
        );
      }

      if (status == 429 || status == 503) {
        throw ApiException(
          'Server is temporarily busy or rate-limiting requests ($status). Please try again in a moment.',
          statusCode: status,
          isRateLimited: true,
        );
      }

      if (status == 412) {
        try {
          final decoded = jsonDecode(rawBody);
          if (decoded is Map) {
            return PostUploadResponse.fromJson(
              Map<String, dynamic>.from(decoded),
              defaultSuccess: false,
            );
          }
        } catch (_) {
          // Fall through to generic error message below.
        }
        throw ApiException(
          _extractErrorMessage(rawBody) ??
              'Upload rejected by server validation (412).',
          statusCode: 412,
        );
      }

      if (status < 200 || status >= 300) {
        throw ApiException(
          _extractErrorMessage(rawBody) ??
              'Upload failed with HTTP status $status.',
          statusCode: status,
        );
      }

      if (rawBody.trim().isEmpty) {
        throw ApiException(
          'Site returned an unexpected empty response.',
          statusCode: status,
        );
      }
      final dynamic decoded;
      try {
        decoded = jsonDecode(rawBody);
      } on FormatException {
        throw ApiException(
          'Site returned an unexpected non-JSON response.',
          statusCode: status,
        );
      }
      if (decoded is Map) {
        return PostUploadResponse.fromJson(
          Map<String, dynamic>.from(decoded),
          defaultSuccess: true,
        );
      }
      throw const ApiException('Unexpected upload response format.');
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) {
        throw const ApiException('Upload cancelled.', isCancelled: true);
      }
      final status = error.response?.statusCode;
      if (status == 429 || status == 503) {
        throw ApiException(
          'Server is temporarily busy or rate-limiting requests ($status). Please try again in a moment.',
          statusCode: status,
          isRateLimited: true,
        );
      }
      throw ApiException(
        _isTimeoutException(error.type)
            ? 'Request timed out. Check your connection and try again.'
            : NetworkSecurity.sanitizeErrorMessage(
                error,
                fallback: 'Upload failed. Check your connection.',
              ),
        statusCode: status,
        isRateLimited: status == 429 || status == 503,
        isUnauthorized: status == 401 || status == 403,
      );
    } on StateError {
      throw ApiException(
        _closed ? 'API client is closed.' : 'Network client is unavailable.',
        isCancelled: _closed,
      );
    }
  }

  /// Polls upload processing status via `GET /uploads/{uploadId}.json`.
  Future<UploadStatus> fetchUploadStatus({
    required SiteAccount account,
    required int uploadId,
    CancelToken? cancelToken,
  }) async {
    _requireAuth(account, 'Sign in to check upload status.');
    final data = await _getJson(
      url: '${account.host}/uploads/$uploadId.json',
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return UploadStatus.fromJson(Map<String, dynamic>.from(data));
    }
    throw const ApiException('Unexpected upload status response format.');
  }

  /// Checks visually similar / duplicate posts via `POST/GET /iqdb_queries.json`.
  ///
  /// Supports uploading local [filePath] or in-memory [fileBytes] via multipart
  /// `POST /iqdb_queries.json`, or querying by [postId] (`search[post_id]`),
  /// [hash] (`search[hash]`), or external [url] (`search[url]`) via
  /// `GET /iqdb_queries.json`.
  Future<List<IqdbMatch>> queryIqdb({
    required SiteAccount account,
    String? filePath,
    List<int>? fileBytes,
    String? fileName,
    String? url,
    int? postId,
    String? hash,
    int? scoreCutoff,
    CancelToken? cancelToken,
  }) async {
    final trimmedFile = filePath?.trim();
    final trimmedUrl = url?.trim();
    final trimmedHash = hash?.trim();
    final hasBytes = fileBytes != null && fileBytes.isNotEmpty;
    final hasFile = trimmedFile != null && trimmedFile.isNotEmpty;
    final hasPostId = postId != null && postId > 0;
    final hasHash = trimmedHash != null && trimmedHash.isNotEmpty;
    final hasUrl = trimmedUrl != null && trimmedUrl.isNotEmpty;
    if (!hasBytes && !hasFile && !hasPostId && !hasHash && !hasUrl) {
      return const [];
    }

    if (hasBytes || hasFile) {
      final safeName = fileName?.trim();
      final multipart = hasBytes
          ? MultipartFile.fromBytes(
              fileBytes,
              filename: (safeName != null && safeName.isNotEmpty)
                  ? safeName
                  : 'image.jpg',
            )
          : await MultipartFile.fromFile(
              trimmedFile!,
              filename: safeName,
            );
      final form = FormData.fromMap({
        'search[file]': multipart,
        if (scoreCutoff != null) 'search[score_cutoff]': '$scoreCutoff',
      });
      final data = await _requestJson(
        method: 'POST',
        url: '${account.host}/iqdb_queries.json',
        data: form,
        authorizationHeader: account.authorizationHeader,
        cancelToken: cancelToken,
      );
      return IqdbMatch.parseList(data);
    }

    final data = await _getJson(
      url: '${account.host}/iqdb_queries.json',
      queryParameters: {
        if (hasPostId) 'search[post_id]': '$postId',
        if (hasHash) 'search[hash]': trimmedHash,
        if (hasUrl) 'search[url]': trimmedUrl,
        if (scoreCutoff != null) 'search[score_cutoff]': '$scoreCutoff',
      },
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );
    return IqdbMatch.parseList(data);
  }

  /// Downloads raw media bytes from [url] (for example as a fallback when a
  /// pasted CDN image URL cannot be passed directly to `search[url]`).
  Future<List<int>> downloadMediaBytes({
    required String url,
    int maxBytes = 10 * 1024 * 1024,
    CancelToken? cancelToken,
  }) async {
    final trimmed = url.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw const ApiException('Invalid media URL.');
    }
    try {
      final response = await _dio.get<List<int>>(
        trimmed,
        options: Options(
          responseType: ResponseType.bytes,
          headers: const {'User-Agent': userAgent},
        ),
        cancelToken: cancelToken,
      );
      final bytes = response.data;
      if (bytes == null || bytes.isEmpty) {
        throw const ApiException('Downloaded image was empty.');
      }
      if (bytes.length > maxBytes) {
        throw const ApiException('Image is too large to upload to IQDB.');
      }
      return bytes;
    } on DioException catch (error) {
      if (error.type == DioExceptionType.cancel) {
        throw const ApiException('Request cancelled.', isCancelled: true);
      }
      throw ApiException(
        NetworkSecurity.sanitizeErrorMessage(
          error,
          fallback: 'Could not download image from URL.',
        ),
        statusCode: error.response?.statusCode,
      );
    } on StateError {
      throw ApiException(
        _closed ? 'API client is closed.' : 'Network client is unavailable.',
        isCancelled: _closed,
      );
    }
  }

  /// Checks whether a remote URL is permitted by the site's upload whitelist via
  /// `GET /upload_whitelists/is_allowed.json`.
  Future<UploadWhitelistCheck> checkUploadWhitelist({
    required SiteAccount account,
    required String url,
    CancelToken? cancelToken,
  }) async {
    _requireAuth(account, 'Sign in to check URL upload whitelist.');
    final trimmed = url.trim();
    final data = await _getJson(
      url: '${account.host}/upload_whitelists/is_allowed.json',
      queryParameters: {'url': trimmed},
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return UploadWhitelistCheck.fromJson(
        Map<String, dynamic>.from(data),
        fallbackUrl: trimmed,
      );
    }
    throw const ApiException('Unexpected whitelist check response.');
  }

  /// Fetches the full upload whitelist rule list via `GET /upload_whitelists.json`
  /// for instant client-side direct URL validation during uploads.
  Future<List<UploadWhitelistRule>> fetchUploadWhitelists({
    required SiteAccount account,
    int limit = 320,
    CancelToken? cancelToken,
  }) async {
    final data = await _getJson(
      url: '${account.host}/upload_whitelists.json',
      queryParameters: {'limit': limit.clamp(1, 320)},
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );
    if (data is List) {
      return [
        for (final item in data)
          if (item is Map)
            UploadWhitelistRule.fromJson(Map<String, dynamic>.from(item)),
      ];
    }
    return const [];
  }

  /// Attempts to fetch optional server-side URL rewrite rules via
  /// `GET /upload_url_rules.json`. Returns an empty list gracefully when the
  /// endpoint is restricted or unsupported on the active host.
  Future<List<UploadUrlRewriteRule>> fetchUploadUrlRules({
    required SiteAccount account,
    CancelToken? cancelToken,
  }) async {
    if (account.isAnonymous) return const [];
    try {
      final data = await _getJson(
        url: '${account.host}/upload_url_rules.json',
        queryParameters: const {'limit': 320},
        authorizationHeader: account.authorizationHeader,
        cancelToken: cancelToken,
      );
      if (data is List) {
        return [
          for (final item in data)
            if (item is Map)
              UploadUrlRewriteRule.fromJson(Map<String, dynamic>.from(item)),
        ];
      }
      if (data is Map && data['upload_url_rules'] is List) {
        return [
          for (final item in (data['upload_url_rules'] as List))
            if (item is Map)
              UploadUrlRewriteRule.fromJson(Map<String, dynamic>.from(item)),
        ];
      }
    } on ApiException {
      return const [];
    }
    return const [];
  }

  /// Fetches the signed-in user's remaining upload limit via
  /// `GET /users/{username}/upload_limit.json`.
  Future<UserUploadLimit?> fetchUploadLimit({
    required SiteAccount account,
    CancelToken? cancelToken,
  }) async {
    if (account.isAnonymous || account.username == null) return null;
    final encodedName = Uri.encodeComponent(account.username!);
    final data = await _getJson(
      url: '${account.host}/users/$encodedName/upload_limit.json',
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return UserUploadLimit.fromJson(Map<String, dynamic>.from(data));
    }
    return null;
  }

  /// Fetches an existing pool by ID via `GET /pools/{poolId}.json`.
  Future<PoolSummary> fetchPool({
    required SiteAccount account,
    required int poolId,
    CancelToken? cancelToken,
  }) async {
    final data = await _getJson(
      url: '${account.host}/pools/$poolId.json',
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return PoolSummary.fromJson(Map<String, dynamic>.from(data));
    }
    throw ApiException('Pool #$poolId not found.', statusCode: 404);
  }

  /// Browses pools via `GET /pools.json` with optional name search, category
  /// (`series` / `collection`), sort order, and page number.
  Future<List<PoolSummary>> fetchPools({
    required SiteAccount account,
    String? nameMatches,
    String? category,
    String order = 'updated_at',
    int page = 1,
    int limit = 30,
    CancelToken? cancelToken,
  }) async {
    final query = <String, dynamic>{
      'limit': limit.clamp(1, 320),
      'page': page.clamp(1, 750),
      if (order.trim().isNotEmpty) 'search[order]': order.trim(),
      if (nameMatches != null && nameMatches.trim().isNotEmpty)
        'search[name_matches]': nameMatches.trim(),
      if (category != null && category.trim().isNotEmpty)
        'search[category]': category.trim(),
    };
    final data = await _getJson(
      url: '${account.host}/pools.json',
      queryParameters: query,
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );
    if (data is! List) return const [];
    return [
      for (final item in data)
        if (item is Map) PoolSummary.fromJson(Map<String, dynamic>.from(item)),
    ];
  }

  /// Fetches forum topics via `GET /forum_topics.json`.
  Future<List<ForumTopic>> fetchForumTopics({
    required SiteAccount account,
    String? titleMatches,
    int? categoryId,
    String order = 'sticky',
    int page = 1,
    int limit = 35,
    CancelToken? cancelToken,
  }) async {
    final query = <String, dynamic>{
      'limit': limit.clamp(1, 320),
      'page': page.clamp(1, 750),
      if (order.trim().isNotEmpty) 'search[order]': order.trim(),
      if (titleMatches != null && titleMatches.trim().isNotEmpty)
        'search[title_matches]': titleMatches.trim(),
      if (categoryId != null && categoryId > 0)
        'search[category_id]': categoryId,
    };
    final data = await _getJson(
      url: '${account.host}/forum_topics.json',
      queryParameters: query,
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );
    if (data is! List) return const [];
    return [
      for (final item in data)
        if (item is Map) ForumTopic.fromJson(Map<String, dynamic>.from(item)),
    ];
  }

  /// Fetches forum posts for a topic (or global search) via `GET /forum_posts.json`.
  Future<List<ForumPost>> fetchForumPosts({
    required SiteAccount account,
    int? topicId,
    String? bodyMatches,
    String order = 'id_asc',
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final query = <String, dynamic>{
      'limit': limit.clamp(1, 320),
      'page': page.clamp(1, 750),
      if (order.trim().isNotEmpty) 'search[order]': order.trim(),
      if (topicId != null && topicId > 0) 'search[topic_id]': topicId,
      if (bodyMatches != null && bodyMatches.trim().isNotEmpty)
        'search[body_matches]': bodyMatches.trim(),
    };
    final data = await _getJson(
      url: '${account.host}/forum_posts.json',
      queryParameters: query,
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );
    if (data is! List) return const [];
    return [
      for (final item in data)
        if (item is Map) ForumPost.fromJson(Map<String, dynamic>.from(item)),
    ];
  }

  /// Creates a reply in a forum topic via `POST /forum_posts.json`.
  Future<ForumPost> createForumPost({
    required SiteAccount account,
    required int topicId,
    required String body,
    bool doNotBumpTopic = false,
    CancelToken? cancelToken,
  }) async {
    _requireAuth(account, 'Sign in to reply to forum topics.');
    final data = await _requestJson(
      method: 'POST',
      url: '${account.host}/forum_posts.json',
      data: {
        'forum_post[topic_id]': '$topicId',
        'forum_post[body]': body.trim(),
        if (doNotBumpTopic) 'forum_post[do_not_bump_topic]': 'true',
      },
      contentType: Headers.formUrlEncodedContentType,
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return ForumPost.fromJson(Map<String, dynamic>.from(data));
    }
    return ForumPost(id: 0, topicId: topicId, body: body.trim());
  }

  /// Creates a new forum topic via `POST /forum_topics.json`.
  Future<ForumTopic> createForumTopic({
    required SiteAccount account,
    required String title,
    required int categoryId,
    required String body,
    CancelToken? cancelToken,
  }) async {
    _requireAuth(account, 'Sign in to create a forum topic.');
    final data = await _requestJson(
      method: 'POST',
      url: '${account.host}/forum_topics.json',
      data: {
        'forum_topic[title]': title.trim(),
        'forum_topic[category_id]': '$categoryId',
        'forum_topic[original_post_attributes][body]': body.trim(),
      },
      contentType: Headers.formUrlEncodedContentType,
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return ForumTopic.fromJson(Map<String, dynamic>.from(data));
    }
    return ForumTopic(
      id: 0,
      title: title.trim(),
      categoryId: categoryId,
      responseCount: 1,
    );
  }

  /// Searches pools by name via `GET /pools.json`.
  Future<List<PoolSummary>> searchPools({
    required SiteAccount account,
    required String nameMatches,
    int limit = 10,
    CancelToken? cancelToken,
  }) async {
    final trimmed = nameMatches.trim();
    if (trimmed.isEmpty) return const [];
    final data = await _getJson(
      url: '${account.host}/pools.json',
      queryParameters: {
        'search[name_matches]': trimmed,
        'limit': limit,
      },
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );
    if (data is! List) return const [];
    final pools = <PoolSummary>[];
    for (final item in data) {
      if (item is Map<String, dynamic>) {
        pools.add(PoolSummary.fromJson(item));
      } else if (item is Map) {
        pools.add(PoolSummary.fromJson(Map<String, dynamic>.from(item)));
      }
    }
    return pools;
  }

  /// Creates a new pool via `POST /pools.json`, optionally populated with
  /// [postIds] in exact order.
  Future<PoolSummary> createPool({
    required SiteAccount account,
    required String name,
    String description = '',
    String category = 'series',
    bool isActive = true,
    List<int> postIds = const [],
    CancelToken? cancelToken,
  }) async {
    _requireAuth(account, 'Sign in to create pools.');
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) {
      throw const ApiException('Enter a pool name.');
    }

    final payload = <String, dynamic>{
      'pool[name]': trimmedName,
      if (description.trim().isNotEmpty)
        'pool[description]': description.trim(),
      'pool[category]': category,
      'pool[is_active]': isActive ? 'true' : 'false',
      if (postIds.isNotEmpty) 'pool[post_ids_string]': postIds.join(' '),
    };

    final data = await _requestJson(
      method: 'POST',
      url: '${account.host}/pools.json',
      data: payload,
      contentType: Headers.formUrlEncodedContentType,
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return PoolSummary.fromJson(Map<String, dynamic>.from(data));
    }
    throw const ApiException('Unexpected create pool response.');
  }

  /// Appends a single [postId] to an existing pool via `POST /pool_element.json`.
  Future<PoolSummary?> addPostToPool({
    required SiteAccount account,
    required int poolId,
    required int postId,
    CancelToken? cancelToken,
  }) async {
    _requireAuth(account, 'Sign in to add posts to pools.');
    final data = await _requestJson(
      method: 'POST',
      url: '${account.host}/pool_element.json',
      data: {
        'pool_id': '$poolId',
        'post_id': '$postId',
      },
      contentType: Headers.formUrlEncodedContentType,
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return PoolSummary.fromJson(Map<String, dynamic>.from(data));
    }
    return null;
  }

  void _requireAuth(SiteAccount account, String message) {
    if (account.isAnonymous) {
      throw ApiException(message, statusCode: 401, isUnauthorized: true);
    }
  }

  Future<dynamic> _getJson({
    required String url,
    Map<String, dynamic>? queryParameters,
    String? authorizationHeader,
    CancelToken? cancelToken,
    ApiRequestPriority priority = ApiRequestPriority.normal,
  }) {
    return _requestJson(
      method: 'GET',
      url: url,
      queryParameters: queryParameters,
      authorizationHeader: authorizationHeader,
      cancelToken: cancelToken,
      priority: priority,
    );
  }

  static bool _isIdempotentMethod(String method) {
    return switch (method.toUpperCase()) {
      'GET' || 'HEAD' || 'PUT' || 'DELETE' => true,
      _ => false,
    };
  }

  static bool _isSafeReadMethod(String method) {
    return switch (method.toUpperCase()) {
      'GET' || 'HEAD' => true,
      _ => false,
    };
  }

  static bool _isTimeoutException(DioExceptionType type) {
    return type == DioExceptionType.connectionTimeout ||
        type == DioExceptionType.sendTimeout ||
        type == DioExceptionType.receiveTimeout;
  }

  static Future<dynamic> _decodeJsonBody(String rawBody) async {
    if (!kIsWeb && rawBody.length > _isolateParseThresholdBytes) {
      try {
        return await Isolate.run(() => jsonDecode(rawBody));
      } on UnsupportedError {
        return jsonDecode(rawBody);
      }
    }
    return jsonDecode(rawBody);
  }

  static Future<List<PostSummary>> _decodePostSummaries(
    String? rawBody, {
    int? statusCode,
  }) async {
    if (rawBody == null || rawBody.trim().isEmpty) return const [];
    try {
      if (!kIsWeb && rawBody.length > _isolateParseThresholdBytes) {
        try {
          return await Isolate.run(() => _parsePostSummariesSync(rawBody));
        } on UnsupportedError {
          return _parsePostSummariesSync(rawBody);
        }
      }
      return _parsePostSummariesSync(rawBody);
    } on FormatException {
      throw ApiException(
        'Site returned an unexpected non-JSON response.',
        statusCode: statusCode,
      );
    }
  }

  static List<PostSummary> _parsePostSummariesSync(String rawBody) {
    return PostSummary.parseList(jsonDecode(rawBody));
  }

  static const int _maxRedirects = 5;

  Future<({String? body, int statusCode})> _requestRawBody({
    required String method,
    required String url,
    Map<String, dynamic>? queryParameters,
    Object? data,
    String? contentType,
    String? authorizationHeader,
    bool followRedirects = true,
    bool acceptRedirectAsSuccess = false,
    CancelToken? cancelToken,
    ApiRequestPriority priority = ApiRequestPriority.normal,
  }) async {
    final isIdempotent = _isIdempotentMethod(method);
    final isSafeRead = _isSafeReadMethod(method);
    final effectivePriority = _resolvePriority(priority);
    final initialUri = Uri.tryParse(url);
    final maxAttempts = 1 + (maxRateLimitRetries < 0 ? 0 : maxRateLimitRetries);
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      if (_closed) {
        throw const ApiException('API client is closed.', isCancelled: true);
      }
      try {
        var currentUrl = url;
        var currentQueryParameters = queryParameters;
        var currentAuthHeader = authorizationHeader;
        late Response<String> response;
        var redirectHop = 0;

        while (true) {
          response = await _rateLimiter.schedule(
            () {
              if (_closed) {
                throw const ApiException(
                  'API client is closed.',
                  isCancelled: true,
                );
              }
              return _dio.request<String>(
                currentUrl,
                data: data,
                queryParameters: currentQueryParameters,
                cancelToken: cancelToken,
                options: Options(
                  method: method,
                  contentType: contentType,
                  responseType: ResponseType.plain,
                  followRedirects: false,
                  validateStatus: (status) => status != null && status < 600,
                  headers: {
                    'User-Agent': userAgent,
                    'Authorization': ?currentAuthHeader,
                  },
                ),
              );
            },
            cancelToken: cancelToken,
            priority: effectivePriority,
          );
          if (_closed) {
            throw const ApiException('API client is closed.', isCancelled: true);
          }

          final hopStatus = response.statusCode ?? 0;
          if (hopStatus >= 300 && hopStatus < 400) {
            if (acceptRedirectAsSuccess) {
              return (body: null, statusCode: hopStatus);
            }
            if (!followRedirects || !isSafeRead) {
              throw ApiException(
                'Unexpected redirect ($hopStatus).',
                statusCode: hopStatus,
              );
            }
            if (redirectHop >= _maxRedirects) {
              throw ApiException(
                'Too many redirects ($hopStatus).',
                statusCode: hopStatus,
              );
            }
            final location = response.headers.value('location')?.trim();
            if (location == null || location.isEmpty) {
              throw ApiException(
                'Redirect response missing destination ($hopStatus).',
                statusCode: hopStatus,
              );
            }
            final currentUri = Uri.tryParse(currentUrl);
            if (currentUri == null) {
              throw ApiException(
                'Invalid redirect base URL ($hopStatus).',
                statusCode: hopStatus,
              );
            }
            final resolvedNext = currentUri.resolve(location);
            final Uri validatedNext;
            try {
              validatedNext = NetworkSecurity.validateEndpointUri(
                resolvedNext.toString(),
                allowLocalHttp: currentUri.scheme.toLowerCase() == 'http',
                allowRemoteHttp: false,
              );
            } on FormatException {
              throw ApiException(
                'Blocked insecure redirect ($hopStatus).',
                statusCode: hopStatus,
              );
            }
            if (currentUri.scheme.toLowerCase() == 'https' &&
                validatedNext.scheme.toLowerCase() != 'https') {
              throw ApiException(
                'Blocked insecure HTTPS downgrade redirect ($hopStatus).',
                statusCode: hopStatus,
              );
            }
            if (initialUri == null ||
                !NetworkSecurity.isSameOrigin(initialUri, validatedNext)) {
              currentAuthHeader = null;
            }
            currentUrl = validatedNext.toString();
            currentQueryParameters = null;
            redirectHop++;
            continue;
          }
          break;
        }

        final status = response.statusCode ?? 0;
        final rawBody = response.data ?? '';
        final limitHeader = response.headers.value('x-api-limit');
        if (limitHeader != null) {
          final parsedLimit = int.tryParse(limitHeader.trim());
          if (parsedLimit != null) {
            _remainingApiWriteLimit = parsedLimit;
          }
        }

        if (acceptRedirectAsSuccess && status >= 300 && status < 400) {
          return (body: null, statusCode: status);
        }

        if (status == 429 || status == 503) {
          final canRetry =
              attempt + 1 < maxAttempts &&
              !_closed &&
              cancelToken?.isCancelled != true &&
              (status == 429 || isIdempotent);
          if (canRetry) {
            final waitDuration = _computeRateLimitWaitDuration(
              attempt: attempt,
              retryAfterHeader: response.headers.value('retry-after'),
            );
            if (waitDuration > Duration.zero) {
              _rateLimiter.applyBackoff(waitDuration);
              await _delay(waitDuration);
              if (cancelToken?.isCancelled == true) {
                throw const ApiException('Request cancelled.', isCancelled: true);
              }
              if (_closed) {
                throw const ApiException(
                  'API client is closed.',
                  isCancelled: true,
                );
              }
            }
            continue;
          }
          throw ApiException(
            'Server is temporarily busy or rate-limiting requests ($status). Please try again in a moment.',
            statusCode: status,
            isRateLimited: true,
          );
        }

        if (status == 401 || status == 403) {
          final serverMessage = _extractErrorMessage(rawBody);
          throw ApiException(
            serverMessage ??
                'Authentication failed ($status). Check your username and API key.',
            statusCode: status,
            isUnauthorized: true,
          );
        }

        if (status == 404) {
          throw ApiException(
            'Endpoint or user was not found on this site (404).',
            statusCode: status,
          );
        }

        if (status == 406) {
          final serverMessage = _extractErrorMessage(rawBody);
          throw ApiException(
            serverMessage ??
                'The site rejected this request (406). Check that tag names are valid and no duplicate pending request already exists.',
            statusCode: status,
          );
        }

        if (status < 200 || status >= 300) {
          final serverMessage = _extractErrorMessage(rawBody);
          throw ApiException(
            serverMessage ?? 'Request failed with HTTP status $status.',
            statusCode: status,
          );
        }

        if (status == 204 || rawBody.trim().isEmpty) {
          return (body: null, statusCode: status);
        }
        return (body: rawBody, statusCode: status);
      } on DioException catch (error) {
        if (CancelToken.isCancel(error) || cancelToken?.isCancelled == true) {
          throw const ApiException('Request cancelled.', isCancelled: true);
        }
        final status = error.response?.statusCode;
        final isTransientNetwork =
            isSafeRead &&
            (error.type == DioExceptionType.connectionTimeout ||
                error.type == DioExceptionType.receiveTimeout ||
                error.type == DioExceptionType.connectionError);
        final isRateLimitStatus =
            status == 429 || (status == 503 && isIdempotent);
        final canRetryRateLimit =
            attempt + 1 < maxAttempts &&
            !_closed &&
            cancelToken?.isCancelled != true &&
            isRateLimitStatus;
        final canRetryTransient =
            attempt == 0 &&
            !_closed &&
            cancelToken?.isCancelled != true &&
            isTransientNetwork;
        if (canRetryRateLimit || canRetryTransient) {
          final waitDuration = canRetryRateLimit
              ? _computeRateLimitWaitDuration(
                  attempt: attempt,
                  retryAfterHeader: error.response?.headers.value('retry-after'),
                )
              : retryDelay;
          if (waitDuration > Duration.zero) {
            if (canRetryRateLimit) {
              _rateLimiter.applyBackoff(waitDuration);
            }
            await _delay(waitDuration);
            if (cancelToken?.isCancelled == true) {
              throw const ApiException('Request cancelled.', isCancelled: true);
            }
            if (_closed) {
              throw const ApiException(
                'API client is closed.',
                isCancelled: true,
              );
            }
          }
          continue;
        }
        if (status == 429 || status == 503) {
          throw ApiException(
            'Server is temporarily busy or rate-limiting requests ($status). Please try again in a moment.',
            statusCode: status,
            isRateLimited: true,
          );
        }
        if (_isTimeoutException(error.type)) {
          throw ApiException(
            'Request timed out. Check your connection and try again.',
            statusCode: status,
          );
        }
        throw ApiException(
          NetworkSecurity.sanitizeErrorMessage(
            error,
            fallback: 'Network request failed. Check your connection.',
          ),
          statusCode: status,
          isUnauthorized: status == 401 || status == 403,
        );
      } on StateError {
        throw ApiException(
          _closed ? 'API client is closed.' : 'Network client is unavailable.',
          isCancelled: _closed,
        );
      }
    }
    throw const ApiException('Request failed after retry.');
  }

  Future<dynamic> _requestJson({
    required String method,
    required String url,
    Map<String, dynamic>? queryParameters,
    Object? data,
    String? contentType,
    String? authorizationHeader,
    bool followRedirects = true,
    bool acceptRedirectAsSuccess = false,
    CancelToken? cancelToken,
    ApiRequestPriority priority = ApiRequestPriority.normal,
  }) async {
    final raw = await _requestRawBody(
      method: method,
      url: url,
      queryParameters: queryParameters,
      data: data,
      contentType: contentType,
      authorizationHeader: authorizationHeader,
      followRedirects: followRedirects,
      acceptRedirectAsSuccess: acceptRedirectAsSuccess,
      cancelToken: cancelToken,
      priority: priority,
    );
    final rawBody = raw.body;
    if (rawBody == null) return null;
    try {
      return await _decodeJsonBody(rawBody);
    } on FormatException {
      throw ApiException(
        'Site returned an unexpected non-JSON response.',
        statusCode: raw.statusCode,
      );
    }
  }

  /// Executes a rate-limited `GET` request against a relative [path] on
  /// [account.host], sharing retry, auth, User-Agent, and error-parsing logic.
  Future<dynamic> getEndpointJson({
    required SiteAccount account,
    required String path,
    Map<String, dynamic>? queryParameters,
    bool requireAuth = false,
    String authErrorMessage = 'Sign in to access this section.',
    CancelToken? cancelToken,
    ApiRequestPriority priority = ApiRequestPriority.normal,
  }) {
    if (requireAuth) _requireAuth(account, authErrorMessage);
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    return _getJson(
      url: '${account.host}$normalizedPath',
      queryParameters: queryParameters,
      authorizationHeader: account.authorizationHeader,
      cancelToken: cancelToken,
      priority: priority,
    );
  }

  /// Executes a rate-limited authenticated form mutation (`POST`, `PATCH`,
  /// `PUT`, or `DELETE`) against a relative [path] on [account.host].
  Future<dynamic> mutateEndpointJson({
    required SiteAccount account,
    required String method,
    required String path,
    Map<String, dynamic>? queryParameters,
    Object? formData,
    String authErrorMessage = 'Sign in to perform this action.',
    bool followRedirects = true,
    bool acceptRedirectAsSuccess = false,
    CancelToken? cancelToken,
  }) {
    _requireAuth(account, authErrorMessage);
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    return _requestJson(
      method: method,
      url: '${account.host}$normalizedPath',
      queryParameters: queryParameters,
      data: formData,
      contentType: formData != null ? Headers.formUrlEncodedContentType : null,
      authorizationHeader: account.authorizationHeader,
      followRedirects: followRedirects,
      acceptRedirectAsSuccess: acceptRedirectAsSuccess,
      cancelToken: cancelToken,
    );
  }

  String? _extractErrorMessage(String rawBody) {
    final trimmed = rawBody.trim();
    if (trimmed.isEmpty || trimmed.startsWith('<')) return null;
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is! Map) return null;
      return _extractErrorMessageFromMap(decoded);
    } catch (_) {
      return null;
    }
  }

  String? _extractErrorMessageFromMap(Map decoded) {
    if (decoded['message'] is String &&
        (decoded['message'] as String).trim().isNotEmpty) {
      return (decoded['message'] as String).trim();
    }
    if (decoded['reason'] is String &&
        (decoded['reason'] as String).trim().isNotEmpty) {
      return (decoded['reason'] as String).trim();
    }
    if (decoded['error'] is String &&
        (decoded['error'] as String).trim().isNotEmpty) {
      return (decoded['error'] as String).trim();
    }
    final errors = decoded['errors'];
    if (errors is List && errors.isNotEmpty) {
      final parts = errors
          .whereType<String>()
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList(growable: false);
      if (parts.isNotEmpty) return parts.join('; ');
    }
    if (errors is Map && errors.isNotEmpty) {
      final parts = <String>[];
      for (final entry in errors.entries) {
        final value = entry.value;
        if (value is List) {
          final joined = value
              .whereType<String>()
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty)
              .join(', ');
          if (joined.isNotEmpty) {
            parts.add(
              entry.key == 'base' ? joined : '${entry.key}: $joined',
            );
          }
        } else if (value is String && value.trim().isNotEmpty) {
          parts.add(
            entry.key == 'base' ? value.trim() : '${entry.key}: ${value.trim()}',
          );
        }
      }
      if (parts.isNotEmpty) return parts.join('; ');
    }
    return null;
  }
}
