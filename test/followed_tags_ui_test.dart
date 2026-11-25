import 'dart:async';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/followed_tags/followed_tag.dart';
import 'package:e305/data/followed_tags/followed_tags_database.dart';
import 'package:e305/data/followed_tags/followed_tags_repository.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/followed_tags/followed_tags_settings_sheet.dart';
import 'package:e305/ui/listings/activity_listings_screens.dart';
import 'package:e305/ui/listings/discovery_listings_screens.dart';
import 'package:e305/ui/post_viewer/post_viewer_screen.dart';
import 'package:e305/ui/search/search_screen.dart';
import 'package:e305/ui/tags/tag_autocomplete.dart';
import 'package:e305/ui/tags/tag_colored_text_controller.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/expressive_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeApiClient extends E621ApiClient {
  _FakeApiClient()
    : super(rateLimiter: ApiRateLimiter(minInterval: Duration.zero));

  final List<FollowedTag> serverTags = [];
  final List<Map<String, dynamic>> savedSearches = [];
  int nextSubId = 1;
  int nextSavedSearchId = 500;
  Completer<List<SyncedPost>>? pendingSyncCompleter;
  List<PostSummary> postsToReturn = const [];

  @override
  Future<dynamic> getEndpointJson({
    required SiteAccount account,
    required String path,
    Map<String, dynamic>? queryParameters,
    bool requireAuth = false,
    String authErrorMessage = 'Sign in to access this section.',
    CancelToken? cancelToken,
    ApiRequestPriority priority = ApiRequestPriority.normal,
  }) async {
    if (path == '/saved_searches.json') {
      return savedSearches
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
    }
    return const [];
  }

  @override
  Future<dynamic> mutateEndpointJson({
    required SiteAccount account,
    required String method,
    required String path,
    Map<String, dynamic>? queryParameters,
    Object? formData,
    String authErrorMessage = 'Sign in to perform this action.',
    bool followRedirects = true,
    bool acceptRedirectAsSuccess = false,
    CancelToken? cancelToken,
  }) async {
    final upperMethod = method.toUpperCase();
    final fields = formData is Map
        ? Map<String, dynamic>.from(formData)
        : const <String, dynamic>{};
    if (upperMethod == 'POST' && path == '/saved_searches.json') {
      final created = <String, dynamic>{
        'id': nextSavedSearchId++,
        'query': (fields['saved_search[query]'] ?? '').toString(),
        'name': (fields['saved_search[name]'] ?? '').toString(),
        'is_tracked': fields['saved_search[is_tracked]'] == 'true',
        'is_subscription': false,
      };
      savedSearches.add(created);
      return Map<String, dynamic>.from(created);
    }
    final match = RegExp(r'^/saved_searches/(\d+)\.json$').firstMatch(path);
    if (match != null) {
      final id = int.parse(match.group(1)!);
      final idx = savedSearches.indexWhere((s) => s['id'] == id);
      if (upperMethod == 'DELETE') {
        if (idx >= 0) savedSearches.removeAt(idx);
        return null;
      }
      if (upperMethod == 'PATCH' && idx >= 0) {
        final current = savedSearches[idx];
        if (fields.containsKey('saved_search[query]')) {
          current['query'] = (fields['saved_search[query]'] ?? '').toString();
        }
        if (fields.containsKey('saved_search[name]')) {
          current['name'] = (fields['saved_search[name]'] ?? '').toString();
        }
        if (fields.containsKey('saved_search[is_tracked]')) {
          current['is_tracked'] = fields['saved_search[is_tracked]'] == 'true';
        }
        return Map<String, dynamic>.from(current);
      }
    }
    return null;
  }

  @override
  Future<List<PostSummary>> fetchPosts({
    required SiteAccount account,
    String tags = '',
    String page = '1',
    int limit = 40,
    bool lowDataThumbnailMode = false,
    CancelToken? cancelToken,
  }) async {
    return postsToReturn;
  }

  @override
  Future<List<SyncedPost>> fetchPostsExtended({
    required SiteAccount account,
    String tags = '',
    String page = '1',
    int limit = 100,
    CancelToken? cancelToken,
  }) async {
    if (pendingSyncCompleter != null) {
      return pendingSyncCompleter!.future;
    }
    return const [];
  }

  @override
  Future<List<FollowedTag>> fetchTagSubscriptions({
    required SiteAccount account,
    CancelToken? cancelToken,
  }) async {
    final copy = List<FollowedTag>.from(serverTags)
      ..sort((a, b) => a.name.compareTo(b.name));
    return copy;
  }

  @override
  Future<TagSubscriptionCreateResult> subscribeToTags({
    required SiteAccount account,
    required List<String> tagNames,
    CancelToken? cancelToken,
  }) async {
    final added = <FollowedTag>[];
    for (final raw in tagNames) {
      final clean = normalizeFollowedTagName(raw);
      final tag = FollowedTag(
        name: clean,
        category: 1,
        subscriptionId: nextSubId++,
      );
      serverTags.add(tag);
      added.add(tag);
    }
    return TagSubscriptionCreateResult(added: added, skipped: const []);
  }

  @override
  Future<void> unsubscribeFromTag({
    required SiteAccount account,
    required int subscriptionId,
    CancelToken? cancelToken,
  }) async {
    serverTags.removeWhere((t) => t.subscriptionId == subscriptionId);
  }

  @override
  Future<PostDetail> fetchPostDetail({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async {
    return PostDetail.fromJson({
      'id': postId,
      'created_at': '2026-11-20T00:00:00Z',
      'rating': 's',
      'description': '',
      'uploader_id': 1,
      'files': {
        'meta': {'ext': 'png', 'size': 123456, 'md5': 'abc'},
        'original': {'width': 800, 'height': 600},
      },
      'stats': {
        'score': {'up': 10, 'down': 0, 'total': 10},
        'fav_count': 5,
        'is_favorited': false,
      },
      'tags': {
        'artist': ['cool_artist'],
        'species': ['fox'],
        'general': ['solo'],
      },
      'sources': const [],
      'pools': const [],
    });
  }
}

PostSummary _samplePost(int id) => PostSummary(
  id: id,
  fileExt: 'png',
  width: 800,
  height: 600,
  duration: null,
  previewUrl: null,
  previewWebp: null,
  sampleUrl: null,
  fileUrl: null,
  score: 12,
  favCount: 4,
  isFavorited: false,
  rating: 's',
);

void main() {
  testWidgets(
    'FollowedTagsSettingsSheet sorts tags A-Z, shows 500-tag limit banner, and saves presets & custom interval',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      final settings = SettingsRepository(prefs);
      await accounts.saveAndActivate(
        host: 'https://e621.net',
        username: 'alice',
        apiKey: 'secret',
      );
      await settings.load();

      final api = _FakeApiClient();
      final db = FollowedTagsDatabase.inMemory();
      final repo = FollowedTagsRepository(
        accountRepository: accounts,
        settingsRepository: settings,
        apiClient: api,
        database: db,
      );
      await repo.initialize();

      int? scheduledInterval;
      var permissionRequested = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showFollowedTagsSettingsSheet(
                  context: context,
                  settingsRepository: settings,
                  followedTagsRepository: repo,
                  onBackgroundSyncIntervalChanged: (mins) async {
                    scheduledInterval = mins;
                  },
                  onRequestNotificationPermission: () async {
                    permissionRequested = true;
                    return true;
                  },
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // Background sync sits at the top, above the combined Sync mode & add followed tags section.
      final bgSyncTop = tester.getTopLeft(find.text('Background sync')).dy;
      final syncAndAddTop = tester
          .getTopLeft(find.text('Sync mode & add followed tags'))
          .dy;
      expect(bgSyncTop, lessThan(syncAndAddTop));

      // Server official API + Saved Searches limits banner visible by default for signed-in user.
      expect(find.byKey(const ValueKey('followed_server_limit_banner')), findsOneWidget);
      expect(find.textContaining('500 tags limit'), findsOneWidget);
      expect(find.textContaining('Saved Searches'), findsWidgets);

      // Select preset 3 hours (180 min)
      final sync180 = find.byKey(const ValueKey('followed_sync_180'));
      await tester.ensureVisible(sync180);
      await tester.tap(sync180);
      await tester.pumpAndSettle();
      expect(permissionRequested, isTrue);
      expect(scheduledInterval, 180);
      expect(settings.settings.followedTagsSyncIntervalMinutes, 180);

      // Select Custom interval dialog -> switch to Minutes -> validate < 15 fails -> save 90 min
      final syncCustom = find.byKey(const ValueKey('followed_sync_custom'));
      await tester.ensureVisible(syncCustom);
      await tester.tap(syncCustom);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Minutes'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('custom_sync_interval_input')),
        '5',
      );
      await tester.tap(find.byKey(const ValueKey('custom_sync_interval_save')));
      await tester.pumpAndSettle();
      expect(find.textContaining('between 15 minutes'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('custom_sync_interval_input')),
        '90',
      );
      await tester.tap(find.byKey(const ValueKey('custom_sync_interval_save')));
      await tester.pumpAndSettle();
      expect(scheduledInterval, 90);
      expect(find.text('Custom (1h 30m)'), findsOneWidget);

      // Compact box is capped (maxLines: 6) and uses live TagColoredTextController;
      // there is no separate giant chip wrap overflowing the menu.
      final addInput = find.byKey(const ValueKey('followed_tag_add_input'));
      await tester.ensureVisible(addInput);
      final compactField = tester.widget<TextField>(addInput);
      expect(compactField.maxLines, 6);
      expect(compactField.keyboardType, TextInputType.multiline);
      expect(compactField.controller, isA<TagColoredTextController>());
      expect(find.byKey(const ValueKey('followed_tags_list')), findsNothing);

      // Tapping the box expands into the full keyboard-safe tag editor.
      await tester.tap(addInput);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('followed_tags_expanded_editor')),
        findsOneWidget,
      );
      final expandedField = tester.widget<TextField>(
        find.byKey(const ValueKey('followed_tag_add_input')),
      );
      expect(expandedField.expands, isTrue);
      expect(expandedField.maxLines, isNull);

      // Combined rule succeeds in Server mode by saving into Saved Searches!
      await tester.enterText(
        find.byKey(const ValueKey('followed_tag_add_input')),
        'fox paws',
      );
      await tester.tap(find.byKey(const ValueKey('followed_tag_add_button')));
      await tester.pumpAndSettle();
      expect(repo.tags.map((t) => t.name).toList(), ['fox paws']);
      expect(api.savedSearches.length, 1);
      expect(api.savedSearches.first['query'], 'fox paws');

      // Re-open expanded editor & batch-add single tags in Server mode -> sorted A-Z and shown inside the box.
      await tester.ensureVisible(
        find.byKey(const ValueKey('followed_tag_add_input')),
      );
      await tester.tap(find.byKey(const ValueKey('followed_tag_add_input')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('followed_tag_add_input')),
        'zebra_tag\nalpha_tag\nmiddle_tag\n  zebra_tag  \nbeta_tag',
      );
      await tester.tap(find.byKey(const ValueKey('followed_tag_add_button')));
      await tester.pumpAndSettle();

      expect(repo.tags.map((t) => t.name).toList(), [
        'alpha_tag',
        'beta_tag',
        'middle_tag',
        'zebra_tag',
      ]);
      // Returned to collapsed overview with existing tags pre-filled inside the capped box.
      expect(
        find.byKey(const ValueKey('followed_tags_expanded_editor')),
        findsNothing,
      );
      final syncedField = tester.widget<TextField>(
        find.byKey(const ValueKey('followed_tag_add_input')),
      );
      expect(
        syncedField.controller!.text,
        'alpha_tag\nbeta_tag\nmiddle_tag\nzebra_tag',
      );

      // Switch to Local mode -> combined rule "fox paws" also succeeds locally.
      final localChip = find.byKey(const ValueKey('followed_mode_local'));
      await tester.ensureVisible(localChip);
      await tester.tap(localChip);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('followed_server_limit_banner')),
        findsNothing,
      );

      await tester.ensureVisible(
        find.byKey(const ValueKey('followed_tag_add_input')),
      );
      await tester.tap(find.byKey(const ValueKey('followed_tag_add_input')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('followed_tag_add_input')),
        'fox paws\nred_panda',
      );
      await tester.tap(find.byKey(const ValueKey('followed_tag_add_button')));
      await tester.pumpAndSettle();
      expect(repo.tags.map((t) => t.name).toList(), ['fox paws', 'red_panda']);
      final localField = tester.widget<TextField>(
        find.byKey(const ValueKey('followed_tag_add_input')),
      );
      expect(localField.controller!.text, 'fox paws\nred_panda');

      repo.dispose();
      db.close();
    },
  );

  testWidgets(
    'SavedSearchesScreen keeps Edit on subscriptions & e305-managed searches and redirects to Followed Tags',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      await accounts.saveAndActivate(
        host: 'https://e621.net',
        username: 'alice',
        apiKey: 'secret',
      );

      final api = _FakeApiClient()
        ..savedSearches.addAll([
          {
            'id': 1,
            'name': 'subscriptions',
            'query': '',
            'is_tracked': false,
            'is_subscription': true,
            'tag_count': 42,
          },
          {
            'id': 2,
            'name': 'e305_followed_rule_1',
            'query': 'fox paws',
            'is_tracked': false,
            'is_subscription': false,
          },
        ]);

      var openedFollowedTags = false;

      await tester.pumpWidget(
        MaterialApp(
          home: SavedSearchesScreen(
            accountRepository: accounts,
            apiClient: api,
            onOpenFollowedTags: () => openedFollowedTags = true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Edit button is NOT hidden for subscriptions or e305-managed searches.
      final editSub = find.byKey(const ValueKey('saved_search_edit_1'));
      final editManaged = find.byKey(const ValueKey('saved_search_edit_2'));
      expect(editSub, findsOneWidget);
      expect(editManaged, findsOneWidget);

      // Tapping Edit on official subscriptions opens the Followed Tags suggestion dialog.
      await tester.tap(editSub);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('saved_search_followed_redirect_dialog')),
        findsOneWidget,
      );
      expect(find.textContaining('Followed Tags'), findsWidgets);

      // Dismiss and verify managed search also shows the suggestion dialog + quick button works.
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      await tester.tap(editManaged);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('saved_search_followed_redirect_dialog')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('saved_search_go_followed_tags_button')),
      );
      await tester.pumpAndSettle();
      expect(openedFollowedTags, isTrue);
    },
  );

  testWidgets(
    'SearchScreen drawer opens Followed Tags and pull-to-refresh shows sync progress button',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      final settings = SettingsRepository(prefs);
      await accounts.saveAndActivate(
        host: 'https://e621.net',
        username: 'alice',
        apiKey: 'secret',
      );
      await settings.load();

      final api = _FakeApiClient()
        ..serverTags.add(const FollowedTag(name: 'fox', category: 5, subscriptionId: 1))
        ..postsToReturn = [_samplePost(101), _samplePost(100)];
      final db = FollowedTagsDatabase.inMemory();
      final repo = FollowedTagsRepository(
        accountRepository: accounts,
        settingsRepository: settings,
        apiClient: api,
        database: db,
      );
      await repo.initialize();

      await tester.pumpWidget(
        MaterialApp(
          home: SearchScreen(
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
            followedTagsRepository: repo,
            autocompleteDebounce: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open drawer and tap Followed Tags
      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Followed Tags'));
      await tester.pumpAndSettle();

      // Followed Tags settings button visible on Followed Tags page
      expect(find.byKey(const ValueKey('followed_tags_settings_button')), findsOneWidget);

      // Pause extended sync so we can verify the progress button appears on refresh
      api.pendingSyncCompleter = Completer<List<SyncedPost>>();
      await tester.tap(find.byTooltip('Refresh posts'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(
        find.byKey(const ValueKey('followed_sync_progress_button')),
        findsOneWidget,
      );

      // Complete sync cleanly
      api.pendingSyncCompleter!.complete(const []);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('followed_sync_progress_button')),
        findsNothing,
      );

      repo.dispose();
      db.close();
    },
  );

  testWidgets(
    'PostViewerScreen long-press tag menu supports add/remove/exclude search, follow/unfollow, copy, and wiki',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      final settings = SettingsRepository(prefs);
      await accounts.saveAndActivate(
        host: 'https://e621.net',
        username: 'alice',
        apiKey: 'secret',
      );
      await settings.load();

      final api = _FakeApiClient();
      final db = FollowedTagsDatabase.inMemory();
      final repo = FollowedTagsRepository(
        accountRepository: accounts,
        settingsRepository: settings,
        apiClient: api,
        database: db,
      );
      await repo.initialize();

      String? lastUpdatedQuery;
      Uri? launchedWikiUri;

      await tester.pumpWidget(
        MaterialApp(
          home: PostViewerScreen(
            posts: [_samplePost(42)],
            initialIndex: 0,
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
            followedTagsRepository: repo,
            currentSearchQuery: 'fox',
            onSearchQueryChanged: (q) => lastUpdatedQuery = q,
            urlLauncher: (uri) async {
              launchedWikiUri = uri;
              return true;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Scroll down to reveal tags section
      await tester.ensureVisible(find.text('fox').first);
      await tester.pumpAndSettle();

      // 1. Long-press 'fox' (already in currentSearchQuery) -> shows Remove from search + Follow tag
      await tester.longPress(find.text('fox').first);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('tag_action_remove_from_search')), findsOneWidget);
      expect(find.byKey(const ValueKey('tag_action_exclude_from_search')), findsOneWidget);
      expect(find.byKey(const ValueKey('tag_action_search_only')), findsOneWidget);
      expect(find.byKey(const ValueKey('tag_action_follow')), findsOneWidget);
      expect(find.byKey(const ValueKey('tag_action_copy')), findsOneWidget);
      expect(find.byKey(const ValueKey('tag_action_open_wiki')), findsOneWidget);

      // Tap Follow tag
      await tester.tap(find.byKey(const ValueKey('tag_action_follow')));
      await tester.pumpAndSettle();
      expect(repo.isFollowing('fox'), isTrue);

      // 2. Long-press 'fox' again -> now shows Unfollow tag; tap Remove from search
      await tester.ensureVisible(find.text('fox').first);
      await tester.longPress(find.text('fox').first);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('tag_action_unfollow')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('tag_action_remove_from_search')));
      await tester.pumpAndSettle();
      expect(lastUpdatedQuery, '');

      // 3. Long-press 'solo' (not in query) -> shows Add to search; tap Open tag wiki
      await tester.ensureVisible(find.text('solo').first);
      await tester.longPress(find.text('solo').first);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('tag_action_add_to_search')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('tag_action_open_wiki')));
      await tester.pumpAndSettle();
      // Native WikiArticleDetailScreen opens in-app instead of kicking out to browser.
      expect(find.byType(WikiArticleDetailScreen), findsOneWidget);
      expect(launchedWikiUri, isNull);

      repo.dispose();
      db.close();
    },
  );

  testWidgets(
    'FollowedTagsSettingsSheet renders without overflow at 320x640 with 1.3x and 1.5x text scale',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      final settings = SettingsRepository(prefs);
      await accounts.saveAndActivate(host: 'https://e621.net');
      await settings.load();
      await settings.setSearchBarButtonVisible(
        SearchBarButton.searchMode,
        true,
      );

      final api = _FakeApiClient();
      final db = FollowedTagsDatabase.inMemory();
      final repo = FollowedTagsRepository(
        accountRepository: accounts,
        settingsRepository: settings,
        apiClient: api,
        database: db,
      );
      await repo.initialize();
      addTearDown(() {
        repo.dispose();
        db.close();
      });
      final autocomplete = TagAutocompleteService(apiClient: api);

      for (final scale in [1.3, 1.5]) {
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('followed_tags_narrow_$scale'),
            home: MediaQuery(
              data: MediaQueryData(
                size: const Size(320, 640),
                textScaler: TextScaler.linear(scale),
              ),
              child: Scaffold(
                body: Builder(
                  builder: (context) => Center(
                    child: ElevatedButton(
                      onPressed: () => showFollowedTagsSettingsSheet(
                        context: context,
                        settingsRepository: settings,
                        followedTagsRepository: repo,
                        tagAutocompleteService: autocomplete,
                      ),
                      child: const Text('Open'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        expect(find.text('Followed Tags'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('followed_tag_semantic_search_button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('followed_tag_add_button')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        await tester.tap(
          find.byKey(const ValueKey('followed_settings_close_button')),
        );
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets(
    'FollowedTagsSettingsSheet renders across Light, Dark, and AMOLED at 320x568 @ 2.0x with ExpressiveHeaderBar, ExpressiveBannerCard, and zero ElevatedButton',
    (tester) async {
      final themes = <(String, ThemeData)>[
        ('light', buildAppTheme(brightness: Brightness.light)),
        ('dark', buildAppTheme(brightness: Brightness.dark)),
        (
          'amoled',
          buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
        ),
      ];
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      for (final entry in themes) {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final accounts = AccountRepository(prefs);
        await accounts.saveAndActivate(host: 'https://e621.net');
        final settings = SettingsRepository(prefs);
        await settings.load();
        await settings.setSearchBarButtonVisible(
          SearchBarButton.searchMode,
          true,
        );
        final db = FollowedTagsDatabase.inMemory();
        final api = E621ApiClient(
          dio: Dio(),
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        );
        final repo = FollowedTagsRepository(
          accountRepository: accounts,
          settingsRepository: settings,
          apiClient: api,
          database: db,
        );
        final autocomplete = TagAutocompleteService(apiClient: api);
        await repo.initialize();
        addTearDown(() {
          repo.dispose();
          db.close();
          accounts.dispose();
          settings.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('followed_matrix_${entry.$1}'),
            theme: entry.$2,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                padding: EdgeInsets.fromLTRB(20, 48, 20, 34),
                textScaler: TextScaler.linear(2.0),
              ),
              child: Scaffold(
                body: Builder(
                  builder: (context) => Center(
                    child: FilledButton(
                      onPressed: () => showFollowedTagsSettingsSheet(
                        context: context,
                        settingsRepository: settings,
                        followedTagsRepository: repo,
                        tagAutocompleteService: autocomplete,
                      ),
                      child: const Text('Followed Settings'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Followed Settings'));
        await tester.pumpAndSettle();

        expect(
          tester.takeException(),
          isNull,
          reason: 'FollowedTagsSettingsSheet ${entry.$1} main overflow at 2.0x',
        );
        expect(find.byType(ExpressiveHeaderBar), findsOneWidget);
        expect(find.byType(ExpressiveBannerCard), findsWidgets);
        expect(find.byType(AppSectionHeader), findsWidgets);
        expect(find.byType(ElevatedButton), findsNothing);

        final editAll = find.byKey(
          const ValueKey('followed_tags_edit_all_button'),
        );
        await tester.ensureVisible(editAll);
        await tester.pumpAndSettle();
        await tester.tap(editAll);
        await tester.pumpAndSettle();

        expect(
          tester.takeException(),
          isNull,
          reason: 'FollowedTagsSettingsSheet ${entry.$1} overflow at 2.0x',
        );
        expect(find.byType(ExpressiveHeaderBar), findsOneWidget);
        expect(
          find.byKey(const ValueKey('followed_tag_add_button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('followed_tag_semantic_search_button')),
          findsOneWidget,
        );
        expect(find.byType(ElevatedButton), findsNothing);
      }
    },
  );
}
