import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/downloads/background_download_notifier.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/posts/post_download_queue.dart';
import 'package:e305/data/posts/post_downloader.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePostDownloadService implements PostDownloadService {
  _FakePostDownloadService(this._handler);

  final Future<PostDownloadResult> Function({
    required PostSummary summary,
    PostDetail? detail,
    void Function(double? progress)? onProgress,
    CancelToken? cancelToken,
  }) _handler;

  @override
  Future<PostDownloadResult> downloadPost({
    required PostSummary summary,
    PostDetail? detail,
    void Function(double? progress)? onProgress,
    CancelToken? cancelToken,
  }) => _handler(
    summary: summary,
    detail: detail,
    onProgress: onProgress,
    cancelToken: cancelToken,
  );
}

class _FakeBackgroundDownloadNotifier implements BackgroundDownloadNotifier {
  final List<String> startedJobIds = <String>[];
  final List<String> cancelledJobIds = <String>[];
  final Map<String, VoidCallback> cancelHandlers = <String, VoidCallback>{};
  final Map<String, VoidCallback> timeoutHandlers = <String, VoidCallback>{};
  Future<void> Function(String jobId)? onFinishJob;

  @override
  Future<bool> requestNotificationPermission() async => true;

  @override
  Future<void> startJob({
    required String jobId,
    required String kind,
    required String title,
    String subtitle = '',
    int? progress,
    bool indeterminate = true,
  }) async {
    startedJobIds.add(jobId);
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
  }) async {}

  @override
  Future<void> finishJob({
    required String jobId,
    required String kind,
    required String title,
    String subtitle = '',
    required bool success,
    bool showResult = true,
  }) async {
    if (onFinishJob != null) {
      await onFinishJob!(jobId);
    }
  }

  @override
  Future<void> cancelJob(String jobId) async {
    cancelledJobIds.add(jobId);
  }

  @override
  void registerCancelHandler(String jobId, VoidCallback onCancel) {
    cancelHandlers[jobId] = onCancel;
  }

  @override
  void unregisterCancelHandler(String jobId) {
    cancelHandlers.remove(jobId);
  }

  @override
  void registerTimeoutHandler(String jobId, VoidCallback onTimeout) {
    timeoutHandlers[jobId] = onTimeout;
  }

  @override
  void unregisterTimeoutHandler(String jobId) {
    timeoutHandlers.remove(jobId);
  }
}

PostSummary _samplePost(int id) => PostSummary(
  id: id,
  fileExt: 'png',
  width: 800,
  height: 600,
  duration: null,
  previewUrl: 'https://static1.e621.net/p/$id.jpg',
  previewWebp: null,
  sampleUrl: 'https://static1.e621.net/s/$id.jpg',
  fileUrl: 'https://static1.e621.net/data/$id.png',
  score: 10,
  favCount: 5,
  isFavorited: false,
  rating: 's',
);

String _encodedCheckpoint(List<int> ids) => jsonEncode([
  for (final id in ids)
    {
      'id': id,
      'fileUrl': 'https://static1.e621.net/data/$id.png',
      'fileExt': 'png',
      'summaryJson': {
        'id': id,
        'file_ext': 'png',
        'width': 800,
        'height': 600,
        'file_url': 'https://static1.e621.net/data/$id.png',
        'score': 10,
        'fav_count': 5,
        'is_favorited': false,
        'rating': 's',
      },
    },
]);

