import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/cache/image_cache_service.dart';
import 'package:e305/data/social/tickets_news_mascots_api.dart';
import 'package:e305/ui/social/news_and_mascots_screens.dart';
import 'package:e305/ui/social/tickets_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Valid 1x1 transparent PNG so [CachedPostImage] decodes cleanly offline.
final Uint8List _kTransparentPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

class _MockSocialAdapter implements HttpClientAdapter {
  final List<Uri> requestedUris = [];
  bool forbidUnfilteredTickets = false;

  final List<Map<String, dynamic>> tickets = [
    {
      'id': 101,
      'creator_id': 7,
      'creator_name': 'tester',
      'accused_id': 42,
      'claimant_id': 9,
      'qtype': 'post',
      'disp_id': 12345,
      'status': 'approved',
      'reason': 'User stripped [b]valid artist tags[/b] on post #12345.',
      'response': 'Thanks for the report — tags restored and user warned.',
      'report_reason': 'tagging_abuse',
      'created_at': '2026-10-12T14:30:00.000Z',
      'updated_at': '2026-10-12T16:00:00.000Z',
    },
    {
      'id': 102,
      'creator_id': 7,
      'creator_name': 'tester',
      'accused_id': 55,
      'claimant_id': null,
      'qtype': 'comment',
      'disp_id': 456,
      'status': 'pending',
      'reason': 'Harassing comment directed at uploader.',
      'response': '',
      'report_reason': null,
      'created_at': '2026-10-14T09:15:00.000Z',
      'updated_at': '2026-10-14T09:15:00.000Z',
    },
    {
      'id': 103,
      'creator_id': 88,
      'creator_name': 'other_member',
      'accused_id': 99,
      'claimant_id': 11,
      'qtype': 'blip',
      'disp_id': 789,
      'status': 'partial',
      'reason': 'Spam links in blip.',
      'response': 'Deleted blip; monitoring account.',
      'report_reason': null,
      'created_at': '2026-10-15T11:00:00.000Z',
      'updated_at': '2026-10-15T12:00:00.000Z',
    },
  ];

  final List<Map<String, dynamic>> newsUpdates = [
    {
      'id': 502,
      'creator_id': 1,
      'creator_name': 'admin_fox',
      'updater_id': 1,
      'message': 'Scheduled [b]maintenance[/b] tonight at 02:00 UTC.',
      'created_at': '2026-11-20T18:00:00.000Z',
      'updated_at': '2026-11-20T18:00:00.000Z',
    },
    {
      'id': 501,
      'creator_id': 2,
      'creator_name': 'mod_wolf',
      'updater_id': 2,
      'message': 'Autumn mascot contest winners are now live!',
      'created_at': '2026-11-01T10:00:00.000Z',
      'updated_at': '2026-11-01T10:00:00.000Z',
    },
  ];

  final List<Map<String, dynamic>> mascots = [
    {
      'id': 1,
      'creator_id': 1,
      'display_name': 'Esix Autumn',
      'md5': 'abc123',
      'file_ext': 'png',
      'background_color': '#012e56',
      'artist_url': 'https://e621.net/artists/esix_artist',
      'artist_name': 'esix_artist',
      'active': true,
      'available_on': ['e621.net', 'e926.net'],
      'url_path': '/images/mascots/esix_autumn.png',
      'created_at': '2026-09-01T00:00:00.000Z',
      'updated_at': '2026-09-01T00:00:00.000Z',
    },
    {
      'id': 2,
      'creator_id': 1,
      'display_name': 'Midnight Esix',
      'md5': 'def456',
      'file_ext': 'png',
      'background_color': '#1f2937',
      'artist_url': 'https://e621.net/artists/night_drawer',
      'artist_name': 'night_drawer',
      'active': false,
      'available_on': ['e621.net'],
      'url_path': 'https://static1.e621.net/data/mascots/midnight.png',
      'created_at': '2025-10-31T00:00:00.000Z',
      'updated_at': '2025-10-31T00:00:00.000Z',
    },
  ];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requestedUris.add(options.uri);
    final path = options.uri.path;
    final qp = options.uri.queryParameters;

