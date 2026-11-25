import 'package:flutter/foundation.dart';

import 'account_repository.dart';
import 'site_account.dart';

/// e621/e926 user permission levels and capability flags fetched from
/// `GET /users/me.json`.
///
/// Per e621 documentation:
/// - `0`: Anonymous
/// - `10`: Blocked
/// - `20`: Member
/// - `30`: Privileged
/// - `40`: Former Staff (NOT active Staff)
/// - `50`: Staff
/// - `60`: Janitor
/// - `70`: Moderator
/// - `80`: Admin
class UserPermissions {
  const UserPermissions({
    this.userId,
    this.username,
    required this.level,
    required this.levelString,
    this.canApprovePosts = false,
    this.isBdStaff = false,
    this.isBdAuditor = false,
    this.canUploadFree = false,
    this.noUploading = false,
    this.noFlagging = false,
    this.replacementsBeta = false,
    this.hasMail = false,
    this.avatarId,
  });

  const UserPermissions.anonymous()
    : userId = null,
      username = null,
      level = 0,
      levelString = 'Anonymous',
      canApprovePosts = false,
      isBdStaff = false,
      isBdAuditor = false,
      canUploadFree = false,
      noUploading = false,
      noFlagging = false,
      replacementsBeta = false,
      hasMail = false,
      avatarId = null;

  // TODO(pre-release): Remove temporary staff UI preview before publishing.
  const UserPermissions.staffPreview({
    this.userId,
    this.username,
    this.hasMail = false,
    this.avatarId,
  }) : level = 80,
       levelString = 'Admin (Preview)',
       canApprovePosts = true,
       isBdStaff = true,
       isBdAuditor = true,
       canUploadFree = true,
       noUploading = false,
       noFlagging = false,
       replacementsBeta = true;

  final int? userId;
  final String? username;
  final int level;
  final String levelString;
  final bool canApprovePosts;
  final bool isBdStaff;
  final bool isBdAuditor;
  final bool canUploadFree;
  final bool noUploading;
  final bool noFlagging;
  final bool replacementsBeta;
  final bool hasMail;
  final int? avatarId;

  /// Regular signed-in member (`level >= 20`).
  bool get isMember => level >= 20;

  /// Active Staff or higher (`level >= 50`; excludes Former Staff at `40`).
  bool get isStaff => level >= 50;

  /// Janitor or higher (`level >= 60`).
  bool get isJanitorPlus => level >= 60;

  /// Moderator or higher (`level >= 70`).
  bool get isModeratorPlus => level >= 70;

  /// Administrator (`level >= 80`).
  bool get isAdmin => level >= 80;

  /// Eligible to see Staff moderation queues (`Pending Posts` / `Modqueue`).
  bool get canModerateQueue => canApprovePosts || isStaff;

  /// Returns an Admin preview copy of these permissions while preserving the
  /// signed-in account's identity fields (`userId`, `username`, `hasMail`,
  /// `avatarId`).
  // TODO(pre-release): Remove temporary staff UI preview before publishing.
  UserPermissions withStaffPreview() => UserPermissions.staffPreview(
    userId: userId,
    username: username,
    hasMail: hasMail,
    avatarId: avatarId,
  );

  factory UserPermissions.fromJson(Map<String, dynamic> json) {
    final level = _asInt(json['level']) ?? 0;
    return UserPermissions(
      userId: _asInt(json['id']),
      username: _asString(json['name']),
      level: level,
      levelString: _asString(json['level_string']) ?? _defaultLevelString(level),
      canApprovePosts: json['can_approve_posts'] == true,
      isBdStaff: json['is_bd_staff'] == true,
      isBdAuditor: json['is_bd_auditor'] == true,
      canUploadFree: json['can_upload_free'] == true,
      noUploading: json['no_uploading'] == true,
      noFlagging: json['no_flagging'] == true,
      replacementsBeta: json['replacements_beta'] == true,
      hasMail: json['has_mail'] == true,
      avatarId: _asInt(json['avatar_id']),
    );
  }

