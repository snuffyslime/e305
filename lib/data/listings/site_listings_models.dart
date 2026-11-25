/// Data models for all 12 e621/e926 Site Map Listing sections:
/// Saved Searches, Post Events, Artists, Tags, Notes, Sets, Comments, Blips,
/// Users, Bans, Wiki Pages, and DMails.
library;

/// 1. Saved Search (`GET /saved_searches.json`).
class SavedSearchItem {
  const SavedSearchItem({
    required this.id,
    required this.query,
    this.name = '',
    this.isTracked = false,
    this.isSubscription = false,
    this.tagCount,
    this.newCount = 0,
  });

  /// Prefix for overflow single-tag OR buckets managed by `e305` Followed Tags
  /// once e621's 500-tag official subscription cap is full.
  static const String managedFollowedTagsPrefix = 'e305_followed_tags_';

  /// Prefix for combined multi-tag AND rules (like `"fox paws"`) managed by
  /// `e305` Followed Tags in Server sync mode.
  static const String managedFollowedRulePrefix = 'e305_followed_rule_';

  final int id;
  final String query;
  final String name;
  final bool isTracked;

  /// `true` for e621's built-in read-only `subscriptions` saved search that
  /// mirrors the user's official `/tag_subscriptions.json` tags.
  final bool isSubscription;

  /// Present on e621's built-in `subscriptions` saved search.
  final int? tagCount;
  final int newCount;

  /// Whether this saved search is managed by `e305` Followed Tags (either a
  /// combined-rule search or an overflow single-tag chunk beyond 500 tags).
  bool get isManagedFollowedSearch =>
      name.startsWith(managedFollowedTagsPrefix) ||
      name.startsWith(managedFollowedRulePrefix);

  /// Whether this saved search represents followed tags (either e621's built-in
  /// `subscriptions` search or an `e305`-managed followed-tags search).
  bool get isFollowedTagsBacked => isSubscription || isManagedFollowedSearch;

  /// Query string to run when opening this saved search in the post feed.
  String get effectiveSearchQuery =>
      isSubscription ? 'search:subscriptions' : query;

  String get displayTitle {
    if (isSubscription) {
      return name.isNotEmpty ? name : 'subscriptions';
    }
    return name.isNotEmpty ? name : query;
  }

  factory SavedSearchItem.fromJson(Map<String, dynamic> json) =>
      SavedSearchItem(
        id: _asInt(json['id']) ?? 0,
        query: _asStr(json['query']),
        name: _asStr(json['name']),
        isTracked: json['is_tracked'] == true,
        isSubscription: json['is_subscription'] == true,
        tagCount: _asInt(json['tag_count']),
        newCount: _asInt(json['new_count']) ?? 0,
      );
}

/// 2. Post Event (`GET /post_events.json`).
class PostEventItem {
  const PostEventItem({
    required this.id,
    required this.postId,
    required this.action,
    this.creatorName,
    this.creatorId,
    this.extraData = const {},
    this.createdAt,
  });

  final int id;
  final int postId;
  final String action;
  final String? creatorName;
  final int? creatorId;
  final Map<String, dynamic> extraData;
  final DateTime? createdAt;

  factory PostEventItem.fromJson(Map<String, dynamic> json) => PostEventItem(
    id: _asInt(json['id']) ?? 0,
    postId: _asInt(json['post_id']) ?? 0,
    action: _asStr(json['action']),
    creatorName: _asOptStr(json['creator_name']),
    creatorId: _asInt(json['creator_id']),
    extraData: json['extra_data'] is Map
        ? Map<String, dynamic>.from(json['extra_data'] as Map)
        : const {},
    createdAt: _parseDate(json['created_at']),
  );
}

/// 3. Artist (`GET /artists.json`).
class ArtistItem {
  const ArtistItem({
    required this.id,
    required this.name,
    this.otherNames = const [],
    this.groupName = '',
    this.urls = const [],
    this.notes = '',
    this.isLocked = false,
    this.linkedUserId,
  });

