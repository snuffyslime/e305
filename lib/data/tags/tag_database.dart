import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:sqlite3/sqlite3.dart';

import '../posts/post_summary.dart';
import 'csv_stream_parser.dart';

/// Avoid Posting / Do Not Post classification for an e621 tag.
enum AvoidPostingStatus {
  /// Strict Do Not Post (`avoid_posting`) — artwork must not be uploaded.
  avoidPosting,

  /// Conditional Do Not Post (`conditional_dnp`) — upload is only allowed
  /// under specific artist conditions (e.g. safe-only or artist/commissioner).
  conditionalDnp,
}

/// Result of checking a typed upload tag against the cached Avoid Posting list.
class AvoidPostingMatch {
  const AvoidPostingMatch({
    required this.typedTag,
    required this.canonicalTag,
    required this.status,
    this.details,
  });

  /// Exact tag token as written by the user (lowercased).
  final String typedTag;

  /// Canonical tag name after resolving active aliases (`tag_aliases`).
  final String canonicalTag;

  final AvoidPostingStatus status;

  /// Optional live rule details fetched from `GET /avoid_postings.json`.
  final String? details;

  bool get isBlocked => status == AvoidPostingStatus.avoidPosting;
  bool get isConditional => status == AvoidPostingStatus.conditionalDnp;
  bool get wasAliased => typedTag != canonicalTag;

  AvoidPostingMatch copyWith({String? details}) {
    return AvoidPostingMatch(
      typedTag: typedTag,
      canonicalTag: canonicalTag,
      status: status,
      details: details ?? this.details,
    );
  }
}

/// Summary counts returned after building the local SQLite tag database.
class TagBuildSummary {
  const TagBuildSummary({
    required this.tagCount,
    required this.aliasCount,
    this.avoidPostingCount = 0,
  });

  final int tagCount;
  final int aliasCount;
  final int avoidPostingCount;
}

/// Fast local SQLite tag & alias database backed by `WITHOUT ROWID` clustered
/// B-trees for sub-millisecond prefix autocomplete and offline Avoid Posting
/// (DNP) upload checks.
class TagDatabase {
  static const int _statusAvoidPosting = 1;
  static const int _statusConditionalDnp = 2;

  static final RegExp _trimCandidateEdgesRe = RegExp(
    r'^[\s#"\x27`•\-*]+|[\s,".\x27`;]+$',
  );
  static final RegExp _whitespaceRe = RegExp(r'\s+');
  static final RegExp _multiUnderscoreRe = RegExp(r'_+');
  static final RegExp _trimUnderscoresRe = RegExp(r'^_+|_+$');

  Database? _db;
  String? _dbPath;
  bool _hasAvoidPostingsTable = false;

  bool get isOpen => _db != null;
  String? get dbPath => _dbPath;
  bool get hasAvoidPostingsTable => _hasAvoidPostingsTable;

  /// Opens an existing SQLite tag database file in read-only mode.
  void openReadOnly(String dbPath) {
    close();
    final file = File(dbPath);
    if (!file.existsSync()) return;
    _db = sqlite3.open(dbPath, mode: OpenMode.readOnly);
    _db!.execute('PRAGMA query_only = ON;');
    _db!.execute('PRAGMA temp_store = MEMORY;');
    _db!.execute('PRAGMA cache_size = -4096;');
    _dbPath = dbPath;
    final check = _db!.select(
      "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'avoid_postings' LIMIT 1",
    );
    _hasAvoidPostingsTable = check.isNotEmpty;
  }

  /// Closes the open SQLite handle if any.
  void close() {
    _db?.dispose();
    _db = null;
    _dbPath = null;
    _hasAvoidPostingsTable = false;
  }

