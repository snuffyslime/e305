import 'package:e305/data/accounts/account_repository.dart';
import 'package:e305/data/accounts/user_permissions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('UserPermissions.anonymous has level 0 and no staff privileges', () {
    const perms = UserPermissions.anonymous();
    expect(perms.level, 0);
    expect(perms.isMember, isFalse);
    expect(perms.isStaff, isFalse);
    expect(perms.isJanitorPlus, isFalse);
    expect(perms.isModeratorPlus, isFalse);
    expect(perms.isAdmin, isFalse);
    expect(perms.canApprovePosts, isFalse);
    expect(perms.canModerateQueue, isFalse);
  });

  test(
    'UserPermissions.fromJson enforces exact e621 level thresholds (Former Staff 40 is NOT Staff)',
    () {
      final member = UserPermissions.fromJson({
        'id': 1,
        'name': 'reg_user',
        'level': 20,
        'level_string': 'Member',
        'can_approve_posts': false,
      });
      expect(member.isMember, isTrue);
      expect(member.isStaff, isFalse);
      expect(member.canModerateQueue, isFalse);

      final formerStaff = UserPermissions.fromJson({
        'id': 2,
        'name': 'ex_mod',
        'level': 40,
        'level_string': 'Former Staff',
        'can_approve_posts': false,
      });
      expect(formerStaff.isMember, isTrue);
      expect(formerStaff.isStaff, isFalse);
      expect(formerStaff.isJanitorPlus, isFalse);
      expect(formerStaff.canModerateQueue, isFalse);

      final formerStaffApprover = UserPermissions.fromJson({
        'id': 3,
        'name': 'ex_mod_approver',
        'level': 40,
        'level_string': 'Former Staff',
        'can_approve_posts': true,
      });
      expect(formerStaffApprover.isStaff, isFalse);
      expect(formerStaffApprover.canApprovePosts, isTrue);
      expect(formerStaffApprover.canModerateQueue, isTrue);

      final staff = UserPermissions.fromJson({
        'id': 4,
        'name': 'staff_user',
        'level': 50,
        'level_string': 'Staff',
        'can_approve_posts': false,
        'is_bd_staff': true,
      });
      expect(staff.isStaff, isTrue);
      expect(staff.isJanitorPlus, isFalse);
      expect(staff.isModeratorPlus, isFalse);
      expect(staff.isAdmin, isFalse);
      expect(staff.canModerateQueue, isTrue);
      expect(staff.isBdStaff, isTrue);

      final janitor = UserPermissions.fromJson({
        'id': 5,
        'name': 'janitor_user',
        'level': 60,
        'level_string': 'Janitor',
        'can_approve_posts': true,
      });
      expect(janitor.isStaff, isTrue);
      expect(janitor.isJanitorPlus, isTrue);
      expect(janitor.isModeratorPlus, isFalse);
      expect(janitor.isAdmin, isFalse);

      final moderator = UserPermissions.fromJson({
        'id': 6,
        'name': 'mod_user',
        'level': 70,
        'level_string': 'Moderator',
        'can_approve_posts': true,
      });
      expect(moderator.isModeratorPlus, isTrue);
      expect(moderator.isAdmin, isFalse);

      final admin = UserPermissions.fromJson({
        'id': 7,
        'name': 'admin_user',
        'level': 80,
        'level_string': 'Admin',
        'can_approve_posts': true,
      });
      expect(admin.isStaff, isTrue);
      expect(admin.isJanitorPlus, isTrue);
      expect(admin.isModeratorPlus, isTrue);
      expect(admin.isAdmin, isTrue);
      expect(admin.canModerateQueue, isTrue);
    },
  );

  test(
    'UserPermissionsController loads signed-in permissions and resets to anonymous on account switch',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accountRepo = AccountRepository(prefs);
      await accountRepo.load();

      var fetchCount = 0;
      final controller = UserPermissionsController(
        accountRepository: accountRepo,
        fetchPermissions: (account) async {
          fetchCount++;
          return UserPermissions(
            userId: 42,
            username: account.username,
            level: 70,
            levelString: 'Moderator',
            canApprovePosts: true,
          );
        },
      );
      addTearDown(controller.dispose);

      // Anonymous account skips network fetch and remains anonymous.
      final anon = await accountRepo.saveAndActivate(host: 'https://e926.net');
      await controller.refresh();
      expect(fetchCount, 0);
      expect(controller.permissions.level, 0);
      expect(controller.permissions.isStaff, isFalse);

      // Signing in triggers permissions load automatically.
      await accountRepo.saveAndActivate(
        host: 'https://e621.net',
        username: 'mod_fox',
        apiKey: 'secret123',
      );
      await Future<void>.delayed(Duration.zero);
      expect(fetchCount, 1);
      expect(controller.permissions.username, 'mod_fox');
      expect(controller.permissions.isModeratorPlus, isTrue);
      expect(controller.permissions.canApprovePosts, isTrue);

      // Switching back to anonymous resets permissions immediately.
      await accountRepo.activate(anon.id);
      await Future<void>.delayed(Duration.zero);
      expect(controller.permissions.level, 0);
      expect(controller.permissions.isStaff, isFalse);
    },
  );

  // TODO(pre-release): Remove temporary staff UI preview test before publishing.
  test(
    'UserPermissionsController staffPreviewOverride grants full preview permissions and toggles cleanly',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accountRepo = AccountRepository(prefs);
      await accountRepo.load();

      final controller = UserPermissionsController(
        accountRepository: accountRepo,
        fetchPermissions: (_) async => const UserPermissions.anonymous(),
        staffPreviewOverride: true,
      );
      addTearDown(controller.dispose);

      expect(controller.staffPreviewOverride, isTrue);
      expect(controller.permissions.isStaff, isTrue);
      expect(controller.permissions.isAdmin, isTrue);
      expect(controller.permissions.canApprovePosts, isTrue);
      expect(controller.permissions.canModerateQueue, isTrue);

      controller.setStaffPreviewOverride(false);
      expect(controller.staffPreviewOverride, isFalse);
      expect(controller.permissions.isStaff, isFalse);
      expect(controller.permissions.canModerateQueue, isFalse);
    },
  );

  // TODO(pre-release): Remove temporary staff UI preview identity test before publishing.
  test(
    'UserPermissionsController staffPreviewOverride preserves signed-in userId, username, hasMail, and avatarId',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accountRepo = AccountRepository(prefs);
      await accountRepo.load();

      final controller = UserPermissionsController(
        accountRepository: accountRepo,
        fetchPermissions: (account) async => const UserPermissions(
          userId: 42,
          username: 'fox_user',
          level: 20,
          levelString: 'Member',
          hasMail: true,
          avatarId: 999,
        ),
        staffPreviewOverride: true,
      );

      final anon = await accountRepo.saveAndActivate(host: 'https://e926.net');
      expect(controller.permissions.isAdmin, isTrue);
      expect(controller.permissions.userId, isNull);
      expect(controller.permissions.username, isNull);
      expect(controller.permissions.hasMail, isFalse);
      expect(controller.permissions.avatarId, isNull);

      await accountRepo.saveAndActivate(
        host: 'https://e621.net',
        username: 'fox_user',
        apiKey: 'secret',
      );
      await Future<void>.delayed(Duration.zero);

      expect(controller.permissions.isAdmin, isTrue);
      expect(controller.permissions.isStaff, isTrue);
      expect(controller.permissions.canModerateQueue, isTrue);
      expect(controller.permissions.level, 80);
      expect(controller.permissions.userId, 42);
      expect(controller.permissions.username, 'fox_user');
      expect(controller.permissions.hasMail, isTrue);
      expect(controller.permissions.avatarId, 999);

      // Toggling preview off restores original level with identical identity.
      controller.setStaffPreviewOverride(false);
      expect(controller.permissions.level, 20);
      expect(controller.permissions.isStaff, isFalse);
      expect(controller.permissions.userId, 42);
      expect(controller.permissions.username, 'fox_user');
      expect(controller.permissions.hasMail, isTrue);
      expect(controller.permissions.avatarId, 999);

      // Switching back to anonymous clears identity fields even with preview on.
      controller.setStaffPreviewOverride(true);
      await accountRepo.activate(anon.id);
      await Future<void>.delayed(Duration.zero);
      expect(controller.permissions.isAdmin, isTrue);
      expect(controller.permissions.userId, isNull);
      expect(controller.permissions.username, isNull);
      expect(controller.permissions.hasMail, isFalse);
      expect(controller.permissions.avatarId, isNull);

      // Calling mutators after dispose must not throw.
      controller.dispose();
      controller.setStaffPreviewOverride(false);
      await controller.refresh();
    },
  );

  test(
    'UserPermissionsController resolves avatarId via fetchAvatarUrl and caches avatarUrl on SiteAccount',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final accountRepo = AccountRepository(prefs);
      await accountRepo.load();

      int? returnedAvatarId = 777;
      final controller = UserPermissionsController(
        accountRepository: accountRepo,
        fetchPermissions: (_) async => UserPermissions(
          userId: 9,
          username: 'slime_user',
          level: 20,
          levelString: 'Member',
          avatarId: returnedAvatarId,
        ),
        fetchAvatarUrl: (_, avatarId) async =>
            'https://static1.e621.net/data/preview/$avatarId.jpg',
      );
      addTearDown(controller.dispose);

      await accountRepo.saveAndActivate(
        host: 'https://e621.net',
        username: 'slime_user',
        apiKey: 'secret-key',
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(
        accountRepo.activeAccount?.avatarUrl,
        'https://static1.e621.net/data/preview/777.jpg',
      );

      // Persists across reload.
      final reloaded = AccountRepository(prefs);
      await reloaded.load();
      expect(
        reloaded.activeAccount?.avatarUrl,
        'https://static1.e621.net/data/preview/777.jpg',
      );

      // Clearing avatar_id on e621 clears cached avatarUrl.
      returnedAvatarId = null;
      await controller.refresh();
      expect(accountRepo.activeAccount?.avatarUrl, isNull);
    },
  );
}
