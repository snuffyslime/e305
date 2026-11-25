import 'package:dio/dio.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/notes/post_notes_api.dart';
import 'package:e305/ui/post_viewer/post_notes_overlay.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/dtext_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _RecordedRequest {
  const _RecordedRequest({
    required this.method,
    required this.path,
    this.queryParameters,
    this.formData,
  });

  final String method;
  final String path;
  final Map<String, dynamic>? queryParameters;
  final Object? formData;
}

class _FakeE621ApiClient extends E621ApiClient {
  final List<_RecordedRequest> requests = [];

  final Map<String, dynamic Function(_RecordedRequest req)> handlers = {};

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
    if (requireAuth && account.isAnonymous) {
      throw ApiException(authErrorMessage, isUnauthorized: true);
    }
    final req = _RecordedRequest(
      method: 'GET',
      path: path,
      queryParameters: queryParameters,
    );
    requests.add(req);
    final handler = handlers['GET $path'];
    if (handler != null) return handler(req);
    return const <dynamic>[];
  }

  @override
  Future<dynamic> mutateEndpointJson({
    required SiteAccount account,
    required String method,
    required String path,
    Map<String, dynamic>? queryParameters,
    Object? formData,
    String authErrorMessage = 'Sign in to perform this action.',
    bool followRedirects = true,
    bool acceptRedirectAsSuccess = false,
    CancelToken? cancelToken,
  }) async {
    if (account.isAnonymous) {
      throw ApiException(authErrorMessage, isUnauthorized: true);
    }
    final req = _RecordedRequest(
      method: method.toUpperCase(),
      path: path,
      queryParameters: queryParameters,
      formData: formData,
    );
    requests.add(req);
    final handler = handlers['${method.toUpperCase()} $path'];
    if (handler != null) return handler(req);
    return null;
  }
}

