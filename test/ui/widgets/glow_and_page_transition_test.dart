import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/cache/image_cache_service.dart';
import 'package:e305/data/followed_tags/followed_tags_database.dart';
import 'package:e305/data/followed_tags/followed_tags_repository.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/listings/listing_scaffold_widgets.dart';
import 'package:e305/ui/search/post_grid_tile.dart';
import 'package:e305/ui/search/search_screen.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/cached_post_image.dart';
import 'package:e305/ui/widgets/glow_shimmer.dart';
import 'package:e305/ui/widgets/page_transition_switcher.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Valid 1x1 transparent PNG.
final Uint8List _kTinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(Object data) => ResponseBody.fromString(
  jsonEncode(data),
  200,
  headers: {
    Headers.contentTypeHeader: ['application/json'],
  },
);

Map<String, dynamic> _postJson(int id) => {
  'id': id,
  'rating': 's',
  'file': {
    'width': 800,
    'height': 600,
    'ext': 'png',
    'size': 2048,
    'md5': 'md5_$id',
    'url': 'https://static1.e621.net/f/$id.png',
  },
  'preview': {'url': 'https://static1.e621.net/p/$id.jpg'},
  'sample': {'url': 'https://static1.e621.net/s/$id.jpg'},
  'score': {'up': 10, 'down': 0, 'total': 10},
  'fav_count': 5,
  'is_favorited': false,
  'tags': {
    'artist': ['artist_$id'],
    'species': ['fox'],
  },
  'relationships': {'parent_id': null, 'children': const <int>[]},
};

