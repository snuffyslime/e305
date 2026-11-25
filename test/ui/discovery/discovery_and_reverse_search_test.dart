import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/cache/image_cache_service.dart';
import 'package:e305/data/discovery/discovery_api.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/storage/app_storage_service.dart';
import 'package:e305/ui/discovery/reverse_image_search_screen.dart';
import 'package:e305/ui/post_viewer/similar_posts_carousel.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Valid 1x1 transparent PNG so [CachedPostImage] decodes cleanly offline.
final Uint8List _kTransparentPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

Map<String, dynamic> _thumbnailPostJson(
  int id, {
  String rating = 's',
  int score = 42,
  int favCount = 19,
  int width = 1200,
  int height = 900,
  String ext = 'png',
}) => {
  'id': id,
  'created_at': '2026-11-01T12:00:00.000Z',
  'md5': id.toString().padLeft(32, 'a'),
  'file_ext': ext,
  'width': width,
  'height': height,
  'size': 245000,
  'duration': null,
  'preview_url': 'https://static1.e621.net/data/preview/$id.jpg',
  'preview_webp': 'https://static1.e621.net/data/preview/$id.webp',
  'sample_url': 'https://static1.e621.net/data/sample/$id.jpg',
  'file_url': 'https://static1.e621.net/data/$id.$ext',
  'preview_width': 150,
  'preview_height': 112,
  'uploader_id': 7,
  'uploader': 'tester',
  'score': score,
  'fav_count': favCount,
  'is_favorited': false,
  'vote': 0,
  'comment_count': 2,
  'flags': '',
  'pools': '',
  'rating': rating,
  'tags': 'fox solo',
};

Map<String, dynamic> _basicPostJson(
  int id, {
  String rating = 's',
  int score = 75,
  int favCount = 120,
  int width = 1920,
  int height = 1080,
  String ext = 'jpg',
}) => {
  'id': id,
  'created_at': '2026-11-02T10:00:00.000Z',
  'updated_at': '2026-11-02T10:00:00.000Z',
  'change_seq': 10,
  'files': {
    'meta': {
      'md5': id.toString().padLeft(32, 'b'),
      'ext': ext,
      'size': 512000,
      'duration': null,
      'has_sample': true,
    },
    'original': {
      'width': width,
      'height': height,
      'url': 'https://static1.e621.net/data/$id.$ext',
    },
    'preview': {
      'width': 150,
      'height': 84,
      'jpg': 'https://static1.e621.net/data/preview/$id.jpg',
      'webp': 'https://static1.e621.net/data/preview/$id.webp',
    },
    'sample': {
      'width': 850,
      'height': 478,
      'jpg': 'https://static1.e621.net/data/sample/$id.jpg',
      'webp': null,
    },
  },
  'uploader_id': 7,
  'uploader_name': 'tester',
  'approver_id': 2,
  'stats': {
    'score': {'up': score + 5, 'down': -5, 'total': score},
    'fav_count': favCount,
    'is_favorited': false,
    'vote': 0,
    'comment_count': 4,
    'hotness': 1.2,
  },
  'flags': {
    'pending': false,
    'flagged': false,
    'note_locked': false,
    'status_locked': false,
    'rating_locked': false,
    'deleted': false,
  },
  'has': {
    'parent': false,
    'children': false,
    'active_children': false,
    'notes': false,
    'sample': true,
  },
  'relationships': {'parent_id': null, 'children': <int>[]},
  'pools': <int>[],
  'rating': rating,
  'locked_tags': <String>[],
  'sources': <String>['https://example.com/art/$id'],
  'description': 'Post #$id description',
  'tags': ['fox', 'solo'],
};

Map<String, dynamic> _extendedPostJson(
  int id, {
  String rating = 's',
  int score = 90,
  int favCount = 150,
}) {
  final base = _basicPostJson(
    id,
    rating: rating,
    score: score,
    favCount: favCount,
  );
  base['tags'] = {
    'general': ['fox', 'solo'],
    'artist': ['cool_artist'],
    'contributor': <String>[],
    'copyright': <String>[],
    'character': <String>[],
    'species': ['canid'],
    'invalid': <String>[],
    'meta': ['hi_res'],
    'lore': <String>[],
  };
  return base;
}

class _RecordedRequest {
  _RecordedRequest({
    required this.method,
    required this.uri,
    required this.bodyText,
  });

  final String method;
  final Uri uri;
  final String bodyText;
}

class _MockDiscoveryAdapter implements HttpClientAdapter {
  final List<_RecordedRequest> requests = [];

  bool failNextArtist = false;
  bool useLegacyIqdb = false;
  bool return404ForMd5 = false;
  bool return404ForRandom = false;
  bool return404ForSeq = false;
  bool returnEmptyIqdb = false;
  bool failCdnDownload = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final chunks = <int>[];
    if (requestStream != null) {
      await for (final chunk in requestStream) {
        chunks.addAll(chunk);
      }
    }
    final bodyText = utf8.decode(chunks, allowMalformed: true);
    requests.add(
      _RecordedRequest(
        method: options.method,
        uri: options.uri,
        bodyText: bodyText,
      ),
    );

    final path = options.uri.path;
    final qp = options.uri.queryParameters;