void main() {
  late SharedPreferences prefs;
  late _FakeBackgroundDownloadNotifier notifier;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    notifier = _FakeBackgroundDownloadNotifier();
  });

  test(
    'loadInterruptedDownloads() does not call notifyListeners() when disposed before prefs resolve',
    () async {
      await prefs.setString(
        PostDownloadQueue.checkpointPrefsKey,
        _encodedCheckpoint([101, 102]),
      );

      final prefsGate = Completer<SharedPreferences>();
      final service = _FakePostDownloadService(({
        required summary,
        detail,
        onProgress,
        cancelToken,
      }) async {
        return const PostDownloadResult(
          fileName: 'noop.png',
          destinationDescription: 'Saved',
        );
      });

      final queue = PostDownloadQueue(
        downloadService: service,
        prefsProvider: () => prefsGate.future,
        backgroundNotifier: notifier,
      );

      var notifications = 0;
      queue.addListener(() => notifications++);

      final loadFuture = queue.loadInterruptedDownloads();
      queue.dispose();
      prefsGate.complete(prefs);

      await loadFuture;
      expect(notifications, 0);
    },
  );

  test(
    'loadInterruptedDownloads() racing with enqueueSingle() during async _resolvePrefs() never overwrites active run into interruptedItems',
    () async {
      await prefs.setString(
        PostDownloadQueue.checkpointPrefsKey,
        _encodedCheckpoint([901]),
      );

      final prefsGate = Completer<SharedPreferences>();
      final dlGate = Completer<void>();
      final service = _FakePostDownloadService(({
        required summary,
        detail,
        onProgress,
        cancelToken,
      }) async {
        await dlGate.future;
        return PostDownloadResult(
          fileName: 'e305_${summary.id}.png',
          destinationDescription: 'Saved',
        );
      });

      final queue = PostDownloadQueue(
        downloadService: service,
        prefsProvider: () => prefsGate.future,
        backgroundNotifier: notifier,
      );

      final loadFuture = queue.loadInterruptedDownloads();
      final downloadFuture = queue.enqueueSingle(summary: _samplePost(201));

      prefsGate.complete(prefs);
      await loadFuture;
      expect(queue.hasInterruptedDownloads, isFalse);
      expect(queue.interruptedPostIds, isEmpty);

      dlGate.complete();
      final result = await downloadFuture;
      expect(result?.fileName, 'e305_201.png');
      queue.dispose();
    },
  );

  test(
    'dispose() mid-batch cancels active token, unregisters notifier handlers, resolves pending completers, and preserves persisted checkpoint',
    () async {
      final firstStarted = Completer<void>();
      final attemptedIds = <int>[];
      CancelToken? capturedToken;

      final service = _FakePostDownloadService(({
        required summary,
        detail,
        onProgress,
        cancelToken,
      }) async {
        attemptedIds.add(summary.id);
        capturedToken = cancelToken;
        if (!firstStarted.isCompleted) firstStarted.complete();
        final done = Completer<PostDownloadResult>();
        cancelToken?.whenCancel.then((_) {
          if (!done.isCompleted) {
            done.completeError(
              const ApiException('Cancelled', isCancelled: true),
            );
          }
        });
        return done.future;
      });

      final queue = PostDownloadQueue(
        downloadService: service,
        prefs: prefs,
        backgroundNotifier: notifier,
      );

      var notificationsAfterDispose = 0;
      var disposed = false;
      queue.addListener(() {
        if (disposed) {
          notificationsAfterDispose++;
        }
      });

      final batchFuture = queue.enqueueBatch([
        _samplePost(301),
        _samplePost(302),
        _samplePost(303),
      ]);

      await firstStarted.future;
      final jobId = notifier.startedJobIds.single;
      expect(notifier.cancelHandlers.containsKey(jobId), isTrue);
      expect(notifier.timeoutHandlers.containsKey(jobId), isTrue);

      disposed = true;
      queue.dispose();

      final result = await batchFuture;
      await Future<void>.delayed(Duration.zero);

      expect(result.cancelled, isTrue);
      expect(attemptedIds, [301]);
      expect(capturedToken?.isCancelled, isTrue);
      expect(notifier.cancelHandlers.containsKey(jobId), isFalse);
      expect(notifier.timeoutHandlers.containsKey(jobId), isFalse);
      expect(notifier.cancelledJobIds, contains(jobId));
      expect(notificationsAfterDispose, 0);

      // Persisted resume checkpoint is preserved across dispose().
      expect(prefs.getString(PostDownloadQueue.checkpointPrefsKey), isNotNull);

      // Subsequent calls after dispose() are safe no-ops.
      expect(await queue.enqueueSingle(summary: _samplePost(304)), isNull);
      final afterDisposeBatch = await queue.enqueueBatch([_samplePost(305)]);
      expect(afterDisposeBatch.total, 0);
      final afterDisposeResume = await queue.resumeInterrupted();
      expect(afterDisposeResume.total, 0);
      await queue.dismissInterrupted();
      queue.pauseForServiceTimeout();
      queue.cancelCurrent();
      await queue.loadInterruptedDownloads();
    },
  );

  test(
    'pauseForServiceTimeout() during _isFinishing preserves queued post checkpoint and dismissInterrupted() does not clear active checkpoint',
    () async {
      final finishEntered = Completer<void>();
      final finishGate = Completer<void>();
      var finishCalls = 0;

      notifier.onFinishJob = (jobId) async {
        finishCalls++;
        if (finishCalls == 1) {
          finishEntered.complete();
          await finishGate.future;
        }
      };

      final service = _FakePostDownloadService(({
        required summary,
        detail,
        onProgress,
        cancelToken,
      }) async {
        return PostDownloadResult(
          fileName: 'e305_${summary.id}.png',
          destinationDescription: 'Saved',
        );
      });

      final queue = PostDownloadQueue(
        downloadService: service,
        prefs: prefs,
        backgroundNotifier: notifier,
      );

      final firstFuture = queue.enqueueSingle(summary: _samplePost(401));
      await finishEntered.future;

      // Enqueue post 402 while run 1 is awaiting finishJob() (_isFinishing == true).
      final secondFuture = queue.enqueueSingle(summary: _samplePost(402));
      // dismissInterrupted while active must NOT wipe the checkpoint.
      await queue.dismissInterrupted();
      await Future<void>.delayed(Duration.zero);
      expect(
        prefs.getString(PostDownloadQueue.checkpointPrefsKey),
        contains('402'),
      );

      // Simulate service timeout while run 1 is still finishing.
      queue.pauseForServiceTimeout();
      finishGate.complete();

      await Future.wait([firstFuture, secondFuture]);

      expect(queue.isRunning, isFalse);
      expect(queue.hasInterruptedDownloads, isTrue);
      expect(queue.interruptedPostIds, [402]);
      expect(
        prefs.getString(PostDownloadQueue.checkpointPrefsKey),
        contains('402'),
      );
      expect(queue.statusLabel, 'Download paused (tap Resume to continue)');
      queue.dispose();
    },
  );
}
