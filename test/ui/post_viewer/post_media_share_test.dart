import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/posts/post_view_cache.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/data/share/native_share_service.dart';
import 'package:e305/data/share/post_media_share_service.dart';
import 'package:e305/ui/post_viewer/post_share_sheet.dart';
import 'package:e305/ui/post_viewer/post_viewer_screen.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingShareService extends NativeShareService {
  _RecordingShareService();

  final List<({String text, String? subject})> sharedTexts = [];
  final List<
    ({
      String filePath,
      String? mimeType,
      String? subject,
      String? text,
      String? fallbackCopyText,
    })
  >
  sharedFiles = [];

  @override
  Future<ShareOutcome> shareText(String text, {String? subject}) async {
    sharedTexts.add((text: text, subject: subject));
    return ShareOutcome.sharedNatively;
  }

  @override
  Future<ShareOutcome> shareFile({
    required String filePath,
    String? mimeType,
    String? subject,
    String? text,
    String? fallbackCopyText,
  }) async {
    sharedFiles.add((
      filePath: filePath,
      mimeType: mimeType,
      subject: subject,
      text: text,
      fallbackCopyText: fallbackCopyText,
    ));
    return ShareOutcome.sharedNatively;
  }
}

class _FakeStreamAdapter implements HttpClientAdapter {
  _FakeStreamAdapter(this.payload);

