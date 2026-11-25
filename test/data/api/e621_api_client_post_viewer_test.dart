import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:flutter_test/flutter_test.dart';

class _StubResponse {
  _StubResponse(this.body, {this.statusCode = 200});

  final String body;
  final int statusCode;
  final String contentType = 'application/json; charset=utf-8';
}

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(List<_StubResponse> responses)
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
        ? _StubResponse('{}')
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

E621ApiClient _makeClient(_StubAdapter adapter) {
  final dio = Dio()..httpClientAdapter = adapter;
  return E621ApiClient(
    dio: dio,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
    retryDelay: Duration.zero,
  );
}

void main() {
  final anon = SiteAccount(id: 'anon', host: 'e926.net');
  final signedIn = SiteAccount(
    id: 'auth',
    host: 'e621.net',
    username: 'snuffy',
    apiKey: 'secret_key',
  );

  test('fetchPostDetail loads full post JSON with User-Agent and host', () async {
    final adapter = _StubAdapter([
      _StubResponse(
        jsonEncode({
          'post': {
            'id': 4005902,
            'rating': 's',
            'file': {
              'width': 1200,
              'height': 800,
              'ext': 'png',
              'size': 500000,
              'md5': 'deadbeef',
              'url': 'https://static1.e926.net/full.png',
            },
            'score': {'up': 10, 'down': -1, 'total': 9},
            'fav_count': 24,
            'is_favorited': false,
            'tags': {
              'artist': ['artist_a'],
              'species': ['fox'],
            },
            'sources': ['https://example.com/art'],
            'relationships': {
              'parent_id': 100,
              'children': [200, 201],
            },
            'uploader_id': 77,
          },
        }),
      ),
    ]);

    final client = _makeClient(adapter);
    final detail = await client.fetchPostDetail(
      account: anon,
      postId: 4005902,
    );

    expect(detail.id, 4005902);
    expect(detail.artists, ['artist_a']);
    expect(detail.tagsByCategory[PostTagCategory.species], ['fox']);
    expect(detail.favCount, 24);
    expect(
      adapter.requests.single.uri.toString(),
      'https://e926.net/posts/4005902.json?mode=extended',
    );
    expect(adapter.requests.single.headers['User-Agent'], E621ApiClient.userAgent);
    expect(adapter.requests.single.headers['Authorization'], isNull);
  });

  test('fetchPostsByIds batches IDs into one thumbnail query and chunks >40', () async {
    final adapter = _StubAdapter([
      _StubResponse(
        jsonEncode([
          {'id': 10, 'file_ext': 'jpg', 'width': 400, 'height': 300, 'score': 5, 'fav_count': 2, 'rating': 's'},
          {'id': 20, 'file_ext': 'png', 'width': 500, 'height': 500, 'score': 8, 'fav_count': 3, 'rating': 's'},
        ]),
      ),
    ]);

    final client = _makeClient(adapter);
    expect(await client.fetchPostsByIds(account: anon, ids: const []), isEmpty);
    expect(adapter.requests, isEmpty);

    final posts = await client.fetchPostsByIds(
      account: anon,
      ids: [10, 20, 10],
    );
    expect(posts.map((p) => p.id), [10, 20]);
    expect(adapter.requests.length, 1);
    expect(adapter.requests.single.queryParameters['mode'], 'thumbnail');
    expect(adapter.requests.single.queryParameters['tags'], 'id:10,20');
    expect(adapter.requests.single.queryParameters['limit'], 2);

    // Chunking > 40 IDs
    final chunkAdapter = _StubAdapter([
      _StubResponse(jsonEncode([])),
      _StubResponse(jsonEncode([])),
    ]);
    final chunkClient = _makeClient(chunkAdapter);
    await chunkClient.fetchPostsByIds(
      account: anon,
      ids: List.generate(45, (i) => i + 1),
    );
    expect(chunkAdapter.requests.length, 2);
  });

  test('fetchUsername returns user name and returns null on 404', () async {
    final adapter = _StubAdapter([
      _StubResponse(jsonEncode({'id': 999, 'name': 'uploader_fox'})),
      _StubResponse('{"message":"not found"}', statusCode: 404),
    ]);

    final client = _makeClient(adapter);
    expect(await client.fetchUsername(account: anon, userId: 999), 'uploader_fox');
    expect(await client.fetchUsername(account: anon, userId: 404), isNull);
    expect(adapter.requests.first.uri.toString(), 'https://e926.net/users/999.json');
  });

  test('votePost requires authentication and sends POST /posts/<id>/votes.json', () async {
    final adapter = _StubAdapter([
      _StubResponse(jsonEncode({'score': 43, 'up': 45, 'down': -2, 'our_score': 1})),
    ]);
    final client = _makeClient(adapter);

    await expectLater(
      () => client.votePost(account: anon, postId: 42, score: 1),
      throwsA(
        isA<ApiException>().having((e) => e.isUnauthorized, 'isUnauthorized', isTrue),
      ),
    );
    expect(adapter.requests, isEmpty);

    final result = await client.votePost(account: signedIn, postId: 42, score: 1);
    expect(result.score, 43);
    expect(result.ourScore, 1);
    expect(adapter.requests.single.method, 'POST');
    expect(adapter.requests.single.uri.path, '/posts/42/votes.json');
    expect(adapter.requests.single.queryParameters['score'], 1);
    expect(adapter.requests.single.queryParameters['no_unvote'], false);
    expect(adapter.requests.single.headers['Authorization'], signedIn.authorizationHeader);
  });

  test('addFavorite and removeFavorite preserve real fav_count and send proper verbs', () async {
    final adapter = _StubAdapter([
      _StubResponse(
        jsonEncode({
          'post': {
            'id': 42,
            'fav_count': 15,
            'is_favorited': true,
            'score': {'up': 10, 'down': 0, 'total': 10},
            'file': {'width': 100, 'height': 100, 'ext': 'png', 'size': 1000},
          },
        }),
        statusCode: 201,
      ),
      _StubResponse('', statusCode: 204),
    ]);
    final client = _makeClient(adapter);

    final updated = await client.addFavorite(account: signedIn, postId: 42);
    expect(updated, isNotNull);
    expect(updated!.favCount, 15);
    expect(updated.isFavorited, isTrue);
    expect(adapter.requests[0].method, 'POST');
    expect(adapter.requests[0].uri.path, '/favorites.json');
    expect(adapter.requests[0].queryParameters['post_id'], 42);

    await client.removeFavorite(account: signedIn, postId: 42);
    expect(adapter.requests[1].method, 'DELETE');
    expect(adapter.requests[1].uri.path, '/favorites/42.json');
  });

  test('addFavorite parses modern {post_id, favorite_count} response and avoids zeroing count on empty map', () async {
    final adapter = _StubAdapter([
      _StubResponse(
        jsonEncode({'post_id': 42, 'favorite_count': 157}),
        statusCode: 201,
      ),
      _StubResponse(jsonEncode({'post_id': 42}), statusCode: 201),
    ]);
    final client = _makeClient(adapter);

    final modern = await client.addFavorite(account: signedIn, postId: 42);
    expect(modern, isNotNull);
    expect(modern!.id, 42);
    expect(modern.favCount, 157);
    expect(modern.isFavorited, isTrue);

    final withoutCount = await client.addFavorite(
      account: signedIn,
      postId: 42,
    );
    expect(withoutCount, isNull);
  });

  test('fetchCurrentUser skips network for anonymous and parses /users/me.json for signed in', () async {
    final adapter = _StubAdapter([
      _StubResponse(
        jsonEncode({
          'id': 123,
          'name': 'snuffy',
          'level': 60,
          'level_string': 'Janitor',
          'can_approve_posts': true,
          'is_bd_staff': false,
        }),
      ),
    ]);
    final client = _makeClient(adapter);

    final anonPerms = await client.fetchCurrentUser(account: anon);
    expect(anonPerms.level, 0);
    expect(adapter.requests, isEmpty);

    final perms = await client.fetchCurrentUser(account: signedIn);
    expect(perms.userId, 123);
    expect(perms.username, 'snuffy');
    expect(perms.isJanitorPlus, isTrue);
    expect(perms.canApprovePosts, isTrue);
    expect(adapter.requests.single.uri.toString(), 'https://e621.net/users/me.json');
    expect(adapter.requests.single.headers['Authorization'], signedIn.authorizationHeader);
  });

  test(
    'updatePost sends PATCH /posts/<id>.json form body with old_* snapshots, parent clearing, staff fields, and formats 422 errors',
    () async {
      final adapter = _StubAdapter([
        _StubResponse(
          jsonEncode({
            'post': {
              'id': 42,
              'rating': 's',
              'file': {'width': 100, 'height': 100, 'ext': 'png', 'size': 1000},
              'tags': {'general': ['solo', 'fox']},
              'description': 'Updated desc',
            },
          }),
        ),
        _StubResponse(
          jsonEncode({
            'errors': {
              'base': ['Post cannot have more than 1000 tags'],
            },
          }),
          statusCode: 422,
        ),
      ]);
      final client = _makeClient(adapter);

      // Anonymous rejected without network call.
      await expectLater(
        () => client.updatePost(
          account: anon,
          postId: 42,
          request: const PostUpdateRequest(
            tagString: 'solo fox',
            oldTagString: 'cool_artist\nsolo fox',
          ),
        ),
        throwsA(
          isA<ApiException>().having((e) => e.isUnauthorized, 'isUnauthorized', isTrue),
        ),
      );
      expect(adapter.requests, isEmpty);

      final updated = await client.updatePost(
        account: signedIn,
        postId: 42,
        request: const PostUpdateRequest(
          tagString: 'solo fox',
          oldTagString: 'cool_artist solo fox',
          rating: 's',
          oldRating: 'q',
          description: 'Updated desc',
          oldDescription: 'Old desc',
          source: 'https://example.com/1',
          oldSource: '',
          clearParent: true,
          oldParentId: 41,
          editReason: 'Removed mistagged artist and cleared parent',
          lockedTags: 'fox',
          bgColor: '000000',
          isRatingLocked: true,
        ),
      );

      expect(updated, isNotNull);
      expect(updated!.description, 'Updated desc');
      final req = adapter.requests[0];
      expect(req.method, 'PATCH');
      expect(req.uri.toString(), 'https://e621.net/posts/42.json?mode=extended');
      expect(req.contentType, Headers.formUrlEncodedContentType);
      final body = req.data as Map<String, String>;
      expect(body['post[tag_string]'], 'solo fox');
      expect(body['post[old_tag_string]'], 'cool_artist solo fox');
      expect(body['post[rating]'], 's');
      expect(body['post[old_rating]'], 'q');
      expect(body['post[parent_id]'], '');
      expect(body['post[old_parent_id]'], '41');
      expect(body['post[edit_reason]'], 'Removed mistagged artist and cleared parent');
      expect(body['post[locked_tags]'], 'fox');
      expect(body['post[bg_color]'], '000000');
      expect(body['post[is_rating_locked]'], 'true');

      // 422 validation error is surfaced cleanly.
      await expectLater(
        () => client.updatePost(
          account: signedIn,
          postId: 42,
          request: const PostUpdateRequest(
            tagString: 'a',
            oldTagString: 'b',
          ),
        ),
        throwsA(
          isA<ApiException>().having(
            (e) => e.message,
            'message',
            contains('Post cannot have more than 1000 tags'),
          ),
        ),
      );
    },
  );

  test('fetchTagByName and updateTagCategory call /tags.json and PATCH /tags/<id>.json', () async {
    final adapter = _StubAdapter([
      _StubResponse(
        jsonEncode([
          {
            'id': 900,
            'name': 'cool_artist',
            'category': 0,
            'post_count': 42,
            'is_locked': false,
          },
        ]),
      ),
      _StubResponse('', statusCode: 204),
    ]);
    final client = _makeClient(adapter);

    final tag = await client.fetchTagByName(
      account: signedIn,
      name: 'cool_artist',
    );
    expect(tag, isNotNull);
    expect(tag!.id, 900);
    expect(tag.postCount, 42);
    expect(tag.isLocked, isFalse);
    expect(adapter.requests[0].uri.path, '/tags.json');
    expect(adapter.requests[0].queryParameters['search[name]'], 'cool_artist');

    await client.updateTagCategory(
      account: signedIn,
      tagId: 900,
      category: 1,
      isLocked: true,
    );
    expect(adapter.requests[1].method, 'PATCH');
    expect(adapter.requests[1].uri.path, '/tags/900.json');
    expect(adapter.requests[1].contentType, Headers.formUrlEncodedContentType);
    final body = adapter.requests[1].data as Map<String, String>;
    expect(body['tag[category]'], '1');
    expect(body['tag[is_locked]'], 'true');
  });

  test('staff moderation endpoints (approve, unapprove, disapprove, delete, undelete) send exact bodies', () async {
    final adapter = _StubAdapter([
      _StubResponse('{}', statusCode: 201),
      _StubResponse('', statusCode: 204),
      _StubResponse('{}', statusCode: 201),
      _StubResponse('{}', statusCode: 201),
      _StubResponse('{}', statusCode: 201),
    ]);
    final client = _makeClient(adapter);

    await client.approvePost(account: signedIn, postId: 55);
    await client.unapprovePost(account: signedIn, postId: 55);
    await client.disapprovePost(
      account: signedIn,
      postId: 55,
      reason: 'borderline_quality',
      message: 'Low resolution',
    );
    await client.deletePost(
      account: signedIn,
      postId: 55,
      reason: 'Inferior version of parent',
      moveFavorites: true,
      copySources: true,
      copyTags: false,
    );
    await client.undeletePost(account: signedIn, postId: 55);

    expect(adapter.requests[0].method, 'POST');
    expect(adapter.requests[0].uri.path, '/staff/post/approval.json');
    expect((adapter.requests[0].data as Map<String, String>)['post_id'], '55');

    expect(adapter.requests[1].method, 'DELETE');
    expect(adapter.requests[1].uri.path, '/staff/post/approval.json');
    expect((adapter.requests[1].data as Map<String, String>)['post_id'], '55');

    expect(adapter.requests[2].method, 'POST');
    expect(adapter.requests[2].uri.path, '/staff/post/disapprovals.json');
    final disBody = adapter.requests[2].data as Map<String, String>;
    expect(disBody['post_disapproval[post_id]'], '55');
    expect(disBody['post_disapproval[reason]'], 'borderline_quality');
    expect(disBody['post_disapproval[message]'], 'Low resolution');

    expect(adapter.requests[3].method, 'POST');
    expect(adapter.requests[3].uri.path, '/staff/post/posts/55/delete.json');
    final delBody = adapter.requests[3].data as Map<String, String>;
    expect(delBody['reason'], 'Inferior version of parent');
    expect(delBody['commit'], 'Delete');
    expect(delBody['move_favorites'], 'true');
    expect(delBody['copy_sources'], 'true');
    expect(delBody['copy_tags'], 'false');

    expect(adapter.requests[4].method, 'POST');
    expect(adapter.requests[4].uri.path, '/staff/post/posts/55/undelete.json');
  });

  test('fetchDbExports parses daily export entries with checksums and URLs', () async {
    final adapter = _StubAdapter([
      _StubResponse(
        jsonEncode([
          {
            'name': 'tags',
            'file_name': 'tags-2026-11-20.csv.gz',
            'file_size': 35347890,
            'checksum': 'abc123sha256',
            'updated_at': '2026-11-20T04:01:00.000Z',
            'url': 'https://e926.net/db_export/tags-2026-11-20.csv.gz',
          },
          {
            'name': 'tag_aliases',
            'file_name': 'tag_aliases-2026-11-20.csv.gz',
            'file_size': 2720000,
            'checksum': 'def456sha256',
            'updated_at': '2026-11-20T04:01:00.000Z',
            'url': 'https://e926.net/db_export/tag_aliases-2026-11-20.csv.gz',
          },
        ]),
      ),
    ]);
    final client = _makeClient(adapter);

    final exports = await client.fetchDbExports(host: 'https://e926.net');
    expect(exports.length, 2);
    expect(exports[0].name, 'tags');
    expect(exports[0].checksum, 'abc123sha256');
    expect(exports[0].url, 'https://e926.net/db_export/tags-2026-11-20.csv.gz');
    expect(exports[1].name, 'tag_aliases');
    expect(adapter.requests.single.uri.toString(), 'https://e926.net/db_exports.json');
    expect(adapter.requests.single.headers['User-Agent'], E621ApiClient.userAgent);
  });
}
