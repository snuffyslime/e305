import 'package:dio/dio.dart';

import '../accounts/site_account.dart';
import '../api/e621_api_client.dart';

export '../api/e621_api_client.dart' show DbExportEntry;

/// Complete site-wide statistics snapshot returned by `GET /stats.json`.
///
/// Maps all 65 numeric metrics plus [started] and [updatedAt] documented in
/// e621's `Stats` OpenAPI schema.
class SiteStatsSnapshot {
  const SiteStatsSnapshot({
    this.started,
    this.updatedAt,
    this.totalPosts = 0,
    this.activePosts = 0,
    this.deletedPosts = 0,
    this.existingPosts = 0,
    this.destroyedPosts = 0,
    this.totalVotes = 0,
    this.totalNotes = 0,
    this.totalFavorites = 0,
    this.totalPools = 0,
    this.publicSets = 0,
    this.privateSets = 0,
    this.totalSets = 0,
    this.averagePostsPerPool = 0,
    this.averagePostsPerSet = 0,
    this.safePosts = 0,
    this.questionablePosts = 0,
    this.explicitPosts = 0,
    this.jpgPosts = 0,
    this.pngPosts = 0,
    this.webpPosts = 0,
    this.gifPosts = 0,
    this.swfPosts = 0,
    this.webmPosts = 0,
    this.mp4Posts = 0,
    this.averageFileSize = 0,
    this.totalFileSize = 0,
    this.averagePostsPerDay = 0,
    this.totalUsers = 0,
    this.anonymousUsers = 0,
    this.blockedUsers = 0,
    this.memberUsers = 0,
    this.privilegedUsers = 0,
    this.formerStaffUsers = 0,
    this.staffUsers = 0,
    this.janitorUsers = 0,
    this.moderatorUsers = 0,
    this.adminUsers = 0,
    this.unactivatedUsers = 0,
    this.totalDmails = 0,
    this.averageRegistrationsPerDay = 0,
    this.activeUsers = 0,
    this.totalComments = 0,
    this.activeComments = 0,
    this.hiddenComments = 0,
    this.deletedComments = 0,
    this.averageCommentsPerDay = 0,
    this.totalForumThreads = 0,
    this.totalForumPosts = 0,
    this.averagePostsPerThread = 0,
    this.averageForumPostsPerDay = 0,
    this.totalBlips = 0,
    this.activeBlips = 0,
    this.deletedBlips = 0,
    this.destroyedBlips = 0,
    this.averageBlipsPerDay = 0,
    this.totalTags = 0,
    this.generalTags = 0,
    this.speciesTags = 0,
    this.characterTags = 0,
    this.copyrightTags = 0,
    this.artistTags = 0,
    this.contributorTags = 0,
    this.invalidTags = 0,
    this.loreTags = 0,
    this.metaTags = 0,
  });

  // Timestamps
  final DateTime? started;
  final DateTime? updatedAt;

  // Posts (5 + 1 rate + 3 engagement)
  final int totalPosts;
  final int activePosts;
  final int deletedPosts;
  final int existingPosts;
  final int destroyedPosts;
  final int totalVotes;
  final int totalNotes;
  final int totalFavorites;
  final int averagePostsPerDay;

  // Pools & Sets (6)
  final int totalPools;
  final int publicSets;
  final int privateSets;
  final int totalSets;
  final double averagePostsPerPool;
  final double averagePostsPerSet;

  // Ratings (3)
  final int safePosts;
  final int questionablePosts;
  final int explicitPosts;

  // File formats (7)
  final int jpgPosts;
  final int pngPosts;
  final int webpPosts;
  final int gifPosts;
  final int swfPosts;
  final int webmPosts;
  final int mp4Posts;

  // Storage sizes (2)
  final double averageFileSize;
  final int totalFileSize;

