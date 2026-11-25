import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/cache/image_cache_service.dart';
import 'package:e305/data/feed/feed_models.dart';
import 'package:e305/data/feed/feed_query_planner.dart';
import 'package:e305/data/posts/download_filename_template.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/posts/post_downloader.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/tags/tag_database_repository.dart';
import 'package:e305/ui/social/news_and_mascots_screens.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);

  @override
  void close({bool force = false}) {}
}

PostSummary _post({required int id, required String? fileUrl}) => PostSummary(
  id: id,
  fileExt: 'png',
  width: 100,
  height: 100,
  duration: null,
  previewUrl: null,
  previewWebp: null,
  sampleUrl: null,
  fileUrl: fileUrl,
  score: 1,
  favCount: 1,
  isFavorited: false,
  rating: 's',
);

void main() {
  group('Filename & Path Security', () {
    test('neutralizes Windows reserved device names in filenames and split paths', () {
      final summary = _post(id: 1, fileUrl: 'https://static1.e926.net/data/1.png');
      final detail = PostDetail(
        id: 1,
        createdAt: DateTime.utc(2026, 1, 1),
        updatedAt: null,
        rating: 's',
        fileExt: 'png',
        width: 100,
        height: 100,
        fileSize: 1024,
        md5: 'a1b2c3d4e5f60718293a4b5c6d7e8f90',
        duration: null,
        previewUrl: null,
        previewWebp: null,
        sampleUrl: null,
        fileUrl: 'https://static1.e926.net/data/1.png',
        videoAlternates: const [],
        scoreUp: 1,
        scoreDown: 0,
        scoreTotal: 1,
        favCount: 1,
        isFavorited: false,
        ourScore: 0,
        uploaderId: 1,
        uploaderName: 'u',
        parentId: null,
        childIds: const [],
        hasActiveChildren: false,
        poolIds: const [],
        tagsByCategory: const {
          PostTagCategory.artist: ['CON'],
        },
        sources: const [],
        isPending: false,
        isFlagged: false,
        isDeleted: false,
        isRatingLocked: false,
        isNoteLocked: false,
        isStatusLocked: false,
      );
      final single = formatPostDownloadFileName(
        template: '{artist}',
        summary: summary,
        detail: detail,
      );
      expect(single, '_CON.png');

      final split = splitDownloadRelativePath('NUL/COM1/LPT9.png');
      expect(split.directories, ['_NUL', '_COM1']);
      expect(split.fileName, '_LPT9.png');
    });
  });

  group('Downloader, ImageCache & TagDatabase URL/Checksum Security', () {
    test('DefaultPostDownloadService rejects file:// and remote http:// URLs', () async {
      final tmp = Directory.systemTemp.createTempSync('e305_dl_sec_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final downloader = DefaultPostDownloadService(
        dio: Dio()
          ..httpClientAdapter = _StubAdapter(
            (_) async => ResponseBody.fromString('ok', 200),
          ),
        downloadsDirResolver: () async => tmp,
        documentsDirResolver: () async => tmp,
        tempDirResolver: () async => tmp,
      );

      await expectLater(
        () => downloader.downloadPost(
          summary: _post(id: 10, fileUrl: 'file:///etc/passwd'),
        ),
        throwsA(isA<ApiException>()),
      );
      await expectLater(
        () => downloader.downloadPost(
          summary: _post(id: 11, fileUrl: 'http://static1.e621.net/data/11.png'),
        ),
        throwsA(isA<ApiException>()),
      );
    });

    test('ImageCacheService rejects file:// and remote http:// URLs', () async {
      final cache = ImageCacheService();
      await expectLater(
        () => cache.getImageBytes('file:///etc/passwd'),
        throwsFormatException,
      );
      await expectLater(
        () => cache.getImageBytes('http://example.com/image.png'),
        throwsFormatException,
      );
    });

    test('TagDatabaseRepository rejects remote http:// export URLs and SHA-256 mismatches', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final tmp = Directory.systemTemp.createTempSync('e305_tagdb_sec_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final badUrlRepo = TagDatabaseRepository(
        prefs: prefs,
        baseDirectoryProvider: () async => tmp,
        fetchExports: (_) async => [
          DbExportEntry(
            name: 'tags',
            fileName: 'tags.csv.gz',
            fileSize: 10,
            checksum: 'placeholder',
            updatedAt: DateTime.utc(2026, 1, 1),
            url: 'http://e926.net/db_export/tags.csv.gz',
          ),
        ],
        downloadFile: (url, savePath, onProgress) async {
          File(savePath).writeAsBytesSync(gzip.encode(utf8.encode('id,name,category,post_count,created_at,updated_at,is_locked\n')));
        },
      );
      expect(await badUrlRepo.syncNow(), isFalse);
      expect(badUrlRepo.state.status, TagSyncStatus.error);
      badUrlRepo.dispose();

      final badHashRepo = TagDatabaseRepository(
        prefs: prefs,
        baseDirectoryProvider: () async => tmp,
        fetchExports: (_) async => [
          DbExportEntry(
            name: 'tags',
            fileName: 'tags.csv.gz',
            fileSize: 10,
            checksum:
                '0000000000000000000000000000000000000000000000000000000000000000',
            updatedAt: DateTime.utc(2026, 1, 1),
            url: 'https://e926.net/db_export/tags.csv.gz',
          ),
        ],
        downloadFile: (url, savePath, onProgress) async {
          File(savePath).writeAsBytesSync(gzip.encode(utf8.encode('1,fox,5,1,2020,2020,f\n')));
        },
      );
      expect(await badHashRepo.syncNow(), isFalse);
      expect(badHashRepo.state.errorMessage, contains('SHA-256 checksum mismatch'));
      badHashRepo.dispose();
    });
  });

  group('FeedQueryPlanner Safe Mode Hygiene', () {
    test('strips ~rating:e and (rating:e) tokens when safeOnly is true', () {
      const planner = FeedQueryPlanner();
      final e926Account = SiteAccount(id: 'acc_s', host: 'https://e926.net');
      final profile = FeedProfile(
        accountId: 'acc_s',
        topTags: const [
          FeedTopTag(name: 'fox', weight: 10, category: PostTagCategory.species),
        ],
        tagWeights: const {'fox': 10},
        tagCategories: const {'fox': PostTagCategory.species},
        cooccurrence: const {},
        negativeTags: const {},
        positivePostCount: 5,
        isColdStart: false,
        safeModeEnabled: true,
      );

      final plan = planner.plan(
        profile: profile,
        account: e926Account,
        page: 1,
        limit: 40,
        queryFilter: '~rating:e (rating:q) rating:e',
      );
      for (final arm in plan.arms) {
        expect(arm.tagsParam, isNot(contains('rating:e')));
        expect(arm.tagsParam, isNot(contains('rating:q')));
        expect(arm.tagsParam, contains('rating:s'));
      }
    });
  });

  group('UI External URL Scheme Guards', () {
    testWidgets('MascotsScreen ignores javascript: artist URLs and allows https://', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accountRepo = AccountRepository(prefs);
      await accountRepo.load();
      await accountRepo.saveAndActivate(host: 'https://e926.net');

      final dio = Dio()
        ..httpClientAdapter = _StubAdapter((options) async {
          if (options.uri.path.endsWith('/mascots.json')) {
            return ResponseBody.fromString(
              jsonEncode([
                {
                  'id': 1,
                  'display_name': 'Unsafe Mascot',
                  'background_color': '#012e56',
                  'artist_url': 'javascript:alert(1)',
                  'artist_name': 'bad_actor',
                  'available_on': ['e926'],
                  'active': true,
                },
                {
                  'id': 2,
                  'display_name': 'Safe Mascot',
                  'background_color': '#012e56',
                  'artist_url': 'https://e926.net/users/1',
                  'artist_name': 'good_artist',
                  'available_on': ['e926'],
                  'active': true,
                },
              ]),
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json; charset=utf-8'],
              },
            );
          }
          return ResponseBody.fromString('[]', 200);
        });
      final apiClient = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      );
      final opened = <Uri>[];
      final tinyPng = Uint8List.fromList(const <int>[
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
        0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89,
        0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41, 0x54,
        0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00, 0x05, 0x00, 0x01,
        0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00,
        0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
      ]);
      final imageCache = ImageCacheService(
        fetcher: (_, _, _) async => tinyPng,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: MascotsScreen(
            accountRepository: accountRepo,
            apiClient: apiClient,
            imageCacheService: imageCache,
            onOpenUrl: (uri) async {
              opened.add(uri);
              return true;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('bad_actor'));
      await tester.pump();
      expect(opened, isEmpty);

      await tester.tap(find.text('good_artist'));
      await tester.pump();
      expect(opened, [Uri.parse('https://e926.net/users/1')]);
    });
  });
}
