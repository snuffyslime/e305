import 'dart:async';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data/accounts/account_repository.dart';
import 'data/accounts/user_permissions.dart';
import 'data/ai_tagger/ai_tagger_service.dart';
import 'data/api/e621_api_client.dart';
import 'data/backup/backup_service.dart';
import 'data/blacklist/blacklist_repository.dart';
import 'data/cache/image_cache_service.dart';
import 'data/cache/listing_page_preloader.dart';
import 'data/feed/feed_engine.dart';
import 'data/feed/feed_profile.dart';
import 'data/feed/user_signal_store.dart';
import 'data/followed_tags/followed_tags_database.dart';
import 'data/followed_tags/followed_tags_repository.dart';
import 'data/followed_tags/followed_tags_sync_scheduler.dart';
import 'data/history/view_history_database.dart';
import 'data/history/view_history_repository.dart';
import 'data/network/network_status_service.dart';
import 'data/posts/download_metadata_updater.dart';
import 'data/posts/download_record_store.dart';
import 'data/posts/post_download_queue.dart';
import 'data/posts/post_downloader.dart';
import 'data/posts/post_view_cache.dart';
import 'data/posts/search_fork_sessions.dart';
import 'data/settings/app_settings.dart';
import 'data/share/incoming_share.dart';
import 'data/social/post_comments_api.dart';
import 'data/storage/app_storage_service.dart';
import 'data/supporter/supporter_models.dart';
import 'data/supporter/supporter_service.dart';
import 'data/tags/tag_database_repository.dart';
import 'data/tags/tag_sync_scheduler.dart';
import 'ui/accounts/account_setup_screen.dart';
import 'ui/search/search_screen.dart';
import 'ui/tags/tag_autocomplete.dart';
import 'ui/theme/app_theme.dart';
import 'ui/widgets/bottom_chrome.dart';
import 'ui/widgets/glow_shimmer.dart';

// Keeps the iOS `BGAppRefreshTask` headless entry point
// (`appleBackgroundRefreshEntrypoint`) in the compiled program.
export 'data/system/apple_background_refresh.dart'
    show appleBackgroundRefreshEntrypoint;

/// Configures Flutter's in-memory [ImageCache] with a platform-appropriate
/// budget so mobile devices stay well below Android/iOS low-memory kill
/// thresholds while keeping multiple screens of grid thumbnails resident.
void configureImageCacheForPlatform(
  ImageCache cache, {
  TargetPlatform? platform,
  bool isWeb = kIsWeb,
}) {
  final effectivePlatform = platform ?? defaultTargetPlatform;
  final isMobile =
      !isWeb &&
      (effectivePlatform == TargetPlatform.android ||
          effectivePlatform == TargetPlatform.iOS);
  if (isMobile) {
    cache.maximumSize = 800;
    cache.maximumSizeBytes = 96 << 20;
  } else {
    cache.maximumSize = 1500;
    cache.maximumSizeBytes = 200 << 20;
  }
}

Future<void> main([List<String> args = const <String>[]]) async {
  WidgetsFlutterBinding.ensureInitialized();
  // Desktop "Open with…" / CLI handoffs (`e305 ~/art.png`,
  // `e305 https://e621.net/posts/1`) forwarded by the Windows/Linux runners.
  IncomingShareService.instance.handleLaunchArguments(args);
  if (!kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS)) {
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  }
  // Android uses native Media3/ExoPlayer via video_player; iOS and desktops
  // initialize media_kit (libmpv) for full WebM/MP4 support.
  if (!kIsWeb && defaultTargetPlatform != TargetPlatform.android) {
    MediaKit.ensureInitialized();
  }
  configureImageCacheForPlatform(PaintingBinding.instance.imageCache);
  final prefs = await SharedPreferences.getInstance();
  unawaited(_initializeBackgroundServices(prefs));
  runApp(E305App(sharedPreferences: prefs));
}

