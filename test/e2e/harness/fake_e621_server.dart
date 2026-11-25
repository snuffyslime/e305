import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'fake_fixtures.dart';

/// Recorded HTTP request observed by [FakeE621Server].
class RecordedRequest {
  const RecordedRequest({
    required this.method,
    required this.host,
    required this.path,
    required this.uri,
    required this.queryParameters,
    required this.headers,
    required this.bodyFields,
    required this.rawBody,
    required this.username,
  });

  final String method;
  final String host;
  final String path;
  final Uri uri;
  final Map<String, String> queryParameters;
  final Map<String, String> headers;
  final Map<String, String> bodyFields;
  final Object? rawBody;
  final String? username;
}

/// Deterministic fault injected into [FakeE621Server.faultQueue].
class FakeHttpFault {
  const FakeHttpFault({
    required this.statusCode,
    this.body = '',
    this.headers = const {'content-type': ['application/json']},
  });

  final int statusCode;
  final String body;
  final Map<String, List<String>> headers;
}

enum FavoriteResponseVariant { modern, legacy, empty204 }

/// Per-host stateful world inside [FakeE621Server].
class FakeHostWorld {
  FakeHostWorld({required this.host});

  final String host;

  final Map<int, Map<String, dynamic>> posts = {};
  final Map<String, Map<String, dynamic>> usersByName = {};
  final Map<String, String> validApiKeys = {};
  final Map<String, Set<int>> favoritesByUser = {};
  final Map<String, Map<int, int>> votesByUserPost = {};
  final Map<String, List<Map<String, dynamic>>> tagSubscriptionsByUser = {};
  final Map<String, List<Map<String, dynamic>>> savedSearchesByUser = {};
  final Map<int, Map<String, dynamic>> commentsById = {};
  final Map<String, Map<int, int>> commentVotesByUser = {};
  final Map<int, Map<String, dynamic>> notesById = {};
  final Map<int, Map<String, dynamic>> poolsById = {};
  final Map<int, Map<String, dynamic>> postSetsById = {};
  final Map<int, Map<String, dynamic>> forumTopicsById = {};
  final Map<int, Map<String, dynamic>> forumPostsById = {};
  final Map<String, Map<String, dynamic>> wikiPagesByTitle = {};
  final Map<String, Map<String, dynamic>> tagsByName = {};
  final List<Map<String, dynamic>> autocompleteSuggestions = [];
  final List<Map<String, dynamic>> tagAliases = [];
  final Map<int, Map<String, dynamic>> blipsById = {};
  final List<Map<String, dynamic>> iqdbMatches = [];
  final List<Map<String, dynamic>> dbExports = [];
  final List<Map<String, dynamic>> searchTrends = [];
  final List<Map<String, dynamic>> risingTrends = [];
  final Set<int> hideFavoritesListPostIds = {};

  final Map<int, Map<String, dynamic>> artistsById = {};
  final Map<int, Map<String, dynamic>> dmailsById = {};
  final Map<int, Map<String, dynamic>> ticketsById = {};
  final List<Map<String, dynamic>> tagImplications = [];
  final List<Map<String, dynamic>> bulkUpdateRequests = [];
  final List<Map<String, dynamic>> postEvents = [];
  final Map<int, Map<String, dynamic>> bansById = {};
  final List<Map<String, dynamic>> postVersions = [];
  final List<Map<String, dynamic>> postFlags = [];
  final List<Map<String, dynamic>> modActions = [];
  final Map<int, Map<String, dynamic>> takedownsById = {};
  final List<Map<String, dynamic>> uploadWhitelists = [];
  final List<Map<String, dynamic>> mascots = [];
  final List<Map<String, dynamic>> helpPages = [];
  final List<Map<String, dynamic>> newsUpdates = [];
  final List<Map<String, dynamic>> avoidPostings = [];
  final List<Map<String, dynamic>> tagTypeVersions = [];
  final List<Map<String, dynamic>> userFeedbacks = [];
  final List<Map<String, dynamic>> wikiPageVersions = [];
  final List<Map<String, dynamic>> uploadKarmaEvents = [];

  Map<String, dynamic> stats = FakeFixtures.statsSnapshot();
  Map<String, dynamic> statusPayload = {
    'status': 'ok',
    'timestamp': '2026-01-10T12:00:00.000Z',
  };

  int _nextSubId = 100;
  int _nextSavedSearchId = 200;
  int _nextCommentId = 300;
  int _nextNoteId = 400;
  int _nextPoolId = 500;
  int _nextSetId = 600;
  int _nextTopicId = 700;
  int _nextForumPostId = 800;
  int _nextBlipId = 900;
  int _nextTagImplicationId = 1000;
  int _nextBurId = 1100;

  void seedUser({
    required int id,
    required String username,
    required String apiKey,
    int level = 20,
    bool hasMail = false,
    String blacklistedTags = '',
    String favoriteTags = '',
    bool enableSafeMode = false,
    int perPage = 75,
  }) {
    final key = username.trim().toLowerCase();
    validApiKeys[key] = apiKey;
    usersByName[key] = FakeFixtures.fullCurrentUser(
      id: id,
      name: username.trim(),
      level: level,
      hasMail: hasMail,
      blacklistedTags: blacklistedTags,
      favoriteTags: favoriteTags,
      enableSafeMode: enableSafeMode,
      perPage: perPage,
    );
  }

  void seedPost(Map<String, dynamic> post) {
    final copy = jsonDecode(jsonEncode(post)) as Map<String, dynamic>;
    posts[copy['id'] as int] = copy;
  }

  void seedPosts(Iterable<Map<String, dynamic>> items) {
    for (final item in items) {
      seedPost(item);
    }
  }

  /// Populates realistic items across all secondary & R4 listing endpoints
  /// without changing the baseline `_seedDefaultWorld` state expected by
  /// `tier1`–`tier4` tests.
  void seedListings({String username = 'alice'}) {
    final userKey = username.trim().toLowerCase();

    artistsById.putIfAbsent(
      1,
      () => FakeFixtures.artist(id: 1, name: 'sample_artist'),
    );
    blipsById.putIfAbsent(
      1,
      () => FakeFixtures.blip(
        id: 1,
        body: 'Sample community blip!',
        creatorId: 42,
        creatorName: 'alice',
      ),
    );
    dmailsById.putIfAbsent(
      1,
      () => FakeFixtures.dmail(
        id: 1,
        title: 'Welcome Message',
        body: 'Hello from e926!',
        toName: username,
      ),
    );
    ticketsById.putIfAbsent(
      1,
      () => FakeFixtures.ticket(
        id: 1,
        creatorName: username,
        dispId: 201,
      ),
    );
    if (tagAliases.isEmpty) {
      tagAliases.add(
        FakeFixtures.tagAlias(
          id: 1,
          antecedentName: 'vulpine',
          consequentName: 'fox',
        ),
      );
    }
    if (tagImplications.isEmpty) {
      tagImplications.add(
        FakeFixtures.tagImplication(
          id: 1,
          antecedentName: 'fox',
          consequentName: 'canine',
        ),
      );
    }
    if (bulkUpdateRequests.isEmpty) {
      bulkUpdateRequests.add(
        FakeFixtures.bulkUpdateRequest(
          id: 1,
          title: 'Canine tag cleanup',
          script: 'imply fox -> canine',
        ),
      );
    }
    if (postEvents.isEmpty) {
      postEvents.add(FakeFixtures.postEvent(id: 1, postId: 201));
    }
    bansById.putIfAbsent(
      1,
      () => FakeFixtures.ban(id: 1, userId: 777),
    );
    if (postVersions.isEmpty) {
      postVersions.add(FakeFixtures.postVersion(id: 1, postId: 201));
    }
    if (modActions.isEmpty) {
      modActions.add(FakeFixtures.modAction(id: 1));
    }
    takedownsById.putIfAbsent(
      1,
      () => FakeFixtures.takedown(id: 1),
    );
    if (uploadWhitelists.isEmpty) {
      uploadWhitelists.add(FakeFixtures.uploadWhitelist(id: 1));
    }
    if (mascots.isEmpty) {
      mascots.add(FakeFixtures.mascot(id: 1));
    }
    if (helpPages.isEmpty) {
      helpPages.add(FakeFixtures.helpPage(id: 1));
    }
    if (newsUpdates.isEmpty) {
      newsUpdates.add(FakeFixtures.newsUpdate(id: 1));
    }
    if (avoidPostings.isEmpty) {
      avoidPostings.add(FakeFixtures.avoidPosting(id: 1));
    }
    final userSaved = savedSearchesByUser.putIfAbsent(
      userKey,
      () => <Map<String, dynamic>>[],
    );
    if (userSaved.isEmpty) {
      userSaved.add(
        FakeFixtures.savedSearch(
          id: _nextSavedSearchId++,
          query: 'fox solo',
          name: 'Fox Solo',
        ),
      );
    }
    if (searchTrends.isEmpty) {
      searchTrends.add({
        'tag': 'fox',
        'count': 420,
        'day': '2026-01-10',
      });
    }
    if (risingTrends.isEmpty) {
      risingTrends.add({
        'name': 'fox_tail',
        'pretty_name': 'fox tail',
        'post_count': 540,
        'category': 0,
      });
    }
  }
}

