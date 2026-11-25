import 'package:flutter/foundation.dart';

import '../posts/post_detail.dart';
import '../posts/post_summary.dart';

/// How followed tags and their post feed are stored and synced.
enum FollowedTagsSyncMode {
  /// Syncs subscriptions with e621's `/tag_subscriptions.json` (max 500 tags,
  /// requires a signed-in account) and queries `search:subscriptions`.
  server,

  /// Stores followed tags and synced posts locally in SQLite (no 500-tag server
  /// limit, also works for anonymous accounts).
  local,
}

final RegExp _whitespaceRe = RegExp(r'\s+');
final RegExp _lineBreakRe = RegExp(r'[\r\n]+');

/// Normalizes a single e621 tag token for storage and comparison.
String normalizeFollowedTagName(String raw) {
  return raw.trim().toLowerCase().replaceAll(_whitespaceRe, '_');
}

/// Normalizes a followed-tag rule (either a single tag like `fox` or a
/// space-separated combined AND rule like `fox paws`).
///
/// Multiple whitespace characters are collapsed into single spaces, tokens are
/// lowercased, and duplicate tokens within the same rule are removed while
/// preserving order.
String normalizeFollowedTagRule(String rawLine) {
  final tokens = rawLine
      .trim()
      .split(_whitespaceRe)
      .map((t) => t.trim().toLowerCase())
      .where((t) => t.isNotEmpty)
      .toSet()
      .toList(growable: false);
  return tokens.join(' ');
}

/// Returns `true` when [rule] combines multiple space-separated tags (e.g.
/// `"fox paws"`, which matches only posts containing all listed tags).
bool isCombinedFollowedTagRule(String rule) =>
    normalizeFollowedTagRule(rule).contains(' ');

/// Splits a multi-line followed-tag input into deduplicated rules (one rule per
/// line; multiple space-separated tags on the same line stay combined as an
/// AND rule).
List<String> parseFollowedTagLines(String rawInput) {
  final seen = <String>{};
  final result = <String>[];
  for (final rawLine in rawInput.split(_lineBreakRe)) {
    final normalized = normalizeFollowedTagRule(rawLine);
    if (normalized.isNotEmpty && seen.add(normalized)) {
      result.add(normalized);
    }
  }
  return result;
}

/// Returns `true` when [postTags] (lowercased tag set) satisfies [rule].
///
/// For a single tag (e.g. `"fox"`), requires that tag to be present.
/// For a combined rule (e.g. `"fox paws"`), requires ALL tags on the line to
/// be present (and any `-excluded` token to be absent).
bool matchesFollowedTagRule(Set<String> postTags, String rule) {
  final normalized = normalizeFollowedTagRule(rule);
  if (normalized.isEmpty) return false;
  for (final token in normalized.split(' ')) {
    if (token.startsWith('-')) {
      final excluded = token.substring(1);
      if (excluded.isNotEmpty && postTags.contains(excluded)) return false;
    } else if (!postTags.contains(token)) {
      return false;
    }
  }
  return true;
}

/// Pre-parsed matcher for a collection of followed-tag rules so scanning
/// thousands of cached posts avoids repeated regex/normalization allocations.
class CompiledFollowedTagMatcher {
  CompiledFollowedTagMatcher._(this.singleTags, this._combinedRules);

  factory CompiledFollowedTagMatcher.fromRules(Iterable<String> rules) {
    final singleTags = <String>{};
    final combinedRules = <_CompiledCombinedRule>[];
    final seenComplex = <String>{};

    for (final raw in rules) {
      final normalized = normalizeFollowedTagRule(raw);
      if (normalized.isEmpty) continue;
      if (!normalized.contains(' ') && !normalized.startsWith('-')) {
        singleTags.add(normalized);
      } else if (seenComplex.add(normalized)) {
        final required = <String>[];
        final excluded = <String>[];
        for (final token in normalized.split(' ')) {
          if (token.startsWith('-')) {
            final ex = token.substring(1);
            if (ex.isNotEmpty) excluded.add(ex);
          } else if (token.isNotEmpty) {
            required.add(token);
          }
        }
        combinedRules.add(
          _CompiledCombinedRule(
            rule: normalized,
            required: required,
            excluded: excluded,
          ),
        );
      }
    }

    return CompiledFollowedTagMatcher._(singleTags, combinedRules);
  }

