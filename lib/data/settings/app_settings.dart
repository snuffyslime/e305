import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ai_tagger/ai_tagger_models.dart';
import '../dtext/markdown_to_dtext.dart';
import '../followed_tags/followed_tag.dart';
import '../navigation/app_sections.dart';
import '../posts/download_filename_template.dart';
import '../security/network_security.dart';
import '../security/secure_secret_store.dart';
import '../supporter/supporter_models.dart';

/// App-wide preference for whether post viewer videos start muted (`true` by
/// default on a fresh install) or unmuted (`false`).
///
/// Kept in sync by [SettingsRepository] (`AppSettings.videoMuted`) so both
/// native Android (`video_player`) and desktop/iOS (`media_kit`) video players
/// — inline and fullscreen — start with the persisted mute state, persist any
/// mute toggle immediately, and stay synchronized across posts and restarts.
class VideoPlaybackPreferences {
  VideoPlaybackPreferences._();

  /// Reactive notifier for whether video playback is currently muted.
  /// Defaults to `true` (muted) on fresh install.
  static final ValueNotifier<bool> mutedNotifier = ValueNotifier<bool>(true);

  /// Whether video playback is currently muted (`true` by default).
  static bool get isMuted => mutedNotifier.value;

  static set isMuted(bool value) {
    mutedNotifier.value = value;
  }

  /// Optional persistence hook registered by [SettingsRepository] so updates
  /// persist across app restarts.
  static void Function(bool muted)? onPreferenceChanged;

  /// Updates [isMuted] and notifies [onPreferenceChanged] so the user's latest
  /// choice persists automatically.
  static void setMuted(bool value) {
    if (mutedNotifier.value == value) return;
    mutedNotifier.value = value;
    onPreferenceChanged?.call(value);
  }
}

/// Layout and navigation mode for the main post grid.
enum PostGridViewMode {
  /// Uniform 1:1 square thumbnails, navigated page by page with `< Page N >`.
  squarePaged,

  /// Natural aspect ratio justified rows (Google Images-like layout), navigated
  /// page by page with `< Page N >`.
  justifiedPaged,

  /// Natural aspect ratio justified grid with seamless infinite scrolling and
  /// a sliding N-post preload window ahead of the current scroll point.
  infiniteView,
}

/// Image resolution tier used for loading posts in the grid or post viewer.
enum ImageResolution {
  /// Small thumbnail (~150px) for fast scrolling and minimal data usage.
  preview,

  /// Medium-high sample (~850px) balancing crisp detail and quick loading.
  sample,

  /// Original full-resolution file URL.
  full,
}

/// Color theme preference for the app UI.
enum AppThemeMode {
  /// Follow the operating system's light/dark setting.
  system,

  /// Always use light theme.
  light,

  /// Always use dark theme.
  dark,
}

/// Action triggered when double-tapping a post in search feeds or the post viewer.
enum DoubleTapAction {
  /// Toggle favorite status (also upvotes when [AppSettings.upvoteOnFavorite] is enabled).
  favorite,

  /// Upvote the post.
  upvote,

  /// Downvote the post.
  downvote,

  /// Download the post's original file.
  download,

  /// Disable double-tap post actions.
  none,
}

/// Mode for the main floating search bar.
enum SearchBarMode {
  /// Standard e621 tag & metatag syntax with tag autocomplete.
  tags,

  /// Plain-English description search translated automatically into e621 tags.
  semantic,
}

/// Customizable action buttons around the floating search bar.
///
/// Refresh and Clear live inside the bar; every other button sits in the
/// action pill just above it. Semantic search (`search_mode`) is hidden by
/// default (Save this search is visible by default) and either can be toggled
/// in Settings. The hamburger menu button is always visible and cannot be
/// hidden.
enum SearchBarButton {
  searchMode(
    'search_mode',
    'Semantic search',
    'Show semantic search toggle and Find tags buttons',
  ),
  filters('filters', 'Filters', 'Open rating, sort order, and media filters'),
  refresh('refresh', 'Refresh', 'Reload posts in the current feed'),
  saveSearch(
    'save_search',
    'Save this search',
    'Save the current search query to your account',
  ),
  forkSearch(
    'fork_search',
    'Fork this search',
    'Compare two search branches and open saved search forks',
  ),
  sectionActions(
    'section_actions',
    'Section quick actions',
    'Followed tags settings, mark all viewed, and Feed options',
  ),
  clearSearch(
    'clear_search',
    'Clear text (×)',
    'Clear the search field while typing',
  );

  const SearchBarButton(this.storageKey, this.label, this.description);

  final String storageKey;
  final String label;
  final String description;
}

/// User preferences for grid layout, Wi-Fi / mobile-data image loading and
/// preloading, cache sizing, appearance, and followed-tag syncing.
class AppSettings {
  const AppSettings({
    this.gridColumns,
    PostGridViewMode? postGridViewMode,
    bool squareGridTiles = false,
    this.dimViewedPosts = false,
    this.hideViewedPosts = false,
    this.markViewedFromGrid = false,
    this.markViewedOnOpen = true,
    this.animateGridVideos = false,
    this.lowDataWifiGrid = false,
    this.lowDataMobileGrid = false,
    this.preferMarkdownInput = false,
    this.lastDismissedNewsId,
    this.themeMode = AppThemeMode.system,
    this.useDynamicColor = true,
    this.gridResolution = ImageResolution.preview,
    this.viewerResolution = ImageResolution.sample,
    this.mobileGridResolution = ImageResolution.preview,
    this.mobileViewerResolution = ImageResolution.sample,
    this.preloadImagesOnWifi = true,
    this.preloadImagesOnMobileData = false,
    this.preloadViewerResolutionOnWifi = false,
    this.preloadViewerResolutionOnMobileData = false,
    this.tagDbWifiOnly = true,
    this.postsPerPage = defaultPostsPerPage,
    this.followedTagsSyncMode = FollowedTagsSyncMode.server,
    this.followedTagsSyncIntervalMinutes,
    this.imageCacheMaxSizeMb = defaultImageCacheMaxSizeMb,
    this.upvoteOnFavorite = false,
    this.downloadOnFavorite = false,
    this.doubleTapAction = DoubleTapAction.favorite,
    this.backupDirectory,
    this.backupDirectoryLabel,
    this.includeApiKeysInBackup = false,
    this.downloadDirectory,
    this.downloadDirectoryLabel,
    this.downloadFilenameTemplate = defaultDownloadFilenameTemplate,
    this.hasAcknowledgedUploadGuidelines = false,
    this.aiTaggingEnabled = false,
    this.hasAcknowledgedAiTaggingWarning = false,
    this.aiTaggerProvider = AiTaggerProvider.huggingfaceOnnx,
    this.aiHuggingFacePresetId = HuggingFaceTaggerPreset.defaultPresetId,
    this.aiCustomHuggingFaceRepo,
    this.aiCustomHuggingFaceModelFile,
    this.aiCustomHuggingFaceTagsFile,
    this.aiCustomHuggingFacePreprocess = HuggingFacePreprocessMode.auto,
    this.aiHuggingFaceToken,
    this.aiConfidenceThreshold = defaultAiConfidenceThreshold,
    this.aiMaxSuggestedTags = defaultAiMaxSuggestedTags,
    this.aiOnlyDatabaseVerifiedTags = true,
    this.geminiApiKey,
    this.geminiModel = defaultGeminiModel,
    this.claudeApiKey,
    this.claudeModel = defaultClaudeModel,
    this.openaiApiKey,
    this.openaiModel = defaultOpenAiModel,
    this.openaiBaseUrl = defaultOpenAiBaseUrl,
    this.drawerVisibilityOverrides = const {},
    this.drawerSectionOrder = const [],
    this.hiddenSearchBarButtons = defaultHiddenSearchBarButtons,
    this.leftHandedMode = false,
    this.desktopRailExpanded = false,
    this.autoRotateWidescreenVideos = false,
    this.autoRotateWidescreenImages = false,
    this.videoMuted = true,
    this.videoLongPressSpeed = defaultVideoLongPressSpeed,
    this.showNewPostPills = true,
    this.confirmRemoveFromPool = true,
    this.quickEditTags = const [],
    this.searchBarMode = SearchBarMode.tags,
    this.hasSeenGesturesGuide = false,
    this.hasSeenSearchCheatsheetGuide = false,
    this.hasSeenKeyboardShortcutsGuide = false,
    this.isSupporter = false,
    this.supporterSource,
    this.useAmoledDark = false,
    this.customThemePalette = AppThemePalette.defaultBlue,
    this.customAppIcon = AppIconOption.classic,
  }) : postGridViewMode =
           postGridViewMode ??
           (squareGridTiles
               ? PostGridViewMode.squarePaged
               : PostGridViewMode.infiniteView);

  static const double minAiConfidenceThreshold = 0.10;
  static const double defaultAiConfidenceThreshold = 0.35;
  static const double maxAiConfidenceThreshold = 0.90;
  static const int minAiMaxSuggestedTags = 10;
  static const int defaultAiMaxSuggestedTags = 35;
  static const int maxAiMaxSuggestedTags = 200;
  static const String defaultGeminiModel = 'gemini-2.5-flash';
  static const String defaultClaudeModel = 'claude-sonnet-4-5';
  static const String defaultOpenAiModel = 'gpt-4o-mini';
  static const String defaultOpenAiBaseUrl = 'https://api.openai.com/v1';

  static const int minPostsPerPage = 1;
  static const int defaultPostsPerPage = 100;
  static const int maxPostsPerPage = 320;
  static const List<int> postsPerPagePresets = [40, 80, 100, 160, 320];

  /// Supported playback speed multipliers while long-pressing a video.
  static const double defaultVideoLongPressSpeed = 2.0;
  static const List<double> videoLongPressSpeedPresets = [1.5, 2.0, 2.5, 3.0];

  /// Snaps [raw] to the nearest supported [videoLongPressSpeedPresets] value,
  /// defaulting to [defaultVideoLongPressSpeed] (`2.0`) when null/non-finite.
  static double sanitizeVideoLongPressSpeed(double? raw) {
    if (raw == null || !raw.isFinite) {
      return defaultVideoLongPressSpeed;
    }
    var best = videoLongPressSpeedPresets.first;
    var bestDiff = (raw - best).abs();
    for (final preset in videoLongPressSpeedPresets.skip(1)) {
      final diff = (raw - preset).abs();
      if (diff < bestDiff) {
        best = preset;
        bestDiff = diff;
      }
    }
    return best;
  }

  /// Image disk cache limits in megabytes (`32 MB` – `50 GB`, default `1 GB`).
  static const int minImageCacheMaxSizeMb = 32;
  static const int defaultImageCacheMaxSizeMb = 1024;
  static const int maxImageCacheMaxSizeMb = 51200; // 50 GB
  static const List<int> imageCacheMaxSizeMbPresets = [
    256,
    512,
    1024,
    2048,
    5120,
  ];

  /// Minimum periodic background interval allowed by Android WorkManager (15 min).
  static const int minFollowedTagsSyncIntervalMinutes = 15;
  static const int maxFollowedTagsSyncIntervalMinutes = 43200; // 30 days
  static const List<int> followedTagsSyncIntervalPresets = [
    15,
    30,
    60,
    180,
    360,
    720,
    1440,
  ];

  /// Explicit grid column count (`1..6`), or `null` for automatic responsive sizing.
  final int? gridColumns;

  /// Layout and pagination mode for the main post grid (`1:1 Square` paged or
  /// natural aspect ratio `Infinite View`).
  final PostGridViewMode postGridViewMode;

  /// Whether all feed grid thumbnails should be cropped to a uniform `1:1` square.
  bool get squareGridTiles => postGridViewMode == PostGridViewMode.squarePaged;

  /// Whether the main post grid uses natural aspect ratios with continuous
  /// infinite scrolling and a sliding N-post preload window.
  bool get isInfiniteView => postGridViewMode == PostGridViewMode.infiniteView;
  final bool dimViewedPosts;
  final bool hideViewedPosts;
  final bool markViewedFromGrid;
  final bool markViewedOnOpen;
  final bool animateGridVideos;
  final bool lowDataWifiGrid;
  final bool lowDataMobileGrid;
  final bool preferMarkdownInput;
  final int? lastDismissedNewsId;

  /// Light, dark, or system-default theme preference.
  final AppThemeMode themeMode;

  /// Whether to use the OS wallpaper/system dynamic color palette when available.
  final bool useDynamicColor;

  /// Image resolution loaded in the search/hot grid while on Wi-Fi.
  final ImageResolution gridResolution;

  /// Image resolution loaded when opening a post in the viewer while on Wi-Fi.
  final ImageResolution viewerResolution;

  /// Image resolution loaded in the search/hot grid while on mobile data.
  final ImageResolution mobileGridResolution;

  /// Image resolution loaded in the post viewer while on mobile data.
  final ImageResolution mobileViewerResolution;

  /// Whether to preload all images on the current page and next 3 pages on Wi-Fi.
  final bool preloadImagesOnWifi;

  /// Whether to preload all images on the current page and next 3 pages on mobile data.
  final bool preloadImagesOnMobileData;

  /// Whether to also preload post-viewer resolution images on Wi-Fi so opening
  /// posts requires no wait (fills disk cache faster).
  final bool preloadViewerResolutionOnWifi;

  /// Whether to also preload post-viewer resolution images on mobile data
  /// (fills disk cache and consumes cellular data faster).
  final bool preloadViewerResolutionOnMobileData;

  /// Whether nightly automatic tag database sync should wait for Wi-Fi.
  final bool tagDbWifiOnly;

  /// Number of posts fetched and shown per page (`1..320`, default `100`).
  final int postsPerPage;

  /// Preferred sync storage mode for followed tags (`server` or `local`).
  final FollowedTagsSyncMode followedTagsSyncMode;

  /// Background sync interval in minutes (`>= 15`), or `null` when disabled.
  final int? followedTagsSyncIntervalMinutes;

  /// Maximum persistent disk cache size for post images in megabytes.
  final int imageCacheMaxSizeMb;

  /// Whether favoriting a post should also automatically upvote it.
  final bool upvoteOnFavorite;

  /// Whether favoriting a post should also automatically download its original file.
  final bool downloadOnFavorite;

  /// Action triggered when double-tapping a post in search grids or the post viewer.
  final DoubleTapAction doubleTapAction;

  /// Custom backup folder path or Android SAF `content://` tree URI, or `null`
  /// to use the default app backup folder.
  final String? backupDirectory;

  /// Friendly display label for [backupDirectory] (especially for Android SAF URIs).
  final String? backupDirectoryLabel;

  /// Whether account API keys are included in `e305_backup.json` (off by default).
  final bool includeApiKeysInBackup;

  /// Custom download folder path or Android SAF `content://` tree URI for
  /// downloaded images & videos, or `null` for default Photos/Downloads storage.
  final String? downloadDirectory;

  /// Friendly display label for [downloadDirectory].
  final String? downloadDirectoryLabel;

  /// Customizable filename template for downloaded images & videos
  /// (e.g. `{artist}-{id}` or `e305_{id}_{artist}`).
  final String downloadFilenameTemplate;

  /// Whether the user has already acknowledged the one-time e621 uploading
  /// guidelines warning.
  final bool hasAcknowledgedUploadGuidelines;

  /// Master opt-in switch for AI auto-tagging features (disabled by default).
  final bool aiTaggingEnabled;

  /// Whether the user has read and acknowledged the one-time timed AI tagging
  /// responsibility warning (janitor/uploader review notice).
  final bool hasAcknowledgedAiTaggingWarning;

  /// Active AI auto-tagging provider (local HuggingFace ONNX, Gemini Nano,
  /// Apple Intelligence, Gemini Cloud, Claude, or OpenAI).
  final AiTaggerProvider aiTaggerProvider;

  /// Selected built-in HuggingFace tagger preset ID, or `'custom'`.
  final String aiHuggingFacePresetId;

  /// Custom HuggingFace repository ID (`owner/repo`) when using custom mode.
  final String? aiCustomHuggingFaceRepo;

  /// Optional override for the `.onnx` filename inside a custom HuggingFace repo.
  final String? aiCustomHuggingFaceModelFile;

  /// Optional override for the tags CSV/JSON filename inside a custom HuggingFace repo.
  final String? aiCustomHuggingFaceTagsFile;

  /// Preprocessing preset for custom HuggingFace ONNX repositories.
  final HuggingFacePreprocessMode aiCustomHuggingFacePreprocess;

  /// Optional HuggingFace access token for private/gated custom repositories.
  final String? aiHuggingFaceToken;

  /// Minimum confidence probability (`0.10..0.90`) for ONNX tagger predictions.
  final double aiConfidenceThreshold;

  /// Maximum number of AI tag suggestions returned per image (`5..100`).
  final int aiMaxSuggestedTags;

  /// Whether AI suggestions are strictly filtered to tags/aliases present in
  /// the local SQLite e621 tag database (recommended).
  final bool aiOnlyDatabaseVerifiedTags;

  /// User's Google Gemini Cloud API key (excluded from backups unless opted in).
  final String? geminiApiKey;

  /// Google Gemini Cloud model identifier (e.g. `gemini-2.5-flash`).
  final String geminiModel;

  /// User's Anthropic Claude API key (excluded from backups unless opted in).
  final String? claudeApiKey;

  /// Anthropic Claude model identifier (e.g. `claude-sonnet-4-5`).
  final String claudeModel;

  /// User's OpenAI (or compatible endpoint) API key.
  final String? openaiApiKey;

  /// OpenAI (or compatible endpoint) vision model identifier.
  final String openaiModel;

  /// Base URL for OpenAI or OpenAI-compatible servers (e.g. Ollama / LM Studio).
  final String openaiBaseUrl;

  /// Explicit show/hide overrides for sections in the hamburger menu, keyed by
  /// [AppSectionInfo.storageKey]. Unspecified sections use their default.
  final Map<String, bool> drawerVisibilityOverrides;

  /// Optional custom ordering of navigation drawer sections by `storageKey`.
  /// Empty means use the default registry grouping & order.
  final List<String> drawerSectionOrder;

  /// Search bar buttons hidden by default (only `Semantic search`; `Save this
  /// search` is visible by default). Users can show or hide any of them anytime
  /// in Settings.
  static const Set<String> defaultHiddenSearchBarButtons = {'search_mode'};

  /// Storage keys of [SearchBarButton] actions hidden from the search bar.
  /// Defaults to [defaultHiddenSearchBarButtons]. The hamburger menu button
  /// is always visible and is never part of this set.
  final Set<String> hiddenSearchBarButtons;

  /// Mirrors the drawer, grid swipe gesture, search bar icons, batch bar, and
  /// post viewer ergonomics for left-handed one-handed use.
  final bool leftHandedMode;

  /// Whether the permanent big-screen navigation rail (`width >= 840dp`) is
  /// expanded to show full text labels (`268dp`) instead of collapsed
  /// icons-only (`72dp`, default `false`).
  final bool desktopRailExpanded;

  /// Automatically rotates handheld phones into landscape when viewing a
  /// widescreen video post in fullscreen, restoring orientation on exit.
  final bool autoRotateWidescreenVideos;

  /// Automatically rotates handheld phones into landscape when tapping a
  /// widescreen image to view fullscreen, restoring orientation on exit.
  final bool autoRotateWidescreenImages;

  /// Whether post viewer videos start muted (`true` by default on fresh
  /// install) and remember the latest mute state across posts and restarts.
  final bool videoMuted;

  /// Temporary playback speed multiplier applied while long-pressing a video
  /// (`1.5`, `2.0`, `2.5`, or `3.0`; defaults to `2.0`).
  final double videoLongPressSpeed;