  // Users & Ranks (13 + 1 dmails)
  final int totalUsers;
  final int anonymousUsers;
  final int blockedUsers;
  final int memberUsers;
  final int privilegedUsers;
  final int formerStaffUsers;
  final int staffUsers;
  final int janitorUsers;
  final int moderatorUsers;
  final int adminUsers;
  final int unactivatedUsers;
  final int averageRegistrationsPerDay;
  final int activeUsers;
  final int totalDmails;

  // Comments (5)
  final int totalComments;
  final int activeComments;
  final int hiddenComments;
  final int deletedComments;
  final int averageCommentsPerDay;

  // Forums (4)
  final int totalForumThreads;
  final int totalForumPosts;
  final int averagePostsPerThread;
  final int averageForumPostsPerDay;

  // Blips (5)
  final int totalBlips;
  final int activeBlips;
  final int deletedBlips;
  final int destroyedBlips;
  final int averageBlipsPerDay;

  // Tags by category (10)
  final int totalTags;
  final int generalTags;
  final int speciesTags;
  final int characterTags;
  final int copyrightTags;
  final int artistTags;
  final int contributorTags;
  final int invalidTags;
  final int loreTags;
  final int metaTags;

  /// Alias for [averagePostsPerDay].
  int get postsPerDay => averagePostsPerDay;

  /// Alias for [activeUsers] (users active in the past 3 months).
  int get activeUsers3Months => activeUsers;

  /// Sum of Safe + Questionable + Explicit post counts.
  int get totalRatedPosts => safePosts + questionablePosts + explicitPosts;

  /// Sum of all tracked file-format post counts.
  int get totalFormatPosts =>
      jpgPosts +
      pngPosts +
      webpPosts +
      gifPosts +
      webmPosts +
      mp4Posts +
      swfPosts;

  /// Sum of all 9 tag category counts.
  int get totalCategorizedTags =>
      generalTags +
      speciesTags +
      characterTags +
      copyrightTags +
      artistTags +
      contributorTags +
      invalidTags +
      loreTags +
      metaTags;

  /// Combined count of active staff ranks (Staff, Janitor, Moderator, Admin).
  int get totalStaffUsers =>
      staffUsers + janitorUsers + moderatorUsers + adminUsers;

  /// Duration since the first post was uploaded on this site.
  Duration? siteAge({DateTime? now}) {
    final origin = started;
    if (origin == null) return null;
    final ref = (now ?? DateTime.now()).toUtc();
    final diff = ref.difference(origin.toUtc());
    return diff.isNegative ? Duration.zero : diff;
  }

