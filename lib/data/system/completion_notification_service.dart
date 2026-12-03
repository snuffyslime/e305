import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Category of a lightweight OS completion notification.
enum CompletionNotificationKind {
  /// Followed-tags background sync found new posts.
  followedTags('followed_tags'),

  /// A post / model / export download finished (successfully or not).
  download('download');

  const CompletionNotificationKind(this.wireName);

  /// Value sent as `kind` over the platform channel.
  final String wireName;
}

/// A single OS-level completion notification payload.
@immutable
class CompletionNotification {
  const CompletionNotification({
    required this.id,
    required this.kind,
    required this.title,
    this.body = '',
  });

  /// Stable identifier; re-posting the same [id] replaces the previous
  /// notification instead of stacking duplicates (non-spammy by design).
  final String id;
  final CompletionNotificationKind kind;
  final String title;
  final String body;

  Map<String, Object?> toArguments() => <String, Object?>{
    'id': id,
    'kind': kind.wireName,
    'title': title,
    'body': body,
  };

  @override
  bool operator ==(Object other) =>
      other is CompletionNotification &&
      other.id == id &&
      other.kind == kind &&
      other.title == title &&
      other.body == body;

  @override
  int get hashCode => Object.hash(id, kind, title, body);

  @override
  String toString() =>
      'CompletionNotification(id: $id, kind: ${kind.wireName}, '
      'title: $title, body: $body)';
}

/// Posts lightweight OS completion notifications on platforms without the
/// Android `DownloadForegroundService` / WorkManager notification helpers:
///
/// - iOS & macOS: `UNUserNotificationCenter`
/// - Linux: `org.freedesktop.Notifications` over D-Bus
/// - Windows: system tray balloon (shown as a toast on Windows 10/11)
///
/// Bridged through `MethodChannel('org.snuffyslime.e305/notifications')`
/// (`show({id, kind, title, body}) -> bool`). Automatically disabled under
/// `flutter test` (`FLUTTER_TEST`), on the web, and on Android (which already
/// posts native grouped notifications), and never throws.
class CompletionNotificationService {
  CompletionNotificationService({
    MethodChannel? channel,
    this._platformOverride,
    this._enabledOverride,
  }) : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'org.snuffyslime.e305/notifications';

  /// Shared default instance (replaceable in tests).
  static CompletionNotificationService instance =
      CompletionNotificationService();

  /// Restores [instance] to the default MethodChannel-backed service.
  @visibleForTesting
  static void resetInstance() {
    instance = CompletionNotificationService();
  }

  final MethodChannel _channel;
  final TargetPlatform? _platformOverride;
  final bool? _enabledOverride;

  /// Whether [platform] delivers notifications through this service rather
  /// than Android's native notification helpers.
  static bool isSupportedPlatform(
    TargetPlatform platform, {
    bool isWeb = kIsWeb,
  }) {
    if (isWeb) return false;
    return switch (platform) {
      TargetPlatform.iOS ||
      TargetPlatform.macOS ||
      TargetPlatform.linux ||
      TargetPlatform.windows => true,
      TargetPlatform.android || TargetPlatform.fuchsia => false,
    };
  }

  static bool get _isRunningInFlutterTest {
    if (kIsWeb) return false;
    try {
      return Platform.environment.containsKey('FLUTTER_TEST');
    } catch (_) {
      return false;
    }
  }

  /// Whether notifications are dispatched at all in the current process.
  bool get isEnabled {
    final override = _enabledOverride;
    if (override != null) {
      return override &&
          isSupportedPlatform(_platformOverride ?? defaultTargetPlatform);
    }
    if (_isRunningInFlutterTest) return false;
    return isSupportedPlatform(_platformOverride ?? defaultTargetPlatform);
  }

  /// Posts [notification]. Returns `true` when the host reported it shown.
  Future<bool> show(CompletionNotification notification) async {
    if (!isEnabled) return false;
    if (notification.title.trim().isEmpty) return false;
    try {
      final shown = await _channel.invokeMethod<bool>(
        'show',
        notification.toArguments(),
      );
      return shown ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Posts a grouped, non-spammy "new posts from followed tags" summary
  /// (one notification per sync, mirroring Android's
  /// `FollowedTagsNotificationHelper.showNewPostsSummary`). No-op when
  /// [newPostCount] is `0`.
  Future<bool> notifyFollowedTagsSynced({
    required int newPostCount,
    Map<String, int> artistPostCounts = const {},
  }) {
    final notification = buildFollowedTagsNotification(
      newPostCount: newPostCount,
      artistPostCounts: artistPostCounts,
    );
    if (notification == null) return Future<bool>.value(false);
    return show(notification);
  }

  /// Posts a download completion/failure notification.
  Future<bool> notifyDownloadFinished({
    required String jobId,
    required String title,
    String subtitle = '',
    required bool success,
  }) {
    return show(
      buildDownloadNotification(
        jobId: jobId,
        title: title,
        subtitle: subtitle,
        success: success,
      ),
    );
  }

  /// Builds the followed-tags summary notification, or `null` when there is
  /// nothing new to report.
  static CompletionNotification? buildFollowedTagsNotification({
    required int newPostCount,
    Map<String, int> artistPostCounts = const {},
    int maxArtists = 4,
  }) {
    if (newPostCount <= 0) return null;
    final title = newPostCount == 1
        ? '1 new post from followed tags'
        : '$newPostCount new posts from followed tags';
    final sorted =
        artistPostCounts.entries.where((e) => e.key.trim().isNotEmpty).toList()
          ..sort((a, b) {
            final byCount = b.value.compareTo(a.value);
            return byCount != 0 ? byCount : a.key.compareTo(b.key);
          });
    final String body;
    if (sorted.isEmpty) {
      body = 'Open e305 to view your followed tags feed';
    } else {
      final preview = sorted
          .take(maxArtists)
          .map((e) => '${e.key} (${e.value})')
          .join(', ');
      body = sorted.length > maxArtists
          ? '$preview +${sorted.length - maxArtists} more'
          : preview;
    }
    return CompletionNotification(
      id: 'e305.followed_tags.summary',
      kind: CompletionNotificationKind.followedTags,
      title: title,
      body: body,
    );
  }

  /// Builds a download completion notification keyed by [jobId].
  static CompletionNotification buildDownloadNotification({
    required String jobId,
    required String title,
    String subtitle = '',
    required bool success,
  }) {
    final trimmedTitle = title.trim();
    return CompletionNotification(
      id: 'e305.download.$jobId',
      kind: CompletionNotificationKind.download,
      title: trimmedTitle.isNotEmpty
          ? trimmedTitle
          : (success ? 'Download complete' : 'Download failed'),
      body: subtitle.trim(),
    );
  }
}