  /// Whether newly arrived posts display a "NEW" badge pill in feeds.
  final bool showNewPostPills;

  /// Whether tapping Remove on a post's pool banner asks for confirmation
  /// before removing the post from the pool.
  final bool confirmRemoveFromPool;

  /// Pinned tags added from the tag long-press menu that appear on the Edit
  /// Post / Edit Tags screen for 1-tap adding.
  final List<String> quickEditTags;

  /// Active mode for the main search bar (normal e621 tags vs. plain-English
  /// semantic search).
  final SearchBarMode searchBarMode;

  /// Whether the first-run invisible gestures guide has already been shown.
  final bool hasSeenGesturesGuide;

  /// Whether the one-time optional search cheatsheet prompt has been shown or
  /// dismissed.
  final bool hasSeenSearchCheatsheetGuide;

  /// Whether the one-time keyboard shortcuts guide has been shown or dismissed.
  final bool hasSeenKeyboardShortcutsGuide;

  /// Whether the user has unlocked Supporter perks via a donation of at least
  /// \$1 (Google Play, Apple App Store, or Mac App Store).
  final bool isSupporter;

  /// Canonical source of the supporter unlock (`play_store`, `app_store`, or
  /// `mac_app_store`), if unlocked.
  final String? supporterSource;

  /// Uses pure-black `#000000` surfaces in Dark theme for OLED displays
  /// (Supporter perk).
  final bool useAmoledDark;

  /// Selected Material 3 Expressive theme palette (free for all users).
  final AppThemePalette customThemePalette;

  /// Selected app logo variant (free for all users).
  final AppIconOption customAppIcon;

  /// Active theme palette (all palettes are free for every user).
  AppThemePalette get effectiveThemePalette => customThemePalette;

  /// Whether pure-black AMOLED dark surfaces are actively enabled (free for
  /// every user).
  bool get effectiveUseAmoledDark => useAmoledDark;

  /// Active app icon (all 6 icons are free for every user).
  AppIconOption get effectiveAppIcon => customAppIcon;

  /// Whether [section] should currently be shown in the navigation drawer.
  bool isSectionVisibleInDrawer(AppSectionInfo section) =>
      drawerVisibilityOverrides[section.storageKey] ??
      section.defaultVisibleInDrawer;

  /// Whether [button] should currently be shown in the floating search bar.
  bool isSearchBarButtonVisible(SearchBarButton button) =>
      !hiddenSearchBarButtons.contains(button.storageKey);

  /// Whether semantic search controls (search-bar toggle and "Find tags"
  /// buttons across tag editors) are enabled. Hidden by default.
  bool get isSemanticSearchButtonVisible =>
      isSearchBarButtonVisible(SearchBarButton.searchMode);

  /// Orders [sections] according to [drawerSectionOrder], preserving default
  /// relative order for any sections not listed in [drawerSectionOrder].
  List<AppSectionInfo> orderDrawerSections(Iterable<AppSectionInfo> sections) {
    final list = sections.toList(growable: false);
    if (drawerSectionOrder.isEmpty) return list;
    final rankByKey = <String, int>{};
    for (var i = 0; i < drawerSectionOrder.length; i++) {
      rankByKey.putIfAbsent(drawerSectionOrder[i], () => i);
    }
    final indexed = [for (var i = 0; i < list.length; i++) (list[i], i)];
    indexed.sort((a, b) {
      final rankA = rankByKey[a.$1.storageKey];
      final rankB = rankByKey[b.$1.storageKey];
      if (rankA != null && rankB != null) return rankA.compareTo(rankB);
      if (rankA != null) return -1;
      if (rankB != null) return 1;
      return a.$2.compareTo(b.$2);
    });
    return indexed.map((entry) => entry.$1).toList(growable: false);
  }

  /// Maximum persistent disk cache size in bytes.
  int get imageCacheMaxSizeBytes => imageCacheMaxSizeMb * 1024 * 1024;

  /// Active grid resolution for the current network transport.
  ImageResolution effectiveGridResolution({required bool isMobileData}) =>
      isMobileData ? mobileGridResolution : gridResolution;

  /// Active post viewer resolution for the current network transport.
  ImageResolution effectiveViewerResolution({required bool isMobileData}) =>
      isMobileData ? mobileViewerResolution : viewerResolution;

  /// Whether Data Saver mode is active for the current network transport.
  bool isDataSaverActive({required bool isMobileData}) =>
      isMobileData ? lowDataMobileGrid : lowDataWifiGrid;

  /// Whether Post View should preload adjacent posts (right 3 + left 2).
  /// Enabled by default; disabled whenever Data Saver mode is active.
  bool shouldPreloadAdjacentViewerPosts({required bool isMobileData}) =>
      !isDataSaverActive(isMobileData: isMobileData);

  /// Whether current-page & next-3-pages preloading should run on the current
  /// network. Always disabled while Data Saver mode is active.
  bool shouldPreloadImages({required bool isMobileData}) =>
      !isDataSaverActive(isMobileData: isMobileData) &&
      (isMobileData ? preloadImagesOnMobileData : preloadImagesOnWifi);

  /// Whether post-viewer resolution images should also be preloaded on the
  /// current network transport.
  bool shouldPreloadViewerImages({required bool isMobileData}) =>
      shouldPreloadImages(isMobileData: isMobileData) &&
      (isMobileData
          ? preloadViewerResolutionOnMobileData
          : preloadViewerResolutionOnWifi);

  /// Resolves how many post columns to display for a viewport [width].
  ///
  /// Defaults to `2` columns on regular phone widths (`< 600dp`).
  int resolveColumns(double width) {
    final override = gridColumns;
    if (override != null && override >= 1 && override <= 6) {
      return override;
    }
    if (width < 600) return 2;
    if (width < 900) return 3;
    if (width < 1200) return 4;
    return 5;
  }

  AppSettings copyWith({
    int? gridColumns,
    bool clearGridColumns = false,
    PostGridViewMode? postGridViewMode,
    bool? squareGridTiles,
    bool? dimViewedPosts,
    bool? hideViewedPosts,
    bool? markViewedFromGrid,
    bool? markViewedOnOpen,
    bool? animateGridVideos,
    bool? lowDataWifiGrid,
    bool? lowDataMobileGrid,
    bool? preferMarkdownInput,
    int? lastDismissedNewsId,
    bool clearLastDismissedNewsId = false,
    AppThemeMode? themeMode,
    bool? useDynamicColor,
    ImageResolution? gridResolution,
    ImageResolution? viewerResolution,
    ImageResolution? mobileGridResolution,
    ImageResolution? mobileViewerResolution,
    bool? preloadImagesOnWifi,
    bool? preloadImagesOnMobileData,
    bool? preloadViewerResolutionOnWifi,
    bool? preloadViewerResolutionOnMobileData,
    bool? tagDbWifiOnly,
    int? postsPerPage,
    FollowedTagsSyncMode? followedTagsSyncMode,
    int? followedTagsSyncIntervalMinutes,
    bool clearFollowedTagsSyncInterval = false,
    int? imageCacheMaxSizeMb,
    bool? upvoteOnFavorite,
    bool? downloadOnFavorite,
    DoubleTapAction? doubleTapAction,
    String? backupDirectory,
    bool clearBackupDirectory = false,
    String? backupDirectoryLabel,
    bool clearBackupDirectoryLabel = false,
    bool? includeApiKeysInBackup,
    String? downloadDirectory,
    bool clearDownloadDirectory = false,
    String? downloadDirectoryLabel,
    bool clearDownloadDirectoryLabel = false,
    String? downloadFilenameTemplate,
    bool? hasAcknowledgedUploadGuidelines,
    bool? aiTaggingEnabled,
    bool? hasAcknowledgedAiTaggingWarning,
    AiTaggerProvider? aiTaggerProvider,
    String? aiHuggingFacePresetId,
    String? aiCustomHuggingFaceRepo,
    bool clearAiCustomHuggingFaceRepo = false,
    String? aiCustomHuggingFaceModelFile,
    bool clearAiCustomHuggingFaceModelFile = false,
    String? aiCustomHuggingFaceTagsFile,
    bool clearAiCustomHuggingFaceTagsFile = false,
    HuggingFacePreprocessMode? aiCustomHuggingFacePreprocess,
    String? aiHuggingFaceToken,
    bool clearAiHuggingFaceToken = false,
    double? aiConfidenceThreshold,
    int? aiMaxSuggestedTags,
    bool? aiOnlyDatabaseVerifiedTags,
    String? geminiApiKey,
    bool clearGeminiApiKey = false,
    String? geminiModel,
    String? claudeApiKey,
    bool clearClaudeApiKey = false,
    String? claudeModel,
    String? openaiApiKey,
    bool clearOpenAiApiKey = false,
    String? openaiModel,
    String? openaiBaseUrl,
    Map<String, bool>? drawerVisibilityOverrides,
    List<String>? drawerSectionOrder,
    Set<String>? hiddenSearchBarButtons,
    bool? leftHandedMode,
    bool? desktopRailExpanded,
    bool? autoRotateWidescreenVideos,
    bool? autoRotateWidescreenImages,
    bool? videoMuted,
    double? videoLongPressSpeed,
    bool? showNewPostPills,
    bool? confirmRemoveFromPool,
    List<String>? quickEditTags,
    SearchBarMode? searchBarMode,
    bool? hasSeenGesturesGuide,
    bool? hasSeenSearchCheatsheetGuide,
    bool? hasSeenKeyboardShortcutsGuide,
    bool? isSupporter,
    String? supporterSource,
    bool clearSupporterSource = false,
    bool? useAmoledDark,
    AppThemePalette? customThemePalette,
    AppIconOption? customAppIcon,
  }) {
    return AppSettings(
      gridColumns: clearGridColumns ? null : (gridColumns ?? this.gridColumns),
      postGridViewMode:
          postGridViewMode ??
          (squareGridTiles != null
              ? (squareGridTiles
                    ? PostGridViewMode.squarePaged
                    : PostGridViewMode.infiniteView)
              : this.postGridViewMode),
      dimViewedPosts: dimViewedPosts ?? this.dimViewedPosts,
      hideViewedPosts: hideViewedPosts ?? this.hideViewedPosts,
      markViewedFromGrid: markViewedFromGrid ?? this.markViewedFromGrid,
      markViewedOnOpen: markViewedOnOpen ?? this.markViewedOnOpen,
      animateGridVideos: animateGridVideos ?? this.animateGridVideos,
      lowDataWifiGrid: lowDataWifiGrid ?? this.lowDataWifiGrid,
      lowDataMobileGrid: lowDataMobileGrid ?? this.lowDataMobileGrid,
      preferMarkdownInput: preferMarkdownInput ?? this.preferMarkdownInput,
      lastDismissedNewsId: clearLastDismissedNewsId
          ? null
          : (lastDismissedNewsId ?? this.lastDismissedNewsId),
      themeMode: themeMode ?? this.themeMode,
      useDynamicColor: useDynamicColor ?? this.useDynamicColor,
      gridResolution: gridResolution ?? this.gridResolution,
      viewerResolution: viewerResolution ?? this.viewerResolution,
      mobileGridResolution: mobileGridResolution ?? this.mobileGridResolution,
      mobileViewerResolution:
          mobileViewerResolution ?? this.mobileViewerResolution,
      preloadImagesOnWifi: preloadImagesOnWifi ?? this.preloadImagesOnWifi,
      preloadImagesOnMobileData:
          preloadImagesOnMobileData ?? this.preloadImagesOnMobileData,
      preloadViewerResolutionOnWifi:
          preloadViewerResolutionOnWifi ?? this.preloadViewerResolutionOnWifi,
      preloadViewerResolutionOnMobileData:
          preloadViewerResolutionOnMobileData ??
          this.preloadViewerResolutionOnMobileData,
      tagDbWifiOnly: tagDbWifiOnly ?? this.tagDbWifiOnly,
      postsPerPage: postsPerPage ?? this.postsPerPage,
      followedTagsSyncMode: followedTagsSyncMode ?? this.followedTagsSyncMode,
      followedTagsSyncIntervalMinutes: clearFollowedTagsSyncInterval
          ? null
          : (followedTagsSyncIntervalMinutes ??
                this.followedTagsSyncIntervalMinutes),
      imageCacheMaxSizeMb: imageCacheMaxSizeMb ?? this.imageCacheMaxSizeMb,
      upvoteOnFavorite: upvoteOnFavorite ?? this.upvoteOnFavorite,
      downloadOnFavorite: downloadOnFavorite ?? this.downloadOnFavorite,
      doubleTapAction: doubleTapAction ?? this.doubleTapAction,
      backupDirectory: clearBackupDirectory
          ? null
          : (backupDirectory ?? this.backupDirectory),
      backupDirectoryLabel: clearBackupDirectoryLabel
          ? null
          : (backupDirectoryLabel ?? this.backupDirectoryLabel),
      includeApiKeysInBackup:
          includeApiKeysInBackup ?? this.includeApiKeysInBackup,
      downloadDirectory: clearDownloadDirectory
          ? null
          : (downloadDirectory ?? this.downloadDirectory),
      downloadDirectoryLabel: clearDownloadDirectoryLabel
          ? null
          : (downloadDirectoryLabel ?? this.downloadDirectoryLabel),
      downloadFilenameTemplate:
          downloadFilenameTemplate ?? this.downloadFilenameTemplate,
      hasAcknowledgedUploadGuidelines:
          hasAcknowledgedUploadGuidelines ??
          this.hasAcknowledgedUploadGuidelines,
      aiTaggingEnabled: aiTaggingEnabled ?? this.aiTaggingEnabled,
      hasAcknowledgedAiTaggingWarning:
          hasAcknowledgedAiTaggingWarning ??
          this.hasAcknowledgedAiTaggingWarning,
      aiTaggerProvider: aiTaggerProvider ?? this.aiTaggerProvider,
      aiHuggingFacePresetId:
          aiHuggingFacePresetId ?? this.aiHuggingFacePresetId,
      aiCustomHuggingFaceRepo: clearAiCustomHuggingFaceRepo
          ? null
          : (aiCustomHuggingFaceRepo ?? this.aiCustomHuggingFaceRepo),
      aiCustomHuggingFaceModelFile: clearAiCustomHuggingFaceModelFile
          ? null
          : (aiCustomHuggingFaceModelFile ?? this.aiCustomHuggingFaceModelFile),
      aiCustomHuggingFaceTagsFile: clearAiCustomHuggingFaceTagsFile
          ? null
          : (aiCustomHuggingFaceTagsFile ?? this.aiCustomHuggingFaceTagsFile),
      aiCustomHuggingFacePreprocess:
          aiCustomHuggingFacePreprocess ?? this.aiCustomHuggingFacePreprocess,
      aiHuggingFaceToken: clearAiHuggingFaceToken
          ? null
          : (aiHuggingFaceToken ?? this.aiHuggingFaceToken),
      aiConfidenceThreshold:
          aiConfidenceThreshold ?? this.aiConfidenceThreshold,
      aiMaxSuggestedTags: aiMaxSuggestedTags ?? this.aiMaxSuggestedTags,
      aiOnlyDatabaseVerifiedTags:
          aiOnlyDatabaseVerifiedTags ?? this.aiOnlyDatabaseVerifiedTags,
      geminiApiKey: clearGeminiApiKey
          ? null
          : (geminiApiKey ?? this.geminiApiKey),
      geminiModel: geminiModel ?? this.geminiModel,
      claudeApiKey: clearClaudeApiKey
          ? null
          : (claudeApiKey ?? this.claudeApiKey),
      claudeModel: claudeModel ?? this.claudeModel,
      openaiApiKey: clearOpenAiApiKey
          ? null
          : (openaiApiKey ?? this.openaiApiKey),
      openaiModel: openaiModel ?? this.openaiModel,
      openaiBaseUrl: openaiBaseUrl ?? this.openaiBaseUrl,
      drawerVisibilityOverrides:
          drawerVisibilityOverrides ?? this.drawerVisibilityOverrides,
      drawerSectionOrder: drawerSectionOrder ?? this.drawerSectionOrder,
      hiddenSearchBarButtons:
          hiddenSearchBarButtons ?? this.hiddenSearchBarButtons,
      leftHandedMode: leftHandedMode ?? this.leftHandedMode,
      desktopRailExpanded: desktopRailExpanded ?? this.desktopRailExpanded,
      autoRotateWidescreenVideos:
          autoRotateWidescreenVideos ?? this.autoRotateWidescreenVideos,
      autoRotateWidescreenImages:
          autoRotateWidescreenImages ?? this.autoRotateWidescreenImages,
      videoMuted: videoMuted ?? this.videoMuted,
      videoLongPressSpeed: videoLongPressSpeed != null
          ? sanitizeVideoLongPressSpeed(videoLongPressSpeed)
          : this.videoLongPressSpeed,
      showNewPostPills: showNewPostPills ?? this.showNewPostPills,
      confirmRemoveFromPool:
          confirmRemoveFromPool ?? this.confirmRemoveFromPool,
      quickEditTags: quickEditTags ?? this.quickEditTags,
      searchBarMode: searchBarMode ?? this.searchBarMode,
      hasSeenGesturesGuide: hasSeenGesturesGuide ?? this.hasSeenGesturesGuide,
      hasSeenSearchCheatsheetGuide:
          hasSeenSearchCheatsheetGuide ?? this.hasSeenSearchCheatsheetGuide,
      hasSeenKeyboardShortcutsGuide:
          hasSeenKeyboardShortcutsGuide ?? this.hasSeenKeyboardShortcutsGuide,
      isSupporter: isSupporter ?? this.isSupporter,
      supporterSource: clearSupporterSource
          ? null
          : (supporterSource ?? this.supporterSource),
      useAmoledDark: useAmoledDark ?? this.useAmoledDark,
      customThemePalette: customThemePalette ?? this.customThemePalette,
      customAppIcon: customAppIcon ?? this.customAppIcon,
    );
  }

