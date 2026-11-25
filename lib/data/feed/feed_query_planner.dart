import 'dart:math' as math;

import '../accounts/site_account.dart';
import '../posts/post_detail.dart';
import '../posts/search_filters.dart';
import 'feed_models.dart';
import 'feed_profile.dart';

/// Pure, stateless multi-arm query planner translating a [FeedProfile] into
/// valid e621/e926 `GET /posts.json` and discovery endpoint plans within the
/// 40-tag query cap and `<= 4` API call per-refresh budget.
class FeedQueryPlanner {
  const FeedQueryPlanner();

  static const int maxNumericPage = 750;
  static final RegExp _whitespaceRe = RegExp(r'\s+');

  /// Plans candidate retrieval arms for a single Feed page request.
  FeedQueryPlan plan({
    required FeedProfile profile,
    required SiteAccount account,
    required int page,
    required int limit,
    SearchFilters? filters,
    String? queryFilter,
    int? randSeed,
    int? recentFavoritePostId,
    Map<FeedArmKind, ArmRewardStats>? armStats,
  }) {
    final safePage = math.min(maxNumericPage, math.max(1, page));
    final safeLimit = limit.clamp(10, 100);
    final safeOnly = isSafeOnlyHost(account) || profile.safeModeEnabled;
    final effectiveRandSeed = randSeed ?? (safePage * 7919 + 1337);

    final parsedContext = _ParsedFilterContext.from(
      filters: filters,
      queryFilter: queryFilter,
      safeOnly: safeOnly,
    );

    // Filter eligible positive affinity tags for `( ~t1 ~t2 ... )` OR groups.
    final eligibleAffinity = <String>[];
    for (final tag in profile.topTags) {
      if (tag.category == PostTagCategory.meta ||
          tag.category == PostTagCategory.invalid) {
        continue;
      }
      final name = tag.name.trim().toLowerCase();
      if (!_isEligibleOrGroupTag(name, profile.negativeTags)) continue;
      eligibleAffinity.add(name);
    }

    final rankedFavorites = profile.favoriteTagWeights.entries.toList()
      ..sort((a, b) {
        final byWeight = b.value.compareTo(a.value);
        return byWeight == 0 ? a.key.compareTo(b.key) : byWeight;
      });
    final favoriteSeeds = [
      for (final entry in rankedFavorites)
        if (_isEligibleOrGroupTag(entry.key, profile.negativeTags) &&
            !FeedProfileBuilder.genericTagStoplist.contains(entry.key))
          entry.key,
    ];
    final followedSeeds = [
      for (final tag in profile.followedSingleTags)
        if (_isEligibleOrGroupTag(tag, profile.negativeTags)) tag,
    ];
    final followedRules = profile.combinedFollowedRules;
    final hasProtectedSeeds =
        favoriteSeeds.isNotEmpty ||
        followedSeeds.isNotEmpty ||
        followedRules.isNotEmpty;

    if (!hasProtectedSeeds &&
        (profile.isColdStart || eligibleAffinity.isEmpty)) {
      final warmUpSeeds =
          (profile.isColdStart &&
              profile.positivePostCount >= 1 &&
              eligibleAffinity.isNotEmpty)
          ? eligibleAffinity.take(4).toList(growable: false)
          : const <String>[];
      final arms = <PlannedFeedArm>[
        if (warmUpSeeds.isNotEmpty)
          PlannedFeedArm(
            kind: FeedArmKind.coreQuality,
            tagsParam: _buildBoundedQuery(
              affinityTags: warmUpSeeds,
              context: parsedContext,
              defaultOrder: 'score',
              includeActiveStatus: true,
            ),
            apiPage: safePage,
            limit: math.min(40, safeLimit),
            armBoost: 0.35,
          ),
        PlannedFeedArm(
          kind: FeedArmKind.coldHot,
          tagsParam: _buildBoundedQuery(
            affinityTags: const [],
            context: parsedContext,
            defaultOrder: 'hot',
            includeActiveStatus: true,
          ),
          apiPage: safePage,
          limit: safeLimit,
          armBoost: 0.2,
        ),
        PlannedFeedArm(
          kind: FeedArmKind.coldRandom,
          tagsParam: _buildBoundedQuery(
            affinityTags: const [],
            context: parsedContext,
            defaultOrder: 'random',
            extraTokens: [
              if (parsedContext.customOrder == null &&
                  !parsedContext.hasCustomRandSeed)
                'randseed:$effectiveRandSeed',
            ],
            includeActiveStatus: true,
          ),
          apiPage: safePage,
          limit: safeLimit,
          armBoost: 0.0,
        ),
      ];
      return FeedQueryPlan(
        arms: arms,
        useSimilarTagsEndpoint: false,
        similarSeedPostId: null,
        includePopularEndpoint: safePage == 1,
        isColdStart: true,
        randSeed: effectiveRandSeed,
      );
    }

    // Arm 1: Core Affinity Quality (top 1..6 tags, age:<90d on page 1 when
    //        profile has >= 10 positive posts, order:score).
    final coreQualitySeeds = favoriteSeeds.isEmpty
        ? eligibleAffinity.take(6).toList(growable: false)
        : {
            ...favoriteSeeds.take(4),
            ..._rotateTagSlice(
              favoriteSeeds.skip(4).toList(growable: false),
              page: safePage,
              windowSize: 2,
              stride: 2,
            ),
          }.toList(growable: false);

    // Arm 2: Core Affinity Fresh (rotating up to 8 tags across pages, order:id_desc).
    final coreFreshSeeds = _rotateTagSlice(
      followedSeeds.isEmpty ? eligibleAffinity : followedSeeds,
      page: safePage,
      windowSize: 8,
      stride: 4,
    );
    final useCombinedFollow =
        followedRules.isNotEmpty && (followedSeeds.isEmpty || safePage.isEven);
    final followedPage = followedSeeds.isEmpty ? safePage : safePage ~/ 2;
    final combinedSeedTokens = useCombinedFollow
        ? followedRules[(followedPage - 1) % followedRules.length].split(' ')
        : const <String>[];

    // Candidate Arm 3A: Co-occurring resonant tag-pair arm (AND bigram query).
    final eligiblePairs = <FeedTagPair>[];
    for (final pair in profile.topTagPairs) {
      final a = pair.first.trim().toLowerCase();
      final b = pair.second.trim().toLowerCase();
      if (a == b) continue;
      if (!_isEligibleOrGroupTag(a, profile.negativeTags) ||
          !_isEligibleOrGroupTag(b, profile.negativeTags)) {
        continue;
      }
      final catA = profile.tagCategories[a];
      final catB = profile.tagCategories[b];
      if (catA == PostTagCategory.meta ||
          catA == PostTagCategory.invalid ||
          catB == PostTagCategory.meta ||
          catB == PostTagCategory.invalid) {
        continue;
      }
      eligiblePairs.add(FeedTagPair(first: a, second: b, weight: pair.weight));
      if (eligiblePairs.length >= 8) break;
    }

    // Candidate Arm 3B: Expansion via co-occurring tags (excluding both
    //                   coreQualitySeeds and coreFreshSeeds).
    final excludedFromExpansion = <String>{
      ...coreQualitySeeds,
      ...coreFreshSeeds,
    };
    final cooccurrenceCandidates = <String, double>{};
    for (final seed in eligibleAffinity.take(5)) {
      final neighbors = profile.cooccurrence[seed];
      if (neighbors == null) continue;
      for (final entry in neighbors.entries) {
        final target = entry.key.trim().toLowerCase();
        if (excludedFromExpansion.contains(target)) continue;
        if (!_isEligibleOrGroupTag(target, profile.negativeTags)) continue;
        cooccurrenceCandidates[target] =
            (cooccurrenceCandidates[target] ?? 0.0) + entry.value;
      }
    }
    final sortedExpansion = cooccurrenceCandidates.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final expansionSeeds = sortedExpansion
        .take(6)
        .map((e) => e.key)
        .toList(growable: false);

    // Candidate Arm 4A: Fresh Artist Discovery (high-affinity non-artist taste
    //                   tags while excluding already-known artists).
    final knownArtistEntries = <MapEntry<String, double>>[];
    if (profile.artistWeights.isNotEmpty) {
      knownArtistEntries.addAll(profile.artistWeights.entries);
    } else {
      for (final tag in profile.topTags) {
        if (tag.category == PostTagCategory.artist) {
          knownArtistEntries.add(MapEntry(tag.name, tag.weight));
        }
      }
    }
    knownArtistEntries.sort((a, b) => b.value.compareTo(a.value));
    final fixedTokenLower = {
      for (final t in parsedContext.fixedTokens) t.trim().toLowerCase(),
    };
    final excludedKnownArtists = <String>[];
    for (final entry in knownArtistEntries) {
      final name = entry.key.trim().toLowerCase();
      if (!_isEligibleOrGroupTag(name, profile.negativeTags)) continue;
      if (fixedTokenLower.contains(name) ||
          fixedTokenLower.contains('artist:$name')) {
        continue;
      }
      excludedKnownArtists.add(name);
      if (excludedKnownArtists.length >= 6) break;
    }
    final nonArtistTasteSeeds = <String>[];
    for (final tag in profile.topTags) {
      if (tag.category == PostTagCategory.artist ||
          tag.category == PostTagCategory.meta ||
          tag.category == PostTagCategory.invalid) {
        continue;
      }
      final name = tag.name.trim().toLowerCase();
      if (!_isEligibleOrGroupTag(name, profile.negativeTags)) continue;
      nonArtistTasteSeeds.add(name);
      if (nonArtistTasteSeeds.length >= 5) break;
    }
    final canRunFreshArtist =
        nonArtistTasteSeeds.isNotEmpty && excludedKnownArtists.isNotEmpty;

    final fallbackSeedPostId =
        recentFavoritePostId ??
        (profile.positiveSeedPostIds.isNotEmpty
            ? profile.positiveSeedPostIds[(safePage - 1) %
                  profile.positiveSeedPostIds.length]
            : null);

    final useSimilarTags =
        safePage % 3 != 0 &&
        eligiblePairs.isEmpty &&
        expansionSeeds.isEmpty &&
        fallbackSeedPostId != null;

    final adaptations = _computeArmAdaptations(
      armStats,
      randSeed: effectiveRandSeed,
    );
    final arm1BaseLimit = math.min(
      100,
      math.max(30, (safeLimit * 1.5).round()),
    );
    final arm2BaseLimit = math.min(100, math.max(25, safeLimit));
    final arm3BaseLimit = math.min(80, safeLimit);
    final arm4BaseLimit = math.min(
      60,
      math.max(20, (safeLimit * 0.75).round()),
    );

    int adaptedLimit(int base, FeedArmKind kind) {
      final mult = adaptations[kind]?.limitMultiplier ?? 1.0;
      return (base * mult).round().clamp(15, 100);
    }

    double adaptedBoost(double base, FeedArmKind kind) {
      final delta = adaptations[kind]?.boostDelta ?? 0.0;
      return (base + delta).clamp(0.02, 0.72);
    }

    double banditScoreOf(FeedArmKind kind) =>
        adaptations[kind]?.banditScore ?? 0.0;

    // Choose Slot 3 between cooccurringPair and expansion within <= 4 calls.
    PlannedFeedArm? slot3Arm;
    if (eligiblePairs.isNotEmpty && expansionSeeds.isNotEmpty) {
      final pairScore = banditScoreOf(FeedArmKind.cooccurringPair);
      final expScore = banditScoreOf(FeedArmKind.expansion);
      final preferPair = adaptations.isNotEmpty
          ? (pairScore > expScore + 1e-6 ||
                ((pairScore - expScore).abs() <= 1e-6 && safePage.isOdd))
          : safePage.isOdd;
      if (preferPair) {
        final pair = eligiblePairs[(safePage - 1) % eligiblePairs.length];
        slot3Arm = PlannedFeedArm(
          kind: FeedArmKind.cooccurringPair,
          tagsParam: _buildBoundedQuery(
            affinityTags: [pair.first, pair.second],
            useOrGroup: false,
            context: parsedContext,
            defaultOrder: safePage.isOdd ? 'score' : 'favcount',
            includeActiveStatus: true,
          ),
          apiPage: 1 + ((safePage - 1) ~/ eligiblePairs.length),
          limit: adaptedLimit(arm3BaseLimit, FeedArmKind.cooccurringPair),
          armBoost: adaptedBoost(0.32, FeedArmKind.cooccurringPair),
        );
      } else {
        slot3Arm = PlannedFeedArm(
          kind: FeedArmKind.expansion,
          tagsParam: _buildBoundedQuery(
            affinityTags: expansionSeeds,
            context: parsedContext,
            defaultOrder: 'score',
            includeActiveStatus: true,
          ),
          apiPage: safePage,
          limit: adaptedLimit(arm3BaseLimit, FeedArmKind.expansion),
          armBoost: adaptedBoost(0.18, FeedArmKind.expansion),
        );
      }
    } else if (eligiblePairs.isNotEmpty) {
      final pair = eligiblePairs[(safePage - 1) % eligiblePairs.length];
      slot3Arm = PlannedFeedArm(
        kind: FeedArmKind.cooccurringPair,
        tagsParam: _buildBoundedQuery(
          affinityTags: [pair.first, pair.second],
          useOrGroup: false,
          context: parsedContext,
          defaultOrder: safePage.isOdd ? 'score' : 'favcount',
          includeActiveStatus: true,
        ),
        apiPage: 1 + ((safePage - 1) ~/ eligiblePairs.length),
        limit: adaptedLimit(arm3BaseLimit, FeedArmKind.cooccurringPair),
        armBoost: adaptedBoost(0.32, FeedArmKind.cooccurringPair),
      );
    } else if (expansionSeeds.isNotEmpty) {
      slot3Arm = PlannedFeedArm(
        kind: FeedArmKind.expansion,
        tagsParam: _buildBoundedQuery(
          affinityTags: expansionSeeds,
          context: parsedContext,
          defaultOrder: 'score',
          includeActiveStatus: true,
        ),
        apiPage: safePage,
        limit: adaptedLimit(arm3BaseLimit, FeedArmKind.expansion),
        armBoost: adaptedBoost(0.18, FeedArmKind.expansion),
      );
    }

    // Choose Slot 4 between freshArtistDiscovery and exploration while
    // reserving healthy global exploration (guaranteed at least every 3rd page).
    final bool useFreshArtistSlot;
    if (!canRunFreshArtist || safePage % 3 == 0) {
      useFreshArtistSlot = false;
    } else if (adaptations.isNotEmpty) {
      useFreshArtistSlot =
          banditScoreOf(FeedArmKind.freshArtistDiscovery) >=
          banditScoreOf(FeedArmKind.exploration);
    } else {
      useFreshArtistSlot = safePage.isOdd;
    }

    final PlannedFeedArm slot4Arm;
    if (useFreshArtistSlot) {
      final rotatedTaste = _rotateTagSlice(
        nonArtistTasteSeeds,
        page: safePage,
        windowSize: 4,
        stride: 2,
      );
      slot4Arm = PlannedFeedArm(
        kind: FeedArmKind.freshArtistDiscovery,
        tagsParam: _buildBoundedQuery(
          affinityTags: rotatedTaste,
          context: parsedContext,
          defaultOrder: safePage.isOdd ? 'score' : 'favcount',
          extraTokens: [for (final artist in excludedKnownArtists) '-$artist'],
          includeActiveStatus: true,
        ),
        apiPage: safePage,
        limit: adaptedLimit(arm4BaseLimit, FeedArmKind.freshArtistDiscovery),
        armBoost: adaptedBoost(0.20, FeedArmKind.freshArtistDiscovery),
      );
    } else {
      slot4Arm = PlannedFeedArm(
        kind: FeedArmKind.exploration,
        tagsParam: _buildBoundedQuery(
          affinityTags: const [],
          context: parsedContext,
          defaultOrder: 'random',
          extraTokens: [
            if (parsedContext.customOrder == null &&
                !parsedContext.hasCustomRandSeed)
              'randseed:$effectiveRandSeed',
          ],
          includeActiveStatus: true,
        ),
        apiPage: safePage,
        limit: adaptedLimit(arm4BaseLimit, FeedArmKind.exploration),
        armBoost: adaptedBoost(0.05, FeedArmKind.exploration),
      );
    }

    final arms = <PlannedFeedArm>[
      PlannedFeedArm(
        kind: FeedArmKind.coreQuality,
        tagsParam: _buildBoundedQuery(
          affinityTags: coreQualitySeeds,
          context: parsedContext,
          defaultOrder: 'score',
          extraTokens: [
            if (!parsedContext.hasCustomDate &&
                favoriteSeeds.isEmpty &&
                safePage == 1 &&
                profile.positivePostCount >= 10)
              'age:<90d',
          ],
          includeActiveStatus: true,
        ),
        apiPage: safePage,
        limit: adaptedLimit(arm1BaseLimit, FeedArmKind.coreQuality),
        armBoost: adaptedBoost(0.45, FeedArmKind.coreQuality),
      ),
      PlannedFeedArm(
        kind: FeedArmKind.coreFresh,
        tagsParam: _buildBoundedQuery(
          affinityTags: useCombinedFollow ? combinedSeedTokens : coreFreshSeeds,
          context: parsedContext,
          defaultOrder: 'id_desc',
          includeActiveStatus: true,
          useOrGroup: !useCombinedFollow,
          requireAllAffinityTags: useCombinedFollow,
        ),
        apiPage: useCombinedFollow
            ? 1 + ((followedPage - 1) ~/ followedRules.length)
            : followedSeeds.isNotEmpty && followedRules.isNotEmpty
            ? (safePage + 1) ~/ 2
            : safePage,
        limit: adaptedLimit(arm2BaseLimit, FeedArmKind.coreFresh),
        armBoost: adaptedBoost(0.25, FeedArmKind.coreFresh),
      ),
      ?slot3Arm,
      slot4Arm,
    ];

    return FeedQueryPlan(
      arms: arms,
      useSimilarTagsEndpoint: useSimilarTags,
      similarSeedPostId: useSimilarTags ? fallbackSeedPostId : null,
      includePopularEndpoint: false,
      isColdStart: false,
      hasUnqueriedFollowedRules:
          safePage < maxNumericPage && followedPage < followedRules.length,
      randSeed: effectiveRandSeed,
    );
  }

