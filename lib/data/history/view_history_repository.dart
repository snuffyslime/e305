import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../accounts/account_repository.dart';
import '../posts/post_detail.dart';
import '../posts/post_summary.dart';
import '../posts/post_view_cache.dart';
import '../posts/search_filters.dart';
import 'view_history_database.dart';

/// Manages per-account viewed post history backed by [ViewHistoryDatabase].
class ViewHistoryRepository extends ChangeNotifier {
  ViewHistoryRepository({
    required this._accountRepository,
    ViewHistoryDatabase? database,
  }) : _database = database ?? ViewHistoryDatabase() {
    _lastAccountId = _accountRepository.activeAccount?.id;
    _accountRepository.addListener(_onAccountChanged);
  }

  final AccountRepository _accountRepository;
  final ViewHistoryDatabase _database;

  String? _lastAccountId;
  int _entryCount = 0;
  Set<int> _cachedViewedPostIds = <int>{};
  bool _cachedIdsLoaded = false;
  bool _disposed = false;

  int get entryCount => _entryCount;

  /// Read-only view of the currently cached viewed post IDs for the active
  /// account. Kept incrementally in sync with writes/deletes and account
  /// switches without decoding any stored JSON payloads.
  Set<int> get cachedViewedPostIds =>
      UnmodifiableSetView<int>(_cachedViewedPostIds);

  String? get _activeAccountId => _accountRepository.activeAccount?.id;

  /// Opens the local SQLite database and loads the current account's cached IDs
  /// and count.
  Future<void> initialize() async {
    await _database.open();
    if (_disposed) return;
    _refreshFromDb();
    _safeNotify();
  }

  /// Ensures the database is open and returns the active (or specified
  /// [accountId]) account's viewed post IDs without decoding JSON summaries.
  Future<Set<int>> loadViewedPostIds({String? accountId}) async {
    final targetId = accountId?.trim();
    final effectiveId =
        (targetId != null && targetId.isNotEmpty) ? targetId : _activeAccountId;
    if (effectiveId == null) {
      if (targetId == null || targetId.isEmpty) {
        _cachedViewedPostIds = <int>{};
        _cachedIdsLoaded = true;
        _entryCount = 0;
      }
      return const <int>{};
    }
    if (!_database.isOpen) {
      await _database.open();
    }
    if (_disposed) {
      return cachedViewedPostIds;
    }
    final ids = _database.getViewedPostIds(effectiveId);
    if (effectiveId == _activeAccountId) {
      _cachedViewedPostIds = ids;
      _cachedIdsLoaded = true;
      _entryCount = _cachedViewedPostIds.length;
    }
    return Set<int>.unmodifiable(ids);
  }

  /// Loads account-scoped lightweight history rows for Feed profile building
  /// without reading other accounts' entries.
  Future<List<Map<String, dynamic>>> loadFeedHistorySignals(
    String accountId, {
    int limit = 1000,
  }) async {
    final trimmed = accountId.trim();
    if (trimmed.isEmpty || limit <= 0) return const [];
    if (!_database.isOpen) {
      await _database.open();
    }
    if (_disposed) return const [];
    return _database.loadFeedHistorySignals(trimmed, limit: limit);
  }

  void _onAccountChanged() {
    final nextId = _activeAccountId;
    if (nextId == _lastAccountId) return;
    _lastAccountId = nextId;
    _refreshFromDb();
    _safeNotify();
  }

  void _refreshFromDb() {
    if (!_database.isOpen) {
      _entryCount = 0;
      _cachedViewedPostIds = <int>{};
      _cachedIdsLoaded = false;
      return;
    }
    final accountId = _activeAccountId;
    if (accountId == null) {
      _entryCount = 0;
      _cachedViewedPostIds = <int>{};
      _cachedIdsLoaded = true;
      return;
    }
    _cachedViewedPostIds = _database.getViewedPostIds(accountId);
    _cachedIdsLoaded = true;
    _entryCount = _cachedViewedPostIds.length;
  }

  /// Records that the user viewed [summary] under the active account, moving it
  /// to the top of the history list.
  Future<void> recordView(
    PostSummary summary, {
    PostDetail? detail,
    DateTime? viewedAt,
  }) async {
    final account = _accountRepository.activeAccount;
    final accountId = account?.id;
    if (account == null || accountId == null) return;
    if (!_database.isOpen) {
      await _database.open();
    }
    if (_disposed || _activeAccountId != accountId) return;
    final resolvedDetail =
        detail ??
        summary.preloadedDetail ??
        PostViewCache.instance.getDetail(account, summary.id);
    _database.recordView(
      accountId,
      summary,
      detail: resolvedDetail,
      viewedAt: viewedAt,
    );
    final prunedIds = _database.takeLastPrunedPostIds();
    if (_cachedIdsLoaded) {
      _cachedViewedPostIds.add(summary.id);
      if (prunedIds.isNotEmpty) {
        _cachedViewedPostIds.removeAll(prunedIds);
      }
      if (_cachedViewedPostIds.length >
          ViewHistoryDatabase.maxEntriesPerAccount) {
        _cachedViewedPostIds = _database.getViewedPostIds(accountId);
      }
      _entryCount = _cachedViewedPostIds.length;
    } else {
      _refreshFromDb();
    }
    _safeNotify();
  }

