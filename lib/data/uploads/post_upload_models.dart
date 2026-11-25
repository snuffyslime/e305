import '../posts/post_summary.dart';

/// Official e621 uploading guidelines URL shown prominently before uploading.
const String e621UploadingGuidelinesUrl =
    'https://e621.net/help/uploading_guidelines';

/// Payload submitted to `POST /uploads.json` as `multipart/form-data`.
class PostUploadRequest {
  const PostUploadRequest({
    this.filePath,
    this.fileName,
    this.directUrl,
    required this.tagString,
    required this.rating,
    this.source = '',
    this.description = '',
    this.parentId,
    this.asPending = false,
    this.lockedRating,
    this.lockedTags,
  });

  /// Local file path to attach as `upload[file]`.
  final String? filePath;

  /// Original filename sent alongside [filePath].
  final String? fileName;

  /// Remote direct media URL sent as `upload[direct_url]` when not uploading a local file.
  final String? directUrl;

  /// Space-separated tag string (`upload[tag_string]`).
  final String tagString;

  /// Rating code: `'s'` (safe), `'q'` (questionable), or `'e'` (explicit).
  final String rating;

  /// Newline-separated source URLs (`upload[source]`).
  final String source;

  /// Optional DText description (`upload[description]`).
  final String description;

  /// Optional parent post ID (`upload[parent_id]`).
  final int? parentId;

  /// Whether to submit as pending (`upload[as_pending]`).
  final bool asPending;

  /// Optional staff-only rating lock (`upload[locked_rating]`).
  final bool? lockedRating;

  /// Optional staff-only locked tags (`upload[locked_tags]`).
  final String? lockedTags;
}

/// Response returned by `POST /uploads.json` (both `200` success and `412`
/// duplicate/validation payloads).
class PostUploadResponse {
  const PostUploadResponse({
    required this.success,
    this.postId,
    this.uploadId,
    this.location,
    this.reason,
    this.message,
  });

  final bool success;
  final int? postId;
  final int? uploadId;
  final String? location;
  final String? reason;
  final String? message;

  bool get isDuplicate =>
      !success && (reason?.toLowerCase() == 'duplicate' || postId != null);

  factory PostUploadResponse.fromJson(
    Map<String, dynamic> json, {
    required bool defaultSuccess,
  }) {
    final postId = _asInt(json['post_id']);
    final uploadId = _asInt(json['upload_id']);
    final location = _asString(json['location']);
    final reason = _asString(json['reason']);
    final message = _asString(json['message']);
    final success = json['success'] is bool
        ? json['success'] as bool
        : defaultSuccess;
    return PostUploadResponse(
      success: success,
      postId: postId,
      uploadId: uploadId,
      location: location,
      reason: reason,
      message: message,
    );
  }
}

/// Processing status returned by `GET /uploads/{id}.json`.
class UploadStatus {
  const UploadStatus({
    required this.id,
    required this.status,
    this.postId,
    this.errorMessage,
  });

  final int id;
  final String status;
  final int? postId;
  final String? errorMessage;

  bool get isCompleted => status.toLowerCase() == 'completed';
  bool get isFailed =>
      status.toLowerCase().startsWith('error') ||
      status.toLowerCase() == 'failed';
  bool get isInProgress => !isCompleted && !isFailed;

  factory UploadStatus.fromJson(Map<String, dynamic> json) {
    return UploadStatus(
      id: _asInt(json['id']) ?? 0,
      status: _asString(json['status']) ?? 'pending',
      postId: _asInt(json['post_id']),
      errorMessage: _asString(json['error_message']) ?? _asString(json['backtrace']),
    );
  }
}

/// Visually similar/duplicate post match returned by `POST/GET /iqdb_queries.json`.
class IqdbMatch {
  const IqdbMatch({
    required this.postId,
    required this.score,
    this.summary,
  });

  final int postId;

  /// Visual similarity score percentage (`0..100`).
  final double score;