  /// Serializes all settings for backup export.
  ///
  /// AI provider API keys and HuggingFace access tokens are only included when
  /// [includeSecrets] is `true` (matching [includeApiKeysInBackup]).
  Map<String, dynamic> toJson({bool includeSecrets = false}) => {
    'gridColumns': gridColumns,
    'postGridViewMode': postGridViewMode.name,
    'squareGridTiles': squareGridTiles,
    'dimViewedPosts': dimViewedPosts,
    'hideViewedPosts': hideViewedPosts,
    'markViewedFromGrid': markViewedFromGrid,
    'markViewedOnOpen': markViewedOnOpen,
    'animateGridVideos': animateGridVideos,
    'lowDataWifiGrid': lowDataWifiGrid,
    'lowDataMobileGrid': lowDataMobileGrid,
    'preferMarkdownInput': preferMarkdownInput,
    'lastDismissedNewsId': lastDismissedNewsId,
    'themeMode': themeMode.name,
    'useDynamicColor': useDynamicColor,
    'gridResolution': gridResolution.name,
    'viewerResolution': viewerResolution.name,
    'mobileGridResolution': mobileGridResolution.name,
    'mobileViewerResolution': mobileViewerResolution.name,
    'preloadImagesOnWifi': preloadImagesOnWifi,
    'preloadImagesOnMobileData': preloadImagesOnMobileData,
    'preloadViewerResolutionOnWifi': preloadViewerResolutionOnWifi,
    'preloadViewerResolutionOnMobileData': preloadViewerResolutionOnMobileData,
    'tagDbWifiOnly': tagDbWifiOnly,
    'postsPerPage': postsPerPage,
    'followedTagsSyncMode': followedTagsSyncMode.name,
    'followedTagsSyncIntervalMinutes': followedTagsSyncIntervalMinutes,
    'imageCacheMaxSizeMb': imageCacheMaxSizeMb,
    'upvoteOnFavorite': upvoteOnFavorite,
    'downloadOnFavorite': downloadOnFavorite,
    'doubleTapAction': doubleTapAction.name,
    'backupDirectory': backupDirectory,
    'backupDirectoryLabel': backupDirectoryLabel,
    'includeApiKeysInBackup': includeApiKeysInBackup,
    'downloadDirectory': downloadDirectory,
    'downloadDirectoryLabel': downloadDirectoryLabel,
    'downloadFilenameTemplate': downloadFilenameTemplate,
    'hasAcknowledgedUploadGuidelines': hasAcknowledgedUploadGuidelines,
    'aiTaggingEnabled': aiTaggingEnabled,
    'hasAcknowledgedAiTaggingWarning': hasAcknowledgedAiTaggingWarning,
    'aiTaggerProvider': aiTaggerProvider.name,
    'aiHuggingFacePresetId': aiHuggingFacePresetId,
    'aiCustomHuggingFaceRepo': aiCustomHuggingFaceRepo,
    'aiCustomHuggingFaceModelFile': aiCustomHuggingFaceModelFile,
    'aiCustomHuggingFaceTagsFile': aiCustomHuggingFaceTagsFile,
    'aiCustomHuggingFacePreprocess': aiCustomHuggingFacePreprocess.name,
    'aiHuggingFaceToken': includeSecrets ? aiHuggingFaceToken : null,
    'aiConfidenceThreshold': aiConfidenceThreshold,
    'aiMaxSuggestedTags': aiMaxSuggestedTags,
    'aiOnlyDatabaseVerifiedTags': aiOnlyDatabaseVerifiedTags,
    'geminiApiKey': includeSecrets ? geminiApiKey : null,
    'geminiModel': geminiModel,
    'claudeApiKey': includeSecrets ? claudeApiKey : null,
    'claudeModel': claudeModel,
    'openaiApiKey': includeSecrets ? openaiApiKey : null,
    'openaiModel': openaiModel,
    'openaiBaseUrl': openaiBaseUrl,
    'drawerVisibilityOverrides': drawerVisibilityOverrides,
    'drawerSectionOrder': drawerSectionOrder,
    'hiddenSearchBarButtons': hiddenSearchBarButtons.toList(growable: false),
    'leftHandedMode': leftHandedMode,
    'desktopRailExpanded': desktopRailExpanded,
    'autoRotateWidescreenVideos': autoRotateWidescreenVideos,
    'autoRotateWidescreenImages': autoRotateWidescreenImages,
    'videoMuted': videoMuted,
    'videoLongPressSpeed': videoLongPressSpeed,
    'showNewPostPills': showNewPostPills,
    'confirmRemoveFromPool': confirmRemoveFromPool,
    'quickEditTags': quickEditTags,
    'searchBarMode': searchBarMode.name,
    'hasSeenGesturesGuide': hasSeenGesturesGuide,
    'hasSeenSearchCheatsheetGuide': hasSeenSearchCheatsheetGuide,
    'hasSeenKeyboardShortcutsGuide': hasSeenKeyboardShortcutsGuide,
    'isSupporter': isSupporter,
    'supporterSource': supporterSource,
    'useAmoledDark': useAmoledDark,
    'customThemePalette': customThemePalette.name,
    'customAppIcon': customAppIcon.name,
  };

  /// Deserializes [AppSettings] from a backup/export JSON map.
  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final rawCols = (json['gridColumns'] as num?)?.toInt();
    final cols = (rawCols != null && rawCols >= 1 && rawCols <= 6)
        ? rawCols
        : null;
    final legacySquareGridTiles = json['squareGridTiles'] is bool
        ? json['squareGridTiles'] as bool
        : false;
    final rawPosts =
        (json['postsPerPage'] as num?)?.toInt() ?? defaultPostsPerPage;
    final rawInterval = (json['followedTagsSyncIntervalMinutes'] as num?)
        ?.toInt();
    final rawCacheMb =
        (json['imageCacheMaxSizeMb'] as num?)?.toInt() ??
        defaultImageCacheMaxSizeMb;
    final backupDir = SettingsRepository._nonEmptyString(
      json['backupDirectory'] as String?,
    );
    final backupLabel = backupDir == null
        ? null
        : SettingsRepository._nonEmptyString(
            json['backupDirectoryLabel'] as String?,
          );
    final downloadDir = SettingsRepository._nonEmptyString(
      json['downloadDirectory'] as String?,
    );
    final downloadLabel = downloadDir == null
        ? null
        : SettingsRepository._nonEmptyString(
            json['downloadDirectoryLabel'] as String?,
          );
    final rawTemplate = (json['downloadFilenameTemplate'] as String?)?.trim();
    final isSupporter = json['isSupporter'] is bool
        ? json['isSupporter'] as bool
        : false;
    final supporterSource = isSupporter
        ? SettingsRepository._nonEmptyString(json['supporterSource'] as String?)
        : null;

    return AppSettings(
      gridColumns: cols,
      postGridViewMode: SettingsRepository._parsePostGridViewMode(
        json['postGridViewMode'] as String?,
        legacySquareGridTiles: legacySquareGridTiles,
      ),
      dimViewedPosts: json['dimViewedPosts'] is bool
          ? json['dimViewedPosts'] as bool
          : false,
      hideViewedPosts: json['hideViewedPosts'] is bool
          ? json['hideViewedPosts'] as bool
          : false,
      markViewedFromGrid: json['markViewedFromGrid'] is bool
          ? json['markViewedFromGrid'] as bool
          : false,
      markViewedOnOpen: json['markViewedOnOpen'] is bool
          ? json['markViewedOnOpen'] as bool
          : true,
      animateGridVideos: json['animateGridVideos'] is bool
          ? json['animateGridVideos'] as bool
          : false,
      lowDataWifiGrid: json['lowDataWifiGrid'] is bool
          ? json['lowDataWifiGrid'] as bool
          : false,
      lowDataMobileGrid: json['lowDataMobileGrid'] is bool
          ? json['lowDataMobileGrid'] as bool
          : false,
      preferMarkdownInput: json['preferMarkdownInput'] is bool
          ? json['preferMarkdownInput'] as bool
          : false,
      lastDismissedNewsId: (json['lastDismissedNewsId'] as num?)?.toInt(),
      themeMode: SettingsRepository._parseThemeMode(
        json['themeMode'] as String?,
      ),
      useDynamicColor: json['useDynamicColor'] is bool
          ? json['useDynamicColor'] as bool
          : true,
      gridResolution: SettingsRepository._parseResolution(
        json['gridResolution'] as String?,
        fallback: ImageResolution.preview,
      ),
      viewerResolution: SettingsRepository._parseResolution(
        json['viewerResolution'] as String?,
        fallback: ImageResolution.sample,
      ),
      mobileGridResolution: SettingsRepository._parseResolution(
        json['mobileGridResolution'] as String?,
        fallback: ImageResolution.preview,
      ),
      mobileViewerResolution: SettingsRepository._parseResolution(
        json['mobileViewerResolution'] as String?,
        fallback: ImageResolution.sample,
      ),
      preloadImagesOnWifi: json['preloadImagesOnWifi'] is bool
          ? json['preloadImagesOnWifi'] as bool
          : true,
      preloadImagesOnMobileData: json['preloadImagesOnMobileData'] is bool
          ? json['preloadImagesOnMobileData'] as bool
          : false,
      preloadViewerResolutionOnWifi:
          json['preloadViewerResolutionOnWifi'] is bool
          ? json['preloadViewerResolutionOnWifi'] as bool
          : false,
      preloadViewerResolutionOnMobileData:
          json['preloadViewerResolutionOnMobileData'] is bool
          ? json['preloadViewerResolutionOnMobileData'] as bool
          : false,
      tagDbWifiOnly: json['tagDbWifiOnly'] is bool
          ? json['tagDbWifiOnly'] as bool
          : true,
      postsPerPage: rawPosts.clamp(minPostsPerPage, maxPostsPerPage),
      followedTagsSyncMode: SettingsRepository._parseFollowedTagsSyncMode(
        json['followedTagsSyncMode'] as String?,
      ),
      followedTagsSyncIntervalMinutes: (rawInterval != null && rawInterval > 0)
          ? rawInterval.clamp(
              minFollowedTagsSyncIntervalMinutes,
              maxFollowedTagsSyncIntervalMinutes,
            )
          : null,
      imageCacheMaxSizeMb: rawCacheMb.clamp(
        minImageCacheMaxSizeMb,
        maxImageCacheMaxSizeMb,
      ),
      upvoteOnFavorite: json['upvoteOnFavorite'] is bool
          ? json['upvoteOnFavorite'] as bool
          : false,
      downloadOnFavorite: json['downloadOnFavorite'] is bool
          ? json['downloadOnFavorite'] as bool
          : false,
      doubleTapAction: SettingsRepository._parseDoubleTapAction(
        json['doubleTapAction'] as String?,
      ),
      backupDirectory: backupDir,
      backupDirectoryLabel: backupLabel,
      includeApiKeysInBackup: json['includeApiKeysInBackup'] is bool
          ? json['includeApiKeysInBackup'] as bool
          : false,
      downloadDirectory: downloadDir,
      downloadDirectoryLabel: downloadLabel,
      downloadFilenameTemplate: (rawTemplate != null && rawTemplate.isNotEmpty)
          ? rawTemplate
          : defaultDownloadFilenameTemplate,
      hasAcknowledgedUploadGuidelines:
          json['hasAcknowledgedUploadGuidelines'] is bool
          ? json['hasAcknowledgedUploadGuidelines'] as bool
          : false,
      aiTaggingEnabled: json['aiTaggingEnabled'] is bool
          ? json['aiTaggingEnabled'] as bool
          : false,
      hasAcknowledgedAiTaggingWarning:
          json['hasAcknowledgedAiTaggingWarning'] is bool
          ? json['hasAcknowledgedAiTaggingWarning'] as bool
          : false,
      aiTaggerProvider: SettingsRepository._parseAiTaggerProvider(
        json['aiTaggerProvider'] as String?,
      ),
      aiHuggingFacePresetId:
          SettingsRepository._nonEmptyString(
            json['aiHuggingFacePresetId'] as String?,
          ) ??
          HuggingFaceTaggerPreset.defaultPresetId,
      aiCustomHuggingFaceRepo: SettingsRepository._nonEmptyString(
        json['aiCustomHuggingFaceRepo'] as String?,
      ),
      aiCustomHuggingFaceModelFile: SettingsRepository._nonEmptyString(
        json['aiCustomHuggingFaceModelFile'] as String?,
      ),
      aiCustomHuggingFaceTagsFile: SettingsRepository._nonEmptyString(
        json['aiCustomHuggingFaceTagsFile'] as String?,
      ),
      aiCustomHuggingFacePreprocess: SettingsRepository._parseHfPreprocessMode(
        json['aiCustomHuggingFacePreprocess'] as String?,
      ),
      aiHuggingFaceToken: SettingsRepository._nonEmptyString(
        json['aiHuggingFaceToken'] as String?,
      ),
      aiConfidenceThreshold:
          ((json['aiConfidenceThreshold'] as num?)?.toDouble() ??
                  defaultAiConfidenceThreshold)
              .clamp(minAiConfidenceThreshold, maxAiConfidenceThreshold),
      aiMaxSuggestedTags:
          ((json['aiMaxSuggestedTags'] as num?)?.toInt() ??
                  defaultAiMaxSuggestedTags)
              .clamp(minAiMaxSuggestedTags, maxAiMaxSuggestedTags),
      aiOnlyDatabaseVerifiedTags: json['aiOnlyDatabaseVerifiedTags'] is bool
          ? json['aiOnlyDatabaseVerifiedTags'] as bool
          : true,
      geminiApiKey: SettingsRepository._nonEmptyString(
        json['geminiApiKey'] as String?,
      ),
      geminiModel:
          SettingsRepository._nonEmptyString(json['geminiModel'] as String?) ??
          defaultGeminiModel,
      claudeApiKey: SettingsRepository._nonEmptyString(
        json['claudeApiKey'] as String?,
      ),
      claudeModel:
          SettingsRepository._nonEmptyString(json['claudeModel'] as String?) ??
          defaultClaudeModel,
      openaiApiKey: SettingsRepository._nonEmptyString(
        json['openaiApiKey'] as String?,
      ),
      openaiModel:
          SettingsRepository._nonEmptyString(json['openaiModel'] as String?) ??
          defaultOpenAiModel,
      openaiBaseUrl: SettingsRepository._sanitizeOpenAiBaseUrlOrDefault(
        SettingsRepository._nonEmptyString(json['openaiBaseUrl'] as String?),
      ),
      drawerVisibilityOverrides:
          SettingsRepository._parseDrawerVisibilityOverridesMap(
            json['drawerVisibilityOverrides'],
          ),
      drawerSectionOrder: SettingsRepository._parseDrawerSectionOrderList(
        json['drawerSectionOrder'],
      ),
      hiddenSearchBarButtons: SettingsRepository._parseHiddenSearchBarButtons(
        json['hiddenSearchBarButtons'],
      ),
      leftHandedMode: json['leftHandedMode'] is bool
          ? json['leftHandedMode'] as bool
          : false,
      desktopRailExpanded: json['desktopRailExpanded'] is bool
          ? json['desktopRailExpanded'] as bool
          : false,
      autoRotateWidescreenVideos: json['autoRotateWidescreenVideos'] is bool
          ? json['autoRotateWidescreenVideos'] as bool
          : false,
      autoRotateWidescreenImages: json['autoRotateWidescreenImages'] is bool
          ? json['autoRotateWidescreenImages'] as bool
          : false,
      videoMuted: json['videoMuted'] is bool
          ? json['videoMuted'] as bool
          : true,
      videoLongPressSpeed: sanitizeVideoLongPressSpeed(
        (json['videoLongPressSpeed'] as num?)?.toDouble(),
      ),
      showNewPostPills: json['showNewPostPills'] is bool
          ? json['showNewPostPills'] as bool
          : true,
      confirmRemoveFromPool: json['confirmRemoveFromPool'] is bool
          ? json['confirmRemoveFromPool'] as bool
          : true,
      quickEditTags: List<String>.unmodifiable(
        (json['quickEditTags'] is List
            ? (json['quickEditTags'] as List)
                  .whereType<String>()
                  .map((t) => t.trim().toLowerCase())
                  .where((t) => t.isNotEmpty)
                  .toSet()
                  .toList(growable: false)
            : const <String>[]),
      ),
      searchBarMode: SettingsRepository._parseSearchBarMode(
        json['searchBarMode'] as String?,
      ),
      hasSeenGesturesGuide: json['hasSeenGesturesGuide'] is bool
          ? json['hasSeenGesturesGuide'] as bool
          : false,
      hasSeenSearchCheatsheetGuide: json['hasSeenSearchCheatsheetGuide'] is bool
          ? json['hasSeenSearchCheatsheetGuide'] as bool
          : false,
      hasSeenKeyboardShortcutsGuide:
          json['hasSeenKeyboardShortcutsGuide'] is bool
          ? json['hasSeenKeyboardShortcutsGuide'] as bool
          : false,
      isSupporter: isSupporter,
      supporterSource: supporterSource,
      useAmoledDark: json['useAmoledDark'] is bool
          ? json['useAmoledDark'] as bool
          : false,
      customThemePalette: AppThemePalettes.parseId(
        json['customThemePalette'] as String?,
      ),
      customAppIcon: AppIconOptions.parseId(json['customAppIcon'] as String?),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AppSettings &&
        other.gridColumns == gridColumns &&
        other.postGridViewMode == postGridViewMode &&
        other.dimViewedPosts == dimViewedPosts &&
        other.hideViewedPosts == hideViewedPosts &&
        other.markViewedFromGrid == markViewedFromGrid &&
        other.markViewedOnOpen == markViewedOnOpen &&
        other.animateGridVideos == animateGridVideos &&
        other.lowDataWifiGrid == lowDataWifiGrid &&
        other.lowDataMobileGrid == lowDataMobileGrid &&
        other.preferMarkdownInput == preferMarkdownInput &&
        other.lastDismissedNewsId == lastDismissedNewsId &&
        other.themeMode == themeMode &&
        other.useDynamicColor == useDynamicColor &&
        other.gridResolution == gridResolution &&
        other.viewerResolution == viewerResolution &&
        other.mobileGridResolution == mobileGridResolution &&
        other.mobileViewerResolution == mobileViewerResolution &&
        other.preloadImagesOnWifi == preloadImagesOnWifi &&
        other.preloadImagesOnMobileData == preloadImagesOnMobileData &&
        other.preloadViewerResolutionOnWifi == preloadViewerResolutionOnWifi &&
        other.preloadViewerResolutionOnMobileData ==
            preloadViewerResolutionOnMobileData &&
        other.tagDbWifiOnly == tagDbWifiOnly &&
        other.postsPerPage == postsPerPage &&
        other.followedTagsSyncMode == followedTagsSyncMode &&
        other.followedTagsSyncIntervalMinutes ==
            followedTagsSyncIntervalMinutes &&
        other.imageCacheMaxSizeMb == imageCacheMaxSizeMb &&
        other.upvoteOnFavorite == upvoteOnFavorite &&
        other.downloadOnFavorite == downloadOnFavorite &&
        other.doubleTapAction == doubleTapAction &&
        other.backupDirectory == backupDirectory &&
        other.backupDirectoryLabel == backupDirectoryLabel &&
        other.includeApiKeysInBackup == includeApiKeysInBackup &&
        other.downloadDirectory == downloadDirectory &&
        other.downloadDirectoryLabel == downloadDirectoryLabel &&
        other.downloadFilenameTemplate == downloadFilenameTemplate &&
        other.hasAcknowledgedUploadGuidelines ==
            hasAcknowledgedUploadGuidelines &&
        other.aiTaggingEnabled == aiTaggingEnabled &&
        other.hasAcknowledgedAiTaggingWarning ==
            hasAcknowledgedAiTaggingWarning &&
        other.aiTaggerProvider == aiTaggerProvider &&
        other.aiHuggingFacePresetId == aiHuggingFacePresetId &&
        other.aiCustomHuggingFaceRepo == aiCustomHuggingFaceRepo &&
        other.aiCustomHuggingFaceModelFile == aiCustomHuggingFaceModelFile &&
        other.aiCustomHuggingFaceTagsFile == aiCustomHuggingFaceTagsFile &&
        other.aiCustomHuggingFacePreprocess == aiCustomHuggingFacePreprocess &&
        other.aiHuggingFaceToken == aiHuggingFaceToken &&
        other.aiConfidenceThreshold == aiConfidenceThreshold &&
        other.aiMaxSuggestedTags == aiMaxSuggestedTags &&
        other.aiOnlyDatabaseVerifiedTags == aiOnlyDatabaseVerifiedTags &&
        other.geminiApiKey == geminiApiKey &&
        other.geminiModel == geminiModel &&
        other.claudeApiKey == claudeApiKey &&
        other.claudeModel == claudeModel &&
        other.openaiApiKey == openaiApiKey &&
        other.openaiModel == openaiModel &&
        other.openaiBaseUrl == openaiBaseUrl &&
        mapEquals(other.drawerVisibilityOverrides, drawerVisibilityOverrides) &&
        listEquals(other.drawerSectionOrder, drawerSectionOrder) &&
        setEquals(other.hiddenSearchBarButtons, hiddenSearchBarButtons) &&
        other.leftHandedMode == leftHandedMode &&
        other.desktopRailExpanded == desktopRailExpanded &&
        other.autoRotateWidescreenVideos == autoRotateWidescreenVideos &&
        other.autoRotateWidescreenImages == autoRotateWidescreenImages &&
        other.videoMuted == videoMuted &&
        other.videoLongPressSpeed == videoLongPressSpeed &&
        other.showNewPostPills == showNewPostPills &&
        other.confirmRemoveFromPool == confirmRemoveFromPool &&
        listEquals(other.quickEditTags, quickEditTags) &&
        other.searchBarMode == searchBarMode &&
        other.hasSeenGesturesGuide == hasSeenGesturesGuide &&
        other.hasSeenSearchCheatsheetGuide == hasSeenSearchCheatsheetGuide &&
        other.hasSeenKeyboardShortcutsGuide == hasSeenKeyboardShortcutsGuide &&
        other.isSupporter == isSupporter &&
        other.supporterSource == supporterSource &&
        other.useAmoledDark == useAmoledDark &&
        other.customThemePalette == customThemePalette &&
        other.customAppIcon == customAppIcon;
  }

