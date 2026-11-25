import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/social/post_comments_api.dart';
import 'package:flutter_test/flutter_test.dart';

class _CommentsAdapter implements HttpClientAdapter {
  _CommentsAdapter(this.handler);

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

ResponseBody _json(Object body) => ResponseBody.fromString(
  jsonEncode(body),
  200,
  headers: {
    Headers.contentTypeHeader: ['application/json; charset=utf-8'],
  },
);

Map<String, dynamic> _commentJson({
  required int id,
  required int postId,
  String body = 'Nice work!',
}) => {
  'id': id,
  'post_id': postId,
  'creator_id': 10,
  'creator_name': 'commenter',
  'body': body,
  'score': 1,
};

void main() {
  final account = SiteAccount(
    id: 'acc_1',
    host: 'https://e926.net',
    username: 'snuffy',
    apiKey: 'secret',
  );

  setUp(() {
    PostCommentsCache.instance.clear();
  });

  test(
    'prefetchCommentsForPosts defaults to ApiRequestPriority.low and yields to normal/high calls',
    () async {
      final order = <String>[];
      final gate = Completer<void>();
      var delayCount = 0;

      final limiter = ApiRateLimiter(
        minInterval: const Duration(milliseconds: 25),
        maxConcurrent: 3,
        delay: (_) async {
          delayCount++;
          if (delayCount == 1) {
            await gate.future;
          }
        },
      );

      final adapter = _CommentsAdapter((options) async {
        order.add(options.uri.path);
        return _json([]);
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final client = E621ApiClient(
        dio: dio,
        rateLimiter: limiter,
        retryDelay: Duration.zero,
      );

      final occupy = client.getEndpointJson(account: account, path: '/first.json');
      final prefetch = PostCommentsApi(client).prefetchCommentsForPosts(
        account: account,
        postIds: const [1, 2],
      );
      final foreground = client.getEndpointJson(
        account: account,
        path: '/foreground.json',
        priority: ApiRequestPriority.normal,
      );

      gate.complete();
      await Future.wait([occupy, prefetch, foreground]);

      expect(order, ['/first.json', '/foreground.json', '/comments.json']);
      client.close();
    },
  );

  test(
    'prefetchCommentsForPosts respects maxPosts while skipping already-cached posts and runs batches concurrently',
    () async {
      PostCommentsCache.instance.put(
        account,
        1,
        const [PostCommentItem(id: 1, postId: 1, body: 'already cached')],
      );

      var inFlight = 0;
      var maxObservedInFlight = 0;
      final firstBatchArrived = Completer<void>();
      final secondBatchArrived = Completer<void>();
      final releaseBatches = Completer<void>();

      final adapter = _CommentsAdapter((options) async {
        inFlight++;
        if (inFlight > maxObservedInFlight) {
          maxObservedInFlight = inFlight;
        }
        if (inFlight == 1 && !firstBatchArrived.isCompleted) {
          firstBatchArrived.complete();
        }
        if (inFlight == 2 && !secondBatchArrived.isCompleted) {
          secondBatchArrived.complete();
        }
        await releaseBatches.future;
        inFlight--;

        final ids = (options.uri.queryParameters['search[post_id]'] ?? '')
            .split(',')
            .map(int.parse)
            .toList();
        return _json([
          for (final id in ids) _commentJson(id: id * 10, postId: id),
        ]);
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final client = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(
          minInterval: Duration.zero,
          maxConcurrent: 3,
        ),
        retryDelay: Duration.zero,
      );

      // Post 1 is already cached, so maxPosts: 40 should fetch posts 2..41 in 2 concurrent batches of 20.
      final future = PostCommentsApi(client).prefetchCommentsForPosts(
        account: account,
        postIds: List<int>.generate(100, (i) => i + 1),
        batchSize: 20,
        maxPosts: 40,
      );

      await Future.wait([firstBatchArrived.future, secondBatchArrived.future]);
      releaseBatches.complete();
      await future;

      expect(maxObservedInFlight, 2);
      expect(adapter.requests.length, 2);
      expect(PostCommentsCache.instance.contains(account, 41), isTrue);
      expect(PostCommentsCache.instance.contains(account, 42), isFalse);
      client.close();
    },
  );

  test(
    'prefetchCommentsForPosts does not starve cancelled keys and avoids poisoning cache on 320-cap truncation',
    () async {
      final firstStarted = Completer<void>();
      final releaseFirst = Completer<void>();
      var callIndex = 0;

      final adapter = _CommentsAdapter((options) async {
        callIndex++;
        if (callIndex == 1) {
          firstStarted.complete();
          await releaseFirst.future;
          return _json([]);
        }
        if (options.uri.queryParameters['search[post_id]'] == '701,702') {
          return _json([
            _commentJson(id: 9001, postId: 701, body: 'Fresh after cancel'),
          ]);
        }
        // Return exactly 320 comments to simulate truncation.
        return _json([
          for (var i = 0; i < 320; i++)
            _commentJson(id: 10000 + i, postId: 801),
        ]);
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final client = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        retryDelay: Duration.zero,
      );
      final api = PostCommentsApi(client);

      final cancelA = CancelToken();
      final futureA = api.prefetchCommentsForPosts(
        account: account,
        postIds: const [701, 702],
        cancelToken: cancelA,
      );
      await firstStarted.future;
      cancelA.cancel('Page changed');

      // Immediately start call B for the same IDs before call A finishes unwinding.
      await api.prefetchCommentsForPosts(
        account: account,
        postIds: const [701, 702],
      );
      releaseFirst.complete();
      await futureA;

      expect(
        PostCommentsCache.instance.get(account, 701)?.single.body,
        'Fresh after cancel',
      );
      expect(PostCommentsCache.instance.get(account, 702), isEmpty);

      // Truncated 320-comment response must NOT poison PostCommentsCache.
      await api.prefetchCommentsForPosts(
        account: account,
        postIds: const [801, 802],
      );
      expect(PostCommentsCache.instance.contains(account, 801), isFalse);
      expect(PostCommentsCache.instance.contains(account, 802), isFalse);
      client.close();
    },
  );
}