  static String _defaultLevelString(int level) => switch (level) {
    <= 0 => 'Anonymous',
    10 => 'Blocked',
    20 => 'Member',
    30 => 'Privileged',
    40 => 'Former Staff',
    50 => 'Staff',
    60 => 'Janitor',
    70 => 'Moderator',
    >= 80 => 'Admin',
    _ => 'Level $level',
  };

  static int? _asInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return null;
  }

  static String? _asString(dynamic value) => value is String ? value : null;
}

typedef PermissionsFetcher =
    Future<UserPermissions> Function(SiteAccount account);

typedef AvatarUrlFetcher =
    Future<String?> Function(SiteAccount account, int avatarId);

/// Tracks the active account's [UserPermissions] and refreshes automatically
/// whenever [AccountRepository.activeAccount] changes.
class UserPermissionsController extends ChangeNotifier {
  UserPermissionsController({
    required this.accountRepository,
    required this.fetchPermissions,
    this.fetchAvatarUrl,
    // TODO(pre-release): Remove temporary staff UI preview before publishing.
    bool staffPreviewOverride = false,
  }) : _previewStaffTools = staffPreviewOverride {
    accountRepository.addListener(_onAccountChanged);
    _lastAccountKey = _accountKey(accountRepository.activeAccount);
    if (accountRepository.activeAccount != null &&
        !accountRepository.activeAccount!.isAnonymous) {
      refresh();
    }
  }

  final AccountRepository accountRepository;
  final PermissionsFetcher fetchPermissions;
  final AvatarUrlFetcher? fetchAvatarUrl;

  UserPermissions _permissions = const UserPermissions.anonymous();
  bool _previewStaffTools;
  bool _isLoading = false;
  String? _lastAccountKey;
  int _generation = 0;
  bool _disposed = false;

  // TODO(pre-release): Remove temporary staff UI preview before publishing.
  bool get staffPreviewOverride => _previewStaffTools;

  void setStaffPreviewOverride(bool enabled) {
    if (_disposed || _previewStaffTools == enabled) return;
    _previewStaffTools = enabled;
    notifyListeners();
  }

  UserPermissions get permissions =>
      _previewStaffTools ? _permissions.withStaffPreview() : _permissions;
  bool get isLoading => _isLoading;

  static String? _accountKey(SiteAccount? account) {
    if (account == null) return null;
    return '${account.id}|${account.host}|${account.username ?? ''}';
  }

  void _onAccountChanged() {
    if (_disposed) return;
    final nextKey = _accountKey(accountRepository.activeAccount);
    if (nextKey == _lastAccountKey) return;
    _lastAccountKey = nextKey;
    refresh();
  }

  /// Fetches fresh permissions for the currently active account.
  Future<void> refresh() async {
    if (_disposed) return;
    final account = accountRepository.activeAccount;
    final requestGen = ++_generation;

    if (account == null || account.isAnonymous) {
      _permissions = const UserPermissions.anonymous();
      _isLoading = false;
      if (!_disposed) notifyListeners();
      return;
    }

    _isLoading = true;
    if (!_disposed) notifyListeners();

    try {
      final fetched = await fetchPermissions(account);
      if (_disposed || requestGen != _generation) return;
      _permissions = fetched;
      if (fetchAvatarUrl != null) {
        final avatarId = fetched.avatarId;
        if (avatarId != null && avatarId > 0) {
          try {
            final avatarUrl = await fetchAvatarUrl!(account, avatarId);
            if (!_disposed && requestGen == _generation && avatarUrl != null) {
              await accountRepository.updateAvatarUrl(account.id, avatarUrl);
            }
          } catch (_) {
            // Keep any previously cached avatar URL on transient lookup error.
          }
        } else {
          await accountRepository.updateAvatarUrl(account.id, null);
        }
      }
    } catch (_) {
      if (_disposed || requestGen != _generation) return;
      // Gracefully keep anonymous permissions on transient network error so
      // browsing never breaks and staff controls stay safely hidden.
      _permissions = const UserPermissions.anonymous();
    } finally {
      if (!_disposed && requestGen == _generation) {
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    accountRepository.removeListener(_onAccountChanged);
    super.dispose();
  }
}