/// Stateful in-memory e621/e926 backend for opaque-box E2E widget tests.
class FakeE621Server {
  FakeE621Server({this.enableSafeModeMediaStripping = true});

  final bool enableSafeModeMediaStripping;
  FavoriteResponseVariant favoriteResponseVariant =
      FavoriteResponseVariant.modern;
  int remainingApiLimit = 100;

  final Map<String, FakeHostWorld> _worlds = {};
  final List<RecordedRequest> requests = [];
  final Map<String, Queue<FakeHttpFault>> _faultQueue = {};

  FakeHostWorld worldFor(String host) {
    final normalized = _normalizeHost(host);
    return _worlds.putIfAbsent(
      normalized,
      () => FakeHostWorld(host: normalized),
    );
  }

  FakeHostWorld get e926 => worldFor('e926.net');
  FakeHostWorld get e621 => worldFor('e621.net');

  void queueFault(String key, FakeHttpFault fault) {
    _faultQueue.putIfAbsent(key, Queue<FakeHttpFault>.new).add(fault);
  }

  List<RecordedRequest> requestsFor(String path, {String? method}) {
    return requests
        .where(
          (r) =>
              r.path == path &&
              (method == null ||
                  r.method.toUpperCase() == method.toUpperCase()),
        )
        .toList(growable: false);
  }

  FakeE621HttpAdapter createAdapter() => FakeE621HttpAdapter(this);

