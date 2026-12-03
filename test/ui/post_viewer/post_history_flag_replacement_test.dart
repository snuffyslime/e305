import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/posts/post_history_flag_replacement_api.dart';
import 'package:e305/data/storage/app_storage_service.dart';
import 'package:e305/ui/listings/listing_scaffold_widgets.dart';
import 'package:e305/ui/post_viewer/post_flag_and_appeals_sheets.dart';
import 'package:e305/ui/post_viewer/post_replacements_sheet.dart';
import 'package:e305/ui/post_viewer/post_versions_sheet.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _RecordedRequest {
  _RecordedRequest({
    required this.method,
    required this.path,
    required this.queryParameters,
    required this.data,
    required this.headers,
  });

  final String method;
  final String path;
  final Map<String, dynamic> queryParameters;
  final Object? data;
  final Map<String, dynamic> headers;
}

class _MockAdapter implements HttpClientAdapter {
  final List<_RecordedRequest> requests = [];
  Future<ResponseBody> Function(RequestOptions options)? handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(
      _RecordedRequest(
        method: options.method.toUpperCase(),
        path: options.uri.path,
        queryParameters: Map<String, dynamic>.from(options.queryParameters),
        data: options.data,
        headers: Map<String, dynamic>.from(options.headers),
      ),
    );
    if (handler != null) {
      return handler!(options);
    }
    return _jsonResponse(const <Object>[]);
  }

  @override
  void close({bool force = false}) {}
}

class _FakeStorageService implements AppStorageService {
  _FakeStorageService({this.pickedFile});

  final PickedMediaFile? pickedFile;
  int pickMediaFileCalls = 0;

  @override
  bool get supportsNativeDirectoryPicker => false;

  @override
  bool get supportsNativeFilePicker => true;

  @override
  Future<PickedMediaFile?> pickMediaFile() async {
    pickMediaFileCalls++;
    return pickedFile;
  }

  @override
  Future<List<PickedMediaFile>> pickMediaFiles() async =>
      pickedFile == null ? const [] : [pickedFile!];

  @override
  Future<PickedDirectory?> pickDirectory() async => null;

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
  }) async => StoredFileWriteResult(name: fileName, location: sourcePath);

  @override
  Future<List<StoredFileEntry>> listFiles(String directory) async => const [];

  @override
  Future<StoredFileWriteResult> renameFile({
    required String directory,
    required StoredFileEntry entry,
    required String newFileName,
  }) async =>
      StoredFileWriteResult(name: newFileName, location: entry.location);

  @override
  String describeDirectory(
    String? directory, {
    String? label,
    required String defaultDescription,
  }) => label ?? directory ?? defaultDescription;
}

ResponseBody _jsonResponse(Object? body, {int statusCode = 200}) {
  final text = body == null ? '' : jsonEncode(body);
  return ResponseBody.fromString(
    text,
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/json; charset=utf-8'],
    },
  );
}

SiteAccount _signedInAccount({String username = 'snuffy'}) => SiteAccount(
  id: 'acc_1',
  host: 'https://e926.net',
  username: username,
  apiKey: 'secret_key',
);

E621ApiClient _createClient(_MockAdapter adapter) {
  final dio = Dio()..httpClientAdapter = adapter;
  return E621ApiClient(
    dio: dio,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
    retryDelay: Duration.zero,
  );
}

Widget _wrapApp(Widget home) {
  return MaterialApp(
    theme: buildAppTheme(brightness: Brightness.light)
        .copyWith(platform: TargetPlatform.linux),
    home: home,
  );
}

Map<String, dynamic> _versionJson({
  required int id,
  int postId = 4200,
  int version = 2,
  int updaterId = 101,
  String updaterName = 'tag_wizard',
  List<String> addedTags = const ['fox', 'sunset'],
  List<String> removedTags = const ['wolf'],
  List<String> addedLockedTags = const [],
  List<String> removedLockedTags = const [],
  String rating = 'q',
  bool ratingChanged = true,
  int? parentId = 4100,
  bool parentChanged = true,
  String source = 'https://furaffinity.net/view/12345/',
  bool sourceChanged = true,
  String description = 'Updated artist description.',
  bool descriptionChanged = true,
  String? reason = 'Fixed species tag and parent',
  bool isHidden = false,
  String updatedAt = '2026-11-22T06:00:00.000Z',
}) {
  return {
    'id': id,
    'post_id': postId,
    'version': version,
    'updater_id': updaterId,
    'updater_name': updaterName,
    'added_tags': addedTags,
    'removed_tags': removedTags,
    'added_locked_tags': addedLockedTags,
    'removed_locked_tags': removedLockedTags,
    'rating': rating,
    'rating_changed': ratingChanged,
    'parent_id': parentId,
    'parent_changed': parentChanged,
    'source': source,
    'source_changed': sourceChanged,
    'description': description,
    'description_changed': descriptionChanged,
    'reason': reason,
    'is_hidden': isHidden,
    'updated_at': updatedAt,
  };
}

