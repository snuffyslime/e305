import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/notes/post_notes_api.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/listings/listing_scaffold_widgets.dart';
import 'package:e305/ui/post_viewer/post_details_panel.dart';
import 'package:e305/ui/post_viewer/post_media_view.dart';
import 'package:e305/ui/post_viewer/post_notes_overlay.dart';
import 'package:e305/ui/post_viewer/post_viewer_screen.dart';
import 'package:e305/ui/search/post_grid_tile.dart';
import 'package:e305/ui/search/search_screen.dart';
import 'package:e305/ui/settings/settings_sheet.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/expressive_ui.dart';
import 'package:e305/ui/wiki/help_pages_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FoldablePostsAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    final Object body;
    if (path.endsWith('/posts.json')) {
      body = {
        'posts': [
          for (var i = 1; i <= 4; i++)
            {
              'id': 3000 + i,
              'file': {
                'width': 800,
                'height': 800,
                'ext': 'png',
                'size': 12345,
                'url': 'https://static1.e926.net/data/${3000 + i}.png',
              },
              'preview': {
                'width': 150,
                'height': 150,
                'url': 'https://static1.e926.net/data/preview/${3000 + i}.jpg',
              },
              'sample': {
                'has': false,
                'width': 800,
                'height': 800,
                'url': null,
              },
              'score': {'up': 10, 'down': 0, 'total': 10},
              'fav_count': 5,
              'is_favorited': false,
              'rating': 's',
              'tags': {
                'general': ['fox'],
                'species': ['fox'],
                'character': <String>[],
                'copyright': <String>[],
                'artist': ['artist_$i'],
                'invalid': <String>[],
                'lore': <String>[],
                'meta': <String>[],
              },
              'relationships': {
                'parent_id': null,
                'has_children': false,
                'children': <int>[],
              },
              'sources': <String>[],
              'description': '',
            },
        ],
      };
    } else if (path.contains('/posts/')) {
      body = {
        'post': {
          'id': 3001,
          'file': {
            'width': 800,
            'height': 800,
            'ext': 'png',
            'size': 12345,
            'url': null,
          },
          'preview': {'width': 150, 'height': 150, 'url': null},
          'sample': {'has': false, 'width': 800, 'height': 800, 'url': null},
          'score': {'up': 10, 'down': 0, 'total': 10},
          'fav_count': 5,
          'is_favorited': false,
          'rating': 's',
          'tags': {
            'general': ['fox'],
            'species': ['fox'],
            'character': <String>[],
            'copyright': <String>[],
            'artist': ['artist_1'],
            'invalid': <String>[],
            'lore': <String>[],
            'meta': <String>[],
          },
          'relationships': {
            'parent_id': null,
            'has_children': false,
            'children': <int>[],
          },
          'sources': <String>[],
          'description': 'Foldable test description',
        },
      };
    } else {
      body = const <Object>[];
    }
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _StubFoldableViewerApi extends E621ApiClient {
  _StubFoldableViewerApi()
    : super(
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        retryDelay: Duration.zero,
      );

  @override
  Future<PostDetail> fetchPostDetail({
    required SiteAccount account,
    required int postId,
    CancelToken? cancelToken,
  }) async {
    return PostDetail.fromJson({
      'id': postId,
      'rating': 's',
      'description': 'Foldable viewer detail',
      'file': {
        'width': 1000,
        'height': 800,
        'ext': 'png',
        'size': 2048,
        'url': null,
      },
      'score': {'up': 12, 'down': 0, 'total': 12},
      'fav_count': 8,
      'is_favorited': false,
      'tags': {
        'species': ['fox'],
        'artist': ['tester'],
      },
      'sources': const <String>[],
      'relationships': {'parent_id': null, 'children': <int>[]},
    });
  }

  @override
  Future<String?> fetchUsername({
    required SiteAccount account,
    required int userId,
    CancelToken? cancelToken,
  }) async => 'tester';
}

Future<
  ({
    AccountRepository accountRepo,
    SettingsRepository settingsRepo,
    E621ApiClient api,
  })
>
_createTestRepos() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final accountRepo = AccountRepository(prefs);
  await accountRepo.load();
  await accountRepo.saveAndActivate(host: 'https://e926.net');
  final settingsRepo = SettingsRepository(prefs);
  await settingsRepo.load();
  final dio = Dio()..httpClientAdapter = _FoldablePostsAdapter();
  final api = E621ApiClient(
    dio: dio,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
  );
  return (accountRepo: accountRepo, settingsRepo: settingsRepo, api: api);
}

void _configurePixelFoldViewport(
  WidgetTester tester, {
  double hingeWidth = 0,
  DisplayFeatureState state = DisplayFeatureState.postureFlat,
  double? hingeLeftOverride,
  double boundsHeight = 882.87,
}) {
  // Pixel_10_Pro_Fold_2: 2076x2152 @ 390 dpi (2.4375x) = 851.69 x 882.87 dp.
  tester.view.physicalSize = const Size(2076, 2152);
  tester.view.devicePixelRatio = 2.4375;
  final hingeLeft =
      hingeLeftOverride ?? (hingeWidth > 0 ? 425.85 - hingeWidth / 2 : 425.85);
  tester.view.displayFeatures = [
    DisplayFeature(
      bounds: Rect.fromLTWH(hingeLeft, 0, hingeWidth, boundsHeight),
      type: DisplayFeatureType.hinge,
      state: state,
    ),
  ];
}

double _contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

