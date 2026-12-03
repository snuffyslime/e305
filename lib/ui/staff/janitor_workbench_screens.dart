/// Material 3 Expressive Janitor & Approver workbench UI:
/// - [PostReplacementsQueueScreen]
/// - [AppealsModerationScreen]
/// - [PostDisapprovalsStrip]
/// - [showAdvancedPostStaffActionsSheet]
library;

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/accounts/site_account.dart';
import '../../data/accounts/user_permissions.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/cache/image_cache_service.dart';
import '../../data/posts/post_detail.dart';
import '../../data/posts/post_view_cache.dart';
import '../../data/security/network_security.dart';
import '../../data/staff/staff_moderation_api.dart';
import '../listings/listing_scaffold_widgets.dart';
import '../widgets/cached_post_image.dart';
import '../widgets/dtext_view.dart';
import '../widgets/expressive_ui.dart';

// ---------------------------------------------------------------------------
// 1. Post Replacements Queue Screen
// ---------------------------------------------------------------------------

/// Staff moderation queue for `GET /post_replacements.json`.
///
/// Supports filtering by status (`pending`, `approved`, `rejected`, `promoted`),
/// inspecting before/after metadata & thumbnails, and executing one-tap
/// **Approve**, **Reject**, **Promote**, **Toggle Penalty**, **Transfer**, and
/// Admin-only **Delete** actions.
class PostReplacementsQueueScreen extends StatefulWidget {
  const PostReplacementsQueueScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.permissions = const UserPermissions.anonymous(),
    this.permissionsController,
    this.imageCacheService,
    this.embedded = false,
    this.onOpenAccountSwitcher,
    this.onOpenPostId,
    this.onOpenUserName,
    this.onOpenUrl,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final UserPermissions permissions;
  final UserPermissionsController? permissionsController;
  final ImageCacheService? imageCacheService;
  final bool embedded;
  final VoidCallback? onOpenAccountSwitcher;
  final void Function(int postId)? onOpenPostId;
  final void Function(String userName)? onOpenUserName;
  final Future<bool> Function(Uri uri)? onOpenUrl;

  @override
  State<PostReplacementsQueueScreen> createState() =>
      _PostReplacementsQueueScreenState();
}

