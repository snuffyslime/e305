import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';

import '../accounts/site_account.dart';
import '../api/e621_api_client.dart';
import '../api/rate_limiter.dart';
import '../blacklist/blacklist_engine.dart';
import '../blacklist/blacklist_repository.dart';
import '../discovery/discovery_api.dart';
import '../discovery/trends_and_popular_api.dart';
import '../followed_tags/followed_tag.dart';
import '../history/view_history_repository.dart';
import '../posts/post_detail.dart';
import '../posts/post_summary.dart';
import '../posts/post_view_cache.dart';
import '../posts/search_filters.dart';
import '../tags/tag_database_repository.dart';
import 'feed_models.dart';
import 'feed_profile.dart';
import 'feed_query_planner.dart';
import 'user_signal_store.dart';

/// On-device personalized Feed engine orchestrating profile construction,
/// multi-arm e621/e926 retrieval (`<= 4` API calls per refresh), hard safety &
/// blacklist filtering, scoring, and greedy MMR diversity re-ranking.
class FeedEngine {
  FeedEngine({
    required E621ApiClient apiClient,
    required this._profileBuilder,
    this._signalStore,
    this._blacklistRepository,
    this._viewHistoryRepository,
    DiscoveryApi? discoveryApi,
    TrendsAndPopularApi? trendsAndPopularApi,
    this._queryPlanner = const FeedQueryPlanner(),
    this._tagDatabaseRepository,
    DateTime Function()? now,
  }) : _apiClient = apiClient,
       _discoveryApi = discoveryApi ?? DiscoveryApi(apiClient),
       _trendsAndPopularApi =
           trendsAndPopularApi ?? TrendsAndPopularApi(apiClient),
       _now = now ?? (() => DateTime.now().toUtc());

  static const int maxApiCallsPerPage = 4;
  static const int defaultArtistCapPerPage = 2;
  static const double _mmrLambda = 0.65;
  static const double _viewedBackfillPenalty = 10.0;
  static final RegExp _whitespaceRe = RegExp(r'\s+');

  static const Set<String> _ignoredArtistTags = {
    'conditional_dnp',
    'avoid_posting',
    'sound_warning',
    'epilepsy_warning',
    'unknown_artist',
    'third-party_edit',
  };

  final E621ApiClient _apiClient;
  final FeedProfileBuilder _profileBuilder;
  final UserSignalStore? _signalStore;
  final BlacklistRepository? _blacklistRepository;
  final ViewHistoryRepository? _viewHistoryRepository;
  final DiscoveryApi _discoveryApi;
  final TrendsAndPopularApi _trendsAndPopularApi;
  final FeedQueryPlanner _queryPlanner;
  final TagDatabaseRepository? _tagDatabaseRepository;
  final DateTime Function() _now;

  void invalidateProfileCache([String? accountId]) {
    _profileBuilder.invalidateCache(accountId);
    if (accountId == null) {
      _postSuggestionsCache.clear();
      _sessionTagFatigueByAccount.clear();
      _sessionArtistFatigueByAccount.clear();
      _pendingImpressionsByAccount.clear();
    } else {
      _postSuggestionsCache.removeWhere((key, _) => key.$1 == accountId);
      _sessionTagFatigueByAccount.remove(accountId);
      _sessionArtistFatigueByAccount.remove(accountId);
      _pendingImpressionsByAccount.remove(accountId);
    }
  }

  static const int _maxSuggestionsCacheEntries = 64;
  static const int _maxSuggestionApiCalls = 2;
  static const Duration _suggestionsCacheTtl = Duration(minutes: 10);
  final Map<(String, int), _CachedPostSuggestions> _postSuggestionsCache = {};
  final Map<String, Map<String, double>> _sessionTagFatigueByAccount = {};
  final Map<String, Map<String, double>> _sessionArtistFatigueByAccount = {};
  final Map<String, Map<int, Set<FeedArmKind>>> _pendingImpressionsByAccount =
      {};

  /// Records Feed tiles that actually entered the viewport in this session.
  Future<void> recordDisplayedPosts(
    SiteAccount account,
    Iterable<int> postIds,
  ) async {
    final store = _signalStore;
    final pending = _pendingImpressionsByAccount[account.id];
    if (store == null || pending == null) return;

    final displayed = <int, Set<FeedArmKind>>{};
    for (final id in postIds) {
      final arms = pending.remove(id);
      if (arms != null) displayed[id] = arms;
    }
    if (displayed.isEmpty) return;
    await store.recordArmImpressions(
      account.id,
      displayed,
      timestamp: _now().toUtc(),
      recordDisplay: true,
    );
  }

  /// Fetches personalized post suggestions anchored to [seedPost] (using at
  /// most 2 lightweight API calls), combining seed similarity (60%), user taste
  /// profile (40%), Bayesian quality prior, strict blacklist/safe-mode
  /// enforcement, and MMR diversity, with per-`(account.id, seedPost.id)`
  /// in-memory caching.
  Future<List<PostSummary>> fetchPostSuggestions({
    required SiteAccount account,
    required PostSummary seedPost,
    PostDetail? seedDetail,
    Set<int> excludePostIds = const {},
    int limit = 16,
    CancelToken? cancelToken,
  }) async {
    _throwIfCancelled(cancelToken);
    final safeLimit = limit.clamp(1, 50);
    return E621ApiClient.runWithRequestPriority(
      ApiRequestPriority.low,
      () => _fetchPostSuggestionsInternal(
        account: account,
        seedPost: seedPost,
        seedDetail: seedDetail,
        excludePostIds: excludePostIds,
        limit: safeLimit,
        cancelToken: cancelToken,
      ),
    );
  }

