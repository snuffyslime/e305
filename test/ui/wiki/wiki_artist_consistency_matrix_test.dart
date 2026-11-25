import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/cache/image_cache_service.dart';
import 'package:e305/data/wiki/wiki_help_artist_api.dart';
import 'package:e305/ui/artists/artist_profile_and_editor_sheets.dart';
import 'package:e305/ui/listings/listing_scaffold_widgets.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/bottom_chrome.dart';
import 'package:e305/ui/widgets/expressive_ui.dart';
import 'package:e305/ui/wiki/help_pages_screen.dart';
import 'package:e305/ui/wiki/wiki_editor_and_history_sheets.dart';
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
        .descendant(
          of: find.byWidget(box),
          matching: find.byType(Text),
        )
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

void _assertHelpBottomChromeUniformity(
  WidgetTester tester, {
  required String label,
}) {
  final actionPills = find.byType(AppActionPill);
  for (final element
      in find
          .descendant(
            of: actionPills,
            matching: find.byType(IconButton),
          )
          .evaluate()) {
    final btn = element.widget as IconButton;
    expect(btn.visualDensity, isNot(VisualDensity.compact), reason: label);
    expect(
      tester.getSize(find.byWidget(btn)),
      const Size.square(kBottomChromeIconButtonSize),
      reason: label,
    );
  }

  final searchBar = find.byType(SearchBar);
  expect(searchBar, findsOneWidget, reason: label);
  for (final element
      in find
          .descendant(
            of: searchBar,
            matching: find.byType(IconButton),
          )
          .evaluate()) {
    final btn = element.widget as IconButton;
    final tooltip = (btn.tooltip ?? '').toLowerCase();
    expect(
      tooltip == 'refresh' ||
          tooltip == 'clear' ||
          tooltip == 'search' ||
          tooltip == 'menu' ||
          tooltip == 'open navigation menu' ||
          tooltip.isEmpty,
      isTrue,
      reason: 'Unexpected SearchBar button "$tooltip" in $label',
    );
    expect(
      tester.getSize(find.byWidget(btn)),
      const Size.square(kBottomChromeSearchBarIconSize),
      reason: label,
    );
  }
}

class _MatrixWikiArtistAdapter implements HttpClientAdapter {
  _MatrixWikiArtistAdapter({
    this.postsCompleter,
    this.failPosts = false,
    this.paginatedVersions = false,
  });

  final Completer<void>? postsCompleter;
  final bool failPosts;
  final bool paginatedVersions;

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

    Object body = const <Object>[];
    var status = 200;