  factory SiteStatsSnapshot.fromJson(Map<String, dynamic> json) {
    return SiteStatsSnapshot(
      started: _parseDateTime(json['started']),
      updatedAt: _parseDateTime(json['updated_at']),
      totalPosts: _asInt(json['total_posts']),
      activePosts: _asInt(json['active_posts']),
      deletedPosts: _asInt(json['deleted_posts']),
      existingPosts: _asInt(json['existing_posts']),
      destroyedPosts: _asInt(json['destroyed_posts']),
      totalVotes: _asInt(json['total_votes']),
      totalNotes: _asInt(json['total_notes']),
      totalFavorites: _asInt(json['total_favorites']),
      totalPools: _asInt(json['total_pools']),
      publicSets: _asInt(json['public_sets']),
      privateSets: _asInt(json['private_sets']),
      totalSets: _asInt(json['total_sets']),
      averagePostsPerPool: _asDouble(json['average_posts_per_pool']),
      averagePostsPerSet: _asDouble(json['average_posts_per_set']),
      safePosts: _asInt(json['safe_posts']),
      questionablePosts: _asInt(json['questionable_posts']),
      explicitPosts: _asInt(json['explicit_posts']),
      jpgPosts: _asInt(json['jpg_posts']),
      pngPosts: _asInt(json['png_posts']),
      webpPosts: _asInt(json['webp_posts']),
      gifPosts: _asInt(json['gif_posts']),
      swfPosts: _asInt(json['swf_posts']),
      webmPosts: _asInt(json['webm_posts']),
      mp4Posts: _asInt(json['mp4_posts']),
      averageFileSize: _asDouble(json['average_file_size']),
      totalFileSize: _asInt(json['total_file_size']),
      averagePostsPerDay: _asInt(json['average_posts_per_day']),
      totalUsers: _asInt(json['total_users']),
      anonymousUsers: _asInt(json['anonymous_users']),
      blockedUsers: _asInt(json['blocked_users']),
      memberUsers: _asInt(json['member_users']),
      privilegedUsers: _asInt(json['privileged_users']),
      formerStaffUsers: _asInt(json['former_staff_users']),
      staffUsers: _asInt(json['staff_users']),
      janitorUsers: _asInt(json['janitor_users']),
      moderatorUsers: _asInt(json['moderator_users']),
      adminUsers: _asInt(json['admin_users']),
      unactivatedUsers: _asInt(json['unactivated_users']),
      totalDmails: _asInt(json['total_dmails']),
      averageRegistrationsPerDay: _asInt(json['average_registrations_per_day']),
      activeUsers: _asInt(json['active_users']),
      totalComments: _asInt(json['total_comments']),
      activeComments: _asInt(json['active_comments']),
      hiddenComments: _asInt(json['hidden_comments']),
      deletedComments: _asInt(json['deleted_comments']),
      averageCommentsPerDay: _asInt(json['average_comments_per_day']),
      totalForumThreads: _asInt(json['total_forum_threads']),
      totalForumPosts: _asInt(json['total_forum_posts']),
      averagePostsPerThread: _asInt(json['average_posts_per_thread']),
      averageForumPostsPerDay: _asInt(json['average_forum_posts_per_day']),
      totalBlips: _asInt(json['total_blips']),
      activeBlips: _asInt(json['active_blips']),
      deletedBlips: _asInt(json['deleted_blips']),
      destroyedBlips: _asInt(json['destroyed_blips']),
      averageBlipsPerDay: _asInt(json['average_blips_per_day']),
      totalTags: _asInt(json['total_tags']),
      generalTags: _asInt(json['general_tags']),
      speciesTags: _asInt(json['species_tags']),
      characterTags: _asInt(json['character_tags']),
      copyrightTags: _asInt(json['copyright_tags']),
      artistTags: _asInt(json['artist_tags']),
      contributorTags: _asInt(json['contributor_tags']),
      invalidTags: _asInt(json['invalid_tags']),
      loreTags: _asInt(json['lore_tags']),
      metaTags: _asInt(json['meta_tags']),
    );
  }
}

/// Live server availability and latency probe result (`GET /status.json`,
/// fallback `GET /health`, or fallback `GET /stats.json`).
class ServerHealthCheckResult {
  const ServerHealthCheckResult({
    required this.isHealthy,
    required this.statusText,
    this.serverTimestamp,
    required this.latencyMs,
    this.errorMessage,
    this.usedFallbackHealthEndpoint = false,
    this.probeEndpoint,
    this.checkedAt,
  });

  final bool isHealthy;
  final String statusText;
  final DateTime? serverTimestamp;
  final int latencyMs;
  final String? errorMessage;
  final bool usedFallbackHealthEndpoint;
  final String? probeEndpoint;
  final DateTime? checkedAt;

  /// Difference between [serverTimestamp] and local device time (`server - local`).
  Duration? clockDrift({DateTime? referenceTime}) {
    final server = serverTimestamp;
    if (server == null) return null;
    final local = (referenceTime ?? checkedAt ?? DateTime.now()).toUtc();
    return server.toUtc().difference(local);
  }
}