Map<String, dynamic> _flagJson({
  int id = 501,
  int postId = 4200,
  int? creatorId = 77,
  String? creatorName = 'maple_fox',
  String reason = 'Inferior version/duplicate of post #3999',
  bool isResolved = false,
  bool isDeletion = false,
  String type = 'flag',
  String? note = 'Higher res lossless PNG already uploaded.',
}) {
  return {
    'id': id,
    'post_id': postId,
    'creator_id': creatorId,
    'creator_name': creatorName,
    'reason': reason,
    'is_resolved': isResolved,
    'is_deletion': isDeletion,
    'type': type,
    'note': note,
    'created_at': '2026-11-22T05:00:00.000Z',
    'updated_at': '2026-11-22T05:00:00.000Z',
  };
}

Map<String, dynamic> _appealJson({
  required int id,
  int? creatorId = 12,
  String? creatorName = 'snuffy',
  int? claimantId = 99,
  String qtype = 'flag',
  String dispId = '4200',
  String status = 'pending',
  String reason = 'This is [b]not[/b] a duplicate of post #3999.',
  String response = 'Reviewed and approved — distinct alt version.',
}) {
  return {
    'id': id,
    'creator_id': creatorId,
    'creator_name': creatorName,
    'claimant_id': claimantId,
    'qtype': qtype,
    'disp_id': dispId,
    'status': status,
    'reason': reason,
    'response': response,
    'created_at': '2026-11-22T04:00:00.000Z',
    'updated_at': '2026-11-22T05:00:00.000Z',
  };
}

Map<String, dynamic> _replacementJson({
  required int id,
  int postId = 4200,
  int creatorId = 88,
  String? creatorName = 'pixel_fixer',
  int? approverId,
  String status = 'pending',
  String reason = 'Higher resolution PNG directly from artist.',
  String source = 'https://artist.example.com/full.png',
  String md5 = '0123456789abcdef0123456789abcdef',
  String fileExt = 'png',
  int fileSize = 3670016,
  int imageWidth = 2400,
  int imageHeight = 1800,
  String? originalUrl,
  String? replacementUrl,
  String? previewUrl,
  bool? penalizeUploaderOnApprove = false,
}) {
  return {
    'id': id,
    'post_id': postId,
    'creator_id': creatorId,
    'creator_name': creatorName,
    'approver_id': approverId,
    'status': status,
    'reason': reason,
    'source': source,
    'md5': md5,
    'file_ext': fileExt,
    'file_size': fileSize,
    'image_width': imageWidth,
    'image_height': imageHeight,
    'original_url': originalUrl,
    'replacement_url': replacementUrl,
    'preview_url': previewUrl,
    'penalize_uploader_on_approve': penalizeUploaderOnApprove,
    'created_at': '2026-11-22T03:00:00.000Z',
    'updated_at': '2026-11-22T03:30:00.000Z',
  };
}

