import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/tags/semantic_tag_search.dart';
import 'package:e305/data/tags/tag_database_repository.dart';
import 'package:e305/ui/tags/tag_autocomplete.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubHttpAdapter implements HttpClientAdapter {
  _StubHttpAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

Future<TagDatabaseRepository> _buildSampleTagDatabaseRepo() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final tempDir = await Directory.systemTemp.createTemp('e305_sem_db_');
  addTearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  const tagsCsv =
      'id,name,category,post_count,created_at,updated_at,is_locked\n'
      '1,fox,5,250000,2020-01-01,2026-01-01,f\n'
      '2,canid,5,450000,2020-01-01,2026-01-01,f\n'
      '3,canine,5,900000,2020-01-01,2026-01-01,f\n'
      '4,domestic_dog,5,180000,2020-01-01,2026-01-01,f\n'
      '5,anthro,0,2800000,2020-01-01,2026-01-01,f\n'
      '6,forest,0,160000,2020-01-01,2026-01-01,f\n'
      '7,night,0,220000,2020-01-01,2026-01-01,f\n'
      '8,fluffy,0,190000,2020-01-01,2026-01-01,f\n'
      '9,smile,0,1200000,2020-01-01,2026-01-01,f\n'
      '10,looking_at_viewer,0,1800000,2020-01-01,2026-01-01,f\n'
      '11,blue_eyes,0,850000,2020-01-01,2026-01-01,f\n'
      '12,red_scarf,0,24000,2020-01-01,2026-01-01,f\n'
      '13,round_glasses,0,35000,2020-01-01,2026-01-01,f\n'
      '14,glasses,0,140000,2020-01-01,2026-01-01,f\n'
      '15,pawpads,0,410000,2020-01-01,2026-01-01,f\n'
      '16,paws,0,600000,2020-01-01,2026-01-01,f\n'
      '17,hoodie,0,110000,2020-01-01,2026-01-01,f\n'
      '18,tree,0,310000,2020-01-01,2026-01-01,f\n';

  const aliasesCsv =
      'id,antecedent_name,consequent_name,created_at,status\n'
      '1,doggy,canine,2020-01-01,active\n'
      '2,woods,forest,2020-01-01,active\n';

  final repo = TagDatabaseRepository(
    prefs: prefs,
    fetchExports: (_) async => [
      DbExportEntry(
        name: 'tags',
        fileName: 'tags.csv.gz',
        fileSize: 200,
        checksum: 't1',
        updatedAt: DateTime.utc(2026, 11, 20, 4, 0),
        url: 'https://e621.net/tags.csv.gz',
      ),
      DbExportEntry(
        name: 'tag_aliases',
        fileName: 'tag_aliases.csv.gz',
        fileSize: 100,
        checksum: 'a1',
        updatedAt: DateTime.utc(2026, 11, 20, 4, 0),
        url: 'https://e621.net/tag_aliases.csv.gz',
      ),
    ],
    baseDirectoryProvider: () async => tempDir,
    downloadFile: (url, savePath, onProgress) async {
      final csv = url.contains('aliases') ? aliasesCsv : tagsCsv;
      await File(savePath).writeAsBytes(gzip.encode(utf8.encode(csv)));
    },
  );
  addTearDown(repo.dispose);
  await repo.initialize();
  await repo.syncNow();
  expect(repo.hasOpenLocalDatabase, isTrue);
  return repo;
}

E621ApiClient _buildMockApiClient(_StubHttpAdapter adapter) {
  final dio = Dio()..httpClientAdapter = adapter;
  return E621ApiClient(
    dio: dio,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
  );
}

