import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/cache/image_cache_service.dart';
import 'package:e305/data/social/community_interactions_api.dart';
import 'package:e305/data/social/tickets_news_mascots_api.dart';
import 'package:e305/ui/social/avatar_cropper_sheet.dart';
import 'package:e305/ui/social/blip_thread_sheet.dart';
import 'package:e305/ui/social/dmail_filter_sheet.dart';
import 'package:e305/ui/social/news_and_mascots_screens.dart';
import 'package:e305/ui/social/tickets_screen.dart';
import 'package:e305/ui/social/user_profile_screen.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/bottom_chrome.dart';
import 'package:e305/ui/widgets/expressive_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

final Uint8List _kTransparentPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

ThemeData _themeFor(String mode) {
  return switch (mode) {
    'light' => buildAppTheme(brightness: Brightness.light),
    'dark' => buildAppTheme(brightness: Brightness.dark),
    'amoled' => buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
    _ => throw ArgumentError('Unknown theme mode: $mode'),
  };
}

void _configureViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  tester.view.viewInsets = FakeViewPadding.zero;
  tester.view.displayFeatures = const [];
  addTearDown(tester.view.reset);
}

Rect _configureFoldable(WidgetTester tester, {double hingeWidth = 24.0}) {
  const physicalSize = Size(2076, 2152);
  const dpr = 2.4375;
  final logicalWidth = physicalSize.width / dpr;
  final logicalHeight = physicalSize.height / dpr;
  final hingeBounds = Rect.fromLTWH(
    (logicalWidth - hingeWidth) / 2,
    0,
    hingeWidth,
    logicalHeight,
  );
  tester.view.physicalSize = physicalSize;
  tester.view.devicePixelRatio = dpr;
  tester.view.viewInsets = FakeViewPadding.zero;
  tester.view.displayFeatures = [
    DisplayFeature(
      bounds: hingeBounds,
      type: DisplayFeatureType.hinge,
      state: DisplayFeatureState.postureFlat,
    ),
  ];
  addTearDown(tester.view.reset);
  return hingeBounds;
}

void _expectDesignAuditClean(WidgetTester tester, {required String label}) {
  expect(tester.takeException(), isNull, reason: 'Exception in $label');
  expect(
    find.byType(ElevatedButton),
    findsNothing,
    reason: 'ElevatedButton in $label',
  );

  for (final tile in tester.widgetList<ListTile>(find.byType(ListTile))) {
    expect(tile.dense, isNot(isTrue), reason: 'dense ListTile in $label');
  }
  for (final tile in tester.widgetList<SwitchListTile>(
    find.byType(SwitchListTile),
  )) {
    expect(tile.dense, isNot(isTrue), reason: 'dense SwitchListTile in $label');
  }
  for (final tile in tester.widgetList<CheckboxListTile>(
    find.byType(CheckboxListTile),
  )) {
    expect(
      tile.dense,
      isNot(isTrue),
      reason: 'dense CheckboxListTile in $label',
    );
  }

  for (final element in find.byType(FittedBox).evaluate()) {
    final fitted = element.widget as FittedBox;
    if (fitted.fit == BoxFit.scaleDown) {
      final hasTextDescendant = find
          .descendant(
            of: find.byElementPredicate((e) => e == element),
            matching: find.byType(Text),
          )
          .evaluate()
          .isNotEmpty;
      expect(
        hasTextDescendant,
        isFalse,
        reason: 'FittedBox(BoxFit.scaleDown) wrapping Text in $label',
      );
    }
  }

  for (final text in tester.widgetList<Text>(find.byType(Text))) {
    final fontSize = text.style?.fontSize;
    if (fontSize != null) {
      expect(
        fontSize,
        greaterThanOrEqualTo(11.0),
        reason: 'Text "${text.data}" has fontSize $fontSize < 11 in $label',
      );
    }
  }
}

void _expectActionPillUniform(
  WidgetTester tester, {
  required String label,
  required double textScale,
}) {
  final pillFinder = find.byType(AppActionPill);
  expect(pillFinder, findsOneWidget, reason: 'Missing AppActionPill in $label');
  final pillSize = tester.getSize(pillFinder);
  expect(
    pillSize.height,
    greaterThanOrEqualTo(kBottomChromePillHeight),
    reason: label,
  );

  final buttonFinder = find.descendant(
    of: pillFinder,
    matching: find.byType(IconButton),
  );
  expect(
    buttonFinder,
    findsWidgets,
    reason: 'No IconButtons in AppActionPill in $label',
  );

  for (final element in buttonFinder.evaluate()) {
    final button = element.widget as IconButton;
    expect(
      button.visualDensity,
      isNot(VisualDensity.compact),
      reason: 'Compact IconButton in AppActionPill in $label',
    );
    final box = element.renderObject! as RenderBox;
    expect(
      box.size.width,
      greaterThanOrEqualTo(kBottomChromeIconButtonSize),
      reason: label,
    );
    if (textScale <= 1.01) {
      expect(
        box.size.height,
        closeTo(kBottomChromeIconButtonSize, 0.5),
        reason: label,
      );
    } else {
      expect(
        box.size.height,
        greaterThanOrEqualTo(kBottomChromeIconButtonSize),
        reason: label,
      );
    }
  }
}

