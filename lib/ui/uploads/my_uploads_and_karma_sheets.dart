import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/posts/post_detail.dart';
import '../../data/tools/tagger_uploader_tools_api.dart';
import '../../data/uploads/post_upload_models.dart';
import '../listings/listing_scaffold_widgets.dart';
import '../widgets/expressive_ui.dart';

/// Upload history status filter chips shown in [MyUploadsHistoryScreen].
enum UploadStatusFilter {
  all('All', null),
  processing('Processing', 'processing'),
  pending('Pending', 'pending'),
  completed('Completed', 'completed'),
  flagged('Flagged', 'flagged'),
  deleted('Deleted', 'deleted'),
  failed('Failed', 'failed');

  const UploadStatusFilter(this.label, this.apiStatus);
  final String label;
  final String? apiStatus;

  /// Filters shown when querying `GET /uploads.json` directly (Janitor+).
  static const List<UploadStatusFilter> queueFilters = [
    UploadStatusFilter.all,
    UploadStatusFilter.processing,
    UploadStatusFilter.pending,
    UploadStatusFilter.completed,
    UploadStatusFilter.failed,
  ];

  /// Filters shown when viewing uploaded posts via `GET /posts.json` fallback.
  static const List<UploadStatusFilter> postsFallbackFilters = [
    UploadStatusFilter.all,
    UploadStatusFilter.completed,
    UploadStatusFilter.pending,
    UploadStatusFilter.flagged,
    UploadStatusFilter.deleted,
  ];
}

/// Full-page upload history screen (`GET /uploads.json`) with status filter
/// chips, exact error messages on failed uploads, tap-to-open completed posts,
/// retry callback, and quick access to the Upload Karma Ledger.
class MyUploadsHistoryScreen extends StatefulWidget {
  const MyUploadsHistoryScreen({
    super.key,
    required this.apiClient,
    required this.accountRepository,
    this.uploaderNameOverride,
    this.onOpenPostId,
    this.onRetryUpload,
    this.onOpenAccountSwitcher,
  });

  final E621ApiClient apiClient;
  final AccountRepository accountRepository;
  final String? uploaderNameOverride;
  final void Function(int postId)? onOpenPostId;
  final void Function(UploadHistoryItem item)? onRetryUpload;
  final VoidCallback? onOpenAccountSwitcher;

  @override
  State<MyUploadsHistoryScreen> createState() => _MyUploadsHistoryScreenState();
}