Future<void> _initializeBackgroundServices(SharedPreferences prefs) async {
  final rawCacheMb =
      prefs.getInt(SettingsRepository.imageCacheMaxSizeMbKey) ??
      AppSettings.defaultImageCacheMaxSizeMb;
  final cacheMaxBytes =
      rawCacheMb.clamp(
        AppSettings.minImageCacheMaxSizeMb,
        AppSettings.maxImageCacheMaxSizeMb,
      ) *
      ImageCacheService.bytesPerMb;
  final wifiOnly = prefs.getBool(SettingsRepository.tagDbWifiOnlyKey) ?? true;
  final followedInterval = prefs.getInt(
    SettingsRepository.followedTagsSyncIntervalKey,
  );

  await Future.wait<void>([
    ImageCacheService.instance
        .initialize(maxSizeBytes: cacheMaxBytes)
        .catchError((_) {}),
    NetworkStatusService.instance.initialize().catchError((_) {}),
    TagSyncScheduler.initializeAndSchedule(wifiOnly: wifiOnly)
        .catchError((_) {}),
    if (followedInterval != null && followedInterval > 0)
      FollowedTagsSyncScheduler.schedule(
        intervalMinutes: followedInterval,
        replaceExisting: false,
      ).catchError((_) {}),
  ]);
}

/// Root widget wiring repositories, API client, permissions, tag database,
/// followed tags, and Material 3 Expressive theme.
class E305App extends StatefulWidget {
  const E305App({
    super.key,
    required this.sharedPreferences,
    this.apiClient,
    this.tagDatabaseRepository,
    this.followedTagsDatabase,
    this.viewHistoryDatabase,
    this.userSignalStore,
    this.downloadRecordStore,
    this.storageService,
    this.networkStatusService,
    this.enableAutoTagSync,
    this.enableFeedPreloading,
    this.enableOnboardingGuides,
    this.autocompleteDebounce = const Duration(milliseconds: 300),
  });

  final SharedPreferences sharedPreferences;
  final E621ApiClient? apiClient;
  final TagDatabaseRepository? tagDatabaseRepository;
  final FollowedTagsDatabase? followedTagsDatabase;
  final ViewHistoryDatabase? viewHistoryDatabase;
  final UserSignalStore? userSignalStore;
  final DownloadRecordStore? downloadRecordStore;
  final AppStorageService? storageService;
  final NetworkStatusService? networkStatusService;

  /// Controls whether the local SQLite tag DB initializes and auto-syncs on
  /// startup. Defaults to `true` in production (`apiClient == null`) and
  /// `false` when widget tests inject a stub [apiClient].
  final bool? enableAutoTagSync;

  /// Controls whether SearchScreen seamlessly preloads the active page (top
  /// images first) and next 3 pages in the background. Defaults to `true` in
  /// production (`apiClient == null`).
  final bool? enableFeedPreloading;

  /// Controls whether first-run onboarding guides (hidden gestures & optional
  /// one-time search cheatsheet prompt) automatically appear. Defaults to
  /// `true` in production (`apiClient == null`).
  final bool? enableOnboardingGuides;
  final Duration autocompleteDebounce;

  @override
  State<E305App> createState() => _E305AppState();
}

class _E305AppState extends State<E305App> with WidgetsBindingObserver {
  late final AccountRepository _accountRepository;
  late final SettingsRepository _settingsRepository;
  late final SearchForkSessionRepository _forkSessions;
  late final E621ApiClient _apiClient;
  late final UserPermissionsController _permissionsController;
  late final TagDatabaseRepository _tagDatabaseRepository;
  late final TagAutocompleteService _tagAutocompleteService;
  late final FollowedTagsRepository _followedTagsRepository;
  late final ViewHistoryRepository _viewHistoryRepository;
  late final AppStorageService _storageService;
  late final DownloadRecordStore _downloadRecordStore;
  late final PostDownloadService _postDownloadService;
  late final PostDownloadQueue _postDownloadQueue;
  late final DownloadMetadataUpdater _downloadMetadataUpdater;
  late final BackupService _backupService;
  late final AiTaggerService _aiTaggerService;
  late final BlacklistRepository _blacklistRepository;
  late final UserSignalStore _userSignalStore;
  late final FeedProfileBuilder _feedProfileBuilder;
  late final FeedEngine _feedEngine;
  late final ValueNotifier<_AppThemeConfig> _themeConfigNotifier;
  late final ValueNotifier<bool> _hasActiveAccountNotifier;
  bool _initialized = false;

  AppThemePalette? _cachedPalette;
  bool? _cachedUseAmoledDark;
  bool? _cachedUseDynamicColor;
  ColorScheme? _cachedLightDynamic;
  ColorScheme? _cachedDarkDynamic;
  ThemeData? _cachedLightTheme;
  ThemeData? _cachedDarkTheme;

