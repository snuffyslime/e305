import 'package:material_ui/material_ui.dart';

import '../../data/accounts/user_permissions.dart';
import '../../data/ai_tagger/ai_tagger_service.dart';
import '../../data/backup/backup_service.dart';
import '../../data/cache/image_cache_service.dart';
import '../../data/followed_tags/followed_tag.dart';
import '../../data/followed_tags/followed_tags_repository.dart';
import '../../data/navigation/app_sections.dart';
import '../../data/network/network_status_service.dart';
import '../../data/posts/download_metadata_updater.dart';
import '../../data/security/secure_secret_store.dart';
import '../../data/settings/app_settings.dart';
import '../../data/storage/app_storage_service.dart';
import '../../data/supporter/supporter_models.dart';
import '../../data/supporter/supporter_service.dart';
import '../../data/tags/tag_database_repository.dart';
import '../followed_tags/followed_tags_settings_sheet.dart';
import '../onboarding/gestures_guide_sheet.dart';
import '../onboarding/keyboard_shortcuts_guide_sheet.dart';
import '../onboarding/search_cheatsheet_guide_sheet.dart';
import '../supporter/support_e305_screen.dart';
import '../supporter/supporter_customization_widgets.dart';
import '../tags/tag_autocomplete.dart';
import '../widgets/expressive_ui.dart';
import '../widgets/scroll_to_top_scope.dart';
import 'ai_tagger_settings_section.dart';
import 'downloads_and_backup_sections.dart';
import 'drawer_customization_sheet.dart';

/// Opens the Settings sheet to adjust grid layout, image resolutions, dynamic
/// theming, followed tags, and the nightly local tag autocomplete database.
Future<void> showSettingsSheet({
  required BuildContext context,
  required SettingsRepository settingsRepository,
  TagDatabaseRepository? tagDatabaseRepository,
  FollowedTagsRepository? followedTagsRepository,
  TagAutocompleteService? tagAutocompleteService,
  ImageCacheService? imageCacheService,
  NetworkStatusService? networkStatusService,
  UserPermissionsController? permissionsController,
  AppStorageService? storageService,
  DownloadMetadataUpdater? downloadMetadataUpdater,
  BackupService? backupService,
  AiTaggerService? aiTaggerService,
  AppIconService? appIconService,
  VoidCallback? onOpenBlacklist,
  VoidCallback? onOpenSiteSettings,
  VoidCallback? onOpenSupport,
  VoidCallback? onOpenHelpPages,
  VoidCallback? onOpenServerDiagnostics,
  VoidCallback? onOpenDbExports,
  VoidCallback? onOpenApiKeys,
  VoidCallback? onOpenSiteStats,
  VoidCallback? onBackupRestored,
  Future<void> Function()? onResetFeedTuning,
  Future<void> Function(bool wifiOnly)? onWifiOnlyChanged,
  Future<void> Function(int? intervalMinutes)?
  onFollowedTagsSyncIntervalChanged,
  Future<bool> Function()? onRequestNotificationPermission,
}) {
  final screenWidth = MediaQuery.sizeOf(context).width;
  final hinge = verticalHingeBounds(context);
  final useTwoPaneDialog = hinge != null || screenWidth >= 840;
  final body = _SettingsBody(
    settingsRepository: settingsRepository,
    tagDatabaseRepository: tagDatabaseRepository,
    followedTagsRepository: followedTagsRepository,
    tagAutocompleteService: tagAutocompleteService,
    imageCacheService: imageCacheService ?? ImageCacheService.instance,
    networkStatusService: networkStatusService ?? NetworkStatusService.instance,
    permissionsController: permissionsController,
    storageService: storageService ?? DefaultAppStorageService(),
    downloadMetadataUpdater: downloadMetadataUpdater,
    backupService: backupService,
    aiTaggerService:
        aiTaggerService ??
        AiTaggerService(
          settingsRepository: settingsRepository,
          tagDatabaseRepository: tagDatabaseRepository,
        ),
    appIconService: appIconService ?? MethodChannelAppIconService(),
    onOpenBlacklist: onOpenBlacklist,
    onOpenSiteSettings: onOpenSiteSettings,
    onOpenSupport: onOpenSupport,
    onOpenHelpPages: onOpenHelpPages,
    onOpenServerDiagnostics: onOpenServerDiagnostics,
    onOpenDbExports: onOpenDbExports,
    onOpenApiKeys: onOpenApiKeys,
    onOpenSiteStats: onOpenSiteStats,
    onBackupRestored: onBackupRestored,
    onResetFeedTuning: onResetFeedTuning,
    onWifiOnlyChanged: onWifiOnlyChanged,
    onFollowedTagsSyncIntervalChanged: onFollowedTagsSyncIntervalChanged,
    onRequestNotificationPermission: onRequestNotificationPermission,
  );
  return showAdaptiveModalSheet<void>(
    context: context,
    maxDialogWidth: useTwoPaneDialog
        ? (hinge != null ? screenWidth - 32 : 820)
        : 560,
    maxDialogHeight: 760,
    bottomSheetHeightFactor: null,
    avoidHinge: !useTwoPaneDialog,
    builder: (_) => body,
  );
}

enum _SettingsCategory { appearance, browsing, media, downloads, tools }

class _SettingsBody extends StatefulWidget {
  const _SettingsBody({
    required this.settingsRepository,
    this.tagDatabaseRepository,
    this.followedTagsRepository,
    this.tagAutocompleteService,
    required this.imageCacheService,
    required this.networkStatusService,
    this.permissionsController,
    required this.storageService,
    this.downloadMetadataUpdater,
    this.backupService,
    required this.aiTaggerService,
    required this.appIconService,
    this.onOpenBlacklist,
    this.onOpenSiteSettings,
    this.onOpenSupport,
    this.onOpenHelpPages,
    this.onOpenServerDiagnostics,
    this.onOpenDbExports,
    this.onOpenApiKeys,
    this.onOpenSiteStats,
    this.onBackupRestored,
    this.onResetFeedTuning,
    this.onWifiOnlyChanged,
    this.onFollowedTagsSyncIntervalChanged,
    this.onRequestNotificationPermission,
  });

  final SettingsRepository settingsRepository;
  final TagDatabaseRepository? tagDatabaseRepository;
  final FollowedTagsRepository? followedTagsRepository;
  final TagAutocompleteService? tagAutocompleteService;
  final ImageCacheService imageCacheService;
  final NetworkStatusService networkStatusService;
  final UserPermissionsController? permissionsController;
  final AppStorageService storageService;
  final DownloadMetadataUpdater? downloadMetadataUpdater;
  final BackupService? backupService;
  final AiTaggerService aiTaggerService;
  final AppIconService appIconService;
  final VoidCallback? onOpenBlacklist;
  final VoidCallback? onOpenSiteSettings;
  final VoidCallback? onOpenSupport;
  final VoidCallback? onOpenHelpPages;
  final VoidCallback? onOpenServerDiagnostics;
  final VoidCallback? onOpenDbExports;
  final VoidCallback? onOpenApiKeys;
  final VoidCallback? onOpenSiteStats;
  final VoidCallback? onBackupRestored;
  final Future<void> Function()? onResetFeedTuning;
  final Future<void> Function(bool wifiOnly)? onWifiOnlyChanged;
  final Future<void> Function(int? intervalMinutes)?
  onFollowedTagsSyncIntervalChanged;
  final Future<bool> Function()? onRequestNotificationPermission;

  @override
  State<_SettingsBody> createState() => _SettingsBodyState();
}

class _SettingsBodyState extends State<_SettingsBody> {
  final _searchController = TextEditingController();
  final _categoriesScrollController = ScrollController();
  final _detailsScrollController = ScrollController();
  bool _isSearching = false;
  _SettingsCategory? _selectedCategory;

  @override
  void dispose() {
    _searchController.dispose();
    _categoriesScrollController.dispose();
    _detailsScrollController.dispose();
    super.dispose();
  }

