import 'dart:async';
import 'dart:collection';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../accounts/account_repository.dart';
import '../accounts/site_account.dart';
import '../api/e621_api_client.dart';
import '../listings/site_listings_api.dart';
import '../listings/site_listings_models.dart';
import '../posts/post_summary.dart';
import '../posts/search_filters.dart';
import '../settings/app_settings.dart';
import '../social/community_interactions_api.dart';
import 'followed_tag.dart';
import 'followed_tags_database.dart';

/// Manages followed tags (both e621 server-synced subscriptions and local
/// SQLite-backed tags), paged feed loading, and incremental sync with per-artist
/// new-post tallies for notifications.
class FollowedTagsRepository extends ChangeNotifier {
  FollowedTagsRepository({
    required this._accountRepository,
    required this._settingsRepository,
    required this._apiClient,
    FollowedTagsDatabase? database,
    DateTime Function()? now,
  }) : _database = database ?? FollowedTagsDatabase(),
       _ownsDatabase = database == null,
       _now = now ?? (() => DateTime.now().toUtc()) {
    _lastAccountId = _accountRepository.activeAccount?.id;
    _lastSyncMode = _settingsRepository.settings.followedTagsSyncMode;
    _accountRepository.addListener(_onDependenciesChanged);
    _settingsRepository.addListener(_onDependenciesChanged);
  }

  /// Hard server cap enforced by e621's official `TagSubscription` model.
  static const int serverTagLimit = 500;

  /// Show an approaching-limit warning once official server subscriptions reach this count.
  static const int serverTagWarningThreshold = 450;

  /// Hard server cap enforced by e621's `SavedSearch` model (used automatically
  /// for combined multi-tag rules and overflow single tags beyond [serverTagLimit]).
  static const int serverSavedSearchLimit = 250;

  /// Show an approaching-limit warning once total saved searches reach this count.
  static const int serverSavedSearchWarningThreshold = 230;

  /// Number of OR (`~tag`) terms packed into each overflow saved search chunk
  /// (safely below e621's 40-tag query limit).
  static const int serverSavedSearchOverflowChunkSize = 35;

  /// Show a local rate-limit advisory once local followed tags exceed this count.
  static const int localPerformanceWarningThreshold = 80;

  /// Number of OR (`~tag`) terms per local batch request (safely below e621's
  /// 40-tag query limit, leaving headroom for `id:>lastSeenId`).
  static const int localBatchSize = 35;

  /// Maximum incremental pages fetched during one server-mode sync check.
  static const int maxIncrementalServerPages = 5;

  /// Maximum incremental pages fetched per chunk during a local-mode sync check.
  static const int maxIncrementalLocalPages = 5;

  static final RegExp _whitespaceRe = RegExp(r'\s+');

  final AccountRepository _accountRepository;
  final SettingsRepository _settingsRepository;
  final E621ApiClient _apiClient;
  final FollowedTagsDatabase _database;
  final bool _ownsDatabase;
  final DateTime Function() _now;

  List<FollowedTag> _tags = const [];
  Set<String> _tagNames = const {};
  List<FollowedTag> _officialServerTags = const [];
  List<SavedSearchItem> _managedSavedSearches = const [];
  int _totalSavedSearchCount = 0;
  bool _isLoadingTags = false;
  String? _tagsError;
  FollowedTagsSyncProgress _syncProgress = const FollowedTagsSyncProgress();
  FollowedTagsSyncResult? _lastSyncResult;
  DateTime? _lastSyncedAt;
  Set<int> _newPostIds = <int>{};
  bool _newPostIdsLoaded = false;

  String? _lastAccountId;
  FollowedTagsSyncMode _lastSyncMode = FollowedTagsSyncMode.server;
  CancelToken? _activeSyncCancelToken;
  int _loadGeneration = 0;
  bool _disposed = false;
  _MultiPartFeedSession? _multiPartFeedSession;

  /// Alphabetically sorted followed tags for the active account and sync mode.
  List<FollowedTag> get tags => List.unmodifiable(_tags);

  int get tagCount => _tags.length;

  /// Number of single tags stored in e621's official `/tag_subscriptions.json`.
  int get officialServerTagCount => _officialServerTags.length;

  /// Number of rules stored in `e305`-managed Saved Searches (combined rules +
  /// overflow single tags beyond [serverTagLimit]).
  int get savedSearchBackedTagCount =>
      _extractManagedFollowedTags(_managedSavedSearches).length;

  /// Number of Saved Search slots currently used by `e305` Followed Tags.
  int get managedSavedSearchCount => _managedSavedSearches.length;

  /// Total Saved Searches on the user's e621 account (out of [serverSavedSearchLimit]).
  int get totalSavedSearchCount => _totalSavedSearchCount;

  bool get isLoadingTags => _isLoadingTags;
  String? get tagsError => _tagsError;
  FollowedTagsSyncProgress get syncProgress => _syncProgress;
  bool get isSyncing => _syncProgress.isSyncing;
  FollowedTagsSyncResult? get lastSyncResult => _lastSyncResult;
  DateTime? get lastSyncedAt => _lastSyncedAt;

  SiteAccount? get activeAccount => _accountRepository.activeAccount;

  /// Configured sync mode preference from [SettingsRepository].
  FollowedTagsSyncMode get configuredSyncMode =>
      _settingsRepository.settings.followedTagsSyncMode;

  /// Effective sync mode for the active account (`local` when browsing
  /// anonymously even if `server` is selected in settings).
  FollowedTagsSyncMode get effectiveSyncMode {
    final account = activeAccount;
    if (account == null || account.isAnonymous) {
      return FollowedTagsSyncMode.local;
    }
    return configuredSyncMode;
  }

  bool get isUsingServerSync =>
      effectiveSyncMode == FollowedTagsSyncMode.server;

  bool get isForcedLocalBecauseAnonymous =>
      activeAccount?.isAnonymous == true &&
      configuredSyncMode == FollowedTagsSyncMode.server;

  bool get isNearServerLimit =>
      isUsingServerSync &&
      _officialServerTags.length >= serverTagWarningThreshold;

  bool get isAtServerLimit =>
      isUsingServerSync && _officialServerTags.length >= serverTagLimit;

  bool get isNearSavedSearchLimit =>
      isUsingServerSync &&
      _totalSavedSearchCount >= serverSavedSearchWarningThreshold;

  bool get isAtSavedSearchLimit =>
      isUsingServerSync && _totalSavedSearchCount >= serverSavedSearchLimit;

  bool get isLargeLocalList =>
      !isUsingServerSync && _tags.length >= localPerformanceWarningThreshold;

  /// O(1) check for whether [tag] (or combined tag rule) is currently followed.
  bool isFollowing(String tag) {
    final normalized = normalizeFollowedTagRule(tag);
    if (normalized.isEmpty) return false;
    return _tagNames.contains(normalized);
  }

  /// Read-only set of post IDs newly discovered during Followed Tags syncs for
  /// the active account that have not yet been viewed or cleared.
  Set<int> get newPostIds => UnmodifiableSetView<int>(_newPostIds);

  /// O(1) check for whether [postId] currently carries a persisted `NEW` flag
  /// for the active account.
  bool isPostNew(int postId) => _newPostIds.contains(postId);

  /// Reloads the active account's persisted `NEW` post IDs from SQLite (for
  /// example after background WorkManager sync updates the shared database).
  Future<void> refreshNewPostIds() async {
    final account = activeAccount;
    if (account == null) {
      if (_newPostIds.isNotEmpty) {
        _newPostIds = <int>{};
        _newPostIdsLoaded = true;
        _notifySafe();
      }
      return;
    }
    await _database.open();
    if (_disposed || activeAccount?.id != account.id) return;
    final next = _database.getNewPostIds(account.id);
    final changed =
        !_newPostIdsLoaded ||
        next.length != _newPostIds.length ||
        !next.containsAll(_newPostIds);
    _newPostIds = next;
    _newPostIdsLoaded = true;
    if (changed) {
      _notifySafe();
    }
  }

  /// Clears the persisted `NEW` flag for a single [postId] under the active
  /// account.
  Future<void> clearNewFlag(int postId) => clearNewFlags([postId]);

  /// Clears the persisted `NEW` flags for [postIds] under the active account.
  Future<void> clearNewFlags(Iterable<int> postIds) async {
    final account = activeAccount;
    if (account == null) return;
    final ids = postIds.toSet();
    if (ids.isEmpty) return;
    if (_newPostIdsLoaded && !ids.any(_newPostIds.contains)) {
      return;
    }
    await _database.open();
    if (_disposed || activeAccount?.id != account.id) return;
    _database.clearNewPostIds(account.id, ids);
    if (_newPostIdsLoaded) {
      final before = _newPostIds.length;
      _newPostIds.removeAll(ids);
      if (_newPostIds.length != before) {
        _notifySafe();
      }
    } else {
      _newPostIds = _database.getNewPostIds(account.id);
      _newPostIdsLoaded = true;
      _notifySafe();
    }
  }

  /// Clears every persisted `NEW` flag for the active account.
  Future<void> markAllNewAsViewed() async {
    final account = activeAccount;
    if (account == null) return;
    await _database.open();
    if (_disposed || activeAccount?.id != account.id) return;
    final hadAny = !_newPostIdsLoaded || _newPostIds.isNotEmpty;
    _database.clearAllNewPostIds(account.id);
    _newPostIds = <int>{};
    _newPostIdsLoaded = true;
    if (hadAny) {
      _notifySafe();
    }
  }

