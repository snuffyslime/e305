import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/accounts/user_permissions.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/notes/post_notes_api.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/post_viewer/post_comments_section.dart';
import 'package:e305/ui/post_viewer/post_editor_sheet.dart';
import 'package:e305/ui/post_viewer/post_flag_and_appeals_sheets.dart';
import 'package:e305/ui/post_viewer/post_notes_overlay.dart';
import 'package:e305/ui/post_viewer/post_replacements_sheet.dart';
import 'package:e305/ui/post_viewer/post_versions_sheet.dart';
import 'package:e305/ui/post_viewer/post_viewer_screen.dart';
import 'package:e305/ui/post_viewer/similar_posts_carousel.dart';
import 'package:e305/ui/tags/tag_autocomplete.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/bottom_chrome.dart';
import 'package:e305/ui/widgets/expressive_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MatrixMockAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    if (path == '/comments.json') {
      return _json([
        {
          'id': 901,
          'post_id': 4200,
          'creator_id': 10,
          'creator_name': 'snuffy',
          'body': 'Detailed shading and dynamic pose!',
          'score': 12,
          'is_hidden': false,
          'is_sticky': false,
          'do_not_bump_post': false,
          'created_at': '2026-11-22T06:00:00.000Z',
          'updated_at': '2026-11-22T06:00:00.000Z',
          'updater_id': 10,
          'updater_name': 'snuffy',
          'vote': 1,
        },
      ]);
    }
    if (path == '/post_versions.json') {
      return _json([
        {
          'id': 301,
          'post_id': 4200,
          'version': 2,
          'updater_id': 10,
          'updater_name': 'snuffy',
          'added_tags': ['standing', 'night_sky'],
          'removed_tags': ['sitting'],
          'added_locked_tags': const <String>[],
          'removed_locked_tags': const <String>[],
          'rating': 's',
          'rating_changed': true,
          'parent_id': 4199,
          'parent_changed': true,
          'source': 'https://example.org/art',
          'source_changed': true,
          'description': 'Updated description',
          'description_changed': true,
          'reason': 'Fix tags and rating',
          'is_hidden': false,
          'updated_at': '2026-11-22T08:00:00.000Z',
        },
      ]);
    }
    if (path == '/appeals.json') {
      return _json([
        {
          'id': 501,
          'post_id': 4200,
          'creator_id': 10,
          'creator_name': 'snuffy',
          'reason': 'Artist granted permission on portfolio.',
          'response': 'Under review by staff.',
          'status': 'pending',
          'qtype': 'appeal',
          'disp_id': 'A501',
          'created_at': '2026-11-22T07:00:00.000Z',
          'updated_at': '2026-11-22T07:00:00.000Z',
        },
      ]);
    }
    if (path == '/post_replacements.json') {
      return _json([
        {
          'id': 601,
          'post_id': 4200,
          'creator_id': 10,
          'creator_name': 'snuffy',
          'approver_id': null,
          'file_ext': 'png',
          'file_size': 2048000,
          'image_width': 2400,
          'image_height': 1800,
          'md5': 'new_md5_601',
          'status': 'pending',
          'reason': 'Higher resolution source from artist.',
          'source': 'https://example.org/hires.png',
          'created_at': '2026-11-22T07:30:00.000Z',
          'updated_at': '2026-11-22T07:30:00.000Z',
        },
      ]);
    }
    if (path == '/note_versions.json') {
      return _json({
        'note_versions': [
          {
            'id': 801,
            'note_id': 701,
            'post_id': 4200,
            'version': 1,
            'updater_id': 10,
            'updater_name': 'snuffy',
            'x': 100,
            'y': 100,
            'width': 180,
            'height': 120,
            'body': 'Translated speech bubble',
            'is_active': true,
            'updated_at': '2026-11-22T07:00:00.000Z',
          },
        ],
      });
    }
    if (path == '/notes.json') {
      return _json([
        {
          'id': 701,
          'post_id': 4200,
          'x': 100,
          'y': 100,
          'width': 180,
          'height': 120,
          'body': 'Translated speech bubble',
          'is_active': true,
          'version': 1,
        },
      ]);
    }
    if (path == '/posts/4200/similar/artist.json' ||
        path == '/posts/4200/similar/tags.json') {
      return _json([
        {
          'post': {
            'id': 4201,
            'rating': 's',
            'file': {
              'width': 800,
              'height': 600,
              'ext': 'png',
              'url': 'https://static1.e926.net/data/4201.png',
            },
            'preview': {'url': null},
            'sample': {'url': null},
            'score': {'up': 18, 'down': 0, 'total': 18},
            'fav_count': 24,
            'is_favorited': false,
          },
          'score': 0.94,
        },
      ]);
    }
    if (path == '/iqdb_queries.json') {
      return _json([
        {
          'post_id': 4202,
          'score': 96.4,
          'post': {
            'posts': {
              'id': 4202,
              'rating': 'e',
              'file': {
                'width': 800,
                'height': 600,
                'ext': 'gif',
                'url': 'https://static1.e926.net/data/4202.gif',
              },
              'preview': {'url': null},
              'sample': {'url': null},
              'score': {'up': 120, 'down': 2, 'total': 118},
              'fav_count': 40,
              'is_favorited': false,
            },
          },
        },
      ]);
    }
    if (path == '/post_flags.json') {
      return _json(const <Object>[]);
    }
    return _json(const <Object>[]);
  }

  ResponseBody _json(Object body) => ResponseBody.fromString(
    jsonEncode(body),
    200,
    headers: {
      Headers.contentTypeHeader: ['application/json; charset=utf-8'],
    },
  );

  @override
  void close({bool force = false}) {}
}

