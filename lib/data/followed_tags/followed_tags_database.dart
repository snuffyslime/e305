import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import '../posts/post_summary.dart';
import '../posts/search_filters.dart';
import 'followed_tag.dart';

/// Persisted sync metadata for a single account's followed tags feed.
class FollowedSyncMeta {
  const FollowedSyncMeta({
    this.lastSeenPostId = 0,
    this.lastSyncedAt,
  });

  final int lastSeenPostId;
  final DateTime? lastSyncedAt;
}

class _AccountTagCache {
  const _AccountTagCache({
    required this.dataVersion,
    required this.tagsByPostId,
  });

  final int dataVersion;
  final Map<int, Set<String>> tagsByPostId;
}

class _ParsedLocalQuery {
  const _ParsedLocalQuery({
    required this.scalarWhereClause,
    required this.scalarArgs,
    required this.orderBySql,
    required this.requiredTags,
    required this.excludedTags,
    required this.orTags,
    required this.followedMatcher,
  });

  final String scalarWhereClause;
  final List<Object?> scalarArgs;
  final String orderBySql;
  final List<String> requiredTags;
  final List<String> excludedTags;
  final List<String> orTags;
  final CompiledFollowedTagMatcher? followedMatcher;

  bool get hasTagPredicates =>
      requiredTags.isNotEmpty ||
      excludedTags.isNotEmpty ||
      orTags.isNotEmpty ||
      (followedMatcher != null && !followedMatcher!.isEmpty);
}

/// Local SQLite store for local followed tags, cached synced posts, and
/// per-account sync watermarks (shared between foreground UI and Android
/// WorkManager background sync).
class FollowedTagsDatabase {
  FollowedTagsDatabase({
    Future<Directory> Function()? baseDirectoryProvider,
    bool inMemory = false,
  }) : _baseDirectoryProvider =
           baseDirectoryProvider ?? getApplicationSupportDirectory,
       _isInMemory = inMemory;

  /// Creates an isolated in-memory SQLite instance for unit and widget tests.
  factory FollowedTagsDatabase.inMemory() =>
      FollowedTagsDatabase(inMemory: true);

  static const String fileName = 'followed_tags.sqlite';
  static const int schemaVersion = 3;
  static const int maxCachedPostsPerAccount = 2000;
  static const int maxNewPostsPerAccount = 2000;
  static final RegExp _whitespaceRe = RegExp(r'\s+');

  final Future<Directory> Function() _baseDirectoryProvider;
  final bool _isInMemory;

  Database? _db;
  String? _dbPath;
  Future<void>? _openFuture;
  int _localWriteEpoch = 0;
  final Map<String, _AccountTagCache> _tagIndexCache = {};

  bool get isOpen => _db != null;

  /// Opens (and creates schema for) the SQLite database if not already open.
  Future<void> open() {
    if (_db != null) return Future<void>.value();
    return _openFuture ??= _doOpen().whenComplete(() {
      _openFuture = null;
    });
  }

  Future<void> _doOpen() async {
    if (_db != null) return;
    final Database db;
    String? openedPath;
    if (_isInMemory) {
      db = sqlite3.openInMemory();
    } else {
      final dir = await _baseDirectoryProvider();
      await dir.create(recursive: true);
      openedPath = '${dir.path}${Platform.pathSeparator}$fileName';
      db = sqlite3.open(openedPath);
    }
    _initSchema(db);
    _db = db;
    _dbPath = openedPath;
  }

  /// Closes the SQLite database handle.
  void close() {
    _db?.dispose();
    _db = null;
    _dbPath = null;
    _openFuture = null;
    _tagIndexCache.clear();
  }

  Database get _requireDb {
    final db = _db;
    if (db == null) {
      throw StateError('FollowedTagsDatabase must be opened before use.');
    }
    return db;
  }