  /// Searches tags and active aliases matching [prefix] (case-insensitive).
  ///
  /// Results prioritize exact canonical matches first, then highest
  /// `postCount DESC`, deduplicated by canonical tag name.
  List<TagSuggestion> searchPrefix(String prefix, {int limit = 15}) {
    final db = _db;
    if (db == null || limit <= 0) return const [];
    final clean = prefix.trim().toLowerCase();
    if (clean.isEmpty) return const [];

    final endPrefix = _incrementPrefix(clean);
    final fetchLimit = limit + 10;

    final byCanonical = <String, TagSuggestion>{};

    final directRows = endPrefix != null
        ? db.select(
            '''
            SELECT name, category, post_count
            FROM tags
            WHERE name >= ? AND name < ?
            ORDER BY (name = ?) DESC, post_count DESC
            LIMIT ?
            ''',
            [clean, endPrefix, clean, fetchLimit],
          )
        : db.select(
            '''
            SELECT name, category, post_count
            FROM tags
            WHERE name >= ?
            ORDER BY (name = ?) DESC, post_count DESC
            LIMIT ?
            ''',
            [clean, clean, fetchLimit],
          );
    for (final row in directRows) {
      final name = row['name'] as String;
      byCanonical[name] = TagSuggestion(
        id: 0,
        name: name,
        category: row['category'] as int,
        postCount: row['post_count'] as int,
      );
    }

    final aliasRows = endPrefix != null
        ? db.select(
            '''
            SELECT a.antecedent, t.name, t.category, t.post_count
            FROM tag_aliases a
            JOIN tags t ON t.name = a.consequent
            WHERE a.antecedent >= ? AND a.antecedent < ?
            ORDER BY t.post_count DESC
            LIMIT ?
            ''',
            [clean, endPrefix, fetchLimit],
          )
        : db.select(
            '''
            SELECT a.antecedent, t.name, t.category, t.post_count
            FROM tag_aliases a
            JOIN tags t ON t.name = a.consequent
            WHERE a.antecedent >= ?
            ORDER BY t.post_count DESC
            LIMIT ?
            ''',
            [clean, fetchLimit],
          );
    for (final row in aliasRows) {
      final name = row['name'] as String;
      if (byCanonical.containsKey(name)) continue;
      byCanonical[name] = TagSuggestion(
        id: 0,
        name: name,
        category: row['category'] as int,
        postCount: row['post_count'] as int,
        antecedentName: row['antecedent'] as String,
      );
    }

    final merged = byCanonical.values.toList()
      ..sort((a, b) {
        final aExact = a.name == clean ? 0 : 1;
        final bExact = b.name == clean ? 0 : 1;
        if (aExact != bExact) return aExact.compareTo(bExact);
        final countCmp = b.postCount.compareTo(a.postCount);
        if (countCmp != 0) return countCmp;
        return a.name.compareTo(b.name);
      });

    if (merged.length > limit) {
      return merged.sublist(0, limit);
    }
    return merged;
  }

  /// Searches tags whose underscore-separated words contain [word] (for
  /// example `"eyes"` matches `blue_eyes`, `glowing_eyes`, `green_eyes`).
  ///
  /// Intended for explicit semantic tag searches (not per-keystroke prefix
  /// lookup on huge databases).
  List<TagSuggestion> searchWordMatches(
    String word, {
    int? category,
    int limit = 15,
  }) {
    final db = _db;
    if (db == null || limit <= 0) return const [];
    final clean = normalizeTagCandidate(word);
    if (clean.length < 2) return const [];
    return _queryWordMatches(db, clean, category: category, limit: limit);
  }

