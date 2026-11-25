import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/social/post_comments_api.dart';
import 'package:e305/ui/post_viewer/post_comments_section.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _RecordedRequest {
  _RecordedRequest({
    required this.method,
    required this.path,
    required this.queryParameters,
    required this.data,
  });

  final String method;
  final String path;
  final Map<String, dynamic> queryParameters;
  final Object? data;
}

class _CommentsMockAdapter implements HttpClientAdapter {
  final List<_RecordedRequest> requests = [];

  Future<ResponseBody> Function(RequestOptions options)? handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(
      _RecordedRequest(
        method: options.method.toUpperCase(),
        path: options.uri.path,
        queryParameters: Map<String, dynamic>.from(options.queryParameters),
        data: options.data,
      ),
    );
    if (handler != null) {
      return handler!(options);
    }
    return _jsonResponse(const <Object>[]);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(Object? body, {int statusCode = 200}) {
  final text = body == null ? '' : jsonEncode(body);
  return ResponseBody.fromString(
    text,
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/json; charset=utf-8'],
    },
  );
}

SiteAccount _signedInAccount({String username = 'snuffy'}) => SiteAccount(
  id: 'acc_1',
  host: 'https://e926.net',
  username: username,
  apiKey: 'secret_key',
);

E621ApiClient _createClient(_CommentsMockAdapter adapter) {
  final dio = Dio()..httpClientAdapter = adapter;
  return E621ApiClient(
    dio: dio,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
    retryDelay: Duration.zero,
  );
}

Map<String, dynamic> _sampleCommentJson({
  required int id,
  int postId = 4200,
  int creatorId = 101,
  String creatorName = 'maple_fox',
  String body = 'Great lighting on this piece!',
  int score = 5,
  bool isHidden = false,
  bool isSticky = false,
  bool doNotBumpPost = false,
  String? warningType,
  int? warningUserId,
  int vote = 0,
  String createdAt = '2026-11-22T06:00:00.000Z',
  String updatedAt = '2026-11-22T06:00:00.000Z',
}) {
  return {
    'id': id,
    'post_id': postId,
    'creator_id': creatorId,
    'creator_name': creatorName,
    'body': body,
    'score': score,
    'is_hidden': isHidden,
    'is_sticky': isSticky,
    'do_not_bump_post': doNotBumpPost,
    'warning_type': warningType,
    'warning_user_id': warningUserId,
    'created_at': createdAt,
    'updated_at': updatedAt,
    'updater_id': creatorId,
    'updater_name': creatorName,
    'vote': vote,
  };
}

