import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/uploads/post_upload_models.dart';
import 'package:flutter_test/flutter_test.dart';

class _StubResponse {
  _StubResponse(
    this.body, {
    this.statusCode = 200,
    this.contentType = 'application/json; charset=utf-8',
  });

  final String body;
  final int statusCode;
  final String contentType;
}

class _StubHttpClientAdapter implements HttpClientAdapter {
  _StubHttpClientAdapter(List<_StubResponse> responses)
    : _responses = Queue.of(responses);

  final Queue<_StubResponse> _responses;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final next = _responses.isEmpty
        ? _StubResponse('[]')
        : _responses.removeFirst();
    return ResponseBody.fromString(
      next.body,
      next.statusCode,
      headers: {
        Headers.contentTypeHeader: [next.contentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('ApiRateLimiter spaces concurrent calls by at least minInterval', () async {
    var fakeTime = DateTime(2026, 1, 1, 12, 0, 0);
    final callTimes = <DateTime>[];

    final limiter = ApiRateLimiter(
      minInterval: const Duration(milliseconds: 500),
      now: () => fakeTime,
      delay: (duration) async {
        fakeTime = fakeTime.add(duration);
      },
    );

    await Future.wait([
      limiter.schedule(() async {
        callTimes.add(fakeTime);
      }),
      limiter.schedule(() async {
        callTimes.add(fakeTime);
      }),
      limiter.schedule(() async {
        callTimes.add(fakeTime);
      }),
    ]);

    expect(callTimes.length, 3);
    expect(callTimes[1].difference(callTimes[0]).inMilliseconds, greaterThanOrEqualTo(500));
    expect(callTimes[2].difference(callTimes[1]).inMilliseconds, greaterThanOrEqualTo(500));
  });

  test('fetchPosts sends User-Agent, optional Basic Auth, and mode=extended with preloaded details', () async {
    final adapter = _StubHttpClientAdapter([
      _StubResponse(
        jsonEncode([
          {
            'id': 1,
            'rating': 's',
            'uploader_id': 42,
            'uploader_name': 'SqueakerBunny',
            'description': 'Preloaded description',
            'sources': ['https://example.com/art/1'],
            'files': {
              'meta': {'ext': 'png', 'size': 123456, 'duration': null},
              'original': {
                'width': 800,
                'height': 600,
                'url': 'https://static1.e926.net/data/1.png',
              },
              'preview': {
                'jpg': 'https://static1.e926.net/p/1.jpg',
                'webp': 'https://static1.e926.net/p/1.webp',
              },
              'sample': {'jpg': 'https://static1.e926.net/s/1.jpg'},
            },
            'stats': {
              'score': {'up': 12, 'down': -2, 'total': 10},
              'fav_count': 2,
              'is_favorited': false,
              'vote': 0,
            },
            'tags': {
              'artist': ['cool_artist'],
              'general': ['fox'],
            },
          },
        ]),
      ),
      _StubResponse(jsonEncode([])),
    ]);

    final dio = Dio()..httpClientAdapter = adapter;
    final client = E621ApiClient(
      dio: dio,
      rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      retryDelay: Duration.zero,
      maxRateLimitRetries: 1,
    );

    final anon = SiteAccount(id: '1', host: 'e926.net');
    final posts = await client.fetchPosts(
      account: anon,
      tags: 'fox order:score',
      page: '2',
      limit: 40,
    );
    expect(posts.single.id, 1);
    expect(posts.single.preloadedDetail, isNotNull);
    expect(posts.single.preloadedDetail!.artists, ['cool_artist']);
    expect(posts.single.preloadedDetail!.uploaderName, 'SqueakerBunny');
    expect(posts.single.preloadedDetail!.description, 'Preloaded description');

    final req1 = adapter.requests[0];
    expect(req1.uri.toString(), startsWith('https://e926.net/posts.json'));
    expect(req1.uri.queryParameters['mode'], 'extended');
    expect(req1.uri.queryParameters['tags'], 'fox order:score');
    expect(req1.uri.queryParameters['page'], '2');
    expect(req1.uri.queryParameters['limit'], '40');
    expect(req1.headers['User-Agent'], E621ApiClient.userAgent);
    expect(req1.headers.containsKey('Authorization'), isFalse);

    final authed = SiteAccount(
      id: '2',
      host: 'e621.net',
      username: 'alice',
      apiKey: 'secret123',
    );
    await client.fetchPosts(account: authed);
    final req2 = adapter.requests[1];
    expect(req2.uri.toString(), startsWith('https://e621.net/posts.json'));
    expect(req2.headers['Authorization'], 'Basic YWxpY2U6c2VjcmV0MTIz');
  });

  test('autocompleteTags ignores short tokens and metatags, queries /tags/autocomplete.json', () async {
    final adapter = _StubHttpClientAdapter([
      _StubResponse(
        jsonEncode([
          {'id': 11, 'name': 'fox_tail', 'post_count': 420, 'category': 0},
        ]),
      ),
    ]);
    final dio = Dio()..httpClientAdapter = adapter;
    final client = E621ApiClient(
      dio: dio,
      rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      retryDelay: Duration.zero,
      maxRateLimitRetries: 1,
    );
    final account = SiteAccount(id: '1', host: 'e926.net');

    expect(await client.autocompleteTags(account: account, query: 'fo'), isEmpty);
    expect(await client.autocompleteTags(account: account, query: '-fo'), isEmpty);
    expect(
      await client.autocompleteTags(account: account, query: 'order:score'),
      isEmpty,
    );
    expect(adapter.requests, isEmpty);

    final suggestions = await client.autocompleteTags(
      account: account,
      query: '-fox',
    );
    expect(suggestions.single.name, 'fox_tail');
    expect(adapter.requests.single.uri.path, '/tags/autocomplete.json');
    expect(adapter.requests.single.uri.queryParameters['search[name_matches]'], 'fox');
  });

  test('verifyAccount checks /posts.json?limit=1 anonymously and /users/<name>.json with auth', () async {
    final adapter = _StubHttpClientAdapter([
      _StubResponse('[]', statusCode: 200),
      _StubResponse('{"success":false,"message":"Access Denied"}', statusCode: 401),
    ]);
    final dio = Dio()..httpClientAdapter = adapter;
    final client = E621ApiClient(
      dio: dio,
      rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      retryDelay: Duration.zero,
      maxRateLimitRetries: 1,
    );

    await client.verifyAccount(host: 'e926.net');
    expect(adapter.requests[0].uri.toString(), 'https://e926.net/posts.json?limit=1');

    await expectLater(
      () => client.verifyAccount(
        host: 'e621.net',
        username: 'alice',
        apiKey: 'wrong_key',
      ),
      throwsA(
        isA<ApiException>()
            .having((e) => e.isUnauthorized, 'isUnauthorized', isTrue)
            .having((e) => e.statusCode, 'statusCode', 401),
      ),
    );
    expect(adapter.requests[1].uri.path, '/users/alice.json');
    expect(adapter.requests[1].headers['Authorization'], isNotEmpty);
  });

  test('HTML 503 retries once and throws readable ApiException if still failing', () async {
    final adapter = _StubHttpClientAdapter([
      _StubResponse(
        '<html><body>503 Service Temporarily Unavailable</body></html>',
        statusCode: 503,
        contentType: 'text/html',
      ),
      _StubResponse(
        jsonEncode([
          {
            'id': 99,
            'file_ext': 'jpg',
            'width': 500,
            'height': 500,
            'duration': null,
            'preview_url': 'https://example.com/99.jpg',
            'preview_webp': null,
            'sample_url': null,
            'file_url': null,
            'score': 1,
            'fav_count': 1,
            'is_favorited': false,
            'rating': 's',
          },
        ]),
      ),
      _StubResponse(
        '<html><body>Cloudflare rate limit</body></html>',
        statusCode: 503,
        contentType: 'text/html',
      ),
      _StubResponse(
        '<html><body>Still unavailable</body></html>',
        statusCode: 503,
        contentType: 'text/html',
      ),
    ]);

    final dio = Dio()..httpClientAdapter = adapter;
    final client = E621ApiClient(
      dio: dio,
      rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      retryDelay: Duration.zero,
      maxRateLimitRetries: 1,
    );
    final account = SiteAccount(id: '1', host: 'e926.net');

    final recovered = await client.fetchPosts(account: account);
    expect(recovered.single.id, 99);
    expect(adapter.requests.length, 2);

    await expectLater(
      () => client.fetchPosts(account: account),
      throwsA(
        isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 503)
            .having((e) => e.isRateLimited, 'isRateLimited', isTrue),
      ),
    );
    expect(adapter.requests.length, 4);
  });

  test(
    'ApiRateLimiter fast-skips cancelled tokens without advancing clock and prioritizes high over low',
    () async {
      var fakeTime = DateTime(2026, 1, 1, 12, 0, 0);
      final executed = <String>[];
      final delayGate = Completer<void>();
      var delayCount = 0;

      final limiter = ApiRateLimiter(
        minInterval: const Duration(milliseconds: 500),
        lowPriorityMinInterval: const Duration(milliseconds: 500),
        maxConcurrent: 3,
        now: () => fakeTime,
        delay: (duration) async {
          delayCount++;
          if (delayCount == 1) {
            await delayGate.future;
          }
          fakeTime = fakeTime.add(duration);
        },
      );

      // First request dispatches immediately at 12:00:00.
      final f1 = limiter.schedule(() async {
        executed.add('first');
      });

      // Queue a low-priority request, a cancelled request, and a high-priority request
      // while the limiter is waiting on the first 500ms interval.
      final lowFuture = limiter.schedule(
        () async => executed.add('low'),
        priority: ApiRequestPriority.low,
      );
      final cancelledToken = CancelToken();
      final cancelledFuture = limiter.schedule(
        () async => executed.add('cancelled'),
        cancelToken: cancelledToken,
      );
      cancelledToken.cancel('User navigated away');
      final highFuture = limiter.schedule(
        () async => executed.add('high'),
        priority: ApiRequestPriority.high,
      );

      // Cancelled request rejects immediately without waiting for the gate.
      await expectLater(cancelledFuture, throwsA(isA<DioException>()));

      // Release the interval gate; high must run before low, and cancelled must never execute.
      delayGate.complete();
      await Future.wait([f1, lowFuture, highFuture]);

      expect(executed, ['first', 'high', 'low']);
      // Only 2 intervals elapsed (for high & low), NOT 3 (cancelled did not advance clock).
      expect(
        fakeTime.difference(DateTime(2026, 1, 1, 12, 0, 0)).inMilliseconds,
        1000,
      );
    },
  );

  test(
    'E621ApiClient does not auto-retry non-idempotent POST on 503 and decodes >64KB payloads via Isolate.run',
    () async {
      final largePosts = [
        for (var i = 1; i <= 120; i++)
          {
            'id': i,
            'rating': 's',
            'description': 'A' * 600,
            'files': {
              'meta': {'ext': 'png'},
              'original': {
                'width': 800,
                'height': 600,
                'url': 'https://static1.e926.net/data/$i.png',
              },
            },
            'stats': {
              'score': {'total': i},
              'fav_count': 1,
              'is_favorited': false,
            },
            'tags': {
              'general': ['fox'],
            },
          },
      ];
      final largeJson = jsonEncode(largePosts);
      expect(largeJson.length, greaterThan(65536));

      final adapter = _StubHttpClientAdapter([
        _StubResponse('Service Unavailable', statusCode: 503),
        _StubResponse(largeJson),
      ]);
      final dio = Dio()..httpClientAdapter = adapter;
      final client = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        retryDelay: Duration.zero,
      );
      final authed = SiteAccount(
        id: '2',
        host: 'https://e621.net',
        username: 'alice',
        apiKey: 'secret',
      );

      // POST 503 must NOT retry automatically (prevents duplicate votes/comments).
      await expectLater(
        () => client.votePost(account: authed, postId: 1, score: 1),
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'statusCode', 503)
              .having((e) => e.isRateLimited, 'isRateLimited', isTrue),
        ),
      );
      expect(adapter.requests.length, 1);

      // Large (>64KB) GET /posts.json payload parses cleanly via Isolate.run.
      final parsed = await client.fetchPosts(account: authed);
      expect(parsed.length, 120);
      expect(parsed.first.id, 1);
      expect(parsed.last.id, 120);

      client.close();
    },
  );

  test(
    'getEndpointJson and runWithRequestPriority route priorities while explicit high preempts low',
    () async {
      final executedPaths = <String>[];
      final delayGate = Completer<void>();
      var delayCount = 0;

      final limiter = ApiRateLimiter(
        minInterval: const Duration(milliseconds: 50),
        maxConcurrent: 3,
        delay: (duration) async {
          delayCount++;
          if (delayCount == 1) {
            await delayGate.future;
          }
        },
      );

      final adapter = _DynamicAdapter((options) async {
        executedPaths.add(options.uri.path);
        if (options.uri.path == '/posts.json') {
          return ResponseBody.fromString(
            jsonEncode({'posts': []}),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json; charset=utf-8'],
            },
          );
        }
        if (options.uri.path == '/users.json') {
          return ResponseBody.fromString(
            jsonEncode([]),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json; charset=utf-8'],
            },
          );
        }
        if (options.uri.path == '/posts/1/votes.json') {
          return ResponseBody.fromString(
            jsonEncode({'score': 1, 'our_score': 1}),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json; charset=utf-8'],
            },
          );
        }
        return ResponseBody.fromString(
          jsonEncode([]),
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json; charset=utf-8'],
          },
        );
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final client = E621ApiClient(
        dio: dio,
        rateLimiter: limiter,
        retryDelay: Duration.zero,
      );
      final authed = SiteAccount(
        id: '2',
        host: 'https://e621.net',
        username: 'alice',
        apiKey: 'secret',
      );

      // Occupy the initial immediate dispatch slot.
      final first = client.getEndpointJson(
        account: authed,
        path: '/first.json',
      );

      // Queue low-priority calls directly and via runWithRequestPriority.
      final lowEndpoint = client.getEndpointJson(
        account: authed,
        path: '/low_endpoint.json',
        priority: ApiRequestPriority.low,
      );
      late Future<dynamic> zonedLow;
      late Future<dynamic> zonedVote;
      E621ApiClient.runWithRequestPriority(ApiRequestPriority.low, () {
        zonedLow = client.fetchUsernamesByIds(account: authed, userIds: [1]);
        // Explicit high-priority actions must retain high priority even inside a low zone.
        zonedVote = client.votePost(account: authed, postId: 1, score: 1);
      });
      final highEndpoint = client.getEndpointJson(
        account: authed,
        path: '/high_endpoint.json',
        priority: ApiRequestPriority.high,
      );

      delayGate.complete();
      await Future.wait([first, lowEndpoint, zonedLow, zonedVote, highEndpoint]);

      expect(executedPaths.first, '/first.json');
      final voteIdx = executedPaths.indexOf('/posts/1/votes.json');
      final highIdx = executedPaths.indexOf('/high_endpoint.json');
      final lowIdx = executedPaths.indexOf('/low_endpoint.json');
      final usersIdx = executedPaths.indexOf('/users.json');
      expect(voteIdx, lessThan(lowIdx));
      expect(highIdx, lessThan(lowIdx));
      expect(voteIdx, lessThan(usersIdx));
      expect(highIdx, lessThan(usersIdx));
      client.close();
    },
  );

  test(
    'uploadPost fast-cancels when queued, parses x-api-limit, and throws ApiException on empty/non-JSON 200',
    () async {
      final delayGate = Completer<void>();
      var delayCount = 0;
      final limiter = ApiRateLimiter(
        minInterval: const Duration(milliseconds: 50),
        delay: (_) async {
          delayCount++;
          if (delayCount == 1) {
            await delayGate.future;
          }
        },
      );

      final adapter = _DynamicAdapter((options) async {
        if (options.uri.path == '/occupy.json') {
          return ResponseBody.fromString('[]', 200);
        }
        if (options.queryParameters['case'] == 'empty' ||
            options.data.toString().contains('empty')) {
          return ResponseBody.fromString('', 200, headers: {
            'x-api-limit': ['48'],
          });
        }
        return ResponseBody.fromString('<html>not json</html>', 200, headers: {
          'x-api-limit': ['47'],
        });
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final client = E621ApiClient(
        dio: dio,
        rateLimiter: limiter,
        retryDelay: Duration.zero,
      );
      final authed = SiteAccount(
        id: '2',
        host: 'https://e621.net',
        username: 'alice',
        apiKey: 'secret',
      );

      final occupy = client.getEndpointJson(account: authed, path: '/occupy.json');
      final cancelToken = CancelToken();
      final cancelledUpload = client.uploadPost(
        account: authed,
        request: const PostUploadRequest(
          directUrl: 'https://example.com/a.png',
          tagString: 'fox',
          rating: 's',
        ),
        cancelToken: cancelToken,
      );
      cancelToken.cancel('User aborted');

      await expectLater(
        cancelledUpload,
        throwsA(
          isA<ApiException>().having((e) => e.isCancelled, 'isCancelled', isTrue),
        ),
      );
      delayGate.complete();
      await occupy;
      expect(adapter.requests.where((r) => r.uri.path == '/uploads.json'), isEmpty);

      // Non-JSON 200 body parses x-api-limit and throws ApiException (not FormatException).
      await expectLater(
        () => client.uploadPost(
          account: authed,
          request: const PostUploadRequest(
            directUrl: 'https://example.com/a.png',
            tagString: 'fox',
            rating: 's',
          ),
        ),
        throwsA(
          isA<ApiException>().having((e) => e.statusCode, 'statusCode', 200),
        ),
      );
      expect(client.remainingApiWriteLimit, 47);
      client.close();
    },
  );

  test(
    'GET retries once on receiveTimeout/connectionTimeout/connectionError, POST does not, and timeout maps to friendly message',
    () async {
      var calls = 0;
      final adapter = _DynamicAdapter((options) async {
        calls++;
        if (options.uri.path == '/recover.json' && calls == 1) {
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.receiveTimeout,
            message: 'Receiving data took longer than 20000ms',
          );
        }
        if (options.uri.path == '/recover.json') {
          return ResponseBody.fromString(
            jsonEncode({'ok': true}),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        }
        if (options.uri.path == '/always_timeout.json') {
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.connectionTimeout,
            message: 'Raw socket timeout trace',
          );
        }
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.receiveTimeout,
          message: 'Post timeout',
        );
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final client = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        retryDelay: Duration.zero,
      );
      final authed = SiteAccount(
        id: '2',
        host: 'https://e621.net',
        username: 'alice',
        apiKey: 'secret',
      );

      final recovered = await client.getEndpointJson(
        account: authed,
        path: '/recover.json',
      );
      expect(recovered, {'ok': true});
      expect(calls, 2);

      calls = 0;
      await expectLater(
        () => client.getEndpointJson(
          account: authed,
          path: '/always_timeout.json',
        ),
        throwsA(
          isA<ApiException>().having(
            (e) => e.message,
            'message',
            'Request timed out. Check your connection and try again.',
          ),
        ),
      );
      expect(calls, 2);

      calls = 0;
      await expectLater(
        () => client.votePost(account: authed, postId: 1, score: 1),
        throwsA(isA<ApiException>()),
      );
      expect(calls, 1);
      client.close();
    },
  );

  test(
    'JSON parsing helpers tolerate mismatched types, close() prevents StateError, fetchUsername skips <=0, and _extractErrorMessage handles error/errors list',
    () async {
      final tag = E621TagInfo.fromJson({
        'id': '42',
        'name': 123,
        'category': '1',
        'post_count': '99',
      });
      expect(tag.id, 42);
      expect(tag.name, '');
      expect(tag.category, 1);
      expect(tag.postCount, 99);

      final wiki = WikiPageSummary.fromJson({
        'id': '7',
        'title': 99,
        'body': false,
      });
      expect(wiki.id, 7);
      expect(wiki.title, '');
      expect(wiki.body, '');

      final export = DbExportEntry.fromJson({
        'name': 1,
        'file_name': 2,
        'file_size': '1024',
        'checksum': null,
        'url': 3,
      });
      expect(export.fileSize, 1024);
      expect(export.name, '');

      final adapter = _DynamicAdapter((options) async {
        if (options.uri.path == '/tags.json') {
          return ResponseBody.fromString(
            jsonEncode([
              {'id': '10', 'name': 'fox', 'category': '0', 'post_count': '50'},
              {'id': 11, 'name': 999, 'category': 0},
            ]),
            200,
          );
        }
        if (options.uri.path == '/avoid_postings.json') {
          return ResponseBody.fromString(
            jsonEncode([
              {'is_active': true, 'details': 12345},
            ]),
            200,
          );
        }
        if (options.uri.path == '/posts/999.json') {
          return ResponseBody.fromString(
            jsonEncode({'success': false, 'reason': 'Post not found'}),
            200,
          );
        }
        if (options.uri.path == '/err_str.json') {
          return ResponseBody.fromString(
            jsonEncode({'error': 'Invalid parameter'}),
            422,
          );
        }
        if (options.uri.path == '/err_list.json') {
          return ResponseBody.fromString(
            jsonEncode({
              'errors': ['Tag limit reached', 'Invalid rating'],
            }),
            422,
          );
        }
        return ResponseBody.fromString('[]', 200);
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final client = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        retryDelay: Duration.zero,
      );
      final anon = SiteAccount(id: '1', host: 'https://e926.net');

      // fetchUsername(userId <= 0) makes zero network requests.
      expect(await client.fetchUsername(account: anon, userId: 0), isNull);
      expect(await client.fetchUsername(account: anon, userId: -5), isNull);
      expect(adapter.requests, isEmpty);

      final cats = await client.fetchTagCategories(
        account: anon,
        tagNames: ['fox'],
      );
      expect(cats, {'fox': 0});

      final fuzzy = await client.searchTagsFuzzy(account: anon, query: 'fox');
      expect(fuzzy.single.id, 10);
      expect(fuzzy.single.postCount, 50);

      expect(
        await client.fetchAvoidPostingDetails(account: anon, artistName: 'a'),
        isNull,
      );

      await expectLater(
        () => client.fetchPostDetail(account: anon, postId: 999),
        throwsA(
          isA<ApiException>().having((e) => e.message, 'message', 'Post not found'),
        ),
      );

      await expectLater(
        () => client.getEndpointJson(account: anon, path: '/err_str.json'),
        throwsA(
          isA<ApiException>().having((e) => e.message, 'message', 'Invalid parameter'),
        ),
      );

      await expectLater(
        () => client.getEndpointJson(account: anon, path: '/err_list.json'),
        throwsA(
          isA<ApiException>().having(
            (e) => e.message,
            'message',
            'Tag limit reached; Invalid rating',
          ),
        ),
      );

      client.close();
      await expectLater(
        () => client.fetchPosts(account: anon),
        throwsA(
          isA<ApiException>().having((e) => e.isCancelled, 'isCancelled', isTrue),
        ),
      );
    },
  );

  test(
    'ApiRateLimiter defaults to 600ms normal/high and 900ms low priority spacing',
    () async {
      var fakeTime = DateTime(2026, 1, 1, 12, 0, 0);
      final recordedDelays = <Duration>[];
      final limiter = ApiRateLimiter(
        now: () => fakeTime,
        delay: (duration) async {
          recordedDelays.add(duration);
          fakeTime = fakeTime.add(duration);
        },
      );
      expect(limiter.minInterval, const Duration(milliseconds: 600));
      expect(limiter.lowPriorityMinInterval, const Duration(milliseconds: 900));

      await limiter.schedule(() async => 'first');
      await limiter.schedule(() async => 'normal');
      await limiter.schedule(
        () async => 'low',
        priority: ApiRequestPriority.low,
      );

      expect(recordedDelays, const [
        Duration(milliseconds: 600),
        Duration(milliseconds: 900),
      ]);
    },
  );

  for (final withBackoff in [false, true]) {
    test(
      'ApiRateLimiter wakes a low-priority wait for foreground work '
      '${withBackoff ? 'and respects an extended backoff' : 'at normal spacing'}',
      () async {
        final start = DateTime.utc(2026, 1, 1);
        var ms = 0;
        final waits = <({int until, Completer<void> done})>[];
        final dispatched = <(String, int)>[];
        final limiter = ApiRateLimiter(
          now: () => start.add(Duration(milliseconds: ms)),
          delay: (duration) {
            final completion = Completer<void>();
            waits.add((until: ms + duration.inMilliseconds, done: completion));
            return completion.future;
          },
        );

        Future<void> advanceTo(int nextMs) async {
          ms = nextMs;
          for (final wait in waits) {
            if (wait.until <= ms && !wait.done.isCompleted) {
              wait.done.complete();
            }
          }
          await Future<void>.delayed(Duration.zero);
        }

        await limiter.schedule(() async => dispatched.add(('first', ms)));
        final low = limiter.schedule(
          () async => dispatched.add(('low', ms)),
          priority: ApiRequestPriority.low,
        );
        expect(waits.map((wait) => wait.until), [900]);

        await advanceTo(200);
        if (withBackoff) limiter.applyBackoff(const Duration(seconds: 1));
        final high = limiter.schedule(
          () async => dispatched.add(('high', ms)),
          priority: ApiRequestPriority.high,
        );
        await advanceTo(200);

        final highAt = withBackoff ? 1200 : 600;
        expect(waits.map((wait) => wait.until), [900, highAt]);
        await advanceTo(highAt - 1);
        expect(dispatched, [('first', 0)]);
        await advanceTo(highAt);
        expect(dispatched, [('first', 0), ('high', highAt)]);

        // An injected wait cannot be cancelled. Completing the obsolete one
        // does not dispatch or reschedule any work.
        if (!withBackoff) await advanceTo(900);
        expect(waits.map((wait) => wait.until), [900, highAt, highAt + 900]);
        await advanceTo(highAt + 900);
        await Future.wait([high, low]);
        expect(dispatched, [
          ('first', 0),
          ('high', highAt),
          ('low', highAt + 900),
        ]);
      },
    );
  }

  testWidgets('ApiRateLimiter cancels the obsolete background timer', (
    tester,
  ) async {
    final limiter = ApiRateLimiter(now: tester.binding.clock.now);
    final start = tester.binding.clock.now();
    await limiter.schedule(() async {});

    final token = CancelToken();
    final low = limiter.schedule(
      () async => fail('Cancelled background work dispatched'),
      cancelToken: token,
      priority: ApiRequestPriority.low,
    );
    final lowCancelled = expectLater(low, throwsA(isA<DioException>()));
    await tester.pump(const Duration(milliseconds: 200));
    final high = limiter.schedule(
      () async => tester.binding.clock.now().difference(start),
      priority: ApiRequestPriority.high,
    );
    token.cancel();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(await high, const Duration(milliseconds: 600));
    await lowCancelled;
    // The fake-clock harness also verifies there is no pending 900ms timer.
  });

  test(
    'ApiRateLimiter.applyBackoff enforces shared monotonic cooldown across queued requests',
    () async {
      var fakeTime = DateTime(2026, 1, 1, 12, 0, 0);
      final recordedDelays = <Duration>[];
      final limiter = ApiRateLimiter(
        minInterval: Duration.zero,
        now: () => fakeTime,
        delay: (duration) async {
          recordedDelays.add(duration);
          fakeTime = fakeTime.add(duration);
        },
      );

      limiter.applyBackoff(const Duration(seconds: 4));
      // Shorter backoff does not shrink existing cooldown.
      limiter.applyBackoff(const Duration(seconds: 1));
      await limiter.schedule(() async => 'after_backoff');
      expect(recordedDelays, const [Duration(seconds: 4)]);

      // Excessively large backoff is clamped to 60s.
      recordedDelays.clear();
      limiter.applyBackoff(const Duration(minutes: 5));
      await limiter.schedule(() async => 'clamped');
      expect(recordedDelays, const [Duration(seconds: 60)]);
    },
  );

  test(
    'E621ApiClient.parseRetryAfter handles delta-seconds, IMF-fixdate, and [1s, 60s] bounds',
    () {
      final now = DateTime.utc(2026, 1, 1, 12, 0, 0);
      expect(E621ApiClient.parseRetryAfter(null, now: () => now), isNull);
      expect(E621ApiClient.parseRetryAfter('   ', now: () => now), isNull);
      expect(
        E621ApiClient.parseRetryAfter('0', now: () => now),
        const Duration(seconds: 1),
      );
      expect(
        E621ApiClient.parseRetryAfter('7', now: () => now),
        const Duration(seconds: 7),
      );
      expect(
        E621ApiClient.parseRetryAfter('180', now: () => now),
        const Duration(seconds: 60),
      );
      expect(
        E621ApiClient.parseRetryAfter(
          'Thu, 01 Jan 2026 12:00:15 GMT',
          now: () => now,
        ),
        const Duration(seconds: 15),
      );
      expect(
        E621ApiClient.parseRetryAfter(
          'Thu, 01 Jan 2026 12:05:00 GMT',
          now: () => now,
        ),
        const Duration(seconds: 60),
      );
      expect(
        E621ApiClient.parseRetryAfter(
          'Thu, 01 Jan 2026 11:59:00 GMT',
          now: () => now,
        ),
        const Duration(seconds: 1),
      );
      expect(
        E621ApiClient.parseRetryAfter('invalid-date', now: () => now),
        isNull,
      );
    },
  );

  test(
    'E621ApiClient retries 429/503 up to maxRateLimitRetries (default 2 = 3 attempts) with exponential backoff, Retry-After, and shared limiter cooldown',
    () async {
      var fakeTime = DateTime(2026, 1, 1, 12, 0, 0);
      final clientDelays = <Duration>[];
      final limiterDelays = <Duration>[];
      final limiter = ApiRateLimiter(
        minInterval: Duration.zero,
        now: () => fakeTime,
        delay: (d) async {
          limiterDelays.add(d);
          fakeTime = fakeTime.add(d);
        },
      );

      var postRequests = 0;
      final adapter = _DynamicAdapter((options) async {
        if (options.uri.path == '/posts.json') {
          postRequests++;
          if (postRequests == 1) {
            return ResponseBody.fromString(
              '{"success":false,"message":"rate limited"}',
              429,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
                'retry-after': ['3'],
              },
            );
          }
          if (postRequests == 2) {
            return ResponseBody.fromString(
              '<html>503</html>',
              503,
              headers: {
                Headers.contentTypeHeader: ['text/html'],
              },
            );
          }
          return ResponseBody.fromString(
            jsonEncode([
              {
                'id': 321,
                'file_ext': 'png',
                'width': 400,
                'height': 400,
                'duration': null,
                'preview_url': 'https://example.com/321.jpg',
                'preview_webp': null,
                'sample_url': null,
                'file_url': null,
                'score': 5,
                'fav_count': 2,
                'is_favorited': false,
                'rating': 's',
              },
            ]),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        }
        return ResponseBody.fromString(
          '{"ok":true}',
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      });

      final enteredFirstClientDelay = Completer<void>();
      final clientDelayGate = Completer<void>();
      var clientDelayCount = 0;
      final client = E621ApiClient(
        dio: Dio()..httpClientAdapter = adapter,
        rateLimiter: limiter,
        retryDelay: const Duration(seconds: 1),
        delay: (d) async {
          clientDelayCount++;
          clientDelays.add(d);
          if (clientDelayCount == 1) {
            enteredFirstClientDelay.complete();
            await clientDelayGate.future;
          }
          fakeTime = fakeTime.add(d);
        },
        now: () => fakeTime,
      );
      expect(client.maxRateLimitRetries, 2);

      final account = SiteAccount(id: '1', host: 'e926.net');
      // Start first request; once it hits 429 and enters backoff delay, schedule sibling.
      final postsFuture = client.fetchPosts(account: account);
      await enteredFirstClientDelay.future;
      final siblingFuture = client.getEndpointJson(
        account: account,
        path: '/tags.json',
      );
      await Future<void>.delayed(Duration.zero);
      clientDelayGate.complete();

      final posts = await postsFuture;
      final sibling = await siblingFuture;
      expect(posts.single.id, 321);
      expect(sibling, {'ok': true});
      expect(postRequests, 3);
      expect(clientDelays.length, 2);
      // Attempt 0 respected Retry-After: 3s (>= 3000ms).
      expect(clientDelays[0], greaterThanOrEqualTo(const Duration(seconds: 3)));
      // Attempt 1 used exponential backoff: 1s * 2^1 + jitter [0..250ms].
      expect(
        clientDelays[1].inMilliseconds,
        inInclusiveRange(2000, 2250),
      );
      // Shared rateLimiter observed non-zero cooldown delays from applyBackoff.
      expect(limiterDelays, isNotEmpty);
      client.close();
    },
  );

  group('E621ApiClient redirect and redaction security', () {
    test('strips Authorization on cross-origin 302 redirect and preserves it on same-origin 302', () async {
      final adapter = _DynamicAdapter((options) async {
        if (options.uri.host == 'e621.net' && options.uri.path == '/cross.json') {
          return ResponseBody.fromString(
            '',
            302,
            headers: {
              'location': ['https://mirror.example.org/cross.json'],
            },
          );
        }
        if (options.uri.host == 'e621.net' && options.uri.path == '/same.json') {
          return ResponseBody.fromString(
            '',
            302,
            headers: {
              'location': ['https://e621.net/same_target.json'],
            },
          );
        }
        return ResponseBody.fromString(
          '{"ok":true}',
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json; charset=utf-8'],
          },
        );
      });

      final client = E621ApiClient(
        dio: Dio()..httpClientAdapter = adapter,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        retryDelay: Duration.zero,
      );
      final authed = SiteAccount(
        id: '1',
        host: 'https://e621.net',
        username: 'alice',
        apiKey: 'secret_key_123',
      );

      // Cross-origin redirect strips Authorization.
      await client.getEndpointJson(account: authed, path: '/cross.json');
      expect(adapter.requests.length, 2);
      expect(adapter.requests[0].headers['Authorization'], isNotNull);
      expect(adapter.requests[1].headers.containsKey('Authorization'), isFalse);

      adapter.requests.clear();

      // Same-origin redirect preserves Authorization.
      await client.getEndpointJson(account: authed, path: '/same.json');
      expect(adapter.requests.length, 2);
      expect(adapter.requests[0].headers['Authorization'], isNotNull);
      expect(adapter.requests[1].headers['Authorization'], isNotNull);
    });

    test('caps redirects at 5 hops and blocks https->http downgrade redirects', () async {
      final adapter = _DynamicAdapter((options) async {
        if (options.uri.path == '/downgrade.json') {
          return ResponseBody.fromString(
            '',
            302,
            headers: {
              'location': ['http://e621.net/downgraded.json'],
            },
          );
        }
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': ['https://e621.net/loop.json'],
          },
        );
      });

      final client = E621ApiClient(
        dio: Dio()..httpClientAdapter = adapter,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        retryDelay: Duration.zero,
      );
      final anon = SiteAccount(id: '1', host: 'https://e621.net');

      await expectLater(
        () => client.getEndpointJson(account: anon, path: '/downgrade.json'),
        throwsA(isA<ApiException>()),
      );
      await expectLater(
        () => client.getEndpointJson(account: anon, path: '/loop.json'),
        throwsA(
          isA<ApiException>().having(
            (e) => e.message,
            'message',
            contains('Too many redirects'),
          ),
        ),
      );
    });

    test('sanitizes DioException error messages so URLs/tokens are not leaked', () async {
      final adapter = _DynamicAdapter((options) async {
        throw DioException(
          requestOptions: options,
          response: Response(requestOptions: options, statusCode: 500),
          type: DioExceptionType.badResponse,
          message: 'Error with https://e621.net/posts.json?token=Bearer_Secret123',
        );
      });

      final client = E621ApiClient(
        dio: Dio()..httpClientAdapter = adapter,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        retryDelay: Duration.zero,
      );
      final anon = SiteAccount(id: '1', host: 'https://e621.net');

      await expectLater(
        () => client.getEndpointJson(account: anon, path: '/err.json'),
        throwsA(
          isA<ApiException>().having(
            (e) => e.message,
            'message',
            allOf(
              isNot(contains('Bearer_Secret123')),
              isNot(contains('?token=')),
            ),
          ),
        ),
      );
    });
  });
}

class _DynamicAdapter implements HttpClientAdapter {
  _DynamicAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}