void main() {
  group('SemanticTagSearchService.searchLocal', () {
    test(
      'matches plain-English phrases, compound adjective+noun tags, aliases, and word-boundary tags against local SQLite DB',
      () async {
        final dbRepo = await _buildSampleTagDatabaseRepo();
        final api = _buildMockApiClient(
          _StubHttpAdapter(
            (_) async => ResponseBody.fromString('[]', 200),
          ),
        );
        final service = SemanticTagSearchService(
          apiClient: api,
          tagDatabaseRepository: dbRepo,
        );

        // Multi-word plain-English scene description.
        final sceneMatches = service.searchLocal(
          'fluffy fox in the woods at night',
        );
        final sceneTags = sceneMatches.map((m) => m.tag.name).toSet();
        expect(sceneTags, containsAll(['fluffy', 'fox', 'forest', 'night']));

        // Phrase mapping: "looking at camera" -> looking_at_viewer.
        final poseMatches = service.searchLocal('smiling looking at camera');
        final poseTags = poseMatches.map((m) => m.tag.name).toSet();
        expect(poseTags, containsAll(['smile', 'looking_at_viewer']));

        // Phrase mapping: "dog person" -> anthro + canine.
        final anthroDog = service.searchLocal('dog person');
        expect(
          anthroDog.map((m) => m.tag.name).toSet(),
          containsAll(['anthro', 'canine']),
        );

        // Compound adjective + noun synthesis: "blue eyes" -> blue_eyes.
        final eyesMatches = service.searchLocal('blue eyes');
        expect(eyesMatches.first.tag.name, 'blue_eyes');

        // Compound adjective + noun synthesis: "red scarf" -> red_scarf.
        final scarfMatches = service.searchLocal('red scarf');
        expect(scarfMatches.first.tag.name, 'red_scarf');

        // Alias resolution: "doggy" -> canine.
        final aliasMatches = service.searchLocal('doggy');
        expect(aliasMatches.map((m) => m.tag.name), contains('canine'));

        // SQLite word-boundary search: "glasses" finds round_glasses too.
        final glassesMatches = service.searchLocal('glasses');
        expect(
          glassesMatches.map((m) => m.tag.name),
          containsAll(['glasses', 'round_glasses']),
        );

        // Category filter restricts strictly to Species (category == 5).
        final speciesOnly = service.searchLocal(
          'fluffy fox in the woods',
          categoryFilter: 5,
        );
        expect(speciesOnly, isNotEmpty);
        expect(speciesOnly.every((m) => m.tag.category == 5), isTrue);
        expect(speciesOnly.map((m) => m.tag.name), contains('fox'));
        expect(speciesOnly.map((m) => m.tag.name), isNot(contains('forest')));
      },
    );

    test(
      'works offline even before local SQLite tag database is synced',
      () {
        final api = _buildMockApiClient(
          _StubHttpAdapter(
            (_) async => ResponseBody.fromString('[]', 200),
          ),
        );
        final service = SemanticTagSearchService(apiClient: api);

        final matches = service.searchLocal('toe beans and wearing hoodie');
        final names = matches.map((m) => m.tag.name).toSet();
        expect(names, containsAll(['pawpads', 'hoodie']));
      },
    );
  });

  group('SemanticTagSearchService.searchOnline & mergeResults', () {
    test(
      'queries wiki_pages body_matches and tags fuzzy_name_matches, strips DText, filters meta pages, and merges cleanly',
      () async {
        final dbRepo = await _buildSampleTagDatabaseRepo();
        final adapter = _StubHttpAdapter((options) async {
          if (options.path.endsWith('/wiki_pages.json')) {
            expect(options.queryParameters['search[body_matches]'], isNotEmpty);
            expect(options.queryParameters['search[is_deleted]'], 'false');
            return ResponseBody.fromString(
              jsonEncode([
                {
                  'id': 1,
                  'title': 'pawpads',
                  'body':
                      'h4. Overview\nSoft [b]toe beans[/b] on [[paws|animal paws]]. See "guide":https://e621.net thumb #1234.',
                  'category_name': 0,
                  'is_deleted': false,
                },
                {
                  'id': 2,
                  'title': 'e621:tagging_checklist',
                  'body': 'Internal meta guide mentioning toe beans.',
                  'category_name': 7,
                  'is_deleted': false,
                },
                {
                  'id': 3,
                  'title': 'howto:tag',
                  'body': 'How to tag toe beans.',
                  'category_name': 7,
                  'is_deleted': false,
                },
              ]),
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            );
          }
          if (options.path.endsWith('/tags.json')) {
            return ResponseBody.fromString(
              jsonEncode([
                {
                  'id': 99,
                  'name': 'pink_pawpads',
                  'category': 0,
                  'post_count': 42000,
                },
              ]),
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            );
          }
          return ResponseBody.fromString('[]', 200);
        });

        final api = _buildMockApiClient(adapter);
        final service = SemanticTagSearchService(
          apiClient: api,
          tagDatabaseRepository: dbRepo,
        );
        final account = SiteAccount(id: 'anon', host: 'https://e621.net');

        final local = service.searchLocal('toe beans');
        final online = await service.searchOnline(
          account: account,
          rawQuery: 'toe beans',
        );

        // Meta wiki pages (`e621:*`, `howto:*`) must be filtered out.
        final onlineNames = online.map((m) => m.tag.name).toList();
        expect(onlineNames, contains('pawpads'));
        expect(onlineNames, contains('pink_pawpads'));
        expect(onlineNames, isNot(contains('e621:tagging_checklist')));
        expect(onlineNames, isNot(contains('howto:tag')));

        // DText markup stripped cleanly from wiki excerpt.
        final wikiPawpads = online.firstWhere((m) => m.tag.name == 'pawpads');
        expect(wikiPawpads.isWikiMatch, isTrue);
        expect(wikiPawpads.description, isNotNull);
        expect(wikiPawpads.description, contains('Soft toe beans on animal paws.'));
        expect(wikiPawpads.description, isNot(contains('[b]')));
        expect(wikiPawpads.description, isNot(contains('[[')));
        expect(wikiPawpads.description, isNot(contains('thumb #1234')));

        // Merge combines local + online, keeps wiki description, boosts shared tags.
        final merged = SemanticTagSearchService.mergeResults(
          local: local,
          online: online,
        );
        expect(merged.first.tag.name, 'pawpads');
        expect(merged.first.description, contains('Soft toe beans'));
        expect(merged.map((m) => m.tag.name), contains('pink_pawpads'));
      },
    );
  });

  group('TagAutocompleteService inline semantic fallback & appendTagsToController', () {
    test(
      'rescues zero-prefix everyday words with inline semantic concepts without polluting prefix hits',
      () async {
        final dbRepo = await _buildSampleTagDatabaseRepo();
        final api = _buildMockApiClient(
          _StubHttpAdapter(
            (_) async => ResponseBody.fromString(
              '[]',
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            ),
          ),
        );
        final account = SiteAccount(id: 'anon', host: 'https://e621.net');

        // With local DB: "beans" has no prefix tag, so semantic rescues with pawpads & paws.
        final localService = TagAutocompleteService(
          apiClient: api,
          tagDatabaseRepository: dbRepo,
        );
        final beansSuggestions = await localService.suggest(
          account: account,
          rawToken: 'beans',
        );
        expect(
          beansSuggestions.map((s) => s.name),
          containsAll(['pawpads', 'paws']),
        );
        expect(beansSuggestions.first.postCount, greaterThan(0));

        // Without local DB: online autocomplete returns empty for "woods",
        // so inline semantic rescues with forest & tree.
        final onlineService = TagAutocompleteService(apiClient: api);
        final woodsSuggestions = await onlineService.suggest(
          account: account,
          rawToken: 'woods',
        );
        expect(
          woodsSuggestions.map((s) => s.name),
          containsAll(['forest', 'tree']),
        );
      },
    );

    test('appendTagsToController appends unique tags case-insensitively', () {
      final controller = TextEditingController(text: 'fox forest');
      addTearDown(controller.dispose);

      appendTagsToController(controller, ['Forest', 'night', 'NIGHT', 'fluffy']);
      expect(controller.text, 'fox forest night fluffy');
      expect(controller.selection.baseOffset, controller.text.length);
    });
  });

  group('SemanticTagSearchService.translatePhraseToQuery performance & caching', () {
    test(
      'preserves metatags, exclusions, OR syntax, overlapping phrases, and memoizes normalized queries via LRU cache',
      () async {
        final dbRepo = await _buildSampleTagDatabaseRepo();
        final api = _buildMockApiClient(
          _StubHttpAdapter(
            (_) async => ResponseBody.fromString('[]', 200),
          ),
        );
        final service = SemanticTagSearchService(
          apiClient: api,
          tagDatabaseRepository: dbRepo,
        );

        final first = service.translatePhraseToQuery(
          'fluffy fox in the woods looking at camera -animated ~wolf rating:s',
        );
        expect(
          first.tags,
          containsAll([
            'looking_at_viewer',
            'forest',
            'fluffy',
            'fox',
            '-animated',
            '~wolf',
            'rating:s',
          ]),
        );
        expect(first.tags, isNot(contains('in')));
        expect(first.tags, isNot(contains('the')));
        expect(
          first.suggestions.any(
            (s) => first.tags.contains(s.tag.name),
          ),
          isFalse,
        );

        // Identical query returns exact cached instance in O(1).
        final repeat = service.translatePhraseToQuery(
          'fluffy fox in the woods looking at camera -animated ~wolf rating:s',
        );
        expect(identical(first, repeat), isTrue);

        // Whitespace & casing variations on plain English hit the same cache entry.
        final plainA = service.translatePhraseToQuery('blue eyes fluffy fox');
        final plainB = service.translatePhraseToQuery(
          '  Blue   Eyes   Fluffy  FOX  ',
        );
        expect(identical(plainA, plainB), isTrue);
        expect(plainA.tags, ['blue_eyes', 'fluffy', 'fox']);

        // Bounded LRU eviction handles >64 unique queries cleanly and stays consistent.
        for (var i = 0; i < 80; i++) {
          final translated = service.translatePhraseToQuery('fluffy fox tag$i');
          expect(translated.tags, containsAll(['fluffy', 'fox', 'tag$i']));
        }
        final recomputed = service.translatePhraseToQuery('blue eyes fluffy fox');
        expect(recomputed.tags, equals(plainA.tags));
        expect(
          recomputed.suggestions.map((m) => m.tag.name).toList(),
          equals(plainA.suggestions.map((m) => m.tag.name).toList()),
        );
      },
    );

    test(
      'handles rapid multi-word typing and repeated translations within strict latency budget',
      () async {
        final dbRepo = await _buildSampleTagDatabaseRepo();
        final api = _buildMockApiClient(
          _StubHttpAdapter(
            (_) async => ResponseBody.fromString('[]', 200),
          ),
        );
        final service = SemanticTagSearchService(
          apiClient: api,
          tagDatabaseRepository: dbRepo,
        );

        const fullSentence =
            'fluffy fox with blue eyes in the woods at night looking at camera wearing red scarf rating:s -animated';

        // Warm up static indexes once before timing.
        service.translatePhraseToQuery('fox');

        // 1. Simulate typing every single character of a long multi-word query.
        final typingWatch = Stopwatch()..start();
        SemanticQueryTranslation? last;
        for (var len = 1; len <= fullSentence.length; len++) {
          last = service.translatePhraseToQuery(fullSentence.substring(0, len));
        }
        typingWatch.stop();

        expect(last, isNotNull);
        expect(
          last!.tags,
          containsAll([
            'looking_at_viewer',
            'forest',
            'night',
            'blue_eyes',
            'red_scarf',
            'fluffy',
            'fox',
            'rating:s',
            '-animated',
          ]),
        );
        // Typing 100+ progressive prefixes should finish far under 500ms even in debug JIT.
        expect(typingWatch.elapsedMilliseconds, lessThan(500));

        // 2. Repeated cached lookups (500x) should return in a few milliseconds.
        final cachedWatch = Stopwatch()..start();
        for (var i = 0; i < 500; i++) {
          final hit = service.translatePhraseToQuery(fullSentence);
          expect(identical(hit, last), isTrue);
        }
        cachedWatch.stop();
        expect(cachedWatch.elapsedMilliseconds, lessThan(100));
      },
    );
  });

  group('SemanticTagSearchService two-phase searchLocalInstant & searchLocalAsync', () {
    test(
      'searchLocalInstant skips full-table word scans while searchLocalAsync matches searchLocal and caches hits',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final tempDir = await Directory.systemTemp.createTemp('e305_sem_two_');
        addTearDown(() async {
          if (tempDir.existsSync()) {
            await tempDir.delete(recursive: true);
          }
        });

        var checksumVersion = 'v1';
        var tagsCsv =
            'id,name,category,post_count,created_at,updated_at,is_locked\n'
            '1,glasses,0,140000,2020-01-01,2026-01-01,f\n'
            '2,round_glasses,0,35000,2020-01-01,2026-01-01,f\n';

        final repo = _CountingTagDatabaseRepository(
          prefs: prefs,
          fetchExports: (_) async => [
            DbExportEntry(
              name: 'tags',
              fileName: 'tags.csv.gz',
              fileSize: 100,
              checksum: checksumVersion,
              updatedAt: DateTime.utc(2026, 11, 20, 4, 0),
              url: 'https://e621.net/tags.csv.gz',
            ),
          ],
          baseDirectoryProvider: () async => tempDir,
          downloadFile: (url, savePath, onProgress) async {
            await File(savePath).writeAsBytes(gzip.encode(utf8.encode(tagsCsv)));
          },
        );
        addTearDown(repo.dispose);
        await repo.initialize();
        await repo.syncNow();

        final api = _buildMockApiClient(
          _StubHttpAdapter((_) async => ResponseBody.fromString('[]', 200)),
        );
        final service = SemanticTagSearchService(
          apiClient: api,
          tagDatabaseRepository: repo,
        );

        // Phase 1: searchLocalInstant returns exact/prefix 'glasses' with 0 LIKE scans.
        final instant = service.searchLocalInstant('glasses');
        expect(instant.map((m) => m.tag.name), contains('glasses'));
        expect(instant.map((m) => m.tag.name), isNot(contains('round_glasses')));
        expect(repo.syncWordMatchCalls, 0);
        expect(repo.asyncBatchCalls, 0);

        // Phase 2: searchLocalAsync runs 1 async batch scan and returns round_glasses too.
        final asyncHits = await service.searchLocalAsync('glasses');
        expect(
          asyncHits.map((m) => m.tag.name),
          containsAll(['glasses', 'round_glasses']),
        );
        expect(repo.syncWordMatchCalls, 0);
        expect(repo.asyncBatchCalls, 1);

        // Repeat call hits in-memory cache with 0 additional scans.
        final asyncCached = await service.searchLocalAsync('glasses');
        expect(
          asyncCached.map((m) => m.tag.name).toList(),
          asyncHits.map((m) => m.tag.name).toList(),
        );
        expect(repo.asyncBatchCalls, 1);

        // Equivalent to synchronous searchLocal results.
        final syncHits = service.searchLocal('glasses');
        expect(
          asyncHits.map((m) => m.tag.name).toList(),
          syncHits.map((m) => m.tag.name).toList(),
        );

        // Re-syncing DB with new tags invalidates cached epoch and picks up new tags.
        checksumVersion = 'v2';
        tagsCsv =
            'id,name,category,post_count,created_at,updated_at,is_locked\n'
            '1,glasses,0,140000,2020-01-01,2026-01-01,f\n'
            '2,round_glasses,0,35000,2020-01-01,2026-01-01,f\n'
            '3,cool_glasses,0,90000,2020-01-01,2026-01-01,f\n';
        await repo.syncNow(force: true);

        final afterResync = await service.searchLocalAsync('glasses');
        expect(
          afterResync.map((m) => m.tag.name),
          containsAll(['glasses', 'cool_glasses', 'round_glasses']),
        );
        expect(repo.asyncBatchCalls, 2);
      },
    );
  });
}

class _CountingTagDatabaseRepository extends TagDatabaseRepository {
  _CountingTagDatabaseRepository({
    required super.prefs,
    required super.fetchExports,
    super.baseDirectoryProvider,
    super.downloadFile,
  });

  int syncWordMatchCalls = 0;
  int asyncBatchCalls = 0;

  @override
  List<TagSuggestion> searchWordMatchesLocal(
    String word, {
    int? category,
    int limit = 15,
  }) {
    syncWordMatchCalls++;
    return super.searchWordMatchesLocal(word, category: category, limit: limit);
  }

  @override
  Future<Map<String, List<TagSuggestion>>> searchWordMatchesBatchAsync(
    List<String> words, {
    int? category,
    int limit = 15,
  }) {
    asyncBatchCalls++;
    return super.searchWordMatchesBatchAsync(
      words,
      category: category,
      limit: limit,
    );
  }
}
