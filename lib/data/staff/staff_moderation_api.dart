/// Complete strongly-typed Staff Moderation API layer covering all e621/e926
/// Janitor, Approver, Moderator, BD Staff, and Admin endpoints.
library;

import 'package:dio/dio.dart';

import '../accounts/site_account.dart';
import '../api/e621_api_client.dart';
import '../community/forum_models.dart';
import '../listings/site_listings_models.dart';
import '../social/tickets_news_mascots_api.dart';
import '../social/user_profile_api.dart';
import '../uploads/upload_url_rules.dart';

// ---------------------------------------------------------------------------
// Constants
// ---------------------------------------------------------------------------

/// Supported status values for `GET /post_replacements.json`.
const List<String> kPostReplacementStatuses = <String>[
  'pending',
  'approved',
  'rejected',
  'promoted',
];

/// Supported warning record types for comment/blip/forum/ticket moderation.
const List<String> kWarningRecordTypes = <String>[
  'warning',
  'record',
  'ban',
  'unmark',
];

/// Supported resolution status values for `PATCH /appeals/{id}.json`.
const List<String> kAppealResolveStatuses = <String>['approved', 'partial'];

/// Supported `versionable_type` values for `GET /edit_histories.json`.
const List<String> kEditHistoryTypes = <String>[
  'Comment',
  'Blip',
  'ForumPost',
];

// ---------------------------------------------------------------------------
// Models
// ---------------------------------------------------------------------------

