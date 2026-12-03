import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import 'feed_models.dart';

/// Local SQLite store recording per-account interaction signals and optional
/// signed-in hydration snapshots for on-device Feed personalization.
class UserSignalStore extends ChangeNotifier {
  UserSignalStore({
    Future<Directory> Function()? baseDirectoryProvider,
    bool inMemory = false,
    DateTime Function()? now,
  }) : _baseDirectoryProvider =
           baseDirectoryProvider ?? getApplicationSupportDirectory,
       _isInMemory = inMemory,
       _now = now ?? (() => DateTime.now().toUtc());

  /// Creates an isolated in-memory SQLite store for unit and widget tests.
  factory UserSignalStore.inMemory({DateTime Function()? now}) =>
      UserSignalStore(inMemory: true, now: now);

  static const String fileName = 'feed_signals.sqlite';
  static const int maxSignalsPerAccount = 5000;
  static const int maxImpressionsPerAccount = 500;
  static const Duration impressionRetention = Duration(days: 14);
  static const double _ln2 = 0.6931471805599453;
  static const double _dismissHalfLifeDays = 60.0;
  static const double _downvoteHalfLifeDays = 45.0;
  static const double _unfavoriteHalfLifeDays = 21.0;
  static final RegExp _whitespaceRe = RegExp(r'\s+');

  final Future<Directory> Function() _baseDirectoryProvider;
  final bool _isInMemory;
  final DateTime Function() _now;

  Database? _db;
  Future<void>? _openFuture;
  bool _disposed = false;
  int _mutationVersion = 0;

  bool get isOpen => _db != null;

  /// Monotonically incremented whenever signals or caches change.
  int get mutationVersion => _mutationVersion;

  Future<void> initialize() => open();

  /// Opens (and initializes schema for) the SQLite database if not already open.
  Future<void> open() {
    if (_disposed) return Future<void>.value();
    if (_db != null) return Future<void>.value();
    return _openFuture ??= _doOpen().whenComplete(() {
      _openFuture = null;
    });
  }

  Future<void> _doOpen() async {
    if (_db != null || _disposed) return;
    final Database db;
    if (_isInMemory) {
      db = sqlite3.openInMemory();
    } else {
      final dir = await _baseDirectoryProvider();
      await dir.create(recursive: true);
      final path = '${dir.path}${Platform.pathSeparator}$fileName';
      db = sqlite3.open(path);
    }
    _initSchema(db);
    _db = db;
  }

  /// Closes the underlying SQLite handle without marking this store disposed.
  void close() {
    _db?.dispose();
    _db = null;
    _openFuture = null;
  }

  @override
  void dispose() {
    _disposed = true;
    close();
    super.dispose();
  }