class _MyUploadsHistoryScreenState extends State<MyUploadsHistoryScreen>
    with AppScrollToTopStateMixin {
  late final TaggerUploaderToolsApi _toolsApi = TaggerUploaderToolsApi(
    widget.apiClient,
  );
  UploadStatusFilter _statusFilter = UploadStatusFilter.all;
  CancelToken? _cancelToken;
  int _loadGen = 0;
  bool _isLoading = true;
  bool _usingPostsFallback = false;
  String? _error;
  int _page = 1;
  List<UploadHistoryItem> _items = const [];
  static const int _pageLimit = 40;

  SiteAccount get _account =>
      widget.accountRepository.activeAccount ??
      SiteAccount(id: 'anon', host: 'https://e926.net');

  String? get _effectiveUploaderName {
    final override = widget.uploaderNameOverride?.trim();
    if (override != null && override.isNotEmpty) return override;
    return _account.username;
  }

  @override
  void initState() {
    super.initState();
    widget.accountRepository.addListener(_onAccountChanged);
    _load();
  }

  @override
  void didUpdateWidget(covariant MyUploadsHistoryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accountRepository != widget.accountRepository) {
      oldWidget.accountRepository.removeListener(_onAccountChanged);
      widget.accountRepository.addListener(_onAccountChanged);
      _onAccountChanged();
    }
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_onAccountChanged);
    _cancelToken?.cancel('Disposed');
    super.dispose();
  }

  void _onAccountChanged() {
    if (!mounted) return;
    _page = 1;
    _usingPostsFallback = false;
    _statusFilter = UploadStatusFilter.all;
    _load();
  }

  Future<void> _load() async {
    _cancelToken?.cancel('Reload');
    final gen = ++_loadGen;
    final uploader = _effectiveUploaderName;
    if (uploader == null || uploader.isEmpty) {
      setState(() {
        _items = const [];
        _isLoading = false;
        _error = null;
      });
      return;
    }

    final token = CancelToken();
    _cancelToken = token;
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final result = await _toolsApi.fetchUploadsPage(
        account: _account,
        uploaderName: uploader,
        status: _statusFilter.apiStatus,
        page: _page,
        limit: _pageLimit,
        preferPostsFallback: _usingPostsFallback,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled || gen != _loadGen) return;
      setState(() {
        _items = result.items;
        _usingPostsFallback = result.usedPostsFallback;
        if (_usingPostsFallback &&
            !UploadStatusFilter.postsFallbackFilters.contains(_statusFilter)) {
          _statusFilter = UploadStatusFilter.all;
        }
        _isLoading = false;
      });
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled || gen != _loadGen) return;
      setState(() {
        _error = error.message;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled || gen != _loadGen) return;
      setState(() {
        _error = 'Failed to load uploads: $error';
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasCustomUploader =
        widget.uploaderNameOverride != null &&
        widget.uploaderNameOverride!.trim().isNotEmpty;
    final visibleFilters = _usingPostsFallback
        ? UploadStatusFilter.postsFallbackFilters
        : UploadStatusFilter.queueFilters;

    final body = Column(
      children: [
        ListingTopFilterBar(
          child: ListingFilterChipStrip<UploadStatusFilter>(
            options: [
              for (final filter in visibleFilters)
                ListingFilterOption(
                  value: filter,
                  label: filter.label,
                  chipKey: ValueKey('upload_status_chip_${filter.label}'),
                ),
            ],
            selectedValue: _statusFilter,
            onSelected: (filter) {
              if (_statusFilter == filter) return;
              setState(() {
                _statusFilter = filter;
                _page = 1;
              });
              _load();
            },
            onReselected: (_) => scrollToTop(),
          ),
        ),
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(
                child: ListingStateBody(
                  isLoading: _isLoading,
                  isEmpty: _items.isEmpty,
                  error: _error,
                  emptyLabel: _statusFilter == UploadStatusFilter.all
                      ? 'No uploads found for this account yet.'
                      : 'No ${_statusFilter.label.toLowerCase()} uploads found.',
                  onRetry: _load,
                  child: RefreshIndicator(
                    onRefresh: _load,
                    child: ListView.separated(
                      controller: primaryScrollController,
                      padding: EdgeInsets.fromLTRB(
                        12,
                        8,
                        12,
                        listingBottomDockClearanceFor(
                          context,
                          hasSearchBar: false,
                          hasTopRow: true,
                        ),
                      ),
                      itemCount: _items.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) => _UploadHistoryCard(
                        item: _items[index],
                        onOpenPostId: widget.onOpenPostId,
                        onRetryUpload: widget.onRetryUpload,
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: shouldDockFloatingActionsTopRight(context) ? null : 0,
                right: 0,
                top: shouldDockFloatingActionsTopRight(context) ? 0 : null,
                bottom: shouldDockFloatingActionsTopRight(context) ? null : 0,
                child: ListingFloatingBottomActions(
                  pager: ListingPagerBar(
                    page: _page,
                    isLoading: _isLoading,
                    canGoPrevious: _page > 1 && !_isLoading,
                    canGoNext: _items.length >= _pageLimit && !_isLoading,
                    onPrevious: () {
                      setState(() => _page--);
                      _load();
                    },
                    onNext: () {
                      setState(() => _page++);
                      _load();
                    },
                    onJumpToPage: (target) {
                      setState(() => _page = target);
                      _load();
                    },
                  ),
                  actions: [
                    IconButton(
                      key: const ValueKey('my_uploads_karma_button'),
                      tooltip: 'Upload karma ledger',
                      icon: const Icon(Icons.trending_up_rounded),
                      onPressed: _effectiveUploaderName == null
                          ? null
                          : () => showUploadKarmaLedgerSheet(
                              context: context,
                              toolsApi: _toolsApi,
                              account: _account,
                              userName: _effectiveUploaderName,
                              onOpenPostId: widget.onOpenPostId,
                            ),
                    ),
                    IconButton(
                      tooltip: 'Refresh',
                      onPressed: _isLoading ? null : _load,
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(
          hasCustomUploader
              ? 'Uploads: ${widget.uploaderNameOverride}'
              : 'My Uploads',
        ),
      ),
      body: hasCustomUploader
          ? body
          : ListingSignInGate(
              accountRepository: widget.accountRepository,
              sectionTitle: 'My Uploads',
              description: 'Sign in to track your submitted uploads, inspect processing errors, and view your upload karma ledger.',
              onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
              signedInChild: body,
            ),
    );
  }
}

class _UploadHistoryCard extends StatelessWidget {
  const _UploadHistoryCard({
    required this.item,
    this.onOpenPostId,
    this.onRetryUpload,
  });

  final UploadHistoryItem item;
  final void Function(int postId)? onOpenPostId;
  final void Function(UploadHistoryItem item)? onRetryUpload;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final resolvedPostId = item.resolvedPostId;
    final statusTone = _statusPillTone(item);

    final previewUrl = item.previewUrl?.trim();
    final hasPreview = previewUrl != null && previewUrl.isNotEmpty;

    return Card(
      key: ValueKey('upload_history_card_${item.id}'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: resolvedPostId != null && onOpenPostId != null
            ? () => onOpenPostId!(resolvedPostId)
            : null,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (hasPreview) ...[
                    ClipRRect(
                      key: ValueKey('upload_preview_thumb_${item.id}'),
                      borderRadius: BorderRadius.circular(12),
                      child: SizedBox(
                        width: 56,
                        height: 56,
                        child: Image.network(
                          previewUrl,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => DecoratedBox(
                            decoration: BoxDecoration(
                              color: colors.surfaceContainerHighest,
                            ),
                            child: Icon(
                              Icons.image_outlined,
                              size: 24,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            AppStatusPill(
                              label: item.statusLabel,
                              tone: statusTone,
                            ),
                            Text(
                              item.isFromPostsFallback
                                  ? 'Post #${item.postId ?? item.id}'
                                  : 'Upload #${item.id}',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (item.createdAt != null)
                              Text(
                                _formatShortDate(item.createdAt!),
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                        if (item.processingStep != null &&
                            item.isProcessing) ...[
                          const SizedBox(height: 4),
                          Text(
                            'Processing step: ${item.processingStep}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                        if (item.source.trim().isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            item.source.split('\n').first.trim(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                        if (item.tagString.trim().isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            item.tagString,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                        if (item.fileExt != null || item.fileSize != null) ...[
                          const SizedBox(height: 4),
                          Text(
                            [
                              'Rating: ${item.rating.toUpperCase()}',
                              if (item.fileExt != null)
                                item.fileExt!.toUpperCase(),
                              if (item.imageWidth != null &&
                                  item.imageHeight != null)
                                '${item.imageWidth}×${item.imageHeight}',
                              if (item.fileSize != null)
                                formatFileSize(item.fileSize!),
                            ].join(' · '),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              if (item.errorMessage != null &&
                  item.errorMessage!.trim().isNotEmpty) ...[
                const SizedBox(height: 8),
                ExpressiveBannerCard(
                  key: ValueKey('upload_error_box_${item.id}'),
                  tone: ExpressiveBannerTone.error,
                  icon: Icons.error_outline_rounded,
                  message: item.errorMessage!,
                ),
              ],
              if (item.warningMessages.isNotEmpty) ...[
                const SizedBox(height: 8),
                for (final warning in item.warningMessages)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      'Warning: $warning',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.tertiary,
                      ),
                    ),
                  ),
              ],
              if (resolvedPostId != null ||
                  (item.isFailed && onRetryUpload != null)) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (resolvedPostId != null && onOpenPostId != null)
                      FilledButton.tonalIcon(
                        key: ValueKey('upload_open_post_$resolvedPostId'),
                        onPressed: () => onOpenPostId!(resolvedPostId),
                        icon: const Icon(Icons.open_in_new_rounded, size: 16),
                        label: Text(
                          item.isDuplicate
                              ? 'Open duplicate #$resolvedPostId'
                              : 'Open post #$resolvedPostId',
                        ),
                      ),
                    if (item.isFailed && onRetryUpload != null)
                      OutlinedButton.icon(
                        key: ValueKey('upload_retry_button_${item.id}'),
                        onPressed: () => onRetryUpload!(item),
                        icon: const Icon(Icons.replay_rounded, size: 16),
                        label: const Text('Retry'),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

AppStatusTone _statusPillTone(UploadHistoryItem item) {
  if (item.isCompleted || item.isProcessing) {
    return AppStatusTone.primary;
  }
  if (item.isFailed || item.isDeleted) {
    return AppStatusTone.error;
  }
  if (item.isFlagged) {
    return AppStatusTone.tertiary;
  }
  return AppStatusTone.secondary;
}

/// Opens a Material 3 bottom sheet displaying the user's color-coded
/// upload karma event ledger (`GET /upload_karma_events.json`).
Future<void> showUploadKarmaLedgerSheet({
  required BuildContext context,
  required TaggerUploaderToolsApi toolsApi,
  required SiteAccount account,
  String? userName,
  int? postId,
  void Function(int postId)? onOpenPostId,
}) {
  return showAdaptiveModalSheet<void>(
    context: context,
    builder: (context) => _UploadKarmaLedgerContent(
      toolsApi: toolsApi,
      account: account,
      userName: userName,
      postId: postId,
      onOpenPostId: onOpenPostId,
    ),
  );
}

class _UploadKarmaLedgerContent extends StatefulWidget {
  const _UploadKarmaLedgerContent({
    required this.toolsApi,
    required this.account,
    this.userName,
    this.postId,
    this.onOpenPostId,
  });

  final TaggerUploaderToolsApi toolsApi;
  final SiteAccount account;
  final String? userName;
  final int? postId;
  final void Function(int postId)? onOpenPostId;

  @override
  State<_UploadKarmaLedgerContent> createState() =>
      _UploadKarmaLedgerContentState();
}

class _UploadKarmaLedgerContentState extends State<_UploadKarmaLedgerContent> {
  CancelToken? _cancelToken;
  int _loadGen = 0;
  bool _isLoading = true;
  String? _error;
  List<UploadKarmaEventItem> _events = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _cancelToken?.cancel('Disposed');
    super.dispose();
  }

  Future<void> _load() async {
    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;
    final gen = ++_loadGen;
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final events = await widget.toolsApi.fetchUploadKarmaEvents(
        account: widget.account,
        userName: widget.userName,
        postId: widget.postId,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled || gen != _loadGen) return;
      setState(() {
        _events = events;
        _isLoading = false;
      });
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled || gen != _loadGen) return;
      setState(() {
        _error = error.message;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled || gen != _loadGen) return;
      setState(() {
        _error = 'Failed to load upload karma events: $error';
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final latestBalance = _events.isNotEmpty ? _events.first.balance : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExpressiveHeaderBar(
          icon: Icons.account_balance_wallet_outlined,
          title: 'Upload Karma Ledger',
          subtitle: latestBalance != null
              ? 'Current balance: $latestBalance'
              : 'Track approvals (+1), deletions (-1), and penalties (-10)',
          trailing: [
            IconButton(
              tooltip: 'Refresh',
              onPressed: _isLoading ? null : _load,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        const Divider(height: 1),
        Expanded(
          child: ListingStateBody(
            isLoading: _isLoading,
            isEmpty: _events.isEmpty,
            error: _error,
            emptyLabel: 'No upload karma events recorded.',
            onRetry: _load,
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
              itemCount: _events.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final event = _events[index];
                final AppStatusTone deltaTone;
                if (event.delta > 0) {
                  deltaTone = AppStatusTone.primary;
                } else if (event.delta <= -5) {
                  deltaTone = AppStatusTone.error;
                } else if (event.delta < 0) {
                  deltaTone = AppStatusTone.tertiary;
                } else {
                  deltaTone = AppStatusTone.neutral;
                }

                return Card(
                  key: ValueKey('karma_event_card_${event.id}'),
                  elevation: 0,
                  margin: EdgeInsets.zero,
                  color: colors.surfaceContainerLow,
                  child: ListTile(
                    leading: AppStatusPill(
                      label: event.formattedDelta,
                      tone: deltaTone,
                      useMediumLabel: true,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                    ),
                    title: Text(
                      event.reasonLabel,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    subtitle: Text(
                      [
                        'Balance: ${event.balance}',
                        if (event.postId != null) 'post #${event.postId}',
                        if (event.createdAt != null)
                          _formatShortDate(event.createdAt!),
                      ].join(' · '),
                    ),
                    trailing:
                        event.postId != null && widget.onOpenPostId != null
                        ? IconButton(
                            tooltip: 'Open post #${event.postId}',
                            icon: const Icon(Icons.open_in_new_rounded),
                            onPressed: () =>
                                widget.onOpenPostId!(event.postId!),
                          )
                        : null,
                    onTap: event.postId != null && widget.onOpenPostId != null
                        ? () => widget.onOpenPostId!(event.postId!)
                        : null,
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

enum _WhitelistFilter { all, allowed, blocked }

/// Opens a Material 3 modal bottom sheet that checks whether a direct image or
/// media URL is permitted by the server's upload whitelist
/// (`GET /upload_whitelists/is_allowed.json`).
Future<void> showUploadWhitelistCheckerSheet({
  required BuildContext context,
  required TaggerUploaderToolsApi toolsApi,
  required SiteAccount account,
  String initialUrl = '',
}) {
  return showAdaptiveModalSheet<void>(
    context: context,
    bottomSheetHeightFactor: null,
    builder: (context) => _UploadWhitelistCheckerSheet(
      toolsApi: toolsApi,
      account: account,
      initialUrl: initialUrl,
    ),
  );
}

class _UploadWhitelistCheckerSheet extends StatefulWidget {
  const _UploadWhitelistCheckerSheet({
    required this.toolsApi,
    required this.account,
    this.initialUrl = '',
  });

  final TaggerUploaderToolsApi toolsApi;
  final SiteAccount account;
  final String initialUrl;

  @override
  State<_UploadWhitelistCheckerSheet> createState() =>
      _UploadWhitelistCheckerSheetState();
}

class _UploadWhitelistCheckerSheetState
    extends State<_UploadWhitelistCheckerSheet> {
  late final TextEditingController _urlController = TextEditingController(
    text: widget.initialUrl,
  );
  CancelToken? _cancelToken;
  int _checkGen = 0;
  bool _isCheckingUrl = false;
  UploadWhitelistCheck? _urlCheckResult;
  String? _urlCheckError;

  @override
  void dispose() {
    _cancelToken?.cancel('Disposed');
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _checkUrl() async {
    _cancelToken?.cancel('Reload');
    final gen = ++_checkGen;
    final url = _urlController.text.trim();
    if (url.isEmpty) {
      setState(() {
        _urlCheckError = 'Enter a direct image/media URL to test.';
        _urlCheckResult = null;
      });
      return;
    }

    final token = CancelToken();
    _cancelToken = token;
    setState(() {
      _isCheckingUrl = true;
      _urlCheckError = null;
    });
    try {
      final result = await widget.toolsApi.checkUploadWhitelistUrl(
        account: widget.account,
        url: url,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled || gen != _checkGen) return;
      setState(() {
        _urlCheckResult = result;
        _isCheckingUrl = false;
      });
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled || gen != _checkGen) return;
      setState(() {
        _urlCheckError = error.message;
        _urlCheckResult = null;
        _isCheckingUrl = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled || gen != _checkGen) return;
      setState(() {
        _urlCheckError = 'URL check failed: $error';
        _urlCheckResult = null;
        _isCheckingUrl = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ExpressiveHeaderBar(
            icon: Icons.fact_check_outlined,
            title: 'Whitelist URL Checker',
            subtitle: 'Test whether a direct image or media URL is allowed for uploads.',
            padding: EdgeInsets.zero,
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('whitelist_url_check_field'),
                  controller: _urlController,
                  autofocus: true,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _checkUrl(),
                  decoration: const InputDecoration(
                    hintText: 'https://d.furaffinity.net/art/...',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: const ValueKey('whitelist_url_check_button'),
                onPressed: _isCheckingUrl ? null : _checkUrl,
                child: _isCheckingUrl
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Check'),
              ),
            ],
          ),
          if (_urlCheckError != null) ...[
            const SizedBox(height: 8),
            Text(
              _urlCheckError!,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.error),
            ),
          ],
          if (_urlCheckResult != null) ...[
            const SizedBox(height: 12),
            ExpressiveBannerCard(
              key: const ValueKey('whitelist_url_check_result'),
              tone: _urlCheckResult!.isAllowed
                  ? ExpressiveBannerTone.success
                  : ExpressiveBannerTone.error,
              icon: _urlCheckResult!.isAllowed
                  ? Icons.check_circle_outline_rounded
                  : Icons.block_rounded,
              message: [
                _urlCheckResult!.isAllowed ? 'Allowed' : 'Not allowed',
                if (_urlCheckResult!.domain != null &&
                    _urlCheckResult!.domain!.isNotEmpty)
                  '(${_urlCheckResult!.domain})',
                if (_urlCheckResult!.reason != null &&
                    _urlCheckResult!.reason!.isNotEmpty)
                  '— ${_urlCheckResult!.reason}',
              ].join(' '),
            ),
          ],
        ],
      ),
    );
  }
}

/// Upload Whitelists directory (`GET /upload_whitelists.json`) with live
/// client-side filtering across domains (including regex-escaped patterns),
/// paths, notes, and reasons, plus a modal URL Whitelist Checker
/// (`GET /upload_whitelists/is_allowed.json`).
class UploadWhitelistsBrowserScreen extends StatefulWidget {
  const UploadWhitelistsBrowserScreen({
    super.key,
    required this.apiClient,
    required this.accountRepository,
  });

  final E621ApiClient apiClient;
  final AccountRepository accountRepository;

  @override
  State<UploadWhitelistsBrowserScreen> createState() =>
      _UploadWhitelistsBrowserScreenState();
}

class _UploadWhitelistsBrowserScreenState
    extends State<UploadWhitelistsBrowserScreen>
    with AppScrollToTopStateMixin {
  late final TaggerUploaderToolsApi _toolsApi = TaggerUploaderToolsApi(
    widget.apiClient,
  );
  final TextEditingController _domainSearchController = TextEditingController();
  CancelToken? _cancelToken;
  int _loadGen = 0;

  bool _isLoading = true;
  String? _error;
  int _page = 1;
  _WhitelistFilter _filter = _WhitelistFilter.all;
  List<UploadWhitelistEntry> _allEntries = const [];
  static const int _pageLimit = 80;

  SiteAccount get _account =>
      widget.accountRepository.activeAccount ??
      SiteAccount(id: 'anon', host: 'https://e926.net');

  @override
  void initState() {
    super.initState();
    widget.accountRepository.addListener(_onAccountChanged);
    _load();
  }

  @override
  void didUpdateWidget(covariant UploadWhitelistsBrowserScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accountRepository != widget.accountRepository) {
      oldWidget.accountRepository.removeListener(_onAccountChanged);
      widget.accountRepository.addListener(_onAccountChanged);
      _onAccountChanged();
    }
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_onAccountChanged);
    _cancelToken?.cancel('Disposed');
    _domainSearchController.dispose();
    super.dispose();
  }

  void _onAccountChanged() {
    if (!mounted) return;
    _page = 1;
    _load();
  }

  Future<void> _load() async {
    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;
    final gen = ++_loadGen;
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final entries = await _toolsApi.fetchAllUploadWhitelists(
        account: _account,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled || gen != _loadGen) return;
      setState(() {
        _allEntries = entries;
        _page = 1;
        _isLoading = false;
      });
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled || gen != _loadGen) return;
      setState(() {
        _error = error.message;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled || gen != _loadGen) return;
      setState(() {
        _error = 'Failed to load upload whitelists: $error';
        _isLoading = false;
      });
    }
  }

  void _openCheckerSheet() {
    showUploadWhitelistCheckerSheet(
      context: context,
      toolsApi: _toolsApi,
      account: _account,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final query = _domainSearchController.text.trim();

    final filteredEntries = _allEntries
        .where((entry) {
          final matchesStatus = switch (_filter) {
            _WhitelistFilter.all => true,
            _WhitelistFilter.allowed => entry.allowed,
            _WhitelistFilter.blocked => !entry.allowed,
          };
          return matchesStatus && entry.matchesQuery(query);
        })
        .toList(growable: false);

    final totalPages = filteredEntries.isEmpty
        ? 1
        : ((filteredEntries.length - 1) ~/ _pageLimit) + 1;
    final currentPage = _page.clamp(1, totalPages);
    final startIndex = (currentPage - 1) * _pageLimit;
    final endIndex = (startIndex + _pageLimit).clamp(0, filteredEntries.length);
    final pageEntries = filteredEntries.sublist(startIndex, endIndex);

    return Scaffold(
      appBar: AppBar(title: const Text('Upload Whitelists')),
      body: Column(
        children: [
          ListingTopFilterBar(
            child: ListingFilterChipStrip<_WhitelistFilter>(
              options: const [
                ListingFilterOption(value: _WhitelistFilter.all, label: 'All'),
                ListingFilterOption(
                  value: _WhitelistFilter.allowed,
                  label: 'Allowed',
                ),
                ListingFilterOption(
                  value: _WhitelistFilter.blocked,
                  label: 'Blocked',
                ),
              ],
              selectedValue: _filter,
              onSelected: (next) => setState(() {
                _filter = next;
                _page = 1;
              }),
              onReselected: (_) => scrollToTop(),
            ),
          ),
          Expanded(
            child: Stack(
              children: [
                ListingStateBody(
                  isLoading: _isLoading,
                  isEmpty: pageEntries.isEmpty,
                  error: _error,
                  emptyLabel: 'No upload whitelist rules matched your filter.',
                  onRetry: _load,
                  child: RefreshIndicator(
                    onRefresh: _load,
                    child: ListView.separated(
                      controller: primaryScrollController,
                      padding: EdgeInsets.fromLTRB(
                        12,
                        8,
                        12,
                        listingBottomDockClearanceFor(
                          context,
                          hasSearchBar: true,
                          hasTopRow: true,
                        ),
                      ),
                      itemCount: pageEntries.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final entry = pageEntries[index];

                        return Card(
                          elevation: 0,
                          margin: EdgeInsets.zero,
                          color: colors.surfaceContainerLow,
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    AppStatusPill(
                                      label: entry.allowed
                                          ? 'Allowed'
                                          : 'Blocked',
                                      tone: entry.allowed
                                          ? AppStatusTone.primary
                                          : AppStatusTone.error,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        entry.domain.isNotEmpty
                                            ? entry.domain
                                            : entry.pattern,
                                        style: theme.textTheme.titleSmall
                                            ?.copyWith(
                                              fontWeight: FontWeight.w700,
                                              fontFamily: 'monospace',
                                            ),
                                      ),
                                    ),
                                  ],
                                ),
                                if (entry.path.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    'Path: ${entry.path}',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      fontFamily: 'monospace',
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                                if (entry.note.trim().isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    entry.note,
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ],
                                if (entry.reason.trim().isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    'Reason: ${entry.reason}',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colors.error,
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
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: ListingBottomSearchDock(
                    searchBarKey: const ValueKey(
                      'whitelist_domain_search_field',
                    ),
                    controller: _domainSearchController,
                    hintText: 'Filter domains, paths, or notes…',
                    onChanged: (_) => setState(() => _page = 1),
                    onSubmitted: (_) => setState(() => _page = 1),
                    onClear: () => setState(() => _page = 1),
                    trailingActions: [
                      IconButton(
                        key: const ValueKey('whitelist_check_url_button'),
                        tooltip: 'Check URL',
                        icon: const Icon(Icons.fact_check_outlined),
                        onPressed: _openCheckerSheet,
                      ),
                      IconButton(
                        tooltip: 'Refresh',
                        onPressed: _isLoading ? null : _load,
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                    ],
                    pager: ListingPagerBar(
                      page: currentPage,
                      isLoading: _isLoading,
                      canGoPrevious: currentPage > 1 && !_isLoading,
                      canGoNext: currentPage < totalPages && !_isLoading,
                      maxPage: totalPages,
                      onPrevious: () => setState(() => _page = currentPage - 1),
                      onNext: () => setState(() => _page = currentPage + 1),
                      onJumpToPage: (target) =>
                          setState(() => _page = target.clamp(1, totalPages)),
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

String _formatShortDate(DateTime dt) {
  final local = dt.toLocal();
  final y = local.year.toString().padLeft(4, '0');
  final m = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  return '$y-$m-$d $hh:$mm';
}
