import 'dart:io';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/user_permissions.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/backup/backup_service.dart';
import 'package:e305/data/blacklist/blacklist_repository.dart';
import 'package:e305/data/cache/image_cache_service.dart';
import 'package:e305/data/cache/listing_page_preloader.dart';
import 'package:e305/data/feed/feed.dart';
import 'package:e305/data/followed_tags/followed_tags_database.dart';
import 'package:e305/data/followed_tags/followed_tags_repository.dart';
import 'package:e305/data/history/view_history_database.dart';
import 'package:e305/data/history/view_history_repository.dart';
import 'package:e305/data/navigation/app_sections.dart';
import 'package:e305/data/network/network_status_service.dart';
import 'package:e305/data/posts/download_metadata_updater.dart';
import 'package:e305/data/posts/download_record_store.dart';
import 'package:e305/data/posts/post_download_queue.dart';
import 'package:e305/data/posts/post_downloader.dart';
import 'package:e305/data/posts/post_view_cache.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/data/social/post_comments_api.dart';
import 'package:e305/data/supporter/supporter_models.dart';
import 'package:e305/data/tags/tag_database_repository.dart';
import 'package:e305/main.dart';
import 'package:e305/ui/post_viewer/post_video_player.dart';
import 'package:e305/ui/search/post_grid_tile.dart';
import 'package:e305/ui/search/search_screen.dart';
import 'package:e305/ui/tags/tag_autocomplete.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_e621_server.dart';
import 'fake_fixtures.dart';
import 'fake_platform_channels.dart';

/// Shared opaque-box E2E harness supporting both Full-App (`E305App`) and
/// Shell (`SearchScreen` / target screen) modes with zero network calls and
/// deterministic singleton/cache cleanup.
class E2EAppHarness {
  E2EAppHarness._({
    required this.prefs,
    required this.server,
    required this.apiClient,
    required this.channels,
    required this.imageHttpOverrides,
    required this.storageService,
    required this.followedTagsDb,
    required this.viewHistoryDb,
    required this.userSignalStore,
    required this.downloadRecordStore,
    required this.imageCacheService,
    required this.networkStatusService,
    this.tagDatabaseRepository,
  });

  final SharedPreferences prefs;
  final FakeE621Server server;
  final E621ApiClient apiClient;
  final FakePlatformChannels channels;
  final TestImageHttpOverrides imageHttpOverrides;
  final InMemoryAppStorageService storageService;
  final FollowedTagsDatabase followedTagsDb;
  final ViewHistoryDatabase viewHistoryDb;
  final UserSignalStore userSignalStore;
  final DownloadRecordStore downloadRecordStore;
  final ImageCacheService imageCacheService;
  final NetworkStatusService networkStatusService;
  final TagDatabaseRepository? tagDatabaseRepository;

  // Lazily initialized Shell-mode repositories.
  AccountRepository? _accountRepository;
  SettingsRepository? _settingsRepository;
  FollowedTagsRepository? _followedTagsRepository;
  ViewHistoryRepository? _viewHistoryRepository;
  BlacklistRepository? _blacklistRepository;
  UserPermissionsController? _permissionsController;
  BackupService? _backupService;
  FeedProfileBuilder? _feedProfileBuilder;
  FeedEngine? _feedEngine;