    Object body = const <Object>[];

    if (path.endsWith('/tickets.json')) {
      final status = qp['search[status]'];
      final qtype = qp['search[qtype]'];
      final creator = qp['search[creator_name]'];
      final dispId = int.tryParse(qp['search[disp_id]'] ?? '');
      if (forbidUnfilteredTickets && (creator == null || creator.isEmpty)) {
        return ResponseBody.fromString(
          jsonEncode({'success': false, 'message': 'Access Denied'}),
          403,
          headers: {
            Headers.contentTypeHeader: ['application/json; charset=utf-8'],
          },
        );
      }
      body = tickets
          .where((t) {
            if (status != null && status.isNotEmpty && t['status'] != status) {
              return false;
            }
            if (qtype != null && qtype.isNotEmpty && t['qtype'] != qtype) {
              return false;
            }
            if (creator != null &&
                creator.isNotEmpty &&
                t['creator_name'] != creator) {
              return false;
            }
            if (dispId != null && t['disp_id'] != dispId) {
              return false;
            }
            return true;
          })
          .toList(growable: false);
    } else if (RegExp(r'/tickets/\d+\.json$').hasMatch(path)) {
      final idStr = path.split('/').last.replaceAll('.json', '');
      final id = int.tryParse(idStr);
      body = tickets.firstWhere((t) => t['id'] == id, orElse: () => tickets[0]);
    } else if (path.endsWith('/news_updates.json')) {
      body = newsUpdates;
    } else if (path.endsWith('/mascots.json')) {
      body = mascots;
    }