  Future<ResponseBody> handle(RequestOptions options) async {
    final uri = options.uri;
    final host = _normalizeHost(uri.host);
    final world = worldFor(host);
    final method = options.method.toUpperCase();
    final path = uri.path;

    final headers = <String, String>{};
    options.headers.forEach((k, v) {
      if (v != null) headers[k.toLowerCase()] = '$v';
    });

    final queryParams = <String, String>{};
    uri.queryParameters.forEach((k, v) {
      queryParams[k] = v;
    });

    final bodyFields = _extractBodyFields(options.data);
    final authResult = _authenticate(world, headers['authorization']);

    requests.add(
      RecordedRequest(
        method: method,
        host: host,
        path: path,
        uri: uri,
        queryParameters: queryParams,
        headers: headers,
        bodyFields: bodyFields,
        rawBody: options.data,
        username: authResult.username,
      ),
    );

    final fault = _popFault(method, path);
    if (fault != null) {
      return ResponseBody.fromString(
        fault.body,
        fault.statusCode,
        headers: fault.headers,
      );
    }

    if (authResult.invalidCredentials) {
      return _jsonResponse(
        {'success': false, 'message': 'Authentication failed (401).'},
        statusCode: 401,
      );
    }

    final currentUser = authResult.username;

    // --- Posts ---
    if (method == 'GET' && path == '/posts.json') {
      return _handleGetPosts(world, queryParams, currentUser);
    }
    if (method == 'GET' && path == '/posts/count.json') {
      final tags = queryParams['tags'] ?? '';
      final matched = _filterPosts(world, tags, currentUser);
      return _jsonResponse({'count': matched.length, 'capped': false});
    }
    if (method == 'GET' && path == '/posts/random.json') {
      final tags = queryParams['tags'] ?? '';
      final matched = _filterPosts(world, tags, currentUser);
      if (matched.isEmpty) {
        return _jsonResponse({'success': false, 'reason': 'not found'}, statusCode: 404);
      }
      return _jsonResponse(
        _serializePost(world, matched.first, mode: 'extended', user: currentUser),
      );
    }
    final postDetailMatch = RegExp(r'^/posts/(\d+)\.json$').firstMatch(path);
    if (postDetailMatch != null) {
      final postId = int.parse(postDetailMatch.group(1)!);
      if (method == 'GET') {
        final post = world.posts[postId];
        if (post == null) {
          return _jsonResponse({'success': false, 'reason': 'not found'}, statusCode: 404);
        }
        return _jsonResponse(
          _serializePost(world, post, mode: 'extended', user: currentUser),
        );
      }
      if (method == 'PATCH') {
        if (currentUser == null) return _unauthorized();
        return _handlePatchPost(world, postId, bodyFields, currentUser);
      }
    }
    final similarMatch = RegExp(
      r'^/posts/(\d+)/similar/(tags|artist)\.json$',
    ).firstMatch(path);
    if (method == 'GET' && similarMatch != null) {
      final sourceId = int.parse(similarMatch.group(1)!);
      final candidates = world.posts.values
          .where((p) => p['id'] != sourceId)
          .take(5)
          .map((p) => _serializePost(world, p, mode: 'thumbnail', user: currentUser))
          .toList();
      return _jsonResponse({
        'post_id': sourceId,
        'model_version': '1',
        'results': [
          for (final p in candidates)
            {
              'post_id': p['id'],
              'score': 0.85,
              'explanation': 'Shared tags',
            },
        ],
        'post_data': candidates,
      });
    }
    final postFavsMatch = RegExp(
      r'^/posts/(\d+)/favorites\.json$',
    ).firstMatch(path);
    if (method == 'GET' && postFavsMatch != null) {
      final postId = int.parse(postFavsMatch.group(1)!);
      if (world.hideFavoritesListPostIds.contains(postId)) {
        return _jsonResponse(
          {'success': false, 'message': 'Access denied'},
          statusCode: 403,
        );
      }
      final list = <Map<String, dynamic>>[];
      world.favoritesByUser.forEach((user, ids) {
        if (ids.contains(postId)) {
          final u = world.usersByName[user];
          list.add(
            FakeFixtures.minimalUser(
              id: (u?['id'] as int?) ?? 10,
              name: (u?['name'] as String?) ?? user,
              levelString: (u?['level_string'] as String?) ?? 'Member',
              favoriteCount: ids.length,
            ),
          );
        }
      });
      return _jsonResponse(list);
    }
    final postVoteMatch = RegExp(r'^/posts/(\d+)/votes\.json$').firstMatch(path);
    if (method == 'POST' && postVoteMatch != null) {
      if (currentUser == null) return _unauthorized();
      final postId = int.parse(postVoteMatch.group(1)!);
      return _handleVotePost(world, postId, queryParams, bodyFields, currentUser);
    }

    // --- Favorites ---
    if (method == 'GET' && path == '/favorites.json') {
      if (currentUser == null) return _unauthorized();
      final favIds = world.favoritesByUser[currentUser] ?? const <int>{};
      final mode = queryParams['mode'] ?? 'extended';
      final list = world.posts.values
          .where((p) => favIds.contains(p['id']))
          .toList()
        ..sort((a, b) => (b['id'] as int).compareTo(a['id'] as int));
      return _jsonResponse([
        for (final p in list)
          _serializePost(world, p, mode: mode, user: currentUser),
      ]);
    }
    if (method == 'POST' && path == '/favorites.json') {
      if (currentUser == null) return _unauthorized();
      final postId = int.tryParse(
        queryParams['post_id'] ?? bodyFields['post_id'] ?? '',
      );
      if (postId == null || !world.posts.containsKey(postId)) {
        return _jsonResponse({'success': false, 'message': 'Post not found'}, statusCode: 404);
      }
      final favSet = world.favoritesByUser.putIfAbsent(
        currentUser,
        () => <int>{},
      );
      final post = world.posts[postId]!;
      final stats = post['stats'] as Map<String, dynamic>;
      if (favSet.add(postId)) {
        stats['fav_count'] = ((stats['fav_count'] as int?) ?? 0) + 1;
      }
      final newCount = stats['fav_count'] as int;
      return switch (favoriteResponseVariant) {
        FavoriteResponseVariant.modern => _jsonResponse(
          {'post_id': postId, 'favorite_count': newCount},
          statusCode: 201,
        ),
        FavoriteResponseVariant.legacy => _jsonResponse(
          {
            'post': {'id': postId, 'fav_count': newCount},
          },
          statusCode: 201,
        ),
        FavoriteResponseVariant.empty204 => ResponseBody.fromString('', 204),
      };
    }
    final deleteFavMatch = RegExp(r'^/favorites/(\d+)\.json$').firstMatch(path);
    if (method == 'DELETE' && deleteFavMatch != null) {
      if (currentUser == null) return _unauthorized();
      final postId = int.parse(deleteFavMatch.group(1)!);
      final favSet = world.favoritesByUser.putIfAbsent(
        currentUser,
        () => <int>{},
      );
      final post = world.posts[postId];
      if (favSet.remove(postId) && post != null) {
        final stats = post['stats'] as Map<String, dynamic>;
        final cur = (stats['fav_count'] as int?) ?? 1;
        stats['fav_count'] = cur > 0 ? cur - 1 : 0;
      }
      return ResponseBody.fromString('', 204);
    }

    // --- Users ---
    if (method == 'GET' && path == '/users/me.json') {
      if (currentUser == null) return _unauthorized();
      final userMap = world.usersByName[currentUser];
      if (userMap == null) return _unauthorized();
      return _jsonResponse(userMap);
    }
    if (method == 'GET' && path == '/users.json') {
      final idList = queryParams['search[id]'];
      final nameMatch = queryParams['search[name_matches]']?.toLowerCase();
      final users = world.usersByName.values.where((u) {
        if (idList != null && idList.isNotEmpty) {
          final allowed = idList
              .split(',')
              .map((e) => int.tryParse(e.trim()))
              .whereType<int>()
              .toSet();
          return allowed.contains(u['id']);
        }
        if (nameMatch != null && nameMatch.isNotEmpty) {
          return '${u['name']}'.toLowerCase().contains(nameMatch);
        }
        return true;
      }).toList();
      return _jsonResponse(users);
    }
    final userMatch = RegExp(r'^/users/([^/]+)\.json$').firstMatch(path);
    if (userMatch != null) {
      final idOrName = Uri.decodeComponent(userMatch.group(1)!);
      if (method == 'GET') {
        final found = _findUser(world, idOrName);
        if (found == null) {
          return _jsonResponse({'success': false, 'reason': 'not found'}, statusCode: 404);
        }
        return _jsonResponse(found);
      }
      if (method == 'PATCH') {
        if (currentUser == null) return _unauthorized();
        return _handlePatchUser(world, idOrName, bodyFields, currentUser);
      }
    }

    // --- Tag Subscriptions ---
    if (path == '/tag_subscriptions.json') {
      if (currentUser == null) return _unauthorized();
      final subs = world.tagSubscriptionsByUser.putIfAbsent(
        currentUser,
        () => <Map<String, dynamic>>[],
      );
      if (method == 'GET') {
        return _jsonResponse(subs);
      }
      if (method == 'POST') {
        final single = bodyFields['tag_name'];
        final multi = bodyFields['tag_names'];
        final names = <String>[
          if (single != null && single.trim().isNotEmpty) single.trim(),
          if (multi != null && multi.trim().isNotEmpty)
            ...multi.trim().split(RegExp(r'\s+')),
        ];
        final added = <Map<String, dynamic>>[];
        final skipped = <Map<String, dynamic>>[];
        for (final name in names) {
          final exists = subs.any(
            (s) => '${s['tag_name']}'.toLowerCase() == name.toLowerCase(),
          );
          if (exists) {
            skipped.add({'name': name, 'reason': 'already_subscribed'});
          } else {
            final sub = FakeFixtures.tagSubscription(
              id: world._nextSubId++,
              tagName: name,
            );
            subs.add(sub);
            added.add(sub);
          }
        }
        return _jsonResponse({'added': added, 'skipped': skipped});
      }
    }
    final delSubMatch = RegExp(
      r'^/tag_subscriptions/(\d+)\.json$',
    ).firstMatch(path);
    if (method == 'DELETE' && delSubMatch != null) {
      if (currentUser == null) return _unauthorized();
      final id = int.parse(delSubMatch.group(1)!);
      world.tagSubscriptionsByUser[currentUser]?.removeWhere(
        (s) => s['id'] == id,
      );
      return ResponseBody.fromString('', 204);
    }

    // --- Saved Searches ---
    if (path == '/saved_searches.json') {
      if (currentUser == null) return _unauthorized();
      final list = world.savedSearchesByUser.putIfAbsent(
        currentUser,
        () => <Map<String, dynamic>>[],
      );
      if (method == 'GET') {
        return _jsonResponse(list);
      }
      if (method == 'POST') {
        final item = FakeFixtures.savedSearch(
          id: world._nextSavedSearchId++,
          query: bodyFields['saved_search[query]'] ?? '',
          name: bodyFields['saved_search[name]'] ?? '',
          isTracked: bodyFields['saved_search[is_tracked]'] == 'true',
        );
        list.add(item);
        return _jsonResponse(item, statusCode: 201);
      }
    }
    final savedSearchMatch = RegExp(
      r'^/saved_searches/(\d+)\.json$',
    ).firstMatch(path);
    if (savedSearchMatch != null) {
      if (currentUser == null) return _unauthorized();
      final id = int.parse(savedSearchMatch.group(1)!);
      final list = world.savedSearchesByUser.putIfAbsent(
        currentUser,
        () => <Map<String, dynamic>>[],
      );
      if (method == 'DELETE') {
        list.removeWhere((e) => e['id'] == id);
        return ResponseBody.fromString('', 204);
      }
      if (method == 'PATCH') {
        final idx = list.indexWhere((e) => e['id'] == id);
        if (idx >= 0) {
          if (bodyFields.containsKey('saved_search[query]')) {
            list[idx]['query'] = bodyFields['saved_search[query]'];
          }
          if (bodyFields.containsKey('saved_search[name]')) {
            list[idx]['name'] = bodyFields['saved_search[name]'];
          }
          return _jsonResponse(list[idx]);
        }
        return _jsonResponse({}, statusCode: 404);
      }
    }

    // --- Comments ---
    final postCommentsMatch = RegExp(
      r'^/posts/(\d+)/comments\.json$',
    ).firstMatch(path);
    if (method == 'GET' &&
        (path == '/comments.json' || postCommentsMatch != null)) {
      final postId = postCommentsMatch != null
          ? int.parse(postCommentsMatch.group(1)!)
          : int.tryParse(queryParams['search[post_id]'] ?? '');
      final list = world.commentsById.values
          .where((c) => postId == null || c['post_id'] == postId)
          .map((c) {
            final copy = Map<String, dynamic>.from(c);
            if (currentUser != null) {
              copy['vote'] =
                  world.commentVotesByUser[currentUser]?[c['id']] ?? 0;
            }
            return copy;
          })
          .toList()
        ..sort((a, b) => (a['id'] as int).compareTo(b['id'] as int));
      return _jsonResponse(list);
    }
    if (path == '/comments.json') {
      if (method == 'POST') {
        if (currentUser == null) return _unauthorized();
        final postId = int.tryParse(bodyFields['comment[post_id]'] ?? '') ?? 0;
        final body = bodyFields['comment[body]'] ?? '';
        final userMap = world.usersByName[currentUser];
        final created = FakeFixtures.comment(
          id: world._nextCommentId++,
          postId: postId,
          creatorId: (userMap?['id'] as int?) ?? 42,
          creatorName: (userMap?['name'] as String?) ?? currentUser,
          body: body,
          score: 0,
          doNotBumpPost: bodyFields['comment[do_not_bump_post]'] == 'true',
        );
        world.commentsById[created['id'] as int] = created;
        return _jsonResponse(created, statusCode: 201);
      }
    }
    final commentVoteMatch = RegExp(
      r'^/comments/(\d+)/votes\.json$',
    ).firstMatch(path);
    if (commentVoteMatch != null) {
      if (currentUser == null) return _unauthorized();
      final commentId = int.parse(commentVoteMatch.group(1)!);
      final comment = world.commentsById[commentId];
      if (comment == null) return _jsonResponse({}, statusCode: 404);
      final votes = world.commentVotesByUser.putIfAbsent(
        currentUser,
        () => <int, int>{},
      );
      if (method == 'DELETE') {
        final prev = votes.remove(commentId) ?? 0;
        comment['score'] = ((comment['score'] as int?) ?? 0) - prev;
        return ResponseBody.fromString('', 204);
      }
      if (method == 'POST') {
        final reqScore = int.tryParse(queryParams['score'] ?? '1') ?? 1;
        final noUnvote = queryParams['no_unvote'] == 'true';
        final prev = votes[commentId] ?? 0;
        final next = (prev == reqScore && !noUnvote) ? 0 : reqScore;
        votes[commentId] = next;
        final delta = next - prev;
        final newScore = ((comment['score'] as int?) ?? 0) + delta;
        comment['score'] = newScore;
        return _jsonResponse({'score': newScore, 'our_score': next});
      }
    }
    final commentHideMatch = RegExp(
      r'^/comments/(\d+)/hide\.json$',
    ).firstMatch(path);
    if (method == 'POST' && commentHideMatch != null) {
      if (currentUser == null) return _unauthorized();
      final id = int.parse(commentHideMatch.group(1)!);
      final c = world.commentsById[id];
      if (c != null) c['is_hidden'] = true;
      return _jsonResponse(c ?? {});
    }
    final commentIdMatch = RegExp(r'^/comments/(\d+)\.json$').firstMatch(path);
    if (commentIdMatch != null) {
      final id = int.parse(commentIdMatch.group(1)!);
      final c = world.commentsById[id];
      if (c == null) return _jsonResponse({}, statusCode: 404);
      if (method == 'GET') return _jsonResponse(c);
      if (method == 'PATCH') {
        if (currentUser == null) return _unauthorized();
        c['body'] = bodyFields['comment[body]'] ?? c['body'];
        c['updated_at'] = DateTime.now().toUtc().toIso8601String();
        return _jsonResponse(c);
      }
    }

    // --- Notes ---
    if (path == '/notes.json') {
      if (method == 'GET') {
        final postId = int.tryParse(queryParams['search[post_id]'] ?? '');
        final onlyActive = queryParams['search[is_active]'] == 'true';
        final notes = world.notesById.values.where((n) {
          if (postId != null && n['post_id'] != postId) return false;
          if (onlyActive && n['is_active'] == false) return false;
          return true;
        }).toList();
        return _jsonResponse(notes);
      }
      if (method == 'POST') {
        if (currentUser == null) return _unauthorized();
        final note = FakeFixtures.note(
          id: world._nextNoteId++,
          postId: int.tryParse(bodyFields['note[post_id]'] ?? '') ?? 0,
          x: int.tryParse(bodyFields['note[x]'] ?? '') ?? 0,
          y: int.tryParse(bodyFields['note[y]'] ?? '') ?? 0,
          width: int.tryParse(bodyFields['note[width]'] ?? '') ?? 100,
          height: int.tryParse(bodyFields['note[height]'] ?? '') ?? 60,
          body: bodyFields['note[body]'] ?? '',
          creatorName: currentUser,
        );
        world.notesById[note['id'] as int] = note;
        return _jsonResponse(note, statusCode: 201);
      }
    }
    if (method == 'GET' && path == '/note_versions.json') {
      return _jsonResponse(const <Map<String, dynamic>>[]);
    }
    final noteMatch = RegExp(r'^/notes/(\d+)\.json$').firstMatch(path);
    if (noteMatch != null) {
      if (currentUser == null) return _unauthorized();
      final id = int.parse(noteMatch.group(1)!);
      if (method == 'DELETE') {
        world.notesById.remove(id);
        return ResponseBody.fromString('', 204);
      }
      if (method == 'PATCH') {
        final n = world.notesById[id];
        if (n != null && bodyFields.containsKey('note[body]')) {
          n['body'] = bodyFields['note[body]'];
        }
        return ResponseBody.fromString('', 204);
      }
    }

    // --- Pools ---
    if (path == '/pools.json') {
      if (method == 'GET') {
        final nameMatch = queryParams['search[name_matches]']?.toLowerCase();
        final category = queryParams['search[category]']?.toLowerCase();
        final list = world.poolsById.values.where((p) {
          if (nameMatch != null &&
              nameMatch.isNotEmpty &&
              !'${p['name']}'.toLowerCase().contains(nameMatch)) {
            return false;
          }
          if (category != null &&
              category.isNotEmpty &&
              '${p['category']}'.toLowerCase() != category) {
            return false;
          }
          return true;
        }).toList();
        return _jsonResponse(list);
      }
      if (method == 'POST') {
        if (currentUser == null) return _unauthorized();
        final postIdsStr = bodyFields['pool[post_ids_string]'] ?? '';
        final postIds = postIdsStr
            .split(RegExp(r'\s+'))
            .map(int.tryParse)
            .whereType<int>()
            .toList();
        final pool = FakeFixtures.pool(
          id: world._nextPoolId++,
          name: bodyFields['pool[name]'] ?? 'Pool',
          description: bodyFields['pool[description]'] ?? '',
          category: bodyFields['pool[category]'] ?? 'series',
          postIds: postIds,
          creatorName: currentUser,
        );
        world.poolsById[pool['id'] as int] = pool;
        return _jsonResponse(pool, statusCode: 201);
      }
    }
    final poolIdMatch = RegExp(r'^/pools/(\d+)\.json$').firstMatch(path);
    if (method == 'GET' && poolIdMatch != null) {
      final id = int.parse(poolIdMatch.group(1)!);
      final pool = world.poolsById[id];
      if (pool == null) return _jsonResponse({}, statusCode: 404);
      return _jsonResponse(pool);
    }
    if (path == '/pool_element.json') {
      if (currentUser == null) return _unauthorized();
      final poolId = int.tryParse(bodyFields['pool_id'] ?? '') ?? 0;
      final postId = int.tryParse(bodyFields['post_id'] ?? '') ?? 0;
      final pool = world.poolsById[poolId];
      if (pool == null) return _jsonResponse({}, statusCode: 404);
      final ids = (pool['post_ids'] as List).cast<int>();
      if (method == 'POST' && !ids.contains(postId)) {
        ids.add(postId);
      } else if (method == 'DELETE') {
        ids.remove(postId);
      }
      pool['post_count'] = ids.length;
      return _jsonResponse(pool);
    }

    // --- Post Sets ---
    if (method == 'GET' && path == '/post_sets/for_select.json') {
      if (currentUser == null) return _unauthorized();
      return _jsonResponse({
        'Owned': [
          for (final s in world.postSetsById.values)
            [s['name'], s['id']],
        ],
        'Maintained': const <dynamic>[],
      });
    }
    if (path == '/post_sets.json') {
      if (method == 'GET') {
        final nameMatch = queryParams['search[name]']?.toLowerCase();
        final postIdFilter = int.tryParse(queryParams['search[post_id]'] ?? '');
        final list = world.postSetsById.values.where((s) {
          if (nameMatch != null &&
              nameMatch.isNotEmpty &&
              !'${s['name']}'.toLowerCase().contains(nameMatch)) {
            return false;
          }
          if (postIdFilter != null) {
            final ids = (s['post_ids'] as List?) ?? const [];
            if (!ids.contains(postIdFilter)) return false;
          }
          return true;
        }).toList();
        return _jsonResponse(list);
      }
      if (method == 'POST') {
        if (currentUser == null) return _unauthorized();
        final setMap = FakeFixtures.postSet(
          id: world._nextSetId++,
          name: bodyFields['post_set[name]'] ?? 'New Set',
          shortname: bodyFields['post_set[shortname]'] ?? 'new_set',
          description: bodyFields['post_set[description]'] ?? '',
          isPublic: bodyFields['post_set[is_public]'] != 'false',
          creatorName: currentUser,
        );
        world.postSetsById[setMap['id'] as int] = setMap;
        return _jsonResponse(setMap, statusCode: 201);
      }
    }
    final setMatch = RegExp(r'^/post_sets/(\d+)\.json$').firstMatch(path);
    if (setMatch != null) {
      final id = int.parse(setMatch.group(1)!);
      final setMap = world.postSetsById[id];
      if (setMap == null) return _jsonResponse({}, statusCode: 404);
      if (method == 'GET') return _jsonResponse(setMap);
    }
    final setPostsMatch = RegExp(
      r'^/post_sets/(\d+)/(add_posts|remove_posts)\.json$',
    ).firstMatch(path);
    if (method == 'POST' && setPostsMatch != null) {
      if (currentUser == null) return _unauthorized();
      final id = int.parse(setPostsMatch.group(1)!);
      final op = setPostsMatch.group(2)!;
      final setMap = world.postSetsById[id];
      if (setMap == null) return _jsonResponse({}, statusCode: 404);
      final incomingIds = _extractPostIdsFromBody(options.data, bodyFields);
      final existing = (setMap['post_ids'] as List).cast<int>();
      if (op == 'add_posts') {
        for (final pid in incomingIds) {
          if (!existing.contains(pid)) existing.add(pid);
        }
      } else {
        existing.removeWhere(incomingIds.contains);
      }
      setMap['post_count'] = existing.length;
      return _jsonResponse(setMap);
    }

    // --- Forums ---
    if (path == '/forum_topics.json') {
      if (method == 'GET') {
        final titleMatch = queryParams['search[title_matches]']?.toLowerCase();
        final list = world.forumTopicsById.values.where((t) {
          if (titleMatch != null &&
              titleMatch.isNotEmpty &&
              !'${t['title']}'.toLowerCase().contains(titleMatch)) {
            return false;
          }
          return true;
        }).toList();
        return _jsonResponse(list);
      }
      if (method == 'POST') {
        if (currentUser == null) return _unauthorized();
        final topic = FakeFixtures.forumTopic(
          id: world._nextTopicId++,
          title: bodyFields['forum_topic[title]'] ?? 'Topic',
          categoryId:
              int.tryParse(bodyFields['forum_topic[category_id]'] ?? '') ?? 1,
          creatorName: currentUser,
        );
        world.forumTopicsById[topic['id'] as int] = topic;
        final firstPost = FakeFixtures.forumPost(
          id: world._nextForumPostId++,
          topicId: topic['id'] as int,
          body: bodyFields['forum_topic[original_post_attributes][body]'] ?? '',
          creatorName: currentUser,
        );
        world.forumPostsById[firstPost['id'] as int] = firstPost;
        return _jsonResponse(topic, statusCode: 201);
      }
    }
    if (path == '/forum_posts.json') {
      if (method == 'GET') {
        final topicId = int.tryParse(queryParams['search[topic_id]'] ?? '');
        final list = world.forumPostsById.values
            .where((fp) => topicId == null || fp['topic_id'] == topicId)
            .toList()
          ..sort((a, b) => (a['id'] as int).compareTo(b['id'] as int));
        return _jsonResponse(list);
      }
      if (method == 'POST') {
        if (currentUser == null) return _unauthorized();
        final topicId =
            int.tryParse(bodyFields['forum_post[topic_id]'] ?? '') ?? 0;
        final fp = FakeFixtures.forumPost(
          id: world._nextForumPostId++,
          topicId: topicId,
          body: bodyFields['forum_post[body]'] ?? '',
          creatorName: currentUser,
        );
        world.forumPostsById[fp['id'] as int] = fp;
        return _jsonResponse(fp, statusCode: 201);
      }
    }

    // --- Wiki ---
    if (method == 'GET' && path == '/wiki_pages.json') {
      final titleMatch = queryParams['search[title_matches]']?.toLowerCase();
      final bodyMatch = queryParams['search[body_matches]']?.toLowerCase();
      final list = world.wikiPagesByTitle.values.where((w) {
        if (titleMatch != null &&
            titleMatch.isNotEmpty &&
            !'${w['title']}'.toLowerCase().contains(titleMatch)) {
          return false;
        }
        if (bodyMatch != null &&
            bodyMatch.isNotEmpty &&
            !'${w['body']}'.toLowerCase().contains(bodyMatch)) {
          return false;
        }
        return true;
      }).toList();
      return _jsonResponse(list);
    }
    final wikiMatch = RegExp(r'^/wiki_pages/([^/]+)\.json$').firstMatch(path);
    if (method == 'GET' && wikiMatch != null) {
      final key = Uri.decodeComponent(wikiMatch.group(1)!).toLowerCase();
      final page = world.wikiPagesByTitle[key] ??
          world.wikiPagesByTitle[key.replaceAll(' ', '_')];
      if (page == null) return _jsonResponse({}, statusCode: 404);
      return _jsonResponse(page);
    }

    // --- Tags & Autocomplete & Tag Aliases ---
    if (method == 'GET' && path == '/tags/autocomplete.json') {
      final q = (queryParams['search[name_matches]'] ?? '').toLowerCase();
      final list = world.autocompleteSuggestions
          .where((t) => '${t['name']}'.toLowerCase().contains(q))
          .toList();
      return _jsonResponse(list);
    }
    if (method == 'GET' && path == '/tags.json') {
      final exact = queryParams['search[name]'];
      final matches = queryParams['search[name_matches]']?.toLowerCase();
      final fuzzy = queryParams['search[fuzzy_name_matches]']?.toLowerCase();
      final category = int.tryParse(queryParams['search[category]'] ?? '');
      if (exact != null && exact.isNotEmpty) {
        final names = exact
            .split(',')
            .map((e) => e.trim().toLowerCase())
            .toSet();
        return _jsonResponse([
          for (final n in names)
            if (world.tagsByName.containsKey(n)) world.tagsByName[n],
        ]);
      }
      final list = world.tagsByName.values.where((t) {
        final name = '${t['name']}'.toLowerCase();
        if (matches != null && matches.isNotEmpty && !name.contains(matches)) {
          return false;
        }
        if (fuzzy != null && fuzzy.isNotEmpty && !name.contains(fuzzy)) {
          return false;
        }
        if (category != null && t['category'] != category) {
          return false;
        }
        return true;
      }).toList();
      return _jsonResponse(list);
    }
    final tagPatchMatch = RegExp(r'^/tags/(\d+)\.json$').firstMatch(path);
    if (method == 'PATCH' && tagPatchMatch != null) {
      if (currentUser == null) return _unauthorized();
      final tagId = int.parse(tagPatchMatch.group(1)!);
      for (final tag in world.tagsByName.values) {
        if (tag['id'] == tagId) {
          final cat = int.tryParse(bodyFields['tag[category]'] ?? '');
          if (cat != null) tag['category'] = cat;
          if (bodyFields.containsKey('tag[is_locked]')) {
            tag['is_locked'] = bodyFields['tag[is_locked]'] == 'true';
          }
          return ResponseBody.fromString('', 204);
        }
      }
      return _jsonResponse({}, statusCode: 404);
    }
    if (method == 'GET' && path == '/tag_aliases.json') {
      return _jsonResponse(world.tagAliases);
    }
    if (method == 'POST' && path == '/tag_alias_requests.json') {
      if (currentUser == null) return _unauthorized();
      return _jsonResponse({'ok': true}, statusCode: 201);
    }
    if (method == 'GET' && path == '/tag_implications.json') {
      return _jsonResponse(world.tagImplications);
    }
    if (method == 'POST' && path == '/tag_implication_requests.json') {
      if (currentUser == null) return _unauthorized();
      final item = FakeFixtures.tagImplication(
        id: world._nextTagImplicationId++,
        antecedentName:
            bodyFields['tag_implication_request[antecedent_name]'] ?? '',
        consequentName:
            bodyFields['tag_implication_request[consequent_name]'] ?? '',
        status: 'pending',
        reason: bodyFields['tag_implication_request[reason]'] ?? '',
      );
      world.tagImplications.add(item);
      return _jsonResponse(item, statusCode: 201);
    }
    final tagImplicationDeleteMatch = RegExp(
      r'^/tag_implications/(\d+)\.json$',
    ).firstMatch(path);
    if (method == 'DELETE' && tagImplicationDeleteMatch != null) {
      if (currentUser == null) return _unauthorized();
      final id = int.parse(tagImplicationDeleteMatch.group(1)!);
      world.tagImplications.removeWhere((e) => e['id'] == id);
      return ResponseBody.fromString('', 204);
    }
    if (path == '/bulk_update_requests.json') {
      if (method == 'GET') {
        return _jsonResponse(world.bulkUpdateRequests);
      }
      if (method == 'POST') {
        if (currentUser == null) return _unauthorized();
        final item = FakeFixtures.bulkUpdateRequest(
          id: world._nextBurId++,
          title: bodyFields['bulk_update_request[title]'] ?? 'BUR',
          script: bodyFields['bulk_update_request[script]'] ?? '',
          reason: bodyFields['bulk_update_request[reason]'] ?? '',
        );
        world.bulkUpdateRequests.add(item);
        return _jsonResponse(item, statusCode: 201);
      }
    }
    final burDeleteMatch = RegExp(
      r'^/bulk_update_requests/(\d+)\.json$',
    ).firstMatch(path);
    if (method == 'DELETE' && burDeleteMatch != null) {
      if (currentUser == null) return _unauthorized();
      final id = int.parse(burDeleteMatch.group(1)!);
      world.bulkUpdateRequests.removeWhere((e) => e['id'] == id);
      return ResponseBody.fromString('', 204);
    }

    // --- Artists ---
    if (method == 'GET' && path == '/artists.json') {
      final nameMatch =
          (queryParams['search[any_name_matches]'] ??
                  queryParams['search[name]'])
              ?.toLowerCase();
      final idList = queryParams['search[id]'];
      final list = world.artistsById.values.where((a) {
        if (idList != null && idList.isNotEmpty) {
          final allowed = idList
              .split(',')
              .map((e) => int.tryParse(e.trim()))
              .whereType<int>()
              .toSet();
          return allowed.contains(a['id']);
        }
        if (nameMatch != null &&
            nameMatch.isNotEmpty &&
            !'${a['name']}'.toLowerCase().contains(nameMatch)) {
          return false;
        }
        return true;
      }).toList();
      return _jsonResponse(list);
    }
    final artistDetailMatch = RegExp(
      r'^/artists/([^/]+)\.json$',
    ).firstMatch(path);
    if (method == 'GET' && artistDetailMatch != null) {
      final idOrName = Uri.decodeComponent(
        artistDetailMatch.group(1)!,
      ).toLowerCase();
      final numericId = int.tryParse(idOrName);
      Map<String, dynamic>? found;
      if (numericId != null) {
        found = world.artistsById[numericId];
      } else {
        for (final a in world.artistsById.values) {
          if ('${a['name']}'.toLowerCase() == idOrName) {
            found = a;
            break;
          }
        }
      }
      if (found == null) return _jsonResponse({}, statusCode: 404);
      return _jsonResponse(found);
    }
    if (method == 'GET' && path == '/artist_urls.json') {
      final list = <Map<String, dynamic>>[];
      for (final a in world.artistsById.values) {
        final urls = a['urls'];
        if (urls is List) {
          for (final u in urls) {
            if (u is Map<String, dynamic>) list.add(u);
          }
        }
      }
      return _jsonResponse(list);
    }
    if (method == 'GET' && path == '/artist_versions.json') {
      return _jsonResponse(const <Map<String, dynamic>>[]);
    }

    // --- DMails ---
    if (method == 'GET' && path == '/dmails.json') {
      if (currentUser == null) return _unauthorized();
      final titleMatch = queryParams['search[title_matches]']?.toLowerCase();
      final toName = queryParams['search[to_name]']?.toLowerCase();
      final fromName = queryParams['search[from_name]']?.toLowerCase();
      final list = world.dmailsById.values.where((d) {
        if (d['is_deleted'] == true) return false;
        if (titleMatch != null &&
            titleMatch.isNotEmpty &&
            !'${d['title']}'.toLowerCase().contains(titleMatch)) {
          return false;
        }
        if (toName != null &&
            toName.isNotEmpty &&
            '${d['to_name']}'.toLowerCase() != toName) {
          return false;
        }
        if (fromName != null &&
            fromName.isNotEmpty &&
            '${d['from_name']}'.toLowerCase() != fromName) {
          return false;
        }
        return true;
      }).toList()
        ..sort((a, b) => (b['id'] as int).compareTo(a['id'] as int));
      return _jsonResponse(list);
    }
    if (method == 'PUT' && path == '/dmails/mark_all_as_read.json') {
      if (currentUser == null) return _unauthorized();
      for (final d in world.dmailsById.values) {
        d['is_read'] = true;
      }
      return ResponseBody.fromString('', 204);
    }
    final dmailReadMatch = RegExp(
      r'^/dmails/(\d+)/mark_as_(read|unread)\.json$',
    ).firstMatch(path);
    if (method == 'PUT' && dmailReadMatch != null) {
      if (currentUser == null) return _unauthorized();
      final id = int.parse(dmailReadMatch.group(1)!);
      final isRead = dmailReadMatch.group(2) == 'read';
      final d = world.dmailsById[id];
      if (d != null) d['is_read'] = isRead;
      return ResponseBody.fromString('', 204);
    }
    final dmailIdMatch = RegExp(r'^/dmails/(\d+)\.json$').firstMatch(path);
    if (dmailIdMatch != null) {
      if (currentUser == null) return _unauthorized();
      final id = int.parse(dmailIdMatch.group(1)!);
      if (method == 'DELETE') {
        world.dmailsById.remove(id);
        return ResponseBody.fromString('', 204);
      }
      if (method == 'GET') {
        final d = world.dmailsById[id];
        if (d == null) return _jsonResponse({}, statusCode: 404);
        return _jsonResponse(d);
      }
    }

    // --- Tickets ---
    if (method == 'GET' && path == '/tickets.json') {
      if (currentUser == null) return _unauthorized();
      final status = queryParams['search[status]']?.toLowerCase();
      final list = world.ticketsById.values.where((t) {
        if (status != null &&
            status.isNotEmpty &&
            '${t['status']}'.toLowerCase() != status) {
          return false;
        }
        return true;
      }).toList()
        ..sort((a, b) => (b['id'] as int).compareTo(a['id'] as int));
      return _jsonResponse(list);
    }
    final ticketIdMatch = RegExp(r'^/tickets/(\d+)\.json$').firstMatch(path);
    if (method == 'GET' && ticketIdMatch != null) {
      if (currentUser == null) return _unauthorized();
      final id = int.parse(ticketIdMatch.group(1)!);
      final t = world.ticketsById[id];
      if (t == null) return _jsonResponse({}, statusCode: 404);
      return _jsonResponse(t);
    }

    // --- Blips ---
    if (path == '/blips.json') {
      if (method == 'GET') {
        final list = world.blipsById.values.toList()
          ..sort((a, b) => (b['id'] as int).compareTo(a['id'] as int));
        return _jsonResponse(list);
      }
      if (method == 'POST') {
        if (currentUser == null) return _unauthorized();
        final userMap = world.usersByName[currentUser];
        final b = FakeFixtures.blip(
          id: world._nextBlipId++,
          body: bodyFields['blip[body]'] ?? '',
          creatorId: (userMap?['id'] as int?) ?? 42,
          creatorName: (userMap?['name'] as String?) ?? currentUser,
          responseTo: int.tryParse(bodyFields['blip[response_to]'] ?? ''),
        );
        world.blipsById[b['id'] as int] = b;
        return _jsonResponse(b, statusCode: 201);
      }
    }
    final blipIdMatch = RegExp(r'^/blips/(\d+)\.json$').firstMatch(path);
    if (blipIdMatch != null) {
      final id = int.parse(blipIdMatch.group(1)!);
      if (method == 'GET') {
        final b = world.blipsById[id];
        if (b == null) return _jsonResponse({}, statusCode: 404);
        return _jsonResponse(b);
      }
      if (method == 'PATCH') {
        if (currentUser == null) return _unauthorized();
        final b = world.blipsById[id];
        if (b != null && bodyFields.containsKey('blip[body]')) {
          b['body'] = bodyFields['blip[body]'];
        }
        return _jsonResponse(b ?? {});
      }
    }

    // --- IQDB, Popular, Trends, Stats, Status, Health, Exports & Secondary Listings ---
    if (path == '/iqdb_queries.json') {
      return _jsonResponse(world.iqdbMatches);
    }
    if (method == 'GET' && path == '/popular.json') {
      final list = world.posts.values.toList()
        ..sort((a, b) {
          final sa = ((a['stats'] as Map)['score'] as Map)['total'] as int;
          final sb = ((b['stats'] as Map)['score'] as Map)['total'] as int;
          return sb.compareTo(sa);
        });
      return _jsonResponse([
        for (final p in list)
          _serializePost(world, p, mode: 'extended', user: currentUser),
      ]);
    }
    if (method == 'GET' && path == '/search_trends.json') {
      return _jsonResponse(world.searchTrends);
    }
    if (method == 'GET' && path == '/search_trends/rising.json') {
      return _jsonResponse(world.risingTrends);
    }
    if (method == 'GET' && path == '/stats.json') {
      return _jsonResponse(world.stats);
    }
    if (method == 'GET' && path == '/status.json') {
      return _jsonResponse(world.statusPayload);
    }
    if (method == 'GET' && path == '/health') {
      return ResponseBody.fromString('OK', 200);
    }
    if (method == 'GET' && path == '/db_exports.json') {
      return _jsonResponse(world.dbExports);
    }
    if (method == 'GET' && path == '/news_updates.json') {
      return _jsonResponse(world.newsUpdates);
    }
    if (method == 'GET' && path == '/avoid_postings.json') {
      return _jsonResponse(world.avoidPostings);
    }
    if (method == 'GET' && path == '/post_events.json') {
      return _jsonResponse(world.postEvents);
    }
    if (method == 'GET' && path == '/bans.json') {
      return _jsonResponse(world.bansById.values.toList());
    }
    if (method == 'GET' && path == '/post_versions.json') {
      return _jsonResponse(world.postVersions);
    }
    if (method == 'GET' && path == '/post_flags.json') {
      return _jsonResponse(world.postFlags);
    }
    if (method == 'GET' && path == '/mod_actions.json') {
      return _jsonResponse(world.modActions);
    }
    if (method == 'GET' && path == '/takedowns.json') {
      return _jsonResponse(world.takedownsById.values.toList());
    }
    final takedownDetailMatch = RegExp(
      r'^/takedowns/(\d+)\.json$',
    ).firstMatch(path);
    if (method == 'GET' && takedownDetailMatch != null) {
      final takedownId = int.parse(takedownDetailMatch.group(1)!);
      final takedown = world.takedownsById[takedownId];
      if (takedown == null) {
        return _jsonResponse(
          {'success': false, 'reason': 'not found'},
          statusCode: 404,
        );
      }
      return _jsonResponse(takedown);
    }
    if (method == 'GET' &&
        (path == '/post_replacements.json' ||
            path == '/appeals.json' ||
            path == '/staff/post/disapprovals.json' ||
            path == '/staff_notes.json')) {
      return _jsonResponse(const <Map<String, dynamic>>[]);
    }
    if (method == 'GET' && path == '/upload_whitelists.json') {
      return _jsonResponse(world.uploadWhitelists);
    }
    if (method == 'GET' && path == '/mascots.json') {
      return _jsonResponse(world.mascots);
    }
    if (method == 'GET' && path == '/help/list.json') {
      return _jsonResponse(world.helpPages);
    }
    final helpMatch = RegExp(r'^/help/([^/]+)\.json$').firstMatch(path);
    if (method == 'GET' && helpMatch != null) {
      final slug = Uri.decodeComponent(helpMatch.group(1)!).toLowerCase();
      for (final h in world.helpPages) {
        if ('${h['name']}'.toLowerCase() == slug || '${h['id']}' == slug) {
          return _jsonResponse(h);
        }
      }
      return _jsonResponse({}, statusCode: 404);
    }
    if (method == 'GET' && path == '/tag_type_versions.json') {
      return _jsonResponse(world.tagTypeVersions);
    }
    if (method == 'GET' && path == '/user_feedbacks.json') {
      return _jsonResponse(world.userFeedbacks);
    }
    if (method == 'GET' && path == '/wiki_page_versions.json') {
      return _jsonResponse(world.wikiPageVersions);
    }
    if (method == 'GET' && path == '/uploads.json') {
      if (currentUser == null) return _unauthorized();
      final u = world.usersByName[currentUser];
      final level = (u?['level'] as int?) ?? 20;
      if (level < 60) {
        return _jsonResponse(
          {'success': false, 'message': 'Access Denied'},
          statusCode: 403,
        );
      }
      return _jsonResponse(const <Map<String, dynamic>>[]);
    }
    if (method == 'GET' && path == '/upload_karma_events.json') {
      if (currentUser == null) return _unauthorized();
      return _jsonResponse(world.uploadKarmaEvents);
    }
    if (method == 'GET' && path == '/api_keys.json') {
      if (currentUser == null) return _unauthorized();
      return _jsonResponse(
        {'success': false, 'message': 'Web reauth required'},
        statusCode: 403,
      );
    }

    return _jsonResponse(const <String, dynamic>{});
  }

