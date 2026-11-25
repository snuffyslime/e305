import 'package:material_ui/material_ui.dart';

/// Stable identifier for every navigable section in `e305`.
enum AppSectionId {
  // Core feeds & default browsing
  search,
  feed,
  hot,
  favorites,
  followedTags,
  pools,
  history,
  forums,
  reverseSearch,
  popularArchive,
  searchTrends,

  // Tools
  settings,
  uploadPost,
  support,
  tagProposals,
  siteSettings,
  helpPages,
  myUploads,
  siteStats,
  dbExports,

  // Staff moderation queues & workbench
  pending,
  modqueue,
  staffWorkbench,
  replacementsQueue,
  appealsDesk,

  // Site Map Listings (hidden from default drawer, searchable from Search)
  savedSearches,
  postEvents,
  postVersions,
  artists,
  tags,
  notes,
  sets,
  comments,
  blips,
  users,
  bans,
  wiki,
  dmails,
  tickets,
  avoidPostings,
  modActions,
  takedowns,
  uploadWhitelists,
  newsUpdates,
  mascots,
}

/// Logical grouping used in the Navigation Drawer and Search quick-jump gating.
enum AppSectionGroup { feeds, listings, tools, staff }

/// Grouping used inside the Hamburger Menu customization & reorder sheet.
enum DrawerCustomizationCategory { main, staffRelated, moreSelections }

/// Metadata for a navigable app section used across the Navigation Drawer,
/// Search-bar quick-jump recommendations, and Hamburger Menu customization.
class AppSectionInfo {
  const AppSectionInfo({
    required this.id,
    required this.storageKey,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.selectedIcon,
    required this.group,
    required this.defaultVisibleInDrawer,
    this.drawerCategory = DrawerCustomizationCategory.main,
    this.requiresSignIn = false,
    this.isImplemented = true,
    this.keywords = const [],
  });

  final AppSectionId id;
  final String storageKey;
  final String title;
  final String subtitle;
  final IconData icon;
  final IconData selectedIcon;
  final AppSectionGroup group;
  final bool defaultVisibleInDrawer;
  final DrawerCustomizationCategory drawerCategory;
  final bool requiresSignIn;
  final bool isImplemented;
  final List<String> keywords;
}