  static Map<
    FeedArmKind,
    ({double boostDelta, double limitMultiplier, double banditScore})
  >
  _computeArmAdaptations(
    Map<FeedArmKind, ArmRewardStats>? armStats, {
    required int randSeed,
  }) {
    if (armStats == null || armStats.isEmpty) return const {};
    const adaptiveArms = [
      FeedArmKind.coreQuality,
      FeedArmKind.coreFresh,
      FeedArmKind.expansion,
      FeedArmKind.cooccurringPair,
      FeedArmKind.freshArtistDiscovery,
      FeedArmKind.exploration,
    ];
    double explicitEvidence(FeedArmKind kind) {
      final stats = armStats[kind];
      return stats == null ? 0 : math.max(0.0, stats.alpha + stats.beta - 6.0);
    }

    var totalEvidence = 0.0;
    for (final kind in adaptiveArms) {
      totalEvidence += explicitEvidence(kind);
    }
    if (totalEvidence < 10) return const {};

    final banditScores = <FeedArmKind, double>{};
    var sum = 0.0;
    for (final kind in adaptiveArms) {
      final stats = armStats[kind] ?? ArmRewardStats(armKind: kind);
      final mean = stats.meanRate;
      final ucb =
          0.25 *
          math.sqrt(math.log(totalEvidence + 2) / (explicitEvidence(kind) + 1));
      // Deterministic Thompson-style Beta variance sample seeded per page+arm.
      final rng = math.Random(randSeed ^ ((kind.index + 1) * 0x9e3779b1));
      final approxNormal =
          ((rng.nextDouble() + rng.nextDouble() + rng.nextDouble()) - 1.5) *
          1.15;
      final thompsonJitter =
          0.45 * math.sqrt(stats.betaVariance) * approxNormal;
      final score = mean + ucb + thompsonJitter;
      banditScores[kind] = score;
      sum += score;
    }
    final avg = sum / adaptiveArms.length;
    return {
      for (final entry in banditScores.entries)
        entry.key: (
          boostDelta: ((entry.value - avg) * 0.40).clamp(-0.18, 0.22),
          limitMultiplier: (1.0 + (entry.value - avg) * 0.85).clamp(0.60, 1.45),
          banditScore: entry.value,
        ),
    };
  }

