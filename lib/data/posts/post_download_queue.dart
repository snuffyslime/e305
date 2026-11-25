import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/e621_api_client.dart';
import '../downloads/background_download_notifier.dart';
import '../security/network_security.dart';
import 'post_detail.dart';
import 'post_summary.dart';
import 'post_downloader.dart';

/// Summary returned when a batch (or resumed) download finishes.
class PostDownloadBatchResult {
  const PostDownloadBatchResult({
    required this.total,
    required this.completed,
    required this.failed,
    required this.cancelled,
    required this.failedPostIds,
    required this.results,
  });

  final int total;
  final int completed;
  final int failed;
  final bool cancelled;
  final List<int> failedPostIds;
  final List<PostDownloadResult> results;
}

class _QueuedItemOutcome {
  const _QueuedItemOutcome({this.result, this.cancelled = false});

  final PostDownloadResult? result;
  final bool cancelled;
}

class _QueuedPostItem {
  _QueuedPostItem({
    required this.summary,
    this.detail,
    required this.completer,
  });

  final PostSummary summary;
  final PostDetail? detail;
  final Completer<_QueuedItemOutcome> completer;

  int get id => summary.id;
}

/// App-level queue for single and batch post downloads.
///
/// Runs independently of any screen lifecycle so downloads keep running when
/// the user navigates away or backgrounds the app, drives Android Foreground
/// Service notifications via [BackgroundDownloadNotifier], and persists pending
/// items in [SharedPreferences] so interrupted queues can be resumed after an
/// unexpected kill.
class PostDownloadQueue extends ChangeNotifier {
  PostDownloadQueue({
    required this.downloadService,
    SharedPreferences? prefs,
    Future<SharedPreferences> Function()? prefsProvider,
    BackgroundDownloadNotifier? backgroundNotifier,
  }) : _cachedPrefs = prefs,
       _prefsProvider = prefsProvider ?? SharedPreferences.getInstance,
       _backgroundNotifierOverride = backgroundNotifier;

  static const String checkpointPrefsKey = 'e305.pending_post_downloads.v1';
  static const Duration _progressNotifyInterval = Duration(milliseconds: 120);

  static const String timeoutPauseCancelReason =
      DefaultPostDownloadService.timeoutPauseCancelReason;

  final PostDownloadService downloadService;
  SharedPreferences? _cachedPrefs;
  final Future<SharedPreferences> Function() _prefsProvider;
  final BackgroundDownloadNotifier? _backgroundNotifierOverride;

  final Queue<_QueuedPostItem> _pending = Queue<_QueuedPostItem>();
  final Map<int, _QueuedPostItem> _activeItemsById = <int, _QueuedPostItem>{};
  final Set<int> _activePostIds = <int>{};
  final List<int> _failedPostIds = <int>[];
  List<PostSummary> _interruptedItems = <PostSummary>[];

  bool _isRunning = false;
  bool _isFinishing = false;
  bool _isBatch = false;
  int _completed = 0;
  int _failed = 0;
  int _total = 0;
  int? _currentPostId;
  double? _currentPostProgress;
  String _statusLabel = '';
  bool _wasCancelled = false;
  bool _pausedForTimeout = false;
  PostDownloadResult? _lastResult;
  String? _lastError;

  CancelToken? _activeCancelToken;
  String? _activeJobId;
  int _jobSequence = 0;
  Future<void>? _pumpFuture;
  Future<void> _checkpointChain = Future<void>.value();
  DateTime? _lastProgressNotifyAt;
  bool _disposed = false;

  BackgroundDownloadNotifier get _notifier =>
      _backgroundNotifierOverride ?? BackgroundDownloadNotifier.instance;

  /// Whether at least one post download is currently executing.
  bool get isRunning => _isRunning;

  /// Whether the active or most recent run contains more than one post.
  bool get isBatch => _isBatch;

  /// Number of posts saved successfully in the current/last run.
  int get completed => _completed;

