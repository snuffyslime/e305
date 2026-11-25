import 'dart:async';
import 'dart:collection';

import 'package:dio/dio.dart';

import '../accounts/site_account.dart';
import '../api/e621_api_client.dart';
import '../api/rate_limiter.dart';
import '../cache/listing_page_preloader.dart';
import '../community/sets_and_pools_api.dart';
import '../network/network_status_service.dart';
import '../notes/post_notes_api.dart';
import '../social/post_comments_api.dart';
import '../staff/staff_moderation_api.dart';
import 'post_detail.dart';
import 'post_history_flag_replacement_api.dart';
import 'post_summary.dart';

/// Bounded LRU map helper used internally by [PostViewCache].
class _LruMap<K, V> {
  _LruMap(this.maxEntries);

  final int maxEntries;
  final LinkedHashMap<K, V> _map = LinkedHashMap<K, V>();

  bool containsKey(K key) => _map.containsKey(key);

  V? get(K key) {
    if (!_map.containsKey(key)) return null;
    final value = _map.remove(key) as V;
    _map[key] = value;
    return value;
  }

  void put(K key, V value) {
    if (maxEntries <= 0) return;
    _map.remove(key);
    _map[key] = value;
    while (_map.length > maxEntries) {
      _map.remove(_map.keys.first);
    }
  }

  void remove(K key) => _map.remove(key);

  void clear() => _map.clear();
}

/// Shared in-memory LRU cache for all Post View metadata (full post details,
/// related post summaries, uploader usernames, pools, active flags, staff
/// disapprovals, and active on-image notes).
///
/// Populated proactively from main menus (`SearchScreen`, `PopularArchiveScreen`,
/// `PoolDetailScreen`, and adjacent posts in `PostViewerScreen`) so tapping any
/// post renders the entire Post View menu on Frame 0 with zero loading screens
/// and zero post-tap waiting.
class PostViewCache {
  PostViewCache._();

  static final PostViewCache instance = PostViewCache._();

  final _LruMap<String, PostDetail> _details = _LruMap(500);
  final _LruMap<String, PostSummary> _summaries = _LruMap(600);
  final _LruMap<String, String> _usernames = _LruMap(600);
  final _LruMap<String, PoolDetailItem> _pools = _LruMap(300);
  final _LruMap<String, List<PostFlagItem>> _flags = _LruMap(300);
  final _LruMap<String, List<PostDisapprovalEntry>> _disapprovals =
      _LruMap(300);
  final _LruMap<String, List<PostNoteItem>> _notes = _LruMap(300);

  String _hostKey(SiteAccount account, int id) => '${account.host}|$id';

  String _accountKey(SiteAccount account, int id) =>
      '${account.host}|${account.username ?? ''}|$id';

  // ---- Post details & summaries ----

  PostDetail? getDetail(SiteAccount account, int postId) =>
      _details.get(_accountKey(account, postId));

  void putDetail(SiteAccount account, PostDetail detail) {
    if (detail.id <= 0) return;
    _details.put(_accountKey(account, detail.id), detail);
    if (detail.uploaderId != null &&
        detail.uploaderName != null &&
        detail.uploaderName!.trim().isNotEmpty) {
      putUsername(account, detail.uploaderId!, detail.uploaderName!.trim());
    }
  }

  PostSummary? getPostSummary(SiteAccount account, int postId) =>
      _summaries.get(_accountKey(account, postId));

  void putPostSummary(SiteAccount account, PostSummary summary) {
    if (summary.id <= 0) return;
    _summaries.put(_accountKey(account, summary.id), summary);
    final detail = summary.preloadedDetail;
    if (detail != null) {
      putDetail(account, detail);
    }
  }

  void putPostSummaries(SiteAccount account, Iterable<PostSummary> summaries) {
    for (final summary in summaries) {
      putPostSummary(account, summary);
    }
  }

  // ---- Uploader usernames ----

  String? getUsername(SiteAccount account, int userId) =>
      _usernames.get(_hostKey(account, userId));

