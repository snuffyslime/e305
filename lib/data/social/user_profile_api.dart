import 'package:dio/dio.dart';

import '../accounts/site_account.dart';
import '../api/e621_api_client.dart';

/// Full e621/e926 user profile model parsed from `GET /users/{idOrName}.json`
/// (`FullUser` / `FullCurrentUser`) and `GET /users/me.json`.
class UserProfileDetail {
  const UserProfileDetail({
    required this.id,
    required this.name,
    required this.level,
    required this.levelString,
    this.createdAt,
    this.isBanned = false,
    this.isVerified = false,
    this.canApprovePosts = false,
    this.canUploadFree = false,
    this.avatarId,
    this.hasCroppedAvatar = false,
    this.profileAbout = '',
    this.profileArtinfo = '',
    this.postUploadCount = 0,
    this.postUpdateCount = 0,
    this.noteUpdateCount = 0,
    this.favoriteCount = 0,
    this.commentCount = 0,
    this.forumPostCount = 0,
    this.wikiPageVersionCount = 0,
    this.artistVersionCount = 0,
    this.poolVersionCount = 0,
    this.flagCount = 0,
    this.positiveFeedbackCount = 0,
    this.neutralFeedbackCount = 0,
    this.negativeFeedbackCount = 0,
    this.uploadSlots = 0,
    this.baseUploadLimit = 0,
    this.favoriteLimit,
    this.tagQueryLimit,
    this.remainingApiLimit,
    this.hasMail,
    this.forumNotificationDot,
  });

  final int id;
  final String name;
  final int level;
  final String levelString;
  final DateTime? createdAt;
  final bool isBanned;
  final bool isVerified;
  final bool canApprovePosts;
  final bool canUploadFree;
  final int? avatarId;
  final bool hasCroppedAvatar;
  final String profileAbout;
  final String profileArtinfo;
  final int postUploadCount;
  final int postUpdateCount;
  final int noteUpdateCount;
  final int favoriteCount;
  final int commentCount;
  final int forumPostCount;
  final int wikiPageVersionCount;
  final int artistVersionCount;
  final int poolVersionCount;
  final int flagCount;
  final int positiveFeedbackCount;
  final int neutralFeedbackCount;
  final int negativeFeedbackCount;
  final int uploadSlots;
  final int baseUploadLimit;
  final int? favoriteLimit;
  final int? tagQueryLimit;
  final int? remainingApiLimit;
  final bool? hasMail;
  final bool? forumNotificationDot;

  /// Total user feedbacks across positive, neutral, and negative categories.
  int get totalFeedbackCount =>
      positiveFeedbackCount + neutralFeedbackCount + negativeFeedbackCount;

  /// Whether this payload includes `FullCurrentUser`-only fields returned when
  /// viewing the currently signed-in user's own profile.
  bool get isCurrentUserPayload =>
      favoriteLimit != null ||
      tagQueryLimit != null ||
      remainingApiLimit != null ||
      hasMail != null;

  /// Active Staff or higher (`level >= 50`; excludes Former Staff at `40`).
  bool get isStaff => level >= 50;

  /// Moderator or higher (`level >= 70`).
  bool get isModeratorPlus => level >= 70;

  UserProfileDetail copyWith({
    int? avatarId,
    bool clearAvatarId = false,
    bool? hasCroppedAvatar,
    int? postUploadCount,
    int? favoriteCount,
    int? commentCount,
    int? forumPostCount,
    String? profileAbout,
    String? profileArtinfo,
  }) {
    return UserProfileDetail(
      id: id,
      name: name,
      level: level,
      levelString: levelString,
      createdAt: createdAt,
      isBanned: isBanned,
      isVerified: isVerified,
      canApprovePosts: canApprovePosts,
      canUploadFree: canUploadFree,
      avatarId: clearAvatarId ? null : (avatarId ?? this.avatarId),
      hasCroppedAvatar: hasCroppedAvatar ?? this.hasCroppedAvatar,
      profileAbout: profileAbout ?? this.profileAbout,
      profileArtinfo: profileArtinfo ?? this.profileArtinfo,
      postUploadCount: postUploadCount ?? this.postUploadCount,
      postUpdateCount: postUpdateCount,
      noteUpdateCount: noteUpdateCount,
      favoriteCount: favoriteCount ?? this.favoriteCount,
      commentCount: commentCount ?? this.commentCount,
      forumPostCount: forumPostCount ?? this.forumPostCount,
      wikiPageVersionCount: wikiPageVersionCount,
      artistVersionCount: artistVersionCount,
      poolVersionCount: poolVersionCount,
      flagCount: flagCount,
      positiveFeedbackCount: positiveFeedbackCount,
      neutralFeedbackCount: neutralFeedbackCount,
      negativeFeedbackCount: negativeFeedbackCount,
      uploadSlots: uploadSlots,
      baseUploadLimit: baseUploadLimit,
      favoriteLimit: favoriteLimit,
      tagQueryLimit: tagQueryLimit,
      remainingApiLimit: remainingApiLimit,
      hasMail: hasMail,
      forumNotificationDot: forumNotificationDot,
    );
  }

