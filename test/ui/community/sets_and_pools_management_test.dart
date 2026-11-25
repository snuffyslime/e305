import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/community/sets_and_pools_api.dart';
import 'package:e305/ui/community/pool_and_set_editors.dart';
import 'package:e305/ui/community/save_to_set_sheet.dart';
import 'package:e305/ui/post_viewer/post_favoriters_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _RecordedRequest {
  _RecordedRequest({
    required this.method,
    required this.path,
    required this.queryParameters,
    required this.data,
  });

  final String method;
  final String path;
  final Map<String, dynamic> queryParameters;
  final dynamic data;

  Map<String, List<String>> get formParamsAll {
    if (data is String) {
      return Uri(query: data as String).queryParametersAll;
    }
    if (data is Map) {
      final out = <String, List<String>>{};
      for (final entry in (data as Map).entries) {
        final key = entry.key.toString();
        final value = entry.value;
        if (value is List) {
          out[key] = value.map((e) => e.toString()).toList();
        } else {
          out[key] = [value.toString()];
        }
      }
      return out;
    }
    return const {};
  }

  Map<String, String> get formParams {
    final all = formParamsAll;
    return {
      for (final entry in all.entries)
        if (entry.value.isNotEmpty) entry.key: entry.value.last,
    };
  }
}

class _SetsAndPoolsMockAdapter implements HttpClientAdapter {
  final List<_RecordedRequest> requests = [];

  dynamic forSelectResponse = {
    'Owned': [
      ['Cozy Foxes', 11],
      {'id': 12, 'name': 'Reference Sheets'},
    ],
    'Maintained': [
      ['Community Picks', 21],
    ],
  };

  List<Map<String, dynamic>> setsContainingPostResponse = [
    {
      'id': 11,
      'name': 'Cozy Foxes',
      'shortname': 'cozy_foxes',
      'description': '',
      'is_public': true,
      'transfer_on_delete': false,
      'creator_id': 7,
      'post_ids': [501],
      'post_count': 1,
    },
  ];

  int nextCreatedSetId = 99;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final method = options.method.toUpperCase();
    final path = options.uri.path;
    requests.add(
      _RecordedRequest(
        method: method,
        path: path,
        queryParameters: Map<String, dynamic>.from(options.queryParameters),
        data: options.data,
      ),
    );

    Object? body = const <Object>[];
    var statusCode = 200;

