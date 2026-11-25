import '../settings/app_settings.dart';
import 'post_summary.dart';

/// Canonical e621 tag categories in standard post sidebar display order.
enum PostTagCategory {
  artist('artist', 'Artist'),
  contributor('contributor', 'Contributor'),
  copyright('copyright', 'Copyright'),
  character('character', 'Character'),
  species('species', 'Species'),
  general('general', 'General'),
  meta('meta', 'Meta'),
  lore('lore', 'Lore'),
  invalid('invalid', 'Invalid');

  const PostTagCategory(this.apiKey, this.label);

  /// JSON key under `post.tags`.
  final String apiKey;

  /// Human-readable group header label.
  final String label;

  /// Maps e621 numeric tag category IDs (`0..8`, plus legacy `9`) to enum values.
  static PostTagCategory fromApiId(int id) => switch (id) {
    0 => PostTagCategory.general,
    1 => PostTagCategory.artist,
    2 || 9 => PostTagCategory.contributor,
    3 => PostTagCategory.copyright,
    4 => PostTagCategory.character,
    5 => PostTagCategory.species,
    6 => PostTagCategory.invalid,
    7 => PostTagCategory.meta,
    8 => PostTagCategory.lore,
    _ => PostTagCategory.general,
  };

  /// Canonical e621 numeric category ID sent in `PATCH /tags/{id}.json`.
  int get apiId => switch (this) {
    PostTagCategory.general => 0,
    PostTagCategory.artist => 1,
    PostTagCategory.contributor => 2,
    PostTagCategory.copyright => 3,
    PostTagCategory.character => 4,
    PostTagCategory.species => 5,
    PostTagCategory.invalid => 6,
    PostTagCategory.meta => 7,
    PostTagCategory.lore => 8,
  };
}

/// One alternate transcoded video stream returned under `sample.alternates`.
class PostVideoAlternate {
  const PostVideoAlternate({
    required this.name,
    required this.url,
    this.width,
    this.height,
    this.ext,
  });

  final String name;
  final String url;
  final int? width;
  final int? height;
  final String? ext;
}

/// Response returned by `POST /posts/<id>/votes.json`.
class PostVoteResult {
  const PostVoteResult({
    required this.score,
    required this.up,
    required this.down,
    required this.ourScore,
  });

  final int score;
  final int up;
  final int down;

  /// Current user's vote state after the request (`1`, `-1`, or `0`).
  final int ourScore;

  factory PostVoteResult.fromJson(Map<String, dynamic> json) {
    return PostVoteResult(
      score: _asInt(json['score']) ?? 0,
      up: _asInt(json['up']) ?? 0,
      down: _asInt(json['down']) ?? 0,
      ourScore: _asInt(json['our_score']) ?? _asInt(json['vote']) ?? 0,
    );
  }
}

/// Formats a byte count into a compact human-readable file size string.
String formatFileSize(int bytes) {
  if (bytes <= 0) return '0 B';
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) {
    return '${kb.toStringAsFixed(kb >= 100 ? 0 : 1)} KB';
  }
  final mb = kb / 1024;
  if (mb < 1024) {
    return '${mb.toStringAsFixed(mb >= 100 ? 0 : 1)} MB';
  }
  final gb = mb / 1024;
  return '${gb.toStringAsFixed(2)} GB';
}

/// Returns `true` only when [source] is a launchable `http://` or `https://` URL.
///
/// Struck/dead e621 sources (prefixed with `-`) and plain-text notes return `false`.
bool isLaunchableSourceUrl(String source) {
  final trimmed = source.trim();
  if (trimmed.isEmpty || trimmed.startsWith('-')) return false;
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return false;
  final scheme = uri.scheme.toLowerCase();
  return (scheme == 'http' || scheme == 'https') && uri.host.isNotEmpty;
}

