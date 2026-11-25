import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:e305/data/ai_tagger/ai_tagger_models.dart';
import 'package:e305/data/ai_tagger/ai_tagger_service.dart';
import 'package:e305/data/ai_tagger/huggingface_model_manager.dart';
import 'package:e305/data/ai_tagger/native_ai_tagger_bridge.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/downloads/background_download_notifier.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/posts/post_download_queue.dart';
import 'package:e305/data/posts/post_downloader.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/settings/ai_tagger_settings_section.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordedNotifierEvent {
  const _RecordedNotifierEvent(this.type, this.jobId, this.data);

  final String type;
  final String jobId;
  final Map<String, Object?> data;
}

class _FakeBackgroundDownloadNotifier implements BackgroundDownloadNotifier {
  final List<_RecordedNotifierEvent> events = <_RecordedNotifierEvent>[];
  final Map<String, VoidCallback> _cancelHandlers = <String, VoidCallback>{};
  final Map<String, VoidCallback> _timeoutHandlers = <String, VoidCallback>{};
  Future<void> Function(String jobId)? onFinishJob;
  int permissionRequests = 0;

  @override
  Future<bool> requestNotificationPermission() async {
    permissionRequests++;
    return true;
  }

  @override
  Future<void> startJob({
    required String jobId,
    required String kind,
    required String title,
    String subtitle = '',
    int? progress,
    bool indeterminate = true,
  }) async {
    events.add(
      _RecordedNotifierEvent('start', jobId, {
        'kind': kind,
        'title': title,
        'subtitle': subtitle,
        'progress': progress,
        'indeterminate': indeterminate,
      }),
    );
  }

  @override
  Future<void> updateJob({
    required String jobId,
    required String kind,
    required String title,
    String subtitle = '',
    int? progress,
    bool indeterminate = false,
    bool force = false,
  }) async {
    events.add(
      _RecordedNotifierEvent('update', jobId, {
        'kind': kind,
        'title': title,
        'subtitle': subtitle,
        'progress': progress,
        'indeterminate': indeterminate,
        'force': force,
      }),
    );
  }

  @override
  Future<void> finishJob({
    required String jobId,
    required String kind,
    required String title,
    String subtitle = '',
    required bool success,
    bool showResult = true,
  }) async {
    events.add(
      _RecordedNotifierEvent('finish', jobId, {
        'kind': kind,
        'title': title,
        'subtitle': subtitle,
        'success': success,
        'showResult': showResult,
      }),
    );
    if (onFinishJob != null) {
      await onFinishJob!(jobId);
    }
  }

  @override
  Future<void> cancelJob(String jobId) async {
    events.add(_RecordedNotifierEvent('cancel', jobId, const {}));
  }

  @override
  void registerCancelHandler(String jobId, VoidCallback onCancel) {
    _cancelHandlers[jobId] = onCancel;
  }

  @override
  void unregisterCancelHandler(String jobId) {
    _cancelHandlers.remove(jobId);
  }

  @override
  void registerTimeoutHandler(String jobId, VoidCallback onTimeout) {
    _timeoutHandlers[jobId] = onTimeout;
  }

  @override
  void unregisterTimeoutHandler(String jobId) {
    _timeoutHandlers.remove(jobId);
  }

  void simulateCancelTap(String jobId) {
    _cancelHandlers[jobId]?.call();
  }

  void simulateServiceTimeout(String jobId) {
    (_timeoutHandlers[jobId] ?? _cancelHandlers[jobId])?.call();
  }
}

class _DynamicAdapter implements HttpClientAdapter {
  _DynamicAdapter(this.handler);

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

class _StubNativeAiBridge implements NativeAiTaggerBridge {
  @override
  Future<bool> isOnnxSupported() async => true;

  @override
  Future<NativeAiAvailability> checkGeminiNanoStatus() async =>
      NativeAiAvailability.unavailable;

  @override
  Future<NativeAiAvailability> downloadGeminiNano() async =>
      NativeAiAvailability.unavailable;

  @override
  Future<String> analyzeWithGeminiNano({
    required String imagePath,
    required String prompt,
  }) async => '{}';

  @override
  Future<NativeAiAvailability> checkAppleIntelligenceStatus() async =>
      NativeAiAvailability.unavailable;

  @override
  Future<String> analyzeWithAppleIntelligence({
    required String imagePath,
    required String prompt,
  }) async => '{}';

  @override
  Future<NativeOnnxOutput> runOnnxTagger({
    required String modelPath,
    required String imagePath,
    required OnnxPreprocessConfig preprocess,
    required double threshold,
    required int maxTags,
  }) async =>
      const NativeOnnxOutput(matches: [], headScores: [], totalLabels: 0);

  @override
  Future<void> unloadOnnxModel() async {}
}

class _FakePostDownloadService implements PostDownloadService {
  _FakePostDownloadService(this.handler);

  final Future<PostDownloadResult> Function({
    required PostSummary summary,
    PostDetail? detail,
    void Function(double? progress)? onProgress,
    CancelToken? cancelToken,
  })
  handler;

