import 'package:dio/dio.dart';

import '../accounts/site_account.dart';
import '../api/e621_api_client.dart';
import '../posts/post_detail.dart';
import '../posts/post_summary.dart';
import '../uploads/post_upload_models.dart';

/// Single tag analysis result returned by `POST /tags/preview.json`.
class TagPreviewEntry {
  const TagPreviewEntry({
    this.id,
    required this.name,
    this.resolved,
    this.categoryId,
    this.postCount,
    this.alias,
    this.implies = const [],
  });

  final int? id;
  final String name;
  final String? resolved;
  final int? categoryId;
  final int? postCount;
  final String? alias;
  final List<String> implies;

  /// Canonical e621 tag category if known.
  PostTagCategory get category => PostTagCategory.fromApiId(categoryId ?? 0);

  /// The final tag name after resolving any alias.
  String get resolvedName {
    if (resolved != null && resolved!.trim().isNotEmpty) {
      return resolved!.trim();
    }
    if (alias != null && alias!.trim().isNotEmpty) {
      return alias!.trim();
    }
    return name;
  }

  /// Whether this tag is rewritten by an active alias.
  bool get isAliasResolved =>
      (alias != null && alias!.trim().isNotEmpty && alias!.trim() != name) ||
      (resolved != null &&
          resolved!.trim().isNotEmpty &&
          resolved!.trim() != name);

  /// Whether this tag has 0 posts on the server (possible typo or brand new tag).
  bool get isNewOrEmpty => !isAliasResolved && (postCount ?? 0) <= 0;

  /// Whether this tag automatically implies one or more parent tags.
  bool get hasImplications => implies.isNotEmpty;

  factory TagPreviewEntry.fromJson(Map<String, dynamic> json) {
    final name = _asStr(json['name']).trim();
    final resolved = _asOptStr(json['resolved']);
    final alias = _asOptStr(json['alias']);
    final rawCategory = json['category'] ?? json['category_id'];
    final categoryId = _asInt(rawCategory);
    final rawPostCount = json['post_count'] ?? json['count'];
    final postCount = _asInt(rawPostCount);
    return TagPreviewEntry(
      id: _asInt(json['id']),
      name: name,
      resolved: resolved,
      categoryId: categoryId,
      postCount: postCount,
      alias: alias,
      implies: _asStringList(json['implies']),
    );
  }
}

/// Related tag suggestion returned by `POST /related_tag/bulk.json`.
class RelatedTagEntry {
  const RelatedTagEntry({
    required this.name,
    required this.categoryId,
    this.count = 0,
  });

  final String name;
  final int categoryId;
  final int count;

  PostTagCategory get category => PostTagCategory.fromApiId(categoryId);

  factory RelatedTagEntry.fromJson(Map<String, dynamic> json) =>
      RelatedTagEntry(
        name: _asStr(json['name']).trim(),
        categoryId: _asInt(json['category_id'] ?? json['category']) ?? 0,
        count: _asInt(json['count'] ?? json['post_count']) ?? 0,
      );
}

/// Tag count / category cache diagnostic returned by `GET /tags/{id}/correction.json`.
class TagCorrectionInfo {
  const TagCorrectionInfo({
    required this.postCount,
    required this.realPostCount,
    required this.categoryId,
    required this.categoryCacheId,
    this.tagId,
    this.tagName,
  });

  final int postCount;
  final int realPostCount;
  final int categoryId;
  final int categoryCacheId;
  final int? tagId;
  final String? tagName;

  PostTagCategory get category => PostTagCategory.fromApiId(categoryId);
  PostTagCategory get categoryCache =>
      PostTagCategory.fromApiId(categoryCacheId);

  bool get hasCountMismatch => postCount != realPostCount;
  bool get hasCategoryMismatch => categoryId != categoryCacheId;
  bool get needsFix => hasCountMismatch || hasCategoryMismatch;

  factory TagCorrectionInfo.fromJson(Map<String, dynamic> json) {
    final tagMap = _asMap(json['tag']);
    return TagCorrectionInfo(
      postCount: _asInt(json['post_count']) ?? 0,
      realPostCount: _asInt(json['real_post_count']) ?? 0,
      categoryId: _asInt(json['category']) ?? 0,
      categoryCacheId: _asInt(json['category_cache']) ?? 0,
      tagId: _asInt(tagMap?['id']) ?? _asInt(json['tag_id']),
      tagName: _asOptStr(tagMap?['name']) ?? _asOptStr(json['tag_name']),
    );
  }
}

/// Tag category change history record returned by `GET /tag_type_versions.json`.
class TagTypeVersionItem {
  const TagTypeVersionItem({
    required this.id,
    required this.tagId,
    this.tagName,
    required this.creatorId,
    this.creatorName,
    required this.oldType,
    required this.newType,
    this.isLocked = false,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final int tagId;
  final String? tagName;
  final int creatorId;
  final String? creatorName;
  final int oldType;
  final int newType;
  final bool isLocked;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  PostTagCategory get oldCategory => PostTagCategory.fromApiId(oldType);
  PostTagCategory get newCategory => PostTagCategory.fromApiId(newType);

  factory TagTypeVersionItem.fromJson(Map<String, dynamic> json) =>
      TagTypeVersionItem(
        id: _asInt(json['id']) ?? 0,
        tagId: _asInt(json['tag_id']) ?? 0,
        tagName: _asOptStr(json['tag_name'] ?? json['tag']),
        creatorId: _asInt(json['creator_id']) ?? 0,
        creatorName: _asOptStr(json['creator_name'] ?? json['updater_name']),
        oldType: _asInt(json['old_type']) ?? 0,
        newType: _asInt(json['new_type']) ?? 0,
        isLocked: json['is_locked'] == true,
        createdAt: _parseDate(json['created_at']),
        updatedAt: _parseDate(json['updated_at']),
      );
}

/// Server-rendered DText preview returned by `POST /dtext_preview.json`.
class DTextPreviewResult {
  const DTextPreviewResult({
    required this.html,
    this.deferredPostIds = const [],
  });

  final String html;
  final List<int> deferredPostIds;

  /// Plain-text summary stripped of HTML tags for quick verification previews.
  String get plainTextPreview {
    final withBreaks = html
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'</(p|div|li|blockquote|h[1-6])>', caseSensitive: false), '\n');
    final stripped = withBreaks.replaceAll(RegExp(r'<[^>]+>'), '');
    return stripped
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
  }

