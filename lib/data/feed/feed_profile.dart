import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:dio/dio.dart';

import '../accounts/site_account.dart';
import '../api/e621_api_client.dart';
import '../api/rate_limiter.dart';
import '../blacklist/blacklist_engine.dart';
import '../blacklist/blacklist_repository.dart';
import '../followed_tags/followed_tag.dart';
import '../followed_tags/followed_tags_repository.dart';
import '../history/view_history_database.dart';
import '../history/view_history_repository.dart';
import '../posts/post_detail.dart';
import '../posts/post_summary.dart';
import '../tags/tag_database_repository.dart';
import 'feed_models.dart';
import 'user_signal_store.dart';

/// Aggregates local signals, view history, followed tags, optional signed-in
/// account hydration, and blacklist exclusions into a [FeedProfile].
class FeedProfileBuilder {
  FeedProfileBuilder({
    required this._signalStore,
    this._viewHistoryRepository,
    this._followedTagsRepository,
    this._tagDatabaseRepository,
    this._blacklistRepository,
    this._apiClient,
    this._enableRemoteHydration = true,
    this._hydrationTtl = const Duration(hours: 6),
    this._profileCacheTtl = const Duration(minutes: 3),
    DateTime Function()? now,
  }) : _now = now ?? (() => DateTime.now().toUtc());

  static const int _isolateRowThreshold = 50;
  static const int _maxTopTags = 40;
  static const int _maxTopTagPairs = 40;
  static const int _maxStoredTagPairWeights = 120;
  static const int _maxCooccurrenceTagsPerPost = 24;
  static const int _maxCooccurrencePosts = 400;
  static const int _maxSeedPostIds = 25;
  static const Duration _searchDebounceWindow = Duration(minutes: 30);
  static const double _shortMomentumHalfLifeDays = 3.5;
  static const double _shortMomentumBoost = 0.65;
  static const double _ln2 = 0.6931471805599453;
  static final RegExp _whitespaceRe = RegExp(r'\s+');
  static final RegExp _lineBreakRe = RegExp(r'[\r\n]+');

  static const Set<String> _knownMetatagPrefixes = {
    'order',
    'rating',
    'score',
    'favcount',
    'type',
    'status',
    'age',
    'date',
    'id',
    'fav',
    'voted',
    'votedup',
    'voteddown',
    'upvote',
    'downvote',
    'pool',
    'set',
    'user',
    'uploader',
    'comment_count',
    'ratio',
    'duration',
    'filesize',
    'width',
    'height',
    'mpixels',
    'tagcount',
    'parent',
    'hassource',
    'inpool',
    'ischild',
    'isparent',
    'locked',
    'randseed',
    'search',
    'md5',
    'source',
    'description',
    'notes',
    'approver',
    'flagger',
    'delreason',
    'disapproved',
  };

  /// Fallback stoplist of ultra-common e621 tags when `tags_v1.sqlite` is not
  /// downloaded yet, preventing generic tags from drowning niche tastes.
  static const Set<String> genericTagStoplist = {
    'anthro',
    'mammal',
    'fur',
    'solo',
    'solo_focus',
    'male',
    'female',
    'intersex',
    'clothed',
    'clothing',
    'hi_res',
    'absurd_res',
    'low_res',
    'digital_media_(artwork)',
    'traditional_media_(artwork)',
    'simple_background',
    'white_background',
    'transparent_background',
    'detailed_background',
    'looking_at_viewer',
    'looking_back',
    'smile',
    'blush',
    'open_mouth',
    'tuft',
    'fangs',
    'claws',
    'paws',
    'tail',
    'ears',
    'hair',
    'eyes',
    'blue_eyes',
    'green_eyes',
    'brown_eyes',
    'red_eyes',
    'yellow_eyes',
    'biped',
    'standing',
    'sitting',
    'lying',
    'full-length_portrait',
    'half-length_portrait',
    'bust_portrait',
    'portrait',
    'headshot_portrait',
    'english_text',
    'text',
    'dialogue',
    'signature',
    'watermark',
    'conditional_dnp',
    'avoid_posting',
    'sound_warning',
    'epilepsy_warning',
    'unknown_artist',
    'third-party_edit',
    '1:1',
    '16:9',
    '4:3',
    '2020',
    '2021',
    '2022',
    '2023',
    '2024',
    '2025',
    '2026',
    'nude',
    'genitals',
    'breasts',
    'nipples',
    'butt',
    'thighs',
    'tail_raised',
    'multicolored_fur',
    'two_tone_fur',
  };

  static const Set<String> metaStoplist = {
    'hi_res',
    'absurd_res',
    'low_res',
    'digital_media_(artwork)',
    'traditional_media_(artwork)',
    'english_text',
    'text',
    'dialogue',
    'signature',
    'watermark',
    'conditional_dnp',
    'avoid_posting',
    'sound_warning',
    'epilepsy_warning',
    'unknown_artist',
    'third-party_edit',
  };

  final UserSignalStore _signalStore;
  final ViewHistoryRepository? _viewHistoryRepository;
  final FollowedTagsRepository? _followedTagsRepository;
  final TagDatabaseRepository? _tagDatabaseRepository;
  final BlacklistRepository? _blacklistRepository;
  final E621ApiClient? _apiClient;
  final bool _enableRemoteHydration;
  final Duration _hydrationTtl;
  final Duration _profileCacheTtl;
  final DateTime Function() _now;

  final Map<String, _CachedFeedProfile> _cache = {};

  /// Clears cached [FeedProfile] for [accountId], or all accounts when omitted.
  void invalidateCache([String? accountId]) {
    if (accountId == null) {
      _cache.clear();
    } else {
      _cache.remove(accountId);
    }
  }