    if (method == 'GET' && path == '/post_sets/for_select.json') {
      body = forSelectResponse;
    } else if (method == 'GET' && path == '/post_sets.json') {
      body = setsContainingPostResponse;
    } else if (method == 'GET' && path == '/post_sets/11.json') {
      body = {
        'id': 11,
        'name': 'Cozy Foxes',
        'shortname': 'cozy_foxes',
        'description': 'Warm winter art',
        'is_public': true,
        'transfer_on_delete': false,
        'creator_id': 7,
        'post_ids': [501, 502],
        'post_count': 2,
      };
    } else if (method == 'POST' && path == '/post_sets.json') {
      final form = requests.last.formParams;
      statusCode = 201;
      final createdId = nextCreatedSetId++;
      body = {
        'id': createdId,
        'name': form['post_set[name]'] ?? 'Untitled',
        'shortname': form['post_set[shortname]'] ?? 'untitled',
        'description': form['post_set[description]'] ?? '',
        'is_public': form['post_set[is_public]'] != 'false',
        'transfer_on_delete': form['post_set[transfer_on_delete]'] == 'true',
        'creator_id': 7,
        'post_ids': <int>[],
        'post_count': 0,
      };
    } else if (method == 'PATCH' && path.startsWith('/post_sets/')) {
      statusCode = 204;
      body = null;
    } else if (method == 'DELETE' && path.startsWith('/post_sets/')) {
      statusCode = 204;
      body = null;
    } else if (method == 'POST' &&
        (path.endsWith('/add_posts.json') ||
            path.endsWith('/remove_posts.json') ||
            path.endsWith('/update_posts.json'))) {
      statusCode = 201;
      body = {
        'id': 11,
        'name': 'Cozy Foxes',
        'shortname': 'cozy_foxes',
        'description': '',
        'is_public': true,
        'transfer_on_delete': false,
        'creator_id': 7,
        'post_ids': [501, 502],
        'post_count': 2,
      };
    } else if (method == 'GET' && path == '/pools/500.json') {
      body = {
        'id': 500,
        'name': 'Fox_Adventure_Chapter_1',
        'description': 'First chapter',
        'category': 'series',
        'is_active': true,
        'post_ids': [10, 20, 30],
        'post_count': 3,
        'creator_id': 42,
        'creator_name': 'comic_author',
      };
    } else if (method == 'GET' && path == '/pools.json') {
      body = [
        {
          'id': 500,
          'name': 'Fox_Adventure_Chapter_1',
          'description': 'First chapter',
          'category': 'series',
          'is_active': true,
          'post_ids': [10, 20, 30],
          'post_count': 3,
          'creator_id': 42,
          'creator_name': 'comic_author',
        },
      ];
    } else if (method == 'POST' && path == '/pools.json') {
      final form = requests.last.formParams;
      statusCode = 201;
      body = {
        'id': 501,
        'name': form['pool[name]'] ?? 'New_Pool',
        'description': form['pool[description]'] ?? '',
        'category': form['pool[category]'] ?? 'series',
        'is_active': form['pool[is_active]'] != 'false',
        'post_ids': [10],
        'post_count': 1,
        'creator_id': 7,
        'creator_name': 'signed_user',
      };
    } else if (method == 'PATCH' && path.startsWith('/pools/')) {
      statusCode = 204;
      body = null;
    } else if (method == 'DELETE' && path.startsWith('/pools/')) {
      statusCode = 204;
      body = null;
    } else if (method == 'PUT' && path.endsWith('/revert.json')) {
      statusCode = 204;
      body = null;
    } else if (method == 'GET' && path == '/pool_element/recent.json') {
      body = [
        {'id': '500', 'name': 'Fox_Adventure_Chapter_1'},
        {'id': 502, 'name': 'Sketchbook_Collection'},
      ];
    } else if (method == 'POST' && path == '/pool_element.json') {
      final form = requests.last.formParams;
      final poolId = int.tryParse(form['pool_id'] ?? '') ?? 500;
      statusCode = 201;
      body = {
        'id': poolId,
        'name': form['pool_name'] ?? 'Pool_$poolId',
        'description': '',
        'category': 'series',
        'is_active': true,
        'post_ids': [int.tryParse(form['post_id'] ?? '') ?? 10],
        'post_count': 1,
        'creator_id': 7,
      };
    } else if (method == 'DELETE' && path == '/pool_element.json') {
      statusCode = 204;
      body = null;
    } else if (method == 'GET' && path == '/pool_versions.json') {
      body = [
        {
          'id': 7002,
          'pool_id': 500,
          'name': 'Fox_Adventure_Chapter_1_Revised',
          'name_changed': true,
          'description': 'Updated desc',
          'description_changed': true,
          'added_post_ids': [30, 40],
          'removed_post_ids': [5],
          'post_ids': [10, 20, 30, 40],
          'updater_id': 7,
          'updater_name': 'editor_wolf',
          'version': 2,
          'updated_at': '2026-11-20T12:00:00Z',
        },
        {
          'id': 7001,
          'pool_id': 500,
          'name': 'Fox_Adventure_Chapter_1',
          'name_changed': false,
          'description': 'First chapter',
          'description_changed': false,
          'added_post_ids': [10, 20],
          'removed_post_ids': <int>[],
          'post_ids': [10, 20],
          'updater_id': 42,
          'updater_name': 'comic_author',
          'version': 1,
          'updated_at': '2026-11-19T12:00:00Z',
        },
      ];
    } else if (method == 'GET' && path == '/favorites.json') {
      body = [
        {
          'id': 888,
          'rating': 's',
          'files': {
            'meta': {'ext': 'png', 'size': 2048, 'md5': 'abc', 'has_sample': false},
            'original': {'width': 800, 'height': 600, 'url': 'https://example.com/888.png'},
            'preview': {'width': 150, 'height': 112, 'jpg': 'https://example.com/888p.jpg'},
            'sample': {'width': 800, 'height': 600, 'jpg': 'https://example.com/888s.jpg'},
          },
          'stats': {
            'score': {'up': 12, 'down': 0, 'total': 12},
            'fav_count': 40,
            'is_favorited': true,
            'vote': 0,
            'comment_count': 1,
          },
          'tags': {'general': ['fox']},
        },
      ];
    } else if (method == 'GET' && path == '/posts/501/favorites.json') {
      final page = int.tryParse('${options.queryParameters['page'] ?? 1}') ?? 1;
      if (page == 1) {
        body = [
          {
            'id': 1,
            'name': 'admin_dragon',
            'level': 80,
            'level_string': 'Admin',
            'avatar_id': 1001,
            'favorite_count': 420,
          },
          {
            'id': 2,
            'name': 'friendly_fox',
            'level_string': 'Member',
            'favorite_count': 55,
          },
        ];
      } else {
        body = [
          {
            'id': 3,
            'name': 'janitor_owl',
            'level': 60,
            'level_string': 'Janitor',
            'favorite_count': 99,
          },
        ];
      }
    }

