import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/accounts/user_permissions.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/staff/staff_moderation_api.dart';
import 'package:e305/ui/staff/janitor_workbench_screens.dart';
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
    required this.contentType,
  });

  final String method;
  final Uri uri;
  final String body;
  final String? contentType;

  Map<String, String> get formFields {
    if (body.isEmpty) return const {};
    try {
      return Uri.splitQueryString(body);
    } catch (_) {
      return const {};
    }
  }
}

class _StaffMockAdapter implements HttpClientAdapter {
  final List<_RecordedRequest> requests = [];
  bool forbidReplacements = false;

  final List<Map<String, dynamic>> replacements = [
    {
      'id': 301,
      'post_id': 9001,
      'creator_id': 12,
      'creator_name': 'sharp_fox',
      'file_ext': 'png',
      'file_size': 2097152,
      'image_width': 2400,
      'image_height': 1800,
      'md5': 'abcdef0123456789abcdef0123456789',
      'source': 'https://artist.example/hi-res.png',
      'file_name': 'hi-res.png',
      'status': 'pending',
      'reason': 'Higher resolution original PNG',
      'sequence_number': 1,
      'penalized': false,
      'original_file_ext': 'jpg',
      'original_file_size': 524288,
      'original_image_width': 1200,
      'original_image_height': 900,
      'created_at': '2026-11-20T12:00:00.000Z',
    },
    {
      'id': 302,
      'post_id': 9002,
      'creator_id': 15,
      'creator_name': 'wolf_art',
      'file_ext': 'jpg',
      'file_size': 614400,
      'image_width': 1600,
      'image_height': 1200,
      'md5': '11112222333344445555666677778888',
      'source': '',
      'file_name': 'fixed.jpg',
      'status': 'approved',
      'reason': 'Removed watermark',
      'sequence_number': 1,
      'penalized': true,
      'created_at': '2026-11-19T08:00:00.000Z',
    },
  ];

  final List<Map<String, dynamic>> appeals = [
    {
      'id': 401,
      'creator_id': 44,
      'creator_name': 'artist_user',
      'disp_id': '9001',
      'qtype': 'flag',
      'status': 'pending',
      'reason': 'Original artist gave permission to host.',
      'response': '',
      'claimant_id': null,
      'claimant_name': null,
      'handler_id': null,
      'accused_id': 44,
      'created_at': '2026-11-21T09:00:00.000Z',
    },
    {
      'id': 402,
      'creator_id': 50,
      'creator_name': 'uploader_two',
      'disp_id': '9002',
      'qtype': 'flag',
      'status': 'pending',
      'reason': 'Better quality version uploaded as replacement.',
      'response': '',
      'claimant_id': 7,
      'claimant_name': 'staff_tester',
      'handler_id': null,
      'accused_id': 50,
      'created_at': '2026-11-21T10:00:00.000Z',
    },
  ];

  final List<Map<String, dynamic>> disapprovals = [
    {
      'id': 701,
      'user_id': 20,
      'creator_name': 'janitor_alex',
      'post_id': 9001,
      'reason': 'borderline_quality',
      'message': 'Heavy JPEG compression artifacts on lineart.',
      'created_at': '2026-11-21T11:00:00.000Z',
    },
    {
      'id': 702,
      'user_id': 21,
      'creator_name': 'approver_sam',
      'post_id': 9001,
      'reason': 'borderline_relevancy',
      'message': null,
      'created_at': '2026-11-21T11:30:00.000Z',
    },
  ];

  final List<Map<String, dynamic>> previousOwners = [
    {'id': 10, 'name': 'original_uploader'},
    {'id': 11, 'name': 'second_owner'},
  ];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final chunks = <int>[];
    if (requestStream != null) {
      await for (final part in requestStream) {
        chunks.addAll(part);
      }
    }
    final bodyStr = utf8.decode(chunks, allowMalformed: true);
    requests.add(
      _RecordedRequest(
        method: options.method.toUpperCase(),
        uri: options.uri,
        body: bodyStr,
        contentType: options.contentType,
      ),
    );

    final path = options.uri.path;
    final method = options.method.toUpperCase();
    final qp = options.uri.queryParameters;

    ResponseBody jsonResp(Object payload, {int status = 200}) =>
        ResponseBody.fromString(
          jsonEncode(payload),
          status,
          headers: {
            Headers.contentTypeHeader: ['application/json; charset=utf-8'],
          },
        );

    ResponseBody emptyResp(int status) => ResponseBody.fromString('', status);

    // Replacements
    if (method == 'GET' && path == '/post_replacements.json') {
      if (forbidReplacements) {
        return jsonResp({
          'success': false,
          'message': 'Access Denied',
        }, status: 403);
      }
      final statusFilter = qp['search[status]'];
      final filtered = statusFilter == null
          ? replacements
          : replacements.where((r) => r['status'] == statusFilter).toList();
      return jsonResp(filtered);
    }
    if (method == 'PUT' &&
        RegExp(r'^/post_replacements/\d+/approve\.json$').hasMatch(path)) {
      return emptyResp(204);
    }
    if (method == 'PUT' &&
        RegExp(r'^/post_replacements/\d+/reject\.json$').hasMatch(path)) {
      return emptyResp(204);
    }
    if (method == 'POST' &&
        RegExp(r'^/post_replacements/\d+/promote\.json$').hasMatch(path)) {
      return jsonResp({
        'post': {'id': 9999},
      }, status: 201);
    }
    if (method == 'PUT' &&
        RegExp(r'^/post_replacements/\d+/toggle_penalize\.json$')
            .hasMatch(path)) {
      return emptyResp(204);
    }
    if (method == 'PUT' &&
        RegExp(r'^/post_replacements/\d+/transfer\.json$').hasMatch(path)) {
      return emptyResp(204);
    }
    if (method == 'DELETE' &&
        RegExp(r'^/post_replacements/\d+\.json$').hasMatch(path)) {
      return emptyResp(204);
    }

    // Appeals
    if (method == 'GET' && path == '/appeals.json') {
      final claimantName = qp['search[claimant_name]'];
      final filtered = claimantName != null
          ? appeals.where((a) => a['claimant_name'] == claimantName).toList()
          : appeals;
      return jsonResp(filtered);
    }
    if (method == 'GET' && RegExp(r'^/appeals/\d+\.json$').hasMatch(path)) {
      return jsonResp(appeals.first);
    }
    if (method == 'POST' &&
        RegExp(r'^/appeals/\d+/claim\.json$').hasMatch(path)) {
      return jsonResp({
        ...appeals.first,
        'claimant_id': 7,
        'claimant_name': 'staff_tester',
      }, status: 201);
    }
    if (method == 'POST' &&
        RegExp(r'^/appeals/\d+/unclaim\.json$').hasMatch(path)) {
      return jsonResp({
        ...appeals.last,
        'claimant_id': null,
        'claimant_name': null,
      }, status: 201);
    }
    if (method == 'PATCH' && RegExp(r'^/appeals/\d+\.json$').hasMatch(path)) {
      return emptyResp(204);
    }

    // Disapprovals
    if (method == 'GET' && path == '/staff/post/disapprovals.json') {
      final postId = int.tryParse(qp['search[post_id]'] ?? '');
      final filtered = postId == null
          ? disapprovals
          : disapprovals.where((d) => d['post_id'] == postId).toList();
      return jsonResp(filtered);
    }