  Future<List<PostSummary>> _fetchPostSuggestionsInternal({
    required SiteAccount account,
    required PostSummary seedPost,
    PostDetail? seedDetail,
    required Set<int> excludePostIds,
    required int limit,
    CancelToken? cancelToken,
  }) async {
    _throwIfCancelled(cancelToken);
    final nowUtc = _now().toUtc();
    final blacklistSig = _blacklistSignatureFor(account.id);
    final signalVersion = _signalStore?.mutationVersion ?? 0;
    final cacheKey = (account.id, seedPost.id);
    final cached = _postSuggestionsCache[cacheKey];
    if (cached != null &&
        cached.blacklistSignature == blacklistSig &&
        cached.signalVersion == signalVersion &&
        nowUtc.difference(cached.createdAt) <= _suggestionsCacheTtl) {
      return cached.posts
          .where((p) => p.id != seedPost.id && !excludePostIds.contains(p.id))
          .take(limit)
          .toList(growable: false);
    }

    final profile = await _profileBuilder.buildProfile(
      account,
      cancelToken: cancelToken,
    );
    _throwIfCancelled(cancelToken);

    final safeOnly = isSafeOnlyHost(account) || profile.safeModeEnabled;
    final canonicalTagCache = <String, String>{};
    String canonicalizeTag(String normalized) => canonicalTagCache.putIfAbsent(
      normalized,
      () => _canonicalizeTag(normalized),
    );

    final effectiveDetail =
        seedDetail ??
        seedPost.preloadedDetail ??
        PostViewCache.instance.getDetail(account, seedPost.id);

    // Extract seed post's distinctive tags & artists, ignoring boilerplate meta/warning tags.
    final seedArtists = <String>{};
    final seedCharacters = <String>[];
    final seedTagWeights = <String, double>{};
    final rankedNonArtistTags = <({String tag, double score})>[];
    final seenSeedNonArtist = <String>{};

    if (effectiveDetail != null) {
      for (final entry in effectiveDetail.tagsByCategory.entries) {
        final category = entry.key;
        if (category == PostTagCategory.meta ||
            category == PostTagCategory.invalid) {
          continue;
        }
        for (final rawTag in entry.value) {
          final normalized = rawTag.trim().toLowerCase();
          if (normalized.isEmpty) continue;
          final canonical = canonicalizeTag(normalized);
          if (FeedProfileBuilder.metaStoplist.contains(canonical)) continue;
          if (profile.negativeTags.contains(canonical)) continue;
          if (!_isValidQueryToken(canonical)) continue;

          if (category == PostTagCategory.artist) {
            if (_ignoredArtistTags.contains(canonical)) continue;
            seedArtists.add(canonical);
            final specificity = _tagSpecificityWeight(canonical, category);
            seedTagWeights[canonical] = math.max(
              seedTagWeights[canonical] ?? 0.0,
              specificity,
            );
            continue;
          }

          final specificity = _tagSpecificityWeight(canonical, category);
          seedTagWeights[canonical] = math.max(
            seedTagWeights[canonical] ?? 0.0,
            specificity,
          );
          if (category == PostTagCategory.character &&
              !seedCharacters.contains(canonical)) {
            seedCharacters.add(canonical);
          }
          if (seenSeedNonArtist.add(canonical)) {
            rankedNonArtistTags.add((tag: canonical, score: specificity));
          }
        }
      }
    }

    rankedNonArtistTags.sort((a, b) {
      final cmp = b.score.compareTo(a.score);
      if (cmp != 0) return cmp;
      return a.tag.compareTo(b.tag);
    });
    final seedNonArtistTags = [
      for (final item in rankedNonArtistTags) item.tag,
    ];

    // Build <= 2 lightweight API queries anchored to the seed post.
    String buildSuggestionQuery(
      List<String> coreTokens, {
      String order = 'score',
    }) {
      final tokens = <String>[
        ...coreTokens,
        if (safeOnly) 'rating:s',
        'status:active',
        'order:$order',
      ];
      return tokens.take(SearchQuery.maxTags).join(' ');
    }

    final queries = <String>[];
    String? primarySingleToken;

    if (seedNonArtistTags.length >= 2) {
      queries.add(
        buildSuggestionQuery([seedNonArtistTags[0], seedNonArtistTags[1]]),
      );
    } else if (seedNonArtistTags.length == 1) {
      primarySingleToken = seedNonArtistTags.first;
      queries.add(buildSuggestionQuery([primarySingleToken]));
    } else if (seedArtists.isNotEmpty) {
      primarySingleToken = seedArtists.first;
      queries.add(buildSuggestionQuery([primarySingleToken]));
    } else {
      final fallbackTags = profile.topTags
          .where(
            (t) =>
                t.category != PostTagCategory.meta &&
                t.category != PostTagCategory.invalid &&
                !profile.negativeTags.contains(t.name) &&
                _isValidQueryToken(t.name),
          )
          .take(3)
          .map((t) => t.name)
          .toList(growable: false);
      if (fallbackTags.length >= 2) {
        queries.add(
          buildSuggestionQuery(['(', for (final t in fallbackTags) '~$t', ')']),
        );
      } else if (fallbackTags.length == 1) {
        queries.add(buildSuggestionQuery([fallbackTags.first]));
      } else {
        queries.add(buildSuggestionQuery(const [], order: 'hot'));
      }
    }

    // Secondary query: artist / character / broader related OR-group (strictly <= 2 total).
    if (queries.length < _maxSuggestionApiCalls) {
      if (seedArtists.isNotEmpty && primarySingleToken != seedArtists.first) {
        queries.add(buildSuggestionQuery([seedArtists.first]));
      } else if (seedCharacters.isNotEmpty &&
          primarySingleToken != seedCharacters.first) {
        queries.add(buildSuggestionQuery([seedCharacters.first]));
      } else if (seedNonArtistTags.length >= 2) {
        final broadTags = seedNonArtistTags.take(5).toList(growable: false);
        queries.add(
          buildSuggestionQuery(['(', for (final t in broadTags) '~$t', ')']),
        );
      } else if (seedNonArtistTags.length == 1) {
        final neighbors = profile.cooccurrence[seedNonArtistTags.first];
        if (neighbors != null && neighbors.isNotEmpty) {
          final sortedNeighbors =
              neighbors.entries
                  .where(
                    (e) =>
                        !profile.negativeTags.contains(e.key) &&
                        _isValidQueryToken(e.key),
                  )
                  .toList(growable: false)
                ..sort((a, b) => b.value.compareTo(a.value));
          final topNeighbors = sortedNeighbors
              .take(4)
              .map((e) => e.key)
              .toList(growable: false);
          if (topNeighbors.length >= 2) {
            queries.add(
              buildSuggestionQuery([
                '(',
                for (final t in topNeighbors) '~$t',
                ')',
              ]),
            );
          } else if (topNeighbors.length == 1) {
            queries.add(buildSuggestionQuery([topNeighbors.first]));
          }
        }
      }
    }

    final fetchLimit = math.min(28, math.max(18, limit + 8));
    final candidatesById = <int, PostSummary>{};
    final candidateHits = <int, int>{};

    await Future.wait([
      for (final query in queries.take(_maxSuggestionApiCalls))
        () async {
          _throwIfCancelled(cancelToken);
          try {
            final posts = await _apiClient.fetchPosts(
              account: account,
              tags: query,
              page: '1',
              limit: fetchLimit,
              lowDataThumbnailMode: false,
              cancelToken: cancelToken,
            );
            for (final rawPost in posts) {
              var post = rawPost;
              if (post.preloadedDetail == null) {
                final cachedDetail = PostViewCache.instance.getDetail(
                  account,
                  post.id,
                );
                if (cachedDetail != null) {
                  post = post.copyWith(preloadedDetail: cachedDetail);
                }
              }
              final existing = candidatesById[post.id];
              if (existing == null ||
                  (existing.preloadedDetail == null &&
                      post.preloadedDetail != null)) {
                candidatesById[post.id] = post;
              }
              candidateHits[post.id] = (candidateHits[post.id] ?? 0) + 1;
            }
          } on ApiException catch (e) {
            if (e.isCancelled) rethrow;
          } catch (_) {
            // Best-effort suggestion retrieval; tolerate partial failures.
          }
        }(),
    ]);

    _throwIfCancelled(cancelToken);
    if (candidatesById.isEmpty) {
      return const [];
    }

    final dismissedIds =
        await _signalStore?.getDismissedPostIds(account.id) ?? const <int>{};
    final rawPenalizedTags =
        await _signalStore?.getPenalizedTags(account.id) ??
        const <String, double>{};
    final penalizedTags = <String, double>{};
    for (final entry in rawPenalizedTags.entries) {
      final canonical = canonicalizeTag(entry.key.trim().toLowerCase());
      penalizedTags[canonical] =
          (penalizedTags[canonical] ?? 0.0) + entry.value;
    }

    final rawCandidates = candidatesById.values.toList(growable: false);
    final hiddenByBlacklist = _evaluateBlacklistHiddenIds(
      account: account,
      posts: rawCandidates,
    );

    final scored = <_ScoredCandidate>[];
    for (final post in rawCandidates) {
      if (post.id == seedPost.id) continue;
      if (dismissedIds.contains(post.id)) continue;
      if (!post.isVisibleInPublicFeed) continue;
      if (post.preloadedDetail?.isDeleted == true) continue;
      if (safeOnly && post.rating.trim().toLowerCase() != 's') continue;
      if (hiddenByBlacklist.contains(post.id)) continue;

      scored.add(
        _scoreSuggestionCandidate(
          post: post,
          seedTagWeights: seedTagWeights,
          seedArtists: seedArtists,
          profile: profile,
          penalizedTags: penalizedTags,
          canonicalizeTag: canonicalizeTag,
          queryConsensusHits: candidateHits[post.id] ?? 1,
        ),
      );
    }

    if (scored.isEmpty) {
      return const [];
    }

    final cacheTargetCount = math.min(
      scored.length,
      math.max(48, limit + excludePostIds.length),
    );
    final suggestionArtistCap = math.min(3, math.max(2, (limit / 4).ceil()));
    final reranked = _rerankMmr(
      scored: scored,
      limit: cacheTargetCount,
      artistCap: suggestionArtistCap,
    );
    final rankedPosts = List<PostSummary>.unmodifiable([
      for (final item in reranked) item.post,
    ]);

    if (_postSuggestionsCache.length >= _maxSuggestionsCacheEntries &&
        !_postSuggestionsCache.containsKey(cacheKey)) {
      _postSuggestionsCache.remove(_postSuggestionsCache.keys.first);
    }
    _postSuggestionsCache[cacheKey] = _CachedPostSuggestions(
      posts: rankedPosts,
      createdAt: nowUtc,
      blacklistSignature: blacklistSig,
      signalVersion: signalVersion,
    );

    return rankedPosts
        .where((p) => p.id != seedPost.id && !excludePostIds.contains(p.id))
        .take(limit)
        .toList(growable: false);
  }

  /// Fetches, filters, scores, and diversity-reranks one personalized Feed
  /// page for [account].
  Future<FeedPageResult> fetchFeedPage({
    required SiteAccount account,
    required int page,
    required int limit,
    SearchFilters? filters,
    Set<int> seenPostIds = const {},
    String? queryFilter,
    int? randSeed,
    CancelToken? cancelToken,
    bool forceRefreshProfile = false,
  }) async {
    _throwIfCancelled(cancelToken);
    if (page > FeedQueryPlanner.maxNumericPage) {
      return FeedPageResult(
        posts: const [],
        hasMore: false,
        activeTasteTags: const [],
        reasonTagsByPostId: const {},
        isColdStart: false,
      );
    }

    return E621ApiClient.runWithRequestPriority(
      ApiRequestPriority.high,
      () => _fetchFeedPageInternal(
        account: account,
        page: page,
        limit: limit,
        filters: filters,
        seenPostIds: seenPostIds,
        queryFilter: queryFilter,
        randSeed: randSeed,
        cancelToken: cancelToken,
        forceRefreshProfile: forceRefreshProfile,
      ),
    );
  }