  /// Records multiple viewed [posts] under the active account in a single
  /// SQLite transaction.
  Future<void> recordViewsBatch(
    List<PostSummary> posts, {
    DateTime? viewedAt,
  }) async {
    if (posts.isEmpty) return;
    final account = _accountRepository.activeAccount;
    final accountId = account?.id;
    if (account == null || accountId == null) return;
    if (!_database.isOpen) {
      await _database.open();
    }
    if (_disposed || _activeAccountId != accountId) return;
    final detailsById = <int, PostDetail>{};
    for (final post in posts) {
      if (post.preloadedDetail != null) continue;
      final cached = PostViewCache.instance.getDetail(account, post.id);
      if (cached != null) {
        detailsById[post.id] = cached;
      }
    }
    _database.recordViewsBatch(
      accountId,
      posts,
      viewedAt: viewedAt,
      detailsById: detailsById.isEmpty ? null : detailsById,
    );
    final prunedIds = _database.takeLastPrunedPostIds();
    if (_cachedIdsLoaded) {
      for (final post in posts) {
        _cachedViewedPostIds.add(post.id);
      }
      if (prunedIds.isNotEmpty) {
        _cachedViewedPostIds.removeAll(prunedIds);
      }
      if (_cachedViewedPostIds.length >
          ViewHistoryDatabase.maxEntriesPerAccount) {
        _cachedViewedPostIds = _database.getViewedPostIds(accountId);
      }
      _entryCount = _cachedViewedPostIds.length;
    } else {
      _refreshFromDb();
    }
    _safeNotify();
  }

  /// Updates an existing history entry's summary/tags in place without
  /// changing its viewed timestamp.
  void updatePost(PostSummary updated, {PostDetail? detail}) {
    final account = _accountRepository.activeAccount;
    final accountId = account?.id;
    if (account == null || accountId == null || !_database.isOpen) return;
    final resolvedDetail =
        detail ??
        updated.preloadedDetail ??
        PostViewCache.instance.getDetail(account, updated.id);
    _database.updatePostSummary(accountId, updated, detail: resolvedDetail);
  }

  /// Removes specific [postIds] from the active account's history.
  Future<void> removePosts(Iterable<int> postIds) async {
    final accountId = _activeAccountId;
    if (accountId == null) return;
    if (!_database.isOpen) {
      await _database.open();
    }
    if (_disposed || _activeAccountId != accountId) return;
    _database.removePosts(accountId, postIds);
    if (_cachedIdsLoaded) {
      _cachedViewedPostIds.removeAll(postIds);
      _entryCount = _cachedViewedPostIds.length;
    } else {
      _refreshFromDb();
    }
    _safeNotify();
  }

  /// Clears all viewed post history for the active account.
  Future<void> clearHistory() async {
    final accountId = _activeAccountId;
    if (accountId == null) return;
    if (!_database.isOpen) {
      await _database.open();
    }
    if (_disposed || _activeAccountId != accountId) return;
    _database.clearHistory(accountId);
    _cachedViewedPostIds = <int>{};
    _cachedIdsLoaded = true;
    _entryCount = 0;
    _safeNotify();
  }

  /// Exports all per-account history entries for backup.
  Future<List<Map<String, dynamic>>> exportAllForBackup() async {
    if (!_database.isOpen) {
      await _database.open();
    }
    if (_disposed) return const [];
    return _database.exportAllRows();
  }

  /// Exports viewed history entries for [accountId] ordered most recent first.
  Future<List<Map<String, dynamic>>> exportAccountRows(String accountId) async {
    if (!_database.isOpen) {
      await _database.open();
    }
    if (_disposed) return const [];
    return _database.exportAccountRows(accountId);
  }

  /// Restores history entries from a backup and refreshes local state.
  Future<int> restoreFromBackup(
    List<Map<String, dynamic>> rows, {
    bool replace = true,
  }) async {
    if (!_database.isOpen) {
      await _database.open();
    }
    if (_disposed) return 0;
    final count = _database.importRows(rows, replace: replace);
    _refreshFromDb();
    _safeNotify();
    return count;
  }

  /// Fetches a page of viewed posts for the active account (most recent first).
  Future<List<PostSummary>> fetchHistoryPage({
    required int page,
    required int limit,
    String extraQuery = '',
    SearchFilters filters = const SearchFilters(),
  }) async {
    final accountId = _activeAccountId;
    if (accountId == null) return const [];
    if (!_database.isOpen) {
      await _database.open();
    }
    if (_disposed || !_database.isOpen) return const [];
    final results = await _database.queryPageAsync(
      accountId: accountId,
      page: page,
      limit: limit,
      extraQuery: extraQuery,
      filters: filters,
    );
    if (_disposed || !_database.isOpen || _activeAccountId != accountId) {
      return const [];
    }
    return results;
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _accountRepository.removeListener(_onAccountChanged);
    _database.close();
    super.dispose();
  }
}
