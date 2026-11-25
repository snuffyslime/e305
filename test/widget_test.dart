import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/main.dart';
import 'package:e305/ui/accounts/account_setup_screen.dart';
import 'package:e305/ui/post_viewer/post_viewer_screen.dart';
import 'package:e305/ui/search/justified_post_grid.dart';
import 'package:e305/ui/search/post_grid_tile.dart';
import 'package:e305/ui/search/search_screen.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RoutingStubAdapter implements HttpClientAdapter {
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final path = options.uri.path;

    if (path == '/tags/autocomplete.json') {
      return ResponseBody.fromString(
        jsonEncode([
          {'id': 1, 'name': 'fox_tail', 'post_count': 540, 'category': 0},
        ]),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    }

    if (path == '/posts.json') {
      final limit = options.uri.queryParameters['limit'];
      if (limit == '1') {
        return ResponseBody.fromString(
          '[]',
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      }
      return ResponseBody.fromString(
        jsonEncode([
          {
            'id': 201,
            'file_ext': 'png',
            'width': 1920,
            'height': 1080,
            'duration': null,
            'preview_url': 'https://static1.e926.net/data/preview/201.jpg',
            'preview_webp': null,
            'sample_url': null,
            'file_url': 'https://static1.e926.net/data/201.png',
            'score': 50,
            'fav_count': 12,
            'is_favorited': false,
            'rating': 's',
          },
          {
            'id': 200,
            'file_ext': 'jpg',
            'width': 1200,
            'height': 900,
            'duration': null,
            'preview_url': 'https://static1.e926.net/data/preview/200.jpg',
            'preview_webp': null,
            'sample_url': null,
            'file_url': 'https://static1.e926.net/data/200.jpg',
            'score': 31,
            'fav_count': 8,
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

    return ResponseBody.fromString(
      '{}',
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  testWidgets(
    'E305App end-to-end: setup -> latest 2-col 4:3 grid -> inline search & invisible filter -> drawer/settings -> delete last account',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final adapter = _RoutingStubAdapter();
      final api = E621ApiClient(
        dio: Dio()..httpClientAdapter = adapter,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        retryDelay: Duration.zero,
      );

      await tester.pumpWidget(
        E305App(
          sharedPreferences: prefs,
          apiClient: api,
          autocompleteDebounce: Duration.zero,
        ),
      );
      await tester.pumpAndSettle();

      // 1. First run shows AccountSetupScreen with e926.net prefilled.
      expect(find.byType(AccountSetupScreen), findsOneWidget);
      final siteField = tester.widget<TextField>(
        find.byKey(const ValueKey('site_url_field')),
      );
      expect(siteField.controller?.text, 'e926.net');

      // 2. Browse anonymously verifies e926.net and loads latest posts in 2-col masonry grid.
      await tester.tap(find.byKey(const ValueKey('browse_anonymous_button')));
      await tester.pumpAndSettle();

      expect(find.byType(SearchScreen), findsOneWidget);
      expect(find.byType(PostGridTile), findsNWidgets(2));

      final grid = tester.widget<SliverJustifiedPostGrid>(
        find.byType(SliverJustifiedPostGrid),
      );
      expect(grid.crossAxisCount, 2);

      // Tapping a post opens the full PostViewerScreen and navigates back cleanly.
      await tester.tap(find.byType(PostGridTile).first);
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();
      expect(find.byType(PostViewerScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(SearchScreen), findsOneWidget);

      // 3. Inline SearchBar keeps grid mounted, shows autocomplete, applies invisible filter.
      final searchInput = find.byKey(const ValueKey('search_bar_input'));
      await tester.enterText(searchInput, 'fox');
      await tester.pumpAndSettle();

      expect(find.byType(PostGridTile), findsNWidgets(2));
      expect(find.text('fox_tail'), findsOneWidget);

      await tester.tap(find.text('fox_tail'));
      await tester.pumpAndSettle();
      final searchField = tester.widget<SearchBar>(searchInput);
      expect(searchField.controller?.text, 'fox_tail ');

      // Open Filters and double-tap Score chip to flip Score ↓ -> Score ↑.
      await tester.tap(find.byKey(const ValueKey('filters_button')));
      await tester.pumpAndSettle();
      final scoreChip = find.byKey(const ValueKey('filter_order_score'));
      await tester.ensureVisible(scoreChip);
      await tester.tap(scoreChip);
      await tester.pump();
      await tester.tap(scoreChip);
      await tester.pump();
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();

      // Re-focus search bar (closing FiltersSheet intentionally does not
      // auto-reopen the keyboard) and submit search to confirm visible bar
      // omits order:score_asc while API gets it.
      await tester.tap(searchInput);
      await tester.pumpAndSettle();
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(searchField.controller?.text, 'fox_tail ');
      expect(
        adapter.requests.last.uri.queryParameters['tags'],
        'fox_tail order:score_asc status:active',
      );

      // 4. Open drawer -> verify active account, default sections (including Pools & Forums), Settings -> 3 cols.
      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();

      expect(find.text('Anonymous'), findsWidgets);
      expect(find.text('e926.net'), findsOneWidget);
      expect(find.text('Hot'), findsOneWidget);
      expect(find.text('Followed Tags'), findsOneWidget);
      expect(find.text('Pools'), findsOneWidget);
      expect(find.text('Forums'), findsOneWidget);
      expect(find.text('Wiki'), findsNothing);
      expect(find.text('Blips'), findsNothing);

      await tester.tap(find.text('Hot'));
      await tester.pumpAndSettle();
      expect(
        adapter.requests.last.uri.queryParameters['tags'],
        'order:hot status:active',
      );
      expect(find.text('Search hot posts'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Search'));
      await tester.pumpAndSettle();
      expect(find.text('Search tags'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings_category_browsing')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, '3'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings_back_button')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('settings_category_appearance')),
      );
      await tester.pumpAndSettle();
      final darkChip = find.byKey(const ValueKey('theme_mode_dark'));
      await tester.ensureVisible(darkChip);
      await tester.tap(darkChip);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings_close_button')));
      await tester.pumpAndSettle();

      final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(app.themeMode, ThemeMode.dark);

      final updatedGrid = tester.widget<SliverJustifiedPostGrid>(
        find.byType(SliverJustifiedPostGrid),
      );
      expect(updatedGrid.crossAxisCount, 3);

      // Delete the last account from the drawer's account switcher -> returns to setup.
      await tester.tap(find.byKey(const ValueKey('drawer_menu_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('drawer_account_tile')));
      await tester.pumpAndSettle();

      final deleteIcon = find.byIcon(Icons.delete_outline).first;
      await tester.tap(deleteIcon);
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('confirm_delete_account_button')),
      );
      await tester.pumpAndSettle();

      expect(find.byType(AccountSetupScreen), findsOneWidget);
    },
  );
}
