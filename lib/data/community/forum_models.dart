/// Data models for e621/e926 Forum Topics & Forum Posts.
library;

/// Known e621 forum categories (IDs match e621/e926's forum category table).
class ForumCategories {
  static const Map<int, String> labels = {
    1: 'General',
    2: 'Tagging',
    3: 'Art & Feedback',
    4: 'Site & Bug Reports',
    5: 'Off-Topic & Games',
    6: 'Wiki & Policy',
  };

  static String nameFor(int? categoryId) {
    if (categoryId == null) return 'Forum';
    return labels[categoryId] ?? 'Category #$categoryId';
  }
}

/// A single forum discussion thread returned by `GET /forum_topics.json`.
class ForumTopic {
  const ForumTopic({
    required this.id,
    required this.title,
    required this.categoryId,
    required this.responseCount,
    this.isSticky = false,
    this.isLocked = false,
    this.isHidden = false,
    this.creatorId,
    this.creatorName,
    this.updaterName,
    this.createdAt,
    this.updatedAt,
    this.lastBumpedAt,
  });

  final int id;
  final String title;
  final int categoryId;
  final int responseCount;
  final bool isSticky;
  final bool isLocked;
  final bool isHidden;
  final int? creatorId;
  final String? creatorName;
  final String? updaterName;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? lastBumpedAt;

  String get categoryName => ForumCategories.nameFor(categoryId);

  factory ForumTopic.fromJson(Map<String, dynamic> json) {
    return ForumTopic(
      id: _asInt(json['id']) ?? 0,
      title: (json['title'] as String? ?? '').trim(),
      categoryId: _asInt(json['category_id']) ?? 0,
      responseCount: _asInt(json['response_count']) ?? 0,
      isSticky: json['is_sticky'] == true,
      isLocked: json['is_locked'] == true,
      isHidden: json['is_hidden'] == true,
      creatorId: _asInt(json['creator_id']),
      creatorName: _asNonEmptyString(json['creator_name']),
      updaterName: _asNonEmptyString(json['updater_name']),
      createdAt: _parseDate(json['created_at']),
      updatedAt: _parseDate(json['updated_at']),
      lastBumpedAt: _parseDate(json['last_bumped_at']),
    );
  }
}

/// A single post inside a forum topic returned by `GET /forum_posts.json`.
class ForumPost {
  const ForumPost({
    required this.id,
    required this.topicId,
    required this.body,
    this.creatorId,
    this.creatorName,
    this.updaterName,
    this.isHidden = false,
    this.warningType,
    this.voteScore,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final int topicId;
  final String body;
  final int? creatorId;
  final String? creatorName;
  final String? updaterName;
  final bool isHidden;
  final String? warningType;
  final int? voteScore;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  factory ForumPost.fromJson(Map<String, dynamic> json) {
    return ForumPost(
      id: _asInt(json['id']) ?? 0,
      topicId: _asInt(json['topic_id']) ?? 0,
      body: (json['body'] as String? ?? ''),
      creatorId: _asInt(json['creator_id']),
      creatorName: _asNonEmptyString(json['creator_name']),
      updaterName: _asNonEmptyString(json['updater_name']),
      isHidden: json['is_hidden'] == true,
      warningType: _asNonEmptyString(json['warning_type']),
      voteScore: _asInt(json['vote_score']),
      createdAt: _parseDate(json['created_at']),
      updatedAt: _parseDate(json['updated_at']),
    );
  }
}

int? _asInt(Object? raw) {
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  if (raw is String) return int.tryParse(raw.trim());
  return null;
}

String? _asNonEmptyString(Object? raw) {
  if (raw is! String) return null;
  final trimmed = raw.trim();
  return trimmed.isEmpty ? null : trimmed;
}

DateTime? _parseDate(Object? raw) {
  if (raw is! String || raw.trim().isEmpty) return null;
  return DateTime.tryParse(raw.trim());
}
