import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/social/user_profile_api.dart';
import 'package:e305/ui/social/avatar_cropper_sheet.dart';
import 'package:e305/ui/social/user_profile_screen.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/expressive_ui.dart';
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

class _UserProfileMockAdapter implements HttpClientAdapter {
  final List<_RecordedRequest> requests = [];

  Map<String, dynamic> userJson = {
    'id': 4201,
    'name': 'maple_fox',
    'level': 30,
    'level_string': 'Privileged',
    'created_at': '2021-04-15T12:00:00.000Z',
    'is_banned': false,
    'is_verified': true,
    'can_approve_posts': false,
    'can_upload_free': true,
    'avatar_id': 9001,
    'has_cropped_avatar': true,
    'profile_about': 'Hello! I draw [b]cozy woodland foxes[/b] and landscapes.',
    'profile_artinfo': 'Commissions are [b]OPEN[/b] — see [[commission_info]].',
    'post_upload_count': 48,
    'post_update_count': 312,
    'note_update_count': 19,
    'favorite_count': 1250,
    'comment_count': 87,
    'forum_post_count': 64,
    'wiki_page_version_count': 23,
    'artist_version_count': 11,
    'pool_version_count': 9,
    'flag_count': 4,
    'positive_feedback_count': 5,
    'neutral_feedback_count': 1,
    'negative_feedback_count': 1,
    'upload_slots': 12,
    'base_upload_limit': 10,
    'favorite_limit': 100000,
    'tag_query_limit': 40,
    'remaining_api_limit': 199,
    'has_mail': true,
    'forum_notification_dot': false,
  };

  List<Map<String, dynamic>> feedbacksJson = [
    {
      'id': 101,
      'user_id': 4201,
      'creator_id': 77,
      'creator_name': 'mod_otter',
      'category': 'positive',
      'body': 'Helpful and accurate artist tagging!',
      'is_deleted': false,
      'created_at': '2025-02-01T10:00:00.000Z',
      'updated_at': '2025-02-01T10:00:00.000Z',
    },
    {
      'id': 102,
      'user_id': 4201,
      'creator_id': 88,
      'creator_name': 'janitor_lynx',
      'category': 'neutral',
      'body': 'Reminder to include direct source URLs.',
      'is_deleted': false,
      'created_at': '2025-01-20T08:00:00.000Z',
      'updated_at': '2025-01-20T08:00:00.000Z',
    },
    {
      'id': 103,
      'user_id': 4201,
      'creator_id': 99,
      'creator_name': 'admin_wolf',
      'category': 'negative',
      'body': 'Uploaded duplicate artwork without checking IQDB.',
      'is_deleted': false,
      'created_at': '2024-11-10T15:30:00.000Z',
      'updated_at': '2024-11-10T15:30:00.000Z',
    },
  ];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final method = options.method.toUpperCase();
    final path = options.uri.path;
    final query = Map<String, dynamic>.from(options.queryParameters);
    requests.add(
      _RecordedRequest(
        method: method,
        path: path,
        queryParameters: query,
        data: options.data,
      ),
    );

    if (method == 'PATCH' && path.endsWith('/maintenance/user/avatar.json')) {
      return ResponseBody.fromString(
        '',
        302,
        headers: {
          Headers.contentTypeHeader: ['text/html'],
          'location': ['/users/4201'],
        },
      );
    }

    if (method == 'POST' && path.endsWith('/maintenance/user/count_fixes.json')) {
      return ResponseBody.fromString(
        '',
        302,
        headers: {
          Headers.contentTypeHeader: ['text/html'],
          'location': ['/users/4201'],
        },
      );
    }

