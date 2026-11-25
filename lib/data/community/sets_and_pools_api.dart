import 'package:dio/dio.dart';

import '../accounts/site_account.dart';
import '../api/e621_api_client.dart';
import '../posts/post_summary.dart';

/// Generates an e621-compatible post set shortname (`[a-z0-9_]`) from a display
/// [name].
String slugifySetShortname(String name) {
  final lowered = name.trim().toLowerCase();
  if (lowered.isEmpty) return '';
  final replaced = lowered
      .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
  if (replaced.length <= 50) return replaced;
  return replaced.substring(0, 50).replaceFirst(RegExp(r'_+$'), '');
}

/// Option returned by `GET /post_sets/for_select.json` representing a set the
/// signed-in user owns or maintains.
class SelectableSetOption {
  const SelectableSetOption({
    required this.id,
    required this.name,
    required this.isOwned,
    required this.isMaintained,
  });

  final int id;
  final String name;
  final bool isOwned;
  final bool isMaintained;

  SelectableSetOption copyWith({
    int? id,
    String? name,
    bool? isOwned,
    bool? isMaintained,
  }) {
    return SelectableSetOption(
      id: id ?? this.id,
      name: name ?? this.name,
      isOwned: isOwned ?? this.isOwned,
      isMaintained: isMaintained ?? this.isMaintained,
    );
  }

  /// Parses `GET /post_sets/for_select.json` (`{Owned: [[name, id], ...],
  /// Maintained: [[name, id], ...]}`) defensively supporting both `[name, id]`
  /// pairs and `{id, name}` maps.
  static List<SelectableSetOption> parseForSelect(dynamic data) {
    final byId = <int, SelectableSetOption>{};
    final order = <int>[];

    void addEntry(
      dynamic raw, {
      required bool owned,
      required bool maintained,
    }) {
      int? id;
      String? name;

      if (raw is List && raw.length >= 2) {
        final first = raw[0];
        final second = raw[1];
        final secondId = _asInt(second);
        final firstName = _asNonEmptyString(first);
        if (secondId != null && secondId > 0 && firstName != null) {
          name = firstName;
          id = secondId;
        } else {
          // Defensive fallback for reversed [id, name] tuples.
          final firstId = _asInt(first);
          final secondName = _asNonEmptyString(second);
          if (firstId != null && firstId > 0 && secondName != null) {
            id = firstId;
            name = secondName;
          }
        }
      } else if (raw is Map) {
        final map = Map<String, dynamic>.from(raw);
        id = _asInt(map['id']);
        name = _asNonEmptyString(map['name']) ??
            _asNonEmptyString(map['shortname']);
      }

      if (id == null || id <= 0 || name == null) return;

      final existing = byId[id];
      if (existing != null) {
        byId[id] = existing.copyWith(
          isOwned: existing.isOwned || owned,
          isMaintained: existing.isMaintained || maintained,
        );
      } else {
        byId[id] = SelectableSetOption(
          id: id,
          name: name,
          isOwned: owned,
          isMaintained: maintained,
        );
        order.add(id);
      }
    }

    if (data is Map) {
      final ownedRaw = data['Owned'] ?? data['owned'];
      if (ownedRaw is List) {
        for (final item in ownedRaw) {
          addEntry(item, owned: true, maintained: false);
        }
      }
      final maintainedRaw = data['Maintained'] ?? data['maintained'];
      if (maintainedRaw is List) {
        for (final item in maintainedRaw) {
          addEntry(item, owned: false, maintained: true);
        }
      }
    } else if (data is List) {
      for (final item in data) {
        addEntry(item, owned: true, maintained: false);
      }
    }

    return [for (final id in order) byId[id]!];
  }
}

