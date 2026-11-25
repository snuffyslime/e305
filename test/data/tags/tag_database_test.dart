import 'dart:convert';
import 'dart:io';

import 'package:e305/data/tags/csv_stream_parser.dart';
import 'package:e305/data/tags/tag_database.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'parseCsvStream handles quoted commas, escaped quotes, and multi-line quoted reason fields',
    () async {
      const csv =
          'id,antecedent_name,consequent_name,status,reason\r\n'
          '1,doggy,canine,active,"Line 1\nLine 2, with ""quotes"" and commas"\r\n'
          '2,kitty,feline,active,simple_reason\n'
          '3,old_tag,new_tag,retired,"another\r\nmultiline"';

      // Feed in tiny uneven chunks to prove chunk boundary safety.
      final chunks = <String>[];
      for (var i = 0; i < csv.length; i += 7) {
        final end = (i + 7 < csv.length) ? i + 7 : csv.length;
        chunks.add(csv.substring(i, end));
      }

      final rows = await parseCsvStream(Stream.fromIterable(chunks)).toList();
      expect(rows.length, 4);
      expect(rows[0], ['id', 'antecedent_name', 'consequent_name', 'status', 'reason']);
      expect(rows[1], [
        '1',
        'doggy',
        'canine',
        'active',
        'Line 1\nLine 2, with "quotes" and commas',
      ]);
      expect(rows[2], ['2', 'kitty', 'feline', 'active', 'simple_reason']);
      expect(rows[3], ['3', 'old_tag', 'new_tag', 'retired', 'another\r\nmultiline']);
    },
  );

  test(
    'TagDatabase builds from gzipped exports, filters empty/inactive rows, searches prefixes & aliases, and updates categories',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('e305_tag_db_test_');
      addTearDown(() async {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      });

      const tagsCsv =
          'id,name,category,post_count,created_at,updated_at,is_locked\n'
          '1,fox,0,150000,2020-01-01,2026-01-01,f\n'
          '2,fox_ears,0,200000,2020-01-01,2026-01-01,f\n'
          '3,fox_girl,4,50000,2020-01-01,2026-01-01,f\n'
          '4,unused_tag,0,0,2020-01-01,2026-01-01,f\n'
          '5,canine,5,900000,2020-01-01,2026-01-01,f\n'
          '6,cool_artist,1,420,2020-01-01,2026-01-01,f\n';

      const aliasesCsv =
          'id,antecedent_name,consequent_name,created_at,status,forum_post_id,forum_topic_id,reason,updated_at,creator_id,approver_id,post_count,down_votes,meh_votes,up_votes\n'
          '10,doggy,canine,2020-01-01,active,1,1,"Multi\nline, ""reason""",2020-01-02,1,1,900000,0,0,10\n'
          '11,retired_dog,canine,2020-01-01,retired,1,1,old,2020-01-02,1,1,0,0,0,0\n'
          '12,fox_alias,fox,2020-01-01,active,1,1,alias,2020-01-02,1,1,150000,0,0,10\n';

      final tagsGz = File('${tempDir.path}/tags.csv.gz');
      final aliasesGz = File('${tempDir.path}/tag_aliases.csv.gz');
      final dbPath = '${tempDir.path}/tags_v1.sqlite';

      await tagsGz.writeAsBytes(gzip.encode(utf8.encode(tagsCsv)));
      await aliasesGz.writeAsBytes(gzip.encode(utf8.encode(aliasesCsv)));

      final summary = await TagDatabase.buildFromGzipFiles(
        tagsGzPath: tagsGz.path,
        aliasesGzPath: aliasesGz.path,
        outputDbPath: dbPath,
      );

      // 5 tags with post_count > 0; 2 active aliases.
      expect(summary.tagCount, 5);
      expect(summary.aliasCount, 2);

      final db = TagDatabase()..openReadOnly(dbPath);
      addTearDown(db.close);

      // Exact match 'fox' comes before higher-count 'fox_ears'.
      final foxResults = db.searchPrefix('fox', limit: 10);
      expect(foxResults.map((t) => t.name).toList(), [
        'fox',
        'fox_ears',
        'fox_girl',
      ]);
      // Deduplicated: fox_alias -> fox should not add a duplicate 'fox' entry.
      expect(foxResults.where((t) => t.name == 'fox').length, 1);

      // Prefix 'fo' orders by post_count DESC.
      final foResults = db.searchPrefix('fo', limit: 2);
      expect(foResults.map((t) => t.name).toList(), ['fox_ears', 'fox']);

      // Unused tag excluded.
      expect(db.searchPrefix('unused'), isEmpty);

      // Active alias 'doggy' resolves to canonical 'canine' with species category & real count.
      final aliasResults = db.searchPrefix('dog');
      expect(aliasResults.length, 1);
      expect(aliasResults.single.name, 'canine');
      expect(aliasResults.single.antecedentName, 'doggy');
      expect(aliasResults.single.category, 5);
      expect(aliasResults.single.postCount, 900000);

      // Retired alias excluded.
      expect(db.searchPrefix('retired_'), isEmpty);

      // Local category update persists and is visible on subsequent queries.
      db.updateTagCategoryLocal('fox', 5);
      final updatedFox = db.searchPrefix('fox').firstWhere((t) => t.name == 'fox');
      expect(updatedFox.category, 5);
    },
  );

  test(
    'TagDatabase caches avoid_posting & conditional_dnp from tag_implications and resolves 0-post DNP aliases',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('e305_dnp_db_test_');
      addTearDown(() async {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      });

      // Note: strict_artist has post_count = 0 so it is intentionally omitted
      // from the `tags` table, matching real e621 DNP artists.
      const tagsCsv =
          'id,name,category,post_count,created_at,updated_at,is_locked\n'
          '1,fox,5,150000,2020-01-01,2026-01-01,f\n'
          '2,strict_artist,1,0,2020-01-01,2026-01-01,f\n'
          '3,cond_artist,1,42,2020-01-01,2026-01-01,f\n';

      const aliasesCsv =
          'id,antecedent_name,consequent_name,created_at,status,forum_post_id,forum_topic_id,reason,updated_at,creator_id,approver_id,post_count,down_votes,meh_votes,up_votes\n'
          '10,strict_old_name,strict_artist,2020-01-01,active,1,1,alias,2020-01-02,1,1,0,0,0,0\n'
          '11,cond_old_name,cond_artist,2020-01-01,active,1,1,alias,2020-01-02,1,1,42,0,0,0\n';

      const implicationsCsv =
          'id,antecedent_name,consequent_name,created_at,status,forum_post_id,forum_topic_id,reason,updated_at,approver_id,creator_id,descendant_names,down_votes,meh_votes,up_votes\n'
          '1,strict_artist,avoid_posting,,active,,,dnp,,,1,{avoid_posting},0,0,0\n'
          '2,cond_artist,conditional_dnp,,active,,,cond,,,1,{conditional_dnp},0,0,0\n'
          '3,transitive_artist,some_group,,active,,,group,,,1,"{some_group,avoid_posting}",0,0,0\n'
          '4,retired_artist,avoid_posting,,retired,,,old,,,1,{avoid_posting},0,0,0\n'
          '5,both_artist,conditional_dnp,,active,,,cond,,,1,{conditional_dnp},0,0,0\n'
          '6,both_artist,avoid_posting,,active,,,strict wins,,,1,{avoid_posting},0,0,0\n';

      final tagsGz = File('${tempDir.path}/tags.csv.gz');
      final aliasesGz = File('${tempDir.path}/tag_aliases.csv.gz');
      final implicationsGz = File('${tempDir.path}/tag_implications.csv.gz');
      final dbPath = '${tempDir.path}/tags_v1.sqlite';

      await tagsGz.writeAsBytes(gzip.encode(utf8.encode(tagsCsv)));
      await aliasesGz.writeAsBytes(gzip.encode(utf8.encode(aliasesCsv)));
      await implicationsGz.writeAsBytes(
        gzip.encode(utf8.encode(implicationsCsv)),
      );

      final summary = await TagDatabase.buildFromGzipFiles(
        tagsGzPath: tagsGz.path,
        aliasesGzPath: aliasesGz.path,
        implicationsGzPath: implicationsGz.path,
        outputDbPath: dbPath,
      );

      // 4 distinct active DNP artist tags (retired_artist excluded).
      expect(summary.avoidPostingCount, 4);

      final db = TagDatabase()..openReadOnly(dbPath);
      addTearDown(db.close);
      expect(db.hasAvoidPostingsTable, isTrue);

      // Direct strict & conditional checks.
      final matches = db.checkAvoidPostings([
        'fox',
        '-strict_artist', // exclusion token must be ignored
        'rating:s', // metatag must be ignored
        'cond_old_name', // alias -> cond_artist
        'strict_old_name', // alias -> 0-post strict_artist
        'transitive_artist', // descendant_names -> avoid_posting
        'retired_artist', // inactive -> ignored
        'both_artist', // strict overrides conditional
      ]);

      // Blocked entries ordered before conditional entries.
      expect(matches.map((m) => m.canonicalTag).toList(), [
        'strict_artist',
        'transitive_artist',
        'both_artist',
        'cond_artist',
      ]);
      expect(matches[0].typedTag, 'strict_old_name');
      expect(matches[0].wasAliased, isTrue);
      expect(matches[0].isBlocked, isTrue);
      expect(matches[1].isBlocked, isTrue);
      expect(matches[2].isBlocked, isTrue);
      expect(matches[3].typedTag, 'cond_old_name');
      expect(matches[3].isConditional, isTrue);

      // Literal meta-tags also resolve cleanly.
      expect(
        db.lookupAvoidPosting('avoid_posting')?.status,
        AvoidPostingStatus.avoidPosting,
      );
      expect(
        db.lookupAvoidPosting('conditional_dnp')?.status,
        AvoidPostingStatus.conditionalDnp,
      );
    },
  );

  test(
    'TagDatabase.searchWordMatches enforces <4 word-boundary vs >=4 substring ranking, LIKE escaping, and close() resets dbPath',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('e305_word_match_');
      addTearDown(() async {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      });

      const tagsCsv =
          'id,name,category,post_count,created_at,updated_at,is_locked\n'
          '1,eye,0,10000,2020-01-01,2026-01-01,f\n'
          '2,eye_contact,0,50000,2020-01-01,2026-01-01,f\n'
          '3,brown_eye,0,20000,2020-01-01,2026-01-01,f\n'
          '4,left_eye_closed,0,5000,2020-01-01,2026-01-01,f\n'
          '5,eyelashes,0,90000,2020-01-01,2026-01-01,f\n'
          '6,glasses,0,140000,2020-01-01,2026-01-01,f\n'
          '7,round_glasses,0,35000,2020-01-01,2026-01-01,f\n'
          '8,sunglasses,0,500000,2020-01-01,2026-01-01,f\n'
          '9,broken_glasses,4,80000,2020-01-01,2026-01-01,f\n'
          '10,100%_pure,0,700,2020-01-01,2026-01-01,f\n'
          '11,100a_pure,0,9999,2020-01-01,2026-01-01,f\n';

      final tagsGz = File('${tempDir.path}/tags.csv.gz');
      final dbPath = '${tempDir.path}/tags_v1.sqlite';
      await tagsGz.writeAsBytes(gzip.encode(utf8.encode(tagsCsv)));

      await TagDatabase.buildFromGzipFiles(
        tagsGzPath: tagsGz.path,
        outputDbPath: dbPath,
      );

      final db = TagDatabase()..openReadOnly(dbPath);
      expect(db.dbPath, dbPath);

      // < 4 chars ("eye"): exact + word-boundary only, NEVER "eyelashes".
      final eyeHits = db.searchWordMatches('eye', limit: 10);
      expect(eyeHits.map((t) => t.name).toList(), [
        'eye',
        'eye_contact',
        'brown_eye',
        'left_eye_closed',
      ]);

      // >= 4 chars ("glasses"): exact -> word-boundary (by post_count DESC) -> loose substring ("sunglasses").
      final glassesHits = db.searchWordMatches('glasses', limit: 10);
      expect(glassesHits.map((t) => t.name).toList(), [
        'glasses',
        'broken_glasses',
        'round_glasses',
        'sunglasses',
      ]);

      // Category filter isolation
      final charOnly = db.searchWordMatches('glasses', category: 4, limit: 10);
      expect(charOnly.map((t) => t.name).toList(), ['broken_glasses']);

      // LIKE wildcard escaping ('%' does not match arbitrary chars like '100a_pure')
      final percentHits = db.searchWordMatches('100%', limit: 10);
      expect(percentHits.map((t) => t.name).toList(), ['100%_pure']);

      // Isolate batch helper
      final batch = await TagDatabase.searchWordMatchesBatchInIsolate(
        dbPath: dbPath,
        words: const ['eye', 'glasses'],
        limit: 10,
      );
      expect(batch['eye']!.map((t) => t.name).toList(), [
        'eye',
        'eye_contact',
        'brown_eye',
        'left_eye_closed',
      ]);
      expect(batch['glasses']!.map((t) => t.name).toList(), [
        'glasses',
        'broken_glasses',
        'round_glasses',
        'sunglasses',
      ]);

      // Missing / :memory: path returns empty map gracefully
      expect(
        await TagDatabase.searchWordMatchesBatchInIsolate(
          dbPath: ':memory:',
          words: const ['eye'],
        ),
        isEmpty,
      );
      expect(
        await TagDatabase.searchWordMatchesBatchInIsolate(
          dbPath: '${tempDir.path}/missing.sqlite',
          words: const ['eye'],
        ),
        isEmpty,
      );

      db.close();
      expect(db.isOpen, isFalse);
      expect(db.dbPath, isNull);
    },
  );
}