  AccountRepository get accountRepository =>
      _accountRepository ??= AccountRepository(prefs);
  SettingsRepository get settingsRepository =>
      _settingsRepository ??= SettingsRepository(prefs);
  FollowedTagsRepository get followedTagsRepository => _followedTagsRepository ??=
      FollowedTagsRepository(
        accountRepository: accountRepository,
        settingsRepository: settingsRepository,
        apiClient: apiClient,
        database: followedTagsDb,
      );
  ViewHistoryRepository get viewHistoryRepository =>
      _viewHistoryRepository ??= ViewHistoryRepository(
        accountRepository: accountRepository,
        database: viewHistoryDb,
      );
  BlacklistRepository get blacklistRepository =>
      _blacklistRepository ??= BlacklistRepository(prefs);
  UserPermissionsController get permissionsController =>
      _permissionsController ??= UserPermissionsController(
        accountRepository: accountRepository,
        fetchPermissions: (account) =>
            apiClient.fetchCurrentUser(account: account),
        staffPreviewOverride: false,
      );
  BackupService get backupService => _backupService ??= BackupService(
        accountRepository: accountRepository,
        settingsRepository: settingsRepository,
        followedTagsRepository: followedTagsRepository,
        viewHistoryRepository: viewHistoryRepository,
        storageService: storageService,
        blacklistRepository: blacklistRepository,
        prefs: prefs,
      );
  FeedProfileBuilder get feedProfileBuilder => _feedProfileBuilder ??=
      FeedProfileBuilder(
        signalStore: userSignalStore,
        viewHistoryRepository: viewHistoryRepository,
        followedTagsRepository: followedTagsRepository,
        tagDatabaseRepository: tagDatabaseRepository,
        blacklistRepository: blacklistRepository,
        apiClient: apiClient,
        enableRemoteHydration: false,
      );
  FeedEngine get feedEngine => _feedEngine ??= FeedEngine(
        apiClient: apiClient,
        profileBuilder: feedProfileBuilder,
        signalStore: userSignalStore,
        blacklistRepository: blacklistRepository,
        viewHistoryRepository: viewHistoryRepository,
        tagDatabaseRepository: tagDatabaseRepository,
      );

  static Future<E2EAppHarness> create(
    WidgetTester tester, {
    Size surfaceSize = const Size(412, 900),
    Map<String, Object> initialPrefs = const {},
    FakeE621Server? server,
    InMemoryAppStorageService? storageService,
    TagDatabaseRepository? tagDatabaseRepository,
    NetworkConnectionType networkType = NetworkConnectionType.wifi,
    bool seedDefaultWorld = true,
  }) async {
    tester.view.physicalSize = surfaceSize;
    tester.view.devicePixelRatio = 1.0;

    final prevHttpOverrides = HttpOverrides.current;
    final imageOverrides = TestImageHttpOverrides();
    HttpOverrides.global = imageOverrides;

    final channels = FakePlatformChannels()..install();

    SharedPreferences.setMockInitialValues(initialPrefs);
    final prefs = await SharedPreferences.getInstance();

    final fakeServer = server ?? FakeE621Server();
    if (seedDefaultWorld) {
      _seedDefaultWorld(fakeServer);
    }

    final dio = Dio()..httpClientAdapter = fakeServer.createAdapter();
    final apiClient = E621ApiClient(
      dio: dio,
      rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      retryDelay: Duration.zero,
    );

    final followedTagsDb = FollowedTagsDatabase.inMemory();
    final viewHistoryDb = ViewHistoryDatabase.inMemory();
    final userSignalStore = UserSignalStore.inMemory();
    await userSignalStore.open();
    final downloadRecordStore = DownloadRecordStore.inMemory();
    final memStorage = storageService ?? InMemoryAppStorageService();
    final imageCache = ImageCacheService(
      fetcher: (_, _, _) async => kTinyTestPngBytes,
    );
    final networkStatus = NetworkStatusService(initialType: networkType);

    final harness = E2EAppHarness._(
      prefs: prefs,
      server: fakeServer,
      apiClient: apiClient,
      channels: channels,
      imageHttpOverrides: imageOverrides,
      storageService: memStorage,
      followedTagsDb: followedTagsDb,
      viewHistoryDb: viewHistoryDb,
      userSignalStore: userSignalStore,
      downloadRecordStore: downloadRecordStore,
      imageCacheService: imageCache,
      networkStatusService: networkStatus,
      tagDatabaseRepository: tagDatabaseRepository,
    );

    addTearDown(() async {
      PostViewCache.instance.clear();
      PostCommentsCache.instance.clear();
      ImageCacheService.instance.close();
      imageCache.close();
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
      ListingPagePreloader.configure(
        settingsRepository: SettingsRepository(prefs),
        networkStatusService: null,
        enabled: false,
      );
      followedTagsDb.close();
      viewHistoryDb.close();
      userSignalStore.dispose();
      downloadRecordStore.close();
      apiClient.close(force: true);
      channels.dispose();
      HttpOverrides.global = prevHttpOverrides;
      await tester.binding.setSurfaceSize(null);
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.resetPadding();
      tester.view.resetViewInsets();
      tester.view.resetViewPadding();
      tester.view.resetSystemGestureInsets();
    });

    return harness;
  }