  /// Single positive tag rules for O(1) membership lookup.
  final Set<String> singleTags;

  /// Pre-split multi-token or negated rules.
  final List<_CompiledCombinedRule> _combinedRules;

  bool get isEmpty => singleTags.isEmpty && _combinedRules.isEmpty;

  /// Returns `true` if [postTags] (lowercased) matches any compiled rule.
  bool matches(Set<String> postTags) {
    if (singleTags.isNotEmpty) {
      if (postTags.length <= singleTags.length) {
        for (final tag in postTags) {
          if (singleTags.contains(tag)) return true;
        }
      } else {
        for (final tag in singleTags) {
          if (postTags.contains(tag)) return true;
        }
      }
    }
    for (final rule in _combinedRules) {
      if (rule.matches(postTags)) return true;
    }
    return false;
  }

  /// Returns the first matching rule string for [postTags], or `null`.
  String? firstMatchingRule(Set<String> postTags) {
    if (singleTags.isNotEmpty) {
      for (final tag in singleTags) {
        if (postTags.contains(tag)) return tag;
      }
    }
    for (final rule in _combinedRules) {
      if (rule.matches(postTags)) return rule.rule;
    }
    return null;
  }
}

class _CompiledCombinedRule {
  const _CompiledCombinedRule({
    required this.rule,
    required this.required,
    required this.excluded,
  });

  final String rule;
  final List<String> required;
  final List<String> excluded;

  bool matches(Set<String> postTags) {
    for (final ex in excluded) {
      if (postTags.contains(ex)) return false;
    }
    for (final req in required) {
      if (!postTags.contains(req)) return false;
    }
    return true;
  }
}

/// Formats a background sync interval in minutes into a concise label.
String formatSyncIntervalLabel(int? minutes) {
  if (minutes == null || minutes <= 0) return 'Off';
  if (minutes == 60) return '60 min';
  if (minutes < 60) return '$minutes min';
  if (minutes == 1440) return '1 day';
  if (minutes % 1440 == 0) {
    final days = minutes ~/ 1440;
    return days == 1 ? '1 day' : '$days days';
  }
  if (minutes % 60 == 0) {
    final hours = minutes ~/ 60;
    return hours == 1 ? '1 hour' : '$hours hours';
  }
  final hours = minutes ~/ 60;
  final rem = minutes % 60;
  return '${hours}h ${rem}m';
}

/// A tag followed by the user either on the e621 server or locally.
@immutable
class FollowedTag {
  const FollowedTag({
    required this.name,
    this.category = 0,
    this.subscriptionId,
    this.createdAt,
  });

  final String name;
  final int category;

  /// Server `/tag_subscriptions/{id}` identifier when synced to e621.
  final int? subscriptionId;
  final DateTime? createdAt;

  PostTagCategory get tagCategory => PostTagCategory.fromApiId(category);

  FollowedTag copyWith({
    String? name,
    int? category,
    int? subscriptionId,
    bool clearSubscriptionId = false,
    DateTime? createdAt,
  }) {
    return FollowedTag(
      name: name ?? this.name,
      category: category ?? this.category,
      subscriptionId: clearSubscriptionId
          ? null
          : (subscriptionId ?? this.subscriptionId),
      createdAt: createdAt ?? this.createdAt,
    );
  }

