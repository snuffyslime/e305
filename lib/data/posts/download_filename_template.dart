import 'post_detail.dart';
import 'post_summary.dart';

/// Default download filename template matching e305 naming convention.
const String defaultDownloadFilenameTemplate = 'e305_{artist}_{id}';

/// Grouping for filename template tokens shown in the Settings template editor.
enum DownloadTokenGroup {
  identity('Identity'),
  tags('Tags'),
  stats('Rating & stats'),
  media('Media & date');

  const DownloadTokenGroup(this.label);

  final String label;
}

/// One selectable placeholder token supported by [formatPostDownloadFileName].
class DownloadNameToken {
  const DownloadNameToken({
    required this.key,
    required this.label,
    required this.description,
    required this.group,
  });

  /// Placeholder key inserted as `{key}`.
  final String key;

  /// Short human-readable label for chips.
  final String label;

  /// Description of what value this token resolves to.
  final String description;

  /// UI group category.
  final DownloadTokenGroup group;

  String get placeholder => '{$key}';
}

/// Curated preset templates offered in Settings.
class DownloadFilenamePreset {
  const DownloadFilenamePreset({
    required this.label,
    required this.template,
  });

  final String label;
  final String template;
}

const List<DownloadFilenamePreset> downloadFilenamePresets = [
  DownloadFilenamePreset(
    label: 'Default',
    template: defaultDownloadFilenameTemplate,
  ),
  DownloadFilenamePreset(
    label: 'Artist folder',
    template: '{artist}/e305_{artist}_{id}',
  ),
  DownloadFilenamePreset(
    label: 'Artist - ID',
    template: '{artist}-{id}',
  ),
  DownloadFilenamePreset(
    label: 'ID, Artist, Character',
    template: '{id}_{artist}_{character}',
  ),
  DownloadFilenamePreset(
    label: 'Rating, Artist, Score & Favs',
    template: '{rating}_{artist}-{id}_s{score}_f{fav_count}',
  ),
  DownloadFilenamePreset(
    label: 'Site, ID, Artists & Species',
    template: '{site}_{id}_{artists}_{species}',
  ),
  DownloadFilenamePreset(
    label: 'Date, Artist - ID',
    template: '{date}_{artist}-{id}',
  ),
  DownloadFilenamePreset(
    label: 'MD5 hash',
    template: '{md5}',
  ),
];

