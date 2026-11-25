import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/data/storage/app_storage_service.dart';
import 'package:e305/data/tags/tag_database.dart';
import 'package:e305/data/tags/tag_database_repository.dart';
import 'package:e305/data/tools/tagger_uploader_tools_api.dart';
import 'package:e305/ui/tags/tag_autocomplete.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/uploads/avoid_posting_banner.dart';
import 'package:e305/ui/uploads/batch_item_review_screen.dart';
import 'package:e305/ui/uploads/batch_upload_section.dart';
import 'package:e305/ui/uploads/my_uploads_and_karma_sheets.dart';
import 'package:e305/ui/uploads/upload_post_screen.dart';
import 'package:e305/ui/widgets/bottom_chrome.dart';
import 'package:e305/ui/widgets/expressive_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MatrixStorage implements AppStorageService {
  _MatrixStorage({this.pickedFiles = const []});

  final List<PickedMediaFile> pickedFiles;

  @override
  bool get supportsNativeDirectoryPicker => false;

  @override
  bool get supportsNativeFilePicker => pickedFiles.isNotEmpty;

  @override
  Future<PickedDirectory?> pickDirectory() async => null;

  @override
  Future<PickedMediaFile?> pickMediaFile() async =>
      pickedFiles.isNotEmpty ? pickedFiles.first : null;

  @override
  Future<List<PickedMediaFile>> pickMediaFiles() async => pickedFiles;

  @override
  Future<String> resolveDefaultBackupDirectory() async => '/tmp';

  @override
  Future<String> writeTextFile({
    required String directory,
    required String fileName,
    required String content,
    String mimeType = 'application/json',
  }) async => '$directory/$fileName';

  @override
  Future<String?> readTextFile({
    required String directory,
    required String fileName,
  }) async => null;

  @override
  Future<StoredFileWriteResult> saveLocalFileToDirectory({
    required String directory,
    required String sourcePath,
    required String fileName,
    required String mimeType,
  }) async =>
      StoredFileWriteResult(name: fileName, location: '$directory/$fileName');

  @override
  Future<List<StoredFileEntry>> listFiles(String directory) async => const [];

  @override
  Future<StoredFileWriteResult> renameFile({
    required String directory,
    required StoredFileEntry entry,
    required String newFileName,
  }) async =>
      StoredFileWriteResult(name: newFileName, location: '$directory/$newFileName');

  @override
  String describeDirectory(
    String? directory, {
    String? label,
    required String defaultDescription,
  }) => label ?? directory ?? defaultDescription;
}

class _MatrixApiAdapter implements HttpClientAdapter {
  _MatrixApiAdapter({this.usePostsFallback = false});