void main() {
  group('PostHistoryFlagReplacementApi unit tests', () {
    test('parses models and dispatches version endpoints accurately', () async {
      final adapter = _MockAdapter();
      adapter.handler = (options) async {
        if (options.uri.path == '/post_versions.json') {
          return _jsonResponse([
            _versionJson(
              id: 902,
              version: 2,
              addedLockedTags: const ['conditional_dnp'],
              removedLockedTags: const ['old_lock'],
            ),
          ]);
        }
        if (options.uri.path.endsWith('/hide.json') ||
            options.uri.path.endsWith('/unhide.json')) {
          return _jsonResponse(null, statusCode: 302);
        }
        return _jsonResponse(null, statusCode: 204);
      };

      final api = PostHistoryFlagReplacementApi(_createClient(adapter));
      final account = _signedInAccount();

      final versions = await api.fetchPostVersions(
        account: account,
        postId: 4200,
        updaterName: 'tag_wizard',
        tagsAdded: 'fox',
        tagsRemoved: 'wolf',
        page: 2,
        limit: 25,
      );
      expect(versions, hasLength(1));
      expect(versions.first.addedTags, ['fox', 'sunset']);
      expect(versions.first.removedTags, ['wolf']);
      expect(versions.first.addedLockedTags, ['conditional_dnp']);
      expect(versions.first.removedLockedTags, ['old_lock']);
      expect(versions.first.ratingChanged, isTrue);
      expect(versions.first.parentId, 4100);
      expect(adapter.requests.first.queryParameters, {
        'page': 2,
        'limit': 25,
        'search[post_id]': 4200,
        'search[updater_name]': 'tag_wizard',
        'search[tags_added]': 'fox',
        'search[tags_removed]': 'wolf',
      });

      await api.undoPostVersion(account: account, versionId: 902);
      expect(adapter.requests.last.method, 'PUT');
      expect(adapter.requests.last.path, '/post_versions/902/undo.json');

      await api.revertPostToVersion(
        account: account,
        postId: 4200,
        versionId: 901,
      );
      expect(adapter.requests.last.method, 'PUT');
      expect(adapter.requests.last.path, '/posts/4200/revert.json');
      expect(adapter.requests.last.queryParameters['version_id'], 901);

      await api.hidePostVersion(account: account, versionId: 902);
      expect(adapter.requests.last.path, '/post_versions/902/hide.json');

      await api.unhidePostVersion(account: account, versionId: 902);
      expect(adapter.requests.last.path, '/post_versions/902/unhide.json');
    });

    test('handles flags, appeals, and multipart replacements', () async {
      final adapter = _MockAdapter();
      adapter.handler = (options) async {
        if (options.method == 'POST' &&
            options.uri.path == '/post_flags.json') {
          return _jsonResponse(_flagJson(id: 555), statusCode: 201);
        }
        if (options.uri.path == '/appeals.json') {
          return _jsonResponse([_appealJson(id: 11, status: 'approved')]);
        }
        if (options.uri.path == '/appeals/11.json') {
          return _jsonResponse(_appealJson(id: 11, status: 'approved'));
        }
        if (options.method == 'POST' &&
            options.uri.path == '/post_replacements.json') {
          return _jsonResponse({'success': true, 'location': '/posts/4200'});
        }
        return _jsonResponse(const <Object>[]);
      };

      final api = PostHistoryFlagReplacementApi(_createClient(adapter));
      final account = _signedInAccount();

      final createdFlag = await api.createPostFlag(
        account: account,
        postId: 4200,
        reasonName: 'inferior',
        parentId: 3999,
        note: 'Lossless version exists.',
      );
      expect(createdFlag.id, 555);
      expect(adapter.requests.last.data, {
        'post_flag[post_id]': 4200,
        'post_flag[reason_name]': 'inferior',
        'post_flag[parent_id]': 3999,
        'post_flag[note]': 'Lossless version exists.',
      });

      final appeals = await api.fetchAppeals(
        account: account,
        status: 'approved',
      );
      expect(appeals, hasLength(1));
      expect(appeals.first.status, 'approved');
      expect(
        adapter.requests.last.queryParameters['search[status]'],
        'approved',
      );

      final singleAppeal = await api.fetchAppealById(
        account: account,
        appealId: 11,
      );
      expect(singleAppeal.dispId, '4200');

      final submitResult = await api.createPostReplacement(
        account: account,
        postId: 4200,
        replacementUrl: 'https://example.com/better.png',
        reason: 'Higher resolution',
        source: 'https://artist.example.com/art',
        asPending: true,
      );
      expect(submitResult.success, isTrue);
      expect(submitResult.location, '/posts/4200');
      final req = adapter.requests.last;
      expect(req.path, '/post_replacements.json');
      expect(req.queryParameters['post_id'], 4200);
      expect(req.data, isA<FormData>());
      final form = req.data as FormData;
      final fieldsMap = Map.fromEntries(form.fields);
      expect(fieldsMap['post_id'], '4200');
      expect(
        fieldsMap['post_replacement[replacement_url]'],
        'https://example.com/better.png',
      );
      expect(fieldsMap['post_replacement[reason]'], 'Higher resolution');
      expect(
        fieldsMap['post_replacement[source]'],
        'https://artist.example.com/art',
      );
      expect(fieldsMap['post_replacement[as_pending]'], 'true');
    });
  });

  group('PostVersionsSheet & PostVersionsScreen widget tests', () {
    testWidgets(
      'renders diffs, rating transition, 1-tap Undo, Revert, and Admin Hide/Unhide',
      (tester) async {
        final adapter = _MockAdapter();
        adapter.handler = (options) async {
          if (options.uri.path == '/post_versions.json') {
            return _jsonResponse([
              _versionJson(
                id: 902,
                version: 2,
                rating: 'q',
                ratingChanged: true,
                parentId: 4100,
                parentChanged: true,
                sourceChanged: true,
                descriptionChanged: true,
                addedTags: const ['fox', 'sunset'],
                removedTags: const ['wolf'],
                reason: 'Fixed species tag and parent',
              ),
              _versionJson(
                id: 901,
                version: 1,
                rating: 's',
                ratingChanged: false,
                parentId: null,
                parentChanged: false,
                sourceChanged: false,
                descriptionChanged: false,
                addedTags: const ['wolf'],
                removedTags: const [],
                reason: null,
              ),
            ]);
          }
          if (options.uri.path.endsWith('/hide.json') ||
              options.uri.path.endsWith('/unhide.json')) {
            return _jsonResponse(null, statusCode: 302);
          }
          return _jsonResponse(null, statusCode: 204);
        };

        final client = _createClient(adapter);
        final account = _signedInAccount();
        var mutatedCount = 0;

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Builder(
                builder: (context) => FilledButton(
                  onPressed: () => showPostVersionsSheet(
                    context: context,
                    apiClient: client,
                    account: account,
                    postId: 4200,
                    isAdmin: true,
                    onPostMutated: () => mutatedCount++,
                  ),
                  child: const Text('Open history'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open history'));
        await tester.pumpAndSettle();

        expect(find.text('Edit history'), findsOneWidget);
        expect(find.text('+fox'), findsOneWidget);
        expect(find.text('+sunset'), findsOneWidget);
        expect(find.text('-wolf'), findsOneWidget);
        expect(find.text('Rating S → Q'), findsOneWidget);
        expect(find.text('Parent #4100'), findsOneWidget);
        expect(find.text('Sources updated'), findsOneWidget);
        expect(find.text('Description updated'), findsOneWidget);
        expect(
          find.text('Reason: Fixed species tag and parent'),
          findsOneWidget,
        );
        expect(find.text('tag_wizard'), findsWidgets);

        // 1-tap Undo edit
        await tester.tap(find.byKey(const ValueKey('post_version_undo_902')));
        await tester.pumpAndSettle();
        expect(
          adapter.requests.any(
            (r) =>
                r.method == 'PUT' && r.path == '/post_versions/902/undo.json',
          ),
          isTrue,
        );
        expect(mutatedCount, 1);

        // 1-tap Admin Hide -> Unhide
        await tester.tap(find.byKey(const ValueKey('post_version_hide_902')));
        await tester.pumpAndSettle();
        expect(
          adapter.requests.any(
            (r) =>
                r.method == 'PUT' && r.path == '/post_versions/902/hide.json',
          ),
          isTrue,
        );
        expect(
          find.byKey(const ValueKey('post_version_hidden_badge_902')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const ValueKey('post_version_hide_902')));
        await tester.pumpAndSettle();
        expect(
          adapter.requests.any(
            (r) =>
                r.method == 'PUT' && r.path == '/post_versions/902/unhide.json',
          ),
          isTrue,
        );

        // Clear snackbars, scroll down to v1, and tap Revert to here
        ScaffoldMessenger.of(
          tester.element(find.byKey(const ValueKey('post_versions_sheet'))),
        ).clearSnackBars();
        await tester.pumpAndSettle();
        final versionsList = find.descendant(
          of: find.byKey(const ValueKey('post_versions_sheet')),
          matching: find.byType(ListView),
        );
        await tester.drag(versionsList, const Offset(0, -350));
        await tester.pumpAndSettle();
        final revert901 = find.byKey(const ValueKey('post_version_revert_901'));
        await tester.ensureVisible(revert901);
        await tester.pumpAndSettle();
        await tester.tap(revert901);
        await tester.pumpAndSettle();
        expect(
          adapter.requests.any(
            (r) =>
                r.method == 'PUT' &&
                r.path == '/posts/4200/revert.json' &&
                r.queryParameters['version_id'] == 901,
          ),
          isTrue,
        );
        expect(mutatedCount, 2);
      },
    );

    testWidgets('PostVersionsScreen filters global changes', (tester) async {
      tester.view.physicalSize = const Size(480, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final adapter = _MockAdapter();
      adapter.handler = (options) async {
        return _jsonResponse([
          _versionJson(id: 950, postId: 7777, version: 3, updaterName: 'alice'),
        ]);
      };

      await tester.pumpWidget(
        _wrapApp(
          PostVersionsScreen(
            apiClient: _createClient(adapter),
            account: _signedInAccount(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Post Changes'), findsOneWidget);
      expect(find.text('Post #7777'), findsOneWidget);

      // Top AppBar is title-only; Filter & Refresh sit in bottom floating actions
      // alongside a swipeable ListingPagerBar.
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byType(IconButton),
        ),
        findsNothing,
      );
      expect(find.byType(ListingFloatingBottomActions), findsOneWidget);
      expect(find.byType(ListingPagerBar), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ListingFloatingBottomActions),
          matching: find.byKey(const ValueKey('post_versions_filter_toggle')),
        ),
        findsOneWidget,
      );

      // Tapping Filter opens the filter panel from the bottom in a modal sheet.
      await tester.tap(
        find.byKey(const ValueKey('post_versions_filter_toggle')),
      );
      await tester.pumpAndSettle();

      expect(find.byType(BottomSheet), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.byKey(const ValueKey('post_versions_filter_panel')),
        ),
        findsOneWidget,
      );

      await tester.enterText(
        find.byKey(const ValueKey('post_versions_filter_updater')),
        'alice',
      );
      await tester.enterText(
        find.byKey(const ValueKey('post_versions_filter_tags_added')),
        'fox',
      );
      await tester.tap(
        find.byKey(const ValueKey('post_versions_filter_apply')),
      );
      await tester.pumpAndSettle();

      expect(find.byType(BottomSheet), findsNothing);
      final lastGet = adapter.requests.last;
      expect(lastGet.queryParameters['search[updater_name]'], 'alice');
      expect(lastGet.queryParameters['search[tags_added]'], 'fox');
    });

    testWidgets(
      'PostVersionsScreen vN version badge matches adjacent Post # pill visual height',
      (tester) async {
        final adapter = _MockAdapter();
        adapter.handler = (options) async {
          return _jsonResponse([
            _versionJson(
              id: 951,
              postId: 5502078,
              version: 8,
              updaterName: 'alice',
            ),
          ]);
        };

        for (final withPostTap in [true, false]) {
          for (final scale in [1.0, 2.0]) {
            await tester.pumpWidget(
              MaterialApp(
                key: ValueKey('pv_pill_${withPostTap}_$scale'),
                theme: buildAppTheme(brightness: Brightness.dark),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!,
                ),
                home: PostVersionsScreen(
                  apiClient: _createClient(adapter),
                  account: _signedInAccount(),
                  onOpenPostId: withPostTap ? (_) {} : null,
                ),
              ),
            );
            await tester.pumpAndSettle();

            final versionSize = tester.getSize(
              find.byKey(const ValueKey('post_version_badge_951')),
            );
            final postSize = tester.getSize(
              find.byKey(const ValueKey('post_version_post_badge_951')),
            );

            expect(
              versionSize.height,
              closeTo(postSize.height, 0.5),
              reason:
                  'v8 badge height (${versionSize.height}) must match Post #5502078 (${postSize.height}) when onOpenPostId=${withPostTap ? "set" : "null"} at ${scale}x',
            );
            if (scale == 1.0) {
              expect(postSize.height, lessThan(40.0));
              expect(versionSize.height, lessThan(40.0));
            }
            expect(tester.takeException(), isNull);
          }
        }
      },
    );

    testWidgets(
      'PostVersionsScreen and showPostVersionsSheet route tag diff chips (clean tag name), Post #id, Parent #id, and updater',
      (tester) async {
        final adapter = _MockAdapter();
        adapter.handler = (options) async {
          return _jsonResponse([
            _versionJson(
              id: 960,
              postId: 4200,
              version: 4,
              updaterName: 'tagger_lynx',
              addedTags: ['+fox', 'canine'],
              removedTags: ['-old_tag'],
              addedLockedTags: ['locked_tag'],
              removedLockedTags: ['unlocked_tag'],
              parentId: 4199,
              parentChanged: true,
            ),
          ]);
        };

        final tappedTags = <String>[];
        final openedPosts = <int>[];
        final openedUsers = <String>[];

        // 1. PostVersionsScreen
        await tester.pumpWidget(
          _wrapApp(
            PostVersionsScreen(
              apiClient: _createClient(adapter),
              account: _signedInAccount(),
              onTapTag: tappedTags.add,
              onOpenPostId: openedPosts.add,
              onOpenUser: openedUsers.add,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('post_version_tag_added_960_fox')),
        );
        await tester.tap(
          find.byKey(const ValueKey('post_version_tag_removed_960_old_tag')),
        );
        await tester.tap(
          find.byKey(
            const ValueKey('post_version_locked_added_960_locked_tag'),
          ),
        );
        await tester.tap(
          find.byKey(
            const ValueKey('post_version_locked_removed_960_unlocked_tag'),
          ),
        );
        await tester.tap(
          find.byKey(const ValueKey('post_version_post_badge_960')),
        );
        await tester.tap(
          find.byKey(const ValueKey('post_version_parent_change_960')),
        );
        await tester.tap(
          find.byKey(const ValueKey('post_version_updater_960')),
        );
        await tester.pumpAndSettle();

        expect(tappedTags, ['fox', 'old_tag', 'locked_tag', 'unlocked_tag']);
        expect(openedPosts, [4200, 4199]);
        expect(openedUsers, ['tagger_lynx']);

        // 2. showPostVersionsSheet closes sheet and forwards clean tag name
        tappedTags.clear();
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Builder(
                builder: (context) => FilledButton(
                  onPressed: () => showPostVersionsSheet(
                    context: context,
                    apiClient: _createClient(adapter),
                    account: _signedInAccount(),
                    postId: 4200,
                    onTapTag: tappedTags.add,
                    onOpenPostId: openedPosts.add,
                    onOpenUser: openedUsers.add,
                  ),
                  child: const Text('Open versions sheet'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open versions sheet'));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('post_version_tag_added_960_canine')),
        );
        await tester.pumpAndSettle();

        expect(tappedTags, ['canine']);
        expect(find.byKey(const ValueKey('post_versions_sheet')), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('PostFlagBanner, showFlagPostSheet & AppealsScreen widget tests', () {
    testWidgets(
      'PostFlagBanner fetches and shows exact flag reason + creator',
      (tester) async {
        final adapter = _MockAdapter();
        adapter.handler = (options) async {
          if (options.uri.path == '/post_flags.json') {
            return _jsonResponse([_flagJson()]);
          }
          return _jsonResponse(const <Object>[]);
        };

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: PostFlagBanner(
                  apiClient: _createClient(adapter),
                  account: _signedInAccount(),
                  postId: 4200,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Flagged for deletion'), findsOneWidget);
        expect(
          find.textContaining('Inferior version/duplicate of post #3999'),
          findsOneWidget,
        );
        expect(find.text('Flagged by maple_fox'), findsOneWidget);
        expect(
          find.text('Note: Higher res lossless PNG already uploaded.'),
          findsOneWidget,
        );
        expect(
          adapter.requests.single.queryParameters['search[post_id]'],
          4200,
        );
        expect(
          adapter.requests.single.queryParameters['search[is_resolved]'],
          false,
        );
      },
    );

    testWidgets(
      'showFlagPostSheet reveals Parent Post ID for Inferior/Duplicate and posts flag',
      (tester) async {
        final adapter = _MockAdapter();
        adapter.handler = (options) async {
          if (options.method == 'POST' &&
              options.uri.path == '/post_flags.json') {
            return _jsonResponse(_flagJson(id: 601), statusCode: 201);
          }
          return _jsonResponse(const <Object>[]);
        };

        final client = _createClient(adapter);
        PostFlagItem? returnedFlag;

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Builder(
                builder: (context) => FilledButton(
                  onPressed: () async {
                    returnedFlag = await showFlagPostSheet(
                      context: context,
                      apiClient: client,
                      account: _signedInAccount(),
                      postId: 4200,
                    );
                  },
                  child: const Text('Flag post'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Flag post'));
        await tester.pumpAndSettle();

        expect(find.text('Inferior / Duplicate'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('flag_post_parent_id_field')),
          findsNothing,
        );

        // Select Inferior / Duplicate -> Parent Post ID field appears
        await tester.tap(
          find.byKey(const ValueKey('flag_reason_card_inferior')),
        );
        await tester.pumpAndSettle();

        final sheetScrollable = find
            .descendant(
              of: find.descendant(
                of: find.byKey(const ValueKey('flag_post_sheet')),
                matching: find.byType(ListView),
              ),
              matching: find.byType(Scrollable),
            )
            .first;
        final parentField = find.byKey(
          const ValueKey('flag_post_parent_id_field'),
        );
        await tester.scrollUntilVisible(
          parentField,
          200,
          scrollable: sheetScrollable,
        );
        expect(parentField, findsOneWidget);

        // Submitting without parent ID fails validation client-side
        await tester.tap(find.byKey(const ValueKey('flag_post_submit_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('flag_post_error')), findsOneWidget);
        expect(adapter.requests, isEmpty);

        // Enter parent ID + note and submit
        await tester.enterText(parentField, '3999');
        final noteField = find.byKey(const ValueKey('flag_post_note_field'));
        await tester.scrollUntilVisible(
          noteField,
          120,
          scrollable: sheetScrollable,
        );
        await tester.enterText(noteField, 'Duplicate of higher res upload.');
        await tester.tap(find.byKey(const ValueKey('flag_post_submit_button')));
        await tester.pumpAndSettle();

        expect(returnedFlag?.id, 601);
        expect(adapter.requests, hasLength(1));
        expect(adapter.requests.single.method, 'POST');
        expect(adapter.requests.single.path, '/post_flags.json');
        expect(adapter.requests.single.data, {
          'post_flag[post_id]': 4200,
          'post_flag[reason_name]': 'inferior',
          'post_flag[parent_id]': 3999,
          'post_flag[note]': 'Duplicate of higher res upload.',
        });
      },
    );

    testWidgets(
      'AppealsScreen renders DText reason/response and filters by status',
      (tester) async {
        final adapter = _MockAdapter();
        adapter.handler = (options) async {
          final status = options.queryParameters['search[status]'];
          if (status == 'approved') {
            return _jsonResponse([
              _appealJson(
                id: 22,
                status: 'approved',
                reason: 'Artist fixed colors on this version.',
                response: 'Approved — keeping both.',
              ),
            ]);
          }
          return _jsonResponse([
            _appealJson(id: 21, status: 'pending'),
            _appealJson(id: 22, status: 'approved'),
          ]);
        };

        await tester.pumpWidget(
          _wrapApp(
            AppealsScreen(
              apiClient: _createClient(adapter),
              account: _signedInAccount(),
              isJanitorPlus: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Appeal #21'), findsOneWidget);
        expect(find.text('Appeal #22'), findsOneWidget);
        expect(find.text('Staff response'), findsWidgets);
        expect(find.byType(ListingBottomSearchDock), findsOneWidget);
        expect(find.byType(ListingPagerBar), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.byType(IconButton),
          ),
          findsNothing,
        );

        await tester.tap(find.byKey(const ValueKey('appeals_filter_approved')));
        await tester.pumpAndSettle();

        expect(find.text('Appeal #22'), findsOneWidget);
        expect(find.text('Appeal #21'), findsNothing);
        expect(
          adapter.requests.last.queryParameters['search[status]'],
          'approved',
        );
        expect(find.textContaining('Approved — keeping both.'), findsOneWidget);
      },
    );
  });

  group('BeforeAfterImageSlider & PostReplacementsSheet widget tests', () {
    testWidgets(
      'BeforeAfterImageSlider drags divider and displays resolution/size pills',
      (tester) async {
        double? lastFraction;

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Center(
                child: SizedBox(
                  width: 360,
                  child: BeforeAfterImageSlider(
                    beforeWidget: Container(color: Colors.blue),
                    afterWidget: Container(color: Colors.green),
                    beforeResolution: '1200×900',
                    afterResolution: '2400×1800',
                    beforeFileSizeBytes: 1048576,
                    afterFileSizeBytes: 3670016,
                    initialPosition: 0.5,
                    onPositionChanged: (value) => lastFraction = value,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Current: 1200×900 · 1.0 MB'), findsOneWidget);
        expect(find.text('Replacement: 2400×1800 · 3.5 MB'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('before_after_slider_handle')),
          findsOneWidget,
        );

        await tester.drag(
          find.byKey(const ValueKey('before_after_slider_gesture')),
          const Offset(90, 0),
        );
        await tester.pumpAndSettle();

        expect(lastFraction, isNotNull);
        expect(lastFraction!, greaterThan(0.65));
      },
    );

    testWidgets(
      'showPostReplacementsSheet lists replacements and submits local file multipart upload',
      (tester) async {
        final tempDir = Directory.systemTemp.createTempSync('e305_rep_test_');
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });
        final tempFile = File('${tempDir.path}/upgraded.png');
        tempFile.writeAsBytesSync([137, 80, 78, 71, 13, 10, 26, 10]);

        final fakeStorage = _FakeStorageService(
          pickedFile: PickedMediaFile(
            path: tempFile.path,
            name: 'upgraded.png',
            sizeBytes: 2048000,
            mimeType: 'image/png',
          ),
        );

        final adapter = _MockAdapter();
        adapter.handler = (options) async {
          if (options.method == 'GET' &&
              options.uri.path == '/post_replacements.json') {
            return _jsonResponse([
              _replacementJson(id: 301, status: 'pending'),
              _replacementJson(id: 302, status: 'approved'),
            ]);
          }
          if (options.method == 'POST' &&
              options.uri.path == '/post_replacements.json') {
            return _jsonResponse({'success': true, 'location': '/posts/4200'});
          }
          return _jsonResponse(const <Object>[]);
        };

        final client = _createClient(adapter);
        var submittedCallbacks = 0;

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Builder(
                builder: (context) => FilledButton(
                  onPressed: () => showPostReplacementsSheet(
                    context: context,
                    apiClient: client,
                    account: _signedInAccount(),
                    storageService: fakeStorage,
                    postId: 4200,
                    currentPostWidth: 1200,
                    currentPostHeight: 900,
                    currentPostFileSize: 1048576,
                    onReplacementSubmitted: () => submittedCallbacks++,
                  ),
                  child: const Text('Open replacements'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open replacements'));
        await tester.pumpAndSettle();

        expect(find.text('Post replacements'), findsOneWidget);
        expect(find.text('Replacement #301'), findsOneWidget);
        expect(find.text('Pending'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('replacement_slider_301')),
          findsOneWidget,
        );

        // Switch to Submit replacement tab
        await tester.tap(find.text('Submit replacement'));
        await tester.pumpAndSettle();

        // Pick local file via AppStorageService
        await tester.tap(
          find.byKey(const ValueKey('replacement_pick_file_button')),
        );
        await tester.pumpAndSettle();
        expect(fakeStorage.pickMediaFileCalls, 1);
        expect(
          find.byKey(const ValueKey('replacement_picked_file_card')),
          findsOneWidget,
        );

        await tester.enterText(
          find.byKey(const ValueKey('replacement_reason_field')),
          'Lossless full-res PNG from artist.',
        );
        await tester.enterText(
          find.byKey(const ValueKey('replacement_source_field')),
          'https://furaffinity.net/view/999/',
        );
        final submitScrollable = find
            .descendant(
              of: find.descendant(
                of: find.byKey(const ValueKey('post_replacements_sheet')),
                matching: find.byType(ListView),
              ),
              matching: find.byType(Scrollable),
            )
            .first;

        final asPendingSwitch = find.byKey(
          const ValueKey('replacement_as_pending_switch'),
        );
        await tester.scrollUntilVisible(
          asPendingSwitch,
          150,
          scrollable: submitScrollable,
        );
        await tester.tap(asPendingSwitch);
        await tester.pumpAndSettle();

        final submitButton = find.byKey(
          const ValueKey('replacement_submit_button'),
        );
        await tester.scrollUntilVisible(
          submitButton,
          150,
          scrollable: submitScrollable,
        );
        await tester.tap(submitButton);
        await tester.pumpAndSettle();

        expect(submittedCallbacks, 1);
        final postReq = adapter.requests.firstWhere(
          (r) => r.method == 'POST' && r.path == '/post_replacements.json',
        );
        expect(postReq.queryParameters['post_id'], 4200);
        expect(postReq.data, isA<FormData>());
        final form = postReq.data as FormData;
        final fields = Map.fromEntries(form.fields);
        expect(fields['post_id'], '4200');
        expect(
          fields['post_replacement[reason]'],
          'Lossless full-res PNG from artist.',
        );
        expect(
          fields['post_replacement[source]'],
          'https://furaffinity.net/view/999/',
        );
        expect(fields['post_replacement[as_pending]'], 'true');
        expect(
          form.files.any((f) => f.key == 'post_replacement[replacement_file]'),
          isTrue,
        );
      },
    );
  });
}