  /// Runs [searchWordMatches] across a batch of [words] in a background
  /// isolate against [dbPath] (`OpenMode.readOnly`), returning empty results
  /// gracefully if [dbPath] is missing, `:memory:`, or transiently unavailable.
  static Future<Map<String, List<TagSuggestion>>>
  searchWordMatchesBatchInIsolate({
    required String dbPath,
    required List<String> words,
    int? category,
    int limit = 15,
  }) async {
    if (limit <= 0 ||
        words.isEmpty ||
        dbPath.isEmpty ||
        dbPath == ':memory:' ||
        !File(dbPath).existsSync()) {
      return const {};
    }

    final normalizedByRaw = <String, String>{};
    final uniqueClean = <String>[];
    final seenClean = <String>{};
    for (final raw in words) {
      final clean = normalizeTagCandidate(raw);
      if (clean.length < 2) continue;
      normalizedByRaw[raw] = clean;
      if (seenClean.add(clean)) {
        uniqueClean.add(clean);
      }
    }
    if (uniqueClean.isEmpty) return const {};

    try {
      final byClean = await Isolate.run(() {
        if (!File(dbPath).existsSync()) {
          return <String, List<TagSuggestion>>{};
        }
        Database? db;
        try {
          db = sqlite3.open(dbPath, mode: OpenMode.readOnly);
          db.execute('PRAGMA busy_timeout = 5000;');
          db.execute('PRAGMA query_only = ON;');
          db.execute('PRAGMA temp_store = MEMORY;');
          db.execute('PRAGMA cache_size = -4096;');
          final out = <String, List<TagSuggestion>>{};
          for (final clean in uniqueClean) {
            out[clean] = _queryWordMatches(
              db,
              clean,
              category: category,
              limit: limit,
            );
          }
          return out;
        } on SqliteException {
          return <String, List<TagSuggestion>>{};
        } on FileSystemException {
          return <String, List<TagSuggestion>>{};
        } finally {
          db?.dispose();
        }
      });

      return {
        for (final entry in normalizedByRaw.entries)
          entry.key: byClean[entry.value] ?? const <TagSuggestion>[],
      };
    } on UnsupportedError {
      return const {};
    }
  }

  static List<TagSuggestion> _queryWordMatches(
    Database db,
    String clean, {
    int? category,
    int limit = 15,
  }) {
    final escaped = _escapeLike(clean);
    final startsWith = '$escaped\\_%';
    final containsMiddle = '%\\_$escaped\\_%';
    final endsWith = '%\\_$escaped';
    final containsLoose = '%$escaped%';

    final ResultSet rows;
    if (clean.length >= 4) {
      rows = category == null
          ? db.select(
              '''
              SELECT name, category, post_count
              FROM tags
              WHERE name LIKE ? ESCAPE '\\'
              ORDER BY
                (name = ?) DESC,
                (name LIKE ? ESCAPE '\\' OR name LIKE ? ESCAPE '\\' OR name LIKE ? ESCAPE '\\') DESC,
                post_count DESC
              LIMIT ?
              ''',
              [
                containsLoose,
                clean,
                startsWith,
                containsMiddle,
                endsWith,
                limit,
              ],
            )
          : db.select(
              '''
              SELECT name, category, post_count
              FROM tags
              WHERE category = ? AND name LIKE ? ESCAPE '\\'
              ORDER BY
                (name = ?) DESC,
                (name LIKE ? ESCAPE '\\' OR name LIKE ? ESCAPE '\\' OR name LIKE ? ESCAPE '\\') DESC,
                post_count DESC
              LIMIT ?
              ''',
              [
                category,
                containsLoose,
                clean,
                startsWith,
                containsMiddle,
                endsWith,
                limit,
              ],
            );
    } else {
      rows = category == null
          ? db.select(
              '''
              SELECT name, category, post_count
              FROM tags
              WHERE name LIKE ? ESCAPE '\\'
                AND (
                  name = ?
                  OR name LIKE ? ESCAPE '\\'
                  OR name LIKE ? ESCAPE '\\'
                  OR name LIKE ? ESCAPE '\\'
                )
              ORDER BY (name = ?) DESC, post_count DESC
              LIMIT ?
              ''',
              [
                containsLoose,
                clean,
                startsWith,
                containsMiddle,
                endsWith,
                clean,
                limit,
              ],
            )
          : db.select(
              '''
              SELECT name, category, post_count
              FROM tags
              WHERE category = ?
                AND name LIKE ? ESCAPE '\\'
                AND (
                  name = ?
                  OR name LIKE ? ESCAPE '\\'
                  OR name LIKE ? ESCAPE '\\'
                  OR name LIKE ? ESCAPE '\\'
                )
              ORDER BY (name = ?) DESC, post_count DESC
              LIMIT ?
              ''',
              [
                category,
                containsLoose,
                clean,
                startsWith,
                containsMiddle,
                endsWith,
                clean,
                limit,
              ],
            );
    }

    return [
      for (final row in rows)
        TagSuggestion(
          id: 0,
          name: row['name'] as String,
          category: row['category'] as int,
          postCount: row['post_count'] as int,
        ),
    ];
  }

