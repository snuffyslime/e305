import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/accounts/user_permissions.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/history/view_history_repository.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/posts/post_download_queue.dart';
import 'package:e305/data/posts/post_downloader.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/posts/post_view_cache.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/data/social/post_comments_api.dart';
import 'package:e305/ui/discovery/reverse_image_search_screen.dart';
import 'package:e305/ui/post_viewer/fullscreen_image_viewer.dart';
import 'package:e305/ui/post_viewer/post_comments_section.dart';
import 'package:e305/ui/post_viewer/post_media_view.dart';
import 'package:e305/ui/post_viewer/post_video_player.dart';
import 'package:e305/ui/post_viewer/post_viewer_screen.dart';
import 'package:e305/ui/post_viewer/similar_posts_carousel.dart';
import 'package:e305/ui/post_viewer/tag_category_colors.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingHistoryRepo extends ViewHistoryRepository {
  _RecordingHistoryRepo(AccountRepository accountRepository)
    : super(accountRepository: accountRepository);

  final List<int> recordedIds = [];

  @override
  Future<void> recordView(
    PostSummary post, {
    PostDetail? detail,
    DateTime? viewedAt,
  }) async {
    recordedIds.add(post.id);
  }

  @override
  Future<void> updatePost(PostSummary post, {PostDetail? detail}) async {}
}

class _StubPermissionsController extends UserPermissionsController {
  _StubPermissionsController(
    AccountRepository accountRepository,
    UserPermissions overridePermissions,
  ) : _overridePermissions = overridePermissions,
      super(
        accountRepository: accountRepository,
        fetchPermissions: (_) async => overridePermissions,
      );

  final UserPermissions _overridePermissions;

  @override
  UserPermissions get permissions => _overridePermissions;
}

class _StubViewerApi extends E621ApiClient {
  _StubViewerApi(this.details, this.related)
    : super(
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        retryDelay: Duration.zero,
      );

  final Map<int, PostDetail> details;
  final List<PostSummary> related;

