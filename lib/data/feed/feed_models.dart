import 'package:flutter/foundation.dart';

import '../accounts/site_account.dart';
import '../posts/post_detail.dart';
import '../posts/post_summary.dart';

/// Returns `true` when [account] points to e926.net (SFW-only mirror).
bool isSafeOnlyHost(SiteAccount account) {
  final host = account.displayHost.trim().toLowerCase();
  return host == 'e926.net' || host.endsWith('.e926.net');
}

/// Implicit and explicit user interaction types persisted by [UserSignalStore].
enum UserSignalType {
  viewerOpen('viewer_open'),
  favorite('favorite'),
  unfavorite('unfavorite'),
  upvote('upvote'),
  downvote('downvote'),
  clearVote('clear_vote'),
  download('download'),
  searchQuery('search_query'),
  feedDismiss('feed_dismiss'),
  feedImpression('feed_impression');

  const UserSignalType(this.storageValue);

  final String storageValue;

  static UserSignalType? fromStorage(String raw) {
    for (final value in UserSignalType.values) {
      if (value.storageValue == raw) {
        return value;
      }
    }
    return null;
  }
}

/// A single timestamped interaction event recorded for a [SiteAccount].
@immutable
class UserSignalEvent {
  UserSignalEvent({
    this.id,
    required this.accountId,
    required this.type,
    this.postId,
    List<String> tags = const [],
    this.queryText,
    required DateTime createdAt,
  }) : tags = List.unmodifiable(tags),
       createdAt = createdAt.toUtc();

  final int? id;
  final String accountId;
  final UserSignalType type;
  final int? postId;
  final List<String> tags;
  final String? queryText;
  final DateTime createdAt;
}

/// Top ranked tag from a user's personalized [FeedProfile].
@immutable
class FeedTopTag {
  const FeedTopTag({
    required this.name,
    required this.weight,
    required this.category,
    this.source,
  });

  final String name;
  final double weight;
  final PostTagCategory category;
  final String? source;

  String get displayName => name.replaceAll('_', ' ');
}

/// Paginated response returned by [FeedEngine.fetchFeedPage].
@immutable
class FeedPageResult {
  FeedPageResult({
    required List<PostSummary> posts,
    required this.hasMore,
    required List<FeedTopTag> activeTasteTags,
    Map<int, List<String>> reasonTagsByPostId = const {},
    required this.isColdStart,
  }) : posts = List<PostSummary>.unmodifiable(posts),
       activeTasteTags = List<FeedTopTag>.unmodifiable(activeTasteTags),
       reasonTagsByPostId = Map<int, List<String>>.unmodifiable({
         for (final entry in reasonTagsByPostId.entries)
           entry.key: List<String>.unmodifiable(entry.value),
       });

  final List<PostSummary> posts;
  final bool hasMore;
  final List<FeedTopTag> activeTasteTags;
  final Map<int, List<String>> reasonTagsByPostId;
  final bool isColdStart;
}

/// Weighted co-occurring tag pair (bigram) extracted from positive signals.
@immutable
class FeedTagPair {
  const FeedTagPair({
    required this.first,
    required this.second,
    required this.weight,
  });

  final String first;
  final String second;
  final double weight;

  /// Canonical unordered lookup key matching [FeedProfile.tagPairWeights].
  String get key => canonicalKey(first, second);

  static String canonicalKey(String a, String b) =>
      a.compareTo(b) <= 0 ? '$a|$b' : '$b|$a';
}

