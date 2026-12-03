import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/user_permissions.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/ui/listings/listing_scaffold_widgets.dart';
import 'package:e305/ui/staff/moderator_and_admin_screens.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/bottom_chrome.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordedRequest {
  _RecordedRequest({
    required this.method,
    required this.uri,
    required this.body,
  });

  final String method;
  final Uri uri;
  final String body;
}

class _MockStaffHttpAdapter implements HttpClientAdapter {
  final List<_RecordedRequest> requests = [];
  bool failSearchTrendBlacklists = false;
  bool failAltList = false;

  final List<Map<String, dynamic>> disapprovals = [
    {
      'id': 771,
      'user_id': 20,
      'creator_name': 'janitor_alex',
      'post_id': 55501,
      'reason': 'borderline_quality',
      'message': 'Heavy JPEG compression.',
      'created_at': '2026-11-21T11:00:00.000Z',
    },
  ];

  final List<Map<String, dynamic>> tickets = [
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
      'created_at': '2026-11-20T10:00:00.000Z',
    },
    {
      'id': 102,
      'creator_id': 8,
      'creator_name': 'user_two',
      'accused_id': 43,
      'claimant_id': 500,
      'qtype': 'post',
      'disp_id': 9902,
      'status': 'approved',
      'reason': 'Wrong rating.',
      'response': 'Fixed rating to explicit.',
      'created_at': '2026-11-19T08:00:00.000Z',
    },
  ];

  final List<Map<String, dynamic>> editHistories = [
    {
      'id': 202,
      'body': 'Cleaned text\nSecond line',
      'subject': null,
      'versionable_type': 'Comment',
      'versionable_id': 77,
      'version': 2,
      'user_id': 42,
      'user_name': 'spammer_one',
      'ip_addr': '203.0.113.10',
      'created_at': '2026-11-21T12:00:00.000Z',
    },
    {
      'id': 201,
      'body': 'Old spam line\nSecond line',
      'subject': null,
      'versionable_type': 'Comment',
      'versionable_id': 77,
      'version': 1,
      'user_id': 42,
      'user_name': 'spammer_one',
      'ip_addr': '203.0.113.10',
      'created_at': '2026-11-21T11:55:00.000Z',
    },
  ];

  final List<Map<String, dynamic>> postVotes = [
    {
      'id': 301,
      'post_id': 55501,
      'user_id': 42,
      'user_name': 'sockpuppet_a',
      'score': -1,
      'is_locked': false,
      'created_at': '2026-11-21T09:00:00.000Z',
    },
  ];

  final List<Map<String, dynamic>> userAlts = [
    {
      'user_id': 9001,
      'score': 0.94,
      'handoff': true,
      'shared_exact': 3,
      'shared_subnet': 4,
      'total_ips': 4,
      'ratio': 1.0,
      'concurrent': true,
      'user': {'id': 9001, 'name': 'sockpuppet_alt', 'level_string': 'Member'},
    },
  ];

  final List<Map<String, dynamic>> staffNotes = [
    {
      'id': 401,
      'user_id': 42,
      'user_name': 'spammer_one',
      'creator_id': 1,
      'creator_name': 'mod_wolf',
      'body': 'Repeatedly vandalized tags.',
      'is_deleted': false,
      'created_at': '2026-11-20T12:00:00.000Z',
    },
    {
      'id': 402,
      'user_id': 42,
      'user_name': 'spammer_one',
      'creator_id': 1,
      'creator_name': 'mod_wolf',
      'body': 'Archived warning note.',
      'is_deleted': true,
      'created_at': '2026-11-18T12:00:00.000Z',
    },
  ];

  final List<Map<String, dynamic>> staffWikis = [
    {
      'id': 501,
      'creator_id': 1,
      'updater_id': 1,
      'claimant_id': null,
      'title': 'Spam Triage Handbook',
      'body': 'Follow [b]escalation steps[/b] before banning.',
      'created_at': '2026-11-10T10:00:00.000Z',
      'updated_at': '2026-11-15T10:00:00.000Z',
    },
  ];

  final List<Map<String, dynamic>> staffWikiVersions = [
    {
      'id': 601,
      'staff_wiki_id': 501,
      'updater_id': 1,
      'title': 'Spam Triage Handbook (v1)',
      'body': 'Initial handbook draft.',
      'created_at': '2026-11-10T10:00:00.000Z',
    },
  ];

  final List<Map<String, dynamic>> ipBans = [
    {
      'id': 701,
      'creator_id': 1,
      'creator_name': 'admin_fox',
      'ip_addr': '198.51.100.42/32',
      'reason': 'Automated scraper abuse',
      'created_at': '2026-11-19T14:00:00.000Z',
    },
  ];

  final List<Map<String, dynamic>> searchTrendHourlies = [
    {
      'tag': 'dragon',
      'count': 420,
      'hour': '2026-11-22T06:00:00.000Z',
      'processed': true,
    },
  ];

  final List<Map<String, dynamic>> searchTrendBlacklists = [
    {'id': 801, 'tag': 'spam_tag', 'reason': 'Brigaded trend', 'creator_id': 1},
  ];

  final List<Map<String, dynamic>> exceptionLogs = [
    {
      'id': 901,
      'class_name': 'ActiveRecord::RecordNotFound',
      'version': 'abc123',
      'message': 'Could not find Post with id=99999999',
      'trace': 'app/controllers/posts_controller.rb:42:in `show`',
      'code': 'uuid-err-404',
      'user_id': 42,
      'created_at': '2026-11-22T05:00:00.000Z',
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
      _RecordedRequest(
        method: options.method.toUpperCase(),
        uri: options.uri,
        body: rawBody,
      ),
    );

    final path = options.uri.path;
    final method = options.method.toUpperCase();

    ResponseBody jsonResponse(Object? payload, {int statusCode = 200}) {
      return ResponseBody.fromString(
        jsonEncode(payload),
        statusCode,
        headers: {
          Headers.contentTypeHeader: ['application/json; charset=utf-8'],
        },
      );
    }

    // Post disapprovals
    if (method == 'GET' && path == '/staff/post/disapprovals.json') {
      return jsonResponse(disapprovals);
    }

    // Tickets
    if (method == 'GET' && path == '/tickets.json') {
      return jsonResponse(tickets);
    }
    if (method == 'POST' && path == '/tickets/101/claim.json') {
      tickets[0] = {...tickets[0], 'claimant_id': 500};
      return jsonResponse(tickets[0]);
    }
    if (method == 'POST' && path == '/tickets/101/unclaim.json') {
      tickets[0] = {...tickets[0], 'claimant_id': null};
      return jsonResponse(tickets[0]);
    }
    if (method == 'PATCH' && path == '/tickets/101.json') {
      tickets[0] = {
        ...tickets[0],
        'status': 'approved',
        'response': 'Handled and warned.',
      };
      return jsonResponse({}, statusCode: 204);
    }

    // Edit histories
    if (method == 'GET' && path == '/edit_histories.json') {
      final typeFilter =
          options.uri.queryParameters['search[versionable_type]'];
      if (typeFilter == 'Blip') {
        return jsonResponse([
          {
            'id': 250,
            'body': 'Edited blip text',
            'versionable_type': 'Blip',
            'versionable_id': 99,
            'version': 1,
            'user_id': 42,
            'user_name': 'spammer_one',
          },
        ]);
      }
      return jsonResponse(editHistories);
    }

    // Post & Comment Votes
    if (method == 'GET' && path == '/post_votes.json') {
      return jsonResponse(postVotes);
    }
    if (method == 'GET' && path == '/comment_votes.json') {
      return jsonResponse([]);
    }
    if (method == 'POST' &&
        (path == '/post_votes/lock.json' ||
            path == '/post_votes/delete.json')) {
      return jsonResponse({}, statusCode: 204);
    }

    // User Staff Tools: Alts, Cleanup, Feedback, Upload/Karma Controls
    if (method == 'GET' && path == '/staff/user_alts.json') {
      return jsonResponse(userAlts);
    }
    if (method == 'POST' && path.startsWith('/staff/user_cleanups/')) {
      return jsonResponse({}, statusCode: 204);
    }
    if (method == 'POST' && path == '/user_feedbacks.json') {
      return jsonResponse({
        'id': 123,
        'user_id': 42,
        'creator_id': 500,
        'category': 'negative',
        'body': 'Spamming comments.',
      }, statusCode: 201);
    }
    if (method == 'POST' && path.endsWith('/disable_uploads')) {
      return jsonResponse({}, statusCode: 204);
    }

    // Staff Notes
    if (method == 'GET' && path == '/staff_notes.json') {
      return jsonResponse(staffNotes);
    }
    if (method == 'POST' && path == '/staff_notes.json') {
      final created = {
        'id': 403,
        'user_id': 42,
        'creator_id': 500,
        'creator_name': 'mod_wolf',
        'body': 'Follow-up monitoring note.',
        'is_deleted': false,
      };
      staffNotes.insert(0, created);
      return jsonResponse(created, statusCode: 201);
    }
    if (method == 'PUT' && path == '/staff_notes/401/delete.json') {
      staffNotes[0] = {...staffNotes[0], 'is_deleted': true};
      return jsonResponse(staffNotes[0]);
    }
    if (method == 'PUT' && path == '/staff_notes/402/undelete.json') {
      final idx = staffNotes.indexWhere((n) => n['id'] == 402);
      if (idx >= 0) staffNotes[idx] = {...staffNotes[idx], 'is_deleted': false};
      return jsonResponse(staffNotes[idx]);
    }

    // Staff Wikis
    if (method == 'GET' && path == '/staff/wikis.json') {
      return jsonResponse(staffWikis);
    }
    if (method == 'POST' && path == '/staff/wikis.json') {
      final created = {
        'id': 502,
        'creator_id': 500,
        'updater_id': 500,
        'title': 'New Policy',
        'body': 'Policy text.',
      };
      staffWikis.add(created);
      return jsonResponse(created, statusCode: 201);
    }
    if (method == 'POST' && path == '/staff/wikis/501/claim.json') {
      staffWikis[0] = {...staffWikis[0], 'claimant_id': 500};
      return jsonResponse(staffWikis[0]);
    }
    if (method == 'POST' &&
        (path == '/staff/wikis/501/references' ||
            path == '/staff/wikis/501/references/bulk_create')) {
      return jsonResponse({}, statusCode: 204);
    }
    if (method == 'GET' && path == '/staff/wiki_versions.json') {
      return jsonResponse(staffWikiVersions);
    }
    if (method == 'PUT' && path == '/staff/wikis/501/revert.json') {
      return jsonResponse({}, statusCode: 204);
    }

    // Admin Governance: IP Bans, Email Blacklists, Trends, Exceptions, News
    if (method == 'GET' && path == '/ip_bans.json') {
      return jsonResponse(ipBans);
    }
    if (method == 'POST' && path == '/ip_bans.json') {
      final created = {
        'id': 702,
        'creator_id': 1,
        'creator_name': 'admin_fox',
        'ip_addr': '203.0.113.99/32',
        'reason': 'Ban evasion',
      };
      ipBans.insert(0, created);
      return jsonResponse(created, statusCode: 201);
    }
    if (method == 'DELETE' && path == '/ip_bans/701.json') {
      ipBans.removeWhere((e) => e['id'] == 701);
      return jsonResponse({}, statusCode: 204);
    }
    if (method == 'GET' && path == '/email_blacklists.json') {
      return jsonResponse([]);
    }
    if (method == 'GET' && path == '/search_trend_hourlies.json') {
      return jsonResponse(searchTrendHourlies);
    }
    if (method == 'GET' && path == '/search_trend_blacklists.json') {
      if (failSearchTrendBlacklists) {
        return jsonResponse({'message': 'Access Denied'}, statusCode: 403);
      }
      return jsonResponse(searchTrendBlacklists);
    }
    if (method == 'POST' && path == '/search_trends/clear_cache.json') {
      return jsonResponse({'message': 'Trends cache flushed successfully.'});
    }
    if (method == 'GET' && path == '/staff/exceptions.json') {
      return jsonResponse(exceptionLogs);
    }
    if (method == 'GET' && path == '/staff/users/alt_list.json') {
      if (failAltList) {
        return jsonResponse({'message': 'Access Denied'}, statusCode: 403);
      }
      return jsonResponse([
        [42, 9001],
      ]);
    }
    if (method == 'GET' && path == '/news_updates.json') {
      return jsonResponse([]);
    }
    if (method == 'GET' && path == '/takedowns.json') {
      return jsonResponse([
        {
          'id': 88001,
          'status': 'pending',
          'reason': 'Artist requested removal for copyrighted material',
          'post_count': 4,
          'post_ids': [1001, 1002, 1003, 1004],
          'del_post_ids': <int>[],
          'vericode': 'abc123',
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
    _MockStaffHttpAdapter adapter,
  })
>
_buildStaffTestDeps() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final accountRepo = AccountRepository(prefs);
  await accountRepo.load();
  await accountRepo.saveAndActivate(
    host: 'https://e621.net',
    username: 'mod_wolf',
    apiKey: 'secret_key',
  );
  final adapter = _MockStaffHttpAdapter();
  final dio = Dio()..httpClientAdapter = adapter;
  final apiClient = E621ApiClient(
    dio: dio,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
  );
  return (accountRepo: accountRepo, apiClient: apiClient, adapter: adapter);
}

Widget _wrapTestApp(Widget child) {
  return MaterialApp(theme: ThemeData(useMaterial3: true), home: child);
}

void main() {
  group('StaffWorkbenchHubScreen permission gating', () {
    testWidgets('hides Moderator, BD Staff, and Admin sections for Janitor', (
      tester,
    ) async {
      final deps = await _buildStaffTestDeps();
      const janitorPerms = UserPermissions(
        userId: 500,
        username: 'janitor_cat',
        level: 60,
        levelString: 'Janitor',
        canApprovePosts: true,
        isBdStaff: false,
      );

      await tester.pumpWidget(
        _wrapTestApp(
          StaffWorkbenchHubScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.apiClient,
            permissions: janitorPerms,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Approval & Janitor Queues'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Staff Wikis'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('Staff & BD Staff Tools'), findsOneWidget);
      expect(find.text('Staff Notes'), findsOneWidget);
      expect(find.text('Staff Wikis'), findsOneWidget);
      // Gated out for Janitor:
      expect(find.text('Moderator Tools'), findsNothing);
      expect(find.text('Ticket Moderation'), findsNothing);
      expect(find.text('Takedown Workbench'), findsNothing);
      expect(find.text('Admin Governance'), findsNothing);
    });

    testWidgets('shows Moderator Tools for Moderator but hides Admin Console', (
      tester,
    ) async {
      final deps = await _buildStaffTestDeps();
      const modPerms = UserPermissions(
        userId: 500,
        username: 'mod_wolf',
        level: 70,
        levelString: 'Moderator',
        canApprovePosts: true,
        isBdStaff: false,
      );

      await tester.pumpWidget(
        _wrapTestApp(
          StaffWorkbenchHubScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.apiClient,
            permissions: modPerms,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Moderator Tools'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Moderator Tools'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Vote Audit & Locks'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('Ticket Moderation'), findsOneWidget);
      expect(find.text('Edit Histories'), findsOneWidget);
      expect(find.text('Vote Audit & Locks'), findsOneWidget);
      expect(find.text('Admin Governance'), findsNothing);
      expect(find.text('Takedown Workbench'), findsNothing);
    });

    testWidgets('shows Takedown Workbench and Admin Governance for Admin+BD', (
      tester,
    ) async {
      final deps = await _buildStaffTestDeps();
      const adminPerms = UserPermissions(
        userId: 1,
        username: 'admin_fox',
        level: 80,
        levelString: 'Admin',
        canApprovePosts: true,
        isBdStaff: true,
        isBdAuditor: true,
      );

      await tester.pumpWidget(
        _wrapTestApp(
          StaffWorkbenchHubScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.apiClient,
            permissions: adminPerms,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('staff_hub_tile_admin_governance')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('Takedown Workbench'), findsOneWidget);
      expect(find.text('Admin Governance'), findsOneWidget);
      expect(find.text('Admin Governance Console'), findsOneWidget);
    });

    testWidgets(
      'renders real Admin role banner without preview notice and wires Post Disapprovals natively',
      (tester) async {
        final deps = await _buildStaffTestDeps();

        await tester.pumpWidget(
          _wrapTestApp(
            StaffWorkbenchHubScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.apiClient,
              permissions: const UserPermissions(
                userId: 1,
                username: 'admin_user',
                level: 80,
                levelString: 'Admin',
                canApprovePosts: true,
                isBdStaff: true,
                isBdAuditor: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('staff_hub_preview_badge')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('staff_hub_preview_notice')),
          findsNothing,
        );

        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('staff_hub_tile_disapprovals')),
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('staff_hub_tile_disapprovals')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('staff_hub_tile_disapprovals')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('post_disapprovals_log_screen')),
          findsOneWidget,
        );
        expect(find.text('Post #55501'), findsOneWidget);
        expect(find.text('Heavy JPEG compression.'), findsOneWidget);
      },
    );
  });

  group('TicketModerationScreen', () {
    testWidgets('claims and resolves an unclaimed ticket with full options', (
      tester,
    ) async {
      final deps = await _buildStaffTestDeps();

      await tester.pumpWidget(
        _wrapTestApp(
          TicketModerationScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.apiClient,
            permissions: const UserPermissions(
              userId: 500,
              username: 'mod_wolf',
              level: 70,
              levelString: 'Moderator',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Ticket #101'), findsOneWidget);
      expect(find.text('Ticket #102'), findsNothing);
      expect(
        deps.adapter.requests.any(
          (r) =>
              r.uri.path == '/tickets.json' &&
              r.uri.queryParameters['search[status]'] == 'pending_unclaimed',
        ),
        isTrue,
      );

      // Tap Claim on ticket #101
      await tester.tap(find.byKey(const ValueKey('ticket_claim_button_101')));
      await tester.pumpAndSettle();

      expect(
        deps.adapter.requests.any(
          (r) => r.method == 'POST' && r.uri.path == '/tickets/101/claim.json',
        ),
        isTrue,
      );

      // Switch to Pending chip so claimed ticket #101 is visible
      await tester.tap(find.byKey(const ValueKey('ticket_filter_pending')));
      await tester.pumpAndSettle();
      expect(find.text('Ticket #101'), findsOneWidget);
      expect(find.text('Unclaim'), findsOneWidget);

      // Open Resolve dialog — verify invalid 'pending' status is excluded
      await tester.tap(find.byKey(const ValueKey('ticket_resolve_button_101')));
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('ticket_resolve_status_dropdown')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Approved (Resolved)'), findsWidgets);
      expect(find.text('Partial'), findsWidgets);
      expect(
        find.descendant(
          of: find.byType(DropdownMenuItem<String>),
          matching: find.text('Pending'),
        ),
        findsNothing,
      );
      await tester.tap(find.text('Approved (Resolved)').last);
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('ticket_resolve_response_field')),
        'Handled and warned.',
      );
      await tester.tap(
        find.byKey(const ValueKey('ticket_resolve_send_dmail_switch')),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('ticket_resolve_submit_button')),
      );
      await tester.pumpAndSettle();

      final patchReq = deps.adapter.requests.lastWhere(
        (r) => r.method == 'PATCH' && r.uri.path == '/tickets/101.json',
      );
      expect(patchReq.body, contains('Handled+and+warned'));
      expect(patchReq.body, contains('ticket%5Bstatus%5D=approved'));
      expect(patchReq.body, contains('ticket%5Bsend_update_dmail%5D=false'));
    });
  });

  group('EditHistoriesScreen', () {
    testWidgets('renders inline visual diff cards and filters by Blip type', (
      tester,
    ) async {
      final deps = await _buildStaffTestDeps();

      await tester.pumpWidget(
        _wrapTestApp(
          EditHistoriesScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.apiClient,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Comment #77'), findsWidgets);
      expect(find.text('Diff vs v1'), findsOneWidget);
      expect(find.text('- Old spam line'), findsOneWidget);
      expect(find.text('+ Cleaned text'), findsOneWidget);

      // Filter by Blip chip
      await tester.tap(find.byKey(const ValueKey('edit_history_type_Blip')));
      await tester.pumpAndSettle();

      expect(find.text('Blip #99'), findsOneWidget);
      expect(
        deps.adapter.requests.any(
          (r) =>
              r.uri.path == '/edit_histories.json' &&
              r.uri.queryParameters['search[versionable_type]'] == 'Blip',
        ),
        isTrue,
      );
    });
  });

  group('VoteAuditModerationScreen', () {
    testWidgets('toggles duplicates_only and locks/deletes selected votes', (
      tester,
    ) async {
      final deps = await _buildStaffTestDeps();
      int? openedPostId;

      await tester.pumpWidget(
        _wrapTestApp(
          VoteAuditModerationScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.apiClient,
            permissions: const UserPermissions(
              userId: 1,
              username: 'admin_fox',
              level: 80,
              levelString: 'Admin',
            ),
            onOpenPostId: (id) => openedPostId = id,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Post #55501'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('vote_audit_open_post_301')));
      await tester.pumpAndSettle();
      expect(openedPostId, 55501);

      await tester.tap(
        find.byKey(const ValueKey('vote_audit_post_duplicates_toggle')),
      );
      await tester.pumpAndSettle();
      expect(
        deps.adapter.requests.any(
          (r) =>
              r.uri.path == '/post_votes.json' &&
              r.uri.queryParameters['search[duplicates_only]'] == 'true',
        ),
        isTrue,
      );

      await tester.tap(find.byKey(const ValueKey('vote_audit_post_check_301')));
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('vote_audit_post_lock_button')),
      );
      await tester.pumpAndSettle();

      expect(
        deps.adapter.requests.any(
          (r) =>
              r.method == 'POST' &&
              r.uri.path == '/post_votes/lock.json' &&
              r.uri.queryParameters['ids'] == '301',
        ),
        isTrue,
      );
    });
  });

  group('showUserStaffToolsSheet', () {
    testWidgets(
      'shows User Alts, executes Spammer Cleanup, and adds Feedback',
      (tester) async {
        final deps = await _buildStaffTestDeps();
        final account = deps.accountRepo.activeAccount!;

        await tester.pumpWidget(
          _wrapTestApp(
            Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: FilledButton(
                    onPressed: () => showUserStaffToolsSheet(
                      context: context,
                      account: account,
                      apiClient: deps.apiClient,
                      permissions: const UserPermissions(
                        userId: 1,
                        username: 'admin_fox',
                        level: 80,
                        levelString: 'Admin',
                        isBdAuditor: true,
                      ),
                      userId: 42,
                      userName: 'spammer_one',
                    ),
                    child: const Text('Open Sheet'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Sheet'));
        await tester.pumpAndSettle();

        // 1. User Alts correlation card loaded
        expect(find.text('User Alts Correlation'), findsOneWidget);
        expect(find.text('sockpuppet_alt (#9001)'), findsOneWidget);
        expect(find.text('Concurrent'), findsOneWidget);

        // 2. Spammer cleanup checkboxes & run
        final sheetScrollable = find
            .descendant(
              of: find.byKey(const ValueKey('user_staff_tools_sheet_list')),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('cleanup_clear_avatar')),
          120,
          scrollable: sheetScrollable,
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('cleanup_clear_avatar')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('cleanup_clear_avatar')));
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const ValueKey('cleanup_hide_comments')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('cleanup_hide_comments')));
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('cleanup_run_button')),
          120,
          scrollable: sheetScrollable,
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('cleanup_run_button')),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('cleanup_run_button')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('staff_confirm_action_button')),
        );
        await tester.pumpAndSettle();

        expect(
          deps.adapter.requests.any(
            (r) =>
                r.method == 'POST' &&
                r.uri.path == '/staff/user_cleanups/42/clear_avatar.json',
          ),
          isTrue,
        );
        expect(
          deps.adapter.requests.any(
            (r) =>
                r.method == 'POST' &&
                r.uri.path == '/staff/user_cleanups/42/hide_comments.json',
          ),
          isTrue,
        );

        // 3. Add User Feedback
        await tester.scrollUntilVisible(
          find.text('Negative'),
          120,
          scrollable: sheetScrollable,
        );
        await tester.ensureVisible(find.text('Negative'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Negative'));
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const ValueKey('feedback_body_field')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('feedback_body_field')),
          'Spamming comments.',
        );

        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('feedback_submit_button')),
          120,
          scrollable: sheetScrollable,
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('feedback_submit_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('feedback_submit_button')));
        await tester.pumpAndSettle();

        final feedbackReq = deps.adapter.requests.lastWhere(
          (r) => r.method == 'POST' && r.uri.path == '/user_feedbacks.json',
        );
        expect(
          feedbackReq.body,
          contains('user_feedback%5Bcategory%5D=negative'),
        );
        expect(feedbackReq.body, contains('Spamming+comments'));

        // 4. Audit DMails & Admin Edit User gated buttons visible for Admin+Auditor
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('user_staff_admin_edit_button')),
          200,
          scrollable: sheetScrollable,
        );
        await tester.pumpAndSettle();
        expect(find.text('Audit DMails'), findsOneWidget);
        expect(find.text('Admin Edit User'), findsOneWidget);
      },
    );
  });

  group('StaffNotesScreen', () {
    testWidgets('filters system notes, creates, deletes, and undeletes notes', (
      tester,
    ) async {
      final deps = await _buildStaffTestDeps();
      String? openedUser;

      await tester.pumpWidget(
        _wrapTestApp(
          StaffNotesScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.apiClient,
            onOpenUser: (u) => openedUser = u,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Repeatedly vandalized tags.'), findsOneWidget);

      // Tapping target user header opens user profile callback
      await tester.tap(
        find.byKey(const ValueKey('staff_note_target_user_401')),
      );
      await tester.pumpAndSettle();
      expect(openedUser, 'spammer_one');

      // Circular + create button sits inside the AppActionPill above the bottom search bar.
      expect(
        find.descendant(
          of: find.byType(ListingBottomSearchDock),
          matching: find.byKey(const ValueKey('staff_notes_create_fab')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(AppActionPill),
          matching: find.byKey(const ValueKey('staff_notes_create_fab')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('staff_notes_create_fab')),
          matching: find.byIcon(Icons.control_point_rounded),
        ),
        findsOneWidget,
      );

      // Toggle Hide system notes
      await tester.tap(
        find.byKey(const ValueKey('staff_notes_hide_system_chip')),
      );
      await tester.pumpAndSettle();
      expect(
        deps.adapter.requests.any(
          (r) =>
              r.uri.path == '/staff_notes.json' &&
              r.uri.queryParameters['search[without_system_user]'] == 'true',
        ),
        isTrue,
      );

      // Soft-delete note #401
      await tester.tap(find.byKey(const ValueKey('staff_note_delete_401')));
      await tester.pumpAndSettle();
      expect(
        deps.adapter.requests.any(
          (r) =>
              r.method == 'PUT' && r.uri.path == '/staff_notes/401/delete.json',
        ),
        isTrue,
      );

      // Dismiss any active SnackBar from the soft-delete before tapping the
      // bottom search bar's circular + button.
      ScaffoldMessenger.of(tester.element(find.byType(Scaffold)))
          .clearSnackBars();
      await tester.pumpAndSettle();

      // Create new staff note — verify empty Target User ID validation first
      await tester.tap(find.byKey(const ValueKey('staff_notes_create_fab')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('staff_note_dialog_body')),
        'Follow-up monitoring note.',
      );
      await tester.tap(find.byKey(const ValueKey('staff_note_dialog_submit')));
      await tester.pumpAndSettle();
      expect(
        find.text('Enter a valid numeric Target User ID.'),
        findsOneWidget,
      );
      expect(
        deps.adapter.requests.any(
          (r) => r.method == 'POST' && r.uri.path == '/staff_notes.json',
        ),
        isFalse,
      );

      await tester.enterText(
        find.byKey(const ValueKey('staff_note_dialog_user_id')),
        '42',
      );
      await tester.tap(find.byKey(const ValueKey('staff_note_dialog_submit')));
      await tester.pumpAndSettle();

      expect(
        deps.adapter.requests.any(
          (r) => r.method == 'POST' && r.uri.path == '/staff_notes.json',
        ),
        isTrue,
      );
    });
  });

  group('StaffWikisScreen', () {
    testWidgets(
      'opens detail, claims wiki, adds references, and reverts version',
      (tester) async {
        final deps = await _buildStaffTestDeps();

        await tester.pumpWidget(
          _wrapTestApp(
            StaffWikisScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.apiClient,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Spam Triage Handbook'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('staff_wiki_card_501')));
        await tester.pumpAndSettle();

        // Claim wiki
        await tester.tap(find.byKey(const ValueKey('staff_wiki_claim_button')));
        await tester.pumpAndSettle();
        expect(
          deps.adapter.requests.any(
            (r) =>
                r.method == 'POST' &&
                r.uri.path == '/staff/wikis/501/claim.json',
          ),
          isTrue,
        );

        // Bulk add URLs
        await tester.enterText(
          find.byKey(const ValueKey('staff_wiki_bulk_urls_field')),
          'https://e621.net/users/42',
        );
        await tester.tap(
          find.byKey(const ValueKey('staff_wiki_bulk_urls_button')),
        );
        await tester.pumpAndSettle();
        expect(
          deps.adapter.requests.any(
            (r) =>
                r.method == 'POST' &&
                r.uri.path == '/staff/wikis/501/references/bulk_create',
          ),
          isTrue,
        );

        // Scroll to Version History and revert to revision #601
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('staff_wiki_revert_601')),
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('staff_wiki_revert_601')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('staff_confirm_action_button')),
        );
        await tester.pumpAndSettle();

        expect(
          deps.adapter.requests.any(
            (r) =>
                r.method == 'PUT' &&
                r.uri.path == '/staff/wikis/501/revert.json' &&
                r.uri.queryParameters['version_id'] == '601',
          ),
          isTrue,
        );
      },
    );
  });

  group('AdminGovernanceScreen', () {
    testWidgets('manages IP Bans, Search Trends Cache, and Exception Logs', (
      tester,
    ) async {
      final deps = await _buildStaffTestDeps();

      await tester.pumpWidget(
        _wrapTestApp(
          AdminGovernanceScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.apiClient,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tab 1: IP Bans list & create
      expect(find.text('198.51.100.42/32'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('admin_ip_ban_add_button')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('admin_ip_ban_ip_field')),
        '203.0.113.99/32',
      );
      await tester.enterText(
        find.byKey(const ValueKey('admin_ip_ban_reason_field')),
        'Ban evasion',
      );
      await tester.tap(
        find.byKey(const ValueKey('admin_ip_ban_submit_button')),
      );
      await tester.pumpAndSettle();

      expect(
        deps.adapter.requests.any(
          (r) => r.method == 'POST' && r.uri.path == '/ip_bans.json',
        ),
        isTrue,
      );
      expect(find.text('203.0.113.99/32'), findsOneWidget);

      // Tab 3: Search Trends Admin -> Clear Cache
      await tester.tap(find.byKey(const ValueKey('admin_tab_search_trends')));
      await tester.pumpAndSettle();
      expect(find.text('dragon'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('admin_trends_clear_cache_button')),
      );
      await tester.pumpAndSettle();
      expect(
        deps.adapter.requests.any(
          (r) =>
              r.method == 'POST' &&
              r.uri.path == '/search_trends/clear_cache.json',
        ),
        isTrue,
      );
      expect(find.text('Trends cache flushed successfully.'), findsOneWidget);

      // Tab 4: Exception Logs -> submit via bottom search bar & expand trace
      await tester.tap(find.byKey(const ValueKey('admin_tab_exception_logs')));
      await tester.pumpAndSettle();
      expect(find.text('ActiveRecord::RecordNotFound'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('admin_exception_code_field')),
        'uuid-err-404',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(
        deps.adapter.requests.any(
          (r) =>
              r.uri.path == '/staff/exceptions.json' &&
              r.uri.queryParameters['search[code]'] == 'uuid-err-404',
        ),
        isTrue,
      );

      // Expand trace
      await tester.tap(
        find.byKey(const ValueKey('admin_exception_expand_901')),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('app/controllers/posts_controller.rb:42:in `show`'),
        findsOneWidget,
      );
    });

    testWidgets(
      'isolates Search Trends hourly/blacklist failures and surfaces Alt List errors',
      (tester) async {
        final deps = await _buildStaffTestDeps();
        deps.adapter.failSearchTrendBlacklists = true;
        deps.adapter.failAltList = true;

        await tester.pumpWidget(
          _wrapTestApp(
            AdminGovernanceScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.apiClient,
              initialTabIndex: 2,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Hourlies still render cleanly even though blacklists returned 403
        expect(find.text('dragon'), findsOneWidget);

        // Switching to Blacklist shows the 403 error message
        await tester.tap(
          find.byKey(const ValueKey('admin_trends_blacklist_chip')),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Access denied (403)'), findsOneWidget);

        // Tab 5: IP & Alt List surfaces alt_list error instead of empty text
        await tester.ensureVisible(
          find.byKey(const ValueKey('admin_tab_ip_alts')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('admin_tab_ip_alts')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('admin_alt_list_error_card')),
          findsOneWidget,
        );
        expect(find.text('No alt clusters returned.'), findsNothing);
      },
    );
  });

  group('M6 safe area and narrow viewport regression checks', () {
    testWidgets(
      'EditHistoriesScreen full history sheet and showUserStaffToolsSheet set useSafeArea: true',
      (tester) async {
        final deps = await _buildStaffTestDeps();
        final account = deps.accountRepo.activeAccount!;

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(useMaterial3: true),
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(400, 800),
                padding: EdgeInsets.only(top: 48, bottom: 24),
              ),
              child: EditHistoriesScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.apiClient,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('edit_history_compare_202')),
        );
        await tester.pumpAndSettle();

        final historySheet = find.byType(BottomSheet);
        expect(historySheet, findsOneWidget);
        expect(tester.getTopLeft(historySheet).dy, greaterThanOrEqualTo(48.0));
        final historyRoute = ModalRoute.of(
          tester.element(historySheet),
        ) as ModalBottomSheetRoute<void>;
        expect(historyRoute.useSafeArea, isTrue);

        // Now test showUserStaffToolsSheet under top safe area padding
        await tester.pumpWidget(
          MaterialApp(
            key: const ValueKey('staff_tools_safe_area_app'),
            theme: ThemeData(useMaterial3: true),
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(400, 800),
                padding: EdgeInsets.only(top: 48, bottom: 24),
              ),
              child: Scaffold(
                body: Builder(
                  builder: (context) => Center(
                    child: FilledButton(
                      onPressed: () => showUserStaffToolsSheet(
                        context: context,
                        account: account,
                        apiClient: deps.apiClient,
                        permissions: const UserPermissions(
                          userId: 1,
                          username: 'admin_fox',
                          level: 80,
                          levelString: 'Admin',
                          isBdAuditor: true,
                        ),
                        userId: 42,
                        userName: 'spammer_one',
                      ),
                      child: const Text('Open Staff Tools'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open Staff Tools'));
        await tester.pumpAndSettle();

        final toolsSheet = find.byType(BottomSheet);
        expect(toolsSheet, findsOneWidget);
        expect(tester.getTopLeft(toolsSheet).dy, greaterThanOrEqualTo(48.0));
        final toolsRoute = ModalRoute.of(
          tester.element(toolsSheet),
        ) as ModalBottomSheetRoute<void>;
        expect(toolsRoute.useSafeArea, isTrue);
      },
    );

    testWidgets(
      'VoteAuditModerationScreen batchBar and TakedownWorkbenchScreen cards render without overflow at 320x640 with 1.3x text scale',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final deps = await _buildStaffTestDeps();

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(useMaterial3: true),
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 640),
                textScaler: TextScaler.linear(1.3),
              ),
              child: VoteAuditModerationScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.apiClient,
                permissions: const UserPermissions(
                  userId: 1,
                  username: 'admin_fox',
                  level: 80,
                  levelString: 'Admin',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('vote_audit_post_check_301')),
        );
        await tester.pumpAndSettle();
        expect(find.text('1 selected'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('vote_audit_post_delete_button')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(useMaterial3: true),
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 640),
                textScaler: TextScaler.linear(1.3),
              ),
              child: TakedownWorkbenchScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.apiClient,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Takedown #88001'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'VoteAuditModerationScreen batchBar with 10+ selected items renders without overflow at 320x640 with 1.5x text scale',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final deps = await _buildStaffTestDeps();
        for (var id = 302; id <= 311; id++) {
          deps.adapter.postVotes.add({
            'id': id,
            'post_id': 55500 + id,
            'user_id': 42,
            'user_name': 'sockpuppet_a',
            'score': -1,
            'is_locked': false,
            'created_at': '2026-11-21T09:00:00.000Z',
          });
        }

        await tester.pumpWidget(
          MaterialApp(
            key: const ValueKey('vote_audit_10plus_narrow_app'),
            theme: ThemeData(useMaterial3: true),
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 640),
                textScaler: TextScaler.linear(1.5),
              ),
              child: VoteAuditModerationScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.apiClient,
                permissions: const UserPermissions(
                  userId: 1,
                  username: 'admin_fox',
                  level: 80,
                  levelString: 'Admin',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        for (var id = 301; id <= 311; id++) {
          final checkbox = find.byKey(ValueKey('vote_audit_post_check_$id'));
          await tester.scrollUntilVisible(
            checkbox,
            120,
            scrollable: find.byType(Scrollable).first,
          );
          if (tester.getCenter(checkbox).dy > 380) {
            await tester.drag(
              find.byType(Scrollable).first,
              const Offset(0, -160),
            );
            await tester.pump();
          }
          await tester.tap(checkbox);
          await tester.pump();
        }
        await tester.pumpAndSettle();

        expect(find.text('11 selected'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('vote_audit_post_lock_button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('vote_audit_post_delete_button')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Staff screens render without overflow across Light, Dark, and AMOLED at 320x568 with 2.0x text scale',
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final deps = await _buildStaffTestDeps();
        const adminPerms = UserPermissions(
          userId: 1,
          username: 'admin_fox',
          level: 80,
          levelString: 'Admin',
        );
        final themes = <(String, ThemeData)>[
          ('Light', buildAppTheme(brightness: Brightness.light)),
          ('Dark', buildAppTheme(brightness: Brightness.dark)),
          (
            'AMOLED',
            buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
          ),
        ];

        for (final (themeName, theme) in themes) {
          for (final entry in <(String, Widget)>[
            (
              'StaffWorkbenchHubScreen',
              StaffWorkbenchHubScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.apiClient,
                permissions: adminPerms,
              ),
            ),
            (
              'PostDisapprovalsLogScreen',
              PostDisapprovalsLogScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.apiClient,
                permissions: adminPerms,
              ),
            ),
            (
              'TicketModerationScreen',
              TicketModerationScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.apiClient,
                permissions: adminPerms,
              ),
            ),
            (
              'EditHistoriesScreen',
              EditHistoriesScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.apiClient,
              ),
            ),
            (
              'VoteAuditModerationScreen',
              VoteAuditModerationScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.apiClient,
                permissions: adminPerms,
              ),
            ),
            (
              'StaffNotesScreen',
              StaffNotesScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.apiClient,
              ),
            ),
            (
              'StaffWikisScreen',
              StaffWikisScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.apiClient,
                permissions: adminPerms,
              ),
            ),
            (
              'StaffFilesScreen',
              StaffFilesScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.apiClient,
              ),
            ),
            (
              'VoteTrendsScreen',
              VoteTrendsScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.apiClient,
              ),
            ),
            (
              'TakedownWorkbenchScreen',
              TakedownWorkbenchScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.apiClient,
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
            final (screenName, widget) = entry;
            await tester.pumpWidget(
              MaterialApp(
                key: ValueKey('staff_responsive_${themeName}_$screenName'),
                theme: theme,
                home: MediaQuery(
                  data: const MediaQueryData(
                    size: Size(320, 568),
                    textScaler: TextScaler.linear(2.0),
                  ),
                  child: widget,
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(
              tester.takeException(),
              isNull,
              reason: '$screenName failed under $themeName at 320x568 @ 2.0x',
            );

            // Verify bottom chrome button sizing whenever present.
            for (final pillElement in find.byType(AppActionPill).evaluate()) {
              final pillFinder = find.byWidget(pillElement.widget);
              for (final btnElement
                  in find
                      .descendant(
                        of: pillFinder,
                        matching: find.byType(IconButton),
                      )
                      .evaluate()) {
                expect(
                  tester.getSize(find.byWidget(btnElement.widget)),
                  const Size.square(kBottomChromeIconButtonSize),
                  reason:
                      '$screenName ($themeName) AppActionPill button != 44x44',
                );
              }
            }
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
                      '$screenName ($themeName) AppBottomSearchBar button != 40x40',
                );
              }
            }
          }
        }
      },
    );
  });
}
