import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/posts/post_detail.dart';
import '../../data/wiki/wiki_help_artist_api.dart';
import '../listings/listing_scaffold_widgets.dart';
import '../post_viewer/tag_category_colors.dart';
import '../widgets/bottom_chrome.dart';
import '../widgets/dtext_composer_field.dart';
import '../widgets/dtext_view.dart';
import '../widgets/expressive_ui.dart';
import '../widgets/horizontal_swipe_scope.dart';

/// Outcome returned by [showArtistProfileSheet].
class ArtistProfileResult {
  const ArtistProfileResult({
    this.artist,
    this.modified = false,
    this.deleted = false,
  });

  final ArtistDetailItem? artist;
  final bool modified;
  final bool deleted;
}

/// Outcome returned by [showArtistEditorSheet].
class ArtistEditorResult {
  const ArtistEditorResult({
    this.artist,
    this.saved = false,
    this.deleted = false,
  });

  final ArtistDetailItem? artist;
  final bool saved;
  final bool deleted;
}

// ---------------------------------------------------------------------------
// 1. showArtistProfileSheet
// ---------------------------------------------------------------------------

/// Opens an adaptive Material 3 dialog (wide viewports) or modal bottom sheet
/// (narrow viewports) displaying a full native e621/e926 Artist profile.
Future<ArtistProfileResult?> showArtistProfileSheet({
  required BuildContext context,
  required E621ApiClient apiClient,
  required SiteAccount account,
  required Object idOrName,
  WikiHelpArtistApi? api,
  ArtistDetailItem? initialArtist,
  bool checkAvoidPosting = true,
  bool isStaff = false,
  bool isAdmin = false,
  void Function(String query)? onSearchPosts,
  void Function(String title)? onOpenWiki,
  void Function(int postId)? onOpenPostId,
  void Function(int userId)? onOpenUserProfile,
  void Function(String userName)? onOpenUserName,
  Future<bool> Function(Uri uri)? onOpenExternalUrl,
}) {
  final effectiveApi = api ?? WikiHelpArtistApi(apiClient);
  return showAdaptiveModalSheet<ArtistProfileResult>(
    context: context,
    maxDialogWidth: 680,
    maxDialogHeight: 780,
    bottomSheetHeightFactor: 0.9,
    builder: (modalContext) => _ArtistProfileSheetBody(
      apiClient: apiClient,
      api: effectiveApi,
      account: account,
      idOrName: idOrName,
      initialArtist: initialArtist,
      checkAvoidPosting: checkAvoidPosting,
      isStaff: isStaff || isAdmin,
      isAdmin: isAdmin,
      onSearchPosts: onSearchPosts,
      onOpenWiki: onOpenWiki,
      onOpenPostId: onOpenPostId,
      onOpenUserProfile: onOpenUserProfile,
      onOpenUserName: onOpenUserName,
      onOpenExternalUrl: onOpenExternalUrl,
    ),
  );
}

class _ArtistProfileSheetBody extends StatefulWidget {
  const _ArtistProfileSheetBody({
    required this.apiClient,
    required this.api,
    required this.account,
    required this.idOrName,
    this.initialArtist,
    required this.checkAvoidPosting,
    required this.isStaff,
    required this.isAdmin,
    this.onSearchPosts,
    this.onOpenWiki,
    this.onOpenPostId,
    this.onOpenUserProfile,
    this.onOpenUserName,
    this.onOpenExternalUrl,
  });

  final E621ApiClient apiClient;
  final WikiHelpArtistApi api;
  final SiteAccount account;
  final Object idOrName;
  final ArtistDetailItem? initialArtist;
  final bool checkAvoidPosting;
  final bool isStaff;
  final bool isAdmin;
  final void Function(String query)? onSearchPosts;
  final void Function(String title)? onOpenWiki;
  final void Function(int postId)? onOpenPostId;
  final void Function(int userId)? onOpenUserProfile;
  final void Function(String userName)? onOpenUserName;
  final Future<bool> Function(Uri uri)? onOpenExternalUrl;

  @override
  State<_ArtistProfileSheetBody> createState() =>
      _ArtistProfileSheetBodyState();
}

