import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/user_permissions.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/ui/staff/moderator_and_admin_screens.dart';
import 'package:e305/ui/staff/staff_modqueue_screen.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/bottom_chrome.dart';
import 'package:e305/ui/widgets/expressive_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordedReq {
  _RecordedReq({required this.method, required this.uri, required this.body});

  final String method;
  final Uri uri;
  final String body;
}

class _MockWorkbenchAdapter implements HttpClientAdapter {
  final List<_RecordedReq> requests = [];

  final List<Map<String, dynamic>> modqueuePosts = [
    {
      'id': 91001,
      'file_ext': 'png',
      'width': 1200,
      'height': 900,
      'preview_url': null,
      'sample_url': null,
      'file_url': null,
      'score': {'up': 15, 'down': -1, 'total': 14},
      'fav_count': 28,
      'rating': 's',
      'uploader_id': 77,
      'uploader_name': 'artist_uploader',
      'flags': {'pending': true, 'flagged': true, 'deleted': false},
      'tags': {
        'artist': ['cool_artist'],
        'general': ['fox', 'solo'],
      },
    },
    {
      'id': 91002,
      'file_ext': 'jpg',
      'width': 1600,
      'height': 1000,
      'preview_url': null,
      'sample_url': null,
      'file_url': null,
      'score': {'up': 5, 'down': 0, 'total': 5},
      'fav_count': 9,
      'rating': 'q',
      'uploader_id': 88,
      'uploader_name': 'queue_user',
      'flags': {'pending': false, 'flagged': true, 'deleted': false},
      'tags': {
        'artist': ['other_artist'],
        'general': ['wolf'],
      },
    },
  ];

  final List<Map<String, dynamic>> pendingPosts = [
    {
      'id': 92001,
      'file_ext': 'png',
      'width': 1400,
      'height': 1000,
      'preview_url': null,
      'sample_url': null,
      'file_url': null,
      'score': {'up': 8, 'down': 0, 'total': 8},
      'fav_count': 12,
      'rating': 's',
      'uploader_id': 99,
      'uploader_name': 'pending_uploader',
      'flags': {'pending': true, 'flagged': false, 'deleted': false},
      'tags': {
        'artist': ['pending_artist'],
        'general': ['dragon'],
      },
    },
  ];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final chunks = <int>[];
    if (requestStream != null) {
      await for (final chunk in requestStream) {
        chunks.addAll(chunk);
      }
    }
    final rawBody = chunks.isNotEmpty
        ? utf8.decode(chunks, allowMalformed: true)
        : (options.data?.toString() ?? '');
    requests.add(
      _RecordedReq(
        method: options.method.toUpperCase(),
        uri: options.uri,
        body: rawBody,
      ),
    );

    ResponseBody jsonResponse(Object? payload, {int statusCode = 200}) {
      return ResponseBody.fromString(
        jsonEncode(payload),
        statusCode,
        headers: {
          Headers.contentTypeHeader: ['application/json; charset=utf-8'],
        },
      );
    }

    final path = options.uri.path;
    final method = options.method.toUpperCase();

    if (method == 'GET' && path == '/posts.json') {
      final tags = options.uri.queryParameters['tags'] ?? '';
      if (tags.contains('status:pending')) {
        if (tags.contains('fox')) {
          return jsonResponse({'posts': const <Object>[]});
        }
        return jsonResponse({'posts': pendingPosts});
      }
      return jsonResponse({'posts': modqueuePosts});
    }

    if (method == 'POST' && path == '/staff/post/approval.json') {
      return jsonResponse({}, statusCode: 201);
    }

    if (method == 'POST' && path == '/staff/post/disapprovals.json') {
      return jsonResponse({'id': 1}, statusCode: 201);
    }

