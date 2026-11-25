import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/api/rate_limiter.dart';
import 'package:e305/data/listings/site_listings_models.dart';
import 'package:e305/data/settings/app_settings.dart';
import 'package:e305/ui/community/pools_screen.dart';
import 'package:e305/ui/listings/activity_listings_screens.dart';
import 'package:e305/ui/listings/community_transparency_screens.dart';
import 'package:e305/ui/listings/social_listings_screens.dart';
import 'package:e305/ui/social/news_and_mascots_screens.dart';
import 'package:e305/ui/social/tickets_screen.dart';
import 'package:e305/ui/tags/tag_proposals_screen.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RoutingStubAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    Object body = const <Object>[];

    if (path.endsWith('/post_events.json')) {
      body = [
        {
          'id': 501,
          'post_id': 424242,
          'action': 'approved',
          'creator_id': 12,
          'creator_name': 'janitor_fox',
          'extra_data': {
            'parent_id': 424200,
            'new_owner': 'artist_wolf',
            'reason': 'Clean upload',
          },
          'created_at': '2026-04-01T12:00:00Z',
        },
      ];
    } else if (path.endsWith('/notes.json')) {
      body = [
        {
          'id': 101,
          'post_id': 98765,
          'body': 'Translated sign text',
          'x': 10,
          'y': 20,
          'width': 120,
          'height': 40,
          'is_active': true,
          'creator_name': 'translator_cat',
          'created_at': '2026-04-01T10:00:00Z',
        },
      ];
    } else if (path.endsWith('/bans.json')) {
      body = [
        {
          'id': 201,
          'user_id': 77,
          'user_name': 'troll_user',
          'banner_name': 'mod_owl',
          'reason': 'Repeatedly vandalizing post #55555',
          'duration': 7,
          'expires_at': '2030-01-01T00:00:00Z',
          'created_at': '2026-04-01T09:00:00Z',
        },
      ];
    } else if (path.endsWith('/comments.json')) {
      body = [
        {
          'id': 301,
          'post_id': 777001,
          'creator_id': 33,
          'creator_name': 'comment_deer',
          'body': 'Nice lighting!',
          'score': 4,
          'created_at': '2026-04-01T08:00:00Z',
        },
      ];
    } else if (path.endsWith('/blips.json')) {
      body = [
        {
          'id': 401,
          'creator_id': 44,
          'creator_name': 'blip_otter',
          'body': 'Hello e621!',
          'created_at': '2026-04-01T07:00:00Z',
        },
      ];
    } else if (path.endsWith('/avoid_postings.json')) {
      body = [
        {
          'id': 301,
          'artist_id': 88,
          'artist_name': 'dnp_artist',
          'group_name': 'dnp_studio',
          'other_names': ['dnp_alt_one', 'dnp_alt_two'],
          'details': 'Only commission uploads by the commissioner.',
          'is_active': true,
          'updated_at': '2026-04-01T11:00:00Z',
        },
      ];
    } else if (path.endsWith('/avoid_posting_versions.json')) {
      body = [
        {
          'id': 910,
          'avoid_posting_id': 301,
          'updater_id': 9,
          'updater_name': 'bd_staff_fox',
          'artist_name': 'dnp_artist',
          'details': 'Updated terms.',
          'is_active': true,
          'updated_at': '2026-04-01T11:00:00Z',
        },
      ];
    } else if (path.endsWith('/mod_actions.json')) {
      body = [
        {
          'id': 601,
          'creator_id': 10,
          'creator_name': 'mod_lynx',
          'action': 'post_delete',
          'values': {
            'post_id': 111222,
            'user_name': 'bad_uploader',
            'artist_name': 'strict_artist',
            'tag_name': 'bad_tag',
            'wiki_page_title': 'howto:upload',
            'pool_id': 45,
            'pool_name': 'Comic_Arc',
            'forum_topic_id': 889,
            'post_set_id': 77,
            'set_name': 'Featured_Set',
            'takedown_id': 612,
            'reason': 'Rule violation',
          },
          'created_at': '2026-04-01T12:00:00Z',
        },
        {
          'id': 602,
          'creator_id': 11,
          'creator_name': 'admin_wolf',
          'action': 'tag_alias_create',
          'values': {'antecedent': 'old_fox', 'consequent': 'red_fox'},
          'created_at': '2026-04-01T11:30:00Z',
        },
      ];
    } else if (path.endsWith('/takedowns.json')) {
      body = [
        {
          'id': 612,
          'status': 'approved',
          'approver_id': 55,
          'creator_id': 66,
          'creator_name': 'artist_requester',
          'reason': 'Artist requested removal.',
          'reason_hidden': false,
          'source': 'requested_artist_tag',
          'post_count': 1,
          'post_ids': [90001],
          'created_at': '2026-04-01T10:00:00Z',
        },
      ];
    } else if (path.endsWith('/takedowns/612.json')) {
      body = {
        'id': 612,
        'status': 'approved',
        'approver_id': 55,
        'creator_id': 66,
        'creator_name': 'artist_requester',
        'reason': 'Artist requested removal.',
        'reason_hidden': false,
        'source': 'requested_artist_tag',
        'post_count': 1,
        'post_ids': [90001],
        'created_at': '2026-04-01T10:00:00Z',
      };
    } else if (path.endsWith('/tag_aliases.json')) {
      body = [
        {
          'id': 701,
          'antecedent_name': 'grey_fox',
          'consequent_name': 'gray_fox',
          'status': 'pending',
          'reason': 'Standardize spelling',
          'post_count': 42,
        },
      ];
    } else if (path.endsWith('/tag_implications.json')) {
      body = const <Object>[];
    } else if (path.endsWith('/bulk_update_requests.json')) {
      body = [
        {
          'id': 702,
          'title': 'Fox cleanup',
          'script': 'create alias arctic_vixen -> arctic_fox\ncreate implication arctic_fox -> fox',
          'status': 'pending',
          'reason': 'Cleanup tags',
        },
      ];
    } else if (path.endsWith('/tickets.json')) {
      body = [
        {
          'id': 801,
          'creator_id': 19,
          'creator_name': 'reporter_fox',
          'accused_id': 29,
          'claimant_id': 39,
          'qtype': 'user',
          'disp_id': 29,
          'status': 'pending',
          'reason': 'Harassment in comments',
          'created_at': '2026-04-01T08:00:00Z',
        },
      ];
    } else if (path.endsWith('/news_updates.json')) {
      body = [
        {
          'id': 901,
          'creator_id': 1,
          'creator_name': 'site_admin',
          'message': 'Welcome to the update!',
          'created_at': '2026-04-01T06:00:00Z',
        },
      ];
    } else if (path.endsWith('/pools.json')) {
      body = [
        {
          'id': 950,
          'name': 'Winter_Tales',
          'description': 'Story pool',
          'category': 'series',
          'is_active': true,
          'post_ids': [1001],
          'post_count': 1,
          'creator_name': 'pool_curator',
        },
      ];
    } else if (path.endsWith('/posts.json')) {
      body = {
        'posts': [
          {
            'id': 1001,
            'rating': 's',
            'file': {'ext': 'png', 'width': 800, 'height': 600},
            'preview': {'url': 'https://static1.e926.net/data/preview/a.jpg'},
            'flags': {'deleted': false, 'pending': false},
            'score': {'total': 5},
            'fav_count': 2,
          },
        ],
      };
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

Future<
  ({
    AccountRepository accountRepo,
    SettingsRepository settingsRepo,
    E621ApiClient api,
  })
>
_buildDeps({bool signedIn = true}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final accountRepo = AccountRepository(prefs);
  await accountRepo.load();
  await accountRepo.saveAndActivate(
    host: 'https://e926.net',
    username: signedIn ? 'tester_fox' : null,
    apiKey: signedIn ? 'secret-key' : null,
  );
  final settingsRepo = SettingsRepository(prefs);
  await settingsRepo.load();
  final dio = Dio();
  dio.httpClientAdapter = _RoutingStubAdapter();
  final api = E621ApiClient(
    dio: dio,
    rateLimiter: ApiRateLimiter(minInterval: Duration.zero),
  );
  return (accountRepo: accountRepo, settingsRepo: settingsRepo, api: api);
}

void main() {
  testWidgets(
    'PostEventsScreen opens post directly via onOpenPostId and opens creator/extra entities',
    (tester) async {
      final deps = await _buildDeps();
      final openedPosts = <int>[];
      final openedUsers = <String>[];
      final searched = <String>[];

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: PostEventsScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
            onOpenPostId: openedPosts.add,
            onOpenUserName: openedUsers.add,
            onSearchTagQuery: searched.add,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('post_event_post_501')));
      await tester.pumpAndSettle();
      expect(openedPosts, [424242]);
      expect(searched, isEmpty);

      await tester.tap(find.byKey(const ValueKey('post_event_creator_501')));
      await tester.pumpAndSettle();
      expect(openedUsers, ['janitor_fox']);

      await tester.tap(
        find.byKey(const ValueKey('post_event_extra_post_501_424200')),
      );
      await tester.pumpAndSettle();
      expect(openedPosts, [424242, 424200]);

      await tester.tap(
        find.byKey(const ValueKey('post_event_extra_user_501_artist_wolf')),
      );
      await tester.pumpAndSettle();
      expect(openedUsers, ['janitor_fox', 'artist_wolf']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'NotesScreen, BansScreen, CommentsScreen, BlipsScreen, and DMailDetailScreen route post and user taps',
    (tester) async {
      final deps = await _buildDeps();
      final openedPosts = <int>[];
      final openedUsers = <String>[];

      // 1. NotesScreen
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: NotesScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
            onOpenPostId: openedPosts.add,
            onOpenUserName: openedUsers.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('note_post_pill_101')));
      await tester.tap(find.byKey(const ValueKey('note_creator_101')));
      await tester.pumpAndSettle();
      expect(openedPosts, [98765]);
      expect(openedUsers, ['translator_cat']);

      // 2. BansScreen
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: BansScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
            onOpenPostId: openedPosts.add,
            onOpenUserName: openedUsers.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ban_user_201')));
      await tester.tap(find.byKey(const ValueKey('ban_banner_201')));
      await tester.pumpAndSettle();
      expect(openedUsers, containsAll(['troll_user', 'mod_owl']));

      // 3. CommentsScreen
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: CommentsScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
            onOpenPostId: openedPosts.add,
            onOpenUserName: openedUsers.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('comment_post_301_777001')));
      await tester.tap(find.byKey(const ValueKey('comment_author_301')));
      await tester.pumpAndSettle();
      expect(openedPosts, contains(777001));
      expect(openedUsers, contains('comment_deer'));

      // 4. BlipsScreen
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: BlipsScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
            onOpenPostId: openedPosts.add,
            onOpenUserName: openedUsers.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('blip_author_401')));
      await tester.pumpAndSettle();
      expect(openedUsers, contains('blip_otter'));

      // 5. DMailDetailScreen
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: DMailDetailScreen(
            dmail: DMailItem(
              id: 50,
              title: 'Hello',
              body: 'Body text',
              fromName: 'sender_wolf',
              toName: 'receiver_fox',
              isRead: true,
            ),
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
            onOpenUserName: openedUsers.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('dmail_from_user')));
      await tester.tap(find.byKey(const ValueKey('dmail_to_user')));
      await tester.pumpAndSettle();
      expect(openedUsers, containsAll(['sender_wolf', 'receiver_fox']));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'AvoidPostingsScreen tapping artist name, group, aliases, and rule history updater routes properly',
    (tester) async {
      final deps = await _buildDeps();
      final searched = <String>[];
      final openedUsers = <String>[];

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: AvoidPostingsScreen(
            apiClient: deps.api,
            accountRepository: deps.accountRepo,
            onOpenTagSearch: searched.add,
            onOpenUserName: openedUsers.add,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('avoid_posting_artist_301')));
      await tester.tap(find.byKey(const ValueKey('avoid_posting_group_301')));
      await tester.tap(
        find.byKey(const ValueKey('avoid_posting_alias_301_dnp_alt_one')),
      );
      await tester.pumpAndSettle();
      expect(searched, ['dnp_artist', 'dnp_studio', 'dnp_alt_one']);

      // Open rule history sheet and tap updater
      await tester.tap(find.byKey(const ValueKey('avoid_posting_history_301')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('avoid_posting_history_updater_910')),
      );
      await tester.pumpAndSettle();
      expect(openedUsers, ['bd_staff_fox']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ModActionsScreen routes every entity chip (post, user, artist, tag, wiki, pool, topic, set, takedown) and category pill filters list',
    (tester) async {
      final deps = await _buildDeps();
      final openedPosts = <int>[];
      final openedUsers = <String>[];
      final searchedTags = <String>[];
      final openedArtists = <String>[];
      final openedWikis = <String>[];
      final openedPools = <int>[];
      final openedTopics = <int>[];
      final openedSets = <int>[];

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: ModActionsScreen(
            apiClient: deps.api,
            accountRepository: deps.accountRepo,
            onOpenPostId: openedPosts.add,
            onOpenUserName: openedUsers.add,
            onOpenTagSearch: searchedTags.add,
            onOpenArtistName: openedArtists.add,
            onOpenWiki: openedWikis.add,
            onOpenPoolId: openedPools.add,
            onOpenForumTopicId: openedTopics.add,
            onOpenSetId: openedSets.add,
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> tapKey(String key) async {
        final finder = find.byKey(ValueKey(key));
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tapKey('mod_action_actor_601');
      await tapKey('mod_action_chip_601_post_111222');
      await tapKey('mod_action_chip_601_user_bad_uploader');
      await tapKey('mod_action_chip_601_artist_strict_artist');
      await tapKey('mod_action_chip_601_tag_bad_tag');
      await tapKey('mod_action_chip_601_wiki_howto:upload');
      await tapKey('mod_action_chip_601_pool_45');
      await tapKey('mod_action_chip_601_forum_topic_889');
      await tapKey('mod_action_chip_601_set_77');

      expect(openedUsers, ['mod_lynx', 'bad_uploader']);
      expect(openedPosts, [111222]);
      expect(openedArtists, ['strict_artist']);
      expect(searchedTags, ['bad_tag']);
      expect(openedWikis, ['howto:upload']);
      expect(openedPools, [45]);
      expect(openedTopics, [889]);
      expect(openedSets, [77]);

      // Tapping Takedown chip opens the native Takedown detail sheet
      await tapKey('mod_action_chip_601_takedown_612');
      expect(find.text('Artist requested removal.'), findsOneWidget);
      Navigator.of(tester.element(find.text('Artist requested removal.'))).pop();
      await tester.pumpAndSettle();

      // Tapping the action/category pill on card 601 filters to Posts category
      expect(find.text('Tag Alias Create'), findsOneWidget);
      await tapKey('mod_action_category_pill_601');
      expect(find.text('Post Delete'), findsOneWidget);
      expect(find.text('Tag Alias Create'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'TakedownsScreen, TagProposalsScreen, TicketsScreen, NewsUpdatesScreen, and PoolsScreen route entity taps',
    (tester) async {
      final deps = await _buildDeps();
      final openedPosts = <int>[];
      final openedUsers = <String>[];
      final searched = <String>[];

      // 1. TakedownsScreen detail sheet
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: TakedownsScreen(
            apiClient: deps.api,
            accountRepository: deps.accountRepo,
            onOpenPostId: openedPosts.add,
            onOpenTagSearch: searched.add,
            onOpenUserName: openedUsers.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('takedown_card_612')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('takedown_creator_612')));
      await tester.pumpAndSettle();
      expect(openedUsers, ['artist_requester']);

      // Re-open and tap source search chip
      await tester.tap(find.byKey(const ValueKey('takedown_card_612')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('takedown_source_search_612')),
      );
      await tester.tap(
        find.byKey(const ValueKey('takedown_source_search_612')),
      );
      await tester.pumpAndSettle();
      expect(searched, ['requested_artist_tag']);

      // 2. TagProposalsScreen (aliases + BUR script tags)
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: TagProposalsScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
            onSearchTagQuery: searched.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('grey_fox'));
      await tester.pumpAndSettle();
      expect(searched, contains('grey_fox'));

      await tester.tap(find.byKey(const ValueKey('tag_proposals_tab_burs')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('bur_script_tag_702_arctic_vixen')),
      );
      await tester.pumpAndSettle();
      expect(searched, contains('arctic_vixen'));

      // 3. TicketsScreen (user target + staff creator/accused/claimant)
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: TicketsScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
            isStaff: true,
            onOpenUserName: openedUsers.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ticket_target_801')));
      await tester.tap(find.byKey(const ValueKey('ticket_creator_801')));
      await tester.tap(find.byKey(const ValueKey('ticket_accused_801')));
      await tester.tap(find.byKey(const ValueKey('ticket_claimant_801')));
      await tester.pumpAndSettle();
      expect(openedUsers, containsAll(['29', 'reporter_fox', '39']));

      // 4. NewsUpdatesScreen creator link
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: NewsUpdatesScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
            onOpenUserName: openedUsers.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('news_creator_901')));
      await tester.pumpAndSettle();
      expect(openedUsers, contains('site_admin'));

      // 5. PoolsScreen creator link
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: PoolsScreen(
            accountRepository: deps.accountRepo,
            settingsRepository: deps.settingsRepo,
            apiClient: deps.api,
            onOpenUserName: openedUsers.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pool_creator_950')));
      await tester.pumpAndSettle();
      expect(openedUsers, contains('pool_curator'));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'PostEventsScreen, AvoidPostingsScreen, and ModActionsScreen with all clickable chips pass 320x568 @ 2.0x across Light, Dark, and AMOLED',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await _buildDeps();
      final themes = [
        buildAppTheme(brightness: Brightness.light),
        buildAppTheme(brightness: Brightness.dark),
        buildAppTheme(brightness: Brightness.dark, useAmoledDark: true),
      ];

      for (final theme in themes) {
        for (final screen in [
          PostEventsScreen(
            accountRepository: deps.accountRepo,
            apiClient: deps.api,
            onOpenPostId: (_) {},
            onOpenUserName: (_) {},
            onSearchTagQuery: (_) {},
          ),
          AvoidPostingsScreen(
            apiClient: deps.api,
            accountRepository: deps.accountRepo,
            onOpenTagSearch: (_) {},
            onOpenPostId: (_) {},
            onOpenWiki: (_) {},
            onOpenUserName: (_) {},
          ),
          ModActionsScreen(
            apiClient: deps.api,
            accountRepository: deps.accountRepo,
            onOpenPostId: (_) {},
            onOpenUserName: (_) {},
            onOpenTagSearch: (_) {},
            onOpenArtistName: (_) {},
            onOpenWiki: (_) {},
            onOpenPoolId: (_) {},
            onOpenForumTopicId: (_) {},
            onOpenSetId: (_) {},
          ),
        ]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(2.0)),
                child: child!,
              ),
              home: screen,
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      }
    },
  );
}