  FakeHttpFault? _popFault(String method, String path) {
    final keys = ['$method $path', path, '*'];
    for (final k in keys) {
      final q = _faultQueue[k];
      if (q != null && q.isNotEmpty) {
        return q.removeFirst();
      }
    }
    return null;
  }

  ResponseBody _handleGetPosts(
    FakeHostWorld world,
    Map<String, String> queryParams,
    String? currentUser,
  ) {
    final md5 = queryParams['md5']?.trim().toLowerCase();
    if (md5 != null && md5.isNotEmpty) {
      final matches = world.posts.values.where((p) {
        final files = p['files'] as Map?;
        final meta = files?['meta'] as Map?;
        return '${meta?['md5']}'.toLowerCase() == md5;
      }).toList();
      final mode = queryParams['mode'] ?? 'extended';
      return _jsonResponse([
        for (final p in matches)
          _serializePost(world, p, mode: mode, user: currentUser),
      ]);
    }

    final tags = queryParams['tags'] ?? '';
    final limit = (int.tryParse(queryParams['limit'] ?? '') ?? 100).clamp(
      1,
      320,
    );
    final rawPage = (queryParams['page'] ?? '1').trim();
    final mode = queryParams['mode'] ?? 'extended';

    var filtered = _filterPosts(world, tags, currentUser);

    if (rawPage.startsWith('b')) {
      final cursor = int.tryParse(rawPage.substring(1));
      if (cursor != null) {
        filtered = filtered.where((p) => (p['id'] as int) < cursor).toList();
      }
      filtered = filtered.take(limit).toList();
    } else if (rawPage.startsWith('a')) {
      final cursor = int.tryParse(rawPage.substring(1));
      if (cursor != null) {
        filtered = filtered.where((p) => (p['id'] as int) > cursor).toList();
      }
      filtered = filtered.take(limit).toList();
    } else {
      final pageNum = int.tryParse(rawPage) ?? 1;
      if (pageNum > 750) {
        return _jsonResponse(
          {'success': false, 'message': 'You cannot go beyond page 750.'},
          statusCode: 410,
        );
      }
      if (pageNum <= 0) {
        filtered = const [];
      } else {
        final offset = (pageNum - 1) * limit;
        if (offset >= filtered.length) {
          filtered = const [];
        } else {
          filtered = filtered.skip(offset).take(limit).toList();
        }
      }
    }

    return _jsonResponse([
      for (final p in filtered)
        _serializePost(world, p, mode: mode, user: currentUser),
    ]);
  }

