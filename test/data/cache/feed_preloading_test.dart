import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/cache/image_cache_service.dart';
import 'package:e305/data/network/network_status_service.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/post_viewer/post_viewer_controller.dart';
import 'package:e305/ui/search/search_controller.dart';
import 'package:e305/ui/settings/settings_sheet.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/cached_post_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _PageStubAdapter implements HttpClientAdapter {
  _PageStubAdapter(this.pagesByParam);

  final Map<String, String> pagesByParam;
  final List<String> requestedPageParams = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final pageParam = options.queryParameters['page']?.toString() ?? '1';
    requestedPageParams.add(pageParam);
    final body = pagesByParam[pageParam] ?? '[]';
    return ResponseBody.fromString(
      body,
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _FakeImageFetcher {
  _FakeImageFetcher({
    this.failingUrls = const {},
    this.gatesByUrl = const {},
  });

  final Set<String> failingUrls;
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

    if (failingUrls.contains(url)) {
      throw HttpException('404', uri: Uri.parse(url));
    }

    final payload = Uint8List.fromList(utf8.encode('img:$url'));
    onProgress?.call(payload.length, payload.length);
    return payload;
  }
}

String _postJson(int id) => jsonEncode({
  'id': id,
  'file_ext': 'png',
  'width': 1200,
  'height': 800,
  'duration': null,
  'preview_url': 'https://static1.e926.net/preview/$id.jpg',
  'preview_webp': 'https://static1.e926.net/preview/$id.webp',
  'sample_url': 'https://static1.e926.net/sample/$id.jpg',
  'file_url': 'https://static1.e926.net/full/$id.png',
  'score': 10,
  'fav_count': 2,
  'is_favorited': false,
  'rating': 's',
});

