import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../system/completion_notification_service.dart';

/// Bridge to Android's `DownloadForegroundService` notification channel
/// (`org.snuffyslime.e305/background_downloads`).
///
/// On iOS, macOS, Linux, and Windows, [finishJob] posts a lightweight OS
/// completion notification through [CompletionNotificationService]
/// (`UNUserNotificationCenter`, freedesktop D-Bus, Windows tray balloon)
/// instead. Safe no-op in unit/widget tests (`FLUTTER_TEST`) and without
/// native plugin bindings — never throws `MissingPluginException`.
abstract class BackgroundDownloadNotifier {
  static const String channelName = 'org.snuffyslime.e305/background_downloads';

  static BackgroundDownloadNotifier instance =
      MethodChannelBackgroundDownloadNotifier();

  static void resetInstance() {
    instance = MethodChannelBackgroundDownloadNotifier();
  }

  /// Requests Android 13+ notification permission (`POST_NOTIFICATIONS`).
  /// Returns `true` on platforms where permission is already granted or not
  /// required, and never throws.
  Future<bool> requestNotificationPermission();

  /// Starts (or updates) an active foreground download notification job.
  Future<void> startJob({
    required String jobId,
    required String kind,
    required String title,
    String subtitle = '',
    int? progress,
    bool indeterminate = true,
  });

  /// Updates an active download job's progress notification.
  ///
  /// Updates are throttled (~350 ms per `jobId`) unless [force] is `true`.
  Future<void> updateJob({
    required String jobId,
    required String kind,
    required String title,
    String subtitle = '',
    int? progress,
    bool indeterminate = false,
    bool force = false,
  });

  /// Completes an active job and optionally posts a completion/error summary
  /// notification.
  Future<void> finishJob({
    required String jobId,
    required String kind,
    required String title,
    String subtitle = '',
    required bool success,
    bool showResult = true,
  });

  /// Dismisses an active job's progress notification without posting a result
  /// summary notification.
  Future<void> cancelJob(String jobId);

  /// Registers a callback invoked when the user taps "Cancel" on the Android
  /// notification for [jobId].
  void registerCancelHandler(String jobId, VoidCallback onCancel);

  /// Removes a previously registered cancel callback for [jobId].
  void unregisterCancelHandler(String jobId);

  /// Registers a callback invoked when Android 15 stops the foreground service
  /// due to a dataSync timeout (`onServiceTimeout`) for [jobId].
  void registerTimeoutHandler(String jobId, VoidCallback onTimeout);

  /// Removes a previously registered timeout callback for [jobId].
  void unregisterTimeoutHandler(String jobId);
}