  List<Map<String, dynamic>> _filterPosts(
    FakeHostWorld world,
    String rawTags,
    String? currentUser,
  ) {
    final tokens = rawTags
        .trim()
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList();

    var order = 'id_desc';
    final orGroup = <String>[];
    final requiredTokens = <String>[];

    for (final token in tokens) {
      final lower = token.toLowerCase();
      if (lower == '(' || lower == ')') {
        continue;
      }
      if (lower.startsWith('order:')) {
        order = lower.substring('order:'.length);
      } else if (lower.startsWith('~') && lower.length > 1) {
        orGroup.add(lower.substring(1));
      } else {
        requiredTokens.add(lower);
      }
    }

    final result = world.posts.values.where((post) {
      for (final token in requiredTokens) {
        if (!_matchesToken(world, post, token, currentUser)) {
          return false;
        }
      }
      if (orGroup.isNotEmpty) {
        final anyOrMatched = orGroup.any(
          (orToken) => _matchesToken(world, post, orToken, currentUser),
        );
        if (!anyOrMatched) return false;
      }
      return true;
    }).toList();

    switch (order) {
      case 'score':
        result.sort((a, b) => _scoreOf(b).compareTo(_scoreOf(a)));
      case 'score_asc':
        result.sort((a, b) => _scoreOf(a).compareTo(_scoreOf(b)));
      case 'favcount':
        result.sort((a, b) => _favsOf(b).compareTo(_favsOf(a)));
      case 'hot':
        result.sort((a, b) {
          final ha = ((a['stats'] as Map)['hotness'] as num?)?.toDouble() ?? 0;
          final hb = ((b['stats'] as Map)['hotness'] as num?)?.toDouble() ?? 0;
          final cmp = hb.compareTo(ha);
          return cmp != 0 ? cmp : (b['id'] as int).compareTo(a['id'] as int);
        });
      case 'id':
      case 'id_asc':
        result.sort((a, b) => (a['id'] as int).compareTo(b['id'] as int));
      default:
        result.sort((a, b) => (b['id'] as int).compareTo(a['id'] as int));
    }

    return result;
  }