  final bool usePostsFallback;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    if (path.endsWith('/upload_limit.json')) {
      return _json({
        'base_upload_limit': 10,
        'upload_limit': 3,
        'can_upload_free': false,
        'level_string': 'Member',
      });
    }
    if (path.endsWith('/users/upload_tags.json')) {
      return _json({
        'upload_tags': ['fox', 'solo', 'anthro'],
        'recent_tags': ['forest', 'day'],
      });
    }
    if (path.endsWith('/tags/autocomplete.json')) {
      return _json([
        {
          'id': 1,
          'name': 'fox_character',
          'post_count': 1234,
          'category': 4,
          'antecedent_name': null,
        },
      ]);
    }
    if (path.endsWith('/iqdb_queries.json')) {
      return _json([
        {
          'post_id': 424242,
          'score': 95.6,
          'post': {
            'posts': {
              'id': 424242,
              'rating': 's',
              'file': {'width': 1200, 'height': 900, 'ext': 'png'},
            },
          },
        },
      ]);
    }
    if (path.endsWith('/upload_whitelists.json')) {
      return _json([
        {
          'id': 1,
          'domain': 'd.furaffinity.net',
          'path': r'\/art\/.+',
          'allowed': true,
          'reason': '',
          'note': 'FurAffinity direct CDN host',
          'hidden': false,
        },
        {
          'id': 2,
          'domain': 'blocked.example',
          'path': r'\/.*',
          'allowed': false,
          'reason': 'Low-resolution proxy host',
          'note': 'Blocked mirror',
          'hidden': false,
        },
      ]);
    }
    if (path == '/upload_whitelists/is_allowed.json') {
      return _json({
        'url': options.uri.queryParameters['url'],
        'domain': 'd.furaffinity.net',
        'is_allowed': true,
        'reason': 'Whitelisted',
      });
    }
    if (path.endsWith('/upload_url_rules.json')) {
      return _json(const <Object>[]);
    }
    if (path.endsWith('/uploads.json')) {
      if (usePostsFallback) {
        return _json({'success': false, 'message': 'Access Denied'}, statusCode: 403);
      }
      return _json([
        {
          'id': 501,
          'status': 'completed',
          'post_id': 90001,
          'rating': 's',
          'tag_string': 'fox solo outdoor_scene_with_long_tags',
          'source': 'https://d.furaffinity.net/art/uploader/sample.png',
          'created_at': '2026-11-20T12:30:00Z',
          'file_ext': 'png',
          'file_size': 204800,
          'image_width': 1280,
          'image_height': 720,
        },
        {
          'id': 502,
          'status': 'error: Source URL is not on the upload whitelist.',
          'rating': 'q',
          'tag_string': 'wolf solo',
          'source': 'https://blocked.example/art.png',
          'created_at': '2026-11-20T13:00:00Z',
        },
      ]);
    }
    if (path.endsWith('/posts.json')) {
      return _json({
        'posts': [
          {
            'id': 91001,
            'rating': 's',
            'tags': {'general': ['fox', 'solo']},
            'sources': ['https://d.furaffinity.net/art/uploader/p1.png'],
            'created_at': '2026-11-20T12:30:00Z',
            'file': {'ext': 'png', 'size': 102400, 'width': 800, 'height': 600},
            'flags': {'pending': false, 'deleted': false, 'flagged': false},
          },
        ],
      });
    }
    if (path.endsWith('/upload_karma_events.json')) {
      return _json([
        {
          'id': 801,
          'delta': 1,
          'balance': 42,
          'reason': 'post_approved',
          'post_id': 90001,
          'created_at': '2026-11-20T12:45:00Z',
        },
        {
          'id': 802,
          'delta': -10,
          'balance': 41,
          'reason': 'replacement_penalty',
          'post_id': 90002,
          'created_at': '2026-11-20T13:00:00Z',
        },
      ]);
    }
    if (path.endsWith('/avoid_postings.json')) {
      return _json([
        {
          'id': 10,
          'is_active': true,
          'details': 'Only the artist may post.',
        },
      ]);
    }
    return _json(const <Object>[]);
  }

  ResponseBody _json(Object body, {int statusCode = 200}) {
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

Widget _matrixApp({
  required ThemeData theme,
  required Widget home,
}) {
  return MaterialApp(
    theme: theme,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: const TextScaler.linear(2.0),
      ),
      child: child!,
    ),
    home: home,
  );
}

List<({String label, ThemeData theme})> _themeMatrix() => [
  (label: 'light', theme: buildAppTheme(brightness: Brightness.light)),
  (label: 'dark', theme: buildAppTheme(brightness: Brightness.dark)),
  (
    label: 'amoled',
    theme: buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
  ),
];