/// Complete catalog of every available post metadata option for downloaded
/// image and video filenames.
const List<DownloadNameToken> allDownloadNameTokens = [
  // Identity
  DownloadNameToken(
    key: 'id',
    label: 'Post ID',
    description: 'Numeric post ID (e.g. 4005902)',
    group: DownloadTokenGroup.identity,
  ),
  DownloadNameToken(
    key: 'md5',
    label: 'MD5',
    description: 'Original file MD5 hash',
    group: DownloadTokenGroup.identity,
  ),
  DownloadNameToken(
    key: 'site',
    label: 'Site',
    description: 'Site host name (e.g. e621, e926)',
    group: DownloadTokenGroup.identity,
  ),
  DownloadNameToken(
    key: 'uploader',
    label: 'Uploader',
    description: 'Uploader username (or ID if unavailable)',
    group: DownloadTokenGroup.identity,
  ),
  DownloadNameToken(
    key: 'uploader_id',
    label: 'Uploader ID',
    description: 'Numeric uploader user ID',
    group: DownloadTokenGroup.identity,
  ),
  DownloadNameToken(
    key: 'parent_id',
    label: 'Parent ID',
    description: 'Parent post ID (empty when none)',
    group: DownloadTokenGroup.identity,
  ),
  DownloadNameToken(
    key: 'pool',
    label: 'Pool',
    description: 'First pool ID (empty when none)',
    group: DownloadTokenGroup.identity,
  ),
  DownloadNameToken(
    key: 'pools',
    label: 'Pools',
    description: 'All pool IDs joined by underscores',
    group: DownloadTokenGroup.identity,
  ),

  // Tags
  DownloadNameToken(
    key: 'artist',
    label: 'Artist',
    description: 'First artist tag',
    group: DownloadTokenGroup.tags,
  ),
  DownloadNameToken(
    key: 'artists',
    label: 'All artists',
    description: 'All artist tags joined by underscores',
    group: DownloadTokenGroup.tags,
  ),
  DownloadNameToken(
    key: 'character',
    label: 'Character',
    description: 'First character tag',
    group: DownloadTokenGroup.tags,
  ),
  DownloadNameToken(
    key: 'characters',
    label: 'All characters',
    description: 'All character tags joined by underscores',
    group: DownloadTokenGroup.tags,
  ),
  DownloadNameToken(
    key: 'species',
    label: 'Species',
    description: 'All species tags joined by underscores',
    group: DownloadTokenGroup.tags,
  ),
  DownloadNameToken(
    key: 'copyright',
    label: 'Copyright',
    description: 'First copyright tag',
    group: DownloadTokenGroup.tags,
  ),
  DownloadNameToken(
    key: 'copyrights',
    label: 'All copyrights',
    description: 'All copyright tags joined by underscores',
    group: DownloadTokenGroup.tags,
  ),
  DownloadNameToken(
    key: 'contributor',
    label: 'Contributor',
    description: 'First contributor tag',
    group: DownloadTokenGroup.tags,
  ),
  DownloadNameToken(
    key: 'contributors',
    label: 'All contributors',
    description: 'All contributor tags joined by underscores',
    group: DownloadTokenGroup.tags,
  ),
  DownloadNameToken(
    key: 'general',
    label: 'General tags',
    description: 'General tags joined by underscores',
    group: DownloadTokenGroup.tags,
  ),
  DownloadNameToken(
    key: 'meta',
    label: 'Meta tags',
    description: 'Meta tags joined by underscores',
    group: DownloadTokenGroup.tags,
  ),
  DownloadNameToken(
    key: 'lore',
    label: 'Lore tags',
    description: 'Lore tags joined by underscores',
    group: DownloadTokenGroup.tags,
  ),
  DownloadNameToken(
    key: 'tags',
    label: 'All tags',
    description: 'Combined tags across categories',
    group: DownloadTokenGroup.tags,
  ),

  // Rating & Stats
  DownloadNameToken(
    key: 'rating',
    label: 'Rating (s/q/e)',
    description: 'Short rating code (s, q, or e)',
    group: DownloadTokenGroup.stats,
  ),
  DownloadNameToken(
    key: 'rating_full',
    label: 'Rating (full)',
    description: 'Full rating word (safe, questionable, explicit)',
    group: DownloadTokenGroup.stats,
  ),
  DownloadNameToken(
    key: 'score',
    label: 'Score',
    description: 'Total post score',
    group: DownloadTokenGroup.stats,
  ),
  DownloadNameToken(
    key: 'score_up',
    label: 'Upvotes',
    description: 'Upvote count',
    group: DownloadTokenGroup.stats,
  ),
  DownloadNameToken(
    key: 'score_down',
    label: 'Downvotes',
    description: 'Downvote count',
    group: DownloadTokenGroup.stats,
  ),
  DownloadNameToken(
    key: 'fav_count',
    label: 'Favorites',
    description: 'Favorite count',
    group: DownloadTokenGroup.stats,
  ),
  DownloadNameToken(
    key: 'favorited',
    label: 'Favorited flag',
    description: '"fav" if you favorited the post, empty otherwise',
    group: DownloadTokenGroup.stats,
  ),

  // Media & Date
  DownloadNameToken(
    key: 'width',
    label: 'Width',
    description: 'Media width in pixels',
    group: DownloadTokenGroup.media,
  ),
  DownloadNameToken(
    key: 'height',
    label: 'Height',
    description: 'Media height in pixels',
    group: DownloadTokenGroup.media,
  ),
  DownloadNameToken(
    key: 'dimensions',
    label: 'Dimensions',
    description: 'Width x height (e.g. 1920x1080)',
    group: DownloadTokenGroup.media,
  ),
  DownloadNameToken(
    key: 'file_size',
    label: 'File size',
    description: 'Original file size in bytes',
    group: DownloadTokenGroup.media,
  ),
  DownloadNameToken(
    key: 'duration',
    label: 'Duration',
    description: 'Video duration in seconds (empty for images)',
    group: DownloadTokenGroup.media,
  ),
  DownloadNameToken(
    key: 'ext',
    label: 'Extension',
    description: 'File extension (always appended automatically if omitted)',
    group: DownloadTokenGroup.media,
  ),
  DownloadNameToken(
    key: 'date',
    label: 'Date',
    description: 'Creation date (YYYY-MM-DD)',
    group: DownloadTokenGroup.media,
  ),
  DownloadNameToken(
    key: 'datetime',
    label: 'Date & time',
    description: 'Creation timestamp (YYYY-MM-DD_HH-mm-ss)',
    group: DownloadTokenGroup.media,
  ),
  DownloadNameToken(
    key: 'year',
    label: 'Year',
    description: 'Creation year (YYYY)',
    group: DownloadTokenGroup.media,
  ),
  DownloadNameToken(
    key: 'month',
    label: 'Month',
    description: 'Creation month (MM)',
    group: DownloadTokenGroup.media,
  ),
  DownloadNameToken(
    key: 'day',
    label: 'Day',
    description: 'Creation day (DD)',
    group: DownloadTokenGroup.media,
  ),
];

