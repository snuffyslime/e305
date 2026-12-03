import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:e305/data/cache/image_cache_service.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/post_viewer/post_media_view.dart';
import 'package:e305/ui/settings/settings_sheet.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/cached_post_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

/// Minimal valid 1x1 transparent PNG.
final Uint8List _kTinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

class _FakeFetcher {
  _FakeFetcher({
    required this.payloadsByUrl,
    this.gatesByUrl = const {},
  });

  final Map<String, Uint8List> payloadsByUrl;
  final Map<String, Completer<void>> gatesByUrl;
  final Map<String, int> requestCountByUrl = {};

  Future<Uint8List> call(
    String url,
    Map<String, String> headers,
    ImageDownloadProgressCallback? onProgress,
  ) async {
    requestCountByUrl[url] = (requestCountByUrl[url] ?? 0) + 1;

    final gate = gatesByUrl[url];
    if (gate != null && !gate.isCompleted) {
      await gate.future;
    }

    final payload = payloadsByUrl[url];
    if (payload == null) {
      throw HttpException('404', uri: Uri.parse(url));
    }
    onProgress?.call(payload.length, payload.length);
    return payload;
  }
}

void main() {
  test(
    'ImageCacheService caches across requests and restarts, deduplicates in-flight fetches, and enforces LRU byte cap',
    () async {
      final tempDir = Directory.systemTemp.createTempSync('e305_img_cache_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      const urlA = 'https://static1.e621.net/data/preview/a.jpg';
      const urlB = 'https://static1.e621.net/data/sample/b.jpg';
      const urlC = 'https://static1.e621.net/data/full/c.jpg';

      final gateA = Completer<void>();
      final bytesA = Uint8List.fromList(List<int>.filled(1000, 1));
      final bytesB = Uint8List.fromList(List<int>.filled(1000, 2));
      final bytesC = Uint8List.fromList(List<int>.filled(1000, 3));

      final fake = _FakeFetcher(
        payloadsByUrl: {urlA: bytesA, urlB: bytesB, urlC: bytesC},
        gatesByUrl: {urlA: gateA},
      );

      // Limit of 2500 bytes fits 2 images (2000B) but forces eviction on 3rd (3000B).
      final cache = ImageCacheService(fetcher: fake.call, maxSizeBytes: 2500);
      await cache.initialize(directoryOverride: tempDir);
      addTearDown(cache.close);

      // Concurrent fetches for urlA deduplicate into a single HTTP request.
      final f1 = cache.getImageBytes(urlA);
      final f2 = cache.getImageBytes(urlA);
      gateA.complete();
      final results = await Future.wait([f1, f2]);
      expect(results[0], equals(bytesA));
      expect(results[1], equals(bytesA));
      expect(fake.requestCountByUrl[urlA], 1);
      expect(cache.currentSizeBytes, 1000);

      // Second read hits disk cache with 0 extra network requests.
      final fromDisk = await cache.getImageBytes(urlA);
      expect(fromDisk, equals(bytesA));
      expect(fake.requestCountByUrl[urlA], 1);

      // Fetch urlB, then touch urlA so urlB becomes the LRU entry.
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await cache.getImageBytes(urlB);
      expect(cache.currentSizeBytes, 2000);

      await Future<void>.delayed(const Duration(milliseconds: 5));
      await cache.getImageBytes(urlA); // urlA is now more recent than urlB

      // Fetch urlC -> exceeds 2500 bytes -> evicts urlB, keeps urlA + urlC.
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await cache.getImageBytes(urlC);
      expect(cache.currentSizeBytes, 2000);
      expect(cache.hasDiskEntry(urlA), isTrue);
      expect(cache.hasDiskEntry(urlB), isFalse);
      expect(cache.hasDiskEntry(urlC), isTrue);

      // Shrinking limit dynamically evicts oldest remaining (urlA).
      await cache.setMaxSizeBytes(1200);
      expect(cache.currentSizeBytes, 1000);
      expect(cache.hasDiskEntry(urlA), isFalse);
      expect(cache.hasDiskEntry(urlC), isTrue);

      // Reopening a fresh instance on the same directory reuses persisted disk cache.
      cache.close();
      final reopened = ImageCacheService(
        fetcher: fake.call,
        maxSizeBytes: 5000,
      );
      await reopened.initialize(directoryOverride: tempDir);
      addTearDown(reopened.close);
      expect(reopened.currentSizeBytes, 1000);
      final persisted = await reopened.getImageBytes(urlC);
      expect(persisted, equals(bytesC));
      expect(fake.requestCountByUrl[urlC], 1);

      // Clear cache wipes files and stats.
      await reopened.clearCache();
      expect(reopened.currentSizeBytes, 0);
      expect(reopened.hasDiskEntry(urlC), isFalse);
    },
  );

  testWidgets(
    'PostMediaView reuses cached grid image without double-loading on matching resolution and shows cached placeholder when upgrading',
    (tester) async {
      const previewUrl = 'https://static1.e621.net/data/preview/99.webp';
      const sampleUrl = 'https://static1.e621.net/data/sample/99.jpg';

      const summary = PostSummary(
        id: 99,
        fileExt: 'png',
        width: 1200,
        height: 900,
        duration: null,
        previewUrl: 'https://static1.e621.net/data/preview/99.jpg',
        previewWebp: previewUrl,
        sampleUrl: sampleUrl,
        fileUrl: 'https://static1.e621.net/data/99.png',
        score: 12,
        favCount: 4,
        isFavorited: false,
        rating: 's',
      );

      // 1. Same resolution (sample == sample): placeholderUrl must be null (no second load).
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: Scaffold(
            body: PostMediaView(
              summary: summary,
              detail: null,
              resolution: ImageResolution.sample,
              gridResolution: ImageResolution.sample,
              isActive: true,
              canStartMinimizeDismiss: () => true,
              onMinimizeDismiss: () {},
              onDownload: () {},
              onOpenInBrowser: () {},
            ),
          ),
        ),
      );
      final sameResWidget = tester.widget<CachedPostImage>(
        find.byType(CachedPostImage),
      );
      expect(sameResWidget.url, sampleUrl);
      expect(sameResWidget.placeholderUrl, isNull);

      // 2. Different resolutions (grid=preview, viewer=sample): placeholderUrl is the grid's previewUrl.
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: Scaffold(
            body: PostMediaView(
              summary: summary,
              detail: null,
              resolution: ImageResolution.sample,
              gridResolution: ImageResolution.preview,
              isActive: true,
              canStartMinimizeDismiss: () => true,
              onMinimizeDismiss: () {},
              onDownload: () {},
              onOpenInBrowser: () {},
            ),
          ),
        ),
      );
      final upgradeWidget = tester.widget<CachedPostImage>(
        find.byType(CachedPostImage),
      );
      expect(upgradeWidget.url, sampleUrl);
      expect(upgradeWidget.placeholderUrl, previewUrl);
    },
  );

  testWidgets(
    'CachedPostImage renders cached grid placeholder while higher-res image is loading and swaps seamlessly when ready',
    (tester) async {
      const thumbUrl = 'https://static1.e621.net/data/preview/555.webp';
      const highResUrl = 'https://static1.e621.net/data/sample/555.jpg';
      final highResGate = Completer<void>();

      final fake = _FakeFetcher(
        payloadsByUrl: {thumbUrl: _kTinyPng, highResUrl: _kTinyPng},
        gatesByUrl: {highResUrl: highResGate},
      );
      final cache = ImageCacheService(fetcher: fake.call);
      final tempDir = Directory.systemTemp.createTempSync('e305_widget_cache_');
      addTearDown(() {
        cache.close();
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      // Pre-warm the thumbnail on disk just like the main search grid does.
      await tester.runAsync(() async {
        await cache.initialize(directoryOverride: tempDir);
        await cache.getImageBytes(thumbUrl);
      });
      expect(fake.requestCountByUrl[thumbUrl], 1);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CachedPostImage(
              url: highResUrl,
              placeholderUrl: thumbUrl,
              showProgressIndicator: true,
              cacheService: cache,
            ),
          ),
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();

      // While highResUrl is blocked, placeholder from main grid is rendered
      // with a top linear progress bar and without refetching thumbUrl.
      expect(
        find.byKey(const ValueKey('cached_post_image_placeholder')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('cached_post_image_progress_bar')),
        findsOneWidget,
      );
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(fake.requestCountByUrl[thumbUrl], 1);
      expect(fake.requestCountByUrl[highResUrl], 1);

      // Complete highResUrl download -> flush real disk I/O + Skia decode ->
      // placeholder & progress bar disappear.
      highResGate.complete();
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }

      expect(
        find.byKey(const ValueKey('cached_post_image_placeholder')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('cached_post_image_progress_bar')),
        findsNothing,
      );
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(cache.hasDiskEntry(highResUrl), isTrue);
    },
  );

  testWidgets(
    'SettingsSheet updates image cache limit presets, custom GB/MB dialog, and clears cache',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = SettingsRepository(prefs);
      await settings.load();

      final tempDir = Directory.systemTemp.createTempSync('e305_settings_cache_');
      final fake = _FakeFetcher(
        payloadsByUrl: {
          'https://static1.e621.net/data/1.png': Uint8List.fromList(
            List<int>.filled(2048, 7),
          ),
        },
      );
      final cache = ImageCacheService(fetcher: fake.call);
      await tester.runAsync(() async {
        await cache.initialize(directoryOverride: tempDir);
        await cache.getImageBytes('https://static1.e621.net/data/1.png');
      });
      addTearDown(() {
        cache.close();
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showSettingsSheet(
                  context: context,
                  settingsRepository: settings,
                  imageCacheService: cache,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings_category_media')));
      await tester.pumpAndSettle();

      // Select 5 GB preset.
      final fiveGbChip = find.byKey(const ValueKey('image_cache_limit_5120'));
      await tester.ensureVisible(fiveGbChip);
      await tester.tap(fiveGbChip);
      await tester.pumpAndSettle();
      expect(settings.settings.imageCacheMaxSizeMb, 5120);
      expect(cache.maxSizeBytes, 5120 * ImageCacheService.bytesPerMb);

      // Open Custom dialog and set 8 GB.
      final customChip = find.byKey(const ValueKey('image_cache_limit_custom'));
      await tester.ensureVisible(customChip);
      await tester.tap(customChip);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('custom_cache_unit_gb')));
      await tester.enterText(
        find.byKey(const ValueKey('custom_cache_limit_input')),
        '8',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(settings.settings.imageCacheMaxSizeMb, 8192);
      expect(cache.maxSizeBytes, 8192 * ImageCacheService.bytesPerMb);

      // Clear cache button resets disk cache bytes to 0.
      expect(cache.currentSizeBytes, 2048);
      final clearBtn = find.byKey(const ValueKey('image_cache_clear_button'));
      await tester.ensureVisible(clearBtn);
      await tester.pumpAndSettle();
      await tester.tap(clearBtn);
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(cache.currentSizeBytes, 0);
    },
  );

  test(
    'clearCache() while gated download is in-flight prevents ghost DB/disk entries and awaits pending initialize()',
    () async {
      final tempDir = Directory.systemTemp.createTempSync('e305_img_race_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      const url = 'https://static1.e621.net/data/sample/race.jpg';
      final gate = Completer<void>();
      final payload = Uint8List.fromList(List<int>.filled(2048, 9));
      final fake = _FakeFetcher(
        payloadsByUrl: {url: payload},
        gatesByUrl: {url: gate},
      );

      final cache = ImageCacheService(fetcher: fake.call, maxSizeBytes: 100000);
      // Call clearCache() immediately after initialize() starts (without awaiting initialize first).
      final initFuture = cache.initialize(directoryOverride: tempDir);
      await cache.clearCache();
      await initFuture;
      addTearDown(cache.close);

      // Start download, pause mid-fetch, then clearCache() before completing fetch.
      final downloadFuture = cache.getImageBytes(url);
      await Future<void>.delayed(Duration.zero);
      await cache.clearCache();
      gate.complete();

      final returned = await downloadFuture;
      expect(returned, equals(payload));
      expect(cache.currentSizeBytes, 0);
      expect(cache.cachedFileCount, 0);
      expect(cache.hasDiskEntry(url), isFalse);

      final cacheSubdir = Directory('${tempDir.path}/e305_image_cache');
      final remainingFiles = cacheSubdir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.img') || f.path.endsWith('.tmp'))
          .toList();
      expect(remainingFiles, isEmpty);

      final db = sqlite3.open('${cacheSubdir.path}/cache_index.db');
      addTearDown(db.dispose);
      final rows = db.select('SELECT COUNT(*) AS c FROM cached_images');
      expect(rows.single['c'], 0);
    },
  );

  test(
    'ImageCacheService batch eviction enforces LRU order across >40 entries and close() during in-flight fetch never throws',
    () async {
      final tempDir = Directory.systemTemp.createTempSync('e305_img_batch_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final payloads = <String, Uint8List>{};
      for (var i = 0; i < 60; i++) {
        payloads['https://static1.e621.net/data/sample/$i.jpg'] =
            Uint8List.fromList(List<int>.filled(100, i + 1));
      }
      final fake = _FakeFetcher(payloadsByUrl: payloads);
      // Allow 6000B initially, then shrink to 1000B to evict 50 entries in batch.
      final cache = ImageCacheService(fetcher: fake.call, maxSizeBytes: 10000);
      await cache.initialize(directoryOverride: tempDir);
      addTearDown(cache.close);

      for (var i = 0; i < 60; i++) {
        await cache.getImageBytes('https://static1.e621.net/data/sample/$i.jpg');
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      expect(cache.cachedFileCount, 60);
      expect(cache.currentSizeBytes, 6000);

      await cache.setMaxSizeBytes(1000);
      expect(cache.currentSizeBytes, lessThanOrEqualTo(1000));
      expect(cache.cachedFileCount, 10);
      // Oldest 50 evicted, newest 10 retained.
      expect(
        cache.hasDiskEntry('https://static1.e621.net/data/sample/0.jpg'),
        isFalse,
      );
      expect(
        cache.hasDiskEntry('https://static1.e621.net/data/sample/59.jpg'),
        isTrue,
      );

      final cacheSubdir = Directory('${tempDir.path}/e305_image_cache');
      final diskImgCount = cacheSubdir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.img'))
          .length;
      expect(diskImgCount, 10);

      // Calling close() while a gated fetch is in-flight completes cleanly without SQLite/StateError crashes.
      const gatedUrl = 'https://static1.e621.net/data/sample/late.jpg';
      final lateGate = Completer<void>();
      final lateFake = _FakeFetcher(
        payloadsByUrl: {gatedUrl: _kTinyPng},
        gatesByUrl: {gatedUrl: lateGate},
      );
      final closingCache = ImageCacheService(
        fetcher: lateFake.call,
        maxSizeBytes: 10000,
      );
      await closingCache.initialize(directoryOverride: tempDir);
      final lateFuture = closingCache.getImageBytes(gatedUrl);
      await Future<void>.delayed(Duration.zero);
      closingCache.close();
      lateGate.complete();
      expect(await lateFuture, equals(_kTinyPng));
    },
  );

  test(
    'ImageCacheService loads index asynchronously via Isolate.run across restart and flushes access updates asynchronously',
    () async {
      final tempDir = Directory.systemTemp.createTempSync('e305_img_async_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      const url1 = 'https://static1.e621.net/data/sample/async1.jpg';
      const url2 = 'https://static1.e621.net/data/sample/async2.jpg';
      final fake = _FakeFetcher(
        payloadsByUrl: {
          url1: Uint8List.fromList(List<int>.filled(128, 1)),
          url2: Uint8List.fromList(List<int>.filled(256, 2)),
        },
      );

      final cache1 = ImageCacheService(fetcher: fake.call, maxSizeBytes: 10000);
      await cache1.initialize(directoryOverride: tempDir);
      await cache1.getImageBytes(url1);
      await cache1.getImageBytes(url2);

      final dbPath = '${tempDir.path}/e305_image_cache/cache_index.db';
      final beforeDb = sqlite3.open(dbPath, mode: OpenMode.readOnly);
      final initialTs =
          beforeDb
                  .select(
                    'SELECT last_accessed_ms FROM cached_images WHERE cache_key = ?',
                    [ImageCacheService.cacheKeyForUrl(url1)],
                  )
                  .single['last_accessed_ms']
              as int;
      beforeDb.dispose();

      // Re-read url1 after a small delay to queue a pending access timestamp update.
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await cache1.getImageBytes(url1);
      await cache1.flushAccessUpdatesForTesting();
      cache1.close();

      final afterDb = sqlite3.open(dbPath, mode: OpenMode.readOnly);
      final updatedTs =
          afterDb
                  .select(
                    'SELECT last_accessed_ms FROM cached_images WHERE cache_key = ?',
                    [ImageCacheService.cacheKeyForUrl(url1)],
                  )
                  .single['last_accessed_ms']
              as int;
      afterDb.dispose();
      expect(updatedTs, greaterThan(initialTs));

      // Re-initialize a fresh instance from disk -> loads index asynchronously via Isolate.run.
      final cache2 = ImageCacheService(fetcher: fake.call, maxSizeBytes: 10000);
      await cache2.initialize(directoryOverride: tempDir);
      addTearDown(cache2.close);
      expect(cache2.cachedFileCount, 2);
      expect(cache2.currentSizeBytes, 384);
      expect(cache2.hasDiskEntry(url1), isTrue);
      expect(cache2.hasDiskEntry(url2), isTrue);
    },
  );

  group('ImageCacheService priority-aware download scheduler', () {
    test(
      'high-priority visible fetches run immediately ahead of queued low-priority preloads and pause new low dispatches while active',
      () async {
        const low1 = 'https://static1.e621.net/data/preview/low1.jpg';
        const low2 = 'https://static1.e621.net/data/preview/low2.jpg';
        const low3 = 'https://static1.e621.net/data/preview/low3.jpg';
        const high1 = 'https://static1.e621.net/data/sample/high1.jpg';
        const high2 = 'https://static1.e621.net/data/sample/high2.jpg';

        final startedOrder = <String>[];
        final gates = <String, Completer<void>>{
          low1: Completer<void>(),
          low2: Completer<void>(),
          low3: Completer<void>(),
          high1: Completer<void>(),
          high2: Completer<void>(),
        };

        final cache = ImageCacheService(
          maxHighPriorityConcurrency: 2,
          maxLowPriorityConcurrency: 1,
          fetcher: (url, headers, onProgress) async {
            startedOrder.add(url);
            await gates[url]!.future;
            return _kTinyPng;
          },
        );
        addTearDown(cache.dispose);

        // Enqueue 3 low-priority preloads: low1 starts (1 slot), low2 & low3 queue.
        final fLow1 = cache.getImageBytes(low1, priority: ImageFetchPriority.low);
        final fLow2 = cache.getImageBytes(low2, priority: ImageFetchPriority.low);
        final fLow3 = cache.getImageBytes(low3, priority: ImageFetchPriority.low);
        await Future<void>.delayed(Duration.zero);

        expect(startedOrder, [low1]);
        expect(cache.debugActiveLowCount, 1);
        expect(cache.debugQueuedLowCount, 2);

        // Two visible high-priority images arrive: they start IMMEDIATELY
        // without waiting for low1, using dedicated high-priority slots.
        final fHigh1 = cache.getImageBytes(
          high1,
          priority: ImageFetchPriority.high,
        );
        final fHigh2 = cache.getImageBytes(
          high2,
          priority: ImageFetchPriority.high,
        );
        await Future<void>.delayed(Duration.zero);

        expect(startedOrder, [low1, high1, high2]);
        expect(cache.debugActiveHighCount, 2);

        // Finishing low1 while high1 & high2 are still active MUST NOT dispatch
        // low2 or low3 yet (low-priority dispatching stays paused!).
        gates[low1]!.complete();
        await fLow1;
        await Future<void>.delayed(Duration.zero);

        expect(startedOrder, [low1, high1, high2]);
        expect(cache.debugActiveLowCount, 0);
        expect(cache.debugQueuedLowCount, 2);

        // Finish high1 (high2 still active) -> low preloads stay paused.
        gates[high1]!.complete();
        await fHigh1;
        await Future<void>.delayed(Duration.zero);
        expect(startedOrder, [low1, high1, high2]);

        // Finish high2 -> high queue & active count reach 0 -> low2 resumes!
        gates[high2]!.complete();
        await fHigh2;
        await Future<void>.delayed(Duration.zero);
        expect(startedOrder, [low1, high1, high2, low2]);
        expect(cache.debugActiveLowCount, 1);
        expect(cache.debugQueuedLowCount, 1);

        gates[low2]!.complete();
        await fLow2;
        await Future<void>.delayed(Duration.zero);
        expect(startedOrder, [low1, high1, high2, low2, low3]);

        gates[low3]!.complete();
        await fLow3;
        expect(cache.debugActiveHighCount, 0);
        expect(cache.debugActiveLowCount, 0);
        expect(cache.debugQueuedHighCount, 0);
        expect(cache.debugQueuedLowCount, 0);
      },
    );

    test(
      'requesting a queued low-priority URL at high priority promotes it immediately and deduplicates the fetch',
      () async {
        const low1 = 'https://static1.e621.net/data/preview/p_low1.jpg';
        const low2 = 'https://static1.e621.net/data/preview/p_low2.jpg';
        const promotedUrl =
            'https://static1.e621.net/data/preview/p_promoted.jpg';

        final startedOrder = <String>[];
        final requestCounts = <String, int>{};
        final gates = <String, Completer<void>>{
          low1: Completer<void>(),
          low2: Completer<void>(),
          promotedUrl: Completer<void>(),
        };

        final cache = ImageCacheService(
          maxHighPriorityConcurrency: 2,
          maxLowPriorityConcurrency: 1,
          fetcher: (url, headers, onProgress) async {
            startedOrder.add(url);
            requestCounts[url] = (requestCounts[url] ?? 0) + 1;
            await gates[url]!.future;
            return _kTinyPng;
          },
        );
        addTearDown(cache.dispose);

        // low1 occupies the single low slot; low2 and promotedUrl are queued behind it.
        final fLow1 = cache.getImageBytes(low1, priority: ImageFetchPriority.low);
        final fLow2 = cache.getImageBytes(low2, priority: ImageFetchPriority.low);
        final fLowPromoted = cache.getImageBytes(
          promotedUrl,
          priority: ImageFetchPriority.low,
        );
        await Future<void>.delayed(Duration.zero);

        expect(startedOrder, [low1]);
        expect(cache.debugQueuedLowCount, 2);

        // User scrolls / swipes onto promotedUrl -> high-priority request promotes
        // it out of _lowQueue and dispatches it immediately ahead of low2!
        final fHighPromoted = cache.getImageBytes(
          promotedUrl,
          priority: ImageFetchPriority.high,
        );
        await Future<void>.delayed(Duration.zero);

        expect(startedOrder, [low1, promotedUrl]);
        expect(cache.debugActiveHighCount, 1);
        expect(cache.debugQueuedLowCount, 1);

        gates[promotedUrl]!.complete();
        final results = await Future.wait([fLowPromoted, fHighPromoted]);
        expect(results[0], equals(_kTinyPng));
        expect(results[1], equals(_kTinyPng));
        expect(requestCounts[promotedUrl], 1);

        // Complete remaining low-priority fetches cleanly.
        gates[low1]!.complete();
        await fLow1;
        await Future<void>.delayed(Duration.zero);
        expect(startedOrder, [low1, promotedUrl, low2]);
        gates[low2]!.complete();
        await fLow2;
      },
    );

    test(
      'CachedPostImageProvider preserves identical ImageCache keys across priorities and promotes queued low URLs via obtainKey',
      () async {
        const low1 = 'https://static1.e621.net/data/sample/key_low1.jpg';
        const target = 'https://static1.e621.net/data/sample/key_target.jpg';

        final started = <String>[];
        final gates = <String, Completer<void>>{
          low1: Completer<void>(),
          target: Completer<void>(),
        };

        final cache = ImageCacheService(
          maxHighPriorityConcurrency: 2,
          maxLowPriorityConcurrency: 1,
          fetcher: (url, headers, onProgress) async {
            started.add(url);
            await gates[url]!.future;
            return _kTinyPng;
          },
        );
        addTearDown(cache.dispose);

        final lowProvider = CachedPostImageProvider(
          target,
          cacheService: cache,
          priority: ImageFetchPriority.low,
        );
        final highProvider = CachedPostImageProvider(
          target,
          cacheService: cache,
          priority: ImageFetchPriority.high,
        );

        // Identical Flutter ImageCache keys regardless of priority.
        expect(lowProvider == highProvider, isTrue);
        expect(lowProvider.hashCode, equals(highProvider.hashCode));

        // Queue target behind low1 at low priority.
        final f1 = cache.getImageBytes(low1, priority: ImageFetchPriority.low);
        final f2 = cache.getImageBytes(
          target,
          priority: ImageFetchPriority.low,
        );
        await Future<void>.delayed(Duration.zero);
        expect(started, [low1]);

        // Resolving highProvider promotes target immediately even if ImageCache
        // already holds an in-flight stream from lowProvider!
        await highProvider.obtainKey(ImageConfiguration.empty);
        await Future<void>.delayed(Duration.zero);
        expect(started, [low1, target]);

        gates[target]!.complete();
        gates[low1]!.complete();
        await Future.wait([f1, f2]);
      },
    );

    test(
      'preloadUrls runs at low priority and skips cancelled queued items without dropping promoted high-priority URLs',
      () async {
        const activeHigh = 'https://static1.e621.net/data/sample/vis.jpg';
        const preA = 'https://static1.e621.net/data/preview/pre_a.jpg';
        const preB = 'https://static1.e621.net/data/preview/pre_b.jpg';

        final started = <String>[];
        final gates = <String, Completer<void>>{
          activeHigh: Completer<void>(),
          preA: Completer<void>(),
          preB: Completer<void>(),
        };

        final cache = ImageCacheService(
          maxHighPriorityConcurrency: 2,
          maxLowPriorityConcurrency: 2,
          fetcher: (url, headers, onProgress) async {
            started.add(url);
            await gates[url]!.future;
            return _kTinyPng;
          },
        );
        addTearDown(cache.dispose);

        // Start a visible high-priority download first.
        final fHigh = cache.getImageBytes(
          activeHigh,
          priority: ImageFetchPriority.high,
        );
        await Future<void>.delayed(Duration.zero);
        expect(started, [activeHigh]);

        // Launch preloadUrls while activeHigh is downloading -> stays queued.
        var cancelled = false;
        final preloadFuture = cache.preloadUrls(
          const [preA, preB],
          maxConcurrency: 2,
          isCancelled: () => cancelled,
        );
        await Future<void>.delayed(Duration.zero);
        expect(started, [activeHigh]);
        expect(cache.debugQueuedLowCount, 2);

        // Promote preA to high (visible on screen) and cancel preload batch.
        final fPromotedA = cache.getImageBytes(
          preA,
          priority: ImageFetchPriority.high,
        );
        cancelled = true;
        await Future<void>.delayed(Duration.zero);

        // preA dispatched immediately at high priority; preB stays queued.
        expect(started, [activeHigh, preA]);

        gates[activeHigh]!.complete();
        gates[preA]!.complete();
        await Future.wait([fHigh, fPromotedA, preloadFuture]);

        // Cancelled preB was never fetched from the network!
        expect(started, [activeHigh, preA]);
      },
    );
  });
}