    // Flags & Advanced Post Staff Actions
    if (method == 'DELETE' &&
        RegExp(r'^/posts/\d+/flag\.json$').hasMatch(path)) {
      return jsonResp({'id': 9001, 'is_flagged': false});
    }
    if (method == 'POST' &&
        RegExp(r'^/post_flags/\d+/clear_note\.json$').hasMatch(path)) {
      return jsonResp({'id': 55, 'note': null});
    }
    if (method == 'POST' &&
        RegExp(r'^/staff/post/posts/\d+/move_favorites\.json$')
            .hasMatch(path)) {
      return emptyResp(302);
    }
    if (method == 'POST' &&
        RegExp(r'^/staff/post/posts/\d+/regenerate_thumbnails\.json$')
            .hasMatch(path)) {
      return jsonResp({
        'post': {'id': 9001},
      }, status: 201);
    }
    if (method == 'POST' &&
        RegExp(r'^/staff/post/posts/\d+/regenerate_videos\.json$')
            .hasMatch(path)) {
      return emptyResp(204);
    }
    if (method == 'GET' &&
        RegExp(r'^/staff/post/posts/\d+/ai_check\.json$').hasMatch(path)) {
      return emptyResp(302);
    }
    if (method == 'GET' &&
        RegExp(r'^/staff/post/posts/\d+/previous_owners\.json$')
            .hasMatch(path)) {
      return jsonResp(previousOwners);
    }
    if (method == 'POST' &&
        RegExp(r'^/staff/post/posts/\d+/reowner$').hasMatch(path)) {
      return jsonResp({'id': 9001}, status: 201);
    }
    if (method == 'POST' && path == '/staff/reowner.json') {
      return emptyResp(302);
    }
    if (method == 'POST' && path == '/staff/stuck_dnp.json') {
      return emptyResp(302);
    }
    if (method == 'POST' &&
        RegExp(r'^/staff/post/posts/\d+/expunge\.json$').hasMatch(path)) {
      return jsonResp({'id': 9001}, status: 201);
    }
    if (method == 'GET' &&
        RegExp(r'^/posts/\d+/update_iqdb\.json$').hasMatch(path)) {
      return jsonResp({'id': 9001});
    }
    if (method == 'POST' &&
        RegExp(r'^/staff/post/posts/\d+/delete\.json$').hasMatch(path)) {
      return jsonResp({'id': 9001, 'is_deleted': true}, status: 201);
    }

    // Tickets
    if (method == 'POST' &&
        RegExp(r'^/tickets/\d+/(claim|unclaim)\.json$').hasMatch(path)) {
      return jsonResp({
        'id': 12,
        'creator_id': 4,
        'qtype': 'post',
        'disp_id': 9001,
        'status': 'pending',
        'claimant_id': path.contains('/claim.json') ? 7 : null,
      }, status: 201);
    }
    if (method == 'PATCH' && RegExp(r'^/tickets/\d+\.json$').hasMatch(path)) {
      return emptyResp(204);
    }

    // User Feedbacks
    if (method == 'POST' && path == '/user_feedbacks.json') {
      return jsonResp({
        'id': 88,
        'user_id': 42,
        'creator_id': 7,
        'category': 'negative',
        'body': 'Tagging violation',
      }, status: 201);
    }
    if (RegExp(r'^/user_feedbacks/\d+(/delete|/undelete)?\.json$')
        .hasMatch(path)) {
      return emptyResp(204);
    }

    // User Alts & Cleanups
    if (method == 'GET' && path == '/staff/user_alts.json') {
      return jsonResp([
        {
          'user_id': 99,
          'score': 0.92,
          'shared_exact': 4,
          'shared_subnet': 5,
          'total_ips': 6,
          'ratio': 0.83,
          'rarest_users': 2,
          'user': {'id': 99, 'name': 'suspected_alt', 'level_string': 'Member'},
        },
      ]);
    }
    if (path.startsWith('/staff/user_cleanups/') ||
        path.endsWith('/fix_counts.json') ||
        path.endsWith('/toggle_uploads') ||
        path.endsWith('/disable_uploads') ||
        path.endsWith('/toggle_karma_free') ||
        path.endsWith('/disable_karma_free') ||
        path == '/user_reverts' ||
        path.endsWith('/flush_favorites.json')) {
      return emptyResp(302);
    }

    // Discussion mod & votes
    if (method == 'POST' &&
        RegExp(r'^/comments/\d+/unhide\.json$').hasMatch(path)) {
      return jsonResp({'id': 10, 'post_id': 9001, 'body': 'ok'}, status: 201);
    }
    if (method == 'POST' &&
        RegExp(r'^/(comments|blips|forum_posts)/\d+/warning\.json$')
            .hasMatch(path)) {
      return jsonResp({'html': '<p>warned</p>', 'posts': {}});
    }
    if (method == 'DELETE' &&
        RegExp(r'^/(comments|blips|forum_topics|forum_posts)/\d+\.json$')
            .hasMatch(path)) {
      return emptyResp(204);
    }
    if (method == 'POST' &&
        RegExp(r'^/blips/\d+/undelete\.json$').hasMatch(path)) {
      return emptyResp(302);
    }
    if (method == 'POST' &&
        RegExp(r'^/forum_topics/\d+/unhide\.json$').hasMatch(path)) {
      return jsonResp({
        'id': 5,
        'title': 'Topic',
        'category_id': 1,
      }, status: 201);
    }
    if (method == 'POST' &&
        RegExp(r'^/forum_posts/\d+/unhide\.json$').hasMatch(path)) {
      return jsonResp({'id': 6, 'topic_id': 5, 'body': 'Body'}, status: 201);
    }
    if (method == 'GET' && path == '/comment_votes.json') {
      return jsonResp([
        {'id': 1, 'comment_id': 10, 'user_id': 2, 'score': -1},
      ]);
    }
    if (method == 'GET' && path == '/post_votes.json') {
      return jsonResp([
        {'id': 2, 'post_id': 9001, 'user_id': 3, 'score': 1},
      ]);
    }
    if (method == 'POST' &&
        (path == '/comment_votes/lock.json' ||
            path == '/comment_votes/delete.json' ||
            path == '/post_votes/lock.json' ||
            path == '/post_votes/delete.json')) {
      return emptyResp(204);
    }

    // Edit Histories
    if (method == 'GET' &&
        (path == '/edit_histories.json' ||
            RegExp(r'^/edit_histories/\d+\.json$').hasMatch(path))) {
      return jsonResp([
        {
          'id': 500,
          'body': 'Old comment text',
          'versionable_type': 'Comment',
          'versionable_id': 10,
          'version': 1,
          'user_id': 42,
        },
      ]);
    }

    // Staff Notes
    if (method == 'GET' && path == '/staff_notes.json') {
      return jsonResp([
        {'id': 61, 'user_id': 42, 'creator_id': 7, 'body': 'Warned for spam'},
      ]);
    }
    if (path == '/staff_notes.json' ||
        RegExp(r'^/staff_notes/\d+(/delete|/undelete)?\.json$')
            .hasMatch(path)) {
      return jsonResp({
        'id': 61,
        'user_id': 42,
        'creator_id': 7,
        'body': 'Updated note',
        'is_deleted': path.contains('/delete.json'),
      }, status: method == 'PATCH' ? 200 : 201);
    }

    // Staff Wikis / Refs / Versions
    if (method == 'GET' && path == '/staff/wikis.json') {
      return jsonResp([
        {
          'id': 1,
          'creator_id': 7,
          'updater_id': 7,
          'title': 'Guide',
          'body': 'Body',
        },
      ]);
    }
    if (method == 'POST' && path == '/staff/wikis.json') {
      return jsonResp({
        'id': 2,
        'creator_id': 7,
        'updater_id': 7,
        'title': 'New Guide',
        'body': 'Content',
      }, status: 201);
    }
    if (method == 'POST' &&
        RegExp(r'^/staff/wikis/\d+/(claim|unclaim)\.json$').hasMatch(path)) {
      return jsonResp({
        'id': 2,
        'creator_id': 7,
        'updater_id': 7,
        'claimant_id': path.contains('/claim.json') ? 7 : null,
        'title': 'New Guide',
        'body': 'Content',
      }, status: 201);
    }
    if (RegExp(r'^/staff/wikis/\d+(/revert)?\.json$').hasMatch(path)) {
      return emptyResp(204);
    }
    if (path.contains('/staff/wikis/') && path.contains('/references')) {
      return emptyResp(302);
    }
    if (method == 'GET' && path == '/staff/wiki_versions.json') {
      return jsonResp([
        {
          'id': 10,
          'staff_wiki_id': 2,
          'updater_id': 7,
          'title': 'New Guide',
          'body': 'v1',
        },
      ]);
    }

