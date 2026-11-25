import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/feed/feed_models.dart';
import 'package:e305/data/feed/feed_query_planner.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/posts/search_filters.dart';
import 'package:flutter_test/flutter_test.dart';

FeedProfile _warmProfile({
  bool safeModeEnabled = false,
  List<FeedTopTag>? topTags,
  Map<String, Map<String, double>> cooccurrence = const {},
  Set<String> negativeTags = const {},
  List<int> seedPostIds = const [],
}) {
  final tags =
      topTags ??
      [
        for (var i = 1; i <= 15; i++)
          FeedTopTag(
            name: 'tag_$i',
            weight: 20.0 - i,
            category: i <= 3 ? PostTagCategory.artist : PostTagCategory.general,
          ),
      ];
  return FeedProfile(
    accountId: 'acc_1',
    topTags: tags,
    tagWeights: {for (final t in tags) t.name: t.weight},
    tagCategories: {for (final t in tags) t.name: t.category},
    cooccurrence: cooccurrence,
    negativeTags: negativeTags,
    positivePostCount: 12,
    isColdStart: false,
    safeModeEnabled: safeModeEnabled,
    positiveSeedPostIds: seedPostIds,
  );
}

List<String> _tokens(String tagsParam) =>
    tagsParam.trim().split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();

