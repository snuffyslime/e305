import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/social/community_interactions_api.dart';
import 'package:e305/ui/community/forum_vote_bar.dart';
import 'package:e305/ui/social/blip_thread_sheet.dart';
import 'package:e305/ui/social/dmail_filter_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _CapturedRequest {
  _CapturedRequest({
    required this.method,
    required this.path,
    required this.queryParameters,
    required this.data,
    required this.followRedirects,
  });

  final String method;
  final String path;
  final Map<String, dynamic> queryParameters;
  final Object? data;
  final bool followRedirects;

  Map<String, String> get formMap {
    final raw = data;
    if (raw is Map) {
      return raw.map((k, v) => MapEntry('$k', '$v'));
    }
    if (raw is String && raw.isNotEmpty) {
      return Uri.splitQueryString(raw);
    }
    return const {};
  }
}

class _CommunityMockAdapter implements HttpClientAdapter {
  final List<_CapturedRequest> requests = [];

  List<Map<String, dynamic>> forumVotes = [
    {
      'id': 1,
      'forum_post_id': 42,
      'creator_id': 10,
      'creator_name': 'alice_fox',
      'score': 1,
      'created_at': '2026-11-20T12:00:00.000Z',
    },
    {
      'id': 2,
      'forum_post_id': 42,
      'creator_id': 11,
      'creator_name': 'bob_wolf',
      'score': 0,
      'created_at': '2026-11-20T12:05:00.000Z',
    },
    {
      'id': 3,
      'forum_post_id': 42,
      'creator_id': 12,
      'creator_name': 'cara_lynx',
      'score': -1,
      'created_at': '2026-11-20T12:10:00.000Z',
    },
  ];

  Map<int, Map<String, dynamic>> blipsById = {
    99: {
      'id': 99,
      'creator_id': 21,
      'creator_name': 'parent_otter',
      'body': 'Anyone drawing foxes tonight?',
      'response_to': null,
      'is_deleted': false,
      'warning_type': null,
      'created_at': '2026-11-22T06:50:00.000Z',
      'updated_at': '2026-11-22T06:50:00.000Z',
    },
  };

  List<Map<String, dynamic>> blipReplies = [
    {
      'id': 101,
      'creator_id': 22,
      'creator_name': 'sketch_deer',
      'body': 'Count me in!',
      'response_to': 100,
      'is_deleted': false,
      'created_at': '2026-11-22T07:01:00.000Z',
      'updated_at': '2026-11-22T07:01:00.000Z',
    },
  ];

  int _nextVoteId = 50;
  int _nextBlipId = 200;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final method = options.method.toUpperCase();
    final path = options.uri.path;
    final captured = _CapturedRequest(
      method: method,
      path: path,
      queryParameters: Map<String, dynamic>.from(options.queryParameters),
      data: options.data,
      followRedirects: options.followRedirects,
    );
    requests.add(captured);

    // Forum post votes
    if (path == '/forum_posts/42/votes.json' && method == 'GET') {
      return _jsonResponse(forumVotes);
    }
    if (path == '/forum_posts/42/votes.json' && method == 'POST') {
      final score = int.parse(captured.formMap['forum_post_vote[score]']!);
      final vote = {
        'id': _nextVoteId++,
        'forum_post_id': 42,
        'creator_id': 99,
        'creator_name': 'tester',
        'score': score,
        'created_at': '2026-11-22T07:00:00.000Z',
      };
      forumVotes = [
        vote,
        ...forumVotes.where((v) => v['creator_name'] != 'tester'),
      ];
      return _jsonResponse(vote);
    }
    if (path == '/forum_posts/42/votes.json' && method == 'DELETE') {
      forumVotes = forumVotes
          .where((v) => v['creator_name'] != 'tester')
          .toList();
      return _emptyResponse(204);
    }

