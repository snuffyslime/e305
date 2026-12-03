import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/posts/post_history_flag_replacement_api.dart';
import '../../data/posts/post_view_cache.dart';
import '../listings/listing_scaffold_widgets.dart';
import '../widgets/dtext_view.dart';
import '../widgets/expressive_ui.dart';

/// Guided flag reason option mapped to e621's `post_flag[reason_name]`.
class PostFlagReasonOption {
  const PostFlagReasonOption({
    required this.reasonName,
    required this.title,
    required this.description,
    required this.icon,
    this.requiresParentId = false,
  });

  final String reasonName;
  final String title;
  final String description;
  final IconData icon;
  final bool requiresParentId;
}

/// Official plain-English e621 flag reasons (see `e621:flag_for_deletion`).
const List<PostFlagReasonOption> kStandardPostFlagReasons = [
  PostFlagReasonOption(
    reasonName: 'inferior',
    title: 'Inferior / Duplicate',
    description: 'A superior (larger, less compressed, or artist-fixed) version already exists. Requires the superior parent post ID.',
    icon: Icons.filter_none_rounded,
    requiresParentId: true,
  ),
  PostFlagReasonOption(
    reasonName: 'uploading_guidelines',
    title: 'Uploading Guidelines / Artistic Standards',
    description: 'Fails site uploading guidelines, artistic standards, quality, or relevancy. Personal dislike is not a valid reason.',
    icon: Icons.rule_rounded,
  ),
  PostFlagReasonOption(
    reasonName: 'dnp_artist',
    title: 'Do Not Post Artist',
    description: 'The artist is on the Avoid Posting (DNP) list. Check conditional DNP rules for exceptions.',
    icon: Icons.block_rounded,
  ),
  PostFlagReasonOption(
    reasonName: 'pay_content',
    title: 'Paywalled Content',
    description: 'Patreon leaks, commercial packs, or subscription-only content (excludes artist-published promos).',
    icon: Icons.paid_outlined,
  ),
  PostFlagReasonOption(
    reasonName: 'trace',
    title: 'Traced Artwork',
    description: 'Direct trace or uncredited copy of another artist\'s work.',
    icon: Icons.content_copy_rounded,
  ),
  PostFlagReasonOption(
    reasonName: 'previously_deleted',
    title: 'Previously Deleted',
    description:
        'Reupload of a post that was previously deleted from the site.',
    icon: Icons.delete_sweep_outlined,
  ),
  PostFlagReasonOption(
    reasonName: 'young_human',
    title: 'Young Human-like Character',
    description:
        'Young human or humanoid character in a sexual or explicit situation.',
    icon: Icons.shield_outlined,
  ),
  PostFlagReasonOption(
    reasonName: 'real_porn',
    title: 'Real-life Pornography',
    description: 'Real-life human or animal sexual or nude photography/video.',
    icon: Icons.no_adult_content_rounded,
  ),
  PostFlagReasonOption(
    reasonName: 'corrupt',
    title: 'Corrupted / Broken File',
    description: 'Image is corrupted or video fails to play properly.',
    icon: Icons.broken_image_outlined,
  ),
];

/// Compact amber inline banner designed for `PostDetailsPanel` when
/// `post.isFlagged` is `true`.
///
/// Automatically loads active flags via `GET /post_flags.json` and surfaces
/// the exact flag reason and creator (when visible to the current user).
class PostFlagBanner extends StatefulWidget {
  const PostFlagBanner({
    super.key,
    required this.apiClient,
    required this.account,
    required this.postId,
    this.api,
    this.autoLoad = true,
    this.onOpenAppeals,
    this.onOpenPostId,
    this.onOpenUser,
  });

  final E621ApiClient apiClient;
  final SiteAccount account;
  final int postId;
  final PostHistoryFlagReplacementApi? api;
  final bool autoLoad;
  final VoidCallback? onOpenAppeals;
  final void Function(int postId)? onOpenPostId;
  final void Function(String username)? onOpenUser;

  @override
  State<PostFlagBanner> createState() => _PostFlagBannerState();
}