class _PostReplacementsQueueScreenState
    extends State<PostReplacementsQueueScreen>
    with AppScrollToTopStateMixin {
  CancelToken? _cancelToken;

  List<PostReplacementItem> _items = const [];
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  bool _hasNextPage = false;
  String? _selectedStatus = 'pending';
  final Set<int> _busyIds = <int>{};
  String? _lastAccountKey;

  static const int _pageSize = 30;

  StaffModerationApi get _api => StaffModerationApi(widget.apiClient);

  UserPermissions get _effectivePermissions =>
      widget.permissionsController?.permissions ?? widget.permissions;

  @override
  void initState() {
    super.initState();
    _lastAccountKey = _accountSignature(widget.accountRepository);
    widget.accountRepository.addListener(_handleAccountChanged);
    widget.permissionsController?.addListener(_handlePermissionsChanged);
    _loadPage(1);
  }

  @override
  void didUpdateWidget(covariant PostReplacementsQueueScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accountRepository != widget.accountRepository) {
      oldWidget.accountRepository.removeListener(_handleAccountChanged);
      widget.accountRepository.addListener(_handleAccountChanged);
      _handleAccountChanged();
    }
    if (oldWidget.permissionsController != widget.permissionsController) {
      oldWidget.permissionsController?.removeListener(
        _handlePermissionsChanged,
      );
      widget.permissionsController?.addListener(_handlePermissionsChanged);
    }
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_handleAccountChanged);
    widget.permissionsController?.removeListener(_handlePermissionsChanged);
    _cancelToken?.cancel('Disposed');
    super.dispose();
  }

  void _handlePermissionsChanged() {
    if (mounted) setState(() {});
  }

  void _handleAccountChanged() {
    final nextKey = _accountSignature(widget.accountRepository);
    if (nextKey == _lastAccountKey) return;
    _lastAccountKey = nextKey;
    _loadPage(1);
  }

  Future<void> _loadPage(int page) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) {
      if (mounted) {
        setState(() {
          _items = const [];
          _isLoading = false;
          _error = null;
          _hasNextPage = false;
        });
      }
      return;
    }

    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isLoading = true;
      _error = null;
      _page = page;
    });

    try {
      final results = await _api.fetchPostReplacements(
        account: account,
        status: _selectedStatus,
        page: page,
        limit: _pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _items = results;
        _hasNextPage = results.length >= _pageSize;
        _isLoading = false;
      });
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = _formatJanitorError(error, requiredRole: 'Janitor / Approver');
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = _formatJanitorError(error, requiredRole: 'Janitor / Approver');
        _isLoading = false;
      });
    }
  }

  void _selectStatus(String? status) {
    if (_selectedStatus == status) return;
    setState(() => _selectedStatus = status);
    _loadPage(1);
  }

  Future<void> _runMutation(
    int replacementId,
    Future<void> Function(SiteAccount account) action, {
    required String successMessage,
  }) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    if (_busyIds.contains(replacementId)) return;

    setState(() => _busyIds.add(replacementId));
    try {
      await action(account);
      if (!mounted) return;
      _showSnack(context, successMessage);
      await _loadPage(_page);
    } on ApiException catch (error) {
      if (!mounted) return;
      _showSnack(
        context,
        _formatJanitorError(error, requiredRole: 'Janitor / Approver'),
        isError: true,
      );
    } catch (error) {
      if (!mounted) return;
      _showSnack(
        context,
        _formatJanitorError(error, requiredRole: 'Janitor / Approver'),
        isError: true,
      );
    } finally {
      if (mounted) {
        setState(() => _busyIds.remove(replacementId));
      }
    }
  }

  Future<void> _handleTransfer(PostReplacementItem item) async {
    final targetPostId = await _showTransferReplacementDialog(context, item);
    if (targetPostId == null || !mounted) return;
    await _runMutation(
      item.id,
      (account) => _api.transferReplacement(
        account: account,
        replacementId: item.id,
        newPostId: targetPostId,
      ),
      successMessage:
          'Replacement #${item.id} transferred to Post #$targetPostId.',
    );
  }

  Future<void> _handleDelete(PostReplacementItem item) async {
    final confirmed = await confirmExpressiveActionDialog(
      context: context,
      title: 'Delete replacement?',
      message:
          'Permanently delete replacement #${item.id} for Post #${item.postId}? This cannot be undone.',
      confirmLabel: 'Delete',
      icon: Icons.delete_forever_outlined,
      isDestructive: true,
      confirmKey: const ValueKey('replacement_delete_confirm_button'),
    );
    if (!confirmed || !mounted) return;
    await _runMutation(
      item.id,
      (account) =>
          _api.deleteReplacement(account: account, replacementId: item.id),
      successMessage: 'Replacement #${item.id} deleted.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final permissions = _effectivePermissions;
    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: false,
      hasTopRow: true,
    );

    return Scaffold(
      key: const ValueKey('post_replacements_queue_screen'),
      appBar: AppBar(
        automaticallyImplyLeading: !widget.embedded,
        title: const Text('Post Replacements Queue'),
      ),
      body: ListingSignInGate(
        accountRepository: widget.accountRepository,
        sectionTitle: 'Post Replacements',
        description: 'Sign in with a staff account to review and moderate post replacements.',
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
        signedInChild: Column(
          children: [
            ListingTopFilterBar(
              child: ListingFilterChipStrip<String?>(
                selectedValue: _selectedStatus,
                onSelected: _selectStatus,
                onReselected: (_) => scrollToTop(),
                options: [
                  for (final status in kPostReplacementStatuses)
                    ListingFilterOption<String?>(
                      value: status,
                      label: _capitalize(status),
                      chipKey: ValueKey('replacement_status_$status'),
                    ),
                  const ListingFilterOption<String?>(
                    value: null,
                    label: 'All',
                    chipKey: ValueKey('replacement_status_all'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Stack(
                children: [
                  ListingStateBody(
                    isLoading: _isLoading,
                    isEmpty: _items.isEmpty,
                    error: _error,
                    emptyLabel: _selectedStatus != null
                        ? 'No $_selectedStatus replacements found.'
                        : 'No post replacements found.',
                    onRetry: () => _loadPage(_page),
                    child: RefreshIndicator(
                      onRefresh: () => _loadPage(_page),
                      child: ListView.separated(
                        controller: primaryScrollController,
                        padding: EdgeInsets.fromLTRB(
                          12,
                          12,
                          12,
                          bottomClearance,
                        ),
                        itemCount: _items.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final item = _items[index];
                          return _ReplacementCard(
                            item: item,
                            permissions: permissions,
                            isBusy: _busyIds.contains(item.id),
                            imageCacheService: widget.imageCacheService,
                            onOpenPostId: widget.onOpenPostId,
                            onOpenUserName: widget.onOpenUserName,
                            onOpenUrl: widget.onOpenUrl,
                            onApprove: () => _runMutation(
                              item.id,
                              (account) => _api.approveReplacement(
                                account: account,
                                replacementId: item.id,
                              ),
                              successMessage:
                                  'Approved replacement #${item.id}.',
                            ),
                            onReject: () => _runMutation(
                              item.id,
                              (account) => _api.rejectReplacement(
                                account: account,
                                replacementId: item.id,
                              ),
                              successMessage:
                                  'Rejected replacement #${item.id}.',
                            ),
                            onPromote: () => _runMutation(
                              item.id,
                              (account) => _api.promoteReplacement(
                                account: account,
                                replacementId: item.id,
                              ),
                              successMessage:
                                  'Promoted replacement #${item.id} to a new post.',
                            ),
                            onTogglePenalty: () => _runMutation(
                              item.id,
                              (account) => _api.toggleReplacementPenalty(
                                account: account,
                                replacementId: item.id,
                              ),
                              successMessage: item.penalized
                                  ? 'Removed penalty on replacement #${item.id}.'
                                  : 'Applied penalty on replacement #${item.id}.',
                            ),
                            onTransfer: () => _handleTransfer(item),
                            onDelete: () => _handleDelete(item),
                          );
                        },
                      ),
                    ),
                  ),
                  Positioned(
                    left: shouldDockFloatingActionsTopRight(context) ? null : 0,
                    right: 0,
                    top: shouldDockFloatingActionsTopRight(context) ? 0 : null,
                    bottom: shouldDockFloatingActionsTopRight(context)
                        ? null
                        : 0,
                    child: ListingFloatingBottomActions(
                      pager: (_page > 1 || _hasNextPage)
                          ? ListingPagerBar(
                              page: _page,
                              canGoPrevious: _page > 1 && !_isLoading,
                              canGoNext: _hasNextPage && !_isLoading,
                              isLoading: _isLoading,
                              onPrevious: () => _loadPage(_page - 1),
                              onNext: () => _loadPage(_page + 1),
                              onJumpToPage: _loadPage,
                            )
                          : null,
                      actions: [
                        IconButton(
                          tooltip: 'Refresh',
                          onPressed: _isLoading ? null : () => _loadPage(_page),
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReplacementCard extends StatelessWidget {
  const _ReplacementCard({
    required this.item,
    required this.permissions,
    required this.isBusy,
    this.imageCacheService,
    this.onOpenPostId,
    this.onOpenUserName,
    this.onOpenUrl,
    required this.onApprove,
    required this.onReject,
    required this.onPromote,
    required this.onTogglePenalty,
    required this.onTransfer,
    required this.onDelete,
  });

  final PostReplacementItem item;
  final UserPermissions permissions;
  final bool isBusy;
  final ImageCacheService? imageCacheService;
  final void Function(int postId)? onOpenPostId;
  final void Function(String userName)? onOpenUserName;
  final Future<bool> Function(Uri uri)? onOpenUrl;
  final VoidCallback onApprove;
  final VoidCallback onReject;
  final VoidCallback onPromote;
  final VoidCallback onTogglePenalty;
  final VoidCallback onTransfer;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final statusTone = _replacementStatusTone(item.status);
    final canApprove = permissions.canApprovePosts;
    final isAdmin = permissions.isAdmin;

    final beforePane = _ReplacementComparePane(
      label: 'Before (Current)',
      thumbnailUrl: item.originalPreviewUrl,
      dimensions: item.originalDimensionsLabel,
      fileExt: item.originalFileExt?.toUpperCase() ?? '—',
      fileSize: item.originalFileSize != null
          ? formatFileSize(item.originalFileSize!)
          : '—',
      imageCacheService: imageCacheService,
    );
    final afterPane = _ReplacementComparePane(
      label: 'After (Replacement)',
      thumbnailUrl: item.previewUrl ?? item.replacementUrl,
      dimensions: item.dimensionsLabel,
      fileExt: item.fileExt.isNotEmpty ? item.fileExt.toUpperCase() : '—',
      fileSize: item.fileSize > 0 ? formatFileSize(item.fileSize) : '—',
      highlight: true,
      imageCacheService: imageCacheService,
    );

    return Card(
      key: ValueKey('replacement_card_${item.id}'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        'Replacement #${item.id}',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      AppStatusPill(
                        label: _capitalize(item.status),
                        tone: statusTone,
                      ),
                      if (item.penalized)
                        AppStatusPill(
                          key: ValueKey(
                            'replacement_penalized_badge_${item.id}',
                          ),
                          label: 'Penalized',
                          tone: AppStatusTone.error,
                        ),
                    ],
                  ),
                ),
                if (item.createdAt != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    _formatDateShort(item.createdAt!),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ActionChip(
                  key: ValueKey('replacement_post_chip_${item.id}'),
                  avatar: const Icon(Icons.image_outlined, size: 16),
                  label: Text('Post #${item.postId}'),
                  onPressed: onOpenPostId != null && item.postId > 0
                      ? () => onOpenPostId!(item.postId)
                      : null,
                ),
                if (onOpenUserName != null &&
                    (item.creatorName?.trim().isNotEmpty == true ||
                        item.creatorId > 0))
                  ActionChip(
                    key: ValueKey('replacement_creator_${item.id}'),
                    avatar: const Icon(Icons.person_outline_rounded, size: 16),
                    label: Text('By ${item.displayCreator}'),
                    onPressed: () => onOpenUserName!(
                      item.creatorName?.trim().isNotEmpty == true
                          ? item.creatorName!.trim()
                          : '${item.creatorId}',
                    ),
                  )
                else
                  AppMetaPill(
                    icon: Icons.person_outline_rounded,
                    label: 'By ${item.displayCreator}',
                  ),
                if (item.md5.isNotEmpty)
                  AppMetaPill(
                    icon: Icons.tag_rounded,
                    label:
                        'MD5 ${item.md5.length > 8 ? item.md5.substring(0, 8) : item.md5}',
                  ),
              ],
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                final textScale =
                    MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
                if (constraints.maxWidth < 340 || textScale >= 1.6) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      beforePane,
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Center(
                          child: Icon(
                            Icons.arrow_downward_rounded,
                            size: 20,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                      afterPane,
                    ],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: beforePane),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 32,
                      ),
                      child: Icon(
                        Icons.arrow_forward_rounded,
                        size: 20,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    Expanded(child: afterPane),
                  ],
                );
              },
            ),
            if (item.reason.trim().isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                'Reason: ${item.reason.trim()}',
                style: theme.textTheme.bodyMedium,
              ),
            ],
            if (item.source.trim().isNotEmpty) ...[
              const SizedBox(height: 4),
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () async {
                    final uri = NetworkSecurity.parseLaunchableHttpUrl(
                      item.source,
                    );
                    if (uri == null) return;
                    if (onOpenUrl != null) {
                      await onOpenUrl!(uri);
                    } else {
                      await launchUrl(
                        uri,
                        mode: LaunchMode.externalApplication,
                      );
                    }
                  },
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Source: ${item.source.trim()}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.primary,
                      ),
                    ),
                  ),
                ),
              ),
            ],
            if (canApprove || isAdmin) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (canApprove && item.isPending) ...[
                    FilledButton.icon(
                      key: ValueKey('replacement_approve_${item.id}'),
                      onPressed: isBusy ? null : onApprove,
                      icon: const Icon(Icons.check_rounded, size: 18),
                      label: const Text('Approve'),
                    ),
                    FilledButton.tonalIcon(
                      key: ValueKey('replacement_reject_${item.id}'),
                      style: FilledButton.styleFrom(
                        backgroundColor: colors.errorContainer,
                        foregroundColor: colors.onErrorContainer,
                      ),
                      onPressed: isBusy ? null : onReject,
                      icon: const Icon(Icons.close_rounded, size: 18),
                      label: const Text('Reject'),
                    ),
                    OutlinedButton.icon(
                      key: ValueKey('replacement_promote_${item.id}'),
                      onPressed: isBusy ? null : onPromote,
                      icon: const Icon(Icons.publish_rounded, size: 18),
                      label: const Text('Promote'),
                    ),
                    OutlinedButton.icon(
                      key: ValueKey('replacement_transfer_${item.id}'),
                      onPressed: isBusy ? null : onTransfer,
                      icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                      label: const Text('Transfer'),
                    ),
                  ],
                  if (canApprove)
                    OutlinedButton.icon(
                      key: ValueKey('replacement_penalty_${item.id}'),
                      onPressed: isBusy ? null : onTogglePenalty,
                      icon: Icon(
                        item.penalized
                            ? Icons.gpp_good_outlined
                            : Icons.gpp_maybe_outlined,
                        size: 18,
                      ),
                      label: Text(
                        item.penalized ? 'Unpenalize' : 'Toggle Penalty',
                      ),
                    ),
                  if (isAdmin)
                    TextButton.icon(
                      key: ValueKey('replacement_delete_${item.id}'),
                      style: TextButton.styleFrom(
                        foregroundColor: colors.error,
                      ),
                      onPressed: isBusy ? null : onDelete,
                      icon: const Icon(Icons.delete_forever_outlined, size: 18),
                      label: const Text('Delete'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ReplacementComparePane extends StatelessWidget {
  const _ReplacementComparePane({
    required this.label,
    required this.thumbnailUrl,
    required this.dimensions,
    required this.fileExt,
    required this.fileSize,
    this.highlight = false,
    this.imageCacheService,
  });

  final String label;
  final String? thumbnailUrl;
  final String dimensions;
  final String fileExt;
  final String fileSize;
  final bool highlight;
  final ImageCacheService? imageCacheService;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasThumb = thumbnailUrl != null && thumbnailUrl!.trim().isNotEmpty;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: highlight
            ? colors.primaryContainer.withValues(alpha: 0.25)
            : colors.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: highlight
              ? colors.primary.withValues(alpha: 0.35)
              : colors.outlineVariant.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: highlight ? colors.primary : colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              height: 84,
              width: double.infinity,
              child: hasThumb
                  ? CachedPostImage(
                      url: thumbnailUrl!.trim(),
                      fit: BoxFit.cover,
                      cacheService: imageCacheService,
                      errorBuilder: (_, _, _) => Container(
                        color: colors.surfaceContainerHigh,
                        alignment: Alignment.center,
                        child: Icon(
                          Icons.broken_image_outlined,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    )
                  : Container(
                      color: colors.surfaceContainerHigh,
                      alignment: Alignment.center,
                      child: Icon(
                        Icons.image_outlined,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '$dimensions · $fileExt',
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          Text(
            fileSize,
            style: theme.textTheme.labelSmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

Future<int?> _showTransferReplacementDialog(
  BuildContext context,
  PostReplacementItem item,
) {
  return showDialog<int>(
    context: context,
    builder: (_) => _TransferReplacementDialog(item: item),
  );
}

class _TransferReplacementDialog extends StatefulWidget {
  const _TransferReplacementDialog({required this.item});

  final PostReplacementItem item;

  @override
  State<_TransferReplacementDialog> createState() =>
      _TransferReplacementDialogState();
}

class _TransferReplacementDialogState
    extends State<_TransferReplacementDialog> {
  final TextEditingController _controller = TextEditingController();
  String? _validationError;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ExpressiveDialog(
      key: const ValueKey('replacement_transfer_dialog'),
      icon: Icons.swap_horiz_rounded,
      title: 'Transfer Replacement #${widget.item.id}',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Move this replacement from Post #${widget.item.postId} to another post ID.',
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('replacement_transfer_post_id_field'),
            controller: _controller,
            keyboardType: TextInputType.number,
            autofocus: true,
            decoration: InputDecoration(
              labelText: 'New Post ID',
              hintText: 'e.g. 54321',
              errorText: _validationError,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('replacement_transfer_submit_button'),
          onPressed: () {
            final parsed = int.tryParse(_controller.text.trim());
            if (parsed == null || parsed <= 0) {
              setState(() => _validationError = 'Enter a valid post ID.');
              return;
            }
            Navigator.of(context).pop(parsed);
          },
          child: const Text('Transfer'),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 2. Appeals Moderation Screen
// ---------------------------------------------------------------------------

enum _AppealsFilterMode { unclaimed, mine, all }

/// Janitor+ moderation workbench for `GET /appeals.json`.
///
/// Features `Unclaimed` / `Mine` / `All` filter chips, one-tap **Claim /
/// Unclaim**, and a **Resolve** dialog (`approved` / `partial`, DText response,
/// and `send_update_dmail` toggle).
class AppealsModerationScreen extends StatefulWidget {
  const AppealsModerationScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.permissions = const UserPermissions.anonymous(),
    this.permissionsController,
    this.embedded = false,
    this.onOpenAccountSwitcher,
    this.onOpenPostId,
    this.onOpenUserName,
    this.onOpenTagSearch,
    this.onOpenWiki,
    this.onOpenUrl,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final UserPermissions permissions;
  final UserPermissionsController? permissionsController;
  final bool embedded;
  final VoidCallback? onOpenAccountSwitcher;
  final void Function(int postId)? onOpenPostId;
  final void Function(String userName)? onOpenUserName;
  final void Function(String query)? onOpenTagSearch;
  final void Function(String title)? onOpenWiki;
  final Future<bool> Function(Uri uri)? onOpenUrl;

  @override
  State<AppealsModerationScreen> createState() =>
      _AppealsModerationScreenState();
}

class _AppealsModerationScreenState extends State<AppealsModerationScreen>
    with AppScrollToTopStateMixin {
  CancelToken? _cancelToken;

  List<PostAppealItem> _appeals = const [];
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  bool _hasNextPage = false;
  _AppealsFilterMode _filterMode = _AppealsFilterMode.unclaimed;
  final Set<int> _busyIds = <int>{};
  String? _lastAccountKey;

  static const int _pageSize = 40;

  StaffModerationApi get _api => StaffModerationApi(widget.apiClient);

  UserPermissions get _effectivePermissions =>
      widget.permissionsController?.permissions ?? widget.permissions;

  @override
  void initState() {
    super.initState();
    _lastAccountKey = _accountSignature(widget.accountRepository);
    widget.accountRepository.addListener(_handleAccountChanged);
    widget.permissionsController?.addListener(_handlePermissionsChanged);
    _loadPage(1);
  }

  @override
  void didUpdateWidget(covariant AppealsModerationScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accountRepository != widget.accountRepository) {
      oldWidget.accountRepository.removeListener(_handleAccountChanged);
      widget.accountRepository.addListener(_handleAccountChanged);
      _handleAccountChanged();
    }
    if (oldWidget.permissionsController != widget.permissionsController) {
      oldWidget.permissionsController?.removeListener(
        _handlePermissionsChanged,
      );
      widget.permissionsController?.addListener(_handlePermissionsChanged);
    }
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_handleAccountChanged);
    widget.permissionsController?.removeListener(_handlePermissionsChanged);
    _cancelToken?.cancel('Disposed');
    super.dispose();
  }

  void _handlePermissionsChanged() {
    if (mounted) setState(() {});
  }

  void _handleAccountChanged() {
    final nextKey = _accountSignature(widget.accountRepository);
    if (nextKey == _lastAccountKey) return;
    _lastAccountKey = nextKey;
    _loadPage(1);
  }

  Future<void> _loadPage(int page) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) {
      if (mounted) {
        setState(() {
          _appeals = const [];
          _isLoading = false;
          _error = null;
          _hasNextPage = false;
        });
      }
      return;
    }

    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isLoading = true;
      _error = null;
      _page = page;
    });

    final perms = _effectivePermissions;
    try {
      final fetched = await _api.fetchAppeals(
        account: account,
        status: _filterMode == _AppealsFilterMode.unclaimed ? 'pending' : null,
        claimantName: _filterMode == _AppealsFilterMode.mine
            ? account.username
            : null,
        claimantId:
            _filterMode == _AppealsFilterMode.mine &&
                (account.username == null || account.username!.trim().isEmpty)
            ? perms.userId
            : null,
        page: page,
        limit: _pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      final filtered = switch (_filterMode) {
        _AppealsFilterMode.unclaimed =>
          fetched.where((a) => !a.isClaimed).toList(growable: false),
        _AppealsFilterMode.mine => fetched,
        _AppealsFilterMode.all => fetched,
      };
      setState(() {
        _appeals = filtered;
        _hasNextPage = fetched.length >= _pageSize;
        _isLoading = false;
      });
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = _formatJanitorError(error, requiredRole: 'Janitor / Approver');
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = _formatJanitorError(error, requiredRole: 'Janitor / Approver');
        _isLoading = false;
      });
    }
  }

  void _selectFilter(_AppealsFilterMode mode) {
    if (_filterMode == mode) return;
    setState(() => _filterMode = mode);
    _loadPage(1);
  }

  Future<void> _runMutation(
    int appealId,
    Future<void> Function(SiteAccount account) action, {
    required String successMessage,
  }) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    if (_busyIds.contains(appealId)) return;

    setState(() => _busyIds.add(appealId));
    try {
      await action(account);
      if (!mounted) return;
      _showSnack(context, successMessage);
      await _loadPage(_page);
    } on ApiException catch (error) {
      if (!mounted) return;
      _showSnack(
        context,
        _formatJanitorError(error, requiredRole: 'Janitor / Approver'),
        isError: true,
      );
    } catch (error) {
      if (!mounted) return;
      _showSnack(
        context,
        _formatJanitorError(error, requiredRole: 'Janitor / Approver'),
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _busyIds.remove(appealId));
    }
  }

  Future<void> _handleResolve(PostAppealItem appeal) async {
    final result = await _showResolveAppealDialog(context, appeal);
    if (result == null || !mounted) return;
    await _runMutation(
      appeal.id,
      (account) => _api.updateAppeal(
        account: account,
        appealId: appeal.id,
        status: result.status,
        response: result.response,
        sendUpdateDmail: result.sendUpdateDmail,
      ),
      successMessage: 'Appeal #${appeal.id} resolved (${result.status}).',
    );
  }

  Future<void> _openUrl(Uri uri) async {
    if (widget.onOpenUrl != null) {
      await widget.onOpenUrl!(uri);
      return;
    }
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final permissions = _effectivePermissions;
    final baseHost =
        widget.accountRepository.activeAccount?.host ?? 'https://e926.net';
    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: false,
      hasTopRow: true,
    );

    return Scaffold(
      key: const ValueKey('appeals_moderation_screen'),
      appBar: AppBar(
        automaticallyImplyLeading: !widget.embedded,
        title: const Text('Appeals Moderation'),
      ),
      body: ListingSignInGate(
        accountRepository: widget.accountRepository,
        sectionTitle: 'Appeals Moderation',
        description: 'Sign in with a Janitor+ account to claim and resolve post flag appeals.',
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
        signedInChild: Column(
          children: [
            ListingTopFilterBar(
              child: ListingFilterChipStrip<_AppealsFilterMode>(
                selectedValue: _filterMode,
                onSelected: _selectFilter,
                onReselected: (_) => scrollToTop(),
                options: const [
                  ListingFilterOption(
                    value: _AppealsFilterMode.unclaimed,
                    label: 'Unclaimed',
                    chipKey: ValueKey('appeals_filter_unclaimed'),
                  ),
                  ListingFilterOption(
                    value: _AppealsFilterMode.mine,
                    label: 'Mine',
                    chipKey: ValueKey('appeals_filter_mine'),
                  ),
                  ListingFilterOption(
                    value: _AppealsFilterMode.all,
                    label: 'All',
                    chipKey: ValueKey('appeals_filter_all'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Stack(
                children: [
                  ListingStateBody(
                    isLoading: _isLoading,
                    isEmpty: _appeals.isEmpty,
                    error: _error,
                    emptyLabel: switch (_filterMode) {
                      _AppealsFilterMode.unclaimed => 'No unclaimed appeals.',
                      _AppealsFilterMode.mine => 'No appeals claimed by you.',
                      _AppealsFilterMode.all => 'No appeals found.',
                    },
                    onRetry: () => _loadPage(_page),
                    child: RefreshIndicator(
                      onRefresh: () => _loadPage(_page),
                      child: ListView.separated(
                        controller: primaryScrollController,
                        padding: EdgeInsets.fromLTRB(
                          12,
                          12,
                          12,
                          bottomClearance,
                        ),
                        itemCount: _appeals.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final appeal = _appeals[index];
                          return _AppealCard(
                            appeal: appeal,
                            baseHost: baseHost,
                            canModerate: permissions.isJanitorPlus,
                            isBusy: _busyIds.contains(appeal.id),
                            onClaim: () => _runMutation(
                              appeal.id,
                              (account) => _api.claimAppeal(
                                account: account,
                                appealId: appeal.id,
                              ),
                              successMessage: 'Claimed appeal #${appeal.id}.',
                            ),
                            onUnclaim: () => _runMutation(
                              appeal.id,
                              (account) => _api.unclaimAppeal(
                                account: account,
                                appealId: appeal.id,
                              ),
                              successMessage: 'Unclaimed appeal #${appeal.id}.',
                            ),
                            onResolve: () => _handleResolve(appeal),
                            onOpenPostId: widget.onOpenPostId,
                            onOpenUserName: widget.onOpenUserName,
                            onOpenTagSearch: widget.onOpenTagSearch,
                            onOpenWiki: widget.onOpenWiki,
                            onOpenUrl: _openUrl,
                          );
                        },
                      ),
                    ),
                  ),
                  Positioned(
                    left: shouldDockFloatingActionsTopRight(context) ? null : 0,
                    right: 0,
                    top: shouldDockFloatingActionsTopRight(context) ? 0 : null,
                    bottom: shouldDockFloatingActionsTopRight(context)
                        ? null
                        : 0,
                    child: ListingFloatingBottomActions(
                      pager: (_page > 1 || _hasNextPage)
                          ? ListingPagerBar(
                              page: _page,
                              canGoPrevious: _page > 1 && !_isLoading,
                              canGoNext: _hasNextPage && !_isLoading,
                              isLoading: _isLoading,
                              onPrevious: () => _loadPage(_page - 1),
                              onNext: () => _loadPage(_page + 1),
                              onJumpToPage: _loadPage,
                            )
                          : null,
                      actions: [
                        IconButton(
                          tooltip: 'Refresh',
                          onPressed: _isLoading ? null : () => _loadPage(_page),
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AppealCard extends StatelessWidget {
  const _AppealCard({
    required this.appeal,
    required this.baseHost,
    required this.canModerate,
    required this.isBusy,
    required this.onClaim,
    required this.onUnclaim,
    required this.onResolve,
    this.onOpenPostId,
    this.onOpenUserName,
    this.onOpenTagSearch,
    this.onOpenWiki,
    required this.onOpenUrl,
  });

  final PostAppealItem appeal;
  final String baseHost;
  final bool canModerate;
  final bool isBusy;
  final VoidCallback onClaim;
  final VoidCallback onUnclaim;
  final VoidCallback onResolve;
  final void Function(int postId)? onOpenPostId;
  final void Function(String userName)? onOpenUserName;
  final void Function(String query)? onOpenTagSearch;
  final void Function(String title)? onOpenWiki;
  final Future<void> Function(Uri uri) onOpenUrl;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final statusTone = _appealStatusTone(appeal.status);

    return Card(
      key: ValueKey('appeal_card_${appeal.id}'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        'Appeal #${appeal.id}',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      AppStatusPill(
                        label: _capitalize(appeal.status),
                        tone: statusTone,
                      ),
                    ],
                  ),
                ),
                if (appeal.createdAt != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    _formatDateShort(appeal.createdAt!),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (appeal.dispId.isNotEmpty)
                  ActionChip(
                    key: ValueKey('appeal_target_${appeal.id}'),
                    avatar: const Icon(Icons.flag_outlined, size: 16),
                    label: Text(
                      '${_capitalize(appeal.qtype)} #${appeal.dispId}',
                    ),
                    onPressed: appeal.dispPostId != null && onOpenPostId != null
                        ? () => onOpenPostId!(appeal.dispPostId!)
                        : null,
                  ),
                if (onOpenUserName != null &&
                    (appeal.creatorName?.trim().isNotEmpty == true ||
                        (appeal.creatorId != null && appeal.creatorId! > 0)))
                  ActionChip(
                    key: ValueKey('appeal_creator_${appeal.id}'),
                    avatar: const Icon(Icons.person_outline_rounded, size: 16),
                    label: Text('By ${appeal.displayCreator}'),
                    onPressed: () => onOpenUserName!(
                      appeal.creatorName?.trim().isNotEmpty == true
                          ? appeal.creatorName!.trim()
                          : '${appeal.creatorId}',
                    ),
                  )
                else
                  AppMetaPill(
                    icon: Icons.person_outline_rounded,
                    label: 'By ${appeal.displayCreator}',
                  ),
                if (appeal.isClaimed && onOpenUserName != null)
                  ActionChip(
                    key: ValueKey('appeal_claimant_${appeal.id}'),
                    avatar: const Icon(Icons.assignment_ind_rounded, size: 16),
                    label: Text('Claimed: ${appeal.displayClaimant}'),
                    onPressed: () => onOpenUserName!(
                      appeal.claimantName?.trim().isNotEmpty == true
                          ? appeal.claimantName!.trim()
                          : '${appeal.claimantId}',
                    ),
                  )
                else
                  AppMetaPill(
                    icon: appeal.isClaimed
                        ? Icons.assignment_ind_rounded
                        : Icons.assignment_outlined,
                    label: appeal.isClaimed
                        ? 'Claimed: ${appeal.displayClaimant}'
                        : 'Unclaimed',
                  ),
              ],
            ),
            if (appeal.reason.trim().isNotEmpty) ...[
              const SizedBox(height: 12),
              DTextView(
                text: appeal.reason,
                baseHost: baseHost,
                onOpenUrl: (uri) async {
                  await onOpenUrl(uri);
                  return true;
                },
                onOpenPostId: onOpenPostId,
                onOpenTagSearch: onOpenTagSearch,
                onOpenWiki: onOpenWiki,
              ),
            ],
            if (appeal.hasResponse) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colors.secondaryContainer.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Staff response',
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: colors.onSecondaryContainer,
                      ),
                    ),
                    const SizedBox(height: 4),
                    DTextView(
                      text: appeal.response,
                      baseHost: baseHost,
                      onOpenUrl: (uri) async {
                        await onOpenUrl(uri);
                        return true;
                      },
                      onOpenPostId: onOpenPostId,
                      onOpenTagSearch: onOpenTagSearch,
                      onOpenWiki: onOpenWiki,
                    ),
                  ],
                ),
              ),
            ],
            if (canModerate) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (appeal.isPending) ...[
                    if (!appeal.isClaimed)
                      FilledButton.tonalIcon(
                        key: ValueKey('appeal_claim_${appeal.id}'),
                        onPressed: isBusy ? null : onClaim,
                        icon: const Icon(
                          Icons.assignment_ind_outlined,
                          size: 18,
                        ),
                        label: const Text('Claim'),
                      )
                    else
                      OutlinedButton.icon(
                        key: ValueKey('appeal_unclaim_${appeal.id}'),
                        onPressed: isBusy ? null : onUnclaim,
                        icon: const Icon(
                          Icons.person_remove_outlined,
                          size: 18,
                        ),
                        label: const Text('Unclaim'),
                      ),
                    FilledButton.icon(
                      key: ValueKey('appeal_resolve_${appeal.id}'),
                      onPressed: isBusy ? null : onResolve,
                      icon: const Icon(Icons.gavel_rounded, size: 18),
                      label: const Text('Resolve'),
                    ),
                  ] else
                    OutlinedButton.icon(
                      key: ValueKey('appeal_resolve_${appeal.id}'),
                      onPressed: isBusy ? null : onResolve,
                      icon: const Icon(Icons.edit_note_rounded, size: 18),
                      label: const Text('Edit resolution'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ResolveAppealResult {
  const _ResolveAppealResult({
    required this.status,
    required this.response,
    required this.sendUpdateDmail,
  });

  final String status;
  final String response;
  final bool sendUpdateDmail;
}

Future<_ResolveAppealResult?> _showResolveAppealDialog(
  BuildContext context,
  PostAppealItem appeal,
) {
  return showDialog<_ResolveAppealResult>(
    context: context,
    builder: (_) => _ResolveAppealDialog(appeal: appeal),
  );
}

class _ResolveAppealDialog extends StatefulWidget {
  const _ResolveAppealDialog({required this.appeal});

  final PostAppealItem appeal;

  @override
  State<_ResolveAppealDialog> createState() => _ResolveAppealDialogState();
}

class _ResolveAppealDialogState extends State<_ResolveAppealDialog> {
  late final TextEditingController _responseController;
  late String _status;
  bool _sendDmail = true;

  @override
  void initState() {
    super.initState();
    _responseController = TextEditingController(text: widget.appeal.response);
    _status = widget.appeal.status == 'partial' ? 'partial' : 'approved';
  }

  @override
  void dispose() {
    _responseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ExpressiveDialog(
      key: const ValueKey('appeal_resolve_dialog'),
      icon: Icons.gavel_rounded,
      title: widget.appeal.isPending
          ? 'Resolve Appeal #${widget.appeal.id}'
          : 'Edit Resolution · Appeal #${widget.appeal.id}',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Resolution status',
            style: Theme.of(context).textTheme.labelMedium,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final candidate in kAppealResolveStatuses)
                ChoiceChip(
                  key: ValueKey('appeal_resolve_status_$candidate'),
                  label: Text(_capitalize(candidate)),
                  selected: _status == candidate,
                  onSelected: (_) => setState(() => _status = candidate),
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('appeal_resolve_response_field'),
            controller: _responseController,
            minLines: 3,
            maxLines: 6,
            decoration: const InputDecoration(
              labelText: 'Response (DText)',
              hintText: 'Explain the outcome for the user…',
            ),
          ),
          const SizedBox(height: 8),
          SwitchListTile.adaptive(
            key: const ValueKey('appeal_resolve_dmail_switch'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Send update DMail'),
            subtitle: const Text('Notify the user with your response.'),
            value: _sendDmail,
            onChanged: (value) => setState(() => _sendDmail = value),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('appeal_resolve_submit_button'),
          onPressed: () => Navigator.of(context).pop(
            _ResolveAppealResult(
              status: _status,
              response: _responseController.text.trim(),
              sendUpdateDmail: _sendDmail,
            ),
          ),
          child: const Text('Save Resolution'),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 3. Post Disapprovals Strip (for PostDetailsPanel Staff Moderation Bar)
// ---------------------------------------------------------------------------

/// Compact strip showing colleagues' post disapprovals (`reason` + `message` +
/// `creator`) on pending posts.
///
/// Pass pre-fetched [disapprovals] directly, or omit [disapprovals] and supply
/// [apiClient], [account], and [postId] to load them automatically via
/// `GET /staff/post/disapprovals.json`.
class PostDisapprovalsStrip extends StatefulWidget {
  const PostDisapprovalsStrip({
    super.key,
    this.disapprovals,
    this.apiClient,
    this.account,
    this.postId,
  });

  final List<PostDisapprovalEntry>? disapprovals;
  final E621ApiClient? apiClient;
  final SiteAccount? account;
  final int? postId;

  @override
  State<PostDisapprovalsStrip> createState() => _PostDisapprovalsStripState();
}

class _PostDisapprovalsStripState extends State<PostDisapprovalsStrip> {
  CancelToken? _cancelToken;
  List<PostDisapprovalEntry> _loaded = const [];

  List<PostDisapprovalEntry> get _entries => widget.disapprovals ?? _loaded;

  @override
  void initState() {
    super.initState();
    if (widget.disapprovals == null) {
      if (!_hydrateFromCache()) {
        _fetchIfConfigured();
      }
    }
  }

  @override
  void didUpdateWidget(covariant PostDisapprovalsStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.disapprovals == null &&
        (oldWidget.postId != widget.postId ||
            oldWidget.account?.id != widget.account?.id ||
            oldWidget.disapprovals != null)) {
      if (!_hydrateFromCache()) {
        _fetchIfConfigured();
      }
    }
  }

  bool _hydrateFromCache() {
    final account = widget.account;
    final postId = widget.postId;
    if (account == null || postId == null || postId <= 0) return false;
    final cached = PostViewCache.instance.getDisapprovals(account, postId);
    if (cached == null) return false;
    _cancelToken?.cancel('CacheHit');
    _loaded = cached;
    return true;
  }

  @override
  void dispose() {
    _cancelToken?.cancel('Disposed');
    super.dispose();
  }

  Future<void> _fetchIfConfigured() async {
    final client = widget.apiClient;
    final account = widget.account;
    final postId = widget.postId;
    if (client == null ||
        account == null ||
        account.isAnonymous ||
        postId == null ||
        postId <= 0) {
      return;
    }
    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    try {
      final results = await StaffModerationApi(client).fetchDisapprovals(
        account: account,
        postId: postId,
        limit: 20,
        cancelToken: token,
      );
      PostViewCache.instance.putDisapprovals(account, postId, results);
      if (!mounted || token.isCancelled) return;
      setState(() {
        _loaded = results;
      });
    } catch (_) {
      // Load silently in the background without showing a loading screen.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_entries.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Container(
        key: const ValueKey('post_disapprovals_strip'),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: colors.surfaceContainerHighest.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: colors.outlineVariant.withValues(alpha: 0.4),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.thumb_down_alt_outlined,
                  size: 16,
                  color: colors.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Disapprovals (${_entries.length})',
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            for (var i = 0; i < _entries.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              _DisapprovalRow(entry: _entries[i]),
            ],
          ],
        ),
      ),
    );
  }
}

class _DisapprovalRow extends StatelessWidget {
  const _DisapprovalRow({required this.entry});

  final PostDisapprovalEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pill = AppStatusPill(
      label: entry.reasonLabel,
      tone: AppStatusTone.error,
    );
    final details = Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: entry.displayCreator,
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          if (entry.message != null && entry.message!.trim().isNotEmpty)
            TextSpan(
              text: ' — ${entry.message!.trim()}',
              style: theme.textTheme.bodySmall,
            ),
        ],
      ),
    );

    return KeyedSubtree(
      key: ValueKey('post_disapproval_item_${entry.id}'),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final textScale = MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
          if (constraints.maxWidth < 300 || textScale >= 1.5) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [pill, const SizedBox(height: 4), details],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Flexible(child: pill),
              const SizedBox(width: 8),
              Expanded(flex: 2, child: details),
            ],
          );
        },
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 4. Advanced Post Staff Actions Sheet
// ---------------------------------------------------------------------------

/// Opens the Material 3 Expressive overflow menu sheet for `PostDetailsPanel`'s
/// Staff Bar with role-gated actions:
/// - **Unflag Post** (`canApprovePosts`)
/// - **Regenerate Thumbnails** (`isJanitorPlus`)
/// - **Regenerate Videos** (`isJanitorPlus`)
/// - **AI Check** (`isJanitorPlus`)
/// - **Move Favorites to Parent** (`canApprovePosts`)
/// - **Previous Owners / Reowner** (`canApprovePosts`, reowner for `isJanitorPlus && canApprovePosts`)
/// - **Update IQDB** (`isAdmin`)
/// - **Expunge Post** (`isAdmin`, double-confirmed)
Future<String?> showAdvancedPostStaffActionsSheet(
  BuildContext context, {
  required PostDetail post,
  required SiteAccount account,
  required E621ApiClient apiClient,
  required UserPermissions permissions,
  VoidCallback? onPostMutated,
}) {
  return showAdaptiveModalSheet<String>(
    context: context,
    bottomSheetHeightFactor: null,
    builder: (sheetContext) => _AdvancedPostStaffActionsSheet(
      post: post,
      account: account,
      apiClient: apiClient,
      permissions: permissions,
      onPostMutated: onPostMutated,
    ),
  );
}

class _AdvancedPostStaffActionsSheet extends StatefulWidget {
  const _AdvancedPostStaffActionsSheet({
    required this.post,
    required this.account,
    required this.apiClient,
    required this.permissions,
    this.onPostMutated,
  });

  final PostDetail post;
  final SiteAccount account;
  final E621ApiClient apiClient;
  final UserPermissions permissions;
  final VoidCallback? onPostMutated;

  @override
  State<_AdvancedPostStaffActionsSheet> createState() =>
      _AdvancedPostStaffActionsSheetState();
}

class _AdvancedPostStaffActionsSheetState
    extends State<_AdvancedPostStaffActionsSheet> {
  bool _isRunning = false;

  StaffModerationApi get _api => StaffModerationApi(widget.apiClient);

  Future<void> _executeAction(
    String actionId,
    Future<void> Function() run,
    String successMessage,
  ) async {
    if (_isRunning) return;
    setState(() => _isRunning = true);
    try {
      await run();
      if (!mounted) return;
      widget.onPostMutated?.call();
      _showSnack(context, successMessage);
      Navigator.of(context).pop(actionId);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _isRunning = false);
      _showSnack(
        context,
        _formatJanitorError(error, requiredRole: 'Janitor / Approver'),
        isError: true,
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _isRunning = false);
      _showSnack(
        context,
        _formatJanitorError(error, requiredRole: 'Janitor / Approver'),
        isError: true,
      );
    }
  }

  Future<void> _openReownerDialog() async {
    final mutated = await showDialog<bool>(
      context: context,
      builder: (_) => _PreviousOwnersAndReownerDialog(
        post: widget.post,
        account: widget.account,
        api: _api,
        canReowner:
            widget.permissions.isJanitorPlus &&
            widget.permissions.canApprovePosts,
      ),
    );
    if (mutated == true && mounted) {
      widget.onPostMutated?.call();
      _showSnack(context, 'Updated owner for Post #${widget.post.id}.');
      Navigator.of(context).pop('reowner');
    }
  }

  Future<void> _handleDoubleConfirmedExpunge() async {
    // Confirmation Step 1: Explain irreversibility and optionally enter reason.
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => _ExpungeStep1Dialog(postId: widget.post.id),
    );
    if (reason == null || !mounted) return;

    // Confirmation Step 2: Require typing exact post ID.
    final step2Confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => _ExpungeStep2Dialog(postId: widget.post.id),
    );
    if (step2Confirmed != true || !mounted) return;

    await _executeAction(
      'expunge',
      () => _api.expungePost(
        account: widget.account,
        postId: widget.post.id,
        reason: reason.isNotEmpty ? reason : null,
      ),
      'Post #${widget.post.id} expunged permanently.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final p = widget.permissions;
    final hasAnyAction = p.canApprovePosts || p.isJanitorPlus || p.isAdmin;

    return SafeArea(
      key: const ValueKey('advanced_post_staff_actions_sheet'),
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExpressiveHeaderBar(
            icon: Icons.shield_outlined,
            title: 'Advanced Staff Actions · Post #${widget.post.id}',
            trailing: _isRunning
                ? const [
                    SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ]
                : null,
          ),
          const Divider(height: 1),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(0, 8, 0, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!hasAnyAction)
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        'No advanced staff actions are available for your account role (${p.levelString}).',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  if (p.canApprovePosts)
                    ListTile(
                      key: const ValueKey('staff_action_unflag'),
                      leading: const Icon(Icons.flag_outlined),
                      title: const Text('Unflag Post'),
                      subtitle: Text(
                        widget.post.isFlagged
                            ? 'Resolve and remove the active flag on this post.'
                            : 'Clear flag state on Post #${widget.post.id}.',
                      ),
                      enabled: !_isRunning,
                      onTap: () => _executeAction(
                        'unflag',
                        () => _api.unflagPost(
                          account: widget.account,
                          postId: widget.post.id,
                        ),
                        'Unflagged Post #${widget.post.id}.',
                      ),
                    ),
                  if (p.isJanitorPlus) ...[
                    ListTile(
                      key: const ValueKey('staff_action_regen_thumbnails'),
                      leading: const Icon(
                        Icons.photo_size_select_large_rounded,
                      ),
                      title: const Text('Regenerate Thumbnails'),
                      subtitle: const Text(
                        'Queue thumbnail and preview regeneration.',
                      ),
                      enabled: !_isRunning,
                      onTap: () => _executeAction(
                        'regenerate_thumbnails',
                        () => _api.regeneratePostThumbnails(
                          account: widget.account,
                          postId: widget.post.id,
                        ),
                        'Queued thumbnail regeneration for Post #${widget.post.id}.',
                      ),
                    ),
                    ListTile(
                      key: const ValueKey('staff_action_regen_videos'),
                      leading: const Icon(Icons.video_settings_rounded),
                      title: const Text('Regenerate Videos'),
                      subtitle: const Text(
                        'Queue WebM/MP4 sample re-encoding for video posts.',
                      ),
                      enabled: !_isRunning,
                      onTap: () => _executeAction(
                        'regenerate_videos',
                        () => _api.regeneratePostVideos(
                          account: widget.account,
                          postId: widget.post.id,
                        ),
                        'Queued video regeneration for Post #${widget.post.id}.',
                      ),
                    ),
                    ListTile(
                      key: const ValueKey('staff_action_ai_check'),
                      leading: const Icon(Icons.auto_awesome_outlined),
                      title: const Text('AI Check'),
                      subtitle: const Text(
                        'Run server-side AI detection scan.',
                      ),
                      enabled: !_isRunning,
                      onTap: () => _executeAction(
                        'ai_check',
                        () => _api.aiCheckPost(
                          account: widget.account,
                          postId: widget.post.id,
                        ),
                        'Requested AI check for Post #${widget.post.id}.',
                      ),
                    ),
                  ],
                  if (p.canApprovePosts) ...[
                    ListTile(
                      key: const ValueKey('staff_action_move_favorites'),
                      leading: const Icon(Icons.favorite_border_rounded),
                      title: const Text('Move Favorites to Parent'),
                      subtitle: Text(
                        widget.post.parentId != null
                            ? 'Transfer favorites to parent Post #${widget.post.parentId}.'
                            : 'Transfer favorites to this post\'s parent.',
                      ),
                      enabled: !_isRunning,
                      onTap: () => _executeAction(
                        'move_favorites',
                        () => _api.movePostFavorites(
                          account: widget.account,
                          postId: widget.post.id,
                        ),
                        'Moved favorites for Post #${widget.post.id}.',
                      ),
                    ),
                    ListTile(
                      key: const ValueKey('staff_action_reowner'),
                      leading: const Icon(Icons.manage_accounts_outlined),
                      title: const Text('Previous Owners / Reowner'),
                      subtitle: const Text(
                        'Inspect past uploaders or reassign post ownership.',
                      ),
                      enabled: !_isRunning,
                      onTap: _openReownerDialog,
                    ),
                  ],
                  if (p.isAdmin) ...[
                    const Divider(),
                    ListTile(
                      key: const ValueKey('staff_action_update_iqdb'),
                      leading: const Icon(Icons.image_search_rounded),
                      title: const Text('Update IQDB'),
                      subtitle: const Text('Admin · Re-index post in IQDB.'),
                      enabled: !_isRunning,
                      onTap: () => _executeAction(
                        'update_iqdb',
                        () => _api.updatePostIqdb(
                          account: widget.account,
                          postId: widget.post.id,
                        ),
                        'Updated IQDB entry for Post #${widget.post.id}.',
                      ),
                    ),
                    ListTile(
                      key: const ValueKey('staff_action_expunge'),
                      leading: Icon(
                        Icons.delete_forever_rounded,
                        color: colors.error,
                      ),
                      title: Text(
                        'Expunge Post',
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: colors.error,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      subtitle: const Text(
                        'Admin · Permanently destroy post and media files.',
                      ),
                      enabled: !_isRunning,
                      onTap: _handleDoubleConfirmedExpunge,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ExpungeStep1Dialog extends StatefulWidget {
  const _ExpungeStep1Dialog({required this.postId});

  final int postId;

  @override
  State<_ExpungeStep1Dialog> createState() => _ExpungeStep1DialogState();
}

class _ExpungeStep1DialogState extends State<_ExpungeStep1Dialog> {
  final TextEditingController _reasonController = TextEditingController();

  @override
  void dispose() {
    _reasonController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ExpressiveDialog(
      key: const ValueKey('expunge_step1_dialog'),
      icon: Icons.delete_forever_outlined,
      isDestructive: true,
      title: 'Expunge Post #${widget.postId}?',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Expunging permanently erases this post and its files from the database. Unlike deletion, it cannot be undone.',
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('expunge_reason_field'),
            controller: _reasonController,
            decoration: const InputDecoration(labelText: 'Reason (optional)'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('expunge_step1_continue_button'),
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
            foregroundColor: Theme.of(context).colorScheme.onError,
          ),
          onPressed: () =>
              Navigator.of(context).pop(_reasonController.text.trim()),
          child: const Text('Continue'),
        ),
      ],
    );
  }
}

class _ExpungeStep2Dialog extends StatefulWidget {
  const _ExpungeStep2Dialog({required this.postId});

  final int postId;

  @override
  State<_ExpungeStep2Dialog> createState() => _ExpungeStep2DialogState();
}

class _ExpungeStep2DialogState extends State<_ExpungeStep2Dialog> {
  final TextEditingController _confirmIdController = TextEditingController();

  @override
  void dispose() {
    _confirmIdController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final expectedId = '${widget.postId}';
    final matches = _confirmIdController.text.trim() == expectedId;
    return ExpressiveDialog(
      key: const ValueKey('expunge_step2_dialog'),
      icon: Icons.warning_amber_rounded,
      isDestructive: true,
      title: 'Final Confirmation',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Type "$expectedId" below to permanently expunge Post #$expectedId.',
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('expunge_confirm_id_field'),
            controller: _confirmIdController,
            keyboardType: TextInputType.number,
            autofocus: true,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: 'Confirm Post ID ($expectedId)',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('expunge_final_confirm_button'),
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
            foregroundColor: Theme.of(context).colorScheme.onError,
          ),
          onPressed: matches ? () => Navigator.of(context).pop(true) : null,
          child: const Text('Expunge Permanently'),
        ),
      ],
    );
  }
}

class _PreviousOwnersAndReownerDialog extends StatefulWidget {
  const _PreviousOwnersAndReownerDialog({
    required this.post,
    required this.account,
    required this.api,
    required this.canReowner,
  });

  final PostDetail post;
  final SiteAccount account;
  final StaffModerationApi api;
  final bool canReowner;

  @override
  State<_PreviousOwnersAndReownerDialog> createState() =>
      _PreviousOwnersAndReownerDialogState();
}

class _PreviousOwnersAndReownerDialogState
    extends State<_PreviousOwnersAndReownerDialog> {
  final TextEditingController _newOwnerController = TextEditingController();
  bool _reownerVersions = false;
  bool _postEvents = false;
  bool _loadingOwners = true;
  bool _submitting = false;
  String? _error;
  List<PostPreviousOwner> _owners = const [];

  @override
  void initState() {
    super.initState();
    _loadPreviousOwners();
  }

  @override
  void dispose() {
    _newOwnerController.dispose();
    super.dispose();
  }

  Future<void> _loadPreviousOwners() async {
    try {
      final list = await widget.api.fetchPostPreviousOwners(
        account: widget.account,
        postId: widget.post.id,
      );
      if (!mounted) return;
      setState(() {
        _owners = list;
        _loadingOwners = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
        _loadingOwners = false;
      });
    }
  }

  Future<void> _submitReowner() async {
    final owner = _newOwnerController.text.trim();
    if (owner.isEmpty) {
      setState(() => _error = 'Enter a username to assign ownership to.');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await widget.api.reownerPost(
        account: widget.account,
        postId: widget.post.id,
        newOwner: owner,
        reownerVersions: _reownerVersions,
        postEvents: _postEvents,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _submitting = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
        _submitting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ExpressiveDialog(
      key: const ValueKey('reowner_dialog'),
      icon: Icons.manage_accounts_outlined,
      title: 'Ownership · Post #${widget.post.id}',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Previous owners',
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          if (_loadingOwners)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            )
          else if (_owners.isEmpty)
            Text(
              'No previous owners recorded.',
              style: theme.textTheme.bodySmall,
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final owner in _owners)
                  ActionChip(
                    label: Text('${owner.name} (#${owner.id})'),
                    onPressed: widget.canReowner
                        ? () => _newOwnerController.text = owner.name
                        : null,
                  ),
              ],
            ),
          if (widget.canReowner) ...[
            const SizedBox(height: 16),
            const Divider(),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('reowner_new_owner_field'),
              controller: _newOwnerController,
              decoration: const InputDecoration(
                labelText: 'New owner username',
              ),
            ),
            CheckboxListTile(
              key: const ValueKey('reowner_versions_checkbox'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Reowner post versions'),
              value: _reownerVersions,
              onChanged: _submitting
                  ? null
                  : (v) => setState(() => _reownerVersions = v ?? false),
            ),
            CheckboxListTile(
              key: const ValueKey('reowner_events_checkbox'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Update post events'),
              value: _postEvents,
              onChanged: _submitting
                  ? null
                  : (v) => setState(() => _postEvents = v ?? false),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _submitting
              ? null
              : () => Navigator.of(context).pop(false),
          child: const Text('Close'),
        ),
        if (widget.canReowner)
          FilledButton(
            key: const ValueKey('reowner_submit_button'),
            onPressed: _submitting ? null : _submitReowner,
            child: const Text('Reowner Post'),
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Shared Small UI Helpers
// ---------------------------------------------------------------------------

AppStatusTone _replacementStatusTone(String status) => switch (status) {
  'approved' => AppStatusTone.primary,
  'promoted' => AppStatusTone.tertiary,
  'rejected' => AppStatusTone.error,
  _ => AppStatusTone.secondary,
};

AppStatusTone _appealStatusTone(String status) => switch (status) {
  'approved' => AppStatusTone.primary,
  'partial' => AppStatusTone.tertiary,
  'rejected' => AppStatusTone.error,
  _ => AppStatusTone.secondary,
};

String _capitalize(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  return '${trimmed[0].toUpperCase()}${trimmed.substring(1)}';
}

String _formatDateShort(DateTime value) {
  final local = value.toLocal();
  final y = local.year.toString().padLeft(4, '0');
  final m = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

String? _accountSignature(AccountRepository repo) {
  final active = repo.activeAccount;
  if (active == null) return null;
  return '${active.id}|${active.host}|${active.username ?? ''}';
}

String _formatJanitorError(Object error, {required String requiredRole}) {
  int? statusCode;
  String fallback;
  if (error is ApiException) {
    statusCode = error.statusCode;
    fallback = error.message;
  } else if (error is DioException) {
    final inner = error.error;
    if (inner is ApiException) {
      statusCode = inner.statusCode;
      fallback = inner.message;
    } else {
      statusCode = error.response?.statusCode;
      fallback = NetworkSecurity.sanitizeErrorMessage(
        error,
        fallback: 'Network request failed.',
      );
    }
  } else {
    fallback = NetworkSecurity.sanitizeErrorMessage(error);
  }

  if (statusCode == 403) {
    return 'Access denied (403): $requiredRole permissions are required. '
        'Your e621/e926 account does not have $requiredRole server '
        'permissions.';
  }
  return fallback;
}

void _showSnack(BuildContext context, String message, {bool isError = false}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  final colors = Theme.of(context).colorScheme;
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        message,
        style: isError ? TextStyle(color: colors.onError) : null,
      ),
      backgroundColor: isError ? colors.error : null,
    ),
  );
}