/// Single source of truth for all `e305` sections and Search-bar quick-jump
/// keyword matching.
class AppSectionRegistry {
  static const List<AppSectionInfo> all = [
    // --- Main & Feeds (visible in drawer by default) ---
    AppSectionInfo(
      id: AppSectionId.search,
      storageKey: 'search',
      title: 'Search',
      subtitle: 'Browse and filter posts',
      icon: Icons.search,
      selectedIcon: Icons.search,
      group: AppSectionGroup.feeds,
      defaultVisibleInDrawer: true,
      keywords: ['posts', 'home', 'browse'],
    ),
    AppSectionInfo(
      id: AppSectionId.feed,
      storageKey: 'feed',
      title: 'Feed',
      subtitle: 'Personalized posts based on your tastes',
      icon: Icons.dynamic_feed_outlined,
      selectedIcon: Icons.dynamic_feed,
      group: AppSectionGroup.feeds,
      defaultVisibleInDrawer: true,
      keywords: ['for you', 'recommended', 'personalized', 'discover'],
    ),
    AppSectionInfo(
      id: AppSectionId.hot,
      storageKey: 'hot',
      title: 'Hot',
      subtitle: 'Popular trending posts',
      icon: Icons.local_fire_department_outlined,
      selectedIcon: Icons.local_fire_department,
      group: AppSectionGroup.feeds,
      defaultVisibleInDrawer: true,
      keywords: ['popular', 'trending'],
    ),
    AppSectionInfo(
      id: AppSectionId.favorites,
      storageKey: 'favorites',
      title: 'Favorites',
      subtitle: 'Posts you have favorited',
      icon: Icons.favorite_outline_rounded,
      selectedIcon: Icons.favorite_rounded,
      group: AppSectionGroup.feeds,
      defaultVisibleInDrawer: true,
      requiresSignIn: true,
      keywords: ['fav', 'favs', 'favorite', 'liked'],
    ),
    AppSectionInfo(
      id: AppSectionId.followedTags,
      storageKey: 'followed_tags',
      title: 'Followed Tags',
      subtitle: 'Posts from your tracked tags',
      icon: Icons.bookmarks_outlined,
      selectedIcon: Icons.bookmarks,
      group: AppSectionGroup.feeds,
      defaultVisibleInDrawer: true,
      keywords: ['followed', 'following', 'subscriptions', 'tracked'],
    ),
    AppSectionInfo(
      id: AppSectionId.pools,
      storageKey: 'pools',
      title: 'Pools',
      subtitle: 'Comics, series & image collections',
      icon: Icons.collections_outlined,
      selectedIcon: Icons.collections,
      group: AppSectionGroup.feeds,
      defaultVisibleInDrawer: true,
      isImplemented: true,
      keywords: ['pool', 'comics', 'series'],
    ),
    AppSectionInfo(
      id: AppSectionId.history,
      storageKey: 'history',
      title: 'History',
      subtitle: 'Recently viewed posts',
      icon: Icons.history_outlined,
      selectedIcon: Icons.history,
      group: AppSectionGroup.feeds,
      defaultVisibleInDrawer: true,
      keywords: ['recent', 'viewed', 'view history'],
    ),
    AppSectionInfo(
      id: AppSectionId.forums,
      storageKey: 'forums',
      title: 'Forums',
      subtitle: 'Community topics & discussions',
      icon: Icons.forum_outlined,
      selectedIcon: Icons.forum,
      group: AppSectionGroup.feeds,
      defaultVisibleInDrawer: true,
      isImplemented: true,
      keywords: ['forum', 'topics', 'discussions', 'threads'],
    ),
    AppSectionInfo(
      id: AppSectionId.reverseSearch,
      storageKey: 'reverse_search',
      title: 'Reverse Search',
      subtitle: 'Find posts by image, URL or MD5',
      icon: Icons.image_search_rounded,
      selectedIcon: Icons.image_search_rounded,
      group: AppSectionGroup.feeds,
      defaultVisibleInDrawer: true,
      keywords: ['iqdb', 'reverse', 'visual', 'md5', 'image search'],
    ),
    AppSectionInfo(
      id: AppSectionId.popularArchive,
      storageKey: 'popular_archive',
      title: 'Popular Archive',
      subtitle: 'Top posts by day, week or month',
      icon: Icons.calendar_month_outlined,
      selectedIcon: Icons.calendar_month,
      group: AppSectionGroup.feeds,
      defaultVisibleInDrawer: false,
      drawerCategory: DrawerCustomizationCategory.moreSelections,
      keywords: ['popular archive', 'top posts', 'calendar', 'best of'],
    ),
    AppSectionInfo(
      id: AppSectionId.searchTrends,
      storageKey: 'search_trends',
      title: 'Search Trends',
      subtitle: 'Rising tags & daily top searches',
      icon: Icons.trending_up_rounded,
      selectedIcon: Icons.trending_up_rounded,
      group: AppSectionGroup.feeds,
      defaultVisibleInDrawer: false,
      drawerCategory: DrawerCustomizationCategory.moreSelections,
      keywords: ['trends', 'rising', 'trending tags', 'discover'],
    ),

    // --- Tools ---
    AppSectionInfo(
      id: AppSectionId.settings,
      storageKey: 'settings',
      title: 'Settings',
      subtitle: 'App appearance, cache & drawer menu',
      icon: Icons.settings_outlined,
      selectedIcon: Icons.settings,
      group: AppSectionGroup.tools,
      defaultVisibleInDrawer: true,
      keywords: ['preferences', 'options', 'config', 'drawer', 'hamburger'],
    ),
    AppSectionInfo(
      id: AppSectionId.uploadPost,
      storageKey: 'upload_post',
      title: 'Upload Post',
      subtitle: 'Upload single or batch posts',
      icon: Icons.cloud_upload_outlined,
      selectedIcon: Icons.cloud_upload,
      group: AppSectionGroup.tools,
      defaultVisibleInDrawer: true,
      requiresSignIn: true,
      keywords: ['upload', 'uploads', 'submit'],
    ),
    AppSectionInfo(
      id: AppSectionId.support,
      storageKey: 'support',
      title: 'Support e305',
      subtitle: 'Support via GitHub Sponsors, Patreon, or unlock perks',
      icon: Icons.favorite_border_rounded,
      selectedIcon: Icons.favorite_rounded,
      group: AppSectionGroup.tools,
      defaultVisibleInDrawer: true,
      isImplemented: true,
      keywords: [
        'donate',
        'donation',
        'patreon',
        'github',
        'sponsors',
        'supporter',
        'themes',
        'logos',
      ],
    ),
    AppSectionInfo(
      id: AppSectionId.tagProposals,
      storageKey: 'tag_proposals',
      title: 'Tag Proposals',
      subtitle: 'Suggest tag renames, implications & bulk updates',
      icon: Icons.drive_file_rename_outline_rounded,
      selectedIcon: Icons.drive_file_rename_outline_rounded,
      group: AppSectionGroup.tools,
      defaultVisibleInDrawer: false,
      isImplemented: true,
      keywords: [
        'alias',
        'aliases',
        'implication',
        'implications',
        'bur',
        'bulk update',
        'rename tag',
        'suggest tag',
        'new tag',
        'tag requests',
        'tag proposals',
      ],
    ),
    AppSectionInfo(
      id: AppSectionId.siteSettings,
      storageKey: 'site_settings',
      title: 'Site Settings',
      subtitle: 'Account settings synced with e926 / e621',
      icon: Icons.manage_accounts_outlined,
      selectedIcon: Icons.manage_accounts,
      group: AppSectionGroup.tools,
      defaultVisibleInDrawer: false,
      requiresSignIn: true,
      isImplemented: true,
      keywords: [
        'account settings',
        'user settings',
        'profile settings',
        'settings',
        'blacklist',
      ],
    ),
    AppSectionInfo(
      id: AppSectionId.helpPages,
      storageKey: 'help_pages',
      title: 'Help & Guides',
      subtitle: 'Official site rules, DText & guidelines',
      icon: Icons.help_outline_rounded,
      selectedIcon: Icons.help_rounded,
      group: AppSectionGroup.tools,
      defaultVisibleInDrawer: false,
      keywords: ['help', 'rules', 'guidelines', 'manual', 'howto'],
    ),
    AppSectionInfo(
      id: AppSectionId.myUploads,
      storageKey: 'my_uploads',
      title: 'My Uploads',
      subtitle: 'Upload queue, history & karma ledger',
      icon: Icons.cloud_done_outlined,
      selectedIcon: Icons.cloud_done_rounded,
      group: AppSectionGroup.tools,
      defaultVisibleInDrawer: false,
      requiresSignIn: true,
      keywords: ['my uploads', 'upload history', 'karma', 'quota'],
    ),
    AppSectionInfo(
      id: AppSectionId.siteStats,
      storageKey: 'site_stats',
      title: 'Site Stats',
      subtitle: 'Live site post, user & tag metrics',
      icon: Icons.bar_chart_rounded,
      selectedIcon: Icons.bar_chart_rounded,
      group: AppSectionGroup.tools,
      defaultVisibleInDrawer: false,
      drawerCategory: DrawerCustomizationCategory.moreSelections,
      keywords: ['stats', 'statistics', 'metrics'],
    ),
    AppSectionInfo(
      id: AppSectionId.dbExports,
      storageKey: 'db_exports',
      title: 'DB Exports',
      subtitle: 'Daily CSV snapshots & checksums',
      icon: Icons.storage_outlined,
      selectedIcon: Icons.storage_rounded,
      group: AppSectionGroup.tools,
      defaultVisibleInDrawer: false,
      drawerCategory: DrawerCustomizationCategory.moreSelections,
      keywords: ['exports', 'db exports', 'csv', 'dumps'],
    ),

    // --- Staff moderation queues (shown only when permitted) ---
    AppSectionInfo(
      id: AppSectionId.pending,
      storageKey: 'pending',
      title: 'Pending Posts',
      subtitle: 'Posts awaiting approval',
      icon: Icons.pending_actions_outlined,
      selectedIcon: Icons.pending_actions,
      group: AppSectionGroup.staff,
      defaultVisibleInDrawer: true,
      drawerCategory: DrawerCustomizationCategory.staffRelated,
      requiresSignIn: true,
      keywords: ['pending', 'approval', 'queue'],
    ),
    AppSectionInfo(
      id: AppSectionId.modqueue,
      storageKey: 'modqueue',
      title: 'Modqueue',
      subtitle: 'Flagged & moderation queue',
      icon: Icons.gavel_outlined,
      selectedIcon: Icons.gavel,
      group: AppSectionGroup.staff,
      defaultVisibleInDrawer: true,
      drawerCategory: DrawerCustomizationCategory.staffRelated,
      requiresSignIn: true,
      keywords: ['modqueue', 'moderation', 'flags'],
    ),
    AppSectionInfo(
      id: AppSectionId.staffWorkbench,
      storageKey: 'staff_workbench',
      title: 'Staff Workbench',
      subtitle: 'Tickets, alts, staff wikis, notes & admin tools',
      icon: Icons.admin_panel_settings_outlined,
      selectedIcon: Icons.admin_panel_settings_rounded,
      group: AppSectionGroup.staff,
      defaultVisibleInDrawer: true,
      drawerCategory: DrawerCustomizationCategory.staffRelated,
      requiresSignIn: true,
      keywords: ['staff', 'workbench', 'admin', 'mod tools'],
    ),
    AppSectionInfo(
      id: AppSectionId.replacementsQueue,
      storageKey: 'replacements_queue',
      title: 'Replacements Queue',
      subtitle: 'Review & approve post replacements',
      icon: Icons.compare_outlined,
      selectedIcon: Icons.compare_rounded,
      group: AppSectionGroup.staff,
      defaultVisibleInDrawer: true,
      drawerCategory: DrawerCustomizationCategory.staffRelated,
      requiresSignIn: true,
      keywords: ['replacements', 'replace queue'],
    ),
    AppSectionInfo(
      id: AppSectionId.appealsDesk,
      storageKey: 'appeals_desk',
      title: 'Appeals Desk',
      subtitle: 'Claim & resolve post flag appeals',
      icon: Icons.balance_outlined,
      selectedIcon: Icons.balance_rounded,
      group: AppSectionGroup.staff,
      defaultVisibleInDrawer: true,
      drawerCategory: DrawerCustomizationCategory.staffRelated,
      requiresSignIn: true,
      keywords: ['appeals', 'appeal'],
    ),

    // --- 12 Site Map Listings (hidden from default drawer, searchable) ---
    AppSectionInfo(
      id: AppSectionId.savedSearches,
      storageKey: 'saved_searches',
      title: 'Saved Searches',
      subtitle: 'Your synced saved tag queries',
      icon: Icons.saved_search_outlined,
      selectedIcon: Icons.saved_search,
      group: AppSectionGroup.listings,
      defaultVisibleInDrawer: false,
      requiresSignIn: true,
      isImplemented: true,
      keywords: ['saved', 'saved search', 'saved searches', 'queries'],
    ),
    AppSectionInfo(
      id: AppSectionId.postEvents,
      storageKey: 'post_events',
      title: 'Post Events',
      subtitle: 'Post approvals, flags & deletion log',
      icon: Icons.event_note_outlined,
      selectedIcon: Icons.event_note,
      group: AppSectionGroup.listings,
      defaultVisibleInDrawer: false,
      drawerCategory: DrawerCustomizationCategory.staffRelated,
      requiresSignIn: true,
      isImplemented: true,
      keywords: ['events', 'post events', 'log', 'audit'],
    ),
    AppSectionInfo(
      id: AppSectionId.artists,
      storageKey: 'artists',
      title: 'Artists',
      subtitle: 'Artist profiles, links & DNP status',
      icon: Icons.brush_outlined,
      selectedIcon: Icons.brush,
      group: AppSectionGroup.listings,
      defaultVisibleInDrawer: false,
      drawerCategory: DrawerCustomizationCategory.moreSelections,
      isImplemented: true,
      keywords: ['artist', 'creators', 'dnp'],
    ),
    AppSectionInfo(
      id: AppSectionId.tags,
      storageKey: 'tags',
      title: 'Tags',
      subtitle: 'Browse tags, aliases & implications',
      icon: Icons.sell_outlined,
      selectedIcon: Icons.sell,
      group: AppSectionGroup.listings,
      defaultVisibleInDrawer: false,
      drawerCategory: DrawerCustomizationCategory.moreSelections,
      isImplemented: true,
      keywords: ['tag', 'aliases', 'implications'],
    ),
    AppSectionInfo(
      id: AppSectionId.notes,
      storageKey: 'notes',
      title: 'Notes',
      subtitle: 'Translations & image annotations',
      icon: Icons.sticky_note_2_outlined,
      selectedIcon: Icons.sticky_note_2,
      group: AppSectionGroup.listings,
      defaultVisibleInDrawer: false,
      drawerCategory: DrawerCustomizationCategory.moreSelections,
      isImplemented: true,
      keywords: ['note', 'translations', 'annotations'],
    ),
    AppSectionInfo(
      id: AppSectionId.sets,
      storageKey: 'sets',
      title: 'Sets',
      subtitle: 'User-curated post sets',
      icon: Icons.collections_bookmark_outlined,
      selectedIcon: Icons.collections_bookmark,
      group: AppSectionGroup.listings,
      defaultVisibleInDrawer: false,
      drawerCategory: DrawerCustomizationCategory.moreSelections,
      isImplemented: true,
      keywords: ['set', 'post sets', 'post_sets', 'playlists'],
    ),
    AppSectionInfo(
      id: AppSectionId.comments,
      storageKey: 'comments',
      title: 'Comments',
      subtitle: 'Recent post comments',
      icon: Icons.comment_outlined,
      selectedIcon: Icons.comment,
      group: AppSectionGroup.listings,
      defaultVisibleInDrawer: false,
      isImplemented: true,
      keywords: ['comment', 'replies'],
    ),
    AppSectionInfo(
      id: AppSectionId.blips,
      storageKey: 'blips',
      title: 'Blips',
      subtitle: 'Short community micro-posts',
      icon: Icons.chat_bubble_outline,
      selectedIcon: Icons.chat_bubble,
      group: AppSectionGroup.listings,
      defaultVisibleInDrawer: false,
      isImplemented: true,
      keywords: ['blip', 'microblog', 'chat'],
    ),
    AppSectionInfo(
      id: AppSectionId.users,
      storageKey: 'users',
      title: 'Users',
      subtitle: 'Search member profiles',
      icon: Icons.people_outline,
      selectedIcon: Icons.people,
      group: AppSectionGroup.listings,
      defaultVisibleInDrawer: false,
      drawerCategory: DrawerCustomizationCategory.moreSelections,
      isImplemented: true,
      keywords: ['user', 'members', 'profiles', 'accounts'],
    ),
    AppSectionInfo(
      id: AppSectionId.bans,
      storageKey: 'bans',
      title: 'Bans',
      subtitle: 'Public ban log & reasons',
      icon: Icons.gpp_bad_outlined,
      selectedIcon: Icons.gpp_bad,
      group: AppSectionGroup.listings,
      defaultVisibleInDrawer: false,
      drawerCategory: DrawerCustomizationCategory.staffRelated,
      isImplemented: true,
      keywords: ['ban', 'banned', 'banlog'],
    ),
    AppSectionInfo(
      id: AppSectionId.wiki,
      storageKey: 'wiki',
      title: 'Wiki',
      subtitle: 'Tag documentation & site guides',
      icon: Icons.menu_book_outlined,
      selectedIcon: Icons.menu_book,
      group: AppSectionGroup.listings,
      defaultVisibleInDrawer: false,
      drawerCategory: DrawerCustomizationCategory.moreSelections,
      isImplemented: true,
      keywords: ['wiki', 'wiki pages', 'wiki_pages', 'docs', 'guides', 'help'],
    ),
    AppSectionInfo(
      id: AppSectionId.dmails,
      storageKey: 'dmails',
      title: 'DMails',
      subtitle: 'Direct messages & inbox',
      icon: Icons.mail_outline_rounded,
      selectedIcon: Icons.mail_rounded,
      group: AppSectionGroup.listings,
      defaultVisibleInDrawer: false,
      requiresSignIn: true,
      isImplemented: true,
      keywords: ['dmail', 'dm', 'dms', 'mail', 'inbox', 'messages'],
    ),
    AppSectionInfo(
      id: AppSectionId.postVersions,
      storageKey: 'post_versions',
      title: 'Post Changes',
      subtitle: 'Recent tag, rating & post edit history',
      icon: Icons.difference_outlined,
      selectedIcon: Icons.difference_rounded,
      group: AppSectionGroup.listings,
      defaultVisibleInDrawer: false,
      drawerCategory: DrawerCustomizationCategory.moreSelections,
      keywords: ['post changes', 'post versions', 'edit history', 'changes'],
    ),
    AppSectionInfo(
      id: AppSectionId.tickets,
      storageKey: 'tickets',
      title: 'My Tickets',
      subtitle: 'Track your reports & staff responses',
      icon: Icons.confirmation_number_outlined,
      selectedIcon: Icons.confirmation_number_rounded,
      group: AppSectionGroup.listings,
      defaultVisibleInDrawer: false,
      drawerCategory: DrawerCustomizationCategory.staffRelated,
      requiresSignIn: true,
      keywords: ['tickets', 'ticket', 'reports', 'report'],
    ),
    AppSectionInfo(
      id: AppSectionId.avoidPostings,
      storageKey: 'avoid_postings',
      title: 'Avoid Posting',
      subtitle: 'Do Not Post (DNP) & conditional rules',
      icon: Icons.block_outlined,
      selectedIcon: Icons.block_rounded,
      group: AppSectionGroup.listings,
      defaultVisibleInDrawer: false,
      drawerCategory: DrawerCustomizationCategory.staffRelated,
      keywords: ['dnp', 'avoid posting', 'do not post'],
    ),
    AppSectionInfo(
      id: AppSectionId.modActions,
      storageKey: 'mod_actions',
      title: 'Mod Actions',
      subtitle: 'Public moderation transparency log',
      icon: Icons.policy_outlined,
      selectedIcon: Icons.policy_rounded,
      group: AppSectionGroup.listings,
      defaultVisibleInDrawer: false,
      drawerCategory: DrawerCustomizationCategory.staffRelated,
      keywords: ['mod actions', 'modlog', 'transparency'],
    ),
    AppSectionInfo(
      id: AppSectionId.takedowns,
      storageKey: 'takedowns',
      title: 'Takedowns',
      subtitle: 'Takedown statuses & artist submissions',
      icon: Icons.copyright_outlined,
      selectedIcon: Icons.copyright_rounded,
      group: AppSectionGroup.listings,
      defaultVisibleInDrawer: false,
      drawerCategory: DrawerCustomizationCategory.staffRelated,
      keywords: ['takedown', 'takedowns', 'dmca'],
    ),
    AppSectionInfo(
      id: AppSectionId.uploadWhitelists,
      storageKey: 'upload_whitelists',
      title: 'Upload Whitelists',
      subtitle: 'Allowed art hosts & URL checker',
      icon: Icons.verified_outlined,
      selectedIcon: Icons.verified_rounded,
      group: AppSectionGroup.listings,
      defaultVisibleInDrawer: false,
      drawerCategory: DrawerCustomizationCategory.staffRelated,
      keywords: ['whitelist', 'whitelists', 'allowed domains'],
    ),
    AppSectionInfo(
      id: AppSectionId.newsUpdates,
      storageKey: 'news_updates',
      title: 'Site News',
      subtitle: 'Official site announcements & updates',
      icon: Icons.campaign_outlined,
      selectedIcon: Icons.campaign_rounded,
      group: AppSectionGroup.listings,
      defaultVisibleInDrawer: false,
      drawerCategory: DrawerCustomizationCategory.moreSelections,
      keywords: ['news', 'announcements', 'site news'],
    ),
    AppSectionInfo(
      id: AppSectionId.mascots,
      storageKey: 'mascots',
      title: 'Mascots',
      subtitle: 'Community site mascots gallery',
      icon: Icons.pets_outlined,
      selectedIcon: Icons.pets_rounded,
      group: AppSectionGroup.listings,
      defaultVisibleInDrawer: false,
      drawerCategory: DrawerCustomizationCategory.moreSelections,
      keywords: ['mascot', 'mascots'],
    ),
  ];