void _assertDesignCompliance(WidgetTester tester, {required String context}) {
  expect(
    find.byType(ElevatedButton),
    findsNothing,
    reason: '$context must not use ElevatedButton',
  );

  for (final element in find.byType(FittedBox).evaluate()) {
    final box = element.widget as FittedBox;
    expect(
      box.fit,
      isNot(BoxFit.scaleDown),
      reason: '$context must not use FittedBox(fit: BoxFit.scaleDown)',
    );
  }

  for (final element in find.byType(ListTile).evaluate()) {
    final tile = element.widget as ListTile;
    expect(
      tile.dense,
      isNot(true),
      reason: '$context must not use ListTile(dense: true)',
    );
  }

  for (final element in find.byType(CheckboxListTile).evaluate()) {
    final tile = element.widget as CheckboxListTile;
    expect(
      tile.dense,
      isNot(true),
      reason: '$context must not use CheckboxListTile(dense: true)',
    );
  }

  for (final element in find.byType(TextField).evaluate()) {
    final insideSearchBar = find
        .ancestor(
          of: find.byWidget(element.widget),
          matching: find.byType(AppBottomSearchBar),
        )
        .evaluate()
        .isNotEmpty;
    if (insideSearchBar) continue;
    final tf = element.widget as TextField;
    expect(
      tf.decoration?.isDense,
      isNot(true),
      reason: '$context must not use InputDecoration(isDense: true)',
    );
  }

  for (final element in find.byType(IconButton).evaluate()) {
    final btn = element.widget as IconButton;
    expect(
      btn.visualDensity,
      isNot(VisualDensity.compact),
      reason: '$context IconButton must not use VisualDensity.compact',
    );
    final size = tester.getSize(find.byWidget(btn));
    // SearchBar internal buttons are locked to 40x40; all other IconButtons >= 44.
    final insideSearchBar = find
        .ancestor(
          of: find.byWidget(btn),
          matching: find.byType(AppBottomSearchBar),
        )
        .evaluate()
        .isNotEmpty;
    final minDim = insideSearchBar ? kBottomChromeSearchBarIconSize : 44.0;
    expect(
      size.width,
      greaterThanOrEqualTo(minDim),
      reason: '$context IconButton width < $minDim: $btn',
    );
    expect(
      size.height,
      greaterThanOrEqualTo(minDim),
      reason: '$context IconButton height < $minDim: $btn',
    );
  }

  for (final type in const [FilledButton, OutlinedButton, TextButton]) {
    for (final element in find.byType(type).evaluate()) {
      final size = tester.getSize(find.byWidget(element.widget));
      expect(
        size.height,
        greaterThanOrEqualTo(44.0),
        reason: '$context $type height < 44dp: ${element.widget}',
      );
    }
  }

  for (final type in const [ChoiceChip, FilterChip, ActionChip]) {
    for (final element in find.byType(type).evaluate()) {
      final widget = element.widget as dynamic;
      expect(
        widget.visualDensity,
        isNot(VisualDensity.compact),
        reason: '$context $type must not use VisualDensity.compact',
      );
    }
  }

  for (final element in find.byType(Text).evaluate()) {
    final textWidget = element.widget as Text;
    final inherited = DefaultTextStyle.of(element).style;
    final effectiveSize = textWidget.style?.fontSize ?? inherited.fontSize;
    if (effectiveSize != null) {
      expect(
        effectiveSize,
        greaterThanOrEqualTo(11.0),
        reason:
            '$context Text "${textWidget.data}" has fontSize $effectiveSize < 11sp',
      );
    }
  }
}

