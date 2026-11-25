import 'dart:convert';
import 'dart:io';

import 'package:e305/data/followed_tags/followed_tag.dart';
import 'package:e305/data/followed_tags/followed_tags_database.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/posts/search_filters.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

SyncedPost _makePost({
  required int id,
  List<String> artists = const ['alice_artist'],
  List<String> extraTags = const ['fox'],
  String rating = 's',
  String ext = 'png',
  int score = 10,
  int favCount = 5,
  int width = 800,
  int height = 600,
  double? duration,
  bool isPending = false,
}) {
  return SyncedPost(
    summary: PostSummary(
      id: id,
      fileExt: ext,
      width: width,
      height: height,
      duration: duration,
      previewUrl: 'https://static1.e621.net/data/preview/$id.jpg',
      previewWebp: null,
      sampleUrl: 'https://static1.e621.net/data/sample/$id.jpg',
      fileUrl: 'https://static1.e621.net/data/$id.$ext',
      score: score,
      favCount: favCount,
      isFavorited: false,
      rating: rating,
      isPending: isPending,
    ),
    artists: artists,
    allTags: {...artists, ...extraTags}.toList()..sort(),
  );
}

void main() {
  test(
    'FollowedTagsDatabase idempotently migrates legacy v1 schema to v2 and backfills both flat and nested payloads',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('ft_v1_mig_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final dbFile = File(
        '${tempDir.path}${Platform.pathSeparator}${FollowedTagsDatabase.fileName}',
      );
      final raw = sqlite3.open(dbFile.path);
      raw.execute('''
        CREATE TABLE local_followed_tags (
          account_id TEXT NOT NULL,
          name TEXT NOT NULL,
          category INTEGER NOT NULL DEFAULT 0,
          created_at INTEGER NOT NULL,
          PRIMARY KEY (account_id, name)
        );
      ''');
      raw.execute('''
        CREATE TABLE cached_followed_posts (
          account_id TEXT NOT NULL,
          post_id INTEGER NOT NULL,
          summary_json TEXT NOT NULL,
          artists_json TEXT NOT NULL,
          tags_json TEXT NOT NULL,
          PRIMARY KEY (account_id, post_id)
        );
      ''');
      raw.execute('''
        CREATE TABLE followed_sync_meta (
          account_id TEXT PRIMARY KEY,
          last_seen_post_id INTEGER NOT NULL DEFAULT 0,
          last_synced_at INTEGER
        );
      ''');

      // Row 1: flat summaryToJson payload
      raw.execute(
        'INSERT INTO cached_followed_posts VALUES (?, ?, ?, ?, ?)',
        [
          'acc1',
          101,
          jsonEncode({
            'id': 101,
            'file_ext': 'png',
            'width': 1200,
            'height': 800,
            'duration': null,
            'score': 80,
            'fav_count': 40,
            'is_favorited': false,
            'rating': 's',
            'is_pending': false,
          }),
          jsonEncode(['art_1']),
          jsonEncode(['art_1', 'fox']),
        ],
      );
      // Row 2: nested stats/files payload
      raw.execute(
        'INSERT INTO cached_followed_posts VALUES (?, ?, ?, ?, ?)',
        [
          'acc1',
          102,
          jsonEncode({
            'id': 102,
            'rating': 'q',
            'files': {
              'meta': {'ext': 'webm', 'duration': 22.5},
              'original': {'width': 1920, 'height': 1080},
            },
            'stats': {
              'score': {'total': 15},
              'fav_count': 99,
            },
            'flags': {'pending': false},
          }),
          jsonEncode(['art_2']),
          jsonEncode(['art_2', 'wolf']),
        ],
      );
      raw.dispose();

      // Open #1 migrates to v2.
      final db = FollowedTagsDatabase(baseDirectoryProvider: () async => tempDir);
      await db.open();
      db.close();

      // Open #2 verifies idempotency.
      await db.open();
      addTearDown(db.close);

      final inspect = sqlite3.open(dbFile.path, mode: OpenMode.readOnly);
      try {
        expect(
          inspect.select('PRAGMA user_version;').first['user_version'],
          FollowedTagsDatabase.schemaVersion,
        );
      } finally {
        inspect.dispose();
      }

      final byScore = db.queryCachedPostsPage(
        accountId: 'acc1',
        page: 1,
        limit: 10,
        filters: const SearchFilters(
          ratings: {'s', 'q'},
          fileTypes: {'png', 'webm'},
          minScore: '>=10',
          minFavs: '>=40',
          order: 'score',
        ),
      );
      expect(byScore.map((p) => p.id), [101, 102]);

      final byFavs = db.queryCachedPostsPage(
        accountId: 'acc1',
        page: 1,
        limit: 10,
        filters: const SearchFilters(order: 'favcount'),
      );
      expect(byFavs.map((p) => p.id), [102, 101]);

      final byDuration = db.queryCachedPostsPage(
        accountId: 'acc1',
        page: 1,
        limit: 10,
        filters: const SearchFilters(order: 'duration'),
      );
      expect(byDuration.map((p) => p.id), [102, 101]);

      final byMpixels = db.queryCachedPostsPage(
        accountId: 'acc1',
        page: 1,
        limit: 10,
        filters: const SearchFilters(order: 'mpixels'),
      );
      expect(byMpixels.map((p) => p.id), [102, 101]);
    },
  );

  test(
    'updateCachedPostSummary and exportAllData/importAllData preserve normalized column parity',
    () async {
      final db = FollowedTagsDatabase.inMemory();
      await db.open();
      addTearDown(db.close);

      final p1 = _makePost(id: 1, score: 10, favCount: 2, rating: 's', ext: 'png');
      final p2 = _makePost(id: 2, score: 30, favCount: 8, rating: 's', ext: 'png');
      db.upsertCachedPosts('acc1', [p1, p2]);

      db.updateCachedPostSummary(
        'acc1',
        p1.summary.copyWith(score: 99, favCount: 55, isFavorited: true),
      );

      final updatedTop = db.queryCachedPostsPage(
        accountId: 'acc1',
        page: 1,
        limit: 10,
        extraQuery: 'score:>=50',
        filters: const SearchFilters(order: 'score'),
      );
      expect(updatedTop.map((p) => p.id), [1]);
      expect(updatedTop.single.isFavorited, isTrue);

      final exported = db.exportAllData();
      expect(
        exported.keys.toSet(),
        {'local_followed_tags', 'cached_followed_posts', 'followed_sync_meta'},
      );

      final db2 = FollowedTagsDatabase.inMemory();
      await db2.open();
      addTearDown(db2.close);
      db2.importAllData(exported);

      final roundtrip = db2.queryCachedPostsPage(
        accountId: 'acc1',
        page: 1,
        limit: 10,
        extraQuery: 'score:>=50',
        filters: const SearchFilters(order: 'score'),
      );
      expect(roundtrip.map((p) => p.id), [1]);
      expect(roundtrip.single.favCount, 55);
    },
  );

  test(
    '2,000-row queryCachedPostsPage and queryCachedPostsPageAsync produce identical results across complex filters and warm rapidly',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('ft_perf_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final memDb = FollowedTagsDatabase.inMemory();
      final fileDb = FollowedTagsDatabase(
        baseDirectoryProvider: () async => tempDir,
      );
      await memDb.open();
      await fileDb.open();
      addTearDown(memDb.close);
      addTearDown(fileDb.close);

      final followedRules = <String>{
        for (var i = 0; i < 140; i++) 'followed_tag_$i',
        'fox',
        'wolf',
        'lynx',
        'fox paws',
      };

      final posts = <SyncedPost>[
        for (var i = 1; i <= 2000; i++)
          _makePost(
            id: i,
            artists: ['artist_${i % 25}'],
            extraTags: [
              for (var t = 0; t < 30; t++) 'common_tag_$t',
              if (i % 4 == 0) 'fox',
              if (i % 6 == 0) 'wolf',
              if (i % 10 == 0) 'lynx',
              if (i % 15 == 0) 'cat',
              if (i % 5 == 0) 'paws',
            ],
            rating: i.isEven ? 's' : 'q',
            ext: i % 3 == 0 ? 'png' : 'jpg',
            score: i % 200,
            favCount: i % 250,
            width: 800 + (i % 400),
            height: 600,
            duration: i % 7 == 0 ? (i % 60).toDouble() : null,
            isPending: i % 20 == 0,
          ),
      ];

      memDb.upsertCachedPosts('acc1', posts);
      fileDb.upsertCachedPosts('acc1', posts);

      const extraQuery =
          'fox -cat ~wolf ~lynx rating:s type:png score:>=50 favcount:10..200';
      const filters = SearchFilters(
        ratings: {'s'},
        fileTypes: {'png'},
        order: 'score',
      );

      final memRes = memDb.queryCachedPostsPage(
        accountId: 'acc1',
        page: 1,
        limit: 40,
        extraQuery: extraQuery,
        filters: filters,
        activeFollowedTags: followedRules,
        excludePending: true,
      );

      // Cold file-backed async query (Isolate.run)
      final coldAsyncRes = await fileDb.queryCachedPostsPageAsync(
        accountId: 'acc1',
        page: 1,
        limit: 40,
        extraQuery: extraQuery,
        filters: filters,
        activeFollowedTags: followedRules,
        excludePending: true,
      );

      expect(coldAsyncRes, isNotEmpty);
      expect(
        coldAsyncRes.map((p) => p.id),
        memRes.map((p) => p.id),
      );
      for (final p in coldAsyncRes) {
        expect(p.isPending, isFalse);
        expect(p.rating, 's');
        expect(p.fileExt, 'png');
        expect(p.score, greaterThanOrEqualTo(50));
        expect(p.favCount, inInclusiveRange(10, 200));
      }

      // Warm subsequent query should run well under frame budget.
      final swWarm = Stopwatch()..start();
      final warmRes = await fileDb.queryCachedPostsPageAsync(
        accountId: 'acc1',
        page: 1,
        limit: 40,
        extraQuery: extraQuery,
        filters: filters,
        activeFollowedTags: followedRules,
        excludePending: true,
      );
      swWarm.stop();
      expect(warmRes.map((p) => p.id), memRes.map((p) => p.id));
      expect(swWarm.elapsedMilliseconds, lessThan(200));

      // Verify all order modes match between memDb and fileDb
      for (final order in const [
        'id',
        'score',
        'score_asc',
        'favcount',
        'favcount_asc',
        'duration',
        'duration_asc',
        'mpixels',
        'mpixels_asc',
      ]) {
        final f = SearchFilters(order: order);
        final a = memDb.queryCachedPostsPage(
          accountId: 'acc1',
          page: 1,
          limit: 20,
          filters: f,
          activeFollowedTags: followedRules,
        );
        final b = await fileDb.queryCachedPostsPageAsync(
          accountId: 'acc1',
          page: 1,
          limit: 20,
          filters: f,
          activeFollowedTags: followedRules,
        );
        expect(b.map((p) => p.id), a.map((p) => p.id), reason: 'order=$order');
      }
    },
  );

  test(
    'PRAGMA data_version invalidates warm tag cache when another DB connection writes',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('ft_xconn_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final db1 = FollowedTagsDatabase(baseDirectoryProvider: () async => tempDir);
      final db2 = FollowedTagsDatabase(baseDirectoryProvider: () async => tempDir);
      await db1.open();
      await db2.open();
      addTearDown(db1.close);
      addTearDown(db2.close);

      db1.upsertCachedPosts('acc1', [
        _makePost(id: 10, extraTags: ['fox']),
      ]);

      // Warm tag index cache on db1.
      final first = await db1.queryCachedPostsPageAsync(
        accountId: 'acc1',
        page: 1,
        limit: 10,
        activeFollowedTags: {'fox'},
      );
      expect(first.map((p) => p.id), [10]);

      // Simulate WorkManager background isolate writing via separate connection db2.
      db2.upsertCachedPosts('acc1', [
        _makePost(id: 20, extraTags: ['fox']),
      ]);

      // db1 must detect PRAGMA data_version change and immediately see post #20.
      final afterExternalWrite = await db1.queryCachedPostsPageAsync(
        accountId: 'acc1',
        page: 1,
        limit: 10,
        activeFollowedTags: {'fox'},
      );
      expect(afterExternalWrite.map((p) => p.id), [20, 10]);
    },
  );

  test(
    'FollowedTagsDatabase creates score/fav_count indexes and offloads non-tag and warm-cache queryCachedPostsPageAsync',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('ft_idx_async_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final db = FollowedTagsDatabase(baseDirectoryProvider: () async => tempDir);
      await db.open();
      addTearDown(db.close);

      final raw = sqlite3.open(
        '${tempDir.path}${Platform.pathSeparator}${FollowedTagsDatabase.fileName}',
        mode: OpenMode.readOnly,
      );
      addTearDown(raw.dispose);
      final indexes = raw
          .select("SELECT name FROM sqlite_master WHERE type = 'index'")
          .map((r) => r['name'] as String)
          .toSet();
      expect(indexes, contains('idx_cached_posts_account_score'));
      expect(indexes, contains('idx_cached_posts_account_fav_count'));

      db.upsertCachedPosts('acc1', [
        _makePost(id: 1, extraTags: ['fox'], score: 10, favCount: 30),
        _makePost(id: 2, extraTags: ['wolf'], score: 50, favCount: 10),
        _makePost(id: 3, extraTags: ['fox'], score: 30, favCount: 90),
      ]);

      // Non-tag-predicate query (!parsed.hasTagPredicates) via Isolate.run.
      final byScore = await db.queryCachedPostsPageAsync(
        accountId: 'acc1',
        page: 1,
        limit: 10,
        filters: const SearchFilters(order: 'score'),
      );
      expect(byScore.map((p) => p.id).toList(), [2, 3, 1]);

      // Cold tag-predicate query warms _tagIndexCache.
      final coldTag = await db.queryCachedPostsPageAsync(
        accountId: 'acc1',
        page: 1,
        limit: 10,
        extraQuery: 'fox',
        filters: const SearchFilters(order: 'favcount'),
      );
      expect(coldTag.map((p) => p.id).toList(), [3, 1]);

      // Warm-cache tag-predicate query still resolves & decodes asynchronously.
      final warmTag = await db.queryCachedPostsPageAsync(
        accountId: 'acc1',
        page: 1,
        limit: 10,
        extraQuery: 'fox',
        filters: const SearchFilters(order: 'score'),
      );
      expect(warmTag.map((p) => p.id).toList(), [3, 1]);
    },
  );
}
