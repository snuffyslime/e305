import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/cache/image_cache_service.dart';
import 'package:e305/data/listings/site_listings_models.dart';
import 'package:e305/ui/artists/artist_profile_and_editor_sheets.dart';
import 'package:e305/ui/listings/discovery_listings_screens.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/dtext_view.dart';
import 'package:e305/ui/widgets/expressive_ui.dart';
import 'package:e305/ui/wiki/wiki_editor_and_history_sheets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

final Uint8List _kTransparentPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

Map<String, dynamic> _postJson(
  int id, {
  bool deleted = false,
  String rating = 's',
}) => {
  'id': id,
  'file_ext': 'png',
  'width': 800,
  'height': 600,
  'preview_url': deleted ? null : 'https://static1.e926.net/data/preview/$id.png',
  'sample_url': deleted ? null : 'https://static1.e926.net/data/sample/$id.png',
  'file_url': deleted ? null : 'https://static1.e926.net/data/$id.png',
  'score': 50 + id,
  'fav_count': 20,
  'is_favorited': false,
  'rating': rating,
  'flags': {'deleted': deleted, 'pending': false},
};

class _DiscoveryAuditAdapter implements HttpClientAdapter {
  _DiscoveryAuditAdapter({
    this.wikiPagesBySlug = const {},
    this.postsByTagsHandler,
    this.failPosts = false,
  });

  final Map<String, Map<String, dynamic>> wikiPagesBySlug;
  final List<Map<String, dynamic>> Function(String tags)? postsByTagsHandler;
  bool failPosts;

  final List<Uri> requestedUris = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = options.uri;
    requestedUris.add(uri);
    final path = uri.path;

    if (path.endsWith('.png') || path.endsWith('.jpg')) {
      return ResponseBody.fromBytes(
        _kTransparentPng,
        200,
        headers: {
          Headers.contentTypeHeader: ['image/png'],
        },
      );
    }

    if (path == '/posts.json') {
      if (failPosts) {
        return _json({'success': false, 'message': 'Server offline'}, status: 500);
      }
      final tags = uri.queryParameters['tags'] ?? '';
      final list = postsByTagsHandler?.call(tags) ?? const <Map<String, dynamic>>[];
      return _json(list);
    }

    if (path == '/artists.json') {
      return _json([
        {
          'id': 1,
          'name': 'alpha_fox',
          'other_names': ['afox', 'alpha_alias'],
          'group_name': 'fox_studio',
          'urls': [
            {'url': 'https://example.com/alpha', 'is_active': true},
          ],
          'notes': 'See [[fox_wiki]] and {{red_fox}} and post #555.',
        },
      ]);
    }

    if (path == '/artists/1.json' || path == '/artists/alpha_fox.json') {
      return _json({
        'id': 1,
        'name': 'alpha_fox',
        'other_names': ['afox', 'alpha_alias'],
        'group_name': 'fox_studio',
        'is_active': true,
        'is_locked': false,
        'urls': [
          {
            'id': 10,
            'artist_id': 1,
            'url': 'https://example.com/alpha',
            'normalized_url': 'https://example.com/alpha/',
            'is_active': true,
          },
        ],
        'notes': 'See [[fox_wiki]] and {{red_fox}} and post #555.',
      });
    }

    if (path == '/avoid_postings.json') {
      return _json(const <Object>[]);
    }

    if (path == '/tags.json') {
      return _json([
        {'id': 10, 'name': 'red_fox', 'category': 5, 'post_count': 4200},
      ]);
    }

    if (path == '/wiki_pages.json') {
      return _json([
        {
          'id': 20,
          'title': 'cuckquean',
          'body': 'h5.Cuckquean can be approached in two ways:\nSee [[infidelity]] and {{humiliation}}.',
          'other_names': ['cuck_queen', 'cq_alias'],
          'category_name': '0',
          'updated_at': '2026-11-24T00:00:00.000Z',
        },
      ]);
    }

    if (path.startsWith('/wiki_pages/')) {
      final slug = Uri.decodeComponent(
        path.replaceFirst('/wiki_pages/', '').replaceFirst('.json', ''),
      );
      final custom = wikiPagesBySlug[slug];
      if (custom != null) return _json(custom);
      return _json({
        'id': 99,
        'title': slug,
        'body': 'Wiki content for $slug.',
        'other_names': const <String>[],
        'featured_posts': const <int>[],
        'category_id': 0,
      });
    }

