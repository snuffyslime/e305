import '../posts/post_detail.dart';
import '../posts/post_summary.dart';

/// Numeric comparison / range predicate supporting e621 syntax:
/// `100`, `=100`, `>100`, `>=100`, `<100`, `<=100`, `50..100`, `50..`, `..100`,
/// and comma-separated exact lists (`100,200,300`).
class NumericPredicate {
  const NumericPredicate._({
    this.exactValues,
    this.min,
    this.minInclusive = true,
    this.max,
    this.maxInclusive = true,
  });

  final List<double>? exactValues;
  final double? min;
  final bool minInclusive;
  final double? max;
  final bool maxInclusive;

  /// Parses a numeric predicate string (optionally scaling units via [parseValue]).
  static NumericPredicate? tryParse(
    String raw, {
    double? Function(String token)? parseValue,
  }) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final parser = parseValue ?? double.tryParse;

    if (trimmed.contains('..')) {
      final parts = trimmed.split('..');
      if (parts.length != 2) return null;
      final leftRaw = parts[0].trim();
      final rightRaw = parts[1].trim();
      if (leftRaw.isEmpty && rightRaw.isEmpty) return null;
      final minVal = leftRaw.isEmpty ? null : parser(leftRaw);
      final maxVal = rightRaw.isEmpty ? null : parser(rightRaw);
      if (leftRaw.isNotEmpty && minVal == null) return null;
      if (rightRaw.isNotEmpty && maxVal == null) return null;
      return NumericPredicate._(
        min: minVal,
        minInclusive: true,
        max: maxVal,
        maxInclusive: true,
      );
    }

    if (trimmed.startsWith('>=')) {
      final val = parser(trimmed.substring(2).trim());
      if (val == null) return null;
      return NumericPredicate._(min: val, minInclusive: true);
    }
    if (trimmed.startsWith('>')) {
      final val = parser(trimmed.substring(1).trim());
      if (val == null) return null;
      return NumericPredicate._(min: val, minInclusive: false);
    }
    if (trimmed.startsWith('<=')) {
      final val = parser(trimmed.substring(2).trim());
      if (val == null) return null;
      return NumericPredicate._(max: val, maxInclusive: true);
    }
    if (trimmed.startsWith('<')) {
      final val = parser(trimmed.substring(1).trim());
      if (val == null) return null;
      return NumericPredicate._(max: val, maxInclusive: false);
    }
    if (trimmed.startsWith('=')) {
      final val = parser(trimmed.substring(1).trim());
      if (val == null) return null;
      return NumericPredicate._(exactValues: [val]);
    }

    if (trimmed.contains(',')) {
      final values = <double>[];
      for (final part in trimmed.split(',')) {
        final v = parser(part.trim());
        if (v == null) return null;
        values.add(v);
      }
      if (values.isEmpty) return null;
      return NumericPredicate._(exactValues: List.unmodifiable(values));
    }

    final exact = parser(trimmed);
    if (exact == null) return null;
    return NumericPredicate._(exactValues: [exact]);
  }

  /// Parses byte-size strings such as `500`, `500b`, `200kb`, `5.5mb`, `1gb`.
  static double? parseByteSize(String token) {
    final lower = token.trim().toLowerCase();
    if (lower.isEmpty) return null;
    if (lower.endsWith('gb')) {
      final v = double.tryParse(lower.substring(0, lower.length - 2));
      return v == null ? null : v * 1024 * 1024 * 1024;
    }
    if (lower.endsWith('mb')) {
      final v = double.tryParse(lower.substring(0, lower.length - 2));
      return v == null ? null : v * 1024 * 1024;
    }
    if (lower.endsWith('kb')) {
      final v = double.tryParse(lower.substring(0, lower.length - 2));
      return v == null ? null : v * 1024;
    }
    if (lower.endsWith('b')) {
      return double.tryParse(lower.substring(0, lower.length - 1));
    }
    return double.tryParse(lower);
  }

  bool matches(num value) {
    final v = value.toDouble();
    final exact = exactValues;
    if (exact != null) {
      return exact.any((target) => v == target);
    }
    final lo = min;
    if (lo != null) {
      if (minInclusive ? v < lo : v <= lo) return false;
    }
    final hi = max;
    if (hi != null) {
      if (maxInclusive ? v > hi : v >= hi) return false;
    }
    return true;
  }
}