class _PostFlagBannerState extends State<PostFlagBanner> {
  late final PostHistoryFlagReplacementApi _api;
  CancelToken? _cancelToken;
  List<PostFlagItem> _flags = const [];
  bool _isLoading = true;
  bool _hasLoaded = false;
  bool _isFetching = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _api = widget.api ?? PostHistoryFlagReplacementApi(widget.apiClient);
    if (!_hydrateFromCache() && widget.autoLoad) {
      _loadFlags();
    }
  }

  @override
  void didUpdateWidget(covariant PostFlagBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    final postOrAccountChanged =
        oldWidget.postId != widget.postId ||
        oldWidget.account.id != widget.account.id;
    if (postOrAccountChanged) {
      _hasLoaded = false;
      _isFetching = false;
      _flags = const [];
      _error = null;
      _isLoading = true;
      if (!_hydrateFromCache()) {
        if (widget.autoLoad) {
          _loadFlags();
        } else {
          _cancelToken?.cancel('Inactive');
        }
      }
      return;
    }
    if (!oldWidget.autoLoad && widget.autoLoad) {
      if (!_hasLoaded && !_isFetching && !_hydrateFromCache()) {
        _loadFlags();
      }
    } else if (oldWidget.autoLoad && !widget.autoLoad && _isFetching) {
      _cancelToken?.cancel('Inactive');
      _isFetching = false;
    }
  }

  bool _hydrateFromCache() {
    if (widget.api != null) return false;
    final cached = PostViewCache.instance.getFlags(
      widget.account,
      widget.postId,
    );
    if (cached == null) return false;
    _cancelToken?.cancel('CacheHit');
    _flags = cached;
    _isLoading = false;
    _hasLoaded = true;
    _isFetching = false;
    _error = null;
    return true;
  }

  @override
  void dispose() {
    _cancelToken?.cancel('Disposed');
    super.dispose();
  }

  Future<void> _loadFlags() async {
    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;
    _isFetching = true;

    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final active = await _api.fetchPostFlags(
        account: widget.account,
        postId: widget.postId,
        isResolved: false,
        limit: 10,
        cancelToken: token,
      );
      if (widget.api == null) {
        PostViewCache.instance.putFlags(widget.account, widget.postId, active);
      }
      if (!mounted || token.isCancelled) return;
      _isFetching = false;
      _hasLoaded = true;
      setState(() {
        _flags = active;
        _isLoading = false;
      });
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled) return;
      _isFetching = false;
      setState(() {
        _error = error.message;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled) return;
      _isFetching = false;
      setState(() {
        _error = '$error';
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final bgColor = colors.tertiaryContainer;
    final borderColor = colors.tertiary.withValues(alpha: 0.55);
    final accentColor = colors.onTertiaryContainer;
    final bodyColor = colors.onTertiaryContainer;

    final activeFlag = _flags.isNotEmpty ? _flags.first : null;
    final creatorLabel = _formatFlagCreator(activeFlag);

    return Container(
      key: ValueKey('post_flag_banner_${widget.postId}'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.flag_rounded, size: 18, color: accentColor),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Flagged for deletion',
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: accentColor,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (widget.onOpenAppeals != null)
                TextButton(
                  onPressed: widget.onOpenAppeals,
                  style: TextButton.styleFrom(
                    foregroundColor: accentColor,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: const Text('Appeals'),
                ),
            ],
          ),
          if (_isLoading)
            const SizedBox.shrink()
          else if (_error != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'This post is flagged. Could not load reason: $_error',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: bodyColor,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Retry loading flag reason',
                  onPressed: _loadFlags,
                  icon: Icon(
                    Icons.refresh_rounded,
                    size: 18,
                    color: accentColor,
                  ),
                ),
              ],
            ),
          ] else if (activeFlag == null) ...[
            const SizedBox(height: 8),
            Text(
              'This post is currently flagged for moderation review.',
              style: theme.textTheme.bodySmall?.copyWith(color: bodyColor),
            ),
          ] else ...[
            const SizedBox(height: 8),
            DTextView(
              text: activeFlag.reason,
              baseHost: widget.account.host,
              textStyle: theme.textTheme.bodyMedium?.copyWith(
                color: bodyColor,
                fontWeight: FontWeight.w500,
              ),
              onOpenPostId: widget.onOpenPostId,
            ),
            if (activeFlag.note != null &&
                activeFlag.note!.trim().isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                'Note: ${activeFlag.note!}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: bodyColor.withValues(alpha: 0.9),
                  fontStyle: FontStyle.italic,
                ),
              ),
            ],
            if (creatorLabel != null || _flags.length > 1) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (creatorLabel != null)
                    InkWell(
                      onTap:
                          widget.onOpenUser != null &&
                              activeFlag.creatorName != null &&
                              activeFlag.creatorName!.trim().isNotEmpty
                          ? () => widget.onOpenUser!(activeFlag.creatorName!)
                          : null,
                      child: Text(
                        'Flagged by $creatorLabel',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: accentColor,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  if (_flags.length > 1)
                    Text(
                      '+${_flags.length - 1} more active flag${_flags.length - 1 == 1 ? '' : 's'}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: accentColor,
                      ),
                    ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }

  String? _formatFlagCreator(PostFlagItem? flag) {
    if (flag == null) return null;
    if (flag.creatorName != null && flag.creatorName!.trim().isNotEmpty) {
      return flag.creatorName!.trim();
    }
    if (flag.creatorId != null && flag.creatorId! > 0) {
      return 'User #${flag.creatorId}';
    }
    return null;
  }
}