  void _initSchema(Database db) {
    db.execute('PRAGMA journal_mode = WAL;');
    db.execute('PRAGMA busy_timeout = 5000;');
    db.execute('''
      CREATE TABLE IF NOT EXISTS local_followed_tags (
        account_id TEXT NOT NULL,
        name TEXT NOT NULL,
        category INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL,
        backfilled INTEGER NOT NULL DEFAULT 1,
        PRIMARY KEY (account_id, name)
      );
    ''');
    // Migrate existing local_followed_tags tables seamlessly without data loss.
    final cols = db.select('PRAGMA table_info(local_followed_tags);');
    final hasBackfilled = cols.any((row) => row['name'] == 'backfilled');
    if (!hasBackfilled) {
      db.execute(
        'ALTER TABLE local_followed_tags ADD COLUMN backfilled INTEGER NOT NULL DEFAULT 1;',
      );
    }
    db.execute('''
      CREATE TABLE IF NOT EXISTS cached_followed_posts (
        account_id TEXT NOT NULL,
        post_id INTEGER NOT NULL,
        summary_json TEXT NOT NULL,
        artists_json TEXT NOT NULL,
        tags_json TEXT NOT NULL,
        rating TEXT NOT NULL DEFAULT 'q',
        file_ext TEXT NOT NULL DEFAULT '',
        score INTEGER NOT NULL DEFAULT 0,
        fav_count INTEGER NOT NULL DEFAULT 0,
        is_pending INTEGER NOT NULL DEFAULT 0,
        duration REAL,
        mpixels INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (account_id, post_id)
      );
    ''');

    final existingCachedCols = <String>{
      for (final row in db.select('PRAGMA table_info(cached_followed_posts);'))
        row['name'] as String,
    };
    const requiredCachedCols = <String, String>{
      'rating': "TEXT NOT NULL DEFAULT 'q'",
      'file_ext': "TEXT NOT NULL DEFAULT ''",
      'score': 'INTEGER NOT NULL DEFAULT 0',
      'fav_count': 'INTEGER NOT NULL DEFAULT 0',
      'is_pending': 'INTEGER NOT NULL DEFAULT 0',
      'duration': 'REAL',
      'mpixels': 'INTEGER NOT NULL DEFAULT 0',
    };
    var addedAnyColumn = false;
    for (final entry in requiredCachedCols.entries) {
      if (!existingCachedCols.contains(entry.key)) {
        db.execute(
          'ALTER TABLE cached_followed_posts ADD COLUMN ${entry.key} ${entry.value};',
        );
        addedAnyColumn = true;
      }
    }

    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_cached_posts_account_id
      ON cached_followed_posts (account_id, post_id DESC);
    ''');
    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_cached_posts_account_rating_ext
      ON cached_followed_posts (account_id, rating, file_ext, post_id DESC);
    ''');
    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_cached_posts_account_score
      ON cached_followed_posts (account_id, score DESC, post_id DESC);
    ''');
    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_cached_posts_account_fav_count
      ON cached_followed_posts (account_id, fav_count DESC, post_id DESC);
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS followed_sync_meta (
        account_id TEXT PRIMARY KEY,
        last_seen_post_id INTEGER NOT NULL DEFAULT 0,
        last_synced_at INTEGER
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS cached_server_tags (
        account_id TEXT NOT NULL,
        kind TEXT NOT NULL,
        item_key TEXT NOT NULL,
        category INTEGER NOT NULL DEFAULT 0,
        subscription_id INTEGER,
        saved_search_id INTEGER,
        saved_search_query TEXT,
        PRIMARY KEY (account_id, kind, item_key)
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS followed_new_posts (
        account_id TEXT NOT NULL,
        post_id INTEGER NOT NULL,
        discovered_at INTEGER NOT NULL,
        PRIMARY KEY (account_id, post_id)
      );
    ''');
    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_followed_new_posts_account
      ON followed_new_posts (account_id, post_id DESC);
    ''');

    final versionRow = db.select('PRAGMA user_version;').first;
    final userVersion = (versionRow['user_version'] as int?) ?? 0;
    if (addedAnyColumn || userVersion < 2) {
      _backfillNormalizedColumns(db);
    }
    if (userVersion < schemaVersion) {
      db.execute('PRAGMA user_version = $schemaVersion;');
    }
  }

  void _backfillNormalizedColumns(Database db) {
    final rows = db.select(
      'SELECT account_id, post_id, summary_json FROM cached_followed_posts',
    );
    if (rows.isEmpty) return;

    final stmt = db.prepare('''
      UPDATE cached_followed_posts
      SET rating = ?,
          file_ext = ?,
          score = ?,
          fav_count = ?,
          is_pending = ?,
          duration = ?,
          mpixels = ?
      WHERE account_id = ? AND post_id = ?
    ''');
    db.execute('BEGIN TRANSACTION');
    try {
      for (final row in rows) {
        final accountId = row['account_id'] as String;
        final postId = row['post_id'] as int;
        final rawSummary = row['summary_json'] as String;
        final cols = _extractNormalizedColumnsFromJson(rawSummary);
        stmt.execute([
          cols.rating,
          cols.fileExt,
          cols.score,
          cols.favCount,
          cols.isPending,
          cols.duration,
          cols.mpixels,
          accountId,
          postId,
        ]);
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    } finally {
      stmt.dispose();
    }
  }

  /// Lists all locally followed tags for [accountId], sorted alphabetically.
  List<FollowedTag> getLocalTags(String accountId) {
    final rows = _requireDb.select(
      '''
      SELECT name, category, created_at
      FROM local_followed_tags
      WHERE account_id = ?
      ORDER BY name COLLATE NOCASE ASC
      ''',
      [accountId],
    );
    return [
      for (final row in rows)
        FollowedTag(
          name: row['name'] as String,
          category: row['category'] as int,
          createdAt: DateTime.fromMillisecondsSinceEpoch(
            row['created_at'] as int,
            isUtc: true,
          ),
        ),
    ];
  }

  /// Adds or updates a locally followed tag or combined tag rule for [accountId].
  void upsertLocalTag(
    String accountId,
    String tagName, {
    int category = 0,
    DateTime? createdAt,
    bool backfilled = false,
  }) {
    final normalized = normalizeFollowedTagRule(tagName);
    if (normalized.isEmpty) return;
    final ts = (createdAt ?? DateTime.now().toUtc()).millisecondsSinceEpoch;
    _requireDb.execute(
      '''
      INSERT INTO local_followed_tags (account_id, name, category, created_at, backfilled)
      VALUES (?, ?, ?, ?, ?)
      ON CONFLICT(account_id, name) DO UPDATE SET
        category = CASE WHEN excluded.category != 0 THEN excluded.category ELSE local_followed_tags.category END
      ''',
      [accountId, normalized, category, ts, backfilled ? 1 : 0],
    );
  }

  /// Batch-upserts multiple locally followed tags in a single SQLite transaction.
  void upsertLocalTagsBatch(
    String accountId,
    List<({String name, int category, DateTime? createdAt, bool backfilled})>
    tags,
  ) {
    if (tags.isEmpty) return;
    final db = _requireDb;
    final stmt = db.prepare('''
      INSERT INTO local_followed_tags (account_id, name, category, created_at, backfilled)
      VALUES (?, ?, ?, ?, ?)
      ON CONFLICT(account_id, name) DO UPDATE SET
        category = CASE WHEN excluded.category != 0 THEN excluded.category ELSE local_followed_tags.category END
    ''');
    db.execute('BEGIN TRANSACTION');
    try {
      for (final tag in tags) {
        final normalized = normalizeFollowedTagRule(tag.name);
        if (normalized.isEmpty) continue;
        final ts = (tag.createdAt ?? DateTime.now().toUtc())
            .millisecondsSinceEpoch;
        stmt.execute([
          accountId,
          normalized,
          tag.category,
          ts,
          tag.backfilled ? 1 : 0,
        ]);
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    } finally {
      stmt.dispose();
    }
  }

  /// Atomically removes [removeNames] and upserts [upsertTags] for [accountId]
  /// in a single SQLite transaction.
  void replaceLocalTags(
    String accountId, {
    required Iterable<String> removeNames,
    required List<
      ({String name, int category, DateTime? createdAt, bool backfilled})
    >
    upsertTags,
  }) {
    final db = _requireDb;
    final deleteStmt = db.prepare(
      'DELETE FROM local_followed_tags WHERE account_id = ? AND name = ?',
    );
    final upsertStmt = db.prepare('''
      INSERT INTO local_followed_tags (account_id, name, category, created_at, backfilled)
      VALUES (?, ?, ?, ?, ?)
      ON CONFLICT(account_id, name) DO UPDATE SET
        category = CASE WHEN excluded.category != 0 THEN excluded.category ELSE local_followed_tags.category END
    ''');
    db.execute('BEGIN TRANSACTION');
    try {
      for (final raw in removeNames) {
        final normalized = normalizeFollowedTagRule(raw);
        if (normalized.isNotEmpty) {
          deleteStmt.execute([accountId, normalized]);
        }
      }
      for (final tag in upsertTags) {
        final normalized = normalizeFollowedTagRule(tag.name);
        if (normalized.isEmpty) continue;
        final ts = (tag.createdAt ?? DateTime.now().toUtc())
            .millisecondsSinceEpoch;
        upsertStmt.execute([
          accountId,
          normalized,
          tag.category,
          ts,
          tag.backfilled ? 1 : 0,
        ]);
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    } finally {
      deleteStmt.dispose();
      upsertStmt.dispose();
    }
  }

  /// Returns locally followed tag names for [accountId] that have not yet run a
  /// one-time historical backfill (`backfilled = 0`).
  List<String> getUnbackfilledLocalTagNames(String accountId) {
    final rows = _requireDb.select(
      '''
      SELECT name
      FROM local_followed_tags
      WHERE account_id = ? AND backfilled = 0
      ORDER BY name COLLATE NOCASE ASC
      ''',
      [accountId],
    );
    return [for (final row in rows) row['name'] as String];
  }

  /// Marks [tagNames] as backfilled (`backfilled = 1`) for [accountId].
  void markLocalTagsBackfilled(String accountId, Iterable<String> tagNames) {
    final normalized = <String>[];
    for (final raw in tagNames) {
      final norm = normalizeFollowedTagRule(raw);
      if (norm.isNotEmpty) normalized.add(norm);
    }
    if (normalized.isEmpty) return;
    final db = _requireDb;
    final stmt = db.prepare(
      'UPDATE local_followed_tags SET backfilled = 1 WHERE account_id = ? AND name = ?',
    );
    db.execute('BEGIN TRANSACTION');
    try {
      for (final name in normalized) {
        stmt.execute([accountId, name]);
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    } finally {
      stmt.dispose();
    }
  }

  /// Removes a locally followed tag or combined tag rule for [accountId].
  void deleteLocalTag(String accountId, String tagName) {
    final normalized = normalizeFollowedTagRule(tagName);
    if (normalized.isEmpty) return;
    _requireDb.execute(
      'DELETE FROM local_followed_tags WHERE account_id = ? AND name = ?',
      [accountId, normalized],
    );
  }

  /// Reads sync watermark metadata for [accountId].
  FollowedSyncMeta getSyncMeta(String accountId) {
    final rows = _requireDb.select(
      '''
      SELECT last_seen_post_id, last_synced_at
      FROM followed_sync_meta
      WHERE account_id = ?
      ''',
      [accountId],
    );
    if (rows.isEmpty) return const FollowedSyncMeta();
    final row = rows.first;
    final rawSyncedAt = row['last_synced_at'] as int?;
    return FollowedSyncMeta(
      lastSeenPostId: (row['last_seen_post_id'] as int?) ?? 0,
      lastSyncedAt: rawSyncedAt == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(rawSyncedAt, isUtc: true),
    );
  }

  /// Updates the watermark & timestamp for [accountId].
  void saveSyncMeta(
    String accountId, {
    required int lastSeenPostId,
    DateTime? lastSyncedAt,
  }) {
    final syncedMillis = lastSyncedAt?.toUtc().millisecondsSinceEpoch;
    _requireDb.execute(
      '''
      INSERT INTO followed_sync_meta (account_id, last_seen_post_id, last_synced_at)
      VALUES (?, ?, ?)
      ON CONFLICT(account_id) DO UPDATE SET
        last_seen_post_id = MAX(followed_sync_meta.last_seen_post_id, excluded.last_seen_post_id),
        last_synced_at = COALESCE(excluded.last_synced_at, followed_sync_meta.last_synced_at)
      ''',
      [accountId, lastSeenPostId, syncedMillis],
    );
  }

  /// Commits completed sync progress and newly discovered posts together.
  void saveSyncResult(
    String accountId, {
    required int lastSeenPostId,
    required DateTime lastSyncedAt,
    required Iterable<int> newPostIds,
  }) {
    final ids = newPostIds.toSet();
    _writeTransaction(() {
      saveSyncMeta(
        accountId,
        lastSeenPostId: lastSeenPostId,
        lastSyncedAt: lastSyncedAt,
      );
      _writeNewPostIds(accountId, ids, lastSyncedAt);
    });
  }

  /// Inserts or replaces synced posts in [accountId]'s local cache and trims
  /// older entries beyond [maxCachedPostsPerAccount].
  void upsertCachedPosts(String accountId, List<SyncedPost> posts) {
    if (posts.isEmpty) return;
    final db = _requireDb;
    final stmt = db.prepare('''
      INSERT OR REPLACE INTO cached_followed_posts (
        account_id, post_id, summary_json, artists_json, tags_json,
        rating, file_ext, score, fav_count, is_pending, duration, mpixels
      )
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ''');
    int? prunedCutoffId;
    db.execute('BEGIN TRANSACTION');
    try {
      for (final post in posts) {
        final s = post.summary;
        final isPending = s.isPending || (s.preloadedDetail?.isPending ?? false);
        stmt.execute([
          accountId,
          s.id,
          jsonEncode(SyncedPost.summaryToJson(s)),
          jsonEncode(post.artists),
          jsonEncode(post.allTags),
          s.rating.toLowerCase(),
          s.fileExt.toLowerCase(),
          s.score,
          s.favCount,
          isPending ? 1 : 0,
          s.duration,
          s.width * s.height,
        ]);
      }
      final cntRows = db.select(
        'SELECT COUNT(*) AS cnt FROM cached_followed_posts WHERE account_id = ?',
        [accountId],
      );
      final total = (cntRows.first['cnt'] as int?) ?? 0;
      if (total > maxCachedPostsPerAccount) {
        final cutoffRows = db.select(
          '''
          SELECT post_id
          FROM cached_followed_posts
          WHERE account_id = ?
          ORDER BY post_id DESC
          LIMIT 1 OFFSET ?
          ''',
          [accountId, maxCachedPostsPerAccount - 1],
        );
        if (cutoffRows.isNotEmpty) {
          prunedCutoffId = cutoffRows.first['post_id'] as int;
          db.execute(
            'DELETE FROM cached_followed_posts WHERE account_id = ? AND post_id < ?',
            [accountId, prunedCutoffId],
          );
        }
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    } finally {
      stmt.dispose();
    }

    _localWriteEpoch++;
    final cached = _tagIndexCache[accountId];
    if (cached != null) {
      final currentDataVersion = _readDataVersion(db);
      if (cached.dataVersion != currentDataVersion) {
        _tagIndexCache.remove(accountId);
      } else {
        for (final post in posts) {
          cached.tagsByPostId[post.summary.id] = {
            for (final t in post.allTags)
              if (t.trim().isNotEmpty) t.trim().toLowerCase(),
          };
        }
        if (prunedCutoffId != null) {
          cached.tagsByPostId.removeWhere((id, _) => id < prunedCutoffId!);
        }
      }
    }
  }

  /// Updates a single cached post summary in place (e.g. after vote/favorite).
  void updateCachedPostSummary(String accountId, PostSummary updated) {
    final isPending =
        updated.isPending || (updated.preloadedDetail?.isPending ?? false);
    _requireDb.execute(
      '''
      UPDATE cached_followed_posts
      SET summary_json = ?,
          rating = ?,
          file_ext = ?,
          score = ?,
          fav_count = ?,
          is_pending = ?,
          duration = ?,
          mpixels = ?
      WHERE account_id = ? AND post_id = ?
      ''',
      [
        jsonEncode(SyncedPost.summaryToJson(updated)),
        updated.rating.toLowerCase(),
        updated.fileExt.toLowerCase(),
        updated.score,
        updated.favCount,
        isPending ? 1 : 0,
        updated.duration,
        updated.width * updated.height,
        accountId,
        updated.id,
      ],
    );
    _localWriteEpoch++;
  }

  /// Removes all cached posts for [accountId].
  void clearCachedPosts(String accountId) {
    _requireDb.execute(
      'DELETE FROM cached_followed_posts WHERE account_id = ?',
      [accountId],
    );
    _tagIndexCache.remove(accountId);
    _localWriteEpoch++;
  }

  /// Exports all local followed tags, cached posts, and sync metadata across
  /// every account for backup serialization.
  Map<String, dynamic> exportAllData() {
    final db = _requireDb;
    final tagRows = db.select(
      '''
      SELECT account_id, name, category, created_at
      FROM local_followed_tags
      ORDER BY account_id ASC, name ASC
      ''',
    );
    final cachedRows = db.select(
      '''
      SELECT account_id, post_id, summary_json, artists_json, tags_json
      FROM cached_followed_posts
      ORDER BY account_id ASC, post_id DESC
      ''',
    );
    final metaRows = db.select(
      '''
      SELECT account_id, last_seen_post_id, last_synced_at
      FROM followed_sync_meta
      ''',
    );
    return {
      'local_followed_tags': [
        for (final row in tagRows)
          {
            'account_id': row['account_id'] as String,
            'name': row['name'] as String,
            'category': row['category'] as int,
            'created_at': row['created_at'] as int,
          },
      ],
      'cached_followed_posts': [
        for (final row in cachedRows)
          {
            'account_id': row['account_id'] as String,
            'post_id': row['post_id'] as int,
            'summary_json': row['summary_json'] as String,
            'artists_json': row['artists_json'] as String,
            'tags_json': row['tags_json'] as String,
          },
      ],
      'followed_sync_meta': [
        for (final row in metaRows)
          {
            'account_id': row['account_id'] as String,
            'last_seen_post_id': row['last_seen_post_id'] as int,
            'last_synced_at': row['last_synced_at'] as int?,
          },
      ],
    };
  }

  /// Restores local followed tags, cached posts, and sync metadata from a
  /// backup payload. Returns the count of restored local followed tags.
  int importAllData(
    Map<String, dynamic> data, {
    bool replace = true,
  }) {
    final db = _requireDb;
    var restoredTags = 0;

    final tagStmt = db.prepare('''
      INSERT OR REPLACE INTO local_followed_tags
        (account_id, name, category, created_at)
      VALUES (?, ?, ?, ?)
    ''');
    final cacheStmt = db.prepare('''
      INSERT OR REPLACE INTO cached_followed_posts (
        account_id, post_id, summary_json, artists_json, tags_json,
        rating, file_ext, score, fav_count, is_pending, duration, mpixels
      )
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ''');
    final metaStmt = db.prepare('''
      INSERT OR REPLACE INTO followed_sync_meta
        (account_id, last_seen_post_id, last_synced_at)
      VALUES (?, ?, ?)
    ''');

    db.execute('BEGIN TRANSACTION');
    try {
      if (replace) {
        db.execute('DELETE FROM local_followed_tags');
        db.execute('DELETE FROM cached_followed_posts');
        db.execute('DELETE FROM followed_sync_meta');
        db.execute('DELETE FROM followed_new_posts');
      }

      final rawTags = data['local_followed_tags'];
      if (rawTags is List) {
        for (final item in rawTags) {
          if (item is! Map) continue;
          final accountId = item['account_id'] as String?;
          final name = item['name'] as String?;
          final category = (item['category'] as num?)?.toInt() ?? 0;
          final createdAt =
              (item['created_at'] as num?)?.toInt() ??
              DateTime.now().toUtc().millisecondsSinceEpoch;
          if (accountId == null ||
              accountId.isEmpty ||
              name == null ||
              name.isEmpty) {
            continue;
          }
          tagStmt.execute([accountId, name, category, createdAt]);
          restoredTags++;
        }
      }

      final rawCached = data['cached_followed_posts'];
      if (rawCached is List) {
        for (final item in rawCached) {
          if (item is! Map) continue;
          final accountId = item['account_id'] as String?;
          final postId = (item['post_id'] as num?)?.toInt();
          final summaryJson = item['summary_json'] as String?;
          final artistsJson = (item['artists_json'] as String?) ?? '[]';
          final tagsJson = (item['tags_json'] as String?) ?? '[]';
          if (accountId == null ||
              accountId.isEmpty ||
              postId == null ||
              summaryJson == null) {
            continue;
          }
          final cols = _extractNormalizedColumnsFromJson(summaryJson);
          cacheStmt.execute([
            accountId,
            postId,
            summaryJson,
            artistsJson,
            tagsJson,
            cols.rating,
            cols.fileExt,
            cols.score,
            cols.favCount,
            cols.isPending,
            cols.duration,
            cols.mpixels,
          ]);
        }
      }

      final rawMeta = data['followed_sync_meta'];
      if (rawMeta is List) {
        for (final item in rawMeta) {
          if (item is! Map) continue;
          final accountId = item['account_id'] as String?;
          final lastSeen = (item['last_seen_post_id'] as num?)?.toInt() ?? 0;
          final lastSynced = (item['last_synced_at'] as num?)?.toInt();
          if (accountId == null || accountId.isEmpty) continue;
          metaStmt.execute([accountId, lastSeen, lastSynced]);
        }
      }

      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    } finally {
      tagStmt.dispose();
      cacheStmt.dispose();
      metaStmt.dispose();
    }
    _tagIndexCache.clear();
    _localWriteEpoch++;
    return restoredTags;
  }

  /// Returns total cached posts currently stored for [accountId].
  int cachedPostCount(String accountId) {
    final rows = _requireDb.select(
      'SELECT COUNT(*) AS cnt FROM cached_followed_posts WHERE account_id = ?',
      [accountId],
    );
    return (rows.first['cnt'] as int?) ?? 0;
  }

  /// Returns all cached followed post summaries stored for [accountId], ordered
  /// newest first (`post_id DESC`).
  List<PostSummary> getAllCachedPosts(
    String accountId, {
    int limit = maxCachedPostsPerAccount,
  }) {
    if (limit <= 0) return const [];
    final rows = _requireDb.select(
      '''
      SELECT summary_json
      FROM cached_followed_posts
      WHERE account_id = ?
      ORDER BY post_id DESC
      LIMIT ?
      ''',
      [accountId, limit],
    );
    return [
      for (final row in rows)
        PostSummary.fromJson(
          jsonDecode(row['summary_json'] as String) as Map<String, dynamic>,
        ),
    ];
  }

  /// Returns all post IDs currently marked as newly discovered for [accountId].
  Set<int> getNewPostIds(String accountId) {
    final rows = _requireDb.select(
      'SELECT post_id FROM followed_new_posts WHERE account_id = ?',
      [accountId],
    );
    return {for (final row in rows) row['post_id'] as int};
  }

  /// Persists [postIds] as newly discovered posts for [accountId], pruning
  /// older entries beyond [maxNewPostsPerAccount].
  void markPostsNew(
    String accountId,
    Iterable<int> postIds, {
    DateTime? discoveredAt,
  }) {
    final ids = postIds.toSet();
    if (ids.isEmpty) return;
    _writeTransaction(() {
      _writeNewPostIds(accountId, ids, discoveredAt ?? DateTime.now().toUtc());
    });
  }

  void _writeTransaction(void Function() write) {
    final db = _requireDb;
    db.execute('BEGIN TRANSACTION');
    try {
      write();
      db.execute('COMMIT');
    } catch (_) {
      if (!db.autocommit) db.execute('ROLLBACK');
      rethrow;
    }
  }

  void _writeNewPostIds(String accountId, Set<int> ids, DateTime discoveredAt) {
    if (ids.isEmpty) return;
    final db = _requireDb;
    final ts = discoveredAt.millisecondsSinceEpoch;
    final stmt = db.prepare('''
      INSERT OR IGNORE INTO followed_new_posts (account_id, post_id, discovered_at)
      VALUES (?, ?, ?)
    ''');
    try {
      for (final postId in ids) {
        stmt.execute([accountId, postId, ts]);
      }
      final cntRows = db.select(
        'SELECT COUNT(*) AS cnt FROM followed_new_posts WHERE account_id = ?',
        [accountId],
      );
      final total = (cntRows.first['cnt'] as int?) ?? 0;
      if (total > maxNewPostsPerAccount) {
        final cutoffRows = db.select(
          '''
          SELECT post_id
          FROM followed_new_posts
          WHERE account_id = ?
          ORDER BY post_id DESC
          LIMIT 1 OFFSET ?
          ''',
          [accountId, maxNewPostsPerAccount - 1],
        );
        if (cutoffRows.isNotEmpty) {
          final cutoffId = cutoffRows.first['post_id'] as int;
          db.execute(
            'DELETE FROM followed_new_posts WHERE account_id = ? AND post_id < ?',
            [accountId, cutoffId],
          );
        }
      }
    } finally {
      stmt.dispose();
    }
  }

  /// Clears the `NEW` flag for [postIds] under [accountId].
  void clearNewPostIds(String accountId, Iterable<int> postIds) {
    final ids = postIds.toSet().toList(growable: false);
    if (ids.isEmpty) return;
    final db = _requireDb;
    db.execute('BEGIN TRANSACTION');
    try {
      const chunkSize = 500;
      for (var i = 0; i < ids.length; i += chunkSize) {
        final chunk = ids.sublist(i, (i + chunkSize).clamp(0, ids.length));
        final placeholders = List.filled(chunk.length, '?').join(', ');
        db.execute(
          'DELETE FROM followed_new_posts WHERE account_id = ? AND post_id IN ($placeholders)',
          [accountId, ...chunk],
        );
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  /// Clears all `NEW` flags for [accountId].
  void clearAllNewPostIds(String accountId) {
    _requireDb.execute(
      'DELETE FROM followed_new_posts WHERE account_id = ?',
      [accountId],
    );
  }

  /// Persists the last-known server-synced tags and managed saved searches for
  /// [accountId] so startup and offline sessions keep accurate counts and tags
  /// without polluting `local_followed_tags` backups.
  void replaceCachedServerState(
    String accountId, {
    required List<FollowedTag> officialTags,
    required List<({int id, String name, String query})> managedSavedSearches,
  }) {
    final db = _requireDb;
    final insertStmt = db.prepare('''
      INSERT OR REPLACE INTO cached_server_tags (
        account_id, kind, item_key, category,
        subscription_id, saved_search_id, saved_search_query
      )
      VALUES (?, ?, ?, ?, ?, ?, ?)
    ''');
    db.execute('BEGIN TRANSACTION');
    try {
      db.execute(
        'DELETE FROM cached_server_tags WHERE account_id = ?',
        [accountId],
      );
      for (final tag in officialTags) {
        insertStmt.execute([
          accountId,
          'official',
          tag.name,
          tag.category,
          tag.subscriptionId,
          null,
          null,
        ]);
      }
      for (final saved in managedSavedSearches) {
        final key = saved.name.isNotEmpty ? saved.name : '${saved.id}';
        insertStmt.execute([
          accountId,
          'saved_search',
          key,
          0,
          null,
          saved.id,
          saved.query,
        ]);
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    } finally {
      insertStmt.dispose();
    }
  }

  /// Loads cached server-synced tags and managed saved searches for [accountId].
  ({
    List<FollowedTag> officialTags,
    List<({int id, String name, String query})> managedSavedSearches,
  })
  loadCachedServerState(String accountId) {
    final rows = _requireDb.select(
      '''
      SELECT kind, item_key, category, subscription_id,
             saved_search_id, saved_search_query
      FROM cached_server_tags
      WHERE account_id = ?
      ORDER BY item_key ASC
      ''',
      [accountId],
    );
    final officialTags = <FollowedTag>[];
    final managedSavedSearches = <({int id, String name, String query})>[];
    for (final row in rows) {
      final kind = row['kind'] as String;
      final itemKey = row['item_key'] as String;
      if (kind == 'official') {
        officialTags.add(
          FollowedTag(
            name: itemKey,
            category: (row['category'] as num?)?.toInt() ?? 0,
            subscriptionId: (row['subscription_id'] as num?)?.toInt(),
          ),
        );
      } else if (kind == 'saved_search') {
        managedSavedSearches.add((
          id: (row['saved_search_id'] as num?)?.toInt() ?? 0,
          name: itemKey,
          query: (row['saved_search_query'] as String?) ?? '',
        ));
      }
    }
    return (
      officialTags: officialTags,
      managedSavedSearches: managedSavedSearches,
    );
  }

  /// Queries a local cached page for [accountId] with optional search query and
  /// [SearchFilters] applied client-side.
  List<PostSummary> queryCachedPostsPage({
    required String accountId,
    required int page,
    required int limit,
    String extraQuery = '',
    SearchFilters filters = const SearchFilters(),
    Set<String>? activeFollowedTags,
    bool excludePending = false,
  }) {
    if (page < 1 || limit <= 0) return const [];
    final db = _requireDb;
    final parsed = _parseLocalQuery(
      accountId: accountId,
      extraQuery: extraQuery,
      filters: filters,
      activeFollowedTags: activeFollowedTags,
      excludePending: excludePending,
    );
    final offset = (page - 1) * limit;

    if (!parsed.hasTagPredicates) {
      final rows = db.select(
        '''
        SELECT summary_json
        FROM cached_followed_posts
        WHERE ${parsed.scalarWhereClause}
        ORDER BY ${parsed.orderBySql}
        LIMIT ? OFFSET ?
        ''',
        [...parsed.scalarArgs, limit, offset],
      );
      return [
        for (final row in rows)
          PostSummary.fromJson(
            jsonDecode(row['summary_json'] as String) as Map<String, dynamic>,
          ),
      ];
    }

    final tagsByPostId = _getOrBuildAccountTagIndex(db, accountId);
    final idRows = db.select(
      '''
      SELECT post_id
      FROM cached_followed_posts
      WHERE ${parsed.scalarWhereClause}
      ORDER BY ${parsed.orderBySql}
      ''',
      parsed.scalarArgs,
    );

    final matchedIds = _selectMatchedPageIds(
      orderedRows: idRows,
      tagsByPostId: tagsByPostId,
      parsed: parsed,
      offset: offset,
      limit: limit,
    );
    if (matchedIds.isEmpty) return const [];
    return _fetchSummariesByIds(db, accountId, matchedIds);
  }

  /// Asynchronous variant of [queryCachedPostsPage] that offloads cold
  /// file-backed tag-index construction and JSON decoding onto a background
  /// isolate while falling back seamlessly for warm caches or `:memory:` DBs.
  Future<List<PostSummary>> queryCachedPostsPageAsync({
    required String accountId,
    required int page,
    required int limit,
    String extraQuery = '',
    SearchFilters filters = const SearchFilters(),
    Set<String>? activeFollowedTags,
    bool excludePending = false,
  }) async {
    if (page < 1 || limit <= 0) return const [];
    final db = _requireDb;
    final parsed = _parseLocalQuery(
      accountId: accountId,
      extraQuery: extraQuery,
      filters: filters,
      activeFollowedTags: activeFollowedTags,
      excludePending: excludePending,
    );

    final path = _dbPath;
    if (_isInMemory || path == null || kIsWeb) {
      return queryCachedPostsPage(
        accountId: accountId,
        page: page,
        limit: limit,
        extraQuery: extraQuery,
        filters: filters,
        activeFollowedTags: activeFollowedTags,
        excludePending: excludePending,
      );
    }

    if (!parsed.hasTagPredicates) {
      try {
        return await _runQueryNonTagPageIsolate(
          dbPath: path,
          accountId: accountId,
          page: page,
          limit: limit,
          extraQuery: extraQuery,
          filters: filters,
          excludePending: excludePending,
        );
      } on UnsupportedError {
        return queryCachedPostsPage(
          accountId: accountId,
          page: page,
          limit: limit,
          extraQuery: extraQuery,
          filters: filters,
          activeFollowedTags: activeFollowedTags,
          excludePending: excludePending,
        );
      } on SqliteException {
        return queryCachedPostsPage(
          accountId: accountId,
          page: page,
          limit: limit,
          extraQuery: extraQuery,
          filters: filters,
          activeFollowedTags: activeFollowedTags,
          excludePending: excludePending,
        );
      } on FileSystemException {
        return queryCachedPostsPage(
          accountId: accountId,
          page: page,
          limit: limit,
          extraQuery: extraQuery,
          filters: filters,
          activeFollowedTags: activeFollowedTags,
          excludePending: excludePending,
        );
      }
    }

    final mainDataVersion = _readDataVersion(db);
    final warmEntry = _tagIndexCache[accountId];
    if (warmEntry != null && warmEntry.dataVersion == mainDataVersion) {
      final idRows = db.select(
        '''
        SELECT post_id
        FROM cached_followed_posts
        WHERE ${parsed.scalarWhereClause}
        ORDER BY ${parsed.orderBySql}
        ''',
        parsed.scalarArgs,
      );
      final offset = (page - 1) * limit;
      final matchedIds = _selectMatchedPageIds(
        orderedRows: idRows,
        tagsByPostId: warmEntry.tagsByPostId,
        parsed: parsed,
        offset: offset,
        limit: limit,
      );
      if (matchedIds.isEmpty) return const [];
      try {
        return await _runFetchSummariesByIdsIsolate(path, accountId, matchedIds);
      } on UnsupportedError {
        return _fetchSummariesByIds(db, accountId, matchedIds);
      } on SqliteException {
        return _fetchSummariesByIds(db, accountId, matchedIds);
      } on FileSystemException {
        return _fetchSummariesByIds(db, accountId, matchedIds);
      }
    }

    final epochBefore = _localWriteEpoch;
    try {
      final result = await _runQueryColdTagPageIsolate(
        dbPath: path,
        accountId: accountId,
        page: page,
        limit: limit,
        extraQuery: extraQuery,
        filters: filters,
        activeFollowedTags: activeFollowedTags,
        excludePending: excludePending,
      );
      if (_db != null && _localWriteEpoch == epochBefore) {
        final currentMainVersion = _readDataVersion(_db!);
        if (currentMainVersion == mainDataVersion) {
          _storeTagIndexCache(
            accountId,
            _AccountTagCache(
              dataVersion: mainDataVersion,
              tagsByPostId: result.tagsByPostId,
            ),
          );
        }
      }
      return result.posts;
    } on UnsupportedError {
      return queryCachedPostsPage(
        accountId: accountId,
        page: page,
        limit: limit,
        extraQuery: extraQuery,
        filters: filters,
        activeFollowedTags: activeFollowedTags,
        excludePending: excludePending,
      );
    } on SqliteException {
      return queryCachedPostsPage(
        accountId: accountId,
        page: page,
        limit: limit,
        extraQuery: extraQuery,
        filters: filters,
        activeFollowedTags: activeFollowedTags,
        excludePending: excludePending,
      );
    } on FileSystemException {
      return queryCachedPostsPage(
        accountId: accountId,
        page: page,
        limit: limit,
        extraQuery: extraQuery,
        filters: filters,
        activeFollowedTags: activeFollowedTags,
        excludePending: excludePending,
      );
    }
  }

  static Future<List<PostSummary>> _runQueryNonTagPageIsolate({
    required String dbPath,
    required String accountId,
    required int page,
    required int limit,
    required String extraQuery,
    required SearchFilters filters,
    required bool excludePending,
  }) {
    return Isolate.run(
      () => _queryNonTagPageFromFile(
        dbPath: dbPath,
        accountId: accountId,
        page: page,
        limit: limit,
        extraQuery: extraQuery,
        filters: filters,
        excludePending: excludePending,
      ),
    );
  }

  static Future<List<PostSummary>> _runFetchSummariesByIdsIsolate(
    String dbPath,
    String accountId,
    List<int> orderedIds,
  ) {
    return Isolate.run(
      () => _fetchSummariesByIdsFromFile(dbPath, accountId, orderedIds),
    );
  }

  static Future<({List<PostSummary> posts, Map<int, Set<String>> tagsByPostId})>
  _runQueryColdTagPageIsolate({
    required String dbPath,
    required String accountId,
    required int page,
    required int limit,
    required String extraQuery,
    required SearchFilters filters,
    required Set<String>? activeFollowedTags,
    required bool excludePending,
  }) {
    return Isolate.run(
      () => _queryColdTagPageFromFile(
        dbPath: dbPath,
        accountId: accountId,
        page: page,
        limit: limit,
        extraQuery: extraQuery,
        filters: filters,
        activeFollowedTags: activeFollowedTags,
        excludePending: excludePending,
      ),
    );
  }

  static List<PostSummary> _queryNonTagPageFromFile({
    required String dbPath,
    required String accountId,
    required int page,
    required int limit,
    required String extraQuery,
    required SearchFilters filters,
    required bool excludePending,
  }) {
    final db = sqlite3.open(dbPath, mode: OpenMode.readOnly);
    try {
      db.execute('PRAGMA busy_timeout = 5000;');
      final parsed = _parseLocalQuery(
        accountId: accountId,
        extraQuery: extraQuery,
        filters: filters,
        activeFollowedTags: null,
        excludePending: excludePending,
      );
      final offset = (page - 1) * limit;
      final rows = db.select(
        '''
        SELECT summary_json
        FROM cached_followed_posts
        WHERE ${parsed.scalarWhereClause}
        ORDER BY ${parsed.orderBySql}
        LIMIT ? OFFSET ?
        ''',
        [...parsed.scalarArgs, limit, offset],
      );
      return [
        for (final row in rows)
          PostSummary.fromJson(
            jsonDecode(row['summary_json'] as String) as Map<String, dynamic>,
          ),
      ];
    } finally {
      db.dispose();
    }
  }

  static List<PostSummary> _fetchSummariesByIdsFromFile(
    String dbPath,
    String accountId,
    List<int> orderedIds,
  ) {
    final db = sqlite3.open(dbPath, mode: OpenMode.readOnly);
    try {
      db.execute('PRAGMA busy_timeout = 5000;');
      return _fetchSummariesByIds(db, accountId, orderedIds);
    } finally {
      db.dispose();
    }
  }

  static ({List<PostSummary> posts, Map<int, Set<String>> tagsByPostId})
  _queryColdTagPageFromFile({
    required String dbPath,
    required String accountId,
    required int page,
    required int limit,
    required String extraQuery,
    required SearchFilters filters,
    required Set<String>? activeFollowedTags,
    required bool excludePending,
  }) {
    final db = sqlite3.open(dbPath, mode: OpenMode.readOnly);
    try {
      db.execute('PRAGMA busy_timeout = 5000;');
      final parsed = _parseLocalQuery(
        accountId: accountId,
        extraQuery: extraQuery,
        filters: filters,
        activeFollowedTags: activeFollowedTags,
        excludePending: excludePending,
      );
      final tagsByPostId = _buildAccountTagIndex(db, accountId);
      final idRows = db.select(
        '''
        SELECT post_id
        FROM cached_followed_posts
        WHERE ${parsed.scalarWhereClause}
        ORDER BY ${parsed.orderBySql}
        ''',
        parsed.scalarArgs,
      );
      final offset = (page - 1) * limit;
      final matchedIds = _selectMatchedPageIds(
        orderedRows: idRows,
        tagsByPostId: tagsByPostId,
        parsed: parsed,
        offset: offset,
        limit: limit,
      );
      final posts = matchedIds.isEmpty
          ? const <PostSummary>[]
          : _fetchSummariesByIds(db, accountId, matchedIds);
      return (posts: posts, tagsByPostId: tagsByPostId);
    } finally {
      db.dispose();
    }
  }

  Map<int, Set<String>> _getOrBuildAccountTagIndex(
    Database db,
    String accountId,
  ) {
    final currentVersion = _readDataVersion(db);
    final cached = _tagIndexCache[accountId];
    if (cached != null && cached.dataVersion == currentVersion) {
      return cached.tagsByPostId;
    }
    final built = _buildAccountTagIndex(db, accountId);
    _storeTagIndexCache(
      accountId,
      _AccountTagCache(dataVersion: currentVersion, tagsByPostId: built),
    );
    return built;
  }

  void _storeTagIndexCache(String accountId, _AccountTagCache cache) {
    if (_tagIndexCache.length > 1 && !_tagIndexCache.containsKey(accountId)) {
      _tagIndexCache.clear();
    }
    _tagIndexCache[accountId] = cache;
  }

  static int _readDataVersion(Database db) {
    final row = db.select('PRAGMA data_version;').first;
    return (row['data_version'] as int?) ?? 0;
  }

  static Map<int, Set<String>> _buildAccountTagIndex(
    Database db,
    String accountId,
  ) {
    final rows = db.select(
      'SELECT post_id, tags_json FROM cached_followed_posts WHERE account_id = ?',
      [accountId],
    );
    final intern = <String, String>{};
    final result = <int, Set<String>>{};
    for (final row in rows) {
      final postId = row['post_id'] as int;
      final rawTags = row['tags_json'] as String;
      final tagSet = <String>{};
      try {
        final decoded = jsonDecode(rawTags);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is! String) continue;
            final norm = item.trim().toLowerCase();
            if (norm.isEmpty) continue;
            tagSet.add(intern.putIfAbsent(norm, () => norm));
          }
        }
      } catch (_) {
        // Leave empty set on malformed tags_json.
      }
      result[postId] = tagSet;
    }
    return result;
  }

  static List<int> _selectMatchedPageIds({
    required ResultSet orderedRows,
    required Map<int, Set<String>> tagsByPostId,
    required _ParsedLocalQuery parsed,
    required int offset,
    required int limit,
  }) {
    final matchedIds = <int>[];
    var skipped = 0;
    final followedMatcher = parsed.followedMatcher;
    final requiredTags = parsed.requiredTags;
    final excludedTags = parsed.excludedTags;
    final orTags = parsed.orTags;

    for (final row in orderedRows) {
      final postId = row['post_id'] as int;
      final tags = tagsByPostId[postId] ?? const <String>{};

      if (followedMatcher != null &&
          !followedMatcher.isEmpty &&
          !followedMatcher.matches(tags)) {
        continue;
      }

      var ok = true;
      for (final req in requiredTags) {
        if (!tags.contains(req)) {
          ok = false;
          break;
        }
      }
      if (!ok) continue;

      for (final ex in excludedTags) {
        if (tags.contains(ex)) {
          ok = false;
          break;
        }
      }
      if (!ok) continue;

      if (orTags.isNotEmpty) {
        var anyOr = false;
        for (final opt in orTags) {
          if (tags.contains(opt)) {
            anyOr = true;
            break;
          }
        }
        if (!anyOr) continue;
      }

      if (skipped < offset) {
        skipped++;
        continue;
      }
      matchedIds.add(postId);
      if (matchedIds.length >= limit) break;
    }

    return matchedIds;
  }

  static List<PostSummary> _fetchSummariesByIds(
    Database db,
    String accountId,
    List<int> orderedIds,
  ) {
    final byId = <int, PostSummary>{};
    const chunkSize = 500;
    for (var i = 0; i < orderedIds.length; i += chunkSize) {
      final chunk = orderedIds.sublist(
        i,
        (i + chunkSize).clamp(0, orderedIds.length),
      );
      final placeholders = List.filled(chunk.length, '?').join(', ');
      final rows = db.select(
        '''
        SELECT post_id, summary_json
        FROM cached_followed_posts
        WHERE account_id = ? AND post_id IN ($placeholders)
        ''',
        [accountId, ...chunk],
      );
      for (final row in rows) {
        final id = row['post_id'] as int;
        byId[id] = PostSummary.fromJson(
          jsonDecode(row['summary_json'] as String) as Map<String, dynamic>,
        );
      }
    }
    return [
      for (final id in orderedIds)
        if (byId.containsKey(id)) byId[id]!,
    ];
  }

  static _ParsedLocalQuery _parseLocalQuery({
    required String accountId,
    required String extraQuery,
    required SearchFilters filters,
    required Set<String>? activeFollowedTags,
    required bool excludePending,
  }) {
    final clauses = <String>['account_id = ?'];
    final args = <Object?>[accountId];

    if (excludePending) {
      clauses.add('is_pending = 0');
    }
    if (filters.ratings.isNotEmpty) {
      final ratings = [
        for (final r in filters.ratings) r.trim().toLowerCase(),
      ];
      final placeholders = List.filled(ratings.length, '?').join(', ');
      clauses.add('rating IN ($placeholders)');
      args.addAll(ratings);
    }
    if (filters.fileTypes.isNotEmpty) {
      final fileTypes = [
        for (final ext in filters.fileTypes) ext.trim().toLowerCase(),
      ];
      final placeholders = List.filled(fileTypes.length, '?').join(', ');
      clauses.add('file_ext IN ($placeholders)');
      args.addAll(fileTypes);
    }
    if (filters.minScore != null) {
      _appendNumericSqlPredicate('score', filters.minScore!, clauses, args);
    }
    if (filters.minFavs != null) {
      _appendNumericSqlPredicate('fav_count', filters.minFavs!, clauses, args);
    }

    final queryTokens = extraQuery
        .trim()
        .split(_whitespaceRe)
        .where((t) => t.isNotEmpty)
        .map((t) => t.toLowerCase())
        .toList();

    final requiredTags = <String>[];
    final excludedTags = <String>[];
    final orTags = <String>[];

    for (final token in queryTokens) {
      if (token.startsWith('rating:')) {
        clauses.add('rating = ?');
        args.add(token.substring('rating:'.length));
      } else if (token.startsWith('-rating:')) {
        clauses.add('rating != ?');
        args.add(token.substring('-rating:'.length));
      } else if (token.startsWith('type:')) {
        clauses.add('file_ext = ?');
        args.add(token.substring('type:'.length));
      } else if (token.startsWith('score:')) {
        _appendNumericSqlPredicate(
          'score',
          token.substring('score:'.length),
          clauses,
          args,
        );
      } else if (token.startsWith('favcount:')) {
        _appendNumericSqlPredicate(
          'fav_count',
          token.substring('favcount:'.length),
          clauses,
          args,
        );
      } else if (token.startsWith('-')) {
        final excluded = token.substring(1);
        if (excluded.isNotEmpty) excludedTags.add(excluded);
      } else if (token.startsWith('~')) {
        final optional = token.substring(1);
        if (optional.isNotEmpty) orTags.add(optional);
      } else if (!token.contains(':')) {
        requiredTags.add(token);
      }
    }

    final followedMatcher =
        (activeFollowedTags != null && activeFollowedTags.isNotEmpty)
        ? CompiledFollowedTagMatcher.fromRules(activeFollowedTags)
        : null;

    return _ParsedLocalQuery(
      scalarWhereClause: clauses.join(' AND '),
      scalarArgs: args,
      orderBySql: _sqlOrderBy(filters.order),
      requiredTags: requiredTags,
      excludedTags: excludedTags,
      orTags: orTags,
      followedMatcher: followedMatcher,
    );
  }

  static String _sqlOrderBy(String? order) => switch (order) {
    'id' || 'id_asc' => 'post_id ASC',
    'score' => 'score DESC, post_id DESC',
    'score_asc' => 'score ASC, post_id DESC',
    'favcount' => 'fav_count DESC, post_id DESC',
    'favcount_asc' => 'fav_count ASC, post_id DESC',
    'duration' => 'COALESCE(duration, 0) DESC, post_id DESC',
    'duration_asc' => 'COALESCE(duration, 0) ASC, post_id DESC',
    'mpixels' => 'mpixels DESC, post_id DESC',
    'mpixels_asc' => 'mpixels ASC, post_id DESC',
    _ => 'post_id DESC',
  };

  static void _appendNumericSqlPredicate(
    String column,
    String expr,
    List<String> clauses,
    List<Object?> args,
  ) {
    final trimmed = expr.trim();
    if (trimmed.isEmpty) return;
    if (trimmed.contains('..')) {
      final parts = trimmed.split('..');
      if (parts.length == 2) {
        final low = int.tryParse(parts[0].trim());
        final high = int.tryParse(parts[1].trim());
        if (low != null) {
          clauses.add('$column >= ?');
          args.add(low);
        }
        if (high != null) {
          clauses.add('$column <= ?');
          args.add(high);
        }
        return;
      }
    }
    if (trimmed.startsWith('>=')) {
      final n = int.tryParse(trimmed.substring(2).trim());
      if (n != null) {
        clauses.add('$column >= ?');
        args.add(n);
      }
      return;
    }
    if (trimmed.startsWith('<=')) {
      final n = int.tryParse(trimmed.substring(2).trim());
      if (n != null) {
        clauses.add('$column <= ?');
        args.add(n);
      }
      return;
    }
    if (trimmed.startsWith('>')) {
      final n = int.tryParse(trimmed.substring(1).trim());
      if (n != null) {
        clauses.add('$column > ?');
        args.add(n);
      }
      return;
    }
    if (trimmed.startsWith('<')) {
      final n = int.tryParse(trimmed.substring(1).trim());
      if (n != null) {
        clauses.add('$column < ?');
        args.add(n);
      }
      return;
    }
    final exact = int.tryParse(trimmed);
    if (exact != null) {
      clauses.add('$column = ?');
      args.add(exact);
    }
  }

  static ({
    String rating,
    String fileExt,
    int score,
    int favCount,
    int isPending,
    double? duration,
    int mpixels,
  })
  _extractNormalizedColumnsFromJson(String summaryJson) {
    try {
      final decoded = jsonDecode(summaryJson);
      if (decoded is Map) {
        final summary = PostSummary.fromJson(
          Map<String, dynamic>.from(decoded),
        );
        final isPending =
            (summary.isPending || (summary.preloadedDetail?.isPending ?? false))
            ? 1
            : 0;
        return (
          rating: summary.rating.toLowerCase(),
          fileExt: summary.fileExt.toLowerCase(),
          score: summary.score,
          favCount: summary.favCount,
          isPending: isPending,
          duration: summary.duration,
          mpixels: summary.width * summary.height,
        );
      }
    } catch (_) {
      // Fallback to safe defaults for malformed summary_json.
    }
    return (
      rating: 'q',
      fileExt: '',
      score: 0,
      favCount: 0,
      isPending: 0,
      duration: null,
      mpixels: 0,
    );
  }
}
