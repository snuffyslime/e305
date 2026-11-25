import 'package:dio/dio.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/accounts/user_permissions.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/ui/post_viewer/post_editor_sheet.dart';
import 'package:e305/ui/post_viewer/tag_category_editor_sheet.dart';
import 'package:e305/ui/tags/tag_autocomplete.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _StubAutocompleteClient extends E621ApiClient {
  _StubAutocompleteClient()
    : super(
        rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
        retryDelay: Duration.zero,
      );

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
  }) async {
    if (query.toLowerCase().contains('sta')) {
      return const [
        TagSuggestion(
          id: 1,
          name: 'standing',
          postCount: 812400,
          category: 0,
        ),
        TagSuggestion(
          id: 2,
          name: 'starry_sky',
          postCount: 25000,
          category: 0,
        ),
      ];
    }
    return const [];
  }
}

PostDetail _sampleDetail({
  bool isRatingLocked = false,
  int? parentId = 4005900,
  List<String> lockedTags = const [],
}) {
  return PostDetail(
    id: 4005902,
    createdAt: DateTime.utc(2026, 1, 1),
    updatedAt: DateTime.utc(2026, 1, 2),
    rating: 'q',
    fileExt: 'png',
    width: 1200,
    height: 900,
    fileSize: 500000,
    md5: 'abc123',
    duration: null,
    previewUrl: null,
    previewWebp: null,
    sampleUrl: null,
    fileUrl: 'https://static1.e621.net/orig.png',
    videoAlternates: const [],
    scoreUp: 10,
    scoreDown: -1,
    scoreTotal: 9,
    favCount: 20,
    isFavorited: false,
    ourScore: 0,
    uploaderId: 77,
    uploaderName: 'uploader_fox',
    parentId: parentId,
    childIds: const [],
    hasActiveChildren: false,
    poolIds: const [],
    tagsByCategory: const {
      PostTagCategory.artist: ['cool_artist'],
      PostTagCategory.species: ['fox'],
      PostTagCategory.general: ['blue_sky'],
    },
    description: 'Initial post description',
    sources: const ['https://furaffinity.net/view/123'],
    isPending: false,
    isFlagged: false,
    isDeleted: false,
    isRatingLocked: isRatingLocked,
    isNoteLocked: false,
    isStatusLocked: false,
    lockedTags: lockedTags,
  );
}

