/// Canonical e621/e926 JSON payload builders for opaque-box E2E tests.
///
/// Payloads follow the e621 OpenAPI specification (`docs/e621-reference/api/`)
/// and support both modern `mode=extended` nested structures and `mode=thumbnail`
/// flat structures.
class FakeFixtures {
  const FakeFixtures._();

  static Map<String, dynamic> extendedPost({
    required int id,
    String host = 'https://e926.net',
    String rating = 's',
    String fileExt = 'png',
    int width = 1200,
    int height = 900,
    int fileSize = 245760,
    String? md5,
    double? duration,
    int scoreUp = 54,
    int scoreDown = -4,
    int? scoreTotal,
    int favCount = 12,
    bool isFavorited = false,
    int ourVote = 0,
    int commentCount = 0,
    int uploaderId = 10,
    String uploaderName = 'artist_user',
    int? approverId = 2,
    bool isPending = false,
    bool isFlagged = false,
    bool isDeleted = false,
    bool isNoteLocked = false,
    bool isStatusLocked = false,
    bool isRatingLocked = false,
    bool isCommentLocked = false,
    bool isCommentDisabled = false,
    bool hideFavoritesList = false,
    bool hasNotes = false,
    bool nullMedia = false,
    int? parentId,
    List<int> childIds = const [],
    List<int> poolIds = const [],
    List<String> sources = const [],
    String description = 'Sample post description',
    List<String> generalTags = const ['solo', 'forest'],
    List<String> artistTags = const ['sample_artist'],
    List<String> copyrightTags = const [],
    List<String> characterTags = const [],
    List<String> speciesTags = const ['fox'],
    List<String> metaTags = const ['hi_res'],
    List<String> loreTags = const [],
    List<String> invalidTags = const [],
    List<String> contributorTags = const [],
    List<String> lockedTags = const [],
    String createdAt = '2026-01-01T12:00:00.000-05:00',
    String updatedAt = '2026-01-01T12:05:00.000-05:00',
  }) {
    final isVideo = fileExt == 'webm' || fileExt == 'mp4';
    final isSwf = fileExt == 'swf';
    final staticOrigin = host.contains('e621.net')
        ? 'https://static1.e621.net'
        : 'https://static1.e926.net';
    final computedMd5 = md5 ?? 'md5_${id}_hash';
    final computedTotal = scoreTotal ?? (scoreUp + scoreDown);

    final originalUrl = nullMedia
        ? null
        : '$staticOrigin/data/$id.$fileExt';
    final previewJpg = nullMedia
        ? null
        : '$staticOrigin/data/preview/$id.jpg';
    final previewWebp = nullMedia || isSwf
        ? null
        : '$staticOrigin/data/preview/$id.webp';
    final sampleJpg = nullMedia || isSwf
        ? null
        : '$staticOrigin/data/sample/$id.jpg';
    final sampleWebp = nullMedia || isSwf
        ? null
        : '$staticOrigin/data/sample/$id.webp';

    final videoMap = (!isVideo || nullMedia)
        ? <String, dynamic>{
            'has': false,
            'original': null,
            'variants': <String, dynamic>{},
            'samples': <String, dynamic>{},
          }
        : <String, dynamic>{
            'has': true,
            'original': {
              'fps': 30.0,
              'codec': fileExt == 'mp4' ? 'h264' : 'vp9',
              'size': fileSize,
              'width': width,
              'height': height,
              'url': originalUrl,
            },
            'variants': {
              'mp4': {
                'fps': 30.0,
                'codec': 'h264',
                'size': fileSize,
                'width': width,
                'height': height,
                'url': '$staticOrigin/data/$id.mp4',
              },
            },
            'samples': {
              '720p': {
                'fps': 30.0,
                'codec': 'vp9',
                'size': fileSize ~/ 2,
                'width': 1280,
                'height': 720,
                'url': '$staticOrigin/data/sample/${id}_720p.$fileExt',
              },
              '480p': {
                'fps': 30.0,
                'codec': 'vp9',
                'size': fileSize ~/ 3,
                'width': 854,
                'height': 480,
                'url': '$staticOrigin/data/sample/${id}_480p.$fileExt',
              },
            },
          };

    return <String, dynamic>{
      'id': id,
      'created_at': createdAt,
      'updated_at': updatedAt,
      'change_seq': 1000 + id,
      'files': <String, dynamic>{
        'meta': <String, dynamic>{
          'md5': computedMd5,
          'ext': fileExt,
          'size': fileSize,
          'duration': isVideo ? (duration ?? 12.4) : duration,
          'has_sample': !isSwf && !nullMedia,
        },
        'original': <String, dynamic>{
          'width': width,
          'height': height,
          'url': originalUrl,
        },
        'preview': <String, dynamic>{
          'width': 256,
          'height': (256 * height / (width > 0 ? width : 1)).round(),
          'jpg': previewJpg,
          'webp': previewWebp,
        },
        'sample': <String, dynamic>{
          'width': 850,
          'height': (850 * height / (width > 0 ? width : 1)).round(),
          'jpg': sampleJpg,
          'webp': sampleWebp,
        },
        'video': videoMap,
      },
      'uploader_id': uploaderId,
      'uploader_name': uploaderName,
      'approver_id': isPending ? null : approverId,
      'stats': <String, dynamic>{
        'score': <String, dynamic>{
          'up': scoreUp,
          'down': scoreDown,
          'total': computedTotal,
        },
        'fav_count': favCount,
        'is_favorited': isFavorited,
        'vote': ourVote,
        'comment_count': commentCount,
        'hotness': 10.0 + (id % 50),
      },
      'flags': <String, dynamic>{
        'pending': isPending,
        'flagged': isFlagged,
        'note_locked': isNoteLocked,
        'status_locked': isStatusLocked,
        'rating_locked': isRatingLocked,
        'deleted': isDeleted,
        'comment_locked': isCommentLocked,
        'comment_disabled': isCommentDisabled,
        'hide_favorites_list': hideFavoritesList,
      },
      'has': <String, dynamic>{
        'parent': parentId != null,
        'children': childIds.isNotEmpty,
        'active_children': childIds.isNotEmpty,
        'notes': hasNotes,
        'sample': !isSwf && !nullMedia,
      },
      'relationships': <String, dynamic>{
        'parent_id': parentId,
        'children': List<int>.of(childIds),
      },
      'pools': List<int>.of(poolIds),
      'rating': rating,
      'locked_tags': List<String>.of(lockedTags),
      'sources': sources.isEmpty
          ? <String>['https://example.com/art/$id']
          : List<String>.of(sources),
      'description': description,
      'tags': <String, dynamic>{
        'general': List<String>.of(generalTags),
        'artist': List<String>.of(artistTags),
        'contributor': List<String>.of(contributorTags),
        'copyright': List<String>.of(copyrightTags),
        'character': List<String>.of(characterTags),
        'species': List<String>.of(speciesTags),
        'invalid': List<String>.of(invalidTags),
        'meta': List<String>.of(metaTags),
        'lore': List<String>.of(loreTags),
      },
    };
  }