  static String _escapeLike(String value) =>
      value.replaceAll(r'\', r'\\').replaceAll('%', r'\%').replaceAll('_', r'\_');

  /// Resolves a single raw tag string (from AI or user input) against the local
  /// `tags` and `tag_aliases` tables.
  ///
  /// Returns `null` when the database is closed or when no canonical tag or
  /// active alias matches.
  TagSuggestion? resolveTag(String rawTag) {
    final db = _db;
    if (db == null) return null;
    final normalized = normalizeTagCandidate(rawTag);
    if (normalized.isEmpty) return null;

    final candidates = <String>[
      normalized,
      if (normalized.contains('-')) normalized.replaceAll('-', '_'),
    ];

    for (final candidate in candidates) {
      final direct = db.select(
        'SELECT name, category, post_count FROM tags WHERE name = ? LIMIT 1',
        [candidate],
      );
      if (direct.isNotEmpty) {
        final row = direct.first;
        return TagSuggestion(
          id: 0,
          name: row['name'] as String,
          category: row['category'] as int,
          postCount: row['post_count'] as int,
        );
      }

      final aliased = db.select(
        '''
        SELECT a.antecedent, t.name, t.category, t.post_count
        FROM tag_aliases a
        JOIN tags t ON t.name = a.consequent
        WHERE a.antecedent = ?
        LIMIT 1
        ''',
        [candidate],
      );
      if (aliased.isNotEmpty) {
        final row = aliased.first;
        return TagSuggestion(
          id: 0,
          name: row['name'] as String,
          category: row['category'] as int,
          postCount: row['post_count'] as int,
          antecedentName: row['antecedent'] as String,
        );
      }
    }
    return null;
  }

  /// Normalizes a raw AI/user tag candidate into e621 tag format.
  static String normalizeTagCandidate(String raw) {
    var text = raw.trim().toLowerCase();
    if (text.isEmpty) return '';
    // Strip wrapping quotes, hashes, bullets, and trailing punctuation.
    text = text.replaceAll(_trimCandidateEdgesRe, '');
    text = text.replaceAll(_whitespaceRe, '_');
    text = text.replaceAll(_multiUnderscoreRe, '_');
    return text.replaceAll(_trimUnderscoresRe, '');
  }

  /// Looks up a single upload tag against the cached `avoid_postings` table,
  /// resolving active `tag_aliases` directly (even for 0-post DNP artists).
  ///
  /// Returns `null` when the database or `avoid_postings` table is unavailable,
  /// or when the tag is not on the Avoid Posting / Conditional DNP list.
  AvoidPostingMatch? lookupAvoidPosting(String rawTag) {
    final db = _db;
    if (db == null || !_hasAvoidPostingsTable) return null;
    final clean = rawTag.trim().toLowerCase();
    if (clean.isEmpty || clean.startsWith('-') || clean.contains(':')) {
      return null;
    }

    final direct = db.select(
      'SELECT status FROM avoid_postings WHERE tag_name = ? LIMIT 1',
      [clean],
    );
    if (direct.isNotEmpty) {
      final status = _decodeAvoidPostingStatus(direct.first['status'] as int);
      if (status != null) {
        return AvoidPostingMatch(
          typedTag: clean,
          canonicalTag: clean,
          status: status,
        );
      }
    }

    // Resolve alias even when the canonical DNP artist tag has 0 posts.
    final aliasRows = db.select(
      'SELECT consequent FROM tag_aliases WHERE antecedent = ? LIMIT 1',
      [clean],
    );
    if (aliasRows.isNotEmpty) {
      final canonical = (aliasRows.first['consequent'] as String)
          .trim()
          .toLowerCase();
      if (canonical.isNotEmpty && canonical != clean) {
        final aliased = db.select(
          'SELECT status FROM avoid_postings WHERE tag_name = ? LIMIT 1',
          [canonical],
        );
        if (aliased.isNotEmpty) {
          final status = _decodeAvoidPostingStatus(
            aliased.first['status'] as int,
          );
          if (status != null) {
            return AvoidPostingMatch(
              typedTag: clean,
              canonicalTag: canonical,
              status: status,
            );
          }
        }
      }
    }

    return null;
  }

  /// Checks a list of upload tags against the cached `avoid_postings` table.
  ///
  /// Deduplicates by canonical tag (strict `avoidPosting` takes precedence over
  /// `conditionalDnp`) and orders strict blocked matches before conditional
  /// warnings.
  List<AvoidPostingMatch> checkAvoidPostings(Iterable<String> rawTags) {
    if (_db == null || !_hasAvoidPostingsTable) return const [];
    final byCanonical = <String, AvoidPostingMatch>{};
    for (final raw in rawTags) {
      final match = lookupAvoidPosting(raw);
      if (match == null) continue;
      final existing = byCanonical[match.canonicalTag];
      if (existing == null || (match.isBlocked && !existing.isBlocked)) {
        byCanonical[match.canonicalTag] = match;
      }
    }
    if (byCanonical.isEmpty) return const [];
    final blocked = <AvoidPostingMatch>[];
    final conditional = <AvoidPostingMatch>[];
    for (final match in byCanonical.values) {
      if (match.isBlocked) {
        blocked.add(match);
      } else {
        conditional.add(match);
      }
    }
    return [...blocked, ...conditional];
  }

  static AvoidPostingStatus? _decodeAvoidPostingStatus(int value) {
    return switch (value) {
      _statusAvoidPosting => AvoidPostingStatus.avoidPosting,
      _statusConditionalDnp => AvoidPostingStatus.conditionalDnp,
      _ => null,
    };
  }

  static bool _pgArrayContains(String rawArray, String needle) {
    if (rawArray.isEmpty) return false;
    var inner = rawArray.trim();
    if (inner.startsWith('{') && inner.endsWith('}')) {
      inner = inner.substring(1, inner.length - 1);
    }
    if (inner.isEmpty) return false;
    for (final part in inner.split(',')) {
      final cleaned = part.trim().replaceAll('"', '').toLowerCase();
      if (cleaned == needle) return true;
    }
    return false;
  }

  /// Updates a single tag's category locally after a successful `PATCH /tags/{id}.json`
  /// so autocomplete colors reflect the edit immediately without waiting for
  /// the next nightly export.
  void updateTagCategoryLocal(String name, int category) {
    final path = _dbPath;
    if (path == null || !File(path).existsSync()) return;
    final clean = name.trim().toLowerCase();
    if (clean.isEmpty) return;

    final writeDb = sqlite3.open(path, mode: OpenMode.readWrite);
    try {
      writeDb.execute(
        'UPDATE tags SET category = ? WHERE name = ?',
        [category, clean],
      );
    } finally {
      writeDb.dispose();
    }
  }

  /// Builds a fresh SQLite tag database at [outputDbPath] from e621's daily
  /// gzipped CSV exports (`tags`, optional `tag_aliases`, and optional
  /// `tag_implications` for Avoid Posting / Conditional DNP caching).
  ///
  /// Designed to run inside `Isolate.run` so UI rendering never stalls.
  static Future<TagBuildSummary> buildFromGzipFiles({
    required String tagsGzPath,
    String? aliasesGzPath,
    String? implicationsGzPath,
    required String outputDbPath,
  }) async {
    final outFile = File(outputDbPath);
    if (outFile.existsSync()) {
      outFile.deleteSync();
    }
    outFile.parent.createSync(recursive: true);

    final db = sqlite3.open(outputDbPath);
    var tagCount = 0;
    var aliasCount = 0;
    var avoidPostingCount = 0;
    try {
      db.execute('PRAGMA journal_mode = OFF;');
      db.execute('PRAGMA synchronous = OFF;');
      db.execute('PRAGMA temp_store = MEMORY;');
      db.execute('''
        CREATE TABLE tags (
          name TEXT PRIMARY KEY NOT NULL,
          category INTEGER NOT NULL,
          post_count INTEGER NOT NULL
        ) WITHOUT ROWID;
      ''');
      db.execute('''
        CREATE TABLE tag_aliases (
          antecedent TEXT PRIMARY KEY NOT NULL,
          consequent TEXT NOT NULL
        ) WITHOUT ROWID;
      ''');
      db.execute('''
        CREATE TABLE avoid_postings (
          tag_name TEXT PRIMARY KEY NOT NULL,
          status INTEGER NOT NULL
        ) WITHOUT ROWID;
      ''');

      db.execute('BEGIN TRANSACTION;');
      final insertTag = db.prepare(
        'INSERT OR REPLACE INTO tags (name, category, post_count) VALUES (?, ?, ?)',
      );
      try {
        final tagsStream = File(tagsGzPath)
            .openRead()
            .transform(gzip.decoder)
            .transform(const Utf8Decoder(allowMalformed: true));

        var isHeader = true;
        var nameIdx = 1;
        var categoryIdx = 2;
        var postCountIdx = 3;

        await for (final row in parseCsvStream(tagsStream)) {
          if (isHeader) {
            isHeader = false;
            final n = row.indexOf('name');
            final c = row.indexOf('category');
            final p = row.indexOf('post_count');
            if (n >= 0) nameIdx = n;
            if (c >= 0) categoryIdx = c;
            if (p >= 0) postCountIdx = p;
            continue;
          }
          if (row.length <= postCountIdx ||
              row.length <= categoryIdx ||
              row.length <= nameIdx) {
            continue;
          }
          final postCount = int.tryParse(row[postCountIdx]) ?? 0;
          if (postCount <= 0) continue;
          final name = row[nameIdx].trim().toLowerCase();
          if (name.isEmpty) continue;
          final category = int.tryParse(row[categoryIdx]) ?? 0;
          insertTag.execute([name, category, postCount]);
          tagCount++;
        }
      } finally {
        insertTag.dispose();
      }

      if (aliasesGzPath != null && File(aliasesGzPath).existsSync()) {
        final insertAlias = db.prepare(
          'INSERT OR REPLACE INTO tag_aliases (antecedent, consequent) VALUES (?, ?)',
        );
        try {
          final aliasStream = File(aliasesGzPath)
              .openRead()
              .transform(gzip.decoder)
              .transform(const Utf8Decoder(allowMalformed: true));

          var isHeader = true;
          var antecedentIdx = 1;
          var consequentIdx = 2;
          var statusIdx = 4;

          await for (final row in parseCsvStream(aliasStream)) {
            if (isHeader) {
              isHeader = false;
              final a = row.indexOf('antecedent_name');
              final c = row.indexOf('consequent_name');
              final s = row.indexOf('status');
              if (a >= 0) antecedentIdx = a;
              if (c >= 0) consequentIdx = c;
              if (s >= 0) statusIdx = s;
              continue;
            }
            if (row.length <= statusIdx ||
                row.length <= consequentIdx ||
                row.length <= antecedentIdx) {
              continue;
            }
            if (row[statusIdx].trim().toLowerCase() != 'active') continue;
            final antecedent = row[antecedentIdx].trim().toLowerCase();
            final consequent = row[consequentIdx].trim().toLowerCase();
            if (antecedent.isEmpty || consequent.isEmpty) continue;
            insertAlias.execute([antecedent, consequent]);
            aliasCount++;
          }
        } finally {
          insertAlias.dispose();
        }
      }

      if (implicationsGzPath != null && File(implicationsGzPath).existsSync()) {
        final insertStrict = db.prepare(
          'INSERT OR REPLACE INTO avoid_postings (tag_name, status) VALUES (?, ?)',
        );
        final insertConditional = db.prepare(
          'INSERT OR IGNORE INTO avoid_postings (tag_name, status) VALUES (?, ?)',
        );
        try {
          // Seed literal DNP meta-tags as well so typing them directly triggers
          // the matching rule.
          insertStrict.execute(['avoid_posting', _statusAvoidPosting]);
          insertConditional.execute(['conditional_dnp', _statusConditionalDnp]);

          final impStream = File(implicationsGzPath)
              .openRead()
              .transform(gzip.decoder)
              .transform(const Utf8Decoder(allowMalformed: true));

          var isHeader = true;
          var antecedentIdx = 1;
          var consequentIdx = 2;
          var statusIdx = 4;
          var descendantsIdx = -1;

          await for (final row in parseCsvStream(impStream)) {
            if (isHeader) {
              isHeader = false;
              final a = row.indexOf('antecedent_name');
              final c = row.indexOf('consequent_name');
              final s = row.indexOf('status');
              final d = row.indexOf('descendant_names');
              if (a >= 0) antecedentIdx = a;
              if (c >= 0) consequentIdx = c;
              if (s >= 0) statusIdx = s;
              if (d >= 0) descendantsIdx = d;
              continue;
            }
            if (row.length <= statusIdx ||
                row.length <= consequentIdx ||
                row.length <= antecedentIdx) {
              continue;
            }
            if (row[statusIdx].trim().toLowerCase() != 'active') continue;
            final antecedent = row[antecedentIdx].trim().toLowerCase();
            final consequent = row[consequentIdx].trim().toLowerCase();
            if (antecedent.isEmpty || consequent.isEmpty) continue;

            final descendants =
                descendantsIdx >= 0 && row.length > descendantsIdx
                ? row[descendantsIdx]
                : '';

            final isStrict =
                consequent == 'avoid_posting' ||
                _pgArrayContains(descendants, 'avoid_posting');
            if (isStrict) {
              insertStrict.execute([antecedent, _statusAvoidPosting]);
              continue;
            }

            final isConditional =
                consequent == 'conditional_dnp' ||
                _pgArrayContains(descendants, 'conditional_dnp');
            if (isConditional) {
              insertConditional.execute([antecedent, _statusConditionalDnp]);
            }
          }

          final countRow = db.select(
            "SELECT COUNT(*) AS cnt FROM avoid_postings WHERE tag_name NOT IN ('avoid_posting', 'conditional_dnp')",
          );
          if (countRow.isNotEmpty) {
            avoidPostingCount = countRow.first['cnt'] as int;
          }
        } finally {
          insertStrict.dispose();
          insertConditional.dispose();
        }
      }

      db.execute('COMMIT;');
      return TagBuildSummary(
        tagCount: tagCount,
        aliasCount: aliasCount,
        avoidPostingCount: avoidPostingCount,
      );
    } catch (_) {
      try {
        db.execute('ROLLBACK;');
      } catch (_) {}
      rethrow;
    } finally {
      db.dispose();
    }
  }

  /// Computes the tightest valid UTF-8 / Unicode upper-bound string strictly
  /// greater than all strings starting with [prefix], handling UTF-16
  /// surrogates (`0xD7FF` -> `0xE000`), `0xFFFF` -> `0x10000`, and `0x10FFFF`.
  static String? _incrementPrefix(String prefix) {
    final runes = prefix.runes.toList(growable: false);
    for (var i = runes.length - 1; i >= 0; i--) {
      final rune = runes[i];
      if (rune >= 0x10FFFF) continue;
      var nextRune = rune + 1;
      // Skip UTF-16 surrogate code point range (invalid in UTF-8).
      if (nextRune >= 0xD800 && nextRune <= 0xDFFF) {
        nextRune = 0xE000;
      }
      final updated = <int>[...runes.sublist(0, i), nextRune];
      return String.fromCharCodes(updated);
    }
    return null;
  }
}