  final Uint8List payload;
  int requestCount = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requestCount++;
    return ResponseBody(
      Stream<Uint8List>.fromIterable([payload]),
      200,
      headers: {
        HttpHeaders.contentLengthHeader: ['${payload.length}'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _StubMediaShareService extends PostMediaShareService {
  _StubMediaShareService({required NativeShareService shareService})
    : _recorder = shareService,
      super(
        shareService: shareService,
        platformOverride: TargetPlatform.android,
      );

  final NativeShareService _recorder;
  final List<PostShareMediaInfo> sharedInfos = [];

  @override
  Future<ShareOutcome> sharePostMedia(
    PostShareMediaInfo info, {
    void Function(double? progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    sharedInfos.add(info);
    onProgress?.call(0.5);
    onProgress?.call(1.0);
    return _recorder.shareFile(
      filePath: '/tmp/shared_media/${info.fileName}',
      mimeType: info.mimeType,
      subject: 'Post #${info.postId}',
      fallbackCopyText: info.mediaUrl,
    );
  }
}

class _StubShareViewerApi extends E621ApiClient {
  _StubShareViewerApi(this.details)
    : super(
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        retryDelay: Duration.zero,
      );

  final Map<int, PostDetail> details;

  @override
  Future<PostDetail> fetchPostDetail({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async => details[postId]!;

  @override
  Future<List<PostSummary>> fetchPostsByIds({
    required SiteAccount account,
    required List<int> ids,
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<String?> fetchUsername({
    required SiteAccount account,
    required int userId,
    CancelToken? cancelToken,
  }) async => 'artist_user';

  @override
  Future<dynamic> getEndpointJson({
    required SiteAccount account,
    required String path,
    Map<String, dynamic>? queryParameters,
    bool requireAuth = false,
    String authErrorMessage = 'Sign in to access this section.',
    CancelToken? cancelToken,
    ApiRequestPriority priority = ApiRequestPriority.normal,
  }) async => const <dynamic>[];
}

PostDetail _detail(
  int id, {
  String fileExt = 'png',
  String? fileUrl,
  String? sampleUrl,
  int fileSize = 1572864,
  List<String> artists = const ['sample_artist'],
}) {
  return PostDetail(
    id: id,
    createdAt: DateTime.utc(2026, 6, 1),
    updatedAt: DateTime.utc(2026, 6, 1),
    rating: 's',
    fileExt: fileExt,
    width: 1200,
    height: 900,
    fileSize: fileSize,
    md5: 'deadbeef$id',
    duration: fileExt == 'mp4' ? 12.5 : null,
    previewUrl: null,
    previewWebp: null,
    sampleUrl: sampleUrl,
    fileUrl: fileUrl,
    videoAlternates: const [],
    scoreUp: 25,
    scoreDown: 0,
    scoreTotal: 25,
    favCount: 10,
    isFavorited: false,
    ourScore: 0,
    uploaderId: 7,
    uploaderName: 'artist_user',
    parentId: null,
    childIds: const [],
    hasActiveChildren: false,
    poolIds: const [],
    tagsByCategory: {PostTagCategory.artist: artists},
    sources: const [],
    isPending: false,
    isFlagged: false,
    isDeleted: false,
    isRatingLocked: false,
    isNoteLocked: false,
    isStatusLocked: false,
  );
}

PostSummary _summary(
  int id, {
  String fileExt = 'png',
  String? fileUrl,
  String? sampleUrl,
  PostDetail? preloadedDetail,
}) {
  return PostSummary(
    id: id,
    fileExt: fileExt,
    width: 1200,
    height: 900,
    duration: fileExt == 'mp4' ? 12.5 : null,
    previewUrl: null,
    previewWebp: null,
    sampleUrl: sampleUrl,
    fileUrl: fileUrl,
    score: 25,
    favCount: 10,
    isFavorited: false,
    rating: 's',
    preloadedDetail: preloadedDetail,
  );
}

Future<(AccountRepository, SettingsRepository)> _repos() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final accounts = AccountRepository(prefs);
  final settings = SettingsRepository(prefs);
  await accounts.load();
  await settings.load();
  return (accounts, settings);
}

void main() {
  setUp(() {
    PostViewCache.instance.clear();
  });

  group('PostShareMediaInfo.resolve', () {
    test('resolves PNG image with artist filename, MIME type, and size', () {
      final detail = _detail(
        4201,
        fileExt: 'png',
        fileUrl: 'https://static1.e621.net/data/aa/bb/4201.png',
        fileSize: 1572864,
        artists: const ['fox_artist'],
      );
      final info = PostShareMediaInfo.resolve(
        summary: _summary(4201, fileExt: 'png', preloadedDetail: detail),
        detail: detail,
      );
      expect(info, isNotNull);
      expect(info!.mimeType, 'image/png');
      expect(info.fileName, 'e305_4201_fox_artist.png');
      expect(info.directShareTitle, 'Share image directly');
      expect(info.directShareSubtitle, 'PNG · 1.5 MB · Send the file itself');
      expect(info.isSampleFallback, isFalse);
    });

    test('resolves MP4 video and GIF labels and MIME types', () {
      final video = PostShareMediaInfo.resolve(
        summary: _summary(
          5001,
          fileExt: 'mp4',
          fileUrl: 'https://static1.e621.net/data/aa/bb/5001.mp4',
        ),
      );
      expect(video, isNotNull);
      expect(video!.isVideo, isTrue);
      expect(video.mimeType, 'video/mp4');
      expect(video.directShareTitle, 'Share video directly');

      final gif = PostShareMediaInfo.resolve(
        summary: _summary(
          5002,
          fileExt: 'gif',
          fileUrl: 'https://static1.e621.net/data/aa/bb/5002.gif',
        ),
      );
      expect(gif, isNotNull);
      expect(gif!.isGif, isTrue);
      expect(gif.mimeType, 'image/gif');
      expect(gif.directShareTitle, 'Share GIF directly');
    });

    test('falls back to sampleUrl when original fileUrl is absent', () {
      final info = PostShareMediaInfo.resolve(
        summary: _summary(
          6001,
          fileExt: 'png',
          fileUrl: null,
          sampleUrl: 'https://static1.e621.net/data/sample/6001.jpg',
        ),
      );
      expect(info, isNotNull);
      expect(info!.isSampleFallback, isTrue);
      expect(info.fileExt, 'jpg');
      expect(info.mimeType, 'image/jpeg');
      expect(info.directShareSubtitle, contains('Sample JPG'));
    });

    test('returns null when neither fileUrl nor sampleUrl is available', () {
      final info = PostShareMediaInfo.resolve(
        summary: _summary(7001, fileUrl: null, sampleUrl: null),
      );
      expect(info, isNull);
    });
  });

  group('PostMediaShareService', () {
    test('downloads, stages, reuses cached file, and invokes shareFile', () async {
      final tempDir = await Directory.systemTemp.createTemp('e305_share_test_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final payload = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, 1, 2]);
      final adapter = _FakeStreamAdapter(payload);
      final dio = Dio()..httpClientAdapter = adapter;
      final recorder = _RecordingShareService();

      final service = PostMediaShareService(
        dio: dio,
        shareService: recorder,
        tempDirResolver: () async => tempDir,
        platformOverride: TargetPlatform.android,
      );

      final info = PostShareMediaInfo.resolve(
        summary: _summary(
          9100,
          fileExt: 'png',
          fileUrl: 'https://static1.e621.net/data/aa/bb/9100.png',
        ),
      )!;

      final outcome1 = await service.sharePostMedia(info);
      expect(outcome1, ShareOutcome.sharedNatively);
      expect(adapter.requestCount, 1);
      expect(recorder.sharedFiles, hasLength(1));

      final call = recorder.sharedFiles.single;
      expect(call.mimeType, 'image/png');
      expect(call.subject, 'Post #9100');
      expect(call.text, isNull);
      expect(call.fallbackCopyText, info.mediaUrl);
      expect(call.filePath, contains('shared_media'));
      expect(File(call.filePath).readAsBytesSync(), payload);

      // Re-sharing the same post reuses the staged file without re-downloading.
      await service.sharePostMedia(info);
      expect(adapter.requestCount, 1);
      expect(recorder.sharedFiles, hasLength(2));
      expect(
        service.confirmationMessage(ShareOutcome.sharedNatively, info),
        'Share sheet opened',
      );
    });

    test('uses desktop clipboard confirmation wording on Linux', () {
      final service = PostMediaShareService(
        platformOverride: TargetPlatform.linux,
      );
      final info = PostShareMediaInfo.resolve(
        summary: _summary(
          9101,
          fileExt: 'png',
          fileUrl: 'https://static1.e621.net/data/aa/bb/9101.png',
        ),
      )!;
      expect(
        service.confirmationMessage(ShareOutcome.sharedNatively, info),
        'Image copied — paste into any app',
      );
      expect(
        service.confirmationMessage(ShareOutcome.copiedToClipboard, info),
        'Direct file link copied',
      );
    });

    test('rejects insecure remote HTTP URLs', () async {
      final tempDir = await Directory.systemTemp.createTemp('e305_share_sec_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final service = PostMediaShareService(
        tempDirResolver: () async => tempDir,
      );
      const badInfo = PostShareMediaInfo(
        postId: 9102,
        mediaUrl: 'http://static1.e621.net/data/9102.png',
        fileExt: 'png',
        mimeType: 'image/png',
        fileName: 'e305_9102.png',
      );

      expect(
        () => service.stagePostMediaFile(badInfo),
        throwsA(isA<ApiException>()),
      );
    });
  });

  group('PostViewerScreen share sheet', () {
    testWidgets(
      'tapping Share shows both Share post link and Share image directly options',
      (tester) async {
        final (accounts, settings) = await _repos();
        final detail = _detail(
          101,
          fileExt: 'png',
          fileUrl: 'https://static1.e621.net/data/aa/bb/101.png',
          artists: const ['artist_one'],
        );
        final summary = _summary(
          101,
          fileExt: 'png',
          fileUrl: detail.fileUrl,
          preloadedDetail: detail,
        );
        final api = _StubShareViewerApi({101: detail});
        final recorder = _RecordingShareService();
        final mediaShare = _StubMediaShareService(shareService: recorder);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: PostViewerScreen(
              posts: [summary],
              initialIndex: 0,
              accountRepository: accounts,
              settingsRepository: settings,
              apiClient: api,
              shareService: recorder,
              mediaShareService: mediaShare,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap Share icon -> adaptive sheet opens with both options.
        await tester.tap(find.byKey(const ValueKey('appbar_share_button')));
        await tester.pumpAndSettle();

        expect(find.text('Share post #101'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('share_post_link_option')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('share_post_file_option')),
          findsOneWidget,
        );
        expect(find.text('Share post link'), findsOneWidget);
        expect(find.text('Share image directly'), findsOneWidget);

        // Option 1: Share post link.
        await tester.tap(find.byKey(const ValueKey('share_post_link_option')));
        await tester.pumpAndSettle();
        expect(recorder.sharedTexts, hasLength(1));
        expect(recorder.sharedTexts.single.text, endsWith('/posts/101'));
        expect(find.text('Share sheet opened'), findsOneWidget);

        // Open again and pick Option 2: Share image directly.
        await tester.tap(find.byKey(const ValueKey('appbar_share_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('share_post_file_option')));
        await tester.pumpAndSettle();

        expect(recorder.sharedFiles, hasLength(1));
        expect(recorder.sharedFiles.single.mimeType, 'image/png');
        expect(
          recorder.sharedFiles.single.filePath,
          endsWith('e305_101_artist_one.png'),
        );
      },
    );

    testWidgets(
      'disables direct file option cleanly when post has no media URL',
      (tester) async {
        final summary = _summary(202, fileUrl: null, sampleUrl: null);
        final recorder = _RecordingShareService();

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () => showPostShareSheet(
                      context: context,
                      summary: summary,
                      postUrl: 'https://e621.net/posts/202',
                      shareService: recorder,
                    ),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        expect(find.text('File unavailable for this post'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('share_post_file_option')));
        await tester.pumpAndSettle();
        expect(recorder.sharedFiles, isEmpty);
      },
    );

    testWidgets(
      'renders cleanly across Light, Dark, AMOLED x 320dp narrow & 852dp wide x 2.0x text scale',
      (tester) async {
        final detail = _detail(
          303,
          fileExt: 'mp4',
          fileUrl: 'https://static1.e621.net/data/aa/bb/303.mp4',
          fileSize: 9437184,
        );
        final summary = _summary(
          303,
          fileExt: 'mp4',
          fileUrl: detail.fileUrl,
          preloadedDetail: detail,
        );

        final cases = <(String, ThemeData, Size)>[
          (
            'Light 320dp',
            buildAppTheme(brightness: Brightness.light),
            const Size(320, 640),
          ),
          (
            'Dark 320dp',
            buildAppTheme(brightness: Brightness.dark),
            const Size(320, 640),
          ),
          (
            'AMOLED 852dp',
            buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
            const Size(852, 883),
          ),
        ];

        for (final (label, theme, size) in cases) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;

          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(2.0)),
                child: child!,
              ),
              home: Builder(
                builder: (context) => Scaffold(
                  body: Center(
                    child: FilledButton(
                      onPressed: () => showPostShareSheet(
                        context: context,
                        summary: summary,
                        detail: detail,
                        postUrl: 'https://e621.net/posts/303',
                        shareService: _RecordingShareService(),
                      ),
                      child: const Text('Open'),
                    ),
                  ),
                ),
              ),
            ),
          );

          await tester.tap(find.text('Open'));
          await tester.pumpAndSettle();

          expect(find.text('Share post link'), findsOneWidget, reason: label);
          expect(
            find.text('Share video directly'),
            findsOneWidget,
            reason: label,
          );
          expect(tester.takeException(), isNull, reason: label);

          // Dismiss sheet before next case.
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
        }

        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      },
    );
  });
}