  Future<FeedPageResult> _fetchFeedPageInternal({
    required SiteAccount account,
    required int page,
    required int limit,
    SearchFilters? filters,
    Set<int> seenPostIds = const {},
    String? queryFilter,
    int? randSeed,
    CancelToken? cancelToken,
    bool forceRefreshProfile = false,
  }) async {
    _throwIfCancelled(cancelToken);

    final safePage = math.min(
      FeedQueryPlanner.maxNumericPage,
      math.max(1, page),
    );
    final safeLimit = limit.clamp(1, 100);

    final profile = await _profileBuilder.buildProfile(
      account,
      forceRefresh: forceRefreshProfile,
      cancelToken: cancelToken,
    );
    _throwIfCancelled(cancelToken);

    final armStats = await _signalStore?.getArmStats(account.id);
    final seedPostId = profile.positiveSeedPostIds.isNotEmpty
        ? profile.positiveSeedPostIds[(safePage - 1) %
              profile.positiveSeedPostIds.length]
        : null;

    final plan = _queryPlanner.plan(
      profile: profile,
      account: account,
      page: safePage,
      limit: safeLimit,
      filters: filters,
      queryFilter: queryFilter,
      randSeed: randSeed,
      recentFavoritePostId: seedPostId,
      armStats: armStats,
    );

    final candidatesById = <int, _FeedCandidate>{};
    var apiCallsMade = 0;
    var attemptedRequests = 0;
    final errors = <Object>[];
    var anyArmHitLimit = false;

    void mergePosts(
      List<PostSummary> posts, {
      required FeedArmKind armKind,
      required double armBoost,
    }) {
      for (final rawPost in posts) {
        var post = rawPost;
        if (post.preloadedDetail == null) {
          final cachedDetail = PostViewCache.instance.getDetail(
            account,
            post.id,
          );
          if (cachedDetail != null) {
            post = post.copyWith(preloadedDetail: cachedDetail);
          }
        }
        final existing = candidatesById[post.id];
        if (existing == null) {
          candidatesById[post.id] = _FeedCandidate(
            post: post,
            arms: {armKind},
            armBoost: armBoost,
          );
        } else {
          if (existing.post.preloadedDetail == null &&
              post.preloadedDetail != null) {
            existing.post = post;
          }
          existing.arms.add(armKind);
          existing.armBoost = math.max(existing.armBoost, armBoost);
        }
      }
    }

    Future<void> runArm(PlannedFeedArm arm) async {
      if (apiCallsMade >= maxApiCallsPerPage) return;
      _throwIfCancelled(cancelToken);
      apiCallsMade++;
      attemptedRequests++;
      try {
        final posts = await _apiClient.fetchPosts(
          account: account,
          tags: arm.tagsParam,
          page: '${arm.apiPage}',
          limit: arm.limit,
          lowDataThumbnailMode: false,
          cancelToken: cancelToken,
        );
        if (posts.length >= arm.limit) {
          anyArmHitLimit = true;
        }
        mergePosts(posts, armKind: arm.kind, armBoost: arm.armBoost);
      } on ApiException catch (e) {
        if (e.isCancelled) rethrow;
        errors.add(e);
      } catch (e) {
        errors.add(e);
      }
    }

    // Separate deferred arms (exploration, and freshArtistDiscovery when
    // similar/tags needs budget for optional ID hydration) while staying
    // strictly <= 4 API calls total.
    bool isDeferredArm(PlannedFeedArm arm) {
      if (arm.kind == FeedArmKind.exploration) return true;
      if (plan.useSimilarTagsEndpoint &&
          arm.kind == FeedArmKind.freshArtistDiscovery) {
        return true;
      }
      return false;
    }

    final nonExploreArms = plan.arms
        .where((a) => !isDeferredArm(a))
        .toList(growable: false);
    final exploreArms = plan.arms.where(isDeferredArm).toList(growable: false);

    // Pipeline independent non-exploration arms concurrently so ApiRateLimiter
    // dispatches at safe spacing without sequential RTT stalls.
    await Future.wait([for (final arm in nonExploreArms) runArm(arm)]);

    if (plan.includePopularEndpoint && apiCallsMade < maxApiCallsPerPage) {
      _throwIfCancelled(cancelToken);
      apiCallsMade++;
      attemptedRequests++;
      try {
        final popularPosts = await _trendsAndPopularApi.fetchPopularPosts(
          account: account,
          date: _now().toUtc(),
          scale: PopularScale.day,
          cancelToken: cancelToken,
        );
        mergePosts(popularPosts, armKind: FeedArmKind.coldHot, armBoost: 0.2);
      } on ApiException catch (e) {
        if (e.isCancelled) rethrow;
        errors.add(e);
      } catch (e) {
        errors.add(e);
      }
    }

    if (plan.useSimilarTagsEndpoint &&
        plan.similarSeedPostId != null &&
        apiCallsMade < maxApiCallsPerPage) {
      _throwIfCancelled(cancelToken);
      apiCallsMade++;
      attemptedRequests++;
      try {
        final matches = await _discoveryApi.fetchSimilarByTags(
          account: account,
          postId: plan.similarSeedPostId!,
          limit: math.min(40, math.max(20, safeLimit)),
          cancelToken: cancelToken,
        );
        final unhydratedIds = <int>[];
        final readyPosts = <PostSummary>[];
        for (final match in matches) {
          var post = match.post;
          if (post.preloadedDetail == null) {
            final cached = PostViewCache.instance.getDetail(account, post.id);
            if (cached != null) {
              post = post.copyWith(preloadedDetail: cached);
            }
          }
          if (post.preloadedDetail == null) {
            unhydratedIds.add(post.id);
          }
          readyPosts.add(post);
        }

        if (unhydratedIds.isNotEmpty && apiCallsMade < maxApiCallsPerPage) {
          apiCallsMade++;
          attemptedRequests++;
          try {
            final hydrated = await _apiClient.fetchPostsByIdsExtended(
              account: account,
              ids: unhydratedIds.take(40).toList(growable: false),
              cancelToken: cancelToken,
            );
            final hydratedById = {for (final p in hydrated) p.id: p};
            mergePosts(
              [for (final p in readyPosts) hydratedById[p.id] ?? p],
              armKind: FeedArmKind.expansion,
              armBoost: 0.15,
            );
          } on ApiException catch (e) {
            if (e.isCancelled) rethrow;
            errors.add(e);
            mergePosts(
              readyPosts,
              armKind: FeedArmKind.expansion,
              armBoost: 0.15,
            );
          } catch (e) {
            errors.add(e);
            mergePosts(
              readyPosts,
              armKind: FeedArmKind.expansion,
              armBoost: 0.15,
            );
          }
        } else {
          mergePosts(
            readyPosts,
            armKind: FeedArmKind.expansion,
            armBoost: 0.15,
          );
        }
      } on ApiException catch (e) {
        if (e.isCancelled) rethrow;
        errors.add(e);
      } catch (e) {
        errors.add(e);
      }
    }

    for (final arm in exploreArms) {
      await runArm(arm);
    }

    if (attemptedRequests > 0 && errors.length == attemptedRequests) {
      final first = errors.first;
      if (first is ApiException) {
        throw first;
      }
      throw ApiException('Failed to load Feed: $first');
    }

    // Hard safety, blacklist, dismissed, seen, and client-side filter checks.
    final dismissedIds =
        await _signalStore?.getDismissedPostIds(account.id) ?? const <int>{};
    final rawPenalizedTags =
        await _signalStore?.getPenalizedTags(account.id) ??
        const <String, double>{};
    final recentImpressions =
        await _signalStore?.getRecentImpressions(
          account.id,
          maxAge: const Duration(hours: 72),
        ) ??
        const <int, DateTime>{};
    final viewedIds =
        await _viewHistoryRepository?.loadViewedPostIds(
          accountId: account.id,
        ) ??
        const <int>{};

    // Memoize local tag alias canonicalization per fetchFeedPage() call.
    final canonicalTagCache = <String, String>{};
    String canonicalizeTag(String normalized) {
      return canonicalTagCache.putIfAbsent(
        normalized,
        () => _canonicalizeTag(normalized),
      );
    }

    final penalizedTags = <String, double>{};
    for (final entry in rawPenalizedTags.entries) {
      final canonical = canonicalizeTag(entry.key.trim().toLowerCase());
      penalizedTags[canonical] =
          (penalizedTags[canonical] ?? 0.0) + entry.value;
    }

    final safeOnly = isSafeOnlyHost(account) || profile.safeModeEnabled;
    final rawCandidates = candidatesById.values.toList(growable: false);
    final hiddenByBlacklist = _evaluateBlacklistHiddenIds(
      account: account,
      posts: [for (final c in rawCandidates) c.post],
    );

    final unseenCandidates = <_FeedCandidate>[];
    final viewedFallbackCandidates = <_FeedCandidate>[];

    for (final candidate in rawCandidates) {
      final post = candidate.post;
      if (seenPostIds.contains(post.id)) continue;
      if (dismissedIds.contains(post.id)) continue;
      if (profile.downvotedPostIds.contains(post.id)) continue;
      if (!post.isVisibleInPublicFeed) continue;
      if (post.preloadedDetail?.isDeleted == true) continue;
      if (safeOnly && post.rating.trim().toLowerCase() != 's') continue;
      if (hiddenByBlacklist.contains(post.id)) continue;
      if (!_matchesFiltersAndQuery(
        post,
        filters: filters,
        queryFilter: queryFilter,
      )) {
        continue;
      }

      if (viewedIds.contains(post.id)) {
        viewedFallbackCandidates.add(candidate);
      } else {
        unseenCandidates.add(candidate);
      }
    }

    // Use unseen candidates when available; fall back to viewed only if empty.
    final pool = unseenCandidates.isNotEmpty
        ? unseenCandidates
        : viewedFallbackCandidates;

    _throwIfCancelled(cancelToken);
    final sourceCanContinue =
        safePage < FeedQueryPlanner.maxNumericPage &&
        (anyArmHitLimit || plan.hasUnqueriedFollowedRules);

    if (safePage == 1) {
      _pendingImpressionsByAccount.remove(account.id);
      _sessionTagFatigueByAccount.remove(account.id);
      _sessionArtistFatigueByAccount.remove(account.id);
    }

    if (pool.isEmpty) {
      return FeedPageResult(
        posts: const [],
        hasMore: sourceCanContinue,
        activeTasteTags: profile.topTags.take(12).toList(growable: false),
        reasonTagsByPostId: const {},
        isColdStart: profile.isColdStart,
      );
    }

    final sessionTagFatigue =
        _sessionTagFatigueByAccount[account.id] ?? const <String, double>{};
    final sessionArtistFatigue =
        _sessionArtistFatigueByAccount[account.id] ?? const <String, double>{};

    // Score surviving candidates.
    final nowUtc = _now().toUtc();
    final followedMatcher = CompiledFollowedTagMatcher.fromRules([
      ...profile.followedSingleTags,
      ...profile.combinedFollowedRules,
    ]);
    final hasProtectedPreferences =
        profile.favoriteTagWeights.keys.any(
          (tag) => !FeedProfileBuilder.genericTagStoplist.contains(tag),
        ) ||
        !followedMatcher.isEmpty;
    final scored = <_ScoredCandidate>[];
    for (final candidate in pool) {
      scored.add(
        _scoreCandidate(
          candidate: candidate,
          profile: profile,
          followedMatcher: followedMatcher,
          hasProtectedPreferences: hasProtectedPreferences,
          penalizedTags: penalizedTags,
          sessionTagFatigue: sessionTagFatigue,
          sessionArtistFatigue: sessionArtistFatigue,
          canonicalizeTag: canonicalizeTag,
          isViewed: viewedIds.contains(candidate.post.id),
          lastImpressionAt: recentImpressions[candidate.post.id],
          nowUtc: nowUtc,
        ),
      );
    }

    // Greedy MMR diversity re-ranking + artist cap with narrow-taste backfill.
    final relaxArtistCap = _shouldRelaxArtistCap(
      profile: profile,
      queryFilter: queryFilter,
    );
    final selected = _rerankMmr(
      scored: scored,
      limit: safeLimit,
      artistCap: relaxArtistCap ? null : defaultArtistCapPerPage,
      feedPage: hasProtectedPreferences || !plan.isColdStart ? safePage : null,
    );

    _updateSessionFatigue(account.id, selected);

    if (selected.isNotEmpty && _signalStore != null) {
      final pending = _pendingImpressionsByAccount.putIfAbsent(
        account.id,
        () => {},
      );
      for (final item in selected) {
        pending[item.post.id] = item.arms;
      }
      final excess = pending.length - UserSignalStore.maxImpressionsPerAccount;
      if (excess > 0) {
        for (final id in pending.keys.take(excess).toList()) {
          pending.remove(id);
        }
      }
    }

    final reasonTagsByPostId = <int, List<String>>{
      for (final item in selected)
        if (item.reasonTags.isNotEmpty) item.post.id: item.reasonTags,
    };

    final hasMore =
        sourceCanContinue ||
        (safePage < FeedQueryPlanner.maxNumericPage &&
            scored.length >= safeLimit);

    return FeedPageResult(
      posts: [for (final item in selected) item.post],
      hasMore: hasMore,
      activeTasteTags: profile.topTags.take(12).toList(growable: false),
      reasonTagsByPostId: reasonTagsByPostId,
      isColdStart: profile.isColdStart,
    );
  }

