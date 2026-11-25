import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/cache/image_cache_service.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/wiki/wiki_help_artist_api.dart';
import 'package:e305/ui/artists/artist_profile_and_editor_sheets.dart';
import 'package:e305/ui/listings/listing_scaffold_widgets.dart';
import 'package:e305/ui/wiki/help_pages_screen.dart';
import 'package:e305/ui/wiki/wiki_editor_and_history_sheets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Valid 1x1 transparent PNG so [CachedPostImage] decodes cleanly offline.
final Uint8List _kTransparentPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

class _CapturedRequest {
  const _CapturedRequest({
    required this.method,
    required this.uri,
    required this.body,
  });

  final String method;
  final Uri uri;
  final String body;
}

class _MockWikiHelpArtistAdapter implements HttpClientAdapter {
  final List<_CapturedRequest> requests = [];

  bool fallbackUrlSearchOnly = false;

  Map<String, dynamic> wikiPage = {
    'id': 42,
    'title': 'blue_eyes',
    'body': 'Characters with [b]blue eyes[/b].',
    'creator_id': 10,
    'creator_name': 'wiki_author',
    'updater_id': 11,
    'is_locked': false,
    'is_deleted': false,
    'other_names': ['azure_eyes', 'cobalt_eyes'],
    'parent': 'eye_color',
    'category_id': 0,
    'featured_posts': [200, 100],
    'created_at': '2026-01-01T10:00:00.000Z',
    'updated_at': '2026-10-10T12:00:00.000Z',
  };