  final int id;
  final String name;
  final List<String> otherNames;
  final String groupName;
  final List<String> urls;
  final String notes;
  final bool isLocked;
  final int? linkedUserId;

  factory ArtistItem.fromJson(Map<String, dynamic> json) {
    final otherNames = <String>[
      if (json['other_names'] is List)
        for (final n in (json['other_names'] as List))
          if ('$n'.trim().isNotEmpty) '$n'.trim(),
    ];
    final urls = <String>[];
    if (json['urls'] is List) {
      for (final u in (json['urls'] as List)) {
        if (u is Map && u['url'] is String) {
          final isActive = u['is_active'] != false;
          final raw = (u['url'] as String).trim();
          if (raw.isNotEmpty) urls.add(isActive ? raw : '-$raw');
        } else if (u is String && u.trim().isNotEmpty) {
          urls.add(u.trim());
        }
      }
    }
    return ArtistItem(
      id: _asInt(json['id']) ?? 0,
      name: _asStr(json['name']),
      otherNames: otherNames,
      groupName: _asStr(json['group_name']),
      urls: urls,
      notes: _asStr(json['notes']),
      isLocked: json['is_locked'] == true,
      linkedUserId: _asInt(json['linked_user_id']),
    );
  }
}

/// 4. Tag Listing (`GET /tags.json`).
class TagListingItem {
  const TagListingItem({
    required this.id,
    required this.name,
    required this.category,
    required this.postCount,
    this.isLocked = false,
  });

  final int id;
  final String name;
  final int category;
  final int postCount;
  final bool isLocked;

  factory TagListingItem.fromJson(Map<String, dynamic> json) => TagListingItem(
    id: _asInt(json['id']) ?? 0,
    name: _asStr(json['name']),
    category: _asInt(json['category']) ?? 0,
    postCount: _asInt(json['post_count']) ?? 0,
    isLocked: json['is_locked'] == true,
  );
}

/// 5. Post Note (`GET /notes.json`).
class PostNoteItem {
  const PostNoteItem({
    required this.id,
    required this.postId,
    required this.body,
    this.x = 0,
    this.y = 0,
    this.width = 0,
    this.height = 0,
    this.isActive = true,
    this.creatorName,
    this.createdAt,
  });

  final int id;
  final int postId;
  final String body;
  final int x;
  final int y;
  final int width;
  final int height;
  final bool isActive;
  final String? creatorName;
  final DateTime? createdAt;

  factory PostNoteItem.fromJson(Map<String, dynamic> json) => PostNoteItem(
    id: _asInt(json['id']) ?? 0,
    postId: _asInt(json['post_id']) ?? 0,
    body: _asStr(json['body']),
    x: _asInt(json['x']) ?? 0,
    y: _asInt(json['y']) ?? 0,
    width: _asInt(json['width']) ?? 0,
    height: _asInt(json['height']) ?? 0,
    isActive: json['is_active'] != false,
    creatorName: _asOptStr(json['creator_name']),
    createdAt: _parseDate(json['created_at']),
  );
}

/// 6. Post Set (`GET /post_sets.json`).
class PostSetItem {
  const PostSetItem({
    required this.id,
    required this.name,
    required this.shortname,
    this.description = '',
    this.isPublic = true,
    this.postCount = 0,
    this.postIds = const [],
    this.creatorId,
    this.creatorName,
    this.updatedAt,
  });

  final int id;
  final String name;
  final String shortname;
  final String description;
  final bool isPublic;
  final int postCount;
  final List<int> postIds;
  final int? creatorId;
  final String? creatorName;
  final DateTime? updatedAt;