    // Staff Files
    if (method == 'GET' && path == '/staff/files.json') {
      return jsonResp([
        {
          'id': 9,
          'creator_id': 7,
          'original_filename': 'proof.png',
          'title': 'Proof',
          'file_ext': 'png',
          'file_size': 1024,
        },
      ]);
    }
    if (method == 'POST' && path == '/staff/files.json') {
      return jsonResp({
        'id': 10,
        'creator_id': 7,
        'original_filename': 'evidence.png',
        'title': 'Evidence',
        'file_ext': 'png',
        'file_size': 128,
      }, status: 201);
    }
    if (RegExp(r'^/staff/files/\d+\.json$').hasMatch(path)) {
      return emptyResp(204);
    }

    // Vote Trends
    if (method == 'GET' && path == '/staff/vote_trends.json') {
      return jsonResp([
        {'name': 'fox', 'post_count': 42, 'category': 5},
        {
          'name': 'uploader:artist',
          'post_count': 12,
          'uploader_id': 99,
          'uploader': {'name': 'artist'},
        },
        [1001, 1002],
      ]);
    }

    // Takedowns
    if (RegExp(r'^/takedowns/\d+\.json$').hasMatch(path)) {
      return emptyResp(204);
    }
    if (RegExp(r'^/takedowns/\d+/add_by_(ids|tags)\.json$').hasMatch(path)) {
      return jsonResp({
        'added_count': 2,
        'added_post_ids': [101, 102],
      });
    }
    if (RegExp(r'^/takedowns/\d+/count_matching_posts\.json$').hasMatch(path)) {
      return jsonResp({'matched_post_count': 17});
    }
    if (RegExp(r'^/takedowns/\d+/remove_by_ids\.json$').hasMatch(path)) {
      return emptyResp(204);
    }
    if (RegExp(r'^/takedowns/\d+/clear_posts\.json$').hasMatch(path)) {
      return jsonResp({'removed_count': 5});
    }

    // Automod & Audit DMails
    if (method == 'GET' &&
        (path == '/staff/automod_dmails.json' ||
            RegExp(r'^/staff/users/\d+/dmails\.json$').hasMatch(path))) {
      return jsonResp([
        {
          'id': 900,
          'title': 'Automated Notice',
          'body': 'Info',
          'from_name': 'AutoMod',
        },
      ]);
    }

    // Tag Proposals & Tag Admin
    if (RegExp(
      r'^/(tag_aliases|tag_implications|bulk_update_requests)/\d+(/approve|/undo)?\.json$',
    ).hasMatch(path)) {
      return emptyResp(204);
    }
    if (method == 'DELETE' && RegExp(r'^/tags/\d+\.json$').hasMatch(path)) {
      return emptyResp(204);
    }
    if (method == 'POST' &&
        RegExp(r'^/tags/\d+/correction\.json$').hasMatch(path)) {
      return emptyResp(302);
    }

    // Avoid Postings CRUD
    if (method == 'POST' && path == '/avoid_postings.json') {
      return jsonResp({
        'id': 33,
        'creator_id': 7,
        'updater_id': 7,
        'artist_id': 88,
        'details': 'Artist requested full DNP',
        'is_active': true,
      }, status: 201);
    }
    if (RegExp(r'^/avoid_postings/[^/]+(/delete|/undelete)?\.json$')
        .hasMatch(path)) {
      return emptyResp(204);
    }

    // Upload Whitelists CRUD
    if (method == 'POST' && path == '/upload_whitelists.json') {
      return jsonResp({
        'id': 51,
        'domain': r'example\.com',
        'path': r'/art/.*',
        'allowed': true,
        'reason': 'Trusted host',
        'note': 'Added by admin',
        'hidden': false,
      }, status: 201);
    }
    if (RegExp(r'^/upload_whitelists/\d+\.json$').hasMatch(path)) {
      return emptyResp(204);
    }

    // IP Bans & Email Blacklists
    if (method == 'GET' && path == '/ip_bans.json') {
      return jsonResp([
        {'id': 71, 'creator_id': 1, 'reason': 'Spam botnet'},
      ]);
    }
    if (method == 'POST' && path == '/ip_bans.json') {
      return jsonResp({
        'id': 72,
        'creator_id': 1,
        'reason': 'Abuse',
      }, status: 201);
    }
    if (method == 'DELETE' && RegExp(r'^/ip_bans/\d+\.json$').hasMatch(path)) {
      return emptyResp(204);
    }
    if (method == 'GET' && path == '/email_blacklists.json') {
      return jsonResp([
        {
          'id': 81,
          'domain': 'spam.invalid',
          'creator_id': 1,
          'reason': 'Disposable',
        },
      ]);
    }
    if (method == 'POST' && path == '/email_blacklists.json') {
      return jsonResp({
        'id': 82,
        'domain': 'bad.invalid',
        'creator_id': 1,
        'reason': 'Spam',
      }, status: 201);
    }
    if (method == 'DELETE' &&
        RegExp(r'^/email_blacklists/\d+\.json$').hasMatch(path)) {
      return emptyResp(204);
    }

    // Search Trends Admin
    if (method == 'POST' &&
        (path == '/search_trends/clear_cache.json' ||
            path == '/search_trends/update_settings.json')) {
      return jsonResp({'success': true, 'message': 'Done'});
    }
    if (method == 'DELETE' &&
        RegExp(r'^/search_trends/\d+/purge\.json$').hasMatch(path)) {
      return jsonResp({'deleted_count': 14});
    }
    if (method == 'GET' && path == '/search_trend_blacklists.json') {
      return jsonResp([
        {'id': 1, 'tag': 'bad_tag', 'reason': 'Spam', 'creator_id': 1},
      ]);
    }
    if (method == 'POST' && path == '/search_trend_blacklists.json') {
      return jsonResp({
        'id': 2,
        'tag': 'spam_tag',
        'reason': 'Flood',
        'creator_id': 1,
      }, status: 201);
    }
    if (method == 'DELETE' &&
        RegExp(r'^/search_trend_blacklists/\d+\.json$').hasMatch(path)) {
      return emptyResp(204);
    }
    if (method == 'GET' && path == '/search_trend_hourlies.json') {
      return jsonResp([
        {
          'tag': 'fox',
          'count': 312,
          'hour': '2026-11-21T08:00:00Z',
          'processed': true,
        },
      ]);
    }

    // Exception Logs, Staff IP Addrs, Staff Users, News, Mascots
    if (method == 'GET' && path == '/staff/exceptions.json') {
      return jsonResp([
        {
          'id': 501,
          'class_name': 'RuntimeError',
          'version': 'abc123',
          'message': 'Boom',
          'trace': 'line 1',
          'code': 'uuid-1',
          'user_id': 7,
        },
      ]);
    }
    if (method == 'GET' && path == '/staff/ip_addrs.json') {
      return jsonResp([
        {
          'ip_addrs': ['198.51.100.1'],
          'sums': {
            'posts': {'198.51.100.1': 3},
          },
        },
      ]);
    }
    if (method == 'GET' && path == '/staff/users/alt_list.json') {
      return jsonResp([
        [10, 20, 30],
      ]);
    }
    if ((method == 'PATCH' &&
            RegExp(r'^/staff/users/\d+\.json$').hasMatch(path)) ||
        (method == 'POST' &&
            RegExp(r'^/staff/users/\d+/update_blacklist$').hasMatch(path))) {
      return emptyResp(302);
    }
    if (method == 'POST' && path == '/news_updates.json') {
      return jsonResp({
        'id': 55,
        'creator_id': 1,
        'message': 'Maintenance window',
      }, status: 201);
    }
    if (RegExp(r'^/news_updates/\d+\.json$').hasMatch(path) ||
        (method == 'DELETE' &&
            RegExp(r'^/mascots/\d+\.json$').hasMatch(path))) {
      return emptyResp(204);
    }

    return jsonResp({
      'success': false,
      'reason': 'unhandled $method $path',
    }, status: 404);
  }

  @override
  void close({bool force = false}) {}
}