  static bool _isEligibleOrGroupTag(String tag, Set<String> negativeTags) {
    if (tag.isEmpty) return false;
    if (negativeTags.contains(tag)) return false;
    if (tag.contains('*') ||
        tag.contains(' ') ||
        tag == '(' ||
        tag == ')' ||
        tag.startsWith('-') ||
        tag.startsWith('~')) {
      return false;
    }
    return true;
  }

  static List<String> _rotateTagSlice(
    List<String> tags, {
    required int page,
    required int windowSize,
    required int stride,
  }) {
    if (tags.isEmpty) return const [];
    if (tags.length <= windowSize) {
      if (tags.length <= 1) return tags;
      final shift = ((page - 1) * stride) % tags.length;
      if (shift == 0) return tags;
      return [...tags.sublist(shift), ...tags.sublist(0, shift)];
    }
    final start = ((page - 1) * stride) % tags.length;
    final out = <String>[];
    for (var i = 0; i < windowSize; i++) {
      out.add(tags[(start + i) % tags.length]);
    }
    return out;
  }

  static String _buildBoundedQuery({
    required List<String> affinityTags,
    required _ParsedFilterContext context,
    required String defaultOrder,
    List<String> extraTokens = const [],
    required bool includeActiveStatus,
    bool useOrGroup = true,
    bool requireAllAffinityTags = false,
  }) {
    final fixedTokens = <String>[
      ...context.fixedTokens,
      for (final token in extraTokens)
        if (!_conflictsWithContext(token, context)) token,
      if (includeActiveStatus && !context.hasCustomStatus) 'status:active',
      'order:${context.customOrder ?? defaultOrder}',
    ];

    // Enforce e621's strict 40-token limit (SearchQuery.maxTags) with balanced parens.
    if (fixedTokens.length >= SearchQuery.maxTags) {
      return _balanceParensAfterCap(fixedTokens, SearchQuery.maxTags).join(' ');
    }

    final remainingBudget = SearchQuery.maxTags - fixedTokens.length;
    final affinityTokens = <String>[];

    if (requireAllAffinityTags && affinityTags.length > remainingBudget) {
      return fixedTokens.join(' ');
    } else if (!useOrGroup) {
      for (final tag in affinityTags.take(remainingBudget)) {
        affinityTokens.add(tag);
      }
    } else if (affinityTags.length == 1 && remainingBudget >= 1) {
      affinityTokens.add(affinityTags.first);
    } else if (affinityTags.length >= 2) {
      // `( ~t1 ~t2 ... )` costs 2 tokens for `(` and `)` plus 1 per `~tag`.
      final maxGroupTags = remainingBudget - 2;
      if (maxGroupTags >= 2) {
        affinityTokens.add('(');
        for (final tag in affinityTags.take(maxGroupTags)) {
          affinityTokens.add('~$tag');
        }
        affinityTokens.add(')');
      } else if (remainingBudget >= 1) {
        affinityTokens.add(affinityTags.first);
      }
    }

    return _balanceParensAfterCap([
      ...affinityTokens,
      ...fixedTokens,
    ], SearchQuery.maxTags).join(' ');
  }