  Set<int> _evaluateBlacklistHiddenIds({
    required SiteAccount account,
    required List<PostSummary> posts,
  }) {
    final repo = _blacklistRepository;
    if (repo == null || !repo.enabled || posts.isEmpty) {
      return const <int>{};
    }

    final List<BlacklistRule> rules;
    final Set<String> disabledLines;
    if (repo.activeAccountId == account.id) {
      rules = repo.rules;
      disabledLines = repo.disabledRuleLines;
    } else {
      rules = BlacklistEngine.parseRules(repo.rawRulesForAccount(account.id));
      disabledLines = const {};
    }

    // Always pass keepHiddenInVisible: false so even in blur mode, blacklisted
    // posts never appear in personalized Feed recommendations.
    final evaluation = BlacklistEngine.evaluatePosts(
      posts,
      rules,
      disabledRuleLines: disabledLines,
      enabled: true,
      keepHiddenInVisible: false,
    );
    return evaluation.hiddenPostIds;
  }

  String _blacklistSignatureFor(String accountId) {
    final repo = _blacklistRepository;
    if (repo == null) return 'none';
    if (!repo.enabled) return 'disabled';
    if (repo.activeAccountId == accountId) {
      return '${repo.enabled}|${repo.rawRules}|${repo.disabledRuleLines.length}';
    }
    return '${repo.enabled}|${repo.rawRulesForAccount(accountId)}';
  }

  void _updateSessionFatigue(
    String accountId,
    List<_ScoredCandidate> selected,
  ) {
    if (selected.isEmpty) return;
    final tagMap = _sessionTagFatigueByAccount.putIfAbsent(
      accountId,
      () => <String, double>{},
    );
    final artistMap = _sessionArtistFatigueByAccount.putIfAbsent(
      accountId,
      () => <String, double>{},
    );

    // Decay prior-page fatigue smoothly before adding current page counts.
    tagMap.updateAll((_, v) => v * 0.70);
    tagMap.removeWhere((_, v) => v < 0.15);
    artistMap.updateAll((_, v) => v * 0.70);
    artistMap.removeWhere((_, v) => v < 0.15);

    for (final item in selected) {
      for (final tag in item.primaryTags) {
        tagMap[tag] = math.min(6.0, (tagMap[tag] ?? 0.0) + 1.0);
      }
      for (final artist in item.artists) {
        artistMap[artist] = math.min(6.0, (artistMap[artist] ?? 0.0) + 1.0);
      }
    }
  }

  double _tagSpecificityWeight(String canonicalTag, PostTagCategory category) {
    final catMult = switch (category) {
      PostTagCategory.character => 1.65,
      PostTagCategory.artist => 1.50,
      PostTagCategory.copyright => 1.45,
      PostTagCategory.species => 1.35,
      PostTagCategory.lore => 1.05,
      PostTagCategory.contributor => 1.05,
      PostTagCategory.general => 1.00,
      PostTagCategory.meta => 0.0,
      PostTagCategory.invalid => 0.0,
    };
    if (catMult <= 0.0) return 0.0;

    final isGeneric = FeedProfileBuilder.genericTagStoplist.contains(
      canonicalTag,
    );
    var postCount = isGeneric ? 1000000 : 1000;
    final repo = _tagDatabaseRepository;
    if (repo != null && repo.hasOpenLocalDatabase) {
      final info = repo.resolveLocalTag(canonicalTag);
      if (info != null) {
        postCount = math.max(1, info.postCount);
      }
    }
    return catMult *
        FeedProfileBuilder.idfWeight(postCount, isGenericStoplist: isGeneric);
  }

  static bool _isValidQueryToken(String tag) {
    if (tag.isEmpty) return false;
    return !tag.contains('*') &&
        !tag.contains(' ') &&
        !tag.contains('(') &&
        !tag.contains(')') &&
        !tag.startsWith('-') &&
        !tag.startsWith('~');
  }