/// Default MethodChannel-backed implementation of [BackgroundDownloadNotifier].
class MethodChannelBackgroundDownloadNotifier
    implements BackgroundDownloadNotifier {
  MethodChannelBackgroundDownloadNotifier({
    MethodChannel? channel,
    this.updateThrottle = const Duration(milliseconds: 350),
    DateTime Function()? clock,
    this.isAndroidOverride,
    this._completionNotifications,
  }) : _channel =
           channel ??
           const MethodChannel(BackgroundDownloadNotifier.channelName),
       _clock = clock ?? DateTime.now;

  final MethodChannel _channel;
  final CompletionNotificationService? _completionNotifications;

  CompletionNotificationService get _effectiveCompletionNotifications =>
      _completionNotifications ?? CompletionNotificationService.instance;
  final Duration updateThrottle;
  final DateTime Function() _clock;
  final bool? isAndroidOverride;

  final Map<String, VoidCallback> _cancelHandlers = <String, VoidCallback>{};
  final Map<String, VoidCallback> _timeoutHandlers = <String, VoidCallback>{};
  final Map<String, DateTime> _lastUpdateAt = <String, DateTime>{};
  bool _handlerAttached = false;

  bool get _isAndroid {
    if (isAndroidOverride != null) return isAndroidOverride!;
    if (kIsWeb) return false;
    try {
      return Platform.isAndroid;
    } catch (_) {
      return false;
    }
  }

  void _ensureMethodCallHandler() {
    if (_handlerAttached || !_isAndroid) return;
    try {
      _channel.setMethodCallHandler(_handleNativeCall);
      _handlerAttached = true;
    } catch (_) {
      // ServicesBinding may not be initialized in pure Dart unit tests.
    }
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    final args = call.arguments;
    if (call.method == 'onCancelRequested') {
      final jobId = args is Map
          ? args['jobId'] as String?
          : (args is String ? args : null);
      if (jobId != null) {
        triggerCancelHandler(jobId);
      }
    } else if (call.method == 'onServiceTimeout') {
      if (args is Map && args['jobIds'] is List) {
        for (final raw in args['jobIds'] as List) {
          if (raw is String && raw.isNotEmpty) {
            triggerTimeoutHandler(raw);
          }
        }
      } else {
        final jobId = args is Map
            ? args['jobId'] as String?
            : (args is String ? args : null);
        if (jobId != null && jobId.isNotEmpty) {
          triggerTimeoutHandler(jobId);
        } else {
          final allJobIds = <String>{
            ..._timeoutHandlers.keys,
            ..._cancelHandlers.keys,
          };
          for (final id in allJobIds) {
            triggerTimeoutHandler(id);
          }
        }
      }
    }
    return null;
  }

  /// Invokes the registered cancel callback for [jobId], if present.
  @visibleForTesting
  void triggerCancelHandler(String jobId) {
    final handler = _cancelHandlers[jobId];
    if (handler != null) {
      handler();
    }
  }

  /// Invokes the registered timeout callback for [jobId], falling back to the
  /// cancel callback if no dedicated timeout handler was registered.
  @visibleForTesting
  void triggerTimeoutHandler(String jobId) {
    final handler = _timeoutHandlers[jobId] ?? _cancelHandlers[jobId];
    if (handler != null) {
      handler();
    }
  }

  @override
  void registerCancelHandler(String jobId, VoidCallback onCancel) {
    _cancelHandlers[jobId] = onCancel;
    _ensureMethodCallHandler();
  }

  @override
  void unregisterCancelHandler(String jobId) {
    _cancelHandlers.remove(jobId);
  }

  @override
  void registerTimeoutHandler(String jobId, VoidCallback onTimeout) {
    _timeoutHandlers[jobId] = onTimeout;
    _ensureMethodCallHandler();
  }

  @override
  void unregisterTimeoutHandler(String jobId) {
    _timeoutHandlers.remove(jobId);
  }

  @override
  Future<bool> requestNotificationPermission() async {
    if (!_isAndroid) return true;
    _ensureMethodCallHandler();
    try {
      final granted = await _channel.invokeMethod<bool>(
        'requestNotificationPermission',
      );
      return granted ?? true;
    } on MissingPluginException {
      return true;
    } on PlatformException {
      return false;
    } catch (_) {
      return true;
    }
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
    if (!_isAndroid) return;
    _ensureMethodCallHandler();
    _lastUpdateAt[jobId] = _clock();
    await _invokeSafe('startJob', <String, dynamic>{
      'jobId': jobId,
      'kind': kind,
      'title': title,
      'subtitle': subtitle,
      'progress': (progress ?? 0).clamp(0, 100),
      'indeterminate': indeterminate || progress == null,
    });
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
    if (!_isAndroid) return;
    _ensureMethodCallHandler();
    final now = _clock();
    if (!force) {
      final last = _lastUpdateAt[jobId];
      if (last != null && now.difference(last) < updateThrottle) {
        return;
      }
    }
    _lastUpdateAt[jobId] = now;
    await _invokeSafe('updateJob', <String, dynamic>{
      'jobId': jobId,
      'kind': kind,
      'title': title,
      'subtitle': subtitle,
      'progress': (progress ?? 0).clamp(0, 100),
      'indeterminate': indeterminate || progress == null,
    });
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
    _lastUpdateAt.remove(jobId);
    if (!_isAndroid) {
      if (showResult) {
        try {
          await _effectiveCompletionNotifications.notifyDownloadFinished(
            jobId: jobId,
            title: title,
            subtitle: subtitle,
            success: success,
          );
        } catch (_) {
          // Non-fatal: completion notifications are best-effort.
        }
      }
      return;
    }
    _ensureMethodCallHandler();
    await _invokeSafe('finishJob', <String, dynamic>{
      'jobId': jobId,
      'kind': kind,
      'title': title,
      'subtitle': subtitle,
      'success': success,
      'showResult': showResult,
    });
  }

  @override
  Future<void> cancelJob(String jobId) async {
    _lastUpdateAt.remove(jobId);
    if (!_isAndroid) return;
    _ensureMethodCallHandler();
    await _invokeSafe('cancelJob', <String, dynamic>{'jobId': jobId});
  }

  Future<void> _invokeSafe(String method, Map<String, dynamic> args) async {
    try {
      await _channel.invokeMethod<void>(method, args);
    } on MissingPluginException {
      // Safe no-op in tests and unsupported environments.
    } on PlatformException {
      // Non-fatal: download continues even if notification fails.
    } catch (_) {
      // Safe no-op if Flutter binding is not initialized (e.g. pure Dart tests).
    }
  }
}

/// Pure no-op implementation useful in tests that want silent isolation.
class NoopBackgroundDownloadNotifier implements BackgroundDownloadNotifier {
  final Map<String, VoidCallback> _cancelHandlers = <String, VoidCallback>{};
  final Map<String, VoidCallback> _timeoutHandlers = <String, VoidCallback>{};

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
  }) async {}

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
  }) async {}

  @override
  Future<void> cancelJob(String jobId) async {}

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

  void simulateCancel(String jobId) {
    _cancelHandlers[jobId]?.call();
  }

  void simulateTimeout(String jobId) {
    (_timeoutHandlers[jobId] ?? _cancelHandlers[jobId])?.call();
  }
}