  /// Converts an [extendedPost] JSON map into the flat `ThumbnailPost` schema
  /// returned when `GET /posts.json?mode=thumbnail` is requested (Data Saver).
  static Map<String, dynamic> thumbnailPostFromExtended(
    Map<String, dynamic> extended,
  ) {
    final files = (extended['files'] as Map?) ?? const {};
    final meta = (files['meta'] as Map?) ?? const {};
    final original = (files['original'] as Map?) ?? const {};
    final preview = (files['preview'] as Map?) ?? const {};
    final sample = (files['sample'] as Map?) ?? const {};
    final stats = (extended['stats'] as Map?) ?? const {};
    final score = (stats['score'] as Map?) ?? const {};
    final flags = (extended['flags'] as Map?) ?? const {};
    final tagsMap = (extended['tags'] as Map?) ?? const {};

    final allTags = <String>[];
    for (final value in tagsMap.values) {
      if (value is List) {
        for (final t in value) {
          final s = '$t'.trim();
          if (s.isNotEmpty) allTags.add(s);
        }
      }
    }

    final activeFlags = <String>[
      if (flags['pending'] == true) 'pending',
      if (flags['flagged'] == true) 'flagged',
      if (flags['deleted'] == true) 'deleted',
    ];

    final pools = (extended['pools'] as List?) ?? const [];

    return <String, dynamic>{
      'id': extended['id'],
      'created_at': extended['created_at'],
      'md5': meta['md5'],
      'file_ext': meta['ext'],
      'width': original['width'],
      'height': original['height'],
      'size': meta['size'],
      'duration': meta['duration'],
      'preview_url': preview['jpg'],
      'preview_webp': preview['webp'],
      'sample_url': sample['jpg'] ?? sample['webp'],
      'file_url': original['url'],
      'preview_width': preview['width'],
      'preview_height': preview['height'],
      'uploader_id': extended['uploader_id'],
      'uploader': extended['uploader_name'],
      'score': score['total'] ?? 0,
      'fav_count': stats['fav_count'] ?? 0,
      'is_favorited': stats['is_favorited'] == true,
      'vote': stats['vote'] ?? 0,
      'comment_count': stats['comment_count'] ?? 0,
      'flags': activeFlags.join(' '),
      'is_pending': flags['pending'] == true,
      'pools': pools.join(' '),
      'rating': extended['rating'],
      'tags': allTags.join(' '),
    };
  }

