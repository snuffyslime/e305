import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/uploads/post_upload_models.dart';
import 'package:flutter_test/flutter_test.dart';

class _CapturedRequest {
  _CapturedRequest({
    required this.method,
    required this.uri,
    required this.headers,
    required this.data,
  });

  final String method;
  final Uri uri;
  final Map<String, dynamic> headers;
  final dynamic data;
}

class _StubUploadAdapter implements HttpClientAdapter {
  _StubUploadAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;
  final List<_CapturedRequest> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(
      _CapturedRequest(
        method: options.method,
        uri: options.uri,
        headers: Map<String, dynamic>.from(options.headers),
        data: options.data,
      ),
    );
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(Object payload, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(payload),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );
}

void main() {
  final signedInAccount = SiteAccount(
    id: 'acc-1',
    host: 'https://e621.net',
    username: 'tester',
    apiKey: 'secret_key',
  );

  final anonymousAccount = SiteAccount(
    id: 'anon-1',
    host: 'https://e621.net',
  );

  E621ApiClient createClient(_StubUploadAdapter adapter) {
    final dio = Dio()..httpClientAdapter = adapter;
    return E621ApiClient(
      dio: dio,
      rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
    );
  }

  group('E621ApiClient upload endpoints', () {
    test('uploadPost requires signed-in account', () async {
      final adapter = _StubUploadAdapter((_) async => _jsonResponse({}));
      final client = createClient(adapter);

      await expectLater(
        () => client.uploadPost(
          account: anonymousAccount,
          request: const PostUploadRequest(
            directUrl: 'https://example.com/art.png',
            tagString: 'wolf solo',
            rating: 's',
          ),
        ),
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'statusCode', 401)
              .having((e) => e.isUnauthorized, 'isUnauthorized', isTrue),
        ),
      );
      expect(adapter.requests, isEmpty);
    });

    test('uploadPost sends multipart direct URL payload and parses 200', () async {
      final adapter = _StubUploadAdapter((_) async {
        return _jsonResponse({
          'success': true,
          'post_id': 9001234,
          'upload_id': 4455,
          'location': '/posts/9001234',
        });
      });
      final client = createClient(adapter);

      final result = await client.uploadPost(
        account: signedInAccount,
        request: const PostUploadRequest(
          directUrl: 'https://furaffinity.net/view/123.png',
          tagString: 'canid solo blue_eyes',
          rating: 's',
          source: 'https://furaffinity.net/view/123',
          description: 'Uploaded from test',
          parentId: 12345,
          asPending: true,
          lockedRating: true,
          lockedTags: 'wolf',
        ),
      );

      expect(result.success, isTrue);
      expect(result.postId, 9001234);
      expect(result.uploadId, 4455);
      expect(result.isDuplicate, isFalse);

      expect(adapter.requests, hasLength(1));
      final req = adapter.requests.single;
      expect(req.method, 'POST');
      expect(req.uri.toString(), 'https://e621.net/uploads.json');
      expect(req.headers['Authorization'], signedInAccount.authorizationHeader);
      expect(req.data, isA<FormData>());

      final form = req.data as FormData;
      final fields = Map<String, String>.fromEntries(form.fields);
      expect(fields['upload[direct_url]'], 'https://furaffinity.net/view/123.png');
      expect(fields['upload[tag_string]'], 'canid solo blue_eyes');
      expect(fields['upload[rating]'], 's');
      expect(fields['upload[source]'], 'https://furaffinity.net/view/123');
      expect(fields['upload[description]'], 'Uploaded from test');
      expect(fields['upload[parent_id]'], '12345');
      expect(fields['upload[as_pending]'], 'true');
      expect(fields['upload[locked_rating]'], 'true');
      expect(fields['upload[locked_tags]'], 'wolf');
    });

    test('uploadPost attaches local file in multipart form data', () async {
      final tempDir = await Directory.systemTemp.createTemp('e305_upload_test_');
      addTearDown(() => tempDir.delete(recursive: true));
      final sampleFile = File('${tempDir.path}/sample.png');
      await sampleFile.writeAsBytes(const [137, 80, 78, 71, 13, 10, 26, 10]);

      final adapter = _StubUploadAdapter((_) async {
        return _jsonResponse({
          'success': true,
          'post_id': 778899,
          'upload_id': 9901,
        });
      });
      final client = createClient(adapter);

      final result = await client.uploadPost(
        account: signedInAccount,
        request: PostUploadRequest(
          filePath: sampleFile.path,
          fileName: 'my_artwork.png',
          tagString: 'dragon solo',
          rating: 'q',
        ),
      );

      expect(result.success, isTrue);
      expect(result.postId, 778899);

      final form = adapter.requests.single.data as FormData;
      expect(form.files, hasLength(1));
      expect(form.files.single.key, 'upload[file]');
      expect(form.files.single.value.filename, 'my_artwork.png');
    });

    test('uploadPost parses 412 duplicate response without throwing', () async {
      final adapter = _StubUploadAdapter((_) async {
        return _jsonResponse(
          {
            'success': false,
            'reason': 'duplicate',
            'post_id': 555111,
            'location': '/posts/555111',
            'message': 'duplicate of post #555111',
          },
          statusCode: 412,
        );
      });
      final client = createClient(adapter);

      final result = await client.uploadPost(
        account: signedInAccount,
        request: const PostUploadRequest(
          directUrl: 'https://example.com/dup.jpg',
          tagString: 'fox solo',
          rating: 's',
        ),
      );

      expect(result.success, isFalse);
      expect(result.isDuplicate, isTrue);
      expect(result.postId, 555111);
      expect(result.reason, 'duplicate');
    });

    test('fetchUploadStatus polls GET /uploads/{id}.json', () async {
      final adapter = _StubUploadAdapter((_) async {
        return _jsonResponse({
          'id': 4455,
          'status': 'completed',
          'post_id': 9001234,
        });
      });
      final client = createClient(adapter);

      final status = await client.fetchUploadStatus(
        account: signedInAccount,
        uploadId: 4455,
      );

      expect(status.id, 4455);
      expect(status.isCompleted, isTrue);
      expect(status.isFailed, isFalse);
      expect(status.postId, 9001234);
      expect(
        adapter.requests.single.uri.toString(),
        'https://e621.net/uploads/4455.json',
      );
    });

    test('queryIqdb parses and sorts visual similarity matches', () async {
      final adapter = _StubUploadAdapter((_) async {
        return _jsonResponse([
          {
            'post_id': 101,
            'score': 78.4,
            'post': {
              'id': 101,
              'rating': 's',
              'score': {'total': 12},
              'fav_count': 4,
              'file': {'ext': 'png', 'width': 800, 'height': 600},
              'preview': {'url': 'https://static1.e621.net/101.jpg'},
              'tags': {'general': ['solo']},
            },
          },
          {
            'post_id': 202,
            'score': 96.5,
            'post': {
              'id': 202,
              'rating': 'q',
              'score': {'total': 55},
              'fav_count': 20,
              'file': {'ext': 'jpg', 'width': 1000, 'height': 1000},
              'preview': {'url': 'https://static1.e621.net/202.jpg'},
              'tags': {'general': ['solo']},
            },
          },
        ]);
      });
      final client = createClient(adapter);

      final matches = await client.queryIqdb(
        account: signedInAccount,
        url: 'https://example.com/check.png',
      );

      expect(matches, hasLength(2));
      expect(matches[0].postId, 202);
      expect(matches[0].score, 96.5);
      expect(matches[0].summary?.id, 202);
      expect(matches[1].postId, 101);
      expect(adapter.requests.single.method, 'GET');
      expect(
        adapter.requests.single.uri.queryParameters['search[url]'],
        'https://example.com/check.png',
      );
    });

    test('checkUploadWhitelist calls /upload_whitelists/is_allowed.json', () async {
      final adapter = _StubUploadAdapter((_) async {
        return _jsonResponse({
          'url': 'https://d.furaffinity.net/art/test.png',
          'domain': 'd.furaffinity.net',
          'is_allowed': true,
          'reason': 'Domain is whitelisted.',
        });
      });
      final client = createClient(adapter);

      final check = await client.checkUploadWhitelist(
        account: signedInAccount,
        url: 'https://d.furaffinity.net/art/test.png',
      );

      expect(check.isAllowed, isTrue);
      expect(check.domain, 'd.furaffinity.net');
      expect(
        adapter.requests.single.uri.path,
        '/upload_whitelists/is_allowed.json',
      );
    });

    test('fetchUploadLimit returns remaining slots for signed-in account', () async {
      final adapter = _StubUploadAdapter((_) async {
        return _jsonResponse({
          'base_upload_limit': 10,
          'upload_limit': 8,
          'can_upload_free': false,
          'level_string': 'Member',
        });
      });
      final client = createClient(adapter);

      final limit = await client.fetchUploadLimit(account: signedInAccount);
      expect(limit, isNotNull);
      expect(limit!.baseUploadLimit, 10);
      expect(limit.uploadLimit, 8);
      expect(limit.canUploadFree, isFalse);
      expect(
        adapter.requests.single.uri.toString(),
        'https://e621.net/users/tester/upload_limit.json',
      );

      final anonLimit = await client.fetchUploadLimit(account: anonymousAccount);
      expect(anonLimit, isNull);
    });

    test('createPool submits ordered post_ids_string to POST /pools.json', () async {
      final adapter = _StubUploadAdapter((_) async {
        return _jsonResponse(
          {
            'id': 8812,
            'name': 'My_Comic_Ch1',
            'description': 'Chapter one',
            'category': 'series',
            'is_active': true,
            'post_ids': [101, 102, 103],
            'post_count': 3,
          },
          statusCode: 201,
        );
      });
      final client = createClient(adapter);

      final pool = await client.createPool(
        account: signedInAccount,
        name: 'My Comic Ch1',
        description: 'Chapter one',
        category: 'series',
        postIds: const [101, 102, 103],
      );

      expect(pool.id, 8812);
      expect(pool.displayName, 'My Comic Ch1');
      expect(pool.postIds, [101, 102, 103]);
      expect(pool.effectivePostCount, 3);

      final req = adapter.requests.single;
      expect(req.method, 'POST');
      expect(req.uri.path, '/pools.json');
      final body = Map<String, dynamic>.from(req.data as Map);
      expect(body['pool[name]'], 'My Comic Ch1');
      expect(body['pool[category]'], 'series');
      expect(body['pool[post_ids_string]'], '101 102 103');
    });

    test('fetchPool, searchPools, and addPostToPool call pool endpoints', () async {
      final adapter = _StubUploadAdapter((options) async {
        if (options.uri.path == '/pools/42.json') {
          return _jsonResponse({
            'id': 42,
            'name': 'Existing_Comic',
            'category': 'series',
            'post_ids': [10, 20],
            'post_count': 2,
          });
        }
        if (options.uri.path == '/pools.json') {
          return _jsonResponse([
            {
              'id': 42,
              'name': 'Existing_Comic',
              'category': 'series',
              'post_count': 2,
            },
          ]);
        }
        if (options.uri.path == '/pool_element.json') {
          return _jsonResponse(
            {
              'id': 42,
              'name': 'Existing_Comic',
              'category': 'series',
              'post_ids': [10, 20, 30],
              'post_count': 3,
            },
            statusCode: 201,
          );
        }
        return _jsonResponse({});
      });
      final client = createClient(adapter);

      final fetched = await client.fetchPool(account: signedInAccount, poolId: 42);
      expect(fetched.id, 42);
      expect(fetched.displayName, 'Existing Comic');

      final searched = await client.searchPools(
        account: signedInAccount,
        nameMatches: 'Existing',
      );
      expect(searched, hasLength(1));
      expect(searched.single.id, 42);

      final updated = await client.addPostToPool(
        account: signedInAccount,
        poolId: 42,
        postId: 30,
      );
      expect(updated?.effectivePostCount, 3);
      final addReq = adapter.requests.last;
      expect(addReq.method, 'POST');
      expect(addReq.uri.path, '/pool_element.json');
      final body = Map<String, dynamic>.from(addReq.data as Map);
      expect(body['pool_id'], '42');
      expect(body['post_id'], '30');
    });
  });

  group('Batch upload helpers', () {
    test('mergeUploadTags combines shared and per-post tags and honors -exclusions', () {
      expect(
        mergeUploadTags('artist:foo wolf fox comic', 'page_1 -fox WOLF solo'),
        'artist:foo wolf comic page_1 solo',
      );
    });

    test('mergeUploadSources deduplicates shared and per-post lines', () {
      expect(
        mergeUploadSources(
          'https://example.com/gallery\nhttps://bsky.app/a',
          'https://bsky.app/a\nhttps://example.com/page1',
        ),
        'https://example.com/gallery\nhttps://bsky.app/a\nhttps://example.com/page1',
      );
    });

    test('compareNaturalStrings sorts numbered comic pages naturally', () {
      final names = [
        'page_10.png',
        'page_2.png',
        'page_1.png',
        'page_20.png',
        'page_3.png',
      ]..sort(compareNaturalStrings);
      expect(names, [
        'page_1.png',
        'page_2.png',
        'page_3.png',
        'page_10.png',
        'page_20.png',
      ]);
    });
  });
}