/// Kind of structured metatag predicate supported by the blacklist engine.
enum BlacklistMetatagKind {
  rating,
  id,
  score,
  favcount,
  fav,
  uploader,
  userId,
  type,
  status,
  pool,
  width,
  height,
  duration,
  fileSize,
  tagCount,
}

/// A single parsed predicate inside a [BlacklistRule] (either a tag/wildcard or
/// a structured metatag such as `rating:e`, `score:<=0`, `type:swf`).
class BlacklistToken {
  BlacklistToken.tag(String value)
    : rawValue = value.toLowerCase(),
      metatagKind = null,
      _stringValue = value.toLowerCase(),
      _numericPredicate = null,
      _intValue = null,
      _wildcardRegex = value.contains('*')
          ? _compileWildcard(value.toLowerCase())
          : null;

  const BlacklistToken._metatag({
    required this.rawValue,
    required BlacklistMetatagKind kind,
    this._stringValue,
    this._numericPredicate,
    this._intValue,
  }) : metatagKind = kind,
       _wildcardRegex = null;

  /// Normalized token text without leading `-` or `~`.
  final String rawValue;

  /// Non-null when this token represents a structured metatag predicate.
  final BlacklistMetatagKind? metatagKind;

  final String? _stringValue;
  final NumericPredicate? _numericPredicate;
  final int? _intValue;
  final RegExp? _wildcardRegex;

  bool get isMetatag => metatagKind != null;
  bool get isWildcard => _wildcardRegex != null;

  /// `true` when evaluating this token requires full `mode=extended` post
  /// detail metadata (`tags`, `uploader`, `pool`, `filesize`, `tagcount`, or
  /// `status:flagged`/`deleted`).
  bool get requiresPostDetail {
    final kind = metatagKind;
    if (kind == null) return true;
    return switch (kind) {
      BlacklistMetatagKind.uploader ||
      BlacklistMetatagKind.userId ||
      BlacklistMetatagKind.pool ||
      BlacklistMetatagKind.fileSize ||
      BlacklistMetatagKind.tagCount => true,
      BlacklistMetatagKind.status =>
        _stringValue != 'pending' &&
            _stringValue != 'active' &&
            _stringValue != 'any',
      _ => false,
    };
  }

  static final RegExp _multiWildcardRe = RegExp(r'\*+');

  static RegExp _compileWildcard(String pattern) {
    final collapsed = pattern.replaceAll(_multiWildcardRe, '*');
    final escaped = collapsed.split('*').map(RegExp.escape).join('.*');
    return RegExp('^$escaped\$', caseSensitive: false);
  }

  /// Parses [rawToken] (already stripped of leading `-` or `~`) into either a
  /// structured metatag predicate or a plain/wildcard tag token.
  static BlacklistToken parse(String rawToken) {
    final colonIndex = rawToken.indexOf(':');
    if (colonIndex > 0 && colonIndex < rawToken.length - 1) {
      final key = rawToken.substring(0, colonIndex).toLowerCase();
      final value = rawToken.substring(colonIndex + 1);
      final metatag = _tryParseMetatag(rawToken, key, value);
      if (metatag != null) return metatag;
    }
    return BlacklistToken.tag(rawToken);
  }

