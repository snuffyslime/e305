import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/cache/image_cache_service.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/community/pools_screen.dart';
import 'package:e305/ui/listings/listing_scaffold_widgets.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/bottom_chrome.dart';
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

class _PoolsMatrixAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;

    if (path.endsWith('.png') || path.endsWith('.jpg')) {
      return ResponseBody.fromBytes(
        _kTransparentPng,
        200,
        headers: {
          Headers.contentTypeHeader: ['image/png'],
        },
      );
    }

    Object body = const <Object>[];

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

void main() {
  testWidgets(
    'PoolsScreen & PoolDetailScreen pass 44x44 AppActionPill, SearchBar allowlist, >=44x44 remove button, and 320x568 @ 2.0x across {Light, Dark, AMOLED}',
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
      final settingsRepo = SettingsRepository(prefs);
      await settingsRepo.load();

      final dio = Dio()..httpClientAdapter = _PoolsMatrixAdapter();
      final api = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      final imageCache = ImageCacheService(
        fetcher: (_, _, _) async => _kTransparentPng,
      );

      for (final t in _themes()) {
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('pools_${t.name}'),
            theme: t.theme,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                textScaler: TextScaler.linear(2.0),
              ),
              child: PoolsScreen(
                accountRepository: accountRepo,
                settingsRepository: settingsRepo,
                apiClient: api,
                imageCacheService: imageCache,
                onSearchTagQuery: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        _assertDesignInvariants(
          tester,
          label: 'PoolsScreen ${t.name} 320x568 @ 2.0x',
        );
        _assertBottomChromeUniformity(
          tester,
          hasSearchBar: true,
          label: 'PoolsScreen ${t.name}',
        );

        await tester.tap(find.byKey(const ValueKey('pool_card_500')));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('pool_detail_500')), findsOneWidget);
        _assertDesignInvariants(
          tester,
          label: 'PoolDetailScreen ${t.name} 320x568 @ 2.0x',
        );
        _assertBottomChromeUniformity(
          tester,
          hasSearchBar: true,
          label: 'PoolDetailScreen ${t.name}',
        );
        final removeBtnSize = tester.getSize(
          find.byKey(const ValueKey('pool_remove_post_201')),
        );
        expect(removeBtnSize.width, greaterThanOrEqualTo(44.0));
        expect(removeBtnSize.height, greaterThanOrEqualTo(44.0));
      }
    },
  );

  testWidgets(
    'PoolsScreen & PoolDetailScreen with leftHandedMode=true and mirrored AppBottomUtilityRow pass 320x568 @ 2.0x and 412x915 across {Light, Dark, AMOLED}',
    (tester) async {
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
      final settingsRepo = SettingsRepository(prefs);
      await settingsRepo.load();
      await settingsRepo.setLeftHandedMode(true);

      final dio = Dio()..httpClientAdapter = _PoolsMatrixAdapter();
      final api = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      final imageCache = ImageCacheService(
        fetcher: (_, _, _) async => _kTransparentPng,
      );

      for (final t in _themes()) {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('pools_lhm_${t.name}'),
            theme: t.theme,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                textScaler: TextScaler.linear(2.0),
              ),
              child: PoolsScreen(
                accountRepository: accountRepo,
                settingsRepository: settingsRepo,
                apiClient: api,
                imageCacheService: imageCache,
                onSearchTagQuery: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        _assertDesignInvariants(
          tester,
          label: 'PoolsScreen leftHandedMode ${t.name} 320x568 @ 2.0x',
        );
        _assertBottomChromeUniformity(
          tester,
          hasSearchBar: true,
          label: 'PoolsScreen leftHandedMode ${t.name}',
        );

        await tester.tap(find.byKey(const ValueKey('pool_card_500')));
        await tester.pumpAndSettle();
        _assertDesignInvariants(
          tester,
          label: 'PoolDetailScreen leftHandedMode ${t.name} 320x568 @ 2.0x',
        );
        _assertBottomChromeUniformity(
          tester,
          hasSearchBar: true,
          label: 'PoolDetailScreen leftHandedMode ${t.name}',
        );

        // Mirrored AppBottomUtilityRow with PoolsScreen sort + create buttons at 412x915.
        tester.view.physicalSize = const Size(412, 915);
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
                        page: 1,
                        canGoPrevious: false,
                        canGoNext: true,
                        onPrevious: () {},
                        onNext: () {},
                      ),
                      trailing: AppActionPill(
                        actions: [
                          ListingSortMenuButton<String>(
                            tooltip: 'Sort pools',
                            value: 'updated_at',
                            options: const [
                              ListingSortOption(
                                value: 'updated_at',
                                label: 'Recently updated',
                              ),
                              ListingSortOption(
                                value: 'name',
                                label: 'Name A–Z',
                              ),
                            ],
                            onSelected: (_) {},
                          ),
                          ListingCreateButton(
                            label: 'New Pool',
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
              'mirrored=true places AppActionPill left of AppPagerPill (${t.name})',
        );
        _assertDesignInvariants(
          tester,
          label: 'Pools AppBottomUtilityRow mirrored ${t.name} 412x915',
        );
        _assertBottomChromeUniformity(
          tester,
          hasSearchBar: false,
          label: 'Pools AppBottomUtilityRow mirrored ${t.name} 412x915',
        );
      }
    },
  );
}
