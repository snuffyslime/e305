import 'dart:io';

import 'package:flutter/foundation.dart';

import '../navigation/e621_url_router.dart';

/// Something handed to e305 from outside the app: desktop command-line
/// arguments (`e305 ~/Pictures/art.png`, `e305 https://e621.net/posts/1`),
/// "Open with…" file handoffs, iOS/macOS `application(_:open:)` URLs, or the
/// Android `ACTION_SEND` share sheet.
@immutable
sealed class IncomingShareTarget {
  const IncomingShareTarget();
}

/// A local image file to run through Reverse Image Search.
final class IncomingSharedImageFile extends IncomingShareTarget {
  const IncomingSharedImageFile(this.path);

  final String path;

  @override
  bool operator ==(Object other) =>
      other is IncomingSharedImageFile && other.path == path;

  @override
  int get hashCode => path.hashCode;

  @override
  String toString() => 'IncomingSharedImageFile($path)';
}

/// A remote (non-e621) image URL to run through Reverse Image Search.
final class IncomingSharedImageUrl extends IncomingShareTarget {
  const IncomingSharedImageUrl(this.url);

  final String url;

  @override
  bool operator ==(Object other) =>
      other is IncomingSharedImageUrl && other.url == url;

  @override
  int get hashCode => url.hashCode;

  @override
  String toString() => 'IncomingSharedImageUrl($url)';
}

/// An `e621.net` / `e926.net` link routed natively through [E621UrlRouter].
final class IncomingSharedE621Link extends IncomingShareTarget {
  const IncomingSharedE621Link(this.url, this.target);

  final String url;
  final E621UrlTarget target;

  @override
  bool operator ==(Object other) =>
      other is IncomingSharedE621Link && other.url == url;

  @override
  int get hashCode => url.hashCode;

  @override
  String toString() => 'IncomingSharedE621Link($url)';
}

/// Pure parser for incoming share arguments and URLs.
abstract final class IncomingShareParser {
  /// Image extensions accepted by e621 Reverse Image Search (IQDB).
  static const Set<String> imageExtensions = {
    'png',
    'jpg',
    'jpeg',
    'gif',
    'webp',
  };

  static final RegExp _httpScheme = RegExp(r'^https?://', caseSensitive: false);
  static final RegExp _appScheme = RegExp(r'^e305://', caseSensitive: false);
  static final RegExp _fileScheme = RegExp(r'^file://', caseSensitive: false);

  /// Returns the first recognizable target in desktop command-line [args].
  ///
  /// Flags (anything starting with `-`) are ignored. Local paths must exist
  /// (checked through [fileExists], defaulting to `File(path).existsSync()`)
  /// and carry an image extension; URLs must be e621/e926 links (`https://`,
  /// bare `e621.net/...`, or `e305://e621.net/...`) or direct image URLs.
  static IncomingShareTarget? parseArguments(
    List<String> args, {
    bool Function(String path)? fileExists,
  }) {
    for (final raw in args) {
      final arg = raw.trim();
      if (arg.isEmpty || arg.startsWith('-')) continue;
      final target = parseValue(arg, fileExists: fileExists);
      if (target != null) return target;
    }
    return null;
  }

  /// Parses a single incoming value (URL, `file://` URI, or local path).
  static IncomingShareTarget? parseValue(
    String raw, {
    bool Function(String path)? fileExists,
  }) {
    final value = raw.trim();
    if (value.isEmpty) return null;

    if (_fileScheme.hasMatch(value)) {
      final uri = Uri.tryParse(value);
      if (uri == null) return null;
      try {
        return _parseLocalPath(uri.toFilePath(), fileExists: fileExists);
      } on UnsupportedError {
        return null;
      }
    }

    final url = parseUrl(value);
    if (url != null) return url;

    if (_httpScheme.hasMatch(value) || _appScheme.hasMatch(value)) {
      return null;
    }
    return _parseLocalPath(value, fileExists: fileExists);
  }