/// Convenience display and freshness helpers on [DbExportEntry] returned by
/// `GET /db_exports.json`.
extension DbExportEntryPresentation on DbExportEntry {
  /// Title-cased label derived from [name], e.g. `bulk_update_requests` →
  /// `Bulk Update Requests`.
  String get displayName {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return fileName;
    return trimmed
        .split('_')
        .where((part) => part.isNotEmpty)
        .map((part) => '${part[0].toUpperCase()}${part.substring(1)}')
        .join(' ');
  }

  /// Whether this export was refreshed within [freshnessWindow] (defaults to 36h).
  bool isFresh({
    DateTime? now,
    Duration freshnessWindow = const Duration(hours: 36),
  }) {
    final ts = updatedAt;
    if (ts == null) return false;
    final diff = (now ?? DateTime.now()).toUtc().difference(ts.toUtc());
    return !diff.isNegative && diff <= freshnessWindow;
  }
}

/// Account API key metadata returned by `GET /api_keys.json`.
class ApiKeyEntry {
  const ApiKeyEntry({
    required this.id,
    this.userId,
    required this.name,
    this.permissions = const <String>[],
    this.uses = 0,
    this.lastUsedAt,
    this.lastIpAddress,
    this.lastUserAgent,
    this.expiresAt,
    this.createdAt,
    this.updatedAt,
    this.notifiedAt,
  });

  final int id;
  final int? userId;
  final String name;
  final List<String> permissions;
  final int uses;
  final DateTime? lastUsedAt;
  final String? lastIpAddress;
  final String? lastUserAgent;
  final DateTime? expiresAt;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? notifiedAt;

  /// Whether this key has passed its [expiresAt] timestamp.
  bool isExpired({DateTime? now}) {
    final exp = expiresAt;
    if (exp == null) return false;
    return !(now ?? DateTime.now()).toUtc().isBefore(exp.toUtc());
  }

  /// Time remaining before [expiresAt], or `null` if the key does not expire.
  Duration? timeUntilExpiry({DateTime? now}) {
    final exp = expiresAt;
    if (exp == null) return null;
    return exp.toUtc().difference((now ?? DateTime.now()).toUtc());
  }

  factory ApiKeyEntry.fromJson(Map<String, dynamic> json) {
    final rawPerms = json['permissions'];
    final perms = <String>[
      if (rawPerms is List)
        for (final p in rawPerms)
          if (p != null && p.toString().trim().isNotEmpty) p.toString().trim(),
    ];

    return ApiKeyEntry(
      id: _asInt(json['id']),
      userId: _asOptInt(json['user_id']),
      name: _asStr(json['name']).isEmpty
          ? 'Key #${_asInt(json['id'])}'
          : _asStr(json['name']),
      permissions: List.unmodifiable(perms),
      uses: _asInt(json['uses']),
      lastUsedAt: _parseDateTime(json['last_used_at']),
      lastIpAddress:
          _asOptStr(json['last_used_ip_address']) ??
          _asOptStr(json['last_ip_address']),
      lastUserAgent: _asOptStr(json['last_user_agent']),
      expiresAt: _parseDateTime(json['expires_at']),
      createdAt: _parseDateTime(json['created_at']),
      updatedAt: _parseDateTime(json['updated_at']),
      notifiedAt: _parseDateTime(json['notified_at']),
    );
  }
}