    // Forum topics & posts
    if (path == '/forum_topics/77.json' && method == 'PATCH') {
      return _emptyResponse(204);
    }
    if (path == '/forum_topics/77/hide.json' && method == 'POST') {
      return _jsonResponse({
        'id': 77,
        'title': 'Hidden Topic',
        'category_id': 2,
        'response_count': 3,
        'is_hidden': true,
      }, status: 201);
    }
    if (path == '/forum_topics/77/subscribe.json' && method == 'POST') {
      return _jsonResponse({
        'id': 77,
        'title': 'Subscribed Topic',
        'category_id': 2,
        'response_count': 3,
      }, status: 201);
    }
    if (path == '/forum_topics/77/unsubscribe.json' && method == 'POST') {
      return _jsonResponse({
        'id': 77,
        'title': 'Unsubscribed Topic',
        'category_id': 2,
        'response_count': 3,
      }, status: 201);
    }
    if (path == '/forum_topics/mark_all_as_read.json' && method == 'POST') {
      return _emptyResponse(204);
    }
    if (path == '/forum_posts/88.json' && method == 'PATCH') {
      return _emptyResponse(204);
    }
    if (path == '/forum_posts/88/hide.json' && method == 'POST') {
      return _jsonResponse({
        'id': 88,
        'topic_id': 77,
        'body': 'Hidden post',
        'is_hidden': true,
      }, status: 201);
    }
    if (path == '/forum_posts.json' && method == 'GET') {
      return _jsonResponse([
        {
          'id': 88,
          'topic_id': 77,
          'body': 'Alias proposal for red_fox',
          'creator_name': 'alice_fox',
        },
      ]);
    }

    // Blips
    if (path == '/blips/99.json' && method == 'GET') {
      return _jsonResponse(blipsById[99]!);
    }
    if (path == '/blips.json' && method == 'GET') {
      return _jsonResponse(blipReplies);
    }
    if (path == '/blips.json' && method == 'POST') {
      final form = captured.formMap;
      final created = {
        'id': _nextBlipId++,
        'creator_id': 99,
        'creator_name': 'tester',
        'body': form['blip[body]'] ?? '',
        'response_to': int.tryParse(form['blip[response_to]'] ?? ''),
        'is_deleted': false,
        'created_at': '2026-11-22T07:03:00.000Z',
        'updated_at': '2026-11-22T07:03:00.000Z',
      };
      blipReplies = [...blipReplies, created];
      return _jsonResponse(created, status: 201);
    }
    if (path == '/blips/100.json' && method == 'PATCH') {
      return _emptyResponse(204);
    }
    if (path == '/blips/100/delete.json' && method == 'POST') {
      return ResponseBody.fromString(
        '',
        302,
        headers: {
          'location': ['https://e926.net/blips'],
        },
      );
    }

    // DMails
    if (path == '/dmails/501/mark_as_unread.json' && method == 'PUT') {
      return _emptyResponse(204);
    }
    if (path == '/maintenance/user/dmail_filter.json' && method == 'PATCH') {
      return _emptyResponse(204);
    }

    // Saved Searches
    if (path == '/saved_searches/301.json' && method == 'PATCH') {
      final form = captured.formMap;
      return _jsonResponse({
        'id': 301,
        'query': form['saved_search[query]'] ?? 'fox',
        'name': form['saved_search[name]'] ?? 'Foxes',
        'is_tracked': form['saved_search[is_tracked]'] == 'true',
        'new_count': 4,
      });
    }
    if (path == '/saved_searches/mark_all_seen.json' && method == 'POST') {
      return _emptyResponse(204);
    }
    if (path == '/saved_searches/badge.json' && method == 'GET') {
      return _jsonResponse({'count': 12, 'fresh': true});
    }

