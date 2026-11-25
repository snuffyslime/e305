import 'dart:convert';
import 'dart:io';

import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/tags/tag_database_repository.dart';
import 'package:e305/data/tags/tag_sync_scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test(
    'TagDatabaseRepository syncs from exports, skips unchanged checksums, and preserves prior DB on failed sync',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final tempDir = await Directory.systemTemp.createTemp('e305_tag_repo_');
      addTearDown(() async {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      });

      const tagsCsvV1 =
          'id,name,category,post_count,created_at,updated_at,is_locked\n'
          '1,fox,5,150000,2020-01-01,2026-01-01,f\n'
          '2,cool_artist,1,420,2020-01-01,2026-01-01,f\n';
      const aliasesCsvV1 =
          'id,antecedent_name,consequent_name,created_at,status,forum_post_id,forum_topic_id,reason,updated_at,creator_id,approver_id,post_count,down_votes,meh_votes,up_votes\n'
          '1,vulpine,fox,2020-01-01,active,1,1,alias,2020-01-02,1,1,150000,0,0,5\n';

      var exportsResponse = <DbExportEntry>[
        DbExportEntry(
          name: 'tags',
          fileName: 'tags.csv.gz',
          fileSize: 100,
          checksum: 'sha_tags_v1',
          updatedAt: DateTime.utc(2026, 11, 20, 4, 1),
          url: 'https://e926.net/db_export/tags.csv.gz',
        ),
        DbExportEntry(
          name: 'tag_aliases',
          fileName: 'tag_aliases.csv.gz',
          fileSize: 50,
          checksum: 'sha_aliases_v1',
          updatedAt: DateTime.utc(2026, 11, 20, 4, 1),
          url: 'https://e926.net/db_export/tag_aliases.csv.gz',
        ),
      ];

      var downloadCalls = 0;
      var failDownload = false;

      final repo = TagDatabaseRepository(
        prefs: prefs,
        fetchExports: (_) async => exportsResponse,
        baseDirectoryProvider: () async => tempDir,
        downloadFile: (url, savePath, onProgress) async {
          downloadCalls++;
          if (failDownload) {
            // Write partial corrupt data then throw to verify staging cleanup.
            await File(savePath).writeAsString('corrupt-partial');
            throw const SocketException('Simulated connection drop');
          }
          onProgress(50, 100);
          final payload = url.contains('aliases') ? aliasesCsvV1 : tagsCsvV1;
          await File(savePath).writeAsBytes(gzip.encode(utf8.encode(payload)));
          onProgress(100, 100);
        },
      );
      addTearDown(repo.dispose);

      await repo.initialize();
      expect(repo.state.hasLocalDatabase, isFalse);
      expect(repo.isSyncDue(now: DateTime.utc(2026, 11, 20, 5, 0)), isTrue);

      // 1. Initial sync downloads both exports and populates local DB.
      final firstOk = await repo.syncNow();
      expect(firstOk, isTrue);
      expect(downloadCalls, 2);
      expect(repo.state.status, TagSyncStatus.ready);
      expect(repo.state.hasLocalDatabase, isTrue);
      expect(repo.state.tagCount, 2);
      expect(repo.state.aliasCount, 1);

      final hits = repo.searchLocal('vul');
      expect(hits.length, 1);
      expect(hits.single.name, 'fox');
      expect(hits.single.antecedentName, 'vulpine');

      // 2. Second sync with identical checksums skips downloads completely.
      downloadCalls = 0;
      final secondOk = await repo.syncNow();
      expect(secondOk, isTrue);
      expect(downloadCalls, 0);
      expect(repo.state.status, TagSyncStatus.ready);

      // 3. New checksum + failing download cleans up staging and preserves old DB!
      exportsResponse = [
        DbExportEntry(
          name: 'tags',
          fileName: 'tags-v2.csv.gz',
          fileSize: 200,
          checksum: 'sha_tags_v2',
          updatedAt: DateTime.utc(2026, 11, 21, 4, 1),
          url: 'https://e926.net/db_export/tags-v2.csv.gz',
        ),
        exportsResponse[1],
      ];
      failDownload = true;

      final thirdOk = await repo.syncNow();
      expect(thirdOk, isFalse);
      expect(repo.state.status, TagSyncStatus.error);
      expect(repo.state.errorMessage, isNotNull);
      expect(repo.state.hasLocalDatabase, isTrue);
      // Old DB must still serve queries seamlessly.
      expect(repo.searchLocal('fox').single.name, 'fox');
      // Staging directory must be cleaned up.
      expect(Directory('${tempDir.path}/tag_db/staging').existsSync(), isFalse);
    },
  );

  test(
    'isSyncDue and TagSyncScheduler.delayUntilNextSyncWindow target 04:30 UTC daily',
    () async {
      // Before 04:30 UTC today -> target 04:30 UTC same day (1h30m away).
      expect(
        TagSyncScheduler.delayUntilNextSyncWindow(DateTime.utc(2026, 11, 20, 3, 0)),
        const Duration(hours: 1, minutes: 30),
      );
      // After 04:30 UTC today -> target 04:30 UTC next day (23h30m away).
      expect(
        TagSyncScheduler.delayUntilNextSyncWindow(DateTime.utc(2026, 11, 20, 5, 0)),
        const Duration(hours: 23, minutes: 30),
      );

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final tempDir = await Directory.systemTemp.createTemp('e305_tag_due_');
      addTearDown(() async {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      });

      final repo = TagDatabaseRepository(
        prefs: prefs,
        fetchExports: (_) async => const [],
        baseDirectoryProvider: () async => tempDir,
      );
      addTearDown(repo.dispose);

      // Fresh sync before today's 04:30 UTC window -> due after 04:30 UTC.
      await prefs.setString(
        TagDatabaseRepository.lastSyncedAtKey,
        DateTime.utc(2026, 11, 20, 2, 0).toIso8601String(),
      );
      // Create dummy DB file so hasLocalDatabase becomes true on initialize.
      final dbDir = Directory('${tempDir.path}/tag_db')..createSync(recursive: true);
      File('${dbDir.path}/tags_v1.sqlite').writeAsBytesSync(const []);

      // Without opening invalid empty SQLite, test pure due calculation with lastSyncedAt:
      expect(
        TagDatabaseRepository.isTimestampStale(
          lastSyncedAt: DateTime.utc(2026, 11, 20, 2, 0),
          now: DateTime.utc(2026, 11, 20, 5, 0),
        ),
        isTrue,
      );
      expect(
        TagDatabaseRepository.isTimestampStale(
          lastSyncedAt: DateTime.utc(2026, 11, 20, 4, 45),
          now: DateTime.utc(2026, 11, 20, 18, 0),
        ),
        isFalse,
      );
      expect(
        TagDatabaseRepository.isTimestampStale(
          lastSyncedAt: DateTime.utc(2026, 11, 19, 5, 0),
          now: DateTime.utc(2026, 11, 20, 3, 0),
        ),
        isFalse,
      );
    },
  );

  test(
    'TagDatabaseRepository syncs tag_implications for Avoid Posting checks alongside tags & aliases',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final tempDir = await Directory.systemTemp.createTemp('e305_tag_imp_');
      addTearDown(() async {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      });

      const tagsCsv =
          'id,name,category,post_count,created_at,updated_at,is_locked\n'
          '1,fox,5,150000,2020-01-01,2026-01-01,f\n';
      const aliasesCsv =
          'id,antecedent_name,consequent_name,created_at,status,forum_post_id,forum_topic_id,reason,updated_at,creator_id,approver_id,post_count,down_votes,meh_votes,up_votes\n'
          '1,alias_dnp,dnp_artist,2020-01-01,active,1,1,alias,2020-01-02,1,1,0,0,0,0\n';
      const implicationsCsv =
          'id,antecedent_name,consequent_name,created_at,status,forum_post_id,forum_topic_id,reason,updated_at,approver_id,creator_id,descendant_names,down_votes,meh_votes,up_votes\n'
          '1,dnp_artist,avoid_posting,,active,,,dnp,,,1,{avoid_posting},0,0,0\n'
          '2,maybe_artist,conditional_dnp,,active,,,cond,,,1,{conditional_dnp},0,0,0\n';

      final exports = <DbExportEntry>[
        DbExportEntry(
          name: 'tags',
          fileName: 'tags.csv.gz',
          fileSize: 100,
          checksum: 'sha_tags_1',
          updatedAt: DateTime.utc(2026, 11, 20, 4, 1),
          url: 'https://e926.net/db_export/tags.csv.gz',
        ),
        DbExportEntry(
          name: 'tag_aliases',
          fileName: 'tag_aliases.csv.gz',
          fileSize: 50,
          checksum: 'sha_aliases_1',
          updatedAt: DateTime.utc(2026, 11, 20, 4, 1),
          url: 'https://e926.net/db_export/tag_aliases.csv.gz',
        ),
        DbExportEntry(
          name: 'tag_implications',
          fileName: 'tag_implications.csv.gz',
          fileSize: 60,
          checksum: 'sha_imp_1',
          updatedAt: DateTime.utc(2026, 11, 20, 4, 1),
          url: 'https://e926.net/db_export/tag_implications.csv.gz',
        ),
      ];

      var downloadCalls = 0;
      final repo = TagDatabaseRepository(
        prefs: prefs,
        fetchExports: (_) async => exports,
        baseDirectoryProvider: () async => tempDir,
        downloadFile: (url, savePath, onProgress) async {
          downloadCalls++;
          final payload = url.contains('implications')
              ? implicationsCsv
              : (url.contains('aliases') ? aliasesCsv : tagsCsv);
          await File(savePath).writeAsBytes(gzip.encode(utf8.encode(payload)));
          onProgress(100, 100);
        },
      );
      addTearDown(repo.dispose);

      await repo.initialize();
      final ok = await repo.syncNow();
      expect(ok, isTrue);
      expect(downloadCalls, 3);
      expect(repo.state.avoidPostingCount, 2);
      expect(repo.hasAvoidPostingsTable, isTrue);

      final matches = repo.checkAvoidPostingsLocal([
        'fox',
        'alias_dnp',
        'maybe_artist',
      ]);
      expect(matches.length, 2);
      expect(matches[0].canonicalTag, 'dnp_artist');
      expect(matches[0].isBlocked, isTrue);
      expect(matches[1].canonicalTag, 'maybe_artist');
      expect(matches[1].isConditional, isTrue);

      // Re-sync with identical checksums skips all 3 downloads.
      downloadCalls = 0;
      expect(await repo.syncNow(), isTrue);
      expect(downloadCalls, 0);
    },
  );

  test(
    'searchWordMatchesBatchAsync returns isolate matches on synced DB and {} when closed',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final tempDir = await Directory.systemTemp.createTemp('e305_tag_batch_');
      addTearDown(() async {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      });

      const tagsCsv =
          'id,name,category,post_count,created_at,updated_at,is_locked\n'
          '1,glasses,0,140000,2020-01-01,2026-01-01,f\n'
          '2,round_glasses,0,35000,2020-01-01,2026-01-01,f\n'
          '3,blue_eyes,0,850000,2020-01-01,2026-01-01,f\n';

      final repo = TagDatabaseRepository(
        prefs: prefs,
        fetchExports: (_) async => [
          DbExportEntry(
            name: 'tags',
            fileName: 'tags.csv.gz',
            fileSize: 100,
            checksum: 'sha_tags_1',
            updatedAt: DateTime.utc(2026, 11, 20, 4, 1),
            url: 'https://e926.net/db_export/tags.csv.gz',
          ),
        ],
        baseDirectoryProvider: () async => tempDir,
        downloadFile: (url, savePath, onProgress) async {
          await File(savePath).writeAsBytes(gzip.encode(utf8.encode(tagsCsv)));
        },
      );
      addTearDown(repo.dispose);

      // Closed DB returns empty gracefully.
      expect(
        await repo.searchWordMatchesBatchAsync(['glasses']),
        isEmpty,
      );

      await repo.initialize();
      expect(await repo.syncNow(), isTrue);

      final hits = await repo.searchWordMatchesBatchAsync(['glasses', 'eyes']);
      expect(
        hits['glasses']?.map((t) => t.name).toList(),
        ['glasses', 'round_glasses'],
      );
      expect(hits['eyes']?.map((t) => t.name).toList(), ['blue_eyes']);
    },
  );
}