    if (path == '/post_sets.json') {
      return _json([
        {
          'id': 30,
          'name': 'Best Landscapes',
          'shortname': 'best_landscapes',
          'description': 'See [[scenery]] and post #808.',
          'is_public': true,
          'post_count': 2,
          'post_ids': [808, 809],
          'creator_id': 7,
          'creator_name': 'curator_wolf',
          'updated_at': '2026-11-24T00:00:00.000Z',
        },
      ]);
    }

    return _json(const <Object>[]);
  }

  ResponseBody _json(Object body, {int status = 200}) => ResponseBody.fromString(
    jsonEncode(body),
    status,
    headers: {
      Headers.contentTypeHeader: ['application/json; charset=utf-8'],
    },
  );

  @override
  void close({bool force = false}) {}
}

Future<({AccountRepository repo, E621ApiClient client, SiteAccount account})>
_buildDeps(_DiscoveryAuditAdapter adapter) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final repo = AccountRepository(prefs);
  await repo.load();
  await repo.saveAndActivate(
    host: 'https://e926.net',
    username: 'tester',
    apiKey: 'secret',
  );
  final client = E621ApiClient(
    dio: Dio()..httpClientAdapter = adapter,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
  );
  return (repo: repo, client: client, account: repo.activeAccount!);
}

void _assertMatrixInvariants(WidgetTester tester, {required String label}) {
  expect(tester.takeException(), isNull, reason: 'No overflow/exception in $label');
  expect(find.byType(ElevatedButton), findsNothing, reason: label);
  for (final element in find.byType(ListTile).evaluate()) {
    expect((element.widget as ListTile).dense, isNot(true), reason: label);
  }
  for (final element in find.byType(FittedBox).evaluate()) {
    final box = element.widget as FittedBox;
    final hasText = find
        .descendant(of: find.byWidget(box), matching: find.byType(Text))
        .evaluate()
        .isNotEmpty;
    if (hasText) {
      expect(box.fit, isNot(BoxFit.scaleDown), reason: label);
    }
  }
}