  bool containsUsername(SiteAccount account, int userId) =>
      _usernames.containsKey(_hostKey(account, userId));

  void putUsername(SiteAccount account, int userId, String name) {
    final trimmed = name.trim();
    if (userId <= 0 || trimmed.isEmpty) return;
    _usernames.put(_hostKey(account, userId), trimmed);
  }

  // ---- Pools ----

  PoolDetailItem? getPool(SiteAccount account, int poolId) =>
      _pools.get(_hostKey(account, poolId));

  bool containsPool(SiteAccount account, int poolId) =>
      _pools.containsKey(_hostKey(account, poolId));

  void putPool(SiteAccount account, PoolDetailItem pool) {
    if (pool.id <= 0) return;
    _pools.put(_hostKey(account, pool.id), pool);
  }

  void invalidatePool(SiteAccount account, int poolId) {
    _pools.remove(_hostKey(account, poolId));
  }

  /// Returns cached pools for all [poolIds] if every single pool ID is present
  /// in the cache; otherwise returns `null`.
  List<PoolDetailItem>? getAllPools(SiteAccount account, List<int> poolIds) {
    if (poolIds.isEmpty) return const [];
    final result = <PoolDetailItem>[];
    for (final id in poolIds) {
      final cached = getPool(account, id);
      if (cached == null) return null;
      result.add(cached);
    }
    return List.unmodifiable(result);
  }

  // ---- Active flags ----

  List<PostFlagItem>? getFlags(SiteAccount account, int postId) =>
      _flags.get(_accountKey(account, postId));

  bool containsFlags(SiteAccount account, int postId) =>
      _flags.containsKey(_accountKey(account, postId));

  void putFlags(SiteAccount account, int postId, List<PostFlagItem> flags) {
    if (postId <= 0) return;
    _flags.put(_accountKey(account, postId), List.unmodifiable(flags));
  }

  void invalidateFlags(SiteAccount account, int postId) {
    _flags.remove(_accountKey(account, postId));
  }

  // ---- Staff disapprovals ----

  List<PostDisapprovalEntry>? getDisapprovals(
    SiteAccount account,
    int postId,
  ) => _disapprovals.get(_accountKey(account, postId));

  bool containsDisapprovals(SiteAccount account, int postId) =>
      _disapprovals.containsKey(_accountKey(account, postId));

  void putDisapprovals(
    SiteAccount account,
    int postId,
    List<PostDisapprovalEntry> entries,
  ) {
    if (postId <= 0) return;
    _disapprovals.put(
      _accountKey(account, postId),
      List.unmodifiable(entries),
    );
  }

  void invalidateDisapprovals(SiteAccount account, int postId) {
    _disapprovals.remove(_accountKey(account, postId));
  }

  // ---- Active notes ----

  List<PostNoteItem>? getNotes(SiteAccount account, int postId) =>
      _notes.get(_hostKey(account, postId));

  bool containsNotes(SiteAccount account, int postId) =>
      _notes.containsKey(_hostKey(account, postId));

  void putNotes(SiteAccount account, int postId, List<PostNoteItem> notes) {
    if (postId <= 0) return;
    _notes.put(_hostKey(account, postId), List.unmodifiable(notes));
  }

  void invalidateNotes(SiteAccount account, int postId) {
    _notes.remove(_hostKey(account, postId));
  }

  /// Clears every in-memory cache entry (primarily used by tests).
  void clear() {
    _details.clear();
    _summaries.clear();
    _usernames.clear();
    _pools.clear();
    _flags.clear();
    _disapprovals.clear();
    _notes.clear();
  }
}

/// Proactively batch-prefetches and caches all Post View metadata in main menus
/// so switching to `PostViewerScreen` renders everything immediately without
/// post-tap delays or loading screens.
class PostViewPrefetcher {
  const PostViewPrefetcher(this.apiClient);

  final E621ApiClient apiClient;

  static const Set<String> _noteIndicatorTags = {
    'translated',
    'partially_translated',
    'check_translation',
    'translation_request',
    'annotated',
    'subtitled',
  };