/// Full e621 post metadata fetched from `GET /posts/<id>.json`.
class PostDetail {
  const PostDetail({
    required this.id,
    required this.createdAt,
    required this.updatedAt,
    required this.rating,
    required this.fileExt,
    required this.width,
    required this.height,
    required this.fileSize,
    required this.md5,
    required this.duration,
    required this.previewUrl,
    required this.previewWebp,
    required this.sampleUrl,
    required this.fileUrl,
    required this.videoAlternates,
    required this.scoreUp,
    required this.scoreDown,
    required this.scoreTotal,
    required this.favCount,
    required this.isFavorited,
    required this.ourScore,
    required this.uploaderId,
    required this.uploaderName,
    required this.parentId,
    required this.childIds,
    required this.hasActiveChildren,
    required this.poolIds,
    required this.tagsByCategory,
    this.description = '',
    required this.sources,
    required this.isPending,
    required this.isFlagged,
    required this.isDeleted,
    required this.isRatingLocked,
    required this.isNoteLocked,
    this.hasActiveNotes = false,
    required this.isStatusLocked,
    this.lockedTags = const [],
    this.bgColor,
    this.isCommentLocked = false,
    this.isCommentDisabled = false,
    this.hideFromAnonymous = false,
    this.hideFromSearchEngines = false,
    this.hideFavoritesList = false,
    this.commentCount,
  });

  final int id;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final String rating;
  final String fileExt;
  final int width;
  final int height;
  final int fileSize;
  final String? md5;
  final double? duration;
  final String? previewUrl;
  final String? previewWebp;
  final String? sampleUrl;
  final String? fileUrl;
  final List<PostVideoAlternate> videoAlternates;
  final int scoreUp;
  final int scoreDown;
  final int scoreTotal;
  final int favCount;
  final bool isFavorited;
  final int ourScore;
  final int? uploaderId;
  final String? uploaderName;
  final int? parentId;
  final List<int> childIds;
  final bool hasActiveChildren;
  final List<int> poolIds;
  final Map<PostTagCategory, List<String>> tagsByCategory;
  final String description;
  final List<String> sources;
  final bool isPending;
  final bool isFlagged;
  final bool isDeleted;
  final bool isRatingLocked;
  final bool isNoteLocked;
  final bool hasActiveNotes;
  final bool isStatusLocked;
  final List<String> lockedTags;
  final String? bgColor;
  final bool isCommentLocked;
  final bool isCommentDisabled;
  final bool hideFromAnonymous;
  final bool hideFromSearchEngines;
  final bool hideFavoritesList;
  final int? commentCount;

  String get _normalizedExt => fileExt.toLowerCase();

  bool get isSwf => _normalizedExt == 'swf';
  bool get isVideo => _normalizedExt == 'webm' || _normalizedExt == 'mp4';
  bool get isAnimated => _normalizedExt == 'gif' || isVideo;

  /// Artists credited on this post (from the `artist` tag group).
  List<String> get artists => tagsByCategory[PostTagCategory.artist] ?? const [];

  /// Returns all tags across every category (starting with `artist`) grouped by
  /// category lines so users can inspect and edit all tags cleanly.
  String allTagsForEditor() {
    final lines = <String>[];
    for (final category in PostTagCategory.values) {
      final tags = tagsByCategory[category];
      if (tags != null && tags.isNotEmpty) {
        lines.add(tags.join(' '));
      }
    }
    return lines.join('\n');
  }

  /// Human-readable file size, e.g. `2.5 MB`.
  String get formattedFileSize => formatFileSize(fileSize);

  /// Human-readable e621 rating name.
  String get ratingLabel => switch (rating.toLowerCase()) {
    's' => 'Safe',
    'q' => 'Questionable',
    'e' => 'Explicit',
    _ => rating.toUpperCase(),
  };

  /// Active post status/lock flag labels for display in metadata.
  List<String> get activeFlagLabels => [
    if (isPending) 'Pending',
    if (isFlagged) 'Flagged',
    if (isDeleted) 'Deleted',
    if (isRatingLocked) 'Rating locked',
    if (isNoteLocked) 'Notes locked',
    if (isStatusLocked) 'Status locked',
  ];

  /// Selects the best video playback URL for [resolution].
  ///
  /// `full` always prefers the original `fileUrl`; `sample` prefers `720p`
  /// (then `480p`, then original); `preview` prefers `480p` (then `720p`,
  /// then original).
  String? preferredVideoUrl(ImageResolution resolution) {
    if (resolution == ImageResolution.full) {
      return _firstNonEmpty([fileUrl, _alternateUrl('original')]);
    }
    if (resolution == ImageResolution.preview) {
      return _firstNonEmpty([
        _alternateUrl('480p'),
        _alternateUrl('720p'),
        fileUrl,
        _alternateUrl('original'),
      ]);
    }
    return _firstNonEmpty([
      _alternateUrl('720p'),
      _alternateUrl('480p'),
      fileUrl,
      _alternateUrl('original'),
    ]);
  }

