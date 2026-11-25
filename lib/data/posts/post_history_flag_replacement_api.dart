import 'package:dio/dio.dart';

import '../accounts/site_account.dart';
import '../api/e621_api_client.dart';

/// One revision entry returned by `GET /post_versions.json`.
class PostVersionItem {
  const PostVersionItem({
    required this.id,
    required this.postId,
    required this.version,
    required this.updaterId,
    required this.updaterName,
    this.addedTags = const [],
    this.removedTags = const [],
    this.addedLockedTags = const [],
    this.removedLockedTags = const [],
    this.rating = 's',
    this.ratingChanged = false,
    this.parentId,
    this.parentChanged = false,
    this.source = '',
    this.sourceChanged = false,
    this.description = '',
    this.descriptionChanged = false,
    this.reason,
    this.isHidden = false,
    this.updatedAt,
  });

  final int id;
  final int postId;
  final int version;
  final int updaterId;
  final String updaterName;
  final List<String> addedTags;
  final List<String> removedTags;
  final List<String> addedLockedTags;
  final List<String> removedLockedTags;
  final String rating;
  final bool ratingChanged;
  final int? parentId;
  final bool parentChanged;
  final String source;
  final bool sourceChanged;
  final String description;
  final bool descriptionChanged;
  final String? reason;
  final bool isHidden;
  final DateTime? updatedAt;

  bool get hasAnyDiff =>
      addedTags.isNotEmpty ||
      removedTags.isNotEmpty ||
      addedLockedTags.isNotEmpty ||
      removedLockedTags.isNotEmpty ||
      ratingChanged ||
      parentChanged ||
      sourceChanged ||
      descriptionChanged;

  /// Uppercase short rating code (`S`, `Q`, `E`).
  String get ratingCode => switch (rating.toLowerCase()) {
    's' => 'S',
    'q' => 'Q',
    'e' => 'E',
    _ => rating.toUpperCase(),
  };