  @override
  int get hashCode => Object.hashAll([
    gridColumns,
    postGridViewMode,
    dimViewedPosts,
    hideViewedPosts,
    markViewedFromGrid,
    markViewedOnOpen,
    animateGridVideos,
    lowDataWifiGrid,
    lowDataMobileGrid,
    preferMarkdownInput,
    lastDismissedNewsId,
    themeMode,
    useDynamicColor,
    gridResolution,
    viewerResolution,
    mobileGridResolution,
    mobileViewerResolution,
    preloadImagesOnWifi,
    preloadImagesOnMobileData,
    preloadViewerResolutionOnWifi,
    preloadViewerResolutionOnMobileData,
    tagDbWifiOnly,
    postsPerPage,
    followedTagsSyncMode,
    followedTagsSyncIntervalMinutes,
    imageCacheMaxSizeMb,
    upvoteOnFavorite,
    downloadOnFavorite,
    doubleTapAction,
    backupDirectory,
    backupDirectoryLabel,
    includeApiKeysInBackup,
    downloadDirectory,
    downloadDirectoryLabel,
    downloadFilenameTemplate,
    hasAcknowledgedUploadGuidelines,
    aiTaggingEnabled,
    hasAcknowledgedAiTaggingWarning,
    aiTaggerProvider,
    aiHuggingFacePresetId,
    aiCustomHuggingFaceRepo,
    aiCustomHuggingFaceModelFile,
    aiCustomHuggingFaceTagsFile,
    aiCustomHuggingFacePreprocess,
    aiHuggingFaceToken,
    aiConfidenceThreshold,
    aiMaxSuggestedTags,
    aiOnlyDatabaseVerifiedTags,
    geminiApiKey,
    geminiModel,
    claudeApiKey,
    claudeModel,
    openaiApiKey,
    openaiModel,
    openaiBaseUrl,
    Object.hashAllUnordered(
      drawerVisibilityOverrides.entries.map(
        (entry) => Object.hash(entry.key, entry.value),
      ),
    ),
    Object.hashAll(drawerSectionOrder),
    Object.hashAllUnordered(hiddenSearchBarButtons),
    leftHandedMode,
    desktopRailExpanded,
    autoRotateWidescreenVideos,
    autoRotateWidescreenImages,
    videoMuted,
    videoLongPressSpeed,
    showNewPostPills,
    confirmRemoveFromPool,
    Object.hashAll(quickEditTags),
    searchBarMode,
    hasSeenGesturesGuide,
    hasSeenSearchCheatsheetGuide,
    hasSeenKeyboardShortcutsGuide,
    isSupporter,
    supporterSource,
    useAmoledDark,
    customThemePalette,
    customAppIcon,
  ]);
}

/// Persists [AppSettings] in [SharedPreferences] (and secrets in
/// [SecureSecretStore]) and notifies UI listeners.
class SettingsRepository extends ChangeNotifier {
  SettingsRepository(this._prefs, {SecureSecretStore? secretStore})
    : _secretStore = secretStore ?? SecureSecretStore.instance;

  static const String _hfTokenSecretKey = 'settings.ai_hf_token';
  static const String _geminiApiKeySecretKey = 'settings.ai_gemini_api_key';
  static const String _claudeApiKeySecretKey = 'settings.ai_claude_api_key';
  static const String _openaiApiKeySecretKey = 'settings.ai_openai_api_key';

  static const String _gridColumnsKey = 'e305.settings.grid_columns.v1';
  static const String _themeModeKey = 'e305.settings.theme_mode.v1';
  static const String _dynamicColorKey = 'e305.settings.dynamic_color.v1';
  static const String _gridResolutionKey = 'e305.settings.grid_resolution.v1';
  static const String _viewerResolutionKey =
      'e305.settings.viewer_resolution.v1';
  static const String _mobileGridResolutionKey =
      'e305.settings.mobile_grid_resolution.v1';
  static const String _mobileViewerResolutionKey =
      'e305.settings.mobile_viewer_resolution.v1';
  static const String _preloadWifiKey = 'e305.settings.preload_wifi.v1';
  static const String _preloadMobileKey = 'e305.settings.preload_mobile.v1';
  static const String _preloadViewerWifiKey =
      'e305.settings.preload_viewer_wifi.v1';
  static const String _preloadViewerMobileKey =
      'e305.settings.preload_viewer_mobile.v1';
  static const String tagDbWifiOnlyKey = 'e305.settings.tag_db_wifi_only.v1';
  static const String _postsPerPageKey = 'e305.settings.posts_per_page.v1';
  static const String followedTagsSyncModeKey =
      'e305.settings.followed_tags_sync_mode.v1';
  static const String followedTagsSyncIntervalKey =
      'e305.settings.followed_tags_sync_interval_min.v1';
  static const String imageCacheMaxSizeMbKey =
      'e305.settings.image_cache_max_mb.v1';
  static const String _upvoteOnFavoriteKey =
      'e305.settings.upvote_on_favorite.v1';
  static const String downloadOnFavoriteKey =
      'e305.settings.download_on_favorite.v1';
  static const String _doubleTapActionKey =
      'e305.settings.double_tap_action.v1';
  static const String _backupDirectoryKey = 'e305.settings.backup_directory.v1';
  static const String _backupDirectoryLabelKey =
      'e305.settings.backup_directory_label.v1';
  static const String _includeApiKeysInBackupKey =
      'e305.settings.backup_include_api_keys.v1';
  static const String _downloadDirectoryKey =
      'e305.settings.download_directory.v1';
  static const String _downloadDirectoryLabelKey =
      'e305.settings.download_directory_label.v1';
  static const String _downloadFilenameTemplateKey =
      'e305.settings.download_filename_template.v1';
  static const String _hasAcknowledgedUploadGuidelinesKey =
      'e305.settings.upload_guidelines_ack.v1';
  static const String _aiTaggingEnabledKey =
      'e305.settings.ai_tagging_enabled.v1';
  static const String _hasAcknowledgedAiTaggingWarningKey =
      'e305.settings.ai_tagging_warning_ack.v1';
  static const String _aiTaggerProviderKey =
      'e305.settings.ai_tagger_provider.v1';
  static const String _aiHfPresetIdKey = 'e305.settings.ai_hf_preset_id.v1';
  static const String _aiCustomHfRepoKey = 'e305.settings.ai_custom_hf_repo.v1';
  static const String _aiCustomHfModelFileKey =
      'e305.settings.ai_custom_hf_model_file.v1';
  static const String _aiCustomHfTagsFileKey =
      'e305.settings.ai_custom_hf_tags_file.v1';
  static const String _aiCustomHfPreprocessKey =
      'e305.settings.ai_custom_hf_preprocess.v1';
  static const String _aiHfTokenKey = 'e305.settings.ai_hf_token.v1';
  static const String _aiConfidenceThresholdKey =
      'e305.settings.ai_confidence_threshold.v1';
  static const String _aiMaxSuggestedTagsKey =
      'e305.settings.ai_max_suggested_tags.v1';
  static const String _aiOnlyDbVerifiedKey =
      'e305.settings.ai_only_db_verified.v1';
  static const String _geminiApiKeyKey = 'e305.settings.ai_gemini_api_key.v1';
  static const String _geminiModelKey = 'e305.settings.ai_gemini_model.v1';
  static const String _claudeApiKeyKey = 'e305.settings.ai_claude_api_key.v1';
  static const String _claudeModelKey = 'e305.settings.ai_claude_model.v1';
  static const String _openaiApiKeyKey = 'e305.settings.ai_openai_api_key.v1';
  static const String _openaiModelKey = 'e305.settings.ai_openai_model.v1';
  static const String _openaiBaseUrlKey = 'e305.settings.ai_openai_base_url.v1';
  static const String drawerVisibilityOverridesKey =
      'e305.settings.drawer_visibility_overrides.v1';
  static const String drawerSectionOrderKey =
      'e305.settings.drawer_section_order.v1';
  static const String hiddenSearchBarButtonsKey =
      'e305.settings.hidden_search_bar_buttons.v1';
  static const String _leftHandedModeKey = 'e305.settings.left_handed_mode.v1';
  static const String desktopRailExpandedKey =
      'e305.settings.desktop_rail_expanded.v1';
  static const String _autoRotateWidescreenVideosKey =
      'e305.settings.auto_rotate_widescreen_videos.v1';
  static const String _autoRotateWidescreenImagesKey =
      'e305.settings.auto_rotate_widescreen_images.v1';
  static const String _videoMutedKey = 'e305.settings.video_muted.v1';
  static const String videoLongPressSpeedKey =
      'e305.settings.video_long_press_speed.v1';
  static const String showNewPostPillsKey =
      'e305.settings.show_new_post_pills.v1';
  static const String _confirmRemoveFromPoolKey =
      'e305.settings.confirm_remove_from_pool.v1';
  static const String _quickEditTagsKey = 'e305.settings.quick_edit_tags.v1';
  static const String _searchBarModeKey = 'e305.settings.search_bar_mode.v1';
  static const String _hasSeenGesturesGuideKey =
      'e305.onboarding.gestures_guide_seen.v1';
  static const String _hasSeenSearchCheatsheetGuideKey =
      'e305.onboarding.search_cheatsheet_seen.v1';
  static const String keyboardShortcutsGuideSeenKey =
      'e305.onboarding.keyboard_shortcuts_seen.v1';
  static const String _isSupporterKey = 'e305.supporter.unlocked.v1';
  static const String _supporterSourceKey = 'e305.supporter.source.v1';
  static const String _useAmoledDarkKey = 'e305.settings.amoled_dark.v1';
  static const String _customThemePaletteKey =
      'e305.settings.custom_theme_palette.v1';
  static const String _customAppIconKey = 'e305.settings.custom_app_icon.v1';
  static const String postGridViewModeKey =
      'e305.settings.post_grid_view_mode.v1';
  static const String _squareGridTilesKey =
      'e305.settings.square_grid_tiles.v1';
  static const String _dimViewedPostsKey = 'e305.settings.dim_viewed_posts.v1';
  static const String _hideViewedPostsKey =
      'e305.settings.hide_viewed_posts.v1';
  static const String _markViewedFromGridKey =
      'e305.settings.mark_viewed_from_grid.v1';
  static const String _markViewedOnOpenKey =
      'e305.settings.mark_viewed_on_open.v1';
  static const String _animateGridVideosKey =
      'e305.settings.animate_grid_videos.v1';
  static const String _lowDataWifiGridKey =
      'e305.settings.low_data_wifi_grid.v1';
  static const String _lowDataMobileGridKey =
      'e305.settings.low_data_mobile_grid.v1';
  static const String _preferMarkdownInputKey =
      'e305.settings.prefer_markdown_input.v1';
  static const String _lastDismissedNewsIdKey =
      'e305.settings.last_dismissed_news_id.v1';

  final SharedPreferences _prefs;
  final SecureSecretStore _secretStore;
  AppSettings _settings = const AppSettings();
  void Function(bool preferMarkdown)? _dtextPrefCallback;
  void Function(bool muted)? _videoMutedPrefCallback;

  AppSettings get settings => _settings;

  void _registerDTextPrefCallback() {
    final callback = _dtextPrefCallback ??= (bool enabled) {
      setPreferMarkdownInput(enabled);
    };
    DTextInputPreferences.onPreferenceChanged = callback;
  }

  void _registerVideoMutedPrefCallback() {
    final callback = _videoMutedPrefCallback ??= (bool muted) {
      setVideoMuted(muted);
    };
    VideoPlaybackPreferences.onPreferenceChanged = callback;
  }

  @override
  void dispose() {
    if (_dtextPrefCallback != null &&
        identical(
          DTextInputPreferences.onPreferenceChanged,
          _dtextPrefCallback,
        )) {
      DTextInputPreferences.onPreferenceChanged = null;
    }
    if (_videoMutedPrefCallback != null &&
        identical(
          VideoPlaybackPreferences.onPreferenceChanged,
          _videoMutedPrefCallback,
        )) {
      VideoPlaybackPreferences.onPreferenceChanged = null;
    }
    super.dispose();
  }