  static void _seedDefaultWorld(FakeE621Server fakeServer) {
    for (final host in ['e926.net', 'e621.net']) {
      final w = fakeServer.worldFor(host);
      w.seedUser(
        id: 42,
        username: 'alice',
        apiKey: 'secret_key',
        level: 20,
        hasMail: false,
      );
      w.seedPosts([
        FakeFixtures.extendedPost(
          id: 203,
          host: 'https://$host',
          rating: 's',
          fileExt: 'png',
          scoreUp: 80,
          scoreDown: -2,
          favCount: 25,
          generalTags: ['solo', 'outdoor', 'smiling'],
          speciesTags: ['fox'],
          artistTags: ['artist_one'],
          hasNotes: true,
        ),
        FakeFixtures.extendedPost(
          id: 202,
          host: 'https://$host',
          rating: 's',
          fileExt: 'jpg',
          scoreUp: 45,
          scoreDown: -1,
          favCount: 15,
          generalTags: ['forest', 'daylight'],
          speciesTags: ['wolf'],
          artistTags: ['artist_two'],
        ),
        FakeFixtures.extendedPost(
          id: 201,
          host: 'https://$host',
          rating: 's',
          fileExt: 'png',
          scoreUp: 54,
          scoreDown: -4,
          favCount: 12,
          generalTags: ['solo', 'forest'],
          speciesTags: ['fox'],
          artistTags: ['sample_artist'],
          poolIds: [55],
        ),
      ]);
      w.autocompleteSuggestions.addAll([
        FakeFixtures.tagAutocomplete(id: 1, name: 'fox_tail', postCount: 540),
        FakeFixtures.tagAutocomplete(id: 2, name: 'fox', postCount: 12000),
        FakeFixtures.tagAutocomplete(id: 3, name: 'forest', postCount: 4300),
      ]);
      w.notesById[1] = FakeFixtures.note(
        id: 1,
        postId: 203,
        body: 'Hello [b]note[/b]!',
      );
      w.commentsById[1] = FakeFixtures.comment(
        id: 1,
        postId: 203,
        creatorId: 99,
        creatorName: 'bob',
        body: 'Lovely [i]shading[/i]!',
        score: 4,
      );
      w.poolsById[55] = FakeFixtures.pool(
        id: 55,
        name: 'Comic_Series',
        postIds: [201, 202],
      );
      w.postSetsById[10] = FakeFixtures.postSet(
        id: 10,
        name: 'Favorites Collection',
        shortname: 'fav_collection',
        postIds: [201],
      );
      w.forumTopicsById[1] = FakeFixtures.forumTopic(
        id: 1,
        title: 'Site Updates Thread',
      );
      w.forumPostsById[1] = FakeFixtures.forumPost(
        id: 1,
        topicId: 1,
        body: '[quote]Welcome[/quote]\n[spoiler]Hidden details[/spoiler]',
      );
      w.wikiPagesByTitle['fox'] = FakeFixtures.wikiPage(
        id: 1,
        title: 'fox',
        body: 'A canine species. See [[wolf]] for related posts.',
        featuredPosts: [201],
      );
      w.wikiPagesByTitle['wolf'] = FakeFixtures.wikiPage(
        id: 2,
        title: 'wolf',
        body: 'Another canine species.',
        featuredPosts: [202],
      );
      w.tagsByName['fox'] = FakeFixtures.tagInfo(
        id: 10,
        name: 'fox',
        category: 5,
        postCount: 12000,
      );
      w.tagsByName['sample_artist'] = FakeFixtures.tagInfo(
        id: 11,
        name: 'sample_artist',
        category: 1,
        postCount: 250,
      );
    }
  }

  /// Pre-activates an account in [AccountRepository] and loads Shell-mode repos.
  Future<void> seedActiveAccount({
    String host = 'https://e926.net',
    String? username,
    String? apiKey,
  }) async {
    await accountRepository.load();
    await settingsRepository.load();
    await accountRepository.saveAndActivate(
      host: host,
      username: username,
      apiKey: apiKey,
    );
  }

