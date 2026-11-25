import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/data/storage/app_storage_service.dart';
import 'package:e305/data/tags/tag_database.dart';
import 'package:e305/data/tags/tag_database_repository.dart';
import 'package:e305/ui/uploads/avoid_posting_banner.dart';
import 'package:e305/ui/uploads/upload_post_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeStorage implements AppStorageService {
  _FakeStorage({this.pickedFiles = const []});

  final List<PickedMediaFile> pickedFiles;

  @override
  bool get supportsNativeDirectoryPicker => false;

  @override
  bool get supportsNativeFilePicker => pickedFiles.isNotEmpty;

  @override
  Future<PickedDirectory?> pickDirectory() async => null;

  @override
  Future<PickedMediaFile?> pickMediaFile() async =>
      pickedFiles.isNotEmpty ? pickedFiles.first : null;

  @override
  Future<List<PickedMediaFile>> pickMediaFiles() async => pickedFiles;

  @override
  Future<String> resolveDefaultBackupDirectory() async => '/tmp/backup';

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
  }) async => StoredFileWriteResult(
    name: fileName,
    location: '$directory/$fileName',
  );

  @override
  Future<List<StoredFileEntry>> listFiles(String directory) async => const [];

  @override
  Future<StoredFileWriteResult> renameFile({
    required String directory,
    required StoredFileEntry entry,
    required String newFileName,
  }) async => StoredFileWriteResult(
    name: newFileName,
    location: '$directory/$newFileName',
  );

  @override
  String describeDirectory(
    String? directory, {
    String? label,
    required String defaultDescription,
  }) => label ?? directory ?? defaultDescription;
}

class _AvoidPostingStubAdapter implements HttpClientAdapter {
  _AvoidPostingStubAdapter({this.detailsByArtist = const {}});