/// Computed per-account taste profile combining local signals, history,
/// followed tags, optional signed-in hydration, and blacklist exclusions.
@immutable
class FeedProfile {
  FeedProfile({
    required this.accountId,
    required List<FeedTopTag> topTags,
    required Map<String, double> tagWeights,
    required Map<String, PostTagCategory> tagCategories,
    required Map<String, Map<String, double>> cooccurrence,
    required Set<String> negativeTags,
    required this.positivePostCount,
    required this.isColdStart,
    this.safeModeEnabled = false,
    List<String> followedSingleTags = const [],
    List<String> combinedFollowedRules = const [],
    Map<String, double> favoriteTagWeights = const {},
    Set<int> favoritePostIds = const {},
    Set<int> downvotedPostIds = const {},
    List<int> positiveSeedPostIds = const [],
    List<FeedTagPair> topTagPairs = const [],
    Map<String, double> tagPairWeights = const {},
    Map<String, double> artistWeights = const {},
    Map<String, double> negativeTagWeights = const {},
    this.builtAt,
  }) : topTags = List<FeedTopTag>.unmodifiable(topTags),
       tagWeights = Map<String, double>.unmodifiable(tagWeights),
       tagCategories = Map<String, PostTagCategory>.unmodifiable(tagCategories),
       cooccurrence = Map<String, Map<String, double>>.unmodifiable({
         for (final entry in cooccurrence.entries)
           entry.key: Map<String, double>.unmodifiable(entry.value),
       }),
       negativeTags = Set<String>.unmodifiable(negativeTags),
       followedSingleTags = List<String>.unmodifiable(followedSingleTags),
       combinedFollowedRules = List<String>.unmodifiable(combinedFollowedRules),
       favoriteTagWeights = Map<String, double>.unmodifiable(
         favoriteTagWeights,
       ),
       favoritePostIds = Set<int>.unmodifiable(favoritePostIds),
       downvotedPostIds = Set<int>.unmodifiable(downvotedPostIds),
       positiveSeedPostIds = List<int>.unmodifiable(positiveSeedPostIds),
       topTagPairs = List<FeedTagPair>.unmodifiable(topTagPairs),
       tagPairWeights = Map<String, double>.unmodifiable(tagPairWeights),
       artistWeights = Map<String, double>.unmodifiable(artistWeights),
       negativeTagWeights = Map<String, double>.unmodifiable(
         negativeTagWeights,
       );

  final String accountId;
  final List<FeedTopTag> topTags;
  final Map<String, double> tagWeights;
  final Map<String, PostTagCategory> tagCategories;
  final Map<String, Map<String, double>> cooccurrence;
  final Set<String> negativeTags;
  final int positivePostCount;
  final bool isColdStart;
  final bool safeModeEnabled;
  final List<String> followedSingleTags;
  final List<String> combinedFollowedRules;
  final Map<String, double> favoriteTagWeights;
  final Set<int> favoritePostIds;
  final Set<int> downvotedPostIds;
  final List<int> positiveSeedPostIds;
  final List<FeedTagPair> topTagPairs;
  final Map<String, double> tagPairWeights;
  final Map<String, double> artistWeights;
  final Map<String, double> negativeTagWeights;
  final DateTime? builtAt;
}

/// Candidate retrieval arm categories planned by [FeedQueryPlanner].
enum FeedArmKind {
  coreQuality,
  coreFresh,
  expansion,
  cooccurringPair,
  freshArtistDiscovery,
  exploration,
  coldHot,
  coldRandom,
}

/// Beta-Bernoulli / UCB1 arm reward statistics persisted per account.
@immutable
class ArmRewardStats {
  const ArmRewardStats({
    required this.armKind,
    this.alpha = 2.0,
    this.beta = 4.0,
    this.impressions = 0,
    this.rewards = 0.0,
  });

  final FeedArmKind armKind;
  final double alpha;
  final double beta;
  final int impressions;
  final double rewards;

  double get meanRate => (alpha + beta) > 0 ? alpha / (alpha + beta) : 0.33;

  /// Variance of Beta(alpha, beta) for Thompson-style exploration scaling.
  double get betaVariance {
    final sum = alpha + beta;
    if (sum <= 0) return 0.05;
    return (alpha * beta) / (sum * sum * (sum + 1.0));
  }
}

/// Single `GET /posts.json` retrieval specification within a [FeedQueryPlan].
@immutable
class PlannedFeedArm {
  const PlannedFeedArm({
    required this.kind,
    required this.tagsParam,
    required this.apiPage,
    required this.limit,
    this.armBoost = 0.0,
  });

  final FeedArmKind kind;
  final String tagsParam;
  final int apiPage;
  final int limit;
  final double armBoost;
}

/// Multi-arm API retrieval plan for one Feed page refresh (`<= 4` API calls).
@immutable
class FeedQueryPlan {
  FeedQueryPlan({
    required List<PlannedFeedArm> arms,
    required this.useSimilarTagsEndpoint,
    this.similarSeedPostId,
    required this.includePopularEndpoint,
    required this.isColdStart,
    this.hasUnqueriedFollowedRules = false,
    this.randSeed,
  }) : arms = List.unmodifiable(arms);

  final List<PlannedFeedArm> arms;
  final bool useSimilarTagsEndpoint;
  final int? similarSeedPostId;
  final bool includePopularEndpoint;
  final bool isColdStart;

  /// Another combined followed rule will receive its first query on a later page.
  final bool hasUnqueriedFollowedRules;
  final int? randSeed;
}