  static Map<String, dynamic> fullCurrentUser({
    int id = 42,
    String name = 'alice',
    int level = 20,
    String? levelString,
    bool canApprovePosts = false,
    bool canUploadFree = false,
    bool isBanned = false,
    bool hasMail = false,
    int? avatarId,
    int favoriteCount = 0,
    String blacklistedTags = '',
    String favoriteTags = '',
    bool blacklistUsers = false,
    bool enablePrivacyMode = false,
    bool disableUserDmails = false,
    bool receiveEmailNotifications = false,
    bool forumNotificationDot = false,
    bool enableSafeMode = false,
    int commentThreshold = -10,
    bool hideComments = false,
    bool showHiddenComments = false,
    bool descriptionCollapsedInitially = false,
    bool showPostStatistics = true,
    String defaultImageSize = 'large',
    int perPage = 75,
    String timeZone = 'Eastern Time (US & Canada)',
    bool enableKeyboardNavigation = true,
    bool enableAutoComplete = true,
    bool disableCroppedThumbnails = false,
    bool disableResponsiveMode = false,
    bool enableCompactUploader = false,
    String profileAbout = '',
    String profileArtinfo = '',
    String customStyle = '',
  }) {
    final resolvedLevelString =
        levelString ??
        switch (level) {
          >= 80 => 'Admin',
          >= 70 => 'Moderator',
          >= 60 => 'Janitor',
          >= 50 => 'Staff',
          >= 40 => 'Former Staff',
          >= 30 => 'Privileged',
          >= 20 => 'Member',
          10 => 'Blocked',
          _ => 'Anonymous',
        };
    return <String, dynamic>{
      'id': id,
      'name': name,
      'level': level,
      'level_string': resolvedLevelString,
      'can_approve_posts': canApprovePosts || level >= 60,
      'can_upload_free': canUploadFree || level >= 30,
      'is_banned': isBanned,
      'has_mail': hasMail,
      'avatar_id': avatarId,
      'favorite_count': favoriteCount,
      'blacklisted_tags': blacklistedTags,
      'favorite_tags': favoriteTags,
      'blacklist_users': blacklistUsers,
      'enable_privacy_mode': enablePrivacyMode,
      'disable_user_dmails': disableUserDmails,
      'receive_email_notifications': receiveEmailNotifications,
      'forum_notification_dot': forumNotificationDot,
      'enable_safe_mode': enableSafeMode,
      'comment_threshold': commentThreshold,
      'hide_comments': hideComments,
      'show_hidden_comments': showHiddenComments,
      'description_collapsed_initially': descriptionCollapsedInitially,
      'show_post_statistics': showPostStatistics,
      'default_image_size': defaultImageSize,
      'per_page': perPage,
      'time_zone': timeZone,
      'enable_keyboard_navigation': enableKeyboardNavigation,
      'enable_auto_complete': enableAutoComplete,
      'disable_cropped_thumbnails': disableCroppedThumbnails,
      'disable_responsive_mode': disableResponsiveMode,
      'enable_compact_uploader': enableCompactUploader,
      'profile_about': profileAbout,
      'profile_artinfo': profileArtinfo,
      'custom_style': customStyle,
    };
  }