  static final Map<String, Object> _inFlightDisapprovals = <String, Object>{};
  static final Map<String, Object> _inFlightFlags = <String, Object>{};
  static final Map<String, Object> _inFlightPools = <String, Object>{};
  static final Map<String, Object> _inFlightUsers = <String, Object>{};
  static final Map<String, Object> _inFlightRelated = <String, Object>{};
  static final Map<String, Object> _inFlightNotes = <String, Object>{};
  static final Map<String, Object> _inFlightDetails = <String, Object>{};

  static bool _isInFlightActive(Map<String, Object> map, String key) {
    final existing = map[key];
    if (existing == null) return false;
    if (existing is CancelToken && existing.isCancelled) return false;
    return true;
  }

  static void _releaseInFlight(
    Map<String, Object> map,
    List<String> keys,
    Object guard,
  ) {
    for (final key in keys) {
      if (identical(map[key], guard)) {
        map.remove(key);
      }
    }
  }

  static bool _resolveLowDataMode(bool? override) {
    if (override != null) return override;
    final settings = ListingPagePreloader.globalSettingsRepository?.settings;
    if (settings == null) return false;
    final network =
        ListingPagePreloader.globalNetworkStatusService ??
        NetworkStatusService.instance;
    return network.isMobileData
        ? settings.lowDataMobileGrid
        : settings.lowDataWifiGrid;
  }

  static bool postHasNoteIndicators(PostDetail detail) {
    if (detail.hasActiveNotes || detail.isNoteLocked) return true;
    for (final tags in detail.tagsByCategory.values) {
      for (final tag in tags) {
        if (_noteIndicatorTags.contains(tag)) return true;
      }
    }
    return false;
  }

  /// Returns `true` when every piece of Post View metadata (and comments when
  /// [includeComments] is `true`) for [post] is already cached in memory
  /// ([PostViewCache] + [PostCommentsCache]), so [PostViewerScreen] can use it
  /// directly without issuing any background prefetch requests.
  static bool isPostInfoCached({
    required SiteAccount account,
    required PostSummary post,
    bool canApprovePosts = false,
    bool includeComments = true,
  }) {
    if (post.id <= 0) return true;
    final cache = PostViewCache.instance;
    final detail = post.preloadedDetail ?? cache.getDetail(account, post.id);
    if (detail == null) return false;

    if (canApprovePosts &&
        !account.isAnonymous &&
        detail.isPending &&
        !cache.containsDisapprovals(account, detail.id)) {
      return false;
    }

    if (detail.isFlagged && !cache.containsFlags(account, detail.id)) {
      return false;
    }

    for (final poolId in detail.poolIds) {
      if (poolId > 0 && !cache.containsPool(account, poolId)) {
        return false;
      }
    }

    final uploaderId = detail.uploaderId;
    if ((detail.uploaderName == null || detail.uploaderName!.trim().isEmpty) &&
        uploaderId != null &&
        uploaderId > 0 &&
        cache.getUsername(account, uploaderId) == null) {
      return false;
    }

    final parentId = detail.parentId;
    if (parentId != null &&
        parentId > 0 &&
        cache.getPostSummary(account, parentId) == null) {
      return false;
    }
    for (final childId in detail.childIds) {
      if (childId > 0 && cache.getPostSummary(account, childId) == null) {
        return false;
      }
    }

    if (!detail.isVideo &&
        !detail.isSwf &&
        postHasNoteIndicators(detail) &&
        !cache.containsNotes(account, detail.id)) {
      return false;
    }

    if (includeComments &&
        !PostCommentsCache.instance.contains(account, post.id)) {
      return false;
    }

    return true;
  }

