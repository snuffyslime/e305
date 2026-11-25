import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/post_viewer/post_details_panel.dart';
import 'package:e305/ui/post_viewer/post_media_view.dart';
import 'package:e305/ui/post_viewer/post_viewer_screen.dart';
import 'package:e305/ui/search/post_grid_tile.dart';
import 'package:e305/ui/search/search_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SamplePostsAdapter implements HttpClientAdapter {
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
            'url': null,
          },
          'preview': {'width': 150, 'height': 112, 'url': null},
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
  final dio = Dio()..httpClientAdapter = _SamplePostsAdapter();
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
  test('SettingsRepository persists and backs up leftHandedMode', () async {
    final deps = await _buildDeps();
    expect(deps.settingsRepo.settings.leftHandedMode, isFalse);

    await deps.settingsRepo.setLeftHandedMode(true);
    expect(deps.settingsRepo.settings.leftHandedMode, isTrue);

    final reloaded = SettingsRepository(deps.prefs);
    await reloaded.load();
    expect(reloaded.settings.leftHandedMode, isTrue);

    final backupJson = reloaded.settings.toJson();
    expect(backupJson['leftHandedMode'], isTrue);

    await reloaded.setLeftHandedMode(false);
    expect(reloaded.settings.leftHandedMode, isFalse);

    await reloaded.restoreFromJson(backupJson);
    expect(reloaded.settings.leftHandedMode, isTrue);
  });

  testWidgets(
    'SearchScreen mirrors drawer, swipe direction, search bar, and batch bar in left-handed mode',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      await tester.pumpWidget(
        MaterialApp(
          home: SearchScreen(
            accountRepository: deps.accountRepo,
            settingsRepository: deps.settingsRepo,
            apiClient: deps.api,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Default right-handed mode: menu button on the left, filters on the right.
      var scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
      expect(scaffold.drawer, isNotNull);
      expect(scaffold.endDrawer, isNull);
      expect(
        tester.getCenter(find.byKey(const ValueKey('drawer_menu_button'))).dx,
        lessThan(
          tester.getCenter(find.byKey(const ValueKey('filters_button'))).dx,
        ),
      );

      // Enable left-handed mode live.
      await deps.settingsRepo.setLeftHandedMode(true);
      await tester.pumpAndSettle();

      scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
      expect(scaffold.drawer, isNull);
      expect(scaffold.endDrawer, isNotNull);
      expect(
        tester.getCenter(find.byKey(const ValueKey('drawer_menu_button'))).dx,
        greaterThan(
          tester.getCenter(find.byKey(const ValueKey('filters_button'))).dx,
        ),
      );

      // Tapping the menu button opens the right-side endDrawer.
      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('drawer_section_settings')), findsOneWidget);

      // Close endDrawer and verify right-edge swipe opens endDrawer.
      Navigator.of(tester.element(find.byKey(const ValueKey('drawer_section_settings')))).pop();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('drawer_section_settings')), findsNothing);

      await tester.dragFrom(const Offset(790, 400), const Offset(-250, 0));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('drawer_section_settings')), findsOneWidget);

      // Close endDrawer and enter multi-select to verify mirrored _BatchActionBar.
      Navigator.of(tester.element(find.byKey(const ValueKey('drawer_section_settings')))).pop();
      await tester.pumpAndSettle();

      await tester.longPress(find.byType(PostGridTile).first);
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(find.byKey(const ValueKey('batch_select_all_button'))).dx,
        lessThan(
          tester.getCenter(find.byKey(const ValueKey('batch_clear_selection_button'))).dx,
        ),
      );
    },
  );

  testWidgets(
    'PostViewerScreen mirrors action bar pills and wide split panes in left-handed mode',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      const post = PostSummary(
        id: 1001,
        fileExt: 'png',
        width: 800,
        height: 600,
        duration: null,
        previewUrl: null,
        previewWebp: null,
        sampleUrl: null,
        fileUrl: null,
        score: 11,
        favCount: 7,
        isFavorited: false,
        rating: 's',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: PostViewerScreen(
            posts: const [post],
            initialIndex: 0,
            accountRepository: deps.accountRepo,
            settingsRepository: deps.settingsRepo,
            apiClient: deps.api,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Default right-handed wide layout: media on left, details on right;
      // Upvote pill before Favorite pill.
      expect(
        tester.getCenter(find.byType(PostMediaView)).dx,
        lessThan(tester.getCenter(find.byType(PostDetailsPanel)).dx),
      );
      expect(
        tester.getCenter(find.byKey(const ValueKey('post_upvote_button'))).dx,
        lessThan(
          tester.getCenter(find.byKey(const ValueKey('post_favorite_button'))).dx,
        ),
      );

      // Enable left-handed mode live.
      await deps.settingsRepo.setLeftHandedMode(true);
      await tester.pumpAndSettle();

      // Details panel moves to the left of the media pane; Favorite moves before Upvote.
      expect(
        tester.getCenter(find.byType(PostDetailsPanel)).dx,
        lessThan(tester.getCenter(find.byType(PostMediaView)).dx),
      );
      expect(
        tester.getCenter(find.byKey(const ValueKey('post_favorite_button'))).dx,
        lessThan(
          tester.getCenter(find.byKey(const ValueKey('post_upvote_button'))).dx,
        ),
      );
    },
  );

  testWidgets(
    'Returning from PostViewerScreen does not refocus search bar or reopen keyboard',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      await tester.pumpWidget(
        MaterialApp(
          home: SearchScreen(
            accountRepository: deps.accountRepo,
            settingsRepository: deps.settingsRepo,
            apiClient: deps.api,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Focus the search bar and enter text (simulating keyboard open).
      await tester.tap(find.byKey(const ValueKey('search_bar_input')));
      await tester.pumpAndSettle();
      final searchField = tester.widget<EditableText>(
        find.descendant(
          of: find.byKey(const ValueKey('search_bar_input')),
          matching: find.byType(EditableText),
        ),
      );
      expect(searchField.focusNode.hasFocus, isTrue);

      // Tap a post tile to open PostViewerScreen.
      await tester.tap(find.byType(PostGridTile).first);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.byType(PostViewerScreen), findsOneWidget);

      // Navigate back from PostViewerScreen -> search bar must NOT regain focus.
      Navigator.of(tester.element(find.byType(PostViewerScreen))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(PostViewerScreen), findsNothing);
      expect(searchField.focusNode.hasFocus, isFalse);
    },
  );
}
