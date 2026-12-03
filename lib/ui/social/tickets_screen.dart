import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/accounts/site_account.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/cache/listing_page_preloader.dart';
import '../../data/social/tickets_news_mascots_api.dart';
import '../listings/listing_scaffold_widgets.dart';
import '../widgets/dtext_view.dart';
import '../widgets/expressive_ui.dart';

/// Displays the signed-in user's submitted moderation tickets / reports
/// (`GET /tickets.json`), or the full moderation ticket queue when [isStaff] is
/// `true`.
class TicketsScreen extends StatefulWidget {
  const TicketsScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.isStaff = false,
    this.onOpenAccountSwitcher,
    this.onOpenPostId,
    this.onOpenPoolId,
    this.onOpenTopicId,
    this.onOpenSetId,
    this.onOpenUserName,
    this.onOpenTagSearch,
    this.onOpenWiki,
    this.onOpenUrl,
    this.onOpenTicketTarget,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;

  /// Enables Staff+ ticket queue mode (fetches across all creators and shows
  /// creator / accused / claimant metadata).
  final bool isStaff;

  final VoidCallback? onOpenAccountSwitcher;
  final void Function(int postId)? onOpenPostId;
  final void Function(int poolId)? onOpenPoolId;
  final void Function(int topicId)? onOpenTopicId;
  final void Function(int setId)? onOpenSetId;
  final void Function(String userName)? onOpenUserName;
  final void Function(String query)? onOpenTagSearch;
  final void Function(String title)? onOpenWiki;
  final Future<bool> Function(Uri uri)? onOpenUrl;
  final void Function(TicketItem ticket)? onOpenTicketTarget;

  @override
  State<TicketsScreen> createState() => _TicketsScreenState();
}