  void _initSchema(Database db) {
    db.execute('PRAGMA journal_mode = WAL;');
    db.execute('PRAGMA synchronous = NORMAL;');
    db.execute('PRAGMA temp_store = MEMORY;');
    db.execute('PRAGMA busy_timeout = 5000;');
    db.execute('''
      CREATE TABLE IF NOT EXISTS signal_events (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        account_id TEXT NOT NULL,
        signal_type TEXT NOT NULL,
        post_id INTEGER,
        tags_json TEXT NOT NULL,
        query_text TEXT,
        created_at INTEGER NOT NULL
      );
    ''');
    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_signal_events_account_time
      ON signal_events (account_id, created_at DESC, id DESC);
    ''');
    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_signal_events_account_type_post
      ON signal_events (account_id, signal_type, post_id);
    ''');
    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_signal_events_account_type_time
      ON signal_events (account_id, signal_type, created_at ASC, id ASC);
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS feed_hydration_cache (
        account_id TEXT PRIMARY KEY NOT NULL,
        hydrated_at INTEGER NOT NULL,
        payload_json TEXT NOT NULL
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS feed_impressions (
        account_id TEXT NOT NULL,
        post_id INTEGER NOT NULL,
        created_at INTEGER NOT NULL,
        PRIMARY KEY (account_id, post_id)
      );
    ''');
    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_feed_impressions_account_time
      ON feed_impressions (account_id, created_at DESC);
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS arm_stats (
        account_id TEXT NOT NULL,
        arm_kind TEXT NOT NULL,
        alpha REAL NOT NULL DEFAULT 2.0,
        beta REAL NOT NULL DEFAULT 4.0,
        impressions INTEGER NOT NULL DEFAULT 0,
        rewards REAL NOT NULL DEFAULT 0.0,
        updated_at INTEGER NOT NULL,
        PRIMARY KEY (account_id, arm_kind)
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS feed_post_arms (
        account_id TEXT NOT NULL,
        post_id INTEGER NOT NULL,
        arms_csv TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        PRIMARY KEY (account_id, post_id)
      );
    ''');
    if (db.userVersion < 1) {
      // Previous versions counted fetched pages as impressions and learned
      // from passive opens. Retain explicit actions and clear derived data.
      db.execute('BEGIN TRANSACTION');
      try {
        db.execute('DELETE FROM arm_stats');
        db.execute('DELETE FROM feed_post_arms');
        db.execute('DELETE FROM feed_impressions');
        db.userVersion = 1;
        db.execute('COMMIT');
      } catch (_) {
        db.execute('ROLLBACK');
        rethrow;
      }
    }
  }

  /// Records an interaction signal for [accountId].
  ///
  /// Strictly fire-and-forget safe: swallows I/O or lifecycle errors so UI
  /// callers are never disrupted.
  Future<void> recordSignal({
    required String accountId,
    required UserSignalType type,
    int? postId,
    List<String> tags = const [],
    String? queryText,
    DateTime? timestamp,
    int? dwellMs,
  }) async {
    if (_disposed) return;
    final trimmedAccount = accountId.trim();
    if (trimmedAccount.isEmpty) return;

    try {
      await open();
      final db = _db;
      if (_disposed || db == null) return;

      final nowUtc = (timestamp ?? _now()).toUtc();
      final ts = nowUtc.microsecondsSinceEpoch;

      if (type == UserSignalType.feedImpression) {
        if (postId != null) {
          db.execute('BEGIN TRANSACTION');
          try {
            _upsertImpressionLocked(db, trimmedAccount, postId, ts);
            _pruneImpressionsLocked(db, trimmedAccount, nowUtc);
            db.execute('COMMIT');
          } catch (_) {
            db.execute('ROLLBACK');
            rethrow;
          }
        }
        return;
      }

      final normalizedTags = _normalizeTags(tags);
      final normalizedQuery = queryText?.trim();

      db.execute('BEGIN TRANSACTION');
      try {
        db.execute(
          '''
          INSERT INTO signal_events
            (account_id, signal_type, post_id, tags_json, query_text, created_at)
          VALUES (?, ?, ?, ?, ?, ?)
          ''',
          [
            trimmedAccount,
            type.storageValue,
            postId,
            jsonEncode(normalizedTags),
            (normalizedQuery == null || normalizedQuery.isEmpty)
                ? null
                : normalizedQuery,
            ts,
          ],
        );
        if (postId != null) {
          _applyArmRewardFromPostLocked(db, trimmedAccount, postId, type, ts);
        }
        _pruneAccountLocked(db, trimmedAccount);
        db.execute('COMMIT');
      } catch (_) {
        db.execute('ROLLBACK');
        rethrow;
      }

      if (type != UserSignalType.viewerOpen) {
        _mutationVersion++;
        _safeNotify();
      }
    } catch (_) {
      // Fire-and-forget safe: never propagate storage failures to UI callers.
    }
  }

  /// Records a batch of [postIds] shown in the Feed for soft impression fatigue.
  Future<void> recordImpressions(
    String accountId,
    Iterable<int> postIds, {
    DateTime? timestamp,
  }) async {
    if (_disposed) return;
    final trimmedAccount = accountId.trim();
    if (trimmedAccount.isEmpty) return;
    final ids = postIds.where((id) => id > 0).toSet();
    if (ids.isEmpty) return;

    try {
      await open();
      final db = _db;
      if (_disposed || db == null) return;

      final nowUtc = (timestamp ?? _now()).toUtc();
      final ts = nowUtc.microsecondsSinceEpoch;
      db.execute('BEGIN TRANSACTION');
      try {
        for (final postId in ids) {
          _upsertImpressionLocked(db, trimmedAccount, postId, ts);
        }
        _pruneImpressionsLocked(db, trimmedAccount, nowUtc);
        db.execute('COMMIT');
      } catch (_) {
        db.execute('ROLLBACK');
        rethrow;
      }
    } catch (_) {
      // Best-effort impression tracking.
    }
  }

  /// Returns recent Feed impression timestamps keyed by `postId` within [maxAge].
  Future<Map<int, DateTime>> getRecentImpressions(
    String accountId, {
    Duration maxAge = const Duration(hours: 72),
  }) async {
    if (_disposed) return const {};
    final trimmedAccount = accountId.trim();
    if (trimmedAccount.isEmpty) return const {};

    try {
      await open();
      final db = _db;
      if (_disposed || db == null) return const {};

      final cutoffMicros = _now()
          .toUtc()
          .subtract(maxAge)
          .microsecondsSinceEpoch;
      final rows = db.select(
        '''
        SELECT post_id, created_at
        FROM feed_impressions
        WHERE account_id = ? AND created_at >= ?
        ORDER BY created_at DESC
        LIMIT ?
        ''',
        [trimmedAccount, cutoffMicros, maxImpressionsPerAccount],
      );
      return Map.unmodifiable({
        for (final row in rows)
          if (row['post_id'] is int || row['post_id'] is num)
            (row['post_id'] as num)
                .toInt(): DateTime.fromMicrosecondsSinceEpoch(
              (row['created_at'] as num?)?.toInt() ?? 0,
              isUtc: true,
            ),
      });
    } catch (_) {
      return const {};
    }
  }

  /// Records which retrieval [FeedArmKind]s surfaced each displayed post and
  /// updates arm impression counts in `arm_stats`.
  Future<void> recordArmImpressions(
    String accountId,
    Map<int, Set<FeedArmKind>> postArmsById, {
    DateTime? timestamp,
    bool recordDisplay = false,
  }) async {
    if (_disposed || postArmsById.isEmpty) return;
    final trimmedAccount = accountId.trim();
    if (trimmedAccount.isEmpty) return;

    try {
      await open();
      final db = _db;
      if (_disposed || db == null) return;

      final nowUtc = (timestamp ?? _now()).toUtc();
      final ts = nowUtc.microsecondsSinceEpoch;
      final armImpressionIncrements = <FeedArmKind, int>{};

      db.execute('BEGIN TRANSACTION');
      try {
        for (final entry in postArmsById.entries) {
          if (recordDisplay) {
            _upsertImpressionLocked(db, trimmedAccount, entry.key, ts);
          }
          if (entry.value.isEmpty) continue;
          final armsCsv = entry.value.map((a) => a.name).join(',');
          db.execute(
            '''
            INSERT INTO feed_post_arms (account_id, post_id, arms_csv, created_at)
            VALUES (?, ?, ?, ?)
            ON CONFLICT(account_id, post_id) DO UPDATE SET
              arms_csv = excluded.arms_csv,
              created_at = excluded.created_at
            ''',
            [trimmedAccount, entry.key, armsCsv, ts],
          );
          for (final arm in entry.value) {
            armImpressionIncrements[arm] =
                (armImpressionIncrements[arm] ?? 0) + 1;
          }
        }
        for (final armEntry in armImpressionIncrements.entries) {
          _upsertArmStatsLocked(
            db,
            trimmedAccount,
            armEntry.key,
            impressionDelta: armEntry.value,
            ts: ts,
          );
        }
        _prunePostArmsLocked(db, trimmedAccount);
        if (recordDisplay) _pruneImpressionsLocked(db, trimmedAccount, nowUtc);
        db.execute('COMMIT');
      } catch (_) {
        db.execute('ROLLBACK');
        rethrow;
      }
    } catch (_) {
      // Best-effort bandit tracking.
    }
  }

  /// Returns per-arm Beta-Bernoulli / UCB1 reward statistics for [accountId].
  Future<Map<FeedArmKind, ArmRewardStats>> getArmStats(String accountId) async {
    if (_disposed) return const {};
    final trimmedAccount = accountId.trim();
    if (trimmedAccount.isEmpty) return const {};

    try {
      await open();
      final db = _db;
      if (_disposed || db == null) return const {};

      final rows = db.select(
        '''
        SELECT arm_kind, alpha, beta, impressions, rewards
        FROM arm_stats
        WHERE account_id = ?
        ''',
        [trimmedAccount],
      );
      final out = <FeedArmKind, ArmRewardStats>{};
      for (final row in rows) {
        final rawKind = row['arm_kind'] as String? ?? '';
        FeedArmKind? kind;
        for (final candidate in FeedArmKind.values) {
          if (candidate.name == rawKind) {
            kind = candidate;
            break;
          }
        }
        if (kind == null) continue;
        out[kind] = ArmRewardStats(
          armKind: kind,
          alpha: (row['alpha'] as num?)?.toDouble() ?? 2.0,
          beta: (row['beta'] as num?)?.toDouble() ?? 4.0,
          impressions: (row['impressions'] as num?)?.toInt() ?? 0,
          rewards: (row['rewards'] as num?)?.toDouble() ?? 0.0,
        );
      }
      return Map.unmodifiable(out);
    } catch (_) {
      return const {};
    }
  }

  /// Returns recent signal events for [accountId], ordered newest first.
  Future<List<UserSignalEvent>> getRecentSignals(
    String accountId, {
    int limit = 500,
    Set<UserSignalType>? types,
  }) async {
    if (_disposed || limit <= 0) return const [];
    final trimmedAccount = accountId.trim();
    if (trimmedAccount.isEmpty) return const [];

    try {
      await open();
      final db = _db;
      if (_disposed || db == null) return const [];

      final includeImpressions =
          types != null && types.contains(UserSignalType.feedImpression);
      final eventTypes = types
          ?.where((t) => t != UserSignalType.feedImpression)
          .toSet();

      final events = <UserSignalEvent>[];
      if (eventTypes == null || eventTypes.isNotEmpty) {
        final ResultSet rows;
        if (eventTypes == null || eventTypes.isEmpty) {
          rows = db.select(
            '''
            SELECT id, account_id, signal_type, post_id, tags_json, query_text, created_at
            FROM signal_events
            WHERE account_id = ?
            ORDER BY created_at DESC, id DESC
            LIMIT ?
            ''',
            [trimmedAccount, limit],
          );
        } else {
          final placeholders = List.filled(eventTypes.length, '?').join(', ');
          rows = db.select(
            '''
            SELECT id, account_id, signal_type, post_id, tags_json, query_text, created_at
            FROM signal_events
            WHERE account_id = ? AND signal_type IN ($placeholders)
            ORDER BY created_at DESC, id DESC
            LIMIT ?
            ''',
            [trimmedAccount, for (final t in eventTypes) t.storageValue, limit],
          );
        }

        for (final row in rows) {
          final type = UserSignalType.fromStorage(
            row['signal_type'] as String? ?? '',
          );
          if (type == null) continue;
          events.add(
            UserSignalEvent(
              id: (row['id'] as num?)?.toInt(),
              accountId: row['account_id'] as String? ?? trimmedAccount,
              type: type,
              postId: (row['post_id'] as num?)?.toInt(),
              tags: _decodeTagsJson(row['tags_json'] as String?),
              queryText: row['query_text'] as String?,
              createdAt: DateTime.fromMicrosecondsSinceEpoch(
                (row['created_at'] as num?)?.toInt() ?? 0,
                isUtc: true,
              ),
            ),
          );
        }
      }

      if (includeImpressions) {
        final impRows = db.select(
          '''
          SELECT account_id, post_id, created_at
          FROM feed_impressions
          WHERE account_id = ?
          ORDER BY created_at DESC
          LIMIT ?
          ''',
          [trimmedAccount, limit],
        );
        for (final row in impRows) {
          events.add(
            UserSignalEvent(
              accountId: row['account_id'] as String? ?? trimmedAccount,
              type: UserSignalType.feedImpression,
              postId: (row['post_id'] as num?)?.toInt(),
              createdAt: DateTime.fromMicrosecondsSinceEpoch(
                (row['created_at'] as num?)?.toInt() ?? 0,
                isUtc: true,
              ),
            ),
          );
        }
        events.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      }

      if (events.length > limit) {
        return List.unmodifiable(events.take(limit));
      }
      return List.unmodifiable(events);
    } catch (_) {
      return const [];
    }
  }

  /// Returns all post IDs explicitly dismissed via `feed_dismiss` for [accountId].
  Future<Set<int>> getDismissedPostIds(String accountId) async {
    if (_disposed) return const {};
    final trimmedAccount = accountId.trim();
    if (trimmedAccount.isEmpty) return const {};

    try {
      await open();
      final db = _db;
      if (_disposed || db == null) return const {};

      final rows = db.select(
        '''
        SELECT DISTINCT post_id
        FROM signal_events
        WHERE account_id = ? AND signal_type = ? AND post_id IS NOT NULL
        ''',
        [trimmedAccount, UserSignalType.feedDismiss.storageValue],
      );
      return {for (final row in rows) ?(row['post_id'] as num?)?.toInt()};
    } catch (_) {
      return const {};
    }
  }

  /// Returns a time-decayed tag -> penalty map derived from `feedDismiss`
  /// (separating strong tag-level vs light post-level weight, 60d half-life),
  /// uncancelled `downvote` signals (45d half-life), and uncancelled
  /// `unfavorite` signals (21d half-life) for [accountId].
  Future<Map<String, double>> getPenalizedTags(String accountId) async {
    final events = await getRecentSignals(
      accountId,
      limit: maxSignalsPerAccount,
      types: {
        UserSignalType.feedDismiss,
        UserSignalType.downvote,
        UserSignalType.upvote,
        UserSignalType.clearVote,
        UserSignalType.unfavorite,
        UserSignalType.favorite,
      },
    );
    if (events.isEmpty) return const {};

    final nowUtc = _now().toUtc();
    final penalties = <String, double>{};
    // Track latest vote and favorite state per postId (events are newest-first).
    final seenVotePostIds = <int>{};
    final seenFavPostIds = <int>{};

    for (final event in events) {
      final ageDays = math.max(
        0.0,
        nowUtc.difference(event.createdAt.toUtc()).inSeconds / 86400.0,
      );
      switch (event.type) {
        case UserSignalType.feedDismiss:
          final decay = math.exp(-_ln2 * ageDays / _dismissHalfLifeDays);
          final baseWeight = event.postId == null ? 2.0 : 0.35;
          final weight = baseWeight * decay;
          for (final tag in event.tags) {
            penalties[tag] = (penalties[tag] ?? 0.0) + weight;
          }
        case UserSignalType.downvote:
          final postId = event.postId;
          if (postId != null && !seenVotePostIds.add(postId)) {
            continue;
          }
          final decay = math.exp(-_ln2 * ageDays / _downvoteHalfLifeDays);
          final weight = 1.0 * decay;
          for (final tag in event.tags) {
            penalties[tag] = (penalties[tag] ?? 0.0) + weight;
          }
        case UserSignalType.upvote:
        case UserSignalType.clearVote:
          if (event.postId != null) {
            seenVotePostIds.add(event.postId!);
          }
        case UserSignalType.unfavorite:
          final postId = event.postId;
          if (postId != null && !seenFavPostIds.add(postId)) {
            continue;
          }
          final decay = math.exp(-_ln2 * ageDays / _unfavoriteHalfLifeDays);
          final weight = 0.35 * decay;
          for (final tag in event.tags) {
            penalties[tag] = (penalties[tag] ?? 0.0) + weight;
          }
        case UserSignalType.favorite:
          if (event.postId != null) {
            seenFavPostIds.add(event.postId!);
          }
        default:
          break;
      }
    }
    return Map.unmodifiable(penalties);
  }

  /// Clears all recorded signals, impressions, arm stats, and cached hydration
  /// state for [accountId].
  Future<void> clearAccountSignals(String accountId) async {
    if (_disposed) return;
    final trimmedAccount = accountId.trim();
    if (trimmedAccount.isEmpty) return;

    try {
      await open();
      final db = _db;
      if (_disposed || db == null) return;

      db.execute('BEGIN TRANSACTION');
      try {
        db.execute('DELETE FROM signal_events WHERE account_id = ?', [
          trimmedAccount,
        ]);
        db.execute('DELETE FROM feed_hydration_cache WHERE account_id = ?', [
          trimmedAccount,
        ]);
        db.execute('DELETE FROM feed_impressions WHERE account_id = ?', [
          trimmedAccount,
        ]);
        db.execute('DELETE FROM arm_stats WHERE account_id = ?', [
          trimmedAccount,
        ]);
        db.execute('DELETE FROM feed_post_arms WHERE account_id = ?', [
          trimmedAccount,
        ]);
        db.execute('COMMIT');
      } catch (_) {
        db.execute('ROLLBACK');
        rethrow;
      }

      _mutationVersion++;
      _safeNotify();
    } catch (_) {
      // Never throw to UI callers.
    }
  }

  /// Reads the cached signed-in hydration payload for [accountId] if present
  /// and younger than [maxAge] (when specified).
  Future<Map<String, dynamic>?> getHydrationCache(
    String accountId, {
    Duration? maxAge,
  }) async {
    if (_disposed) return null;
    final trimmedAccount = accountId.trim();
    if (trimmedAccount.isEmpty) return null;

    try {
      await open();
      final db = _db;
      if (_disposed || db == null) return null;

      final rows = db.select(
        '''
        SELECT hydrated_at, payload_json
        FROM feed_hydration_cache
        WHERE account_id = ?
        LIMIT 1
        ''',
        [trimmedAccount],
      );
      if (rows.isEmpty) return null;

      final hydratedAtMicros =
          (rows.first['hydrated_at'] as num?)?.toInt() ?? 0;
      if (maxAge != null) {
        final age = _now().toUtc().difference(
          DateTime.fromMicrosecondsSinceEpoch(hydratedAtMicros, isUtc: true),
        );
        if (age > maxAge) return null;
      }

      final rawPayload = rows.first['payload_json'] as String?;
      if (rawPayload == null || rawPayload.isEmpty) return null;
      final decoded = jsonDecode(rawPayload);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Stores or updates the signed-in hydration cache for [accountId].
  Future<void> saveHydrationCache(
    String accountId,
    Map<String, dynamic> payload,
  ) async {
    if (_disposed) return;
    final trimmedAccount = accountId.trim();
    if (trimmedAccount.isEmpty) return;

    try {
      await open();
      final db = _db;
      if (_disposed || db == null) return;

      final ts = _now().toUtc().microsecondsSinceEpoch;
      db.execute(
        '''
        INSERT INTO feed_hydration_cache (account_id, hydrated_at, payload_json)
        VALUES (?, ?, ?)
        ON CONFLICT(account_id) DO UPDATE SET
          hydrated_at = excluded.hydrated_at,
          payload_json = excluded.payload_json
        ''',
        [trimmedAccount, ts, jsonEncode(payload)],
      );
    } catch (_) {
      // Best-effort cache write.
    }
  }

  void _upsertImpressionLocked(
    Database db,
    String accountId,
    int postId,
    int ts,
  ) {
    db.execute(
      '''
      INSERT INTO feed_impressions (account_id, post_id, created_at)
      VALUES (?, ?, ?)
      ON CONFLICT(account_id, post_id) DO UPDATE SET
        created_at = excluded.created_at
      ''',
      [accountId, postId, ts],
    );
  }

  void _pruneImpressionsLocked(Database db, String accountId, DateTime nowUtc) {
    final cutoffMicros = nowUtc
        .toUtc()
        .subtract(impressionRetention)
        .microsecondsSinceEpoch;
    db.execute(
      'DELETE FROM feed_impressions WHERE account_id = ? AND created_at < ?',
      [accountId, cutoffMicros],
    );
    final countRows = db.select(
      'SELECT COUNT(*) AS c FROM feed_impressions WHERE account_id = ?',
      [accountId],
    );
    final count = (countRows.first['c'] as num?)?.toInt() ?? 0;
    if (count <= maxImpressionsPerAccount) return;

    db.execute(
      '''
      DELETE FROM feed_impressions
      WHERE account_id = ?
        AND post_id NOT IN (
          SELECT post_id FROM feed_impressions
          WHERE account_id = ?
          ORDER BY created_at DESC, rowid DESC
          LIMIT ?
        )
      ''',
      [accountId, accountId, maxImpressionsPerAccount],
    );
  }

  void _applyArmRewardFromPostLocked(
    Database db,
    String accountId,
    int postId,
    UserSignalType type,
    int ts,
  ) {
    final double alphaDelta;
    final double betaDelta;
    final double rewardDelta;
    switch (type) {
      case UserSignalType.favorite:
        alphaDelta = 1.0;
        betaDelta = 0.0;
        rewardDelta = 1.0;
      case UserSignalType.upvote:
        alphaDelta = 0.65;
        betaDelta = 0.0;
        rewardDelta = 0.65;
      case UserSignalType.download:
        alphaDelta = 0.6;
        betaDelta = 0.0;
        rewardDelta = 0.6;
      case UserSignalType.unfavorite:
        alphaDelta = 0.0;
        betaDelta = 0.45;
        rewardDelta = 0.0;
      case UserSignalType.feedDismiss:
      case UserSignalType.downvote:
        alphaDelta = 0.0;
        betaDelta = 1.0;
        rewardDelta = 0.0;
      default:
        return;
    }

    final rows = db.select(
      '''
      SELECT arms_csv
      FROM feed_post_arms
      WHERE account_id = ? AND post_id = ? AND created_at >= ?
      LIMIT 1
      ''',
      [accountId, postId, ts - impressionRetention.inMicroseconds],
    );
    if (rows.isEmpty) return;

    final rawCsv = rows.first['arms_csv'] as String? ?? '';
    for (final name in rawCsv.split(',')) {
      final trimmed = name.trim();
      if (trimmed.isEmpty) continue;
      FeedArmKind? kind;
      for (final candidate in FeedArmKind.values) {
        if (candidate.name == trimmed) {
          kind = candidate;
          break;
        }
      }
      if (kind == null) continue;
      _upsertArmStatsLocked(
        db,
        accountId,
        kind,
        alphaDelta: alphaDelta,
        betaDelta: betaDelta,
        rewardDelta: rewardDelta,
        ts: ts,
      );
    }
  }

  void _upsertArmStatsLocked(
    Database db,
    String accountId,
    FeedArmKind kind, {
    double alphaDelta = 0.0,
    double betaDelta = 0.0,
    int impressionDelta = 0,
    double rewardDelta = 0.0,
    required int ts,
  }) {
    final existing = db.select(
      '''
      SELECT alpha, beta, impressions, rewards
      FROM arm_stats
      WHERE account_id = ? AND arm_kind = ?
      LIMIT 1
      ''',
      [accountId, kind.name],
    );
    var alpha = existing.isEmpty
        ? 2.0
        : (existing.first['alpha'] as num?)?.toDouble() ?? 2.0;
    var beta = existing.isEmpty
        ? 4.0
        : (existing.first['beta'] as num?)?.toDouble() ?? 4.0;
    var impressions = existing.isEmpty
        ? 0
        : (existing.first['impressions'] as num?)?.toInt() ?? 0;
    var rewards = existing.isEmpty
        ? 0.0
        : (existing.first['rewards'] as num?)?.toDouble() ?? 0.0;

    alpha = (alpha + alphaDelta).clamp(1.0, 200.0);
    beta = (beta + betaDelta).clamp(1.0, 200.0);
    impressions = math.max(0, impressions + impressionDelta);
    rewards = math.max(0.0, rewards + rewardDelta);

    // Gentle decay when evidence grows large so bandit stays adaptive over time.
    if (alpha + beta > 120.0) {
      alpha = math.max(1.0, alpha * 0.9);
      beta = math.max(1.0, beta * 0.9);
    }

    db.execute(
      '''
      INSERT INTO arm_stats (account_id, arm_kind, alpha, beta, impressions, rewards, updated_at)
      VALUES (?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(account_id, arm_kind) DO UPDATE SET
        alpha = excluded.alpha,
        beta = excluded.beta,
        impressions = excluded.impressions,
        rewards = excluded.rewards,
        updated_at = excluded.updated_at
      ''',
      [accountId, kind.name, alpha, beta, impressions, rewards, ts],
    );
  }

  void _prunePostArmsLocked(Database db, String accountId) {
    final countRows = db.select(
      'SELECT COUNT(*) AS c FROM feed_post_arms WHERE account_id = ?',
      [accountId],
    );
    final count = (countRows.first['c'] as num?)?.toInt() ?? 0;
    if (count <= maxImpressionsPerAccount) return;

    db.execute(
      '''
      DELETE FROM feed_post_arms
      WHERE account_id = ?
        AND post_id NOT IN (
          SELECT post_id FROM feed_post_arms
          WHERE account_id = ?
          ORDER BY created_at DESC
          LIMIT ?
        )
      ''',
      [accountId, accountId, maxImpressionsPerAccount],
    );
  }

  void _pruneAccountLocked(Database db, String accountId) {
    final countRows = db.select(
      'SELECT COUNT(*) AS c FROM signal_events WHERE account_id = ?',
      [accountId],
    );
    final count = (countRows.first['c'] as num?)?.toInt() ?? 0;
    var remaining = count - maxSignalsPerAccount;
    if (remaining <= 0) return;

    void deleteIds(List<int> ids) {
      const chunkSize = 400;
      for (var start = 0; start < ids.length; start += chunkSize) {
        final end = (start + chunkSize).clamp(0, ids.length);
        final chunk = ids.sublist(start, end);
        final placeholders = List<String>.filled(chunk.length, '?').join(',');
        db.execute(
          'DELETE FROM signal_events WHERE id IN ($placeholders)',
          chunk,
        );
      }
    }

    // Evict oldest passive `viewer_open` events first using
    // idx_signal_events_account_type_time (O(log N + excess), zero full-table sort).
    final viewerOpenVictims = db.select(
      '''
      SELECT id FROM signal_events
      WHERE account_id = ? AND signal_type = 'viewer_open'
      ORDER BY created_at ASC, id ASC
      LIMIT ?
      ''',
      [accountId, remaining],
    );
    if (viewerOpenVictims.isNotEmpty) {
      final ids = [
        for (final row in viewerOpenVictims) (row['id'] as num).toInt(),
      ];
      deleteIds(ids);
      remaining -= ids.length;
    }

    if (remaining <= 0) return;

    // Only if explicit/remaining signals still exceed the cap, drop the oldest
    // via reverse scan of idx_signal_events_account_time.
    final fallbackVictims = db.select(
      '''
      SELECT id FROM signal_events
      WHERE account_id = ?
      ORDER BY created_at ASC, id ASC
      LIMIT ?
      ''',
      [accountId, remaining],
    );
    if (fallbackVictims.isNotEmpty) {
      deleteIds([
        for (final row in fallbackVictims) (row['id'] as num).toInt(),
      ]);
    }
  }

  static List<String> _normalizeTags(List<String> tags) {
    if (tags.isEmpty) return const [];
    final seen = <String>{};
    final out = <String>[];
    for (final raw in tags) {
      final normalized = raw.trim().toLowerCase().replaceAll(
        _whitespaceRe,
        '_',
      );
      if (normalized.isNotEmpty && seen.add(normalized)) {
        out.add(normalized);
      }
    }
    return out;
  }

  static List<String> _decodeTagsJson(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final item in decoded)
          if (item is String && item.trim().isNotEmpty)
            item.trim().toLowerCase(),
      ];
    } catch (_) {
      return const [];
    }
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }
}