  static double _bayesianQualityPrior(PostSummary post, PostDetail? detail) {
    final volume =
        0.14 * _log10(1.0 + math.max(0, post.score)) +
        0.14 * _log10(1.0 + math.max(0, post.favCount));

    final double upvoteRatio;
    if (detail != null && (detail.scoreUp > 0 || detail.scoreDown > 0)) {
      final up = math.max(0, detail.scoreUp).toDouble();
      final down = math.max(0, detail.scoreDown).toDouble();
      // Bayesian smoothed upvote ratio with prior 8 up / 2 down (0.80 neutral).
      upvoteRatio = (up + 8.0) / (up + down + 10.0);
    } else {
      final posScore = math.max(0, post.score).toDouble();
      upvoteRatio = (posScore + 8.0) / (posScore + 10.0);
    }

    final favs = math.max(0, post.favCount).toDouble();
    final score = math.max(0, post.score).toDouble();
    // Bayesian smoothed fav-to-engagement ratio (prior 6 / 18 = 0.33).
    final favRatio = (favs + 6.0) / (score + favs + 12.0);
    final negScorePenalty = post.score < 0
        ? 0.22 * _log10(1.0 + post.score.abs())
        : 0.0;

    return volume +
        0.35 * (upvoteRatio - 0.50) +
        0.25 * (favRatio - 0.33) -
        negScorePenalty;
  }

  static double _computePairSynergy(
    List<_TagContribution> sortedContributions,
    FeedProfile profile,
  ) {
    if (sortedContributions.length < 2) return 0.0;
    final topCheck = sortedContributions.length > 12
        ? sortedContributions.sublist(0, 12)
        : sortedContributions;
    var pairSum = 0.0;
    final hasPairWeights = profile.tagPairWeights.isNotEmpty;
    for (var i = 0; i < topCheck.length; i++) {
      final a = topCheck[i].tag;
      for (var j = i + 1; j < topCheck.length; j++) {
        final b = topCheck[j].tag;
        if (a == b) continue;
        if (hasPairWeights) {
          final w = profile.tagPairWeights[FeedTagPair.canonicalKey(a, b)];
          if (w != null && w > 0) {
            pairSum += w;
            continue;
          }
        }
        final co = profile.cooccurrence[a]?[b] ?? profile.cooccurrence[b]?[a];
        if (co != null && co > 0) {
          pairSum += co * 0.45;
        }
      }
    }
    if (pairSum <= 0.0) return 0.0;
    return math.min(2.4, 0.55 * math.log(1.0 + pairSum));
  }

  static double _weightedTagJaccard(
    Map<String, double> aWeights,
    Map<String, double> bWeights,
  ) {
    if (aWeights.isEmpty || bWeights.isEmpty) return 0.0;
    var intersectionWeight = 0.0;
    var unionWeight = 0.0;
    for (final entry in aWeights.entries) {
      final bVal = bWeights[entry.key];
      if (bVal != null) {
        intersectionWeight += math.min(entry.value, bVal);
        unionWeight += math.max(entry.value, bVal);
      } else {
        unionWeight += entry.value;
      }
    }
    for (final entry in bWeights.entries) {
      if (!aWeights.containsKey(entry.key)) {
        unionWeight += entry.value;
      }
    }
    if (unionWeight <= 0.0) return 0.0;
    return (intersectionWeight / unionWeight).clamp(0.0, 1.0);
  }

  static String _mediaBucket(PostSummary post) {
    final ext = post.fileExt.trim().toLowerCase();
    if (ext == 'webm' || ext == 'mp4') return 'video';
    if (ext == 'gif' || ext == 'apng') return 'gif';
    return 'image';
  }

  _ScoredCandidate _scoreSuggestionCandidate({
    required PostSummary post,
    required Map<String, double> seedTagWeights,
    required Set<String> seedArtists,
    required FeedProfile profile,
    required Map<String, double> penalizedTags,
    required String Function(String normalized) canonicalizeTag,
    required int queryConsensusHits,
  }) {
    final detail = post.preloadedDetail;
    final postTags = <String>{};
    final distinctiveTags = <String>{};
    final artists = <String>{};
    final candTagWeights = <String, double>{};
    final tagContributions = <_TagContribution>[];

    if (detail != null) {
      for (final entry in detail.tagsByCategory.entries) {
        final category = entry.key;
        for (final rawTag in entry.value) {
          final normalized = rawTag.trim().toLowerCase();
          if (normalized.isEmpty) continue;
          final canonical = canonicalizeTag(normalized);
          postTags.add(canonical);
          if (category == PostTagCategory.artist &&
              !_ignoredArtistTags.contains(canonical)) {
            artists.add(canonical);
          }
          if (category != PostTagCategory.meta &&
              category != PostTagCategory.invalid &&
              !FeedProfileBuilder.metaStoplist.contains(canonical)) {
            final spec = _tagSpecificityWeight(canonical, category);
            if (spec > 0) {
              candTagWeights[canonical] = math.max(
                candTagWeights[canonical] ?? 0.0,
                spec,
              );
              if (!FeedProfileBuilder.genericTagStoplist.contains(canonical)) {
                distinctiveTags.add(canonical);
              }
            }
            final weight =
                profile.tagWeights[canonical] ?? profile.tagWeights[normalized];
            if (weight != null && weight > 0) {
              tagContributions.add(_TagContribution(canonical, weight));
            }
          }
        }
      }
    }

    // 1. Seed-post similarity (60%): weighted tag Jaccard + artist overlap.
    final tagSim = _weightedTagJaccard(seedTagWeights, candTagWeights);
    var artistOverlap = 0.0;
    if (seedArtists.isNotEmpty && artists.isNotEmpty) {
      final shared = artists.where(seedArtists.contains).length;
      if (shared > 0) {
        artistOverlap = shared / math.max(seedArtists.length, artists.length);
      }
    }
    final seedSimilarity = seedArtists.isNotEmpty
        ? (0.75 * tagSim + 0.25 * artistOverlap).clamp(0.0, 1.0)
        : tagSim;

    // 2. User FeedProfile personalized taste score (40%), normalized to [0, 1).
    tagContributions.sort((a, b) => b.weight.compareTo(a.weight));
    var affinitySum = 0.0;
    for (final c in tagContributions) {
      affinitySum += c.weight;
    }
    final lengthNorm =
        1.0 + math.log(1 + math.max(1, postTags.length)) / math.ln2;
    final normalizedAffinity = affinitySum / lengthNorm;
    final pairSynergy = _computePairSynergy(tagContributions, profile);
    var artistBonus = 0.0;
    for (final artist in artists) {
      final w = profile.artistWeights[artist];
      if (w != null && w > 0) {
        artistBonus += 0.25 * math.log(1.0 + w);
      }
    }
    final rawTaste = normalizedAffinity + pairSynergy + artistBonus;
    final tasteNormalized = rawTaste > 0 ? rawTaste / (rawTaste + 2.0) : 0.0;

    // 3. Quality prior + multi-query consensus - negative/dismissal penalties.
    final qualityPrior = _bayesianQualityPrior(post, detail);
    final consensusBonus = queryConsensusHits > 1 ? 0.08 : 0.0;
    final negativePenalty = _computeNegativePenalty(
      postTags: postTags,
      artists: artists,
      profile: profile,
      penalizedTags: penalizedTags,
    );

    final totalScore =
        0.60 * seedSimilarity +
        0.40 * tasteNormalized +
        0.12 * qualityPrior +
        consensusBonus -
        0.35 * negativePenalty;

    final primaryTags = distinctiveTags.take(6).toSet();
    return _ScoredCandidate(
      post: post,
      score: totalScore,
      tags: distinctiveTags.isNotEmpty ? distinctiveTags : postTags,
      primaryTags: primaryTags,
      artists: artists,
      arms: const {},
      reasonTags: [for (final c in tagContributions.take(3)) c.tag],
      mediaBucket: _mediaBucket(post),
      rating: post.rating.trim().toLowerCase(),
    );
  }

  static double _computeNegativePenalty({
    required Set<String> postTags,
    required Set<String> artists,
    required FeedProfile profile,
    required Map<String, double> penalizedTags,
  }) {
    var penalty = 0.0;
    for (final tag in postTags) {
      final storePen = penalizedTags[tag] ?? 0.0;
      final profilePen = profile.negativeTagWeights[tag] ?? 0.0;
      var combined = math.max(storePen, profilePen);
      final isHardNegative = profile.negativeTags.contains(tag);
      if (isHardNegative) {
        combined = math.max(combined, 1.5);
      }
      if (combined <= 0.0) continue;

      final isArtist = artists.contains(tag);
      var tagPenalty = combined * (isArtist ? 0.85 : 0.55);
      if (!isHardNegative && !isArtist) {
        final posWeight = profile.tagWeights[tag] ?? 0.0;
        if (posWeight > 2.0) {
          // Soften incidental negative penalty on a tag the user strongly likes.
          tagPenalty *= 0.40;
        }
      }
      penalty += tagPenalty;
    }
    return penalty;
  }