class _ArtistProfileSheetBodyState extends State<_ArtistProfileSheetBody> {
  CancelToken? _cancelToken;
  ArtistDetailItem? _artist;
  String? _dnpDetails;
  bool _isLoading = true;
  bool _notFound = false;
  bool _isDeleting = false;
  bool _modified = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _artist = widget.initialArtist;
    _loadArtist();
  }

  @override
  void dispose() {
    _cancelToken?.cancel('Disposed');
    super.dispose();
  }

  Future<void> _loadArtist({Object? lookupOverride}) async {
    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isLoading = true;
      _error = null;
      _notFound = false;
    });

    final lookup = lookupOverride ?? _artist?.id ?? widget.idOrName;
    try {
      final fetched = await widget.api.fetchArtist(
        account: widget.account,
        idOrName: lookup,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _artist = fetched;
        _isLoading = false;
      });
      if (widget.checkAvoidPosting && fetched.name.isNotEmpty) {
        _loadDnp(fetched.name, token);
      }
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _notFound = error.statusCode == 404;
        _error = error.message;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = '$error';
        _isLoading = false;
      });
    }
  }

  Future<void> _loadDnp(String artistName, CancelToken token) async {
    try {
      final details = await widget.apiClient.fetchAvoidPostingDetails(
        account: widget.account,
        artistName: artistName,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() => _dnpDetails = details);
    } catch (_) {
      // Optional DNP lookup should never block or error the artist profile.
    }
  }

  Future<void> _openUrl(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Invalid URL: $rawUrl')),
      );
      return;
    }
    if (widget.onOpenExternalUrl != null) {
      await widget.onOpenExternalUrl!(uri);
      return;
    }
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open $rawUrl')),
      );
    }
  }

  Future<void> _copyText(String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Copied $value')),
    );
  }

  Future<void> _openLinkedUser(int userId) async {
    if (widget.onOpenUserProfile != null) {
      widget.onOpenUserProfile!(userId);
      return;
    }
    final openByName = widget.onOpenUserName;
    if (openByName == null) return;
    try {
      final username = await widget.apiClient.fetchUsername(
        account: widget.account,
        userId: userId,
      );
      if (!mounted) return;
      if (username != null && username.isNotEmpty) {
        Navigator.of(context).pop(
          _modified
              ? ArtistProfileResult(artist: _artist, modified: true)
              : null,
        );
        openByName(username);
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not find user #$userId.')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not load user #$userId.')),
      );
    }
  }

  void _popAndSearch(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    final handler = widget.onSearchPosts;
    if (handler == null) return;
    Navigator.of(context).pop(
      _modified ? ArtistProfileResult(artist: _artist, modified: true) : null,
    );
    handler(trimmed);
  }

  void _popAndOpenWiki(String title) {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return;
    final handler = widget.onOpenWiki;
    if (handler == null) return;
    Navigator.of(context).pop(
      _modified ? ArtistProfileResult(artist: _artist, modified: true) : null,
    );
    handler(trimmed);
  }

  void _popAndOpenPostId(int postId) {
    final handler = widget.onOpenPostId;
    if (handler == null) return;
    Navigator.of(context).pop(
      _modified ? ArtistProfileResult(artist: _artist, modified: true) : null,
    );
    handler(postId);
  }

  Future<void> _openEditor({bool createNew = false}) async {
    final result = await showArtistEditorSheet(
      context: context,
      apiClient: widget.apiClient,
      account: widget.account,
      api: widget.api,
      existingArtist: createNew ? null : _artist,
      initialName: createNew ? '${widget.idOrName}' : null,
      isStaff: widget.isStaff,
      isAdmin: widget.isAdmin,
    );
    if (!mounted || result == null) return;
    if (result.deleted) {
      Navigator.of(context).pop(
        ArtistProfileResult(artist: _artist, deleted: true, modified: true),
      );
      return;
    }
    if (result.saved) {
      _modified = true;
      if (result.artist != null) {
        setState(() {
          _artist = result.artist;
          _notFound = false;
          _error = null;
        });
      }
      await _loadArtist(lookupOverride: result.artist?.id ?? _artist?.id);
    }
  }

  Future<void> _openHistory() async {
    final artist = _artist;
    if (artist == null) return;
    final reverted = await showArtistVersionsSheet(
      context: context,
      apiClient: widget.apiClient,
      account: widget.account,
      artistId: artist.id,
      artistName: artist.name,
      api: widget.api,
      canRevert: !widget.account.isAnonymous && (!artist.isLocked || widget.isStaff),
    );
    if (!mounted || reverted != true) return;
    _modified = true;
    await _loadArtist(lookupOverride: artist.id);
  }

  Future<void> _confirmAndDelete() async {
    final artist = _artist;
    if (artist == null || _isDeleting) return;

    final confirmed = await confirmExpressiveActionDialog(
      context: context,
      title: 'Delete artist entry?',
      message:
          'Permanently delete artist "${artist.name}" (Admin action)? '
          'This cannot be undone.',
      confirmLabel: 'Delete',
      icon: Icons.delete_forever_rounded,
      isDestructive: true,
      confirmKey: const ValueKey('artist_delete_confirm_button'),
    );
    if (!confirmed || !mounted) return;

    setState(() => _isDeleting = true);
    try {
      await widget.api.deleteArtist(
        account: widget.account,
        idOrName: artist.id,
      );
      if (!mounted) return;
      Navigator.of(context).pop(
        ArtistProfileResult(artist: artist, deleted: true, modified: true),
      );
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _isDeleting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.message)),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _isDeleting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final artistColor = tagCategoryColor(
      PostTagCategory.artist,
      theme.brightness,
    );
    final artist = _artist;
    final canEdit =
        !widget.account.isAnonymous &&
        (artist == null || !artist.isLocked || widget.isStaff);

    return Column(
      key: const ValueKey('artist_profile_sheet'),
      children: [
        ExpressiveHeaderBar(
          icon: Icons.palette_outlined,
          iconBackgroundColor: artistColor.withValues(alpha: 0.16),
          iconColor: artistColor,
          title:
              artist?.displayName ?? '${widget.idOrName}'.replaceAll('_', ' '),
          subtitle: artist?.name,
          trailing: [
            IconButton(
              tooltip: 'Close',
              onPressed: () => Navigator.of(context).pop(
                _modified
                    ? ArtistProfileResult(artist: _artist, modified: true)
                    : null,
              ),
              icon: const Icon(Icons.close_rounded),
            ),
          ],
        ),
        const Divider(height: 1),
        Expanded(
          child: _notFound && artist == null
              ? Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: ExpressiveEmptyState(
                      icon: Icons.person_search_outlined,
                      title:
                          'No artist entry found for "${widget.idOrName}".',
                      action: !widget.account.isAnonymous
                          ? FilledButton.icon(
                              key: const ValueKey(
                                'artist_create_missing_button',
                              ),
                              onPressed: () => _openEditor(createNew: true),
                              icon: const Icon(Icons.add_rounded),
                              label: const Text('Create artist entry'),
                            )
                          : null,
                    ),
                  ),
                )
              : ListingStateBody(
                  isLoading: _isLoading && artist == null,
                  isEmpty: artist == null,
                  error: artist == null ? _error : null,
                  emptyLabel: 'Artist details unavailable.',
                  onRetry: _loadArtist,
                  child: artist == null
                      ? const SizedBox.shrink()
                      : ListView(
                          padding: const EdgeInsets.all(16),
                          children: [
                            if (_dnpDetails != null &&
                                _dnpDetails!.isNotEmpty) ...[
                              ExpressiveBannerCard(
                                key: const ValueKey('artist_dnp_banner'),
                                title: 'Do Not Post (Avoid Posting)',
                                message: _dnpDetails!,
                                icon: Icons.block_rounded,
                                tone: ExpressiveBannerTone.error,
                              ),
                              const SizedBox(height: 16),
                            ],
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                if (artist.name.isNotEmpty)
                                  ActionChip(
                                    key: const ValueKey(
                                      'artist_profile_tag_chip',
                                    ),
                                    avatar: Icon(
                                      Icons.tag_rounded,
                                      size: 16,
                                      color: artistColor,
                                    ),
                                    label: Text(
                                      '#${artist.name}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.labelLarge
                                          ?.copyWith(color: artistColor),
                                    ),
                                    onPressed: widget.onSearchPosts == null
                                        ? null
                                        : () => _popAndSearch(artist.name),
                                  ),
                                if (widget.onOpenWiki != null &&
                                    artist.name.isNotEmpty)
                                  ActionChip(
                                    key: const ValueKey(
                                      'artist_profile_wiki_chip',
                                    ),
                                    avatar: const Icon(
                                      Icons.menu_book_outlined,
                                      size: 16,
                                    ),
                                    label: const Text(
                                      'Wiki page',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    onPressed: () =>
                                        _popAndOpenWiki(artist.name),
                                  ),
                                if (artist.isLocked)
                                  const AppStatusPill(
                                    icon: Icons.lock_outline_rounded,
                                    label: 'Locked',
                                    tone: AppStatusTone.tertiary,
                                  ),
                                if (!artist.isActive)
                                  const AppStatusPill(
                                    icon: Icons.pause_circle_outline_rounded,
                                    label: 'Inactive',
                                    tone: AppStatusTone.error,
                                  ),
                                if (artist.linkedUserId != null)
                                  ActionChip(
                                    key: const ValueKey(
                                      'artist_linked_user_badge',
                                    ),
                                    avatar: const Icon(
                                      Icons.verified_user_outlined,
                                      size: 16,
                                    ),
                                    label: Text(
                                      'Linked user #${artist.linkedUserId}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    onPressed:
                                        widget.onOpenUserProfile == null &&
                                            widget.onOpenUserName == null
                                        ? null
                                        : () => _openLinkedUser(
                                            artist.linkedUserId!,
                                          ),
                                  ),
                                if (artist.groupName.isNotEmpty)
                                  ActionChip(
                                    key: const ValueKey('artist_group_chip'),
                                    avatar: const Icon(
                                      Icons.groups_outlined,
                                      size: 16,
                                    ),
                                    label: Text(
                                      'Group: ${artist.groupName.replaceAll('_', ' ')}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    onPressed: widget.onSearchPosts == null
                                        ? null
                                        : () => _popAndSearch(artist.groupName),
                                  ),
                              ],
                            ),
                            if (artist.otherNames.isNotEmpty) ...[
                              const SizedBox(height: 16),
                              const AppSectionHeader(title: 'Other names'),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final alias in artist.otherNames)
                                    ActionChip(
                                      key: ValueKey(
                                        'artist_other_name_chip_$alias',
                                      ),
                                      avatar: widget.onSearchPosts != null
                                          ? const Icon(
                                              Icons.search_rounded,
                                              size: 16,
                                            )
                                          : null,
                                      label: Text(
                                        alias,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      onPressed: widget.onSearchPosts != null
                                          ? () => _popAndSearch(alias)
                                          : () => _copyText(alias),
                                    ),
                                ],
                              ),
                            ],
                            if (artist.urls.isNotEmpty) ...[
                              const SizedBox(height: 16),
                              AppSectionHeader(
                                title:
                                    'Links (${artist.activeUrls.length} active'
                                    '${artist.deadUrls.isNotEmpty ? ' · ${artist.deadUrls.length} dead' : ''})',
                              ),
                              const SizedBox(height: 8),
                              for (final entry in [
                                ...artist.activeUrls,
                                ...artist.deadUrls,
                              ])
                                Card(
                                  key: ValueKey(
                                    'artist_url_row_${entry.id}_${entry.url}',
                                  ),
                                  elevation: 0,
                                  margin: const EdgeInsets.only(bottom: 8),
                                  color: entry.isActive
                                      ? colors.surfaceContainerLow
                                      : colors.surfaceContainerHighest
                                            .withValues(alpha: 0.55),
                                  clipBehavior: Clip.antiAlias,
                                  child: ListTile(
                                    leading: Icon(
                                      entry.isActive
                                          ? Icons.link_rounded
                                          : Icons.link_off_rounded,
                                      size: 18,
                                      color: entry.isActive
                                          ? colors.primary
                                          : colors.error,
                                    ),
                                    title: Text(
                                      entry.url,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodyLarge
                                          ?.copyWith(
                                            decoration: entry.isActive
                                                ? null
                                                : TextDecoration.lineThrough,
                                            color: entry.isActive
                                                ? colors.onSurface
                                                : colors.onSurfaceVariant,
                                          ),
                                    ),
                                    subtitle: entry.isActive
                                        ? null
                                        : Text(
                                            'Dead / inactive link',
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(color: colors.error),
                                          ),
                                    onTap: () => _openUrl(entry.url),
                                    trailing: IconButton(
                                      tooltip: 'Copy URL',
                                      icon: const Icon(
                                        Icons.copy_rounded,
                                        size: 18,
                                      ),
                                      onPressed: () => _copyText(entry.url),
                                    ),
                                  ),
                                ),
                            ],
                            if (artist.notes.trim().isNotEmpty) ...[
                              const SizedBox(height: 16),
                              const AppSectionHeader(title: 'Notes'),
                              const SizedBox(height: 8),
                              Card(
                                elevation: 0,
                                margin: EdgeInsets.zero,
                                color: colors.surfaceContainerLow,
                                child: Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: DTextView(
                                    text: artist.notes,
                                    baseHost: widget.account.host,
                                    onOpenTagSearch:
                                        widget.onSearchPosts == null
                                        ? null
                                        : _popAndSearch,
                                    onOpenWiki: widget.onOpenWiki == null
                                        ? null
                                        : _popAndOpenWiki,
                                    onOpenPostId: widget.onOpenPostId == null
                                        ? null
                                        : _popAndOpenPostId,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                ),
        ),
        if (artist != null) ...[
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.end,
              children: [
                FilledButton.icon(
                  key: const ValueKey('artist_search_posts_button'),
                  onPressed: () {
                    Navigator.of(context).pop(
                      _modified
                          ? ArtistProfileResult(artist: artist, modified: true)
                          : null,
                    );
                    widget.onSearchPosts?.call(artist.name);
                  },
                  icon: const Icon(Icons.search_rounded, size: 18),
                  label: const Text('Search posts'),
                ),
                FilledButton.tonalIcon(
                  key: const ValueKey('artist_edit_button'),
                  onPressed: canEdit ? () => _openEditor() : null,
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: const Text('Edit artist'),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('artist_history_button'),
                  onPressed: _openHistory,
                  icon: const Icon(Icons.history_rounded, size: 18),
                  label: const Text('History'),
                ),
                if (widget.isAdmin)
                  OutlinedButton.icon(
                    key: const ValueKey('artist_admin_delete_button'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colors.error,
                      side: BorderSide(color: colors.error),
                    ),
                    onPressed: _isDeleting ? null : _confirmAndDelete,
                    icon: _isDeleting
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.delete_forever_rounded, size: 18),
                    label: const Text('Admin Delete'),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 2. showArtistEditorSheet
// ---------------------------------------------------------------------------

/// Opens an adaptive dialog / modal bottom sheet to create or edit an artist
/// with structured active/dead URL rows, 25-entry capped other-names chips,
/// group name, DText notes, and Staff controls.
Future<ArtistEditorResult?> showArtistEditorSheet({
  required BuildContext context,
  required E621ApiClient apiClient,
  required SiteAccount account,
  WikiHelpArtistApi? api,
  ArtistDetailItem? existingArtist,
  String? initialName,
  bool isStaff = false,
  bool isAdmin = false,
}) {
  final effectiveApi = api ?? WikiHelpArtistApi(apiClient);
  return showAdaptiveModalSheet<ArtistEditorResult>(
    context: context,
    maxDialogWidth: 680,
    maxDialogHeight: 800,
    bottomSheetHeightFactor: null,
    builder: (modalContext) => _ArtistEditorSheetBody(
      api: effectiveApi,
      account: account,
      existingArtist: existingArtist,
      initialName: initialName,
      isStaff: isStaff || isAdmin,
      isAdmin: isAdmin,
    ),
  );
}

class _EditableUrlRow {
  _EditableUrlRow({
    required this.id,
    required String url,
    required this.isActive,
  }) : controller = TextEditingController(text: url);

  final int id;
  final TextEditingController controller;
  bool isActive;
  bool _disposed = false;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    controller.dispose();
  }
}

class _ArtistEditorSheetBody extends StatefulWidget {
  const _ArtistEditorSheetBody({
    required this.api,
    required this.account,
    this.existingArtist,
    this.initialName,
    required this.isStaff,
    required this.isAdmin,
  });

  final WikiHelpArtistApi api;
  final SiteAccount account;
  final ArtistDetailItem? existingArtist;
  final String? initialName;
  final bool isStaff;
  final bool isAdmin;

  @override
  State<_ArtistEditorSheetBody> createState() => _ArtistEditorSheetBodyState();
}

class _ArtistEditorSheetBodyState extends State<_ArtistEditorSheetBody> {
  late final TextEditingController _nameController;
  late final TextEditingController _groupController;
  late final TextEditingController _otherNameInputController;
  late final TextEditingController _notesController;
  late final TextEditingController _linkedUserIdController;

  late List<String> _otherNames;
  final List<_EditableUrlRow> _urlRows = [];
  final List<_EditableUrlRow> _pendingDisposeUrlRows = [];
  int _nextRowId = 1;

  late bool _isLocked;
  bool _previewNotes = false;
  bool _isSubmitting = false;
  String? _error;

  bool get _isEditing => widget.existingArtist != null;

  @override
  void initState() {
    super.initState();
    final artist = widget.existingArtist;
    _nameController = TextEditingController(
      text: artist?.name ?? widget.initialName ?? '',
    );
    _groupController = TextEditingController(text: artist?.groupName ?? '');
    _otherNameInputController = TextEditingController();
    _notesController = TextEditingController(text: artist?.notes ?? '');
    _linkedUserIdController = TextEditingController(
      text: artist?.linkedUserId != null ? '${artist!.linkedUserId}' : '',
    );
    _otherNames = [
      ...?artist?.otherNames.take(kArtistMaxListEntries),
    ];
    if (artist != null && artist.urls.isNotEmpty) {
      for (final entry in artist.urls.take(kArtistMaxListEntries)) {
        _urlRows.add(
          _EditableUrlRow(
            id: _nextRowId++,
            url: entry.url,
            isActive: entry.isActive,
          ),
        );
      }
    } else {
      _urlRows.add(_EditableUrlRow(id: _nextRowId++, url: '', isActive: true));
    }
    _isLocked = artist?.isLocked ?? false;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _groupController.dispose();
    _otherNameInputController.dispose();
    _notesController.dispose();
    _linkedUserIdController.dispose();
    for (final row in _urlRows) {
      row.dispose();
    }
    for (final row in _pendingDisposeUrlRows) {
      row.dispose();
    }
    _pendingDisposeUrlRows.clear();
    super.dispose();
  }

  void _addOtherNamesFromInput() {
    final raw = _otherNameInputController.text.trim();
    if (raw.isEmpty) return;
    final tokens = raw.split(RegExp(r'[\n,]+'));
    var added = false;
    setState(() {
      for (final token in tokens) {
        if (_otherNames.length >= kArtistMaxListEntries) break;
        var clean = token.trim().replaceAll(RegExp(r'\s+'), '_');
        if (clean.isEmpty) continue;
        if (clean.length > kArtistMaxOtherNameLength) {
          clean = clean.substring(0, kArtistMaxOtherNameLength);
        }
        final alreadyExists = _otherNames.any(
          (n) => n.toLowerCase() == clean.toLowerCase(),
        );
        if (!alreadyExists) {
          _otherNames.add(clean);
          added = true;
        }
      }
      if (added || _otherNames.length >= kArtistMaxListEntries) {
        _otherNameInputController.clear();
      }
    });
  }

  void _addUrlRow() {
    if (_urlRows.length >= kArtistMaxListEntries) return;
    setState(() {
      _urlRows.add(_EditableUrlRow(id: _nextRowId++, url: '', isActive: true));
    });
  }

  void _removeUrlRow(int index) {
    final removed = _urlRows[index];
    _pendingDisposeUrlRows.add(removed);
    setState(() {
      _urlRows.removeAt(index);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pendingDisposeUrlRows.remove(removed);
      removed.dispose();
    });
  }

  Future<void> _submit() async {
    if (_isSubmitting) return;
    // Flush any pending alias text before saving.
    if (_otherNameInputController.text.trim().isNotEmpty &&
        _otherNames.length < kArtistMaxListEntries) {
      _addOtherNamesFromInput();
    }

    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Artist name is required.');
      return;
    }

    final serializedUrls = <String>[];
    for (final row in _urlRows) {
      var raw = row.controller.text.trim();
      if (raw.isEmpty) continue;
      // Avoid double-prefixing if user typed a leading '-' themselves.
      var active = row.isActive;
      if (raw.startsWith('-')) {
        raw = raw.substring(1).trim();
        active = false;
      }
      if (raw.isEmpty) continue;
      if (raw.length > kArtistMaxUrlLength) {
        setState(
          () => _error =
              'Each URL must be $kArtistMaxUrlLength characters or fewer.',
        );
        return;
      }
      serializedUrls.add(active ? raw : '-$raw');
    }

    int? parsedLinkedUserId;
    var clearLinkedUserId = false;
    if (widget.isStaff) {
      final rawLinked = _linkedUserIdController.text.trim();
      if (rawLinked.isEmpty) {
        clearLinkedUserId = widget.existingArtist?.linkedUserId != null;
      } else {
        parsedLinkedUserId = int.tryParse(rawLinked);
        if (parsedLinkedUserId == null || parsedLinkedUserId <= 0) {
          setState(
            () => _error = 'Linked user ID must be a positive integer.',
          );
          return;
        }
      }
    }

    setState(() {
      _isSubmitting = true;
      _error = null;
    });

    final resolvedNotes = resolveDTextForSubmit(_notesController.text).dtext;

    try {
      if (_isEditing) {
        final existing = widget.existingArtist!;
        await widget.api.updateArtist(
          account: widget.account,
          idOrName: existing.id,
          name: name,
          otherNames: _otherNames,
          urls: serializedUrls,
          notes: resolvedNotes,
          groupName: _groupController.text.trim(),
          isLocked: widget.isStaff ? _isLocked : null,
          linkedUserId: widget.isStaff ? parsedLinkedUserId : null,
          clearLinkedUserId: widget.isStaff && clearLinkedUserId,
        );
        if (!mounted) return;
        Navigator.of(
          context,
        ).pop(ArtistEditorResult(artist: existing, saved: true));
      } else {
        final created = await widget.api.createArtist(
          account: widget.account,
          name: name,
          otherNames: _otherNames,
          urls: serializedUrls,
          notes: resolvedNotes,
          groupName: _groupController.text.trim(),
          isLocked: widget.isStaff ? _isLocked : null,
          linkedUserId: widget.isStaff ? parsedLinkedUserId : null,
        );
        if (!mounted) return;
        Navigator.of(
          context,
        ).pop(ArtistEditorResult(artist: created, saved: true));
      }
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _isSubmitting = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
        _isSubmitting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final otherNamesFull = _otherNames.length >= kArtistMaxListEntries;
    final urlsFull = _urlRows.length >= kArtistMaxListEntries;

    return Column(
      key: const ValueKey('artist_editor_sheet'),
      mainAxisSize: MainAxisSize.min,
      children: [
        ExpressiveHeaderBar(
          icon: _isEditing ? Icons.edit_rounded : Icons.person_add_alt_1_rounded,
          title: _isEditing ? 'Edit Artist' : 'New Artist',
          trailing: [
            IconButton(
              tooltip: 'Close',
              onPressed: _isSubmitting
                  ? null
                  : () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close_rounded),
            ),
          ],
        ),
        const Divider(height: 1),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_error != null) ...[
                  ExpressiveBannerCard(
                    message: _error!,
                    tone: ExpressiveBannerTone.error,
                  ),
                  const SizedBox(height: 12),
                ],
                TextField(
                  key: const ValueKey('artist_editor_name_field'),
                  controller: _nameController,
                  enabled: !_isSubmitting,
                  decoration: const InputDecoration(
                    labelText: 'Artist tag name',
                    hintText: 'e.g. cool_artist',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('artist_editor_group_field'),
                  controller: _groupController,
                  enabled: !_isSubmitting,
                  decoration: const InputDecoration(
                    labelText: 'Group name (optional)',
                    hintText: 'Studio or collective tag name',
                  ),
                ),
                const SizedBox(height: 16),
                AppSectionHeader(
                  title: 'Other names / aliases',
                  trailing: AppStatusPill(
                    key: const ValueKey('artist_editor_other_names_count'),
                    label: '${_otherNames.length} / $kArtistMaxListEntries',
                    tone: otherNamesFull
                        ? AppStatusTone.error
                        : AppStatusTone.neutral,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const ValueKey('artist_editor_other_name_input'),
                        controller: _otherNameInputController,
                        enabled: !_isSubmitting && !otherNamesFull,
                        onSubmitted: (_) => _addOtherNamesFromInput(),
                        decoration: InputDecoration(
                          hintText: otherNamesFull
                              ? 'Maximum $kArtistMaxListEntries aliases reached'
                              : 'Add alias (comma-separated or Enter)',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonal(
                      key: const ValueKey('artist_editor_add_alias_button'),
                      onPressed: _isSubmitting || otherNamesFull
                          ? null
                          : _addOtherNamesFromInput,
                      child: const Text('Add'),
                    ),
                  ],
                ),
                if (_otherNames.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (var i = 0; i < _otherNames.length; i++)
                        InputChip(
                          key: ValueKey(
                            'artist_editor_alias_chip_${_otherNames[i]}',
                          ),
                          label: Text(_otherNames[i]),
                          onDeleted: _isSubmitting
                              ? null
                              : () => setState(() => _otherNames.removeAt(i)),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                AppSectionHeader(
                  title: 'URLs (Active vs. Dead)',
                  trailing: AppStatusPill(
                    label: '${_urlRows.length} / $kArtistMaxListEntries',
                    tone: urlsFull
                        ? AppStatusTone.error
                        : AppStatusTone.neutral,
                  ),
                ),
                const SizedBox(height: 8),
                for (var i = 0; i < _urlRows.length; i++) ...[
                  Card(
                    key: ValueKey('artist_editor_url_row_${_urlRows[i].id}'),
                    elevation: 0,
                    margin: const EdgeInsets.only(bottom: 8),
                    color: colors.surfaceContainerLow,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  key: ValueKey('artist_editor_url_field_$i'),
                                  controller: _urlRows[i].controller,
                                  enabled: !_isSubmitting,
                                  decoration: InputDecoration(
                                    hintText: 'https://furaffinity.net/user/…',
                                    prefixText: _urlRows[i].isActive
                                        ? null
                                        : '-',
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Remove URL',
                                onPressed: _isSubmitting
                                    ? null
                                    : () => _removeUrlRow(i),
                                icon: const Icon(Icons.delete_outline_rounded),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              Icon(
                                _urlRows[i].isActive
                                    ? Icons.check_circle_outline_rounded
                                    : Icons.link_off_rounded,
                                size: 16,
                                color: _urlRows[i].isActive
                                    ? colors.primary
                                    : colors.error,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _urlRows[i].isActive
                                      ? 'Active URL'
                                      : 'Dead URL (saved with "-" prefix)',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: _urlRows[i].isActive
                                        ? colors.onSurfaceVariant
                                        : colors.error,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Switch(
                                key: ValueKey(
                                  'artist_editor_url_active_switch_$i',
                                ),
                                value: _urlRows[i].isActive,
                                onChanged: _isSubmitting
                                    ? null
                                    : (v) => setState(
                                        () => _urlRows[i].isActive = v,
                                      ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    key: const ValueKey('artist_editor_add_url_button'),
                    onPressed: _isSubmitting || urlsFull ? null : _addUrlRow,
                    icon: const Icon(Icons.add_link_rounded, size: 18),
                    label: const Text('Add URL'),
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Notes (DText)',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: SegmentedButton<bool>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment<bool>(
                            value: false,
                            label: Text(
                              'Write',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          ButtonSegment<bool>(
                            value: true,
                            label: Text(
                              'Preview',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                        selected: {_previewNotes},
                        onSelectionChanged: (s) =>
                            setState(() => _previewNotes = s.first),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (_previewNotes)
                  Container(
                    constraints: const BoxConstraints(minHeight: 110),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.fromBorderSide(
                        amoledHairlineBorderSide(context, alpha: 0.7),
                      ),
                    ),
                    child: _notesController.text.trim().isEmpty
                        ? Text(
                            'No notes to preview.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          )
                        : DTextView(
                            text: resolveDTextForSubmit(
                              _notesController.text,
                            ).dtext,
                            baseHost: widget.account.host,
                          ),
                  )
                else ...[
                  TextField(
                    key: const ValueKey('artist_editor_notes_field'),
                    controller: _notesController,
                    enabled: !_isSubmitting,
                    minLines: 4,
                    maxLines: 10,
                    decoration: const InputDecoration(
                      hintText: 'Artist background, commission info, etc…',
                    ),
                  ),
                  MarkdownDTextHelper(
                    key: const ValueKey('artist_editor_notes_markdown_helper'),
                    controller: _notesController,
                    enabled: !_isSubmitting,
                    padding: const EdgeInsets.only(top: 8),
                  ),
                ],
                if (widget.isStaff) ...[
                  const SizedBox(height: 16),
                  Card(
                    key: const ValueKey('artist_editor_staff_controls'),
                    elevation: 0,
                    margin: EdgeInsets.zero,
                    color: colors.surfaceContainerLow,
                    clipBehavior: Clip.antiAlias,
                    child: ExpansionTile(
                      leading: Icon(
                        Icons.admin_panel_settings_outlined,
                        color: colors.tertiary,
                      ),
                      title: const Text('Staff controls'),
                      childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                      children: [
                        SwitchListTile(
                          key: const ValueKey('artist_editor_locked_switch'),
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Locked'),
                          subtitle: const Text(
                            'Restrict edits to Staff+ accounts.',
                          ),
                          value: _isLocked,
                          onChanged: _isSubmitting
                              ? null
                              : (v) => setState(() => _isLocked = v),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          key: const ValueKey(
                            'artist_editor_linked_user_field',
                          ),
                          controller: _linkedUserIdController,
                          enabled: !_isSubmitting,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Linked user ID (optional)',
                            hintText: 'Numeric e621 user ID',
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: OverflowBar(
            alignment: MainAxisAlignment.end,
            spacing: 8,
            overflowSpacing: 8,
            children: [
              TextButton(
                onPressed: _isSubmitting
                    ? null
                    : () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton.icon(
                key: const ValueKey('artist_editor_save_button'),
                onPressed: _isSubmitting ? null : _submit,
                icon: _isSubmitting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.save_rounded),
                label: Text(_isEditing ? 'Save artist' : 'Create artist'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 3. showArtistVersionsSheet
// ---------------------------------------------------------------------------

/// Opens an adaptive dialog / modal bottom sheet showing chronological
/// [ArtistVersionItem] revisions with green/red URL diff badges and 1-tap Revert.
///
/// Returns `true` when the artist was reverted to an earlier revision.
Future<bool?> showArtistVersionsSheet({
  required BuildContext context,
  required E621ApiClient apiClient,
  required SiteAccount account,
  required int artistId,
  String? artistName,
  WikiHelpArtistApi? api,
  bool? canRevert,
}) {
  final effectiveApi = api ?? WikiHelpArtistApi(apiClient);
  final allowRevert = canRevert ?? !account.isAnonymous;
  return showAdaptiveModalSheet<bool>(
    context: context,
    maxDialogWidth: 680,
    maxDialogHeight: 760,
    bottomSheetHeightFactor: 0.88,
    builder: (modalContext) => _ArtistVersionsSheetBody(
      api: effectiveApi,
      account: account,
      artistId: artistId,
      artistName: artistName,
      canRevert: allowRevert,
    ),
  );
}

class _ArtistVersionsSheetBody extends StatefulWidget {
  const _ArtistVersionsSheetBody({
    required this.api,
    required this.account,
    required this.artistId,
    this.artistName,
    required this.canRevert,
  });

  final WikiHelpArtistApi api;
  final SiteAccount account;
  final int artistId;
  final String? artistName;
  final bool canRevert;

  @override
  State<_ArtistVersionsSheetBody> createState() =>
      _ArtistVersionsSheetBodyState();
}

class _ArtistVersionsSheetBodyState extends State<_ArtistVersionsSheetBody> {
  static const int _pageSize = 30;
  CancelToken? _cancelToken;
  List<ArtistVersionItem> _versions = const [];
  bool _isLoading = true;
  int? _revertingVersionId;
  String? _error;
  int _page = 1;
  bool _hasNextPage = false;

  @override
  void initState() {
    super.initState();
    _loadPage(1);
  }

  @override
  void dispose() {
    _cancelToken?.cancel('Disposed');
    super.dispose();
  }

  Future<void> _loadPage(int page) async {
    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isLoading = true;
      _error = null;
      _page = page;
    });

    try {
      final fetched = await widget.api.fetchArtistVersions(
        account: widget.account,
        artistId: widget.artistId,
        page: page,
        limit: _pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _versions = fetched;
        _hasNextPage = fetched.length >= _pageSize;
        _isLoading = false;
      });
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = error.message;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = '$error';
        _isLoading = false;
      });
    }
  }

  Future<void> _confirmAndRevert(ArtistVersionItem version) async {
    if (_revertingVersionId != null) return;
    final confirmed = await confirmExpressiveActionDialog(
      context: context,
      title: 'Revert artist entry?',
      message:
          'Revert "${widget.artistName ?? version.name}" to version #${version.id} '
          'by ${version.displayUpdater}?',
      confirmLabel: 'Revert',
      icon: Icons.restore_rounded,
      confirmKey: const ValueKey('artist_revert_confirm_button'),
    );
    if (!confirmed || !mounted) return;

    setState(() {
      _revertingVersionId = version.id;
      _error = null;
    });

    try {
      await widget.api.revertArtist(
        account: widget.account,
        idOrName: widget.artistId,
        versionId: version.id,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _revertingVersionId = null;
        _error = error.message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _revertingVersionId = null;
        _error = '$error';
      });
    }
  }

  ({List<String> added, List<String> removed}) _diffUrls(
    ArtistVersionItem current,
    ArtistVersionItem? older,
  ) {
    if (older == null) {
      return (added: current.urls, removed: const []);
    }
    final currentSet = current.urls.toSet();
    final olderSet = older.urls.toSet();
    final added = [
      for (final u in current.urls)
        if (!olderSet.contains(u)) u,
    ];
    final removed = [
      for (final u in older.urls)
        if (!currentSet.contains(u)) u,
    ];
    return (added: added, removed: removed);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Column(
      key: const ValueKey('artist_versions_sheet'),
      children: [
        ExpressiveHeaderBar(
          icon: Icons.history_rounded,
          title: 'Artist Revision History',
          subtitle:
              (widget.artistName != null && widget.artistName!.isNotEmpty)
              ? widget.artistName!.replaceAll('_', ' ')
              : null,
          trailing: [
            IconButton(
              tooltip: 'Close',
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close_rounded),
            ),
          ],
        ),
        const Divider(height: 1),
        if (_error != null && _versions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: ExpressiveBannerCard(
              message: _error!,
              tone: ExpressiveBannerTone.error,
            ),
          ),
        Expanded(
          child: AppHorizontalSwipeDetector(
            excludeScreenEdges: false,
            onStep: (delta) {
              if (_isLoading) return;
              if (delta > 0 && _hasNextPage) {
                final nextPage = _page + 1;
                if (!shouldShowPageSwitcher(context)) {
                  showTransientPageIndicator(context, nextPage);
                }
                _loadPage(nextPage);
              } else if (delta < 0 && _page > 1) {
                final prevPage = _page - 1;
                if (!shouldShowPageSwitcher(context)) {
                  showTransientPageIndicator(context, prevPage);
                }
                _loadPage(prevPage);
              }
            },
            child: ListingStateBody(
            isLoading: _isLoading,
            isEmpty: _versions.isEmpty,
            error: _error,
            emptyLabel: 'No revision history found for this artist.',
            onRetry: () => _loadPage(_page),
            child: ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: _versions.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final version = _versions[index];
                final older = index + 1 < _versions.length
                    ? _versions[index + 1]
                    : null;
                final diff = _diffUrls(version, older);
                final isReverting = _revertingVersionId == version.id;
                final isLatest = index == 0 && _page == 1;

                return Card(
                  key: ValueKey('artist_version_card_${version.id}'),
                  elevation: 0,
                  margin: EdgeInsets.zero,
                  color: colors.surfaceContainerLow,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: double.infinity,
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              AppStatusPill(
                                label: isLatest
                                    ? 'v#${version.id} · Latest'
                                    : 'v#${version.id}',
                                tone: isLatest
                                    ? AppStatusTone.primary
                                    : AppStatusTone.neutral,
                              ),
                              Text(
                                version.displayUpdater,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (version.updatedAt != null)
                                Text(
                                  _formatTimestamp(version.updatedAt!),
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            if (older != null && version.name != older.name)
                              AppStatusPill(
                                icon: Icons.drive_file_rename_outline_rounded,
                                label: '${older.name} → ${version.name}',
                                tone: AppStatusTone.secondary,
                              ),
                            if (older != null &&
                                version.groupName != older.groupName)
                              AppStatusPill(
                                icon: Icons.groups_outlined,
                                label:
                                    'Group: ${older.groupName.isEmpty ? 'none' : older.groupName} → ${version.groupName.isEmpty ? 'none' : version.groupName}',
                                tone: AppStatusTone.secondary,
                              ),
                            if (version.notesChanged)
                              const AppStatusPill(
                                icon: Icons.notes_rounded,
                                label: 'Notes changed',
                                tone: AppStatusTone.tertiary,
                              ),
                            if (older != null &&
                                !_sameStringList(
                                  version.otherNames,
                                  older.otherNames,
                                ))
                              const AppStatusPill(
                                icon: Icons.badge_outlined,
                                label: 'Aliases updated',
                                tone: AppStatusTone.neutral,
                              ),
                          ],
                        ),
                        if (diff.added.isNotEmpty ||
                            diff.removed.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final url in diff.added)
                                AppTagDiffChip(
                                  key: ValueKey(
                                    'artist_version_added_url_${version.id}_$url',
                                  ),
                                  label: '+ $url',
                                  tone: AppTagDiffTone.added,
                                ),
                              for (final url in diff.removed)
                                AppTagDiffChip(
                                  key: ValueKey(
                                    'artist_version_removed_url_${version.id}_$url',
                                  ),
                                  label: '- $url',
                                  tone: AppTagDiffTone.removed,
                                ),
                            ],
                          ),
                        ],
                        if (widget.canRevert) ...[
                          const SizedBox(height: 12),
                          Align(
                            alignment: Alignment.centerRight,
                            child: FilledButton.tonalIcon(
                              key: ValueKey(
                                'artist_version_revert_${version.id}',
                              ),
                              onPressed: _revertingVersionId != null
                                  ? null
                                  : () => _confirmAndRevert(version),
                              icon: isReverting
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.restore_rounded, size: 18),
                              label: const Text('Revert'),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          ),
        ),
        if ((_page > 1 || _hasNextPage) && shouldShowPageSwitcher(context))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: ListingPagerBar(
              page: _page,
              canGoPrevious: _page > 1 && !_isLoading,
              canGoNext: _hasNextPage && !_isLoading,
              onPrevious: () => _loadPage(_page - 1),
              onNext: () => _loadPage(_page + 1),
            ),
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 4. showFindArtistByUrlSheet
// ---------------------------------------------------------------------------

/// Opens an adaptive dialog / modal bottom sheet to reverse-lookup an e621
/// artist tag from any art-host URL (Twitter/X, FurAffinity, Bluesky, Pixiv,
/// etc.) using `GET /artist_urls.json?search[normalized_url_matches]=...`
/// with automatic fallback to `search[url_matches]`.
///
/// Returns the selected e621 artist tag name in 1 tap, or `null` if cancelled.
Future<String?> showFindArtistByUrlSheet({
  required BuildContext context,
  required E621ApiClient apiClient,
  required SiteAccount account,
  WikiHelpArtistApi? api,
  String? initialUrl,
}) {
  final effectiveApi = api ?? WikiHelpArtistApi(apiClient);
  return showAdaptiveModalSheet<String>(
    context: context,
    maxDialogWidth: 620,
    maxDialogHeight: 700,
    bottomSheetHeightFactor: 0.85,
    builder: (modalContext) => _FindArtistByUrlSheetBody(
      api: effectiveApi,
      account: account,
      initialUrl: initialUrl,
    ),
  );
}

class _ResolvedArtistUrlMatch {
  const _ResolvedArtistUrlMatch({
    required this.entry,
    required this.artistName,
  });

  final ArtistUrlEntry entry;
  final String artistName;
}

class _FindArtistByUrlSheetBody extends StatefulWidget {
  const _FindArtistByUrlSheetBody({
    required this.api,
    required this.account,
    this.initialUrl,
  });

  final WikiHelpArtistApi api;
  final SiteAccount account;
  final String? initialUrl;

  @override
  State<_FindArtistByUrlSheetBody> createState() =>
      _FindArtistByUrlSheetBodyState();
}

class _FindArtistByUrlSheetBodyState extends State<_FindArtistByUrlSheetBody> {
  late final TextEditingController _urlController;
  CancelToken? _cancelToken;

  List<_ResolvedArtistUrlMatch> _matches = const [];
  bool _hasSearched = false;
  bool _isSearching = false;
  bool _usedFallback = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController(text: widget.initialUrl ?? '');
    if ((widget.initialUrl ?? '').trim().isNotEmpty) {
      _search();
    }
  }

  @override
  void dispose() {
    _cancelToken?.cancel('Disposed');
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty || !mounted) return;
    _urlController.text = text;
    await _search();
  }

  Future<void> _search() async {
    final rawQuery = _urlController.text.trim();
    if (rawQuery.isEmpty) {
      setState(() => _error = 'Paste an artist profile or post URL to search.');
      return;
    }

    _cancelToken?.cancel('New search');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isSearching = true;
      _hasSearched = true;
      _usedFallback = false;
      _error = null;
    });

    try {
      var entries = await widget.api.searchArtistUrls(
        account: widget.account,
        normalizedUrlMatches: rawQuery,
        limit: 40,
        cancelToken: token,
      );
      var usedFallback = false;
      if (entries.isEmpty && !token.isCancelled) {
        usedFallback = true;
        entries = await widget.api.searchArtistUrls(
          account: widget.account,
          urlMatches: rawQuery,
          limit: 40,
          cancelToken: token,
        );
      }
      if (!mounted || token.isCancelled) return;

      // Resolve any artist IDs that did not include an embedded artist name.
      final missingIds = <int>{
        for (final e in entries)
          if ((e.artistName == null || e.artistName!.isEmpty) && e.artistId > 0)
            e.artistId,
      };
      final resolvedNames = <int, String>{};
      if (missingIds.isNotEmpty) {
        try {
          final artists = await widget.api.fetchArtistsByIds(
            account: widget.account,
            ids: missingIds.toList(),
            cancelToken: token,
          );
          for (final a in artists) {
            if (a.id > 0 && a.name.isNotEmpty) {
              resolvedNames[a.id] = a.name;
            }
          }
        } catch (_) {
          // Non-fatal; fallback to showing artist ID if lookup fails.
        }
      }
      if (!mounted || token.isCancelled) return;

      final deduplicated = <_ResolvedArtistUrlMatch>[];
      final seenArtists = <String>{};
      for (final entry in entries) {
        final name = (entry.artistName != null && entry.artistName!.isNotEmpty)
            ? entry.artistName!
            : (resolvedNames[entry.artistId] ?? '');
        if (name.isEmpty) continue;
        final key = '${name.toLowerCase()}|${entry.url}';
        if (seenArtists.add(key)) {
          deduplicated.add(
            _ResolvedArtistUrlMatch(entry: entry, artistName: name),
          );
        }
      }

      setState(() {
        _matches = deduplicated;
        _usedFallback = usedFallback;
        _isSearching = false;
      });
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = error.message;
        _isSearching = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = '$error';
        _isSearching = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final artistColor = tagCategoryColor(
      PostTagCategory.artist,
      theme.brightness,
    );

    return Column(
      key: const ValueKey('find_artist_by_url_sheet'),
      children: [
        ExpressiveHeaderBar(
          icon: Icons.manage_search_rounded,
          title: 'Find Artist by URL',
          subtitle: 'Twitter/X, FurAffinity, Bluesky, Pixiv, Weasyl, InkBunny…',
          trailing: [
            IconButton(
              tooltip: 'Close',
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close_rounded),
            ),
          ],
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('find_artist_url_input'),
                  controller: _urlController,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _search(),
                  decoration: InputDecoration(
                    hintText: 'Paste profile or artwork URL…',
                    prefixIcon: const Icon(Icons.link_rounded),
                    suffixIcon: IconButton(
                      tooltip: 'Paste from clipboard',
                      icon: const Icon(Icons.content_paste_rounded),
                      onPressed: _pasteFromClipboard,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: const ValueKey('find_artist_url_search_button'),
                onPressed: _isSearching ? null : _search,
                child: const Text('Find'),
              ),
            ],
          ),
        ),
        if (_isSearching) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: !_hasSearched
              ? const Center(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.all(24),
                    child: ExpressiveEmptyState(
                      icon: Icons.travel_explore_rounded,
                      title: 'Find artist by URL',
                      subtitle:
                          'Paste any artist profile or submission link to find '
                          'their e621 artist tag in one tap.',
                    ),
                  ),
                )
              : ListingStateBody(
                  isLoading: _isSearching && _matches.isEmpty,
                  isEmpty: _matches.isEmpty,
                  error: _error,
                  emptyLabel: 'No matching e621 artist found for that URL.',
                  onRetry: _search,
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                    itemCount: _matches.length + (_usedFallback ? 1 : 0),
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      if (_usedFallback && index == 0) {
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            'Matched via raw URL search fallback.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        );
                      }
                      final match = _matches[_usedFallback ? index - 1 : index];
                      return Card(
                        key: ValueKey(
                          'find_artist_result_${match.artistName}',
                        ),
                        elevation: 0,
                        margin: EdgeInsets.zero,
                        color: colors.surfaceContainerLow,
                        clipBehavior: Clip.antiAlias,
                        child: ListTile(
                          onTap: () =>
                              Navigator.of(context).pop(match.artistName),
                          leading: Icon(
                            match.entry.isActive
                                ? Icons.palette_outlined
                                : Icons.link_off_rounded,
                            color: match.entry.isActive
                                ? artistColor
                                : colors.error,
                          ),
                          title: Text(
                            match.artistName.replaceAll('_', ' '),
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: artistColor,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                match.artistName,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  fontFamily: 'monospace',
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                              Text(
                                match.entry.url,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  decoration: match.entry.isActive
                                      ? null
                                      : TextDecoration.lineThrough,
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                          trailing: const Icon(
                            Icons.check_circle_outline_rounded,
                          ),
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }
}

bool _sameStringList(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

String _formatTimestamp(DateTime date) {
  final local = date.toLocal();
  final y = local.year.toString().padLeft(4, '0');
  final m = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  return '$y-$m-$d $hh:$mm';
}