  /// Returns all locally cached Followed Tags posts for the active account.
  Future<List<PostSummary>> loadAllCachedPosts() async {
    final account = activeAccount;
    if (account == null) return const [];
    await _database.open();
    if (_disposed || activeAccount?.id != account.id) return const [];
    return _database.getAllCachedPosts(account.id);
  }

  /// Opens the local SQLite store and loads followed tags for the active account.
  Future<void> initialize() async {
    await _database.open();
    await loadTags();
  }

  void _onDependenciesChanged() {
    if (_disposed) return;
    final nextAccountId = _accountRepository.activeAccount?.id;
    final nextMode = _settingsRepository.settings.followedTagsSyncMode;
    if (nextAccountId == _lastAccountId && nextMode == _lastSyncMode) return;
    _lastAccountId = nextAccountId;
    _lastSyncMode = nextMode;
    _loadGeneration++;
    _multiPartFeedSession = null;
    cancelSync();
    _tags = const [];
    _tagNames = const {};
    _officialServerTags = const [];
    _managedSavedSearches = const [];
    _totalSavedSearchCount = 0;
    _tagsError = null;
    _lastSyncResult = null;
    _newPostIds = <int>{};
    _newPostIdsLoaded = false;
    _notifySafe();
    unawaited(loadTags());
  }

  /// Reloads the active account's followed tags (from server official
  /// subscriptions + managed Saved Searches, or local SQLite) sorted A–Z.
  Future<void> loadTags({CancelToken? cancelToken}) async {
    final generation = ++_loadGeneration;
    final account = activeAccount;
    if (account == null) {
      _officialServerTags = const [];
      _managedSavedSearches = const [];
      _totalSavedSearchCount = 0;
      _isLoadingTags = false;
      _newPostIds = <int>{};
      _newPostIdsLoaded = true;
      _setTags(const []);
      return;
    }
    final useServer = isUsingServerSync;
    await _database.open();
    if (_disposed || generation != _loadGeneration) return;
    final meta = _database.getSyncMeta(account.id);
    _lastSyncedAt = meta.lastSyncedAt;
    _newPostIds = _database.getNewPostIds(account.id);
    _newPostIdsLoaded = true;

    if (!useServer) {
      final localTags = _database.getLocalTags(account.id);
      _officialServerTags = const [];
      _managedSavedSearches = const [];
      _totalSavedSearchCount = 0;
      _isLoadingTags = false;
      _tagsError = null;
      _setTags(localTags);
      return;
    }

    _isLoadingTags = true;
    _tagsError = null;
    final cachedServer = _database.loadCachedServerState(account.id);
    if (cachedServer.officialTags.isNotEmpty ||
        cachedServer.managedSavedSearches.isNotEmpty) {
      _officialServerTags = cachedServer.officialTags;
      _managedSavedSearches = [
        for (final saved in cachedServer.managedSavedSearches)
          SavedSearchItem(id: saved.id, name: saved.name, query: saved.query),
      ];
      _rebuildServerMergedTags(persist: false);
    } else {
      _notifySafe();
    }
    try {
      final serverTags = await _apiClient.fetchTagSubscriptions(
        account: account,
        cancelToken: cancelToken,
      );
      if (_disposed ||
          generation != _loadGeneration ||
          (cancelToken?.isCancelled ?? false)) {
        return;
      }
      _officialServerTags = serverTags;
      await _refreshManagedSavedSearchesBestEffort(
        account,
        cancelToken: cancelToken,
      );
      if (_disposed ||
          generation != _loadGeneration ||
          (cancelToken?.isCancelled ?? false)) {
        return;
      }
      _rebuildServerMergedTags();
    } on ApiException catch (error) {
      if (_disposed || generation != _loadGeneration || error.isCancelled) {
        return;
      }
      _tagsError = error.message;
    } finally {
      if (!_disposed && generation == _loadGeneration) {
        _isLoadingTags = false;
        _notifySafe();
      }
    }
  }

  /// Follows one or more rules (one rule per line; spaces on the same line
  /// form a combined AND rule like `"fox paws"` in Local mode).
  Future<FollowActionFeedback> followTag(
    String rawInput, {
    int category = 0,
  }) async {
    final account = activeAccount;
    if (account == null) {
      return const FollowActionFeedback(
        succeeded: false,
        message: 'No active account selected.',
      );
    }
    final rules = parseFollowedTagLines(rawInput);
    if (rules.isEmpty) {
      return const FollowActionFeedback(
        succeeded: false,
        message: 'Enter a tag name to follow.',
      );
    }

    await _database.open();

    if (!isUsingServerSync) {
      final now = _now();
      _database.upsertLocalTagsBatch(account.id, [
        for (final rule in rules)
          (
            name: rule,
            category: isCombinedFollowedTagRule(rule) ? 0 : category,
            createdAt: now,
            backfilled: false,
          ),
      ]);
      _setTags(_database.getLocalTags(account.id));
      final label = rules.length == 1
          ? (isCombinedFollowedTagRule(rules.single)
                ? 'Followed combined rule "${rules.single}" locally'
                : 'Followed ${rules.single} locally')
          : 'Followed ${rules.length} rules locally';
      return FollowActionFeedback(succeeded: true, message: label);
    }

    final existingNames = _tags.map((t) => t.name.toLowerCase()).toSet();
    final newlyRequested = rules
        .where((r) => !existingNames.contains(r.toLowerCase()))
        .toList(growable: false);
    if (newlyRequested.isEmpty) {
      return FollowActionFeedback(
        succeeded: false,
        message: rules.length == 1
            ? '${rules.single}: already subscribed.'
            : 'Those tags are already followed.',
      );
    }

    final hasCombined = newlyRequested.any(isCombinedFollowedTagRule);
    final fitsInOfficialOnly =
        !hasCombined &&
        _managedSavedSearches.isEmpty &&
        _officialServerTags.length + newlyRequested.length <= serverTagLimit;

    if (fitsInOfficialOnly) {
      try {
        final response = await _apiClient.subscribeToTags(
          account: account,
          tagNames: newlyRequested,
        );
        if (response.added.isNotEmpty) {
          final merged = <String, FollowedTag>{
            for (final tag in _officialServerTags) tag.name.toLowerCase(): tag,
          };
          for (final added in response.added) {
            merged[added.name.toLowerCase()] = added;
          }
          _officialServerTags = merged.values.toList();
          _rebuildServerMergedTags();
        }

        if (response.added.isNotEmpty && response.skipped.isEmpty) {
          final label = response.added.length == 1
              ? 'Followed ${response.added.single.name}'
              : 'Followed ${response.added.length} tags';
          return FollowActionFeedback(succeeded: true, message: label);
        }
        if (response.added.isNotEmpty && response.skipped.isNotEmpty) {
          final skippedReason = response.skipped.first;
          return FollowActionFeedback(
            succeeded: true,
            message:
                'Followed ${response.added.length}; skipped ${skippedReason.name} (${skippedReason.reason}).',
          );
        }
        if (response.skipped.isNotEmpty) {
          final first = response.skipped.first;
          return FollowActionFeedback(
            succeeded: false,
            message: '${first.name}: ${first.reason}',
          );
        }
        return const FollowActionFeedback(
          succeeded: false,
          message: 'No tags were added.',
        );
      } on ApiException catch (error) {
        return FollowActionFeedback(succeeded: false, message: error.message);
      }
    }

    final mergedDesired = <String>[
      for (final t in _tags) t.name,
      ...newlyRequested,
    ];
    return _applyServerDesiredRules(account, mergedDesired);
  }

  /// Replaces the active account's followed rules with the line-delimited
  /// entries in [rawInput] (computing additions and removals cleanly for both
  /// Local and Server sync modes).
  Future<FollowActionFeedback> replaceFollowedRules(
    String rawInput, {
    int Function(String tagName)? categoryResolver,
  }) async {
    final account = activeAccount;
    if (account == null) {
      return const FollowActionFeedback(
        succeeded: false,
        message: 'No active account selected.',
      );
    }

    final desiredRules = parseFollowedTagLines(rawInput);
    final desiredSet = desiredRules.toSet();
    final currentMap = <String, FollowedTag>{
      for (final tag in _tags) tag.name.toLowerCase(): tag,
    };

    final toAdd = desiredRules
        .where((rule) => !currentMap.containsKey(rule))
        .toList(growable: false);
    final toRemove = _tags
        .where((tag) => !desiredSet.contains(tag.name.toLowerCase()))
        .toList(growable: false);

    if (toAdd.isEmpty && toRemove.isEmpty) {
      return const FollowActionFeedback(
        succeeded: true,
        message: 'No changes to followed tags.',
      );
    }

    await _database.open();

    if (!isUsingServerSync) {
      final now = _now();
      _database.replaceLocalTags(
        account.id,
        removeNames: toRemove.map((t) => t.name),
        upsertTags: [
          for (final rule in toAdd)
            (
              name: rule,
              category: isCombinedFollowedTagRule(rule)
                  ? 0
                  : (categoryResolver?.call(rule) ?? 0),
              createdAt: now,
              backfilled: false,
            ),
        ],
      );
      _setTags(_database.getLocalTags(account.id));
      if (toAdd.isNotEmpty && toRemove.isNotEmpty) {
        return FollowActionFeedback(
          succeeded: true,
          message:
              'Added ${toAdd.length}, removed ${toRemove.length} followed rules locally.',
        );
      }
      if (toAdd.isNotEmpty) {
        final label = toAdd.length == 1
            ? (isCombinedFollowedTagRule(toAdd.single)
                  ? 'Followed combined rule "${toAdd.single}" locally'
                  : 'Followed ${toAdd.single} locally')
            : 'Followed ${toAdd.length} rules locally';
        return FollowActionFeedback(succeeded: true, message: label);
      }
      return FollowActionFeedback(
        succeeded: true,
        message: toRemove.length == 1
            ? 'Unfollowed ${toRemove.single.name}'
            : 'Removed ${toRemove.length} followed rules locally.',
      );
    }

    return _applyServerDesiredRules(account, desiredRules);
  }