  bool _matchesToken(
    FakeHostWorld world,
    Map<String, dynamic> post,
    String token,
    String? currentUser,
  ) {
    if (token.startsWith('-') && token.length > 1) {
      return !_matchesToken(world, post, token.substring(1), currentUser);
    }
    if (token.startsWith('rating:')) {
      final want = token.substring('rating:'.length);
      final actual = '${post['rating']}'.toLowerCase();
      return actual == want ||
          (want == 'safe' && actual == 's') ||
          (want == 'questionable' && actual == 'q') ||
          (want == 'explicit' && actual == 'e');
    }
    if (token.startsWith('type:')) {
      final want = token.substring('type:'.length);
      final ext = '${((post['files'] as Map)['meta'] as Map)['ext']}'
          .toLowerCase();
      return ext == want;
    }
    if (token.startsWith('id:')) {
      final rest = token.substring('id:'.length);
      final id = post['id'] as int;
      if (rest.startsWith('>')) {
        final bound = int.tryParse(rest.substring(1));
        return bound != null && id > bound;
      }
      if (rest.startsWith('<')) {
        final bound = int.tryParse(rest.substring(1));
        return bound != null && id < bound;
      }
      final ids = rest
          .split(',')
          .map((e) => int.tryParse(e.trim()))
          .whereType<int>()
          .toSet();
      return ids.contains(id);
    }
    if (token.startsWith('fav:')) {
      final targetUser = token.substring('fav:'.length).toLowerCase();
      final favSet = world.favoritesByUser[targetUser] ?? const <int>{};
      return favSet.contains(post['id']);
    }
    if (token == 'search:subscriptions') {
      if (currentUser == null) return false;
      final subs = world.tagSubscriptionsByUser[currentUser] ?? const [];
      if (subs.isEmpty) return false;
      final postTags = _allTagsOf(post);
      return subs.any(
        (s) => postTags.contains('${s['tag_name']}'.toLowerCase()),
      );
    }
    if (token.startsWith('status:')) {
      final status = token.substring('status:'.length);
      final flags = (post['flags'] as Map?) ?? const {};
      final isPending = flags['pending'] == true;
      final isFlagged = flags['flagged'] == true;
      final isDeleted = flags['deleted'] == true;
      return switch (status) {
        'pending' => isPending,
        'flagged' => isFlagged,
        'deleted' => isDeleted,
        'active' => !isDeleted,
        'any' => true,
        _ => true,
      };
    }
    if (token.startsWith('randseed:') || token.startsWith('age:')) {
      return true;
    }
    if (token == 'votedup:me') {
      if (currentUser == null) return false;
      return world.votesByUserPost[currentUser]?[post['id']] == 1;
    }
    if (token.startsWith('score:>=')) {
      final threshold = int.tryParse(token.substring('score:>='.length));
      return threshold != null && _scoreOf(post) >= threshold;
    }
    if (token.startsWith('score:<=')) {
      final threshold = int.tryParse(token.substring('score:<='.length));
      return threshold != null && _scoreOf(post) <= threshold;
    }
    if (token.startsWith('score:>')) {
      final threshold = int.tryParse(token.substring('score:>'.length));
      return threshold != null && _scoreOf(post) > threshold;
    }
    if (token.startsWith('score:<')) {
      final threshold = int.tryParse(token.substring('score:<'.length));
      return threshold != null && _scoreOf(post) < threshold;
    }
    if (token.startsWith('pool:')) {
      final pid = int.tryParse(token.substring('pool:'.length));
      final pools = (post['pools'] as List?) ?? const [];
      return pid != null && pools.contains(pid);
    }
    return _allTagsOf(post).contains(token);
  }