void main() {
  final signedInAccount = SiteAccount(
    id: 'acc_1',
    host: 'https://e621.net',
    username: 'translator_fox',
    apiKey: 'secret_key',
  );
  final anonymousAccount = SiteAccount(
    id: 'anon',
    host: 'https://e926.net',
  );

  final sampleNotes = [
    PostNoteItem(
      id: 101,
      postId: 5000,
      x: 100,
      y: 200,
      width: 200,
      height: 100,
      body: '[b]Hello![/b] [sub]TN: greeting[/sub]',
      version: 2,
      creatorId: 12,
      creatorName: 'translator_fox',
      createdAt: DateTime.utc(2026, 1, 1),
      updatedAt: DateTime.utc(2026, 1, 2),
    ),
    PostNoteItem(
      id: 102,
      postId: 5000,
      x: 500,
      y: 400,
      width: 240,
      height: 120,
      body: 'Second comic speech bubble.',
      version: 1,
      creatorId: 15,
      creatorName: 'wolf_tl',
      createdAt: DateTime.utc(2026, 1, 3),
      updatedAt: DateTime.utc(2026, 1, 3),
    ),
  ];

  group('Coordinate scaling & DText helpers', () {
    test('computeContainedImageRect letterboxes landscape image in portrait container', () {
      // Container: 400x800 (portrait), Image: 1000x500 (2:1 landscape)
      // Scale = min(400/1000, 800/500) = 0.4 => 400x200 centered vertically (dy=300)
      final rect = computeContainedImageRect(
        containerSize: const Size(400, 800),
        imageWidth: 1000,
        imageHeight: 500,
      );
      expect(rect.left, closeTo(0, 0.001));
      expect(rect.top, closeTo(300, 0.001));
      expect(rect.width, closeTo(400, 0.001));
      expect(rect.height, closeTo(200, 0.001));
    });

    test('computeContainedImageRect pillarboxes portrait image in landscape container', () {
      // Container: 800x400 (landscape), Image: 500x1000 (1:2 portrait)
      // Scale = min(800/500, 400/1000) = 0.4 => 200x400 centered horizontally (dx=300)
      final rect = computeContainedImageRect(
        containerSize: const Size(800, 400),
        imageWidth: 500,
        imageHeight: 1000,
      );
      expect(rect.left, closeTo(300, 0.001));
      expect(rect.top, closeTo(0, 0.001));
      expect(rect.width, closeTo(200, 0.001));
      expect(rect.height, closeTo(400, 0.001));
    });

    test('computeContainedImageRect returns Rect.zero for invalid dimensions', () {
      expect(
        computeContainedImageRect(
          containerSize: Size.zero,
          imageWidth: 1000,
          imageHeight: 1000,
        ),
        Rect.zero,
      );
      expect(
        computeContainedImageRect(
          containerSize: const Size(500, 500),
          imageWidth: 0,
          imageHeight: 500,
        ),
        Rect.zero,
      );
    });

    test('noteToOverlayRect and overlayRectToNoteBounds round-trip accurately', () {
      final imageRect = computeContainedImageRect(
        containerSize: const Size(400, 800),
        imageWidth: 1000,
        imageHeight: 500,
      );
      final note = sampleNotes.first; // x:100, y:200, w:200, h:100
      final overlayRect = noteToOverlayRect(
        note: note,
        imageRect: imageRect,
        imageWidth: 1000,
        imageHeight: 500,
      );
      expect(overlayRect.left, closeTo(40, 0.001));
      expect(overlayRect.top, closeTo(380, 0.001));
      expect(overlayRect.width, closeTo(80, 0.001));
      expect(overlayRect.height, closeTo(40, 0.001));

      final back = overlayRectToNoteBounds(
        overlayRect: overlayRect,
        imageRect: imageRect,
        imageWidth: 1000,
        imageHeight: 500,
      );
      expect(back.x, 100);
      expect(back.y, 200);
      expect(back.width, 200);
      expect(back.height, 100);
    });

    test('stripDTextForComicBubble strips markup while keeping readable text', () {
      expect(
        stripDTextForComicBubble(
          '[b]Hey![/b] Check "this link":https://e621.net and [[fox|a fox]] {{cute}} [sub]TN: hi[/sub]',
        ),
        'Hey! Check this link and a fox cute TN: hi',
      );
    });
  });

  group('PostNotesApi', () {
    test('fetchPostNotes and fetchNoteById hit expected endpoints and parse models', () async {
      final client = _FakeE621ApiClient();
      client.handlers['GET /notes.json'] = (_) => [
        {
          'id': 101,
          'post_id': 5000,
          'x': 100,
          'y': 200,
          'width': 200,
          'height': 100,
          'body': 'Translated line',
          'is_active': true,
          'version': 3,
          'creator_id': 42,
          'creator_name': 'translator_fox',
          'created_at': '2026-01-01T10:00:00Z',
          'updated_at': '2026-01-02T12:00:00Z',
        },
      ];
      client.handlers['GET /notes/101.json'] = (_) => {
        'id': 101,
        'post_id': 5000,
        'x': 100,
        'y': 200,
        'width': 200,
        'height': 100,
        'body': 'Single note',
        'is_active': true,
        'version': 3,
        'creator_id': 42,
        'creator_name': 'translator_fox',
      };

      final api = PostNotesApi(client);
      final notes = await api.fetchPostNotes(
        account: signedInAccount,
        postId: 5000,
      );
      expect(notes, hasLength(1));
      expect(notes.first.id, 101);
      expect(notes.first.body, 'Translated line');
      expect(notes.first.version, 3);
      expect(notes.first.creatorId, 42);
      expect(notes.first.creatorName, 'translator_fox');
      expect(client.requests.first.queryParameters, {
        'search[post_id]': 5000,
        'search[is_active]': 'true',
        'limit': 200,
      });

      final single = await api.fetchNoteById(
        account: signedInAccount,
        noteId: 101,
      );
      expect(single.body, 'Single note');
    });

    test('createNote, updateNote, deleteNote, versions, revert, copy, and markPostTranslated', () async {
      final client = _FakeE621ApiClient();
      client.handlers['POST /notes.json'] = (_) => {
        'id': 555,
        'post_id': 5000,
        'x': 50,
        'y': 60,
        'width': 120,
        'height': 80,
        'body': 'New bubble',
        'is_active': true,
        'version': 1,
        'creator_id': 12,
        'creator_name': 'translator_fox',
      };
      client.handlers['GET /note_versions.json'] = (_) => [
        {
          'id': 9001,
          'note_id': 555,
          'post_id': 5000,
          'x': 50,
          'y': 60,
          'width': 120,
          'height': 80,
          'body': 'Old bubble text',
          'is_active': true,
          'version': 1,
          'updater_id': 12,
          'updater_name': 'translator_fox',
        },
      ];

      final api = PostNotesApi(client);
      final created = await api.createNote(
        account: signedInAccount,
        postId: 5000,
        x: 50,
        y: 60,
        width: 120,
        height: 80,
        body: 'New bubble',
      );
      expect(created.id, 555);
      expect(client.requests.last.method, 'POST');
      expect(client.requests.last.path, '/notes.json');
      expect(client.requests.last.formData, {
        'note[post_id]': 5000,
        'note[x]': 50,
        'note[y]': 60,
        'note[width]': 120,
        'note[height]': 80,
        'note[body]': 'New bubble',
      });

      await api.updateNote(
        account: signedInAccount,
        noteId: 555,
        x: 70,
        body: 'Edited bubble',
      );
      expect(client.requests.last.method, 'PATCH');
      expect(client.requests.last.path, '/notes/555.json');
      expect(client.requests.last.formData, {
        'note[x]': 70,
        'note[body]': 'Edited bubble',
      });

      await api.deleteNote(account: signedInAccount, noteId: 555);
      expect(client.requests.last.method, 'DELETE');
      expect(client.requests.last.path, '/notes/555.json');

      final versions = await api.fetchNoteVersions(
        account: signedInAccount,
        postId: 5000,
        noteId: 555,
      );
      expect(versions, hasLength(1));
      expect(versions.first.id, 9001);
      expect(versions.first.updaterName, 'translator_fox');
      expect(client.requests.last.queryParameters, {
        'page': 1,
        'limit': 40,
        'search[note_id]': 555,
        'search[post_id]': 5000,
      });

      await api.revertNote(
        account: signedInAccount,
        noteId: 555,
        versionId: 9001,
      );
      expect(client.requests.last.method, 'PUT');
      expect(client.requests.last.path, '/notes/555/revert.json');
      expect(client.requests.last.queryParameters, {'version_id': 9001});

      await api.copyNotesToPost(
        account: signedInAccount,
        fromPostId: 5000,
        otherPostId: 4999,
      );
      expect(client.requests.last.method, 'PUT');
      expect(client.requests.last.path, '/posts/5000/copy_notes.json');
      expect(client.requests.last.formData, {'other_post_id': 4999});

      await api.markPostTranslated(
        account: signedInAccount,
        postId: 5000,
        translationCheck: true,
        partiallyTranslated: false,
      );
      expect(client.requests.last.method, 'PUT');
      expect(client.requests.last.path, '/posts/5000/mark_as_translated.json');
      expect(client.requests.last.formData, {
        'post[translation_check]': 'true',
        'post[partially_translated]': 'false',
      });
    });
  });

  group('PostNotesOverlay widget', () {
    testWidgets('renders note boxes with index pills and hides when showNotes is false', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 400,
                height: 400,
                child: PostNotesOverlay(
                  notes: sampleNotes,
                  imageWidth: 1000,
                  imageHeight: 1000,
                  showNotes: true,
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.byKey(const ValueKey('post_note_box_101')), findsOneWidget);
      expect(find.byKey(const ValueKey('post_note_box_102')), findsOneWidget);
      expect(find.text('#1'), findsOneWidget);
      expect(find.text('#2'), findsOneWidget);

      // Verify pixel-accurate scaling: 1000x1000 image in 400x400 box => scale 0.4
      // Note 101: x=100, y=200, w=200, h=100 => (40, 80, 80x40)
      final overlayTopLeft = tester.getTopLeft(find.byType(PostNotesOverlay));
      final box101Rect = tester.getRect(
        find.byKey(const ValueKey('post_note_box_101')),
      );
      expect(box101Rect.left - overlayTopLeft.dx, closeTo(40, 0.5));
      expect(box101Rect.top - overlayTopLeft.dy, closeTo(80, 0.5));
      expect(box101Rect.width, closeTo(80, 0.5));
      expect(box101Rect.height, closeTo(40, 0.5));

      // Re-render with showNotes: false
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 400,
                height: 400,
                child: PostNotesOverlay(
                  notes: sampleNotes,
                  imageWidth: 1000,
                  imageHeight: 1000,
                  showNotes: false,
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.byKey(const ValueKey('post_note_box_101')), findsNothing);
    });

    testWidgets('tapping a note box opens comic-bubble DText reader with Next/Previous stepping', (tester) async {
      PostNoteItem? selected;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 400,
                height: 400,
                child: PostNotesOverlay(
                  notes: sampleNotes,
                  imageWidth: 1000,
                  imageHeight: 1000,
                  onSelectNote: (note) => selected = note,
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey('post_note_box_101')));
      await tester.pumpAndSettle();

      expect(selected?.id, 101);
      expect(find.byType(DTextView), findsOneWidget);
      expect(find.text('1 / 2'), findsOneWidget);
      expect(find.text('Note #1'), findsOneWidget);
      expect(find.textContaining('Hello!', findRichText: true), findsOneWidget);

      // Step to next note
      await tester.tap(find.byKey(const ValueKey('note_reader_next')));
      await tester.pumpAndSettle();

      expect(selected?.id, 102);
      expect(find.text('2 / 2'), findsOneWidget);
      expect(find.text('Note #2'), findsOneWidget);
      expect(
        find.textContaining('Second comic speech bubble.', findRichText: true),
        findsOneWidget,
      );

      // Step back to previous note
      await tester.tap(find.byKey(const ValueKey('note_reader_prev')));
      await tester.pumpAndSettle();

      expect(selected?.id, 101);
      expect(find.text('1 / 2'), findsOneWidget);
    });

    testWidgets('Comic Reading Mode renders cleaned inline speech-bubble text directly over boxes', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 500,
                height: 500,
                child: PostNotesOverlay(
                  notes: sampleNotes,
                  imageWidth: 1000,
                  imageHeight: 1000,
                  comicReadingMode: true,
                ),
              ),
            ),
          ),
        ),
      );

      expect(
        find.byKey(const ValueKey('post_note_comic_bubble_101')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('post_note_comic_bubble_102')),
        findsOneWidget,
      );
      expect(find.text('Hello! TN: greeting'), findsOneWidget);
      expect(find.text('Second comic speech bubble.'), findsOneWidget);

      final bubbleFinder = find.byKey(
        const ValueKey('post_note_comic_bubble_101'),
      );
      final lightBubble = tester.widget<Container>(
        find.descendant(
          of: bubbleFinder,
          matching: find.byType(Container),
        ),
      );
      final lightDeco = lightBubble.decoration as BoxDecoration;
      final expectedLightFill = Theme.of(
        tester.element(bubbleFinder),
      ).colorScheme.surfaceContainerLowest.withValues(alpha: 0.96);
      expect(lightDeco.color, expectedLightFill);
    });

    testWidgets('Comic Reading Mode adapts bubble fill and text contrast for Dark and AMOLED themes', (tester) async {
      final darkTheme = buildAppTheme(brightness: Brightness.dark);
      await tester.pumpWidget(
        MaterialApp(
          theme: darkTheme,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 500,
                height: 500,
                child: PostNotesOverlay(
                  notes: sampleNotes,
                  imageWidth: 1000,
                  imageHeight: 1000,
                  comicReadingMode: true,
                ),
              ),
            ),
          ),
        ),
      );

      final darkBubble = tester.widget<Container>(
        find.descendant(
          of: find.byKey(const ValueKey('post_note_comic_bubble_101')),
          matching: find.byType(Container),
        ),
      );
      final darkDeco = darkBubble.decoration as BoxDecoration;
      expect(darkDeco.color, isNot(const Color(0xF5FFFDF7)));
      expect(
        tester
            .widget<Text>(find.text('Hello! TN: greeting'))
            .style
            ?.color,
        darkTheme.colorScheme.onSurface,
      );

      final amoledTheme = buildAppTheme(
        brightness: Brightness.dark,
        useAmoledDark: true,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: amoledTheme,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 500,
                height: 500,
                child: PostNotesOverlay(
                  notes: sampleNotes,
                  imageWidth: 1000,
                  imageHeight: 1000,
                  comicReadingMode: true,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final amoledBubble = tester.widget<Container>(
        find.descendant(
          of: find.byKey(const ValueKey('post_note_comic_bubble_101')),
          matching: find.byType(Container),
        ),
      );
      final amoledDeco = amoledBubble.decoration as BoxDecoration;
      final expectedAmoledFill = Color.alphaBlend(
        amoledTheme.colorScheme.primary.withValues(alpha: 0.06),
        amoledTheme.colorScheme.surfaceContainerLow,
      ).withValues(alpha: 0.88);
      expect(amoledDeco.color, expectedAmoledFill);

      // Explicit light override restores warm paper fill even under AMOLED dark theme.
      await tester.pumpWidget(
        MaterialApp(
          theme: amoledTheme,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 500,
                height: 500,
                child: PostNotesOverlay(
                  notes: sampleNotes,
                  imageWidth: 1000,
                  imageHeight: 1000,
                  comicReadingMode: true,
                  comicBubbleThemeMode: ComicBubbleThemeMode.light,
                ),
              ),
            ),
          ),
        ),
      );
      final forcedLightBubble = tester.widget<Container>(
        find.descendant(
          of: find.byKey(const ValueKey('post_note_comic_bubble_101')),
          matching: find.byType(Container),
        ),
      );
      final expectedForcedLightFill = ColorScheme.fromSeed(
        seedColor: amoledTheme.colorScheme.primary,
        brightness: Brightness.light,
      ).surfaceContainerLowest.withValues(alpha: 0.96);
      expect(
        (forcedLightBubble.decoration as BoxDecoration).color,
        expectedForcedLightFill,
      );
    });

    testWidgets('Comic Reading Mode expands narrow 44px note boxes to readable minWidth clamped inside media bounds', (tester) async {
      final narrowNotes = [
        PostNoteItem(
          id: 201,
          postId: 3500235,
          x: 822,
          y: 400,
          width: 88, // 44px rendered inside 500x500 container
          height: 224, // 112px rendered
          body: 'Japanese alcohol',
          version: 1,
          creatorId: 1,
          creatorName: 'tl',
        ),
        PostNoteItem(
          id: 202,
          postId: 3500235,
          x: 940, // near right edge: x=470..514 -> clamped inside 0..500
          y: 100,
          width: 60, // 30px rendered
          height: 100,
          body: 'Edge bubble',
          version: 1,
          creatorId: 1,
          creatorName: 'tl',
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                key: const ValueKey('notes_media_bounds'),
                width: 500,
                height: 500,
                child: PostNotesOverlay(
                  notes: narrowNotes,
                  imageWidth: 1000,
                  imageHeight: 1000,
                  comicReadingMode: true,
                ),
              ),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      final mediaRect = tester.getRect(
        find.byKey(const ValueKey('notes_media_bounds')),
      );
      final bubble1Rect = tester.getRect(
        find.byKey(const ValueKey('post_note_comic_bubble_201')),
      );
      final bubble2Rect = tester.getRect(
        find.byKey(const ValueKey('post_note_comic_bubble_202')),
      );

      expect(bubble1Rect.width, greaterThanOrEqualTo(96.0));
      expect(bubble2Rect.width, greaterThanOrEqualTo(96.0));
      expect(bubble1Rect.left, greaterThanOrEqualTo(mediaRect.left));
      expect(bubble1Rect.right, lessThanOrEqualTo(mediaRect.right));
      expect(bubble2Rect.left, greaterThanOrEqualTo(mediaRect.left));
      expect(bubble2Rect.right, lessThanOrEqualTo(mediaRect.right));
    });

    testWidgets(
      'PostNotesOverlay clamps tiny 16x16 imageRect bounds in both Comic Reading Mode and normal mode without overflowing',
      (tester) async {
        final edgeNote = PostNoteItem(
          id: 301,
          postId: 3500235,
          x: 900,
          y: 900,
          width: 100,
          height: 100,
          body: 'Tiny viewport note',
          version: 1,
          creatorId: 1,
          creatorName: 'tl',
        );

        for (final comicMode in [true, false]) {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Center(
                  child: SizedBox(
                    key: const ValueKey('tiny_notes_container'),
                    width: 40,
                    height: 16,
                    child: PostNotesOverlay(
                      notes: [edgeNote],
                      imageWidth: 1000,
                      imageHeight: 1000,
                      comicReadingMode: comicMode,
                      selectedNoteId: 301,
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          expect(tester.takeException(), isNull);

          final containerRect = tester.getRect(
            find.byKey(const ValueKey('tiny_notes_container')),
          );
          // 100x100 image inside 40x16 BoxFit.contain yields centered 16x16 imageRect.
          final expectedImageRect = Rect.fromLTWH(
            containerRect.left + 12,
            containerRect.top,
            16,
            16,
          );
          final noteBoxRect = tester.getRect(
            find.byKey(const ValueKey('post_note_box_301')),
          );
          expect(noteBoxRect.left, greaterThanOrEqualTo(expectedImageRect.left - 0.01));
          expect(noteBoxRect.top, greaterThanOrEqualTo(expectedImageRect.top - 0.01));
          expect(noteBoxRect.right, lessThanOrEqualTo(expectedImageRect.right + 0.01));
          expect(noteBoxRect.bottom, lessThanOrEqualTo(expectedImageRect.bottom + 0.01));
        }
      },
    );

    testWidgets('Edit Mode supports dragging and resizing boxes in image pixel coordinates', (tester) async {
      int? movedX;
      int? movedY;
      int? movedW;
      int? movedH;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 500,
                height: 500,
                child: PostNotesOverlay(
                  notes: sampleNotes,
                  imageWidth: 1000,
                  imageHeight: 1000,
                  isEditing: true,
                  selectedNoteId: 101,
                  onNoteMovedOrResized: (note, x, y, w, h) {
                    movedX = x;
                    movedY = y;
                    movedW = w;
                    movedH = h;
                  },
                ),
              ),
            ),
          ),
        ),
      );

      // Scale is 0.5 (500 / 1000). Dragging box 101 by (+50, +25) screen px
      // moves it by (+100, +50) image px from (100, 200) -> (200, 250).
      await tester.drag(
        find.byKey(const ValueKey('post_note_box_101')),
        const Offset(50, 25),
      );
      await tester.pumpAndSettle();

      expect(movedX, 200);
      expect(movedY, 250);
      expect(movedW, 200);
      expect(movedH, 100);

      // Resize handle on box 101: drag by (+40, +20) screen px => (+80, +40) image px.
      await tester.drag(
        find.byKey(const ValueKey('post_note_resize_101')),
        const Offset(40, 20),
      );
      await tester.pumpAndSettle();

      expect(movedX, 100);
      expect(movedY, 200);
      expect(movedW, 280);
      expect(movedH, 140);
    });
  });

  group('PostNotesToolbarSheet & showPostNotesManagerSheet', () {
    testWidgets('supports creating, editing, and deleting notes', (tester) async {
      final client = _FakeE621ApiClient();
      client.handlers['POST /notes.json'] = (req) {
        final form = req.formData as Map<String, dynamic>;
        return {
          'id': 303,
          'post_id': form['note[post_id]'],
          'x': form['note[x]'],
          'y': form['note[y]'],
          'width': form['note[width]'],
          'height': form['note[height]'],
          'body': form['note[body]'],
          'is_active': true,
          'version': 1,
          'creator_id': 12,
          'creator_name': 'translator_fox',
        };
      };

      final api = PostNotesApi(client);
      List<PostNoteItem> latestNotes = List.of(sampleNotes);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PostNotesToolbarSheet(
              api: api,
              account: signedInAccount,
              postId: 5000,
              imageWidth: 1000,
              imageHeight: 1000,
              notes: sampleNotes,
              onNotesChanged: (notes) => latestNotes = notes,
            ),
          ),
        ),
      );

      // 1. Add Note
      await tester.tap(find.byKey(const ValueKey('notes_add_button')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('note_editor_body_field')),
        'Brand new translation!',
      );
      await tester.tap(find.byKey(const ValueKey('note_editor_save_button')));
      await tester.pumpAndSettle();

      expect(latestNotes, hasLength(3));
      expect(latestNotes.last.id, 303);
      expect(latestNotes.last.body, 'Brand new translation!');
      expect(
        client.requests.any((r) => r.method == 'POST' && r.path == '/notes.json'),
        isTrue,
      );

      // 2. Edit Note #101
      await tester.tap(find.byKey(const ValueKey('note_edit_button_101')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('note_editor_body_field')),
        'Updated line!',
      );
      await tester.tap(find.byKey(const ValueKey('note_editor_save_button')));
      await tester.pumpAndSettle();

      expect(latestNotes.firstWhere((n) => n.id == 101).body, 'Updated line!');
      expect(
        client.requests.any(
          (r) => r.method == 'PATCH' && r.path == '/notes/101.json',
        ),
        isTrue,
      );

      // 3. Delete Note #102
      await tester.tap(find.byKey(const ValueKey('note_delete_button_102')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('note_delete_confirm')));
      await tester.pumpAndSettle();

      expect(latestNotes.any((n) => n.id == 102), isFalse);
      expect(
        client.requests.any(
          (r) => r.method == 'DELETE' && r.path == '/notes/102.json',
        ),
        isTrue,
      );
    });

    testWidgets('views note versions and reverts a revision', (tester) async {
      final client = _FakeE621ApiClient();
      client.handlers['GET /note_versions.json'] = (_) => [
        {
          'id': 8801,
          'note_id': 101,
          'post_id': 5000,
          'x': 100,
          'y': 200,
          'width': 200,
          'height': 100,
          'body': 'Original v1 wording',
          'is_active': true,
          'version': 1,
          'updater_id': 12,
          'updater_name': 'translator_fox',
        },
      ];
      client.handlers['GET /notes.json'] = (_) => [
        {
          'id': 101,
          'post_id': 5000,
          'x': 100,
          'y': 200,
          'width': 200,
          'height': 100,
          'body': 'Original v1 wording',
          'is_active': true,
          'version': 3,
          'creator_id': 12,
          'creator_name': 'translator_fox',
        },
      ];

      final api = PostNotesApi(client);
      List<PostNoteItem>? refreshedNotes;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PostNotesToolbarSheet(
              api: api,
              account: signedInAccount,
              postId: 5000,
              imageWidth: 1000,
              imageHeight: 1000,
              notes: sampleNotes,
              onNotesChanged: (notes) => refreshedNotes = notes,
            ),
          ),
        ),
      );

      // Tap per-note history icon on note #101
      await tester.tap(find.byKey(const ValueKey('note_history_button_101')));
      await tester.pumpAndSettle();

      expect(find.text('Original v1 wording'), findsOneWidget);
      expect(find.text('Note #101 · v1'), findsOneWidget);

      // Revert to version 8801
      await tester.tap(find.byKey(const ValueKey('note_version_revert_8801')));
      await tester.pumpAndSettle();

      expect(
        client.requests.any(
          (r) =>
              r.method == 'PUT' &&
              r.path == '/notes/101/revert.json' &&
              r.queryParameters?['version_id'] == 8801,
        ),
        isTrue,
      );
      expect(refreshedNotes, hasLength(1));
      expect(refreshedNotes!.first.body, 'Original v1 wording');
    });

    testWidgets('copies notes using 1-tap parent post shortcut and marks post translated', (tester) async {
      final client = _FakeE621ApiClient();
      final api = PostNotesApi(client);
      bool? savedCheck;
      bool? savedPartial;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  showPostNotesManagerSheet(
                    context: context,
                    api: api,
                    account: signedInAccount,
                    postId: 5000,
                    parentPostId: 4999,
                    imageWidth: 1000,
                    imageHeight: 1000,
                    notes: sampleNotes,
                    onTranslationStatusSaved: (check, partial) {
                      savedCheck = check;
                      savedPartial = partial;
                    },
                  );
                },
                child: const Text('Open Notes Manager'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Notes Manager'));
      await tester.pumpAndSettle();

      // Switch to Copy tab and tap 1-tap parent shortcut
      await tester.tap(find.text('Copy'));
      await tester.pumpAndSettle();

      expect(find.text('Copy to Parent Post #4999'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('copy_notes_parent_shortcut')));
      await tester.pumpAndSettle();

      expect(
        client.requests.any(
          (r) =>
              r.method == 'PUT' &&
              r.path == '/posts/5000/copy_notes.json' &&
              (r.formData as Map)['other_post_id'] == 4999,
        ),
        isTrue,
      );
      expect(find.text('Copied notes to post #4999.'), findsOneWidget);

      // Switch to Status (Translate) tab, toggle both switches, and save
      await tester.tap(find.text('Status'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('translate_check_switch')));
      await tester.tap(find.byKey(const ValueKey('translate_partial_switch')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('translate_save_button')));
      await tester.pumpAndSettle();

      expect(savedCheck, isTrue);
      expect(savedPartial, isTrue);
      expect(
        client.requests.any(
          (r) =>
              r.method == 'PUT' &&
              r.path == '/posts/5000/mark_as_translated.json' &&
              (r.formData as Map)['post[translation_check]'] == 'true' &&
              (r.formData as Map)['post[partially_translated]'] == 'true',
        ),
        isTrue,
      );
    });

    testWidgets('disables mutations for anonymous users', (tester) async {
      final api = PostNotesApi(_FakeE621ApiClient());

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PostNotesToolbarSheet(
              api: api,
              account: anonymousAccount,
              postId: 5000,
              imageWidth: 1000,
              imageHeight: 1000,
              notes: sampleNotes,
            ),
          ),
        ),
      );

      expect(
        find.text('Sign in to add, edit, revert, copy, or mark translations.'),
        findsOneWidget,
      );
      final addButton = tester.widget<FilledButton>(
        find.byKey(const ValueKey('notes_add_button')),
      );
      expect(addButton.onPressed, isNull);
      expect(find.byKey(const ValueKey('note_edit_button_101')), findsNothing);
      expect(find.byKey(const ValueKey('note_delete_button_101')), findsNothing);
    });

    testWidgets('showPostNoteReaderSheet sets useSafeArea: true under top padding', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(400, 800),
              padding: EdgeInsets.only(top: 48, bottom: 24),
            ),
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 400,
                  height: 400,
                  child: PostNotesOverlay(
                    notes: sampleNotes,
                    imageWidth: 1000,
                    imageHeight: 1000,
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey('post_note_box_101')));
      await tester.pumpAndSettle();

      final sheetFinder = find.byType(BottomSheet);
      expect(sheetFinder, findsOneWidget);
      expect(tester.getTopLeft(sheetFinder).dy, greaterThanOrEqualTo(48.0));
      final route =
          ModalRoute.of(tester.element(sheetFinder))
              as ModalBottomSheetRoute<void>;
      expect(route.useSafeArea, isTrue);
    });
  });
}