void main() {
  const planner = FeedQueryPlanner();
  final e621Account = SiteAccount(id: 'acc_1', host: 'https://e621.net');
  final e926Account = SiteAccount(id: 'acc_2', host: 'https://e926.net');

  group('FeedQueryPlanner', () {
    test('retrieves favorite themes and followed rules independently', () {
      final profile = FeedProfile(
        accountId: 'acc_1',
        topTags: const [],
        tagWeights: const {},
        tagCategories: const {},
        cooccurrence: const {},
        negativeTags: const {},
        positivePostCount: 12,
        isColdStart: false,
        favoriteTagWeights: const {'favorite_topic': 10},
        followedSingleTags: const ['followed_topic'],
        combinedFollowedRules: const ['fox paws -feral'],
      );

      final first = planner.plan(
        profile: profile,
        account: e621Account,
        page: 1,
        limit: 20,
      );
      final second = planner.plan(
        profile: profile,
        account: e621Account,
        page: 2,
        limit: 20,
      );

      expect(first.isColdStart, isFalse);
      expect(first.arms.first.tagsParam, contains('favorite_topic'));
      expect(first.arms[1].tagsParam, contains('followed_topic'));
      expect(
        _tokens(second.arms[1].tagsParam),
        containsAll(['fox', 'paws', '-feral']),
      );
      expect(second.arms[1].apiPage, 1);
      expect(first.arms.last.tagsParam, isNot(contains('score:>')));
    });

    test('plans cold-start queries with popular endpoint on page 1 only and safe-host rating', () {
      final coldProfile = FeedProfile(
        accountId: 'acc_2',
        topTags: const [],
        tagWeights: const {},
        tagCategories: const {},
        cooccurrence: const {},
        negativeTags: const {},
        positivePostCount: 1,
        isColdStart: true,
      );

      final page1 = planner.plan(
        profile: coldProfile,
        account: e926Account,
        page: 1,
        limit: 40,
        randSeed: 4242,
      );
      expect(page1.isColdStart, isTrue);
      expect(page1.includePopularEndpoint, isTrue);
      expect(page1.useSimilarTagsEndpoint, isFalse);
      expect(page1.arms.length + 1, lessThanOrEqualTo(4));
      for (final arm in page1.arms) {
        final tokens = _tokens(arm.tagsParam);
        expect(tokens.length, lessThanOrEqualTo(SearchQuery.maxTags));
        expect(tokens, contains('rating:s'));
      }

      final page2 = planner.plan(
        profile: coldProfile,
        account: e621Account,
        page: 2,
        limit: 40,
        randSeed: 4242,
      );
      expect(page2.includePopularEndpoint, isFalse);
      expect(
        page2.arms.any((a) => a.tagsParam.contains('randseed:4242')),
        isTrue,
      );
    });

    test('plans valid e621 OR-group syntax, excludes wildcards/negatives, rotates fresh tags, and enforces <= 40 tokens', () {
      final profile = _warmProfile(
        topTags: [
          const FeedTopTag(
            name: 'wild*card',
            weight: 50,
            category: PostTagCategory.general,
          ),
          const FeedTopTag(
            name: 'blocked_tag',
            weight: 45,
            category: PostTagCategory.general,
          ),
          for (var i = 1; i <= 25; i++)
            FeedTopTag(
              name: 'affinity_$i',
              weight: 30.0 - i,
              category: PostTagCategory.general,
            ),
        ],
        negativeTags: {'blocked_tag'},
        cooccurrence: {
          'affinity_1': {'discovery_a': 5.0, 'discovery_b': 4.0},
        },
      );

      final heavyFilters = SearchFilters(
        order: 'favcount',
        ratings: const {'s', 'q'},
        fileTypes: const {'png', 'jpg', 'webp', 'mp4', 'webm'},
        statuses: const {'active', 'pending'},
        dateRange: 'month',
        minScore: '>=25',
        minFavs: '>=10',
        ratios: const {'1', '>=1.6'},
        flags: const {'hassource:true', 'inpool:true'},
      );
      final heavyQueryFilter = [for (var i = 1; i <= 16; i++) 'extra_$i']
          .join(' ');

      final plan1 = planner.plan(
        profile: profile,
        account: e621Account,
        page: 1,
        limit: 60,
        filters: heavyFilters,
        queryFilter: heavyQueryFilter,
        randSeed: 99,
      );

      expect(plan1.isColdStart, isFalse);
      expect(plan1.arms.length, lessThanOrEqualTo(4));

      for (final arm in plan1.arms) {
        final tokens = _tokens(arm.tagsParam);
        expect(tokens.length, lessThanOrEqualTo(SearchQuery.maxTags));
        // Must have only 1 order: token (no duplicate order:).
        expect(
          tokens.where((t) => t.startsWith('order:')).length,
          lessThanOrEqualTo(1),
        );
        expect(tokens, contains('order:favcount'));
        // Custom dateRange suppresses age:<90d, custom statuses suppresses status:active.
        expect(tokens.contains('age:<90d'), isFalse);
        expect(tokens.contains('status:active'), isFalse);
        // Wildcard & negative tags must never enter ~ OR groups.
        expect(
          tokens.any((t) => t.startsWith('~') && t.contains('*')),
          isFalse,
        );
        expect(arm.tagsParam.contains('blocked_tag'), isFalse);
        // Parentheses around ~ OR groups must be space-delimited tokens.
        if (tokens.contains('(')) {
          final openIdx = tokens.indexOf('(');
          final closeIdx = tokens.indexOf(')', openIdx);
          expect(closeIdx, greaterThan(openIdx + 1));
        }
      }

      // Verify page 1 vs page 2 rotation in coreFresh on normal filter load.
      final normalPlan1 = planner.plan(
        profile: profile,
        account: e621Account,
        page: 1,
        limit: 40,
      );
      final normalPlan2 = planner.plan(
        profile: profile,
        account: e621Account,
        page: 2,
        limit: 40,
      );
      final fresh1 = normalPlan1.arms.firstWhere(
        (a) => a.kind == FeedArmKind.coreFresh,
      );
      final fresh2 = normalPlan2.arms.firstWhere(
        (a) => a.kind == FeedArmKind.coreFresh,
      );
      expect(fresh1.tagsParam, isNot(equals(fresh2.tagsParam)));

      // Expansion arm uses co-occurrence tags.
      final exp1 = normalPlan1.arms.firstWhere(
        (a) => a.kind == FeedArmKind.expansion,
      );
      expect(exp1.tagsParam, contains('discovery_a'));
    });

    test('falls back to similar/tags endpoint when co-occurrence is empty and enforces rating:s for safeModeEnabled', () {
      final profile = _warmProfile(
        safeModeEnabled: true,
        cooccurrence: const {},
        seedPostIds: const [555],
      );

      final plan = planner.plan(
        profile: profile,
        account: e621Account,
        page: 1,
        limit: 40,
        filters: const SearchFilters(ratings: {'e'}),
        recentFavoritePostId: 555,
      );

      expect(plan.useSimilarTagsEndpoint, isTrue);
      expect(plan.similarSeedPostId, 555);
      for (final arm in plan.arms) {
        final tokens = _tokens(arm.tagsParam);
        expect(tokens, contains('rating:s'));
        expect(tokens, isNot(contains('rating:e')));
      }
    });

    test('strips ~rating: in safeOnly, balances parens on >40-token cap, avoids duplicate randseed:, clamps page <= 750, and keeps expansionSeeds disjoint from coreFreshSeeds', () {
      final profile = _warmProfile(
        safeModeEnabled: true,
        cooccurrence: {
          for (var i = 1; i <= 5; i++)
            'tag_$i': {
              'tag_7': 10.0, // in coreFreshSeeds on page 1
              'tag_8': 9.0, // in coreFreshSeeds on page 1
              'fresh_discovery': 5.0,
            },
        },
      );

      final manyTokens = [
        for (var i = 1; i <= 36; i++) 'tok_$i',
        '(',
        '~or_one',
        '~or_two',
        '~or_three',
        ')',
      ].join(' ');

      final plan = planner.plan(
        profile: profile,
        account: e926Account,
        page: 900, // exceeds 750
        limit: 40,
        queryFilter: '~rating:e ~rating:q randseed:777 $manyTokens',
      );

      for (final arm in plan.arms) {
        expect(arm.apiPage, lessThanOrEqualTo(FeedQueryPlanner.maxNumericPage));
        final tokens = _tokens(arm.tagsParam);
        expect(tokens.length, lessThanOrEqualTo(SearchQuery.maxTags));
        expect(tokens.any((t) => t.startsWith('~rating:')), isFalse);
        expect(tokens, contains('rating:s'));
        expect(
          tokens.where((t) => t.startsWith('randseed:')).length,
          lessThanOrEqualTo(1),
        );
        // Parentheses must be balanced.
        var depth = 0;
        for (final t in tokens) {
          if (t == '(') depth++;
          if (t == ')') depth--;
          expect(depth, greaterThanOrEqualTo(0));
        }
        expect(depth, 0);
      }

      // Page 1 disjointness check: coreFreshSeeds (tags 1..8) excluded from expansion.
      final page1 = planner.plan(
        profile: profile,
        account: e621Account,
        page: 1,
        limit: 40,
      );
      final expArm = page1.arms.firstWhere(
        (a) => a.kind == FeedArmKind.expansion,
      );
      expect(expArm.tagsParam, contains('fresh_discovery'));
      expect(expArm.tagsParam, isNot(contains('~tag_7')));
      expect(expArm.tagsParam, isNot(contains('~tag_8')));
    });

    test('falls back to cold-start when eligibleAffinity is empty and adds 1..4-post warm-up blend + adaptive armStats', () {
      // Warm flag erroneously false, but all topTags are meta or negative -> cold-start fallback!
      final emptyAffinityProfile = FeedProfile(
        accountId: 'acc_1',
        topTags: const [
          FeedTopTag(
            name: 'hi_res',
            weight: 10.0,
            category: PostTagCategory.meta,
          ),
        ],
        tagWeights: const {'hi_res': 10.0},
        tagCategories: const {'hi_res': PostTagCategory.meta},
        cooccurrence: const {},
        negativeTags: const {},
        positivePostCount: 5,
        isColdStart: false,
      );
      final fallbackPlan = planner.plan(
        profile: emptyAffinityProfile,
        account: e621Account,
        page: 1,
        limit: 40,
      );
      expect(fallbackPlan.isColdStart, isTrue);
      expect(
        fallbackPlan.arms.map((a) => a.kind),
        containsAll([FeedArmKind.coldHot, FeedArmKind.coldRandom]),
      );

      // 1..4-post warm-up blend: cold-start with 2 positive posts includes coreQuality warm-up arm.
      final warmupProfile = FeedProfile(
        accountId: 'acc_1',
        topTags: const [
          FeedTopTag(
            name: 'fox',
            weight: 5.0,
            category: PostTagCategory.species,
          ),
        ],
        tagWeights: const {'fox': 5.0},
        tagCategories: const {'fox': PostTagCategory.species},
        cooccurrence: const {},
        negativeTags: const {},
        positivePostCount: 2,
        isColdStart: true,
      );
      final warmupPlan = planner.plan(
        profile: warmupProfile,
        account: e621Account,
        page: 1,
        limit: 40,
      );
      expect(warmupPlan.isColdStart, isTrue);
      expect(warmupPlan.includePopularEndpoint, isTrue);
      expect(warmupPlan.arms.length + 1, lessThanOrEqualTo(4));
      expect(
        warmupPlan.arms.any(
          (a) =>
              a.kind == FeedArmKind.coreQuality && a.tagsParam.contains('fox'),
        ),
        isTrue,
      );

      // Adaptive armStats adjusts armBoost.
      final warm = _warmProfile();
      final basePlan = planner.plan(
        profile: warm,
        account: e621Account,
        page: 1,
        limit: 40,
      );
      final boostedPlan = planner.plan(
        profile: warm,
        account: e621Account,
        page: 1,
        limit: 40,
        armStats: const {
          FeedArmKind.coreQuality: ArmRewardStats(
            armKind: FeedArmKind.coreQuality,
            alpha: 2.0,
            beta: 20.0,
            impressions: 20,
          ),
          FeedArmKind.coreFresh: ArmRewardStats(
            armKind: FeedArmKind.coreFresh,
            alpha: 18.0,
            beta: 2.0,
            impressions: 20,
          ),
        },
      );
      final baseFresh = basePlan.arms.firstWhere(
        (a) => a.kind == FeedArmKind.coreFresh,
      );
      final adaptedFresh = boostedPlan.arms.firstWhere(
        (a) => a.kind == FeedArmKind.coreFresh,
      );
      expect(adaptedFresh.armBoost, greaterThan(baseFresh.armBoost));
    });

    test('plans co-occurring pair and fresh artist discovery arms within <= 4 calls and balances via bandit stats', () {
      final profile = FeedProfile(
        accountId: 'acc_1',
        topTags: const [
          FeedTopTag(
            name: 'known_artist_a',
            weight: 18.0,
            category: PostTagCategory.artist,
          ),
          FeedTopTag(
            name: 'known_artist_b',
            weight: 15.0,
            category: PostTagCategory.artist,
          ),
          FeedTopTag(
            name: 'hero_fox',
            weight: 14.0,
            category: PostTagCategory.character,
          ),
          FeedTopTag(
            name: 'red_fox',
            weight: 12.0,
            category: PostTagCategory.species,
          ),
          FeedTopTag(
            name: 'starry_sky',
            weight: 10.0,
            category: PostTagCategory.general,
          ),
          FeedTopTag(
            name: 'autumn_forest',
            weight: 8.0,
            category: PostTagCategory.general,
          ),
        ],
        tagWeights: const {
          'known_artist_a': 18.0,
          'known_artist_b': 15.0,
          'hero_fox': 14.0,
          'red_fox': 12.0,
          'starry_sky': 10.0,
          'autumn_forest': 8.0,
        },
        tagCategories: const {
          'known_artist_a': PostTagCategory.artist,
          'known_artist_b': PostTagCategory.artist,
          'hero_fox': PostTagCategory.character,
          'red_fox': PostTagCategory.species,
          'starry_sky': PostTagCategory.general,
          'autumn_forest': PostTagCategory.general,
        },
        cooccurrence: const {
          'hero_fox': {'lantern_light': 4.0},
        },
        negativeTags: const {'blocked_bad'},
        positivePostCount: 20,
        isColdStart: false,
        topTagPairs: const [
          FeedTagPair(first: 'hero_fox', second: 'red_fox', weight: 6.5),
          FeedTagPair(first: 'red_fox', second: 'starry_sky', weight: 4.2),
        ],
        artistWeights: const {'known_artist_a': 18.0, 'known_artist_b': 15.0},
      );

      // Page 1 includes cooccurringPair (AND pair) + freshArtistDiscovery (excluding known artists).
      final page1 = planner.plan(
        profile: profile,
        account: e621Account,
        page: 1,
        limit: 40,
        randSeed: 101,
      );
      expect(page1.arms.length, lessThanOrEqualTo(4));
      final pairArm = page1.arms.firstWhere(
        (a) => a.kind == FeedArmKind.cooccurringPair,
      );
      final pairTokens = _tokens(pairArm.tagsParam);
      expect(pairTokens, containsAll(['hero_fox', 'red_fox']));
      expect(pairTokens.length, lessThanOrEqualTo(SearchQuery.maxTags));

      final freshArtistArm = page1.arms.firstWhere(
        (a) => a.kind == FeedArmKind.freshArtistDiscovery,
      );
      final freshTokens = _tokens(freshArtistArm.tagsParam);
      expect(freshTokens, contains('-known_artist_a'));
      expect(freshTokens, contains('-known_artist_b'));
      expect(freshTokens.contains('blocked_bad'), isFalse);
      expect(freshTokens.length, lessThanOrEqualTo(SearchQuery.maxTags));

      // Page 3 guarantees healthy global exploration even when freshArtistDiscovery is eligible.
      final page3 = planner.plan(
        profile: profile,
        account: e621Account,
        page: 3,
        limit: 40,
        randSeed: 101,
      );
      expect(page3.arms.length, lessThanOrEqualTo(4));
      expect(page3.arms.any((a) => a.kind == FeedArmKind.exploration), isTrue);

      // Strong bandit rewards on expansion & exploration win dynamic Slots 3 & 4
      // and expand limit budget over underperforming competitors.
      final banditPlan = planner.plan(
        profile: profile,
        account: e621Account,
        page: 1,
        limit: 40,
        randSeed: 101,
        armStats: const {
          FeedArmKind.coreQuality: ArmRewardStats(
            armKind: FeedArmKind.coreQuality,
            alpha: 8.0,
            beta: 12.0,
            impressions: 20,
          ),
          FeedArmKind.coreFresh: ArmRewardStats(
            armKind: FeedArmKind.coreFresh,
            alpha: 8.0,
            beta: 12.0,
            impressions: 20,
          ),
          FeedArmKind.cooccurringPair: ArmRewardStats(
            armKind: FeedArmKind.cooccurringPair,
            alpha: 2.0,
            beta: 28.0,
            impressions: 30,
          ),
          FeedArmKind.expansion: ArmRewardStats(
            armKind: FeedArmKind.expansion,
            alpha: 26.0,
            beta: 4.0,
            impressions: 30,
          ),
          FeedArmKind.freshArtistDiscovery: ArmRewardStats(
            armKind: FeedArmKind.freshArtistDiscovery,
            alpha: 2.0,
            beta: 28.0,
            impressions: 30,
          ),
          FeedArmKind.exploration: ArmRewardStats(
            armKind: FeedArmKind.exploration,
            alpha: 24.0,
            beta: 6.0,
            impressions: 30,
          ),
        },
      );
      expect(banditPlan.arms.length, lessThanOrEqualTo(4));
      expect(
        banditPlan.arms.any((a) => a.kind == FeedArmKind.expansion),
        isTrue,
      );
      expect(
        banditPlan.arms.any((a) => a.kind == FeedArmKind.exploration),
        isTrue,
      );
      final expArm = banditPlan.arms.firstWhere(
        (a) => a.kind == FeedArmKind.expansion,
      );
      expect(expArm.limit, greaterThan(40));
    });
  });
}
