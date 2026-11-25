/// Dedicated in-workbench Material 3 Expressive Modqueue & Pending Posts
/// moderation screen (`status:modqueue` and `status:pending`).
library;

import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/accounts/user_permissions.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/cache/image_cache_service.dart';
import '../../data/posts/post_summary.dart';
import '../../data/security/network_security.dart';
import '../../data/settings/app_settings.dart';
import '../../data/storage/app_storage_service.dart';
import '../listings/listing_scaffold_widgets.dart';
import '../post_viewer/post_flag_and_appeals_sheets.dart';
import '../post_viewer/post_viewer_screen.dart';
import '../search/justified_post_grid.dart';
import '../widgets/cached_post_image.dart';
import '../widgets/dialog_controller_scope.dart';
import '../widgets/expressive_ui.dart';

/// Inherited flag indicating that a staff tool screen is embedded inside the
/// right detail pane of `StaffWorkbenchHubScreen`'s wide two-pane layout and
/// should omit redundant back-navigation AppBar chrome.
class StaffEmbeddedPaneScope extends InheritedWidget {
  const StaffEmbeddedPaneScope({
    super.key,
    required this.embedded,
    required super.child,
  });

  final bool embedded;

  static bool isEmbeddedOf(BuildContext context) {
    return context
            .dependOnInheritedWidgetOfExactType<StaffEmbeddedPaneScope>()
            ?.embedded ??
        false;
  }

  @override
  bool updateShouldNotify(StaffEmbeddedPaneScope oldWidget) =>
      embedded != oldWidget.embedded;
}

/// Queue mode toggled by the top [AppSegmentedPillBar] in [StaffModqueueScreen].
enum StaffModqueueTab { modqueue, pending }

/// Dedicated in-workbench moderation queue for reviewing **Modqueue**
/// (`status:modqueue`) and **Pending Posts** (`status:pending`) without leaving
/// Staff Workbench.
class StaffModqueueScreen extends StatefulWidget {
  const StaffModqueueScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.permissions,
    this.permissionsController,
    this.settingsRepository,
    this.imageCacheService,
    this.storageService,
    this.initialTab = StaffModqueueTab.modqueue,
    this.embedded = false,
    this.isPreviewMode = false,
    this.onOpenAccountSwitcher,
    this.onOpenPostId,
    this.onOpenUser,
    this.onOpenTagSearch,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final UserPermissions? permissions;
  final UserPermissionsController? permissionsController;
  final SettingsRepository? settingsRepository;
  final ImageCacheService? imageCacheService;
  final AppStorageService? storageService;
  final StaffModqueueTab initialTab;

  /// When `true`, renders with a clean inline pane header bar instead of an
  /// outer `AppBar` with a back button (used in two-pane Staff Workbench mode).
  final bool embedded;

  final bool isPreviewMode;
  final VoidCallback? onOpenAccountSwitcher;
  final void Function(int postId)? onOpenPostId;
  final void Function(String idOrName)? onOpenUser;
  final void Function(String query)? onOpenTagSearch;

  @override
  State<StaffModqueueScreen> createState() => _StaffModqueueScreenState();
}

class _StaffModqueueScreenState extends State<StaffModqueueScreen> {
  final TextEditingController _searchController = TextEditingController();
  CancelToken? _cancelToken;

  late StaffModqueueTab _activeTab;
  List<PostSummary> _posts = const [];
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  bool _hasNextPage = false;
  final Set<int> _busyPostIds = <int>{};
  String? _lastAccountKey;

  static const int _pageSize = 36;
  static const double _gridSpacing = 8.0;

  UserPermissions get _effectivePermissions =>
      widget.permissionsController?.permissions ??
      widget.permissions ??
      const UserPermissions.anonymous();

  bool get _isPreviewMode =>
      widget.isPreviewMode ||
      (widget.permissionsController?.staffPreviewOverride ?? false) ||
      _effectivePermissions.levelString.contains('Preview');

  String get _baseQueueTag => _activeTab == StaffModqueueTab.modqueue
      ? 'status:modqueue'
      : 'status:pending';