  factory DTextPreviewResult.fromJson(Map<String, dynamic> json) {
    final ids = <int>{};
    final rawPosts = json['posts'];
    if (rawPosts is List) {
      for (final item in rawPosts) {
        final id = _asInt(item) ?? _asInt(_asMap(item)?['id']);
        if (id != null && id > 0) ids.add(id);
      }
    } else if (rawPosts is Map) {
      final directId = _asInt(rawPosts['id']);
      if (directId != null && directId > 0) {
        ids.add(directId);
      } else {
        for (final entry in rawPosts.entries) {
          final keyId = _asInt(entry.key);
          final valId = _asInt(_asMap(entry.value)?['id']);
          if (valId != null && valId > 0) {
            ids.add(valId);
          } else if (keyId != null && keyId > 0) {
            ids.add(keyId);
          }
        }
      }
    }
    return DTextPreviewResult(
      html: _asStr(json['html']),
      deferredPostIds: ids.toList(growable: false),
    );
  }
}

/// Historical or in-progress upload entry returned by `GET /uploads.json`
/// (or synthesized from `GET /posts.json` when regular accounts fall back
/// from `403 Access Denied` on `/uploads.json`).
class UploadHistoryItem {
  const UploadHistoryItem({
    required this.id,
    required this.uploaderId,
    required this.uploaderName,
    this.source = '',
    this.rating = 'q',
    this.tagString = '',
    this.submittedTagString,
    required this.status,
    this.postId,
    this.duplicatePostId,
    this.parentId,
    this.description = '',
    this.md5,
    this.fileExt,
    this.fileSize,
    this.imageWidth,
    this.imageHeight,
    this.previewUrl,
    this.processingStep,
    this.errorMessage,
    this.warningMessages = const [],
    this.isAnimated = false,
    this.hasSound = false,
    this.asPending = false,
    this.isFromPostsFallback = false,
    this.createdAt,
    this.updatedAt,
    this.processedAt,
  });

  final int id;
  final int uploaderId;
  final String uploaderName;
  final String source;
  final String rating;
  final String tagString;
  final String? submittedTagString;
  final String status;
  final int? postId;
  final int? duplicatePostId;
  final int? parentId;
  final String description;
  final String? md5;
  final String? fileExt;
  final int? fileSize;
  final int? imageWidth;
  final int? imageHeight;
  final String? previewUrl;
  final String? processingStep;
  final String? errorMessage;
  final List<String> warningMessages;
  final bool isAnimated;
  final bool hasSound;
  final bool asPending;
  final bool isFromPostsFallback;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? processedAt;

  String get normalizedStatus => status.trim().toLowerCase();

  bool get isCompleted => normalizedStatus == 'completed';
  bool get isDuplicate => normalizedStatus.startsWith('duplicate');
  bool get isFlagged => normalizedStatus == 'flagged';
  bool get isDeleted => normalizedStatus == 'deleted';
  bool get isFailed =>
      normalizedStatus == 'failed' ||
      normalizedStatus.startsWith('error') ||
      isDuplicate;
  bool get isProcessing =>
      normalizedStatus == 'processing' || normalizedStatus == 'queued';
  bool get isPending => normalizedStatus == 'pending';

  /// Best available post ID (created post or duplicate target post).
  int? get resolvedPostId {
    if (postId != null && postId! > 0) return postId;
    if (duplicatePostId != null && duplicatePostId! > 0) return duplicatePostId;
    final match = RegExp(r'duplicate:\s*(\d+)').firstMatch(normalizedStatus);
    if (match != null) return int.tryParse(match.group(1)!);
    return null;
  }

  /// Display-ready status label.
  String get statusLabel {
    if (isCompleted) return 'Completed';
    if (isDuplicate) return 'Duplicate';
    if (isFailed) return 'Failed';
    if (isFlagged) return 'Flagged';
    if (isDeleted) return 'Deleted';
    if (normalizedStatus == 'queued') return 'Queued';
    if (isProcessing) return 'Processing';
    if (isPending) return 'Pending';
    return status.isEmpty ? 'Unknown' : status;
  }

  factory UploadHistoryItem.fromJson(Map<String, dynamic> json) =>
      UploadHistoryItem(
        id: _asInt(json['id']) ?? 0,
        uploaderId: _asInt(json['uploader_id']) ?? 0,
        uploaderName: _asStr(json['uploader_name']),
        source: _asStr(json['source']),
        rating: _asStr(json['rating']).isEmpty ? 'q' : _asStr(json['rating']),
        tagString: _asStr(json['tag_string']),
        submittedTagString: _asOptStr(json['submitted_tag_string']),
        status: _asStr(json['status']),
        postId: _asInt(json['post_id']),
        duplicatePostId: _asInt(json['duplicate_post_id']),
        parentId: _asInt(json['parent_id']),
        description: _asStr(json['description']),
        md5: _asOptStr(json['md5']),
        fileExt: _asOptStr(json['file_ext']),
        fileSize: _asInt(json['file_size']),
        imageWidth: _asInt(json['image_width']),
        imageHeight: _asInt(json['image_height']),
        previewUrl: _asOptStr(json['preview_url']),
        processingStep: _asOptStr(json['processing_step']),
        errorMessage: _asOptStr(json['error_message']),
        warningMessages: _asStringList(json['warning_messages']),
        isAnimated: json['is_animated'] == true,
        hasSound: json['has_sound'] == true,
        asPending: json['as_pending'] == true,
        createdAt: _parseDate(json['created_at']),
        updatedAt: _parseDate(json['updated_at']),
        processedAt: _parseDate(json['processed_at']),
      );