/// Opens the guided **Flag Post** bottom sheet (`POST /post_flags.json`).
///
/// Returns the created [PostFlagItem] if submitted successfully, or `null` if
/// dismissed.
Future<PostFlagItem?> showFlagPostSheet({
  required BuildContext context,
  required E621ApiClient apiClient,
  required SiteAccount account,
  required int postId,
  PostHistoryFlagReplacementApi? api,
  int? initialParentId,
}) {
  return showAdaptiveModalSheet<PostFlagItem>(
    context: context,
    bottomSheetHeightFactor: null,
    builder: (sheetContext) => _FlagPostSheetBody(
      api: api ?? PostHistoryFlagReplacementApi(apiClient),
      account: account,
      postId: postId,
      initialParentId: initialParentId,
    ),
  );
}

class _FlagPostSheetBody extends StatefulWidget {
  const _FlagPostSheetBody({
    required this.api,
    required this.account,
    required this.postId,
    this.initialParentId,
  });

  final PostHistoryFlagReplacementApi api;
  final SiteAccount account;
  final int postId;
  final int? initialParentId;

  @override
  State<_FlagPostSheetBody> createState() => _FlagPostSheetBodyState();
}

class _FlagPostSheetBodyState extends State<_FlagPostSheetBody> {
  String? _selectedReasonName;
  late final TextEditingController _parentIdController;
  final TextEditingController _noteController = TextEditingController();
  bool _isSubmitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _parentIdController = TextEditingController(
      text: widget.initialParentId != null ? '${widget.initialParentId}' : '',
    );
    if (widget.initialParentId != null) {
      _selectedReasonName = 'inferior';
    }
  }

  @override
  void dispose() {
    _parentIdController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  PostFlagReasonOption? get _selectedOption {
    for (final option in kStandardPostFlagReasons) {
      if (option.reasonName == _selectedReasonName) return option;
    }
    return null;
  }

  Future<void> _submit() async {
    final option = _selectedOption;
    if (option == null) {
      setState(() => _error = 'Choose a reason for flagging this post.');
      return;
    }

    int? parentId;
    if (option.requiresParentId) {
      final rawParent = _parentIdController.text.trim();
      parentId = int.tryParse(rawParent);
      if (parentId == null || parentId <= 0) {
        setState(
          () => _error =
              'Enter the numeric Parent Post ID of the superior/original post.',
        );
        return;
      }
      if (parentId == widget.postId) {
        setState(() => _error = 'Parent Post ID must be a different post.');
        return;
      }
    }

    setState(() {
      _isSubmitting = true;
      _error = null;
    });

    try {
      final created = await widget.api.createPostFlag(
        account: widget.account,
        postId: widget.postId,
        reasonName: option.reasonName,
        parentId: parentId,
        note: _noteController.text.trim().isEmpty
            ? null
            : _noteController.text.trim(),
      );
      if (!mounted) return;
      Navigator.of(context).pop(created);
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
    final requiresParent = _selectedOption?.requiresParentId == true;

    return Padding(
      key: const ValueKey('flag_post_sheet'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExpressiveHeaderBar(
            padding: const EdgeInsets.fromLTRB(0, 4, 0, 8),
            icon: Icons.flag_rounded,
            iconBackgroundColor: colors.errorContainer,
            iconColor: colors.onErrorContainer,
            title: 'Flag Post #${widget.postId}',
            subtitle: 'Select the uppermost reason that applies.',
          ),
          const SizedBox(height: 8),
          if (widget.account.isAnonymous) ...[
            ExpressiveBannerCard(
              icon: Icons.lock_outline,
              tone: ExpressiveBannerTone.secondary,
              message:
                  'Sign in to your ${widget.account.displayHost} account to flag posts for deletion.',
            ),
            const SizedBox(height: 12),
          ] else ...[
            if (_error != null) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: ExpressiveBannerCard(
                  key: const ValueKey('flag_post_error'),
                  tone: ExpressiveBannerTone.error,
                  message: _error!,
                ),
              ),
            ],
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final option in kStandardPostFlagReasons) ...[
                    _FlagReasonCard(
                      option: option,
                      selected: _selectedReasonName == option.reasonName,
                      onTap: _isSubmitting
                          ? null
                          : () => setState(() {
                              _selectedReasonName = option.reasonName;
                              _error = null;
                            }),
                    ),
                    const SizedBox(height: 8),
                  ],
                  AnimatedSize(
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    child: requiresParent
                        ? Padding(
                            padding: const EdgeInsets.only(top: 4, bottom: 12),
                            child: TextField(
                              key: const ValueKey('flag_post_parent_id_field'),
                              controller: _parentIdController,
                              keyboardType: TextInputType.number,
                              enabled: !_isSubmitting,
                              decoration: const InputDecoration(
                                labelText: 'Parent Post ID (required)',
                                hintText: 'e.g. 123456',
                                helperText: 'ID of the superior or original post so favorites transfer cleanly.',
                                prefixIcon: Icon(Icons.account_tree_outlined),
                                border: OutlineInputBorder(),
                              ),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                  const SizedBox(height: 4),
                  TextField(
                    key: const ValueKey('flag_post_note_field'),
                    controller: _noteController,
                    enabled: !_isSubmitting,
                    minLines: 2,
                    maxLines: 4,
                    decoration: const InputDecoration(
                      labelText: 'Additional note (optional)',
                      hintText: 'Extra context for approvers (source link, details, etc.)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
              ),
            ),
            FilledButton.icon(
              key: const ValueKey('flag_post_submit_button'),
              onPressed: _isSubmitting ? null : _submit,
              style: FilledButton.styleFrom(
                backgroundColor: colors.error,
                foregroundColor: colors.onError,
              ),
              icon: _isSubmitting
                  ? SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: colors.onError,
                      ),
                    )
                  : const Icon(Icons.flag_rounded),
              label: Text(_isSubmitting ? 'Submitting flag…' : 'Flag post'),
            ),
          ],
        ],
      ),
    );
  }
}