    return _jsonResponse({'message': 'Unhandled $method $path'}, status: 404);
  }

  ResponseBody _jsonResponse(Object payload, {int status = 200}) {
    return ResponseBody.fromString(
      jsonEncode(payload),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  ResponseBody _emptyResponse(int status) {
    return ResponseBody.fromString('', status);
  }

  @override
  void close({bool force = false}) {}
}

({
  SiteAccount account,
  SiteAccount anonAccount,
  E621ApiClient client,
  CommunityInteractionsApi api,
  _CommunityMockAdapter adapter,
})
_createHarness() {
  final adapter = _CommunityMockAdapter();
  final dio = Dio()..httpClientAdapter = adapter;
  final client = E621ApiClient(
    dio: dio,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
    retryDelay: Duration.zero,
  );
  final api = CommunityInteractionsApi(client);
  final account = SiteAccount(
    id: 'acc_1',
    host: 'https://e926.net',
    username: 'tester',
    apiKey: 'api_secret_123',
  );
  final anonAccount = SiteAccount(id: 'acc_anon', host: 'https://e926.net');
  return (
    account: account,
    anonAccount: anonAccount,
    client: client,
    api: api,
    adapter: adapter,
  );
}

void main() {
  group('CommunityInteractionsApi', () {
    test('handles forum topic/post mutations, search, and votes', () async {
      final h = _createHarness();

      final votes = await h.api.fetchForumPostVotes(
        account: h.account,
        forumPostId: 42,
      );
      expect(votes, hasLength(3));
      expect(votes.first.creatorName, 'alice_fox');
      expect(votes.first.score, 1);

      final cast = await h.api.voteForumPost(
        account: h.account,
        forumPostId: 42,
        score: 2,
      );
      expect(cast.score, 2);
      expect(cast.isFlip, isTrue);
      expect(h.adapter.requests.last.formMap['forum_post_vote[score]'], '2');

      expect(
        () => h.api.voteForumPost(
          account: h.account,
          forumPostId: 42,
          score: 99,
        ),
        throwsArgumentError,
      );

      await h.api.removeForumPostVote(account: h.account, forumPostId: 42);
      expect(h.adapter.requests.last.method, 'DELETE');
      expect(h.adapter.requests.last.path, '/forum_posts/42/votes.json');

      await h.api.updateForumTopic(
        account: h.account,
        topicId: 77,
        title: 'Updated BUR',
        body: 'Revised rationale',
        categoryId: 2,
        isSticky: true,
        isLocked: false,
      );
      final updateTopicReq = h.adapter.requests.last;
      expect(updateTopicReq.method, 'PATCH');
      expect(updateTopicReq.path, '/forum_topics/77.json');
      expect(updateTopicReq.formMap['forum_topic[title]'], 'Updated BUR');
      expect(
        updateTopicReq.formMap['forum_topic[original_post_attributes][body]'],
        'Revised rationale',
      );
      expect(updateTopicReq.formMap['forum_topic[category_id]'], '2');
      expect(updateTopicReq.formMap['forum_topic[is_sticky]'], 'true');
      expect(updateTopicReq.formMap['forum_topic[is_locked]'], 'false');

      final hiddenTopic = await h.api.hideForumTopic(
        account: h.account,
        topicId: 77,
      );
      expect(hiddenTopic?.isHidden, isTrue);

      final subTopic = await h.api.subscribeForumTopic(
        account: h.account,
        topicId: 77,
      );
      expect(subTopic?.id, 77);

      final unsubTopic = await h.api.unsubscribeForumTopic(
        account: h.account,
        topicId: 77,
      );
      expect(unsubTopic?.id, 77);

      await h.api.markForumCategoryRead(account: h.account, categoryId: 2);
      expect(h.adapter.requests.last.path, '/forum_topics/mark_all_as_read.json');
      expect(h.adapter.requests.last.formMap['category_id'], '2');

      await h.api.updateForumPost(
        account: h.account,
        postId: 88,
        body: 'Edited post body',
      );
      expect(h.adapter.requests.last.method, 'PATCH');
      expect(h.adapter.requests.last.formMap['forum_post[body]'], 'Edited post body');

      final hiddenPost = await h.api.hideForumPost(
        account: h.account,
        postId: 88,
      );
      expect(hiddenPost?.isHidden, isTrue);

      final searchResults = await h.api.searchForumPosts(
        account: h.account,
        bodyMatches: 'red_fox',
        creatorName: 'alice_fox',
        topicTitleMatches: 'Alias',
        topicCategoryId: 2,
        page: 2,
        limit: 20,
      );
      expect(searchResults, hasLength(1));
      final searchReq = h.adapter.requests.last;
      expect(searchReq.queryParameters['search[body_matches]'], 'red_fox');
      expect(searchReq.queryParameters['search[creator_name]'], 'alice_fox');
      expect(searchReq.queryParameters['search[topic_title_matches]'], 'Alias');
      expect(searchReq.queryParameters['search[topic_category_id]'], 2);
      expect(searchReq.queryParameters['page'], 2);
      expect(searchReq.queryParameters['limit'], 20);
    });

    test('handles blips fetch/replies/edit/delete including 302 redirect', () async {
      final h = _createHarness();

      final parent = await h.api.fetchBlipById(account: h.account, blipId: 99);
      expect(parent.id, 99);
      expect(parent.creatorName, 'parent_otter');

      final replies = await h.api.fetchBlipReplies(
        account: h.account,
        responseToId: 100,
      );
      expect(replies, hasLength(1));
      expect(
        h.adapter.requests.last.queryParameters['search[response_to]'],
        100,
      );

      await h.api.updateBlip(
        account: h.account,
        blipId: 100,
        body: 'Updated blip text',
      );
      expect(h.adapter.requests.last.method, 'PATCH');
      expect(h.adapter.requests.last.formMap['blip[body]'], 'Updated blip text');

      await h.api.deleteBlip(account: h.account, blipId: 100);
      expect(h.adapter.requests.last.method, 'POST');
      expect(h.adapter.requests.last.path, '/blips/100/delete.json');
      expect(h.adapter.requests.last.followRedirects, isFalse);
    });

    test('handles DMail unread/filter and Saved Search update/seen/badge', () async {
      final h = _createHarness();

      await h.api.markDmailUnread(account: h.account, dmailId: 501);
      expect(h.adapter.requests.last.method, 'PUT');
      expect(h.adapter.requests.last.path, '/dmails/501/mark_as_unread.json');

      await h.api.updateDmailFilter(
        account: h.account,
        dmailId: 501,
        words: 'spammer promo',
      );
      final filterReq = h.adapter.requests.last;
      expect(filterReq.method, 'PATCH');
      expect(filterReq.path, '/maintenance/user/dmail_filter.json');
      expect(filterReq.formMap['dmail_id'], '501');
      expect(filterReq.formMap['dmail_filter[words]'], 'spammer promo');

      final updatedSearch = await h.api.updateSavedSearch(
        account: h.account,
        id: 301,
        query: 'fox forest rating:s',
        name: 'Safe Foxes',
        isTracked: true,
      );
      expect(updatedSearch.id, 301);
      expect(updatedSearch.name, 'Safe Foxes');
      expect(updatedSearch.query, 'fox forest rating:s');
      expect(updatedSearch.isTracked, isTrue);

      await h.api.markAllSavedSearchesSeen(account: h.account);
      expect(h.adapter.requests.last.method, 'POST');
      expect(h.adapter.requests.last.path, '/saved_searches/mark_all_seen.json');

      final badge = await h.api.fetchSavedSearchBadge(account: h.account);
      expect(badge.count, 12);
      expect(badge.fresh, isTrue);

      // Anonymous guard check
      await expectLater(
        () => h.api.fetchSavedSearchBadge(account: h.anonAccount),
        throwsA(isA<ApiException>().having((e) => e.isUnauthorized, 'unauth', isTrue)),
      );
    });

    test('buildWebDmailReplyUrl builds clean prefilled reply URLs', () {
      final account = SiteAccount(
        id: 'a1',
        host: 'https://e621.net',
        username: 'tester',
        apiKey: 'key',
      );

      final uri1 = buildWebDmailReplyUrl(
        account,
        toName: 'artist_fox',
        title: 'Commission inquiry',
      );
      expect(uri1.scheme, 'https');
      expect(uri1.host, 'e621.net');
      expect(uri1.path, '/dmails/new');
      expect(uri1.queryParameters['dmail[to_name]'], 'artist_fox');
      expect(uri1.queryParameters['dmail[title]'], 'Re: Commission inquiry');

      final uri2 = buildWebDmailReplyUrl(
        account,
        toName: 'artist_fox',
        title: 'Re: Already prefixed',
      );
      expect(uri2.queryParameters['dmail[title]'], 'Re: Already prefixed');
    });
  });

  group('ForumPostVoteBar widget', () {
    testWidgets('votes, switches, unvotes, and opens voters bottom sheet', (
      tester,
    ) async {
      final h = _createHarness();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: ForumPostVoteBar(
                account: h.account,
                apiClient: h.client,
                interactionsApi: h.api,
                forumPostId: 42,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Initial 3 votes fetched automatically.
      expect(find.text('3 votes'), findsOneWidget);
      expect(find.byKey(const ValueKey('forum_vote_consensus_meter_42')), findsOneWidget);

      // Cast +1 upvote -> becomes 4 votes.
      await tester.tap(find.byKey(const ValueKey('forum_vote_btn_1_42')));
      await tester.pumpAndSettle();
      expect(find.text('4 votes'), findsOneWidget);
      expect(
        h.adapter.requests.any(
          (r) =>
              r.method == 'POST' &&
              r.path == '/forum_posts/42/votes.json' &&
              r.formMap['forum_post_vote[score]'] == '1',
        ),
        isTrue,
      );

      // Switch to Flip (score 2).
      await tester.tap(find.byKey(const ValueKey('forum_vote_btn_2_42')));
      await tester.pumpAndSettle();
      expect(
        h.adapter.requests.last.formMap['forum_post_vote[score]'],
        '2',
      );

      // Open voters bottom sheet by tapping the vote count pill.
      await tester.tap(find.byKey(const ValueKey('forum_vote_count_button_42')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('forum_voters_sheet_42')), findsOneWidget);
      expect(find.text('alice_fox'), findsOneWidget);
      expect(find.text('bob_wolf'), findsOneWidget);
      expect(find.text('cara_lynx'), findsOneWidget);
      expect(find.text('tester'), findsOneWidget);

      // Filter voters to Flip only.
      final flipFilterChip = find.descendant(
        of: find.byKey(const ValueKey('forum_voters_sheet_42')),
        matching: find.text('Flip (1)'),
      );
      await tester.ensureVisible(flipFilterChip);
      await tester.pumpAndSettle();
      await tester.tap(flipFilterChip);
      await tester.pumpAndSettle();
      expect(find.text('tester'), findsOneWidget);
      expect(find.text('alice_fox'), findsNothing);

      // Close voters sheet.
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      // Tap Flip again to unvote (DELETE).
      await tester.tap(find.byKey(const ValueKey('forum_vote_btn_2_42')));
      await tester.pumpAndSettle();
      expect(h.adapter.requests.last.method, 'DELETE');
      expect(find.text('3 votes'), findsOneWidget);
    });
  });

  group('BlipThreadSheet widget', () {
    testWidgets('shows parent + replies, live edit countdown, inline edit, reply, and delete', (
      tester,
    ) async {
      final h = _createHarness();
      final fixedNow = DateTime.utc(2026, 11, 22, 7, 1, 30);
      final ownedBlip = BlipDetailItem(
        id: 100,
        creatorId: 99,
        creatorName: 'tester',
        body: 'Drawing a red fox right now!',
        responseTo: 99,
        createdAt: DateTime.utc(2026, 11, 22, 7, 0, 0),
      );

      BlipDetailItem? updatedCallbackBlip;
      int? deletedCallbackId;
      BlipThreadResult? sheetResult;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () async {
                    sheetResult = await showBlipThreadSheet(
                      context: context,
                      account: h.account,
                      apiClient: h.client,
                      interactionsApi: h.api,
                      blip: ownedBlip,
                      nowProvider: () => fixedNow,
                      onBlipUpdated: (b) => updatedCallbackBlip = b,
                      onBlipDeleted: (id) => deletedCallbackId = id,
                    );
                  },
                  child: const Text('Open Thread'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Thread'));
      await tester.pumpAndSettle();

      // Parent blip & replies loaded.
      expect(find.byKey(const ValueKey('blip_parent_card_99')), findsOneWidget);
      expect(find.text('Anyone drawing foxes tonight?'), findsOneWidget);
      expect(find.byKey(const ValueKey('blip_focused_card_100')), findsOneWidget);
      expect(find.byKey(const ValueKey('blip_reply_card_101')), findsOneWidget);
      expect(find.text('Count me in!'), findsOneWidget);

      // 5-minute edit window countdown (1m30s elapsed -> 03:30 left).
      expect(find.text('Editable • 03:30'), findsOneWidget);

      // Inline edit flow.
      await tester.tap(find.byKey(const ValueKey('blip_edit_button')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('blip_edit_input')),
        'Drawing a red fox with shading!',
      );
      await tester.tap(find.byKey(const ValueKey('blip_edit_save_button')));
      await tester.pumpAndSettle();

      expect(updatedCallbackBlip?.body, 'Drawing a red fox with shading!');
      expect(find.text('Drawing a red fox with shading!'), findsOneWidget);

      // Inline reply composer flow.
      await tester.enterText(
        find.byKey(const ValueKey('blip_thread_reply_input')),
        'Awesome, sharing WIP soon!',
      );
      await tester.tap(find.byKey(const ValueKey('blip_thread_reply_send_button')));
      await tester.pumpAndSettle();

      expect(find.text('Awesome, sharing WIP soon!'), findsOneWidget);
      expect(find.text('Replies (2)'), findsOneWidget);

      // Delete flow -> confirms dialog -> hits POST /blips/100/delete.json -> pops.
      await tester.tap(find.byKey(const ValueKey('blip_delete_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('blip_delete_confirm_button')));
      await tester.pumpAndSettle();

      expect(deletedCallbackId, 100);
      expect(sheetResult?.wasDeleted, isTrue);
      expect(find.byKey(const ValueKey('blip_thread_sheet_100')), findsNothing);
    });

    testWidgets('disables editing when 5-minute window has expired', (
      tester,
    ) async {
      final h = _createHarness();
      final fixedNow = DateTime.utc(2026, 11, 22, 7, 10, 0);
      final expiredBlip = BlipDetailItem(
        id: 100,
        creatorId: 99,
        creatorName: 'tester',
        body: 'Older blip',
        createdAt: DateTime.utc(2026, 11, 22, 7, 0, 0),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BlipThreadSheet(
              account: h.account,
              apiClient: h.client,
              interactionsApi: h.api,
              blip: expiredBlip,
              nowProvider: () => fixedNow,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Edit window expired'), findsOneWidget);
      final editButton = tester.widget<ButtonStyleButton>(
        find.byKey(const ValueKey('blip_edit_button')),
      );
      expect(editButton.onPressed, isNull);
    });
  });

  group('DmailFilterSheet widget', () {
    testWidgets('mutes sender via quick chip, saves filter, and returns words', (
      tester,
    ) async {
      final h = _createHarness();
      String? savedWords;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () async {
                    savedWords = await showDmailFilterSheet(
                      context: context,
                      account: h.account,
                      apiClient: h.client,
                      interactionsApi: h.api,
                      dmailId: 501,
                      senderName: 'noisy_bot',
                      initialWords: 'raffle',
                    );
                  },
                  child: const Text('Filter DMail'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Filter DMail'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('dmail_filter_sheet_501')), findsOneWidget);

      // Tap quick mute sender chip -> appends noisy_bot to existing 'raffle'.
      await tester.tap(
        find.byKey(const ValueKey('dmail_filter_mute_sender_chip')),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('dmail_filter_save_button')));
      await tester.pumpAndSettle();

      expect(savedWords, 'raffle noisy_bot');
      final lastReq = h.adapter.requests.last;
      expect(lastReq.method, 'PATCH');
      expect(lastReq.path, '/maintenance/user/dmail_filter.json');
      expect(lastReq.formMap['dmail_id'], '501');
      expect(lastReq.formMap['dmail_filter[words]'], 'raffle noisy_bot');
    });
  });
}