  bool get _ownsApiClient => widget.apiClient == null;
  bool get _ownsTagDatabaseRepository => widget.tagDatabaseRepository == null;
  bool get _ownsDownloadRecordStore => widget.downloadRecordStore == null;
  bool get _ownsUserSignalStore => widget.userSignalStore == null;
  bool get _shouldAutoSyncTags =>
      widget.enableAutoTagSync ??
      (widget.apiClient == null && !TagSyncScheduler.isRunningInFlutterTest);
  bool get _shouldRunDesktopBackgroundSync =>
      widget.enableAutoTagSync ??
      (widget.apiClient == null && !TagSyncScheduler.isRunningInFlutterTest);
  NetworkStatusService get _effectiveNetworkStatus =>
      widget.networkStatusService ?? NetworkStatusService.instance;

  _AppThemeConfig _readThemeConfig() {
    final settings = _settingsRepository.settings;
    final activePalette = settings.effectiveThemePalette;
    final useAmoledDark = settings.effectiveUseAmoledDark;
    final useDynamic =
        settings.useDynamicColor &&
        activePalette == AppThemePalette.defaultBlue;
    final themeMode = switch (settings.themeMode) {
      AppThemeMode.system => ThemeMode.system,
      AppThemeMode.light => ThemeMode.light,
      AppThemeMode.dark => ThemeMode.dark,
    };
    return _AppThemeConfig(
      themeMode: themeMode,
      palette: activePalette,
      useAmoledDark: useAmoledDark,
      useDynamicColor: useDynamic,
    );
  }