  /// Converts a [PostSummary] (and its preloaded [PostDetail] when present)
  /// from `GET /posts.json?tags=user:<name> status:any` into an
  /// [UploadHistoryItem] for regular accounts that receive `403` on
  /// `GET /uploads.json`.
  factory UploadHistoryItem.fromPostSummary(
    PostSummary post, {
    String fallbackUploaderName = '',
  }) {
    final detail = post.preloadedDetail;
    final String status;
    if (detail?.isDeleted == true) {
      status = 'deleted';
    } else if (detail?.isFlagged == true) {
      status = 'flagged';
    } else if (detail?.isPending == true) {
      status = 'pending';
    } else {
      status = 'completed';
    }

    final tags = <String>[];
    if (detail != null) {
      for (final category in PostTagCategory.values) {
        final group = detail.tagsByCategory[category];
        if (group != null && group.isNotEmpty) {
          tags.addAll(group);
        }
      }
    }

    return UploadHistoryItem(
      id: post.id,
      uploaderId: detail?.uploaderId ?? 0,
      uploaderName: detail?.uploaderName?.trim().isNotEmpty == true
          ? detail!.uploaderName!.trim()
          : fallbackUploaderName,
      source: detail?.sources.join('\n') ?? '',
      rating: post.rating.isEmpty ? 'q' : post.rating,
      tagString: tags.join(' '),
      status: status,
      postId: post.id,
      parentId: detail?.parentId,
      description: detail?.description ?? '',
      md5: detail?.md5,
      fileExt: post.fileExt.isEmpty ? null : post.fileExt,
      fileSize: detail != null && detail.fileSize > 0 ? detail.fileSize : null,
      imageWidth: post.width > 0 ? post.width : null,
      imageHeight: post.height > 0 ? post.height : null,
      previewUrl: post.preferredThumbnailUrl,
      isAnimated: post.isAnimated,
      asPending: detail?.isPending == true,
      isFromPostsFallback: true,
      createdAt: detail?.createdAt,
      updatedAt: detail?.updatedAt,
    );
  }
}

/// Page result returned by [TaggerUploaderToolsApi.fetchUploadsPage].
class UploadHistoryPage {
  const UploadHistoryPage({
    required this.items,
    this.usedPostsFallback = false,
  });

  final List<UploadHistoryItem> items;
  final bool usedPostsFallback;
}

/// Upload karma ledger event returned by `GET /upload_karma_events.json`.
class UploadKarmaEventItem {
  const UploadKarmaEventItem({
    required this.id,
    required this.userId,
    required this.creatorId,
    this.postId,
    required this.reason,
    required this.delta,
    required this.balance,
    this.extraData = const {},
    this.createdAt,
  });

  final int id;
  final int userId;
  final int creatorId;
  final int? postId;
  final String reason;
  final int delta;
  final int balance;
  final Map<String, dynamic> extraData;
  final DateTime? createdAt;

  bool get isPositive => delta > 0;
  bool get isNegative => delta < 0;

  String get formattedDelta => delta > 0 ? '+$delta' : '$delta';

  String get reasonLabel => switch (reason.trim().toLowerCase()) {
    'approved' => 'Post Approved',
    'unapproved' => 'Post Unapproved',
    'deleted' => 'Post Deleted',
    'undeleted' => 'Post Undeleted',
    'replacement_penalty' => 'Replacement Penalty',
    'replacement_penalty_reversed' => 'Penalty Reversed',
    'replacement_transfer' => 'Replacement Transfer',
    'owner_change' => 'Owner Changed',
    'staff_override' => 'Staff Override',
    'queue_bypass' => 'Queue Bypass',
    final other when other.isNotEmpty => _humanizeSnakeCase(other),
    _ => 'Karma Event',
  };

  factory UploadKarmaEventItem.fromJson(Map<String, dynamic> json) =>
      UploadKarmaEventItem(
        id: _asInt(json['id']) ?? 0,
        userId: _asInt(json['user_id']) ?? 0,
        creatorId: _asInt(json['creator_id']) ?? 0,
        postId: _asInt(json['post_id']),
        reason: _asStr(json['reason']),
        delta: _asInt(json['delta']) ?? 0,
        balance: _asInt(json['balance']) ?? 0,
        extraData: _asMap(json['extra_data']) ?? const {},
        createdAt: _parseDate(json['created_at']),
      );
}

