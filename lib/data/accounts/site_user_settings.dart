/// Writable account settings from `GET /users/me.json` that can be saved back
/// via `PATCH /users/{idOrName}.json`.
class SiteUserSettings {
  const SiteUserSettings({
    required this.id,
    required this.name,
    this.blacklistedTags = '',
    this.favoriteTags = '',
    this.blacklistUsers = false,
    this.enablePrivacyMode = false,
    this.disableUserDmails = false,
    this.receiveEmailNotifications = false,
    this.forumNotificationDot = false,
    this.dmailFilterId,
    this.dmailFilterWords = '',
    this.profileAbout = '',
    this.profileArtinfo = '',
    this.avatarId,
    this.enableSafeMode = false,
    this.commentThreshold = -10,
    this.hideComments = false,
    this.showHiddenComments = false,
    this.descriptionCollapsedInitially = false,
    this.showPostStatistics = true,
    this.defaultImageSize = 'large',
    this.perPage = 75,
    this.timeZone = 'Eastern Time (US & Canada)',
    this.enableKeyboardNavigation = true,
    this.enableAutoComplete = true,
    this.disableCroppedThumbnails = false,
    this.disableResponsiveMode = false,
    this.enableCompactUploader = false,
    this.customStyle = '',
  });

  static const List<String> imageSizeOptions = [
    'large',
    'fit',
    'fitv',
    'original',
  ];

  final int id;
  final String name;

  // Tags & Blacklist
  final String blacklistedTags;
  final String favoriteTags;
  final bool blacklistUsers;

  // Privacy & Messages
  final bool enablePrivacyMode;
  final bool disableUserDmails;
  final bool receiveEmailNotifications;
  final bool forumNotificationDot;
  final int? dmailFilterId;
  final String dmailFilterWords;

  // Profile
  final String profileAbout;
  final String profileArtinfo;
  final int? avatarId;

  // Browsing & Website Display Preferences
  final bool enableSafeMode;
  final int commentThreshold;
  final bool hideComments;
  final bool showHiddenComments;
  final bool descriptionCollapsedInitially;
  final bool showPostStatistics;
  final String defaultImageSize;
  final int perPage;
  final String timeZone;
  final bool enableKeyboardNavigation;
  final bool enableAutoComplete;
  final bool disableCroppedThumbnails;
  final bool disableResponsiveMode;
  final bool enableCompactUploader;
  final String customStyle;

  factory SiteUserSettings.fromJson(Map<String, dynamic> json) {
    final rawFilter = json['dmail_filter'];
    int? dmailFilterId;
    var dmailFilterWords = '';
    if (rawFilter is Map) {
      dmailFilterId = (rawFilter['id'] as num?)?.toInt();
      dmailFilterWords = (rawFilter['words'] as String?) ?? '';
    }
    final rawSize = (json['default_image_size'] as String?)?.trim() ?? 'large';
    final imageSize = imageSizeOptions.contains(rawSize) ? rawSize : 'large';

    return SiteUserSettings(
      id: (json['id'] as num?)?.toInt() ?? 0,
      name: (json['name'] as String?) ?? '',
      blacklistedTags: (json['blacklisted_tags'] as String?) ?? '',
      favoriteTags: (json['favorite_tags'] as String?) ?? '',
      blacklistUsers: json['blacklist_users'] == true,
      enablePrivacyMode: json['enable_privacy_mode'] == true,
      disableUserDmails: json['disable_user_dmails'] == true,
      receiveEmailNotifications: json['receive_email_notifications'] == true,
      forumNotificationDot: json['forum_notification_dot'] == true,
      dmailFilterId: dmailFilterId,
      dmailFilterWords: dmailFilterWords,
      profileAbout: (json['profile_about'] as String?) ?? '',
      profileArtinfo: (json['profile_artinfo'] as String?) ?? '',
      avatarId: (json['avatar_id'] as num?)?.toInt(),
      enableSafeMode: json['enable_safe_mode'] == true,
      commentThreshold: (json['comment_threshold'] as num?)?.toInt() ?? -10,
      hideComments: json['hide_comments'] == true,
      showHiddenComments: json['show_hidden_comments'] == true,
      descriptionCollapsedInitially:
          json['description_collapsed_initially'] == true,
      showPostStatistics: json['show_post_statistics'] != false,
      defaultImageSize: imageSize,
      perPage: ((json['per_page'] as num?)?.toInt() ?? 75).clamp(1, 320),
      timeZone:
          (json['time_zone'] as String?)?.trim().isNotEmpty == true
          ? (json['time_zone'] as String).trim()
          : 'Eastern Time (US & Canada)',
      enableKeyboardNavigation: json['enable_keyboard_navigation'] != false,
      enableAutoComplete:
          json['enable_auto_complete'] != false &&
          json['enable_autocomplete'] != false,
      disableCroppedThumbnails: json['disable_cropped_thumbnails'] == true,
      disableResponsiveMode: json['disable_responsive_mode'] == true,
      enableCompactUploader: json['enable_compact_uploader'] == true,
      customStyle: (json['custom_style'] as String?) ?? '',
    );
  }

