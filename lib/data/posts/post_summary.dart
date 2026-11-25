import '../settings/app_settings.dart';
import 'post_detail.dart';

/// Lightweight summary of a single e621 post used in the search grid.
class PostSummary {
  const PostSummary({
    required this.id,
    required this.fileExt,
    required this.width,
    required this.height,
    required this.duration,
    required this.previewUrl,
    required this.previewWebp,
    required this.sampleUrl,
    required this.fileUrl,
    required this.score,
    required this.favCount,
    required this.isFavorited,
    required this.rating,
    this.isPending = false,
    this.preloadedDetail,
  });

  final int id;
  final String fileExt;
  final int width;
  final int height;
  final double? duration;
  final String? previewUrl;
  final String? previewWebp;
  final String? sampleUrl;
  final String? fileUrl;
  final int score;
  final int favCount;
  final bool isFavorited;
  final String rating;

  /// Whether this post is awaiting staff approval (`flags.pending == true`).
  final bool isPending;

  /// Full post metadata (tags, description, sources, relationships, video
  /// alternates) preloaded directly from `GET /posts.json?mode=extended`, when
  /// available, so opening a post requires zero extra detail API requests.
  final PostDetail? preloadedDetail;

  String get _normalizedExt => fileExt.toLowerCase();

  bool get isSwf => _normalizedExt == 'swf';
  bool get isVideo => _normalizedExt == 'webm' || _normalizedExt == 'mp4';
  bool get isAnimated => _normalizedExt == 'gif' || isVideo;

  static const double minDisplayAspectRatio = 1 / 3;
  static const double maxDisplayAspectRatio = 3.0;
  static const double defaultDisplayAspectRatio = 4 / 3;
  static const double wideSpanMinAspectRatio = 1.55;

  /// Natural `width / height` aspect ratio clamped to [minDisplayAspectRatio]
  /// and [maxDisplayAspectRatio] so extreme comics/banners stay comfortable in
  /// the masonry grid.
  double get displayAspectRatio {
    if (width <= 0 || height <= 0) return defaultDisplayAspectRatio;
    final raw = width / height;
    return raw
        .clamp(minDisplayAspectRatio, maxDisplayAspectRatio)
        .toDouble();
  }

  /// Whether this post is wide enough (e.g. `16:10`, `16:9`, ultrawide) to
  /// span across 2 columns in the masonry grid.
  bool get spansTwoColumns => displayAspectRatio >= wideSpanMinAspectRatio;

  /// Best available thumbnail URL for grid display at [resolution].
  ///
  /// Videos and SWF posts never return raw video/swf streams as grid thumbnails,
  /// falling back to their raster sample/preview frames instead.
  String? thumbnailUrlFor(ImageResolution resolution) {
    if (isSwf) return _firstNonEmpty([previewWebp, previewUrl]);
    switch (resolution) {
      case ImageResolution.preview:
        return _firstNonEmpty([
          previewWebp,
          previewUrl,
          sampleUrl,
          if (!isVideo) fileUrl,
        ]);
      case ImageResolution.sample:
        return _firstNonEmpty([
          sampleUrl,
          previewWebp,
          previewUrl,
          if (!isVideo) fileUrl,
        ]);
      case ImageResolution.full:
        if (isVideo) {
          return _firstNonEmpty([sampleUrl, previewWebp, previewUrl]);
        }
        return _firstNonEmpty([fileUrl, sampleUrl, previewWebp, previewUrl]);
    }
  }

  /// Whether this post has a viewable image/thumbnail URL from the server.
  ///
  /// Deleted, safe-mode hidden, or globally restricted posts on e621/e926 omit
  /// all preview/sample/file URLs (`null`), so normal browsing grids hide them
  /// while staff moderation queues keep them visible for inspection.
  bool get hasAvailableImage => isSwf
      ? _firstNonEmpty([previewWebp, previewUrl, fileUrl]) != null
      : _firstNonEmpty([
            previewWebp,
            previewUrl,
            sampleUrl,
            if (!isVideo) fileUrl,
          ]) !=
            null;

  /// Whether this post is safe to display in normal non-staff browsing menus
  /// (has a viewable image AND is already approved, not pending moderation).
  bool get isVisibleInPublicFeed =>
      hasAvailableImage && !(isPending || (preloadedDetail?.isPending ?? false));