  /// Reconciles [desiredRules] across e621's two server tiers:
  /// 1. Official `/tag_subscriptions.json` (up to [serverTagLimit] = 500 single
  ///    tags of any category).
  /// 2. Managed Saved Searches (`/saved_searches.json`, up to
  ///    [serverSavedSearchLimit] = 250 total saved searches) for combined AND
  ///    rules (e.g. `"fox paws"`) and overflow single tags beyond 500 (split
  ///    into chunks of [serverSavedSearchOverflowChunkSize] = 35 OR tags).
  Future<FollowActionFeedback> _applyServerDesiredRules(
    SiteAccount account,
    List<String> desiredRules,
  ) async {
    final cleaned = <String>[];
    final seen = <String>{};
    for (final raw in desiredRules) {
      final norm = normalizeFollowedTagRule(raw);
      if (norm.isNotEmpty && seen.add(norm)) {
        cleaned.add(norm);
      }
    }

    final desiredSingle = <String>[];
    final desiredCombined = <String>[];
    for (final rule in cleaned) {
      if (isCombinedFollowedTagRule(rule)) {
        desiredCombined.add(rule);
      } else {
        desiredSingle.add(rule);
      }
    }

    // e621 Saved Searches disallow `*` wildcards and `search:` metatags.
    final needsSavedSearch =
        desiredCombined.isNotEmpty || desiredSingle.length > serverTagLimit;
    if (needsSavedSearch) {
      for (final rule in desiredCombined) {
        if (_containsSavedSearchForbiddenToken(rule)) {
          return FollowActionFeedback(
            succeeded: false,
            message:
                'e621 Saved Searches do not allow wildcards (*) or search: metatags ("$rule"). Switch to Local mode to follow that rule.',
          );
        }
      }
    }

    final officialMap = <String, FollowedTag>{
      for (final t in _officialServerTags) t.name.toLowerCase(): t,
    };
    final desiredSingleSet = desiredSingle.toSet();

    // Keep existing official single tags that are still desired so we don't
    // churn subscription IDs unnecessarily.
    final keptOfficial = <String>[
      for (final t in _officialServerTags)
        if (desiredSingleSet.contains(t.name.toLowerCase()))
          t.name.toLowerCase(),
    ];
    final keptOfficialSet = keptOfficial.toSet();
    final newSingleCandidates = desiredSingle
        .where((name) => !keptOfficialSet.contains(name))
        .toList(growable: false);

    final officialToRemove = _officialServerTags
        .where((t) => !desiredSingleSet.contains(t.name.toLowerCase()))
        .toList(growable: false);

    final freeOfficialSlots = (serverTagLimit - keptOfficial.length).clamp(
      0,
      serverTagLimit,
    );
    final officialToAdd = newSingleCandidates
        .take(freeOfficialSlots)
        .toList(growable: false);
    final overflowSingleTags = newSingleCandidates
        .skip(freeOfficialSlots)
        .where((t) => !_containsSavedSearchForbiddenToken(t))
        .toList(growable: false);

    final previousAllSet = _tags.map((t) => t.name.toLowerCase()).toSet();

    try {
      // Check Saved Searches capacity BEFORE mutating if we need Saved Searches.
      final desiredManaged = _buildDesiredManagedSavedSearches(
        overflowSingleTags: overflowSingleTags,
        combinedRules: desiredCombined,
      );
      final touchesSavedSearches =
          desiredManaged.isNotEmpty || _managedSavedSearches.isNotEmpty;

      if (touchesSavedSearches) {
        await _refreshManagedSavedSearchesStrict(account);
        final otherCount =
            (_totalSavedSearchCount - _managedSavedSearches.length).clamp(
              0,
              serverSavedSearchLimit,
            );
        final availableSlots = serverSavedSearchLimit - otherCount;
        if (desiredManaged.length > availableSlots) {
          return FollowActionFeedback(
            succeeded: false,
            message:
                'Both e621 Tag Subscriptions ($serverTagLimit max) and Saved Searches ($serverSavedSearchLimit max) are full. Switch to Local mode completely for unlimited followed tags and combined rules.',
          );
        }
      }

      // 1. Unsubscribe removed official tags first (frees official slots).
      final nextOfficialMap = Map<String, FollowedTag>.from(officialMap);
      var removedOfficialCount = 0;
      for (final removed in officialToRemove) {
        var target = removed;
        if (target.subscriptionId == null) {
          final fresh = await _apiClient.fetchTagSubscriptions(
            account: account,
          );
          for (final f in fresh) {
            if (f.name.toLowerCase() == removed.name.toLowerCase()) {
              target = f;
              break;
            }
          }
        }
        if (target.subscriptionId != null) {
          await _apiClient.unsubscribeFromTag(
            account: account,
            subscriptionId: target.subscriptionId!,
          );
          nextOfficialMap.remove(target.name.toLowerCase());
          removedOfficialCount++;
        }
      }

      // 2. Subscribe new official tags (chunks of 100).
      var addedOfficialCount = 0;
      final skippedByServer = <TagSubscriptionSkipped>[];
      const chunkSize = 100;
      for (var i = 0; i < officialToAdd.length; i += chunkSize) {
        final end = (i + chunkSize < officialToAdd.length)
            ? i + chunkSize
            : officialToAdd.length;
        final chunk = officialToAdd.sublist(i, end);
        final res = await _apiClient.subscribeToTags(
          account: account,
          tagNames: chunk,
        );
        for (final added in res.added) {
          nextOfficialMap[added.name.toLowerCase()] = added;
          addedOfficialCount++;
        }
        skippedByServer.addAll(res.skipped);
      }

      _officialServerTags = nextOfficialMap.values.toList();

      // 3. Reconcile Tier 2 Saved Searches (overflow single tags + combined rules).
      if (touchesSavedSearches) {
        await _reconcileManagedSavedSearches(account, desiredManaged);
      }

      _rebuildServerMergedTags();

      final nextAllSet = _tags.map((t) => t.name.toLowerCase()).toSet();
      final totalAdded = nextAllSet.difference(previousAllSet).length;
      final totalRemoved = previousAllSet.difference(nextAllSet).length;

      if (totalAdded == 0 && totalRemoved == 0) {
        if (skippedByServer.isNotEmpty) {
          final first = skippedByServer.first;
          return FollowActionFeedback(
            succeeded: false,
            message: '${first.name}: ${first.reason}',
          );
        }
        return const FollowActionFeedback(
          succeeded: true,
          message: 'No changes to followed tags.',
        );
      }

      final parts = <String>[];
      if (totalAdded > 0) {
        parts.add(
          totalAdded == 1 ? 'followed 1 rule' : 'followed $totalAdded rules',
        );
      }
      if (totalRemoved > 0) {
        parts.add(
          totalRemoved == 1
              ? 'unfollowed 1 rule'
              : 'unfollowed $totalRemoved rules',
        );
      }
      if (desiredManaged.isNotEmpty) {
        parts.add(
          '${desiredManaged.length} Saved ${desiredManaged.length == 1 ? 'Search' : 'Searches'} synced',
        );
      } else if (addedOfficialCount == 0 &&
          removedOfficialCount == 0 &&
          skippedByServer.isNotEmpty) {
        final first = skippedByServer.first;
        parts.add('skipped ${first.name} (${first.reason})');
      } else if (skippedByServer.isNotEmpty) {
        final first = skippedByServer.first;
        parts.add('skipped ${first.name} (${first.reason})');
      }
      final joined = parts.join(', ');
      return FollowActionFeedback(
        succeeded: true,
        message: '${joined[0].toUpperCase()}${joined.substring(1)}.',
      );
    } on ApiException catch (error) {
      return FollowActionFeedback(succeeded: false, message: error.message);
    }
  }