/// Maximum characters allowed for the filename stem before `.ext` so paths stay
/// comfortably within Android, Linux, macOS, and Windows filename byte limits.
const int maxDownloadFilenameStemLength = 180;

/// Maximum characters allowed for each individual subfolder segment.
const int maxDownloadDirectorySegmentLength = 80;

final RegExp _tokenPattern = RegExp(r'\{([^{}]+)\}|<([^<>]+)>');

const Map<String, String> _tokenAliases = {
  'artist_name': 'artist',
  'artist name': 'artist',
  'character_name': 'character',
  'character name': 'character',
  'favs': 'fav_count',
  'favorites': 'fav_count',
  'favourites': 'fav_count',
  'favcount': 'fav_count',
  'is_favorited': 'favorited',
  'upvotes': 'score_up',
  'downvotes': 'score_down',
  'extension': 'ext',
  'post_id': 'id',
  'post id': 'id',
  'size': 'file_size',
  'filesize': 'file_size',
  'host': 'site',
};

/// Splits a formatted relative download path (such as
/// `artist_one/e305_artist_one_4005902.png` or `e305_artist_one_4005902.png`)
/// into sanitized subfolder segments and a safe final filename.
///
/// Treats both `/` and `\` as path separators, strips forbidden characters from
/// every segment, drops empty segments, and forbids `.` and `..` traversal.
({List<String> directories, String fileName}) splitDownloadRelativePath(
  String formatted,
) {
  final normalized = formatted.trim().replaceAll('\\', '/');
  if (normalized.isEmpty) {
    return (directories: const <String>[], fileName: 'download');
  }

  final rawSegments = normalized.split('/');
  final rawDirs = rawSegments.length > 1
      ? rawSegments.sublist(0, rawSegments.length - 1)
      : const <String>[];
  final rawLeaf = rawSegments.last;

  final directories = <String>[];
  for (final segment in rawDirs) {
    final cleaned = _sanitizePathSegmentForSplit(segment);
    if (cleaned.isNotEmpty) {
      directories.add(cleaned);
    }
  }

  var leaf = _sanitizePathSegmentForSplit(rawLeaf);
  if (leaf.isEmpty) {
    leaf = 'download';
  }

  return (directories: directories, fileName: leaf);
}