  SiteUserSettings copyWith({
    String? blacklistedTags,
    String? favoriteTags,
    bool? blacklistUsers,
    bool? enablePrivacyMode,
    bool? disableUserDmails,
    bool? receiveEmailNotifications,
    bool? forumNotificationDot,
    int? dmailFilterId,
    String? dmailFilterWords,
    String? profileAbout,
    String? profileArtinfo,
    int? avatarId,
    bool clearAvatarId = false,
    bool? enableSafeMode,
    int? commentThreshold,
    bool? hideComments,
    bool? showHiddenComments,
    bool? descriptionCollapsedInitially,
    bool? showPostStatistics,
    String? defaultImageSize,
    int? perPage,
    String? timeZone,
    bool? enableKeyboardNavigation,
    bool? enableAutoComplete,
    bool? disableCroppedThumbnails,
    bool? disableResponsiveMode,
    bool? enableCompactUploader,
    String? customStyle,
  }) {
    return SiteUserSettings(
      id: id,
      name: name,
      blacklistedTags: blacklistedTags ?? this.blacklistedTags,
      favoriteTags: favoriteTags ?? this.favoriteTags,
      blacklistUsers: blacklistUsers ?? this.blacklistUsers,
      enablePrivacyMode: enablePrivacyMode ?? this.enablePrivacyMode,
      disableUserDmails: disableUserDmails ?? this.disableUserDmails,
      receiveEmailNotifications:
          receiveEmailNotifications ?? this.receiveEmailNotifications,
      forumNotificationDot: forumNotificationDot ?? this.forumNotificationDot,
      dmailFilterId: dmailFilterId ?? this.dmailFilterId,
      dmailFilterWords: dmailFilterWords ?? this.dmailFilterWords,
      profileAbout: profileAbout ?? this.profileAbout,
      profileArtinfo: profileArtinfo ?? this.profileArtinfo,
      avatarId: clearAvatarId ? null : (avatarId ?? this.avatarId),
      enableSafeMode: enableSafeMode ?? this.enableSafeMode,
      commentThreshold: commentThreshold ?? this.commentThreshold,
      hideComments: hideComments ?? this.hideComments,
      showHiddenComments: showHiddenComments ?? this.showHiddenComments,
      descriptionCollapsedInitially:
          descriptionCollapsedInitially ?? this.descriptionCollapsedInitially,
      showPostStatistics: showPostStatistics ?? this.showPostStatistics,
      defaultImageSize: defaultImageSize ?? this.defaultImageSize,
      perPage: perPage ?? this.perPage,
      timeZone: timeZone ?? this.timeZone,
      enableKeyboardNavigation:
          enableKeyboardNavigation ?? this.enableKeyboardNavigation,
      enableAutoComplete: enableAutoComplete ?? this.enableAutoComplete,
      disableCroppedThumbnails:
          disableCroppedThumbnails ?? this.disableCroppedThumbnails,
      disableResponsiveMode:
          disableResponsiveMode ?? this.disableResponsiveMode,
      enableCompactUploader:
          enableCompactUploader ?? this.enableCompactUploader,
      customStyle: customStyle ?? this.customStyle,
    );
  }

