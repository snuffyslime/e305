import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/ui/post_viewer/post_details_panel.dart';
import 'package:e305/ui/post_viewer/post_viewer_controller.dart';
import 'package:e305/ui/post_viewer/tag_category_colors.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/dtext_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _HoldHttpAdapter implements HttpClientAdapter {
  final List<Completer<ResponseBody>> pending = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    final completer = Completer<ResponseBody>();
    pending.add(completer);
    return completer.future;
  }

  void completeAllEmpty() {
    for (final completer in pending) {
      if (!completer.isCompleted) {
        completer.complete(
          ResponseBody.fromBytes(
            Uint8List.fromList(utf8.encode('[]')),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          ),
        );
      }
    }
  }

  @override
  void close({bool force = false}) {}
}

PostSummary _summary(int id, {int score = 140, int favCount = 88}) {
  return PostSummary(
    id: id,
    fileExt: 'webm',
    width: 1920,
    height: 1080,
    duration: 18.5,
    previewUrl: null,
    previewWebp: null,
    sampleUrl: null,
    fileUrl: 'https://static1.e621.net/data/orig.webm',
    score: score,
    favCount: favCount,
    isFavorited: true,
    rating: 's',
  );
}

PostDetail _detail() {
  return PostDetail.fromJson({
    'id': 4005902,
    'created_at': '2023-05-01T10:00:00.000Z',
    'updated_at': '2023-05-02T12:30:00.000Z',
    'rating': 's',
    'file': {
      'width': 1920,
      'height': 1080,
      'ext': 'webm',
      'size': 2621440,
      'md5': 'abc123def456',
      'url': 'https://static1.e621.net/data/orig.webm',
    },
    'score': {'up': 150, 'down': -10, 'total': 140},
    'fav_count': 88,
    'is_favorited': true,
    'tags': {
      'artist': ['cool_artist'],
      'copyright': ['my_series'],
      'character': ['hero_fox'],
      'species': ['fox'],
      'general': ['blue_sky'],
      'meta': ['hi_res'],
      'lore': ['ancient_lore'],
      'invalid': ['bad_tag'],
    },
    'flags': {'flagged': true, 'rating_locked': true},
    'sources': [
      'https://furaffinity.net/view/123',
      '-https://dead.example/old',
      'Commission note',
    ],
    'relationships': {
      'parent_id': 4005900,
      'children': [4005903],
    },
    'uploader_id': 999,
    'description': 'Commission for a friend! Thanks for watching.',
    'duration': 18.5,
  });
}