void _expectMinTapTarget(
  WidgetTester tester,
  Finder finder, {
  required String reason,
}) {
  expect(finder, findsOneWidget, reason: reason);
  final size = tester.getSize(finder);
  expect(
    size.width,
    greaterThanOrEqualTo(44.0),
    reason: '$reason width=${size.width}',
  );
  expect(
    size.height,
    greaterThanOrEqualTo(44.0),
    reason: '$reason height=${size.height}',
  );
}

double _wcagContrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final lighter = la > lb ? la : lb;
  final darker = la > lb ? lb : la;
  return (lighter + 0.05) / (darker + 0.05);
}

class _SocialMatrixHttpAdapter implements HttpClientAdapter {
  bool forbidUnfilteredTickets = false;
  bool failProfile = false;
  List<Map<String, dynamic>>? customMascots;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final method = options.method.toUpperCase();
    final path = options.uri.path;
    final qp = options.uri.queryParameters;

    if (path.endsWith('/tickets.json')) {
      final creator = qp['search[creator_name]'];
      if (forbidUnfilteredTickets && (creator == null || creator.isEmpty)) {
        return _json({
          'success': false,
          'message': 'Access Denied',
        }, status: 403);
      }
      final allTickets = [
        {
          'id': 101,
          'creator_id': 7,
          'creator_name': 'tester',
          'accused_id': 42,
          'claimant_id': 9,
          'qtype': 'post',
          'disp_id': 12345,
          'status': 'approved',
          'reason': 'Stripped valid artist tags on post #12345.',
          'response': 'Tags restored and user warned.',
          'report_reason': 'tagging_abuse',
          'created_at': '2026-10-12T14:30:00.000Z',
          'updated_at': '2026-10-12T16:00:00.000Z',
        },
        {
          'id': 102,
          'creator_id': 88,
          'creator_name': 'other_member_with_long_name',
          'accused_id': 99,
          'claimant_id': 11,
          'qtype': 'comment',
          'disp_id': 456,
          'status': 'partial',
          'reason': 'Harassing comment directed at uploader.',
          'response': 'Comment hidden.',
          'report_reason': 'harassment',
          'created_at': '2026-10-14T09:15:00.000Z',
          'updated_at': '2026-10-14T09:15:00.000Z',
        },
      ];
      return _json(
        creator != null && creator.isNotEmpty
            ? allTickets.where((t) => t['creator_name'] == creator).toList()
            : allTickets,
      );
    }

    if (path.endsWith('/news_updates.json')) {
      return _json([
        {
          'id': 502,
          'creator_id': 1,
          'creator_name': 'admin_fox_long_username',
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
      ]);
    }

    if (path.endsWith('/mascots.json')) {
      if (customMascots != null) {
        return _json(customMascots!);
      }
      return _json([
        {
          'id': 1,
          'creator_id': 1,
          'display_name': 'Esix Autumn Festival Edition',
          'md5': 'abc123',
          'file_ext': 'png',
          'background_color': '#012e56',
          'artist_url': 'https://e621.net/artists/esix_artist',
          'artist_name': 'esix_artist_long_name',
          'active': false,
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
          'background_color': '#d9ecff',
          'artist_url': 'https://e621.net/artists/night_drawer',
          'artist_name': 'night_drawer',
          'active': true,
          'available_on': ['e621.net'],
          'url_path': '/images/mascots/midnight.png',
          'created_at': '2025-10-31T00:00:00.000Z',
          'updated_at': '2025-10-31T00:00:00.000Z',
        },
      ]);
    }

    if (RegExp(r'/users/[^/]+\.json$').hasMatch(path)) {
      if (failProfile) {
        return _json({
          'success': false,
          'message': 'Server Error',
        }, status: 500);
      }
      return _json({
        'id': 4201,
        'name': 'maple_fox_very_long_username',
        'level': 30,
        'level_string': 'Privileged',
        'created_at': '2021-04-15T12:00:00.000Z',
        'is_banned': false,
        'is_verified': true,
        'can_approve_posts': true,
        'can_upload_free': true,
        'avatar_id': 9001,
        'has_cropped_avatar': true,
        'profile_about':
            'Hello! I draw [b]cozy woodland foxes[/b] and landscapes.',
        'profile_artinfo': 'Commissions are [b]OPEN[/b].',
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
        'positive_feedback_count': 125,
        'neutral_feedback_count': 14,
        'negative_feedback_count': 3,
        'upload_slots': 12,
        'base_upload_limit': 10,
        'favorite_limit': 100000,
        'tag_query_limit': 40,
        'remaining_api_limit': 199,
      });
    }

    if (path.endsWith('/user_feedbacks.json')) {
      return _json([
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
          'creator_id': 99,
          'creator_name': 'admin_wolf',
          'category': 'negative',
          'body': 'Deleted duplicate warning.',
          'is_deleted': true,
          'created_at': '2024-11-10T15:30:00.000Z',
          'updated_at': '2024-11-10T15:30:00.000Z',
        },
      ]);
    }

