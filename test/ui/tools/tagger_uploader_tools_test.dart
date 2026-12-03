import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/tools/tagger_uploader_tools_api.dart';
import 'package:e305/ui/listings/community_transparency_screens.dart';
import 'package:e305/ui/listings/listing_scaffold_widgets.dart';
import 'package:e305/ui/tags/tag_preview_and_related_sheets.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/uploads/my_uploads_and_karma_sheets.dart';
import 'package:e305/ui/widgets/bottom_chrome.dart';
import 'package:e305/ui/widgets/dtext_composer_field.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _CapturedRequest {
  _CapturedRequest({
    required this.method,
    required this.uri,
    required this.body,
  });

  final String method;
  final Uri uri;
  final String body;
}

class _MockToolsAdapter implements HttpClientAdapter {
  final List<_CapturedRequest> requests = [];
  bool return403ForUploads = false;

  final List<Map<String, dynamic>> tagPreviewResponse = [
    {
      'id': 10,
      'name': 'canine_paws',
      'alias': 'paws',
      'resolved': 'paws',
      'category': 0,
      'post_count': 42000,
      'implies': <String>[],
    },
    {
      'id': 11,
      'name': 'red_fox',
      'category': 5,
      'post_count': 18500,
      'implies': ['fox', 'canine'],
    },
    {
      'id': 12,
      'name': 'solo',
      'category': 0,
      'post_count': 900000,
      'implies': <String>[],
    },
    {
      'name': 'foxxo_typo_xyz',
      'category': 0,
      'post_count': 0,
      'implies': <String>[],
    },
  ];

  final List<Map<String, dynamic>> relatedTagsResponse = [
    {'name': 'fox', 'category_id': 5, 'count': 95000},
    {'name': 'fluffy_tail', 'category_id': 0, 'count': 41000},
    {'name': 'nick_wilde', 'category_id': 4, 'count': 12000},
    {'name': 'zootopia', 'category_id': 3, 'count': 16000},
    {'name': 'hi_res', 'category_id': 7, 'count': 420000},
  ];

  final List<Map<String, dynamic>> tagTypeVersions = [
    {
      'id': 701,
      'tag_id': 88,
      'tag_name': 'red_fox',
      'creator_id': 5,
      'creator_name': 'tag_curator',
      'old_type': 0,
      'new_type': 5,
      'is_locked': true,
      'created_at': '2026-11-10T12:00:00.000Z',
      'updated_at': '2026-11-10T12:00:00.000Z',
    },
  ];

  final List<Map<String, dynamic>> uploads = [
    {
      'id': 501,
      'uploader_id': 7,
      'uploader_name': 'tester',
      'source': 'https://www.furaffinity.net/view/11111/',
      'rating': 's',
      'tag_string': 'red_fox solo outdoors',
      'status': 'completed',
      'post_id': 90001,
      'file_ext': 'png',
      'file_size': 1048576,
      'image_width': 1920,
      'image_height': 1080,
      'description': 'Finished artwork.',
      'warning_messages': <String>[],
      'is_animated': false,
      'has_sound': false,
      'as_pending': false,
      'created_at': '2026-11-20T10:00:00.000Z',
    },
    {
      'id': 502,
      'uploader_id': 7,
      'uploader_name': 'tester',
      'source': 'https://blocked.example/image.png',
      'rating': 'q',
      'tag_string': 'fox',
      'status': 'failed',
      'post_id': null,
      'error_message': 'Source URL is not on the upload whitelist.',
      'warning_messages': ['Tag count below recommended minimum'],
      'is_animated': false,
      'has_sound': false,
      'as_pending': false,
      'created_at': '2026-11-21T11:00:00.000Z',
    },
    {
      'id': 503,
      'uploader_id': 7,
      'uploader_name': 'tester',
      'source': 'https://d.furaffinity.net/art/test.png',
      'rating': 's',
      'tag_string': 'canine portrait',
      'status': 'processing',
      'processing_step': 'thumbnail',
      'post_id': null,
      'warning_messages': <String>[],
      'is_animated': false,
      'has_sound': false,
      'as_pending': false,
      'created_at': '2026-11-22T09:00:00.000Z',
    },
  ];

  final List<Map<String, dynamic>> karmaEvents = [
    {
      'id': 801,
      'user_id': 7,
      'creator_id': 2,
      'post_id': 90001,
      'reason': 'approved',
      'delta': 1,
      'balance': 24,
      'extra_data': <String, dynamic>{},
      'created_at': '2026-11-20T12:00:00.000Z',
    },
    {
      'id': 802,
      'user_id': 7,
      'creator_id': 3,
      'post_id': 88012,
      'reason': 'deleted',
      'delta': -1,
      'balance': 23,
      'extra_data': <String, dynamic>{},
      'created_at': '2026-11-18T12:00:00.000Z',
    },
    {
      'id': 803,
      'user_id': 7,
      'creator_id': 3,
      'post_id': 87005,
      'reason': 'replacement_penalty',
      'delta': -10,
      'balance': 24,
      'extra_data': <String, dynamic>{},
      'created_at': '2026-11-15T12:00:00.000Z',
    },
  ];