  _ScoredCandidate _scoreCandidate({
    required _FeedCandidate candidate,
    required FeedProfile profile,
    required CompiledFollowedTagMatcher followedMatcher,
    required bool hasProtectedPreferences,
    required Map<String, double> penalizedTags,
    required Map<String, double> sessionTagFatigue,
    required Map<String, double> sessionArtistFatigue,
    required String Function(String normalized) canonicalizeTag,
    required bool isViewed,
    required DateTime? lastImpressionAt,
    required DateTime nowUtc,
  }) {
    final post = candidate.post;
    final detail = post.preloadedDetail;
    final postTags = <String>{};
    final distinctiveTags = <String>{};
    final artists = <String>{};
    final tagContributions = <_TagContribution>[];

    if (detail != null) {
      for (final entry in detail.tagsByCategory.entries) {
        for (final rawTag in entry.value) {
          final normalized = rawTag.trim().toLowerCase();
          if (normalized.isEmpty) continue;
          final canonical = canonicalizeTag(normalized);
          postTags.add(canonical);
          if (entry.key == PostTagCategory.artist &&
              !_ignoredArtistTags.contains(canonical)) {
            artists.add(canonical);
          }

          if (entry.key != PostTagCategory.meta &&
              entry.key != PostTagCategory.invalid) {
            if (!FeedProfileBuilder.genericTagStoplist.contains(canonical) &&
                !FeedProfileBuilder.metaStoplist.contains(canonical)) {
              distinctiveTags.add(canonical);
            }
            final weight =
                profile.tagWeights[canonical] ?? profile.tagWeights[normalized];
            if (weight != null && weight > 0) {
              tagContributions.add(_TagContribution(canonical, weight));
            }
          }
        }
      }
    }

    var affinitySum = 0.0;
    for (final c in tagContributions) {
      affinitySum += c.weight;
    }
    final lengthNorm =
        1.0 + math.log(1 + math.max(1, postTags.length)) / math.ln2;
    final normalizedAffinity = affinitySum / lengthNorm;
    final followsInterest = followedMatcher.matches(postTags);
    final hasFavoriteAffinity = postTags.any(
      (tag) =>
          !FeedProfileBuilder.genericTagStoplist.contains(tag) &&
          (profile.favoriteTagWeights[tag] ?? 0.0) >= 0.25,
    );
    final isFamiliar =
        followsInterest ||
        hasFavoriteAffinity ||
        (!hasProtectedPreferences && normalizedAffinity >= 0.25);

    tagContributions.sort((a, b) => b.weight.compareTo(a.weight));
    final seenReason = <String>{};
    final reasonTags = <String>[];
    for (final c in tagContributions) {
      if (seenReason.add(c.tag)) {
        reasonTags.add(c.tag);
        if (reasonTags.length >= 3) break;
      }
    }

    // Bigram tag-pair synergy bonus.
    final pairSynergyBonus = _computePairSynergy(tagContributions, profile);

    // Artist affinity bonus from known positive artists.
    var artistAffinityBonus = 0.0;
    for (final artist in artists) {
      final w = profile.artistWeights[artist];
      if (w != null && w > 0) {
        artistAffinityBonus += 0.30 * math.log(1.0 + w);
      }
    }
    artistAffinityBonus = math.min(1.2, artistAffinityBonus);

    // Bayesian smoothed score/fav quality prior.
    final qualityScore = _bayesianQualityPrior(post, detail);

    // Two-stage freshness curve (lively recent lift + smooth 35-day tail).
    var freshnessScore = 0.0;
    final createdAt = detail?.createdAt;
    if (createdAt != null) {
      final ageDays = math.max(
        0.0,
        nowUtc.difference(createdAt.toUtc()).inSeconds / 86400.0,
      );
      freshnessScore =
          0.35 * math.exp(-ageDays / 4.0) + 0.30 * math.exp(-ageDays / 35.0);
    }

    // Multi-arm consensus bonus scales with how many distinct arms surfaced this post.
    final multiArmBonus = candidate.arms.length > 1
        ? 0.25 * (candidate.arms.length - 1).clamp(1, 3)
        : 0.0;

    // Negative feedback from explicit actions.
    final dismissPenalty = _computeNegativePenalty(
      postTags: postTags,
      artists: artists,
      profile: profile,
      penalizedTags: penalizedTags,
    );

    // Cross-page session tag/artist fatigue penalty so scrolling pages stays fresh.
    final primaryTags = <String>{
      ...reasonTags.where(
        (t) => !FeedProfileBuilder.genericTagStoplist.contains(t),
      ),
      ...distinctiveTags.take(4),
    };
    var sessionFatiguePenalty = 0.0;
    if (sessionTagFatigue.isNotEmpty) {
      for (final tag in primaryTags) {
        final fatigue = sessionTagFatigue[tag];
        if (fatigue != null && fatigue > 0) {
          sessionFatiguePenalty += 0.10 * fatigue;
        }
      }
    }
    if (sessionArtistFatigue.isNotEmpty) {
      for (final artist in artists) {
        final fatigue = sessionArtistFatigue[artist];
        if (fatigue != null && fatigue > 0) {
          sessionFatiguePenalty += 0.18 * fatigue;
        }
      }
    }
    sessionFatiguePenalty = math.min(0.90, sessionFatiguePenalty);

    var impressionPenalty = 0.0;
    if (lastImpressionAt != null) {
      final ageHours = math.max(
        0.0,
        nowUtc.difference(lastImpressionAt.toUtc()).inSeconds / 3600.0,
      );
      impressionPenalty = 1.5 * math.exp(-ageHours / 24.0);
    }

    final viewedPenalty = isViewed ? _viewedBackfillPenalty : 0.0;
    final favoriteRepeatPenalty =
        profile.favoritePostIds.contains(post.id) || post.isFavorited
        ? 1.5
        : 0.0;

    final totalScore =
        2.0 * math.log(1.0 + normalizedAffinity) +
        pairSynergyBonus +
        artistAffinityBonus +
        (followsInterest ? 1.5 : 0.0) +
        qualityScore +
        freshnessScore +
        candidate.armBoost +
        multiArmBonus -
        dismissPenalty -
        sessionFatiguePenalty -
        impressionPenalty -
        favoriteRepeatPenalty -
        viewedPenalty;

    return _ScoredCandidate(
      post: post,
      score: totalScore,
      tags: distinctiveTags.isNotEmpty ? distinctiveTags : postTags,
      primaryTags: primaryTags,
      artists: artists,
      arms: candidate.arms,
      reasonTags: reasonTags,
      mediaBucket: _mediaBucket(post),
      rating: post.rating.trim().toLowerCase(),
      isFamiliar: isFamiliar,
      followsInterest: followsInterest,
      isDiscovery:
          detail != null &&
          !isFamiliar &&
          dismissPenalty < 1.0 &&
          candidate.arms.contains(FeedArmKind.exploration),
    );
  }

  String _canonicalizeTag(String normalized) {
    final repo = _tagDatabaseRepository;
    if (repo != null && repo.hasOpenLocalDatabase) {
      final suggestion = repo.resolveLocalTag(normalized);
      if (suggestion != null) return suggestion.name;
    }
    return normalized;
  }

  bool _shouldRelaxArtistCap({
    required FeedProfile profile,
    required String? queryFilter,
  }) {
    if (queryFilter != null && queryFilter.trim().isNotEmpty) {
      for (final raw in queryFilter.trim().split(_whitespaceRe)) {
        final lower = raw.trim().toLowerCase();
        if (lower.startsWith('artist:')) return true;
        if (profile.tagCategories[lower] == PostTagCategory.artist) {
          return true;
        }
      }
    }
    final distinctNonMeta = profile.topTags
        .where(
          (t) =>
              t.category != PostTagCategory.meta &&
              t.category != PostTagCategory.invalid,
        )
        .length;
    return !profile.isColdStart && distinctNonMeta <= 2;
  }