  /// Parses an entry from `GET /tag_subscriptions.json` or `POST /tag_subscriptions.json`.
  factory FollowedTag.fromSubscriptionJson(Map<String, dynamic> json) {
    final rawName =
        (json['tag_name'] as String?) ?? (json['name'] as String?) ?? '';
    final rawCreated = json['created_at'];
    return FollowedTag(
      name: normalizeFollowedTagName(rawName),
      category: (json['category'] as num?)?.toInt() ?? 0,
      subscriptionId: (json['id'] as num?)?.toInt(),
      createdAt: rawCreated is String ? DateTime.tryParse(rawCreated) : null,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is FollowedTag &&
        other.name == name &&
        other.category == category &&
        other.subscriptionId == subscriptionId;
  }

  @override
  int get hashCode => Object.hash(name, category, subscriptionId);
}

/// One skipped tag returned by `POST /tag_subscriptions.json`.
@immutable
class TagSubscriptionSkipped {
  const TagSubscriptionSkipped({required this.name, required this.reason});

  final String name;
  final String reason;

  factory TagSubscriptionSkipped.fromJson(Map<String, dynamic> json) {
    return TagSubscriptionSkipped(
      name: (json['name'] as String?) ?? '',
      reason: (json['reason'] as String?) ?? 'skipped',
    );
  }
}

/// Response payload from `POST /tag_subscriptions.json`.
@immutable
class TagSubscriptionCreateResult {
  const TagSubscriptionCreateResult({
    required this.added,
    required this.skipped,
  });

  final List<FollowedTag> added;
  final List<TagSubscriptionSkipped> skipped;

  factory TagSubscriptionCreateResult.fromJson(Map<String, dynamic> json) {
    final added = <FollowedTag>[];
    final rawAdded = json['added'];
    if (rawAdded is List) {
      for (final item in rawAdded) {
        if (item is Map<String, dynamic>) {
          added.add(FollowedTag.fromSubscriptionJson(item));
        } else if (item is Map) {
          added.add(
            FollowedTag.fromSubscriptionJson(Map<String, dynamic>.from(item)),
          );
        }
      }
    }

    final skipped = <TagSubscriptionSkipped>[];
    final rawSkipped = json['skipped'];
    if (rawSkipped is List) {
      for (final item in rawSkipped) {
        if (item is Map<String, dynamic>) {
          skipped.add(TagSubscriptionSkipped.fromJson(item));
        } else if (item is Map) {
          skipped.add(
            TagSubscriptionSkipped.fromJson(Map<String, dynamic>.from(item)),
          );
        }
      }
    }

    return TagSubscriptionCreateResult(added: added, skipped: skipped);
  }
}

/// Extended post payload fetched during followed-tag sync so artist counts and
/// local tag filtering work without per-post `/posts/{id}.json` calls.
@immutable
class SyncedPost {
  const SyncedPost({
    required this.summary,
    required this.artists,
    required this.allTags,
  });

  final PostSummary summary;
  final List<String> artists;
  final List<String> allTags;

  /// Serializes [PostSummary] back to a compact JSON map for SQLite storage.
  static Map<String, dynamic> summaryToJson(PostSummary summary) => {
    'id': summary.id,
    'file_ext': summary.fileExt,
    'width': summary.width,
    'height': summary.height,
    'duration': summary.duration,
    'preview_url': summary.previewUrl,
    'preview_webp': summary.previewWebp,
    'sample_url': summary.sampleUrl,
    'file_url': summary.fileUrl,
    'score': summary.score,
    'fav_count': summary.favCount,
    'is_favorited': summary.isFavorited,
    'rating': summary.rating,
    'is_pending': summary.isPending,
  };

