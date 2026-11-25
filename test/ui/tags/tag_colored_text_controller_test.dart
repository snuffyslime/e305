import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/blacklist/blacklist_repository.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/tags/tag_database_repository.dart';
import 'package:e305/ui/post_viewer/tag_category_colors.dart';
import 'package:e305/ui/search/blacklist_bar.dart';
import 'package:e305/ui/tags/tag_colored_text_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubTagCategoryApiClient extends E621ApiClient {
  _StubTagCategoryApiClient(this.remoteCategories)
    : super(rateLimiter: ApiRateLimiter(minInterval: Duration.zero));

  final Map<String, int> remoteCategories;
  int lookupCalls = 0;

  @override
  Future<Map<String, int>> fetchTagCategories({
    required SiteAccount account,
    required Iterable<String> tagNames,
    CancelToken? cancelToken,
  }) async {
    lookupCalls++;
    final out = <String, int>{};
    for (final name in tagNames) {
      final key = name.trim().toLowerCase();
      if (remoteCategories.containsKey(key)) {
        out[key] = remoteCategories[key]!;
      }
    }
    return out;
  }
}

void main() {
  testWidgets(
    'TagColoredTextController colors tags by category, supports blacklist syntax, and preserves composing range',
    (tester) async {
      final controller = TagColoredTextController(
        text: '# my comment\nfox_artist -fox ~wolf rating:s unknown_word',
        initialKnownCategories: {
          'fox_artist': PostTagCategory.artist.apiId,
          'fox': PostTagCategory.species.apiId,
          'wolf': PostTagCategory.species.apiId,
        },
        supportBlacklistSyntax: true,
      );
      addTearDown(controller.dispose);

      late TextSpan builtSpan;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Builder(
            builder: (context) {
              builtSpan = controller.buildTextSpan(
                context: context,
                style: const TextStyle(color: Colors.grey),
                withComposing: false,
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      final spans = builtSpan.children!.cast<TextSpan>();
      expect(builtSpan.toPlainText(), controller.text);

      // Comment line is italic.
      final commentSpan = spans.firstWhere((s) => s.text == '# my comment');
      expect(commentSpan.style?.fontStyle, FontStyle.italic);

      // Artist tag gets canonical dark artist color (#F2AC08).
      final artistSpan = spans.firstWhere((s) => s.text == 'fox_artist');
      expect(
        artistSpan.style?.color,
        tagCategoryColor(PostTagCategory.artist, Brightness.dark),
      );

      // Negated species tag keeps species color on the tag word.
      final foxSpan = spans.firstWhere((s) => s.text == 'fox');
      expect(
        foxSpan.style?.color,
        tagCategoryColor(PostTagCategory.species, Brightness.dark),
      );

      // Unknown word keeps base color.
      final unknownSpan = spans.firstWhere((s) => s.text == 'unknown_word');
      expect(unknownSpan.style?.color, Colors.grey);

      // Composing range adds underline without altering plain text length.
      controller.value = TextEditingValue(
        text: 'fox_artist',
        composing: const TextRange(start: 0, end: 3),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Builder(
            builder: (context) {
              builtSpan = controller.buildTextSpan(
                context: context,
                style: const TextStyle(color: Colors.grey),
                withComposing: true,
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(builtSpan.toPlainText(), 'fox_artist');
      final composingSpans = builtSpan.children!.cast<TextSpan>();
      expect(composingSpans.first.text, 'fox');
      expect(composingSpans.first.style?.decoration, TextDecoration.underline);
    },
  );

  testWidgets(
    'TagColoredTextController resolves unknown tags online via debounced batch lookup and caches misses',
    (tester) async {
      final api = _StubTagCategoryApiClient({
        'cool_artist': PostTagCategory.artist.apiId,
      });
      final account = SiteAccount(
        id: 'acc1',
        host: 'https://e926.net',
      );
      final controller = TagColoredTextController(
        text: 'cool_artist nonexistent_xyz',
        apiClient: api,
        accountProvider: () => account,
        onlineLookupDebounce: const Duration(milliseconds: 20),
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(body: TextField(controller: controller)),
        ),
      );

      // Allow debounced lookup to fire and complete.
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();

      expect(api.lookupCalls, 1);
      expect(
        controller.resolveTagCategory('cool_artist', scheduleOnlineLookup: false),
        PostTagCategory.artist.apiId,
      );
      // Cached miss does not re-trigger API calls on rebuild.
      await tester.pump(const Duration(milliseconds: 50));
      expect(api.lookupCalls, 1);
    },
  );

  testWidgets(
    'BlacklistEditorSheet uses TagColoredTextController with blacklist syntax enabled',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = BlacklistRepository(prefs);
      final account = SiteAccount(id: 'anon', host: 'https://e926.net');
      await repo.load(account: account);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BlacklistEditorSheet(
              repository: repo,
              account: account,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('blacklist_editor_rules_field')),
      );
      expect(field.controller, isA<TagColoredTextController>());
      final colored = field.controller as TagColoredTextController;
      expect(colored.supportBlacklistSyntax, isTrue);
    },
  );

  testWidgets(
    'TagColoredTextController caches local SQLite null misses across rebuilds and ignores closed/unopened DB misses',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = _CountingResolveTagDbRepo(
        prefs: prefs,
        knownTags: {
          'fox': const TagSuggestion(
            id: 0,
            name: 'fox',
            postCount: 100,
            category: 5,
          ),
        },
      );
      addTearDown(repo.dispose);

      // Start with closed/unopened DB -> should NOT cache null.
      repo.mockHasLocalDb = true;
      repo.mockHasOpenDb = false;

      final controller = TagColoredTextController(
        text: 'fox unknown_a unknown_b unknown_c unknown_d unknown_e',
        tagDatabaseRepository: repo,
      );
      addTearDown(controller.dispose);

      expect(controller.resolveTagCategory('unknown_a'), isNull);
      expect(controller.categoryCacheLength, 0);

      // Open local DB -> each unknown token is queried in SQLite ONLY once
      // across repeated buildTextSpan calls (cursor blinks / selection changes).
      repo.mockHasOpenDb = true;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(body: TextField(controller: controller)),
        ),
      );
      expect(repo.resolveCallsByTag['unknown_a'], 1);
      expect(repo.resolveCallsByTag['unknown_e'], 1);
      expect(repo.resolveCallsByTag['fox'], 1);

      // Simulate cursor movement / selection change / multiple rebuilds.
      controller.selection = const TextSelection.collapsed(offset: 3);
      await tester.pump();
      controller.selection = const TextSelection.collapsed(offset: 10);
      await tester.pump();
      controller.selection = const TextSelection.collapsed(offset: 0);
      await tester.pump();

      expect(repo.resolveCallsByTag['unknown_a'], 1);
      expect(repo.resolveCallsByTag['unknown_b'], 1);
      expect(repo.resolveCallsByTag['unknown_c'], 1);
      expect(repo.resolveCallsByTag['unknown_d'], 1);
      expect(repo.resolveCallsByTag['unknown_e'], 1);
      expect(repo.resolveCallsByTag['fox'], 1);
    },
  );

  test(
    'TagColoredTextController ignores 120ms downloading ticks and invalidates cached misses on sync completion',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final tempDir = await Directory.systemTemp.createTemp('e305_tc_sync_');
      addTearDown(() async {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      });

      var csvVersion = 1;
      final downloadCompleter = Completer<void>();
      final repo = TagDatabaseRepository(
        prefs: prefs,
        fetchExports: (_) async => [
          DbExportEntry(
            name: 'tags',
            fileName: 'tags.csv.gz',
            fileSize: 100,
            checksum: 'sum_$csvVersion',
            updatedAt: DateTime.utc(2026, 11, 20, 4, 0),
            url: 'https://e621.net/tags.csv.gz',
          ),
        ],
        baseDirectoryProvider: () async => tempDir,
        downloadFile: (url, savePath, onProgress) async {
          if (csvVersion == 2) {
            onProgress(20, 100);
            await Future<void>.delayed(const Duration(milliseconds: 140));
            onProgress(60, 100);
            await downloadCompleter.future;
          }
          final csv = csvVersion == 1
              ? 'id,name,category,post_count,created_at,updated_at,is_locked\n1,fox,5,150000,2020-01-01,2026-01-01,f\n'
              : 'id,name,category,post_count,created_at,updated_at,is_locked\n1,fox,5,150000,2020-01-01,2026-01-01,f\n2,new_artist,1,500,2020-01-01,2026-01-01,f\n';
          await File(savePath).writeAsBytes(gzip.encode(utf8.encode(csv)));
          onProgress(100, 100);
        },
      );
      addTearDown(repo.dispose);
      await repo.initialize();
      expect(await repo.syncNow(), isTrue);

      final controller = TagColoredTextController(
        text: 'fox new_artist',
        tagDatabaseRepository: repo,
      );
      addTearDown(controller.dispose);

      var controllerNotifications = 0;
      controller.addListener(() => controllerNotifications++);

      // Cache miss for `new_artist` in v1 DB.
      expect(controller.resolveTagCategory('new_artist'), isNull);
      expect(controller.resolveTagCategory('fox'), 5);

      // Start v2 sync: downloading progress ticks must NOT clear misses or notify controller.
      csvVersion = 2;
      final syncFuture = repo.syncNow(force: true);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(repo.state.status, TagSyncStatus.downloading);
      expect(controllerNotifications, 0);

      downloadCompleter.complete();
      expect(await syncFuture, isTrue);

      // After sync completes with new epoch, null miss is cleared and resolves to Artist (1).
      expect(controllerNotifications, 1);
      expect(controller.resolveTagCategory('new_artist'), 1);
    },
  );

  test('TagColoredTextController bounds _categoryCache to maxCacheEntries with LRU eviction', () {
    final controller = TagColoredTextController();
    addTearDown(controller.dispose);

    final total = TagColoredTextController.maxCacheEntries + 50;
    final batch = <String, int>{
      for (var i = 0; i < total; i++) 'tag_$i': i % 8,
    };
    controller.registerKnownCategories(batch);

    expect(
      controller.categoryCacheLength,
      TagColoredTextController.maxCacheEntries,
    );
    // Oldest entries evicted; newest entries retained.
    expect(
      controller.resolveTagCategory('tag_0', scheduleOnlineLookup: false),
      isNull,
    );
    expect(
      controller.resolveTagCategory(
        'tag_${total - 1}',
        scheduleOnlineLookup: false,
      ),
      (total - 1) % 8,
    );
  });
}

class _CountingResolveTagDbRepo extends TagDatabaseRepository {
  _CountingResolveTagDbRepo({
    required super.prefs,
    required this.knownTags,
  }) : super(fetchExports: (_) async => const []);

  final Map<String, TagSuggestion> knownTags;
  final Map<String, int> resolveCallsByTag = <String, int>{};
  bool mockHasLocalDb = true;
  bool mockHasOpenDb = true;

  @override
  TagDatabaseState get state => TagDatabaseState(
    status: mockHasLocalDb ? TagSyncStatus.ready : TagSyncStatus.idle,
    hasLocalDatabase: mockHasLocalDb,
    tagCount: knownTags.length,
  );

  @override
  bool get hasOpenLocalDatabase => mockHasOpenDb;

  @override
  TagSuggestion? resolveLocalTag(String rawTag) {
    final key = rawTag.trim().toLowerCase();
    resolveCallsByTag[key] = (resolveCallsByTag[key] ?? 0) + 1;
    return knownTags[key];
  }
}