    if (method == 'PATCH' && RegExp(r'/users/[^/]+\.json$').hasMatch(path)) {
      return ResponseBody.fromString(
        '',
        204,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }

    if (path.endsWith('/users/me.json')) {
      return _jsonResponse(userJson);
    }

    if (path.endsWith('/users/avatar_menu.json')) {
      return _jsonResponse({
        'has_uploads': true,
        'has_favorites': true,
        'has_sets': false,
        'has_comments': true,
        'has_forums': false,
      });
    }

    if (path.endsWith('/users/upload_tags.json')) {
      return _jsonResponse({
        'upload_tags': 'digital_media_(artwork)\nfox solo rating:s',
        'recent_tags': ['forest', 'autumn', 'fox'],
      });
    }

    if (RegExp(r'/users/[^/]+\.json$').hasMatch(path)) {
      return _jsonResponse(userJson);
    }

    if (path.endsWith('/user_feedbacks.json')) {
      final category = query['search[category]'] as String?;
      final filtered = category == null || category.isEmpty
          ? feedbacksJson
          : feedbacksJson.where((f) => f['category'] == category).toList();
      return _jsonResponse(filtered);
    }

    if (path.endsWith('/posts.json')) {
      final tags = (query['tags'] as String?) ?? '';
      if (tags.startsWith('id:')) {
        return _jsonResponse([
          {
            'id': 9001,
            'file_ext': 'png',
            'width': 1600,
            'height': 1000,
            'preview_url': 'https://static1.e926.net/data/preview/9001.jpg',
            'sample_url': 'https://static1.e926.net/data/sample/9001.jpg',
            'file_url': 'https://static1.e926.net/data/9001.png',
            'score': 42,
            'fav_count': 18,
            'is_favorited': false,
            'rating': 's',
          },
        ]);
      }
      if (tags.startsWith('user:')) {
        return _jsonResponse([
          {
            'id': 5001,
            'file_ext': 'png',
            'width': 1200,
            'height': 900,
            'preview_url': 'https://static1.e926.net/data/preview/5001.jpg',
            'score': 75,
            'fav_count': 30,
            'is_favorited': false,
            'rating': 's',
          },
        ]);
      }
      if (tags.startsWith('fav:')) {
        return _jsonResponse([
          {
            'id': 6001,
            'file_ext': 'jpg',
            'width': 800,
            'height': 800,
            'preview_url': 'https://static1.e926.net/data/preview/6001.jpg',
            'score': 120,
            'fav_count': 65,
            'is_favorited': true,
            'rating': 's',
          },
        ]);
      }
      return _jsonResponse(const <Object>[]);
    }

    return _jsonResponse(const <Object>[]);
  }

