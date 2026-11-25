import 'package:dio/dio.dart';

import '../accounts/site_account.dart';
import '../api/e621_api_client.dart';

int _asInt(dynamic value, [int fallback = 0]) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? fallback;
  return fallback;
}

int? _asNullableInt(dynamic value) {
  if (value == null) return null;
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}

String _asString(dynamic value) => value is String ? value : '';

DateTime? _asDateTime(dynamic value) =>
    value is String && value.isNotEmpty ? DateTime.tryParse(value) : null;

/// Normalizes a user-entered tag name into e621/e926 canonical form
/// (trimmed, lowercase, internal whitespace collapsed to underscores).
String normalizeProposalTagName(String raw) {
  final collapsed = raw.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '_');
  return collapsed;
}

/// Tag alias (`antecedent_name` -> `consequent_name`) used to rename or merge
/// tags on e621/e926.
class TagAliasItem {
  const TagAliasItem({
    required this.id,
    required this.antecedentName,
    required this.consequentName,
    required this.status,
    this.reason = '',
    this.creatorId,
    this.approverId,
    this.forumTopicId,
    this.postCount,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final String antecedentName;
  final String consequentName;
  final String status;
  final String reason;
  final int? creatorId;
  final int? approverId;
  final int? forumTopicId;
  final int? postCount;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  bool get isPending => status.toLowerCase() == 'pending';

  factory TagAliasItem.fromJson(Map<String, dynamic> json) {
    return TagAliasItem(
      id: _asInt(json['id']),
      antecedentName: _asString(json['antecedent_name']),
      consequentName: _asString(json['consequent_name']),
      status: _asString(json['status']).isEmpty
          ? 'pending'
          : _asString(json['status']),
      reason: _asString(json['reason']),
      creatorId: _asNullableInt(json['creator_id']),
      approverId: _asNullableInt(json['approver_id']),
      forumTopicId: _asNullableInt(json['forum_topic_id']),
      postCount: _asNullableInt(json['post_count']),
      createdAt: _asDateTime(json['created_at']),
      updatedAt: _asDateTime(json['updated_at']),
    );
  }
}

/// Tag implication (`antecedent_name` automatically adds `consequent_name`)
/// on e621/e926.
class TagImplicationItem {
  const TagImplicationItem({
    required this.id,
    required this.antecedentName,
    required this.consequentName,
    required this.status,
    this.reason = '',
    this.creatorId,
    this.approverId,
    this.forumTopicId,
    this.postCount,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final String antecedentName;
  final String consequentName;
  final String status;
  final String reason;
  final int? creatorId;
  final int? approverId;
  final int? forumTopicId;
  final int? postCount;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  bool get isPending => status.toLowerCase() == 'pending';

  factory TagImplicationItem.fromJson(Map<String, dynamic> json) {
    return TagImplicationItem(
      id: _asInt(json['id']),
      antecedentName: _asString(json['antecedent_name']),
      consequentName: _asString(json['consequent_name']),
      status: _asString(json['status']).isEmpty
          ? 'pending'
          : _asString(json['status']),
      reason: _asString(json['reason']),
      creatorId: _asNullableInt(json['creator_id']),
      approverId: _asNullableInt(json['approver_id']),
      forumTopicId: _asNullableInt(json['forum_topic_id']),
      postCount: _asNullableInt(json['post_count']),
      createdAt: _asDateTime(json['created_at']),
      updatedAt: _asDateTime(json['updated_at']),
    );
  }
}

/// Bulk Update Request (BUR) containing a multi-line script of aliases,
/// implications, category changes, mass updates, or tag nukes.
class BulkUpdateRequestItem {
  const BulkUpdateRequestItem({
    required this.id,
    required this.title,
    required this.script,
    required this.status,
    this.reason = '',
    this.userId,
    this.approverId,
    this.forumTopicId,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final String title;
  final String script;
  final String status;
  final String reason;
  final int? userId;
  final int? approverId;
  final int? forumTopicId;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  bool get isPending => status.toLowerCase() == 'pending';

  factory BulkUpdateRequestItem.fromJson(Map<String, dynamic> json) {
    return BulkUpdateRequestItem(
      id: _asInt(json['id']),
      title: _asString(json['title']),
      script: _asString(json['script']),
      status: _asString(json['status']).isEmpty
          ? 'pending'
          : _asString(json['status']),
      reason: _asString(json['reason']),
      userId: _asNullableInt(json['creator_id'] ?? json['user_id']),
      approverId: _asNullableInt(json['approver_id']),
      forumTopicId: _asNullableInt(json['forum_topic_id']),
      createdAt: _asDateTime(json['created_at']),
      updatedAt: _asDateTime(json['updated_at']),
    );
  }
}

/// Typed native API wrapper for e621/e926 tag proposal workflows:
/// - Tag Aliases (`GET /tag_aliases.json`, `POST /tag_alias_requests.json`, `DELETE /tag_aliases/{id}.json`)
/// - Tag Implications (`GET /tag_implications.json`, `POST /tag_implication_requests.json`, `DELETE /tag_implications/{id}.json`)
/// - Bulk Update Requests (`GET /bulk_update_requests.json`, `POST /bulk_update_requests.json`, `DELETE /bulk_update_requests/{id}.json`)
/// - New Tag Wiki documentation (`POST /wiki_pages.json`)
class TagProposalsApi {
  const TagProposalsApi(this.client);

  final E621ApiClient client;

  Future<List<TagAliasItem>> fetchTagAliases({
    required SiteAccount account,
    String? nameMatches,
    String? status,
    String order = 'updated_at',
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/tag_aliases.json',
      queryParameters: {
        'page': page,
        'limit': limit,
        'search[order]': order,
        if (nameMatches != null && nameMatches.trim().isNotEmpty)
          'search[name_matches]': nameMatches.trim(),
        if (status != null && status.trim().isNotEmpty)
          'search[status]': status.trim(),
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, TagAliasItem.fromJson, wrapperKey: 'tag_aliases');
  }

  Future<void> createTagAliasRequest({
    required SiteAccount account,
    required String antecedentName,
    required String consequentName,
    required String reason,
    bool skipForum = false,
  }) async {
    final fromTag = normalizeProposalTagName(antecedentName);
    final toTag = normalizeProposalTagName(consequentName);
    final cleanReason = reason.trim();
    if (fromTag.isEmpty || toTag.isEmpty) {
      throw const ApiException('Enter both the current tag and target tag.');
    }
    if (fromTag == toTag) {
      throw const ApiException('The two tag names must be different.');
    }
    if (cleanReason.isEmpty) {
      throw const ApiException('Please explain why this tag should be aliased.');
    }

    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/tag_alias_requests.json',
      formData: {
        'tag_alias_request[antecedent_name]': fromTag,
        'tag_alias_request[consequent_name]': toTag,
        'tag_alias_request[reason]': cleanReason,
        'tag_alias_request[skip_forum]': skipForum ? 'true' : 'false',
      },
      authErrorMessage: 'Sign in to submit a tag alias proposal.',
      followRedirects: false,
      acceptRedirectAsSuccess: true,
    );
  }

  Future<void> rejectTagAlias({
    required SiteAccount account,
    required int id,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/tag_aliases/$id.json',
      authErrorMessage: 'Sign in to withdraw this tag alias.',
    );
  }

  Future<List<TagImplicationItem>> fetchTagImplications({
    required SiteAccount account,
    String? nameMatches,
    String? status,
    String order = 'updated_at',
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/tag_implications.json',
      queryParameters: {
        'page': page,
        'limit': limit,
        'search[order]': order,
        if (nameMatches != null && nameMatches.trim().isNotEmpty)
          'search[name_matches]': nameMatches.trim(),
        if (status != null && status.trim().isNotEmpty)
          'search[status]': status.trim(),
      },
      cancelToken: cancelToken,
    );
    return _parseList(
      data,
      TagImplicationItem.fromJson,
      wrapperKey: 'tag_implications',
    );
  }

  Future<void> createTagImplicationRequest({
    required SiteAccount account,
    required String antecedentName,
    required String consequentName,
    required String reason,
    bool skipForum = false,
  }) async {
    final fromTag = normalizeProposalTagName(antecedentName);
    final toTag = normalizeProposalTagName(consequentName);
    final cleanReason = reason.trim();
    if (fromTag.isEmpty || toTag.isEmpty) {
      throw const ApiException('Enter both the child tag and implied tag.');
    }
    if (fromTag == toTag) {
      throw const ApiException('A tag cannot imply itself.');
    }
    if (cleanReason.isEmpty) {
      throw const ApiException(
        'Please explain why this tag implication should be added.',
      );
    }

    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/tag_implication_requests.json',
      formData: {
        'tag_implication_request[antecedent_name]': fromTag,
        'tag_implication_request[consequent_name]': toTag,
        'tag_implication_request[reason]': cleanReason,
        'tag_implication_request[skip_forum]': skipForum ? 'true' : 'false',
      },
      authErrorMessage: 'Sign in to submit a tag implication proposal.',
      followRedirects: false,
      acceptRedirectAsSuccess: true,
    );
  }

  Future<void> rejectTagImplication({
    required SiteAccount account,
    required int id,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/tag_implications/$id.json',
      authErrorMessage: 'Sign in to withdraw this tag implication.',
    );
  }

  Future<List<BulkUpdateRequestItem>> fetchBulkUpdateRequests({
    required SiteAccount account,
    String? titleMatches,
    String? status,
    String order = 'updated_at_desc',
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/bulk_update_requests.json',
      queryParameters: {
        'page': page,
        'limit': limit,
        'search[order]': order,
        if (titleMatches != null && titleMatches.trim().isNotEmpty)
          'search[title_matches]': titleMatches.trim(),
        if (status != null && status.trim().isNotEmpty)
          'search[status]': status.trim(),
      },
      cancelToken: cancelToken,
    );
    return _parseList(
      data,
      BulkUpdateRequestItem.fromJson,
      wrapperKey: 'bulk_update_requests',
    );
  }

  Future<BulkUpdateRequestItem> createBulkUpdateRequest({
    required SiteAccount account,
    required String title,
    required String script,
    required String reason,
    bool skipForum = false,
  }) async {
    final cleanTitle = title.trim();
    final cleanScript = script.trim();
    final cleanReason = reason.trim();
    if (cleanTitle.isEmpty || cleanScript.isEmpty || cleanReason.isEmpty) {
      throw const ApiException(
        'Enter a title, at least one script line, and a reason.',
      );
    }

    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/bulk_update_requests.json',
      formData: {
        'bulk_update_request[title]': cleanTitle,
        'bulk_update_request[script]': cleanScript,
        'bulk_update_request[reason]': cleanReason,
        'bulk_update_request[skip_forum]': skipForum ? 'true' : 'false',
      },
      authErrorMessage: 'Sign in to submit a bulk update request.',
    );
    if (data is Map) {
      return BulkUpdateRequestItem.fromJson(Map<String, dynamic>.from(data));
    }
    return BulkUpdateRequestItem(
      id: 0,
      title: cleanTitle,
      script: cleanScript,
      status: 'pending',
      reason: cleanReason,
    );
  }

  Future<void> rejectBulkUpdateRequest({
    required SiteAccount account,
    required int id,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/bulk_update_requests/$id.json',
      authErrorMessage: 'Sign in to withdraw this bulk update request.',
    );
  }

  /// Creates a wiki page to document a brand-new or undocumented tag via
  /// `POST /wiki_pages.json`.
  Future<void> createTagWikiPage({
    required SiteAccount account,
    required String tagName,
    required String body,
    String editReason = '',
  }) async {
    final cleanTitle = normalizeProposalTagName(tagName);
    final cleanBody = body.trim();
    if (cleanTitle.isEmpty || cleanBody.isEmpty) {
      throw const ApiException('Enter both a tag name and wiki description.');
    }

    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/wiki_pages.json',
      formData: {
        'wiki_page[title]': cleanTitle,
        'wiki_page[body]': cleanBody,
        if (editReason.trim().isNotEmpty)
          'wiki_page[edit_reason]': editReason.trim(),
      },
      authErrorMessage: 'Sign in to create a tag wiki page.',
    );
  }

  List<T> _parseList<T>(
    dynamic data,
    T Function(Map<String, dynamic>) fromJson, {
    String? wrapperKey,
  }) {
    dynamic rawList = data;
    if (data is Map && wrapperKey != null && data[wrapperKey] is List) {
      rawList = data[wrapperKey];
    }
    if (rawList is! List) return const [];
    final results = <T>[];
    for (final item in rawList) {
      if (item is Map<String, dynamic>) {
        results.add(fromJson(item));
      } else if (item is Map) {
        results.add(fromJson(Map<String, dynamic>.from(item)));
      }
    }
    return results;
  }
}