  static BlacklistToken? _tryParseMetatag(
    String rawToken,
    String key,
    String value,
  ) {
    final lowerValue = value.toLowerCase();
    switch (key) {
      case 'rating':
        final normalized = switch (lowerValue) {
          's' || 'safe' => 's',
          'q' || 'questionable' => 'q',
          'e' || 'explicit' => 'e',
          _ => null,
        };
        if (normalized == null) return null;
        return BlacklistToken._metatag(
          rawValue: rawToken,
          kind: BlacklistMetatagKind.rating,
          stringValue: normalized,
        );
      case 'id':
        final pred = NumericPredicate.tryParse(value);
        if (pred == null) return null;
        return BlacklistToken._metatag(
          rawValue: rawToken,
          kind: BlacklistMetatagKind.id,
          numericPredicate: pred,
        );
      case 'score':
        final pred = NumericPredicate.tryParse(value);
        if (pred == null) return null;
        return BlacklistToken._metatag(
          rawValue: rawToken,
          kind: BlacklistMetatagKind.score,
          numericPredicate: pred,
        );
      case 'favcount':
        final pred = NumericPredicate.tryParse(value);
        if (pred == null) return null;
        return BlacklistToken._metatag(
          rawValue: rawToken,
          kind: BlacklistMetatagKind.favcount,
          numericPredicate: pred,
        );
      case 'fav':
        if (lowerValue != 'me') return null;
        return BlacklistToken._metatag(
          rawValue: rawToken,
          kind: BlacklistMetatagKind.fav,
          stringValue: 'me',
        );
      case 'user':
      case 'uploader':
      case 'username':
        if (lowerValue.isEmpty) return null;
        if (lowerValue.startsWith('!')) {
          final id = int.tryParse(lowerValue.substring(1));
          if (id != null) {
            return BlacklistToken._metatag(
              rawValue: rawToken,
              kind: BlacklistMetatagKind.uploader,
              intValue: id,
            );
          }
        }
        return BlacklistToken._metatag(
          rawValue: rawToken,
          kind: BlacklistMetatagKind.uploader,
          stringValue: lowerValue,
        );
      case 'userid':
        final pred = NumericPredicate.tryParse(value);
        if (pred == null) return null;
        return BlacklistToken._metatag(
          rawValue: rawToken,
          kind: BlacklistMetatagKind.userId,
          numericPredicate: pred,
        );
      case 'type':
        if (lowerValue.isEmpty) return null;
        final normalizedExt = lowerValue == 'jpeg' ? 'jpg' : lowerValue;
        return BlacklistToken._metatag(
          rawValue: rawToken,
          kind: BlacklistMetatagKind.type,
          stringValue: normalizedExt,
        );
      case 'status':
        if (lowerValue != 'pending' &&
            lowerValue != 'flagged' &&
            lowerValue != 'deleted' &&
            lowerValue != 'active' &&
            lowerValue != 'any') {
          return null;
        }
        return BlacklistToken._metatag(
          rawValue: rawToken,
          kind: BlacklistMetatagKind.status,
          stringValue: lowerValue,
        );
      case 'pool':
        if (lowerValue == 'any' || lowerValue == 'none') {
          return BlacklistToken._metatag(
            rawValue: rawToken,
            kind: BlacklistMetatagKind.pool,
            stringValue: lowerValue,
          );
        }
        final poolId = int.tryParse(lowerValue);
        if (poolId == null) return null;
        return BlacklistToken._metatag(
          rawValue: rawToken,
          kind: BlacklistMetatagKind.pool,
          intValue: poolId,
        );
      case 'width':
        final pred = NumericPredicate.tryParse(value);
        if (pred == null) return null;
        return BlacklistToken._metatag(
          rawValue: rawToken,
          kind: BlacklistMetatagKind.width,
          numericPredicate: pred,
        );
      case 'height':
        final pred = NumericPredicate.tryParse(value);
        if (pred == null) return null;
        return BlacklistToken._metatag(
          rawValue: rawToken,
          kind: BlacklistMetatagKind.height,
          numericPredicate: pred,
        );
      case 'duration':
        final pred = NumericPredicate.tryParse(value);
        if (pred == null) return null;
        return BlacklistToken._metatag(
          rawValue: rawToken,
          kind: BlacklistMetatagKind.duration,
          numericPredicate: pred,
        );
      case 'filesize':
        final pred = NumericPredicate.tryParse(
          value,
          parseValue: NumericPredicate.parseByteSize,
        );
        if (pred == null) return null;
        return BlacklistToken._metatag(
          rawValue: rawToken,
          kind: BlacklistMetatagKind.fileSize,
          numericPredicate: pred,
        );
      case 'tagcount':
        final pred = NumericPredicate.tryParse(value);
        if (pred == null) return null;
        return BlacklistToken._metatag(
          rawValue: rawToken,
          kind: BlacklistMetatagKind.tagCount,
          numericPredicate: pred,
        );
      default:
        return null;
    }
  }