Future<void> _waitUntil(
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting for condition');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  test(
    'ImageCacheService.preloadUrls skips cached entries, ignores broken URLs, reports progress, and respects cancellation',
    () async {
      final tempDir = Directory.systemTemp.createTempSync('e305_preload_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      const url1 = 'https://static1.e926.net/preview/1.webp';
      const urlBroken = 'https://static1.e926.net/preview/broken.webp';
      const url2 = 'https://static1.e926.net/preview/2.webp';
      const url3 = 'https://static1.e926.net/preview/3.webp';

      final fake = _FakeImageFetcher(failingUrls: {urlBroken});
      final cache = ImageCacheService(fetcher: fake.call);
      await cache.initialize(directoryOverride: tempDir);
      addTearDown(cache.close);

      // Warm url1 beforehand so preloadUrls skips hitting the network for it.
      await cache.getImageBytes(url1);
      expect(fake.requestCountByUrl[url1], 1);

      final progressSteps = <(int, int)>[];
      await cache.preloadUrls(
        [url1, urlBroken, url2, url2], // duplicates deduplicated
        onProgress: (done, total) => progressSteps.add((done, total)),
      );

      expect(fake.requestCountByUrl[url1], 1);
      expect(fake.requestCountByUrl[urlBroken], 1);
      expect(fake.requestCountByUrl[url2], 1);
      expect(cache.hasDiskEntry(url1), isTrue);
      expect(cache.hasDiskEntry(urlBroken), isFalse);
      expect(cache.hasDiskEntry(url2), isTrue);
      expect(progressSteps.last, (3, 3));

      // Cancelled preload does not fetch uncached URLs.
      await cache.preloadUrls(
        [url3],
        isCancelled: () => true,
      );
      expect(fake.requestCountByUrl[url3], isNull);
      expect(cache.hasDiskEntry(url3), isFalse);
    },
  );

  test(
    'PostSearchController opens page 1 immediately without blocking, preloads top images before lower waves, and prefetches next 3 pages',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      await accounts.load();
      await accounts.saveAndActivate(host: 'e926.net');

      final tempDir = Directory.systemTemp.createTempSync('e305_feed_pre_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      // 14 posts on page 1 (> preloadWaveSize=12): top wave is ids 514..503,
      // second wave is ids 502..501. Gate the very first top image so we can
      // verify loadInitial() completes immediately AND lower waves wait for the
      // top wave to finish first.
      final topImageGate = Completer<void>();
      final fakeImages = _FakeImageFetcher(
        gatesByUrl: {'https://static1.e926.net/preview/514.webp': topImageGate},
      );
      final cache = ImageCacheService(fetcher: fakeImages.call);
      await cache.initialize(directoryOverride: tempDir);
      addTearDown(cache.close);

      final page1Posts = [
        for (var id = 514; id >= 501; id--) _postJson(id),
      ].join(', ');
      final stub = _PageStubAdapter({
        '1': '[$page1Posts]',
        'b501': '[${_postJson(400)}]',
        'b400': '[${_postJson(300)}]',
        'b300': '[${_postJson(200)}]',
        'b200': '[${_postJson(100)}]',
        'b100': '[]',
      });
      final api = E621ApiClient(
        dio: Dio()..httpClientAdapter = stub,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        retryDelay: Duration.zero,
      );

      final warmedWaves = <List<String>>[];
      final controller = PostSearchController(
        accountRepository: accounts,
        apiClient: api,
        imageCacheService: cache,
        resolveGridResolution: () => ImageResolution.preview,
        shouldPreload: () => true,
        warmMemoryCache: (urls, isCancelled) async {
          if (!isCancelled()) {
            warmedWaves.add(List<String>.of(urls));
          }
        },
        prefetchPageCount: 3,
        autocompleteDebounce: Duration.zero,
      );
      addTearDown(controller.dispose);

      // loadInitial completes immediately once page 1 JSON arrives — no
      // blocking preload gate even while top images are still downloading.
      await controller.loadInitial();
      expect(controller.isLoading, isFalse);
      expect(controller.posts.length, 14);
      expect(controller.posts.first.id, 514);

      // Top wave images (513..503) load immediately while 514 is gated;
      // lower wave (502, 501) has NOT started competing with the top wave yet.
      await _waitUntil(
        () => cache.hasDiskEntry('https://static1.e926.net/preview/503.webp'),
      );
      expect(cache.hasDiskEntry('https://static1.e926.net/preview/502.webp'), isFalse);
      expect(cache.hasDiskEntry('https://static1.e926.net/preview/501.webp'), isFalse);

      // Release top wave -> top wave warms RAM, then wave 2 (502..501) loads &
      // warms RAM, then next 3 lookahead pages (b501, b400, b300) cache to disk.
      topImageGate.complete();

      await _waitUntil(
        () => cache.hasDiskEntry('https://static1.e926.net/preview/200.webp'),
      );
      expect(warmedWaves.length, 2);
      expect(warmedWaves[0].length, PostSearchController.preloadWaveSize);
      expect(warmedWaves[0].first, 'https://static1.e926.net/preview/514.webp');
      expect(warmedWaves[1], [
        'https://static1.e926.net/preview/502.webp',
        'https://static1.e926.net/preview/501.webp',
      ]);

      expect(stub.requestedPageParams, ['1', 'b501', 'b400', 'b300']);
      expect(cache.hasDiskEntry('https://static1.e926.net/preview/400.webp'), isTrue);
      expect(cache.hasDiskEntry('https://static1.e926.net/preview/300.webp'), isTrue);
      expect(cache.hasDiskEntry('https://static1.e926.net/preview/200.webp'), isTrue);
      expect(cache.hasDiskEntry('https://static1.e926.net/preview/100.webp'), isFalse);

      // Advancing to page 2 serves page 2 instantly from _pageCache and slides
      // the 3-page lookahead window to prefetch page 5 (b200).
      await controller.nextPage();
      expect(controller.currentPage, 2);
      expect(controller.posts.map((p) => p.id), [400]);

      await _waitUntil(
        () => cache.hasDiskEntry('https://static1.e926.net/preview/100.webp'),
      );
      expect(stub.requestedPageParams, ['1', 'b501', 'b400', 'b300', 'b200']);
    },
  );

  test(
    'mobile data opt-in controls seamless preloading and resolution',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      await accounts.load();
      await accounts.saveAndActivate(host: 'e926.net');
      final settings = SettingsRepository(prefs);
      await settings.load();
      await settings.setMobileGridResolution(ImageResolution.sample);

      final network = NetworkStatusService(
        initialType: NetworkConnectionType.mobile,
      );

      final tempDir = Directory.systemTemp.createTempSync('e305_mobile_pre_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final fakeImages = _FakeImageFetcher();
      final cache = ImageCacheService(fetcher: fakeImages.call);
      await cache.initialize(directoryOverride: tempDir);
      addTearDown(cache.close);

      final stub = _PageStubAdapter({
        '1': '[${_postJson(700)}]',
        'b700': '[${_postJson(600)}]',
        'b600': '[]',
      });
      final api = E621ApiClient(
        dio: Dio()..httpClientAdapter = stub,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        retryDelay: Duration.zero,
      );

      final controller = PostSearchController(
        accountRepository: accounts,
        apiClient: api,
        imageCacheService: cache,
        resolveGridResolution: () => settings.settings.effectiveGridResolution(
          isMobileData: network.isMobileData,
        ),
        shouldPreload: () => settings.settings.shouldPreloadImages(
          isMobileData: network.isMobileData,
        ),
        prefetchPageCount: 3,
        autocompleteDebounce: Duration.zero,
      );
      addTearDown(controller.dispose);

      // On mobile data with preloadImagesOnMobileData == false (default):
      // only page 1 JSON is fetched, no background image preloading occurs.
      await controller.loadInitial();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(stub.requestedPageParams, ['1']);
      expect(fakeImages.requestCountByUrl, isEmpty);

      // User enables "Preload on mobile data" -> controller resumes preloading
      // using the mobile grid resolution (sample).
      await settings.setPreloadImagesOnMobileData(true);
      controller.onPreloadPolicyChanged();

      await _waitUntil(
        () => cache.hasDiskEntry('https://static1.e926.net/sample/600.jpg'),
      );
      expect(cache.hasDiskEntry('https://static1.e926.net/sample/700.jpg'), isTrue);
      expect(cache.hasDiskEntry('https://static1.e926.net/sample/600.jpg'), isTrue);
      expect(cache.hasDiskEntry('https://static1.e926.net/preview/700.webp'), isFalse);
    },
  );

  testWidgets(
    'SettingsSheet separates Wi-Fi and Mobile data image resolutions and preload toggles',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = SettingsRepository(prefs);
      await settings.load();

      final network = NetworkStatusService(
        initialType: NetworkConnectionType.wifi,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showSettingsSheet(
                  context: context,
                  settingsRepository: settings,
                  networkStatusService: network,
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

      // Default tab is Wi-Fi (active). Change Wi-Fi grid to Sample, viewer to Full.
      final wifiGridSample = find.byKey(
        const ValueKey('grid_resolution_sample'),
      );
      await tester.ensureVisible(wifiGridSample);
      await tester.tap(wifiGridSample);
      await tester.pumpAndSettle();

      final wifiViewerFull = find.byKey(
        const ValueKey('viewer_resolution_full'),
      );
      await tester.ensureVisible(wifiViewerFull);
      await tester.tap(wifiViewerFull);
      await tester.pumpAndSettle();

      expect(settings.settings.gridResolution, ImageResolution.sample);
      expect(settings.settings.viewerResolution, ImageResolution.full);
      expect(settings.settings.mobileGridResolution, ImageResolution.preview);
      expect(settings.settings.mobileViewerResolution, ImageResolution.sample);

      // Switch to Mobile data tab.
      final mobileTab = find.byKey(const ValueKey('image_loading_tab_mobile'));
      await tester.ensureVisible(mobileTab);
      await tester.tap(mobileTab);
      await tester.pumpAndSettle();

      // Set mobile viewer resolution to Preview and enable preloading on mobile data.
      final mobileViewerPreview = find.byKey(
        const ValueKey('mobile_viewer_resolution_preview'),
      );
      await tester.ensureVisible(mobileViewerPreview);
      await tester.tap(mobileViewerPreview);
      await tester.pumpAndSettle();

      final mobilePreloadSwitch = find.byKey(
        const ValueKey('preload_mobile_data_switch'),
      );
      await tester.ensureVisible(mobilePreloadSwitch);
      await tester.tap(mobilePreloadSwitch);
      await tester.pumpAndSettle();

      expect(settings.settings.mobileGridResolution, ImageResolution.preview);
      expect(settings.settings.mobileViewerResolution, ImageResolution.preview);
      expect(settings.settings.preloadImagesOnMobileData, isTrue);
      // Wi-Fi settings remain untouched.
      expect(settings.settings.gridResolution, ImageResolution.sample);
      expect(settings.settings.viewerResolution, ImageResolution.full);
      expect(settings.settings.preloadImagesOnWifi, isTrue);

      // Enabling "Preload post viewer resolution" shows the disk cache warning.
      expect(
        find.byKey(const ValueKey('preload_viewer_cache_warning')),
        findsNothing,
      );
      final mobileViewerPreloadSwitch = find.byKey(
        const ValueKey('preload_viewer_mobile_switch'),
      );
      await tester.ensureVisible(mobileViewerPreloadSwitch);
      await tester.tap(mobileViewerPreloadSwitch);
      await tester.pumpAndSettle();
      expect(settings.settings.preloadViewerResolutionOnMobileData, isTrue);
      expect(
        find.byKey(const ValueKey('preload_viewer_cache_warning')),
        findsOneWidget,
      );
    },
  );

  test(
    'computeGridDecodeWidth skips preview and quantizes sample/full tile widths safely',
    () {
      expect(
        computeGridDecodeWidth(
          resolution: ImageResolution.preview,
          viewportWidth: 400,
          columns: 2,
          devicePixelRatio: 3.0,
        ),
        isNull,
      );
      // 400 / 2 * 3.0 = 600 -> next 64px bucket = 640
      expect(
        computeGridDecodeWidth(
          resolution: ImageResolution.sample,
          viewportWidth: 400,
          columns: 2,
          devicePixelRatio: 3.0,
        ),
        640,
      );
      // 1-column high-DPI phone clamps safely at 1440px (multiple of 64 = 1472? wait: 1440/64 = 22.5 -> 1472)
      final singleCol = computeGridDecodeWidth(
        resolution: ImageResolution.full,
        viewportWidth: 800,
        columns: 1,
        devicePixelRatio: 3.0,
      );
      expect(singleCol, isNotNull);
      expect(singleCol!, lessThanOrEqualTo(1472));
      expect(singleCol, greaterThanOrEqualTo(1440));
    },
  );

  test(
    'PostSearchController warms memory cache for active page only and preloads post viewer resolution when enabled',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      await accounts.load();
      await accounts.saveAndActivate(host: 'e926.net');

      final tempDir = Directory.systemTemp.createTempSync('e305_viewer_pre_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final fakeImages = _FakeImageFetcher();
      final cache = ImageCacheService(fetcher: fakeImages.call);
      await cache.initialize(directoryOverride: tempDir);
      addTearDown(cache.close);

      final videoPost = jsonEncode({
        'id': 801,
        'file_ext': 'webm',
        'width': 1280,
        'height': 720,
        'duration': 5.0,
        'preview_url': 'https://static1.e926.net/preview/801.jpg',
        'preview_webp': 'https://static1.e926.net/preview/801.webp',
        'sample_url': 'https://static1.e926.net/sample/801.jpg',
        'file_url': 'https://static1.e926.net/full/801.webm',
        'score': 5,
        'fav_count': 1,
        'is_favorited': false,
        'rating': 's',
      });
      final stub = _PageStubAdapter({
        '1': '[${_postJson(802)}, $videoPost]',
        'b801': '[${_postJson(701)}]',
        'b701': '[]',
      });
      final api = E621ApiClient(
        dio: Dio()..httpClientAdapter = stub,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        retryDelay: Duration.zero,
      );

      final memoryWarmedBatches = <List<String>>[];
      final controller = PostSearchController(
        accountRepository: accounts,
        apiClient: api,
        imageCacheService: cache,
        resolveGridResolution: () => ImageResolution.preview,
        resolveViewerResolution: () => ImageResolution.full,
        shouldPreload: () => true,
        shouldPreloadViewerImages: () => true,
        warmMemoryCache: (urls, isCancelled) async {
          if (!isCancelled()) {
            memoryWarmedBatches.add(List<String>.of(urls));
          }
        },
        prefetchPageCount: 3,
        autocompleteDebounce: Duration.zero,
      );
      addTearDown(controller.dispose);

      await controller.loadInitial();
      await _waitUntil(
        () => cache.hasDiskEntry('https://static1.e926.net/full/701.png'),
      );

      // Grid thumbnails and full viewer images for page 1 + page 2 are cached,
      // while the video post's .webm stream is never downloaded into image cache.
      expect(cache.hasDiskEntry('https://static1.e926.net/preview/802.webp'), isTrue);
      expect(cache.hasDiskEntry('https://static1.e926.net/full/802.png'), isTrue);
      expect(cache.hasDiskEntry('https://static1.e926.net/preview/701.webp'), isTrue);
      expect(cache.hasDiskEntry('https://static1.e926.net/full/701.png'), isTrue);
      expect(cache.hasDiskEntry('https://static1.e926.net/full/801.webm'), isFalse);

      // Memory cache warming only runs on active page 1 (NOT lookahead page 2).
      final allWarmed = memoryWarmedBatches.expand((b) => b).toSet();
      expect(allWarmed, contains('https://static1.e926.net/preview/802.webp'));
      expect(allWarmed, isNot(contains('https://static1.e926.net/preview/701.webp')));
    },
  );

  test(
    'PostViewerController reuses preloaded mode=extended PostDetail with zero extra detail API calls',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      await accounts.load();
      await accounts.saveAndActivate(host: 'e926.net');

      final requestedUrls = <String>[];
      final stub = _PageStubAdapter({});
      final dio = Dio()
        ..httpClientAdapter = stub
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              requestedUrls.add(options.uri.toString());
              handler.next(options);
            },
          ),
        );
      final api = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        retryDelay: Duration.zero,
      );

      final summary = PostSummary.fromJson({
        'id': 9001,
        'rating': 's',
        'uploader_id': 77,
        'uploader_name': 'PreloadedUploader',
        'description': 'Instant metadata',
        'sources': ['https://example.com/9001'],
        'files': {
          'meta': {'ext': 'png', 'size': 4096},
          'original': {
            'width': 1000,
            'height': 1000,
            'url': 'https://static1.e926.net/data/9001.png',
          },
          'preview': {'webp': 'https://static1.e926.net/p/9001.webp'},
          'sample': {'jpg': 'https://static1.e926.net/s/9001.jpg'},
        },
        'stats': {
          'score': {'up': 15, 'down': -1, 'total': 14},
          'fav_count': 8,
          'is_favorited': true,
          'vote': 1,
        },
        'tags': {
          'artist': ['instant_artist'],
          'species': ['fox'],
        },
      });
      expect(summary.preloadedDetail, isNotNull);

      final viewerController = PostViewerController(
        initialPosts: [summary],
        initialIndex: 0,
        accountRepository: accounts,
        apiClient: api,
      );
      addTearDown(viewerController.dispose);

      // Available immediately before even calling loadPost().
      expect(viewerController.detailFor(9001), isNotNull);
      expect(viewerController.detailFor(9001)!.artists, ['instant_artist']);
      expect(
        viewerController.detailFor(9001)!.tagsByCategory[PostTagCategory.species],
        ['fox'],
      );
      expect(viewerController.uploaderNameFor(9001), 'PreloadedUploader');
      expect(viewerController.ourVoteFor(9001), 1);

      // Calling loadPost does NOT fire GET /posts/9001.json.
      await viewerController.loadPost(9001);
      expect(requestedUrls, isEmpty);
    },
  );
}
