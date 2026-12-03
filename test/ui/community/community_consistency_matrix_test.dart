import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/community/sets_and_pools_api.dart';
import 'package:e305/ui/community/forums_screen.dart';
import 'package:e305/ui/community/pool_and_set_editors.dart';
import 'package:e305/ui/community/save_to_set_sheet.dart';
import 'package:e305/ui/listings/listing_scaffold_widgets.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/bottom_chrome.dart';
import 'package:e305/ui/widgets/expressive_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

final Uint8List _kTransparentPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

List<({String name, ThemeData theme})> _themes() => [
  (name: 'light', theme: buildAppTheme(brightness: Brightness.light)),
  (name: 'dark', theme: buildAppTheme(brightness: Brightness.dark)),
  (
    name: 'amoled',
    theme: buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
  ),
];

void _assertDesignInvariants(WidgetTester tester, {required String label}) {
  expect(tester.takeException(), isNull, reason: 'No exceptions for $label');
  expect(find.byType(ElevatedButton), findsNothing, reason: label);

  for (final element in find.byType(ListTile).evaluate()) {
    final tile = element.widget as ListTile;
    expect(tile.dense, isNot(true), reason: 'No dense ListTile in $label');
  }

  for (final element in find.byType(CheckboxListTile).evaluate()) {
    final tile = element.widget as CheckboxListTile;
    expect(
      tile.dense,
      isNot(true),
      reason: 'No dense CheckboxListTile in $label',
    );
  }

  for (final element in find.byType(FittedBox).evaluate()) {
    final box = element.widget as FittedBox;
    final hasText = find
        .descendant(of: find.byWidget(box), matching: find.byType(Text))
        .evaluate()
        .isNotEmpty;
    if (hasText) {
      expect(
        box.fit,
        isNot(BoxFit.scaleDown),
        reason: 'No FittedBox(scaleDown) on Text in $label',
      );
    }
  }

  for (final element in find.byType(Text).evaluate()) {
    final text = element.widget as Text;
    final fontSize = text.style?.fontSize;
    if (fontSize != null) {
      expect(
        fontSize,
        greaterThanOrEqualTo(11.0),
        reason: 'Font size >= 11sp in $label for "${text.data}"',
      );
    }
  }
}

void _assertBottomChromeUniformity(
  WidgetTester tester, {
  required bool hasSearchBar,
  required String label,
}) {
  final actionPills = find.byType(AppActionPill);
  expect(actionPills, findsWidgets, reason: 'Expected AppActionPill in $label');

  for (final element
      in find
          .descendant(of: actionPills, matching: find.byType(IconButton))
          .evaluate()) {
    final btn = element.widget as IconButton;
    expect(
      btn.visualDensity,
      isNot(VisualDensity.compact),
      reason: 'No VisualDensity.compact in AppActionPill ($label)',
    );
    expect(
      tester.getSize(find.byWidget(btn)),
      const Size.square(kBottomChromeIconButtonSize),
      reason: 'Uniform 44x44 slot in AppActionPill ($label)',
    );
  }

  for (final element
      in find
          .descendant(
            of: actionPills,
            matching: find.byType(PopupMenuButton<dynamic>),
          )
          .evaluate()) {
    final popup = element.widget as PopupMenuButton<dynamic>;
    expect(
      popup.padding,
      EdgeInsets.zero,
      reason: 'PopupMenuButton padding must be EdgeInsets.zero ($label)',
    );
  }

  if (hasSearchBar) {
    final searchBars = find.byType(SearchBar);
    expect(searchBars, findsOneWidget, reason: 'Expected SearchBar in $label');
    for (final element
        in find
            .descendant(of: searchBars, matching: find.byType(IconButton))
            .evaluate()) {
      final btn = element.widget as IconButton;
      final tooltip = (btn.tooltip ?? '').toLowerCase();
      final isAllowed =
          tooltip == 'refresh' ||
          tooltip == 'clear' ||
          tooltip == 'search' ||
          tooltip == 'menu' ||
          tooltip == 'open navigation menu' ||
          tooltip.isEmpty;
      expect(
        isAllowed,
        isTrue,
        reason: 'Unexpected SearchBar button tooltip "$tooltip" in $label',
      );
      expect(
        tester.getSize(find.byWidget(btn)),
        const Size.square(kBottomChromeSearchBarIconSize),
        reason: 'SearchBar button must be 40x40 in $label',
      );
    }
  }
}