/// API client wrapper for e621/e926 system diagnostics, statistics, daily
/// database exports, and API key inspection.
class SystemDiagnosticsApi {
  SystemDiagnosticsApi(this._client, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  /// Official external e621 status page shown when the site is unreachable.
  static const String statusPageUrl = 'https://status.e621.church';

  final E621ApiClient _client;
  final DateTime Function() _clock;

  /// Fetches the full site-wide statistics snapshot (`GET /stats.json`).
  Future<SiteStatsSnapshot> fetchSiteStats({
    required SiteAccount account,
    CancelToken? cancelToken,
  }) async {
    final data = await _client.getEndpointJson(
      account: account,
      path: '/stats.json',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      final map = Map<String, dynamic>.from(data);
      final nested = map['stats'];
      if (nested is Map) {
        return SiteStatsSnapshot.fromJson(Map<String, dynamic>.from(nested));
      }
      return SiteStatsSnapshot.fromJson(map);
    }
    throw const ApiException('Unexpected response format for /stats.json.');
  }

  /// Pings `GET /status.json` and measures round-trip latency with [Stopwatch].
  ///
  /// Falls back to `GET /health` when `/status.json` is unavailable or returns
  /// a non-2xx response, and further falls back to `GET /stats.json` when
  /// `/status.json` / `/health` return 404/403 (such as live Cloudflare-protected
  /// endpoints). Never throws on network/server errors so the diagnostics sheet
  /// can always display an unhealthy status card.
  Future<ServerHealthCheckResult> checkServerHealth({
    required SiteAccount account,
    CancelToken? cancelToken,
  }) async {
    final stopwatch = Stopwatch()..start();
    try {
      final data = await _client.getEndpointJson(
        account: account,
        path: '/status.json',
        cancelToken: cancelToken,
      );
      stopwatch.stop();
      final checkedAt = _clock().toUtc();

      String statusText = 'ok';
      DateTime? serverTimestamp;
      if (data is Map) {
        final rawStatus = _asOptStr(data['status']);
        if (rawStatus != null) statusText = rawStatus;
        serverTimestamp = _parseDateTime(data['timestamp']);
      } else if (data is String && data.trim().isNotEmpty) {
        statusText = data.trim();
      }

      final normalized = statusText.trim().toLowerCase();
      final healthy =
          normalized.isEmpty ||
          normalized == 'ok' ||
          normalized == 'healthy' ||
          normalized == 'up' ||
          normalized == 'online' ||
          normalized == 'operational';

      return ServerHealthCheckResult(
        isHealthy: healthy,
        statusText: statusText,
        serverTimestamp: serverTimestamp,
        latencyMs: stopwatch.elapsedMilliseconds,
        errorMessage: healthy ? null : 'Server reported status "$statusText".',
        probeEndpoint: '/status.json',
        checkedAt: checkedAt,
      );
    } on ApiException catch (primaryError) {
      if (primaryError.isCancelled) rethrow;
      return _fallbackHealthProbe(
        account: account,
        primaryError: primaryError,
        stopwatch: stopwatch,
        cancelToken: cancelToken,
      );
    } catch (primaryError) {
      return _fallbackHealthProbe(
        account: account,
        primaryError: ApiException(primaryError.toString()),
        stopwatch: stopwatch,
        cancelToken: cancelToken,
      );
    }
  }

  Future<ServerHealthCheckResult> _fallbackHealthProbe({
    required SiteAccount account,
    required ApiException primaryError,
    required Stopwatch stopwatch,
    CancelToken? cancelToken,
  }) async {
    final fallbackWatch = Stopwatch()..start();
    try {
      final data = await _client.getEndpointJson(
        account: account,
        path: '/health',
        cancelToken: cancelToken,
      );
      fallbackWatch.stop();
      stopwatch.stop();
      final text = data is String && data.trim().isNotEmpty
          ? data.trim()
          : 'ok';
      return ServerHealthCheckResult(
        isHealthy: true,
        statusText: text,
        latencyMs: fallbackWatch.elapsedMilliseconds,
        usedFallbackHealthEndpoint: true,
        probeEndpoint: '/health',
        checkedAt: _clock().toUtc(),
      );
    } on ApiException catch (fallbackError) {
      fallbackWatch.stop();
      if (fallbackError.isCancelled) rethrow;
      // `GET /health` returns HTTP 200 text/plain (e.g. "OK"), which causes
      // E621ApiClient's JSON decoder to raise an ApiException with statusCode 200.
      final code = fallbackError.statusCode;
      if (code != null && code >= 200 && code < 300) {
        stopwatch.stop();
        return ServerHealthCheckResult(
          isHealthy: true,
          statusText: 'ok',
          latencyMs: fallbackWatch.elapsedMilliseconds,
          usedFallbackHealthEndpoint: true,
          probeEndpoint: '/health',
          checkedAt: _clock().toUtc(),
        );
      }
      final shouldProbeStats =
          code == 403 ||
          code == 404 ||
          (primaryError.statusCode == 404 &&
              code != null &&
              code >= 300 &&
              code < 500);
      if (shouldProbeStats) {
        return _fallbackStatsProbe(
          account: account,
          primaryError: primaryError,
          stopwatch: stopwatch,
          cancelToken: cancelToken,
        );
      }
      stopwatch.stop();
      return ServerHealthCheckResult(
        isHealthy: false,
        statusText: 'unreachable',
        latencyMs: stopwatch.elapsedMilliseconds,
        errorMessage: primaryError.message,
        checkedAt: _clock().toUtc(),
      );
    } catch (_) {
      fallbackWatch.stop();
      stopwatch.stop();
      return ServerHealthCheckResult(
        isHealthy: false,
        statusText: 'unreachable',
        latencyMs: stopwatch.elapsedMilliseconds,
        errorMessage: primaryError.message,
        checkedAt: _clock().toUtc(),
      );
    }
  }

  Future<ServerHealthCheckResult> _fallbackStatsProbe({
    required SiteAccount account,
    required ApiException primaryError,
    required Stopwatch stopwatch,
    CancelToken? cancelToken,
  }) async {
    final statsWatch = Stopwatch()..start();
    try {
      await _client.getEndpointJson(
        account: account,
        path: '/stats.json',
        cancelToken: cancelToken,
      );
      statsWatch.stop();
      stopwatch.stop();
      return ServerHealthCheckResult(
        isHealthy: true,
        statusText: 'ok',
        latencyMs: statsWatch.elapsedMilliseconds,
        usedFallbackHealthEndpoint: true,
        probeEndpoint: '/stats.json',
        checkedAt: _clock().toUtc(),
      );
    } on ApiException catch (statsError) {
      statsWatch.stop();
      stopwatch.stop();
      if (statsError.isCancelled) rethrow;
      return ServerHealthCheckResult(
        isHealthy: false,
        statusText: 'unreachable',
        latencyMs: stopwatch.elapsedMilliseconds,
        errorMessage: statsError.message,
        checkedAt: _clock().toUtc(),
      );
    } catch (_) {
      statsWatch.stop();
      stopwatch.stop();
      return ServerHealthCheckResult(
        isHealthy: false,
        statusText: 'unreachable',
        latencyMs: stopwatch.elapsedMilliseconds,
        errorMessage: primaryError.message,
        checkedAt: _clock().toUtc(),
      );
    }
  }

  /// Fetches the daily public database export archive list (`GET /db_exports.json`).
  Future<List<DbExportEntry>> fetchDbExports({
    required SiteAccount account,
    CancelToken? cancelToken,
  }) async {
    final data = await _client.getEndpointJson(
      account: account,
      path: '/db_exports.json',
      cancelToken: cancelToken,
    );
    final list = _extractList(data, wrapperKey: 'db_exports');
    return [
      for (final item in list)
        if (item is Map)
          DbExportEntry.fromJson(Map<String, dynamic>.from(item)),
    ];
  }

  /// Fetches the signed-in user's API keys (`GET /api_keys.json`).
  ///
  /// Note: e621 requires web-session authentication and hourly password
  /// reauthentication for this endpoint, so Basic Auth clients typically receive
  /// HTTP 403 (`ApiException.isUnauthorized == true`).
  Future<List<ApiKeyEntry>> fetchApiKeys({
    required SiteAccount account,
    CancelToken? cancelToken,
  }) async {
    final data = await _client.getEndpointJson(
      account: account,
      path: '/api_keys.json',
      requireAuth: true,
      authErrorMessage: 'Sign in to view your API keys.',
      cancelToken: cancelToken,
    );
    final list = _extractList(data, wrapperKey: 'api_keys');
    return [
      for (final item in list)
        if (item is Map) ApiKeyEntry.fromJson(Map<String, dynamic>.from(item)),
    ];
  }

  static List<dynamic> _extractList(dynamic data, {String? wrapperKey}) {
    if (data is List) return data;
    if (data is Map && wrapperKey != null && data[wrapperKey] is List) {
      return data[wrapperKey] as List<dynamic>;
    }
    return const <dynamic>[];
  }
}

/// Formats a byte count into human-readable units (`B`, `KB`, `MB`, `GB`, `TB`).
String formatByteSize(num bytes) {
  if (bytes <= 0) return '0 B';
  const units = <String>['B', 'KB', 'MB', 'GB', 'TB', 'PB'];
  var value = bytes.toDouble();
  var unitIndex = 0;
  while (value >= 1024 && unitIndex < units.length - 1) {
    value /= 1024;
    unitIndex++;
  }
  if (unitIndex == 0) return '${value.round()} B';
  final decimals = value >= 100
      ? 0
      : value >= 10
      ? 1
      : 2;
  return '${value.toStringAsFixed(decimals)} ${units[unitIndex]}';
}

/// Formats large integers compactly (`5.24M`, `412.8K`, `9,842`).
String formatCompactNumber(int value) {
  final abs = value.abs();
  final sign = value < 0 ? '-' : '';
  if (abs >= 1000000000) {
    return '$sign${(abs / 1000000000).toStringAsFixed(2)}B';
  }
  if (abs >= 1000000) {
    return '$sign${(abs / 1000000).toStringAsFixed(2)}M';
  }
  if (abs >= 10000) {
    return '$sign${(abs / 1000).toStringAsFixed(1)}K';
  }
  return formatGroupedNumber(value);
}

/// Formats an integer with comma thousands separators (`5,241,920`).
String formatGroupedNumber(int value) {
  final negative = value < 0;
  final digits = value.abs().toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    final remaining = digits.length - i;
    if (i > 0 && remaining % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  return negative ? '-$buffer' : buffer.toString();
}

/// Formats a site-age [Duration] into a concise human string (`19y 8m`, `45d`).
String formatSiteAge(Duration age) {
  final totalDays = age.inDays;
  if (totalDays < 30) return '${totalDays}d';
  final years = totalDays ~/ 365;
  final months = (totalDays % 365) ~/ 30;
  if (years == 0) return '${months}m';
  if (months == 0) return '${years}y';
  return '${years}y ${months}m';
}

int _asInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.round();
  if (value is String) return int.tryParse(value.trim()) ?? 0;
  return 0;
}

int? _asOptInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.round();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

double _asDouble(dynamic value) {
  if (value is double) return value;
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value.trim()) ?? 0;
  return 0;
}

String _asStr(dynamic value) => value == null ? '' : value.toString().trim();

String? _asOptStr(dynamic value) {
  if (value == null) return null;
  final s = value.toString().trim();
  return s.isEmpty ? null : s;
}

DateTime? _parseDateTime(dynamic value) {
  if (value == null) return null;
  if (value is DateTime) return value.toUtc();
  if (value is int) {
    // Heuristic: values >= 10^12 are milliseconds since epoch, else seconds.
    final ms = value.abs() >= 1000000000000 ? value : value * 1000;
    return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  }
  if (value is num) {
    final asDouble = value.toDouble();
    final ms = asDouble.abs() >= 1000000000000
        ? asDouble.round()
        : (asDouble * 1000).round();
    return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  }
  if (value is String) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    final parsed = DateTime.tryParse(trimmed);
    if (parsed != null) return parsed.toUtc();
    final asNum = num.tryParse(trimmed);
    if (asNum != null) return _parseDateTime(asNum);
  }
  return null;
}