void main() {
  group('Foldable DisplayFeature & Expressive UI primitives', () {
    testWidgets(
      'verticalHingeBounds, shouldUseTwoPane, and HingeAwareTwoPane align panes to 0dp and 24dp hinges',
      (tester) async {
        _configurePixelFoldViewport(tester, hingeWidth: 0);
        addTearDown(tester.view.reset);

        Rect? detectedHinge;
        bool? useTwoPane;

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) {
                detectedHinge = verticalHingeBounds(context);
                useTwoPane = shouldUseTwoPane(context);
                return Scaffold(
                  body: HingeAwareTwoPane(
                    left: Container(key: const ValueKey('left_pane')),
                    right: Container(key: const ValueKey('right_pane')),
                  ),
                );
              },
            ),
          ),
        );

        expect(detectedHinge, const Rect.fromLTWH(425.85, 0, 0, 882.87));
        expect(useTwoPane, isTrue);

        final leftRect = tester.getRect(
          find.byKey(const ValueKey('left_pane')),
        );
        final rightRect = tester.getRect(
          find.byKey(const ValueKey('right_pane')),
        );
        expect(leftRect.right, closeTo(425.85, 0.1));
        expect(rightRect.left, greaterThanOrEqualTo(425.85));

        // Now verify physical 24dp hinge gap clears the full hinge area.
        _configurePixelFoldViewport(tester, hingeWidth: 24);
        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            home: Scaffold(
              body: HingeAwareTwoPane(
                left: Container(key: const ValueKey('left_pane_gap')),
                right: Container(key: const ValueKey('right_pane_gap')),
              ),
            ),
          ),
        );

        final gapLeftRect = tester.getRect(
          find.byKey(const ValueKey('left_pane_gap')),
        );
        final gapRightRect = tester.getRect(
          find.byKey(const ValueKey('right_pane_gap')),
        );
        expect(gapLeftRect.right, closeTo(413.85, 0.1));
        expect(gapRightRect.left, closeTo(437.85, 0.1));
      },
    );

    testWidgets(
      'showAdaptiveModalSheet avoids vertical hinge on foldable and opens BottomSheet on compact phone',
      (tester) async {
        _configurePixelFoldViewport(tester);
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () => showAdaptiveModalSheet<void>(
                      context: context,
                      builder: (_) => const SizedBox(
                        key: ValueKey('adaptive_modal_content'),
                        height: 200,
                        child: Center(child: Text('Adaptive Content')),
                      ),
                    ),
                    child: const Text('Open Modal'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Modal'));
        await tester.pumpAndSettle();

        expect(find.byType(Dialog), findsOneWidget);
        final dialogContentRect = tester.getRect(
          find.byKey(const ValueKey('adaptive_modal_content')),
        );
        expect(dialogContentRect.left, greaterThanOrEqualTo(425.85));

        // Dismiss dialog, then verify compact phone opens ModalBottomSheet.
        Navigator.of(
          tester.element(find.byKey(const ValueKey('adaptive_modal_content'))),
        ).pop();
        await tester.pumpAndSettle();

        tester.view.displayFeatures = const [];
        tester.view.physicalSize = const Size(412, 900);
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open Modal'));
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsNothing);
        expect(find.byType(BottomSheet), findsOneWidget);
        final closedFraction = tester.widget<FractionallySizedBox>(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(FractionallySizedBox),
          ),
        );
        expect(closedFraction.heightFactor, 0.88);
        Navigator.of(
          tester.element(find.byKey(const ValueKey('adaptive_modal_content'))),
        ).pop();
        await tester.pumpAndSettle();

        // When keyboard viewInsets are active, showAdaptiveModalSheet keeps
        // FractionallySizedBox in the tree with heightFactor: null so child
        // State and FocusNode survive dynamic keyboard transitions.
        tester.view.viewInsets = const FakeViewPadding(bottom: 180);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Open Modal'));
        await tester.pumpAndSettle();
        final openFraction = tester.widget<FractionallySizedBox>(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(FractionallySizedBox),
          ),
        );
        expect(openFraction.heightFactor, isNull);
      },
    );

    testWidgets(
      'showAdaptiveModalSheet preserves stateful child State, TextField input, and FocusNode focus across dynamic viewInsets 0 -> 180 -> 0 -> 180 transitions',
      (tester) async {
        tester.view.displayFeatures = const [];
        tester.view.physicalSize = const Size(412, 900);
        tester.view.devicePixelRatio = 1.0;
        tester.view.viewInsets = FakeViewPadding.zero;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () => showAdaptiveModalSheet<void>(
                      context: context,
                      builder: (_) => const _AdaptiveModalStatefulChild(),
                    ),
                    child: const Text('Open Stateful Modal'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Stateful Modal'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        expect(
          tester
              .widget<FractionallySizedBox>(
                find.descendant(
                  of: find.byType(BottomSheet),
                  matching: find.byType(FractionallySizedBox),
                ),
              )
              .heightFactor,
          0.88,
        );

        await tester.tap(find.byKey(const ValueKey('adaptive_modal_toggle')));
        await tester.pump();
        expect(find.text('Count: 1 | Toggled: true'), findsOneWidget);

        final fieldFinder = find.byKey(
          const ValueKey('adaptive_modal_text_field'),
        );
        await tester.tap(fieldFinder);
        await tester.pump();
        await tester.enterText(fieldFinder, 'unsaved draft');
        await tester.pump();

        EditableText readEditable() => tester.widget<EditableText>(
          find.descendant(of: fieldFinder, matching: find.byType(EditableText)),
        );

        expect(readEditable().controller.text, 'unsaved draft');
        expect(readEditable().focusNode.hasFocus, isTrue);

        // Transition 1: 0 -> 180 (keyboard opens)
        tester.view.viewInsets = const FakeViewPadding(bottom: 180);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          tester
              .widget<FractionallySizedBox>(
                find.descendant(
                  of: find.byType(BottomSheet),
                  matching: find.byType(FractionallySizedBox),
                ),
              )
              .heightFactor,
          isNull,
        );
        expect(find.text('Count: 1 | Toggled: true'), findsOneWidget);
        expect(readEditable().controller.text, 'unsaved draft');
        expect(readEditable().focusNode.hasFocus, isTrue);

        // Transition 2: 180 -> 0 (keyboard closes)
        tester.view.viewInsets = FakeViewPadding.zero;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          tester
              .widget<FractionallySizedBox>(
                find.descendant(
                  of: find.byType(BottomSheet),
                  matching: find.byType(FractionallySizedBox),
                ),
              )
              .heightFactor,
          0.88,
        );
        expect(find.text('Count: 1 | Toggled: true'), findsOneWidget);
        expect(readEditable().controller.text, 'unsaved draft');
        expect(readEditable().focusNode.hasFocus, isTrue);

        // Transition 3: 0 -> 180 (keyboard re-opens)
        tester.view.viewInsets = const FakeViewPadding(bottom: 180);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          tester
              .widget<FractionallySizedBox>(
                find.descendant(
                  of: find.byType(BottomSheet),
                  matching: find.byType(FractionallySizedBox),
                ),
              )
              .heightFactor,
          isNull,
        );
        expect(find.text('Count: 1 | Toggled: true'), findsOneWidget);
        expect(readEditable().controller.text, 'unsaved draft');
        expect(readEditable().focusNode.hasFocus, isTrue);

        await tester.enterText(fieldFinder, 'unsaved draft + more');
        await tester.pump();
        expect(readEditable().controller.text, 'unsaved draft + more');
        expect(readEditable().focusNode.hasFocus, isTrue);
      },
    );

    testWidgets(
      'ExpressiveHeaderBar, ExpressiveDialog, ExpressiveEmptyState, ExpressiveErrorCard, and confirmExpressiveActionDialog render with MaterialShapes',
      (tester) async {
        bool? confirmed;
        var retried = false;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(
              brightness: Brightness.dark,
              useAmoledDark: true,
            ),
            home: Builder(
              builder: (context) => Scaffold(
                body: Column(
                  children: [
                    const ExpressiveHeaderBar(
                      icon: Icons.palette_outlined,
                      title: 'Header Title',
                      subtitle: 'Subtitle text',
                      badgeLabel: 'M3E',
                    ),
                    const ExpressiveEmptyState(
                      icon: Icons.inbox_outlined,
                      title: 'Nothing here',
                      subtitle: 'Try again later.',
                    ),
                    ExpressiveErrorCard(
                      message: 'Network timeout',
                      onRetry: () => retried = true,
                    ),
                    FilledButton(
                      onPressed: () async {
                        confirmed = await confirmExpressiveActionDialog(
                          context: context,
                          title: 'Delete item?',
                          message: 'This action cannot be undone.',
                          confirmLabel: 'Delete',
                          isDestructive: true,
                          icon: Icons.delete_outline_rounded,
                        );
                      },
                      child: const Text('Prompt Confirm'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        expect(tester.takeException(), isNull);
        expect(find.text('Header Title'), findsOneWidget);
        expect(find.text('M3E'), findsOneWidget);
        expect(find.text('Nothing here'), findsOneWidget);

        await tester.tap(find.text('Retry'));
        expect(retried, isTrue);

        await tester.tap(find.text('Prompt Confirm'));
        await tester.pumpAndSettle();
        expect(find.byType(ExpressiveDialog), findsOneWidget);

        await tester.tap(find.text('Delete'));
        await tester.pumpAndSettle();
        expect(confirmed, isTrue);
      },
    );
  });

  group('Foldable ergonomics across PostViewerScreen, SearchScreen, and SettingsSheet', () {
    testWidgets(
      'PostViewerScreen splits media and details cleanly around Pixel Fold vertical hinge in right and left-handed modes',
      (tester) async {
        _configurePixelFoldViewport(tester);
        addTearDown(tester.view.reset);

        final deps = await _createTestRepos();
        addTearDown(() {
          deps.accountRepo.dispose();
          deps.settingsRepo.dispose();
        });
        final api = _StubFoldableViewerApi();

        const post = PostSummary(
          id: 3001,
          fileExt: 'png',
          width: 1000,
          height: 800,
          duration: null,
          previewUrl: null,
          previewWebp: null,
          sampleUrl: null,
          fileUrl: null,
          score: 12,
          favCount: 8,
          isFavorited: false,
          rating: 's',
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: PostViewerScreen(
              posts: const [post],
              initialIndex: 0,
              accountRepository: deps.accountRepo,
              settingsRepository: deps.settingsRepo,
              apiClient: api,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('post_viewer_wide_layout')),
          findsOneWidget,
        );
        var mediaRect = tester.getRect(find.byType(PostMediaView));
        var detailsRect = tester.getRect(find.byType(PostDetailsPanel));
        expect(mediaRect.right, lessThanOrEqualTo(425.86));
        expect(detailsRect.left, greaterThanOrEqualTo(425.85));

        // Flip to left-handed mode: details move to left half, media to right half.
        await deps.settingsRepo.setLeftHandedMode(true);
        await tester.pumpAndSettle();

        mediaRect = tester.getRect(find.byType(PostMediaView));
        detailsRect = tester.getRect(find.byType(PostDetailsPanel));
        expect(detailsRect.right, lessThanOrEqualTo(425.86));
        expect(mediaRect.left, greaterThanOrEqualTo(425.85));
      },
    );

    testWidgets(
      'SearchScreen aligns floating dock to dominant thumb half on foldable and flanks vertical hinge with even columns',
      (tester) async {
        _configurePixelFoldViewport(tester);
        addTearDown(tester.view.reset);

        final deps = await _createTestRepos();
        addTearDown(() {
          deps.accountRepo.dispose();
          deps.settingsRepo.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(
              brightness: Brightness.dark,
              useAmoledDark: true,
            ),
            home: SearchScreen(
              accountRepository: deps.accountRepo,
              settingsRepository: deps.settingsRepo,
              apiClient: deps.api,
              enableOnboardingGuides: false,
              autocompleteDebounce: Duration.zero,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Auto grid resolves to 4 even columns across the center vertical hinge.
        final tileRects = [
          for (final element in find.byType(PostGridTile).evaluate())
            tester.getRect(find.byWidget(element.widget)),
        ];
        expect(tileRects, hasLength(4));
        // All 4 tiles sit on the first row and none cross the center 425.85 hinge.
        for (final rect in tileRects) {
          final crossesHinge = rect.left < 425.85 && rect.right > 425.85;
          expect(
            crossesHinge,
            isFalse,
            reason: 'Tile rect $rect crossed hinge',
          );
        }

        // Right-handed mode: SearchBar docks in right half (>= 425.85).
        var searchBarRect = tester.getRect(
          find.byKey(const ValueKey('search_bar_input')),
        );
        expect(searchBarRect.left, greaterThanOrEqualTo(425.85));

        // Enable all SearchBarButtons -> Split Action Dock activates cleanly inside right half.
        for (final btn in SearchBarButton.values) {
          await deps.settingsRepo.setSearchBarButtonVisible(btn, true);
        }
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('search_action_dock_pill')),
          findsOneWidget,
        );
        final dockPillRect = tester.getRect(
          find.byKey(const ValueKey('search_action_dock_pill')),
        );
        expect(dockPillRect.left, greaterThanOrEqualTo(425.85));

        // Left-handed mode: SearchBar & Split Action Dock move to left half (<= 425.85).
        await deps.settingsRepo.setLeftHandedMode(true);
        await tester.pumpAndSettle();
        searchBarRect = tester.getRect(
          find.byKey(const ValueKey('search_bar_input')),
        );
        expect(searchBarRect.right, lessThanOrEqualTo(425.86));
        expect(
          tester
              .getRect(find.byKey(const ValueKey('search_action_dock_pill')))
              .right,
          lessThanOrEqualTo(425.86),
        );
      },
    );

    testWidgets(
      'SettingsSheet never displays Light · AMOLED, preserves AMOLED category tile hairline, and uses HingeAwareTwoPane on foldables',
      (tester) async {
        tester.view.physicalSize = const Size(500, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final deps = await _createTestRepos();
        addTearDown(() {
          deps.accountRepo.dispose();
          deps.settingsRepo.dispose();
        });
        await deps.settingsRepo.setUseAmoledDark(true);

        // 1) Light theme: preview caption must NOT contain "AMOLED".
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.light),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () => showSettingsSheet(
                      context: context,
                      settingsRepository: deps.settingsRepo,
                    ),
                    child: const Text('Open Settings'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open Settings'));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('settings_category_appearance')),
        );
        await tester.pumpAndSettle();
        final previewFinder = find.byKey(
          const ValueKey('settings_live_appearance_preview'),
        );
        expect(previewFinder, findsOneWidget);
        expect(
          find.descendant(
            of: previewFinder,
            matching: find.textContaining('AMOLED'),
          ),
          findsNothing,
        );

        await tester.tap(find.byKey(const ValueKey('settings_close_button')));
        await tester.pumpAndSettle();

        // 2) AMOLED Dark theme: _SettingsCategoryTile Card preserves hairline border.
        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            theme: buildAppTheme(
              brightness: Brightness.dark,
              useAmoledDark: true,
            ),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () => showSettingsSheet(
                      context: context,
                      settingsRepository: deps.settingsRepo,
                    ),
                    child: const Text('Open Settings'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open Settings'));
        await tester.pumpAndSettle();

        final tileCard = tester.widget<Card>(
          find.descendant(
            of: find.byKey(const ValueKey('settings_category_appearance')),
            matching: find.byType(Card),
          ),
        );
        final tileShape = tileCard.shape! as RoundedRectangleBorder;
        expect(tileShape.side, isNot(BorderSide.none));
        expect(tileShape.side.width, greaterThan(0));

        await tester.tap(find.byKey(const ValueKey('settings_close_button')));
        await tester.pumpAndSettle();

        // 3) Pixel Fold unfolded with hinge: Two-Pane Master-Detail aligns on hinge.
        _configurePixelFoldViewport(tester);
        await tester.tap(find.text('Open Settings'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('settings_two_pane_layout')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('settings_live_appearance_preview')),
          findsOneWidget,
        );
        final categoriesRect = tester.getRect(
          find.byKey(const ValueKey('settings_categories_scroll')),
        );
        final detailsRect = tester.getRect(
          find.byKey(const ValueKey('settings_details_scroll_appearance')),
        );
        expect(categoriesRect.right, lessThanOrEqualTo(425.86));
        expect(detailsRect.left, greaterThanOrEqualTo(425.85));
      },
    );
  });

  group('Challenger 1 polish fixes', () {
    testWidgets(
      'PostGridTile constrains _OverlayPill inside 135dp tile without clipping or overlapping selection badge, and compacts short blurred tiles',
      (tester) async {
        const videoPost = PostSummary(
          id: 4001,
          width: 1500,
          height: 1000,
          fileExt: 'webm',
          score: 42,
          favCount: 15,
          rating: 's',
          duration: 725.0,
          previewUrl: null,
          previewWebp: null,
          sampleUrl: null,
          fileUrl: null,
          isFavorited: false,
        );
        const wideShortPost = PostSummary(
          id: 4002,
          width: 1500,
          height: 500,
          fileExt: 'png',
          score: 10,
          favCount: 3,
          rating: 'q',
          duration: null,
          previewUrl: null,
          previewWebp: null,
          sampleUrl: null,
          fileUrl: null,
          isFavorited: false,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 135,
                    child: PostGridTile(
                      key: const ValueKey('narrow_video_tile'),
                      post: videoPost,
                      badgeDensity: TileBadgeDensity.standard,
                      isSelectionMode: true,
                      onTap: () {},
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: 120,
                    child: PostGridTile(
                      key: const ValueKey('short_blurred_tile'),
                      post: wideShortPost,
                      isBlurredByBlacklist: true,
                      onTap: () {},
                    ),
                  ),
                ],
              ),
            ),
          ),
        );

        expect(tester.takeException(), isNull);

        final tileRect = tester.getRect(
          find.byKey(const ValueKey('narrow_video_tile')),
        );
        final selectRect = tester.getRect(
          find.byKey(const ValueKey('post_tile_select_badge_4001')),
        );
        final mediaPillFinder = find.descendant(
          of: find.byKey(const ValueKey('narrow_video_tile')),
          matching: find.text('WEBM 12:05'),
        );
        expect(mediaPillFinder, findsOneWidget);
        final mediaRect = tester.getRect(mediaPillFinder);
        expect(mediaRect.left, greaterThanOrEqualTo(tileRect.left));
        expect(mediaRect.left, greaterThan(selectRect.right));
        expect(mediaRect.overlaps(selectRect), isFalse);

        // Short wide blurred tile (120dp / 3.0 = 40dp < 56dp) uses compact icon-only badge.
        expect(
          find.byKey(const ValueKey('post_tile_blacklisted_compact_4002')),
          findsOneWidget,
        );
        expect(find.text('Blacklisted'), findsNothing);
      },
    );

    testWidgets(
      'PostNotesOverlay ComicBubbleThemeMode.dark under Light theme uses dark surface with AA light text contrast',
      (tester) async {
        const note = PostNoteItem(
          id: 501,
          postId: 10,
          x: 100,
          y: 100,
          width: 400,
          height: 200,
          body: 'Dark bubble on light theme',
          isActive: true,
          version: 1,
          creatorId: 1,
          creatorName: 'tester',
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.light),
            home: const Scaffold(
              body: SizedBox(
                width: 500,
                height: 500,
                child: PostNotesOverlay(
                  notes: [note],
                  imageWidth: 1000,
                  imageHeight: 1000,
                  comicReadingMode: true,
                  comicBubbleThemeMode: ComicBubbleThemeMode.dark,
                ),
              ),
            ),
          ),
        );

        final bubble = tester.widget<Container>(
          find.descendant(
            of: find.byKey(const ValueKey('post_note_comic_bubble_501')),
            matching: find.byType(Container),
          ),
        );
        final deco = bubble.decoration! as BoxDecoration;
        final bg = deco.color!;
        final textStyle = tester
            .widget<Text>(find.text('Dark bubble on light theme'))
            .style!;
        final fg = textStyle.color!;

        expect(bg.computeLuminance(), lessThan(0.15));
        expect(fg.computeLuminance(), greaterThan(0.7));
        expect(_contrastRatio(bg, fg), greaterThanOrEqualTo(4.5));
      },
    );
  });

  group('Iteration 2 Gate Remediation Regression Tests', () {
    testWidgets(
      'showAdaptiveModalSheet avoids hinge cleanly with >= 280dp width on postureHalfOpened (0dp) and 24dp physical hinges in both pane preferences',
      (tester) async {
        addTearDown(tester.view.reset);

        for (final scenario in [
          (
            label: '0dp postureHalfOpened right',
            hingeWidth: 0.0,
            state: DisplayFeatureState.postureHalfOpened,
            preferRight: true,
          ),
          (
            label: '0dp postureHalfOpened left',
            hingeWidth: 0.0,
            state: DisplayFeatureState.postureHalfOpened,
            preferRight: false,
          ),
          (
            label: '24dp postureFlat right',
            hingeWidth: 24.0,
            state: DisplayFeatureState.postureFlat,
            preferRight: true,
          ),
          (
            label: '24dp postureFlat left',
            hingeWidth: 24.0,
            state: DisplayFeatureState.postureFlat,
            preferRight: false,
          ),
          (
            label: '24dp postureHalfOpened right',
            hingeWidth: 24.0,
            state: DisplayFeatureState.postureHalfOpened,
            preferRight: true,
          ),
          (
            label: '24dp postureHalfOpened left',
            hingeWidth: 24.0,
            state: DisplayFeatureState.postureHalfOpened,
            preferRight: false,
          ),
        ]) {
          _configurePixelFoldViewport(
            tester,
            hingeWidth: scenario.hingeWidth,
            state: scenario.state,
            boundsHeight: 883.0,
          );
          final hingeLeft = scenario.hingeWidth > 0
              ? 425.85 - scenario.hingeWidth / 2
              : 425.85;
          final hingeRight = hingeLeft + scenario.hingeWidth;

          await tester.pumpWidget(
            MaterialApp(
              key: UniqueKey(),
              home: Builder(
                builder: (context) => Scaffold(
                  body: Center(
                    child: FilledButton(
                      onPressed: () => showAdaptiveModalSheet<void>(
                        context: context,
                        preferRightPaneOnHinge: scenario.preferRight,
                        builder: (_) => const SizedBox(
                          key: ValueKey('modal_probe_content'),
                          height: 200,
                          child: Center(child: Text('Modal')),
                        ),
                      ),
                      child: const Text('Open Modal'),
                    ),
                  ),
                ),
              ),
            ),
          );

          await tester.tap(find.text('Open Modal'));
          await tester.pumpAndSettle();

          expect(
            tester.takeException(),
            isNull,
            reason: '${scenario.label} threw an exception',
          );
          expect(find.byType(Dialog), findsOneWidget, reason: scenario.label);
          final contentRect = tester.getRect(
            find.byKey(const ValueKey('modal_probe_content')),
          );
          expect(
            contentRect.width,
            greaterThanOrEqualTo(280.0),
            reason: '${scenario.label} collapsed below 280dp',
          );
          if (scenario.preferRight) {
            expect(
              contentRect.left,
              greaterThanOrEqualTo(hingeRight - 0.1),
              reason: '${scenario.label} crossed hinge right ($contentRect)',
            );
          } else {
            expect(
              contentRect.right,
              lessThanOrEqualTo(hingeLeft + 0.1),
              reason: '${scenario.label} crossed hinge left ($contentRect)',
            );
          }

          Navigator.of(
            tester.element(find.byKey(const ValueKey('modal_probe_content'))),
          ).pop();
          await tester.pumpAndSettle();
        }
      },
    );

    testWidgets(
      'HingeAwareTwoPane aligns accurately beside an 80dp NavigationRail and under Directionality.rtl with asymmetric hinge',
      (tester) async {
        addTearDown(tester.view.reset);

        // 1) Beside an 80dp NavigationRail with 24dp hinge [413.85..437.85].
        _configurePixelFoldViewport(
          tester,
          hingeWidth: 24,
          boundsHeight: 883.0,
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Row(
                children: [
                  SizedBox(
                    width: 80,
                    child: NavigationRail(
                      selectedIndex: 0,
                      onDestinationSelected: (_) {},
                      destinations: const [
                        NavigationRailDestination(
                          icon: Icon(Icons.search),
                          label: Text('Search'),
                        ),
                        NavigationRailDestination(
                          icon: Icon(Icons.settings),
                          label: Text('Settings'),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: HingeAwareTwoPane(
                      left: Container(key: const ValueKey('rail_left_pane')),
                      right: Container(key: const ValueKey('rail_right_pane')),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final railLeftRect = tester.getRect(
          find.byKey(const ValueKey('rail_left_pane')),
        );
        final railRightRect = tester.getRect(
          find.byKey(const ValueKey('rail_right_pane')),
        );
        expect(railLeftRect.left, closeTo(80.0, 0.1));
        expect(railLeftRect.right, lessThanOrEqualTo(413.86));
        expect(railRightRect.left, greaterThanOrEqualTo(437.84));

        // 2) Under Directionality.rtl with asymmetric hinge [300..324].
        _configurePixelFoldViewport(
          tester,
          hingeWidth: 24,
          hingeLeftOverride: 300.0,
          boundsHeight: 883.0,
        );
        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            home: Directionality(
              textDirection: TextDirection.rtl,
              child: Scaffold(
                body: HingeAwareTwoPane(
                  left: Container(key: const ValueKey('rtl_left_pane')),
                  right: Container(key: const ValueKey('rtl_right_pane')),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final rtlLeftRect = tester.getRect(
          find.byKey(const ValueKey('rtl_left_pane')),
        );
        final rtlRightRect = tester.getRect(
          find.byKey(const ValueKey('rtl_right_pane')),
        );
        expect(rtlLeftRect.left, closeTo(0.0, 0.1));
        expect(rtlLeftRect.right, lessThanOrEqualTo(300.1));
        expect(rtlRightRect.left, greaterThanOrEqualTo(323.9));
      },
    );

    testWidgets(
      'ExpressiveSpringScale snaps immediately when MediaQuery disableAnimations is true',
      (tester) async {
        var scale = 1.0;
        late StateSetter setHostState;

        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: MaterialApp(
              home: StatefulBuilder(
                builder: (context, setState) {
                  setHostState = setState;
                  return Scaffold(
                    body: ExpressiveSpringScale(
                      scale: scale,
                      child: const SizedBox(
                        key: ValueKey('spring_target'),
                        width: 40,
                        height: 40,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        );

        setHostState(() => scale = 1.5);
        await tester.pump();

        final transform = tester.widget<Transform>(
          find.ancestor(
            of: find.byKey(const ValueKey('spring_target')),
            matching: find.byType(Transform),
          ),
        );
        expect(transform.transform.storage[0], closeTo(1.5, 0.001));
      },
    );

    testWidgets(
      'SettingsSheet uses single-pane drill-down when DisplayFeatureSubScreen crops postureHalfOpened or 24dp hinge, and clears hinge under 48dp left cutout',
      (tester) async {
        addTearDown(tester.view.reset);

        final deps = await _createTestRepos();
        addTearDown(() {
          deps.accountRepo.dispose();
          deps.settingsRepo.dispose();
        });

        // 1) postureHalfOpened (0dp full-height) -> cropped to single sub-screen (~425dp).
        for (final mode in [
          (
            label: 'postureHalfOpened 0dp',
            hingeWidth: 0.0,
            state: DisplayFeatureState.postureHalfOpened,
          ),
          (
            label: '24dp hinge full-height',
            hingeWidth: 24.0,
            state: DisplayFeatureState.postureFlat,
          ),
        ]) {
          _configurePixelFoldViewport(
            tester,
            hingeWidth: mode.hingeWidth,
            state: mode.state,
            boundsHeight: 883.0,
          );
          await tester.pumpWidget(
            MaterialApp(
              key: UniqueKey(),
              home: Builder(
                builder: (context) => Scaffold(
                  body: Center(
                    child: FilledButton(
                      onPressed: () => showSettingsSheet(
                        context: context,
                        settingsRepository: deps.settingsRepo,
                      ),
                      child: const Text('Open Settings'),
                    ),
                  ),
                ),
              ),
            ),
          );

          await tester.tap(find.text('Open Settings'));
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull, reason: mode.label);
          expect(
            find.byKey(const ValueKey('settings_two_pane_layout')),
            findsNothing,
            reason: '${mode.label} should use single-pane drill-down',
          );
          final dialogRect = tester.getRect(find.byType(Dialog));
          expect(
            dialogRect.width,
            greaterThanOrEqualTo(280.0),
            reason: mode.label,
          );

          await tester.tap(find.byKey(const ValueKey('settings_close_button')));
          await tester.pumpAndSettle();
        }

        // 2) 24dp hinge + 48dp left display-cutout padding (unsplit postureFlat).
        _configurePixelFoldViewport(
          tester,
          hingeWidth: 24,
          boundsHeight: 882.87,
        );
        tester.view.padding = const FakeViewPadding(left: 48 * 2.4375);

        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () => showSettingsSheet(
                      context: context,
                      settingsRepository: deps.settingsRepo,
                    ),
                    child: const Text('Open Settings'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Settings'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey('settings_two_pane_layout')),
          findsOneWidget,
        );
        final catRect = tester.getRect(
          find.byKey(const ValueKey('settings_categories_scroll')),
        );
        final detRect = tester.getRect(
          find.byKey(const ValueKey('settings_details_scroll_appearance')),
        );
        expect(catRect.left, greaterThanOrEqualTo(48.0));
        expect(catRect.right, lessThanOrEqualTo(413.86));
        expect(detRect.left, greaterThanOrEqualTo(437.84));
      },
    );

    testWidgets(
      'SearchScreen grid tiles never cross 24dp physical hinge [413.85..437.85] in justified or square mode with cutout insets',
      (tester) async {
        _configurePixelFoldViewport(
          tester,
          hingeWidth: 24,
          boundsHeight: 883.0,
        );
        addTearDown(tester.view.reset);

        final deps = await _createTestRepos();
        addTearDown(() {
          deps.accountRepo.dispose();
          deps.settingsRepo.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: SearchScreen(
              accountRepository: deps.accountRepo,
              settingsRepository: deps.settingsRepo,
              apiClient: deps.api,
              enableOnboardingGuides: false,
              autocompleteDebounce: Duration.zero,
            ),
          ),
        );
        await tester.pumpAndSettle();

        for (final modeLabel in ['justified', 'square', 'square+48dp_cutout']) {
          if (modeLabel == 'square') {
            await deps.settingsRepo.setSquareGridTiles(true);
            await tester.pumpAndSettle();
          } else if (modeLabel == 'square+48dp_cutout') {
            tester.view.padding = const FakeViewPadding(left: 48 * 2.4375);
            await tester.pumpAndSettle();
          }

          final tileRects = [
            for (final element in find.byType(PostGridTile).evaluate())
              tester.getRect(find.byWidget(element.widget)),
          ];
          expect(tileRects, hasLength(4), reason: modeLabel);
          for (final rect in tileRects) {
            expect(
              rect.left >= 437.84 || rect.right <= 413.86,
              isTrue,
              reason: '$modeLabel tile $rect overlapped 24dp hinge',
            );
          }
        }
      },
    );

    testWidgets(
      'HelpPagesScreen clears gesture navigation inset below final card and renders AMOLED-aware ListingBottomSearchDock scrim',
      (tester) async {
        tester.view.physicalSize = const Size(412, 820);
        tester.view.devicePixelRatio = 1.0;
        tester.view.padding = const FakeViewPadding(bottom: 34);
        addTearDown(tester.view.reset);

        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final accountRepo = AccountRepository(prefs);
        await accountRepo.load();
        await accountRepo.saveAndActivate(host: 'https://e926.net');
        final dio = Dio()..httpClientAdapter = _HelpListAdapter();
        final api = E621ApiClient(
          dio: dio,
          rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        );
        addTearDown(accountRepo.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(
              brightness: Brightness.dark,
              useAmoledDark: true,
            ),
            home: HelpPagesScreen(
              accountRepository: accountRepo,
              apiClient: api,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // ListingBottomSearchDock scrim uses IgnorePointer + AMOLED pure-black surface gradient.
        final scrimFinder = find.byKey(
          const ValueKey('listing_bottom_dock_scrim'),
        );
        expect(scrimFinder, findsOneWidget);
        expect(
          find.ancestor(of: scrimFinder, matching: find.byType(IgnorePointer)),
          findsWidgets,
        );
        final scrimBox = tester.widget<DecoratedBox>(scrimFinder);
        final grad =
            (scrimBox.decoration as BoxDecoration).gradient! as LinearGradient;
        expect(grad.colors.first, Colors.black.withValues(alpha: 0.0));
        expect(grad.colors.last, Colors.black.withValues(alpha: 0.92));

        // Scroll to the bottom of the ListView and verify the final help card clears the floating dock.
        final scrollable = find.byType(Scrollable).first;
        final lastCard = find.byKey(const ValueKey('help_page_card_topic_12'));
        await tester.scrollUntilVisible(lastCard, 250, scrollable: scrollable);
        await tester.pumpAndSettle();

        final dockRect = tester.getRect(find.byType(ListingBottomSearchDock));
        final lastCardRect = tester.getRect(lastCard);
        expect(
          lastCardRect.bottom,
          lessThanOrEqualTo(dockRect.top + 16),
          reason:
              'Final card ($lastCardRect) overlapped search dock ($dockRect)',
        );
        final searchBarRect = tester.getRect(
          find.byKey(const ValueKey('help_pages_search_field')),
        );
        expect(
          lastCardRect.bottom,
          lessThanOrEqualTo(searchBarRect.top),
          reason:
              'Final card ($lastCardRect) remained hidden behind search bar ($searchBarRect)',
        );
      },
    );
  });

  group('R2 Shared Widget Templates & narrow 2.0x ergonomics', () {
    testWidgets(
      'ExpressiveHeaderBar wraps cleanly at 320x568 @ 2.0x across {light, dark, amoled} and ExpressiveEmptyState/ErrorCard follow DESIGN.md roles & padding',
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        for (final entry in [
          ('light', buildAppTheme(brightness: Brightness.light)),
          ('dark', buildAppTheme(brightness: Brightness.dark)),
          (
            'amoled',
            buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
          ),
        ]) {
          final theme = entry.$2;
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('r2_header_${entry.$1}'),
              theme: theme,
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(320, 568),
                  textScaler: TextScaler.linear(2.0),
                ),
                child: Scaffold(
                  body: SingleChildScrollView(
                    child: Column(
                      children: [
                        ExpressiveHeaderBar(
                          leading: IconButton(
                            onPressed: () {},
                            icon: const Icon(Icons.arrow_back_rounded),
                          ),
                          icon: Icons.palette_outlined,
                          title: 'Very Long Expressive Header Title Example',
                          subtitle: 'Secondary description line',
                          badgeLabel: 'M3E',
                          trailing: [
                            IconButton(
                              onPressed: () {},
                              icon: const Icon(Icons.close_rounded),
                            ),
                          ],
                        ),
                        const ExpressiveEmptyState(
                          icon: Icons.inbox_outlined,
                          title: 'Nothing here',
                          subtitle: 'Subtitle uses bodyMedium role',
                        ),
                        ExpressiveErrorCard(
                          message: 'Network timeout occurred',
                          onRetry: () {},
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          final contextTheme = Theme.of(
            tester.element(find.byType(ExpressiveEmptyState)),
          );
          final subtitleText = tester.widget<Text>(
            find.text('Subtitle uses bodyMedium role'),
          );
          expect(
            subtitleText.style?.fontSize,
            contextTheme.textTheme.bodyMedium?.fontSize,
          );

          expect(
            find.descendant(
              of: find.byType(ExpressiveErrorCard),
              matching: find.byWidgetPredicate(
                (w) => w is Padding && w.padding == const EdgeInsets.all(16),
              ),
            ),
            findsOneWidget,
          );
        }
      },
    );

    testWidgets(
      'AppStatusPill, AppMetaPill, AppRatingBadge, ExpressiveBannerCard, AppSectionHeader, AppMetricCard, ListingFilterChipStrip, ListingSortMenuButton, and AppTagDiffChip render cleanly across {light, dark, amoled} at 320x568 @ 2.0x',
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var dismissed = false;
        var diffTapped = false;
        var metricTapped = false;
        var selectedFilter = 'all';
        var selectedSort = 'score';

        for (final entry in [
          ('light', buildAppTheme(brightness: Brightness.light)),
          ('dark', buildAppTheme(brightness: Brightness.dark)),
          (
            'amoled',
            buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
          ),
        ]) {
          final theme = entry.$2;
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('r2_all_${entry.$1}'),
              theme: theme,
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(320, 568),
                  textScaler: TextScaler.linear(2.0),
                ),
                child: Scaffold(
                  body: SingleChildScrollView(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: const [
                            AppStatusPill(
                              label: 'Pending',
                              tone: AppStatusTone.tertiary,
                            ),
                            AppMetaPill(
                              icon: Icons.favorite_rounded,
                              label: '1.2K',
                            ),
                            AppRatingBadge(rating: 's', compact: true),
                            AppRatingBadge(rating: 'e', compact: false),
                          ],
                        ),
                        const SizedBox(height: 8),
                        ExpressiveBannerCard(
                          title: 'Advisory Notice',
                          message: 'Sync completed with partial warnings.',
                          tone: ExpressiveBannerTone.warning,
                          onDismiss: () => dismissed = true,
                          action: TextButton(
                            onPressed: () {},
                            child: const Text('Review'),
                          ),
                        ),
                        const SizedBox(height: 8),
                        const AppSectionHeader(
                          title: 'BROWSE',
                          variant: AppSectionHeaderVariant.groupLabel,
                          showTrailingDivider: true,
                        ),
                        const SizedBox(height: 8),
                        const AppSectionHeader(
                          icon: Icons.analytics_outlined,
                          title: 'Metrics',
                          subtitle: 'Updated just now',
                        ),
                        const SizedBox(height: 8),
                        AppMetricCard(
                          label: 'Total Posts',
                          value: '4,210',
                          subtitle: '+120 today',
                          accentDotColor: Colors.teal,
                          icon: Icons.photo_library_outlined,
                          onTap: () => metricTapped = true,
                        ),
                        const SizedBox(height: 8),
                        ListingFilterChipStrip<String>(
                          options: const [
                            ListingFilterOption(value: 'all', label: 'All'),
                            ListingFilterOption(value: 'open', label: 'Open'),
                            ListingFilterOption(
                              value: 'closed',
                              label: 'Closed',
                            ),
                          ],
                          selectedValue: selectedFilter,
                          onSelected: (v) => selectedFilter = v,
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            ListingSortMenuButton<String>(
                              value: selectedSort,
                              options: const [
                                ListingSortOption(
                                  value: 'score',
                                  label: 'Score',
                                ),
                                ListingSortOption(
                                  value: 'newest',
                                  label: 'Newest',
                                ),
                              ],
                              onSelected: (v) => selectedSort = v,
                            ),
                            AppTagDiffChip(
                              key: const ValueKey('diff_chip_tap'),
                              label: '+canine',
                              tone: AppTagDiffTone.added,
                              icon: Icons.add_rounded,
                              onTap: () => diffTapped = true,
                            ),
                            const AppTagDiffChip(
                              label: '-feline',
                              tone: AppTagDiffTone.removed,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          final diffChipSize = tester.getSize(
            find.byKey(const ValueKey('diff_chip_tap')),
          );
          expect(diffChipSize.width, greaterThan(0));
          expect(diffChipSize.height, greaterThan(0));
        }

        await tester.tap(find.byTooltip('Dismiss'));
        await tester.pump();
        expect(dismissed, isTrue);

        await tester.ensureVisible(find.byKey(const ValueKey('diff_chip_tap')));
        await tester.tap(find.byKey(const ValueKey('diff_chip_tap')));
        await tester.pump();
        expect(diffTapped, isTrue);

        await tester.ensureVisible(find.byType(AppMetricCard));
        await tester.tap(find.byType(AppMetricCard));
        await tester.pump();
        expect(metricTapped, isTrue);

        await tester.ensureVisible(find.byType(ListingSortMenuButton<String>));
        await tester.tap(find.byType(ListingSortMenuButton<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Newest'));
        await tester.pumpAndSettle();
        expect(selectedSort, 'newest');
      },
    );

    testWidgets(
      'AppSectionHeader with trailing action buttons and confirmExpressiveActionDialog render without overflow across {light, dark, amoled} at 320x568 @ 2.0x',
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        for (final entry in [
          ('light', buildAppTheme(brightness: Brightness.light)),
          ('dark', buildAppTheme(brightness: Brightness.dark)),
          (
            'amoled',
            buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
          ),
        ]) {
          bool? confirmed;
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('r2_regression_${entry.$1}'),
              theme: entry.$2,
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(320, 568),
                  textScaler: TextScaler.linear(2.0),
                ),
                child: Scaffold(
                  body: Builder(
                    builder: (context) => SingleChildScrollView(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          AppSectionHeader(
                            icon: Icons.pending_actions_outlined,
                            title: 'Moderation Queue Overview Section',
                            subtitle: 'Pending reviews requiring attention',
                            trailing: FilledButton.tonal(
                              onPressed: () {},
                              child: const Text('Review pending'),
                            ),
                          ),
                          const SizedBox(height: 12),
                          AppSectionHeader(
                            icon: Icons.bookmark_border_rounded,
                            title: 'Saved Searches Collection',
                            subtitle: 'Syncs with your active account',
                            trailing: TextButton(
                              onPressed: () {},
                              child: const Text('See all items'),
                            ),
                          ),
                          const SizedBox(height: 12),
                          AppSectionHeader(
                            icon: Icons.tune_rounded,
                            title: 'Compact Icon Action Header',
                            trailing: IconButton(
                              onPressed: () {},
                              icon: const Icon(Icons.more_horiz_rounded),
                            ),
                          ),
                          const SizedBox(height: 12),
                          FilledButton(
                            key: ValueKey('open_confirm_dialog_${entry.$1}'),
                            onPressed: () async {
                              confirmed = await confirmExpressiveActionDialog(
                                context: context,
                                title: 'Delete all saved searches permanently?',
                                message: 'This action cannot be undone once confirmed.',
                                confirmLabel: 'Delete everything',
                                isDestructive: true,
                                icon: Icons.delete_forever_rounded,
                              );
                            },
                            child: const Text('Open Confirm'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: entry.$1);

          expect(
            tester
                .getSize(find.text('Moderation Queue Overview Section'))
                .width,
            greaterThan(100),
          );
          expect(
            tester.getSize(find.text('Saved Searches Collection')).width,
            greaterThan(100),
          );

          await tester.ensureVisible(
            find.byKey(ValueKey('open_confirm_dialog_${entry.$1}')),
          );
          await tester.tap(
            find.byKey(ValueKey('open_confirm_dialog_${entry.$1}')),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '${entry.$1} dialog');
          expect(find.byType(ExpressiveDialog), findsOneWidget);

          await tester.ensureVisible(find.text('Delete everything'));
          await tester.tap(find.text('Delete everything'));
          await tester.pumpAndSettle();
          expect(confirmed, isTrue);
        }
      },
    );

    testWidgets(
      'AppSectionHeader with showTrailingDivider never caps long titles at 50% width and does not overflow 280x568 @ 2.0x Column across {light, dark, amoled}',
      (tester) async {
        tester.view.physicalSize = const Size(280, 568);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const longTitle =
            'Extremely Long Section Header Title With Trailing Divider';

        for (final entry in [
          ('light', buildAppTheme(brightness: Brightness.light)),
          ('dark', buildAppTheme(brightness: Brightness.dark)),
          (
            'amoled',
            buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
          ),
        ]) {
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('divider_280_${entry.$1}'),
              theme: entry.$2,
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(280, 568),
                  textScaler: TextScaler.linear(2.0),
                ),
                child: const Scaffold(
                  body: Padding(
                    padding: EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        AppSectionHeader(
                          icon: Icons.label_outline_rounded,
                          title: longTitle,
                          subtitle:
                              'Checking how much width title gets vs Divider',
                          showTrailingDivider: true,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: entry.$1);

          final titleSize = tester.getSize(find.text(longTitle));
          expect(
            titleSize.width,
            greaterThan(180),
            reason: '${entry.$1} title width was ${titleSize.width}',
          );
        }
      },
    );

    testWidgets(
      'AppSectionHeader groupLabel with showTrailingDivider gives DISCOVERY & TRENDS > 144dp at 320x568 @ 2.0x and fills remaining space with Divider when >= 24dp',
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        for (final direction in [TextDirection.ltr, TextDirection.rtl]) {
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('divider_group_${direction.name}'),
              theme: buildAppTheme(brightness: Brightness.dark),
              home: Directionality(
                textDirection: direction,
                child: const MediaQuery(
                  data: MediaQueryData(
                    size: Size(320, 568),
                    textScaler: TextScaler.linear(2.0),
                  ),
                  child: Scaffold(
                    body: Padding(
                      padding: EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          AppSectionHeader(
                            title: 'DISCOVERY & TRENDS',
                            variant: AppSectionHeaderVariant.groupLabel,
                            showTrailingDivider: true,
                          ),
                          SizedBox(height: 12),
                          AppSectionHeader(
                            title: 'BROWSE',
                            variant: AppSectionHeaderVariant.groupLabel,
                            showTrailingDivider: true,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: direction.name);

          final discoverySize = tester.getSize(find.text('DISCOVERY & TRENDS'));
          expect(
            discoverySize.width,
            greaterThan(144),
            reason: '${direction.name} width=${discoverySize.width}',
          );

          final browseHeaderFinder = find.ancestor(
            of: find.text('BROWSE'),
            matching: find.byType(AppSectionHeader),
          );
          final browseDivider = find.descendant(
            of: browseHeaderFinder,
            matching: find.byType(Divider),
          );
          expect(
            tester.getSize(browseDivider).width,
            greaterThan(24),
            reason:
                '${direction.name} short label divider should fill remaining space',
          );
        }
      },
    );

    testWidgets(
      'AppSectionHeader renders cleanly under unbounded horizontal constraints (SingleChildScrollView, Row) and IntrinsicWidth/IntrinsicHeight across all trailing variants',
      (tester) async {
        tester.view.physicalSize = const Size(412, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        List<Widget> buildHeaders(String prefix) => [
          AppSectionHeader(
            icon: Icons.tune_rounded,
            title: '$prefix Trailing Button',
            subtitle: 'Unbounded subtitle',
            trailing: TextButton(onPressed: () {}, child: const Text('Action')),
          ),
          AppSectionHeader(
            icon: Icons.label_outline_rounded,
            title: '$prefix With Divider',
            showTrailingDivider: true,
          ),
          AppSectionHeader(
            icon: Icons.info_outline_rounded,
            title: '$prefix Plain Header',
            subtitle: 'Plain subtitle',
          ),
          AppSectionHeader(title: '$prefix No Icon Plain'),
        ];

        for (final direction in [TextDirection.ltr, TextDirection.rtl]) {
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('unbounded_${direction.name}'),
              theme: buildAppTheme(brightness: Brightness.light),
              home: Directionality(
                textDirection: direction,
                child: Scaffold(
                  body: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (final header in buildHeaders('HScroll')) ...[
                                header,
                                const SizedBox(width: 16),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        for (final header in buildHeaders('Intrinsic'))
                          IntrinsicWidth(child: IntrinsicHeight(child: header)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: direction.name);
        }
      },
    );
  });
}

class _HelpListAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final Object body = options.uri.path.endsWith('/help/list.json')
        ? [
            for (var i = 1; i <= 12; i++)
              {
                'id': i,
                'name': 'topic_${i.toString().padLeft(2, '0')}',
                'title': 'Help Topic ${i.toString().padLeft(2, '0')}',
                'wiki_page': 'help:topic_$i',
                'related': '',
              },
          ]
        : const <Object>[];
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _AdaptiveModalStatefulChild extends StatefulWidget {
  const _AdaptiveModalStatefulChild();

  @override
  State<_AdaptiveModalStatefulChild> createState() =>
      _AdaptiveModalStatefulChildState();
}

class _AdaptiveModalStatefulChildState
    extends State<_AdaptiveModalStatefulChild> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  int _counter = 0;
  bool _toggled = false;

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Count: $_counter | Toggled: $_toggled'),
            const SizedBox(height: 8),
            FilledButton(
              key: const ValueKey('adaptive_modal_toggle'),
              onPressed: () {
                setState(() {
                  _counter++;
                  _toggled = !_toggled;
                });
              },
              child: const Text('Toggle State'),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('adaptive_modal_text_field'),
              controller: _controller,
              focusNode: _focusNode,
            ),
          ],
        ),
      ),
    );
  }
}