  /// Unfollows [rawTag] (single tag or combined rule) from either server
  /// subscriptions / managed Saved Searches or local storage.
  Future<FollowActionFeedback> unfollowTag(String rawTag) async {
    final account = activeAccount;
    if (account == null) {
      return const FollowActionFeedback(
        succeeded: false,
        message: 'No active account selected.',
      );
    }
    final normalized = normalizeFollowedTagRule(rawTag);
    if (normalized.isEmpty) {
      return const FollowActionFeedback(
        succeeded: false,
        message: 'Tag cannot be empty.',
      );
    }

    await _database.open();

    if (!isUsingServerSync) {
      _database.deleteLocalTag(account.id, normalized);
      _setTags(_database.getLocalTags(account.id));
      return FollowActionFeedback(
        succeeded: true,
        message: 'Unfollowed $normalized',
      );
    }

    final remaining = _tags
        .where((t) => t.name.toLowerCase() != normalized)
        .map((t) => t.name)
        .toList(growable: false);
    if (remaining.length == _tags.length) {
      await loadTags();
      final reloadedRemaining = _tags
          .where((t) => t.name.toLowerCase() != normalized)
          .map((t) => t.name)
          .toList(growable: false);
      if (reloadedRemaining.length == _tags.length) {
        return FollowActionFeedback(
          succeeded: false,
          message: '$normalized is not in your followed tags.',
        );
      }
      return _applyServerDesiredRules(account, reloadedRemaining);
    }

    // Fast-path: removing an official single tag when no managed Saved Searches exist.
    final officialTarget = _officialServerTags
        .where((t) => t.name.toLowerCase() == normalized)
        .firstOrNull;
    if (officialTarget != null &&
        officialTarget.subscriptionId != null &&
        _managedSavedSearches.isEmpty) {
      try {
        await _apiClient.unsubscribeFromTag(
          account: account,
          subscriptionId: officialTarget.subscriptionId!,
        );
        _officialServerTags = _officialServerTags
            .where((t) => t.name.toLowerCase() != normalized)
            .toList();
        _rebuildServerMergedTags();
        return FollowActionFeedback(
          succeeded: true,
          message: 'Unfollowed $normalized',
        );
      } on ApiException catch (error) {
        return FollowActionFeedback(succeeded: false, message: error.message);
      }
    }

    return _applyServerDesiredRules(account, remaining);
  }

  /// Copies all server-synced tags (official + managed Saved Searches) for the
  /// active account into local SQLite.
  Future<FollowActionFeedback> copyServerTagsToLocal() async {
    final account = activeAccount;
    if (account == null || account.isAnonymous) {
      return const FollowActionFeedback(
        succeeded: false,
        message: 'Sign in to import server-synced tags.',
      );
    }
    await _database.open();
    try {
      final serverTags = await _apiClient.fetchTagSubscriptions(
        account: account,
      );
      _officialServerTags = serverTags;
      await _refreshManagedSavedSearchesBestEffort(account);
      final merged = _mergeOfficialAndManaged(
        serverTags,
        _managedSavedSearches,
      );
      final now = _now();
      _database.upsertLocalTagsBatch(account.id, [
        for (final tag in merged)
          (
            name: tag.name,
            category: tag.category,
            createdAt: tag.createdAt ?? now,
            backfilled: false,
          ),
      ]);
      if (!isUsingServerSync) {
        _setTags(_database.getLocalTags(account.id));
      }
      return FollowActionFeedback(
        succeeded: true,
        message: 'Copied ${merged.length} server tags to Local.',
      );
    } on ApiException catch (error) {
      return FollowActionFeedback(succeeded: false, message: error.message);
    }
  }

  /// Uploads local followed rules to the e621 server: single tags fill official
  /// `/tag_subscriptions.json` (up to 500) first, while combined rules and
  /// overflow single tags automatically sync into e621 Saved Searches (up to
  /// 250 saved searches).
  Future<FollowActionFeedback> copyLocalTagsToServer() async {
    final account = activeAccount;
    if (account == null || account.isAnonymous) {
      return const FollowActionFeedback(
        succeeded: false,
        message: 'Sign in to sync tags to the server.',
      );
    }
    await _database.open();
    final localTags = _database.getLocalTags(account.id);
    if (localTags.isEmpty) {
      return const FollowActionFeedback(
        succeeded: false,
        message: 'No local followed tags to upload.',
      );
    }

    try {
      final serverTags = await _apiClient.fetchTagSubscriptions(
        account: account,
      );
      _officialServerTags = serverTags;
      await _refreshManagedSavedSearchesBestEffort(account);
      final mergedExisting = _mergeOfficialAndManaged(
        serverTags,
        _managedSavedSearches,
      );
      final desired = <String>[
        for (final t in mergedExisting) t.name,
        for (final t in localTags) t.name,
      ];
      final res = await _applyServerDesiredRules(account, desired);
      if (isUsingServerSync) {
        await loadTags();
      }
      return res;
    } on ApiException catch (error) {
      return FollowActionFeedback(succeeded: false, message: error.message);
    }
  }

  /// Cancels any currently running foreground/pull-to-refresh sync.
  void cancelSync() {
    _activeSyncCancelToken?.cancel('Cancelled by user');
    _activeSyncCancelToken = null;
    if (_syncProgress.isSyncing) {
      _syncProgress = const FollowedTagsSyncProgress();
      _notifySafe();
    }
  }