  factory UserProfileDetail.fromJson(Map<String, dynamic> json) {
    final level = _asInt(json['level']) ?? 0;
    final rawLevelString = _asOptStr(json['level_string']);
    return UserProfileDetail(
      id: _asInt(json['id']) ?? 0,
      name: _asStr(json['name']),
      level: level,
      levelString: rawLevelString ?? _defaultLevelString(level),
      createdAt: _parseDate(json['created_at']),
      isBanned: json['is_banned'] == true,
      isVerified: json['is_verified'] == true,
      canApprovePosts: json['can_approve_posts'] == true,
      canUploadFree: json['can_upload_free'] == true,
      avatarId: _asPositiveInt(json['avatar_id']),
      hasCroppedAvatar: json['has_cropped_avatar'] == true,
      profileAbout: _asStr(json['profile_about']),
      profileArtinfo: _asStr(json['profile_artinfo']),
      postUploadCount: _asInt(json['post_upload_count']) ?? 0,
      postUpdateCount: _asInt(json['post_update_count']) ?? 0,
      noteUpdateCount: _asInt(json['note_update_count']) ?? 0,
      favoriteCount: _asInt(json['favorite_count']) ?? 0,
      commentCount: _asInt(json['comment_count']) ?? 0,
      forumPostCount: _asInt(json['forum_post_count']) ?? 0,
      wikiPageVersionCount: _asInt(json['wiki_page_version_count']) ?? 0,
      artistVersionCount: _asInt(json['artist_version_count']) ?? 0,
      poolVersionCount: _asInt(json['pool_version_count']) ?? 0,
      flagCount: _asInt(json['flag_count']) ?? 0,
      positiveFeedbackCount: _asInt(json['positive_feedback_count']) ?? 0,
      neutralFeedbackCount: _asInt(json['neutral_feedback_count']) ?? 0,
      negativeFeedbackCount: _asInt(json['negative_feedback_count']) ?? 0,
      uploadSlots: _asInt(json['upload_slots']) ?? 0,
      baseUploadLimit: _asInt(json['base_upload_limit']) ?? 0,
      favoriteLimit: _asInt(json['favorite_limit']),
      tagQueryLimit: _asInt(json['tag_query_limit']),
      remainingApiLimit: _asInt(json['remaining_api_limit']),
      hasMail: _asOptBool(json['has_mail']),
      forumNotificationDot: _asOptBool(json['forum_notification_dot']),
    );
  }

  static String _defaultLevelString(int level) => switch (level) {
    <= 0 => 'Anonymous',
    10 => 'Blocked',
    20 => 'Member',
    30 => 'Privileged',
    40 => 'Former Staff',
    50 => 'Staff',
    60 => 'Janitor',
    70 => 'Moderator',
    >= 80 => 'Admin',
    _ => 'Level $level',
  };
}