class _TicketsScreenState extends State<TicketsScreen>
    with AppScrollToTopStateMixin {
  final _preloader =
      ListingPagePreloader<
        ({List<TicketItem> tickets, String? staffFallbackNotice})
      >();
  CancelToken? _cancelToken;

  List<TicketItem> _tickets = const [];
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  bool _hasNextPage = false;

  String? _selectedStatus;
  String? _selectedQtype;
  bool _staffOnlyMine = false;
  String? _staffFallbackNotice;
  String? _lastAccountKey;

  static const int _pageSize = 40;
  static const List<String> _allTargetTypes = <String>[
    ...kTicketTargetTypes,
    'replacement',
  ];

  TicketsNewsMascotsApi get _api => TicketsNewsMascotsApi(widget.apiClient);

  String _scopeKeyFor(SiteAccount account) =>
      '${account.id}|${widget.isStaff}|$_staffOnlyMine|${_selectedStatus ?? ''}|${_selectedQtype ?? ''}';

  @override
  void initState() {
    super.initState();
    _lastAccountKey = _accountSignature(widget.accountRepository);
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadPage(1);
  }

  @override
  void didUpdateWidget(covariant TicketsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accountRepository != widget.accountRepository) {
      oldWidget.accountRepository.removeListener(_handleAccountChanged);
      widget.accountRepository.addListener(_handleAccountChanged);
      _handleAccountChanged();
    } else if (oldWidget.isStaff != widget.isStaff) {
      _staffOnlyMine = false;
      _preloader.clear();
      _loadPage(1, forceRefresh: true);
    }
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_handleAccountChanged);
    _cancelToken?.cancel('Disposed');
    _preloader.dispose();
    super.dispose();
  }

  void _handleAccountChanged() {
    final nextKey = _accountSignature(widget.accountRepository);
    if (nextKey == _lastAccountKey) return;
    _lastAccountKey = nextKey;
    _preloader.clear();
    _loadPage(1, forceRefresh: true);
  }

  void _schedulePrefetch({
    required SiteAccount account,
    required int page,
    required String scopeKey,
    required bool hasNextPage,
    required bool filterBySelf,
    required String? staffFallbackNotice,
  }) {
    final selectedStatus = _selectedStatus;
    final selectedQtype = _selectedQtype;
    final useOwnCreator = filterBySelf || staffFallbackNotice != null;
    _preloader.schedulePrefetch(
      currentPage: page,
      scopeKey: scopeKey,
      hasNextPage: hasNextPage,
      fetchPage: (targetPage, token) async {
        final results = await _api.fetchTickets(
          account: account,
          status: selectedStatus,
          qtype: selectedQtype,
          creatorName: useOwnCreator ? account.username : null,
          page: targetPage,
          limit: _pageSize,
          cancelToken: token,
        );
        return PrefetchedPageResult(
          data: (tickets: results, staffFallbackNotice: staffFallbackNotice),
          hasNextPage: results.length >= _pageSize,
        );
      },
    );
  }

  Future<void> _loadPage(int page, {bool forceRefresh = false}) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) {
      _preloader.clear();
      if (mounted) {
        setState(() {
          _tickets = const [];
          _isLoading = false;
          _error = null;
          _hasNextPage = false;
        });
      }
      return;
    }

    final filterBySelf = !widget.isStaff || _staffOnlyMine;
    final scopeKey = _scopeKeyFor(account);
    _preloader.ensureScope(scopeKey);
    if (forceRefresh) {
      _preloader.clear();
    } else {
      final cached = _preloader.getCached(page, scopeKey: scopeKey);
      if (cached != null) {
        _cancelToken?.cancel('Restored cached tickets page $page');
        setState(() {
          _page = page;
          _tickets = cached.data.tickets;
          _staffFallbackNotice = cached.data.staffFallbackNotice;
          _hasNextPage = cached.hasNextPage;
          _error = null;
          _isLoading = false;
        });
        _schedulePrefetch(
          account: account,
          page: page,
          scopeKey: scopeKey,
          hasNextPage: cached.hasNextPage,
          filterBySelf: filterBySelf,
          staffFallbackNotice: cached.data.staffFallbackNotice,
        );
        return;
      }
    }

    _preloader.cancelPrefetch();
    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isLoading = true;
      _error = null;
      _staffFallbackNotice = null;
      _page = page;
    });

    try {
      final results = await _api.fetchTickets(
        account: account,
        status: _selectedStatus,
        qtype: _selectedQtype,
        creatorName: filterBySelf ? account.username : null,
        page: page,
        limit: _pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      final hasNextPage = results.length >= _pageSize;
      _preloader.put(
        page,
        PrefetchedPageResult(
          data: (tickets: results, staffFallbackNotice: null),
          hasNextPage: hasNextPage,
        ),
        scopeKey: scopeKey,
      );
      setState(() {
        _tickets = results;
        _hasNextPage = hasNextPage;
        _isLoading = false;
      });
      _schedulePrefetch(
        account: account,
        page: page,
        scopeKey: scopeKey,
        hasNextPage: hasNextPage,
        filterBySelf: filterBySelf,
        staffFallbackNotice: null,
      );
    } on ApiException catch (error) {
      if (!mounted || token.isCancelled) return;
      if (error.statusCode == 403 && widget.isStaff && !filterBySelf) {
        try {
          final ownTickets = await _api.fetchTickets(
            account: account,
            status: _selectedStatus,
            qtype: _selectedQtype,
            creatorName: account.username,
            page: page,
            limit: _pageSize,
            cancelToken: token,
          );
          if (!mounted || token.isCancelled) return;
          final fallbackNotice =
              'Showing your own tickets — Staff+ permissions on '
              '${account.displayHost} are required to browse the full staff '
              'ticket queue.';
          final hasNextPage = ownTickets.length >= _pageSize;
          _preloader.put(
            page,
            PrefetchedPageResult(
              data: (tickets: ownTickets, staffFallbackNotice: fallbackNotice),
              hasNextPage: hasNextPage,
            ),
            scopeKey: scopeKey,
          );
          setState(() {
            _tickets = ownTickets;
            _hasNextPage = hasNextPage;
            _staffFallbackNotice = fallbackNotice;
            _isLoading = false;
          });
          _schedulePrefetch(
            account: account,
            page: page,
            scopeKey: scopeKey,
            hasNextPage: hasNextPage,
            filterBySelf: true,
            staffFallbackNotice: fallbackNotice,
          );
          return;
        } on ApiException catch (fallbackError) {
          if (!mounted || token.isCancelled) return;
          setState(() {
            _error = fallbackError.statusCode == 403
                ? 'Access denied (403): Staff+ permissions are required to view '
                      'the staff ticket queue.'
                : fallbackError.message;
            _isLoading = false;
          });
          return;
        } catch (fallbackError) {
          if (!mounted || token.isCancelled) return;
          setState(() {
            _error = '$fallbackError';
            _isLoading = false;
          });
          return;
        }
      }
      setState(() {
        _error = error.statusCode == 403
            ? 'Access denied (403): Staff+ permissions are required to view '
                  'this ticket queue.'
            : error.message;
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

  void _selectStatus(String? status) {
    if (_selectedStatus == status) return;
    setState(() => _selectedStatus = status);
    _loadPage(1);
  }

  void _selectQtype(String? qtype) {
    final next = _selectedQtype == qtype ? null : qtype;
    if (_selectedQtype == next) return;
    setState(() => _selectedQtype = next);
    _loadPage(1);
  }

  Future<void> _openUrl(Uri uri) async {
    if (widget.onOpenUrl != null) {
      await widget.onOpenUrl!(uri);
      return;
    }
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _handleOpenTicketTarget(TicketItem ticket) async {
    if (widget.onOpenTicketTarget != null) {
      widget.onOpenTicketTarget!(ticket);
      return;
    }
    final qtype = ticket.qtype.trim().toLowerCase();
    if (ticket.dispId > 0) {
      if (qtype == 'post') {
        if (widget.onOpenPostId != null) {
          widget.onOpenPostId!(ticket.dispId);
          return;
        }
        if (widget.onOpenTagSearch != null) {
          widget.onOpenTagSearch!('id:${ticket.dispId}');
          return;
        }
      } else if (qtype == 'pool') {
        if (widget.onOpenPoolId != null) {
          widget.onOpenPoolId!(ticket.dispId);
          return;
        }
        if (widget.onOpenTagSearch != null) {
          widget.onOpenTagSearch!('pool:${ticket.dispId}');
          return;
        }
      } else if (qtype == 'forum' && widget.onOpenTopicId != null) {
        widget.onOpenTopicId!(ticket.dispId);
        return;
      } else if (qtype == 'user' && widget.onOpenUserName != null) {
        widget.onOpenUserName!('${ticket.dispId}');
        return;
      } else if (qtype == 'set') {
        if (widget.onOpenSetId != null) {
          widget.onOpenSetId!(ticket.dispId);
          return;
        }
        if (widget.onOpenTagSearch != null) {
          widget.onOpenTagSearch!('set:${ticket.dispId}');
          return;
        }
      } else if (qtype == 'wiki' && widget.onOpenWiki != null) {
        widget.onOpenWiki!('${ticket.dispId}');
        return;
      }
    }
    final host =
        widget.accountRepository.activeAccount?.host ?? 'https://e926.net';
    await _openUrl(ticket.targetWebUri(host));
  }

  Future<void> _openReportHelper() async {
    final account =
        widget.accountRepository.activeAccount ??
        SiteAccount(id: 'default', host: 'https://e926.net');
    await showReportHelperSheet(
      context,
      account: account,
      initialQtype: _selectedQtype ?? 'post',
      onOpenUrl: widget.onOpenUrl,
    );
  }

  Future<void> _openFilterSheet() async {
    await showAdaptiveModalSheet<void>(
      context: context,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          final hasActive = _selectedStatus != null || _selectedQtype != null;
          return SingleChildScrollView(
            key: const ValueKey('tickets_filter_sheet'),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ExpressiveHeaderBar(
                  icon: Icons.filter_list_rounded,
                  title: 'Filter Tickets',
                  padding: EdgeInsets.zero,
                  trailing: [
                    if (hasActive)
                      TextButton(
                        key: const ValueKey('tickets_filter_reset_button'),
                        onPressed: () {
                          setSheetState(() {});
                          setState(() {
                            _selectedStatus = null;
                            _selectedQtype = null;
                          });
                          _loadPage(1);
                        },
                        child: const Text('Reset'),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                const AppSectionHeader(title: 'Status'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilterChip(
                      key: const ValueKey('ticket_status_all'),
                      label: const Text('All'),
                      selected: _selectedStatus == null,
                      onSelected: (_) {
                        _selectStatus(null);
                        setSheetState(() {});
                      },
                    ),
                    for (final status in kTicketStatuses)
                      FilterChip(
                        key: ValueKey('ticket_status_$status'),
                        label: Text(_statusLabel(status)),
                        selected: _selectedStatus == status,
                        onSelected: (_) {
                          _selectStatus(status);
                          setSheetState(() {});
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                const AppSectionHeader(title: 'Target Type'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilterChip(
                      key: const ValueKey('ticket_qtype_all'),
                      label: const Text('All types'),
                      selected: _selectedQtype == null,
                      onSelected: (_) {
                        if (_selectedQtype != null) {
                          setState(() => _selectedQtype = null);
                          _loadPage(1);
                          setSheetState(() {});
                        }
                      },
                    ),
                    for (final qtype in _allTargetTypes)
                      FilterChip(
                        key: ValueKey('ticket_qtype_$qtype'),
                        avatar: Icon(_qtypeIcon(qtype), size: 16),
                        label: Text(TicketItem.ticketTypeLabel(qtype)),
                        selected: _selectedQtype == qtype,
                        onSelected: (_) {
                          _selectQtype(qtype);
                          setSheetState(() {});
                        },
                      ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final baseHost =
        widget.accountRepository.activeAccount?.host ?? 'https://e926.net';
    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: false,
      hasTopRow: true,
    );

    return Scaffold(
      key: const ValueKey('tickets_screen'),
      appBar: AppBar(
        title: Text(
          widget.isStaff ? 'Staff Tickets' : 'My Tickets & Reports',
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: ListingSignInGate(
        accountRepository: widget.accountRepository,
        sectionTitle: 'Tickets & Reports',
        description: 'Sign in with your e621 or e926 account to track your submitted reports and staff responses.',
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
        signedInChild: Column(
          children: [
            ListingTopFilterBar(child: _buildCompactFilterBar(context)),
            Expanded(
              child: Stack(
                children: [
                  ListingStateBody(
                    isLoading: _isLoading,
                    isEmpty: _tickets.isEmpty && _staffFallbackNotice == null,
                    error: _tickets.isEmpty ? _error : null,
                    emptyLabel:
                        _selectedStatus != null || _selectedQtype != null
                        ? 'No tickets match these filters.'
                        : 'No tickets submitted yet.',
                    onRetry: () => _loadPage(_page, forceRefresh: true),
                    child: RefreshIndicator(
                      onRefresh: () => _loadPage(_page, forceRefresh: true),
                      child: _tickets.isEmpty && _staffFallbackNotice != null
                          ? ListView(
                              controller: primaryScrollController,
                              padding: EdgeInsets.fromLTRB(
                                12,
                                8,
                                12,
                                bottomClearance,
                              ),
                              children: [
                                ExpressiveBannerCard(
                                  key: const ValueKey(
                                    'tickets_staff_fallback_banner',
                                  ),
                                  message: _staffFallbackNotice!,
                                  tone: ExpressiveBannerTone.secondary,
                                  icon: Icons.info_outline_rounded,
                                ),
                                const SizedBox(height: 16),
                                if (_error != null)
                                  ExpressiveErrorCard(
                                    message: _error!,
                                    onRetry: () =>
                                        _loadPage(_page, forceRefresh: true),
                                  )
                                else
                                  ExpressiveEmptyState(
                                    icon: Icons.inbox_outlined,
                                    title:
                                        _selectedStatus != null ||
                                            _selectedQtype != null
                                        ? 'No tickets match these filters.'
                                        : 'No tickets submitted yet.',
                                  ),
                              ],
                            )
                          : ListView.separated(
                              controller: primaryScrollController,
                              padding: EdgeInsets.fromLTRB(
                                12,
                                8,
                                12,
                                bottomClearance,
                              ),
                              itemCount:
                                  _tickets.length +
                                  (_staffFallbackNotice != null ? 1 : 0),
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (context, index) {
                                if (_staffFallbackNotice != null &&
                                    index == 0) {
                                  return ExpressiveBannerCard(
                                    key: const ValueKey(
                                      'tickets_staff_fallback_banner',
                                    ),
                                    message: _staffFallbackNotice!,
                                    tone: ExpressiveBannerTone.secondary,
                                    icon: Icons.info_outline_rounded,
                                  );
                                }
                                final ticketIndex =
                                    index -
                                    (_staffFallbackNotice != null ? 1 : 0);
                                final ticket = _tickets[ticketIndex];
                                return _TicketCard(
                                  ticket: ticket,
                                  baseHost: baseHost,
                                  isStaff: widget.isStaff,
                                  onOpenTarget: () =>
                                      _handleOpenTicketTarget(ticket),
                                  onOpenUrl: _openUrl,
                                  onOpenPostId: widget.onOpenPostId,
                                  onOpenPoolId: widget.onOpenPoolId,
                                  onOpenTopicId: widget.onOpenTopicId,
                                  onOpenUserName: widget.onOpenUserName,
                                  onOpenTagSearch: widget.onOpenTagSearch,
                                  onOpenWiki: widget.onOpenWiki,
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
                              onJumpToPage: (target) => _loadPage(target),
                            )
                          : null,
                      actions: [
                        IconButton(
                          key: const ValueKey('tickets_report_helper_button'),
                          tooltip: 'How to report vs. flag',
                          onPressed: _openReportHelper,
                          icon: const Icon(Icons.help_outline_rounded),
                        ),
                        IconButton(
                          key: const ValueKey('tickets_refresh_button'),
                          tooltip: 'Refresh',
                          onPressed: _isLoading
                              ? null
                              : () => _loadPage(_page, forceRefresh: true),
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

  Widget _buildCompactFilterBar(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final statusText = _selectedStatus == null
        ? 'Status: All'
        : 'Status: ${_statusLabel(_selectedStatus!)}';
    final typeText = _selectedQtype == null
        ? 'Type: All types'
        : 'Type: ${TicketItem.ticketTypeLabel(_selectedQtype!)}';

    return ListingFilterChipStrip.chips(
      chips: [
        FilterChip(
          key: const ValueKey('tickets_status_selector'),
          backgroundColor: colors.surfaceContainerHigh,
          label: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  statusText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 4),
              const Icon(Icons.arrow_drop_down_rounded, size: 18),
            ],
          ),
          selected: _selectedStatus != null,
          showCheckmark: false,
          onSelected: (_) => _openFilterSheet(),
        ),
        FilterChip(
          key: const ValueKey('tickets_type_selector'),
          backgroundColor: colors.surfaceContainerHigh,
          label: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  typeText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 4),
              const Icon(Icons.arrow_drop_down_rounded, size: 18),
            ],
          ),
          selected: _selectedQtype != null,
          showCheckmark: false,
          onSelected: (_) => _openFilterSheet(),
        ),
        if (widget.isStaff)
          FilterChip(
            key: const ValueKey('ticket_staff_only_mine'),
            backgroundColor: colors.surfaceContainerHigh,
            avatar: const Icon(Icons.person_outline_rounded, size: 16),
            label: const Text('My tickets only'),
            selected: _staffOnlyMine,
            onSelected: (value) {
              setState(() => _staffOnlyMine = value);
              _loadPage(1);
            },
          ),
      ],
    );
  }
}

class _TicketCard extends StatelessWidget {
  const _TicketCard({
    required this.ticket,
    required this.baseHost,
    required this.isStaff,
    required this.onOpenTarget,
    required this.onOpenUrl,
    this.onOpenPostId,
    this.onOpenPoolId,
    this.onOpenTopicId,
    this.onOpenUserName,
    this.onOpenTagSearch,
    this.onOpenWiki,
  });

  final TicketItem ticket;
  final String baseHost;
  final bool isStaff;
  final VoidCallback onOpenTarget;
  final Future<void> Function(Uri uri) onOpenUrl;
  final void Function(int postId)? onOpenPostId;
  final void Function(int poolId)? onOpenPoolId;
  final void Function(int topicId)? onOpenTopicId;
  final void Function(String userName)? onOpenUserName;
  final void Function(String query)? onOpenTagSearch;
  final void Function(String title)? onOpenWiki;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final (statusTone, statusIcon) = _statusToneAndIcon(ticket.status);
    final cardSide = isAmoledDarkTheme(context)
        ? amoledHairlineBorderSide(context)
        : BorderSide(color: colors.outlineVariant.withValues(alpha: 0.4));

    return Card(
      key: ValueKey('ticket_card_${ticket.id}'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: cardSide,
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Ticket #${ticket.id}',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    AppStatusPill(
                      label: _statusLabel(ticket.status),
                      icon: statusIcon,
                      tone: statusTone,
                    ),
                  ],
                ),
                if (ticket.createdAt != null)
                  Text(
                    _formatDateShort(ticket.createdAt!),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ActionChip(
                  key: ValueKey('ticket_target_${ticket.id}'),
                  avatar: Icon(_qtypeIcon(ticket.qtype), size: 16),
                  label: Text(
                    ticket.targetLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onPressed: onOpenTarget,
                ),
                if (ticket.reportReason != null &&
                    ticket.reportReason!.isNotEmpty)
                  AppStatusPill(
                    label: _formatReportReason(ticket.reportReason!),
                    tone: AppStatusTone.neutral,
                  ),
                if (isStaff &&
                    (ticket.creatorName != null || ticket.creatorId > 0))
                  if (onOpenUserName != null)
                    ActionChip(
                      key: ValueKey('ticket_creator_${ticket.id}'),
                      avatar: const Icon(
                        Icons.person_outline_rounded,
                        size: 16,
                      ),
                      label: Text(
                        ticket.creatorName != null
                            ? 'By ${ticket.creatorName}'
                            : 'Creator #${ticket.creatorId}',
                      ),
                      onPressed: () => onOpenUserName!(
                        ticket.creatorName?.trim().isNotEmpty == true
                            ? ticket.creatorName!.trim()
                            : '${ticket.creatorId}',
                      ),
                    )
                  else
                    AppMetaPill(
                      icon: Icons.person_outline_rounded,
                      label: ticket.creatorName != null
                          ? 'By ${ticket.creatorName}'
                          : 'Creator #${ticket.creatorId}',
                    ),
                if (isStaff && ticket.accusedId != null)
                  if (onOpenUserName != null)
                    ActionChip(
                      key: ValueKey('ticket_accused_${ticket.id}'),
                      avatar: const Icon(Icons.gavel_rounded, size: 16),
                      label: Text('Accused #${ticket.accusedId}'),
                      onPressed: () => onOpenUserName!('${ticket.accusedId}'),
                    )
                  else
                    AppMetaPill(
                      icon: Icons.gavel_rounded,
                      label: 'Accused #${ticket.accusedId}',
                    ),
                if (isStaff && ticket.claimantId != null)
                  if (onOpenUserName != null)
                    ActionChip(
                      key: ValueKey('ticket_claimant_${ticket.id}'),
                      avatar: const Icon(
                        Icons.assignment_ind_outlined,
                        size: 16,
                      ),
                      label: Text('Claimed #${ticket.claimantId}'),
                      onPressed: () => onOpenUserName!('${ticket.claimantId}'),
                    )
                  else
                    AppMetaPill(
                      icon: Icons.assignment_ind_outlined,
                      label: 'Claimed #${ticket.claimantId}',
                    ),
              ],
            ),
            if (ticket.reason.trim().isNotEmpty) ...[
              const SizedBox(height: 12),
              DTextView(
                text: ticket.reason,
                baseHost: baseHost,
                onOpenUrl: (uri) async {
                  await onOpenUrl(uri);
                  return true;
                },
                onOpenPostId: onOpenPostId,
                onOpenPoolId: onOpenPoolId,
                onOpenTopicId: onOpenTopicId,
                onOpenTagSearch: onOpenTagSearch,
                onOpenWiki: onOpenWiki,
              ),
            ],
            if (ticket.hasResponse) ...[
              const SizedBox(height: 12),
              _CollapsibleStaffResponseCard(
                ticketId: ticket.id,
                response: ticket.response,
                baseHost: baseHost,
                onOpenUrl: onOpenUrl,
                onOpenPostId: onOpenPostId,
                onOpenPoolId: onOpenPoolId,
                onOpenTopicId: onOpenTopicId,
                onOpenTagSearch: onOpenTagSearch,
                onOpenWiki: onOpenWiki,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CollapsibleStaffResponseCard extends StatefulWidget {
  const _CollapsibleStaffResponseCard({
    required this.ticketId,
    required this.response,
    required this.baseHost,
    required this.onOpenUrl,
    this.onOpenPostId,
    this.onOpenPoolId,
    this.onOpenTopicId,
    this.onOpenTagSearch,
    this.onOpenWiki,
  });

  final int ticketId;
  final String response;
  final String baseHost;
  final Future<void> Function(Uri uri) onOpenUrl;
  final void Function(int postId)? onOpenPostId;
  final void Function(int poolId)? onOpenPoolId;
  final void Function(int topicId)? onOpenTopicId;
  final void Function(String query)? onOpenTagSearch;
  final void Function(String title)? onOpenWiki;

  @override
  State<_CollapsibleStaffResponseCard> createState() =>
      _CollapsibleStaffResponseCardState();
}

class _CollapsibleStaffResponseCardState
    extends State<_CollapsibleStaffResponseCard> {
  bool _expanded = true;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final cardSide = isAmoledDarkTheme(context)
        ? amoledHairlineBorderSide(context)
        : BorderSide(color: colors.secondary.withValues(alpha: 0.25));

    return Material(
      key: ValueKey('ticket_response_card_${widget.ticketId}'),
      color: colors.secondaryContainer.withValues(alpha: 0.5),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: cardSide,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: ValueKey('ticket_response_toggle_${widget.ticketId}'),
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              child: Row(
                children: [
                  Icon(
                    Icons.verified_user_outlined,
                    size: 18,
                    color: colors.onSecondaryContainer,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Staff response',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: colors.onSecondaryContainer,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Icon(
                    _expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    color: colors.onSecondaryContainer,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: DTextView(
                text: widget.response,
                baseHost: widget.baseHost,
                textStyle: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSecondaryContainer,
                ),
                onOpenUrl: (uri) async {
                  await widget.onOpenUrl(uri);
                  return true;
                },
                onOpenPostId: widget.onOpenPostId,
                onOpenPoolId: widget.onOpenPoolId,
                onOpenTopicId: widget.onOpenTopicId,
                onOpenTagSearch: widget.onOpenTagSearch,
                onOpenWiki: widget.onOpenWiki,
              ),
            ),
        ],
      ),
    );
  }
}

/// Shows a Material 3 Expressive helper sheet explaining **when to report
/// (tickets)** vs. **when to flag for deletion**, along with a prefilled web
/// handoff button for filing a new report ticket on [account.host].
Future<void> showReportHelperSheet(
  BuildContext context, {
  required SiteAccount account,
  String initialQtype = 'post',
  int? initialDispId,
  Future<bool> Function(Uri uri)? onOpenUrl,
}) {
  return showAdaptiveModalSheet<void>(
    context: context,
    builder: (sheetContext) => _ReportHelperSheet(
      account: account,
      initialQtype: kTicketTargetTypes.contains(initialQtype.toLowerCase())
          ? initialQtype.toLowerCase()
          : 'post',
      initialDispId: initialDispId,
      onOpenUrl: onOpenUrl,
    ),
  );
}

class _ReportHelperSheet extends StatefulWidget {
  const _ReportHelperSheet({
    required this.account,
    required this.initialQtype,
    this.initialDispId,
    this.onOpenUrl,
  });

  final SiteAccount account;
  final String initialQtype;
  final int? initialDispId;
  final Future<bool> Function(Uri uri)? onOpenUrl;

  @override
  State<_ReportHelperSheet> createState() => _ReportHelperSheetState();
}

class _ReportHelperSheetState extends State<_ReportHelperSheet> {
  late String _qtype;
  late final TextEditingController _dispIdController;

  @override
  void initState() {
    super.initState();
    _qtype = widget.initialQtype;
    _dispIdController = TextEditingController(
      text: widget.initialDispId != null && widget.initialDispId! > 0
          ? '${widget.initialDispId}'
          : '',
    );
  }

  @override
  void dispose() {
    _dispIdController.dispose();
    super.dispose();
  }

  Future<void> _launch(Uri uri) async {
    if (widget.onOpenUrl != null) {
      await widget.onOpenUrl!(uri);
      return;
    }
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _openPrefilledReport() async {
    final dispId = int.tryParse(_dispIdController.text.trim()) ?? 0;
    final uri = TicketsNewsMascotsApi.buildReportTicketUri(
      widget.account,
      qtype: _qtype,
      dispId: dispId,
    );
    await _launch(uri);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return SingleChildScrollView(
      key: const ValueKey('report_helper_sheet'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          const ExpressiveHeaderBar(
            icon: Icons.help_outline_rounded,
            title: 'How to report vs. flag',
            subtitle: 'Choose the right moderation tool so staff can review your issue quickly.',
            padding: EdgeInsets.zero,
          ),
          const SizedBox(height: 16),
          _GuideCard(
            icon: Icons.report_outlined,
            title: 'Report (Ticket) — Abuse & Rule Violations',
            accentColor: colors.primary,
            bullets: const [
              'Malicious File — hidden payloads or malicious code.',
              'Malicious Source — source links pointing to malicious websites.',
              'Description Abuse — harassment or vandalizing valid descriptions.',
              'Note Abuse — non-English, insulting, or unrelated image notes.',
              'Tagging Abuse — adding wrong tags, stripping valid tags, or insulting tags.',
              'Also use reports for comments, blips, forum posts, DMails, users, pools, sets, and wikis.',
            ],
          ),
          const SizedBox(height: 12),
          _GuideCard(
            icon: Icons.flag_outlined,
            title: 'Flag for Deletion — Post Content Issues',
            accentColor: colors.tertiary,
            bullets: const [
              'Use post flags for guideline violations, Avoid Posting (DNP) artists, paysite/commercial leaks, traces, previously deleted reuploads, broken files, or duplicates/inferior versions.',
              'Never flag content you simply dislike (add it to your blacklist instead), and never strip tags from flagged posts.',
            ],
          ),
          const SizedBox(height: 12),
          ExpressiveBannerCard(
            icon: Icons.copyright_rounded,
            tone: ExpressiveBannerTone.info,
            title: 'Are you the artist or copyright holder?',
            message: 'Submit an official Takedown Request for permanent removal instead of flagging.',
            action: TextButton(
              key: const ValueKey('report_helper_takedown_button'),
              onPressed: () => _launch(
                TicketsNewsMascotsApi.buildTakedownWebUri(widget.account),
              ),
              child: const Text('Takedown'),
            ),
          ),
          const SizedBox(height: 16),
          AppSectionHeader(
            title: 'Open prefilled web report',
            subtitle:
                'e621 requires the web form to submit new report tickets. Pick a target type and optional ID to open it prefilled on ${widget.account.displayHost}.',
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final qtype in kTicketTargetTypes)
                ChoiceChip(
                  key: ValueKey('report_helper_qtype_$qtype'),
                  label: Text(TicketItem.ticketTypeLabel(qtype)),
                  selected: _qtype == qtype,
                  onSelected: (_) => setState(() => _qtype = qtype),
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('report_helper_disp_id_field'),
            controller: _dispIdController,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: '${TicketItem.ticketTypeLabel(_qtype)} ID (optional)',
              hintText: 'e.g. 123456',
              prefixIcon: Icon(_qtypeIcon(_qtype)),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            key: const ValueKey('report_helper_open_web_button'),
            onPressed: _openPrefilledReport,
            icon: const Icon(Icons.open_in_new_rounded),
            label: Text('Open report form on ${widget.account.displayHost}'),
          ),
        ],
      ),
    );
  }
}

class _GuideCard extends StatelessWidget {
  const _GuideCard({
    required this.icon,
    required this.title,
    required this.accentColor,
    required this.bullets,
  });

  final IconData icon;
  final String title;
  final Color accentColor;
  final List<String> bullets;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final cardSide = isAmoledDarkTheme(context)
        ? amoledHairlineBorderSide(context)
        : BorderSide(color: colors.outlineVariant.withValues(alpha: 0.4));

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: cardSide,
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppSectionHeader(
              icon: icon,
              accentColor: accentColor,
              title: title,
            ),
            const SizedBox(height: 8),
            for (var i = 0; i < bullets.length; i++) ...[
              if (i > 0) const SizedBox(height: 4),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '• ',
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: accentColor,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      bullets[i],
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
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

String _accountSignature(AccountRepository repo) {
  final account = repo.activeAccount;
  if (account == null) return 'none';
  return '${account.id}|${account.host}|${account.username ?? ''}';
}

String _statusLabel(String status) => switch (status.toLowerCase()) {
  'pending' => 'Pending',
  'partial' => 'Partial',
  'approved' => 'Approved',
  final other when other.isNotEmpty =>
    '${other[0].toUpperCase()}${other.substring(1)}',
  _ => 'Unknown',
};

(AppStatusTone, IconData) _statusToneAndIcon(String status) {
  return switch (status.toLowerCase()) {
    'approved' => (AppStatusTone.primary, Icons.check_circle_outline_rounded),
    'partial' => (AppStatusTone.secondary, Icons.rule_rounded),
    _ => (AppStatusTone.tertiary, Icons.hourglass_top_rounded),
  };
}

IconData _qtypeIcon(String qtype) => switch (qtype.toLowerCase()) {
  'post' => Icons.image_outlined,
  'comment' => Icons.chat_bubble_outline_rounded,
  'blip' => Icons.short_text_rounded,
  'forum' => Icons.forum_outlined,
  'user' => Icons.person_outline_rounded,
  'dmail' => Icons.mail_outline_rounded,
  'pool' => Icons.collections_bookmark_outlined,
  'set' => Icons.folder_special_outlined,
  'wiki' => Icons.menu_book_outlined,
  'replacement' => Icons.swap_horiz_rounded,
  _ => Icons.report_outlined,
};

String _formatReportReason(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  if (!trimmed.contains('_')) return trimmed;
  return trimmed
      .split('_')
      .where((part) => part.isNotEmpty)
      .map((part) => '${part[0].toUpperCase()}${part.substring(1)}')
      .join(' ');
}

String _formatDateShort(DateTime dt) {
  final local = dt.toLocal();
  final y = local.year.toString().padLeft(4, '0');
  final m = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}
