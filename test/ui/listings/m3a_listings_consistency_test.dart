import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/listings/site_listings_models.dart';
import 'package:e305/data/tools/tagger_uploader_tools_api.dart';
import 'package:e305/ui/listings/activity_listings_screens.dart';
import 'package:e305/ui/listings/community_transparency_screens.dart';
import 'package:e305/ui/listings/discovery_listings_screens.dart';
import 'package:e305/ui/listings/listing_scaffold_widgets.dart';
import 'package:e305/ui/listings/social_listings_screens.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:e305/ui/widgets/bottom_chrome.dart';
import 'package:e305/ui/widgets/expressive_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _M3aMockAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    final method = options.method.toUpperCase();
    Object body = const <Object>[];

    if (path.endsWith('/saved_searches.json') && method == 'GET') {
      body = [
        {
          'id': 80,
          'name': 'Cozy foxes with a long descriptive label',
          'query': 'fox forest rating:s',
          'is_tracked': true,
          'new_count': 3,
        },
        {
          'id': 81,
          'name': 'subscriptions',
          'query': 'search:subscriptions',
          'is_tracked': true,
          'is_subscription': true,
          'tag_count': 12,
        },
      ];
    } else if (path.endsWith('/post_events.json')) {
      body = {
        'post_events': [
          {
            'id': 90,
            'post_id': 888,
            'action': 'approved',
            'creator_name': 'janitor_1',
            'created_at': '2026-11-22T12:00:00.000Z',
            'extra_data': {'reason': 'Clean quality upload'},
          },
        ],
      };
    } else if (path.endsWith('/notes.json')) {
      body = [
        {
          'id': 100,
          'post_id': 999,
          'body': 'Translated sign text for narrow viewport wrap',
          'width': 120,
          'height': 40,
          'is_active': true,
          'creator_name': 'translator',
          'created_at': '2026-11-22T12:00:00.000Z',
        },
      ];
    } else if (path.endsWith('/bans.json')) {
      body = [
        {
          'id': 110,
          'user_id': 555,
          'user_name': 'spammer_bot_with_long_name',
          'banner_name': 'mod_1',
          'reason': 'Automated spam uploads',
          'duration': 30,
          'expires_at': '2099-01-01T00:00:00.000Z',
          'created_at': '2026-11-22T12:00:00.000Z',
        },
      ];
    } else if (path.endsWith('/avoid_postings.json')) {
      body = [
        {
          'id': 302,
          'artist_name': 'conditional_artist_long_name',
          'other_names': ['alias_one', 'alias_two'],
          'is_active': true,
          'details': 'Only official commissions with permission.',
          'updated_at': '2026-11-22T12:00:00.000Z',
        },
      ];
    } else if (path.endsWith('/avoid_posting_versions.json')) {
      body = [
        {
          'id': 910,
          'avoid_posting_id': 302,
          'updater_id': 1,
          'updater_name': 'bd_staff_fox',
          'is_active': true,
          'details': 'Updated commission rule details.',
          'updated_at': '2026-11-22T12:00:00.000Z',
        },
      ];
    } else if (path.endsWith('/mod_actions.json')) {
      body = [
        {
          'id': 401,
          'creator_id': 7,
          'creator_name': 'moderator_wolf',
          'action': 'user_ban',
          'created_at': '2026-11-22T12:00:00.000Z',
          'values': {'post_id': 90001, 'duration': 7},
        },
      ];
    } else if (path.endsWith('/takedowns.json') && method == 'GET') {
      body = [
        {
          'id': 612,
          'status': 'pending',
          'post_count': 2,
          'post_ids': [90001, 90002],
          'reason': 'Artist requested removal of Patreon exclusives.',
          'reason_hidden': false,
          'created_at': '2026-11-22T12:00:00.000Z',
        },
      ];
    } else if (path.endsWith('/takedowns/612.json')) {
      body = {
        'id': 612,
        'status': 'pending',
        'post_count': 2,
        'post_ids': [90001, 90002],
        'approver_id': 5,
        'reason': 'Artist requested removal of Patreon exclusives.',
        'source': 'https://example.com/artist',
        'instructions': 'Remove all Patreon sets.',
        'notes': 'Verified gallery ownership.',
        'reason_hidden': false,
        'created_at': '2026-11-22T12:00:00.000Z',
        'updated_at': '2026-11-22T13:00:00.000Z',
      };
    } else if (path.endsWith('/artists.json')) {
      body = [
        {
          'id': 1,
          'name': 'alpha_fox_illustrator',
          'other_names': ['afox', 'alpha_alias'],
          'group_name': 'fox_studio',
          'is_locked': true,
          'urls': [
            {'url': 'https://example.com/alpha', 'is_active': true},
          ],
          'notes': '[b]Digital illustrator[/b]',
        },
      ];
    } else if (path.endsWith('/tags.json')) {
      body = [
        {
          'id': 10,
          'name':
              'extremely_long_species_and_character_tag_name_for_narrow_wrap',
          'category': 5,
          'post_count': 1234567,
          'is_locked': true,
        },
      ];
    } else if (path.endsWith('/wiki_pages.json')) {
      body = [
        {
          'id': 20,
          'title': 'fox_species_guide',
          'body': 'h4. Foxes\nSee [[canine]] for more.',
          'category_name': '5',
          'is_locked': true,
          'updated_at': '2026-11-22T12:00:00.000Z',
        },
      ];
    } else if (path.endsWith('/wiki_pages/fox_species_guide.json')) {
      body = {
        'id': 20,
        'title': 'fox_species_guide',
        'body': 'Detailed wiki article body.',
        'parent': 'very_long_parent_wiki_article_title_for_wrapping',
        'other_names': ['foxes', 'vulpes'],
        'category_id': 5,
        'is_locked': true,
        'updated_at': '2026-11-22T12:00:00.000Z',
      };
    } else if (path.endsWith('/post_sets.json')) {
      body = [
        {
          'id': 30,
          'name': 'Best Landscapes & Commissions Collection',
          'shortname': 'best_landscapes',
          'description': '[i]Curated scenery[/i]',
          'is_public': true,
          'post_count': 12,
          'creator_name': 'curator',
          'updated_at': '2026-11-22T12:00:00.000Z',
        },
      ];
    } else if (path.endsWith('/comments.json')) {
      body = [
        {
          'id': 40,
          'post_id': 777888,
          'body': 'Lovely shading!',
          'score': 9,
          'is_sticky': true,
          'creator_name': 'fan_user_long_name',
          'created_at': '2026-11-22T12:00:00.000Z',
        },
        {
          'id': 41,
          'post_id': 777888,
          'body': 'Second comment in the same post group.',
          'score': -2,
          'creator_name': 'critic_user',
          'created_at': '2026-11-22T12:05:00.000Z',
        },
      ];
    } else if (path.endsWith('/blips.json')) {
      body = [
        {
          'id': 50,
          'body': 'Good evening everyone!',
          'creator_name': 'blipper_long_username',
          'response_to': 49,
          'created_at': '2026-11-22T12:00:00.000Z',
        },
      ];
    } else if (path.endsWith('/users.json')) {
      body = [
        {
          'id': 60,
          'name': 'maple_wolf_curator',
          'level': 35,
          'level_string': 'Janitor',
          'is_banned': true,
          'post_upload_count': 45,
          'favorite_count': 310,
          'created_at': '2024-01-01T00:00:00.000Z',
        },
      ];
    } else if (path.endsWith('/dmails.json')) {
      body = [
        {
          'id': 70,
          'title': 'Welcome aboard — important account onboarding notice',
          'body': 'Thanks for joining!',
          'from_name': 'admin_fox',
          'to_name': 'tester',
          'is_read': false,
          'created_at': '2026-11-22T12:00:00.000Z',
        },
        {
          'id': 71,
          'title': 'Follow-up message',
          'body': 'Second DMail body.',
          'from_name': 'mod_wolf',
          'to_name': 'tester',
          'is_read': true,
          'created_at': '2026-11-22T11:00:00.000Z',
        },
      ];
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

Future<({AccountRepository accountRepo, E621ApiClient api})> _buildDeps({
  bool signedIn = true,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final accountRepo = AccountRepository(prefs);
  await accountRepo.load();
  await accountRepo.saveAndActivate(
    host: 'https://e926.net',
    username: signedIn ? 'tester' : null,
    apiKey: signedIn ? 'secret' : null,
  );
  final dio = Dio()..httpClientAdapter = _M3aMockAdapter();
  final api = E621ApiClient(
    dio: dio,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
    retryDelay: Duration.zero,
  );
  return (accountRepo: accountRepo, api: api);
}

Future<void> _pumpWithCondition(
  WidgetTester tester, {
  required ThemeData theme,
  required Size size,
  required TextScaler textScaler,
  required Widget child,
  double viewInsetsBottom = 0,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(
        size: size,
        textScaler: textScaler,
        viewInsets: EdgeInsets.only(bottom: viewInsetsBottom),
      ),
      child: MaterialApp(key: UniqueKey(), theme: theme, home: child),
    ),
  );
  await tester.pumpAndSettle();
}

void _expectDesignAuditClean(
  WidgetTester tester, {
  required String contextLabel,
}) {
  expect(
    tester.takeException(),
    isNull,
    reason: '$contextLabel: unexpected framework/overflow exception',
  );
  expect(
    find.byType(ElevatedButton),
    findsNothing,
    reason: '$contextLabel: ElevatedButton forbidden per DESIGN.md',
  );
  for (final element in find.byType(ListTile).evaluate()) {
    final tile = element.widget as ListTile;
    expect(
      tile.dense,
      isNot(true),
      reason: '$contextLabel: dense ListTile found (${tile.key})',
    );
  }
  for (final element in find.byType(SwitchListTile).evaluate()) {
    final tile = element.widget as SwitchListTile;
    expect(
      tile.dense,
      isNot(true),
      reason: '$contextLabel: dense SwitchListTile found (${tile.key})',
    );
  }
  for (final element in find.byType(CheckboxListTile).evaluate()) {
    final tile = element.widget as CheckboxListTile;
    expect(
      tile.dense,
      isNot(true),
      reason: '$contextLabel: dense CheckboxListTile found (${tile.key})',
    );
  }
  for (final element in find.byType(FittedBox).evaluate()) {
    final box = element.widget as FittedBox;
    if (box.fit == BoxFit.scaleDown) {
      final hasText = find
          .descendant(of: find.byWidget(box), matching: find.byType(Text))
          .evaluate()
          .isNotEmpty;
      expect(
        hasText,
        isFalse,
        reason:
            '$contextLabel: FittedBox(scaleDown) wrapping Text (${box.key})',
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
        reason: '$contextLabel: Text "${text.data}" has fontSize $size < 11.0',
      );
    }
  }
  for (final element in find.byType(ActionChip).evaluate()) {
    final chip = element.widget as ActionChip;
    expect(
      chip.visualDensity,
      isNot(VisualDensity.compact),
      reason:
          '$contextLabel: ActionChip ${chip.key} uses VisualDensity.compact',
    );
  }
  for (final element in find.byType(IconButton).evaluate()) {
    final btn = element.widget as IconButton;
    expect(
      btn.visualDensity,
      isNot(VisualDensity.compact),
      reason: '$contextLabel: IconButton ${btn.key} uses VisualDensity.compact',
    );
  }
}

void _expectActionPillUniform(
  WidgetTester tester, {
  required String contextLabel,
}) {
  final pillFinder = find.byType(AppActionPill);
  expect(
    pillFinder,
    findsWidgets,
    reason: '$contextLabel: expected AppActionPill',
  );
  final activePill = pillFinder.last;
  expect(
    tester.getSize(activePill).height,
    greaterThanOrEqualTo(48.0),
    reason: '$contextLabel: AppActionPill height < 48',
  );

  final iconBtns = find.descendant(
    of: activePill,
    matching: find.byType(IconButton),
  );
  final popupBtns = find.descendant(
    of: activePill,
    matching: find.byWidgetPredicate((w) => w is PopupMenuButton),
  );

  final heights = <double>[];
  for (final element in iconBtns.evaluate()) {
    final box = element.renderObject! as RenderBox;
    final button = element.widget as IconButton;
    final unscaled = MediaQuery.textScalerOf(element) == TextScaler.noScaling;
    heights.add(box.size.height);
    expect(
      button.visualDensity,
      isNot(VisualDensity.compact),
      reason: '$contextLabel: ${button.key} uses VisualDensity.compact',
    );
    expect(box.size.width, greaterThanOrEqualTo(44.0));
    if (unscaled) {
      expect(box.size.height, equals(44.0));
    } else {
      expect(box.size.height, greaterThanOrEqualTo(44.0));
    }
  }
  for (final element in popupBtns.evaluate()) {
    final box = element.renderObject! as RenderBox;
    final popup = element.widget as PopupMenuButton<dynamic>;
    final unscaled = MediaQuery.textScalerOf(element) == TextScaler.noScaling;
    heights.add(box.size.height);
    expect(
      popup.padding,
      equals(EdgeInsets.zero),
      reason: '$contextLabel: PopupMenuButton ${popup.key} padding != zero',
    );
    expect(box.size.width, greaterThanOrEqualTo(44.0));
    if (unscaled) {
      expect(box.size.height, equals(44.0));
    } else {
      expect(box.size.height, greaterThanOrEqualTo(44.0));
    }
  }
  expect(heights, isNotEmpty);
  expect(heights.map((h) => h.roundToDouble()).toSet().length, 1);
}

Future<void> _expectSearchBarCompliant(
  WidgetTester tester, {
  required String contextLabel,
}) async {
  final barFinder = find.byType(SearchBar);
  expect(
    barFinder,
    findsOneWidget,
    reason: '$contextLabel: expected SearchBar',
  );
  expect(tester.getSize(barFinder).height, greaterThanOrEqualTo(54.0));

  void verifyBar(String phase) {
    final forbidden = find.descendant(
      of: barFinder,
      matching: find.byWidgetPredicate(
        (w) =>
            w is PopupMenuButton ||
            w is ListingCreateButton ||
            w is TextButton ||
            w is ActionChip ||
            w is FilterChip ||
            w is ChoiceChip ||
            w is InputChip ||
            w is MenuAnchor ||
            w is OutlinedButton ||
            w is FilledButton ||
            w is ElevatedButton ||
            w is DropdownButton ||
            w is SegmentedButton,
      ),
    );
    expect(
      forbidden,
      findsNothing,
      reason: '$contextLabel ($phase): forbidden control inside SearchBar',
    );

    final icons = find.descendant(
      of: barFinder,
      matching: find.byType(IconButton),
    );
    for (final element in icons.evaluate()) {
      final btn = element.widget as IconButton;
      final box = element.renderObject! as RenderBox;
      expect(box.size.width, greaterThanOrEqualTo(40.0));
      expect(box.size.height, greaterThanOrEqualTo(40.0));
      final isMenu =
          btn.key == const ValueKey('listing_search_menu_button') ||
          btn.tooltip == 'Open navigation menu';
      final isClear =
          btn.key == const ValueKey('listing_search_clear_button') ||
          btn.tooltip == 'Clear search';
      final innerIcon = btn.icon;
      final isRefresh =
          innerIcon is Icon &&
          (innerIcon.icon == Icons.refresh_rounded ||
              innerIcon.icon == Icons.refresh);
      final isSend = innerIcon is Icon && innerIcon.icon == Icons.send_rounded;
      expect(
        isMenu || isClear || isRefresh || isSend,
        isTrue,
        reason:
            '$contextLabel ($phase): unexpected IconButton inside SearchBar (${btn.key}, ${btn.tooltip})',
      );
    }
  }

  verifyBar('initial');
  await tester.enterText(barFinder, 'fox');
  await tester.pump();
  verifyBar('with_text');
  expect(
    find.descendant(
      of: find.byKey(const ValueKey('listing_search_actions_pill')),
      matching: find.byKey(const ValueKey('listing_search_clear_button')),
    ),
    findsOneWidget,
  );
  await tester.enterText(barFinder, '');
  await tester.pump();

  final pillFinder = find.byType(AppActionPill);
  if (pillFinder.evaluate().isNotEmpty) {
    expect(
      tester.getRect(pillFinder.last).bottom,
      lessThanOrEqualTo(tester.getRect(barFinder).top + 0.5),
    );
  }
}

void main() {
  group('M3a Group 1 — AppActionPill 44x44 uniformity & non-dense menus', () {
    testWidgets(
      'all 9 action-pill listing screens enforce 44x44 uniform buttons at 412x915@1.0x and 320x568@2.0x',
      (tester) async {
        final deps = await _buildDeps();
        final theme = buildAppTheme(brightness: Brightness.dark);

        final screens = <({String name, Widget Function() build})>[
          (
            name: 'SavedSearchesScreen',
            build: () => SavedSearchesScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
          (
            name: 'BansScreen',
            build: () => BansScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
          (
            name: 'ArtistsScreen',
            build: () => ArtistsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
          (
            name: 'TagsScreen',
            build: () => TagsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
          (
            name: 'WikiScreen',
            build: () => WikiScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
          (
            name: 'SetsScreen',
            build: () => SetsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
          (
            name: 'BlipsScreen',
            build: () => BlipsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
          (
            name: 'UsersScreen',
            build: () => UsersScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
          (
            name: 'DMailsScreen',
            build: () => DMailsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
        ];

        for (final cfg in const [
          (size: Size(412, 915), scale: TextScaler.noScaling, tag: '412@1x'),
          (size: Size(320, 568), scale: TextScaler.linear(2.0), tag: '320@2x'),
        ]) {
          for (final entry in screens) {
            await _pumpWithCondition(
              tester,
              theme: theme,
              size: cfg.size,
              textScaler: cfg.scale,
              child: entry.build(),
            );
            _expectActionPillUniform(
              tester,
              contextLabel: '${entry.name} @ ${cfg.tag}',
            );
          }
        }
      },
    );

    testWidgets(
      'ListingSortMenuButton screens & TagsScreen card menu render non-dense menus',
      (tester) async {
        final deps = await _buildDeps();
        final theme = buildAppTheme(brightness: Brightness.light);

        for (final entry in <({String name, Widget Function() build})>[
          (
            name: 'BansScreen',
            build: () => BansScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
          (
            name: 'ArtistsScreen',
            build: () => ArtistsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
          (
            name: 'TagsScreen',
            build: () => TagsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
          (
            name: 'WikiScreen',
            build: () => WikiScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
          (
            name: 'SetsScreen',
            build: () => SetsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
          (
            name: 'UsersScreen',
            build: () => UsersScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
        ]) {
          await _pumpWithCondition(
            tester,
            theme: theme,
            size: const Size(412, 915),
            textScaler: TextScaler.noScaling,
            child: entry.build(),
          );
          final sortFinder = find.byType(ListingSortMenuButton<String>);
          expect(sortFinder, findsOneWidget, reason: entry.name);
          await tester.tap(sortFinder);
          await tester.pumpAndSettle();
          expect(find.byIcon(Icons.check_rounded), findsWidgets);
          expect(
            find.byWidgetPredicate((w) => w is ListTile && w.dense == true),
            findsNothing,
          );
          await tester.tapAt(const Offset(10, 10));
          await tester.pumpAndSettle();
        }

        // TagsScreen card PopupMenuButton has no dense: true ListTile.
        await _pumpWithCondition(
          tester,
          theme: theme,
          size: const Size(320, 568),
          textScaler: const TextScaler.linear(2.0),
          child: TagsScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
          ),
        );
        await tester.tap(find.byKey(const ValueKey('tag_actions_10')));
        await tester.pumpAndSettle();
        expect(find.text('Related tags'), findsOneWidget);
        expect(
          find.byWidgetPredicate((w) => w is ListTile && w.dense == true),
          findsNothing,
        );
      },
    );
  });

  group(
    'M3a Group 2 — SearchBar allowlist & 40x40 sizing (all 15 screens)',
    () {
      testWidgets(
        'all 15 M3a listing screens keep only Clear/Refresh in SearchBar at >=40x40',
        (tester) async {
          final deps = await _buildDeps();
          final theme = buildAppTheme(brightness: Brightness.light);

          final screens = <({String name, Widget Function() build})>[
            (
              name: 'SavedSearchesScreen',
              build: () => SavedSearchesScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.api,
              ),
            ),
            (
              name: 'PostEventsScreen',
              build: () => PostEventsScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.api,
              ),
            ),
            (
              name: 'NotesScreen',
              build: () => NotesScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.api,
              ),
            ),
            (
              name: 'BansScreen',
              build: () => BansScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.api,
              ),
            ),
            (
              name: 'AvoidPostingsScreen',
              build: () => AvoidPostingsScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.api,
              ),
            ),
            (
              name: 'ModActionsScreen',
              build: () => ModActionsScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.api,
              ),
            ),
            (
              name: 'TakedownsScreen',
              build: () => TakedownsScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.api,
              ),
            ),
            (
              name: 'ArtistsScreen',
              build: () => ArtistsScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.api,
              ),
            ),
            (
              name: 'TagsScreen',
              build: () => TagsScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.api,
              ),
            ),
            (
              name: 'WikiScreen',
              build: () => WikiScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.api,
              ),
            ),
            (
              name: 'SetsScreen',
              build: () => SetsScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.api,
              ),
            ),
            (
              name: 'CommentsScreen',
              build: () => CommentsScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.api,
              ),
            ),
            (
              name: 'BlipsScreen',
              build: () => BlipsScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.api,
              ),
            ),
            (
              name: 'UsersScreen',
              build: () => UsersScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.api,
              ),
            ),
            (
              name: 'DMailsScreen',
              build: () => DMailsScreen(
                accountRepository: deps.accountRepo,
                apiClient: deps.api,
              ),
            ),
          ];

          for (final entry in screens) {
            await _pumpWithCondition(
              tester,
              theme: theme,
              size: const Size(320, 568),
              textScaler: TextScaler.noScaling,
              child: entry.build(),
            );
            await _expectSearchBarCompliant(tester, contextLabel: entry.name);
          }
        },
      );
    },
  );

  group('M3a Group 3 — {Light, Dark, AMOLED} x 320x568 x 2.0x Matrix', () {
    testWidgets(
      'all 15 listings + detail screens render zero overflows across Light, Dark, AMOLED at 320x568 @ 2.0x',
      (tester) async {
        final deps = await _buildDeps();
        final themes = <({String name, ThemeData theme})>[
          (name: 'Light', theme: buildAppTheme(brightness: Brightness.light)),
          (name: 'Dark', theme: buildAppTheme(brightness: Brightness.dark)),
          (
            name: 'AMOLED',
            theme: buildAppTheme(
              brightness: Brightness.dark,
              useAmoledDark: true,
            ),
          ),
        ];

        final sampleArticle = WikiArticle(
          id: 20,
          title: 'fox_species_guide',
          body: 'Sample wiki article content for narrow screen audit.',
          otherNames: const ['foxes', 'vulpes'],
          categoryName: '5',
          isLocked: true,
          parent: 'very_long_parent_wiki_article_title_for_wrapping',
          updatedAt: DateTime.utc(2026, 11, 22, 12),
        );
        final sampleSet = PostSetItem(
          id: 30,
          name: 'Best Landscapes & Commissions Collection',
          shortname: 'best_landscapes',
          description: 'Curated scenery description.',
          isPublic: false,
          postCount: 12,
          creatorId: 1,
          creatorName: 'curator',
          updatedAt: DateTime.utc(2026, 11, 22, 12),
        );
        final sampleDMail = DMailItem(
          id: 70,
          title: 'Welcome aboard — important account onboarding notice',
          body: 'Thanks for joining e305!',
          fromName: 'admin_fox',
          toName: 'tester',
          isRead: true,
          createdAt: DateTime.utc(2026, 11, 22, 12),
        );

        final screens = <({String name, Widget Function() build})>[
          (
            name: 'SavedSearchesScreen',
            build: () => SavedSearchesScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
          (
            name: 'PostEventsScreen',
            build: () => PostEventsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
              onSearchTagQuery: (_) {},
            ),
          ),
          (
            name: 'NotesScreen',
            build: () => NotesScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
              onSearchTagQuery: (_) {},
            ),
          ),
          (
            name: 'BansScreen',
            build: () => BansScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
          (
            name: 'AvoidPostingsScreen',
            build: () => AvoidPostingsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
          (
            name: 'ModActionsScreen',
            build: () => ModActionsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
              onOpenPostId: (_) {},
              onOpenUserName: (_) {},
            ),
          ),
          (
            name: 'TakedownsScreen',
            build: () => TakedownsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
          (
            name: 'ArtistsScreen',
            build: () => ArtistsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
          (
            name: 'TagsScreen',
            build: () => TagsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
          (
            name: 'WikiScreen',
            build: () => WikiScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
          (
            name: 'WikiArticleDetailScreen',
            build: () => WikiArticleDetailScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
              article: sampleArticle,
              onSearchTagQuery: (_) {},
            ),
          ),
          (
            name: 'SetsScreen',
            build: () => SetsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
          (
            name: 'SetDetailScreen',
            build: () => SetDetailScreen(
              postSet: sampleSet,
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
              onSearchTagQuery: (_) {},
            ),
          ),
          (
            name: 'CommentsScreen',
            build: () => CommentsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
              onSearchTagQuery: (_) {},
            ),
          ),
          (
            name: 'BlipsScreen',
            build: () => BlipsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
          (
            name: 'UsersScreen',
            build: () => UsersScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
              onSearchTagQuery: (_) {},
            ),
          ),
          (
            name: 'DMailsScreen',
            build: () => DMailsScreen(
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
          (
            name: 'DMailDetailScreen',
            build: () => DMailDetailScreen(
              dmail: sampleDMail,
              accountRepository: deps.accountRepo,
              apiClient: deps.api,
            ),
          ),
        ];

        for (final t in themes) {
          for (final entry in screens) {
            await _pumpWithCondition(
              tester,
              theme: t.theme,
              size: const Size(320, 568),
              textScaler: const TextScaler.linear(2.0),
              child: entry.build(),
            );
            _expectDesignAuditClean(
              tester,
              contextLabel: '${entry.name} [${t.name} 320x568@2.0x]',
            );
          }
        }
      },
    );

    testWidgets(
      'interactive states, modals & dialogs render cleanly at 320x568 @ 2.0x',
      (tester) async {
        final deps = await _buildDeps();
        final anonDeps = await _buildDeps(signedIn: false);
        final amoled = buildAppTheme(
          brightness: Brightness.dark,
          useAmoledDark: true,
        );

        // 1. CommentsScreen By-Post grouped view
        await _pumpWithCondition(
          tester,
          theme: amoled,
          size: const Size(320, 568),
          textScaler: const TextScaler.linear(2.0),
          child: CommentsScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
            onSearchTagQuery: (_) {},
          ),
        );
        final byPostChip = find.byKey(const ValueKey('comments_group_post'));
        await tester.ensureVisible(byPostChip);
        await tester.pumpAndSettle();
        await tester.tap(byPostChip);
        await tester.pumpAndSettle();
        _expectDesignAuditClean(tester, contextLabel: 'CommentsScreen[ByPost]');

        // 2. DMailsScreen multi-select batch bar + confirmExpressiveActionDialog
        await _pumpWithCondition(
          tester,
          theme: amoled,
          size: const Size(320, 568),
          textScaler: const TextScaler.linear(2.0),
          child: DMailsScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
          ),
        );
        final card70 = find.byKey(const ValueKey('dmail_card_70'));
        final gesture = await tester.startGesture(tester.getCenter(card70));
        await tester.pump(kLongPressTimeout + const Duration(milliseconds: 80));
        await gesture.up();
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('dmails_batch_bar')), findsOneWidget);
        _expectDesignAuditClean(tester, contextLabel: 'DMailsScreen[BatchBar]');

        await tester.tap(find.byKey(const ValueKey('dmails_batch_delete')));
        await tester.pumpAndSettle();
        expect(find.byType(ExpressiveDialog), findsOneWidget);
        expect(
          find.byKey(const ValueKey('dmails_batch_delete_confirm')),
          findsOneWidget,
        );
        _expectDesignAuditClean(
          tester,
          contextLabel: 'DMailsScreen[DeleteDialog]',
        );

        // 3. BlipsScreen New Blip ExpressiveDialog
        await _pumpWithCondition(
          tester,
          theme: amoled,
          size: const Size(320, 568),
          textScaler: const TextScaler.linear(2.0),
          child: BlipsScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
          ),
        );
        await tester.tap(find.byKey(const ValueKey('new_blip_button')));
        await tester.pumpAndSettle();
        expect(find.byType(ExpressiveDialog), findsOneWidget);
        _expectDesignAuditClean(tester, contextLabel: 'BlipsScreen[NewDialog]');

        // 4. SetDetailScreen ExpressiveDialog delete confirmation
        await _pumpWithCondition(
          tester,
          theme: amoled,
          size: const Size(320, 568),
          textScaler: const TextScaler.linear(2.0),
          child: SetDetailScreen(
            postSet: PostSetItem(
              id: 30,
              name: 'Best Landscapes',
              shortname: 'best_landscapes',
              description: '',
              isPublic: true,
              postCount: 12,
            ),
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
          ),
        );
        await tester.tap(find.byKey(const ValueKey('set_delete_button')));
        await tester.pumpAndSettle();
        expect(find.byType(ExpressiveDialog), findsOneWidget);
        expect(
          find.byKey(const ValueKey('set_detail_confirm_delete_button')),
          findsOneWidget,
        );
        _expectDesignAuditClean(
          tester,
          contextLabel: 'SetDetailScreen[DeleteDialog]',
        );

        // 5. showSubmitTakedownSheet (anonymous banner + keyboard open)
        await _pumpWithCondition(
          tester,
          theme: amoled,
          size: const Size(320, 568),
          textScaler: const TextScaler.linear(2.0),
          viewInsetsBottom: 180,
          child: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => showSubmitTakedownSheet(
                    context: context,
                    toolsApi: TaggerUploaderToolsApi(anonDeps.api),
                    account:
                        anonDeps.accountRepo.activeAccount ??
                        SiteAccount(id: 'anon', host: 'https://e926.net'),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        expect(find.byType(ExpressiveHeaderBar), findsOneWidget);
        await tester.scrollUntilVisible(
          find.byType(ExpressiveBannerCard),
          150,
          scrollable: find.byType(Scrollable).last,
        );
        expect(find.byType(ExpressiveBannerCard), findsOneWidget);
        _expectDesignAuditClean(
          tester,
          contextLabel: 'SubmitTakedownSheet[320@2x+IME]',
        );

        // 6. TakedownsScreen detail sheet
        await _pumpWithCondition(
          tester,
          theme: amoled,
          size: const Size(320, 568),
          textScaler: const TextScaler.linear(2.0),
          child: TakedownsScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
          ),
        );
        final takedownCard = find.byKey(const ValueKey('takedown_card_612'));
        await tester.tapAt(
          tester.getTopLeft(takedownCard) + const Offset(24, 24),
        );
        await tester.pumpAndSettle();
        expect(find.byType(ExpressiveHeaderBar), findsOneWidget);
        await tester.scrollUntilVisible(
          find.byType(AppSectionHeader),
          150,
          scrollable: find.byType(Scrollable).last,
        );
        expect(find.byType(AppSectionHeader), findsWidgets);
        _expectDesignAuditClean(
          tester,
          contextLabel: 'TakedownDetailSheet[320@2x]',
        );

        // 7. AvoidPostingsScreen Rule History sheet
        await _pumpWithCondition(
          tester,
          theme: amoled,
          size: const Size(320, 568),
          textScaler: const TextScaler.linear(2.0),
          child: AvoidPostingsScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
          ),
        );
        final historyBtn = find.byKey(
          const ValueKey('avoid_posting_history_302'),
        );
        await tester.scrollUntilVisible(
          historyBtn,
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -220));
        await tester.pumpAndSettle();
        await tester.tap(historyBtn);
        await tester.pumpAndSettle();
        expect(find.byType(ExpressiveHeaderBar), findsOneWidget);
        _expectDesignAuditClean(
          tester,
          contextLabel: 'AvoidPostingHistorySheet[320@2x]',
        );
      },
    );
  });
}
