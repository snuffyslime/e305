import 'dart:io';

import 'package:e305/data/feed/feed.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  group('UserSignalStore', () {
    test(
      'clears legacy derived exposure and preserves favorite actions',
      () async {
        final dir = await Directory.systemTemp.createTemp(
          'e305_feed_migration_',
        );
        addTearDown(() => dir.delete(recursive: true));
        final store = UserSignalStore(baseDirectoryProvider: () async => dir);
        addTearDown(store.close);
        await store.recordArmImpressions('account', {
          101: {FeedArmKind.coreQuality},
        }, recordDisplay: true);
        await store.recordSignal(
          accountId: 'account',
          type: UserSignalType.favorite,
          postId: 101,
          tags: const ['favorite_topic'],
        );
        store.close();

        final legacy = sqlite3.open('${dir.path}/${UserSignalStore.fileName}');
        legacy.userVersion = 0;
        legacy.dispose();

        expect(await store.getRecentImpressions('account'), isEmpty);
        expect(await store.getArmStats('account'), isEmpty);
        expect(
          (await store.getRecentSignals('account')).single.type,
          UserSignalType.favorite,
        );
      },
    );

    test('persists signals across disk reopen, isolates accounts, and filters by type', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'e305_signal_store_test_',
      );
      addTearDown(() async {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      });

      var now = DateTime.utc(2026, 6, 1, 12, 0, 0);
      final store = UserSignalStore(
        baseDirectoryProvider: () async => tempDir,
        now: () => now,
      );
      await store.initialize();

      await store.recordSignal(
        accountId: 'acc_1',
        type: UserSignalType.viewerOpen,
        postId: 101,
        tags: ['Fox', 'Canine', 'solo'],
      );
      now = now.add(const Duration(minutes: 5));
      await store.recordSignal(
        accountId: 'acc_1',
        type: UserSignalType.favorite,
        postId: 101,
        tags: ['fox', 'canine'],
      );
      now = now.add(const Duration(minutes: 5));
      await store.recordSignal(
        accountId: 'acc_1',
        type: UserSignalType.searchQuery,
        queryText: 'wolf night_sky',
        tags: ['wolf', 'night_sky'],
      );
      await store.recordSignal(
        accountId: 'acc_2',
        type: UserSignalType.upvote,
        postId: 202,
        tags: ['dragon'],
      );
      store.close();

      // Reopen from disk and verify persistence + account isolation.
      final reopened = UserSignalStore(
        baseDirectoryProvider: () async => tempDir,
        now: () => now,
      );
      await reopened.open();
      addTearDown(reopened.close);

      final acc1All = await reopened.getRecentSignals('acc_1');
      expect(acc1All.length, 3);
      expect(acc1All.first.type, UserSignalType.searchQuery);
      expect(acc1All.first.queryText, 'wolf night_sky');
      expect(acc1All.last.tags, ['fox', 'canine', 'solo']);

      final acc1Favs = await reopened.getRecentSignals(
        'acc_1',
        types: {UserSignalType.favorite},
      );
      expect(acc1Favs.length, 1);
      expect(acc1Favs.single.postId, 101);

      final acc2All = await reopened.getRecentSignals('acc_2');
      expect(acc2All.length, 1);
      expect(acc2All.single.postId, 202);
      expect(acc2All.single.tags, ['dragon']);
    });

    test('supports feedDismiss post-level and tag-level queries and downvote cancellation', () async {
      var now = DateTime.utc(2026, 6, 1, 12, 0, 0);
      final store = UserSignalStore.inMemory(now: () => now);
      await store.open();
      addTearDown(store.close);

      // Downvote post 10, then clearVote -> penalty on 'temp_tag' should cancel.
      await store.recordSignal(
        accountId: 'acc_1',
        type: UserSignalType.downvote,
        postId: 10,
        tags: ['temp_tag'],
        timestamp: now,
      );
      now = now.add(const Duration(seconds: 10));
      await store.recordSignal(
        accountId: 'acc_1',
        type: UserSignalType.clearVote,
        postId: 10,
        tags: ['temp_tag'],
        timestamp: now,
      );

      // Active downvote on post 11 -> 'bad_tag' remains penalized.
      now = now.add(const Duration(seconds: 10));
      await store.recordSignal(
        accountId: 'acc_1',
        type: UserSignalType.downvote,
        postId: 11,
        tags: ['bad_tag'],
        timestamp: now,
      );

      // Post-level feedDismiss on post 12 + tag-level feedDismiss without postId.
      now = now.add(const Duration(seconds: 10));
      await store.recordSignal(
        accountId: 'acc_1',
        type: UserSignalType.feedDismiss,
        postId: 12,
        tags: ['annoying_tag'],
        timestamp: now,
      );
      now = now.add(const Duration(seconds: 10));
      await store.recordSignal(
        accountId: 'acc_1',
        type: UserSignalType.feedDismiss,
        tags: ['explicit_dismiss_tag'],
        timestamp: now,
      );

      final dismissed = await store.getDismissedPostIds('acc_1');
      expect(dismissed, {12});

      final penalized = await store.getPenalizedTags('acc_1');
      expect(penalized.containsKey('temp_tag'), isFalse);
      expect(penalized['bad_tag'], greaterThan(0));
      expect(penalized['annoying_tag'], greaterThan(0));
      expect(penalized['explicit_dismiss_tag'], greaterThan(0));
    });

    test('clearAccountSignals removes signals and hydration cache only for target account', () async {
      final store = UserSignalStore.inMemory();
      await store.open();
      addTearDown(store.close);

      await store.recordSignal(
        accountId: 'acc_1',
        type: UserSignalType.favorite,
        postId: 1,
        tags: ['fox'],
      );
      await store.recordSignal(
        accountId: 'acc_2',
        type: UserSignalType.favorite,
        postId: 2,
        tags: ['wolf'],
      );
      await store.saveHydrationCache('acc_1', {'safeMode': true});
      await store.saveHydrationCache('acc_2', {'safeMode': false});

      await store.clearAccountSignals('acc_1');

      expect(await store.getRecentSignals('acc_1'), isEmpty);
      expect(await store.getHydrationCache('acc_1'), isNull);
      expect((await store.getRecentSignals('acc_2')).length, 1);
      expect(await store.getHydrationCache('acc_2'), {'safeMode': false});
    });

    test('recordSignal is fire-and-forget safe when disposed or directory provider fails', () async {
      final failingStore = UserSignalStore(
        baseDirectoryProvider: () async =>
            throw const FileSystemException('disk offline'),
      );

      // Must never throw to callers.
      await failingStore.recordSignal(
        accountId: 'acc_1',
        type: UserSignalType.viewerOpen,
        postId: 50,
        tags: ['fox'],
      );
      expect(await failingStore.getRecentSignals('acc_1'), isEmpty);

      // Disposed store must not throw or notify listeners.
      final disposableStore = UserSignalStore.inMemory();
      await disposableStore.open();
      var notifications = 0;
      disposableStore.addListener(() => notifications++);
      disposableStore.dispose();

      await disposableStore.recordSignal(
        accountId: 'acc_1',
        type: UserSignalType.favorite,
        postId: 51,
        tags: ['fox'],
      );
      expect(notifications, 0);
    });

    test('hydration cache respects maxAge TTL', () async {
      var now = DateTime.utc(2026, 6, 1, 12, 0, 0);
      final store = UserSignalStore.inMemory(now: () => now);
      await store.open();
      addTearDown(store.close);

      await store.saveHydrationCache('acc_1', {
        'favorite_tags': ['fox'],
      });
      expect(
        await store.getHydrationCache(
          'acc_1',
          maxAge: const Duration(hours: 6),
        ),
        {
          'favorite_tags': ['fox'],
        },
      );

      now = now.add(const Duration(hours: 7));
      expect(
        await store.getHydrationCache(
          'acc_1',
          maxAge: const Duration(hours: 6),
        ),
        isNull,
      );
    });

    test('applies exponential time decay in getPenalizedTags and separates post-level vs tag-level dismiss weight', () async {
      var now = DateTime.utc(2026, 6, 1, 12, 0, 0);
      final store = UserSignalStore.inMemory(now: () => now);
      await store.open();
      addTearDown(store.close);

      // Fresh tag-level dismiss (postId == null) vs fresh post-level dismiss (postId != null).
      await store.recordSignal(
        accountId: 'acc_1',
        type: UserSignalType.feedDismiss,
        tags: ['tag_level_dismiss'],
        timestamp: now,
      );
      await store.recordSignal(
        accountId: 'acc_1',
        type: UserSignalType.feedDismiss,
        postId: 500,
        tags: ['post_level_dismiss'],
        timestamp: now,
      );
      // Old tag-level dismiss (60 days ago -> half-life 0.5x).
      await store.recordSignal(
        accountId: 'acc_1',
        type: UserSignalType.feedDismiss,
        tags: ['old_dismiss'],
        timestamp: now.subtract(const Duration(days: 60)),
      );
      // Fresh vs 45-day-old downvote (45d half-life -> 0.5x).
      await store.recordSignal(
        accountId: 'acc_1',
        type: UserSignalType.downvote,
        postId: 501,
        tags: ['fresh_downvote'],
        timestamp: now,
      );
      await store.recordSignal(
        accountId: 'acc_1',
        type: UserSignalType.downvote,
        postId: 502,
        tags: ['old_downvote'],
        timestamp: now.subtract(const Duration(days: 45)),
      );

      final penalized = await store.getPenalizedTags('acc_1');
      expect(
        penalized['tag_level_dismiss']!,
        greaterThan(penalized['post_level_dismiss']! * 4.0),
      );
      expect(
        penalized['old_dismiss']!,
        closeTo(penalized['tag_level_dismiss']! * 0.5, 0.01),
      );
      expect(
        penalized['old_downvote']!,
        closeTo(penalized['fresh_downvote']! * 0.5, 0.01),
      );
    });

    test('isolates feedImpression storage (500 cap / 14d TTL) so impressions never evict favorite/upvote signals', () async {
      var now = DateTime.utc(2026, 6, 1, 12, 0, 0);
      final store = UserSignalStore.inMemory(now: () => now);
      await store.open();
      addTearDown(store.close);

      // Record 10 explicit favorites first.
      for (var i = 1; i <= 10; i++) {
        await store.recordSignal(
          accountId: 'acc_1',
          type: UserSignalType.favorite,
          postId: i,
          tags: ['fav_tag_$i'],
          timestamp: now,
        );
      }
      final versionAfterFavs = store.mutationVersion;

      // Record 650 impressions (> 500 impression cap) over time.
      await store.recordImpressions('acc_1', [
        for (var i = 1000; i < 1650; i++) i,
      ], timestamp: now);
      // Also record via recordSignal(feedImpression).
      await store.recordSignal(
        accountId: 'acc_1',
        type: UserSignalType.feedImpression,
        postId: 9999,
        timestamp: now,
      );

      // Impressions should NOT bump profile-invalidating mutationVersion.
      expect(store.mutationVersion, versionAfterFavs);

      // Favorites remain intact and un-evicted in getRecentSignals.
      final recent = await store.getRecentSignals('acc_1', limit: 2000);
      expect(recent.length, 10);
      expect(recent.every((e) => e.type == UserSignalType.favorite), isTrue);

      // Impressions are capped at 500.
      final impressions = await store.getRecentImpressions(
        'acc_1',
        maxAge: const Duration(days: 14),
      );
      expect(impressions.length, UserSignalStore.maxImpressionsPerAccount);
      expect(impressions.containsKey(9999), isTrue);

      // Impressions older than 14 days are pruned when new impressions arrive.
      now = now.add(const Duration(days: 15));
      await store.recordImpressions('acc_1', [8888], timestamp: now);
      final freshImpressions = await store.getRecentImpressions(
        'acc_1',
        maxAge: const Duration(days: 14),
      );
      expect(freshImpressions.keys, [8888]);
    });

    test('tracks 4-arm reward stats from served post impressions and subsequent signals', () async {
      final store = UserSignalStore.inMemory();
      await store.open();
      addTearDown(store.close);

      await store.recordArmImpressions('acc_1', {
        101: {FeedArmKind.coreQuality},
        102: {FeedArmKind.expansion},
      });
      await store.recordSignal(
        accountId: 'acc_1',
        type: UserSignalType.favorite,
        postId: 101,
        tags: ['fox'],
      );
      await store.recordSignal(
        accountId: 'acc_1',
        type: UserSignalType.feedDismiss,
        postId: 102,
        tags: ['wolf'],
      );

      final stats = await store.getArmStats('acc_1');
      expect(stats[FeedArmKind.coreQuality]!.impressions, 1);
      expect(stats[FeedArmKind.coreQuality]!.rewards, greaterThan(0.5));
      expect(
        stats[FeedArmKind.coreQuality]!.meanRate,
        greaterThan(stats[FeedArmKind.expansion]!.meanRate),
      );

      await store.clearAccountSignals('acc_1');
      expect(await store.getArmStats('acc_1'), isEmpty);
    });

    test(
      'ignores passive opens and decays explicit unfavorite penalties',
      () async {
        var now = DateTime.utc(2026, 6, 1, 12, 0, 0);
        final store = UserSignalStore.inMemory(now: () => now);
        await store.open();
        addTearDown(store.close);

        await store.recordArmImpressions('acc_1', {
          201: {FeedArmKind.cooccurringPair},
          202: {FeedArmKind.freshArtistDiscovery},
          203: {FeedArmKind.exploration},
        }, timestamp: now);

        final initialStats = await store.getArmStats('acc_1');

        // Passive opens do not change arm preferences at any dwell time.
        await store.recordSignal(
          accountId: 'acc_1',
          type: UserSignalType.viewerOpen,
          postId: 201,
          tags: ['fox'],
          dwellMs: 12000,
          timestamp: now,
        );
        await store.recordSignal(
          accountId: 'acc_1',
          type: UserSignalType.viewerOpen,
          postId: 202,
          tags: ['wolf'],
          dwellMs: 4000,
          timestamp: now,
        );
        await store.recordSignal(
          accountId: 'acc_1',
          type: UserSignalType.viewerOpen,
          postId: 203,
          tags: ['dragon'],
          dwellMs: 1200,
          timestamp: now,
        );

        final stats = await store.getArmStats('acc_1');
        for (final kind in initialStats.keys) {
          expect(stats[kind]!.rewards, initialStats[kind]!.rewards);
          expect(stats[kind]!.meanRate, initialStats[kind]!.meanRate);
        }

        // Unfavorite applies mild decayed penalty unless re-favorited.
        await store.recordSignal(
          accountId: 'acc_1',
          type: UserSignalType.unfavorite,
          postId: 301,
          tags: ['unfav_tag'],
          timestamp: now,
        );
        await store.recordSignal(
          accountId: 'acc_1',
          type: UserSignalType.unfavorite,
          postId: 302,
          tags: ['refav_tag'],
          timestamp: now.subtract(const Duration(minutes: 5)),
        );
        await store.recordSignal(
          accountId: 'acc_1',
          type: UserSignalType.favorite,
          postId: 302,
          tags: ['refav_tag'],
          timestamp: now,
        );
        await store.recordSignal(
          accountId: 'acc_1',
          type: UserSignalType.unfavorite,
          postId: 303,
          tags: ['old_unfav_tag'],
          timestamp: now.subtract(const Duration(days: 21)),
        );

        final penalized = await store.getPenalizedTags('acc_1');
        expect(penalized['unfav_tag'], greaterThan(0));
        expect(penalized.containsKey('refav_tag'), isFalse);
        expect(
          penalized['old_unfav_tag']!,
          closeTo(penalized['unfav_tag']! * 0.5, 0.01),
        );
      },
    );
  });
}
