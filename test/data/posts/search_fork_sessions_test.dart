import 'dart:convert';

import 'package:e305/data/posts/search_filters.dart';
import 'package:e305/data/posts/search_fork_sessions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _key = 'e305.search_fork_sessions.v1';
const _base = SearchForkBranchSnapshot(
  query: 'fox',
  filters: SearchFilters(
    order: 'score',
    ratings: {'s', 'q'},
    fileTypes: {'png', 'webm'},
    statuses: {'active'},
    dateRange: '2026-11-18..2026-12-01',
    minScore: '>10',
    minFavs: '3',
    minComments: '1',
    ratios: {'1.5'},
    durations: {'10..30'},
    fileSizes: {'<=2mb'},
    flags: {'hassource:true'},
  ),
  page: 6,
  pageParam: '6',
  anchorPostId: 60805,
);
const _fork = SearchForkBranchSnapshot(
  query: 'wolf',
  filters: SearchFilters(),
  page: 8,
  pageParam: 'b8888',
  anchorPostId: 7001,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'restores structured filters and checkpoints from preferences',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repository = SearchForkSessionRepository(prefs);
      final saved = await repository.save(
        name: 'Forest comparison',
        base: _base,
        fork: _fork,
        showFork: true,
      );
      final raw = jsonDecode(prefs.getStringList(_key)!.single);
      expect(
        raw.keys,
        unorderedEquals(['id', 'name', 'base', 'fork', 'showFork']),
      );
      expect(
        raw['base'].keys,
        unorderedEquals([
          'query',
          'filters',
          'page',
          'pageParam',
          'anchorPostId',
        ]),
      );

      final reopened = SearchForkSessionRepository(prefs).get(saved!.id)!;
      expect(reopened.name, 'Forest comparison');
      expect(reopened.base.query, 'fox');
      expect(reopened.base.filters, _base.filters);
      expect(reopened.base.page, 6);
      expect(reopened.base.pageParam, '6');
      expect(reopened.base.anchorPostId, 60805);
      expect(reopened.fork.pageParam, 'b8888');
      expect(reopened.showFork, isTrue);
    },
  );

  test(
    'skips invalid records and will not save changes to a deleted session',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repository = SearchForkSessionRepository(prefs);
      final valid = (await repository.save(
        name: 'Keep',
        base: _base,
        fork: _fork,
        showFork: false,
      ))!;
      final validRecord = prefs.getStringList(_key)!.single;
      final malformedBranch = _base.toJson()..['pageParam'] = '/users/me.json';
      await prefs.setStringList(_key, [
        '{',
        jsonEncode({
          ...valid.toJson(),
          'id': 'invalid-page',
          'base': malformedBranch,
        }),
        jsonEncode({
          ...valid.toJson(),
          'id': 'invalid-filters',
          'base': {
            ..._base.toJson(),
            'filters': {'ratings': 1},
          },
        }),
        validRecord,
      ]);
      final reopened = SearchForkSessionRepository(prefs);
      expect(reopened.sessions.map((session) => session.id), [valid.id]);
      expect(await reopened.delete(valid.id), isTrue);
      expect(reopened.get(valid.id), isNull);
      expect(await reopened.rename(valid.id, 'New title'), isFalse);
      expect(
        await reopened.save(
          id: valid.id,
          name: 'Changed',
          base: _base,
          fork: _fork,
          showFork: false,
        ),
        isNull,
      );
      expect(SearchForkSessionRepository(prefs).sessions, isEmpty);
    },
  );
}
