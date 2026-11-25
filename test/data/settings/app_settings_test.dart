import 'package:e305/data/dtext/markdown_to_dtext.dart';
import 'package:e305/data/navigation/app_sections.dart';
import 'package:e305/data/security/secure_secret_store.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test(
    'AppSettings resolves 2 columns by default on phone widths and honors override',
    () {
      const autoSettings = AppSettings();
      expect(autoSettings.resolveColumns(390), 2);
      expect(autoSettings.resolveColumns(720), 3);
      expect(autoSettings.resolveColumns(1000), 4);
      expect(autoSettings.resolveColumns(1400), 5);

      const fixedOne = AppSettings(gridColumns: 1);
      expect(fixedOne.resolveColumns(390), 1);

      const fixedThree = AppSettings(gridColumns: 3);
      expect(fixedThree.resolveColumns(390), 3);
    },
  );

  test(
    'SettingsRepository persists gridColumns, resolution settings, and useDynamicColor',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = SettingsRepository(prefs);
      await repo.load();
      expect(repo.settings.gridColumns, isNull);
      expect(repo.settings.themeMode, AppThemeMode.system);
      expect(repo.settings.useDynamicColor, isTrue);
      expect(repo.settings.gridResolution, ImageResolution.preview);
      expect(repo.settings.viewerResolution, ImageResolution.sample);
      expect(repo.settings.mobileGridResolution, ImageResolution.preview);
      expect(repo.settings.mobileViewerResolution, ImageResolution.sample);
      expect(repo.settings.preloadImagesOnWifi, isTrue);
      expect(repo.settings.preloadImagesOnMobileData, isFalse);
      expect(repo.settings.preloadViewerResolutionOnWifi, isFalse);
      expect(repo.settings.preloadViewerResolutionOnMobileData, isFalse);
      expect(repo.settings.tagDbWifiOnly, isTrue);
      expect(repo.settings.postsPerPage, AppSettings.defaultPostsPerPage);
      expect(AppSettings.defaultPostsPerPage, 100);
      expect(repo.settings.upvoteOnFavorite, isFalse);
      expect(repo.settings.doubleTapAction, DoubleTapAction.favorite);
      expect(repo.settings.hasAcknowledgedUploadGuidelines, isFalse);

      await repo.setGridColumns(4);
      await repo.setThemeMode(AppThemeMode.dark);
      await repo.setUseDynamicColor(false);
      await repo.setGridResolution(ImageResolution.sample);
      await repo.setViewerResolution(ImageResolution.full);
      await repo.setMobileGridResolution(ImageResolution.preview);
      await repo.setMobileViewerResolution(ImageResolution.preview);
      await repo.setPreloadImagesOnWifi(false);
      await repo.setPreloadImagesOnMobileData(true);
      await repo.setPreloadViewerResolutionOnWifi(true);
      await repo.setPreloadViewerResolutionOnMobileData(true);
      await repo.setTagDbWifiOnly(false);
      await repo.setPostsPerPage(160);
      await repo.setUpvoteOnFavorite(true);
      await repo.setDoubleTapAction(DoubleTapAction.download);
      await repo.setHasAcknowledgedUploadGuidelines(true);

      final reloaded = SettingsRepository(prefs);
      await reloaded.load();
      expect(reloaded.settings.gridColumns, 4);
      expect(reloaded.settings.themeMode, AppThemeMode.dark);
      expect(reloaded.settings.useDynamicColor, isFalse);
      expect(reloaded.settings.gridResolution, ImageResolution.sample);
      expect(reloaded.settings.viewerResolution, ImageResolution.full);
      expect(reloaded.settings.mobileGridResolution, ImageResolution.preview);
      expect(reloaded.settings.mobileViewerResolution, ImageResolution.preview);
      expect(reloaded.settings.preloadImagesOnWifi, isFalse);
      expect(reloaded.settings.preloadImagesOnMobileData, isTrue);
      expect(reloaded.settings.preloadViewerResolutionOnWifi, isTrue);
      expect(reloaded.settings.preloadViewerResolutionOnMobileData, isTrue);
      expect(reloaded.settings.tagDbWifiOnly, isFalse);
      expect(reloaded.settings.postsPerPage, 160);
      expect(reloaded.settings.upvoteOnFavorite, isTrue);
      expect(reloaded.settings.doubleTapAction, DoubleTapAction.download);
      expect(reloaded.settings.hasAcknowledgedUploadGuidelines, isTrue);

      final exported = reloaded.settings.toJson();
      expect(exported['hasAcknowledgedUploadGuidelines'], isTrue);
      await reloaded.setHasAcknowledgedUploadGuidelines(false);
      expect(reloaded.settings.hasAcknowledgedUploadGuidelines, isFalse);
      await reloaded.restoreFromJson(exported);
      expect(reloaded.settings.hasAcknowledgedUploadGuidelines, isTrue);

      // Network-aware resolution and preload helpers select Wi-Fi vs mobile settings.
      expect(
        reloaded.settings.effectiveGridResolution(isMobileData: false),
        ImageResolution.sample,
      );
      expect(
        reloaded.settings.effectiveGridResolution(isMobileData: true),
        ImageResolution.preview,
      );
      expect(
        reloaded.settings.effectiveViewerResolution(isMobileData: false),
        ImageResolution.full,
      );
      expect(
        reloaded.settings.effectiveViewerResolution(isMobileData: true),
        ImageResolution.preview,
      );
      expect(
        reloaded.settings.shouldPreloadImages(isMobileData: false),
        isFalse,
      );
      expect(
        reloaded.settings.shouldPreloadImages(isMobileData: true),
        isTrue,
      );
      // Viewer preloading also requires main preloading to be enabled.
      expect(
        reloaded.settings.shouldPreloadViewerImages(isMobileData: false),
        isFalse,
      );
      expect(
        reloaded.settings.shouldPreloadViewerImages(isMobileData: true),
        isTrue,
      );

      // Clamping protects against values outside e621's 1..320 limit.
      await reloaded.setPostsPerPage(0);
      expect(reloaded.settings.postsPerPage, 1);
      await reloaded.setPostsPerPage(999);
      expect(reloaded.settings.postsPerPage, 320);

      await reloaded.setGridColumns(1);
      expect(reloaded.settings.gridColumns, 1);

      await reloaded.setImageCacheMaxSizeMb(5120);
      expect(reloaded.settings.imageCacheMaxSizeMb, 5120);
      await reloaded.setImageCacheMaxSizeMb(1);
      expect(
        reloaded.settings.imageCacheMaxSizeMb,
        AppSettings.minImageCacheMaxSizeMb,
      );
      await reloaded.setImageCacheMaxSizeMb(999999);
      expect(
        reloaded.settings.imageCacheMaxSizeMb,
        AppSettings.maxImageCacheMaxSizeMb,
      );

      await reloaded.setGridColumns(null);
      expect(reloaded.settings.gridColumns, isNull);
    },
  );

  test('buildAppTheme configures Material 3 Expressive themes cleanly', () {
    final light = buildAppTheme(brightness: Brightness.light);
    final dark = buildAppTheme(brightness: Brightness.dark);
    expect(light.useMaterial3, isTrue);
    expect(dark.colorScheme.brightness, Brightness.dark);
    // ignore: deprecated_member_use
    expect(light.progressIndicatorTheme.year2023, isFalse);
    // ignore: deprecated_member_use
    expect(light.sliderTheme.year2023, isFalse);
    expect(light.iconButtonTheme.variant, StyleVariant.material3Expressive);
    expect(light.elevatedButtonTheme.variant, StyleVariant.material3Expressive);
  });

  test(
    'drawerVisibilityOverrides persists, round-trips through JSON backup, resets, and survives corrupt storage',
    () async {
      SharedPreferences.setMockInitialValues({
        SettingsRepository.drawerVisibilityOverridesKey: '{not valid json',
      });
      final prefs = await SharedPreferences.getInstance();
      final repo = SettingsRepository(prefs);
      await repo.load();

      // Corrupt JSON falls back cleanly to defaults.
      expect(repo.settings.drawerVisibilityOverrides, isEmpty);
      expect(
        repo.settings.isSectionVisibleInDrawer(
          AppSectionRegistry.byId(AppSectionId.dmails),
        ),
        isFalse,
      );
      expect(
        repo.settings.isSectionVisibleInDrawer(
          AppSectionRegistry.byId(AppSectionId.hot),
        ),
        isTrue,
      );

      // Pin DMails and hide Hot.
      await repo.setDrawerSectionVisible('dmails', true);
      await repo.setDrawerSectionVisible('hot', false);
      expect(
        repo.settings.isSectionVisibleInDrawer(
          AppSectionRegistry.byId(AppSectionId.dmails),
        ),
        isTrue,
      );
      expect(
        repo.settings.isSectionVisibleInDrawer(
          AppSectionRegistry.byId(AppSectionId.hot),
        ),
        isFalse,
      );

      // Reload persists overrides.
      final reloaded = SettingsRepository(prefs);
      await reloaded.load();
      expect(reloaded.settings.drawerVisibilityOverrides, {
        'dmails': true,
        'hot': false,
      });

      // Backup JSON round-trip preserves overrides.
      final exported = reloaded.settings.toJson();
      await reloaded.resetDrawerVisibility();
      expect(reloaded.settings.drawerVisibilityOverrides, isEmpty);

      await reloaded.restoreFromJson(exported);
      expect(reloaded.settings.drawerVisibilityOverrides, {
        'dmails': true,
        'hot': false,
      });
    },
  );

  test(
    'SettingsRepository setters guard equal values and dispose clears DTextInputPreferences callback',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = SettingsRepository(prefs);
      await repo.load();

      var notifications = 0;
      repo.addListener(() => notifications++);

      // Setting identical values must NOT notify listeners.
      await repo.setThemeMode(repo.settings.themeMode);
      await repo.setUseDynamicColor(repo.settings.useDynamicColor);
      await repo.setPostsPerPage(repo.settings.postsPerPage);
      await repo.setAiConfidenceThreshold(repo.settings.aiConfidenceThreshold);
      await repo.setAiMaxSuggestedTags(repo.settings.aiMaxSuggestedTags);
      await repo.setGridColumns(null);
      expect(notifications, 0);

      // Setting a distinct value notifies exactly once, and repeating it notifies 0 times.
      await repo.setAiConfidenceThreshold(0.5);
      expect(notifications, 1);
      await repo.setAiConfidenceThreshold(0.5);
      expect(notifications, 1);

      // dispose() clears DTextInputPreferences.onPreferenceChanged when owned.
      expect(DTextInputPreferences.onPreferenceChanged, isNotNull);
      repo.dispose();
      expect(DTextInputPreferences.onPreferenceChanged, isNull);
    },
  );

  group('SettingsRepository AI secret storage & URL validation', () {
    const channel = MethodChannel('org.snuffyslime.e305/secure_storage_settings_test');

    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('stores AI secrets in SecureSecretStore, migrates legacy keys, and clears on empty', () async {
      SharedPreferences.setMockInitialValues({
        'e305.settings.ai_hf_token.v1': 'hf_legacy_tok',
        'e305.settings.ai_gemini_api_key.v1': 'AIzaLegacyKey',
        'e305.settings.ai_claude_api_key.v1': 'sk-ant-legacy',
        'e305.settings.ai_openai_api_key.v1': 'sk-openai-legacy',
      });
      final prefs = await SharedPreferences.getInstance();
      final nativeSecrets = <String, String>{};
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            final args = call.arguments as Map<Object?, Object?>?;
            final key = args?['key'] as String?;
            switch (call.method) {
              case 'read':
                return nativeSecrets[key];
              case 'write':
                nativeSecrets[key!] = args!['value'] as String;
                return null;
              case 'delete':
                nativeSecrets.remove(key);
                return null;
              case 'deleteAll':
                nativeSecrets.clear();
                return null;
            }
            return null;
          });

      final store = SecureSecretStore(
        channel: channel,
        prefs: prefs,
        nativeSupportedOverride: true,
      );
      final repo = SettingsRepository(prefs, secretStore: store);
      await repo.load();

      expect(repo.settings.aiHuggingFaceToken, 'hf_legacy_tok');
      expect(repo.settings.geminiApiKey, 'AIzaLegacyKey');
      expect(repo.settings.claudeApiKey, 'sk-ant-legacy');
      expect(repo.settings.openaiApiKey, 'sk-openai-legacy');

      // Legacy plaintext keys scrubbed from SharedPreferences.
      expect(prefs.getString('e305.settings.ai_hf_token.v1'), isNull);
      expect(prefs.getString('e305.settings.ai_gemini_api_key.v1'), isNull);
      expect(prefs.getString('e305.settings.ai_claude_api_key.v1'), isNull);
      expect(prefs.getString('e305.settings.ai_openai_api_key.v1'), isNull);
      expect(nativeSecrets.values, containsAll([
        'hf_legacy_tok',
        'AIzaLegacyKey',
        'sk-ant-legacy',
        'sk-openai-legacy',
      ]));

      // Clearing Gemini key deletes it from SecureSecretStore.
      await repo.setGeminiCloudConfig(apiKey: '');
      expect(repo.settings.geminiApiKey, isNull);
      expect(nativeSecrets.containsKey('settings.ai_gemini_api_key'), isFalse);

      // restoreFromJson preserves existing SecureSecretStore keys when omitted, and writes new ones when present.
      await repo.restoreFromJson({'claudeApiKey': null, 'geminiApiKey': 'AIzaRestored'});
      expect(repo.settings.claudeApiKey, 'sk-ant-legacy');
      expect(repo.settings.geminiApiKey, 'AIzaRestored');
      expect(prefs.getString('e305.settings.ai_gemini_api_key.v1'), isNull);
    });

    test('validates openaiBaseUrl in setOpenAiConfig and sanitizes in restoreFromJson', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = SettingsRepository(prefs);
      await repo.load();

      await expectLater(
        () => repo.setOpenAiConfig(baseUrl: 'http://evil.example.com/v1'),
        throwsFormatException,
      );
      await repo.setOpenAiConfig(baseUrl: 'http://localhost:11434/v1/');
      expect(repo.settings.openaiBaseUrl, 'http://localhost:11434/v1');

      await repo.restoreFromJson({'openaiBaseUrl': 'http://remote.invalid/v1'});
      expect(repo.settings.openaiBaseUrl, AppSettings.defaultOpenAiBaseUrl);
    });
  });

  group('SearchBarButton defaults & persistence', () {
    test('saveSearch is visible by default while searchMode is hidden', () {
      expect(AppSettings.defaultHiddenSearchBarButtons, {'search_mode'});
      const defaults = AppSettings();
      expect(defaults.hiddenSearchBarButtons, {'search_mode'});
      expect(
        defaults.isSearchBarButtonVisible(SearchBarButton.saveSearch),
        isTrue,
      );
      expect(
        defaults.isSearchBarButtonVisible(SearchBarButton.searchMode),
        isFalse,
      );
      expect(defaults.isSemanticSearchButtonVisible, isFalse);
      expect(
        defaults.isSearchBarButtonVisible(SearchBarButton.filters),
        isTrue,
      );
      expect(
        defaults.isSearchBarButtonVisible(SearchBarButton.refresh),
        isTrue,
      );
      expect(
        defaults.isSearchBarButtonVisible(SearchBarButton.sectionActions),
        isTrue,
      );
      expect(
        defaults.isSearchBarButtonVisible(SearchBarButton.clearSearch),
        isTrue,
      );
    });

    test('SettingsRepository persists, resets, and round-trips hiddenSearchBarButtons', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = SettingsRepository(prefs);
      addTearDown(repo.dispose);
      await repo.load();

      expect(repo.settings.hiddenSearchBarButtons, {'search_mode'});
      expect(
        repo.settings.isSearchBarButtonVisible(SearchBarButton.saveSearch),
        isTrue,
      );

      await repo.setSearchBarButtonVisible(SearchBarButton.saveSearch, false);
      await repo.setSearchBarButtonVisible(SearchBarButton.searchMode, true);

      final reloaded = SettingsRepository(prefs);
      addTearDown(reloaded.dispose);
      await reloaded.load();
      expect(
        reloaded.settings.isSearchBarButtonVisible(SearchBarButton.saveSearch),
        isFalse,
      );
      expect(
        reloaded.settings.isSearchBarButtonVisible(SearchBarButton.searchMode),
        isTrue,
      );

      final exported = reloaded.settings.toJson();
      await reloaded.resetSearchBarButtons();
      expect(reloaded.settings.hiddenSearchBarButtons, {'search_mode'});
      expect(
        reloaded.settings.isSearchBarButtonVisible(SearchBarButton.saveSearch),
        isTrue,
      );
      expect(
        prefs.containsKey(SettingsRepository.hiddenSearchBarButtonsKey),
        isFalse,
      );

      await reloaded.restoreFromJson(exported);
      expect(
        reloaded.settings.isSearchBarButtonVisible(SearchBarButton.saveSearch),
        isFalse,
      );
      expect(
        reloaded.settings.isSearchBarButtonVisible(SearchBarButton.searchMode),
        isTrue,
      );

      await reloaded.restoreFromJson({});
      expect(reloaded.settings.hiddenSearchBarButtons, {'search_mode'});
      expect(
        reloaded.settings.isSearchBarButtonVisible(SearchBarButton.saveSearch),
        isTrue,
      );
    });
  });

  group('videoMuted & VideoPlaybackPreferences persistence', () {
    tearDown(() {
      VideoPlaybackPreferences.onPreferenceChanged = null;
      VideoPlaybackPreferences.isMuted = true;
    });

    test(
      'defaults to muted on fresh install, persists across restarts, syncs bridge, and round-trips JSON',
      () async {
        expect(const AppSettings().videoMuted, isTrue);

        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final repo = SettingsRepository(prefs);
        await repo.load();

        expect(repo.settings.videoMuted, isTrue);
        expect(VideoPlaybackPreferences.isMuted, isTrue);
        expect(VideoPlaybackPreferences.onPreferenceChanged, isNotNull);

        // Equal setter call does not fire listeners.
        var notifications = 0;
        repo.addListener(() => notifications++);
        await repo.setVideoMuted(true);
        expect(notifications, 0);

        // Toggling through VideoPlaybackPreferences bridge persists immediately.
        VideoPlaybackPreferences.setMuted(false);
        await Future<void>.delayed(Duration.zero);
        expect(repo.settings.videoMuted, isFalse);
        expect(VideoPlaybackPreferences.isMuted, isFalse);
        expect(notifications, 1);

        // Reload in a fresh repository simulates app restart.
        final reloaded = SettingsRepository(prefs);
        await reloaded.load();
        expect(reloaded.settings.videoMuted, isFalse);
        expect(VideoPlaybackPreferences.isMuted, isFalse);

        // JSON backup export & restore preserves videoMuted.
        final exported = reloaded.settings.toJson();
        expect(exported['videoMuted'], isFalse);

        await reloaded.setVideoMuted(true);
        expect(reloaded.settings.videoMuted, isTrue);
        expect(VideoPlaybackPreferences.isMuted, isTrue);

        await reloaded.restoreFromJson(exported);
        expect(reloaded.settings.videoMuted, isFalse);
        expect(VideoPlaybackPreferences.isMuted, isFalse);

        // Older backups lacking `videoMuted` default safely to muted (`true`).
        await reloaded.restoreFromJson({});
        expect(reloaded.settings.videoMuted, isTrue);
        expect(VideoPlaybackPreferences.isMuted, isTrue);

        // dispose() clears callback only for the owning repository.
        repo.dispose();
        expect(VideoPlaybackPreferences.onPreferenceChanged, isNotNull);
        reloaded.dispose();
        expect(VideoPlaybackPreferences.onPreferenceChanged, isNull);
      },
    );

    test(
      'Data saver disables page preloading, viewer-resolution preloading, and Post View adjacent preloading',
      () {
        const defaultSettings = AppSettings(
          preloadImagesOnWifi: true,
          preloadViewerResolutionOnWifi: true,
          preloadImagesOnMobileData: true,
          preloadViewerResolutionOnMobileData: true,
          lowDataWifiGrid: false,
          lowDataMobileGrid: false,
        );
        expect(defaultSettings.shouldPreloadImages(isMobileData: false), isTrue);
        expect(
          defaultSettings.shouldPreloadViewerImages(isMobileData: false),
          isTrue,
        );
        expect(
          defaultSettings.shouldPreloadAdjacentViewerPosts(isMobileData: false),
          isTrue,
        );

        final wifiSaver = defaultSettings.copyWith(lowDataWifiGrid: true);
        expect(wifiSaver.shouldPreloadImages(isMobileData: false), isFalse);
        expect(
          wifiSaver.shouldPreloadViewerImages(isMobileData: false),
          isFalse,
        );
        expect(
          wifiSaver.shouldPreloadAdjacentViewerPosts(isMobileData: false),
          isFalse,
        );
        // Mobile data unaffected when only Wi-Fi Data Saver is enabled.
        expect(wifiSaver.shouldPreloadImages(isMobileData: true), isTrue);

        final mobileSaver = defaultSettings.copyWith(lowDataMobileGrid: true);
        expect(mobileSaver.shouldPreloadImages(isMobileData: true), isFalse);
        expect(
          mobileSaver.shouldPreloadViewerImages(isMobileData: true),
          isFalse,
        );
        expect(
          mobileSaver.shouldPreloadAdjacentViewerPosts(isMobileData: true),
          isFalse,
        );
      },
    );
  });
}
