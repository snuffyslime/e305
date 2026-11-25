import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/data/storage/app_storage_service.dart';
import 'package:e305/data/uploads/post_upload_models.dart';
import 'package:e305/ui/search/search_screen.dart';
import 'package:e305/ui/uploads/upload_post_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeUploadStorageService implements AppStorageService {
  _FakeUploadStorageService({this.pickedFilesToReturn = const []});

  final List<PickedMediaFile> pickedFilesToReturn;

  @override
  bool get supportsNativeDirectoryPicker => false;

  @override
  bool get supportsNativeFilePicker => pickedFilesToReturn.isNotEmpty;

  @override
  Future<PickedDirectory?> pickDirectory() async => null;

  @override
  Future<PickedMediaFile?> pickMediaFile() async =>
      pickedFilesToReturn.isNotEmpty ? pickedFilesToReturn.first : null;

  @override
  Future<List<PickedMediaFile>> pickMediaFiles() async => pickedFilesToReturn;

  @override
  Future<String> resolveDefaultBackupDirectory() async => '/tmp/backup';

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
  }) async => StoredFileWriteResult(
    name: fileName,
    location: '$directory/$fileName',
  );

  @override
  Future<List<StoredFileEntry>> listFiles(String directory) async => const [];

  @override
  Future<StoredFileWriteResult> renameFile({
    required String directory,
    required StoredFileEntry entry,
    required String newFileName,
  }) async => StoredFileWriteResult(
    name: newFileName,
    location: '$directory/$newFileName',
  );

  @override
  String describeDirectory(
    String? directory, {
    String? label,
    required String defaultDescription,
  }) => label ?? directory ?? defaultDescription;
}

class _RoutingAdapter implements HttpClientAdapter {
  _RoutingAdapter({
    this.uploadStatusCode = 200,
    this.uploadPayload = const {
      'success': true,
      'post_id': 987654,
      'upload_id': 321,
    },
    this.uploadHandler,
    this.iqdbPayload = const [],
  });

  int uploadStatusCode;
  Map<String, dynamic> uploadPayload;
  final (int, Map<String, dynamic>) Function(RequestOptions options)?
  uploadHandler;
  List<Map<String, dynamic>> iqdbPayload;
  bool whitelistAllowed = true;