  bool _matches(_PostMatchContext ctx) {
    final kind = metatagKind;
    if (kind == null) {
      final regex = _wildcardRegex;
      if (regex != null) {
        return ctx.tags.any(regex.hasMatch);
      }
      return ctx.tags.contains(_stringValue);
    }

    switch (kind) {
      case BlacklistMetatagKind.rating:
        return ctx.normalizedRating == _stringValue;
      case BlacklistMetatagKind.id:
        return _numericPredicate!.matches(ctx.post.id);
      case BlacklistMetatagKind.score:
        return _numericPredicate!.matches(ctx.post.score);
      case BlacklistMetatagKind.favcount:
        return _numericPredicate!.matches(ctx.post.favCount);
      case BlacklistMetatagKind.fav:
        return ctx.post.isFavorited;
      case BlacklistMetatagKind.uploader:
        final detail = ctx.detail;
        if (detail == null) return false;
        if (_intValue != null) {
          return detail.uploaderId == _intValue;
        }
        final uploader = detail.uploaderName?.trim().toLowerCase();
        return uploader != null && uploader == _stringValue;
      case BlacklistMetatagKind.userId:
        final uploaderId = ctx.detail?.uploaderId;
        if (uploaderId == null) return false;
        return _numericPredicate!.matches(uploaderId);
      case BlacklistMetatagKind.type:
        return ctx.normalizedFileExt == _stringValue;
      case BlacklistMetatagKind.status:
        final detail = ctx.detail;
        final isPending = detail?.isPending ?? ctx.post.isPending;
        final isFlagged = detail?.isFlagged ?? false;
        final isDeleted = detail?.isDeleted ?? false;
        return switch (_stringValue) {
          'pending' => isPending,
          'flagged' => isFlagged,
          'deleted' => isDeleted,
          'active' => !isPending && !isDeleted,
          'any' => true,
          _ => false,
        };
      case BlacklistMetatagKind.pool:
        final poolIds = ctx.detail?.poolIds;
        if (poolIds == null) return false;
        if (_intValue != null) {
          return poolIds.contains(_intValue);
        }
        if (_stringValue == 'any') return poolIds.isNotEmpty;
        if (_stringValue == 'none') return poolIds.isEmpty;
        return false;
      case BlacklistMetatagKind.width:
        return _numericPredicate!.matches(ctx.post.width);
      case BlacklistMetatagKind.height:
        return _numericPredicate!.matches(ctx.post.height);
      case BlacklistMetatagKind.duration:
        final duration = ctx.post.duration;
        if (duration == null) return false;
        return _numericPredicate!.matches(duration);
      case BlacklistMetatagKind.fileSize:
        final size = ctx.detail?.fileSize ?? 0;
        if (size <= 0) return false;
        return _numericPredicate!.matches(size);
      case BlacklistMetatagKind.tagCount:
        if (ctx.detail == null) return false;
        return _numericPredicate!.matches(ctx.tags.length);
    }
  }
}

/// One parsed non-empty, non-comment line from an e621 blacklist.
class BlacklistRule {
  BlacklistRule({
    required this.rawLine,
    required List<BlacklistToken> requiredTokens,
    required List<BlacklistToken> excludedTokens,
    required List<BlacklistToken> orTokens,
  }) : requiredTokens = List.unmodifiable(requiredTokens),
       excludedTokens = List.unmodifiable(excludedTokens),
       orTokens = List.unmodifiable(orTokens);

  /// Original trimmed blacklist line text.
  final String rawLine;

  /// All positive (AND) tokens on this line (tags and metatags).
  final List<BlacklistToken> requiredTokens;

  /// All negated (`-`) tokens on this line (none of these may match).
  final List<BlacklistToken> excludedTokens;

  /// All OR (`~`) tokens on this line (at least one must match when non-empty).
  final List<BlacklistToken> orTokens;

  /// Plain/wildcard required tag values on this line.
  List<String> get requiredTags => List.unmodifiable(
    requiredTokens.where((t) => !t.isMetatag).map((t) => t.rawValue),
  );

  /// Plain/wildcard negated tag values on this line.
  List<String> get excludedTags => List.unmodifiable(
    excludedTokens.where((t) => !t.isMetatag).map((t) => t.rawValue),
  );

  /// OR (`~`) token values on this line.
  List<String> get orGroups =>
      List.unmodifiable(orTokens.map((t) => t.rawValue));

  /// Structured metatag predicates present on this line.
  List<BlacklistToken> get metatagPredicates => List.unmodifiable([
    ...requiredTokens.where((t) => t.isMetatag),
    ...excludedTokens.where((t) => t.isMetatag),
    ...orTokens.where((t) => t.isMetatag),
  ]);

  bool get isEmpty =>
      requiredTokens.isEmpty && excludedTokens.isEmpty && orTokens.isEmpty;

  /// `true` when any token on this rule inspects fields only available in
  /// `mode=extended` post payloads.
  bool get requiresPostDetail =>
      requiredTokens.any((t) => t.requiresPostDetail) ||
      excludedTokens.any((t) => t.requiresPostDetail) ||
      orTokens.any((t) => t.requiresPostDetail);

  /// Evaluates whether [post] satisfies this blacklist rule.
  bool matchesPost(PostSummary post) => _matchesContext(_PostMatchContext(post));