  /// Builds (or returns a fresh cached) [FeedProfile] for [account].
  Future<FeedProfile> buildProfile(
    SiteAccount account, {
    bool forceRefresh = false,
    CancelToken? cancelToken,
  }) async {
    final nowUtc = _now().toUtc();
    final blacklistSignature = _blacklistSignatureFor(account.id);
    final followedRepository = _followedTagsRepository;
    final followedSignature =
        followedRepository?.activeAccount?.id == account.id
        ? Object.hashAll(
            followedRepository!.tags.map(
              (tag) => Object.hash(tag.name, tag.category),
            ),
          )
        : 0;

    if (!forceRefresh) {
      final cached = _cache[account.id];
      if (cached != null &&
          cached.signalVersion == _signalStore.mutationVersion &&
          cached.blacklistSignature == blacklistSignature &&
          cached.followedSignature == followedSignature &&
          nowUtc.difference(cached.createdAt) <= _profileCacheTtl) {
        return cached.profile;
      }
    }

    final safeHostOnly = isSafeOnlyHost(account);
    final signalVersion = _signalStore.mutationVersion;
    final signals = await _signalStore.getRecentSignals(
      account.id,
      limit: 2000,
      types: {
        UserSignalType.favorite,
        UserSignalType.unfavorite,
        UserSignalType.upvote,
        UserSignalType.downvote,
        UserSignalType.clearVote,
        UserSignalType.download,
        UserSignalType.searchQuery,
        UserSignalType.feedDismiss,
      },
    );
    final historyEntries = await _loadHistoryEntries(account.id);
    final followedTags = await _loadFollowedTags(account.id);
    final remoteData = await _loadRemoteHydration(
      account: account,
      safeHostOnly: safeHostOnly,
      cancelToken: cancelToken,
    );

    final effectiveSafeMode = safeHostOnly || remoteData.enableSafeMode;

    // Memoize local SQLite tag lookups per buildProfile() invocation.
    final localTagCache = <String, TagSuggestion?>{};
    _ResolvedTagInfo resolveTag(
      String rawTag, {
      PostTagCategory? hintCategory,
    }) {
      final normalized = _normalizeTag(rawTag);
      if (normalized.isEmpty) {
        return const _ResolvedTagInfo(
          name: '',
          category: PostTagCategory.invalid,
          postCount: 1,
        );
      }
      final dbRepo = _tagDatabaseRepository;
      if (dbRepo != null && dbRepo.hasOpenLocalDatabase) {
        final suggestion = localTagCache.putIfAbsent(
          normalized,
          () => dbRepo.resolveLocalTag(normalized),
        );
        if (suggestion != null) {
          return _ResolvedTagInfo(
            name: suggestion.name,
            category: suggestion.tagCategory,
            postCount: math.max(1, suggestion.postCount),
          );
        }
      }
      final fallbackCategory =
          hintCategory ??
          (metaStoplist.contains(normalized)
              ? PostTagCategory.meta
              : PostTagCategory.general);
      final fallbackCount = genericTagStoplist.contains(normalized)
          ? 1000000
          : 1000;
      return _ResolvedTagInfo(
        name: normalized,
        category: fallbackCategory,
        postCount: fallbackCount,
      );
    }

    // Resolve blacklist rules for this account (alias-canonicalized).
    final blacklistMatcher = _buildBlacklistMatcher(account.id, resolveTag);

    // 1. Track latest favorite/vote states per postId from UserSignalStore
    //    (signals are ordered newest-first), deduplicate downloads per post,
    //    and debounce identical search queries within 30 minutes.
    final latestFavByPost = <int, bool>{};
    final latestVoteByPost = <int, int>{};
    final seenDownloadPostIds = <int>{};
    final lastSearchByNormalizedQuery = <String, DateTime>{};
    final explicitlyDismissedTags = <String>{};
    final uncancelledUnfavEvents = <UserSignalEvent>[];
    final otherSignals = <UserSignalEvent>[];

    for (final event in signals) {
      final postId = event.postId;
      switch (event.type) {
        case UserSignalType.favorite:
          if (postId != null && !latestFavByPost.containsKey(postId)) {
            latestFavByPost[postId] = true;
            otherSignals.add(event);
          } else if (postId == null) {
            otherSignals.add(event);
          }
        case UserSignalType.unfavorite:
          if (postId != null && !latestFavByPost.containsKey(postId)) {
            latestFavByPost[postId] = false;
            uncancelledUnfavEvents.add(event);
          }
        case UserSignalType.upvote:
          if (postId != null && !latestVoteByPost.containsKey(postId)) {
            latestVoteByPost[postId] = 1;
            otherSignals.add(event);
          } else if (postId == null) {
            otherSignals.add(event);
          }
        case UserSignalType.downvote:
          if (postId != null && !latestVoteByPost.containsKey(postId)) {
            latestVoteByPost[postId] = -1;
            otherSignals.add(event);
          } else if (postId == null) {
            otherSignals.add(event);
          }
        case UserSignalType.clearVote:
          if (postId != null && !latestVoteByPost.containsKey(postId)) {
            latestVoteByPost[postId] = 0;
          }
        case UserSignalType.download:
          if (postId != null && !seenDownloadPostIds.add(postId)) {
            continue;
          }
          otherSignals.add(event);
        case UserSignalType.searchQuery:
          final normQuery = (event.queryText ?? '')
              .trim()
              .toLowerCase()
              .replaceAll(_whitespaceRe, ' ');
          if (normQuery.isNotEmpty) {
            final prevTime = lastSearchByNormalizedQuery[normQuery];
            if (prevTime != null &&
                prevTime.difference(event.createdAt).abs() <
                    _searchDebounceWindow) {
              continue;
            }
            lastSearchByNormalizedQuery[normQuery] = event.createdAt;
          }
          otherSignals.add(event);
        case UserSignalType.feedDismiss:
          if (postId == null) {
            for (final rawTag in event.tags) {
              final resolved = resolveTag(rawTag);
              if (resolved.name.isNotEmpty) {
                explicitlyDismissedTags.add(resolved.name);
              }
            }
          }
          otherSignals.add(event);
        case UserSignalType.viewerOpen:
        case UserSignalType.feedImpression:
          break;
      }
    }

    // Track per-tag metadata & weights.
    final rawTagScores = <String, double>{};
    final favoriteTagScores = <String, double>{};
    final searchTagScores = <String, double>{};
    final favoritePostIds = <int>{
      for (final entry in latestFavByPost.entries)
        if (entry.value) entry.key,
    };
    final downvotedPostIds = <int>{
      for (final entry in latestVoteByPost.entries)
        if (entry.value < 0) entry.key,
    };
    final negativeTagWeights = <String, double>{};
    final tagCategories = <String, PostTagCategory>{};
    final tagPostCounts = <String, int>{};
    final tagSources = <String, String>{};
    final positivePosts = <int, _PostSignalBundle>{};
    final seedPostOrder = <int>[];
    final seenSeedPosts = <int>{};

    void recordSeedPost(int postId) {
      if (seedPostOrder.length < _maxSeedPostIds && seenSeedPosts.add(postId)) {
        seedPostOrder.add(postId);
      }
    }

    void accumulateTag({
      required String rawTag,
      required double eventWeight,
      required DateTime eventTime,
      required double halfLifeDays,
      required String source,
      bool recencyMomentum = false,
      PostTagCategory? hintCategory,
      List<String>? postResolvedCollector,
    }) {
      final info = resolveTag(rawTag, hintCategory: hintCategory);
      if (info.name.isEmpty) return;

      tagCategories[info.name] = info.category;
      tagPostCounts[info.name] = info.postCount;
      tagSources.putIfAbsent(info.name, () => source);

      final ageDays = math.max(
        0.0,
        nowUtc.difference(eventTime.toUtc()).inSeconds / 86400.0,
      );
      final decay = _decayWithMomentum(
        ageDays,
        halfLifeDays,
        hasShortMomentum: recencyMomentum,
      );
      final catWeight = _categoryWeight(info.category);
      final idf = idfWeight(
        info.postCount,
        isGenericStoplist: genericTagStoplist.contains(info.name),
      );

      if (eventWeight < 0) {
        // Negative signals apply proportionally and feed smooth negativeTagWeights.
        final penalty =
            eventWeight * decay * (catWeight == 0 ? 1.0 : catWeight) * idf;
        rawTagScores[info.name] = (rawTagScores[info.name] ?? 0.0) + penalty;
        negativeTagWeights[info.name] =
            (negativeTagWeights[info.name] ?? 0.0) + penalty.abs();
        return;
      }

      if (catWeight <= 0.0) {
        return;
      }

      final isFavorite = switch (source) {
        'favorite' || 'fav' || 'site_favorite' => true,
        _ => false,
      };
      final delta =
          eventWeight *
          (isFavorite ? math.max(0.20, decay) : decay) *
          catWeight *
          idf;
      if (source == 'search') {
        searchTagScores[info.name] =
            (searchTagScores[info.name] ?? 0.0) + delta;
      } else {
        rawTagScores[info.name] = (rawTagScores[info.name] ?? 0.0) + delta;
      }
      if (isFavorite) {
        favoriteTagScores[info.name] =
            (favoriteTagScores[info.name] ?? 0.0) + delta;
      }

      if (postResolvedCollector != null &&
          delta > 0 &&
          !blacklistMatcher.matches(info.name) &&
          !explicitlyDismissedTags.contains(info.name)) {
        postResolvedCollector.add(info.name);
      }
    }

    // 2. Process active UserSignalStore events.
    for (final event in [...otherSignals, ...uncancelledUnfavEvents]) {
      final double baseWeight;
      final double halfLife;
      final String source;
      var recencyMomentum = false;
      switch (event.type) {
        case UserSignalType.favorite:
          baseWeight = 5.0;
          halfLife = 60.0;
          source = 'favorite';
          recencyMomentum = true;
          if (event.postId != null) recordSeedPost(event.postId!);
        case UserSignalType.upvote:
          baseWeight = 3.5;
          halfLife = 45.0;
          source = 'upvote';
          recencyMomentum = true;
          if (event.postId != null) recordSeedPost(event.postId!);
        case UserSignalType.download:
          baseWeight = 3.0;
          halfLife = 45.0;
          source = 'download';
          recencyMomentum = true;
        case UserSignalType.searchQuery:
          baseWeight = 0.8;
          halfLife = 21.0;
          source = 'search';
          recencyMomentum = true;
        case UserSignalType.downvote:
          baseWeight = -3.0;
          halfLife = 45.0;
          source = 'downvote';
        case UserSignalType.feedDismiss:
          baseWeight = event.postId == null ? -5.0 : -2.0;
          halfLife = event.postId == null ? 60.0 : 45.0;
          source = 'dismiss';
        case UserSignalType.unfavorite:
          baseWeight = -0.9;
          halfLife = 21.0;
          source = 'unfavorite';
        case UserSignalType.clearVote:
        case UserSignalType.viewerOpen:
        case UserSignalType.feedImpression:
          continue;
      }

      final Iterable<String> rawTags;
      if (event.type == UserSignalType.searchQuery) {
        final queryTokens = _extractSearchTokens(event.queryText);
        rawTags = {...event.tags, ...queryTokens};
      } else {
        rawTags = event.tags;
      }

      final resolvedForPost = event.postId != null && baseWeight > 0
          ? <String>[]
          : null;
      for (final rawTag in rawTags) {
        accumulateTag(
          rawTag: rawTag,
          eventWeight: baseWeight,
          eventTime: event.createdAt,
          halfLifeDays: halfLife,
          source: source,
          recencyMomentum: recencyMomentum,
          postResolvedCollector: resolvedForPost,
        );
      }

      if (event.postId != null &&
          baseWeight > 0 &&
          resolvedForPost != null &&
          resolvedForPost.isNotEmpty) {
        final ageDays = math.max(
          0.0,
          nowUtc.difference(event.createdAt.toUtc()).inSeconds / 86400.0,
        );
        final strength =
            baseWeight *
            _decayWithMomentum(
              ageDays,
              halfLife,
              hasShortMomentum: recencyMomentum,
            );
        final existing = positivePosts[event.postId!];
        if (existing == null) {
          positivePosts[event.postId!] = _PostSignalBundle(
            strength: strength,
            tags: resolvedForPost.toSet(),
          );
        } else {
          existing.strength += strength;
          existing.tags.addAll(resolvedForPost);
        }
      }
    }

    // Use only explicit favorite and vote state from legacy history.
    // The remote snapshot supplies the same state when available.
    // History has view times only, so legacy actions use fixed weights.
    const legacyFavoriteWeight = 3.0;
    const legacyUpvoteWeight = 2.0;
    final historySeedPostIds = <int>{};
    final remoteFavorites = <int>{
      for (final post in remoteData.posts)
        if (post.source == 'fav') post.id,
    };
    final remoteUpvotes = <int>{
      for (final post in remoteData.posts)
        if (post.source == 'upvote') post.id,
    };
    for (final row in historyEntries) {
      final postId = row.postId;
      final bool isFav = latestFavByPost[postId] ?? row.isFavorited;
      final int vote = latestVoteByPost[postId] ?? row.ourScore;

      final hasSignalFav =
          latestFavByPost.containsKey(postId) ||
          remoteFavorites.contains(postId);
      final hasSignalVote =
          latestVoteByPost.containsKey(postId) ||
          remoteUpvotes.contains(postId);

      if (isFav) favoritePostIds.add(postId);
      if (vote < 0) downvotedPostIds.add(postId);

      // Prefer the tagged action or the server snapshot if it is available.
      if (isFav && !hasSignalFav && row.tags.isNotEmpty) {
        final collected = <String>[];
        for (final tag in row.tags) {
          accumulateTag(
            rawTag: tag,
            eventWeight: legacyFavoriteWeight,
            eventTime: nowUtc,
            halfLifeDays: 60.0,
            source: 'favorite',
            postResolvedCollector: collected,
          );
        }
        if (collected.isNotEmpty) {
          historySeedPostIds.add(postId);
          final bundle = positivePosts.putIfAbsent(
            postId,
            () => _PostSignalBundle(strength: 0, tags: {}),
          );
          bundle.strength += legacyFavoriteWeight;
          bundle.tags.addAll(collected);
        }
      }

      if (vote > 0 && !hasSignalVote && row.tags.isNotEmpty) {
        final collected = <String>[];
        for (final tag in row.tags) {
          accumulateTag(
            rawTag: tag,
            eventWeight: legacyUpvoteWeight,
            eventTime: nowUtc,
            halfLifeDays: 45.0,
            source: 'upvote',
            postResolvedCollector: collected,
          );
        }
        if (collected.isNotEmpty) {
          historySeedPostIds.add(postId);
          final bundle = positivePosts.putIfAbsent(
            postId,
            () => _PostSignalBundle(strength: 0, tags: {}),
          );
          bundle.strength += legacyUpvoteWeight;
          bundle.tags.addAll(collected);
        }
      } else if (vote < 0 && !hasSignalVote && row.tags.isNotEmpty) {
        for (final tag in row.tags) {
          accumulateTag(
            rawTag: tag,
            eventWeight: -3.0,
            eventTime: nowUtc,
            halfLifeDays: 45.0,
            source: 'downvote',
          );
        }
      }
    }

    // 4. Process FollowedTagsRepository (single tags + combined AND rules).
    final followedSingleTags = <String>[];
    final combinedFollowedRules = <String>[];
    final extraCooccurrencePairs = <List<String>>[];
    var usableCombinedFollowedCount = 0;

    for (final followed in followedTags) {
      final normalizedRule = normalizeFollowedTagRule(followed.name);
      if (normalizedRule.isEmpty) continue;

      if (isCombinedFollowedTagRule(normalizedRule)) {
        final positiveTokens = <String>[];
        final canonicalRuleTokens = <String>[];
        var exactRule = true;
        for (final token in normalizedRule.split(' ')) {
          final excluded = token.startsWith('-');
          final name = excluded ? token.substring(1) : token;
          if (name.isEmpty ||
              name.startsWith('~') ||
              name.contains('*') ||
              name == '(' ||
              name == ')' ||
              _isSearchMetatag(name)) {
            exactRule = false;
            continue;
          }
          final resolved = resolveTag(name);
          canonicalRuleTokens.add(
            excluded ? '-${resolved.name}' : resolved.name,
          );
          if (excluded) continue;
          if (resolved.name.isEmpty ||
              _categoryWeight(resolved.category) <= 0 ||
              blacklistMatcher.matches(resolved.name) ||
              explicitlyDismissedTags.contains(resolved.name)) {
            exactRule = false;
            continue;
          }
          accumulateTag(
            rawTag: resolved.name,
            eventWeight: 1.0,
            eventTime: nowUtc,
            halfLifeDays: 180.0,
            source: 'followed',
          );
          positiveTokens.add(resolved.name);
        }
        if (exactRule && positiveTokens.isNotEmpty) {
          usableCombinedFollowedCount++;
          combinedFollowedRules.add(canonicalRuleTokens.toSet().join(' '));
        }
        if (positiveTokens.length >= 2) {
          extraCooccurrencePairs.add(positiveTokens);
        }
      } else if (!normalizedRule.startsWith('-') &&
          !normalizedRule.contains('*') &&
          !_isSearchMetatag(normalizedRule)) {
        final hintCategory = followed.category != 0
            ? followed.tagCategory
            : null;
        final resolved = resolveTag(normalizedRule, hintCategory: hintCategory);
        if (resolved.name.isNotEmpty &&
            _categoryWeight(resolved.category) > 0) {
          followedSingleTags.add(resolved.name);
        }
        accumulateTag(
          rawTag: normalizedRule,
          eventWeight: 6.0,
          eventTime: nowUtc,
          halfLifeDays: 180.0,
          source: 'followed',
          hintCategory: hintCategory,
        );
      }
    }

    // 5. Process optional signed-in remote hydration.
    var usableFavoriteTagCount = 0;
    for (final rawTag in remoteData.favoriteTags) {
      final resolved = resolveTag(rawTag);
      if (resolved.name.isNotEmpty &&
          _categoryWeight(resolved.category) > 0 &&
          !blacklistMatcher.matches(resolved.name) &&
          !explicitlyDismissedTags.contains(resolved.name)) {
        usableFavoriteTagCount++;
      }
      accumulateTag(
        rawTag: rawTag,
        eventWeight: 5.0,
        eventTime: nowUtc,
        halfLifeDays: 180.0,
        source: 'site_favorite',
      );
    }
    for (final post in remoteData.posts) {
      if (effectiveSafeMode && post.rating.trim().toLowerCase() != 's') {
        continue;
      }
      final isFavorite = post.source == 'fav';
      if (isFavorite) {
        if (latestFavByPost[post.id] == false) continue;
        favoritePostIds.add(post.id);
        if (latestFavByPost.containsKey(post.id)) continue;
      } else if (latestVoteByPost.containsKey(post.id)) {
        continue;
      }
      final weight = isFavorite ? 5.0 : 3.0;
      final halfLife = post.source == 'fav' ? 60.0 : 45.0;
      final collected = <String>[];
      for (final entry in post.tagsByCategory.entries) {
        final cat = PostTagCategory.fromApiId(entry.key);
        for (final tag in entry.value) {
          accumulateTag(
            rawTag: tag,
            eventWeight: weight,
            eventTime: nowUtc,
            halfLifeDays: halfLife,
            source: post.source,
            hintCategory: cat,
            postResolvedCollector: collected,
          );
        }
      }
      if (collected.isNotEmpty) {
        recordSeedPost(post.id);
        final bundle = positivePosts.putIfAbsent(
          post.id,
          () => _PostSignalBundle(strength: 0, tags: {}),
        );
        bundle.strength += weight;
        bundle.tags.addAll(collected);
      }
    }

    // Remove any postId from positivePosts if it was explicitly dismissed or net-downvoted.
    for (final event in signals) {
      final pid = event.postId;
      if (pid == null) continue;
      if (event.type == UserSignalType.feedDismiss ||
          latestVoteByPost[pid] == -1) {
        positivePosts.remove(pid);
      }
    }
    for (final postId in historySeedPostIds) {
      if (positivePosts.containsKey(postId)) recordSeedPost(postId);
    }

    for (final entry in searchTagScores.entries) {
      final weakWeight = math.min(0.6, entry.value);
      rawTagScores[entry.key] = (rawTagScores[entry.key] ?? 0.0) + weakWeight;
    }

    // 6. Compute negativeTags & filter blacklisted / negative tags from positive pool.
    final negativeTags = <String>{
      ...blacklistMatcher.exactTags,
      ...explicitlyDismissedTags,
    };
    final positiveWeights = <String, double>{};

    for (final entry in rawTagScores.entries) {
      final tag = entry.key;
      final score = entry.value;
      if (blacklistMatcher.matches(tag) ||
          explicitlyDismissedTags.contains(tag)) {
        negativeTags.add(tag);
        continue;
      }
      if (score <= -1.5) {
        negativeTags.add(tag);
        continue;
      }
      if (score > 0) {
        positiveWeights[tag] = score;
      }
    }

    followedSingleTags.removeWhere(
      (tag) => negativeTags.contains(tag) || blacklistMatcher.matches(tag),
    );

    // 7. Build local tag co-occurrence graph (Ochiai/Cosine normalized,
    //    capped at top 400 positive posts) + high-signal bigram tag pairs +
    //    combined followed rules.
    final rawCooccurrence = <String, Map<String, double>>{};
    final rawPairWeights = <String, double>{};
    final rawPairCounts = <String, int>{};
    final rawPairTags = <String, (String, String)>{};
    final tagSupport = <String, double>{};

    void addRawCooccurrenceEdge(String a, String b, double weight) {
      if (a == b || weight <= 0) return;
      if (negativeTags.contains(a) || negativeTags.contains(b)) return;
      if (blacklistMatcher.matches(a) || blacklistMatcher.matches(b)) return;
      final mapA = rawCooccurrence.putIfAbsent(a, () => <String, double>{});
      mapA[b] = (mapA[b] ?? 0.0) + weight;
    }

    void addRawBigramPair(String a, String b, double weight) {
      if (a == b || weight <= 0) return;
      if (negativeTags.contains(a) || negativeTags.contains(b)) return;
      if (blacklistMatcher.matches(a) || blacklistMatcher.matches(b)) return;
      final first = a.compareTo(b) <= 0 ? a : b;
      final second = a.compareTo(b) <= 0 ? b : a;
      final key = '$first|$second';
      rawPairWeights[key] = (rawPairWeights[key] ?? 0.0) + weight;
      rawPairCounts[key] = (rawPairCounts[key] ?? 0) + 1;
      rawPairTags[key] = (first, second);
    }

    final cooccurrenceBundles =
        positivePosts.values
            .where((b) => b.strength > 0 && b.tags.length >= 2)
            .toList(growable: false)
          ..sort((a, b) => b.strength.compareTo(a.strength));

    for (final bundle in cooccurrenceBundles.take(_maxCooccurrencePosts)) {
      final eligible =
          bundle.tags
              .where(
                (t) =>
                    positiveWeights.containsKey(t) && !negativeTags.contains(t),
              )
              .toList(growable: false)
            ..sort(
              (a, b) =>
                  (positiveWeights[b] ?? 0).compareTo(positiveWeights[a] ?? 0),
            );
      final capped = eligible
          .take(_maxCooccurrenceTagsPerPost)
          .toList(growable: false);
      if (capped.length < 2) continue;
      for (final tag in capped) {
        tagSupport[tag] = (tagSupport[tag] ?? 0.0) + bundle.strength;
      }
      final includeInBigrams = bundle.strength >= 0.75;
      for (var i = 0; i < capped.length; i++) {
        final a = capped[i];
        for (var j = 0; j < capped.length; j++) {
          if (i == j) continue;
          addRawCooccurrenceEdge(a, capped[j], bundle.strength);
        }
        if (includeInBigrams) {
          for (var j = i + 1; j < capped.length; j++) {
            addRawBigramPair(a, capped[j], bundle.strength);
          }
        }
      }
    }

    for (final pair in extraCooccurrencePairs) {
      final eligiblePair = pair
          .where(
            (t) => !negativeTags.contains(t) && !blacklistMatcher.matches(t),
          )
          .toSet()
          .toList(growable: false);
      if (eligiblePair.length < 2) continue;
      for (final tag in eligiblePair) {
        tagSupport[tag] = (tagSupport[tag] ?? 0.0) + 3.0;
      }
      for (var i = 0; i < eligiblePair.length; i++) {
        for (var j = 0; j < eligiblePair.length; j++) {
          if (i == j) continue;
          addRawCooccurrenceEdge(eligiblePair[i], eligiblePair[j], 3.0);
        }
        for (var j = i + 1; j < eligiblePair.length; j++) {
          addRawBigramPair(eligiblePair[i], eligiblePair[j], 3.5);
        }
      }
    }

    final cooccurrence = <String, Map<String, double>>{};
    for (final entry in rawCooccurrence.entries) {
      final a = entry.key;
      final supA = tagSupport[a] ?? 1.0;
      final normalizedNeighbors = <String, double>{};
      for (final neighbor in entry.value.entries) {
        final b = neighbor.key;
        final supB = tagSupport[b] ?? 1.0;
        final idfB = idfWeight(
          tagPostCounts[b] ?? 1000,
          isGenericStoplist: genericTagStoplist.contains(b),
        );
        final ochiai =
            neighbor.value / (math.sqrt(math.max(0.0, supA * supB)) + 2.0);
        final weighted = ochiai * idfB;
        if (weighted > 0) {
          normalizedNeighbors[b] = weighted;
        }
      }
      if (normalizedNeighbors.isNotEmpty) {
        cooccurrence[a] = normalizedNeighbors;
      }
    }

    // Score bigram tag pairs combining Ochiai tightness, co-occurrence count,
    // category-pair synergy (character+species, artist+species, etc.), and
    // geometric-mean IDF specificity so generic pairs never dominate.
    final rankedPairs = <FeedTagPair>[];
    for (final entry in rawPairWeights.entries) {
      final tags = rawPairTags[entry.key];
      if (tags == null) continue;
      final a = tags.$1;
      final b = tags.$2;
      final supA = tagSupport[a] ?? 1.0;
      final supB = tagSupport[b] ?? 1.0;
      final idfA = idfWeight(
        tagPostCounts[a] ?? 1000,
        isGenericStoplist: genericTagStoplist.contains(a),
      );
      final idfB = idfWeight(
        tagPostCounts[b] ?? 1000,
        isGenericStoplist: genericTagStoplist.contains(b),
      );
      final catA = tagCategories[a] ?? PostTagCategory.general;
      final catB = tagCategories[b] ?? PostTagCategory.general;
      final pairSynergy = _pairCategorySynergy(catA, catB);
      final ochiai =
          entry.value / (math.sqrt(math.max(0.0, supA * supB)) + 1.5);
      final countBoost =
          1.0 + 0.6 * math.log(1.0 + (rawPairCounts[entry.key] ?? 1));
      final specificity = math.sqrt(idfA * idfB);
      final weight = ochiai * countBoost * pairSynergy * specificity;
      if (weight > 0) {
        // Order pair so the higher-weight / more distinctive tag appears first.
        final wA = positiveWeights[a] ?? 0.0;
        final wB = positiveWeights[b] ?? 0.0;
        rankedPairs.add(
          FeedTagPair(
            first: wA >= wB ? a : b,
            second: wA >= wB ? b : a,
            weight: weight,
          ),
        );
      }
    }
    rankedPairs.sort((a, b) {
      final cmp = b.weight.compareTo(a.weight);
      if (cmp != 0) return cmp;
      return a.key.compareTo(b.key);
    });
    final topTagPairs = rankedPairs
        .take(_maxTopTagPairs)
        .toList(growable: false);
    final tagPairWeights = <String, double>{
      for (final pair in rankedPairs.take(_maxStoredTagPairWeights))
        pair.key: pair.weight,
    };

    // Extract known artist affinities.
    final artistWeights = <String, double>{
      for (final entry in positiveWeights.entries)
        if (tagCategories[entry.key] == PostTagCategory.artist &&
            !metaStoplist.contains(entry.key))
          entry.key: entry.value,
    };

    // 8. Rank top tags.
    final topTags =
        [
          for (final entry in positiveWeights.entries)
            FeedTopTag(
              name: entry.key,
              weight: entry.value,
              category: tagCategories[entry.key] ?? PostTagCategory.general,
              source: tagSources[entry.key],
            ),
        ]..sort((a, b) {
          final cmp = b.weight.compareTo(a.weight);
          if (cmp != 0) return cmp;
          return a.name.compareTo(b.name);
        });

    final cappedTopTags = topTags.take(_maxTopTags).toList(growable: false);
    final positivePostCount = positivePosts.length;
    final usableFollowedCount =
        followedSingleTags.length + usableCombinedFollowedCount;
    final isColdStart =
        positiveWeights.isEmpty ||
        (positivePostCount < 5 &&
            usableFollowedCount == 0 &&
            usableFavoriteTagCount == 0);

    final profile = FeedProfile(
      accountId: account.id,
      topTags: cappedTopTags,
      tagWeights: positiveWeights,
      tagCategories: tagCategories,
      cooccurrence: cooccurrence,
      negativeTags: negativeTags,
      positivePostCount: positivePostCount,
      isColdStart: isColdStart,
      safeModeEnabled: effectiveSafeMode,
      followedSingleTags: followedSingleTags,
      combinedFollowedRules: [
        for (final rule in combinedFollowedRules)
          if (!rule.split(' ').any(negativeTags.contains)) rule,
      ],
      favoriteTagWeights: {
        for (final entry in favoriteTagScores.entries)
          if (positiveWeights.containsKey(entry.key)) entry.key: entry.value,
      },
      favoritePostIds: favoritePostIds,
      downvotedPostIds: downvotedPostIds,
      positiveSeedPostIds: seedPostOrder,
      topTagPairs: topTagPairs,
      tagPairWeights: tagPairWeights,
      artistWeights: artistWeights,
      negativeTagWeights: negativeTagWeights,
      builtAt: nowUtc,
    );

    _cache[account.id] = _CachedFeedProfile(
      profile: profile,
      createdAt: nowUtc,
      signalVersion: signalVersion,
      blacklistSignature: blacklistSignature,
      followedSignature: followedSignature,
    );

    return profile;
  }