  /// Runs an incremental sync for followed tags, emitting progress updates and
  /// returning per-artist counts for newly posted items.
  ///
  /// Used by both foreground pull-to-refresh and Android background WorkManager.
  Future<FollowedTagsSyncResult> syncNewPosts({
    CancelToken? cancelToken,
    void Function(FollowedTagsSyncProgress progress)? onProgress,
  }) async {
    final account = activeAccount;
    final now = _now();
    if (account == null) {
      return FollowedTagsSyncResult(
        newPostCount: 0,
        artistPostCounts: const {},
        syncedAt: now,
      );
    }

    _activeSyncCancelToken?.cancel('Superseded by new sync');
    final token = cancelToken ?? CancelToken();
    _activeSyncCancelToken = token;

    void emit(int completed, int total, String label) {
      if (!identical(_activeSyncCancelToken, token) || token.isCancelled) {
        return;
      }
      final progress = FollowedTagsSyncProgress(
        isSyncing: true,
        completed: completed,
        total: total,
        statusLabel: label,
      );
      _syncProgress = progress;
      onProgress?.call(progress);
      _notifySafe();
    }

    try {
      await _database.open();
      if (token.isCancelled || _disposed) return _finishCancelled(now, token);
      final meta = _database.getSyncMeta(account.id);
      final previousLastSeenId = meta.lastSeenPostId;

      if (isUsingServerSync) {
        emit(0, 2, 'Syncing subscriptions…');
        final serverTags = await _apiClient.fetchTagSubscriptions(
          account: account,
          cancelToken: token,
        );
        if (token.isCancelled || _disposed) {
          return _finishCancelled(now, token);
        }
        _officialServerTags = serverTags;
        await _refreshManagedSavedSearchesBestEffort(
          account,
          cancelToken: token,
        );
        if (token.isCancelled || _disposed) {
          return _finishCancelled(now, token);
        }
        _rebuildServerMergedTags();

        final partQueries = <String>[
          if (_officialServerTags.isNotEmpty) 'search:subscriptions',
          for (final saved in _managedSavedSearches)
            if (saved.name.isNotEmpty) 'search:${saved.name}',
        ];
        if (partQueries.isEmpty) {
          _database.saveSyncMeta(
            account.id,
            lastSeenPostId: previousLastSeenId,
            lastSyncedAt: now,
          );
          _lastSyncedAt = now;
          return _finishSync(
            FollowedTagsSyncResult(
              newPostCount: 0,
              artistPostCounts: const {},
              syncedAt: now,
            ),
            token,
          );
        }

        final fetched = <SyncedPost>[];
        if (previousLastSeenId <= 0) {
          // First sync seeds the watermark from page 1 across all active parts
          // without flooding historical posts as notifications.
          for (var i = 0; i < partQueries.length; i++) {
            if (token.isCancelled || _disposed) {
              return _finishCancelled(now, token);
            }
            emit(
              i + 1,
              partQueries.length + 1,
              partQueries.length == 1
                  ? 'Checking new posts…'
                  : 'Checking part ${i + 1} / ${partQueries.length}…',
            );
            final pageOne = await _apiClient.fetchPostsExtended(
              account: account,
              tags: partQueries[i],
              page: '1',
              limit: 100,
              cancelToken: token,
            );
            if (token.isCancelled || _disposed) {
              return _finishCancelled(now, token);
            }
            fetched.addAll(pageOne);
          }
          final maxId = _maxPostId(fetched, fallback: previousLastSeenId);
          _database.saveSyncMeta(
            account.id,
            lastSeenPostId: maxId,
            lastSyncedAt: now,
          );
          _lastSyncedAt = now;
          emit(partQueries.length + 1, partQueries.length + 1, 'Up to date');
          return _finishSync(
            FollowedTagsSyncResult(
              newPostCount: 0,
              artistPostCounts: const {},
              syncedAt: now,
            ),
            token,
          );
        }

        for (var i = 0; i < partQueries.length; i++) {
          if (token.isCancelled || _disposed) {
            return _finishCancelled(now, token);
          }
          emit(
            i + 1,
            partQueries.length + 1,
            partQueries.length == 1
                ? 'Checking new posts…'
                : 'Scanning part ${i + 1} / ${partQueries.length}…',
          );
          final baseQuery = '${partQueries[i]} id:>$previousLastSeenId';
          var pageParam = '1';
          final maxPages = partQueries.length == 1
              ? maxIncrementalServerPages
              : 2;
          for (var pageIdx = 0; pageIdx < maxPages; pageIdx++) {
            if (token.isCancelled || _disposed) {
              return _finishCancelled(now, token);
            }
            final batch = await _apiClient.fetchPostsExtended(
              account: account,
              tags: baseQuery,
              page: pageParam,
              limit: 100,
              cancelToken: token,
            );
            if (token.isCancelled || _disposed) {
              return _finishCancelled(now, token);
            }
            if (batch.isEmpty) break;
            fetched.addAll(batch.where((p) => !p.summary.isPending));
            if (batch.length < 100) break;
            var lowestId = batch.first.summary.id;
            for (final p in batch) {
              if (p.summary.id < lowestId) lowestId = p.summary.id;
            }
            pageParam = 'b$lowestId';
          }
        }

        final newPosts = _dedupeNewPosts(fetched, previousLastSeenId);
        final maxId = _maxPostId(fetched, fallback: previousLastSeenId);
        _database.saveSyncResult(
          account.id,
          lastSeenPostId: maxId,
          lastSyncedAt: now,
          newPostIds: newPosts.map((p) => p.summary.id),
        );
        _lastSyncedAt = now;
        _newPostIds = _database.getNewPostIds(account.id);
        _newPostIdsLoaded = true;
        final artistCounts = tallyArtistPostCounts(
          newPosts,
          followedTags: _tagNames,
        );
        emit(partQueries.length + 1, partQueries.length + 1, 'Sync complete');
        return _finishSync(
          FollowedTagsSyncResult(
            newPostCount: newPosts.length,
            artistPostCounts: artistCounts,
            syncedAt: now,
          ),
          token,
        );
      }

      // Local mode: batch single followed tags into OR groups (`~t1 ~t2 ...`)
      // and query each combined multi-tag rule (`fox paws`) as its own AND
      // search so posts must contain every tag in the combined rule.
      final localTags = _database.getLocalTags(account.id);
      _setTags(localTags);
      if (localTags.isEmpty) {
        _database.saveSyncMeta(
          account.id,
          lastSeenPostId: previousLastSeenId,
          lastSyncedAt: now,
        );
        _lastSyncedAt = now;
        return _finishSync(
          FollowedTagsSyncResult(
            newPostCount: 0,
            artistPostCounts: const {},
            syncedAt: now,
          ),
          token,
        );
      }

      final singleTags = <String>[];
      final combinedRules = <String>[];
      for (final tag in localTags) {
        if (isCombinedFollowedTagRule(tag.name)) {
          combinedRules.add(tag.name);
        } else {
          singleTags.add(tag.name);
        }
      }

      final hasExistingCache = _database.cachedPostCount(account.id) > 0;
      final useIncrementalQuery = previousLastSeenId > 0 && hasExistingCache;
      final afterPostId = useIncrementalQuery ? previousLastSeenId : null;
      final maxPagesPerChunk = useIncrementalQuery
          ? maxIncrementalLocalPages
          : 1;

      final queries = <String>[
        for (final batch in _chunkTags(singleTags, localBatchSize))
          _buildLocalBatchQuery(batch, afterPostId: afterPostId),
        for (final rule in combinedRules)
          _buildCombinedRuleQuery(rule, afterPostId: afterPostId),
      ];

      final collectedById = <int, SyncedPost>{};
      for (var i = 0; i < queries.length; i++) {
        if (token.isCancelled || _disposed) {
          return _finishCancelled(now, token);
        }
        emit(i, queries.length, 'Syncing ${i + 1} / ${queries.length}…');
        var pageParam = '1';
        final chunkValid = <SyncedPost>[];
        for (var pageIdx = 0; pageIdx < maxPagesPerChunk; pageIdx++) {
          if (token.isCancelled || _disposed) {
            return _finishCancelled(now, token);
          }
          final batchPosts = await _apiClient.fetchPostsExtended(
            account: account,
            tags: queries[i],
            page: pageParam,
            limit: 100,
            cancelToken: token,
          );
          if (token.isCancelled || _disposed) {
            return _finishCancelled(now, token);
          }
          if (batchPosts.isEmpty) break;
          for (final post in batchPosts) {
            if (post.summary.isPending) continue;
            collectedById[post.summary.id] = post;
            chunkValid.add(post);
          }
          if (batchPosts.length < 100) break;
          var lowestId = batchPosts.first.summary.id;
          for (final p in batchPosts) {
            if (p.summary.id < lowestId) lowestId = p.summary.id;
          }
          pageParam = 'b$lowestId';
        }
        // Persist completed batch incrementally so partial progress survives interruptions.
        if (chunkValid.isNotEmpty) {
          _database.upsertCachedPosts(account.id, chunkValid);
        }
        emit(i + 1, queries.length, 'Syncing ${i + 1} / ${queries.length}…');
      }

      if (!useIncrementalQuery) {
        // Full initial pass already fetched historical posts for all tags.
        _database.markLocalTagsBackfilled(
          account.id,
          localTags.map((t) => t.name),
        );
      } else {
        // Silent 1-page historical backfill for newly added tags (`backfilled = 0`)
        // without inflating "new posts" notification counts.
        final unbackfilled = _database.getUnbackfilledLocalTagNames(account.id);
        if (unbackfilled.isNotEmpty) {
          final bfSingle = <String>[];
          final bfCombined = <String>[];
          for (final name in unbackfilled) {
            if (isCombinedFollowedTagRule(name)) {
              bfCombined.add(name);
            } else {
              bfSingle.add(name);
            }
          }
          final bfTasks = <({String query, List<String> tags})>[
            for (final chunk in _chunkTags(bfSingle, localBatchSize))
              (query: _buildLocalBatchQuery(chunk), tags: chunk),
            for (final rule in bfCombined)
              (query: _buildCombinedRuleQuery(rule), tags: [rule]),
          ];
          for (final task in bfTasks) {
            if (token.isCancelled || _disposed) {
              return _finishCancelled(now, token);
            }
            final bfPosts = await _apiClient.fetchPostsExtended(
              account: account,
              tags: task.query,
              page: '1',
              limit: 100,
              cancelToken: token,
            );
            if (token.isCancelled || _disposed) {
              return _finishCancelled(now, token);
            }
            final validBf = bfPosts
                .where((p) => !p.summary.isPending)
                .toList(growable: false);
            if (validBf.isNotEmpty) {
              _database.upsertCachedPosts(account.id, validBf);
            }
            _database.markLocalTagsBackfilled(account.id, task.tags);
          }
        }
      }

      final fetchedList = collectedById.values.toList();
      final newPosts = previousLastSeenId > 0
          ? _dedupeNewPosts(fetchedList, previousLastSeenId)
          : const <SyncedPost>[];
      final maxId = _maxPostId(fetchedList, fallback: previousLastSeenId);
      _database.saveSyncResult(
        account.id,
        lastSeenPostId: maxId,
        lastSyncedAt: now,
        newPostIds: newPosts.map((p) => p.summary.id),
      );
      _lastSyncedAt = now;
      _newPostIds = _database.getNewPostIds(account.id);
      _newPostIdsLoaded = true;
      final artistCounts = tallyArtistPostCounts(
        newPosts,
        followedTags: _tagNames,
      );
      return _finishSync(
        FollowedTagsSyncResult(
          newPostCount: newPosts.length,
          artistPostCounts: artistCounts,
          syncedAt: now,
        ),
        token,
      );
    } on ApiException catch (error) {
      if (error.isCancelled || token.isCancelled) {
        return _finishCancelled(now, token);
      }
      return _finishSync(
        FollowedTagsSyncResult(
          newPostCount: 0,
          artistPostCounts: const {},
          syncedAt: now,
          errorMessage: error.message,
        ),
        token,
      );
    } finally {
      if (identical(_activeSyncCancelToken, token)) {
        _activeSyncCancelToken = null;
        _syncProgress = const FollowedTagsSyncProgress();
        _notifySafe();
      }
    }
  }