  static AppSectionInfo byId(AppSectionId id) =>
      all.firstWhere((section) => section.id == id);

  static AppSectionInfo? byStorageKey(String key) {
    final normalized = key.trim().toLowerCase();
    for (final section in all) {
      if (section.storageKey == normalized) return section;
    }
    return null;
  }

  static List<AppSectionInfo> byGroup(AppSectionGroup group) =>
      all.where((section) => section.group == group).toList(growable: false);

  /// Whether [section] is eligible to appear in the Navigation Drawer,
  /// Hamburger Menu settings, or Search quick-jump for the active permissions.
  ///
  /// `Support e305` is always available across every build channel so users can
  /// support via GitHub Sponsors or Patreon by default (while monetized themes/logos remain gated by
  /// [isMonetizationEnabledForPlatform]).
  static bool isSectionAvailable(
    AppSectionInfo section, {
    required bool canModerateQueue,
    bool? monetizationEnabled,
  }) {
    if (section.group == AppSectionGroup.staff && !canModerateQueue) {
      return false;
    }
    return true;
  }

  static List<AppSectionInfo> byDrawerCategory(
    DrawerCustomizationCategory category, {
    required bool canModerateQueue,
    bool? monetizationEnabled,
  }) => all
      .where(
        (section) =>
            section.drawerCategory == category &&
            isSectionAvailable(
              section,
              canModerateQueue: canModerateQueue,
              monetizationEnabled: monetizationEnabled,
            ),
      )
      .toList(growable: false);

