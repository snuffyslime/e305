import 'package:dio/dio.dart';

import '../accounts/site_account.dart';
import '../api/e621_api_client.dart';

/// Represents an interactive on-image note (`Note` schema in e621 API).
///
/// Coordinates ([x], [y], [width], [height]) are measured in the post's
/// original full-resolution image pixel space.
class PostNoteItem {
  const PostNoteItem({
    required this.id,
    required this.postId,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.body,
    this.isActive = true,
    this.version = 1,
    this.creatorId = 0,
    this.creatorName = '',
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final int postId;
  final int x;
  final int y;
  final int width;
  final int height;
  final String body;
  final bool isActive;
  final int version;
  final int creatorId;
  final String creatorName;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  PostNoteItem copyWith({
    int? id,
    int? postId,
    int? x,
    int? y,
    int? width,
    int? height,
    String? body,
    bool? isActive,
    int? version,
    int? creatorId,
    String? creatorName,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return PostNoteItem(
      id: id ?? this.id,
      postId: postId ?? this.postId,
      x: x ?? this.x,
      y: y ?? this.y,
      width: width ?? this.width,
      height: height ?? this.height,
      body: body ?? this.body,
      isActive: isActive ?? this.isActive,
      version: version ?? this.version,
      creatorId: creatorId ?? this.creatorId,
      creatorName: creatorName ?? this.creatorName,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory PostNoteItem.fromJson(Map<String, dynamic> json) {
    return PostNoteItem(
      id: _asInt(json['id']) ?? 0,
      postId: _asInt(json['post_id']) ?? 0,
      x: _asInt(json['x']) ?? 0,
      y: _asInt(json['y']) ?? 0,
      width: _asInt(json['width']) ?? 0,
      height: _asInt(json['height']) ?? 0,
      body: _asStr(json['body']),
      isActive: json['is_active'] != false,
      version: _asInt(json['version']) ?? 1,
      creatorId: _asInt(json['creator_id']) ?? 0,
      creatorName: _asStr(json['creator_name']),
      createdAt: _parseDate(json['created_at']),
      updatedAt: _parseDate(json['updated_at']),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'post_id': postId,
    'x': x,
    'y': y,
    'width': width,
    'height': height,
    'body': body,
    'is_active': isActive,
    'version': version,
    'creator_id': creatorId,
    'creator_name': creatorName,
    'created_at': createdAt?.toIso8601String(),
    'updated_at': updatedAt?.toIso8601String(),
  };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is PostNoteItem &&
            other.id == id &&
            other.postId == postId &&
            other.x == x &&
            other.y == y &&
            other.width == width &&
            other.height == height &&
            other.body == body &&
            other.isActive == isActive &&
            other.version == version &&
            other.creatorId == creatorId &&
            other.creatorName == creatorName &&
            other.createdAt == createdAt &&
            other.updatedAt == updatedAt);
  }

  @override
  int get hashCode => Object.hash(
    id,
    postId,
    x,
    y,
    width,
    height,
    body,
    isActive,
    version,
    creatorId,
    creatorName,
    createdAt,
    updatedAt,
  );
}

/// Represents a historical revision of a note (`NoteVersion` schema).
class PostNoteVersionItem {
  const PostNoteVersionItem({
    required this.id,
    required this.noteId,
    required this.postId,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.body,
    this.isActive = true,
    this.version = 1,
    this.updaterId = 0,
    this.updaterName,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final int noteId;
  final int postId;
  final int x;
  final int y;
  final int width;
  final int height;
  final String body;
  final bool isActive;
  final int version;
  final int updaterId;
  final String? updaterName;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  factory PostNoteVersionItem.fromJson(Map<String, dynamic> json) {
    return PostNoteVersionItem(
      id: _asInt(json['id']) ?? 0,
      noteId: _asInt(json['note_id']) ?? 0,
      postId: _asInt(json['post_id']) ?? 0,
      x: _asInt(json['x']) ?? 0,
      y: _asInt(json['y']) ?? 0,
      width: _asInt(json['width']) ?? 0,
      height: _asInt(json['height']) ?? 0,
      body: _asStr(json['body']),
      isActive: json['is_active'] != false,
      version: _asInt(json['version']) ?? 1,
      updaterId: _asInt(json['updater_id']) ?? 0,
      updaterName: _asOptStr(json['updater_name']),
      createdAt: _parseDate(json['created_at']),
      updatedAt: _parseDate(json['updated_at']),
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is PostNoteVersionItem &&
            other.id == id &&
            other.noteId == noteId &&
            other.postId == postId &&
            other.x == x &&
            other.y == y &&
            other.width == width &&
            other.height == height &&
            other.body == body &&
            other.isActive == isActive &&
            other.version == version &&
            other.updaterId == updaterId &&
            other.updaterName == updaterName &&
            other.createdAt == createdAt &&
            other.updatedAt == updatedAt);
  }

  @override
  int get hashCode => Object.hash(
    id,
    noteId,
    postId,
    x,
    y,
    width,
    height,
    body,
    isActive,
    version,
    updaterId,
    updaterName,
    createdAt,
    updatedAt,
  );
}

/// Typed native API client for e621/e926 interactive post notes, note version
/// history/reverts, cross-post note copying, and translation status flags.
class PostNotesApi {
  const PostNotesApi(this.client);

  final E621ApiClient client;

  /// `GET /notes.json?search[post_id]=$postId&search[is_active]=true&limit=200`
  Future<List<PostNoteItem>> fetchPostNotes({
    required SiteAccount account,
    required int postId,
    bool activeOnly = true,
    int limit = 200,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/notes.json',
      queryParameters: {
        'search[post_id]': postId,
        if (activeOnly) 'search[is_active]': 'true',
        'limit': limit,
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, PostNoteItem.fromJson, mapKey: 'notes');
  }

  /// Batch-fetches notes for multiple [postIds] via
  /// `GET /notes.json?search[post_tags_match]=id:...&search[is_active]=true`.
  Future<List<PostNoteItem>> fetchNotesByPostIds({
    required SiteAccount account,
    required Iterable<int> postIds,
    bool activeOnly = true,
    CancelToken? cancelToken,
  }) async {
    final unique = <int>[];
    final seen = <int>{};
    for (final id in postIds) {
      if (id > 0 && seen.add(id)) {
        unique.add(id);
      }
    }
    if (unique.isEmpty) return const [];

    final notes = <PostNoteItem>[];
    const chunkSize = 40;
    for (var i = 0; i < unique.length; i += chunkSize) {
      if (cancelToken?.isCancelled == true) break;
      final end = (i + chunkSize).clamp(0, unique.length);
      final chunk = unique.sublist(i, end);
      final data = await client.getEndpointJson(
        account: account,
        path: '/notes.json',
        queryParameters: {
          'search[post_tags_match]': 'id:${chunk.join(',')}',
          if (activeOnly) 'search[is_active]': 'true',
          'limit': 320,
        },
        cancelToken: cancelToken,
      );
      notes.addAll(_parseList(data, PostNoteItem.fromJson, mapKey: 'notes'));
    }
    return notes;
  }

  /// `GET /notes/$noteId.json`
  Future<PostNoteItem> fetchNoteById({
    required SiteAccount account,
    required int noteId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/notes/$noteId.json',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return PostNoteItem.fromJson(Map<String, dynamic>.from(data));
    }
    throw const ApiException('Unexpected response format while loading note.');
  }

  /// `POST /notes.json`
  Future<PostNoteItem> createNote({
    required SiteAccount account,
    required int postId,
    required int x,
    required int y,
    required int width,
    required int height,
    required String body,
    CancelToken? cancelToken,
  }) async {
    final trimmedBody = body.trim();
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/notes.json',
      formData: {
        'note[post_id]': postId,
        'note[x]': x,
        'note[y]': y,
        'note[width]': width,
        'note[height]': height,
        'note[body]': trimmedBody,
      },
      authErrorMessage: 'Sign in to create notes.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return PostNoteItem.fromJson(Map<String, dynamic>.from(data));
    }
    return PostNoteItem(
      id: 0,
      postId: postId,
      x: x,
      y: y,
      width: width,
      height: height,
      body: trimmedBody,
      creatorName: account.username ?? '',
    );
  }

  /// `PATCH /notes/$noteId.json`
  Future<void> updateNote({
    required SiteAccount account,
    required int noteId,
    int? x,
    int? y,
    int? width,
    int? height,
    String? body,
    CancelToken? cancelToken,
  }) async {
    final formData = <String, dynamic>{
      'note[x]': ?x,
      'note[y]': ?y,
      'note[width]': ?width,
      'note[height]': ?height,
      if (body != null) 'note[body]': body.trim(),
    };
    await client.mutateEndpointJson(
      account: account,
      method: 'PATCH',
      path: '/notes/$noteId.json',
      formData: formData,
      authErrorMessage: 'Sign in to edit notes.',
      cancelToken: cancelToken,
    );
  }

  /// `DELETE /notes/$noteId.json`
  Future<void> deleteNote({
    required SiteAccount account,
    required int noteId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/notes/$noteId.json',
      authErrorMessage: 'Sign in to delete notes.',
      cancelToken: cancelToken,
    );
  }

  /// `GET /note_versions.json`
  Future<List<PostNoteVersionItem>> fetchNoteVersions({
    required SiteAccount account,
    int? noteId,
    int? postId,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/note_versions.json',
      queryParameters: {
        'page': page,
        'limit': limit,
        if (noteId != null && noteId > 0) 'search[note_id]': noteId,
        if (postId != null && postId > 0) 'search[post_id]': postId,
      },
      cancelToken: cancelToken,
    );
    return _parseList(
      data,
      PostNoteVersionItem.fromJson,
      mapKey: 'note_versions',
    );
  }

  /// `PUT /notes/$noteId/revert.json?version_id=$versionId`
  Future<void> revertNote({
    required SiteAccount account,
    required int noteId,
    required int versionId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PUT',
      path: '/notes/$noteId/revert.json',
      queryParameters: {'version_id': versionId},
      authErrorMessage: 'Sign in to revert note versions.',
      cancelToken: cancelToken,
    );
  }

  /// `PUT /posts/$fromPostId/copy_notes.json` (form `other_post_id`).
  Future<void> copyNotesToPost({
    required SiteAccount account,
    required int fromPostId,
    required int otherPostId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PUT',
      path: '/posts/$fromPostId/copy_notes.json',
      formData: {'other_post_id': otherPostId},
      authErrorMessage: 'Sign in to copy notes to another post.',
      cancelToken: cancelToken,
    );
  }

  /// `PUT /posts/$postId/mark_as_translated.json`
  /// (form `post[translation_check]`, `post[partially_translated]`).
  Future<void> markPostTranslated({
    required SiteAccount account,
    required int postId,
    required bool translationCheck,
    required bool partiallyTranslated,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PUT',
      path: '/posts/$postId/mark_as_translated.json',
      formData: {
        'post[translation_check]': translationCheck ? 'true' : 'false',
        'post[partially_translated]': partiallyTranslated ? 'true' : 'false',
      },
      authErrorMessage: 'Sign in to update translation status.',
      cancelToken: cancelToken,
    );
  }

  List<T> _parseList<T>(
    dynamic raw,
    T Function(Map<String, dynamic>) fromJson, {
    String? mapKey,
  }) {
    final List<dynamic>? list;
    if (raw is List) {
      list = raw;
    } else if (raw is Map && mapKey != null && raw[mapKey] is List) {
      list = raw[mapKey] as List<dynamic>;
    } else {
      return const [];
    }
    final result = <T>[];
    for (final entry in list) {
      if (entry is Map) {
        result.add(fromJson(Map<String, dynamic>.from(entry)));
      }
    }
    return result;
  }
}

int? _asInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

String _asStr(dynamic value) {
  if (value is String) return value;
  return '';
}

String? _asOptStr(dynamic value) {
  if (value is String && value.trim().isNotEmpty) return value.trim();
  return null;
}

DateTime? _parseDate(dynamic value) {
  if (value is String && value.trim().isNotEmpty) {
    return DateTime.tryParse(value.trim());
  }
  return null;
}