  /// Loads saved settings from local storage.
  Future<void> load() async {
    final cols = _prefs.getInt(_gridColumnsKey);
    final legacySquareGridTiles = _prefs.getBool(_squareGridTilesKey) ?? false;
    final postGridViewMode = _parsePostGridViewMode(
      _prefs.getString(postGridViewModeKey),
      legacySquareGridTiles: legacySquareGridTiles,
    );
    final dimViewedPosts = _prefs.getBool(_dimViewedPostsKey) ?? false;
    final hideViewedPosts = _prefs.getBool(_hideViewedPostsKey) ?? false;
    final markViewedFromGrid = _prefs.getBool(_markViewedFromGridKey) ?? false;
    final markViewedOnOpen = _prefs.getBool(_markViewedOnOpenKey) ?? true;
    final animateGridVideos = _prefs.getBool(_animateGridVideosKey) ?? false;
    final lowDataWifiGrid = _prefs.getBool(_lowDataWifiGridKey) ?? false;
    final lowDataMobileGrid = _prefs.getBool(_lowDataMobileGridKey) ?? false;
    final preferMarkdownInput =
        _prefs.getBool(_preferMarkdownInputKey) ?? false;
    final lastDismissedNewsId = _prefs.getInt(_lastDismissedNewsIdKey);
    final themeMode = _parseThemeMode(_prefs.getString(_themeModeKey));
    final dynamicColor = _prefs.getBool(_dynamicColorKey) ?? true;
    final gridResolution = _parseResolution(
      _prefs.getString(_gridResolutionKey),
      fallback: ImageResolution.preview,
    );
    final viewerResolution = _parseResolution(
      _prefs.getString(_viewerResolutionKey),
      fallback: ImageResolution.sample,
    );
    final mobileGridResolution = _parseResolution(
      _prefs.getString(_mobileGridResolutionKey),
      fallback: ImageResolution.preview,
    );
    final mobileViewerResolution = _parseResolution(
      _prefs.getString(_mobileViewerResolutionKey),
      fallback: ImageResolution.sample,
    );
    final preloadImagesOnWifi = _prefs.getBool(_preloadWifiKey) ?? true;
    final preloadImagesOnMobileData =
        _prefs.getBool(_preloadMobileKey) ?? false;
    final preloadViewerResolutionOnWifi =
        _prefs.getBool(_preloadViewerWifiKey) ?? false;
    final preloadViewerResolutionOnMobileData =
        _prefs.getBool(_preloadViewerMobileKey) ?? false;
    final tagDbWifiOnly = _prefs.getBool(tagDbWifiOnlyKey) ?? true;
    final rawPostsPerPage =
        _prefs.getInt(_postsPerPageKey) ?? AppSettings.defaultPostsPerPage;
    final postsPerPage = rawPostsPerPage.clamp(
      AppSettings.minPostsPerPage,
      AppSettings.maxPostsPerPage,
    );
    final followedTagsSyncMode = _parseFollowedTagsSyncMode(
      _prefs.getString(followedTagsSyncModeKey),
    );
    final rawInterval = _prefs.getInt(followedTagsSyncIntervalKey);
    final followedTagsSyncIntervalMinutes = rawInterval?.clamp(
      AppSettings.minFollowedTagsSyncIntervalMinutes,
      AppSettings.maxFollowedTagsSyncIntervalMinutes,
    );
    final rawCacheMb =
        _prefs.getInt(imageCacheMaxSizeMbKey) ??
        AppSettings.defaultImageCacheMaxSizeMb;
    final imageCacheMaxSizeMb = rawCacheMb.clamp(
      AppSettings.minImageCacheMaxSizeMb,
      AppSettings.maxImageCacheMaxSizeMb,
    );
    final upvoteOnFavorite = _prefs.getBool(_upvoteOnFavoriteKey) ?? false;
    final downloadOnFavorite = _prefs.getBool(downloadOnFavoriteKey) ?? false;
    final doubleTapAction = _parseDoubleTapAction(
      _prefs.getString(_doubleTapActionKey),
    );
    final backupDirectory = _nonEmptyString(
      _prefs.getString(_backupDirectoryKey),
    );
    final backupDirectoryLabel = _nonEmptyString(
      _prefs.getString(_backupDirectoryLabelKey),
    );
    final includeApiKeysInBackup =
        _prefs.getBool(_includeApiKeysInBackupKey) ?? false;
    final downloadDirectory = _nonEmptyString(
      _prefs.getString(_downloadDirectoryKey),
    );
    final downloadDirectoryLabel = _nonEmptyString(
      _prefs.getString(_downloadDirectoryLabelKey),
    );
    final rawTemplate = _prefs.getString(_downloadFilenameTemplateKey)?.trim();
    final downloadFilenameTemplate =
        (rawTemplate != null && rawTemplate.isNotEmpty)
        ? rawTemplate
        : defaultDownloadFilenameTemplate;
    final hasAcknowledgedUploadGuidelines =
        _prefs.getBool(_hasAcknowledgedUploadGuidelinesKey) ?? false;
    final aiTaggingEnabled = _prefs.getBool(_aiTaggingEnabledKey) ?? false;
    final hasAcknowledgedAiTaggingWarning =
        _prefs.getBool(_hasAcknowledgedAiTaggingWarningKey) ?? false;
    final aiTaggerProvider = _parseAiTaggerProvider(
      _prefs.getString(_aiTaggerProviderKey),
    );
    final aiHuggingFacePresetId =
        _nonEmptyString(_prefs.getString(_aiHfPresetIdKey)) ??
        HuggingFaceTaggerPreset.defaultPresetId;
    final aiCustomHuggingFaceRepo = _nonEmptyString(
      _prefs.getString(_aiCustomHfRepoKey),
    );
    final aiCustomHuggingFaceModelFile = _nonEmptyString(
      _prefs.getString(_aiCustomHfModelFileKey),
    );
    final aiCustomHuggingFaceTagsFile = _nonEmptyString(
      _prefs.getString(_aiCustomHfTagsFileKey),
    );
    final aiCustomHuggingFacePreprocess = _parseHfPreprocessMode(
      _prefs.getString(_aiCustomHfPreprocessKey),
    );
    final legacyHfToken = _nonEmptyString(_prefs.getString(_aiHfTokenKey));
    final aiConfidenceThreshold =
        (_prefs.getDouble(_aiConfidenceThresholdKey) ??
                AppSettings.defaultAiConfidenceThreshold)
            .clamp(
              AppSettings.minAiConfidenceThreshold,
              AppSettings.maxAiConfidenceThreshold,
            );
    final aiMaxSuggestedTags =
        (_prefs.getInt(_aiMaxSuggestedTagsKey) ??
                AppSettings.defaultAiMaxSuggestedTags)
            .clamp(
              AppSettings.minAiMaxSuggestedTags,
              AppSettings.maxAiMaxSuggestedTags,
            );
    final aiOnlyDatabaseVerifiedTags =
        _prefs.getBool(_aiOnlyDbVerifiedKey) ?? true;
    final legacyGeminiKey = _nonEmptyString(_prefs.getString(_geminiApiKeyKey));
    final geminiModel =
        _nonEmptyString(_prefs.getString(_geminiModelKey)) ??
        AppSettings.defaultGeminiModel;
    final legacyClaudeKey = _nonEmptyString(_prefs.getString(_claudeApiKeyKey));
    final claudeModel =
        _nonEmptyString(_prefs.getString(_claudeModelKey)) ??
        AppSettings.defaultClaudeModel;
    final legacyOpenAiKey = _nonEmptyString(_prefs.getString(_openaiApiKeyKey));
    final openaiModel =
        _nonEmptyString(_prefs.getString(_openaiModelKey)) ??
        AppSettings.defaultOpenAiModel;
    final rawOpenAiBaseUrl = _nonEmptyString(
      _prefs.getString(_openaiBaseUrlKey),
    );
    final openaiBaseUrl = _sanitizeOpenAiBaseUrlOrDefault(rawOpenAiBaseUrl);

    final legacySecrets = <String, String>{
      _hfTokenSecretKey: ?legacyHfToken,
      _geminiApiKeySecretKey: ?legacyGeminiKey,
      _claudeApiKeySecretKey: ?legacyClaudeKey,
      _openaiApiKeySecretKey: ?legacyOpenAiKey,
    };
    const legacyPrefKeyBySecretKey = <String, String>{
      _hfTokenSecretKey: _aiHfTokenKey,
      _geminiApiKeySecretKey: _geminiApiKeyKey,
      _claudeApiKeySecretKey: _claudeApiKeyKey,
      _openaiApiKeySecretKey: _openaiApiKeyKey,
    };
    if (legacySecrets.isNotEmpty) {
      await _secretStore.migratePlaintextSecrets(
        legacySecrets,
        onMigrated: (secretKey) async {
          final prefKey = legacyPrefKeyBySecretKey[secretKey];
          if (prefKey != null) {
            await _prefs.remove(prefKey);
          }
        },
      );
    }

    final aiHuggingFaceToken = await _readSecretWithFallback(
      _hfTokenSecretKey,
      legacyHfToken,
    );
    final geminiApiKey = await _readSecretWithFallback(
      _geminiApiKeySecretKey,
      legacyGeminiKey,
    );
    final claudeApiKey = await _readSecretWithFallback(
      _claudeApiKeySecretKey,
      legacyClaudeKey,
    );
    final openaiApiKey = await _readSecretWithFallback(
      _openaiApiKeySecretKey,
      legacyOpenAiKey,
    );
    final drawerVisibilityOverrides = _parseDrawerVisibilityOverridesJson(
      _prefs.getString(drawerVisibilityOverridesKey),
    );
    final drawerSectionOrder = _parseDrawerSectionOrderList(
      _prefs.getStringList(drawerSectionOrderKey),
    );
    final hiddenSearchBarButtons = _parseHiddenSearchBarButtons(
      _prefs.getStringList(hiddenSearchBarButtonsKey),
    );
    final leftHandedMode = _prefs.getBool(_leftHandedModeKey) ?? false;
    final desktopRailExpanded = _prefs.getBool(desktopRailExpandedKey) ?? false;
    final autoRotateWidescreenVideos =
        _prefs.getBool(_autoRotateWidescreenVideosKey) ?? false;
    final autoRotateWidescreenImages =
        _prefs.getBool(_autoRotateWidescreenImagesKey) ?? false;
    final videoMuted = _prefs.getBool(_videoMutedKey) ?? true;
    final videoLongPressSpeed = AppSettings.sanitizeVideoLongPressSpeed(
      _prefs.getDouble(videoLongPressSpeedKey),
    );
    final showNewPostPills = _prefs.getBool(showNewPostPillsKey) ?? true;
    final confirmRemoveFromPool =
        _prefs.getBool(_confirmRemoveFromPoolKey) ?? true;
    final quickEditTags = List<String>.unmodifiable(
      (_prefs.getStringList(_quickEditTagsKey) ?? const <String>[])
          .map((t) => t.trim().toLowerCase())
          .where((t) => t.isNotEmpty)
          .toSet()
          .toList(growable: false),
    );
    final searchBarMode = _parseSearchBarMode(
      _prefs.getString(_searchBarModeKey),
    );
    final hasSeenGesturesGuide =
        _prefs.getBool(_hasSeenGesturesGuideKey) ?? false;
    final hasSeenSearchCheatsheetGuide =
        _prefs.getBool(_hasSeenSearchCheatsheetGuideKey) ?? false;
    final hasSeenKeyboardShortcutsGuide =
        _prefs.getBool(keyboardShortcutsGuideSeenKey) ?? false;
    final isSupporter = _prefs.getBool(_isSupporterKey) ?? false;
    final supporterSource = _nonEmptyString(
      _prefs.getString(_supporterSourceKey),
    );
    final useAmoledDark = _prefs.getBool(_useAmoledDarkKey) ?? false;
    final customThemePalette = AppThemePalettes.parseId(
      _prefs.getString(_customThemePaletteKey),
    );
    final customAppIcon = AppIconOptions.parseId(
      _prefs.getString(_customAppIconKey),
    );

    _settings = AppSettings(
      gridColumns: (cols != null && cols >= 1 && cols <= 6) ? cols : null,
      themeMode: themeMode,
      useDynamicColor: dynamicColor,
      gridResolution: gridResolution,
      viewerResolution: viewerResolution,
      mobileGridResolution: mobileGridResolution,
      mobileViewerResolution: mobileViewerResolution,
      preloadImagesOnWifi: preloadImagesOnWifi,
      preloadImagesOnMobileData: preloadImagesOnMobileData,
      preloadViewerResolutionOnWifi: preloadViewerResolutionOnWifi,
      preloadViewerResolutionOnMobileData: preloadViewerResolutionOnMobileData,
      tagDbWifiOnly: tagDbWifiOnly,
      postsPerPage: postsPerPage,
      followedTagsSyncMode: followedTagsSyncMode,
      followedTagsSyncIntervalMinutes: followedTagsSyncIntervalMinutes,
      imageCacheMaxSizeMb: imageCacheMaxSizeMb,
      upvoteOnFavorite: upvoteOnFavorite,
      downloadOnFavorite: downloadOnFavorite,
      doubleTapAction: doubleTapAction,
      backupDirectory: backupDirectory,
      backupDirectoryLabel: backupDirectory == null
          ? null
          : backupDirectoryLabel,
      includeApiKeysInBackup: includeApiKeysInBackup,
      downloadDirectory: downloadDirectory,
      downloadDirectoryLabel: downloadDirectory == null
          ? null
          : downloadDirectoryLabel,
      downloadFilenameTemplate: downloadFilenameTemplate,
      hasAcknowledgedUploadGuidelines: hasAcknowledgedUploadGuidelines,
      aiTaggingEnabled: aiTaggingEnabled,
      hasAcknowledgedAiTaggingWarning: hasAcknowledgedAiTaggingWarning,
      aiTaggerProvider: aiTaggerProvider,
      aiHuggingFacePresetId: aiHuggingFacePresetId,
      aiCustomHuggingFaceRepo: aiCustomHuggingFaceRepo,
      aiCustomHuggingFaceModelFile: aiCustomHuggingFaceModelFile,
      aiCustomHuggingFaceTagsFile: aiCustomHuggingFaceTagsFile,
      aiCustomHuggingFacePreprocess: aiCustomHuggingFacePreprocess,
      aiHuggingFaceToken: aiHuggingFaceToken,
      aiConfidenceThreshold: aiConfidenceThreshold,
      aiMaxSuggestedTags: aiMaxSuggestedTags,
      aiOnlyDatabaseVerifiedTags: aiOnlyDatabaseVerifiedTags,
      geminiApiKey: geminiApiKey,
      geminiModel: geminiModel,
      claudeApiKey: claudeApiKey,
      claudeModel: claudeModel,
      openaiApiKey: openaiApiKey,
      openaiModel: openaiModel,
      openaiBaseUrl: openaiBaseUrl,
      drawerVisibilityOverrides: drawerVisibilityOverrides,
      drawerSectionOrder: drawerSectionOrder,
      hiddenSearchBarButtons: hiddenSearchBarButtons,
      leftHandedMode: leftHandedMode,
      desktopRailExpanded: desktopRailExpanded,
      autoRotateWidescreenVideos: autoRotateWidescreenVideos,
      autoRotateWidescreenImages: autoRotateWidescreenImages,
      videoMuted: videoMuted,
      videoLongPressSpeed: videoLongPressSpeed,
      showNewPostPills: showNewPostPills,
      confirmRemoveFromPool: confirmRemoveFromPool,
      quickEditTags: quickEditTags,
      searchBarMode: searchBarMode,
      hasSeenGesturesGuide: hasSeenGesturesGuide,
      hasSeenSearchCheatsheetGuide: hasSeenSearchCheatsheetGuide,
      hasSeenKeyboardShortcutsGuide: hasSeenKeyboardShortcutsGuide,
      isSupporter: isSupporter,
      supporterSource: supporterSource,
      useAmoledDark: useAmoledDark,
      customThemePalette: customThemePalette,
      customAppIcon: customAppIcon,
      postGridViewMode: postGridViewMode,
      dimViewedPosts: dimViewedPosts,
      hideViewedPosts: hideViewedPosts,
      markViewedFromGrid: markViewedFromGrid,
      markViewedOnOpen: markViewedOnOpen,
      animateGridVideos: animateGridVideos,
      lowDataWifiGrid: lowDataWifiGrid,
      lowDataMobileGrid: lowDataMobileGrid,
      preferMarkdownInput: preferMarkdownInput,
      lastDismissedNewsId: lastDismissedNewsId,
    );
    DTextInputPreferences.preferMarkdown = preferMarkdownInput;
    _registerDTextPrefCallback();
    VideoPlaybackPreferences.isMuted = videoMuted;
    _registerVideoMutedPrefCallback();
    notifyListeners();
  }

  /// Selects the main post grid view mode (`1:1 Square` paged or `Infinite View`).
  Future<void> setPostGridViewMode(PostGridViewMode mode) async {
    if (_settings.postGridViewMode == mode) return;
    _settings = _settings.copyWith(postGridViewMode: mode);
    await Future.wait<Object?>([
      _prefs.setString(postGridViewModeKey, mode.name),
      _prefs.setBool(_squareGridTilesKey, mode == PostGridViewMode.squarePaged),
    ]);
    notifyListeners();
  }

  /// Toggles uniform `1:1` square cropping for all feed grid thumbnails.
  Future<void> setSquareGridTiles(bool enabled) => setPostGridViewMode(
    enabled ? PostGridViewMode.squarePaged : PostGridViewMode.infiniteView,
  );

  /// Toggles dimming already-viewed posts inside search & browse grids.
  Future<void> setDimViewedPosts(bool enabled) async {
    if (_settings.dimViewedPosts == enabled) return;
    _settings = _settings.copyWith(dimViewedPosts: enabled);
    await _prefs.setBool(_dimViewedPostsKey, enabled);
    notifyListeners();
  }

  /// Toggles hiding already-viewed posts inside search & browse grids.
  Future<void> setHideViewedPosts(bool enabled) async {
    if (_settings.hideViewedPosts == enabled) return;
    _settings = _settings.copyWith(hideViewedPosts: enabled);
    await _prefs.setBool(_hideViewedPostsKey, enabled);
    notifyListeners();
  }

  /// Toggles counting posts seen in the main feed grid as viewed.
  Future<void> setMarkViewedFromGrid(bool enabled) async {
    if (_settings.markViewedFromGrid == enabled) return;
    _settings = _settings.copyWith(markViewedFromGrid: enabled);
    await _prefs.setBool(_markViewedFromGridKey, enabled);
    notifyListeners();
  }

  /// Toggles counting posts opened in the post view menu as viewed.
  Future<void> setMarkViewedOnOpen(bool enabled) async {
    if (_settings.markViewedOnOpen == enabled) return;
    _settings = _settings.copyWith(markViewedOnOpen: enabled);
    await _prefs.setBool(_markViewedOnOpenKey, enabled);
    notifyListeners();
  }

  /// Toggles lightweight `mode=thumbnail` grid payloads on Wi-Fi.
  Future<void> setLowDataWifiGrid(bool enabled) async {
    if (_settings.lowDataWifiGrid == enabled) return;
    _settings = _settings.copyWith(lowDataWifiGrid: enabled);
    await _prefs.setBool(_lowDataWifiGridKey, enabled);
    notifyListeners();
  }

  /// Toggles playing muted looping video previews directly inside feed grids.
  Future<void> setAnimateGridVideos(bool enabled) async {
    if (_settings.animateGridVideos == enabled) return;
    _settings = _settings.copyWith(animateGridVideos: enabled);
    await _prefs.setBool(_animateGridVideosKey, enabled);
    notifyListeners();
  }

  /// Toggles lightweight `mode=thumbnail` grid payloads on metered mobile data.
  Future<void> setLowDataMobileGrid(bool enabled) async {
    if (_settings.lowDataMobileGrid == enabled) return;
    _settings = _settings.copyWith(lowDataMobileGrid: enabled);
    await _prefs.setBool(_lowDataMobileGridKey, enabled);
    notifyListeners();
  }

  /// Toggles defaulting text composers to Markdown mode (auto-converted to DText).
  Future<void> setPreferMarkdownInput(bool enabled) async {
    if (_settings.preferMarkdownInput == enabled) return;
    _settings = _settings.copyWith(preferMarkdownInput: enabled);
    DTextInputPreferences.preferMarkdown = enabled;
    await _prefs.setBool(_preferMarkdownInputKey, enabled);
    notifyListeners();
  }

  /// Records the ID of the most recently dismissed site news banner.
  Future<void> setLastDismissedNewsId(int? newsId) async {
    if (_settings.lastDismissedNewsId == newsId) return;
    _settings = newsId == null
        ? _settings.copyWith(clearLastDismissedNewsId: true)
        : _settings.copyWith(lastDismissedNewsId: newsId);
    if (newsId == null) {
      await _prefs.remove(_lastDismissedNewsIdKey);
    } else {
      await _prefs.setInt(_lastDismissedNewsIdKey, newsId);
    }
    notifyListeners();
  }

  /// Toggles left-handed layout & gesture mirroring.
  Future<void> setLeftHandedMode(bool enabled) async {
    if (_settings.leftHandedMode == enabled) return;
    _settings = _settings.copyWith(leftHandedMode: enabled);
    await _prefs.setBool(_leftHandedModeKey, enabled);
    notifyListeners();
  }

  /// Persists whether the permanent big-screen navigation rail is expanded.
  Future<void> setDesktopRailExpanded(bool expanded) async {
    if (_settings.desktopRailExpanded == expanded) return;
    _settings = _settings.copyWith(desktopRailExpanded: expanded);
    await _prefs.setBool(desktopRailExpandedKey, expanded);
    notifyListeners();
  }

  /// Toggles automatic landscape rotation when opening widescreen videos on a phone.
  Future<void> setAutoRotateWidescreenVideos(bool enabled) async {
    if (_settings.autoRotateWidescreenVideos == enabled) return;
    _settings = _settings.copyWith(autoRotateWidescreenVideos: enabled);
    await _prefs.setBool(_autoRotateWidescreenVideosKey, enabled);
    notifyListeners();
  }

  /// Toggles automatic landscape rotation when tapping widescreen images on a phone.
  Future<void> setAutoRotateWidescreenImages(bool enabled) async {
    if (_settings.autoRotateWidescreenImages == enabled) return;
    _settings = _settings.copyWith(autoRotateWidescreenImages: enabled);
    await _prefs.setBool(_autoRotateWidescreenImagesKey, enabled);
    notifyListeners();
  }

  /// Persists whether post viewer videos start muted (`true` by default on
  /// fresh install) and stays synced via [VideoPlaybackPreferences].
  Future<void> setVideoMuted(bool muted) async {
    if (_settings.videoMuted == muted) {
      VideoPlaybackPreferences.isMuted = muted;
      return;
    }
    _settings = _settings.copyWith(videoMuted: muted);
    VideoPlaybackPreferences.isMuted = muted;
    await _prefs.setBool(_videoMutedKey, muted);
    notifyListeners();
  }

  /// Sets the playback speed multiplier applied while long-pressing a video
  /// (`1.5`, `2.0`, `2.5`, or `3.0`).
  Future<void> setVideoLongPressSpeed(double speed) async {
    final sanitized = AppSettings.sanitizeVideoLongPressSpeed(speed);
    if (_settings.videoLongPressSpeed == sanitized) return;
    _settings = _settings.copyWith(videoLongPressSpeed: sanitized);
    await _prefs.setDouble(videoLongPressSpeedKey, sanitized);
    notifyListeners();
  }

  /// Toggles displaying a "NEW" badge pill on newly arrived posts in feeds.
  Future<void> setShowNewPostPills(bool enabled) async {
    if (_settings.showNewPostPills == enabled) return;
    _settings = _settings.copyWith(showNewPostPills: enabled);
    await _prefs.setBool(showNewPostPillsKey, enabled);
    notifyListeners();
  }

  /// Toggles the confirmation prompt before removing a post from a pool in
  /// the post viewer.
  Future<void> setConfirmRemoveFromPool(bool enabled) async {
    if (_settings.confirmRemoveFromPool == enabled) return;
    _settings = _settings.copyWith(confirmRemoveFromPool: enabled);
    await _prefs.setBool(_confirmRemoveFromPoolKey, enabled);
    notifyListeners();
  }

  /// Adds or removes [rawTag] from the pinned Quick Edit Tags list shown on
  /// the Edit Post / Edit Tags screen. Returns `true` if the tag is now pinned.
  Future<bool> toggleQuickEditTag(String rawTag) async {
    final normalized = rawTag.trim().toLowerCase();
    if (normalized.isEmpty) return false;
    final next = List<String>.from(_settings.quickEditTags);
    final bool added;
    if (next.contains(normalized)) {
      next.remove(normalized);
      added = false;
    } else {
      next.add(normalized);
      added = true;
    }
    _settings = _settings.copyWith(
      quickEditTags: List<String>.unmodifiable(next),
    );
    await _prefs.setStringList(_quickEditTagsKey, next);
    notifyListeners();
    return added;
  }

  /// Removes [rawTag] from the pinned Quick Edit Tags list if present.
  Future<void> removeQuickEditTag(String rawTag) async {
    final normalized = rawTag.trim().toLowerCase();
    if (!_settings.quickEditTags.contains(normalized)) return;
    final next = _settings.quickEditTags
        .where((t) => t != normalized)
        .toList(growable: false);
    _settings = _settings.copyWith(
      quickEditTags: List<String>.unmodifiable(next),
    );
    await _prefs.setStringList(_quickEditTagsKey, next);
    notifyListeners();
  }

  /// Switches the main search bar between normal e621 tag search and
  /// plain-English semantic search.
  Future<void> setSearchBarMode(SearchBarMode mode) async {
    if (_settings.searchBarMode == mode) return;
    _settings = _settings.copyWith(searchBarMode: mode);
    await _prefs.setString(_searchBarModeKey, mode.name);
    notifyListeners();
  }