  Set<String> _allTagsOf(Map<String, dynamic> post) {
    final tagsMap = (post['tags'] as Map?) ?? const {};
    final set = <String>{};
    for (final v in tagsMap.values) {
      if (v is List) {
        for (final t in v) {
          set.add('$t'.toLowerCase());
        }
      }
    }
    return set;
  }

  int _scoreOf(Map<String, dynamic> post) {
    final stats = post['stats'] as Map;
    final score = stats['score'] as Map;
    return (score['total'] as int?) ?? 0;
  }

  int _favsOf(Map<String, dynamic> post) {
    final stats = post['stats'] as Map;
    return (stats['fav_count'] as int?) ?? 0;
  }

  Map<String, dynamic> _serializePost(
    FakeHostWorld world,
    Map<String, dynamic> stored, {
    required String mode,
    required String? user,
  }) {
    final copy = jsonDecode(jsonEncode(stored)) as Map<String, dynamic>;
    final postId = copy['id'] as int;
    final stats = copy['stats'] as Map<String, dynamic>;
    if (user != null) {
      stats['is_favorited'] =
          world.favoritesByUser[user]?.contains(postId) ?? false;
      stats['vote'] = world.votesByUserPost[user]?[postId] ?? 0;
    }

    // e926 safe-mode host strips media URLs on non-safe explicit posts.
    if (enableSafeModeMediaStripping &&
        world.host == 'e926.net' &&
        copy['rating'] == 'e') {
      final files = copy['files'] as Map<String, dynamic>;
      (files['original'] as Map<String, dynamic>)['url'] = null;
      final preview = files['preview'] as Map<String, dynamic>;
      preview['jpg'] = null;
      preview['webp'] = null;
      final sample = files['sample'] as Map<String, dynamic>;
      sample['jpg'] = null;
      sample['webp'] = null;
    }

    if (mode == 'thumbnail') {
      return FakeFixtures.thumbnailPostFromExtended(copy);
    }
    return copy;
  }