  static List<String> _balanceParensAfterCap(List<String> tokens, int maxLen) {
    final capped = tokens.take(maxLen).toList();
    final openIndices = <int>[];
    final out = <String>[];
    for (final token in capped) {
      if (token == '(') {
        openIndices.add(out.length);
        out.add(token);
      } else if (token == ')') {
        if (openIndices.isEmpty) {
          // Drop unmatched closing parenthesis.
          continue;
        }
        openIndices.removeLast();
        out.add(token);
      } else {
        out.add(token);
      }
    }
    if (openIndices.isEmpty) return out;

    // Close or remove any unclosed opening parentheses from right to left.
    for (var i = openIndices.length - 1; i >= 0; i--) {
      final openIdx = openIndices[i];
      final innerCount = out.length - openIdx - 1;
      if (innerCount >= 2 && out.length >= 4) {
        // Replace trailing token in the truncated OR group with `)` so `( ~a ~b )` stays valid.
        out[out.length - 1] = ')';
      } else {
        out.removeAt(openIdx);
        // Strip leading `~` from orphaned tokens if they were inside the removed group.
        for (var j = openIdx; j < out.length; j++) {
          if (out[j].startsWith('~') && out[j].length > 1) {
            out[j] = out[j].substring(1);
          }
        }
      }
    }
    return out;
  }