  PostVersionItem copyWith({
    int? id,
    int? postId,
    int? version,
    int? updaterId,
    String? updaterName,
    List<String>? addedTags,
    List<String>? removedTags,
    List<String>? addedLockedTags,
    List<String>? removedLockedTags,
    String? rating,
    bool? ratingChanged,
    int? parentId,
    bool clearParentId = false,
    bool? parentChanged,
    String? source,
    bool? sourceChanged,
    String? description,
    bool? descriptionChanged,
    String? reason,
    bool clearReason = false,
    bool? isHidden,
    DateTime? updatedAt,
  }) {
    return PostVersionItem(
      id: id ?? this.id,
      postId: postId ?? this.postId,
      version: version ?? this.version,
      updaterId: updaterId ?? this.updaterId,
      updaterName: updaterName ?? this.updaterName,
      addedTags: addedTags ?? this.addedTags,
      removedTags: removedTags ?? this.removedTags,
      addedLockedTags: addedLockedTags ?? this.addedLockedTags,
      removedLockedTags: removedLockedTags ?? this.removedLockedTags,
      rating: rating ?? this.rating,
      ratingChanged: ratingChanged ?? this.ratingChanged,
      parentId: clearParentId ? null : (parentId ?? this.parentId),
      parentChanged: parentChanged ?? this.parentChanged,
      source: source ?? this.source,
      sourceChanged: sourceChanged ?? this.sourceChanged,
      description: description ?? this.description,
      descriptionChanged: descriptionChanged ?? this.descriptionChanged,
      reason: clearReason ? null : (reason ?? this.reason),
      isHidden: isHidden ?? this.isHidden,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory PostVersionItem.fromJson(Map<String, dynamic> json) {
    return PostVersionItem(
      id: _asInt(json['id']) ?? 0,
      postId: _asInt(json['post_id']) ?? 0,
      version: _asInt(json['version']) ?? 1,
      updaterId: _asInt(json['updater_id']) ?? 0,
      updaterName: _asStr(json['updater_name']),
      addedTags: _asStringList(json['added_tags']),
      removedTags: _asStringList(json['removed_tags']),
      addedLockedTags: _asStringList(json['added_locked_tags']),
      removedLockedTags: _asStringList(json['removed_locked_tags']),
      rating: _asStr(json['rating'], fallback: 's').toLowerCase(),
      ratingChanged: json['rating_changed'] == true,
      parentId: _asInt(json['parent_id']),
      parentChanged: json['parent_changed'] == true,
      source: _asStr(json['source']),
      sourceChanged: json['source_changed'] == true,
      description: _asStr(json['description']),
      descriptionChanged: json['description_changed'] == true,
      reason: _asNullableStr(json['reason']),
      isHidden: json['is_hidden'] == true,
      updatedAt: _parseDate(json['updated_at']),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'post_id': postId,
    'version': version,
    'updater_id': updaterId,
    'updater_name': updaterName,
    'added_tags': addedTags,
    'removed_tags': removedTags,
    'added_locked_tags': addedLockedTags,
    'removed_locked_tags': removedLockedTags,
    'rating': rating,
    'rating_changed': ratingChanged,
    'parent_id': parentId,
    'parent_changed': parentChanged,
    'source': source,
    'source_changed': sourceChanged,
    'description': description,
    'description_changed': descriptionChanged,
    'reason': reason,
    'is_hidden': isHidden,
    'updated_at': updatedAt?.toIso8601String(),
  };
}

/// One flag or deletion record returned by `GET /post_flags.json` or
/// `POST /post_flags.json`.
class PostFlagItem {
  const PostFlagItem({
    required this.id,
    required this.postId,
    this.creatorId,
    this.creatorName,
    required this.reason,
    this.isResolved = false,
    this.isDeletion = false,
    this.type = 'flag',
    this.note,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final int postId;
  final int? creatorId;
  final String? creatorName;
  final String reason;
  final bool isResolved;
  final bool isDeletion;
  final String type;
  final String? note;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  PostFlagItem copyWith({
    int? id,
    int? postId,
    int? creatorId,
    String? creatorName,
    String? reason,
    bool? isResolved,
    bool? isDeletion,
    String? type,
    String? note,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return PostFlagItem(
      id: id ?? this.id,
      postId: postId ?? this.postId,
      creatorId: creatorId ?? this.creatorId,
      creatorName: creatorName ?? this.creatorName,
      reason: reason ?? this.reason,
      isResolved: isResolved ?? this.isResolved,
      isDeletion: isDeletion ?? this.isDeletion,
      type: type ?? this.type,
      note: note ?? this.note,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory PostFlagItem.fromJson(Map<String, dynamic> json) {
    return PostFlagItem(
      id: _asInt(json['id']) ?? 0,
      postId: _asInt(json['post_id']) ?? 0,
      creatorId: _asInt(json['creator_id']),
      creatorName: _asNullableStr(json['creator_name']),
      reason: _asStr(json['reason']),
      isResolved: json['is_resolved'] == true,
      isDeletion: json['is_deletion'] == true,
      type: _asStr(json['type'], fallback: 'flag'),
      note: _asNullableStr(json['note']),
      createdAt: _parseDate(json['created_at']),
      updatedAt: _parseDate(json['updated_at']),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'post_id': postId,
    'creator_id': creatorId,
    'creator_name': creatorName,
    'reason': reason,
    'is_resolved': isResolved,
    'is_deletion': isDeletion,
    'type': type,
    'note': note,
    'created_at': createdAt?.toIso8601String(),
    'updated_at': updatedAt?.toIso8601String(),
  };
}

/// One appeal record returned by `GET /appeals.json` or `GET /appeals/{id}.json`.
class PostAppealItem {
  const PostAppealItem({
    required this.id,
    this.creatorId,
    this.creatorName,
    this.claimantId,
    this.qtype = 'flag',
    this.dispId = '',
    this.status = 'pending',
    this.reason = '',
    this.response = '',
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final int? creatorId;
  final String? creatorName;
  final int? claimantId;
  final String qtype;
  final String dispId;
  final String status;
  final String reason;
  final String response;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  PostAppealItem copyWith({
    int? id,
    int? creatorId,
    String? creatorName,
    int? claimantId,
    String? qtype,
    String? dispId,
    String? status,
    String? reason,
    String? response,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return PostAppealItem(
      id: id ?? this.id,
      creatorId: creatorId ?? this.creatorId,
      creatorName: creatorName ?? this.creatorName,
      claimantId: claimantId ?? this.claimantId,
      qtype: qtype ?? this.qtype,
      dispId: dispId ?? this.dispId,
      status: status ?? this.status,
      reason: reason ?? this.reason,
      response: response ?? this.response,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory PostAppealItem.fromJson(Map<String, dynamic> json) {
    return PostAppealItem(
      id: _asInt(json['id']) ?? 0,
      creatorId: _asInt(json['creator_id']),
      creatorName: _asNullableStr(json['creator_name']),
      claimantId: _asInt(json['claimant_id']),
      qtype: _asStr(json['qtype'], fallback: 'flag'),
      dispId: _asStr(json['disp_id']),
      status: _asStr(json['status'], fallback: 'pending').toLowerCase(),
      reason: _asStr(json['reason']),
      response: _asStr(json['response']),
      createdAt: _parseDate(json['created_at']),
      updatedAt: _parseDate(json['updated_at']),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'creator_id': creatorId,
    'creator_name': creatorName,
    'claimant_id': claimantId,
    'qtype': qtype,
    'disp_id': dispId,
    'status': status,
    'reason': reason,
    'response': response,
    'created_at': createdAt?.toIso8601String(),
    'updated_at': updatedAt?.toIso8601String(),
  };
}

/// One replacement entry returned by `GET /post_replacements.json`.
class PostReplacementItem {
  const PostReplacementItem({
    required this.id,
    required this.postId,
    required this.creatorId,
    this.creatorName,
    this.approverId,
    this.status = 'pending',
    this.reason = '',
    this.source = '',
    this.md5 = '',
    this.fileExt = '',
    this.fileSize = 0,
    this.imageWidth = 0,
    this.imageHeight = 0,
    this.originalUrl,
    this.replacementUrl,
    this.previewUrl,
    this.penalizeUploaderOnApprove,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final int postId;
  final int creatorId;
  final String? creatorName;
  final int? approverId;
  final String status;
  final String reason;
  final String source;
  final String md5;
  final String fileExt;
  final int fileSize;
  final int imageWidth;
  final int imageHeight;
  final String? originalUrl;
  final String? replacementUrl;
  final String? previewUrl;
  final bool? penalizeUploaderOnApprove;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  /// Best available image URL representing the replacement media.
  String? get bestReplacementUrl {
    if (replacementUrl != null && replacementUrl!.trim().isNotEmpty) {
      return replacementUrl!.trim();
    }
    if (previewUrl != null && previewUrl!.trim().isNotEmpty) {
      return previewUrl!.trim();
    }
    return null;
  }

  /// Formatted dimensions string (e.g. `1920×1080`), or `null` if unknown.
  String? get resolutionLabel =>
      (imageWidth > 0 && imageHeight > 0) ? '$imageWidth×$imageHeight' : null;

  PostReplacementItem copyWith({
    int? id,
    int? postId,
    int? creatorId,
    String? creatorName,
    int? approverId,
    String? status,
    String? reason,
    String? source,
    String? md5,
    String? fileExt,
    int? fileSize,
    int? imageWidth,
    int? imageHeight,
    String? originalUrl,
    String? replacementUrl,
    String? previewUrl,
    bool? penalizeUploaderOnApprove,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return PostReplacementItem(
      id: id ?? this.id,
      postId: postId ?? this.postId,
      creatorId: creatorId ?? this.creatorId,
      creatorName: creatorName ?? this.creatorName,
      approverId: approverId ?? this.approverId,
      status: status ?? this.status,
      reason: reason ?? this.reason,
      source: source ?? this.source,
      md5: md5 ?? this.md5,
      fileExt: fileExt ?? this.fileExt,
      fileSize: fileSize ?? this.fileSize,
      imageWidth: imageWidth ?? this.imageWidth,
      imageHeight: imageHeight ?? this.imageHeight,
      originalUrl: originalUrl ?? this.originalUrl,
      replacementUrl: replacementUrl ?? this.replacementUrl,
      previewUrl: previewUrl ?? this.previewUrl,
      penalizeUploaderOnApprove:
          penalizeUploaderOnApprove ?? this.penalizeUploaderOnApprove,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory PostReplacementItem.fromJson(Map<String, dynamic> json) {
    final penalize = json['penalize_uploader_on_approve'];
    return PostReplacementItem(
      id: _asInt(json['id']) ?? 0,
      postId: _asInt(json['post_id']) ?? 0,
      creatorId: _asInt(json['creator_id']) ?? 0,
      creatorName: _asNullableStr(json['creator_name']),
      approverId: _asInt(json['approver_id']),
      status: _asStr(json['status'], fallback: 'pending').toLowerCase(),
      reason: _asStr(json['reason']),
      source: _asStr(json['source']),
      md5: _asStr(json['md5']),
      fileExt: _asStr(json['file_ext']),
      fileSize: _asInt(json['file_size']) ?? 0,
      imageWidth: _asInt(json['image_width']) ?? 0,
      imageHeight: _asInt(json['image_height']) ?? 0,
      originalUrl:
          _asNullableStr(json['original_url']) ??
          _asNullableStr(json['original_file_url']),
      replacementUrl:
          _asNullableStr(json['replacement_url']) ??
          _asNullableStr(json['file_url']),
      previewUrl:
          _asNullableStr(json['preview_url']) ??
          _asNullableStr(json['preview_file_url']),
      penalizeUploaderOnApprove: penalize is bool ? penalize : null,
      createdAt: _parseDate(json['created_at']),
      updatedAt: _parseDate(json['updated_at']),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'post_id': postId,
    'creator_id': creatorId,
    'creator_name': creatorName,
    'approver_id': approverId,
    'status': status,
    'reason': reason,
    'source': source,
    'md5': md5,
    'file_ext': fileExt,
    'file_size': fileSize,
    'image_width': imageWidth,
    'image_height': imageHeight,
    'original_url': originalUrl,
    'replacement_url': replacementUrl,
    'preview_url': previewUrl,
    'penalize_uploader_on_approve': penalizeUploaderOnApprove,
    'created_at': createdAt?.toIso8601String(),
    'updated_at': updatedAt?.toIso8601String(),
  };
}

/// Response returned by `POST /post_replacements.json`.
class PostReplacementSubmitResult {
  const PostReplacementSubmitResult({
    required this.success,
    this.location,
  });

  final bool success;
  final String? location;

  factory PostReplacementSubmitResult.fromJson(Map<String, dynamic> json) {
    return PostReplacementSubmitResult(
      success: json['success'] != false,
      location: _asNullableStr(json['location']),
    );
  }
}

/// Typed e621/e926 API wrapper for Post Versions, Post Flags, Appeals, and
/// Post Replacements.
class PostHistoryFlagReplacementApi {
  const PostHistoryFlagReplacementApi(this.client);

  final E621ApiClient client;

  // ---------------------------------------------------------------------------
  // Post Versions
  // ---------------------------------------------------------------------------

  /// Fetches post edit history via `GET /post_versions.json`.
  Future<List<PostVersionItem>> fetchPostVersions({
    required SiteAccount account,
    int? postId,
    String? updaterName,
    String? tagsAdded,
    String? tagsRemoved,
    int page = 1,
    int limit = 50,
    CancelToken? cancelToken,
  }) async {
    final query = <String, dynamic>{
      'page': page,
      'limit': limit.clamp(1, 320),
      if (postId != null && postId > 0) 'search[post_id]': postId,
      if (updaterName != null && updaterName.trim().isNotEmpty)
        'search[updater_name]': updaterName.trim(),
      if (tagsAdded != null && tagsAdded.trim().isNotEmpty)
        'search[tags_added]': tagsAdded.trim(),
      if (tagsRemoved != null && tagsRemoved.trim().isNotEmpty)
        'search[tags_removed]': tagsRemoved.trim(),
    };
    final data = await client.getEndpointJson(
      account: account,
      path: '/post_versions.json',
      queryParameters: query,
      cancelToken: cancelToken,
    );
    return _parseList(data, PostVersionItem.fromJson);
  }

  /// Undoes a specific post version via `PUT /post_versions/{versionId}/undo.json`.
  Future<void> undoPostVersion({
    required SiteAccount account,
    required int versionId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PUT',
      path: '/post_versions/$versionId/undo.json',
      authErrorMessage: 'Sign in to undo post edits.',
      cancelToken: cancelToken,
    );
  }

  /// Reverts [postId] back to [versionId] via
  /// `PUT /posts/{postId}/revert.json?version_id={versionId}`.
  Future<void> revertPostToVersion({
    required SiteAccount account,
    required int postId,
    required int versionId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PUT',
      path: '/posts/$postId/revert.json',
      queryParameters: {'version_id': versionId},
      authErrorMessage: 'Sign in to revert posts.',
      cancelToken: cancelToken,
    );
  }

  /// Hides a post version via `PUT /post_versions/{versionId}/hide.json` (Admin+).
  Future<void> hidePostVersion({
    required SiteAccount account,
    required int versionId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PUT',
      path: '/post_versions/$versionId/hide.json',
      authErrorMessage: 'Admin access is required to hide post versions.',
      followRedirects: false,
      acceptRedirectAsSuccess: true,
      cancelToken: cancelToken,
    );
  }

  /// Unhides a post version via `PUT /post_versions/{versionId}/unhide.json` (Admin+).
  Future<void> unhidePostVersion({
    required SiteAccount account,
    required int versionId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PUT',
      path: '/post_versions/$versionId/unhide.json',
      authErrorMessage: 'Admin access is required to unhide post versions.',
      followRedirects: false,
      acceptRedirectAsSuccess: true,
      cancelToken: cancelToken,
    );
  }

  // ---------------------------------------------------------------------------
  // Post Flags & Appeals
  // ---------------------------------------------------------------------------

  /// Fetches post flags via `GET /post_flags.json`.
  Future<List<PostFlagItem>> fetchPostFlags({
    required SiteAccount account,
    int? postId,
    String? postTagsMatch,
    String? creatorName,
    bool? isResolved,
    int page = 1,
    int limit = 50,
    CancelToken? cancelToken,
  }) async {
    final query = <String, dynamic>{
      'page': page,
      'limit': limit.clamp(1, 320),
      if (postId != null && postId > 0) 'search[post_id]': postId,
      if (postTagsMatch != null && postTagsMatch.trim().isNotEmpty)
        'search[post_tags_match]': postTagsMatch.trim(),
      if (creatorName != null && creatorName.trim().isNotEmpty)
        'search[creator_name]': creatorName.trim(),
      'search[is_resolved]': ?isResolved,
    };
    final data = await client.getEndpointJson(
      account: account,
      path: '/post_flags.json',
      queryParameters: query,
      cancelToken: cancelToken,
    );
    return _parseList(data, PostFlagItem.fromJson);
  }

  /// Flags [postId] for deletion via `POST /post_flags.json`.
  Future<PostFlagItem> createPostFlag({
    required SiteAccount account,
    required int postId,
    required String reasonName,
    int? parentId,
    String? note,
    CancelToken? cancelToken,
  }) async {
    final trimmedReason = reasonName.trim();
    if (trimmedReason.isEmpty) {
      throw const ApiException('Please choose a flag reason.');
    }
    final form = <String, dynamic>{
      'post_flag[post_id]': postId,
      'post_flag[reason_name]': trimmedReason,
      if (parentId != null && parentId > 0) 'post_flag[parent_id]': parentId,
      if (note != null && note.trim().isNotEmpty)
        'post_flag[note]': note.trim(),
    };
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/post_flags.json',
      formData: form,
      authErrorMessage: 'Sign in to flag posts.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return PostFlagItem.fromJson(Map<String, dynamic>.from(data));
    }
    return PostFlagItem(
      id: 0,
      postId: postId,
      reason: trimmedReason,
      note: note?.trim(),
    );
  }

  /// Fetches appeals via `GET /appeals.json` (requires authentication).
  Future<List<PostAppealItem>> fetchAppeals({
    required SiteAccount account,
    String? status,
    String? creatorName,
    int page = 1,
    int limit = 50,
    CancelToken? cancelToken,
  }) async {
    final query = <String, dynamic>{
      'page': page,
      'limit': limit.clamp(1, 320),
      if (status != null && status.trim().isNotEmpty)
        'search[status]': status.trim(),
      if (creatorName != null && creatorName.trim().isNotEmpty)
        'search[creator_name]': creatorName.trim(),
    };
    final data = await client.getEndpointJson(
      account: account,
      path: '/appeals.json',
      queryParameters: query,
      requireAuth: true,
      authErrorMessage: 'Sign in to view appeals.',
      cancelToken: cancelToken,
    );
    return _parseList(data, PostAppealItem.fromJson);
  }

  /// Fetches a single appeal by [appealId] via `GET /appeals/{appealId}.json`.
  Future<PostAppealItem> fetchAppealById({
    required SiteAccount account,
    required int appealId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/appeals/$appealId.json',
      requireAuth: true,
      authErrorMessage: 'Sign in to view appeals.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return PostAppealItem.fromJson(Map<String, dynamic>.from(data));
    }
    throw const ApiException('Unexpected appeal response from server.');
  }

  // ---------------------------------------------------------------------------
  // Post Replacements
  // ---------------------------------------------------------------------------

  /// Fetches post replacements via `GET /post_replacements.json`.
  Future<List<PostReplacementItem>> fetchPostReplacements({
    required SiteAccount account,
    int? postId,
    String? status,
    String? creatorName,
    int page = 1,
    int limit = 50,
    CancelToken? cancelToken,
  }) async {
    final query = <String, dynamic>{
      'page': page,
      'limit': limit.clamp(1, 320),
      if (postId != null && postId > 0) 'search[post_id]': '$postId',
      if (status != null && status.trim().isNotEmpty)
        'search[status]': status.trim(),
      if (creatorName != null && creatorName.trim().isNotEmpty)
        'search[creator_name]': creatorName.trim(),
    };
    final data = await client.getEndpointJson(
      account: account,
      path: '/post_replacements.json',
      queryParameters: query,
      cancelToken: cancelToken,
    );
    return _parseList(data, PostReplacementItem.fromJson);
  }

  /// Submits a file or URL replacement for [postId] via multipart
  /// `POST /post_replacements.json`.
  Future<PostReplacementSubmitResult> createPostReplacement({
    required SiteAccount account,
    required int postId,
    String? filePath,
    String? fileName,
    String? replacementUrl,
    required String reason,
    String? source,
    bool asPending = false,
    CancelToken? cancelToken,
  }) async {
    final trimmedReason = reason.trim();
    if (trimmedReason.isEmpty) {
      throw const ApiException('Please explain the reason for replacing this post.');
    }
    final trimmedFile = filePath?.trim();
    final trimmedUrl = replacementUrl?.trim();
    final hasFile = trimmedFile != null && trimmedFile.isNotEmpty;
    final hasUrl = trimmedUrl != null && trimmedUrl.isNotEmpty;
    if (!hasFile && !hasUrl) {
      throw const ApiException(
        'Choose a local file or enter a direct replacement URL.',
      );
    }

    final fields = <String, dynamic>{
      'post_id': '$postId',
      'post_replacement[reason]': trimmedReason,
      if (source != null && source.trim().isNotEmpty)
        'post_replacement[source]': source.trim(),
      if (asPending) 'post_replacement[as_pending]': 'true',
    };
    if (hasFile) {
      fields['post_replacement[replacement_file]'] = MultipartFile.fromFileSync(
        trimmedFile,
        filename: fileName?.trim(),
      );
    } else {
      fields['post_replacement[replacement_url]'] = trimmedUrl;
    }

    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/post_replacements.json',
      queryParameters: {'post_id': postId},
      formData: FormData.fromMap(fields),
      authErrorMessage: 'Sign in to submit post replacements.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return PostReplacementSubmitResult.fromJson(
        Map<String, dynamic>.from(data),
      );
    }
    return const PostReplacementSubmitResult(success: true);
  }
}

List<T> _parseList<T>(
  dynamic raw,
  T Function(Map<String, dynamic>) fromJson,
) {
  if (raw is! List) return const [];
  final result = <T>[];
  for (final item in raw) {
    if (item is Map) {
      result.add(fromJson(Map<String, dynamic>.from(item)));
    }
  }
  return result;
}

int? _asInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

String _asStr(dynamic value, {String fallback = ''}) {
  if (value is String) return value;
  if (value == null) return fallback;
  return '$value';
}

String? _asNullableStr(dynamic value) {
  if (value == null) return null;
  final str = value is String ? value.trim() : '$value'.trim();
  return str.isEmpty ? null : str;
}

List<String> _asStringList(dynamic value) {
  if (value is! List) return const [];
  return [
    for (final item in value)
      if (item != null && '$item'.trim().isNotEmpty) '$item'.trim(),
  ];
}

DateTime? _parseDate(dynamic value) {
  if (value is! String || value.trim().isEmpty) return null;
  return DateTime.tryParse(value.trim());
}