  final List<Map<String, dynamic>> whitelists = [
    {
      'id': 1,
      'pattern': 'https://d.furaffinity.net/*',
      'domain': 'd.furaffinity.net',
      'path': '/art/*',
      'note': 'FurAffinity direct media CDN',
      'reason': '',
      'allowed': true,
      'hidden': false,
    },
    {
      'id': 2,
      'pattern': 'https://blocked.example/*',
      'domain': 'blocked.example',
      'path': '/*',
      'note': 'Hotlink-protected host',
      'reason': 'Returns HTML error page instead of image',
      'allowed': false,
      'hidden': false,
    },
    {
      'id': 3,
      'pattern': r'https://i\.4cdn\.org/.*',
      'domain': r'i\.4cdn\.org',
      'path': r'/.*',
      'note': '4chan image CDN',
      'reason': '',
      'allowed': true,
      'hidden': false,
    },
    {
      'id': 4,
      'pattern': r'https://boards\.4chan\.org/.*',
      'domain': r'boards\.4chan\.org',
      'path': r'/.*',
      'note': '',
      'reason': 'HTML thread page, use 4chan CDN image URL instead',
      'allowed': false,
      'hidden': false,
    },
  ];

  final List<Map<String, dynamic>> userPosts = [
    {
      'id': 91001,
      'created_at': '2026-11-20T10:00:00.000Z',
      'updated_at': '2026-11-20T10:05:00.000Z',
      'rating': 's',
      'uploader_id': 7,
      'uploader_name': 'tester',
      'description': 'Active uploaded post.',
      'sources': ['https://www.furaffinity.net/view/91001/'],
      'files': {
        'meta': {'ext': 'png', 'size': 524288},
        'original': {
          'width': 1600,
          'height': 1200,
          'url': 'https://static1.e621.net/data/91001.png',
        },
        'preview': {'jpg': 'https://static1.e621.net/data/preview/91001.jpg'},
      },
      'tags': {
        'artist': ['sample_artist'],
        'species': ['red_fox'],
        'general': ['solo', 'outdoors'],
      },
      'flags': {'pending': false, 'flagged': false, 'deleted': false},
      'stats': {'score': 12, 'fav_count': 4},
    },
    {
      'id': 91002,
      'created_at': '2026-11-21T15:30:00.000Z',
      'updated_at': '2026-11-21T15:30:00.000Z',
      'rating': 'q',
      'uploader_id': 7,
      'uploader_name': 'tester',
      'description': 'Pending review upload.',
      'sources': ['https://www.furaffinity.net/view/91002/'],
      'files': {
        'meta': {'ext': 'jpg', 'size': 262144},
        'original': {
          'width': 1200,
          'height': 900,
          'url': 'https://static1.e621.net/data/91002.jpg',
        },
        'preview': {'jpg': 'https://static1.e621.net/data/preview/91002.jpg'},
      },
      'tags': {
        'species': ['wolf'],
        'general': ['portrait'],
      },
      'flags': {'pending': true, 'flagged': false, 'deleted': false},
      'stats': {'score': 3, 'fav_count': 1},
    },
  ];

  final List<Map<String, dynamic>> avoidPostings = [
    {
      'id': 301,
      'artist_id': 401,
      'artist_name': 'strict_artist',
      'other_names': ['strict_alt'],
      'details': '',
      'is_active': true,
      'created_at': '2025-01-01T00:00:00.000Z',
      'updated_at': '2026-06-01T00:00:00.000Z',
    },
    {
      'id': 302,
      'artist_id': 402,
      'artist_name': 'conditional_artist',
      'other_names': <String>[],
      'details': 'Only [b]commissioner[/b] may upload paid artwork.',
      'is_active': true,
      'created_at': '2025-03-01T00:00:00.000Z',
      'updated_at': '2026-08-15T00:00:00.000Z',
    },
    {
      'id': 303,
      'artist_id': 403,
      'artist_name': 'retired_dnp_artist',
      'other_names': <String>[],
      'details': 'Removed by artist request.',
      'is_active': false,
      'created_at': '2024-01-01T00:00:00.000Z',
      'updated_at': '2026-02-01T00:00:00.000Z',
    },
  ];

  final List<Map<String, dynamic>> avoidPostingVersions = [
    {
      'id': 910,
      'avoid_posting_id': 302,
      'updater_id': 1,
      'updater_name': 'bd_staff_fox',
      'artist_name': 'conditional_artist',
      'details': 'Only [b]commissioner[/b] may upload paid artwork.',
      'is_active': true,
      'updated_at': '2026-08-15T00:00:00.000Z',
    },
    {
      'id': 905,
      'avoid_posting_id': 302,
      'updater_id': 1,
      'updater_name': 'bd_staff_fox',
      'artist_name': 'conditional_artist',
      'details': '',
      'is_active': true,
      'updated_at': '2025-03-01T00:00:00.000Z',
    },
  ];

  final List<Map<String, dynamic>> modActions = [
    {
      'id': 1001,
      'creator_id': 2,
      'creator_name': 'mod_wolf',
      'action': 'user_ban',
      'values': {'user_id': 444, 'duration': 7, 'reason': 'Spamming comments'},
      'created_at': '2026-11-21T18:00:00.000Z',
    },
    {
      'id': 1002,
      'creator_id': 3,
      'creator_name': 'admin_fox',
      'action': 'tag_alias_create',
      'values': {'alias_desc': 'canine_paws -> paws'},
      'created_at': '2026-11-21T16:00:00.000Z',
    },
    {
      'id': 1003,
      'creator_id': 2,
      'creator_name': 'mod_wolf',
      'action': 'takedown_process',
      'values': {'takedown_id': 612, 'post_id': 90001},
      'created_at': '2026-11-21T14:00:00.000Z',
    },
  ];

