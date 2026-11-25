import 'dart:async';
import 'dart:collection';

import 'package:dio/dio.dart';

/// Scheduling priority for API requests flowing through [ApiRateLimiter].
enum ApiRequestPriority {
  /// Foreground user-initiated actions (votes, favorites, search, post detail).
  high,

  /// Standard API calls.
  normal,

  /// Background prefetch / lookahead work that should yield to foreground traffic.
  low,
}

/// Schedules API calls to respect e621's 2 req/sec dispatch limit while
/// allowing bounded HTTP concurrency so slow responses don't head-of-line block
/// subsequent requests.
class ApiRateLimiter {
  ApiRateLimiter({
    this.minInterval = const Duration(milliseconds: 600),
    this.lowPriorityMinInterval = const Duration(milliseconds: 900),
    this.maxConcurrent = 3,
    DateTime Function()? now,
    this._delay,
  }) : _customNow = now,
       _stopwatch = now == null ? (Stopwatch()..start()) : null;

  static const Duration maxBackoff = Duration(seconds: 60);

  final Duration minInterval;
  final Duration lowPriorityMinInterval;
  final int maxConcurrent;
  final DateTime Function()? _customNow;
  final Future<void> Function(Duration)? _delay;
  final Stopwatch? _stopwatch;

  final Queue<_QueuedEntry> _highQueue = Queue<_QueuedEntry>();
  final Queue<_QueuedEntry> _normalQueue = Queue<_QueuedEntry>();
  final Queue<_QueuedEntry> _lowQueue = Queue<_QueuedEntry>();

  bool _pumping = false;
  int _inFlight = 0;
  Completer<void>? _slotCompleter;
  void Function()? _wakeLowPriorityWait;

  bool _hasDispatched = false;
  Duration _lastDispatchElapsed = Duration.zero;
  DateTime? _lastDispatchWallTime;
  Duration _backoffUntilElapsed = Duration.zero;
  DateTime? _backoffUntilWallTime;

  /// Applies a shared monotonic cooldown gate across all queued requests,
  /// clamped to `[Duration.zero, maxBackoff]`.
  void applyBackoff(Duration duration) {
    if (duration <= Duration.zero) return;
    final clamped = duration > maxBackoff ? maxBackoff : duration;
    final sw = _stopwatch;
    if (sw != null) {
      final candidate = sw.elapsed + clamped;
      if (candidate > _backoffUntilElapsed) {
        _backoffUntilElapsed = candidate;
      }
    } else {
      final candidate = _customNow!().add(clamped);
      final current = _backoffUntilWallTime;
      if (current == null || candidate.isAfter(current)) {
        _backoffUntilWallTime = candidate;
      }
    }
  }

  Duration _remainingBackoff() {
    final sw = _stopwatch;
    if (sw != null) {
      final diff = _backoffUntilElapsed - sw.elapsed;
      return diff.isNegative ? Duration.zero : diff;
    }
    final until = _backoffUntilWallTime;
    if (until == null) return Duration.zero;
    final diff = until.difference(_customNow!());
    return diff.isNegative ? Duration.zero : diff;
  }

  Duration _effectiveIntervalFor(ApiRequestPriority priority) {
    if (minInterval <= Duration.zero) return Duration.zero;
    if (priority == ApiRequestPriority.low &&
        lowPriorityMinInterval > minInterval) {
      return lowPriorityMinInterval;
    }
    return minInterval;
  }

  bool get _hasPending =>
      _highQueue.isNotEmpty || _normalQueue.isNotEmpty || _lowQueue.isNotEmpty;

  /// Schedules [action] to run according to [priority] once the minimum dispatch
  /// spacing has elapsed and a concurrency slot is available.
  ///
  /// Requests whose [cancelToken] is already cancelled (or becomes cancelled
  /// while queued) fail immediately in O(1) without advancing the rate-limit
  /// clock.
  Future<T> schedule<T>(
    Future<T> Function() action, {
    CancelToken? cancelToken,
    ApiRequestPriority priority = ApiRequestPriority.normal,
  }) {
    if (cancelToken?.isCancelled == true) {
      return Future<T>.error(_cancelledError(cancelToken!));
    }

    final completer = Completer<T>();
    final entry = _QueuedEntry<T>(
      action: action,
      completer: completer,
      cancelToken: cancelToken,
      priority: priority,
    );

    if (cancelToken != null) {
      unawaited(
        cancelToken.whenCancel.then((error) {
          entry.failCancelled(error);
        }),
      );
    }

    _queueFor(priority).addLast(entry);
    if (!_pumping) {
      unawaited(_pump());
    } else if (priority != ApiRequestPriority.low) {
      _wakeLowPriorityWait?.call();
    }
    return completer.future;
  }

  Queue<_QueuedEntry> _queueFor(ApiRequestPriority priority) {
    return switch (priority) {
      ApiRequestPriority.high => _highQueue,
      ApiRequestPriority.normal => _normalQueue,
      ApiRequestPriority.low => _lowQueue,
    };
  }

  _QueuedEntry? _dequeueNext() {
    while (_highQueue.isNotEmpty) {
      final entry = _highQueue.removeFirst();
      if (!entry.isSkippedOrCancelled) return entry;
      entry.failCancelled();
    }
    while (_normalQueue.isNotEmpty) {
      final entry = _normalQueue.removeFirst();
      if (!entry.isSkippedOrCancelled) return entry;
      entry.failCancelled();
    }
    while (_lowQueue.isNotEmpty) {
      final entry = _lowQueue.removeFirst();
      if (!entry.isSkippedOrCancelled) return entry;
      entry.failCancelled();
    }
    return null;
  }

