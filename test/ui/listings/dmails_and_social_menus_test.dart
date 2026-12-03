import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/ui/listings/listing_scaffold_widgets.dart';
import 'package:e305/ui/listings/social_listings_screens.dart';
import 'package:e305/ui/social/news_and_mascots_screens.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SocialMenuMockAdapter implements HttpClientAdapter {
  final List<String> requests = [];
  final List<String> mutations = [];

  List<Map<String, dynamic>> dmails = [
    {
      'id': 101,
      'title': 'Commission update',
      'body': 'Your sketch is ready!',
      'from_name': 'artist_fox',
      'to_name': 'tester',
      'is_read': false,
      'created_at': '2026-11-22T10:00:00.000Z',
    },
    {
      'id': 102,
      'title': 'Tag alias feedback',
      'body': 'Thanks for voting on the BUR.',
      'from_name': 'tagger_wolf',
      'to_name': 'tester',
      'is_read': false,
      'created_at': '2026-11-22T09:00:00.000Z',
    },
    {
      'id': 103,
      'title': 'Welcome to e926',
      'body': 'Please read the site rules.',
      'from_name': 'admin_otter',
      'to_name': 'tester',
      'is_read': true,
      'created_at': '2026-11-22T08:00:00.000Z',
    },
  ];

  Map<int, List<Map<String, dynamic>>> newsByPage = {
    1: [
      {
        'id': 201,
        'creator_id': 1,
        'creator_name': 'admin_fox',
        'message': 'Autumn mascot contest winners are now live!',
        'created_at': '2026-11-20T12:00:00.000Z',
        'updated_at': '2026-11-20T12:00:00.000Z',
      },
      {
        'id': 202,
        'creator_id': 2,
        'creator_name': 'mod_wolf',
        'message': 'Scheduled database maintenance window this Sunday.',
        'created_at': '2026-11-18T09:00:00.000Z',
        'updated_at': '2026-11-18T09:00:00.000Z',
      },
      {
        'id': 203,
        'creator_id': 3,
        'creator_name': 'dev_lynx',
        'message': 'New tag implication guidelines have been published.',
        'created_at': '2026-11-15T15:00:00.000Z',
        'updated_at': '2026-11-15T15:00:00.000Z',
      },
    ],
  };

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    final method = options.method.toUpperCase();
    requests.add('$method $path?${options.queryParameters}');
    if (method != 'GET') {
      mutations.add('$method $path');
    }

    Object body = const <Object>[];

    if (path == '/dmails.json' && method == 'GET') {
      body = dmails;
    } else if (path == '/dmails/mark_all_as_read.json' && method == 'PUT') {
      for (final item in dmails) {
        item['is_read'] = true;
      }
      return ResponseBody.fromString('', 204);
    } else if (RegExp(r'^/dmails/\d+/mark_as_read\.json$').hasMatch(path) &&
        method == 'PUT') {
      final id = int.parse(path.split('/')[2]);
      for (final item in dmails) {
        if (item['id'] == id) item['is_read'] = true;
      }
      return ResponseBody.fromString('', 204);
    } else if (RegExp(r'^/dmails/\d+/mark_as_unread\.json$').hasMatch(path) &&
        method == 'PUT') {
      final id = int.parse(path.split('/')[2]);
      for (final item in dmails) {
        if (item['id'] == id) item['is_read'] = false;
      }
      return ResponseBody.fromString('', 204);
    } else if (RegExp(r'^/dmails/\d+\.json$').hasMatch(path) &&
        method == 'DELETE') {
      final id = int.parse(path.split('/')[2].replaceAll('.json', ''));
      dmails = dmails.where((item) => item['id'] != id).toList();
      return ResponseBody.fromString('', 204);
    } else if (path == '/news_updates.json' && method == 'GET') {
      final page = int.tryParse('${options.queryParameters['page'] ?? 1}') ?? 1;
      body = newsByPage[page] ?? const <Map<String, dynamic>>[];
    } else if (path == '/blips.json' && method == 'GET') {
      body = [
        {
          'id': 50,
          'body': 'Evening sketch stream starting soon!',
          'creator_name': 'blipper_fox',
          'created_at': '2026-11-22T12:00:00.000Z',
        },
      ];
    } else if (path == '/comments.json' && method == 'GET') {
      body = [
        {
          'id': 40,
          'post_id': 777,
          'body': 'Lovely shading!',
          'score': 9,
          'creator_name': 'fan_user',
        },
      ];
    } else if (path == '/users.json' && method == 'GET') {
      body = [
        {
          'id': 60,
          'name': 'maple_wolf',
          'level': 20,
          'level_string': 'Member',
          'post_upload_count': 14,
          'favorite_count': 99,
        },
      ];
    } else if (path == '/mascots.json' && method == 'GET') {
      body = [
        {
          'id': 1,
          'display_name': 'Esix Autumn',
          'background_color': '#012e56',
          'artist_name': 'esix_artist',
          'artist_url': 'https://e621.net/artists/esix_artist',
          'active': true,
          'available_on': ['e621', 'e926'],
        },
      ];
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
    AccountRepository accountRepo,
    E621ApiClient api,
    _SocialMenuMockAdapter adapter,
  })
