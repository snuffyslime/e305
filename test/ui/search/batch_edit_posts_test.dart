import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/search/batch_edit_posts_sheet.dart';
import 'package:e305/ui/search/post_grid_tile.dart';
import 'package:e305/ui/search/search_screen.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/expressive_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _BatchEditRoutingAdapter implements HttpClientAdapter {
  final List<(String, Map<String, String>)> patchCalls = [];
  Map<String, dynamic>? createdPoolBody;
  final List<Map<String, dynamic>> poolElementCalls = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    if (path == '/posts.json') {
      return _json({
        'posts': [
          _postJson(101, rating: 's'),
          _postJson(102, rating: 's'),
        ],
      });
    }
    if (options.method == 'PATCH' && path.startsWith('/posts/')) {
      final fields = Map<String, String>.from(options.data as Map);
      patchCalls.add((path, fields));
      final idStr = path.replaceAll('/posts/', '').replaceAll('.json', '');
      final id = int.tryParse(idStr) ?? 0;
      return _json({
        'post': _postJson(id, rating: fields['post[rating]'] ?? 's'),
      });
    }
    if (options.method == 'POST' && path == '/pools.json') {
      final body = Map<String, dynamic>.from(options.data as Map);
      createdPoolBody = body;
      return _json(
        {
          'id': 8800,
          'name': body['pool[name]'] ?? 'Pool',
          'category': body['pool[category]'] ?? 'series',
          'post_ids': [101, 102],
          'post_count': 2,
        },
        statusCode: 201,
      );
    }
    if (options.method == 'GET' && path == '/pools/900.json') {
      return _json({
        'id': 900,
        'name': 'Target_Pool',
        'category': 'collection',
        'post_ids': [50],
        'post_count': 1,
      });
    }
    if (options.method == 'POST' && path == '/pool_element.json') {
      final body = Map<String, dynamic>.from(options.data as Map);
      poolElementCalls.add(body);
      return _json(
        {
          'id': 900,
          'name': 'Target_Pool',
          'category': 'collection',
          'post_count': 1 + poolElementCalls.length,
        },
        statusCode: 201,
      );
    }
    return _json({});
  }

  Map<String, dynamic> _postJson(int id, {required String rating}) {
    return {
      'id': id,
      'rating': rating,
      'score': {'total': 10, 'up': 10, 'down': 0},
      'fav_count': 5,
      'is_favorited': false,
      'file': {
        'width': 800,
        'height': 600,
        'ext': 'png',
        'size': 2048,
        'md5': 'md5_$id',
        'url': 'https://static1.e621.net/data/$id.png',
      },
      'preview': {'url': 'https://static1.e621.net/data/preview/$id.jpg'},
      'sample': {'url': null},
      'tags': {
        'general': ['solo', 'tagme'],
        'artist': ['tester'],
      },
    };
  }

  ResponseBody _json(Object payload, {int statusCode = 200}) {
    return ResponseBody.fromString(
      jsonEncode(payload),
      statusCode,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('BatchEditPostsPlan & PostUpdateRequest diff fields', () {
    test('builds tag_string_diff and source_diff cleanly', () {
      const plan = BatchEditPostsPlan(
        tagsToAdd: 'comic wolf',
        tagsToRemove: 'tagme -already_negated',
        rating: 'q',
        sourcesToAdd: 'https://example.com/a\n\nhttps://example.com/b ',
        parentId: 555,
        editReason: 'Batch cleanup',
      );

      expect(plan.tagStringDiff, 'comic wolf -tagme -already_negated');
      expect(plan.sourceDiff, 'https://example.com/a\nhttps://example.com/b');

      final request = plan.toPostUpdateRequest();
      expect(request, isNotNull);
      final fields = request!.toFormFields();
      expect(fields['post[tag_string_diff]'], 'comic wolf -tagme -already_negated');
      expect(fields['post[rating]'], 'q');
      expect(
        fields['post[source_diff]'],
        'https://example.com/a\nhttps://example.com/b',
      );
      expect(fields['post[parent_id]'], '555');
      expect(fields['post[edit_reason]'], 'Batch cleanup');
    });

    test('pool-only plan returns null PostUpdateRequest', () {
      const plan = BatchEditPostsPlan(
        editReason: 'ignored without post field edits',
        poolAction: BatchEditPoolAction.addToExisting,
        existingPoolId: 900,
      );
      expect(plan.toPostUpdateRequest(), isNull);
      expect(plan.hasPoolAction, isTrue);
      expect(plan.hasAnyAction, isTrue);
    });
  });

  testWidgets(
    'SearchScreen batch Edit applies tag diffs, rating, and creates a new pool for selected posts',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      await accounts.load();
      await accounts.saveAndActivate(
        host: 'https://e621.net',
        username: 'editor',
        apiKey: 'secret',
      );
      final settings = SettingsRepository(prefs);
      await settings.load();

      final adapter = _BatchEditRoutingAdapter();
      final apiClient = E621ApiClient(
        dio: Dio()..httpClientAdapter = adapter,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: SearchScreen(
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: apiClient,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Long-press first tile to enter selection mode, then select second tile too.
      await tester.longPress(find.byType(PostGridTile).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(PostGridTile).last);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('batch_edit_button')), findsOneWidget);

      // Open Batch Edit sheet.
      await tester.tap(find.byKey(const ValueKey('batch_edit_button')));
      await tester.pumpAndSettle();

      expect(find.text('Batch edit 2 posts'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('batch_edit_add_tags_input')),
        'comic wolf',
      );
      await tester.enterText(
        find.byKey(const ValueKey('batch_edit_remove_tags_input')),
        'tagme',
      );
      await tester.pumpAndSettle();

      final ratingQ = find.byKey(const ValueKey('batch_edit_rating_q'));
      await tester.ensureVisible(ratingQ);
      await tester.tap(ratingQ);
      await tester.pumpAndSettle();

      final newPoolSegment = find.text('New Pool');
      await tester.ensureVisible(newPoolSegment);
      await tester.tap(newPoolSegment);
      await tester.pumpAndSettle();

      final poolNameInput = find.byKey(
        const ValueKey('batch_edit_new_pool_name_input'),
      );
      await tester.ensureVisible(poolNameInput);
      await tester.enterText(poolNameInput, 'My Batch Pool');
      await tester.pumpAndSettle();

      final applyBtn = find.byKey(const ValueKey('batch_edit_apply_button'));
      await tester.ensureVisible(applyBtn);
      await tester.tap(applyBtn);
      await tester.pumpAndSettle();

      expect(adapter.patchCalls, hasLength(2));
      expect(adapter.patchCalls[0].$1, '/posts/101.json');
      expect(
        adapter.patchCalls[0].$2['post[tag_string_diff]'],
        'comic wolf -tagme',
      );
      expect(adapter.patchCalls[0].$2['post[rating]'], 'q');
      expect(adapter.patchCalls[1].$1, '/posts/102.json');

      expect(adapter.createdPoolBody, isNotNull);
      expect(adapter.createdPoolBody!['pool[name]'], 'My Batch Pool');
      expect(adapter.createdPoolBody!['pool[post_ids_string]'], '101 102');
    },
  );

  testWidgets(
    'SearchScreen batch Edit can look up and append selected posts to an existing pool',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      await accounts.load();
      await accounts.saveAndActivate(
        host: 'https://e621.net',
        username: 'editor',
        apiKey: 'secret',
      );
      final settings = SettingsRepository(prefs);
      await settings.load();

      final adapter = _BatchEditRoutingAdapter();
      final apiClient = E621ApiClient(
        dio: Dio()..httpClientAdapter = adapter,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: SearchScreen(
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: apiClient,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.longPress(find.byType(PostGridTile).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(PostGridTile).last);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('batch_edit_button')));
      await tester.pumpAndSettle();

      final existingSegment = find.text('Existing Pool');
      await tester.ensureVisible(existingSegment);
      await tester.tap(existingSegment);
      await tester.pumpAndSettle();

      final poolIdInput = find.byKey(
        const ValueKey('batch_edit_existing_pool_input'),
      );
      await tester.ensureVisible(poolIdInput);
      await tester.enterText(poolIdInput, '900');
      await tester.pumpAndSettle();

      final lookupBtn = find.byKey(
        const ValueKey('batch_edit_lookup_pool_button'),
      );
      await tester.ensureVisible(lookupBtn);
      await tester.tap(lookupBtn);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('batch_edit_resolved_pool_text')),
        findsOneWidget,
      );
      expect(find.textContaining('Target Pool'), findsOneWidget);

      final applyBtn = find.byKey(const ValueKey('batch_edit_apply_button'));
      await tester.ensureVisible(applyBtn);
      await tester.tap(applyBtn);
      await tester.pumpAndSettle();

      // Pool-only edit does not send unnecessary PATCH /posts calls.
      expect(adapter.patchCalls, isEmpty);
      expect(adapter.poolElementCalls, [
        {'pool_id': '900', 'post_id': '101'},
        {'pool_id': '900', 'post_id': '102'},
      ]);
    },
  );

  testWidgets(
    'BatchEditPostsSheet renders across Light, Dark, and AMOLED at 320x568 @ 2.0x with ExpressiveHeaderBar and zero ElevatedButton',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      await accounts.load();
      final account = await accounts.saveAndActivate(
        host: 'https://e621.net',
        username: 'editor',
        apiKey: 'secret',
      );
      final settings = SettingsRepository(prefs);
      await settings.load();
      final apiClient = E621ApiClient(
        dio: Dio()..httpClientAdapter = _BatchEditRoutingAdapter(),
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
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
            key: ValueKey('batch_${entry.$1}'),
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
                      onPressed: () => showBatchEditPostsSheet(
                        context: context,
                        selectedCount: 3,
                        account: account,
                        apiClient: apiClient,
                        settingsRepository: settings,
                      ),
                      child: const Text('Open Batch Edit'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open Batch Edit'));
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'BatchEditPostsSheet ${entry.$1} overflow at 320x568 @ 2.0x',
        );
        expect(find.byType(ExpressiveHeaderBar), findsOneWidget);
        expect(find.byType(AppSectionHeader), findsWidgets);
        expect(find.byType(ElevatedButton), findsNothing);
      }
    },
  );
}