/// Full post set model matching the e621 `PostSet` schema.
class PostSetDetail {
  const PostSetDetail({
    required this.id,
    required this.name,
    required this.shortname,
    this.description = '',
    this.isPublic = true,
    this.transferOnDelete = false,
    this.creatorId = 0,
    this.postIds = const [],
    this.postCount = 0,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final String name;
  final String shortname;
  final String description;
  final bool isPublic;
  final bool transferOnDelete;
  final int creatorId;
  final List<int> postIds;
  final int postCount;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  PostSetDetail copyWith({
    int? id,
    String? name,
    String? shortname,
    String? description,
    bool? isPublic,
    bool? transferOnDelete,
    int? creatorId,
    List<int>? postIds,
    int? postCount,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return PostSetDetail(
      id: id ?? this.id,
      name: name ?? this.name,
      shortname: shortname ?? this.shortname,
      description: description ?? this.description,
      isPublic: isPublic ?? this.isPublic,
      transferOnDelete: transferOnDelete ?? this.transferOnDelete,
      creatorId: creatorId ?? this.creatorId,
      postIds: postIds ?? this.postIds,
      postCount: postCount ?? this.postCount,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory PostSetDetail.fromJson(Map<String, dynamic> json) {
    final ids = _parseIntList(json['post_ids']);
    return PostSetDetail(
      id: _asInt(json['id']) ?? 0,
      name: _asString(json['name']),
      shortname: _asString(json['shortname']),
      description: _asString(json['description']),
      isPublic: json['is_public'] != false,
      transferOnDelete: json['transfer_on_delete'] == true,
      creatorId: _asInt(json['creator_id']) ?? 0,
      postIds: List<int>.unmodifiable(ids),
      postCount: _asInt(json['post_count']) ?? ids.length,
      createdAt: _parseDate(json['created_at']),
      updatedAt: _parseDate(json['updated_at']),
    );
  }
}

/// Full pool model matching the e621 `Pool` schema.
class PoolDetailItem {
  const PoolDetailItem({
    required this.id,
    required this.name,
    this.description = '',
    this.category = 'series',
    this.isActive = true,
    this.postIds = const [],
    this.postCount = 0,
    this.creatorId = 0,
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
  final int postCount;
  final int creatorId;
  final String? creatorName;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  /// Human-readable name with underscores converted to spaces.
  String get displayName => name.replaceAll('_', ' ');

  /// Total page count using [postIds] when populated, otherwise [postCount].
  int get totalPages => postIds.isNotEmpty ? postIds.length : postCount;

  /// 0-based index of [postId] inside [postIds], or `-1` if absent.
  int indexOfPost(int postId) => postIds.indexOf(postId);

  /// 1-based page number of [postId] inside [postIds], or `null` if absent.
  int? pageNumberFor(int postId) {
    final idx = indexOfPost(postId);
    return idx >= 0 ? idx + 1 : null;
  }

  /// Previous post ID before [postId] in pool order, or `null` on page 1/absent.
  int? previousPostId(int postId) {
    final idx = indexOfPost(postId);
    if (idx <= 0) return null;
    return postIds[idx - 1];
  }

  /// Next post ID after [postId] in pool order, or `null` on the last page/absent.
  int? nextPostId(int postId) {
    final idx = indexOfPost(postId);
    if (idx < 0 || idx + 1 >= postIds.length) return null;
    return postIds[idx + 1];
  }

  PoolDetailItem copyWith({
    int? id,
    String? name,
    String? description,
    String? category,
    bool? isActive,
    List<int>? postIds,
    int? postCount,
    int? creatorId,
    String? creatorName,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return PoolDetailItem(
      id: id ?? this.id,
      name: name ?? this.name,
      description: description ?? this.description,
      category: category ?? this.category,
      isActive: isActive ?? this.isActive,
      postIds: postIds ?? this.postIds,
      postCount: postCount ?? this.postCount,
      creatorId: creatorId ?? this.creatorId,
      creatorName: creatorName ?? this.creatorName,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory PoolDetailItem.fromJson(Map<String, dynamic> json) {
    final ids = _parseIntList(json['post_ids']);
    return PoolDetailItem(
      id: _asInt(json['id']) ?? 0,
      name: _asString(json['name']),
      description: _asString(json['description']),
      category: _asNonEmptyString(json['category']) ?? 'series',
      isActive: json['is_active'] != false,
      postIds: List<int>.unmodifiable(ids),
      postCount: _asInt(json['post_count']) ?? ids.length,
      creatorId: _asInt(json['creator_id']) ?? 0,
      creatorName: _asNonEmptyString(json['creator_name']),
      createdAt: _parseDate(json['created_at']),
      updatedAt: _parseDate(json['updated_at']),
    );
  }
}

/// Pool revision entry matching the e621 `PoolVersion` schema.
class PoolVersionItem {
  const PoolVersionItem({
    required this.id,
    required this.poolId,
    required this.name,
    this.nameChanged = false,
    this.description = '',
    this.descriptionChanged = false,
    this.addedPostIds = const [],
    this.removedPostIds = const [],
    this.postIds = const [],
    this.updaterId = 0,
    this.updaterName,
    this.version = 1,
    this.updatedAt,
  });

  final int id;
  final int poolId;
  final String name;
  final bool nameChanged;
  final String description;
  final bool descriptionChanged;
  final List<int> addedPostIds;
  final List<int> removedPostIds;
  final List<int> postIds;
  final int updaterId;
  final String? updaterName;
  final int version;
  final DateTime? updatedAt;

  String get displayName => name.replaceAll('_', ' ');

  factory PoolVersionItem.fromJson(Map<String, dynamic> json) {
    return PoolVersionItem(
      id: _asInt(json['id']) ?? 0,
      poolId: _asInt(json['pool_id']) ?? 0,
      name: _asString(json['name']),
      nameChanged: json['name_changed'] == true,
      description: _asString(json['description']),
      descriptionChanged: json['description_changed'] == true,
      addedPostIds: List<int>.unmodifiable(_parseIntList(json['added_post_ids'])),
      removedPostIds: List<int>.unmodifiable(
        _parseIntList(json['removed_post_ids']),
      ),
      postIds: List<int>.unmodifiable(_parseIntList(json['post_ids'])),
      updaterId: _asInt(json['updater_id']) ?? 0,
      updaterName: _asNonEmptyString(json['updater_name']),
      version: _asInt(json['version']) ?? 1,
      updatedAt: _parseDate(json['updated_at']) ?? _parseDate(json['created_at']),
    );
  }
}

/// Recent pool quick-pick option from `GET /pool_element/recent.json`.
class RecentPoolOption {
  const RecentPoolOption({required this.id, required this.name});

  final int id;
  final String name;

  String get displayName => name.replaceAll('_', ' ');

  factory RecentPoolOption.fromJson(Map<String, dynamic> json) {
    return RecentPoolOption(
      id: _asInt(json['id']) ?? 0,
      name: _asString(json['name']),
    );
  }
}

/// User who favorited a post, parsed from `GET /posts/{id}/favorites.json`
/// (`MinimalUser` or `User`).
class PostFavoriterUser {
  const PostFavoriterUser({
    required this.id,
    required this.name,
    required this.level,
    required this.levelString,
    this.avatarId,
    this.favoriteCount,
  });

  final int id;
  final String name;
  final int level;
  final String levelString;
  final int? avatarId;
  final int? favoriteCount;

  factory PostFavoriterUser.fromJson(Map<String, dynamic> json) {
    final levelStr = _asNonEmptyString(json['level_string']) ?? 'Member';
    final parsedLevel = _asInt(json['level']) ?? _inferUserLevel(levelStr);
    return PostFavoriterUser(
      id: _asInt(json['id']) ?? 0,
      name: _asString(json['name']),
      level: parsedLevel,
      levelString: levelStr,
      avatarId: _asInt(json['avatar_id']),
      favoriteCount: _asInt(json['favorite_count']),
    );
  }
}

/// Typed native API wrapper for full Post Sets management, Pool management &
/// history, Favorites index, and Post Favoriters inspection.
class SetsAndPoolsApi {
  const SetsAndPoolsApi(this.client);

  final E621ApiClient client;

  // ---------------------------------------------------------------------------
  // Post Sets
  // ---------------------------------------------------------------------------

  /// Lists sets owned or maintained by the signed-in user for picker menus via
  /// `GET /post_sets/for_select.json`.
  Future<List<SelectableSetOption>> fetchSetsForSelect({
    required SiteAccount account,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/post_sets/for_select.json',
      requireAuth: true,
      authErrorMessage: 'Sign in to manage post sets.',
      cancelToken: cancelToken,
    );
    return SelectableSetOption.parseForSelect(data);
  }

  /// Fetches a single post set by [setId] via `GET /post_sets/{id}.json`.
  Future<PostSetDetail> fetchSetById({
    required SiteAccount account,
    required int setId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/post_sets/$setId.json',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return PostSetDetail.fromJson(Map<String, dynamic>.from(data));
    }
    throw ApiException('Post set #$setId not found.', statusCode: 404);
  }

  /// Fetches post sets that currently contain [postId] via
  /// `GET /post_sets.json?search[post_id]={postId}`.
  Future<List<PostSetDetail>> fetchSetsContainingPost({
    required SiteAccount account,
    required int postId,
    int limit = 100,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/post_sets.json',
      queryParameters: {'search[post_id]': postId, 'limit': limit},
      cancelToken: cancelToken,
    );
    return _parseList(data, PostSetDetail.fromJson);
  }

  /// Creates a new post set via `POST /post_sets.json`.
  Future<PostSetDetail> createSet({
    required SiteAccount account,
    required String name,
    required String shortname,
    String description = '',
    bool isPublic = true,
    bool transferOnDelete = false,
    CancelToken? cancelToken,
  }) async {
    final trimmedName = name.trim();
    final trimmedShortname = shortname.trim();
    if (trimmedName.isEmpty) {
      throw const ApiException('Enter a set name.');
    }
    if (trimmedShortname.isEmpty) {
      throw const ApiException('Enter a set shortname.');
    }

    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/post_sets.json',
      formData: {
        'post_set[name]': trimmedName,
        'post_set[shortname]': trimmedShortname,
        'post_set[description]': description.trim(),
        'post_set[is_public]': isPublic ? 'true' : 'false',
        'post_set[transfer_on_delete]': transferOnDelete ? 'true' : 'false',
      },
      authErrorMessage: 'Sign in to create post sets.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return PostSetDetail.fromJson(Map<String, dynamic>.from(data));
    }
    throw const ApiException('Unexpected response while creating post set.');
  }

  /// Updates an existing post set via `PATCH /post_sets/{id}.json`.
  Future<PostSetDetail?> updateSet({
    required SiteAccount account,
    required int setId,
    String? name,
    String? shortname,
    String? description,
    bool? isPublic,
    bool? transferOnDelete,
    CancelToken? cancelToken,
  }) async {
    final payload = <String, dynamic>{
      if (name != null) 'post_set[name]': name.trim(),
      if (shortname != null) 'post_set[shortname]': shortname.trim(),
      'post_set[description]': ?description,
      if (isPublic != null) 'post_set[is_public]': isPublic ? 'true' : 'false',
      if (transferOnDelete != null)
        'post_set[transfer_on_delete]': transferOnDelete ? 'true' : 'false',
    };
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'PATCH',
      path: '/post_sets/$setId.json',
      formData: payload,
      authErrorMessage: 'Sign in to edit post sets.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return PostSetDetail.fromJson(Map<String, dynamic>.from(data));
    }
    return null;
  }

  /// Permanently deletes a post set via `DELETE /post_sets/{id}.json`.
  Future<void> deleteSet({
    required SiteAccount account,
    required int setId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/post_sets/$setId.json',
      authErrorMessage: 'Sign in to delete post sets.',
      cancelToken: cancelToken,
    );
  }

  /// Adds one or more [postIds] to [setId] via
  /// `POST /post_sets/{id}/add_posts.json` with form array `post_ids[]`.
  Future<PostSetDetail?> addPostsToSet({
    required SiteAccount account,
    required int setId,
    required List<int> postIds,
    CancelToken? cancelToken,
  }) async {
    final cleanIds = _dedupePositiveIds(postIds);
    if (cleanIds.isEmpty) {
      throw const ApiException('Select at least one post to add.');
    }
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/post_sets/$setId/add_posts.json',
      formData: _encodePostIdsArrayForm(cleanIds),
      authErrorMessage: 'Sign in to add posts to sets.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return PostSetDetail.fromJson(Map<String, dynamic>.from(data));
    }
    return null;
  }

  /// Removes one or more [postIds] from [setId] via
  /// `POST /post_sets/{id}/remove_posts.json` with form array `post_ids[]`.
  Future<PostSetDetail?> removePostsFromSet({
    required SiteAccount account,
    required int setId,
    required List<int> postIds,
    CancelToken? cancelToken,
  }) async {
    final cleanIds = _dedupePositiveIds(postIds);
    if (cleanIds.isEmpty) {
      throw const ApiException('Select at least one post to remove.');
    }
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/post_sets/$setId/remove_posts.json',
      formData: _encodePostIdsArrayForm(cleanIds),
      authErrorMessage: 'Sign in to remove posts from sets.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return PostSetDetail.fromJson(Map<String, dynamic>.from(data));
    }
    return null;
  }

  /// Replaces the exact ordered list of posts in [setId] via
  /// `POST /post_sets/{id}/update_posts.json` (`post_set[post_ids_string]`).
  Future<PostSetDetail?> updateSetPosts({
    required SiteAccount account,
    required int setId,
    required List<int> postIds,
    CancelToken? cancelToken,
  }) async {
    final cleanIds = _dedupePositiveIds(postIds);
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/post_sets/$setId/update_posts.json',
      formData: {'post_set[post_ids_string]': cleanIds.join(' ')},
      authErrorMessage: 'Sign in to update posts in this set.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return PostSetDetail.fromJson(Map<String, dynamic>.from(data));
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Pools
  // ---------------------------------------------------------------------------

  /// Fetches a single pool by [poolId] via `GET /pools/{id}.json`.
  Future<PoolDetailItem> fetchPoolById({
    required SiteAccount account,
    required int poolId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/pools/$poolId.json',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return PoolDetailItem.fromJson(Map<String, dynamic>.from(data));
    }
    throw ApiException('Pool #$poolId not found.', statusCode: 404);
  }

  /// Batch-fetches pools by ID via `GET /pools.json?search[id]=...` in chunks
  /// of up to 100 IDs per request.
  Future<List<PoolDetailItem>> fetchPoolsByIds({
    required SiteAccount account,
    required Iterable<int> poolIds,
    CancelToken? cancelToken,
  }) async {
    final unique = <int>[];
    final seen = <int>{};
    for (final id in poolIds) {
      if (id > 0 && seen.add(id)) {
        unique.add(id);
      }
    }
    if (unique.isEmpty) return const [];

    final pools = <PoolDetailItem>[];
    const chunkSize = 100;
    for (var i = 0; i < unique.length; i += chunkSize) {
      if (cancelToken?.isCancelled == true) break;
      final end = (i + chunkSize).clamp(0, unique.length);
      final chunk = unique.sublist(i, end);
      final data = await client.getEndpointJson(
        account: account,
        path: '/pools.json',
        queryParameters: {
          'search[id]': chunk.join(','),
          'limit': chunk.length,
        },
        cancelToken: cancelToken,
      );
      final rawList = data is List
          ? data
          : (data is Map && data['pools'] is List
                ? data['pools'] as List
                : const []);
      for (final item in rawList) {
        if (item is Map) {
          pools.add(PoolDetailItem.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }
    return pools;
  }

  /// Searches pools by name via `GET /pools.json?search[name_matches]=...`.
  Future<List<PoolDetailItem>> searchPools({
    required SiteAccount account,
    required String nameMatches,
    int limit = 15,
    CancelToken? cancelToken,
  }) async {
    final trimmed = nameMatches.trim();
    if (trimmed.isEmpty) return const [];
    final data = await client.getEndpointJson(
      account: account,
      path: '/pools.json',
      queryParameters: {
        'search[name_matches]': trimmed,
        'limit': limit,
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, PoolDetailItem.fromJson);
  }

  /// Creates a new pool via `POST /pools.json`.
  Future<PoolDetailItem> createPool({
    required SiteAccount account,
    required String name,
    String description = '',
    String category = 'series',
    bool isActive = true,
    List<int> postIds = const [],
    CancelToken? cancelToken,
  }) async {
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) {
      throw const ApiException('Enter a pool name.');
    }
    final cleanIds = _dedupePositiveIds(postIds);
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/pools.json',
      formData: {
        'pool[name]': trimmedName,
        if (description.trim().isNotEmpty)
          'pool[description]': description.trim(),
        'pool[category]': category,
        'pool[is_active]': isActive ? 'true' : 'false',
        if (cleanIds.isNotEmpty) 'pool[post_ids_string]': cleanIds.join(' '),
      },
      authErrorMessage: 'Sign in to create pools.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return PoolDetailItem.fromJson(Map<String, dynamic>.from(data));
    }
    throw const ApiException('Unexpected response while creating pool.');
  }

  /// Updates an existing pool via `PATCH /pools/{id}.json`.
  Future<void> updatePool({
    required SiteAccount account,
    required int poolId,
    String? name,
    String? description,
    String? category,
    bool? isActive,
    List<int>? postIds,
    CancelToken? cancelToken,
  }) async {
    final payload = <String, dynamic>{
      if (name != null) 'pool[name]': name.trim(),
      'pool[description]': ?description,
      'pool[category]': ?category,
      if (isActive != null) 'pool[is_active]': isActive ? 'true' : 'false',
      if (postIds != null)
        'pool[post_ids_string]': _dedupePositiveIds(postIds).join(' '),
    };
    await client.mutateEndpointJson(
      account: account,
      method: 'PATCH',
      path: '/pools/$poolId.json',
      formData: payload,
      authErrorMessage: 'Sign in to edit pools.',
      cancelToken: cancelToken,
    );
  }

  /// Adds [postId] to a pool identified by [poolId] or [poolName] via
  /// `POST /pool_element.json`.
  Future<PoolDetailItem?> addPostToPool({
    required SiteAccount account,
    required int postId,
    int? poolId,
    String? poolName,
    CancelToken? cancelToken,
  }) async {
    final trimmedName = poolName?.trim() ?? '';
    if ((poolId == null || poolId <= 0) && trimmedName.isEmpty) {
      throw const ApiException('Provide a pool ID or pool name.');
    }
    final data = await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/pool_element.json',
      formData: {
        'post_id': '$postId',
        if (poolId != null && poolId > 0) 'pool_id': '$poolId',
        if (trimmedName.isNotEmpty) 'pool_name': trimmedName,
      },
      authErrorMessage: 'Sign in to add posts to pools.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      return PoolDetailItem.fromJson(Map<String, dynamic>.from(data));
    }
    return null;
  }

  /// Removes [postId] from a pool identified by [poolId] or [poolName] via
  /// `DELETE /pool_element.json`.
  Future<void> removePostFromPool({
    required SiteAccount account,
    required int postId,
    int? poolId,
    String? poolName,
    CancelToken? cancelToken,
  }) async {
    final trimmedName = poolName?.trim() ?? '';
    if ((poolId == null || poolId <= 0) && trimmedName.isEmpty) {
      throw const ApiException('Provide a pool ID or pool name.');
    }
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/pool_element.json',
      formData: {
        'post_id': '$postId',
        if (poolId != null && poolId > 0) 'pool_id': '$poolId',
        if (trimmedName.isNotEmpty) 'pool_name': trimmedName,
      },
      authErrorMessage: 'Sign in to remove posts from pools.',
      cancelToken: cancelToken,
    );
  }

  /// Lists recently modified pools for quick-add via
  /// `GET /pool_element/recent.json`.
  Future<List<RecentPoolOption>> fetchRecentPools({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/pool_element/recent.json',
      queryParameters: {'post_id': postId},
      requireAuth: true,
      authErrorMessage: 'Sign in to view recent pools.',
      cancelToken: cancelToken,
    );
    return _parseList(data, RecentPoolOption.fromJson)
        .where((entry) => entry.id > 0 && entry.name.isNotEmpty)
        .toList(growable: false);
  }

  /// Fetches chronological revision history for [poolId] via
  /// `GET /pool_versions.json?search[pool_id]={poolId}`.
  Future<List<PoolVersionItem>> fetchPoolVersions({
    required SiteAccount account,
    required int poolId,
    int page = 1,
    int limit = 30,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/pool_versions.json',
      queryParameters: {
        'search[pool_id]': poolId,
        'page': page,
        'limit': limit,
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, PoolVersionItem.fromJson);
  }

  /// Reverts [poolId] to [versionId] via
  /// `PUT /pools/{poolId}/revert.json?version_id={versionId}`.
  Future<void> revertPool({
    required SiteAccount account,
    required int poolId,
    required int versionId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'PUT',
      path: '/pools/$poolId/revert.json',
      queryParameters: {'version_id': versionId},
      authErrorMessage: 'Sign in to revert pool revisions.',
      cancelToken: cancelToken,
    );
  }

  /// Permanently deletes [poolId] via `DELETE /pools/{id}.json` (Staff+ only).
  Future<void> deletePool({
    required SiteAccount account,
    required int poolId,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'DELETE',
      path: '/pools/$poolId.json',
      authErrorMessage: 'Sign in as Staff+ to delete pools.',
      cancelToken: cancelToken,
    );
  }

  // ---------------------------------------------------------------------------
  // Favorites
  // ---------------------------------------------------------------------------

  /// Fetches the signed-in user's favorites in extended mode via
  /// `GET /favorites.json?mode=extended`.
  Future<List<PostSummary>> fetchFavorites({
    required SiteAccount account,
    int page = 1,
    int limit = 100,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/favorites.json',
      queryParameters: {
        'mode': 'extended',
        'page': page,
        'limit': limit,
      },
      requireAuth: true,
      authErrorMessage: 'Sign in to view your favorites.',
      cancelToken: cancelToken,
    );
    return PostSummary.parseList(data);
  }

  /// Fetches the paginated list of users who favorited [postId] via
  /// `GET /posts/{postId}/favorites.json`.
  Future<List<PostFavoriterUser>> fetchPostFavoriters({
    required SiteAccount account,
    required int postId,
    int page = 1,
    int limit = 60,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/posts/$postId/favorites.json',
      queryParameters: {
        'page': page,
        'limit': limit,
      },
      cancelToken: cancelToken,
    );
    return _parseList(data, PostFavoriterUser.fromJson);
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  static List<int> _dedupePositiveIds(List<int> ids) {
    final seen = <int>{};
    final result = <int>[];
    for (final id in ids) {
      if (id > 0 && seen.add(id)) {
        result.add(id);
      }
    }
    return result;
  }

  static String _encodePostIdsArrayForm(List<int> postIds) {
    final encodedKey = Uri.encodeQueryComponent('post_ids[]');
    return postIds.map((id) => '$encodedKey=$id').join('&');
  }

  static List<T> _parseList<T>(
    dynamic data,
    T Function(Map<String, dynamic>) fromJson,
  ) {
    if (data is! List) return const [];
    final out = <T>[];
    for (final item in data) {
      if (item is Map<String, dynamic>) {
        out.add(fromJson(item));
      } else if (item is Map) {
        out.add(fromJson(Map<String, dynamic>.from(item)));
      }
    }
    return out;
  }
}

int? _asInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

String _asString(dynamic value) {
  if (value is String) return value;
  return '';
}

String? _asNonEmptyString(dynamic value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

DateTime? _parseDate(dynamic value) {
  if (value is! String || value.trim().isEmpty) return null;
  return DateTime.tryParse(value.trim());
}

List<int> _parseIntList(dynamic raw) {
  if (raw is! List) return const [];
  final out = <int>[];
  for (final item in raw) {
    final parsed = _asInt(item);
    if (parsed != null && parsed > 0) {
      out.add(parsed);
    }
  }
  return out;
}

int _inferUserLevel(String levelString) {
  switch (levelString.trim().toLowerCase()) {
    case 'anonymous':
      return 0;
    case 'blocked':
      return 10;
    case 'member':
      return 20;
    case 'privileged':
      return 30;
    case 'former staff':
      return 40;
    case 'staff':
      return 50;
    case 'janitor':
      return 60;
    case 'moderator':
      return 70;
    case 'admin':
      return 80;
    default:
      return 20;
  }
}