  static Map<String, dynamic> minimalUser({
    required int id,
    required String name,
    String levelString = 'Member',
    int favoriteCount = 10,
  }) => <String, dynamic>{
    'id': id,
    'name': name,
    'level_string': levelString,
    'favorite_count': favoriteCount,
  };

  static Map<String, dynamic> comment({
    required int id,
    required int postId,
    int creatorId = 42,
    String creatorName = 'alice',
    String body = 'Great artwork!',
    int score = 3,
    bool isHidden = false,
    bool isSticky = false,
    bool doNotBumpPost = false,
    String? warningType,
    int userVote = 0,
    String createdAt = '2026-01-02T10:00:00.000Z',
    String? updatedAt,
  }) => <String, dynamic>{
    'id': id,
    'post_id': postId,
    'creator_id': creatorId,
    'creator_name': creatorName,
    'body': body,
    'score': score,
    'is_hidden': isHidden,
    'is_sticky': isSticky,
    'do_not_bump_post': doNotBumpPost,
    'warning_type': warningType,
    'warning_user_id': null,
    'vote': userVote,
    'created_at': createdAt,
    'updated_at': updatedAt ?? createdAt,
    'updater_id': creatorId,
    'updater_name': creatorName,
  };

  static Map<String, dynamic> note({
    required int id,
    required int postId,
    int x = 100,
    int y = 120,
    int width = 220,
    int height = 90,
    int version = 1,
    bool isActive = true,
    String body = 'Translated note text',
    int creatorId = 42,
    String creatorName = 'alice',
    String createdAt = '2026-01-02T10:00:00.000Z',
  }) => <String, dynamic>{
    'id': id,
    'post_id': postId,
    'x': x,
    'y': y,
    'width': width,
    'height': height,
    'version': version,
    'is_active': isActive,
    'body': body,
    'creator_id': creatorId,
    'creator_name': creatorName,
    'created_at': createdAt,
    'updated_at': createdAt,
  };

  static Map<String, dynamic> pool({
    required int id,
    required String name,
    String description = 'A curated series of posts',
    String category = 'series',
    bool isActive = true,
    required List<int> postIds,
    int creatorId = 42,
    String creatorName = 'alice',
    String createdAt = '2026-01-01T00:00:00.000Z',
  }) => <String, dynamic>{
    'id': id,
    'name': name,
    'description': description,
    'is_active': isActive,
    'category': category,
    'post_ids': List<int>.of(postIds),
    'post_count': postIds.length,
    'creator_id': creatorId,
    'creator_name': creatorName,
    'created_at': createdAt,
    'updated_at': createdAt,
  };

  static Map<String, dynamic> postSet({
    required int id,
    required String name,
    required String shortname,
    String description = 'Favorite set collection',
    bool isPublic = true,
    bool transferOnDelete = false,
    List<int> postIds = const [],
    int creatorId = 42,
    String creatorName = 'alice',
    String createdAt = '2026-01-01T00:00:00.000Z',
  }) => <String, dynamic>{
    'id': id,
    'name': name,
    'shortname': shortname,
    'description': description,
    'is_public': isPublic,
    'transfer_on_delete': transferOnDelete,
    'post_ids': List<int>.of(postIds),
    'post_count': postIds.length,
    'creator_id': creatorId,
    'creator_name': creatorName,
    'created_at': createdAt,
    'updated_at': createdAt,
  };

  static Map<String, dynamic> forumTopic({
    required int id,
    required String title,
    int categoryId = 1,
    int responseCount = 1,
    bool isSticky = false,
    bool isLocked = false,
    bool isHidden = false,
    int creatorId = 42,
    String creatorName = 'alice',
    String createdAt = '2026-01-01T00:00:00.000Z',
  }) => <String, dynamic>{
    'id': id,
    'title': title,
    'category_id': categoryId,
    'response_count': responseCount,
    'is_sticky': isSticky,
    'is_locked': isLocked,
    'is_hidden': isHidden,
    'creator_id': creatorId,
    'creator_name': creatorName,
    'updater_id': creatorId,
    'updater_name': creatorName,
    'created_at': createdAt,
    'updated_at': createdAt,
  };