    return ResponseBody.fromString(
      body == null ? '' : jsonEncode(body),
      statusCode,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

({
  SiteAccount account,
  _SetsAndPoolsMockAdapter adapter,
  E621ApiClient client,
  SetsAndPoolsApi api,
}) _makeEnv({bool signedIn = true}) {
  final account = SiteAccount(
    id: 'acc-1',
    host: 'https://e926.net',
    username: signedIn ? 'signed_user' : null,
    apiKey: signedIn ? 'secret_key' : null,
  );
  final adapter = _SetsAndPoolsMockAdapter();
  final dio = Dio()..httpClientAdapter = adapter;
  final client = E621ApiClient(
    dio: dio,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
  );
  final api = SetsAndPoolsApi(client);
  return (account: account, adapter: adapter, client: client, api: api);
}

void main() {
  group('SetsAndPoolsApi unit tests', () {
    test('parseForSelect handles [name, id] pairs, maps, and deduplication', () {
      final parsed = SelectableSetOption.parseForSelect({
        'Owned': [
          ['Alpha Set', 10],
          {'id': 20, 'name': 'Beta Map Set'},
        ],
        'Maintained': [
          ['Alpha Set', 10],
          ['Gamma Shared', '30'],
        ],
      });

      expect(parsed.length, 3);
      expect(parsed[0].id, 10);
      expect(parsed[0].name, 'Alpha Set');
      expect(parsed[0].isOwned, isTrue);
      expect(parsed[0].isMaintained, isTrue);

      expect(parsed[1].id, 20);
      expect(parsed[1].name, 'Beta Map Set');
      expect(parsed[1].isOwned, isTrue);
      expect(parsed[1].isMaintained, isFalse);

      expect(parsed[2].id, 30);
      expect(parsed[2].name, 'Gamma Shared');
      expect(parsed[2].isOwned, isFalse);
      expect(parsed[2].isMaintained, isTrue);
    });

    test('slugifySetShortname normalizes spaces and punctuation', () {
      expect(slugifySetShortname('Cozy Winter Art! #1'), 'cozy_winter_art_1');
      expect(slugifySetShortname('  ___Hello---World___ '), 'hello_world');
    });

    test('API methods hit exact e621 endpoints and form parameters', () async {
      final env = _makeEnv();

      final selectable = await env.api.fetchSetsForSelect(account: env.account);
      expect(selectable.map((s) => s.id), [11, 12, 21]);

      final setDetail = await env.api.fetchSetById(
        account: env.account,
        setId: 11,
      );
      expect(setDetail.shortname, 'cozy_foxes');
      expect(setDetail.postIds, [501, 502]);

      await env.api.addPostsToSet(
        account: env.account,
        setId: 11,
        postIds: [101, 102, 101],
      );
      expect(env.adapter.requests.last.path, '/post_sets/11/add_posts.json');
      expect(
        env.adapter.requests.last.formParamsAll['post_ids[]'],
        ['101', '102'],
      );

      await env.api.removePostsFromSet(
        account: env.account,
        setId: 11,
        postIds: [101, 103],
      );
      expect(env.adapter.requests.last.path, '/post_sets/11/remove_posts.json');
      expect(
        env.adapter.requests.last.formParamsAll['post_ids[]'],
        ['101', '103'],
      );

      await env.api.updateSetPosts(
        account: env.account,
        setId: 11,
        postIds: [300, 200, 100],
      );
      expect(
        env.adapter.requests.last.formParams['post_set[post_ids_string]'],
        '300 200 100',
      );

      final recent = await env.api.fetchRecentPools(
        account: env.account,
        postId: 501,
      );
      expect(recent.length, 2);
      expect(recent.first.id, 500);
      expect(recent.first.displayName, 'Fox Adventure Chapter 1');

      final favs = await env.api.fetchFavorites(account: env.account);
      expect(favs.length, 1);
      expect(favs.first.id, 888);
      expect(env.adapter.requests.last.queryParameters['mode'], 'extended');

      final favoriters = await env.api.fetchPostFavoriters(
        account: env.account,
        postId: 501,
      );
      expect(favoriters.length, 2);
      expect(favoriters[0].level, 80);
      expect(favoriters[1].level, 20);
      expect(favoriters[1].levelString, 'Member');
    });
  });

  group('SaveToSetSheet widget tests', () {
    testWidgets(
      'single post loads sets, toggles add/remove, and inline +New Set creates & adds post',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final env = _makeEnv();
        SaveToSetResult? sheetResult;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => FilledButton(
                  onPressed: () async {
                    sheetResult = await showSaveToSetSheet(
                      context: context,
                      apiClient: env.client,
                      api: env.api,
                      account: env.account,
                      postIds: const [501],
                    );
                  },
                  child: const Text('Open Save'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Save'));
        await tester.pumpAndSettle();

        expect(find.text('Save to Set'), findsOneWidget);
        expect(find.text('Cozy Foxes'), findsOneWidget);
        expect(find.text('Reference Sheets'), findsOneWidget);
        expect(find.text('Community Picks'), findsOneWidget);

        // Set 11 was pre-detected via /post_sets.json?search[post_id]=501.
        final set11Box = tester.widget<Checkbox>(
          find.byKey(const ValueKey('save_to_set_checkbox_11')),
        );
        expect(set11Box.value, isTrue);

        // Uncheck set 11 -> removes post 501.
        await tester.tap(find.byKey(const ValueKey('save_to_set_checkbox_11')));
        await tester.pumpAndSettle();
        expect(
          env.adapter.requests.any(
            (r) =>
                r.path == '/post_sets/11/remove_posts.json' &&
                r.formParamsAll['post_ids[]']?.join(',') == '501',
          ),
          isTrue,
        );

        // Check set 21 -> adds post 501.
        await tester.tap(find.byKey(const ValueKey('save_to_set_checkbox_21')));
        await tester.pumpAndSettle();
        expect(
          env.adapter.requests.any(
            (r) =>
                r.path == '/post_sets/21/add_posts.json' &&
                r.formParamsAll['post_ids[]']?.join(',') == '501',
          ),
          isTrue,
        );

        // Tap "+ New Set", create a set, and verify post 501 is immediately added!
        await tester.tap(
          find.byKey(const ValueKey('save_to_set_new_set_button')),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('set_editor_name_input')),
          'Favorite Portraits',
        );
        await tester.pumpAndSettle();

        // Auto-slugified shortname check.
        final shortnameField = tester.widget<TextField>(
          find.byKey(const ValueKey('set_editor_shortname_input')),
        );
        expect(shortnameField.controller?.text, 'favorite_portraits');

        await tester.tap(find.byKey(const ValueKey('set_editor_save_button')));
        await tester.pumpAndSettle();

        expect(find.text('Favorite Portraits'), findsOneWidget);
        expect(
          env.adapter.requests.any(
            (r) =>
                r.path == '/post_sets/99/add_posts.json' &&
                r.formParamsAll['post_ids[]']?.join(',') == '501',
          ),
          isTrue,
        );

        await tester.tap(find.byKey(const ValueKey('save_to_set_done_button')));
        await tester.pumpAndSettle();

        expect(sheetResult?.addedSetIds, containsAll([21, 99]));
        expect(sheetResult?.removedSetIds, contains(11));
        expect(sheetResult?.createdSets.map((s) => s.id), [99]);
      },
    );

    testWidgets('batch mode adds multiple post IDs in one request', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final env = _makeEnv();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () {
                  showSaveToSetSheet(
                    context: context,
                    apiClient: env.client,
                    api: env.api,
                    account: env.account,
                    postIds: const [101, 102, 103],
                  );
                },
                child: const Text('Open Batch Save'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Batch Save'));
      await tester.pumpAndSettle();

      expect(find.text('Save 3 Posts to Set'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('save_to_set_checkbox_12')));
      await tester.pumpAndSettle();

      final addReq = env.adapter.requests.lastWhere(
        (r) => r.path == '/post_sets/12/add_posts.json',
      );
      expect(addReq.formParamsAll['post_ids[]'], ['101', '102', '103']);
    });
  });

  group('SetEditorSheet & PoolEditorSheet widget tests', () {
    testWidgets('SetEditorSheet edits and deletes an existing set', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final env = _makeEnv();
      const existing = PostSetDetail(
        id: 11,
        name: 'Old Name',
        shortname: 'old_name',
        description: 'Old desc',
        isPublic: true,
        transferOnDelete: false,
      );
      SetEditorResult? result;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () async {
                  result = await showSetEditorSheet(
                    context: context,
                    apiClient: env.client,
                    api: env.api,
                    account: env.account,
                    existingSet: existing,
                  );
                },
                child: const Text('Edit Set'),
              ),
            ),
          ),
        ),
      );