  String? _alternateUrl(String key) {
    final target = key.toLowerCase();
    for (final alt in videoAlternates) {
      if (alt.name.toLowerCase() == target && alt.url.isNotEmpty) {
        return alt.url;
      }
    }
    return null;
  }

  /// Converts this full detail back into a [PostSummary] so the search grid
  /// stays synchronized with live vote/favorite updates.
  PostSummary toSummary() {
    return PostSummary(
      id: id,
      fileExt: fileExt,
      width: width,
      height: height,
      duration: duration,
      previewUrl: previewUrl,
      previewWebp: previewWebp,
      sampleUrl: sampleUrl,
      fileUrl: fileUrl,
      score: scoreTotal,
      favCount: favCount,
      isFavorited: isFavorited,
      rating: rating,
      preloadedDetail: this,
    );
  }

  PostDetail copyWith({
    int? scoreUp,
    int? scoreDown,
    int? scoreTotal,
    int? favCount,
    bool? isFavorited,
    int? ourScore,
    String? uploaderName,
    String? description,
  }) {
    return PostDetail(
      id: id,
      createdAt: createdAt,
      updatedAt: updatedAt,
      rating: rating,
      fileExt: fileExt,
      width: width,
      height: height,
      fileSize: fileSize,
      md5: md5,
      duration: duration,
      previewUrl: previewUrl,
      previewWebp: previewWebp,
      sampleUrl: sampleUrl,
      fileUrl: fileUrl,
      videoAlternates: videoAlternates,
      scoreUp: scoreUp ?? this.scoreUp,
      scoreDown: scoreDown ?? this.scoreDown,
      scoreTotal: scoreTotal ?? this.scoreTotal,
      favCount: favCount ?? this.favCount,
      isFavorited: isFavorited ?? this.isFavorited,
      ourScore: ourScore ?? this.ourScore,
      uploaderId: uploaderId,
      uploaderName: uploaderName ?? this.uploaderName,
      parentId: parentId,
      childIds: childIds,
      hasActiveChildren: hasActiveChildren,
      poolIds: poolIds,
      tagsByCategory: tagsByCategory,
      description: description ?? this.description,
      sources: sources,
      isPending: isPending,
      isFlagged: isFlagged,
      isDeleted: isDeleted,
      isRatingLocked: isRatingLocked,
      isNoteLocked: isNoteLocked,
      hasActiveNotes: hasActiveNotes,
      isStatusLocked: isStatusLocked,
      lockedTags: lockedTags,
      bgColor: bgColor,
      isCommentLocked: isCommentLocked,
      isCommentDisabled: isCommentDisabled,
      hideFromAnonymous: hideFromAnonymous,
      hideFromSearchEngines: hideFromSearchEngines,
      hideFavoritesList: hideFavoritesList,
      commentCount: commentCount,
    );
  }