>
_buildDeps({bool signedIn = true}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final accountRepo = AccountRepository(prefs);
  await accountRepo.load();
  await accountRepo.saveAndActivate(
    host: 'https://e926.net',
    username: signedIn ? 'tester' : null,
    apiKey: signedIn ? 'secret_key' : null,
  );
  final adapter = _SocialMenuMockAdapter();
  final dio = Dio()..httpClientAdapter = adapter;
  final api = E621ApiClient(
    dio: dio,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
    retryDelay: Duration.zero,
  );
  return (accountRepo: accountRepo, api: api, adapter: adapter);
}

void main() {
  group('DMailsScreen uniform bottom dock & multi-select', () {
    testWidgets(
      'removes Unread chip & AppBar text, places Mark all read in AppActionPill above bottom search bar',
      (tester) async {
        final deps = await _buildDeps();

        await tester.pumpWidget(
          MaterialApp(
            home: DMailsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // No standalone Unread filter chip.
        expect(
          find.byKey(const ValueKey('dmails_unread_filter_chip')),
          findsNothing,
        );
        expect(find.widgetWithText(FilterChip, 'Unread'), findsNothing);

        // Clean top AppBar: no "Mark all read" text or action buttons.
        final appBar = find.byType(AppBar);
        expect(appBar, findsOneWidget);
        expect(
          find.descendant(of: appBar, matching: find.text('Mark all read')),
          findsNothing,
        );
        expect(find.text('Mark all read'), findsNothing);
        expect(
          find.descendant(of: appBar, matching: find.byType(IconButton)),
          findsNothing,
        );

        // Bottom search dock places Mark all read in AppActionPill above SearchBar, and Refresh inside SearchBar.
        final searchBar = find.byKey(const ValueKey('dmails_search_input'));
        final actionPill = find.byKey(
          const ValueKey('listing_search_actions_pill'),
        );
        final markAllBtn = find.byKey(
          const ValueKey('dmails_mark_all_read_button'),
        );
        final folderFilter = find.byKey(const ValueKey('dmails_folder_filter'));

        expect(searchBar, findsOneWidget);
        expect(actionPill, findsOneWidget);
        expect(
          find.descendant(of: actionPill, matching: markAllBtn),
          findsOneWidget,
        );
        expect(
          find.descendant(of: searchBar, matching: markAllBtn),
          findsNothing,
        );
        expect(
          tester.getRect(markAllBtn).bottom,
          lessThanOrEqualTo(tester.getRect(searchBar).top),
        );
        expect(
          find.descendant(
            of: markAllBtn,
            matching: find.byIcon(Icons.done_all_rounded),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: actionPill,
            matching: find.byIcon(Icons.refresh_rounded),
          ),
          findsOneWidget,
        );

        // All / Received / Sent strip sits directly above the bottom search bar.
        final filterRect = tester.getRect(folderFilter);
        final searchRect = tester.getRect(searchBar);
        expect(filterRect.bottom, lessThanOrEqualTo(searchRect.top));

        // Tapping icon-only Mark all read calls PUT /dmails/mark_all_as_read.json.
        await tester.tap(markAllBtn);
        await tester.pumpAndSettle();
        expect(
          deps.adapter.mutations,
          contains('PUT /dmails/mark_all_as_read.json'),
        );
        expect(
          find.byKey(const ValueKey('dmail_unread_dot_101')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('dmail_unread_dot_102')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'supports long-press + vertical drag multi-select, batch Mark read, batch Mark unread, and batch Delete',
      (tester) async {
        final deps = await _buildDeps();

        await tester.pumpWidget(
          MaterialApp(
            home: DMailsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('dmail_unread_dot_101')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('dmail_unread_dot_102')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('dmail_unread_dot_103')),
          findsNothing,
        );

        // Long-press on card #101 and drag down across #102 and #103.
        final card101Center = tester.getCenter(
          find.byKey(const ValueKey('dmail_card_101')),
        );
        final card102Center = tester.getCenter(
          find.byKey(const ValueKey('dmail_card_102')),
        );
        final card103Center = tester.getCenter(
          find.byKey(const ValueKey('dmail_card_103')),
        );

        final gesture = await tester.startGesture(card101Center);
        await tester.pump(kLongPressTimeout + const Duration(milliseconds: 80));
        expect(find.text('1 selected'), findsOneWidget);

        await gesture.moveTo(card102Center);
        await tester.pump();
        expect(find.text('2 selected'), findsOneWidget);

        await gesture.moveTo(card103Center);
        await tester.pump();
        expect(find.text('3 selected'), findsOneWidget);

        await gesture.up();
        await tester.pumpAndSettle();

        // Batch bar replaces the bottom search bar and shows all 3 selected.
        expect(find.byKey(const ValueKey('dmails_batch_bar')), findsOneWidget);
        expect(find.byKey(const ValueKey('dmails_search_input')), findsNothing);
        expect(
          find.byKey(const ValueKey('dmail_selection_badge_101')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('dmail_selection_badge_102')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('dmail_selection_badge_103')),
          findsOneWidget,
        );

        // Batch Mark read -> marks unread DMails #101 and #102 read, updates UI, exits selection.
        await tester.tap(find.byKey(const ValueKey('dmails_batch_mark_read')));
        await tester.pumpAndSettle();

        expect(
          deps.adapter.mutations,
          containsAll([
            'PUT /dmails/101/mark_as_read.json',
            'PUT /dmails/102/mark_as_read.json',
          ]),
        );
        expect(
          deps.adapter.mutations,
          isNot(contains('PUT /dmails/103/mark_as_read.json')),
        );
        expect(
          find.byKey(const ValueKey('dmail_unread_dot_101')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('dmail_unread_dot_102')),
          findsNothing,
        );
        expect(find.byKey(const ValueKey('dmails_batch_bar')), findsNothing);
        expect(find.text('DMails'), findsOneWidget);

        // Long-press #101 and drag down to #102, then batch Mark unread.
        final gesture2 = await tester.startGesture(card101Center);
        await tester.pump(kLongPressTimeout + const Duration(milliseconds: 80));
        await gesture2.moveTo(card102Center);
        await tester.pump();
        await gesture2.up();
        await tester.pumpAndSettle();
        expect(find.text('2 selected'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('dmails_batch_mark_unread')),
        );
        await tester.pumpAndSettle();

        expect(
          deps.adapter.mutations,
          containsAll([
            'PUT /dmails/101/mark_as_unread.json',
            'PUT /dmails/102/mark_as_unread.json',
          ]),
        );
        expect(
          find.byKey(const ValueKey('dmail_unread_dot_101')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('dmail_unread_dot_102')),
          findsOneWidget,
        );

        // Test Select All / Deselect All + Close + Batch Delete with confirmation.
        await tester.longPress(find.byKey(const ValueKey('dmail_card_103')));
        await tester.pumpAndSettle();
        expect(find.text('1 selected'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('dmails_batch_select_all')));
        await tester.pumpAndSettle();
        expect(find.text('3 selected'), findsOneWidget);

        // Tap Deselect all -> exits selection mode.
        await tester.tap(find.byKey(const ValueKey('dmails_batch_select_all')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('dmails_batch_bar')), findsNothing);

        // Select #103 and Delete via confirmation dialog.
        await tester.longPress(find.byKey(const ValueKey('dmail_card_103')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('dmails_batch_delete')));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('dmails_batch_delete_confirm')),
        );
        await tester.pumpAndSettle();

        expect(deps.adapter.mutations, contains('DELETE /dmails/103.json'));
        expect(find.byKey(const ValueKey('dmail_card_103')), findsNothing);
      },
    );
  });

  group('NewsUpdatesScreen bottom search dock', () {
    testWidgets(
      'filters Site News messages and creator names live and scans additional pages on submit',
      (tester) async {
        final deps = await _buildDeps(signedIn: false);

        // Seed 25 items on page 1 so page 2 is eligible for background scan.
        deps.adapter.newsByPage = {
          1: [
            {
              'id': 201,
              'creator_id': 1,
              'creator_name': 'admin_fox',
              'message': 'Autumn mascot contest winners are now live!',
              'created_at': '2026-11-20T12:00:00.000Z',
            },
            {
              'id': 202,
              'creator_id': 2,
              'creator_name': 'mod_wolf',
              'message': 'Scheduled database maintenance window this Sunday.',
              'created_at': '2026-11-18T09:00:00.000Z',
            },
            for (var i = 3; i <= 25; i++)
              {
                'id': 200 + i,
                'creator_id': 9,
                'creator_name': 'staff_helper',
                'message': 'Routine status update #$i.',
                'created_at': '2026-11-01T00:00:00.000Z',
              },
          ],
          2: [
            {
              'id': 301,
              'creator_id': 4,
              'creator_name': 'dev_otter',
              'message': 'Legacy flash player archive migration completed.',
              'created_at': '2026-10-15T12:00:00.000Z',
            },
          ],
        };

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              useMaterial3: true,
              platform: TargetPlatform.linux,
            ),
            home: NewsUpdatesScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Clean title-only AppBar.
        final appBar = find.byType(AppBar);
        expect(
          find.descendant(of: appBar, matching: find.byType(IconButton)),
          findsNothing,
        );

        final searchBar = find.byKey(
          const ValueKey('news_updates_search_input'),
        );
        expect(searchBar, findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('listing_search_actions_pill')),
            matching: find.byIcon(Icons.refresh_rounded),
          ),
          findsOneWidget,
        );

        // Live filter by message text.
        await tester.enterText(searchBar, 'maintenance');
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('news_update_card_202')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('news_update_card_201')),
          findsNothing,
        );

        // Live filter by creator name (case-insensitive).
        await tester.enterText(searchBar, 'ADMIN_FOX');
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('news_update_card_201')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('news_update_card_202')),
          findsNothing,
        );

        // Submit search for a term located on page 2 -> auto-scans page 2!
        await tester.enterText(searchBar, 'flash player');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('news_update_card_301')),
          findsOneWidget,
        );
        expect(
          find.text('Legacy flash player archive migration completed.'),
          findsOneWidget,
        );

        // Clear search button restores page 1 feed.
        await tester.tap(
          find.byKey(const ValueKey('listing_search_clear_button')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('news_update_card_201')),
          findsOneWidget,
        );
        expect(find.byType(ListingPagerBar), findsOneWidget);
      },
    );
  });

  group('Blips, Comments, Users & Mascots uniform bottom chrome', () {
    testWidgets(
      'BlipsScreen places circular + New Blip button above bottom search bar in AppActionPill',
      (tester) async {
        final deps = await _buildDeps();

        await tester.pumpWidget(
          MaterialApp(
            home: BlipsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Clean AppBar & no FAB.
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.byType(IconButton),
          ),
          findsNothing,
        );
        expect(find.byType(FloatingActionButton), findsNothing);

        final dock = find.byType(ListingBottomSearchDock);
        final searchBar = find.byKey(const ValueKey('blips_search_input'));
        final actionPill = find.byKey(
          const ValueKey('listing_search_actions_pill'),
        );
        final newBlipButton = find.byKey(const ValueKey('new_blip_button'));

        expect(dock, findsOneWidget);
        expect(actionPill, findsOneWidget);
        expect(
          find.descendant(of: actionPill, matching: newBlipButton),
          findsOneWidget,
        );
        expect(
          find.descendant(of: searchBar, matching: newBlipButton),
          findsNothing,
        );
        expect(
          find.descendant(
            of: newBlipButton,
            matching: find.byIcon(Icons.control_point_rounded),
          ),
          findsOneWidget,
        );
        expect(find.byTooltip('New Blip'), findsOneWidget);

        // Positioned inside AppActionPill directly above the bottom search bar.
        final btnRect = tester.getRect(newBlipButton);
        final searchRect = tester.getRect(searchBar);
        expect(btnRect.bottom, lessThanOrEqualTo(searchRect.top));

        // Tapping opens the New Blip dialog.
        await tester.tap(newBlipButton);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('new_blip_body_input')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'CommentsScreen, UsersScreen, and MascotsScreen use uniform bottom chrome with clean AppBars',
      (tester) async {
        final deps = await _buildDeps();

        // CommentsScreen
        await tester.pumpWidget(
          MaterialApp(
            home: CommentsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.byType(IconButton),
          ),
          findsNothing,
        );
        expect(find.byType(ListingBottomSearchDock), findsOneWidget);
        expect(
          tester
              .getRect(find.byKey(const ValueKey('comments_group_comment')))
              .bottom,
          lessThanOrEqualTo(
            tester
                .getRect(find.byKey(const ValueKey('comments_search_input')))
                .top,
          ),
        );

        // UsersScreen
        await tester.pumpWidget(
          MaterialApp(
            home: UsersScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.byType(IconButton),
          ),
          findsNothing,
        );
        final usersSearch = find.byKey(const ValueKey('users_search_input'));
        final usersActionPill = find.byKey(
          const ValueKey('listing_search_actions_pill'),
        );
        final usersSortMenu = find.byKey(const ValueKey('users_sort_menu'));
        expect(
          find.descendant(of: usersActionPill, matching: usersSortMenu),
          findsOneWidget,
        );
        expect(
          find.descendant(of: usersSearch, matching: usersSortMenu),
          findsNothing,
        );
        expect(
          find.descendant(
            of: usersActionPill,
            matching: find.byKey(const ValueKey('users_refresh_button')),
          ),
          findsOneWidget,
        );

        // MascotsScreen
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              useMaterial3: true,
              platform: TargetPlatform.linux,
            ),
            home: MascotsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.byType(IconButton),
          ),
          findsNothing,
        );
        expect(find.byType(ListingFloatingBottomActions), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(ListingFloatingBottomActions),
            matching: find.byKey(const ValueKey('mascots_refresh_button')),
          ),
          findsOneWidget,
        );
        expect(find.byType(ListingPagerBar), findsOneWidget);
      },
    );
  });
}
