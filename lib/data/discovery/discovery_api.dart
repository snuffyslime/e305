import 'package:dio/dio.dart';

import '../accounts/site_account.dart';
import '../api/e621_api_client.dart';
import '../posts/post_summary.dart';

/// A single recommended or visually matched post returned by similarity or IQDB
/// discovery endpoints.
class SimilarPostMatch {
  const SimilarPostMatch({
    required this.post,
    this.score,
    required this.sourceLabel,
    this.explanation,
  });

  /// Matched post summary ready for grid display or opening in `PostViewerScreen`.
  final PostSummary post;

  /// Raw similarity or recommendation score returned by the server, if present.
  ///
  /// For IQDB queries this is typically in `0..100`; for `similar/artist` and
  /// `similar/tags` recommendations it may be a normalized float (`0..1`) or a
  /// model score.
  final double? score;

  /// Origin of this match, e.g. `'artist'`, `'tags'`, `'iqdb'`, or `'md5'`.
  final String sourceLabel;

  /// Optional human-readable explanation returned by `PostRecommendation`.
  final String? explanation;

  /// Rounded percentage (`0..100`) suitable for similarity badges, or `null`
  /// when no score was returned.
  int? get similarityPercent {
    final value = score;
    if (value == null || !value.isFinite) return null;
    if (sourceLabel == 'iqdb') {
      return value.round().clamp(0, 100);
    }
    if (value >= 0.0 && value <= 1.0) {
      return (value * 100).round().clamp(0, 100);
    }
    return value.round().clamp(0, 100);
  }
}

/// Result of `GET /posts/count.json` indicating how many posts match a query
/// and whether the server capped the count.
class PostCountResult {
  const PostCountResult({
    required this.count,
    required this.capped,
  });

  final int count;
  final bool capped;

  /// Human-readable count label with comma grouping and a trailing `+` when
  /// [capped] is `true` (e.g. `1,250` or `100,000+`).
  String get formattedCount {
    final formatted = _formatWithCommas(count < 0 ? 0 : count);
    return capped ? '$formatted+' : formatted;
  }

  /// Compact count label (e.g. `842`, `1.3K`, `100K+`, `2.4M+`).
  String get compactLabel {
    final safe = count < 0 ? 0 : count;
    final String base;
    if (safe >= 1000000) {
      final tenths = (safe + 50000) ~/ 100000;
      base = '${tenths ~/ 10}.${tenths % 10}M';
    } else if (safe >= 1000) {
      final tenths = (safe + 50) ~/ 100;
      base = '${tenths ~/ 10}.${tenths % 10}K';
    } else {
      base = '$safe';
    }
    return capped ? '$base+' : base;
  }

  factory PostCountResult.fromJson(Map<String, dynamic> json) {
    final nestedCounts = _asMap(json['counts']);
    final count =
        _asInt(json['count']) ?? _asInt(nestedCounts?['posts']) ?? 0;
    final capped = json['capped'] == true;
    return PostCountResult(count: count, capped: capped);
  }

  static String _formatWithCommas(int value) {
    final digits = value.toString();
    final buffer = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      final remaining = digits.length - i;
      if (i > 0 && remaining % 3 == 0) {
        buffer.write(',');
      }
      buffer.write(digits[i]);
    }
    return buffer.toString();
  }
}

/// Native discovery API wrapping e621/e926 similarity recommendations, IQDB
/// reverse image search, MD5 lookup, random post, post counts, and sequential
/// post navigation.
class DiscoveryApi {
  const DiscoveryApi(this._client);

  final E621ApiClient _client;

  /// Fetches recommended posts by similar artist via
  /// `GET /posts/{postId}/similar/artist.json`.
  Future<List<SimilarPostMatch>> fetchSimilarByArtist({
    required SiteAccount account,
    required int postId,
    int limit = 20,
    String? page,
    CancelToken? cancelToken,
  }) async {
    final data = await _client.getEndpointJson(
      account: account,
      path: '/posts/$postId/similar/artist.json',
      queryParameters: {
        'limit': limit.clamp(1, 320),
        if (page != null && page.trim().isNotEmpty) 'page': page.trim(),
      },
      cancelToken: cancelToken,
    );
    return parseSimilarPosts(data, sourceLabel: 'artist');
  }