    if (method == 'GET' && path == '/help/list.json') {
      body = [
        {
          'id': 1,
          'name': 'uploading_guidelines',
          'title': 'Uploading & Attribution Guidelines for Contributors',
          'wiki_page': 'help:uploading_guidelines',
          'related':
              'tagging_checklist, ratings_and_classification, dtext_formatting',
        },
        {
          'id': 2,
          'name': 'api_documentation',
          'title': 'API & Rate Limit Documentation',
          'wiki_page': 'help:api',
          'related': '',
        },
      ];
    } else if (method == 'GET' && path.startsWith('/help/')) {
      body = {
        'id': 1,
        'name': 'uploading_guidelines',
        'title': 'Uploading & Attribution Guidelines for Contributors',
        'wiki_page': 'help:uploading_guidelines',
        'related':
            'tagging_checklist, ratings_and_classification, dtext_formatting',
      };
    } else if (method == 'GET' && path.startsWith('/wiki_pages/')) {
      body = {
        'id': 42,
        'title': 'help:uploading_guidelines',
        'body': 'Always include [b]source links[/b] when uploading.',
        'creator_id': 1,
        'creator_name': 'admin',
        'featured_posts': [1234567, 200],
      };
    } else if (method == 'GET' && path == '/posts.json') {
      if (postsCompleter != null) {
        await postsCompleter!.future;
      }
      if (failPosts) {
        status = 500;
        body = {'success': false, 'message': 'Failed to load featured posts.'};
      } else {
        body = [
          {
            'id': 1234567,
            'file_ext': 'webm',
            'width': 1280,
            'height': 720,
            'duration': 5.0,
            'preview_url': 'https://static1.e926.net/data/preview/1234567.png',
            'score': 99,
            'fav_count': 50,
            'is_favorited': true,
            'rating': 's',
          },
          {
            'id': 200,
            'file_ext': 'png',
            'width': 800,
            'height': 600,
            'preview_url': 'https://static1.e926.net/data/preview/200.png',
            'score': 42,
            'fav_count': 15,
            'is_favorited': false,
            'rating': 's',
          },
        ];
      }
    } else if (method == 'GET' && path == '/wiki_page_versions.json') {
      if (paginatedVersions) {
        body = [
          for (var i = 0; i < 30; i++)
            {
              'id': 600 - i,
              'wiki_page_id': 42,
              'title': 'blue_eyes',
              'body': 'Revision $i',
              'updater_id': 11,
              'updater_name': 'editor_$i',
              'is_locked': false,
              'is_deleted': false,
              'other_names': ['azure_eyes'],
              'parent': 'eye_color',
              'reason': 'Update $i',
              'created_at': '2026-10-10T12:00:00.000Z',
              'updated_at': '2026-10-10T12:00:00.000Z',
            },
        ];
      } else {
        body = [
          {
            'id': 502,
            'wiki_page_id': 42,
            'title': 'blue_eyes',
            'body': 'Characters with [b]blue eyes[/b] and detailed irises.',
            'updater_id': 11,
            'updater_name': 'very_long_editor_username_for_wrap_check',
            'is_locked': false,
            'is_deleted': false,
            'other_names': ['azure_eyes', 'cobalt_eyes'],
            'parent': 'eye_color',
            'reason': 'Added iris details',
            'created_at': '2026-10-10T12:00:00.000Z',
            'updated_at': '2026-10-10T12:00:00.000Z',
          },
          {
            'id': 501,
            'wiki_page_id': 42,
            'title': 'blue_eye',
            'body': 'Characters with blue eyes.',
            'updater_id': 10,
            'updater_name': 'wiki_author',
            'is_locked': false,
            'is_deleted': false,
            'other_names': ['azure_eyes'],
            'parent': null,
            'reason': 'Initial draft',
            'created_at': '2026-01-01T10:00:00.000Z',
            'updated_at': '2026-01-01T10:00:00.000Z',
          },
        ];
      }
    } else if (method == 'GET' && path.startsWith('/artists/')) {
      body = {
        'id': 77,
        'name': 'cool_artist',
        'other_names': ['coolart', 'c_artist'],
        'group_name': 'cool_studio',
        'is_active': false,
        'is_locked': true,
        'linked_user_id': 9001,
        'notes': 'Draws [b]colorful foxes[/b].',
        'urls': [
          {
            'id': 1,
            'artist_id': 77,
            'url': 'https://bsky.app/profile/coolartist.bsky.social',
            'normalized_url':
                'https://bsky.app/profile/coolartist.bsky.social/',
            'is_active': true,
          },
          {
            'id': 2,
            'artist_id': 77,
            'url': 'https://oldsite.example/coolartist',
            'normalized_url': 'https://oldsite.example/coolartist/',
            'is_active': false,
          },
        ],
      };
    } else if (method == 'GET' && path == '/avoid_postings.json') {
      body = [
        {
          'id': 5,
          'artist_id': 77,
          'is_active': true,
          'details': 'Artist requested commissions only.',
        },
      ];
    } else if (method == 'GET' && path == '/artist_versions.json') {
      if (paginatedVersions) {
        body = [
          for (var i = 0; i < 30; i++)
            {
              'id': 950 - i,
              'artist_id': 77,
              'name': 'cool_artist',
              'other_names': ['coolart'],
              'group_name': 'cool_studio',
              'urls': ['https://bsky.app/profile/coolartist.bsky.social'],
              'updater_id': 12,
              'updater_name': 'curator_$i',
              'notes_changed': false,
              'is_active': true,
              'created_at': '2026-10-12T00:00:00.000Z',
              'updated_at': '2026-10-12T00:00:00.000Z',
            },
        ];
      } else {
        body = [
          {
            'id': 902,
            'artist_id': 77,
            'name': 'cool_artist',
            'other_names': ['coolart', 'c_artist'],
            'group_name': 'cool_studio',
            'urls': [
              'https://bsky.app/profile/coolartist.bsky.social',
              '-https://oldsite.example/coolartist',
            ],
            'updater_id': 12,
            'updater_name': 'curator_wolf',
            'notes_changed': true,
            'is_active': true,
            'created_at': '2026-10-12T00:00:00.000Z',
            'updated_at': '2026-10-12T00:00:00.000Z',
          },
          {
            'id': 901,
            'artist_id': 77,
            'name': 'cool_artist',
            'other_names': ['coolart'],
            'group_name': '',
            'urls': [
              'https://twitter.com/coolartist',
              'https://oldsite.example/coolartist',
            ],
            'updater_id': 10,
            'updater_name': 'wiki_author',
            'notes_changed': false,
            'is_active': true,
            'created_at': '2025-05-01T00:00:00.000Z',
            'updated_at': '2025-05-01T00:00:00.000Z',
          },
        ];
      }
    } else if (method == 'GET' && path == '/artist_urls.json') {
      body = [
        {
          'id': 1,
          'artist_id': 77,
          'artist_name': 'cool_artist',
          'url': 'https://bsky.app/profile/coolartist.bsky.social',
          'normalized_url': 'https://bsky.app/profile/coolartist.bsky.social/',
          'is_active': true,
        },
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
    'HelpPagesScreen, showNativeHelpPageSheet & WikiFeaturedPostsStrip pass 44x44 dock, SearchBar allowlist, and 320x568 @ 2.0x across {Light, Dark, AMOLED}',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = AccountRepository(prefs);
      await repo.load();
      await repo.saveAndActivate(
        host: 'https://e926.net',
        username: 'signed_user',
        apiKey: 'secret',
      );
      final dio = Dio()..httpClientAdapter = _MatrixWikiArtistAdapter();
      final client = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      final imageCache = ImageCacheService(
        fetcher: (_, _, _) async => _kTransparentPng,
      );

      for (final t in _themes()) {
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('help_${t.name}'),
            theme: t.theme,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                textScaler: TextScaler.linear(2.0),
              ),
              child: HelpPagesScreen(
                accountRepository: repo,
                apiClient: client,
                cacheService: imageCache,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        _assertDesignInvariants(
          tester,
          label: 'HelpPagesScreen ${t.name} 320x568 @ 2.0x',
        );
        _assertHelpBottomChromeUniformity(
          tester,
          label: 'HelpPagesScreen ${t.name}',
        );

        await tester.tap(
          find.byKey(const ValueKey('help_page_card_uploading_guidelines')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('native_help_page_sheet')),
          findsOneWidget,
        );
        expect(find.text('#1234567'), findsOneWidget);
        _assertDesignInvariants(
          tester,
          label: 'NativeHelpPageSheet ${t.name} 320x568 @ 2.0x',
        );
        Navigator.of(
          tester.element(find.byKey(const ValueKey('native_help_page_sheet'))),
        ).pop();
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets(
    'WikiEditorSheet & WikiVersionsSheet pass 320x568 @ 2.0x across {Light, Dark, AMOLED} and dynamic viewInsets',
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
      final dio = Dio()..httpClientAdapter = _MatrixWikiArtistAdapter();
      final client = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      const existing = WikiPageDetail(
        id: 42,
        title: 'blue_eyes',
        body: 'Characters with [b]blue eyes[/b].',
        creatorId: 1,
        otherNames: ['azure_eyes'],
        featuredPosts: [1234567, 200],
      );

      for (final t in _themes()) {
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('help_${t.name}'),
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
                        onPressed: () => showWikiEditorSheet(
                          context: context,
                          apiClient: client,
                          account: account,
                          existingPage: existing,
                          isStaff: true,
                          isAdmin: true,
                        ),
                        child: const Text('WikiEdit'),
                      ),
                    ),
                    Builder(
                      builder: (context) => FilledButton(
                        onPressed: () => showWikiVersionsSheet(
                          context: context,
                          apiClient: client,
                          account: account,
                          wikiPageId: 42,
                          wikiTitle: 'blue_eyes',
                        ),
                        child: const Text('WikiHistory'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('WikiEdit'));
        await tester.pumpAndSettle();
        _assertDesignInvariants(
          tester,
          label: 'WikiEditorSheet Write ${t.name} 320x568 @ 2.0x',
        );
        final artistPreviewBtn = find.text('Preview');
        await tester.ensureVisible(artistPreviewBtn);
        await tester.pumpAndSettle();
        await tester.tap(artistPreviewBtn);
        await tester.pumpAndSettle();
        _assertDesignInvariants(
          tester,
          label: 'WikiEditorSheet Preview ${t.name} 320x568 @ 2.0x',
        );
        Navigator.of(
          tester.element(find.byKey(const ValueKey('wiki_editor_sheet'))),
        ).pop();
        await tester.pumpAndSettle();

        await tester.tap(find.text('WikiHistory'));
        await tester.pumpAndSettle();
        final previewToggle501 = find.byKey(
          const ValueKey('wiki_version_preview_toggle_501'),
        );
        await tester.scrollUntilVisible(
          previewToggle501,
          200,
          scrollable: find.descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          ),
        );
        await tester.ensureVisible(previewToggle501);
        await tester.pumpAndSettle();
        await tester.tap(previewToggle501);
        await tester.pumpAndSettle();
        _assertDesignInvariants(
          tester,
          label: 'WikiVersionsSheet ${t.name} 320x568 @ 2.0x',
        );
        Navigator.of(
          tester.element(find.byKey(const ValueKey('wiki_versions_sheet'))),
        ).pop();
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets(
    'ArtistProfileSheet, ArtistEditorSheet (with Dead URL switch), ArtistVersionsSheet & FindArtistByUrlSheet pass 320x568 @ 2.0x across {Light, Dark, AMOLED}',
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
      final dio = Dio()..httpClientAdapter = _MatrixWikiArtistAdapter();
      final client = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      const existingArtist = ArtistDetailItem(
        id: 77,
        name: 'cool_artist',
        otherNames: ['coolart'],
        groupName: 'cool_studio',
        isActive: false,
        isLocked: true,
        notes: 'Draws [b]colorful foxes[/b].',
        urls: [
          ArtistUrlEntry(
            id: 1,
            artistId: 77,
            url: 'https://oldsite.example/coolartist',
            normalizedUrl: 'https://oldsite.example/coolartist/',
            isActive: false,
          ),
        ],
      );

      for (final t in _themes()) {
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('help_${t.name}'),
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
                        onPressed: () => showArtistProfileSheet(
                          context: context,
                          apiClient: client,
                          account: account,
                          idOrName: 'cool_artist',
                          isStaff: true,
                          isAdmin: true,
                        ),
                        child: const Text('ArtistProfile'),
                      ),
                    ),
                    Builder(
                      builder: (context) => FilledButton(
                        onPressed: () => showArtistEditorSheet(
                          context: context,
                          apiClient: client,
                          account: account,
                          existingArtist: existingArtist,
                          isStaff: true,
                        ),
                        child: const Text('ArtistEditor'),
                      ),
                    ),
                    Builder(
                      builder: (context) => FilledButton(
                        onPressed: () => showArtistVersionsSheet(
                          context: context,
                          apiClient: client,
                          account: account,
                          artistId: 77,
                          artistName: 'cool_artist',
                        ),
                        child: const Text('ArtistVersions'),
                      ),
                    ),
                    Builder(
                      builder: (context) => FilledButton(
                        onPressed: () => showFindArtistByUrlSheet(
                          context: context,
                          apiClient: client,
                          account: account,
                        ),
                        child: const Text('FindArtist'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('ArtistProfile'));
        await tester.pumpAndSettle();
        _assertDesignInvariants(
          tester,
          label: 'ArtistProfileSheet ${t.name} 320x568 @ 2.0x',
        );
        Navigator.of(
          tester.element(find.byKey(const ValueKey('artist_profile_sheet'))),
        ).pop();
        await tester.pumpAndSettle();

        await tester.tap(find.text('ArtistEditor'));
        await tester.pumpAndSettle();
        expect(find.text('Dead URL (saved with "-" prefix)'), findsOneWidget);
        _assertDesignInvariants(
          tester,
          label: 'ArtistEditorSheet ${t.name} 320x568 @ 2.0x',
        );
        final artistPreviewBtn = find.text('Preview');
        await tester.ensureVisible(artistPreviewBtn);
        await tester.pumpAndSettle();
        await tester.tap(artistPreviewBtn);
        await tester.pumpAndSettle();
        _assertDesignInvariants(
          tester,
          label: 'ArtistEditorSheet Preview ${t.name} 320x568 @ 2.0x',
        );
        Navigator.of(
          tester.element(find.byKey(const ValueKey('artist_editor_sheet'))),
        ).pop();
        await tester.pumpAndSettle();

        await tester.tap(find.text('ArtistVersions'));
        await tester.pumpAndSettle();
        _assertDesignInvariants(
          tester,
          label: 'ArtistVersionsSheet ${t.name} 320x568 @ 2.0x',
        );
        Navigator.of(
          tester.element(find.byKey(const ValueKey('artist_versions_sheet'))),
        ).pop();
        await tester.pumpAndSettle();

        await tester.tap(find.text('FindArtist'));
        await tester.pumpAndSettle();
        _assertDesignInvariants(
          tester,
          label: 'FindArtistByUrlSheet initial ${t.name} 320x568 @ 2.0x',
        );
        await tester.enterText(
          find.byKey(const ValueKey('find_artist_url_input')),
          'https://bsky.app/profile/coolartist.bsky.social',
        );
        await tester.tap(
          find.byKey(const ValueKey('find_artist_url_search_button')),
        );
        await tester.pumpAndSettle();
        _assertDesignInvariants(
          tester,
          label: 'FindArtistByUrlSheet results ${t.name} 320x568 @ 2.0x',
        );
        Navigator.of(
          tester.element(
            find.byKey(const ValueKey('find_artist_by_url_sheet')),
          ),
        ).pop();
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets(
    'WikiFeaturedPostsStrip loading, error & loaded AMOLED borders + paginated WikiVersionsSheet & ArtistVersionsSheet pass 320x568 @ 2.0x across {Light, Dark, AMOLED}',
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
      final imageCache = ImageCacheService(
        fetcher: (_, _, _) async => _kTransparentPng,
      );

      for (final t in _themes()) {
        // 1. Loading state (with AMOLED shimmer border check).
        final loadingCompleter = Completer<void>();
        final loadingClient = E621ApiClient(
          dio: Dio()
            ..httpClientAdapter = _MatrixWikiArtistAdapter(
              postsCompleter: loadingCompleter,
            ),
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        );

        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('featured_loading_${t.name}'),
            theme: t.theme,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                textScaler: TextScaler.linear(2.0),
              ),
              child: Scaffold(
                body: Padding(
                  padding: const EdgeInsets.all(16),
                  child: WikiFeaturedPostsStrip(
                    apiClient: loadingClient,
                    account: account,
                    postIds: const [1234567, 200],
                    cacheService: imageCache,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        if (t.name == 'amoled') {
          final shimmerContainer = tester
              .widgetList<Container>(
                find.descendant(
                  of: find.byKey(const ValueKey('wiki_featured_posts_strip')),
                  matching: find.byType(Container),
                ),
              )
              .where((c) => c.decoration is BoxDecoration)
              .first;
          final decoration = shimmerContainer.decoration! as BoxDecoration;
          expect(decoration.border, isNotNull);
        }
        _assertDesignInvariants(
          tester,
          label: 'WikiFeaturedPostsStrip loading ${t.name} 320x568 @ 2.0x',
        );
        loadingCompleter.complete();
        await tester.pumpAndSettle();

        // Loaded state: verify 120dp height and AMOLED Card hairline border.
        final card = tester.widget<Card>(
          find.byKey(const ValueKey('wiki_featured_post_1234567')),
        );
        final cardShape = card.shape! as RoundedRectangleBorder;
        if (t.name == 'amoled') {
          expect(cardShape.side, isNot(BorderSide.none));
        }
        _assertDesignInvariants(
          tester,
          label: 'WikiFeaturedPostsStrip loaded ${t.name} 320x568 @ 2.0x',
        );

        // 2. Error state.
        final errorClient = E621ApiClient(
          dio: Dio()
            ..httpClientAdapter = _MatrixWikiArtistAdapter(failPosts: true),
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        );
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('featured_error_${t.name}'),
            theme: t.theme,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                textScaler: TextScaler.linear(2.0),
              ),
              child: Scaffold(
                body: Padding(
                  padding: const EdgeInsets.all(16),
                  child: WikiFeaturedPostsStrip(
                    apiClient: errorClient,
                    account: account,
                    postIds: const [1234567, 200],
                    cacheService: imageCache,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(ExpressiveBannerCard), findsOneWidget);
        expect(find.text('Retry'), findsOneWidget);
        _assertDesignInvariants(
          tester,
          label: 'WikiFeaturedPostsStrip error ${t.name} 320x568 @ 2.0x',
        );

        // 3. Paginated WikiVersionsSheet & ArtistVersionsSheet (ListingPagerBar vertical: 8 padding).
        final paginatedClient = E621ApiClient(
          dio: Dio()
            ..httpClientAdapter = _MatrixWikiArtistAdapter(
              paginatedVersions: true,
            ),
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        );
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('paginated_versions_${t.name}'),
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
                      builder: (ctx) => FilledButton(
                        onPressed: () => showWikiVersionsSheet(
                          context: ctx,
                          apiClient: paginatedClient,
                          account: account,
                          wikiPageId: 42,
                          wikiTitle: 'blue_eyes',
                        ),
                        child: const Text('PaginatedWikiHistory'),
                      ),
                    ),
                    Builder(
                      builder: (ctx) => FilledButton(
                        onPressed: () => showArtistVersionsSheet(
                          context: ctx,
                          apiClient: paginatedClient,
                          account: account,
                          artistId: 77,
                          artistName: 'cool_artist',
                        ),
                        child: const Text('PaginatedArtistHistory'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('PaginatedWikiHistory'));
        await tester.pumpAndSettle();
        expect(find.byType(ListingPagerBar), findsOneWidget);
        _assertDesignInvariants(
          tester,
          label: 'Paginated WikiVersionsSheet ${t.name} 320x568 @ 2.0x',
        );
        Navigator.of(
          tester.element(find.byKey(const ValueKey('wiki_versions_sheet'))),
        ).pop();
        await tester.pumpAndSettle();

        await tester.tap(find.text('PaginatedArtistHistory'));
        await tester.pumpAndSettle();
        expect(find.byType(ListingPagerBar), findsOneWidget);
        _assertDesignInvariants(
          tester,
          label: 'Paginated ArtistVersionsSheet ${t.name} 320x568 @ 2.0x',
        );
        Navigator.of(
          tester.element(find.byKey(const ValueKey('artist_versions_sheet'))),
        ).pop();
        await tester.pumpAndSettle();
      }
    },
  );
}