  /// Batch-prefetches every piece of Post View metadata for [posts] into
  /// [PostViewCache.instance] and [PostCommentsCache.instance].
  ///
  /// Runs all background requests at [ApiRequestPriority.low] so foreground taps
  /// always preempt prefetch work. In Data Saver mode ([lowDataMode] or active
  /// low-data grid settings), still seeds [PostSummary] and preloaded details
  /// synchronously into [PostViewCache], then skips all background network
  /// fetches (extended details, metadata stages, and bulk comments). Swallows
  /// transient network/cancellation errors so background caching in main menus
  /// never interrupts browsing.
  Future<void> prefetchForPosts({
    required SiteAccount account,
    required List<PostSummary> posts,
    bool canApprovePosts = false,
    bool includeComments = true,
    bool? lowDataMode,
    int maxCommentPosts = 40,
    CancelToken? cancelToken,
  }) async {
    if (posts.isEmpty || cancelToken?.isCancelled == true) return;

    await E621ApiClient.runWithRequestPriority(
      ApiRequestPriority.low,
      () async {
        final cache = PostViewCache.instance;
        final effectiveLowData = _resolveLowDataMode(lowDataMode);

        // Step 0: Synchronously seed summaries & preloaded details into cache.
        cache.putPostSummaries(account, posts);
        if (effectiveLowData) return;

        Future<void> runMetadataStages() async {
          // Step 1: Unless Data Saver is active, batch-fetch extended
          // PostDetail for posts lacking preloaded details (e.g. History).
          if (!effectiveLowData &&
              posts.any(
                (p) =>
                    p.id > 0 &&
                    p.preloadedDetail == null &&
                    cache.getDetail(account, p.id) == null,
              )) {
            await _prefetchMissingDetails(
              account: account,
              posts: posts,
              cancelToken: cancelToken,
            );
          }
          if (cancelToken?.isCancelled == true) return;

          final details = <PostDetail>[];
          for (final post in posts) {
            final detail =
                post.preloadedDetail ?? cache.getDetail(account, post.id);
            if (detail != null) {
              details.add(detail);
            }
          }
          if (details.isEmpty) return;

          final stageFutures = <Future<void>>[];

          // Step 2: Staff disapprovals for pending posts.
          if (canApprovePosts && !account.isAnonymous) {
            final pendingIds = [
              for (final d in details)
                if (d.isPending) d.id,
            ];
            if (pendingIds.isNotEmpty) {
              stageFutures.add(
                _prefetchDisapprovals(
                  account: account,
                  postIds: pendingIds,
                  cancelToken: cancelToken,
                ),
              );
            }
          }

          // Step 3: Active flags for flagged posts.
          final flaggedIds = [
            for (final d in details)
              if (d.isFlagged) d.id,
          ];
          if (flaggedIds.isNotEmpty) {
            stageFutures.add(
              _prefetchFlags(
                account: account,
                postIds: flaggedIds,
                cancelToken: cancelToken,
              ),
            );
          }

          // Step 4: Pools referenced by posts on this page.
          final poolIds = <int>{};
          for (final d in details) {
            poolIds.addAll(d.poolIds);
          }
          if (poolIds.isNotEmpty) {
            stageFutures.add(
              _prefetchPools(
                account: account,
                poolIds: poolIds,
                cancelToken: cancelToken,
              ),
            );
          }

          // Step 5: Uploader usernames missing from details.
          final uploaderIds = <int>{};
          for (final d in details) {
            if ((d.uploaderName == null || d.uploaderName!.trim().isEmpty) &&
                d.uploaderId != null &&
                d.uploaderId! > 0) {
              uploaderIds.add(d.uploaderId!);
            }
          }
          if (uploaderIds.isNotEmpty) {
            stageFutures.add(
              _prefetchUsernames(
                account: account,
                userIds: uploaderIds,
                cancelToken: cancelToken,
              ),
            );
          }

          // Step 6: Related parent/child post summaries.
          final relatedIds = <int>{};
          for (final d in details) {
            if (d.parentId != null && d.parentId! > 0) {
              relatedIds.add(d.parentId!);
            }
            for (final childId in d.childIds) {
              if (childId > 0) relatedIds.add(childId);
            }
          }
          if (relatedIds.isNotEmpty) {
            stageFutures.add(
              _prefetchRelatedPosts(
                account: account,
                postIds: relatedIds,
                cancelToken: cancelToken,
              ),
            );
          }

          // Step 7: Active on-image notes for translated/annotated posts.
          final notePostIds = [
            for (final d in details)
              if (!d.isVideo && !d.isSwf && postHasNoteIndicators(d)) d.id,
          ];
          if (notePostIds.isNotEmpty) {
            stageFutures.add(
              _prefetchNotes(
                account: account,
                postIds: notePostIds,
                cancelToken: cancelToken,
              ),
            );
          }

          if (stageFutures.isNotEmpty) {
            await Future.wait(stageFutures);
          }
        }

        // Step 8: Comments for top visible posts (skipped in Data Saver).
        if (includeComments && !effectiveLowData && maxCommentPosts > 0) {
          await Future.wait([
            runMetadataStages(),
            PostCommentsApi(apiClient).prefetchCommentsForPosts(
              account: account,
              postIds: posts.map((p) => p.id),
              maxPosts: maxCommentPosts,
              priority: ApiRequestPriority.low,
              cancelToken: cancelToken,
            ),
          ]);
        } else {
          await runMetadataStages();
        }
      },
    );
  }