  List<_ScoredCandidate> _rerankMmr({
    required List<_ScoredCandidate> scored,
    required int limit,
    required int? artistCap,
    int? feedPage,
  }) {
    final targetCount = math.min(limit, scored.length);
    if (targetCount == 0) return const [];

    final remaining = List<_ScoredCandidate>.from(scored)
      ..sort((a, b) {
        final cmp = b.score.compareTo(a.score);
        if (cmp != 0) return cmp;
        return b.post.id.compareTo(a.post.id);
      });

    final maxAbsScore = math.max(
      1.0,
      remaining.map((c) => c.score.abs()).reduce(math.max),
    );
    final diversityScale = maxAbsScore * 0.36;

    final selected = <_ScoredCandidate>[];
    final artistCounts = <String, int>{};
    final tagSlotCounts = <String, int>{};
    final skippedForCap = <_ScoredCandidate>[];
    final similarities = <_ScoredCandidate, _SelectionSimilarity>{};

    bool exceedsArtistCap(_ScoredCandidate c) {
      if (artistCap == null || c.artists.isEmpty) return false;
      for (final artist in c.artists) {
        if ((artistCounts[artist] ?? 0) >= artistCap) {
          return true;
        }
      }
      return false;
    }

    void recordSelected(_ScoredCandidate c) {
      selected.add(c);
      for (final artist in c.artists) {
        artistCounts[artist] = (artistCounts[artist] ?? 0) + 1;
      }
      for (final tag in c.primaryTags) {
        tagSlotCounts[tag] = (tagSlotCounts[tag] ?? 0) + 1;
      }
      if (selected.length >= targetCount) return;
      similarities.remove(c);
      for (final candidate in remaining) {
        final similarity = similarities.putIfAbsent(
          candidate,
          _SelectionSimilarity.new,
        );
        similarity.add(_tagJaccard(candidate.tags, c.tags));
      }
    }

    // Phase 1: Greedy MMR respecting artist cap, tag-Jaccard spacing,
    // consecutive tag/artist fatigue, and media/rating variety while keeping
    // the highest-relevance post anchored at slot 0.
    while (selected.length < targetCount && remaining.isNotEmpty) {
      var bestIdx = -1;
      var bestMmr = double.negativeInfinity;

      final lastPicked = selected.isNotEmpty ? selected.last : null;
      final prevPicked = selected.length >= 2
          ? selected[selected.length - 2]
          : null;
      bool Function(_ScoredCandidate)? prefer;
      if (feedPage != null) {
        final discoverySlot =
            selected.length % 10 == 6 ||
            (targetCount < 7 &&
                targetCount > 1 &&
                feedPage % 3 == 0 &&
                selected.length == targetCount - 1);
        if (discoverySlot && remaining.any((c) => c.isDiscovery)) {
          prefer = (c) => c.isDiscovery;
        } else if (selected.length == math.min(2, targetCount - 1) &&
            !selected.any((c) => c.followsInterest) &&
            remaining.any((c) => c.followsInterest)) {
          prefer = (c) => c.followsInterest;
        } else if (remaining.any((c) => c.isFamiliar)) {
          prefer = (c) => c.isFamiliar;
        }
      }
      final enforceArtistCap =
          prefer == null ||
          remaining.any((c) => prefer!(c) && !exceedsArtistCap(c));

      for (var i = 0; i < remaining.length; i++) {
        final candidate = remaining[i];
        if (prefer != null && !prefer(candidate)) continue;
        if (enforceArtistCap && exceedsArtistCap(candidate)) continue;

        if (selected.isEmpty) {
          // Always place the top-relevance eligible post first.
          bestIdx = i;
          break;
        }

        // 1. Tag-Jaccard similarity (with stronger weight for recent consecutive slots).
        final maxSim = similarities[candidate]?.weightedMaximum ?? 0.0;

        // 2. Consecutive & cumulative distinctive tag fatigue penalty.
        var tagFatigue = 0.0;
        if (candidate.primaryTags.isNotEmpty) {
          var consecutiveOverlap = 0;
          var cumulativeFreq = 0.0;
          for (final tag in candidate.primaryTags) {
            if (lastPicked != null && lastPicked.primaryTags.contains(tag)) {
              consecutiveOverlap++;
            }
            cumulativeFreq += tagSlotCounts[tag] ?? 0;
          }
          final avgFreq = cumulativeFreq / candidate.primaryTags.length;
          final consecRatio = consecutiveOverlap / candidate.primaryTags.length;
          tagFatigue = math.min(0.65, 0.22 * consecRatio + 0.06 * avgFreq);
        }

        // 3. Consecutive artist spacing penalty (even below artistCap).
        var artistSpacingPenalty = 0.0;
        if (lastPicked != null &&
            candidate.artists.isNotEmpty &&
            candidate.artists.any(lastPicked.artists.contains)) {
          artistSpacingPenalty = 0.35;
        }

        // 4. Subtle media & rating variety nudge after 2 consecutive identical slots.
        var varietyPenalty = 0.0;
        if (lastPicked != null && prevPicked != null) {
          if (lastPicked.mediaBucket == prevPicked.mediaBucket &&
              candidate.mediaBucket == lastPicked.mediaBucket) {
            varietyPenalty += 0.05;
          }
          if (lastPicked.rating.isNotEmpty &&
              lastPicked.rating == prevPicked.rating &&
              candidate.rating == lastPicked.rating) {
            varietyPenalty += 0.05;
          }
        }

        final combinedDiversityPenalty =
            _mmrLambda * maxSim +
            tagFatigue +
            artistSpacingPenalty +
            varietyPenalty;
        final mmr = candidate.score - diversityScale * combinedDiversityPenalty;
        if (mmr > bestMmr) {
          bestMmr = mmr;
          bestIdx = i;
        }
      }

      if (bestIdx == -1) {
        skippedForCap.addAll(remaining);
        remaining.clear();
        break;
      }

      recordSelected(remaining.removeAt(bestIdx));
    }

    // Phase 2: Backfill up to targetCount if artist cap left slots unfilled.
    if (selected.length < targetCount && skippedForCap.isNotEmpty) {
      skippedForCap.sort((a, b) => b.score.compareTo(a.score));
      for (final candidate in skippedForCap) {
        if (selected.length >= targetCount) break;
        selected.add(candidate);
      }
    }

    return selected;
  }

  static double _tagJaccard(Set<String> a, Set<String> b) {
    if (a.isEmpty || b.isEmpty) return 0.0;
    var intersection = 0;
    final smaller = a.length <= b.length ? a : b;
    final larger = a.length <= b.length ? b : a;
    for (final tag in smaller) {
      if (larger.contains(tag)) intersection++;
    }
    if (intersection == 0) return 0.0;
    final union = a.length + b.length - intersection;
    return union > 0 ? intersection / union : 0.0;
  }