/// Single user feedback record from `GET /user_feedbacks.json`.
class UserFeedbackItem {
  const UserFeedbackItem({
    required this.id,
    required this.userId,
    required this.creatorId,
    this.creatorName,
    required this.category,
    required this.body,
    this.isDeleted = false,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final int userId;
  final int creatorId;
  final String? creatorName;

  /// One of `positive`, `neutral`, or `negative`.
  final String category;
  final String body;
  final bool isDeleted;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  bool get isPositive => category == 'positive';
  bool get isNeutral => category == 'neutral';
  bool get isNegative => category == 'negative';

  String get displayCreator =>
      (creatorName != null && creatorName!.trim().isNotEmpty)
      ? creatorName!.trim()
      : 'User #$creatorId';

  factory UserFeedbackItem.fromJson(Map<String, dynamic> json) {
    final rawCategory = _asStr(json['category']).trim().toLowerCase();
    final normalizedCategory = switch (rawCategory) {
      'positive' => 'positive',
      'negative' => 'negative',
      _ => 'neutral',
    };
    return UserFeedbackItem(
      id: _asInt(json['id']) ?? 0,
      userId: _asInt(json['user_id']) ?? 0,
      creatorId: _asInt(json['creator_id']) ?? 0,
      creatorName: _asOptStr(json['creator_name']),
      category: normalizedCategory,
      body: _asStr(json['body']),
      isDeleted: json['is_deleted'] == true,
      createdAt: _parseDate(json['created_at']),
      updatedAt: _parseDate(json['updated_at']),
    );
  }
}

/// Favorite and recently used tag presets returned by `GET /users/upload_tags.json`.
class UserUploadTagsPreset {
  const UserUploadTagsPreset({
    this.uploadTags = const [],
    this.recentTags = const [],
  });

  final List<String> uploadTags;
  final List<String> recentTags;

  bool get isEmpty => uploadTags.isEmpty && recentTags.isEmpty;

  factory UserUploadTagsPreset.fromJson(Map<String, dynamic> json) {
    return UserUploadTagsPreset(
      uploadTags: _parseTagList(json['upload_tags']),
      recentTags: _parseTagList(json['recent_tags']),
    );
  }

  static List<String> _parseTagList(dynamic raw) {
    final seen = <String>{};
    final result = <String>[];

    void addToken(String token) {
      final clean = token.trim();
      if (clean.isEmpty) return;
      if (seen.add(clean)) {
        result.add(clean);
      }
    }

    if (raw is List) {
      for (final item in raw) {
        if (item == null) continue;
        final text = '$item';
        for (final part in text.split(RegExp(r'\s+'))) {
          addToken(part);
        }
      }
    } else if (raw is String) {
      for (final part in raw.split(RegExp(r'\s+'))) {
        addToken(part);
      }
    }

    return List.unmodifiable(result);
  }
}

/// Quick-menu capability flags returned by `GET /users/avatar_menu.json`.
class UserAvatarMenuFlags {
  const UserAvatarMenuFlags({
    this.hasUploads = false,
    this.hasFavorites = false,
    this.hasSets = false,
    this.hasComments = false,
    this.hasForums = false,
  });

  final bool hasUploads;
  final bool hasFavorites;
  final bool hasSets;
  final bool hasComments;
  final bool hasForums;

  factory UserAvatarMenuFlags.fromJson(Map<String, dynamic> json) {
    return UserAvatarMenuFlags(
      hasUploads: json['has_uploads'] == true,
      hasFavorites: json['has_favorites'] == true,
      hasSets: json['has_sets'] == true,
      hasComments: json['has_comments'] == true,
      hasForums: json['has_forums'] == true,
    );
  }
}

/// Typed API client for user profiles, feedbacks, avatar cropping, count fixes,
/// avatar menu flags, and upload tag presets.
class UserProfileApi {
  const UserProfileApi(this.client);

  final E621ApiClient client;

  /// Fetches a full user profile via `GET /users/{idOrName}.json`.
  Future<UserProfileDetail> fetchUserProfile({
    required SiteAccount account,
    required String idOrName,
    CancelToken? cancelToken,
  }) async {
    final cleanTarget = idOrName.trim();
    if (cleanTarget.isEmpty) {
      throw const ApiException('User ID or username cannot be empty.');
    }
    final encoded = Uri.encodeComponent(cleanTarget);
    final data = await client.getEndpointJson(
      account: account,
      path: '/users/$encoded.json',
      cancelToken: cancelToken,
    );
    if (data is Map<String, dynamic>) {
      return UserProfileDetail.fromJson(data);
    }
    if (data is Map) {
      return UserProfileDetail.fromJson(Map<String, dynamic>.from(data));
    }
    throw const ApiException('Unexpected user profile response format.');
  }

  /// Fetches the current user summary via `GET /users/me.json`.
  Future<UserProfileDetail> fetchCurrentUserSummary({
    required SiteAccount account,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/users/me.json',
      cancelToken: cancelToken,
    );
    if (data is Map<String, dynamic>) {
      return UserProfileDetail.fromJson(data);
    }
    if (data is Map) {
      return UserProfileDetail.fromJson(Map<String, dynamic>.from(data));
    }
    throw const ApiException('Unexpected current user response format.');
  }

  /// Fetches the signed-in user's avatar quick-menu flags via
  /// `GET /users/avatar_menu.json`.
  Future<UserAvatarMenuFlags> fetchAvatarMenu({
    required SiteAccount account,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/users/avatar_menu.json',
      requireAuth: true,
      authErrorMessage: 'Sign in to load your profile menu.',
      cancelToken: cancelToken,
    );
    if (data is Map<String, dynamic>) {
      return UserAvatarMenuFlags.fromJson(data);
    }
    if (data is Map) {
      return UserAvatarMenuFlags.fromJson(Map<String, dynamic>.from(data));
    }
    return const UserAvatarMenuFlags();
  }

  /// Fetches favorite and recent upload tag presets via
  /// `GET /users/upload_tags.json`.
  Future<UserUploadTagsPreset> fetchUploadTags({
    required SiteAccount account,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/users/upload_tags.json',
      requireAuth: true,
      authErrorMessage: 'Sign in to load your upload tag presets.',
      cancelToken: cancelToken,
    );
    if (data is Map<String, dynamic>) {
      return UserUploadTagsPreset.fromJson(data);
    }
    if (data is Map) {
      return UserUploadTagsPreset.fromJson(Map<String, dynamic>.from(data));
    }
    return const UserUploadTagsPreset();
  }

  /// Lists user feedbacks via `GET /user_feedbacks.json`.
  Future<List<UserFeedbackItem>> fetchUserFeedbacks({
    required SiteAccount account,
    int? userId,
    String? userName,
    String? creatorName,
    String? category,
    String? bodyMatches,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/user_feedbacks.json',
      queryParameters: {
        'page': page,
        'limit': limit,
        if (userId != null && userId > 0) 'search[user_id]': userId,
        if (userName != null && userName.trim().isNotEmpty)
          'search[user_name]': userName.trim(),
        if (creatorName != null && creatorName.trim().isNotEmpty)
          'search[creator_name]': creatorName.trim(),
        if (category != null && category.trim().isNotEmpty)
          'search[category]': category.trim(),
        if (bodyMatches != null && bodyMatches.trim().isNotEmpty)
          'search[body_matches]': bodyMatches.trim(),
      },
      cancelToken: cancelToken,
    );
    if (data is Map && data['user_feedbacks'] is List) {
      return _parseFeedbackList(data['user_feedbacks']);
    }
    return _parseFeedbackList(data);
  }

  /// Updates the signed-in user's avatar post ID via `PATCH /users/{idOrName}.json`.
  Future<void> updateAvatarPostId({
    required SiteAccount account,
    required String idOrName,
    required int postId,
    CancelToken? cancelToken,
  }) async {
    final cleanTarget = idOrName.trim();
    if (cleanTarget.isEmpty) {
      throw const ApiException('User ID or username cannot be empty.');
    }
    final encoded = Uri.encodeComponent(cleanTarget);
    await client.mutateEndpointJson(
      account: account,
      method: 'PATCH',
      path: '/users/$encoded.json',
      formData: {'user[avatar_id]': postId},
      authErrorMessage: 'Sign in to update your avatar.',
      cancelToken: cancelToken,
    );
  }

  /// Updates the signed-in user's square avatar crop coordinates via
  /// `PATCH /maintenance/user/avatar.json`.
  Future<void> cropAvatar({
    required SiteAccount account,
    required int cropX,
    required int cropY,
    required int cropW,
    CancelToken? cancelToken,
  }) async {
    if (cropW <= 0) {
      throw const ApiException('Avatar crop width must be greater than zero.');
    }
    await client.mutateEndpointJson(
      account: account,
      method: 'PATCH',
      path: '/maintenance/user/avatar.json',
      formData: {
        'avatar_crop_x': cropX < 0 ? 0 : cropX,
        'avatar_crop_y': cropY < 0 ? 0 : cropY,
        'avatar_crop_w': cropW,
      },
      followRedirects: false,
      acceptRedirectAsSuccess: true,
      authErrorMessage: 'Sign in to crop your avatar.',
      cancelToken: cancelToken,
    );
  }

  /// Triggers a self-service count recalculation via
  /// `POST /maintenance/user/count_fixes.json`.
  Future<void> fixUserCounts({
    required SiteAccount account,
    CancelToken? cancelToken,
  }) async {
    await client.mutateEndpointJson(
      account: account,
      method: 'POST',
      path: '/maintenance/user/count_fixes.json',
      followRedirects: false,
      acceptRedirectAsSuccess: true,
      authErrorMessage: 'Sign in to fix your account counts.',
      cancelToken: cancelToken,
    );
  }

  List<UserFeedbackItem> _parseFeedbackList(dynamic data) {
    if (data is! List) return const [];
    final out = <UserFeedbackItem>[];
    for (final item in data) {
      if (item is Map<String, dynamic>) {
        out.add(UserFeedbackItem.fromJson(item));
      } else if (item is Map) {
        out.add(UserFeedbackItem.fromJson(Map<String, dynamic>.from(item)));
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

int? _asPositiveInt(dynamic value) {
  final parsed = _asInt(value);
  if (parsed == null || parsed <= 0) return null;
  return parsed;
}

bool? _asOptBool(dynamic value) {
  if (value is bool) return value;
  return null;
}

String _asStr(dynamic value) => value is String ? value : '';

String? _asOptStr(dynamic value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

DateTime? _parseDate(dynamic value) {
  if (value is! String || value.trim().isEmpty) return null;
  return DateTime.tryParse(value.trim());
}