  Future<void> _prefetchMissingDetails({
    required SiteAccount account,
    required List<PostSummary> posts,
    CancelToken? cancelToken,
  }) async {
    final cache = PostViewCache.instance;
    final missing = <int>[];
    final seen = <int>{};
    for (final post in posts) {
      if (post.id <= 0 || !seen.add(post.id)) continue;
      if (post.preloadedDetail != null) continue;
      if (cache.getDetail(account, post.id) != null) continue;
      final key = '${account.host}|${account.username ?? ''}|${post.id}';
      if (_isInFlightActive(_inFlightDetails, key)) continue;
      missing.add(post.id);
    }
    if (missing.isEmpty) return;

    final keys = [
      for (final id in missing) '${account.host}|${account.username ?? ''}|$id',
    ];
    final guard = cancelToken ?? Object();
    for (final key in keys) {
      _inFlightDetails[key] = guard;
    }
    try {
      final fetched = await apiClient.fetchPostsByIdsExtended(
        account: account,
        ids: missing,
        cancelToken: cancelToken,
        priority: ApiRequestPriority.low,
      );
      if (cancelToken?.isCancelled == true) return;
      cache.putPostSummaries(account, fetched);
    } catch (_) {
      // Non-fatal background cache warming.
    } finally {
      _releaseInFlight(_inFlightDetails, keys, guard);
    }
  }

  Future<void> _prefetchDisapprovals({
    required SiteAccount account,
    required List<int> postIds,
    CancelToken? cancelToken,
  }) async {
    final cache = PostViewCache.instance;
    final missing = <int>[];
    final seen = <int>{};
    for (final id in postIds) {
      if (id <= 0 || !seen.add(id)) continue;
      if (cache.containsDisapprovals(account, id)) continue;
      final key = '${account.host}|${account.username ?? ''}|$id';
      if (_isInFlightActive(_inFlightDisapprovals, key)) continue;
      missing.add(id);
    }
    if (missing.isEmpty) return;

    final api = StaffModerationApi(apiClient);
    const chunkSize = 40;
    final chunks = <List<int>>[];
    for (var i = 0; i < missing.length; i += chunkSize) {
      chunks.add(missing.sublist(i, (i + chunkSize).clamp(0, missing.length)));
    }

    await Future.wait(
      chunks.map((chunk) async {
        if (cancelToken?.isCancelled == true) return;
        final keys = [
          for (final id in chunk)
            '${account.host}|${account.username ?? ''}|$id',
        ];
        final guard = cancelToken ?? Object();
        for (final key in keys) {
          _inFlightDisapprovals[key] = guard;
        }
        try {
          final fetched = await api.fetchDisapprovals(
            account: account,
            postTagsMatch: 'id:${chunk.join(',')}',
            limit: 320,
            cancelToken: cancelToken,
          );
          if (cancelToken?.isCancelled == true) return;
          if (fetched.length < 320) {
            final grouped = <int, List<PostDisapprovalEntry>>{
              for (final id in chunk) id: <PostDisapprovalEntry>[],
            };
            for (final entry in fetched) {
              grouped[entry.postId]?.add(entry);
            }
            for (final e in grouped.entries) {
              cache.putDisapprovals(account, e.key, e.value);
            }
          }
        } catch (_) {
          // Non-fatal background cache warming.
        } finally {
          _releaseInFlight(_inFlightDisapprovals, keys, guard);
        }
      }),
    );
  }