    return ResponseBody.fromString(
      jsonEncode(body),
      200,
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
    TicketsNewsMascotsApi socialApi,
    _MockSocialAdapter adapter,
    ImageCacheService imageCache,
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
  final adapter = _MockSocialAdapter();
  final dio = Dio()..httpClientAdapter = adapter;
  final apiClient = E621ApiClient(
    dio: dio,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
  );
  final socialApi = TicketsNewsMascotsApi(apiClient);
  final imageCache = ImageCacheService(
    fetcher: (url, headers, onProgress) async => _kTransparentPng,
  );
  return (
    accountRepo: accountRepo,
    apiClient: apiClient,
    socialApi: socialApi,
    adapter: adapter,
    imageCache: imageCache,
  );
}

void main() {
  group('TicketsNewsMascotsApi & model parsing', () {
    test(
      'parses TicketItem, NewsUpdateItem, MascotItem and hex colors',
      () async {
        final deps = await _buildDeps();
        final account = deps.accountRepo.activeAccount!;

        final tickets = await deps.socialApi.fetchTickets(
          account: account,
          status: 'approved',
          qtype: 'post',
          dispId: 12345,
          creatorName: 'tester',
          claimantName: 'mod_a',
          accusedName: 'bad_user',
        );
        expect(tickets, hasLength(1));
        final ticket = tickets.first;
        expect(ticket.id, 101);
        expect(ticket.creatorId, 7);
        expect(ticket.creatorName, 'tester');
        expect(ticket.accusedId, 42);
        expect(ticket.claimantId, 9);
        expect(ticket.qtype, 'post');
        expect(ticket.dispId, 12345);
        expect(ticket.status, 'approved');
        expect(ticket.reportReason, 'tagging_abuse');
        expect(ticket.hasResponse, isTrue);
        expect(ticket.targetLabel, 'Post #12345');
        expect(
          ticket.targetWebUri('https://e621.net').toString(),
          'https://e621.net/posts/12345',
        );

        final ticketUri = deps.adapter.requestedUris.last;
        expect(ticketUri.path, '/tickets.json');
        expect(ticketUri.queryParameters['search[status]'], 'approved');
        expect(ticketUri.queryParameters['search[qtype]'], 'post');
        expect(ticketUri.queryParameters['search[disp_id]'], '12345');
        expect(ticketUri.queryParameters['search[creator_name]'], 'tester');
        expect(ticketUri.queryParameters['search[claimant_name]'], 'mod_a');
        expect(ticketUri.queryParameters['search[accused_name]'], 'bad_user');

        final single = await deps.socialApi.fetchTicketById(
          account: account,
          ticketId: 102,
        );
        expect(single.id, 102);
        expect(single.targetLabel, 'Comment #456');
        expect(
          single.targetWebUri('https://e621.net').toString(),
          'https://e621.net/comments/456',
        );

        final news = await deps.socialApi.fetchNewsUpdates(account: account);
        expect(news, hasLength(2));
        expect(news.first.id, 502);
        expect(news.first.creatorName, 'admin_fox');
        expect(news.first.message, contains('maintenance'));

        final mascots = await deps.socialApi.fetchMascots(account: account);
        expect(mascots, hasLength(2));
        expect(
          mascots.first.resolvedImageUrl('https://e621.net'),
          'https://e621.net/images/mascots/esix_autumn.png',
        );
        expect(
          mascots[1].resolvedImageUrl('https://e621.net'),
          'https://static1.e621.net/data/mascots/midnight.png',
        );

        expect(parseMascotColor('#012e56'), const Color(0xFF012E56));
        expect(parseMascotColor('012e56'), const Color(0xFF012E56));
        expect(parseMascotColor('#f0a'), const Color(0xFFFF00AA));
        expect(parseMascotColor('#80112233'), const Color(0x80112233));
        expect(parseMascotColor('not-a-color'), isNull);
        expect(parseMascotColor(''), isNull);

        expect(
          deps.socialApi
              .buildReportTicketWebUrl(account, qtype: 'post', dispId: 12345)
              .toString(),
          'https://e621.net/tickets/new?qtype=post&disp_id=12345',
        );
        expect(
          deps.socialApi
              .buildReportTicketWebUrl(account, qtype: 'wiki', dispId: 0)
              .toString(),
          'https://e621.net/tickets/new?qtype=wiki',
        );
      },
    );

    test('fetchTickets requires authentication', () async {
      final deps = await _buildDeps(signedIn: false);
      final anon = deps.accountRepo.activeAccount!;
      expect(
        () => deps.socialApi.fetchTickets(account: anon),
        throwsA(isA<ApiException>()),
      );
    });
  });

  group('TicketsScreen', () {
    testWidgets('shows sign-in gate when browsing anonymously', (tester) async {
      final deps = await _buildDeps(signedIn: false);
      await tester.pumpWidget(
        MaterialApp(
          home: TicketsScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.apiClient,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Sign in for Tickets & Reports'), findsOneWidget);
      expect(deps.adapter.requestedUris, isEmpty);
    });

    testWidgets(
      'filters by status & qtype, toggles collapsible staff response, opens target & report helper',
      (tester) async {
        final deps = await _buildDeps();
        int? openedPostId;
        Uri? openedUri;

        await tester.pumpWidget(
          MaterialApp(
            home: TicketsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.apiClient,
              onOpenPostId: (id) => openedPostId = id,
              onOpenUrl: (uri) async {
                openedUri = uri;
                return true;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Non-staff user fetches only their own tickets.
        expect(find.text('Ticket #101'), findsOneWidget);
        expect(find.text('Ticket #102'), findsOneWidget);
        expect(find.text('Ticket #103'), findsNothing);
        expect(find.text('Post #12345'), findsOneWidget);
        expect(find.text('Comment #456'), findsOneWidget);
        expect(find.text('Tagging Abuse'), findsOneWidget);

        // Staff response is visible initially and collapses/expands on tap.
        expect(
          find.text('Thanks for the report — tags restored and user warned.'),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('ticket_response_toggle_101')));
        await tester.pumpAndSettle();
        expect(
          find.text('Thanks for the report — tags restored and user warned.'),
          findsNothing,
        );
        await tester.tap(find.byKey(const ValueKey('ticket_response_toggle_101')));
        await tester.pumpAndSettle();
        expect(
          find.text('Thanks for the report — tags restored and user warned.'),
          findsOneWidget,
        );

        // Tapping Post #12345 invokes onOpenPostId.
        await tester.tap(find.byKey(const ValueKey('ticket_target_101')));
        await tester.pumpAndSettle();
        expect(openedPostId, 12345);

        // Open modal filter sheet and filter by status = Pending.
        await tester.tap(
          find.byKey(const ValueKey('tickets_status_selector')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('tickets_filter_sheet')),
          findsOneWidget,
        );
        // All target types including replacement are visible in wrapped layout.
        expect(
          find.byKey(const ValueKey('ticket_qtype_replacement')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('ticket_status_pending')));
        await tester.pumpAndSettle();
        Navigator.of(
          tester.element(find.byKey(const ValueKey('tickets_filter_sheet'))),
        ).pop();
        await tester.pumpAndSettle();
        expect(find.text('Ticket #102'), findsOneWidget);
        expect(find.text('Ticket #101'), findsNothing);
        expect(
          deps.adapter.requestedUris.last.queryParameters['search[status]'],
          'pending',
        );

        // Reset status to All, filter by target type = Post via filter sheet.
        await tester.tap(find.byKey(const ValueKey('tickets_type_selector')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('ticket_status_all')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('ticket_qtype_post')));
        await tester.pumpAndSettle();
        Navigator.of(
          tester.element(find.byKey(const ValueKey('tickets_filter_sheet'))),
        ).pop();
        await tester.pumpAndSettle();
        expect(find.text('Ticket #101'), findsOneWidget);
        expect(find.text('Ticket #102'), findsNothing);
        expect(
          deps.adapter.requestedUris.last.queryParameters['search[qtype]'],
          'post',
        );

        // Open "How to report vs. flag" helper sheet and launch prefilled report link.
        await tester.tap(
          find.byKey(const ValueKey('tickets_report_helper_button')),
        );
        await tester.pumpAndSettle();
        expect(find.text('How to report vs. flag'), findsOneWidget);
        expect(
          find.text('Report (Ticket) — Abuse & Rule Violations'),
          findsOneWidget,
        );
        expect(
          find.text('Flag for Deletion — Post Content Issues'),
          findsOneWidget,
        );

        await tester.ensureVisible(
          find.byKey(const ValueKey('report_helper_qtype_comment')),
        );
        await tester.tap(
          find.byKey(const ValueKey('report_helper_qtype_comment')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('report_helper_disp_id_field')),
          '456',
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('report_helper_open_web_button')),
        );
        await tester.tap(
          find.byKey(const ValueKey('report_helper_open_web_button')),
        );
        await tester.pumpAndSettle();

        expect(
          openedUri.toString(),
          'https://e621.net/tickets/new?qtype=comment&disp_id=456',
        );
      },
    );

    testWidgets('staff view displays all creators and staff metadata without badge', (
      tester,
    ) async {
      final deps = await _buildDeps();
      await tester.pumpWidget(
        MaterialApp(
          home: TicketsScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.apiClient,
            isStaff: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Staff Tickets'), findsOneWidget);
      expect(find.byKey(const ValueKey('tickets_staff_badge')), findsNothing);
      expect(find.text('Ticket #101'), findsOneWidget);
      expect(
        deps.adapter.requestedUris.last.queryParameters['search[creator_name]'],
        isNull,
      );

      await tester.scrollUntilVisible(
        find.text('Ticket #103'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('Ticket #103'), findsOneWidget);
      expect(find.text('By other_member'), findsOneWidget);
      expect(find.text('Claimed #11'), findsOneWidget);
    });

    testWidgets(
      'staff view gracefully falls back to own tickets on 403',
      (tester) async {
        final deps = await _buildDeps();
        deps.adapter.forbidUnfilteredTickets = true;

        await tester.pumpWidget(
          MaterialApp(
            home: TicketsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.apiClient,
              isStaff: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('tickets_staff_fallback_banner')),
          findsOneWidget,
        );
        expect(find.text('Ticket #101'), findsOneWidget);
        expect(find.text('Ticket #103'), findsNothing);
        expect(
          deps.adapter.requestedUris.last.queryParameters['search[creator_name]'],
          'tester',
        );
      },
    );
  });

  group('SiteNewsBanner & NewsUpdatesScreen', () {
    testWidgets('SiteNewsBanner renders DText, opens all news, and dismisses', (
      tester,
    ) async {
      var dismissed = false;
      var openedAllNews = false;
      final newsItem = NewsUpdateItem(
        id: 502,
        creatorId: 1,
        creatorName: 'admin_fox',
        message: 'Welcome to [b]e305[/b] site news!',
        createdAt: DateTime.utc(2026, 11, 20),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SiteNewsBanner(
              newsUpdate: newsItem,
              onDismiss: () => dismissed = true,
              onOpenAllNews: () => openedAllNews = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Site News'), findsOneWidget);
      expect(find.textContaining('Welcome to'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('site_news_banner_all_news')));
      await tester.pumpAndSettle();
      expect(openedAllNews, isTrue);

      await tester.tap(find.byKey(const ValueKey('site_news_banner_dismiss')));
      await tester.pumpAndSettle();
      expect(dismissed, isTrue);
    });

    testWidgets('NewsUpdatesScreen lists chronological announcements', (
      tester,
    ) async {
      final deps = await _buildDeps(signedIn: false);
      await tester.pumpWidget(
        MaterialApp(
          home: NewsUpdatesScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.apiClient,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Site News'), findsOneWidget);
      expect(find.text('Latest'), findsOneWidget);
      expect(find.text('Posted by admin_fox'), findsOneWidget);
      expect(find.text('Posted by mod_wolf'), findsOneWidget);
      expect(
        find.text('Autumn mascot contest winners are now live!'),
        findsOneWidget,
      );
    });
  });

  group('MascotsScreen', () {
    testWidgets(
      'renders mascot hex tints, badges, artist link, filters, and preview dialog',
      (tester) async {
        final deps = await _buildDeps(signedIn: false);
        Uri? openedArtistUri;

        await tester.pumpWidget(
          MaterialApp(
            home: MascotsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.apiClient,
              imageCacheService: deps.imageCache,
              onOpenUrl: (uri) async {
                openedArtistUri = uri;
                return true;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Esix Autumn'), findsOneWidget);
        expect(find.text('Midnight Esix'), findsOneWidget);
        expect(find.text('esix_artist'), findsOneWidget);
        expect(find.text('Inactive'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('mascot_site_1_e621')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('mascot_site_1_e926')),
          findsOneWidget,
        );

        // Verify parsed background hex tint applied to backdrop container.
        final backdrop = tester.widget<Container>(
          find.byKey(const ValueKey('mascot_backdrop_1')),
        );
        expect(backdrop.color, const Color(0xFF012E56));

        // Tapping artist credit chip launches artistUrl.
        await tester.tap(find.byKey(const ValueKey('mascot_artist_1')));
        await tester.pumpAndSettle();
        expect(
          openedArtistUri.toString(),
          'https://e621.net/artists/esix_artist',
        );

        // Tapping mascot card opens full-res preview dialog.
        await tester.tap(find.byKey(const ValueKey('mascot_backdrop_1')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('mascot_preview_dialog_1')),
          findsOneWidget,
        );
        expect(find.text('#012E56'), findsOneWidget);
        expect(find.text('Art by esix_artist'), findsOneWidget);

        // Close preview dialog.
        await tester.tap(find.byTooltip('Close preview'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('mascot_preview_dialog_1')),
          findsNothing,
        );

        // Filter by site e926 hides e621-only mascot.
        await tester.tap(
          find.byKey(const ValueKey('mascots_filter_site_e926')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Esix Autumn'), findsOneWidget);
        expect(find.text('Midnight Esix'), findsNothing);
      },
    );
  });
}