    if (method == 'GET' && path == '/post_replacements.json') {
      return jsonResponse([
        {
          'id': 3001,
          'post_id': 91001,
          'creator_id': 42,
          'creator_name': 'replacer_fox',
          'file_ext': 'png',
          'file_size': 524288,
          'image_width': 2000,
          'image_height': 1500,
          'status': 'pending',
          'reason': 'Higher resolution source',
        },
      ]);
    }

    if (method == 'GET' && path == '/appeals.json') {
      return jsonResponse([
        {
          'id': 4001,
          'creator_id': 44,
          'creator_name': 'appealer_cat',
          'disp_id': '91002',
          'qtype': 'flag',
          'status': 'pending',
          'reason': 'Artist gave permission to upload.',
        },
      ]);
    }

    if (method == 'GET' && path == '/tickets.json') {
      return jsonResponse([
        {
          'id': 101,
          'creator_id': 7,
          'creator_name': 'reporter_fox',
          'accused_id': 42,
          'claimant_id': null,
          'qtype': 'comment',
          'disp_id': 8801,
          'status': 'pending',
          'reason': 'Abusive spam comment.',
          'response': '',
        },
      ]);
    }

    if (method == 'GET' && path == '/post_votes.json') {
      return jsonResponse([
        {
          'id': 301,
          'post_id': 55501,
          'user_id': 42,
          'user_name': 'sockpuppet_a',
          'score': -1,
          'is_locked': false,
        },
      ]);
    }

    if (method == 'GET' && path == '/comment_votes.json') {
      return jsonResponse([
        {
          'id': 401,
          'comment_id': 66601,
          'user_id': 43,
          'user_name': 'comment_voter',
          'score': 1,
          'is_locked': false,
        },
      ]);
    }

    if (method == 'GET' && path == '/staff/user_alts.json') {
      return jsonResponse([
        {
          'user_id': 9001,
          'score': 0.91,
          'shared_exact': 2,
          'shared_subnet': 3,
          'total_ips': 3,
          'ratio': 1.0,
          'user': {
            'id': 9001,
            'name': 'alt_account_fox',
            'level_string': 'Member',
          },
        },
      ]);
    }

    if (method == 'GET' && path == '/staff_notes.json') {
      return jsonResponse([]);
    }

    if (method == 'POST' && path == '/staff/post/reowner') {
      return jsonResponse({}, statusCode: 204);
    }

    if (method == 'POST' && path == '/staff/post/stuck_dnp') {
      return jsonResponse({}, statusCode: 204);
    }

    if (method == 'GET' && path == '/ip_bans.json') {
      return jsonResponse([
        {
          'id': 701,
          'creator_id': 1,
          'creator_name': 'admin_fox',
          'ip_addr': '198.51.100.42/32',
          'reason': 'Scraper abuse',
        },
      ]);
    }

    return jsonResponse([]);
  }

  @override
  void close({bool force = false}) {}
}

Future<
  ({
    AccountRepository accountRepo,
    E621ApiClient apiClient,
    _MockWorkbenchAdapter adapter,
  })
>
_buildDeps() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final accountRepo = AccountRepository(prefs);
  await accountRepo.load();
  await accountRepo.saveAndActivate(
    host: 'https://e621.net',
    username: 'admin_fox',
    apiKey: 'secret_key',
  );
  final adapter = _MockWorkbenchAdapter();
  final dio = Dio()..httpClientAdapter = adapter;
  final apiClient = E621ApiClient(
    dio: dio,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
  );
  return (accountRepo: accountRepo, apiClient: apiClient, adapter: adapter);
}

const _kAdminPerms = UserPermissions(
  userId: 1,
  username: 'admin_fox',
  level: 80,
  levelString: 'Admin',
  canApprovePosts: true,
  isBdStaff: true,
  isBdAuditor: true,
);