  /// Parses either a wrapped `{"post": {...}}` response or a bare post map.
  factory PostDetail.fromJson(Map<String, dynamic> rawJson) {
    final json = _asMap(rawJson['post']) ?? rawJson;
    final fileObj = _asMap(json['file']);
    final filesObj = _asMap(json['files']);
    final filesMeta = _asMap(filesObj?['meta']);
    final filesOrig = _asMap(filesObj?['original']);
    final filesVideo = _asMap(filesObj?['video']);
    final previewObj = _asMap(json['preview']) ?? _asMap(filesObj?['preview']);
    final sampleObj = _asMap(json['sample']) ?? _asMap(filesObj?['sample']);
    final statsObj = _asMap(json['stats']);
    final scoreObj = _asMap(json['score']) ?? _asMap(statsObj?['score']);
    final flagsObj = _asMap(json['flags']);
    final hasObj = _asMap(json['has']);
    final relationshipsObj = _asMap(json['relationships']);
    final tagsRaw = json['tags'];
    final tagsObj = _asMap(tagsRaw);

    final ext =
        _asString(fileObj?['ext']) ??
        _asString(filesMeta?['ext']) ??
        _asString(json['file_ext']) ??
        '';
    final width =
        _asInt(fileObj?['width']) ??
        _asInt(filesOrig?['width']) ??
        _asInt(json['width']) ??
        0;
    final height =
        _asInt(fileObj?['height']) ??
        _asInt(filesOrig?['height']) ??
        _asInt(json['height']) ??
        0;
    final fileSize =
        _asInt(fileObj?['size']) ??
        _asInt(filesOrig?['size']) ??
        _asInt(filesMeta?['size']) ??
        _asInt(json['file_size']) ??
        0;
    final md5 = _nonEmpty(
      _asString(fileObj?['md5']) ??
          _asString(filesMeta?['md5']) ??
          _asString(json['md5']),
    );
    final duration =
        _asDouble(json['duration']) ??
        _asDouble(fileObj?['duration']) ??
        _asDouble(filesMeta?['duration']);

    final previewUrl = _nonEmpty(
      _asString(previewObj?['url']) ??
          _asString(previewObj?['jpg']) ??
          _asString(json['preview_url']),
    );
    final previewWebp = _nonEmpty(
      _asString(previewObj?['webp']) ?? _asString(json['preview_webp']),
    );
    final sampleUrl = _nonEmpty(
      _asString(sampleObj?['url']) ??
          _asString(sampleObj?['jpg']) ??
          _asString(json['sample_url']),
    );
    final fileUrl = _nonEmpty(
      _asString(fileObj?['url']) ??
          _asString(filesOrig?['url']) ??
          _asString(json['file_url']),
    );

    final videoAlternates = _parseAlternates(
      _asMap(sampleObj?['alternates']) ??
          filesVideo ??
          _asMap(filesObj?['variants']),
    );

    final scoreTotal =
        _asInt(scoreObj?['total']) ??
        _asInt(statsObj?['score']) ??
        _asInt(json['score']) ??
        0;
    final scoreUp = _asInt(scoreObj?['up']) ?? 0;
    final scoreDown = _asInt(scoreObj?['down']) ?? 0;
    final favCount =
        _asInt(json['fav_count']) ??
        _asInt(json['favorite_count']) ??
        _asInt(statsObj?['fav_count']) ??
        _asInt(statsObj?['favorite_count']) ??
        _asInt(statsObj?['favorites']) ??
        0;
    final isFavorited =
        json['is_favorited'] == true || statsObj?['is_favorited'] == true;
    final ourScore =
        _asInt(json['our_score']) ??
        _asInt(statsObj?['vote']) ??
        _asInt(json['vote']) ??
        0;

    final tagsByCategory = <PostTagCategory, List<String>>{};
    if (tagsObj != null) {
      for (final category in PostTagCategory.values) {
        final rawList = tagsObj[category.apiKey];
        final parsed = _asStringList(rawList);
        if (parsed.isNotEmpty) {
          tagsByCategory[category] = List.unmodifiable(parsed);
        }
      }
    } else if (tagsRaw is List) {
      final flat = _asStringList(tagsRaw);
      if (flat.isNotEmpty) {
        tagsByCategory[PostTagCategory.general] = List.unmodifiable(flat);
      }
    }

    final sources = List<String>.unmodifiable(
      _asStringList(
        json['sources'],
      ).map((s) => s.trim()).where((s) => s.isNotEmpty),
    );
    final childIds = List<int>.unmodifiable(
      _asIntList(relationshipsObj?['children']),
    );
    final poolIds = List<int>.unmodifiable(_asIntList(json['pools']));

    return PostDetail(
      id: _asInt(json['id']) ?? _asInt(json['post_id']) ?? 0,
      createdAt: _parseDate(json['created_at']),
      updatedAt: _parseDate(json['updated_at']),
      rating: _asString(json['rating']) ?? 'q',
      fileExt: ext,
      width: width,
      height: height,
      fileSize: fileSize,
      md5: md5,
      duration: duration,
      previewUrl: previewUrl,
      previewWebp: previewWebp,
      sampleUrl: sampleUrl,
      fileUrl: fileUrl,
      videoAlternates: List.unmodifiable(videoAlternates),
      scoreUp: scoreUp,
      scoreDown: scoreDown,
      scoreTotal: scoreTotal,
      favCount: favCount,
      isFavorited: isFavorited,
      ourScore: ourScore,
      uploaderId: _asInt(json['uploader_id']),
      uploaderName: _nonEmpty(_asString(json['uploader_name'])),
      parentId: _asInt(relationshipsObj?['parent_id']),
      childIds: childIds,
      hasActiveChildren:
          relationshipsObj?['has_active_children'] == true ||
          hasObj?['active_children'] == true,
      poolIds: poolIds,
      tagsByCategory: Map.unmodifiable(tagsByCategory),
      description: _asString(json['description'])?.trim() ?? '',
      sources: sources,
      isPending: flagsObj?['pending'] == true,
      isFlagged: flagsObj?['flagged'] == true,
      isDeleted: flagsObj?['deleted'] == true,
      isRatingLocked: flagsObj?['rating_locked'] == true,
      isNoteLocked: flagsObj?['note_locked'] == true,
      hasActiveNotes:
          hasObj?['notes'] == true || json['has_active_notes'] == true,
      isStatusLocked: flagsObj?['status_locked'] == true,
      lockedTags: List<String>.unmodifiable(
        _parseSpaceOrListTags(json['locked_tags']),
      ),
      bgColor: _nonEmpty(_asString(json['bg_color'])),
      isCommentLocked:
          json['is_comment_locked'] == true ||
          flagsObj?['comment_locked'] == true,
      isCommentDisabled:
          json['is_comment_disabled'] == true ||
          flagsObj?['comment_disabled'] == true,
      hideFromAnonymous: json['hide_from_anonymous'] == true,
      hideFromSearchEngines: json['hide_from_search_engines'] == true,
      hideFavoritesList: json['hide_favorites_list'] == true,
      commentCount:
          _asInt(json['comment_count']) ?? _asInt(statsObj?['comment_count']),
    );
  }