  /// Fetches recommended posts with similar tags via
  /// `GET /posts/{postId}/similar/tags.json`.
  Future<List<SimilarPostMatch>> fetchSimilarByTags({
    required SiteAccount account,
    required int postId,
    int limit = 20,
    String? page,
    CancelToken? cancelToken,
  }) async {
    final data = await _client.getEndpointJson(
      account: account,
      path: '/posts/$postId/similar/tags.json',
      queryParameters: {
        'limit': limit.clamp(1, 320),
        if (page != null && page.trim().isNotEmpty) 'page': page.trim(),
      },
      cancelToken: cancelToken,
    );
    return parseSimilarPosts(data, sourceLabel: 'tags');
  }

  /// Searches visually similar posts via `POST/GET /iqdb_queries.json`.
  ///
  /// When [filePath] or [fileBytes] is non-empty, delegates to a multipart
  /// `POST /iqdb_queries.json` (`search[file]` + optional `search[score_cutoff]`).
  /// Otherwise sends `GET /iqdb_queries.json` with `search[url]`,
  /// `search[post_id]`, `search[hash]`, and optional `search[score_cutoff]`.
  Future<List<SimilarPostMatch>> queryIqdb({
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
    final hasBytes = fileBytes != null && fileBytes.isNotEmpty;
    final hasFile = trimmedFile != null && trimmedFile.isNotEmpty;
    if (hasBytes || hasFile) {
      final rawMatches = await _client.queryIqdb(
        account: account,
        filePath: hasBytes ? null : trimmedFile,
        fileBytes: hasBytes ? fileBytes : null,
        fileName: fileName,
        scoreCutoff: scoreCutoff,
        cancelToken: cancelToken,
      );
      if (rawMatches.isEmpty) return const [];

      final missingIds = <int>[
        for (final match in rawMatches)
          if (match.summary == null || match.summary!.id <= 0) match.postId,
      ];
      final hydrated = <int, PostSummary>{};
      if (missingIds.isNotEmpty) {
        try {
          final fetched = await _client.fetchPostsByIdsExtended(
            account: account,
            ids: missingIds,
            cancelToken: cancelToken,
          );
          for (final post in fetched) {
            hydrated[post.id] = post;
          }
        } on ApiException {
          // Fall back to minimal PostSummary stubs if hydration fails.
        }
      }

      return [
        for (final match in rawMatches)
          SimilarPostMatch(
            post: (match.summary != null && match.summary!.id > 0)
                ? match.summary!
                : (hydrated[match.postId] ?? _minimalPostSummary(match.postId)),
            score: match.score,
            sourceLabel: 'iqdb',
          ),
      ];
    }

    final trimmedUrl = url?.trim();
    final trimmedHash = hash?.trim();
    final hasUrl = trimmedUrl != null && trimmedUrl.isNotEmpty;
    final hasPostId = postId != null && postId > 0;
    final hasHash = trimmedHash != null && trimmedHash.isNotEmpty;
    if (!hasUrl && !hasPostId && !hasHash) {
      return const [];
    }

    final data = await _client.getEndpointJson(
      account: account,
      path: '/iqdb_queries.json',
      queryParameters: {
        if (hasUrl) 'search[url]': trimmedUrl,
        if (hasPostId) 'search[post_id]': '$postId',
        if (hasHash) 'search[hash]': trimmedHash,
        if (scoreCutoff != null) 'search[score_cutoff]': '$scoreCutoff',
      },
      cancelToken: cancelToken,
    );
    return parseIqdbMatches(data);
  }

  /// Looks up a single post by exact MD5 hash via
  /// `GET /posts.json?md5={md5}&mode=extended`.
  ///
  /// Returns `null` when no post matches the hash (including `404` responses).
  Future<PostSummary?> fetchPostByMd5({
    required SiteAccount account,
    required String md5,
    CancelToken? cancelToken,
  }) async {
    final normalized = md5.trim().toLowerCase();
    if (normalized.isEmpty) return null;
    try {
      final data = await _client.getEndpointJson(
        account: account,
        path: '/posts.json',
        queryParameters: {'md5': normalized, 'mode': 'extended'},
        cancelToken: cancelToken,
      );
      return _parseSinglePost(data);
    } on ApiException catch (error) {
      if (error.statusCode == 404) return null;
      rethrow;
    }
  }

  /// Fetches a single random post matching optional [tags] via
  /// `GET /posts/random.json?mode=extended&tags=...`.
  ///
  /// Returns `null` when no matching post exists (`404`).
  Future<PostSummary?> fetchRandomPost({
    required SiteAccount account,
    String tags = '',
    CancelToken? cancelToken,
  }) async {
    final trimmedTags = tags.trim();
    try {
      final data = await _client.getEndpointJson(
        account: account,
        path: '/posts/random.json',
        queryParameters: {
          'mode': 'extended',
          if (trimmedTags.isNotEmpty) 'tags': trimmedTags,
        },
        cancelToken: cancelToken,
      );
      return _parseSinglePost(data);
    } on ApiException catch (error) {
      if (error.statusCode == 404) return null;
      rethrow;
    }
  }

  /// Fetches the post count for [tags] via `GET /posts/count.json?tags=...`.
  Future<PostCountResult> fetchPostCount({
    required SiteAccount account,
    required String tags,
    CancelToken? cancelToken,
  }) async {
    final data = await _client.getEndpointJson(
      account: account,
      path: '/posts/count.json',
      queryParameters: {'tags': tags.trim()},
      cancelToken: cancelToken,
    );
    final map = _asMap(data);
    if (map == null) {
      throw const ApiException('Unexpected post count response format.');
    }
    return PostCountResult.fromJson(map);
  }

  /// Fetches the previous or next post in sequence via
  /// `GET /posts/{postId}/show_seq.json?seq={seq}&mode=extended`.
  ///
  /// [seq] must be `'next'` or `'prev'`. Returns `null` on `404`.
  Future<PostSummary?> fetchSequentialPost({
    required SiteAccount account,
    required int postId,
    required String seq,
    CancelToken? cancelToken,
  }) async {
    final normalizedSeq = seq.trim().toLowerCase();
    if (normalizedSeq != 'next' && normalizedSeq != 'prev') {
      throw ArgumentError.value(
        seq,
        'seq',
        "Expected 'next' or 'prev'.",
      );
    }
    try {
      final data = await _client.getEndpointJson(
        account: account,
        path: '/posts/$postId/show_seq.json',
        queryParameters: {'seq': normalizedSeq, 'mode': 'extended'},
        cancelToken: cancelToken,
      );
      return _parseSinglePost(data);
    } on ApiException catch (error) {
      if (error.statusCode == 404) return null;
      rethrow;
    }
  }

  /// Parses `RecommendedPosts+PostData` payloads returned by
  /// `GET /posts/{id}/similar/artist.json` and `similar/tags.json`.
  ///
  /// Supports the canonical OpenAPI schema (`results` + `post_data`), as well
  /// as alternate shapes using `recommendations` / `posts` or bare arrays.
  static List<SimilarPostMatch> parseSimilarPosts(
    dynamic data, {
    required String sourceLabel,
  }) {
    if (data is List) {
      final matches = <SimilarPostMatch>[];
      for (final item in data) {
        final map = _asMap(item);
        if (map == null) continue;
        final nestedPost = _asMap(map['post']);
        final post = _parsePostSummaryFromMap(nestedPost ?? map);
        if (post == null || post.id <= 0) continue;
        matches.add(
          SimilarPostMatch(
            post: post,
            score: _asDouble(map['score']),
            sourceLabel: sourceLabel,
            explanation: _asNonEmptyString(map['explanation']),
          ),
        );
      }
      return matches;
    }

    final root = _asMap(data);
    if (root == null) return const [];

    // Collect post summaries from `post_data` and/or `posts`.
    final postsById = <int, PostSummary>{};
    final orderedPosts = <PostSummary>[];
    final rawPostData = root['post_data'] ?? root['posts'];
    if (rawPostData is List) {
      for (final item in rawPostData) {
        final map = _asMap(item);
        if (map == null) continue;
        final summary = _parsePostSummaryFromMap(map);
        if (summary != null && summary.id > 0) {
          postsById[summary.id] = summary;
          orderedPosts.add(summary);
        }
      }
    }

    // Join recommendation metadata (`results` or `recommendations`) with posts.
    final rawRecs = root['results'] ?? root['recommendations'];
    if (rawRecs is List && rawRecs.isNotEmpty) {
      final matches = <SimilarPostMatch>[];
      final seenIds = <int>{};
      for (final item in rawRecs) {
        final rec = _asMap(item);
        if (rec == null) continue;
        final embeddedPost = _asMap(rec['post']);
        final parsedEmbedded = embeddedPost != null
            ? _parsePostSummaryFromMap(embeddedPost)
            : null;
        final postId = _asInt(rec['post_id']) ?? parsedEmbedded?.id ?? 0;
        if (postId <= 0 || !seenIds.add(postId)) continue;
        final post = postsById[postId] ?? parsedEmbedded;
        if (post == null) continue;
        matches.add(
          SimilarPostMatch(
            post: post,
            score: _asDouble(rec['score']),
            sourceLabel: sourceLabel,
            explanation: _asNonEmptyString(rec['explanation']),
          ),
        );
      }
      if (matches.isNotEmpty) return matches;
    }

    return [
      for (final post in orderedPosts)
        SimilarPostMatch(post: post, score: null, sourceLabel: sourceLabel),
    ];
  }

  /// Parses both modern `[IQDBResponseV2]` (`{score, post_id, post: BasicPost}`)
  /// and legacy `[IQDBResponse]` (`{score, post_id, post: {posts: IQDBPost}}`)
  /// payloads into [SimilarPostMatch] records sorted by descending similarity.
  static List<SimilarPostMatch> parseIqdbMatches(dynamic data) {
    final List<dynamic> rawItems;
    if (data is List) {
      rawItems = data;
    } else if (data is Map && data['posts'] is List) {
      rawItems = data['posts'] as List<dynamic>;
    } else {
      return const [];
    }

    final matches = <SimilarPostMatch>[];
    final seenIds = <int>{};
    for (final item in rawItems) {
      final map = _asMap(item);
      if (map == null) continue;

      final postMap = _extractIqdbPostMap(map);
      final parsedPost = postMap != null
          ? _parsePostSummaryFromMap(postMap)
          : null;
      final postId =
          _asInt(map['post_id']) ?? parsedPost?.id ?? _asInt(map['id']) ?? 0;
      if (postId <= 0 || !seenIds.add(postId)) continue;

      final post = (parsedPost != null && parsedPost.id > 0)
          ? parsedPost
          : _minimalPostSummary(postId);
      final score = _asDouble(map['score']);

      matches.add(
        SimilarPostMatch(
          post: post,
          score: score,
          sourceLabel: 'iqdb',
        ),
      );
    }

    matches.sort((a, b) => (b.score ?? -1).compareTo(a.score ?? -1));
    return matches;
  }

  static Map<String, dynamic>? _extractIqdbPostMap(Map<String, dynamic> entry) {
    final rawPost = _asMap(entry['post']) ?? _asMap(entry['post_data']);
    if (rawPost == null) return null;

    // Legacy `IQDBResponse` wraps the post inside `post: { posts: IQDBPost }`.
    final nestedPosts = rawPost['posts'];
    if (nestedPosts is Map) {
      return Map<String, dynamic>.from(nestedPosts);
    }
    if (nestedPosts is List && nestedPosts.isNotEmpty) {
      final first = _asMap(nestedPosts.first);
      if (first != null) return first;
    }
    return rawPost;
  }

  static PostSummary? _parseSinglePost(dynamic data) {
    final posts = PostSummary.parseList(data);
    for (final post in posts) {
      if (post.id > 0) return post;
    }
    return null;
  }

  /// Normalizes legacy `IQDBPost` / `RawPost` field names (`image_width`,
  /// `image_height`, `preview_file_url`, `large_file_url`, string `duration`)
  /// before delegating to [PostSummary.fromJson].
  static PostSummary? _parsePostSummaryFromMap(Map<String, dynamic> raw) {
    final needsNormalization =
        raw.containsKey('image_width') ||
        raw.containsKey('image_height') ||
        raw.containsKey('preview_file_url') ||
        raw.containsKey('large_file_url') ||
        raw['duration'] is String;
    if (!needsNormalization) {
      return PostSummary.fromJson(raw);
    }

    final normalized = Map<String, dynamic>.from(raw);
    if (normalized['width'] == null && raw['image_width'] != null) {
      normalized['width'] = raw['image_width'];
    }
    if (normalized['height'] == null && raw['image_height'] != null) {
      normalized['height'] = raw['image_height'];
    }
    if (normalized['preview_url'] == null && raw['preview_file_url'] != null) {
      normalized['preview_url'] = raw['preview_file_url'];
    }
    if (normalized['sample_url'] == null && raw['large_file_url'] != null) {
      normalized['sample_url'] = raw['large_file_url'];
    }
    if (raw['duration'] is String) {
      normalized['duration'] = double.tryParse(raw['duration'] as String);
    }
    return PostSummary.fromJson(normalized);
  }

  static PostSummary _minimalPostSummary(int postId) {
    return PostSummary(
      id: postId,
      fileExt: '',
      width: 0,
      height: 0,
      duration: null,
      previewUrl: null,
      previewWebp: null,
      sampleUrl: null,
      fileUrl: null,
      score: 0,
      favCount: 0,
      isFavorited: false,
      rating: 'q',
    );
  }

}

Map<String, dynamic>? _asMap(dynamic value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

int? _asInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

double? _asDouble(dynamic value) {
  if (value is double) return value;
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value.trim());
  return null;
}

String? _asNonEmptyString(dynamic value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}
