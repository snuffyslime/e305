import 'dart:async';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/accounts/site_account.dart';
import '../../data/accounts/site_user_settings.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/blacklist/blacklist_repository.dart';
import '../../data/security/network_security.dart';
import '../../data/tags/tag_database_repository.dart';
import '../tags/tag_colored_text_controller.dart';
import '../widgets/dtext_composer_field.dart';
import '../widgets/expressive_ui.dart';
import '../widgets/scroll_to_top_scope.dart';
import 'account_switcher_sheet.dart';

/// Native Material 3 Expressive screen for viewing and updating the active
/// account's e926 / e621 site settings (`GET /users/me.json` and
/// `PATCH /users/{id}.json`).
class SiteSettingsScreen extends StatefulWidget {
  const SiteSettingsScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.tagDatabaseRepository,
    this.blacklistRepository,
    this.onBlacklistedTagsSaved,
    this.onOpenUrl,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final TagDatabaseRepository? tagDatabaseRepository;
  final BlacklistRepository? blacklistRepository;
  final FutureOr<void> Function(SiteAccount account, String blacklistedTags)?
  onBlacklistedTagsSaved;
  final Future<bool> Function(Uri url)? onOpenUrl;

  @override
  State<SiteSettingsScreen> createState() => _SiteSettingsScreenState();
}