  static Map<String, dynamic> forumPost({
    required int id,
    required int topicId,
    required String body,
    int creatorId = 42,
    String creatorName = 'alice',
    bool isHidden = false,
    String createdAt = '2026-01-01T01:00:00.000Z',
  }) => <String, dynamic>{
    'id': id,
    'topic_id': topicId,
    'body': body,
    'creator_id': creatorId,
    'creator_name': creatorName,
    'updater_id': creatorId,
    'updater_name': creatorName,
    'is_hidden': isHidden,
    'created_at': createdAt,
    'updated_at': createdAt,
  };

  static Map<String, dynamic> wikiPage({
    required int id,
    required String title,
    required String body,
    List<String> otherNames = const [],
    String? parent,
    int categoryId = 0,
    bool isLocked = false,
    bool isDeleted = false,
    List<int> featuredPosts = const [],
  }) => <String, dynamic>{
    'id': id,
    'title': title,
    'body': body,
    'other_names': List<String>.of(otherNames),
    'parent': parent,
    'category_id': categoryId,
    'is_locked': isLocked,
    'is_deleted': isDeleted,
    'featured_posts': List<int>.of(featuredPosts),
    'created_at': '2026-01-01T00:00:00.000Z',
    'updated_at': '2026-01-02T00:00:00.000Z',
  };

  static Map<String, dynamic> tagInfo({
    required int id,
    required String name,
    int category = 0,
    int postCount = 100,
    bool isLocked = false,
  }) => <String, dynamic>{
    'id': id,
    'name': name,
    'category': category,
    'post_count': postCount,
    'is_locked': isLocked,
  };

  static Map<String, dynamic> tagAutocomplete({
    required int id,
    required String name,
    int postCount = 540,
    int category = 0,
    String? antecedentName,
  }) => <String, dynamic>{
    'id': id,
    'name': name,
    'post_count': postCount,
    'category': category,
    'antecedent_name': ?antecedentName,
  };

  static Map<String, dynamic> tagAlias({
    required int id,
    required String antecedentName,
    required String consequentName,
    String status = 'active',
    String reason = 'Standardization',
    int postCount = 25,
  }) => <String, dynamic>{
    'id': id,
    'antecedent_name': antecedentName,
    'consequent_name': consequentName,
    'status': status,
    'reason': reason,
    'post_count': postCount,
    'created_at': '2026-01-01T00:00:00.000Z',
  };

  static Map<String, dynamic> blip({
    required int id,
    required String body,
    int creatorId = 42,
    String creatorName = 'alice',
    int? responseTo,
    bool isHidden = false,
    DateTime? createdAt,
  }) {
    final ts = (createdAt ?? DateTime.now().toUtc()).toIso8601String();
    return <String, dynamic>{
      'id': id,
      'body': body,
      'creator_id': creatorId,
      'creator_name': creatorName,
      'response_to': responseTo,
      'is_hidden': isHidden,
      'created_at': ts,
      'updated_at': ts,
    };
  }

  static Map<String, dynamic> iqdbMatch({
    required int postId,
    required double score,
    required Map<String, dynamic> postJson,
  }) => <String, dynamic>{
    'hash': 'iqdb_$postId',
    'post_id': postId,
    'score': score,
    'post': postJson,
  };