class _MatrixCommunityAdapter implements HttpClientAdapter {
  _MatrixCommunityAdapter({this.emptySets = false, this.failSets = false});

  final bool emptySets;
  final bool failSets;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    final method = options.method.toUpperCase();

    if (path.endsWith('.png') || path.endsWith('.jpg')) {
      return ResponseBody.fromBytes(
        _kTransparentPng,
        200,
        headers: {
          Headers.contentTypeHeader: ['image/png'],
        },
      );
    }

    Object? body = const <Object>[];
    var status = 200;

    if (path == '/pools.json') {
      body = [
        {
          'id': 500,
          'name': 'Very_Long_Pool_Title_For_Narrow_Viewport_Overflow_Check',
          'description': 'Chapter 1 [b]overview[/b].',
          'category': 'collection',
          'is_active': false,
          'creator_name': 'comic_author',
          'post_ids': [201, 202],
          'post_count': 2,
        },
      ];
    } else if (path == '/pools/500.json') {
      body = {
        'id': 500,
        'name': 'Very_Long_Pool_Title_For_Narrow_Viewport_Overflow_Check',
        'description': 'Chapter 1 [b]overview[/b].',
        'category': 'collection',
        'is_active': true,
        'creator_name': 'comic_author',
        'post_ids': [201, 202],
        'post_count': 2,
      };
    } else if (path == '/posts.json') {
      body = {
        'posts': [
          {
            'id': 201,
            'file': {
              'width': 800,
              'height': 600,
              'ext': 'png',
              'size': 1000,
              'url': 'https://static1.e926.net/data/201.png',
            },
            'preview': {
              'width': 150,
              'height': 112,
              'url': 'https://static1.e926.net/data/preview/201.jpg',
            },
            'sample': {'has': false, 'width': 800, 'height': 600, 'url': null},
            'score': {'up': 10, 'down': 0, 'total': 10},
            'fav_count': 8,
            'is_favorited': false,
            'rating': 's',
            'tags': {
              'general': ['fox'],
              'artist': ['a'],
            },
            'relationships': {
              'parent_id': null,
              'has_children': false,
              'children': <int>[],
            },
            'sources': <String>[],
            'description': '',
          },
          {
            'id': 202,
            'file': {
              'width': 800,
              'height': 600,
              'ext': 'png',
              'size': 1000,
              'url': 'https://static1.e926.net/data/202.png',
            },
            'preview': {
              'width': 150,
              'height': 112,
              'url': 'https://static1.e926.net/data/preview/202.jpg',
            },
            'sample': {'has': false, 'width': 800, 'height': 600, 'url': null},
            'score': {'up': 5, 'down': 0, 'total': 5},
            'fav_count': 3,
            'is_favorited': false,
            'rating': 's',
            'tags': {
              'general': ['fox'],
              'artist': ['a'],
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
    } else if (path == '/forum_topics.json') {
      final categoryId = options.uri.queryParameters['search[category_id]'];
      if (categoryId == '4') {
        body = [
          {
            'id': 901,
            'title': 'Bug Report: long_topic_title_for_narrow_check',
            'category_id': 4,
            'response_count': 4,
            'is_sticky': false,
            'is_locked': false,
            'creator_name': 'signed_user',
          },
        ];
      } else {
        body = [
          {
            'id': 900,
            'title': 'Tag Alias Request: long_topic_title_for_narrow_check',
            'category_id': 2,
            'response_count': 12,
            'is_sticky': true,
            'is_locked': false,
            'creator_name': 'signed_user',
          },
        ];
      }
    } else if (path == '/forum_posts.json' && method == 'GET') {
      body = [
        {
          'id': 9001,
          'topic_id': 900,
          'body': 'Supporting this tag implication proposal.',
          'creator_name': 'signed_user',
          'is_hidden': true,
          'warning_type': 'warning',
          'vote_score': 2,
        },
      ];
    } else if (path == '/forum_post_votes.json') {
      body = [
        {
          'id': 1,
          'forum_post_id': 9001,
          'creator_id': 10,
          'creator_name': 'signed_user',
          'score': 1,
          'created_at': '2026-11-20T12:00:00.000Z',
        },
        {
          'id': 2,
          'forum_post_id': 9001,
          'creator_id': 11,
          'creator_name': 'voter_fox',
          'score': 2,
          'created_at': '2026-11-20T12:05:00.000Z',
        },
        {
          'id': 3,
          'forum_post_id': 9001,
          'creator_id': 12,
          'creator_name': 'neutral_owl',
          'score': 0,
          'created_at': '2026-11-20T12:10:00.000Z',
        },
        {
          'id': 4,
          'forum_post_id': 9001,
          'creator_id': 13,
          'creator_name': 'downvoter_wolf',
          'score': -1,
          'created_at': '2026-11-20T12:15:00.000Z',
        },
      ];
    } else if (path == '/post_sets/for_select.json') {
      if (failSets) {
        status = 500;
        body = {'success': false, 'message': 'Server error loading sets.'};
      } else if (emptySets) {
        body = <String, Object>{};
      } else {
        body = {
          'Owned': [
            for (var i = 1; i <= 8; i++) ['Collection Set Number $i', 100 + i],
          ],
          'Maintained': [
            ['Maintained Group Set', 201],
          ],
        };
      }
    } else if (path == '/post_sets.json') {
      body = <Object>[];
    } else if (path.endsWith('/add_posts.json')) {
      status = 201;
      body = {
        'id': 101,
        'name': 'Collection Set Number 1',
        'shortname': 'set_1',
        'description': '',
        'is_public': true,
        'transfer_on_delete': false,
        'post_ids': [501],
        'post_count': 1,
      };
    } else if (path == '/pool_versions.json') {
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
      ];
    } else if (path == '/pool_element/recent.json') {
      body = [
        {'id': 500, 'name': 'Fox_Adventure_Chapter_1'},
        {'id': 502, 'name': 'Sketchbook_Collection'},
      ];
    }

    return ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  testWidgets(
    'ForumsScreen (Topics + Posts Search), ForumTopicDetailScreen, ForumPostVoteBar & VotersSheet pass 44x44 targets & 320x568 @ 2.0x across {Light, Dark, AMOLED}',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accountRepo = AccountRepository(prefs);
      await accountRepo.load();
      await accountRepo.saveAndActivate(
        host: 'https://e926.net',
        username: 'signed_user',
        apiKey: 'secret',
      );
      final dio = Dio()..httpClientAdapter = _MatrixCommunityAdapter();
      final api = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );

      for (final t in _themes()) {
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('forums_${t.name}'),
            theme: t.theme,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                textScaler: TextScaler.linear(2.0),
              ),
              child: ForumsScreen(
                accountRepository: accountRepo,
                apiClient: api,
                onSearchTagQuery: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Select category 2 so forums_mark_category_read_button also renders in AppActionPill.
        final cat2 = find.byKey(const ValueKey('forum_cat_2'));
        await tester.ensureVisible(cat2);
        await tester.pumpAndSettle();
        await tester.tap(cat2);
        await tester.pumpAndSettle();

        _assertDesignInvariants(
          tester,
          label: 'ForumsScreen Topics ${t.name} 320x568 @ 2.0x',
        );
        _assertBottomChromeUniformity(
          tester,
          hasSearchBar: true,
          label: 'ForumsScreen ${t.name}',
        );

        // Switch to Posts Search mode.
        final postsSearchBtn = find.text('Posts Search');
        await tester.ensureVisible(postsSearchBtn);
        await tester.pumpAndSettle();
        await tester.tap(postsSearchBtn);
        await tester.pumpAndSettle();
        _assertDesignInvariants(
          tester,
          label: 'ForumsScreen Posts Search ${t.name} 320x568 @ 2.0x',
        );

        // Open ForumTopicDetailScreen.
        await tester.tap(find.byKey(const ValueKey('forum_search_post_9001')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('forum_topic_detail_900')),
          findsOneWidget,
        );
        _assertDesignInvariants(
          tester,
          label: 'ForumTopicDetailScreen ${t.name} 320x568 @ 2.0x',
        );

        // Verify ForumPostVoteBar renders compact controls cleanly at 2.0x.
        final countBtnSize = tester.getSize(
          find.byKey(const ValueKey('forum_vote_count_button_9001')),
        );
        expect(countBtnSize.width, greaterThanOrEqualTo(32.0));
        expect(countBtnSize.height, greaterThanOrEqualTo(24.0));

        for (final score in [1, 0, -1, 2]) {
          final btnFinder = find.byKey(
            ValueKey('forum_vote_btn_${score}_9001'),
          );
          await tester.ensureVisible(btnFinder);
          await tester.pumpAndSettle();
          final size = tester.getSize(btnFinder);
          expect(size.width, greaterThanOrEqualTo(32.0));
          expect(size.height, greaterThanOrEqualTo(28.0));
        }

        // Open ForumPostVotersSheet at 320x568 @ 2.0x.
        final countBtn = find.byKey(
          const ValueKey('forum_vote_count_button_9001'),
        );
        await tester.ensureVisible(countBtn);
        await tester.pumpAndSettle();
        await tester.tap(countBtn);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('forum_voters_sheet_9001')),
          findsOneWidget,
        );
        _assertDesignInvariants(
          tester,
          label: 'ForumPostVotersSheet ${t.name} 320x568 @ 2.0x',
        );
      }
    },
  );

  testWidgets(
    'SaveToSetSheet, SetEditorSheet, PoolEditorSheet, PoolVersionsSheet, AddToPoolSheet & PostPoolsBanner pass 320x568 @ 2.0x across {Light, Dark, AMOLED} and preserve dynamic viewInsets',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final account = SiteAccount(
        id: 'acc-1',
        host: 'https://e926.net',
        username: 'signed_user',
        apiKey: 'secret',
      );
      final dio = Dio()..httpClientAdapter = _MatrixCommunityAdapter();
      final client = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      final api = SetsAndPoolsApi(client);

      for (final t in _themes()) {
        // 1. SaveToSetSheet with >6 sets + status banner + dynamic viewInsets.
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('save_set_${t.name}'),
            theme: t.theme,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                textScaler: TextScaler.linear(2.0),
              ),
              child: Scaffold(
                body: Builder(
                  builder: (context) => FilledButton(
                    onPressed: () => showSaveToSetSheet(
                      context: context,
                      apiClient: client,
                      api: api,
                      account: account,
                      postIds: const [501],
                    ),
                    child: const Text('SaveSet'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('SaveSet'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('save_to_set_checkbox_101')),
        );
        await tester.pumpAndSettle();
        _assertDesignInvariants(
          tester,
          label: 'SaveToSetSheet ${t.name} 320x568 @ 2.0x',
        );

        // Close SaveToSetSheet.
        await tester.tap(find.byKey(const ValueKey('save_to_set_done_button')));
        await tester.pumpAndSettle();

        // 2. SetEditorSheet (with Delete + Save Changes).
        await tester.pumpWidget(
          MaterialApp(
            theme: t.theme,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                textScaler: TextScaler.linear(2.0),
              ),
              child: Scaffold(
                body: Builder(
                  builder: (context) => FilledButton(
                    onPressed: () => showSetEditorSheet(
                      context: context,
                      apiClient: client,
                      api: api,
                      account: account,
                      existingSet: const PostSetDetail(
                        id: 101,
                        name: 'Cozy Foxes',
                        shortname: 'cozy_foxes',
                        description: 'Desc',
                        isPublic: true,
                        transferOnDelete: false,
                      ),
                    ),
                    child: const Text('SetEditor'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('SetEditor'));
        await tester.pumpAndSettle();
        _assertDesignInvariants(
          tester,
          label: 'SetEditorSheet ${t.name} 320x568 @ 2.0x',
        );
        Navigator.of(
          tester.element(find.byKey(const ValueKey('set_editor_sheet'))),
        ).pop();
        await tester.pumpAndSettle();

        // 3. PoolEditorSheet (isStaff: true, 3 posts -> 44x44 buttons).
        await tester.pumpWidget(
          MaterialApp(
            theme: t.theme,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                textScaler: TextScaler.linear(2.0),
              ),
              child: Scaffold(
                body: Builder(
                  builder: (context) => FilledButton(
                    onPressed: () => showPoolEditorSheet(
                      context: context,
                      apiClient: client,
                      api: api,
                      account: account,
                      isStaff: true,
                      existingPool: const PoolDetailItem(
                        id: 500,
                        name: 'Fox_Adventure_Chapter_1',
                        category: 'collection',
                        postIds: [10, 20, 30],
                        postCount: 3,
                      ),
                    ),
                    child: const Text('PoolEditor'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('PoolEditor'));
        await tester.pumpAndSettle();
        _assertDesignInvariants(
          tester,
          label: 'PoolEditorSheet ${t.name} 320x568 @ 2.0x',
        );
        for (final key in [
          const ValueKey('pool_editor_move_up_20'),
          const ValueKey('pool_editor_move_down_20'),
          const ValueKey('pool_editor_remove_20'),
        ]) {
          final finder = find.byKey(key);
          await tester.ensureVisible(finder);
          await tester.pumpAndSettle();
          final size = tester.getSize(finder);
          expect(size.width, greaterThanOrEqualTo(44.0));
          expect(size.height, greaterThanOrEqualTo(44.0));
        }
        Navigator.of(
          tester.element(find.byKey(const ValueKey('pool_editor_sheet'))),
        ).pop();
        await tester.pumpAndSettle();

        // 4. PoolVersionsSheet & AddToPoolSheet.
        await tester.pumpWidget(
          MaterialApp(
            theme: t.theme,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                textScaler: TextScaler.linear(2.0),
              ),
              child: Scaffold(
                body: Column(
                  children: [
                    Builder(
                      builder: (context) => FilledButton(
                        onPressed: () => showPoolVersionsSheet(
                          context: context,
                          apiClient: client,
                          api: api,
                          account: account,
                          poolId: 500,
                          poolName: 'Fox_Adventure_Chapter_1',
                        ),
                        child: const Text('PoolVersions'),
                      ),
                    ),
                    Builder(
                      builder: (context) => FilledButton(
                        onPressed: () => showAddToPoolSheet(
                          context: context,
                          apiClient: client,
                          api: api,
                          account: account,
                          postId: 501,
                        ),
                        child: const Text('AddToPool'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('PoolVersions'));
        await tester.pumpAndSettle();
        _assertDesignInvariants(
          tester,
          label: 'PoolVersionsSheet ${t.name} 320x568 @ 2.0x',
        );
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('AddToPool'));
        await tester.pumpAndSettle();
        _assertDesignInvariants(
          tester,
          label: 'AddToPoolSheet ${t.name} 320x568 @ 2.0x',
        );
        Navigator.of(
          tester.element(find.byKey(const ValueKey('add_to_pool_sheet'))),
        ).pop();
        await tester.pumpAndSettle();

        // 5. PostPoolsBanner + confirm dialog.
        await tester.pumpWidget(
          MaterialApp(
            theme: t.theme,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                textScaler: TextScaler.linear(2.0),
              ),
              child: Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(12),
                  child: PostPoolsBanner(
                    postId: 20,
                    canRemove: true,
                    onNavigateToPostId: (_) {},
                    onOpenPool: (_) {},
                    onRemoveFromPool: (_) {},
                    pools: const [
                      PoolDetailItem(
                        id: 500,
                        name: 'Fox_Adventure_Chapter_1',
                        category: 'series',
                        postIds: [10, 20, 30],
                        postCount: 3,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        _assertDesignInvariants(
          tester,
          label: 'PostPoolsBanner ${t.name} 320x568 @ 2.0x',
        );
        for (final key in [
          const ValueKey('pool_banner_prev_500'),
          const ValueKey('pool_banner_open_500'),
          const ValueKey('pool_banner_next_500'),
          const ValueKey('pool_banner_remove_500'),
        ]) {
          expect(
            tester.getSize(find.byKey(key)).height,
            greaterThanOrEqualTo(44.0),
          );
        }
        await tester.tap(find.byKey(const ValueKey('pool_banner_remove_500')));
        await tester.pumpAndSettle();
        _assertDesignInvariants(
          tester,
          label: 'PostPoolsBanner dialog ${t.name} 320x568 @ 2.0x',
        );
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
      }

      // Dynamic viewInsets 0 -> 220 -> 0 state & focus preservation on SaveToSetSheet.
      var bottomInset = 0.0;
      late StateSetter setHostState;
      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            setHostState = setState;
            return MediaQuery(
              data: MediaQueryData(
                size: const Size(320, 568),
                textScaler: const TextScaler.linear(2.0),
                viewInsets: EdgeInsets.only(bottom: bottomInset),
              ),
              child: MaterialApp(
                theme: buildAppTheme(
                  brightness: Brightness.dark,
                  useAmoledDark: true,
                ),
                home: Scaffold(
                  body: Builder(
                    builder: (ctx) => FilledButton(
                      onPressed: () => showSaveToSetSheet(
                        context: ctx,
                        apiClient: client,
                        api: api,
                        account: account,
                        postIds: const [501],
                      ),
                      child: const Text('DynamicInsets'),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      );
      await tester.tap(find.text('DynamicInsets'));
      await tester.pumpAndSettle();

      final filterFinder = find.byKey(
        const ValueKey('save_to_set_filter_input'),
      );
      await tester.enterText(filterFinder, 'Set Number 3');
      await tester.pump();
      expect(
        tester.widget<TextField>(filterFinder).controller?.text,
        'Set Number 3',
      );

      setHostState(() => bottomInset = 220.0);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester.widget<TextField>(filterFinder).controller?.text,
        'Set Number 3',
      );

      setHostState(() => bottomInset = 0.0);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester.widget<TextField>(filterFinder).controller?.text,
        'Set Number 3',
      );
    },
  );

  testWidgets(
    'ForumsScreen create/edit topic & edit post dialogs with Site & Bug Reports (cat 4) pass 320x568 @ 2.0x across {Light, Dark, AMOLED}',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accountRepo = AccountRepository(prefs);
      await accountRepo.load();
      await accountRepo.saveAndActivate(
        host: 'https://e926.net',
        username: 'signed_user',
        apiKey: 'secret',
      );
      final dio = Dio()..httpClientAdapter = _MatrixCommunityAdapter();
      final api = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );

      for (final t in _themes()) {
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('forums_dialogs_${t.name}'),
            theme: t.theme,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                textScaler: TextScaler.linear(2.0),
              ),
              child: ForumsScreen(
                accountRepository: accountRepo,
                apiClient: api,
                onSearchTagQuery: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Select category 4 ('Site & Bug Reports') before opening New Topic dialog.
        final cat4 = find.byKey(const ValueKey('forum_cat_4'));
        await tester.ensureVisible(cat4);
        await tester.pumpAndSettle();
        await tester.tap(cat4);
        await tester.pumpAndSettle();

        // 1. Open _openCreateTopicDialog via forums_new_topic_button.
        final newTopicBtn = find.byKey(
          const ValueKey('forums_new_topic_button'),
        );
        await tester.ensureVisible(newTopicBtn);
        await tester.pumpAndSettle();
        await tester.tap(newTopicBtn);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('new_topic_title_input')),
          findsOneWidget,
        );
        expect(find.text('Site & Bug Reports'), findsWidgets);
        _assertDesignInvariants(
          tester,
          label: 'CreateTopicDialog ${t.name} 320x568 @ 2.0x',
        );

        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        // 2. Open ForumTopicDetailScreen for category 4 topic 901.
        final topic901 = find.byKey(const ValueKey('forum_topic_901'));
        await tester.ensureVisible(topic901);
        await tester.pumpAndSettle();
        await tester.tap(topic901);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('forum_topic_detail_901')),
          findsOneWidget,
        );

        // 3. Open _openEditTopicDialog via forum_topic_owner_menu -> Edit topic.
        await tester.tap(find.byKey(const ValueKey('forum_topic_owner_menu')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Edit topic'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('edit_topic_title_input')),
          findsOneWidget,
        );
        expect(find.text('Site & Bug Reports'), findsWidgets);
        _assertDesignInvariants(
          tester,
          label: 'EditTopicDialog ${t.name} 320x568 @ 2.0x',
        );

        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        // 4. Open _openEditPostDialog via forum_post_edit_9001.
        final editPostBtn = find.byKey(const ValueKey('forum_post_edit_9001'));
        await tester.ensureVisible(editPostBtn);
        await tester.pumpAndSettle();
        await tester.tap(editPostBtn);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('edit_forum_post_input_9001')),
          findsOneWidget,
        );
        _assertDesignInvariants(
          tester,
          label: 'EditPostDialog ${t.name} 320x568 @ 2.0x',
        );

        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets(
    'SaveToSetSheet empty & error states render cleanly in non-scrollable ~422dp and 568dp sheets @ 2.0x across {Light, Dark, AMOLED}',
    (tester) async {
      addTearDown(tester.view.reset);

      final account = SiteAccount(
        id: 'acc-1',
        host: 'https://e926.net',
        username: 'signed_user',
        apiKey: 'secret',
      );

      for (final viewport in const [Size(320, 480), Size(320, 568)]) {
        tester.view.physicalSize = viewport;
        tester.view.devicePixelRatio = 1.0;

        for (final t in _themes()) {
          for (final isError in [false, true]) {
            final dio = Dio()
              ..httpClientAdapter = _MatrixCommunityAdapter(
                emptySets: !isError,
                failSets: isError,
              );
            final client = E621ApiClient(
              dio: dio,
              rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
            );
            final api = SetsAndPoolsApi(client);

            await tester.pumpWidget(
              MaterialApp(
                key: ValueKey(
                  'save_set_state_${viewport.height}_${t.name}_$isError',
                ),
                theme: t.theme,
                home: MediaQuery(
                  data: MediaQueryData(
                    size: viewport,
                    textScaler: const TextScaler.linear(2.0),
                  ),
                  child: Scaffold(
                    body: Builder(
                      builder: (context) => FilledButton(
                        onPressed: () => showSaveToSetSheet(
                          context: context,
                          apiClient: client,
                          api: api,
                          account: account,
                          postIds: const [501],
                        ),
                        child: const Text('OpenSaveSet'),
                      ),
                    ),
                  ),
                ),
              ),
            );

            await tester.tap(find.text('OpenSaveSet'));
            await tester.pumpAndSettle();

            if (isError) {
              expect(find.byType(ExpressiveErrorCard), findsOneWidget);
            } else {
              expect(find.byType(ExpressiveEmptyState), findsOneWidget);
            }
            expect(
              find.descendant(
                of: find.byKey(const ValueKey('save_to_set_sheet')),
                matching: find.byType(SingleChildScrollView),
              ),
              findsWidgets,
            );
            _assertDesignInvariants(
              tester,
              label:
                  'SaveToSetSheet ${isError ? "error" : "empty"} ${t.name} ${viewport.width}x${viewport.height} @ 2.0x',
            );

            await tester.tap(
              find.byKey(const ValueKey('save_to_set_done_button')),
            );
            await tester.pumpAndSettle();
          }
        }
      }
    },
  );

  testWidgets(
    'AppBottomUtilityRow with mirrored=true (leftHandedMode) mirrors community chrome on 412x915 and stacks cleanly on 320x568 @ 2.0x across {Light, Dark, AMOLED}',
    (tester) async {
      addTearDown(tester.view.reset);

      for (final t in _themes()) {
        // Wide single-row mirrored check.
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          MaterialApp(
            theme: t.theme.copyWith(platform: TargetPlatform.linux),
            home: MediaQuery(
              data: const MediaQueryData(size: Size(412, 915)),
              child: Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: AppBottomUtilityRow(
                      mirrored: true,
                      pager: ListingPagerBar(
                        page: 2,
                        canGoPrevious: true,
                        canGoNext: true,
                        onPrevious: () {},
                        onNext: () {},
                      ),
                      trailing: AppActionPill(
                        actions: [
                          IconButton(
                            key: const ValueKey(
                              'forums_mark_category_read_button',
                            ),
                            tooltip: 'Mark category read',
                            onPressed: () {},
                            icon: const Icon(Icons.done_all_rounded),
                          ),
                          ListingCreateButton(
                            key: const ValueKey('forums_new_topic_button'),
                            label: 'New Topic',
                            onPressed: () {},
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final actionRect = tester.getRect(find.byType(AppActionPill));
        final pagerRect = tester.getRect(find.byType(AppPagerPill));
        expect(
          actionRect.center.dx,
          lessThan(pagerRect.center.dx),
          reason:
              'mirrored=true flips AppActionPill left of AppPagerPill (${t.name})',
        );
        _assertDesignInvariants(
          tester,
          label: 'AppBottomUtilityRow mirrored ${t.name} 412x915',
        );
        _assertBottomChromeUniformity(
          tester,
          hasSearchBar: false,
          label: 'AppBottomUtilityRow mirrored ${t.name} 412x915',
        );

        // Narrow 320x568 @ 2.0x mirrored check.
        tester.view.physicalSize = const Size(320, 568);
        await tester.pumpWidget(
          MaterialApp(
            theme: t.theme,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                textScaler: TextScaler.linear(2.0),
              ),
              child: Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: AppBottomUtilityRow(
                      mirrored: true,
                      pager: ListingPagerBar(
                        page: 2,
                        canGoPrevious: true,
                        canGoNext: true,
                        onPrevious: () {},
                        onNext: () {},
                      ),
                      trailing: AppActionPill(
                        actions: [
                          IconButton(
                            tooltip: 'Mark category read',
                            onPressed: () {},
                            icon: const Icon(Icons.done_all_rounded),
                          ),
                          ListingCreateButton(
                            label: 'New Topic',
                            onPressed: () {},
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        _assertDesignInvariants(
          tester,
          label: 'AppBottomUtilityRow mirrored ${t.name} 320x568 @ 2.0x',
        );
        _assertBottomChromeUniformity(
          tester,
          hasSearchBar: false,
          label: 'AppBottomUtilityRow mirrored ${t.name} 320x568 @ 2.0x',
        );
      }
    },
  );
}