/// Formats a sanitized cross-platform download filename (or relative subfolder
/// path when the template contains `/`) for [summary]/[detail] using [template].
///
/// Accepts both `{token}` and `<token>` placeholder styles (including common
/// aliases like `<artist name>` or `{favorites}`). Supports `/` (and `\`) as
/// subfolder separators, sanitizing every directory and filename segment
/// individually. Automatically appends `.ext` if the filename segment does not
/// already end with it.
String formatPostDownloadFileName({
  required String template,
  required PostSummary summary,
  PostDetail? detail,
  String? siteName,
}) {
  final effectiveDetail = detail ?? summary.preloadedDetail;
  final rawExt = _firstNonEmpty([effectiveDetail?.fileExt, summary.fileExt]);
  final cleanExt = (rawExt ?? '')
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]'), '');
  final ext = cleanExt.isEmpty ? 'bin' : cleanExt;

  final effectiveTemplate = template.trim().isEmpty
      ? defaultDownloadFilenameTemplate
      : template.trim();

  final values = _buildTokenValues(
    summary: summary,
    detail: effectiveDetail,
    ext: ext,
    siteName: siteName,
  );

  final templateSegments = effectiveTemplate.replaceAll('\\', '/').split('/');
  final rawDirTemplates = templateSegments.length > 1
      ? templateSegments.sublist(0, templateSegments.length - 1)
      : const <String>[];
  final rawFileTemplate = templateSegments.last;

  String renderSegment(String segment, {void Function(String canonical)? onToken}) {
    return segment.replaceAllMapped(_tokenPattern, (m) {
      final rawKey = (m.group(1) ?? m.group(2) ?? '').trim().toLowerCase();
      final canonical = _tokenAliases[rawKey] ?? rawKey.replaceAll(' ', '_');
      onToken?.call(canonical);
      return values[canonical] ?? '';
    });
  }

  final directories = <String>[];
  for (final dirTemplate in rawDirTemplates) {
    final renderedDir = renderSegment(dirTemplate);
    final sanitizedDir = _sanitizeDirectorySegment(renderedDir);
    if (sanitizedDir.isNotEmpty) {
      directories.add(sanitizedDir);
    }
  }

  var explicitlyIncludedExt = false;
  final rawRenderedFile = renderSegment(
    rawFileTemplate,
    onToken: (canonical) {
      if (canonical == 'ext') {
        explicitlyIncludedExt = true;
      }
    },
  );

  // Strip trailing `.ext` before cleaning/capping stem so we never cut off `.ext`.
  var stem = rawRenderedFile;
  final dotExtSuffix = '.$ext';
  if (explicitlyIncludedExt &&
      stem.toLowerCase().endsWith(dotExtSuffix.toLowerCase())) {
    stem = stem.substring(0, stem.length - dotExtSuffix.length);
  }

  stem = _sanitizeAndCleanStem(stem);
  if (stem.isEmpty || stem == '.' || stem == '..') {
    stem = 'e305_${summary.id}';
  }
  if (stem.length > maxDownloadFilenameStemLength) {
    stem = stem
        .substring(0, maxDownloadFilenameStemLength)
        .replaceAll(RegExp(r'[\s._-]+$'), '');
    if (stem.isEmpty || stem == '.' || stem == '..') {
      stem = 'e305_${summary.id}';
    }
  }

  final fileName = '$stem.$ext';
  if (directories.isEmpty) {
    return fileName;
  }
  return '${directories.join('/')}/$fileName';
}

