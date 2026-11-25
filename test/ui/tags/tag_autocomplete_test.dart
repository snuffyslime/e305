import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/api/e621_api_client.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/data/tags/tag_database_repository.dart';
import 'package:e305/ui/post_viewer/tag_category_colors.dart';
import 'package:e305/ui/tags/tag_autocomplete.dart';
import 'package:e305/ui/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _CountingApiClient extends E621ApiClient {
  int autocompleteCalls = 0;

  @override
  Future<List<TagSuggestion>> autocompleteTags({
    required SiteAccount account,
    required String query,
    CancelToken? cancelToken,
  }) async {
    autocompleteCalls++;
    return const [
      TagSuggestion(id: 10, name: 'online_fox', postCount: 1234, category: 5),
    ];
  }
}

class _OfflineFailingApiClient extends E621ApiClient {
  int autocompleteCalls = 0;

  @override
  Future<List<TagSuggestion>> autocompleteTags({
    required SiteAccount account,
    required String query,
    CancelToken? cancelToken,
  }) async {
    autocompleteCalls++;
    throw const ApiException('Offline');
  }
}

void main() {
  test(
    'extractCursorToken and replaceCursorToken preserve prefixes and edit mid-text multi-line tags without jumping cursor',
    () {
      // Single-line negated token.
      final negVal = const TextEditingValue(
        text: 'solo -fo',
        selection: TextSelection.collapsed(offset: 8),
      );
      final negTok = extractCursorToken(negVal.text, negVal.selection.baseOffset);
      expect(negTok, isNotNull);
      expect(negTok!.prefix, '-');
      expect(negTok.cleanWord, 'fo');

      final replacedNeg = replaceCursorToken(negVal, 'fox');
      expect(replacedNeg.text, 'solo -fox ');
      expect(replacedNeg.selection.baseOffset, 'solo -fox '.length);

      // Multi-line mid-text insertion with ~ prefix on line 2.
      const multiText = 'cool_artist\n~fo blue_sky\nhi_res';
      final cursorAfterFo = 'cool_artist\n~fo'.length;
      final multiVal = TextEditingValue(
        text: multiText,
        selection: TextSelection.collapsed(offset: cursorAfterFo),
      );
      final replacedMulti = replaceCursorToken(multiVal, 'fox');
      expect(replacedMulti.text, 'cool_artist\n~fox blue_sky\nhi_res');
      expect(
        replacedMulti.selection.baseOffset,
        'cool_artist\n~fox '.length,
      );
    },
  );

  test(
    'TagAutocompleteService queries local SQLite first, falls back to online API when unsynced, and resolves cheatsheet metatags offline',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final tempDir = await Directory.systemTemp.createTemp('e305_ac_test_');
      addTearDown(() async {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      });

      final account = SiteAccount(id: 'a', host: 'e926.net');
      final apiClient = _CountingApiClient();

      final repo = TagDatabaseRepository(
        prefs: prefs,
        fetchExports: (_) async => [
          DbExportEntry(
            name: 'tags',
            fileName: 'tags.csv.gz',
            fileSize: 100,
            checksum: 'c1',
            updatedAt: DateTime.utc(2026, 11, 20, 4, 0),
            url: 'https://e926.net/tags.csv.gz',
          ),
        ],
        baseDirectoryProvider: () async => tempDir,
        downloadFile: (url, savePath, onProgress) async {
          const csv =
              'id,name,category,post_count,created_at,updated_at,is_locked\n'
              '1,fox,5,150000,2020-01-01,2026-01-01,f\n'
              '2,rat,5,42000,2020-01-01,2026-01-01,f\n'
              '3,rat_tail,0,9000,2020-01-01,2026-01-01,f\n'
              '4,rat_girl,0,4000,2020-01-01,2026-01-01,f\n'
              '5,order_of_the_stick,3,500,2020-01-01,2026-01-01,f\n'
              '6,orderly,0,300,2020-01-01,2026-01-01,f\n'
              '7,standing,0,80000,2020-01-01,2026-01-01,f\n'
              '8,statue,0,15000,2020-01-01,2026-01-01,f\n';
          await File(savePath).writeAsBytes(gzip.encode(utf8.encode(csv)));
        },
      );
      addTearDown(repo.dispose);
      await repo.initialize();

      final service = TagAutocompleteService(
        apiClient: apiClient,
        tagDatabaseRepository: repo,
      );

      // Unsynced: skips <3 chars non-metatags, falls back to online on 3+ chars.
      expect(service.isUsingLocalDatabase, isFalse);
      expect(
        await service.suggest(account: account, rawToken: 'fo'),
        isEmpty,
      );
      expect(apiClient.autocompleteCalls, 0);

      final onlineHits = await service.suggest(
        account: account,
        rawToken: 'fox',
      );
      expect(onlineHits.single.name, 'online_fox');
      expect(apiClient.autocompleteCalls, 1);

      // Metatags resolve offline immediately without any online API call.
      final orderHits = await service.suggest(
        account: account,
        rawToken: 'order:favcount',
      );
      expect(orderHits, isNotEmpty);
      expect(orderHits.first.name, 'order:favcount');
      expect(orderHits.first, isA<CheatsheetTagSuggestion>());
      expect(
        await service.suggest(account: account, rawToken: 'artist:new_name'),
        isEmpty,
      );
      expect(apiClient.autocompleteCalls, 1);

      // After local sync: serves 2-char queries locally with zero API calls!
      await repo.syncNow();
      expect(service.isUsingLocalDatabase, isTrue);

      final localHits = await service.suggest(account: account, rawToken: '-fo');
      expect(localHits.single.name, 'fox');
      expect(apiClient.autocompleteCalls, 1);

      // Plain word matching both real tags and metatag prefixes merges cleanly
      // without crowding out or displacing real tags.
      final ratMerged = await service.suggest(account: account, rawToken: 'rat');
      expect(ratMerged.first.name, 'rat');
      expect(ratMerged.map((s) => s.name), contains('rating:'));
      expect(ratMerged.map((s) => s.name), containsAll(['rat_tail', 'rat_girl']));

      // Short 3-char common tag prefix (`sta`) does not pollute real tags with
      // long metatags (`status:` / `statuslocked:`), while 4-char `stat` keeps
      // real matching tags (`statue`) ahead of partial metatag `status:`.
      final staMerged = await service.suggest(account: account, rawToken: 'sta');
      expect(staMerged.map((s) => s.name), contains('standing'));
      expect(staMerged.map((s) => s.name), isNot(contains('status:')));

      final statMerged = await service.suggest(
        account: account,
        rawToken: 'stat',
      );
      expect(statMerged.first.name, 'statue');
      expect(statMerged.map((s) => s.name), contains('status:'));

      // Exact metatag key (`order` -> `order:`) stays prominent alongside real tags.
      final orderMerged = await service.suggest(
        account: account,
        rawToken: 'order',
      );
      expect(orderMerged.first.name, 'order:');
      expect(
        orderMerged.map((s) => s.name),
        containsAll(['order_of_the_stick', 'orderly']),
      );
      expect(apiClient.autocompleteCalls, 1);
    },
  );

  testWidgets(
    'TagSuggestionsPanel renders category colors, alias arrows, compact counts, and triggers onSelected',
    (tester) async {
      String? picked;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: TagSuggestionsPanel(
              suggestions: const [
                TagSuggestion(
                  id: 1,
                  name: 'fox',
                  postCount: 150000,
                  category: 5,
                  antecedentName: 'vulpine',
                ),
                TagSuggestion(
                  id: 2,
                  name: 'cool_artist',
                  postCount: 842,
                  category: 1,
                ),
              ],
              onSelected: (name) => picked = name,
            ),
          ),
        ),
      );

      final foxText = tester.widget<Text>(find.text('fox'));
      expect(
        foxText.style?.color,
        tagCategoryColor(PostTagCategory.species, Brightness.dark),
      );
      expect(find.textContaining('vulpine →'), findsOneWidget);
      expect(find.text('150.0K'), findsOneWidget);

      final artistText = tester.widget<Text>(find.text('cool_artist'));
      expect(
        artistText.style?.color,
        tagCategoryColor(PostTagCategory.artist, Brightness.dark),
      );
      expect(find.text('842'), findsOneWidget);

      await tester.tap(find.text('fox'));
      expect(picked, 'fox');
    },
  );

  testWidgets(
    'TagSuggestionsPanel enforces non-dense ListTile, 16dp radius, bodyLarge/bodySmall roles, >=44dp rows, and multi-condition rendering',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      for (final entry in [
        ('light', buildAppTheme(brightness: Brightness.light)),
        ('dark', buildAppTheme(brightness: Brightness.dark)),
        ('amoled', buildAppTheme(brightness: Brightness.dark, useAmoledDark: true)),
      ]) {
        final name = entry.$1;
        final theme = entry.$2;
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('tag_suggestions_$name'),
            theme: theme,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 568),
                textScaler: TextScaler.linear(2.0),
              ),
              child: Scaffold(
                body: TagSuggestionsPanel(
                  suggestions: const [
                    TagSuggestion(
                      id: 1,
                      name: 'very_long_species_tag_name_example',
                      postCount: 150000,
                      category: 5,
                      antecedentName: 'vulpine_alias',
                    ),
                    TagSuggestion(
                      id: 2,
                      name: 'cool_artist',
                      postCount: 842,
                      category: 1,
                    ),
                  ],
                  onSelected: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final panelMaterial = tester.widget<Material>(
          find.descendant(
            of: find.byType(TagSuggestionsPanel),
            matching: find.byType(Material),
          ).first,
        );
        final shape = panelMaterial.shape! as RoundedRectangleBorder;
        expect(shape.borderRadius, BorderRadius.circular(16));
        if (name == 'amoled') {
          expect(shape.side.width, greaterThan(0));
        }

        final tile = tester.widget<ListTile>(find.byType(ListTile).first);
        expect(tile.dense, isNot(isTrue));
        expect(tile.visualDensity, isNull);
        expect(
          tester.getSize(find.byType(ListTile).first).height,
          greaterThanOrEqualTo(44),
        );

        final contextTheme = Theme.of(
          tester.element(find.byType(TagSuggestionsPanel)),
        );
        final titleWidget = tester.widget<Text>(
          find.text('very_long_species_tag_name_example'),
        );
        expect(
          titleWidget.style?.fontSize,
          contextTheme.textTheme.bodyLarge?.fontSize,
        );

        final subtitleWidget = tester.widget<Text>(
          find.textContaining('vulpine_alias →'),
        );
        expect(
          subtitleWidget.style?.fontSize,
          contextTheme.textTheme.bodySmall?.fontSize,
        );
      }
    },
  );

  group('SearchCheatsheetSuggestions & TagAutocompleteService metatags', () {
    test(
      'completes exact metatag prefixes and namespaces offline with zero API calls',
      () async {
        final account = SiteAccount(id: 'a', host: 'e621.net');
        final apiClient = _CountingApiClient();
        final service = TagAutocompleteService(apiClient: apiClient);

        // Order completion
        final orderPrefix = await service.suggest(
          account: account,
          rawToken: 'order:fav',
        );
        expect(
          orderPrefix.map((s) => s.name),
          containsAllInOrder(['order:favcount', 'order:favcount_asc']),
        );
        expect(
          (orderPrefix.first as CheatsheetTagSuggestion).description,
          'Sort by favorites',
        );

        // Bare `order:` returns curated sort options (score, favcount, id, ...)
        final orderAll = await service.suggest(
          account: account,
          rawToken: 'order:',
        );
        expect(
          orderAll.map((s) => s.name),
          containsAll([
            'order:score',
            'order:favcount',
            'order:id',
            'order:id_desc',
            'order:hot',
            'order:random',
          ]),
        );

        // Rating, type, status, is, fav, score, locked, date, and boolean flags
        final ratingS = await service.suggest(
          account: account,
          rawToken: 'rating:s',
        );
        expect(ratingS.map((s) => s.name), ['rating:s', 'rating:safe']);

        final typeW = await service.suggest(
          account: account,
          rawToken: 'type:w',
        );
        expect(typeW.map((s) => s.name), ['type:webm', 'type:webp']);

        final statusP = await service.suggest(
          account: account,
          rawToken: 'status:p',
        );
        expect(statusP.map((s) => s.name), ['status:pending']);

        final isHits = await service.suggest(
          account: account,
          rawToken: 'is:',
        );
        expect(
          isHits.map((s) => s.name),
          ['is:parent', 'is:child', 'is:sfw', 'is:nsfw'],
        );

        final favHits = await service.suggest(
          account: account,
          rawToken: 'fav:',
        );
        expect(favHits.map((s) => s.name), contains('fav:me'));

        final scoreHits = await service.suggest(
          account: account,
          rawToken: 'score:',
        );
        expect(scoreHits.map((s) => s.name), contains('score:>=100'));

        final lockedHits = await service.suggest(
          account: account,
          rawToken: 'locked:',
        );
        expect(
          lockedHits.map((s) => s.name),
          containsAll(['locked:rating', 'locked:note', 'locked:status']),
        );

        final inpoolHits = await service.suggest(
          account: account,
          rawToken: 'inpool:',
        );
        expect(inpoolHits.map((s) => s.name), ['inpool:true', 'inpool:false']);

        final dateHits = await service.suggest(
          account: account,
          rawToken: 'date:y',
        );
        expect(
          dateHits.map((s) => s.name),
          containsAll(['date:yesterday', 'date:year']),
        );

        // Freeform metatags (pool:, set:, md5:, description:, delreason:, ...)
        for (final key in [
          'pool:',
          'set:',
          'md5:',
          'description:',
          'note:',
          'delreason:',
          'randseed:',
          'tagcount:',
          'gentags:',
          'arttags:',
          'chartags:',
          'copytags:',
          'spectags:',
          'metatags:',
        ]) {
          final hits = await service.suggest(account: account, rawToken: key);
          expect(hits, isNotEmpty, reason: 'Expected suggestion for $key');
          expect(hits.first.name, key);
        }

        // 2-char exact metatag keys work offline even when unsynced
        final isPlain = await service.suggest(account: account, rawToken: 'is');
        expect(isPlain.map((s) => s.name), ['is:']);
        final idPlain = await service.suggest(account: account, rawToken: 'id');
        expect(idPlain.map((s) => s.name), ['id:']);

        // ZERO network calls across every metatag query!
        expect(apiClient.autocompleteCalls, 0);
      },
    );

    test(
      'handles - and ~ prefixes and preserves them in replaceCursorToken',
      () async {
        final account = SiteAccount(id: 'a', host: 'e621.net');
        final apiClient = _CountingApiClient();
        final service = TagAutocompleteService(apiClient: apiClient);

        final negRating = await service.suggest(
          account: account,
          rawToken: '-rating:e',
        );
        expect(
          negRating.map((s) => s.name),
          ['rating:e', 'rating:explicit'],
        );

        final orType = await service.suggest(
          account: account,
          rawToken: '~type:w',
        );
        expect(orType.map((s) => s.name), ['type:webm', 'type:webp']);
        expect(apiClient.autocompleteCalls, 0);

        // Preserves `-` on completed metatag and appends trailing space.
        final replacedNeg = replaceCursorToken(
          const TextEditingValue(
            text: 'fox -rating:e',
            selection: TextSelection.collapsed(offset: 13),
          ),
          'rating:explicit',
        );
        expect(replacedNeg.text, 'fox -rating:explicit ');
        expect(replacedNeg.selection.baseOffset, 'fox -rating:explicit '.length);

        // Preserves `~` on completed metatag and appends trailing space.
        final replacedOr = replaceCursorToken(
          const TextEditingValue(
            text: '~type:w',
            selection: TextSelection.collapsed(offset: 7),
          ),
          'type:webm',
        );
        expect(replacedOr.text, '~type:webm ');
        expect(replacedOr.selection.baseOffset, '~type:webm '.length);

        // Preserves `-` on bare metatag key ending in `:` WITHOUT trailing space
        // so the user can immediately type the value.
        final replacedKey = replaceCursorToken(
          const TextEditingValue(
            text: 'fox -ord',
            selection: TextSelection.collapsed(offset: 8),
          ),
          'order:',
        );
        expect(replacedKey.text, 'fox -order:');
        expect(replacedKey.selection.baseOffset, 'fox -order:'.length);
      },
    );

    test(
      'autocorrects metatag key and value typos with Levenshtein distance <= 2',
      () async {
        final account = SiteAccount(id: 'a', host: 'e621.net');
        final apiClient = _CountingApiClient();
        final service = TagAutocompleteService(apiClient: apiClient);

        // Value typo: `order:favcout` -> `order:favcount`
        final favTypo = await service.suggest(
          account: account,
          rawToken: 'order:favcout',
        );
        expect(favTypo, isNotEmpty);
        expect(favTypo.first.name, 'order:favcount');
        expect(
          (favTypo.first as CheatsheetTagSuggestion).correctedFrom,
          'order:favcout',
        );

        // Transposition typo in value: `order:favocunt` -> `order:favcount`
        final favTranspose = await service.suggest(
          account: account,
          rawToken: 'order:favocunt',
        );
        expect(favTranspose.first.name, 'order:favcount');

        // Key typo: `oder:score` -> `order:score`
        final oderScore = await service.suggest(
          account: account,
          rawToken: 'oder:score',
        );
        expect(oderScore, isNotEmpty);
        expect(oderScore.first.name, 'order:score');
        expect(
          (oderScore.first as CheatsheetTagSuggestion).correctedFrom,
          'oder:score',
        );

        // Key typo: `ratng:s` -> `rating:s`, `ratng:e` -> `rating:e`
        final ratngS = await service.suggest(
          account: account,
          rawToken: 'ratng:s',
        );
        expect(ratngS.first.name, 'rating:s');

        final ratngE = await service.suggest(
          account: account,
          rawToken: '-ratng:e',
        );
        expect(ratngE.first.name, 'rating:e');
        expect(
          (ratngE.first as CheatsheetTagSuggestion).correctedFrom,
          'ratng:e',
        );

        // Key typo: `statu:pending` -> `status:pending`
        final statuPending = await service.suggest(
          account: account,
          rawToken: 'statu:pending',
        );
        expect(statuPending.first.name, 'status:pending');

        // Both key & value typo: `oder:favcout` -> `order:favcount`
        final doubleTypo = await service.suggest(
          account: account,
          rawToken: 'oder:favcout',
        );
        expect(doubleTypo.first.name, 'order:favcount');

        // Transposition in key & value: `tpye:wemb` -> `type:webm`
        final typeTranspose = await service.suggest(
          account: account,
          rawToken: 'tpye:wemb',
        );
        expect(typeTranspose.first.name, 'type:webm');

        // Key typo on freeform metatag preserves typed value: `scroe:>=100`
        final freeformTypo = await service.suggest(
          account: account,
          rawToken: 'scroe:>=100',
        );
        expect(freeformTypo.first.name, 'score:>=100');

        // Unknown non-metatag namespaces do not false-positive
        expect(
          await service.suggest(account: account, rawToken: 'artist:new_name'),
          isEmpty,
        );
        expect(
          await service.suggest(account: account, rawToken: 'wolf:123'),
          isEmpty,
        );
        expect(apiClient.autocompleteCalls, 0);
      },
    );

    test(
      'falls back to offline cheatsheet prefix when online autocomplete fails',
      () async {
        final account = SiteAccount(id: 'a', host: 'e621.net');
        final offlineApi = _OfflineFailingApiClient();
        final service = TagAutocompleteService(apiClient: offlineApi);

        final hits = await service.suggest(account: account, rawToken: 'ord');
        expect(hits.map((s) => s.name), ['order:']);
        expect(offlineApi.autocompleteCalls, 1);
      },
    );

    testWidgets(
      'TagSuggestionsPanel renders cheatsheet & autocorrect items across {Light, Dark, AMOLED} x 320x568 x 2.0x',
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
          final name = entry.$1;
          final theme = entry.$2;
          String? picked;

          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('cheatsheet_panel_$name'),
              theme: theme,
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(320, 568),
                  textScaler: TextScaler.linear(2.0),
                ),
                child: Scaffold(
                  body: TagSuggestionsPanel(
                    suggestions: const [
                      CheatsheetTagSuggestion(
                        name: 'order:favcount',
                        description: 'Sort by favorites',
                        correctedFrom: 'order:favcout',
                      ),
                      CheatsheetTagSuggestion(
                        name: 'rating:s',
                        description: 'Safe rating',
                      ),
                      TagSuggestion(
                        id: 5,
                        name: 'fox',
                        postCount: 150000,
                        category: 5,
                      ),
                    ],
                    onSelected: (selected) => picked = selected,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          final contextTheme = Theme.of(
            tester.element(find.byType(TagSuggestionsPanel)),
          );
          final titleWidget = tester.widget<Text>(find.text('order:favcount'));
          expect(
            titleWidget.style?.color,
            tagCategoryColor(PostTagCategory.meta, theme.brightness),
          );
          expect(
            titleWidget.style?.fontSize,
            contextTheme.textTheme.bodyLarge?.fontSize,
          );

          final correctedSubtitle = tester.widget<Text>(
            find.text('order:favcout → Sort by favorites'),
          );
          expect(
            correctedSubtitle.style?.fontSize,
            contextTheme.textTheme.bodySmall?.fontSize,
          );
          expect(find.text('Safe rating'), findsOneWidget);
          expect(find.text('Metatag'), findsNWidgets(2));
          expect(find.text('150.0K'), findsOneWidget);

          final firstTile = tester.widget<ListTile>(
            find.byType(ListTile).first,
          );
          expect(firstTile.dense, isNot(isTrue));
          expect(firstTile.visualDensity, isNull);
          expect(
            tester.getSize(find.byType(ListTile).first).height,
            greaterThanOrEqualTo(44),
          );

          await tester.tap(find.text('order:favcount'));
          expect(picked, 'order:favcount');
        }
      },
    );
  });
}