class _StubViewerApi extends E621ApiClient {
  _StubViewerApi({required this.detail, required Dio dio})
    : super(
        dio: dio,
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        retryDelay: Duration.zero,
      );

  final PostDetail detail;

  @override
  Future<PostDetail> fetchPostDetail({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async => detail;

  @override
  Future<List<PostSummary>> fetchPostsByIds({
    required SiteAccount account,
    required Iterable<int> ids,
    CancelToken? cancelToken,
  }) async => [
    const PostSummary(
      id: 4199,
      fileExt: 'png',
      width: 800,
      height: 600,
      duration: null,
      previewUrl: null,
      previewWebp: null,
      sampleUrl: null,
      fileUrl: null,
      score: 30,
      favCount: 40,
      isFavorited: false,
      rating: 's',
    ),
  ];

  @override
  Future<Map<String, int>> fetchTagCategories({
    required SiteAccount account,
    required Iterable<String> tagNames,
    CancelToken? cancelToken,
  }) async => const {};

  @override
  Future<List<TagSuggestion>> autocompleteTags({
    required SiteAccount account,
    required String query,
    CancelToken? cancelToken,
  }) async => const [];
}

({String label, ThemeData theme}) _themeSpec(String name) => switch (name) {
  'Light' => (label: 'Light', theme: buildAppTheme(brightness: Brightness.light)),
  'Dark' => (label: 'Dark', theme: buildAppTheme(brightness: Brightness.dark)),
  _ => (
    label: 'AMOLED',
    theme: buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
  ),
};

void _expectDesignAuditClean(WidgetTester tester, String contextLabel) {
  final ex = tester.takeException();
  if (ex != null) {
    // ignore: avoid_print
    print('AUDIT_EX($contextLabel): $ex');
  }
  expect(
    ex,
    isNull,
    reason: '$contextLabel: unexpected exception / RenderFlex overflow',
  );
  expect(
    find.byType(ElevatedButton),
    findsNothing,
    reason: '$contextLabel: ElevatedButton is banned by DESIGN.md',
  );
  for (final element in find.byType(ListTile).evaluate()) {
    final tile = element.widget as ListTile;
    expect(
      tile.dense,
      isNot(true),
      reason: '$contextLabel: ListTile(${tile.key}) has dense: true',
    );
  }
  for (final element in find.byType(SwitchListTile).evaluate()) {
    final tile = element.widget as SwitchListTile;
    expect(
      tile.dense,
      isNot(true),
      reason: '$contextLabel: SwitchListTile(${tile.key}) has dense: true',
    );
  }
  for (final element in find.byType(CheckboxListTile).evaluate()) {
    final tile = element.widget as CheckboxListTile;
    expect(
      tile.dense,
      isNot(true),
      reason: '$contextLabel: CheckboxListTile(${tile.key}) has dense: true',
    );
  }
  for (final element in find.byType(TextField).evaluate()) {
    final field = element.widget as TextField;
    final inSharedSearchBar = find
        .ancestor(
          of: find.byWidget(field),
          matching: find.byType(AppBottomSearchBar),
        )
        .evaluate()
        .isNotEmpty;
    if (inSharedSearchBar) continue;
    expect(
      field.decoration?.isDense,
      isNot(true),
      reason: '$contextLabel: TextField(${field.key}) has isDense: true',
    );
  }
  for (final element in find.byType(FittedBox).evaluate()) {
    final box = element.widget as FittedBox;
    if (box.fit == BoxFit.scaleDown) {
      final wrapsText = find
          .descendant(of: find.byWidget(box), matching: find.byType(Text))
          .evaluate()
          .isNotEmpty;
      expect(
        wrapsText,
        isFalse,
        reason: '$contextLabel: FittedBox(scaleDown) wraps Text (${box.key})',
      );
    }
  }
  for (final element in find.byType(Text).evaluate()) {
    final text = element.widget as Text;
    final size = text.style?.fontSize;
    if (size != null) {
      expect(
        size,
        greaterThanOrEqualTo(11.0),
        reason: '$contextLabel: Text("${text.data}") fontSize $size < 11sp',
      );
    }
  }
  for (final element in find.byType(IconButton).evaluate()) {
    final btn = element.widget as IconButton;
    final inSharedSearchBar = find
        .ancestor(
          of: find.byWidget(btn),
          matching: find.byType(AppBottomSearchBar),
        )
        .evaluate()
        .isNotEmpty;
    final minDim = inSharedSearchBar ? 40.0 : 44.0;
    expect(
      btn.visualDensity,
      isNot(VisualDensity.compact),
      reason: '$contextLabel: IconButton(${btn.key}) uses VisualDensity.compact',
    );
    final box = element.renderObject as RenderBox?;
    if (box != null && box.hasSize) {
      expect(
        box.size.width,
        greaterThanOrEqualTo(minDim),
        reason: '$contextLabel: IconButton(${btn.key}) width ${box.size.width} < ${minDim}dp',
      );
      expect(
        box.size.height,
        greaterThanOrEqualTo(minDim),
        reason: '$contextLabel: IconButton(${btn.key}) height ${box.size.height} < ${minDim}dp',
      );
    }
  }
}

void main() {
  final account = SiteAccount(
    id: 'acc_matrix',
    host: 'https://e926.net',
    username: 'snuffy',
    apiKey: 'secret_key',
  );
  const memberPerms = UserPermissions(
    userId: 10,
    username: 'snuffy',
    level: 20,
    levelString: 'Member',
  );
  const summary = PostSummary(
    id: 4200,
    fileExt: 'png',
    width: 1200,
    height: 900,
    duration: null,
    previewUrl: null,
    previewWebp: null,
    sampleUrl: null,
    fileUrl: null,
    score: 42,
    favCount: 88,
    isFavorited: true,
    rating: 'q',
  );
  final detail = PostDetail.fromJson({
    'id': 4200,
    'rating': 'q',
    'description':
        'A very detailed description that exceeds the two-hundred-eighty character '
        'truncation threshold so that toggle_description_button renders cleanly '
        'across narrow 320dp viewports at 2.0x text scale without shrinking or '
        'clipping any controls. Second paragraph with extra details about '
        'lighting, framing, palette, and composition for verification.',
    'file': {
      'width': 1200,
      'height': 900,
      'ext': 'png',
      'size': 1024000,
      'md5': 'abc4200',
      'url': null,
    },
    'score': {'up': 45, 'down': -3, 'total': 42},
    'fav_count': 88,
    'is_favorited': true,
    'tags': {
      'artist': ['cool_artist'],
      'character': ['maple_fox'],
      'species': ['fox'],
      'general': ['standing', 'night_sky', 'detailed_background'],
    },
    'sources': ['https://example.org/artwork/4200'],
    'relationships': {
      'parent_id': 4199,
      'children': [4202],
      'has_active_children': true,
    },
    'uploader_id': 10,
    'uploader_name': 'snuffy',
  });

  testWidgets(
    'PostViewerScreen + PostDetailsPanel + PostFloatingActionDock + SimilarPostsCarousel + Comments pass {Light, Dark, AMOLED} x 320x568 @ 2.0x with >=44dp controls',
    (tester) async {
      addTearDown(tester.view.reset);

      for (final themeName in const ['Light', 'Dark', 'AMOLED']) {
        final themeEntry = _themeSpec(themeName);
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final accounts = AccountRepository(prefs);
        final settings = SettingsRepository(prefs);
        await accounts.load();
        await settings.load();
        await accounts.saveAndActivate(
          host: 'e926.net',
          username: 'snuffy',
          apiKey: 'secret_key',
        );

        final dio = Dio()..httpClientAdapter = _MatrixMockAdapter();
        final api = _StubViewerApi(detail: detail, dio: dio);

        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            theme: themeEntry.theme,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                textScaler: TextScaler.linear(2.0),
              ),
              child: PostViewerScreen(
                posts: const [summary],
                initialIndex: 0,
                accountRepository: accounts,
                settingsRepository: settings,
                apiClient: api,
                onDismissFromFeed: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final label = 'PostViewer(${themeEntry.label})';
        _expectDesignAuditClean(tester, '$label top');

        // Verify all 5 AppBar IconButtons are exactly 44x44.
        for (final key in const [
          ValueKey('appbar_not_interested_button'),
          ValueKey('appbar_share_button'),
          ValueKey('appbar_copy_link_button'),
          ValueKey('appbar_edit_button'),
          ValueKey('appbar_download_button'),
        ]) {
          final finder = find.byKey(key);
          expect(finder, findsOneWidget, reason: '$label missing $key');
          final size = tester.getSize(finder);
          expect(size.width, 44.0, reason: '$label $key width != 44');
          expect(size.height, 44.0, reason: '$label $key height != 44');
        }

        // Verify PostFloatingActionDock pills are >= 44dp tall and >= 44dp wide.
        for (final key in const [
          ValueKey('post_upvote_button'),
          ValueKey('post_downvote_button'),
          ValueKey('post_favorite_button'),
          ValueKey('post_action_reverse_search'),
          ValueKey('post_action_save_to_set'),
          ValueKey('post_action_favoriters'),
          ValueKey('post_action_set_avatar'),
        ]) {
          final finder = find.byKey(key);
          expect(finder, findsOneWidget, reason: '$label missing dock $key');
          final size = tester.getSize(finder);
          expect(
            size.width,
            greaterThanOrEqualTo(44.0),
            reason: '$label $key width < 44',
          );
          expect(
            size.height,
            greaterThanOrEqualTo(44.0),
            reason: '$label $key height < 44',
          );
        }

        // Scroll through PostDetailsPanel, toggle_description_button, and PostCommentsSection.
        final phoneScroll = find.byKey(const ValueKey('post_viewer_phone_layout'));
        expect(phoneScroll, findsOneWidget);

        var foundToggle = false;
        var foundComments = false;

        for (var step = 0; step < 12; step++) {
          await tester.drag(phoneScroll, const Offset(0, -240));
          await tester.pumpAndSettle();
          _expectDesignAuditClean(tester, '$label scroll $step');
          if (!foundToggle &&
              find
                  .byKey(const ValueKey('toggle_description_button'))
                  .evaluate()
                  .isNotEmpty) {
            foundToggle = true;
            final toggleSize = tester.getSize(
              find.byKey(const ValueKey('toggle_description_button')),
            );
            expect(
              toggleSize.height,
              greaterThanOrEqualTo(44.0),
              reason: '$label toggle_description_button height < 44',
            );
          }
          if (!foundComments &&
              find.byType(PostCommentsSection).evaluate().isNotEmpty) {
            foundComments = true;
          }
        }
        expect(foundToggle, isTrue, reason: '$label toggle_description_button not seen');
        expect(foundComments, isTrue, reason: '$label PostCommentsSection not seen');
      }
    },
  );

  testWidgets(
    'PostViewer sheets, notes, versions, flags/appeals, replacements, and editor pass {Light, Dark, AMOLED} x 320x568 @ 2.0x',
    (tester) async {
      addTearDown(tester.view.reset);

      for (final themeName in const ['Light', 'Dark', 'AMOLED']) {
        final themeEntry = _themeSpec(themeName);
        final dio = Dio()..httpClientAdapter = _MatrixMockAdapter();
        final api = _StubViewerApi(detail: detail, dio: dio);
        final notesApi = PostNotesApi(api);
        final autocomplete = TagAutocompleteService(apiClient: api);
        const notes = [
          PostNoteItem(
            id: 701,
            postId: 4200,
            x: 100,
            y: 100,
            width: 180,
            height: 120,
            body: 'Translated speech bubble',
            isActive: true,
          ),
        ];

        Future<void> pumpBox(Widget child, {Size size = const Size(320, 568)}) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          await tester.pumpWidget(
            MaterialApp(
              key: UniqueKey(),
              theme: themeEntry.theme,
              home: MediaQuery(
                data: MediaQueryData(
                  size: size,
                  textScaler: const TextScaler.linear(2.0),
                ),
                child: child,
              ),
            ),
          );
          await tester.pumpAndSettle();
        }

        // 0. SimilarPostsCarousel (expanded with results + IQDB overlay badges)
        await pumpBox(
          Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: SimilarPostsCarousel(
                postId: 4200,
                account: account,
                apiClient: api,
                autoLoad: true,
                onOpenPost: (_, _) {},
              ),
            ),
          ),
        );
        _expectDesignAuditClean(tester, '${themeEntry.label} SimilarPostsCarousel');
        expect(find.byType(AppRatingBadge), findsOneWidget);

        // Switch to IQDB tab to verify similarity AppStatusPill + animated icon +
        // AppRatingBadge + score do not clip or collide at 320dp x 2.0x.
        final iqdbChip = find.text('Visual (IQDB)');
        await tester.ensureVisible(iqdbChip);
        await tester.tap(iqdbChip);
        await tester.pumpAndSettle();
        _expectDesignAuditClean(
          tester,
          '${themeEntry.label} SimilarPostsCarousel IQDB',
        );
        final simPillFinder = find.byKey(
          const ValueKey('similar_post_similarity_4202'),
        );
        final ratingFinder = find.byType(AppRatingBadge);
        expect(simPillFinder, findsOneWidget);
        expect(ratingFinder, findsOneWidget);
        final simRect = tester.getRect(simPillFinder);
        final ratingRect = tester.getRect(ratingFinder);
        expect(
          simRect.bottom,
          lessThan(ratingRect.top),
          reason: '${themeEntry.label} IQDB similarity pill overlaps rating badge',
        );

        // 1. Notes overlay (regular + comic mode) & Notes Manager adaptive sheet
        await pumpBox(
          Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                height: 240,
                child: PostNotesOverlay(
                  notes: notes,
                  imageWidth: 1200,
                  imageHeight: 900,
                  showNotes: true,
                  comicReadingMode: true,
                ),
              ),
            ),
          ),
        );
        _expectDesignAuditClean(tester, '${themeEntry.label} PostNotesOverlay');

        await pumpBox(
          Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () => showPostNotesManagerSheet(
                  context: context,
                  api: notesApi,
                  account: account,
                  postId: 4200,
                  imageWidth: 1200,
                  imageHeight: 900,
                  notes: notes,
                ),
                child: const Text('Notes'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Notes'));
        await tester.pumpAndSettle();
        _expectDesignAuditClean(tester, '${themeEntry.label} NotesManagerSheet');

        // 2. PostVersionsScreen
        await pumpBox(
          PostVersionsScreen(
            apiClient: api,
            account: account,
            initialPostId: 4200,
          ),
        );
        _expectDesignAuditClean(tester, '${themeEntry.label} PostVersionsScreen');

        // 3. Flag sheet & AppealsScreen
        await pumpBox(
          Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () => showFlagPostSheet(
                  context: context,
                  apiClient: api,
                  account: account,
                  postId: 4200,
                ),
                child: const Text('Flag'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Flag'));
        await tester.pumpAndSettle();
        _expectDesignAuditClean(tester, '${themeEntry.label} FlagPostSheet');

        await pumpBox(
          AppealsScreen(apiClient: api, account: account),
        );
        _expectDesignAuditClean(tester, '${themeEntry.label} AppealsScreen');

        // 4. Replacements sheet
        await pumpBox(
          Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () => showPostReplacementsSheet(
                  context: context,
                  apiClient: api,
                  account: account,
                  postId: 4200,
                ),
                child: const Text('Replacements'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Replacements'));
        await tester.pumpAndSettle();
        _expectDesignAuditClean(tester, '${themeEntry.label} ReplacementsSheet');

        // 5. PostEditorSheet (<600 phone fullscreen route & >=600 dialog)
        await pumpBox(
          Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () => showPostEditorSheet(
                  context: context,
                  detail: detail,
                  account: account,
                  permissions: memberPerms,
                  autocompleteService: autocomplete,
                  autocompleteDebounce: Duration.zero,
                  onSave: (_) async => null,
                ),
                child: const Text('EditorPhone'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('EditorPhone'));
        await tester.pumpAndSettle();
        _expectDesignAuditClean(tester, '${themeEntry.label} EditorPhone');

        await pumpBox(
          Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () => showPostEditorSheet(
                  context: context,
                  detail: detail,
                  account: account,
                  permissions: memberPerms,
                  autocompleteService: autocomplete,
                  autocompleteDebounce: Duration.zero,
                  onSave: (_) async => null,
                ),
                child: const Text('EditorDialog'),
              ),
            ),
          ),
          size: const Size(800, 700),
        );
        await tester.tap(find.text('EditorDialog'));
        await tester.pumpAndSettle();
        _expectDesignAuditClean(tester, '${themeEntry.label} EditorDialog');
      }
    },
  );
}
