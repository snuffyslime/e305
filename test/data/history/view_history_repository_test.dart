import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/history/view_history_database.dart';
import 'package:e305/data/history/view_history_repository.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/posts/post_view_cache.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

PostSummary _post(int id) => PostSummary(
  id: id,
  fileExt: 'png',
  width: 800,
  height: 600,
  duration: null,
  previewUrl: 'https://static1.e926.net/data/preview/$id.jpg',
  previewWebp: null,
  sampleUrl: 'https://static1.e926.net/data/sample/$id.jpg',
  fileUrl: 'https://static1.e926.net/data/$id.png',
  score: 10,
  favCount: 2,
  isFavorited: false,
  rating: 's',
);

void main() {
  test(
    'ViewHistoryRepository caches viewed post IDs incrementally, supports batch inserts, and isolates accounts',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      final acc1 = await accounts.saveAndActivate(host: 'https://e926.net');
      final acc2 = await accounts.saveAndActivate(
        host: 'https://e621.net',
        username: 'alice',
        apiKey: 'secret',
      );
      await accounts.activate(acc1.id);

      final db = ViewHistoryDatabase.inMemory();
      final repo = ViewHistoryRepository(
        accountRepository: accounts,
        database: db,
      );
      await repo.initialize();

      expect(repo.cachedViewedPostIds, isEmpty);
      expect(repo.entryCount, 0);

      await repo.recordViewsBatch([_post(10), _post(20), _post(30)]);
      expect(repo.cachedViewedPostIds, {10, 20, 30});
      expect(repo.entryCount, 3);

      await repo.recordView(_post(40));
      expect(repo.cachedViewedPostIds, {10, 20, 30, 40});
      expect(repo.entryCount, 4);

      final loadedIds = await repo.loadViewedPostIds();
      expect(loadedIds, {10, 20, 30, 40});

      await repo.removePosts([20]);
      expect(repo.cachedViewedPostIds, {10, 30, 40});
      expect(repo.entryCount, 3);

      // Switching accounts switches cachedViewedPostIds cleanly.
      await accounts.activate(acc2.id);
      expect(repo.cachedViewedPostIds, isEmpty);
      expect(repo.entryCount, 0);

      await repo.recordView(_post(99));
      expect(repo.cachedViewedPostIds, {99});

      await accounts.activate(acc1.id);
      expect(repo.cachedViewedPostIds, {10, 30, 40});

      await repo.clearHistory();
      expect(repo.cachedViewedPostIds, isEmpty);
      expect(repo.entryCount, 0);

      repo.dispose();
    },
  );

  test('ViewHistoryDatabase prunes cleanly via cutoff above maxEntriesPerAccount', () async {
    final db = ViewHistoryDatabase.inMemory();
    await db.open();
    addTearDown(db.close);

    final baseTime = DateTime.utc(2026, 1, 1);
    final batch = [
      for (var i = 1; i <= ViewHistoryDatabase.maxEntriesPerAccount + 5; i++)
        _post(i),
    ];
    db.recordViewsBatch('acc1', batch, viewedAt: baseTime);

    final ids = db.getViewedPostIds('acc1');
    expect(ids.length, ViewHistoryDatabase.maxEntriesPerAccount);
    // Oldest 5 (IDs 1..5) pruned; newest (IDs 6..2005) kept.
    expect(ids.contains(1), isFalse);
    expect(ids.contains(5), isFalse);
    expect(ids.contains(6), isTrue);
    expect(ids.contains(ViewHistoryDatabase.maxEntriesPerAccount + 5), isTrue);
  });

  test(
    'ViewHistoryRepository recovers cached PostDetail and tags from PostViewCache when preloadedDetail is null',
    () async {
      PostViewCache.instance.clear();
      addTearDown(PostViewCache.instance.clear);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      final acc = await accounts.saveAndActivate(host: 'https://e926.net');

      final repo = ViewHistoryRepository(
        accountRepository: accounts,
        database: ViewHistoryDatabase.inMemory(),
      );
      await repo.initialize();
      addTearDown(repo.dispose);

      const cachedDetail = PostDetail(
        id: 505,
        createdAt: null,
        updatedAt: null,
        rating: 's',
        fileExt: 'png',
        width: 800,
        height: 600,
        fileSize: 1024,
        md5: 'md5_505',
        duration: null,
        previewUrl: 'https://static1.e926.net/data/preview/505.jpg',
        previewWebp: null,
        sampleUrl: 'https://static1.e926.net/data/sample/505.jpg',
        fileUrl: 'https://static1.e926.net/data/505.png',
        videoAlternates: [],
        scoreUp: 18,
        scoreDown: -1,
        scoreTotal: 17,
        favCount: 9,
        isFavorited: true,
        ourScore: 1,
        uploaderId: 12,
        uploaderName: 'tester',
        parentId: null,
        childIds: [],
        hasActiveChildren: false,
        poolIds: [],
        tagsByCategory: {
          PostTagCategory.species: ['lynx'],
        },
        sources: [],
        isPending: false,
        isFlagged: true,
        isDeleted: false,
        isRatingLocked: false,
        isNoteLocked: false,
        isStatusLocked: false,
      );
      PostViewCache.instance.putDetail(acc, cachedDetail);

      await repo.recordView(_post(505));
      final results = await repo.fetchHistoryPage(
        page: 1,
        limit: 10,
        extraQuery: 'lynx',
      );
      expect(results, hasLength(1));
      expect(results.single.preloadedDetail, isNotNull);
      expect(results.single.preloadedDetail!.scoreUp, 18);
      expect(results.single.preloadedDetail!.ourScore, 1);
      expect(results.single.preloadedDetail!.isFlagged, isTrue);
    },
  );
}