  static Map<String, dynamic> statsSnapshot({
    int totalPosts = 5241920,
    int activePosts = 4900000,
    int safePosts = 1500000,
    int questionablePosts = 900000,
    int explicitPosts = 2500000,
    int jpgPosts = 2200000,
    int pngPosts = 2100000,
    int webpPosts = 50000,
    int gifPosts = 350000,
    int swfPosts = 15000,
    int webmPosts = 175000,
    int mp4Posts = 10000,
    int totalUsers = 610000,
    int totalTags = 980000,
  }) => <String, dynamic>{
    'started': '2007-02-10T00:00:00.000Z',
    'updated_at': '2026-01-10T00:00:00.000Z',
    'total_posts': totalPosts,
    'active_posts': activePosts,
    'deleted_posts': totalPosts - activePosts,
    'existing_posts': activePosts,
    'destroyed_posts': 12000,
    'total_votes': 45000000,
    'total_notes': 1200000,
    'total_favorites': 190000000,
    'total_pools': 42000,
    'public_sets': 18000,
    'private_sets': 9000,
    'total_sets': 27000,
    'average_posts_per_pool': 18.4,
    'average_posts_per_set': 24.2,
    'safe_posts': safePosts,
    'questionable_posts': questionablePosts,
    'explicit_posts': explicitPosts,
    'jpg_posts': jpgPosts,
    'png_posts': pngPosts,
    'webp_posts': webpPosts,
    'gif_posts': gifPosts,
    'swf_posts': swfPosts,
    'webm_posts': webmPosts,
    'mp4_posts': mp4Posts,
    'average_file_size': 1540000.0,
    'total_file_size': 7800000000000,
    'average_posts_per_day': 1420,
    'total_users': totalUsers,
    'anonymous_users': 1000,
    'blocked_users': 25000,
    'member_users': 550000,
    'privileged_users': 22000,
    'former_staff_users': 120,
    'staff_users': 80,
    'janitor_users': 45,
    'moderator_users': 25,
    'admin_users': 10,
    'unactivated_users': 12000,
    'total_dmails': 4200000,
    'average_registrations_per_day': 210,
    'active_users': 95000,
    'total_comments': 8200000,
    'active_comments': 7900000,
    'hidden_comments': 200000,
    'deleted_comments': 100000,
    'average_comments_per_day': 2100,
    'total_forum_threads': 31000,
    'total_forum_posts': 640000,
    'average_posts_per_thread': 20.6,
    'average_forum_posts_per_day': 320,
    'total_blips': 280000,
    'active_blips': 260000,
    'deleted_blips': 15000,
    'destroyed_blips': 5000,
    'average_blips_per_day': 85,
    'total_tags': totalTags,
    'general_tags': 600000,
    'species_tags': 45000,
    'character_tags': 120000,
    'copyright_tags': 35000,
    'artist_tags': 160000,
    'contributor_tags': 5000,
    'invalid_tags': 12000,
    'lore_tags': 2000,
    'meta_tags': 1000,
  };

  static Map<String, dynamic> savedSearch({
    required int id,
    required String query,
    String name = '',
    bool isTracked = false,
  }) => <String, dynamic>{
    'id': id,
    'query': query,
    'name': name,
    'is_tracked': isTracked,
    'is_subscription': false,
    'last_seen_post_id': 0,
    'new_count': 0,
    'created_at': '2026-01-01T00:00:00.000Z',
    'updated_at': '2026-01-01T00:00:00.000Z',
  };

  static Map<String, dynamic> tagSubscription({
    required int id,
    required String tagName,
    int? tagId,
    int category = 0,
  }) => <String, dynamic>{
    'id': id,
    'tag_id': tagId ?? (1000 + id),
    'tag_name': tagName,
    'category': category,
    'created_at': '2026-01-01T00:00:00.000Z',
  };

  static Map<String, dynamic> dbExport({
    required String name,
    String fileUrl = 'https://e926.net/db_export/tags-2026-01-01.csv.gz',
    int size = 512000,
  }) => <String, dynamic>{
    'name': name,
    'url': fileUrl,
    'size': size,
    'created_at': '2026-01-01T00:00:00.000Z',
  };

  static Map<String, dynamic> artist({
    required int id,
    required String name,
    List<String> otherNames = const ['alt_alias'],
    String groupName = '',
    List<String> urls = const ['https://example.com/artist_portfolio'],
    String notes = 'Sample artist profile notes.',
    bool isLocked = false,
    bool isActive = true,
    int? linkedUserId,
    String createdAt = '2026-01-01T00:00:00.000Z',
  }) => <String, dynamic>{
    'id': id,
    'name': name,
    'other_names': List<String>.of(otherNames),
    'group_name': groupName,
    'is_active': isActive,
    'is_locked': isLocked,
    'linked_user_id': linkedUserId,
    'notes': notes,
    'urls': [
      for (var i = 0; i < urls.length; i++)
        <String, dynamic>{
          'id': id * 100 + i + 1,
          'artist_id': id,
          'url': urls[i],
          'normalized_url': urls[i],
          'is_active': true,
          'artist_name': name,
          'created_at': createdAt,
          'updated_at': createdAt,
        },
    ],
    'created_at': createdAt,
    'updated_at': createdAt,
  };