  factory PostSetItem.fromJson(Map<String, dynamic> json) {
    final ids = <int>[
      if (json['post_ids'] is List)
        for (final v in (json['post_ids'] as List))
          if (_asInt(v) != null && _asInt(v)! > 0) _asInt(v)!,
    ];
    return PostSetItem(
      id: _asInt(json['id']) ?? 0,
      name: _asStr(json['name']),
      shortname: _asStr(json['shortname']),
      description: _asStr(json['description']),
      isPublic: json['is_public'] != false,
      postCount: _asInt(json['post_count']) ?? ids.length,
      postIds: ids,
      creatorId: _asInt(json['creator_id']),
      creatorName: _asOptStr(json['creator_name']),
      updatedAt: _parseDate(json['updated_at']),
    );
  }
}

/// 7. Post Comment (`GET /comments.json?group_by=comment`).
class CommentItem {
  const CommentItem({
    required this.id,
    required this.postId,
    required this.body,
    this.score = 0,
    this.creatorId,
    this.creatorName,
    this.isSticky = false,
    this.isHidden = false,
    this.warningType,
    this.createdAt,
  });

  final int id;
  final int postId;
  final String body;
  final int score;
  final int? creatorId;
  final String? creatorName;
  final bool isSticky;
  final bool isHidden;
  final String? warningType;
  final DateTime? createdAt;

  factory CommentItem.fromJson(Map<String, dynamic> json) => CommentItem(
    id: _asInt(json['id']) ?? 0,
    postId: _asInt(json['post_id']) ?? 0,
    body: _asStr(json['body']),
    score: _asInt(json['score']) ?? 0,
    creatorId: _asInt(json['creator_id']),
    creatorName: _asOptStr(json['creator_name']),
    isSticky: json['is_sticky'] == true,
    isHidden: json['is_hidden'] == true,
    warningType: _asOptStr(json['warning_type']),
    createdAt: _parseDate(json['created_at']),
  );
}

/// 8. Blip (`GET /blips.json`).
class BlipItem {
  const BlipItem({
    required this.id,
    required this.body,
    this.creatorId,
    this.creatorName,
    this.responseTo,
    this.isHidden = false,
    this.warningType,
    this.createdAt,
  });

  final int id;
  final String body;
  final int? creatorId;
  final String? creatorName;
  final int? responseTo;
  final bool isHidden;
  final String? warningType;
  final DateTime? createdAt;

  factory BlipItem.fromJson(Map<String, dynamic> json) => BlipItem(
    id: _asInt(json['id']) ?? 0,
    body: _asStr(json['body']),
    creatorId: _asInt(json['creator_id']),
    creatorName: _asOptStr(json['creator_name']),
    responseTo: _asInt(json['response_to']),
    isHidden: json['is_hidden'] == true,
    warningType: _asOptStr(json['warning_type']),
    createdAt: _parseDate(json['created_at']),
  );
}

/// 9. User Profile Listing (`GET /users.json`).
class UserListingItem {
  const UserListingItem({
    required this.id,
    required this.name,
    this.level = 20,
    this.levelString = 'Member',
    this.postUploadCount = 0,
    this.postUpdateCount = 0,
    this.favoriteCount = 0,
    this.avatarId,
    this.isBanned = false,
    this.createdAt,
  });

  final int id;
  final String name;
  final int level;
  final String levelString;
  final int postUploadCount;
  final int postUpdateCount;
  final int favoriteCount;
  final int? avatarId;
  final bool isBanned;
  final DateTime? createdAt;

  factory UserListingItem.fromJson(Map<String, dynamic> json) =>
      UserListingItem(
        id: _asInt(json['id']) ?? 0,
        name: _asStr(json['name']),
        level: _asInt(json['level']) ?? 20,
        levelString: _asOptStr(json['level_string']) ?? 'Member',
        postUploadCount: _asInt(json['post_upload_count']) ?? 0,
        postUpdateCount: _asInt(json['post_update_count']) ?? 0,
        favoriteCount: _asInt(json['favorite_count']) ?? 0,
        avatarId: _asInt(json['avatar_id']),
        isBanned: json['is_banned'] == true,
        createdAt: _parseDate(json['created_at']),
      );
}