  bool _matchesContext(_PostMatchContext ctx) {
    if (isEmpty) return false;
    for (final token in requiredTokens) {
      if (!token._matches(ctx)) return false;
    }
    for (final token in excludedTokens) {
      if (token._matches(ctx)) return false;
    }
    if (orTokens.isNotEmpty) {
      var anyMatched = false;
      for (final token in orTokens) {
        if (token._matches(ctx)) {
          anyMatched = true;
          break;
        }
      }
      if (!anyMatched) return false;
    }
    return true;
  }
}

/// Result of evaluating a page of posts against the user's blacklist rules.
class BlacklistEvaluation {
  const BlacklistEvaluation({
    required this.visiblePosts,
    required this.hiddenPostIds,
    required this.matchedRuleCounts,
    required this.matchedRulesByPostId,
    Map<String, int>? allMatchedRuleCounts,
    Set<int>? allMatchedPostIds,
  }) : allMatchedRuleCounts = allMatchedRuleCounts ?? matchedRuleCounts,
       allMatchedPostIds = allMatchedPostIds ?? hiddenPostIds;

  static const BlacklistEvaluation empty = BlacklistEvaluation(
    visiblePosts: [],
    hiddenPostIds: {},
    matchedRuleCounts: {},
    matchedRulesByPostId: {},
    allMatchedRuleCounts: {},
    allMatchedPostIds: {},
  );

  /// Posts to display in the feed grid.
  ///
  /// In hide mode, posts in [hiddenPostIds] are removed. In blur mode (or when
  /// the blacklist is disabled / rules are temporarily toggled off), those
  /// posts remain in [visiblePosts].
  final List<PostSummary> visiblePosts;

  /// IDs of posts matched by at least one currently active rule.
  final Set<int> hiddenPostIds;

  /// Map of active `rawLine -> number of posts matched` on this page.
  final Map<String, int> matchedRuleCounts;

  /// Map of `postId -> list of active rawLine rules` that matched that post.
  final Map<int, List<String>> matchedRulesByPostId;

  /// Map of every matched rule (both active and temporarily disabled) on this
  /// page (`rawLine -> number of posts matched`), used by the blacklist bar so
  /// temporarily revealed rules stay toggleable.
  final Map<String, int> allMatchedRuleCounts;

  /// IDs of all posts matched by any rule on this page (active or temporarily
  /// disabled).
  final Set<int> allMatchedPostIds;

  int get hiddenCount => hiddenPostIds.length;
  int get totalMatchedCount => allMatchedPostIds.length;
  bool get hasHiddenPosts => hiddenPostIds.isNotEmpty;
  bool get hasAnyMatches => allMatchedPostIds.isNotEmpty;

  bool isPostHidden(int postId) => hiddenPostIds.contains(postId);
}

/// Client-side e621 blacklist parser and post evaluator.
abstract final class BlacklistEngine {
  static final RegExp _whitespacePattern = RegExp(r'\s+');
  static final RegExp _lineBreakPattern = RegExp(r'\r?\n');

  /// Parses raw multi-line blacklist text into structured [BlacklistRule]s.
  ///
  /// Blank lines and lines starting with `#` are ignored. Duplicate identical
  /// rules are deduplicated while preserving their first-seen order.
  static List<BlacklistRule> parseRules(String rawText) {
    if (rawText.trim().isEmpty) return const [];

    final rules = <BlacklistRule>[];
    final seenLines = <String>{};

    for (final line in rawText.split(_lineBreakPattern)) {
      final trimmed = line.trim();
      if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
      if (!seenLines.add(trimmed)) continue;

      final requiredTokens = <BlacklistToken>[];
      final excludedTokens = <BlacklistToken>[];
      final orTokens = <BlacklistToken>[];

      for (final rawPart in trimmed.split(_whitespacePattern)) {
        if (rawPart.isEmpty) continue;
        if (rawPart.startsWith('-')) {
          final body = rawPart.substring(1);
          if (body.isEmpty) continue;
          excludedTokens.add(BlacklistToken.parse(body));
        } else if (rawPart.startsWith('~')) {
          final body = rawPart.substring(1);
          if (body.isEmpty) continue;
          orTokens.add(BlacklistToken.parse(body));
        } else {
          requiredTokens.add(BlacklistToken.parse(rawPart));
        }
      }

      if (requiredTokens.isEmpty &&
          excludedTokens.isEmpty &&
          orTokens.isEmpty) {
        continue;
      }

      rules.add(
        BlacklistRule(
          rawLine: trimmed,
          requiredTokens: requiredTokens,
          excludedTokens: excludedTokens,
          orTokens: orTokens,
        ),
      );
    }

    return List.unmodifiable(rules);
  }