void main() {
  test('tagCategoryColor matches exact canonical e621 web dark colors', () {
    expect(
      tagCategoryColor(PostTagCategory.artist, Brightness.dark),
      const Color(0xFFF2AC08),
    );
    expect(
      tagCategoryColor(PostTagCategory.copyright, Brightness.dark),
      const Color(0xFFE866E8),
    );
    expect(
      tagCategoryColor(PostTagCategory.character, Brightness.dark),
      const Color(0xFF00AA00),
    );
    expect(
      tagCategoryColor(PostTagCategory.species, Brightness.dark),
      const Color(0xFFED5D1F),
    );
    expect(
      tagCategoryColor(PostTagCategory.general, Brightness.dark),
      const Color(0xFFB4C7D9),
    );
    expect(
      tagCategoryColor(PostTagCategory.meta, Brightness.dark),
      const Color(0xFFFFFFFF),
    );
    expect(
      tagCategoryColor(PostTagCategory.lore, Brightness.dark),
      const Color(0xFF3CB371),
    );
    expect(
      tagCategoryColor(PostTagCategory.invalid, Brightness.dark),
      const Color(0xFFFF3D3D),
    );
  });

  testWidgets(
    'PostDetailsPanel renders actions, artist/uploader, parent/child, grouped e621 tags, metadata, and sources',
    (tester) async {
      final tappedTags = <String>[];
      final copiedTags = <String>[];
      final openedSources = <String>[];
      final copiedText = <String>[];
      PostSummary? openedRelated;
      var upvoted = false;
      var downvoted = false;
      var favorited = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: Scaffold(
            body: SingleChildScrollView(
              child: PostDetailsPanel(
                summary: _summary(4005902),
                detail: _detail(),
                isLoadingDetail: false,
                detailError: null,
                onRetryDetail: () {},
                relatedState: RelatedPostsState(
                  parentPost: _summary(4005900, score: 50, favCount: 12),
                  childPosts: [_summary(4005903, score: 75, favCount: 20)],
                ),
                uploaderName: 'snuffy_uploader',
                ourVote: 1,
                isVoting: false,
                isTogglingFavorite: false,
                onUpvote: () => upvoted = true,
                onDownvote: () => downvoted = true,
                onToggleFavorite: () => favorited = true,
                onTagTap: tappedTags.add,
                onTagLongPress: copiedTags.add,
                onOpenRelatedPost: (post) => openedRelated = post,
                onOpenSourceUrl: openedSources.add,
                onCopyText: (_, text) => copiedText.add(text),
              ),
            ),
          ),
        ),
      );

      // Action buttons & counts (upvotes, downvotes, favorites only — no duplicate top-bar actions)
      expect(find.text('150'), findsOneWidget);
      expect(find.text('10'), findsOneWidget);
      expect(find.text('88'), findsOneWidget);
      expect(find.byKey(const ValueKey('post_copy_link_button')), findsNothing);
      expect(find.byKey(const ValueKey('post_edit_button')), findsNothing);
      expect(find.byKey(const ValueKey('post_download_button')), findsNothing);
      final favIcon = tester.widget<Icon>(
        find.descendant(
          of: find.byKey(const ValueKey('post_favorite_button')),
          matching: find.byIcon(Icons.favorite_rounded),
        ),
      );
      expect(favIcon.color, favoriteHeartColor(Brightness.dark));
      await tester.tap(find.byKey(const ValueKey('post_upvote_button')));
      await tester.tap(find.byKey(const ValueKey('post_downvote_button')));
      await tester.tap(find.byKey(const ValueKey('post_favorite_button')));
      expect(upvoted, isTrue);
      expect(downvoted, isTrue);
      expect(favorited, isTrue);

      // Description appears ABOVE Artist & Uploader, can be copied, and can be collapsed/expanded
      expect(find.text('Description'), findsOneWidget);
      expect(
        find.text('Commission for a friend! Thanks for watching.'),
        findsOneWidget,
      );
      final descriptionTop = tester.getTopLeft(find.text('Description')).dy;
      final artistTop = tester.getTopLeft(find.text('Artist')).dy;
      expect(descriptionTop, lessThan(artistTop));
      await tester.tap(find.byKey(const ValueKey('copy_description_button')));
      expect(
        copiedText,
        contains('Commission for a friend! Thanks for watching.'),
      );

      final collapseBtn = find.byKey(
        const ValueKey('collapse_description_button'),
      );
      expect(collapseBtn, findsOneWidget);
      await tester.tap(collapseBtn);
      await tester.pumpAndSettle();
      expect(
        find.text('Commission for a friend! Thanks for watching.'),
        findsNothing,
      );
      await tester.tap(collapseBtn);
      await tester.pumpAndSettle();
      expect(
        find.text('Commission for a friend! Thanks for watching.'),
        findsOneWidget,
      );

      // Relationships appear ABOVE Artist & Uploader
      expect(find.text('Relationships'), findsOneWidget);
      final relationshipsTop = tester
          .getTopLeft(find.text('Relationships'))
          .dy;
      final artistSectionTop = tester.getTopLeft(find.text('Artist')).dy;
      expect(relationshipsTop, lessThan(artistSectionTop));

      // Artist & Uploader both render as colored tag chips even with 1 entry
      expect(find.byType(ActionChip), findsNothing);
      final artistChip = find.byKey(const ValueKey('artist_chip_cool_artist'));
      expect(artistChip, findsOneWidget);
      expect(find.text('cool_artist'), findsOneWidget);
      final artistText = tester.widget<Text>(
        find.descendant(of: artistChip, matching: find.byType(Text)),
      );
      expect(
        artistText.style?.color,
        tagCategoryColor(PostTagCategory.artist, Brightness.dark),
      );

      final uploaderChip = find.byKey(const ValueKey('uploader_chip'));
      expect(uploaderChip, findsOneWidget);
      final uploaderText = tester.widget<Text>(
        find.descendant(of: uploaderChip, matching: find.byType(Text)),
      );
      expect(uploaderText.data, 'snuffy_uploader');
      expect(uploaderText.style?.color, uploaderTagColor(Brightness.dark));
      await tester.ensureVisible(uploaderChip);
      await tester.tap(uploaderChip);
      expect(tappedTags, contains('user:snuffy_uploader'));
      await tester.longPress(uploaderChip);
      expect(copiedTags, contains('user:snuffy_uploader'));

      // Parent & Child posts
      expect(find.text('Parent post'), findsOneWidget);
      expect(find.text('Child posts (1)'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('related_post_4005900')));
      await tester.tap(find.byKey(const ValueKey('related_post_4005900')));
      expect(openedRelated?.id, 4005900);

      // Grouped tags & e621 colors (Artist is omitted since it lives in Artist & Uploader)
      expect(find.byKey(const ValueKey('tag_group_artist')), findsNothing);
      expect(find.byKey(const ValueKey('tag_group_species')), findsOneWidget);
      expect(find.byKey(const ValueKey('tag_group_meta')), findsOneWidget);
      expect(find.byKey(const ValueKey('tag_group_copyright')), findsOneWidget);

      final speciesChip = find.byKey(const ValueKey('tag_chip_fox'));
      await tester.ensureVisible(speciesChip);
      await tester.tap(speciesChip);
      expect(tappedTags, contains('fox'));
      await tester.longPress(speciesChip);
      expect(copiedTags, contains('fox'));

      // File metadata
      expect(find.text('1920 × 1080'), findsOneWidget);
      expect(find.text('WEBM'), findsOneWidget);
      expect(find.text('2.5 MB'), findsOneWidget);
      expect(find.text('Safe'), findsOneWidget);
      expect(find.text('abc123def456'), findsOneWidget);
      expect(find.text('Flagged'), findsOneWidget);

      // Sources: valid link launches, struck/plain do not launch but can copy
      final validSource = find.text('https://furaffinity.net/view/123');
      await tester.ensureVisible(validSource);
      await tester.tap(validSource);
      expect(openedSources, ['https://furaffinity.net/view/123']);

      final struckSource = find.text('-https://dead.example/old');
      await tester.ensureVisible(struckSource);
      await tester.tap(struckSource);
      expect(openedSources, ['https://furaffinity.net/view/123']);

      final copySourceBtn = find.byKey(const ValueKey('copy_source_1'));
      await tester.ensureVisible(copySourceBtn);
      await tester.tap(copySourceBtn);
      expect(copiedText, contains('-https://dead.example/old'));
    },
  );

  testWidgets('falls back to User #<id> and Unknown artist when missing', (tester) async {
    final minimalDetail = PostDetail.fromJson({
      'id': 55,
      'file': {'width': 100, 'height': 100, 'ext': 'png', 'size': 1000},
      'uploader_id': 777,
      'tags': <String, dynamic>{},
      'sources': <String>[],
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(brightness: Brightness.light),
        home: Scaffold(
          body: SingleChildScrollView(
            child: PostDetailsPanel(
              summary: _summary(55),
              detail: minimalDetail,
              isLoadingDetail: false,
              detailError: null,
              onRetryDetail: () {},
              relatedState: const RelatedPostsState(),
              uploaderName: null,
              ourVote: 0,
              isVoting: false,
              isTogglingFavorite: false,
              onUpvote: () {},
              onDownvote: () {},
              onToggleFavorite: () {},
              onTagTap: (_) {},
              onTagLongPress: (_) {},
              onOpenRelatedPost: (_) {},
              onOpenSourceUrl: (_) {},
              onCopyText: (_, _) {},
            ),
          ),
        ),
      ),
    );

    expect(find.text('Description'), findsNothing);
    expect(find.text('Unknown artist'), findsOneWidget);
    expect(find.text('User #777'), findsOneWidget);
    expect(find.text('Parent post'), findsNothing);
    expect(find.text('No sources listed'), findsOneWidget);
  });

  testWidgets('Light-mode favorited heart uses favoriteHeartColor(Brightness.light)', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(brightness: Brightness.light),
        home: Scaffold(
          body: SingleChildScrollView(
            child: PostDetailsPanel(
              summary: _summary(55),
              detail: _detail(),
              isLoadingDetail: false,
              detailError: null,
              onRetryDetail: () {},
              relatedState: const RelatedPostsState(),
              uploaderName: 'u',
              ourVote: 0,
              isVoting: false,
              isTogglingFavorite: false,
              onUpvote: () {},
              onDownvote: () {},
              onToggleFavorite: () {},
              onTagTap: (_) {},
              onTagLongPress: (_) {},
              onOpenRelatedPost: (_) {},
              onOpenSourceUrl: (_) {},
              onCopyText: (_, _) {},
            ),
          ),
        ),
      ),
    );

    final lightFavIcon = tester.widget<Icon>(
      find.descendant(
        of: find.byKey(const ValueKey('post_favorite_button')),
        matching: find.byIcon(Icons.favorite_rounded),
      ),
    );
    expect(lightFavIcon.color, favoriteHeartColor(Brightness.light));
  });

  testWidgets('hides unavailable parent and child posts completely', (
    tester,
  ) async {
    final detailWithRelations = PostDetail.fromJson({
      'id': 4005902,
      'file': {'width': 100, 'height': 100, 'ext': 'png', 'size': 1000},
      'relationships': {
        'parent_id': 9001,
        'children': [9002, 9003],
      },
      'tags': <String, dynamic>{},
      'sources': <String>[],
    });

    // When neither parent nor children are available, omit Relationships entirely
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(brightness: Brightness.dark),
        home: Scaffold(
          body: SingleChildScrollView(
            child: PostDetailsPanel(
              summary: _summary(4005902),
              detail: detailWithRelations,
              isLoadingDetail: false,
              detailError: null,
              onRetryDetail: () {},
              relatedState: const RelatedPostsState(
                parentPost: null,
                childPosts: [],
                isLoading: false,
              ),
              uploaderName: null,
              ourVote: 0,
              isVoting: false,
              isTogglingFavorite: false,
              onUpvote: () {},
              onDownvote: () {},
              onToggleFavorite: () {},
              onTagTap: (_) {},
              onTagLongPress: (_) {},
              onOpenRelatedPost: (_) {},
              onOpenSourceUrl: (_) {},
              onCopyText: (_, _) {},
            ),
          ),
        ),
      ),
    );

    expect(find.text('Relationships'), findsNothing);
    expect(find.textContaining('unavailable'), findsNothing);

    // When only 1 of 2 children is available and parent is unavailable, show only the available child
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(brightness: Brightness.dark),
        home: Scaffold(
          body: SingleChildScrollView(
            child: PostDetailsPanel(
              summary: _summary(4005902),
              detail: detailWithRelations,
              isLoadingDetail: false,
              detailError: null,
              onRetryDetail: () {},
              relatedState: RelatedPostsState(
                parentPost: null,
                childPosts: [_summary(9002)],
                isLoading: false,
              ),
              uploaderName: null,
              ourVote: 0,
              isVoting: false,
              isTogglingFavorite: false,
              onUpvote: () {},
              onDownvote: () {},
              onToggleFavorite: () {},
              onTagTap: (_) {},
              onTagLongPress: (_) {},
              onOpenRelatedPost: (_) {},
              onOpenSourceUrl: (_) {},
              onCopyText: (_, _) {},
            ),
          ),
        ),
      ),
    );

    expect(find.text('Relationships'), findsOneWidget);
    expect(find.text('Parent post'), findsNothing);
    expect(find.text('Child posts (1)'), findsOneWidget);
    expect(find.byKey(const ValueKey('related_post_9002')), findsOneWidget);
    expect(find.textContaining('unavailable'), findsNothing);
  });

  testWidgets(
    'PostDetailsPanel renders Edit categories button and Staff Moderation bar only for approvers',
    (tester) async {
      var editCatsTapped = false;
      var approveTapped = false;
      var disapproveTapped = false;
      var deleteTapped = false;

      final pendingDetail = PostDetail.fromJson({
        'id': 4005902,
        'rating': 's',
        'file': {
          'width': 1000,
          'height': 800,
          'ext': 'png',
          'size': 2000,
          'url': 'https://static1.e621.net/data/orig.png',
        },
        'tags': {'species': ['fox']},
        'flags': {'pending': true},
        'sources': const <String>[],
      });

      // Non-approver: Edit categories visible, Staff Moderation hidden.
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: Scaffold(
            body: SingleChildScrollView(
              child: PostDetailsPanel(
                summary: _summary(4005902),
                detail: pendingDetail,
                isLoadingDetail: false,
                detailError: null,
                onRetryDetail: () {},
                relatedState: const RelatedPostsState(),
                uploaderName: 'u',
                ourVote: 0,
                isVoting: false,
                isTogglingFavorite: false,
                onUpvote: () {},
                onDownvote: () {},
                onToggleFavorite: () {},
                onEditTagCategories: () => editCatsTapped = true,
                canModeratePost: false,
                onTagTap: (_) {},
                onTagLongPress: (_) {},
                onOpenRelatedPost: (_) {},
                onOpenSourceUrl: (_) {},
                onCopyText: (_, _) {},
              ),
            ),
          ),
        ),
      );

      expect(
        find.byKey(const ValueKey('edit_tag_categories_button')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('staff_moderation_bar')), findsNothing);

      await tester.ensureVisible(
        find.byKey(const ValueKey('edit_tag_categories_button')),
      );
      await tester.tap(find.byKey(const ValueKey('edit_tag_categories_button')));
      expect(editCatsTapped, isTrue);

      // Approver on pending post: Staff Moderation bar shows Approve / Disapprove / Delete.
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: Scaffold(
            body: SingleChildScrollView(
              child: PostDetailsPanel(
                summary: _summary(4005902),
                detail: pendingDetail,
                isLoadingDetail: false,
                detailError: null,
                onRetryDetail: () {},
                relatedState: const RelatedPostsState(),
                uploaderName: 'u',
                ourVote: 0,
                isVoting: false,
                isTogglingFavorite: false,
                onUpvote: () {},
                onDownvote: () {},
                onToggleFavorite: () {},
                canModeratePost: true,
                onApprovePost: () => approveTapped = true,
                onDisapprovePost: () => disapproveTapped = true,
                onDeletePost: () => deleteTapped = true,
                onTagTap: (_) {},
                onTagLongPress: (_) {},
                onOpenRelatedPost: (_) {},
                onOpenSourceUrl: (_) {},
                onCopyText: (_, _) {},
              ),
            ),
          ),
        ),
      );

      expect(find.byKey(const ValueKey('staff_moderation_bar')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('staff_approve_button')));
      await tester.tap(find.byKey(const ValueKey('staff_disapprove_button')));
      await tester.tap(find.byKey(const ValueKey('staff_delete_button')));
      expect(approveTapped, isTrue);
      expect(disapproveTapped, isTrue);
      expect(deleteTapped, isTrue);
    },
  );

  testWidgets(
    'PostDetailsPanel never shows loading indicators while metadata, staff disapprovals, flags, pools, or comments load',
    (tester) async {
      // 1. Detail still loading (detail == null) -> no loading spinner.
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: Scaffold(
            body: SingleChildScrollView(
              child: PostDetailsPanel(
                summary: _summary(4005999),
                detail: null,
                isLoadingDetail: true,
                detailError: null,
                onRetryDetail: () {},
                relatedState: const RelatedPostsState(isLoading: true),
                uploaderName: null,
                ourVote: 0,
                isVoting: false,
                isTogglingFavorite: false,
                onUpvote: () {},
                onDownvote: () {},
                onToggleFavorite: () {},
                onTagTap: (_) {},
                onTagLongPress: (_) {},
                onOpenRelatedPost: (_) {},
                onOpenSourceUrl: (_) {},
                onCopyText: (_, _) {},
              ),
            ),
          ),
        ),
      );

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);

      // 2. Pending + flagged + pooled post with staff moderation and live API
      // calls in flight -> zero spinners or loading labels anywhere in panel.
      final adapter = _HoldHttpAdapter();
      final dio = Dio()..httpClientAdapter = adapter;
      final apiClient = E621ApiClient(
        dio: dio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        retryDelay: Duration.zero,
      );
      final staffAccount = SiteAccount(
        id: 'staff-1',
        host: 'https://e926.net',
        username: 'janitor',
        apiKey: 'secret',
      );
      final pendingFlaggedDetail = PostDetail.fromJson({
        'id': 4005999,
        'rating': 's',
        'file': {
          'width': 1000,
          'height': 800,
          'ext': 'png',
          'size': 2000,
          'url': 'https://static1.e621.net/data/orig.png',
        },
        'tags': {'species': ['fox']},
        'flags': {'pending': true, 'flagged': true},
        'pools': [42],
        'sources': const <String>[],
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: Scaffold(
            body: SingleChildScrollView(
              child: PostDetailsPanel(
                summary: _summary(4005999),
                detail: pendingFlaggedDetail,
                isLoadingDetail: false,
                detailError: null,
                onRetryDetail: () {},
                relatedState: const RelatedPostsState(isLoading: true),
                uploaderName: 'uploader_a',
                ourVote: 0,
                isVoting: false,
                isTogglingFavorite: false,
                onUpvote: () {},
                onDownvote: () {},
                onToggleFavorite: () {},
                canModeratePost: true,
                onApprovePost: () {},
                onDisapprovePost: () {},
                onDeletePost: () {},
                apiClient: apiClient,
                account: staffAccount,
                autoLoadComments: true,
                onTagTap: (_) {},
                onTagLongPress: (_) {},
                onOpenRelatedPost: (_) {},
                onOpenSourceUrl: (_) {},
                onCopyText: (_, _) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const ValueKey('staff_moderation_bar')), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.textContaining('Loading disapprovals'), findsNothing);
      expect(find.textContaining('Loading flag'), findsNothing);

      adapter.completeAllEmpty();
      await tester.pumpAndSettle();
      dio.close();
    },
  );

  testWidgets(
    'PostDetailsPanel renders DTextView in collapsed state for long >280 char descriptions with [quote]H5. ...[/quote] and preserves Show more/less toggle',
    (tester) async {
      const longDesc =
          '[quote]H5. "The worst she can say is NO..." [animation][/quote]\n\n'
          '"@kekeflipnote":http://www.youtube.com/@kekeflipnote\n\n'
          'Line 3 extra context about the animation pipeline and frame timing.\n'
          'Line 4 additional artist notes so this description exceeds 280 characters easily.\n'
          'Line 5 credits and tools used.\n'
          'Line 6 thank you for watching!\n'
          'Line 7 final line beyond threshold.';
      expect(longDesc.length, greaterThan(280));

      final detail = PostDetail.fromJson({
        'id': 6494053,
        'rating': 's',
        'description': longDesc,
        'file': {
          'width': 1280,
          'height': 720,
          'ext': 'mp4',
          'size': 204800,
          'url': 'https://static1.e926.net/data/6494053.mp4',
        },
        'tags': {'species': ['fox']},
        'sources': const <String>[],
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
          home: Scaffold(
            body: SingleChildScrollView(
              child: PostDetailsPanel(
                summary: _summary(6494053),
                detail: detail,
                isLoadingDetail: false,
                detailError: null,
                onRetryDetail: () {},
                relatedState: const RelatedPostsState(),
                uploaderName: 'u',
                ourVote: 0,
                isVoting: false,
                isTogglingFavorite: false,
                onUpvote: () {},
                onDownvote: () {},
                onToggleFavorite: () {},
                onTagTap: (_) {},
                onTagLongPress: (_) {},
                onOpenRelatedPost: (_) {},
                onOpenSourceUrl: (_) {},
                onCopyText: (_, _) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Collapsed state already uses DTextView (no raw [quote] or raw H5.).
      expect(find.byType(DTextView), findsWidgets);
      expect(find.textContaining('[quote]'), findsNothing);
      expect(find.textContaining('H5.'), findsNothing);
      expect(
        find.text('"The worst she can say is NO..." [animation]'),
        findsOneWidget,
      );
      expect(find.text('@kekeflipnote'), findsOneWidget);

      final toggleBtn = find.byKey(const ValueKey('toggle_description_button'));
      expect(toggleBtn, findsOneWidget);
      expect(find.text('Show more'), findsOneWidget);

      await tester.ensureVisible(toggleBtn);
      await tester.tap(toggleBtn);
      await tester.pumpAndSettle();
      expect(find.text('Show less'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