    if (RegExp(r'/posts/\d+/similar/artist\.json$').hasMatch(path)) {
      if (failNextArtist) {
        failNextArtist = false;
        return ResponseBody.fromString(
          jsonEncode({'message': 'Temporary backend failure'}),
          500,
          headers: {
            Headers.contentTypeHeader: ['application/json; charset=utf-8'],
          },
        );
      }
      final body = {
        'post_id': 500,
        'model_version': 'artist-v2',
        'results': [
          {
            'post_id': 501,
            'score': 0.92,
            'explanation': 'Same artist portfolio',
          },
          {'post_id': 502, 'score': 0.81, 'explanation': null},
        ],
        'post_data': [
          _thumbnailPostJson(502, rating: 'q', score: 18),
          _thumbnailPostJson(501, rating: 's', score: 64),
        ],
      };
      return _jsonResponse(body);
    }

    if (RegExp(r'/posts/\d+/similar/tags\.json$').hasMatch(path)) {
      final body = {
        'post_id': 500,
        'model_version': 'tags-v3',
        'recommendations': [
          {'post_id': 601, 'score': 0.88},
          {'post_id': 602, 'score': 0.74},
        ],
        'posts': [
          _thumbnailPostJson(601, rating: 's', score: 112),
          _thumbnailPostJson(602, rating: 'e', score: 33),
        ],
      };
      return _jsonResponse(body);
    }

    if (path.endsWith('/iqdb_queries.json')) {
      if (returnEmptyIqdb) {
        return _jsonResponse(const <Object>[]);
      }
      if (useLegacyIqdb) {
        final body = [
          {
            'hash': 'legacyhash1',
            'post_id': 701,
            'score': 93.4,
            'post': {
              'posts': {
                'id': 701,
                'score': 55,
                'fav_count': 41,
                'rating': 's',
                'file_ext': 'png',
                'image_width': 1600,
                'image_height': 1200,
                'preview_file_url':
                    'https://static1.e621.net/data/preview/701.jpg',
                'large_file_url':
                    'https://static1.e621.net/data/sample/701.jpg',
                'file_url': 'https://static1.e621.net/data/701.png',
                'is_favorited': true,
                'duration': '12.5',
              },
            },
          },
        ];
        return _jsonResponse(body);
      }

      // Include self post_id (500) plus matches out of score order to verify
      // sorting in DiscoveryApi and self-filtering in SimilarPostsCarousel.
      final body = [
        {
          'hash': 'v2hash2',
          'post_id': 702,
          'score': 78.2,
          'post': _basicPostJson(
            702,
            rating: 'q',
            score: 29,
            favCount: 44,
            width: 1024,
            height: 768,
            ext: 'png',
          ),
        },
        {
          'hash': 'v2hash1',
          'post_id': 701,
          'score': 96.4,
          'post': _basicPostJson(
            701,
            rating: 's',
            score: 88,
            favCount: 210,
            width: 1920,
            height: 1080,
            ext: 'jpg',
          ),
        },
        if (qp['search[post_id]'] == '500')
          {
            'hash': 'selfhash',
            'post_id': 500,
            'score': 100.0,
            'post': _basicPostJson(500, rating: 's', score: 100),
          },
      ];
      return _jsonResponse(body);
    }

    if (path.endsWith('/posts/random.json')) {
      if (return404ForRandom) {
        return _jsonResponse({'message': 'Not found'}, statusCode: 404);
      }
      return _jsonResponse(_extendedPostJson(888, rating: 's', score: 145));
    }

    if (path.endsWith('/posts/count.json')) {
      return _jsonResponse({'count': 142500, 'capped': true});
    }

    if (RegExp(r'/posts/\d+/show_seq\.json$').hasMatch(path)) {
      if (return404ForSeq) {
        return _jsonResponse({'message': 'Not found'}, statusCode: 404);
      }
      final seq = qp['seq'];
      final targetId = seq == 'next' ? 501 : 499;
      return _jsonResponse(_extendedPostJson(targetId, rating: 's', score: 77));
    }

    if (options.uri.host.startsWith('static')) {
      if (failCdnDownload) {
        return _jsonResponse({'message': 'Forbidden'}, statusCode: 403);
      }
      return ResponseBody.fromBytes(
        _kTransparentPng,
        200,
        headers: {
          Headers.contentTypeHeader: ['image/png'],
        },
      );
    }

    if (path.endsWith('/posts.json') && qp.containsKey('md5')) {
      if (return404ForMd5) {
        return _jsonResponse({'message': 'Not found'}, statusCode: 404);
      }
      return _jsonResponse(
        _extendedPostJson(901, rating: 's', score: 310, favCount: 520),
      );
    }

