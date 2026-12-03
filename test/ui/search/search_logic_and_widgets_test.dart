import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/user_permissions.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/cache/image_cache_service.dart';
import 'package:e305/data/network/network_status_service.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/posts/post_view_cache.dart';
import 'package:e305/data/posts/search_filters.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/data/social/post_comments_api.dart';
import 'package:e305/data/tags/tag_database.dart';
import 'package:e305/data/tags/tag_database_repository.dart';
import 'package:e305/ui/post_viewer/post_viewer_screen.dart';
import 'package:e305/ui/search/filters_sheet.dart';
import 'package:e305/ui/search/justified_post_grid.dart';
import 'package:e305/ui/search/post_grid_tile.dart';
import 'package:e305/ui/search/search_controller.dart';
import 'package:e305/ui/search/search_screen.dart';
import 'package:e305/ui/settings/settings_sheet.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/cached_post_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

class _DynamicStubAdapter implements HttpClientAdapter {
  _DynamicStubAdapter([this.handler]);

  final Future<ResponseBody> Function(RequestOptions options)? handler;
  final Queue<(int, String)> queued = Queue();
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (handler != null) {
      return handler!(options);
    }
    final next = queued.isEmpty ? (200, '[]') : queued.removeFirst();
    return ResponseBody.fromString(
      next.$2,
      next.$1,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

String _postJson(int id, {String ext = 'png'}) => jsonEncode({
  'id': id,
  'file_ext': ext,
  'width': 1600,
  'height': 900,
  'duration': null,
  'preview_url': 'https://static1.e926.net/p/$id.jpg',
  'preview_webp': 'https://static1.e926.net/p/$id.webp',
  'sample_url': null,
  'file_url': null,
  'score': 20,
  'fav_count': 5,
  'is_favorited': false,
  'rating': 's',
});

void main() {
  Future<
    (AccountRepository, SettingsRepository, E621ApiClient, _DynamicStubAdapter)
  >
  createEnv({_DynamicStubAdapter? adapter}) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final accounts = AccountRepository(prefs);
    await accounts.load();
    await accounts.saveAndActivate(host: 'e926.net');
    final settings = SettingsRepository(prefs);
    await settings.load();

    final stub = adapter ?? _DynamicStubAdapter();
    final dio = Dio()..httpClientAdapter = stub;
    final api = E621ApiClient(
      dio: dio,
      rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      retryDelay: Duration.zero,
    );
    return (accounts, settings, api, stub);
  }

  test('PostSearchController defaults to 100 posts/page, steps via keyset paging, and caches visited pages', () async {
    final stub = _DynamicStubAdapter()
      ..queued.add((200, '[${_postJson(500)}, ${_postJson(490)}]'))
      ..queued.add((200, '[${_postJson(480)}]'))
      ..queued.add((200, '[]'));
    final (accounts, _, api, _) = await createEnv(adapter: stub);

    final controller = PostSearchController(
      accountRepository: accounts,
      apiClient: api,
      autocompleteDebounce: Duration.zero,
    );

    expect(controller.pageSize, 100);
    await controller.loadInitial();
    expect(controller.currentPage, 1);
    expect(controller.canGoPrevious, isFalse);
    expect(controller.canGoNext, isTrue);
    expect(controller.posts.map((p) => p.id), [500, 490]);
    expect(stub.requests[0].uri.queryParameters['tags'], 'status:active');
    expect(stub.requests[0].uri.queryParameters['page'], '1');
    expect(stub.requests[0].uri.queryParameters['limit'], '100');

    // Page 2 replaces Page 1's posts using keyset b<lowestId>.
    await controller.nextPage();
    expect(controller.currentPage, 2);
    expect(controller.canGoPrevious, isTrue);
    expect(controller.posts.map((p) => p.id), [480]);
    expect(stub.requests[1].uri.queryParameters['page'], 'b490');
    expect(stub.requests[1].uri.queryParameters['limit'], '100');

    // Stepping back to Page 1 uses cache with zero extra HTTP requests.
    final requestCountBeforeBack = stub.requests.length;
    await controller.previousPage();
    expect(controller.currentPage, 1);
    expect(controller.posts.map((p) => p.id), [500, 490]);
    expect(stub.requests.length, requestCountBeforeBack);

    // Stepping forward to cached Page 2 also avoids an HTTP request.
    await controller.nextPage();
    expect(controller.currentPage, 2);
    expect(controller.posts.map((p) => p.id), [480]);
    expect(stub.requests.length, requestCountBeforeBack);

    // Stepping past the last page lands on empty Page 3 with Back available.
    await controller.nextPage();
    expect(controller.currentPage, 3);
    expect(controller.posts, isEmpty);
    expect(controller.canGoNext, isFalse);
    expect(controller.canGoPrevious, isTrue);

    controller.dispose();
  });

  test('PostSearchController uses numeric paging for custom order, supports goToPage, and stops at page 750', () async {
    var nextId = 100000;
    final stub = _DynamicStubAdapter((options) async {
      return ResponseBody.fromString(
        '[${_postJson(nextId--)}]',
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    });
    final (accounts, _, api, _) = await createEnv(adapter: stub);
    final controller = PostSearchController(
      accountRepository: accounts,
      apiClient: api,
      autocompleteDebounce: Duration.zero,
    );

    await controller.applyFilters(const SearchFilters(order: 'score_asc'));
    expect(
      stub.requests.last.uri.queryParameters['tags'],
      'order:score_asc status:active',
    );
    expect(stub.requests.last.uri.queryParameters['page'], '1');

    await controller.nextPage();
    expect(controller.currentPage, 2);
    expect(stub.requests.last.uri.queryParameters['page'], '2');

    // Direct jump to Page 5, then previousPage fetches uncached Page 4.
    await controller.goToPage(5);
    expect(controller.currentPage, 5);
    expect(stub.requests.last.uri.queryParameters['page'], '5');

    await controller.previousPage();
    expect(controller.currentPage, 4);
    expect(stub.requests.last.uri.queryParameters['page'], '4');

    // Direct jump to page 750 stops further numeric stepping cleanly.
    await controller.goToPage(750);
    expect(controller.currentPage, 750);
    expect(stub.requests.last.uri.queryParameters['page'], '750');
    expect(controller.canGoNext, isFalse);

    final requestCountAtCap = stub.requests.length;
    await controller.nextPage();
    expect(stub.requests.length, requestCountAtCap);

    await controller.goToPage(751);
    expect(stub.requests.length, requestCountAtCap);
    expect(controller.warningMessage, contains('750'));

    controller.dispose();
  });

  test('PostSearchController setPageSize resets to page 1 with new limit and updatePost syncs cache', () async {
    final stub = _DynamicStubAdapter()
      ..queued.add((200, '[${_postJson(500)}]'))
      ..queued.add((200, '[${_postJson(490)}]'))
      ..queued.add((200, '[${_postJson(600)}]'));
    final (accounts, _, api, _) = await createEnv(adapter: stub);
    final controller = PostSearchController(
      accountRepository: accounts,
      apiClient: api,
      autocompleteDebounce: Duration.zero,
    );

    await controller.loadInitial();
    controller.updatePost(
      const PostSummary(
        id: 500,
        fileExt: 'png',
        width: 1600,
        height: 900,
        duration: null,
        previewUrl: null,
        previewWebp: null,
        sampleUrl: null,
        fileUrl: null,
        score: 77,
        favCount: 15,
        isFavorited: true,
        rating: 's',
      ),
    );
    await controller.nextPage();
    expect(controller.currentPage, 2);

    // Returning to Page 1 preserves the live updated post in cache.
    await controller.previousPage();
    expect(controller.posts.single.score, 77);
    expect(controller.posts.single.isFavorited, isTrue);

    // Move back to Page 2, then change pageSize -> resets to Page 1 with limit=160.
    await controller.nextPage();
    expect(controller.currentPage, 2);
    await controller.setPageSize(160);
    expect(controller.pageSize, 160);
    expect(controller.currentPage, 1);
    expect(stub.requests.last.uri.queryParameters['limit'], '160');
    expect(stub.requests.last.uri.queryParameters['page'], '1');
    expect(controller.posts.single.id, 600);

    controller.dispose();
  });

  test(
    'PostSearchController uses numeric paging when order: is typed in query',
    () async {
      final stub = _DynamicStubAdapter()
        ..queued.add((200, '[${_postJson(500)}, ${_postJson(490)}]'))
        ..queued.add((200, '[${_postJson(900)}]'));
      final (accounts, _, api, _) = await createEnv(adapter: stub);
      final controller = PostSearchController(
        accountRepository: accounts,
        apiClient: api,
        autocompleteDebounce: Duration.zero,
      );

      await controller.submitQuery('order:favcount');
      expect(
        stub.requests[0].uri.queryParameters['tags'],
        'order:favcount status:active',
      );
      expect(stub.requests[0].uri.queryParameters['page'], '1');

      await controller.nextPage();
      expect(stub.requests[1].uri.queryParameters['page'], '2');

      controller.dispose();
    },
  );

  test(
    'PostSearchController blocks queries exceeding 40 combined tags',
    () async {
      final (accounts, _, api, stub) = await createEnv();
      final controller = PostSearchController(
        accountRepository: accounts,
        apiClient: api,
        autocompleteDebounce: Duration.zero,
      );

      await controller.applyFilters(
        const SearchFilters(order: 'score', ratings: {'s'}, fileTypes: {'png'}),
      );
      final beforeCount = stub.requests.length;

      final thirtyEightTags = List.generate(38, (i) => 'tag$i').join(' ');
      await controller.submitQuery(thirtyEightTags);

      expect(stub.requests.length, beforeCount);
      expect(controller.warningMessage, isNotNull);
      expect(controller.warningMessage, contains('40'));

      controller.dispose();
    },
  );

  test(
    'PostSearchController reloads latest posts when active account switches',
    () async {
      final stub = _DynamicStubAdapter()
        ..queued.add((200, '[${_postJson(10)}]'))
        ..queued.add((200, '[${_postJson(20)}]'));
      final (accounts, _, api, _) = await createEnv(adapter: stub);
      final second = await accounts.saveAndActivate(host: 'e621.net');
      final first = accounts.accounts.first;
      await accounts.activate(first.id);

      final controller = PostSearchController(
        accountRepository: accounts,
        apiClient: api,
        autocompleteDebounce: Duration.zero,
      );

      await controller.loadInitial();
      expect(controller.posts.single.id, 10);
      expect(stub.requests.last.uri.host, 'e926.net');

      await accounts.activate(second.id);
      // Allow microtasks from account-switch reload to complete.
      await pumpEventQueue();

      expect(controller.posts.single.id, 20);
      expect(stub.requests.last.uri.host, 'e621.net');

      controller.dispose();
    },
  );

  test('Autocomplete handles -tag negation and preserves - prefix on applySuggestion', () async {
    final stub = _DynamicStubAdapter()
      ..queued.add((
        200,
        jsonEncode([
          {'id': 5, 'name': 'fox_tail', 'post_count': 300, 'category': 0},
        ]),
      ));
    final (accounts, _, api, _) = await createEnv(adapter: stub);
    final controller = PostSearchController(
      accountRepository: accounts,
      apiClient: api,
      autocompleteDebounce: Duration.zero,
    );

    controller.onQueryInputChanged('solo -fox', 9);
    await pumpEventQueue();

    expect(
      stub.requests.single.uri.queryParameters['search[name_matches]'],
      'fox',
    );
    expect(controller.suggestions.single.name, 'fox_tail');

    final updated = controller.applySuggestion('fox_tail', 'solo -fox', 9);
    expect(updated, 'solo -fox_tail ');
    expect(controller.suggestions, isEmpty);

    controller.dispose();
  });

  test('PostSearchController serves offline-instant cheatsheet autocomplete and typo autocorrect with zero HTTP requests', () async {
    final stub = _DynamicStubAdapter();
    final (accounts, _, api, _) = await createEnv(adapter: stub);
    final controller = PostSearchController(
      accountRepository: accounts,
      apiClient: api,
      autocompleteDebounce: const Duration(milliseconds: 250),
    );

    // Metatag completion resolves synchronously with zero debounce & zero network.
    controller.onQueryInputChanged('fox order:fav', 13);
    expect(
      controller.suggestions.map((s) => s.name),
      containsAllInOrder(['order:favcount', 'order:favcount_asc']),
    );
    expect(stub.requests, isEmpty);

    // Typo autocorrect on value and key.
    controller.onQueryInputChanged('order:favcout', 13);
    expect(controller.suggestions.first.name, 'order:favcount');

    controller.onQueryInputChanged('-ratng:e', 8);
    expect(controller.suggestions.first.name, 'rating:e');
    expect(controller.applySuggestion('rating:e', '-ratng:e', 8), '-rating:e ');

    // 2-char exact metatag key works even before local DB sync.
    controller.onQueryInputChanged('is', 2);
    expect(controller.suggestions.map((s) => s.name), ['is:']);
    expect(controller.applySuggestion('is:', 'is', 2), 'is:');

    // `is:` immediately expands options without trailing space when bare key applied.
    controller.onQueryInputChanged('is:', 3);
    expect(controller.suggestions.map((s) => s.name), [
      'is:parent',
      'is:child',
      'is:sfw',
      'is:nsfw',
    ]);
    expect(stub.requests, isEmpty);

    controller.dispose();
  });

  test(
    'PostSearchController switches between Search and Hot sections cleanly',
    () async {
      var nextId = 500;
      final stub = _DynamicStubAdapter((options) async {
        return ResponseBody.fromString(
          '[${_postJson(nextId--)}]',
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      });
      final (accounts, _, api, _) = await createEnv(adapter: stub);
      final controller = PostSearchController(
        accountRepository: accounts,
        apiClient: api,
        autocompleteDebounce: Duration.zero,
      );

      await controller.loadInitial();
      expect(controller.isHotSection, isFalse);
      expect(stub.requests.last.uri.queryParameters['tags'], 'status:active');

      await controller.setSection(SearchSection.hot);
      expect(controller.isHotSection, isTrue);
      expect(
        stub.requests.last.uri.queryParameters['tags'],
        'order:hot status:active',
      );
      expect(stub.requests.last.uri.queryParameters['page'], '1');

      await controller.nextPage();
      expect(stub.requests.last.uri.queryParameters['page'], '2');
      expect(
        stub.requests.last.uri.queryParameters['tags'],
        'order:hot status:active',
      );

      await controller.setSection(SearchSection.search);
      expect(controller.isHotSection, isFalse);
      expect(stub.requests.last.uri.queryParameters['tags'], 'status:active');
      expect(stub.requests.last.uri.queryParameters['page'], '1');

      controller.dispose();
    },
  );

  testWidgets(
    'FiltersSheet navigates Sort Order menu with sub-group chips and resets',
    (tester) async {
      SearchFilters? applied;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: ElevatedButton(
                  onPressed: () async {
                    applied = await showFiltersSheet(
                      context: context,
                      initialFilters: const SearchFilters(),
                    );
                  },
                  child: const Text('Filters'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Filters'));
      await tester.pumpAndSettle();

      // Sort Order, Rating, and File Type are directly inline; extended sorts
      // (such as Recently updated) and advanced categories stay hidden until expanded.
      expect(find.text('Sort Order'), findsOneWidget);
      expect(find.text('Rating'), findsOneWidget);
      expect(find.text('File Type'), findsOneWidget);
      expect(find.text('Oldest ↑'), findsNothing);
      expect(find.text('Recently updated'), findsNothing);
      expect(find.text('Post Status'), findsNothing);
      expect(find.text('Date'), findsNothing);

      // Expand extended sort order chips inline and toggle Score ↓ -> Score ↑.
      final moreSortChip = find.byKey(
        const ValueKey('filter_order_toggle_more'),
      );
      await tester.ensureVisible(moreSortChip);
      await tester.tap(moreSortChip);
      await tester.pumpAndSettle();

      expect(find.text('Recently updated'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('filter_order_score_asc')),
        findsNothing,
      );
      final scoreChip = find.byKey(const ValueKey('filter_order_score'));
      await tester.ensureVisible(scoreChip);
      await tester.tap(scoreChip);
      await tester.pump();
      expect(tester.widget<ChoiceChip>(scoreChip).selected, isTrue);
      expect(find.text('Score ↓'), findsAtLeastNWidgets(1));

      await tester.tap(scoreChip);
      await tester.pump();
      expect(tester.widget<ChoiceChip>(scoreChip).selected, isTrue);
      expect(find.text('Score ↑'), findsAtLeastNWidgets(1));

      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
      expect(applied?.order, 'score_asc');

      // Re-open with applied ascending quick sort: Score ↑ stays on the quick
      // chip without forcing More… open, and Reset all clears it.
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: ElevatedButton(
                  onPressed: () async {
                    applied = await showFiltersSheet(
                      context: context,
                      initialFilters: const SearchFilters(order: 'score_asc'),
                    );
                  },
                  child: const Text('Filters'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Filters'));
      await tester.pumpAndSettle();

      expect(find.text('Score ↑'), findsAtLeastNWidgets(1));
      expect(find.text('Recently updated'), findsNothing);
      await tester.tap(find.text('Reset all'));
      await tester.pump();
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
      expect(applied?.activeCount, 0);
    },
  );

  testWidgets(
    'FiltersSheet shows Rating & File Type inline, reveals Post Status on swipe-up, and returns to Filters on system back',
    (tester) async {
      SearchFilters? applied;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: ElevatedButton(
                  onPressed: () async {
                    applied = await showFiltersSheet(
                      context: context,
                      initialFilters: const SearchFilters(),
                    );
                  },
                  child: const Text('Filters'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Filters'));
      await tester.pumpAndSettle();

      // Rating is directly inline: Safe + Questionable.
      final safeChip = find.widgetWithText(FilterChip, 'Safe');
      final questionableChip = find.widgetWithText(FilterChip, 'Questionable');
      await tester.ensureVisible(safeChip);
      await tester.tap(safeChip);
      await tester.pump();
      await tester.ensureVisible(questionableChip);
      await tester.tap(questionableChip);
      await tester.pump();
      expect(tester.widget<FilterChip>(safeChip).selected, isTrue);
      expect(tester.widget<FilterChip>(questionableChip).selected, isTrue);

      // File Type is directly inline: MP4 + WEBM.
      final mp4Chip = find.widgetWithText(FilterChip, 'MP4');
      final webmChip = find.widgetWithText(FilterChip, 'WEBM');
      await tester.ensureVisible(mp4Chip);
      await tester.tap(mp4Chip);
      await tester.pump();
      await tester.ensureVisible(webmChip);
      await tester.tap(webmChip);
      await tester.pump();
      expect(tester.widget<FilterChip>(mp4Chip).selected, isTrue);
      expect(tester.widget<FilterChip>(webmChip).selected, isTrue);

      // Post Status is hidden until swiping up the top mini handle bar.
      expect(find.text('Post Status'), findsNothing);
      await tester.drag(
        find.byKey(const ValueKey('filters_drag_handle_bar')),
        const Offset(0, -120),
      );
      await tester.pumpAndSettle();

      final postStatusTile = find.text('Post Status');
      await tester.scrollUntilVisible(
        postStatusTile,
        150,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(postStatusTile);
      await tester.pumpAndSettle();

      final pendingChip = find.widgetWithText(FilterChip, 'Pending');
      final flaggedChip = find.widgetWithText(FilterChip, 'Flagged');
      final anyStatusChip = find.widgetWithText(
        FilterChip,
        'Any (incl. deleted)',
      );
      await tester.tap(pendingChip);
      await tester.pump();
      await tester.tap(flaggedChip);
      await tester.pump();
      expect(tester.widget<FilterChip>(pendingChip).selected, isTrue);
      expect(tester.widget<FilterChip>(flaggedChip).selected, isTrue);

      await tester.tap(anyStatusChip);
      await tester.pump();
      expect(tester.widget<FilterChip>(anyStatusChip).selected, isTrue);
      expect(tester.widget<FilterChip>(pendingChip).selected, isFalse);

      await tester.tap(pendingChip);
      await tester.pump();
      await tester.tap(flaggedChip);
      await tester.pump();

      // System back from Post Status must return to Filters menu, NOT close sheet.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Filters'), findsAtLeastNWidgets(1));
      expect(find.text('Post Status'), findsOneWidget);
      expect(find.text('Apply'), findsOneWidget);

      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();

      expect(applied?.ratings, {'s', 'q'});
      expect(applied?.fileTypes, {'mp4', 'webm'});
      expect(applied?.statuses, {'pending', 'flagged'});
    },
  );

  testWidgets(
    'PostGridTile uses natural clamped aspect ratio with User-Agent and handles null/swf safely',
    (tester) async {
      const postWithImage = PostSummary(
        id: 1,
        fileExt: 'webm',
        width: 1920,
        height: 1080,
        duration: 15,
        previewUrl: 'https://static1.e926.net/p/1.jpg',
        previewWebp: 'https://static1.e926.net/p/1.webp',
        sampleUrl: null,
        fileUrl: null,
        score: 42,
        favCount: 9,
        isFavorited: true,
        rating: 's',
      );
      const extremeTallPost = PostSummary(
        id: 2,
        fileExt: 'swf',
        width: 400,
        height: 3000,
        duration: null,
        previewUrl: null,
        previewWebp: null,
        sampleUrl: null,
        fileUrl: null,
        score: 0,
        favCount: 0,
        isFavorited: false,
        rating: 'q',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.light),
          home: Scaffold(
            body: Row(
              children: [
                SizedBox(
                  width: 180,
                  child: PostGridTile(post: postWithImage, onTap: () {}),
                ),
                SizedBox(
                  width: 180,
                  child: PostGridTile(post: extremeTallPost, onTap: () {}),
                ),
              ],
            ),
          ),
        ),
      );

      final aspectRatios = tester
          .widgetList<AspectRatio>(find.byType(AspectRatio))
          .toList();
      expect(aspectRatios[0].aspectRatio, closeTo(16 / 9, 0.001));
      expect(aspectRatios[1].aspectRatio, closeTo(1 / 3, 0.001));

      final card = tester.widget<Card>(find.byType(Card).first);
      expect(
        card.shape,
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      );

      final image = tester.widget<Image>(find.byType(Image));
      expect(image.fit, BoxFit.cover);
      expect(image.alignment, Alignment.center);
      final provider = image.image as CachedPostImageProvider;
      expect(provider.headers['User-Agent'], E621ApiClient.userAgent);

      expect(find.byIcon(Icons.extension_outlined), findsOneWidget);
    },
  );

  testWidgets(
    'SettingsSheet updates Grid Splits, Grid/Viewer Resolutions, and Dynamic Color toggle',
    (tester) async {
      final (_, settings, _, _) = await createEnv();

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: ElevatedButton(
                  onPressed: () => showSettingsSheet(
                    context: context,
                    settingsRepository: settings,
                  ),
                  child: const Text('Settings'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('settings_category_browsing')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, '3'));
      await tester.pumpAndSettle();
      expect(settings.settings.gridColumns, 3);

      await tester.tap(find.byKey(const ValueKey('settings_back_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings_category_media')));
      await tester.pumpAndSettle();
      final gridFullChip = find.byKey(const ValueKey('grid_resolution_full'));
      await tester.ensureVisible(gridFullChip);
      await tester.tap(gridFullChip);
      await tester.pumpAndSettle();
      expect(settings.settings.gridResolution, ImageResolution.full);

      final viewerFullChip = find.byKey(
        const ValueKey('viewer_resolution_full'),
      );
      await tester.ensureVisible(viewerFullChip);
      await tester.tap(viewerFullChip);
      await tester.pumpAndSettle();
      expect(settings.settings.viewerResolution, ImageResolution.full);

      await tester.tap(find.byKey(const ValueKey('settings_back_button')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('settings_category_appearance')),
      );
      await tester.pumpAndSettle();
      final darkThemeChip = find.byKey(const ValueKey('theme_mode_dark'));
      await tester.ensureVisible(darkThemeChip);
      await tester.tap(darkThemeChip);
      await tester.pumpAndSettle();
      expect(settings.settings.themeMode, AppThemeMode.dark);

      final dynamicSwitch = find.widgetWithText(
        SwitchListTile,
        'Dynamic colors',
      );
      await tester.ensureVisible(dynamicSwitch);
      await tester.tap(dynamicSwitch);
      await tester.pumpAndSettle();
      expect(settings.settings.useDynamicColor, isFalse);

      // Posts per page presets scaled to e621's 320 API limit + custom dialog (in Browsing).
      await tester.tap(find.byKey(const ValueKey('settings_back_button')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('settings_category_browsing')),
      );
      await tester.pumpAndSettle();
      final preset160 = find.byKey(const ValueKey('posts_per_page_160'));
      await tester.ensureVisible(preset160);
      await tester.tap(preset160);
      await tester.pumpAndSettle();
      expect(settings.settings.postsPerPage, 160);

      final customChip = find.byKey(const ValueKey('posts_per_page_custom'));
      await tester.ensureVisible(customChip);
      await tester.tap(customChip);
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('custom_posts_per_page_input')),
        '125',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(settings.settings.postsPerPage, 125);
      expect(find.text('Custom (125)'), findsOneWidget);
    },
  );

  test('computeJustifiedGridLayout fills rows edge-to-edge with zero holes, preserves order and aspect ratios', () {
    PostSummary makePost(int id, int w, int h) => PostSummary(
      id: id,
      fileExt: 'png',
      width: w,
      height: h,
      duration: null,
      previewUrl: null,
      previewWebp: null,
      sampleUrl: null,
      fileUrl: null,
      score: 10,
      favCount: 2,
      isFavorited: false,
      rating: 's',
    );

    final posts = [
      makePost(1, 900, 1200), // 3:4 portrait (0.75)
      makePost(2, 1920, 1080), // 16:9 wide (1.778)
      makePost(3, 1000, 1000), // 1:1 square (1.0)
      makePost(4, 1200, 900), // 4:3 landscape (1.333)
      makePost(5, 1920, 1080), // 16:9 wide (1.778)
      makePost(6, 800, 1200), // 2:3 portrait (0.667)
    ];

    const width = 400.0;
    const gap = 3.0;
    final layout = computeJustifiedGridLayout(
      posts: posts,
      crossAxisCount: 2,
      crossAxisExtent: width,
      mainAxisSpacing: gap,
      crossAxisSpacing: gap,
    );

    // Strict chronological order preserved.
    expect(layout.items.map((e) => e.post.id).toList(), [1, 2, 3, 4, 5, 6]);

    // Group tiles by rowIndex and verify every row is flush edge-to-edge with exact spacing
    // and every tile preserves its natural aspect ratio.
    final byRow = <int, List<PlacedJustifiedTile>>{};
    for (final tile in layout.items) {
      byRow.putIfAbsent(tile.rowIndex, () => []).add(tile);
    }

    var expectedTop = 0.0;
    for (var rowIdx = 0; rowIdx < byRow.length; rowIdx++) {
      final row = byRow[rowIdx]!;
      final rowHeight = row.first.geometry.mainAxisExtent;
      var expectedLeft = 0.0;

      for (final tile in row) {
        expect(tile.geometry.scrollOffset, closeTo(expectedTop, 0.01));
        expect(tile.geometry.mainAxisExtent, closeTo(rowHeight, 0.01));
        expect(tile.geometry.crossAxisOffset, closeTo(expectedLeft, 0.01));

        final actualRatio =
            tile.geometry.crossAxisExtent / tile.geometry.mainAxisExtent;
        expect(actualRatio, closeTo(tile.post.displayAspectRatio, 0.02));
        expectedLeft += tile.geometry.crossAxisExtent + gap;
      }

      // Right edge of every full row hits exact container width (0 blank gap).
      final rightEdge =
          row.last.geometry.crossAxisOffset + row.last.geometry.crossAxisExtent;
      expect(rightEdge, closeTo(width, 0.05));

      expectedTop += rowHeight + gap;
    }

    expect(layout.maxScrollOffset, closeTo(expectedTop - gap, 0.05));

    // Single-column split (1) places strictly one full-width tile per row.
    final singleCol = computeJustifiedGridLayout(
      posts: posts,
      crossAxisCount: 1,
      crossAxisExtent: width,
      mainAxisSpacing: gap,
      crossAxisSpacing: gap,
    );
    expect(singleCol.items, hasLength(posts.length));
    for (var idx = 0; idx < singleCol.items.length; idx++) {
      final item = singleCol.items[idx];
      expect(item.rowIndex, idx);
      expect(item.geometry.crossAxisOffset, 0);
      expect(item.geometry.crossAxisExtent, closeTo(width, 0.01));
    }
  });

  test('PostSearchController.updatePost syncs score/fav live and searchTagFromViewer switches out of Hot', () async {
    final (accounts, _, api, stub) = await createEnv();
    stub.queued
      ..add((200, '[${_postJson(10)}]'))
      ..add((200, '[${_postJson(20)}]'))
      ..add((200, '[${_postJson(30)}]'));

    final controller = PostSearchController(
      accountRepository: accounts,
      apiClient: api,
    );
    addTearDown(controller.dispose);

    await controller.loadInitial();
    expect(controller.posts.single.score, 20);
    expect(controller.posts.single.favCount, 5);

    var notified = 0;
    controller.addListener(() => notified++);

    controller.updatePost(
      const PostSummary(
        id: 10,
        fileExt: 'png',
        width: 1600,
        height: 900,
        duration: null,
        previewUrl: null,
        previewWebp: null,
        sampleUrl: null,
        fileUrl: null,
        score: 99,
        favCount: 42,
        isFavorited: true,
        rating: 's',
      ),
    );
    expect(notified, 1);
    expect(controller.posts.single.score, 99);
    expect(controller.posts.single.favCount, 42);
    expect(controller.posts.single.isFavorited, isTrue);

    await controller.setSection(SearchSection.hot);
    expect(controller.isHotSection, isTrue);

    await controller.searchTagFromViewer('cool_artist');
    expect(controller.isHotSection, isFalse);
    expect(controller.rawQuery, 'cool_artist');
    expect(
      stub.requests.last.queryParameters['tags'],
      'cool_artist status:active',
    );
  });

  testWidgets(
    'SearchScreen opens PostViewerScreen, syncs favorites to grid, and searches tapped tags',
    (tester) async {
      final stub = _DynamicStubAdapter((options) async {
        final path = options.uri.path;
        if (path == '/posts.json') {
          return ResponseBody.fromString(
            jsonEncode([
              {
                'id': 501,
                'file_ext': 'png',
                'width': 1200,
                'height': 900,
                'duration': null,
                'preview_url': 'https://static1.e621.net/data/preview/501.jpg',
                'preview_webp': null,
                'sample_url': null,
                'file_url': 'https://static1.e621.net/data/501.png',
                'score': 10,
                'fav_count': 7,
                'is_favorited': false,
                'rating': 's',
              },
            ]),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        }
        if (path == '/posts/501.json') {
          return ResponseBody.fromString(
            jsonEncode({
              'post': {
                'id': 501,
                'rating': 's',
                'file': {
                  'width': 1200,
                  'height': 900,
                  'ext': 'png',
                  'size': 50000,
                  'md5': 'abc',
                  'url': null,
                },
                'score': {'up': 10, 'down': 0, 'total': 10},
                'fav_count': 7,
                'is_favorited': false,
                'tags': {
                  'artist': ['star_artist'],
                  'species': ['fox'],
                },
                'sources': <String>[],
                'relationships': {'parent_id': null, 'children': <int>[]},
                'uploader_id': 12,
              },
            }),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        }
        if (path == '/favorites.json') {
          return ResponseBody.fromString(
            jsonEncode({
              'post': {
                'id': 501,
                'rating': 's',
                'file': {
                  'width': 1200,
                  'height': 900,
                  'ext': 'png',
                  'size': 50000,
                },
                'score': {'up': 10, 'down': 0, 'total': 10},
                'fav_count': 8,
                'is_favorited': true,
              },
            }),
            201,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        }
        return ResponseBody.fromString(
          '{}',
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      });

      final (accounts, settings, api, _) = await createEnv(adapter: stub);
      await settings.setPostGridViewMode(PostGridViewMode.squarePaged);
      await accounts.saveAndActivate(
        host: 'e621.net',
        username: 'snuffy',
        apiKey: 'secret',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark)
              .copyWith(platform: TargetPlatform.linux),
          home: SearchScreen(
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
            autocompleteDebounce: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap tile -> opens PostViewerScreen
      await tester.tap(find.byType(PostGridTile).first);
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();
      expect(find.byType(PostViewerScreen), findsOneWidget);
      expect(find.text('#501'), findsOneWidget);

      // Favorite in viewer -> live updates grid when popping back
      await tester.tap(find.byKey(const ValueKey('post_favorite_button')));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('8'), findsOneWidget);

      // Reopen and tap a tag -> returns to SearchScreen and searches that tag
      await tester.tap(find.byType(PostGridTile).first);
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();
      final foxChip = find.byKey(const ValueKey('tag_chip_fox'));
      await tester.scrollUntilVisible(
        foxChip,
        200,
        scrollable: find
            .descendant(
              of: find.byType(PostViewerScreen),
              matching: find.byWidgetPredicate(
                (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
              ),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(foxChip);
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();

      expect(find.byType(PostViewerScreen), findsNothing);
      final bar = tester.widget<SearchBar>(
        find.byKey(const ValueKey('search_bar_input')),
      );
      expect(bar.controller?.text, 'fox');
      expect(stub.requests.last.queryParameters['tags'], 'fox status:active');
    },
  );

  test('PostSearchController Pending and Modqueue sections inject status metatags and searchTagFromViewer resets to Search', () async {
    var nextId = 900;
    final stub = _DynamicStubAdapter((options) async {
      return ResponseBody.fromString(
        '[${_postJson(nextId--)}]',
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    });
    final (accounts, _, api, _) = await createEnv(adapter: stub);
    final controller = PostSearchController(
      accountRepository: accounts,
      apiClient: api,
      autocompleteDebounce: Duration.zero,
    );
    addTearDown(controller.dispose);

    await controller.setSection(SearchSection.pending);
    expect(controller.section, SearchSection.pending);
    expect(stub.requests.last.uri.queryParameters['tags'], 'status:pending');

    await controller.setSection(SearchSection.modqueue);
    expect(controller.section, SearchSection.modqueue);
    expect(stub.requests.last.uri.queryParameters['tags'], 'status:modqueue');

    await controller.searchTagFromViewer('blue_sky');
    expect(controller.section, SearchSection.search);
    expect(
      stub.requests.last.uri.queryParameters['tags'],
      'blue_sky status:active',
    );
  });

  testWidgets(
    'SearchScreen drawer hides Staff section for Member and shows Pending Posts & Modqueue for Approvers/Staff',
    (tester) async {
      final stub = _DynamicStubAdapter((options) async {
        return ResponseBody.fromString(
          '[${_postJson(701)}]',
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      });

      // 1. Member user (level 20, cannot approve) -> Staff section hidden.
      final (memberAccounts, memberSettings, memberApi, _) = await createEnv(
        adapter: stub,
      );
      await memberAccounts.saveAndActivate(
        host: 'e621.net',
        username: 'regular_member',
        apiKey: 'secret',
      );
      final memberPerms = UserPermissionsController(
        accountRepository: memberAccounts,
        fetchPermissions: (_) async => const UserPermissions(
          level: 20,
          levelString: 'Member',
          canApprovePosts: false,
        ),
      );
      addTearDown(memberPerms.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: SearchScreen(
            key: const ValueKey('member_search'),
            accountRepository: memberAccounts,
            settingsRepository: memberSettings,
            apiClient: memberApi,
            permissionsController: memberPerms,
            autocompleteDebounce: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      expect(find.text('Staff'), findsNothing);
      expect(find.text('Pending Posts'), findsNothing);
      expect(find.text('Modqueue'), findsNothing);

      // 2. Approver/Janitor user -> Staff section visible & switches queues.
      final (staffAccounts, staffSettings, staffApi, staffStub) =
          await createEnv(adapter: stub);
      await staffAccounts.saveAndActivate(
        host: 'e621.net',
        username: 'janitor_mod',
        apiKey: 'secret',
      );
      final staffPerms = UserPermissionsController(
        accountRepository: staffAccounts,
        fetchPermissions: (_) async => const UserPermissions(
          level: 60,
          levelString: 'Janitor',
          canApprovePosts: true,
        ),
      );
      addTearDown(staffPerms.dispose);

      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: SearchScreen(
            key: const ValueKey('staff_search'),
            accountRepository: staffAccounts,
            settingsRepository: staffSettings,
            apiClient: staffApi,
            permissionsController: staffPerms,
            autocompleteDebounce: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      final drawerScrollable = find
          .descendant(
            of: find.byType(NavigationDrawer),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('Staff'),
        120,
        scrollable: drawerScrollable,
      );
      await tester.pumpAndSettle();
      expect(find.text('Staff'), findsOneWidget);
      final settingsDx = tester.getTopLeft(find.text('Settings')).dx;
      // Settings sits below Followed Tags and above the separate Staff section.
      final followedY = tester.getTopLeft(find.text('Followed Tags')).dy;
      final settingsY = tester.getTopLeft(find.text('Settings')).dy;
      final staffY = tester.getTopLeft(find.text('Staff')).dy;
      expect(settingsY, greaterThan(followedY));
      expect(staffY, greaterThan(settingsY));

      await tester.scrollUntilVisible(
        find.text('Modqueue'),
        120,
        scrollable: drawerScrollable,
      );
      await tester.pumpAndSettle();
      expect(find.text('Pending Posts'), findsOneWidget);
      expect(find.text('Modqueue'), findsOneWidget);

      // Pending Posts and Modqueue match the exact text alignment and style of
      // the surrounding ListTile drawer items (e.g. Settings / Staff Workbench).
      final pendingDx = tester.getTopLeft(find.text('Pending Posts')).dx;
      final modqueueDx = tester.getTopLeft(find.text('Modqueue')).dx;
      expect(pendingDx, closeTo(settingsDx, 1.0));
      expect(modqueueDx, closeTo(settingsDx, 1.0));

      await tester.tap(find.text('Pending Posts'));
      await tester.pumpAndSettle();
      expect(
        staffStub.requests.last.uri.queryParameters['tags'],
        'status:pending',
      );
      expect(find.text('Search pending posts'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Modqueue'),
        120,
        scrollable: find
            .descendant(
              of: find.byType(NavigationDrawer),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Modqueue'));
      await tester.pumpAndSettle();
      expect(
        staffStub.requests.last.uri.queryParameters['tags'],
        'status:modqueue',
      );
      expect(find.text('Search modqueue'), findsOneWidget);
    },
  );

  testWidgets(
    'SettingsSheet displays tag database status, toggles Wi-Fi only, and triggers Sync now',
    (tester) async {
      final tempDir = Directory.systemTemp.createTempSync(
        'e305_settings_tag_db_',
      );
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final (_, settings, _, _) = await createEnv();
      final prefs = await SharedPreferences.getInstance();

      var syncCalls = 0;
      final tagDbRepo = TagDatabaseRepository(
        prefs: prefs,
        baseDirectoryProvider: () async => tempDir,
        fetchExports: (_) async {
          syncCalls++;
          return [
            DbExportEntry(
              name: 'tags',
              fileName: 'tags.csv.gz',
              url: 'https://e621.net/db_export/tags.csv.gz',
              checksum: 'abc123',
              fileSize: 100,
              updatedAt: DateTime.utc(2026, 11, 20, 4),
            ),
          ];
        },
        downloadFile: (url, savePath, onProgress) async {
          File(savePath).writeAsBytesSync(gzip.encode(utf8.encode('')));
          onProgress(100, 100);
        },
        buildDatabase:
            ({
              required tagsGzPath,
              aliasesGzPath,
              implicationsGzPath,
              required outputDbPath,
            }) async {
              final db = sqlite.sqlite3.open(outputDbPath);
              db.execute(
                'CREATE TABLE tags (name TEXT PRIMARY KEY, category INTEGER, post_count INTEGER) WITHOUT ROWID;',
              );
              db.execute(
                'CREATE TABLE tag_aliases (antecedent TEXT PRIMARY KEY, consequent TEXT) WITHOUT ROWID;',
              );
              db.execute("INSERT INTO tags VALUES ('fox', 5, 50000);");
              db.dispose();
              return const TagBuildSummary(tagCount: 1, aliasCount: 0);
            },
      );
      addTearDown(tagDbRepo.dispose);
      await tagDbRepo.initialize();

      bool? callbackWifiValue;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: ElevatedButton(
                  onPressed: () => showSettingsSheet(
                    context: context,
                    settingsRepository: settings,
                    tagDatabaseRepository: tagDbRepo,
                    onWifiOnlyChanged: (value) async {
                      callbackWifiValue = value;
                    },
                  ),
                  child: const Text('Settings'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings_category_tools')));
      await tester.pumpAndSettle();

      final dbHeading = find.text('Tag autocomplete database');
      await tester.ensureVisible(dbHeading);
      expect(dbHeading, findsOneWidget);
      expect(find.byKey(const ValueKey('tag_db_status_text')), findsOneWidget);

      final wifiSwitch = find.byKey(const ValueKey('tag_db_wifi_only_switch'));
      await tester.ensureVisible(wifiSwitch);
      await tester.tap(wifiSwitch);
      await tester.pumpAndSettle();
      expect(settings.settings.tagDbWifiOnly, isFalse);
      expect(callbackWifiValue, isFalse);

      final syncButton = find.byKey(const ValueKey('tag_db_sync_now_button'));
      await tester.ensureVisible(syncButton);
      await tester.tap(syncButton);
      await tester.pumpAndSettle();
      expect(syncCalls, 1);
      expect(tagDbRepo.state.status, TagSyncStatus.ready);
    },
  );

  testWidgets(
    'SearchScreen floating bottom search bar, swipeable Page pill, jump dialog, drawer swipe, and empty page recovery',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 840));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final stub = _DynamicStubAdapter((options) async {
        final page = options.uri.queryParameters['page'] ?? '1';
        final body = switch (page) {
          '1' => '[${_postJson(500)}, ${_postJson(490)}]',
          'b490' => '[${_postJson(480)}]',
          'b480' => '[]',
          '5' => '[${_postJson(450)}]',
          _ => '[${_postJson(400)}]',
        };
        return ResponseBody.fromString(
          body,
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      });
      final (accounts, settings, api, _) = await createEnv(adapter: stub);
      await settings.setPostGridViewMode(PostGridViewMode.squarePaged);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark)
              .copyWith(platform: TargetPlatform.linux),
          home: SearchScreen(
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
            autocompleteDebounce: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // SearchBar floats at the bottom; Page 1 pill sits directly above it.
      final searchBarRect = tester.getRect(
        find.byKey(const ValueKey('search_bar_input')),
      );
      final pillRect = tester.getRect(
        find.byKey(const ValueKey('page_control_pill')),
      );
      expect(searchBarRect.bottom, greaterThan(600));
      expect(pillRect.bottom, lessThanOrEqualTo(searchBarRect.top));
      expect(find.text('Page 1'), findsOneWidget);
      expect(stub.requests.first.uri.queryParameters['limit'], '100');

      // Tap next button -> Page 2.
      await tester.tap(find.byKey(const ValueKey('page_next_button')));
      await tester.pumpAndSettle();
      expect(find.text('Page 2'), findsOneWidget);
      expect(stub.requests.last.uri.queryParameters['page'], 'b490');

      // Tap previous button -> back to Page 1 (cached).
      await tester.tap(find.byKey(const ValueKey('page_prev_button')));
      await tester.pumpAndSettle();
      expect(find.text('Page 1'), findsOneWidget);

      // Swipe right-to-left on the Page pill -> advances to Page 2.
      await tester.fling(
        find.byKey(const ValueKey('page_control_pill')),
        const Offset(-140, 0),
        600,
      );
      await tester.pumpAndSettle();
      expect(find.text('Page 2'), findsOneWidget);

      // Swipe left-to-right on the Page pill -> returns to Page 1 WITHOUT opening the drawer.
      await tester.fling(
        find.byKey(const ValueKey('page_control_pill')),
        const Offset(140, 0),
        600,
      );
      await tester.pumpAndSettle();
      expect(find.text('Page 1'), findsOneWidget);
      expect(find.byType(NavigationDrawer), findsNothing);

      // Advance to Page 2 then empty Page 3 -> displays Back to page 2 recovery button.
      await tester.tap(find.byKey(const ValueKey('page_next_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('page_next_button')));
      await tester.pumpAndSettle();
      expect(find.text('Page 3'), findsOneWidget);
      expect(find.text('No more posts on page 3.'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('back_to_previous_page_button')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Page 2'), findsOneWidget);

      // Tap Page indicator -> opens Jump to page dialog, validates >750, then jumps to Page 5.
      await tester.tap(find.byKey(const ValueKey('page_indicator_button')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('jump_to_page_input')),
        '999',
      );
      await tester.tap(find.byKey(const ValueKey('jump_to_page_submit')));
      await tester.pump();
      expect(find.text('Enter a page between 1 and 750.'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('jump_to_page_input')),
        '5',
      );
      await tester.tap(find.byKey(const ValueKey('jump_to_page_submit')));
      await tester.pumpAndSettle();
      expect(find.text('Page 5'), findsOneWidget);
      expect(stub.requests.last.uri.queryParameters['page'], '5');

      // Changing postsPerPage in settings resets to Page 1 with the new limit.
      await settings.setPostsPerPage(160);
      await tester.pumpAndSettle();
      expect(find.text('Page 1'), findsOneWidget);
      expect(stub.requests.last.uri.queryParameters['limit'], '160');

      // Swiping inward from the left screen edge opens the Navigation Drawer.
      await tester.dragFrom(const Offset(10, 300), const Offset(240, 0));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationDrawer), findsOneWidget);
    },
  );

  testWidgets(
    'FiltersSheet supports Custom options for Date, Thresholds & Counts, and Dimensions & Media',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(420, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      SearchFilters? applied;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: ElevatedButton(
                  onPressed: () async {
                    applied = await showFiltersSheet(
                      context: context,
                      initialFilters: const SearchFilters(),
                    );
                  },
                  child: const Text('Filters'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Filters'));
      await tester.pumpAndSettle();

      // Swipe up top drag handle bar to reveal Date, Thresholds, Dimensions, Flags.
      expect(find.text('Date'), findsNothing);
      await tester.drag(
        find.byKey(const ValueKey('filters_drag_handle_bar')),
        const Offset(0, -120),
      );
      await tester.pumpAndSettle();

      // 1. Custom Date -> Relative: Past 5 days -> date:5_days_ago.
      final dateTile = find.text('Date');
      await tester.scrollUntilVisible(
        dateTile,
        160,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(dateTile);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('filter_custom_date')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('custom_date_mode_relative')));
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('custom_date_relative_amount')),
        '5',
      );
      await tester.tap(find.byKey(const ValueKey('custom_date_unit_days')));
      await tester.pump();
      await tester.tap(find.text('Set'));
      await tester.pumpAndSettle();
      expect(find.text('Custom (5_days_ago)'), findsOneWidget);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      final dateSubtitle = find.text('5_days_ago');
      await tester.scrollUntilVisible(
        dateSubtitle,
        160,
        scrollable: find.byType(Scrollable).last,
      );
      expect(dateSubtitle, findsOneWidget);

      // 2. Thresholds & Counts -> Score Between -10..50, Favs >=250, Comments <=5.
      final thresholdsTile = find.text('Thresholds & Counts');
      await tester.scrollUntilVisible(
        thresholdsTile,
        160,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(thresholdsTile);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('filter_custom_score')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('custom_op_range')));
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('custom_num_first_input')),
        '-10',
      );
      await tester.enterText(
        find.byKey(const ValueKey('custom_num_second_input')),
        '50',
      );
      await tester.tap(find.text('Set'));
      await tester.pumpAndSettle();

      final customFavs = find.byKey(const ValueKey('filter_custom_favs'));
      await tester.ensureVisible(customFavs);
      await tester.tap(customFavs);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('custom_op_gte')));
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('custom_num_first_input')),
        '250',
      );
      await tester.tap(find.text('Set'));
      await tester.pumpAndSettle();

      final customComments = find.byKey(
        const ValueKey('filter_custom_comments'),
      );
      await tester.ensureVisible(customComments);
      await tester.tap(customComments);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('custom_op_lte')));
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('custom_num_first_input')),
        '5',
      );
      await tester.tap(find.text('Set'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();

      // 3. Dimensions & Media -> Ratio 16:9, Duration 30..90, File Size <=2MB.
      final dimensionsTile = find.text('Dimensions & Media');
      await tester.scrollUntilVisible(
        dimensionsTile,
        160,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      expect(dimensionsTile, findsOneWidget);
      await tester.tap(dimensionsTile);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('filter_custom_ratio')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('custom_op_exact')));
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('custom_ratio_first_input')),
        '16:9',
      );
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(FilterChip, '16:9'), findsOneWidget);

      await tester.drag(find.byType(Scrollable).last, const Offset(0, -200));
      await tester.pumpAndSettle();
      final customDuration = find.byKey(
        const ValueKey('filter_custom_duration'),
      );
      await tester.tap(customDuration);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('custom_op_range')));
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('custom_num_first_input')),
        '30',
      );
      await tester.enterText(
        find.byKey(const ValueKey('custom_num_second_input')),
        '90',
      );
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(FilterChip, '30..90s'), findsOneWidget);

      await tester.drag(find.byType(Scrollable).last, const Offset(0, -250));
      await tester.pumpAndSettle();
      final customFileSize = find.byKey(
        const ValueKey('filter_custom_filesize'),
      );
      await tester.tap(customFileSize);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('custom_op_lte')));
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('custom_filesize_first_input')),
        '2',
      );
      await tester.tap(find.byKey(const ValueKey('custom_filesize_unit_MB')));
      await tester.pump();
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(FilterChip, '<=2MB'), findsOneWidget);

      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();

      expect(applied?.dateRange, '5_days_ago');
      expect(applied?.minScore, '-10..50');
      expect(applied?.minFavs, '>=250');
      expect(applied?.minComments, '<=5');
      expect(applied?.ratios, {'16:9'});
      expect(applied?.durations, {'30..90'});
      expect(applied?.fileSizes, {'<=2MB'});
      expect(
        applied?.toMetatags(),
        containsAll([
          'date:5_days_ago',
          'score:-10..50',
          'favcount:>=250',
          'comment_count:<=5',
          'ratio:16:9',
          'duration:30..90',
          'filesize:<=2MB',
        ]),
      );
    },
  );

  testWidgets(
    'SearchScreen hides posts with unavailable images in normal search but keeps them visible in staff queues',
    (tester) async {
      final stub = _DynamicStubAdapter((options) async {
        if (options.uri.path == '/posts.json') {
          return ResponseBody.fromString(
            '''
[
  {
    "id": 101,
    "file_ext": "png",
    "width": 800,
    "height": 600,
    "preview_url": "https://static1.e621.net/prev/101.jpg",
    "sample_url": "https://static1.e621.net/sample/101.jpg",
    "file_url": "https://static1.e621.net/data/101.png",
    "score": 12,
    "fav_count": 4,
    "rating": "s"
  },
  {
    "id": 102,
    "file_ext": "png",
    "width": 800,
    "height": 600,
    "preview_url": null,
    "preview_webp": null,
    "sample_url": null,
    "file_url": null,
    "score": 0,
    "fav_count": 0,
    "rating": "q"
  }
]
''',
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        }
        return ResponseBody.fromString(
          '[]',
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      });

      final (accounts, settings, api, _) = await createEnv(adapter: stub);
      await settings.setPostGridViewMode(PostGridViewMode.squarePaged);
      await accounts.saveAndActivate(
        host: 'e621.net',
        username: 'janitor_mod',
        apiKey: 'secret',
      );
      final perms = UserPermissionsController(
        accountRepository: accounts,
        fetchPermissions: (_) async => const UserPermissions(
          level: 60,
          levelString: 'Janitor',
          canApprovePosts: true,
        ),
      );
      addTearDown(perms.dispose);

      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: SearchScreen(
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
            permissionsController: perms,
            autocompleteDebounce: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Normal Search hides post #102 (no image URLs available).
      var tiles = tester
          .widgetList<PostGridTile>(find.byType(PostGridTile))
          .toList();
      expect(tiles.map((t) => t.post.id), [101]);

      // Pending Posts (staff menu) keeps post #102 visible for inspection.
      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pending Posts'));
      await tester.pumpAndSettle();
      tiles = tester
          .widgetList<PostGridTile>(find.byType(PostGridTile))
          .toList();
      expect(tiles.map((t) => t.post.id), [101, 102]);

      // Modqueue (staff menu) also keeps post #102 visible for inspection.
      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Modqueue'),
        120,
        scrollable: find
            .descendant(
              of: find.byType(NavigationDrawer),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Modqueue'));
      await tester.pumpAndSettle();
      tiles = tester
          .widgetList<PostGridTile>(find.byType(PostGridTile))
          .toList();
      expect(tiles.map((t) => t.post.id), [101, 102]);
    },
  );

  test('Favorites section queries posts.json?tags=fav:<username> on e926.net for full safe pages and favorites.json on e621.net', () async {
    final stub = _DynamicStubAdapter((options) async {
      final postsJson = List.generate(25, (i) => _postJson(5000 + i)).join(',');
      return ResponseBody.fromString(
        '[$postsJson]',
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    });

    // 1. e926.net signed-in user: queries /posts.json?tags=fav:alice for full safe pages.
    final (e926Accounts, e926Settings, e926Api, _) = await createEnv(
      adapter: stub,
    );
    await e926Accounts.saveAndActivate(
      host: 'e926.net',
      username: 'alice',
      apiKey: 'secret_key',
    );
    final e926Controller = PostSearchController(
      accountRepository: e926Accounts,
      apiClient: e926Api,
      pageSize: 25,
    );
    addTearDown(e926Controller.dispose);
    addTearDown(e926Settings.dispose);

    await e926Controller.setSection(SearchSection.favorites);
    expect(stub.requests.last.uri.path, '/posts.json');
    expect(
      stub.requests.last.uri.queryParameters['tags'],
      'fav:alice status:active',
    );
    expect(stub.requests.last.uri.queryParameters['limit'], '25');
    expect(e926Controller.posts.length, 25);
    expect(e926Controller.posts.every((p) => p.isFavorited), isTrue);

    // 2. e621.net signed-in user: uses /favorites.json to preserve favorite-date ordering.
    stub.requests.clear();
    await e926Accounts.saveAndActivate(
      host: 'e621.net',
      username: 'alice',
      apiKey: 'secret_key',
    );
    await e926Controller.refresh();
    expect(stub.requests.last.uri.path, '/favorites.json');
    expect(stub.requests.last.uri.queryParameters['limit'], '25');
    expect(e926Controller.posts.length, 25);
  });

  test('PostSearchController refresh() preserves currentPage and pageCache when page 1 fails with HTTP 410 on page > 1', () async {
    final stub = _DynamicStubAdapter()
      ..queued.add((200, '[${_postJson(500)}]'))
      ..queued.add((200, '[${_postJson(490)}]'))
      ..queued.add((410, '{"message":"Gone"}'));
    final (accounts, settings, api, _) = await createEnv(adapter: stub);
    await settings.setPostGridViewMode(PostGridViewMode.squarePaged);
    addTearDown(settings.dispose);

    final controller = PostSearchController(
      accountRepository: accounts,
      apiClient: api,
      autocompleteDebounce: Duration.zero,
    );
    addTearDown(controller.dispose);

    await controller.loadInitial();
    await controller.nextPage();
    expect(controller.currentPage, 2);
    expect(controller.posts.map((p) => p.id), [490]);

    await controller.refresh();
    expect(controller.currentPage, 2);
    expect(controller.posts.map((p) => p.id), [490]);
    expect(controller.canGoPrevious, isTrue);
    expect(controller.warningMessage, isNotNull);

    final requestsBeforeBack = stub.requests.length;
    await controller.previousPage();
    expect(controller.currentPage, 1);
    expect(controller.posts.map((p) => p.id), [500]);
    expect(stub.requests.length, requestsBeforeBack);
  });

  testWidgets(
    'SearchScreen re-evaluates Data Saver lowDataMode on live network switch and Settings toggle, and cancels in-flight prefetch when entering Data Saver',
    (tester) async {
      PostViewCache.instance.clear();
      PostCommentsCache.instance.clear();

      Completer<void>? commentsGate;
      final stub = _DynamicStubAdapter((options) async {
        if (options.uri.path == '/posts.json') {
          final page = options.uri.queryParameters['page'];
          if (page == '1') {
            return ResponseBody.fromString(
              '[${_postJson(203)}]',
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            );
          }
          return ResponseBody.fromString(
            '[]',
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        }
        final gate = commentsGate;
        if (options.uri.path == '/comments.json' && gate != null) {
          await gate.future;
        }
        return ResponseBody.fromString(
          '[]',
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      });

      final (accounts, settings, api, _) = await createEnv(adapter: stub);
      await settings.setPostGridViewMode(PostGridViewMode.squarePaged);
      addTearDown(settings.dispose);
      await settings.setPreloadImagesOnWifi(false);
      await settings.setPreloadImagesOnMobileData(false);
      await settings.setLowDataMobileGrid(true);
      await settings.setLowDataWifiGrid(false);

      final imageCache = ImageCacheService(
        fetcher: (_, _, _) async => Uint8List(0),
      );
      addTearDown(imageCache.dispose);

      // (a) Start on Mobile (lowData=true) -> zero /comments.json.
      final netA = NetworkStatusService(
        initialType: NetworkConnectionType.mobile,
      );
      addTearDown(netA.dispose);

      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('live_low_data_network_switch'),
          theme: buildAppTheme(brightness: Brightness.dark),
          home: SearchScreen(
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
            networkStatusService: netA,
            imageCacheService: imageCache,
            enableFeedPreloading: true,
            autocompleteDebounce: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        stub.requests.where((r) => r.uri.path == '/comments.json'),
        isEmpty,
      );

      // Switch Mobile (lowData=true) -> Wi-Fi (lowData=false) -> /comments.json runs.
      netA.setConnectionType(NetworkConnectionType.wifi);
      await tester.pumpAndSettle();
      expect(
        stub.requests.where((r) => r.uri.path == '/comments.json'),
        isNotEmpty,
      );

      // (b) Start on Wi-Fi with lowDataWifiGrid: true -> toggle false -> /comments.json runs;
      //     then toggle true while in-flight -> cancels active CancelToken.
      PostViewCache.instance.clear();
      PostCommentsCache.instance.clear();
      stub.requests.clear();
      await settings.setLowDataWifiGrid(true);
      final netB = NetworkStatusService(
        initialType: NetworkConnectionType.wifi,
      );
      addTearDown(netB.dispose);

      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('live_low_data_settings_toggle'),
          theme: buildAppTheme(brightness: Brightness.dark),
          home: SearchScreen(
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
            networkStatusService: netB,
            imageCacheService: imageCache,
            enableFeedPreloading: true,
            autocompleteDebounce: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        stub.requests.where((r) => r.uri.path == '/comments.json'),
        isEmpty,
      );

      // Hold /comments.json in-flight so we can also assert cancellation when re-enabling Data Saver.
      commentsGate = Completer<void>();
      await settings.setLowDataWifiGrid(false);
      for (
        var i = 0;
        i < 20 &&
            stub.requests.where((r) => r.uri.path == '/comments.json').isEmpty;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      final commentReqs = stub.requests
          .where((r) => r.uri.path == '/comments.json')
          .toList();
      expect(commentReqs, isNotEmpty);
      expect(commentReqs.last.cancelToken?.isCancelled, isFalse);

      // Toggle Data Saver back on while /comments.json is in-flight -> cancels token.
      await settings.setLowDataWifiGrid(true);
      await tester.pump();
      expect(commentReqs.last.cancelToken?.isCancelled, isTrue);

      commentsGate.complete();
      await tester.pumpAndSettle();
    },
  );
}