  Future<void> _prefetchFlags({
    required SiteAccount account,
    required List<int> postIds,
    CancelToken? cancelToken,
  }) async {
    final cache = PostViewCache.instance;
    final missing = <int>[];
    final seen = <int>{};
    for (final id in postIds) {
      if (id <= 0 || !seen.add(id)) continue;
      if (cache.containsFlags(account, id)) continue;
      final key = '${account.host}|${account.username ?? ''}|$id';
      if (_isInFlightActive(_inFlightFlags, key)) continue;
      missing.add(id);
    }
    if (missing.isEmpty) return;

    final api = PostHistoryFlagReplacementApi(apiClient);
    const chunkSize = 40;
    final chunks = <List<int>>[];
    for (var i = 0; i < missing.length; i += chunkSize) {
      chunks.add(missing.sublist(i, (i + chunkSize).clamp(0, missing.length)));
    }

    await Future.wait(
      chunks.map((chunk) async {
        if (cancelToken?.isCancelled == true) return;
        final keys = [
          for (final id in chunk)
            '${account.host}|${account.username ?? ''}|$id',
        ];
        final guard = cancelToken ?? Object();
        for (final key in keys) {
          _inFlightFlags[key] = guard;
        }
        try {
          final fetched = await api.fetchPostFlags(
            account: account,
            postTagsMatch: 'id:${chunk.join(',')}',
            isResolved: false,
            limit: 320,
            cancelToken: cancelToken,
          );
          if (cancelToken?.isCancelled == true) return;
          if (fetched.length < 320) {
            final grouped = <int, List<PostFlagItem>>{
              for (final id in chunk) id: <PostFlagItem>[],
            };
            for (final item in fetched) {
              if (!item.isResolved) {
                grouped[item.postId]?.add(item);
              }
            }
            for (final e in grouped.entries) {
              cache.putFlags(account, e.key, e.value);
            }
          }
        } catch (_) {
          // Non-fatal background cache warming.
        } finally {
          _releaseInFlight(_inFlightFlags, keys, guard);
        }
      }),
    );
  }

  Future<void> _prefetchPools({
    required SiteAccount account,
    required Iterable<int> poolIds,
    CancelToken? cancelToken,
  }) async {
    final cache = PostViewCache.instance;
    final missing = <int>[];
    final seen = <int>{};
    for (final id in poolIds) {
      if (id <= 0 || !seen.add(id)) continue;
      if (cache.containsPool(account, id)) continue;
      final key = '${account.host}|$id';
      if (_isInFlightActive(_inFlightPools, key)) continue;
      missing.add(id);
    }
    if (missing.isEmpty) return;

    final keys = [for (final id in missing) '${account.host}|$id'];
    final guard = cancelToken ?? Object();
    for (final key in keys) {
      _inFlightPools[key] = guard;
    }
    try {
      final fetched = await SetsAndPoolsApi(apiClient).fetchPoolsByIds(
        account: account,
        poolIds: missing,
        cancelToken: cancelToken,
      );
      if (cancelToken?.isCancelled == true) return;
      for (final pool in fetched) {
        cache.putPool(account, pool);
      }
    } catch (_) {
      // Non-fatal background cache warming.
    } finally {
      _releaseInFlight(_inFlightPools, keys, guard);
    }
  }