  /// Parses an incoming URL: `e305://host/path` (converted to `https://`),
  /// `http(s)://` e621/e926 links, bare `e621.net/...` links, or direct
  /// image URLs on other hosts.
  static IncomingShareTarget? parseUrl(String raw) {
    var value = raw.trim();
    if (value.isEmpty) return null;
    if (_appScheme.hasMatch(value)) {
      value = 'https://${value.substring('e305://'.length)}';
    }
    final e621 = E621UrlRouter.parse(value);
    if (e621 != null) {
      final normalized = _httpScheme.hasMatch(value) ? value : 'https://$value';
      return IncomingSharedE621Link(normalized, e621);
    }
    if (!_httpScheme.hasMatch(value)) return null;
    final uri = Uri.tryParse(value);
    if (uri == null || !uri.hasAuthority) return null;
    final lastSegment = uri.pathSegments.isEmpty ? '' : uri.pathSegments.last;
    if (imageExtensions.contains(_extensionOf(lastSegment))) {
      return IncomingSharedImageUrl(value);
    }
    return null;
  }

  static IncomingShareTarget? _parseLocalPath(
    String path, {
    bool Function(String path)? fileExists,
  }) {
    if (!imageExtensions.contains(_extensionOf(path))) return null;
    final exists = fileExists ?? _defaultFileExists;
    if (!exists(path)) return null;
    return IncomingSharedImageFile(path);
  }

  static String _extensionOf(String name) {
    final slash = name.lastIndexOf(RegExp(r'[/\\]'));
    final base = slash >= 0 ? name.substring(slash + 1) : name;
    final dot = base.lastIndexOf('.');
    if (dot <= 0 || dot == base.length - 1) return '';
    return base.substring(dot + 1).toLowerCase();
  }

  static bool _defaultFileExists(String path) {
    try {
      return File(path).existsSync();
    } catch (_) {
      return false;
    }
  }
}

/// Holds incoming share targets until the UI is ready to handle them, then
/// delivers them to the attached handler (the main `SearchScreen`).
class IncomingShareService {
  IncomingShareService();

  /// Shared app-wide instance.
  static final IncomingShareService instance = IncomingShareService();

  IncomingShareTarget? _pending;
  void Function(IncomingShareTarget target)? _handler;

  /// Pending target not yet delivered to a handler (for tests/diagnostics).
  IncomingShareTarget? get pending => _pending;

  /// Whether [platform] forwards process command-line arguments to Dart
  /// (`windows/runner/main.cpp` and `linux/runner/my_application.cc` pass them
  /// as Dart entrypoint arguments; macOS uses `application(_:open:)`).
  static bool platformUsesLaunchArguments(
    TargetPlatform platform, {
    bool isWeb = kIsWeb,
  }) {
    if (isWeb) return false;
    return platform == TargetPlatform.linux ||
        platform == TargetPlatform.windows;
  }

  /// Parses desktop launch [args] and queues the first recognized target.
  /// Returns the queued target (or `null` when nothing was recognized or the
  /// platform does not forward launch arguments).
  IncomingShareTarget? handleLaunchArguments(
    List<String> args, {
    TargetPlatform? platform,
    bool Function(String path)? fileExists,
  }) {
    if (!platformUsesLaunchArguments(platform ?? defaultTargetPlatform)) {
      return null;
    }
    final target = IncomingShareParser.parseArguments(
      args,
      fileExists: fileExists,
    );
    if (target != null) deliver(target);
    return target;
  }

  /// Delivers [target] immediately when a handler is attached, otherwise
  /// queues it (replacing any older pending target).
  void deliver(IncomingShareTarget target) {
    final handler = _handler;
    if (handler != null) {
      handler(target);
    } else {
      _pending = target;
    }
  }

  /// Attaches [handler] and flushes any pending target to it.
  void attach(void Function(IncomingShareTarget target) handler) {
    _handler = handler;
    final pending = _pending;
    _pending = null;
    if (pending != null) handler(pending);
  }

  /// Detaches [handler] if it is the currently attached one.
  void detach(void Function(IncomingShareTarget target) handler) {
    if (identical(_handler, handler) || _handler == handler) {
      _handler = null;
    }
  }

  /// Clears pending state and the attached handler (tests only).
  @visibleForTesting
  void reset() {
    _pending = null;
    _handler = null;
  }
}