  static Map<String, dynamic> dmail({
    required int id,
    required String title,
    required String body,
    int fromId = 99,
    String fromName = 'bob',
    int toId = 42,
    String toName = 'alice',
    bool isRead = false,
    bool isDeleted = false,
    String createdAt = '2026-01-05T10:00:00.000Z',
  }) => <String, dynamic>{
    'id': id,
    'title': title,
    'body': body,
    'from_id': fromId,
    'from_name': fromName,
    'to_id': toId,
    'to_name': toName,
    'is_read': isRead,
    'is_deleted': isDeleted,
    'created_at': createdAt,
    'updated_at': createdAt,
  };

  static Map<String, dynamic> ticket({
    required int id,
    int creatorId = 42,
    String creatorName = 'alice',
    String qtype = 'post',
    int dispId = 201,
    String status = 'pending',
    String reason = 'Incorrect rating tag on post.',
    String response = '',
    String createdAt = '2026-01-06T12:00:00.000Z',
  }) => <String, dynamic>{
    'id': id,
    'creator_id': creatorId,
    'creator_name': creatorName,
    'qtype': qtype,
    'disp_id': dispId,
    'status': status,
    'reason': reason,
    'response': response,
    'created_at': createdAt,
    'updated_at': createdAt,
  };

  static Map<String, dynamic> tagImplication({
    required int id,
    required String antecedentName,
    required String consequentName,
    String status = 'active',
    String reason = 'Canine species hierarchy',
    int postCount = 120,
    String createdAt = '2026-01-01T00:00:00.000Z',
  }) => <String, dynamic>{
    'id': id,
    'antecedent_name': antecedentName,
    'consequent_name': consequentName,
    'status': status,
    'reason': reason,
    'post_count': postCount,
    'created_at': createdAt,
    'updated_at': createdAt,
  };

  static Map<String, dynamic> bulkUpdateRequest({
    required int id,
    required String title,
    required String script,
    String status = 'pending',
    String reason = 'Organize related species tags',
    int userId = 42,
    String createdAt = '2026-01-01T00:00:00.000Z',
  }) => <String, dynamic>{
    'id': id,
    'title': title,
    'script': script,
    'status': status,
    'reason': reason,
    'creator_id': userId,
    'user_id': userId,
    'created_at': createdAt,
    'updated_at': createdAt,
  };

  static Map<String, dynamic> postEvent({
    required int id,
    required int postId,
    String action = 'approved',
    int creatorId = 2,
    String creatorName = 'mod_user',
    Map<String, dynamic> extraData = const {},
    String createdAt = '2026-01-02T00:00:00.000Z',
  }) => <String, dynamic>{
    'id': id,
    'post_id': postId,
    'action': action,
    'creator_id': creatorId,
    'creator_name': creatorName,
    'extra_data': extraData,
    'created_at': createdAt,
  };

  static Map<String, dynamic> ban({
    required int id,
    required int userId,
    String userName = 'banned_user',
    String bannerName = 'mod_user',
    String reason = 'Repeated rule violation',
    int? durationDays = 3,
    String? expiresAt = '2026-01-10T00:00:00.000Z',
    String createdAt = '2026-01-07T00:00:00.000Z',
  }) => <String, dynamic>{
    'id': id,
    'user_id': userId,
    'user_name': userName,
    'banner_name': bannerName,
    'reason': reason,
    'duration': durationDays,
    'expires_at': expiresAt,
    'created_at': createdAt,
  };

  static Map<String, dynamic> postVersion({
    required int id,
    required int postId,
    int version = 1,
    int updaterId = 42,
    String updaterName = 'alice',
    List<String> addedTags = const ['solo'],
    List<String> removedTags = const [],
    String rating = 's',
    String updatedAt = '2026-01-03T00:00:00.000Z',
  }) => <String, dynamic>{
    'id': id,
    'post_id': postId,
    'version': version,
    'updater_id': updaterId,
    'updater_name': updaterName,
    'added_tags': List<String>.of(addedTags),
    'removed_tags': List<String>.of(removedTags),
    'added_locked_tags': const <String>[],
    'removed_locked_tags': const <String>[],
    'rating': rating,
    'rating_changed': false,
    'parent_changed': false,
    'source': '',
    'source_changed': false,
    'description': '',
    'description_changed': false,
    'is_hidden': false,
    'updated_at': updatedAt,
  };