  void _ensureThemesCached({
    required _AppThemeConfig config,
    required ColorScheme? lightDynamic,
    required ColorScheme? darkDynamic,
  }) {
    if (_cachedLightTheme != null &&
        _cachedDarkTheme != null &&
        _cachedPalette == config.palette &&
        _cachedUseAmoledDark == config.useAmoledDark &&
        _cachedUseDynamicColor == config.useDynamicColor &&
        _cachedLightDynamic == lightDynamic &&
        _cachedDarkDynamic == darkDynamic) {
      return;
    }
    _cachedPalette = config.palette;
    _cachedUseAmoledDark = config.useAmoledDark;
    _cachedUseDynamicColor = config.useDynamicColor;
    _cachedLightDynamic = lightDynamic;
    _cachedDarkDynamic = darkDynamic;
    final lightScheme = config.useDynamicColor ? lightDynamic : null;
    final darkScheme = config.useDynamicColor ? darkDynamic : null;
    _cachedLightTheme = buildAppTheme(
      brightness: Brightness.light,
      dynamicScheme: lightScheme,
      palette: config.palette,
    );
    _cachedDarkTheme = buildAppTheme(
      brightness: Brightness.dark,
      dynamicScheme: darkScheme,
      palette: config.palette,
      useAmoledDark: config.useAmoledDark,
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _accountRepository = AccountRepository(widget.sharedPreferences);
    _settingsRepository = SettingsRepository(widget.sharedPreferences);
    _forkSessions = SearchForkSessionRepository(widget.sharedPreferences);
    _themeConfigNotifier = ValueNotifier<_AppThemeConfig>(_readThemeConfig());
    _hasActiveAccountNotifier = ValueNotifier<bool>(
      _accountRepository.activeAccount != null,
    );
    ListingPagePreloader.configure(
      settingsRepository: _settingsRepository,
      networkStatusService: widget.networkStatusService,
      enabled: widget.enableFeedPreloading ?? (widget.apiClient == null),
    );
    _apiClient = widget.apiClient ?? E621ApiClient();
    _permissionsController = UserPermissionsController(
      accountRepository: _accountRepository,
      fetchPermissions: (account) =>
          _apiClient.fetchCurrentUser(account: account),
      fetchAvatarUrl: (account, avatarId) async {
        final posts = await _apiClient.fetchPostsByIds(
          account: account,
          ids: [avatarId],
        );
        if (posts.isEmpty) return null;
        final post = posts.first;
        return post.previewUrl ?? post.sampleUrl ?? post.fileUrl;
      },
    );
    _tagDatabaseRepository =
        widget.tagDatabaseRepository ??
        TagDatabaseRepository(
          prefs: widget.sharedPreferences,
          fetchExports: (host) => _apiClient.fetchDbExports(host: host),
        );
    _tagAutocompleteService = TagAutocompleteService(
      apiClient: _apiClient,
      tagDatabaseRepository: _tagDatabaseRepository,
    );
    _followedTagsRepository = FollowedTagsRepository(
      accountRepository: _accountRepository,
      settingsRepository: _settingsRepository,
      apiClient: _apiClient,
      database:
          widget.followedTagsDatabase ??
          (widget.apiClient != null ? FollowedTagsDatabase.inMemory() : null),
    );
    _viewHistoryRepository = ViewHistoryRepository(
      accountRepository: _accountRepository,
      database:
          widget.viewHistoryDatabase ??
          (widget.apiClient != null ? ViewHistoryDatabase.inMemory() : null),
    );
    _storageService = widget.storageService ?? DefaultAppStorageService();
    _downloadRecordStore =
        widget.downloadRecordStore ??
        (widget.apiClient != null
            ? DownloadRecordStore.inMemory()
            : DownloadRecordStore());
    _postDownloadService = DefaultPostDownloadService(
      settingsRepository: _settingsRepository,
      accountRepository: _accountRepository,
      storageService: _storageService,
      downloadRecordStore: _downloadRecordStore,
    );
    _postDownloadQueue = PostDownloadQueue(
      downloadService: _postDownloadService,
      prefs: widget.sharedPreferences,
    );
    _downloadMetadataUpdater = DownloadMetadataUpdater(
      accountRepository: _accountRepository,
      settingsRepository: _settingsRepository,
      apiClient: _apiClient,
      storageService: _storageService,
      downloadRecordStore: _downloadRecordStore,
    );
    _blacklistRepository = BlacklistRepository(widget.sharedPreferences);
    _backupService = BackupService(
      accountRepository: _accountRepository,
      settingsRepository: _settingsRepository,
      followedTagsRepository: _followedTagsRepository,
      viewHistoryRepository: _viewHistoryRepository,
      storageService: _storageService,
      blacklistRepository: _blacklistRepository,
      prefs: widget.sharedPreferences,
    );
    _aiTaggerService = AiTaggerService(
      settingsRepository: _settingsRepository,
      tagDatabaseRepository: _tagDatabaseRepository,
    );
    _userSignalStore =
        widget.userSignalStore ??
        (widget.apiClient != null
            ? UserSignalStore.inMemory()
            : UserSignalStore());
    _feedProfileBuilder = FeedProfileBuilder(
      signalStore: _userSignalStore,
      viewHistoryRepository: _viewHistoryRepository,
      followedTagsRepository: _followedTagsRepository,
      tagDatabaseRepository: _tagDatabaseRepository,
      blacklistRepository: _blacklistRepository,
      apiClient: _apiClient,
      enableRemoteHydration: widget.apiClient == null,
    );
    _feedEngine = FeedEngine(
      apiClient: _apiClient,
      profileBuilder: _feedProfileBuilder,
      signalStore: _userSignalStore,
      blacklistRepository: _blacklistRepository,
      viewHistoryRepository: _viewHistoryRepository,
      tagDatabaseRepository: _tagDatabaseRepository,
    );
    _settingsRepository.addListener(_onSettingsChanged);
    _accountRepository.addListener(_onAccountChanged);
    _initRepositories();
  }

  void _onSettingsChanged() {
    _syncImageCacheLimit();
    _themeConfigNotifier.value = _readThemeConfig();
  }

  void _onAccountChanged() {
    _hasActiveAccountNotifier.value = _accountRepository.activeAccount != null;
  }

  void _syncImageCacheLimit() {
    unawaited(
      ImageCacheService.instance.setMaxSizeBytes(
        _settingsRepository.settings.imageCacheMaxSizeBytes,
      ),
    );
  }

  Future<void> _initRepositories() async {
    await Future.wait([
      _accountRepository.load().catchError((_) {}),
      _settingsRepository.load().catchError((_) {}),
    ]);
    if (widget.apiClient == null && isStoreDonationsEnabledForPlatform()) {
      InAppPurchaseStoreBillingAdapter.instance.initialize(
        onEntitlementUnlocked: (source) {
          unawaited(_settingsRepository.unlockSupporter(source: source));
        },
      );
    }
    _onSettingsChanged();
    _onAccountChanged();
    if (mounted) {
      setState(() => _initialized = true);
    }

    unawaited(_postDownloadQueue.loadInterruptedDownloads());

    await Future.wait<void>([
      () async {
        try {
          await _followedTagsRepository.initialize();
          if (mounted && _shouldRunDesktopBackgroundSync) {
            unawaited(
              FollowedTagsSyncScheduler.maybeRunStaleDesktopSync(
                repository: _followedTagsRepository,
                intervalMinutes: _settingsRepository
                    .settings
                    .followedTagsSyncIntervalMinutes,
                enabled: _shouldRunDesktopBackgroundSync,
                networkType: _effectiveNetworkStatus.connectionType,
              ),
            );
          }
        } catch (_) {
          // Non-fatal if local DB cannot open.
        }
      }(),
      () async {
        try {
          await _viewHistoryRepository.initialize();
        } catch (_) {
          // Non-fatal if local history DB cannot open.
        }
      }(),
      () async {
        try {
          await _userSignalStore.initialize();
        } catch (_) {
          // Non-fatal if local Feed signal DB cannot open.
        }
      }(),
      if (_shouldAutoSyncTags)
        () async {
          try {
            await _tagDatabaseRepository.initialize();
            if (!mounted) return;
            if (TagSyncScheduler.isDesktopStaleSyncPlatform()) {
              unawaited(
                TagSyncScheduler.maybeRunStaleDesktopSync(
                  repository: _tagDatabaseRepository,
                  enabled: _shouldAutoSyncTags,
                  wifiOnly: _settingsRepository.settings.tagDbWifiOnly,
                  networkType: _effectiveNetworkStatus.connectionType,
                ),
              );
            } else if (_tagDatabaseRepository.isSyncDue()) {
              unawaited(_tagDatabaseRepository.syncNow());
            }
          } catch (_) {
            // Non-fatal; online autocomplete remains active if local DB cannot open.
          }
        }(),
    ]);
  }

  void _maybeTriggerStaleDesktopSyncs() {
    if (!mounted || !_initialized || !_shouldRunDesktopBackgroundSync) return;
    final settings = _settingsRepository.settings;
    final networkType = _effectiveNetworkStatus.connectionType;
    unawaited(
      TagSyncScheduler.maybeRunStaleDesktopSync(
        repository: _tagDatabaseRepository,
        enabled: _shouldAutoSyncTags,
        wifiOnly: settings.tagDbWifiOnly,
        networkType: networkType,
      ),
    );
    unawaited(
      FollowedTagsSyncScheduler.maybeRunStaleDesktopSync(
        repository: _followedTagsRepository,
        intervalMinutes: settings.followedTagsSyncIntervalMinutes,
        enabled: _shouldRunDesktopBackgroundSync,
        networkType: networkType,
      ),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_initialized) {
        unawaited(_followedTagsRepository.refreshNewPostIds());
      }
      _maybeTriggerStaleDesktopSyncs();
    }
  }