void main() {
  group('StaffWorkbenchHubScreen two-pane master-detail (1280x800)', () {
    testWidgets(
      'auto-selects Pending Posts & Modqueue in right pane and switches tools without popping workbench',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final deps = await _buildDeps();
        var rootPopped = false;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.light),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () async {
                      await Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => StaffWorkbenchHubScreen(
                            accountRepository: deps.accountRepo,
                            apiClient: deps.apiClient,
                            permissions: _kAdminPerms,
                          ),
                        ),
                      );
                      rootPopped = true;
                    },
                    child: const Text('Launch Workbench'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Launch Workbench'));
        await tester.pumpAndSettle();

        // Two-pane layout is active with left rail + live Modqueue right pane.
        expect(
          find.byKey(const ValueKey('staff_workbench_two_pane')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('staff_workbench_left_rail')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('staff_workbench_detail_pane_modqueue')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('staff_modqueue_screen')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('staff_modqueue_embedded_header')),
          findsOneWidget,
        );

        // Embedded right pane must NOT render a redundant BackButton.
        expect(
          find.descendant(
            of: find.byKey(
              const ValueKey('staff_workbench_detail_pane_modqueue'),
            ),
            matching: find.byType(BackButton),
          ),
          findsNothing,
        );

        // Rail tile meets >= 52dp row height.
        final pendingRailSize = tester.getSize(
          find.byKey(const ValueKey('staff_hub_tile_pending')),
        );
        expect(pendingRailSize.height, greaterThanOrEqualTo(52.0));

        // Modqueue posts rendered live inside right pane with compact `#id` labels.
        expect(find.text('#91001'), findsOneWidget);
        expect(find.text('#91002'), findsOneWidget);
        expect(find.text('Post #91001'), findsNothing);
        expect(find.text('Post #91002'), findsNothing);

        // Switch to Pending Posts tab inside embedded Modqueue screen.
        await tester.tap(
          find.byKey(const ValueKey('staff_modqueue_tab_pending')),
        );
        await tester.pumpAndSettle();
        expect(find.text('#92001'), findsOneWidget);
        expect(find.text('Post #92001'), findsNothing);
        expect(
          deps.adapter.requests.any(
            (r) =>
                r.uri.path == '/posts.json' &&
                (r.uri.queryParameters['tags'] ?? '').contains(
                  'status:pending',
                ),
          ),
          isTrue,
        );

        // Switch to Post Replacements in right pane.
        await tester.tap(
          find.byKey(const ValueKey('staff_hub_tile_replacements')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('post_replacements_queue_screen')),
          findsOneWidget,
        );
        expect(find.text('Replacement #3001'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('post_replacements_queue_screen')),
            matching: find.byType(BackButton),
          ),
          findsNothing,
        );

        // Switch to Post Appeals in right pane.
        await tester.tap(find.byKey(const ValueKey('staff_hub_tile_appeals')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('appeals_moderation_screen')),
          findsOneWidget,
        );
        expect(find.text('Appeal #4001'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('appeals_moderation_screen')),
            matching: find.byType(BackButton),
          ),
          findsNothing,
        );

        // Switch to Bulk Reowner & Stuck DNP inline pane.
        await tester.tap(
          find.byKey(const ValueKey('staff_hub_tile_bulk_reowner')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('staff_maintenance_tools_screen')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('staff_bulk_reowner_card')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('staff_stuck_dnp_card')),
          findsOneWidget,
        );

        // Switch to Ticket Moderation in right pane.
        final railScrollable = find.descendant(
          of: find.byKey(const ValueKey('staff_workbench_left_rail')),
          matching: find.byType(Scrollable),
        );
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('staff_hub_tile_tickets')),
          150,
          scrollable: railScrollable.first,
        );
        await tester.tap(find.byKey(const ValueKey('staff_hub_tile_tickets')));
        await tester.pumpAndSettle();
        expect(find.text('Abusive spam comment.'), findsOneWidget);

        // Switch to Vote Audit & Locks in right pane.
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('staff_hub_tile_vote_audit')),
          150,
          scrollable: railScrollable.first,
        );
        await tester.tap(
          find.byKey(const ValueKey('staff_hub_tile_vote_audit')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('vote_audit_segmented_bar')),
          findsOneWidget,
        );
        expect(find.byType(TabBar), findsNothing);
        expect(find.text('Post Votes'), findsOneWidget);
        expect(find.text('Post #55501'), findsOneWidget);

        // Switch to User Staff Lookup inline pane & inspect a user.
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('staff_hub_tile_user_tools')),
          150,
          scrollable: railScrollable.first,
        );
        await tester.tap(
          find.byKey(const ValueKey('staff_hub_tile_user_tools')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('staff_user_lookup_screen')),
          findsOneWidget,
        );
        await tester.enterText(
          find.byKey(const ValueKey('user_lookup_id_field')),
          '42',
        );
        await tester.tap(
          find.byKey(const ValueKey('user_lookup_submit_button')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('user_staff_tools_inline_42')),
          findsOneWidget,
        );
        expect(find.text('alt_account_fox (#9001)'), findsOneWidget);

        // Switch to Admin Governance Console in right pane.
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('staff_hub_tile_admin_governance')),
          200,
          scrollable: railScrollable.first,
        );
        await tester.tap(
          find.byKey(const ValueKey('staff_hub_tile_admin_governance')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('admin_governance_segmented_bar')),
          findsOneWidget,
        );
        expect(find.byType(TabBar), findsNothing);
        expect(find.byKey(const ValueKey('admin_tab_ip_bans')), findsOneWidget);
        expect(find.text('198.51.100.42/32'), findsOneWidget);

        // Staff Workbench was NEVER popped throughout all tool switches.
        expect(rootPopped, isFalse);
        expect(
          find.byKey(const ValueKey('staff_workbench_two_pane')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Narrow phone Staff Workbench & dedicated StaffModqueueScreen', () {
    testWidgets(
      '412x915 pushes StaffModqueueScreen inside Staff Workbench, switches tabs, filters, approves, and returns via Back',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final deps = await _buildDeps();
        int? openedPostId;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.light),
            home: StaffWorkbenchHubScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.apiClient,
              permissions: _kAdminPerms,
              onOpenPostId: (id) => openedPostId = id,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Narrow screen renders single-column hub list, not two-pane.
        expect(find.byKey(const ValueKey('staff_hub_list')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('staff_workbench_two_pane')),
          findsNothing,
        );

        // Tap Pending Posts & Modqueue -> pushes StaffModqueueScreen.
        await tester.tap(find.byKey(const ValueKey('staff_hub_tile_pending')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('staff_modqueue_screen')),
          findsOneWidget,
        );
        expect(find.text('#91001'), findsOneWidget);
        expect(find.text('Post #91001'), findsNothing);

        // Tap post media -> opens post via onOpenPostId fallback.
        await tester.tap(
          find.byKey(const ValueKey('staff_modqueue_post_media_91001')),
        );
        await tester.pumpAndSettle();
        expect(openedPostId, 91001);

        // Approve #91001 -> calls POST /staff/post/approval.json and removes it.
        await tester.ensureVisible(
          find.byKey(const ValueKey('modqueue_approve_91001')),
        );
        await tester.tap(find.byKey(const ValueKey('modqueue_approve_91001')));
        await tester.pumpAndSettle();
        expect(
          deps.adapter.requests.any(
            (r) =>
                r.method == 'POST' && r.uri.path == '/staff/post/approval.json',
          ),
          isTrue,
        );
        expect(find.text('#91001'), findsNothing);

        // Disapprove #91002 via dialog -> calls POST /staff/post/disapprovals.json.
        await tester.ensureVisible(
          find.byKey(const ValueKey('modqueue_disapprove_91002')),
        );
        await tester.tap(
          find.byKey(const ValueKey('modqueue_disapprove_91002')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('modqueue_disapprove_dialog')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('modqueue_disapprove_confirm_button')),
        );
        await tester.pumpAndSettle();
        expect(
          deps.adapter.requests.any(
            (r) =>
                r.method == 'POST' &&
                r.uri.path == '/staff/post/disapprovals.json',
          ),
          isTrue,
        );

        // Switch to Pending Posts tab and verify query + hint.
        await tester.tap(
          find.byKey(const ValueKey('staff_modqueue_tab_pending')),
        );
        await tester.pumpAndSettle();
        expect(find.text('#92001'), findsOneWidget);
        expect(find.text('Post #92001'), findsNothing);

        // Filter pending posts via bottom search bar.
        await tester.enterText(
          find.byKey(const ValueKey('staff_modqueue_search_field')),
          'fox',
        );
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        expect(
          deps.adapter.requests.any(
            (r) =>
                r.uri.path == '/posts.json' &&
                r.uri.queryParameters['tags'] == 'status:pending fox',
          ),
          isTrue,
        );

        // Press Back -> returns straight to StaffWorkbenchHubScreen!
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('staff_hub_list')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('staff_modqueue_screen')),
          findsNothing,
        );

        // Post Replacements & Post Appeals also push inside Staff Workbench.
        await tester.tap(
          find.byKey(const ValueKey('staff_hub_tile_replacements')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('post_replacements_queue_screen')),
          findsOneWidget,
        );
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('staff_hub_list')), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('staff_hub_tile_appeals')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('appeals_moderation_screen')),
          findsOneWidget,
        );
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('staff_hub_list')), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'StaffModqueueScreen guards Approve/Disapprove/Flag for non-staff accounts without firing POST requests',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final deps = await _buildDeps();

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.light),
            home: StaffModqueueScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.apiClient,
              permissions: const UserPermissions(
                userId: 10,
                username: 'regular_member',
                level: 20,
                levelString: 'Member',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('staff_modqueue_preview_banner')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('modqueue_approve_91001')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('modqueue_disapprove_91001')),
          findsNothing,
        );
        expect(find.byKey(const ValueKey('modqueue_flag_91001')), findsNothing);

        // Zero write POST requests fired for non-staff accounts.
        expect(deps.adapter.requests.where((r) => r.method == 'POST'), isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Justified Modqueue cards & centered Staff pill bars', () {
    testWidgets(
      'StaffModqueueScreen uses justified aspect-ratio rows, icon-only Approve/Disapprove/Flag, #id without Post prefix, and artist chip without Artist: prefix',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final deps = await _buildDeps();
        // Mix portrait (800x1200 => 0.667) and wide landscape (1600x800 => 2.0)
        // posts so justified layout clearly differentiates their tile widths
        // while keeping equal image row height.
        deps.adapter.modqueuePosts
          ..clear()
          ..addAll([
            {
              'id': 91011,
              'file_ext': 'png',
              'width': 800,
              'height': 1200,
              'preview_url': null,
              'sample_url': null,
              'file_url': null,
              'score': {'up': 15, 'down': -1, 'total': 14},
              'fav_count': 28,
              'rating': 's',
              'uploader_id': 77,
              'uploader_name': 'artist_uploader',
              'flags': {'pending': true, 'flagged': false, 'deleted': false},
              'tags': {
                'artist': ['cool_artist'],
                'general': ['fox'],
              },
            },
            {
              'id': 91012,
              'file_ext': 'jpg',
              'width': 1600,
              'height': 800,
              'preview_url': null,
              'sample_url': null,
              'file_url': null,
              'score': {'up': 5, 'down': 0, 'total': 5},
              'fav_count': 9,
              'rating': 'q',
              'uploader_id': 88,
              'uploader_name': 'queue_user',
              'flags': {'pending': false, 'flagged': true, 'deleted': false},
              'tags': {
                'artist': ['wide_artist'],
                'general': ['wolf'],
              },
            },
          ]);

        String? searchedTag;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.light),
            home: StaffModqueueScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.apiClient,
              permissions: _kAdminPerms,
              onOpenTagSearch: (q) => searchedTag = q,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Justified row places both posts in row 0 with equal image height and
        // proportional widths matching their natural aspect ratios (2.0 > 0.667).
        expect(
          find.byKey(const ValueKey('staff_modqueue_justified_row_0')),
          findsOneWidget,
        );
        final portraitMedia = tester.getSize(
          find.byKey(const ValueKey('staff_modqueue_post_media_91011')),
        );
        final landscapeMedia = tester.getSize(
          find.byKey(const ValueKey('staff_modqueue_post_media_91012')),
        );
        expect(portraitMedia.height, closeTo(landscapeMedia.height, 0.5));
        expect(landscapeMedia.width, greaterThan(portraitMedia.width * 2.0));
        expect(
          portraitMedia.width / portraitMedia.height,
          closeTo(800 / 1200, 0.05),
        );
        expect(
          landscapeMedia.width / landscapeMedia.height,
          closeTo(1600 / 800, 0.05),
        );

        // Compact `#id` without `Post ` prefix.
        expect(find.text('#91011'), findsOneWidget);
        expect(find.text('#91012'), findsOneWidget);
        expect(find.textContaining('Post #'), findsNothing);

        // Artist chip shown without any `Artist:` prefix and routes to search.
        expect(find.text('cool_artist'), findsOneWidget);
        expect(find.text('wide_artist'), findsOneWidget);
        expect(find.textContaining('Artist:'), findsNothing);
        await tester.tap(find.byKey(const ValueKey('modqueue_artist_91011')));
        await tester.pumpAndSettle();
        expect(searchedTag, 'cool_artist');

        // Icon-only Approve / Disapprove / Flag buttons with tooltips & 44x44 targets
        // and NO visible text labels inside the cards.
        for (final postId in [91011, 91012]) {
          final cardFinder = find.byKey(
            ValueKey('staff_modqueue_post_card_$postId'),
          );
          expect(
            find.descendant(of: cardFinder, matching: find.text('Approve')),
            findsNothing,
          );
          expect(
            find.descendant(of: cardFinder, matching: find.text('Disapprove')),
            findsNothing,
          );
          expect(
            find.descendant(of: cardFinder, matching: find.text('Flag')),
            findsNothing,
          );

          final approveFinder = find.byKey(
            ValueKey('modqueue_approve_$postId'),
          );
          final disapproveFinder = find.byKey(
            ValueKey('modqueue_disapprove_$postId'),
          );
          final flagFinder = find.byKey(ValueKey('modqueue_flag_$postId'));

          expect(tester.widget<IconButton>(approveFinder).tooltip, 'Approve');
          expect(
            tester.widget<IconButton>(disapproveFinder).tooltip,
            'Disapprove',
          );
          expect(tester.widget<IconButton>(flagFinder).tooltip, 'Flag');
          for (final btnFinder in [
            approveFinder,
            disapproveFinder,
            flagFinder,
          ]) {
            final btnSize = tester.getSize(btnFinder);
            expect(btnSize.width, greaterThanOrEqualTo(44));
            expect(btnSize.height, greaterThanOrEqualTo(44));
          }
        }

        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'VoteAuditModerationScreen and AdminGovernanceScreen use centered AppSegmentedPillBar and switch tabs cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(800, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final deps = await _buildDeps();

        // 1. VoteAuditModerationScreen
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.light),
            home: VoteAuditModerationScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.apiClient,
              permissions: _kAdminPerms,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(TabBar), findsNothing);
        expect(
          find.byKey(const ValueKey('vote_audit_segmented_bar')),
          findsOneWidget,
        );
        expect(find.byType(AppSegmentedPillBar<int>), findsOneWidget);
        expect(find.text('Post #55501'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('vote_audit_tab_comments')));
        await tester.pumpAndSettle();
        expect(find.text('Comment #66601'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('vote_audit_tab_posts')));
        await tester.pumpAndSettle();
        expect(find.text('Post #55501'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // 2. AdminGovernanceScreen
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.light),
            home: AdminGovernanceScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.apiClient,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(TabBar), findsNothing);
        expect(
          find.byKey(const ValueKey('admin_governance_segmented_bar')),
          findsOneWidget,
        );
        expect(find.byType(AppSegmentedPillBar<int>), findsOneWidget);
        expect(find.text('198.51.100.42/32'), findsOneWidget);

        for (final tabKey in const [
          'admin_tab_email_blacklists',
          'admin_tab_search_trends',
          'admin_tab_exception_logs',
          'admin_tab_ip_alts',
          'admin_tab_news_updates',
          'admin_tab_ip_bans',
        ]) {
          final finder = find.byKey(ValueKey(tabKey));
          await tester.ensureVisible(finder);
          await tester.tap(finder);
          await tester.pumpAndSettle();
        }
        expect(find.text('198.51.100.42/32'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Multi-condition design matrix (themes x viewports x text scales)', () {
    testWidgets(
      'StaffWorkbenchHubScreen, StaffModqueueScreen, VoteAuditModerationScreen, and AdminGovernanceScreen render with zero overflow across Light/Dark/AMOLED at 320x568 @ 2.0x, 412x915, and 1280x800 @ 1.3x',
      (tester) async {
        addTearDown(tester.view.reset);
        final deps = await _buildDeps();

        final themes = <(String, ThemeData)>[
          ('Light', buildAppTheme(brightness: Brightness.light)),
          ('Dark', buildAppTheme(brightness: Brightness.dark)),
          (
            'AMOLED',
            buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
          ),
        ];

        final viewports = <(String, Size, double)>[
          ('320x568@2.0x', const Size(320, 568), 2.0),
          ('412x915@1.0x', const Size(412, 915), 1.0),
          ('1280x800@1.3x', const Size(1280, 800), 1.3),
        ];

        for (final (vpName, size, textScale) in viewports) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;

          for (final (themeName, theme) in themes) {
            for (final (screenName, widget) in <(String, Widget)>[
              (
                'StaffWorkbenchHubScreen',
                StaffWorkbenchHubScreen(
                  accountRepository: deps.accountRepo,
                  apiClient: deps.apiClient,
                  permissions: _kAdminPerms,
                ),
              ),
              (
                'StaffModqueueScreen',
                StaffModqueueScreen(
                  accountRepository: deps.accountRepo,
                  apiClient: deps.apiClient,
                  permissions: _kAdminPerms,
                ),
              ),
              (
                'VoteAuditModerationScreen',
                VoteAuditModerationScreen(
                  accountRepository: deps.accountRepo,
                  apiClient: deps.apiClient,
                  permissions: _kAdminPerms,
                ),
              ),
              (
                'AdminGovernanceScreen',
                AdminGovernanceScreen(
                  accountRepository: deps.accountRepo,
                  apiClient: deps.apiClient,
                ),
              ),
            ]) {
              await tester.pumpWidget(
                MaterialApp(
                  key: ValueKey('matrix_${vpName}_${themeName}_$screenName'),
                  theme: theme,
                  home: MediaQuery(
                    data: MediaQueryData(
                      size: size,
                      textScaler: TextScaler.linear(textScale),
                    ),
                    child: widget,
                  ),
                ),
              );
              await tester.pumpAndSettle();

              expect(
                tester.takeException(),
                isNull,
                reason: '$screenName failed under $themeName @ $vpName',
              );

              for (final barElement
                  in find.byType(AppBottomSearchBar).evaluate()) {
                final barFinder = find.byWidget(barElement.widget);
                for (final btnElement
                    in find
                        .descendant(
                          of: barFinder,
                          matching: find.byType(IconButton),
                        )
                        .evaluate()) {
                  expect(
                    tester.getSize(find.byWidget(btnElement.widget)),
                    const Size.square(kBottomChromeSearchBarIconSize),
                    reason:
                        '$screenName ($themeName @ $vpName) search bar button != 40x40',
                  );
                }
              }
            }
          }
        }
      },
    );
  });
}