class _FlagReasonCard extends StatelessWidget {
  const _FlagReasonCard({
    required this.option,
    required this.selected,
    required this.onTap,
  });

  final PostFlagReasonOption option;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Material(
      key: ValueKey('flag_reason_card_${option.reasonName}'),
      color: selected
          ? colors.errorContainer.withValues(alpha: 0.65)
          : colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: selected
              ? colors.error
              : colors.outlineVariant.withValues(alpha: 0.5),
          width: selected ? 1.5 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_off_rounded,
                size: 20,
                color: selected ? colors.error : colors.onSurfaceVariant,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          option.icon,
                          size: 16,
                          color: selected
                              ? colors.onErrorContainer
                              : colors.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            option.title,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: selected
                                  ? colors.onErrorContainer
                                  : colors.onSurface,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      option.description,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: selected
                            ? colors.onErrorContainer.withValues(alpha: 0.9)
                            : colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Screen for viewing your own appeals (or all appeals when [isJanitorPlus] is
/// `true`) via `GET /appeals.json`, with status filter chips and DText reason
/// and janitor response rendering.
class AppealsScreen extends StatefulWidget {
  const AppealsScreen({
    super.key,
    required this.apiClient,
    required this.account,
    this.api,
    this.isJanitorPlus = false,
    this.pageSize = 40,
    this.onOpenPostId,
    this.onOpenUser,
  });

  final E621ApiClient apiClient;
  final SiteAccount account;
  final PostHistoryFlagReplacementApi? api;
  final bool isJanitorPlus;
  final int pageSize;
  final void Function(int postId)? onOpenPostId;
  final void Function(String username)? onOpenUser;

  @override
  State<AppealsScreen> createState() => _AppealsScreenState();
}

class _AppealsScreenState extends State<AppealsScreen>
    with AppScrollToTopStateMixin {
  static const List<String> _statusOptions = [
    'pending',
    'partial',
    'approved',
    'rejected',
  ];

  late final PostHistoryFlagReplacementApi _api;
  final TextEditingController _searchController = TextEditingController();
  CancelToken? _cancelToken;
  final List<PostAppealItem> _appeals = [];
  String? _selectedStatus;
  bool _onlyMine = false;
  bool _isLoading = true;
  bool _hasMore = false;
  int _page = 1;
  String? _error;

  @override
  void initState() {
    super.initState();
    _api = widget.api ?? PostHistoryFlagReplacementApi(widget.apiClient);
    _onlyMine = !widget.isJanitorPlus;
    if (!widget.account.isAnonymous) {
      _loadPage(1);
    } else {
      _isLoading = false;
    }
  }

  @override
  void dispose() {
    _cancelToken?.cancel('Disposed');
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadPage(int page) async {
    if (widget.account.isAnonymous) return;
    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isLoading = true;
      _error = null;
      _page = page;
    });

    try {
      final creatorFilter = (_onlyMine && widget.isJanitorPlus)
          ? widget.account.username
          : null;
      final fetched = await _api.fetchAppeals(
        account: widget.account,
        status: _selectedStatus,
        creatorName: creatorFilter,
        page: page,
        limit: widget.pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _appeals
          ..clear()
          ..addAll(fetched);
        _page = page;
        _hasMore = fetched.length >= widget.pageSize;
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

  Future<void> _openAppealDetail(PostAppealItem appeal) async {
    await showAdaptiveModalSheet<void>(
      context: context,
      bottomSheetHeightFactor: null,
      builder: (sheetContext) => _AppealDetailSheet(
        api: _api,
        account: widget.account,
        initialAppeal: appeal,
        onOpenPostId: widget.onOpenPostId,
      ),
    );
  }

  List<PostAppealItem> get _filteredAppeals {
    final query = _searchController.text.trim().toLowerCase();
    if (query.isEmpty) return _appeals;
    return _appeals
        .where((appeal) {
          return '${appeal.id}'.contains(query) ||
              appeal.dispId.toLowerCase().contains(query) ||
              (appeal.creatorName?.toLowerCase().contains(query) ?? false) ||
              appeal.reason.toLowerCase().contains(query) ||
              appeal.response.toLowerCase().contains(query) ||
              appeal.qtype.toLowerCase().contains(query);
        })
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final visibleAppeals = _filteredAppeals;

    return Scaffold(
      key: const ValueKey('appeals_screen'),
      appBar: AppBar(title: const Text('Appeals')),
      body: widget.account.isAnonymous
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: ExpressiveEmptyState(
                  icon: Icons.gavel_rounded,
                  title: 'Sign in to view your appeals',
                  subtitle:
                      'Appeals are private to their creator and site staff.',
                ),
              ),
            )
          : Column(
              children: [
                ListingTopFilterBar(
                  child: ListingFilterChipStrip<String?>.chips(
                    chips: [
                      FilterChip(
                        key: const ValueKey('appeals_filter_all'),
                        backgroundColor: colors.surfaceContainerHigh,
                        label: const Text('All'),
                        selected: _selectedStatus == null,
                        onSelected: (_) {
                          if (_selectedStatus != null) {
                            setState(() => _selectedStatus = null);
                            _loadPage(1);
                          } else {
                            scrollToTop();
                          }
                        },
                      ),
                      for (final status in _statusOptions)
                        FilterChip(
                          key: ValueKey('appeals_filter_$status'),
                          backgroundColor: colors.surfaceContainerHigh,
                          label: Text(_capitalize(status)),
                          selected: _selectedStatus == status,
                          onSelected: (selected) {
                            setState(
                              () => _selectedStatus = selected ? status : null,
                            );
                            _loadPage(1);
                          },
                        ),
                      if (widget.isJanitorPlus)
                        FilterChip(
                          key: const ValueKey('appeals_filter_only_mine'),
                          backgroundColor: colors.surfaceContainerHigh,
                          avatar: const Icon(Icons.person_outline, size: 16),
                          label: const Text('Mine only'),
                          selected: _onlyMine,
                          onSelected: (selected) {
                            setState(() => _onlyMine = selected);
                            _loadPage(1);
                          },
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: Stack(
                    children: [
                      ListingStateBody(
                        isLoading: _isLoading && _appeals.isEmpty,
                        isEmpty: visibleAppeals.isEmpty,
                        error: _appeals.isEmpty ? _error : null,
                        emptyLabel: _searchController.text.trim().isNotEmpty
                            ? 'No appeals match "${_searchController.text.trim()}".'
                            : (_selectedStatus == null
                                  ? 'No appeals found.'
                                  : 'No $_selectedStatus appeals found.'),
                        onRetry: () => _loadPage(_page),
                        child: RefreshIndicator(
                          onRefresh: () => _loadPage(_page),
                          child: ListView.separated(
                            controller: primaryScrollController,
                            padding: EdgeInsets.fromLTRB(
                              16,
                              8,
                              16,
                              listingBottomDockClearanceFor(
                                context,
                                hasSearchBar: true,
                                hasTopRow: true,
                              ),
                            ),
                            itemCount: visibleAppeals.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 8),
                            itemBuilder: (context, index) {
                              final appeal = visibleAppeals[index];
                              return _AppealCard(
                                appeal: appeal,
                                baseHost: widget.account.host,
                                onOpenPostId: widget.onOpenPostId,
                                onOpenUser: widget.onOpenUser,
                                onTap: () => _openAppealDetail(appeal),
                              );
                            },
                          ),
                        ),
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: ListingBottomSearchDock(
                          searchBarKey: const ValueKey('appeals_search_field'),
                          controller: _searchController,
                          hintText:
                              'Filter appeals by post ID, user, or reason…',
                          onChanged: (_) => setState(() {}),
                          onSubmitted: (_) => setState(() {}),
                          onClear: () => setState(() {}),
                          trailingActions: [
                            IconButton(
                              tooltip: 'Refresh',
                              onPressed: _isLoading
                                  ? null
                                  : () => _loadPage(_page),
                              icon: const Icon(Icons.refresh_rounded),
                            ),
                          ],
                          pager: ListingPagerBar(
                            page: _page,
                            isLoading: _isLoading,
                            canGoPrevious: _page > 1 && !_isLoading,
                            canGoNext: _hasMore && !_isLoading,
                            onPrevious: () => _loadPage(_page - 1),
                            onNext: () => _loadPage(_page + 1),
                            onJumpToPage: _loadPage,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

class _AppealCard extends StatelessWidget {
  const _AppealCard({
    required this.appeal,
    required this.baseHost,
    this.onOpenPostId,
    this.onOpenUser,
    this.onTap,
  });

  final PostAppealItem appeal;
  final String baseHost;
  final void Function(int postId)? onOpenPostId;
  final void Function(String username)? onOpenUser;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final statusTone = _appealStatusTone(appeal.status);

    final creatorLabel =
        (appeal.creatorName != null && appeal.creatorName!.trim().isNotEmpty)
        ? appeal.creatorName!.trim()
        : (appeal.creatorId != null ? 'User #${appeal.creatorId}' : null);

    return Material(
      key: ValueKey('appeal_card_${appeal.id}'),
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: amoledHairlineBorderSide(context),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  AppStatusPill(
                    key: ValueKey('appeal_status_${appeal.id}'),
                    label: _capitalize(appeal.status),
                    tone: statusTone,
                  ),
                  Text(
                    'Appeal #${appeal.id}',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (appeal.qtype.trim().isNotEmpty)
                    AppStatusPill(
                      label: appeal.qtype,
                      tone: AppStatusTone.neutral,
                    ),
                  if (appeal.dispId.trim().isNotEmpty)
                    Text(
                      '#${appeal.dispId}',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colors.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  if (creatorLabel != null)
                    InkWell(
                      onTap:
                          onOpenUser != null &&
                              appeal.creatorName != null &&
                              appeal.creatorName!.trim().isNotEmpty
                          ? () => onOpenUser!(appeal.creatorName!)
                          : null,
                      child: Text(
                        'by $creatorLabel',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
              if (appeal.reason.trim().isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  'Reason',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                DTextView(
                  text: appeal.reason,
                  baseHost: baseHost,
                  textStyle: theme.textTheme.bodyMedium,
                  onOpenPostId: onOpenPostId,
                ),
              ],
              if (appeal.response.trim().isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.verified_user_outlined,
                            size: 16,
                            color: colors.primary,
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              'Staff response',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.primary,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      DTextView(
                        text: appeal.response,
                        baseHost: baseHost,
                        textStyle: theme.textTheme.bodySmall,
                        onOpenPostId: onOpenPostId,
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _AppealDetailSheet extends StatefulWidget {
  const _AppealDetailSheet({
    required this.api,
    required this.account,
    required this.initialAppeal,
    this.onOpenPostId,
  });

  final PostHistoryFlagReplacementApi api;
  final SiteAccount account;
  final PostAppealItem initialAppeal;
  final void Function(int postId)? onOpenPostId;

  @override
  State<_AppealDetailSheet> createState() => _AppealDetailSheetState();
}

class _AppealDetailSheetState extends State<_AppealDetailSheet> {
  late PostAppealItem _appeal;
  bool _refreshing = true;

  @override
  void initState() {
    super.initState();
    _appeal = widget.initialAppeal;
    _refresh();
  }

  Future<void> _refresh() async {
    try {
      final fresh = await widget.api.fetchAppealById(
        account: widget.account,
        appealId: widget.initialAppeal.id,
      );
      if (!mounted) return;
      setState(() {
        _appeal = fresh;
        _refreshing = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExpressiveHeaderBar(
              padding: const EdgeInsets.fromLTRB(0, 4, 0, 8),
              icon: Icons.gavel_rounded,
              title: 'Appeal #${_appeal.id}',
              badgeLabel: _capitalize(_appeal.status),
              subtitle: _appeal.dispId.isNotEmpty
                  ? 'Target: ${_appeal.qtype} #${_appeal.dispId}'
                  : null,
              trailing: [
                if (_refreshing)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              'Reason',
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            DTextView(
              text: _appeal.reason.isEmpty
                  ? '(No reason provided)'
                  : _appeal.reason,
              baseHost: widget.account.host,
              onOpenPostId: widget.onOpenPostId,
            ),
            if (_appeal.response.trim().isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                'Staff response',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              DTextView(
                text: _appeal.response,
                baseHost: widget.account.host,
                onOpenPostId: widget.onOpenPostId,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

AppStatusTone _appealStatusTone(String status) {
  return switch (status.toLowerCase()) {
    'approved' => AppStatusTone.primary,
    'rejected' => AppStatusTone.error,
    'partial' => AppStatusTone.secondary,
    _ => AppStatusTone.tertiary,
  };
}

String _capitalize(String value) {
  if (value.isEmpty) return value;
  return value[0].toUpperCase() + value.substring(1);
}