  final Map<String, List<Map<String, dynamic>>> detailsByArtist;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    if (path.endsWith('/upload_limit.json')) {
      return _json({
        'base_upload_limit': 10,
        'upload_limit': 10,
        'can_upload_free': false,
      });
    }
    if (path.endsWith('/avoid_postings.json')) {
      final artist =
          options.uri.queryParameters['search[artist_name]'] ?? '';
      return _json(detailsByArtist[artist] ?? const []);
    }
    return _json(const []);
  }

  ResponseBody _json(Object body, {int statusCode = 200}) {
    return ResponseBody.fromString(
      jsonEncode(body),
      statusCode,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<TagDatabaseRepository> _buildSeededTagRepo(
  SharedPreferences prefs,
  Directory tempDir,
) async {
  const tagsCsv =
      'id,name,category,post_count,created_at,updated_at,is_locked\n'
      '1,fox,5,150000,2020-01-01,2026-01-01,f\n'
      '2,solo,0,250000,2020-01-01,2026-01-01,f\n'
      '3,cond_artist,1,20,2020-01-01,2026-01-01,f\n'
      '4,banned_artist,1,0,2020-01-01,2026-01-01,f\n';
  const aliasesCsv =
      'id,antecedent_name,consequent_name,created_at,status,forum_post_id,forum_topic_id,reason,updated_at,creator_id,approver_id,post_count,down_votes,meh_votes,up_votes\n'
      '1,banned_alias,banned_artist,2020-01-01,active,1,1,alias,2020-01-02,1,1,0,0,0,0\n';
  const implicationsCsv =
      'id,antecedent_name,consequent_name,created_at,status,forum_post_id,forum_topic_id,reason,updated_at,approver_id,creator_id,descendant_names,down_votes,meh_votes,up_votes\n'
      '1,banned_artist,avoid_posting,,active,,,dnp,,,1,{avoid_posting},0,0,0\n'
      '2,cond_artist,conditional_dnp,,active,,,cond,,,1,{conditional_dnp},0,0,0\n';

  final exports = [
    DbExportEntry(
      name: 'tags',
      fileName: 'tags.csv.gz',
      fileSize: 100,
      checksum: 'c_tags',
      updatedAt: DateTime.utc(2026, 11, 21, 4, 0),
      url: 'https://e926.net/db_export/tags.csv.gz',
    ),
    DbExportEntry(
      name: 'tag_aliases',
      fileName: 'tag_aliases.csv.gz',
      fileSize: 50,
      checksum: 'c_aliases',
      updatedAt: DateTime.utc(2026, 11, 21, 4, 0),
      url: 'https://e926.net/db_export/tag_aliases.csv.gz',
    ),
    DbExportEntry(
      name: 'tag_implications',
      fileName: 'tag_implications.csv.gz',
      fileSize: 50,
      checksum: 'c_imp',
      updatedAt: DateTime.utc(2026, 11, 21, 4, 0),
      url: 'https://e926.net/db_export/tag_implications.csv.gz',
    ),
  ];

  final repo = TagDatabaseRepository(
    prefs: prefs,
    fetchExports: (_) async => exports,
    baseDirectoryProvider: () async => tempDir,
    buildDatabase: TagDatabase.buildFromGzipFiles,
    downloadFile: (url, savePath, onProgress) async {
      final csv = url.contains('implications')
          ? implicationsCsv
          : (url.contains('aliases') ? aliasesCsv : tagsCsv);
      await File(savePath).writeAsBytes(gzip.encode(utf8.encode(csv)));
      onProgress(100, 100);
    },
  );
  await repo.initialize();
  await repo.syncNow();
  return repo;
}

void main() {
  test('removeTagsFromText strips matching tokens case-insensitively and preserves lines', () {
    const raw = 'Fox BANNED_ARTIST solo\nforest banned_alias';
    expect(
      removeTagsFromText(raw, ['banned_artist', 'banned_alias']),
      'Fox solo\nforest',
    );
    expect(removeTagsFromText('banned_artist', ['banned_artist']), '');
  });

  test('E621ApiClient.fetchAvoidPostingDetails strips DText links and skips inactive rows', () async {
    final dio = Dio()
      ..httpClientAdapter = _AvoidPostingStubAdapter(
        detailsByArtist: {
          'cond_artist': [
            {
              'id': 1,
              'is_active': false,
              'details': 'Old inactive rule',
            },
            {
              'id': 2,
              'is_active': true,
              'details':
                  'Only the "artist":/users/1765133 or [b]commissioners[/b] may upload.',
            },
          ],
        },
      );
    final api = E621ApiClient(
      dio: dio,
      rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
    );
    final account = SiteAccount(
      id: 'acc1',
      host: 'https://e926.net',
      username: 'tester',
      apiKey: 'secret',
    );

    final details = await api.fetchAvoidPostingDetails(
      account: account,
      artistName: 'cond_artist',
    );
    expect(details, 'Only the artist or commissioners may upload.');
  });

  testWidgets(
    'Single upload warns on conditional DNP, blocks on strict Avoid Posting (including aliases), and unblocks on Remove',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final tempDir = Directory.systemTemp.createTempSync('e305_dnp_ui_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final tagRepo = (await tester.runAsync(
        () => _buildSeededTagRepo(prefs, tempDir),
      ))!;
      addTearDown(tagRepo.dispose);

      final accountRepo = AccountRepository(prefs);
      await accountRepo.load();
      await accountRepo.saveAndActivate(
        host: 'https://e926.net',
        username: 'uploader',
        apiKey: 'secret_key',
      );
      final settingsRepo = SettingsRepository(prefs);
      await settingsRepo.load();
      await settingsRepo.setHasAcknowledgedUploadGuidelines(true);

      final dio = Dio()
        ..httpClientAdapter = _AvoidPostingStubAdapter(
          detailsByArtist: {
            'cond_artist': [
              {
                'id': 99,
                'is_active': true,
                'details': 'Only safe content is allowed to be posted',
              },
            ],
          },
        );
      final api = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      final storage = _FakeStorage(
        pickedFiles: const [
          PickedMediaFile(
            path: '/tmp/sample.png',
            name: 'sample.png',
            sizeBytes: 2048,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: UploadPostScreen(
            accountRepository: accountRepo,
            apiClient: api,
            storageService: storage,
            settingsRepository: settingsRepo,
            tagDatabaseRepository: tagRepo,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Pick file and select Safe rating.
      await tester.tap(find.byKey(const ValueKey('upload_pick_file_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('upload_rating_s')));
      await tester.pumpAndSettle();

      // 1. Conditional DNP tag: shows warning + live details, upload stays ENABLED.
      await tester.enterText(
        find.byKey(const ValueKey('upload_tags_input')),
        'fox solo cond_artist',
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('upload_avoid_posting_conditional_banner')),
        findsOneWidget,
      );
      expect(
        find.textContaining('Only safe content is allowed to be posted'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('upload_avoid_posting_blocked_banner')),
        findsNothing,
      );
      final submitAfterCond = tester.widget<FilledButton>(
        find.byKey(const ValueKey('upload_submit_button')),
      );
      expect(submitAfterCond.onPressed, isNotNull);

      // 2. Strict Avoid Posting alias: shows blocked banner & DISABLES upload.
      await tester.enterText(
        find.byKey(const ValueKey('upload_tags_input')),
        'fox solo banned_alias',
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('upload_avoid_posting_blocked_banner')),
        findsOneWidget,
      );
      expect(
        find.textContaining('banned_alias → banned_artist'),
        findsOneWidget,
      );
      expect(
        find.textContaining('remove Avoid Posting tag(s)'),
        findsOneWidget,
      );
      final submitAfterStrict = tester.widget<FilledButton>(
        find.byKey(const ValueKey('upload_submit_button')),
      );
      expect(submitAfterStrict.onPressed, isNull);

      // 3. Tapping Remove clears the strict tag and RE-ENABLES upload.
      await tester.ensureVisible(
        find.byKey(const ValueKey('upload_avoid_posting_remove_banned_artist')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('upload_avoid_posting_remove_banned_artist')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('upload_avoid_posting_blocked_banner')),
        findsNothing,
      );
      final submitAfterRemove = tester.widget<FilledButton>(
        find.byKey(const ValueKey('upload_submit_button')),
      );
      expect(submitAfterRemove.onPressed, isNotNull);
    },
  );

  testWidgets(
    'Batch upload blocks the entire batch when any post has a strict Avoid Posting tag and unblocks once removed',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final tempDir = Directory.systemTemp.createTempSync('e305_dnp_batch_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final tagRepo = (await tester.runAsync(
        () => _buildSeededTagRepo(prefs, tempDir),
      ))!;
      addTearDown(tagRepo.dispose);

      final accountRepo = AccountRepository(prefs);
      await accountRepo.load();
      await accountRepo.saveAndActivate(
        host: 'https://e926.net',
        username: 'uploader',
        apiKey: 'secret_key',
      );
      final settingsRepo = SettingsRepository(prefs);
      await settingsRepo.load();
      await settingsRepo.setHasAcknowledgedUploadGuidelines(true);

      final dio = Dio()..httpClientAdapter = _AvoidPostingStubAdapter();
      final api = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      final storage = _FakeStorage(
        pickedFiles: const [
          PickedMediaFile(
            path: '/tmp/page_1.png',
            name: 'page_1.png',
            sizeBytes: 1024,
          ),
          PickedMediaFile(
            path: '/tmp/page_2.png',
            name: 'page_2.png',
            sizeBytes: 1024,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: UploadPostScreen(
            accountRepository: accountRepo,
            apiClient: api,
            storageService: storage,
            settingsRepository: settingsRepo,
            tagDatabaseRepository: tagRepo,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to Batch / Pool tab.
      await tester.tap(find.text('Batch / Pool'));
      await tester.pumpAndSettle();

      // Add 2 files, pick shared Safe rating, and enter clean + conditional shared tags.
      await tester.ensureVisible(
        find.byKey(const ValueKey('batch_add_files_button')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('batch_add_files_button')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const ValueKey('batch_shared_rating_s')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('batch_shared_rating_s')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('batch_shared_tags_input')),
        'fox solo cond_artist',
      );
      await tester.pumpAndSettle();

      // Conditional DNP warns but allows batch upload.
      expect(
        find.byKey(
          const ValueKey('batch_shared_avoid_posting_conditional_banner'),
        ),
        findsOneWidget,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('batch_submit_button')),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('batch_submit_button')),
            )
            .onPressed,
        isNotNull,
      );

      // Expand Post #2 and add a strict Avoid Posting tag only to Post #2.
      await tester.ensureVisible(
        find.byKey(const ValueKey('batch_item_expand_1')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('batch_item_expand_1')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const ValueKey('batch_item_tags_1')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('batch_item_tags_1')),
        'banned_artist',
      );
      await tester.pumpAndSettle();

      // Whole batch is blocked and summary banner identifies Post #2.
      expect(
        find.byKey(const ValueKey('batch_item_dnp_blocked_1')),
        findsOneWidget,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('batch_avoid_posting_summary_banner')),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Post #2'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('batch_submit_button')),
            )
            .onPressed,
        isNull,
      );

      // Tap Remove on Post #2's blocked tag -> whole batch unblocks!
      await tester.ensureVisible(
        find.byKey(
          const ValueKey('batch_item_1_avoid_posting_remove_banned_artist'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(
          const ValueKey('batch_item_1_avoid_posting_remove_banned_artist'),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('batch_avoid_posting_summary_banner')),
        findsNothing,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('batch_submit_button')),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('batch_submit_button')),
            )
            .onPressed,
        isNotNull,
      );
    },
  );
}