  @override
  Future<PostDetail> fetchPostDetail({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async {
    return details[postId]!;
  }

  @override
  Future<List<PostSummary>> fetchPostsByIds({
    required SiteAccount account,
    required List<int> ids,
    CancelToken? cancelToken,
  }) async {
    return related.where((p) => ids.contains(p.id)).toList();
  }

  @override
  Future<String?> fetchUsername({
    required SiteAccount account,
    required int userId,
    CancelToken? cancelToken,
  }) async => 'uploader_$userId';

  final List<({int postId, int score, bool noUnvote})> voteCalls = [];
  final Map<int, int> _votesByPost = {};
  final List<Map<String, dynamic>> iqdbQueries = [];

  @override
  Future<PostVoteResult> votePost({
    required SiteAccount account,
    required int postId,
    required int score,
    bool noUnvote = false,
    CancelToken? cancelToken,
  }) async {
    voteCalls.add((postId: postId, score: score, noUnvote: noUnvote));
    final current = _votesByPost[postId] ?? details[postId]?.ourScore ?? 0;
    final nextVote = (!noUnvote && current == score) ? 0 : score;
    _votesByPost[postId] = nextVote;
    final baseScore = details[postId]?.scoreTotal ?? 100;
    final nextScore = baseScore + nextVote;
    return PostVoteResult(
      score: nextScore,
      up: nextScore + 1,
      down: -1,
      ourScore: nextVote,
    );
  }

  @override
  Future<dynamic> getEndpointJson({
    required SiteAccount account,
    required String path,
    Map<String, dynamic>? queryParameters,
    bool requireAuth = false,
    String authErrorMessage = 'Sign in to access this section.',
    CancelToken? cancelToken,
    ApiRequestPriority priority = ApiRequestPriority.normal,
  }) async {
    if (path == '/iqdb_queries.json') {
      iqdbQueries.add(
        Map<String, dynamic>.from(queryParameters ?? const <String, dynamic>{}),
      );
      return const <dynamic>[];
    }
    return const <dynamic>[];
  }

  @override
  Future<PostDetail?> addFavorite({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async {
    return details[postId]?.copyWith(favCount: 51, isFavorited: true);
  }

  @override
  Future<void> removeFavorite({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async {}
}

class _StubDownloader implements PostDownloadService {
  int calls = 0;

  @override
  Future<PostDownloadResult> downloadPost({
    required PostSummary summary,
    PostDetail? detail,
    void Function(double? progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    calls++;
    onProgress?.call(1.0);
    return PostDownloadResult(
      fileName: 'e305_${summary.id}.png',
      destinationDescription: 'Saved to Photos (e305)',
    );
  }
}

PostSummary _summary(int id, {String ext = 'png', int score = 100, int fav = 50}) {
  return PostSummary(
    id: id,
    fileExt: ext,
    width: 1200,
    height: 800,
    duration: ext == 'webm' ? 12.0 : null,
    previewUrl: null,
    previewWebp: null,
    sampleUrl: null,
    fileUrl: 'https://static1.e926.net/data/$id.$ext',
    score: score,
    favCount: fav,
    isFavorited: false,
    rating: 's',
  );
}

PostDetail _detail(
  int id, {
  String ext = 'png',
  int? parentId,
  String description = '',
}) {
  return PostDetail.fromJson({
    'id': id,
    'rating': 's',
    'description': description,
    'file': {
      'width': 1200,
      'height': 800,
      'ext': ext,
      'size': 102400,
      'md5': 'md5_$id',
      'url': 'https://static1.e926.net/data/$id.$ext',
    },
    'score': {'up': 100, 'down': 0, 'total': 100},
    'fav_count': 50,
    'is_favorited': false,
    'tags': {
      'artist': ['artist_$id'],
      'species': ['fox'],
      'meta': ['hi_res'],
    },
    'sources': ['https://example.com/$id'],
    'relationships': {
      'parent_id': parentId,
      'children': <int>[],
    },
    'uploader_id': 7,
  });
}

Future<(AccountRepository, SettingsRepository)> _repos({
  bool signedIn = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final accounts = AccountRepository(prefs);
  final settings = SettingsRepository(prefs);
  await accounts.load();
  await settings.load();
  await accounts.saveAndActivate(
    host: signedIn ? 'e621.net' : 'e926.net',
    username: signedIn ? 'snuffy' : null,
    apiKey: signedIn ? 'secret' : null,
  );
  return (accounts, settings);
}

void main() {
  setUp(() {
    PostViewCache.instance.clear();
    PostCommentsCache.instance.clear();
  });

  testWidgets(
    'Phone layout shows scrollable details, copies active host link, downloads, and prompts sign-in for anonymous vote',
    (tester) async {
      tester.view.physicalSize = const Size(412, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      String? copiedClipboard;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              copiedClipboard = (call.arguments as Map)['text'] as String?;
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      final (accounts, settings) = await _repos(signedIn: false);
      final api = _StubViewerApi(
        {1: _detail(1, parentId: 99), 99: _detail(99)},
        [_summary(99)],
      );
      final downloader = _StubDownloader();
      final searchedTags = <String>[];

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: PostViewerScreen(
            posts: [_summary(1)],
            initialIndex: 0,
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
            downloadService: downloader,
            onTagSelected: searchedTags.add,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('#1'), findsOneWidget);
      expect(find.byKey(const ValueKey('post_viewer_phone_layout')), findsOneWidget);

      // Copy link uses active host e926.net (in top AppBar)
      await tester.tap(find.byKey(const ValueKey('appbar_copy_link_button')));
      await tester.pump();
      expect(copiedClipboard, 'https://e926.net/posts/1');

      // Download invokes service (in top AppBar)
      await tester.tap(find.byKey(const ValueKey('appbar_download_button')));
      await tester.pumpAndSettle();
      expect(downloader.calls, 1);

      // Anonymous upvote prompts to sign in
      await tester.tap(find.byKey(const ValueKey('post_upvote_button')));
      await tester.pumpAndSettle();
      expect(find.text('Sign in'), findsOneWidget);

      // Open parent post -> nested viewer -> tap tag invokes onTagSelected
      final parentCard = find.byKey(const ValueKey('related_post_99'));
      await tester.ensureVisible(parentCard);
      await tester.pumpAndSettle();
      await tester.tap(parentCard);
      await tester.pumpAndSettle();
      expect(find.text('#99'), findsOneWidget);

      final foxTag = find.byKey(const ValueKey('tag_chip_fox'));
      await tester.ensureVisible(foxTag);
      await tester.pumpAndSettle();
      await tester.tap(foxTag);
      await tester.pump(const Duration(milliseconds: 350));
      expect(searchedTags, ['fox']);
    },
  );

  testWidgets(
    'Video positions belong to individual posts and reset with the viewer',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final (accounts, settings) = await _repos(signedIn: true);
      final api = _StubViewerApi(
        {1: _detail(1, ext: 'webm'), 2: _detail(2, ext: 'webm')},
        const [],
      );
      final captured = <String, PostVideoResumePosition>{};
      const duration = Duration(minutes: 3);

      Future<void> openViewer() async {
        await tester.pumpWidget(MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: PostViewerScreen(
            posts: [_summary(1, ext: 'webm'), _summary(2, ext: 'webm')],
            initialIndex: 0,
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
            videoPlayerBuilder: (_, config) {
              if (config.isActive) captured[config.url] = config.resumePosition!;
              return const SizedBox(height: 200);
            },
          ),
        ));
        await tester.pumpAndSettle();
      }

      await openViewer();
      const firstUrl = 'https://static1.e926.net/data/1.webm';
      const secondUrl = 'https://static1.e926.net/data/2.webm';
      final first = captured[firstUrl]!;
      first.remember(const Duration(seconds: 45), duration, completed: false);

      await tester.tap(find.byKey(const ValueKey('viewer_next_post_button')));
      await tester.pumpAndSettle();
      final second = captured[secondUrl]!;
      expect(second.forDuration(duration), isNull);
      second.remember(const Duration(seconds: 18), duration, completed: false);

      await tester.tap(find.byKey(const ValueKey('viewer_prev_post_button')));
      await tester.pumpAndSettle();
      expect(captured[firstUrl]!.forDuration(duration), const Duration(seconds: 45));

      await tester.pumpWidget(const SizedBox.shrink());
      captured.clear();
      await openViewer();
      expect(captured[firstUrl]!.forDuration(duration), isNull);
    },
  );

  testWidgets(
    'Desktop wide layout renders two-pane split, supports prev/next switching, and only activates current video',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final (accounts, settings) = await _repos(signedIn: true);
      final api = _StubViewerApi(
        {1: _detail(1, ext: 'webm'), 2: _detail(2, ext: 'webm')},
        const [],
      );
      final activeFlags = <String, bool>{};
      final updatedPosts = <PostSummary>[];

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: PostViewerScreen(
            posts: [_summary(1, ext: 'webm'), _summary(2, ext: 'webm')],
            initialIndex: 0,
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
            onPostUpdated: updatedPosts.add,
            videoPlayerBuilder: (context, config) {
              activeFlags[config.url] = config.isActive;
              return SizedBox(
                key: ValueKey('video_${config.url}'),
                height: 300,
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('post_viewer_wide_layout')), findsOneWidget);
      expect(activeFlags['https://static1.e926.net/data/1.webm'], isTrue);

      // Signed-in upvote updates score & notifies grid sync
      await tester.tap(find.byKey(const ValueKey('post_upvote_button')));
      await tester.pumpAndSettle();
      expect(updatedPosts.last.score, 101);

      // Click next button to navigate to post 2
      await tester.tap(find.byKey(const ValueKey('viewer_next_post_button')));
      await tester.pumpAndSettle();
      expect(find.text('#2'), findsOneWidget);
      expect(activeFlags['https://static1.e926.net/data/2.webm'], isTrue);
    },
  );

  testWidgets(
    'PostViewerScreen prompts sign-in for anonymous edit and opens PostEditorSheet when signed in',
    (tester) async {
      // Anonymous case
      final (anonAccounts, settings) = await _repos(signedIn: false);
      final api = _StubViewerApi({1: _detail(1)}, const []);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: PostViewerScreen(
            posts: [_summary(1)],
            initialIndex: 0,
            accountRepository: anonAccounts,
            settingsRepository: settings,
            apiClient: api,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('appbar_edit_button')));
      await tester.pumpAndSettle();
      expect(find.text('Sign in to edit posts.'), findsOneWidget);

      // Signed-in case
      final (authAccounts, authSettings) = await _repos(signedIn: true);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: PostViewerScreen(
            posts: [_summary(1)],
            initialIndex: 0,
            accountRepository: authAccounts,
            settingsRepository: authSettings,
            apiClient: api,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('appbar_edit_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('editor_save_button')), findsOneWidget);
      expect(find.text('Edit Post #1'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('editor_post_tools_card')),
        findsOneWidget,
      );
      expect(find.text('Post edit tools'), findsNothing);
      expect(find.byKey(const ValueKey('post_action_notes')), findsOneWidget);
      expect(find.byKey(const ValueKey('post_action_history')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('post_action_replacements')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('post_action_add_to_pool')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('post_action_flag')), findsOneWidget);
    },
  );

  testWidgets(
    'PostViewerScreen splits artist/uploader vertically, places comments below description, hides tap-to-zoom & more-like-this, supports double-tap tag add without popping, and opens Reverse Search',
    (tester) async {
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final (accounts, settings) = await _repos(signedIn: true);
      final api = _StubViewerApi(
        {1: _detail(1, description: 'A lovely fox drawing')},
        const [],
      );
      final updatedQueries = <String>[];
      final selectedSingleTags = <String>[];

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: PostViewerScreen(
            posts: [_summary(1)],
            initialIndex: 0,
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
            currentSearchQuery: 'wolf',
            onTagSelected: selectedSingleTags.add,
            onSearchQueryChanged: updatedQueries.add,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap to zoom pill and SimilarPostsCarousel ("More like this") are removed.
      expect(find.text('Tap to zoom'), findsNothing);
      expect(find.byType(SimilarPostsCarousel), findsNothing);

      // Reverse Search, Save to Set, and Favoriters are icon-only buttons right
      // after the Favorite button (no text labels), while post-editing buttons
      // (Notes, History, Replace, Pool, Flag) live inside Edit Post instead.
      final reverseBtn = find.byKey(const ValueKey('post_action_reverse_search'));
      expect(reverseBtn, findsOneWidget);
      expect(find.byKey(const ValueKey('post_action_save_to_set')), findsOneWidget);
      expect(find.byKey(const ValueKey('post_action_favoriters')), findsOneWidget);
      expect(find.text('Reverse Search'), findsNothing);
      expect(find.text('Save to Set'), findsNothing);
      expect(find.text('Favoriters'), findsNothing);
      final favRect = tester.getRect(
        find.byKey(const ValueKey('post_favorite_button')),
      );
      final reverseRect = tester.getRect(reverseBtn);
      expect(reverseRect.left, greaterThan(favRect.right));
      expect(find.byKey(const ValueKey('post_action_notes')), findsNothing);
      expect(find.byKey(const ValueKey('post_action_history')), findsNothing);
      expect(find.byKey(const ValueKey('post_action_replacements')), findsNothing);
      expect(find.byKey(const ValueKey('post_action_add_to_pool')), findsNothing);
      expect(find.byKey(const ValueKey('post_action_flag')), findsNothing);

      // Comments section sits directly below Description and above Artist/Uploader,
      // with "No comments" horizontally aligned with Description and Tags.
      final descriptionRect = tester.getRect(find.text('Description'));
      final commentsHeaderRect = tester.getRect(
        find.byKey(const ValueKey('post_comments_header_title')),
      );
      final tagsLabelRect = tester.getRect(find.text('Tags'));
      expect(find.byType(PostCommentsSection), findsOneWidget);
      final commentsRect = tester.getRect(
        find.byKey(const ValueKey('post_comments_section')),
      );
      final artistUploaderRect = tester.getRect(
        find.byKey(const ValueKey('artist_uploader_card')),
      );
      expect(commentsRect.top, greaterThan(descriptionRect.bottom));
      expect(artistUploaderRect.top, greaterThanOrEqualTo(commentsRect.bottom));
      expect(commentsHeaderRect.left, closeTo(descriptionRect.left, 1.0));
      expect(commentsHeaderRect.left, closeTo(tagsLabelRect.left, 1.0));

      // Artist and Uploader tags sit horizontally right next to their labels (not below).
      final artistLabelRect = tester.getRect(find.text('Artist'));
      final artistChipRect = tester.getRect(
        find.byKey(const ValueKey('artist_chip_artist_1')),
      );
      final uploaderLabelRect = tester.getRect(find.text('Uploader'));
      final uploaderChipRect = tester.getRect(
        find.byKey(const ValueKey('uploader_chip')),
      );
      expect(artistChipRect.left, greaterThan(artistLabelRect.right));
      expect(
        (artistChipRect.center.dy - artistLabelRect.center.dy).abs(),
        lessThan(16),
      );
      expect(uploaderChipRect.left, greaterThan(uploaderLabelRect.right));
      expect(
        (uploaderChipRect.center.dy - uploaderLabelRect.center.dy).abs(),
        lessThan(16),
      );

      // Long-pressing a tag offers "Add to quick edit tags", which appears on Edit Post.
      final foxChipForQuick = find.byKey(const ValueKey('tag_chip_fox'));
      await tester.ensureVisible(foxChipForQuick);
      await tester.pumpAndSettle();
      await tester.longPress(foxChipForQuick);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('tag_action_add_quick_edit')),
      );
      await tester.pumpAndSettle();
      expect(settings.settings.quickEditTags, contains('fox'));

      // Scroll up slightly to snap the floating SliverAppBar back into view.
      await tester.drag(
        find.byKey(const ValueKey('post_viewer_phone_layout')),
        const Offset(0, 140),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('appbar_edit_button')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('quick_edit_tag_chip_fox')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('editor_close_button')));
      await tester.pumpAndSettle();

      // Double-tapping a tag adds it to current search WITHOUT navigating back.
      final foxChip = find.byKey(const ValueKey('tag_chip_fox'));
      await tester.ensureVisible(foxChip);
      await tester.pumpAndSettle();
      await tester.tap(foxChip);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tap(foxChip);
      await tester.pumpAndSettle();

      expect(updatedQueries, ['wolf fox']);
      expect(selectedSingleTags, isEmpty);
      expect(find.byType(PostViewerScreen), findsOneWidget);

      // Tapping Reverse Search opens ReverseImageSearchScreen in Post ID mode
      // and queries IQDB via `search[post_id]` (never a blocked CDN `search[url]`).
      await tester.scrollUntilVisible(
        reverseBtn,
        -250,
        scrollable: find.descendant(
          of: find.byKey(const ValueKey('post_viewer_phone_layout')),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(reverseBtn);
      await tester.pumpAndSettle();
      expect(find.byType(ReverseImageSearchScreen), findsOneWidget);
      final reverseScreen = tester.widget<ReverseImageSearchScreen>(
        find.byType(ReverseImageSearchScreen),
      );
      expect(reverseScreen.initialPostId, 1);
      expect(reverseScreen.initialUrl, isNull);
      expect(api.iqdbQueries, isNotEmpty);
      expect(api.iqdbQueries.last['search[post_id]'], '1');
      expect(api.iqdbQueries.last.containsKey('search[url]'), isFalse);
    },
  );

  test(
    'shouldAutoRotateWidescreenVideo activates only for widescreen videos on phones when enabled',
    () {
      expect(
        shouldAutoRotateWidescreenVideo(
          enabled: true,
          aspectRatio: 16 / 9,
          shortestSide: 412,
          platform: TargetPlatform.android,
          isWeb: false,
        ),
        isTrue,
      );
      expect(
        shouldAutoRotateWidescreenVideo(
          enabled: false,
          aspectRatio: 16 / 9,
          shortestSide: 412,
          platform: TargetPlatform.android,
          isWeb: false,
        ),
        isFalse,
      );
      // Portrait video stays portrait.
      expect(
        shouldAutoRotateWidescreenVideo(
          enabled: true,
          aspectRatio: 9 / 16,
          shortestSide: 412,
          platform: TargetPlatform.android,
          isWeb: false,
        ),
        isFalse,
      );
      // Tablets and desktops do not force landscape.
      expect(
        shouldAutoRotateWidescreenVideo(
          enabled: true,
          aspectRatio: 16 / 9,
          shortestSide: 768,
          platform: TargetPlatform.android,
          isWeb: false,
        ),
        isFalse,
      );
      expect(
        shouldAutoRotateWidescreenVideo(
          enabled: true,
          aspectRatio: 16 / 9,
          shortestSide: 412,
          platform: TargetPlatform.linux,
          isWeb: false,
        ),
        isFalse,
      );
    },
  );

  testWidgets(
    'FullscreenVideoOrientationScope rotates widescreen video on phone to landscape + immersive and restores on exit, respecting setting toggle',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final orientationCalls = <List<DeviceOrientation>>[];
      final uiModeCalls = <SystemUiMode>[];

      // Enabled (default) + widescreen 16:9 -> enters landscape + immersive.
      await tester.pumpWidget(
        MaterialApp(
          home: FullscreenVideoOrientationScope(
            aspectRatio: 16 / 9,
            autoRotateWidescreenVideos: true,
            setPreferredOrientations: (o) async => orientationCalls.add(o),
            setEnabledSystemUIMode: (m) async => uiModeCalls.add(m),
            child: const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(orientationCalls, [
        [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
      ]);
      expect(uiModeCalls, [SystemUiMode.immersiveSticky]);

      // Exiting fullscreen restores orientation & system UI bars.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(orientationCalls.last, isEmpty);
      expect(uiModeCalls.last, SystemUiMode.edgeToEdge);

      // Exiting fullscreen via restoreAndPop restores orientation BEFORE popping.
      final events = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (rootContext) => ElevatedButton(
              onPressed: () {
                Navigator.of(rootContext).push(
                  MaterialPageRoute<void>(
                    builder: (_) => FullscreenVideoOrientationScope(
                      aspectRatio: 16 / 9,
                      autoRotateWidescreenVideos: true,
                      portraitWaitTimeout: Duration.zero,
                      setPreferredOrientations: (o) async {
                        events.add(o.isEmpty ? 'restore_orient' : 'landscape');
                      },
                      setEnabledSystemUIMode: (m) async {
                        events.add(m.name);
                      },
                      child: Builder(
                        builder: (scopeContext) => ElevatedButton(
                          onPressed: () =>
                              FullscreenVideoOrientationScope.restoreAndPop(
                                scopeContext,
                              ),
                          child: const Text('Exit FS'),
                        ),
                      ),
                    ),
                  ),
                ).then((_) => events.add('popped'));
              },
              child: const Text('Enter FS'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Enter FS'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Exit FS'));
      await tester.pumpAndSettle();
      expect(events.indexOf('restore_orient'), lessThan(events.indexOf('popped')));

      // Disabled -> stays unrotated even for widescreen video.
      orientationCalls.clear();
      await tester.pumpWidget(
        MaterialApp(
          home: FullscreenVideoOrientationScope(
            aspectRatio: 16 / 9,
            autoRotateWidescreenVideos: false,
            setPreferredOrientations: (o) async => orientationCalls.add(o),
            setEnabledSystemUIMode: (m) async => uiModeCalls.add(m),
            child: const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(orientationCalls, isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'PostViewerScreen passes autoRotateWidescreenVideos setting to PostVideoPlayerConfig without rotating the post view menu',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final (accounts, settings) = await _repos(signedIn: true);
      expect(settings.settings.autoRotateWidescreenVideos, isFalse);
      expect(settings.settings.videoLongPressSpeed, 2.0);

      PostVideoPlayerConfig? capturedConfig;
      final api = _StubViewerApi({1: _detail(1, ext: 'mp4')}, const []);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: PostViewerScreen(
            posts: [_summary(1, ext: 'mp4')],
            initialIndex: 0,
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
            videoPlayerBuilder: (_, config) {
              capturedConfig = config;
              return const SizedBox(height: 200);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('post_viewer_phone_layout')), findsOneWidget);
      expect(capturedConfig?.autoRotateWidescreenVideos, isFalse);
      expect(capturedConfig?.videoLongPressSpeed, 2.0);

      await settings.setAutoRotateWidescreenVideos(true);
      await settings.setVideoLongPressSpeed(2.5);
      await tester.pumpAndSettle();
      expect(capturedConfig?.autoRotateWidescreenVideos, isTrue);
      expect(capturedConfig?.videoLongPressSpeed, 2.5);
    },
  );

  testWidgets(
    'PostViewerScreen seamless page 2+ pagination records View History, syncs favorite to onPostUpdated, and updates AppBar download state',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final (accounts, settings) = await _repos(signedIn: true);
      final history = _RecordingHistoryRepo(accounts);
      addTearDown(history.dispose);
      final api = _StubViewerApi(
        {1: _detail(1), 2: _detail(2)},
        const [],
      );
      final downloader = _StubDownloader();
      final updatedPosts = <PostSummary>[];
      var loadedMore = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: PostViewerScreen(
            posts: [_summary(1)],
            initialIndex: 0,
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
            downloadService: downloader,
            viewHistoryRepository: history,
            onPostUpdated: updatedPosts.add,
            onLoadMorePosts: () async {
              if (loadedMore) return const [];
              loadedMore = true;
              return [_summary(2)];
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Page 2 post #2 was seamlessly appended via controller.appendPosts.
      expect(find.byKey(const ValueKey('viewer_next_post_button')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('viewer_next_post_button')));
      await tester.pumpAndSettle();

      expect(find.text('#2'), findsOneWidget);
      expect(history.recordedIds, containsAllInOrder([1, 2]));

      // Favoriting page 2+ post triggers onPostUpdated with updated favCount.
      await tester.tap(find.byKey(const ValueKey('post_favorite_button')));
      await tester.pumpAndSettle();
      expect(updatedPosts.any((p) => p.id == 2 && p.isFavorited), isTrue);

      // Downloading page 2+ post updates AppBar download icon to download_done.
      await tester.tap(find.byKey(const ValueKey('appbar_download_button')));
      await tester.pumpAndSettle();
      expect(downloader.calls, 1);
      expect(find.byIcon(Icons.download_done_rounded), findsOneWidget);
    },
  );

  testWidgets(
    'PostViewerScreen Light-mode RatingBadge uses WCAG AA ratingBadgeColor',
    (tester) async {
      final (accounts, settings) = await _repos(signedIn: false);
      final qDetail = PostDetail.fromJson({
        'id': 77,
        'rating': 'q',
        'file': {
          'width': 800,
          'height': 600,
          'ext': 'png',
          'size': 1024,
          'url': 'https://static1.e926.net/data/77.png',
        },
        'score': {'up': 1, 'down': 0, 'total': 1},
        'fav_count': 1,
        'tags': {'species': ['fox']},
        'sources': const <String>[],
      });
      final api = _StubViewerApi({77: qDetail}, const []);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.light),
          home: PostViewerScreen(
            posts: [_summary(77)],
            initialIndex: 0,
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final badgeText = tester.widget<Text>(find.text('Q'));
      expect(
        badgeText.style?.color,
        ratingBadgeColor('q', Brightness.light),
      );
    },
  );

  testWidgets(
    'PostViewerScreen Disapprove and Delete dialogs dismiss cleanly while focused via DialogControllerScope',
    (tester) async {
      tester.view.physicalSize = const Size(412, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final (accounts, settings) = await _repos(signedIn: true);
      final pendingDetail = PostDetail.fromJson({
        'id': 88,
        'rating': 's',
        'file': {
          'width': 1200,
          'height': 800,
          'ext': 'png',
          'size': 1024,
          'url': 'https://static1.e926.net/data/88.png',
        },
        'score': {'up': 5, 'down': 0, 'total': 5},
        'fav_count': 2,
        'flags': {'pending': true},
        'tags': {'species': ['fox']},
        'sources': const <String>[],
      });
      final api = _StubViewerApi({88: pendingDetail}, const []);
      final permissions = _StubPermissionsController(
        accounts,
        const UserPermissions(
          level: 35,
          levelString: 'Janitor',
          canApprovePosts: true,
        ),
      );
      addTearDown(permissions.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: PostViewerScreen(
            posts: [_summary(88)],
            initialIndex: 0,
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
            permissionsController: permissions,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Disapprove dialog, focus TextField, type, and Cancel.
      final disapproveBtn = find.byKey(const ValueKey('staff_disapprove_button'));
      await tester.ensureVisible(disapproveBtn);
      await tester.pumpAndSettle();
      await tester.tap(disapproveBtn);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Low quality');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Open Delete dialog, focus TextField, type, and Cancel.
      final deleteBtn = find.byKey(const ValueKey('staff_delete_button'));
      await tester.ensureVisible(deleteBtn);
      await tester.pumpAndSettle();
      await tester.tap(deleteBtn);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Duplicate');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'PostViewerScreen lazily builds comments via slivers so off-screen comments are not built on Frame 0',
    (tester) async {
      tester.view.physicalSize = const Size(412, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final (accounts, settings) = await _repos(signedIn: true);
      final account = accounts.activeAccount!;
      PostCommentsCache.instance.put(
        account,
        1,
        [
          for (var i = 1; i <= 50; i++)
            PostCommentItem(
              id: i,
              postId: 1,
              creatorId: 100 + i,
              creatorName: 'user_$i',
              body: 'Comment body number $i',
              score: 1,
              isHidden: false,
              isSticky: false,
              doNotBumpPost: false,
              createdAt: DateTime.utc(2026, 11, 22),
              updatedAt: DateTime.utc(2026, 11, 22),
            ),
        ],
      );
      final api = _StubViewerApi({1: _detail(1)}, const []);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: PostViewerScreen(
            posts: [_summary(1)],
            initialIndex: 0,
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Comments start collapsed inline on Frame 0, then expand lazily via slivers.
      expect(find.byKey(const ValueKey('post_comment_card_1')), findsNothing);
      expect(find.byKey(const ValueKey('post_comment_card_50')), findsNothing);

      final toggleHeader = find.byKey(
        const ValueKey('post_comments_toggle_header'),
      );
      await tester.ensureVisible(toggleHeader);
      await tester.tap(toggleHeader);
      await tester.pumpAndSettle();

      // Early comment is built, but comment #50 far below the fold is lazily omitted.
      expect(find.byKey(const ValueKey('post_comment_card_1')), findsOneWidget);
      expect(find.byKey(const ValueKey('post_comment_card_50')), findsNothing);
    },
  );

  testWidgets(
    'Phone layout collapses SliverAppBar on scroll down, snaps back on scroll up, anchors floating dock, and flips dock in leftHandedMode',
    (tester) async {
      tester.view.physicalSize = const Size(412, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final (accounts, settings) = await _repos(signedIn: true);
      final api = _StubViewerApi(
        {
          1: _detail(1, description: 'Long details\nLine 2\nLine 3\nLine 4'),
        },
        const [],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: PostViewerScreen(
            posts: [_summary(1)],
            initialIndex: 0,
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('post_viewer_sliver_appbar')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('post_floating_action_dock')),
        findsOneWidget,
      );
      expect(find.byType(ActionChip), findsNothing);

      // Right-handed dock puts upvote to the left of reverse search.
      final upvoteDx = tester
          .getCenter(find.byKey(const ValueKey('post_upvote_button')))
          .dx;
      final reverseDx = tester
          .getCenter(find.byKey(const ValueKey('post_action_reverse_search')))
          .dx;
      expect(upvoteDx, lessThan(reverseDx));

      // Scrolling down collapses the floating SliverAppBar while dock stays anchored.
      await tester.fling(
        find.byKey(const ValueKey('post_viewer_phone_layout')),
        const Offset(0, -450),
        1000,
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('appbar_share_button')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('post_floating_action_dock')),
        findsOneWidget,
      );

      // Scrolling up snaps the floating SliverAppBar back into view.
      await tester.drag(
        find.byKey(const ValueKey('post_viewer_phone_layout')),
        const Offset(0, 120),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('appbar_share_button')),
        findsOneWidget,
      );

      // Left-handed mode mirrors dock order so primary upvote sits on the right.
      await settings.setLeftHandedMode(true);
      await tester.pumpAndSettle();
      final lhUpvoteDx = tester
          .getCenter(find.byKey(const ValueKey('post_upvote_button')))
          .dx;
      final lhReverseDx = tester
          .getCenter(find.byKey(const ValueKey('post_action_reverse_search')))
          .dx;
      expect(lhUpvoteDx, greaterThan(lhReverseDx));
    },
  );

  testWidgets(
    'Unfolded 852x883 wide layout keeps pinned AppBar and omits floating bottom dock',
    (tester) async {
      tester.view.physicalSize = const Size(852, 883);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final (accounts, settings) = await _repos(signedIn: true);
      final api = _StubViewerApi({1: _detail(1)}, const []);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: PostViewerScreen(
            posts: [_summary(1)],
            initialIndex: 0,
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('post_viewer_wide_layout')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('post_viewer_sliver_appbar')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('post_floating_action_dock')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('appbar_share_button')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('post_upvote_button')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Phone <840dp layout uses opaque SliverAppBar, pins opaque status-bar scrim on scroll, and keeps tall portrait video above PostFloatingActionDock',
    (tester) async {
      tester.view.physicalSize = const Size(443, 969);
      tester.view.devicePixelRatio = 1.0;
      tester.view.padding = const FakeViewPadding(top: 48, bottom: 34);
      addTearDown(tester.view.reset);

      final (accounts, settings) = await _repos(signedIn: true);
      const portraitVideoSummary = PostSummary(
        id: 6458089,
        fileExt: 'mp4',
        width: 720,
        height: 1280,
        duration: 18.0,
        previewUrl: null,
        previewWebp: null,
        sampleUrl: null,
        fileUrl: 'https://static1.e926.net/data/6458089.mp4',
        score: 42,
        favCount: 15,
        isFavorited: false,
        rating: 's',
      );
      final portraitVideoDetail = PostDetail.fromJson({
        'id': 6458089,
        'rating': 's',
        'description': 'Tall portrait video\nLine 2\nLine 3\nLine 4',
        'file': {
          'width': 720,
          'height': 1280,
          'ext': 'mp4',
          'size': 204800,
          'md5': 'md5_6458089',
          'url': 'https://static1.e926.net/data/6458089.mp4',
        },
        'score': {'up': 42, 'down': 0, 'total': 42},
        'fav_count': 15,
        'is_favorited': false,
        'tags': {'species': ['fox']},
        'sources': const <String>[],
        'relationships': {'parent_id': null, 'children': <int>[]},
        'uploader_id': 7,
      });
      final api = _StubViewerApi({6458089: portraitVideoDetail}, const []);
      final darkTheme = buildAppTheme(brightness: Brightness.dark);

      await tester.pumpWidget(
        MaterialApp(
          theme: darkTheme,
          home: PostViewerScreen(
            posts: const [portraitVideoSummary],
            initialIndex: 0,
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
            videoPlayerBuilder: (_, config) => Container(
              key: const ValueKey('portrait_video_surface'),
              color: Colors.black,
              child: const Align(
                alignment: Alignment.bottomCenter,
                child: SizedBox(
                  key: ValueKey('portrait_video_scrubber'),
                  height: 44,
                  width: double.infinity,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1) SliverAppBar background is fully opaque (no alpha bleed-through).
      final sliverAppBar = tester.widget<SliverAppBar>(
        find.byKey(const ValueKey('post_viewer_sliver_appbar')),
      );
      expect(sliverAppBar.backgroundColor?.a, closeTo(1.0, 0.001));
      expect(sliverAppBar.backgroundColor, darkTheme.colorScheme.surface);

      // 2) Tall portrait video + scrubber clears PostFloatingActionDock at scrollOffset == 0.
      final videoRect = tester.getRect(
        find.byKey(const ValueKey('portrait_video_surface')),
      );
      final scrubberRect = tester.getRect(
        find.byKey(const ValueKey('portrait_video_scrubber')),
      );
      final dockRect = tester.getRect(
        find.byKey(const ValueKey('post_floating_action_dock')),
      );
      expect(videoRect.bottom, lessThanOrEqualTo(dockRect.top));
      expect(scrubberRect.bottom, lessThanOrEqualTo(dockRect.top));

      // 3) Pinned status-bar scrim stays at top: 0..48 even when SliverAppBar scrolls off.
      await tester.fling(
        find.byKey(const ValueKey('post_viewer_phone_layout')),
        const Offset(0, -500),
        1000,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('appbar_share_button')), findsNothing);

      final scrimFinder = find.byKey(
        const ValueKey('post_viewer_status_bar_scrim'),
      );
      expect(scrimFinder, findsOneWidget);
      final scrimRect = tester.getRect(scrimFinder);
      expect(scrimRect.top, 0.0);
      expect(scrimRect.height, 48.0);
      final scrimBox = tester.widget<ColoredBox>(scrimFinder);
      expect(scrimBox.color.a, closeTo(1.0, 0.001));
      expect(scrimBox.color, darkTheme.colorScheme.surface);
    },
  );

  testWidgets(
    'PostViewerScreen sizes 16:9 and 9:16 videos without vertical bloat, dock overlap, or scrubber overflow across 412x915, 360x380, 568x320, 320x568, and 2.0x text scale',
    (tester) async {
      addTearDown(tester.view.reset);

      final (accounts, settings) = await _repos(signedIn: true);

      PostSummary makeVideoSummary({required int id, required int w, required int h}) {
        return PostSummary(
          id: id,
          fileExt: 'mp4',
          width: w,
          height: h,
          duration: 18.0,
          previewUrl: null,
          previewWebp: null,
          sampleUrl: null,
          fileUrl: 'https://static1.e926.net/data/$id.mp4',
          score: 42,
          favCount: 15,
          isFavorited: false,
          rating: 's',
        );
      }

      PostDetail makeVideoDetail({required int id, required int w, required int h}) {
        return PostDetail.fromJson({
          'id': id,
          'rating': 's',
          'description': 'Video test #$id',
          'file': {
            'width': w,
            'height': h,
            'ext': 'mp4',
            'size': 204800,
            'md5': 'md5_$id',
            'url': 'https://static1.e926.net/data/$id.mp4',
          },
          'score': {'up': 42, 'down': 0, 'total': 42},
          'fav_count': 15,
          'is_favorited': false,
          'tags': {'species': ['fox']},
          'sources': const <String>[],
          'relationships': {'parent_id': null, 'children': <int>[]},
          'uploader_id': 7,
        });
      }

      Widget buildVideoSurface() {
        return ExpressiveVideoControlsOverlay(
          isPlaying: false,
          isBuffering: false,
          isMuted: false,
          isLooping: true,
          isFullscreen: false,
          position: const Duration(seconds: 4),
          duration: const Duration(seconds: 18),
          onTogglePlayPause: () {},
          onSeekTo: (_) {},
          onSeekRelative: (_) {},
          onToggleMute: () {},
          onToggleLoop: () {},
          onMaximize: () {},
          onMinimize: () {},
          child: const ColoredBox(
            key: ValueKey('remediated_video_surface'),
            color: Colors.black,
          ),
        );
      }

      // 1. 412x915 (top:48, bottom:34) 16:9 landscape video -> no vertical bloat (<= 240dp).
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      tester.view.padding = const FakeViewPadding(top: 48, bottom: 34);
      final landscapeSummary = makeVideoSummary(id: 7001, w: 1280, h: 720);
      final landscapeDetail = makeVideoDetail(id: 7001, w: 1280, h: 720);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: PostViewerScreen(
            posts: [landscapeSummary],
            initialIndex: 0,
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: _StubViewerApi({7001: landscapeDetail}, const []),
            videoPlayerBuilder: (_, _) => buildVideoSurface(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final mediaViewRect = tester.getRect(find.byType(PostMediaView));
      expect(mediaViewRect.height, lessThanOrEqualTo(240.0));

      // 2. Short viewports (360x380 & 568x320) + narrow portrait (320x568) with 9:16 video
      // and real ExpressiveVideoControlsOverlay -> no dock overlap and no RenderFlex overflow.
      final portraitSummary = makeVideoSummary(id: 7002, w: 720, h: 1280);
      final portraitDetail = makeVideoDetail(id: 7002, w: 720, h: 1280);
      final portraitApi = _StubViewerApi({7002: portraitDetail}, const []);

      final scenarios = <({Size size, FakeViewPadding padding, double scale})>[
        (
          size: const Size(360, 380),
          padding: const FakeViewPadding(top: 48, bottom: 34),
          scale: 1.0,
        ),
        (
          size: const Size(568, 320),
          padding: const FakeViewPadding(top: 24, bottom: 24),
          scale: 1.0,
        ),
        (
          size: const Size(320, 568),
          padding: const FakeViewPadding(top: 24, bottom: 24),
          scale: 1.0,
        ),
        (
          size: const Size(412, 915),
          padding: const FakeViewPadding(top: 48, bottom: 34),
          scale: 2.0,
        ),
      ];

      for (final s in scenarios) {
        tester.view.physicalSize = s.size;
        tester.view.devicePixelRatio = 1.0;
        tester.view.padding = s.padding;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: MediaQuery(
              data: MediaQueryData(
                size: s.size,
                padding: EdgeInsets.only(
                  top: s.padding.top,
                  bottom: s.padding.bottom,
                ),
                textScaler: TextScaler.linear(s.scale),
              ),
              child: PostViewerScreen(
                posts: [portraitSummary],
                initialIndex: 0,
                accountRepository: accounts,
                settingsRepository: settings,
                apiClient: portraitApi,
                videoPlayerBuilder: (_, _) => buildVideoSurface(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'Overflow/exception for ${s.size} @ ${s.scale}x',
        );

        final surfaceRect = tester.getRect(
          find.byKey(const ValueKey('remediated_video_surface')),
        );
        final dockRect = tester.getRect(
          find.byKey(const ValueKey('post_floating_action_dock')),
        );
        expect(
          surfaceRect.bottom,
          lessThanOrEqualTo(dockRect.top),
          reason: 'Video overlapped dock for ${s.size} @ ${s.scale}x',
        );
        if (s.scale >= 2.0) {
          final mvRect = tester.getRect(find.byType(PostMediaView));
          expect(mvRect.bottom, lessThanOrEqualTo(dockRect.top - 32.0));
        }
      }
    },
  );

  testWidgets(
    'PostViewerScreen preserves video player State across 840dp layout switches in both directions without duplicate GlobalKey errors',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final (accounts, settings) = await _repos(signedIn: true);
      final api = _StubViewerApi(
        {1: _detail(1, ext: 'webm'), 2: _detail(2, ext: 'webm')},
        const [],
      );
      final initCount = <int, int>{};
      final disposeCount = <int, int>{};
      final stateInstances = <int, State>{};

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: PostViewerScreen(
            posts: [_summary(1, ext: 'webm'), _summary(2, ext: 'webm')],
            initialIndex: 0,
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
            videoPlayerBuilder: (_, config) {
              final postId = config.url.contains('/1.webm') ? 1 : 2;
              return _LifecycleTrackingVideoBox(
                postId: postId,
                onInit: (s) {
                  initCount[postId] = (initCount[postId] ?? 0) + 1;
                  stateInstances[postId] = s;
                },
                onDispose: () {
                  disposeCount[postId] = (disposeCount[postId] ?? 0) + 1;
                },
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('post_viewer_phone_layout')),
        findsOneWidget,
      );
      expect(initCount[1], 1);
      expect(disposeCount[1] ?? 0, 0);
      final initialState1 = stateInstances[1];

      // Rotate / expand across 840dp -> wide layout
      tester.view.physicalSize = const Size(915, 412);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('post_viewer_wide_layout')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      expect(initCount[1], 1);
      expect(disposeCount[1] ?? 0, 0);
      expect(identical(stateInstances[1], initialState1), isTrue);

      // Rotate back below 840dp -> phone layout
      tester.view.physicalSize = const Size(412, 915);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('post_viewer_phone_layout')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      expect(initCount[1], 1);
      expect(disposeCount[1] ?? 0, 0);
      expect(identical(stateInstances[1], initialState1), isTrue);

      // Swipe to page 2, then resize across 840dp with adjacent pages alive
      await tester.drag(find.byType(PageView), const Offset(-350, 0));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(915, 412);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(initCount[2], 1);
      expect(disposeCount[2] ?? 0, 0);
    },
  );

  testWidgets(
    'PostViewerScreen narrows ListenableBuilder scopes so unrelated settings or downloads do not rebuild PostViewerPage',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final (accounts, settings) = await _repos(signedIn: true);
      final api = _StubViewerApi({1: _detail(1, ext: 'mp4')}, const []);
      final downloader = _StubDownloader();
      var videoBuildCount = 0;
      PostVideoPlayerConfig? capturedConfig;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: PostViewerScreen(
            posts: [_summary(1, ext: 'mp4')],
            initialIndex: 0,
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
            downloadService: downloader,
            videoPlayerBuilder: (_, config) {
              videoBuildCount++;
              capturedConfig = config;
              return const SizedBox(height: 200);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      final initialBuilds = videoBuildCount;
      expect(capturedConfig?.autoRotateWidescreenVideos, isFalse);

      // Unrelated setting (gridColumns) must NOT rebuild _PostViewerPage.
      await settings.setGridColumns(4);
      await tester.pumpAndSettle();
      expect(videoBuildCount, initialBuilds);

      // Download updates AppBar icon via downloadStatesListenable without rebuilding _PostViewerPage.
      await tester.tap(find.byKey(const ValueKey('appbar_download_button')));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.download_done_rounded), findsOneWidget);
      expect(videoBuildCount, initialBuilds);

      // Relevant setting (autoRotateWidescreenVideos) DOES rebuild _PostViewerPage.
      await settings.setAutoRotateWidescreenVideos(true);
      await tester.pumpAndSettle();
      expect(videoBuildCount, greaterThan(initialBuilds));
      expect(capturedConfig?.autoRotateWidescreenVideos, isTrue);
    },
  );

  testWidgets(
    'PostViewerScreen bounds note caches over long sessions and re-hydrates evicted posts cleanly',
    (tester) async {
      tester.view.physicalSize = const Size(900, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final (accounts, settings) = await _repos(signedIn: true);
      final details = <int, PostDetail>{
        for (var i = 1; i <= 90; i++)
          i: PostDetail.fromJson({
            'id': i,
            'rating': 's',
            'description': '',
            'file': {
              'width': 1200,
              'height': 800,
              'ext': 'png',
              'size': 102400,
              'md5': 'md5_$i',
              'url': 'https://static1.e926.net/data/$i.png',
            },
            'score': {'up': 10, 'down': 0, 'total': 10},
            'fav_count': 5,
            'is_favorited': false,
            'tags': {
              'species': ['fox'],
              'meta': ['translated'],
            },
            'sources': const <String>[],
            'relationships': {'parent_id': null, 'children': <int>[]},
            'uploader_id': 7,
          }),
      };
      final api = _NotesCapViewerApi(details);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: PostViewerScreen(
            posts: [for (var i = 1; i <= 90; i++) _summary(i)],
            initialIndex: 0,
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Advance past _maxCachedNotesPosts (80)
      for (var i = 1; i < 86; i++) {
        await tester.tap(find.byKey(const ValueKey('viewer_next_post_button')));
        await tester.pumpAndSettle();
      }
      expect(find.text('#86'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Jump back to post #1 via cached notes hydration
      for (var i = 86; i > 1; i--) {
        await tester.tap(find.byKey(const ValueKey('viewer_prev_post_button')));
        await tester.pumpAndSettle();
      }
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.text('#1'),
        ),
        findsOneWidget,
      );
      // Notes are re-hydrated and hidden by default behind the top-left button.
      final notesBtn = find.byKey(const ValueKey('post_image_notes_button'));
      expect(notesBtn, findsOneWidget);
      expect(find.byKey(const ValueKey('post_note_box_10')), findsNothing);
      await tester.tap(notesBtn);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('post_note_box_10')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'PostViewerScreen preloads right 3 and left 2 adjacent posts by default and disables adjacent preloading in Data Saver mode',
    (tester) async {
      PostViewCache.instance.clear();
      PostCommentsCache.instance.clear();
      addTearDown(() {
        PostViewCache.instance.clear();
        PostCommentsCache.instance.clear();
      });

      final (accounts, settings) = await _repos(signedIn: true);
      final details = <int, PostDetail>{
        for (var i = 1; i <= 8; i++) i: _detail(i),
      };

      // 1. Default (Data Saver OFF): opening index 3 (post #4) prefetches right 3 (#5, #6, #7) and left 2 (#3, #2), not #1 or #8.
      final defaultApi = _PrefetchTrackingViewerApi(details);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: PostViewerScreen(
            posts: [for (var i = 1; i <= 8; i++) _summary(i)],
            initialIndex: 3,
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: defaultApi,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        defaultApi.prefetchedCommentPostIds,
        containsAll(<int>{5, 6, 7, 3, 2}),
      );
      expect(defaultApi.prefetchedCommentPostIds, isNot(contains(1)));
      expect(defaultApi.prefetchedCommentPostIds, isNot(contains(8)));

      // 2. Data Saver ON (Wi-Fi): opening index 3 (post #4) performs ZERO adjacent prefetching.
      PostViewCache.instance.clear();
      PostCommentsCache.instance.clear();
      await settings.setLowDataWifiGrid(true);
      expect(
        settings.settings.shouldPreloadAdjacentViewerPosts(isMobileData: false),
        isFalse,
      );

      final saverApi = _PrefetchTrackingViewerApi(details);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: PostViewerScreen(
            key: const ValueKey('viewer_data_saver'),
            posts: [for (var i = 1; i <= 8; i++) _summary(i)],
            initialIndex: 3,
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: saverApi,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(saverApi.prefetchedCommentPostIds, isEmpty);
    },
  );

  testWidgets(
    'PostViewerScreen swiping inside FullscreenImageViewer syncs back to PostViewerScreen and triggers onLoadMorePosts',
    (tester) async {
      PostViewCache.instance.clear();
      PostCommentsCache.instance.clear();
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final (accounts, settings) = await _repos(signedIn: false);
      final details = <int, PostDetail>{
        for (var i = 101; i <= 106; i++) i: _detail(i),
      };
      final api = _StubViewerApi(details, const []);
      var loadMoreCalls = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: PostViewerScreen(
            posts: [for (var i = 101; i <= 104; i++) _summary(i)],
            initialIndex: 0,
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
            onLoadMorePosts: () async {
              loadMoreCalls++;
              if (loadMoreCalls == 1) {
                return [_summary(105), _summary(106)];
              }
              return const [];
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('#101'), findsOneWidget);

      // Tap image to open FullscreenImageViewer in gallery mode.
      await tester.tap(find.byKey(const ValueKey('post_image_tap_target')));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.byType(FullscreenImageViewer), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(FullscreenImageViewer),
          matching: find.text('#101'),
        ),
        findsOneWidget,
      );

      // Swipe forward across posts inside fullscreen (#101 -> #102 -> #103 -> #104).
      for (final expectedTitle in const ['#102', '#103', '#104']) {
        await tester.drag(
          find.byKey(const ValueKey('fullscreen_gallery_page_view')),
          const Offset(-360, 0),
        );
        await tester.pumpAndSettle();
        expect(find.text(expectedTitle), findsOneWidget);
      }

      // Near the end -> onLoadMorePosts fired and appended #105 & #106 live!
      expect(loadMoreCalls, greaterThanOrEqualTo(1));
      expect(find.text('4 / 6'), findsOneWidget);

      // Close fullscreen -> PostViewerScreen immediately syncs to #104.
      await tester.tap(find.byTooltip('Close fullscreen'));
      await tester.pumpAndSettle();
      expect(find.byType(FullscreenImageViewer), findsNothing);
      expect(find.text('#104'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'PostViewerScreen hides notes by default, toggles via top-left button, and resets to hidden when switching posts',
    (tester) async {
      PostViewCache.instance.clear();
      PostCommentsCache.instance.clear();
      tester.view.physicalSize = const Size(900, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final (accounts, settings) = await _repos(signedIn: true);
      final details = <int, PostDetail>{
        for (var i = 1; i <= 2; i++)
          i: PostDetail.fromJson({
            'id': i,
            'rating': 's',
            'description': '',
            'file': {
              'width': 1200,
              'height': 800,
              'ext': 'png',
              'size': 102400,
              'md5': 'md5_notes_$i',
              'url': 'https://static1.e926.net/data/$i.png',
            },
            'score': {'up': 10, 'down': 0, 'total': 10},
            'fav_count': 5,
            'is_favorited': false,
            'tags': {
              'species': ['fox'],
              'meta': ['translated'],
            },
            'sources': const <String>[],
            'relationships': {'parent_id': null, 'children': <int>[]},
            'uploader_id': 7,
          }),
      };
      final api = _NotesCapViewerApi(details);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: PostViewerScreen(
            posts: [_summary(1), _summary(2)],
            initialIndex: 0,
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Post #1: notes hidden by default; top-left notes button visible.
      expect(find.byKey(const ValueKey('post_image_notes_button')), findsOneWidget);
      expect(find.byKey(const ValueKey('post_note_box_10')), findsNothing);

      // Tap button -> note box appears, tapping note box opens reader sheet.
      await tester.tap(find.byKey(const ValueKey('post_image_notes_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('post_note_box_10')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('post_note_box_10')));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('note_reader_counter')), findsOneWidget);
      expect(find.textContaining('Note for 1'), findsWidgets);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      // Switch to post #2 -> notes automatically reset to hidden!
      await tester.tap(find.byKey(const ValueKey('viewer_next_post_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('post_image_notes_button')), findsOneWidget);
      expect(find.byKey(const ValueKey('post_note_box_20')), findsNothing);

      // Tapping top-left button on post #2 reveals post #2's note.
      await tester.tap(find.byKey(const ValueKey('post_image_notes_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('post_note_box_20')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'PostViewerScreen unfavoriting an upvoted post with upvoteOnFavorite removes upvote and syncs feed',
    (tester) async {
      final (accounts, settings) = await _repos(signedIn: true);
      await settings.setUpvoteOnFavorite(true);
      final api = _StubViewerApi({101: _detail(101)}, const []);
      final synced = <PostSummary>[];

      await tester.pumpWidget(
        MaterialApp(
          home: PostViewerScreen(
            posts: [_summary(101, score: 100, fav: 50)],
            initialIndex: 0,
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
            onPostUpdated: synced.add,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Favorite -> adds favorite & upvotes with noUnvote: true.
      final favButton = find.byKey(const ValueKey('post_favorite_button'));
      await tester.ensureVisible(favButton);
      await tester.pumpAndSettle();
      await tester.tap(favButton);
      await tester.pumpAndSettle();

      expect(api.voteCalls, [(postId: 101, score: 1, noUnvote: true)]);
      expect(synced.last.isFavorited, isTrue);
      expect(synced.last.score, 101);
      expect(synced.last.preloadedDetail?.ourScore, 1);

      // Unfavorite -> removes favorite & toggles upvote off with noUnvote: false.
      await tester.tap(favButton);
      await tester.pumpAndSettle();

      expect(api.voteCalls, [
        (postId: 101, score: 1, noUnvote: true),
        (postId: 101, score: 1, noUnvote: false),
      ]);
      expect(synced.last.isFavorited, isFalse);
      expect(synced.last.score, 100);
      expect(synced.last.preloadedDetail?.ourScore, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'PostViewerScreen favorite button auto-downloads when downloadOnFavorite is true and never downloads on unfavorite',
    (tester) async {
      final (accounts, settings) = await _repos(signedIn: true);
      await settings.setDownloadOnFavorite(true);
      final api = _StubViewerApi({101: _detail(101)}, const []);
      final downloader = _StubDownloader();
      final queue = PostDownloadQueue(downloadService: downloader);
      addTearDown(queue.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: PostViewerScreen(
            posts: [_summary(101, score: 100, fav: 50)],
            initialIndex: 0,
            accountRepository: accounts,
            settingsRepository: settings,
            apiClient: api,
            downloadService: downloader,
            postDownloadQueue: queue,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final favButton = find.byKey(const ValueKey('post_favorite_button'));
      await tester.ensureVisible(favButton);
      await tester.pumpAndSettle();
      await tester.tap(favButton);
      await tester.pumpAndSettle();
      expect(downloader.calls, 1);
      expect(find.byIcon(Icons.download_done_rounded), findsOneWidget);

      // Unfavoriting does NOT trigger a download.
      await tester.tap(favButton);
      await tester.pumpAndSettle();
      expect(downloader.calls, 1);

      // Re-favoriting an already downloaded post in the same session does NOT duplicate.
      await tester.tap(favButton);
      await tester.pumpAndSettle();
      expect(downloader.calls, 1);
      expect(tester.takeException(), isNull);
    },
  );
}

class _PrefetchTrackingViewerApi extends _StubViewerApi {
  _PrefetchTrackingViewerApi(Map<int, PostDetail> details)
    : super(details, const []);

  final Set<int> prefetchedCommentPostIds = <int>{};

  @override
  Future<dynamic> getEndpointJson({
    required SiteAccount account,
    required String path,
    Map<String, dynamic>? queryParameters,
    bool requireAuth = false,
    String authErrorMessage = 'Sign in to access this section.',
    CancelToken? cancelToken,
    ApiRequestPriority priority = ApiRequestPriority.normal,
  }) async {
    if (path == '/comments.json') {
      final rawIds = '${queryParameters?['search[post_id]'] ?? ''}';
      for (final token in rawIds.split(',')) {
        final parsed = int.tryParse(token.trim());
        if (parsed != null) prefetchedCommentPostIds.add(parsed);
      }
      return const <dynamic>[];
    }
    return const <dynamic>[];
  }
}

class _LifecycleTrackingVideoBox extends StatefulWidget {
  const _LifecycleTrackingVideoBox({
    required this.postId,
    required this.onInit,
    required this.onDispose,
  });

  final int postId;
  final void Function(State state) onInit;
  final VoidCallback onDispose;

  @override
  State<_LifecycleTrackingVideoBox> createState() =>
      _LifecycleTrackingVideoBoxState();
}

class _LifecycleTrackingVideoBoxState
    extends State<_LifecycleTrackingVideoBox> {
  @override
  void initState() {
    super.initState();
    widget.onInit(this);
  }

  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    key: ValueKey('tracked_video_${widget.postId}'),
    height: 200,
  );
}

class _NotesCapViewerApi extends _StubViewerApi {
  _NotesCapViewerApi(Map<int, PostDetail> details) : super(details, const []);

  @override
  Future<dynamic> getEndpointJson({
    required SiteAccount account,
    required String path,
    Map<String, dynamic>? queryParameters,
    bool requireAuth = false,
    String authErrorMessage = 'Sign in to access this section.',
    CancelToken? cancelToken,
    ApiRequestPriority priority = ApiRequestPriority.normal,
  }) async {
    if (path == '/notes.json') {
      final postId = int.tryParse(
        '${queryParameters?['search[post_id]'] ?? 0}',
      );
      if (postId != null && postId > 0) {
        return [
          {
            'id': postId * 10,
            'post_id': postId,
            'x': 100,
            'y': 100,
            'width': 120,
            'height': 80,
            'body': 'Note for $postId',
            'is_active': true,
            'version': 1,
          },
        ];
      }
    }
    return const <dynamic>[];
  }
}
