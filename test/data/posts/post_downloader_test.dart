import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/posts/post_download_queue.dart';
import 'package:e305/data/posts/post_downloader.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/data/storage/app_storage_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _BytesHttpAdapter implements HttpClientAdapter {
  _BytesHttpAdapter(this.bytes);

  final Uint8List bytes;
  RequestOptions? lastRequest;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    lastRequest = options;
    return ResponseBody.fromBytes(
      bytes,
      200,
      headers: {
        Headers.contentLengthHeader: ['${bytes.length}'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

PostSummary _sampleSummary({
  int id = 4005902,
  String ext = 'png',
  String? fileUrl = 'https://static1.e621.net/data/orig.png',
}) {
  return PostSummary(
    id: id,
    fileExt: ext,
    width: 1200,
    height: 800,
    duration: null,
    previewUrl: null,
    previewWebp: null,
    sampleUrl: null,
    fileUrl: fileUrl,
    score: 10,
    favCount: 5,
    isFavorited: false,
    rating: 's',
  );
}

void main() {
  test('buildPostDownloadFileName sanitizes artist and falls back cleanly', () {
    expect(
      buildPostDownloadFileName(
        postId: 4005902,
        fileExt: 'PNG',
        artists: ['cool/artist:name?'],
      ),
      'e305_4005902_cool_artist_name.png',
    );
    expect(
      buildPostDownloadFileName(postId: 77, fileExt: 'webm'),
      'e305_77.webm',
    );
    expect(
      buildPostDownloadFileName(postId: 88, fileExt: ''),
      'e305_88.bin',
    );
  });

  test('downloads to <downloads>/e305/ on desktop with User-Agent and progress', () async {
    final tempDir = await Directory.systemTemp.createTemp('e305_dl_desktop_');
    addTearDown(() => tempDir.delete(recursive: true));

    final adapter = _BytesHttpAdapter(Uint8List.fromList([1, 2, 3, 4, 5, 6]));
    final dio = Dio()..httpClientAdapter = adapter;
    final progressEvents = <double?>[];

    final service = DefaultPostDownloadService(
      dio: dio,
      platformOverride: TargetPlatform.linux,
      downloadsDirResolver: () async => tempDir,
      tempDirResolver: () async => tempDir,
    );

    final result = await service.downloadPost(
      summary: _sampleSummary(),
      detail: PostDetail.fromJson({
        'id': 4005902,
        'file': {
          'ext': 'png',
          'width': 1200,
          'height': 800,
          'size': 6,
          'url': 'https://static1.e621.net/data/orig.png',
        },
        'tags': {
          'artist': ['fox_artist'],
        },
      }),
      onProgress: progressEvents.add,
    );

    expect(adapter.lastRequest?.headers['User-Agent'], E621ApiClient.userAgent);
    expect(result.fileName, 'e305_fox_artist_4005902.png');
    expect(result.filePath, isNotNull);
    final saved = File(result.filePath!);
    expect(await saved.exists(), isTrue);
    expect(await saved.readAsBytes(), [1, 2, 3, 4, 5, 6]);
    expect(progressEvents, isNotEmpty);
    expect(progressEvents.last, 1.0);
  });

  test('downloads to e305 gallery album on mobile and falls back for .swf', () async {
    final tempDir = await Directory.systemTemp.createTemp('e305_dl_mobile_');
    final docsDir = await Directory.systemTemp.createTemp('e305_dl_docs_');
    addTearDown(() async {
      await tempDir.delete(recursive: true);
      await docsDir.delete(recursive: true);
    });

    final adapter = _BytesHttpAdapter(Uint8List.fromList([9, 8, 7, 6]));
    final dio = Dio()..httpClientAdapter = adapter;

    String? savedAlbum;
    bool? savedAsVideo;
    int galleryCalls = 0;

    final service = DefaultPostDownloadService(
      dio: dio,
      platformOverride: TargetPlatform.android,
      tempDirResolver: () async => tempDir,
      documentsDirResolver: () async => docsDir,
      gallerySaver: (path, {required bool isVideo, required String album}) async {
        galleryCalls++;
        savedAlbum = album;
        savedAsVideo = isVideo;
        expect(await File(path).exists(), isTrue);
      },
    );

    final imgResult = await service.downloadPost(summary: _sampleSummary(ext: 'mp4'));
    expect(galleryCalls, 1);
    expect(savedAlbum, 'e305');
    expect(savedAsVideo, isTrue);
    expect(imgResult.destinationDescription, contains('e305'));

    // .swf should bypass gallery and fall back to app files directory
    final swfResult = await service.downloadPost(
      summary: _sampleSummary(
        id: 55,
        ext: 'swf',
        fileUrl: 'https://static1.e621.net/data/flash.swf',
      ),
    );
    expect(galleryCalls, 1);
    expect(swfResult.filePath, isNotNull);
    expect(await File(swfResult.filePath!).exists(), isTrue);
  });

  test('throws clear ApiException when post has no downloadable file URL', () async {
    final service = DefaultPostDownloadService(
      dio: Dio(),
      platformOverride: TargetPlatform.linux,
    );

    await expectLater(
      () => service.downloadPost(summary: _sampleSummary(fileUrl: null)),
      throwsA(
        isA<ApiException>().having(
          (e) => e.message,
          'message',
          contains('no downloadable file URL'),
        ),
      ),
    );
  });

  test('supports / subfolders for desktop, mobile gallery album, and SAF custom folder', () async {
    final tempDir = await Directory.systemTemp.createTemp('e305_dl_sub_');
    addTearDown(() => tempDir.delete(recursive: true));

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = SettingsRepository(prefs);
    await settings.load();
    await settings.setDownloadFilenameTemplate('{rating}/{artist}/e305_{artist}_{id}');
    addTearDown(settings.dispose);

    final detail = PostDetail.fromJson({
      'id': 4005902,
      'rating': 's',
      'file': {
        'ext': 'png',
        'width': 1200,
        'height': 800,
        'size': 6,
        'url': 'https://static1.e621.net/data/orig.png',
      },
      'tags': {
        'artist': ['fox_artist'],
      },
    });
    final adapter = _BytesHttpAdapter(Uint8List.fromList([4, 5, 6]));

    // 1. Desktop creates nested subfolders under <downloads>/e305/s/fox_artist/
    final desktopService = DefaultPostDownloadService(
      dio: Dio()..httpClientAdapter = adapter,
      platformOverride: TargetPlatform.linux,
      downloadsDirResolver: () async => tempDir,
      tempDirResolver: () async => tempDir,
      settingsRepository: settings,
    );
    final desktopResult = await desktopService.downloadPost(
      summary: _sampleSummary(),
      detail: detail,
    );
    expect(desktopResult.fileName, 's/fox_artist/e305_fox_artist_4005902.png');
    expect(
      File('${tempDir.path}/e305/s/fox_artist/e305_fox_artist_4005902.png')
          .existsSync(),
      isTrue,
    );

    // 2. Mobile gallery appends subfolders onto e305 album and saves temp file with leaf name
    String? galleryAlbum;
    String? galleryTempPath;
    final mobileService = DefaultPostDownloadService(
      dio: Dio()..httpClientAdapter = adapter,
      platformOverride: TargetPlatform.android,
      tempDirResolver: () async => tempDir,
      documentsDirResolver: () async => tempDir,
      settingsRepository: settings,
      gallerySaver: (path, {required bool isVideo, required String album}) async {
        galleryAlbum = album;
        galleryTempPath = path;
        expect(await File(path).exists(), isTrue);
      },
    );
    final mobileResult = await mobileService.downloadPost(
      summary: _sampleSummary(),
      detail: detail,
    );
    expect(galleryAlbum, 'e305/s/fox_artist');
    expect(galleryTempPath, endsWith('e305_fox_artist_4005902.png'));
    expect(mobileResult.destinationDescription, 'Saved to Photos (e305/s/fox_artist)');

    // 3. Android custom SAF folder passes relative subfolder path to storageService
    await settings.setDownloadDirectory(
      'content://tree/primary%3ADownloads',
      label: 'Internal Storage/Downloads',
    );
    String? safSavedName;
    final fakeSaf = _RecordingSafStorage((name) => safSavedName = name);
    final safService = DefaultPostDownloadService(
      dio: Dio()..httpClientAdapter = adapter,
      platformOverride: TargetPlatform.android,
      tempDirResolver: () async => tempDir,
      settingsRepository: settings,
      storageService: fakeSaf,
    );
    final safResult = await safService.downloadPost(
      summary: _sampleSummary(),
      detail: detail,
    );
    expect(safSavedName, 's/fox_artist/e305_fox_artist_4005902.png');
    expect(safResult.fileName, 's/fox_artist/e305_fox_artist_4005902.png');
  });

  test(
    'preserves deterministic SAF .part on timeoutPauseCancelReason for HTTP 206 byte-range resume, while deleting .part on user cancellation',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = SettingsRepository(prefs);
      await settings.load();
      await settings.setDownloadDirectory(
        'content://tree/primary%3ADownloads',
        label: 'Downloads',
      );

      final tempDir = await Directory.systemTemp.createTemp('e305_dl_resume_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final fullPayload = Uint8List.fromList([
        for (var i = 0; i < 16; i++) i + 1,
      ]);
      final firstHalf = Uint8List.sublistView(fullPayload, 0, 6);
      final secondHalf = Uint8List.sublistView(fullPayload, 6);

      final firstChunkWritten = Completer<void>();
      final timeoutToken = CancelToken();
      String? resumedRangeHeader;
      var callIndex = 0;

      final adapter = _DynamicStreamAdapter((options) async {
        callIndex++;
        if (callIndex == 1) {
          final controller = StreamController<Uint8List>();
          controller.add(firstHalf);
          // Signal once initial chunk is sent so test cancels with timeoutPauseCancelReason.
          Future<void>.delayed(const Duration(milliseconds: 10), () {
            if (!firstChunkWritten.isCompleted) {
              firstChunkWritten.complete();
            }
          });
          return ResponseBody(
            controller.stream,
            200,
            headers: {
              Headers.contentLengthHeader: ['${fullPayload.length}'],
            },
          );
        }
        resumedRangeHeader = options.headers['Range'] as String?;
        return ResponseBody.fromBytes(
          secondHalf,
          206,
          headers: {
            Headers.contentLengthHeader: ['${secondHalf.length}'],
            'content-range': [
              'bytes ${firstHalf.length}-${fullPayload.length - 1}/${fullPayload.length}',
            ],
          },
        );
      });

      Uint8List? savedBytes;
      final fakeSaf = _ReadingSafStorage((bytes) => savedBytes = bytes);
      final service = DefaultPostDownloadService(
        dio: Dio()..httpClientAdapter = adapter,
        platformOverride: TargetPlatform.android,
        tempDirResolver: () async => tempDir,
        settingsRepository: settings,
        storageService: fakeSaf,
        maxAttempts: 1,
      );

      final firstAttempt = service.downloadPost(
        summary: _sampleSummary(),
        cancelToken: timeoutToken,
      );
      await firstChunkWritten.future;
      timeoutToken.cancel(PostDownloadQueue.timeoutPauseCancelReason);

      await expectLater(
        firstAttempt,
        throwsA(isA<ApiException>().having((e) => e.isCancelled, 'isCancelled', isTrue)),
      );

      // Deterministic SAF .part file must still exist on disk with the 6 buffered bytes.
      final partFiles = tempDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.part'))
          .toList();
      expect(partFiles.length, 1);
      expect(partFiles.single.path.split(Platform.pathSeparator).last, startsWith('e305_saf_4005902_'));
      expect(partFiles.single.lengthSync(), firstHalf.length);

      // Resuming the same post sends Range: bytes=6- and produces the intact 16-byte file.
      await service.downloadPost(summary: _sampleSummary());
      expect(resumedRangeHeader, 'bytes=${firstHalf.length}-');
      expect(savedBytes, equals(fullPayload));
      expect(
        tempDir.listSync().whereType<File>().where((f) => f.path.endsWith('.part')),
        isEmpty,
      );

      // User cancellation (non-timeout reason) must delete the .part file.
      callIndex = 0;
      final userCancelWritten = Completer<void>();
      final userToken = CancelToken();
      final cancelAdapter = _DynamicStreamAdapter((options) async {
        final controller = StreamController<Uint8List>();
        controller.add(firstHalf);
        Future<void>.delayed(const Duration(milliseconds: 10), () {
          if (!userCancelWritten.isCompleted) {
            userCancelWritten.complete();
          }
        });
        return ResponseBody(
          controller.stream,
          200,
          headers: {
            Headers.contentLengthHeader: ['${fullPayload.length}'],
          },
        );
      });
      final cancelService = DefaultPostDownloadService(
        dio: Dio()..httpClientAdapter = cancelAdapter,
        platformOverride: TargetPlatform.android,
        tempDirResolver: () async => tempDir,
        settingsRepository: settings,
        storageService: fakeSaf,
        maxAttempts: 1,
      );
      final cancelledAttempt = cancelService.downloadPost(
        summary: _sampleSummary(),
        cancelToken: userToken,
      );
      await userCancelWritten.future;
      userToken.cancel('User cancelled');
      await expectLater(
        cancelledAttempt,
        throwsA(isA<ApiException>().having((e) => e.isCancelled, 'isCancelled', isTrue)),
      );
      expect(
        tempDir.listSync().whereType<File>().where((f) => f.path.endsWith('.part')),
        isEmpty,
      );
    },
  );
}

class _DynamicStreamAdapter implements HttpClientAdapter {
  _DynamicStreamAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);

  @override
  void close({bool force = false}) {}
}

class _ReadingSafStorage extends DefaultAppStorageService {
  _ReadingSafStorage(this.onBytes);

  final void Function(Uint8List bytes) onBytes;

  @override
  Future<StoredFileWriteResult> saveLocalFileToDirectory({
    required String directory,
    required String sourcePath,
    required String fileName,
    required String mimeType,
  }) async {
    onBytes(await File(sourcePath).readAsBytes());
    return StoredFileWriteResult(
      name: fileName,
      location: '$directory/$fileName',
    );
  }
}

class _RecordingSafStorage extends DefaultAppStorageService {
  _RecordingSafStorage(this.onSave);

  final void Function(String fileName) onSave;

  @override
  Future<StoredFileWriteResult> saveLocalFileToDirectory({
    required String directory,
    required String sourcePath,
    required String fileName,
    required String mimeType,
  }) async {
    expect(await File(sourcePath).exists(), isTrue);
    onSave(fileName);
    return StoredFileWriteResult(
      name: fileName,
      location: '$directory/$fileName',
    );
  }
}