  @override
  Future<PostDownloadResult> downloadPost({
    required PostSummary summary,
    PostDetail? detail,
    void Function(double? progress)? onProgress,
    CancelToken? cancelToken,
  }) => handler(
    summary: summary,
    detail: detail,
    onProgress: onProgress,
    cancelToken: cancelToken,
  );
}

PostSummary _samplePost(int id, {String ext = 'png'}) {
  return PostSummary(
    id: id,
    fileExt: ext,
    width: 800,
    height: 600,
    duration: null,
    previewUrl: null,
    previewWebp: null,
    sampleUrl: null,
    fileUrl: 'https://static1.e621.net/data/$id.$ext',
    score: 42,
    favCount: 10,
    isFavorited: false,
    rating: 's',
  );
}

HuggingFaceModelSpec _sampleSpec({String repoId = 'test/e621-tagger'}) {
  return HuggingFaceModelSpec(
    repoId: repoId,
    displayName: 'Test E621 Tagger',
    modelFile: 'model.onnx',
    tagsFile: 'tags.csv',
    preprocess: const OnnxPreprocessConfig(),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MethodChannelBackgroundDownloadNotifier', () {
    test('throttles updateJob unless forced and dispatches cancel callbacks', () async {
      const channel = MethodChannel('test.e305/background_downloads');
      final recordedCalls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            recordedCalls.add(call);
            if (call.method == 'requestNotificationPermission') return true;
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      var now = DateTime.utc(2026, 1, 1, 12, 0, 0);
      final notifier = MethodChannelBackgroundDownloadNotifier(
        channel: channel,
        updateThrottle: const Duration(milliseconds: 350),
        clock: () => now,
        isAndroidOverride: true,
      );

      var cancelCalled = false;
      notifier.registerCancelHandler('job-1', () => cancelCalled = true);

      await notifier.startJob(
        jobId: 'job-1',
        kind: 'model',
        title: 'Downloading',
      );
      // Within 350ms -> throttled
      now = now.add(const Duration(milliseconds: 100));
      await notifier.updateJob(
        jobId: 'job-1',
        kind: 'model',
        title: 'Downloading',
        progress: 10,
      );
      // Forced within 350ms -> sent immediately
      now = now.add(const Duration(milliseconds: 50));
      await notifier.updateJob(
        jobId: 'job-1',
        kind: 'model',
        title: 'Downloading',
        progress: 25,
        force: true,
      );
      // After 400ms -> sent
      now = now.add(const Duration(milliseconds: 400));
      await notifier.updateJob(
        jobId: 'job-1',
        kind: 'model',
        title: 'Downloading',
        progress: 50,
      );

      final updateCalls = recordedCalls
          .where((c) => c.method == 'updateJob')
          .toList();
      expect(updateCalls.length, 2);
      expect((updateCalls[0].arguments as Map)['progress'], 25);
      expect((updateCalls[1].arguments as Map)['progress'], 50);

      notifier.triggerCancelHandler('job-1');
      expect(cancelCalled, isTrue);

      await notifier.finishJob(
        jobId: 'job-1',
        kind: 'model',
        title: 'Done',
        success: true,
      );
      expect(recordedCalls.last.method, 'finishJob');
    });

    test('is a safe no-op on non-Android platforms without throwing', () async {
      final notifier = MethodChannelBackgroundDownloadNotifier(
        channel: const MethodChannel('test.e305/missing_plugin_channel'),
        isAndroidOverride: false,
      );
      expect(await notifier.requestNotificationPermission(), isTrue);
      await notifier.startJob(jobId: 'j', kind: 'post', title: 't');
      await notifier.updateJob(jobId: 'j', kind: 'post', title: 't');
      await notifier.finishJob(
        jobId: 'j',
        kind: 'post',
        title: 't',
        success: true,
      );
      await notifier.cancelJob('j');
    });
  });

  group('HuggingFaceModelManager failsafe & resumable downloads', () {
    late Directory tempDir;
    late _FakeBackgroundDownloadNotifier fakeNotifier;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('e305_hf_failsafe_');
      fakeNotifier = _FakeBackgroundDownloadNotifier();
    });

