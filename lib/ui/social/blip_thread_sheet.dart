import 'dart:async';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/social/community_interactions_api.dart';
import '../widgets/dtext_composer_field.dart';
import '../widgets/dtext_view.dart';
import '../widgets/expressive_ui.dart';

/// Outcome returned when [showBlipThreadSheet] closes after mutations.
class BlipThreadResult {
  const BlipThreadResult({
    this.updatedBlip,
    this.wasDeleted = false,
    this.createdReplies = const [],
  });

  final BlipDetailItem? updatedBlip;
  final bool wasDeleted;
  final List<BlipDetailItem> createdReplies;
}

/// Opens a Material 3 modal bottom sheet displaying a focused blip conversation
/// thread: parent blip (if any), the highlighted current blip with live
/// 5-minute edit countdown + Edit/Delete controls for the owner, all replies,
/// and an inline reply composer.
Future<BlipThreadResult?> showBlipThreadSheet({
  required BuildContext context,
  required SiteAccount account,
  required E621ApiClient apiClient,
  required BlipDetailItem blip,
  CommunityInteractionsApi? interactionsApi,
  DateTime Function()? nowProvider,
  void Function(String query)? onSearchTagQuery,
  void Function(BlipDetailItem updated)? onBlipUpdated,
  void Function(int blipId)? onBlipDeleted,
  void Function(BlipDetailItem reply)? onReplyCreated,
}) {
  return showAdaptiveModalSheet<BlipThreadResult>(
    context: context,
    builder: (sheetContext) => BlipThreadSheet(
      account: account,
      apiClient: apiClient,
      blip: blip,
      interactionsApi: interactionsApi,
      nowProvider: nowProvider,
      onSearchTagQuery: onSearchTagQuery,
      onBlipUpdated: onBlipUpdated,
      onBlipDeleted: onBlipDeleted,
      onReplyCreated: onReplyCreated,
      handleSafeAreaAndInsets: false,
    ),
  );
}

/// Focused conversation thread widget for a single [BlipDetailItem].
class BlipThreadSheet extends StatefulWidget {
  const BlipThreadSheet({
    super.key,
    required this.account,
    required this.apiClient,
    required this.blip,
    this.interactionsApi,
    this.nowProvider,
    this.onSearchTagQuery,
    this.onBlipUpdated,
    this.onBlipDeleted,
    this.onReplyCreated,
    this.handleSafeAreaAndInsets = true,
  });

  final SiteAccount account;
  final E621ApiClient apiClient;
  final BlipDetailItem blip;
  final CommunityInteractionsApi? interactionsApi;
  final DateTime Function()? nowProvider;
  final void Function(String query)? onSearchTagQuery;
  final void Function(BlipDetailItem updated)? onBlipUpdated;
  final void Function(int blipId)? onBlipDeleted;
  final void Function(BlipDetailItem reply)? onReplyCreated;
  final bool handleSafeAreaAndInsets;

  @override
  State<BlipThreadSheet> createState() => _BlipThreadSheetState();
}

class _BlipThreadSheetState extends State<BlipThreadSheet> {
  late final CommunityInteractionsApi _api;
  final _replyController = TextEditingController();
  final _editController = TextEditingController();
  final _replyFocusNode = FocusNode();
  final _headerKey = GlobalKey();
  final _bodyKey = GlobalKey();
  final _composerKey = GlobalKey();
  final _replyFieldKey = GlobalKey();

  CancelToken? _cancelToken;
  Timer? _countdownTimer;

  late BlipDetailItem _currentBlip;
  BlipDetailItem? _parentBlip;
  bool _isLoadingParent = false;
  String? _parentError;

  List<BlipDetailItem> _replies = const [];
  final List<BlipDetailItem> _createdReplies = [];
  bool _isLoadingReplies = true;
  String? _repliesError;

  bool _isEditing = false;
  bool _isSavingEdit = false;
  String? _editError;
  bool _isDeleting = false;
  bool _isSendingReply = false;
  String? _replyError;
  bool _wasModified = false;

  Duration _editRemaining = Duration.zero;

  bool get _isSignedIn => !widget.account.isAnonymous;

  bool get _isOwnedByCurrentUser {
    if (!_isSignedIn) return false;
    final me = widget.account.username?.trim().toLowerCase();
    final creator = _currentBlip.creatorName?.trim().toLowerCase();
    return me != null && me.isNotEmpty && creator != null && me == creator;
  }

