import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Result of attempting to share text or a file through [NativeShareService].
enum ShareOutcome {
  /// The OS native share sheet handled the request.
  sharedNatively,

  /// No native share handler was available, so the content was copied to the
  /// system clipboard instead.
  copiedToClipboard,
}

/// Bridges Flutter share actions to the platform share sheet via
/// `MethodChannel('org.snuffyslime.e305/share')`, with a clean fallback to
/// [Clipboard.setData] on desktop targets and widget tests where the native
/// plugin channel is not registered.
class NativeShareService {
  NativeShareService({
    MethodChannel? channel,
    Future<void> Function(String text)? clipboardWriter,
  }) : _channel = channel ?? const MethodChannel(channelName),
       _clipboardWriter = clipboardWriter ?? _defaultClipboardWriter;

  /// Platform method channel name for native OS share intents.
  static const String channelName = 'org.snuffyslime.e305/share';

  /// Shared default instance for convenient access across UI screens.
  static final NativeShareService instance = NativeShareService();

  final MethodChannel _channel;
  final Future<void> Function(String text) _clipboardWriter;

  /// Opens the native share sheet for [text] (with optional [subject]).
  ///
  /// Falls back to copying [text] to the clipboard when the platform channel
  /// is unavailable ([MissingPluginException]) or reports unsupported
  /// (`false`). Desktop hosts without a share sheet (Windows, Linux, macOS
  /// without sharing services) copy natively and return `"copied"`, which is
  /// reported as [ShareOutcome.copiedToClipboard].
  Future<ShareOutcome> shareText(String text, {String? subject}) async {
    final trimmedSubject = subject?.trim();
    try {
      final raw = await _channel.invokeMethod<Object?>('shareText', {
        'text': text,
        if (trimmedSubject != null && trimmedSubject.isNotEmpty)
          'subject': trimmedSubject,
      });
      final outcome = parseNativeShareResult(raw);
      if (outcome != null) return outcome;
    } on MissingPluginException {
      // Expected on desktop targets without a share handler and in widget tests.
    } on UnimplementedError {
      // Fall back to clipboard below.
    }

    await _clipboardWriter(text);
    return ShareOutcome.copiedToClipboard;
  }

  /// Opens the native share sheet for the local file at [filePath].
  ///
  /// When the platform channel is unavailable, falls back to copying
  /// [fallbackCopyText] (or [text], or [filePath]) to the clipboard.
  Future<ShareOutcome> shareFile({
    required String filePath,
    String? mimeType,
    String? subject,
    String? text,
    String? fallbackCopyText,
  }) async {
    final trimmedMime = mimeType?.trim();
    final trimmedSubject = subject?.trim();
    final trimmedText = text?.trim();
    try {
      final raw = await _channel.invokeMethod<Object?>('shareFile', {
        'filePath': filePath,
        if (trimmedMime != null && trimmedMime.isNotEmpty)
          'mimeType': trimmedMime,
        if (trimmedSubject != null && trimmedSubject.isNotEmpty)
          'subject': trimmedSubject,
        if (trimmedText != null && trimmedText.isNotEmpty) 'text': trimmedText,
      });
      final outcome = parseNativeShareResult(raw);
      if (outcome != null) return outcome;
    } on MissingPluginException {
      // Expected on desktop targets without a share handler and in widget tests.
    } on UnimplementedError {
      // Fall back to clipboard below.
    }

    final copyValue = (fallbackCopyText != null && fallbackCopyText.isNotEmpty)
        ? fallbackCopyText
        : (trimmedText != null && trimmedText.isNotEmpty)
        ? trimmedText
        : filePath;
    await _clipboardWriter(copyValue);
    return ShareOutcome.copiedToClipboard;
  }

  /// Native result signalling that the platform copied the content to the OS
  /// clipboard itself (Windows `CF_UNICODETEXT`/`CF_HDROP`, Linux GTK
  /// clipboard `text/uri-list`, macOS `NSPasteboard`) instead of opening a
  /// share sheet.
  static const String nativeCopiedSignal = 'copied';

  /// Maps a raw `org.snuffyslime.e305/share` result to a [ShareOutcome].
  ///
  /// - `true` / `null` (legacy hosts that return nothing): a native share UI
  ///   was presented -> [ShareOutcome.sharedNatively].
  /// - `"copied"` (or `{"copied": true}` / `{"outcome": "copied"}`): the host
  ///   already wrote richer clipboard data itself ->
  ///   [ShareOutcome.copiedToClipboard] without overwriting it from Dart.
  /// - `false` or anything unrecognized: returns `null` so the caller falls
  ///   back to a Dart-side clipboard copy.
  @visibleForTesting
  static ShareOutcome? parseNativeShareResult(Object? raw) {
    if (raw == null || raw == true) return ShareOutcome.sharedNatively;
    if (raw is String) {
      return switch (raw.trim().toLowerCase()) {
        nativeCopiedSignal || 'clipboard' => ShareOutcome.copiedToClipboard,
        'shared' || 'sharednatively' => ShareOutcome.sharedNatively,
        _ => null,
      };
    }
    if (raw is Map) {
      if (raw['copied'] == true) return ShareOutcome.copiedToClipboard;
      final outcome = raw['outcome'];
      if (outcome is String) return parseNativeShareResult(outcome);
      if (raw['shared'] == true) return ShareOutcome.sharedNatively;
    }
    return null;
  }

  /// Builds a concise user-facing confirmation message for a [ShareOutcome].
  static String confirmationMessage(
    ShareOutcome outcome, {
    String sharedLabel = 'Share sheet opened',
    String copiedLabel = 'Copied to clipboard',
  }) {
    return switch (outcome) {
      ShareOutcome.sharedNatively => sharedLabel,
      ShareOutcome.copiedToClipboard => copiedLabel,
    };
  }

  static Future<void> _defaultClipboardWriter(String text) {
    return Clipboard.setData(ClipboardData(text: text));
  }
}