  Future<List<_HistoryRowEntry>> _loadHistoryEntries(String accountId) async {
    final repo = _viewHistoryRepository;
    if (repo == null) return const [];
    final rows = await repo.loadFeedHistorySignals(
      accountId,
      limit: ViewHistoryDatabase.maxEntriesPerAccount,
    );
    if (rows.isEmpty) return const [];

    if (rows.length > _isolateRowThreshold) {
      final parsed = await Isolate.run(() => _parseHistoryRows(rows));
      return parsed;
    }
    return _parseHistoryRows(rows);
  }

  static List<_HistoryRowEntry> _parseHistoryRows(
    List<Map<String, dynamic>> rows,
  ) {
    final entries = <_HistoryRowEntry>[];
    for (final row in rows) {
      final postId = (row['post_id'] as num?)?.toInt();
      if (postId == null || postId <= 0) continue;
      var isFavorited = (row['is_favorited'] as num?)?.toInt() == 1;
      var ourScore = 0;
      final rawSummary = row['summary_json'] as String?;
      if (rawSummary != null && rawSummary.isNotEmpty) {
        try {
          final decoded = jsonDecode(rawSummary);
          if (decoded is Map) {
            isFavorited = isFavorited || decoded['is_favorited'] == true;
            ourScore = (decoded['our_score'] as num?)?.toInt() ?? 0;
          }
        } catch (_) {}
      }
      if (!isFavorited && ourScore == 0) continue;

      var tags = const <String>[];
      final rawTags = row['tags_json'] as String?;
      if (rawTags != null && rawTags.isNotEmpty) {
        try {
          final decoded = jsonDecode(rawTags);
          if (decoded is List) {
            tags = [
              for (final item in decoded)
                if (item is String && item.trim().isNotEmpty)
                  item.trim().toLowerCase(),
            ];
          }
        } catch (_) {}
      }

      entries.add(
        _HistoryRowEntry(
          postId: postId,
          isFavorited: isFavorited,
          ourScore: ourScore,
          tags: tags,
        ),
      );
    }
    return entries;
  }