void main() {
  group('Wiki featured posts helpers & DText h5.NoSpace', () {
    test('extractWikiThumbPostIds parses ordered deduplicated thumb IDs', () {
      expect(
        extractWikiThumbPostIds(
          'See thumb #400, THUMB #100, post #999, and thumb #400 again.',
        ),
        [400, 100],
      );
      expect(extractWikiThumbPostIds('No thumbs here.'), isEmpty);
    });

    test('isWikiTagEligibleForSamplePosts filters out meta/help/list pages', () {
      expect(isWikiTagEligibleForSamplePosts('cuckquean'), isTrue);
      expect(isWikiTagEligibleForSamplePosts('blue eyes'), isTrue);
      expect(isWikiTagEligibleForSamplePosts('help:rules'), isFalse);
      expect(isWikiTagEligibleForSamplePosts('howto:tagging'), isFalse);
      expect(isWikiTagEligibleForSamplePosts('e621:rules'), isFalse);
      expect(isWikiTagEligibleForSamplePosts('tag_group:colors'), isFalse);
      expect(isWikiTagEligibleForSamplePosts('list_of_species'), isFalse);
      expect(isWikiTagEligibleForSamplePosts('   '), isFalse);
    });

    testWidgets('DTextView renders h5.Heading without space as real heading', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: DTextView(
              text: 'h5.Cuckquean can be approached in two ways:\n* Item one',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Cuckquean can be approached in two ways:', findRichText: true),
        findsOneWidget,
      );
      expect(find.textContaining('h5.', findRichText: true), findsNothing);
    });
  });

  group('WikiArticleDetailScreen featured posts & clickable tags', () {
    testWidgets(
      'falls back cleanly when single featured post is deleted/filtered instead of showing broken error, and makes #tag & other_names clickable',
      (tester) async {
        final adapter = _DiscoveryAuditAdapter(
          wikiPagesBySlug: {
            'cuckquean': {
              'id': 42,
              'title': 'cuckquean',
              'body':
                  'h5.Cuckquean can be approached in two ways:\n'
                  'See [[infidelity]], {{humiliation}}, and post #555.',
              'other_names': ['cuck_queen', 'cq_alias'],
              'featured_posts': [999],
              'category_id': 0,
              'updated_at': '2026-11-24T00:00:00.000Z',
            },
          },
          postsByTagsHandler: (tags) {
            if (tags.contains('id:999')) {
              // Simulate deleted / e926-filtered post (no available image URLs).
              return [_postJson(999, deleted: true)];
            }
            if (tags == 'cuckquean order:score') {
              return [_postJson(701), _postJson(702)];
            }
            return const [];
          },
        );
        final deps = await _buildDeps(adapter);
        final searched = <String>[];
        final openedPosts = <int>[];

        await tester.pumpWidget(
          MaterialApp(
            home: WikiArticleDetailScreen(
              accountRepository: deps.repo,
              apiClient: deps.client,
              title: 'cuckquean',
              onSearchTagQuery: searched.add,
              onOpenPostId: openedPosts.add,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Explicit fetch used status:any and fell back cleanly to tag sample posts.
        expect(
          adapter.requestedUris.any(
            (u) =>
                u.path == '/posts.json' &&
                u.queryParameters['tags'] == 'id:999 status:any',
          ),
          isTrue,
        );
        expect(find.textContaining('could not be loaded'), findsNothing);
        expect(find.text('Example posts (2)'), findsOneWidget);
        expect(find.byKey(const ValueKey('wiki_featured_post_701')), findsOneWidget);

        // Heading without space rendered cleanly without raw "h5.".
        expect(
          find.text('Cuckquean can be approached in two ways:', findRichText: true),
          findsOneWidget,
        );
        expect(find.textContaining('h5.', findRichText: true), findsNothing);

        // Tapping featured post opens PostViewer via onOpenPostId (not id: search).
        await tester.tap(find.byKey(const ValueKey('wiki_featured_post_701')));
        await tester.pumpAndSettle();
        expect(openedPosts, [701]);
        expect(searched, isEmpty);

        // Tapping # cuckquean pill searches the tag (compact height, no 44dp gap bloat).
        final tagPill = find.byKey(const ValueKey('wiki_detail_tag_pill'));
        expect(tester.getSize(tagPill).height, lessThan(40));
        await tester.tap(tagPill);
        await tester.pumpAndSettle();
        expect(searched.last, 'cuckquean');

        // Tapping other_names chip searches the alias.
        await tester.tap(
          find.byKey(const ValueKey('wiki_other_name_chip_cuck_queen')),
        );
        await tester.pumpAndSettle();
        expect(searched.last, 'cuck_queen');
      },
    );

    testWidgets(
      'extracts body thumb #id references, preserves order, and omits section cleanly for help:* pages',
      (tester) async {
        final adapter = _DiscoveryAuditAdapter(
          wikiPagesBySlug: {
            'tail_wag': {
              'id': 50,
              'title': 'tail_wag',
              'body': 'Examples: thumb #302 and thumb #301.',
              'featured_posts': const <int>[],
              'category_id': 0,
            },
            'help:rules': {
              'id': 51,
              'title': 'help:rules',
              'body': 'Site policy text.',
              'featured_posts': const <int>[],
              'category_id': 0,
            },
          },
          postsByTagsHandler: (tags) {
            if (tags.contains('id:302,301')) {
              return [_postJson(301), _postJson(302)];
            }
            return const [];
          },
        );
        final deps = await _buildDeps(adapter);

        await tester.pumpWidget(
          MaterialApp(
            home: WikiArticleDetailScreen(
              accountRepository: deps.repo,
              apiClient: deps.client,
              title: 'tail_wag',
              onOpenPostId: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Featured posts (2)'), findsOneWidget);
        final pos302 = tester.getTopLeft(
          find.byKey(const ValueKey('wiki_featured_post_302')),
        );
        final pos301 = tester.getTopLeft(
          find.byKey(const ValueKey('wiki_featured_post_301')),
        );
        expect(pos302.dx, lessThan(pos301.dx));

        // Meta/help page omits featured strip cleanly without errors.
        await tester.pumpWidget(
          MaterialApp(
            key: const ValueKey('help_wiki_app'),
            home: WikiArticleDetailScreen(
              accountRepository: deps.repo,
              apiClient: deps.client,
              title: 'help:rules',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('wiki_featured_posts_strip')),
          findsNothing,
        );
        expect(find.textContaining('could not be loaded'), findsNothing);
      },
    );

    testWidgets(
      'WikiFeaturedPostsStrip shows retry banner only on genuine server error and reloads on tap',
      (tester) async {
        final adapter = _DiscoveryAuditAdapter(
          failPosts: true,
          postsByTagsHandler: (_) => [_postJson(100)],
        );
        final deps = await _buildDeps(adapter);
        final cache = ImageCacheService(
          fetcher: (_, _, _) async => _kTransparentPng,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: WikiFeaturedPostsStrip(
                apiClient: deps.client,
                account: deps.account,
                postIds: const [100],
                cacheService: cache,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ExpressiveBannerCard), findsOneWidget);
        expect(find.text('Retry'), findsOneWidget);

        adapter.failPosts = false;
        await tester.tap(find.text('Retry'));
        await tester.pumpAndSettle();

        expect(find.byType(ExpressiveBannerCard), findsNothing);
        expect(find.text('Featured posts (1)'), findsOneWidget);
        expect(find.byKey(const ValueKey('wiki_featured_post_100')), findsOneWidget);
      },
    );
  });

  group('Artists, Wiki, Tags, Sets clickable entity audit', () {
    testWidgets(
      'ArtistsScreen & ArtistProfileSheet clickable tag, group, alias, and wiki pills work',
      (tester) async {
        final adapter = _DiscoveryAuditAdapter();
        final deps = await _buildDeps(adapter);
        final searched = <String>[];
        final openedWikis = <String>[];

        await tester.pumpWidget(
          MaterialApp(
            home: ArtistsScreen(
              accountRepository: deps.repo,
              apiClient: deps.client,
              onSearchTagQuery: searched.add,
              onOpenWiki: openedWikis.add,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tapping artist tag pill searches artist name (compact height, no 44dp gap bloat).
        final artistPill = find.byKey(const ValueKey('artist_tag_pill_1'));
        expect(tester.getSize(artistPill).height, lessThan(40));
        await tester.tap(artistPill);
        await tester.pumpAndSettle();
        expect(searched.last, 'alpha_fox');

        // Tapping group pill searches group name.
        await tester.tap(find.byKey(const ValueKey('artist_group_pill_1')));
        await tester.pumpAndSettle();
        expect(searched.last, 'fox_studio');

        // Tapping alias pill searches alias.
        await tester.tap(find.byKey(const ValueKey('artist_alias_pill_1_afox')));
        await tester.pumpAndSettle();
        expect(searched.last, 'afox');

        // Tapping card title opens ArtistProfileSheet.
        await tester.tap(find.text('alpha fox'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('artist_profile_sheet')), findsOneWidget);

        // Tapping artist tag chip inside ArtistProfileSheet searches artist.
        await tester.tap(find.byKey(const ValueKey('artist_profile_tag_chip')));
        await tester.pumpAndSettle();
        expect(searched.last, 'alpha_fox');

        // Re-open profile -> tap other_names chip searches alias.
        await tester.tap(find.text('alpha fox'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('artist_other_name_chip_alpha_alias')),
        );
        await tester.pumpAndSettle();
        expect(searched.last, 'alpha_alias');

        // Re-open profile -> tap Wiki page chip opens wiki.
        await tester.tap(find.text('alpha fox'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('artist_profile_wiki_chip')));
        await tester.pumpAndSettle();
        expect(openedWikis.last, 'alpha_fox');
      },
    );

    testWidgets(
      'WikiScreen, TagsScreen, SetsScreen & SetDetailScreen route tag, user, post, and wiki taps',
      (tester) async {
        final adapter = _DiscoveryAuditAdapter();
        final deps = await _buildDeps(adapter);
        final searched = <String>[];
        final openedUsers = <String>[];
        final openedPosts = <int>[];
        final openedWikis = <String>[];

        // 1. WikiScreen
        await tester.pumpWidget(
          MaterialApp(
            home: WikiScreen(
              accountRepository: deps.repo,
              apiClient: deps.client,
              onSearchTagQuery: searched.add,
              onOpenPostId: openedPosts.add,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('wiki_card_tag_20')));
        await tester.pumpAndSettle();
        expect(searched.last, 'cuckquean');
        await tester.tap(
          find.byKey(const ValueKey('wiki_card_alias_20_cuck_queen')),
        );
        await tester.pumpAndSettle();
        expect(searched.last, 'cuck_queen');

        // 2. TagsScreen -> Wiki page menu item
        await tester.pumpWidget(
          MaterialApp(
            key: const ValueKey('tags_audit_app'),
            home: TagsScreen(
              accountRepository: deps.repo,
              apiClient: deps.client,
              onSearchTagQuery: searched.add,
              onOpenWiki: openedWikis.add,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('tag_actions_10')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Wiki page'));
        await tester.pumpAndSettle();
        expect(openedWikis.last, 'red_fox');

        // 3. SetsScreen -> creator pill, then card opens SetDetailScreen cleanly
        await tester.pumpWidget(
          MaterialApp(
            key: const ValueKey('sets_audit_app'),
            home: SetsScreen(
              accountRepository: deps.repo,
              apiClient: deps.client,
              onSearchTagQuery: searched.add,
              onOpenPostId: openedPosts.add,
              onOpenUserName: openedUsers.add,
              onOpenWiki: openedWikis.add,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('set_creator_pill_30')));
        await tester.pumpAndSettle();
        expect(openedUsers.last, 'curator_wolf');

        // Tapping the set shortname pill / card opens SetDetailScreen (not main search)
        final searchCountBeforeSet = searched.length;
        await tester.tap(find.byKey(const ValueKey('set_shortname_pill_30')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('set_detail_screen')), findsOneWidget);
        expect(searched.length, searchCountBeforeSet);
        expect(find.text('Filter posts in this set…'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('set_detail_creator_pill')),
        );
        await tester.pumpAndSettle();
        expect(openedUsers.last, 'curator_wolf');
      },
    );
  });

  testWidgets(
    'Multi-condition matrix: updated discovery screens & ArtistProfileSheet pass {Light, Dark, AMOLED} x 320x568 x 2.0x',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final adapter = _DiscoveryAuditAdapter(
        wikiPagesBySlug: {
          'cuckquean': {
            'id': 42,
            'title': 'cuckquean',
            'body': 'h5.Cuckquean can be approached in two ways:\nDetails.',
            'other_names': ['cuck_queen', 'very_long_alias_name_for_wrapping'],
            'featured_posts': [701],
            'category_id': 0,
            'updated_at': '2026-11-24T00:00:00.000Z',
          },
        },
        postsByTagsHandler: (_) => [_postJson(701)],
      );
      final deps = await _buildDeps(adapter);

      final themes = <(String, ThemeData)>[
        ('light', buildAppTheme(brightness: Brightness.light)),
        ('dark', buildAppTheme(brightness: Brightness.dark)),
        (
          'amoled',
          buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
        ),
      ];

      final sampleSet = PostSetItem(
        id: 30,
        name: 'Best Landscapes Collection',
        shortname: 'best_landscapes',
        description: 'See [[scenery]] and post #808.',
        isPublic: true,
        postCount: 2,
        postIds: const [808, 809],
        creatorName: 'curator_wolf',
        updatedAt: DateTime.utc(2026, 11, 24),
      );

      final screens = <(String, Widget Function())>[
        (
          'ArtistsScreen',
          () => ArtistsScreen(
            accountRepository: deps.repo,
            apiClient: deps.client,
            onSearchTagQuery: (_) {},
            onOpenWiki: (_) {},
          ),
        ),
        (
          'WikiScreen',
          () => WikiScreen(
            accountRepository: deps.repo,
            apiClient: deps.client,
            onSearchTagQuery: (_) {},
            onOpenPostId: (_) {},
          ),
        ),
        (
          'WikiArticleDetailScreen',
          () => WikiArticleDetailScreen(
            accountRepository: deps.repo,
            apiClient: deps.client,
            title: 'cuckquean',
            onSearchTagQuery: (_) {},
            onOpenPostId: (_) {},
          ),
        ),
        (
          'SetsScreen',
          () => SetsScreen(
            accountRepository: deps.repo,
            apiClient: deps.client,
            onSearchTagQuery: (_) {},
            onOpenUserName: (_) {},
          ),
        ),
        (
          'SetDetailScreen',
          () => SetDetailScreen(
            postSet: sampleSet,
            accountRepository: deps.repo,
            apiClient: deps.client,
            onSearchTagQuery: (_) {},
            onOpenPostId: (_) {},
            onOpenUserName: (_) {},
          ),
        ),
      ];

      for (final (themeName, theme) in themes) {
        for (final (screenName, buildScreen) in screens) {
          final label = '$screenName[$themeName/320x568@2.0x]';
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey(label),
              theme: theme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(2.0)),
                child: child!,
              ),
              home: buildScreen(),
            ),
          );
          await tester.pumpAndSettle();
          _assertMatrixInvariants(tester, label: label);
        }

        // Also check ArtistProfileSheet at 320x568 @ 2.0x.
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('artist_profile_matrix_$themeName'),
            theme: theme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2.0)),
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (ctx) => FilledButton(
                  onPressed: () => showArtistProfileSheet(
                    context: ctx,
                    apiClient: deps.client,
                    account: deps.account,
                    idOrName: 'alpha_fox',
                    onSearchPosts: (_) {},
                    onOpenWiki: (_) {},
                    onOpenPostId: (_) {},
                    onOpenUserName: (_) {},
                  ),
                  child: const Text('OpenProfile'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('OpenProfile'));
        await tester.pumpAndSettle();
        _assertMatrixInvariants(
          tester,
          label: 'ArtistProfileSheet[$themeName/320x568@2.0x]',
        );
      }
    },
  );
}