  Widget _wrapWithTextScaler(Widget child, TextScaler? textScaler) {
    if (textScaler == null) return child;
    return Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: textScaler),
        child: child,
      ),
    );
  }

  Future<void> _applyLaunchViewport(
    WidgetTester tester,
    Size? surfaceSize,
  ) async {
    if (surfaceSize == null) return;
    await tester.binding.setSurfaceSize(null);
    tester.view.physicalSize = surfaceSize * tester.view.devicePixelRatio;
  }

  /// Populates realistic items across all secondary and R4 listing endpoints
  /// on both `e926.net` and `e621.net` without modifying `_seedDefaultWorld`.
  void seedAllListings({String username = 'alice'}) {
    server.e926.seedListings(username: username);
    server.e621.seedListings(username: username);
  }

  /// Launches the full [E305App] widget tree.
  Future<void> launchApp(
    WidgetTester tester, {
    bool enableOnboardingGuides = false,
    bool enableFeedPreloading = false,
    TextScaler? textScaler,
    ThemeMode? themeMode,
    bool useAmoledDark = false,
    Size? surfaceSize,
  }) async {
    await _applyLaunchViewport(tester, surfaceSize);
    if (themeMode != null || useAmoledDark) {
      await settingsRepository.load();
      if (themeMode != null) {
        await settingsRepository.setThemeMode(switch (themeMode) {
          ThemeMode.system => AppThemeMode.system,
          ThemeMode.light => AppThemeMode.light,
          ThemeMode.dark => AppThemeMode.dark,
        });
      }
      if (useAmoledDark) {
        await settingsRepository.unlockSupporter(source: 'e2e_test');
        await settingsRepository.setUseAmoledDark(true);
      }
    }
    await tester.pumpWidget(
      _wrapWithTextScaler(
        E305App(
          sharedPreferences: prefs,
          apiClient: apiClient,
          tagDatabaseRepository: tagDatabaseRepository,
          followedTagsDatabase: followedTagsDb,
          viewHistoryDatabase: viewHistoryDb,
          userSignalStore: userSignalStore,
          downloadRecordStore: downloadRecordStore,
          storageService: storageService,
          networkStatusService: networkStatusService,
          enableAutoTagSync: false,
          enableFeedPreloading: enableFeedPreloading,
          enableOnboardingGuides: enableOnboardingGuides,
          autocompleteDebounce: Duration.zero,
        ),
        textScaler,
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Launches [SearchScreen] directly inside a `MaterialApp` shell with
  /// customizable dependencies (`videoPlayerBuilder`, `blacklistRepository`,
  /// `permissionsController`, `backupService`, etc.).
  Future<void> launchSearchScreen(
    WidgetTester tester, {
    BlacklistRepository? blacklistRepository,
    UserPermissionsController? permissionsController,
    PostVideoPlayerBuilder? videoPlayerBuilder,
    BackupService? backupService,
    PostDownloadService? downloadService,
    PostDownloadQueue? postDownloadQueue,
    bool enableFeedPreloading = false,
    ThemeData? theme,
    ThemeData? darkTheme,
    ThemeMode? themeMode,
    bool useAmoledDark = false,
    AppThemePalette? palette,
    TextScaler? textScaler,
    Size? surfaceSize,
  }) async {
    await _applyLaunchViewport(tester, surfaceSize);
    await accountRepository.load();
    await settingsRepository.load();
    final effectiveThemeMode =
        themeMode ?? (useAmoledDark ? ThemeMode.dark : null);
    if (effectiveThemeMode != null) {
      await settingsRepository.setThemeMode(switch (effectiveThemeMode) {
        ThemeMode.system => AppThemeMode.system,
        ThemeMode.light => AppThemeMode.light,
        ThemeMode.dark => AppThemeMode.dark,
      });
    }
    if (accountRepository.activeAccount == null) {
      await accountRepository.saveAndActivate(host: 'https://e926.net');
    }
    if (blacklistRepository != null) {
      _blacklistRepository = blacklistRepository;
    }
    if (permissionsController != null) {
      _permissionsController = permissionsController;
    }
    if (backupService != null) {
      _backupService = backupService;
    }
    await this.blacklistRepository.load(
      account: accountRepository.activeAccount,
    );
    await tester.runAsync(() => followedTagsRepository.loadTags());

    final tagAutocomplete = TagAutocompleteService(
      apiClient: apiClient,
      tagDatabaseRepository: tagDatabaseRepository,
    );
    final resolvedDownloadService =
        downloadService ??
        DefaultPostDownloadService(
          settingsRepository: settingsRepository,
          accountRepository: accountRepository,
          storageService: storageService,
          downloadRecordStore: downloadRecordStore,
        );
    final resolvedQueue =
        postDownloadQueue ??
        PostDownloadQueue(
          downloadService: resolvedDownloadService,
          prefs: prefs,
        );
    final metadataUpdater = DownloadMetadataUpdater(
      accountRepository: accountRepository,
      settingsRepository: settingsRepository,
      apiClient: apiClient,
      storageService: storageService,
      downloadRecordStore: downloadRecordStore,
    );
    final appKey = UniqueKey();

    await tester.pumpWidget(
      _wrapWithTextScaler(
        ListenableBuilder(
          key: appKey,
          listenable: settingsRepository,
          builder: (context, _) {
            final settings = settingsRepository.settings;
            final effectivePalette = palette ?? settings.effectiveThemePalette;
            final effectiveAmoled =
                useAmoledDark || settings.effectiveUseAmoledDark;
            final mode = switch (settings.themeMode) {
              AppThemeMode.system => ThemeMode.system,
              AppThemeMode.light => ThemeMode.light,
              AppThemeMode.dark => ThemeMode.dark,
            };
            return MaterialApp(
              theme:
                  theme ??
                  buildAppTheme(
                    brightness: Brightness.light,
                    palette: effectivePalette,
                  ),
              darkTheme:
                  darkTheme ??
                  buildAppTheme(
                    brightness: Brightness.dark,
                    palette: effectivePalette,
                    useAmoledDark: effectiveAmoled,
                  ),
              themeMode: mode,
              home: SearchScreen(
                accountRepository: accountRepository,
                settingsRepository: settingsRepository,
                apiClient: apiClient,
                autocompleteDebounce: Duration.zero,
                permissionsController: this.permissionsController,
                tagDatabaseRepository: tagDatabaseRepository,
                tagAutocompleteService: tagAutocomplete,
                followedTagsRepository: followedTagsRepository,
                viewHistoryRepository: viewHistoryRepository,
                networkStatusService: networkStatusService,
                imageCacheService: imageCacheService,
                enableFeedPreloading: enableFeedPreloading,
                enableOnboardingGuides: false,
                storageService: storageService,
                downloadService: resolvedDownloadService,
                postDownloadQueue: resolvedQueue,
                downloadMetadataUpdater: metadataUpdater,
                backupService: this.backupService,
                blacklistRepository: this.blacklistRepository,
                userSignalStore: userSignalStore,
                feedEngine: feedEngine,
                videoPlayerBuilder: videoPlayerBuilder,
              ),
            );
          },
        ),
        textScaler,
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Launches any target screen inside a `MaterialApp`.
  Future<void> launchScreen(
    WidgetTester tester,
    Widget screen, {
    ThemeData? theme,
    ThemeData? darkTheme,
    ThemeMode? themeMode,
    bool useAmoledDark = false,
    AppThemePalette palette = AppThemePalette.defaultBlue,
    TextScaler? textScaler,
    Size? surfaceSize,
  }) async {
    await _applyLaunchViewport(tester, surfaceSize);
    final effectiveThemeMode =
        themeMode ?? (theme != null ? ThemeMode.light : ThemeMode.dark);
    await tester.pumpWidget(
      _wrapWithTextScaler(
        MaterialApp(
          key: ValueKey<int>(identityHashCode(screen)),
          theme:
              theme ??
              buildAppTheme(
                brightness: Brightness.light,
                palette: palette,
              ),
          darkTheme:
              darkTheme ??
              buildAppTheme(
                brightness: Brightness.dark,
                palette: palette,
                useAmoledDark: useAmoledDark,
              ),
          themeMode: effectiveThemeMode,
          home: screen,
        ),
        textScaler,
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Resizes the test viewport dynamically (e.g. narrow 340dp or tablet 1024dp).
  Future<void> setSurfaceSize(WidgetTester tester, Size size) async {
    await tester.binding.setSurfaceSize(null);
    tester.view.physicalSize = size * tester.view.devicePixelRatio;
    await tester.pumpAndSettle();
  }

  /// Completes first-run onboarding as anonymous user.
  Future<void> browseAnonymously(
    WidgetTester tester, {
    String? host,
  }) async {
    if (host != null) {
      await tester.enterText(
        find.byKey(const ValueKey('site_url_field')),
        host,
      );
      await tester.pump();
    }
    await tester.tap(find.byKey(const ValueKey('browse_anonymous_button')));
    await tester.pumpAndSettle();
  }

  /// Completes first-run onboarding as a signed-in user.
  Future<void> signInFromSetup(
    WidgetTester tester, {
    String host = 'e621.net',
    String username = 'alice',
    String apiKey = 'secret_key',
  }) async {
    await tester.enterText(find.byKey(const ValueKey('site_url_field')), host);
    await tester.enterText(
      find.byKey(const ValueKey('username_field')),
      username,
    );
    await tester.enterText(
      find.byKey(const ValueKey('api_key_field')),
      apiKey,
    );
    await tester.tap(find.byKey(const ValueKey('sign_in_button')));
    await tester.pumpAndSettle();
  }

  /// Taps a [PostGridTile] at [index], waiting out [kDoubleTapTimeout].
  Future<void> tapGridPostAt(WidgetTester tester, int index) async {
    final tile = find.byType(PostGridTile).at(index);
    await tester.ensureVisible(tile);
    await tester.tap(tile);
    await tester.pump(kDoubleTapTimeout);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
  }

  /// Opens the navigation drawer via the SearchBar menu button.
  Future<void> openDrawer(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
    await tester.pumpAndSettle();
  }

  /// Returns a [Finder] for the drawer item matching [storageKey], handling
  /// both `NavigationDrawerDestination` feed items and `_buildDrawerTile` items.
  Finder findDrawerItem(String storageKey) {
    if (storageKey == 'upload_post') {
      return find.byKey(const ValueKey('drawer_upload_post_tile'));
    }
    const feedKeys = {
      'search',
      'feed',
      'hot',
      'favorites',
      'followed_tags',
      'history',
      'pending',
      'modqueue',
    };
    if (feedKeys.contains(storageKey)) {
      final info = AppSectionRegistry.byStorageKey(storageKey);
      if (info != null) {
        return find.descendant(
          of: find.byType(NavigationDrawer),
          matching: find.text(info.title),
        );
      }
    }
    return find.byKey(ValueKey('drawer_section_$storageKey'));
  }

  /// Opens the drawer and taps the section with [storageKey].
  Future<void> navigateDrawerSection(
    WidgetTester tester,
    String storageKey,
  ) async {
    await openDrawer(tester);
    final target = findDrawerItem(storageKey);
    final drawerScrollable = find.descendant(
      of: find.byType(NavigationDrawer),
      matching: find.byType(Scrollable),
    );
    if (drawerScrollable.evaluate().isNotEmpty) {
      if (target.hitTestable().evaluate().isEmpty) {
        final scrollableState = tester.state<ScrollableState>(
          drawerScrollable.first,
        );
        if (scrollableState.position.pixels > 0) {
          scrollableState.position.jumpTo(0);
          await tester.pumpAndSettle();
        }
      }
      await tester.scrollUntilVisible(
        target,
        150,
        scrollable: drawerScrollable.first,
      );
    }
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  /// Opens Settings from the drawer.
  Future<void> openSettings(WidgetTester tester) async {
    await navigateDrawerSection(tester, 'settings');
  }

  /// Submits a tag query in [SearchBar].
  Future<void> searchTags(WidgetTester tester, String query) async {
    final input = find.byKey(const ValueKey('search_bar_input'));
    await tester.enterText(input, query);
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
  }

  /// Opens a hidden Site Map listing via Search Quick-Jump (`SectionQuickJumpPanel`).
  Future<void> navigateViaQuickJump(
    WidgetTester tester,
    String query,
    String storageKey,
  ) async {
    final input = find.byKey(const ValueKey('search_bar_input'));
    await tester.tap(input);
    await tester.pumpAndSettle();
    await tester.enterText(input, query);
    await tester.pumpAndSettle();
    final item = find.byKey(ValueKey('quick_jump_$storageKey'));
    await tester.ensureVisible(item);
    await tester.tap(item);
    await tester.pumpAndSettle();
  }
}
