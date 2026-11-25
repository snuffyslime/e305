import 'package:dio/dio.dart';

import '../accounts/site_account.dart';
import '../api/e621_api_client.dart';
import '../posts/post_detail.dart';
import '../posts/post_summary.dart';

/// Time-window scale accepted by `GET /popular.json`.
enum PopularScale {
  day('day', 'Day'),
  week('week', 'Week'),
  month('month', 'Month');

  const PopularScale(this.apiValue, this.label);

  /// Query parameter value sent as `scale=...`.
  final String apiValue;

  /// Human-readable label for UI controls.
  final String label;
}

/// Formats [date] as an ISO `YYYY-MM-DD` date string for e621 API parameters.
String formatApiDate(DateTime date) {
  final year = date.year.toString().padLeft(4, '0');
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '$year-$month-$day';
}

/// Compact human-readable count formatter (e.g. `842`, `1.3K`, `1.5M`).
String formatCompactCount(int value) {
  if (value >= 1000000) {
    final tenths = (value + 50000) ~/ 100000;
    return '${tenths ~/ 10}.${tenths % 10}M';
  }
  if (value >= 1000) {
    final tenths = (value + 50) ~/ 100;
    return '${tenths ~/ 10}.${tenths % 10}K';
  }
  return '$value';
}

/// Formats an integer with thousands separators (e.g. `12,345`).
String formatGroupedInt(int value) {
  final isNegative = value < 0;
  final digits = value.abs().toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) {
      buffer.write(',');
    }
    buffer.write(digits[i]);
  }
  return isNegative ? '-${buffer.toString()}' : buffer.toString();
}

/// One ranked daily top search entry from `GET /search_trends.json`
/// (`SearchTrend` schema).
class SearchTrendEntry {
  const SearchTrendEntry({
    required this.tag,
    required this.count,
    required this.day,
  });

  final String tag;
  final int count;
  final DateTime day;

  /// Formatted `YYYY-MM-DD` representation of [day].
  String get dayString => formatApiDate(day);

  factory SearchTrendEntry.fromJson(Map<String, dynamic> json) {
    return SearchTrendEntry(
      tag: _asString(json['tag']) ?? '',
      count: _asInt(json['count']) ?? 0,
      day: _parseDate(json['day']) ?? DateTime.utc(1970, 1, 1),
    );
  }
}

/// One currently surging tag from `GET /search_trends/rising.json`
/// (`RisingSearchTrend` schema).
class RisingSearchTrendEntry {
  const RisingSearchTrendEntry({
    required this.name,
    required this.prettyName,
    required this.postCount,
    required this.category,
  });

  final String name;
  final String prettyName;
  final int postCount;
  final int category;

  /// Resolved [PostTagCategory] for canonical e621 color-coding.
  PostTagCategory get tagCategory => PostTagCategory.fromApiId(category);

  /// User-facing label preferring [prettyName] with underscore fallback.
  String get displayName {
    final trimmed = prettyName.trim();
    if (trimmed.isNotEmpty) return trimmed;
    return name.replaceAll('_', ' ');
  }

  /// Compact post count label (e.g. `12.4K`).
  String get formattedPostCount => formatCompactCount(postCount);

  factory RisingSearchTrendEntry.fromJson(Map<String, dynamic> json) {
    final rawName = _asString(json['name']) ?? '';
    final rawPretty = _asString(json['pretty_name']) ?? '';
    return RisingSearchTrendEntry(
      name: rawName,
      prettyName: rawPretty.isNotEmpty
          ? rawPretty
          : rawName.replaceAll('_', ' '),
      postCount: _asInt(json['post_count']) ?? 0,
      category: _asInt(json['category']) ?? 0,
    );
  }
}

/// One daily search-volume data point from `GET /search_trends/track.json`
/// (`TrackedSearchTrend` schema).
class TrackedSearchTrendPoint {
  const TrackedSearchTrendPoint({required this.day, required this.count});

  final DateTime day;
  final int count;

  /// Formatted `YYYY-MM-DD` representation of [day].
  String get dayString => formatApiDate(day);

  factory TrackedSearchTrendPoint.fromJson(Map<String, dynamic> json) {
    return TrackedSearchTrendPoint(
      day: _parseDate(json['day']) ?? DateTime.utc(1970, 1, 1),
      count: _asInt(json['count']) ?? 0,
    );
  }
}

/// API client wrapper for e621/e926 Popular rankings and live Search Trends.
class TrendsAndPopularApi {
  const TrendsAndPopularApi(this.client);

  final E621ApiClient client;

  /// Fetches ranked popular posts for [date] and [scale]
  /// (`GET /popular.json?date=YYYY-MM-DD&scale=...&mode=extended`).
  Future<List<PostSummary>> fetchPopularPosts({
    required SiteAccount account,
    required DateTime date,
    PopularScale scale = PopularScale.day,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/popular.json',
      queryParameters: {
        'date': formatApiDate(date),
        'scale': scale.apiValue,
        'mode': 'extended',
      },
      cancelToken: cancelToken,
    );
    return PostSummary.parseList(data);
  }