void main() {
  final account = SiteAccount(
    id: 'auth',
    host: 'e621.net',
    username: 'snuffy',
    apiKey: 'key123',
  );
  const memberPerms = UserPermissions(
    userId: 10,
    username: 'snuffy',
    level: 20,
    levelString: 'Member',
  );
  const adminPerms = UserPermissions(
    userId: 1,
    username: 'admin_fox',
    level: 80,
    levelString: 'Admin',
    canApprovePosts: true,
  );

  testWidgets(
    'PostEditorSheet pre-fills all tags incl. artist, allows removing artist, supports autocomplete, and clears parent ID',
    (tester) async {
      PostUpdateRequest? submitted;
      final autocomplete = TagAutocompleteService(
        apiClient: _StubAutocompleteClient(),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  showPostEditorSheet(
                    context: context,
                    detail: _sampleDetail(),
                    account: account,
                    permissions: memberPerms,
                    autocompleteService: autocomplete,
                    autocompleteDebounce: Duration.zero,
                    onSave: (req) async {
                      submitted = req;
                      return null;
                    },
                  );
                },
                child: const Text('Open Editor'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Editor'));
      await tester.pumpAndSettle();

      // Pre-fills artist + species + general tags, description, source, parentId.
      final tagsField = tester.widget<TextField>(
        find.byKey(const ValueKey('editor_tags_field')),
      );
      expect(tagsField.controller!.text, contains('cool_artist'));
      expect(tagsField.controller!.text, contains('fox'));
      expect(tagsField.controller!.text, contains('blue_sky'));

      // Staff Controls must be hidden for Members.
      expect(find.text('Staff controls'), findsNothing);

      // Remove artist tag completely and type 'sta' to trigger autocomplete.
      await tester.enterText(
        find.byKey(const ValueKey('editor_tags_field')),
        'fox blue_sky sta',
      );
      await tester.pumpAndSettle();

      expect(find.text('standing'), findsOneWidget);
      await tester.tap(find.text('standing'));
      await tester.pumpAndSettle();
      expect(tagsField.controller!.text, 'fox blue_sky standing ');

      // Clear parent ID and enter edit reason.
      final editorScrollable = find.descendant(
        of: find.byKey(const ValueKey('editor_scroll_view')),
        matching: find.byType(Scrollable),
      ).first;
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('editor_parent_id_field')),
        200,
        scrollable: editorScrollable,
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('editor_parent_id_field')),
        '',
      );
      await tester.enterText(
        find.byKey(const ValueKey('editor_reason_field')),
        'Removed wrong artist and unlinked parent',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('editor_save_button')));
      await tester.pumpAndSettle();

      expect(submitted, isNotNull);
      expect(submitted!.tagString, 'fox blue_sky standing');
      expect(submitted!.oldTagString, contains('cool_artist'));
      expect(submitted!.clearParent, isTrue);
      expect(submitted!.oldParentId, 4005900);
      expect(
        submitted!.editReason,
        'Removed wrong artist and unlinked parent',
      );
    },
  );

  testWidgets(
    'PostEditorSheet disables rating when locked for Member, validates parent ID, keeps draft on error, and guards unsaved close',
    (tester) async {
      final autocomplete = TagAutocompleteService(
        apiClient: _StubAutocompleteClient(),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  showPostEditorSheet(
                    context: context,
                    detail: _sampleDetail(isRatingLocked: true),
                    account: account,
                    permissions: memberPerms,
                    autocompleteService: autocomplete,
                    autocompleteDebounce: Duration.zero,
                    onSave: (_) async => 'Server rejected: invalid tag',
                  );
                },
                child: const Text('Open Locked Editor'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Locked Editor'));
      await tester.pumpAndSettle();

      // Locked rating notice visible for Member.
      expect(find.textContaining('Rating is locked'), findsOneWidget);

      final editorScrollable = find.descendant(
        of: find.byKey(const ValueKey('editor_scroll_view')),
        matching: find.byType(Scrollable),
      ).first;

      // Invalid non-numeric parent ID blocks submit with inline error.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('editor_parent_id_field')),
        200,
        scrollable: editorScrollable,
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('editor_parent_id_field')),
        'not_a_number',
      );
      await tester.tap(find.byKey(const ValueKey('editor_save_button')));
      await tester.pumpAndSettle();
      expect(find.textContaining('whole number'), findsOneWidget);

      // Fix parent ID, modify description, save -> server error keeps draft open!
      await tester.enterText(
        find.byKey(const ValueKey('editor_parent_id_field')),
        '4005900',
      );
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('editor_description_field')),
        -200,
        scrollable: editorScrollable,
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('editor_description_field')),
        'Unsaved draft description',
      );
      await tester.tap(find.byKey(const ValueKey('editor_save_button')));
      await tester.pumpAndSettle();

      // Scroll to top to see error banner and verify draft text is preserved.
      await tester.drag(
        find.byKey(const ValueKey('editor_scroll_view')),
        const Offset(0, 400),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Server rejected: invalid tag'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('editor_description_field')),
        200,
        scrollable: editorScrollable,
      );
      await tester.pumpAndSettle();
      final descField = tester.widget<TextField>(
        find.byKey(const ValueKey('editor_description_field')),
      );
      expect(descField.controller!.text, 'Unsaved draft description');

      // Closing with unsaved edits prompts discard dialog.
      await tester.tap(find.byKey(const ValueKey('editor_close_button')));
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('editor_save_button')), findsNothing);
    },
  );

  testWidgets(
    'PostEditorSheet shows Staff Controls with locked_tags autocomplete and level-gated toggles for Admin',
    (tester) async {
      PostUpdateRequest? submitted;
      final autocomplete = TagAutocompleteService(
        apiClient: _StubAutocompleteClient(),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  showPostEditorSheet(
                    context: context,
                    detail: _sampleDetail(
                      isRatingLocked: true,
                      lockedTags: const ['fox'],
                    ),
                    account: account,
                    permissions: adminPerms,
                    autocompleteService: autocomplete,
                    autocompleteDebounce: Duration.zero,
                    onSave: (req) async {
                      submitted = req;
                      return null;
                    },
                  );
                },
                child: const Text('Open Staff Editor'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Staff Editor'));
      await tester.pumpAndSettle();

      final editorScrollable = find.descendant(
        of: find.byKey(const ValueKey('editor_scroll_view')),
        matching: find.byType(Scrollable),
      ).first;

      // Staff Controls are displayed directly below (not collapsed in an ExpansionTile).
      expect(find.byType(ExpansionTile), findsNothing);
      final staffHeader = find.text('Staff controls');
      await tester.scrollUntilVisible(
        staffHeader,
        200,
        scrollable: editorScrollable,
      );
      await tester.ensureVisible(staffHeader);
      await tester.pumpAndSettle();
      expect(staffHeader, findsOneWidget);
      expect(
        find.byKey(const ValueKey('editor_staff_controls_card')),
        findsOneWidget,
      );

      // Admin sees locked tags field, Mod+ comment lock, and Admin+ status lock.
      final lockedField = find.byKey(const ValueKey('editor_locked_tags_field'));
      await tester.scrollUntilVisible(
        lockedField,
        200,
        scrollable: editorScrollable,
      );
      await tester.ensureVisible(lockedField);
      await tester.pumpAndSettle();
      await tester.enterText(lockedField, 'fox sta');
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('standing'),
        150,
        scrollable: editorScrollable,
      );
      await tester.ensureVisible(find.text('standing'));
      await tester.pumpAndSettle();
      expect(find.text('standing'), findsOneWidget);
      await tester.tap(find.text('standing'));
      await tester.pumpAndSettle();

      final statusSwitch = find.text('Status locked');
      await tester.scrollUntilVisible(
        statusSwitch,
        200,
        scrollable: editorScrollable,
      );
      await tester.ensureVisible(statusSwitch);
      await tester.pumpAndSettle();
      await tester.tap(statusSwitch);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('editor_save_button')));
      await tester.pumpAndSettle();

      expect(submitted, isNotNull);
      expect(submitted!.lockedTags, 'fox standing');
      expect(submitted!.isStatusLocked, isTrue);
    },
  );

  testWidgets(
    'TagCategoryEditorSheet lists artists, shows warning & Member rules (<100 unlocked), blocks 100+/locked for Member, and unlocks all 9 + is_locked for Admin',
    (tester) async {
      int? savedCategory;
      bool? savedLocked;

      // 1. Member editing unlocked <100 post tag ('cool_artist')
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  showTagCategoryEditorSheet(
                    context: context,
                    detail: _sampleDetail(),
                    permissions: memberPerms,
                    onLookupTag: (name) async {
                      if (name == 'cool_artist') {
                        return const E621TagInfo(
                          id: 101,
                          name: 'cool_artist',
                          category: 0,
                          postCount: 25,
                          isLocked: false,
                        );
                      }
                      return const E621TagInfo(
                        id: 102,
                        name: 'fox',
                        category: 5,
                        postCount: 500,
                        isLocked: true,
                      );
                    },
                    onSaveTagCategory: (tag, newCategory, isLocked) async {
                      savedCategory = newCategory;
                      savedLocked = isLocked;
                      return null;
                    },
                  );
                },
                child: const Text('Open Member Tag Cat'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Member Tag Cat'));
      await tester.pumpAndSettle();

      // Artists are listed alongside other tags.
      expect(find.text('cool_artist'), findsOneWidget);
      expect(find.text('fox'), findsOneWidget);

      // Select 'cool_artist' (<100 unlocked) -> warning banner shown, Admin-only chips disabled.
      await tester.tap(find.text('cool_artist'));
      await tester.pumpAndSettle();
      expect(find.textContaining('every post on e621'), findsOneWidget);

      final metaChip = tester.widget<ChoiceChip>(
        find.byKey(const ValueKey('tag_cat_chip_7')),
      );
      expect(metaChip.onSelected, isNull); // Meta is Admin-only.

      await tester.tap(find.byKey(const ValueKey('tag_cat_chip_1'))); // Artist
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('tag_cat_save_button')));
      await tester.pumpAndSettle();

      expect(savedCategory, 1);
      expect(savedLocked, isNull);

      // 2. Member selecting locked/500-post tag ('fox') -> Admin-only block & Save disabled.
      await tester.tap(find.text('Open Member Tag Cat'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('fox'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Only Admins can edit'), findsOneWidget);
      final saveBtn = tester.widget<FilledButton>(
        find.byKey(const ValueKey('tag_cat_save_button')),
      );
      expect(saveBtn.onPressed, isNull);

      // Dismiss sheet cleanly before opening Admin case.
      Navigator.of(tester.element(find.text('fox'))).pop();
      await tester.pumpAndSettle();

      // 3. Admin selecting locked 500-post tag -> all 9 categories + is_locked enabled!
      savedCategory = null;
      savedLocked = null;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  showTagCategoryEditorSheet(
                    context: context,
                    detail: _sampleDetail(),
                    permissions: adminPerms,
                    onLookupTag: (_) async => const E621TagInfo(
                      id: 102,
                      name: 'fox',
                      category: 5,
                      postCount: 500,
                      isLocked: true,
                    ),
                    onSaveTagCategory: (tag, newCategory, isLocked) async {
                      savedCategory = newCategory;
                      savedLocked = isLocked;
                      return null;
                    },
                  );
                },
                child: const Text('Open Admin Tag Cat'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Admin Tag Cat'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('fox'));
      await tester.pumpAndSettle();

      // Admin can pick Meta (7) and toggle is_locked off.
      await tester.tap(find.byKey(const ValueKey('tag_cat_chip_7')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('tag_cat_locked_switch')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('tag_cat_save_button')));
      await tester.pumpAndSettle();

      expect(savedCategory, 7);
      expect(savedLocked, isFalse);
    },
  );
}