  Future<void> _confirmResetFeedTuning(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => ExpressiveDialog(
        key: const ValueKey('reset_feed_tuning_dialog'),
        icon: Icons.auto_awesome_outlined,
        isDestructive: true,
        title: 'Reset Feed tuning?',
        content: const Text(
          'Clear your local Feed interaction signals and dismissed posts for this account.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Reset'),
          ),
        ],
      ),
    );
    if (confirmed == true && widget.onResetFeedTuning != null) {
      if (context.mounted) {
        Navigator.of(context).pop();
      }
      await widget.onResetFeedTuning!();
    }
  }

  void _openSupportFromSettings(BuildContext context) {
    if (widget.onOpenSupport != null) {
      Navigator.of(context).pop();
      widget.onOpenSupport!();
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SupportE305Screen(
          settingsRepository: widget.settingsRepository,
          appIconService: widget.appIconService,
        ),
      ),
    );
  }

  bool get _hasActiveSearchQuery =>
      _isSearching && _searchController.text.trim().isNotEmpty;

  bool _isTwoPaneLayout(
    BuildContext context, {
    required double availableWidth,
  }) =>
      verticalHingeBounds(context) != null ||
      (availableWidth >= 680 && MediaQuery.sizeOf(context).width >= 840);

  bool _matches(
    _SettingsCategory category,
    String keywords, {
    required bool isTwoPane,
  }) {
    final q = _searchController.text.trim().toLowerCase();
    if (_isSearching && q.isNotEmpty) {
      return keywords.toLowerCase().contains(q) ||
          _categoryLabel(category).toLowerCase().contains(q);
    }
    final activeCategory =
        _selectedCategory ?? (isTwoPane ? _SettingsCategory.appearance : null);
    return activeCategory == category;
  }

  String _categoryLabel(_SettingsCategory category) => switch (category) {
    _SettingsCategory.appearance => 'Appearance',
    _SettingsCategory.browsing => 'Browsing',
    _SettingsCategory.media => 'Media & Cache',
    _SettingsCategory.downloads => 'Downloads & Backup',
    _SettingsCategory.tools => 'Tools & Account',
  };

  String _categorySubtitle(_SettingsCategory category) => switch (category) {
    _SettingsCategory.appearance =>
      'Theme mode, Dynamic Color, palettes, AMOLED dark, logos & Support e305',
    _SettingsCategory.browsing => 'Feed tuning, grid layout, viewed posts, blacklist, gestures, search bar & drawer menu',
    _SettingsCategory.media =>
      'Wi-Fi & mobile image quality, data saver, preloading & disk cache',
    _SettingsCategory.downloads =>
      'Download folder, filename template, metadata updater & JSON backup',
    _SettingsCategory.tools =>
      'Site settings, API keys, diagnostics, followed tags, AI & tag database',
  };

  IconData _categoryIcon(_SettingsCategory category) => switch (category) {
    _SettingsCategory.appearance => Icons.palette_outlined,
    _SettingsCategory.browsing => Icons.grid_view_rounded,
    _SettingsCategory.media => Icons.photo_library_outlined,
    _SettingsCategory.downloads => Icons.download_outlined,
    _SettingsCategory.tools => Icons.build_outlined,
  };

  List<String> _categorySummaryChips(
    _SettingsCategory category,
    AppSettings current, {
    required bool showMonetizedAppearance,
  }) {
    switch (category) {
      case _SettingsCategory.appearance:
        final paletteName = AppThemePalettes.byPalette(
          current.effectiveThemePalette,
        ).name;
        return [
          _themeModeLabel(current.themeMode),
          if (current.effectiveThemePalette != AppThemePalette.defaultBlue)
            paletteName
          else
            current.useDynamicColor ? 'Dynamic' : 'Classic',
          if (current.effectiveUseAmoledDark) 'AMOLED',
        ];
      case _SettingsCategory.browsing:
        return [
          current.gridColumns == null
              ? 'Auto grid'
              : '${current.gridColumns} cols',
          '${current.postsPerPage}/page',
          if (current.leftHandedMode) 'Left-handed',
        ];
      case _SettingsCategory.media:
        final isMobile = widget.networkStatusService.isMobileData;
        final gridRes = isMobile
            ? current.mobileGridResolution
            : current.gridResolution;
        final viewerRes = isMobile
            ? current.mobileViewerResolution
            : current.viewerResolution;
        return [
          'Grid: ${_resolutionLabel(gridRes)}',
          'View: ${_resolutionLabel(viewerRes)}',
          ImageCacheService.formatLimitMb(current.imageCacheMaxSizeMb),
        ];
      case _SettingsCategory.downloads:
        final hasCustomDownloadDir =
            current.downloadDirectory != null &&
            current.downloadDirectory!.isNotEmpty;
        return [
          hasCustomDownloadDir
              ? (current.downloadDirectoryLabel ?? 'Custom folder')
              : 'Default folder',
          if (widget.backupService != null) 'JSON backup',
        ];
      case _SettingsCategory.tools:
        return [
          if (widget.followedTagsRepository != null)
            '${widget.followedTagsRepository!.tagCount} followed',
          current.aiTaggingEnabled ? 'AI on' : 'AI off',
        ];
    }
  }

  String _resolutionLabel(ImageResolution resolution) => switch (resolution) {
    ImageResolution.preview => 'Preview',
    ImageResolution.sample => 'Sample',
    ImageResolution.full => 'Full',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final settingsRepository = widget.settingsRepository;
    final networkStatusService = widget.networkStatusService;
    final imageCacheService = widget.imageCacheService;
    final permissionsController = widget.permissionsController;
    final storageService = widget.storageService;
    final downloadMetadataUpdater = widget.downloadMetadataUpdater;
    final backupService = widget.backupService;
    final aiTaggerService = widget.aiTaggerService;
    final appIconService = widget.appIconService;
    final followedTagsRepository = widget.followedTagsRepository;
    final tagAutocompleteService = widget.tagAutocompleteService;
    final tagDatabaseRepository = widget.tagDatabaseRepository;
    final onOpenSiteSettings = widget.onOpenSiteSettings;
    final onBackupRestored = widget.onBackupRestored;
    final onWifiOnlyChanged = widget.onWifiOnlyChanged;
    final onFollowedTagsSyncIntervalChanged =
        widget.onFollowedTagsSyncIntervalChanged;
    final onRequestNotificationPermission =
        widget.onRequestNotificationPermission;

    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) => ListenableBuilder(
          listenable: Listenable.merge([
            settingsRepository,
            ?followedTagsRepository,
          ]),
          builder: (context, _) {
            final current = settingsRepository.settings;
            final isTwoPane = _isTwoPaneLayout(
              context,
              availableWidth: constraints.maxWidth,
            );
            final effectiveCategory =
                _selectedCategory ??
                (isTwoPane ? _SettingsCategory.appearance : null);
            bool matches(_SettingsCategory category, String keywords) =>
                _matches(category, keywords, isTwoPane: isTwoPane);

            final cards = <Widget>[];

            // --- Browsing: Personalized Feed ---
            if (widget.onResetFeedTuning != null &&
                matches(
                  _SettingsCategory.browsing,
                  'feed tuning reset personalized recommendations algorithm dismissed',
                )) {
              cards.add(
                _SettingsSectionCard(
                  icon: Icons.auto_awesome_outlined,
                  title: 'Personalized Feed',
                  child: ListTile(
                    key: const ValueKey('settings_reset_feed_tuning_tile'),
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.restart_alt_rounded),
                    title: const Text('Reset Feed tuning'),
                    subtitle: const Text(
                      'Clear local Feed interaction signals and dismissed posts',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _confirmResetFeedTuning(context),
                  ),
                ),
              );
            }

            // --- Browsing: Layout & Paging ---
            if (matches(
              _SettingsCategory.browsing,
              'grid splits columns layout square 1:1 aspect ratio thumbnails '
              'infinite view scroll justified paged google post view mode '
              'viewed history animate videos new post pills badge badges unseen '
              'posts per page limit paging'
              '${widget.onOpenBlacklist != null ? ' blacklist rules' : ''}',
            )) {
              cards.add(
                _SettingsSectionCard(
                  icon: Icons.grid_view_rounded,
                  title: 'Layout & paging',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const AppSectionHeader(
                        title: 'Grid layout',
                        variant: AppSectionHeaderVariant.groupLabel,
                        showTrailingDivider: true,
                      ),
                      const SizedBox(height: 8),
                      Text('Grid splits', style: theme.textTheme.labelLarge),
                      const SizedBox(height: 4),
                      Text(
                        'Auto uses 2 columns vertically on phones and scales up on wider screens.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          ChoiceChip(
                            label: const Text('Auto'),
                            selected: current.gridColumns == null,
                            onSelected: (_) =>
                                settingsRepository.setGridColumns(null),
                          ),
                          for (final count in [1, 2, 3, 4, 5, 6])
                            ChoiceChip(
                              label: Text('$count'),
                              selected: current.gridColumns == count,
                              onSelected: (_) =>
                                  settingsRepository.setGridColumns(count),
                            ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Text('Post view mode', style: theme.textTheme.labelLarge),
                      const SizedBox(height: 4),
                      Text(
                        switch (current.postGridViewMode) {
                          PostGridViewMode.infiniteView =>
                            'Natural aspect ratio with seamless infinite scrolling that keeps the next ${current.postsPerPage} posts preloaded ahead of your current scroll point.',
                          PostGridViewMode.justifiedPaged => 'Natural aspect ratio justified rows (Google Images-style), navigated page by page (‹ Page N ›).',
                          PostGridViewMode.squarePaged =>
                            'Uniform 1:1 square thumbnails, page by page.',
                        },
                        key: const ValueKey(
                          'settings_post_grid_mode_description',
                        ),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        key: const ValueKey('settings_post_grid_mode_selector'),
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          ChoiceChip(
                            key: const ValueKey('settings_infinite_view_chip'),
                            avatar: const Icon(
                              Icons.all_inclusive_rounded,
                              size: 18,
                            ),
                            label: const Text('Infinite View'),
                            selected:
                                current.postGridViewMode ==
                                PostGridViewMode.infiniteView,
                            onSelected: (_) =>
                                settingsRepository.setPostGridViewMode(
                                  PostGridViewMode.infiniteView,
                                ),
                          ),
                          ChoiceChip(
                            key: const ValueKey(
                              'settings_justified_paged_chip',
                            ),
                            avatar: const Icon(
                              Icons.view_quilt_rounded,
                              size: 18,
                            ),
                            label: const Text('Justified (Paged)'),
                            selected:
                                current.postGridViewMode ==
                                PostGridViewMode.justifiedPaged,
                            onSelected: (_) =>
                                settingsRepository.setPostGridViewMode(
                                  PostGridViewMode.justifiedPaged,
                                ),
                          ),
                          ChoiceChip(
                            key: const ValueKey('settings_square_grid_switch'),
                            avatar: const Icon(Icons.grid_on_rounded, size: 18),
                            label: const Text('1:1 Square'),
                            selected:
                                current.postGridViewMode ==
                                PostGridViewMode.squarePaged,
                            onSelected: (_) =>
                                settingsRepository.setPostGridViewMode(
                                  PostGridViewMode.squarePaged,
                                ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      const AppSectionHeader(
                        title: 'View history & media',
                        variant: AppSectionHeaderVariant.groupLabel,
                        showTrailingDivider: true,
                      ),
                      const SizedBox(height: 4),
                      SwitchListTile(
                        key: const ValueKey('settings_dim_viewed_switch'),
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Dim already-viewed posts'),
                        subtitle: const Text(
                          'Subtly dim posts in search feeds that are already in your view history.',
                        ),
                        value: current.dimViewedPosts,
                        onChanged: settingsRepository.setDimViewedPosts,
                      ),
                      SwitchListTile(
                        key: const ValueKey('settings_hide_viewed_switch'),
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Hide already-viewed posts'),
                        subtitle: const Text(
                          'Hide posts in main feeds that are already in your view history.',
                        ),
                        value: current.hideViewedPosts,
                        onChanged: settingsRepository.setHideViewedPosts,
                      ),
                      SwitchListTile(
                        key: const ValueKey(
                          'settings_mark_viewed_from_grid_switch',
                        ),
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Mark posts as viewed in main menu'),
                        subtitle: const Text(
                          'Count posts seen while browsing the main feed grid as viewed.',
                        ),
                        value: current.markViewedFromGrid,
                        onChanged: settingsRepository.setMarkViewedFromGrid,
                      ),
                      SwitchListTile(
                        key: const ValueKey(
                          'settings_mark_viewed_on_open_switch',
                        ),
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Mark posts as viewed when opened'),
                        subtitle: const Text(
                          'Count a post as viewed when you open it in the post view menu.',
                        ),
                        value: current.markViewedOnOpen,
                        onChanged: settingsRepository.setMarkViewedOnOpen,
                      ),
                      SwitchListTile(
                        key: const ValueKey(
                          'settings_animate_grid_videos_switch',
                        ),
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Animate videos in grid'),
                        subtitle: const Text(
                          'Play muted looping video previews directly inside the post grid (uses more battery and data).',
                        ),
                        value: current.animateGridVideos,
                        onChanged: settingsRepository.setAnimateGridVideos,
                      ),
                      SwitchListTile(
                        key: const ValueKey(
                          'settings_show_new_post_pills_switch',
                        ),
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Show "NEW" badge on new posts'),
                        subtitle: const Text(
                          'Highlight newly arrived posts in Followed Tags and feeds with a NEW pill.',
                        ),
                        value: current.showNewPostPills,
                        onChanged: settingsRepository.setShowNewPostPills,
                      ),
                      if (widget.onOpenBlacklist != null)
                        ListTile(
                          key: const ValueKey('settings_blacklist_tile'),
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.visibility_off_outlined),
                          title: const Text('Blacklist rules'),
                          subtitle: const Text(
                            'Hide or blur posts matching tag rules (synced with your account)',
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () {
                            Navigator.of(context).pop();
                            widget.onOpenBlacklist!();
                          },
                        ),
                      const SizedBox(height: 12),
                      const AppSectionHeader(
                        title: 'Pagination',
                        variant: AppSectionHeaderVariant.groupLabel,
                        showTrailingDivider: true,
                      ),
                      const SizedBox(height: 8),
                      Text('Posts per page', style: theme.textTheme.labelLarge),
                      const SizedBox(height: 4),
                      Text(
                        'Presets scale up to e621\'s 320-post single-request limit, or set a custom amount (1–320). Also controls how many posts stay preloaded ahead in Infinite View.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final preset in AppSettings.postsPerPagePresets)
                            ChoiceChip(
                              key: ValueKey('posts_per_page_$preset'),
                              label: Text(
                                preset == 320 ? '320 (Max)' : '$preset',
                              ),
                              selected: current.postsPerPage == preset,
                              onSelected: (_) =>
                                  settingsRepository.setPostsPerPage(preset),
                            ),
                          ChoiceChip(
                            key: const ValueKey('posts_per_page_custom'),
                            label: Text(
                              AppSettings.postsPerPagePresets.contains(
                                    current.postsPerPage,
                                  )
                                  ? 'Custom…'
                                  : 'Custom (${current.postsPerPage})',
                            ),
                            selected: !AppSettings.postsPerPagePresets.contains(
                              current.postsPerPage,
                            ),
                            onSelected: (_) => _openCustomPostsPerPageDialog(
                              context,
                              current.postsPerPage,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            }

            // --- Media & Cache: Image Loading ---
            if (matches(
              _SettingsCategory.media,
              'image loading resolution preview sample full wifi mobile data preload data saver low bandwidth thumbnail',
            )) {
              cards.add(
                _SettingsSectionCard(
                  icon: Icons.photo_size_select_actual_outlined,
                  title: 'Image loading',
                  child: _ImageLoadingSettingsSection(
                    settingsRepository: settingsRepository,
                    networkStatusService: networkStatusService,
                  ),
                ),
              );
            }

            // --- Browsing: Actions, Gestures, Search Mode & Guides ---
            if (matches(
              _SettingsCategory.browsing,
              'actions gestures left handed mode upvote download favorite double tap search mode semantic tag cheatsheet guide keyboard shortcuts hotkeys desktop keybindings markdown dtext auto rotate landscape widescreen video orientation long press speed fast forward playback 2x quick edit tags pinned editor',
            )) {
              cards.add(
                _SettingsSectionCard(
                  icon: Icons.touch_app_rounded,
                  title: 'Actions, gestures & search',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const AppSectionHeader(
                        title: 'Playback & orientation',
                        variant: AppSectionHeaderVariant.groupLabel,
                        showTrailingDivider: true,
                      ),
                      const SizedBox(height: 4),
                      SwitchListTile(
                        key: const ValueKey(
                          'auto_rotate_widescreen_video_switch',
                        ),
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Auto-rotate widescreen videos'),
                        subtitle: const Text(
                          'Automatically rotate phones to landscape when entering fullscreen on widescreen videos.',
                        ),
                        value: current.autoRotateWidescreenVideos,
                        onChanged:
                            settingsRepository.setAutoRotateWidescreenVideos,
                      ),
                      SwitchListTile(
                        key: const ValueKey(
                          'auto_rotate_widescreen_images_switch',
                        ),
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Auto-rotate widescreen images'),
                        subtitle: const Text(
                          'Automatically rotate phones to landscape when tapping a widescreen image to view fullscreen.',
                        ),
                        value: current.autoRotateWidescreenImages,
                        onChanged:
                            settingsRepository.setAutoRotateWidescreenImages,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Video long-press speed',
                        style: theme.textTheme.labelLarge,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Hold anywhere on a video to temporarily speed up playback until you release.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        key: const ValueKey('video_long_press_speed_selector'),
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final speed
                              in AppSettings.videoLongPressSpeedPresets)
                            ChoiceChip(
                              key: ValueKey('video_long_press_speed_$speed'),
                              label: Text(_videoLongPressSpeedLabel(speed)),
                              selected: current.videoLongPressSpeed == speed,
                              onSelected: (_) => settingsRepository
                                  .setVideoLongPressSpeed(speed),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      const AppSectionHeader(
                        title: 'Interaction & editor',
                        variant: AppSectionHeaderVariant.groupLabel,
                        showTrailingDivider: true,
                      ),
                      const SizedBox(height: 4),
                      SwitchListTile(
                        key: const ValueKey('confirm_remove_from_pool_switch'),
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Confirm removing post from pool'),
                        subtitle: const Text(
                          'Ask before removing a post from a pool in the post viewer.',
                        ),
                        value: current.confirmRemoveFromPool,
                        onChanged: settingsRepository.setConfirmRemoveFromPool,
                      ),
                      SwitchListTile(
                        key: const ValueKey('left_handed_mode_switch'),
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Left-handed mode'),
                        subtitle: const Text(
                          'Move the drawer to the right edge (swipe right-to-left) and mirror search bar, batch bar, and viewer actions.',
                        ),
                        value: current.leftHandedMode,
                        onChanged: settingsRepository.setLeftHandedMode,
                      ),
                      SwitchListTile(
                        key: const ValueKey('prefer_markdown_input_switch'),
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          'Write in Markdown (convert to DText)',
                        ),
                        subtitle: const Text(
                          'Global formatting mode for all text editors. Off uses native DText (default); on writes in Markdown with live DText conversion.',
                        ),
                        value: current.preferMarkdownInput,
                        onChanged: settingsRepository.setPreferMarkdownInput,
                      ),
                      SwitchListTile(
                        key: const ValueKey('upvote_on_favorite_switch'),
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Upvote when favoriting'),
                        subtitle: const Text(
                          'Automatically upvote a post whenever you add it to favorites.',
                        ),
                        value: current.upvoteOnFavorite,
                        onChanged: settingsRepository.setUpvoteOnFavorite,
                      ),
                      SwitchListTile(
                        key: const ValueKey('download_on_favorite_switch'),
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Download when favoriting'),
                        subtitle: const Text(
                          'Automatically save the original file whenever you add a post to favorites.',
                        ),
                        value: current.downloadOnFavorite,
                        onChanged: settingsRepository.setDownloadOnFavorite,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Double-tap post action',
                        style: theme.textTheme.labelLarge,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Action triggered when you double-tap a post image in search feeds or the post viewer.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final action in DoubleTapAction.values)
                            ChoiceChip(
                              key: ValueKey('double_tap_action_${action.name}'),
                              label: Text(_doubleTapActionLabel(action)),
                              selected: current.doubleTapAction == action,
                              onSelected: (_) =>
                                  settingsRepository.setDoubleTapAction(action),
                            ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      const AppSectionHeader(
                        title: 'Search & guides',
                        variant: AppSectionHeaderVariant.groupLabel,
                        showTrailingDivider: true,
                      ),
                      if (!current.isSearchBarButtonVisible(
                        SearchBarButton.searchMode,
                      )) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Search bar mode',
                          style: theme.textTheme.labelLarge,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Choose standard e621 tag syntax or plain-English semantic search.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            ChoiceChip(
                              key: const ValueKey('search_mode_tags_chip'),
                              label: const Text('Tag search'),
                              selected:
                                  current.searchBarMode == SearchBarMode.tags,
                              onSelected: (_) => settingsRepository
                                  .setSearchBarMode(SearchBarMode.tags),
                            ),
                            ChoiceChip(
                              key: const ValueKey('search_mode_semantic_chip'),
                              label: const Text('Semantic search'),
                              selected:
                                  current.searchBarMode ==
                                  SearchBarMode.semantic,
                              onSelected: (_) => settingsRepository
                                  .setSearchBarMode(SearchBarMode.semantic),
                            ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 8),
                      ListTile(
                        key: const ValueKey('settings_quick_edit_tags_tile'),
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.push_pin_outlined),
                        title: const Text('Quick edit tags'),
                        subtitle: Text(
                          current.quickEditTags.isEmpty
                              ? 'No pinned tags • Long-press any tag in Post Viewer to pin for 1-tap editing'
                              : '${current.quickEditTags.length} pinned tag${current.quickEditTags.length == 1 ? '' : 's'} • Tap to inspect or remove',
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => _openQuickEditTagsDialog(context),
                      ),
                      ListTile(
                        key: const ValueKey('settings_gestures_guide_tile'),
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.gesture_rounded),
                        title: const Text('Hidden gestures guide'),
                        subtitle: const Text(
                          'Review swipe, double-tap, and long-press shortcuts.',
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => showGesturesGuideSheet(
                          context: context,
                          leftHandedMode: current.leftHandedMode,
                        ),
                      ),
                      ListTile(
                        key: const ValueKey('settings_keyboard_shortcuts_tile'),
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.keyboard_rounded),
                        title: const Text('Keyboard shortcuts'),
                        subtitle: const Text(
                          'Browse all keyboard navigation, search, and viewer shortcuts.',
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () =>
                            showKeyboardShortcutsGuideSheet(context: context),
                      ),
                      ListTile(
                        key: const ValueKey('settings_search_cheatsheet_tile'),
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.menu_book_rounded),
                        title: const Text('Search cheatsheet'),
                        subtitle: const Text(
                          'Learn -exclude, ~or, wildcards, metatags, and ranges.',
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () =>
                            showSearchCheatsheetGuideSheet(context: context),
                      ),
                    ],
                  ),
                ),
              );
            }

            // --- Appearance: Theme, Dynamic Colors, Palettes, AMOLED, Logos & Support ---
            final showMonetizedAppearance = isMonetizationEnabledForPlatform();
            if (matches(
              _SettingsCategory.appearance,
              'theme light dark system dynamic colors palette amoled oled black custom app logo icon support donate patreon github sponsors supporter',
            )) {
              cards.add(
                _SettingsSectionCard(
                  icon: Icons.palette_outlined,
                  title: 'Appearance',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _LiveAppearancePreviewCard(
                        themeModeLabel: _themeModeLabel(current.themeMode),
                        paletteName:
                            current.effectiveThemePalette !=
                                AppThemePalette.defaultBlue
                            ? AppThemePalettes.byPalette(
                                current.effectiveThemePalette,
                              ).name
                            : (current.useDynamicColor ? 'Dynamic' : 'Classic'),
                        isAmoled:
                            current.effectiveUseAmoledDark &&
                            theme.brightness == Brightness.dark,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Choose light, dark, or follow your device theme.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final mode in AppThemeMode.values)
                            ChoiceChip(
                              key: ValueKey('theme_mode_${mode.name}'),
                              showCheckmark: false,
                              avatar: Icon(
                                _themeModeIcon(mode),
                                size: 16,
                                color: current.themeMode == mode
                                    ? colors.onSecondaryContainer
                                    : colors.onSurfaceVariant,
                              ),
                              label: Text(_themeModeLabel(mode)),
                              selected: current.themeMode == mode,
                              onSelected: (_) =>
                                  settingsRepository.setThemeMode(mode),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Builder(
                        builder: (context) {
                          final isOverriddenByCustomPalette =
                              current.effectiveThemePalette !=
                              AppThemePalette.defaultBlue;
                          final activePaletteName = AppThemePalettes.byPalette(
                            current.effectiveThemePalette,
                          ).name;
                          return SwitchListTile(
                            key: const ValueKey(
                              'settings_dynamic_color_switch',
                            ),
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Dynamic colors'),
                            subtitle: Text(
                              isOverriddenByCustomPalette
                                  ? 'Overridden by "$activePaletteName" palette. Switch back to e305 Classic to use Dynamic colors.'
                                  : 'Match wallpaper/system colors when supported by your device',
                            ),
                            value: current.useDynamicColor,
                            onChanged: isOverriddenByCustomPalette
                                ? null
                                : settingsRepository.setUseDynamicColor,
                          );
                        },
                      ),
                      const SizedBox(height: 12),
                      SupporterThemePickerSection(
                        settingsRepository: settingsRepository,
                      ),
                      const SizedBox(height: 12),
                      SupporterAppIconPickerSection(
                        settingsRepository: settingsRepository,
                        appIconService: appIconService,
                      ),
                      const SizedBox(height: 8),
                      ListTile(
                        key: const ValueKey('settings_support_e305_tile'),
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          (showMonetizedAppearance && current.isSupporter)
                              ? Icons.favorite_rounded
                              : Icons.favorite_border_rounded,
                          color: colors.primary,
                        ),
                        title: Text(
                          (showMonetizedAppearance && current.isSupporter)
                              ? 'Support e305 (Supporter)'
                              : 'Support e305',
                        ),
                        subtitle: Text(
                          (showMonetizedAppearance && current.isSupporter)
                              ? 'Thank you for supporting open-source development!'
                              : 'Voluntary support for open-source development on Patreon.',
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => _openSupportFromSettings(context),
                      ),
                    ],
                  ),
                ),
              );
            }

            // --- Browsing: Hamburger Menu / Desktop Rail ---
            if (matches(
              _SettingsCategory.browsing,
              'hamburger menu drawer rail sidebar navigation sections customize',
            )) {
              cards.add(
                _SettingsSectionCard(
                  icon: Icons.menu_open_rounded,
                  title: 'Navigation menu',
                  child: ListenableBuilder(
                    listenable: Listenable.merge([
                      settingsRepository,
                      ?permissionsController,
                    ]),
                    builder: (context, _) {
                      final canModerate =
                          permissionsController?.permissions.canModerateQueue ==
                          true;
                      final eligibleSections = AppSectionRegistry.all
                          .where(
                            (s) => AppSectionRegistry.isSectionAvailable(
                              s,
                              canModerateQueue: canModerate,
                            ),
                          )
                          .toList(growable: false);
                      final visibleCount = eligibleSections
                          .where(
                            settingsRepository
                                .settings
                                .isSectionVisibleInDrawer,
                          )
                          .length;
                      return ListTile(
                        key: const ValueKey(
                          'settings_drawer_customization_tile',
                        ),
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.dashboard_customize_outlined),
                        title: const Text('Customize menu'),
                        subtitle: Text(
                          '$visibleCount of ${eligibleSections.length} sections shown • Show, hide, or reorder menu items',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () {
                          showDrawerCustomizationSheet(
                            context: context,
                            settingsRepository: settingsRepository,
                            canModerateQueue: canModerate,
                          );
                        },
                      );
                    },
                  ),
                ),
              );
            }

            // --- Browsing: Search Bar Buttons ---
            if (matches(
              _SettingsCategory.browsing,
              'search bar buttons hide show semantic filters refresh save search fork clear',
            )) {
              cards.add(
                _SettingsSectionCard(
                  icon: Icons.search_rounded,
                  title: 'Search bar buttons',
                  child: ListenableBuilder(
                    listenable: settingsRepository,
                    builder: (context, _) {
                      final currentSettings = settingsRepository.settings;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Choose which buttons appear in the action pill above the search bar. Only the menu and submit buttons stay inside the bar.',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ),
                              if (currentSettings
                                          .hiddenSearchBarButtons
                                          .length !=
                                      AppSettings
                                          .defaultHiddenSearchBarButtons
                                          .length ||
                                  !currentSettings.hiddenSearchBarButtons
                                      .containsAll(
                                        AppSettings
                                            .defaultHiddenSearchBarButtons,
                                      ))
                                TextButton(
                                  key: const ValueKey(
                                    'reset_search_bar_buttons_button',
                                  ),
                                  onPressed: () => settingsRepository
                                      .resetSearchBarButtons(),
                                  child: const Text('Reset'),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          for (final button in SearchBarButton.values)
                            SwitchListTile(
                              key: ValueKey(
                                'search_bar_button_toggle_${button.storageKey}',
                              ),
                              contentPadding: EdgeInsets.zero,
                              value: currentSettings.isSearchBarButtonVisible(
                                button,
                              ),
                              onChanged: (visible) => settingsRepository
                                  .setSearchBarButtonVisible(button, visible),
                              title: Text(button.label),
                              subtitle: Text(button.description),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              );
            }

            // --- Tools & Account: Site Settings & Followed Tags ---
            if ((onOpenSiteSettings != null ||
                    followedTagsRepository != null) &&
                matches(
                  _SettingsCategory.tools,
                  'site settings blacklist account profile followed tags sync notifications',
                )) {
              cards.add(
                _SettingsSectionCard(
                  icon: Icons.manage_accounts_outlined,
                  title: 'Account & followed tags',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (onOpenSiteSettings != null)
                        ListTile(
                          key: const ValueKey('settings_site_settings_tile'),
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.manage_accounts_outlined),
                          title: const Text('Site settings'),
                          subtitle: const Text(
                            'Blacklist, privacy, DMails & profile synced with your account',
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () {
                            Navigator.of(context).pop();
                            onOpenSiteSettings();
                          },
                        ),
                      if (widget.onOpenApiKeys != null)
                        ListTile(
                          key: const ValueKey('settings_api_keys_tile'),
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.vpn_key_outlined),
                          title: const Text('API keys & sessions'),
                          subtitle: const Text(
                            'Inspect active API keys, usage & expiration dates',
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () {
                            Navigator.of(context).pop();
                            widget.onOpenApiKeys!();
                          },
                        ),
                      if (widget.onOpenServerDiagnostics != null)
                        ListTile(
                          key: const ValueKey(
                            'settings_server_diagnostics_tile',
                          ),
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.monitor_heart_outlined),
                          title: const Text('Server status & diagnostics'),
                          subtitle: const Text(
                            'Check live latency, server health & outage status',
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () {
                            Navigator.of(context).pop();
                            widget.onOpenServerDiagnostics!();
                          },
                        ),
                      if (widget.onOpenDbExports != null)
                        ListTile(
                          key: const ValueKey('settings_db_exports_tile'),
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.storage_outlined),
                          title: const Text('Daily DB exports'),
                          subtitle: const Text(
                            'Browse & download daily e621/e926 CSV snapshots',
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () {
                            Navigator.of(context).pop();
                            widget.onOpenDbExports!();
                          },
                        ),
                      if (widget.onOpenSiteStats != null)
                        ListTile(
                          key: const ValueKey('settings_site_stats_tile'),
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.bar_chart_rounded),
                          title: const Text('Site statistics'),
                          subtitle: const Text(
                            'Live post, rating, format, tag & user counts',
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () {
                            Navigator.of(context).pop();
                            widget.onOpenSiteStats!();
                          },
                        ),
                      if (widget.onOpenHelpPages != null)
                        ListTile(
                          key: const ValueKey('settings_help_pages_tile'),
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.help_outline_rounded),
                          title: const Text('Official help & guides'),
                          subtitle: const Text(
                            'Uploading rules, tagging guidelines, DText & site help',
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () {
                            Navigator.of(context).pop();
                            widget.onOpenHelpPages!();
                          },
                        ),
                      if (followedTagsRepository != null)
                        ListenableBuilder(
                          listenable: followedTagsRepository,
                          builder: (context, _) {
                            final modeLabel =
                                followedTagsRepository.isUsingServerSync
                                ? 'Server'
                                : 'Local';
                            final intervalLabel = formatSyncIntervalLabel(
                              current.followedTagsSyncIntervalMinutes,
                            );
                            return ListTile(
                              key: const ValueKey(
                                'settings_followed_tags_tile',
                              ),
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.bookmarks_outlined),
                              title: const Text('Followed tags'),
                              subtitle: Text(
                                '${followedTagsRepository.tagCount} tags • $modeLabel • Background sync: $intervalLabel',
                              ),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () {
                                showFollowedTagsSettingsSheet(
                                  context: context,
                                  settingsRepository: settingsRepository,
                                  followedTagsRepository:
                                      followedTagsRepository,
                                  tagAutocompleteService:
                                      tagAutocompleteService,
                                  onBackgroundSyncIntervalChanged:
                                      onFollowedTagsSyncIntervalChanged,
                                  onRequestNotificationPermission:
                                      onRequestNotificationPermission,
                                );
                              },
                            );
                          },
                        ),
                      if (SecureSecretStore.instance.isUsingFallback)
                        const Padding(
                          padding: EdgeInsets.only(top: 8),
                          child: ExpressiveBannerCard(
                            key: ValueKey(
                              'settings_secure_storage_fallback_notice',
                            ),
                            tone: ExpressiveBannerTone.secondary,
                            message: 'OS keyring unavailable on this platform; API keys use local preferences fallback.',
                          ),
                        ),
                    ],
                  ),
                ),
              );
            }

            // --- Downloads & Backup ---
            if (matches(
              _SettingsCategory.downloads,
              'downloads folder filename template metadata updater rename',
            )) {
              cards.add(
                _SettingsSectionCard(
                  icon: Icons.download_outlined,
                  title: 'Downloads',
                  child: DownloadsSettingsSection(
                    settingsRepository: settingsRepository,
                    storageService: storageService,
                    downloadMetadataUpdater: downloadMetadataUpdater,
                  ),
                ),
              );
            }
            if (backupService != null &&
                matches(
                  _SettingsCategory.downloads,
                  'backup restore json export import api keys',
                )) {
              cards.add(
                _SettingsSectionCard(
                  icon: Icons.backup_outlined,
                  title: 'Backup & restore',
                  child: BackupSettingsSection(
                    settingsRepository: settingsRepository,
                    storageService: storageService,
                    backupService: backupService,
                    onBackupRestored: onBackupRestored,
                  ),
                ),
              );
            }

            // --- Media & Cache: Disk Image Cache ---
            if (matches(
              _SettingsCategory.media,
              'image cache disk storage clear limit mb gb',
            )) {
              cards.add(
                _SettingsSectionCard(
                  icon: Icons.cached_rounded,
                  title: 'Image cache',
                  child: _ImageCacheSection(
                    cacheService: imageCacheService,
                    maxSizeMb: current.imageCacheMaxSizeMb,
                    onLimitChanged: (mb) async {
                      await settingsRepository.setImageCacheMaxSizeMb(mb);
                      await imageCacheService.setMaxSizeBytes(
                        mb * ImageCacheService.bytesPerMb,
                      );
                    },
                  ),
                ),
              );
            }

            // --- Tools: AI Auto-Tagger ---
            if (matches(
              _SettingsCategory.tools,
              'ai auto tagger onnx huggingface gemini claude openai apple intelligence model',
            )) {
              cards.add(
                _SettingsSectionCard(
                  icon: Icons.auto_awesome_outlined,
                  title: 'AI Auto-Tagging',
                  child: AiTaggerSettingsSection(
                    settingsRepository: settingsRepository,
                    aiTaggerService: aiTaggerService,
                    tagDatabaseRepository: tagDatabaseRepository,
                    showSectionHeader: false,
                  ),
                ),
              );
            }

            // --- Tools: Tag Database ---
            if (tagDatabaseRepository != null &&
                matches(
                  _SettingsCategory.tools,
                  'tag database offline autocomplete dnp avoid posting sync csv',
                )) {
              cards.add(
                _SettingsSectionCard(
                  icon: Icons.sell_outlined,
                  title: 'Tag autocomplete database',
                  child: _TagDatabaseSection(
                    repository: tagDatabaseRepository,
                    wifiOnly: current.tagDbWifiOnly,
                    onWifiOnlyChanged: (value) async {
                      await settingsRepository.setTagDbWifiOnly(value);
                      await onWifiOnlyChanged?.call(value);
                    },
                  ),
                ),
              );
            }

            final showingCategoryMenu =
                !isTwoPane &&
                _selectedCategory == null &&
                !_hasActiveSearchQuery;

            final categoriesScroll = SingleChildScrollView(
              key: const ValueKey('settings_categories_scroll'),
              controller: _categoriesScrollController,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < _SettingsCategory.values.length; i++) ...[
                    if (i > 0) const SizedBox(height: 8),
                    _SettingsCategoryTile(
                      key: ValueKey(
                        'settings_category_${_SettingsCategory.values[i].name}',
                      ),
                      icon: _categoryIcon(_SettingsCategory.values[i]),
                      title: _categoryLabel(_SettingsCategory.values[i]),
                      subtitle: _categorySubtitle(_SettingsCategory.values[i]),
                      summaryChips: _categorySummaryChips(
                        _SettingsCategory.values[i],
                        current,
                        showMonetizedAppearance: showMonetizedAppearance,
                      ),
                      selected:
                          isTwoPane &&
                          !_hasActiveSearchQuery &&
                          effectiveCategory == _SettingsCategory.values[i],
                      onTap: () {
                        final target = _SettingsCategory.values[i];
                        final isReselect =
                            isTwoPane &&
                            !_hasActiveSearchQuery &&
                            effectiveCategory == target;
                        if (isReselect) {
                          jumpScrollControllerToTop(_detailsScrollController);
                          return;
                        }
                        setState(() {
                          _selectedCategory = target;
                          if (isTwoPane && _hasActiveSearchQuery) {
                            _searchController.clear();
                            _isSearching = false;
                          }
                        });
                      },
                    ),
                  ],
                ],
              ),
            );

            final detailsPane = cards.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: ExpressiveEmptyState(
                        icon: Icons.search_off_rounded,
                        title: 'No settings matched your search.',
                        action: FilledButton.tonal(
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _isSearching = false);
                          },
                          child: const Text('Clear search'),
                        ),
                      ),
                    ),
                  )
                : SingleChildScrollView(
                    key: ValueKey(
                      'settings_details_scroll_${effectiveCategory?.name ?? 'search'}',
                    ),
                    controller: _detailsScrollController,
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < cards.length; i++) ...[
                          if (i > 0) const SizedBox(height: 12),
                          cards[i],
                        ],
                      ],
                    ),
                  );

            return PopScope(
              canPop: (isTwoPane || _selectedCategory == null) && !_isSearching,
              onPopInvokedWithResult: (didPop, _) {
                if (didPop) return;
                setState(() {
                  if (_isSearching) {
                    _searchController.clear();
                    _isSearching = false;
                  } else if (!isTwoPane && _selectedCategory != null) {
                    _selectedCategory = null;
                  }
                });
              },
              child: Column(
                mainAxisSize: isTwoPane ? MainAxisSize.max : MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_isSearching)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              key: const ValueKey('settings_search_input'),
                              controller: _searchController,
                              autofocus: true,
                              onChanged: (_) => setState(() {}),
                              decoration: InputDecoration(
                                hintText: 'Search settings…',
                                prefixIcon: const Icon(Icons.search_rounded),
                                suffixIcon: IconButton(
                                  tooltip: 'Close search',
                                  onPressed: () {
                                    _searchController.clear();
                                    setState(() => _isSearching = false);
                                  },
                                  icon: const Icon(Icons.close_rounded),
                                ),
                                filled: true,
                                fillColor: colors.surfaceContainerHighest
                                    .withValues(alpha: 0.5),
                              ),
                            ),
                          ),
                          IconButton(
                            key: const ValueKey('settings_close_button'),
                            tooltip: 'Close',
                            onPressed: () => Navigator.of(context).pop(),
                            icon: const Icon(Icons.close_rounded),
                          ),
                        ],
                      ),
                    )
                  else
                    ExpressiveHeaderBar(
                      icon: (!isTwoPane && _selectedCategory != null)
                          ? _categoryIcon(_selectedCategory!)
                          : Icons.settings_outlined,
                      title: (!isTwoPane && _selectedCategory != null)
                          ? _categoryLabel(_selectedCategory!)
                          : 'Settings',
                      leading: (!isTwoPane && _selectedCategory != null)
                          ? IconButton(
                              key: const ValueKey('settings_back_button'),
                              tooltip: 'Back to categories',
                              onPressed: () =>
                                  setState(() => _selectedCategory = null),
                              icon: const Icon(Icons.arrow_back_rounded),
                            )
                          : null,
                      trailing: [
                        IconButton(
                          key: const ValueKey('settings_search_toggle_button'),
                          tooltip: 'Search settings',
                          onPressed: () => setState(() => _isSearching = true),
                          icon: const Icon(Icons.search_rounded),
                        ),
                        IconButton(
                          key: const ValueKey('settings_close_button'),
                          tooltip: 'Close',
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                  const Divider(height: 1),
                  if (isTwoPane)
                    Expanded(
                      child: HingeAwareTwoPane(
                        key: const ValueKey('settings_two_pane_layout'),
                        fallbackLeftWidth: 310,
                        left: categoriesScroll,
                        right: detailsPane,
                      ),
                    )
                  else
                    Flexible(
                      child: showingCategoryMenu
                          ? categoriesScroll
                          : detailsPane,
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  String _themeModeLabel(AppThemeMode mode) => switch (mode) {
    AppThemeMode.system => 'System',
    AppThemeMode.light => 'Light',
    AppThemeMode.dark => 'Dark',
  };

  IconData _themeModeIcon(AppThemeMode mode) => switch (mode) {
    AppThemeMode.system => Icons.brightness_auto_rounded,
    AppThemeMode.light => Icons.light_mode_rounded,
    AppThemeMode.dark => Icons.dark_mode_rounded,
  };

  String _videoLongPressSpeedLabel(double speed) =>
      speed == speed.roundToDouble() ? '${speed.toInt()}×' : '$speed×';

  String _doubleTapActionLabel(DoubleTapAction action) => switch (action) {
    DoubleTapAction.favorite => 'Favorite',
    DoubleTapAction.upvote => 'Upvote',
    DoubleTapAction.downvote => 'Downvote',
    DoubleTapAction.download => 'Download',
    DoubleTapAction.none => 'Off',
  };

  Future<void> _openCustomPostsPerPageDialog(
    BuildContext context,
    int currentValue,
  ) async {
    final chosen = await showDialog<int>(
      context: context,
      builder: (_) => _CustomPostsPerPageDialog(initialValue: currentValue),
    );

    if (chosen != null) {
      await widget.settingsRepository.setPostsPerPage(chosen);
    }
  }

  Future<void> _openQuickEditTagsDialog(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (_) =>
          _QuickEditTagsDialog(settingsRepository: widget.settingsRepository),
    );
  }
}

class _SettingsCategoryTile extends StatelessWidget {
  const _SettingsCategoryTile({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.summaryChips,
    required this.onTap,
    this.selected = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final List<String> summaryChips;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final cardBorderSide = selected
        ? BorderSide(color: colors.primary, width: 1.5)
        : amoledHairlineBorderSide(context);
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: selected ? colors.secondaryContainer : colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: cardBorderSide,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, size: 20, color: colors.onPrimaryContainer),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    if (summaryChips.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        children: [
                          for (final chip in summaryChips)
                            AppStatusPill(
                              label: chip,
                              tone: AppStatusTone.neutral,
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.chevron_right_rounded, color: colors.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

class _LiveAppearancePreviewCard extends StatelessWidget {
  const _LiveAppearancePreviewCard({
    required this.themeModeLabel,
    required this.paletteName,
    required this.isAmoled,
  });

  final String themeModeLabel;
  final String paletteName;
  final bool isAmoled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final modeCaption = isAmoled
        ? '$themeModeLabel · AMOLED · $paletteName'
        : '$themeModeLabel · $paletteName';

    return AnimatedContainer(
      key: const ValueKey('settings_live_appearance_preview'),
      duration: Durations.medium2,
      curve: Curves.easeOutCubic,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: colors.outlineVariant.withValues(alpha: 0.65),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Container(
                  height: 24,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: colors.outlineVariant.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.search_rounded,
                        size: 14,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Container(
                          height: 8,
                          decoration: BoxDecoration(
                            color: colors.onSurface.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  'S',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.onPrimaryContainer,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: Container(
                  height: 36,
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: colors.primaryContainer.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  alignment: Alignment.bottomLeft,
                  child: Icon(
                    Icons.favorite_rounded,
                    size: 12,
                    color: colors.onPrimaryContainer,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: Container(
                  height: 36,
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: colors.secondaryContainer.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  alignment: Alignment.bottomRight,
                  child: Container(
                    width: 12,
                    height: 4,
                    decoration: BoxDecoration(
                      color: colors.onSecondaryContainer.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: Container(
                  height: 36,
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: colors.tertiaryContainer.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  alignment: Alignment.bottomLeft,
                  child: Container(
                    width: 16,
                    height: 4,
                    decoration: BoxDecoration(
                      color: colors.onTertiaryContainer.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                'Live preview',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              Flexible(
                child: Text(
                  modeCaption,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SettingsSectionCard extends StatelessWidget {
  const _SettingsSectionCard({
    required this.icon,
    required this.title,
    required this.child,
  });

  final IconData icon;
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppSectionHeader(icon: icon, title: title),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }
}

class _QuickEditTagsDialog extends StatefulWidget {
  const _QuickEditTagsDialog({required this.settingsRepository});

  final SettingsRepository settingsRepository;

  @override
  State<_QuickEditTagsDialog> createState() => _QuickEditTagsDialogState();
}

class _QuickEditTagsDialogState extends State<_QuickEditTagsDialog> {
  bool _clearing = false;

  Future<void> _clearAll() async {
    if (_clearing) return;
    setState(() => _clearing = true);
    try {
      final snapshot = List<String>.of(
        widget.settingsRepository.settings.quickEditTags,
      );
      for (final tag in snapshot) {
        await widget.settingsRepository.removeQuickEditTag(tag);
      }
    } finally {
      if (mounted) {
        setState(() => _clearing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.settingsRepository,
      builder: (context, _) {
        final tags = widget.settingsRepository.settings.quickEditTags;
        final theme = Theme.of(context);
        final colors = theme.colorScheme;
        return ExpressiveDialog(
          icon: Icons.push_pin_outlined,
          title: 'Quick edit tags',
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420, maxHeight: 360),
            child: tags.isEmpty
                ? Text(
                    'No quick edit tags pinned yet. Long-press any tag in the Post Viewer and choose "Add to quick edit tags".',
                    key: const ValueKey('quick_edit_tags_empty_state'),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  )
                : SingleChildScrollView(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final tag in tags)
                          InputChip(
                            key: ValueKey('settings_quick_edit_tag_chip_$tag'),
                            label: Text(tag, overflow: TextOverflow.ellipsis),
                            onDeleted: _clearing
                                ? null
                                : () => widget.settingsRepository
                                      .removeQuickEditTag(tag),
                            deleteButtonTooltipMessage: 'Remove $tag',
                          ),
                      ],
                    ),
                  ),
          ),
          actions: [
            if (tags.isNotEmpty)
              TextButton(
                key: const ValueKey('quick_edit_tags_clear_all_button'),
                onPressed: _clearing ? null : _clearAll,
                child: const Text('Clear all'),
              ),
            FilledButton(
              key: const ValueKey('quick_edit_tags_done_button'),
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Done'),
            ),
          ],
        );
      },
    );
  }
}

class _CustomPostsPerPageDialog extends StatefulWidget {
  const _CustomPostsPerPageDialog({required this.initialValue});

  final int initialValue;

  @override
  State<_CustomPostsPerPageDialog> createState() =>
      _CustomPostsPerPageDialogState();
}

class _CustomPostsPerPageDialogState extends State<_CustomPostsPerPageDialog> {
  late final TextEditingController _controller;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: '${widget.initialValue}');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final parsed = int.tryParse(_controller.text.trim());
    if (parsed == null ||
        parsed < AppSettings.minPostsPerPage ||
        parsed > AppSettings.maxPostsPerPage) {
      setState(() {
        _errorText =
            'Enter a number between ${AppSettings.minPostsPerPage} and ${AppSettings.maxPostsPerPage}.';
      });
      return;
    }
    Navigator.of(context).pop(parsed);
  }

  @override
  Widget build(BuildContext context) {
    return ExpressiveDialog(
      icon: Icons.view_list_rounded,
      title: 'Custom posts per page',
      content: TextField(
        key: const ValueKey('custom_posts_per_page_input'),
        controller: _controller,
        autofocus: true,
        keyboardType: TextInputType.number,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(
          labelText: 'Posts per page (1–320)',
          errorText: _errorText,
          border: const OutlineInputBorder(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Save')),
      ],
    );
  }
}

class _ImageLoadingSettingsSection extends StatefulWidget {
  const _ImageLoadingSettingsSection({
    required this.settingsRepository,
    required this.networkStatusService,
  });

  final SettingsRepository settingsRepository;
  final NetworkStatusService networkStatusService;

  @override
  State<_ImageLoadingSettingsSection> createState() =>
      _ImageLoadingSettingsSectionState();
}

class _ImageLoadingSettingsSectionState
    extends State<_ImageLoadingSettingsSection> {
  late bool _editingMobile;

  @override
  void initState() {
    super.initState();
    _editingMobile = widget.networkStatusService.isMobileData;
  }

  String _resolutionLabel(ImageResolution resolution) => switch (resolution) {
    ImageResolution.preview => 'Preview',
    ImageResolution.sample => 'Sample',
    ImageResolution.full => 'Full',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.settingsRepository,
        widget.networkStatusService,
      ]),
      builder: (context, _) {
        final current = widget.settingsRepository.settings;
        final isMobileActive = widget.networkStatusService.isMobileData;
        final isWifiActive = widget.networkStatusService.isWifi;

        final gridRes = _editingMobile
            ? current.mobileGridResolution
            : current.gridResolution;
        final viewerRes = _editingMobile
            ? current.mobileViewerResolution
            : current.viewerResolution;
        final preloadEnabled = _editingMobile
            ? current.preloadImagesOnMobileData
            : current.preloadImagesOnWifi;
        final preloadViewerEnabled = _editingMobile
            ? current.preloadViewerResolutionOnMobileData
            : current.preloadViewerResolutionOnWifi;
        final dataSaverEnabled = _editingMobile
            ? current.lowDataMobileGrid
            : current.lowDataWifiGrid;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Configure resolutions and page preloading separately for Wi-Fi and mobile data.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, segConstraints) {
                final hideIcons =
                    segConstraints.maxWidth < 340 ||
                    MediaQuery.textScalerOf(context).scale(14) > 20;
                return SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment<bool>(
                      value: false,
                      icon: hideIcons
                          ? null
                          : const Icon(Icons.wifi_rounded, size: 18),
                      label: Text(
                        key: const ValueKey('image_loading_tab_wifi'),
                        isWifiActive ? 'Wi-Fi (Active)' : 'Wi-Fi',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    ButtonSegment<bool>(
                      value: true,
                      icon: hideIcons
                          ? null
                          : const Icon(
                              Icons.signal_cellular_alt_rounded,
                              size: 18,
                            ),
                      label: Text(
                        key: const ValueKey('image_loading_tab_mobile'),
                        isMobileActive ? 'Mobile data (Active)' : 'Mobile data',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                  selected: {_editingMobile},
                  onSelectionChanged: (selection) {
                    setState(() => _editingMobile = selection.first);
                  },
                );
              },
            ),
            const SizedBox(height: 16),
            Text('Grid preview resolution', style: theme.textTheme.labelLarge),
            const SizedBox(height: 4),
            Text(
              'Lower resolution loads posts faster while scrolling the main feed.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final option in ImageResolution.values)
                  ChoiceChip(
                    key: ValueKey(
                      _editingMobile
                          ? 'mobile_grid_resolution_${option.name}'
                          : 'grid_resolution_${option.name}',
                    ),
                    label: Text(_resolutionLabel(option)),
                    selected: gridRes == option,
                    onSelected: (_) {
                      if (_editingMobile) {
                        widget.settingsRepository.setMobileGridResolution(
                          option,
                        );
                      } else {
                        widget.settingsRepository.setGridResolution(option);
                      }
                    },
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Text('Post viewer resolution', style: theme.textTheme.labelLarge),
            const SizedBox(height: 4),
            Text(
              'Resolution loaded when you open a post.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final option in ImageResolution.values)
                  ChoiceChip(
                    key: ValueKey(
                      _editingMobile
                          ? 'mobile_viewer_resolution_${option.name}'
                          : 'viewer_resolution_${option.name}',
                    ),
                    label: Text(_resolutionLabel(option)),
                    selected: viewerRes == option,
                    onSelected: (_) {
                      if (_editingMobile) {
                        widget.settingsRepository.setMobileViewerResolution(
                          option,
                        );
                      } else {
                        widget.settingsRepository.setViewerResolution(option);
                      }
                    },
                  ),
              ],
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              key: ValueKey(
                _editingMobile
                    ? 'preload_mobile_data_switch'
                    : 'preload_wifi_switch',
              ),
              contentPadding: EdgeInsets.zero,
              title: Text(
                _editingMobile
                    ? 'Preload pages on mobile data'
                    : 'Preload pages on Wi-Fi',
              ),
              subtitle: Text(
                dataSaverEnabled
                    ? 'Paused while Data saver is enabled.'
                    : (_editingMobile
                          ? 'Preloads every image on the current page and next 3 pages on mobile data.'
                          : 'Preloads every image on the current page and next 3 pages on Wi-Fi.'),
              ),
              value: dataSaverEnabled ? false : preloadEnabled,
              onChanged: dataSaverEnabled
                  ? null
                  : (enabled) {
                      if (_editingMobile) {
                        widget.settingsRepository.setPreloadImagesOnMobileData(
                          enabled,
                        );
                      } else {
                        widget.settingsRepository.setPreloadImagesOnWifi(
                          enabled,
                        );
                      }
                    },
            ),
            SwitchListTile(
              key: ValueKey(
                _editingMobile
                    ? 'settings_low_data_mobile_grid_switch'
                    : 'settings_low_data_wifi_grid_switch',
              ),
              contentPadding: EdgeInsets.zero,
              title: const Text('Data saver'),
              subtitle: Text(
                _editingMobile
                    ? 'Use compact thumbnail payloads on mobile data, fetch full post details only when opened, and disable all background & Post View preloading.'
                    : 'Use compact thumbnail payloads on Wi-Fi, fetch full post details only when opened, and disable all background & Post View preloading.',
              ),
              value: dataSaverEnabled,
              onChanged: (enabled) {
                if (_editingMobile) {
                  widget.settingsRepository.setLowDataMobileGrid(enabled);
                } else {
                  widget.settingsRepository.setLowDataWifiGrid(enabled);
                }
              },
            ),
            SwitchListTile(
              key: ValueKey(
                _editingMobile
                    ? 'preload_viewer_mobile_switch'
                    : 'preload_viewer_wifi_switch',
              ),
              contentPadding: EdgeInsets.zero,
              title: const Text('Preload post viewer resolution'),
              subtitle: Text(
                dataSaverEnabled
                    ? 'Paused while Data saver is enabled.'
                    : (preloadEnabled
                          ? 'Preloads full post viewer images in advance so opening posts is instant. Warning: fills the image cache much faster.'
                          : 'Enable page preloading above to also preload post viewer images.'),
              ),
              value: dataSaverEnabled ? false : preloadViewerEnabled,
              onChanged: (!dataSaverEnabled && preloadEnabled)
                  ? (enabled) {
                      if (_editingMobile) {
                        widget.settingsRepository
                            .setPreloadViewerResolutionOnMobileData(enabled);
                      } else {
                        widget.settingsRepository
                            .setPreloadViewerResolutionOnWifi(enabled);
                      }
                    }
                  : null,
            ),
            if (!dataSaverEnabled && preloadEnabled && preloadViewerEnabled)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: ExpressiveBannerCard(
                  key: const ValueKey('preload_viewer_cache_warning'),
                  tone: ExpressiveBannerTone.error,
                  icon: Icons.warning_amber_rounded,
                  message: _editingMobile
                      ? 'Preloading post viewer images fills your disk cache and uses mobile data much faster.'
                      : 'Preloading post viewer images fills your disk cache much faster. Consider increasing your cache limit below.',
                ),
              ),
          ],
        );
      },
    );
  }
}

class _ImageCacheSection extends StatefulWidget {
  const _ImageCacheSection({
    required this.cacheService,
    required this.maxSizeMb,
    required this.onLimitChanged,
  });

  final ImageCacheService cacheService;
  final int maxSizeMb;
  final Future<void> Function(int megabytes) onLimitChanged;

  @override
  State<_ImageCacheSection> createState() => _ImageCacheSectionState();
}

class _ImageCacheSectionState extends State<_ImageCacheSection> {
  bool _clearing = false;

  Future<void> _openCustomDialog() async {
    final chosenMb = await showDialog<int>(
      context: context,
      builder: (_) => _CustomCacheLimitDialog(initialMb: widget.maxSizeMb),
    );
    if (chosenMb != null) {
      await widget.onLimitChanged(chosenMb);
    }
  }

  Future<void> _clearCache() async {
    setState(() => _clearing = true);
    try {
      await widget.cacheService.clearCache();
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    } finally {
      if (mounted) {
        setState(() => _clearing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isPreset = AppSettings.imageCacheMaxSizeMbPresets.contains(
      widget.maxSizeMb,
    );

    return ListenableBuilder(
      listenable: widget.cacheService,
      builder: (context, _) {
        final usedText = ImageCacheService.formatBytes(
          widget.cacheService.currentSizeBytes,
        );
        final limitText = ImageCacheService.formatLimitMb(widget.maxSizeMb);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '$usedText used of $limitText • Cached across searches and restarts',
              key: const ValueKey('image_cache_usage_text'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final presetMb in AppSettings.imageCacheMaxSizeMbPresets)
                  ChoiceChip(
                    key: ValueKey('image_cache_limit_$presetMb'),
                    label: Text(ImageCacheService.formatLimitMb(presetMb)),
                    selected: widget.maxSizeMb == presetMb,
                    onSelected: (_) => widget.onLimitChanged(presetMb),
                  ),
                ChoiceChip(
                  key: const ValueKey('image_cache_limit_custom'),
                  label: Text(isPreset ? 'Custom…' : 'Custom ($limitText)'),
                  selected: !isPreset,
                  onSelected: (_) => _openCustomDialog(),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: const ValueKey('image_cache_clear_button'),
                onPressed: _clearing ? null : _clearCache,
                icon: const Icon(Icons.cleaning_services_outlined, size: 18),
                label: Text(_clearing ? 'Clearing...' : 'Clear image cache'),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _CustomCacheLimitDialog extends StatefulWidget {
  const _CustomCacheLimitDialog({required this.initialMb});

  final int initialMb;

  @override
  State<_CustomCacheLimitDialog> createState() =>
      _CustomCacheLimitDialogState();
}

class _CustomCacheLimitDialogState extends State<_CustomCacheLimitDialog> {
  late final TextEditingController _controller;
  late bool _useGb;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _useGb = widget.initialMb >= 1024;
    final displayValue = _useGb
        ? (widget.initialMb % 1024 == 0
              ? '${widget.initialMb ~/ 1024}'
              : (widget.initialMb / 1024).toStringAsFixed(1))
        : '${widget.initialMb}';
    _controller = TextEditingController(text: displayValue);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final parsed = double.tryParse(_controller.text.trim());
    if (parsed == null || !parsed.isFinite || parsed <= 0) {
      setState(() => _errorText = 'Enter a positive number.');
      return;
    }
    final mb = (_useGb ? parsed * 1024 : parsed).round();
    if (mb < AppSettings.minImageCacheMaxSizeMb ||
        mb > AppSettings.maxImageCacheMaxSizeMb) {
      setState(() {
        _errorText =
            'Enter a size between ${AppSettings.minImageCacheMaxSizeMb} MB and ${AppSettings.maxImageCacheMaxSizeMb ~/ 1024} GB.';
      });
      return;
    }
    Navigator.of(context).pop(mb);
  }

  @override
  Widget build(BuildContext context) {
    return ExpressiveDialog(
      icon: Icons.cached_rounded,
      title: 'Custom image cache limit',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                key: const ValueKey('custom_cache_unit_mb'),
                label: const Text('MB'),
                selected: !_useGb,
                onSelected: (_) => setState(() {
                  _useGb = false;
                  _errorText = null;
                }),
              ),
              ChoiceChip(
                key: const ValueKey('custom_cache_unit_gb'),
                label: const Text('GB'),
                selected: _useGb,
                onSelected: (_) => setState(() {
                  _useGb = true;
                  _errorText = null;
                }),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('custom_cache_limit_input'),
            controller: _controller,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: _useGb
                  ? 'Max cache size in GB (up to 50 GB)'
                  : 'Max cache size in MB (min 32 MB)',
              errorText: _errorText,
              border: const OutlineInputBorder(),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Save')),
      ],
    );
  }
}

class _TagDatabaseSection extends StatelessWidget {
  const _TagDatabaseSection({
    required this.repository,
    required this.wifiOnly,
    required this.onWifiOnlyChanged,
  });

  final TagDatabaseRepository repository;
  final bool wifiOnly;
  final Future<void> Function(bool value) onWifiOnlyChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return ListenableBuilder(
      listenable: repository,
      builder: (context, _) {
        final state = repository.state;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _statusDescription(state),
              key: const ValueKey('tag_db_status_text'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: state.status == TagSyncStatus.error
                    ? colors.error
                    : colors.onSurfaceVariant,
              ),
            ),
            if (state.isSyncing) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(
                value: state.status == TagSyncStatus.downloading
                    ? state.progress
                    : null,
              ),
            ],
            const SizedBox(height: 8),
            SwitchListTile(
              key: const ValueKey('tag_db_wifi_only_switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Nightly sync on Wi-Fi only'),
              subtitle: const Text(
                'Updates tags automatically every night after e621\'s daily export',
              ),
              value: wifiOnly,
              onChanged: onWifiOnlyChanged,
            ),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: const ValueKey('tag_db_sync_now_button'),
                onPressed: state.isSyncing
                    ? null
                    : () => repository.syncNow(force: true),
                icon: const Icon(Icons.sync),
                label: Text(state.isSyncing ? 'Syncing...' : 'Sync now'),
              ),
            ),
          ],
        );
      },
    );
  }

  String _statusDescription(TagDatabaseState state) {
    return switch (state.status) {
      TagSyncStatus.checking => 'Checking for daily tag updates...',
      TagSyncStatus.downloading =>
        'Downloading tag database (${((state.progress ?? 0) * 100).round()}%)...',
      TagSyncStatus.indexing => 'Indexing tags for offline autocomplete...',
      TagSyncStatus.ready => _readyDescription(state),
      TagSyncStatus.error =>
        'Sync failed: ${state.errorMessage ?? 'Unknown error'}'
            '${state.hasLocalDatabase ? ' (still using cached tags)' : ''}',
      TagSyncStatus.idle =>
        'Not downloaded yet — using online autocomplete until first sync',
    };
  }

  String _readyDescription(TagDatabaseState state) {
    final formattedTags = _formatCount(state.tagCount);
    final dnpPart = state.avoidPostingCount > 0
        ? ' • ${_formatCount(state.avoidPostingCount)} DNP rules'
        : '';
    final updated = state.lastSyncedAt;
    if (updated == null) {
      return '$formattedTags tags$dnpPart cached for instant autocomplete';
    }
    final local = updated.toLocal();
    final y = local.year.toString().padLeft(4, '0');
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '$formattedTags tags$dnpPart cached • Updated $y-$m-$d $hh:$mm';
  }

  String _formatCount(int count) {
    final text = count.toString();
    final buffer = StringBuffer();
    for (var i = 0; i < text.length; i++) {
      if (i > 0 && (text.length - i) % 3 == 0) {
        buffer.write(',');
      }
      buffer.write(text[i]);
    }
    return buffer.toString();
  }
}