  ResponseBody _jsonResponse(Object payload) {
    return ResponseBody.fromString(
      jsonEncode(payload),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

E621ApiClient _makeClient(_UserProfileMockAdapter adapter) {
  final dio = Dio()..httpClientAdapter = adapter;
  return E621ApiClient(
    dio: dio,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
    retryDelay: Duration.zero,
  );
}

SiteAccount _signedInAccount({String username = 'maple_fox'}) {
  return SiteAccount(
    id: 'acc_1',
    host: 'https://e926.net',
    username: username,
    apiKey: 'secret_api_key',
  );
}

void main() {
  group('UserProfileApi & Models', () {
    test('parses FullCurrentUser fields accurately', () async {
      final adapter = _UserProfileMockAdapter();
      final api = UserProfileApi(_makeClient(adapter));
      final profile = await api.fetchCurrentUserSummary(
        account: _signedInAccount(),
      );

      expect(profile.id, 4201);
      expect(profile.name, 'maple_fox');
      expect(profile.level, 30);
      expect(profile.levelString, 'Privileged');
      expect(profile.isVerified, isTrue);
      expect(profile.isBanned, isFalse);
      expect(profile.canUploadFree, isTrue);
      expect(profile.avatarId, 9001);
      expect(profile.hasCroppedAvatar, isTrue);
      expect(profile.postUploadCount, 48);
      expect(profile.postUpdateCount, 312);
      expect(profile.noteUpdateCount, 19);
      expect(profile.favoriteCount, 1250);
      expect(profile.commentCount, 87);
      expect(profile.forumPostCount, 64);
      expect(profile.wikiPageVersionCount, 23);
      expect(profile.artistVersionCount, 11);
      expect(profile.poolVersionCount, 9);
      expect(profile.flagCount, 4);
      expect(profile.positiveFeedbackCount, 5);
      expect(profile.neutralFeedbackCount, 1);
      expect(profile.negativeFeedbackCount, 1);
      expect(profile.totalFeedbackCount, 7);
      expect(profile.uploadSlots, 12);
      expect(profile.baseUploadLimit, 10);
      expect(profile.favoriteLimit, 100000);
      expect(profile.tagQueryLimit, 40);
      expect(profile.remainingApiLimit, 199);
      expect(profile.hasMail, isTrue);
      expect(profile.forumNotificationDot, isFalse);
      expect(profile.isCurrentUserPayload, isTrue);
    });

    test('parses UserUploadTagsPreset from both String and List forms', () async {
      final adapter = _UserProfileMockAdapter();
      final api = UserProfileApi(_makeClient(adapter));
      final preset = await api.fetchUploadTags(account: _signedInAccount());

      expect(preset.uploadTags, ['digital_media_(artwork)', 'fox', 'solo', 'rating:s']);
      expect(preset.recentTags, ['forest', 'autumn', 'fox']);
      expect(preset.isEmpty, isFalse);

      final deduped = UserUploadTagsPreset.fromJson({
        'upload_tags': 'fox   wolf\nfox ',
        'recent_tags': ['canine', 'canine', '  solo '],
      });
      expect(deduped.uploadTags, ['fox', 'wolf']);
      expect(deduped.recentTags, ['canine', 'solo']);
    });

    test('fetches UserAvatarMenuFlags from /users/avatar_menu.json', () async {
      final adapter = _UserProfileMockAdapter();
      final api = UserProfileApi(_makeClient(adapter));
      final flags = await api.fetchAvatarMenu(account: _signedInAccount());

      expect(flags.hasUploads, isTrue);
      expect(flags.hasFavorites, isTrue);
      expect(flags.hasSets, isFalse);
      expect(flags.hasComments, isTrue);
      expect(flags.hasForums, isFalse);
    });

    test('cropAvatar sends PATCH /maintenance/user/avatar.json and accepts 302', () async {
      final adapter = _UserProfileMockAdapter();
      final api = UserProfileApi(_makeClient(adapter));
      await api.cropAvatar(
        account: _signedInAccount(),
        cropX: 120,
        cropY: 40,
        cropW: 600,
      );

      final req = adapter.requests.single;
      expect(req.method, 'PATCH');
      expect(req.path, '/maintenance/user/avatar.json');
      expect(req.data, {
        'avatar_crop_x': 120,
        'avatar_crop_y': 40,
        'avatar_crop_w': 600,
      });
    });

    test('fixUserCounts sends POST /maintenance/user/count_fixes.json and accepts 302', () async {
      final adapter = _UserProfileMockAdapter();
      final api = UserProfileApi(_makeClient(adapter));
      await api.fixUserCounts(account: _signedInAccount());

      final req = adapter.requests.single;
      expect(req.method, 'POST');
      expect(req.path, '/maintenance/user/count_fixes.json');
    });

    test('AvatarCropGeometry computes exact centered, panned, and zoomed pixels', () {
      final initial = AvatarCropGeometry.centered(
        imageWidth: 1600,
        imageHeight: 1000,
      );
      expect(initial.toPixelCrop(), (cropX: 300, cropY: 0, cropW: 1000));

      final zoomed = initial.withZoom(2.0);
      expect(zoomed.toPixelCrop(), (cropX: 550, cropY: 250, cropW: 500));

      final pannedFarRight = zoomed.translatedBy(5000, -5000);
      expect(pannedFarRight.toPixelCrop(), (cropX: 1100, cropY: 0, cropW: 500));
    });
  });

  group('UserProfileScreen & AvatarCropperSheet widgets', () {
    testWidgets(
      'renders full profile hero, About & Art DText, Activity stats & carousels, and Feedbacks filtering',
      (tester) async {
        final adapter = _UserProfileMockAdapter();
        final apiClient = _makeClient(adapter);
        final openedSearches = <String>[];
        final openedPosts = <int>[];

        await tester.pumpWidget(
          MaterialApp(
            home: UserProfileScreen(
              idOrName: 'maple_fox',
              account: _signedInAccount(),
              apiClient: apiClient,
              onSearchTagQuery: openedSearches.add,
              onOpenPost: openedPosts.add,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Hero header card & badges
        expect(find.byKey(const ValueKey('user_profile_hero_card')), findsOneWidget);
        expect(find.text('maple_fox'), findsWidgets);
        expect(find.text('Privileged'), findsOneWidget);
        expect(find.text('Verified'), findsOneWidget);
        expect(find.text('+5'), findsOneWidget);
        expect(find.text('=1'), findsOneWidget);
        expect(find.text('-1'), findsOneWidget);

        // Quick action buttons (own profile includes Fix my counts & Crop avatar)
        expect(find.byKey(const ValueKey('user_profile_uploads_button')), findsOneWidget);
        expect(find.byKey(const ValueKey('user_profile_favorites_button')), findsOneWidget);
        expect(find.byKey(const ValueKey('user_profile_fix_counts_button')), findsOneWidget);
        expect(find.byKey(const ValueKey('user_profile_crop_avatar_button')), findsOneWidget);

        // Quick action search callbacks
        await tester.tap(find.byKey(const ValueKey('user_profile_uploads_button')));
        expect(openedSearches, ['user:maple_fox']);

        // About & Art tab content rendered via DTextView
        expect(find.text('About Me'), findsOneWidget);
        expect(find.text('Commission & Art Info'), findsOneWidget);
        expect(find.textContaining('cozy woodland foxes', findRichText: true), findsOneWidget);
        expect(find.textContaining('Commissions are', findRichText: true), findsOneWidget);

        // Switch to Activity & Stats tab
        await tester.tap(find.text('Activity & Stats'));
        await tester.pumpAndSettle();

        expect(find.text('Post Edits'), findsOneWidget);
        expect(find.text('312'), findsOneWidget);

        // Scroll down inside Activity tab to verify limits and post carousels
        final activityList = find.byKey(const ValueKey('user_profile_activity_tab'));
        await tester.drag(activityList, const Offset(0, -500));
        await tester.pumpAndSettle();

        expect(find.text('Upload Slots'), findsOneWidget);
        expect(find.text('Favorite Limit'), findsOneWidget);
        expect(find.text('100,000'), findsOneWidget);

        await tester.drag(activityList, const Offset(0, -500));
        await tester.pumpAndSettle();

        expect(find.text('Recent Uploads'), findsOneWidget);
        expect(find.text('Recent Favorites'), findsOneWidget);

        // Tap carousel item -> triggers onOpenPost
        final uploadCard = find.byKey(const ValueKey('profile_carousel_post_5001'));
        await tester.ensureVisible(uploadCard);
        await tester.tap(uploadCard);
        expect(openedPosts, [5001]);

        // Scroll back to top and tap feedback standing pill -> switches to Feedbacks tab
        await tester.drag(activityList, const Offset(0, 900));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('user_profile_feedback_standing_pill')),
        );
        await tester.pumpAndSettle();

        final feedbacksList = find.byKey(
          const ValueKey('user_profile_feedbacks_tab'),
        );
        expect(find.byKey(const ValueKey('user_feedback_card_101')), findsOneWidget);
        await tester.drag(feedbacksList, const Offset(0, -350));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('user_feedback_card_102')), findsOneWidget);
        expect(find.byKey(const ValueKey('user_feedback_card_103')), findsOneWidget);

        // Scroll back up to filter chips and filter by Positive
        await tester.drag(feedbacksList, const Offset(0, 400));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('feedback_filter_positive')));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('user_feedback_card_101')), findsOneWidget);
        expect(find.byKey(const ValueKey('user_feedback_card_102')), findsNothing);
        expect(find.byKey(const ValueKey('user_feedback_card_103')), findsNothing);
        expect(
          adapter.requests.any(
            (r) =>
                r.path == '/user_feedbacks.json' &&
                r.queryParameters['search[category]'] == 'positive',
          ),
          isTrue,
        );

        // Filter feedbacks by Negative
        await tester.tap(find.byKey(const ValueKey('feedback_filter_negative')));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('user_feedback_card_101')), findsNothing);
        expect(find.byKey(const ValueKey('user_feedback_card_103')), findsOneWidget);
      },
    );

    testWidgets(
      'Fix my counts and Crop avatar sheet submit exact PATCH/POST mutations',
      (tester) async {
        final adapter = _UserProfileMockAdapter();
        final apiClient = _makeClient(adapter);

        await tester.pumpWidget(
          MaterialApp(
            home: UserProfileScreen(
              idOrName: 'maple_fox',
              account: _signedInAccount(),
              apiClient: apiClient,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap Fix my counts
        await tester.tap(find.byKey(const ValueKey('user_profile_fix_counts_button')));
        await tester.pumpAndSettle();

        expect(
          adapter.requests.any(
            (r) =>
                r.method == 'POST' &&
                r.path == '/maintenance/user/count_fixes.json',
          ),
          isTrue,
        );

        // Open visual avatar cropper sheet
        await tester.tap(find.byKey(const ValueKey('user_profile_crop_avatar_button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('avatar_cropper_sheet')), findsOneWidget);
        expect(find.byKey(const ValueKey('avatar_cropper_live_preview')), findsOneWidget);

        // Default centered crop on 1600x1000 image is x=300, y=0, w=1000
        expect(find.text('X 300'), findsOneWidget);
        expect(find.text('1000 × 1000 px'), findsOneWidget);

        // Save avatar crop
        final saveBtn = find.byKey(const ValueKey('avatar_cropper_save_button'));
        await tester.ensureVisible(saveBtn);
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();

        final patchUser = adapter.requests.where(
          (r) => r.method == 'PATCH' && r.path == '/users/4201.json',
        );
        expect(patchUser.length, 1);
        expect(patchUser.single.data, {'user[avatar_id]': 9001});

        final patchCrop = adapter.requests.where(
          (r) => r.method == 'PATCH' && r.path == '/maintenance/user/avatar.json',
        );
        expect(patchCrop.length, 1);
        expect(patchCrop.single.data, {
          'avatar_crop_x': 300,
          'avatar_crop_y': 0,
          'avatar_crop_w': 1000,
        });
      },
    );

    testWidgets(
      'hides self-only actions when viewing another user and shows Banned badge',
      (tester) async {
        final adapter = _UserProfileMockAdapter()
          ..userJson = {
            'id': 7777,
            'name': 'other_user',
            'level': 10,
            'level_string': 'Blocked',
            'is_banned': true,
            'is_verified': false,
            'avatar_id': null,
            'has_cropped_avatar': false,
            'profile_about': '',
            'profile_artinfo': '',
            'post_upload_count': 2,
            'post_update_count': 5,
            'note_update_count': 0,
            'favorite_count': 10,
            'comment_count': 3,
            'forum_post_count': 1,
            'wiki_page_version_count': 0,
            'artist_version_count': 0,
            'pool_version_count': 0,
            'flag_count': 0,
            'positive_feedback_count': 0,
            'neutral_feedback_count': 0,
            'negative_feedback_count': 2,
            'upload_slots': 0,
            'base_upload_limit': 10,
          };

        await tester.pumpWidget(
          MaterialApp(
            home: UserProfileScreen(
              idOrName: 'other_user',
              account: _signedInAccount(username: 'viewer_fox'),
              apiClient: _makeClient(adapter),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('user_profile_banned_chip')), findsOneWidget);
        expect(find.byKey(const ValueKey('user_profile_fix_counts_button')), findsNothing);
        expect(find.byKey(const ValueKey('user_profile_crop_avatar_button')), findsNothing);
      },
    );

    testWidgets(
      'Feedback summary row spans full hero card width, uses semantic pills, taps to Feedbacks tab, and passes Light/Dark/AMOLED x 320x568 x 2.0x',
      (tester) async {
        addTearDown(tester.view.reset);

        final themes = [
          ('Light', buildAppTheme(brightness: Brightness.light)),
          ('Dark', buildAppTheme(brightness: Brightness.dark)),
          ('AMOLED', buildAppTheme(brightness: Brightness.dark, useAmoledDark: true)),
        ];

        for (final (themeName, theme) in themes) {
          for (final (size, scale) in const [
            (Size(412, 915), 1.0),
            (Size(320, 568), 2.0),
          ]) {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1.0;

            final adapter = _UserProfileMockAdapter();
            final label = '$themeName ${size.width.toInt()}x${size.height.toInt()}@${scale}x';

            await tester.pumpWidget(
              MaterialApp(
                key: ValueKey(label),
                theme: theme,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: child!,
                ),
                home: UserProfileScreen(
                  idOrName: 'maple_fox',
                  account: _signedInAccount(),
                  apiClient: _makeClient(adapter),
                ),
              ),
            );
            await tester.pumpAndSettle();

            expect(tester.takeException(), isNull, reason: label);

            final heroCard = find.byKey(const ValueKey('user_profile_hero_card'));
            final feedbackRow = find.byKey(
              const ValueKey('user_profile_feedback_standing_pill'),
            );
            expect(heroCard, findsOneWidget, reason: label);
            expect(feedbackRow, findsOneWidget, reason: label);

            final heroRect = tester.getRect(heroCard);
            final rowRect = tester.getRect(feedbackRow);
            // Full-width inside 16dp card padding (<= 34dp total horizontal inset + border).
            expect(
              rowRect.width,
              greaterThanOrEqualTo(heroRect.width - 36.0),
              reason: '$label: Feedback row should span full inner card width',
            );
            expect(
              rowRect.height,
              greaterThanOrEqualTo(44.0),
              reason: '$label: Feedback row tap height >= 44dp',
            );

            expect(
              find.descendant(
                of: feedbackRow,
                matching: find.byIcon(Icons.rate_review_outlined),
              ),
              findsOneWidget,
              reason: label,
            );
            expect(
              find.descendant(of: feedbackRow, matching: find.text('Feedback')),
              findsOneWidget,
              reason: label,
            );
            expect(
              find.descendant(
                of: feedbackRow,
                matching: find.byIcon(Icons.chevron_right_rounded),
              ),
              findsOneWidget,
              reason: label,
            );
            expect(
              find.descendant(
                of: feedbackRow,
                matching: find.byType(AppStatusPill),
              ),
              findsNWidgets(3),
              reason: label,
            );

            // Tapping the Feedback summary row switches cleanly to the Feedbacks tab.
            await tester.ensureVisible(feedbackRow);
            await tester.pumpAndSettle();
            await tester.tap(feedbackRow);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: '$label after tap');
            // On 320x568 @ 2.0x the hero header fills the viewport height, so
            // scroll the NestedScrollView down to reveal the active TabBarView.
            if (find.byKey(const ValueKey('user_profile_feedbacks_tab')).evaluate().isEmpty) {
              await tester.drag(
                find.byType(NestedScrollView),
                const Offset(0, -400),
              );
              await tester.pumpAndSettle();
            }
            expect(
              find.byKey(const ValueKey('user_profile_feedbacks_tab')),
              findsOneWidget,
              reason: '$label: tapping Feedback row switches to Feedbacks tab',
            );
          }
        }
      },
    );
  });
}