  static bool _conflictsWithContext(
    String token,
    _ParsedFilterContext context,
  ) {
    final lower = token.toLowerCase();
    if (lower.startsWith('score:') && context.hasCustomScore) return true;
    if (lower.startsWith('order:') && context.customOrder != null) return true;
    if (lower.startsWith('status:') && context.hasCustomStatus) return true;
    if (lower.startsWith('randseed:') && context.hasCustomRandSeed) return true;
    if ((lower.startsWith('age:') || lower.startsWith('date:')) &&
        context.hasCustomDate) {
      return true;
    }
    return false;
  }
}

class _ParsedFilterContext {
  const _ParsedFilterContext({
    required this.fixedTokens,
    required this.customOrder,
    required this.hasCustomStatus,
    required this.hasCustomDate,
    required this.hasCustomScore,
    required this.hasCustomRandSeed,
  });

  final List<String> fixedTokens;
  final String? customOrder;
  final bool hasCustomStatus;
  final bool hasCustomDate;
  final bool hasCustomScore;
  final bool hasCustomRandSeed;

  factory _ParsedFilterContext.from({
    required SearchFilters? filters,
    required String? queryFilter,
    required bool safeOnly,
  }) {
    final tokens = <String>[];
    String? customOrder = (filters?.order != null && filters!.order!.isNotEmpty)
        ? filters.order!.trim()
        : null;
    var hasCustomStatus = filters?.statuses.isNotEmpty ?? false;
    var hasCustomDate = filters?.dateRange?.isNotEmpty ?? false;
    var hasCustomScore = filters?.minScore?.isNotEmpty ?? false;
    var hasCustomRandSeed = false;
    var hasRatingToken = false;

    if (filters != null) {
      final cleanedFilters = filters.copyWith(clearOrder: true);
      for (final token in cleanedFilters.toMetatags()) {
        final lower = token.toLowerCase();
        final isRating = _isRatingFilterToken(lower);
        if (safeOnly && isRating) {
          continue;
        }
        if (isRating) {
          hasRatingToken = true;
        }
        tokens.add(token);
      }
    }

    if (queryFilter != null && queryFilter.trim().isNotEmpty) {
      for (final rawToken in queryFilter.trim().split(
        FeedQueryPlanner._whitespaceRe,
      )) {
        final token = rawToken.trim();
        if (token.isEmpty) continue;
        final lower = token.toLowerCase();
        if (lower.startsWith('order:')) {
          customOrder ??= token.substring('order:'.length);
          continue;
        }
        final isRating = _isRatingFilterToken(lower);
        if (lower.startsWith('status:') || lower.startsWith('~status:')) {
          hasCustomStatus = true;
        } else if (lower.startsWith('date:') || lower.startsWith('age:')) {
          hasCustomDate = true;
        } else if (lower.startsWith('score:')) {
          hasCustomScore = true;
        } else if (lower.startsWith('randseed:')) {
          hasCustomRandSeed = true;
        } else if (safeOnly && isRating) {
          continue;
        } else if (isRating) {
          hasRatingToken = true;
        }
        tokens.add(token);
      }
    }

    if (safeOnly && !hasRatingToken) {
      tokens.insert(0, 'rating:s');
    }

    return _ParsedFilterContext(
      fixedTokens: tokens,
      customOrder: customOrder,
      hasCustomStatus: hasCustomStatus,
      hasCustomDate: hasCustomDate,
      hasCustomScore: hasCustomScore,
      hasCustomRandSeed: hasCustomRandSeed,
    );
  }

  static bool _isRatingFilterToken(String lowerToken) {
    final stripped = lowerToken.replaceAll(RegExp(r'^[()]+|[()]+$'), '');
    return stripped.startsWith('rating:') ||
        stripped.startsWith('-rating:') ||
        stripped.startsWith('~rating:');
  }
}