class _SiteSettingsScreenState extends State<SiteSettingsScreen>
    with AppScrollToTopStateMixin {
  late final TagColoredTextController _blacklistedTagsController;
  late final TagColoredTextController _favoriteTagsController;
  final _dmailFilterWordsController = TextEditingController();
  final _profileAboutController = TextEditingController();
  final _profileArtinfoController = TextEditingController();
  final _avatarIdController = TextEditingController();
  final _commentThresholdController = TextEditingController();
  final _perPageController = TextEditingController();
  final _timeZoneController = TextEditingController();
  final _customStyleController = TextEditingController();

  final ValueNotifier<int> _pendingDiffCountNotifier = ValueNotifier<int>(0);
  final ValueNotifier<bool> _hasUnsavedChangesNotifier = ValueNotifier<bool>(
    false,
  );
  final ValueNotifier<String?> _saveErrorNotifier = ValueNotifier<String?>(
    null,
  );
  final Map<TextEditingController, String> _lastControllerTexts = {};
  bool _isApplyingLoaded = false;

  String? _memoAboutRaw;
  String? _memoAboutDText;
  bool? _memoAboutPreferMarkdown;
  String? _memoArtinfoRaw;
  String? _memoArtinfoDText;
  bool? _memoArtinfoPreferMarkdown;

  SiteUserSettings? _loaded;
  SiteUserSettings? _draft;
  bool _isLoading = false;
  bool _isSaving = false;
  String? _loadError;
  String? _lastAccountKey;
  CancelToken? _loadCancelToken;

  SiteAccount? get _activeAccount => widget.accountRepository.activeAccount;
  bool get _isSignedIn =>
      _activeAccount != null && !_activeAccount!.isAnonymous;

  Map<String, String> get _pendingDiff {
    final base = _loaded;
    final current = _buildCurrentDraft();
    if (base == null || current == null) return const {};
    return base.diffFormFields(current);
  }

  bool get _hasUnsavedChanges => _hasUnsavedChangesNotifier.value;

  @override
  void initState() {
    super.initState();
    _blacklistedTagsController = TagColoredTextController(
      tagDatabaseRepository: widget.tagDatabaseRepository,
      apiClient: widget.apiClient,
      accountProvider: () => _activeAccount,
      supportBlacklistSyntax: true,
    );
    _favoriteTagsController = TagColoredTextController(
      tagDatabaseRepository: widget.tagDatabaseRepository,
      apiClient: widget.apiClient,
      accountProvider: () => _activeAccount,
    );
    widget.accountRepository.addListener(_onAccountChanged);
    for (final c in _allControllers) {
      _lastControllerTexts[c] = c.text;
      c.addListener(_onTextEdited);
    }
    _syncForActiveAccount();
  }

  List<TextEditingController> get _allControllers => [
    _blacklistedTagsController,
    _favoriteTagsController,
    _dmailFilterWordsController,
    _profileAboutController,
    _profileArtinfoController,
    _avatarIdController,
    _commentThresholdController,
    _perPageController,
    _timeZoneController,
    _customStyleController,
  ];

  @override
  void dispose() {
    widget.accountRepository.removeListener(_onAccountChanged);
    _loadCancelToken?.cancel('Disposed');
    for (final c in _allControllers) {
      c
        ..removeListener(_onTextEdited)
        ..dispose();
    }
    _pendingDiffCountNotifier.dispose();
    _hasUnsavedChangesNotifier.dispose();
    _saveErrorNotifier.dispose();
    super.dispose();
  }

  void _onAccountChanged() {
    _syncForActiveAccount();
  }

  void _onTextEdited() {
    if (_isApplyingLoaded) return;
    var textChanged = false;
    for (final c in _allControllers) {
      final currentText = c.text;
      if (_lastControllerTexts[c] != currentText) {
        _lastControllerTexts[c] = currentText;
        textChanged = true;
      }
    }
    if (!textChanged) return;
    if (_saveErrorNotifier.value != null) {
      _saveErrorNotifier.value = null;
    }
    _syncDiffNotifiers();
  }

  void _syncDiffNotifiers() {
    final count = _pendingDiff.length;
    _pendingDiffCountNotifier.value = count;
    _hasUnsavedChangesNotifier.value = count > 0;
  }

  String _resolveAboutDText(String raw) {
    final preferMarkdown = DTextInputPreferences.preferMarkdown;
    if (_memoAboutPreferMarkdown == preferMarkdown &&
        _memoAboutRaw == raw &&
        _memoAboutDText != null) {
      return _memoAboutDText!;
    }
    _memoAboutPreferMarkdown = preferMarkdown;
    _memoAboutRaw = raw;
    _memoAboutDText = resolveDTextForSubmit(raw).dtext;
    return _memoAboutDText!;
  }

  String _resolveArtinfoDText(String raw) {
    final preferMarkdown = DTextInputPreferences.preferMarkdown;
    if (_memoArtinfoPreferMarkdown == preferMarkdown &&
        _memoArtinfoRaw == raw &&
        _memoArtinfoDText != null) {
      return _memoArtinfoDText!;
    }
    _memoArtinfoPreferMarkdown = preferMarkdown;
    _memoArtinfoRaw = raw;
    _memoArtinfoDText = resolveDTextForSubmit(raw).dtext;
    return _memoArtinfoDText!;
  }

  void _syncForActiveAccount() {
    final account = _activeAccount;
    final key = account == null
        ? null
        : '${account.id}|${account.host}|${account.username ?? ''}';
    if (key == _lastAccountKey) return;
    _lastAccountKey = key;

    _loadCancelToken?.cancel('Account changed');
    if (account == null || account.isAnonymous) {
      _saveErrorNotifier.value = null;
      setState(() {
        _loaded = null;
        _draft = null;
        _isLoading = false;
        _loadError = null;
      });
      _syncDiffNotifiers();
      return;
    }
    _loadSettings(account);
  }

  Future<void> _loadSettings(SiteAccount account) async {
    _loadCancelToken?.cancel('Superseded');
    final token = CancelToken();
    _loadCancelToken = token;

    _saveErrorNotifier.value = null;
    setState(() {
      _isLoading = true;
      _loadError = null;
    });

    try {
      final fetched = await widget.apiClient.fetchSiteUserSettings(
        account: account,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      _applyLoaded(fetched);
      await widget.blacklistRepository?.applyServerSettings(
        account,
        blacklistedTags: fetched.blacklistedTags,
        userId: fetched.id,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _isLoading = false;
      });
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel || !mounted) return;
      setState(() {
        _isLoading = false;
        _loadError =
            'Could not load site settings: ${NetworkSecurity.sanitizeErrorMessage(e)}';
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _loadError = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _loadError =
            'Could not load site settings: ${NetworkSecurity.sanitizeErrorMessage(e)}';
      });
    }
  }

  void _applyLoaded(SiteUserSettings settings) {
    _loaded = settings;
    _draft = settings;
    _isApplyingLoaded = true;
    try {
      _blacklistedTagsController.text = settings.blacklistedTags;
      _favoriteTagsController.text = settings.favoriteTags;
      _dmailFilterWordsController.text = settings.dmailFilterWords;
      _profileAboutController.text = settings.profileAbout;
      _profileArtinfoController.text = settings.profileArtinfo;
      _avatarIdController.text = settings.avatarId?.toString() ?? '';
      _commentThresholdController.text = settings.commentThreshold.toString();
      _perPageController.text = settings.perPage.toString();
      _timeZoneController.text = settings.timeZone;
      _customStyleController.text = settings.customStyle;
      for (final c in _allControllers) {
        _lastControllerTexts[c] = c.text;
      }
    } finally {
      _isApplyingLoaded = false;
    }
    _syncDiffNotifiers();
  }

  SiteUserSettings? _buildCurrentDraft() {
    final base = _draft;
    if (base == null) return null;

    final rawAvatar = _avatarIdController.text.trim();
    final parsedAvatar = rawAvatar.isEmpty ? null : int.tryParse(rawAvatar);
    final parsedThreshold =
        int.tryParse(_commentThresholdController.text.trim()) ??
        base.commentThreshold;
    final parsedPerPage =
        (int.tryParse(_perPageController.text.trim()) ?? base.perPage).clamp(
          1,
          320,
        );

    return base.copyWith(
      blacklistedTags: _blacklistedTagsController.text,
      favoriteTags: _favoriteTagsController.text,
      dmailFilterWords: _dmailFilterWordsController.text.trim(),
      profileAbout: _resolveAboutDText(_profileAboutController.text),
      profileArtinfo: _resolveArtinfoDText(_profileArtinfoController.text),
      avatarId: parsedAvatar,
      clearAvatarId: rawAvatar.isEmpty,
      commentThreshold: parsedThreshold,
      perPage: parsedPerPage,
      timeZone: _timeZoneController.text.trim().isEmpty
          ? base.timeZone
          : _timeZoneController.text.trim(),
      customStyle: _customStyleController.text,
    );
  }

  String? _validateNumericInputs() {
    final rawAvatar = _avatarIdController.text.trim();
    if (rawAvatar.isNotEmpty) {
      final parsed = int.tryParse(rawAvatar);
      if (parsed == null || parsed <= 0) {
        return 'Avatar post ID must be a positive number (or blank).';
      }
    }
    if (int.tryParse(_commentThresholdController.text.trim()) == null) {
      return 'Comment threshold must be a whole number (e.g. -10).';
    }
    final perPage = int.tryParse(_perPageController.text.trim());
    if (perPage == null || perPage < 1 || perPage > 320) {
      return 'Posts per page must be between 1 and 320.';
    }
    return null;
  }

  Future<void> _saveChanges() async {
    final account = _activeAccount;
    final base = _loaded;
    final next = _buildCurrentDraft();
    if (account == null ||
        account.isAnonymous ||
        base == null ||
        next == null) {
      return;
    }

    final validationError = _validateNumericInputs();
    if (validationError != null) {
      _saveErrorNotifier.value = validationError;
      return;
    }

    final diff = base.diffFormFields(next);
    if (diff.isEmpty) return;

    _saveErrorNotifier.value = null;
    setState(() {
      _isSaving = true;
    });

    try {
      await widget.apiClient.updateSiteUserSettings(
        account: account,
        userId: base.id,
        fields: diff,
      );
      if (!mounted) return;
      if (diff.containsKey('user[blacklisted_tags]')) {
        await widget.blacklistRepository?.applyServerSettings(
          account,
          blacklistedTags: next.blacklistedTags,
          userId: base.id,
        );
        if (!mounted) return;
        await widget.onBlacklistedTagsSaved?.call(
          account,
          next.blacklistedTags,
        );
        if (!mounted) return;
      }
      _applyLoaded(next);
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Saved ${diff.length} site setting${diff.length == 1 ? '' : 's'} to ${account.displayHost}.',
          ),
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      _saveErrorNotifier.value = e.message;
      setState(() {
        _isSaving = false;
      });
    } catch (e) {
      if (!mounted) return;
      _saveErrorNotifier.value = 'Could not save site settings: $e';
      setState(() {
        _isSaving = false;
      });
    }
  }

  Future<void> _openBrowserSettings() async {
    final host = _activeAccount?.host ?? 'https://e926.net';
    final uri = Uri.parse('$host/users/settings');
    final launcher =
        widget.onOpenUrl ??
        (target) => launchUrl(target, mode: LaunchMode.externalApplication);
    final ok = await launcher(uri);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open $uri in browser.')),
      );
    }
  }

  Future<void> _confirmDiscardAndPop() async {
    if (!_hasUnsavedChanges) {
      Navigator.of(context).pop();
      return;
    }
    final discard = await confirmExpressiveActionDialog(
      context: context,
      title: 'Discard unsaved changes?',
      message: 'You have unsaved changes to your site settings. Leave without saving?',
      confirmLabel: 'Discard',
      cancelLabel: 'Keep editing',
      icon: Icons.warning_amber_rounded,
    );
    if (discard && mounted) {
      Navigator.of(context).pop();
    }
  }

  void _updateDraft(SiteUserSettings Function(SiteUserSettings current) fn) {
    final current = _buildCurrentDraft();
    if (current == null) return;
    _saveErrorNotifier.value = null;
    setState(() {
      _draft = fn(current);
    });
    _syncDiffNotifiers();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final account = _activeAccount;

    return ValueListenableBuilder<bool>(
      valueListenable: _hasUnsavedChangesNotifier,
      builder: (context, hasUnsavedChanges, child) {
        return PopScope(
          canPop: !hasUnsavedChanges && !_isSaving,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && !_isSaving) {
              _confirmDiscardAndPop();
            }
          },
          child: child!,
        );
      },
      child: Scaffold(
        appBar: AppBar(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Site Settings',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (account != null)
                Text(
                  account.displayLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
            ],
          ),
          actions: [
            if (_isSignedIn && !_isLoading)
              IconButton(
                key: const ValueKey('site_settings_refresh_button'),
                tooltip: 'Reload from server',
                onPressed: _isSaving
                    ? null
                    : () => _loadSettings(_activeAccount!),
                icon: const Icon(Icons.refresh_rounded),
              ),
            IconButton(
              tooltip: 'Switch account',
              onPressed: _isSaving
                  ? null
                  : () {
                      showAccountSwitcherSheet(
                        context: context,
                        accountRepository: widget.accountRepository,
                        apiClient: widget.apiClient,
                      );
                    },
              icon: const Icon(Icons.switch_account_outlined),
            ),
          ],
        ),
        bottomNavigationBar: _isSignedIn && _draft != null
            ? _buildBottomSaveBar(theme, colors)
            : null,
        body: SafeArea(
          bottom: !(_isSignedIn && _draft != null),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: _buildBody(theme, colors),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody(ThemeData theme, ColorScheme colors) {
    if (!_isSignedIn) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Card(
            key: const ValueKey('site_settings_sign_in_card'),
            elevation: 0,
            color: colors.surfaceContainerLow,
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: ExpressiveEmptyState(
                icon: Icons.manage_accounts_outlined,
                title: 'Sign in to manage site settings',
                subtitle: 'Account blacklist, privacy, DMail, and profile settings sync directly with your signed-in account.',
                action: FilledButton.tonalIcon(
                  key: const ValueKey('site_settings_switch_account_button'),
                  onPressed: () {
                    showAccountSwitcherSheet(
                      context: context,
                      accountRepository: widget.accountRepository,
                      apiClient: widget.apiClient,
                    );
                  },
                  icon: const Icon(Icons.login_rounded, size: 18),
                  label: const Text('Switch or sign in'),
                ),
              ),
            ),
          ),
        ),
      );
    }

    if (_isLoading && _draft == null) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_loadError != null && _draft == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ExpressiveErrorCard(
            message: _loadError!,
            onRetry: () => _loadSettings(_activeAccount!),
          ),
        ),
      );
    }

    final draft = _draft;
    if (draft == null) return const SizedBox.shrink();

    final displayHost = _activeAccount?.displayHost ?? 'e926.net';

    return RefreshIndicator(
      onRefresh: () => _loadSettings(_activeAccount!),
      child: SingleChildScrollView(
        controller: primaryScrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ValueListenableBuilder<String?>(
              valueListenable: _saveErrorNotifier,
              builder: (context, saveError, _) {
                if (saveError == null) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: ExpressiveBannerCard(
                    key: const ValueKey('site_settings_save_error'),
                    message: saveError,
                    tone: ExpressiveBannerTone.error,
                  ),
                );
              },
            ),
            _buildSectionCard(
              theme: theme,
              colors: colors,
              icon: Icons.block_outlined,
              title: 'Tags & Blacklist',
              children: [
                TextField(
                  key: const ValueKey('site_settings_blacklisted_tags'),
                  controller: _blacklistedTagsController,
                  enabled: !_isSaving,
                  minLines: 4,
                  maxLines: 8,
                  keyboardType: TextInputType.multiline,
                  decoration: const InputDecoration(
                    labelText: 'Blacklisted tags',
                    helperText:
                        'One rule per line (separate lines act independently). '
                        'Combine multiple tags on one line separated by spaces — '
                        'e.g. "fox feral" hides posts only when both tags are present.',
                    helperMaxLines: 4,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('site_settings_favorite_tags'),
                  controller: _favoriteTagsController,
                  enabled: !_isSaving,
                  minLines: 2,
                  maxLines: 5,
                  keyboardType: TextInputType.multiline,
                  decoration: const InputDecoration(
                    labelText: 'Favorite tags',
                    helperText:
                        'One entry per line. Enter a single tag or combine '
                        'multiple tags on the same line separated by spaces '
                        '(e.g. "fox feral").',
                    helperMaxLines: 3,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 4),
                SwitchListTile(
                  key: const ValueKey('site_settings_blacklist_users'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Apply blacklist to comments & blips'),
                  subtitle: const Text(
                    'Hide comments and blips from users listed in your blacklist.',
                  ),
                  value: draft.blacklistUsers,
                  onChanged: _isSaving
                      ? null
                      : (v) =>
                            _updateDraft((s) => s.copyWith(blacklistUsers: v)),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _buildSectionCard(
              theme: theme,
              colors: colors,
              icon: Icons.shield_outlined,
              title: 'Privacy & Messages',
              children: [
                SwitchListTile(
                  key: const ValueKey('site_settings_privacy_mode'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Privacy mode'),
                  subtitle: const Text(
                    'Hide your favorites list from other users.',
                  ),
                  value: draft.enablePrivacyMode,
                  onChanged: _isSaving
                      ? null
                      : (v) => _updateDraft(
                          (s) => s.copyWith(enablePrivacyMode: v),
                        ),
                ),
                SwitchListTile(
                  key: const ValueKey('site_settings_disable_dmails'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Disable user DMails'),
                  subtitle: const Text(
                    'Only staff can send you direct messages when enabled.',
                  ),
                  value: draft.disableUserDmails,
                  onChanged: _isSaving
                      ? null
                      : (v) => _updateDraft(
                          (s) => s.copyWith(disableUserDmails: v),
                        ),
                ),
                SwitchListTile(
                  key: const ValueKey('site_settings_email_notifications'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Receive email notifications'),
                  subtitle: const Text(
                    'Send an email when you receive a DMail.',
                  ),
                  value: draft.receiveEmailNotifications,
                  onChanged: _isSaving
                      ? null
                      : (v) => _updateDraft(
                          (s) => s.copyWith(receiveEmailNotifications: v),
                        ),
                ),
                SwitchListTile(
                  key: const ValueKey('site_settings_forum_dot'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Forum notification dot'),
                  subtitle: const Text(
                    'Show an unread indicator when subscribed forum topics update.',
                  ),
                  value: draft.forumNotificationDot,
                  onChanged: _isSaving
                      ? null
                      : (v) => _updateDraft(
                          (s) => s.copyWith(forumNotificationDot: v),
                        ),
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const ValueKey('site_settings_dmail_filter_words'),
                  controller: _dmailFilterWordsController,
                  enabled: !_isSaving,
                  decoration: const InputDecoration(
                    labelText: 'DMail filter words',
                    hintText: 'Comma or space-separated words to filter',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _buildSectionCard(
              theme: theme,
              colors: colors,
              icon: Icons.person_outline,
              title: 'Profile',
              children: [
                TextField(
                  key: const ValueKey('site_settings_profile_about'),
                  controller: _profileAboutController,
                  enabled: !_isSaving,
                  minLines: 2,
                  maxLines: 6,
                  keyboardType: TextInputType.multiline,
                  decoration: const InputDecoration(
                    labelText: 'About me (DText)',
                    border: OutlineInputBorder(),
                  ),
                ),
                MarkdownDTextHelper(
                  key: const ValueKey('about_markdown_helper'),
                  controller: _profileAboutController,
                  enabled: !_isSaving,
                  padding: const EdgeInsets.only(top: 8),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('site_settings_profile_artinfo'),
                  controller: _profileArtinfoController,
                  enabled: !_isSaving,
                  minLines: 2,
                  maxLines: 5,
                  keyboardType: TextInputType.multiline,
                  decoration: const InputDecoration(
                    labelText: 'Commission / art info (DText)',
                    border: OutlineInputBorder(),
                  ),
                ),
                MarkdownDTextHelper(
                  key: const ValueKey('artinfo_markdown_helper'),
                  controller: _profileArtinfoController,
                  enabled: !_isSaving,
                  padding: const EdgeInsets.only(top: 8),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('site_settings_avatar_id'),
                  controller: _avatarIdController,
                  enabled: !_isSaving,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Avatar post ID (optional)',
                    hintText: 'e.g. 4005902',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Card(
              elevation: 0,
              color: colors.surfaceContainerLow,
              clipBehavior: Clip.antiAlias,
              child: ExpansionTile(
                key: const ValueKey('site_settings_web_prefs_tile'),
                leading: Icon(Icons.web_outlined, color: colors.primary),
                title: Text(
                  'Website preferences',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                subtitle: const Text(
                  'Safe mode, comment threshold, web display & custom CSS',
                ),
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                children: [
                  SwitchListTile(
                    key: const ValueKey('site_settings_safe_mode'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Safe mode'),
                    subtitle: const Text(
                      'Only show Safe-rated posts on the website.',
                    ),
                    value: draft.enableSafeMode,
                    onChanged: _isSaving
                        ? null
                        : (v) => _updateDraft(
                            (s) => s.copyWith(enableSafeMode: v),
                          ),
                  ),
                  const SizedBox(height: 8),
                  LayoutBuilder(
                    builder: (context, fieldConstraints) {
                      final stackVertically =
                          fieldConstraints.maxWidth < 360 ||
                          MediaQuery.textScalerOf(context).scale(16) > 22;
                      final thresholdField = TextField(
                        key: const ValueKey('site_settings_comment_threshold'),
                        controller: _commentThresholdController,
                        enabled: !_isSaving,
                        keyboardType: const TextInputType.numberWithOptions(
                          signed: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Comment threshold',
                          border: OutlineInputBorder(),
                        ),
                      );
                      final perPageField = TextField(
                        key: const ValueKey('site_settings_per_page'),
                        controller: _perPageController,
                        enabled: !_isSaving,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Posts per page (web)',
                          border: OutlineInputBorder(),
                        ),
                      );
                      if (stackVertically) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            thresholdField,
                            const SizedBox(height: 12),
                            perPageField,
                          ],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(child: thresholdField),
                          const SizedBox(width: 12),
                          Expanded(child: perPageField),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Default image size (web)',
                      style: theme.textTheme.labelLarge,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final size in SiteUserSettings.imageSizeOptions)
                          ChoiceChip(
                            key: ValueKey('site_settings_image_size_$size'),
                            label: Text(_imageSizeLabel(size)),
                            selected: draft.defaultImageSize == size,
                            onSelected: _isSaving
                                ? null
                                : (_) => _updateDraft(
                                    (s) => s.copyWith(defaultImageSize: size),
                                  ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('site_settings_time_zone'),
                    controller: _timeZoneController,
                    enabled: !_isSaving,
                    decoration: const InputDecoration(
                      labelText: 'Time zone',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 4),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Hide comments'),
                    value: draft.hideComments,
                    onChanged: _isSaving
                        ? null
                        : (v) =>
                              _updateDraft((s) => s.copyWith(hideComments: v)),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Show hidden comments'),
                    value: draft.showHiddenComments,
                    onChanged: _isSaving
                        ? null
                        : (v) => _updateDraft(
                            (s) => s.copyWith(showHiddenComments: v),
                          ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Collapse post descriptions initially'),
                    value: draft.descriptionCollapsedInitially,
                    onChanged: _isSaving
                        ? null
                        : (v) => _updateDraft(
                            (s) => s.copyWith(descriptionCollapsedInitially: v),
                          ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Show post statistics'),
                    value: draft.showPostStatistics,
                    onChanged: _isSaving
                        ? null
                        : (v) => _updateDraft(
                            (s) => s.copyWith(showPostStatistics: v),
                          ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Enable keyboard navigation'),
                    value: draft.enableKeyboardNavigation,
                    onChanged: _isSaving
                        ? null
                        : (v) => _updateDraft(
                            (s) => s.copyWith(enableKeyboardNavigation: v),
                          ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Enable website autocomplete'),
                    value: draft.enableAutoComplete,
                    onChanged: _isSaving
                        ? null
                        : (v) => _updateDraft(
                            (s) => s.copyWith(enableAutoComplete: v),
                          ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Disable cropped thumbnails'),
                    value: draft.disableCroppedThumbnails,
                    onChanged: _isSaving
                        ? null
                        : (v) => _updateDraft(
                            (s) => s.copyWith(disableCroppedThumbnails: v),
                          ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Disable responsive mode'),
                    value: draft.disableResponsiveMode,
                    onChanged: _isSaving
                        ? null
                        : (v) => _updateDraft(
                            (s) => s.copyWith(disableResponsiveMode: v),
                          ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Enable compact uploader'),
                    value: draft.enableCompactUploader,
                    onChanged: _isSaving
                        ? null
                        : (v) => _updateDraft(
                            (s) => s.copyWith(enableCompactUploader: v),
                          ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const ValueKey('site_settings_custom_style'),
                    controller: _customStyleController,
                    enabled: !_isSaving,
                    minLines: 2,
                    maxLines: 5,
                    keyboardType: TextInputType.multiline,
                    decoration: const InputDecoration(
                      labelText: 'Custom CSS (website only)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Card(
              elevation: 0,
              color: colors.surfaceContainerHighest.withValues(alpha: 0.45),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AppSectionHeader(
                      title: 'Password, email, 2FA & API keys',
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Security-sensitive settings require browser password confirmation on $displayHost and cannot be modified via API key.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      key: const ValueKey('site_settings_open_browser_button'),
                      onPressed: _openBrowserSettings,
                      icon: const Icon(Icons.open_in_new_rounded, size: 16),
                      label: Text('Open $displayHost settings'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionCard({
    required ThemeData theme,
    required ColorScheme colors,
    required IconData icon,
    required String title,
    required List<Widget> children,
  }) {
    return Card(
      elevation: 0,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppSectionHeader(icon: icon, title: title),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _buildBottomSaveBar(ThemeData theme, ColorScheme colors) {
    return Material(
      color: colors.surfaceContainerLow,
      elevation: 2,
      shape: Border(top: amoledHairlineBorderSide(context)),
      child: SafeArea(
        top: false,
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: ValueListenableBuilder<int>(
                valueListenable: _pendingDiffCountNotifier,
                builder: (context, diffCount, _) {
                  final showDiscard = diffCount > 0 && !_isSaving;
                  final discardButton = TextButton(
                    key: const ValueKey('site_settings_discard_button'),
                    onPressed: () {
                      if (_loaded != null) {
                        _saveErrorNotifier.value = null;
                        setState(() {
                          _applyLoaded(_loaded!);
                        });
                      }
                    },
                    child: const Text('Discard'),
                  );
                  final saveButton = FilledButton.icon(
                    key: const ValueKey('site_settings_save_button'),
                    onPressed: diffCount > 0 && !_isSaving
                        ? _saveChanges
                        : null,
                    icon: _isSaving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.save_rounded, size: 18),
                    label: Text(
                      _isSaving
                          ? 'Saving…'
                          : (diffCount > 0
                                ? 'Save changes ($diffCount)'
                                : 'No unsaved changes'),
                    ),
                  );
                  return LayoutBuilder(
                    builder: (context, barConstraints) {
                      final isNarrowScaled =
                          barConstraints.maxWidth < 360 ||
                          MediaQuery.textScalerOf(context).scale(14) > 20;
                      if (showDiscard && isNarrowScaled) {
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            saveButton,
                            const SizedBox(height: 8),
                            Align(
                              alignment: Alignment.centerRight,
                              child: discardButton,
                            ),
                          ],
                        );
                      }
                      return Row(
                        children: [
                          if (showDiscard) ...[
                            discardButton,
                            const SizedBox(width: 8),
                          ],
                          Expanded(child: saveButton),
                        ],
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _imageSizeLabel(String value) => switch (value) {
    'large' => 'Sample (850px)',
    'fit' => 'Fit width',
    'fitv' => 'Fit screen',
    'original' => 'Original',
    _ => value,
  };
}
