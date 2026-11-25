import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/accounts/site_user_settings.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:flutter_test/flutter_test.dart';

class _CapturingAdapter implements HttpClientAdapter {
  _CapturingAdapter({required this.onFetch});

  final ResponseBody Function(RequestOptions options) onFetch;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return onFetch(options);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('SiteUserSettings parses /users/me.json and computes minimal PATCH diff', () {
    final json = <String, dynamic>{
      'id': 42,
      'name': 'snuffyslime',
      'blacklisted_tags': 'gore\nsnuff',
      'favorite_tags': 'fox wolf',
      'blacklist_users': false,
      'enable_privacy_mode': false,
      'disable_user_dmails': false,
      'receive_email_notifications': true,
      'forum_notification_dot': false,
      'dmail_filter': {'id': 7, 'words': 'spam'},
      'profile_about': 'Hello!',
      'profile_artinfo': 'Commissions closed',
      'avatar_id': 12345,
      'enable_safe_mode': true,
      'comment_threshold': -10,
      'hide_comments': false,
      'show_hidden_comments': false,
      'description_collapsed_initially': false,
      'show_post_statistics': true,
      'default_image_size': 'large',
      'per_page': 75,
      'time_zone': 'UTC',
      'enable_keyboard_navigation': true,
      'enable_auto_complete': true,
      'disable_cropped_thumbnails': false,
      'disable_responsive_mode': false,
      'enable_compact_uploader': false,
      'custom_style': '',
    };

    final initial = SiteUserSettings.fromJson(json);
    expect(initial.id, 42);
    expect(initial.name, 'snuffyslime');
    expect(initial.dmailFilterId, 7);
    expect(initial.dmailFilterWords, 'spam');
    expect(initial.enableAutoComplete, isTrue);

    // Identical settings produce empty diff.
    expect(initial.diffFormFields(initial), isEmpty);

    // Changed settings produce only the changed PATCH fields with exact API names.
    final updated = initial.copyWith(
      blacklistedTags: 'gore\nsnuff\npolitics',
      enablePrivacyMode: true,
      enableAutoComplete: false,
      dmailFilterWords: 'spam, scam',
      clearAvatarId: true,
    );
    final diff = initial.diffFormFields(updated);
    expect(diff, {
      'user[blacklisted_tags]': 'gore\nsnuff\npolitics',
      'user[enable_privacy_mode]': 'true',
      'user[enable_autocomplete]': 'false',
      'user[dmail_filter_attributes][id]': '7',
      'user[dmail_filter_attributes][words]': 'spam, scam',
      'user[avatar_id]': '',
    });
  });

  test('E621ApiClient fetchSiteUserSettings & updateSiteUserSettings enforce auth and send PATCH form fields', () async {
    final adapter = _CapturingAdapter(
      onFetch: (options) {
        if (options.method == 'GET') {
          return ResponseBody.fromString(
            jsonEncode({
              'id': 99,
              'name': 'tester',
              'blacklisted_tags': 'gore',
              'comment_threshold': -10,
              'default_image_size': 'fit',
              'per_page': 100,
              'enable_auto_complete': true,
            }),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        }
        return ResponseBody.fromString('', 204);
      },
    );
    final api = E621ApiClient(
      dio: Dio()..httpClientAdapter = adapter,
      rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
    );

    final anon = SiteAccount(id: 'anon', host: 'https://e926.net');
    expect(
      () => api.fetchSiteUserSettings(account: anon),
      throwsA(isA<ApiException>().having((e) => e.isUnauthorized, '401', true)),
    );

    final signedIn = SiteAccount(
      id: 'user1',
      host: 'https://e926.net',
      username: 'tester',
      apiKey: 'secret',
    );
    final loaded = await api.fetchSiteUserSettings(account: signedIn);
    expect(loaded.id, 99);
    expect(loaded.blacklistedTags, 'gore');
    expect(loaded.defaultImageSize, 'fit');

    await api.updateSiteUserSettings(
      account: signedIn,
      userId: loaded.id,
      fields: {'user[blacklisted_tags]': 'gore\nsnuff'},
    );
    expect(adapter.requests.last.method, 'PATCH');
    expect(
      adapter.requests.last.uri.toString(),
      'https://e926.net/users/99.json',
    );
    expect(adapter.requests.last.data, {
      'user[blacklisted_tags]': 'gore\nsnuff',
    });
  });
}