  /// Parses an extended post object from `GET /posts.json?mode=extended`.
  factory SyncedPost.fromExtendedJson(Map<String, dynamic> json) {
    final summary = PostSummary.fromJson(json);
    final rawTags = json['tags'];
    final artists = <String>[];
    final allTags = <String>{};

    if (rawTags is Map) {
      final rawArtist = rawTags['artist'];
      if (rawArtist is List) {
        for (final entry in rawArtist) {
          if (entry is String && entry.trim().isNotEmpty) {
            final clean = entry.trim().toLowerCase();
            artists.add(clean);
            allTags.add(clean);
          }
        }
      }
      for (final value in rawTags.values) {
        if (value is List) {
          for (final entry in value) {
            if (entry is String && entry.trim().isNotEmpty) {
              allTags.add(entry.trim().toLowerCase());
            }
          }
        }
      }
    }

    return SyncedPost(
      summary: summary,
      artists: artists,
      allTags: allTags.toList()..sort(),
    );
  }

  /// Parses either a bare list `[...]` or legacy `{"posts": [...]}`.
  static List<SyncedPost> parseExtendedList(dynamic data) {
    final List<dynamic> rawItems;
    if (data is List) {
      rawItems = data;
    } else if (data is Map && data['posts'] is List) {
      rawItems = data['posts'] as List<dynamic>;
    } else if (data is Map && data['post'] is Map) {
      rawItems = [data['post']];
    } else if (data is Map && data['id'] != null) {
      rawItems = [data];
    } else {
      return const [];
    }

    final result = <SyncedPost>[];
    for (final item in rawItems) {
      if (item is Map<String, dynamic>) {
        result.add(SyncedPost.fromExtendedJson(item));
      } else if (item is Map) {
        result.add(
          SyncedPost.fromExtendedJson(Map<String, dynamic>.from(item)),
        );
      }
    }
    return result;
  }
}

/// Live progress snapshot emitted while syncing followed tags.
@immutable
class FollowedTagsSyncProgress {
  const FollowedTagsSyncProgress({
    this.isSyncing = false,
    this.completed = 0,
    this.total = 0,
    this.statusLabel = '',
  });

  final bool isSyncing;
  final int completed;
  final int total;
  final String statusLabel;

  double? get fraction =>
      (total > 0 && completed >= 0) ? (completed / total).clamp(0.0, 1.0) : null;
}

/// Result returned when a foreground or background followed-tags sync finishes.
@immutable
class FollowedTagsSyncResult {
  const FollowedTagsSyncResult({
    required this.newPostCount,
    required this.artistPostCounts,
    required this.syncedAt,
    this.errorMessage,
    this.cancelled = false,
  });

  final int newPostCount;

  /// Ordered map of `artistName -> newPostCount` (highest count first, then A–Z).
  final Map<String, int> artistPostCounts;
  final DateTime syncedAt;
  final String? errorMessage;
  final bool cancelled;

  bool get isSuccess => errorMessage == null && !cancelled;

  /// Human-readable single-line summary like `artist_a (3), artist_b (1)`.
  String formatArtistSummary({int maxEntries = 6}) {
    if (artistPostCounts.isEmpty) return '';
    final entries = artistPostCounts.entries.toList();
    final shown = entries
        .take(maxEntries)
        .map((e) => '${e.key} (${e.value})')
        .join(', ');
    if (entries.length > maxEntries) {
      return '$shown +${entries.length - maxEntries} more';
    }
    return shown;
  }
}

/// Outcome of a single follow/unfollow action for snackbar feedback.
@immutable
class FollowActionFeedback {
  const FollowActionFeedback({
    required this.succeeded,
    required this.message,
  });