void main() {
  group('Uploads bottom chrome & interactive target sizing', () {
    testWidgets(
      'MyUploadsHistoryScreen enforces 44x44 AppActionPill slots and >=44dp interactive controls',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final accountRepo = AccountRepository(prefs);
        await accountRepo.load();
        await accountRepo.saveAndActivate(
          host: 'https://e926.net',
          username: 'tester',
          apiKey: 'secret',
        );
        final api = E621ApiClient(
          dio: Dio()..httpClientAdapter = _MatrixApiAdapter(),
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: MyUploadsHistoryScreen(
              apiClient: api,
              accountRepository: accountRepo,
              onOpenPostId: (_) {},
              onRetryUpload: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final pillFinder = find.byType(AppActionPill);
        expect(pillFinder, findsOneWidget);
        expect(
          tester.getSize(pillFinder).height,
          greaterThanOrEqualTo(kBottomChromePillHeight),
        );

        final pillButtons = find.descendant(
          of: pillFinder,
          matching: find.byType(IconButton),
        );
        expect(pillButtons, findsNWidgets(2));
        for (final element in pillButtons.evaluate()) {
          expect(
            tester.getSize(find.byWidget(element.widget)),
            const Size.square(kBottomChromeIconButtonSize),
          );
        }

        _assertDesignCompliance(tester, context: 'MyUploadsHistoryScreen');
      },
    );

    testWidgets(
      'UploadWhitelistsBrowserScreen enforces 44x44 AppActionPill & 40x40 AppBottomSearchBar buttons',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final accountRepo = AccountRepository(prefs);
        await accountRepo.load();
        final api = E621ApiClient(
          dio: Dio()..httpClientAdapter = _MatrixApiAdapter(),
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
            home: UploadWhitelistsBrowserScreen(
              apiClient: api,
              accountRepository: accountRepo,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final pillFinder = find.byType(AppActionPill);
        expect(pillFinder, findsOneWidget);
        final checkBtn = find.byKey(const ValueKey('whitelist_check_url_button'));
        expect(tester.getSize(checkBtn), const Size.square(44.0));

        final searchBarFinder = find.byType(AppBottomSearchBar);
        expect(searchBarFinder, findsOneWidget);
        expect(
          tester.getSize(searchBarFinder).height,
          greaterThanOrEqualTo(kBottomChromeSearchBarHeight),
        );
        final barButtons = find.descendant(
          of: searchBarFinder,
          matching: find.byType(IconButton),
        );
        // Menu + Refresh are both locked to 40x40 inside SearchBar.
        expect(barButtons, findsNWidgets(2));
        for (final element in barButtons.evaluate()) {
          expect(
            tester.getSize(find.byWidget(element.widget)),
            const Size.square(kBottomChromeSearchBarIconSize),
          );
        }

        _assertDesignCompliance(
          tester,
          context: 'UploadWhitelistsBrowserScreen',
        );
      },
    );

    testWidgets(
      'UploadPostScreen quota tappable, preset toggle, and AvoidPostingBanner Remove button are >= 44dp tall',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final accountRepo = AccountRepository(prefs);
        await accountRepo.load();
        await accountRepo.saveAndActivate(
          host: 'https://e926.net',
          username: 'uploader',
          apiKey: 'secret',
        );
        final api = E621ApiClient(
          dio: Dio()..httpClientAdapter = _MatrixApiAdapter(),
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.light),
            home: UploadPostScreen(
              accountRepository: accountRepo,
              apiClient: api,
              storageService: _MatrixStorage(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          tester.getSize(find.byKey(const ValueKey('upload_quota_tappable'))).height,
          greaterThanOrEqualTo(44.0),
        );

        final presetToggle = find.byKey(
          const ValueKey('upload_tags_preset_toggle'),
        );
        await tester.scrollUntilVisible(
          presetToggle,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(presetToggle);
        await tester.pumpAndSettle();
        expect(tester.getSize(presetToggle).height, greaterThanOrEqualTo(44.0));

        _assertDesignCompliance(tester, context: 'UploadPostScreen');
      },
    );

    testWidgets(
      'UploadPostScreen mode selector uses centered AppSegmentedPillBar and ignores horizontal body swipes',
      (tester) async {
        tester.view.physicalSize = const Size(500, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final accountRepo = AccountRepository(prefs);
        await accountRepo.load();
        await accountRepo.saveAndActivate(
          host: 'https://e926.net',
          username: 'uploader',
          apiKey: 'secret',
        );
        final api = E621ApiClient(
          dio: Dio()..httpClientAdapter = _MatrixApiAdapter(),
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: UploadPostScreen(
              accountRepository: accountRepo,
              apiClient: api,
              storageService: _MatrixStorage(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(TabBar), findsNothing);
        final selector = find.byKey(const ValueKey('upload_mode_selector'));
        expect(selector, findsOneWidget);
        expect(
          tester.widget(selector).runtimeType.toString(),
          startsWith('AppSegmentedPillBar'),
        );
        final trackRect = tester.getRect(
          find.descendant(of: selector, matching: find.byType(Material)).first,
        );
        expect(trackRect.center.dx, closeTo(250.0, 4.0));

        // Starts in Single Post mode.
        expect(
          find.byKey(const ValueKey('upload_submit_button')),
          findsOneWidget,
        );
        expect(find.byType(BatchUploadSection), findsNothing);

        // Horizontal drag on the body must NOT switch modes.
        await tester.drag(find.byType(ListView).first, const Offset(-260, 0));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('upload_submit_button')),
          findsOneWidget,
        );
        expect(find.byType(BatchUploadSection), findsNothing);

        // Tapping Batch / Pool pill switches cleanly.
        await tester.tap(find.byKey(const ValueKey('upload_mode_batch')));
        await tester.pumpAndSettle();
        expect(find.byType(BatchUploadSection), findsOneWidget);
        expect(find.byKey(const ValueKey('upload_submit_button')), findsNothing);

        // Horizontal drag on Batch body must NOT switch back.
        await tester.drag(find.byType(ListView).first, const Offset(260, 0));
        await tester.pumpAndSettle();
        expect(find.byType(BatchUploadSection), findsOneWidget);

        // Tapping Single Post pill switches back.
        await tester.tap(find.byKey(const ValueKey('upload_mode_single')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('upload_submit_button')),
          findsOneWidget,
        );
      },
    );
  });

  group('Multi-condition matrix: {Light, Dark, AMOLED} × 320×568 × 2.0x textScaler', () {
    for (final entry in _themeMatrix()) {
      testWidgets(
        'MyUploadsHistoryScreen (posts fallback + error card) & UploadWhitelistsBrowserScreen render with zero overflow in ${entry.label}',
        (tester) async {
          tester.view.physicalSize = const Size(320, 568);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          SharedPreferences.setMockInitialValues({});
          final prefs = await SharedPreferences.getInstance();
          final accountRepo = AccountRepository(prefs);
          await accountRepo.load();
          await accountRepo.saveAndActivate(
            host: 'https://e926.net',
            username: 'tester',
            apiKey: 'secret',
          );

          final historyApi = E621ApiClient(
            dio: Dio()..httpClientAdapter = _MatrixApiAdapter(usePostsFallback: false),
            rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
          );
          final fallbackApi = E621ApiClient(
            dio: Dio()..httpClientAdapter = _MatrixApiAdapter(usePostsFallback: true),
            rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
          );

          await tester.pumpWidget(
            _matrixApp(
              theme: entry.theme,
              home: MyUploadsHistoryScreen(
                apiClient: historyApi,
                accountRepository: accountRepo,
                onOpenPostId: (_) {},
                onRetryUpload: (_) {},
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          _assertDesignCompliance(
            tester,
            context: 'MyUploadsHistoryScreen (${entry.label})',
          );

          // Posts fallback banner mode
          await tester.pumpWidget(
            _matrixApp(
              theme: entry.theme,
              home: MyUploadsHistoryScreen(
                key: const ValueKey('my_uploads_fallback'),
                apiClient: fallbackApi,
                accountRepository: accountRepo,
                onOpenPostId: (_) {},
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            find.byKey(const ValueKey('my_uploads_posts_fallback_banner')),
            findsNothing,
          );
          _assertDesignCompliance(
            tester,
            context: 'MyUploadsHistoryScreen fallback (${entry.label})',
          );

          // Test UploadWhitelistsBrowserScreen + Whitelist Checker Sheet
          await tester.pumpWidget(
            _matrixApp(
              theme: entry.theme,
              home: UploadWhitelistsBrowserScreen(
                apiClient: historyApi,
                accountRepository: accountRepo,
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          _assertDesignCompliance(
            tester,
            context: 'UploadWhitelistsBrowserScreen (${entry.label})',
          );

          // Open Whitelist URL Checker sheet and submit check
          await tester.tap(
            find.byKey(const ValueKey('whitelist_check_url_button')),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          await tester.enterText(
            find.byKey(const ValueKey('whitelist_url_check_field')),
            'https://d.furaffinity.net/art/test.png',
          );
          await tester.tap(
            find.byKey(const ValueKey('whitelist_url_check_button')),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          _assertDesignCompliance(
            tester,
            context: 'WhitelistCheckerSheet (${entry.label})',
          );
        },
      );

      testWidgets(
        'showUploadKarmaLedgerSheet & AvoidPostingBanner render with zero overflow in ${entry.label}',
        (tester) async {
          tester.view.physicalSize = const Size(320, 568);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          SharedPreferences.setMockInitialValues({});
          final prefs = await SharedPreferences.getInstance();
          final accountRepo = AccountRepository(prefs);
          await accountRepo.load();
          await accountRepo.saveAndActivate(
            host: 'https://e926.net',
            username: 'tester',
            apiKey: 'secret',
          );
          final api = E621ApiClient(
            dio: Dio()..httpClientAdapter = _MatrixApiAdapter(),
            rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
          );
          final toolsApi = TaggerUploaderToolsApi(api);
          final account = accountRepo.activeAccount!;

          await tester.pumpWidget(
            _matrixApp(
              theme: entry.theme,
              home: Scaffold(
                body: ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    Builder(
                      builder: (context) => FilledButton(
                        key: const ValueKey('open_karma_btn'),
                        onPressed: () => showUploadKarmaLedgerSheet(
                          context: context,
                          toolsApi: toolsApi,
                          account: account,
                          userName: 'tester',
                          onOpenPostId: (_) {},
                        ),
                        child: const Text('Open Karma'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    AvoidPostingBanner(
                      matches: const [
                        AvoidPostingMatch(
                          typedTag: 'banned_alias',
                          canonicalTag: 'banned_artist_very_long_name',
                          status: AvoidPostingStatus.avoidPosting,
                          details: 'Artist requested removal.',
                        ),
                        AvoidPostingMatch(
                          typedTag: 'cond_artist',
                          canonicalTag: 'cond_artist',
                          status: AvoidPostingStatus.conditionalDnp,
                          details: 'Only safe SFW commissions permitted.',
                        ),
                      ],
                      onRemoveTag: (_) {},
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            tester
                .getSize(
                  find.byKey(
                    const ValueKey(
                      'avoid_posting_remove_banned_artist_very_long_name',
                    ),
                  ),
                )
                .height,
            greaterThanOrEqualTo(44.0),
          );
          _assertDesignCompliance(
            tester,
            context: 'AvoidPostingBanner (${entry.label})',
          );

          await tester.tap(find.byKey(const ValueKey('open_karma_btn')));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.text('Upload Karma Ledger'), findsOneWidget);
          _assertDesignCompliance(
            tester,
            context: 'UploadKarmaLedgerSheet (${entry.label})',
          );
        },
      );

      testWidgets(
        'UploadPostScreen (Single + Batch) & BatchItemReviewScreen render with zero overflow in ${entry.label}',
        (tester) async {
          tester.view.physicalSize = const Size(320, 568);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final tempDir = Directory.systemTemp.createTempSync('e305_matrix_');
          addTearDown(() {
            if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
          });
          final dummyImg = File('${tempDir.path}/page_1.png')
            ..writeAsBytesSync([0, 1, 2, 3]);

          SharedPreferences.setMockInitialValues({});
          final prefs = await SharedPreferences.getInstance();
          final accountRepo = AccountRepository(prefs);
          await accountRepo.load();
          await accountRepo.saveAndActivate(
            host: 'https://e926.net',
            username: 'uploader_with_long_name',
            apiKey: 'secret',
          );
          final settingsRepo = SettingsRepository(prefs);
          await settingsRepo.load();

          final api = E621ApiClient(
            dio: Dio()..httpClientAdapter = _MatrixApiAdapter(),
            rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
          );
          final storage = _MatrixStorage(
            pickedFiles: [
              PickedMediaFile(
                path: dummyImg.path,
                name: 'very_long_artwork_filename_page_01.png',
                sizeBytes: 512000,
              ),
              PickedMediaFile(
                path: dummyImg.path,
                name: 'page_02.png',
                sizeBytes: 256000,
              ),
            ],
          );

          // 1. Single Post mode with guidelines warning, picked file, IQDB matches, preset strip
          await tester.pumpWidget(
            _matrixApp(
              theme: entry.theme,
              home: UploadPostScreen(
                accountRepository: accountRepo,
                apiClient: api,
                storageService: storage,
                settingsRepository: settingsRepo,
                tagAutocompleteService: TagAutocompleteService(apiClient: api),
                onOpenPost: (_, _) async {},
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.byType(TabBar), findsNothing);
          expect(
            find.byKey(const ValueKey('upload_mode_selector')),
            findsOneWidget,
          );

          // Pick file & check IQDB in Single mode
          final pickBtn = find.byKey(const ValueKey('upload_pick_file_button'));
          await tester.scrollUntilVisible(
            pickBtn,
            180,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.ensureVisible(pickBtn);
          await tester.pumpAndSettle();
          await tester.tap(pickBtn);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          final iqdbBtn = find.byKey(const ValueKey('upload_iqdb_check_button'));
          await tester.ensureVisible(iqdbBtn);
          await tester.pumpAndSettle();
          await tester.tap(iqdbBtn);
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            find.byKey(const ValueKey('upload_iqdb_matches_card')),
            findsOneWidget,
          );
          _assertDesignCompliance(
            tester,
            context: 'UploadPostScreen Single (${entry.label})',
          );

          // Switch to Direct URL mode & enter fixable URLs to exercise DirectUrlGuidanceBanner + SourceUrlFixesBanner
          final mediaToggle = find.byKey(
            const ValueKey('upload_media_mode_toggle'),
          );
          await tester.ensureVisible(mediaToggle);
          await tester.pumpAndSettle();
          await tester.tap(mediaToggle);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          final directUrlInput = find.byKey(
            const ValueKey('upload_direct_url_input'),
          );
          await tester.ensureVisible(directUrlInput);
          await tester.pumpAndSettle();
          await tester.enterText(
            directUrlInput,
            'https://pbs.twimg.com/media/TestImg?format=png&name=large',
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            find.byKey(const ValueKey('direct_url_fix_card')),
            findsOneWidget,
          );

          // 2. Switch to Batch / Pool mode, pick 2 files, expand item 0, check IQDB
          final batchTab = find.text('Batch / Pool');
          await tester.ensureVisible(batchTab);
          await tester.pumpAndSettle();
          await tester.tap(batchTab);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          final addFilesBtn = find.byKey(
            const ValueKey('batch_add_files_button'),
          );
          await tester.scrollUntilVisible(
            addFilesBtn,
            180,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.ensureVisible(addFilesBtn);
          await tester.pumpAndSettle();
          await tester.tap(addFilesBtn);
          await tester.pumpAndSettle();

          final expand0 = find.byKey(const ValueKey('batch_item_expand_0'));
          await tester.ensureVisible(expand0);
          await tester.pumpAndSettle();
          await tester.tap(expand0);
          await tester.pumpAndSettle();

          final itemIqdb0 = find.byKey(
            const ValueKey('batch_item_iqdb_button_0'),
          );
          await tester.ensureVisible(itemIqdb0);
          await tester.pumpAndSettle();
          await tester.tap(itemIqdb0);
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            find.byKey(const ValueKey('batch_item_iqdb_matches_0')),
            findsOneWidget,
          );
          _assertDesignCompliance(
            tester,
            context: 'UploadPostScreen Batch (${entry.label})',
          );

          // 2b. Anonymous UploadPostScreen sign-in card at 320x568 @ 2.0x
          SharedPreferences.setMockInitialValues({});
          final anonPrefs = await SharedPreferences.getInstance();
          final anonAccountRepo = AccountRepository(anonPrefs);
          await anonAccountRepo.load();
          await tester.pumpWidget(
            _matrixApp(
              theme: entry.theme,
              home: UploadPostScreen(
                key: const ValueKey('anon_upload_screen'),
                accountRepository: anonAccountRepo,
                apiClient: api,
                storageService: storage,
                settingsRepository: settingsRepo,
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final signInCard = find.byKey(
            const ValueKey('upload_signin_required_card'),
          );
          await tester.scrollUntilVisible(
            signInCard,
            180,
            scrollable: find.byType(Scrollable).first,
          );
          expect(signInCard, findsOneWidget);

          // 3. BatchItemReviewScreen at 320x568 @ 2.0x
          final reviewItems = [
            BatchQueueItem(
              id: 1,
              file: storage.pickedFiles.first,
            ),
            BatchQueueItem(
              id: 2,
              directUrl: 'https://d.furaffinity.net/art/page_2.png',
            ),
          ];
          addTearDown(() {
            for (final item in reviewItems) {
              item.dispose();
            }
          });

          await tester.pumpWidget(
            _matrixApp(
              theme: entry.theme,
              home: BatchItemReviewScreen(
                items: reviewItems,
                initialIndex: 0,
                sharedTags: 'fox solo',
                sharedRating: 's',
                account: accountRepo.activeAccount,
                apiClient: api,
                onCheckIqdb: (_) async {},
                onMoveItem: (_, _) {},
                onRemoveItem: (_) {},
                onChanged: () {},
                onOpenPost: (_, _) async {},
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          _assertDesignCompliance(
            tester,
            context: 'BatchItemReviewScreen (${entry.label})',
          );

          // 4. BatchItemReviewScreen empty state
          await tester.pumpWidget(
            _matrixApp(
              theme: entry.theme,
              home: BatchItemReviewScreen(
                items: const [],
                initialIndex: 0,
                sharedTags: '',
                sharedRating: null,
                account: accountRepo.activeAccount,
                apiClient: api,
                onCheckIqdb: (_) async {},
                onMoveItem: (_, _) {},
                onRemoveItem: (_) {},
                onChanged: () {},
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.byType(ExpressiveEmptyState), findsOneWidget);
        },
      );
    }
  });
}