  final List<Map<String, String>> uploadedFormFields = [];
  Map<String, dynamic>? createdPoolPayload;
  final List<Map<String, dynamic>> addedPoolElements = [];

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
        'upload_limit': 7,
        'can_upload_free': false,
        'level_string': 'Member',
      });
    }
    if (path == '/upload_whitelists/is_allowed.json') {
      return _json({
        'url': options.uri.queryParameters['url'],
        'domain': 'd.furaffinity.net',
        'is_allowed': whitelistAllowed,
        'reason': whitelistAllowed ? 'Whitelisted' : 'Host not whitelisted',
      });
    }
    if (path == '/iqdb_queries.json') {
      return _json(iqdbPayload);
    }
    if (path == '/uploads.json' && options.method == 'POST') {
      if (options.data is FormData) {
        final form = options.data as FormData;
        uploadedFormFields.add(Map<String, String>.fromEntries(form.fields));
      }
      if (uploadHandler != null) {
        final (code, payload) = uploadHandler!(options);
        return _json(payload, statusCode: code);
      }
      return _json(uploadPayload, statusCode: uploadStatusCode);
    }
    if (path == '/pools.json' && options.method == 'POST') {
      final body = Map<String, dynamic>.from(options.data as Map);
      createdPoolPayload = body;
      final postIds = (body['pool[post_ids_string]'] as String? ?? '')
          .split(' ')
          .map(int.tryParse)
          .whereType<int>()
          .toList();
      return _json(
        {
          'id': 5050,
          'name': body['pool[name]'] ?? 'New_Pool',
          'category': body['pool[category]'] ?? 'series',
          'post_ids': postIds,
          'post_count': postIds.length,
        },
        statusCode: 201,
      );
    }
    if (path == '/pools/777.json' && options.method == 'GET') {
      return _json({
        'id': 777,
        'name': 'Existing_Comic',
        'category': 'series',
        'post_ids': [1001],
        'post_count': 1,
      });
    }
    if (path == '/pool_element.json' && options.method == 'POST') {
      final body = Map<String, dynamic>.from(options.data as Map);
      addedPoolElements.add(body);
      return _json(
        {
          'id': 777,
          'name': 'Existing_Comic',
          'category': 'series',
          'post_count': 1 + addedPoolElements.length,
        },
        statusCode: 201,
      );
    }
    if (path == '/posts.json') {
      return _json({'posts': []});
    }
    return _json({});
  }

  ResponseBody _json(Object data, {int statusCode = 200}) {
    return ResponseBody.fromString(
      jsonEncode(data),
      statusCode,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<(AccountRepository, SharedPreferences)> _createAccountRepo({
  bool signedIn = true,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final repo = AccountRepository(prefs);
  await repo.load();
  if (signedIn) {
    await repo.saveAndActivate(
      host: 'https://e621.net',
      username: 'artist_user',
      apiKey: 'api_key_value',
    );
  }
  return (repo, prefs);
}

E621ApiClient _createApiClient(_RoutingAdapter adapter) {
  final dio = Dio()..httpClientAdapter = adapter;
  return E621ApiClient(
    dio: dio,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
  );
}

void main() {
  testWidgets(
    'shows uploading guidelines warning with URL and opens link when tapped',
    (tester) async {
      final (accountRepo, _) = await _createAccountRepo(signedIn: true);
      final adapter = _RoutingAdapter();
      final openedUrls = <Uri>[];

      await tester.pumpWidget(
        MaterialApp(
          home: UploadPostScreen(
            accountRepository: accountRepo,
            apiClient: _createApiClient(adapter),
            storageService: _FakeUploadStorageService(),
            onOpenUrl: (uri) async {
              openedUrls.add(uri);
              return true;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('upload_guidelines_warning_card')),
        findsOneWidget,
      );
      expect(find.textContaining(e621UploadingGuidelinesUrl), findsOneWidget);
      expect(
        find.byKey(const ValueKey('upload_quota_text')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('upload_guidelines_button')));
      await tester.pumpAndSettle();

      expect(openedUrls, [Uri.parse(e621UploadingGuidelinesUrl)]);
    },
  );

  testWidgets(
    'hides uploading guidelines warning immediately when selected and never shows it again on subsequent opens',
    (tester) async {
      final (accountRepo, prefs) = await _createAccountRepo(signedIn: true);
      final settingsRepo = SettingsRepository(prefs);
      await settingsRepo.load();
      final adapter = _RoutingAdapter();
      final openedUrls = <Uri>[];

      // First visit: warning card is shown.
      await tester.pumpWidget(
        MaterialApp(
          home: UploadPostScreen(
            accountRepository: accountRepo,
            apiClient: _createApiClient(adapter),
            storageService: _FakeUploadStorageService(),
            settingsRepository: settingsRepo,
            onOpenUrl: (uri) async {
              openedUrls.add(uri);
              return true;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('upload_guidelines_warning_card')),
        findsOneWidget,
      );

      // Selecting the acknowledgement checkbox hides the warning immediately and persists it.
      await tester.tap(
        find.byKey(const ValueKey('upload_guidelines_ack_checkbox')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('upload_guidelines_warning_card')),
        findsNothing,
      );
      expect(settingsRepo.settings.hasAcknowledgedUploadGuidelines, isTrue);

      // Guidelines remain reachable via the AppBar icon button if needed.
      await tester.tap(
        find.byKey(const ValueKey('upload_guidelines_appbar_button')),
      );
      await tester.pumpAndSettle();
      expect(openedUrls, [Uri.parse(e621UploadingGuidelinesUrl)]);

      // Re-opening UploadPostScreen (even with a freshly loaded SettingsRepository) never shows the warning again.
      final reloadedSettings = SettingsRepository(prefs);
      await reloadedSettings.load();
      expect(reloadedSettings.settings.hasAcknowledgedUploadGuidelines, isTrue);

      await tester.pumpWidget(
        MaterialApp(
          home: UploadPostScreen(
            key: const ValueKey('second_upload_screen_instance'),
            accountRepository: accountRepo,
            apiClient: _createApiClient(adapter),
            storageService: _FakeUploadStorageService(),
            settingsRepository: reloadedSettings,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('upload_guidelines_warning_card')),
        findsNothing,
      );

      // Filling media, rating, and tags immediately enables upload without any warning gate.
      Future<void> scrollTo(Finder finder, {double delta = 250}) async {
        await tester.scrollUntilVisible(
          finder,
          delta,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
      }

      await scrollTo(find.text('Direct URL'));
      await tester.tap(find.text('Direct URL'));
      await tester.pumpAndSettle();

      final urlInput = find.byKey(const ValueKey('upload_direct_url_input'));
      await scrollTo(urlInput);
      await tester.enterText(urlInput, 'https://d.furaffinity.net/art/fox.png');
      await tester.pumpAndSettle();

      final ratingSafe = find.byKey(const ValueKey('upload_rating_s'));
      await scrollTo(ratingSafe);
      await tester.tap(ratingSafe);
      await tester.pumpAndSettle();

      final tagsInput = find.byKey(const ValueKey('upload_tags_input'));
      await scrollTo(tagsInput);
      await tester.enterText(tagsInput, 'fox solo');
      await tester.pumpAndSettle();

      final submitFinder = find.byKey(const ValueKey('upload_submit_button'));
      await scrollTo(submitFinder);
      final submitBtn = tester.widget<FilledButton>(submitFinder);
      expect(submitBtn.onPressed, isNotNull);
    },
  );

  testWidgets(
    'requires guidelines acknowledgement, media, rating, and tags before uploading and opens created post',
    (tester) async {
      final (accountRepo, _) = await _createAccountRepo(signedIn: true);
      final adapter = _RoutingAdapter(
        iqdbPayload: [
          {
            'post_id': 424242,
            'score': 94.2,
          },
        ],
      );
      final openedPosts = <(int, PostSummary?)>[];

      await tester.pumpWidget(
        MaterialApp(
          home: UploadPostScreen(
            accountRepository: accountRepo,
            apiClient: _createApiClient(adapter),
            storageService: _FakeUploadStorageService(),
            onOpenPost: (postId, summary) async {
              openedPosts.add((postId, summary));
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> scrollTo(Finder finder, {double delta = 250}) async {
        await tester.scrollUntilVisible(
          finder,
          delta,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
      }

      FilledButton submitButton() => tester.widget<FilledButton>(
        find.byKey(const ValueKey('upload_submit_button')),
      );

      // Initially submit is disabled.
      final submitFinder = find.byKey(const ValueKey('upload_submit_button'));
      await scrollTo(submitFinder);
      expect(submitButton().onPressed, isNull);

      // Scroll back to media section, switch to Direct URL mode and enter a URL.
      await scrollTo(find.text('Direct URL'), delta: -250);
      await tester.tap(find.text('Direct URL'));
      await tester.pumpAndSettle();

      final urlInput = find.byKey(const ValueKey('upload_direct_url_input'));
      await scrollTo(urlInput);
      await tester.enterText(urlInput, 'https://d.furaffinity.net/art/fox.png');
      await tester.pumpAndSettle();

      // Whitelist check works.
      final whitelistBtn = find.byKey(
        const ValueKey('upload_check_whitelist_button'),
      );
      await scrollTo(whitelistBtn);
      await tester.tap(whitelistBtn);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('upload_whitelist_result')), findsOneWidget);
      expect(find.textContaining('allowed for direct upload'), findsOneWidget);

      // IQDB check displays matching post card.
      final iqdbBtn = find.byKey(const ValueKey('upload_iqdb_check_button'));
      await scrollTo(iqdbBtn);
      await tester.tap(iqdbBtn);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('upload_iqdb_matches_card')), findsOneWidget);
      expect(find.textContaining('Post #424242'), findsOneWidget);

      // Select rating and enter tags, but still disabled without guidelines checkbox.
      final ratingSafe = find.byKey(const ValueKey('upload_rating_s'));
      await scrollTo(ratingSafe);
      await tester.tap(ratingSafe);
      await tester.pumpAndSettle();

      final tagsInput = find.byKey(const ValueKey('upload_tags_input'));
      await scrollTo(tagsInput);
      await tester.enterText(tagsInput, 'fox solo blue_eyes standing');
      await tester.pumpAndSettle();

      await scrollTo(submitFinder);
      expect(submitButton().onPressed, isNull);

      // Scroll back up to acknowledge the uploading guidelines checkbox.
      final ackCheckbox = find.byKey(
        const ValueKey('upload_guidelines_ack_checkbox'),
      );
      await scrollTo(ackCheckbox, delta: -250);
      await tester.tap(ackCheckbox);
      await tester.pumpAndSettle();

      // Warning card hides immediately once selected.
      expect(
        find.byKey(const ValueKey('upload_guidelines_warning_card')),
        findsNothing,
      );

      // Scroll to submit button; now enabled.
      await scrollTo(submitFinder);
      expect(submitButton().onPressed, isNotNull);

      await tester.tap(submitFinder);
      await tester.pumpAndSettle();

      await scrollTo(find.byKey(const ValueKey('upload_success_card')));
      expect(find.byKey(const ValueKey('upload_success_card')), findsOneWidget);
      expect(
        find.text('Upload complete! Created Post #987654.'),
        findsOneWidget,
      );

      final openPostBtn = find.byKey(const ValueKey('upload_open_post_button'));
      await scrollTo(openPostBtn);
      await tester.tap(openPostBtn);
      await tester.pumpAndSettle();

      expect(openedPosts, hasLength(1));
      expect(openedPosts.single.$1, 987654);
    },
  );

  testWidgets('handles 412 duplicate response with View Post button', (
    tester,
  ) async {
    final (accountRepo, _) = await _createAccountRepo(signedIn: true);
    final adapter = _RoutingAdapter(
      uploadStatusCode: 412,
      uploadPayload: const {
        'success': false,
        'reason': 'duplicate',
        'post_id': 771122,
        'message': 'duplicate of post #771122',
      },
    );
    final openedPostIds = <int>[];

    await tester.pumpWidget(
      MaterialApp(
        home: UploadPostScreen(
          accountRepository: accountRepo,
          apiClient: _createApiClient(adapter),
          storageService: _FakeUploadStorageService(),
          onOpenPost: (postId, _) async => openedPostIds.add(postId),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> scrollTo(Finder finder, {double delta = 250}) async {
      await tester.scrollUntilVisible(
        finder,
        delta,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
    }

    await scrollTo(find.byKey(const ValueKey('upload_guidelines_ack_checkbox')));
    await tester.tap(find.byKey(const ValueKey('upload_guidelines_ack_checkbox')));
    await tester.pumpAndSettle();

    await scrollTo(find.text('Direct URL'), delta: -250);
    await tester.tap(find.text('Direct URL'));
    await tester.pumpAndSettle();

    final urlInput = find.byKey(const ValueKey('upload_direct_url_input'));
    await scrollTo(urlInput);
    await tester.enterText(urlInput, 'https://d.furaffinity.net/art/dup.png');
    await tester.pumpAndSettle();

    final ratingSafe = find.byKey(const ValueKey('upload_rating_s'));
    await scrollTo(ratingSafe);
    await tester.tap(ratingSafe);
    await tester.pumpAndSettle();

    final tagsInput = find.byKey(const ValueKey('upload_tags_input'));
    await scrollTo(tagsInput);
    await tester.enterText(tagsInput, 'wolf solo');
    await tester.pumpAndSettle();

    final submitFinder = find.byKey(const ValueKey('upload_submit_button'));
    await scrollTo(submitFinder);
    await tester.tap(submitFinder);
    await tester.pumpAndSettle();

    await scrollTo(find.byKey(const ValueKey('upload_rejected_card')));
    expect(find.byKey(const ValueKey('upload_rejected_card')), findsOneWidget);
    expect(find.textContaining('View Post #771122'), findsOneWidget);

    final dupBtn = find.byKey(const ValueKey('upload_open_duplicate_button'));
    await scrollTo(dupBtn);
    await tester.tap(dupBtn);
    await tester.pumpAndSettle();

    expect(openedPostIds, [771122]);
  });

  testWidgets('blocks uploading for anonymous accounts', (tester) async {
    final (accountRepo, _) = await _createAccountRepo(signedIn: false);
    final adapter = _RoutingAdapter();

    await tester.pumpWidget(
      MaterialApp(
        home: UploadPostScreen(
          accountRepository: accountRepo,
          apiClient: _createApiClient(adapter),
          storageService: _FakeUploadStorageService(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('upload_signin_required_card')),
      findsOneWidget,
    );
  });

  testWidgets('SearchScreen drawer opens UploadPostScreen', (tester) async {
    final (accountRepo, prefs) = await _createAccountRepo(signedIn: true);
    final settingsRepo = SettingsRepository(prefs);
    await settingsRepo.load();
    final adapter = _RoutingAdapter();

    await tester.pumpWidget(
      MaterialApp(
        home: SearchScreen(
          accountRepository: accountRepo,
          settingsRepository: settingsRepo,
          apiClient: _createApiClient(adapter),
          storageService: _FakeUploadStorageService(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Open drawer.
    final scaffoldState = tester.firstState<ScaffoldState>(
      find.byType(Scaffold),
    );
    scaffoldState.openDrawer();
    await tester.pumpAndSettle();

    final uploadTile = find.byKey(const ValueKey('drawer_upload_post_tile'));
    await tester.scrollUntilVisible(
      uploadTile,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(uploadTile, findsOneWidget);

    await tester.tap(uploadTile);
    await tester.pumpAndSettle();

    expect(find.byType(UploadPostScreen), findsOneWidget);
    expect(
      find.byKey(const ValueKey('upload_guidelines_warning_card')),
      findsOneWidget,
    );
  });

  testWidgets(
    'Batch / Pool mode merges shared + per-post tags, sorts naturally, uploads in order, and creates a new pool',
    (tester) async {
      final (accountRepo, _) = await _createAccountRepo(signedIn: true);
      var nextPostId = 3001;
      final adapter = _RoutingAdapter(
        uploadHandler: (_) {
          final id = nextPostId++;
          return (200, {'success': true, 'post_id': id, 'upload_id': id});
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          home: UploadPostScreen(
            accountRepository: accountRepo,
            apiClient: _createApiClient(adapter),
            storageService: _FakeUploadStorageService(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> scrollTo(Finder finder, {double delta = 250}) async {
        await tester.scrollUntilVisible(
          finder,
          delta,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
      }

      // Acknowledge guidelines first.
      await tester.tap(
        find.byKey(const ValueKey('upload_guidelines_ack_checkbox')),
      );
      await tester.pumpAndSettle();

      // Switch to Batch / Pool mode.
      await scrollTo(find.text('Batch / Pool'));
      await tester.tap(find.text('Batch / Pool'));
      await tester.pumpAndSettle();

      // Configure shared rating and shared tags.
      await scrollTo(find.byKey(const ValueKey('batch_shared_rating_s')));
      await tester.tap(find.byKey(const ValueKey('batch_shared_rating_s')));
      await tester.pumpAndSettle();

      await scrollTo(find.byKey(const ValueKey('batch_shared_tags_input')));
      await tester.enterText(
        find.byKey(const ValueKey('batch_shared_tags_input')),
        'artist:test_comic wolf fox comic',
      );
      await tester.pumpAndSettle();

      // Select New Pool and enter pool name.
      await scrollTo(find.text('New Pool'));
      await tester.tap(find.text('New Pool'));
      await tester.pumpAndSettle();

      await scrollTo(find.byKey(const ValueKey('batch_pool_name_input')));
      await tester.enterText(
        find.byKey(const ValueKey('batch_pool_name_input')),
        'Test Wolf Comic',
      );
      await tester.pumpAndSettle();

      // Add 3 direct URLs out of numeric order.
      await scrollTo(find.byKey(const ValueKey('batch_add_urls_button')));
      await tester.tap(find.byKey(const ValueKey('batch_add_urls_button')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('batch_urls_dialog_input')),
        'https://example.com/page_10.png\nhttps://example.com/page_2.png\nhttps://example.com/page_1.png',
      );
      await tester.tap(find.byKey(const ValueKey('batch_urls_dialog_add')));
      await tester.pumpAndSettle();

      // Natural sort puts page_1, page_2, page_10 in exact comic order.
      await scrollTo(find.byKey(const ValueKey('batch_sort_natural_button')));
      await tester.tap(find.byKey(const ValueKey('batch_sort_natural_button')));
      await tester.pumpAndSettle();

      // Expand item #1 (page_1.png) and add per-post tag + exclude -fox + override rating to q.
      await scrollTo(find.byKey(const ValueKey('batch_item_expand_0')));
      await tester.tap(find.byKey(const ValueKey('batch_item_expand_0')));
      await tester.pumpAndSettle();

      await scrollTo(find.byKey(const ValueKey('batch_item_rating_0_q')));
      await tester.tap(find.byKey(const ValueKey('batch_item_rating_0_q')));
      await tester.pumpAndSettle();

      await scrollTo(find.byKey(const ValueKey('batch_item_tags_0')));
      await tester.enterText(
        find.byKey(const ValueKey('batch_item_tags_0')),
        'cover -fox',
      );
      await tester.pumpAndSettle();

      // Upload batch & create pool.
      final submitBtn = find.byKey(const ValueKey('batch_submit_button'));
      await scrollTo(submitBtn);
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();

      await scrollTo(find.byKey(const ValueKey('batch_summary_card')));
      expect(find.byKey(const ValueKey('batch_summary_card')), findsOneWidget);
      expect(
        find.text('Created Pool #5050: Test Wolf Comic (3 posts)'),
        findsOneWidget,
      );

      // Verify exact upload order, merged tags, and rating override.
      expect(adapter.uploadedFormFields, hasLength(3));
      expect(
        adapter.uploadedFormFields[0]['upload[direct_url]'],
        'https://example.com/page_1.png',
      );
      expect(adapter.uploadedFormFields[0]['upload[rating]'], 'q');
      expect(
        adapter.uploadedFormFields[0]['upload[tag_string]'],
        'artist:test_comic wolf comic cover',
      );
      expect(
        adapter.uploadedFormFields[1]['upload[direct_url]'],
        'https://example.com/page_2.png',
      );
      expect(adapter.uploadedFormFields[1]['upload[rating]'], 's');
      expect(
        adapter.uploadedFormFields[1]['upload[tag_string]'],
        'artist:test_comic wolf fox comic',
      );
      expect(
        adapter.uploadedFormFields[2]['upload[direct_url]'],
        'https://example.com/page_10.png',
      );

      // Verify new pool created with exact post ID order.
      expect(adapter.createdPoolPayload, isNotNull);
      expect(adapter.createdPoolPayload!['pool[name]'], 'Test Wolf Comic');
      expect(
        adapter.createdPoolPayload!['pool[post_ids_string]'],
        '3001 3002 3003',
      );
    },
  );

  testWidgets(
    'Batch / Pool mode looks up an existing pool and appends uploaded + duplicate posts in order',
    (tester) async {
      final (accountRepo, _) = await _createAccountRepo(signedIn: true);
      var callIndex = 0;
      final adapter = _RoutingAdapter(
        uploadHandler: (_) {
          callIndex++;
          if (callIndex == 1) {
            return (200, {'success': true, 'post_id': 4101, 'upload_id': 1});
          }
          // Second item already exists on e621 (412 duplicate).
          return (
            412,
            {
              'success': false,
              'reason': 'duplicate',
              'post_id': 4102,
              'message': 'duplicate of post #4102',
            },
          );
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          home: UploadPostScreen(
            accountRepository: accountRepo,
            apiClient: _createApiClient(adapter),
            storageService: _FakeUploadStorageService(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> scrollTo(Finder finder, {double delta = 250}) async {
        await tester.scrollUntilVisible(
          finder,
          delta,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
      }

      await tester.tap(
        find.byKey(const ValueKey('upload_guidelines_ack_checkbox')),
      );
      await tester.pumpAndSettle();

      await scrollTo(find.text('Batch / Pool'));
      await tester.tap(find.text('Batch / Pool'));
      await tester.pumpAndSettle();

      await scrollTo(find.byKey(const ValueKey('batch_shared_rating_s')));
      await tester.tap(find.byKey(const ValueKey('batch_shared_rating_s')));
      await tester.pumpAndSettle();

      await scrollTo(find.byKey(const ValueKey('batch_shared_tags_input')));
      await tester.enterText(
        find.byKey(const ValueKey('batch_shared_tags_input')),
        'fox solo',
      );
      await tester.pumpAndSettle();

      // Choose Existing Pool #777 and look it up.
      await scrollTo(find.text('Existing'));
      await tester.tap(find.text('Existing'));
      await tester.pumpAndSettle();

      await scrollTo(find.byKey(const ValueKey('batch_existing_pool_id_input')));
      await tester.enterText(
        find.byKey(const ValueKey('batch_existing_pool_id_input')),
        '777',
      );
      await tester.pumpAndSettle();

      await scrollTo(find.byKey(const ValueKey('batch_lookup_pool_button')));
      await tester.tap(find.byKey(const ValueKey('batch_lookup_pool_button')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('batch_resolved_pool_banner')),
        findsOneWidget,
      );
      expect(find.textContaining('Existing Comic'), findsOneWidget);

      // Add 2 direct URLs.
      await scrollTo(find.byKey(const ValueKey('batch_add_urls_button')));
      await tester.tap(find.byKey(const ValueKey('batch_add_urls_button')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('batch_urls_dialog_input')),
        'https://example.com/a.png\nhttps://example.com/b.png',
      );
      await tester.tap(find.byKey(const ValueKey('batch_urls_dialog_add')));
      await tester.pumpAndSettle();

      final submitBtn = find.byKey(const ValueKey('batch_submit_button'));
      await scrollTo(submitBtn);
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();

      await scrollTo(find.byKey(const ValueKey('batch_summary_card')));
      expect(
        find.text('Added 2 post(s) to Pool #777: Existing Comic'),
        findsOneWidget,
      );
      expect(adapter.addedPoolElements, [
        {'pool_id': '777', 'post_id': '4101'},
        {'pool_id': '777', 'post_id': '4102'},
      ]);
    },
  );

  testWidgets(
    'Batch / Pool mode supports native multi-file picker and copying shared tags into every post',
    (tester) async {
      final (accountRepo, _) = await _createAccountRepo(signedIn: true);
      final adapter = _RoutingAdapter();
      final storage = _FakeUploadStorageService(
        pickedFilesToReturn: const [
          PickedMediaFile(
            path: '/tmp/comic_p1.png',
            name: 'comic_p1.png',
            sizeBytes: 12000,
            mimeType: 'image/png',
          ),
          PickedMediaFile(
            path: '/tmp/comic_p2.png',
            name: 'comic_p2.png',
            sizeBytes: 14000,
            mimeType: 'image/png',
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: UploadPostScreen(
            accountRepository: accountRepo,
            apiClient: _createApiClient(adapter),
            storageService: storage,
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> scrollTo(Finder finder, {double delta = 250}) async {
        await tester.scrollUntilVisible(
          finder,
          delta,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
      }

      await scrollTo(find.text('Batch / Pool'));
      await tester.tap(find.text('Batch / Pool'));
      await tester.pumpAndSettle();

      await scrollTo(find.byKey(const ValueKey('batch_add_files_button')));
      await tester.tap(find.byKey(const ValueKey('batch_add_files_button')));
      await tester.pumpAndSettle();

      expect(find.text('Posts queue (2)'), findsOneWidget);
      expect(find.textContaining('comic_p1.png'), findsOneWidget);
      expect(find.textContaining('comic_p2.png'), findsOneWidget);

      await scrollTo(
        find.byKey(const ValueKey('batch_shared_tags_input')),
        delta: -250,
      );
      await tester.enterText(
        find.byKey(const ValueKey('batch_shared_tags_input')),
        'wolf comic',
      );
      await tester.pumpAndSettle();

      await scrollTo(
        find.byKey(const ValueKey('batch_copy_shared_to_items_button')),
      );
      await tester.tap(
        find.byKey(const ValueKey('batch_copy_shared_to_items_button')),
      );
      await tester.pumpAndSettle();

      await scrollTo(find.byKey(const ValueKey('batch_item_expand_1')));
      await tester.tap(find.byKey(const ValueKey('batch_item_expand_1')));
      await tester.pumpAndSettle();

      final item1Tags = tester.widget<TextField>(
        find.byKey(const ValueKey('batch_item_tags_1')),
      );
      expect(item1Tags.controller?.text, 'wolf comic');
    },
  );

  testWidgets(
    'Batch / Pool Review 1-by-1 screen supports stepping through pages, per-post IQDB checks, and syncing edits back',
    (tester) async {
      final (accountRepo, _) = await _createAccountRepo(signedIn: true);
      final adapter = _RoutingAdapter(
        iqdbPayload: const [
          {'post_id': 919191, 'score': 97.3},
        ],
      );
      final openedPostIds = <int>[];

      await tester.pumpWidget(
        MaterialApp(
          home: UploadPostScreen(
            accountRepository: accountRepo,
            apiClient: _createApiClient(adapter),
            storageService: _FakeUploadStorageService(),
            onOpenPost: (postId, _) async => openedPostIds.add(postId),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> scrollTo(Finder finder, {double delta = 250}) async {
        await tester.scrollUntilVisible(
          finder,
          delta,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
      }

      await scrollTo(find.text('Batch / Pool'));
      await tester.tap(find.text('Batch / Pool'));
      await tester.pumpAndSettle();

      await scrollTo(find.byKey(const ValueKey('batch_shared_tags_input')));
      await tester.enterText(
        find.byKey(const ValueKey('batch_shared_tags_input')),
        'comic wolf',
      );
      await tester.pumpAndSettle();

      await scrollTo(find.byKey(const ValueKey('batch_add_urls_button')));
      await tester.tap(find.byKey(const ValueKey('batch_add_urls_button')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('batch_urls_dialog_input')),
        'https://example.com/p1.png\nhttps://example.com/p2.png',
      );
      await tester.tap(find.byKey(const ValueKey('batch_urls_dialog_add')));
      await tester.pumpAndSettle();

      // Launch step-by-step Review & Tag screen.
      await scrollTo(
        find.byKey(const ValueKey('batch_review_one_by_one_button')),
      );
      await tester.tap(
        find.byKey(const ValueKey('batch_review_one_by_one_button')),
      );
      await tester.pumpAndSettle();

      expect(find.text('Review & Tag (1 / 2)'), findsOneWidget);

      // Run per-post IQDB duplicate check inside Review screen.
      final reviewIqdb = find.byKey(const ValueKey('review_iqdb_button'));
      await tester.ensureVisible(reviewIqdb);
      await tester.tap(reviewIqdb);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('review_iqdb_matches_card')),
        findsOneWidget,
      );
      expect(find.textContaining('Post #919191'), findsOneWidget);
      await tester.tap(find.textContaining('Post #919191'));
      await tester.pumpAndSettle();
      expect(openedPostIds, [919191]);

      // Edit page 1 tags & rating inside Review screen.
      await scrollTo(find.byKey(const ValueKey('review_rating_e')));
      await tester.tap(find.byKey(const ValueKey('review_rating_e')));
      await tester.pumpAndSettle();

      await scrollTo(find.byKey(const ValueKey('review_tags_input')));
      await tester.enterText(
        find.byKey(const ValueKey('review_tags_input')),
        'page_1',
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Effective merged tags: comic wolf page_1'),
        findsOneWidget,
      );

      // Move to page 2 and tag it.
      await tester.tap(find.byKey(const ValueKey('review_next_button')));
      await tester.pumpAndSettle();
      expect(find.text('Review & Tag (2 / 2)'), findsOneWidget);

      await scrollTo(find.byKey(const ValueKey('review_tags_input')));
      await tester.enterText(
        find.byKey(const ValueKey('review_tags_input')),
        'page_2',
      );
      await tester.pumpAndSettle();

      // Finish review and return to BatchUploadSection.
      await tester.tap(find.byKey(const ValueKey('review_done_button')));
      await tester.pumpAndSettle();

      // Verify edits & IQDB match persisted back onto queue item #0 and inline IQDB works on item #1.
      await scrollTo(find.byKey(const ValueKey('batch_item_expand_0')));
      await tester.tap(find.byKey(const ValueKey('batch_item_expand_0')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('batch_item_iqdb_matches_0')),
        findsOneWidget,
      );
      final item0Tags = tester.widget<TextField>(
        find.byKey(const ValueKey('batch_item_tags_0')),
      );
      expect(item0Tags.controller?.text, 'page_1');

      await scrollTo(find.byKey(const ValueKey('batch_item_expand_1')));
      await tester.tap(find.byKey(const ValueKey('batch_item_expand_1')));
      await tester.pumpAndSettle();

      await scrollTo(find.byKey(const ValueKey('batch_item_iqdb_button_1')));
      await tester.tap(find.byKey(const ValueKey('batch_item_iqdb_button_1')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('batch_item_iqdb_matches_1')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'minimal upload layout docks submit bar and shows optional fields directly at bottom',
    (tester) async {
      final (accountRepo, prefs) = await _createAccountRepo(signedIn: true);
      await prefs.setBool('e305.settings.upload_guidelines_ack.v1', true);
      final settingsRepo = SettingsRepository(prefs);
      await settingsRepo.load();
      final adapter = _RoutingAdapter();

      await tester.pumpWidget(
        MaterialApp(
          home: UploadPostScreen(
            accountRepository: accountRepo,
            apiClient: _createApiClient(adapter),
            storageService: _FakeUploadStorageService(),
            settingsRepository: settingsRepo,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Sticky Upload Post submit button is immediately visible without scrolling.
      expect(
        find.byKey(const ValueKey('upload_submit_button')),
        findsOneWidget,
      );

      // Optional fields sit directly at the bottom without a More options wrapper.
      expect(
        find.byKey(const ValueKey('upload_more_options_tile')),
        findsNothing,
      );
      final descriptionField = find.byKey(
        const ValueKey('upload_description_input'),
      );
      await tester.scrollUntilVisible(
        descriptionField,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(descriptionField, findsOneWidget);

      final pendingSwitch = find.byKey(
        const ValueKey('upload_as_pending_switch'),
      );
      await tester.scrollUntilVisible(
        pendingSwitch,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(pendingSwitch, findsOneWidget);

      // Batch / Pool tab also shows shared optional fields directly at the bottom.
      await tester.tap(find.text('Batch / Pool'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('batch_shared_more_options_tile')),
        findsNothing,
      );
      final batchDescription = find.byKey(
        const ValueKey('batch_shared_description_input'),
      );
      await tester.scrollUntilVisible(
        batchDescription,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(batchDescription, findsOneWidget);
    },
  );
}