      // Test updating first.
      await tester.tap(find.text('Edit Set'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('set_editor_name_input')),
        'Renamed Set',
      );
      await tester.tap(find.byKey(const ValueKey('set_editor_public_switch')));
      await tester.tap(find.byKey(const ValueKey('set_editor_save_button')));
      await tester.pumpAndSettle();

      final patchReq = env.adapter.requests.lastWhere(
        (r) => r.method == 'PATCH' && r.path == '/post_sets/11.json',
      );
      expect(patchReq.formParams['post_set[name]'], 'Renamed Set');
      expect(patchReq.formParams['post_set[is_public]'], 'false');
      expect(result?.set?.name, 'Renamed Set');

      // Test deleting with confirmation dialog.
      await tester.tap(find.text('Edit Set'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('set_editor_delete_button')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('set_editor_confirm_delete_button')),
      );
      await tester.pumpAndSettle();

      expect(
        env.adapter.requests.any(
          (r) => r.method == 'DELETE' && r.path == '/post_sets/11.json',
        ),
        isTrue,
      );
      expect(result?.deleted, isTrue);
    });

    testWidgets(
      'PoolEditorSheet updates category, reorders & removes pages, and hides delete for non-staff',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final env = _makeEnv();
        const existingPool = PoolDetailItem(
          id: 500,
          name: 'Fox_Adventure_Chapter_1',
          description: 'First chapter',
          category: 'series',
          isActive: true,
          postIds: [10, 20, 30],
          postCount: 3,
        );
        PoolEditorResult? result;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => FilledButton(
                  onPressed: () async {
                    result = await showPoolEditorSheet(
                      context: context,
                      apiClient: env.client,
                      api: env.api,
                      account: env.account,
                      existingPool: existingPool,
                      isStaff: false,
                    );
                  },
                  child: const Text('Edit Pool'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Edit Pool'));
        await tester.pumpAndSettle();

        // Non-staff must not see Delete button.
        expect(
          find.byKey(const ValueKey('pool_editor_delete_button')),
          findsNothing,
        );

        // Switch category to Collection.
        await tester.tap(find.text('Collection'));
        await tester.pumpAndSettle();

        // Move post #30 up one spot ([10, 20, 30] -> [10, 30, 20]).
        await tester.tap(
          find.byKey(const ValueKey('pool_editor_move_up_30')),
        );
        await tester.pumpAndSettle();

        // Remove post #10 ([10, 30, 20] -> [30, 20]).
        await tester.tap(
          find.byKey(const ValueKey('pool_editor_remove_10')),
        );
        await tester.pumpAndSettle();

        // Add post #40 ([30, 20, 40]).
        await tester.enterText(
          find.byKey(const ValueKey('pool_editor_add_post_input')),
          '40',
        );
        await tester.tap(
          find.byKey(const ValueKey('pool_editor_add_post_button')),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('pool_editor_save_button')));
        await tester.pumpAndSettle();

        final patchReq = env.adapter.requests.lastWhere(
          (r) => r.method == 'PATCH' && r.path == '/pools/500.json',
        );
        expect(patchReq.formParams['pool[category]'], 'collection');
        expect(patchReq.formParams['pool[post_ids_string]'], '30 20 40');
        expect(result?.pool?.postIds, [30, 20, 40]);
      },
    );

    testWidgets('PoolEditorSheet allows Staff+ to delete an existing pool', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final env = _makeEnv();
      const existingPool = PoolDetailItem(
        id: 500,
        name: 'Fox_Adventure_Chapter_1',
        category: 'series',
        postIds: [10, 20],
        postCount: 2,
      );
      PoolEditorResult? result;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () async {
                  result = await showPoolEditorSheet(
                    context: context,
                    apiClient: env.client,
                    api: env.api,
                    account: env.account,
                    existingPool: existingPool,
                    isStaff: true,
                  );
                },
                child: const Text('Staff Edit Pool'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Staff Edit Pool'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('pool_editor_delete_button')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('pool_editor_confirm_delete_button')),
      );
      await tester.pumpAndSettle();

      expect(
        env.adapter.requests.any(
          (r) => r.method == 'DELETE' && r.path == '/pools/500.json',
        ),
        isTrue,
      );
      expect(result?.deleted, isTrue);
    });

    testWidgets('PoolVersionsSheet displays diff badges and executes 1-tap revert', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final env = _makeEnv();
      bool? reverted;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () async {
                  reverted = await showPoolVersionsSheet(
                    context: context,
                    apiClient: env.client,
                    api: env.api,
                    account: env.account,
                    poolId: 500,
                    poolName: 'Fox_Adventure_Chapter_1',
                  );
                },
                child: const Text('History'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('History'));
      await tester.pumpAndSettle();

      expect(find.text('+2 added'), findsNWidgets(2));
      expect(find.text('-1 removed'), findsOneWidget);
      expect(find.text('Name changed'), findsOneWidget);
      expect(find.text('Description changed'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('pool_version_revert_7001')));
      await tester.pumpAndSettle();

      final revertReq = env.adapter.requests.lastWhere(
        (r) => r.method == 'PUT' && r.path == '/pools/500/revert.json',
      );
      expect('${revertReq.queryParameters['version_id']}', '7001');

      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(reverted, isTrue);
    });

    testWidgets('AddToPoolSheet renders recent pool chips and adds post on tap', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final env = _makeEnv();
      PoolDetailItem? addedPool;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () async {
                  addedPool = await showAddToPoolSheet(
                    context: context,
                    apiClient: env.client,
                    api: env.api,
                    account: env.account,
                    postId: 777,
                  );
                },
                child: const Text('Add To Pool'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Add To Pool'));
      await tester.pumpAndSettle();

      expect(find.text('Recent pools'), findsOneWidget);
      expect(find.text('Fox Adventure Chapter 1'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('recent_pool_chip_500')));
      await tester.pumpAndSettle();

      final postReq = env.adapter.requests.lastWhere(
        (r) => r.method == 'POST' && r.path == '/pool_element.json',
      );
      expect(postReq.formParams['pool_id'], '500');
      expect(postReq.formParams['post_id'], '777');
      expect(addedPool?.id, 500);
    });
  });

  group('PostPoolsBanner widget tests', () {
    testWidgets(
      'computes page k/total and enables/disables Prev & Next accurately across pages',
      (tester) async {
        const pool = PoolDetailItem(
          id: 500,
          name: 'Fox_Adventure_Chapter_1',
          category: 'series',
          postIds: [10, 20, 30],
          postCount: 3,
        );

        int? navigatedPostId;
        PoolDetailItem? openedPool;
        final removedPools = <int>[];
        var neverShowAgainCalls = 0;

        Widget buildBanner(int postId) => MaterialApp(
          home: Scaffold(
            body: PostPoolsBanner(
              postId: postId,
              pools: const [pool],
              canRemove: true,
              onNavigateToPostId: (id) => navigatedPostId = id,
              onOpenPool: (p) => openedPool = p,
              onRemoveFromPool: (p) => removedPools.add(p.id),
              onNeverAskRemoveAgain: () => neverShowAgainCalls++,
            ),
          ),
        );

        // Page 1 / 3 -> Prev disabled, Next navigates to 20.
        await tester.pumpWidget(buildBanner(10));
        expect(
          find.text('Pool: Fox Adventure Chapter 1 · Page 1 / 3'),
          findsOneWidget,
        );
        expect(
          tester
              .widget<FilledButton>(
                find.byKey(const ValueKey('pool_banner_prev_500')),
              )
              .onPressed,
          isNull,
        );
        await tester.tap(find.byKey(const ValueKey('pool_banner_next_500')));
        expect(navigatedPostId, 20);

        // Page 2 / 3 -> both Prev (10) and Next (30) enabled.
        await tester.pumpWidget(buildBanner(20));
        expect(
          find.text('Pool: Fox Adventure Chapter 1 · Page 2 / 3'),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('pool_banner_prev_500')));
        expect(navigatedPostId, 10);
        await tester.tap(find.byKey(const ValueKey('pool_banner_next_500')));
        expect(navigatedPostId, 30);

        // Page 3 / 3 -> Next disabled, Open Pool & Remove callbacks work.
        await tester.pumpWidget(buildBanner(30));
        expect(
          find.text('Pool: Fox Adventure Chapter 1 · Page 3 / 3'),
          findsOneWidget,
        );
        expect(
          tester
              .widget<FilledButton>(
                find.byKey(const ValueKey('pool_banner_next_500')),
              )
              .onPressed,
          isNull,
        );
        await tester.tap(find.byKey(const ValueKey('pool_banner_open_500')));
        expect(openedPool?.id, 500);

        // Tapping Remove asks for confirmation; Cancel does not remove.
        await tester.tap(find.byKey(const ValueKey('pool_banner_remove_500')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('confirm_remove_pool_dialog')),
          findsOneWidget,
        );
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(removedPools, isEmpty);

        // Checking "Never show again" and confirming persists preference and removes.
        await tester.tap(find.byKey(const ValueKey('pool_banner_remove_500')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('remove_pool_never_show_again_checkbox')),
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey('confirm_remove_pool_button')),
        );
        await tester.pumpAndSettle();
        expect(removedPools, [500]);
        expect(neverShowAgainCalls, 1);

        // Subsequent tap skips the confirmation dialog immediately.
        await tester.tap(find.byKey(const ValueKey('pool_banner_remove_500')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('confirm_remove_pool_dialog')),
          findsNothing,
        );
        expect(removedPools, [500, 500]);
      },
    );
  });

  group('PostFavoritersSheet widget tests', () {
    testWidgets(
      'displays users with level badges, paginates with Load more, and supports open user & search favs',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final env = _makeEnv();
        PostFavoriterUser? openedUser;
        String? searchedQuery;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => FilledButton(
                  onPressed: () {
                    showPostFavoritersSheet(
                      context: context,
                      apiClient: env.client,
                      api: env.api,
                      account: env.account,
                      postId: 501,
                      totalFavCount: 3,
                      pageSize: 2,
                      onOpenUser: (u) => openedUser = u,
                      onSearchFavorites: (q) => searchedQuery = q,
                    );
                  },
                  child: const Text('Show Favoriters'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Show Favoriters'));
        await tester.pumpAndSettle();

        expect(find.text('Favorited by'), findsOneWidget);
        expect(find.text('admin_dragon'), findsOneWidget);
        expect(find.text('Admin'), findsOneWidget);
        expect(find.text('friendly_fox'), findsOneWidget);
        expect(find.text('Member'), findsOneWidget);

        // Load page 2.
        await tester.tap(
          find.byKey(const ValueKey('favoriters_load_more_button')),
        );
        await tester.pumpAndSettle();

        expect(find.text('janitor_owl'), findsOneWidget);
        expect(find.text('Janitor'), findsOneWidget);

        // Tap search favorites button on janitor_owl.
        await tester.tap(
          find.byKey(const ValueKey('favoriter_search_favs_3')),
        );
        await tester.pumpAndSettle();
        expect(searchedQuery, 'fav:janitor_owl');

        // Reopen and tap user row to open user profile.
        await tester.tap(find.text('Show Favoriters'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('favoriter_user_1')));
        await tester.pumpAndSettle();
        expect(openedUser?.name, 'admin_dragon');
        expect(openedUser?.level, 80);
      },
    );
  });
}