  /// Fetches a page of posts for the Followed Tags feed in either Server or
  /// Local mode.
  Future<List<PostSummary>> fetchFeedPage({
    required int page,
    required int limit,
    String extraQuery = '',
    SearchFilters filters = const SearchFilters(),
    String? pageParam,
    bool approvedOnly = true,
    CancelToken? cancelToken,
  }) async {
    final account = activeAccount;
    if (account == null) return const [];
    await _database.open();
    if (_disposed || activeAccount?.id != account.id) return const [];
    if (page == 1) {
      final latestNew = _database.getNewPostIds(account.id);
      final changed =
          !_newPostIdsLoaded ||
          latestNew.length != _newPostIds.length ||
          !latestNew.containsAll(_newPostIds);
      _newPostIds = latestNew;
      _newPostIdsLoaded = true;
      if (changed) {
        _notifySafe();
      }
    }

    String buildServerTags(SearchQuery query) {
      final base = query.buildTagsParam().trim();
      if (!approvedOnly || query.totalTagCount >= SearchQuery.maxTags) {
        return base;
      }
      return base.isEmpty ? 'status:active' : '$base status:active';
    }

    final shouldTrackServerNewPosts =
        page == 1 &&
        (pageParam == null || pageParam == '1') &&
        extraQuery.trim().isEmpty &&
        filters.activeCount == 0;

    if (isUsingServerSync) {
      if (_managedSavedSearches.isEmpty) {
        final combinedRaw = extraQuery.trim().isEmpty
            ? 'search:subscriptions'
            : 'search:subscriptions ${extraQuery.trim()}';
        final query = SearchQuery(rawText: combinedRaw, filters: filters);
        if (query.exceedsTagLimit) {
          throw const ApiException(
            'Too many tags (40 max, including search:subscriptions and active filters).',
          );
        }
        final fetched = await _apiClient.fetchPosts(
          account: account,
          tags: buildServerTags(query),
          page: pageParam ?? '$page',
          limit: limit,
          cancelToken: cancelToken,
        );
        final visible = approvedOnly
            ? fetched.where((p) => !p.isPending).toList(growable: false)
            : fetched;
        if (shouldTrackServerNewPosts &&
            !_disposed &&
            activeAccount?.id == account.id) {
          _recordServerFeedPageNewPosts(account.id, visible);
        }
        return visible;
      }

      // Multi-part server feed: scan official `search:subscriptions` plus all
      // split `e305`-managed Saved Searches (combined rules + >500 overflow
      // chunks), merge & deduplicate according to active sort order without
      // truncating surplus posts across pages.
      final partRoots = <String>[
        if (_officialServerTags.isNotEmpty) 'search:subscriptions',
        for (final saved in _managedSavedSearches)
          if (saved.name.isNotEmpty) 'search:${saved.name}',
      ];
      if (partRoots.isEmpty) return const [];

      final partTags = <String, String>{};
      for (final root in partRoots) {
        final combinedRaw = extraQuery.trim().isEmpty
            ? root
            : '$root ${extraQuery.trim()}';
        final query = SearchQuery(rawText: combinedRaw, filters: filters);
        if (query.exceedsTagLimit) {
          throw const ApiException(
            'Too many tags (40 max, including active filters).',
          );
        }
        partTags[root] = buildServerTags(query);
      }

      if (partRoots.length == 1) {
        final root = partRoots.single;
        final fetched = await _apiClient.fetchPosts(
          account: account,
          tags: partTags[root]!,
          page: pageParam ?? '$page',
          limit: limit,
          cancelToken: cancelToken,
        );
        final visible = approvedOnly
            ? fetched.where((p) => !p.isPending).toList(growable: false)
            : fetched;
        if (shouldTrackServerNewPosts &&
            !_disposed &&
            activeAccount?.id == account.id) {
          _recordServerFeedPageNewPosts(account.id, visible);
        }
        return visible;
      }

      if (limit <= 0 || page < 1) return const [];

      // Backwards keyset ('a<id>'): return the `limit` posts immediately above
      // `<id>` across all parts without mutating forward merge state.
      if (pageParam != null && pageParam.startsWith('a')) {
        final partResults = await Future.wait([
          for (final root in partRoots)
            _apiClient.fetchPosts(
              account: account,
              tags: partTags[root]!,
              page: pageParam,
              limit: limit,
              cancelToken: cancelToken,
            ),
        ]);
        if (cancelToken?.isCancelled ?? false) return const [];
        final mergedById = <int, PostSummary>{};
        for (final partPosts in partResults) {
          for (final post in partPosts) {
            if (approvedOnly && post.isPending) continue;
            mergedById.putIfAbsent(post.id, () => post);
          }
        }
        final merged = mergedById.values.toList()
          ..sort((a, b) => b.id.compareTo(a.id));
        return merged.length > limit
            ? merged.sublist(merged.length - limit)
            : merged;
      }

      final key = _MultiPartFeedKey(
        accountId: account.id,
        host: account.host,
        partRoots: partRoots,
        extraQuery: extraQuery.trim(),
        filters: filters,
        approvedOnly: approvedOnly,
        limit: limit,
      );

      final isKeysetParam = pageParam != null && pageParam.startsWith('b');
      final keysetAnchorId = isKeysetParam
          ? int.tryParse(pageParam.substring(1))
          : null;

      final existing = _multiPartFeedSession;
      final bool shouldReset =
          existing == null ||
          existing.key != key ||
          (page == 1 && (pageParam == null || pageParam == '1')) ||
          (page == 1 && isKeysetParam) ||
          (isKeysetParam &&
              (existing.lastProducedPage != page - 1 ||
                  keysetAnchorId != existing.lastLowestId));

      if (!shouldReset && page > 1 && existing.pages.containsKey(page)) {
        return List<PostSummary>.unmodifiable(existing.pages[page]!);
      }

      final working = shouldReset
          ? _MultiPartFeedSession.fresh(
              key: key,
              initialPageParam: pageParam,
              isKeysetMode: isKeysetParam,
            )
          : existing.clone();

      if (shouldReset && isKeysetParam) {
        working.lastProducedPage = page - 1;
      } else if (isKeysetParam && working.lastProducedPage == page - 1) {
        working.isKeysetMode = true;
      }

      final comparator = _resolveServerMergeComparator(extraQuery, filters);

      if (page > working.lastProducedPage + 1) {
        final gap = page - working.lastProducedPage;
        if (gap <= 3) {
          for (var p = working.lastProducedPage + 1; p < page; p++) {
            final intermediate = await _produceMultiPartPage(
              working: working,
              targetPage: p,
              account: account,
              partRoots: partRoots,
              partTags: partTags,
              limit: limit,
              approvedOnly: approvedOnly,
              comparator: comparator,
              cancelToken: cancelToken,
            );
            if (intermediate == null) return const [];
          }
        } else {
          working.reAnchorAtNumericPage(page);
        }
      }

      final pageResults = await _produceMultiPartPage(
        working: working,
        targetPage: page,
        account: account,
        partRoots: partRoots,
        partTags: partTags,
        limit: limit,
        approvedOnly: approvedOnly,
        comparator: comparator,
        cancelToken: cancelToken,
      );
      if (pageResults == null) return const [];

      _multiPartFeedSession = working;

      if (shouldTrackServerNewPosts &&
          !_disposed &&
          activeAccount?.id == account.id) {
        _recordServerFeedPageNewPosts(account.id, pageResults);
      }
      return List<PostSummary>.unmodifiable(pageResults);
    }

    // Local mode
    final localTags = _database.getLocalTags(account.id);
    _setTags(localTags);
    if (localTags.isEmpty) return const [];

    if (page == 1 && _database.cachedPostCount(account.id) == 0) {
      final syncResult = await syncNewPosts(cancelToken: cancelToken);
      if (syncResult.errorMessage != null &&
          _database.cachedPostCount(account.id) == 0) {
        throw ApiException(syncResult.errorMessage!);
      }
    }

    final localPosts = await _database.queryCachedPostsPageAsync(
      accountId: account.id,
      page: page,
      limit: limit,
      extraQuery: extraQuery,
      filters: filters,
      activeFollowedTags: _tagNames,
      excludePending: approvedOnly,
    );
    return approvedOnly
        ? localPosts.where((p) => !p.isPending).toList(growable: false)
        : localPosts;
  }

  /// Marks any newly arrived followed posts (`id > lastSeenPostId`) discovered
  /// during an unfiltered page-1 Server Sync feed fetch so the `NEW` badge
  /// appears immediately without advancing `lastSeenPostId` (which remains
  /// owned by [syncNewPosts]).
  void _recordServerFeedPageNewPosts(
    String accountId,
    List<PostSummary> posts,
  ) {
    if (!_database.isOpen || posts.isEmpty) return;
    final meta = _database.getSyncMeta(accountId);
    final previousLastSeenId = meta.lastSeenPostId;
    if (previousLastSeenId <= 0) return;

    final newlyArrivedIds = <int>[
      for (final post in posts)
        if (!post.isPending && post.id > previousLastSeenId) post.id,
    ];
    if (newlyArrivedIds.isEmpty) return;

    _database.markPostsNew(accountId, newlyArrivedIds, discoveredAt: _now());
    final latestNew = _database.getNewPostIds(accountId);
    final changed =
        !_newPostIdsLoaded ||
        latestNew.length != _newPostIds.length ||
        !latestNew.containsAll(_newPostIds);
    _newPostIds = latestNew;
    _newPostIdsLoaded = true;
    if (changed) {
      _notifySafe();
    }
  }

  /// Reflects live vote/favorite updates from the Post Viewer in the local
  /// cached followed-tags feed and any active multi-part server feed session.
  void updateCachedPost(PostSummary updated) {
    final session = _multiPartFeedSession;
    if (session != null) {
      for (final entry in session.pages.entries) {
        final idx = entry.value.indexWhere((p) => p.id == updated.id);
        if (idx >= 0) {
          final nextList = List<PostSummary>.from(entry.value);
          nextList[idx] = updated;
          session.pages[entry.key] = List<PostSummary>.unmodifiable(nextList);
        }
      }
    }
    final account = activeAccount;
    if (account == null || !_database.isOpen) return;
    _database.updateCachedPostSummary(account.id, updated);
  }

  /// Exports all local followed tags, cached posts, and sync watermarks for backup.
  Future<Map<String, dynamic>> exportAllForBackup() async {
    await _database.open();
    if (_disposed) return const {};
    return _database.exportAllData();
  }

  /// Restores followed tags data from a backup payload and refreshes active tags.
  Future<int> restoreFromBackup(
    Map<String, dynamic> data, {
    bool replace = true,
  }) async {
    await _database.open();
    if (_disposed) return 0;
    final restoredCount = _database.importAllData(data, replace: replace);
    await loadTags();
    return restoredCount;
  }

  Future<void> _refreshManagedSavedSearchesBestEffort(
    SiteAccount account, {
    CancelToken? cancelToken,
  }) async {
    try {
      await _refreshManagedSavedSearchesStrict(
        account,
        cancelToken: cancelToken,
      );
    } catch (_) {
      // Non-fatal during passive load/sync (e.g. offline/stubbed clients):
      // official `/tag_subscriptions.json` tags still load normally.
    }
  }