  final bool succeeded;
  final String message;
}

/// Tallies how many new posts each artist uploaded in [newPosts].
///
/// Uses each post's `artists` tags when present; if a post has no artist tag,
/// falls back to the first matching tag in [followedTags], or `'unknown_artist'`.
/// Returns an insertion-ordered map sorted by count descending, then name A–Z.
Map<String, int> tallyArtistPostCounts(
  Iterable<SyncedPost> newPosts, {
  Set<String> followedTags = const {},
}) {
  final counts = <String, int>{};
  final seenIds = <int>{};
  final matcher = followedTags.isEmpty
      ? null
      : CompiledFollowedTagMatcher.fromRules(followedTags);

  for (final post in newPosts) {
    if (!seenIds.add(post.summary.id)) continue;

    final usableArtists = post.artists
        .where(
          (a) =>
              a.isNotEmpty &&
              a != 'conditional_dnp' &&
              a != 'sound_warning' &&
              a != 'epilepsy_warning' &&
              a != 'avoid_posting',
        )
        .toList();

    if (usableArtists.isNotEmpty) {
      for (final artist in usableArtists.toSet()) {
        counts[artist] = (counts[artist] ?? 0) + 1;
      }
      continue;
    }

    String? matchedFollowed;
    if (matcher != null && !matcher.isEmpty) {
      final postTagSet = post.allTags.map((t) => t.toLowerCase()).toSet();
      matchedFollowed = matcher.firstMatchingRule(postTagSet);
    }
    final fallbackKey = matchedFollowed ?? 'unknown_artist';
    counts[fallbackKey] = (counts[fallbackKey] ?? 0) + 1;
  }

  final sortedEntries = counts.entries.toList()
    ..sort((a, b) {
      final byCount = b.value.compareTo(a.value);
      if (byCount != 0) return byCount;
      return a.key.compareTo(b.key);
    });

  return {for (final entry in sortedEntries) entry.key: entry.value};
}

/// Pure helpers for mutating whitespace-separated e621 search queries from the
/// Post Viewer long-press tag menu.
abstract final class SearchQueryTagEditor {
  static List<String> _tokenize(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    return trimmed
        .split(_whitespaceRe)
        .where((token) => token.isNotEmpty)
        .toList();
  }

  /// Returns `true` when [query] already contains [tag] as a positive token.
  static bool containsTag(String query, String tag) {
    final target = normalizeFollowedTagName(tag);
    if (target.isEmpty) return false;
    return _tokenize(query).any((t) => t.toLowerCase() == target);
  }

  /// Returns `true` when [query] already contains `-[tag]`.
  static bool containsExcludedTag(String query, String tag) {
    final target = '-${normalizeFollowedTagName(tag)}';
    if (target == '-') return false;
    return _tokenize(query).any((t) => t.toLowerCase() == target);
  }

  /// Adds [tag] to [query], removing any conflicting `-[tag]` exclusion first.
  static String addTag(String query, String tag) {
    final clean = normalizeFollowedTagName(tag);
    if (clean.isEmpty) return query.trim();
    final tokens = _tokenize(query)
        .where((t) => t.toLowerCase() != '-$clean')
        .toList();
    if (!tokens.any((t) => t.toLowerCase() == clean)) {
      tokens.add(clean);
    }
    return tokens.join(' ');
  }

  /// Removes positive [tag] from [query].
  static String removeTag(String query, String tag) {
    final clean = normalizeFollowedTagName(tag);
    if (clean.isEmpty) return query.trim();
    final tokens = _tokenize(query)
        .where((t) => t.toLowerCase() != clean)
        .toList();
    return tokens.join(' ');
  }

  /// Adds `-[tag]` to [query], removing any conflicting positive [tag] first.
  static String excludeTag(String query, String tag) {
    final clean = normalizeFollowedTagName(tag);
    if (clean.isEmpty) return query.trim();
    final tokens = _tokenize(query)
        .where((t) => t.toLowerCase() != clean)
        .toList();
    if (!tokens.any((t) => t.toLowerCase() == '-$clean')) {
      tokens.add('-$clean');
    }
    return tokens.join(' ');
  }

  /// Removes `-[tag]` from [query].
  static String removeExcludedTag(String query, String tag) {
    final clean = normalizeFollowedTagName(tag);
    if (clean.isEmpty) return query.trim();
    final tokens = _tokenize(query)
        .where((t) => t.toLowerCase() != '-$clean')
        .toList();
    return tokens.join(' ');
  }
}
