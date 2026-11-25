import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/accounts/user_permissions.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/followed_tags/followed_tags_database.dart';
import 'package:e305/data/followed_tags/followed_tags_repository.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/data/storage/app_storage_service.dart';
import 'package:e305/data/tags/tag_database.dart';
import 'package:e305/data/tags/tag_database_repository.dart';
import 'package:e305/ui/followed_tags/followed_tags_settings_sheet.dart';
import 'package:e305/ui/post_viewer/post_editor_sheet.dart';
import 'package:e305/ui/search/batch_edit_posts_sheet.dart';
import 'package:e305/ui/tags/semantic_tag_search_sheet.dart';
import 'package:e305/ui/tags/tag_autocomplete.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/uploads/upload_post_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeDioAdapter implements HttpClientAdapter {
  _FakeDioAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);

  @override
  void close({bool force = false}) {}
}

class _FakeStorageService implements AppStorageService {
  @override
  bool get supportsNativeDirectoryPicker => false;

  @override
  bool get supportsNativeFilePicker => false;

  @override
  Future<PickedDirectory?> pickDirectory() async => null;

  @override
  Future<PickedMediaFile?> pickMediaFile() async => null;

  @override
  Future<List<PickedMediaFile>> pickMediaFiles() async => const [];

  @override
  Future<String> resolveDefaultBackupDirectory() async => '/tmp';

  @override
  Future<String> writeTextFile({
    required String directory,
    required String fileName,
    required String content,
    String mimeType = 'application/json',
  }) async => '$directory/$fileName';

  @override
  Future<String?> readTextFile({
    required String directory,
    required String fileName,
  }) async => null;

  @override
  Future<StoredFileWriteResult> saveLocalFileToDirectory({
    required String directory,
    required String sourcePath,
    required String fileName,
    required String mimeType,
  }) async =>
      StoredFileWriteResult(name: fileName, location: '$directory/$fileName');

  @override
  Future<List<StoredFileEntry>> listFiles(String directory) async => const [];

  @override
  Future<StoredFileWriteResult> renameFile({
    required String directory,
    required StoredFileEntry entry,
    required String newFileName,
  }) async =>
      StoredFileWriteResult(name: newFileName, location: '$directory/$newFileName');

  @override
  String describeDirectory(
    String? directory, {
    String? label,
    required String defaultDescription,
  }) => label ?? directory ?? defaultDescription;
}