PostDetail _buildSamplePost({
  int id = 9001,
  bool isFlagged = true,
  bool isPending = true,
  int? parentId = 8000,
}) => PostDetail(
  id: id,
  createdAt: DateTime.utc(2026, 11, 20),
  updatedAt: DateTime.utc(2026, 11, 21),
  rating: 's',
  fileExt: 'png',
  width: 1200,
  height: 900,
  fileSize: 524288,
  md5: 'abcdef',
  duration: null,
  previewUrl: null,
  previewWebp: null,
  sampleUrl: null,
  fileUrl: null,
  videoAlternates: const [],
  scoreUp: 10,
  scoreDown: -1,
  scoreTotal: 9,
  favCount: 5,
  isFavorited: false,
  ourScore: 0,
  uploaderId: 12,
  uploaderName: 'sharp_fox',
  parentId: parentId,
  childIds: const [],
  hasActiveChildren: false,
  poolIds: const [],
  tagsByCategory: const {},
  sources: const [],
  isPending: isPending,
  isFlagged: isFlagged,
  isDeleted: false,
  isRatingLocked: false,
  isNoteLocked: false,
  isStatusLocked: false,
);

void main() {
  late _StaffMockAdapter adapter;
  late E621ApiClient apiClient;
  late StaffModerationApi staffApi;
  late SiteAccount staffAccount;
  late AccountRepository accountRepository;

  Future<void> initDeps() async {
    SharedPreferences.setMockInitialValues({});
    adapter = _StaffMockAdapter();
    final dio = Dio()..httpClientAdapter = adapter;
    apiClient = E621ApiClient(
      dio: dio,
      rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
      retryDelay: Duration.zero,
    );
    staffApi = StaffModerationApi(apiClient);
    final prefs = await SharedPreferences.getInstance();
    accountRepository = AccountRepository(prefs);
    await accountRepository.load();
    await accountRepository.saveAndActivate(
      host: 'https://e621.net',
      username: 'staff_tester',
      apiKey: 'secret_api_key',
    );
    staffAccount = accountRepository.activeAccount!;
  }

  group('StaffModerationApi payloads', () {
    setUp(initDeps);
    test(
      'Janitor & Approver endpoints send exact paths, methods, and fields',
      () async {
        final replacements = await staffApi.fetchPostReplacements(
          account: staffAccount,
          status: 'pending',
        );
        expect(replacements, hasLength(1));
        expect(replacements.first.id, 301);

        await staffApi.approveReplacement(
          account: staffAccount,
          replacementId: 301,
        );
        await staffApi.rejectReplacement(
          account: staffAccount,
          replacementId: 301,
        );
        final promoted = await staffApi.promoteReplacement(
          account: staffAccount,
          replacementId: 301,
        );
        expect(promoted?['post'], isA<Map>());
        await staffApi.toggleReplacementPenalty(
          account: staffAccount,
          replacementId: 301,
        );
        await staffApi.transferReplacement(
          account: staffAccount,
          replacementId: 301,
          newPostId: 54321,
        );
        expect(adapter.requests.last.formFields['new_post_id'], '54321');
        await staffApi.deleteReplacement(
          account: staffAccount,
          replacementId: 301,
        );

        await staffApi.unflagPost(
          account: staffAccount,
          postId: 9001,
          approval: 'approve',
        );
        expect(adapter.requests.last.method, 'DELETE');
        expect(adapter.requests.last.uri.path, '/posts/9001/flag.json');
        expect(adapter.requests.last.formFields['approval'], 'approve');

        await staffApi.clearFlagNote(account: staffAccount, flagId: 55);
        final appeals = await staffApi.fetchAppeals(account: staffAccount);
        expect(appeals, hasLength(2));
        final singleAppeal = await staffApi.fetchAppealById(
          account: staffAccount,
          appealId: 401,
        );
        expect(singleAppeal.id, 401);
        await staffApi.claimAppeal(account: staffAccount, appealId: 401);
        await staffApi.unclaimAppeal(account: staffAccount, appealId: 402);
        await staffApi.updateAppeal(
          account: staffAccount,
          appealId: 401,
          status: 'approved',
          response: 'Restored per artist confirmation.',
          sendUpdateDmail: true,
        );
        expect(adapter.requests.last.formFields['appeal[status]'], 'approved');
        expect(
          adapter.requests.last.formFields['appeal[response]'],
          'Restored per artist confirmation.',
        );
        expect(
          adapter.requests.last.formFields['appeal[send_update_dmail]'],
          'true',
        );

        final disapprovals = await staffApi.fetchDisapprovals(
          account: staffAccount,
          postId: 9001,
        );
        expect(disapprovals, hasLength(2));
        expect(disapprovals.first.reasonLabel, 'Borderline quality');

        await staffApi.movePostFavorites(account: staffAccount, postId: 9001);
        expect(adapter.requests.last.formFields['commit'], 'Submit');
        await staffApi.regeneratePostThumbnails(
          account: staffAccount,
          postId: 9001,
        );
        await staffApi.regeneratePostVideos(
          account: staffAccount,
          postId: 9001,
        );
        await staffApi.aiCheckPost(account: staffAccount, postId: 9001);
        final owners = await staffApi.fetchPostPreviousOwners(
          account: staffAccount,
          postId: 9001,
        );
        expect(owners.map((o) => o.name), [
          'original_uploader',
          'second_owner',
        ]);

        await staffApi.reownerPost(
          account: staffAccount,
          postId: 9001,
          newOwner: 'original_uploader',
          reownerVersions: true,
          postEvents: true,
        );
        expect(
          adapter.requests.last.uri.path,
          '/staff/post/posts/9001/reowner',
        );
        expect(
          adapter.requests.last.formFields['reowner[new_owner]'],
          'original_uploader',
        );
        expect(
          adapter.requests.last.formFields['reowner[reowner_versions]'],
          'true',
        );

        await staffApi.bulkReowner(
          account: staffAccount,
          newOwner: 'artist_owner',
        );
        await staffApi.stuckDnp(account: staffAccount, query: 'artist_tag');
        expect(
          adapter.requests.last.formFields['stuck_dnp[query]'],
          'artist_tag',
        );
        await staffApi.expungePost(
          account: staffAccount,
          postId: 9001,
          reason: 'DMCA legal removal',
        );
        expect(
          adapter.requests.last.formFields['reason'],
          'DMCA legal removal',
        );
        await staffApi.updatePostIqdb(account: staffAccount, postId: 9001);
        await staffApi.deletePostWithDmail(
          account: staffAccount,
          postId: 9001,
          reason: 'Inferior duplicate',
          moveFavorites: true,
          copySources: true,
          copyTags: true,
          dmail: 'Please check higher res post #8000',
          dmailTitle: 'Post #9001 deleted',
        );
        expect(adapter.requests.last.formFields['commit'], 'Delete');
        expect(
          adapter.requests.last.formFields['dmail_title'],
          'Post #9001 deleted',
        );
      },
    );

    test('Moderator & BD Staff endpoints send exact payloads', () async {
      await staffApi.claimTicket(account: staffAccount, ticketId: 12);
      await staffApi.unclaimTicket(account: staffAccount, ticketId: 12);
      await staffApi.updateTicket(
        account: staffAccount,
        ticketId: 12,
        status: 'approved',
        response: 'Handled',
        recordType: 'warning',
        sendUpdateDmail: true,
      );
      expect(
        adapter.requests.last.formFields['ticket[record_type]'],
        'warning',
      );

      final fb = await staffApi.createUserFeedback(
        account: staffAccount,
        userId: 42,
        category: 'negative',
        body: 'Tagging violation',
      );
      expect(fb.id, 88);
      await staffApi.updateUserFeedback(
        account: staffAccount,
        feedbackId: 88,
        category: 'neutral',
        body: 'Clarified',
      );
      await staffApi.deleteUserFeedback(account: staffAccount, feedbackId: 88);
      await staffApi.undeleteUserFeedback(
        account: staffAccount,
        feedbackId: 88,
      );
      await staffApi.destroyUserFeedback(account: staffAccount, feedbackId: 88);

      final alts = await staffApi.fetchUserAlts(
        account: staffAccount,
        userId: 42,
      );
      expect(alts.single.userName, 'suspected_alt');
      await staffApi.clearUserAvatar(account: staffAccount, userId: 42);
      await staffApi.clearUserProfile(account: staffAccount, userId: 42);
      await staffApi.hideUserComments(account: staffAccount, userId: 42);
      await staffApi.hideUserForumPosts(account: staffAccount, userId: 42);
      await staffApi.hideUserBlips(account: staffAccount, userId: 42);
      await staffApi.fixUserCounts(account: staffAccount, idOrName: '42');
      await staffApi.toggleUserUploads(account: staffAccount, idOrName: '42');
      await staffApi.disableUserUploads(
        account: staffAccount,
        idOrName: '42',
        staffNoteBody: 'Repeated low quality uploads',
      );
      expect(
        adapter.requests.last.formFields['staff_note[body]'],
        'Repeated low quality uploads',
      );
      await staffApi.toggleUserKarmaFree(account: staffAccount, idOrName: '42');
      await staffApi.disableUserKarmaFree(
        account: staffAccount,
        idOrName: '42',
        staffNoteBody: 'Revoked',
      );
      await staffApi.revertUserEdits(account: staffAccount, userId: 42);
      await staffApi.flushUserFavorites(account: staffAccount, idOrName: '42');

      await staffApi.unhideComment(account: staffAccount, commentId: 10);
      await staffApi.warnComment(
        account: staffAccount,
        commentId: 10,
        recordType: 'warning',
      );
      await staffApi.destroyComment(account: staffAccount, commentId: 10);
      final cVotes = await staffApi.fetchCommentVotes(
        account: staffAccount,
        commentId: 10,
      );
      expect(cVotes.single.score, -1);
      await staffApi.lockCommentVotes(account: staffAccount, ids: [1, 2]);
      expect(adapter.requests.last.uri.queryParameters['ids'], '1,2');
      await staffApi.deleteCommentVotes(account: staffAccount, ids: [1]);
      await staffApi.undeleteBlip(account: staffAccount, blipId: 7);
      await staffApi.warnBlip(
        account: staffAccount,
        blipId: 7,
        recordType: 'record',
      );
      await staffApi.destroyBlip(account: staffAccount, blipId: 7);
      await staffApi.unhideForumTopic(account: staffAccount, topicId: 5);
      await staffApi.destroyForumTopic(account: staffAccount, topicId: 5);
      await staffApi.unhideForumPost(account: staffAccount, forumPostId: 6);
      await staffApi.warnForumPost(
        account: staffAccount,
        forumPostId: 6,
        recordType: 'ban',
      );
      await staffApi.destroyForumPost(account: staffAccount, forumPostId: 6);
      final pVotes = await staffApi.fetchPostVotes(
        account: staffAccount,
        postId: 9001,
      );
      expect(pVotes.single.score, 1);
      await staffApi.lockPostVotes(account: staffAccount, ids: [2, 3]);
      await staffApi.deletePostVotes(account: staffAccount, ids: [2]);

      final edits = await staffApi.fetchEditHistories(account: staffAccount);
      expect(edits.single.versionableType, 'Comment');
      final revList = await staffApi.fetchEditHistoryById(
        account: staffAccount,
        id: 10,
        type: 'Comment',
      );
      expect(revList.single.version, 1);

      final notes = await staffApi.fetchStaffNotes(
        account: staffAccount,
        userId: 42,
      );
      expect(notes.single.id, 61);
      await staffApi.createStaffNote(
        account: staffAccount,
        userId: 42,
        body: 'Created note',
      );
      await staffApi.updateStaffNote(
        account: staffAccount,
        noteId: 61,
        body: 'Edited note',
      );
      await staffApi.deleteStaffNote(account: staffAccount, noteId: 61);
      await staffApi.undeleteStaffNote(account: staffAccount, noteId: 61);

      final wikis = await staffApi.fetchStaffWikis(account: staffAccount);
      expect(wikis.single.title, 'Guide');
      await staffApi.createStaffWiki(
        account: staffAccount,
        title: 'New Guide',
        body: 'Content',
        relatedType: 'User',
        relatedId: 42,
      );
      await staffApi.updateStaffWiki(
        account: staffAccount,
        wikiId: 2,
        body: 'v2',
      );
      await staffApi.claimStaffWiki(account: staffAccount, wikiId: 2);
      await staffApi.unclaimStaffWiki(account: staffAccount, wikiId: 2);
      await staffApi.revertStaffWiki(
        account: staffAccount,
        wikiId: 2,
        versionId: 10,
      );
      await staffApi.addStaffWikiReference(
        account: staffAccount,
        wikiId: 2,
        relatedType: 'Artist',
        relatedId: 88,
      );
      await staffApi.bulkAddStaffWikiReferences(
        account: staffAccount,
        wikiId: 2,
        urls: 'https://e621.net/users/42',
      );
      await staffApi.deleteStaffWikiReference(
        account: staffAccount,
        wikiId: 2,
        referenceId: 3,
      );
      await staffApi.deleteStaffWiki(account: staffAccount, wikiId: 2);
      final wikiVersions = await staffApi.fetchStaffWikiVersions(
        account: staffAccount,
        staffWikiId: 2,
      );
      expect(wikiVersions.single.id, 10);

      final files = await staffApi.fetchStaffFiles(account: staffAccount);
      expect(files.single.originalFilename, 'proof.png');
      final uploaded = await staffApi.uploadStaffFile(
        account: staffAccount,
        fileBytes: const [1, 2, 3, 4],
        filename: 'evidence.png',
        title: 'Evidence',
        description: 'Screenshot',
      );
      expect(uploaded.id, 10);
      expect(adapter.requests.last.body, contains('staff_file[file]'));
      await staffApi.updateStaffFile(
        account: staffAccount,
        fileId: 10,
        title: 'Evidence v2',
      );
      await staffApi.deleteStaffFile(account: staffAccount, fileId: 10);

      final trends = await staffApi.fetchVoteTrends(
        account: staffAccount,
        user: '42',
      );
      expect(trends.map((e) => e.kind), ['tag', 'uploader', 'post_ids']);

      await staffApi.updateTakedown(
        account: staffAccount,
        takedownId: 5,
        notes: 'Verified',
        processTakedown: true,
        deleteReason: 'Artist request',
      );
      final addedIds = await staffApi.takedownAddByIds(
        account: staffAccount,
        takedownId: 5,
        postIds: '101 102',
      );
      expect(addedIds.addedCount, 2);
      final addedTags = await staffApi.takedownAddByTags(
        account: staffAccount,
        takedownId: 5,
        postTags: 'artist_tag',
      );
      expect(addedTags.addedPostIds, [101, 102]);
      final matched = await staffApi.takedownCountMatchingPosts(
        account: staffAccount,
        takedownId: 5,
        postTags: 'artist_tag',
      );
      expect(matched, 17);
      await staffApi.takedownRemoveByIds(
        account: staffAccount,
        takedownId: 5,
        postIds: '101',
      );
      final cleared = await staffApi.takedownClearPosts(
        account: staffAccount,
        takedownId: 5,
      );
      expect(cleared, 5);
      await staffApi.deleteTakedown(account: staffAccount, takedownId: 5);

      final automod = await staffApi.fetchAutomodDmails(account: staffAccount);
      expect(automod.single.title, 'Automated Notice');
      final audit = await staffApi.fetchUserDmailsAudit(
        account: staffAccount,
        userId: 42,
      );
      expect(audit.single.id, 900);
    });

    test('Admin endpoints send exact payloads', () async {
      await staffApi.approveTagAlias(account: staffAccount, aliasId: 1);
      await staffApi.updateTagAlias(
        account: staffAccount,
        aliasId: 1,
        antecedentName: 'old_tag',
        consequentName: 'new_tag',
      );
      await staffApi.undoTagAlias(account: staffAccount, aliasId: 1);
      await staffApi.approveTagImplication(
        account: staffAccount,
        implicationId: 2,
      );
      await staffApi.updateTagImplication(
        account: staffAccount,
        implicationId: 2,
        antecedentName: 'a',
        consequentName: 'b',
      );
      await staffApi.undoTagImplication(
        account: staffAccount,
        implicationId: 2,
      );
      await staffApi.approveBulkUpdateRequest(account: staffAccount, burId: 3);
      await staffApi.updateBulkUpdateRequest(
        account: staffAccount,
        burId: 3,
        script: 'alias a -> b',
      );
      await staffApi.deleteTag(account: staffAccount, tagId: 4);
      await staffApi.correctTag(account: staffAccount, tagId: 4);
      expect(adapter.requests.last.formFields['commit'], 'Fix');

      final dnp = await staffApi.createAvoidPosting(
        account: staffAccount,
        artistName: 'private_artist',
        details: 'Artist requested full DNP',
      );
      expect(dnp.id, 33);
      await staffApi.updateAvoidPosting(
        account: staffAccount,
        idOrName: '33',
        details: 'Updated details',
      );
      await staffApi.deleteAvoidPosting(account: staffAccount, idOrName: '33');
      await staffApi.undeleteAvoidPosting(
        account: staffAccount,
        idOrName: '33',
      );
      await staffApi.destroyAvoidPosting(account: staffAccount, idOrName: '33');

      final wl = await staffApi.createUploadWhitelist(
        account: staffAccount,
        domain: r'example\.com',
        path: r'/art/.*',
        allowed: true,
        reason: 'Trusted host',
      );
      expect(wl.id, 51);
      await staffApi.updateUploadWhitelist(
        account: staffAccount,
        whitelistId: 51,
        allowed: false,
      );
      await staffApi.deleteUploadWhitelist(
        account: staffAccount,
        whitelistId: 51,
      );

      final ipBans = await staffApi.fetchIpBans(account: staffAccount);
      expect(ipBans.single.id, 71);
      final newBan = await staffApi.createIpBan(
        account: staffAccount,
        ipAddr: '203.0.113.5',
        reason: 'Abuse',
      );
      expect(newBan.id, 72);
      await staffApi.deleteIpBan(account: staffAccount, ipBanId: 72);

      final emailBl = await staffApi.fetchEmailBlacklists(
        account: staffAccount,
      );
      expect(emailBl.single.domain, 'spam.invalid');
      final newEmail = await staffApi.createEmailBlacklist(
        account: staffAccount,
        domain: 'bad.invalid',
        reason: 'Spam',
      );
      expect(newEmail.id, 82);
      await staffApi.deleteEmailBlacklist(
        account: staffAccount,
        blacklistId: 82,
      );

      final clearedMsg = await staffApi.clearSearchTrendsCache(
        account: staffAccount,
      );
      expect(clearedMsg, 'Done');
      await staffApi.updateSearchTrendsSettings(
        account: staffAccount,
        trendsEnabled: true,
        trendsMinToday: 50,
      );
      expect(
        adapter
            .requests
            .last
            .formFields['search_trend_settings[trends_min_today]'],
        '50',
      );
      final purged = await staffApi.purgeSearchTrend(
        account: staffAccount,
        trendId: 10,
      );
      expect(purged, 14);
      final stBl = await staffApi.fetchSearchTrendBlacklists(
        account: staffAccount,
      );
      expect(stBl.single.tag, 'bad_tag');
      final createdStBl = await staffApi.createSearchTrendBlacklist(
        account: staffAccount,
        tag: 'spam_tag',
        reason: 'Flood',
      );
      expect(createdStBl.id, 2);
      await staffApi.deleteSearchTrendBlacklist(
        account: staffAccount,
        blacklistId: 2,
      );
      final hourlies = await staffApi.fetchSearchTrendHourlies(
        account: staffAccount,
      );
      expect(hourlies.single.count, 312);

      final logs = await staffApi.fetchExceptionLogs(account: staffAccount);
      expect(logs.single.className, 'RuntimeError');
      final ips = await staffApi.fetchStaffIpAddrs(
        account: staffAccount,
        userName: 'tester',
      );
      expect(ips.single.ipAddrs, ['198.51.100.1']);
      final altList = await staffApi.fetchAltList(account: staffAccount);
      expect(altList.single.userIds, [10, 20, 30]);
      await staffApi.adminUpdateUser(
        account: staffAccount,
        userId: 42,
        level: 30,
        canApprovePosts: true,
      );
      expect(adapter.requests.last.formFields['user[level]'], '30');
      expect(
        adapter.requests.last.formFields['user[can_approve_posts]'],
        'true',
      );
      await staffApi.staffUpdateUserBlacklist(
        account: staffAccount,
        userId: 42,
        blacklistedTags: 'gore\nscat',
      );
      final news = await staffApi.createNewsUpdate(
        account: staffAccount,
        message: 'Maintenance window',
      );
      expect(news.id, 55);
      await staffApi.updateNewsUpdate(
        account: staffAccount,
        newsId: 55,
        message: 'Updated window',
      );
      await staffApi.deleteNewsUpdate(account: staffAccount, newsId: 55);
      await staffApi.deleteMascot(account: staffAccount, mascotId: 4);
    });
  });

  group('PostReplacementsQueueScreen', () {
    testWidgets(
      'filters by status and runs Approve, Reject, Promote, Penalty, Transfer, and Admin Delete',
      (tester) async {
        await initDeps();
        await tester.pumpWidget(
          MaterialApp(
            home: PostReplacementsQueueScreen(
              accountRepository: accountRepository,
              apiClient: apiClient,
              permissions: const UserPermissions(
                userId: 7,
                username: 'staff_tester',
                level: 80,
                levelString: 'Admin',
                canApprovePosts: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Pending item renders with before/after metadata.
        expect(find.text('Replacement #301'), findsOneWidget);
        expect(find.text('1200x900 · JPG'), findsOneWidget);
        expect(find.text('2400x1800 · PNG'), findsOneWidget);
        expect(find.text('Replacement #302'), findsNothing);

        // Approve
        await tester.tap(find.byKey(const ValueKey('replacement_approve_301')));
        await tester.pumpAndSettle();
        expect(
          adapter.requests.any(
            (r) =>
                r.method == 'PUT' &&
                r.uri.path == '/post_replacements/301/approve.json',
          ),
          isTrue,
        );

        // Reject
        await tester.tap(find.byKey(const ValueKey('replacement_reject_301')));
        await tester.pumpAndSettle();
        expect(
          adapter.requests.any(
            (r) =>
                r.method == 'PUT' &&
                r.uri.path == '/post_replacements/301/reject.json',
          ),
          isTrue,
        );

        // Promote
        await tester.tap(find.byKey(const ValueKey('replacement_promote_301')));
        await tester.pumpAndSettle();
        expect(
          adapter.requests.any(
            (r) =>
                r.method == 'POST' &&
                r.uri.path == '/post_replacements/301/promote.json',
          ),
          isTrue,
        );

        // Toggle Penalty (scroll slightly so the wrapped action row is clear of the
        // bottom floating dock under the 44dp minimum touch target sizing).
        await tester.drag(find.byType(ListView).first, const Offset(0, -160));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('replacement_penalty_301')));
        await tester.pumpAndSettle();
        expect(
          adapter.requests.any(
            (r) =>
                r.method == 'PUT' &&
                r.uri.path == '/post_replacements/301/toggle_penalize.json',
          ),
          isTrue,
        );

        // Transfer dialog -> new_post_id
        await tester.tap(
          find.byKey(const ValueKey('replacement_transfer_301')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('replacement_transfer_post_id_field')),
          '77777',
        );
        await tester.tap(
          find.byKey(const ValueKey('replacement_transfer_submit_button')),
        );
        await tester.pumpAndSettle();
        expect(
          adapter.requests.any(
            (r) =>
                r.method == 'PUT' &&
                r.uri.path == '/post_replacements/301/transfer.json' &&
                r.formFields['new_post_id'] == '77777',
          ),
          isTrue,
        );

        // Admin Delete (confirmed)
        await tester.tap(find.byKey(const ValueKey('replacement_delete_301')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('replacement_delete_confirm_button')),
        );
        await tester.pumpAndSettle();
        expect(
          adapter.requests.any(
            (r) =>
                r.method == 'DELETE' &&
                r.uri.path == '/post_replacements/301.json',
          ),
          isTrue,
        );

        // Switch to Approved filter chip
        await tester.tap(
          find.byKey(const ValueKey('replacement_status_approved')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Replacement #302'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('replacement_penalized_badge_302')),
          findsOneWidget,
        );
      },
    );

    testWidgets('hides Delete button for non-Admin Approvers', (tester) async {
      await initDeps();
      await tester.pumpWidget(
        MaterialApp(
          home: PostReplacementsQueueScreen(
            accountRepository: accountRepository,
            apiClient: apiClient,
            permissions: const UserPermissions(
              userId: 7,
              username: 'staff_tester',
              level: 60,
              levelString: 'Janitor',
              canApprovePosts: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('replacement_approve_301')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('replacement_delete_301')),
        findsNothing,
      );
    });

    testWidgets('shows clear 403 role message when server denies access', (
      tester,
    ) async {
      await initDeps();
      adapter.forbidReplacements = true;
      await tester.pumpWidget(
        MaterialApp(
          home: PostReplacementsQueueScreen(
            accountRepository: accountRepository,
            apiClient: apiClient,
            permissions: const UserPermissions(
              userId: 7,
              username: 'regular_member',
              level: 20,
              levelString: 'Member',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Access denied (403)'), findsOneWidget);
      expect(
        find.textContaining('does not have Janitor / Approver server'),
        findsOneWidget,
      );
      expect(find.textContaining('Staff Preview Mode'), findsNothing);
    });
  });

  group('AppealsModerationScreen', () {
    testWidgets(
      'filters Unclaimed/Mine/All and executes Claim, Unclaim, and Resolve',
      (tester) async {
        await initDeps();
        await tester.pumpWidget(
          MaterialApp(
            home: AppealsModerationScreen(
              accountRepository: accountRepository,
              apiClient: apiClient,
              permissions: const UserPermissions(
                userId: 7,
                username: 'staff_tester',
                level: 60,
                levelString: 'Janitor',
                canApprovePosts: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Default Unclaimed shows #401 only (hides #402 which is claimed).
        expect(find.text('Appeal #401'), findsOneWidget);
        expect(find.text('Appeal #402'), findsNothing);

        // Claim #401
        await tester.tap(find.byKey(const ValueKey('appeal_claim_401')));
        await tester.pumpAndSettle();
        expect(
          adapter.requests.any(
            (r) =>
                r.method == 'POST' && r.uri.path == '/appeals/401/claim.json',
          ),
          isTrue,
        );

        // Switch to Mine filter chip -> shows #402 and Unclaim button
        await tester.tap(find.byKey(const ValueKey('appeals_filter_mine')));
        await tester.pumpAndSettle();
        expect(find.text('Appeal #402'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('appeal_unclaim_402')));
        await tester.pumpAndSettle();
        expect(
          adapter.requests.any(
            (r) =>
                r.method == 'POST' && r.uri.path == '/appeals/402/unclaim.json',
          ),
          isTrue,
        );

        // Resolve #402 with status=partial, DText response, send_update_dmail=false
        await tester.tap(find.byKey(const ValueKey('appeal_resolve_402')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('appeal_resolve_status_partial')),
        );
        await tester.enterText(
          find.byKey(const ValueKey('appeal_resolve_response_field')),
          'Partially upheld; please re-tag.',
        );
        await tester.tap(
          find.byKey(const ValueKey('appeal_resolve_dmail_switch')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('appeal_resolve_submit_button')),
        );
        await tester.pumpAndSettle();

        final patchReq = adapter.requests.lastWhere(
          (r) => r.method == 'PATCH' && r.uri.path == '/appeals/402.json',
        );
        expect(patchReq.formFields['appeal[status]'], 'partial');
        expect(
          patchReq.formFields['appeal[response]'],
          'Partially upheld; please re-tag.',
        );
        expect(patchReq.formFields['appeal[send_update_dmail]'], 'false');
      },
    );

    testWidgets(
      'shows Edit resolution instead of Resolve for already-resolved appeals',
      (tester) async {
        await initDeps();
        adapter.appeals.add({
          'id': 403,
          'creator_id': 51,
          'creator_name': 'resolved_user',
          'disp_id': '9003',
          'qtype': 'flag',
          'status': 'approved',
          'reason': 'Previously resolved appeal.',
          'response': 'Approved after review.',
          'claimant_id': 7,
          'claimant_name': 'staff_tester',
          'handler_id': 7,
          'accused_id': 51,
          'created_at': '2026-11-20T08:00:00.000Z',
        });

        await tester.pumpWidget(
          MaterialApp(
            home: AppealsModerationScreen(
              accountRepository: accountRepository,
              apiClient: apiClient,
              permissions: const UserPermissions(
                userId: 7,
                username: 'staff_tester',
                level: 60,
                levelString: 'Janitor',
                canApprovePosts: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('appeals_filter_all')));
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('Appeal #403'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        expect(find.text('Edit resolution'), findsOneWidget);
        expect(find.byKey(const ValueKey('appeal_claim_403')), findsNothing);
        expect(find.byKey(const ValueKey('appeal_unclaim_403')), findsNothing);
      },
    );
  });

  group('PostDisapprovalsStrip', () {
    testWidgets(
      'renders preloaded disapprovals with reason, creator, and message',
      (tester) async {
        await initDeps();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: PostDisapprovalsStrip(
                disapprovals: [
                  PostDisapprovalEntry.fromJson(adapter.disapprovals[0]),
                  PostDisapprovalEntry.fromJson(adapter.disapprovals[1]),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('post_disapprovals_strip')),
          findsOneWidget,
        );
        expect(find.text('Disapprovals (2)'), findsOneWidget);
        expect(find.text('Borderline quality'), findsOneWidget);
        expect(find.text('Borderline relevancy'), findsOneWidget);
        expect(find.textContaining('janitor_alex'), findsOneWidget);
        expect(
          find.textContaining('Heavy JPEG compression artifacts'),
          findsOneWidget,
        );
      },
    );

    testWidgets('lazily fetches disapprovals by postId', (tester) async {
      await initDeps();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PostDisapprovalsStrip(
              apiClient: apiClient,
              account: staffAccount,
              postId: 9001,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Disapprovals (2)'), findsOneWidget);
      expect(
        adapter.requests.any(
          (r) =>
              r.uri.path == '/staff/post/disapprovals.json' &&
              r.uri.queryParameters['search[post_id]'] == '9001',
        ),
        isTrue,
      );
    });
  });

  group('showAdvancedPostStaffActionsSheet permission gating & flows', () {
    Future<void> openSheet(
      WidgetTester tester,
      UserPermissions permissions,
    ) async {
      await initDeps();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showAdvancedPostStaffActionsSheet(
                  context,
                  post: _buildSamplePost(),
                  account: staffAccount,
                  apiClient: apiClient,
                  permissions: permissions,
                ),
                child: const Text('Open Sheet'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Sheet'));
      await tester.pumpAndSettle();
    }

    testWidgets('regular Member sees no staff actions', (tester) async {
      await openSheet(
        tester,
        const UserPermissions(level: 20, levelString: 'Member'),
      );
      expect(find.byKey(const ValueKey('staff_action_unflag')), findsNothing);
      expect(
        find.byKey(const ValueKey('staff_action_regen_thumbnails')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('staff_action_update_iqdb')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('staff_action_expunge')), findsNothing);
    });

    testWidgets('Janitor without Approve Posts only sees Janitor actions', (
      tester,
    ) async {
      await openSheet(
        tester,
        const UserPermissions(
          level: 60,
          levelString: 'Janitor',
          canApprovePosts: false,
        ),
      );
      expect(
        find.byKey(const ValueKey('staff_action_regen_thumbnails')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('staff_action_regen_videos')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('staff_action_ai_check')),
        findsOneWidget,
      );

      // Approver & Admin actions hidden
      expect(find.byKey(const ValueKey('staff_action_unflag')), findsNothing);
      expect(
        find.byKey(const ValueKey('staff_action_move_favorites')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('staff_action_reowner')), findsNothing);
      expect(
        find.byKey(const ValueKey('staff_action_update_iqdb')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('staff_action_expunge')), findsNothing);
    });

    testWidgets(
      'Admin sees all actions and Expunge requires double confirmation',
      (tester) async {
        await openSheet(
          tester,
          const UserPermissions(
            level: 80,
            levelString: 'Admin',
            canApprovePosts: true,
          ),
        );

        expect(
          find.byKey(const ValueKey('staff_action_unflag')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('staff_action_move_favorites')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('staff_action_reowner')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('staff_action_update_iqdb')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('staff_action_expunge')),
          findsOneWidget,
        );

        // Tap Expunge Post -> Step 1 dialog
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('staff_action_expunge')),
          150,
        );
        await tester.tap(find.byKey(const ValueKey('staff_action_expunge')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('expunge_step1_dialog')),
          findsOneWidget,
        );
        await tester.enterText(
          find.byKey(const ValueKey('expunge_reason_field')),
          'Legal removal',
        );
        await tester.tap(
          find.byKey(const ValueKey('expunge_step1_continue_button')),
        );
        await tester.pumpAndSettle();

        // Step 2 dialog: final confirm button stays disabled until exact post ID typed
        expect(
          find.byKey(const ValueKey('expunge_step2_dialog')),
          findsOneWidget,
        );
        final finalButtonFinder = find.byKey(
          const ValueKey('expunge_final_confirm_button'),
        );
        expect(
          tester.widget<FilledButton>(finalButtonFinder).onPressed,
          isNull,
        );

        await tester.enterText(
          find.byKey(const ValueKey('expunge_confirm_id_field')),
          '9001',
        );
        await tester.pumpAndSettle();
        expect(
          tester.widget<FilledButton>(finalButtonFinder).onPressed,
          isNotNull,
        );

        await tester.tap(finalButtonFinder);
        await tester.pumpAndSettle();

        final expungeReq = adapter.requests.lastWhere(
          (r) =>
              r.method == 'POST' &&
              r.uri.path == '/staff/post/posts/9001/expunge.json',
        );
        expect(expungeReq.formFields['reason'], 'Legal removal');
      },
    );

    testWidgets(
      'Previous Owners / Reowner dialog fetches owners and submits reowner',
      (tester) async {
        await openSheet(
          tester,
          const UserPermissions(
            level: 60,
            levelString: 'Janitor',
            canApprovePosts: true,
          ),
        );

        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('staff_action_reowner')),
          150,
        );
        await tester.tap(find.byKey(const ValueKey('staff_action_reowner')));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('reowner_dialog')), findsOneWidget);
        expect(find.text('original_uploader (#10)'), findsOneWidget);
        await tester.tap(find.text('original_uploader (#10)'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('reowner_versions_checkbox')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('reowner_submit_button')));
        await tester.pumpAndSettle();

        final reownerReq = adapter.requests.lastWhere(
          (r) =>
              r.method == 'POST' &&
              r.uri.path == '/staff/post/posts/9001/reowner',
        );
        expect(
          reownerReq.formFields['reowner[new_owner]'],
          'original_uploader',
        );
        expect(reownerReq.formFields['reowner[reowner_versions]'], 'true');
      },
    );
  });

  group('Janitor Workbench multi-condition design matrix', () {
    testWidgets(
      'Replacements, Appeals, DisapprovalsStrip, and StaffActionsSheet pass {Light, Dark, AMOLED} x 320x568 @ 2.0x',
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final adapter = _StaffMockAdapter();
        final api = E621ApiClient(
          dio: Dio()..httpClientAdapter = adapter,
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        );
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final accounts = AccountRepository(prefs);
        await accounts.load();
        await accounts.saveAndActivate(
          host: 'e621.net',
          username: 'admin_fox',
          apiKey: 'secret',
        );
        const adminPerms = UserPermissions(
          userId: 1,
          username: 'admin_fox',
          level: 80,
          levelString: 'Admin',
          canApprovePosts: true,
        );
        final detail = PostDetail.fromJson({
          'id': 9001,
          'rating': 's',
          'file': {'width': 1000, 'height': 800, 'ext': 'png', 'size': 100000},
          'preview': {'width': 150, 'height': 120},
          'sample': {'has': false, 'width': 1000, 'height': 800},
          'score': {'up': 10, 'down': 0, 'total': 10},
          'fav_count': 4,
          'is_favorited': false,
          'flags': {'pending': false, 'flagged': false, 'deleted': false},
          'tags': {
            'general': ['fox'],
            'species': <String>[],
            'character': <String>[],
            'copyright': <String>[],
            'artist': <String>[],
            'invalid': <String>[],
            'lore': <String>[],
            'meta': <String>[],
          },
          'relationships': {'parent_id': null, 'children': <int>[]},
        });
        final disapprovals = [
          PostDisapprovalEntry(
            id: 1,
            postId: 9001,
            userId: 42,
            creatorName: 'janitor_fox',
            reason: 'borderline_quality',
            message: 'Compression artifacts visible on lineart.',
            createdAt: DateTime.utc(2026, 11, 20),
          ),
        ];

        final themes = <(String, ThemeData)>[
          ('Light', buildAppTheme(brightness: Brightness.light)),
          ('Dark', buildAppTheme(brightness: Brightness.dark)),
          (
            'AMOLED',
            buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
          ),
        ];

        for (final (themeName, theme) in themes) {
          for (final (screenName, widget) in <(String, Widget)>[
            (
              'PostReplacementsQueueScreen',
              PostReplacementsQueueScreen(
                accountRepository: accounts,
                apiClient: api,
                permissions: adminPerms,
              ),
            ),
            (
              'AppealsModerationScreen',
              AppealsModerationScreen(
                accountRepository: accounts,
                apiClient: api,
                permissions: adminPerms,
              ),
            ),
            (
              'PostDisapprovalsStrip',
              Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(12),
                  child: PostDisapprovalsStrip(disapprovals: disapprovals),
                ),
              ),
            ),
          ]) {
            await tester.pumpWidget(
              MaterialApp(
                key: ValueKey('janitor_matrix_${themeName}_$screenName'),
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
          }

          // Also verify AdvancedPostStaffActionsSheet at 320x568 @ 2.0x.
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('janitor_sheet_matrix_$themeName'),
              theme: theme,
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(320, 568),
                  textScaler: TextScaler.linear(2.0),
                ),
                child: Scaffold(
                  body: Builder(
                    builder: (context) => FilledButton(
                      onPressed: () => showAdvancedPostStaffActionsSheet(
                        context,
                        post: detail,
                        apiClient: api,
                        account: accounts.activeAccount!,
                        permissions: adminPerms,
                      ),
                      child: const Text('Open Staff Sheet'),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Open Staff Sheet'));
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason:
                'AdvancedPostStaffActionsSheet failed under $themeName at 320x568 @ 2.0x',
          );
        }
      },
    );

    testWidgets(
      'PostReplacementsQueueScreen and AppealsModerationScreen route creator and claimant taps via onOpenUserName',
      (tester) async {
        await initDeps();
        final openedUsers = <String>[];

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: PostReplacementsQueueScreen(
              accountRepository: accountRepository,
              apiClient: apiClient,
              permissions: const UserPermissions(
                level: 60,
                levelString: 'Janitor',
                canApprovePosts: true,
              ),
              onOpenUserName: openedUsers.add,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('replacement_creator_301')));
        await tester.pumpAndSettle();
        expect(openedUsers, ['sharp_fox']);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: AppealsModerationScreen(
              accountRepository: accountRepository,
              apiClient: apiClient,
              permissions: const UserPermissions(
                level: 60,
                levelString: 'Janitor',
                canApprovePosts: true,
              ),
              onOpenUserName: openedUsers.add,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Switch to All so both unclaimed and claimed appeals are rendered.
        await tester.tap(find.byKey(const ValueKey('appeals_filter_all')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('appeal_creator_401')));
        await tester.ensureVisible(
          find.byKey(const ValueKey('appeal_claimant_402')),
        );
        await tester.tap(find.byKey(const ValueKey('appeal_claimant_402')));
        await tester.pumpAndSettle();
        expect(
          openedUsers,
          containsAll(['sharp_fox', 'artist_user', 'staff_tester']),
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