  /// Marks whether the first-run invisible gestures guide has been seen.
  Future<void> setHasSeenGesturesGuide(bool seen) async {
    if (_settings.hasSeenGesturesGuide == seen) return;
    _settings = _settings.copyWith(hasSeenGesturesGuide: seen);
    await _prefs.setBool(_hasSeenGesturesGuideKey, seen);
    notifyListeners();
  }

  /// Marks whether the one-time optional search cheatsheet guide has been seen
  /// or dismissed.
  Future<void> setHasSeenSearchCheatsheetGuide(bool seen) async {
    if (_settings.hasSeenSearchCheatsheetGuide == seen) return;
    _settings = _settings.copyWith(hasSeenSearchCheatsheetGuide: seen);
    await _prefs.setBool(_hasSeenSearchCheatsheetGuideKey, seen);
    notifyListeners();
  }

  /// Marks whether the one-time keyboard shortcuts guide has been seen or
  /// dismissed.
  Future<void> setHasSeenKeyboardShortcutsGuide(bool value) async {
    if (_settings.hasSeenKeyboardShortcutsGuide == value) return;
    _settings = _settings.copyWith(hasSeenKeyboardShortcutsGuide: value);
    await _prefs.setBool(keyboardShortcutsGuideSeenKey, value);
    notifyListeners();
  }

  /// Unlocks Supporter perks (custom themes, AMOLED dark, custom app logos)
  /// after a confirmed donation of at least \$1.
  Future<void> unlockSupporter({required String source}) async {
    final cleanSource = source.trim();
    _settings = _settings.copyWith(
      isSupporter: true,
      supporterSource: cleanSource.isEmpty ? 'supporter' : cleanSource,
    );
    await _prefs.setBool(_isSupporterKey, true);
    await _prefs.setString(
      _supporterSourceKey,
      cleanSource.isEmpty ? 'supporter' : cleanSource,
    );
    notifyListeners();
  }

  /// Toggles pure-black AMOLED dark surfaces (free for all users).
  Future<void> setUseAmoledDark(bool enabled) async {
    if (_settings.useAmoledDark == enabled) return;
    _settings = _settings.copyWith(useAmoledDark: enabled);
    await _prefs.setBool(_useAmoledDarkKey, enabled);
    notifyListeners();
  }

  /// Selects a Material 3 Expressive theme palette (free for all users).
  Future<void> setCustomThemePalette(AppThemePalette palette) async {
    if (_settings.customThemePalette == palette) return;
    _settings = _settings.copyWith(customThemePalette: palette);
    await _prefs.setString(_customThemePaletteKey, palette.name);
    notifyListeners();
  }

  /// Selects an app logo variant (free for all users).
  Future<void> setCustomAppIcon(AppIconOption icon) async {
    if (_settings.customAppIcon == icon) return;
    _settings = _settings.copyWith(customAppIcon: icon);
    await _prefs.setString(_customAppIconKey, icon.name);
    notifyListeners();
  }

  /// Shows or hides a navigation drawer section identified by [storageKey].
  ///
  /// Removing an override when it matches the section's default keeps
  /// [AppSettings.drawerVisibilityOverrides] minimal.
  Future<void> setDrawerSectionVisible(String storageKey, bool visible) async {
    final cleanKey = storageKey.trim().toLowerCase();
    if (cleanKey.isEmpty) return;
    final next = Map<String, bool>.from(_settings.drawerVisibilityOverrides);
    final info = AppSectionRegistry.byStorageKey(cleanKey);
    if (info != null && info.defaultVisibleInDrawer == visible) {
      next.remove(cleanKey);
    } else {
      next[cleanKey] = visible;
    }
    final unmodifiable = Map<String, bool>.unmodifiable(next);
    _settings = _settings.copyWith(drawerVisibilityOverrides: unmodifiable);
    if (unmodifiable.isEmpty) {
      await _prefs.remove(drawerVisibilityOverridesKey);
    } else {
      await _prefs.setString(
        drawerVisibilityOverridesKey,
        jsonEncode(unmodifiable),
      );
    }
    notifyListeners();
  }

  /// Saves a custom ordering of hamburger menu sections by `storageKey`.
  Future<void> setDrawerSectionOrder(List<String> orderedKeys) async {
    final sanitized = _parseDrawerSectionOrderList(orderedKeys);
    _settings = _settings.copyWith(drawerSectionOrder: sanitized);
    if (sanitized.isEmpty) {
      await _prefs.remove(drawerSectionOrderKey);
    } else {
      await _prefs.setStringList(drawerSectionOrderKey, sanitized);
    }
    notifyListeners();
  }

  /// Restores all hamburger menu sections to their default visibility & order.
  Future<void> resetDrawerVisibility() async {
    if (_settings.drawerVisibilityOverrides.isEmpty &&
        _settings.drawerSectionOrder.isEmpty) {
      return;
    }
    _settings = _settings.copyWith(
      drawerVisibilityOverrides: const {},
      drawerSectionOrder: const [],
    );
    await _prefs.remove(drawerVisibilityOverridesKey);
    await _prefs.remove(drawerSectionOrderKey);
    notifyListeners();
  }

  /// Shows or hides a customizable [SearchBarButton] in the floating search bar.
  Future<void> setSearchBarButtonVisible(
    SearchBarButton button,
    bool visible,
  ) async {
    final next = Set<String>.from(_settings.hiddenSearchBarButtons);
    if (visible) {
      next.remove(button.storageKey);
    } else {
      next.add(button.storageKey);
    }
    if (next.length == _settings.hiddenSearchBarButtons.length &&
        next.containsAll(_settings.hiddenSearchBarButtons)) {
      return;
    }
    final unmodifiable = Set<String>.unmodifiable(next);
    _settings = _settings.copyWith(hiddenSearchBarButtons: unmodifiable);
    final sorted = unmodifiable.toList()..sort();
    await _prefs.setStringList(hiddenSearchBarButtonsKey, sorted);
    notifyListeners();
  }

  /// Restores customizable search bar buttons to their default visibility.
  Future<void> resetSearchBarButtons() async {
    const defaults = AppSettings.defaultHiddenSearchBarButtons;
    if (_settings.hiddenSearchBarButtons.length == defaults.length &&
        _settings.hiddenSearchBarButtons.containsAll(defaults)) {
      await _prefs.remove(hiddenSearchBarButtonsKey);
      return;
    }
    _settings = _settings.copyWith(hiddenSearchBarButtons: defaults);
    await _prefs.remove(hiddenSearchBarButtonsKey);
    notifyListeners();
  }

  /// Sets an explicit column count (`1..6`), or `null` for Auto.
  Future<void> setGridColumns(int? columns) async {
    final sanitized = (columns != null && columns >= 1 && columns <= 6)
        ? columns
        : null;
    if (_settings.gridColumns == sanitized) return;
    if (sanitized == null) {
      await _prefs.remove(_gridColumnsKey);
    } else {
      await _prefs.setInt(_gridColumnsKey, sanitized);
    }
    _settings = _settings.copyWith(
      gridColumns: sanitized,
      clearGridColumns: sanitized == null,
    );
    notifyListeners();
  }

  /// Sets the app's light/dark/system theme preference.
  Future<void> setThemeMode(AppThemeMode mode) async {
    if (_settings.themeMode == mode) return;
    await _prefs.setString(_themeModeKey, mode.name);
    _settings = _settings.copyWith(themeMode: mode);
    notifyListeners();
  }

  /// Enables or disables OS dynamic color theming.
  Future<void> setUseDynamicColor(bool enabled) async {
    if (_settings.useDynamicColor == enabled) return;
    await _prefs.setBool(_dynamicColorKey, enabled);
    _settings = _settings.copyWith(useDynamicColor: enabled);
    notifyListeners();
  }

  /// Sets the resolution tier used for thumbnails in the main post grid on Wi-Fi.
  Future<void> setGridResolution(ImageResolution resolution) async {
    if (_settings.gridResolution == resolution) return;
    await _prefs.setString(_gridResolutionKey, resolution.name);
    _settings = _settings.copyWith(gridResolution: resolution);
    notifyListeners();
  }

  /// Sets the resolution tier used when opening a post in the viewer on Wi-Fi.
  Future<void> setViewerResolution(ImageResolution resolution) async {
    if (_settings.viewerResolution == resolution) return;
    await _prefs.setString(_viewerResolutionKey, resolution.name);
    _settings = _settings.copyWith(viewerResolution: resolution);
    notifyListeners();
  }

  /// Sets the resolution tier used for grid thumbnails while on mobile data.
  Future<void> setMobileGridResolution(ImageResolution resolution) async {
    if (_settings.mobileGridResolution == resolution) return;
    await _prefs.setString(_mobileGridResolutionKey, resolution.name);
    _settings = _settings.copyWith(mobileGridResolution: resolution);
    notifyListeners();
  }

  /// Sets the resolution tier used in the post viewer while on mobile data.
  Future<void> setMobileViewerResolution(ImageResolution resolution) async {
    if (_settings.mobileViewerResolution == resolution) return;
    await _prefs.setString(_mobileViewerResolutionKey, resolution.name);
    _settings = _settings.copyWith(mobileViewerResolution: resolution);
    notifyListeners();
  }

  /// Enables or disables full-page & next-3-pages preloading on Wi-Fi.
  Future<void> setPreloadImagesOnWifi(bool enabled) async {
    if (_settings.preloadImagesOnWifi == enabled) return;
    await _prefs.setBool(_preloadWifiKey, enabled);
    _settings = _settings.copyWith(preloadImagesOnWifi: enabled);
    notifyListeners();
  }

  /// Enables or disables full-page & next-3-pages preloading on mobile data.
  Future<void> setPreloadImagesOnMobileData(bool enabled) async {
    if (_settings.preloadImagesOnMobileData == enabled) return;
    await _prefs.setBool(_preloadMobileKey, enabled);
    _settings = _settings.copyWith(preloadImagesOnMobileData: enabled);
    notifyListeners();
  }

  /// Enables or disables preloading post-viewer resolution images on Wi-Fi.
  Future<void> setPreloadViewerResolutionOnWifi(bool enabled) async {
    if (_settings.preloadViewerResolutionOnWifi == enabled) return;
    await _prefs.setBool(_preloadViewerWifiKey, enabled);
    _settings = _settings.copyWith(preloadViewerResolutionOnWifi: enabled);
    notifyListeners();
  }

  /// Enables or disables preloading post-viewer resolution images on mobile data.
  Future<void> setPreloadViewerResolutionOnMobileData(bool enabled) async {
    if (_settings.preloadViewerResolutionOnMobileData == enabled) return;
    await _prefs.setBool(_preloadViewerMobileKey, enabled);
    _settings = _settings.copyWith(
      preloadViewerResolutionOnMobileData: enabled,
    );
    notifyListeners();
  }

  /// Sets whether nightly tag database sync requires an unmetered Wi-Fi network.
  Future<void> setTagDbWifiOnly(bool wifiOnly) async {
    if (_settings.tagDbWifiOnly == wifiOnly) return;
    await _prefs.setBool(tagDbWifiOnlyKey, wifiOnly);
    _settings = _settings.copyWith(tagDbWifiOnly: wifiOnly);
    notifyListeners();
  }

  /// Sets how many posts are fetched per page (`1..320`, clamped to API limit).
  Future<void> setPostsPerPage(int count) async {
    final sanitized = count.clamp(
      AppSettings.minPostsPerPage,
      AppSettings.maxPostsPerPage,
    );
    if (_settings.postsPerPage == sanitized) return;
    await _prefs.setInt(_postsPerPageKey, sanitized);
    _settings = _settings.copyWith(postsPerPage: sanitized);
    notifyListeners();
  }

  /// Sets whether followed tags sync with the e621 server or stay local.
  Future<void> setFollowedTagsSyncMode(FollowedTagsSyncMode mode) async {
    if (_settings.followedTagsSyncMode == mode) return;
    await _prefs.setString(followedTagsSyncModeKey, mode.name);
    _settings = _settings.copyWith(followedTagsSyncMode: mode);
    notifyListeners();
  }

  /// Sets background sync interval in minutes (`>= 15`), or `null` to disable.
  Future<void> setFollowedTagsSyncIntervalMinutes(int? minutes) async {
    final int? sanitized = (minutes == null || minutes <= 0)
        ? null
        : minutes.clamp(
            AppSettings.minFollowedTagsSyncIntervalMinutes,
            AppSettings.maxFollowedTagsSyncIntervalMinutes,
          );
    if (_settings.followedTagsSyncIntervalMinutes == sanitized) return;
    if (sanitized == null) {
      await _prefs.remove(followedTagsSyncIntervalKey);
      _settings = _settings.copyWith(clearFollowedTagsSyncInterval: true);
    } else {
      await _prefs.setInt(followedTagsSyncIntervalKey, sanitized);
      _settings = _settings.copyWith(
        followedTagsSyncIntervalMinutes: sanitized,
      );
    }
    notifyListeners();
  }

  /// Sets the maximum disk image cache size in megabytes (`32 MB` – `50 GB`).
  Future<void> setImageCacheMaxSizeMb(int megabytes) async {
    final sanitized = megabytes.clamp(
      AppSettings.minImageCacheMaxSizeMb,
      AppSettings.maxImageCacheMaxSizeMb,
    );
    if (_settings.imageCacheMaxSizeMb == sanitized) return;
    await _prefs.setInt(imageCacheMaxSizeMbKey, sanitized);
    _settings = _settings.copyWith(imageCacheMaxSizeMb: sanitized);
    notifyListeners();
  }

  /// Enables or disables automatically upvoting a post when favoriting it.
  Future<void> setUpvoteOnFavorite(bool enabled) async {
    if (_settings.upvoteOnFavorite == enabled) return;
    await _prefs.setBool(_upvoteOnFavoriteKey, enabled);
    _settings = _settings.copyWith(upvoteOnFavorite: enabled);
    notifyListeners();
  }

  /// Enables or disables automatically downloading a post when favoriting it.
  Future<void> setDownloadOnFavorite(bool enabled) async {
    if (_settings.downloadOnFavorite == enabled) return;
    await _prefs.setBool(downloadOnFavoriteKey, enabled);
    _settings = _settings.copyWith(downloadOnFavorite: enabled);
    notifyListeners();
  }

  /// Sets the action triggered by double-tapping a post in grids or the viewer.
  Future<void> setDoubleTapAction(DoubleTapAction action) async {
    if (_settings.doubleTapAction == action) return;
    await _prefs.setString(_doubleTapActionKey, action.name);
    _settings = _settings.copyWith(doubleTapAction: action);
    notifyListeners();
  }

  /// Sets a custom backup directory path/SAF URI, or `null` to restore default.
  Future<void> setBackupDirectory(String? directory, {String? label}) async {
    final cleanDir = _nonEmptyString(directory);
    final cleanLabel = cleanDir == null ? null : _nonEmptyString(label);
    if (_settings.backupDirectory == cleanDir &&
        _settings.backupDirectoryLabel == cleanLabel) {
      return;
    }
    if (cleanDir == null) {
      await _prefs.remove(_backupDirectoryKey);
      await _prefs.remove(_backupDirectoryLabelKey);
      _settings = _settings.copyWith(
        clearBackupDirectory: true,
        clearBackupDirectoryLabel: true,
      );
    } else {
      await _prefs.setString(_backupDirectoryKey, cleanDir);
      if (cleanLabel != null) {
        await _prefs.setString(_backupDirectoryLabelKey, cleanLabel);
      } else {
        await _prefs.remove(_backupDirectoryLabelKey);
      }
      _settings = _settings.copyWith(
        backupDirectory: cleanDir,
        backupDirectoryLabel: cleanLabel,
        clearBackupDirectoryLabel: cleanLabel == null,
      );
    }
    notifyListeners();
  }

  /// Sets whether API keys should be written into `e305_backup.json`.
  Future<void> setIncludeApiKeysInBackup(bool enabled) async {
    if (_settings.includeApiKeysInBackup == enabled) return;
    await _prefs.setBool(_includeApiKeysInBackupKey, enabled);
    _settings = _settings.copyWith(includeApiKeysInBackup: enabled);
    notifyListeners();
  }

  /// Sets a custom download directory path/SAF URI, or `null` for default.
  Future<void> setDownloadDirectory(String? directory, {String? label}) async {
    final cleanDir = _nonEmptyString(directory);
    final cleanLabel = cleanDir == null ? null : _nonEmptyString(label);
    if (_settings.downloadDirectory == cleanDir &&
        _settings.downloadDirectoryLabel == cleanLabel) {
      return;
    }
    if (cleanDir == null) {
      await _prefs.remove(_downloadDirectoryKey);
      await _prefs.remove(_downloadDirectoryLabelKey);
      _settings = _settings.copyWith(
        clearDownloadDirectory: true,
        clearDownloadDirectoryLabel: true,
      );
    } else {
      await _prefs.setString(_downloadDirectoryKey, cleanDir);
      if (cleanLabel != null) {
        await _prefs.setString(_downloadDirectoryLabelKey, cleanLabel);
      } else {
        await _prefs.remove(_downloadDirectoryLabelKey);
      }
      _settings = _settings.copyWith(
        downloadDirectory: cleanDir,
        downloadDirectoryLabel: cleanLabel,
        clearDownloadDirectoryLabel: cleanLabel == null,
      );
    }
    notifyListeners();
  }

  /// Sets the filename template used for downloaded images and videos.
  Future<void> setDownloadFilenameTemplate(String template) async {
    final trimmed = template.trim();
    final effective = trimmed.isEmpty
        ? defaultDownloadFilenameTemplate
        : trimmed;
    if (_settings.downloadFilenameTemplate == effective) return;
    await _prefs.setString(_downloadFilenameTemplateKey, effective);
    _settings = _settings.copyWith(downloadFilenameTemplate: effective);
    notifyListeners();
  }

  /// Persists whether the user has acknowledged the one-time e621 uploading
  /// guidelines warning.
  Future<void> setHasAcknowledgedUploadGuidelines(bool acknowledged) async {
    if (_settings.hasAcknowledgedUploadGuidelines == acknowledged) return;
    await _prefs.setBool(_hasAcknowledgedUploadGuidelinesKey, acknowledged);
    _settings = _settings.copyWith(
      hasAcknowledgedUploadGuidelines: acknowledged,
    );
    notifyListeners();
  }

  /// Enables or disables AI auto-tagging features globally (off by default).
  Future<void> setAiTaggingEnabled(bool enabled) async {
    if (_settings.aiTaggingEnabled == enabled) return;
    await _prefs.setBool(_aiTaggingEnabledKey, enabled);
    _settings = _settings.copyWith(aiTaggingEnabled: enabled);
    notifyListeners();
  }

  /// Persists whether the user has read and dismissed the timed AI tagging
  /// review warning so it is never shown again.
  Future<void> setHasAcknowledgedAiTaggingWarning(bool acknowledged) async {
    if (_settings.hasAcknowledgedAiTaggingWarning == acknowledged) return;
    await _prefs.setBool(_hasAcknowledgedAiTaggingWarningKey, acknowledged);
    _settings = _settings.copyWith(
      hasAcknowledgedAiTaggingWarning: acknowledged,
    );
    notifyListeners();
  }

  /// Sets the active AI auto-tagging provider.
  Future<void> setAiTaggerProvider(AiTaggerProvider provider) async {
    if (_settings.aiTaggerProvider == provider) return;
    await _prefs.setString(_aiTaggerProviderKey, provider.name);
    _settings = _settings.copyWith(aiTaggerProvider: provider);
    notifyListeners();
  }