  /// Parsed post summary when present in the IQDB payload.
  final PostSummary? summary;

  static List<IqdbMatch> parseList(dynamic data) {
    final List<dynamic> rawItems;
    if (data is List) {
      rawItems = data;
    } else if (data is Map && data['posts'] is List) {
      rawItems = data['posts'] as List<dynamic>;
    } else {
      return const [];
    }

    final matches = <IqdbMatch>[];
    for (final item in rawItems) {
      final map = _asMap(item);
      if (map == null) continue;
      final postMap = _asMap(map['post']) ?? _asMap(map['post_data']);
      final summary = postMap != null ? PostSummary.fromJson(postMap) : null;
      final postId =
          _asInt(map['post_id']) ?? summary?.id ?? _asInt(map['id']) ?? 0;
      if (postId <= 0) continue;
      final score = _asDouble(map['score']) ?? 0.0;
      matches.add(IqdbMatch(postId: postId, score: score, summary: summary));
    }
    matches.sort((a, b) => b.score.compareTo(a.score));
    return matches;
  }
}

/// Result of `GET /upload_whitelists/is_allowed.json`.
class UploadWhitelistCheck {
  const UploadWhitelistCheck({
    required this.url,
    required this.isAllowed,
    this.domain,
    this.reason,
  });

  final String url;
  final bool isAllowed;
  final String? domain;
  final String? reason;

  factory UploadWhitelistCheck.fromJson(
    Map<String, dynamic> json, {
    required String fallbackUrl,
  }) {
    return UploadWhitelistCheck(
      url: _asString(json['url']) ?? fallbackUrl,
      domain: _asString(json['domain']),
      isAllowed: json['is_allowed'] == true,
      reason: _asString(json['reason']),
    );
  }
}

/// User's upload quota & permission info from `GET /users/{name}/upload_limit.json`.
class UserUploadLimit {
  const UserUploadLimit({
    this.baseUploadLimit,
    this.uploadLimit,
    this.canUploadFree = false,
    this.noFlagging = false,
    this.levelString,
  });

  final int? baseUploadLimit;
  final int? uploadLimit;
  final bool canUploadFree;
  final bool noFlagging;
  final String? levelString;

  factory UserUploadLimit.fromJson(Map<String, dynamic> json) {
    return UserUploadLimit(
      baseUploadLimit: _asInt(json['base_upload_limit']),
      uploadLimit:
          _asInt(json['upload_limit']) ??
          _asInt(json['remaining_upload_limit']) ??
          _asInt(json['post_upload_limit']),
      canUploadFree: json['can_upload_free'] == true,
      noFlagging: json['no_flagging'] == true,
      levelString: _asString(json['level_string']),
    );
  }
}