  /// Number of posts that failed in the current/last run.
  int get failed => _failed;

  /// Total posts enqueued in the current/last run.
  int get total => _total;

  /// Post IDs that failed in the current/last run.
  List<int> get failedPostIds => List<int>.unmodifiable(_failedPostIds);

  /// Human-readable status string for banners & snackbars.
  String get statusLabel => _statusLabel;

  /// Overall progress (`0.0..1.0`), or `null` when indeterminate/idle.
  double? get progress {
    if (!_isRunning || _total <= 0) return null;
    if (!_isBatch) {
      return _currentPostProgress?.clamp(0.0, 1.0);
    }
    final fraction = (_completed + _failed + (_currentPostProgress ?? 0.0)) /
        _total;
    return fraction.clamp(0.0, 1.0);
  }

  /// Post IDs currently queued or actively downloading.
  Set<int> get activePostIds => Set<int>.unmodifiable(_activePostIds);

  /// Whether [postId] is currently queued or downloading.
  bool isPostActive(int postId) => _activePostIds.contains(postId);

  /// Post ID currently being streamed, or `null` when idle.
  int? get currentPostId => _currentPostId;

  /// Whether the last run was cancelled by the user.
  bool get wasCancelled => _wasCancelled;

  /// Most recent successful single download result.
  PostDownloadResult? get lastResult => _lastResult;

  /// Most recent download error message (if any).
  String? get lastError => _lastError;

  /// Whether persisted interrupted downloads from a prior session exist.
  bool get hasInterruptedDownloads => _interruptedItems.isNotEmpty;

  /// Number of interrupted posts awaiting resume or dismissal.
  int get interruptedCount => _interruptedItems.length;

  /// IDs of interrupted posts awaiting resume or dismissal.
  List<int> get interruptedPostIds =>
      List<int>.unmodifiable(_interruptedItems.map((p) => p.id));

