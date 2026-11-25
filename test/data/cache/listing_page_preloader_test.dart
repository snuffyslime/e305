import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/cache/listing_page_preloader.dart';
import 'package:e305/data/network/network_status_service.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/search/search_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubNetworkStatus extends NetworkStatusService {
  _StubNetworkStatus(this._type) : super(initialType: _type);

  NetworkConnectionType _type;

  @override
  NetworkConnectionType get connectionType => _type;

  @override
  bool get isMobileData => _type == NetworkConnectionType.mobile;

  @override
  bool get isWifi => _type == NetworkConnectionType.wifi;

  @override
  bool get isOffline => _type == NetworkConnectionType.offline;

  void setType(NetworkConnectionType type) {
    _type = type;
    notifyListeners();
  }
}

class _StubFeedApi extends E621ApiClient {
  _StubFeedApi()
    : super(rateLimiter: ApiRateLimiter(minInterval: Duration.zero));

  final List<({String tags, String page})> requestedPosts = [];
  final List<String> requestedFavoritePages = [];
  List<PostSummary> Function(String tags, String page)? onFetchPosts;
  List<PostSummary> Function(String page)? onFetchFavorites;

  @override
  Future<List<PostSummary>> fetchPosts({
    required SiteAccount account,
    String tags = '',
    String page = '1',
    int limit = 40,
    bool lowDataThumbnailMode = false,
    CancelToken? cancelToken,
  }) async {
    requestedPosts.add((tags: tags, page: page));
    return onFetchPosts?.call(tags, page) ?? const [];
  }

  @override
  Future<List<PostSummary>> fetchFavorites({
    required SiteAccount account,
    String page = '1',
    int limit = 40,
    bool lowDataThumbnailMode = false,
    CancelToken? cancelToken,
  }) async {
    requestedFavoritePages.add(page);
    return onFetchFavorites?.call(page) ?? const [];
  }
}

PostSummary _post(int id, {bool isPending = false}) => PostSummary(
  id: id,
  fileExt: 'png',
  width: 600,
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
  isPending: isPending,
);

void main() {
  test(
    'ListingPagePreloader honors Wi-Fi/Mobile settings, prefetches next 3 pages, and clears on scope change',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = SettingsRepository(prefs);
      await settings.load();

      final network = _StubNetworkStatus(NetworkConnectionType.wifi);
      final preloader = ListingPagePreloader<List<int>>(
        settingsRepository: settings,
        networkStatusService: network,
        enabled: true,
      );

      final fetchedPages = <int>[];
      preloader.schedulePrefetch(
        currentPage: 1,
        scopeKey: 'scope_a',
        hasNextPage: true,
        fetchPage: (targetPage, _) async {
          fetchedPages.add(targetPage);
          return PrefetchedPageResult<List<int>>(
            data: [targetPage * 10],
            hasNextPage: targetPage < 5,
          );
        },
      );

      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(fetchedPages, [2, 3, 4]);
      expect(preloader.getCached(2, scopeKey: 'scope_a')?.data, [20]);
      expect(preloader.getCached(3, scopeKey: 'scope_a')?.data, [30]);
      expect(preloader.getCached(4, scopeKey: 'scope_a')?.data, [40]);

      // Changing scope clears cached pages cleanly.
      preloader.ensureScope('scope_b');
      expect(preloader.getCached(2, scopeKey: 'scope_a'), isNull);
      expect(preloader.getCached(2, scopeKey: 'scope_b'), isNull);

      // On mobile data (default preloadImagesOnMobileData == false), prefetch skips.
      fetchedPages.clear();
      network.setType(NetworkConnectionType.mobile);
      expect(preloader.shouldPreloadNow, isFalse);
      preloader.schedulePrefetch(
        currentPage: 1,
        scopeKey: 'scope_b',
        hasNextPage: true,
        fetchPage: (targetPage, _) async {
          fetchedPages.add(targetPage);
          return PrefetchedPageResult<List<int>>(
            data: [targetPage],
            hasNextPage: true,
          );
        },
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(fetchedPages, isEmpty);

      // Enabling mobile preloading in Settings turns it on immediately.
      await settings.setPreloadImagesOnMobileData(true);
      expect(preloader.shouldPreloadNow, isTrue);

      preloader.dispose();
    },
  );

  test(
    'PostSearchController hides pending posts in non-staff menus (and injects status:active), keeps them in Pending/Modqueue, and prefetches Favorites pages',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accounts = AccountRepository(prefs);
      await accounts.saveAndActivate(
        host: 'https://e926.net',
        username: 'alice',
        apiKey: 'secret',
      );

      final api = _StubFeedApi()
        ..onFetchPosts = (tags, page) {
          final base = (int.tryParse(page) ?? 1) * 100;
          return [
            _post(base + 1, isPending: false),
            _post(base + 2, isPending: true),
          ];
        };

      final controller = PostSearchController(
        accountRepository: accounts,
        apiClient: api,
        shouldPreload: () => true,
        prefetchPageCount: 2,
      );

      // 1. Default Search injects status:active and filters pending posts client-side too.
      await controller.loadInitial();
      expect(api.requestedPosts.first.tags, 'status:active');
      expect(controller.posts.map((p) => p.id).toList(), [101]);

      // 2. Favorites on e926 sends fav:alice status:active and prefetches pages 2 & 3!
      api.requestedPosts.clear();
      await controller.setSection(SearchSection.favorites);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(
        api.requestedPosts.any(
          (r) => r.tags == 'fav:alice status:active' && r.page == '1',
        ),
        isTrue,
      );
      expect(
        api.requestedPosts.any(
          (r) => r.tags == 'fav:alice status:active' && r.page == '2',
        ),
        isTrue,
      );
      expect(
        api.requestedPosts.any(
          (r) => r.tags == 'fav:alice status:active' && r.page == '3',
        ),
        isTrue,
      );

      // Stepping to Page 2 serves instantaneously from cache with zero new API call!
      final countBeforeNext = api.requestedPosts.length;
      await controller.nextPage();
      expect(controller.currentPage, 2);
      expect(controller.posts.map((p) => p.id).toList(), [201]);
      expect(
        api.requestedPosts
            .skip(countBeforeNext)
            .where((r) => r.page == '2'),
        isEmpty,
      );

      // 3. Pending Posts staff section MUST keep pending posts visible!
      api.requestedPosts.clear();
      await controller.setSection(SearchSection.pending);
      expect(api.requestedPosts.first.tags, 'status:pending');
      expect(controller.posts.map((p) => p.id).toList(), [101, 102]);

      controller.dispose();
    },
  );
}