  /// Sets the selected HuggingFace ONNX tagger preset ID (or `'custom'`).
  Future<void> setAiHuggingFacePresetId(String presetId) async {
    final clean =
        _nonEmptyString(presetId) ?? HuggingFaceTaggerPreset.defaultPresetId;
    if (_settings.aiHuggingFacePresetId == clean) return;
    await _prefs.setString(_aiHfPresetIdKey, clean);
    _settings = _settings.copyWith(aiHuggingFacePresetId: clean);
    notifyListeners();
  }

  /// Sets custom HuggingFace repository & optional file/preprocessing overrides.
  Future<void> setAiCustomHuggingFaceConfig({
    String? repo,
    String? modelFile,
    String? tagsFile,
    HuggingFacePreprocessMode? preprocessMode,
    String? token,
    bool updateToken = false,
  }) async {
    final cleanRepo = _nonEmptyString(repo);
    final cleanModel = _nonEmptyString(modelFile);
    final cleanTags = _nonEmptyString(tagsFile);
    final nextMode = preprocessMode ?? _settings.aiCustomHuggingFacePreprocess;
    final nextToken = updateToken
        ? _nonEmptyString(token)
        : _settings.aiHuggingFaceToken;

    if (_settings.aiCustomHuggingFaceRepo == cleanRepo &&
        _settings.aiCustomHuggingFaceModelFile == cleanModel &&
        _settings.aiCustomHuggingFaceTagsFile == cleanTags &&
        _settings.aiCustomHuggingFacePreprocess == nextMode &&
        _settings.aiHuggingFaceToken == nextToken) {
      return;
    }

    await Future.wait<Object?>([
      _setOrRemoveString(_aiCustomHfRepoKey, cleanRepo),
      _setOrRemoveString(_aiCustomHfModelFileKey, cleanModel),
      _setOrRemoveString(_aiCustomHfTagsFileKey, cleanTags),
      _prefs.setString(_aiCustomHfPreprocessKey, nextMode.name),
      if (updateToken)
        _setOrDeleteSecret(_hfTokenSecretKey, _aiHfTokenKey, nextToken),
    ]);

    _settings = _settings.copyWith(
      aiCustomHuggingFaceRepo: cleanRepo,
      clearAiCustomHuggingFaceRepo: cleanRepo == null,
      aiCustomHuggingFaceModelFile: cleanModel,
      clearAiCustomHuggingFaceModelFile: cleanModel == null,
      aiCustomHuggingFaceTagsFile: cleanTags,
      clearAiCustomHuggingFaceTagsFile: cleanTags == null,
      aiCustomHuggingFacePreprocess: nextMode,
      aiHuggingFaceToken: nextToken,
      clearAiHuggingFaceToken: nextToken == null,
    );
    notifyListeners();
  }

  /// Sets minimum probability threshold (`0.10..0.90`) for ONNX taggers.
  Future<void> setAiConfidenceThreshold(double threshold) async {
    final sanitized = threshold.clamp(
      AppSettings.minAiConfidenceThreshold,
      AppSettings.maxAiConfidenceThreshold,
    );
    if (_settings.aiConfidenceThreshold == sanitized) return;
    await _prefs.setDouble(_aiConfidenceThresholdKey, sanitized);
    _settings = _settings.copyWith(aiConfidenceThreshold: sanitized);
    notifyListeners();
  }

  /// Sets maximum number of AI tag suggestions per image (`5..100`).
  Future<void> setAiMaxSuggestedTags(int maxTags) async {
    final sanitized = maxTags.clamp(
      AppSettings.minAiMaxSuggestedTags,
      AppSettings.maxAiMaxSuggestedTags,
    );
    if (_settings.aiMaxSuggestedTags == sanitized) return;
    await _prefs.setInt(_aiMaxSuggestedTagsKey, sanitized);
    _settings = _settings.copyWith(aiMaxSuggestedTags: sanitized);
    notifyListeners();
  }

  /// Sets whether AI suggestions are restricted to tags verified in the local SQLite DB.
  Future<void> setAiOnlyDatabaseVerifiedTags(bool verifiedOnly) async {
    if (_settings.aiOnlyDatabaseVerifiedTags == verifiedOnly) return;
    await _prefs.setBool(_aiOnlyDbVerifiedKey, verifiedOnly);
    _settings = _settings.copyWith(aiOnlyDatabaseVerifiedTags: verifiedOnly);
    notifyListeners();
  }

  /// Saves Google Gemini Cloud API key and model name.
  Future<void> setGeminiCloudConfig({String? apiKey, String? model}) async {
    final cleanKey = _nonEmptyString(apiKey);
    final cleanModel = _nonEmptyString(model) ?? AppSettings.defaultGeminiModel;
    if (_settings.geminiApiKey == cleanKey &&
        _settings.geminiModel == cleanModel) {
      return;
    }
    await Future.wait<Object?>([
      _setOrDeleteSecret(_geminiApiKeySecretKey, _geminiApiKeyKey, cleanKey),
      _prefs.setString(_geminiModelKey, cleanModel),
    ]);
    _settings = _settings.copyWith(
      geminiApiKey: cleanKey,
      clearGeminiApiKey: cleanKey == null,
      geminiModel: cleanModel,
    );
    notifyListeners();
  }

  /// Saves Anthropic Claude API key and model name.
  Future<void> setClaudeConfig({String? apiKey, String? model}) async {
    final cleanKey = _nonEmptyString(apiKey);
    final cleanModel = _nonEmptyString(model) ?? AppSettings.defaultClaudeModel;
    if (_settings.claudeApiKey == cleanKey &&
        _settings.claudeModel == cleanModel) {
      return;
    }
    await Future.wait<Object?>([
      _setOrDeleteSecret(_claudeApiKeySecretKey, _claudeApiKeyKey, cleanKey),
      _prefs.setString(_claudeModelKey, cleanModel),
    ]);
    _settings = _settings.copyWith(
      claudeApiKey: cleanKey,
      clearClaudeApiKey: cleanKey == null,
      claudeModel: cleanModel,
    );
    notifyListeners();
  }

  /// Saves OpenAI (or compatible endpoint) API key, model name, and base URL.
  Future<void> setOpenAiConfig({
    String? apiKey,
    String? model,
    String? baseUrl,
  }) async {
    final cleanKey = _nonEmptyString(apiKey);
    final cleanModel = _nonEmptyString(model) ?? AppSettings.defaultOpenAiModel;
    final rawUrl = _nonEmptyString(baseUrl);
    final cleanUrl = rawUrl == null
        ? AppSettings.defaultOpenAiBaseUrl
        : _validateOpenAiBaseUrl(rawUrl);
    if (_settings.openaiApiKey == cleanKey &&
        _settings.openaiModel == cleanModel &&
        _settings.openaiBaseUrl == cleanUrl) {
      return;
    }
    await Future.wait<Object?>([
      _setOrDeleteSecret(_openaiApiKeySecretKey, _openaiApiKeyKey, cleanKey),
      _prefs.setString(_openaiModelKey, cleanModel),
      _prefs.setString(_openaiBaseUrlKey, cleanUrl),
    ]);
    _settings = _settings.copyWith(
      openaiApiKey: cleanKey,
      clearOpenAiApiKey: cleanKey == null,
      openaiModel: cleanModel,
      openaiBaseUrl: cleanUrl,
    );
    notifyListeners();
  }