void main() {
  group('ExpressiveImageGlowPlaceholder & static shadow skeletons', () {
    testWidgets(
      'renders static shadow cards cleanly across Light, Dark, and AMOLED Dark at 320x568 @ 2.0x with zero active ticker',
      (tester) async {
        final themes = <({String name, ThemeData theme})>[
          (name: 'light', theme: buildAppTheme(brightness: Brightness.light)),
          (name: 'dark', theme: buildAppTheme(brightness: Brightness.dark)),
          (
            name: 'amoled',
            theme: buildAppTheme(
              brightness: Brightness.dark,
              useAmoledDark: true,
            ),
          ),
        ];

        for (final entry in themes) {
          // 1. Standard mode: renders static shadow surface with ZERO active ticker.
          await tester.pumpWidget(
            MaterialApp(
              theme: entry.theme,
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(320, 568),
                  textScaler: TextScaler.linear(2.0),
                  disableAnimations: false,
                ),
                child: Scaffold(
                  body: Column(
                    children: [
                      const SizedBox(
                        width: 280,
                        height: 96,
                        child: ExpressiveImageGlowPlaceholder(
                          key: ValueKey('glow_box'),
                          borderRadius: BorderRadius.all(Radius.circular(12)),
                          showBorder: true,
                        ),
                      ),
                      const Expanded(
                        child: ExpressiveListingSkeleton(
                          variant: ListingSkeletonVariant.mediaCards,
                          itemCount: 3,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 120));
          expect(
            tester.takeException(),
            isNull,
            reason: 'Zero overflow in ${entry.name} 320x568 @ 2.0x',
          );
          expect(
            ExpressiveImageGlowPlaceholder.debugHasActiveTicker,
            isFalse,
            reason: 'Static shadow placeholder must never run a pulsing/glowing ticker',
          );

          // Verify subtle Material 3 shadow decoration is painted on the card.
          final decoratedBox = tester.widget<DecoratedBox>(
            find.descendant(
              of: find.byKey(const ValueKey('glow_box')),
              matching: find.byType(DecoratedBox),
            ),
          );
          final boxDeco = decoratedBox.decoration as BoxDecoration;
          expect(
            boxDeco.boxShadow,
            isNotNull,
            reason: 'Static placeholder should paint a subtle shadow',
          );
          expect(boxDeco.boxShadow, isNotEmpty);

          // 2. Grid skeleton mode: zero active ticker, zero errors.
          await tester.pumpWidget(
            MaterialApp(
              theme: entry.theme,
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(320, 568),
                  textScaler: TextScaler.linear(2.0),
                  disableAnimations: true,
                ),
                child: const Scaffold(
                  body: ExpressiveGridSkeleton(columns: 2, itemCount: 8),
                ),
              ),
            ),
          );
          await tester.pump();
          expect(
            tester.takeException(),
            isNull,
            reason: 'Zero overflow in ${entry.name} grid skeleton',
          );
          expect(
            ExpressiveImageGlowPlaceholder.debugHasActiveTicker,
            isFalse,
            reason: 'Static grid skeleton must have zero active ticker',
          );
        }

        // Unmounting all placeholders leaves zero active ticker.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(ExpressiveImageGlowPlaceholder.debugHasActiveTicker, isFalse);
      },
    );

    testWidgets(
      'CachedPostImage shows ExpressiveImageGlowPlaceholder while loading and fades cleanly into the loaded image',
      (tester) async {
        const imageUrl = 'https://static1.e621.net/data/sample/glow_test.png';
        final gate = Completer<void>();

        final cache = ImageCacheService(
          fetcher: (url, headers, onProgress) async {
            await gate.future;
            return _kTinyPng;
          },
        );
        addTearDown(cache.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: Scaffold(
              body: SizedBox(
                width: 180,
                height: 180,
                child: CachedPostImage(
                  url: imageUrl,
                  cacheService: cache,
                  placeholderBorderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));

        expect(
          find.byKey(const ValueKey('cached_post_image_glow_placeholder')),
          findsOneWidget,
        );
        expect(find.byType(ExpressiveImageGlowPlaceholder), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);

        gate.complete();
        for (var i = 0; i < 8; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 40));
        }

        expect(
          find.byKey(const ValueKey('cached_post_image_glow_placeholder')),
          findsNothing,
        );
        expect(ExpressiveImageGlowPlaceholder.debugHasActiveTicker, isFalse);
      },
    );
  });

  group('Immediate glowing skeleton on empty initial load', () {
    testWidgets(
      'SearchScreen opens immediately with glowing grid skeleton instead of spinner and swaps to posts when loaded',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(320, 568));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final accounts = AccountRepository(prefs);
        await accounts.saveAndActivate(host: 'e926.net');
        final settings = SettingsRepository(prefs);
        await settings.load();

        final firstPageGate = Completer<void>();
        final api = E621ApiClient(
          dio: Dio()
            ..httpClientAdapter = _StubAdapter((options) async {
              if (options.uri.path == '/posts.json') {
                await firstPageGate.future;
                return _jsonResponse([_postJson(101), _postJson(102)]);
              }
              return _jsonResponse(const []);
            }),
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        );
        addTearDown(api.close);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(
              brightness: Brightness.dark,
              useAmoledDark: true,
            ),
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                textScaler: TextScaler.linear(2.0),
              ),
              child: SearchScreen(
                accountRepository: accounts,
                settingsRepository: settings,
                apiClient: api,
                autocompleteDebounce: Duration.zero,
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));

        // Immediately shows glowing skeleton grid with ZERO blocking spinner.
        expect(find.byType(ExpressiveGridSkeleton), findsOneWidget);
        expect(find.byType(ExpressiveImageGlowPlaceholder), findsWidgets);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(tester.takeException(), isNull);

        // Complete initial load -> swaps cleanly to real PostGridTiles.
        firstPageGate.complete();
        await tester.pumpAndSettle();

        expect(find.byType(ExpressiveGridSkeleton), findsNothing);
        expect(find.byType(PostGridTile), findsNWidgets(2));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'switching sections immediately clears old posts and shows static shadow skeleton on the very first frame',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final accounts = AccountRepository(prefs);
        await accounts.saveAndActivate(host: 'e926.net');
        final settings = SettingsRepository(prefs);
        await settings.load();

        final hotGate = Completer<void>();
        final api = E621ApiClient(
          dio: Dio()
            ..httpClientAdapter = _StubAdapter((options) async {
              if (options.uri.path == '/posts.json') {
                final tags = '${options.queryParameters['tags'] ?? ''}';
                if (tags.contains('order:hot')) {
                  await hotGate.future;
                  return _jsonResponse([_postJson(201), _postJson(202)]);
                }
                return _jsonResponse([_postJson(101), _postJson(102)]);
              }
              return _jsonResponse(const []);
            }),
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        );
        addTearDown(api.close);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: SearchScreen(
              accountRepository: accounts,
              settingsRepository: settings,
              apiClient: api,
              autocompleteDebounce: Duration.zero,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(PostGridTile), findsNWidgets(2));
        expect(find.byType(ExpressiveGridSkeleton), findsNothing);

        // Open drawer and switch to Hot while the Hot request is gated.
        await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Hot'));
        // Pump a single frame immediately after switching sections!
        await tester.pump();

        expect(
          find.byType(ExpressiveGridSkeleton),
          findsOneWidget,
          reason: 'Static shadow loading placeholders must paint on frame 1 of section switch',
        );
        expect(find.byType(PostGridTile), findsNothing);
        expect(ExpressiveImageGlowPlaceholder.debugHasActiveTicker, isFalse);

        // Complete Hot fetch -> swaps cleanly to Hot posts.
        hotGate.complete();
        await tester.pumpAndSettle();
        expect(find.byType(ExpressiveGridSkeleton), findsNothing);
        expect(find.byType(PostGridTile), findsNWidgets(2));
      },
    );

    testWidgets(
      'ListingStateBody shows glowing card and postGrid skeletons immediately when empty and loading',
      (tester) async {
        for (final variant in ListingSkeletonVariant.values) {
          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(brightness: Brightness.dark),
              home: Scaffold(
                body: ListingStateBody(
                  isLoading: true,
                  isEmpty: true,
                  error: null,
                  emptyLabel: 'Empty',
                  onRetry: () {},
                  skeletonVariant: variant,
                  child: const Text('Loaded'),
                ),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 50));

          expect(find.byType(ExpressiveImageGlowPlaceholder), findsWidgets);
          expect(find.byType(CircularProgressIndicator), findsNothing);
          if (variant == ListingSkeletonVariant.postGrid) {
            expect(find.byType(ExpressiveGridSkeleton), findsOneWidget);
          } else {
            expect(find.byType(ExpressiveListingSkeleton), findsOneWidget);
          }
          expect(tester.takeException(), isNull);
        }
      },
    );
  });

  group('DirectionalPageTransitionSwitcher & paged menus', () {
    testWidgets(
      'slides from right on Next page, from left on Previous page, ignores scope changes, respects reduced motion, and bypasses when disabled',
      (tester) async {
        Future<void> pumpSwitcher({
          required int page,
          Object? scope = 'main',
          bool enabled = true,
          bool disableAnimations = false,
        }) async {
          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(brightness: Brightness.dark),
              home: MediaQuery(
                data: MediaQueryData(disableAnimations: disableAnimations),
                child: Scaffold(
                  body: DirectionalPageTransitionSwitcher(
                    key: const ValueKey('test_switcher'),
                    pageIndex: page,
                    scopeKey: scope,
                    enabled: enabled,
                    child: Center(child: Text('Page $page')),
                  ),
                ),
              ),
            ),
          );
        }

        // Initial page 1: resting at Offset.zero.
        await pumpSwitcher(page: 1);
        await tester.pump();
        final initialSlide = tester.widget<SlideTransition>(
          find.descendant(
            of: find.byKey(const ValueKey('test_switcher')),
            matching: find.byType(SlideTransition),
          ),
        );
        expect(initialSlide.position.value, Offset.zero);

        // Next page (1 -> 2): enters from right (dx > 0) and settles to Offset.zero.
        await pumpSwitcher(page: 2);
        await tester.pump(const Duration(milliseconds: 40));
        final nextMidSlide = tester.widget<SlideTransition>(
          find.descendant(
            of: find.byKey(const ValueKey('test_switcher')),
            matching: find.byType(SlideTransition),
          ),
        );
        expect(nextMidSlide.position.value.dx, greaterThan(0.0));

        await tester.pumpAndSettle();
        expect(nextMidSlide.position.value, Offset.zero);

        // Previous page (2 -> 1): enters from left (dx < 0) and settles to Offset.zero.
        await pumpSwitcher(page: 1);
        await tester.pump(const Duration(milliseconds: 40));
        final prevMidSlide = tester.widget<SlideTransition>(
          find.descendant(
            of: find.byKey(const ValueKey('test_switcher')),
            matching: find.byType(SlideTransition),
          ),
        );
        expect(prevMidSlide.position.value.dx, lessThan(0.0));

        await tester.pumpAndSettle();
        expect(prevMidSlide.position.value, Offset.zero);

        // Scope change (e.g., switching section) resets without a page slide.
        await pumpSwitcher(page: 3, scope: 'other_section');
        await tester.pump(const Duration(milliseconds: 40));
        final scopeSlide = tester.widget<SlideTransition>(
          find.descendant(
            of: find.byKey(const ValueKey('test_switcher')),
            matching: find.byType(SlideTransition),
          ),
        );
        expect(scopeSlide.position.value, Offset.zero);

        // Reduced motion keeps Offset.zero and opacity 1.0 on page changes.
        await pumpSwitcher(
          page: 4,
          scope: 'other_section',
          disableAnimations: true,
        );
        await tester.pump(const Duration(milliseconds: 40));
        final reducedSlide = tester.widget<SlideTransition>(
          find.descendant(
            of: find.byKey(const ValueKey('test_switcher')),
            matching: find.byType(SlideTransition),
          ),
        );
        expect(reducedSlide.position.value, Offset.zero);

        // Disabled (Infinite View): renders child directly without SlideTransition.
        await pumpSwitcher(page: 5, scope: 'other_section', enabled: false);
        await tester.pump();
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('test_switcher')),
            matching: find.byType(SlideTransition),
          ),
          findsNothing,
        );
        expect(find.text('Page 5'), findsOneWidget);
      },
    );

    testWidgets(
      'ListingStateBody animates page switches directionally when page is provided',
      (tester) async {
        Widget buildListing(int page) => MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: Scaffold(
            body: ListingStateBody(
              isLoading: false,
              isEmpty: false,
              error: null,
              emptyLabel: 'Empty',
              onRetry: () {},
              page: page,
              child: Text('Listing page $page'),
            ),
          ),
        );

        await tester.pumpWidget(buildListing(1));
        await tester.pumpAndSettle();

        await tester.pumpWidget(buildListing(2));
        await tester.pump(const Duration(milliseconds: 40));
        final nextSlide = tester.widget<SlideTransition>(
          find.descendant(
            of: find.byKey(const ValueKey('listing_page_transition_switcher')),
            matching: find.byType(SlideTransition),
          ),
        );
        expect(nextSlide.position.value.dx, greaterThan(0.0));
        await tester.pumpAndSettle();

        await tester.pumpWidget(buildListing(1));
        await tester.pump(const Duration(milliseconds: 40));
        final prevSlide = tester.widget<SlideTransition>(
          find.descendant(
            of: find.byKey(const ValueKey('listing_page_transition_switcher')),
            matching: find.byType(SlideTransition),
          ),
        );
        expect(prevSlide.position.value.dx, lessThan(0.0));
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'SearchScreen animates page switches directionally in Followed Tags paged mode and disables transition in Infinite View',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        await tester.binding.setSurfaceSize(const Size(800, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final accounts = AccountRepository(prefs);
        await accounts.saveAndActivate(host: 'e926.net');
        final settings = SettingsRepository(prefs);
        await settings.load();
        // Paged mode (`1:1 Square`) + small pageSize so Followed Tags has 2 pages.
        await settings.setPostGridViewMode(PostGridViewMode.squarePaged);
        await settings.setPostsPerPage(AppSettings.minPostsPerPage);

        final followedDb = FollowedTagsDatabase.inMemory();
        await followedDb.open();
        final api = E621ApiClient(
          dio: Dio()
            ..httpClientAdapter = _StubAdapter((options) async {
              if (options.uri.path == '/posts.json') {
                final page =
                    int.tryParse(options.uri.queryParameters['page'] ?? '1') ??
                    1;
                final start = (page - 1) * 25 + 1;
                return _jsonResponse([
                  for (var id = start; id < start + 25; id++) _postJson(id),
                ]);
              }
              return _jsonResponse(const []);
            }),
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        );
        addTearDown(api.close);

        final followedRepo = FollowedTagsRepository(
          accountRepository: accounts,
          settingsRepository: settings,
          apiClient: api,
          database: followedDb,
        );
        await followedRepo.initialize();
        addTearDown(followedRepo.dispose);

        // Follow 'fox' -> seeds 25 posts locally (2 pages when pageSize == 20).
        await followedRepo.followTag('fox');

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: SearchScreen(
              accountRepository: accounts,
              settingsRepository: settings,
              apiClient: api,
              followedTagsRepository: followedRepo,
              autocompleteDebounce: Duration.zero,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Switch to Followed Tags via navigation drawer.
        await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Followed Tags'));
        await tester.pumpAndSettle();

        final switcherFinder = find.byKey(
          const ValueKey('search_page_transition_switcher'),
        );
        expect(switcherFinder, findsOneWidget);
        expect(
          tester
              .widget<DirectionalPageTransitionSwitcher>(switcherFinder)
              .enabled,
          isTrue,
        );

        // Step to Page 2 in Followed Tags -> slides gently from right (dx > 0).
        await tester.tap(find.byKey(const ValueKey('page_next_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 40));

        final nextSlide = tester.widget<SlideTransition>(
          find.descendant(
            of: switcherFinder,
            matching: find.byType(SlideTransition),
          ),
        );
        expect(nextSlide.position.value.dx, greaterThan(0.0));
        await tester.pumpAndSettle();
        expect(nextSlide.position.value, Offset.zero);

        // Step back to Page 1 in Followed Tags -> slides gently from left (dx < 0).
        await tester.tap(find.byKey(const ValueKey('page_prev_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 40));

        final prevSlide = tester.widget<SlideTransition>(
          find.descendant(
            of: switcherFinder,
            matching: find.byType(SlideTransition),
          ),
        );
        expect(prevSlide.position.value.dx, lessThan(0.0));
        await tester.pumpAndSettle();
        expect(prevSlide.position.value, Offset.zero);

        // Switch to Infinite View -> page transition is disabled cleanly.
        await settings.setPostGridViewMode(PostGridViewMode.infiniteView);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<DirectionalPageTransitionSwitcher>(switcherFinder)
              .enabled,
          isFalse,
        );
        expect(
          find.descendant(
            of: switcherFinder,
            matching: find.byType(SlideTransition),
          ),
          findsNothing,
        );
      },
    );
  });
}
