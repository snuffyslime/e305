import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import '../posts/post_detail.dart';
import '../posts/post_summary.dart';
import '../posts/search_filters.dart';

/// Local SQLite store recording per-account viewed post history ordered by most
/// recently viewed first, with client-side search/filter support.
class ViewHistoryDatabase {
  ViewHistoryDatabase({
    Future<Directory> Function()? baseDirectoryProvider,
    bool inMemory = false,
  }) : _baseDirectoryProvider =
           baseDirectoryProvider ?? getApplicationSupportDirectory,
       _isInMemory = inMemory;

  /// Creates an isolated in-memory SQLite instance for unit and widget tests.
  factory ViewHistoryDatabase.inMemory() => ViewHistoryDatabase(inMemory: true);

  static const String fileName = 'view_history.sqlite';
  static const int schemaVersion = 2;
  static const int maxEntriesPerAccount = 2000;
  static final RegExp _whitespaceRe = RegExp(r'\s+');

  final Future<Directory> Function() _baseDirectoryProvider;
  final bool _isInMemory;

  Database? _db;
  String? _dbPath;
  Future<void>? _openFuture;
  List<int> _lastPrunedPostIds = const [];

  bool get isOpen => _db != null;

  /// Returns and clears the post IDs evicted during the most recent
  /// [recordView] or [recordViewsBatch] call so callers can update in-memory
  /// caches in O(evicted) instead of re-querying every stored post ID.
  List<int> takeLastPrunedPostIds() {
    if (_lastPrunedPostIds.isEmpty) return const [];
    final out = _lastPrunedPostIds;
    _lastPrunedPostIds = const [];
    return out;
  }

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
  }

  Database get _requireDb {
    final db = _db;
    if (db == null) {
      throw StateError('ViewHistoryDatabase must be opened before use.');
    }
    return db;
  }

  void _initSchema(Database db) {
    db.execute('PRAGMA journal_mode = WAL;');
    db.execute('PRAGMA synchronous = NORMAL;');
    db.execute('PRAGMA temp_store = MEMORY;');
    db.execute('PRAGMA busy_timeout = 5000;');
    db.execute('''
      CREATE TABLE IF NOT EXISTS viewed_posts (
        account_id TEXT NOT NULL,
        post_id INTEGER NOT NULL,
        viewed_at INTEGER NOT NULL,
        summary_json TEXT NOT NULL,
        tags_json TEXT NOT NULL,
        rating TEXT NOT NULL DEFAULT 'q',
        file_ext TEXT NOT NULL DEFAULT '',
        score INTEGER NOT NULL DEFAULT 0,
        fav_count INTEGER NOT NULL DEFAULT 0,
        is_favorited INTEGER NOT NULL DEFAULT 0,
        width INTEGER NOT NULL DEFAULT 0,
        height INTEGER NOT NULL DEFAULT 0,
        duration REAL,
        is_pending INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (account_id, post_id)
      );
    ''');

    final existingCols = <String>{
      for (final row in db.select('PRAGMA table_info(viewed_posts);'))
        row['name'] as String,
    };
    const requiredColumns = <String, String>{
      'rating': "TEXT NOT NULL DEFAULT 'q'",
      'file_ext': "TEXT NOT NULL DEFAULT ''",
      'score': 'INTEGER NOT NULL DEFAULT 0',
      'fav_count': 'INTEGER NOT NULL DEFAULT 0',
      'is_favorited': 'INTEGER NOT NULL DEFAULT 0',
      'width': 'INTEGER NOT NULL DEFAULT 0',
      'height': 'INTEGER NOT NULL DEFAULT 0',
      'duration': 'REAL',
      'is_pending': 'INTEGER NOT NULL DEFAULT 0',
    };
    var addedAnyColumn = false;
    for (final entry in requiredColumns.entries) {
      if (!existingCols.contains(entry.key)) {
        db.execute(
          'ALTER TABLE viewed_posts ADD COLUMN ${entry.key} ${entry.value};',
        );
        addedAnyColumn = true;
      }
    }

    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_viewed_posts_account_time
      ON viewed_posts (account_id, viewed_at DESC);
    ''');
    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_viewed_posts_account_time_post
      ON viewed_posts (account_id, viewed_at DESC, post_id);
    ''');
    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_viewed_posts_account_time_post_desc
      ON viewed_posts (account_id, viewed_at DESC, post_id DESC);
    ''');
    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_viewed_posts_account_rating
      ON viewed_posts (account_id, rating, viewed_at DESC);
    ''');
    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_viewed_posts_account_ext
      ON viewed_posts (account_id, file_ext, viewed_at DESC);
    ''');
    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_viewed_posts_account_score
      ON viewed_posts (account_id, score DESC, viewed_at DESC);
    ''');
    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_viewed_posts_account_favs
      ON viewed_posts (account_id, fav_count DESC, viewed_at DESC);
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS viewed_post_tags (
        account_id TEXT NOT NULL,
        post_id INTEGER NOT NULL,
        tag TEXT NOT NULL,
        PRIMARY KEY (account_id, post_id, tag)
      ) WITHOUT ROWID;
    ''');
    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_viewed_post_tags_lookup
      ON viewed_post_tags (account_id, tag, post_id);
    ''');

    final versionRow = db.select('PRAGMA user_version;').first;
    final userVersion = (versionRow['user_version'] as int?) ?? 0;
    if (addedAnyColumn || userVersion < schemaVersion) {
      _backfillV2Data(db);
      db.execute('PRAGMA user_version = $schemaVersion;');
    }
  }

  void _backfillV2Data(Database db) {
    final rows = db.select(
      'SELECT account_id, post_id, summary_json, tags_json FROM viewed_posts',
    );
    if (rows.isEmpty) return;

    final updateStmt = db.prepare('''
      UPDATE viewed_posts
      SET rating = ?,
          file_ext = ?,
          score = ?,
          fav_count = ?,
          is_favorited = ?,
          width = ?,
          height = ?,
          duration = ?,
          is_pending = ?
      WHERE account_id = ? AND post_id = ?
    ''');
    final tagStmt = db.prepare('''
      INSERT OR IGNORE INTO viewed_post_tags (account_id, post_id, tag)
      VALUES (?, ?, ?)
    ''');

    db.execute('BEGIN TRANSACTION');
    try {
      for (final row in rows) {
        final accountId = row['account_id'] as String;
        final postId = row['post_id'] as int;
        final summaryJsonStr = row['summary_json'] as String;
        final tagsJsonStr = row['tags_json'] as String;

        String rating = 'q';
        String fileExt = '';
        int score = 0;
        int favCount = 0;
        int isFavorited = 0;
        int width = 0;
        int height = 0;
        double? duration;
        int isPending = 0;

        try {
          final decoded = jsonDecode(summaryJsonStr);
          if (decoded is Map) {
            final summary = PostSummary.fromJson(
              Map<String, dynamic>.from(decoded),
            );
            rating = summary.rating.toLowerCase();
            fileExt = summary.fileExt.toLowerCase();
            score = summary.score;
            favCount = summary.favCount;
            isFavorited = summary.isFavorited ? 1 : 0;
            width = summary.width;
            height = summary.height;
            duration = summary.duration;
            isPending =
                (summary.isPending ||
                    (summary.preloadedDetail?.isPending ?? false))
                ? 1
                : 0;
          }
        } catch (_) {
          // Preserve column defaults for malformed legacy payloads.
        }

        updateStmt.execute([
          rating,
          fileExt,
          score,
          favCount,
          isFavorited,
          width,
          height,
          duration,
          isPending,
          accountId,
          postId,
        ]);

        try {
          final decodedTags = jsonDecode(tagsJsonStr);
          if (decodedTags is List) {
            for (final rawTag in decodedTags) {
              if (rawTag is! String) continue;
              final normalized = rawTag.trim().toLowerCase();
              if (normalized.isNotEmpty) {
                tagStmt.execute([accountId, postId, normalized]);
              }
            }
          }
        } catch (_) {
          // Ignore malformed tags_json during backfill.
        }
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    } finally {
      updateStmt.dispose();
      tagStmt.dispose();
    }
  }

  /// Records (or moves to the top) a viewed post for [accountId], keeping at
  /// most [maxEntriesPerAccount] most recent entries.
  void recordView(
    String accountId,
    PostSummary summary, {
    PostDetail? detail,
    DateTime? viewedAt,
    Iterable<String>? extraTags,
  }) {
    final db = _requireDb;
    final ts = (viewedAt ?? DateTime.now().toUtc()).microsecondsSinceEpoch;
    final resolvedDetail = detail ?? summary.preloadedDetail;
    final tags = _extractTags(resolvedDetail, extraTags: extraTags);
    final summaryMap = _buildSummaryMapForWrite(
      db,
      accountId,
      summary,
      resolvedDetail: resolvedDetail,
    );
    final summaryJson = jsonEncode(summaryMap);
    final tagsJson = jsonEncode(tags);
    final isPending =
        summary.isPending || (resolvedDetail?.isPending ?? false);

    db.execute('BEGIN TRANSACTION');
    try {
      db.execute(
        '''
        INSERT INTO viewed_posts (
          account_id, post_id, viewed_at, summary_json, tags_json,
          rating, file_ext, score, fav_count, is_favorited,
          width, height, duration, is_pending
        )
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(account_id, post_id) DO UPDATE SET
          viewed_at = excluded.viewed_at,
          summary_json = excluded.summary_json,
          tags_json = CASE
            WHEN excluded.tags_json != '[]' THEN excluded.tags_json
            ELSE viewed_posts.tags_json
          END,
          rating = excluded.rating,
          file_ext = excluded.file_ext,
          score = excluded.score,
          fav_count = excluded.fav_count,
          is_favorited = excluded.is_favorited,
          width = excluded.width,
          height = excluded.height,
          duration = excluded.duration,
          is_pending = excluded.is_pending
        ''',
        [
          accountId,
          summary.id,
          ts,
          summaryJson,
          tagsJson,
          summary.rating.toLowerCase(),
          summary.fileExt.toLowerCase(),
          summary.score,
          summary.favCount,
          summary.isFavorited ? 1 : 0,
          summary.width,
          summary.height,
          summary.duration,
          isPending ? 1 : 0,
        ],
      );
      if (tags.isNotEmpty) {
        _replacePostTags(db, accountId, summary.id, tags);
      }
      _pruneIfNeeded(db, accountId);
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  /// Records multiple viewed posts in a single SQLite transaction, keeping at
  /// most [maxEntriesPerAccount] most recent entries for [accountId].
  void recordViewsBatch(
    String accountId,
    List<PostSummary> posts, {
    DateTime? viewedAt,
    Map<int, PostDetail>? detailsById,
  }) {
    if (posts.isEmpty) return;
    final db = _requireDb;
    final baseTs = (viewedAt ?? DateTime.now().toUtc()).microsecondsSinceEpoch;

    final idsNeedingMerge = <int>[];
    for (final summary in posts) {
      final resolvedDetail =
          detailsById?[summary.id] ?? summary.preloadedDetail;
      if (resolvedDetail == null) {
        idsNeedingMerge.add(summary.id);
      }
    }
    final existingJsonById = _loadExistingSummaryJsonMap(
      db,
      accountId,
      idsNeedingMerge,
    );

    final stmt = db.prepare('''
      INSERT INTO viewed_posts (
        account_id, post_id, viewed_at, summary_json, tags_json,
        rating, file_ext, score, fav_count, is_favorited,
        width, height, duration, is_pending
      )
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(account_id, post_id) DO UPDATE SET
        viewed_at = excluded.viewed_at,
        summary_json = excluded.summary_json,
        tags_json = CASE
          WHEN excluded.tags_json != '[]' THEN excluded.tags_json
          ELSE viewed_posts.tags_json
        END,
        rating = excluded.rating,
        file_ext = excluded.file_ext,
        score = excluded.score,
        fav_count = excluded.fav_count,
        is_favorited = excluded.is_favorited,
        width = excluded.width,
        height = excluded.height,
        duration = excluded.duration,
        is_pending = excluded.is_pending
    ''');
    final deleteTagsStmt = db.prepare(
      'DELETE FROM viewed_post_tags WHERE account_id = ? AND post_id = ?',
    );
    final insertTagStmt = db.prepare(
      'INSERT OR IGNORE INTO viewed_post_tags (account_id, post_id, tag) VALUES (?, ?, ?)',
    );

    db.execute('BEGIN TRANSACTION');
    try {
      for (var i = 0; i < posts.length; i++) {
        final summary = posts[i];
        final resolvedDetail =
            detailsById?[summary.id] ?? summary.preloadedDetail;
        final tags = _extractTags(resolvedDetail);
        final summaryMap = resolvedDetail != null
            ? _summaryToJson(summary, detail: resolvedDetail)
            : _mergeWithExistingRawJson(
                existingJsonById[summary.id],
                summary,
              );
        final isPending =
            summary.isPending || (resolvedDetail?.isPending ?? false);

        stmt.execute([
          accountId,
          summary.id,
          baseTs + i,
          jsonEncode(summaryMap),
          jsonEncode(tags),
          summary.rating.toLowerCase(),
          summary.fileExt.toLowerCase(),
          summary.score,
          summary.favCount,
          summary.isFavorited ? 1 : 0,
          summary.width,
          summary.height,
          summary.duration,
          isPending ? 1 : 0,
        ]);

        if (tags.isNotEmpty) {
          deleteTagsStmt.execute([accountId, summary.id]);
          for (final tag in tags) {
            insertTagStmt.execute([accountId, summary.id, tag]);
          }
        }
      }
      _pruneIfNeeded(db, accountId);
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    } finally {
      stmt.dispose();
      deleteTagsStmt.dispose();
      insertTagStmt.dispose();
    }
  }

  /// Returns all stored post IDs for [accountId] without decoding any JSON.
  Set<int> getViewedPostIds(String accountId) {
    final rows = _requireDb.select(
      'SELECT post_id FROM viewed_posts WHERE account_id = ?',
      [accountId],
    );
    return {for (final row in rows) row['post_id'] as int};
  }

  void _pruneIfNeeded(Database db, String accountId) {
    final cntRows = db.select(
      'SELECT COUNT(*) AS cnt FROM viewed_posts WHERE account_id = ?',
      [accountId],
    );
    final total = (cntRows.first['cnt'] as int?) ?? 0;
    final excess = total - maxEntriesPerAccount;
    if (excess <= 0) {
      _lastPrunedPostIds = const [];
      return;
    }

    // Read only the oldest `excess` entries via reverse scan of
    // idx_viewed_posts_account_time_post_desc (O(log N + excess), zero OFFSET scan).
    final victimRows = db.select(
      '''
      SELECT post_id
      FROM viewed_posts
      WHERE account_id = ?
      ORDER BY viewed_at ASC, post_id ASC
      LIMIT ?
      ''',
      [accountId, excess],
    );
    if (victimRows.isEmpty) {
      _lastPrunedPostIds = const [];
      return;
    }
    final victimIds = [
      for (final row in victimRows) row['post_id'] as int,
    ];
    const chunkSize = 400;
    for (var start = 0; start < victimIds.length; start += chunkSize) {
      final end = (start + chunkSize).clamp(0, victimIds.length);
      final chunk = victimIds.sublist(start, end);
      final placeholders = List<String>.filled(chunk.length, '?').join(',');
      db.execute(
        'DELETE FROM viewed_post_tags WHERE account_id = ? AND post_id IN ($placeholders)',
        [accountId, ...chunk],
      );
      db.execute(
        'DELETE FROM viewed_posts WHERE account_id = ? AND post_id IN ($placeholders)',
        [accountId, ...chunk],
      );
    }
    _lastPrunedPostIds = victimIds;
  }

  /// Updates an existing history entry's stored summary & optional tags
  /// without changing its `viewed_at` ordering.
  void updatePostSummary(
    String accountId,
    PostSummary updated, {
    PostDetail? detail,
    Iterable<String>? extraTags,
  }) {
    final db = _requireDb;
    final resolvedDetail = detail ?? updated.preloadedDetail;
    final tags = _extractTags(resolvedDetail, extraTags: extraTags);
    final summaryMap = _buildSummaryMapForWrite(
      db,
      accountId,
      updated,
      resolvedDetail: resolvedDetail,
    );
    final summaryJson = jsonEncode(summaryMap);
    final isPending =
        updated.isPending || (resolvedDetail?.isPending ?? false);

    db.execute('BEGIN TRANSACTION');
    try {
      if (tags.isNotEmpty) {
        db.execute(
          '''
          UPDATE viewed_posts
          SET summary_json = ?,
              tags_json = ?,
              rating = ?,
              file_ext = ?,
              score = ?,
              fav_count = ?,
              is_favorited = ?,
              width = ?,
              height = ?,
              duration = ?,
              is_pending = ?
          WHERE account_id = ? AND post_id = ?
          ''',
          [
            summaryJson,
            jsonEncode(tags),
            updated.rating.toLowerCase(),
            updated.fileExt.toLowerCase(),
            updated.score,
            updated.favCount,
            updated.isFavorited ? 1 : 0,
            updated.width,
            updated.height,
            updated.duration,
            isPending ? 1 : 0,
            accountId,
            updated.id,
          ],
        );
        if (db.updatedRows > 0) {
          _replacePostTags(db, accountId, updated.id, tags);
        }
      } else {
        db.execute(
          '''
          UPDATE viewed_posts
          SET summary_json = ?,
              rating = ?,
              file_ext = ?,
              score = ?,
              fav_count = ?,
              is_favorited = ?,
              width = ?,
              height = ?,
              duration = ?,
              is_pending = ?
          WHERE account_id = ? AND post_id = ?
          ''',
          [
            summaryJson,
            updated.rating.toLowerCase(),
            updated.fileExt.toLowerCase(),
            updated.score,
            updated.favCount,
            updated.isFavorited ? 1 : 0,
            updated.width,
            updated.height,
            updated.duration,
            isPending ? 1 : 0,
            accountId,
            updated.id,
          ],
        );
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  /// Removes specific [postIds] from [accountId]'s history.
  void removePosts(String accountId, Iterable<int> postIds) {
    final ids = postIds.toSet().toList(growable: false);
    if (ids.isEmpty) return;
    final db = _requireDb;
    final stmtPosts = db.prepare(
      'DELETE FROM viewed_posts WHERE account_id = ? AND post_id = ?',
    );
    final stmtTags = db.prepare(
      'DELETE FROM viewed_post_tags WHERE account_id = ? AND post_id = ?',
    );
    db.execute('BEGIN TRANSACTION');
    try {
      for (final id in ids) {
        stmtTags.execute([accountId, id]);
        stmtPosts.execute([accountId, id]);
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    } finally {
      stmtPosts.dispose();
      stmtTags.dispose();
    }
  }

  /// Clears all viewed post history for [accountId].
  void clearHistory(String accountId) {
    final db = _requireDb;
    db.execute('BEGIN TRANSACTION');
    try {
      db.execute(
        'DELETE FROM viewed_post_tags WHERE account_id = ?',
        [accountId],
      );
      db.execute(
        'DELETE FROM viewed_posts WHERE account_id = ?',
        [accountId],
      );
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  /// Exports every history row across all accounts for backup serialization.
  List<Map<String, dynamic>> exportAllRows() {
    final rows = _requireDb.select(
      '''
      SELECT account_id, post_id, viewed_at, summary_json, tags_json
      FROM viewed_posts
      ORDER BY viewed_at DESC
      ''',
    );
    return [
      for (final row in rows)
        {
          'account_id': row['account_id'] as String,
          'post_id': row['post_id'] as int,
          'viewed_at': row['viewed_at'] as int,
          'summary_json': row['summary_json'] as String,
          'tags_json': row['tags_json'] as String,
        },
    ];
  }

  /// Exports viewed history rows for [accountId] ordered most recent first.
  List<Map<String, dynamic>> exportAccountRows(String accountId) {
    final rows = _requireDb.select(
      '''
      SELECT account_id, post_id, viewed_at, summary_json, tags_json
      FROM viewed_posts
      WHERE account_id = ?
      ORDER BY viewed_at DESC
      ''',
      [accountId],
    );
    return [
      for (final row in rows)
        {
          'account_id': row['account_id'] as String,
          'post_id': row['post_id'] as int,
          'viewed_at': row['viewed_at'] as int,
          'summary_json': row['summary_json'] as String,
          'tags_json': row['tags_json'] as String,
        },
    ];
  }

  /// Returns account-scoped rows for Feed in stable descending post ID order.
  List<Map<String, dynamic>> loadFeedHistorySignals(
    String accountId, {
    int limit = 1000,
  }) {
    if (accountId.trim().isEmpty || limit <= 0) return const [];
    final rows = _requireDb.select(
      '''
      SELECT post_id, viewed_at, is_favorited, summary_json, tags_json
      FROM viewed_posts
      WHERE account_id = ?
      ORDER BY post_id DESC
      LIMIT ?
      ''',
      [accountId, limit],
    );
    return [
      for (final row in rows)
        {
          'post_id': row['post_id'] as int,
          'viewed_at': row['viewed_at'] as int,
          'is_favorited': (row['is_favorited'] as num?)?.toInt() ?? 0,
          'summary_json': row['summary_json'] as String,
          'tags_json': row['tags_json'] as String,
        },
    ];
  }

  /// Imports history rows from a backup payload, optionally replacing all
  /// existing rows first. Returns the number of imported rows.
  int importRows(
    List<Map<String, dynamic>> rows, {
    bool replace = true,
  }) {
    final db = _requireDb;
    var imported = 0;
    final stmt = db.prepare('''
      INSERT OR REPLACE INTO viewed_posts (
        account_id, post_id, viewed_at, summary_json, tags_json,
        rating, file_ext, score, fav_count, is_favorited,
        width, height, duration, is_pending
      )
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ''');
    final deleteTagsStmt = db.prepare(
      'DELETE FROM viewed_post_tags WHERE account_id = ? AND post_id = ?',
    );
    final insertTagStmt = db.prepare(
      'INSERT OR IGNORE INTO viewed_post_tags (account_id, post_id, tag) VALUES (?, ?, ?)',
    );
    db.execute('BEGIN TRANSACTION');
    try {
      if (replace) {
        db.execute('DELETE FROM viewed_post_tags');
        db.execute('DELETE FROM viewed_posts');
      }
      for (final row in rows) {
        final accountId = row['account_id'] as String?;
        final postId = (row['post_id'] as num?)?.toInt();
        final viewedAt = (row['viewed_at'] as num?)?.toInt();
        final summaryJson = row['summary_json'] as String?;
        final tagsJson = (row['tags_json'] as String?) ?? '[]';
        if (accountId == null ||
            accountId.isEmpty ||
            postId == null ||
            viewedAt == null ||
            summaryJson == null) {
          continue;
        }

        String rating = 'q';
        String fileExt = '';
        int score = 0;
        int favCount = 0;
        int isFavorited = 0;
        int width = 0;
        int height = 0;
        double? duration;
        int isPending = 0;
        try {
          final decoded = jsonDecode(summaryJson);
          if (decoded is Map) {
            final summary = PostSummary.fromJson(
              Map<String, dynamic>.from(decoded),
            );
            rating = summary.rating.toLowerCase();
            fileExt = summary.fileExt.toLowerCase();
            score = summary.score;
            favCount = summary.favCount;
            isFavorited = summary.isFavorited ? 1 : 0;
            width = summary.width;
            height = summary.height;
            duration = summary.duration;
            isPending =
                (summary.isPending ||
                    (summary.preloadedDetail?.isPending ?? false))
                ? 1
                : 0;
          }
        } catch (_) {
          // Keep defaults if summary_json is malformed.
        }

        stmt.execute([
          accountId,
          postId,
          viewedAt,
          summaryJson,
          tagsJson,
          rating,
          fileExt,
          score,
          favCount,
          isFavorited,
          width,
          height,
          duration,
          isPending,
        ]);

        if (!replace) {
          deleteTagsStmt.execute([accountId, postId]);
        }
        try {
          final decodedTags = jsonDecode(tagsJson);
          if (decodedTags is List) {
            for (final rawTag in decodedTags) {
              if (rawTag is! String) continue;
              final normalized = rawTag.trim().toLowerCase();
              if (normalized.isNotEmpty) {
                insertTagStmt.execute([accountId, postId, normalized]);
              }
            }
          }
        } catch (_) {
          // Ignore malformed tags_json during import.
        }

        imported++;
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    } finally {
      stmt.dispose();
      deleteTagsStmt.dispose();
      insertTagStmt.dispose();
    }
    return imported;
  }

  /// Returns total number of stored viewed posts for [accountId].
  int count(String accountId) {
    final rows = _requireDb.select(
      'SELECT COUNT(*) AS cnt FROM viewed_posts WHERE account_id = ?',
      [accountId],
    );
    return (rows.first['cnt'] as int?) ?? 0;
  }

  /// Queries a page of viewed posts for [accountId] ordered most-recent-first
  /// by default, with optional local tag/ID search and [SearchFilters].
  List<PostSummary> queryPage({
    required String accountId,
    required int page,
    required int limit,
    String extraQuery = '',
    SearchFilters filters = const SearchFilters(),
  }) {
    return _executeQueryPage(
      _requireDb,
      accountId: accountId,
      page: page,
      limit: limit,
      extraQuery: extraQuery,
      filters: filters,
    );
  }

  /// Asynchronous variant of [queryPage] that offloads SQLite execution and JSON
  /// decoding onto a background isolate when backed by a local file database,
  /// falling back to synchronous [queryPage] for `:memory:` or Web environments.
  Future<List<PostSummary>> queryPageAsync({
    required String accountId,
    required int page,
    required int limit,
    String extraQuery = '',
    SearchFilters filters = const SearchFilters(),
  }) async {
    if (page < 1 || limit <= 0) return const [];
    final path = _dbPath;
    if (_isInMemory || path == null || kIsWeb) {
      return queryPage(
        accountId: accountId,
        page: page,
        limit: limit,
        extraQuery: extraQuery,
        filters: filters,
      );
    }
    try {
      return await Isolate.run(
        () => _queryPageFromFile(
          dbPath: path,
          accountId: accountId,
          page: page,
          limit: limit,
          extraQuery: extraQuery,
          filters: filters,
        ),
      );
    } on UnsupportedError {
      return queryPage(
        accountId: accountId,
        page: page,
        limit: limit,
        extraQuery: extraQuery,
        filters: filters,
      );
    } on SqliteException {
      return queryPage(
        accountId: accountId,
        page: page,
        limit: limit,
        extraQuery: extraQuery,
        filters: filters,
      );
    } on FileSystemException {
      return queryPage(
        accountId: accountId,
        page: page,
        limit: limit,
        extraQuery: extraQuery,
        filters: filters,
      );
    }
  }

  static List<PostSummary> _queryPageFromFile({
    required String dbPath,
    required String accountId,
    required int page,
    required int limit,
    required String extraQuery,
    required SearchFilters filters,
  }) {
    final db = sqlite3.open(dbPath, mode: OpenMode.readOnly);
    try {
      db.execute('PRAGMA busy_timeout = 5000;');
      return _executeQueryPage(
        db,
        accountId: accountId,
        page: page,
        limit: limit,
        extraQuery: extraQuery,
        filters: filters,
      );
    } finally {
      db.dispose();
    }
  }

  static List<PostSummary> _executeQueryPage(
    Database db, {
    required String accountId,
    required int page,
    required int limit,
    String extraQuery = '',
    SearchFilters filters = const SearchFilters(),
  }) {
    if (page < 1 || limit <= 0) return const [];
    final offset = (page - 1) * limit;

    final clauses = <String>['vp.account_id = ?'];
    final args = <Object?>[accountId];

    if (filters.ratings.isNotEmpty) {
      final ratings = [
        for (final r in filters.ratings) r.trim().toLowerCase(),
      ];
      final placeholders = List.filled(ratings.length, '?').join(', ');
      clauses.add('vp.rating IN ($placeholders)');
      args.addAll(ratings);
    }
    if (filters.fileTypes.isNotEmpty) {
      final fileTypes = [
        for (final ext in filters.fileTypes) ext.trim().toLowerCase(),
      ];
      final placeholders = List.filled(fileTypes.length, '?').join(', ');
      clauses.add('vp.file_ext IN ($placeholders)');
      args.addAll(fileTypes);
    }
    if (filters.minScore != null) {
      _appendNumericSqlPredicate('vp.score', filters.minScore!, clauses, args);
    }
    if (filters.minFavs != null) {
      _appendNumericSqlPredicate(
        'vp.fav_count',
        filters.minFavs!,
        clauses,
        args,
      );
    }

    final queryTokens = extraQuery
        .trim()
        .split(_whitespaceRe)
        .where((t) => t.isNotEmpty)
        .map((t) => t.toLowerCase())
        .toList();

    final orTokens = <String>[];
    for (final token in queryTokens) {
      if (token.startsWith('#')) {
        final expectedId = int.tryParse(token.substring(1));
        if (expectedId == null) return const [];
        clauses.add('vp.post_id = ?');
        args.add(expectedId);
      } else if (token.startsWith('id:')) {
        _appendNumericSqlPredicate(
          'vp.post_id',
          token.substring('id:'.length),
          clauses,
          args,
        );
      } else if (token.startsWith('rating:')) {
        clauses.add('vp.rating = ?');
        args.add(token.substring('rating:'.length));
      } else if (token.startsWith('-rating:')) {
        clauses.add('vp.rating != ?');
        args.add(token.substring('-rating:'.length));
      } else if (token.startsWith('type:')) {
        clauses.add('vp.file_ext = ?');
        args.add(token.substring('type:'.length));
      } else if (token.startsWith('score:')) {
        _appendNumericSqlPredicate(
          'vp.score',
          token.substring('score:'.length),
          clauses,
          args,
        );
      } else if (token.startsWith('favcount:')) {
        _appendNumericSqlPredicate(
          'vp.fav_count',
          token.substring('favcount:'.length),
          clauses,
          args,
        );
      } else if (token.startsWith('-')) {
        final excluded = token.substring(1);
        if (excluded.isNotEmpty) {
          clauses.add(
            'NOT EXISTS (SELECT 1 FROM viewed_post_tags t '
            'WHERE t.account_id = vp.account_id AND t.post_id = vp.post_id AND t.tag = ?)',
          );
          args.add(excluded);
        }
      } else if (token.startsWith('~')) {
        final optional = token.substring(1);
        if (optional.isNotEmpty) {
          orTokens.add(optional);
        }
      } else if (!token.contains(':')) {
        clauses.add(
          'EXISTS (SELECT 1 FROM viewed_post_tags t '
          'WHERE t.account_id = vp.account_id AND t.post_id = vp.post_id AND t.tag = ?)',
        );
        args.add(token);
      }
    }

    if (orTokens.isNotEmpty) {
      final uniqueOr = orTokens.toSet().toList(growable: false);
      final placeholders = List.filled(uniqueOr.length, '?').join(', ');
      clauses.add(
        'EXISTS (SELECT 1 FROM viewed_post_tags t '
        'WHERE t.account_id = vp.account_id AND t.post_id = vp.post_id AND t.tag IN ($placeholders))',
      );
      args.addAll(uniqueOr);
    }

    final orderBy = _sqlOrderBy(filters.order);
    args
      ..add(limit)
      ..add(offset);

    final rows = db.select(
      '''
      SELECT vp.summary_json
      FROM viewed_posts vp
      WHERE ${clauses.join(' AND ')}
      ORDER BY $orderBy
      LIMIT ? OFFSET ?
      ''',
      args,
    );

    return [
      for (final row in rows)
        PostSummary.fromJson(
          jsonDecode(row['summary_json'] as String) as Map<String, dynamic>,
        ),
    ];
  }

  static String _sqlOrderBy(String? order) => switch (order) {
    'id' || 'id_asc' => 'vp.post_id ASC',
    'score' => 'vp.score DESC, vp.viewed_at DESC, vp.post_id DESC',
    'score_asc' => 'vp.score ASC, vp.viewed_at DESC, vp.post_id DESC',
    'favcount' => 'vp.fav_count DESC, vp.viewed_at DESC, vp.post_id DESC',
    'favcount_asc' => 'vp.fav_count ASC, vp.viewed_at DESC, vp.post_id DESC',
    'duration' =>
      'COALESCE(vp.duration, 0) DESC, vp.viewed_at DESC, vp.post_id DESC',
    'duration_asc' =>
      'COALESCE(vp.duration, 0) ASC, vp.viewed_at DESC, vp.post_id DESC',
    'mpixels' =>
      '(vp.width * vp.height) DESC, vp.viewed_at DESC, vp.post_id DESC',
    'mpixels_asc' =>
      '(vp.width * vp.height) ASC, vp.viewed_at DESC, vp.post_id DESC',
    _ => 'vp.viewed_at DESC, vp.post_id DESC',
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

  static void _replacePostTags(
    Database db,
    String accountId,
    int postId,
    List<String> tags,
  ) {
    db.execute(
      'DELETE FROM viewed_post_tags WHERE account_id = ? AND post_id = ?',
      [accountId, postId],
    );
    final stmt = db.prepare(
      'INSERT OR IGNORE INTO viewed_post_tags (account_id, post_id, tag) VALUES (?, ?, ?)',
    );
    try {
      for (final tag in tags) {
        stmt.execute([accountId, postId, tag]);
      }
    } finally {
      stmt.dispose();
    }
  }

  static Map<int, String> _loadExistingSummaryJsonMap(
    Database db,
    String accountId,
    List<int> postIds,
  ) {
    if (postIds.isEmpty) return const {};
    final uniqueIds = postIds.toSet().toList(growable: false);
    final result = <int, String>{};
    const chunkSize = 500;
    for (var i = 0; i < uniqueIds.length; i += chunkSize) {
      final chunk = uniqueIds.sublist(
        i,
        (i + chunkSize).clamp(0, uniqueIds.length),
      );
      final placeholders = List.filled(chunk.length, '?').join(', ');
      final rows = db.select(
        '''
        SELECT post_id, summary_json
        FROM viewed_posts
        WHERE account_id = ? AND post_id IN ($placeholders)
        ''',
        [accountId, ...chunk],
      );
      for (final row in rows) {
        result[row['post_id'] as int] = row['summary_json'] as String;
      }
    }
    return result;
  }

  static Map<String, dynamic> _buildSummaryMapForWrite(
    Database db,
    String accountId,
    PostSummary summary, {
    PostDetail? resolvedDetail,
  }) {
    if (resolvedDetail != null) {
      return _summaryToJson(summary, detail: resolvedDetail);
    }
    final rows = db.select(
      'SELECT summary_json FROM viewed_posts WHERE account_id = ? AND post_id = ?',
      [accountId, summary.id],
    );
    if (rows.isEmpty) {
      return _summaryToJson(summary);
    }
    return _mergeWithExistingRawJson(
      rows.first['summary_json'] as String,
      summary,
    );
  }

  static Map<String, dynamic> _mergeWithExistingRawJson(
    String? existingRawJson,
    PostSummary summary,
  ) {
    if (existingRawJson == null || existingRawJson.isEmpty) {
      return _summaryToJson(summary);
    }
    try {
      final decoded = jsonDecode(existingRawJson);
      if (decoded is Map) {
        final existing = Map<String, dynamic>.from(decoded);
        final hasExtended =
            existing['tags'] is Map ||
            existing['files'] is Map ||
            existing['flags'] is Map ||
            existing['relationships'] is Map ||
            existing['sources'] is List ||
            existing['score'] is Map;
        if (hasExtended) {
          return _mergeSummaryIntoExtendedMap(existing, summary);
        }
      }
    } catch (_) {
      // Fall through to flat serialization if existing JSON is malformed.
    }
    return _summaryToJson(summary);
  }

  static Map<String, dynamic> _mergeSummaryIntoExtendedMap(
    Map<String, dynamic> existing,
    PostSummary summary,
  ) {
    final merged = Map<String, dynamic>.from(existing);
    merged['id'] = summary.id;
    merged['file_ext'] = summary.fileExt;
    merged['width'] = summary.width;
    merged['height'] = summary.height;
    merged['duration'] = summary.duration;
    merged['preview_url'] = summary.previewUrl;
    merged['preview_webp'] = summary.previewWebp;
    merged['sample_url'] = summary.sampleUrl;
    merged['file_url'] = summary.fileUrl;
    merged['fav_count'] = summary.favCount;
    merged['is_favorited'] = summary.isFavorited;
    merged['rating'] = summary.rating;
    merged['is_pending'] = summary.isPending;

    if (existing['score'] is Map) {
      final scoreMap = Map<String, dynamic>.from(existing['score'] as Map);
      scoreMap['total'] = summary.score;
      merged['score'] = scoreMap;
    } else {
      merged['score'] = summary.score;
    }

    if (existing['flags'] is Map) {
      final flagsMap = Map<String, dynamic>.from(existing['flags'] as Map);
      flagsMap['pending'] = summary.isPending;
      merged['flags'] = flagsMap;
    }

    if (existing['sample'] is Map) {
      final sampleMap = Map<String, dynamic>.from(existing['sample'] as Map);
      sampleMap['url'] = summary.sampleUrl;
      merged['sample'] = sampleMap;
    }

    return merged;
  }

  static List<String> _extractTags(
    PostDetail? detail, {
    Iterable<String>? extraTags,
  }) {
    final all = <String>{};
    if (detail != null) {
      for (final list in detail.tagsByCategory.values) {
        for (final tag in list) {
          final normalized = tag.trim().toLowerCase();
          if (normalized.isNotEmpty) all.add(normalized);
        }
      }
    }
    if (extraTags != null) {
      for (final tag in extraTags) {
        final normalized = tag.trim().toLowerCase();
        if (normalized.isNotEmpty) all.add(normalized);
      }
    }
    if (all.isEmpty) return const [];
    return all.toList(growable: false);
  }

  static Map<String, dynamic> _summaryToJson(
    PostSummary summary, {
    PostDetail? detail,
  }) {
    final resolvedDetail = detail ?? summary.preloadedDetail;
    if (resolvedDetail == null) {
      return {
        'id': summary.id,
        'file_ext': summary.fileExt,
        'width': summary.width,
        'height': summary.height,
        'duration': summary.duration,
        'preview_url': summary.previewUrl,
        'preview_webp': summary.previewWebp,
        'sample_url': summary.sampleUrl,
        'file_url': summary.fileUrl,
        'score': summary.score,
        'fav_count': summary.favCount,
        'is_favorited': summary.isFavorited,
        'rating': summary.rating,
        'is_pending': summary.isPending,
      };
    }

    final isPending = summary.isPending || resolvedDetail.isPending;
    return {
      'id': summary.id,
      'file_ext': summary.fileExt,
      'width': summary.width,
      'height': summary.height,
      'duration': summary.duration,
      'preview_url': summary.previewUrl,
      'preview_webp': summary.previewWebp,
      'sample_url': summary.sampleUrl,
      'file_url': summary.fileUrl,
      'score': {
        'up': resolvedDetail.scoreUp,
        'down': resolvedDetail.scoreDown,
        'total': summary.score,
      },
      'our_score': resolvedDetail.ourScore,
      'fav_count': summary.favCount,
      'is_favorited': summary.isFavorited,
      'rating': summary.rating,
      'is_pending': isPending,
      'flags': {
        'pending': isPending,
        'flagged': resolvedDetail.isFlagged,
        'deleted': resolvedDetail.isDeleted,
        'rating_locked': resolvedDetail.isRatingLocked,
        'note_locked': resolvedDetail.isNoteLocked,
        'status_locked': resolvedDetail.isStatusLocked,
        'comment_locked': resolvedDetail.isCommentLocked,
        'comment_disabled': resolvedDetail.isCommentDisabled,
      },
      'tags': {
        for (final entry in resolvedDetail.tagsByCategory.entries)
          entry.key.apiKey: entry.value,
      },
      if (resolvedDetail.createdAt != null)
        'created_at': resolvedDetail.createdAt!.toIso8601String(),
      if (resolvedDetail.updatedAt != null)
        'updated_at': resolvedDetail.updatedAt!.toIso8601String(),
      'file_size': resolvedDetail.fileSize,
      if (resolvedDetail.md5 != null) 'md5': resolvedDetail.md5,
      if (resolvedDetail.uploaderId != null)
        'uploader_id': resolvedDetail.uploaderId,
      if (resolvedDetail.uploaderName != null)
        'uploader_name': resolvedDetail.uploaderName,
      'relationships': {
        'parent_id': resolvedDetail.parentId,
        'children': resolvedDetail.childIds,
        'has_active_children': resolvedDetail.hasActiveChildren,
      },
      'pools': resolvedDetail.poolIds,
      'description': resolvedDetail.description,
      'sources': resolvedDetail.sources,
      'has_active_notes': resolvedDetail.hasActiveNotes,
      'locked_tags': resolvedDetail.lockedTags,
      if (resolvedDetail.bgColor != null) 'bg_color': resolvedDetail.bgColor,
      'hide_from_anonymous': resolvedDetail.hideFromAnonymous,
      'hide_from_search_engines': resolvedDetail.hideFromSearchEngines,
      'hide_favorites_list': resolvedDetail.hideFavoritesList,
      if (resolvedDetail.videoAlternates.isNotEmpty)
        'sample': {
          'url': summary.sampleUrl,
          'alternates': {
            'samples': {
              for (final alt in resolvedDetail.videoAlternates)
                alt.name: {
                  'url': alt.url,
                  if (alt.width != null) 'width': alt.width,
                  if (alt.height != null) 'height': alt.height,
                  if (alt.ext != null) 'ext': alt.ext,
                },
            },
          },
        },
    };
  }
}