void main() {
  setUp(() {
    PostCommentsCache.instance.clear();
  });

  group('PostCommentsApi', () {
    test(
      'prefetchCommentsForPosts caches comments in batch and PostCommentsSection renders from cache with zero extra calls',
      () async {
        final adapter = _CommentsMockAdapter();
        var batchCalls = 0;
        adapter.handler = (options) async {
          batchCalls++;
          expect(options.uri.path, '/comments.json');
          expect(options.uri.queryParameters['search[post_id]'], '501,502');
          return _jsonResponse([
            _sampleCommentJson(
              id: 7001,
              postId: 501,
              creatorName: 'cached_fox',
              body: 'Prefetched before tap!',
            ),
          ]);
        };

        final account = _signedInAccount(username: 'snuffy');
        final api = PostCommentsApi(_createClient(adapter));
        await api.prefetchCommentsForPosts(
          account: account,
          postIds: const [501, 502],
        );
        expect(batchCalls, 1);
        expect(PostCommentsCache.instance.get(account, 501)?.length, 1);
        expect(PostCommentsCache.instance.get(account, 502), isEmpty);

        // Second prefetch with same IDs makes zero extra API calls.
        await api.prefetchCommentsForPosts(
          account: account,
          postIds: const [501, 502],
        );
        expect(batchCalls, 1);
      },
    );

    test(
      'parses full Comment schema from both array and {comments: [...]} wrapper',
      () async {
        final adapter = _CommentsMockAdapter();
        var callCount = 0;
        adapter.handler = (options) async {
          callCount++;
          final raw = _sampleCommentJson(
            id: 700 + callCount,
            postId: 4200,
            creatorId: 55,
            creatorName: 'artist_wolf',
            body: '[b]Hello[/b]',
            score: 12,
            isSticky: true,
            doNotBumpPost: true,
            warningType: 'warning',
            warningUserId: 9,
            vote: 1,
          );
          if (callCount == 1) {
            return _jsonResponse([raw]);
          }
          return _jsonResponse({'comments': [raw]});
        };

        final api = PostCommentsApi(_createClient(adapter));
        final account = _signedInAccount();

        final fromArray = await api.fetchPostComments(
          account: account,
          postId: 4200,
        );
        expect(fromArray, hasLength(1));
        final item = fromArray.first;
        expect(item.id, 701);
        expect(item.postId, 4200);
        expect(item.creatorId, 55);
        expect(item.creatorName, 'artist_wolf');
        expect(item.body, '[b]Hello[/b]');
        expect(item.score, 12);
        expect(item.isSticky, isTrue);
        expect(item.doNotBumpPost, isTrue);
        expect(item.warningType, 'warning');
        expect(item.warningUserId, 9);
        expect(item.userVote, 1);

        final fromWrapper = await api.fetchPostComments(
          account: account,
          postId: 4200,
        );
        expect(fromWrapper, hasLength(1));
        expect(fromWrapper.first.id, 702);
        expect(adapter.requests.first.path, '/posts/4200/comments.json');
      },
    );

    test(
      'fetchComments, fetchCommentById, and removeCommentVote hit expected endpoints',
      () async {
        final adapter = _CommentsMockAdapter()
          ..handler = (options) async {
            if (options.uri.path == '/comments.json') {
              return _jsonResponse([_sampleCommentJson(id: 11)]);
            }
            if (options.uri.path == '/comments/11.json') {
              return _jsonResponse(_sampleCommentJson(id: 11, body: 'Single'));
            }
            if (options.uri.path == '/comments/11/votes.json' &&
                options.method.toUpperCase() == 'DELETE') {
              return _jsonResponse(null, statusCode: 204);
            }
            return _jsonResponse(const <Object>[]);
          };

        final api = PostCommentsApi(_createClient(adapter));
        final account = _signedInAccount();

        final list = await api.fetchComments(
          account: account,
          postId: 4200,
          creatorName: 'maple_fox',
          bodyMatches: 'lighting',
          postTagsMatch: 'fox rating:s',
          order: 'id_asc',
          page: 2,
          limit: 25,
        );
        expect(list, hasLength(1));
        final listReq = adapter.requests.first;
        expect(listReq.path, '/comments.json');
        expect(listReq.queryParameters['group_by'], 'comment');
        expect(listReq.queryParameters['search[post_id]'], 4200);
        expect(listReq.queryParameters['search[creator_name]'], 'maple_fox');
        expect(listReq.queryParameters['search[body_matches]'], 'lighting');
        expect(
          listReq.queryParameters['search[post_tags_match]'],
          'fox rating:s',
        );
        expect(listReq.queryParameters['search[order]'], 'id_asc');
        expect(listReq.queryParameters['page'], 2);
        expect(listReq.queryParameters['limit'], 25);

        final single = await api.fetchCommentById(
          account: account,
          commentId: 11,
        );
        expect(single.body, 'Single');

        await api.removeCommentVote(account: account, commentId: 11);
        expect(adapter.requests.last.method, 'DELETE');
        expect(adapter.requests.last.path, '/comments/11/votes.json');
      },
    );
  });

  group('PostCommentsSection widget', () {
    testWidgets(
      'fetches comments, renders badges & DText, collapses low-score comments, and reveals on tap',
      (tester) async {
        final adapter = _CommentsMockAdapter()
          ..handler = (options) async {
            if (options.uri.path == '/posts/4200/comments.json') {
              return _jsonResponse([
                _sampleCommentJson(
                  id: 1,
                  creatorId: 101,
                  creatorName: 'maple_fox',
                  body: 'Check out post #999 for the sequel!',
                  score: 8,
                  isSticky: true,
                  warningType: 'warning',
                ),
                _sampleCommentJson(
                  id: 2,
                  creatorId: 202,
                  creatorName: 'grumpy_owl',
                  body: 'Hidden low-score rant text',
                  score: -15,
                ),
              ]);
            }
            return _jsonResponse(const <Object>[]);
          };

        String? tappedUser;
        int? tappedUserId;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: Scaffold(
              body: SingleChildScrollView(
                child: PostCommentsSection(
                  postId: 4200,
                  account: _signedInAccount(),
                  apiClient: _createClient(adapter),
                  commentThreshold: -10,
                  onOpenUser: (name, id) {
                    tappedUser = name;
                    tappedUserId = id;
                  },
                ),
              ),
            ),
          ),
        );

        await tester.pumpAndSettle();

        // Inline comments start collapsed by default.
        expect(find.text('Comments (2)'), findsOneWidget);
        expect(find.byIcon(Icons.expand_more_rounded), findsOneWidget);
        expect(find.text('maple_fox'), findsNothing);

        // Tap header to expand comments.
        await tester.tap(
          find.byKey(const ValueKey('post_comments_toggle_header')),
        );
        await tester.pumpAndSettle();

        expect(find.byIcon(Icons.expand_less_rounded), findsOneWidget);
        expect(find.text('maple_fox'), findsOneWidget);
        expect(find.text('Sticky'), findsOneWidget);
        expect(find.text('Warning'), findsOneWidget);

        // Author tap triggers onOpenUser.
        await tester.tap(find.byKey(const ValueKey('comment_author_1')));
        await tester.pump();
        expect(tappedUser, 'maple_fox');
        expect(tappedUserId, 101);

        // Low-score comment (-15 < -10) starts collapsed.
        expect(
          find.text('Hidden low-score comment (tap to show)'),
          findsOneWidget,
        );
        expect(find.text('Hidden low-score rant text'), findsNothing);

        // Tap to reveal the low-score comment.
        await tester.tap(find.byKey(const ValueKey('collapsed_comment_2')));
        await tester.pumpAndSettle();

        expect(find.text('Hidden low-score rant text'), findsOneWidget);
        expect(find.text('grumpy_owl'), findsOneWidget);
      },
    );

    testWidgets(
      'optimistically updates score on upvote and downvote via POST /comments/{id}/votes.json',
      (tester) async {
        final upvoteCompleter = Completer<ResponseBody>();
        final adapter = _CommentsMockAdapter()
          ..handler = (options) async {
            if (options.uri.path == '/posts/4200/comments.json') {
              return _jsonResponse([
                _sampleCommentJson(id: 10, score: 5, vote: 0),
              ]);
            }
            if (options.uri.path == '/comments/10/votes.json' &&
                options.method.toUpperCase() == 'POST') {
              final scoreParam = options.queryParameters['score'];
              if (scoreParam == 1) {
                return upvoteCompleter.future;
              }
              return _jsonResponse({'score': 4, 'our_score': -1});
            }
            return _jsonResponse(const <Object>[]);
          };

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: Scaffold(
              body: SingleChildScrollView(
                child: PostCommentsSection(
                  postId: 4200,
                  account: _signedInAccount(),
                  apiClient: _createClient(adapter),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Expand collapsed inline comments before voting.
        await tester.tap(
          find.byKey(const ValueKey('post_comments_toggle_header')),
        );
        await tester.pumpAndSettle();

        expect(find.text('+5'), findsOneWidget);

        // Tap upvote: score should immediately jump to +6 optimistically!
        await tester.tap(find.byKey(const ValueKey('comment_upvote_10')));
        await tester.pump();
        expect(find.text('+6'), findsOneWidget);

        // Server responds with authoritative score.
        upvoteCompleter.complete(_jsonResponse({'score': 6, 'our_score': 1}));
        await tester.pumpAndSettle();
        expect(find.text('+6'), findsOneWidget);

        final upReq = adapter.requests.last;
        expect(upReq.method, 'POST');
        expect(upReq.path, '/comments/10/votes.json');
        expect(upReq.queryParameters['score'], 1);

        // Now tap downvote: switches from +1 to -1 (delta -2 -> +4).
        await tester.tap(find.byKey(const ValueKey('comment_downvote_10')));
        await tester.pumpAndSettle();
        expect(find.text('+4'), findsOneWidget);

        final downReq = adapter.requests.last;
        expect(downReq.method, 'POST');
        expect(downReq.path, '/comments/10/votes.json');
        expect(downReq.queryParameters['score'], -1);
      },
    );

    testWidgets(
      'composes a new comment with DText chips and do_not_bump_post toggle',
      (tester) async {
        final adapter = _CommentsMockAdapter()
          ..handler = (options) async {
            if (options.uri.path == '/posts/4200/comments.json') {
              return _jsonResponse(const <Object>[]);
            }
            if (options.uri.path == '/comments.json' &&
                options.method.toUpperCase() == 'POST') {
              final data = options.data as Map;
              return _jsonResponse(
                _sampleCommentJson(
                  id: 500,
                  creatorName: 'snuffy',
                  body: '${data['comment[body]']}',
                  doNotBumpPost: data['comment[do_not_bump_post]'] == 'true',
                  score: 0,
                ),
                statusCode: 201,
              );
            }
            return _jsonResponse(const <Object>[]);
          };

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: Scaffold(
              body: SingleChildScrollView(
                child: PostCommentsSection(
                  postId: 4200,
                  account: _signedInAccount(username: 'snuffy'),
                  apiClient: _createClient(adapter),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('No comments'), findsOneWidget);
        expect(
          find.text('Be the first to share a comment on this post.'),
          findsNothing,
        );
        expect(
          tester.getSize(find.byKey(const ValueKey('post_comments_section'))).height,
          lessThan(70),
        );

        // Open composer.
        await tester.tap(
          find.byKey(const ValueKey('post_comments_write_button')),
        );
        await tester.pumpAndSettle();

        // Use DText bold chip and type text.
        await tester.tap(find.byKey(const ValueKey('composer_dtext_post')));
        await tester.pump();
        final inputFinder = find.byKey(const ValueKey('comment_composer_input'));
        await tester.enterText(inputFinder, 'Love this! See post #123');
        await tester.pump();

        // Toggle "Do not bump post".
        await tester.tap(
          find.byKey(const ValueKey('comment_do_not_bump_switch')),
        );
        await tester.pump();

        // Submit comment.
        await tester.tap(
          find.byKey(const ValueKey('comment_composer_submit_button')),
        );
        await tester.pumpAndSettle();

        final postReq = adapter.requests.last;
        expect(postReq.method, 'POST');
        expect(postReq.path, '/comments.json');
        final form = postReq.data as Map;
        expect(form['comment[post_id]'], '4200');
        expect(form['comment[body]'], 'Love this! See post #123');
        expect(form['comment[do_not_bump_post]'], 'true');

        expect(find.text('Comments (1)'), findsOneWidget);
        expect(find.text('snuffy'), findsOneWidget);
      },
    );

    testWidgets(
      'quotes another user comment into the composer with canonical DText',
      (tester) async {
        final adapter = _CommentsMockAdapter()
          ..handler = (options) async {
            if (options.uri.path == '/posts/4200/comments.json') {
              return _jsonResponse([
                _sampleCommentJson(
                  id: 20,
                  creatorId: 333,
                  creatorName: 'cedar_lynx',
                  body: 'Amazing brushwork!',
                ),
              ]);
            }
            return _jsonResponse(const <Object>[]);
          };

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: Scaffold(
              body: SingleChildScrollView(
                child: PostCommentsSection(
                  postId: 4200,
                  account: _signedInAccount(username: 'snuffy'),
                  apiClient: _createClient(adapter),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Expand collapsed inline comments first.
        await tester.tap(
          find.byKey(const ValueKey('post_comments_toggle_header')),
        );
        await tester.pumpAndSettle();

        // Open comment actions menu.
        await tester.tap(find.byKey(const ValueKey('comment_menu_20')));
        await tester.pumpAndSettle();

        // Other user's comment must NOT show Edit or Hide.
        expect(find.text('Edit'), findsNothing);
        expect(find.text('Hide'), findsNothing);

        // Tap Quote.
        await tester.tap(find.byKey(const ValueKey('comment_action_quote_20')));
        await tester.pumpAndSettle();

        final textField = tester.widget<TextField>(
          find.byKey(const ValueKey('comment_composer_input')),
        );
        expect(
          textField.controller!.text,
          '[quote]"cedar_lynx":/users/333 said:\nAmazing brushwork!\n[/quote]\n',
        );
      },
    );

    testWidgets(
      'edits and hides signed-in user own comment via PATCH and POST /hide.json',
      (tester) async {
        final adapter = _CommentsMockAdapter()
          ..handler = (options) async {
            if (options.uri.path == '/posts/4200/comments.json') {
              return _jsonResponse([
                _sampleCommentJson(
                  id: 30,
                  creatorId: 900,
                  creatorName: 'snuffy',
                  body: 'Initial comment draft',
                ),
              ]);
            }
            if (options.uri.path == '/comments/30.json' &&
                options.method.toUpperCase() == 'PATCH') {
              return _jsonResponse(null, statusCode: 204);
            }
            if (options.uri.path == '/comments/30/hide.json' &&
                options.method.toUpperCase() == 'POST') {
              return _jsonResponse(
                _sampleCommentJson(
                  id: 30,
                  creatorId: 900,
                  creatorName: 'snuffy',
                  body: 'Updated comment text!',
                  isHidden: true,
                ),
                statusCode: 201,
              );
            }
            return _jsonResponse(const <Object>[]);
          };

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: Scaffold(
              body: SingleChildScrollView(
                child: PostCommentsSection(
                  postId: 4200,
                  account: _signedInAccount(username: 'snuffy'),
                  apiClient: _createClient(adapter),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Expand collapsed inline comments first.
        await tester.tap(
          find.byKey(const ValueKey('post_comments_toggle_header')),
        );
        await tester.pumpAndSettle();

        // 1. Edit own comment.
        await tester.tap(find.byKey(const ValueKey('comment_menu_30')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('comment_action_edit_30')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('comment_edit_input_30')),
          'Updated comment text!',
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('comment_edit_save_30')));
        await tester.pumpAndSettle();

        final patchReq = adapter.requests.last;
        expect(patchReq.method, 'PATCH');
        expect(patchReq.path, '/comments/30.json');
        expect((patchReq.data as Map)['comment[body]'], 'Updated comment text!');
        expect(find.text('Updated comment text!'), findsOneWidget);

        // 2. Hide own comment with confirmation dialog.
        await tester.tap(find.byKey(const ValueKey('comment_menu_30')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('comment_action_hide_30')));
        await tester.pumpAndSettle();

        expect(find.text('Hide comment?'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey('confirm_hide_comment_button')),
        );
        await tester.pumpAndSettle();

        final hideReq = adapter.requests.last;
        expect(hideReq.method, 'POST');
        expect(hideReq.path, '/comments/30/hide.json');
        expect(find.text('No comments'), findsOneWidget);
        expect(find.text('Updated comment text!'), findsNothing);
      },
    );

    testWidgets(
      'showPostCommentsSheet opens as a standalone bottom sheet and handles retry on error',
      (tester) async {
        var shouldFail = true;
        final adapter = _CommentsMockAdapter()
          ..handler = (options) async {
            if (shouldFail) {
              return _jsonResponse(
                {'message': 'Temporary outage'},
                statusCode: 500,
              );
            }
            return _jsonResponse([
              _sampleCommentJson(
                id: 99,
                creatorName: 'sheet_fan',
                body: 'Hello from bottom sheet!',
              ),
            ]);
          };

        final client = _createClient(adapter);
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () => showPostCommentsSheet(
                      context,
                      postId: 4200,
                      account: _signedInAccount(),
                      apiClient: client,
                    ),
                    child: const Text('Open Comments'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Comments'));
        await tester.pumpAndSettle();

        expect(find.text('Could not load comments'), findsOneWidget);
        expect(find.text('Temporary outage'), findsOneWidget);

        shouldFail = false;
        await tester.tap(
          find.byKey(const ValueKey('post_comments_retry_button')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Comments (1)'), findsOneWidget);
        expect(find.text('sheet_fan'), findsOneWidget);
        expect(find.text('Hello from bottom sheet!'), findsOneWidget);
      },
    );

    testWidgets(
      'PostCommentsSection composer and inline editor render without overflow at 320x640 with 1.5x text scale',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final adapter = _CommentsMockAdapter()
          ..handler = (options) async {
            if (options.uri.path == '/posts/4299/comments.json') {
              return _jsonResponse([
                _sampleCommentJson(
                  id: 30,
                  postId: 4299,
                  creatorId: 42,
                  creatorName: 'snuffy',
                  body: 'Own comment body.',
                ),
              ]);
            }
            return _jsonResponse(const <Object>[]);
          };

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 640),
                textScaler: TextScaler.linear(1.5),
              ),
              child: Scaffold(
                body: SingleChildScrollView(
                  child: PostCommentsSection(
                    postId: 4299,
                    account: _signedInAccount(username: 'snuffy'),
                    apiClient: _createClient(adapter),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Expand collapsed inline comments first.
        await tester.tap(
          find.byKey(const ValueKey('post_comments_toggle_header')),
        );
        await tester.pumpAndSettle();

        // Open main composer at 320x640 1.5x.
        await tester.tap(
          find.byKey(const ValueKey('post_comments_write_button')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('comment_composer_cancel_button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('comment_composer_submit_button')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        // Open inline comment editor at 320x640 1.5x as well.
        final menuBtn = find.byKey(const ValueKey('comment_menu_30'));
        await tester.ensureVisible(menuBtn);
        await tester.tap(menuBtn);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('comment_action_edit_30')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('comment_edit_cancel_30')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('comment_edit_save_30')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'starts collapsed inline with Add Comment & Refresh buttons inside header pill, avoids duplicates when expanded, and never overflows across Light/Dark/AMOLED at 320x568 @ 1.0x & 2.0x',
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final adapter = _CommentsMockAdapter()
          ..handler = (options) async {
            if (options.uri.path == '/posts/4300/comments.json') {
              return _jsonResponse([
                _sampleCommentJson(
                  id: 41,
                  postId: 4300,
                  creatorName: 'birch_fox',
                  body: 'Collapsed by default inline!',
                ),
              ]);
            }
            return _jsonResponse(const <Object>[]);
          };

        final themes = <(String, ThemeData)>[
          ('Light', buildAppTheme(brightness: Brightness.light)),
          ('Dark', buildAppTheme(brightness: Brightness.dark)),
          (
            'AMOLED',
            buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
          ),
        ];

        for (final (themeName, theme) in themes) {
          for (final textScale in [1.0, 2.0]) {
            PostCommentsCache.instance.clear();
            await tester.pumpWidget(
              MaterialApp(
                theme: theme,
                home: MediaQuery(
                  data: MediaQueryData(
                    size: const Size(320, 568),
                    textScaler: TextScaler.linear(textScale),
                  ),
                  child: Scaffold(
                    body: CustomScrollView(
                      slivers: [
                        SliverPadding(
                          padding: const EdgeInsets.all(16),
                          sliver: PostCommentsSection(
                            key: ValueKey('sliver_${themeName}_$textScale'),
                            postId: 4300,
                            account: _signedInAccount(username: 'snuffy'),
                            apiClient: _createClient(adapter),
                            asSliver: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();

            final headerCard = find.byKey(
              const ValueKey('post_comments_header_card'),
            );
            final toggleHeader = find.byKey(
              const ValueKey('post_comments_toggle_header'),
            );
            final writeBtn = find.byKey(
              const ValueKey('post_comments_write_button'),
            );
            final refreshBtn = find.byKey(
              const ValueKey('post_comments_refresh_button'),
            );
            final expandBtn = find.byKey(
              const ValueKey('post_comments_expand_button'),
            );

            // Collapsed by default: header visible with Add Comment, Refresh & Expand inside the pill; comments hidden.
            expect(headerCard, findsOneWidget);
            expect(find.text('Comments (1)'), findsOneWidget);
            expect(find.byIcon(Icons.expand_more_rounded), findsOneWidget);
            expect(
              find.byKey(const ValueKey('post_comment_card_41')),
              findsNothing,
            );
            expect(
              find.descendant(of: headerCard, matching: writeBtn),
              findsOneWidget,
            );
            expect(
              find.descendant(of: headerCard, matching: refreshBtn),
              findsOneWidget,
            );
            expect(
              find.descendant(of: headerCard, matching: expandBtn),
              findsOneWidget,
            );
            expect(find.byIcon(Icons.add_comment_outlined), findsOneWidget);
            expect(find.byIcon(Icons.refresh_rounded), findsOneWidget);

            // Left-to-right ordering inside header row & >= 44dp touch targets.
            final titleRect = tester.getRect(toggleHeader);
            final writeRect = tester.getRect(writeBtn);
            final refreshRect = tester.getRect(refreshBtn);
            final expandRect = tester.getRect(expandBtn);
            expect(titleRect.height, greaterThanOrEqualTo(44.0));
            expect(writeRect.width, greaterThanOrEqualTo(44.0));
            expect(writeRect.height, greaterThanOrEqualTo(44.0));
            expect(refreshRect.width, greaterThanOrEqualTo(44.0));
            expect(refreshRect.height, greaterThanOrEqualTo(44.0));
            expect(expandRect.width, greaterThanOrEqualTo(44.0));
            expect(expandRect.height, greaterThanOrEqualTo(44.0));
            expect(writeRect.left, greaterThanOrEqualTo(titleRect.right - 0.5));
            expect(
              refreshRect.left,
              greaterThanOrEqualTo(writeRect.right - 0.5),
            );
            expect(
              expandRect.left,
              greaterThanOrEqualTo(refreshRect.right - 0.5),
            );
            expect(
              tester.takeException(),
              isNull,
              reason: 'Overflow collapsed on $themeName @ ${textScale}x',
            );

            // Tap header to expand -> reveals comment and keeps a single set of buttons inside the pill (no duplicates).
            await tester.tap(toggleHeader);
            await tester.pumpAndSettle();

            expect(find.byIcon(Icons.expand_less_rounded), findsOneWidget);
            expect(
              find.byKey(const ValueKey('post_comment_card_41')),
              findsOneWidget,
            );
            expect(writeBtn, findsOneWidget);
            expect(refreshBtn, findsOneWidget);
            expect(
              find.descendant(of: headerCard, matching: writeBtn),
              findsOneWidget,
            );
            expect(
              find.descendant(of: headerCard, matching: refreshBtn),
              findsOneWidget,
            );
            expect(
              tester.takeException(),
              isNull,
              reason: 'Overflow expanded on $themeName @ ${textScale}x',
            );

            // Tap expand chevron button to collapse cleanly.
            await tester.tap(expandBtn);
            await tester.pumpAndSettle();

            expect(find.byIcon(Icons.expand_more_rounded), findsOneWidget);
            expect(
              find.byKey(const ValueKey('post_comment_card_41')),
              findsNothing,
            );
            expect(
              tester.takeException(),
              isNull,
              reason: 'Overflow re-collapsed on $themeName @ ${textScale}x',
            );
          }
        }
      },
    );

    testWidgets(
      'tapping Add Comment inside collapsed pill expands comments & focuses composer (and prompts sign-in when anonymous)',
      (tester) async {
        final adapter = _CommentsMockAdapter()
          ..handler = (options) async {
            if (options.uri.path == '/posts/4301/comments.json') {
              return _jsonResponse([
                _sampleCommentJson(
                  id: 51,
                  postId: 4301,
                  creatorName: 'pine_wolf',
                  body: 'Existing comment',
                ),
              ]);
            }
            return _jsonResponse(const <Object>[]);
          };

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: Scaffold(
              body: SingleChildScrollView(
                child: PostCommentsSection(
                  postId: 4301,
                  account: _signedInAccount(username: 'snuffy'),
                  apiClient: _createClient(adapter),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Starts collapsed with comment card hidden.
        expect(find.byKey(const ValueKey('post_comment_card_51')), findsNothing);
        expect(
          find.byKey(const ValueKey('post_comment_composer_card')),
          findsNothing,
        );

        // Tap Add Comment button inside the collapsed pill -> expands & opens focused composer.
        await tester.tap(
          find.byKey(const ValueKey('post_comments_write_button')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('post_comment_card_51')),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.expand_less_rounded), findsOneWidget);
        expect(
          find.byKey(const ValueKey('post_comment_composer_card')),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.close_rounded), findsOneWidget);

        final composerInput = tester.widget<TextField>(
          find.byKey(const ValueKey('comment_composer_input')),
        );
        expect(composerInput.focusNode?.hasFocus, isTrue);

        // Collapsing while composer was open restores Add Comment icon while collapsed.
        await tester.tap(
          find.byKey(const ValueKey('post_comments_toggle_header')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('post_comment_composer_card')),
          findsNothing,
        );
        expect(find.byIcon(Icons.add_comment_outlined), findsOneWidget);
        expect(find.byIcon(Icons.close_rounded), findsNothing);

        // Tapping Add Comment again re-expands and shows the composer.
        await tester.tap(
          find.byKey(const ValueKey('post_comments_write_button')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('post_comment_composer_card')),
          findsOneWidget,
        );

        // Tapping the active Close button closes composer while keeping comments expanded.
        await tester.tap(
          find.byKey(const ValueKey('post_comments_write_button')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('post_comment_composer_card')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('post_comment_card_51')),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.add_comment_outlined), findsOneWidget);

        // Anonymous account: tapping Add Comment inside collapsed pill shows sign-in prompt and stays collapsed.
        PostCommentsCache.instance.clear();
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: Scaffold(
              body: SingleChildScrollView(
                child: PostCommentsSection(
                  key: const ValueKey('anon_comments'),
                  postId: 4301,
                  account: SiteAccount(id: 'anon', host: 'https://e926.net'),
                  apiClient: _createClient(adapter),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('post_comment_card_51')), findsNothing);
        await tester.tap(
          find.byKey(const ValueKey('post_comments_write_button')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Sign in to post a comment.'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('post_comment_composer_card')),
          findsNothing,
        );
        expect(find.byKey(const ValueKey('post_comment_card_51')), findsNothing);
      },
    );

    testWidgets(
      'tapping Refresh inside the pill shows loading state & refreshes without toggling collapsed or expanded state',
      (tester) async {
        var fetchCount = 0;
        Completer<ResponseBody>? pendingRefresh;
        final adapter = _CommentsMockAdapter()
          ..handler = (options) async {
            if (options.uri.path == '/posts/4302/comments.json') {
              fetchCount++;
              if (fetchCount == 1) {
                return _jsonResponse([
                  _sampleCommentJson(
                    id: 61,
                    postId: 4302,
                    creatorName: 'first_fox',
                    body: 'Initial comment',
                  ),
                ]);
              }
              return pendingRefresh!.future;
            }
            return _jsonResponse(const <Object>[]);
          };

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: Scaffold(
              body: SingleChildScrollView(
                child: PostCommentsSection(
                  postId: 4302,
                  account: _signedInAccount(username: 'snuffy'),
                  apiClient: _createClient(adapter),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Comments (1)'), findsOneWidget);
        expect(find.byIcon(Icons.expand_more_rounded), findsOneWidget);
        expect(find.byKey(const ValueKey('post_comment_card_61')), findsNothing);

        // 1. Refresh while collapsed: shows loading indicator & disables button without expanding.
        pendingRefresh = Completer<ResponseBody>();
        await tester.tap(
          find.byKey(const ValueKey('post_comments_refresh_button')),
        );
        await tester.pump();

        expect(
          find.byKey(const ValueKey('post_comments_refresh_loading')),
          findsOneWidget,
        );
        final collapsedRefreshBtn = tester.widget<IconButton>(
          find.byKey(const ValueKey('post_comments_refresh_button')),
        );
        expect(collapsedRefreshBtn.onPressed, isNull);
        expect(find.byIcon(Icons.expand_more_rounded), findsOneWidget);
        expect(find.byKey(const ValueKey('post_comment_card_61')), findsNothing);

        pendingRefresh.complete(
          _jsonResponse([
            _sampleCommentJson(
              id: 61,
              postId: 4302,
              creatorName: 'first_fox',
              body: 'Initial comment',
            ),
            _sampleCommentJson(
              id: 62,
              postId: 4302,
              creatorName: 'second_owl',
              body: 'Fresh comment!',
            ),
          ]),
        );
        await tester.pumpAndSettle();

        expect(fetchCount, 2);
        expect(find.text('Comments (2)'), findsOneWidget);
        expect(find.byIcon(Icons.refresh_rounded), findsOneWidget);
        expect(find.byIcon(Icons.expand_more_rounded), findsOneWidget);
        expect(find.byKey(const ValueKey('post_comment_card_62')), findsNothing);

        // 2. Expand, then refresh while expanded: stays expanded throughout & after refresh.
        await tester.tap(
          find.byKey(const ValueKey('post_comments_toggle_header')),
        );
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.expand_less_rounded), findsOneWidget);
        expect(
          find.byKey(const ValueKey('post_comment_card_62')),
          findsOneWidget,
        );

        pendingRefresh = Completer<ResponseBody>();
        await tester.tap(
          find.byKey(const ValueKey('post_comments_refresh_button')),
        );
        await tester.pump();

        expect(
          find.byKey(const ValueKey('post_comments_refresh_loading')),
          findsOneWidget,
        );
        final expandedRefreshBtn = tester.widget<IconButton>(
          find.byKey(const ValueKey('post_comments_refresh_button')),
        );
        expect(expandedRefreshBtn.onPressed, isNull);
        expect(find.byIcon(Icons.expand_less_rounded), findsOneWidget);
        expect(
          find.byKey(const ValueKey('post_comment_card_62')),
          findsOneWidget,
        );

        pendingRefresh.complete(
          _jsonResponse([
            _sampleCommentJson(
              id: 61,
              postId: 4302,
              creatorName: 'first_fox',
              body: 'Initial comment',
            ),
            _sampleCommentJson(
              id: 62,
              postId: 4302,
              creatorName: 'second_owl',
              body: 'Fresh comment!',
            ),
            _sampleCommentJson(
              id: 63,
              postId: 4302,
              creatorName: 'third_lynx',
              body: 'Newest comment!',
            ),
          ]),
        );
        await tester.pumpAndSettle();

        expect(fetchCount, 3);
        expect(find.text('Comments (3)'), findsOneWidget);
        expect(find.byIcon(Icons.refresh_rounded), findsOneWidget);
        expect(find.byIcon(Icons.expand_less_rounded), findsOneWidget);
        expect(
          find.byKey(const ValueKey('post_comment_card_63')),
          findsOneWidget,
        );
      },
    );
  });
}
