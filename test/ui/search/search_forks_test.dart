import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/blacklist/blacklist_repository.dart';
import 'package:e305/data/posts/search_filters.dart';
import 'package:e305/data/posts/search_fork_sessions.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/search/post_grid_tile.dart';
import 'package:e305/ui/search/search_controller.dart';
import 'package:e305/ui/search/search_screen.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _forkButton = ValueKey('fork_search_button');
const _saveSession = ValueKey('save_search_fork_session');
const _savedSessions = ValueKey('saved_search_fork_sessions');
const _sessionName = ValueKey('search_fork_session_name');
const _originalTab = ValueKey('search_fork_original_tab');
const _branchTab = ValueKey('search_fork_branch_tab');

Finder _editor(String branch) => find.descendant(
  of: find.byKey(ValueKey('search_fork_${branch}_query')),
  matching: find.byType(EditableText),
);

Finder _grid(String branch) =>
    find.byKey(PageStorageKey('search_fork_${branch}_grid'));

ScrollPosition _position(WidgetTester tester, String branch) => tester
    .state<ScrollableState>(
      find.descendant(of: _grid(branch), matching: find.byType(Scrollable)),
    )
    .position;

Future<void> _submit(WidgetTester tester, Finder input, String text) async {
  await tester.enterText(input, text);
  await tester.testTextInput.receiveAction(TextInputAction.search);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'search fork coalescing shares only concurrent identical requests',
    () async {
      final response = Completer<void>();
      final started = Completer<void>();
      final adapter = _PostsAdapter(
        false,
        beforeResponse: (request) {
          if (!_isSharedQuery(request)) return Future.value();
          if (!started.isCompleted) started.complete();
          return response.future;
        },
      );
      final (_, base, fork) = await _forkControllers(adapter);
      addTearDown(() {
        if (!response.isCompleted) response.complete();
      });

      final first = base.submitQuery('shared');
      final second = fork.submitQuery('shared');
      await started.future;
      response.complete();
      await Future.wait([first, second]);

      expect(adapter.requests.where(_isSharedQuery), hasLength(1));
      expect(base.posts.single.id, 701);
      expect(fork.posts.single.id, 701);

      await base.refresh();
      expect(adapter.requests.where(_isSharedQuery), hasLength(2));
    },
  );

  test(
    'search fork coalescing isolates superseded branches and old accounts',
    () async {
      final oldResponse = Completer<void>();
      final started = Completer<void>();
      final adapter = _PostsAdapter(
        false,
        beforeResponse: (request) {
          if (!_isSharedQuery(request) || request.uri.host != 'e926.net') {
            return Future.value();
          }
          if (!started.isCompleted) started.complete();
          return oldResponse.future;
        },
      );
      final (accounts, base, fork) = await _forkControllers(adapter);
      addTearDown(() {
        if (!oldResponse.isCompleted) oldResponse.complete();
      });

      final first = base.submitQuery('shared');
      final second = fork.submitQuery('shared');
      await started.future;
      await fork.submitQuery('wolf');
      await second;
      expect(base.isLoading, isTrue);
      expect(fork.posts.first.id, 302);

      await accounts.saveAndActivate(host: 'e621.net');
      expect(base.posts, isEmpty);
      expect(fork.posts, isEmpty);
      await fork.submitQuery('shared');
      expect(fork.posts.single.id, 801);
      oldResponse.complete();
      await first;

      expect(base.posts, isEmpty);
      expect(fork.posts.single.id, 801);
      expect(
        adapter.requests
            .where(_isSharedQuery)
            .map((request) => request.uri.host),
        ['e926.net', 'e621.net'],
      );
    },
  );

  testWidgets(
    'a saved session reloads both branches under the current account',
    (tester) async {
      final fixture = await _pumpSearch(tester, size: const Size(1200, 900));
      await _submit(
        tester,
        find.byKey(const ValueKey('search_bar_input')),
        'fox',
      );
      await tester.tap(find.byKey(const ValueKey('filters_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('filter_order_score')));
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_forkButton));
      await tester.pumpAndSettle();
      await _submit(tester, _editor('branch'), 'wolf');
      await tester.drag(_grid('branch'), const Offset(-260, 0));
      await tester.pumpAndSettle();
      await _nameSession(tester, 'Forest comparison');

      await tester.pageBack();
      await tester.pumpAndSettle();
      final current = await fixture.accounts.saveAndActivate(host: 'e621.net');
      await fixture.blacklist.saveRules(current, 'id:304', syncToServer: false);
      await fixture.remount();
      final beforeReopen = fixture.requests.length;
      await _reopenSession(tester, 'Forest comparison');

      final requests = fixture.requests
          .skip(beforeReopen)
          .where((request) => request.uri.path == '/posts.json');
      expect(requests.map((request) => request.uri.host), [
        'e621.net',
        'e621.net',
      ]);
      expect(
        requests.map((request) => request.uri.queryParameters['tags']),
        unorderedEquals([
          'fox order:score status:active',
          'wolf order:score status:active',
        ]),
      );
      expect(
        requests
            .singleWhere(
              (request) =>
                  request.uri.queryParameters['tags']!.startsWith('wolf'),
            )
            .uri
            .queryParameters['page'],
        '2',
      );
      expect(find.text('Page 2'), findsOneWidget);
      expect(
        tester
            .widgetList<PostGridTile>(find.byType(PostGridTile))
            .any((tile) => tile.post.id == 304),
        isFalse,
      );
      expect(
        fixture.requests.every((request) => request.method == 'GET'),
        isTrue,
      );

      await fixture.accounts.saveAndActivate(host: 'e926.net');
      await tester.pumpAndSettle();
      expect(find.text('The active account changed.'), findsOneWidget);
      expect(find.byType(PostGridTile), findsNothing);
    },
  );

  testWidgets(
    'a compact saved session restores its anchor and can be renamed and deleted',
    (tester) async {
      final fixture = await _pumpSearch(
        tester,
        size: const Size(320, 568),
        largeFixture: true,
        brightness: Brightness.dark,
        amoled: true,
      );
      await tester.tap(find.byKey(_forkButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_branchTab));
      await tester.pumpAndSettle();
      await _submit(tester, _editor('branch'), 'wolf');
      await tester.drag(_grid('branch'), const Offset(0, -460));
      await tester.pumpAndSettle();
      expect(_position(tester, 'branch').pixels, greaterThan(200));
      await _nameSession(tester, 'Woodlands');
      await fixture.remount();
      await _reopenSession(tester, 'Woodlands');
      expect(_position(tester, 'branch').pixels, greaterThan(200));
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(_savedSessions));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Manage Woodlands'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(_sessionName), 'Evening walk');
      await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
      await tester.pumpAndSettle();
      expect(find.text('Evening walk'), findsOneWidget);
      await tester.tap(find.byTooltip('Manage Evening walk'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(find.text('No saved fork sessions.'), findsOneWidget);
      expect(
        fixture.prefs.getStringList('e305.search_fork_sessions.v1'),
        isEmpty,
      );
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'forked search retains only its own visited pages and filters',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      await accounts.load();
      await accounts.saveAndActivate(host: 'e926.net');
      final adapter = _PostsAdapter(false);
      final source = PostSearchController(
        accountRepository: accounts,
        apiClient: E621ApiClient(
          dio: Dio()..httpClientAdapter = adapter,
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        ),
      );
      addTearDown(accounts.dispose);
      addTearDown(source.dispose);
      await source.submitQuery('fox');
      await source.applyFilters(const SearchFilters(order: 'score'));

      final requestsBeforeFork = adapter.requests.length;
      final base = source.forkSearch();
      final fork = source.forkSearch();
      addTearDown(base.dispose);
      addTearDown(fork.dispose);
      expect(adapter.requests, hasLength(requestsBeforeFork));
      expect(fork.rawQuery, 'fox');
      expect(fork.filters.order, 'score');
      expect(fork.posts.map((post) => post.id), [303, 301, 305, 306]);

      await fork.submitQuery('wolf');
      await fork.nextPage();
      expect(adapter.requests.last.uri.queryParameters['page'], '2');
      expect(fork.currentPage, 2);
      expect(fork.posts.map((post) => post.id), [304, 303]);
      expect(fork.loadedForkPosts.map((post) => post.id), [
        302,
        301,
        305,
        306,
        304,
        303,
      ]);
      expect(base.currentPage, 1);
      expect(base.loadedForkPosts.map((post) => post.id), [303, 301, 305, 306]);

      await fork.applyFilters(const SearchFilters(order: 'favcount'));
      expect(fork.currentPage, 1);
      expect(fork.loadedForkPosts.map((post) => post.id), [302, 301, 305, 306]);
      expect(source.rawQuery, 'fox');
      expect(source.filters.order, 'score');
    },
  );

  test(
    'an empty saved checkpoint falls back to fresh first-page results',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      await accounts.load();
      await accounts.saveAndActivate(host: 'e926.net');
      final adapter = _PostsAdapter(false);
      final source = PostSearchController(
        accountRepository: accounts,
        apiClient: E621ApiClient(
          dio: Dio()..httpClientAdapter = adapter,
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        ),
        infiniteViewMode: true,
      );
      const snapshot = SearchForkBranchSnapshot(
        query: 'wolf',
        filters: SearchFilters(),
        page: 8,
        pageParam: 'b8888',
        anchorPostId: 8887,
      );
      final restored = source.prepareSavedSearchFork(snapshot);
      addTearDown(accounts.dispose);
      addTearDown(source.dispose);
      addTearDown(restored.dispose);

      await restored.loadSavedForkPage(snapshot);

      expect(
        adapter.requests.map((request) => request.uri.queryParameters['page']),
        ['b8888', '1'],
      );
      expect(restored.currentPage, 1);
      expect(restored.infiniteLoadedPage, 1);
      expect(restored.posts.map((post) => post.id), [302, 301, 305, 306]);
    },
  );

  testWidgets('wide forks use visible post IDs from each loaded branch', (
    tester,
  ) async {
    final fixture = await _pumpSearch(
      tester,
      size: const Size(1200, 900),
      blacklistEnabled: true,
    );
    await _submit(
      tester,
      find.byKey(const ValueKey('search_bar_input')),
      'fox',
    );
    await tester.tap(find.byKey(const ValueKey('filters_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('filter_order_score')));
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_forkButton));
    await tester.pumpAndSettle();

    expect(
      tester.widget<EditableText>(_editor('original')).controller.text,
      'fox',
    );
    expect(
      tester.widget<EditableText>(_editor('branch')).controller.text,
      'fox',
    );
    expect(find.text('2 in both'), findsNWidgets(2));

    await _submit(tester, _editor('branch'), 'wolf');
    expect(
      tester.widget<EditableText>(_editor('original')).controller.text,
      'fox',
    );
    expect(
      fixture.requests.last.uri.queryParameters['tags'],
      'wolf order:score status:active',
    );
    expect(fixture.requests.last.uri.host, 'e926.net');
    expect(
      fixture.requests.every((request) => request.method == 'GET'),
      isTrue,
    );
    expect(find.text('1 in both'), findsNWidgets(2));
    expect(find.text('1 only here'), findsNWidgets(2));
    expect(
      find.byKey(const ValueKey('search_fork_original_shared_301')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('search_fork_original_only_303')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('search_fork_branch_only_302')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('search_fork_branch_shared_305')),
      findsNothing,
    );
    final tiles = tester.widgetList<PostGridTile>(find.byType(PostGridTile));
    expect(tiles.where((tile) => tile.post.id == 305).length, 2);
    expect(
      tiles
          .where((tile) => tile.post.id == 305)
          .every((tile) => tile.isBlurredByBlacklist),
      isTrue,
    );
    expect(tiles.any((tile) => tile.post.id == 306), isFalse);

    await tester.drag(_grid('branch'), const Offset(-260, 0));
    await tester.pumpAndSettle();
    expect(fixture.requests.last.uri.queryParameters['page'], '2');
    expect(find.text('2 in both'), findsNWidgets(2));
    expect(
      find.byKey(const ValueKey('search_fork_original_shared_303')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('search_fork_branch_only_304')),
      findsOneWidget,
    );

    await fixture.accounts.saveAndActivate(host: 'e621.net');
    await tester.pumpAndSettle();
    expect(find.byType(PostGridTile), findsNothing);
    expect(
      fixture.requests.where(
        (request) =>
            request.uri.host == 'e621.net' &&
            (request.uri.queryParameters['tags'] ?? '').contains('wolf'),
      ),
      isEmpty,
    );
  });

  for (final (label, brightness, amoled) in [
    ('light', Brightness.light, false),
    ('dark', Brightness.dark, false),
    ('AMOLED', Brightness.dark, true),
  ]) {
    testWidgets('compact $label forks keep draft and scroll independently', (
      tester,
    ) async {
      await _pumpSearch(
        tester,
        size: const Size(320, 760),
        largeFixture: true,
        brightness: brightness,
        amoled: amoled,
      );
      await tester.tap(find.byKey(_forkButton));
      await tester.pumpAndSettle();

      await tester.drag(_grid('original'), const Offset(0, -370));
      await tester.pumpAndSettle();
      final originalOffset = _position(tester, 'original').pixels;
      expect(originalOffset, greaterThan(0));

      await tester.tap(find.byKey(_branchTab));
      await tester.pumpAndSettle();
      expect(_grid('original'), findsNothing);
      expect(_position(tester, 'branch').pixels, 0);
      await _submit(tester, _editor('branch'), 'wolf');
      await tester.drag(_grid('branch'), const Offset(0, -180));
      await tester.pumpAndSettle();
      final branchOffset = _position(tester, 'branch').pixels;
      expect(branchOffset, greaterThan(0));

      await tester.tap(find.byKey(_originalTab));
      await tester.pumpAndSettle();
      expect(_position(tester, 'original').pixels, originalOffset);
      expect(
        tester.widget<EditableText>(_editor('original')).controller.text,
        isEmpty,
      );

      await tester.tap(find.byKey(_branchTab));
      await tester.pumpAndSettle();
      expect(_position(tester, 'branch').pixels, branchOffset);
      expect(
        tester.widget<EditableText>(_editor('branch')).controller.text,
        'wolf',
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'SearchBarButton.forkSearch hides and restores Fork this search and Saved search forks independently',
    (tester) async {
      final harness = await _pumpSearch(tester, size: const Size(1280, 800));
      expect(find.byKey(_forkButton), findsOneWidget);
      expect(find.byKey(_savedSessions), findsOneWidget);

      // Hiding sectionActions alone keeps fork buttons visible.
      await harness.settings.setSearchBarButtonVisible(
        SearchBarButton.sectionActions,
        false,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(_forkButton), findsOneWidget);
      expect(find.byKey(_savedSessions), findsOneWidget);

      // Hiding forkSearch removes both fork buttons cleanly.
      await harness.settings.setSearchBarButtonVisible(
        SearchBarButton.forkSearch,
        false,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(_forkButton), findsNothing);
      expect(find.byKey(_savedSessions), findsNothing);

      // Re-enabling forkSearch restores both buttons.
      await harness.settings.setSearchBarButtonVisible(
        SearchBarButton.forkSearch,
        true,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(_forkButton), findsOneWidget);
      expect(find.byKey(_savedSessions), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

Future<void> _nameSession(WidgetTester tester, String name) async {
  await tester.tap(find.byKey(_saveSession));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(_sessionName), name);
  await tester.tap(find.widgetWithText(FilledButton, 'Save'));
  await tester.pumpAndSettle();
}

Future<void> _reopenSession(WidgetTester tester, String name) async {
  await tester.tap(find.byKey(_savedSessions));
  await tester.pumpAndSettle();
  await tester.tap(find.text(name));
  await tester.pumpAndSettle();
}

Future<
  ({
    AccountRepository accounts,
    BlacklistRepository blacklist,
    SettingsRepository settings,
    SharedPreferences prefs,
    List<RequestOptions> requests,
    Future<void> Function() remount,
  })
>
_pumpSearch(
  WidgetTester tester, {
  required Size size,
  bool largeFixture = false,
  bool blacklistEnabled = false,
  Brightness brightness = Brightness.light,
  bool amoled = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final accounts = AccountRepository(prefs);
  await accounts.load();
  final account = await accounts.saveAndActivate(host: 'e926.net');
  final settings = SettingsRepository(prefs);
  await settings.load();
  await settings.setPostGridViewMode(PostGridViewMode.squarePaged);
  await settings.setLeftHandedMode(size.width < 840);
  final blacklist = BlacklistRepository(prefs);
  if (blacklistEnabled) {
    await blacklist.setDisplayMode(BlacklistDisplayMode.blur);
    await blacklist.saveRules(account, 'hidden_tag', syncToServer: false);
  }
  final adapter = _PostsAdapter(largeFixture);
  final api = E621ApiClient(
    dio: Dio()..httpClientAdapter = adapter,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
  );
  addTearDown(() {
    blacklist.dispose();
    settings.dispose();
    accounts.dispose();
  });
  Future<void> remount() async {
    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        theme: buildAppTheme(brightness: brightness, useAmoledDark: amoled)
            .copyWith(
              platform: size.width < 840
                  ? TargetPlatform.android
                  : TargetPlatform.linux,
            ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(size.width < 840 ? 2 : 1)),
          child: child!,
        ),
        home: SearchScreen(
          accountRepository: accounts,
          settingsRepository: settings,
          apiClient: api,
          blacklistRepository: blacklist,
          forkSessions: SearchForkSessionRepository(prefs),
          autocompleteDebounce: Duration.zero,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  await remount();
  return (
    accounts: accounts,
    blacklist: blacklist,
    settings: settings,
    prefs: prefs,
    requests: adapter.requests,
    remount: remount,
  );
}

bool _isSharedQuery(RequestOptions request) =>
    (request.uri.queryParameters['tags'] ?? '').startsWith('shared ');

Future<(AccountRepository, PostSearchController, PostSearchController)>
_forkControllers(_PostsAdapter adapter) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final accounts = AccountRepository(prefs);
  await accounts.load();
  await accounts.saveAndActivate(host: 'e926.net');
  final source = PostSearchController(
    accountRepository: accounts,
    apiClient: E621ApiClient(
      dio: Dio()..httpClientAdapter = adapter,
      rateLimiter: ApiRateLimiter(minInterval: Duration.zero, maxConcurrent: 4),
    ),
  );
  await source.submitQuery('fox');
  final base = source.forkSearch();
  final fork = source.forkSearch();
  addTearDown(accounts.dispose);
  addTearDown(source.dispose);
  addTearDown(base.dispose);
  addTearDown(fork.dispose);
  return (accounts, base, fork);
}

class _PostsAdapter implements HttpClientAdapter {
  _PostsAdapter(this.largeFixture, {this.beforeResponse});

  final bool largeFixture;
  final Future<void> Function(RequestOptions)? beforeResponse;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    await beforeResponse?.call(options);
    final isWolf = (options.uri.queryParameters['tags'] ?? '').contains('wolf');
    final Object body;
    if (options.uri.path != '/posts.json') {
      body = const <Object>[];
    } else if (_isSharedQuery(options)) {
      body = {
        'posts': [_post(options.uri.host == 'e926.net' ? 701 : 801)],
      };
    } else if (largeFixture) {
      final firstId = isWolf ? 900 : 800;
      body = {
        'posts': [
          for (var index = 0; index < 36; index++) _post(firstId - index),
        ],
      };
    } else if (options.uri.queryParameters['page'] == 'b8888') {
      body = {'posts': const []};
    } else if (options.uri.queryParameters['page'] == '2') {
      body = {
        'posts': [_post(304), _post(303)],
      };
    } else {
      body = {
        'posts': [
          _post(isWolf ? 302 : 303),
          _post(301),
          _post(305, tags: ['hidden_tag']),
          _post(306, rating: 'e'),
        ],
      };
    }
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  Map<String, Object> _post(
    int id, {
    String rating = 's',
    List<String> tags = const ['solo'],
  }) => {
    'id': id,
    'rating': rating,
    'file': {
      'width': 640,
      'height': 640,
      'ext': 'jpg',
      'size': 2048,
      'url': 'https://static1.e621.net/f/$id.jpg',
    },
    'preview': {
      'width': 120,
      'height': 120,
      'url': 'https://static1.e621.net/p/$id.jpg',
    },
    'sample': {'has': false, 'width': 640, 'height': 640},
    'score': {'up': 1, 'down': 0, 'total': 1},
    'fav_count': 0,
    'tags': {'general': tags},
  };

  @override
  void close({bool force = false}) {}
}