  /// Evaluates [posts] against [rules], respecting [enabled] and any
  /// temporarily disabled [disabledRuleLines].
  ///
  /// Set [keepHiddenInVisible] to `true` for blur mode so hidden posts remain
  /// in [BlacklistEvaluation.visiblePosts] while still appearing in
  /// [BlacklistEvaluation.hiddenPostIds].
  static BlacklistEvaluation evaluatePosts(
    List<PostSummary> posts,
    List<BlacklistRule> rules, {
    Set<String> disabledRuleLines = const {},
    bool enabled = true,
    bool keepHiddenInVisible = false,
  }) {
    if (!enabled || rules.isEmpty || posts.isEmpty) {
      return BlacklistEvaluation(
        visiblePosts: List.unmodifiable(posts),
        hiddenPostIds: const {},
        matchedRuleCounts: const {},
        matchedRulesByPostId: const {},
        allMatchedRuleCounts: const {},
        allMatchedPostIds: const {},
      );
    }

    final hiddenPostIds = <int>{};
    final allMatchedPostIds = <int>{};
    final matchedRuleCounts = <String, int>{};
    final allMatchedRuleCounts = <String, int>{};
    final matchedRulesByPostId = <int, List<String>>{};

    final contexts = <_PostMatchContext>[
      for (final post in posts) _PostMatchContext(post),
    ];

    for (final rule in rules) {
      final isDisabled = disabledRuleLines.contains(rule.rawLine);
      var matchCount = 0;

      for (final ctx in contexts) {
        if (!rule._matchesContext(ctx)) continue;
        matchCount++;
        final postId = ctx.post.id;
        allMatchedPostIds.add(postId);
        if (!isDisabled) {
          hiddenPostIds.add(postId);
          (matchedRulesByPostId[postId] ??= <String>[]).add(rule.rawLine);
        }
      }

      if (matchCount > 0) {
        allMatchedRuleCounts[rule.rawLine] = matchCount;
        if (!isDisabled) {
          matchedRuleCounts[rule.rawLine] = matchCount;
        }
      }
    }

    final visiblePosts = keepHiddenInVisible || hiddenPostIds.isEmpty
        ? List<PostSummary>.unmodifiable(posts)
        : List<PostSummary>.unmodifiable(
            posts.where((p) => !hiddenPostIds.contains(p.id)),
          );

    return BlacklistEvaluation(
      visiblePosts: visiblePosts,
      hiddenPostIds: Set.unmodifiable(hiddenPostIds),
      matchedRuleCounts: Map.unmodifiable(matchedRuleCounts),
      matchedRulesByPostId: Map.unmodifiable({
        for (final entry in matchedRulesByPostId.entries)
          entry.key: List<String>.unmodifiable(entry.value),
      }),
      allMatchedRuleCounts: Map.unmodifiable(allMatchedRuleCounts),
      allMatchedPostIds: Set.unmodifiable(allMatchedPostIds),
    );
  }
}

class _PostMatchContext {
  _PostMatchContext(this.post)
    : detail = post.preloadedDetail,
      normalizedRating = _normalizeRating(post.rating),
      normalizedFileExt = _normalizeExt(post.fileExt),
      tags = _extractTags(post.preloadedDetail);

  final PostSummary post;
  final PostDetail? detail;
  final String normalizedRating;
  final String normalizedFileExt;
  final Set<String> tags;

  static String _normalizeRating(String raw) {
    return switch (raw.trim().toLowerCase()) {
      's' || 'safe' => 's',
      'q' || 'questionable' => 'q',
      'e' || 'explicit' => 'e',
      final other => other,
    };
  }

  static String _normalizeExt(String raw) {
    final lower = raw.trim().toLowerCase();
    return lower == 'jpeg' ? 'jpg' : lower;
  }

  static Set<String> _extractTags(PostDetail? detail) {
    if (detail == null || detail.tagsByCategory.isEmpty) {
      return const <String>{};
    }
    final out = <String>{};
    for (final categoryTags in detail.tagsByCategory.values) {
      for (final tag in categoryTags) {
        final normalized = tag.trim().toLowerCase();
        if (normalized.isNotEmpty) {
          out.add(normalized);
        }
      }
    }
    return out;
  }
}