  ResponseBody _handleVotePost(
    FakeHostWorld world,
    int postId,
    Map<String, String> queryParams,
    Map<String, String> bodyFields,
    String currentUser,
  ) {
    final post = world.posts[postId];
    if (post == null) return _jsonResponse({}, statusCode: 404);
    final reqScore =
        int.tryParse(queryParams['score'] ?? bodyFields['score'] ?? '1') ?? 1;
    final noUnvote =
        (queryParams['no_unvote'] ?? bodyFields['no_unvote']) == 'true';

    final userVotes = world.votesByUserPost.putIfAbsent(
      currentUser,
      () => <int, int>{},
    );
    final prev = userVotes[postId] ?? 0;
    final next = (prev == reqScore && !noUnvote) ? 0 : reqScore;
    userVotes[postId] = next;

    final stats = post['stats'] as Map<String, dynamic>;
    final scoreMap = stats['score'] as Map<String, dynamic>;
    var up = (scoreMap['up'] as int?) ?? 0;
    var down = (scoreMap['down'] as int?) ?? 0;
    if (prev == 1) up -= 1;
    if (prev == -1) down += 1;
    if (next == 1) up += 1;
    if (next == -1) down -= 1;
    final total = up + down;
    scoreMap['up'] = up;
    scoreMap['down'] = down;
    scoreMap['total'] = total;

    return _jsonResponse({
      'score': total,
      'up': up,
      'down': down,
      'our_score': next,
    });
  }

  ResponseBody _handlePatchPost(
    FakeHostWorld world,
    int postId,
    Map<String, String> bodyFields,
    String currentUser,
  ) {
    final post = world.posts[postId];
    if (post == null) return _jsonResponse({}, statusCode: 404);

    if (bodyFields.containsKey('post[rating]')) {
      post['rating'] = bodyFields['post[rating]'];
    }
    if (bodyFields.containsKey('post[description]')) {
      post['description'] = bodyFields['post[description]'];
    }
    if (bodyFields.containsKey('post[source]')) {
      post['sources'] = bodyFields['post[source]']!
          .split('\n')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    final tagsMap = post['tags'] as Map<String, dynamic>;
    if (bodyFields.containsKey('post[tag_string]')) {
      final newTags = bodyFields['post[tag_string]']!
          .split(RegExp(r'\s+'))
          .where((t) => t.isNotEmpty)
          .toList();
      final existingAll = _allTagsOf(post);
      final general = (tagsMap['general'] as List).cast<String>();
      for (final t in newTags) {
        if (!existingAll.contains(t.toLowerCase())) {
          general.add(t);
        }
      }
      // Remove tags no longer present from each category.
      final newLower = newTags.map((e) => e.toLowerCase()).toSet();
      for (final key in tagsMap.keys) {
        (tagsMap[key] as List).removeWhere(
          (t) => !newLower.contains('$t'.toLowerCase()),
        );
      }
    }
    if (bodyFields.containsKey('post[tag_string_diff]')) {
      final tokens = bodyFields['post[tag_string_diff]']!
          .split(RegExp(r'\s+'))
          .where((t) => t.isNotEmpty);
      final general = (tagsMap['general'] as List).cast<String>();
      for (final token in tokens) {
        if (token.startsWith('-') && token.length > 1) {
          final target = token.substring(1).toLowerCase();
          for (final key in tagsMap.keys) {
            (tagsMap[key] as List).removeWhere(
              (t) => '$t'.toLowerCase() == target,
            );
          }
        } else if (!_allTagsOf(post).contains(token.toLowerCase())) {
          general.add(token);
        }
      }
    }

    return _jsonResponse(
      _serializePost(world, post, mode: 'extended', user: currentUser),
    );
  }

  ResponseBody _handlePatchUser(
    FakeHostWorld world,
    String idOrName,
    Map<String, String> bodyFields,
    String currentUser,
  ) {
    final user = _findUser(world, idOrName) ?? world.usersByName[currentUser];
    if (user == null) {
      return _jsonResponse({'success': false}, statusCode: 404);
    }

    const stringFields = {
      'user[blacklisted_tags]': 'blacklisted_tags',
      'user[favorite_tags]': 'favorite_tags',
      'user[profile_about]': 'profile_about',
      'user[profile_artinfo]': 'profile_artinfo',
      'user[default_image_size]': 'default_image_size',
      'user[time_zone]': 'time_zone',
      'user[custom_style]': 'custom_style',
    };
    const boolFields = {
      'user[blacklist_users]': 'blacklist_users',
      'user[enable_privacy_mode]': 'enable_privacy_mode',
      'user[disable_user_dmails]': 'disable_user_dmails',
      'user[receive_email_notifications]': 'receive_email_notifications',
      'user[forum_notification_dot]': 'forum_notification_dot',
      'user[enable_safe_mode]': 'enable_safe_mode',
      'user[hide_comments]': 'hide_comments',
      'user[show_hidden_comments]': 'show_hidden_comments',
      'user[description_collapsed_initially]':
          'description_collapsed_initially',
      'user[show_post_statistics]': 'show_post_statistics',
      'user[enable_keyboard_navigation]': 'enable_keyboard_navigation',
      'user[enable_autocomplete]': 'enable_auto_complete',
      'user[enable_auto_complete]': 'enable_auto_complete',
      'user[disable_cropped_thumbnails]': 'disable_cropped_thumbnails',
      'user[disable_responsive_mode]': 'disable_responsive_mode',
      'user[enable_compact_uploader]': 'enable_compact_uploader',
    };

    bodyFields.forEach((key, value) {
      if (stringFields.containsKey(key)) {
        user[stringFields[key]!] = value;
      } else if (boolFields.containsKey(key)) {
        user[boolFields[key]!] = value == 'true' || value == '1';
      } else if (key == 'user[per_page]') {
        user['per_page'] = int.tryParse(value) ?? user['per_page'];
      } else if (key == 'user[comment_threshold]') {
        user['comment_threshold'] =
            int.tryParse(value) ?? user['comment_threshold'];
      } else if (key == 'user[avatar_id]') {
        user['avatar_id'] = int.tryParse(value);
      }
    });

    return ResponseBody.fromString('', 204);
  }

  Map<String, dynamic>? _findUser(FakeHostWorld world, String idOrName) {
    final numericId = int.tryParse(idOrName);
    if (numericId != null) {
      for (final u in world.usersByName.values) {
        if (u['id'] == numericId) return u;
      }
      return null;
    }
    return world.usersByName[idOrName.trim().toLowerCase()];
  }

  ({String? username, bool invalidCredentials}) _authenticate(
    FakeHostWorld world,
    String? authHeader,
  ) {
    if (authHeader == null || !authHeader.startsWith('Basic ')) {
      return (username: null, invalidCredentials: false);
    }
    try {
      final decoded = utf8.decode(
        base64Decode(authHeader.substring('Basic '.length).trim()),
      );
      final idx = decoded.indexOf(':');
      if (idx <= 0) {
        return (username: null, invalidCredentials: true);
      }
      final username = decoded.substring(0, idx).trim().toLowerCase();
      final apiKey = decoded.substring(idx + 1);
      final expectedKey = world.validApiKeys[username];
      if (expectedKey != null && expectedKey != apiKey) {
        return (username: null, invalidCredentials: true);
      }
      return (username: username, invalidCredentials: false);
    } catch (_) {
      return (username: null, invalidCredentials: true);
    }
  }

  Map<String, String> _extractBodyFields(Object? data) {
    if (data == null) return const {};
    if (data is Map) {
      final map = <String, String>{};
      data.forEach((k, v) {
        if (v != null && v is! List) {
          map['$k'] = '$v';
        }
      });
      return map;
    }
    if (data is String && data.isNotEmpty) {
      try {
        return Uri.splitQueryString(data);
      } catch (_) {
        return const {};
      }
    }
    return const {};
  }

  List<int> _extractPostIdsFromBody(
    Object? data,
    Map<String, String> bodyFields,
  ) {
    if (data is Map && data['post_ids[]'] is List) {
      return [
        for (final item in (data['post_ids[]'] as List))
          if (int.tryParse('$item') != null) int.parse('$item'),
      ];
    }
    if (data is String && data.contains('post_ids')) {
      final parsed = Uri(query: data).queryParametersAll['post_ids[]'];
      if (parsed != null) {
        return parsed.map(int.tryParse).whereType<int>().toList();
      }
    }
    final single = int.tryParse(bodyFields['post_ids[]'] ?? '');
    return single != null ? [single] : const [];
  }

  ResponseBody _jsonResponse(Object payload, {int statusCode = 200}) {
    return ResponseBody.fromString(
      jsonEncode(payload),
      statusCode,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
        'x-api-limit': ['$remainingApiLimit'],
      },
    );
  }

  ResponseBody _unauthorized() {
    return _jsonResponse(
      {'success': false, 'message': 'Authentication required (401).'},
      statusCode: 401,
    );
  }

  static String _normalizeHost(String raw) {
    var s = raw.trim().toLowerCase();
    s = s.replaceFirst(RegExp(r'^https?://'), '');
    final slash = s.indexOf('/');
    if (slash >= 0) s = s.substring(0, slash);
    return s.isEmpty ? 'e926.net' : s;
  }
}

/// Dio [HttpClientAdapter] delegating all requests to [FakeE621Server].
class FakeE621HttpAdapter implements HttpClientAdapter {
  FakeE621HttpAdapter(this.server);

  final FakeE621Server server;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    return server.handle(options);
  }

  @override
  void close({bool force = false}) {}
}
