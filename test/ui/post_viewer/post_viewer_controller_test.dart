import 'dart:async';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/history/view_history_repository.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/posts/post_download_queue.dart';
import 'package:e305/data/posts/post_downloader.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/posts/post_view_cache.dart';
import 'package:e305/ui/post_viewer/post_viewer_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingViewHistoryRepository extends ViewHistoryRepository {
  _RecordingViewHistoryRepository(AccountRepository accountRepository)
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

class _FakeApiClient extends E621ApiClient {
  int detailCalls = 0;
  int relatedCalls = 0;
  int userCalls = 0;

  Map<int, PostDetail> details = {};
  List<PostSummary> relatedResults = [];
  Map<int, String?> usernames = {};
  bool failUserLookup = false;
  bool failFavorite = false;
  PostVoteResult nextVoteResult = const PostVoteResult(
    score: 11,
    up: 12,
    down: -1,
    ourScore: 1,
  );
  PostDetail? nextFavResult;

  Future<PostDetail> Function(int postId, CancelToken? cancelToken)?
  customFetchDetail;

  @override
  Future<PostDetail> fetchPostDetail({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async {
    detailCalls++;
    if (customFetchDetail != null) {
      return customFetchDetail!(postId, cancelToken);
    }
    final detail = details[postId];
    if (detail == null) throw const ApiException('Not found', statusCode: 404);
    return detail;
  }

  @override
  Future<List<PostSummary>> fetchPostsByIds({
    required SiteAccount account,
    required List<int> ids,
    CancelToken? cancelToken,
  }) async {
    relatedCalls++;
    return relatedResults.where((p) => ids.contains(p.id)).toList();
  }

  @override
  Future<String?> fetchUsername({
    required SiteAccount account,
    required int userId,
    CancelToken? cancelToken,
  }) async {
    userCalls++;
    if (failUserLookup) throw const ApiException('User lookup failed');
    return usernames[userId];
  }

  final List<({int postId, int score, bool noUnvote})> voteCalls = [];
  bool failVote = false;

  @override
  Future<PostVoteResult> votePost({
    required SiteAccount account,
    required int postId,
    required int score,
    bool noUnvote = false,
    CancelToken? cancelToken,
  }) async {
    if (account.isAnonymous) {
      throw const ApiException('Unauthorized', statusCode: 401, isUnauthorized: true);
    }
    voteCalls.add((postId: postId, score: score, noUnvote: noUnvote));
    if (failVote) {
      throw const ApiException('Vote failed');
    }
    return nextVoteResult;
  }

  @override
  Future<PostDetail?> addFavorite({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async {
    if (failFavorite) throw const ApiException('Favorite failed');
    return nextFavResult;
  }

  @override
  Future<void> removeFavorite({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async {
    if (failFavorite) throw const ApiException('Unfavorite failed');
  }

  PostDetail? nextUpdateResult;
  final List<String> moderationActions = [];

  @override
  Future<PostDetail?> updatePost({
    required SiteAccount account,
    required int postId,
    required PostUpdateRequest request,
    CancelToken? cancelToken,
  }) async {
    final result = nextUpdateResult;
    if (result != null) {
      details[postId] = result;
    }
    return result;
  }

  @override
  Future<void> approvePost({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async {
    moderationActions.add('approve:$postId');
  }

  @override
  Future<void> unapprovePost({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async {
    moderationActions.add('unapprove:$postId');
  }

  @override
  Future<void> disapprovePost({
    required SiteAccount account,
    required int postId,
    required String reason,
    String? message,
    CancelToken? cancelToken,
  }) async {
    moderationActions.add('disapprove:$postId:$reason');
  }

  @override
  Future<void> deletePost({
    required SiteAccount account,
    required int postId,
    required String reason,
    bool moveFavorites = false,
    bool copySources = false,
    bool copyTags = false,
    CancelToken? cancelToken,
  }) async {
    moderationActions.add('delete:$postId:$reason');
  }

  @override
  Future<void> undeletePost({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async {
    moderationActions.add('undelete:$postId');
  }
}

class _FakeDownloader implements PostDownloadService {
  bool shouldFail = false;
  final List<int> downloadedPostIds = <int>[];

  @override
  Future<PostDownloadResult> downloadPost({
    required PostSummary summary,
    PostDetail? detail,
    void Function(double? progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    downloadedPostIds.add(summary.id);
    onProgress?.call(0.5);
    if (shouldFail) {
      throw const ApiException('Disk full');
    }
    onProgress?.call(1.0);
    return PostDownloadResult(
      fileName: 'e305_${summary.id}.png',
      destinationDescription: 'Saved to Photos (e305)',
    );
  }
}

PostSummary _summary(
  int id, {
  int score = 10,
  int favCount = 41,
  bool isFavorited = false,
}) {
  return PostSummary(
    id: id,
    fileExt: 'png',
    width: 800,
    height: 600,
    duration: null,
    previewUrl: 'https://static1.e926.net/p/$id.jpg',
    previewWebp: null,
    sampleUrl: 'https://static1.e926.net/s/$id.jpg',
    fileUrl: 'https://static1.e926.net/f/$id.png',
    score: score,
    favCount: favCount,
    isFavorited: isFavorited,
    rating: 's',
  );
}

PostDetail _detail(
  int id, {
  int score = 10,
  int favCount = 41,
  bool isFavorited = false,
  int? uploaderId = 500,
  String? uploaderName,
  int? parentId,
  List<int> childIds = const [],
}) {
  return PostDetail.fromJson({
    'id': id,
    'rating': 's',
    'file': {
      'width': 800,
      'height': 600,
      'ext': 'png',
      'size': 2048,
      'md5': 'md5_$id',
      'url': 'https://static1.e926.net/f/$id.png',
    },
    'score': {'up': score, 'down': 0, 'total': score},
    'fav_count': favCount,
    'is_favorited': isFavorited,
    'tags': {
      'artist': ['artist_one'],
      'species': ['fox'],
    },
    'relationships': {
      'parent_id': parentId,
      'children': childIds,
    },
    'uploader_id': uploaderId,
    'uploader_name': uploaderName,
  });
}

Future<AccountRepository> _makeAccountRepo({bool signedIn = false}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final repo = AccountRepository(prefs);
  await repo.load();
  await repo.saveAndActivate(
    host: signedIn ? 'e621.net' : 'e926.net',
    username: signedIn ? 'snuffy' : null,
    apiKey: signedIn ? 'api_key_123' : null,
  );
  return repo;
}

void main() {
  setUp(() {
    PostViewCache.instance.clear();
  });

  test('loadPost caches detail, batches parent/child previews, and caches uploader name', () async {
    final repo = await _makeAccountRepo();
    final api = _FakeApiClient()
      ..details = {
        1: _detail(1, uploaderId: 500, parentId: 10, childIds: [20, 21]),
        2: _detail(2, uploaderId: 500),
      }
      ..relatedResults = [_summary(10), _summary(20), _summary(21)]
      ..usernames = {500: 'uploader_name_one'};

    final controller = PostViewerController(
      initialPosts: [_summary(1), _summary(2)],
      initialIndex: 0,
      accountRepository: repo,
      apiClient: api,
    );

    await controller.loadPost(1);
    expect(controller.detailFor(1), isNotNull);
    expect(controller.relatedFor(1).parentPost?.id, 10);
    expect(controller.relatedFor(1).childPosts.map((p) => p.id), [20, 21]);
    expect(controller.uploaderNameFor(1), 'uploader_name_one');
    expect(api.detailCalls, 1);
    expect(api.relatedCalls, 1);
    expect(api.userCalls, 1);

    // Loading post 1 again uses cache
    await controller.loadPost(1);
    expect(api.detailCalls, 1);

    // Loading post 2 with same uploaderId reuses cached username without another /users call
    await controller.loadPost(2);
    expect(controller.uploaderNameFor(2), 'uploader_name_one');
    expect(api.userCalls, 1);
  });

  test('failed uploader lookup does not error the post and leaves uploaderName null', () async {
    final repo = await _makeAccountRepo();
    final api = _FakeApiClient()
      ..details = {1: _detail(1, uploaderId: 404)}
      ..failUserLookup = true;

    final controller = PostViewerController(
      initialPosts: [_summary(1)],
      initialIndex: 0,
      accountRepository: repo,
      apiClient: api,
    );

    await controller.loadPost(1);
    expect(controller.detailErrorFor(1), isNull);
    expect(controller.detailFor(1)?.uploaderId, 404);
    expect(controller.uploaderNameFor(1), isNull);
  });

  test('anonymous vote/fav returns requiresAuth and works immediately after switching account', () async {
    final repo = await _makeAccountRepo(signedIn: false);
    final api = _FakeApiClient()
      ..details = {1: _detail(1, score: 10, favCount: 41, isFavorited: false)}
      ..nextFavResult = _detail(1, score: 10, favCount: 42, isFavorited: true);

    final synced = <PostSummary>[];
    final controller = PostViewerController(
      initialPosts: [_summary(1, score: 10, favCount: 41)],
      initialIndex: 0,
      accountRepository: repo,
      apiClient: api,
      onPostUpdated: synced.add,
    );
    expect(controller.postUrlFor(1), 'https://e926.net/posts/1');

    expect((await controller.vote(1, 1)).status, PostActionStatus.requiresAuth);
    expect(
      (await controller.toggleFavorite(1)).status,
      PostActionStatus.requiresAuth,
    );

    // Switch to signed-in account dynamically
    await repo.saveAndActivate(
      host: 'e621.net',
      username: 'snuffy',
      apiKey: 'secret',
    );
    expect(controller.postUrlFor(1), 'https://e621.net/posts/1');

    final voteOutcome = await controller.vote(1, 1);
    expect(voteOutcome.status, PostActionStatus.ok);
    expect(controller.ourVoteFor(1), 1);
    expect(controller.posts.first.score, 11);
    expect(synced.last.score, 11);

    final favOutcome = await controller.toggleFavorite(1);
    expect(favOutcome.status, PostActionStatus.ok);
    expect(controller.posts.first.isFavorited, isTrue);
    expect(controller.posts.first.favCount, 42);
    expect(synced.last.favCount, 42);
  });

  test('unfavorite clamps at 0 and failed favorite preserves prior state', () async {
    final repo = await _makeAccountRepo(signedIn: true);
    final api = _FakeApiClient()
      ..details = {1: _detail(1, favCount: 0, isFavorited: true)};

    final controller = PostViewerController(
      initialPosts: [_summary(1, favCount: 0, isFavorited: true)],
      initialIndex: 0,
      accountRepository: repo,
      apiClient: api,
    );

    final outcome = await controller.toggleFavorite(1);
    expect(outcome.status, PostActionStatus.ok);
    expect(controller.posts.first.isFavorited, isFalse);
    expect(controller.posts.first.favCount, 0);

    // Failure should leave state intact
    api.failFavorite = true;
    final failOutcome = await controller.toggleFavorite(1);
    expect(failOutcome.status, PostActionStatus.error);
    expect(controller.posts.first.isFavorited, isFalse);
    expect(controller.posts.first.favCount, 0);
  });

  test(
    'toggleFavorite with upvoteOnFavorite upvotes on add and removes upvote on unfavorite when upvoted',
    () async {
      final repo = await _makeAccountRepo(signedIn: true);
      final api = _FakeApiClient()
        ..details = {1: _detail(1, score: 10, favCount: 5, isFavorited: false)}
        ..nextFavResult = _detail(1, score: 10, favCount: 6, isFavorited: true)
        ..nextVoteResult = const PostVoteResult(
          score: 11,
          up: 11,
          down: 0,
          ourScore: 1,
        );

      final synced = <PostSummary>[];
      final controller = PostViewerController(
        initialPosts: [_summary(1, score: 10, favCount: 5)],
        initialIndex: 0,
        accountRepository: repo,
        apiClient: api,
        onPostUpdated: synced.add,
      );
      await controller.loadPost(1);

      final addOutcome = await controller.toggleFavorite(
        1,
        upvoteOnFavorite: true,
      );
      expect(addOutcome.status, PostActionStatus.ok);
      expect(addOutcome.message, contains('upvoted'));
      expect(api.voteCalls, [(postId: 1, score: 1, noUnvote: true)]);
      expect(controller.posts.first.isFavorited, isTrue);
      expect(controller.posts.first.favCount, 6);
      expect(controller.posts.first.score, 11);
      expect(controller.ourVoteFor(1), 1);
      expect(synced.last.score, 11);
      expect(synced.last.preloadedDetail?.ourScore, 1);

      // Unfavoriting an already favorited & upvoted post removes the upvote too.
      api.nextVoteResult = const PostVoteResult(
        score: 10,
        up: 10,
        down: 0,
        ourScore: 0,
      );
      final removeOutcome = await controller.toggleFavorite(
        1,
        upvoteOnFavorite: true,
      );
      expect(removeOutcome.status, PostActionStatus.ok);
      expect(removeOutcome.message, 'Removed from favorites & upvote removed');
      expect(api.voteCalls, [
        (postId: 1, score: 1, noUnvote: true),
        (postId: 1, score: 1, noUnvote: false),
      ]);
      expect(controller.posts.first.isFavorited, isFalse);
      expect(controller.posts.first.favCount, 5);
      expect(controller.posts.first.score, 10);
      expect(controller.ourVoteFor(1), 0);
      expect(controller.detailFor(1)?.ourScore, 0);
      expect(synced.last.score, 10);
      expect(synced.last.isFavorited, isFalse);
      expect(synced.last.preloadedDetail?.ourScore, 0);
    },
  );

  test(
    'toggleFavorite with upvoteOnFavorite does not vote when unfavoriting neutral or downvoted posts, or when disabled',
    () async {
      final repo = await _makeAccountRepo(signedIn: true);

      // 1. Neutral (ourScore == 0) + favorited + upvoteOnFavorite: true -> no vote call.
      final neutralApi = _FakeApiClient()
        ..details = {
          1: _detail(1, score: 10, favCount: 5, isFavorited: true),
        };
      final neutralController = PostViewerController(
        initialPosts: [_summary(1, score: 10, favCount: 5, isFavorited: true)],
        initialIndex: 0,
        accountRepository: repo,
        apiClient: neutralApi,
      );
      await neutralController.loadPost(1);
      final neutralOutcome = await neutralController.toggleFavorite(
        1,
        upvoteOnFavorite: true,
      );
      expect(neutralOutcome.status, PostActionStatus.ok);
      expect(neutralOutcome.message, 'Removed from favorites');
      expect(neutralApi.voteCalls, isEmpty);
      expect(neutralController.posts.first.score, 10);
      expect(neutralController.ourVoteFor(1), 0);

      // 2. Downvoted (ourScore == -1) + favorited + upvoteOnFavorite: true -> no vote call.
      final downDetail = _detail(2, score: 9, favCount: 3, isFavorited: true)
          .copyWith(ourScore: -1);
      final downApi = _FakeApiClient()..details = {2: downDetail};
      final downController = PostViewerController(
        initialPosts: [
          _summary(2, score: 9, favCount: 3, isFavorited: true)
              .copyWith(preloadedDetail: downDetail),
        ],
        initialIndex: 0,
        accountRepository: repo,
        apiClient: downApi,
      );
      final downOutcome = await downController.toggleFavorite(
        2,
        upvoteOnFavorite: true,
      );
      expect(downOutcome.status, PostActionStatus.ok);
      expect(downOutcome.message, 'Removed from favorites');
      expect(downApi.voteCalls, isEmpty);
      expect(downController.posts.first.score, 9);
      expect(downController.ourVoteFor(2), -1);

      // 3. Upvoted (ourScore == 1) + favorited + upvoteOnFavorite: false -> no vote call.
      final disabledDetail = _detail(3, score: 15, favCount: 4, isFavorited: true)
          .copyWith(ourScore: 1);
      final disabledApi = _FakeApiClient()..details = {3: disabledDetail};
      final disabledController = PostViewerController(
        initialPosts: [
          _summary(3, score: 15, favCount: 4, isFavorited: true)
              .copyWith(preloadedDetail: disabledDetail),
        ],
        initialIndex: 0,
        accountRepository: repo,
        apiClient: disabledApi,
      );
      final disabledOutcome = await disabledController.toggleFavorite(
        3,
        upvoteOnFavorite: false,
      );
      expect(disabledOutcome.status, PostActionStatus.ok);
      expect(disabledOutcome.message, 'Removed from favorites');
      expect(disabledApi.voteCalls, isEmpty);
      expect(disabledController.posts.first.score, 15);
      expect(disabledController.ourVoteFor(3), 1);
    },
  );

  test(
    'toggleFavorite unfavorite rolls back on favorite API error and preserves vote on secondary unvote API error',
    () async {
      final repo = await _makeAccountRepo(signedIn: true);
      final upvotedDetail = _detail(4, score: 20, favCount: 7, isFavorited: true)
          .copyWith(ourScore: 1);
      final api = _FakeApiClient()
        ..details = {4: upvotedDetail}
        ..failFavorite = true;
      final controller = PostViewerController(
        initialPosts: [
          _summary(4, score: 20, favCount: 7, isFavorited: true)
              .copyWith(preloadedDetail: upvotedDetail),
        ],
        initialIndex: 0,
        accountRepository: repo,
        apiClient: api,
      );

      // Remove favorite fails -> nothing changed, no vote sent.
      final favFail = await controller.toggleFavorite(
        4,
        upvoteOnFavorite: true,
      );
      expect(favFail.status, PostActionStatus.error);
      expect(api.voteCalls, isEmpty);
      expect(controller.posts.first.isFavorited, isTrue);
      expect(controller.posts.first.favCount, 7);
      expect(controller.posts.first.score, 20);
      expect(controller.ourVoteFor(4), 1);

      // Remove favorite succeeds, secondary unvote fails -> unfavorited kept, vote stays 1 & score stays 20.
      api
        ..failFavorite = false
        ..failVote = true;
      final voteFail = await controller.toggleFavorite(
        4,
        upvoteOnFavorite: true,
      );
      expect(voteFail.status, PostActionStatus.ok);
      expect(voteFail.message, 'Removed from favorites');
      expect(api.voteCalls, [(postId: 4, score: 1, noUnvote: false)]);
      expect(controller.posts.first.isFavorited, isFalse);
      expect(controller.posts.first.favCount, 6);
      expect(controller.posts.first.score, 20);
      expect(controller.ourVoteFor(4), 1);
      expect(controller.detailFor(4)?.ourScore, 1);
    },
  );

  test('downloadPost tracks progress and completed/error states', () async {
    final repo = await _makeAccountRepo();
    final api = _FakeApiClient();
    final downloader = _FakeDownloader();

    final controller = PostViewerController(
      initialPosts: [_summary(1)],
      initialIndex: 0,
      accountRepository: repo,
      apiClient: api,
      downloadService: downloader,
    );

    final ok = await controller.downloadPost(1);
    expect(ok.status, PostActionStatus.ok);
    expect(controller.downloadStateFor(1).status, PostDownloadStatus.completed);
    expect(controller.downloadStateFor(1).message, contains('Photos (e305)'));

    downloader.shouldFail = true;
    final err = await controller.downloadPost(1);
    expect(err.status, PostActionStatus.error);
    expect(controller.downloadStateFor(1).status, PostDownloadStatus.error);
  });

  test('updatePost updates cached detail, refreshes related posts on parentId change, and notifies onPostUpdated', () async {
    final repo = await _makeAccountRepo(signedIn: true);
    final api = _FakeApiClient()
      ..details = {1: _detail(1, parentId: null)}
      ..relatedResults = [_summary(99)]
      ..nextUpdateResult = _detail(1, score: 25, parentId: 99);

    final updated = <PostSummary>[];
    final controller = PostViewerController(
      initialPosts: [_summary(1)],
      initialIndex: 0,
      accountRepository: repo,
      apiClient: api,
      onPostUpdated: updated.add,
    );

    await controller.loadPost(1);
    expect(controller.relatedFor(1).parentPost, isNull);

    final outcome = await controller.updatePost(
      1,
      const PostUpdateRequest(parentId: 99),
    );
    expect(outcome.status, PostActionStatus.ok);
    expect(controller.detailFor(1)?.parentId, 99);
    expect(controller.relatedFor(1).parentPost?.id, 99);
    expect(updated.last.score, 25);
  });

  test('staff moderation methods invoke API and refresh post detail', () async {
    final repo = await _makeAccountRepo(signedIn: true);
    final api = _FakeApiClient()..details = {1: _detail(1)};

    final controller = PostViewerController(
      initialPosts: [_summary(1)],
      initialIndex: 0,
      accountRepository: repo,
      apiClient: api,
    );

    expect((await controller.approvePost(1)).status, PostActionStatus.ok);
    expect((await controller.unapprovePost(1)).status, PostActionStatus.ok);
    expect(
      (await controller.disapprovePost(1, 'borderline_quality')).status,
      PostActionStatus.ok,
    );
    expect(
      (await controller.deletePost(1, 'Duplicate')).status,
      PostActionStatus.ok,
    );
    expect((await controller.undeletePost(1)).status, PostActionStatus.ok);
    expect(api.moderationActions, [
      'approve:1',
      'unapprove:1',
      'disapprove:1:borderline_quality',
      'delete:1:Duplicate',
      'undelete:1',
    ]);
    expect(api.detailCalls, greaterThanOrEqualTo(5));
  });

  test(
    'appendPosts deduplicates, hydrates cache, records page 2+ view history, syncs updates, and isolates download progress notifications',
    () async {
      final repo = await _makeAccountRepo(signedIn: true);
      final history = _RecordingViewHistoryRepository(repo);
      final api = _FakeApiClient()
        ..details = {
          1: _detail(1, score: 10, favCount: 5),
          2: _detail(2, score: 20, favCount: 8, isFavorited: false),
        }
        ..nextFavResult = _detail(2, score: 20, favCount: 9, isFavorited: true);
      final downloader = _FakeDownloader();
      final synced = <PostSummary>[];

      final controller = PostViewerController(
        initialPosts: [_summary(1)],
        initialIndex: 0,
        accountRepository: repo,
        apiClient: api,
        downloadService: downloader,
        viewHistoryRepository: history,
        onPostUpdated: synced.add,
      );
      addTearDown(controller.dispose);
      addTearDown(history.dispose);

      // Append duplicate + new post with preloaded detail.
      final preloaded2 = _detail(2, score: 20, favCount: 8, uploaderName: 'p2_up');
      final appended = controller.appendPosts([
        _summary(1),
        PostSummary(
          id: 2,
          fileExt: 'png',
          width: 800,
          height: 600,
          duration: null,
          previewUrl: 'https://static1.e926.net/p/2.jpg',
          previewWebp: null,
          sampleUrl: 'https://static1.e926.net/s/2.jpg',
          fileUrl: 'https://static1.e926.net/f/2.png',
          score: 20,
          favCount: 8,
          isFavorited: false,
          rating: 's',
          preloadedDetail: preloaded2,
        ),
      ]);
      expect(appended.map((p) => p.id), [2]);
      expect(controller.posts.map((p) => p.id), [1, 2]);
      expect(controller.detailFor(2), isNotNull);
      expect(controller.uploaderNameFor(2), 'p2_up');

      // Moving to page 2+ post records view history.
      controller.setCurrentIndex(1);
      expect(history.recordedIds, [1, 2]);

      // Favoriting page 2+ post syncs onPostUpdated & PostViewCache.
      final favOutcome = await controller.toggleFavorite(2);
      expect(favOutcome.status, PostActionStatus.ok);
      expect(synced.last.id, 2);
      expect(synced.last.isFavorited, isTrue);
      expect(synced.last.favCount, 9);
      final activeAccount = repo.activeAccount!;
      expect(PostViewCache.instance.getDetail(activeAccount, 2)?.isFavorited, isTrue);
      expect(PostViewCache.instance.getPostSummary(activeAccount, 2)?.favCount, 9);

      // Downloading page 2+ post updates downloadStatesListenable WITHOUT firing
      // main ChangeNotifier listeners.
      var mainNotifies = 0;
      var downloadNotifies = 0;
      controller.addListener(() => mainNotifies++);
      controller.downloadStatesListenable.addListener(() => downloadNotifies++);

      final dlOutcome = await controller.downloadPost(2);
      expect(dlOutcome.status, PostActionStatus.ok);
      expect(controller.downloadStateFor(2).status, PostDownloadStatus.completed);
      expect(mainNotifies, 0);
      expect(downloadNotifies, greaterThanOrEqualTo(3));
    },
  );

  test(
    'PostViewCache stays updated across vote, toggleFavorite, and updatePost',
    () async {
      final repo = await _makeAccountRepo(signedIn: true);
      final account = repo.activeAccount!;
      final api = _FakeApiClient()
        ..details = {1: _detail(1, score: 10, favCount: 5, isFavorited: false)}
        ..nextVoteResult = const PostVoteResult(
          score: 11,
          up: 11,
          down: 0,
          ourScore: 1,
        )
        ..nextFavResult = _detail(1, score: 11, favCount: 6, isFavorited: true)
        ..nextUpdateResult = _detail(
          1,
          score: 15,
          favCount: 6,
          isFavorited: true,
        );

      final controller = PostViewerController(
        initialPosts: [_summary(1, score: 10, favCount: 5)],
        initialIndex: 0,
        accountRepository: repo,
        apiClient: api,
      );
      addTearDown(controller.dispose);

      await controller.loadPost(1);
      await controller.vote(1, 1);
      expect(PostViewCache.instance.getDetail(account, 1)?.scoreTotal, 11);
      expect(PostViewCache.instance.getDetail(account, 1)?.ourScore, 1);
      expect(PostViewCache.instance.getPostSummary(account, 1)?.score, 11);

      await controller.toggleFavorite(1);
      expect(PostViewCache.instance.getDetail(account, 1)?.isFavorited, isTrue);
      expect(PostViewCache.instance.getPostSummary(account, 1)?.favCount, 6);

      await controller.updatePost(1, const PostUpdateRequest(tagString: 'fox'));
      expect(PostViewCache.instance.getDetail(account, 1)?.scoreTotal, 15);
      expect(PostViewCache.instance.getPostSummary(account, 1)?.score, 15);
    },
  );

  test(
    'account switch clears per-account details, vote state, usernames, related posts and reloads active post',
    () async {
      final repo = await _makeAccountRepo(signedIn: true);
      final api = _FakeApiClient()
        ..details = {
          1: _detail(1, uploaderId: 500, parentId: 10),
          2: _detail(2, uploaderId: 500),
        }
        ..relatedResults = [_summary(10)]
        ..usernames = {500: 'account_a_uploader'};

      final controller = PostViewerController(
        initialPosts: [_summary(1), _summary(2)],
        initialIndex: 0,
        accountRepository: repo,
        apiClient: api,
      );
      addTearDown(controller.dispose);

      await controller.loadPost(1);
      await controller.loadPost(2);
      await controller.vote(1, 1);
      expect(controller.detailFor(2), isNotNull);
      expect(controller.ourVoteFor(1), 1);
      expect(controller.uploaderNameFor(1), 'account_a_uploader');
      expect(controller.relatedFor(1).parentPost?.id, 10);

      final callsBeforeSwitch = api.detailCalls;
      // Switch to a different account.
      api.usernames = {500: 'account_b_uploader'};
      await repo.saveAndActivate(
        host: 'e621.net',
        username: 'other_user',
        apiKey: 'other_key',
      );
      // Let async reload of active post finish.
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(controller.detailFor(2), isNull);
      expect(controller.ourVoteFor(1), 0);
      expect(api.detailCalls, greaterThan(callsBeforeSwitch));
    },
  );

  test(
    'loadPost recovers after error, allows forceRefresh to supersede in-flight load, and resets ourVote to 0',
    () async {
      final repo = await _makeAccountRepo(signedIn: true);
      final firstLoad = Completer<PostDetail>();
      var callNumber = 0;
      final api = _FakeApiClient()
        ..customFetchDetail = (postId, cancelToken) async {
          callNumber++;
          if (callNumber == 1) {
            throw const ApiException('Temporary failure');
          }
          if (callNumber == 2) {
            return firstLoad.future;
          }
          return _detail(postId, score: 50);
        };

      final controller = PostViewerController(
        initialPosts: [_summary(1)],
        initialIndex: 0,
        accountRepository: repo,
        apiClient: api,
      );
      addTearDown(controller.dispose);

      // First call errors -> loading flag must clear so retry works.
      await controller.loadPost(1);
      expect(controller.isLoadingDetail(1), isFalse);
      expect(controller.detailErrorFor(1), 'Temporary failure');

      // Start an in-flight load, then supersede it with forceRefresh: true.
      final staleFuture = controller.loadPost(1);
      expect(controller.isLoadingDetail(1), isTrue);

      await controller.vote(1, 1);
      expect(controller.ourVoteFor(1), 1);

      await controller.loadPost(1, forceRefresh: true);
      expect(controller.isLoadingDetail(1), isFalse);
      expect(controller.detailFor(1)?.scoreTotal, 50);
      // Server returned ourScore == 0 -> must overwrite stale vote state.
      expect(controller.ourVoteFor(1), 0);

      // Complete stale load after superseding -> must not overwrite or crash.
      firstLoad.complete(_detail(1, score: 999));
      await staleFuture;
      expect(controller.detailFor(1)?.scoreTotal, 50);
    },
  );

  test(
    'bounds _detailsById around currentIndex on long sessions (>90 posts)',
    () async {
      final repo = await _makeAccountRepo();
      final api = _FakeApiClient();
      final posts = <PostSummary>[
        for (var i = 1; i <= 120; i++)
          PostSummary(
            id: i,
            fileExt: 'png',
            width: 800,
            height: 600,
            duration: null,
            previewUrl: null,
            previewWebp: null,
            sampleUrl: null,
            fileUrl: 'https://static1.e926.net/f/$i.png',
            score: 1,
            favCount: 1,
            isFavorited: false,
            rating: 's',
            preloadedDetail: _detail(i),
          ),
      ];
      final controller = PostViewerController(
        initialPosts: posts,
        initialIndex: 0,
        accountRepository: repo,
        apiClient: api,
      );
      addTearDown(controller.dispose);

      controller.setCurrentIndex(115);
      // Distant post #1 should be evicted, nearby post #115 retained.
      expect(controller.detailFor(1), isNull);
      expect(controller.detailFor(115), isNotNull);
    },
  );

  test(
    'toggleFavorite with downloadOnFavorite downloads on false->true only, never on unfavorite, and avoids duplicate downloads',
    () async {
      final repo = await _makeAccountRepo(signedIn: true);
      final api = _FakeApiClient()
        ..details = {1: _detail(1, score: 10, favCount: 5, isFavorited: false)}
        ..nextFavResult = _detail(1, score: 10, favCount: 6, isFavorited: true);
      final downloader = _FakeDownloader();
      final queue = PostDownloadQueue(downloadService: downloader);
      addTearDown(queue.dispose);

      final controller = PostViewerController(
        initialPosts: [_summary(1, score: 10, favCount: 5)],
        initialIndex: 0,
        accountRepository: repo,
        apiClient: api,
        downloadService: downloader,
        postDownloadQueue: queue,
      );
      addTearDown(controller.dispose);
      await controller.loadPost(1);

      // Favorite (false -> true) with downloadOnFavorite: true triggers download.
      final favOutcome = await controller.toggleFavorite(
        1,
        downloadOnFavorite: true,
      );
      expect(favOutcome.status, PostActionStatus.ok);
      expect(favOutcome.message, 'Added to favorites & downloading');
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(downloader.downloadedPostIds, [1]);
      expect(controller.downloadStateFor(1).status, PostDownloadStatus.completed);

      // Unfavorite (true -> false) MUST NEVER trigger download.
      final unfavOutcome = await controller.toggleFavorite(
        1,
        downloadOnFavorite: true,
      );
      expect(unfavOutcome.status, PostActionStatus.ok);
      expect(unfavOutcome.message, 'Removed from favorites');
      await Future<void>.delayed(Duration.zero);
      expect(downloader.downloadedPostIds, [1]);

      // Re-favoriting a post already downloaded in this session avoids duplicate download.
      final reFavOutcome = await controller.toggleFavorite(
        1,
        downloadOnFavorite: true,
      );
      expect(reFavOutcome.status, PostActionStatus.ok);
      expect(reFavOutcome.message, 'Added to favorites');
      await Future<void>.delayed(Duration.zero);
      expect(downloader.downloadedPostIds, [1]);
    },
  );
}