  /// Best available image/media URL when opening the post at [resolution].
  String? viewerUrlFor(ImageResolution resolution) {
    if (isSwf) return _firstNonEmpty([fileUrl, previewWebp, previewUrl]);
    if (isVideo) return _firstNonEmpty([fileUrl, sampleUrl, previewWebp, previewUrl]);
    switch (resolution) {
      case ImageResolution.preview:
        return _firstNonEmpty([previewWebp, previewUrl, sampleUrl, fileUrl]);
      case ImageResolution.sample:
        return _firstNonEmpty([sampleUrl, fileUrl, previewWebp, previewUrl]);
      case ImageResolution.full:
        return _firstNonEmpty([fileUrl, sampleUrl, previewWebp, previewUrl]);
    }
  }

  /// Default thumbnail URL using preview quality for fast grid scrolling.
  String? get preferredThumbnailUrl =>
      thumbnailUrlFor(ImageResolution.preview);

  /// Lightweight playable video URL for muted inline previews inside feed grids
  /// (`480p` → `720p` → original video file; never returns a `.jpg` poster).
  String? get gridVideoPreviewUrl {
    if (!isVideo) return null;
    final fromDetail = preloadedDetail?.preferredVideoUrl(
      ImageResolution.preview,
    );
    if (fromDetail != null && fromDetail.isNotEmpty) return fromDetail;
    return _firstNonEmpty([fileUrl]);
  }

  PostSummary copyWith({
    int? score,
    int? favCount,
    bool? isFavorited,
    String? fileUrl,
    String? sampleUrl,
    String? rating,
    bool? isPending,
    PostDetail? preloadedDetail,
  }) {
    return PostSummary(
      id: id,
      fileExt: fileExt,
      width: width,
      height: height,
      duration: duration,
      previewUrl: previewUrl,
      previewWebp: previewWebp,
      sampleUrl: sampleUrl ?? this.sampleUrl,
      fileUrl: fileUrl ?? this.fileUrl,
      score: score ?? this.score,
      favCount: favCount ?? this.favCount,
      isFavorited: isFavorited ?? this.isFavorited,
      rating: rating ?? this.rating,
      isPending: isPending ?? this.isPending,
      preloadedDetail: preloadedDetail ?? this.preloadedDetail,
    );
  }

  /// Parses modern `ThumbnailPost`, `BasicPost`/`ExtendedPost`, or legacy `v1` post JSON.
  factory PostSummary.fromJson(Map<String, dynamic> json) {
    final files = _asMap(json['files']);
    final legacyFile = _asMap(json['file']);
    final legacyPreview = _asMap(json['preview']);
    final legacySample = _asMap(json['sample']);

    final meta = _asMap(files?['meta']);
    final original = _asMap(files?['original']);
    final previewObj = _asMap(files?['preview']);
    final sampleObj = _asMap(files?['sample']);
    final statsObj = _asMap(json['stats']);
    final scoreObj = _asMap(json['score']);

    final ext =
        _asString(json['file_ext']) ??
        _asString(meta?['ext']) ??
        _asString(legacyFile?['ext']) ??
        '';

    final width =
        _asInt(json['width']) ??
        _asInt(original?['width']) ??
        _asInt(legacyFile?['width']) ??
        0;
    final height =
        _asInt(json['height']) ??
        _asInt(original?['height']) ??
        _asInt(legacyFile?['height']) ??
        0;

    final duration =
        _asDouble(json['duration']) ??
        _asDouble(meta?['duration']) ??
        _asDouble(legacyFile?['duration']);

    final previewUrl = _nonEmpty(
      _asString(json['preview_url']) ??
          _asString(previewObj?['jpg']) ??
          _asString(legacyPreview?['url']),
    );
    final previewWebp = _nonEmpty(
      _asString(json['preview_webp']) ?? _asString(previewObj?['webp']),
    );
    final sampleUrl = _nonEmpty(
      _asString(json['sample_url']) ??
          _asString(sampleObj?['jpg']) ??
          _asString(sampleObj?['webp']) ??
          _asString(legacySample?['url']),
    );
    final fileUrl = _nonEmpty(
      _asString(json['file_url']) ??
          _asString(original?['url']) ??
          _asString(legacyFile?['url']),
    );

    final statsScoreObj = _asMap(statsObj?['score']);
    final score =
        _asInt(json['score']) ??
        _asInt(statsScoreObj?['total']) ??
        _asInt(statsObj?['score']) ??
        _asInt(scoreObj?['total']) ??
        0;
    final favCount =
        _asInt(json['fav_count']) ??
        _asInt(statsObj?['fav_count']) ??
        _asInt(statsObj?['favorites']) ??
        0;

    final hasExtendedMetadata =
        json['tags'] is Map ||
        json['files'] is Map ||
        json['flags'] is Map ||
        json['relationships'] is Map ||
        json['sources'] is List;
    final preloadedDetail = hasExtendedMetadata
        ? PostDetail.fromJson(json)
        : null;

    final flagsObj = _asMap(json['flags']);
    final isPending =
        flagsObj?['pending'] == true ||
        json['is_pending'] == true ||
        (preloadedDetail?.isPending ?? false);

    return PostSummary(
      id: _asInt(json['id']) ?? 0,
      fileExt: ext,
      width: width,
      height: height,
      duration: duration,
      previewUrl: previewUrl,
      previewWebp: previewWebp,
      sampleUrl: sampleUrl,
      fileUrl: fileUrl,
      score: score,
      favCount: favCount,
      isFavorited:
          json['is_favorited'] == true || statsObj?['is_favorited'] == true,
      rating: _asString(json['rating']) ?? 'q',
      isPending: isPending,
      preloadedDetail: preloadedDetail,
    );
  }