  /// Returns a minimal `PATCH /users/{id}.json` form map containing only
  /// fields that differ between `this` (initial) and [updated].
  Map<String, String> diffFormFields(SiteUserSettings updated) {
    final fields = <String, String>{};

    void addStr(String key, String before, String after) {
      if (before != after) fields[key] = after;
    }

    void addBool(String key, bool before, bool after) {
      if (before != after) fields[key] = after ? 'true' : 'false';
    }

    void addInt(String key, int before, int after) {
      if (before != after) fields[key] = '$after';
    }

    addStr('user[blacklisted_tags]', blacklistedTags, updated.blacklistedTags);
    addStr('user[favorite_tags]', favoriteTags, updated.favoriteTags);
    addBool('user[blacklist_users]', blacklistUsers, updated.blacklistUsers);

    addBool(
      'user[enable_privacy_mode]',
      enablePrivacyMode,
      updated.enablePrivacyMode,
    );
    addBool(
      'user[disable_user_dmails]',
      disableUserDmails,
      updated.disableUserDmails,
    );
    addBool(
      'user[receive_email_notifications]',
      receiveEmailNotifications,
      updated.receiveEmailNotifications,
    );
    addBool(
      'user[forum_notification_dot]',
      forumNotificationDot,
      updated.forumNotificationDot,
    );
    if (dmailFilterWords != updated.dmailFilterWords) {
      if (updated.dmailFilterId != null) {
        fields['user[dmail_filter_attributes][id]'] =
            '${updated.dmailFilterId}';
      }
      fields['user[dmail_filter_attributes][words]'] = updated.dmailFilterWords;
    }

    addStr('user[profile_about]', profileAbout, updated.profileAbout);
    addStr('user[profile_artinfo]', profileArtinfo, updated.profileArtinfo);
    if (avatarId != updated.avatarId) {
      fields['user[avatar_id]'] = updated.avatarId == null
          ? ''
          : '${updated.avatarId}';
    }

    addBool('user[enable_safe_mode]', enableSafeMode, updated.enableSafeMode);
    addInt(
      'user[comment_threshold]',
      commentThreshold,
      updated.commentThreshold,
    );
    addBool('user[hide_comments]', hideComments, updated.hideComments);
    addBool(
      'user[show_hidden_comments]',
      showHiddenComments,
      updated.showHiddenComments,
    );
    addBool(
      'user[description_collapsed_initially]',
      descriptionCollapsedInitially,
      updated.descriptionCollapsedInitially,
    );
    addBool(
      'user[show_post_statistics]',
      showPostStatistics,
      updated.showPostStatistics,
    );
    addStr(
      'user[default_image_size]',
      defaultImageSize,
      updated.defaultImageSize,
    );
    addInt('user[per_page]', perPage, updated.perPage);
    addStr('user[time_zone]', timeZone, updated.timeZone);
    addBool(
      'user[enable_keyboard_navigation]',
      enableKeyboardNavigation,
      updated.enableKeyboardNavigation,
    );
    // Note: GET /users/me.json uses `enable_auto_complete`, while PATCH expects
    // `user[enable_autocomplete]`.
    addBool(
      'user[enable_autocomplete]',
      enableAutoComplete,
      updated.enableAutoComplete,
    );
    addBool(
      'user[disable_cropped_thumbnails]',
      disableCroppedThumbnails,
      updated.disableCroppedThumbnails,
    );
    addBool(
      'user[disable_responsive_mode]',
      disableResponsiveMode,
      updated.disableResponsiveMode,
    );
    addBool(
      'user[enable_compact_uploader]',
      enableCompactUploader,
      updated.enableCompactUploader,
    );
    addStr('user[custom_style]', customStyle, updated.customStyle);

    return fields;
  }
}