/// 10. Ban Record (`GET /bans.json`).
class BanItem {
  const BanItem({
    required this.id,
    required this.userId,
    this.userName,
    this.bannerName,
    required this.reason,
    this.durationDays,
    this.expiresAt,
    this.createdAt,
  });

  final int id;
  final int userId;
  final String? userName;
  final String? bannerName;
  final String reason;
  final int? durationDays;
  final DateTime? expiresAt;
  final DateTime? createdAt;

  bool get isPermanent => durationDays == null || durationDays! < 0 || expiresAt == null;
  bool get isExpired =>
      expiresAt != null && expiresAt!.isBefore(DateTime.now().toUtc());

  factory BanItem.fromJson(Map<String, dynamic> json) => BanItem(
    id: _asInt(json['id']) ?? 0,
    userId: _asInt(json['user_id']) ?? 0,
    userName: _asOptStr(json['user_name']),
    bannerName: _asOptStr(json['banner_name']),
    reason: _asStr(json['reason']),
    durationDays: _asInt(json['duration']),
    expiresAt: _parseDate(json['expires_at']),
    createdAt: _parseDate(json['created_at']),
  );
}

/// 11. Full Wiki Page (`GET /wiki_pages.json` / `GET /wiki_pages/{id}.json`).
class WikiArticle {
  const WikiArticle({
    required this.id,
    required this.title,
    required this.body,
    this.otherNames = const [],
    this.categoryName,
    this.isLocked = false,
    this.isDeleted = false,
    this.parent,
    this.updatedAt,
  });

  final int id;
  final String title;
  final String body;
  final List<String> otherNames;
  final String? categoryName;
  final bool isLocked;
  final bool isDeleted;
  final String? parent;
  final DateTime? updatedAt;

  String get displayTitle => title.replaceAll('_', ' ');

  factory WikiArticle.fromJson(Map<String, dynamic> json) => WikiArticle(
    id: _asInt(json['id']) ?? 0,
    title: _asStr(json['title']),
    body: _asStr(json['body']),
    otherNames: [
      if (json['other_names'] is List)
        for (final n in (json['other_names'] as List))
          if ('$n'.trim().isNotEmpty) '$n'.trim(),
    ],
    categoryName: _asOptStr(json['category_name']),
    isLocked: json['is_locked'] == true,
    isDeleted: json['is_deleted'] == true,
    parent: _asOptStr(json['parent']),
    updatedAt: _parseDate(json['updated_at']),
  );
}

/// 12. Direct Mail (`GET /dmails.json`).
class DMailItem {
  const DMailItem({
    required this.id,
    required this.title,
    required this.body,
    this.fromId,
    this.fromName,
    this.toId,
    this.toName,
    this.isRead = false,
    this.isDeleted = false,
    this.createdAt,
  });

  final int id;
  final String title;
  final String body;
  final int? fromId;
  final String? fromName;
  final int? toId;
  final String? toName;
  final bool isRead;
  final bool isDeleted;
  final DateTime? createdAt;

  DMailItem copyWith({bool? isRead}) => DMailItem(
    id: id,
    title: title,
    body: body,
    fromId: fromId,
    fromName: fromName,
    toId: toId,
    toName: toName,
    isRead: isRead ?? this.isRead,
    isDeleted: isDeleted,
    createdAt: createdAt,
  );

  factory DMailItem.fromJson(Map<String, dynamic> json) => DMailItem(
    id: _asInt(json['id']) ?? 0,
    title: _asStr(json['title']),
    body: _asStr(json['body']),
    fromId: _asInt(json['from_id']),
    fromName: _asOptStr(json['from_name']),
    toId: _asInt(json['to_id']),
    toName: _asOptStr(json['to_name']),
    isRead: json['is_read'] == true,
    isDeleted: json['is_deleted'] == true,
    createdAt: _parseDate(json['created_at']),
  );
}

int? _asInt(Object? raw) {
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  if (raw is String) return int.tryParse(raw.trim());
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
