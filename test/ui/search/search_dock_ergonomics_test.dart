import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/blacklist/blacklist_engine.dart';
import 'package:e305/data/followed_tags/followed_tag.dart';
import 'package:e305/data/followed_tags/followed_tags_database.dart';
import 'package:e305/data/followed_tags/followed_tags_repository.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/data/social/tickets_news_mascots_api.dart';
import 'package:e305/ui/post_viewer/post_viewer_screen.dart';
import 'package:e305/ui/search/blacklist_bar.dart';
import 'package:e305/ui/search/post_grid_tile.dart';
import 'package:e305/ui/search/search_screen.dart';
import 'package:e305/ui/social/news_and_mascots_screens.dart';
import 'package:e305/ui/tags/tag_autocomplete.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/bottom_chrome.dart';
import 'package:e305/ui/widgets/expressive_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:e305/data/posts/search_filters.dart';
import 'package:e305/ui/search/filters_sheet.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubPostsAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    final Object body;
    if (path.endsWith('/posts.json')) {
      body = {
        'posts': [
          {
            'id': 1001,
            'file': {
              'width': 800,
              'height': 600,
              'ext': 'png',
              'size': 12345,
              'url': 'https://static1.e621.net/data/1001.png',
            },
            'preview': {
              'width': 150,
              'height': 112,
              'url': 'https://static1.e621.net/data/preview/1001.jpg',
            },
            'sample': {'has': false, 'width': 800, 'height': 600, 'url': null},
            'score': {'up': 12, 'down': -1, 'total': 11},
            'fav_count': 7,
            'is_favorited': false,
            'rating': 's',
            'tags': {
              'general': ['fox'],
              'species': [],
              'character': [],
              'copyright': [],
              'artist': ['test_artist'],
              'invalid': [],
              'lore': [],
              'meta': [],
            },
            'relationships': {
              'parent_id': null,
              'has_children': false,
              'children': <int>[],
            },
            'sources': <String>[],
            'description': '',
          },
        ],
      };
    } else if (path.contains('/posts/1001.json')) {
      body = {
        'post': {
          'id': 1001,
          'file': {
            'width': 800,
            'height': 600,
            'ext': 'png',
            'size': 12345,
            'url': 'https://static1.e621.net/data/1001.png',
          },
          'preview': {
            'width': 150,
            'height': 112,
            'url': 'https://static1.e621.net/data/preview/1001.jpg',
          },
          'sample': {'has': false, 'width': 800, 'height': 600, 'url': null},
          'score': {'up': 12, 'down': -1, 'total': 11},
          'fav_count': 7,
          'is_favorited': false,
          'rating': 's',
          'tags': {
            'general': ['fox'],
            'species': [],
            'character': [],
            'copyright': [],
            'artist': ['test_artist'],
            'invalid': [],
            'lore': [],
            'meta': [],
          },
          'relationships': {
            'parent_id': null,
            'has_children': false,
            'children': <int>[],
          },
          'sources': <String>[],
          'description': '',
        },
      };
    } else {
      body = const <Object>[];
    }
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<
  ({
    SharedPreferences prefs,
    AccountRepository accountRepo,
    SettingsRepository settingsRepo,
    E621ApiClient api,
  })
>
_buildDeps() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final accountRepo = AccountRepository(prefs);
  await accountRepo.load();
  await accountRepo.saveAndActivate(host: 'https://e926.net');
  final settingsRepo = SettingsRepository(prefs);
  await settingsRepo.load();
  final dio = Dio()..httpClientAdapter = _StubPostsAdapter();
  final api = E621ApiClient(
    dio: dio,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
  );
  return (
    prefs: prefs,
    accountRepo: accountRepo,
    settingsRepo: settingsRepo,
    api: api,
  );
}

