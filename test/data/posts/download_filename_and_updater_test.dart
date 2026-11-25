import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/posts/download_filename_template.dart';
import 'package:e305/data/posts/download_metadata_updater.dart';
import 'package:e305/data/posts/download_record_store.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/posts/post_downloader.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/data/storage/app_storage_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _BytesDownloadAdapter implements HttpClientAdapter {
  _BytesDownloadAdapter(this.payload);

  final List<int> payload;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromBytes(
      payload,
      200,
      headers: {
        Headers.contentLengthHeader: ['${payload.length}'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _StubPostsAdapter implements HttpClientAdapter {
  _StubPostsAdapter(this.handler);

  final dynamic Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final body = handler(options);
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

PostDetail _buildSampleDetail({
  int id = 4005902,
  List<String> artists = const ['artist_one', 'collab_artist'],
  List<String> characters = const ['kiba', 'milo'],
  List<String> species = const ['fox'],
  int scoreTotal = 420,
  int favCount = 88,
  bool isFavorited = true,
  double? duration,
  String fileExt = 'png',
}) {
  return PostDetail(
    id: id,
    createdAt: DateTime.utc(2026, 4, 18, 14, 30, 5),
    updatedAt: DateTime.utc(2026, 4, 19, 9, 0, 0),
    rating: 's',
    fileExt: fileExt,
    width: 1920,
    height: 1080,
    fileSize: 2450120,
    md5: 'a1b2c3d4e5f6',
    duration: duration,
    previewUrl: null,
    previewWebp: null,
    sampleUrl: null,
    fileUrl: 'https://static1.e926.net/data/$id.$fileExt',
    videoAlternates: const [],
    scoreUp: 432,
    scoreDown: -12,
    scoreTotal: scoreTotal,
    favCount: favCount,
    isFavorited: isFavorited,
    ourScore: 1,
    uploaderId: 12345,
    uploaderName: 'otter_uploader',
    parentId: 4005100,
    childIds: const [],
    hasActiveChildren: false,
    poolIds: const [7742, 8100],
    tagsByCategory: {
      if (artists.isNotEmpty) PostTagCategory.artist: artists,
      PostTagCategory.contributor: const ['colorist_pro'],
      PostTagCategory.copyright: const ['original_series'],
      if (characters.isNotEmpty) PostTagCategory.character: characters,
      if (species.isNotEmpty) PostTagCategory.species: species,
      PostTagCategory.general: const ['solo', 'forest'],
      PostTagCategory.meta: const ['hi_res'],
      PostTagCategory.lore: const ['starlight_world'],
    },
    sources: const [],
    isPending: false,
    isFlagged: false,
    isDeleted: false,
    isRatingLocked: false,
    isNoteLocked: false,
    isStatusLocked: false,
  );
}

void main() {
  group('formatPostDownloadFileName', () {
    test('supports every identity, tag, stat, media, and date token', () {
      final detail = _buildSampleDetail(duration: 12.4, fileExt: 'webm');
      final summary = detail.toSummary();

      expect(
        formatPostDownloadFileName(
          template:
              '{site}_{id}_{md5}_{uploader}_{uploader_id}_{parent_id}_{pool}_{pools}',
          summary: summary,
          detail: detail,
          siteName: 'https://e621.net',
        ),
        'e621_4005902_a1b2c3d4e5f6_otter_uploader_12345_4005100_7742_7742_8100.webm',
      );

      expect(
        formatPostDownloadFileName(
          template:
              '{artist}-{artists}-{character}-{characters}-{species}-{copyright}-{contributor}-{general}-{meta}-{lore}',
          summary: summary,
          detail: detail,
        ),
        'artist_one-artist_one_collab_artist-kiba-kiba_milo-fox-original_series-colorist_pro-solo_forest-hi_res-starlight_world.webm',
      );

      expect(
        formatPostDownloadFileName(
          template:
              '{rating}_{rating_full}_s{score}_u{score_up}_d{score_down}_f{fav_count}_{favorited}',
          summary: summary,
          detail: detail,
        ),
        's_safe_s420_u432_d-12_f88_fav.webm',
      );

      expect(
        formatPostDownloadFileName(
          template:
              '{width}x{height}_{dimensions}_{file_size}_{duration}_{date}_{datetime}_{year}_{month}_{day}.{ext}',
          summary: summary,
          detail: detail,
        ),
        '1920x1080_1920x1080_2450120_12s_2026-04-18_2026-04-18_14-30-05_2026_04_18.webm',
      );
    });

    test('accepts angle-bracket syntax and friendly aliases like <artist name>-<id>', () {
      final detail = _buildSampleDetail();
      final name = formatPostDownloadFileName(
        template: '<artist name>-<id>_<favorites>',
        summary: detail.toSummary(),
        detail: detail,
      );
      expect(name, 'artist_one-4005902_88.png');
    });

    test('cleans empty optional tokens and illegal characters cleanly', () {
      final detail = _buildSampleDetail(
        artists: const ['artist/bad:name*1'],
        characters: const [],
        isFavorited: false,
      );
      final name = formatPostDownloadFileName(
        template: '{artist}-{character}-{favorited}-{id}',
        summary: detail.toSummary(),
        detail: detail,
      );
      expect(name, 'artist_bad_name_1-4005902.png');
    });

    test('uses e305_{artist}_{id} as default template and includes Artist folder preset', () {
      expect(defaultDownloadFilenameTemplate, 'e305_{artist}_{id}');
      expect(
        sampleDownloadFilenamePreview(defaultDownloadFilenameTemplate),
        'e305_artist_one_4005902.png',
      );

      final artistFolderPreset = downloadFilenamePresets.firstWhere(
        (p) => p.label == 'Artist folder',
      );
      expect(artistFolderPreset.template, '{artist}/e305_{artist}_{id}');
      expect(
        sampleDownloadFilenamePreview(artistFolderPreset.template),
        'artist_one/e305_artist_one_4005902.png',
      );
    });

    test('supports / and \\ subfolder separators while preventing path traversal', () {
      final detail = _buildSampleDetail(
        artists: const ['artist/bad:name'],
        characters: const [],
      );
      final summary = detail.toSummary();

      expect(
        formatPostDownloadFileName(
          template: '{artist}/e305_{artist}_{id}',
          summary: summary,
          detail: detail,
        ),
        'artist_bad_name/e305_artist_bad_name_4005902.png',
      );

      expect(
        formatPostDownloadFileName(
          template: r'{rating}\{character}\{artist}\e305_{artist}_{id}',
          summary: summary,
          detail: detail,
        ),
        's/artist_bad_name/e305_artist_bad_name_4005902.png',
      );

      // Traversal segments (., ..) and empty segments are stripped.
      expect(
        formatPostDownloadFileName(
          template: '../{rating}/./../../{artist}//e305_{id}',
          summary: summary,
          detail: detail,
        ),
        's/artist_bad_name/e305_4005902.png',
      );
      expect(
        formatPostDownloadFileName(
          template: '../../..',
          summary: summary,
          detail: detail,
        ),
        'e305_4005902.png',
      );

      // {ext} used as a directory segment still appends .ext to the filename.
      expect(
        formatPostDownloadFileName(
          template: '{ext}/e305_{artist}_{id}',
          summary: summary,
          detail: detail,
        ),
        'png/e305_artist_bad_name_4005902.png',
      );

      final split = splitDownloadRelativePath(
        r'../s\artist_one\.\e305_artist_one_4005902.png',
      );
      expect(split.directories, ['s', 'artist_one']);
      expect(split.fileName, 'e305_artist_one_4005902.png');
    });

    test('extractPostIdFromFileName handles default, custom, and subfolder paths', () {
      expect(extractPostIdFromFileName('e305_4005902_artist.png'), 4005902);
      expect(extractPostIdFromFileName('e305_artist_one_4005902.png'), 4005902);
      expect(
        extractPostIdFromFileName('artist_one/e305_artist_one_4005902.png'),
        4005902,
      );
      expect(
        extractPostIdFromFileName('2026/7742/artist_one-4005902.png'),
        4005902,
      );
      expect(extractPostIdFromFileName('artist_one-4005902.png'), 4005902);
      expect(
        extractPostIdFromFileName('2026-04-18_1920x1080_s420_f88_4005902.webm'),
        4005902,
      );
      expect(extractPostIdFromFileName('random_wallpaper.png'), isNull);
    });
  });

  group('Custom download directory & DownloadMetadataUpdater', () {
    late Directory tempRoot;
    late SharedPreferences prefs;
    late AccountRepository accountRepository;
    late SettingsRepository settingsRepository;
    late DownloadRecordStore recordStore;
    late DefaultAppStorageService storageService;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('e305_dl_meta_test_');
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      accountRepository = AccountRepository(prefs);
      await accountRepository.load();
      await accountRepository.saveAndActivate(host: 'https://e926.net');
      settingsRepository = SettingsRepository(prefs);
      await settingsRepository.load();
      recordStore = DownloadRecordStore.inMemory();
      await recordStore.open();
      storageService = DefaultAppStorageService(
        platformOverride: TargetPlatform.linux,
        documentsDirResolver: () async => tempRoot,
      );
    });

    tearDown(() async {
      recordStore.close();
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('saves downloads to custom directory with custom filename template and records index', () async {
      final customDir = Directory('${tempRoot.path}/my_custom_art');
      await settingsRepository.setDownloadDirectory(customDir.path);
      await settingsRepository.setDownloadFilenameTemplate(
        '{artist}-{id}_s{score}_f{fav_count}',
      );

      final dio = Dio()..httpClientAdapter = _BytesDownloadAdapter([1, 2, 3, 4]);
      final downloader = DefaultPostDownloadService(
        dio: dio,
        platformOverride: TargetPlatform.android,
        settingsRepository: settingsRepository,
        accountRepository: accountRepository,
        storageService: storageService,
        downloadRecordStore: recordStore,
      );

      final detail = _buildSampleDetail(
        id: 5001234,
        artists: const ['silver_fox'],
        scoreTotal: 99,
        favCount: 45,
      );
      final result = await downloader.downloadPost(
        summary: detail.toSummary(),
        detail: detail,
      );

      expect(result.fileName, 'silver_fox-5001234_s99_f45.png');
      final savedFile = File('${customDir.path}/${result.fileName}');
      expect(await savedFile.exists(), isTrue);
      expect(await savedFile.readAsBytes(), [1, 2, 3, 4]);

      final trackedId = await recordStore.findPostId(
        directory: customDir.path,
        fileLocation: savedFile.path,
        fileName: result.fileName,
      );
      expect(trackedId, 5001234);
    });

    test('updates downloaded filenames with fresh tags, favorites, and score from API', () async {
      final customDir = Directory('${tempRoot.path}/downloads_to_refresh');
      await customDir.create(recursive: true);
      await settingsRepository.setDownloadDirectory(customDir.path);
      await settingsRepository.setDownloadFilenameTemplate(
        '{artist}-{id}_s{score}_f{fav_count}_{favorited}',
      );

      // File 1: discovered by filename post ID (not in record store).
      final file1 = File('${customDir.path}/old_artist-5001001_s10_f2.png');
      await file1.writeAsBytes([10, 20, 30]);

      // File 2: filename has NO post ID (e.g. saved with {md5}), discovered via DownloadRecordStore!
      final file2 = File('${customDir.path}/deadbeefcafebabe.jpg');
      await file2.writeAsBytes([40, 50, 60]);
      await recordStore.recordDownload(
        directory: customDir.path,
        fileLocation: file2.path,
        fileName: 'deadbeefcafebabe.jpg',
        postId: 5001002,
      );

      // File 3: already up to date -> counted as unchanged.
      final file3 = File('${customDir.path}/steady_artist-5001003_s50_f20.png');
      await file3.writeAsBytes([70, 80]);

      final apiDio = Dio()
        ..httpClientAdapter = _StubPostsAdapter((options) {
          expect(options.queryParameters['mode'], 'extended');
          return [
            {
              'id': 5001001,
              'rating': 's',
              'files': {
                'meta': {'ext': 'png'},
                'original': {'width': 800, 'height': 600},
              },
              'stats': {
                'score': {'total': 350, 'up': 360, 'down': -10},
                'favorites': 125,
                'is_favorited': true,
              },
              'tags': {
                'artist': ['renamed_artist'],
                'general': ['solo'],
              },
            },
            {
              'id': 5001002,
              'rating': 'q',
              'files': {
                'meta': {'ext': 'jpg'},
                'original': {'width': 1200, 'height': 900},
              },
              'stats': {
                'score': {'total': 80, 'up': 85, 'down': -5},
                'favorites': 42,
                'is_favorited': false,
              },
              'tags': {
                'artist': ['second_artist'],
                'character': ['hero'],
              },
            },
            {
              'id': 5001003,
              'rating': 's',
              'files': {
                'meta': {'ext': 'png'},
                'original': {'width': 600, 'height': 600},
              },
              'stats': {
                'score': {'total': 50, 'up': 50, 'down': 0},
                'favorites': 20,
                'is_favorited': false,
              },
              'tags': {
                'artist': ['steady_artist'],
              },
            },
          ];
        });

      final apiClient = E621ApiClient(
        dio: apiDio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      final updater = DownloadMetadataUpdater(
        accountRepository: accountRepository,
        settingsRepository: settingsRepository,
        apiClient: apiClient,
        storageService: storageService,
        downloadRecordStore: recordStore,
        platformOverride: TargetPlatform.linux,
      );

      final result = await updater.updateDownloadedFilenames();
      expect(result.totalScanned, 3);
      expect(result.matchedPosts, 3);
      expect(result.renamed, 2);
      expect(result.unchanged, 1);
      expect(result.failed, 0);

      expect(
        await File('${customDir.path}/renamed_artist-5001001_s350_f125_fav.png')
            .exists(),
        isTrue,
      );
      expect(await file1.exists(), isFalse);

      final renamedFile2 = File(
        '${customDir.path}/second_artist-5001002_s80_f42.jpg',
      );
      expect(await renamedFile2.exists(), isTrue);
      expect(await file2.exists(), isFalse);
      // Record store updated to point to the renamed file.
      expect(
        await recordStore.findPostId(
          directory: customDir.path,
          fileLocation: renamedFile2.path,
          fileName: 'second_artist-5001002_s80_f42.jpg',
        ),
        5001002,
      );
    });

    test('creates nested subfolders on download and relocates files across subfolders on metadata update', () async {
      final customDir = Directory('${tempRoot.path}/subfolders_art');
      await settingsRepository.setDownloadDirectory(customDir.path);
      await settingsRepository.setDownloadFilenameTemplate(
        '{rating}/{artist}/e305_{artist}_{id}',
      );

      final dlDio = Dio()..httpClientAdapter = _BytesDownloadAdapter([7, 8, 9]);
      final downloader = DefaultPostDownloadService(
        dio: dlDio,
        platformOverride: TargetPlatform.linux,
        settingsRepository: settingsRepository,
        accountRepository: accountRepository,
        storageService: storageService,
        downloadRecordStore: recordStore,
      );

      final detail = _buildSampleDetail(
        id: 6001234,
        artists: const ['old_artist'],
      );
      final dlResult = await downloader.downloadPost(
        summary: detail.toSummary(),
        detail: detail,
      );

      expect(dlResult.fileName, 's/old_artist/e305_old_artist_6001234.png');
      final originalFile = File(
        '${customDir.path}/s/old_artist/e305_old_artist_6001234.png',
      );
      expect(await originalFile.exists(), isTrue);
      expect(await originalFile.readAsBytes(), [7, 8, 9]);

      // Now API reports an updated artist and rating -> updater moves the file
      // into the new subfolder and cleans up the empty old subfolder.
      final apiDio = Dio()
        ..httpClientAdapter = _StubPostsAdapter((_) => [
              {
                'id': 6001234,
                'rating': 'q',
                'files': {
                  'meta': {'ext': 'png'},
                  'original': {'width': 1920, 'height': 1080},
                },
                'stats': {
                  'score': {'total': 500, 'up': 505, 'down': -5},
                  'favorites': 200,
                  'is_favorited': true,
                },
                'tags': {
                  'artist': ['fresh_artist'],
                },
              },
            ]);
      final apiClient = E621ApiClient(
        dio: apiDio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      final updater = DownloadMetadataUpdater(
        accountRepository: accountRepository,
        settingsRepository: settingsRepository,
        apiClient: apiClient,
        storageService: storageService,
        downloadRecordStore: recordStore,
        platformOverride: TargetPlatform.linux,
      );

      final updateResult = await updater.updateDownloadedFilenames();
      expect(updateResult.totalScanned, 1);
      expect(updateResult.matchedPosts, 1);
      expect(updateResult.renamed, 1);
      expect(updateResult.failed, 0);

      final movedFile = File(
        '${customDir.path}/q/fresh_artist/e305_fresh_artist_6001234.png',
      );
      expect(await movedFile.exists(), isTrue);
      expect(await originalFile.exists(), isFalse);
      expect(await Directory('${customDir.path}/s/old_artist').exists(), isFalse);
      expect(
        await recordStore.findPostId(
          directory: customDir.path,
          fileLocation: movedFile.path,
          fileName: 'q/fresh_artist/e305_fresh_artist_6001234.png',
        ),
        6001234,
      );
    });
  });
}