/// Post replacement queue entry (`GET /post_replacements.json`).
class PostReplacementItem {
  const PostReplacementItem({
    required this.id,
    required this.postId,
    required this.creatorId,
    this.creatorName,
    this.approverId,
    this.approverName,
    this.uploaderIdOnApprove,
    this.fileExt = '',
    this.fileSize = 0,
    this.imageWidth = 0,
    this.imageHeight = 0,
    this.md5 = '',
    this.source = '',
    this.fileName = '',
    required this.status,
    this.reason = '',
    this.sequenceNumber = 0,
    this.penalized = false,
    this.replacementUrl,
    this.previewUrl,
    this.originalFileExt,
    this.originalFileSize,
    this.originalImageWidth,
    this.originalImageHeight,
    this.originalPreviewUrl,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final int postId;
  final int creatorId;
  final String? creatorName;
  final int? approverId;
  final String? approverName;
  final int? uploaderIdOnApprove;
  final String fileExt;
  final int fileSize;
  final int imageWidth;
  final int imageHeight;
  final String md5;
  final String source;
  final String fileName;
  final String status;
  final String reason;
  final int sequenceNumber;
  final bool penalized;
  final String? replacementUrl;
  final String? previewUrl;
  final String? originalFileExt;
  final int? originalFileSize;
  final int? originalImageWidth;
  final int? originalImageHeight;
  final String? originalPreviewUrl;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  bool get isPending => status == 'pending';
  bool get isApproved => status == 'approved';
  bool get isRejected => status == 'rejected';
  bool get isPromoted => status == 'promoted';

  String get displayCreator =>
      (creatorName != null && creatorName!.trim().isNotEmpty)
      ? creatorName!.trim()
      : 'User #$creatorId';

  String get dimensionsLabel =>
      (imageWidth > 0 && imageHeight > 0) ? '${imageWidth}x$imageHeight' : '—';

  String get originalDimensionsLabel =>
      (originalImageWidth != null &&
          originalImageHeight != null &&
          originalImageWidth! > 0 &&
          originalImageHeight! > 0)
      ? '${originalImageWidth}x$originalImageHeight'
      : '—';

  PostReplacementItem copyWith({
    String? status,
    bool? penalized,
    int? postId,
    int? approverId,
    String? approverName,
  }) => PostReplacementItem(
    id: id,
    postId: postId ?? this.postId,
    creatorId: creatorId,
    creatorName: creatorName,
    approverId: approverId ?? this.approverId,
    approverName: approverName ?? this.approverName,
    uploaderIdOnApprove: uploaderIdOnApprove,
    fileExt: fileExt,
    fileSize: fileSize,
    imageWidth: imageWidth,
    imageHeight: imageHeight,
    md5: md5,
    source: source,
    fileName: fileName,
    status: status ?? this.status,
    reason: reason,
    sequenceNumber: sequenceNumber,
    penalized: penalized ?? this.penalized,
    replacementUrl: replacementUrl,
    previewUrl: previewUrl,
    originalFileExt: originalFileExt,
    originalFileSize: originalFileSize,
    originalImageWidth: originalImageWidth,
    originalImageHeight: originalImageHeight,
    originalPreviewUrl: originalPreviewUrl,
    createdAt: createdAt,
    updatedAt: updatedAt,
  );

  factory PostReplacementItem.fromJson(Map<String, dynamic> json) {
    final original = json['original'] is Map
        ? Map<String, dynamic>.from(json['original'] as Map)
        : null;
    return PostReplacementItem(
      id: _asInt(json['id']) ?? 0,
      postId: _asInt(json['post_id']) ?? 0,
      creatorId: _asInt(json['creator_id']) ?? 0,
      creatorName: _asOptStr(json['creator_name']),
      approverId: _asInt(json['approver_id']),
      approverName: _asOptStr(json['approver_name']),
      uploaderIdOnApprove: _asInt(json['uploader_id_on_approve']),
      fileExt: _asStr(json['file_ext']),
      fileSize: _asInt(json['file_size']) ?? 0,
      imageWidth: _asInt(json['image_width']) ?? 0,
      imageHeight: _asInt(json['image_height']) ?? 0,
      md5: _asStr(json['md5']),
      source: _asStr(json['source']),
      fileName: _asStr(json['file_name']),
      status: _asStr(json['status']).toLowerCase(),
      reason: _asStr(json['reason']),
      sequenceNumber: _asInt(json['sequence_number']) ?? 0,
      penalized:
          json['penalized'] == true || json['penalize_uploader'] == true,
      replacementUrl:
          _asOptStr(json['replacement_url']) ?? _asOptStr(json['file_url']),
      previewUrl:
          _asOptStr(json['preview_url']) ?? _asOptStr(json['thumbnail_url']),
      originalFileExt:
          _asOptStr(json['original_file_ext']) ??
          _asOptStr(original?['file_ext']),
      originalFileSize:
          _asInt(json['original_file_size']) ?? _asInt(original?['file_size']),
      originalImageWidth:
          _asInt(json['original_image_width']) ??
          _asInt(original?['image_width']),
      originalImageHeight:
          _asInt(json['original_image_height']) ??
          _asInt(original?['image_height']),
      originalPreviewUrl:
          _asOptStr(json['original_preview_url']) ??
          _asOptStr(original?['preview_url']),
      createdAt: _parseDate(json['created_at']),
      updatedAt: _parseDate(json['updated_at']),
    );
  }
}

/// Moderation appeal record (`GET /appeals.json`, `GET /appeals/{id}.json`).
class PostAppealItem {
  const PostAppealItem({
    required this.id,
    this.creatorId,
    this.creatorName,
    required this.dispId,
    this.qtype = 'flag',
    required this.status,
    this.reason = '',
    this.response = '',
    this.claimantId,
    this.claimantName,
    this.handlerId,
    this.accusedId,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final int? creatorId;
  final String? creatorName;
  final String dispId;
  final String qtype;
  final String status;
  final String reason;
  final String response;
  final int? claimantId;
  final String? claimantName;
  final int? handlerId;
  final int? accusedId;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  bool get isPending => status == 'pending';
  bool get isApproved => status == 'approved';
  bool get isPartial => status == 'partial';
  bool get isRejected => status == 'rejected';
  bool get isClaimed => claimantId != null && claimantId! > 0;
  bool get hasResponse => response.trim().isNotEmpty;

  int? get dispPostId => int.tryParse(dispId.trim());

  String get displayCreator =>
      (creatorName != null && creatorName!.trim().isNotEmpty)
      ? creatorName!.trim()
      : (creatorId != null && creatorId! > 0 ? 'User #$creatorId' : 'Unknown');

  String get displayClaimant =>
      (claimantName != null && claimantName!.trim().isNotEmpty)
      ? claimantName!.trim()
      : (claimantId != null && claimantId! > 0
            ? 'Staff #$claimantId'
            : 'Unclaimed');

  PostAppealItem copyWith({
    String? status,
    String? response,
    int? claimantId,
    bool clearClaimant = false,
    String? claimantName,
    int? handlerId,
  }) => PostAppealItem(
    id: id,
    creatorId: creatorId,
    creatorName: creatorName,
    dispId: dispId,
    qtype: qtype,
    status: status ?? this.status,
    reason: reason,
    response: response ?? this.response,
    claimantId: clearClaimant ? null : (claimantId ?? this.claimantId),
    claimantName: clearClaimant ? null : (claimantName ?? this.claimantName),
    handlerId: handlerId ?? this.handlerId,
    accusedId: accusedId,
    createdAt: createdAt,
    updatedAt: updatedAt,
  );

  factory PostAppealItem.fromJson(Map<String, dynamic> json) => PostAppealItem(
    id: _asInt(json['id']) ?? 0,
    creatorId: _asInt(json['creator_id']),
    creatorName: _asOptStr(json['creator_name']),
    dispId: '${json['disp_id'] ?? ''}'.trim(),
    qtype: _asOptStr(json['qtype'])?.toLowerCase() ?? 'flag',
    status: _asOptStr(json['status'])?.toLowerCase() ?? 'pending',
    reason: _asStr(json['reason']),
    response: _asStr(json['response']),
    claimantId: _asInt(json['claimant_id']),
    claimantName: _asOptStr(json['claimant_name']),
    handlerId: _asInt(json['handler_id']),
    accusedId: _asInt(json['accused_id']),
    createdAt: _parseDate(json['created_at']),
    updatedAt: _parseDate(json['updated_at']),
  );
}

/// Colleague post disapproval entry (`GET /staff/post/disapprovals.json`).
class PostDisapprovalEntry {
  const PostDisapprovalEntry({
    required this.id,
    required this.userId,
    this.creatorName,
    required this.postId,
    required this.reason,
    this.message,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final int userId;
  final String? creatorName;
  final int postId;
  final String reason;
  final String? message;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  String get displayCreator =>
      (creatorName != null && creatorName!.trim().isNotEmpty)
      ? creatorName!.trim()
      : 'User #$userId';

  String get reasonLabel => switch (reason.trim().toLowerCase()) {
    'borderline_quality' => 'Borderline quality',
    'borderline_relevancy' => 'Borderline relevancy',
    'other' => 'Other',
    final other when other.isNotEmpty => other.replaceAll('_', ' '),
    _ => 'Disapproved',
  };

  factory PostDisapprovalEntry.fromJson(Map<String, dynamic> json) =>
      PostDisapprovalEntry(
        id: _asInt(json['id']) ?? 0,
        userId: _asInt(json['user_id']) ?? 0,
        creatorName:
            _asOptStr(json['creator_name']) ?? _asOptStr(json['user_name']),
        postId: _asInt(json['post_id']) ?? 0,
        reason: _asStr(json['reason']),
        message: _asOptStr(json['message']),
        createdAt: _parseDate(json['created_at']),
        updatedAt: _parseDate(json['updated_at']),
      );
}

/// Previous uploader entry (`GET /staff/post/posts/{id}/previous_owners.json`).
class PostPreviousOwner {
  const PostPreviousOwner({required this.id, required this.name});

  final int id;
  final String name;

  factory PostPreviousOwner.fromJson(Map<String, dynamic> json) =>
      PostPreviousOwner(
        id: _asInt(json['id']) ?? 0,
        name: _asStr(json['name']),
      );
}

/// Suspected alt account match (`GET /staff/user_alts.json`).
class UserAltEntry {
  const UserAltEntry({
    required this.userId,
    required this.score,
    this.handoff = false,
    this.handoffUsers,
    this.sharedExact = 0,
    this.sharedSubnet = 0,
    this.totalIps = 0,
    this.ratio = 0,
    this.rarestUsers = 0,
    this.overlapFirst,
    this.overlapLast,
    this.lastCoSeen,
    this.concurrent = false,
    this.deleted = false,
    this.userName,
    this.userLevelString,
    this.userCreatedAt,
  });

  final int userId;
  final double score;
  final bool handoff;
  final int? handoffUsers;
  final int sharedExact;
  final int sharedSubnet;
  final int totalIps;
  final double ratio;
  final int rarestUsers;
  final DateTime? overlapFirst;
  final DateTime? overlapLast;
  final DateTime? lastCoSeen;
  final bool concurrent;
  final bool deleted;
  final String? userName;
  final String? userLevelString;
  final DateTime? userCreatedAt;

  String get displayUser => (userName != null && userName!.trim().isNotEmpty)
      ? userName!.trim()
      : 'User #$userId';

  factory UserAltEntry.fromJson(Map<String, dynamic> json) {
    final nested = json['user'] is Map
        ? Map<String, dynamic>.from(json['user'] as Map)
        : null;
    return UserAltEntry(
      userId: _asInt(json['user_id']) ?? _asInt(nested?['id']) ?? 0,
      score: _asDouble(json['score']) ?? 0,
      handoff: json['handoff'] == true,
      handoffUsers: _asInt(json['handoff_users']),
      sharedExact: _asInt(json['shared_exact']) ?? 0,
      sharedSubnet: _asInt(json['shared_subnet']) ?? 0,
      totalIps: _asInt(json['total_ips']) ?? 0,
      ratio: _asDouble(json['ratio']) ?? 0,
      rarestUsers: _asInt(json['rarest_users']) ?? 0,
      overlapFirst: _parseDate(json['overlap_first']),
      overlapLast: _parseDate(json['overlap_last']),
      lastCoSeen: _parseDate(json['last_co_seen']),
      concurrent: json['concurrent'] == true,
      deleted: json['deleted'] == true,
      userName: _asOptStr(nested?['name']),
      userLevelString: _asOptStr(nested?['level_string']),
      userCreatedAt: _parseDate(nested?['created_at']),
    );
  }
}

/// Post vote audit entry (`GET /post_votes.json`).
class PostVoteEntry {
  const PostVoteEntry({
    required this.id,
    required this.postId,
    required this.userId,
    this.userName,
    required this.score,
    this.isLocked = false,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final int postId;
  final int userId;
  final String? userName;
  final int score;
  final bool isLocked;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  factory PostVoteEntry.fromJson(Map<String, dynamic> json) => PostVoteEntry(
    id: _asInt(json['id']) ?? 0,
    postId: _asInt(json['post_id']) ?? 0,
    userId: _asInt(json['user_id']) ?? 0,
    userName: _asOptStr(json['user_name']),
    score: _asInt(json['score']) ?? 0,
    isLocked: json['is_locked'] == true,
    createdAt: _parseDate(json['created_at']),
    updatedAt: _parseDate(json['updated_at']),
  );
}

/// Comment vote audit entry (`GET /comment_votes.json`).
class CommentVoteEntry {
  const CommentVoteEntry({
    required this.id,
    required this.commentId,
    required this.userId,
    this.userName,
    required this.score,
    this.isLocked = false,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final int commentId;
  final int userId;
  final String? userName;
  final int score;
  final bool isLocked;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  factory CommentVoteEntry.fromJson(Map<String, dynamic> json) =>
      CommentVoteEntry(
        id: _asInt(json['id']) ?? 0,
        commentId: _asInt(json['comment_id']) ?? 0,
        userId: _asInt(json['user_id']) ?? 0,
        userName: _asOptStr(json['user_name']),
        score: _asInt(json['score']) ?? 0,
        isLocked: json['is_locked'] == true,
        createdAt: _parseDate(json['created_at']),
        updatedAt: _parseDate(json['updated_at']),
      );
}

/// Comment/Blip/ForumPost edit revision (`GET /edit_histories.json`).
class EditHistoryEntry {
  const EditHistoryEntry({
    required this.id,
    required this.body,
    this.subject,
    required this.versionableType,
    required this.versionableId,
    required this.version,
    required this.userId,
    this.userName,
    this.ipAddr,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final String body;
  final String? subject;
  final String versionableType;
  final int versionableId;
  final int version;
  final int userId;
  final String? userName;
  final String? ipAddr;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  factory EditHistoryEntry.fromJson(Map<String, dynamic> json) =>
      EditHistoryEntry(
        id: _asInt(json['id']) ?? 0,
        body: _asStr(json['body']),
        subject: _asOptStr(json['subject']),
        versionableType: _asStr(json['versionable_type']),
        versionableId: _asInt(json['versionable_id']) ?? 0,
        version: _asInt(json['version']) ?? 0,
        userId: _asInt(json['user_id']) ?? 0,
        userName: _asOptStr(json['user_name']),
        ipAddr: _asOptStr(json['ip_addr']),
        createdAt: _parseDate(json['created_at']),
        updatedAt: _parseDate(json['updated_at']),
      );
}

/// Internal staff note attached to a user (`GET /staff_notes.json`).
class StaffNoteEntry {
  const StaffNoteEntry({
    required this.id,
    required this.userId,
    this.userName,
    required this.creatorId,
    this.creatorName,
    this.updaterId,
    required this.body,
    this.isDeleted = false,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final int userId;
  final String? userName;
  final int creatorId;
  final String? creatorName;
  final int? updaterId;
  final String body;
  final bool isDeleted;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  factory StaffNoteEntry.fromJson(Map<String, dynamic> json) => StaffNoteEntry(
    id: _asInt(json['id']) ?? 0,
    userId: _asInt(json['user_id']) ?? 0,
    userName: _asOptStr(json['user_name']),
    creatorId: _asInt(json['creator_id']) ?? 0,
    creatorName: _asOptStr(json['creator_name']),
    updaterId: _asInt(json['updater_id']),
    body: _asStr(json['body']),
    isDeleted: json['is_deleted'] == true,
    createdAt: _parseDate(json['created_at']),
    updatedAt: _parseDate(json['updated_at']),
  );
}

/// Internal staff wiki article (`GET /staff/wikis.json`).
class StaffWikiEntry {
  const StaffWikiEntry({
    required this.id,
    required this.creatorId,
    required this.updaterId,
    this.claimantId,
    required this.title,
    required this.body,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final int creatorId;
  final int updaterId;
  final int? claimantId;
  final String title;
  final String body;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  factory StaffWikiEntry.fromJson(Map<String, dynamic> json) => StaffWikiEntry(
    id: _asInt(json['id']) ?? 0,
    creatorId: _asInt(json['creator_id']) ?? 0,
    updaterId: _asInt(json['updater_id']) ?? 0,
    claimantId: _asInt(json['claimant_id']),
    title: _asStr(json['title']),
    body: _asStr(json['body']),
    createdAt: _parseDate(json['created_at']),
    updatedAt: _parseDate(json['updated_at']),
  );
}

/// Historical version of a staff wiki page (`GET /staff/wiki_versions.json`).
class StaffWikiVersionEntry {
  const StaffWikiVersionEntry({
    required this.id,
    required this.staffWikiId,
    required this.updaterId,
    this.claimantId,
    required this.title,
    required this.body,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final int staffWikiId;
  final int updaterId;
  final int? claimantId;
  final String title;
  final String body;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  factory StaffWikiVersionEntry.fromJson(Map<String, dynamic> json) =>
      StaffWikiVersionEntry(
        id: _asInt(json['id']) ?? 0,
        staffWikiId: _asInt(json['staff_wiki_id']) ?? 0,
        updaterId: _asInt(json['updater_id']) ?? 0,
        claimantId: _asInt(json['claimant_id']),
        title: _asStr(json['title']),
        body: _asStr(json['body']),
        createdAt: _parseDate(json['created_at']),
        updatedAt: _parseDate(json['updated_at']),
      );
}

/// Uploaded internal staff file (`GET /staff/files.json`).
class StaffFileEntry {
  const StaffFileEntry({
    required this.id,
    required this.creatorId,
    this.storageId = '',
    this.md5 = '',
    this.fileExt = '',
    this.fileSize = 0,
    this.originalFilename = '',
    this.title = '',
    this.description,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final int creatorId;
  final String storageId;
  final String md5;
  final String fileExt;
  final int fileSize;
  final String originalFilename;
  final String title;
  final String? description;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  factory StaffFileEntry.fromJson(Map<String, dynamic> json) => StaffFileEntry(
    id: _asInt(json['id']) ?? 0,
    creatorId: _asInt(json['creator_id']) ?? 0,
    storageId: _asStr(json['storage_id']),
    md5: _asStr(json['md5']),
    fileExt: _asStr(json['file_ext']),
    fileSize: _asInt(json['file_size']) ?? 0,
    originalFilename: _asStr(json['original_filename']),
    title: _asStr(json['title']),
    description: _asOptStr(json['description']),
    createdAt: _parseDate(json['created_at']),
    updatedAt: _parseDate(json['updated_at']),
  );
}

/// Polymorphic row from `GET /staff/vote_trends.json` (Tag, Metatag, Uploader,
/// or raw post ID list).
class VoteTrendEntry {
  const VoteTrendEntry({
    required this.kind,
    this.name = '',
    this.postCount = 0,
    this.category,
    this.uploaderId,
    this.uploaderName,
    this.postIds = const [],
    this.raw = const {},
  });

  /// One of `tag`, `uploader`, `metatag`, or `post_ids`.
  final String kind;
  final String name;
  final int postCount;
  final int? category;
  final int? uploaderId;
  final String? uploaderName;
  final List<int> postIds;
  final Map<String, dynamic> raw;

  factory VoteTrendEntry.fromDynamic(dynamic item) {
    if (item is List) {
      final ids = [
        for (final value in item)
          if (_asInt(value) != null) _asInt(value)!,
      ];
      return VoteTrendEntry(kind: 'post_ids', postIds: ids);
    }
    if (item is Map) {
      final map = Map<String, dynamic>.from(item);
      final uploader = map['uploader'] is Map
          ? Map<String, dynamic>.from(map['uploader'] as Map)
          : null;
      final uploaderId = _asInt(map['uploader_id']);
      final category = _asInt(map['category']);
      final kind = uploaderId != null
          ? 'uploader'
          : (category != null ? 'tag' : 'metatag');
      return VoteTrendEntry(
        kind: kind,
        name: _asStr(map['name']),
        postCount: _asInt(map['post_count']) ?? 0,
        category: category,
        uploaderId: uploaderId,
        uploaderName: _asOptStr(uploader?['name']),
        raw: map,
      );
    }
    return const VoteTrendEntry(kind: 'metatag');
  }
}

/// Result of adding posts to a takedown (`add_by_ids` / `add_by_tags`).
class TakedownPostsResult {
  const TakedownPostsResult({
    required this.addedCount,
    this.addedPostIds = const [],
  });

  final int addedCount;
  final List<int> addedPostIds;

  factory TakedownPostsResult.fromJson(Map<String, dynamic> json) =>
      TakedownPostsResult(
        addedCount: _asInt(json['added_count']) ?? 0,
        addedPostIds: [
          if (json['added_post_ids'] is List)
            for (final id in (json['added_post_ids'] as List))
              if (_asInt(id) != null) _asInt(id)!,
        ],
      );
}

/// Avoid-posting (DNP) record (`POST /avoid_postings.json`).
class AvoidPostingEntry {
  const AvoidPostingEntry({
    required this.id,
    required this.creatorId,
    required this.updaterId,
    required this.artistId,
    this.artistName,
    this.staffNotes = '',
    this.details = '',
    this.isActive = true,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final int creatorId;
  final int updaterId;
  final int artistId;
  final String? artistName;
  final String staffNotes;
  final String details;
  final bool isActive;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  factory AvoidPostingEntry.fromJson(Map<String, dynamic> json) =>
      AvoidPostingEntry(
        id: _asInt(json['id']) ?? 0,
        creatorId: _asInt(json['creator_id']) ?? 0,
        updaterId: _asInt(json['updater_id']) ?? 0,
        artistId: _asInt(json['artist_id']) ?? 0,
        artistName: _asOptStr(json['artist_name']),
        staffNotes: _asStr(json['staff_notes']),
        details: _asStr(json['details']),
        isActive: json['is_active'] != false,
        createdAt: _parseDate(json['created_at']),
        updatedAt: _parseDate(json['updated_at']),
      );
}

/// IP ban entry (`GET /ip_bans.json`, `POST /ip_bans.json`).
class IpBanEntry {
  const IpBanEntry({
    required this.id,
    required this.creatorId,
    this.creatorName,
    required this.reason,
    this.ipAddr,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final int creatorId;
  final String? creatorName;
  final String reason;
  final String? ipAddr;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  factory IpBanEntry.fromJson(Map<String, dynamic> json) => IpBanEntry(
    id: _asInt(json['id']) ?? 0,
    creatorId: _asInt(json['creator_id']) ?? 0,
    creatorName: _asOptStr(json['creator_name']),
    reason: _asStr(json['reason']),
    ipAddr: _asOptStr(json['ip_addr']),
    createdAt: _parseDate(json['created_at']),
    updatedAt: _parseDate(json['updated_at']),
  );
}

/// Email domain blacklist entry (`GET /email_blacklists.json`).
class EmailBlacklistEntry {
  const EmailBlacklistEntry({
    required this.id,
    required this.domain,
    required this.creatorId,
    required this.reason,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final String domain;
  final int creatorId;
  final String reason;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  factory EmailBlacklistEntry.fromJson(Map<String, dynamic> json) =>
      EmailBlacklistEntry(
        id: _asInt(json['id']) ?? 0,
        domain: _asStr(json['domain']),
        creatorId: _asInt(json['creator_id']) ?? 0,
        reason: _asStr(json['reason']),
        createdAt: _parseDate(json['created_at']),
        updatedAt: _parseDate(json['updated_at']),
      );
}

/// Search trend blacklist entry (`GET /search_trend_blacklists.json`).
class SearchTrendBlacklistEntry {
  const SearchTrendBlacklistEntry({
    required this.id,
    required this.tag,
    required this.reason,
    required this.creatorId,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final String tag;
  final String reason;
  final int creatorId;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  factory SearchTrendBlacklistEntry.fromJson(Map<String, dynamic> json) =>
      SearchTrendBlacklistEntry(
        id: _asInt(json['id']) ?? 0,
        tag: _asStr(json['tag']),
        reason: _asStr(json['reason']),
        creatorId: _asInt(json['creator_id']) ?? 0,
        createdAt: _parseDate(json['created_at']),
        updatedAt: _parseDate(json['updated_at']),
      );
}

/// Hourly search trend bucket (`GET /search_trend_hourlies.json`).
class SearchTrendHourlyEntry {
  const SearchTrendHourlyEntry({
    required this.tag,
    required this.count,
    this.hour,
    this.processed = false,
  });

  final String tag;
  final int count;
  final DateTime? hour;
  final bool processed;

  factory SearchTrendHourlyEntry.fromJson(Map<String, dynamic> json) =>
      SearchTrendHourlyEntry(
        tag: _asStr(json['tag']),
        count: _asInt(json['count']) ?? 0,
        hour: _parseDate(json['hour']),
        processed: json['processed'] == true,
      );
}

/// Backend exception log entry (`GET /staff/exceptions.json`).
class ExceptionLogEntry {
  const ExceptionLogEntry({
    required this.id,
    required this.className,
    this.version = '',
    this.extraParams = const {},
    this.message = '',
    this.trace = '',
    this.code = '',
    this.userId,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final String className;
  final String version;
  final Map<String, dynamic> extraParams;
  final String message;
  final String trace;
  final String code;
  final int? userId;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  factory ExceptionLogEntry.fromJson(Map<String, dynamic> json) =>
      ExceptionLogEntry(
        id: _asInt(json['id']) ?? 0,
        className: _asStr(json['class_name']),
        version: _asStr(json['version']),
        extraParams: json['extra_params'] is Map
            ? Map<String, dynamic>.from(json['extra_params'] as Map)
            : const {},
        message: _asStr(json['message']),
        trace: _asStr(json['trace']),
        code: _asStr(json['code']),
        userId: _asInt(json['user_id']),
        createdAt: _parseDate(json['created_at']),
        updatedAt: _parseDate(json['updated_at']),
      );
}

/// Staff IP address lookup result (`GET /staff/ip_addrs.json`).
class StaffIpAddrResult {
  const StaffIpAddrResult({
    this.ipAddrs = const [],
    this.sums = const {},
    this.lastLogin,
    this.raw = const {},
  });

  final List<String> ipAddrs;
  final Map<String, Map<String, int>> sums;
  final dynamic lastLogin;
  final Map<String, dynamic> raw;

  factory StaffIpAddrResult.fromJson(Map<String, dynamic> json) {
    final rawSums = json['sums'] is Map
        ? Map<String, dynamic>.from(json['sums'] as Map)
        : json;
    final parsedSums = <String, Map<String, int>>{};
    for (final entry in rawSums.entries) {
      if (entry.value is Map) {
        final inner = <String, int>{};
        for (final sub in (entry.value as Map).entries) {
          final count = _asInt(sub.value);
          if (count != null) inner['${sub.key}'] = count;
        }
        if (inner.isNotEmpty) parsedSums[entry.key] = inner;
      }
    }
    final ips = <String>[
      if (json['ip_addrs'] is List)
        for (final ip in (json['ip_addrs'] as List))
          if ('$ip'.trim().isNotEmpty) '$ip'.trim(),
    ];
    return StaffIpAddrResult(
      ipAddrs: ips,
      sums: parsedSums,
      lastLogin: json['last_login'],
      raw: json,
    );
  }
}

/// Alt cluster entry from `GET /staff/users/alt_list.json`.
class AltListGroup {
  const AltListGroup({required this.userIds});

  final List<int> userIds;

  factory AltListGroup.fromDynamic(dynamic raw) {
    if (raw is List) {
      return AltListGroup(
        userIds: [
          for (final item in raw)
            if (_asInt(item) != null) _asInt(item)!,
        ],
      );
    }
    final single = _asInt(raw);
    return AltListGroup(userIds: single != null ? [single] : const []);
  }
}

// ---------------------------------------------------------------------------
// API Client
// ---------------------------------------------------------------------------

/// Complete typed e621/e926 Staff Moderation API wrapper covering Janitor,
/// Approver, Moderator, BD Staff, and Admin endpoints.
///
/// Delegates every call through [E621ApiClient] to share rate limiting,
/// User-Agent compliance, authentication, retries, and structured error parsing.
class StaffModerationApi {
  const StaffModerationApi(this.client);

  final E621ApiClient client;

  // =========================================================================
  // JANITOR / APPROVER — Post Replacements
  // =========================================================================

  /// Lists post replacements (`GET /post_replacements.json`).
  Future<List<PostReplacementItem>> fetchPostReplacements({
    required SiteAccount account,
    String? status,
    int? postId,
    String? creatorName,
    int? creatorId,
    String? approverName,
    String? md5,
    String? fileExt,
    String? reason,
    bool? penalized,
    String? source,
    String? fileName,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/post_replacements.json',
      queryParameters: {
        'page': page,
        'limit': limit,
        if (status != null && status.trim().isNotEmpty)
          'search[status]': status.trim(),
        if (postId != null && postId > 0) 'search[post_id]': '$postId',
        if (creatorName != null && creatorName.trim().isNotEmpty)
          'search[creator_name]': creatorName.trim(),
        if (creatorId != null && creatorId > 0) 'search[creator_id]': creatorId,
        if (approverName != null && approverName.trim().isNotEmpty)
          'search[approver_name]': approverName.trim(),
        if (md5 != null && md5.trim().isNotEmpty) 'search[md5]': md5.trim(),
        if (fileExt != null && fileExt.trim().isNotEmpty)
          'search[file_ext]': fileExt.trim(),
        if (reason != null && reason.trim().isNotEmpty)
          'search[reason]': reason.trim(),
        if (penalized != null) 'search[penalized]': penalized ? 'true' : 'false',
        if (source != null && source.trim().isNotEmpty)
          'search[source]': source.trim(),
        if (fileName != null && fileName.trim().isNotEmpty)
          'search[file_name]': fileName.trim(),
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, PostReplacementItem.fromJson);
  }

  /// Approves a pending post replacement (`PUT /post_replacements/{id}/approve.json`).
  Future<void> approveReplacement({
    required SiteAccount account,
    required int replacementId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PUT',
      path: '/post_replacements/$replacementId/approve.json',
      authErrorMessage: 'Sign in with Approver permissions to approve replacements.',
      cancelToken: cancelToken,
    );
  }

  /// Rejects a pending post replacement (`PUT /post_replacements/{id}/reject.json`).
  Future<void> rejectReplacement({
    required SiteAccount account,
    required int replacementId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PUT',
      path: '/post_replacements/$replacementId/reject.json',
      authErrorMessage: 'Sign in with Approver permissions to reject replacements.',
      cancelToken: cancelToken,
    );
  }

  /// Promotes a replacement into a new post (`POST /post_replacements/{id}/promote.json`).
  Future<Map<String, dynamic>?> promoteReplacement({
    required SiteAccount account,
    required int replacementId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/post_replacements/$replacementId/promote.json',
      authErrorMessage: 'Sign in with Approver permissions to promote replacements.',
      cancelToken: cancelToken,
    );
    if (data is Map) return Map<String, dynamic>.from(data);
    return null;
  }

  /// Toggles uploader karma penalty on a replacement
  /// (`PUT /post_replacements/{id}/toggle_penalize.json`).
  Future<void> toggleReplacementPenalty({
    required SiteAccount account,
    required int replacementId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PUT',
      path: '/post_replacements/$replacementId/toggle_penalize.json',
      authErrorMessage:
          'Sign in with Approver permissions to toggle replacement penalties.',
      cancelToken: cancelToken,
    );
  }

  /// Transfers a replacement onto [newPostId]
  /// (`PUT /post_replacements/{id}/transfer.json`).
  Future<void> transferReplacement({
    required SiteAccount account,
    required int replacementId,
    required int newPostId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PUT',
      path: '/post_replacements/$replacementId/transfer.json',
      formData: {'new_post_id': '$newPostId'},
      authErrorMessage: 'Sign in with Approver permissions to transfer replacements.',
      cancelToken: cancelToken,
    );
  }

  /// Permanently deletes a replacement (Admin+, `DELETE /post_replacements/{id}.json`).
  Future<void> deleteReplacement({
    required SiteAccount account,
    required int replacementId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/post_replacements/$replacementId.json',
      authErrorMessage: 'Sign in as Admin to delete replacements.',
      cancelToken: cancelToken,
    );
  }

  // =========================================================================
  // JANITOR / APPROVER — Flags & Appeals
  // =========================================================================

  /// Unflags a post (`DELETE /posts/{id}/flag.json`).
  Future<Map<String, dynamic>?> unflagPost({
    required SiteAccount account,
    required int postId,
    String? approval,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/posts/$postId/flag.json',
      formData: approval != null && approval.trim().isNotEmpty
          ? {'approval': approval.trim()}
          : null,
      authErrorMessage: 'Sign in with Approver permissions to unflag posts.',
      cancelToken: cancelToken,
    );
    if (data is Map) return Map<String, dynamic>.from(data);
    return null;
  }

  /// Clears a post flag's note (`POST /post_flags/{id}/clear_note.json`).
  Future<Map<String, dynamic>?> clearFlagNote({
    required SiteAccount account,
    required int flagId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/post_flags/$flagId/clear_note.json',
      authErrorMessage: 'Sign in as Janitor+ to clear flag notes.',
      cancelToken: cancelToken,
    );
    if (data is Map) return Map<String, dynamic>.from(data);
    return null;
  }

  /// Lists appeals (`GET /appeals.json`).
  Future<List<PostAppealItem>> fetchAppeals({
    required SiteAccount account,
    String? status,
    String? qtype,
    int? creatorId,
    String? creatorName,
    int? claimantId,
    String? claimantName,
    int? accusedId,
    String? accusedName,
    String? order,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/appeals.json',
      requireAuth: true,
      authErrorMessage: 'Sign in to view appeals.',
      queryParameters: {
        'page': page,
        'limit': limit,
        if (order != null && order.trim().isNotEmpty)
          'search[order]': order.trim(),
        if (status != null && status.trim().isNotEmpty)
          'search[status]': status.trim(),
        if (qtype != null && qtype.trim().isNotEmpty)
          'search[qtype]': qtype.trim(),
        if (creatorId != null && creatorId > 0) 'search[creator_id]': creatorId,
        if (creatorName != null && creatorName.trim().isNotEmpty)
          'search[creator_name]': creatorName.trim(),
        if (claimantId != null && claimantId > 0)
          'search[claimant_id]': claimantId,
        if (claimantName != null && claimantName.trim().isNotEmpty)
          'search[claimant_name]': claimantName.trim(),
        if (accusedId != null && accusedId > 0) 'search[accused_id]': accusedId,
        if (accusedName != null && accusedName.trim().isNotEmpty)
          'search[accused_name]': accusedName.trim(),
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, PostAppealItem.fromJson);
  }

  /// Fetches a single appeal (`GET /appeals/{id}.json`).
  Future<PostAppealItem> fetchAppealById({
    required SiteAccount account,
    required int appealId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/appeals/$appealId.json',
      requireAuth: true,
      authErrorMessage: 'Sign in to view appeal details.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return PostAppealItem.fromJson(Map<String, dynamic>.from(data));
    }
    throw ApiException('Appeal #$appealId was not found.', statusCode: 404);
  }

  /// Claims an appeal (`POST /appeals/{id}/claim.json`).
  Future<PostAppealItem?> claimAppeal({
    required SiteAccount account,
    required int appealId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/appeals/$appealId/claim.json',
      authErrorMessage: 'Sign in as Janitor+ to claim appeals.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return PostAppealItem.fromJson(Map<String, dynamic>.from(data));
    }
    return null;
  }

  /// Unclaims an appeal (`POST /appeals/{id}/unclaim.json`).
  Future<PostAppealItem?> unclaimAppeal({
    required SiteAccount account,
    required int appealId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/appeals/$appealId/unclaim.json',
      authErrorMessage: 'Sign in as Janitor+ to unclaim appeals.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return PostAppealItem.fromJson(Map<String, dynamic>.from(data));
    }
    return null;
  }

  /// Resolves or updates an appeal (`PATCH /appeals/{id}.json`).
  Future<void> updateAppeal({
    required SiteAccount account,
    required int appealId,
    String? status,
    String? response,
    bool? sendUpdateDmail,
    CancelToken? cancelToken,
  }) async {
    final form = <String, dynamic>{
      if (status != null && status.trim().isNotEmpty)
        'appeal[status]': status.trim(),
      if (response != null) 'appeal[response]': response.trim(),
      if (sendUpdateDmail != null)
        'appeal[send_update_dmail]': sendUpdateDmail ? 'true' : 'false',
    };
    await client.mutateEndpointJson(
      account: account,
      method: 'PATCH',
      path: '/appeals/$appealId.json',
      formData: form,
      authErrorMessage: 'Sign in as Janitor+ to update appeals.',
      cancelToken: cancelToken,
    );
  }

  // =========================================================================
  // JANITOR / APPROVER — Disapprovals
  // =========================================================================

  /// Fetches post disapprovals (`GET /staff/post/disapprovals.json`).
  Future<List<PostDisapprovalEntry>> fetchDisapprovals({
    required SiteAccount account,
    int? postId,
    int? creatorId,
    String? creatorName,
    String? reason,
    String? message,
    String? postTagsMatch,
    bool? hasMessage,
    String? order,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/staff/post/disapprovals.json',
      requireAuth: true,
      authErrorMessage:
          'Sign in with Approver permissions to view post disapprovals.',
      queryParameters: {
        'page': page,
        'limit': limit,
        if (order != null && order.trim().isNotEmpty)
          'search[order]': order.trim(),
        if (postId != null && postId > 0) 'search[post_id]': postId,
        if (creatorId != null && creatorId > 0) 'search[creator_id]': creatorId,
        if (creatorName != null && creatorName.trim().isNotEmpty)
          'search[creator_name]': creatorName.trim(),
        if (reason != null && reason.trim().isNotEmpty)
          'search[reason]': reason.trim(),
        if (message != null && message.trim().isNotEmpty)
          'search[message]': message.trim(),
        if (postTagsMatch != null && postTagsMatch.trim().isNotEmpty)
          'search[post_tags_match]': postTagsMatch.trim(),
        if (hasMessage != null)
          'search[has_message]': hasMessage ? 'true' : 'false',
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, PostDisapprovalEntry.fromJson);
  }

  // =========================================================================
  // JANITOR / APPROVER — Advanced Post Staff Actions
  // =========================================================================

  /// Moves a post's favorites to its parent (`POST /staff/post/posts/{id}/move_favorites.json`).
  Future<void> movePostFavorites({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/staff/post/posts/$postId/move_favorites.json',
      formData: const {'commit': 'Submit'},
      authErrorMessage:
          'Sign in with Approver permissions to move post favorites.',
      followRedirects: false,
      acceptRedirectAsSuccess: true,
      cancelToken: cancelToken,
    );
  }

  /// Regenerates thumbnails for [postId] (`POST /staff/post/posts/{id}/regenerate_thumbnails.json`).
  Future<void> regeneratePostThumbnails({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/staff/post/posts/$postId/regenerate_thumbnails.json',
      authErrorMessage: 'Sign in as Janitor+ to regenerate thumbnails.',
      cancelToken: cancelToken,
    );
  }

  /// Regenerates transcoded videos for [postId] (`POST /staff/post/posts/{id}/regenerate_videos.json`).
  Future<void> regeneratePostVideos({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/staff/post/posts/$postId/regenerate_videos.json',
      authErrorMessage: 'Sign in as Janitor+ to regenerate videos.',
      cancelToken: cancelToken,
    );
  }

  /// Triggers an AI check on [postId] (`GET /staff/post/posts/{id}/ai_check.json`).
  Future<void> aiCheckPost({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'GET',
      path: '/staff/post/posts/$postId/ai_check.json',
      authErrorMessage: 'Sign in as Janitor+ to run AI checks.',
      followRedirects: false,
      acceptRedirectAsSuccess: true,
      cancelToken: cancelToken,
    );
  }

  /// Lists previous uploaders of [postId] (`GET /staff/post/posts/{id}/previous_owners.json`).
  Future<List<PostPreviousOwner>> fetchPostPreviousOwners({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/staff/post/posts/$postId/previous_owners.json',
      requireAuth: true,
      authErrorMessage:
          'Sign in with Approver permissions to view previous owners.',
      cancelToken: cancelToken,
    );
    return _parseList(data, PostPreviousOwner.fromJson);
  }

  /// Reassigns ownership of [postId] (`POST /staff/post/posts/{id}/reowner`).
  Future<void> reownerPost({
    required SiteAccount account,
    required int postId,
    required String newOwner,
    bool reownerVersions = false,
    bool postEvents = false,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/staff/post/posts/$postId/reowner',
      formData: {
        'reowner[new_owner]': newOwner.trim(),
        'reowner[reowner_versions]': reownerVersions ? 'true' : 'false',
        'reowner[post_events]': postEvents ? 'true' : 'false',
      },
      authErrorMessage: 'Sign in as Janitor+ Approver to reown posts.',
      cancelToken: cancelToken,
    );
  }

  /// Bulk reowns posts (`POST /staff/reowner.json`).
  Future<void> bulkReowner({
    required SiteAccount account,
    required String newOwner,
    bool reownerVersions = false,
    bool postEvents = false,
    String? searchQuery,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/staff/reowner.json',
      formData: {
        'reowner[new_owner]': newOwner.trim(),
        'reowner[reowner_versions]': reownerVersions ? 'true' : 'false',
        'reowner[post_events]': postEvents ? 'true' : 'false',
        if (searchQuery != null && searchQuery.trim().isNotEmpty)
          'reowner[search]': searchQuery.trim(),
      },
      authErrorMessage: 'Sign in as Staff+ to bulk reown posts.',
      followRedirects: false,
      acceptRedirectAsSuccess: true,
      cancelToken: cancelToken,
    );
  }

  /// Runs stuck DNP cleanup for a tag query (`POST /staff/stuck_dnp.json`).
  Future<void> stuckDnp({
    required SiteAccount account,
    required String query,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/staff/stuck_dnp.json',
      formData: {'stuck_dnp[query]': query.trim()},
      authErrorMessage: 'Sign in as Staff+ to run stuck DNP cleanup.',
      followRedirects: false,
      acceptRedirectAsSuccess: true,
      cancelToken: cancelToken,
    );
  }

  /// Permanently expunges [postId] (Admin+ & Approver,
  /// `POST /staff/post/posts/{id}/expunge.json`).
  Future<void> expungePost({
    required SiteAccount account,
    required int postId,
    String? reason,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/staff/post/posts/$postId/expunge.json',
      formData: (reason != null && reason.trim().isNotEmpty)
          ? {'reason': reason.trim()}
          : null,
      authErrorMessage: 'Sign in as Admin to expunge posts.',
      cancelToken: cancelToken,
    );
  }

  /// Refreshes IQDB index for [postId] (Admin+, `GET /posts/{id}/update_iqdb.json`).
  Future<void> updatePostIqdb({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async {
    await client.getEndpointJson(
      account: account,
      path: '/posts/$postId/update_iqdb.json',
      requireAuth: true,
      authErrorMessage: 'Sign in as Admin to update IQDB.',
      cancelToken: cancelToken,
    );
  }

  /// Deletes [postId] with optional DMail notification and parent transfers
  /// (`POST /staff/post/posts/{id}/delete.json`).
  Future<void> deletePostWithDmail({
    required SiteAccount account,
    required int postId,
    required String reason,
    bool moveFavorites = false,
    bool copySources = false,
    bool copyTags = false,
    String? dmail,
    String? dmailTitle,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/staff/post/posts/$postId/delete.json',
      formData: {
        'reason': reason.trim(),
        'move_favorites': moveFavorites ? 'true' : 'false',
        'copy_sources': copySources ? 'true' : 'false',
        'copy_tags': copyTags ? 'true' : 'false',
        if (dmail != null && dmail.trim().isNotEmpty) 'dmail': dmail.trim(),
        if (dmailTitle != null && dmailTitle.trim().isNotEmpty)
          'dmail_title': dmailTitle.trim(),
        'commit': 'Delete',
      },
      authErrorMessage: 'Sign in with Approver permissions to delete posts.',
      cancelToken: cancelToken,
    );
  }

  // =========================================================================
  // MODERATOR / BD STAFF — Tickets
  // =========================================================================

  /// Claims a ticket (`POST /tickets/{id}/claim.json`).
  Future<TicketItem?> claimTicket({
    required SiteAccount account,
    required int ticketId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/tickets/$ticketId/claim.json',
      authErrorMessage: 'Sign in as Moderator+ to claim tickets.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return TicketItem.fromJson(Map<String, dynamic>.from(data));
    }
    return null;
  }

  /// Unclaims a ticket (`POST /tickets/{id}/unclaim.json`).
  Future<TicketItem?> unclaimTicket({
    required SiteAccount account,
    required int ticketId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/tickets/$ticketId/unclaim.json',
      authErrorMessage: 'Sign in as Moderator+ to unclaim tickets.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return TicketItem.fromJson(Map<String, dynamic>.from(data));
    }
    return null;
  }

  /// Updates / resolves a ticket (`PATCH /tickets/{id}.json`).
  Future<void> updateTicket({
    required SiteAccount account,
    required int ticketId,
    required String response,
    String? status,
    String? recordType,
    bool? sendUpdateDmail,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PATCH',
      path: '/tickets/$ticketId.json',
      formData: {
        'ticket[response]': response.trim(),
        if (status != null && status.trim().isNotEmpty)
          'ticket[status]': status.trim(),
        if (recordType != null && recordType.trim().isNotEmpty)
          'ticket[record_type]': recordType.trim(),
        if (sendUpdateDmail != null)
          'ticket[send_update_dmail]': sendUpdateDmail ? 'true' : 'false',
      },
      authErrorMessage: 'Sign in as Moderator+ to update tickets.',
      cancelToken: cancelToken,
    );
  }

  // =========================================================================
  // MODERATOR / BD STAFF — User Feedbacks
  // =========================================================================

  /// Creates user feedback (`POST /user_feedbacks.json`).
  Future<UserFeedbackItem> createUserFeedback({
    required SiteAccount account,
    int? userId,
    String? userName,
    required String category,
    required String body,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/user_feedbacks.json',
      formData: {
        if (userId != null && userId > 0) 'user_feedback[user_id]': '$userId',
        if (userName != null && userName.trim().isNotEmpty)
          'user_feedback[user_name]': userName.trim(),
        'user_feedback[category]': category.trim(),
        'user_feedback[body]': body.trim(),
      },
      authErrorMessage: 'Sign in as Moderator+ to create user feedback.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return UserFeedbackItem.fromJson(Map<String, dynamic>.from(data));
    }
    return UserFeedbackItem(
      id: 0,
      userId: userId ?? 0,
      creatorId: 0,
      category: category.trim(),
      body: body.trim(),
    );
  }

  /// Updates user feedback (`PATCH /user_feedbacks/{id}.json`).
  Future<void> updateUserFeedback({
    required SiteAccount account,
    required int feedbackId,
    String? category,
    String? body,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PATCH',
      path: '/user_feedbacks/$feedbackId.json',
      formData: {
        if (category != null && category.trim().isNotEmpty)
          'user_feedback[category]': category.trim(),
        if (body != null) 'user_feedback[body]': body.trim(),
      },
      authErrorMessage: 'Sign in as Moderator+ to update user feedback.',
      cancelToken: cancelToken,
    );
  }

  /// Soft-deletes user feedback (`PUT /user_feedbacks/{id}/delete.json`).
  Future<void> deleteUserFeedback({
    required SiteAccount account,
    required int feedbackId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PUT',
      path: '/user_feedbacks/$feedbackId/delete.json',
      authErrorMessage: 'Sign in as Moderator+ to delete user feedback.',
      cancelToken: cancelToken,
    );
  }

  /// Restores soft-deleted user feedback (`PUT /user_feedbacks/{id}/undelete.json`).
  Future<void> undeleteUserFeedback({
    required SiteAccount account,
    required int feedbackId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PUT',
      path: '/user_feedbacks/$feedbackId/undelete.json',
      authErrorMessage: 'Sign in as Moderator+ to undelete user feedback.',
      cancelToken: cancelToken,
    );
  }

  /// Permanently destroys user feedback (`DELETE /user_feedbacks/{id}.json`).
  Future<void> destroyUserFeedback({
    required SiteAccount account,
    required int feedbackId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/user_feedbacks/$feedbackId.json',
      authErrorMessage: 'Sign in as Moderator+ to destroy user feedback.',
      cancelToken: cancelToken,
    );
  }

  // =========================================================================
  // MODERATOR / BD STAFF — User Alts & Cleanups
  // =========================================================================

  /// Lists suspected alt accounts for [userId] (`GET /staff/user_alts.json`).
  Future<List<UserAltEntry>> fetchUserAlts({
    required SiteAccount account,
    required int userId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/staff/user_alts.json',
      requireAuth: true,
      authErrorMessage: 'Sign in as Moderator+ to inspect user alts.',
      queryParameters: {'user_id': userId},
      cancelToken: cancelToken,
    );
    return _parseList(data, UserAltEntry.fromJson);
  }

  /// Clears a user's avatar (`POST /staff/user_cleanups/{id}/clear_avatar.json`).
  Future<void> clearUserAvatar({
    required SiteAccount account,
    required int userId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/staff/user_cleanups/$userId/clear_avatar.json',
      authErrorMessage: 'Sign in as Moderator+ to clear user avatars.',
      followRedirects: false,
      acceptRedirectAsSuccess: true,
      cancelToken: cancelToken,
    );
  }

  /// Clears a user's profile (`POST /staff/user_cleanups/{id}/clear_profile.json`).
  Future<void> clearUserProfile({
    required SiteAccount account,
    required int userId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/staff/user_cleanups/$userId/clear_profile.json',
      authErrorMessage: 'Sign in as Moderator+ to clear user profiles.',
      followRedirects: false,
      acceptRedirectAsSuccess: true,
      cancelToken: cancelToken,
    );
  }

  /// Hides all comments by [userId] (`POST /staff/user_cleanups/{id}/hide_comments.json`).
  Future<void> hideUserComments({
    required SiteAccount account,
    required int userId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/staff/user_cleanups/$userId/hide_comments.json',
      authErrorMessage: 'Sign in as Moderator+ to hide user comments.',
      followRedirects: false,
      acceptRedirectAsSuccess: true,
      cancelToken: cancelToken,
    );
  }

  /// Hides all forum posts by [userId]
  /// (`POST /staff/user_cleanups/{id}/hide_forum_posts.json`).
  Future<void> hideUserForumPosts({
    required SiteAccount account,
    required int userId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/staff/user_cleanups/$userId/hide_forum_posts.json',
      authErrorMessage: 'Sign in as Moderator+ to hide user forum posts.',
      followRedirects: false,
      acceptRedirectAsSuccess: true,
      cancelToken: cancelToken,
    );
  }

  /// Hides all blips by [userId] (`POST /staff/user_cleanups/{id}/hide_blips.json`).
  Future<void> hideUserBlips({
    required SiteAccount account,
    required int userId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/staff/user_cleanups/$userId/hide_blips.json',
      authErrorMessage: 'Sign in as Moderator+ to hide user blips.',
      followRedirects: false,
      acceptRedirectAsSuccess: true,
      cancelToken: cancelToken,
    );
  }

  /// Fixes cached user counters (`GET /users/{idOrName}/fix_counts.json`).
  Future<void> fixUserCounts({
    required SiteAccount account,
    required String idOrName,
    CancelToken? cancelToken,
  }) async {
    final encoded = Uri.encodeComponent(idOrName.trim());
    await client.mutateEndpointJson(
      account: account,
      method: 'GET',
      path: '/users/$encoded/fix_counts.json',
      authErrorMessage: 'Sign in as Janitor+ to fix user counts.',
      followRedirects: false,
      acceptRedirectAsSuccess: true,
      cancelToken: cancelToken,
    );
  }

  /// Re-enables uploads for a user (`GET /users/{idOrName}/toggle_uploads`).
  Future<void> toggleUserUploads({
    required SiteAccount account,
    required String idOrName,
    CancelToken? cancelToken,
  }) async {
    final encoded = Uri.encodeComponent(idOrName.trim());
    await client.mutateEndpointJson(
      account: account,
      method: 'GET',
      path: '/users/$encoded/toggle_uploads',
      authErrorMessage: 'Sign in as Janitor+ to toggle user uploads.',
      followRedirects: false,
      acceptRedirectAsSuccess: true,
      cancelToken: cancelToken,
    );
  }

  /// Disables uploads with a staff note (`POST /users/{idOrName}/disable_uploads`).
  Future<void> disableUserUploads({
    required SiteAccount account,
    required String idOrName,
    required String staffNoteBody,
    CancelToken? cancelToken,
  }) async {
    final encoded = Uri.encodeComponent(idOrName.trim());
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/users/$encoded/disable_uploads',
      formData: {'staff_note[body]': staffNoteBody.trim()},
      authErrorMessage: 'Sign in as Janitor+ to disable user uploads.',
      followRedirects: false,
      acceptRedirectAsSuccess: true,
      cancelToken: cancelToken,
    );
  }

  /// Toggles upload karma-free privilege (`GET /users/{idOrName}/toggle_karma_free`).
  Future<void> toggleUserKarmaFree({
    required SiteAccount account,
    required String idOrName,
    CancelToken? cancelToken,
  }) async {
    final encoded = Uri.encodeComponent(idOrName.trim());
    await client.mutateEndpointJson(
      account: account,
      method: 'GET',
      path: '/users/$encoded/toggle_karma_free',
      authErrorMessage: 'Sign in as Janitor+ to toggle karma-free uploads.',
      followRedirects: false,
      acceptRedirectAsSuccess: true,
      cancelToken: cancelToken,
    );
  }

  /// Disables karma-free uploads with a staff note
  /// (`POST /users/{idOrName}/disable_karma_free`).
  Future<void> disableUserKarmaFree({
    required SiteAccount account,
    required String idOrName,
    required String staffNoteBody,
    CancelToken? cancelToken,
  }) async {
    final encoded = Uri.encodeComponent(idOrName.trim());
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/users/$encoded/disable_karma_free',
      formData: {'staff_note[body]': staffNoteBody.trim()},
      authErrorMessage: 'Sign in as Janitor+ to disable karma-free uploads.',
      followRedirects: false,
      acceptRedirectAsSuccess: true,
      cancelToken: cancelToken,
    );
  }

  /// Reverts recent tag edits by [userId] (`POST /user_reverts`).
  Future<void> revertUserEdits({
    required SiteAccount account,
    required int userId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/user_reverts',
      formData: {'user_id': '$userId'},
      authErrorMessage: 'Sign in as Moderator+ to revert user edits.',
      followRedirects: false,
      acceptRedirectAsSuccess: true,
      cancelToken: cancelToken,
    );
  }

  /// Flushes all favorites for a user (Admin+, `POST /users/{idOrName}/flush_favorites.json`).
  Future<void> flushUserFavorites({
    required SiteAccount account,
    required String idOrName,
    CancelToken? cancelToken,
  }) async {
    final encoded = Uri.encodeComponent(idOrName.trim());
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/users/$encoded/flush_favorites.json',
      authErrorMessage: 'Sign in as Admin to flush user favorites.',
      followRedirects: false,
      acceptRedirectAsSuccess: true,
      cancelToken: cancelToken,
    );
  }

  // =========================================================================
  // MODERATOR / BD STAFF — Discussion Moderation & Votes
  // =========================================================================

  /// Unhides a comment (`POST /comments/{id}/unhide.json`).
  Future<CommentItem?> unhideComment({
    required SiteAccount account,
    required int commentId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/comments/$commentId/unhide.json',
      authErrorMessage: 'Sign in as Moderator+ to unhide comments.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return CommentItem.fromJson(Map<String, dynamic>.from(data));
    }
    return null;
  }

  /// Marks a comment with a warning/record/ban/unmark (`POST /comments/{id}/warning.json`).
  Future<void> warnComment({
    required SiteAccount account,
    required int commentId,
    required String recordType,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/comments/$commentId/warning.json',
      formData: {'record_type': recordType.trim()},
      authErrorMessage: 'Sign in as Moderator+ to mark comments.',
      cancelToken: cancelToken,
    );
  }

  /// Permanently destroys a comment (Admin+, `DELETE /comments/{id}.json`).
  Future<void> destroyComment({
    required SiteAccount account,
    required int commentId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/comments/$commentId.json',
      authErrorMessage: 'Sign in as Admin to destroy comments.',
      cancelToken: cancelToken,
    );
  }

  /// Lists comment votes (`GET /comment_votes.json`).
  Future<List<CommentVoteEntry>> fetchCommentVotes({
    required SiteAccount account,
    int? commentId,
    int? userId,
    String? userName,
    String? commentCreatorName,
    String? userIpAddr,
    int? score,
    int? timeframe,
    bool? duplicatesOnly,
    String? order,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/comment_votes.json',
      requireAuth: true,
      authErrorMessage: 'Sign in as Moderator+ to inspect comment votes.',
      queryParameters: {
        'page': page,
        'limit': limit,
        if (order != null && order.trim().isNotEmpty)
          'search[order]': order.trim(),
        if (commentId != null && commentId > 0) 'search[comment_id]': commentId,
        if (userId != null && userId > 0) 'search[user_id]': userId,
        if (userName != null && userName.trim().isNotEmpty)
          'search[user_name]': userName.trim(),
        if (commentCreatorName != null && commentCreatorName.trim().isNotEmpty)
          'search[comment_creator_name]': commentCreatorName.trim(),
        if (userIpAddr != null && userIpAddr.trim().isNotEmpty)
          'search[user_ip_addr]': userIpAddr.trim(),
        'search[score]': ?score,
        'search[timeframe]': ?timeframe,
        if (duplicatesOnly != null)
          'search[duplicates_only]': duplicatesOnly ? 'true' : 'false',
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, CommentVoteEntry.fromJson);
  }

  /// Locks comment votes (`POST /comment_votes/lock.json`).
  Future<void> lockCommentVotes({
    required SiteAccount account,
    required List<int> ids,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/comment_votes/lock.json',
      queryParameters: {'ids': ids.join(',')},
      authErrorMessage: 'Sign in as Moderator+ to lock comment votes.',
      cancelToken: cancelToken,
    );
  }

  /// Deletes comment votes (Admin+, `POST /comment_votes/delete.json`).
  Future<void> deleteCommentVotes({
    required SiteAccount account,
    required List<int> ids,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/comment_votes/delete.json',
      queryParameters: {'ids': ids.join(',')},
      authErrorMessage: 'Sign in as Admin to delete comment votes.',
      cancelToken: cancelToken,
    );
  }

  /// Undeletes a soft-deleted blip (`POST /blips/{id}/undelete.json`).
  Future<void> undeleteBlip({
    required SiteAccount account,
    required int blipId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/blips/$blipId/undelete.json',
      authErrorMessage: 'Sign in as Moderator+ to undelete blips.',
      followRedirects: false,
      acceptRedirectAsSuccess: true,
      cancelToken: cancelToken,
    );
  }

  /// Marks a blip with a warning/record/ban/unmark (`POST /blips/{id}/warning.json`).
  Future<void> warnBlip({
    required SiteAccount account,
    required int blipId,
    required String recordType,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/blips/$blipId/warning.json',
      formData: {'record_type': recordType.trim()},
      authErrorMessage: 'Sign in as Moderator+ to mark blips.',
      cancelToken: cancelToken,
    );
  }

  /// Permanently destroys a blip (Admin+, `DELETE /blips/{id}.json`).
  Future<void> destroyBlip({
    required SiteAccount account,
    required int blipId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/blips/$blipId.json',
      authErrorMessage: 'Sign in as Admin to destroy blips.',
      cancelToken: cancelToken,
    );
  }

  /// Unhides a forum topic (`POST /forum_topics/{id}/unhide.json`).
  Future<ForumTopic?> unhideForumTopic({
    required SiteAccount account,
    required int topicId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/forum_topics/$topicId/unhide.json',
      authErrorMessage: 'Sign in as Moderator+ to unhide forum topics.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return ForumTopic.fromJson(Map<String, dynamic>.from(data));
    }
    return null;
  }

  /// Permanently deletes a forum topic (Admin+, `DELETE /forum_topics/{id}.json`).
  Future<void> destroyForumTopic({
    required SiteAccount account,
    required int topicId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/forum_topics/$topicId.json',
      authErrorMessage: 'Sign in as Admin to destroy forum topics.',
      cancelToken: cancelToken,
    );
  }

  /// Unhides a forum post (`POST /forum_posts/{id}/unhide.json`).
  Future<ForumPost?> unhideForumPost({
    required SiteAccount account,
    required int forumPostId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/forum_posts/$forumPostId/unhide.json',
      authErrorMessage: 'Sign in as Moderator+ to unhide forum posts.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return ForumPost.fromJson(Map<String, dynamic>.from(data));
    }
    return null;
  }

  /// Marks a forum post with a warning/record/ban/unmark
  /// (`POST /forum_posts/{id}/warning.json`).
  Future<void> warnForumPost({
    required SiteAccount account,
    required int forumPostId,
    required String recordType,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/forum_posts/$forumPostId/warning.json',
      formData: {'record_type': recordType.trim()},
      authErrorMessage: 'Sign in as Moderator+ to mark forum posts.',
      cancelToken: cancelToken,
    );
  }

  /// Permanently deletes a forum post (Admin+, `DELETE /forum_posts/{id}.json`).
  Future<void> destroyForumPost({
    required SiteAccount account,
    required int forumPostId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/forum_posts/$forumPostId.json',
      authErrorMessage: 'Sign in as Admin to destroy forum posts.',
      cancelToken: cancelToken,
    );
  }

  /// Lists post votes (`GET /post_votes.json`).
  Future<List<PostVoteEntry>> fetchPostVotes({
    required SiteAccount account,
    int? postId,
    int? userId,
    String? userName,
    String? postCreatorName,
    String? userIpAddr,
    int? score,
    int? timeframe,
    bool? duplicatesOnly,
    String? order,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/post_votes.json',
      requireAuth: true,
      authErrorMessage: 'Sign in as Moderator+ to inspect post votes.',
      queryParameters: {
        'page': page,
        'limit': limit,
        if (order != null && order.trim().isNotEmpty)
          'search[order]': order.trim(),
        if (postId != null && postId > 0) 'search[post_id]': postId,
        if (userId != null && userId > 0) 'search[user_id]': userId,
        if (userName != null && userName.trim().isNotEmpty)
          'search[user_name]': userName.trim(),
        if (postCreatorName != null && postCreatorName.trim().isNotEmpty)
          'search[post_creator_name]': postCreatorName.trim(),
        if (userIpAddr != null && userIpAddr.trim().isNotEmpty)
          'search[user_ip_addr]': userIpAddr.trim(),
        'search[score]': ?score,
        'search[timeframe]': ?timeframe,
        if (duplicatesOnly != null)
          'search[duplicates_only]': duplicatesOnly ? 'true' : 'false',
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, PostVoteEntry.fromJson);
  }

  /// Locks post votes (`POST /post_votes/lock.json`).
  Future<void> lockPostVotes({
    required SiteAccount account,
    required List<int> ids,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/post_votes/lock.json',
      queryParameters: {'ids': ids.join(',')},
      authErrorMessage: 'Sign in as Moderator+ to lock post votes.',
      cancelToken: cancelToken,
    );
  }

  /// Deletes post votes (Admin+, `POST /post_votes/delete.json`).
  Future<void> deletePostVotes({
    required SiteAccount account,
    required List<int> ids,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/post_votes/delete.json',
      queryParameters: {'ids': ids.join(',')},
      authErrorMessage: 'Sign in as Admin to delete post votes.',
      cancelToken: cancelToken,
    );
  }

  // =========================================================================
  // MODERATOR / BD STAFF — Edit Histories
  // =========================================================================

  /// Lists edit histories (`GET /edit_histories.json`).
  Future<List<EditHistoryEntry>> fetchEditHistories({
    required SiteAccount account,
    String? versionableType,
    int? versionableId,
    int? editorId,
    String? editorName,
    String? bodyMatches,
    String? subjectMatches,
    String? ipAddr,
    String? order,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/edit_histories.json',
      requireAuth: true,
      authErrorMessage: 'Sign in as Moderator+ to view edit histories.',
      queryParameters: {
        'page': page,
        'limit': limit,
        if (order != null && order.trim().isNotEmpty)
          'search[order]': order.trim(),
        if (versionableType != null && versionableType.trim().isNotEmpty)
          'search[versionable_type]': versionableType.trim(),
        if (versionableId != null && versionableId > 0)
          'search[versionable_id]': versionableId,
        if (editorId != null && editorId > 0) 'search[editor_id]': editorId,
        if (editorName != null && editorName.trim().isNotEmpty)
          'search[editor_name]': editorName.trim(),
        if (bodyMatches != null && bodyMatches.trim().isNotEmpty)
          'search[body_matches]': bodyMatches.trim(),
        if (subjectMatches != null && subjectMatches.trim().isNotEmpty)
          'search[subject_matches]': subjectMatches.trim(),
        if (ipAddr != null && ipAddr.trim().isNotEmpty)
          'search[ip_addr]': ipAddr.trim(),
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, EditHistoryEntry.fromJson);
  }

  /// Lists all revisions for a specific resource (`GET /edit_histories/{id}.json`).
  Future<List<EditHistoryEntry>> fetchEditHistoryById({
    required SiteAccount account,
    required int id,
    required String type,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/edit_histories/$id.json',
      requireAuth: true,
      authErrorMessage: 'Sign in as Moderator+ to view edit history.',
      queryParameters: {'type': type.trim()},
      cancelToken: cancelToken,
    );
    return _parseList(data, EditHistoryEntry.fromJson);
  }

  // =========================================================================
  // MODERATOR / BD STAFF — Staff Notes
  // =========================================================================

  /// Lists staff notes (`GET /staff_notes.json`).
  Future<List<StaffNoteEntry>> fetchStaffNotes({
    required SiteAccount account,
    int? userId,
    String? userName,
    int? creatorId,
    String? creatorName,
    String? bodyMatches,
    bool? withoutSystemUser,
    bool? includeDeleted,
    String? order,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/staff_notes.json',
      requireAuth: true,
      authErrorMessage: 'Sign in as Staff+ to view staff notes.',
      queryParameters: {
        'page': page,
        'limit': limit,
        if (order != null && order.trim().isNotEmpty)
          'search[order]': order.trim(),
        if (userId != null && userId > 0) 'search[user_id]': userId,
        if (userName != null && userName.trim().isNotEmpty)
          'search[user_name]': userName.trim(),
        if (creatorId != null && creatorId > 0) 'search[creator_id]': creatorId,
        if (creatorName != null && creatorName.trim().isNotEmpty)
          'search[creator_name]': creatorName.trim(),
        if (bodyMatches != null && bodyMatches.trim().isNotEmpty)
          'search[body_matches]': bodyMatches.trim(),
        if (withoutSystemUser != null)
          'search[without_system_user]': withoutSystemUser ? 'true' : 'false',
        if (includeDeleted != null)
          'search[include_deleted]': includeDeleted ? 'true' : 'false',
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, StaffNoteEntry.fromJson);
  }

  /// Creates a staff note (`POST /staff_notes.json`).
  Future<StaffNoteEntry> createStaffNote({
    required SiteAccount account,
    required String body,
    int? userId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/staff_notes.json',
      queryParameters: (userId != null && userId > 0)
          ? {'user_id': userId}
          : null,
      formData: {
        'staff_note[body]': body.trim(),
        if (userId != null && userId > 0) 'staff_note[user_id]': '$userId',
      },
      authErrorMessage: 'Sign in as Staff+ to create staff notes.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return StaffNoteEntry.fromJson(Map<String, dynamic>.from(data));
    }
    return StaffNoteEntry(
      id: 0,
      userId: userId ?? 0,
      creatorId: 0,
      body: body.trim(),
    );
  }

  /// Updates a staff note (`PATCH /staff_notes/{id}.json`).
  Future<StaffNoteEntry?> updateStaffNote({
    required SiteAccount account,
    required int noteId,
    required String body,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'PATCH',
      path: '/staff_notes/$noteId.json',
      formData: {'staff_note[body]': body.trim()},
      authErrorMessage: 'Sign in as Staff+ to update staff notes.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return StaffNoteEntry.fromJson(Map<String, dynamic>.from(data));
    }
    return null;
  }

  /// Soft-deletes a staff note (`PUT /staff_notes/{id}/delete.json`).
  Future<StaffNoteEntry?> deleteStaffNote({
    required SiteAccount account,
    required int noteId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'PUT',
      path: '/staff_notes/$noteId/delete.json',
      authErrorMessage: 'Sign in as Staff+ to delete staff notes.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return StaffNoteEntry.fromJson(Map<String, dynamic>.from(data));
    }
    return null;
  }

  /// Restores a deleted staff note (`PUT /staff_notes/{id}/undelete.json`).
  Future<StaffNoteEntry?> undeleteStaffNote({
    required SiteAccount account,
    required int noteId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'PUT',
      path: '/staff_notes/$noteId/undelete.json',
      authErrorMessage: 'Sign in as Staff+ to undelete staff notes.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return StaffNoteEntry.fromJson(Map<String, dynamic>.from(data));
    }
    return null;
  }

  // =========================================================================
  // MODERATOR / BD STAFF — Staff Wikis, Refs & Versions
  // =========================================================================

  /// Lists internal staff wikis (`GET /staff/wikis.json`).
  Future<List<StaffWikiEntry>> fetchStaffWikis({
    required SiteAccount account,
    String? title,
    String? bodyMatches,
    int? creatorId,
    String? creatorName,
    int? editorId,
    String? order,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/staff/wikis.json',
      requireAuth: true,
      authErrorMessage: 'Sign in as Staff+ to view staff wikis.',
      queryParameters: {
        'page': page,
        'limit': limit,
        if (order != null && order.trim().isNotEmpty)
          'search[order]': order.trim(),
        if (title != null && title.trim().isNotEmpty)
          'search[title]': title.trim(),
        if (bodyMatches != null && bodyMatches.trim().isNotEmpty)
          'search[body_matches]': bodyMatches.trim(),
        if (creatorId != null && creatorId > 0) 'search[creator_id]': creatorId,
        if (creatorName != null && creatorName.trim().isNotEmpty)
          'search[creator_name]': creatorName.trim(),
        if (editorId != null && editorId > 0) 'search[editor_id]': editorId,
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, StaffWikiEntry.fromJson);
  }

  /// Creates an internal staff wiki (`POST /staff/wikis.json`).
  Future<StaffWikiEntry> createStaffWiki({
    required SiteAccount account,
    required String title,
    String? body,
    String? relatedType,
    int? relatedId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/staff/wikis.json',
      formData: {
        'staff_wiki[title]': title.trim(),
        'staff_wiki[body]': ?body,
        if (relatedType != null && relatedType.trim().isNotEmpty)
          'staff_wiki[related_type]': relatedType.trim(),
        if (relatedId != null && relatedId > 0)
          'staff_wiki[related_id]': '$relatedId',
      },
      authErrorMessage: 'Sign in as Staff+ to create staff wikis.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return StaffWikiEntry.fromJson(Map<String, dynamic>.from(data));
    }
    return StaffWikiEntry(
      id: 0,
      creatorId: 0,
      updaterId: 0,
      title: title.trim(),
      body: body ?? '',
    );
  }

  /// Updates an internal staff wiki (`PATCH /staff/wikis/{id}.json`).
  Future<void> updateStaffWiki({
    required SiteAccount account,
    required int wikiId,
    String? title,
    String? body,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PATCH',
      path: '/staff/wikis/$wikiId.json',
      formData: {
        if (title != null && title.trim().isNotEmpty)
          'staff_wiki[title]': title.trim(),
        'staff_wiki[body]': ?body,
      },
      authErrorMessage: 'Sign in as Staff+ to update staff wikis.',
      cancelToken: cancelToken,
    );
  }

  /// Deletes an internal staff wiki (`DELETE /staff/wikis/{id}.json`).
  Future<void> deleteStaffWiki({
    required SiteAccount account,
    required int wikiId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/staff/wikis/$wikiId.json',
      authErrorMessage: 'Sign in as Staff+ to delete staff wikis.',
      cancelToken: cancelToken,
    );
  }

  /// Claims an internal staff wiki (`POST /staff/wikis/{id}/claim.json`).
  Future<StaffWikiEntry?> claimStaffWiki({
    required SiteAccount account,
    required int wikiId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/staff/wikis/$wikiId/claim.json',
      authErrorMessage: 'Sign in as Staff+ to claim staff wikis.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return StaffWikiEntry.fromJson(Map<String, dynamic>.from(data));
    }
    return null;
  }

  /// Unclaims an internal staff wiki (`POST /staff/wikis/{id}/unclaim.json`).
  Future<StaffWikiEntry?> unclaimStaffWiki({
    required SiteAccount account,
    required int wikiId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/staff/wikis/$wikiId/unclaim.json',
      authErrorMessage: 'Sign in as Staff+ to unclaim staff wikis.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return StaffWikiEntry.fromJson(Map<String, dynamic>.from(data));
    }
    return null;
  }

  /// Reverts a staff wiki to [versionId] (`PUT /staff/wikis/{id}/revert.json`).
  Future<void> revertStaffWiki({
    required SiteAccount account,
    required int wikiId,
    required int versionId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PUT',
      path: '/staff/wikis/$wikiId/revert.json',
      queryParameters: {'version_id': versionId},
      authErrorMessage: 'Sign in as Staff+ to revert staff wikis.',
      cancelToken: cancelToken,
    );
  }

  /// Links a User/Artist/StaffWiki reference to [wikiId]
  /// (`POST /staff/wikis/{id}/references`).
  Future<void> addStaffWikiReference({
    required SiteAccount account,
    required int wikiId,
    required String relatedType,
    required int relatedId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/staff/wikis/$wikiId/references',
      formData: {
        'staff_wiki_ref[related_type]': relatedType.trim(),
        'staff_wiki_ref[related_id]': '$relatedId',
      },
      authErrorMessage: 'Sign in as Staff+ to add staff wiki references.',
      followRedirects: false,
      acceptRedirectAsSuccess: true,
      cancelToken: cancelToken,
    );
  }

  /// Bulk-adds references by URLs (`POST /staff/wikis/{id}/references/bulk_create`).
  Future<void> bulkAddStaffWikiReferences({
    required SiteAccount account,
    required int wikiId,
    required String urls,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/staff/wikis/$wikiId/references/bulk_create',
      formData: {'urls': urls.trim()},
      authErrorMessage: 'Sign in as Staff+ to bulk-add staff wiki references.',
      followRedirects: false,
      acceptRedirectAsSuccess: true,
      cancelToken: cancelToken,
    );
  }

  /// Removes a reference from a staff wiki
  /// (`DELETE /staff/wikis/{wiki_id}/references/{id}`).
  Future<void> deleteStaffWikiReference({
    required SiteAccount account,
    required int wikiId,
    required int referenceId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/staff/wikis/$wikiId/references/$referenceId',
      authErrorMessage: 'Sign in as Staff+ to remove staff wiki references.',
      followRedirects: false,
      acceptRedirectAsSuccess: true,
      cancelToken: cancelToken,
    );
  }

  /// Lists staff wiki revisions (`GET /staff/wiki_versions.json`).
  Future<List<StaffWikiVersionEntry>> fetchStaffWikiVersions({
    required SiteAccount account,
    int? staffWikiId,
    int? updaterId,
    String? updaterName,
    String? title,
    String? body,
    String? order,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/staff/wiki_versions.json',
      requireAuth: true,
      authErrorMessage: 'Sign in as Staff+ to view staff wiki versions.',
      queryParameters: {
        'page': page,
        'limit': limit,
        if (order != null && order.trim().isNotEmpty)
          'search[order]': order.trim(),
        if (staffWikiId != null && staffWikiId > 0)
          'search[staff_wiki_id]': staffWikiId,
        if (updaterId != null && updaterId > 0) 'search[updater_id]': updaterId,
        if (updaterName != null && updaterName.trim().isNotEmpty)
          'search[updater_name]': updaterName.trim(),
        if (title != null && title.trim().isNotEmpty)
          'search[title]': title.trim(),
        if (body != null && body.trim().isNotEmpty) 'search[body]': body.trim(),
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, StaffWikiVersionEntry.fromJson);
  }

  // =========================================================================
  // MODERATOR / BD STAFF — Staff Files
  // =========================================================================

  /// Lists staff files (`GET /staff/files.json`).
  Future<List<StaffFileEntry>> fetchStaffFiles({
    required SiteAccount account,
    int? creatorId,
    String? creatorName,
    String? originalFilename,
    String? fileExt,
    String? order,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/staff/files.json',
      requireAuth: true,
      authErrorMessage: 'Sign in as Staff+ to view staff files.',
      queryParameters: {
        'page': page,
        'limit': limit,
        if (order != null && order.trim().isNotEmpty)
          'search[order]': order.trim(),
        if (creatorId != null && creatorId > 0) 'search[creator_id]': creatorId,
        if (creatorName != null && creatorName.trim().isNotEmpty)
          'search[creator_name]': creatorName.trim(),
        if (originalFilename != null && originalFilename.trim().isNotEmpty)
          'search[original_filename]': originalFilename.trim(),
        if (fileExt != null && fileExt.trim().isNotEmpty)
          'search[file_ext]': fileExt.trim(),
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, StaffFileEntry.fromJson);
  }

  /// Uploads a staff file via multipart form (`POST /staff/files.json`).
  ///
  /// Provide either [filePath] or [fileBytes] (+ [filename]).
  Future<StaffFileEntry> uploadStaffFile({
    required SiteAccount account,
    String? filePath,
    List<int>? fileBytes,
    String? filename,
    String? title,
    String? description,
    CancelToken? cancelToken,
  }) async {
    final MultipartFile multipartFile;
    if (filePath != null && filePath.trim().isNotEmpty) {
      multipartFile = await MultipartFile.fromFile(
        filePath.trim(),
        filename: filename?.trim(),
      );
    } else if (fileBytes != null) {
      multipartFile = MultipartFile.fromBytes(
        fileBytes,
        filename: (filename != null && filename.trim().isNotEmpty)
            ? filename.trim()
            : 'upload.bin',
      );
    } else {
      throw ArgumentError('Either filePath or fileBytes must be provided.');
    }

    final form = FormData.fromMap({
      'staff_file[file]': multipartFile,
      if (title != null && title.trim().isNotEmpty)
        'staff_file[title]': title.trim(),
      if (description != null && description.trim().isNotEmpty)
        'staff_file[description]': description.trim(),
    });

    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/staff/files.json',
      formData: form,
      authErrorMessage: 'Sign in as Staff+ to upload staff files.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return StaffFileEntry.fromJson(Map<String, dynamic>.from(data));
    }
    return StaffFileEntry(
      id: 0,
      creatorId: 0,
      title: title?.trim() ?? '',
      description: description?.trim(),
    );
  }

  /// Updates metadata of a staff file (`PATCH /staff/files/{id}.json`).
  Future<void> updateStaffFile({
    required SiteAccount account,
    required int fileId,
    String? title,
    String? description,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PATCH',
      path: '/staff/files/$fileId.json',
      formData: {
        if (title != null) 'staff_file[title]': title.trim(),
        if (description != null) 'staff_file[description]': description.trim(),
      },
      authErrorMessage: 'Sign in as Staff+ to update staff files.',
      cancelToken: cancelToken,
    );
  }

  /// Deletes a staff file (`DELETE /staff/files/{id}.json`).
  Future<void> deleteStaffFile({
    required SiteAccount account,
    required int fileId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/staff/files/$fileId.json',
      authErrorMessage: 'Sign in as Staff+ to delete staff files.',
      cancelToken: cancelToken,
    );
  }

  // =========================================================================
  // MODERATOR / BD STAFF — Vote Trends
  // =========================================================================

  /// Fetches vote trend analysis for a user (`GET /staff/vote_trends.json`).
  Future<List<VoteTrendEntry>> fetchVoteTrends({
    required SiteAccount account,
    required String user,
    int? limit,
    int? disableVoteNormality,
    int? threshold,
    int? duration,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/staff/vote_trends.json',
      requireAuth: true,
      authErrorMessage: 'Sign in as Staff+ to view vote trends.',
      queryParameters: {
        'user': user.trim(),
        'limit': ?limit,
        'disable_vote_normality': ?disableVoteNormality,
        'threshold': ?threshold,
        'duration': ?duration,
      },
      cancelToken: cancelToken,
    );
    if (data is! List) return const [];
    return [for (final item in data) VoteTrendEntry.fromDynamic(item)];
  }

  // =========================================================================
  // MODERATOR / BD STAFF — Takedown Processing
  // =========================================================================

  /// Updates or processes a takedown (`PATCH /takedowns/{id}.json`).
  Future<void> updateTakedown({
    required SiteAccount account,
    required int takedownId,
    String? notes,
    bool? reasonHidden,
    String? takedownPosts,
    bool? processTakedown,
    String? deleteReason,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PATCH',
      path: '/takedowns/$takedownId.json',
      formData: {
        'takedown[notes]': ?notes,
        if (reasonHidden != null)
          'takedown[reason_hidden]': reasonHidden ? 'true' : 'false',
        if (takedownPosts != null && takedownPosts.trim().isNotEmpty)
          'takedown_posts': takedownPosts.trim(),
        if (processTakedown != null)
          'process_takedown': processTakedown ? 'true' : 'false',
        if (deleteReason != null && deleteReason.trim().isNotEmpty)
          'delete_reason': deleteReason.trim(),
      },
      authErrorMessage: 'Sign in as BD Staff to update takedowns.',
      cancelToken: cancelToken,
    );
  }

  /// Deletes a takedown (`DELETE /takedowns/{id}.json`).
  Future<void> deleteTakedown({
    required SiteAccount account,
    required int takedownId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/takedowns/$takedownId.json',
      authErrorMessage: 'Sign in as BD Staff to delete takedowns.',
      cancelToken: cancelToken,
    );
  }

  /// Adds posts to a takedown by space-separated IDs
  /// (`POST /takedowns/{id}/add_by_ids.json`).
  Future<TakedownPostsResult> takedownAddByIds({
    required SiteAccount account,
    required int takedownId,
    required String postIds,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/takedowns/$takedownId/add_by_ids.json',
      formData: {'post_ids': postIds.trim()},
      authErrorMessage: 'Sign in as BD Staff to modify takedown posts.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return TakedownPostsResult.fromJson(Map<String, dynamic>.from(data));
    }
    return const TakedownPostsResult(addedCount: 0);
  }

  /// Adds posts matching a tag query to a takedown
  /// (`POST /takedowns/{id}/add_by_tags.json`).
  Future<TakedownPostsResult> takedownAddByTags({
    required SiteAccount account,
    required int takedownId,
    required String postTags,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/takedowns/$takedownId/add_by_tags.json',
      formData: {'post_tags': postTags.trim()},
      authErrorMessage: 'Sign in as BD Staff to modify takedown posts.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return TakedownPostsResult.fromJson(Map<String, dynamic>.from(data));
    }
    return const TakedownPostsResult(addedCount: 0);
  }

  /// Counts non-deleted posts matching [postTags] for a takedown
  /// (`POST /takedowns/{id}/count_matching_posts.json`).
  Future<int> takedownCountMatchingPosts({
    required SiteAccount account,
    required int takedownId,
    required String postTags,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/takedowns/$takedownId/count_matching_posts.json',
      formData: {'post_tags': postTags.trim()},
      authErrorMessage: 'Sign in as BD Staff to count takedown matches.',
      cancelToken: cancelToken,
    );
    if (data is Map) return _asInt(data['matched_post_count']) ?? 0;
    return 0;
  }

  /// Removes posts from a takedown by IDs
  /// (`POST /takedowns/{id}/remove_by_ids.json`).
  Future<void> takedownRemoveByIds({
    required SiteAccount account,
    required int takedownId,
    required String postIds,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/takedowns/$takedownId/remove_by_ids.json',
      formData: {'post_ids': postIds.trim()},
      authErrorMessage: 'Sign in as BD Staff to remove takedown posts.',
      cancelToken: cancelToken,
    );
  }

  /// Clears all posts from a takedown (`POST /takedowns/{id}/clear_posts.json`).
  Future<int> takedownClearPosts({
    required SiteAccount account,
    required int takedownId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/takedowns/$takedownId/clear_posts.json',
      authErrorMessage: 'Sign in as BD Staff to clear takedown posts.',
      cancelToken: cancelToken,
    );
    if (data is Map) return _asInt(data['removed_count']) ?? 0;
    return 0;
  }

  // =========================================================================
  // MODERATOR / BD STAFF — Automod & Audit DMails
  // =========================================================================

  /// Lists automod DMails (`GET /staff/automod_dmails.json`).
  Future<List<DMailItem>> fetchAutomodDmails({
    required SiteAccount account,
    String? titleMatches,
    String? messageMatches,
    String? toName,
    String? fromName,
    bool? isRead,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/staff/automod_dmails.json',
      requireAuth: true,
      authErrorMessage: 'Sign in as Staff+ to view automod DMails.',
      queryParameters: {
        'page': page,
        'limit': limit,
        if (titleMatches != null && titleMatches.trim().isNotEmpty)
          'search[title_matches]': titleMatches.trim(),
        if (messageMatches != null && messageMatches.trim().isNotEmpty)
          'search[message_matches]': messageMatches.trim(),
        if (toName != null && toName.trim().isNotEmpty)
          'search[to_name]': toName.trim(),
        if (fromName != null && fromName.trim().isNotEmpty)
          'search[from_name]': fromName.trim(),
        if (isRead != null) 'search[is_read]': isRead ? 'true' : 'false',
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, DMailItem.fromJson);
  }

  /// Audits DMails for [userId] (BD Auditor, `GET /staff/users/{user_id}/dmails.json`).
  Future<List<DMailItem>> fetchUserDmailsAudit({
    required SiteAccount account,
    required int userId,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/staff/users/$userId/dmails.json',
      requireAuth: true,
      authErrorMessage: 'Sign in as BD Auditor to audit user DMails.',
      queryParameters: {'page': page, 'limit': limit},
      cancelToken: cancelToken,
    );
    return _parseList(data, DMailItem.fromJson);
  }

  // =========================================================================
  // ADMIN — Tag Proposals & Tag Admin
  // =========================================================================

  /// Approves a tag alias (`POST /tag_aliases/{id}/approve.json`).
  Future<void> approveTagAlias({
    required SiteAccount account,
    required int aliasId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/tag_aliases/$aliasId/approve.json',
      authErrorMessage: 'Sign in as Admin to approve tag aliases.',
      cancelToken: cancelToken,
    );
  }

  /// Updates a tag alias (`PATCH /tag_aliases/{id}.json`).
  Future<void> updateTagAlias({
    required SiteAccount account,
    required int aliasId,
    String? antecedentName,
    String? consequentName,
    String? forumTopicId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PATCH',
      path: '/tag_aliases/$aliasId.json',
      formData: {
        if (antecedentName != null && antecedentName.trim().isNotEmpty)
          'tag_alias[antecedent_name]': antecedentName.trim(),
        if (consequentName != null && consequentName.trim().isNotEmpty)
          'tag_alias[consequent_name]': consequentName.trim(),
        if (forumTopicId != null && forumTopicId.trim().isNotEmpty)
          'tag_alias[forum_topic_id]': forumTopicId.trim(),
      },
      authErrorMessage: 'Sign in as Admin to update tag aliases.',
      cancelToken: cancelToken,
    );
  }

  /// Undoes a tag alias (`POST /tag_aliases/{id}/undo.json`).
  Future<void> undoTagAlias({
    required SiteAccount account,
    required int aliasId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/tag_aliases/$aliasId/undo.json',
      authErrorMessage: 'Sign in as Admin to undo tag aliases.',
      cancelToken: cancelToken,
    );
  }

  /// Approves a tag implication (`POST /tag_implications/{id}/approve.json`).
  Future<void> approveTagImplication({
    required SiteAccount account,
    required int implicationId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/tag_implications/$implicationId/approve.json',
      authErrorMessage: 'Sign in as Admin to approve tag implications.',
      cancelToken: cancelToken,
    );
  }

  /// Updates a tag implication (`PATCH /tag_implications/{id}.json`).
  Future<void> updateTagImplication({
    required SiteAccount account,
    required int implicationId,
    String? antecedentName,
    String? consequentName,
    String? forumTopicId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PATCH',
      path: '/tag_implications/$implicationId.json',
      formData: {
        if (antecedentName != null && antecedentName.trim().isNotEmpty)
          'tag_implication[antecedent_name]': antecedentName.trim(),
        if (consequentName != null && consequentName.trim().isNotEmpty)
          'tag_implication[consequent_name]': consequentName.trim(),
        if (forumTopicId != null && forumTopicId.trim().isNotEmpty)
          'tag_implication[forum_topic_id]': forumTopicId.trim(),
      },
      authErrorMessage: 'Sign in as Admin to update tag implications.',
      cancelToken: cancelToken,
    );
  }

  /// Undoes a tag implication (`POST /tag_implications/{id}/undo.json`).
  Future<void> undoTagImplication({
    required SiteAccount account,
    required int implicationId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/tag_implications/$implicationId/undo.json',
      authErrorMessage: 'Sign in as Admin to undo tag implications.',
      cancelToken: cancelToken,
    );
  }

  /// Approves a Bulk Update Request (`POST /bulk_update_requests/{id}/approve.json`).
  Future<void> approveBulkUpdateRequest({
    required SiteAccount account,
    required int burId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/bulk_update_requests/$burId/approve.json',
      authErrorMessage: 'Sign in as Admin to approve Bulk Update Requests.',
      cancelToken: cancelToken,
    );
  }

  /// Updates a Bulk Update Request (`PATCH /bulk_update_requests/{id}.json`).
  Future<void> updateBulkUpdateRequest({
    required SiteAccount account,
    required int burId,
    String? script,
    String? forumTopicId,
    String? forumPostId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PATCH',
      path: '/bulk_update_requests/$burId.json',
      formData: {
        if (script != null && script.trim().isNotEmpty)
          'bulk_update_request[script]': script.trim(),
        if (forumTopicId != null && forumTopicId.trim().isNotEmpty)
          'bulk_update_request[forum_topic_id]': forumTopicId.trim(),
        if (forumPostId != null && forumPostId.trim().isNotEmpty)
          'bulk_update_request[forum_post_id]': forumPostId.trim(),
      },
      authErrorMessage: 'Sign in as Admin to update Bulk Update Requests.',
      cancelToken: cancelToken,
    );
  }

  /// Deletes a tag (BD Staff, `DELETE /tags/{id}.json`).
  Future<void> deleteTag({
    required SiteAccount account,
    required int tagId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/tags/$tagId.json',
      authErrorMessage: 'Sign in as BD Staff to delete tags.',
      followRedirects: false,
      acceptRedirectAsSuccess: false,
      cancelToken: cancelToken,
    );
  }

  /// Recalculates cached tag post count & category (`POST /tags/{id}/correction.json`).
  Future<void> correctTag({
    required SiteAccount account,
    required int tagId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/tags/$tagId/correction.json',
      formData: const {'commit': 'Fix'},
      authErrorMessage: 'Sign in as Staff+ to correct tags.',
      followRedirects: false,
      acceptRedirectAsSuccess: true,
      cancelToken: cancelToken,
    );
  }

  // =========================================================================
  // ADMIN / BD STAFF — Avoid Postings CRUD
  // =========================================================================

  /// Creates an Avoid Posting entry (`POST /avoid_postings.json`).
  Future<AvoidPostingEntry> createAvoidPosting({
    required SiteAccount account,
    required String artistName,
    String? details,
    String? staffNotes,
    bool isActive = true,
    String? otherNamesString,
    String? groupName,
    int? linkedUserId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/avoid_postings.json',
      formData: {
        'avoid_posting[artist_attributes][name]': artistName.trim(),
        'avoid_posting[details]': ?details,
        'avoid_posting[staff_notes]': ?staffNotes,
        'avoid_posting[is_active]': isActive ? 'true' : 'false',
        if (otherNamesString != null && otherNamesString.trim().isNotEmpty)
          'avoid_posting[artist_attributes][other_names_string]':
              otherNamesString.trim(),
        if (groupName != null && groupName.trim().isNotEmpty)
          'avoid_posting[artist_attributes][group_name]': groupName.trim(),
        if (linkedUserId != null && linkedUserId > 0)
          'avoid_posting[artist_attributes][linked_user_id]': '$linkedUserId',
      },
      authErrorMessage: 'Sign in as BD Staff to create avoid posting entries.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return AvoidPostingEntry.fromJson(Map<String, dynamic>.from(data));
    }
    return AvoidPostingEntry(
      id: 0,
      creatorId: 0,
      updaterId: 0,
      artistId: 0,
      artistName: artistName.trim(),
      details: details ?? '',
      staffNotes: staffNotes ?? '',
      isActive: isActive,
    );
  }

  /// Updates an Avoid Posting entry (`PATCH /avoid_postings/{idOrName}.json`).
  Future<void> updateAvoidPosting({
    required SiteAccount account,
    required String idOrName,
    String? artistName,
    String? details,
    String? staffNotes,
    bool? isActive,
    String? otherNamesString,
    String? groupName,
    int? linkedUserId,
    CancelToken? cancelToken,
  }) async {
    final encoded = Uri.encodeComponent(idOrName.trim());
    await client.mutateEndpointJson(
      account: account,
      method: 'PATCH',
      path: '/avoid_postings/$encoded.json',
      formData: {
        if (artistName != null && artistName.trim().isNotEmpty)
          'avoid_posting[artist_attributes][name]': artistName.trim(),
        'avoid_posting[details]': ?details,
        'avoid_posting[staff_notes]': ?staffNotes,
        if (isActive != null)
          'avoid_posting[is_active]': isActive ? 'true' : 'false',
        if (otherNamesString != null)
          'avoid_posting[artist_attributes][other_names_string]':
              otherNamesString.trim(),
        if (groupName != null)
          'avoid_posting[artist_attributes][group_name]': groupName.trim(),
        if (linkedUserId != null && linkedUserId > 0)
          'avoid_posting[artist_attributes][linked_user_id]': '$linkedUserId',
      },
      authErrorMessage: 'Sign in as BD Staff to update avoid posting entries.',
      cancelToken: cancelToken,
    );
  }

  /// Soft-deletes an Avoid Posting entry (`PUT /avoid_postings/{idOrName}/delete.json`).
  Future<void> deleteAvoidPosting({
    required SiteAccount account,
    required String idOrName,
    CancelToken? cancelToken,
  }) async {
    final encoded = Uri.encodeComponent(idOrName.trim());
    await client.mutateEndpointJson(
      account: account,
      method: 'PUT',
      path: '/avoid_postings/$encoded/delete.json',
      authErrorMessage: 'Sign in as BD Staff to delete avoid posting entries.',
      cancelToken: cancelToken,
    );
  }

  /// Restores a soft-deleted Avoid Posting entry
  /// (`PUT /avoid_postings/{idOrName}/undelete.json`).
  Future<void> undeleteAvoidPosting({
    required SiteAccount account,
    required String idOrName,
    CancelToken? cancelToken,
  }) async {
    final encoded = Uri.encodeComponent(idOrName.trim());
    await client.mutateEndpointJson(
      account: account,
      method: 'PUT',
      path: '/avoid_postings/$encoded/undelete.json',
      authErrorMessage:
          'Sign in as BD Staff to undelete avoid posting entries.',
      cancelToken: cancelToken,
    );
  }

  /// Permanently destroys an Avoid Posting entry
  /// (`DELETE /avoid_postings/{idOrName}.json`).
  Future<void> destroyAvoidPosting({
    required SiteAccount account,
    required String idOrName,
    CancelToken? cancelToken,
  }) async {
    final encoded = Uri.encodeComponent(idOrName.trim());
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/avoid_postings/$encoded.json',
      authErrorMessage:
          'Sign in as BD Staff to destroy avoid posting entries.',
      cancelToken: cancelToken,
    );
  }

  // =========================================================================
  // ADMIN — Upload Whitelists CRUD
  // =========================================================================

  /// Creates an upload whitelist rule (`POST /upload_whitelists.json`).
  Future<UploadWhitelistRule> createUploadWhitelist({
    required SiteAccount account,
    required String domain,
    required String path,
    required bool allowed,
    String? reason,
    String? note,
    bool hidden = false,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/upload_whitelists.json',
      formData: {
        'upload_whitelist[allowed]': allowed ? 'true' : 'false',
        'upload_whitelist[domain]': domain.trim(),
        'upload_whitelist[path]': path.trim(),
        if (reason != null) 'upload_whitelist[reason]': reason.trim(),
        if (note != null) 'upload_whitelist[note]': note.trim(),
        'upload_whitelist[hidden]': hidden ? 'true' : 'false',
      },
      authErrorMessage: 'Sign in as Admin to create upload whitelists.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return UploadWhitelistRule.fromJson(Map<String, dynamic>.from(data));
    }
    return UploadWhitelistRule(
      id: 0,
      domain: domain.trim(),
      path: path.trim(),
      allowed: allowed,
      reason: reason?.trim() ?? '',
      note: note?.trim() ?? '',
      hidden: hidden,
    );
  }

  /// Updates an upload whitelist rule (`PATCH /upload_whitelists/{id}.json`).
  Future<void> updateUploadWhitelist({
    required SiteAccount account,
    required int whitelistId,
    bool? allowed,
    String? pattern,
    String? reason,
    String? note,
    bool? hidden,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PATCH',
      path: '/upload_whitelists/$whitelistId.json',
      formData: {
        if (allowed != null)
          'upload_whitelist[allowed]': allowed ? 'true' : 'false',
        if (pattern != null && pattern.trim().isNotEmpty)
          'upload_whitelist[pattern]': pattern.trim(),
        if (reason != null) 'upload_whitelist[reason]': reason.trim(),
        if (note != null) 'upload_whitelist[note]': note.trim(),
        if (hidden != null)
          'upload_whitelist[hidden]': hidden ? 'true' : 'false',
      },
      authErrorMessage: 'Sign in as Admin to update upload whitelists.',
      cancelToken: cancelToken,
    );
  }

  /// Deletes an upload whitelist rule (`DELETE /upload_whitelists/{id}.json`).
  Future<void> deleteUploadWhitelist({
    required SiteAccount account,
    required int whitelistId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/upload_whitelists/$whitelistId.json',
      authErrorMessage: 'Sign in as Admin to delete upload whitelists.',
      cancelToken: cancelToken,
    );
  }

  // =========================================================================
  // ADMIN — IP Bans & Email Blacklists CRUD
  // =========================================================================

  /// Lists IP bans (`GET /ip_bans.json`).
  Future<List<IpBanEntry>> fetchIpBans({
    required SiteAccount account,
    String? ipAddr,
    int? bannerId,
    String? bannerName,
    String? reason,
    String? order,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/ip_bans.json',
      requireAuth: true,
      authErrorMessage: 'Sign in as Admin to view IP bans.',
      queryParameters: {
        'page': page,
        'limit': limit,
        if (order != null && order.trim().isNotEmpty)
          'search[order]': order.trim(),
        if (ipAddr != null && ipAddr.trim().isNotEmpty)
          'search[ip_addr]': ipAddr.trim(),
        if (bannerId != null && bannerId > 0) 'search[banner_id]': bannerId,
        if (bannerName != null && bannerName.trim().isNotEmpty)
          'search[banner_name]': bannerName.trim(),
        if (reason != null && reason.trim().isNotEmpty)
          'search[reason]': reason.trim(),
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, IpBanEntry.fromJson);
  }

  /// Creates an IP ban (`POST /ip_bans.json`).
  Future<IpBanEntry> createIpBan({
    required SiteAccount account,
    required String ipAddr,
    required String reason,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/ip_bans.json',
      formData: {
        'ip_ban[ip_addr]': ipAddr.trim(),
        'ip_ban[reason]': reason.trim(),
      },
      authErrorMessage: 'Sign in as Admin to create IP bans.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return IpBanEntry.fromJson(Map<String, dynamic>.from(data));
    }
    return IpBanEntry(
      id: 0,
      creatorId: 0,
      reason: reason.trim(),
      ipAddr: ipAddr.trim(),
    );
  }

  /// Deletes an IP ban (`DELETE /ip_bans/{id}.json`).
  Future<void> deleteIpBan({
    required SiteAccount account,
    required int ipBanId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/ip_bans/$ipBanId.json',
      authErrorMessage: 'Sign in as Admin to delete IP bans.',
      cancelToken: cancelToken,
    );
  }

  /// Lists email domain blacklists (`GET /email_blacklists.json`).
  Future<List<EmailBlacklistEntry>> fetchEmailBlacklists({
    required SiteAccount account,
    String? domain,
    String? reason,
    String? order,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/email_blacklists.json',
      queryParameters: {
        'page': page,
        'limit': limit,
        if (order != null && order.trim().isNotEmpty)
          'search[order]': order.trim(),
        if (domain != null && domain.trim().isNotEmpty)
          'search[domain]': domain.trim(),
        if (reason != null && reason.trim().isNotEmpty)
          'search[reason]': reason.trim(),
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, EmailBlacklistEntry.fromJson);
  }

  /// Creates an email domain blacklist (`POST /email_blacklists.json`).
  Future<EmailBlacklistEntry> createEmailBlacklist({
    required SiteAccount account,
    required String domain,
    required String reason,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/email_blacklists.json',
      formData: {
        'email_blacklist[domain]': domain.trim(),
        'email_blacklist[reason]': reason.trim(),
      },
      authErrorMessage: 'Sign in as Admin to create email blacklists.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return EmailBlacklistEntry.fromJson(Map<String, dynamic>.from(data));
    }
    return EmailBlacklistEntry(
      id: 0,
      domain: domain.trim(),
      creatorId: 0,
      reason: reason.trim(),
    );
  }

  /// Deletes an email domain blacklist (`DELETE /email_blacklists/{id}.json`).
  Future<void> deleteEmailBlacklist({
    required SiteAccount account,
    required int blacklistId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/email_blacklists/$blacklistId.json',
      authErrorMessage: 'Sign in as Admin to delete email blacklists.',
      cancelToken: cancelToken,
    );
  }

  // =========================================================================
  // ADMIN — Search Trends Administration
  // =========================================================================

  /// Clears search trends cache (`POST /search_trends/clear_cache.json`).
  Future<String> clearSearchTrendsCache({
    required SiteAccount account,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/search_trends/clear_cache.json',
      authErrorMessage: 'Sign in as Admin to clear search trends cache.',
      cancelToken: cancelToken,
    );
    if (data is Map && data['message'] is String) {
      return (data['message'] as String).trim();
    }
    return 'Search trends cache cleared.';
  }

  /// Updates search trends settings (`POST /search_trends/update_settings.json`).
  Future<String> updateSearchTrendsSettings({
    required SiteAccount account,
    bool? trendsEnabled,
    bool? trendsDisplayed,
    int? trendsMinToday,
    int? trendsMinDelta,
    double? trendsMinRatio,
    int? trendsIpLimit,
    int? trendsIpWindow,
    int? trendsTagLimit,
    int? trendsTagWindow,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/search_trends/update_settings.json',
      formData: {
        if (trendsEnabled != null)
          'search_trend_settings[trends_enabled]':
              trendsEnabled ? 'true' : 'false',
        if (trendsDisplayed != null)
          'search_trend_settings[trends_displayed]':
              trendsDisplayed ? 'true' : 'false',
        if (trendsMinToday != null)
          'search_trend_settings[trends_min_today]': '$trendsMinToday',
        if (trendsMinDelta != null)
          'search_trend_settings[trends_min_delta]': '$trendsMinDelta',
        if (trendsMinRatio != null)
          'search_trend_settings[trends_min_ratio]': '$trendsMinRatio',
        if (trendsIpLimit != null)
          'search_trend_settings[trends_ip_limit]': '$trendsIpLimit',
        if (trendsIpWindow != null)
          'search_trend_settings[trends_ip_window]': '$trendsIpWindow',
        if (trendsTagLimit != null)
          'search_trend_settings[trends_tag_limit]': '$trendsTagLimit',
        if (trendsTagWindow != null)
          'search_trend_settings[trends_tag_window]': '$trendsTagWindow',
      },
      authErrorMessage: 'Sign in as Admin to update search trend settings.',
      cancelToken: cancelToken,
    );
    if (data is Map && data['message'] is String) {
      return (data['message'] as String).trim();
    }
    return 'Search trends settings updated.';
  }

  /// Purges search trend records (`DELETE /search_trends/{id}/purge.json`).
  Future<int> purgeSearchTrend({
    required SiteAccount account,
    required int trendId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/search_trends/$trendId/purge.json',
      authErrorMessage: 'Sign in as Admin to purge search trends.',
      cancelToken: cancelToken,
    );
    if (data is Map) return _asInt(data['deleted_count']) ?? 0;
    return 0;
  }

  /// Lists search trend blacklists (`GET /search_trend_blacklists.json`).
  Future<List<SearchTrendBlacklistEntry>> fetchSearchTrendBlacklists({
    required SiteAccount account,
    String? tag,
    String? reason,
    String? order,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/search_trend_blacklists.json',
      requireAuth: true,
      authErrorMessage: 'Sign in as Admin to view search trend blacklists.',
      queryParameters: {
        'page': page,
        'limit': limit,
        if (order != null && order.trim().isNotEmpty)
          'search[order]': order.trim(),
        if (tag != null && tag.trim().isNotEmpty) 'tag': tag.trim(),
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, SearchTrendBlacklistEntry.fromJson);
  }

  /// Creates a search trend blacklist (`POST /search_trend_blacklists.json`).
  Future<SearchTrendBlacklistEntry> createSearchTrendBlacklist({
    required SiteAccount account,
    required String tag,
    required String reason,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/search_trend_blacklists.json',
      formData: {
        'search_trend_blacklist[tag]': tag.trim(),
        'search_trend_blacklist[reason]': reason.trim(),
      },
      authErrorMessage: 'Sign in as Admin to create search trend blacklists.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return SearchTrendBlacklistEntry.fromJson(
        Map<String, dynamic>.from(data),
      );
    }
    return SearchTrendBlacklistEntry(
      id: 0,
      tag: tag.trim(),
      reason: reason.trim(),
      creatorId: 0,
    );
  }

  /// Deletes a search trend blacklist (`DELETE /search_trend_blacklists/{id}.json`).
  Future<void> deleteSearchTrendBlacklist({
    required SiteAccount account,
    required int blacklistId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/search_trend_blacklists/$blacklistId.json',
      authErrorMessage: 'Sign in as Admin to delete search trend blacklists.',
      cancelToken: cancelToken,
    );
  }

  /// Lists hourly search trends (`GET /search_trend_hourlies.json`).
  Future<List<SearchTrendHourlyEntry>> fetchSearchTrendHourlies({
    required SiteAccount account,
    String? nameMatches,
    String? hour,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/search_trend_hourlies.json',
      requireAuth: true,
      authErrorMessage: 'Sign in as Admin to view hourly search trends.',
      queryParameters: {
        'page': page,
        'limit': limit,
        if (nameMatches != null && nameMatches.trim().isNotEmpty)
          'search[name_matches]': nameMatches.trim(),
        if (hour != null && hour.trim().isNotEmpty) 'hour': hour.trim(),
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, SearchTrendHourlyEntry.fromJson);
  }

  // =========================================================================
  // ADMIN — Exception Logs, Staff IP Addrs, Staff Users, News & Mascots
  // =========================================================================

  /// Lists exception logs (`GET /staff/exceptions.json`).
  Future<List<ExceptionLogEntry>> fetchExceptionLogs({
    required SiteAccount account,
    String? userName,
    String? code,
    String? commit,
    String? className,
    String? withoutClassName,
    String? order,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/staff/exceptions.json',
      requireAuth: true,
      authErrorMessage: 'Sign in as Staff+ to view exception logs.',
      queryParameters: {
        'page': page,
        'limit': limit,
        if (order != null && order.trim().isNotEmpty)
          'search[order]': order.trim(),
        if (userName != null && userName.trim().isNotEmpty)
          'search[user_name]': userName.trim(),
        if (code != null && code.trim().isNotEmpty) 'search[code]': code.trim(),
        if (commit != null && commit.trim().isNotEmpty)
          'search[commit]': commit.trim(),
        if (className != null && className.trim().isNotEmpty)
          'search[class_name]': className.trim(),
        if (withoutClassName != null && withoutClassName.trim().isNotEmpty)
          'search[without_class_name]': withoutClassName.trim(),
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, ExceptionLogEntry.fromJson);
  }

  /// Queries staff IP address logs (`GET /staff/ip_addrs.json`).
  Future<List<StaffIpAddrResult>> fetchStaffIpAddrs({
    required SiteAccount account,
    String? userId,
    String? userName,
    String? ipAddr,
    bool? withHistory,
    bool? addIpMask,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/staff/ip_addrs.json',
      requireAuth: true,
      authErrorMessage: 'Sign in as Admin to query staff IP addresses.',
      queryParameters: {
        if (userId != null && userId.trim().isNotEmpty)
          'search[user_id]': userId.trim(),
        if (userName != null && userName.trim().isNotEmpty)
          'search[user_name]': userName.trim(),
        if (ipAddr != null && ipAddr.trim().isNotEmpty)
          'search[ip_addr]': ipAddr.trim(),
        if (withHistory != null)
          'search[with_history]': withHistory ? 'true' : 'false',
        if (addIpMask != null)
          'search[add_ip_mask]': addIpMask ? 'true' : 'false',
      },
      cancelToken: cancelToken,
    );
    if (data is List) {
      return [
        for (final item in data)
          if (item is Map)
            StaffIpAddrResult.fromJson(Map<String, dynamic>.from(item)),
      ];
    }
    if (data is Map) {
      return [StaffIpAddrResult.fromJson(Map<String, dynamic>.from(data))];
    }
    return const [];
  }

  /// Fetches site-wide alt clusters (`GET /staff/users/alt_list.json`).
  Future<List<AltListGroup>> fetchAltList({
    required SiteAccount account,
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/staff/users/alt_list.json',
      requireAuth: true,
      authErrorMessage: 'Sign in as Admin to view the alt list.',
      queryParameters: {'page': page},
      cancelToken: cancelToken,
    );
    if (data is! List) return const [];
    return [for (final item in data) AltListGroup.fromDynamic(item)];
  }

  /// Admin user edit (`PATCH /staff/users/{id}.json`).
  Future<void> adminUpdateUser({
    required SiteAccount account,
    required int userId,
    bool? verified,
    int? level,
    String? name,
    String? profileAbout,
    String? profileArtinfo,
    int? baseUploadLimit,
    bool? enablePrivacyMode,
    String? email,
    bool? canApprovePosts,
    bool? canUploadFree,
    bool? noFlagging,
    bool? replacementsBeta,
    bool? oauthApplicationsBeta,
    String? customTitle,
    bool? tagWarden,
    bool? raisedFavoriteLimit,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PATCH',
      path: '/staff/users/$userId.json',
      formData: {
        if (verified != null) 'user[verified]': verified ? 'true' : 'false',
        if (level != null) 'user[level]': '$level',
        if (name != null && name.trim().isNotEmpty) 'user[name]': name.trim(),
        'user[profile_about]': ?profileAbout,
        'user[profile_artinfo]': ?profileArtinfo,
        if (baseUploadLimit != null)
          'user[base_upload_limit]': '$baseUploadLimit',
        if (enablePrivacyMode != null)
          'user[enable_privacy_mode]': enablePrivacyMode ? 'true' : 'false',
        if (email != null && email.trim().isNotEmpty)
          'user[email]': email.trim(),
        if (canApprovePosts != null)
          'user[can_approve_posts]': canApprovePosts ? 'true' : 'false',
        if (canUploadFree != null)
          'user[can_upload_free]': canUploadFree ? 'true' : 'false',
        if (noFlagging != null)
          'user[no_flagging]': noFlagging ? 'true' : 'false',
        if (replacementsBeta != null)
          'user[replacements_beta]': replacementsBeta ? 'true' : 'false',
        if (oauthApplicationsBeta != null)
          'user[oauth_applications_beta]':
              oauthApplicationsBeta ? 'true' : 'false',
        'user[custom_title]': ?customTitle,
        if (tagWarden != null)
          'user[tag_warden]': tagWarden ? 'true' : 'false',
        if (raisedFavoriteLimit != null)
          'user[raised_favorite_limit]':
              raisedFavoriteLimit ? 'true' : 'false',
      },
      authErrorMessage: 'Sign in as Admin to edit user accounts.',
      followRedirects: false,
      acceptRedirectAsSuccess: true,
      cancelToken: cancelToken,
    );
  }

  /// Updates a user's tag blacklist (`POST /staff/users/{id}/update_blacklist`).
  Future<void> staffUpdateUserBlacklist({
    required SiteAccount account,
    required int userId,
    required String blacklistedTags,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/staff/users/$userId/update_blacklist',
      formData: {'user[blacklisted_tags]': blacklistedTags},
      authErrorMessage: 'Sign in as Staff+ to update a user blacklist.',
      followRedirects: false,
      acceptRedirectAsSuccess: true,
      cancelToken: cancelToken,
    );
  }

  /// Creates an official site news update (`POST /news_updates.json`).
  Future<NewsUpdateItem> createNewsUpdate({
    required SiteAccount account,
    required String message,
    CancelToken? cancelToken,
  }) async {
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/news_updates.json',
      formData: {'news_update[message]': message.trim()},
      authErrorMessage: 'Sign in as Admin to create news updates.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return NewsUpdateItem.fromJson(Map<String, dynamic>.from(data));
    }
    return NewsUpdateItem(id: 0, creatorId: 0, message: message.trim());
  }

  /// Updates an existing site news update (`PATCH /news_updates/{id}.json`).
  Future<void> updateNewsUpdate({
    required SiteAccount account,
    required int newsId,
    required String message,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PATCH',
      path: '/news_updates/$newsId.json',
      formData: {'news_update[message]': message.trim()},
      authErrorMessage: 'Sign in as Admin to update news updates.',
      cancelToken: cancelToken,
    );
  }

  /// Deletes a site news update (`DELETE /news_updates/{id}.json`).
  Future<void> deleteNewsUpdate({
    required SiteAccount account,
    required int newsId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/news_updates/$newsId.json',
      authErrorMessage: 'Sign in as Admin to delete news updates.',
      cancelToken: cancelToken,
    );
  }

  /// Deletes a mascot (`DELETE /mascots/{id}.json`).
  Future<void> deleteMascot({
    required SiteAccount account,
    required int mascotId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/mascots/$mascotId.json',
      authErrorMessage: 'Sign in as Admin to delete mascots.',
      cancelToken: cancelToken,
    );
  }

  // =========================================================================
  // Helpers
  // =========================================================================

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

double? _asDouble(Object? raw) {
  if (raw is double) return raw;
  if (raw is num) return raw.toDouble();
  if (raw is String) return double.tryParse(raw.trim());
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