  String get _searchHint => _activeTab == StaffModqueueTab.modqueue
      ? 'Filter modqueue posts…'
      : 'Filter pending posts…';

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab;
    _lastAccountKey = _accountSignature(widget.accountRepository);
    widget.accountRepository.addListener(_handleAccountChanged);
    widget.permissionsController?.addListener(_handlePermissionsChanged);
    _loadPage(1);
  }

  @override
  void didUpdateWidget(covariant StaffModqueueScreen oldWidget) {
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
    _searchController.dispose();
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

  void _selectTab(StaffModqueueTab tab) {
    if (_activeTab == tab) return;
    setState(() => _activeTab = tab);
    _loadPage(1);
  }

  Future<void> _loadPage(int page) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) {
      if (mounted) {
        setState(() {
          _posts = const [];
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

    final filterText = _searchController.text.trim();
    final query = filterText.isEmpty
        ? _baseQueueTag
        : '$_baseQueueTag $filterText';

    try {
      final fetched = await widget.apiClient.fetchPosts(
        account: account,
        tags: query,
        page: '$page',
        limit: _pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _posts = fetched;
        _hasNextPage = fetched.length >= _pageSize;
        _isLoading = false;
      });
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = _formatQueueError(error);
        _isLoading = false;
      });
    } on DioException catch (error) {
      if (CancelToken.isCancel(error) || !mounted) return;
      setState(() {
        _error = _formatQueueError(error);
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = _formatQueueError(error);
        _isLoading = false;
      });
    }
  }

  String _formatQueueError(Object error) {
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
          fallback: 'Could not load moderation queue.',
        );
      }
    } else {
      fallback = NetworkSecurity.sanitizeErrorMessage(error);
    }

    if (statusCode == 403) {
      final suffix = _isPreviewMode
          ? ' Staff Preview Mode unlocks this screen locally, but live server '
                'moderation requires Approver / Janitor+ permissions.'
          : ' Your account requires Approver / Janitor+ permissions.';
      return 'Access denied (403).$suffix';
    }
    return fallback;
  }

  void _showSnack(String message, {bool isError = false}) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    final colors = Theme.of(context).colorScheme;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: isError ? colors.error : null,
        ),
      );
  }

  bool _guardPreviewAction(String actionLabel) {
    if (!_isPreviewMode) return false;
    _showSnack(
      'Preview Mode: $actionLabel requires real Approver / Janitor+ permissions.',
    );
    return true;
  }

  Future<void> _openPost(int index) async {
    if (index < 0 || index >= _posts.length) return;
    final post = _posts[index];
    final settingsRepo = widget.settingsRepository;
    if (settingsRepo != null) {
      await Navigator.of(context).push(
        PostViewerScreen.buildRoute(
          builder: (_) => PostViewerScreen(
            posts: _posts,
            initialIndex: index,
            accountRepository: widget.accountRepository,
            settingsRepository: settingsRepo,
            apiClient: widget.apiClient,
            storageService: widget.storageService,
            permissionsController: widget.permissionsController,
            currentSearchQuery: _baseQueueTag,
            onPostUpdated: (updated) {
              if (!mounted) return;
              final idx = _posts.indexWhere((p) => p.id == updated.id);
              if (idx >= 0) {
                setState(() {
                  final next = List<PostSummary>.of(_posts);
                  next[idx] = updated;
                  _posts = next;
                });
              }
            },
            onTagSelected: widget.onOpenTagSearch,
          ),
        ),
      );
      return;
    }
    widget.onOpenPostId?.call(post.id);
  }

  Future<void> _approvePost(PostSummary post) async {
    if (_guardPreviewAction('Approving posts')) return;
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    if (_busyPostIds.contains(post.id)) return;

    setState(() => _busyPostIds.add(post.id));
    try {
      await widget.apiClient.approvePost(account: account, postId: post.id);
      if (!mounted) return;
      _showSnack('Approved Post #${post.id}.');
      setState(() {
        _posts = _posts.where((p) => p.id != post.id).toList(growable: false);
      });
    } catch (error) {
      if (!mounted) return;
      _showSnack(_formatQueueError(error), isError: true);
    } finally {
      if (mounted) {
        setState(() => _busyPostIds.remove(post.id));
      }
    }
  }

  Future<void> _disapprovePost(PostSummary post) async {
    if (_guardPreviewAction('Disapproving posts')) return;
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    if (_busyPostIds.contains(post.id)) return;

    final result = await _showDisapproveDialog(post.id);
    if (result == null || !mounted) return;

    setState(() => _busyPostIds.add(post.id));
    try {
      await widget.apiClient.disapprovePost(
        account: account,
        postId: post.id,
        reason: result.reason,
        message: result.message,
      );
      if (!mounted) return;
      _showSnack('Disapproved Post #${post.id}.');
      await _loadPage(_page);
    } catch (error) {
      if (!mounted) return;
      _showSnack(_formatQueueError(error), isError: true);
    } finally {
      if (mounted) {
        setState(() => _busyPostIds.remove(post.id));
      }
    }
  }

  Future<void> _flagPost(PostSummary post) async {
    if (_guardPreviewAction('Flagging posts')) return;
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    if (_busyPostIds.contains(post.id)) return;

    final created = await showFlagPostSheet(
      context: context,
      apiClient: widget.apiClient,
      account: account,
      postId: post.id,
    );
    if (created != null && mounted) {
      _showSnack('Flagged Post #${post.id}.');
      await _loadPage(_page);
    }
  }

  Future<({String reason, String? message})?> _showDisapproveDialog(
    int postId,
  ) {
    var selectedReason = 'borderline_quality';
    return showDialog<({String reason, String? message})>(
      context: context,
      builder: (dialogContext) => DialogControllerScope(
        initialTexts: const [''],
        builder: (context, controllers, setDialogState) => ExpressiveDialog(
          key: const ValueKey('modqueue_disapprove_dialog'),
          icon: Icons.thumb_down_alt_outlined,
          title: 'Disapprove Post #$postId',
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final entry in const <(String, String)>[
                    ('borderline_quality', 'Quality'),
                    ('borderline_relevancy', 'Relevancy'),
                    ('other', 'Other'),
                  ])
                    ChoiceChip(
                      key: ValueKey('modqueue_disapprove_reason_${entry.$1}'),
                      label: Text(entry.$2),
                      selected: selectedReason == entry.$1,
                      onSelected: (selected) {
                        if (selected) {
                          setDialogState(() => selectedReason = entry.$1);
                        }
                      },
                    ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('modqueue_disapprove_message_field'),
                controller: controllers[0],
                maxLines: 3,
                minLines: 1,
                decoration: const InputDecoration(
                  labelText: 'Note for colleagues (optional)',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const ValueKey('modqueue_disapprove_confirm_button'),
              onPressed: () {
                final msg = controllers[0].text.trim();
                Navigator.of(dialogContext).pop((
                  reason: selectedReason,
                  message: msg.isEmpty ? null : msg,
                ));
              },
              child: const Text('Disapprove'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmbeddedHeader(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      key: const ValueKey('staff_modqueue_embedded_header'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(
          bottom: BorderSide(
            color: colors.outlineVariant.withValues(alpha: 0.35),
          ),
        ),
      ),
      child: Row(
        children: [
          Icon(
            _activeTab == StaffModqueueTab.modqueue
                ? Icons.fact_check_rounded
                : Icons.hourglass_top_rounded,
            size: 22,
            color: colors.primary,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Pending Posts & Modqueue',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (!_isLoading && _error == null) ...[
            const SizedBox(width: 8),
            AppStatusPill(
              label: '${_posts.length} posts',
              tone: AppStatusTone.neutral,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildJustifiedPostCard(
    ({int postIndex, PlacedJustifiedTile tile}) entry, {
    required bool canModerate,
  }) {
    final post = entry.tile.post;
    return _ModqueuePostCard(
      post: post,
      imageWidth: entry.tile.geometry.crossAxisExtent,
      imageHeight: entry.tile.geometry.mainAxisExtent,
      activeTab: _activeTab,
      canModerate: canModerate,
      isBusy: _busyPostIds.contains(post.id),
      imageCacheService: widget.imageCacheService,
      onOpenPost: () => _openPost(entry.postIndex),
      onOpenUser: widget.onOpenUser,
      onOpenTagSearch: widget.onOpenTagSearch,
      onApprove: () => _approvePost(post),
      onDisapprove: () => _disapprovePost(post),
      onFlag: () => _flagPost(post),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isEmbedded =
        widget.embedded || StaffEmbeddedPaneScope.isEmbeddedOf(context);
    final perms = _effectivePermissions;
    final canModerate = perms.canModerateQueue || perms.canApprovePosts;
    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: true,
      hasTopRow: true,
    );

    return Scaffold(
      key: const ValueKey('staff_modqueue_screen'),
      appBar: isEmbedded
          ? null
          : AppBar(title: const Text('Pending Posts & Modqueue')),
      body: ListingSignInGate(
        accountRepository: widget.accountRepository,
        sectionTitle: 'Pending Posts & Modqueue',
        description:
            'Sign in with an Approver or Janitor+ account to review pending '
            'and flagged posts.',
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
        signedInChild: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (isEmbedded) _buildEmbeddedHeader(context),
            AppSegmentedPillBar<StaffModqueueTab>(
              key: const ValueKey('staff_modqueue_segmented_bar'),
              selectedValue: _activeTab,
              onSelected: _selectTab,
              options: const [
                AppSegmentedPillOption(
                  value: StaffModqueueTab.modqueue,
                  label: 'Modqueue',
                  icon: Icons.fact_check_outlined,
                  optionKey: ValueKey('staff_modqueue_tab_modqueue'),
                ),
                AppSegmentedPillOption(
                  value: StaffModqueueTab.pending,
                  label: 'Pending Posts',
                  icon: Icons.hourglass_top_rounded,
                  optionKey: ValueKey('staff_modqueue_tab_pending'),
                ),
              ],
            ),
            if (_isPreviewMode)
              const Padding(
                padding: EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: KeyedSubtree(
                  key: ValueKey('staff_modqueue_preview_banner'),
                  child: ExpressiveBannerCard(
                    tone: ExpressiveBannerTone.info,
                    message:
                        'Staff Preview Mode is active. Quick Approve, '
                        'Disapprove, and Flag actions are guarded locally and '
                        'require real Approver / Janitor+ permissions.',
                  ),
                ),
              ),
            Expanded(
              child: Stack(
                children: [
                  ListingStateBody(
                    isLoading: _isLoading,
                    isEmpty: _posts.isEmpty,
                    error: _error,
                    emptyLabel: _activeTab == StaffModqueueTab.modqueue
                        ? 'No posts currently in the modqueue.'
                        : 'No pending posts awaiting approval.',
                    onRetry: () => _loadPage(_page),
                    child: RefreshIndicator(
                      onRefresh: () => _loadPage(_page),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final availableWidth = math.max(
                            1.0,
                            constraints.maxWidth - 24.0,
                          );
                          final textScale =
                              MediaQuery.textScalerOf(context).scale(14.0) /
                              14.0;
                          final int crossAxisCount;
                          if (textScale >= 1.6 || availableWidth < 360) {
                            crossAxisCount = 1;
                          } else if (availableWidth < 720) {
                            crossAxisCount = 2;
                          } else if (availableWidth < 1080) {
                            crossAxisCount = 3;
                          } else {
                            crossAxisCount = 4;
                          }

                          final layout = computeJustifiedGridLayout(
                            posts: _posts,
                            crossAxisCount: crossAxisCount,
                            crossAxisExtent: availableWidth,
                            mainAxisSpacing: _gridSpacing,
                            crossAxisSpacing: _gridSpacing,
                          );

                          final rows =
                              <
                                List<({int postIndex, PlacedJustifiedTile tile})>
                              >[];
                          for (var i = 0; i < layout.items.length; i++) {
                            final tile = layout.items[i];
                            if (rows.isEmpty ||
                                rows.last.first.tile.rowIndex !=
                                    tile.rowIndex) {
                              rows.add([(postIndex: i, tile: tile)]);
                            } else {
                              rows.last.add((postIndex: i, tile: tile));
                            }
                          }

                          return ListView.separated(
                            key: const ValueKey('staff_modqueue_posts_list'),
                            padding: EdgeInsets.fromLTRB(
                              12,
                              8,
                              12,
                              bottomClearance,
                            ),
                            itemCount: rows.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: _gridSpacing),
                            itemBuilder: (context, rowIndex) {
                              final rowItems = rows[rowIndex];
                              if (rowItems.length == 1) {
                                final entry = rowItems.first;
                                return Align(
                                  key: ValueKey(
                                    'staff_modqueue_justified_row_$rowIndex',
                                  ),
                                  alignment: Alignment.topLeft,
                                  child: SizedBox(
                                    width: entry.tile.geometry.crossAxisExtent,
                                    child: _buildJustifiedPostCard(
                                      entry,
                                      canModerate: canModerate,
                                    ),
                                  ),
                                );
                              }
                              return IntrinsicHeight(
                                key: ValueKey(
                                  'staff_modqueue_justified_row_$rowIndex',
                                ),
                                child: Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    for (
                                      var col = 0;
                                      col < rowItems.length;
                                      col++
                                    ) ...[
                                      if (col > 0)
                                        const SizedBox(width: _gridSpacing),
                                      SizedBox(
                                        width: rowItems[col]
                                            .tile
                                            .geometry
                                            .crossAxisExtent,
                                        child: _buildJustifiedPostCard(
                                          rowItems[col],
                                          canModerate: canModerate,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              );
                            },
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
                      controller: _searchController,
                      searchBarKey: const ValueKey(
                        'staff_modqueue_search_field',
                      ),
                      hintText: _searchHint,
                      onSubmitted: (_) => _loadPage(1),
                      onClear: () => _loadPage(1),
                      pager: ListingPagerBar(
                        page: _page,
                        canGoPrevious: _page > 1 && !_isLoading,
                        canGoNext: _hasNextPage && !_isLoading,
                        isLoading: _isLoading,
                        onPrevious: () => _loadPage(_page - 1),
                        onNext: () => _loadPage(_page + 1),
                        onJumpToPage: _loadPage,
                      ),
                      trailingActions: [
                        IconButton(
                          tooltip: 'Refresh queue',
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

class _ModqueuePostCard extends StatelessWidget {
  const _ModqueuePostCard({
    required this.post,
    required this.imageWidth,
    required this.imageHeight,
    required this.activeTab,
    required this.canModerate,
    required this.isBusy,
    required this.onOpenPost,
    required this.onApprove,
    required this.onDisapprove,
    required this.onFlag,
    this.imageCacheService,
    this.onOpenUser,
    this.onOpenTagSearch,
  });

  final PostSummary post;
  final double imageWidth;
  final double imageHeight;
  final StaffModqueueTab activeTab;
  final bool canModerate;
  final bool isBusy;
  final VoidCallback onOpenPost;
  final VoidCallback onApprove;
  final VoidCallback onDisapprove;
  final VoidCallback onFlag;
  final ImageCacheService? imageCacheService;
  final void Function(String idOrName)? onOpenUser;
  final void Function(String query)? onOpenTagSearch;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final detail = post.preloadedDetail;
    final thumbUrl = post.preferredThumbnailUrl;
    final isPending = post.isPending || (detail?.isPending ?? false);
    final isFlagged = detail?.isFlagged ?? false;
    final isDeleted = detail?.isDeleted ?? false;
    final uploaderLabel = (detail?.uploaderName?.trim().isNotEmpty ?? false)
        ? detail!.uploaderName!.trim()
        : (detail?.uploaderId != null && detail!.uploaderId! > 0
              ? 'User #${detail.uploaderId}'
              : null);
    final artists = detail?.artists ?? const <String>[];
    final mediaTag = post.isVideo
        ? 'VID'
        : (post.fileExt.toLowerCase() == 'gif'
              ? 'GIF'
              : (post.isSwf ? 'SWF' : null));
    final contentPadding = imageWidth < 200 ? 8.0 : 12.0;

    return Card(
      key: ValueKey('staff_modqueue_post_card_${post.id}'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: ValueKey('staff_modqueue_post_media_${post.id}'),
            onTap: onOpenPost,
            child: SizedBox(
              width: imageWidth,
              height: imageHeight,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (thumbUrl != null && thumbUrl.isNotEmpty)
                    CachedPostImage(
                      url: thumbUrl,
                      fit: BoxFit.cover,
                      cacheWidth: computeGridDecodeWidth(
                        resolution: ImageResolution.sample,
                        viewportWidth: imageWidth,
                        columns: 1,
                        devicePixelRatio: MediaQuery.devicePixelRatioOf(
                          context,
                        ),
                      ),
                      cacheService: imageCacheService,
                      errorBuilder: (_, _, _) => _mediaFallback(colors),
                    )
                  else
                    _mediaFallback(colors),
                  Positioned(
                    left: 8,
                    top: 8,
                    child: AppRatingBadge(rating: post.rating, compact: true),
                  ),
                  if (mediaTag != null)
                    Positioned(
                      right: 8,
                      top: 8,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.surfaceContainerHighest.withValues(
                            alpha: 0.9,
                          ),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          child: Text(
                            mediaTag,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colors.onSurface,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.all(contentPadding),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: onOpenPost,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 4,
                        ),
                        child: Text(
                          '#${post.id}',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: colors.primary,
                          ),
                        ),
                      ),
                    ),
                    if (isPending)
                      const AppStatusPill(
                        label: 'Pending',
                        tone: AppStatusTone.tertiary,
                      ),
                    if (isFlagged)
                      const AppStatusPill(
                        label: 'Flagged',
                        tone: AppStatusTone.error,
                      ),
                    if (isDeleted)
                      const AppStatusPill(
                        label: 'Deleted',
                        tone: AppStatusTone.error,
                      ),
                    if (!isPending && !isFlagged && !isDeleted)
                      AppStatusPill(
                        label: activeTab == StaffModqueueTab.modqueue
                            ? 'Modqueue'
                            : 'Pending',
                        tone: AppStatusTone.secondary,
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    AppMetaPill(
                      icon: Icons.thumb_up_outlined,
                      label: '${post.score}',
                    ),
                    AppMetaPill(
                      icon: Icons.favorite_outline_rounded,
                      label: '${post.favCount}',
                    ),
                    if (post.width > 0 && post.height > 0)
                      AppMetaPill(
                        icon: Icons.aspect_ratio_rounded,
                        label:
                            '${post.width}×${post.height}'
                            '${post.fileExt.isNotEmpty ? ' ${post.fileExt.toUpperCase()}' : ''}',
                      ),
                    if (uploaderLabel != null)
                      onOpenUser != null
                          ? InkWell(
                              key: ValueKey('modqueue_uploader_${post.id}'),
                              customBorder: const StadiumBorder(),
                              onTap: () => onOpenUser!(
                                detail?.uploaderName?.trim().isNotEmpty == true
                                    ? detail!.uploaderName!.trim()
                                    : '${detail!.uploaderId}',
                              ),
                              child: AppMetaPill(
                                icon: Icons.person_outline_rounded,
                                label: uploaderLabel,
                              ),
                            )
                          : AppMetaPill(
                              icon: Icons.person_outline_rounded,
                              label: uploaderLabel,
                            ),
                    if (artists.isNotEmpty)
                      onOpenTagSearch != null
                          ? InkWell(
                              key: ValueKey('modqueue_artist_${post.id}'),
                              customBorder: const StadiumBorder(),
                              onTap: () => onOpenTagSearch!(artists.first),
                              child: AppMetaPill(
                                icon: Icons.brush_outlined,
                                label: artists.take(2).join(', '),
                              ),
                            )
                          : AppMetaPill(
                              key: ValueKey('modqueue_artist_${post.id}'),
                              icon: Icons.brush_outlined,
                              label: artists.take(2).join(', '),
                            ),
                  ],
                ),
                if (canModerate) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      IconButton.filled(
                        key: ValueKey('modqueue_approve_${post.id}'),
                        tooltip: 'Approve',
                        onPressed: isBusy ? null : onApprove,
                        style: IconButton.styleFrom(
                          minimumSize: const Size.square(44),
                          fixedSize: const Size.square(44),
                          padding: EdgeInsets.zero,
                        ),
                        icon: const Icon(Icons.check_rounded),
                      ),
                      IconButton.filledTonal(
                        key: ValueKey('modqueue_disapprove_${post.id}'),
                        tooltip: 'Disapprove',
                        onPressed: isBusy ? null : onDisapprove,
                        style: IconButton.styleFrom(
                          minimumSize: const Size.square(44),
                          fixedSize: const Size.square(44),
                          padding: EdgeInsets.zero,
                        ),
                        icon: const Icon(Icons.thumb_down_alt_outlined),
                      ),
                      IconButton.outlined(
                        key: ValueKey('modqueue_flag_${post.id}'),
                        tooltip: 'Flag',
                        onPressed: isBusy ? null : onFlag,
                        style: IconButton.styleFrom(
                          foregroundColor: colors.error,
                          side: BorderSide(
                            color: colors.error.withValues(alpha: 0.5),
                          ),
                          minimumSize: const Size.square(44),
                          fixedSize: const Size.square(44),
                          padding: EdgeInsets.zero,
                        ),
                        icon: const Icon(Icons.flag_outlined),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _mediaFallback(ColorScheme colors) {
    return Container(
      color: colors.surfaceContainerHigh,
      alignment: Alignment.center,
      child: Icon(
        Icons.image_outlined,
        size: 32,
        color: colors.onSurfaceVariant,
      ),
    );
  }
}

String _accountSignature(AccountRepository repo) {
  final active = repo.activeAccount;
  if (active == null) return 'none';
  return '${active.id}|${active.host}|${active.username ?? ''}|${active.isAnonymous}';
}