  Future<void> _refreshManagedSavedSearchesStrict(
    SiteAccount account, {
    CancelToken? cancelToken,
  }) async {
    final all = await SiteListingsApi(_apiClient)
        .fetchSavedSearches(account: account, cancelToken: cancelToken);
    if (cancelToken?.isCancelled ?? false) return;
    _totalSavedSearchCount = all.length;
    _managedSavedSearches =
        all.where((item) => item.isManagedFollowedSearch).toList()
          ..sort((a, b) => a.name.compareTo(b.name));
  }

  Future<void> _reconcileManagedSavedSearches(
    SiteAccount account,
    List<({String name, String query})> desired,
  ) async {
    final listingsApi = SiteListingsApi(_apiClient);
    final interactionsApi = CommunityInteractionsApi(_apiClient);
    final existing = List<SavedSearchItem>.from(_managedSavedSearches);
    final otherCount = (_totalSavedSearchCount - existing.length).clamp(
      0,
      serverSavedSearchLimit,
    );
    final nextManaged = <SavedSearchItem>[];

    final sharedLen = existing.length < desired.length
        ? existing.length
        : desired.length;
    for (var i = 0; i < sharedLen; i++) {
      final current = existing[i];
      final target = desired[i];
      if (current.name == target.name && current.query == target.query) {
        nextManaged.add(current);
      } else {
        final updated = await interactionsApi.updateSavedSearch(
          account: account,
          id: current.id,
          query: target.query,
          name: target.name,
          isTracked: false,
        );
        nextManaged.add(updated);
      }
    }

    for (var i = sharedLen; i < desired.length; i++) {
      final target = desired[i];
      final created = await listingsApi.createSavedSearch(
        account: account,
        query: target.query,
        name: target.name,
        isTracked: false,
      );
      nextManaged.add(created);
    }

    for (var i = sharedLen; i < existing.length; i++) {
      await listingsApi.deleteSavedSearch(account: account, id: existing[i].id);
    }

    nextManaged.sort((a, b) => a.name.compareTo(b.name));
    _managedSavedSearches = nextManaged;
    _totalSavedSearchCount = otherCount + nextManaged.length;
  }

  static List<({String name, String query})> _buildDesiredManagedSavedSearches({
    required List<String> overflowSingleTags,
    required List<String> combinedRules,
  }) {
    final desired = <({String name, String query})>[];
    final overflowChunks = _chunkTags(
      overflowSingleTags,
      serverSavedSearchOverflowChunkSize,
    );
    for (var i = 0; i < overflowChunks.length; i++) {
      desired.add((
        name: '${SavedSearchItem.managedFollowedTagsPrefix}${i + 1}',
        query: _buildLocalBatchQuery(overflowChunks[i]),
      ));
    }
    for (var i = 0; i < combinedRules.length; i++) {
      desired.add((
        name: '${SavedSearchItem.managedFollowedRulePrefix}${i + 1}',
        query: combinedRules[i],
      ));
    }
    return desired;
  }

  static List<FollowedTag> _extractManagedFollowedTags(
    List<SavedSearchItem> managed,
  ) {
    final result = <FollowedTag>[];
    for (final item in managed) {
      if (item.name.startsWith(SavedSearchItem.managedFollowedTagsPrefix)) {
        for (final token in item.query.trim().split(_whitespaceRe)) {
          final stripped = token.startsWith('~') ? token.substring(1) : token;
          final norm = normalizeFollowedTagRule(stripped);
          if (norm.isNotEmpty) {
            result.add(FollowedTag(name: norm));
          }
        }
      } else if (item.name.startsWith(
        SavedSearchItem.managedFollowedRulePrefix,
      )) {
        final norm = normalizeFollowedTagRule(item.query);
        if (norm.isNotEmpty) {
          result.add(FollowedTag(name: norm));
        }
      }
    }
    return result;
  }

  static List<FollowedTag> _mergeOfficialAndManaged(
    List<FollowedTag> official,
    List<SavedSearchItem> managed,
  ) {
    final merged = <String, FollowedTag>{};
    for (final tag in _extractManagedFollowedTags(managed)) {
      merged[tag.name.toLowerCase()] = tag;
    }
    for (final tag in official) {
      merged[tag.name.toLowerCase()] = tag;
    }
    return merged.values.toList();
  }

  static bool _containsSavedSearchForbiddenToken(String rule) {
    for (final token in rule.split(_whitespaceRe)) {
      final clean = token.trim().toLowerCase();
      if (clean.contains('*')) return true;
      if (clean.startsWith('search:') || clean.startsWith('-search:')) {
        return true;
      }
    }
    return false;
  }

  void _rebuildServerMergedTags({bool persist = true}) {
    if (persist) {
      final account = activeAccount;
      if (account != null && !account.isAnonymous && _database.isOpen) {
        _database.replaceCachedServerState(
          account.id,
          officialTags: _officialServerTags,
          managedSavedSearches: [
            for (final saved in _managedSavedSearches)
              (id: saved.id, name: saved.name, query: saved.query),
          ],
        );
      }
    }
    _setTags(
      _mergeOfficialAndManaged(_officialServerTags, _managedSavedSearches),
    );
  }

  void _setTags(List<FollowedTag> next) {
    _multiPartFeedSession = null;
    final sorted = List<FollowedTag>.from(next)
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    _tags = sorted;
    _tagNames = {for (final tag in sorted) tag.name.toLowerCase()};
    _notifySafe();
  }

  FollowedTagsSyncResult _finishCancelled(DateTime now, CancelToken token) {
    if (identical(_activeSyncCancelToken, token)) {
      _syncProgress = const FollowedTagsSyncProgress();
      _activeSyncCancelToken = null;
      _notifySafe();
    }
    return FollowedTagsSyncResult(
      newPostCount: 0,
      artistPostCounts: const {},
      syncedAt: now,
      cancelled: true,
    );
  }

  FollowedTagsSyncResult _finishSync(
    FollowedTagsSyncResult result,
    CancelToken token,
  ) {
    _multiPartFeedSession = null;
    if (identical(_activeSyncCancelToken, token)) {
      _syncProgress = const FollowedTagsSyncProgress();
      _activeSyncCancelToken = null;
      _lastSyncResult = result;
      _notifySafe();
    }
    return result;
  }

  static List<List<String>> _chunkTags(List<String> tags, int size) {
    final chunks = <List<String>>[];
    for (var i = 0; i < tags.length; i += size) {
      final end = (i + size < tags.length) ? i + size : tags.length;
      chunks.add(tags.sublist(i, end));
    }
    return chunks;
  }

  static String _buildLocalBatchQuery(List<String> batch, {int? afterPostId}) {
    final tagExpr = batch.length == 1
        ? batch.single
        : batch.map((t) => '~$t').join(' ');
    if (afterPostId != null && afterPostId > 0) {
      return '$tagExpr id:>$afterPostId';
    }
    return tagExpr;
  }

  static String _buildCombinedRuleQuery(String rule, {int? afterPostId}) {
    if (afterPostId != null && afterPostId > 0) {
      return '$rule id:>$afterPostId';
    }
    return rule;
  }

  static List<SyncedPost> _dedupeNewPosts(
    List<SyncedPost> fetched,
    int previousLastSeenId,
  ) {
    final seen = <int>{};
    final result = <SyncedPost>[];
    for (final post in fetched) {
      if (post.summary.id > previousLastSeenId && seen.add(post.summary.id)) {
        result.add(post);
      }
    }
    return result;
  }

  static int _maxPostId(List<SyncedPost> posts, {required int fallback}) {
    var maxId = fallback;
    for (final post in posts) {
      if (post.summary.id > maxId) {
        maxId = post.summary.id;
      }
    }
    return maxId;
  }

  Future<List<PostSummary>?> _produceMultiPartPage({
    required _MultiPartFeedSession working,
    required int targetPage,
    required SiteAccount account,
    required List<String> partRoots,
    required Map<String, String> partTags,
    required int limit,
    required bool approvedOnly,
    required int Function(PostSummary a, PostSummary b)? comparator,
    CancelToken? cancelToken,
  }) async {
    final pageResults = <PostSummary>[];

    while (pageResults.length < limit) {
      while (true) {
        if (cancelToken?.isCancelled ?? false) return null;
        final indicesToRefill = <int>[
          for (var i = 0; i < working.parts.length; i++)
            if (working.parts[i].queue.isEmpty && !working.parts[i].exhausted)
              i,
        ];
        if (indicesToRefill.isEmpty) break;

        final fetchedBatches = await Future.wait([
          for (final i in indicesToRefill)
            _apiClient.fetchPosts(
              account: account,
              tags: partTags[partRoots[i]]!,
              page: working.isKeysetMode
                  ? (working.parts[i].lowestRawId == null
                        ? (working.initialPageParam ?? '$targetPage')
                        : 'b${working.parts[i].lowestRawId}')
                  : '${working.parts[i].nextNumericPage++}',
              limit: limit,
              cancelToken: cancelToken,
            ),
        ]);
        if (cancelToken?.isCancelled ?? false) return null;

        for (var b = 0; b < indicesToRefill.length; b++) {
          final part = working.parts[indicesToRefill[b]];
          final partPosts = fetchedBatches[b];
          if (partPosts.length < limit) {
            part.exhausted = true;
          }
          if (partPosts.isNotEmpty) {
            var minRaw = part.lowestRawId;
            var added = 0;
            for (final post in partPosts) {
              if (minRaw == null || post.id < minRaw) {
                minRaw = post.id;
              }
              if (approvedOnly && post.isPending) continue;
              if (working.emittedIds.contains(post.id)) continue;
              part.queue.add(post);
              added++;
            }
            part.lowestRawId = minRaw;
            if (added == 0) {
              part.consecutiveEmptyRefills++;
              if (part.consecutiveEmptyRefills >= 5) {
                part.exhausted = true;
              }
            } else {
              part.consecutiveEmptyRefills = 0;
            }
          } else {
            part.exhausted = true;
          }
        }
      }

      _PartCursorState? bestPart;
      for (final part in working.parts) {
        if (part.queue.isEmpty) continue;
        if (bestPart == null) {
          bestPart = part;
          continue;
        }
        if (comparator != null) {
          if (comparator(part.queue.first, bestPart.queue.first) < 0) {
            bestPart = part;
          }
        } else {
          if (part.emittedCount < bestPart.emittedCount) {
            bestPart = part;
          }
        }
      }

      if (bestPart == null) break;
      final chosen = bestPart.queue.removeAt(0);
      if (working.emittedIds.add(chosen.id)) {
        bestPart.emittedCount++;
        pageResults.add(chosen);
      }
    }

    working.storePage(targetPage, pageResults);
    return pageResults;
  }

