import 'dart:convert';

import 'package:e305/data/accounts/site_account.dart';
import 'package:e305/data/backup/backup_service.dart';
import 'package:e305/data/posts/post_detail.dart';
import 'package:e305/data/posts/post_view_cache.dart';
import 'package:e305/data/social/post_comments_api.dart';
import 'package:e305/ui/search/search_screen.dart';
import 'package:flutter_test/flutter_test.dart';

import 'e2e/harness/e2e_app_harness.dart';

void main() {
  testWidgets(
    'E305App keeps non-staff members non-staff, passes blacklistRepository to BackupService, and clears caches on didHaveMemoryPressure',
    (tester) async {
      final account = SiteAccount(
        id: 'acct_member',
        host: 'https://e621.net',
        username: 'alice',
        apiKey: 'secret_key',
      );
      final harness = await E2EAppHarness.create(
        tester,
        initialPrefs: {
          'e305.accounts.v1': jsonEncode([account.toJson()]),
          'e305.active_account_id.v1': account.id,
        },
      );

      await harness.launchApp(tester);

      final searchScreen = tester.widget<SearchScreen>(
        find.byType(SearchScreen),
      );

      // 1. QA-05: Regular member is NOT Admin/Staff and cannot moderate queues.
      expect(searchScreen.permissionsController, isNotNull);
      expect(searchScreen.permissionsController!.permissions.isStaff, isFalse);
      expect(searchScreen.permissionsController!.permissions.isAdmin, isFalse);
      expect(
        searchScreen.permissionsController!.permissions.canModerateQueue,
        isFalse,
      );

      // 2. Diff-A: BackupService restores in-memory BlacklistRepository wired by E305App.
      final backupPayload = <String, dynamic>{
        'app': BackupService.appIdentifier,
        'version': BackupService.schemaVersion,
        'created_at': DateTime.now().toUtc().toIso8601String(),
        'include_api_keys': false,
        'settings': <String, dynamic>{},
        'active_account_id': account.id,
        'accounts': [
          {
            'id': account.id,
            'host': account.host,
            'username': account.username,
            'apiKey': null,
          },
        ],
        'history': const <Map<String, dynamic>>[],
        'followed_tags': const <String, dynamic>{},
        'blacklist': {
          'enabled': true,
          'display_mode': 'hide',
          'local_only': true,
          'rules_by_account': {account.id: 'gore\nsnuff'},
          'user_ids_by_account': {account.id: 42},
        },
      };
      await harness.storageService.writeTextFile(
        directory: await harness.storageService.resolveDefaultBackupDirectory(),
        fileName: BackupService.backupFileName,
        content: jsonEncode(backupPayload),
      );
      await tester.runAsync(() => searchScreen.backupService!.restoreBackup());
      await tester.pumpAndSettle();
      expect(searchScreen.blacklistRepository!.rawRules, 'gore\nsnuff');

      // 3. R4: didHaveMemoryPressure() clears PostViewCache & PostCommentsCache.
      PostViewCache.instance.clear();
      PostCommentsCache.instance.clear();
      PostViewCache.instance.putDetail(
        account,
        PostDetail(
          id: 999,
          createdAt: DateTime.utc(2026, 1, 1),
          updatedAt: DateTime.utc(2026, 1, 1),
          rating: 's',
          fileExt: 'png',
          width: 100,
          height: 100,
          fileSize: 1024,
          md5: 'abc',
          duration: null,
          previewUrl: 'https://example.com/p.jpg',
          previewWebp: null,
          sampleUrl: 'https://example.com/s.jpg',
          fileUrl: 'https://example.com/f.png',
          videoAlternates: const [],
          scoreUp: 1,
          scoreDown: 0,
          scoreTotal: 1,
          favCount: 0,
          isFavorited: false,
          ourScore: 0,
          uploaderId: 1,
          uploaderName: 'u',
          parentId: null,
          childIds: const [],
          hasActiveChildren: false,
          poolIds: const [],
          tagsByCategory: const {},
          description: '',
          sources: const [],
          isPending: false,
          isFlagged: false,
          isDeleted: false,
          isRatingLocked: false,
          isNoteLocked: false,
          hasActiveNotes: false,
          isStatusLocked: false,
          lockedTags: const [],
          bgColor: null,
          isCommentLocked: false,
          isCommentDisabled: false,
          hideFromAnonymous: false,
          hideFromSearchEngines: false,
          hideFavoritesList: false,
        ),
      );
      PostCommentsCache.instance.put(account, 999, const []);
      expect(PostViewCache.instance.getDetail(account, 999), isNotNull);
      expect(PostCommentsCache.instance.contains(account, 999), isTrue);

      tester.binding.handleMemoryPressure();
      await tester.pump();

      expect(PostViewCache.instance.getDetail(account, 999), isNull);
      expect(PostCommentsCache.instance.contains(account, 999), isFalse);
    },
  );
}