  static Map<String, dynamic> modAction({
    required int id,
    int creatorId = 2,
    String creatorName = 'mod_user',
    String action = 'post_approve',
    Map<String, dynamic> values = const {'post_id': 201},
    String createdAt = '2026-01-03T00:00:00.000Z',
  }) => <String, dynamic>{
    'id': id,
    'creator_id': creatorId,
    'creator_name': creatorName,
    'action': action,
    'values': values,
    'created_at': createdAt,
    'updated_at': createdAt,
  };

  static Map<String, dynamic> takedown({
    required int id,
    String status = 'approved',
    int creatorId = 2,
    String creatorName = 'admin_user',
    String reason = 'Artist takedown request',
    int postCount = 1,
    List<int> postIds = const [201],
    String createdAt = '2026-01-04T00:00:00.000Z',
  }) => <String, dynamic>{
    'id': id,
    'status': status,
    'creator_id': creatorId,
    'creator_name': creatorName,
    'reason': reason,
    'reason_hidden': false,
    'post_count': postCount,
    'post_ids': List<int>.of(postIds),
    'del_post_ids': const <int>[],
    'created_at': createdAt,
    'updated_at': createdAt,
  };

  static Map<String, dynamic> uploadWhitelist({
    required int id,
    String domain = 'static1.e926.net',
    String path = '/data/.*',
    String pattern = r'https://static1\.e926\.net/data/.*',
    String note = 'Official CDN',
    bool allowed = true,
    String createdAt = '2026-01-01T00:00:00.000Z',
  }) => <String, dynamic>{
    'id': id,
    'pattern': pattern,
    'domain': domain,
    'path': path,
    'note': note,
    'reason': '',
    'allowed': allowed,
    'hidden': false,
    'created_at': createdAt,
    'updated_at': createdAt,
  };

  static Map<String, dynamic> mascot({
    required int id,
    String displayName = 'Esix',
    String backgroundColor = '#012e56',
    String artistName = 'sample_artist',
    String artistUrl = 'https://e926.net/artists/1',
    String urlPath = '/images/mascots/esix.png',
    List<String> availableOn = const ['e926.net', 'e621.net'],
    String createdAt = '2026-01-01T00:00:00.000Z',
  }) => <String, dynamic>{
    'id': id,
    'display_name': displayName,
    'background_color': backgroundColor,
    'artist_url': artistUrl,
    'artist_name': artistName,
    'available_on': List<String>.of(availableOn),
    'active': true,
    'url_path': urlPath,
    'created_at': createdAt,
    'updated_at': createdAt,
  };

  static Map<String, dynamic> helpPage({
    required int id,
    String name = 'tagging_checklist',
    String title = 'Tagging Checklist',
    String wikiPage = 'help:tagging_checklist',
    String related = 'tags,rating',
    String createdAt = '2026-01-01T00:00:00.000Z',
  }) => <String, dynamic>{
    'id': id,
    'name': name,
    'title': title,
    'wiki_page': wikiPage,
    'related': related,
    'created_at': createdAt,
    'updated_at': createdAt,
  };

  static Map<String, dynamic> newsUpdate({
    required int id,
    int creatorId = 2,
    String creatorName = 'admin_user',
    String message = 'Welcome to the site news updates.',
    String createdAt = '2026-01-01T00:00:00.000Z',
  }) => <String, dynamic>{
    'id': id,
    'creator_id': creatorId,
    'creator_name': creatorName,
    'message': message,
    'created_at': createdAt,
    'updated_at': createdAt,
  };

  static Map<String, dynamic> avoidPosting({
    required int id,
    int artistId = 1,
    String artistName = 'sample_artist',
    String details = 'Do not repost commissions.',
    bool isActive = true,
    String createdAt = '2026-01-01T00:00:00.000Z',
  }) => <String, dynamic>{
    'id': id,
    'artist_id': artistId,
    'artist_name': artistName,
    'other_names': const <String>[],
    'group_name': '',
    'details': details,
    'is_active': isActive,
    'created_at': createdAt,
    'updated_at': createdAt,
  };
}
