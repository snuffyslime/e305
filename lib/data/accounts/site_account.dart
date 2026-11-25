import 'dart:convert';

import '../security/network_security.dart';

/// Cleans up a site address typed by the user (for example `e926.net`).
///
/// Defaults to `https://` if no scheme was typed, enforces HTTPS for remote
/// hosts (allowing `http://` only for local/private hosts), removes trailing
/// slashes/userinfo/query/fragment, and throws a [FormatException] when empty
/// or invalid.
String normalizeHostUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    throw const FormatException('Site URL cannot be empty.');
  }

  final hasScheme = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://').hasMatch(trimmed);
  final candidate = hasScheme ? trimmed : 'https://$trimmed';
  final uri = NetworkSecurity.validateEndpointUri(
    candidate,
    allowLocalHttp: true,
    allowRemoteHttp: false,
  );

  final normalizedPath = uri.path.replaceFirst(RegExp(r'/+$'), '');
  final clean = uri.replace(
    userInfo: '',
    path: normalizedPath,
    query: null,
    fragment: null,
  );
  // Uri.toString() can leave a trailing '?' when query is empty; strip it too.
  return clean.toString().replaceFirst(RegExp(r'[/?]+$'), '');
}

/// Builds the HTTP Basic Auth header value expected by e621-compatible APIs.
String encodeBasicAuthHeader(String username, String apiKey) {
  final credentials = '$username:$apiKey';
  final encoded = base64Encode(utf8.encode(credentials));
  return 'Basic $encoded';
}

/// Represents one saved site connection (either anonymous or signed in).
class SiteAccount {
  SiteAccount({
    required this.id,
    required String host,
    String? username,
    String? apiKey,
    String? avatarUrl,
  }) : host = normalizeHostUrl(host),
       username = _cleanCredential(username, apiKey).$1,
       apiKey = _cleanCredential(username, apiKey).$2,
       avatarUrl = _cleanCredential(username, apiKey).$1 == null
           ? null
           : _cleanOptionalUrl(avatarUrl);

  /// Unique local identifier for this saved account entry.
  final String id;

  /// Normalized base URL, e.g. `https://e926.net`.
  final String host;

  /// Optional e621 username (always `null` when browsing anonymously).
  final String? username;

  /// Optional API key paired with [username].
  final String? apiKey;

  /// Cached profile avatar image URL resolved from `/users/me.json` `avatar_id`.
  final String? avatarUrl;

  /// Returns `true` when this connection browses without user credentials.
  bool get isAnonymous => username == null || apiKey == null;

  /// Short host name shown in UI labels, e.g. `e926.net`.
  String get displayHost {
    final uri = Uri.tryParse(host);
    if (uri == null || uri.host.isEmpty) return host;
    return uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
  }

  /// Human-readable label like `Anonymous @ e926.net` or `alice @ e621.net`.
  String get displayLabel =>
      isAnonymous ? 'Anonymous @ $displayHost' : '$username @ $displayHost';

  /// HTTP `Authorization` header value, or `null` when browsing anonymously.
  String? get authorizationHeader =>
      isAnonymous ? null : encodeBasicAuthHeader(username!, apiKey!);

  SiteAccount copyWith({
    String? id,
    String? host,
    String? username,
    String? apiKey,
    String? avatarUrl,
    bool clearAvatarUrl = false,
  }) {
    return SiteAccount(
      id: id ?? this.id,
      host: host ?? this.host,
      username: username ?? this.username,
      apiKey: apiKey ?? this.apiKey,
      avatarUrl: clearAvatarUrl ? null : (avatarUrl ?? this.avatarUrl),
    );
  }

  Map<String, dynamic> toJson({bool includeApiKey = false}) => {
    'id': id,
    'host': host,
    'username': username,
    if (avatarUrl != null) 'avatarUrl': avatarUrl,
    if (includeApiKey) 'apiKey': apiKey,
  };

  factory SiteAccount.fromJson(Map<String, dynamic> json) {
    return SiteAccount(
      id: json['id'] as String,
      host: json['host'] as String,
      username: json['username'] as String?,
      apiKey: json['apiKey'] as String?,
      avatarUrl: json['avatarUrl'] as String?,
    );
  }

  static String? _cleanOptionalUrl(String? raw) {
    final trimmed = raw?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || (uri.scheme != 'https' && uri.scheme != 'http')) {
      return null;
    }
    return trimmed;
  }

  static (String?, String?) _cleanCredential(String? username, String? apiKey) {
    final cleanUser = username?.trim();
    final cleanKey = apiKey?.trim();
    if (cleanUser == null ||
        cleanUser.isEmpty ||
        cleanKey == null ||
        cleanKey.isEmpty) {
      return (null, null);
    }
    return (cleanUser, cleanKey);
  }
}