/// Summary of an e621/e926 pool returned by `/pools.json` and `/pools/{id}.json`.
class PoolSummary {
  const PoolSummary({
    required this.id,
    required this.name,
    this.description = '',
    this.category = 'series',
    this.isActive = true,
    this.postIds = const [],
    this.postCount,
    this.creatorName,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final String name;
  final String description;
  final String category;
  final bool isActive;
  final List<int> postIds;
  final int? postCount;
  final String? creatorName;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  /// Human-readable pool name with underscores turned into spaces.
  String get displayName => name.replaceAll('_', ' ');

  int get effectivePostCount => postCount ?? postIds.length;

  factory PoolSummary.fromJson(Map<String, dynamic> json) {
    final rawIds = json['post_ids'];
    final ids = <int>[];
    if (rawIds is List) {
      for (final item in rawIds) {
        final parsed = _asInt(item);
        if (parsed != null && parsed > 0) {
          ids.add(parsed);
        }
      }
    }
    return PoolSummary(
      id: _asInt(json['id']) ?? 0,
      name: _asString(json['name']) ?? '',
      description: _asString(json['description']) ?? '',
      category: _asString(json['category']) ?? 'series',
      isActive: json['is_active'] != false,
      postIds: List<int>.unmodifiable(ids),
      postCount: _asInt(json['post_count']),
      creatorName: _asString(json['creator_name']),
      createdAt: _asString(json['created_at']) != null
          ? DateTime.tryParse(_asString(json['created_at'])!)
          : null,
      updatedAt: _asString(json['updated_at']) != null
          ? DateTime.tryParse(_asString(json['updated_at'])!)
          : null,
    );
  }
}

/// Merges [sharedTags] and per-post [itemTags] into a deduplicated tag list.
///
/// Tokens in [itemTags] prefixed with `-` (e.g. `-fox`) remove that tag from
/// the inherited [sharedTags] set rather than being emitted literally, making
/// it easy to share tags across a comic/pool while excluding tags on specific
/// pages.
List<String> mergeUploadTagList(String sharedTags, String itemTags) {
  final result = <String>[];
  final seenLower = <String>{};

  void addToken(String raw) {
    final token = raw.trim();
    if (token.isEmpty) return;
    final lower = token.toLowerCase();
    if (seenLower.add(lower)) {
      result.add(token);
    }
  }

  for (final token in sharedTags.trim().split(RegExp(r'\s+'))) {
    addToken(token);
  }

  for (final raw in itemTags.trim().split(RegExp(r'\s+'))) {
    final token = raw.trim();
    if (token.isEmpty) continue;
    if (token.startsWith('-') && token.length > 1) {
      final excludeLower = token.substring(1).toLowerCase();
      if (seenLower.remove(excludeLower)) {
        result.removeWhere((t) => t.toLowerCase() == excludeLower);
      }
    } else {
      addToken(token);
    }
  }

  return result;
}

/// Space-separated merged tag string for a batch upload item.
String mergeUploadTags(String sharedTags, String itemTags) =>
    mergeUploadTagList(sharedTags, itemTags).join(' ');

/// Merges newline-separated [sharedSources] and per-post [itemSources] without
/// duplicating identical lines.
String mergeUploadSources(String sharedSources, String itemSources) {
  final lines = <String>[];
  final seen = <String>{};

  void addLines(String text) {
    for (final line in text.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      if (seen.add(trimmed)) {
        lines.add(trimmed);
      }
    }
  }

  addLines(sharedSources);
  addLines(itemSources);
  return lines.join('\n');
}

final RegExp _naturalChunkPattern = RegExp(r'(\d+|\D+)');

/// Compares two strings using natural numeric ordering so comic/pool filenames
/// sort as `page_1.png`, `page_2.png`, `page_10.png` instead of lexicographically.
int compareNaturalStrings(String a, String b) {
  final aMatches = _naturalChunkPattern
      .allMatches(a.toLowerCase())
      .map((m) => m.group(0)!)
      .toList(growable: false);
  final bMatches = _naturalChunkPattern
      .allMatches(b.toLowerCase())
      .map((m) => m.group(0)!)
      .toList(growable: false);

  final count = aMatches.length < bMatches.length
      ? aMatches.length
      : bMatches.length;
  for (var i = 0; i < count; i++) {
    final ca = aMatches[i];
    final cb = bMatches[i];
    if (ca == cb) continue;

    final na = BigInt.tryParse(ca);
    final nb = BigInt.tryParse(cb);
    if (na != null && nb != null) {
      final cmp = na.compareTo(nb);
      if (cmp != 0) return cmp;
      // Tie-break different zero-padding by length (e.g. "01" before "001").
      if (ca.length != cb.length) return ca.length.compareTo(cb.length);
    } else {
      return ca.compareTo(cb);
    }
  }
  return aMatches.length.compareTo(bMatches.length);
}

Map<String, dynamic>? _asMap(dynamic value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

int? _asInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return null;
}

double? _asDouble(dynamic value) {
  if (value is double) return value;
  if (value is num) return value.toDouble();
  return null;
}

String? _asString(dynamic value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}