  /// Eligible sections ordered in canonical Hamburger Menu settings order:
  /// `main` → `staffRelated` → `moreSelections`.
  static List<AppSectionInfo> defaultCustomizationOrder({
    required bool canModerateQueue,
    bool? monetizationEnabled,
  }) => [
    ...byDrawerCategory(
      DrawerCustomizationCategory.main,
      canModerateQueue: canModerateQueue,
      monetizationEnabled: monetizationEnabled,
    ),
    ...byDrawerCategory(
      DrawerCustomizationCategory.staffRelated,
      canModerateQueue: canModerateQueue,
      monetizationEnabled: monetizationEnabled,
    ),
    ...byDrawerCategory(
      DrawerCustomizationCategory.moreSelections,
      canModerateQueue: canModerateQueue,
      monetizationEnabled: monetizationEnabled,
    ),
  ];

  /// Matches a user's search-bar input against section titles, storage keys,
  /// and curated keywords to power quick-jump recommendations.
  ///
  /// Ignores single-character queries, tag exclusions (`-tag`), OR tokens
  /// (`~tag`), metatags (`pool:12`, `rating:s`), and queries longer than 2 words.
  static List<AppSectionInfo> matchQuery(
    String rawQuery, {
    required bool canModerateQueue,
    bool? monetizationEnabled,
    int limit = 3,
  }) {
    if (limit <= 0) return const [];
    final normalized = rawQuery
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'\s+'), ' ');
    if (normalized.length < 2) return const [];
    if (normalized.startsWith('-') ||
        normalized.startsWith('~') ||
        normalized.contains(':')) {
      return const [];
    }
    final words = normalized.split(' ');
    if (words.length > 2) return const [];
    if (words.any((w) => w.startsWith('-') || w.startsWith('~'))) {
      return const [];
    }

    final scored = <(AppSectionInfo, int)>[];
    for (final section in all) {
      if (!isSectionAvailable(
        section,
        canModerateQueue: canModerateQueue,
        monetizationEnabled: monetizationEnabled,
      )) {
        continue;
      }
      final score = _scoreSection(section, normalized);
      if (score > 0) {
        scored.add((section, score));
      }
    }

    if (scored.isEmpty) return const [];
    scored.sort((a, b) {
      final scoreCmp = b.$2.compareTo(a.$2);
      if (scoreCmp != 0) return scoreCmp;
      return a.$1.title.compareTo(b.$1.title);
    });
    return scored.take(limit).map((e) => e.$1).toList(growable: false);
  }

  static int _scoreSection(AppSectionInfo section, String query) {
    final title = section.title.toLowerCase();
    final keySpaced = section.storageKey.replaceAll('_', ' ');

    if (title == query || section.storageKey == query || keySpaced == query) {
      return 100;
    }
    for (final kw in section.keywords) {
      if (kw == query) return 95;
    }
    if (title.startsWith(query) ||
        section.storageKey.startsWith(query) ||
        keySpaced.startsWith(query)) {
      return 80;
    }
    for (final kw in section.keywords) {
      if (kw.startsWith(query)) return 70;
    }
    // Word-level prefix match for 2-word titles like "Saved Searches" or "Site Settings"
    if (query.length >= 3) {
      for (final word in title.split(' ')) {
        if (word.startsWith(query)) return 60;
      }
    }
    return 0;
  }
}