  @override
  void didHaveMemoryPressure() {
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    PostViewCache.instance.clear();
    PostCommentsCache.instance.clear();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _settingsRepository.removeListener(_onSettingsChanged);
    _accountRepository.removeListener(_onAccountChanged);
    _themeConfigNotifier.dispose();
    _hasActiveAccountNotifier.dispose();
    if (_ownsDownloadRecordStore) {
      _downloadRecordStore.close();
    }
    if (_ownsUserSignalStore) {
      _userSignalStore.dispose();
    }
    _viewHistoryRepository.dispose();
    _postDownloadQueue.dispose();
    _followedTagsRepository.dispose();
    _permissionsController.dispose();
    if (_ownsTagDatabaseRepository) {
      _tagDatabaseRepository.dispose();
    }
    _accountRepository.dispose();
    _settingsRepository.dispose();
    _forkSessions.dispose();
    _blacklistRepository.dispose();
    if (_ownsApiClient) {
      _apiClient.close();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DynamicColorBuilder(
      builder: (lightDynamic, darkDynamic) {
        return ListenableBuilder(
          listenable: Listenable.merge([
            _themeConfigNotifier,
            _hasActiveAccountNotifier,
          ]),
          builder: (context, _) {
            final themeConfig = _themeConfigNotifier.value;
            _ensureThemesCached(
              config: themeConfig,
              lightDynamic: lightDynamic,
              darkDynamic: darkDynamic,
            );
            final hasActiveAccount = _hasActiveAccountNotifier.value;

            return MaterialApp(
              title: 'e305',
              debugShowCheckedModeBanner: false,
              themeMode: themeConfig.themeMode,
              theme: _cachedLightTheme,
              darkTheme: _cachedDarkTheme,
              builder: (context, child) {
                final isDark = Theme.of(context).brightness == Brightness.dark;
                final overlayStyle = SystemUiOverlayStyle(
                  statusBarColor: Colors.transparent,
                  statusBarIconBrightness: isDark
                      ? Brightness.light
                      : Brightness.dark,
                  statusBarBrightness: isDark
                      ? Brightness.dark
                      : Brightness.light,
                  systemNavigationBarColor: Colors.transparent,
                  systemNavigationBarDividerColor: Colors.transparent,
                  systemNavigationBarIconBrightness: isDark
                      ? Brightness.light
                      : Brightness.dark,
                  systemNavigationBarContrastEnforced: false,
                );
                return AnnotatedRegion<SystemUiOverlayStyle>(
                  value: overlayStyle,
                  child: ListenableBuilder(
                    listenable: _settingsRepository,
                    builder: (context, innerChild) => AppLeftHandedModeScope(
                      leftHandedMode:
                          _settingsRepository.settings.leftHandedMode,
                      child: innerChild ?? const SizedBox.shrink(),
                    ),
                    child: child,
                  ),
                );
              },
              home: !_initialized
                  ? const Scaffold(body: ExpressiveGridSkeleton())
                  : !hasActiveAccount
                  ? AccountSetupScreen(
                      accountRepository: _accountRepository,
                      apiClient: _apiClient,
                    )
                  : SearchScreen(
                      accountRepository: _accountRepository,
                      settingsRepository: _settingsRepository,
                      forkSessions: _forkSessions,
                      apiClient: _apiClient,
                      permissionsController: _permissionsController,
                      tagDatabaseRepository: _tagDatabaseRepository,
                      tagAutocompleteService: _tagAutocompleteService,
                      followedTagsRepository: _followedTagsRepository,
                      viewHistoryRepository: _viewHistoryRepository,
                      storageService: _storageService,
                      downloadService: _postDownloadService,
                      postDownloadQueue: _postDownloadQueue,
                      downloadMetadataUpdater: _downloadMetadataUpdater,
                      backupService: _backupService,
                      aiTaggerService: _aiTaggerService,
                      blacklistRepository: _blacklistRepository,
                      userSignalStore: _userSignalStore,
                      feedEngine: _feedEngine,
                      networkStatusService:
                          widget.networkStatusService ??
                          NetworkStatusService.instance,
                      enableFeedPreloading:
                          widget.enableFeedPreloading ??
                          (widget.apiClient == null),
                      enableOnboardingGuides:
                          widget.enableOnboardingGuides ??
                          (widget.apiClient == null),
                      onTagDbWifiOnlyChanged: (wifiOnly) =>
                          TagSyncScheduler.reschedule(wifiOnly: wifiOnly),
                      onFollowedTagsSyncIntervalChanged: (intervalMinutes) =>
                          FollowedTagsSyncScheduler.schedule(
                            intervalMinutes: intervalMinutes,
                            replaceExisting: true,
                          ),
                      onRequestNotificationPermission: FollowedTagsSyncScheduler
                          .requestNotificationPermission,
                      autocompleteDebounce: widget.autocompleteDebounce,
                    ),
            );
          },
        );
      },
    );
  }
}

@immutable
class _AppThemeConfig {
  const _AppThemeConfig({
    required this.themeMode,
    required this.palette,
    required this.useAmoledDark,
    required this.useDynamicColor,
  });

  final ThemeMode themeMode;
  final AppThemePalette palette;
  final bool useAmoledDark;
  final bool useDynamicColor;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _AppThemeConfig &&
          other.themeMode == themeMode &&
          other.palette == palette &&
          other.useAmoledDark == useAmoledDark &&
          other.useDynamicColor == useDynamicColor;

  @override
  int get hashCode =>
      Object.hash(themeMode, palette, useAmoledDark, useDynamicColor);
}