  /// Fetches daily top search queries (`GET /search_trends.json`).
  Future<List<SearchTrendEntry>> fetchDailySearchTrends({
    required SiteAccount account,
    DateTime? day,
    int page = 1,
    int limit = 50,
    CancelToken? cancelToken,
  }) async {
    final query = <String, dynamic>{
      'page': '${page < 1 ? 1 : page}',
      'limit': '${limit.clamp(1, 320)}',
    };
    if (day != null) {
      query['day'] = formatApiDate(day);
    }

    final data = await client.getEndpointJson(
      account: account,
      path: '/search_trends.json',
      queryParameters: query,
      cancelToken: cancelToken,
    );

    final rawList = _extractList(data, const ['search_trends', 'trends']);
    return [
      for (final item in rawList)
        if (_asMap(item) case final map?) SearchTrendEntry.fromJson(map),
    ];
  }

  /// Fetches currently rising tags (`GET /search_trends/rising.json`).
  Future<List<RisingSearchTrendEntry>> fetchRisingSearchTrends({
    required SiteAccount account,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getEndpointJson(
      account: account,
      path: '/search_trends/rising.json',
      cancelToken: cancelToken,
    );

    final rawList = _extractList(data, const ['rising', 'search_trends']);
    return [
      for (final item in rawList)
        if (_asMap(item) case final map?) RisingSearchTrendEntry.fromJson(map),
    ];
  }

  /// Fetches historical daily search volume for [tag]
  /// (`GET /search_trends/track.json?tag=...`), sorted chronologically ascending.
  Future<List<TrackedSearchTrendPoint>> fetchTrackedSearchTrend({
    required SiteAccount account,
    required String tag,
    CancelToken? cancelToken,
  }) async {
    final normalizedTag = tag.trim();
    if (normalizedTag.isEmpty) return const [];

    final data = await client.getEndpointJson(
      account: account,
      path: '/search_trends/track.json',
      queryParameters: {'tag': normalizedTag},
      cancelToken: cancelToken,
    );

    final points = _parseTrackedPoints(data, normalizedTag);
    points.sort((a, b) => a.day.compareTo(b.day));
    return points;
  }

  static List<TrackedSearchTrendPoint> _parseTrackedPoints(
    dynamic data,
    String requestedTag,
  ) {
    if (data is List) {
      return _parsePointList(data);
    }

    final map = _asMap(data);
    if (map == null || map.isEmpty) return const [];

    // 1. Direct keyed lookup by requested tag (exact or case-insensitive).
    final lowerTag = requestedTag.toLowerCase();
    for (final entry in map.entries) {
      if (entry.key.trim().toLowerCase() == lowerTag) {
        final parsed = _parseSeriesValue(entry.value);
        if (parsed.isNotEmpty) return parsed;
      }
    }

    // 2. Standard wrapper keys.
    for (final wrapperKey in const ['points', 'trends', 'data', 'history']) {
      if (map.containsKey(wrapperKey)) {
        final parsed = _parseSeriesValue(map[wrapperKey]);
        if (parsed.isNotEmpty) return parsed;
      }
    }

    // 3. Date -> count dictionary (e.g. {"2026-11-20": 410, "2026-11-21": 530}).
    final dateMapPoints = _tryParseDateCountMap(map);
    if (dateMapPoints.isNotEmpty) return dateMapPoints;

    // 4. Fallback: server returned a resolved/aliased tag key mapping to points.
    for (final value in map.values) {
      final parsed = _parseSeriesValue(value);
      if (parsed.isNotEmpty) return parsed;
    }

    return const [];
  }

  static List<TrackedSearchTrendPoint> _parseSeriesValue(dynamic value) {
    if (value is List) return _parsePointList(value);
    final nestedMap = _asMap(value);
    if (nestedMap != null) {
      final dateMapPoints = _tryParseDateCountMap(nestedMap);
      if (dateMapPoints.isNotEmpty) return dateMapPoints;
      if (nestedMap['points'] is List) {
        return _parsePointList(nestedMap['points'] as List<dynamic>);
      }
    }
    return const [];
  }

  static List<TrackedSearchTrendPoint> _parsePointList(List<dynamic> rawList) {
    final points = <TrackedSearchTrendPoint>[];
    for (final item in rawList) {
      final map = _asMap(item);
      if (map == null) continue;
      final parsedDay = _parseDate(map['day'] ?? map['date']);
      final parsedCount = _asInt(map['count']);
      if (parsedDay != null && parsedCount != null) {
        points.add(TrackedSearchTrendPoint(day: parsedDay, count: parsedCount));
      }
    }
    return points;
  }

  static List<TrackedSearchTrendPoint> _tryParseDateCountMap(
    Map<String, dynamic> map,
  ) {
    final points = <TrackedSearchTrendPoint>[];
    for (final entry in map.entries) {
      final parsedDay = _parseDate(entry.key);
      final parsedCount = _asInt(entry.value);
      if (parsedDay != null && parsedCount != null) {
        points.add(TrackedSearchTrendPoint(day: parsedDay, count: parsedCount));
      }
    }
    return points;
  }

  static List<dynamic> _extractList(dynamic data, List<String> wrapperKeys) {
    if (data is List) return data;
    final map = _asMap(data);
    if (map == null) return const [];
    for (final key in wrapperKeys) {
      final candidate = map[key];
      if (candidate is List) return candidate;
    }
    return const [];
  }
}

Map<String, dynamic>? _asMap(dynamic value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

String? _asString(dynamic value) {
  if (value is String) return value;
  return null;
}

int? _asInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

DateTime? _parseDate(dynamic value) {
  if (value is DateTime) return value;
  if (value is! String) return null;
  final trimmed = value.trim();
  if (trimmed.isEmpty) return null;
  final parsed = DateTime.tryParse(trimmed);
  if (parsed == null) return null;
  return DateTime.utc(parsed.year, parsed.month, parsed.day);
}