  final List<Map<String, dynamic>> wikiVersions = [
    {
      'id': 502,
      'wiki_page_id': 42,
      'title': 'blue_eyes',
      'body': 'Characters with [b]blue eyes[/b] and detailed irises.',
      'updater_id': 11,
      'updater_name': 'editor_fox',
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

  final List<Map<String, dynamic>> helpPages = [
    {
      'id': 1,
      'name': 'uploading_guidelines',
      'title': 'Uploading Guidelines',
      'wiki_page': 'help:uploading_guidelines',
      'related': 'tagging_checklist, ratings',
      'created_at': '2026-01-01T00:00:00.000Z',
      'updated_at': '2026-09-01T00:00:00.000Z',
    },
    {
      'id': 2,
      'name': 'tagging_checklist',
      'title': 'Tagging Checklist',
      'wiki_page': 'help:tagging_checklist',
      'related': 'uploading_guidelines',
      'created_at': '2026-01-01T00:00:00.000Z',
      'updated_at': '2026-09-02T00:00:00.000Z',
    },
    {
      'id': 3,
      'name': 'api',
      'title': 'API Documentation',
      'wiki_page': 'help:api',
      'related': '',
      'created_at': '2026-01-01T00:00:00.000Z',
      'updated_at': '2026-09-03T00:00:00.000Z',
    },
  ];

  Map<String, dynamic> artist = {
    'id': 77,
    'name': 'cool_artist',
    'other_names': ['coolart', 'c_artist'],
    'group_name': 'cool_studio',
    'is_active': true,
    'is_locked': false,
    'linked_user_id': 9001,
    'notes': 'Draws [b]colorful foxes[/b].',
    'urls': [
      {
        'id': 1,
        'artist_id': 77,
        'url': 'https://bsky.app/profile/coolartist.bsky.social',
        'normalized_url': 'https://bsky.app/profile/coolartist.bsky.social/',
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
    'created_at': '2025-05-01T00:00:00.000Z',
    'updated_at': '2026-10-12T00:00:00.000Z',
  };

  final List<Map<String, dynamic>> artistVersions = [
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

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = options.uri;
    final method = options.method.toUpperCase();
    var bodyStr = '';
    if (requestStream != null) {
      final chunks = await requestStream.toList();
      final bytes = chunks.expand((c) => c).toList();
      bodyStr = utf8.decode(bytes, allowMalformed: true);
    } else if (options.data != null) {
      bodyStr = '${options.data}';
    }
    requests.add(_CapturedRequest(method: method, uri: uri, body: bodyStr));

    // Serve 1x1 PNG for image URLs
    if (uri.path.endsWith('.png') || uri.path.endsWith('.jpg')) {
      return ResponseBody.fromBytes(
        _kTransparentPng,
        200,
        headers: {
          Headers.contentTypeHeader: ['image/png'],
        },
      );
    }

    // Featured posts batch
    if (method == 'GET' && uri.path == '/posts.json') {
      return _jsonResponse([
        {
          'id': 100,
          'file_ext': 'png',
          'width': 800,
          'height': 600,
          'preview_url': 'https://static1.e926.net/data/preview/100.png',
          'score': 42,
          'fav_count': 15,
          'is_favorited': false,
          'rating': 's',
        },
        {
          'id': 200,
          'file_ext': 'webm',
          'width': 1280,
          'height': 720,
          'duration': 5.0,
          'preview_url': 'https://static1.e926.net/data/preview/200.png',
          'score': 99,
          'fav_count': 50,
          'is_favorited': true,
          'rating': 's',
        },
      ]);
    }

    // Wiki endpoints
    if (method == 'GET' && uri.path == '/wiki_page_versions.json') {
      return _jsonResponse(wikiVersions);
    }
    if (method == 'POST' && uri.path == '/wiki_pages.json') {
      return _jsonResponse({
        ...wikiPage,
        'id': 99,
        'title': 'new_tag',
        'body': 'Brand new wiki content.',
      }, status: 201);
    }
    if (method == 'PATCH' && uri.path == '/wiki_pages/42.json') {
      return ResponseBody.fromString('', 204);
    }
    if (method == 'DELETE' && uri.path == '/wiki_pages/42.json') {
      return ResponseBody.fromString('', 204);
    }
    if (method == 'PUT' && uri.path == '/wiki_pages/42/revert.json') {
      return ResponseBody.fromString('', 204);
    }
    if (method == 'GET' && uri.path.startsWith('/wiki_pages/')) {
      final slug = Uri.decodeComponent(
        uri.path.replaceFirst('/wiki_pages/', '').replaceFirst('.json', ''),
      );
      if (slug == 'help:uploading_guidelines') {
        return _jsonResponse({
          'id': 1001,
          'title': 'help:uploading_guidelines',
          'body': 'Always include [b]source links[/b] when uploading.',
          'creator_id': 1,
          'creator_name': 'admin',
          'featured_posts': const [],
        });
      }
      if (slug == 'help:tagging_checklist') {
        return _jsonResponse({
          'id': 1002,
          'title': 'help:tagging_checklist',
          'body': 'Tag the artist, species, and rating accurately.',
          'creator_id': 1,
          'creator_name': 'admin',
          'featured_posts': const [],
        });
      }
      return _jsonResponse(wikiPage);
    }

    // Help endpoints
    if (method == 'GET' && uri.path == '/help/list.json') {
      return _jsonResponse(helpPages);
    }
    if (method == 'POST' && uri.path == '/help.json') {
      return _jsonResponse(helpPages.first, status: 201);
    }
    if (method == 'PATCH' && uri.path.startsWith('/help/')) {
      return ResponseBody.fromString('', 204);
    }
    if (method == 'DELETE' && uri.path.startsWith('/help/')) {
      return ResponseBody.fromString('', 204);
    }
    if (method == 'GET' && uri.path.startsWith('/help/')) {
      final slug = Uri.decodeComponent(
        uri.path.replaceFirst('/help/', '').replaceFirst('.json', ''),
      );
      final match = helpPages.firstWhere(
        (h) => h['name'] == slug || '${h['id']}' == slug,
        orElse: () => helpPages.first,
      );
      return _jsonResponse(match);
    }

    // DNP check
    if (method == 'GET' && uri.path == '/avoid_postings.json') {
      final name = uri.queryParameters['search[artist_name]'];
      if (name == 'cool_artist') {
        return _jsonResponse([
          {
            'id': 5,
            'artist_id': 77,
            'is_active': true,
            'details': 'Artist requested commissions only.',
          },
        ]);
      }
      return _jsonResponse(const []);
    }

    // Artist URLs lookup
    if (method == 'GET' && uri.path == '/artist_urls.json') {
      final normalized = uri.queryParameters['search[normalized_url_matches]'];
      final raw = uri.queryParameters['search[url_matches]'];
      if (fallbackUrlSearchOnly && normalized != null && raw == null) {
        return _jsonResponse(const []);
      }
      return _jsonResponse([
        {
          'id': 1,
          'artist_id': 77,
          'url': 'https://bsky.app/profile/coolartist.bsky.social',
          'normalized_url': 'https://bsky.app/profile/coolartist.bsky.social/',
          'is_active': true,
        },
      ]);
    }

    // Artist versions
    if (method == 'GET' && uri.path == '/artist_versions.json') {
      return _jsonResponse(artistVersions);
    }

    // Artists batch & CRUD
    if (method == 'GET' && uri.path == '/artists.json') {
      return _jsonResponse([artist]);
    }
    if (method == 'POST' && uri.path == '/artists.json') {
      return _jsonResponse({...artist, 'id': 88, 'name': 'brand_new_artist'}, status: 201);
    }
    if (method == 'PUT' && uri.path == '/artists/77/revert.json') {
      return ResponseBody.fromString('', 204);
    }
    if (method == 'PATCH' && uri.path == '/artists/77.json') {
      return ResponseBody.fromString('', 204);
    }
    if (method == 'DELETE' && uri.path == '/artists/77.json') {
      return ResponseBody.fromString('', 204);
    }
    if (method == 'GET' && uri.path.startsWith('/artists/')) {
      return _jsonResponse(artist);
    }

    return _jsonResponse({'message': 'Not found'}, status: 404);
  }

  ResponseBody _jsonResponse(Object data, {int status = 200}) {
    return ResponseBody.fromString(
      jsonEncode(data),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

SiteAccount _signedInAccount() => SiteAccount(
  id: 'acc_1',
  host: 'https://e926.net',
  username: 'tester',
  apiKey: 'secret_key',
);

E621ApiClient _makeClient(_MockWikiHelpArtistAdapter adapter) {
  final dio = Dio()..httpClientAdapter = adapter;
  return E621ApiClient(
    dio: dio,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
  );
}

ImageCacheService _makeImageCache() {
  return ImageCacheService(
    fetcher: (url, headers, onProgress) async => _kTransparentPng,
  );
}

Future<AccountRepository> _makeAccountRepo() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final repo = AccountRepository(prefs);
  await repo.load();
  await repo.saveAndActivate(
    host: 'https://e926.net',
    username: 'tester',
    apiKey: 'secret_key',
  );
  return repo;
}

void main() {
  group('WikiHelpArtistApi & Models', () {
    test('parses Wiki, Help, and Artist models and calls endpoints', () async {
      final adapter = _MockWikiHelpArtistAdapter();
      final client = _makeClient(adapter);
      final api = WikiHelpArtistApi(client);
      final account = _signedInAccount();

      // Wiki fetch, create, update, versions, revert, delete
      final wiki = await api.fetchWikiPage(
        account: account,
        idOrTitle: 'blue eyes',
      );
      expect(wiki.id, 42);
      expect(wiki.featuredPosts, [200, 100]);
      expect(wiki.otherNames, ['azure_eyes', 'cobalt_eyes']);
      expect(wiki.parent, 'eye_color');

      final createdWiki = await api.createWikiPage(
        account: account,
        title: 'new tag',
        body: 'Brand new wiki content.',
        parent: 'parent_tag',
        otherNames: ['alias_one', 'alias_two'],
        featuredPosts: [100, 200],
        editReason: 'Initial creation',
      );
      expect(createdWiki.id, 99);
      final postWikiReq = adapter.requests.last;
      expect(postWikiReq.method, 'POST');
      expect(postWikiReq.uri.path, '/wiki_pages.json');
      expect(postWikiReq.body, contains('wiki_page%5Btitle%5D=new_tag'));
      expect(
        postWikiReq.body,
        contains('wiki_page%5Bfeatured_posts_string%5D=100+200'),
      );

      await api.updateWikiPage(
        account: account,
        id: 42,
        body: 'Updated body',
        isLocked: true,
        isDeleted: false,
      );
      expect(adapter.requests.last.method, 'PATCH');
      expect(adapter.requests.last.uri.path, '/wiki_pages/42.json');

      final wikiVersions = await api.fetchWikiVersions(
        account: account,
        wikiPageId: 42,
      );
      expect(wikiVersions, hasLength(2));
      expect(wikiVersions.first.reason, 'Added iris details');

      await api.revertWikiPage(account: account, id: 42, versionId: 501);
      expect(adapter.requests.last.method, 'PUT');
      expect(adapter.requests.last.uri.path, '/wiki_pages/42/revert.json');
      expect(adapter.requests.last.uri.queryParameters['version_id'], '501');

      await api.deleteWikiPage(account: account, id: 42);
      expect(adapter.requests.last.method, 'DELETE');
      expect(adapter.requests.last.uri.path, '/wiki_pages/42.json');

      // Help pages fetch & Admin CRUD
      final helps = await api.fetchHelpPages(account: account);
      expect(helps, hasLength(3));
      expect(helps.first.relatedSlugs, ['tagging_checklist', 'ratings']);

      final singleHelp = await api.fetchHelpPage(
        account: account,
        idOrName: 'uploading_guidelines',
      );
      expect(singleHelp.wikiPage, 'help:uploading_guidelines');

      await api.createHelpPage(
        account: account,
        name: 'custom_guide',
        wikiPage: 'help:custom_guide',
        title: 'Custom Guide',
      );
      expect(adapter.requests.last.method, 'POST');
      expect(adapter.requests.last.uri.path, '/help.json');

      await api.updateHelpPage(account: account, id: 1, title: 'Updated');
      expect(adapter.requests.last.method, 'PATCH');
      expect(adapter.requests.last.uri.path, '/help/1.json');

      await api.deleteHelpPage(account: account, id: 1);
      expect(adapter.requests.last.method, 'DELETE');
      expect(adapter.requests.last.uri.path, '/help/1.json');

      // Artists CRUD, URLs, Versions, Revert
      final artist = await api.fetchArtist(
        account: account,
        idOrName: 'cool_artist',
      );
      expect(artist.id, 77);
      expect(artist.linkedUserId, 9001);
      expect(artist.activeUrls, hasLength(1));
      expect(artist.deadUrls, hasLength(1));
      expect(artist.domains, contains('bsky.app'));

      final createdArtist = await api.createArtist(
        account: account,
        name: 'brand new artist',
        otherNames: List.generate(30, (i) => 'alias_$i'),
        urls: ['https://bsky.app/profile/new', '-https://dead.example/old'],
        notes: 'Notes here',
        groupName: 'studio_x',
      );
      expect(createdArtist.id, 88);
      // Verify 25-entry cap on other_names_string
      expect(adapter.requests.last.body, isNot(contains('alias_25')));
      expect(adapter.requests.last.body, contains('alias_24'));

      final urls = await api.searchArtistUrls(
        account: account,
        normalizedUrlMatches: 'https://bsky.app/profile/coolartist.bsky.social',
      );
      expect(urls, hasLength(1));
      expect(urls.first.artistId, 77);

      final artistVersions = await api.fetchArtistVersions(
        account: account,
        artistId: 77,
      );
      expect(artistVersions, hasLength(2));
      expect(artistVersions.first.notesChanged, isTrue);

      await api.revertArtist(account: account, idOrName: 77, versionId: 901);
      expect(adapter.requests.last.method, 'PUT');
      expect(adapter.requests.last.uri.path, '/artists/77/revert.json');
      expect(adapter.requests.last.uri.queryParameters['version_id'], '901');

      await api.deleteArtist(account: account, idOrName: 77);
      expect(adapter.requests.last.method, 'DELETE');
      expect(adapter.requests.last.uri.path, '/artists/77.json');
    });
  });

  group('WikiFeaturedPostsStrip & Wiki Editor/History Sheets', () {
    testWidgets(
      'WikiFeaturedPostsStrip loads ordered thumbnails and triggers tap callback',
      (tester) async {
        final adapter = _MockWikiHelpArtistAdapter();
        final client = _makeClient(adapter);
        final cache = _makeImageCache();
        PostSummary? opened;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: WikiFeaturedPostsStrip(
                apiClient: client,
                account: _signedInAccount(),
                postIds: const [200, 100],
                cacheService: cache,
                onOpenPost: (post) => opened = post,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Featured posts (2)'), findsOneWidget);
        expect(find.text('#200'), findsOneWidget);
        expect(find.text('#100'), findsOneWidget);

        // Verify original order [200, 100] was preserved
        final pos200 = tester.getTopLeft(
          find.byKey(const ValueKey('wiki_featured_post_200')),
        );
        final pos100 = tester.getTopLeft(
          find.byKey(const ValueKey('wiki_featured_post_100')),
        );
        expect(pos200.dx, lessThan(pos100.dx));

        await tester.tap(find.byKey(const ValueKey('wiki_featured_post_200')));
        await tester.pump();
        expect(opened?.id, 200);
      },
    );

    testWidgets(
      'showWikiEditorSheet edits wiki page including Staff controls',
      (tester) async {
        final adapter = _MockWikiHelpArtistAdapter();
        final client = _makeClient(adapter);
        final existing = WikiPageDetail.fromJson(adapter.wikiPage);
        WikiEditorResult? result;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => FilledButton(
                  onPressed: () async {
                    result = await showWikiEditorSheet(
                      context: context,
                      apiClient: client,
                      account: _signedInAccount(),
                      existingPage: existing,
                      isStaff: true,
                      isAdmin: true,
                    );
                  },
                  child: const Text('Open Editor'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Editor'));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('wiki_editor_sheet')), findsOneWidget);
        await tester.enterText(
          find.byKey(const ValueKey('wiki_editor_reason_field')),
          'Clarified featured examples',
        );
        await tester.enterText(
          find.byKey(const ValueKey('wiki_editor_featured_posts_field')),
          '100 200 300',
        );

        // Expand Staff controls and toggle locked
        await tester.ensureVisible(
          find.byKey(const ValueKey('wiki_editor_staff_controls')),
        );
        await tester.tap(find.text('Staff controls'));
        await tester.pumpAndSettle();

        final lockedSwitch = find.byKey(
          const ValueKey('wiki_editor_locked_switch'),
        );
        await tester.ensureVisible(lockedSwitch);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('wiki_editor_admin_delete_button')),
          findsOneWidget,
        );
        await tester.tap(lockedSwitch);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('wiki_editor_save_button')));
        await tester.pumpAndSettle();

        expect(result?.saved, isTrue);
        expect(result?.page?.isLocked, isTrue);
        expect(result?.page?.featuredPosts, [100, 200, 300]);
        final patch = adapter.requests.last;
        expect(patch.method, 'PATCH');
        expect(patch.uri.path, '/wiki_pages/42.json');
        expect(patch.body, contains('wiki_page%5Bis_locked%5D=true'));
        expect(
          patch.body,
          contains('wiki_page%5Bfeatured_posts_string%5D=100+200+300'),
        );
      },
    );

    testWidgets(
      'showWikiVersionsSheet displays change badges, inline preview, and reverts',
      (tester) async {
        final adapter = _MockWikiHelpArtistAdapter();
        final client = _makeClient(adapter);
        bool? reverted;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => FilledButton(
                  onPressed: () async {
                    reverted = await showWikiVersionsSheet(
                      context: context,
                      apiClient: client,
                      account: _signedInAccount(),
                      wikiPageId: 42,
                      wikiTitle: 'blue_eyes',
                    );
                  },
                  child: const Text('Open History'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open History'));
        await tester.pumpAndSettle();

        expect(find.text('Title: blue_eye → blue_eyes'), findsOneWidget);
        expect(find.text('Parent: none → eye_color'), findsOneWidget);
        expect(find.textContaining('Body +'), findsOneWidget);

        // Toggle inline preview on older revision
        await tester.tap(
          find.byKey(const ValueKey('wiki_version_preview_toggle_501')),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Characters with blue eyes.'), findsOneWidget);

        // Revert to version #501
        await tester.tap(
          find.byKey(const ValueKey('wiki_version_revert_501')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Revert wiki page?'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('wiki_revert_confirm_button')),
        );
        await tester.pumpAndSettle();

        expect(reverted, isTrue);
        expect(adapter.requests.last.method, 'PUT');
        expect(adapter.requests.last.uri.path, '/wiki_pages/42/revert.json');
        expect(adapter.requests.last.uri.queryParameters['version_id'], '501');
      },
    );
  });

  group('HelpPagesScreen & showNativeHelpPageSheet', () {
    testWidgets(
      'HelpPagesScreen categorizes, filters, opens native sheet, and navigates related guides',
      (tester) async {
        final adapter = _MockWikiHelpArtistAdapter();
        final client = _makeClient(adapter);
        final repo = await _makeAccountRepo();

        await tester.pumpWidget(
          MaterialApp(
            home: HelpPagesScreen(
              accountRepository: repo,
              apiClient: client,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Uploading Guidelines'), findsOneWidget);
        expect(find.text('Tagging Checklist'), findsOneWidget);
        expect(find.text('API Documentation'), findsOneWidget);
        expect(find.byType(ListingBottomSearchDock), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.byType(IconButton),
          ),
          findsNothing,
        );

        // Filter search
        await tester.enterText(
          find.byKey(const ValueKey('help_pages_search_field')),
          'upload',
        );
        await tester.pumpAndSettle();
        expect(find.text('Uploading Guidelines'), findsOneWidget);
        expect(find.text('API Documentation'), findsNothing);

        // Open native help page sheet
        await tester.tap(
          find.byKey(const ValueKey('help_page_card_uploading_guidelines')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('native_help_page_sheet')),
          findsOneWidget,
        );
        expect(find.textContaining('source links', findRichText: true), findsOneWidget);
        expect(find.text('Related guides'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('help_related_chip_tagging_checklist')),
          findsOneWidget,
        );

        // Tap related guide chip and verify in-place navigation + back button
        await tester.tap(
          find.byKey(const ValueKey('help_related_chip_tagging_checklist')),
        );
        await tester.pumpAndSettle();

        expect(
          find.textContaining('Tag the artist, species', findRichText: true),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('help_sheet_back_button')),
          findsOneWidget,
        );
      },
    );
  });

  group('Artist Profile, Editor, Versions & Find Artist by URL', () {
    testWidgets(
      'showArtistProfileSheet displays DNP banner, linked user, active/dead URLs, notes, and actions',
      (tester) async {
        final adapter = _MockWikiHelpArtistAdapter();
        final client = _makeClient(adapter);
        String? searchedQuery;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => FilledButton(
                  onPressed: () => showArtistProfileSheet(
                    context: context,
                    apiClient: client,
                    account: _signedInAccount(),
                    idOrName: 'cool_artist',
                    isAdmin: true,
                    onSearchPosts: (q) => searchedQuery = q,
                  ),
                  child: const Text('Open Artist'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Artist'));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('artist_dnp_banner')), findsOneWidget);
        expect(
          find.textContaining('Artist requested commissions only.'),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('artist_linked_user_badge')),
          findsOneWidget,
        );
        expect(find.text('Linked user #9001'), findsOneWidget);
        final profileScrollable = find.descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        );
        await tester.scrollUntilVisible(
          find.text('Dead / inactive link'),
          200,
          scrollable: profileScrollable,
        );
        expect(find.text('Dead / inactive link'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.textContaining('colorful foxes', findRichText: true),
          200,
          scrollable: profileScrollable,
        );
        expect(
          find.textContaining('colorful foxes', findRichText: true),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('artist_admin_delete_button')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const ValueKey('artist_search_posts_button')),
        );
        await tester.pumpAndSettle();
        expect(searchedQuery, 'cool_artist');
      },
    );

    testWidgets(
      'showArtistEditorSheet toggles dead URL switch and respects 25-entry other names cap',
      (tester) async {
        final adapter = _MockWikiHelpArtistAdapter();
        final client = _makeClient(adapter);
        final existing = ArtistDetailItem.fromJson({
          ...adapter.artist,
          'other_names': List.generate(24, (i) => 'alias_$i'),
        });
        ArtistEditorResult? result;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => FilledButton(
                  onPressed: () async {
                    result = await showArtistEditorSheet(
                      context: context,
                      apiClient: client,
                      account: _signedInAccount(),
                      existingArtist: existing,
                      isStaff: true,
                    );
                  },
                  child: const Text('Edit Artist'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Edit Artist'));
        await tester.pumpAndSettle();

        // Add 2 aliases when 24 already exist -> capped at 25
        await tester.enterText(
          find.byKey(const ValueKey('artist_editor_other_name_input')),
          'extra_one, extra_two',
        );
        await tester.tap(
          find.byKey(const ValueKey('artist_editor_add_alias_button')),
        );
        await tester.pumpAndSettle();
        expect(find.text('25 / 25'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('artist_editor_alias_chip_extra_one')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('artist_editor_alias_chip_extra_two')),
          findsNothing,
        );

        // Toggle first URL from active to dead (-)
        final switchFinder = find.byKey(
          const ValueKey('artist_editor_url_active_switch_0'),
        );
        await tester.ensureVisible(switchFinder);
        await tester.tap(switchFinder);
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('artist_editor_save_button')),
        );
        await tester.pumpAndSettle();

        expect(result?.saved, isTrue);
        final patch = adapter.requests.last;
        expect(patch.method, 'PATCH');
        expect(patch.uri.path, '/artists/77.json');
        // Both URLs should now be prefixed with '-' in artist[url_string]
        expect(
          Uri.decodeQueryComponent(patch.body),
          contains('-https://bsky.app/profile/coolartist.bsky.social'),
        );
      },
    );

    testWidgets(
      'showArtistVersionsSheet renders green/red URL diff badges and reverts',
      (tester) async {
        final adapter = _MockWikiHelpArtistAdapter();
        final client = _makeClient(adapter);
        bool? reverted;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => FilledButton(
                  onPressed: () async {
                    reverted = await showArtistVersionsSheet(
                      context: context,
                      apiClient: client,
                      account: _signedInAccount(),
                      artistId: 77,
                      artistName: 'cool_artist',
                    );
                  },
                  child: const Text('Artist History'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Artist History'));
        await tester.pumpAndSettle();

        expect(
          find.text('+ https://bsky.app/profile/coolartist.bsky.social'),
          findsOneWidget,
        );
        expect(
          find.text('- https://twitter.com/coolartist'),
          findsOneWidget,
        );
        expect(find.text('Notes changed'), findsOneWidget);

        final revert901 = find.byKey(const ValueKey('artist_version_revert_901'));
        await tester.ensureVisible(revert901);
        await tester.pumpAndSettle();
        await tester.tap(revert901);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('artist_revert_confirm_button')),
        );
        await tester.pumpAndSettle();

        expect(reverted, isTrue);
        expect(adapter.requests.last.method, 'PUT');
        expect(adapter.requests.last.uri.path, '/artists/77/revert.json');
        expect(adapter.requests.last.uri.queryParameters['version_id'], '901');
      },
    );

    testWidgets(
      'showFindArtistByUrlSheet falls back from normalized_url_matches to url_matches and returns tag',
      (tester) async {
        final adapter = _MockWikiHelpArtistAdapter()
          ..fallbackUrlSearchOnly = true;
        final client = _makeClient(adapter);
        String? selectedArtist;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => FilledButton(
                  onPressed: () async {
                    selectedArtist = await showFindArtistByUrlSheet(
                      context: context,
                      apiClient: client,
                      account: _signedInAccount(),
                    );
                  },
                  child: const Text('Find Artist'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Find Artist'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('find_artist_url_input')),
          'https://bsky.app/profile/coolartist.bsky.social/post/123',
        );
        await tester.tap(
          find.byKey(const ValueKey('find_artist_url_search_button')),
        );
        await tester.pumpAndSettle();

        // Verify normalized_url_matches was attempted first, then url_matches fallback
        final urlSearchReqs = adapter.requests
            .where((r) => r.uri.path == '/artist_urls.json')
            .toList();
        expect(urlSearchReqs, hasLength(2));
        expect(
          urlSearchReqs[0].uri.queryParameters['search[normalized_url_matches]'],
          isNotEmpty,
        );
        expect(
          urlSearchReqs[1].uri.queryParameters['search[url_matches]'],
          isNotEmpty,
        );

        // Select resolved artist in 1 tap
        await tester.tap(
          find.byKey(const ValueKey('find_artist_result_cool_artist')),
        );
        await tester.pumpAndSettle();

        expect(selectedArtist, 'cool_artist');
      },
    );
  });
}