  /// Parses either a modern bare JSON list `[...]` or legacy `{"posts": [...]}`.
  static List<PostSummary> parseList(dynamic data) {
    final List<dynamic> rawItems;
    if (data is List) {
      rawItems = data;
    } else if (data is Map && data['posts'] is List) {
      rawItems = data['posts'] as List<dynamic>;
    } else if (data is Map && data['post'] is Map) {
      rawItems = [data['post']];
    } else if (data is Map && data['id'] != null) {
      rawItems = [data];
    } else {
      return const [];
    }

    final result = <PostSummary>[];
    for (final item in rawItems) {
      final map = _asMap(item);
      if (map != null) {
        result.add(PostSummary.fromJson(map));
      }
    }
    return result;
  }

  static String? _firstNonEmpty(List<String?> candidates) {
    for (final candidate in candidates) {
      if (candidate != null && candidate.isNotEmpty) return candidate;
    }
    return null;
  }

  static String? _nonEmpty(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static Map<String, dynamic>? _asMap(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return null;
  }

  static String? _asString(dynamic value) {
    return value is String ? value : null;
  }

  static int? _asInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return null;
  }

  static double? _asDouble(dynamic value) {
    if (value is double) return value;
    if (value is num) return value.toDouble();
    return null;
  }
}

/// Tag suggestion returned by local SQLite search or `GET /tags/autocomplete.json`.
class TagSuggestion {
  const TagSuggestion({
    required this.id,
    required this.name,
    required this.postCount,
    required this.category,
    this.antecedentName,
  });

  final int id;
  final String name;
  final int postCount;
  final int category;

  /// Original alias name when matched via an active tag alias (`antecedent → name`).
  final String? antecedentName;

  /// Resolved [PostTagCategory] for color-coding (`2` and legacy `9` → contributor).
  PostTagCategory get tagCategory => PostTagCategory.fromApiId(category);

  /// Human-readable e621 tag category label.
  String get categoryLabel => switch (category) {
    0 => 'General',
    1 => 'Artist',
    2 || 9 => 'Contributor',
    3 => 'Copyright',
    4 => 'Character',
    5 => 'Species',
    6 => 'Invalid',
    7 => 'Meta',
    8 => 'Lore',
    _ => 'Tag',
  };

  /// Compact human-readable post count (e.g. `842`, `1.3K`, `1.5M`).
  String get formattedPostCount {
    if (postCount >= 1000000) {
      final tenths = (postCount + 50000) ~/ 100000;
      return '${tenths ~/ 10}.${tenths % 10}M';
    }
    if (postCount >= 1000) {
      final tenths = (postCount + 50) ~/ 100;
      return '${tenths ~/ 10}.${tenths % 10}K';
    }
    return '$postCount';
  }

  factory TagSuggestion.fromJson(Map<String, dynamic> json) {
    final rawAntecedent = json['antecedent_name'];
    final antecedent = rawAntecedent is String && rawAntecedent.trim().isNotEmpty
        ? rawAntecedent.trim()
        : null;
    return TagSuggestion(
      id: (json['id'] as num?)?.toInt() ?? 0,
      name: (json['name'] as String?) ?? '',
      postCount: (json['post_count'] as num?)?.toInt() ?? 0,
      category: (json['category'] as num?)?.toInt() ?? 0,
      antecedentName: antecedent,
    );
  }
}