  Future<void> _prefetchUsernames({
    required SiteAccount account,
    required Iterable<int> userIds,
    CancelToken? cancelToken,
  }) async {
    final cache = PostViewCache.instance;
    final missing = <int>[];
    final seen = <int>{};
    for (final id in userIds) {
      if (id <= 0 || !seen.add(id)) continue;
      if (cache.containsUsername(account, id)) continue;
      final key = '${account.host}|$id';
      if (_isInFlightActive(_inFlightUsers, key)) continue;
      missing.add(id);
    }
    if (missing.isEmpty) return;

    final keys = [for (final id in missing) '${account.host}|$id'];
    final guard = cancelToken ?? Object();
    for (final key in keys) {
      _inFlightUsers[key] = guard;
    }
    try {
      final fetched = await apiClient.fetchUsernamesByIds(
        account: account,
        userIds: missing,
        cancelToken: cancelToken,
        priority: ApiRequestPriority.low,
      );
      if (cancelToken?.isCancelled == true) return;
      for (final e in fetched.entries) {
        cache.putUsername(account, e.key, e.value);
      }
    } catch (_) {
      // Non-fatal background cache warming.
    } finally {
      _releaseInFlight(_inFlightUsers, keys, guard);
    }
  }

  Future<void> _prefetchRelatedPosts({
    required SiteAccount account,
    required Iterable<int> postIds,
    CancelToken? cancelToken,
  }) async {
    final cache = PostViewCache.instance;
    final missing = <int>[];
    final seen = <int>{};
    for (final id in postIds) {
      if (id <= 0 || !seen.add(id)) continue;
      if (cache.getPostSummary(account, id) != null) continue;
      final key = '${account.host}|${account.username ?? ''}|$id';
      if (_isInFlightActive(_inFlightRelated, key)) continue;
      missing.add(id);
    }
    if (missing.isEmpty) return;

    final keys = [
      for (final id in missing) '${account.host}|${account.username ?? ''}|$id',
    ];
    final guard = cancelToken ?? Object();
    for (final key in keys) {
      _inFlightRelated[key] = guard;
    }
    try {
      final fetched = await apiClient.fetchPostsByIdsExtended(
        account: account,
        ids: missing,
        cancelToken: cancelToken,
        priority: ApiRequestPriority.low,
      );
      if (cancelToken?.isCancelled == true) return;
      cache.putPostSummaries(account, fetched);
    } catch (_) {
      // Non-fatal background cache warming.
    } finally {
      _releaseInFlight(_inFlightRelated, keys, guard);
    }
  }

  Future<void> _prefetchNotes({
    required SiteAccount account,
    required List<int> postIds,
    CancelToken? cancelToken,
  }) async {
    final cache = PostViewCache.instance;
    final missing = <int>[];
    final seen = <int>{};
    for (final id in postIds) {
      if (id <= 0 || !seen.add(id)) continue;
      if (cache.containsNotes(account, id)) continue;
      final key = '${account.host}|$id';
      if (_isInFlightActive(_inFlightNotes, key)) continue;
      missing.add(id);
    }
    if (missing.isEmpty) return;

    final api = PostNotesApi(apiClient);
    const chunkSize = 40;
    final chunks = <List<int>>[];
    for (var i = 0; i < missing.length; i += chunkSize) {
      chunks.add(missing.sublist(i, (i + chunkSize).clamp(0, missing.length)));
    }

    await Future.wait(
      chunks.map((chunk) async {
        if (cancelToken?.isCancelled == true) return;
        final keys = [for (final id in chunk) '${account.host}|$id'];
        final guard = cancelToken ?? Object();
        for (final key in keys) {
          _inFlightNotes[key] = guard;
        }
        try {
          final fetched = await api.fetchNotesByPostIds(
            account: account,
            postIds: chunk,
            activeOnly: true,
            cancelToken: cancelToken,
          );
          if (cancelToken?.isCancelled == true) return;
          if (fetched.length < 320) {
            final grouped = <int, List<PostNoteItem>>{
              for (final id in chunk) id: <PostNoteItem>[],
            };
            for (final note in fetched) {
              if (note.isActive) {
                grouped[note.postId]?.add(note);
              }
            }
            for (final e in grouped.entries) {
              cache.putNotes(account, e.key, e.value);
            }
          }
        } catch (_) {
          // Non-fatal background cache warming.
        } finally {
          _releaseInFlight(_inFlightNotes, keys, guard);
        }
      }),
    );
  }
}