/// Renders a live preview filename in Settings using a realistic sample post.
String sampleDownloadFilenamePreview(String template) {
  final sampleDetail = PostDetail(
    id: 4005902,
    createdAt: DateTime.utc(2026, 4, 18, 14, 30, 5),
    updatedAt: DateTime.utc(2026, 4, 19, 9, 0, 0),
    rating: 's',
    fileExt: 'png',
    width: 1920,
    height: 1080,
    fileSize: 2450120,
    md5: 'a1b2c3d4e5f60718293a4b5c6d7e8f90',
    duration: null,
    previewUrl: null,
    previewWebp: null,
    sampleUrl: null,
    fileUrl: 'https://static1.e926.net/data/sample.png',
    videoAlternates: const [],
    scoreUp: 432,
    scoreDown: -12,
    scoreTotal: 420,
    favCount: 88,
    isFavorited: true,
    ourScore: 1,
    uploaderId: 12345,
    uploaderName: 'otter_uploader',
    parentId: 4005100,
    childIds: const [],
    hasActiveChildren: false,
    poolIds: const [7742, 8100],
    tagsByCategory: const {
      PostTagCategory.artist: ['artist_one', 'collab_artist'],
      PostTagCategory.contributor: ['colorist_pro'],
      PostTagCategory.copyright: ['original'],
      PostTagCategory.character: ['kiba', 'milo'],
      PostTagCategory.species: ['fox', 'canid'],
      PostTagCategory.general: ['solo', 'outside', 'forest', 'smiling'],
      PostTagCategory.meta: ['hi_res', 'digital_media_(artwork)'],
      PostTagCategory.lore: ['starlight_world'],
    },
    sources: const [],
    isPending: false,
    isFlagged: false,
    isDeleted: false,
    isRatingLocked: false,
    isNoteLocked: false,
    isStatusLocked: false,
  );
  return formatPostDownloadFileName(
    template: template,
    summary: sampleDetail.toSummary(),
    detail: sampleDetail,
    siteName: 'e621',
  );
}

/// Extracts a short site name (e.g. `e621`, `e926`) from a host URL.
String? extractSiteShortName(String? hostUrl) {
  final raw = hostUrl?.trim();
  if (raw == null || raw.isEmpty) return null;
  final uri = Uri.tryParse(raw.contains('://') ? raw : 'https://$raw');
  final host = uri?.host.toLowerCase() ?? raw.toLowerCase();
  if (host.isEmpty) return null;
  final parts = host.split('.');
  if (parts.length >= 2) {
    final candidate = parts[parts.length - 2];
    if (candidate.isNotEmpty) return candidate;
  }
  return host;
}

/// Attempts to infer an e621/e926 numeric post ID from a downloaded [fileName]
/// (or relative subfolder path) when the file is not already tracked in the
/// local download index.
int? extractPostIdFromFileName(String fileName) {
  final leaf = splitDownloadRelativePath(fileName).fileName;
  final dotIdx = leaf.lastIndexOf('.');
  final stem = dotIdx > 0 ? leaf.substring(0, dotIdx) : leaf;

  // 1. Direct e305_<id> prefix (default format).
  final e305Match = RegExp(r'(?:^|[^a-zA-Z0-9])e305[_-](\d+)(?:$|[^0-9])')
      .firstMatch(stem);
  if (e305Match != null) {
    return int.tryParse(e305Match.group(1)!);
  }

  // 2. Strip known non-ID numeric constructs (dates, dimensions, stat prefixes).
  var scrubbed = stem
      .replaceAll(RegExp(r'\b\d{4}-\d{2}-\d{2}(?:_\d{2}-\d{2}-\d{2})?\b'), ' ')
      .replaceAll(RegExp(r'\b\d+x\d+\b', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'(?:^|[_\-\s])[sf]\d+(?=$|[_\-\s])', caseSensitive: false), ' ');

  // 3. Look for standalone numeric tokens (prefer >= 5 digits, typical e621 post IDs).
  final matches = RegExp(r'(?:^|[_\-\s.])(\d{4,10})(?=$|[_\-\s.])')
      .allMatches(scrubbed)
      .map((m) => int.tryParse(m.group(1)!))
      .whereType<int>()
      .where((n) => n > 0)
      .toList();

  if (matches.isEmpty) return null;
  // Prefer IDs >= 10000 (avoids confusing a standalone 4-digit year with an ID).
  for (final candidate in matches) {
    if (candidate >= 10000) return candidate;
  }
  return matches.first;
}