  static bool _matchesFiltersAndQuery(
    PostSummary post, {
    SearchFilters? filters,
    String? queryFilter,
  }) {
    final detail = post.preloadedDetail;

    if (filters != null) {
      if (filters.ratings.isNotEmpty) {
        final rating = post.rating.trim().toLowerCase();
        if (!filters.ratings.contains(rating)) return false;
      }
      if (filters.fileTypes.isNotEmpty) {
        var ext = post.fileExt.trim().toLowerCase();
        if (ext == 'jpeg') ext = 'jpg';
        if (!filters.fileTypes.contains(ext)) return false;
      }
      if (filters.minScore != null && filters.minScore!.isNotEmpty) {
        if (!_matchesNumericExpr(post.score, filters.minScore!)) return false;
      }
      if (filters.minFavs != null && filters.minFavs!.isNotEmpty) {
        if (!_matchesNumericExpr(post.favCount, filters.minFavs!)) return false;
      }
      if (filters.minComments != null &&
          filters.minComments!.isNotEmpty &&
          detail?.commentCount != null) {
        if (!_matchesNumericExpr(detail!.commentCount!, filters.minComments!)) {
          return false;
        }
      }
      if (filters.statuses.isNotEmpty && !filters.statuses.contains('any')) {
        if (!_matchesStatuses(post, filters.statuses)) return false;
      }
      if (filters.ratios.isNotEmpty) {
        if (post.width <= 0 || post.height <= 0) return false;
        final ratio = post.width / post.height;
        final anyMatched = filters.ratios.any(
          (expr) => _matchesNumericExpr(ratio, expr),
        );
        if (!anyMatched) return false;
      }
      if (filters.durations.isNotEmpty) {
        final duration = post.duration;
        if (duration == null) return false;
        final anyMatched = filters.durations.any(
          (expr) => _matchesNumericExpr(duration, expr),
        );
        if (!anyMatched) return false;
      }
      if (filters.fileSizes.isNotEmpty &&
          detail != null &&
          detail.fileSize > 0) {
        final anyMatched = filters.fileSizes.any(
          (expr) => _matchesNumericExpr(
            detail.fileSize,
            expr,
            parseValue: NumericPredicate.parseByteSize,
          ),
        );
        if (!anyMatched) return false;
      }
      if (filters.flags.isNotEmpty && detail != null) {
        for (final flag in filters.flags) {
          if (!_matchesFlagToken(detail, flag.trim().toLowerCase())) {
            return false;
          }
        }
      }
    }

    if (queryFilter != null && queryFilter.trim().isNotEmpty) {
      final postTags = <String>{
        if (detail != null)
          for (final list in detail.tagsByCategory.values)
            for (final t in list) t.trim().toLowerCase(),
      };
      final artistTags = <String>{
        if (detail != null)
          for (final t in detail.artists) t.trim().toLowerCase(),
      };
      final orTypes = <String>{};
      final orRatings = <String>{};
      var ext = post.fileExt.trim().toLowerCase();
      if (ext == 'jpeg') ext = 'jpg';
      final rating = post.rating.trim().toLowerCase();

      for (final raw in queryFilter.trim().split(_whitespaceRe)) {
        final token = raw.trim().toLowerCase();
        if (token.isEmpty || token == '(' || token == ')') continue;
        if (token.startsWith('order:') ||
            token.startsWith('randseed:') ||
            token.startsWith('age:') ||
            token.startsWith('date:')) {
          continue;
        }
        if (token.startsWith('rating:')) {
          final target = token.substring('rating:'.length);
          if (rating != target) return false;
          continue;
        }
        if (token.startsWith('-rating:')) {
          final target = token.substring('-rating:'.length);
          if (rating == target) return false;
          continue;
        }
        if (token.startsWith('~rating:')) {
          orRatings.add(token.substring('~rating:'.length));
          continue;
        }
        if (token.startsWith('type:')) {
          var target = token.substring('type:'.length);
          if (target == 'jpeg') target = 'jpg';
          if (ext != target) return false;
          continue;
        }
        if (token.startsWith('-type:')) {
          var target = token.substring('-type:'.length);
          if (target == 'jpeg') target = 'jpg';
          if (ext == target) return false;
          continue;
        }
        if (token.startsWith('~type:')) {
          var target = token.substring('~type:'.length);
          if (target == 'jpeg') target = 'jpg';
          orTypes.add(target);
          continue;
        }
        if (token.startsWith('score:')) {
          if (!_matchesNumericExpr(
            post.score,
            token.substring('score:'.length),
          )) {
            return false;
          }
          continue;
        }
        if (token.startsWith('favcount:')) {
          if (!_matchesNumericExpr(
            post.favCount,
            token.substring('favcount:'.length),
          )) {
            return false;
          }
          continue;
        }
        if (token.startsWith('comment_count:')) {
          if (detail?.commentCount != null &&
              !_matchesNumericExpr(
                detail!.commentCount!,
                token.substring('comment_count:'.length),
              )) {
            return false;
          }
          continue;
        }
        if (token.startsWith('ratio:')) {
          if (post.width <= 0 || post.height <= 0) return false;
          if (!_matchesNumericExpr(
            post.width / post.height,
            token.substring('ratio:'.length),
          )) {
            return false;
          }
          continue;
        }
        if (token.startsWith('duration:')) {
          if (post.duration == null) return false;
          if (!_matchesNumericExpr(
            post.duration!,
            token.substring('duration:'.length),
          )) {
            return false;
          }
          continue;
        }
        if (token.startsWith('filesize:')) {
          if (detail != null &&
              detail.fileSize > 0 &&
              !_matchesNumericExpr(
                detail.fileSize,
                token.substring('filesize:'.length),
                parseValue: NumericPredicate.parseByteSize,
              )) {
            return false;
          }
          continue;
        }
        if (token.startsWith('status:')) {
          final st = token.substring('status:'.length);
          if (st != 'any' && !_matchesStatuses(post, {st})) return false;
          continue;
        }
        if (_isFlagToken(token)) {
          if (detail != null && !_matchesFlagToken(detail, token)) {
            return false;
          }
          continue;
        }
        if (token.startsWith('artist:')) {
          final artist = token.substring('artist:'.length);
          if (detail == null) continue;
          if (!artistTags.contains(artist)) return false;
          continue;
        }
        if (detail == null) {
          // Cannot verify plain tag predicates without preloadedDetail.
          continue;
        }
        if (token.startsWith('-')) {
          final excluded = token.substring(1);
          if (_matchesTagPattern(postTags, excluded)) return false;
        } else if (!token.startsWith('~')) {
          if (!_matchesTagPattern(postTags, token)) return false;
        }
      }

      if (orTypes.isNotEmpty && !orTypes.contains(ext)) {
        return false;
      }
      if (orRatings.isNotEmpty && !orRatings.contains(rating)) {
        return false;
      }
    }

    return true;
  }

  static bool _isFlagToken(String token) {
    final colon = token.indexOf(':');
    if (colon <= 0) return false;
    final key = token.substring(0, colon);
    return switch (key) {
      'hassource' ||
      'hasdescription' ||
      'inpool' ||
      'isparent' ||
      'ischild' ||
      'ratinglocked' ||
      'notelocked' ||
      'statuslocked' => true,
      _ => false,
    };
  }

  static bool _matchesFlagToken(PostDetail detail, String token) {
    final colon = token.indexOf(':');
    if (colon <= 0) return true;
    final key = token.substring(0, colon);
    final rawVal = token.substring(colon + 1);
    final expected = rawVal == 'true'
        ? true
        : (rawVal == 'false' ? false : null);
    if (expected == null) return true;

    return switch (key) {
      'hassource' => detail.sources.isNotEmpty == expected,
      'hasdescription' => detail.description.trim().isNotEmpty == expected,
      'inpool' => detail.poolIds.isNotEmpty == expected,
      'isparent' =>
        (detail.hasActiveChildren || detail.childIds.isNotEmpty) == expected,
      'ischild' => (detail.parentId != null) == expected,
      'ratinglocked' => detail.isRatingLocked == expected,
      'notelocked' => detail.isNoteLocked == expected,
      'statuslocked' => detail.isStatusLocked == expected,
      _ => true,
    };
  }

  static bool _matchesTagPattern(Set<String> postTags, String pattern) {
    if (!pattern.contains('*')) {
      return postTags.contains(pattern);
    }
    final regex = RegExp(
      '^${RegExp.escape(pattern).replaceAll(r'\*', '.*')}\$',
    );
    for (final tag in postTags) {
      if (regex.hasMatch(tag)) return true;
    }
    return false;
  }

  static bool _matchesStatuses(PostSummary post, Set<String> statuses) {
    final detail = post.preloadedDetail;
    for (final status in statuses) {
      switch (status) {
        case 'pending':
          if (post.isPending || (detail?.isPending ?? false)) return true;
        case 'flagged':
          if (detail?.isFlagged ?? false) return true;
        case 'deleted':
          if (detail?.isDeleted ?? false) return true;
        case 'active':
          if (!post.isPending &&
              !(detail?.isPending ?? false) &&
              !(detail?.isDeleted ?? false)) {
            return true;
          }
      }
    }
    return false;
  }

  static bool _matchesNumericExpr(
    num value,
    String expr, {
    double? Function(String token)? parseValue,
  }) {
    final predicate = NumericPredicate.tryParse(expr, parseValue: parseValue);
    if (predicate == null) return true;
    return predicate.matches(value);
  }

  static double _log10(double x) => math.log(math.max(1.0, x)) / math.ln10;

  static void _throwIfCancelled(CancelToken? cancelToken) {
    if (cancelToken?.isCancelled ?? false) {
      throw const ApiException('Request cancelled.', isCancelled: true);
    }
  }
}

class _FeedCandidate {
  _FeedCandidate({
    required this.post,
    required this.arms,
    required this.armBoost,
  });

  PostSummary post;
  final Set<FeedArmKind> arms;
  double armBoost;
}

class _TagContribution {
  const _TagContribution(this.tag, this.weight);

  final String tag;
  final double weight;
}

class _ScoredCandidate {
  const _ScoredCandidate({
    required this.post,
    required this.score,
    required this.tags,
    required this.primaryTags,
    required this.artists,
    required this.arms,
    required this.reasonTags,
    required this.mediaBucket,
    required this.rating,
    this.isFamiliar = false,
    this.followsInterest = false,
    this.isDiscovery = false,
  });

  final PostSummary post;
  final double score;
  final Set<String> tags;
  final Set<String> primaryTags;
  final Set<String> artists;
  final Set<FeedArmKind> arms;
  final List<String> reasonTags;
  final String mediaBucket;
  final String rating;
  final bool isFamiliar;
  final bool followsInterest;
  final bool isDiscovery;
}

/// Remembers pair similarities as posts are selected, with extra weight on
/// matches against the last four selections.
class _SelectionSimilarity {
  final _recent = <double>[];
  var _olderMaximum = 0.0;

  void add(double similarity) {
    _recent.add(similarity);
    if (_recent.length > 4) {
      _olderMaximum = math.max(_olderMaximum, _recent.removeAt(0));
    }
  }

  double get weightedMaximum => math.min(
    1.0,
    math.max(_olderMaximum * 0.85, _recent.reduce(math.max) * 1.15),
  );
}

class _CachedPostSuggestions {
  const _CachedPostSuggestions({
    required this.posts,
    required this.createdAt,
    required this.blacklistSignature,
    required this.signalVersion,
  });

  final List<PostSummary> posts;
  final DateTime createdAt;
  final String blacklistSignature;
  final int signalVersion;
}