  final List<Map<String, dynamic>> takedowns = [
    {
      'id': 612,
      'status': 'approved',
      'approver_id': 2,
      'reason': 'Artist requested removal of Patreon exclusives.',
      'reason_hidden': false,
      'source': 'https://artist.example/gallery',
      'instructions': 'Remove tagged exclusives.',
      'notes': 'Verified via DM.',
      'post_count': 4,
      'post_ids': [90001, 90002],
      'created_at': '2026-11-19T10:00:00.000Z',
      'updated_at': '2026-11-20T12:00:00.000Z',
    },
    {
      'id': 613,
      'status': 'pending',
      'approver_id': null,
      'reason': 'Private reason',
      'reason_hidden': true,
      'post_count': 2,
      'created_at': '2026-11-21T08:00:00.000Z',
      'updated_at': '2026-11-21T08:00:00.000Z',
    },
  ];

  int _nextTakedownId = 700;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    String rawBody = '';
    if (requestStream != null) {
      final chunks = await requestStream.toList();
      final bytes = chunks.expand((c) => c).toList();
      rawBody = utf8.decode(bytes);
    } else if (options.data != null) {
      rawBody = options.data.toString();
    }

    requests.add(
      _CapturedRequest(
        method: options.method.toUpperCase(),
        uri: options.uri,
        body: rawBody,
      ),
    );

    final path = options.uri.path;
    final qp = options.uri.queryParameters;

    if (path.endsWith('/tags/preview.json') && options.method == 'POST') {
      return _jsonResponse(tagPreviewResponse);
    }

    if (path.endsWith('/related_tag/bulk.json') && options.method == 'POST') {
      final catMatch = RegExp(r'category_id=(\d+)').firstMatch(rawBody);
      final catId = catMatch != null ? int.tryParse(catMatch.group(1)!) : null;
      final filtered = catId == null
          ? relatedTagsResponse
          : relatedTagsResponse
                .where((item) => item['category_id'] == catId)
                .toList();
      return _jsonResponse(filtered);
    }