Map<String, String> _buildTokenValues({
  required PostSummary summary,
  required PostDetail? detail,
  required String ext,
  required String? siteName,
}) {
  final tagsByCat = detail?.tagsByCategory ?? const {};
  List<String> catTags(PostTagCategory cat) => tagsByCat[cat] ?? const [];

  final artists = catTags(PostTagCategory.artist);
  final characters = catTags(PostTagCategory.character);
  final species = catTags(PostTagCategory.species);
  final copyrights = catTags(PostTagCategory.copyright);
  final contributors = catTags(PostTagCategory.contributor);
  final general = catTags(PostTagCategory.general);
  final meta = catTags(PostTagCategory.meta);
  final lore = catTags(PostTagCategory.lore);

  final allTags = <String>[
    ...artists,
    ...contributors,
    ...copyrights,
    ...characters,
    ...species,
    ...general,
    ...meta,
    ...lore,
  ];

  final ratingCode = (detail?.rating ?? summary.rating).trim().toLowerCase();
  final ratingFull = switch (ratingCode) {
    's' => 'safe',
    'q' => 'questionable',
    'e' => 'explicit',
    _ => ratingCode,
  };

  final width = detail?.width ?? summary.width;
  final height = detail?.height ?? summary.height;
  final score = detail?.scoreTotal ?? summary.score;
  final favCount = detail?.favCount ?? summary.favCount;
  final isFavorited = detail?.isFavorited ?? summary.isFavorited;
  final duration = detail?.duration ?? summary.duration;

  final createdAt = detail?.createdAt?.toUtc();
  String pad2(int value) => value.toString().padLeft(2, '0');
  final year = createdAt != null ? '${createdAt.year}' : '';
  final month = createdAt != null ? pad2(createdAt.month) : '';
  final day = createdAt != null ? pad2(createdAt.day) : '';
  final date = createdAt != null ? '$year-$month-$day' : '';
  final datetime = createdAt != null
      ? '$date'
            '_${pad2(createdAt.hour)}-${pad2(createdAt.minute)}-${pad2(createdAt.second)}'
      : '';

  final pools = detail?.poolIds ?? const <int>[];
  final uploaderName = detail?.uploaderName;
  final uploaderId = detail?.uploaderId;

  return {
    'id': '${summary.id}',
    'md5': _sanitizeTokenValue(detail?.md5 ?? ''),
    'site': _sanitizeTokenValue(extractSiteShortName(siteName) ?? ''),
    'uploader': _sanitizeTokenValue(
      uploaderName ?? (uploaderId != null ? '$uploaderId' : ''),
    ),
    'uploader_id': uploaderId != null ? '$uploaderId' : '',
    'parent_id': detail?.parentId != null ? '${detail!.parentId}' : '',
    'pool': pools.isNotEmpty ? '${pools.first}' : '',
    'pools': pools.map((p) => '$p').join('_'),
    'artist': _sanitizeSingleTag(artists.isNotEmpty ? artists.first : ''),
    'artists': _joinSanitizedTags(artists, maxCount: 6),
    'character': _sanitizeSingleTag(
      characters.isNotEmpty ? characters.first : '',
    ),
    'characters': _joinSanitizedTags(characters, maxCount: 6),
    'species': _joinSanitizedTags(species, maxCount: 6),
    'copyright': _sanitizeSingleTag(
      copyrights.isNotEmpty ? copyrights.first : '',
    ),
    'copyrights': _joinSanitizedTags(copyrights, maxCount: 6),
    'contributor': _sanitizeSingleTag(
      contributors.isNotEmpty ? contributors.first : '',
    ),
    'contributors': _joinSanitizedTags(contributors, maxCount: 6),
    'general': _joinSanitizedTags(general, maxCount: 12),
    'meta': _joinSanitizedTags(meta, maxCount: 8),
    'lore': _joinSanitizedTags(lore, maxCount: 8),
    'tags': _joinSanitizedTags(allTags, maxCount: 20),
    'rating': _sanitizeTokenValue(ratingCode),
    'rating_full': _sanitizeTokenValue(ratingFull),
    'score': '$score',
    'score_up': detail != null ? '${detail.scoreUp}' : '',
    'score_down': detail != null ? '${detail.scoreDown}' : '',
    'fav_count': '$favCount',
    'favorited': isFavorited ? 'fav' : '',
    'width': width > 0 ? '$width' : '',
    'height': height > 0 ? '$height' : '',
    'dimensions': (width > 0 && height > 0) ? '${width}x$height' : '',
    'file_size': (detail != null && detail.fileSize > 0)
        ? '${detail.fileSize}'
        : '',
    'duration': (duration != null && duration > 0)
        ? '${duration.round()}s'
        : '',
    'ext': ext,
    'date': date,
    'datetime': datetime,
    'year': year,
    'month': month,
    'day': day,
  };
}