void main() {
  testWidgets(
    'Narrow 350x780 SearchScreen splits utility buttons into _SearchActionDockPill without overflow or 3-dot menu in right & left-handed modes',
    (tester) async {
      tester.view.physicalSize = const Size(350, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      addTearDown(() {
        deps.accountRepo.dispose();
        deps.settingsRepo.dispose();
      });

      // Enable ALL SearchBarButtons so narrow viewport triggers Split Action Dock.
      for (final btn in SearchBarButton.values) {
        await deps.settingsRepo.setSearchBarButtonVisible(btn, true);
      }

      await tester.pumpWidget(
        MaterialApp(
          home: SearchScreen(
            accountRepository: deps.accountRepo,
            settingsRepository: deps.settingsRepo,
            apiClient: deps.api,
            enableOnboardingGuides: false,
            autocompleteDebounce: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Enter query so clear_search_button is also visible.
      await tester.enterText(
        find.byKey(const ValueKey('search_bar_input')),
        'fox',
      );
      await tester.pumpAndSettle();
      // Dismiss suggestions overlay cleanly without tapping a grid post tile.
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('search_action_dock_pill')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('search_tools_overflow_button')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('drawer_menu_button')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('search_mode_toggle_button')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('filters_button')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('refresh_posts_button')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('save_search_button')), findsOneWidget);
      expect(find.byKey(const ValueKey('clear_search_button')), findsOneWidget);

      final textFieldWidth = tester.getSize(find.byType(TextField)).width;
      expect(textFieldWidth, greaterThanOrEqualTo(180));

      // Switch to leftHandedMode and verify drawer_menu_button stays right of filters_button.
      await deps.settingsRepo.setLeftHandedMode(true);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final menuDx = tester
          .getCenter(find.byKey(const ValueKey('drawer_menu_button')))
          .dx;
      final filtersDx = tester
          .getCenter(find.byKey(const ValueKey('filters_button')))
          .dx;
      expect(menuDx, greaterThan(filtersDx));
      expect(
        tester.getSize(find.byType(TextField)).width,
        greaterThanOrEqualTo(180),
      );
    },
  );

  testWidgets(
    'PostGridTile renders rounded corners, compact/minimal narrow badges without overflow, zero Opacity widgets, and Hero tags only on non-blurred images',
    (tester) async {
      const imagePost = PostSummary(
        id: 2001,
        width: 800,
        height: 600,
        fileExt: 'png',
        score: 1250,
        favCount: 2400,
        rating: 's',
        duration: null,
        previewUrl: 'https://static1.e621.net/data/preview/2001.jpg',
        previewWebp: null,
        sampleUrl: null,
        fileUrl: 'https://static1.e621.net/data/2001.png',
        isFavorited: true,
      );
      const videoPost = PostSummary(
        id: 2002,
        width: 800,
        height: 600,
        fileExt: 'webm',
        score: 42,
        favCount: 9,
        rating: 's',
        duration: 15.0,
        previewUrl: 'https://static1.e621.net/data/preview/2002.jpg',
        previewWebp: null,
        sampleUrl: null,
        fileUrl: 'https://static1.e621.net/data/2002.webm',
        isFavorited: false,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                SizedBox(
                  width: 80,
                  child: PostGridTile(
                    post: imagePost,
                    borderRadius: 4.0,
                    badgeDensity: TileBadgeDensity.minimal,
                    isDimmedViewed: true,
                    isSelected: true,
                    heroTag: 'scope_post_2001',
                    onTap: () {},
                  ),
                ),
                SizedBox(
                  width: 110,
                  child: PostGridTile(
                    post: videoPost,
                    borderRadius: 4.0,
                    badgeDensity: TileBadgeDensity.compact,
                    heroTag: null,
                    onTap: () {},
                  ),
                ),
                SizedBox(
                  width: 110,
                  child: PostGridTile(
                    post: imagePost,
                    isBlurredByBlacklist: true,
                    heroTag: 'scope_blurred_2001',
                    onTap: () {},
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.byType(Opacity), findsNothing);
      expect(find.text('2.4k'), findsOneWidget);
      expect(find.text('0:15'), findsOneWidget);
      expect(find.byType(Hero), findsOneWidget);

      final cards = tester.widgetList<Card>(find.byType(Card)).toList();
      expect(
        cards.first.shape,
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      );
    },
  );

  testWidgets(
    'Tapping a grid PostGridTile opens PostViewerScreen with matching route-scoped Hero tag without duplicate Hero exceptions',
    (tester) async {
      tester.view.physicalSize = const Size(412, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      addTearDown(() {
        deps.accountRepo.dispose();
        deps.settingsRepo.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: SearchScreen(
            accountRepository: deps.accountRepo,
            settingsRepository: deps.settingsRepo,
            apiClient: deps.api,
            enableOnboardingGuides: false,
            autocompleteDebounce: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(PostGridTile), findsOneWidget);
      expect(find.byType(Hero), findsOneWidget);

      await tester.tap(find.byType(PostGridTile).first);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(PostViewerScreen), findsOneWidget);
      expect(find.byType(Hero), findsOneWidget);
    },
  );

  testWidgets(
    'SearchScreen Error and currentPage > 1 Empty states scroll without RenderFlex overflow at 320x568 and 800x360 with system insets',
    (tester) async {
      addTearDown(tester.view.reset);

      for (final mode in ['error', 'empty_page_2']) {
        final adapter = _EdgeStatePostsAdapter(mode: mode);
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final accountRepo = AccountRepository(prefs);
        await accountRepo.load();
        await accountRepo.saveAndActivate(host: 'https://e926.net');
        final settingsRepo = SettingsRepository(prefs);
        await settingsRepo.load();
        await settingsRepo.setPostGridViewMode(PostGridViewMode.squarePaged);
        final dio = Dio()..httpClientAdapter = adapter;
        final api = E621ApiClient(
          dio: dio,
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
          retryDelay: Duration.zero,
        );
        addTearDown(() {
          accountRepo.dispose();
          settingsRepo.dispose();
        });

        for (final size in [const Size(320, 568), const Size(800, 360)]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          tester.view.padding = const FakeViewPadding(
            left: 20,
            top: 48,
            right: 20,
            bottom: 34,
          );

          await tester.pumpWidget(
            MaterialApp(
              key: UniqueKey(),
              theme: ThemeData(
                useMaterial3: true,
                platform: TargetPlatform.linux,
              ),
              home: SearchScreen(
                accountRepository: accountRepo,
                settingsRepository: settingsRepo,
                apiClient: api,
                enableOnboardingGuides: false,
                autocompleteDebounce: Duration.zero,
              ),
            ),
          );
          await tester.pumpAndSettle();

          if (mode == 'empty_page_2') {
            await tester.tap(find.byKey(const ValueKey('page_next_button')));
            await tester.pumpAndSettle();
            expect(
              find.byKey(const ValueKey('back_to_previous_page_button')),
              findsOneWidget,
              reason: '$mode on $size',
            );
          } else {
            expect(
              find.text('Retry'),
              findsOneWidget,
              reason: '$mode on $size',
            );
          }

          expect(
            tester.takeException(),
            isNull,
            reason: '$mode overflowed at $size',
          );
        }
      }
    },
  );

  testWidgets(
    'SiteNewsBanner renders without horizontal overflow at 412x915 with 20dp side insets and SearchScreen padding',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      tester.view.padding = const FakeViewPadding(
        left: 20,
        top: 48,
        right: 20,
        bottom: 34,
      );
      addTearDown(tester.view.reset);

      final newsItem = NewsUpdateItem(
        id: 701,
        creatorId: 1,
        creatorName: 'admin_fox',
        message: 'Short announcement for narrow inset verification.',
        createdAt: DateTime.utc(2026, 11, 23),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.fromLTRB(28, 56, 28, 2),
              child: SiteNewsBanner(
                newsUpdate: newsItem,
                onDismiss: () {},
                onOpenAllNews: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Site News'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('site_news_banner_all_news')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('site_news_banner_dismiss')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'PostGridTile at 120x40dp and 120x58dp with isBlurredByBlacklist and isSelectionMode has zero badge overlap',
    (tester) async {
      const post40 = PostSummary(
        id: 9001,
        width: 1200,
        height: 400, // 120dp width -> 40dp height
        fileExt: 'png',
        score: 12,
        favCount: 4,
        rating: 's',
        duration: null,
        previewUrl: null,
        previewWebp: null,
        sampleUrl: null,
        fileUrl: null,
        isFavorited: false,
      );
      const post58 = PostSummary(
        id: 9002,
        width: 1200,
        height: 580, // 120dp width -> 58dp height
        fileExt: 'png',
        score: 24,
        favCount: 9,
        rating: 'q',
        duration: null,
        previewUrl: null,
        previewWebp: null,
        sampleUrl: null,
        fileUrl: null,
        isFavorited: false,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 120,
                  child: PostGridTile(
                    post: post40,
                    isBlurredByBlacklist: true,
                    isSelectionMode: true,
                    onTap: () {},
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: 120,
                  child: PostGridTile(
                    post: post58,
                    isBlurredByBlacklist: true,
                    isSelectionMode: true,
                    onTap: () {},
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.text('Blacklisted'), findsNothing);

      for (final item in [
        (id: 9001, scoreText: '12', expectStats: false),
        (id: 9002, scoreText: '24', expectStats: true),
      ]) {
        final compactFinder = find.byKey(
          ValueKey('post_tile_blacklisted_compact_${item.id}'),
        );
        final selectFinder = find.byKey(
          ValueKey('post_tile_select_badge_${item.id}'),
        );
        final statsFinder = find.text(item.scoreText);

        expect(compactFinder, findsOneWidget);
        expect(selectFinder, findsOneWidget);

        final compactRect = tester.getRect(compactFinder);
        final selectRect = tester.getRect(selectFinder);

        expect(
          compactRect.overlaps(selectRect),
          isFalse,
          reason:
              'post ${item.id}: compact $compactRect overlaps select $selectRect',
        );
        if (item.expectStats) {
          expect(statsFinder, findsOneWidget);
          final statsRect = tester.getRect(statsFinder);
          expect(
            compactRect.overlaps(statsRect),
            isFalse,
            reason:
                'post ${item.id}: compact $compactRect overlaps stats $statsRect',
          );
          expect(
            selectRect.overlaps(statsRect),
            isFalse,
            reason:
                'post ${item.id}: select $selectRect overlaps stats $statsRect',
          );
        } else {
          expect(statsFinder, findsNothing);
        }
      }
    },
  );

  testWidgets(
    'SearchScreen followed_sync_progress_button clears safePadding.top and side insets without overflow on 320x568',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      tester.view.padding = const FakeViewPadding(
        left: 20,
        top: 48,
        right: 20,
        bottom: 34,
      );
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      final followedRepo = _SyncingFollowedTagsRepo(
        accountRepository: deps.accountRepo,
        settingsRepository: deps.settingsRepo,
        apiClient: deps.api,
      );
      await followedRepo.initialize();
      addTearDown(() {
        followedRepo.dispose();
        deps.accountRepo.dispose();
        deps.settingsRepo.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: SearchScreen(
            accountRepository: deps.accountRepo,
            settingsRepository: deps.settingsRepo,
            apiClient: deps.api,
            followedTagsRepository: followedRepo,
            enableOnboardingGuides: false,
            autocompleteDebounce: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to Followed Tags section via drawer so followed_sync_progress_button renders.
      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Followed Tags'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final syncButton = find.byKey(
        const ValueKey('followed_sync_progress_button'),
      );
      expect(syncButton, findsOneWidget);
      final rect = tester.getRect(syncButton);
      expect(rect.top, greaterThanOrEqualTo(48.0));
      expect(rect.left, greaterThanOrEqualTo(20.0));
      expect(rect.right, lessThanOrEqualTo(300.0));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'PostGridTile animated (webm & gif) blurred+selected tiles with 4-digit stats have zero pairwise badge overlap at 120x40dp, 120x58dp, and 120x75dp',
    (tester) async {
      var nextId = 7100;
      for (final ext in ['webm', 'gif']) {
        for (final density in TileBadgeDensity.values) {
          for (final h in [400, 580, 750]) {
            final id = nextId++;
            final post = PostSummary(
              id: id,
              width: 1200,
              height: h,
              fileExt: ext,
              score: 1250,
              favCount: 2400,
              rating: 's',
              duration: ext == 'webm' ? 15.0 : null,
              previewUrl: null,
              previewWebp: null,
              sampleUrl: null,
              fileUrl: null,
              isFavorited: true,
            );
            await tester.pumpWidget(
              MaterialApp(
                home: Scaffold(
                  body: Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: 120,
                      child: PostGridTile(
                        key: ValueKey('probe_tile_$id'),
                        post: post,
                        badgeDensity: density,
                        isBlurredByBlacklist: true,
                        isSelectionMode: true,
                        onTap: () {},
                      ),
                    ),
                  ),
                ),
              ),
            );
            expect(tester.takeException(), isNull);

            final tileFinder = find.byKey(ValueKey('probe_tile_$id'));
            final badgeFinders = <String, Finder>{
              'select': find.byKey(ValueKey('post_tile_select_badge_$id')),
              'blacklist_compact': find.byKey(
                ValueKey('post_tile_blacklisted_compact_$id'),
              ),
            };
            final mediaLabel = ext == 'webm'
                ? (density == TileBadgeDensity.standard ? 'WEBM 0:15' : '0:15')
                : 'GIF';
            final mediaFinder = find.descendant(
              of: tileFinder,
              matching: find.text(mediaLabel),
            );
            if (mediaFinder.evaluate().isNotEmpty) {
              badgeFinders['media'] = find
                  .ancestor(
                    of: mediaFinder,
                    matching: find.byType(DecoratedBox),
                  )
                  .first;
            }
            final statText = density == TileBadgeDensity.minimal
                ? '2.4k'
                : (density == TileBadgeDensity.compact ? '1.3k' : '1250');
            final statsFinder = find.descendant(
              of: tileFinder,
              matching: find.text(statText),
            );
            if (statsFinder.evaluate().isNotEmpty) {
              badgeFinders['stats'] = find
                  .ancestor(
                    of: statsFinder,
                    matching: find.byType(DecoratedBox),
                  )
                  .first;
            }

            final rects = <String, Rect>{
              for (final entry in badgeFinders.entries)
                entry.key: tester.getRect(entry.value),
            };
            expect(rects.keys, containsAll(['select', 'blacklist_compact']));
            if (h >= 580) {
              expect(
                rects.keys,
                containsAll(['media', 'stats']),
                reason: '$ext $density h=$h should show media & stats',
              );
            }
            final keys = rects.keys.toList();
            for (var i = 0; i < keys.length; i++) {
              for (var j = i + 1; j < keys.length; j++) {
                final a = rects[keys[i]]!;
                final b = rects[keys[j]]!;
                expect(
                  a.overlaps(b),
                  isFalse,
                  reason:
                      '$ext $density h=$h: ${keys[i]} ($a) overlaps ${keys[j]} ($b)',
                );
              }
            }
          }
        }
      }
    },
  );

  testWidgets(
    'SiteNewsBanner wraps cleanly at 320x568 & 412x915 with (20,48,20,34) insets and textScaler up to 2.0',
    (tester) async {
      addTearDown(tester.view.reset);
      final news = NewsUpdateItem(
        id: 88,
        creatorId: 1,
        creatorName: 'admin',
        message:
            'Welcome to [b]e926[/b]! Check [url=https://e926.net]home[/url].',
        createdAt: DateTime.utc(2026, 11, 20),
      );

      for (final size in [const Size(320, 568), const Size(412, 915)]) {
        for (final scale in [1.0, 1.3, 1.5, 2.0]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          await tester.pumpWidget(
            MaterialApp(
              key: UniqueKey(),
              home: MediaQuery(
                data: MediaQueryData(
                  size: size,
                  padding: const EdgeInsets.fromLTRB(20, 48, 20, 34),
                  textScaler: TextScaler.linear(scale),
                ),
                child: Scaffold(
                  body: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(28, 56, 28, 2),
                    child: SiteNewsBanner(
                      newsUpdate: news,
                      onDismiss: () {},
                      onOpenAllNews: () {},
                    ),
                  ),
                ),
              ),
            ),
          );
          expect(
            tester.takeException(),
            isNull,
            reason: 'SiteNewsBanner overflowed at $size scale=$scale',
          );
          expect(
            find.byKey(const ValueKey('site_news_banner_all_news')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('site_news_banner_dismiss')),
            findsOneWidget,
          );
        }
      }
    },
  );

  testWidgets(
    'SearchScreen Followed Tags keeps followed_sync_progress_button clear of SiteNewsBanner and _PageControlPill handles 2.0x scale',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      tester.view.padding = const FakeViewPadding(
        left: 20,
        top: 48,
        right: 20,
        bottom: 34,
      );
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accountRepo = AccountRepository(prefs);
      await accountRepo.load();
      await accountRepo.saveAndActivate(host: 'https://e926.net');
      final settingsRepo = SettingsRepository(prefs);
      await settingsRepo.load();
      await settingsRepo.setHasSeenGesturesGuide(true);
      await settingsRepo.setHasSeenSearchCheatsheetGuide(true);
      final dio = Dio()..httpClientAdapter = _NewsAndPostsAdapter();
      final api = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      final followedDb = FollowedTagsDatabase.inMemory();
      await followedDb.open();
      final followedRepo = _SyncingFollowedTagsRepo(
        accountRepository: accountRepo,
        settingsRepository: settingsRepo,
        apiClient: api,
        database: followedDb,
      );
      await followedRepo.initialize();
      await followedRepo.followTag('fox');
      followedDb.upsertCachedPosts(accountRepo.activeAccount!.id, [
        const SyncedPost(
          summary: PostSummary(
            id: 1001,
            width: 800,
            height: 600,
            fileExt: 'png',
            score: 11,
            favCount: 7,
            rating: 's',
            duration: null,
            previewUrl: 'https://static1.e621.net/data/preview/1001.jpg',
            previewWebp: null,
            sampleUrl: null,
            fileUrl: 'https://static1.e621.net/data/1001.png',
            isFavorited: false,
          ),
          artists: ['test_artist'],
          allTags: ['fox'],
        ),
      ]);
      addTearDown(() {
        followedRepo.dispose();
        accountRepo.dispose();
        settingsRepo.dispose();
      });

      final textScaleNotifier = ValueNotifier<double>(1.0);
      addTearDown(textScaleNotifier.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: ValueListenableBuilder<double>(
            valueListenable: textScaleNotifier,
            builder: (context, scale, _) => MediaQuery(
              data: MediaQueryData(
                size: const Size(320, 568),
                padding: const EdgeInsets.fromLTRB(20, 48, 20, 34),
                textScaler: TextScaler.linear(scale),
              ),
              child: SearchScreen(
                accountRepository: accountRepo,
                settingsRepository: settingsRepo,
                apiClient: api,
                followedTagsRepository: followedRepo,
                enableOnboardingGuides: true,
                autocompleteDebounce: Duration.zero,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Switch to Followed Tags while both SiteNewsBanner and sync pill are visible.
      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Followed Tags'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(tester.takeException(), isNull);
      expect(find.byType(PostGridTile), findsOneWidget);

      for (final scale in [1.0, 2.0]) {
        if (textScaleNotifier.value != scale) {
          textScaleNotifier.value = scale;
          await tester.pump();
        }
        expect(
          tester.takeException(),
          isNull,
          reason: 'SearchScreen overflowed at textScaler=$scale',
        );

        final syncFinder = find.byKey(
          const ValueKey('followed_sync_progress_button'),
        );
        final bannerFinder = find.byKey(const ValueKey('site_news_banner_99'));
        final dismissFinder = find.byKey(
          const ValueKey('site_news_banner_dismiss'),
        );
        expect(syncFinder, findsOneWidget);
        expect(bannerFinder, findsOneWidget);
        expect(dismissFinder, findsOneWidget);

        final syncRect = tester.getRect(syncFinder);
        final bannerRect = tester.getRect(bannerFinder);
        final dismissRect = tester.getRect(dismissFinder);
        expect(
          syncRect.overlaps(bannerRect),
          isFalse,
          reason: 'scale=$scale: sync $syncRect overlapped banner $bannerRect',
        );
        expect(
          syncRect.overlaps(dismissRect),
          isFalse,
          reason:
              'scale=$scale: sync $syncRect overlapped dismiss $dismissRect',
        );
      }
    },
  );

  testWidgets(
    'ExpressiveSpringScale stops in-flight ticker and snaps when disableAnimations changes false -> true without scale change',
    (tester) async {
      final disableNotifier = ValueNotifier<bool>(false);
      var targetScale = 1.0;
      late StateSetter outerSetState;

      await tester.pumpWidget(
        MaterialApp(
          home: ValueListenableBuilder<bool>(
            valueListenable: disableNotifier,
            builder: (context, disableAnimations, _) => MediaQuery(
              data: MediaQueryData(disableAnimations: disableAnimations),
              child: StatefulBuilder(
                builder: (context, setState) {
                  outerSetState = setState;
                  return Center(
                    child: ExpressiveSpringScale(
                      scale: targetScale,
                      child: const SizedBox(width: 40, height: 40),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );

      outerSetState(() => targetScale = 1.6);
      await tester.pump(const Duration(milliseconds: 16));
      expect(SchedulerBinding.instance.transientCallbackCount, greaterThan(0));

      // Toggle disableAnimations without changing scale.
      disableNotifier.value = true;
      await tester.pump();
      expect(SchedulerBinding.instance.transientCallbackCount, 0);
      final transform = tester.widget<Transform>(
        find.descendant(
          of: find.byType(ExpressiveSpringScale),
          matching: find.byType(Transform),
        ),
      );
      expect(transform.transform.getMaxScaleOnAxis(), closeTo(1.6, 0.001));
    },
  );

  testWidgets(
    'BlacklistBar renders without overflow at 320x568 (1.0x, 2.0x) and 412x915 (2.0x) with (20,48,20,34) insets and accessible actions',
    (tester) async {
      addTearDown(tester.view.reset);
      const eval = BlacklistEvaluation(
        visiblePosts: [],
        hiddenPostIds: {1},
        matchedRuleCounts: {'gore': 1},
        matchedRulesByPostId: {
          1: ['gore'],
        },
        allMatchedRuleCounts: {'gore': 1},
        allMatchedPostIds: {1},
      );

      for (final scenario in [
        (size: const Size(320, 568), scale: 1.0),
        (size: const Size(320, 568), scale: 2.0),
        (size: const Size(412, 915), scale: 2.0),
      ]) {
        tester.view.physicalSize = scenario.size;
        tester.view.devicePixelRatio = 1.0;
        var showAllCount = 0;
        var editCount = 0;

        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            home: MediaQuery(
              data: MediaQueryData(
                size: scenario.size,
                padding: const EdgeInsets.fromLTRB(20, 48, 20, 34),
                textScaler: TextScaler.linear(scenario.scale),
              ),
              child: Scaffold(
                body: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 48, 20, 34),
                  child: BlacklistBar(
                    evaluation: eval,
                    onToggleRule: (_) {},
                    onShowAll: () => showAllCount++,
                    onEditBlacklist: () => editCount++,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          tester.takeException(),
          isNull,
          reason:
              'BlacklistBar overflowed at ${scenario.size} @ ${scenario.scale}x',
        );
        expect(
          find.byKey(const ValueKey('blacklist_bar_toggle_all')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('blacklist_bar_edit')),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.expand_more_rounded), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('blacklist_bar_toggle_all')),
        );
        await tester.tap(find.byKey(const ValueKey('blacklist_bar_edit')));
        await tester.pump();
        expect(showAllCount, 1);
        expect(editCount, 1);
      }
    },
  );

  testWidgets(
    'SearchScreen Followed Tags 3-action utility dock renders Page 1 and Page 1000 at 412x915 @ 2.0x and _JumpToPageDialog at 320x568 with zero overflow',
    (tester) async {
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accountRepo = AccountRepository(prefs);
      await accountRepo.load();
      await accountRepo.saveAndActivate(host: 'https://e926.net');
      final settingsRepo = SettingsRepository(prefs);
      await settingsRepo.load();
      await settingsRepo.setPostGridViewMode(PostGridViewMode.squarePaged);
      await settingsRepo.setHasSeenGesturesGuide(true);
      await settingsRepo.setHasSeenSearchCheatsheetGuide(true);
      await settingsRepo.setSearchBarButtonVisible(
        SearchBarButton.saveSearch,
        true,
      );
      final dio = Dio()..httpClientAdapter = _NewsAndPostsAdapter();
      final api = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      final followedDb = FollowedTagsDatabase.inMemory();
      await followedDb.open();
      final followedRepo = _SyncingFollowedTagsRepo(
        accountRepository: accountRepo,
        settingsRepository: settingsRepo,
        apiClient: api,
        database: followedDb,
      );
      await followedRepo.initialize();
      await followedRepo.followTag('fox');
      addTearDown(() {
        followedRepo.dispose();
        accountRepo.dispose();
        settingsRepo.dispose();
      });

      final textScaleNotifier = ValueNotifier<double>(2.0);
      addTearDown(textScaleNotifier.dispose);

      // 1) 412x915 @ 2.0x with 3 utility actions on Page 1 & Page 1000.
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true, platform: TargetPlatform.linux),
          home: ValueListenableBuilder<double>(
            valueListenable: textScaleNotifier,
            builder: (context, scale, _) => MediaQuery(
              data: MediaQueryData(
                size: const Size(412, 915),
                padding: const EdgeInsets.fromLTRB(20, 48, 20, 34),
                textScaler: TextScaler.linear(scale),
              ),
              child: SearchScreen(
                accountRepository: accountRepo,
                settingsRepository: settingsRepo,
                apiClient: api,
                followedTagsRepository: followedRepo,
                enableOnboardingGuides: false,
                autocompleteDebounce: Duration.zero,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Jump to Page 750, then step to Page 1000 via page_next_button.
      await tester.tap(find.byKey(const ValueKey('page_indicator_button')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.enterText(
        find.byKey(const ValueKey('jump_to_page_input')),
        '750',
      );
      await tester.tap(find.byKey(const ValueKey('jump_to_page_submit')));
      await tester.pumpAndSettle();
      expect(find.text('Page 750'), findsOneWidget);
      expect(tester.takeException(), isNull);

      for (var i = 0; i < 250; i++) {
        await tester.tap(find.byKey(const ValueKey('page_next_button')));
        await tester.pumpAndSettle();
      }
      expect(find.text('Page 1000'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Switch to Followed Tags (3 utility actions) at 1.0x, then verify at 2.0x.
      textScaleNotifier.value = 1.0;
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Followed Tags'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      textScaleNotifier.value = 2.0;
      await tester.pump();
      expect(tester.takeException(), isNull);

      // 2) _JumpToPageDialog at 320x568 with (20,48,20,34) insets renders cleanly.
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          theme: ThemeData(useMaterial3: true, platform: TargetPlatform.linux),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 568),
              padding: EdgeInsets.fromLTRB(20, 48, 20, 34),
            ),
            child: SearchScreen(
              accountRepository: accountRepo,
              settingsRepository: settingsRepo,
              apiClient: api,
              followedTagsRepository: followedRepo,
              enableOnboardingGuides: false,
              autocompleteDebounce: Duration.zero,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('page_indicator_button')));
      await tester.pumpAndSettle();
      expect(find.text('Jump to page'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'PostGridTile 120x56dp..120x75dp blurred+selected animated tiles have zero badge overlap at textScaler 1.5 and 2.0',
    (tester) async {
      var nextId = 8100;
      for (final scale in [1.5, 2.0]) {
        for (final density in TileBadgeDensity.values) {
          for (final h in [560, 580, 750]) {
            final id = nextId++;
            final post = PostSummary(
              id: id,
              width: 1200,
              height: h,
              fileExt: 'webm',
              score: 1250,
              favCount: 2400,
              rating: 's',
              duration: 15.0,
              previewUrl: null,
              previewWebp: null,
              sampleUrl: null,
              fileUrl: null,
              isFavorited: true,
            );
            await tester.pumpWidget(
              MaterialApp(
                home: MediaQuery(
                  data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                  child: Scaffold(
                    body: Align(
                      alignment: Alignment.topLeft,
                      child: SizedBox(
                        width: 120,
                        child: PostGridTile(
                          key: ValueKey('scaled_tile_$id'),
                          post: post,
                          badgeDensity: density,
                          isBlurredByBlacklist: true,
                          isSelectionMode: true,
                          onTap: () {},
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
            expect(tester.takeException(), isNull);

            final tileFinder = find.byKey(ValueKey('scaled_tile_$id'));
            final badgeFinders = <String, Finder>{
              'select': find.byKey(ValueKey('post_tile_select_badge_$id')),
              'blacklist_compact': find.byKey(
                ValueKey('post_tile_blacklisted_compact_$id'),
              ),
            };
            final mediaLabel = density == TileBadgeDensity.standard
                ? 'WEBM 0:15'
                : '0:15';
            final mediaFinder = find.descendant(
              of: tileFinder,
              matching: find.text(mediaLabel),
            );
            if (mediaFinder.evaluate().isNotEmpty) {
              badgeFinders['media'] = find
                  .ancestor(
                    of: mediaFinder,
                    matching: find.byType(DecoratedBox),
                  )
                  .first;
            }
            final statText = density == TileBadgeDensity.minimal
                ? '2.4k'
                : (density == TileBadgeDensity.compact ? '1.3k' : '1250');
            final statsFinder = find.descendant(
              of: tileFinder,
              matching: find.text(statText),
            );
            if (statsFinder.evaluate().isNotEmpty) {
              badgeFinders['stats'] = find
                  .ancestor(
                    of: statsFinder,
                    matching: find.byType(DecoratedBox),
                  )
                  .first;
            }

            final rects = <String, Rect>{
              for (final entry in badgeFinders.entries)
                entry.key: tester.getRect(entry.value),
            };
            final keys = rects.keys.toList();
            for (var i = 0; i < keys.length; i++) {
              for (var j = i + 1; j < keys.length; j++) {
                final a = rects[keys[i]]!;
                final b = rects[keys[j]]!;
                expect(
                  a.overlaps(b),
                  isFalse,
                  reason:
                      'scale=$scale $density h=$h: ${keys[i]} ($a) overlaps ${keys[j]} ($b)',
                );
              }
            }
          }
        }
      }
    },
  );

  testWidgets(
    'PostGridTile 120x56..120x120 blurred+selected tiles have zero badge overlap across 1.0x/1.5x/2.0x and media types',
    (tester) async {
      var nextId = 8600;
      for (final scale in [1.0, 1.5, 2.0]) {
        for (final ext in ['webm', 'gif', 'png']) {
          for (final h in [560, 750, 760, 780, 800, 820, 840, 880, 900, 1200]) {
            final id = nextId++;
            final post = PostSummary(
              id: id,
              width: 1200,
              height: h,
              fileExt: ext,
              score: 1250,
              favCount: 2400,
              rating: 's',
              duration: ext == 'webm' ? 15.0 : null,
              previewUrl: null,
              previewWebp: null,
              sampleUrl: null,
              fileUrl: null,
              isFavorited: true,
            );
            await tester.pumpWidget(
              MaterialApp(
                home: MediaQuery(
                  data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                  child: Scaffold(
                    body: Align(
                      alignment: Alignment.topLeft,
                      child: SizedBox(
                        width: 120,
                        child: PostGridTile(
                          key: ValueKey('matrix_tile_$id'),
                          post: post,
                          isBlurredByBlacklist: true,
                          isSelectionMode: true,
                          isSelected: true,
                          onTap: () {},
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
            expect(tester.takeException(), isNull);

            final tileFinder = find.byKey(ValueKey('matrix_tile_$id'));
            final badgeFinders = <String, Finder>{
              'select': find.byKey(ValueKey('post_tile_select_badge_$id')),
            };
            final compactBl = find.byKey(
              ValueKey('post_tile_blacklisted_compact_$id'),
            );
            if (compactBl.evaluate().isNotEmpty) {
              badgeFinders['blacklist'] = compactBl;
            } else {
              final pillBlText = find.descendant(
                of: tileFinder,
                matching: find.text('Blacklisted'),
              );
              if (pillBlText.evaluate().isNotEmpty) {
                badgeFinders['blacklist'] = find
                    .ancestor(
                      of: pillBlText,
                      matching: find.byType(AppStatusPill),
                    )
                    .first;
              }
            }
            final mediaLabel = ext == 'webm'
                ? 'WEBM 0:15'
                : (ext == 'gif' ? 'GIF' : null);
            if (mediaLabel != null) {
              final mediaFinder = find.descendant(
                of: tileFinder,
                matching: find.text(mediaLabel),
              );
              if (mediaFinder.evaluate().isNotEmpty) {
                badgeFinders['media'] = find
                    .ancestor(
                      of: mediaFinder,
                      matching: find.byType(DecoratedBox),
                    )
                    .first;
              }
            }
            final statsFinder = find.descendant(
              of: tileFinder,
              matching: find.text('1250'),
            );
            if (statsFinder.evaluate().isNotEmpty) {
              badgeFinders['stats'] = find
                  .ancestor(
                    of: statsFinder,
                    matching: find.byType(DecoratedBox),
                  )
                  .first;
            }

            final rects = <String, Rect>{
              for (final entry in badgeFinders.entries)
                entry.key: tester.getRect(entry.value),
            };
            final keys = rects.keys.toList();
            for (var i = 0; i < keys.length; i++) {
              for (var j = i + 1; j < keys.length; j++) {
                final a = rects[keys[i]]!;
                final b = rects[keys[j]]!;
                expect(
                  a.overlaps(b),
                  isFalse,
                  reason:
                      'scale=$scale ext=$ext h=$h: ${keys[i]} ($a) overlaps ${keys[j]} ($b)',
                );
              }
            }
          }
        }
      }
    },
  );

  testWidgets(
    'SearchScreen Followed Tags, Page 750 / keyset cursor, and open NavigationDrawer render cleanly at 320x568 and 412x915 @ 2.0x with (20,48,20,34) insets',
    (tester) async {
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accountRepo = AccountRepository(prefs);
      await accountRepo.load();
      await accountRepo.saveAndActivate(host: 'https://e926.net');
      final settingsRepo = SettingsRepository(prefs);
      await settingsRepo.load();
      await settingsRepo.setPostGridViewMode(PostGridViewMode.squarePaged);
      await settingsRepo.setHasSeenGesturesGuide(true);
      await settingsRepo.setHasSeenSearchCheatsheetGuide(true);

      final dio = Dio()..httpClientAdapter = _NewsAndPostsAdapter();
      final api = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      final followedDb = FollowedTagsDatabase.inMemory();
      await followedDb.open();
      final followedRepo = FollowedTagsRepository(
        accountRepository: accountRepo,
        settingsRepository: settingsRepo,
        apiClient: api,
        database: followedDb,
      );
      await followedRepo.initialize();
      await followedRepo.followTag('fox');
      addTearDown(() {
        followedRepo.dispose();
        accountRepo.dispose();
        settingsRepo.dispose();
      });

      for (final size in const [Size(320, 568), Size(412, 915)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        tester.view.padding = const FakeViewPadding(
          left: 20,
          top: 48,
          right: 20,
          bottom: 34,
        );
        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            theme: buildAppTheme(brightness: Brightness.dark)
                .copyWith(platform: TargetPlatform.linux),
            home: MediaQuery(
              data: MediaQueryData(
                size: size,
                padding: const EdgeInsets.fromLTRB(20, 48, 20, 34),
                textScaler: const TextScaler.linear(2.0),
              ),
              child: SearchScreen(
                accountRepository: accountRepo,
                settingsRepository: settingsRepo,
                followedTagsRepository: followedRepo,
                apiClient: api,
                enableOnboardingGuides: false,
                autocompleteDebounce: Duration.zero,
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);

        // Jump to Page 750 via _JumpToPageDialog
        await tester.tap(find.byKey(const ValueKey('page_indicator_button')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('jump_to_page_input')),
          '750',
        );
        await tester.tap(find.byKey(const ValueKey('jump_to_page_submit')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('Page 750'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Open NavigationDrawer at 2.0x and scroll to Followed Tags
        await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(NavigationDrawer), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('Followed Tags'),
          150,
          scrollable: find.descendant(
            of: find.byType(NavigationDrawer),
            matching: find.byType(Scrollable),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('Followed Tags'));
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'PostGridTile renders across Light, Dark, and AMOLED at 2.0x with AppStatusPill, >=11sp text, zero scaleDown, and 44x44 more target',
    (tester) async {
      final themes = <(String, ThemeData)>[
        ('light', buildAppTheme(brightness: Brightness.light)),
        ('dark', buildAppTheme(brightness: Brightness.dark)),
        (
          'amoled',
          buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
        ),
      ];
      const post = PostSummary(
        id: 9401,
        width: 800,
        height: 1000,
        fileExt: 'webm',
        score: 1234,
        favCount: 5678,
        rating: 'e',
        duration: 42.5,
        previewUrl: 'https://static1.e621.net/data/preview/9401.jpg',
        previewWebp: null,
        sampleUrl: null,
        fileUrl: 'https://static1.e621.net/data/9401.webm',
        isFavorited: true,
      );

      for (final entry in themes) {
        for (final blurred in [false, true]) {
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('tile_${entry.$1}_$blurred'),
              theme: entry.$2,
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(320, 568),
                  textScaler: TextScaler.linear(2.0),
                ),
                child: Scaffold(
                  body: Center(
                    child: SizedBox(
                      width: 152,
                      height: 210,
                      child: PostGridTile(
                        post: post,
                        onTap: () {},
                        isBlurredByBlacklist: blurred,
                        feedReasonTags: blurred ? const [] : const ['fox_tail'],
                        onDismissFromFeed: blurred ? null : () {},
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          expect(
            tester.takeException(),
            isNull,
            reason: 'PostGridTile ${entry.$1} blurred=$blurred overflow',
          );
          expect(find.byType(FittedBox), findsNothing);
          for (final el in find.byType(RichText).evaluate()) {
            final p = el.renderObject! as RenderParagraph;
            expect(p.text.style?.fontSize ?? 14.0, greaterThanOrEqualTo(11.0));
          }
          if (blurred) {
            expect(find.byType(AppStatusPill), findsOneWidget);
            expect(find.text('Blacklisted'), findsOneWidget);
          } else {
            expect(
              find.byKey(const ValueKey('feed_reason_pill_9401')),
              findsNothing,
            );
            expect(find.textContaining('Because you like'), findsNothing);
            final dismissBtn = find.byKey(
              const ValueKey('feed_tile_not_interested_9401'),
            );
            expect(dismissBtn, findsOneWidget);
            final dismissSize = tester.getSize(dismissBtn);
            expect(dismissSize.width, greaterThanOrEqualTo(44.0));
            expect(dismissSize.height, greaterThanOrEqualTo(44.0));
          }
        }
      }
    },
  );

  testWidgets(
    'FiltersSheet renders across Light, Dark, and AMOLED at 320x568 @ 2.0x with ExpressiveHeaderBar and zero ElevatedButton',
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
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('filters_${entry.$1}'),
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
                      onPressed: () => showFiltersSheet(
                        context: context,
                        initialFilters: const SearchFilters(),
                      ),
                      child: const Text('Filters'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Filters'));
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'FiltersSheet ${entry.$1} overflow at 320x568 @ 2.0x',
        );
        expect(find.byType(ExpressiveHeaderBar), findsOneWidget);
        expect(find.byType(ElevatedButton), findsNothing);
      }
    },
  );

  testWidgets(
    'FiltersSheet Rating subpage scrolls cleanly and applies Safe filter at 320x568 @ 2.0x without hit-test occlusion',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      for (final padding in const [
        EdgeInsets.zero,
        EdgeInsets.fromLTRB(20, 48, 20, 34),
      ]) {
        SearchFilters? applied;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(
              brightness: Brightness.dark,
              useAmoledDark: true,
            ),
            home: MediaQuery(
              data: MediaQueryData(
                size: const Size(320, 568),
                padding: padding,
                textScaler: const TextScaler.linear(2.0),
              ),
              child: Scaffold(
                body: Builder(
                  builder: (context) => Center(
                    child: FilledButton(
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
          ),
        );

        await tester.tap(find.text('Filters'));
        await tester.pumpAndSettle();

        // Rating is directly inline on open (advanced categories hidden).
        expect(find.text('Post Status'), findsNothing);
        final safeChip = find.widgetWithText(FilterChip, 'Safe');
        await tester.scrollUntilVisible(
          safeChip,
          120,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.pumpAndSettle();

        final safeRect = tester.getRect(safeChip);
        final resetRect = tester.getRect(find.text('Reset all'));
        expect(
          safeRect.center.dy,
          lessThan(resetRect.top),
          reason:
              'Safe chip center ($safeRect) must clear footer Reset all ($resetRect) for padding=$padding',
        );

        await tester.tap(safeChip);
        await tester.pumpAndSettle();

        // Swipe up the top mini bar to reveal advanced categories and sweep
        // every subpage to confirm zero overflow at 320x568 @ 2.0x and verify
        // system back returns to Filters menu instead of closing the sheet.
        await tester.drag(
          find.byKey(const ValueKey('filters_drag_handle_bar')),
          const Offset(0, -120),
        );
        await tester.pumpAndSettle();

        for (final category in const [
          'Post Status',
          'Date',
          'Thresholds & Counts',
          'Dimensions & Media',
          'Metadata & Flags',
        ]) {
          final tile = find.text(category);
          await tester.scrollUntilVisible(
            tile,
            120,
            scrollable: find.byType(Scrollable).last,
          );
          await tester.pumpAndSettle();
          await tester.tap(tile);
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason:
                'FiltersSheet $category overflow at 320x568 @ 2.0x (padding=$padding)',
          );
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.text('Apply'), findsOneWidget);
        }

        final applyBtn = find.text('Apply');
        await tester.ensureVisible(applyBtn);
        await tester.pumpAndSettle();
        await tester.tap(applyBtn);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(applied?.ratings, contains('s'));
      }
    },
  );

  testWidgets(
    'NavigationDrawer persists and restores its exact scroll offset across close/reopen and section switches',
    (tester) async {
      tester.view.physicalSize = const Size(412, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      addTearDown(() {
        deps.accountRepo.dispose();
        deps.settingsRepo.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: SearchScreen(
            accountRepository: deps.accountRepo,
            settingsRepository: deps.settingsRepo,
            apiClient: deps.api,
            enableOnboardingGuides: false,
            autocompleteDebounce: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Open drawer and scroll down to a non-zero offset.
      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationDrawer), findsOneWidget);

      ScrollableState drawerScrollable() => tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byType(NavigationDrawer),
              matching: find.byType(Scrollable),
            )
            .first,
      );

      final maxExtent = drawerScrollable().position.maxScrollExtent;
      expect(maxExtent, greaterThan(120.0));
      final targetOffset = (maxExtent * 0.6).clamp(100.0, maxExtent);
      drawerScrollable().position.jumpTo(targetOffset);
      await tester.pumpAndSettle();
      final savedOffset = drawerScrollable().position.pixels;
      expect(savedOffset, closeTo(targetOffset, 1.0));

      // 2. Close drawer completely (unmounts NavigationDrawer).
      Navigator.of(tester.element(find.byType(NavigationDrawer))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(NavigationDrawer), findsNothing);

      // 3. Reopen drawer -> exact scroll offset is restored.
      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationDrawer), findsOneWidget);
      expect(drawerScrollable().position.pixels, closeTo(savedOffset, 1.0));

      // 4. Switch to another section from the drawer, reopen -> still preserved.
      await tester.scrollUntilVisible(
        find.text('Settings'),
        120,
        scrollable: find
            .descendant(
              of: find.byType(NavigationDrawer),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      final afterSecondScroll = drawerScrollable().position.pixels;
      expect(afterSecondScroll, greaterThan(0));

      Navigator.of(tester.element(find.byType(NavigationDrawer))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      expect(
        drawerScrollable().position.pixels,
        closeTo(afterSecondScroll, 1.0),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Switching sections via drawer and returning from pushed section routes NEVER auto-opens the keyboard',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      addTearDown(() {
        deps.accountRepo.dispose();
        deps.settingsRepo.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: SearchScreen(
            accountRepository: deps.accountRepo,
            settingsRepository: deps.settingsRepo,
            apiClient: deps.api,
            enableOnboardingGuides: false,
            autocompleteDebounce: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();

      FocusNode searchBarFocusNode() {
        final field = tester.widget<TextField>(
          find.descendant(
            of: find.byKey(const ValueKey('search_bar_input')),
            matching: find.byType(TextField),
          ),
        );
        return field.focusNode!;
      }

      // Focus the search bar first so Flutter's FocusScope records it in
      // _focusedChildren (the exact trigger for accidental focus restoration).
      await tester.tap(find.byKey(const ValueKey('search_bar_input')));
      await tester.pumpAndSettle();
      expect(searchBarFocusNode().hasFocus, isTrue);

      // 1. Switch across Feed, Hot, Favorites, History via the hamburger menu.
      for (final label in const ['Feed', 'Hot', 'Favorites', 'History']) {
        await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
        await tester.pumpAndSettle();
        final target = find.descendant(
          of: find.byType(NavigationDrawer),
          matching: find.text(label),
        );
        await tester.scrollUntilVisible(
          target,
          120,
          scrollable: find
              .descendant(
                of: find.byType(NavigationDrawer),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();

        expect(
          searchBarFocusNode().hasFocus,
          isFalse,
          reason: 'Switching to $label must not refocus search bar',
        );
        expect(
          tester.testTextInput.isVisible,
          isFalse,
          reason: 'Switching to $label must not open keyboard',
        );
      }

      // 2. Focus search bar again, open Pools via drawer, then pop back.
      await tester.tap(find.byKey(const ValueKey('search_bar_input')));
      await tester.pumpAndSettle();
      expect(searchBarFocusNode().hasFocus, isTrue);

      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      final poolsTile = find.byKey(const ValueKey('drawer_section_pools'));
      await tester.scrollUntilVisible(
        poolsTile,
        120,
        scrollable: find
            .descendant(
              of: find.byType(NavigationDrawer),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(poolsTile);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pools_screen')), findsOneWidget);
      expect(
        tester.testTextInput.isVisible,
        isFalse,
        reason: 'PoolsScreen must not open keyboard on mount',
      );

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('search_bar_input')), findsOneWidget);
      expect(searchBarFocusNode().hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);

      // 3. Open Tag Proposals via Quick Jump while search bar is focused, then pop back.
      await tester.tap(find.byKey(const ValueKey('search_bar_input')));
      await tester.enterText(
        find.byKey(const ValueKey('search_bar_input')),
        'tag proposals',
      );
      await tester.pumpAndSettle();
      final quickJump = find.byKey(const ValueKey('quick_jump_tag_proposals'));
      expect(quickJump, findsOneWidget);
      await tester.tap(quickJump);
      await tester.pumpAndSettle();
      expect(
        tester.testTextInput.isVisible,
        isFalse,
        reason: 'TagProposalsScreen must not open keyboard on mount',
      );

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(searchBarFocusNode().hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);

      // 4. Deliberate tap on search bar still focuses cleanly afterwards.
      await tester.tap(find.byKey(const ValueKey('search_bar_input')));
      await tester.pumpAndSettle();
      expect(searchBarFocusNode().hasFocus, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Vertical and diagonal grid scrolls beat hamburger drawer swipe while deliberate horizontal swipe still opens drawer',
    (tester) async {
      tester.view.physicalSize = const Size(412, 840);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accountRepo = AccountRepository(prefs);
      await accountRepo.load();
      await accountRepo.saveAndActivate(host: 'https://e926.net');
      final settingsRepo = SettingsRepository(prefs);
      await settingsRepo.load();
      final dio = Dio()..httpClientAdapter = _ManyPostsAdapter(count: 24);
      final api = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      addTearDown(() {
        accountRepo.dispose();
        settingsRepo.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: SearchScreen(
            accountRepository: accountRepo,
            settingsRepository: settingsRepo,
            apiClient: api,
            enableOnboardingGuides: false,
            autocompleteDebounce: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
      expect(scaffold.drawerEdgeDragWidth, 112.0);

      final gridScrollable = tester.state<ScrollableState>(
        find.descendant(
          of: find.byType(CustomScrollView),
          matching: find.byType(Scrollable),
        ),
      );
      expect(gridScrollable.position.maxScrollExtent, greaterThan(200));

      // Diagonal thumb scrolls down with natural right drift must scroll posts
      // and NEVER open the drawer.
      for (final delta in const [
        Offset(0, -240),
        Offset(65, -220),
        Offset(90, -180),
        Offset(55, 180),
      ]) {
        await tester.dragFrom(const Offset(200, 420), delta);
        await tester.pumpAndSettle();
        expect(
          find.byType(NavigationDrawer),
          findsNothing,
          reason: 'Scroll gesture $delta must not open drawer',
        );
      }
      expect(gridScrollable.position.pixels, greaterThan(0));

      // Short slow horizontal nudge (< 80dp) must NOT open drawer.
      await tester.dragFrom(const Offset(180, 320), const Offset(55, 0));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationDrawer), findsNothing);

      // Wrong-direction horizontal swipe must NOT open drawer in right-handed mode.
      await tester.dragFrom(const Offset(300, 320), const Offset(-200, 0));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationDrawer), findsNothing);

      // Deliberate left-edge horizontal swipe DOES open the drawer.
      await tester.dragFrom(const Offset(10, 320), const Offset(240, 0));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationDrawer), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'SearchScreen above-bar inactive action icons match Refresh icon color (onSurfaceVariant) while active toggle keeps highlight',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      addTearDown(() {
        deps.accountRepo.dispose();
        deps.settingsRepo.dispose();
      });

      for (final btn in SearchBarButton.values) {
        await deps.settingsRepo.setSearchBarButtonVisible(btn, true);
      }

      final theme = buildAppTheme(brightness: Brightness.dark);
      final colors = theme.colorScheme;

      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: SearchScreen(
            accountRepository: deps.accountRepo,
            settingsRepository: deps.settingsRepo,
            apiClient: deps.api,
            enableOnboardingGuides: false,
            autocompleteDebounce: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();

      IconThemeData iconThemeInside(Key buttonKey) {
        final iconFinder = find.descendant(
          of: find.byKey(buttonKey),
          matching: find.byType(Icon),
        );
        return IconTheme.of(tester.element(iconFinder.first));
      }

      final refreshTheme = iconThemeInside(
        const ValueKey('refresh_posts_button'),
      );
      final filtersTheme = iconThemeInside(const ValueKey('filters_button'));
      final saveTheme = iconThemeInside(const ValueKey('save_search_button'));
      final modeTheme = iconThemeInside(
        const ValueKey('search_mode_toggle_button'),
      );

      expect(refreshTheme.color, colors.onSurfaceVariant);
      expect(filtersTheme.color, refreshTheme.color);
      expect(saveTheme.color, refreshTheme.color);
      expect(modeTheme.color, refreshTheme.color);
      expect(filtersTheme.size, 24.0);
      expect(saveTheme.size, 24.0);
      expect(modeTheme.size, 24.0);

      // Activating Semantic Search gives search_mode_toggle_button its active
      // container foreground while leaving other inactive icons unchanged.
      await tester.tap(find.byKey(const ValueKey('search_mode_toggle_button')));
      await tester.pumpAndSettle();

      final activeModeTheme = iconThemeInside(
        const ValueKey('search_mode_toggle_button'),
      );
      expect(activeModeTheme.color, colors.onTertiaryContainer);
      expect(
        iconThemeInside(const ValueKey('filters_button')).color,
        colors.onSurfaceVariant,
      );
      expect(
        iconThemeInside(const ValueKey('save_search_button')).color,
        colors.onSurfaceVariant,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'TagSuggestionsPanel docks snugly 8dp above SearchBar, hides AppActionPill/AppPagerPill while open, restores them on dismiss, and fits above tall keyboard without clipping status bar',
    (tester) async {
      addTearDown(tester.view.reset);

      for (final keyboardInset in const [0.0, 320.0]) {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;

        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final accountRepo = AccountRepository(prefs);
        await accountRepo.load();
        await accountRepo.saveAndActivate(host: 'https://e926.net');
        final settingsRepo = SettingsRepository(prefs);
        await settingsRepo.load();
        await settingsRepo.setPostGridViewMode(PostGridViewMode.squarePaged);
        addTearDown(() {
          accountRepo.dispose();
          settingsRepo.dispose();
        });

        final dio = Dio()..httpClientAdapter = _AutocompletePostsAdapter();
        final api = E621ApiClient(
          dio: dio,
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        );

        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('snug_suggestions_kb_$keyboardInset'),
            theme: buildAppTheme(brightness: Brightness.dark)
                .copyWith(platform: TargetPlatform.linux),
            home: MediaQuery(
              data: MediaQueryData(
                size: const Size(412, 915),
                padding: const EdgeInsets.only(top: 24),
                viewInsets: EdgeInsets.only(bottom: keyboardInset),
              ),
              child: SearchScreen(
                accountRepository: accountRepo,
                settingsRepository: settingsRepo,
                apiClient: api,
                enableOnboardingGuides: false,
                autocompleteDebounce: Duration.zero,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Before typing: AppActionPill and AppPagerPill are visible.
        expect(find.byType(AppActionPill), findsOneWidget);
        expect(find.byType(AppPagerPill), findsOneWidget);
        expect(find.byType(TagSuggestionsPanel), findsNothing);

        // Type 'gore' to open tag suggestions.
        final searchInput = find.byKey(const ValueKey('search_bar_input'));
        await tester.tap(searchInput);
        await tester.enterText(searchInput, 'gore');
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(TagSuggestionsPanel), findsOneWidget);
        expect(
          find.byType(AppActionPill),
          findsNothing,
          reason:
              'AppActionPill must hide while tag recommendations are open (kb=$keyboardInset)',
        );
        expect(
          find.byType(AppPagerPill),
          findsNothing,
          reason:
              'AppPagerPill must hide while tag recommendations are open (kb=$keyboardInset)',
        );

        final suggestionsRect = tester.getRect(
          find.byType(TagSuggestionsPanel),
        );
        final searchBarRect = tester.getRect(find.byType(AppBottomSearchBar));
        final gap = searchBarRect.top - suggestionsRect.bottom;
        expect(
          gap,
          closeTo(kBottomChromeGap, 1.0),
          reason:
              'TagSuggestionsPanel must sit snugly 8dp above AppBottomSearchBar (kb=$keyboardInset, actual=$gap)',
        );
        expect(gap, lessThanOrEqualTo(16.0));
        expect(
          suggestionsRect.top,
          greaterThanOrEqualTo(24.0),
          reason:
              'TagSuggestionsPanel must never clip under the 24dp top status bar (kb=$keyboardInset)',
        );

        // Selecting a suggestion dismisses the panel and restores AppActionPill immediately.
        await tester.tap(find.text('gore').first);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(TagSuggestionsPanel), findsNothing);
        expect(
          find.byType(AppActionPill),
          findsOneWidget,
          reason:
              'AppActionPill must immediately reappear once suggestions dismiss (kb=$keyboardInset)',
        );
        expect(find.byType(AppPagerPill), findsOneWidget);
      }
    },
  );

  testWidgets(
    'TagSuggestionsPanel + keyboard open (viewInsets.bottom=320) stays snug with zero overflow across {Light, Dark, AMOLED} x 320x568 @ 2.0x',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final themes = <(String, ThemeData)>[
        ('light', buildAppTheme(brightness: Brightness.light)),
        ('dark', buildAppTheme(brightness: Brightness.dark)),
        (
          'amoled',
          buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
        ),
      ];

      for (final (themeName, theme) in themes) {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final accountRepo = AccountRepository(prefs);
        await accountRepo.load();
        await accountRepo.saveAndActivate(host: 'https://e926.net');
        final settingsRepo = SettingsRepository(prefs);
        await settingsRepo.load();
        await settingsRepo.setPostGridViewMode(PostGridViewMode.squarePaged);
        addTearDown(() {
          accountRepo.dispose();
          settingsRepo.dispose();
        });

        final dio = Dio()..httpClientAdapter = _AutocompletePostsAdapter();
        final api = E621ApiClient(
          dio: dio,
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        );

        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('compact_kb_matrix_$themeName'),
            theme: theme.copyWith(platform: TargetPlatform.android),
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                padding: EdgeInsets.only(top: 24),
                viewInsets: EdgeInsets.only(bottom: 320),
                textScaler: TextScaler.linear(2.0),
              ),
              child: SearchScreen(
                accountRepository: accountRepo,
                settingsRepository: settingsRepo,
                apiClient: api,
                enableOnboardingGuides: false,
                autocompleteDebounce: Duration.zero,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final searchInput = find.byKey(const ValueKey('search_bar_input'));
        await tester.tap(searchInput);
        await tester.enterText(searchInput, 'gore');
        await tester.pumpAndSettle();

        expect(
          tester.takeException(),
          isNull,
          reason: '$themeName 320x568 @ 2.0x with keyboard should not overflow',
        );
        expect(find.byType(TagSuggestionsPanel), findsOneWidget);
        expect(find.byType(AppActionPill), findsNothing);

        final suggestionsRect = tester.getRect(
          find.byType(TagSuggestionsPanel),
        );
        final searchBarRect = tester.getRect(find.byType(AppBottomSearchBar));
        final gap = searchBarRect.top - suggestionsRect.bottom;
        expect(
          gap,
          closeTo(kBottomChromeGap, 1.0),
          reason: '$themeName snug 8dp gap above search bar',
        );
        expect(gap, lessThanOrEqualTo(16.0));
        expect(
          suggestionsRect.top,
          greaterThanOrEqualTo(24.0),
          reason:
              '$themeName 320x568 @ 2.0x must never clip under the top status bar',
        );

        // Dismiss by selecting a suggestion -> AppActionPill immediately reappears.
        await tester.tap(find.text('gore').first);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(TagSuggestionsPanel), findsNothing);
        expect(find.byType(AppActionPill), findsOneWidget);
      }
    },
  );
}

class _AutocompletePostsAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    final Object body;
    if (path.endsWith('/tags/autocomplete.json')) {
      body = [
        {'id': 1, 'name': 'gore', 'post_count': 42000, 'category': 0},
        {'id': 2, 'name': 'gore_warning', 'post_count': 12500, 'category': 0},
        {'id': 3, 'name': 'gorgeous', 'post_count': 8300, 'category': 0},
        {'id': 4, 'name': 'gore_art', 'post_count': 5400, 'category': 0},
        {'id': 5, 'name': 'gore_fx', 'post_count': 2100, 'category': 0},
        {'id': 6, 'name': 'gore_scene', 'post_count': 950, 'category': 0},
      ];
    } else if (path.endsWith('/posts.json')) {
      body = {
        'posts': [
          {
            'id': 1001,
            'file': {
              'width': 800,
              'height': 600,
              'ext': 'png',
              'size': 12345,
              'url': 'https://static1.e621.net/data/1001.png',
            },
            'preview': {
              'width': 150,
              'height': 112,
              'url': 'https://static1.e621.net/data/preview/1001.jpg',
            },
            'sample': {'has': false, 'width': 800, 'height': 600, 'url': null},
            'score': {'up': 12, 'down': -1, 'total': 11},
            'fav_count': 7,
            'is_favorited': false,
            'rating': 's',
            'tags': {
              'general': ['fox'],
              'species': [],
              'character': [],
              'copyright': [],
              'artist': ['test_artist'],
              'invalid': [],
              'lore': [],
              'meta': [],
            },
            'relationships': {
              'parent_id': null,
              'has_children': false,
              'children': <int>[],
            },
            'sources': <String>[],
            'description': '',
          },
        ],
      };
    } else {
      body = const <Object>[];
    }
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _ManyPostsAdapter implements HttpClientAdapter {
  _ManyPostsAdapter({required this.count});

  final int count;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    final Object body;
    if (path.endsWith('/posts.json')) {
      body = {
        'posts': [
          for (var i = 0; i < count; i++)
            {
              'id': 3000 + i,
              'file': {
                'width': 800,
                'height': 1000,
                'ext': 'png',
                'size': 12345,
                'url': 'https://static1.e621.net/data/${3000 + i}.png',
              },
              'preview': {
                'width': 150,
                'height': 188,
                'url': 'https://static1.e621.net/data/preview/${3000 + i}.jpg',
              },
              'sample': {
                'has': false,
                'width': 800,
                'height': 1000,
                'url': null,
              },
              'score': {'up': 12, 'down': -1, 'total': 11},
              'fav_count': 7,
              'is_favorited': false,
              'rating': 's',
              'tags': {
                'general': ['fox'],
                'species': [],
                'character': [],
                'copyright': [],
                'artist': ['test_artist'],
                'invalid': [],
                'lore': [],
                'meta': [],
              },
              'relationships': {
                'parent_id': null,
                'has_children': false,
                'children': <int>[],
              },
              'sources': <String>[],
              'description': '',
            },
        ],
      };
    } else {
      body = const <Object>[];
    }
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _NewsAndPostsAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    final Object body;
    if (path.endsWith('/news_updates.json')) {
      body = [
        {
          'id': 99,
          'creator_id': 1,
          'creator_name': 'admin',
          'message': 'Latest site announcement',
          'created_at': '2026-11-20T00:00:00.000Z',
        },
      ];
    } else if (path.endsWith('/posts.json')) {
      body = {
        'posts': [
          {
            'id': 1001,
            'file': {
              'width': 800,
              'height': 600,
              'ext': 'png',
              'size': 12345,
              'url': 'https://static1.e621.net/data/1001.png',
            },
            'preview': {
              'width': 150,
              'height': 112,
              'url': 'https://static1.e621.net/data/preview/1001.jpg',
            },
            'sample': {'has': false, 'width': 800, 'height': 600, 'url': null},
            'score': {'up': 12, 'down': -1, 'total': 11},
            'fav_count': 7,
            'is_favorited': false,
            'rating': 's',
            'tags': {
              'general': ['fox'],
              'species': [],
              'character': [],
              'copyright': [],
              'artist': ['test_artist'],
              'invalid': [],
              'lore': [],
              'meta': [],
            },
            'relationships': {
              'parent_id': null,
              'has_children': false,
              'children': <int>[],
            },
            'sources': <String>[],
            'description': '',
          },
        ],
      };
    } else {
      body = const <Object>[];
    }
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _SyncingFollowedTagsRepo extends FollowedTagsRepository {
  _SyncingFollowedTagsRepo({
    required super.accountRepository,
    required super.settingsRepository,
    required super.apiClient,
    FollowedTagsDatabase? database,
  }) : super(database: database ?? FollowedTagsDatabase.inMemory());

  @override
  FollowedTagsSyncProgress get syncProgress => const FollowedTagsSyncProgress(
    isSyncing: true,
    completed: 3,
    total: 10,
    statusLabel: 'Syncing followed tags batch 3/10 (long label test)...',
  );
}

class _EdgeStatePostsAdapter implements HttpClientAdapter {
  _EdgeStatePostsAdapter({required this.mode});

  final String mode;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    if (path.endsWith('/posts.json')) {
      if (mode == 'error') {
        return ResponseBody.fromString(
          jsonEncode({'success': false, 'message': 'Server error'}),
          500,
          headers: {
            Headers.contentTypeHeader: ['application/json; charset=utf-8'],
          },
        );
      }
      final page = options.uri.queryParameters['page'] ?? '1';
      final isFirstPage = page == '1';
      return ResponseBody.fromString(
        jsonEncode({
          'posts': isFirstPage
              ? [
                  {
                    'id': 1001,
                    'file': {
                      'width': 800,
                      'height': 600,
                      'ext': 'png',
                      'size': 12345,
                      'url': 'https://static1.e621.net/data/1001.png',
                    },
                    'preview': {
                      'width': 150,
                      'height': 112,
                      'url': 'https://static1.e621.net/data/preview/1001.jpg',
                    },
                    'sample': {
                      'has': false,
                      'width': 800,
                      'height': 600,
                      'url': null,
                    },
                    'score': {'up': 12, 'down': -1, 'total': 11},
                    'fav_count': 7,
                    'is_favorited': false,
                    'rating': 's',
                    'tags': {
                      'general': ['fox'],
                      'species': [],
                      'character': [],
                      'copyright': [],
                      'artist': ['test_artist'],
                      'invalid': [],
                      'lore': [],
                      'meta': [],
                    },
                    'relationships': {
                      'parent_id': null,
                      'has_children': false,
                      'children': <int>[],
                    },
                    'sources': <String>[],
                    'description': '',
                  },
                ]
              : <Object>[],
        }),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json; charset=utf-8'],
        },
      );
    }
    return ResponseBody.fromString(
      jsonEncode(const <Object>[]),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
