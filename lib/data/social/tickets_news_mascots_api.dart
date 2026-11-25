import 'package:dio/dio.dart';

import '../accounts/site_account.dart';
import '../api/e621_api_client.dart';

/// Supported e621/e926 ticket target categories (`TicketType` enum).
const List<String> kTicketTargetTypes = <String>[
  'post',
  'comment',
  'blip',
  'forum',
  'user',
  'dmail',
  'pool',
  'set',
  'wiki',
];

/// Supported e621/e926 ticket statuses (`TicketStatus` enum).
const List<String> kTicketStatuses = <String>[
  'pending',
  'partial',
  'approved',
];

/// Moderation ticket / report item (`GET /tickets.json`, `GET /tickets/{id}.json`).
class TicketItem {
  const TicketItem({
    required this.id,
    required this.creatorId,
    this.creatorName,
    this.accusedId,
    this.claimantId,
    required this.qtype,
    required this.dispId,
    required this.status,
    this.reason = '',
    this.response = '',
    this.reportReason,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final int creatorId;
  final String? creatorName;
  final int? accusedId;
  final int? claimantId;
  final String qtype;
  final int dispId;
  final String status;
  final String reason;
  final String response;
  final String? reportReason;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  bool get isPending => status == 'pending';
  bool get isPartial => status == 'partial';
  bool get isApproved => status == 'approved';
  bool get hasResponse => response.trim().isNotEmpty;

  /// Human-readable label for the reported target, e.g. `Post #123` or `Comment #456`.
  String get targetLabel {
    final prefix = ticketTypeLabel(qtype);
    return dispId > 0 ? '$prefix #$dispId' : prefix;
  }

  /// Canonical web URL on [host] for the reported target resource.
  Uri targetWebUri(String host) {
    final normalizedHost = host.replaceFirst(RegExp(r'/+$'), '');
    final base = Uri.parse(normalizedHost);
    final normalizedType = qtype.trim().toLowerCase();
    return switch (normalizedType) {
      'post' => base.replace(path: '/posts/$dispId'),
      'comment' => base.replace(path: '/comments/$dispId'),
      'blip' => base.replace(path: '/blips/$dispId'),
      'forum' => base.replace(path: '/forum_posts/$dispId'),
      'user' => base.replace(path: '/users/$dispId'),
      'dmail' => base.replace(path: '/dmails/$dispId'),
      'pool' => base.replace(path: '/pools/$dispId'),
      'set' => base.replace(path: '/post_sets/$dispId'),
      'wiki' => base.replace(path: '/wiki_pages/$dispId'),
      'replacement' => base.replace(
        path: '/post_replacements',
        queryParameters: {'search[id]': '$dispId'},
      ),
      _ => base.replace(path: '/tickets/$id'),
    };
  }

  factory TicketItem.fromJson(Map<String, dynamic> json) => TicketItem(
    id: _asInt(json['id']) ?? 0,
    creatorId: _asInt(json['creator_id']) ?? 0,
    creatorName: _asOptStr(json['creator_name']),
    accusedId: _asInt(json['accused_id']),
    claimantId: _asInt(json['claimant_id']),
    qtype: _asStr(json['qtype']).toLowerCase(),
    dispId: _asInt(json['disp_id']) ?? 0,
    status: _asStr(json['status']).toLowerCase(),
    reason: _asStr(json['reason']),
    response: _asStr(json['response']),
    reportReason: _asOptStr(json['report_reason']),
    createdAt: _parseDate(json['created_at']),
    updatedAt: _parseDate(json['updated_at']),
  );

  /// Display label for a ticket `qtype` string.
  static String ticketTypeLabel(String qtype) => switch (qtype.toLowerCase()) {
    'post' => 'Post',
    'comment' => 'Comment',
    'blip' => 'Blip',
    'forum' => 'Forum',
    'user' => 'User',
    'dmail' => 'DMail',
    'pool' => 'Pool',
    'set' => 'Set',
    'wiki' => 'Wiki',
    'replacement' => 'Replacement',
    final other when other.isNotEmpty =>
      '${other[0].toUpperCase()}${other.substring(1)}',
    _ => 'Item',
  };
}

/// Official site announcement item (`GET /news_updates.json`).
class NewsUpdateItem {
  const NewsUpdateItem({
    required this.id,
    required this.creatorId,
    this.creatorName,
    this.updaterId,
    required this.message,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final int creatorId;
  final String? creatorName;
  final int? updaterId;
  final String message;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  factory NewsUpdateItem.fromJson(Map<String, dynamic> json) => NewsUpdateItem(
    id: _asInt(json['id']) ?? 0,
    creatorId: _asInt(json['creator_id']) ?? 0,
    creatorName: _asOptStr(json['creator_name']),
    updaterId: _asInt(json['updater_id']),
    message: _asStr(json['message']),
    createdAt: _parseDate(json['created_at']),
    updatedAt: _parseDate(json['updated_at']),
  );
}

/// Site mascot artwork entry (`GET /mascots.json`).
class MascotItem {
  const MascotItem({
    required this.id,
    required this.displayName,
    required this.backgroundColor,
    required this.artistUrl,
    required this.artistName,
    this.availableOn = const [],
    this.active = true,
    required this.urlPath,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final String displayName;
  final String backgroundColor;
  final String artistUrl;
  final String artistName;
  final List<String> availableOn;
  final bool active;
  final String urlPath;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  /// Resolves [urlPath] against [host] when the API returns a relative path.
  String resolvedImageUrl(String host) {
    final trimmed = urlPath.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    final cleanHost = host.replaceFirst(RegExp(r'/+$'), '');
    if (trimmed.startsWith('/')) {
      return '$cleanHost$trimmed';
    }
    return '$cleanHost/$trimmed';
  }

  /// Parses [backgroundColor] as a 32-bit ARGB integer (e.g. `#012e56` -> `0xFF012E56`).
  ///
  /// Supports `#RGB`, `#RRGGBB`, `#AARRGGBB`, and values with or without `#` or `0x`.
  static int? parseHexColorArgb(String? raw) {
    if (raw == null) return null;
    var cleaned = raw.trim();
    if (cleaned.isEmpty) return null;
    if (cleaned.startsWith('#')) {
      cleaned = cleaned.substring(1);
    } else if (cleaned.toLowerCase().startsWith('0x')) {
      cleaned = cleaned.substring(2);
    }
    if (cleaned.length == 3) {
      cleaned =
          '${cleaned[0]}${cleaned[0]}${cleaned[1]}${cleaned[1]}${cleaned[2]}${cleaned[2]}';
    }
    if (cleaned.length == 6) {
      cleaned = 'FF$cleaned';
    }
    if (cleaned.length != 8) return null;
    return int.tryParse(cleaned, radix: 16);
  }

  factory MascotItem.fromJson(Map<String, dynamic> json) => MascotItem(
    id: _asInt(json['id']) ?? 0,
    displayName: _asStr(json['display_name']),
    backgroundColor: _asStr(json['background_color']),
    artistUrl: _asStr(json['artist_url']),
    artistName: _asStr(json['artist_name']),
    availableOn: _asStringList(
      json['available_on'],
      fallbackCsv: _asOptStr(json['available_on_string']),
    ),
    active: json['active'] != false,
    urlPath: _asStr(json['url_path']),
    createdAt: _parseDate(json['created_at']),
    updatedAt: _parseDate(json['updated_at']),
  );
}

/// Native e621/e926 API client wrapper for Tickets, News Updates, and Mascots.
///
/// Delegates every request through [E621ApiClient] to preserve rate limiting,
/// retry backoff, User-Agent compliance, and Basic Auth handling.
class TicketsNewsMascotsApi {
  const TicketsNewsMascotsApi(this.client);

  final E621ApiClient client;

  /// Fetches tickets (`GET /tickets.json`).
  ///
  /// Regular members can only see tickets they created; Staff+ can browse and
  /// filter all tickets.
  Future<List<TicketItem>> fetchTickets({
    required SiteAccount account,
    String? status,
    String? qtype,
    int? dispId,
    String? creatorName,
    String? claimantName,
    String? accusedName,
    int page = 1,
    int limit = 40,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/tickets.json',
      requireAuth: true,
      authErrorMessage: 'Sign in to view your tickets and reports.',
      queryParameters: {
        'page': page,
        'limit': limit,
        if (status != null && status.trim().isNotEmpty)
          'search[status]': status.trim(),
        if (qtype != null && qtype.trim().isNotEmpty)
          'search[qtype]': qtype.trim(),
        if (dispId != null && dispId > 0) 'search[disp_id]': dispId,
        if (creatorName != null && creatorName.trim().isNotEmpty)
          'search[creator_name]': creatorName.trim(),
        if (claimantName != null && claimantName.trim().isNotEmpty)
          'search[claimant_name]': claimantName.trim(),
        if (accusedName != null && accusedName.trim().isNotEmpty)
          'search[accused_name]': accusedName.trim(),
      },
      cancelToken: cancelToken,
    );
    if (data is Map && data['tickets'] is List) {
      return _parseList(data['tickets'], TicketItem.fromJson);
    }
    return _parseList(data, TicketItem.fromJson);
  }

  /// Fetches a single ticket by [ticketId] (`GET /tickets/{id}.json`).
  Future<TicketItem> fetchTicketById({
    required SiteAccount account,
    required int ticketId,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/tickets/$ticketId.json',
      requireAuth: true,
      authErrorMessage: 'Sign in to view ticket details.',
      cancelToken: cancelToken,
    );
    if (data is Map) {
      final raw = data['ticket'] is Map
          ? Map<String, dynamic>.from(data['ticket'] as Map)
          : Map<String, dynamic>.from(data);
      return TicketItem.fromJson(raw);
    }
    throw ApiException('Ticket #$ticketId could not be parsed.');
  }

  /// Fetches official site news announcements (`GET /news_updates.json`).
  Future<List<NewsUpdateItem>> fetchNewsUpdates({
    required SiteAccount account,
    int page = 1,
    int limit = 25,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/news_updates.json',
      queryParameters: {'page': page, 'limit': limit},
      cancelToken: cancelToken,
    );
    if (data is Map && data['news_updates'] is List) {
      return _parseList(data['news_updates'], NewsUpdateItem.fromJson);
    }
    return _parseList(data, NewsUpdateItem.fromJson);
  }

  /// Fetches e621/e926 site mascots (`GET /mascots.json`).
  Future<List<MascotItem>> fetchMascots({
    required SiteAccount account,
    int page = 1,
    int limit = 60,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/mascots.json',
      queryParameters: {'page': page, 'limit': limit},
      cancelToken: cancelToken,
    );
    if (data is Map && data['mascots'] is List) {
      return _parseList(data['mascots'], MascotItem.fromJson);
    }
    return _parseList(data, MascotItem.fromJson);
  }

  /// Builds a prefilled web URL for filing a new report ticket when native
  /// `POST /tickets.json` is unavailable via API key auth.
  Uri buildReportTicketWebUrl(
    SiteAccount account, {
    required String qtype,
    required int dispId,
  }) => buildReportTicketUri(account, qtype: qtype, dispId: dispId);

  /// Static helper for building the prefilled web report URL on [account.host].
  static Uri buildReportTicketUri(
    SiteAccount account, {
    required String qtype,
    required int dispId,
  }) {
    final normalizedType = qtype.trim().toLowerCase();
    return Uri.parse(account.host).replace(
      path: '/tickets/new',
      queryParameters: {
        if (normalizedType.isNotEmpty) 'qtype': normalizedType,
        if (dispId > 0) 'disp_id': '$dispId',
      },
    );
  }

  /// Canonical web URL for artist/copyright holder takedown requests.
  static Uri buildTakedownWebUri(SiteAccount account) =>
      Uri.parse(account.host).replace(path: '/static/takedown');

  List<T> _parseList<T>(
    dynamic raw,
    T Function(Map<String, dynamic> json) fromJson,
  ) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((item) => fromJson(Map<String, dynamic>.from(item)))
        .toList(growable: false);
  }
}

int? _asInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

String _asStr(dynamic value) => value is String ? value : '';

String? _asOptStr(dynamic value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

DateTime? _parseDate(dynamic value) {
  if (value is! String || value.trim().isEmpty) return null;
  return DateTime.tryParse(value.trim());
}

List<String> _asStringList(dynamic value, {String? fallbackCsv}) {
  if (value is List) {
    return value
        .whereType<String>()
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toList(growable: false);
  }
  if (fallbackCsv != null && fallbackCsv.trim().isNotEmpty) {
    return fallbackCsv
        .split(RegExp(r'[\s,]+'))
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toList(growable: false);
  }
  return const [];
}