  static int Function(PostSummary a, PostSummary b)?
  _resolveServerMergeComparator(String extraQuery, SearchFilters filters) {
    String? effectiveOrder = filters.order?.trim().toLowerCase();
    for (final rawToken in extraQuery.trim().split(_whitespaceRe)) {
      if (rawToken.isEmpty) continue;
      var token = rawToken.toLowerCase();
      if (token.startsWith('~') || token.startsWith('-')) {
        token = token.substring(1);
      }
      if (token.startsWith('order:')) {
        effectiveOrder = token.substring('order:'.length);
      }
    }

    int tieBreakId(PostSummary a, PostSummary b) => b.id.compareTo(a.id);

    switch (effectiveOrder) {
      case null:
      case '':
      case 'id_desc':
        return (a, b) => b.id.compareTo(a.id);
      case 'id':
      case 'id_asc':
        return (a, b) => a.id.compareTo(b.id);
      case 'score':
        return (a, b) {
          final cmp = b.score.compareTo(a.score);
          return cmp != 0 ? cmp : tieBreakId(a, b);
        };
      case 'score_asc':
        return (a, b) {
          final cmp = a.score.compareTo(b.score);
          return cmp != 0 ? cmp : tieBreakId(a, b);
        };
      case 'favcount':
        return (a, b) {
          final cmp = b.favCount.compareTo(a.favCount);
          return cmp != 0 ? cmp : tieBreakId(a, b);
        };
      case 'favcount_asc':
        return (a, b) {
          final cmp = a.favCount.compareTo(b.favCount);
          return cmp != 0 ? cmp : tieBreakId(a, b);
        };
      case 'duration':
        return (a, b) {
          final cmp = (b.duration ?? 0).compareTo(a.duration ?? 0);
          return cmp != 0 ? cmp : tieBreakId(a, b);
        };
      case 'duration_asc':
        return (a, b) {
          final cmp = (a.duration ?? 0).compareTo(b.duration ?? 0);
          return cmp != 0 ? cmp : tieBreakId(a, b);
        };
      case 'mpixels':
        return (a, b) {
          final cmp = (b.width * b.height).compareTo(a.width * a.height);
          return cmp != 0 ? cmp : tieBreakId(a, b);
        };
      case 'mpixels_asc':
        return (a, b) {
          final cmp = (a.width * a.height).compareTo(b.width * b.height);
          return cmp != 0 ? cmp : tieBreakId(a, b);
        };
      case 'landscape':
        return (a, b) {
          final arA = a.height > 0 && a.width > 0 ? a.width / a.height : 0.0;
          final arB = b.height > 0 && b.width > 0 ? b.width / b.height : 0.0;
          final cmp = arB.compareTo(arA);
          return cmp != 0 ? cmp : tieBreakId(a, b);
        };
      case 'portrait':
        return (a, b) {
          final arA = a.height > 0 && a.width > 0 ? a.width / a.height : 0.0;
          final arB = b.height > 0 && b.width > 0 ? b.width / b.height : 0.0;
          final cmp = arA.compareTo(arB);
          return cmp != 0 ? cmp : tieBreakId(a, b);
        };
      default:
        // Server-only sort orders (hot, updated, comment, comment_asc,
        // comment_count, comment_count_asc, filesize, filesize_asc, random)
        // cannot be globally compared client-side; use balanced round-robin.
        return null;
    }
  }

  void _notifySafe() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _accountRepository.removeListener(_onDependenciesChanged);
    _settingsRepository.removeListener(_onDependenciesChanged);
    _activeSyncCancelToken?.cancel('Repository disposed');
    if (_ownsDatabase) {
      _database.close();
    }
    super.dispose();
  }
}

class _MultiPartFeedKey {
  const _MultiPartFeedKey({
    required this.accountId,
    required this.host,
    required this.partRoots,
    required this.extraQuery,
    required this.filters,
    required this.approvedOnly,
    required this.limit,
  });

  final String accountId;
  final String host;
  final List<String> partRoots;
  final String extraQuery;
  final SearchFilters filters;
  final bool approvedOnly;
  final int limit;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is _MultiPartFeedKey &&
        other.accountId == accountId &&
        other.host == host &&
        listEquals(other.partRoots, partRoots) &&
        other.extraQuery == extraQuery &&
        other.filters == filters &&
        other.approvedOnly == approvedOnly &&
        other.limit == limit;
  }

  @override
  int get hashCode => Object.hash(
    accountId,
    host,
    Object.hashAll(partRoots),
    extraQuery,
    filters,
    approvedOnly,
    limit,
  );
}

class _PartCursorState {
  _PartCursorState({
    this.nextNumericPage = 1,
    this.lowestRawId,
    this.exhausted = false,
    this.consecutiveEmptyRefills = 0,
    this.emittedCount = 0,
    List<PostSummary>? queue,
  }) : queue = queue ?? <PostSummary>[];

  int nextNumericPage;
  int? lowestRawId;
  bool exhausted;
  int consecutiveEmptyRefills;
  int emittedCount;
  final List<PostSummary> queue;

  _PartCursorState clone() => _PartCursorState(
    nextNumericPage: nextNumericPage,
    lowestRawId: lowestRawId,
    exhausted: exhausted,
    consecutiveEmptyRefills: consecutiveEmptyRefills,
    emittedCount: emittedCount,
    queue: List<PostSummary>.from(queue),
  );
}

class _MultiPartFeedSession {
  _MultiPartFeedSession({
    required this.key,
    required this.initialPageParam,
    required this.isKeysetMode,
    required this.parts,
    required this.emittedIds,
    required this.pages,
    required this.lastProducedPage,
    required this.lastLowestId,
  });

  factory _MultiPartFeedSession.fresh({
    required _MultiPartFeedKey key,
    required String? initialPageParam,
    required bool isKeysetMode,
  }) {
    return _MultiPartFeedSession(
      key: key,
      initialPageParam: initialPageParam,
      isKeysetMode: isKeysetMode,
      parts: [
        for (var i = 0; i < key.partRoots.length; i++) _PartCursorState(),
      ],
      emittedIds: <int>{},
      pages: <int, List<PostSummary>>{},
      lastProducedPage: 0,
      lastLowestId: null,
    );
  }

  static const int maxCachedPages = 12;

  final _MultiPartFeedKey key;
  final String? initialPageParam;
  bool isKeysetMode;
  final List<_PartCursorState> parts;
  final Set<int> emittedIds;
  final Map<int, List<PostSummary>> pages;
  int lastProducedPage;
  int? lastLowestId;

  _MultiPartFeedSession clone() {
    final clonedPages = <int, List<PostSummary>>{};
    for (final entry in pages.entries) {
      clonedPages[entry.key] = List<PostSummary>.from(entry.value);
    }
    return _MultiPartFeedSession(
      key: key,
      initialPageParam: initialPageParam,
      isKeysetMode: isKeysetMode,
      parts: [for (final p in parts) p.clone()],
      emittedIds: Set<int>.from(emittedIds),
      pages: clonedPages,
      lastProducedPage: lastProducedPage,
      lastLowestId: lastLowestId,
    );
  }

  void reAnchorAtNumericPage(int page) {
    isKeysetMode = false;
    emittedIds.clear();
    for (final part in parts) {
      part.nextNumericPage = page;
      part.lowestRawId = null;
      part.exhausted = false;
      part.consecutiveEmptyRefills = 0;
      part.emittedCount = 0;
      part.queue.clear();
    }
    lastProducedPage = page - 1;
    lastLowestId = null;
  }

  void storePage(int page, List<PostSummary> posts) {
    pages.remove(page);
    pages[page] = List<PostSummary>.unmodifiable(posts);
    while (pages.length > maxCachedPages) {
      pages.remove(pages.keys.first);
    }
    lastProducedPage = page;
    if (posts.isNotEmpty) {
      var minId = posts.first.id;
      for (final p in posts) {
        if (p.id < minId) minId = p.id;
      }
      lastLowestId = minId;
    } else {
      lastLowestId = null;
    }
  }
}