    if (RegExp(r'/tags/\d+/correction\.json$').hasMatch(path)) {
      if (options.method == 'POST') {
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            Headers.contentTypeHeader: ['application/json; charset=utf-8'],
          },
        );
      }
      return _jsonResponse({
        'post_count': 100,
        'real_post_count': 104,
        'category': 0,
        'category_cache': 5,
        'tag': {'id': 88, 'name': 'red_fox'},
      });
    }

    if (path.endsWith('/tag_type_versions.json')) {
      return _jsonResponse(tagTypeVersions);
    }

    if (path.endsWith('/dtext_preview.json') && options.method == 'POST') {
      return _jsonResponse({
        'html': '<p><strong>Server Bold</strong> referencing <a href="/posts/90001">post #90001</a></p>',
        'posts': [
          {'id': 90001},
        ],
      });
    }

    if (path.endsWith('/uploads.json')) {
      if (return403ForUploads) {
        return _jsonResponse({
          'success': false,
          'message': 'Access Denied',
        }, statusCode: 403);
      }
      final status = qp['search[status]'];
      final filtered = status == null || status.isEmpty
          ? uploads
          : uploads.where((u) => u['status'] == status).toList();
      return _jsonResponse(filtered);
    }

    if (path.endsWith('/posts.json')) {
      final tags = (qp['tags'] ?? '').toLowerCase();
      final filtered = userPosts.where((post) {
        final flags = post['flags'] as Map<String, dynamic>;
        if (tags.contains('status:pending')) return flags['pending'] == true;
        if (tags.contains('status:active')) {
          return flags['pending'] != true &&
              flags['flagged'] != true &&
              flags['deleted'] != true;
        }
        if (tags.contains('status:flagged')) return flags['flagged'] == true;
        if (tags.contains('status:deleted')) return flags['deleted'] == true;
        return true;
      }).toList();
      return _jsonResponse({'posts': filtered});
    }

    if (path.endsWith('/upload_karma_events.json')) {
      return _jsonResponse(karmaEvents);
    }

    if (path.endsWith('/upload_whitelists/is_allowed.json')) {
      final url = qp['url'] ?? '';
      final allowed = url.contains('furaffinity.net');
      return _jsonResponse({
        'url': url,
        'domain': allowed ? 'd.furaffinity.net' : 'blocked.example',
        'is_allowed': allowed,
        'reason': allowed ? '' : 'Host is not whitelisted',
      });
    }

    if (path.endsWith('/upload_whitelists.json')) {
      final rawDomain = (qp['search[domain]'] ?? '').toLowerCase();
      final domain = rawDomain.replaceAll('*', '');
      final filtered = domain.isEmpty
          ? whitelists
          : whitelists
                .where(
                  (w) => (w['domain'] as String)
                      .replaceAll(r'\', '')
                      .toLowerCase()
                      .contains(domain),
                )
                .toList();
      return _jsonResponse(filtered);
    }

    if (path.endsWith('/avoid_postings.json')) {
      final query = (qp['search[any_name_matches]'] ?? '').toLowerCase();
      final activeParam = qp['search[is_active]'];
      final filtered = avoidPostings.where((item) {
        if (query.isNotEmpty &&
            !(item['artist_name'] as String).toLowerCase().contains(query)) {
          return false;
        }
        if (activeParam == 'true' && item['is_active'] != true) return false;
        if (activeParam == 'false' && item['is_active'] != false) return false;
        return true;
      }).toList();
      return _jsonResponse(filtered);
    }

    if (path.endsWith('/avoid_posting_versions.json')) {
      return _jsonResponse(avoidPostingVersions);
    }

    if (path.endsWith('/post_approvals.json')) {
      return _jsonResponse([
        {
          'id': 333,
          'user_id': 2,
          'user_name': 'mod_wolf',
          'post_id': 90001,
          'created_at': '2026-11-20T12:00:00.000Z',
          'updated_at': '2026-11-20T12:00:00.000Z',
        },
      ]);
    }

    if (path.endsWith('/mod_actions.json')) {
      final creator = (qp['search[creator_name]'] ?? '').toLowerCase();
      final filtered = creator.isEmpty
          ? modActions
          : modActions
                .where(
                  (a) => (a['creator_name'] as String).toLowerCase() == creator,
                )
                .toList();
      return _jsonResponse(filtered);
    }

    if (path.endsWith('/takedowns.json') && options.method == 'POST') {
      final created = {
        'id': _nextTakedownId++,
        'status': 'pending',
        'approver_id': null,
        'reason': 'Submitted via e305',
        'reason_hidden': rawBody.contains('reason_hidden%5D=true'),
        'post_count': 2,
        'post_ids': [12345, 67890],
        'created_at': '2026-11-22T10:00:00.000Z',
        'updated_at': '2026-11-22T10:00:00.000Z',
      };
      takedowns.insert(0, created);
      return _jsonResponse(created, statusCode: 201);
    }

    if (RegExp(r'/takedowns/(\d+)\.json$').hasMatch(path)) {
      final id = int.parse(
        RegExp(r'/takedowns/(\d+)\.json$').firstMatch(path)!.group(1)!,
      );
      final found = takedowns.firstWhere(
        (t) => t['id'] == id,
        orElse: () => takedowns.first,
      );
      return _jsonResponse(found);
    }

    if (path.endsWith('/takedowns.json')) {
      final status = qp['search[status]'];
      final filtered = status == null || status.isEmpty
          ? takedowns
          : takedowns.where((t) => t['status'] == status).toList();
      return _jsonResponse(filtered);
    }

    if (path.endsWith('/email_blacklists.json')) {
      return _jsonResponse([
        {
          'id': 9,
          'domain': 'throwaway.mail',
          'reason': 'Disposable email provider',
          'creator_id': 1,
          'created_at': '2026-01-10T00:00:00.000Z',
          'updated_at': '2026-01-10T00:00:00.000Z',
        },
      ]);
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

Future<
  ({
    AccountRepository accountRepo,
    E621ApiClient apiClient,
    TaggerUploaderToolsApi toolsApi,
    _MockToolsAdapter adapter,
  })
>
_buildDeps({bool signedIn = true, String host = 'https://e621.net'}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final accountRepo = AccountRepository(prefs);
  await accountRepo.load();
  await accountRepo.saveAndActivate(
    host: host,
    username: signedIn ? 'tester' : null,
    apiKey: signedIn ? 'secret_key' : null,
  );
  final adapter = _MockToolsAdapter();
  final dio = Dio()..httpClientAdapter = adapter;
  final apiClient = E621ApiClient(
    dio: dio,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
  );
  final toolsApi = TaggerUploaderToolsApi(apiClient);
  return (
    accountRepo: accountRepo,
    apiClient: apiClient,
    toolsApi: toolsApi,
    adapter: adapter,
  );
}

void main() {
  group('TaggerUploaderToolsApi unit tests', () {
    test('parses tag corrections, post approvals, email blacklists, and creates takedowns', () async {
      final deps = await _buildDeps();
      final account = deps.accountRepo.activeAccount!;

      final correction = await deps.toolsApi.fetchTagCorrection(
        account: account,
        tagId: 88,
      );
      expect(correction.postCount, 100);
      expect(correction.realPostCount, 104);
      expect(correction.category, PostTagCategory.general);
      expect(correction.categoryCache, PostTagCategory.species);
      expect(correction.needsFix, isTrue);

      await deps.toolsApi.fixTagCorrection(account: account, tagId: 88);
      final fixReq = deps.adapter.requests.last;
      expect(fixReq.method, 'POST');
      expect(fixReq.uri.path, '/tags/88/correction.json');
      expect(fixReq.body, contains('commit=Fix'));

      final approvals = await deps.toolsApi.fetchPostApprovals(
        account: account,
        postId: 90001,
      );
      expect(approvals, hasLength(1));
      expect(approvals.first.userName, 'mod_wolf');
      expect(approvals.first.postId, 90001);

      final blacklists = await deps.toolsApi.fetchEmailBlacklists(
        account: account,
        domain: 'throwaway.mail',
      );
      expect(blacklists, hasLength(1));
      expect(blacklists.first.domain, 'throwaway.mail');
      expect(blacklists.first.reason, 'Disposable email provider');

      final created = await deps.toolsApi.createTakedown(
        account: account,
        email: 'artist@example.com',
        reason: 'Unauthorized reupload',
        source: 'https://artist.example',
        instructions: 'Please remove both posts',
        postIds: const [12345, 67890],
        reasonHidden: true,
      );
      expect(created.id, 700);
      expect(created.reasonHidden, isTrue);
      final tdReq = deps.adapter.requests.last;
      expect(tdReq.method, 'POST');
      expect(tdReq.uri.path, '/takedowns.json');
      expect(tdReq.body, contains('takedown%5Bemail%5D=artist%40example.com'));
      expect(tdReq.body, contains('takedown%5Bpost_ids%5D%5B%5D=12345'));
      expect(tdReq.body, contains('takedown%5Bpost_ids%5D%5B%5D=67890'));
      expect(tdReq.body, contains('takedown%5Breason_hidden%5D=true'));

      // Direct upload whitelist search wraps plain domain queries with *wildcards*.
      final chanRules = await deps.toolsApi.fetchUploadWhitelists(
        account: account,
        domain: '4chan',
      );
      expect(
        deps.adapter.requests.last.uri.queryParameters['search[domain]'],
        '*4chan*',
      );
      expect(chanRules.map((e) => e.id), contains(4));

      // Client-side matchesQuery matches regex-escaped domains, notes & reasons.
      final allRules = await deps.toolsApi.fetchAllUploadWhitelists(
        account: account,
      );
      expect(
        allRules.where((e) => e.matchesQuery('4chan')).map((e) => e.id),
        unorderedEquals([3, 4]),
      );
      expect(
        allRules.where((e) => e.matchesQuery('i.4cdn.org')).map((e) => e.id),
        equals([3]),
      );
    });
  });

  group('TagPreviewSheet & RelatedTagsSheet & TagTypeVersions', () {
    testWidgets(
      'TagPreviewSheet groups aliases, implications, verified tags, and amber 0-post warning',
      (tester) async {
        final deps = await _buildDeps();
        final account = deps.accountRepo.activeAccount!;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showTagPreviewSheet(
                    context: context,
                    toolsApi: deps.toolsApi,
                    account: account,
                    tags: 'canine_paws red_fox solo foxxo_typo_xyz',
                  ),
                  child: const Text('Open Preview'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Preview'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('tag_preview_zero_post_warning')),
          findsOneWidget,
        );
        expect(
          find.text('New / 0-Post Tags (Check for Typos!)'),
          findsOneWidget,
        );
        expect(find.text('foxxo_typo_xyz (0)'), findsOneWidget);
        expect(find.text('Resolved Aliases (1)'), findsOneWidget);
        expect(find.text('canine_paws'), findsOneWidget);
        expect(find.text('paws'), findsOneWidget);
        expect(find.text('Auto-Implied Tags (2)'), findsOneWidget);
        expect(find.text('fox'), findsOneWidget);
        expect(find.text('canine'), findsOneWidget);

        await tester.drag(find.byType(ListView).last, const Offset(0, -300));
        await tester.pumpAndSettle();
        expect(find.text('Verified Tags (2)'), findsOneWidget);
        expect(find.text('solo (900000)'), findsOneWidget);
      },
    );

    testWidgets(
      'RelatedTagsSheet filters by category, multi-selects tags, and returns chosen tags',
      (tester) async {
        final deps = await _buildDeps();
        final account = deps.accountRepo.activeAccount!;
        List<String>? returnedTags;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () async {
                    returnedTags = await showRelatedTagsSheet(
                      context: context,
                      toolsApi: deps.toolsApi,
                      account: account,
                      query: 'red_fox',
                    );
                  },
                  child: const Text('Open Related'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Related'));
        await tester.pumpAndSettle();

        expect(find.text('fox (95000)'), findsOneWidget);
        expect(find.text('fluffy_tail (41000)'), findsOneWidget);

        // Select two tags across categories
        await tester.tap(find.byKey(const ValueKey('related_tag_chip_fox')));
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey('related_tag_chip_fluffy_tail')),
        );
        await tester.pump();

        // Filter to Species category
        await tester.tap(find.byKey(const ValueKey('related_cat_Species')));
        await tester.pumpAndSettle();
        expect(find.text('fox (95000)'), findsOneWidget);
        expect(find.text('fluffy_tail (41000)'), findsNothing);

        // Confirm selection
        await tester.tap(find.byKey(const ValueKey('related_tags_add_button')));
        await tester.pumpAndSettle();

        expect(returnedTags, unorderedEquals(['fox', 'fluffy_tail']));
      },
    );

    testWidgets(
      'TagTypeVersionsScreen renders color-coded Old Category -> New Category history',
      (tester) async {
        final deps = await _buildDeps();

        await tester.pumpWidget(
          MaterialApp(
            home: TagTypeVersionsScreen(
              apiClient: deps.apiClient,
              accountRepository: deps.accountRepo,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Tag Type History'), findsOneWidget);
        expect(find.text('red_fox'), findsOneWidget);
        expect(find.text('General'), findsOneWidget);
        expect(find.text('Species'), findsOneWidget);
        expect(find.textContaining('tag_curator'), findsOneWidget);
        expect(find.byType(ListingBottomSearchDock), findsOneWidget);
        expect(find.text('Filter'), findsNothing);
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.byType(IconButton),
          ),
          findsNothing,
        );
      },
    );
  });

  group('DTextComposerField', () {
    testWidgets(
      'supports Write/Preview switching, formatting toolbar, maxLength counter, and server preview',
      (tester) async {
        final deps = await _buildDeps();
        final account = deps.accountRepo.activeAccount!;
        final controller = TextEditingController(text: 'Hello');

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: DTextComposerField(
                  controller: controller,
                  labelText: 'Description',
                  maxLength: 50,
                  toolsApi: deps.toolsApi,
                  account: account,
                ),
              ),
            ),
          ),
        );

        expect(find.text('5 / 50'), findsOneWidget);

        // Select "Hello" and wrap with Bold
        controller.selection = const TextSelection(
          baseOffset: 0,
          extentOffset: 5,
        );
        await tester.tap(find.byKey(const ValueKey('dtext_tool_bold')));
        await tester.pump();
        expect(controller.text, '[b]Hello[/b]');

        // Insert post # shortlink
        await tester.ensureVisible(
          find.byKey(const ValueKey('dtext_tool_post')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('dtext_tool_post')));
        await tester.pump();
        expect(controller.text, '[b]Hello[/b]post #');

        // Switch to Preview mode
        await tester.tap(find.text('Preview'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('dtext_preview_container')),
          findsOneWidget,
        );

        // Verify on server via POST /dtext_preview.json
        await tester.tap(
          find.byKey(const ValueKey('dtext_verify_server_button')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('dtext_server_preview_card')),
          findsOneWidget,
        );
        expect(find.text('Server verified'), findsOneWidget);
        expect(
          find.textContaining('Server Bold referencing post #90001'),
          findsOneWidget,
        );
        expect(find.text('post #90001'), findsOneWidget);

        controller.dispose();
      },
    );
  });

  group('MyUploadsHistoryScreen, UploadKarmaLedgerSheet & UploadWhitelists', () {
    testWidgets(
      'MyUploadsHistoryScreen filters statuses, shows error messages, opens post, and retries failed upload',
      (tester) async {
        final deps = await _buildDeps();
        int? openedPostId;
        UploadHistoryItem? retriedItem;

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              useMaterial3: true,
              platform: TargetPlatform.linux,
            ),
            home: MyUploadsHistoryScreen(
              apiClient: deps.apiClient,
              accountRepository: deps.accountRepo,
              onOpenPostId: (id) => openedPostId = id,
              onRetryUpload: (item) => retriedItem = item,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Upload #501'), findsOneWidget);
        expect(find.text('Upload #502'), findsOneWidget);
        expect(find.byType(ListingFloatingBottomActions), findsOneWidget);
        expect(find.byType(ListingPagerBar), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.byType(IconButton),
          ),
          findsNothing,
        );
        expect(
          find.text('Source URL is not on the upload whitelist.'),
          findsOneWidget,
        );

        // Open completed post
        await tester.tap(find.byKey(const ValueKey('upload_open_post_90001')));
        await tester.pump();
        expect(openedPostId, 90001);

        // Retry failed upload
        await tester.tap(find.byKey(const ValueKey('upload_retry_button_502')));
        await tester.pump();
        expect(retriedItem?.id, 502);

        // Filter to Failed only
        await tester.tap(
          find.byKey(const ValueKey('upload_status_chip_Failed')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Upload #502'), findsOneWidget);
        expect(find.text('Upload #501'), findsNothing);
      },
    );

    testWidgets(
      'showUploadKarmaLedgerSheet renders +1 / -1 / -10 events and links to posts',
      (tester) async {
        final deps = await _buildDeps();
        final account = deps.accountRepo.activeAccount!;
        int? openedPostId;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showUploadKarmaLedgerSheet(
                    context: context,
                    toolsApi: deps.toolsApi,
                    account: account,
                    userName: 'tester',
                    onOpenPostId: (id) => openedPostId = id,
                  ),
                  child: const Text('Open Karma'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Karma'));
        await tester.pumpAndSettle();

        expect(find.text('Upload Karma Ledger'), findsOneWidget);
        expect(find.text('+1'), findsOneWidget);
        expect(find.text('-1'), findsOneWidget);
        expect(find.text('-10'), findsOneWidget);
        expect(find.text('Post Approved'), findsOneWidget);
        expect(find.text('Replacement Penalty'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('karma_event_card_801')));
        await tester.pump();
        expect(openedPostId, 90001);
      },
    );

    testWidgets(
      'MyUploadsHistoryScreen falls back to GET /posts.json on 403 Access Denied without error',
      (tester) async {
        final deps = await _buildDeps();
        deps.adapter.return403ForUploads = true;
        int? openedPostId;

        await tester.pumpWidget(
          MaterialApp(
            home: MyUploadsHistoryScreen(
              apiClient: deps.apiClient,
              accountRepository: deps.accountRepo,
              onOpenPostId: (id) => openedPostId = id,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Zero Access Denied error; silently falls back to showing uploaded posts.
        expect(find.textContaining('Access Denied'), findsNothing);
        expect(
          find.byKey(const ValueKey('my_uploads_posts_fallback_banner')),
          findsNothing,
        );
        expect(find.text('Post #91001'), findsOneWidget);
        expect(find.text('Post #91002'), findsOneWidget);

        // Verify fallback request used GET /posts.json?tags=user:tester status:any.
        final postsReq = deps.adapter.requests.lastWhere(
          (r) => r.uri.path.endsWith('/posts.json'),
        );
        expect(postsReq.uri.queryParameters['tags'], 'user:tester status:any');

        // Tap a post card to open it.
        await tester.tap(find.byKey(const ValueKey('upload_open_post_91001')));
        await tester.pump();
        expect(openedPostId, 91001);

        // Filter to Pending in fallback mode -> queries status:pending directly
        // without hitting /uploads.json again.
        final uploadsCountBefore = deps.adapter.requests
            .where((r) => r.uri.path.endsWith('/uploads.json'))
            .length;
        await tester.tap(
          find.byKey(const ValueKey('upload_status_chip_Pending')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Post #91002'), findsOneWidget);
        expect(find.text('Post #91001'), findsNothing);
        final uploadsCountAfter = deps.adapter.requests
            .where((r) => r.uri.path.endsWith('/uploads.json'))
            .length;
        expect(uploadsCountAfter, uploadsCountBefore);
        final pendingReq = deps.adapter.requests.last;
        expect(pendingReq.uri.path, endsWith('/posts.json'));
        expect(
          pendingReq.uri.queryParameters['tags'],
          'user:tester status:pending',
        );
      },
    );

    testWidgets(
      'UploadWhitelistsBrowserScreen filters 4chan across regex-escaped domains, notes & reasons and opens URL checker sheet',
      (tester) async {
        final deps = await _buildDeps();

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              useMaterial3: true,
              platform: TargetPlatform.linux,
            ),
            home: UploadWhitelistsBrowserScreen(
              apiClient: deps.apiClient,
              accountRepository: deps.accountRepo,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // No separate "Search" button, clean AppBar, and bottom search dock.
        expect(find.text('Search'), findsNothing);
        expect(find.text('Live URL Whitelist Checker'), findsNothing);
        expect(find.byType(ListingBottomSearchDock), findsOneWidget);
        expect(find.byType(ListingPagerBar), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.byType(IconButton),
          ),
          findsNothing,
        );
        expect(find.text('d.furaffinity.net'), findsOneWidget);
        expect(find.text('blocked.example'), findsOneWidget);
        expect(find.text(r'i\.4cdn\.org'), findsOneWidget);

        // Typing "4chan" filters live client-side across domain, note & reason.
        await tester.enterText(
          find.byKey(const ValueKey('whitelist_domain_search_field')),
          '4chan',
        );
        await tester.pumpAndSettle();
        expect(find.text(r'i\.4cdn\.org'), findsOneWidget);
        expect(find.text(r'boards\.4chan\.org'), findsOneWidget);
        expect(find.text('d.furaffinity.net'), findsNothing);
        expect(find.text('blocked.example'), findsNothing);

        // Typing unescaped "i.4cdn.org" matches regex-escaped "i\.4cdn\.org".
        await tester.enterText(
          find.byKey(const ValueKey('whitelist_domain_search_field')),
          'i.4cdn.org',
        );
        await tester.pumpAndSettle();
        expect(find.text(r'i\.4cdn\.org'), findsOneWidget);
        expect(find.text(r'boards\.4chan\.org'), findsNothing);

        // Open Whitelist URL Checker sheet from the checker icon button.
        await tester.tap(
          find.byKey(const ValueKey('whitelist_check_url_button')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Whitelist URL Checker'), findsOneWidget);
        await tester.enterText(
          find.byKey(const ValueKey('whitelist_url_check_field')),
          'https://d.furaffinity.net/art/test.png',
        );
        await tester.tap(
          find.byKey(const ValueKey('whitelist_url_check_button')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('whitelist_url_check_result')),
          findsOneWidget,
        );
        expect(
          find.textContaining('Allowed (d.furaffinity.net)'),
          findsOneWidget,
        );
      },
    );
  });

  group('AvoidPostingsScreen, ModActionsScreen & TakedownsScreen', () {
    testWidgets(
      'AvoidPostingsScreen filters strict/conditional/inactive entries and opens Rule History sheet',
      (tester) async {
        final deps = await _buildDeps();

        await tester.pumpWidget(
          MaterialApp(
            home: AvoidPostingsScreen(
              apiClient: deps.apiClient,
              accountRepository: deps.accountRepo,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('strict_artist'), findsOneWidget);
        expect(find.text('conditional_artist'), findsOneWidget);
        expect(find.text('retired_dnp_artist'), findsOneWidget);
        expect(find.byType(ListingBottomSearchDock), findsOneWidget);
        expect(find.text('Search'), findsNothing);
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.byType(IconButton),
          ),
          findsNothing,
        );

        // Open Rule History for conditional_artist
        await tester.tap(
          find.byKey(const ValueKey('avoid_posting_history_302')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Rule History: conditional_artist'), findsOneWidget);
        expect(
          find.textContaining('Revision #910 by bd_staff_fox'),
          findsOneWidget,
        );

        // Close bottom sheet
        Navigator.of(
          tester.element(find.text('Rule History: conditional_artist')),
        ).pop();
        await tester.pumpAndSettle();

        // Filter to Conditional DNP
        await tester.tap(
          find.byKey(const ValueKey('avoid_posting_filter_Conditional DNP')),
        );
        await tester.pumpAndSettle();
        expect(find.text('conditional_artist'), findsOneWidget);
        expect(find.text('strict_artist'), findsNothing);
      },
    );

    testWidgets(
      'ModActionsScreen filters grouped moderation categories and displays event details',
      (tester) async {
        final deps = await _buildDeps();

        await tester.pumpWidget(
          MaterialApp(
            home: ModActionsScreen(
              apiClient: deps.apiClient,
              accountRepository: deps.accountRepo,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('User Ban'), findsOneWidget);
        expect(find.text('Tag Alias Create'), findsOneWidget);
        expect(find.text('Takedown Process'), findsOneWidget);
        expect(find.byType(ListingBottomSearchDock), findsOneWidget);
        expect(find.text('Filter'), findsNothing);
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.byType(IconButton),
          ),
          findsNothing,
        );

        await tester.tap(
          find.byKey(const ValueKey('mod_action_cat_Tags & Aliases')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Tag Alias Create'), findsOneWidget);
        expect(find.text('User Ban'), findsNothing);
        expect(find.text('Takedown Process'), findsNothing);
      },
    );

    testWidgets(
      'TakedownsScreen opens detail sheet and submits a new takedown via guided form',
      (tester) async {
        final deps = await _buildDeps();

        await tester.pumpWidget(
          MaterialApp(
            home: TakedownsScreen(
              apiClient: deps.apiClient,
              accountRepository: deps.accountRepo,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Takedown #612'), findsOneWidget);
        expect(find.text('Takedown #613'), findsOneWidget);
        expect(find.byType(ListingBottomSearchDock), findsOneWidget);
        expect(find.text('Lookup'), findsNothing);
        expect(find.byType(FloatingActionButton), findsNothing);
        final createBtn = find.byKey(const ValueKey('takedowns_submit_fab'));
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('listing_search_actions_pill')),
            matching: createBtn,
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: find.byType(SearchBar), matching: createBtn),
          findsNothing,
        );
        expect(find.byTooltip('New Takedown'), findsOneWidget);
        expect(
          find.descendant(
            of: createBtn,
            matching: find.byIcon(Icons.control_point_rounded),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.byType(IconButton),
          ),
          findsNothing,
        );

        // Open detail sheet for Takedown #612
        await tester.tap(find.byKey(const ValueKey('takedown_card_612')));
        await tester.pumpAndSettle();
        expect(
          find.text('Artist requested removal of Patreon exclusives.'),
          findsOneWidget,
        );
        await tester.scrollUntilVisible(
          find.text('post #90001'),
          200,
          scrollable: find.byType(Scrollable).last,
        );
        expect(find.text('post #90001'), findsOneWidget);

        // Dismiss detail sheet
        Navigator.of(tester.element(find.text('post #90001'))).pop();
        await tester.pumpAndSettle();

        // Open guided Submit Takedown form
        await tester.tap(find.byKey(const ValueKey('takedowns_submit_fab')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('takedown_email_field')),
          'creator@example.com',
        );
        await tester.enterText(
          find.byKey(const ValueKey('takedown_post_ids_field')),
          '12345 67890',
        );
        await tester.enterText(
          find.byKey(const ValueKey('takedown_reason_field')),
          'My artwork was posted without permission.',
        );
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('takedown_submit_button')),
          200,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.tap(find.byKey(const ValueKey('takedown_submit_button')));
        await tester.pumpAndSettle();

        expect(find.text('Takedown #700 submitted.'), findsOneWidget);
        expect(find.text('Takedown #700'), findsOneWidget);
      },
    );

    testWidgets(
      'Transparency screens & tag preview/related/version sheets pass 320x568 @ 2.0x across Light, Dark, and AMOLED',
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final deps = await _buildDeps();
        final themes = <(String, ThemeData)>[
          ('light', buildAppTheme(brightness: Brightness.light)),
          ('dark', buildAppTheme(brightness: Brightness.dark)),
          (
            'amoled',
            buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
          ),
        ];

        final screens = <(String, Widget Function())>[
          (
            'AvoidPostingsScreen',
            () => AvoidPostingsScreen(
              apiClient: deps.apiClient,
              accountRepository: deps.accountRepo,
            ),
          ),
          (
            'ModActionsScreen',
            () => ModActionsScreen(
              apiClient: deps.apiClient,
              accountRepository: deps.accountRepo,
            ),
          ),
          (
            'TakedownsScreen',
            () => TakedownsScreen(
              apiClient: deps.apiClient,
              accountRepository: deps.accountRepo,
            ),
          ),
          (
            'TagTypeVersionsScreen',
            () => TagTypeVersionsScreen(
              apiClient: deps.apiClient,
              accountRepository: deps.accountRepo,
            ),
          ),
        ];

        for (final (themeName, theme) in themes) {
          for (final (screenName, builder) in screens) {
            final label = '$screenName[$themeName/320x568@2.0x]';
            await tester.pumpWidget(
              MaterialApp(
                key: ValueKey(label),
                theme: theme,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: const TextScaler.linear(2.0)),
                  child: child!,
                ),
                home: builder(),
              ),
            );
            await tester.pumpAndSettle();
            expect(
              tester.takeException(),
              isNull,
              reason: 'Overflow in $label',
            );
            expect(find.byType(ElevatedButton), findsNothing, reason: label);
            final actionPill = find.byType(AppActionPill);
            if (actionPill.evaluate().isNotEmpty) {
              for (final element
                  in find
                      .descendant(
                        of: actionPill,
                        matching: find.byType(IconButton),
                      )
                      .evaluate()) {
                final btn = element.widget as IconButton;
                expect(
                  btn.visualDensity,
                  isNot(VisualDensity.compact),
                  reason: 'compact button in $label',
                );
                final box = element.renderObject! as RenderBox;
                expect(
                  box.size.width,
                  greaterThanOrEqualTo(kBottomChromeIconButtonSize),
                  reason: label,
                );
                expect(
                  box.size.height,
                  greaterThanOrEqualTo(kBottomChromeIconButtonSize),
                  reason: label,
                );
              }
            }
          }

          // Sheets: TagPreviewSheet, RelatedTagsSheet, TagTypeVersionsSheet
          final account = deps.accountRepo.activeAccount!;
          final toolsApi = TaggerUploaderToolsApi(deps.apiClient);
          for (final sheetName in const [
            'TagPreviewSheet',
            'RelatedTagsSheet',
            'TagTypeVersionsSheet',
          ]) {
            final label = '$sheetName[$themeName/320x568@2.0x]';
            await tester.pumpWidget(
              MaterialApp(
                key: ValueKey(label),
                theme: theme,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: const TextScaler.linear(2.0)),
                  child: child!,
                ),
                home: Scaffold(
                  body: Builder(
                    builder: (ctx) => Center(
                      child: FilledButton(
                        onPressed: () {
                          if (sheetName == 'TagPreviewSheet') {
                            showTagPreviewSheet(
                              context: ctx,
                              toolsApi: toolsApi,
                              account: account,
                              tags: 'paws wolf new_brand_tag',
                            );
                          } else if (sheetName == 'RelatedTagsSheet') {
                            showRelatedTagsSheet(
                              context: ctx,
                              toolsApi: toolsApi,
                              account: account,
                              query: 'wolf',
                            );
                          } else {
                            showTagTypeVersionsSheet(
                              context: ctx,
                              toolsApi: toolsApi,
                              account: account,
                              tagName: 'red_fox',
                            );
                          }
                        },
                        child: const Text('Open'),
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            await tester.tap(find.text('Open'));
            await tester.pumpAndSettle();
            expect(
              tester.takeException(),
              isNull,
              reason: 'Overflow in $label',
            );
            expect(find.byType(ElevatedButton), findsNothing, reason: label);
          }
        }
      },
    );
  });
}