/// Upload whitelist / blacklist rule returned by `GET /upload_whitelists.json`.
class UploadWhitelistEntry {
  const UploadWhitelistEntry({
    required this.id,
    required this.pattern,
    required this.domain,
    required this.path,
    this.note = '',
    this.reason = '',
    required this.allowed,
    this.hidden = false,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final String pattern;
  final String domain;
  final String path;
  final String note;
  final String reason;
  final bool allowed;
  final bool hidden;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  /// Returns `true` when [query] matches this rule's domain (including
  /// regex-escaped domains such as `i\.4cdn\.org`), path, pattern, note,
  /// or reason (case-insensitive substring matching).
  bool matchesQuery(String query) {
    final trimmed = query.trim().toLowerCase();
    if (trimmed.isEmpty) return true;
    final unescapedDomain = domain.replaceAll(r'\', '');
    final unescapedPath = path.replaceAll(r'\', '');
    final unescapedPattern = pattern.replaceAll(r'\', '');
    final haystack = [
      domain,
      unescapedDomain,
      path,
      unescapedPath,
      pattern,
      unescapedPattern,
      note,
      reason,
    ].join('\n').toLowerCase();
    final terms = trimmed.split(RegExp(r'\s+')).where((t) => t.isNotEmpty);
    return terms.every(haystack.contains);
  }

  factory UploadWhitelistEntry.fromJson(Map<String, dynamic> json) =>
      UploadWhitelistEntry(
        id: _asInt(json['id']) ?? 0,
        pattern: _asStr(json['pattern']),
        domain: _asStr(json['domain']),
        path: _asStr(json['path']),
        note: _asStr(json['note']),
        reason: _asStr(json['reason']),
        allowed: json['allowed'] == true,
        hidden: json['hidden'] == true,
        createdAt: _parseDate(json['created_at']),
        updatedAt: _parseDate(json['updated_at']),
      );
}

/// Directory item returned by `GET /avoid_postings.json`.
class AvoidPostingDirectoryItem {
  const AvoidPostingDirectoryItem({
    required this.id,
    required this.artistId,
    required this.artistName,
    this.otherNames = const [],
    this.groupName = '',
    this.creatorId,
    this.updaterId,
    this.details = '',
    this.staffNotes,
    this.isActive = true,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final int artistId;
  final String artistName;
  final List<String> otherNames;
  final String groupName;
  final int? creatorId;
  final int? updaterId;
  final String details;
  final String? staffNotes;
  final bool isActive;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  /// Active DNP entry with specific conditions/exceptions in [details].
  bool get isConditional => isActive && details.trim().isNotEmpty;

  /// Active DNP entry with no exceptions (strict Do Not Post).
  bool get isStrictDnp => isActive && details.trim().isEmpty;

  factory AvoidPostingDirectoryItem.fromJson(Map<String, dynamic> json) {
    final artistMap = _asMap(json['artist']);
    final artistName =
        _asOptStr(json['artist_name']) ??
        _asOptStr(artistMap?['name']) ??
        'Artist #${_asInt(json['artist_id']) ?? 0}';
    return AvoidPostingDirectoryItem(
      id: _asInt(json['id']) ?? 0,
      artistId: _asInt(json['artist_id']) ?? _asInt(artistMap?['id']) ?? 0,
      artistName: artistName,
      otherNames: _asStringList(
        json['other_names'] ?? artistMap?['other_names'],
      ),
      groupName: _asStr(json['group_name'] ?? artistMap?['group_name']),
      creatorId: _asInt(json['creator_id']),
      updaterId: _asInt(json['updater_id']),
      details: _asStr(json['details']),
      staffNotes: _asOptStr(json['staff_notes']),
      isActive: json['is_active'] != false,
      createdAt: _parseDate(json['created_at']),
      updatedAt: _parseDate(json['updated_at']),
    );
  }
}

/// Revision entry returned by `GET /avoid_posting_versions.json`.
class AvoidPostingVersionItem {
  const AvoidPostingVersionItem({
    required this.id,
    required this.avoidPostingId,
    required this.updaterId,
    this.updaterName,
    this.artistName,
    this.details = '',
    this.staffNotes,
    this.isActive = true,
    this.updatedAt,
  });

  final int id;
  final int avoidPostingId;
  final int updaterId;
  final String? updaterName;
  final String? artistName;
  final String details;
  final String? staffNotes;
  final bool isActive;
  final DateTime? updatedAt;

  factory AvoidPostingVersionItem.fromJson(Map<String, dynamic> json) =>
      AvoidPostingVersionItem(
        id: _asInt(json['id']) ?? 0,
        avoidPostingId: _asInt(json['avoid_posting_id']) ?? 0,
        updaterId: _asInt(json['updater_id']) ?? 0,
        updaterName: _asOptStr(json['updater_name']),
        artistName: _asOptStr(json['artist_name']),
        details: _asStr(json['details']),
        staffNotes: _asOptStr(json['staff_notes']),
        isActive: json['is_active'] != false,
        updatedAt: _parseDate(json['updated_at']),
      );
}

/// Post approval event returned by `GET /post_approvals.json`.
class PostApprovalItem {
  const PostApprovalItem({
    required this.id,
    required this.userId,
    this.userName,
    required this.postId,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final int userId;
  final String? userName;
  final int postId;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  factory PostApprovalItem.fromJson(Map<String, dynamic> json) =>
      PostApprovalItem(
        id: _asInt(json['id']) ?? 0,
        userId: _asInt(json['user_id']) ?? 0,
        userName: _asOptStr(json['user_name']),
        postId: _asInt(json['post_id']) ?? 0,
        createdAt: _parseDate(json['created_at']),
        updatedAt: _parseDate(json['updated_at']),
      );
}

/// High-level filter categories for public moderation actions.
enum ModActionCategory {
  all('All'),
  bans('Bans'),
  tags('Tags & Aliases'),
  artistsWikis('Artists & Wikis'),
  posts('Posts'),
  forumsComments('Forums & Comments'),
  takedowns('Takedowns');

  const ModActionCategory(this.label);
  final String label;
}

/// Public moderation transparency log entry returned by `GET /mod_actions.json`.
class ModActionItem {
  const ModActionItem({
    required this.id,
    required this.creatorId,
    this.creatorName,
    required this.action,
    this.values = const {},
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final int creatorId;
  final String? creatorName;
  final String action;
  final Map<String, dynamic> values;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  String get actionLabel => _humanizeSnakeCase(action);

  /// Classifies [action] into one of the UI filter categories.
  ModActionCategory get category {
    final a = action.trim().toLowerCase();
    if (a.contains('ban') ||
        a.startsWith('user_') ||
        a.contains('feedback') ||
        a.startsWith('created_') && a.endsWith('_record')) {
      return ModActionCategory.bans;
    }
    if (a.startsWith('tag_') ||
        a == 'mass_update' ||
        a == 'nuke_tag' ||
        a.startsWith('search_trend')) {
      return ModActionCategory.tags;
    }
    if (a.startsWith('artist_') ||
        a.startsWith('wiki_') ||
        a.startsWith('avoid_posting_') ||
        a.startsWith('help_')) {
      return ModActionCategory.artistsWikis;
    }
    if (a.startsWith('post_') ||
        a.startsWith('pool_') ||
        a.startsWith('set_') ||
        a.startsWith('upload_whitelist') ||
        a.contains('flag_reason')) {
      return ModActionCategory.posts;
    }
    if (a.startsWith('forum_') ||
        a.startsWith('comment_') ||
        a.startsWith('blip_') ||
        a.startsWith('ticket_') ||
        a.startsWith('appeal_')) {
      return ModActionCategory.forumsComments;
    }
    if (a.startsWith('takedown_')) {
      return ModActionCategory.takedowns;
    }
    return ModActionCategory.all;
  }

  /// Compact key/value summary of [values] for display on transparency cards.
  List<MapEntry<String, String>> get formattedValueEntries {
    final out = <MapEntry<String, String>>[];
    for (final entry in values.entries) {
      final raw = entry.value;
      if (raw == null) continue;
      final text = raw is List ? raw.join(', ') : '$raw'.trim();
      if (text.isEmpty) continue;
      out.add(MapEntry(_humanizeSnakeCase(entry.key), text));
    }
    return out;
  }

  factory ModActionItem.fromJson(Map<String, dynamic> json) => ModActionItem(
    id: _asInt(json['id']) ?? 0,
    creatorId: _asInt(json['creator_id']) ?? 0,
    creatorName: _asOptStr(json['creator_name']),
    action: _asStr(json['action']),
    values: _asMap(json['values']) ?? const {},
    createdAt: _parseDate(json['created_at']),
    updatedAt: _parseDate(json['updated_at']),
  );
}

/// Artist / copyright takedown record (`GET /takedowns.json`, `GET /takedowns/{id}.json`, `POST /takedowns.json`).
class TakedownItem {
  const TakedownItem({
    required this.id,
    required this.status,
    this.approverId,
    this.creatorId,
    this.creatorName,
    this.reason,
    this.reasonHidden = false,
    this.source,
    this.instructions,
    this.notes,
    this.postCount = 0,
    this.postIds = const [],
    this.delPostIds = const [],
    this.vericode,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final String status;
  final int? approverId;
  final int? creatorId;
  final String? creatorName;
  final String? reason;
  final bool reasonHidden;
  final String? source;
  final String? instructions;
  final String? notes;
  final int postCount;
  final List<int> postIds;
  final List<int> delPostIds;
  final String? vericode;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  String get normalizedStatus => status.trim().toLowerCase();
  bool get isPending => normalizedStatus == 'pending';
  bool get isApproved => normalizedStatus == 'approved';
  bool get isPartial => normalizedStatus == 'partial';
  bool get isDenied => normalizedStatus == 'denied';

  String get statusLabel => switch (normalizedStatus) {
    'approved' => 'Approved',
    'denied' => 'Denied',
    'partial' => 'Partial',
    'pending' => 'Pending',
    final other when other.isNotEmpty => _humanizeSnakeCase(other),
    _ => 'Unknown',
  };

  factory TakedownItem.fromJson(Map<String, dynamic> json) => TakedownItem(
    id: _asInt(json['id']) ?? 0,
    status: _asStr(json['status']).toLowerCase(),
    approverId: _asInt(json['approver_id']),
    creatorId: _asInt(json['creator_id']),
    creatorName: _asOptStr(json['creator_name']),
    reason: _asOptStr(json['reason']),
    reasonHidden: json['reason_hidden'] == true,
    source: _asOptStr(json['source']),
    instructions: _asOptStr(json['instructions']),
    notes: _asOptStr(json['notes']),
    postCount: _asInt(json['post_count']) ?? 0,
    postIds: _parseIntList(json['post_ids']),
    delPostIds: _parseIntList(json['del_post_ids']),
    vericode: _asOptStr(json['vericode']),
    createdAt: _parseDate(json['created_at']),
    updatedAt: _parseDate(json['updated_at']),
  );
}

/// Blocked email domain entry returned by `GET /email_blacklists.json`.
class EmailBlacklistEntry {
  const EmailBlacklistEntry({
    required this.id,
    required this.domain,
    required this.reason,
    this.creatorId,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final String domain;
  final String reason;
  final int? creatorId;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  factory EmailBlacklistEntry.fromJson(Map<String, dynamic> json) =>
      EmailBlacklistEntry(
        id: _asInt(json['id']) ?? 0,
        domain: _asStr(json['domain']),
        reason: _asStr(json['reason']),
        creatorId: _asInt(json['creator_id']),
        createdAt: _parseDate(json['created_at']),
        updatedAt: _parseDate(json['updated_at']),
      );
}

/// Native e621/e926 API wrapper for Tagger, Uploader, and Transparency tools.
///
/// Delegates every request through [E621ApiClient] to preserve rate limiting,
/// retry backoff, User-Agent compliance, and Basic Auth handling.
class TaggerUploaderToolsApi {
  const TaggerUploaderToolsApi(this.client);

  final E621ApiClient client;

  /// Previews how the server will resolve aliases, implications, categories,
  /// and new/empty tags for [tags] via `POST /tags/preview.json`.
  Future<List<TagPreviewEntry>> previewTags({
    required SiteAccount account,
    required String tags,
    CancelToken? cancelToken,
  }) async {
    final trimmed = tags.trim();
    if (trimmed.isEmpty) return const [];
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/tags/preview.json',
      formData: {'tags': trimmed},
      authErrorMessage: 'Sign in to preview tags.',
      cancelToken: cancelToken,
    );
    if (data is Map && data['tags'] is List) {
      return _parseList(data['tags'], TagPreviewEntry.fromJson);
    }
    return _parseList(data, TagPreviewEntry.fromJson);
  }

  /// Fetches related tag suggestions for [query] via `POST /related_tag/bulk.json`.
  Future<List<RelatedTagEntry>> fetchRelatedTags({
    required SiteAccount account,
    required String query,
    int? categoryId,
    CancelToken? cancelToken,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/related_tag/bulk.json',
      formData: {'query': trimmed, 'category_id': ?categoryId},
      authErrorMessage: 'Sign in to fetch related tags.',
      cancelToken: cancelToken,
    );
    return _parseRelatedTagResponse(data);
  }

  /// Fetches tag count/category cache diagnostics via `GET /tags/{id}/correction.json`.
  Future<TagCorrectionInfo> fetchTagCorrection({
    required SiteAccount account,
    required int tagId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/tags/$tagId/correction.json',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return TagCorrectionInfo.fromJson(Map<String, dynamic>.from(data));
    }
    throw ApiException('Tag correction info for #$tagId could not be parsed.');
  }

  /// Triggers a staff-only tag count/category repair via
  /// `POST /tags/{id}/correction.json` (`commit=Fix`).
  Future<void> fixTagCorrection({
    required SiteAccount account,
    required int tagId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/tags/$tagId/correction.json',
      formData: const {'commit': 'Fix'},
      authErrorMessage: 'Sign in as Staff+ to fix tag corrections.',
      followRedirects: false,
      acceptRedirectAsSuccess: true,
      cancelToken: cancelToken,
    );
  }

  /// Fetches tag category change history via `GET /tag_type_versions.json`.
  Future<List<TagTypeVersionItem>> fetchTagTypeVersions({
    required SiteAccount account,
    String? tag,
    String? userName,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/tag_type_versions.json',
      queryParameters: {
        'page': page,
        'limit': limit.clamp(1, 320),
        if (tag != null && tag.trim().isNotEmpty) 'search[tag]': tag.trim(),
        if (userName != null && userName.trim().isNotEmpty)
          'search[user_name]': userName.trim(),
      },
      cancelToken: cancelToken,
    );
    if (data is Map && data['tag_type_versions'] is List) {
      return _parseList(data['tag_type_versions'], TagTypeVersionItem.fromJson);
    }
    return _parseList(data, TagTypeVersionItem.fromJson);
  }

  /// Renders DText on the e621 server via `POST /dtext_preview.json`.
  Future<DTextPreviewResult> previewDText({
    required SiteAccount account,
    required String body,
    bool allowColor = false,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/dtext_preview.json',
      formData: {
        'body': body,
        if (allowColor) 'allow_color': 'true',
      },
      authErrorMessage: 'Sign in to verify DText on the server.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return DTextPreviewResult.fromJson(Map<String, dynamic>.from(data));
    }
    if (data is String) {
      return DTextPreviewResult(html: data);
    }
    throw const ApiException('Unexpected server DText preview response.');
  }

  /// Fetches upload history records via `GET /uploads.json`, automatically
  /// falling back to `GET /posts.json?tags=user:<uploader> status:<...>` when
  /// the account receives `403 Access Denied` (regular non-Janitor accounts on
  /// e621/e926) or when [preferPostsFallback] is `true`.
  Future<List<UploadHistoryItem>> fetchUploads({
    required SiteAccount account,
    String? uploaderName,
    String? status,
    int page = 1,
    int limit = 40,
    bool preferPostsFallback = false,
    CancelToken? cancelToken,
  }) async {
    final result = await fetchUploadsPage(
      account: account,
      uploaderName: uploaderName,
      status: status,
      page: page,
      limit: limit,
      preferPostsFallback: preferPostsFallback,
      cancelToken: cancelToken,
    );
    return result.items;
  }

  /// Same as [fetchUploads], also reporting whether the response came from
  /// the `GET /posts.json` fallback.
  Future<UploadHistoryPage> fetchUploadsPage({
    required SiteAccount account,
    String? uploaderName,
    String? status,
    int page = 1,
    int limit = 40,
    bool preferPostsFallback = false,
    CancelToken? cancelToken,
  }) async {
    final effectiveUploader = _resolveUploaderName(account, uploaderName);
    if (preferPostsFallback) {
      final items = await _fetchUploadsFromPosts(
        account: account,
        uploaderName: effectiveUploader,
        status: status,
        page: page,
        limit: limit,
        cancelToken: cancelToken,
      );
      return UploadHistoryPage(items: items, usedPostsFallback: true);
    }

    try {
      final data = await client.getEndpointJson(
        account: account,
        path: '/uploads.json',
        queryParameters: {
          'page': page,
          'limit': limit.clamp(1, 320),
          if (effectiveUploader.isNotEmpty)
            'search[uploader_name]': effectiveUploader,
          if (status != null && status.trim().isNotEmpty)
            'search[status]': status.trim(),
        },
        cancelToken: cancelToken,
      );
      final items = data is Map && data['uploads'] is List
          ? _parseList(data['uploads'], UploadHistoryItem.fromJson)
          : _parseList(data, UploadHistoryItem.fromJson);
      return UploadHistoryPage(items: items, usedPostsFallback: false);
    } on ApiException catch (error) {
      if ((error.statusCode == 403 || error.isUnauthorized) &&
          effectiveUploader.isNotEmpty) {
        final items = await _fetchUploadsFromPosts(
          account: account,
          uploaderName: effectiveUploader,
          status: status,
          page: page,
          limit: limit,
          cancelToken: cancelToken,
        );
        return UploadHistoryPage(items: items, usedPostsFallback: true);
      }
      rethrow;
    }
  }

  Future<List<UploadHistoryItem>> _fetchUploadsFromPosts({
    required SiteAccount account,
    required String uploaderName,
    String? status,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    if (uploaderName.isEmpty) return const [];
    final normalizedStatus = status?.trim().toLowerCase() ?? '';
    final String? statusTag = switch (normalizedStatus) {
      '' || 'all' => 'status:any',
      'completed' || 'active' => 'status:active',
      'pending' => 'status:pending',
      'flagged' => 'status:flagged',
      'deleted' => 'status:deleted',
      'failed' || 'processing' || 'queued' => null,
      _ => 'status:any',
    };
    if (statusTag == null) {
      // Failed or in-progress uploads do not create posts on e621.
      return const [];
    }

    final posts = await client.fetchPosts(
      account: account,
      tags: 'user:$uploaderName $statusTag',
      page: '$page',
      limit: limit.clamp(1, 320),
      cancelToken: cancelToken,
    );
    return posts
        .map(
          (post) => UploadHistoryItem.fromPostSummary(
            post,
            fallbackUploaderName: uploaderName,
          ),
        )
        .toList(growable: false);
  }

  static String _resolveUploaderName(
    SiteAccount account,
    String? uploaderName,
  ) {
    final override = uploaderName?.trim();
    if (override != null && override.isNotEmpty) return override;
    return account.username?.trim() ?? '';
  }

  /// Fetches upload karma events via `GET /upload_karma_events.json`.
  Future<List<UploadKarmaEventItem>> fetchUploadKarmaEvents({
    required SiteAccount account,
    String? userName,
    int? postId,
    String? reason,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/upload_karma_events.json',
      queryParameters: {
        'page': page,
        'limit': limit.clamp(1, 320),
        if (userName != null && userName.trim().isNotEmpty)
          'search[user_name]': userName.trim(),
        if (postId != null && postId > 0) 'search[post_id]': postId,
        if (reason != null && reason.trim().isNotEmpty)
          'search[reason]': reason.trim(),
      },
      cancelToken: cancelToken,
    );
    if (data is Map && data['upload_karma_events'] is List) {
      return _parseList(
        data['upload_karma_events'],
        UploadKarmaEventItem.fromJson,
      );
    }
    return _parseList(data, UploadKarmaEventItem.fromJson);
  }

  /// Fetches searchable upload whitelist entries via `GET /upload_whitelists.json`.
  ///
  /// When [domain] is supplied without wildcards, wraps it in `*...*` so e621's
  /// server-side `search[domain]` performs substring matching instead of exact
  /// domain equality.
  Future<List<UploadWhitelistEntry>> fetchUploadWhitelists({
    required SiteAccount account,
    String? domain,
    String? reason,
    int page = 1,
    int limit = 320,
    CancelToken? cancelToken,
  }) async {
    final trimmedDomain = domain?.trim() ?? '';
    final serverDomain = trimmedDomain.isEmpty
        ? null
        : (trimmedDomain.contains('*') ? trimmedDomain : '*$trimmedDomain*');
    final data = await client.getEndpointJson(
      account: account,
      path: '/upload_whitelists.json',
      queryParameters: {
        'page': page,
        'limit': limit.clamp(1, 320),
        'search[domain]': ?serverDomain,
        if (reason != null && reason.trim().isNotEmpty)
          'search[reason]': reason.trim(),
      },
      cancelToken: cancelToken,
    );
    if (data is Map && data['upload_whitelists'] is List) {
      return _parseList(
        data['upload_whitelists'],
        UploadWhitelistEntry.fromJson,
      );
    }
    return _parseList(data, UploadWhitelistEntry.fromJson);
  }

  /// Loads all upload whitelist rules (up to [maxPages] pages of `limit=320`)
  /// so screens can filter live client-side across regex-escaped domains,
  /// paths, patterns, notes, and reasons.
  Future<List<UploadWhitelistEntry>> fetchAllUploadWhitelists({
    required SiteAccount account,
    int maxPages = 5,
    CancelToken? cancelToken,
  }) async {
    const pageLimit = 320;
    final all = <UploadWhitelistEntry>[];
    final seenIds = <int>{};
    for (var page = 1; page <= maxPages; page++) {
      final batch = await fetchUploadWhitelists(
        account: account,
        page: page,
        limit: pageLimit,
        cancelToken: cancelToken,
      );
      if (batch.isEmpty) break;
      for (final entry in batch) {
        if (entry.id > 0 && !seenIds.add(entry.id)) continue;
        all.add(entry);
      }
      if (batch.length < pageLimit) break;
    }
    return all;
  }

  /// Checks whether [url] is permitted by the server's upload whitelist via
  /// `GET /upload_whitelists/is_allowed.json`.
  Future<UploadWhitelistCheck> checkUploadWhitelistUrl({
    required SiteAccount account,
    required String url,
    CancelToken? cancelToken,
  }) => client.checkUploadWhitelist(
    account: account,
    url: url,
    cancelToken: cancelToken,
  );

  /// Fetches the public Do-Not-Post directory via `GET /avoid_postings.json`.
  Future<List<AvoidPostingDirectoryItem>> fetchAvoidPostingsDirectory({
    required SiteAccount account,
    String? nameMatches,
    bool? isActive,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/avoid_postings.json',
      queryParameters: {
        'page': page,
        'limit': limit.clamp(1, 320),
        if (nameMatches != null && nameMatches.trim().isNotEmpty)
          'search[any_name_matches]': nameMatches.trim(),
        if (isActive != null) 'search[is_active]': isActive ? 'true' : 'false',
      },
      cancelToken: cancelToken,
    );
    if (data is Map && data['avoid_postings'] is List) {
      return _parseList(
        data['avoid_postings'],
        AvoidPostingDirectoryItem.fromJson,
      );
    }
    return _parseList(data, AvoidPostingDirectoryItem.fromJson);
  }

  /// Fetches Avoid Posting rule change history via `GET /avoid_posting_versions.json`.
  Future<List<AvoidPostingVersionItem>> fetchAvoidPostingVersions({
    required SiteAccount account,
    String? artistName,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/avoid_posting_versions.json',
      queryParameters: {
        'page': page,
        'limit': limit.clamp(1, 320),
        if (artistName != null && artistName.trim().isNotEmpty)
          'search[artist_name]': artistName.trim(),
      },
      cancelToken: cancelToken,
    );
    if (data is Map && data['avoid_posting_versions'] is List) {
      return _parseList(
        data['avoid_posting_versions'],
        AvoidPostingVersionItem.fromJson,
      );
    }
    return _parseList(data, AvoidPostingVersionItem.fromJson);
  }

  /// Fetches post approval records via `GET /post_approvals.json`.
  Future<List<PostApprovalItem>> fetchPostApprovals({
    required SiteAccount account,
    int? postId,
    String? userName,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/post_approvals.json',
      queryParameters: {
        'page': page,
        'limit': limit.clamp(1, 320),
        if (postId != null && postId > 0) 'search[post_id]': postId,
        if (userName != null && userName.trim().isNotEmpty)
          'search[user_name]': userName.trim(),
      },
      cancelToken: cancelToken,
    );
    if (data is Map && data['post_approvals'] is List) {
      return _parseList(data['post_approvals'], PostApprovalItem.fromJson);
    }
    return _parseList(data, PostApprovalItem.fromJson);
  }

  /// Fetches public moderation actions via `GET /mod_actions.json`.
  Future<List<ModActionItem>> fetchModActions({
    required SiteAccount account,
    String? creatorName,
    String? action,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/mod_actions.json',
      queryParameters: {
        'page': page,
        'limit': limit.clamp(1, 320),
        if (creatorName != null && creatorName.trim().isNotEmpty)
          'search[creator_name]': creatorName.trim(),
        if (action != null && action.trim().isNotEmpty)
          'search[action]': action.trim(),
      },
      cancelToken: cancelToken,
    );
    if (data is Map && data['mod_actions'] is List) {
      return _parseList(data['mod_actions'], ModActionItem.fromJson);
    }
    return _parseList(data, ModActionItem.fromJson);
  }

  /// Fetches public takedowns via `GET /takedowns.json`.
  Future<List<TakedownItem>> fetchTakedowns({
    required SiteAccount account,
    String? status,
    String? vericode,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/takedowns.json',
      queryParameters: {
        'page': page,
        'limit': limit.clamp(1, 320),
        if (status != null && status.trim().isNotEmpty)
          'search[status]': status.trim(),
        if (vericode != null && vericode.trim().isNotEmpty)
          'search[vericode]': vericode.trim(),
      },
      cancelToken: cancelToken,
    );
    if (data is Map && data['takedowns'] is List) {
      return _parseList(data['takedowns'], TakedownItem.fromJson);
    }
    return _parseList(data, TakedownItem.fromJson);
  }

  /// Fetches details for a single takedown via `GET /takedowns/{id}.json`.
  Future<TakedownItem> fetchTakedownById({
    required SiteAccount account,
    required int takedownId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/takedowns/$takedownId.json',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      final raw = data['takedown'] is Map
          ? Map<String, dynamic>.from(data['takedown'] as Map)
          : Map<String, dynamic>.from(data);
      return TakedownItem.fromJson(raw);
    }
    throw ApiException('Takedown #$takedownId could not be parsed.');
  }

  /// Submits a new artist/copyright takedown request via `POST /takedowns.json`.
  Future<TakedownItem> createTakedown({
    required SiteAccount account,
    required String email,
    required String reason,
    String? source,
    String? instructions,
    List<int> postIds = const [],
    bool reasonHidden = false,
    CancelToken? cancelToken,
  }) async {
    final trimmedEmail = email.trim();
    final trimmedReason = reason.trim();
    if (trimmedEmail.isEmpty) {
      throw const ApiException('Enter a contact email address.');
    }
    if (trimmedReason.isEmpty) {
      throw const ApiException('Enter a reason for the takedown request.');
    }

    final pairs = <String>[
      _formPair('takedown[email]', trimmedEmail),
      _formPair('takedown[reason]', trimmedReason),
      if (source != null && source.trim().isNotEmpty)
        _formPair('takedown[source]', source.trim()),
      if (instructions != null && instructions.trim().isNotEmpty)
        _formPair('takedown[instructions]', instructions.trim()),
      _formPair('takedown[reason_hidden]', reasonHidden ? 'true' : 'false'),
      for (final id in postIds.where((id) => id > 0).toSet())
        _formPair('takedown[post_ids][]', '$id'),
    ];

    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/takedowns.json',
      formData: pairs.join('&'),
      authErrorMessage: 'Sign in to submit a takedown request.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      final raw = data['takedown'] is Map
          ? Map<String, dynamic>.from(data['takedown'] as Map)
          : Map<String, dynamic>.from(data);
      return TakedownItem.fromJson(raw);
    }
    return TakedownItem(
      id: 0,
      status: 'pending',
      reason: trimmedReason,
      reasonHidden: reasonHidden,
      source: source?.trim(),
      instructions: instructions?.trim(),
      postCount: postIds.where((id) => id > 0).length,
      postIds: postIds.where((id) => id > 0).toList(growable: false),
    );
  }

  /// Fetches blocked email domains via `GET /email_blacklists.json`.
  Future<List<EmailBlacklistEntry>> fetchEmailBlacklists({
    required SiteAccount account,
    String? domain,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/email_blacklists.json',
      queryParameters: {
        'page': page,
        'limit': limit.clamp(1, 320),
        if (domain != null && domain.trim().isNotEmpty)
          'search[domain]': domain.trim(),
      },
      cancelToken: cancelToken,
    );
    if (data is Map && data['email_blacklists'] is List) {
      return _parseList(
        data['email_blacklists'],
        EmailBlacklistEntry.fromJson,
      );
    }
    return _parseList(data, EmailBlacklistEntry.fromJson);
  }

  static List<RelatedTagEntry> _parseRelatedTagResponse(dynamic data) {
    final byName = <String, RelatedTagEntry>{};

    void addCandidate(dynamic item) {
      if (item is Map) {
        final entry = RelatedTagEntry.fromJson(Map<String, dynamic>.from(item));
        if (entry.name.isNotEmpty) {
          byName.putIfAbsent(entry.name, () => entry);
        }
      } else if (item is List && item.isNotEmpty) {
        final name = _asStr(item[0]).trim();
        final categoryId = item.length > 1 ? (_asInt(item[1]) ?? 0) : 0;
        final count = item.length > 2 ? (_asInt(item[2]) ?? 0) : 0;
        if (name.isNotEmpty) {
          byName.putIfAbsent(
            name,
            () => RelatedTagEntry(
              name: name,
              categoryId: categoryId,
              count: count,
            ),
          );
        }
      }
    }

    if (data is List) {
      for (final item in data) {
        addCandidate(item);
      }
    } else if (data is Map) {
      if (data['name'] is String) {
        addCandidate(data);
      } else {
        for (final value in data.values) {
          if (value is List) {
            for (final item in value) {
              addCandidate(item);
            }
          } else if (value is Map) {
            addCandidate(value);
          }
        }
      }
    }

    return byName.values.toList(growable: false);
  }

  static List<T> _parseList<T>(
    dynamic raw,
    T Function(Map<String, dynamic> json) fromJson,
  ) {
    if (raw is! List) return const [];
    final out = <T>[];
    for (final item in raw) {
      if (item is Map<String, dynamic>) {
        out.add(fromJson(item));
      } else if (item is Map) {
        out.add(fromJson(Map<String, dynamic>.from(item)));
      }
    }
    return out;
  }
}

String _formPair(String key, String value) =>
    '${Uri.encodeQueryComponent(key)}=${Uri.encodeQueryComponent(value)}';

int? _asInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

String _asStr(dynamic value) => value is String ? value : '';

String? _asOptStr(dynamic value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

Map<String, dynamic>? _asMap(dynamic value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

DateTime? _parseDate(dynamic value) {
  if (value is! String || value.trim().isEmpty) return null;
  return DateTime.tryParse(value.trim());
}

List<String> _asStringList(dynamic value) {
  if (value is! List) return const [];
  return value
      .whereType<String>()
      .map((item) => item.trim())
      .where((item) => item.isNotEmpty)
      .toList(growable: false);
}

List<int> _parseIntList(dynamic value) {
  if (value is List) {
    return value
        .map(_asInt)
        .whereType<int>()
        .where((id) => id > 0)
        .toList(growable: false);
  }
  if (value is String && value.trim().isNotEmpty) {
    return value
        .split(RegExp(r'[\s,]+'))
        .map((part) => int.tryParse(part.trim()))
        .whereType<int>()
        .where((id) => id > 0)
        .toList(growable: false);
  }
  return const [];
}

String _humanizeSnakeCase(String value) {
  final parts = value
      .trim()
      .split(RegExp(r'[_\s]+'))
      .where((part) => part.isNotEmpty)
      .map((part) => '${part[0].toUpperCase()}${part.substring(1)}');
  return parts.join(' ');
}