String _sanitizeTokenValue(String value) {
  return value
      .trim()
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F\s]+'), '_')
      .replaceAll(RegExp(r'_+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
}

String _sanitizeSingleTag(String tag) {
  final clean = _sanitizeTokenValue(tag);
  if (clean.length > 48) return clean.substring(0, 48);
  return clean;
}

String _joinSanitizedTags(List<String> tags, {required int maxCount}) {
  if (tags.isEmpty) return '';
  final parts = <String>[];
  for (final tag in tags) {
    final clean = _sanitizeSingleTag(tag);
    if (clean.isNotEmpty) {
      parts.add(clean);
      if (parts.length >= maxCount) break;
    }
  }
  return parts.join('_');
}

String _sanitizeDirectorySegment(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty || trimmed == '.' || trimmed == '..') {
    return '';
  }
  var cleaned = _sanitizeAndCleanStem(trimmed);
  if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') {
    return '';
  }
  if (cleaned.length > maxDownloadDirectorySegmentLength) {
    cleaned = cleaned
        .substring(0, maxDownloadDirectorySegmentLength)
        .replaceAll(RegExp(r'[\s._-]+$'), '');
    if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') {
      return '';
    }
  }
  return cleaned;
}

final RegExp _windowsReservedDeviceNameRe = RegExp(
  r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\..*)?$',
  caseSensitive: false,
);

String _neutralizeWindowsReservedName(String name) {
  if (_windowsReservedDeviceNameRe.hasMatch(name)) {
    return '_$name';
  }
  return name;
}

String _sanitizePathSegmentForSplit(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty || trimmed == '.' || trimmed == '..') {
    return '';
  }
  final cleaned = trimmed
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]+'), '_')
      .trim();
  if (cleaned.isEmpty ||
      cleaned == '.' ||
      cleaned == '..' ||
      RegExp(r'^\.+$').hasMatch(cleaned)) {
    return '';
  }
  return _neutralizeWindowsReservedName(cleaned);
}

String _sanitizeAndCleanStem(String raw) {
  var out = raw
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]+'), '_')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  // Collapse repeated separators created when optional tokens resolve empty.
  out = out
      .replaceAll(RegExp(r'_{2,}'), '_')
      .replaceAll(RegExp(r'-{2,}'), '-')
      .replaceAll(RegExp(r'(?:\s*-\s*){2,}'), '-')
      .replaceAll(RegExp(r'_-+|-_+'), '-')
      .replaceAll(RegExp(r'\.{2,}'), '.')
      .replaceAll(RegExp(r'^[\s._-]+|[\s._-]+$'), '');

  return _neutralizeWindowsReservedName(out);
}

String? _firstNonEmpty(List<String?> candidates) {
  for (final value in candidates) {
    if (value != null && value.trim().isNotEmpty) return value.trim();
  }
  return null;
}