  Future<List<FollowedTag>> _loadFollowedTags(String accountId) async {
    final repo = _followedTagsRepository;
    if (repo == null) return const [];
    if (repo.activeAccount?.id == accountId) {
      return repo.tags;
    }
    try {
      final backup = await repo.exportAllForBackup();
      final localRows = backup['local_followed_tags'];
      if (localRows is! List) return const [];
      final out = <FollowedTag>[];
      for (final row in localRows) {
        if (row is! Map || row['account_id'] != accountId) continue;
        final name = (row['name'] as String?)?.trim();
        if (name == null || name.isEmpty) continue;
        final createdMs = (row['created_at'] as num?)?.toInt();
        out.add(
          FollowedTag(
            name: name,
            category: (row['category'] as num?)?.toInt() ?? 0,
            createdAt: createdMs != null
                ? DateTime.fromMillisecondsSinceEpoch(createdMs, isUtc: true)
                : null,
          ),
        );
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<_RemoteHydrationData> _loadRemoteHydration({
    required SiteAccount account,
    required bool safeHostOnly,
    CancelToken? cancelToken,
  }) async {
    if (account.isAnonymous || !_enableRemoteHydration || _apiClient == null) {
      return const _RemoteHydrationData();
    }

    final cached = await _signalStore.getHydrationCache(
      account.id,
      maxAge: _hydrationTtl,
    );
    if (cached != null) {
      return _RemoteHydrationData.fromJson(cached);
    }

    final stalePayload = await _signalStore.getHydrationCache(
      account.id,
      maxAge: const Duration(days: 30),
    );
    final stale = stalePayload == null
        ? const _RemoteHydrationData()
        : _RemoteHydrationData.fromJson(stalePayload);
    var enableSafeMode = safeHostOnly || stale.enableSafeMode;
    var settingsSucceeded = false;
    var favoritesSucceeded = false;
    var upvotesSucceeded = false;
    final favoriteTags = <String>[];
    final posts = <_HydratedRemotePost>[];

    await E621ApiClient.runWithRequestPriority(
      ApiRequestPriority.low,
      () async {
        try {
          final settings = await _apiClient.fetchSiteUserSettings(
            account: account,
            cancelToken: cancelToken,
          );
          settingsSucceeded = true;
          enableSafeMode = safeHostOnly || settings.enableSafeMode;
          favoriteTags.addAll(_extractSearchTokens(settings.favoriteTags));
        } on ApiException catch (e) {
          if (e.isCancelled) rethrow;
        } catch (_) {
          // Best-effort offline resilience.
        }

        if (!account.isAnonymous) {
          try {
            // The safe host's Favorites endpoint can count hidden ratings
            // against the page limit. Search applies the rating before paging.
            final favPosts = safeHostOnly
                ? await _apiClient.fetchPosts(
                    account: account,
                    tags: 'fav:${account.username!} rating:s status:active',
                    limit: 160,
                    cancelToken: cancelToken,
                  )
                : await _apiClient.fetchFavorites(
                    account: account,
                    limit: 160,
                    cancelToken: cancelToken,
                  );
            favoritesSucceeded = true;
            for (final post in favPosts) {
              if (enableSafeMode && post.rating.trim().toLowerCase() != 's') {
                continue;
              }
              final serialized = _serializeRemotePost(post, 'fav');
              if (serialized != null) posts.add(serialized);
            }
          } on ApiException catch (e) {
            if (e.isCancelled) rethrow;
          } catch (_) {}

          try {
            final upvotedPosts = await _apiClient.fetchPosts(
              account: account,
              tags: 'votedup:me',
              page: '1',
              limit: 40,
              lowDataThumbnailMode: false,
              cancelToken: cancelToken,
            );
            upvotesSucceeded = true;
            for (final post in upvotedPosts) {
              if (enableSafeMode && post.rating.trim().toLowerCase() != 's') {
                continue;
              }
              final serialized = _serializeRemotePost(post, 'upvote');
              if (serialized != null) posts.add(serialized);
            }
          } on ApiException catch (e) {
            if (e.isCancelled) rethrow;
          } catch (_) {}
        }
      },
    );

    final data = _RemoteHydrationData(
      enableSafeMode: enableSafeMode,
      favoriteTags: settingsSucceeded ? favoriteTags : stale.favoriteTags,
      posts: [
        ...posts,
        for (final post in stale.posts)
          if (post.source == 'fav' ? !favoritesSucceeded : !upvotesSucceeded)
            if (!enableSafeMode || post.rating == 's') post,
      ],
    );

    if (settingsSucceeded || favoritesSucceeded || upvotesSucceeded) {
      await _signalStore.saveHydrationCache(account.id, data.toJson());
    }
    return data;
  }

  static _HydratedRemotePost? _serializeRemotePost(
    PostSummary post,
    String source,
  ) {
    final detail = post.preloadedDetail;
    if (detail == null || detail.tagsByCategory.isEmpty) return null;
    return _HydratedRemotePost(
      id: post.id,
      rating: post.rating.trim().toLowerCase(),
      source: source,
      tagsByCategory: {
        for (final entry in detail.tagsByCategory.entries)
          if (entry.value.isNotEmpty) entry.key.apiId: entry.value,
      },
    );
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

  _BlacklistTagMatcher _buildBlacklistMatcher(
    String accountId,
    _ResolvedTagInfo Function(String rawTag, {PostTagCategory? hintCategory})
    resolveTag,
  ) {
    final repo = _blacklistRepository;
    if (repo == null || !repo.enabled) {
      return const _BlacklistTagMatcher.empty();
    }

    final List<BlacklistRule> rules;
    final Set<String> disabledLines;
    if (repo.activeAccountId == accountId) {
      rules = repo.rules;
      disabledLines = repo.disabledRuleLines;
    } else {
      rules = BlacklistEngine.parseRules(repo.rawRulesForAccount(accountId));
      disabledLines = const {};
    }

    final exactTags = <String>{};
    final wildcards = <RegExp>[];

    void addPattern(String rawValue) {
      final cleaned = _normalizeTag(rawValue);
      if (cleaned.isEmpty) return;
      if (cleaned.contains('*')) {
        final escaped = RegExp.escape(cleaned).replaceAll(r'\*', '.*');
        wildcards.add(RegExp('^$escaped\$'));
      } else {
        exactTags.add(cleaned);
        final resolved = resolveTag(cleaned);
        if (resolved.name.isNotEmpty) {
          exactTags.add(resolved.name);
        }
      }
    }

    for (final rule in rules) {
      if (disabledLines.contains(rule.rawLine)) continue;
      // Single-tag rule (with optional non-conflicting excluded tokens or standalone).
      if (rule.requiredTokens.length == 1 &&
          !rule.requiredTokens.first.isMetatag &&
          rule.orTokens.isEmpty &&
          rule.excludedTokens.isEmpty) {
        addPattern(rule.requiredTokens.first.rawValue);
      } else if (rule.requiredTokens.isEmpty &&
          rule.excludedTokens.isEmpty &&
          rule.orTokens.isNotEmpty) {
        // Pure OR rule `~a ~b`: exclude all listed non-metatag tags.
        for (final token in rule.orTokens) {
          if (!token.isMetatag) {
            addPattern(token.rawValue);
          }
        }
      } else if (rule.requiredTokens.isNotEmpty &&
          rule.orTokens.isEmpty &&
          rule.excludedTokens.isEmpty) {
        // Multi-tag AND rule without negation (e.g. `realistic_feral rating:e`).
        // Exclude plain required tags when there is only 1 non-metatag tag.
        final plainTags = rule.requiredTokens
            .where((t) => !t.isMetatag)
            .toList();
        if (plainTags.length == 1) {
          addPattern(plainTags.first.rawValue);
        }
      }
    }

    return _BlacklistTagMatcher(exactTags: exactTags, wildcards: wildcards);
  }

  static double _categoryWeight(PostTagCategory category) => switch (category) {
    PostTagCategory.artist => 1.4,
    PostTagCategory.character => 1.3,
    PostTagCategory.copyright => 1.2,
    PostTagCategory.species => 1.2,
    PostTagCategory.general => 1.0,
    PostTagCategory.contributor => 1.0,
    PostTagCategory.lore => 0.8,
    PostTagCategory.meta => 0.0,
    PostTagCategory.invalid => 0.0,
  };

  static double _decayWithMomentum(
    double ageDays,
    double halfLifeDays, {
    bool hasShortMomentum = false,
  }) {
    final longDecay = math.exp(-_ln2 * ageDays / halfLifeDays);
    if (!hasShortMomentum) return longDecay;
    final shortMomentum =
        _shortMomentumBoost *
        math.exp(-_ln2 * ageDays / _shortMomentumHalfLifeDays);
    return longDecay + shortMomentum;
  }

  static double _pairCategorySynergy(PostTagCategory a, PostTagCategory b) {
    bool isPair(PostTagCategory x, PostTagCategory y) =>
        (a == x && b == y) || (a == y && b == x);

    if (isPair(PostTagCategory.character, PostTagCategory.species)) return 1.50;
    if (isPair(PostTagCategory.copyright, PostTagCategory.character)) {
      return 1.45;
    }
    if (isPair(PostTagCategory.artist, PostTagCategory.species)) return 1.40;
    if (isPair(PostTagCategory.artist, PostTagCategory.character)) return 1.35;
    if (isPair(PostTagCategory.species, PostTagCategory.general)) return 1.25;
    if (isPair(PostTagCategory.character, PostTagCategory.general)) return 1.20;
    if (isPair(PostTagCategory.copyright, PostTagCategory.species)) return 1.20;
    if (isPair(PostTagCategory.artist, PostTagCategory.general)) return 1.15;
    if (a == PostTagCategory.general && b == PostTagCategory.general) {
      return 1.00;
    }
    return 0.90;
  }

  /// Sharper inverse-document-frequency specificity curve so generic high-post
  /// tags (e.g. `anthro`, `mammal`, `solo`, `fur`, `clothed`) do not drown out
  /// specific character, species, artist, or theme tastes.
  static double idfWeight(int postCount, {bool isGenericStoplist = false}) {
    final safeCount = math.max(1, postCount);
    final log10 = math.log(10.0 + safeCount) / math.ln10;
    var weight = 3.0 / (log10 * log10);
    if (safeCount >= 100000) {
      final excess = math.log(safeCount / 100000.0) / math.ln10;
      weight *= 1.0 / (1.0 + 1.2 * excess);
    }
    if (isGenericStoplist) {
      weight *= 0.45;
    }
    return weight;
  }

  static String _normalizeTag(String raw) {
    return raw.trim().toLowerCase().replaceAll(_whitespaceRe, '_');
  }

  static bool _isSearchMetatag(String token) {
    final colonIdx = token.indexOf(':');
    if (colonIdx <= 0) return false;
    final prefix = token.substring(0, colonIdx).toLowerCase();
    return _knownMetatagPrefixes.contains(prefix);
  }

  static List<String> _extractSearchTokens(String? rawText) {
    if (rawText == null || rawText.trim().isEmpty) return const [];
    final tokens = <String>[];
    for (final line in rawText.split(_lineBreakRe)) {
      for (final part in line.trim().split(_whitespaceRe)) {
        var token = part.trim().toLowerCase();
        if (token.isEmpty) continue;
        if (token == '(' || token == ')') continue;
        if (token.startsWith('-')) continue;
        if (token.startsWith('~')) {
          token = token.substring(1);
        }
        if (token.isEmpty || token.contains('*') || _isSearchMetatag(token)) {
          continue;
        }
        tokens.add(token);
      }
    }
    return tokens;
  }
}

class _CachedFeedProfile {
  const _CachedFeedProfile({
    required this.profile,
    required this.createdAt,
    required this.signalVersion,
    required this.blacklistSignature,
    required this.followedSignature,
  });

  final FeedProfile profile;
  final DateTime createdAt;
  final int signalVersion;
  final String blacklistSignature;
  final int followedSignature;
}

class _ResolvedTagInfo {
  const _ResolvedTagInfo({
    required this.name,
    required this.category,
    required this.postCount,
  });

  final String name;
  final PostTagCategory category;
  final int postCount;
}

class _PostSignalBundle {
  _PostSignalBundle({required this.strength, required this.tags});

  double strength;
  final Set<String> tags;
}

class _HistoryRowEntry {
  const _HistoryRowEntry({
    required this.postId,
    required this.isFavorited,
    required this.ourScore,
    required this.tags,
  });

  final int postId;
  final bool isFavorited;
  final int ourScore;
  final List<String> tags;
}

class _BlacklistTagMatcher {
  const _BlacklistTagMatcher({
    required this.exactTags,
    required this.wildcards,
  });

  const _BlacklistTagMatcher.empty()
    : exactTags = const {},
      wildcards = const [];

  final Set<String> exactTags;
  final List<RegExp> wildcards;

  bool matches(String tag) {
    if (exactTags.contains(tag)) return true;
    for (final pattern in wildcards) {
      if (pattern.hasMatch(tag)) return true;
    }
    return false;
  }
}

class _RemoteHydrationData {
  const _RemoteHydrationData({
    this.enableSafeMode = false,
    this.favoriteTags = const [],
    this.posts = const [],
  });

  final bool enableSafeMode;
  final List<String> favoriteTags;
  final List<_HydratedRemotePost> posts;

  Map<String, dynamic> toJson() => {
    'enable_safe_mode': enableSafeMode,
    'favorite_tags': favoriteTags,
    'posts': [for (final p in posts) p.toJson()],
  };

  factory _RemoteHydrationData.fromJson(Map<String, dynamic> json) {
    final rawFavTags = json['favorite_tags'];
    final rawPosts = json['posts'];
    return _RemoteHydrationData(
      enableSafeMode: json['enable_safe_mode'] == true,
      favoriteTags: rawFavTags is List
          ? [
              for (final t in rawFavTags)
                if (t is String) t,
            ]
          : const [],
      posts: rawPosts is List
          ? [
              for (final p in rawPosts)
                if (p is Map)
                  _HydratedRemotePost.fromJson(Map<String, dynamic>.from(p)),
            ]
          : const [],
    );
  }
}

class _HydratedRemotePost {
  const _HydratedRemotePost({
    required this.id,
    required this.rating,
    required this.source,
    required this.tagsByCategory,
  });

  final int id;
  final String rating;
  final String source;
  final Map<int, List<String>> tagsByCategory;

  Map<String, dynamic> toJson() => {
    'id': id,
    'rating': rating,
    'source': source,
    'tags': {
      for (final entry in tagsByCategory.entries) '${entry.key}': entry.value,
    },
  };

  factory _HydratedRemotePost.fromJson(Map<String, dynamic> json) {
    final rawTags = json['tags'];
    final map = <int, List<String>>{};
    if (rawTags is Map) {
      for (final entry in rawTags.entries) {
        final key = int.tryParse('${entry.key}');
        if (key != null && entry.value is List) {
          map[key] = [
            for (final t in entry.value as List)
              if (t is String) t,
          ];
        }
      }
    }
    return _HydratedRemotePost(
      id: (json['id'] as num?)?.toInt() ?? 0,
      rating: (json['rating'] as String?) ?? 's',
      source: (json['source'] as String?) ?? 'fav',
      tagsByCategory: map,
    );
  }
}