  bool _hasHigherPriorityThan(ApiRequestPriority priority) {
    if (priority == ApiRequestPriority.high) return false;
    if (_highQueue.any((e) => !e.isSkippedOrCancelled)) return true;
    if (priority == ApiRequestPriority.low &&
        _normalQueue.any((e) => !e.isSkippedOrCancelled)) {
      return true;
    }
    return false;
  }

  Duration _elapsedSinceLastDispatch() {
    final sw = _stopwatch;
    if (sw != null) {
      return sw.elapsed - _lastDispatchElapsed;
    }
    final last = _lastDispatchWallTime!;
    final diff = _customNow!().difference(last);
    return diff.isNegative ? Duration.zero : diff;
  }

  void _markDispatched() {
    _hasDispatched = true;
    final sw = _stopwatch;
    if (sw != null) {
      _lastDispatchElapsed = sw.elapsed;
    } else {
      _lastDispatchWallTime = _customNow!();
    }
  }

  Future<void> _pump() async {
    if (_pumping) return;
    _pumping = true;
    try {
      final limit = maxConcurrent < 1 ? 1 : maxConcurrent;
      while (_hasPending) {
        if (_inFlight >= limit) {
          _slotCompleter ??= Completer<void>();
          await _slotCompleter!.future;
          continue;
        }

        final next = _dequeueNext();
        if (next == null) break;

        while (!next.isSkippedOrCancelled) {
          final backoffRemaining = _remainingBackoff();
          var intervalRemaining = Duration.zero;
          final effectiveInterval = _effectiveIntervalFor(next.priority);
          if (effectiveInterval > Duration.zero && _hasDispatched) {
            final elapsed = _elapsedSinceLastDispatch();
            if (elapsed < effectiveInterval) {
              intervalRemaining = effectiveInterval - elapsed;
            }
          }
          final wait = backoffRemaining > intervalRemaining
              ? backoffRemaining
              : intervalRemaining;
          if (wait <= Duration.zero) break;
          if (next.priority == ApiRequestPriority.low &&
              effectiveInterval > minInterval &&
              intervalRemaining > backoffRemaining) {
            await _waitForLowPriorityInterval(wait);
          } else {
            await (_delay?.call(wait) ?? Future<void>.delayed(wait));
          }
          if (!next.isSkippedOrCancelled &&
              _hasHigherPriorityThan(next.priority)) {
            break;
          }
        }

        if (next.isSkippedOrCancelled) {
          next.failCancelled();
          continue;
        }

        // If a higher-priority request arrived while sleeping, let it go first.
        if (_hasHigherPriorityThan(next.priority)) {
          _queueFor(next.priority).addFirst(next);
          continue;
        }

        _markDispatched();
        _inFlight++;
        unawaited(_runEntry(next));
      }
    } finally {
      _pumping = false;
      if (_hasPending && _inFlight < (maxConcurrent < 1 ? 1 : maxConcurrent)) {
        unawaited(_pump());
      }
    }
  }

  Future<void> _waitForLowPriorityInterval(Duration duration) async {
    final waiting = Completer<void>();
    Timer? timer;

    void wake() {
      if (waiting.isCompleted) return;
      timer?.cancel();
      waiting.complete();
    }

    _wakeLowPriorityWait = wake;
    try {
      final delay = _delay;
      if (delay == null) {
        timer = Timer(duration, wake);
      } else {
        // Custom delays can finish after a foreground request wakes the pump.
        unawaited(
          delay(duration).then<void>(
            (_) => wake(),
            onError: (Object error, StackTrace stackTrace) {
              if (!waiting.isCompleted) {
                waiting.completeError(error, stackTrace);
              }
            },
          ),
        );
      }
      await waiting.future;
    } finally {
      _wakeLowPriorityWait = null;
    }
  }

  Future<void> _runEntry(_QueuedEntry entry) async {
    try {
      await entry.run();
    } finally {
      _inFlight--;
      final slot = _slotCompleter;
      if (slot != null && !slot.isCompleted) {
        _slotCompleter = null;
        slot.complete();
      }
      if (!_pumping && _hasPending) {
        unawaited(_pump());
      }
    }
  }

  static DioException _cancelledError(CancelToken token) {
    return token.cancelError ??
        DioException.requestCancelled(
          requestOptions: RequestOptions(path: ''),
          reason: 'Cancelled before dispatch',
        );
  }
}

class _QueuedEntry<T> {
  _QueuedEntry({
    required this.action,
    required this.completer,
    required this.cancelToken,
    required this.priority,
  });

  final Future<T> Function() action;
  final Completer<T> completer;
  final CancelToken? cancelToken;
  final ApiRequestPriority priority;
  bool _started = false;

  bool get isSkippedOrCancelled =>
      completer.isCompleted || (cancelToken?.isCancelled ?? false);

  void failCancelled([DioException? error]) {
    if (_started || completer.isCompleted) return;
    final token = cancelToken;
    completer.completeError(
      error ??
          (token != null
              ? ApiRateLimiter._cancelledError(token)
              : DioException.requestCancelled(
                  requestOptions: RequestOptions(path: ''),
                  reason: 'Cancelled',
                )),
    );
  }

  Future<void> run() async {
    if (isSkippedOrCancelled) {
      failCancelled();
      return;
    }
    _started = true;
    try {
      final result = await action();
      if (!completer.isCompleted) {
        completer.complete(result);
      }
    } catch (error, stackTrace) {
      if (!completer.isCompleted) {
        completer.completeError(error, stackTrace);
      }
    }
  }
}