  static List<PostVideoAlternate> _parseAlternates(
    Map<String, dynamic>? alternates,
  ) {
    if (alternates == null) return const [];
    final results = <PostVideoAlternate>[];

    void addEntries(Map<String, dynamic> map) {
      for (final entry in map.entries) {
        final value = _asMap(entry.value);
        if (value == null) continue;
        final directUrl = _nonEmpty(_asString(value['url']));
        final urls = _asStringList(value['urls']);
        final url = directUrl ?? (urls.isNotEmpty ? _nonEmpty(urls.first) : null);
        if (url != null) {
          results.add(
            PostVideoAlternate(
              name: entry.key,
              url: url,
              width: _asInt(value['width']),
              height: _asInt(value['height']),
              ext: _asString(value['type']) ?? _asString(value['ext']),
            ),
          );
        }
      }
    }

    final samples = _asMap(alternates['samples']);
    if (samples != null) {
      addEntries(samples);
    }
    final variants = _asMap(alternates['variants']);
    if (variants != null) {
      addEntries(variants);
    }
    final original = _asMap(alternates['original']);
    if (original != null) {
      addEntries({'original': original});
    }
    // Also support flat alternates maps (`720p`, `480p`, etc.) on older/alt instances.
    addEntries(alternates);
    return results;
  }

  static String? _firstNonEmpty(List<String?> candidates) {
    for (final candidate in candidates) {
      if (candidate != null && candidate.isNotEmpty) return candidate;
    }
    return null;
  }
}

Map<String, dynamic>? _asMap(dynamic value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

String? _asString(dynamic value) => value is String ? value : null;

String? _nonEmpty(String? value) {
  if (value == null) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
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

DateTime? _parseDate(dynamic value) {
  if (value is! String || value.trim().isEmpty) return null;
  return DateTime.tryParse(value.trim());
}

List<String> _asStringList(dynamic value) {
  if (value is! List) return const [];
  final out = <String>[];
  for (final item in value) {
    if (item is String) out.add(item);
  }
  return out;
}

List<String> _parseSpaceOrListTags(dynamic value) {
  if (value is List) {
    return _asStringList(
      value,
    ).map((t) => t.trim()).where((t) => t.isNotEmpty).toList();
  }
  if (value is String) {
    return value
        .trim()
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList();
  }
  return const [];
}

List<int> _asIntList(dynamic value) {
  if (value is! List) return const [];
  final out = <int>[];
  for (final item in value) {
    final parsed = _asInt(item);
    if (parsed != null) out.add(parsed);
  }
  return out;
}