  bool get _canEdit => _isOwnedByCurrentUser && _editRemaining > Duration.zero;

  bool get _canDelete => _isOwnedByCurrentUser && !_currentBlip.isHidden;

  DateTime _now() => widget.nowProvider?.call() ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    _api = widget.interactionsApi ?? CommunityInteractionsApi(widget.apiClient);
    _currentBlip = widget.blip;
    _refreshEditWindow();
    _startCountdownIfNeeded();
    _loadThread();
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _cancelToken?.cancel('Disposed');
    _replyController.dispose();
    _editController.dispose();
    _replyFocusNode.dispose();
    super.dispose();
  }

  void _refreshEditWindow() {
    _editRemaining = _currentBlip.editWindowRemaining(now: _now());
  }

  void _startCountdownIfNeeded() {
    _countdownTimer?.cancel();
    if (!_isOwnedByCurrentUser || _editRemaining <= Duration.zero) return;
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      final next = _currentBlip.editWindowRemaining(now: _now());
      if (next <= Duration.zero) {
        timer.cancel();
      }
      if (next.inSeconds != _editRemaining.inSeconds) {
        setState(() {
          _editRemaining = next;
          if (_editRemaining <= Duration.zero) {
            _isEditing = false;
          }
        });
      }
    });
  }

  Future<void> _loadThread() async {
    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    final parentId = _currentBlip.responseTo;
    setState(() {
      _isLoadingParent = parentId != null && parentId > 0;
      _parentError = null;
      _isLoadingReplies = true;
      _repliesError = null;
    });

    await Future.wait([
      if (parentId != null && parentId > 0) _loadParent(parentId, token),
      _loadReplies(token),
    ]);
  }

  Future<void> _loadParent(int parentId, CancelToken token) async {
    try {
      final parent = await _api.fetchBlipById(
        account: widget.account,
        blipId: parentId,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _parentBlip = parent;
        _isLoadingParent = false;
      });
    } on ApiException catch (err) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _parentError = err.message;
        _isLoadingParent = false;
      });
    } catch (err) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _parentError = '$err';
        _isLoadingParent = false;
      });
    }
  }

  Future<void> _loadReplies(CancelToken token) async {
    try {
      final fetched = await _api.fetchBlipReplies(
        account: widget.account,
        responseToId: _currentBlip.id,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      final sorted = List<BlipDetailItem>.from(fetched)
        ..sort((a, b) => a.id.compareTo(b.id));
      setState(() {
        _replies = sorted;
        _isLoadingReplies = false;
      });
    } on ApiException catch (err) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _repliesError = err.message;
        _isLoadingReplies = false;
      });
    } catch (err) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _repliesError = '$err';
        _isLoadingReplies = false;
      });
    }
  }

  void _beginEditing() {
    if (!_canEdit || _isDeleting) return;
    _editController.text = _currentBlip.body;
    setState(() {
      _isEditing = true;
      _editError = null;
    });
  }

  Future<void> _saveEdit() async {
    final rawTrimmed = _editController.text.trim();
    if (rawTrimmed.isEmpty) {
      setState(() => _editError = 'Blip message cannot be empty.');
      return;
    }
    final trimmed = resolveDTextForSubmit(rawTrimmed).dtext.trim();
    if (trimmed.isEmpty) {
      setState(() => _editError = 'Blip message cannot be empty.');
      return;
    }
    if (_isSavingEdit) return;
    setState(() {
      _isSavingEdit = true;
      _editError = null;
    });

    try {
      await _api.updateBlip(
        account: widget.account,
        blipId: _currentBlip.id,
        body: trimmed,
      );
      if (!mounted) return;
      final updated = _currentBlip.copyWith(
        body: trimmed,
        updatedAt: _now().toUtc(),
      );
      setState(() {
        _currentBlip = updated;
        _isEditing = false;
        _isSavingEdit = false;
        _wasModified = true;
      });
      widget.onBlipUpdated?.call(updated);
    } on ApiException catch (err) {
      if (!mounted) return;
      setState(() {
        _editError = err.message;
        _isSavingEdit = false;
      });
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _editError = '$err';
        _isSavingEdit = false;
      });
    }
  }

  Future<void> _confirmAndDelete() async {
    if (!_canDelete || _isDeleting) return;
    final confirmed = await confirmExpressiveActionDialog(
      context: context,
      title: 'Delete Blip?',
      message:
          'Soft-delete blip #${_currentBlip.id}? It will be hidden from public listings.',
      confirmLabel: 'Delete',
      icon: Icons.delete_outline_rounded,
      isDestructive: true,
      confirmKey: const ValueKey('blip_delete_confirm_button'),
    );
    if (!confirmed || !mounted) return;

    setState(() => _isDeleting = true);
    try {
      await _api.deleteBlip(
        account: widget.account,
        blipId: _currentBlip.id,
      );
      if (!mounted) return;
      widget.onBlipDeleted?.call(_currentBlip.id);
      Navigator.of(context).pop(
        BlipThreadResult(
          updatedBlip: _currentBlip.copyWith(isHidden: true),
          wasDeleted: true,
          createdReplies: List<BlipDetailItem>.unmodifiable(_createdReplies),
        ),
      );
    } on ApiException catch (err) {
      if (!mounted) return;
      setState(() => _isDeleting = false);
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(err.message)));
    } catch (err) {
      if (!mounted) return;
      setState(() => _isDeleting = false);
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text('$err')));
    }
  }

  Future<void> _sendReply() async {
    final rawTrimmed = _replyController.text.trim();
    if (!_isSignedIn || rawTrimmed.isEmpty || _isSendingReply) return;
    final trimmed = resolveDTextForSubmit(rawTrimmed).dtext.trim();
    if (trimmed.isEmpty) return;

    setState(() {
      _isSendingReply = true;
      _replyError = null;
    });

    try {
      final created = await _api.createBlip(
        account: widget.account,
        body: trimmed,
        responseTo: _currentBlip.id,
      );
      if (!mounted) return;
      final hydrated =
          (created.creatorName == null && widget.account.username != null)
          ? created.copyWith(
              creatorName: widget.account.username,
              createdAt: created.createdAt ?? _now().toUtc(),
            )
          : created;
      _replyController.clear();
      setState(() {
        _replies = [..._replies, hydrated];
        _createdReplies.add(hydrated);
        _isSendingReply = false;
      });
      widget.onReplyCreated?.call(hydrated);
    } on ApiException catch (err) {
      if (!mounted) return;
      setState(() {
        _replyError = err.message;
        _isSendingReply = false;
      });
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _replyError = '$err';
        _isSendingReply = false;
      });
    }
  }

  void _closeSheet() {
    Navigator.of(context).pop(
      BlipThreadResult(
        updatedBlip: _wasModified ? _currentBlip : null,
        wasDeleted: false,
        createdReplies: List<BlipDetailItem>.unmodifiable(_createdReplies),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    final header = ExpressiveHeaderBar(
      key: _headerKey,
      icon: Icons.forum_outlined,
      title: 'Blip Thread #${_currentBlip.id}',
      trailing: [
        IconButton(
          tooltip: 'Refresh thread',
          onPressed: _isLoadingReplies ? null : _loadThread,
          icon: const Icon(Icons.refresh_rounded),
        ),
        IconButton(
          tooltip: 'Close',
          onPressed: _closeSheet,
          icon: const Icon(Icons.close_rounded),
        ),
      ],
    );

    final body = Padding(
      key: _bodyKey,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_currentBlip.responseTo != null) ...[
            _buildParentSection(theme, colors),
            Padding(
              padding: const EdgeInsets.only(left: 24),
              child: Container(
                width: 2,
                height: 12,
                color: colors.outlineVariant,
              ),
            ),
          ],
          _buildFocusedBlipCard(theme, colors),
          const SizedBox(height: 16),
          AppSectionHeader(
            title: 'Replies (${_replies.length})',
            trailing: _isLoadingReplies
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : null,
          ),
          const SizedBox(height: 8),
          _buildRepliesSection(theme, colors),
        ],
      ),
    );

    final composer = KeyedSubtree(
      key: _composerKey,
      child: _buildReplyComposer(theme, colors),
    );

    Widget content = KeyedSubtree(
      key: ValueKey('blip_thread_sheet_${_currentBlip.id}'),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final useSingleScroll =
              !constraints.hasBoundedHeight ||
              bottomInset > 0 ||
              constraints.maxHeight < 420;
          if (useSingleScroll) {
            return SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  header,
                  const Divider(height: 1),
                  body,
                  if (!_isEditing) composer,
                ],
              ),
            );
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header,
              const Divider(height: 1),
              Flexible(child: SingleChildScrollView(child: body)),
              if (!_isEditing) composer,
            ],
          );
        },
      ),
    );

    if (widget.handleSafeAreaAndInsets) {
      content = SafeArea(
        child: Padding(
          padding: EdgeInsets.only(bottom: bottomInset),
          child: content,
        ),
      );
    }

    return content;
  }

  Widget _buildParentSection(ThemeData theme, ColorScheme colors) {
    final parentId = _currentBlip.responseTo!;
    if (_isLoadingParent && _parentBlip == null) {
      return Card(
        key: ValueKey('blip_parent_loading_$parentId'),
        elevation: 0,
        margin: EdgeInsets.zero,
        color: colors.surfaceContainerLow,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Loading parent blip #$parentId…',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_parentBlip == null) {
      return ExpressiveBannerCard(
        key: ValueKey('blip_parent_error_$parentId'),
        message: _parentError ?? 'Parent blip #$parentId is unavailable.',
        tone: ExpressiveBannerTone.info,
      );
    }

    final parent = _parentBlip!;
    final ts = _formatTimestamp(parent.createdAt);
    return Card(
      key: ValueKey('blip_parent_card_${parent.id}'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                AppStatusPill(
                  label: 'Parent #${parent.id}',
                  icon: Icons.subdirectory_arrow_left_rounded,
                  tone: AppStatusTone.secondary,
                ),
                Text(
                  parent.displayCreatorName,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (ts != null)
                  Text(
                    ts,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            DTextView(
              text: parent.body,
              baseHost: widget.account.host,
              onOpenTagSearch: widget.onSearchTagQuery,
              onOpenPostId: widget.onSearchTagQuery == null
                  ? null
                  : (id) => widget.onSearchTagQuery!('id:$id'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFocusedBlipCard(ThemeData theme, ColorScheme colors) {
    final ts = _formatTimestamp(_currentBlip.createdAt);
    final isMarked =
        _currentBlip.warningType != null &&
        _currentBlip.warningType!.trim().isNotEmpty;

    return Card(
      key: ValueKey('blip_focused_card_${_currentBlip.id}'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.primaryContainer.withValues(alpha: 0.3),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: colors.primary.withValues(alpha: 0.5),
          width: 1.5,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  _currentBlip.displayCreatorName,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: colors.primary,
                  ),
                ),
                AppStatusPill(
                  label: '#${_currentBlip.id}',
                  backgroundColor: colors.primary,
                  foregroundColor: colors.onPrimary,
                ),
                if (ts != null)
                  Text(
                    ts,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                if (isMarked)
                  AppStatusPill(
                    label: 'Staff: ${_currentBlip.warningType}',
                    icon: Icons.warning_amber_rounded,
                    tone: AppStatusTone.error,
                  ),
                if (_isOwnedByCurrentUser)
                  AppStatusPill(
                    key: const ValueKey('blip_edit_window_badge'),
                    icon: Icons.timer_outlined,
                    label: isMarked
                        ? 'Marked — cannot edit'
                        : _editRemaining > Duration.zero
                        ? 'Editable • ${_formatCountdown(_editRemaining)}'
                        : 'Edit window expired',
                    tone: _editRemaining > Duration.zero
                        ? AppStatusTone.tertiary
                        : AppStatusTone.neutral,
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (_isEditing) ...[
              TextField(
                key: const ValueKey('blip_edit_input'),
                controller: _editController,
                minLines: 2,
                maxLines: 6,
                decoration: InputDecoration(
                  labelText: 'Edit blip (DText supported)',
                  errorText: _editError,
                ),
              ),
              MarkdownDTextHelper(
                key: const ValueKey('blip_edit_markdown_helper'),
                controller: _editController,
                enabled: !_isSavingEdit,
                padding: const EdgeInsets.only(top: 8),
              ),
              const SizedBox(height: 8),
              OverflowBar(
                alignment: MainAxisAlignment.end,
                spacing: 8,
                overflowSpacing: 8,
                overflowAlignment: OverflowBarAlignment.end,
                children: [
                  TextButton(
                    onPressed: _isSavingEdit
                        ? null
                        : () => setState(() {
                            _isEditing = false;
                            _editError = null;
                          }),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    key: const ValueKey('blip_edit_save_button'),
                    onPressed: _isSavingEdit ? null : _saveEdit,
                    child: _isSavingEdit
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Save'),
                  ),
                ],
              ),
            ] else ...[
              DTextView(
                text: _currentBlip.body,
                baseHost: widget.account.host,
                onOpenTagSearch: widget.onSearchTagQuery,
                onOpenPostId: widget.onSearchTagQuery == null
                    ? null
                    : (id) => widget.onSearchTagQuery!('id:$id'),
              ),
              if (_isOwnedByCurrentUser) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      key: const ValueKey('blip_edit_button'),
                      onPressed: _canEdit && !_isDeleting
                          ? _beginEditing
                          : null,
                      icon: const Icon(Icons.edit_outlined, size: 16),
                      label: const Text('Edit'),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('blip_delete_button'),
                      onPressed: _canDelete && !_isDeleting
                          ? _confirmAndDelete
                          : null,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: colors.error,
                      ),
                      icon: _isDeleting
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.delete_outline_rounded, size: 16),
                      label: const Text('Delete'),
                    ),
                  ],
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildRepliesSection(ThemeData theme, ColorScheme colors) {
    if (_isLoadingReplies && _replies.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    if (_repliesError != null && _replies.isEmpty) {
      return ExpressiveBannerCard(
        message: _repliesError!,
        tone: ExpressiveBannerTone.error,
        action: TextButton(
          onPressed: _loadThread,
          child: const Text('Retry'),
        ),
      );
    }

    if (_replies.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: ExpressiveBannerCard(
          icon: Icons.chat_bubble_outline_rounded,
          message: 'No replies yet. Start the conversation below.',
          tone: ExpressiveBannerTone.info,
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < _replies.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          _buildReplyCard(_replies[i], theme, colors),
        ],
      ],
    );
  }

  Widget _buildReplyCard(
    BlipDetailItem reply,
    ThemeData theme,
    ColorScheme colors,
  ) {
    final ts = _formatTimestamp(reply.createdAt);
    return Card(
      key: ValueKey('blip_reply_card_${reply.id}'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  reply.displayCreatorName,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                AppStatusPill(
                  label: '#${reply.id}',
                  tone: AppStatusTone.neutral,
                ),
                if (ts != null)
                  Text(
                    ts,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            DTextView(
              text: reply.body,
              baseHost: widget.account.host,
              onOpenTagSearch: widget.onSearchTagQuery,
              onOpenPostId: widget.onSearchTagQuery == null
                  ? null
                  : (id) => widget.onSearchTagQuery!('id:$id'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReplyComposer(ThemeData theme, ColorScheme colors) {
    final textScale = MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
    final replyField = KeyedSubtree(
      key: _replyFieldKey,
      child: TextField(
        key: const ValueKey('blip_thread_reply_input'),
        controller: _replyController,
        focusNode: _replyFocusNode,
        minLines: 1,
        maxLines: 4,
        decoration: InputDecoration(
          hintText: 'Reply to #${_currentBlip.id} (DText supported)…',
        ),
      ),
    );
    final sendButton = FilledButton.icon(
      key: const ValueKey('blip_thread_reply_send_button'),
      onPressed: _isSendingReply ? null : _sendReply,
      icon: _isSendingReply
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.send_rounded, size: 18),
      label: const Text('Reply'),
    );

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        border: Border(
          top: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.45)),
        ),
      ),
      child: !_isSignedIn
          ? const ExpressiveBannerCard(
              icon: Icons.lock_outline_rounded,
              message: 'Sign in to reply to this blip.',
              tone: ExpressiveBannerTone.info,
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_replyError != null) ...[
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: ExpressiveBannerCard(
                      message: _replyError!,
                      tone: ExpressiveBannerTone.error,
                    ),
                  ),
                ],
                MarkdownDTextHelper(
                  key: const ValueKey('blip_reply_markdown_helper'),
                  controller: _replyController,
                  enabled: !_isSendingReply,
                  padding: const EdgeInsets.only(bottom: 8),
                ),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final stackComposer =
                        constraints.maxWidth < 280 ||
                        (constraints.maxWidth < 360 && textScale >= 1.6);
                    if (stackComposer) {
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          replyField,
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerRight,
                            child: sendButton,
                          ),
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(child: replyField),
                        const SizedBox(width: 8),
                        sendButton,
                      ],
                    );
                  },
                ),
              ],
            ),
    );
  }
}

String _formatCountdown(Duration d) {
  final totalSeconds = d.inSeconds.clamp(0, 3600);
  final mins = (totalSeconds ~/ 60).toString().padLeft(2, '0');
  final secs = (totalSeconds % 60).toString().padLeft(2, '0');
  return '$mins:$secs';
}

String? _formatTimestamp(DateTime? dt) {
  if (dt == null) return null;
  final local = dt.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}