  /// Loads any interrupted post downloads persisted in [SharedPreferences]
  /// before an unexpected app termination.
  Future<void> loadInterruptedDownloads() async {
    if (_disposed || _isRunning) return;
    final prefs = await _resolvePrefs();
    if (_disposed || _isRunning) return;
    final raw = prefs?.getString(checkpointPrefsKey);
    if (raw == null || raw.trim().isEmpty) {
      if (_interruptedItems.isNotEmpty) {
        _interruptedItems = <PostSummary>[];
        _notifyNow();
      }
      return;
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        _interruptedItems = <PostSummary>[];
        _notifyNow();
        return;
      }
      final parsed = <PostSummary>[];
      final seen = <int>{};
      for (final entry in decoded) {
        final summary = _deserializeQueuedEntry(entry);
        if (summary != null && summary.id > 0 && seen.add(summary.id)) {
          parsed.add(summary);
        }
      }
      _interruptedItems = parsed;
      _notifyNow();
    } catch (_) {
      _interruptedItems = <PostSummary>[];
      _notifyNow();
    }
  }

  /// Enqueues a single post download. If the same post is already queued or
  /// downloading, returns its existing future.
  Future<PostDownloadResult?> enqueueSingle({
    required PostSummary summary,
    PostDetail? detail,
  }) async {
    if (_disposed) return null;
    final outcome = await _enqueueSingleWithOutcome(
      summary: summary,
      detail: detail,
    );
    return outcome.result;
  }

  Future<_QueuedItemOutcome> _enqueueSingleWithOutcome({
    required PostSummary summary,
    PostDetail? detail,
  }) async {
    if (_disposed) return const _QueuedItemOutcome(cancelled: true);
    final existing = _activeItemsById[summary.id];
    if (existing != null) {
      return existing.completer.future;
    }

    final item = _QueuedPostItem(
      summary: summary,
      detail: detail,
      completer: Completer<_QueuedItemOutcome>(),
    );
    _enqueueItems([item], forceBatch: false);
    final outcome = await item.completer.future;
    final pump = _pumpFuture;
    if (!_disposed && _pending.isEmpty && pump != null) {
      await pump;
    }
    return outcome;
  }

  /// Enqueues a batch of posts for sequential background downloading.
  Future<PostDownloadBatchResult> enqueueBatch(
    List<PostSummary> posts, {
    Map<int, PostDetail>? detailsById,
  }) async {
    if (_disposed) {
      return const PostDownloadBatchResult(
        total: 0,
        completed: 0,
        failed: 0,
        cancelled: false,
        failedPostIds: [],
        results: [],
      );
    }
    final newItems = <_QueuedPostItem>[];
    final seen = <int>{..._activePostIds};

    for (final post in posts) {
      if (!seen.add(post.id)) continue;
      newItems.add(
        _QueuedPostItem(
          summary: post,
          detail: detailsById?[post.id] ?? post.preloadedDetail,
          completer: Completer<_QueuedItemOutcome>(),
        ),
      );
    }

    if (newItems.isEmpty) {
      return const PostDownloadBatchResult(
        total: 0,
        completed: 0,
        failed: 0,
        cancelled: false,
        failedPostIds: [],
        results: [],
      );
    }

    _enqueueItems(newItems, forceBatch: newItems.length > 1);

    final results = <PostDownloadResult>[];
    final failedIds = <int>[];
    var anyCancelled = false;
    for (final item in newItems) {
      final outcome = await item.completer.future;
      if (outcome.result != null) {
        results.add(outcome.result!);
      } else if (outcome.cancelled) {
        anyCancelled = true;
      } else {
        failedIds.add(item.id);
      }
    }
    final pump = _pumpFuture;
    if (!_disposed && _pending.isEmpty && pump != null) {
      await pump;
    }

    return PostDownloadBatchResult(
      total: newItems.length,
      completed: results.length,
      failed: failedIds.length,
      cancelled: anyCancelled,
      failedPostIds: List<int>.unmodifiable(failedIds),
      results: List<PostDownloadResult>.unmodifiable(results),
    );
  }

  /// Resumes all persisted interrupted downloads from a prior session.
  Future<PostDownloadBatchResult> resumeInterrupted() async {
    if (_disposed) {
      return const PostDownloadBatchResult(
        total: 0,
        completed: 0,
        failed: 0,
        cancelled: false,
        failedPostIds: [],
        results: [],
      );
    }
    if (_interruptedItems.isEmpty) {
      await loadInterruptedDownloads();
    }
    if (_disposed || _interruptedItems.isEmpty) {
      return const PostDownloadBatchResult(
        total: 0,
        completed: 0,
        failed: 0,
        cancelled: false,
        failedPostIds: [],
        results: [],
      );
    }

    final toResume = List<PostSummary>.from(_interruptedItems);
    _interruptedItems = <PostSummary>[];
    _notifyNow();

    if (toResume.length == 1) {
      final post = toResume.first;
      final outcome = await _enqueueSingleWithOutcome(
        summary: post,
        detail: post.preloadedDetail,
      );
      final res = outcome.result;
      final failed = res == null && !outcome.cancelled;
      return PostDownloadBatchResult(
        total: 1,
        completed: res != null ? 1 : 0,
        failed: failed ? 1 : 0,
        cancelled: outcome.cancelled,
        failedPostIds: failed ? [post.id] : const [],
        results: res != null ? [res] : const [],
      );
    }
    return enqueueBatch(toResume);
  }

  /// Dismisses persisted interrupted downloads and clears the checkpoint.
  Future<void> dismissInterrupted() async {
    if (_disposed) return;
    _interruptedItems = <PostSummary>[];
    if (!_isRunning && _pending.isEmpty) {
      await _clearCheckpoint();
    }
    _notifyNow();
  }

  /// Pauses the active download queue when Android 15 terminates the
  /// `dataSync` foreground service due to a timeout.
  ///
  /// Cancels the in-flight HTTP transfer cleanly while preserving all
  /// unfinished posts (including the active post) in the persisted checkpoint
  /// so the Resume banner appears instead of losing the queue.
  void pauseForServiceTimeout() {
    if (_disposed ||
        (!_isRunning && _pending.isEmpty) ||
        (_isFinishing && _pending.isEmpty)) {
      return;
    }
    _pausedForTimeout = true;
    _statusLabel = 'Download paused (tap Resume to continue)';

    final remainingItems = _pending.toList(growable: false);
    if (remainingItems.isNotEmpty) {
      _interruptedItems = [
        for (final item in remainingItems) _snapshotSummary(item),
      ];
      unawaited(_persistCheckpointForItems(remainingItems));
    }

    final token = _activeCancelToken;
    if (token != null && !token.isCancelled) {
      token.cancel(timeoutPauseCancelReason);
    }

    final currentId = _currentPostId;
    _pending.clear();
    for (final item in remainingItems) {
      if (item.id == currentId) continue;
      _activeItemsById.remove(item.id);
      _activePostIds.remove(item.id);
      if (!item.completer.isCompleted) {
        item.completer.complete(const _QueuedItemOutcome(cancelled: true));
      }
    }

    _notifyNow();
  }

  /// Cancels the currently active download and clears all remaining queued items.
  void cancelCurrent() {
    if (_disposed || (!_isRunning && _pending.isEmpty)) return;
    _wasCancelled = true;
    _pausedForTimeout = false;
    _interruptedItems = <PostSummary>[];
    _statusLabel = 'Download cancelled';

    final token = _activeCancelToken;
    if (token != null && !token.isCancelled) {
      token.cancel('User cancelled');
    }

    // Complete waiting items (excluding the active item, which completes when
    // the pump loop catches cancellation).
    final currentId = _currentPostId;
    final remaining = _pending.toList();
    _pending.clear();
    for (final item in remaining) {
      if (item.id == currentId) continue;
      _activeItemsById.remove(item.id);
      _activePostIds.remove(item.id);
      if (!item.completer.isCompleted) {
        item.completer.complete(const _QueuedItemOutcome(cancelled: true));
      }
    }

    unawaited(_clearCheckpoint());
    _notifyNow();
  }

  void _enqueueItems(List<_QueuedPostItem> items, {required bool forceBatch}) {
    if (_disposed) return;
    // Best-effort, non-blocking notification permission request.
    unawaited(_notifier.requestNotificationPermission());

    for (final item in items) {
      _pending.addLast(item);
      _activeItemsById[item.id] = item;
      _activePostIds.add(item.id);
    }

    if (_pumpFuture == null) {
      _completed = 0;
      _failed = 0;
      _total = items.length;
      _failedPostIds.clear();
      _wasCancelled = false;
      _pausedForTimeout = false;
      _lastResult = null;
      _lastError = null;
      _isBatch = forceBatch || items.length > 1;
      _isRunning = true;
      _updateStatusLabel(items.first.id);
      unawaited(_persistCheckpoint());
      _notifyNow();
      _pumpFuture = _runPumpLoop();
    } else if (_isFinishing) {
      // Previous pump is finishing its teardown awaits; keep items queued so
      // its `finally` block immediately kicks off a fresh run for them.
      unawaited(_persistCheckpoint());
      _notifyNow();
    } else {
      _total += items.length;
      if (_total > 1) {
        _isBatch = true;
      }
      _updateStatusLabel(_currentPostId ?? items.first.id);
      unawaited(_persistCheckpoint());
      _notifyNow();
    }
  }

  Future<void> _runPumpLoop() async {
    if (_disposed) return;
    final jobId = 'post_download_${++_jobSequence}';
    _activeJobId = jobId;
    _notifier.registerCancelHandler(jobId, cancelCurrent);
    _notifier.registerTimeoutHandler(jobId, pauseForServiceTimeout);

    final firstItem = _pending.isNotEmpty ? _pending.first : null;
    await _notifier.startJob(
      jobId: jobId,
      kind: 'post',
      title: _notificationTitle(firstItem?.id),
      subtitle: firstItem != null ? 'Preparing download…' : '',
      progress: 0,
      indeterminate: true,
    );

    int? lastSinglePostId;
    PostDownloadResult? lastSingleResult;
    String? lastSingleError;

    try {
      while (_pending.isNotEmpty &&
          !_wasCancelled &&
          !_pausedForTimeout &&
          !_disposed) {
        final item = _pending.first;
        _currentPostId = item.id;
        _currentPostProgress = 0.0;
        lastSinglePostId = item.id;
        _updateStatusLabel(item.id);
        _notifyNow();

        final cancelToken = CancelToken();
        _activeCancelToken = cancelToken;

        await _notifier.updateJob(
          jobId: jobId,
          kind: 'post',
          title: _notificationTitle(item.id),
          subtitle: _notificationSubtitle(item.id, null),
          progress: _notificationPercent(),
          indeterminate: !_isBatch,
          force: true,
        );
        if (_disposed) break;

        try {
          final result = await downloadService.downloadPost(
            summary: item.summary,
            detail: item.detail,
            cancelToken: cancelToken,
            onProgress: (p) {
              if (_disposed) return;
              _currentPostProgress = p;
              _notifyProgressThrottled(p);
              unawaited(
                _notifier.updateJob(
                  jobId: jobId,
                  kind: 'post',
                  title: _notificationTitle(item.id),
                  subtitle: _notificationSubtitle(item.id, p),
                  progress: _notificationPercent(),
                  indeterminate: !_isBatch && p == null,
                ),
              );
            },
          );

          if (_disposed) {
            _removeFinishedItem(item);
            if (!item.completer.isCompleted) {
              item.completer.complete(const _QueuedItemOutcome(cancelled: true));
            }
            break;
          }

          _completed++;
          _lastResult = result;
          lastSingleResult = result;
          _removeFinishedItem(item);
          if (!item.completer.isCompleted) {
            item.completer.complete(_QueuedItemOutcome(result: result));
          }
          await _persistCheckpoint();
          _notifyNow();
        } catch (error) {
          final isCancel =
              _disposed ||
              _wasCancelled ||
              _pausedForTimeout ||
              (error is ApiException && error.isCancelled) ||
              (error is DioException && CancelToken.isCancel(error));
          _removeFinishedItem(item);
          if (isCancel) {
            if (!_pausedForTimeout && !_disposed) {
              _wasCancelled = true;
            }
            if (!item.completer.isCompleted) {
              item.completer.complete(
                const _QueuedItemOutcome(cancelled: true),
              );
            }
            break;
          }

          _failed++;
          _failedPostIds.add(item.id);
          final message = error is ApiException
              ? error.message
              : 'Failed to download post #${item.id}: ${NetworkSecurity.sanitizeErrorMessage(error)}';
          _lastError = message;
          lastSingleError = message;
          if (!item.completer.isCompleted) {
            item.completer.complete(const _QueuedItemOutcome());
          }
          await _persistCheckpoint();
          _notifyNow();
        } finally {
          if (identical(_activeCancelToken, cancelToken)) {
            _activeCancelToken = null;
          }
        }
      }
    } finally {
      _isFinishing = true;
      final stoppedByCancel = _wasCancelled;
      final stoppedByTimeout = _pausedForTimeout;

      // Complete any remaining items only if the run was explicitly cancelled,
      // paused for service timeout, or disposed (items enqueued during teardown
      // survive).
      if (stoppedByCancel || stoppedByTimeout || _disposed) {
        while (_pending.isNotEmpty) {
          final leftover = _pending.removeFirst();
          _activeItemsById.remove(leftover.id);
          _activePostIds.remove(leftover.id);
          if (!leftover.completer.isCompleted) {
            leftover.completer.complete(
              const _QueuedItemOutcome(cancelled: true),
            );
          }
        }
      }

      _currentPostId = null;
      _currentPostProgress = null;
      _notifier.unregisterCancelHandler(jobId);
      _notifier.unregisterTimeoutHandler(jobId);
      if (_activeJobId == jobId) {
        _activeJobId = null;
      }

      if (_disposed) {
        _isFinishing = false;
        _activeItemsById.clear();
        _activePostIds.clear();
        _isRunning = false;
        _pumpFuture = null;
      } else {
        if (stoppedByTimeout) {
          // Preserve the persisted checkpoint so the Resume banner appears.
          await _checkpointChain;
          _statusLabel = 'Download paused (tap Resume to continue)';
          await _notifier.cancelJob(jobId);
        } else {
          if (!_pausedForTimeout && !_disposed) {
            if (_pending.isEmpty) {
              await _clearCheckpoint();
            } else {
              await _persistCheckpoint();
            }
          }

          if (!_disposed && !_pausedForTimeout) {
            if (stoppedByCancel) {
              _statusLabel = 'Download cancelled';
              await _notifier.cancelJob(jobId);
            } else if (!_isBatch && _total == 1) {
              if (_completed == 1 && lastSingleResult != null) {
                _statusLabel = 'Downloaded post #$lastSinglePostId';
                await _notifier.finishJob(
                  jobId: jobId,
                  kind: 'post',
                  title: 'Downloaded post #$lastSinglePostId',
                  subtitle: lastSingleResult.destinationDescription,
                  success: true,
                );
              } else {
                _statusLabel = 'Failed to download post #$lastSinglePostId';
                await _notifier.finishJob(
                  jobId: jobId,
                  kind: 'post',
                  title: 'Failed to download post #$lastSinglePostId',
                  subtitle: lastSingleError ?? 'Download failed.',
                  success: false,
                );
              }
            } else {
              if (_failed == 0) {
                _statusLabel = 'Downloaded $_completed posts';
                await _notifier.finishJob(
                  jobId: jobId,
                  kind: 'post',
                  title: 'Downloaded $_completed posts',
                  subtitle: 'All $_completed posts saved',
                  success: true,
                );
              } else if (_completed > 0) {
                _statusLabel =
                    'Downloaded $_completed / $_total posts ($_failed failed)';
                await _notifier.finishJob(
                  jobId: jobId,
                  kind: 'post',
                  title: 'Downloaded $_completed / $_total posts',
                  subtitle: '$_failed failed',
                  success: false,
                );
              } else {
                _statusLabel = 'Failed to download $_failed posts';
                await _notifier.finishJob(
                  jobId: jobId,
                  kind: 'post',
                  title: 'Post download failed',
                  subtitle: '$_failed posts failed to download',
                  success: false,
                );
              }
            }
          }
        }

        if (_pausedForTimeout && !_disposed) {
          await _checkpointChain;
          _statusLabel = 'Download paused (tap Resume to continue)';
        }

        _isFinishing = false;
        if (_disposed) {
          _activeItemsById.clear();
          _activePostIds.clear();
          _isRunning = false;
          _pumpFuture = null;
        } else if (!_pausedForTimeout && _pending.isNotEmpty) {
          // Items were enqueued while the previous run was finishing;
          // immediately start a new pump cycle so they never stall.
          _completed = 0;
          _failed = 0;
          _total = _pending.length;
          _failedPostIds.clear();
          _wasCancelled = false;
          _pausedForTimeout = false;
          _lastResult = null;
          _lastError = null;
          _isBatch = _pending.length > 1;
          _isRunning = true;
          _updateStatusLabel(_pending.first.id);
          unawaited(_persistCheckpoint());
          _notifyNow();
          _pumpFuture = _runPumpLoop();
        } else {
          _activeItemsById.clear();
          _activePostIds.clear();
          _isRunning = false;
          _pumpFuture = null;
          _notifyNow();
        }
      }
    }
  }

  void _removeFinishedItem(_QueuedPostItem item) {
    if (_pending.isNotEmpty && identical(_pending.first, item)) {
      _pending.removeFirst();
    } else {
      _pending.remove(item);
    }
    _activeItemsById.remove(item.id);
    _activePostIds.remove(item.id);
  }

  void _updateStatusLabel(int? activePostId) {
    if (!_isBatch) {
      _statusLabel = activePostId != null
          ? 'Downloading post #$activePostId'
          : 'Downloading post…';
    } else {
      final currentIndex = (_completed + _failed + 1).clamp(1, _total);
      _statusLabel = 'Downloading $currentIndex / $_total posts';
    }
  }

  String _notificationTitle(int? activePostId) {
    if (!_isBatch) {
      return activePostId != null
          ? 'Downloading post #$activePostId'
          : 'Downloading post…';
    }
    final currentIndex = (_completed + _failed + 1).clamp(1, _total);
    return 'Downloading $currentIndex / $_total posts';
  }

  String _notificationSubtitle(int postId, double? itemProgress) {
    if (!_isBatch) {
      if (itemProgress == null) return 'Downloading…';
      return '${(itemProgress * 100).round().clamp(0, 100)}%';
    }
    if (_failed > 0) {
      return 'Post #$postId · $_failed failed';
    }
    return 'Post #$postId';
  }

  int? _notificationPercent() {
    final p = progress;
    if (p == null) return null;
    return (p * 100).round().clamp(0, 100);
  }

  Future<SharedPreferences?> _resolvePrefs() async {
    if (_cachedPrefs != null) return _cachedPrefs;
    try {
      _cachedPrefs = await _prefsProvider();
      return _cachedPrefs;
    } catch (_) {
      return null;
    }
  }

  Future<void> _persistCheckpoint() {
    return _persistCheckpointForItems(_pending.toList(growable: false));
  }

  Future<void> _persistCheckpointForItems(List<_QueuedPostItem> snapshot) {
    final encoded = snapshot.isEmpty
        ? null
        : jsonEncode([
            for (final item in snapshot)
              _serializeQueuedEntry(item.summary, item.detail),
          ]);
    return _enqueueCheckpointWrite(encoded);
  }

  Future<void> _clearCheckpoint() {
    return _enqueueCheckpointWrite(null);
  }

  Future<void> _enqueueCheckpointWrite(String? encodedPayload) {
    if (_disposed) return Future<void>.value();
    final next = _checkpointChain.then((_) async {
      if (_disposed) return;
      final prefs = await _resolvePrefs();
      if (_disposed || prefs == null) return;
      if (encodedPayload == null) {
        await prefs.remove(checkpointPrefsKey);
      } else {
        await prefs.setString(checkpointPrefsKey, encodedPayload);
      }
    });
    _checkpointChain = next.catchError((Object _) {});
    return next;
  }

  void _safeNotify() {
    if (_disposed) return;
    notifyListeners();
  }

  void _notifyProgressThrottled(double? progressValue) {
    if (_disposed) return;
    final now = DateTime.now();
    final last = _lastProgressNotifyAt;
    if (last == null ||
        progressValue == null ||
        progressValue >= 1.0 ||
        now.difference(last) >= _progressNotifyInterval) {
      _lastProgressNotifyAt = now;
      _safeNotify();
    }
  }

  void _notifyNow() {
    if (_disposed) return;
    _lastProgressNotifyAt = null;
    _safeNotify();
  }

  static PostSummary _snapshotSummary(_QueuedPostItem item) {
    final detail = item.detail ?? item.summary.preloadedDetail;
    if (detail == null || item.summary.preloadedDetail != null) {
      return item.summary;
    }
    return item.summary.copyWith(preloadedDetail: detail);
  }

  @override
  void dispose() {
    _disposed = true;
    final token = _activeCancelToken;
    if (token != null && !token.isCancelled) {
      token.cancel('Queue disposed');
    }
    _activeCancelToken = null;

    final jobId = _activeJobId;
    if (jobId != null) {
      _notifier.unregisterCancelHandler(jobId);
      _notifier.unregisterTimeoutHandler(jobId);
      unawaited(_notifier.cancelJob(jobId));
      _activeJobId = null;
    }

    while (_pending.isNotEmpty) {
      final item = _pending.removeFirst();
      if (!item.completer.isCompleted) {
        item.completer.complete(const _QueuedItemOutcome(cancelled: true));
      }
    }
    for (final item in _activeItemsById.values) {
      if (!item.completer.isCompleted) {
        item.completer.complete(const _QueuedItemOutcome(cancelled: true));
      }
    }
    _activeItemsById.clear();
    _activePostIds.clear();
    _currentPostId = null;
    _currentPostProgress = null;
    _isRunning = false;
    _isFinishing = false;
    _pumpFuture = null;
    super.dispose();
  }

  static Map<String, dynamic> _serializeQueuedEntry(
    PostSummary summary,
    PostDetail? detail,
  ) {
    final effectiveDetail = detail ?? summary.preloadedDetail;
    final effectiveFileUrl = effectiveDetail?.fileUrl ?? summary.fileUrl;
    final effectiveFileExt =
        (effectiveDetail != null && effectiveDetail.fileExt.isNotEmpty)
            ? effectiveDetail.fileExt
            : summary.fileExt;

    final summaryJson = <String, dynamic>{
      'id': summary.id,
      'file_ext': effectiveFileExt,
      'width': effectiveDetail?.width ?? summary.width,
      'height': effectiveDetail?.height ?? summary.height,
      'duration': effectiveDetail?.duration ?? summary.duration,
      'preview_url': effectiveDetail?.previewUrl ?? summary.previewUrl,
      'preview_webp': effectiveDetail?.previewWebp ?? summary.previewWebp,
      'sample_url': effectiveDetail?.sampleUrl ?? summary.sampleUrl,
      'file_url': effectiveFileUrl,
      'score': effectiveDetail?.scoreTotal ?? summary.score,
      'fav_count': effectiveDetail?.favCount ?? summary.favCount,
      'is_favorited': effectiveDetail?.isFavorited ?? summary.isFavorited,
      'rating': effectiveDetail?.rating ?? summary.rating,
    };

    if (effectiveDetail != null) {
      summaryJson['file_size'] = effectiveDetail.fileSize;
      summaryJson['md5'] = effectiveDetail.md5;
      summaryJson['created_at'] = effectiveDetail.createdAt?.toIso8601String();
      summaryJson['updated_at'] = effectiveDetail.updatedAt?.toIso8601String();
      summaryJson['uploader_id'] = effectiveDetail.uploaderId;
      summaryJson['uploader_name'] = effectiveDetail.uploaderName;
      summaryJson['pools'] = effectiveDetail.poolIds;
      summaryJson['relationships'] = {
        'parent_id': effectiveDetail.parentId,
        'children': effectiveDetail.childIds,
        'has_active_children': effectiveDetail.hasActiveChildren,
      };
      summaryJson['tags'] = {
        for (final entry in effectiveDetail.tagsByCategory.entries)
          entry.key.apiKey: entry.value,
      };
    }

    return <String, dynamic>{
      'id': summary.id,
      'fileUrl': effectiveFileUrl,
      'fileExt': effectiveFileExt,
      'summaryJson': summaryJson,
    };
  }

  static PostSummary? _deserializeQueuedEntry(dynamic raw) {
    if (raw is! Map) return null;
    final summaryRaw = raw['summaryJson'];
    if (summaryRaw is Map) {
      return PostSummary.fromJson(Map<String, dynamic>.from(summaryRaw));
    }
    final id = (raw['id'] as num?)?.toInt();
    if (id == null || id <= 0) return null;
    return PostSummary(
      id: id,
      fileExt: (raw['fileExt'] as String?) ?? '',
      width: 0,
      height: 0,
      duration: null,
      previewUrl: null,
      previewWebp: null,
      sampleUrl: null,
      fileUrl: raw['fileUrl'] as String?,
      score: 0,
      favCount: 0,
      isFavorited: false,
      rating: 'q',
    );
  }
}