    if (path.endsWith('/posts.json')) {
      final tags = qp['tags'] ?? '';
      if (tags.startsWith('id:')) {
        return _json([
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
      return _json([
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

    if (path.endsWith('/blips/99.json')) {
      return _json({
        'id': 99,
        'creator_id': 10,
        'creator_name': 'parent_fox',
        'body': 'Anyone drawing foxes tonight?',
        'created_at': '2026-11-22T06:50:00.000Z',
      });
    }

    if (path.endsWith('/blips.json')) {
      if (method == 'POST') {
        return _json({
          'id': 102,
          'creator_id': 7,
          'creator_name': 'tester',
          'body': 'Reply sent',
          'response_to': 100,
          'created_at': '2026-11-22T07:02:00.000Z',
        });
      }
      return _json([
        {
          'id': 101,
          'creator_id': 20,
          'creator_name': 'friend_wolf',
          'body': 'Count me in!',
          'response_to': 100,
          'created_at': '2026-11-22T07:01:00.000Z',
        },
      ]);
    }

    if (method == 'PATCH' &&
        path.endsWith('/maintenance/user/dmail_filter.json')) {
      return _json({'words': 'raffle noisy_bot'});
    }

    return _json(const <Object>[]);
  }

  ResponseBody _json(Object payload, {int status = 200}) {
    return ResponseBody.fromString(
      jsonEncode(payload),
      status,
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
    SiteAccount account,
    E621ApiClient apiClient,
    _SocialMatrixHttpAdapter adapter,
    ImageCacheService imageCache,
  })
>
_buildMatrixDeps() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final accountRepo = AccountRepository(prefs);
  await accountRepo.load();
  await accountRepo.saveAndActivate(
    host: 'https://e926.net',
    username: 'tester',
    apiKey: 'secret_key',
  );
  final adapter = _SocialMatrixHttpAdapter();
  final dio = Dio()..httpClientAdapter = adapter;
  final apiClient = E621ApiClient(
    dio: dio,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
    retryDelay: Duration.zero,
  );
  final imageCache = ImageCacheService(
    fetcher: (url, headers, onProgress) async => _kTransparentPng,
  );
  return (
    accountRepo: accountRepo,
    account: accountRepo.activeAccount!,
    apiClient: apiClient,
    adapter: adapter,
    imageCache: imageCache,
  );
}

void main() {
  testWidgets(
    'T-M3d-1: TicketsScreen, Filter Sheet, and ReportHelperSheet multi-condition matrix & Pixel Fold hinge',
    (tester) async {
      const viewports = [
        (size: Size(320, 568), scale: 1.0, label: '320x568@1.0x'),
        (size: Size(320, 568), scale: 2.0, label: '320x568@2.0x'),
        (size: Size(412, 915), scale: 2.0, label: '412x915@2.0x'),
      ];

      for (final themeName in const ['light', 'dark', 'amoled']) {
        for (final vp in viewports) {
          _configureViewport(tester, vp.size);
          final deps = await _buildMatrixDeps();
          deps.adapter.forbidUnfilteredTickets = true;

          final label = 'TicketsScreen[$themeName/${vp.label}]';
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey(label),
              theme: _themeFor(themeName),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(vp.scale)),
                child: child!,
              ),
              home: TicketsScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.apiClient,
                isStaff: true,
              ),
            ),
          );
          await tester.pumpAndSettle();

          _expectDesignAuditClean(tester, label: label);
          expect(find.byType(SearchBar), findsNothing, reason: label);
          expect(
            find.byKey(const ValueKey('tickets_staff_fallback_banner')),
            findsOneWidget,
          );
          expect(find.byType(ExpressiveBannerCard), findsOneWidget);
          expect(find.byType(ListingFilterChipStrip<dynamic>), findsOneWidget);
          await tester.scrollUntilVisible(
            find.text('Ticket #101'),
            200,
            scrollable: find
                .descendant(
                  of: find.byType(ListView),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
          await tester.pumpAndSettle();
          expect(find.text('Ticket #101'), findsOneWidget);
          _expectDesignAuditClean(tester, label: '$label scrolled');
          _expectActionPillUniform(tester, label: label, textScale: vp.scale);

          if (vp.size.width == 320 && vp.scale == 2.0) {
            // Filter sheet as BottomSheet on 320x568@2.0x
            await tester.tap(
              find.byKey(const ValueKey('tickets_status_selector')),
            );
            await tester.pumpAndSettle();
            expect(
              find.byType(BottomSheet),
              findsOneWidget,
              reason: '$label filter',
            );
            expect(
              find.byType(ExpressiveHeaderBar),
              findsOneWidget,
              reason: '$label filter',
            );
            _expectDesignAuditClean(tester, label: '$label filter');
            Navigator.of(
              tester.element(
                find.byKey(const ValueKey('tickets_filter_sheet')),
              ),
            ).pop();
            await tester.pumpAndSettle();

            // ReportHelperSheet as BottomSheet + keyboard inset
            await tester.tap(
              find.byKey(const ValueKey('tickets_report_helper_button')),
            );
            await tester.pumpAndSettle();
            expect(
              find.byType(BottomSheet),
              findsOneWidget,
              reason: '$label helper',
            );
            expect(
              find.byType(ExpressiveHeaderBar),
              findsOneWidget,
              reason: '$label helper',
            );
            expect(
              find.byType(ExpressiveBannerCard),
              findsWidgets,
              reason: '$label helper',
            );
            _expectDesignAuditClean(tester, label: '$label helper');

            tester.view.viewInsets = const FakeViewPadding(bottom: 180);
            await tester.pumpAndSettle();
            _expectDesignAuditClean(tester, label: '$label helper@ime');
            tester.view.viewInsets = FakeViewPadding.zero;
            await tester.pumpAndSettle();

            Navigator.of(
              tester.element(find.byKey(const ValueKey('report_helper_sheet'))),
            ).pop();
            await tester.pumpAndSettle();
          }
        }
      }

      // Pixel Fold 24dp hinge adaptive Dialog verification
      final hingeBounds = _configureFoldable(tester);
      final deps = await _buildMatrixDeps();
      await tester.pumpWidget(
        MaterialApp(
          theme: _themeFor('amoled'),
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () =>
                      showReportHelperSheet(context, account: deps.account),
                  child: const Text('Open Helper'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Helper'));
      await tester.pumpAndSettle();

      final dialogFinder = find.byType(Dialog);
      expect(dialogFinder, findsOneWidget);
      final dialogRect = tester.getRect(dialogFinder);
      expect(dialogRect.left, greaterThanOrEqualTo(hingeBounds.right - 0.5));
      final dialog = tester.widget<Dialog>(dialogFinder);
      final shape = dialog.shape! as RoundedRectangleBorder;
      expect(shape.borderRadius, BorderRadius.circular(28));
      expect(shape.side.width, greaterThan(0));
      _expectDesignAuditClean(tester, label: 'ReportHelper@PixelFold');
    },
  );

  testWidgets(
    'T-M3d-2: SiteNewsBanner, NewsUpdatesScreen, and MascotsScreen multi-condition matrix',
    (tester) async {
      for (final themeName in const ['light', 'dark', 'amoled']) {
        // 1. SiteNewsBanner at 320x568 @ 2.0x
        _configureViewport(tester, const Size(320, 568));
        final deps = await _buildMatrixDeps();
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('SiteNewsBanner[$themeName]'),
            theme: _themeFor(themeName),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2.0)),
              child: child!,
            ),
            home: Scaffold(
              body: SiteNewsBanner(
                newsUpdate: NewsUpdateItem(
                  id: 502,
                  creatorId: 1,
                  creatorName: 'admin_fox',
                  message: 'Welcome to [b]e305[/b] site news!',
                  createdAt: DateTime.utc(2026, 11, 20),
                ),
                onDismiss: () {},
                onOpenAllNews: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        _expectDesignAuditClean(tester, label: 'SiteNewsBanner[$themeName]');
        _expectMinTapTarget(
          tester,
          find.byKey(const ValueKey('site_news_banner_all_news')),
          reason: 'SiteNewsBanner all_news [$themeName]',
        );
        _expectMinTapTarget(
          tester,
          find.byKey(const ValueKey('site_news_banner_dismiss')),
          reason: 'SiteNewsBanner dismiss [$themeName]',
        );
        final dismissBtn = tester.widget<IconButton>(
          find.byKey(const ValueKey('site_news_banner_dismiss')),
        );
        expect(dismissBtn.visualDensity, isNot(VisualDensity.compact));

        // 2. NewsUpdatesScreen across 320x568@2.0x and 412x915@1.3x
        for (final vp in const [
          (size: Size(320, 568), scale: 2.0, label: '320x568@2.0x'),
          (size: Size(412, 915), scale: 1.3, label: '412x915@1.3x'),
        ]) {
          _configureViewport(tester, vp.size);
          final label = 'NewsUpdates[$themeName/${vp.label}]';
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey(label),
              theme: _themeFor(themeName),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(vp.scale)),
                child: child!,
              ),
              home: NewsUpdatesScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.apiClient,
              ),
            ),
          );
          await tester.pumpAndSettle();
          _expectDesignAuditClean(tester, label: label);

          final searchBarFinder = find.byKey(
            const ValueKey('news_updates_search_input'),
          );
          expect(searchBarFinder, findsOneWidget, reason: label);
          expect(
            tester.getSize(searchBarFinder).height,
            greaterThanOrEqualTo(kBottomChromeSearchBarHeight),
          );
          final refreshBtnFinder = find.byKey(
            const ValueKey('news_updates_refresh_button'),
          );
          expect(
            find.descendant(
              of: find.byKey(const ValueKey('listing_search_actions_pill')),
              matching: refreshBtnFinder,
            ),
            findsOneWidget,
            reason: label,
          );
          final refreshBtn = tester.widget<IconButton>(refreshBtnFinder);
          expect(refreshBtn.visualDensity, isNot(VisualDensity.compact));
          expect(
            tester.getSize(refreshBtnFinder).height,
            greaterThanOrEqualTo(kBottomChromeSearchBarIconSize),
          );
          expect(find.byType(AppStatusPill), findsOneWidget, reason: label);
        }

        // 3. MascotsScreen + _MascotPreviewDialog across 320x568@1.0x/2.0x and 412x915@2.0x
        for (final vp in const [
          (size: Size(320, 568), scale: 1.0, label: '320x568@1.0x'),
          (size: Size(320, 568), scale: 2.0, label: '320x568@2.0x'),
          (size: Size(412, 915), scale: 2.0, label: '412x915@2.0x'),
        ]) {
          _configureViewport(tester, vp.size);
          final label = 'Mascots[$themeName/${vp.label}]';
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey(label),
              theme: _themeFor(themeName),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(vp.scale)),
                child: child!,
              ),
              home: MascotsScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.apiClient,
                imageCacheService: deps.imageCache,
              ),
            ),
          );
          await tester.pumpAndSettle();
          _expectDesignAuditClean(tester, label: label);
          _expectActionPillUniform(tester, label: label, textScale: vp.scale);
          expect(
            find.byType(ListingFilterChipStrip<dynamic>),
            findsOneWidget,
            reason: label,
          );

          final artistChipFinder = find.byKey(
            const ValueKey('mascot_artist_1'),
          );
          expect(artistChipFinder, findsOneWidget, reason: label);
          expect(
            tester.getSize(artistChipFinder).height,
            greaterThanOrEqualTo(44.0),
            reason: label,
          );
          final artistChip = tester.widget<ActionChip>(artistChipFinder);
          expect(artistChip.visualDensity, isNot(VisualDensity.compact));

          final backdrop = tester.widget<Container>(
            find.byKey(const ValueKey('mascot_backdrop_1')),
          );
          expect(backdrop.color, const Color(0xFF012E56));

          if (vp.size.width == 320 && vp.scale == 2.0) {
            await tester.tap(find.byKey(const ValueKey('mascot_backdrop_1')));
            await tester.pumpAndSettle();
            expect(
              find.byKey(const ValueKey('mascot_preview_dialog_1')),
              findsOneWidget,
            );
            _expectDesignAuditClean(tester, label: '$label preview');
            await tester.tap(find.byTooltip('Close preview'));
            await tester.pumpAndSettle();
          }
        }
      }
    },
  );

  testWidgets(
    'T-M3d-3: UserProfileScreen (all 3 tabs + error state) and AvatarCropperSheet multi-condition matrix',
    (tester) async {
      for (final themeName in const ['light', 'dark', 'amoled']) {
        for (final vp in const [
          (size: Size(320, 568), scale: 1.0, label: '320x568@1.0x'),
          (size: Size(320, 568), scale: 2.0, label: '320x568@2.0x'),
          (size: Size(412, 915), scale: 2.0, label: '412x915@2.0x'),
        ]) {
          _configureViewport(tester, vp.size);
          final deps = await _buildMatrixDeps();
          final label = 'UserProfile[$themeName/${vp.label}]';

          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey(label),
              theme: _themeFor(themeName),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(vp.scale)),
                child: child!,
              ),
              home: UserProfileScreen(
                idOrName: 'maple_fox_very_long_username',
                account: deps.account,
                apiClient: deps.apiClient,
              ),
            ),
          );
          await tester.pumpAndSettle();

          _expectDesignAuditClean(tester, label: '$label[About]');
          _expectMinTapTarget(
            tester,
            find.byKey(const ValueKey('user_profile_feedback_standing_pill')),
            reason: '$label standing pill',
          );
          _expectMinTapTarget(
            tester,
            find.byKey(const ValueKey('user_profile_uploads_button')),
            reason: '$label uploads btn',
          );
          _expectMinTapTarget(
            tester,
            find.byKey(const ValueKey('user_profile_crop_avatar_button')),
            reason: '$label crop btn',
          );

          if (find.byType(TabBar).evaluate().isEmpty) {
            await tester.scrollUntilVisible(
              find.byType(TabBar),
              250,
              scrollable: find.byType(Scrollable).first,
            );
            await tester.pumpAndSettle();
          }
          final tabBar = tester.widget<TabBar>(find.byType(TabBar));
          expect(tabBar.isScrollable, isTrue, reason: label);

          // Switch to Activity & Stats tab
          await tester.ensureVisible(find.text('Activity & Stats'));
          await tester.tap(find.text('Activity & Stats'));
          await tester.pumpAndSettle();
          _expectDesignAuditClean(tester, label: '$label[Activity]');
          expect(find.byType(AppMetricCard), findsWidgets);

          // Switch to Feedbacks tab via Feedbacks tab
          final feedbacksTab = find.text('Feedbacks (142)');
          await tester.ensureVisible(feedbacksTab);
          await tester.pumpAndSettle();
          await tester.tap(feedbacksTab);
          await tester.pumpAndSettle();
          _expectDesignAuditClean(tester, label: '$label[Feedbacks]');
          expect(find.byType(ListingFilterChipStrip<dynamic>), findsOneWidget);

          // Open AvatarCropperSheet on 320x568@2.0x
          if (vp.size.width == 320 && vp.scale == 2.0) {
            await tester.scrollUntilVisible(
              find.byKey(const ValueKey('user_profile_crop_avatar_button')),
              -250,
              scrollable: find.byType(Scrollable).first,
            );
            await tester.pumpAndSettle();
            await tester.tap(
              find.byKey(const ValueKey('user_profile_crop_avatar_button')),
            );
            await tester.pumpAndSettle();
            expect(find.byType(BottomSheet), findsOneWidget);
            expect(
              find.byKey(const ValueKey('avatar_cropper_sheet')),
              findsOneWidget,
            );
            expect(find.byType(ExpressiveHeaderBar), findsOneWidget);
            expect(find.text('X 300'), findsOneWidget);
            expect(find.text('1000 × 1000 px'), findsOneWidget);
            _expectDesignAuditClean(tester, label: '$label[AvatarCropper]');
            Navigator.of(
              tester.element(
                find.byKey(const ValueKey('avatar_cropper_sheet')),
              ),
            ).pop();
            await tester.pumpAndSettle();
          }
        }
      }

      // Error state at AMOLED 320x568@2.0x
      _configureViewport(tester, const Size(320, 568));
      final errDeps = await _buildMatrixDeps();
      errDeps.adapter.failProfile = true;
      await tester.pumpWidget(
        MaterialApp(
          theme: _themeFor('amoled'),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2.0)),
            child: child!,
          ),
          home: UserProfileScreen(
            idOrName: 'missing',
            account: errDeps.account,
            apiClient: errDeps.apiClient,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ExpressiveErrorCard), findsOneWidget);
      _expectDesignAuditClean(tester, label: 'UserProfileError@320x568@2.0x');

      // AvatarCropperSheet on Pixel Fold 24dp hinge
      final hingeBounds = _configureFoldable(tester);
      final foldDeps = await _buildMatrixDeps();
      await tester.pumpWidget(
        MaterialApp(
          theme: _themeFor('amoled'),
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () => showAvatarCropperSheet(
                    context: context,
                    account: foldDeps.account,
                    apiClient: foldDeps.apiClient,
                    postId: 9001,
                    imageUrl: 'https://static1.e926.net/data/9001.png',
                    imageWidth: 1600,
                    imageHeight: 1000,
                  ),
                  child: const Text('Crop'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Crop'));
      await tester.pumpAndSettle();
      final dialogFinder = find.byType(Dialog);
      expect(dialogFinder, findsOneWidget);
      expect(
        tester.getRect(dialogFinder).left,
        greaterThanOrEqualTo(hingeBounds.right - 0.5),
      );
      _expectDesignAuditClean(tester, label: 'AvatarCropper@PixelFold');
    },
  );

  testWidgets(
    'T-M3d-4: BlipThreadSheet and DmailFilterSheet adaptive & dynamic viewInsets matrix',
    (tester) async {
      final fixedNow = DateTime.utc(2026, 11, 22, 7, 1, 30);
      final ownedBlip = BlipDetailItem(
        id: 100,
        creatorId: 99,
        creatorName: 'tester',
        body: 'Drawing a red fox right now!',
        responseTo: 99,
        createdAt: DateTime.utc(2026, 11, 22, 7, 0, 0),
      );

      for (final themeName in const ['light', 'dark', 'amoled']) {
        // 1. BlipThreadSheet on 320x568 @ 2.0x with dynamic viewInsets 0 -> 180 -> 0 -> 180
        _configureViewport(tester, const Size(320, 568));
        final deps = await _buildMatrixDeps();
        final api = CommunityInteractionsApi(deps.apiClient);

        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('BlipThread[$themeName]'),
            theme: _themeFor(themeName),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2.0)),
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: FilledButton(
                    onPressed: () => showBlipThreadSheet(
                      context: context,
                      account: deps.account,
                      apiClient: deps.apiClient,
                      interactionsApi: api,
                      blip: ownedBlip,
                      nowProvider: () => fixedNow,
                    ),
                    child: const Text('Open Blip'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open Blip'));
        await tester.pumpAndSettle();

        expect(find.byType(BottomSheet), findsOneWidget);
        expect(find.byType(ExpressiveHeaderBar), findsOneWidget);
        expect(find.byType(AppStatusPill), findsWidgets);
        _expectDesignAuditClean(tester, label: 'BlipThread[$themeName]@0');

        // Enter reply text + verify state & focus survive viewInsets 0 -> 180 -> 0 -> 180
        final replyInputFinder = find.byKey(
          const ValueKey('blip_thread_reply_input'),
        );
        await tester.ensureVisible(replyInputFinder);
        await tester.tap(replyInputFinder);
        await tester.enterText(replyInputFinder, 'Draft reply text');
        await tester.pumpAndSettle();

        tester.view.viewInsets = const FakeViewPadding(bottom: 180);
        await tester.pumpAndSettle();
        _expectDesignAuditClean(tester, label: 'BlipThread[$themeName]@180');
        expect(
          tester.widget<TextField>(replyInputFinder).controller?.text,
          'Draft reply text',
        );

        tester.view.viewInsets = FakeViewPadding.zero;
        await tester.pumpAndSettle();
        _expectDesignAuditClean(
          tester,
          label: 'BlipThread[$themeName]@0_again',
        );
        expect(
          tester.widget<TextField>(replyInputFinder).controller?.text,
          'Draft reply text',
        );

        tester.view.viewInsets = const FakeViewPadding(bottom: 180);
        await tester.pumpAndSettle();
        _expectDesignAuditClean(
          tester,
          label: 'BlipThread[$themeName]@180_again',
        );

        tester.view.viewInsets = FakeViewPadding.zero;
        await tester.pumpAndSettle();

        // Delete dialog -> ExpressiveDialog (zero ElevatedButton)
        final deleteBtn = find.byKey(const ValueKey('blip_delete_button'));
        await tester.ensureVisible(deleteBtn);
        await tester.tap(deleteBtn);
        await tester.pumpAndSettle();
        expect(find.byType(ExpressiveDialog), findsOneWidget);
        expect(
          find.byKey(const ValueKey('blip_delete_confirm_button')),
          findsOneWidget,
        );
        _expectDesignAuditClean(tester, label: 'BlipDeleteDialog[$themeName]');
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        Navigator.of(
          tester.element(find.byKey(const ValueKey('blip_thread_sheet_100'))),
        ).pop();
        await tester.pumpAndSettle();

        // 2. DmailFilterSheet on 320x568 @ 2.0x with dynamic viewInsets 0 -> 180 -> 0 -> 180
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('DmailFilter[$themeName]'),
            theme: _themeFor(themeName),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2.0)),
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: FilledButton(
                    onPressed: () => showDmailFilterSheet(
                      context: context,
                      account: deps.account,
                      apiClient: deps.apiClient,
                      interactionsApi: api,
                      dmailId: 501,
                      senderName: 'noisy_bot_very_long_username',
                      initialWords: 'raffle promo',
                    ),
                    child: const Text('Open DMail Filter'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open DMail Filter'));
        await tester.pumpAndSettle();

        expect(find.byType(BottomSheet), findsOneWidget);
        expect(find.byType(ExpressiveHeaderBar), findsOneWidget);
        for (final chip in tester.widgetList<InputChip>(
          find.byType(InputChip),
        )) {
          expect(chip.visualDensity, isNot(VisualDensity.compact));
        }
        _expectDesignAuditClean(tester, label: 'DmailFilter[$themeName]@0');

        final wordsFinder = find.byKey(
          const ValueKey('dmail_filter_words_input'),
        );
        await tester.ensureVisible(wordsFinder);
        await tester.pumpAndSettle();
        await tester.tap(wordsFinder);
        await tester.enterText(wordsFinder, 'raffle promo custom_word');
        await tester.pumpAndSettle();
        final wordsEditableFinder = find.descendant(
          of: wordsFinder,
          matching: find.byType(EditableText),
        );
        expect(
          tester.widget<EditableText>(wordsEditableFinder).focusNode.hasFocus,
          isTrue,
        );

        for (final inset in const [180.0, 0.0, 180.0]) {
          tester.view.viewInsets = FakeViewPadding(bottom: inset);
          await tester.pumpAndSettle();
          _expectDesignAuditClean(
            tester,
            label: 'DmailFilter[$themeName]@$inset',
          );
          expect(
            tester.widget<TextField>(wordsFinder).controller?.text,
            'raffle promo custom_word',
          );
          expect(
            tester.widget<EditableText>(wordsEditableFinder).focusNode.hasFocus,
            isTrue,
          );
        }
        tester.view.viewInsets = FakeViewPadding.zero;
        await tester.pumpAndSettle();
      }

      // Pixel Fold 24dp hinge checks for BlipThreadSheet & DmailFilterSheet
      final hingeBounds = _configureFoldable(tester);
      final foldDeps = await _buildMatrixDeps();
      final foldApi = CommunityInteractionsApi(foldDeps.apiClient);
      await tester.pumpWidget(
        MaterialApp(
          theme: _themeFor('amoled'),
          home: Scaffold(
            body: Builder(
              builder: (context) => Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  FilledButton(
                    onPressed: () => showBlipThreadSheet(
                      context: context,
                      account: foldDeps.account,
                      apiClient: foldDeps.apiClient,
                      interactionsApi: foldApi,
                      blip: ownedBlip,
                      nowProvider: () => fixedNow,
                    ),
                    child: const Text('Fold Blip'),
                  ),
                  FilledButton(
                    onPressed: () => showDmailFilterSheet(
                      context: context,
                      account: foldDeps.account,
                      apiClient: foldDeps.apiClient,
                      interactionsApi: foldApi,
                      dmailId: 501,
                      senderName: 'noisy_bot',
                    ),
                    child: const Text('Fold DMail'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Fold Blip'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      expect(
        tester.getRect(find.byType(Dialog)).left,
        greaterThanOrEqualTo(hingeBounds.right - 0.5),
      );
      _expectDesignAuditClean(tester, label: 'BlipThread@PixelFold');
      Navigator.of(
        tester.element(find.byKey(const ValueKey('blip_thread_sheet_100'))),
      ).pop();
      await tester.pumpAndSettle();

      await tester.tap(find.text('Fold DMail'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      expect(
        tester.getRect(find.byType(Dialog)).left,
        greaterThanOrEqualTo(hingeBounds.right - 0.5),
      );
      _expectDesignAuditClean(tester, label: 'DmailFilter@PixelFold');
    },
  );

  testWidgets(
    'T-M3d-5: _MascotPreviewDialog hex swatch badge does not overflow at 2.5x on narrow viewports',
    (tester) async {
      const cases = [
        (
          size: Size(280, 568),
          scale: 2.5,
          hex: '#012e56',
          label: '280x568@2.5x[#012e56]',
        ),
        (
          size: Size(320, 568),
          scale: 2.5,
          hex: '#80112233',
          label: '320x568@2.5x[#80112233]',
        ),
      ];

      for (final themeName in const ['light', 'dark', 'amoled']) {
        for (final c in cases) {
          _configureViewport(tester, c.size);
          final deps = await _buildMatrixDeps();
          deps.adapter.customMascots = [
            {
              'id': 1,
              'creator_id': 1,
              'display_name': 'Esix Narrow Swatch Test',
              'md5': 'abc123',
              'file_ext': 'png',
              'background_color': c.hex,
              'artist_url': 'https://e621.net/artists/esix_artist',
              'artist_name': 'esix_artist',
              'active': true,
              'available_on': ['e621.net', 'e926.net'],
              'url_path': '',
              'created_at': '2026-09-01T00:00:00.000Z',
              'updated_at': '2026-09-01T00:00:00.000Z',
            },
          ];

          final label = 'MascotPreviewOverflow[$themeName/${c.label}]';
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey(label),
              theme: _themeFor(themeName),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(c.scale)),
                child: child!,
              ),
              home: MascotsScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.apiClient,
                imageCacheService: deps.imageCache,
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(const ValueKey('mascot_backdrop_1')));
          await tester.pumpAndSettle();

          expect(
            find.byKey(const ValueKey('mascot_preview_dialog_1')),
            findsOneWidget,
            reason: label,
          );
          _expectDesignAuditClean(tester, label: label);

          await tester.tap(find.byTooltip('Close preview'));
          await tester.pumpAndSettle();
        }
      }
    },
  );

  testWidgets(
    'T-M3d-6: Mascot fallback icons maintain >= 4.5:1 composited WCAG AA contrast across Light, Dark, and AMOLED',
    (tester) async {
      const hexColors = [
        '#767676',
        '#808080',
        '#999999',
        '#0099aa',
        '#e57373',
        '#ff8800',
        '#d9ecff',
        '#80112233',
      ];

      for (final themeName in const ['light', 'dark', 'amoled']) {
        _configureViewport(tester, const Size(800, 1400));
        final deps = await _buildMatrixDeps();
        deps.adapter.customMascots = [
          for (var i = 0; i < hexColors.length; i++)
            {
              'id': i + 1,
              'creator_id': 1,
              'display_name': 'Mascot ${hexColors[i]}',
              'md5': 'md5_$i',
              'file_ext': 'png',
              'background_color': hexColors[i],
              'artist_url': 'https://e621.net/artists/artist_$i',
              'artist_name': 'artist_$i',
              'active': true,
              'available_on': ['e621.net'],
              'url_path': '',
              'created_at': '2026-09-01T00:00:00.000Z',
              'updated_at': '2026-09-01T00:00:00.000Z',
            },
        ];

        final theme = _themeFor(themeName);
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('MascotContrast[$themeName]'),
            theme: theme,
            home: MascotsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.apiClient,
              imageCacheService: deps.imageCache,
            ),
          ),
        );
        await tester.pumpAndSettle();
        _expectDesignAuditClean(tester, label: 'MascotContrast[$themeName]');

        for (var i = 0; i < hexColors.length; i++) {
          final id = i + 1;
          final hex = hexColors[i];

          // 1. Verify _MascotCard fallback icon composited contrast
          final backdropFinder = find.byKey(ValueKey('mascot_backdrop_$id'));
          expect(
            backdropFinder,
            findsOneWidget,
            reason: '$themeName $hex card',
          );
          final card = tester.widget<Card>(
            find.byKey(ValueKey('mascot_card_$id')),
          );
          final cardSurface =
              card.color ?? theme.colorScheme.surfaceContainerLow;
          final cardBackdropRaw = tester
              .widget<Container>(backdropFinder)
              .color!;
          final cardEffectiveBg = cardBackdropRaw.a >= 1.0
              ? cardBackdropRaw
              : Color.alphaBlend(cardBackdropRaw, cardSurface);
          final cardIcon = tester.widget<Icon>(
            find.descendant(
              of: backdropFinder,
              matching: find.byIcon(Icons.pets_rounded),
            ),
          );
          final cardIconRaw = cardIcon.color!;
          final cardIconComposited = cardIconRaw.a >= 1.0
              ? cardIconRaw
              : Color.alphaBlend(cardIconRaw, cardEffectiveBg);
          final cardRatio = _wcagContrastRatio(
            cardIconComposited,
            cardEffectiveBg,
          );
          expect(
            cardRatio,
            greaterThanOrEqualTo(4.5),
            reason:
                '_MascotCard[$themeName/$hex] composited contrast $cardRatio < 4.5 '
                '(icon=$cardIconRaw, bg=$cardEffectiveBg)',
          );

          // 2. Verify _MascotPreviewDialog fallback icon composited contrast
          await tester.ensureVisible(backdropFinder);
          await tester.pumpAndSettle();
          await tester.tap(backdropFinder);
          await tester.pumpAndSettle();

          final dialogBackdropFinder = find.byKey(
            ValueKey('mascot_preview_backdrop_$id'),
          );
          expect(
            dialogBackdropFinder,
            findsOneWidget,
            reason: '$themeName $hex dialog',
          );
          final dialogSurface =
              theme.dialogTheme.backgroundColor ??
              theme.colorScheme.surfaceContainerHigh;
          final dialogBackdropRaw = tester
              .widget<Container>(dialogBackdropFinder)
              .color!;
          final dialogEffectiveBg = dialogBackdropRaw.a >= 1.0
              ? dialogBackdropRaw
              : Color.alphaBlend(dialogBackdropRaw, dialogSurface);
          final dialogIcon = tester.widget<Icon>(
            find.descendant(
              of: dialogBackdropFinder,
              matching: find.byIcon(Icons.pets_rounded),
            ),
          );
          final dialogIconRaw = dialogIcon.color!;
          final dialogIconComposited = dialogIconRaw.a >= 1.0
              ? dialogIconRaw
              : Color.alphaBlend(dialogIconRaw, dialogEffectiveBg);
          final dialogRatio = _wcagContrastRatio(
            dialogIconComposited,
            dialogEffectiveBg,
          );
          expect(
            dialogRatio,
            greaterThanOrEqualTo(4.5),
            reason:
                '_MascotPreviewDialog[$themeName/$hex] composited contrast $dialogRatio < 4.5 '
                '(icon=$dialogIconRaw, bg=$dialogEffectiveBg)',
          );

          await tester.tap(find.byTooltip('Close preview'));
          await tester.pumpAndSettle();
        }
      }
    },
  );
}