    tearDown(() async {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('resumes from existing .part file using HTTP Range 206 Partial Content', () async {
      final spec = _sampleSpec();
      final modelFullBytes = Uint8List.fromList(List.generate(20, (i) => i + 1));
      final tagsBytes = utf8.encode('name\nanthro\n');

      // Pre-seed 8 bytes of model.onnx.part on disk (simulating interrupted download).
      final modelDir = Directory('${tempDir.path}/ai_models/test__e621-tagger');
      await modelDir.create(recursive: true);
      final partFile = File('${modelDir.path}/model.onnx.part');
      await partFile.writeAsBytes(modelFullBytes.sublist(0, 8));

      String? observedRangeHeader;
      final dio = Dio();
      dio.httpClientAdapter = _DynamicAdapter((options) async {
        final url = options.uri.toString();
        if (url.endsWith('/tags.csv')) {
          return ResponseBody.fromBytes(
            Uint8List.fromList(tagsBytes),
            200,
            headers: {
              Headers.contentLengthHeader: ['${tagsBytes.length}'],
            },
          );
        }
        if (url.endsWith('/model.onnx')) {
          observedRangeHeader = options.headers['Range'] as String?;
          expect(observedRangeHeader, 'bytes=8-');
          final remaining = modelFullBytes.sublist(8);
          return ResponseBody.fromBytes(
            remaining,
            206,
            headers: {
              Headers.contentLengthHeader: ['${remaining.length}'],
              'content-range': [
                'bytes 8-${modelFullBytes.length - 1}/${modelFullBytes.length}',
              ],
            },
          );
        }
        return ResponseBody.fromString('not found', 404);
      });

      final manager = HuggingFaceModelManager(
        dio: dio,
        baseDirectoryProvider: () async => tempDir,
        backgroundNotifier: fakeNotifier,
        retryBaseDelay: Duration.zero,
      );

      final info = await manager.downloadModel(spec);
      expect(observedRangeHeader, 'bytes=8-');
      expect(File(info.modelPath).readAsBytesSync(), modelFullBytes);
      expect(partFile.existsSync(), isFalse);
      expect(await manager.getInterruptedDownload(spec.repoId), isNull);

      expect(fakeNotifier.events.any((e) => e.type == 'start'), isTrue);
      expect(
        fakeNotifier.events.any(
          (e) => e.type == 'finish' && e.data['success'] == true,
        ),
        isTrue,
      );
    });

    test('retries after transient mid-stream failure and resumes from saved .part bytes', () async {
      final spec = _sampleSpec();
      final modelFullBytes = Uint8List.fromList(List.generate(16, (i) => 100 + i));
      final tagsBytes = utf8.encode('name\nfox\n');

      var modelRequests = 0;
      final rangeHeaders = <String?>[];

      final dio = Dio();
      dio.httpClientAdapter = _DynamicAdapter((options) async {
        final url = options.uri.toString();
        if (url.endsWith('/tags.csv')) {
          return ResponseBody.fromBytes(
            Uint8List.fromList(tagsBytes),
            200,
            headers: {
              Headers.contentLengthHeader: ['${tagsBytes.length}'],
            },
          );
        }
        if (url.endsWith('/model.onnx')) {
          modelRequests++;
          rangeHeaders.add(options.headers['Range'] as String?);
          if (modelRequests == 1) {
            // Stream 6 bytes then fail with SocketException
            final controller = StreamController<Uint8List>();
            Future<void>.microtask(() {
              controller.add(modelFullBytes.sublist(0, 6));
              controller.addError(const SocketException('Connection reset'));
              controller.close();
            });
            return ResponseBody(
              controller.stream,
              200,
              headers: {
                Headers.contentLengthHeader: ['${modelFullBytes.length}'],
              },
            );
          }
          // Attempt 2: server returns 503 transient error
          if (modelRequests == 2) {
            return ResponseBody.fromString('Service Unavailable', 503);
          }
          // Attempt 3: resume from byte 6 with 206 Partial Content
          final remaining = modelFullBytes.sublist(6);
          return ResponseBody.fromBytes(
            remaining,
            206,
            headers: {
              Headers.contentLengthHeader: ['${remaining.length}'],
              'content-range': [
                'bytes 6-${modelFullBytes.length - 1}/${modelFullBytes.length}',
              ],
            },
          );
        }
        return ResponseBody.fromString('not found', 404);
      });

      final manager = HuggingFaceModelManager(
        dio: dio,
        baseDirectoryProvider: () async => tempDir,
        backgroundNotifier: fakeNotifier,
        retryBaseDelay: Duration.zero,
      );

      final info = await manager.downloadModel(spec);
      expect(modelRequests, 3);
      expect(rangeHeaders, [null, 'bytes=6-', 'bytes=6-']);
      expect(File(info.modelPath).readAsBytesSync(), modelFullBytes);
    });

    test('handles HTTP 416 Range Not Satisfiable by restarting cleanly from byte 0', () async {
      final spec = _sampleSpec();
      final modelBytes = Uint8List.fromList([1, 2, 3, 4, 5]);
      final tagsBytes = utf8.encode('name\nsolo\n');

      final modelDir = Directory('${tempDir.path}/ai_models/test__e621-tagger');
      await modelDir.create(recursive: true);
      // Stale .part larger than real file
      await File('${modelDir.path}/model.onnx.part').writeAsBytes(
        List.filled(50, 9),
      );

      var modelAttempts = 0;
      final dio = Dio();
      dio.httpClientAdapter = _DynamicAdapter((options) async {
        final url = options.uri.toString();
        if (url.endsWith('/tags.csv')) {
          return ResponseBody.fromBytes(
            Uint8List.fromList(tagsBytes),
            200,
            headers: {
              Headers.contentLengthHeader: ['${tagsBytes.length}'],
            },
          );
        }
        modelAttempts++;
        if (modelAttempts == 1) {
          expect(options.headers['Range'], 'bytes=50-');
          return ResponseBody.fromString(
            'Range Not Satisfiable',
            416,
            headers: {
              'content-range': ['bytes */5'],
            },
          );
        }
        expect(options.headers['Range'], isNull);
        return ResponseBody.fromBytes(
          modelBytes,
          200,
          headers: {
            Headers.contentLengthHeader: ['${modelBytes.length}'],
          },
        );
      });

      final manager = HuggingFaceModelManager(
        dio: dio,
        baseDirectoryProvider: () async => tempDir,
        backgroundNotifier: fakeNotifier,
        retryBaseDelay: Duration.zero,
      );

      final info = await manager.downloadModel(spec);
      expect(modelAttempts, 2);
      expect(File(info.modelPath).readAsBytesSync(), modelBytes);
    });

    test('detects integrity mismatch (truncated stream), discards .part, and retries', () async {
      final spec = _sampleSpec();
      final fullBytes = Uint8List.fromList([10, 20, 30, 40, 50, 60, 70, 80]);
      final tagsBytes = utf8.encode('name\ncanine\n');

      var modelAttempts = 0;
      final dio = Dio();
      dio.httpClientAdapter = _DynamicAdapter((options) async {
        if (options.uri.toString().endsWith('/tags.csv')) {
          return ResponseBody.fromBytes(
            Uint8List.fromList(tagsBytes),
            200,
            headers: {
              Headers.contentLengthHeader: ['${tagsBytes.length}'],
            },
          );
        }
        modelAttempts++;
        if (modelAttempts == 1) {
          // Server claims 8 bytes in Content-Length but closes stream after 3 bytes!
          return ResponseBody.fromBytes(
            fullBytes.sublist(0, 3),
            200,
            headers: {
              Headers.contentLengthHeader: ['8'],
            },
          );
        }
        expect(options.headers['Range'], isNull);
        return ResponseBody.fromBytes(
          fullBytes,
          200,
          headers: {
            Headers.contentLengthHeader: ['${fullBytes.length}'],
          },
        );
      });

      final manager = HuggingFaceModelManager(
        dio: dio,
        baseDirectoryProvider: () async => tempDir,
        backgroundNotifier: fakeNotifier,
        retryBaseDelay: Duration.zero,
      );

      final info = await manager.downloadModel(spec);
      expect(modelAttempts, 2);
      expect(File(info.modelPath).readAsBytesSync(), fullBytes);
    });

    test('detects interrupted download checkpoint, resumes to completion, and supports discard', () async {
      final spec = _sampleSpec();
      final fullBytes = Uint8List.fromList(List.generate(12, (i) => i + 1));
      final tagsBytes = utf8.encode('name\nanthro\n');
      var failModel = true;

      final dio = Dio();
      dio.httpClientAdapter = _DynamicAdapter((options) async {
        final url = options.uri.toString();
        if (url.endsWith('/tags.csv')) {
          return ResponseBody.fromBytes(
            Uint8List.fromList(tagsBytes),
            200,
            headers: {
              Headers.contentLengthHeader: ['${tagsBytes.length}'],
            },
          );
        }
        if (failModel) {
          final controller = StreamController<Uint8List>();
          Future<void>.microtask(() {
            controller.add(fullBytes.sublist(0, 5));
            controller.addError(const SocketException('Dropped'));
            controller.close();
          });
          return ResponseBody(
            controller.stream,
            200,
            headers: {
              Headers.contentLengthHeader: ['${fullBytes.length}'],
            },
          );
        }
        final range = options.headers['Range'] as String?;
        if (range == 'bytes=5-') {
          final rest = fullBytes.sublist(5);
          return ResponseBody.fromBytes(
            rest,
            206,
            headers: {
              Headers.contentLengthHeader: ['${rest.length}'],
              'content-range': ['bytes 5-11/12'],
            },
          );
        }
        return ResponseBody.fromBytes(
          fullBytes,
          200,
          headers: {
            Headers.contentLengthHeader: ['${fullBytes.length}'],
          },
        );
      });

      final manager = HuggingFaceModelManager(
        dio: dio,
        baseDirectoryProvider: () async => tempDir,
        backgroundNotifier: fakeNotifier,
        maxDownloadAttempts: 1,
        retryBaseDelay: Duration.zero,
      );

      // First attempt fails midway -> checkpoint & partial bytes preserved
      await expectLater(
        () => manager.startBackgroundDownload(spec),
        throwsA(anything),
      );

      expect(await manager.getDownloadedModel(spec.repoId), isNull);
      final interrupted = await manager.getInterruptedDownload(spec.repoId);
      expect(interrupted, isNotNull);
      expect(interrupted!.savedBytes, greaterThanOrEqualTo(5));
      expect(interrupted.spec?.repoId, spec.repoId);

      // Now network recovers -> resume skips already-completed tags.csv and finishes model.onnx via Range
      failModel = false;
      final completed = await manager.startBackgroundDownload(interrupted.spec!);
      expect(File(completed.modelPath).readAsBytesSync(), fullBytes);
      expect(await manager.getInterruptedDownload(spec.repoId), isNull);

      // Also verify discardInterruptedDownload clears partial state cleanly
      final secondSpec = _sampleSpec(repoId: 'test/other-model');
      failModel = true;
      await expectLater(
        () => manager.startBackgroundDownload(secondSpec),
        throwsA(anything),
      );
      expect(await manager.getInterruptedDownload(secondSpec.repoId), isNotNull);
      await manager.discardInterruptedDownload(secondSpec.repoId);
      expect(await manager.getInterruptedDownload(secondSpec.repoId), isNull);
    });

    test('supports cancellation triggered from Android notification action', () async {
      final spec = _sampleSpec();
      final tagsBytes = utf8.encode('name\nanthro\n');
      final streamStarted = Completer<void>();
      final controller = StreamController<Uint8List>();

      final dio = Dio();
      dio.httpClientAdapter = _DynamicAdapter((options) async {
        if (options.uri.toString().endsWith('/tags.csv')) {
          return ResponseBody.fromBytes(
            Uint8List.fromList(tagsBytes),
            200,
            headers: {
              Headers.contentLengthHeader: ['${tagsBytes.length}'],
            },
          );
        }
        controller.add(Uint8List.fromList([1, 2, 3, 4]));
        if (!streamStarted.isCompleted) streamStarted.complete();
        return ResponseBody(
          controller.stream,
          200,
          headers: {
            Headers.contentLengthHeader: ['1000'],
          },
        );
      });

      final manager = HuggingFaceModelManager(
        dio: dio,
        baseDirectoryProvider: () async => tempDir,
        backgroundNotifier: fakeNotifier,
        retryBaseDelay: Duration.zero,
      );

      final future = manager.startBackgroundDownload(spec);
      await streamStarted.future;
      await Future<void>.delayed(const Duration(milliseconds: 10));

      // Simulate user tapping "Cancel" on the Android progress notification!
      fakeNotifier.simulateCancelTap('hf_model:${spec.repoId}');

      await expectLater(
        future,
        throwsA(
          isA<DioException>().having(
            (e) => e.type,
            'type',
            DioExceptionType.cancel,
          ),
        ),
      );
      await controller.close();

      expect(fakeNotifier.events.any((e) => e.type == 'cancel'), isTrue);
      expect(manager.isDownloading, isFalse);
      final interrupted = await manager.getInterruptedDownload(spec.repoId);
      expect(interrupted, isNotNull);
      expect(interrupted!.status, 'cancelled');
    });

    testWidgets(
      'AiTaggerSettingsSection keeps model download alive across dispose and reattaches on reopen',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'e305.settings.ai_tagging_enabled.v1': true,
          'e305.settings.ai_warning_acknowledged.v1': true,
        });
        final prefs = await SharedPreferences.getInstance();
        final settingsRepo = SettingsRepository(prefs);
        await settingsRepo.load();

        final modelStreamController = StreamController<Uint8List>();
        final modelRequestStarted = Completer<void>();
        final tagsBytes = utf8.encode('tag_id,name,category,count\n0,anthro,0,100\n');

        final dio = Dio();
        dio.httpClientAdapter = _DynamicAdapter((options) async {
          if (options.uri.toString().endsWith('tags-selected.csv')) {
            return ResponseBody.fromBytes(
              Uint8List.fromList(tagsBytes),
              200,
              headers: {
                Headers.contentLengthHeader: ['${tagsBytes.length}'],
              },
            );
          }
          if (!modelRequestStarted.isCompleted) {
            modelRequestStarted.complete();
          }
          return ResponseBody(
            modelStreamController.stream,
            200,
            headers: {
              Headers.contentLengthHeader: ['10'],
            },
          );
        });

        final hfManager = HuggingFaceModelManager(
          dio: dio,
          baseDirectoryProvider: () async => tempDir,
          backgroundNotifier: fakeNotifier,
          retryBaseDelay: Duration.zero,
        );
        final aiService = AiTaggerService(
          settingsRepository: settingsRepo,
          huggingFaceManager: hfManager,
          nativeBridge: _StubNativeAiBridge(),
          dio: dio,
        );

        Widget buildSettings() => MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AiTaggerSettingsSection(
                settingsRepository: settingsRepo,
                aiTaggerService: aiService,
              ),
            ),
          ),
        );

        await tester.pumpWidget(buildSettings());
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump();

        final downloadBtn = find.byKey(const ValueKey('ai_hf_download_button'));
        await tester.ensureVisible(downloadBtn);
        await tester.pump();
        expect(tester.widget<ButtonStyleButton>(downloadBtn).onPressed, isNotNull);
        await tester.tap(downloadBtn);
        await tester.pump();
        final startDeadline = DateTime.now().add(const Duration(seconds: 3));
        while (!modelRequestStarted.isCompleted &&
            DateTime.now().isBefore(startDeadline)) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 10));
        }
        expect(
          modelRequestStarted.isCompleted,
          isTrue,
          reason:
              'active=${hfManager.activeDownload?.repoId} file=${hfManager.activeDownload?.progress?.currentFile} note=${hfManager.activeDownload?.progress?.statusNote} outcome=${hfManager.lastOutcome?.status}:${hfManager.lastOutcome?.message}',
        );
        modelStreamController.add(Uint8List.fromList([1, 2, 3, 4]));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();

        expect(hfManager.isDownloading, isTrue);
        expect(
          find.byKey(const ValueKey('ai_hf_cancel_download_button')),
          findsOneWidget,
        );

        // Close/dispose the Settings screen while download is still active!
        await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Text('Home'))));
        await tester.pump();

        // Download MUST still be alive in HuggingFaceModelManager!
        expect(hfManager.isDownloading, isTrue);

        // Reopen Settings -> seamlessly reattaches to active download!
        await tester.pumpWidget(buildSettings());
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('ai_hf_cancel_download_button')),
          findsOneWidget,
        );

        // Finish streaming remaining bytes while reopened
        modelStreamController.add(Uint8List.fromList([5, 6, 7, 8, 9, 10]));
        await tester.runAsync(() => modelStreamController.close());
        final finishDeadline = DateTime.now().add(const Duration(seconds: 3));
        while (hfManager.isDownloading &&
            DateTime.now().isBefore(finishDeadline)) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump();
        await tester.pump();

        expect(hfManager.isDownloading, isFalse);
        expect(find.byKey(const ValueKey('ai_hf_delete_button')), findsOneWidget);
      },
    );

    testWidgets(
      'AiTaggerSettingsSection displays Resume & Discard banner when interrupted download exists on disk',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'e305.settings.ai_tagging_enabled.v1': true,
          'e305.settings.ai_warning_acknowledged.v1': true,
        });
        final prefs = await SharedPreferences.getInstance();
        final settingsRepo = SettingsRepository(prefs);
        await settingsRepo.load();

        final preset = HuggingFaceTaggerPreset.builtInPresets.first;
        final safeDir = preset.repoId.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '__');
        final modelDir = Directory('${tempDir.path}/ai_models/$safeDir');
        modelDir.createSync(recursive: true);
        File('${modelDir.path}/model.onnx.part').writeAsBytesSync(
          Uint8List(2 * 1024 * 1024),
        );
        File('${modelDir.path}/download_state.json').writeAsStringSync(
          jsonEncode({
            'repoId': preset.repoId,
            'displayName': preset.name,
            'status': 'interrupted',
            'updatedAt': DateTime.now().toUtc().toIso8601String(),
          }),
        );

        final hfManager = HuggingFaceModelManager(
          dio: Dio(),
          baseDirectoryProvider: () async => tempDir,
          backgroundNotifier: fakeNotifier,
        );
        final aiService = AiTaggerService(
          settingsRepository: settingsRepo,
          huggingFaceManager: hfManager,
          nativeBridge: _StubNativeAiBridge(),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: AiTaggerSettingsSection(
                  settingsRepository: settingsRepo,
                  aiTaggerService: aiService,
                ),
              ),
            ),
          ),
        );
        final bannerDeadline = DateTime.now().add(const Duration(seconds: 2));
        while (find
                .byKey(const ValueKey('ai_hf_interrupted_banner'))
                .evaluate()
                .isEmpty &&
            DateTime.now().isBefore(bannerDeadline)) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 10));
        }

        expect(
          find.byKey(const ValueKey('ai_hf_interrupted_banner')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('ai_hf_resume_download_button')),
          findsOneWidget,
        );
        expect(find.textContaining('2.0 MB saved'), findsWidgets);

        await tester.ensureVisible(
          find.byKey(const ValueKey('ai_hf_discard_download_button')),
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey('ai_hf_discard_download_button')),
        );
        final discardDeadline = DateTime.now().add(const Duration(seconds: 2));
        while (find
                .byKey(const ValueKey('ai_hf_interrupted_banner'))
                .evaluate()
                .isNotEmpty &&
            DateTime.now().isBefore(discardDeadline)) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 10));
        }

        expect(
          find.byKey(const ValueKey('ai_hf_interrupted_banner')),
          findsNothing,
        );
      },
    );
  });

  group('DefaultPostDownloadService failsafe streaming', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('e305_post_failsafe_');
    });

    tearDown(() async {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('streams to .part atomically and resumes via HTTP Range after transient error', () async {
      final fullBytes = Uint8List.fromList([11, 22, 33, 44, 55, 66, 77, 88]);
      var attempt = 0;
      String? retryRangeHeader;

      final dio = Dio();
      dio.httpClientAdapter = _DynamicAdapter((options) async {
        attempt++;
        if (attempt == 1) {
          final controller = StreamController<Uint8List>();
          Future<void>.microtask(() {
            controller.add(fullBytes.sublist(0, 4));
            controller.addError(const SocketException('Network hiccup'));
            controller.close();
          });
          return ResponseBody(
            controller.stream,
            200,
            headers: {
              Headers.contentLengthHeader: ['${fullBytes.length}'],
            },
          );
        }
        retryRangeHeader = options.headers['Range'] as String?;
        expect(retryRangeHeader, 'bytes=4-');
        final rest = fullBytes.sublist(4);
        return ResponseBody.fromBytes(
          rest,
          206,
          headers: {
            Headers.contentLengthHeader: ['${rest.length}'],
            'content-range': ['bytes 4-7/8'],
          },
        );
      });

      final service = DefaultPostDownloadService(
        dio: dio,
        platformOverride: TargetPlatform.linux,
        downloadsDirResolver: () async => tempDir,
        tempDirResolver: () async => tempDir,
        retryDelay: Duration.zero,
      );

      final result = await service.downloadPost(summary: _samplePost(901));
      expect(attempt, 2);
      expect(retryRangeHeader, 'bytes=4-');
      final saved = File(result.filePath!);
      expect(saved.existsSync(), isTrue);
      expect(saved.readAsBytesSync(), fullBytes);
      expect(File('${result.filePath!}.part').existsSync(), isFalse);
    });

    test('leaves no corrupt final file or .part after permanent failure or cancellation', () async {
      // 1. Permanent failure (truncated length on every attempt)
      final failDio = Dio();
      failDio.httpClientAdapter = _DynamicAdapter((options) async {
        return ResponseBody.fromBytes(
          Uint8List.fromList([1, 2]),
          200,
          headers: {
            Headers.contentLengthHeader: ['10'],
          },
        );
      });

      final failService = DefaultPostDownloadService(
        dio: failDio,
        platformOverride: TargetPlatform.linux,
        downloadsDirResolver: () async => tempDir,
        tempDirResolver: () async => tempDir,
        maxAttempts: 2,
        retryDelay: Duration.zero,
      );

      await expectLater(
        () => failService.downloadPost(summary: _samplePost(902)),
        throwsA(isA<ApiException>()),
      );
      final expectedPath = '${tempDir.path}/e305/e305_902.png';
      expect(File(expectedPath).existsSync(), isFalse);
      expect(File('$expectedPath.part').existsSync(), isFalse);

      // 2. Cancellation mid-stream cleans up .part and leaves no target file
      final cancelToken = CancelToken();
      final started = Completer<void>();
      final controller = StreamController<Uint8List>();
      final cancelDio = Dio();
      cancelDio.httpClientAdapter = _DynamicAdapter((options) async {
        controller.add(Uint8List.fromList([5, 6, 7]));
        if (!started.isCompleted) started.complete();
        return ResponseBody(
          controller.stream,
          200,
          headers: {
            Headers.contentLengthHeader: ['500'],
          },
        );
      });

      final cancelService = DefaultPostDownloadService(
        dio: cancelDio,
        platformOverride: TargetPlatform.linux,
        downloadsDirResolver: () async => tempDir,
        tempDirResolver: () async => tempDir,
        retryDelay: Duration.zero,
      );

      final dlFuture = cancelService.downloadPost(
        summary: _samplePost(903),
        cancelToken: cancelToken,
      );
      await started.future;
      await Future<void>.delayed(const Duration(milliseconds: 10));
      cancelToken.cancel('User cancelled');

      await expectLater(
        dlFuture,
        throwsA(
          isA<ApiException>().having((e) => e.isCancelled, 'isCancelled', isTrue),
        ),
      );
      await controller.close();
      final cancelPath = '${tempDir.path}/e305/e305_903.png';
      expect(File(cancelPath).existsSync(), isFalse);
      expect(File('$cancelPath.part').existsSync(), isFalse);
    });
  });

  group('PostDownloadQueue', () {
    late SharedPreferences prefs;
    late _FakeBackgroundDownloadNotifier fakeNotifier;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      fakeNotifier = _FakeBackgroundDownloadNotifier();
    });

    test('runs single post download with progress & completion notification', () async {
      final service = _FakePostDownloadService(({
        required summary,
        detail,
        onProgress,
        cancelToken,
      }) async {
        onProgress?.call(0.5);
        onProgress?.call(1.0);
        return PostDownloadResult(
          fileName: 'e305_${summary.id}.png',
          destinationDescription: 'Saved to Photos (e305)',
        );
      });

      final queue = PostDownloadQueue(
        downloadService: service,
        prefs: prefs,
        backgroundNotifier: fakeNotifier,
      );

      final result = await queue.enqueueSingle(summary: _samplePost(123));
      expect(result, isNotNull);
      expect(result!.fileName, 'e305_123.png');
      expect(queue.isRunning, isFalse);
      expect(queue.completed, 1);
      expect(queue.failed, 0);
      expect(prefs.getString(PostDownloadQueue.checkpointPrefsKey), isNull);

      final startEvent = fakeNotifier.events.firstWhere((e) => e.type == 'start');
      expect(startEvent.data['kind'], 'post');
      expect(startEvent.data['title'], 'Downloading post #123');
      final finishEvent = fakeNotifier.events.firstWhere(
        (e) => e.type == 'finish',
      );
      expect(finishEvent.data['success'], isTrue);
      expect(finishEvent.data['title'], 'Downloaded post #123');
    });

    test('runs batch download, retains failedPostIds, and posts partial summary', () async {
      final service = _FakePostDownloadService(({
        required summary,
        detail,
        onProgress,
        cancelToken,
      }) async {
        onProgress?.call(0.5);
        if (summary.id == 202) {
          throw const ApiException('Server 500', statusCode: 500);
        }
        onProgress?.call(1.0);
        return PostDownloadResult(
          fileName: 'e305_${summary.id}.png',
          destinationDescription: 'Saved to /tmp/e305_${summary.id}.png',
        );
      });

      final queue = PostDownloadQueue(
        downloadService: service,
        prefs: prefs,
        backgroundNotifier: fakeNotifier,
      );

      final batchResult = await queue.enqueueBatch([
        _samplePost(201),
        _samplePost(202),
        _samplePost(203),
      ]);

      expect(batchResult.total, 3);
      expect(batchResult.completed, 2);
      expect(batchResult.failed, 1);
      expect(batchResult.cancelled, isFalse);
      expect(batchResult.failedPostIds, [202]);
      expect(queue.failedPostIds, [202]);
      expect(queue.isRunning, isFalse);

      final finishEvent = fakeNotifier.events.firstWhere(
        (e) => e.type == 'finish',
      );
      expect(finishEvent.data['success'], isFalse);
      expect(finishEvent.data['title'], 'Downloaded 2 / 3 posts');
      expect(finishEvent.data['subtitle'], '1 failed');
    });

    test('cancels active batch from notification action and clears remaining queue', () async {
      final firstStarted = Completer<void>();
      final attemptedIds = <int>[];

      final service = _FakePostDownloadService(({
        required summary,
        detail,
        onProgress,
        cancelToken,
      }) async {
        attemptedIds.add(summary.id);
        if (!firstStarted.isCompleted) firstStarted.complete();
        final done = Completer<PostDownloadResult>();
        cancelToken?.whenCancel.then((_) {
          if (!done.isCompleted) {
            done.completeError(
              const ApiException('Download cancelled.', isCancelled: true),
            );
          }
        });
        return done.future;
      });

      final queue = PostDownloadQueue(
        downloadService: service,
        prefs: prefs,
        backgroundNotifier: fakeNotifier,
      );

      final batchFuture = queue.enqueueBatch([
        _samplePost(301),
        _samplePost(302),
        _samplePost(303),
      ]);

      await firstStarted.future;
      final jobId = fakeNotifier.events
          .firstWhere((e) => e.type == 'start')
          .jobId;
      fakeNotifier.simulateCancelTap(jobId);

      final res = await batchFuture;
      expect(res.cancelled, isTrue);
      expect(attemptedIds, [301]);
      expect(queue.isRunning, isFalse);
      expect(queue.wasCancelled, isTrue);
      expect(queue.activePostIds, isEmpty);
      expect(prefs.getString(PostDownloadQueue.checkpointPrefsKey), isNull);
      expect(fakeNotifier.events.any((e) => e.type == 'cancel'), isTrue);
    });

    test('recovers interrupted checkpoint after simulated app kill and supports resume & dismiss', () async {
      // Simulate a previous session killed after post #401 completed, leaving #402 and #403 in SharedPreferences.
      final savedCheckpoint = jsonEncode([
        {
          'id': 402,
          'fileUrl': 'https://static1.e621.net/data/402.png',
          'fileExt': 'png',
          'summaryJson': {
            'id': 402,
            'file_ext': 'png',
            'width': 1000,
            'height': 800,
            'file_url': 'https://static1.e621.net/data/402.png',
            'score': 50,
            'fav_count': 12,
            'is_favorited': false,
            'rating': 's',
          },
        },
        {
          'id': 403,
          'fileUrl': 'https://static1.e621.net/data/403.webm',
          'fileExt': 'webm',
          'summaryJson': {
            'id': 403,
            'file_ext': 'webm',
            'width': 1280,
            'height': 720,
            'file_url': 'https://static1.e621.net/data/403.webm',
            'score': 90,
            'fav_count': 30,
            'is_favorited': true,
            'rating': 'q',
          },
        },
      ]);
      await prefs.setString(
        PostDownloadQueue.checkpointPrefsKey,
        savedCheckpoint,
      );

      final downloadedIds = <int>[];
      final service = _FakePostDownloadService(({
        required summary,
        detail,
        onProgress,
        cancelToken,
      }) async {
        downloadedIds.add(summary.id);
        return PostDownloadResult(
          fileName: 'e305_${summary.id}.${summary.fileExt}',
          destinationDescription: 'Saved',
        );
      });

      final queue = PostDownloadQueue(
        downloadService: service,
        prefs: prefs,
        backgroundNotifier: fakeNotifier,
      );

      await queue.loadInterruptedDownloads();
      expect(queue.hasInterruptedDownloads, isTrue);
      expect(queue.interruptedCount, 2);
      expect(queue.interruptedPostIds, [402, 403]);

      final resumed = await queue.resumeInterrupted();
      expect(resumed.completed, 2);
      expect(resumed.failed, 0);
      expect(downloadedIds, [402, 403]);
      expect(queue.hasInterruptedDownloads, isFalse);
      expect(prefs.getString(PostDownloadQueue.checkpointPrefsKey), isNull);

      // Verify dismissInterrupted clears checkpoint without downloading
      await prefs.setString(
        PostDownloadQueue.checkpointPrefsKey,
        savedCheckpoint,
      );
      await queue.loadInterruptedDownloads();
      expect(queue.interruptedCount, 2);
      await queue.dismissInterrupted();
      expect(queue.hasInterruptedDownloads, isFalse);
      expect(queue.interruptedCount, 0);
      expect(prefs.getString(PostDownloadQueue.checkpointPrefsKey), isNull);
    });

    test(
      'Android 15 onServiceTimeout cancels active transfer while preserving checkpoint for Resume',
      () async {
        final firstStarted = Completer<void>();
        final attemptedIds = <int>[];
        var cancelForTimeout = true;

        final service = _FakePostDownloadService(({
          required summary,
          detail,
          onProgress,
          cancelToken,
        }) async {
          attemptedIds.add(summary.id);
          if (cancelForTimeout) {
            if (!firstStarted.isCompleted) firstStarted.complete();
            final done = Completer<PostDownloadResult>();
            cancelToken?.whenCancel.then((_) {
              if (!done.isCompleted) {
                done.completeError(
                  const ApiException('Paused by timeout', isCancelled: true),
                );
              }
            });
            return done.future;
          }
          return PostDownloadResult(
            fileName: 'e305_${summary.id}.png',
            destinationDescription: 'Saved',
          );
        });

        final queue = PostDownloadQueue(
          downloadService: service,
          prefs: prefs,
          backgroundNotifier: fakeNotifier,
        );

        final batchFuture = queue.enqueueBatch([
          _samplePost(501),
          _samplePost(502),
          _samplePost(503),
        ]);

        await firstStarted.future;
        final jobId = fakeNotifier.events
            .firstWhere((e) => e.type == 'start')
            .jobId;
        fakeNotifier.simulateServiceTimeout(jobId);

        final pausedResult = await batchFuture;
        expect(pausedResult.cancelled, isTrue);
        expect(pausedResult.failed, 0);
        expect(attemptedIds, [501]);
        expect(queue.isRunning, isFalse);
        expect(queue.hasInterruptedDownloads, isTrue);
        expect(queue.interruptedPostIds, [501, 502, 503]);

        // Checkpoint MUST remain persisted in SharedPreferences for Resume banner.
        final savedRaw = prefs.getString(PostDownloadQueue.checkpointPrefsKey);
        expect(savedRaw, isNotNull);
        expect(savedRaw, contains('501'));
        expect(savedRaw, contains('502'));
        expect(savedRaw, contains('503'));

        // Resuming completes all 3 posts cleanly.
        cancelForTimeout = false;
        attemptedIds.clear();
        final resumed = await queue.resumeInterrupted();
        expect(resumed.completed, 3);
        expect(resumed.failed, 0);
        expect(attemptedIds, [501, 502, 503]);
        expect(prefs.getString(PostDownloadQueue.checkpointPrefsKey), isNull);
      },
    );

    test(
      'enqueuing a new post while previous run is finishing never stalls the queue',
      () async {
        final finishGate = Completer<void>();
        final finishEntered = Completer<void>();
        var finishCalls = 0;

        fakeNotifier.onFinishJob = (jobId) async {
          finishCalls++;
          if (finishCalls == 1) {
            finishEntered.complete();
            await finishGate.future;
          }
        };

        final downloadedIds = <int>[];
        final service = _FakePostDownloadService(({
          required summary,
          detail,
          onProgress,
          cancelToken,
        }) async {
          downloadedIds.add(summary.id);
          return PostDownloadResult(
            fileName: 'e305_${summary.id}.png',
            destinationDescription: 'Saved',
          );
        });

        final queue = PostDownloadQueue(
          downloadService: service,
          prefs: prefs,
          backgroundNotifier: fakeNotifier,
        );

        final firstFuture = queue.enqueueSingle(summary: _samplePost(601));
        await finishEntered.future;

        // Enqueue post 602 right while run 1 is awaiting finishJob() in finally!
        final secondFuture = queue.enqueueSingle(summary: _samplePost(602));
        finishGate.complete();

        final results = await Future.wait([firstFuture, secondFuture]);
        expect(results[0]?.fileName, 'e305_601.png');
        expect(results[1]?.fileName, 'e305_602.png');
        expect(downloadedIds, [601, 602]);
        expect(queue.isRunning, isFalse);
      },
    );

    test(
      'MethodChannelBackgroundDownloadNotifier routes onServiceTimeout to timeout handler with cancel fallback',
      () async {
        const channel = MethodChannel('test.e305/bg_timeout_routing');
        final notifier = MethodChannelBackgroundDownloadNotifier(
          channel: channel,
          isAndroidOverride: true,
        );

        var timeoutCount = 0;
        var cancelCount = 0;
        var fallbackCancelCount = 0;

        notifier.registerCancelHandler('post_job', () => cancelCount++);
        notifier.registerTimeoutHandler('post_job', () => timeoutCount++);
        notifier.registerCancelHandler('hf_job', () => fallbackCancelCount++);

        notifier.triggerTimeoutHandler('post_job');
        expect(timeoutCount, 1);
        expect(cancelCount, 0);

        notifier.triggerTimeoutHandler('hf_job');
        expect(fallbackCancelCount, 1);

        notifier.unregisterTimeoutHandler('post_job');
        notifier.triggerTimeoutHandler('post_job');
        expect(timeoutCount, 1);
        expect(cancelCount, 1);
      },
    );
  });
}