    return _jsonResponse(const <Object>[]);
  }

  ResponseBody _jsonResponse(Object body, {int statusCode = 200}) {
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

class _FakeStorageService implements AppStorageService {
  _FakeStorageService({
    this.fileToPick,
    this.supportsNativeFilePicker = true,
  });

  PickedMediaFile? fileToPick;
  int pickCalls = 0;

  @override
  bool get supportsNativeDirectoryPicker => false;

  @override
  final bool supportsNativeFilePicker;

  @override
  Future<PickedMediaFile?> pickMediaFile() async {
    pickCalls++;
    return fileToPick;
  }

  @override
  Future<List<PickedMediaFile>> pickMediaFiles() async => const [];

  @override
  Future<PickedDirectory?> pickDirectory() async => null;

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

Future<
  ({
    AccountRepository accountRepo,
    E621ApiClient apiClient,
    DiscoveryApi discoveryApi,
    _MockDiscoveryAdapter adapter,
    ImageCacheService imageCache,
  })
>
_buildDeps({String host = 'https://e621.net'}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final accountRepo = AccountRepository(prefs);
  await accountRepo.load();
  await accountRepo.saveAndActivate(
    host: host,
    username: 'tester',
    apiKey: 'secret_key',
  );
  final adapter = _MockDiscoveryAdapter();
  final dio = Dio()..httpClientAdapter = adapter;
  final apiClient = E621ApiClient(
    dio: dio,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
  );
  final discoveryApi = DiscoveryApi(apiClient);
  final imageCache = ImageCacheService(
    fetcher: (url, headers, onProgress) async => _kTransparentPng,
  );
  return (
    accountRepo: accountRepo,
    apiClient: apiClient,
    discoveryApi: discoveryApi,
    adapter: adapter,
    imageCache: imageCache,
  );
}

void main() {
  group('DiscoveryApi', () {
    test(
      'fetchSimilarByArtist parses RecommendedPosts+PostData in recommendation order',
      () async {
        final deps = await _buildDeps();
        final account = deps.accountRepo.activeAccount!;

        final matches = await deps.discoveryApi.fetchSimilarByArtist(
          account: account,
          postId: 500,
          limit: 12,
        );

        expect(deps.adapter.requests, hasLength(1));
        expect(
          deps.adapter.requests.first.uri.path,
          '/posts/500/similar/artist.json',
        );
        expect(deps.adapter.requests.first.uri.queryParameters['limit'], '12');

        expect(matches, hasLength(2));
        expect(matches[0].post.id, 501);
        expect(matches[0].score, 0.92);
        expect(matches[0].similarityPercent, 92);
        expect(matches[0].sourceLabel, 'artist');
        expect(matches[0].explanation, 'Same artist portfolio');
        expect(matches[1].post.id, 502);
        expect(matches[1].score, 0.81);
      },
    );

    test(
      'fetchSimilarByTags parses recommendations + posts variant cleanly',
      () async {
        final deps = await _buildDeps();
        final account = deps.accountRepo.activeAccount!;

        final matches = await deps.discoveryApi.fetchSimilarByTags(
          account: account,
          postId: 500,
        );

        expect(
          deps.adapter.requests.first.uri.path,
          '/posts/500/similar/tags.json',
        );
        expect(matches, hasLength(2));
        expect(matches[0].post.id, 601);
        expect(matches[0].sourceLabel, 'tags');
        expect(matches[1].post.id, 602);
        expect(matches[1].post.rating, 'e');
      },
    );

    test(
      'queryIqdb supports GET url/cutoff with IQDBResponseV2 sorted descending',
      () async {
        final deps = await _buildDeps();
        final account = deps.accountRepo.activeAccount!;

        final matches = await deps.discoveryApi.queryIqdb(
          account: account,
          url: 'https://example.com/art.png',
          scoreCutoff: 70,
        );

        final req = deps.adapter.requests.single;
        expect(req.method, 'GET');
        expect(req.uri.path, '/iqdb_queries.json');
        expect(
          req.uri.queryParameters['search[url]'],
          'https://example.com/art.png',
        );
        expect(req.uri.queryParameters['search[score_cutoff]'], '70');

        expect(matches, hasLength(2));
        expect(matches[0].post.id, 701);
        expect(matches[0].score, 96.4);
        expect(matches[0].similarityPercent, 96);
        expect(matches[0].sourceLabel, 'iqdb');
        expect(matches[1].post.id, 702);
        expect(matches[1].score, 78.2);
      },
    );

    test(
      'queryIqdb parses legacy IQDBResponse ({post: {posts: IQDBPost}}) and supports hash/postId',
      () async {
        final deps = await _buildDeps();
        deps.adapter.useLegacyIqdb = true;
        final account = deps.accountRepo.activeAccount!;

        final matches = await deps.discoveryApi.queryIqdb(
          account: account,
          postId: 500,
          hash: 'deadbeef',
          scoreCutoff: 65,
        );

        final req = deps.adapter.requests.single;
        expect(req.method, 'GET');
        expect(req.uri.queryParameters['search[post_id]'], '500');
        expect(req.uri.queryParameters['search[hash]'], 'deadbeef');
        expect(req.uri.queryParameters['search[score_cutoff]'], '65');

        expect(matches, hasLength(1));
        expect(matches.single.post.id, 701);
        expect(matches.single.post.width, 1600);
        expect(matches.single.post.height, 1200);
        expect(
          matches.single.post.previewUrl,
          'https://static1.e621.net/data/preview/701.jpg',
        );
        expect(
          matches.single.post.sampleUrl,
          'https://static1.e621.net/data/sample/701.jpg',
        );
        expect(matches.single.post.duration, 12.5);
        expect(matches.single.similarityPercent, 93);
      },
    );

    test(
      'queryIqdb sends multipart POST /iqdb_queries.json when filePath is given',
      () async {
        final deps = await _buildDeps();
        final account = deps.accountRepo.activeAccount!;

        final tempDir = await Directory.systemTemp.createTemp(
          'e305_iqdb_test_',
        );
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });
        final imageFile = File('${tempDir.path}/sample.png');
        await imageFile.writeAsBytes(_kTransparentPng);

        final matches = await deps.discoveryApi.queryIqdb(
          account: account,
          filePath: imageFile.path,
          scoreCutoff: 75,
        );

        final req = deps.adapter.requests.single;
        expect(req.method, 'POST');
        expect(req.uri.path, '/iqdb_queries.json');
        expect(req.bodyText, contains('search[file]'));
        expect(req.bodyText, contains('search[score_cutoff]'));
        expect(req.bodyText, contains('75'));

        expect(matches, hasLength(2));
        expect(matches.first.post.id, 701);
        expect(matches.first.sourceLabel, 'iqdb');
      },
    );

    test(
      'E621ApiClient.queryIqdb supports postId, hash, and fileBytes payloads',
      () async {
        final deps = await _buildDeps();
        final account = deps.accountRepo.activeAccount!;

        final byPostId = await deps.apiClient.queryIqdb(
          account: account,
          postId: 500,
          scoreCutoff: 65,
        );
        expect(byPostId, isNotEmpty);
        final postReq = deps.adapter.requests.last;
        expect(postReq.method, 'GET');
        expect(postReq.uri.path, '/iqdb_queries.json');
        expect(postReq.uri.queryParameters['search[post_id]'], '500');
        expect(postReq.uri.queryParameters['search[score_cutoff]'], '65');
        expect(postReq.uri.queryParameters.containsKey('search[url]'), isFalse);

        final byHash = await deps.apiClient.queryIqdb(
          account: account,
          hash: 'deadbeef01234567',
          scoreCutoff: 70,
        );
        expect(byHash, isNotEmpty);
        final hashReq = deps.adapter.requests.last;
        expect(hashReq.method, 'GET');
        expect(hashReq.uri.queryParameters['search[hash]'], 'deadbeef01234567');
        expect(hashReq.uri.queryParameters['search[score_cutoff]'], '70');

        final byBytes = await deps.apiClient.queryIqdb(
          account: account,
          fileBytes: _kTransparentPng,
          fileName: 'cdn_fallback.png',
          scoreCutoff: 60,
        );
        expect(byBytes, isNotEmpty);
        final bytesReq = deps.adapter.requests.last;
        expect(bytesReq.method, 'POST');
        expect(bytesReq.uri.path, '/iqdb_queries.json');
        expect(bytesReq.bodyText, contains('search[file]'));
        expect(bytesReq.bodyText, contains('cdn_fallback.png'));
      },
    );

    test('parseReverseSearchUrl classifies e621/e926 post, CDN MD5, IQDB, and external URLs', () {
      final postUrl = parseReverseSearchUrl(
        'https://e621.net/posts/123456?q=fox#comment-9',
      );
      expect(postUrl.isE621Domain, isTrue);
      expect(postUrl.postId, 123456);
      expect(postUrl.md5, isNull);

      final legacyPost = parseReverseSearchUrl(
        'https://www.e926.net/post/show/7890',
      );
      expect(legacyPost.isE621Domain, isTrue);
      expect(legacyPost.postId, 7890);

      final cdnSample = parseReverseSearchUrl(
        'https://static1.e621.net/data/sample/d4/1d/d41d8cd98f00b204e9800998ecf8427e.jpg',
      );
      expect(cdnSample.isE621Domain, isTrue);
      expect(cdnSample.postId, isNull);
      expect(cdnSample.md5, 'd41d8cd98f00b204e9800998ecf8427e');

      final cdnVideo = parseReverseSearchUrl(
        'https://static1.e926.net/data/ab/cd/ABCDEF0123456789ABCDEF0123456789_720p.mp4',
      );
      expect(cdnVideo.isE621Domain, isTrue);
      expect(cdnVideo.md5, 'abcdef0123456789abcdef0123456789');

      final iqdbQuery = parseReverseSearchUrl(
        'https://e621.net/iqdb_queries?search[post_id]=42',
      );
      expect(iqdbQuery.isE621Domain, isTrue);
      expect(iqdbQuery.postId, 42);

      final external = parseReverseSearchUrl('https://example.com/art.png');
      expect(external.isE621Domain, isFalse);
      expect(external.postId, isNull);
      expect(external.md5, isNull);
    });

    test('fetchPostByMd5 fetches extended post and returns null on 404', () async {
      final deps = await _buildDeps();
      final account = deps.accountRepo.activeAccount!;

      final post = await deps.discoveryApi.fetchPostByMd5(
        account: account,
        md5: '  D41D8CD98F00B204E9800998ECF8427E ',
      );

      final req = deps.adapter.requests.single;
      expect(req.uri.path, '/posts.json');
      expect(
        req.uri.queryParameters['md5'],
        'd41d8cd98f00b204e9800998ecf8427e',
      );
      expect(req.uri.queryParameters['mode'], 'extended');
      expect(post, isNotNull);
      expect(post!.id, 901);
      expect(post.preloadedDetail, isNotNull);

      deps.adapter.return404ForMd5 = true;
      final missing = await deps.discoveryApi.fetchPostByMd5(
        account: account,
        md5: '00000000000000000000000000000000',
      );
      expect(missing, isNull);
    });

    test('fetchRandomPost fetches random extended post and handles 404', () async {
      final deps = await _buildDeps();
      final account = deps.accountRepo.activeAccount!;

      final randomPost = await deps.discoveryApi.fetchRandomPost(
        account: account,
        tags: 'fox rating:s',
      );
      expect(deps.adapter.requests.single.uri.path, '/posts/random.json');
      expect(
        deps.adapter.requests.single.uri.queryParameters['mode'],
        'extended',
      );
      expect(
        deps.adapter.requests.single.uri.queryParameters['tags'],
        'fox rating:s',
      );
      expect(randomPost?.id, 888);
      expect(randomPost?.preloadedDetail?.artists, contains('cool_artist'));

      deps.adapter.return404ForRandom = true;
      expect(
        await deps.discoveryApi.fetchRandomPost(account: account),
        isNull,
      );
    });

    test('fetchPostCount parses count and capped flag with formatting', () async {
      final deps = await _buildDeps();
      final account = deps.accountRepo.activeAccount!;

      final result = await deps.discoveryApi.fetchPostCount(
        account: account,
        tags: 'fox',
      );

      expect(deps.adapter.requests.single.uri.path, '/posts/count.json');
      expect(deps.adapter.requests.single.uri.queryParameters['tags'], 'fox');
      expect(result.count, 142500);
      expect(result.capped, isTrue);
      expect(result.formattedCount, '142,500+');
      expect(result.compactLabel, '142.5K+');
    });

    test('fetchSequentialPost supports next/prev, 404 null, and validates seq', () async {
      final deps = await _buildDeps();
      final account = deps.accountRepo.activeAccount!;

      final nextPost = await deps.discoveryApi.fetchSequentialPost(
        account: account,
        postId: 500,
        seq: 'next',
      );
      expect(deps.adapter.requests.last.uri.path, '/posts/500/show_seq.json');
      expect(deps.adapter.requests.last.uri.queryParameters['seq'], 'next');
      expect(
        deps.adapter.requests.last.uri.queryParameters['mode'],
        'extended',
      );
      expect(nextPost?.id, 501);

      final prevPost = await deps.discoveryApi.fetchSequentialPost(
        account: account,
        postId: 500,
        seq: 'prev',
      );
      expect(prevPost?.id, 499);

      deps.adapter.return404ForSeq = true;
      expect(
        await deps.discoveryApi.fetchSequentialPost(
          account: account,
          postId: 500,
          seq: 'next',
        ),
        isNull,
      );

      expect(
        () => deps.discoveryApi.fetchSequentialPost(
          account: account,
          postId: 500,
          seq: 'sideways',
        ),
        throwsArgumentError,
      );
    });
  });

  group('SimilarPostsCarousel widget', () {
    testWidgets(
      'lazy-loads only after user interaction, switches tabs with caching, and opens tapped post',
      (tester) async {
        final deps = await _buildDeps();
        final account = deps.accountRepo.activeAccount!;
        PostSummary? openedPost;
        List<PostSummary>? openedMatches;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: SimilarPostsCarousel(
                  postId: 500,
                  account: account,
                  apiClient: deps.apiClient,
                  imageCache: deps.imageCache,
                  onOpenPost: (post, allMatches) {
                    openedPost = post;
                    openedMatches = allMatches;
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Conserves rate limit: zero requests until expanded or tab tapped.
        expect(deps.adapter.requests, isEmpty);
        expect(find.text('More like this'), findsOneWidget);
        expect(find.text('Tap to load'), findsOneWidget);

        // Tap header to expand and load default "By Artist" tab.
        await tester.tap(find.byKey(const ValueKey('similar_posts_toggle')));
        await tester.pumpAndSettle();

        expect(deps.adapter.requests, hasLength(1));
        expect(
          deps.adapter.requests.single.uri.path,
          '/posts/500/similar/artist.json',
        );
        expect(find.byKey(const ValueKey('similar_post_card_501')), findsOneWidget);
        expect(find.byKey(const ValueKey('similar_post_card_502')), findsOneWidget);

        // Tapping a card invokes onOpenPost with post + allMatches.
        await tester.tap(find.byKey(const ValueKey('similar_post_card_501')));
        await tester.pump();
        expect(openedPost?.id, 501);
        expect(openedMatches?.map((p) => p.id).toList(), [501, 502]);

        // Switch to "Similar Tags".
        await tester.tap(find.text('Similar Tags'));
        await tester.pumpAndSettle();
        expect(deps.adapter.requests, hasLength(2));
        expect(
          deps.adapter.requests.last.uri.path,
          '/posts/500/similar/tags.json',
        );
        expect(find.byKey(const ValueKey('similar_post_card_601')), findsOneWidget);

        // Switch to "Visual (IQDB)": shows similarity % badges and excludes self (500).
        await tester.tap(find.text('Visual (IQDB)'));
        await tester.pumpAndSettle();
        expect(deps.adapter.requests, hasLength(3));
        expect(deps.adapter.requests.last.uri.path, '/iqdb_queries.json');
        expect(
          deps.adapter.requests.last.uri.queryParameters['search[post_id]'],
          '500',
        );
        expect(find.byKey(const ValueKey('similar_post_card_701')), findsOneWidget);
        expect(find.byKey(const ValueKey('similar_post_card_500')), findsNothing);
        expect(find.text('96%'), findsOneWidget);
        expect(find.text('78%'), findsOneWidget);

        // Switch back to "By Artist" — served from cache (no 4th API request).
        await tester.tap(find.text('By Artist'));
        await tester.pumpAndSettle();
        expect(deps.adapter.requests, hasLength(3));
        expect(find.byKey(const ValueKey('similar_post_card_501')), findsOneWidget);
      },
    );

    testWidgets('shows retry UI on error and recovers on tap', (tester) async {
      final deps = await _buildDeps();
      deps.adapter.failNextArtist = true;
      final account = deps.accountRepo.activeAccount!;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: SimilarPostsCarousel(
                postId: 500,
                account: account,
                apiClient: deps.apiClient,
                imageCache: deps.imageCache,
                autoLoad: true,
                onOpenPost: (_, _) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('similar_posts_error')), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('similar_posts_retry_button')),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('similar_post_card_501')), findsOneWidget);
    });
  });

  group('ReverseImageSearchScreen widget', () {
    testWidgets(
      'supports URL search with score_cutoff slider and opens tapped result',
      (tester) async {
        final deps = await _buildDeps();
        PostSummary? openedPost;
        List<PostSummary>? openedMatches;

        await tester.pumpWidget(
          MaterialApp(
            home: ReverseImageSearchScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.apiClient,
              imageCache: deps.imageCache,
              onOpenPost: (post, allMatches) {
                openedPost = post;
                openedMatches = allMatches;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Default cutoff is 60%.
        expect(find.text('60%'), findsOneWidget);

        // Switch to Image URL mode.
        await tester.tap(find.text('Image URL'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('reverse_search_url_field')),
          'https://example.com/fox.png',
        );

        // Drag the similarity cutoff slider toward the right (higher cutoff).
        final sliderFinder = find.byKey(
          const ValueKey('reverse_search_cutoff_slider'),
        );
        final slider = tester.widget<Slider>(sliderFinder);
        slider.onChanged!(80.0);
        await tester.pumpAndSettle();
        expect(find.text('80%'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('reverse_search_submit_button')),
        );
        await tester.pumpAndSettle();

        final req = deps.adapter.requests.single;
        expect(req.method, 'GET');
        expect(req.uri.path, '/iqdb_queries.json');
        expect(
          req.uri.queryParameters['search[url]'],
          'https://example.com/fox.png',
        );
        expect(req.uri.queryParameters['search[score_cutoff]'], '80');

        expect(find.text('2 matches'), findsOneWidget);
        expect(find.text('96% match'), findsOneWidget);
        expect(find.text('1920 × 1080 · JPG'), findsOneWidget);
        expect(find.text('Safe'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('reverse_search_result_701')),
        );
        await tester.pump();
        expect(openedPost?.id, 701);
        expect(openedMatches?.map((p) => p.id).toList(), [701, 702]);
      },
    );

    testWidgets(
      'validates MD5 input and looks up valid 32-char MD5 hash',
      (tester) async {
        final deps = await _buildDeps();
        PostSummary? openedPost;

        await tester.pumpWidget(
          MaterialApp(
            home: ReverseImageSearchScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.apiClient,
              imageCache: deps.imageCache,
              onOpenPost: (post, _) => openedPost = post,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('MD5 Hash'));
        await tester.pumpAndSettle();

        // Slider is hidden in exact-match MD5 mode.
        expect(
          find.byKey(const ValueKey('reverse_search_cutoff_slider')),
          findsNothing,
        );

        // Enter invalid MD5 first.
        await tester.enterText(
          find.byKey(const ValueKey('reverse_search_md5_field')),
          'not-a-valid-md5',
        );
        await tester.tap(
          find.byKey(const ValueKey('reverse_search_submit_button')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('reverse_search_validation_error')),
          findsOneWidget,
        );
        expect(deps.adapter.requests, isEmpty);

        // Enter valid 32-char MD5.
        await tester.enterText(
          find.byKey(const ValueKey('reverse_search_md5_field')),
          'd41d8cd98f00b204e9800998ecf8427e',
        );
        await tester.tap(
          find.byKey(const ValueKey('reverse_search_submit_button')),
        );
        await tester.pumpAndSettle();

        final req = deps.adapter.requests.single;
        expect(req.uri.path, '/posts.json');
        expect(
          req.uri.queryParameters['md5'],
          'd41d8cd98f00b204e9800998ecf8427e',
        );
        expect(find.text('Exact MD5'), findsOneWidget);
        expect(find.text('#901'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('reverse_search_result_901')),
        );
        await tester.pump();
        expect(openedPost?.id, 901);
      },
    );

    testWidgets(
      'supports picking an image file and auto-searching initialFilePath (Share-In)',
      (tester) async {
        final deps = await _buildDeps();
        final tempDir = Directory.systemTemp.createTempSync(
          'e305_share_in_test_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });
        final sharedImage = File('${tempDir.path}/shared_art.png')
          ..writeAsBytesSync(_kTransparentPng);

        final storage = _FakeStorageService(
          fileToPick: PickedMediaFile(
            path: sharedImage.path,
            name: 'picked_art.png',
            sizeBytes: _kTransparentPng.length,
            mimeType: 'image/png',
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: ReverseImageSearchScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.apiClient,
              storageService: storage,
              imageCache: deps.imageCache,
              initialFilePath: sharedImage.path,
            ),
          ),
        );
        // Trigger post-frame Share-In auto-search, letting both real dart:io
        // hops in MultipartFile.fromFile (File.length + File.openRead) flush
        // between FakeAsync frames.
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 20));
          if (deps.adapter.requests.isNotEmpty &&
              find.text('96% match').evaluate().isNotEmpty) {
            break;
          }
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
        }

        // Share-In auto-launched multipart POST /iqdb_queries.json.
        expect(deps.adapter.requests, hasLength(1));
        expect(deps.adapter.requests.single.method, 'POST');
        expect(deps.adapter.requests.single.uri.path, '/iqdb_queries.json');
        expect(find.text('shared_art.png'), findsOneWidget);
        expect(find.text('96% match'), findsOneWidget);

        // Picking a replacement file via AppStorageService.pickMediaFile updates UI.
        await tester.tap(
          find.byKey(const ValueKey('reverse_search_pick_file_button')),
        );
        await tester.pumpAndSettle();
        expect(storage.pickCalls, 1);
        expect(find.text('picked_art.png'), findsOneWidget);
      },
    );

    testWidgets(
      'auto-searches via search[post_id] when launched with initialPostId and shows post context',
      (tester) async {
        final deps = await _buildDeps();

        await tester.pumpWidget(
          MaterialApp(
            home: ReverseImageSearchScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.apiClient,
              imageCache: deps.imageCache,
              initialPostId: 500,
              initialHash: 'd41d8cd98f00b204e9800998ecf8427e',
              initialPreviewUrl:
                  'https://static1.e621.net/data/preview/500.jpg',
            ),
          ),
        );
        await tester.pumpAndSettle();

        final req = deps.adapter.requests.single;
        expect(req.method, 'GET');
        expect(req.uri.path, '/iqdb_queries.json');
        expect(req.uri.queryParameters['search[post_id]'], '500');
        expect(req.uri.queryParameters['search[score_cutoff]'], '60');
        expect(req.uri.queryParameters.containsKey('search[url]'), isFalse);

        expect(
          find.byKey(const ValueKey('reverse_search_post_context_card')),
          findsOneWidget,
        );
        expect(find.text('Post #500'), findsOneWidget);
        expect(find.text('96% match'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'auto-routes pasted e621 post URLs and static1.e621.net MD5 CDN URLs without sending blocked search[url]',
      (tester) async {
        final deps = await _buildDeps();

        await tester.pumpWidget(
          MaterialApp(
            home: ReverseImageSearchScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.apiClient,
              imageCache: deps.imageCache,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Image URL'));
        await tester.pumpAndSettle();

        // 1. Pasting an e621.net/posts/<id> URL queries IQDB directly via search[post_id].
        await tester.enterText(
          find.byKey(const ValueKey('reverse_search_url_field')),
          'https://e621.net/posts/500?q=fox',
        );
        await tester.tap(
          find.byKey(const ValueKey('reverse_search_submit_button')),
        );
        await tester.pumpAndSettle();

        expect(deps.adapter.requests, hasLength(1));
        expect(deps.adapter.requests.single.uri.path, '/iqdb_queries.json');
        expect(
          deps.adapter.requests.single.uri.queryParameters['search[post_id]'],
          '500',
        );
        expect(
          deps.adapter.requests.single.uri.queryParameters.containsKey(
            'search[url]',
          ),
          isFalse,
        );

        // 2. Pasting a static1.e621.net MD5 URL resolves the post via MD5 -> search[post_id].
        deps.adapter.requests.clear();
        await tester.enterText(
          find.byKey(const ValueKey('reverse_search_url_field')),
          'https://static1.e621.net/data/sample/d4/1d/d41d8cd98f00b204e9800998ecf8427e.jpg',
        );
        await tester.tap(
          find.byKey(const ValueKey('reverse_search_submit_button')),
        );
        await tester.pumpAndSettle();

        expect(deps.adapter.requests, hasLength(2));
        expect(deps.adapter.requests[0].uri.path, '/posts.json');
        expect(
          deps.adapter.requests[0].uri.queryParameters['md5'],
          'd41d8cd98f00b204e9800998ecf8427e',
        );
        expect(deps.adapter.requests[1].uri.path, '/iqdb_queries.json');
        expect(
          deps.adapter.requests[1].uri.queryParameters['search[post_id]'],
          '901',
        );
        expect(
          deps.adapter.requests[1].uri.queryParameters.containsKey(
            'search[url]',
          ),
          isFalse,
        );

        // 3. When MD5 lookup returns 404, downloads CDN image bytes and uploads via multipart POST search[file].
        deps.adapter
          ..requests.clear()
          ..return404ForMd5 = true;
        await tester.tap(
          find.byKey(const ValueKey('reverse_search_submit_button')),
        );
        await tester.pumpAndSettle();

        expect(
          deps.adapter.requests.any(
            (r) =>
                r.uri.path == '/iqdb_queries.json' &&
                r.method == 'POST' &&
                r.bodyText.contains('search[file]'),
          ),
          isTrue,
        );
        expect(
          deps.adapter.requests.any(
            (r) => r.uri.queryParameters.containsKey('search[url]'),
          ),
          isFalse,
        );

        // 4. When both MD5 lookup and CDN download fail, falls back to search[hash] (never search[url]).
        deps.adapter
          ..requests.clear()
          ..failCdnDownload = true;
        await tester.tap(
          find.byKey(const ValueKey('reverse_search_submit_button')),
        );
        await tester.pumpAndSettle();

        final fallbackReq = deps.adapter.requests.last;
        expect(fallbackReq.uri.path, '/iqdb_queries.json');
        expect(
          fallbackReq.uri.queryParameters['search[hash]'],
          'd41d8cd98f00b204e9800998ecf8427e',
        );
        expect(
          fallbackReq.uri.queryParameters.containsKey('search[url]'),
          isFalse,
        );
      },
    );

    testWidgets(
      'renders cleanly across Light/Dark/AMOLED x 320x568 x {1.0x, 2.0x} across modes, results, empty/error & file dialog',
      (tester) async {
        addTearDown(tester.view.reset);
        final themes = [
          ('Light', buildAppTheme(brightness: Brightness.light)),
          ('Dark', buildAppTheme(brightness: Brightness.dark)),
          ('AMOLED', buildAppTheme(brightness: Brightness.dark, useAmoledDark: true)),
        ];

        for (final (themeName, theme) in themes) {
          for (final scale in [1.0, 2.0]) {
            tester.view.physicalSize = const Size(320, 568);
            tester.view.devicePixelRatio = 1.0;
            final label = '$themeName 320x568 ${scale}x';
            final deps = await _buildDeps();

            // 1) Picked file + results + clear file VisualDensity check
            await tester.pumpWidget(
              MaterialApp(
                theme: theme,
                builder: (ctx, child) => MediaQuery(
                  data: MediaQuery.of(ctx).copyWith(
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: child!,
                ),
                home: ReverseImageSearchScreen(
                  key: ValueKey('reverse_$label'),
                  accountRepository: deps.accountRepo,
                  apiClient: deps.apiClient,
                  imageCache: deps.imageCache,
                  storageService: _FakeStorageService(
                    supportsNativeFilePicker: false,
                  ),
                  initialFilePath: '/tmp/very_long_artwork_filename_preview.png',
                  autoSearchInitial: false,
                  onOpenPost: (_, _) {},
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: 'ReverseFile $label');

            final clearBtn = tester.widget<IconButton>(
              find.byKey(const ValueKey('reverse_search_clear_file_button')),
            );
            expect(clearBtn.visualDensity, isNot(VisualDensity.compact));
            expect(find.byType(ElevatedButton), findsNothing);

            // Switch to URL mode, trigger IQDB results
            await tester.ensureVisible(find.text('Image URL'));
            await tester.pumpAndSettle();
            await tester.tap(find.text('Image URL'));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: 'ReverseUrl $label');
            await tester.enterText(
              find.byKey(const ValueKey('reverse_search_url_field')),
              'https://example.com/fox.png',
            );
            await tester.ensureVisible(
              find.byKey(const ValueKey('reverse_search_submit_button')),
            );
            await tester.pumpAndSettle();
            await tester.tap(
              find.byKey(const ValueKey('reverse_search_submit_button')),
            );
            await tester.pumpAndSettle();
            await tester.scrollUntilVisible(
              find.text('96% match'),
              120,
              scrollable: find
                  .descendant(
                    of: find.byType(ListView),
                    matching: find.byType(Scrollable),
                  )
                  .first,
            );
            expect(find.text('96% match'), findsOneWidget);
            expect(tester.takeException(), isNull, reason: 'ReverseResults $label');

            // Empty results state
            deps.adapter.returnEmptyIqdb = true;
            await tester.ensureVisible(
              find.byKey(const ValueKey('reverse_search_submit_button')),
            );
            await tester.pumpAndSettle();
            await tester.tap(
              find.byKey(const ValueKey('reverse_search_submit_button')),
            );
            await tester.pumpAndSettle();
            expect(
              find.byKey(const ValueKey('reverse_search_empty_card')),
              findsOneWidget,
            );
            expect(tester.takeException(), isNull, reason: 'ReverseEmpty $label');

            // Switch to MD5 mode
            await tester.ensureVisible(find.text('MD5 Hash'));
            await tester.pumpAndSettle();
            await tester.tap(find.text('MD5 Hash'));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: 'ReverseMd5 $label');

            // Switch to Post ID mode
            await tester.ensureVisible(find.text('Post ID'));
            await tester.pumpAndSettle();
            await tester.tap(find.text('Post ID'));
            await tester.pumpAndSettle();
            expect(
              find.byKey(const ValueKey('reverse_search_post_id_field')),
              findsOneWidget,
            );
            expect(tester.takeException(), isNull, reason: 'ReversePostId $label');

            // Open ExpressiveDialog file path prompt (on desktop fallback storage)
            await tester.scrollUntilVisible(
              find.text('Image File'),
              -120,
              scrollable: find.byType(Scrollable).first,
            );
            await tester.ensureVisible(find.text('Image File'));
            await tester.pumpAndSettle();
            await tester.tap(find.text('Image File'));
            await tester.pumpAndSettle();
            await tester.ensureVisible(
              find.byKey(const ValueKey('reverse_search_clear_file_button')),
            );
            await tester.pumpAndSettle();
            await tester.tap(
              find.byKey(const ValueKey('reverse_search_clear_file_button')),
            );
            await tester.pumpAndSettle();
            await tester.ensureVisible(
              find.byKey(const ValueKey('reverse_search_pick_file_button')),
            );
            await tester.pumpAndSettle();
            await tester.tap(
              find.byKey(const ValueKey('reverse_search_pick_file_button')),
            );
            await tester.pumpAndSettle();
            expect(find.text('Select image file path'), findsOneWidget);
            expect(tester.takeException(), isNull, reason: 'ReverseDialog $label');
            await tester.tap(find.text('Cancel'));
            await tester.pumpAndSettle();

            // 2) Initial Post ID mode with context card across Light/Dark/AMOLED x 320x568 x {1.0x, 2.0x}
            await tester.pumpWidget(
              MaterialApp(
                theme: theme,
                builder: (ctx, child) => MediaQuery(
                  data: MediaQuery.of(ctx).copyWith(
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: child!,
                ),
                home: ReverseImageSearchScreen(
                  key: ValueKey('reverse_post_id_$label'),
                  accountRepository: deps.accountRepo,
                  apiClient: deps.apiClient,
                  imageCache: deps.imageCache,
                  initialPostId: 500,
                  initialPreviewUrl:
                      'https://static1.e621.net/data/preview/500.jpg',
                  autoSearchInitial: false,
                  onOpenPost: (_, _) {},
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(
              find.byKey(const ValueKey('reverse_search_post_context_card')),
              findsOneWidget,
            );
            expect(
              tester.takeException(),
              isNull,
              reason: 'ReverseInitialPostId $label',
            );
          }
        }
      },
    );
  });
}