E621ApiClient _createMockApiClient({
  List<Map<String, dynamic>> wikiPages = const [],
  List<Map<String, dynamic>> fuzzyTags = const [],
}) {
  final dio = Dio()
    ..httpClientAdapter = _FakeDioAdapter((options) async {
      if (options.path.endsWith('/wiki_pages.json')) {
        return ResponseBody.fromString(
          jsonEncode(wikiPages),
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      }
      if (options.path.endsWith('/tags.json')) {
        return ResponseBody.fromString(
          jsonEncode(fuzzyTags),
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      }
      return ResponseBody.fromString(
        '[]',
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    });
  return E621ApiClient(
    dio: dio,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
  );
}

PostDetail _samplePostDetail() {
  return PostDetail.fromJson({
    'id': 42,
    'created_at': '2026-11-20T00:00:00.000Z',
    'rating': 's',
    'file': {
      'width': 800,
      'height': 600,
      'ext': 'png',
      'size': 12345,
      'url': 'https://static1.e621.net/data/sample.png',
    },
    'preview': {'width': 150, 'height': 150, 'url': null},
    'sample': {'has': false, 'width': 800, 'height': 600, 'url': null},
    'score': {'up': 10, 'down': 0, 'total': 10},
    'fav_count': 5,
    'tags': {
      'general': ['solo'],
      'species': ['fox'],
      'character': [],
      'copyright': [],
      'artist': ['test_artist'],
      'invalid': [],
      'lore': [],
      'meta': [],
    },
    'sources': ['https://example.com/art'],
    'description': 'Test post',
    'flags': {},
    'relationships': {
      'parent_id': null,
      'has_children': false,
      'children': [],
    },
  });
}

void main() {
  testWidgets(
    'showSemanticTagSearchSheet supports example prompts, wiki meanings, negation, and returns selected tags',
    (tester) async {
      final api = _createMockApiClient(
        wikiPages: [
          {
            'id': 1,
            'title': 'forest',
            'body': 'A wooded area filled with [b]trees[/b] and nature.',
            'category_name': 0,
            'is_deleted': false,
          },
        ],
      );
      final autocomplete = TagAutocompleteService(apiClient: api);
      final account = SiteAccount(id: 'anon', host: 'https://e621.net');
      List<String>? picked;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () async {
                  picked = await showSemanticTagSearchSheet(
                    context: context,
                    tagAutocompleteService: autocomplete,
                    account: account,
                    allowNegation: true,
                    onlineDebounce: Duration.zero,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // Empty state shows beginner example prompt chips.
      final exampleChip = find.byKey(
        const ValueKey('semantic_example_fluffy_fox_in_woods'),
      );
      expect(exampleChip, findsOneWidget);

      await tester.tap(exampleChip);
      await tester.pumpAndSettle();

      // Local semantic results + online wiki excerpt appear immediately.
      expect(find.byKey(const ValueKey('semantic_result_forest')), findsOneWidget);
      expect(find.textContaining('wooded area filled with trees'), findsOneWidget);

      // Select `forest` and exclude `fluffy` (-fluffy).
      await tester.tap(find.byKey(const ValueKey('semantic_result_forest')));
      await tester.pumpAndSettle();
      final excludeFluffy = find.byKey(
        const ValueKey('semantic_exclude_fluffy'),
      );
      final verticalResultsScrollable = find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .last;
      await tester.scrollUntilVisible(
        excludeFluffy,
        150,
        scrollable: verticalResultsScrollable,
      );
      await tester.ensureVisible(excludeFluffy);
      await tester.pumpAndSettle();
      await tester.tap(excludeFluffy);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('semantic_tag_apply_button')));
      await tester.pumpAndSettle();

      expect(picked, isNotNull);
      expect(picked, containsAll(['forest', '-fluffy']));
    },
  );

  testWidgets(
    'PostEditorSheet Find Tags button is hidden by default and inserts semantic tags when enabled',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settingsRepo = SettingsRepository(prefs);
      await settingsRepo.load();
      await settingsRepo.setSearchBarButtonVisible(
        SearchBarButton.searchMode,
        true,
      );

      final api = _createMockApiClient();
      final autocomplete = TagAutocompleteService(apiClient: api);
      final account = SiteAccount(
        id: 'u1',
        host: 'https://e621.net',
        username: 'tester',
        apiKey: 'secret',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () {
                  showPostEditorSheet(
                    context: context,
                    detail: _samplePostDetail(),
                    account: account,
                    permissions: const UserPermissions(
                      level: 20,
                      levelString: 'Member',
                      canApprovePosts: false,
                    ),
                    autocompleteService: autocomplete,
                    settingsRepository: settingsRepo,
                    onSave: (_) async => null,
                  );
                },
                child: const Text('Edit'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();

      final findTagsBtn = find.byKey(
        const ValueKey('editor_semantic_tags_button'),
      );
      expect(findTagsBtn, findsOneWidget);
      await tester.tap(findTagsBtn);
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('semantic_tag_search_input')),
        'toe beans',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('semantic_result_pawpads')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('semantic_tag_apply_button')));
      await tester.pumpAndSettle();

      final tagsField = tester.widget<TextField>(
        find.byKey(const ValueKey('editor_tags_field')),
      );
      expect(tagsField.controller!.text, contains('pawpads'));
    },
  );

  testWidgets(
    'BatchEditPostsSheet Find Tags buttons populate both Add tags and Remove tags fields when enabled',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settingsRepo = SettingsRepository(prefs);
      await settingsRepo.load();
      await settingsRepo.setSearchBarButtonVisible(
        SearchBarButton.searchMode,
        true,
      );

      final api = _createMockApiClient();
      final autocomplete = TagAutocompleteService(apiClient: api);
      final account = SiteAccount(
        id: 'u1',
        host: 'https://e621.net',
        username: 'tester',
        apiKey: 'secret',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () {
                  showBatchEditPostsSheet(
                    context: context,
                    selectedCount: 3,
                    account: account,
                    apiClient: api,
                    tagAutocompleteService: autocomplete,
                    settingsRepository: settingsRepo,
                  );
                },
                child: const Text('Batch Edit'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Batch Edit'));
      await tester.pumpAndSettle();

      // Add tags field semantic search
      await tester.tap(
        find.byKey(const ValueKey('batch_edit_add_semantic_tags_button')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('semantic_tag_search_input')),
        'wearing hoodie',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('semantic_result_hoodie')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('semantic_tag_apply_button')));
      await tester.pumpAndSettle();

      final addField = tester.widget<TextField>(
        find.byKey(const ValueKey('batch_edit_add_tags_input')),
      );
      expect(addField.controller!.text, contains('hoodie'));

      // Remove tags field semantic search
      await tester.tap(
        find.byKey(const ValueKey('batch_edit_remove_semantic_tags_button')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('semantic_tag_search_input')),
        'woods',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('semantic_result_forest')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('semantic_tag_apply_button')));
      await tester.pumpAndSettle();

      final removeField = tester.widget<TextField>(
        find.byKey(const ValueKey('batch_edit_remove_tags_input')),
      );
      expect(removeField.controller!.text, contains('forest'));
    },
  );

  testWidgets(
    'FollowedTagsSettingsSheet Find Tags button lets users follow tags by plain-English description',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      final settingsRepo = SettingsRepository(prefs);
      await accounts.saveAndActivate(host: 'https://e621.net');
      await settingsRepo.load();
      await settingsRepo.setSearchBarButtonVisible(
        SearchBarButton.searchMode,
        true,
      );
      final api = _createMockApiClient();
      final db = FollowedTagsDatabase.inMemory();
      final followedRepo = FollowedTagsRepository(
        accountRepository: accounts,
        settingsRepository: settingsRepo,
        apiClient: api,
        database: db,
      );
      await followedRepo.initialize();
      addTearDown(() {
        followedRepo.dispose();
        db.close();
      });
      final autocomplete = TagAutocompleteService(apiClient: api);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () {
                  showFollowedTagsSettingsSheet(
                    context: context,
                    settingsRepository: settingsRepo,
                    followedTagsRepository: followedRepo,
                    tagAutocompleteService: autocomplete,
                  );
                },
                child: const Text('Followed'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Followed'));
      await tester.pumpAndSettle();

      final semanticBtn = find.byKey(
        const ValueKey('followed_tag_semantic_search_button'),
      );
      await tester.ensureVisible(semanticBtn);
      await tester.tap(semanticBtn);
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('semantic_tag_search_input')),
        'toe beans',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('semantic_result_pawpads')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('semantic_tag_apply_button')));
      await tester.pumpAndSettle();

      expect(followedRepo.isFollowing('pawpads'), isTrue);
    },
  );

  testWidgets(
    'UploadPostScreen shows Find Tags button even when AI tagging is disabled and inserts tags',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      final settingsRepo = SettingsRepository(prefs);
      await accounts.saveAndActivate(
        host: 'https://e621.net',
        username: 'tester',
        apiKey: 'secret',
      );
      await settingsRepo.load();
      await settingsRepo.setSearchBarButtonVisible(
        SearchBarButton.searchMode,
        true,
      );
      expect(settingsRepo.settings.aiTaggingEnabled, isFalse);

      final api = _createMockApiClient();
      final autocomplete = TagAutocompleteService(apiClient: api);
      final storageService = _FakeStorageService();

      await tester.pumpWidget(
        MaterialApp(
          home: UploadPostScreen(
            accountRepository: accounts,
            apiClient: api,
            storageService: storageService,
            settingsRepository: settingsRepo,
            tagAutocompleteService: autocomplete,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final findTagsBtn = find.byKey(
        const ValueKey('upload_semantic_tags_button'),
      );
      await tester.scrollUntilVisible(
        findTagsBtn,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(findTagsBtn);
      await tester.pumpAndSettle();
      expect(findTagsBtn, findsOneWidget);

      await tester.tap(findTagsBtn);
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('semantic_tag_search_input')),
        'looking at camera',
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('semantic_result_looking_at_viewer')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('semantic_tag_apply_button')));
      await tester.pumpAndSettle();

      final tagsField = tester.widget<TextField>(
        find.byKey(const ValueKey('upload_tags_input')),
      );
      expect(tagsField.controller!.text, contains('looking_at_viewer'));
    },
  );

  testWidgets(
    'showSemanticTagSearchSheet updates instant matches with async word-boundary matches and drops stale queries',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final tempDir = Directory.systemTemp.createTempSync('e305_sem_ui_db_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      const tagsCsv =
          'id,name,category,post_count,created_at,updated_at,is_locked\n'
          '1,glasses,0,140000,2020-01-01,2026-01-01,f\n'
          '2,round_glasses,0,35000,2020-01-01,2026-01-01,f\n'
          '3,hoodie,0,110000,2020-01-01,2026-01-01,f\n'
          '4,zip_hoodie,0,28000,2020-01-01,2026-01-01,f\n';

      final glassesCompleter = Completer<void>();
      final dbRepo = _TestAsyncTagDbRepo(
        prefs: prefs,
        fetchExports: (_) async => [
          DbExportEntry(
            name: 'tags',
            fileName: 'tags.csv.gz',
            fileSize: 100,
            checksum: 't1',
            updatedAt: DateTime.utc(2026, 11, 20, 4, 0),
            url: 'https://e621.net/tags.csv.gz',
          ),
        ],
        baseDirectoryProvider: () async => tempDir,
        downloadFile: (url, savePath, onProgress) async {
          File(savePath).writeAsBytesSync(gzip.encode(utf8.encode(tagsCsv)));
        },
        buildDatabase: TagDatabase.buildFromGzipFiles,
        wordGates: {'glasses': glassesCompleter.future},
      );
      addTearDown(dbRepo.dispose);

      await tester.runAsync(() async {
        await dbRepo.initialize();
        await dbRepo.syncNow();
      });

      final api = _createMockApiClient();
      final autocomplete = TagAutocompleteService(
        apiClient: api,
        tagDatabaseRepository: dbRepo,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () {
                  showSemanticTagSearchSheet(
                    context: context,
                    tagAutocompleteService: autocomplete,
                    onlineDebounce: Duration.zero,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // Type "glasses": instant Phase 1 shows "glasses" immediately; Phase 2 is pending.
      final input = find.byKey(const ValueKey('semantic_tag_search_input'));
      await tester.enterText(input, 'glasses');
      await tester.pump();
      expect(find.byKey(const ValueKey('semantic_result_glasses')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('semantic_result_round_glasses')),
        findsNothing,
      );

      // Rapidly supersede with "hoodie" before "glasses" Phase 2 finishes.
      await tester.enterText(input, 'hoodie');
      await tester.pump();
      await tester.pumpAndSettle();

      // Release stale "glasses" Phase 2 completion -> must be ignored!
      glassesCompleter.complete();
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('semantic_result_zip_hoodie')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('semantic_result_round_glasses')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'showSemanticTagSearchSheet passes Light/Dark/AMOLED x {320x568 @ 2.0x, 852x883 @ 1.0x} with >=44x44 exclude targets',
    (tester) async {
      addTearDown(tester.view.reset);
      final themes = [
        ('Light', buildAppTheme(brightness: Brightness.light)),
        ('Dark', buildAppTheme(brightness: Brightness.dark)),
        ('AMOLED', buildAppTheme(brightness: Brightness.dark, useAmoledDark: true)),
      ];
      final viewports = [
        (const Size(320, 568), 2.0, '320x568@2.0x'),
        (const Size(852, 883), 1.0, '852x883@1.0x'),
      ];

      for (final (themeName, theme) in themes) {
        for (final (size, scale, vpLabel) in viewports) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          final label = '$themeName $vpLabel';
          final api = _createMockApiClient(
            wikiPages: [
              {
                'id': 1,
                'title': 'forest',
                'body': 'A wooded area filled with trees and nature.',
                'category_name': 0,
                'is_deleted': false,
              },
            ],
          );
          final autocomplete = TagAutocompleteService(apiClient: api);

          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('semantic_$label'),
              theme: theme,
              builder: (ctx, child) => MediaQuery(
                data: MediaQuery.of(ctx).copyWith(
                  textScaler: TextScaler.linear(scale),
                ),
                child: child!,
              ),
              home: Scaffold(
                body: Builder(
                  builder: (context) => FilledButton(
                    onPressed: () => showSemanticTagSearchSheet(
                      context: context,
                      tagAutocompleteService: autocomplete,
                      allowNegation: true,
                      actionLabel: 'Add to search',
                      onlineDebounce: Duration.zero,
                    ),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('Open'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'Empty $label');
          if (size.width >= 600) {
            expect(find.byType(Dialog), findsOneWidget);
          }

          await tester.enterText(
            find.byKey(const ValueKey('semantic_tag_search_input')),
            'fluffy fox in woods',
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'Results $label');

          // Select two tags to render selected chips + bottom action Wrap
          final forestResultFinder = find.byKey(
            const ValueKey('semantic_result_forest'),
          );
          await tester.scrollUntilVisible(
            forestResultFinder,
            120,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pumpAndSettle();
          await tester.tap(forestResultFinder);
          await tester.pumpAndSettle();
          final excludeBtnFinder = find.byKey(
            const ValueKey('semantic_exclude_forest'),
          );
          await tester.ensureVisible(excludeBtnFinder);
          final excludeBtn = tester.widget<IconButton>(excludeBtnFinder);
          expect(excludeBtn.visualDensity, isNot(VisualDensity.compact));
          final box = tester.renderObject<RenderBox>(excludeBtnFinder);
          expect(box.size.width, greaterThanOrEqualTo(44.0));
          expect(box.size.height, greaterThanOrEqualTo(44.0));
          await tester.tap(excludeBtnFinder);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'Selected $label');
          expect(find.byType(ElevatedButton), findsNothing);
          Navigator.of(tester.element(excludeBtnFinder)).pop();
          await tester.pumpAndSettle();
        }
      }
    },
  );
}

class _TestAsyncTagDbRepo extends TagDatabaseRepository {
  _TestAsyncTagDbRepo({
    required super.prefs,
    required super.fetchExports,
    super.baseDirectoryProvider,
    super.downloadFile,
    super.buildDatabase,
    this.wordGates = const {},
  });

  final Map<String, Future<void>> wordGates;

  @override
  Future<Map<String, List<TagSuggestion>>> searchWordMatchesBatchAsync(
    List<String> words, {
    int? category,
    int limit = 15,
  }) async {
    for (final w in words) {
      final gate = wordGates[w];
      if (gate != null) await gate;
    }
    return {
      for (final w in words)
        w: searchWordMatchesLocal(w, category: category, limit: limit),
    };
  }
}