  /// Restores all persisted settings from a backup JSON map.
  ///
  /// Local device directory paths (`backupDirectory` and `downloadDirectory`)
  /// are never overwritten from untrusted backup payloads.
  Future<void> restoreFromJson(
    Map<String, dynamic> json, {
    bool preserveBackupDirectory = true,
  }) async {
    final currentBackupDir = _settings.backupDirectory;
    final currentBackupLabel = _settings.backupDirectoryLabel;
    final currentDownloadDir = _settings.downloadDirectory;
    final currentDownloadLabel = _settings.downloadDirectoryLabel;

    final rawCols = (json['gridColumns'] as num?)?.toInt();
    final cols = (rawCols != null && rawCols >= 1 && rawCols <= 6)
        ? rawCols
        : null;
    final themeMode = _parseThemeMode(json['themeMode'] as String?);
    final legacySquareGridTiles = json['squareGridTiles'] is bool
        ? json['squareGridTiles'] as bool
        : false;
    final postGridViewMode = _parsePostGridViewMode(
      json['postGridViewMode'] as String?,
      legacySquareGridTiles: legacySquareGridTiles,
    );
    final dimViewedPosts = json['dimViewedPosts'] is bool
        ? json['dimViewedPosts'] as bool
        : false;
    final hideViewedPosts = json['hideViewedPosts'] is bool
        ? json['hideViewedPosts'] as bool
        : false;
    final markViewedFromGrid = json['markViewedFromGrid'] is bool
        ? json['markViewedFromGrid'] as bool
        : false;
    final markViewedOnOpen = json['markViewedOnOpen'] is bool
        ? json['markViewedOnOpen'] as bool
        : true;
    final animateGridVideos = json['animateGridVideos'] is bool
        ? json['animateGridVideos'] as bool
        : false;
    final lowDataWifiGrid = json['lowDataWifiGrid'] is bool
        ? json['lowDataWifiGrid'] as bool
        : false;
    final lowDataMobileGrid = json['lowDataMobileGrid'] is bool
        ? json['lowDataMobileGrid'] as bool
        : false;
    final preferMarkdownInput = json['preferMarkdownInput'] is bool
        ? json['preferMarkdownInput'] as bool
        : false;
    final lastDismissedNewsId = json['lastDismissedNewsId'] is int
        ? json['lastDismissedNewsId'] as int
        : (json['lastDismissedNewsId'] is num
              ? (json['lastDismissedNewsId'] as num).toInt()
              : null);
    final useDynamicColor = json['useDynamicColor'] is bool
        ? json['useDynamicColor'] as bool
        : true;
    final gridResolution = _parseResolution(
      json['gridResolution'] as String?,
      fallback: ImageResolution.preview,
    );
    final viewerResolution = _parseResolution(
      json['viewerResolution'] as String?,
      fallback: ImageResolution.sample,
    );
    final mobileGridResolution = _parseResolution(
      json['mobileGridResolution'] as String?,
      fallback: ImageResolution.preview,
    );
    final mobileViewerResolution = _parseResolution(
      json['mobileViewerResolution'] as String?,
      fallback: ImageResolution.sample,
    );
    final preloadWifi = json['preloadImagesOnWifi'] is bool
        ? json['preloadImagesOnWifi'] as bool
        : true;
    final preloadMobile = json['preloadImagesOnMobileData'] is bool
        ? json['preloadImagesOnMobileData'] as bool
        : false;
    final preloadViewerWifi = json['preloadViewerResolutionOnWifi'] is bool
        ? json['preloadViewerResolutionOnWifi'] as bool
        : false;
    final preloadViewerMobile =
        json['preloadViewerResolutionOnMobileData'] is bool
        ? json['preloadViewerResolutionOnMobileData'] as bool
        : false;
    final tagDbWifiOnly = json['tagDbWifiOnly'] is bool
        ? json['tagDbWifiOnly'] as bool
        : true;
    final rawPosts =
        (json['postsPerPage'] as num?)?.toInt() ??
        AppSettings.defaultPostsPerPage;
    final postsPerPage = rawPosts.clamp(
      AppSettings.minPostsPerPage,
      AppSettings.maxPostsPerPage,
    );
    final syncMode = _parseFollowedTagsSyncMode(
      json['followedTagsSyncMode'] as String?,
    );
    final rawInterval = (json['followedTagsSyncIntervalMinutes'] as num?)
        ?.toInt();
    final syncInterval = (rawInterval != null && rawInterval > 0)
        ? rawInterval.clamp(
            AppSettings.minFollowedTagsSyncIntervalMinutes,
            AppSettings.maxFollowedTagsSyncIntervalMinutes,
          )
        : null;
    final rawCacheMb =
        (json['imageCacheMaxSizeMb'] as num?)?.toInt() ??
        AppSettings.defaultImageCacheMaxSizeMb;
    final cacheMb = rawCacheMb.clamp(
      AppSettings.minImageCacheMaxSizeMb,
      AppSettings.maxImageCacheMaxSizeMb,
    );
    final upvoteOnFavorite = json['upvoteOnFavorite'] is bool
        ? json['upvoteOnFavorite'] as bool
        : false;
    final downloadOnFavorite = json['downloadOnFavorite'] is bool
        ? json['downloadOnFavorite'] as bool
        : false;
    final doubleTapAction = _parseDoubleTapAction(
      json['doubleTapAction'] as String?,
    );
    final includeApiKeysInBackup = json['includeApiKeysInBackup'] is bool
        ? json['includeApiKeysInBackup'] as bool
        : false;

    // Never overwrite local device directory selections with untrusted paths
    // from backup JSON; directories are device-specific and security-sensitive.
    final restoredBackupDir = currentBackupDir;
    final restoredBackupLabel = restoredBackupDir == null
        ? null
        : currentBackupLabel;

    final restoredDownloadDir = currentDownloadDir;
    final restoredDownloadLabel = restoredDownloadDir == null
        ? null
        : currentDownloadLabel;
    final rawTemplate = (json['downloadFilenameTemplate'] as String?)?.trim();
    final template = (rawTemplate != null && rawTemplate.isNotEmpty)
        ? rawTemplate
        : defaultDownloadFilenameTemplate;
    final hasAcknowledgedUploadGuidelines =
        json['hasAcknowledgedUploadGuidelines'] is bool
        ? json['hasAcknowledgedUploadGuidelines'] as bool
        : false;
    final aiTaggingEnabled = json['aiTaggingEnabled'] is bool
        ? json['aiTaggingEnabled'] as bool
        : false;
    final hasAcknowledgedAiTaggingWarning =
        json['hasAcknowledgedAiTaggingWarning'] is bool
        ? json['hasAcknowledgedAiTaggingWarning'] as bool
        : false;
    final aiTaggerProvider = _parseAiTaggerProvider(
      json['aiTaggerProvider'] as String?,
    );
    final aiHuggingFacePresetId =
        _nonEmptyString(json['aiHuggingFacePresetId'] as String?) ??
        HuggingFaceTaggerPreset.defaultPresetId;
    final aiCustomHuggingFaceRepo = _nonEmptyString(
      json['aiCustomHuggingFaceRepo'] as String?,
    );
    final aiCustomHuggingFaceModelFile = _nonEmptyString(
      json['aiCustomHuggingFaceModelFile'] as String?,
    );
    final aiCustomHuggingFaceTagsFile = _nonEmptyString(
      json['aiCustomHuggingFaceTagsFile'] as String?,
    );
    final aiCustomHuggingFacePreprocess = _parseHfPreprocessMode(
      json['aiCustomHuggingFacePreprocess'] as String?,
    );
    final aiHuggingFaceToken = _nonEmptyString(
      json['aiHuggingFaceToken'] as String?,
    );
    final aiConfidenceThreshold =
        ((json['aiConfidenceThreshold'] as num?)?.toDouble() ??
                AppSettings.defaultAiConfidenceThreshold)
            .clamp(
              AppSettings.minAiConfidenceThreshold,
              AppSettings.maxAiConfidenceThreshold,
            );
    final aiMaxSuggestedTags =
        ((json['aiMaxSuggestedTags'] as num?)?.toInt() ??
                AppSettings.defaultAiMaxSuggestedTags)
            .clamp(
              AppSettings.minAiMaxSuggestedTags,
              AppSettings.maxAiMaxSuggestedTags,
            );
    final aiOnlyDatabaseVerifiedTags =
        json['aiOnlyDatabaseVerifiedTags'] is bool
        ? json['aiOnlyDatabaseVerifiedTags'] as bool
        : true;
    final geminiApiKey = _nonEmptyString(json['geminiApiKey'] as String?);
    final geminiModel =
        _nonEmptyString(json['geminiModel'] as String?) ??
        AppSettings.defaultGeminiModel;
    final claudeApiKey = _nonEmptyString(json['claudeApiKey'] as String?);
    final claudeModel =
        _nonEmptyString(json['claudeModel'] as String?) ??
        AppSettings.defaultClaudeModel;
    final openaiApiKey = _nonEmptyString(json['openaiApiKey'] as String?);
    final openaiModel =
        _nonEmptyString(json['openaiModel'] as String?) ??
        AppSettings.defaultOpenAiModel;
    final openaiBaseUrl = _sanitizeOpenAiBaseUrlOrDefault(
      _nonEmptyString(json['openaiBaseUrl'] as String?),
    );
    final currentOpenAiUri = Uri.tryParse(_settings.openaiBaseUrl);
    final nextOpenAiUri = Uri.tryParse(openaiBaseUrl);
    final openAiOriginChanged =
        currentOpenAiUri == null ||
        nextOpenAiUri == null ||
        !NetworkSecurity.isSameOrigin(currentOpenAiUri, nextOpenAiUri);
    final effectiveOpenAiApiKey =
        openaiApiKey ?? (openAiOriginChanged ? null : _settings.openaiApiKey);

    final drawerVisibilityOverrides = _parseDrawerVisibilityOverridesMap(
      json['drawerVisibilityOverrides'],
    );
    final drawerSectionOrder = _parseDrawerSectionOrderList(
      json['drawerSectionOrder'],
    );
    final hiddenSearchBarButtons = _parseHiddenSearchBarButtons(
      json['hiddenSearchBarButtons'],
    );
    final leftHandedMode = json['leftHandedMode'] is bool
        ? json['leftHandedMode'] as bool
        : false;
    final desktopRailExpanded = json['desktopRailExpanded'] is bool
        ? json['desktopRailExpanded'] as bool
        : false;
    final autoRotateWidescreenVideos =
        json['autoRotateWidescreenVideos'] is bool
        ? json['autoRotateWidescreenVideos'] as bool
        : false;
    final autoRotateWidescreenImages =
        json['autoRotateWidescreenImages'] is bool
        ? json['autoRotateWidescreenImages'] as bool
        : false;
    final videoMuted = json['videoMuted'] is bool
        ? json['videoMuted'] as bool
        : true;
    final videoLongPressSpeed = AppSettings.sanitizeVideoLongPressSpeed(
      (json['videoLongPressSpeed'] as num?)?.toDouble(),
    );
    final showNewPostPills = json['showNewPostPills'] is bool
        ? json['showNewPostPills'] as bool
        : true;
    final confirmRemoveFromPool = json['confirmRemoveFromPool'] is bool
        ? json['confirmRemoveFromPool'] as bool
        : true;
    final quickEditTags = List<String>.unmodifiable(
      (json['quickEditTags'] is List
          ? (json['quickEditTags'] as List)
                .whereType<String>()
                .map((t) => t.trim().toLowerCase())
                .where((t) => t.isNotEmpty)
                .toSet()
                .toList(growable: false)
          : const <String>[]),
    );
    final searchBarMode = _parseSearchBarMode(json['searchBarMode'] as String?);
    final hasSeenGesturesGuide = json['hasSeenGesturesGuide'] is bool
        ? json['hasSeenGesturesGuide'] as bool
        : false;
    final hasSeenSearchCheatsheetGuide =
        json['hasSeenSearchCheatsheetGuide'] is bool
        ? json['hasSeenSearchCheatsheetGuide'] as bool
        : false;
    final hasSeenKeyboardShortcutsGuide =
        json['hasSeenKeyboardShortcutsGuide'] is bool
        ? json['hasSeenKeyboardShortcutsGuide'] as bool
        : false;
    final isSupporter = json['isSupporter'] is bool
        ? json['isSupporter'] as bool
        : _settings.isSupporter;
    final supporterSource = _nonEmptyString(json['supporterSource'] as String?);
    final effectiveSupporterSource = isSupporter
        ? (supporterSource ?? _settings.supporterSource)
        : null;
    final useAmoledDark = json['useAmoledDark'] is bool
        ? json['useAmoledDark'] as bool
        : false;
    final customThemePalette = AppThemePalettes.parseId(
      json['customThemePalette'] as String?,
    );
    final customAppIcon = AppIconOptions.parseId(
      json['customAppIcon'] as String?,
    );

    await Future.wait<Object?>([
      if (cols == null)
        _prefs.remove(_gridColumnsKey)
      else
        _prefs.setInt(_gridColumnsKey, cols),
      _prefs.setString(_themeModeKey, themeMode.name),
      _prefs.setString(postGridViewModeKey, postGridViewMode.name),
      _prefs.setBool(
        _squareGridTilesKey,
        postGridViewMode == PostGridViewMode.squarePaged,
      ),
      _prefs.setBool(_dimViewedPostsKey, dimViewedPosts),
      _prefs.setBool(_hideViewedPostsKey, hideViewedPosts),
      _prefs.setBool(_markViewedFromGridKey, markViewedFromGrid),
      _prefs.setBool(_markViewedOnOpenKey, markViewedOnOpen),
      _prefs.setBool(_animateGridVideosKey, animateGridVideos),
      _prefs.setBool(_lowDataWifiGridKey, lowDataWifiGrid),
      _prefs.setBool(_lowDataMobileGridKey, lowDataMobileGrid),
      _prefs.setBool(_preferMarkdownInputKey, preferMarkdownInput),
      if (lastDismissedNewsId == null)
        _prefs.remove(_lastDismissedNewsIdKey)
      else
        _prefs.setInt(_lastDismissedNewsIdKey, lastDismissedNewsId),
      _prefs.setBool(_dynamicColorKey, useDynamicColor),
      _prefs.setString(_gridResolutionKey, gridResolution.name),
      _prefs.setString(_viewerResolutionKey, viewerResolution.name),
      _prefs.setString(_mobileGridResolutionKey, mobileGridResolution.name),
      _prefs.setString(_mobileViewerResolutionKey, mobileViewerResolution.name),
      _prefs.setBool(_preloadWifiKey, preloadWifi),
      _prefs.setBool(_preloadMobileKey, preloadMobile),
      _prefs.setBool(_preloadViewerWifiKey, preloadViewerWifi),
      _prefs.setBool(_preloadViewerMobileKey, preloadViewerMobile),
      _prefs.setBool(tagDbWifiOnlyKey, tagDbWifiOnly),
      _prefs.setInt(_postsPerPageKey, postsPerPage),
      _prefs.setString(followedTagsSyncModeKey, syncMode.name),
      if (syncInterval == null)
        _prefs.remove(followedTagsSyncIntervalKey)
      else
        _prefs.setInt(followedTagsSyncIntervalKey, syncInterval),
      _prefs.setInt(imageCacheMaxSizeMbKey, cacheMb),
      _prefs.setBool(_upvoteOnFavoriteKey, upvoteOnFavorite),
      _prefs.setBool(downloadOnFavoriteKey, downloadOnFavorite),
      _prefs.setString(_doubleTapActionKey, doubleTapAction.name),
      _prefs.setBool(_includeApiKeysInBackupKey, includeApiKeysInBackup),
      _setOrRemoveString(_backupDirectoryKey, restoredBackupDir),
      _setOrRemoveString(
        _backupDirectoryLabelKey,
        restoredBackupDir == null ? null : restoredBackupLabel,
      ),
      _setOrRemoveString(_downloadDirectoryKey, restoredDownloadDir),
      _setOrRemoveString(
        _downloadDirectoryLabelKey,
        restoredDownloadDir == null ? null : restoredDownloadLabel,
      ),
      _prefs.setString(_downloadFilenameTemplateKey, template),
      _prefs.setBool(
        _hasAcknowledgedUploadGuidelinesKey,
        hasAcknowledgedUploadGuidelines,
      ),
      _prefs.setBool(_aiTaggingEnabledKey, aiTaggingEnabled),
      _prefs.setBool(
        _hasAcknowledgedAiTaggingWarningKey,
        hasAcknowledgedAiTaggingWarning,
      ),
      _prefs.setString(_aiTaggerProviderKey, aiTaggerProvider.name),
      _prefs.setString(_aiHfPresetIdKey, aiHuggingFacePresetId),
      _setOrRemoveString(_aiCustomHfRepoKey, aiCustomHuggingFaceRepo),
      _setOrRemoveString(_aiCustomHfModelFileKey, aiCustomHuggingFaceModelFile),
      _setOrRemoveString(_aiCustomHfTagsFileKey, aiCustomHuggingFaceTagsFile),
      _prefs.setString(
        _aiCustomHfPreprocessKey,
        aiCustomHuggingFacePreprocess.name,
      ),
      if (aiHuggingFaceToken != null)
        _setOrDeleteSecret(_hfTokenSecretKey, _aiHfTokenKey, aiHuggingFaceToken)
      else if (_settings.aiHuggingFaceToken != null)
        _prefs.remove(_aiHfTokenKey),
      _prefs.setDouble(_aiConfidenceThresholdKey, aiConfidenceThreshold),
      _prefs.setInt(_aiMaxSuggestedTagsKey, aiMaxSuggestedTags),
      _prefs.setBool(_aiOnlyDbVerifiedKey, aiOnlyDatabaseVerifiedTags),
      if (geminiApiKey != null)
        _setOrDeleteSecret(
          _geminiApiKeySecretKey,
          _geminiApiKeyKey,
          geminiApiKey,
        )
      else if (_settings.geminiApiKey != null)
        _prefs.remove(_geminiApiKeyKey),
      _prefs.setString(_geminiModelKey, geminiModel),
      if (claudeApiKey != null)
        _setOrDeleteSecret(
          _claudeApiKeySecretKey,
          _claudeApiKeyKey,
          claudeApiKey,
        )
      else if (_settings.claudeApiKey != null)
        _prefs.remove(_claudeApiKeyKey),
      _prefs.setString(_claudeModelKey, claudeModel),
      if (openaiApiKey != null)
        _setOrDeleteSecret(
          _openaiApiKeySecretKey,
          _openaiApiKeyKey,
          openaiApiKey,
        )
      else if (openAiOriginChanged)
        _setOrDeleteSecret(_openaiApiKeySecretKey, _openaiApiKeyKey, null)
      else if (_settings.openaiApiKey != null)
        _prefs.remove(_openaiApiKeyKey),
      _prefs.setString(_openaiModelKey, openaiModel),
      _prefs.setString(_openaiBaseUrlKey, openaiBaseUrl),
      if (drawerVisibilityOverrides.isEmpty)
        _prefs.remove(drawerVisibilityOverridesKey)
      else
        _prefs.setString(
          drawerVisibilityOverridesKey,
          jsonEncode(drawerVisibilityOverrides),
        ),
      if (drawerSectionOrder.isEmpty)
        _prefs.remove(drawerSectionOrderKey)
      else
        _prefs.setStringList(drawerSectionOrderKey, drawerSectionOrder),
      if (json['hiddenSearchBarButtons'] is List)
        _prefs.setStringList(
          hiddenSearchBarButtonsKey,
          hiddenSearchBarButtons.toList()..sort(),
        )
      else
        _prefs.remove(hiddenSearchBarButtonsKey),
      _prefs.setBool(_leftHandedModeKey, leftHandedMode),
      _prefs.setBool(desktopRailExpandedKey, desktopRailExpanded),
      _prefs.setBool(
        _autoRotateWidescreenVideosKey,
        autoRotateWidescreenVideos,
      ),
      _prefs.setBool(
        _autoRotateWidescreenImagesKey,
        autoRotateWidescreenImages,
      ),
      _prefs.setBool(_videoMutedKey, videoMuted),
      _prefs.setDouble(videoLongPressSpeedKey, videoLongPressSpeed),
      _prefs.setBool(showNewPostPillsKey, showNewPostPills),
      _prefs.setBool(_confirmRemoveFromPoolKey, confirmRemoveFromPool),
      if (quickEditTags.isEmpty)
        _prefs.remove(_quickEditTagsKey)
      else
        _prefs.setStringList(_quickEditTagsKey, quickEditTags),
      _prefs.setString(_searchBarModeKey, searchBarMode.name),
      _prefs.setBool(_hasSeenGesturesGuideKey, hasSeenGesturesGuide),
      _prefs.setBool(
        _hasSeenSearchCheatsheetGuideKey,
        hasSeenSearchCheatsheetGuide,
      ),
      _prefs.setBool(
        keyboardShortcutsGuideSeenKey,
        hasSeenKeyboardShortcutsGuide,
      ),
      _prefs.setBool(_isSupporterKey, isSupporter),
      _setOrRemoveString(_supporterSourceKey, effectiveSupporterSource),
      _prefs.setBool(_useAmoledDarkKey, useAmoledDark),
      _prefs.setString(_customThemePaletteKey, customThemePalette.name),
      _prefs.setString(_customAppIconKey, customAppIcon.name),
    ]);

    _settings = AppSettings(
      gridColumns: cols,
      themeMode: themeMode,
      useDynamicColor: useDynamicColor,
      gridResolution: gridResolution,
      viewerResolution: viewerResolution,
      mobileGridResolution: mobileGridResolution,
      mobileViewerResolution: mobileViewerResolution,
      preloadImagesOnWifi: preloadWifi,
      preloadImagesOnMobileData: preloadMobile,
      preloadViewerResolutionOnWifi: preloadViewerWifi,
      preloadViewerResolutionOnMobileData: preloadViewerMobile,
      tagDbWifiOnly: tagDbWifiOnly,
      postsPerPage: postsPerPage,
      followedTagsSyncMode: syncMode,
      followedTagsSyncIntervalMinutes: syncInterval,
      imageCacheMaxSizeMb: cacheMb,
      upvoteOnFavorite: upvoteOnFavorite,
      downloadOnFavorite: downloadOnFavorite,
      doubleTapAction: doubleTapAction,
      backupDirectory: restoredBackupDir,
      backupDirectoryLabel: restoredBackupDir == null
          ? null
          : restoredBackupLabel,
      includeApiKeysInBackup: includeApiKeysInBackup,
      downloadDirectory: restoredDownloadDir,
      downloadDirectoryLabel: restoredDownloadDir == null
          ? null
          : restoredDownloadLabel,
      downloadFilenameTemplate: template,
      hasAcknowledgedUploadGuidelines: hasAcknowledgedUploadGuidelines,
      aiTaggingEnabled: aiTaggingEnabled,
      hasAcknowledgedAiTaggingWarning: hasAcknowledgedAiTaggingWarning,
      aiTaggerProvider: aiTaggerProvider,
      aiHuggingFacePresetId: aiHuggingFacePresetId,
      aiCustomHuggingFaceRepo: aiCustomHuggingFaceRepo,
      aiCustomHuggingFaceModelFile: aiCustomHuggingFaceModelFile,
      aiCustomHuggingFaceTagsFile: aiCustomHuggingFaceTagsFile,
      aiCustomHuggingFacePreprocess: aiCustomHuggingFacePreprocess,
      aiHuggingFaceToken: aiHuggingFaceToken ?? _settings.aiHuggingFaceToken,
      aiConfidenceThreshold: aiConfidenceThreshold,
      aiMaxSuggestedTags: aiMaxSuggestedTags,
      aiOnlyDatabaseVerifiedTags: aiOnlyDatabaseVerifiedTags,
      geminiApiKey: geminiApiKey ?? _settings.geminiApiKey,
      geminiModel: geminiModel,
      claudeApiKey: claudeApiKey ?? _settings.claudeApiKey,
      claudeModel: claudeModel,
      openaiApiKey: effectiveOpenAiApiKey,
      openaiModel: openaiModel,
      openaiBaseUrl: openaiBaseUrl,
      drawerVisibilityOverrides: drawerVisibilityOverrides,
      drawerSectionOrder: drawerSectionOrder,
      hiddenSearchBarButtons: hiddenSearchBarButtons,
      leftHandedMode: leftHandedMode,
      desktopRailExpanded: desktopRailExpanded,
      autoRotateWidescreenVideos: autoRotateWidescreenVideos,
      autoRotateWidescreenImages: autoRotateWidescreenImages,
      videoMuted: videoMuted,
      videoLongPressSpeed: videoLongPressSpeed,
      showNewPostPills: showNewPostPills,
      confirmRemoveFromPool: confirmRemoveFromPool,
      quickEditTags: quickEditTags,
      searchBarMode: searchBarMode,
      hasSeenGesturesGuide: hasSeenGesturesGuide,
      hasSeenSearchCheatsheetGuide: hasSeenSearchCheatsheetGuide,
      hasSeenKeyboardShortcutsGuide: hasSeenKeyboardShortcutsGuide,
      isSupporter: isSupporter,
      supporterSource: isSupporter
          ? (supporterSource ?? _settings.supporterSource)
          : null,
      useAmoledDark: useAmoledDark,
      customThemePalette: customThemePalette,
      customAppIcon: customAppIcon,
      postGridViewMode: postGridViewMode,
      dimViewedPosts: dimViewedPosts,
      hideViewedPosts: hideViewedPosts,
      markViewedFromGrid: markViewedFromGrid,
      markViewedOnOpen: markViewedOnOpen,
      animateGridVideos: animateGridVideos,
      lowDataWifiGrid: lowDataWifiGrid,
      lowDataMobileGrid: lowDataMobileGrid,
      preferMarkdownInput: preferMarkdownInput,
      lastDismissedNewsId: lastDismissedNewsId,
    );
    DTextInputPreferences.preferMarkdown = preferMarkdownInput;
    _registerDTextPrefCallback();
    VideoPlaybackPreferences.isMuted = videoMuted;
    _registerVideoMutedPrefCallback();
    notifyListeners();
  }

  static List<String> _parseDrawerSectionOrderList(Object? raw) {
    if (raw is! List) return const [];
    final seen = <String>{};
    final cleaned = <String>[];
    for (final item in raw) {
      if (item is String) {
        final key = item.trim().toLowerCase();
        if (key.isNotEmpty && seen.add(key)) {
          cleaned.add(key);
        }
      }
    }
    return List<String>.unmodifiable(cleaned);
  }

  static Set<String> _parseHiddenSearchBarButtons(Object? raw) {
    if (raw is! List) return AppSettings.defaultHiddenSearchBarButtons;
    final allowed = {for (final b in SearchBarButton.values) b.storageKey};
    final cleaned = <String>{};
    for (final item in raw) {
      if (item is String) {
        final key = item.trim().toLowerCase();
        if (allowed.contains(key)) {
          cleaned.add(key);
        }
      }
    }
    return Set<String>.unmodifiable(cleaned);
  }

  static Map<String, bool> _parseDrawerVisibilityOverridesJson(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      return _parseDrawerVisibilityOverridesMap(decoded);
    } catch (_) {
      return const {};
    }
  }

  static Map<String, bool> _parseDrawerVisibilityOverridesMap(Object? raw) {
    if (raw is! Map) return const {};
    final cleaned = <String, bool>{};
    for (final entry in raw.entries) {
      final key = entry.key;
      final value = entry.value;
      if (key is String && key.trim().isNotEmpty && value is bool) {
        cleaned[key.trim().toLowerCase()] = value;
      }
    }
    return Map<String, bool>.unmodifiable(cleaned);
  }

  Future<void> _setOrRemoveString(String key, String? value) async {
    if (value == null) {
      await _prefs.remove(key);
    } else {
      await _prefs.setString(key, value);
    }
  }

  static AiTaggerProvider _parseAiTaggerProvider(String? raw) {
    if (raw == null) return AiTaggerProvider.huggingfaceOnnx;
    for (final value in AiTaggerProvider.values) {
      if (value.name == raw) return value;
    }
    return AiTaggerProvider.huggingfaceOnnx;
  }

  static HuggingFacePreprocessMode _parseHfPreprocessMode(String? raw) {
    if (raw == null) return HuggingFacePreprocessMode.auto;
    for (final value in HuggingFacePreprocessMode.values) {
      if (value.name == raw) return value;
    }
    return HuggingFacePreprocessMode.auto;
  }

  Future<String?> _readSecretWithFallback(
    String secretKey,
    String? legacyFallback,
  ) async {
    try {
      final stored = _nonEmptyString(await _secretStore.read(secretKey));
      if (stored != null) return stored;
    } on PlatformException {
      // Fall back to any remaining legacy value if Keystore/Keychain fails.
    } catch (_) {
      // Fall back to any remaining legacy value.
    }
    return legacyFallback;
  }

  Future<void> _setOrDeleteSecret(
    String secretKey,
    String legacyPrefKey,
    String? value,
  ) async {
    if (value == null) {
      await _secretStore.delete(secretKey);
    } else {
      await _secretStore.write(secretKey, value);
    }
    if (_prefs.containsKey(legacyPrefKey)) {
      await _prefs.remove(legacyPrefKey);
    }
  }

  static String _validateOpenAiBaseUrl(String raw) {
    final trimmed = raw.trim().replaceFirst(RegExp(r'/+$'), '');
    final uri = NetworkSecurity.validateEndpointUri(
      trimmed,
      allowLocalHttp: true,
      allowRemoteHttp: false,
    );
    if (uri.hasQuery || uri.hasFragment) {
      throw const FormatException(
        'OpenAI Base URL must not contain query parameters or fragments.',
      );
    }
    return uri.toString().replaceFirst(RegExp(r'/+$'), '');
  }

  static String _sanitizeOpenAiBaseUrlOrDefault(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return AppSettings.defaultOpenAiBaseUrl;
    }
    try {
      return _validateOpenAiBaseUrl(raw);
    } on FormatException {
      return AppSettings.defaultOpenAiBaseUrl;
    }
  }

  static String? _nonEmptyString(String? raw) {
    final trimmed = raw?.trim();
    return (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
  }

  static PostGridViewMode _parsePostGridViewMode(
    String? raw, {
    required bool legacySquareGridTiles,
  }) {
    if (raw != null) {
      for (final value in PostGridViewMode.values) {
        if (value.name == raw) return value;
      }
    }
    return legacySquareGridTiles
        ? PostGridViewMode.squarePaged
        : PostGridViewMode.infiniteView;
  }

  static AppThemeMode _parseThemeMode(String? raw) {
    if (raw == null) return AppThemeMode.system;
    for (final value in AppThemeMode.values) {
      if (value.name == raw) return value;
    }
    return AppThemeMode.system;
  }

  static DoubleTapAction _parseDoubleTapAction(String? raw) {
    if (raw == null) return DoubleTapAction.favorite;
    for (final value in DoubleTapAction.values) {
      if (value.name == raw) return value;
    }
    return DoubleTapAction.favorite;
  }

  static SearchBarMode _parseSearchBarMode(String? raw) {
    if (raw == null) return SearchBarMode.tags;
    for (final value in SearchBarMode.values) {
      if (value.name == raw) return value;
    }
    return SearchBarMode.tags;
  }

  static FollowedTagsSyncMode _parseFollowedTagsSyncMode(String? raw) {
    if (raw == null) return FollowedTagsSyncMode.server;
    for (final value in FollowedTagsSyncMode.values) {
      if (value.name == raw) return value;
    }
    return FollowedTagsSyncMode.server;
  }

  static ImageResolution _parseResolution(
    String? raw, {
    required ImageResolution fallback,
  }) {
    if (raw == null) return fallback;
    for (final value in ImageResolution.values) {
      if (value.name == raw) return value;
    }
    return fallback;
  }
}
